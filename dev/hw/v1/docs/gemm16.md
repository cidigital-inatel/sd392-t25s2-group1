# GEMM16 na NPU da ZCU102

A operação calcula `C = A × B` com entradas INT8 assinadas e somas INT32.
O [motor](../rtl/npu_gemm16.v) reutiliza os dois painéis em RAM para calcular
até 256 blocos de saída por chamada. Os 256 PEs processam uma dimensão K
por ciclo de cálculo. A descarga de um bloco pode ocorrer enquanto o seguinte
é calculado. O carregamento inicial dos painéis, a descarga final, os ciclos
de controle e as pausas do DMA também entram no tempo medido.

## Compatibilidade

O [driver](../../../sw/v1/driver/npu_tile_dma.c) lê `ID=0x4e505531` na base
`0xa0020000` e `VERSION` no deslocamento `0x04`. As duas operações usam
`/dev/npu_tile`, um comando por chamada e exclusão mútua entre clientes.

| VERSION | Instruções disponíveis | ioctl |
|---|---|---|
| `0x00010000` | `0x4100`, tile 4 × 4 | `NPU_TILE_RUN` |
| `0x00010001` | `0x4100` e `0x4101`, GEMM16 | `NPU_TILE_RUN` e `NPU_GEMM_RUN` |

O programa do tile original continua recebendo 68 bytes, incluindo o
status. O programa GEMM16 recebe somente a matriz C. O driver retorna
`EOPNOTSUPP` para GEMM16 no hardware antigo e `EINVAL` para dimensões
inválidas na versão nova. Um driver antigo pode rejeitar o novo comando
com `ENOTTY`. Verifique o XSA, o bitstream usado no boot e o módulo carregado.

## Chamada do Linux

Use o [cabeçalho UAPI](../../../sw/v1/driver/npu_tile_ioctl.h).
Em AArch64, `NPU_GEMM_RUN = 0x40204e21` corresponde à estrutura de
32 bytes, equivalente a `struct.Struct("=QQIIII")` em Python.

| Campo | Bytes | Valor |
|---|---:|---|
| `input` | 8 | Endereço virtual do buffer A seguido de B |
| `output` | 8 | Endereço virtual do buffer C |
| `k` | 4 | 1 a 4096 |
| `m_blocks` | 4 | m, número de blocos de 16 linhas |
| `n_blocks` | 4 | n, número de blocos de 16 colunas |
| `reserved` | 4 | Zero |

Os limites simultâneos são `1 ≤ m,n ≤ 256`, `m × k ≤ 8192`,
`n × k ≤ 8192` e `m × n ≤ 256`. Divida matrizes maiores em várias
chamadas. Para dividir K, some as matrizes parciais antes da aplicação
de bias ou ativação. Dimensione o acumulador para a soma total.

Com `0 ≤ r,c < 16` e `0 ≤ t < k`, o layout em ordem C é o seguinte.

| Painel | Tipo e forma | Conteúdo |
|---|---|---|
| A | INT8 `[m,k,16]` | `a[i,t,r] = A[16*i+r,t]` |
| B | INT8 `[n,k,16]` | `b[j,t,c] = B[t,16*j+c]` |
| C | INT32 LE `[m,n,16,16]` | `c[i,j,r,c] = C[16*i+r,16*j+c]` |

Preencha com zeros as linhas e colunas excedentes e recorte a saída.
O buffer de entrada contém `16 × k × (m + n)` bytes. A saída recebe
`1024 × m × n` bytes. Mantenha a memória dos dois buffers válida até
o retorno do ioctl e descarte o resultado em caso de erro.

## Pacotes DMA e recuperação

O driver acrescenta ao MM2S uma palavra little-endian de 64 bits.
Os campos de 16 bits, do menos significativo para o mais significativo,
são `k`, `m`, `n` e `0x474d`. Seguem as duas matrizes com `TKEEP=0xff`.
Cada grupo de 16 valores ocupa duas transferências, lanes 0 a 7 primeiro.
`TLAST` encerra exatamente a última parte de B.

O S2MM começa com um status de 32 bits. Zero indica que o pacote foi
aceito. Seguem os blocos de C, com a coluna interna variando mais rápido,
`TKEEP=0xf` e `TLAST` no último resultado. Um pacote rejeitado produz
apenas um status de erro com `TLAST`. O driver exige sucesso no controle
e no status antes de copiar C para o espaço do usuário. O modo simples
do DMAEngine Xilinx não informa o resíduo da transferência. A integridade
do tamanho recebido depende do contrato RTL de `TLAST`.

No maior pacote, `m=n=16` e `k=512`, o MM2S move 262.152 bytes e o S2MM
move 262.148 bytes. O AXI DMA é simples, com endereços de 32 bits na janela
`HP0_DDR_LOW` até `0x7fffffff`. Use `c_sg_length_width=20` no Vivado
e confira `xlnx,sg-length-width = <0x14>` quando presente no device tree.
O driver verifica se cada transferência cabe em um descritor.

O [controle](npu-control.md) recebe `INSTR_COUNT=1`. O driver arma o S2MM,
depois o MM2S, envia `START` e aguarda o estado final e os dois canais.
A 100 MHz, o limite de espera por conclusão da instrução GEMM16 no
scheduler é de 4.194.304 ciclos, cerca de 41,9 ms. O prazo do driver é
de um segundo. Na recuperação, o cliente encerra os canais, aciona o GPIO
de reset da NPU e solicita os canais novamente para restabelecer ambas as
interrupções do AXI DMA. Se a recuperação falhar, novas chamadas retornam
`EIO`. Confira o `dmesg` e reinicie a placa antes de continuar.

## Teste independente do modelo

Na raiz do repositório, o teste local valida os códigos de ioctl, as
dimensões e os tamanhos dos buffers sem acessar a FPGA.

```bash
cc -std=c11 -O2 -Wall -Wextra -Werror dev/sw/v1/driver/test_gemm.c -o /tmp/test_gemm
/tmp/test_gemm
```

A receita `pcb-detector` do [kit da V1](../../../../doc/zcu102-yolo-camera.md)
instala o teste como `npu-gemm-test`. No Linux da placa, rode as duas
interfaces em sequência.

```bash
sudo npu-v1-test --device /dev/npu_tile --repeat 20
sudo npu-gemm-test --device /dev/npu_tile
sudo npu-v1-test --device /dev/npu_tile --repeat 20
```

Exija seis linhas `GEMM16 ... PASS` e os três casos do tile com `PASS`
antes e depois. O teste verifica todos os valores contra uma referência
INT32, incluindo K máximo, os dois painéis completos, até 256 blocos e
o produto `(-128) × (-128)`. O teste com dispositivo requer hardware real.

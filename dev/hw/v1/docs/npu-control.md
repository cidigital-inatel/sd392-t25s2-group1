# NPU Control v1 — Interface AXI4-Lite

## 1. Objetivo

O módulo `npu_ctrl` implementa uma interface escrava AXI4-Lite para acessar registradores de controle e status da NPU. Ele recebe comandos por meio do barramento e disponibiliza informações de identificação, versão, quantidade de instruções, estado de execução e erro.

Este guia descreve o mapa de registradores e a ligação do controlador com o fetch e o scheduler.

## 2. Arquivos

- [Implementação RTL do controlador](../rtl/npu_ctrl.v)
- [Testbench do controlador](../tb/tb_npu_ctrl.v)
- [Relatório da primeira simulação](Documentacao_NPU_Control_AXI4_Lite_v1.docx), com o mapa de registradores daquela revisão
- [Processing element da v1](processing-element.md), usado no tile original e no [GEMM16](gemm16.md)

## 3. Interface AXI4-Lite

O módulo utiliza os canais AXI4-Lite de escrita e leitura:

- Escrita: `AW` (endereço), `W` (dados e strobe) e `B` (resposta).
- Leitura: `AR` (endereço) e `R` (dados e resposta).

Os canais de endereço de escrita (`AW`) e dados de escrita (`W`) são capturados independentemente. A escrita é processada depois que ambos foram recebidos. As respostas de escrita e leitura permanecem válidas até que o respectivo sinal `READY` do mestre seja recebido.

Parâmetros de configuração:

| Parâmetro | Valor padrão | Descrição |
|---|---:|---|
| `NPU_ID` | `32'h4E50_5531` | Valor do registrador de identificação (`"NPU1"` em ASCII). |
| `NPU_VERSION` | `32'h0001_0000` | Valor do registrador de versão. |
| `INSTR_COUNT` | `32'd0` | Valor inicial do registrador de quantidade de instruções. Um valor acima da capacidade inicializa o registrador com zero. |
| `C_S_AXI_ADDR_WIDTH` | `8` | Largura dos sinais de endereço AXI. |
| `PROGRAM_ADDR_WIDTH` | `8` | Largura do endereço da memória de instruções. Use o mesmo valor no fetch e no scheduler. |
| `ENABLE_INSTRUCTION_WRITES` | `0` | O módulo integrado habilita a janela de escrita do programa. |

O reset é ativo em nível baixo por meio de `s_axi_aresetn`.

## 4. Mapa de registradores

Na ZCU102, some os deslocamentos em bytes à base `0xA0020000`. O módulo
integrado usa 16 bits de endereço AXI4-Lite e habilita a janela de instruções.
O identificador `0x4E505531` é comum às duas variantes.

| Endereço | Registrador | Acesso implementado | Descrição |
|---|---|---|---|
| `0x00` | `ID` | Leitura | Retorna `NPU_ID`. |
| `0x04` | `VERSION` | Leitura | Retorna `NPU_VERSION`. |
| `0x08` | `INSTR_COUNT` | Leitura e escrita | Número de instruções para o próximo início de programa. |
| `0x0C` | `CMD` | Escrita | Recebe os comandos `START`, limpeza de `DONE` e limpeza de `ERROR`. A leitura retorna zero. |
| `0x10` | `STATUS` | Leitura | Bit 0 reflete `npu_busy`. O bit 1 informa o estado armazenado de `DONE`. |
| `0x14` | `ERROR` | Leitura | Bits [7:0] retornam o código de erro armazenado. |
| `0x400 + 4*i` | Instrução `i` | Escrita | Palavra de 16 bits, com `0 ≤ i < 256`. A leitura retorna zero. |

### 4.1 Registrador INSTR_COUNT (`0x08`)

Com `PROGRAM_ADDR_WIDTH=8`, o registrador aceita valores de 0 a 256 e a saída `program_length` tem 9 bits. A cada escrita, o controlador combina os bytes habilitados por `WSTRB` com o valor atual e valida o resultado completo. Uma escrita acima de 256 preserva a contagem anterior e grava `0x81` em `ERROR`. O valor zero desabilita o início de uma execução.

O módulo de busca e o escalonador capturam a contagem no início do programa.
O registrador armazena até 256 instruções. Na integração atual,
`TILE_ONLY=1` limita cada execução a uma instrução. O escalonador rejeita
contagens maiores que 1 com `0x0A`, mesmo que caibam no registrador.

No projeto integrado, escreva `0x4100` na posição zero e selecione
`INSTR_COUNT=1` para executar um pacote do tile. O XSA com `ENABLE_GEMM=1` identifica-se
por `VERSION=0x00010001` e também aceita `0x4101` nessa posição. O
[contrato GEMM16](gemm16.md) especifica os painéis e a resposta. A janela de programa
aceita escrita alinhada de 32 bits com `WSTRB[1:0]=2'b11` enquanto a NPU
estiver livre. O reset invalida a posição zero até que o software a escreva
novamente.

### 4.2 Registrador CMD (`0x0C`)

Somente os comandos descritos abaixo são utilizados. O processamento dos comandos considera `WSTRB[0]`, ou seja, o byte menos significativo precisa estar habilitado.

| Bit escrito | Nome | Comportamento |
|---:|---|---|
| 0 | `START` | Gera um pulso de um ciclo quando `npu_busy=0` e a contagem é positiva. Um início recusado grava `0x80` se a NPU estiver ocupada ou `0x81` se a contagem for zero. |
| 1 | `DONE_CLEAR` | Escrever 1 limpa o estado armazenado de `DONE` (write-one-to-clear, W1C). |
| 2 | `ERROR_CLEAR` | Escrever 1 limpa o código de erro armazenado (W1C). |

Os demais bits de `CMD` não possuem ação implementada nesta versão.

### 4.3 Registrador STATUS (`0x10`)

| Bit | Nome | Origem / significado |
|---:|---|---|
| 0 | `BUSY` | Reflete diretamente a entrada `npu_busy`. |
| 1 | `DONE` | O pulso de `npu_done` ativa esse bit até o software escrever 1 no bit 1 de `CMD`. |

Os bits [31:2] são retornados como zero.

### 4.4 Registrador ERROR (`0x14`)

Os bits [7:0] armazenam o código de erro.

| Código | Origem |
| --- | --- |
| `0x00` | Nenhum erro registrado. |
| `0x01` | O escalonador recebeu uma contagem nula. |
| `0x02`, `0x03`, `0x04` | Unidade, bits reservados ou código de operação inválidos, respectivamente. |
| `0x05` | A unidade ultrapassou o prazo de conclusão. |
| `0x06` | Conclusão inesperada fora da espera pela unidade. |
| `0x07`, `0x08` | A unidade não ficou pronta ou a busca não entregou uma instrução. |
| `0x09` | Outra unidade sinalizou a conclusão. |
| `0x0A` | Quantidade de instruções incompatível com a configuração do escalonador. |
| `0x0B` | Instrução válida no formato geral e indisponível no projeto do tile. |
| `0x0C` | O motor sinalizou falha na primeira palavra da resposta DMA. O driver trata a falha do GEMM16 como erro de E/S. |
| `0x80` | `START` ou escrita do programa enquanto a NPU está ocupada. |
| `0x81` | Escrita de contagem acima da capacidade ou `START` com contagem zero. |
| `0x82` | Escrita da instrução desalinhada ou com strobe incompleto, ou início sem escrita da posição zero após reset. |

O controlador captura `npu_error` na subida de `npu_error_valid`. O software pode limpar o registro com `CMD[2]` enquanto `npu_error_valid` continua alto. Um novo evento precisa de outra subida. Se um erro novo e a limpeza ocorrerem no mesmo ciclo, o erro novo tem prioridade.

## 5. Respostas AXI4-Lite

As transações aceitas recebem `OKAY`. Leituras em offsets fora do mapa retornam zero. O software verifica falhas de configuração e de início pelo registrador `ERROR`.

## 6. Ligação ao scheduler e ao fetch

Os três módulos operam no mesmo clock e usam a mesma largura de endereço da memória de instruções.

| Origem | Destino |
| --- | --- |
| `npu_ctrl.program_length` | `sched_disp.num_tasks` e `fetch_decoder_top.program_length` |
| `npu_ctrl.start` | `sched_disp.start` |
| `sched_disp.fetch_start` e `sched_disp.fetch_abort` | `fetch_decoder_top.start` e `fetch_decoder_top.abort` |
| `sched_disp.busy || needs_reset` e `sched_disp.done` | `npu_ctrl.npu_busy` e `npu_ctrl.npu_done` |
| `sched_disp.fetch_abort` e `sched_disp.err_code` estendido com zeros | `npu_ctrl.npu_error_valid` e `npu_ctrl.npu_error` |

Antes de iniciar um programa, aguarde `BUSY=0`, confirme os eventos
anteriores com `CMD=0x06` e carregue a instrução em `0x400`. Grave
`INSTR_COUNT` e confira a contagem e `ERROR`. Arme o DMA S2MM, arme o
MM2S e escreva `CMD=0x01`. Acompanhe `DONE` ou `ERROR` e os dois canais
DMA. Um timeout durante a transferência exige recuperar o DMA e acionar
o GPIO de reset da NPU antes de iniciar outro pacote.

A conclusão da unidade depende do aceite do último `TLAST` pelo DMA. No
tile, o limite padrão de espera é de 16.384 ciclos. O GEMM16 dispõe de
4.194.304 ciclos para terminar a operação. Se houver cancelamento durante
o cálculo, `needs_reset` mantém `BUSY` ativo até o reset da NPU. A simples
limpeza de `ERROR` não recupera um pacote parcial.

## 7. Simulação

O testbench confere as duas ordens de chegada de `AW` e `W`, o bloqueio de `BREADY` e `RREADY`, as escritas completas e parciais em `INSTR_COUNT`, a recusa de `START` e a limpeza de `DONE` e `ERROR`. Com o Vivado 2024.2 no `PATH`, inicie na raiz do repositório e rode em um diretório temporário.

```bash
sources="$(git rev-parse --show-toplevel)/dev/hw/v1"
(
  set -e
  cd "$(mktemp -d)"
  xvlog --sv "$sources/rtl/npu_ctrl.v" "$sources/tb/tb_npu_ctrl.v"
  xelab --mt off tb_npu_ctrl --snapshot tb_npu_ctrl
  xsim tb_npu_ctrl -runall
)
```

O resultado esperado é `PASS: AXI4-Lite NPU Control tests completed.`

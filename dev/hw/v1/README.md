# NPU v1 na ZCU102

Desenvolvimento do G1-CIDigital sob a liderança técnica de Hyago Vieira Lemes
Barbosa Silva. A v0 registra o piloto com a CNN MNIST e a aplicação web. A v1
usa o mesmo modelo de placa para construir um acelerador programável e medir,
por etapas, cálculo, transferências e inferência completa.

Para o detector de PCB, use o [XSA com câmera e GEMM16](releases/camera_gemm/zcu102_npu_v1_camera_gemm.xsa)
e o [roteiro da bancada](../../../doc/zcu102-yolo-camera.md). As medições
da versão original abaixo pertencem ao tile 4 × 4.

## Integração PS/PL

O controle AXI4-Lite permite
carregar instruções. O fetch/decoder entrega as instruções ao scheduler,
que seleciona o motor de cálculo. O Linux configura o DMA e fornece os
buffers na DDR. A figura da seção seguinte descreve a versão original.
[Revisão dos PRs](revisao-branches.md).

## Estado verificado

O XSim passou nos sete testbenches individuais dos blocos de controle e fluxo,
no tile, no sistema integrado e no teste de convolução com dados da v0.
A simulação integrada verifica os 16 resultados para `K=1`, `13` e `4096`,
além de bloquear a saída no `TLAST`, repetir erros e reiniciar após timeout.
Os testes de software no host passaram com o ioctl simulado. A equipe compilou a imagem PetaLinux e confirmou na placa o ID, a versão e as
60 transferências bem-sucedidas com o DMA. Veja o [registro da bancada](../../sw/v1/README.md#resultado-na-bancada).

O Vivado 2024.2 concluiu síntese, roteamento e geração do bitstream para o
sistema com 16 PEs. O [XSA da entrega](releases/zcu102_npu_v1.xsa) passou na
verificação de integridade e contém `zcu102_npu_v1.bit`. A 100 MHz, o pior
slack de setup foi de +4,969 ns e o de hold foi de +0,010 ns, sem endpoints em
violação. O design roteado usa 5.009 LUTs, 7.342 registradores, 3 blocos BRAM
e 16 DSPs. A versão anterior do tile usava 32 DSPs no mesmo dispositivo.

O `check_timing` não apontou clocks ou endpoints internos sem restrição. O DRC
registrou 21 avisos e nenhum erro: 16 sobre o pipeline do multiplicador nos
DSPs, quatro sobre possíveis colisões nas memórias internas do AXI DMA e um
sobre redes sem cargas roteáveis. O teste na placa exercitou o DMA com três tamanhos de tile. Os avisos de
colisão das BRAMs do IP seguem registrados nos relatórios. A simulação do
`npu_system_axi` exercita as interfaces AXI do RTL.

A entrega inclui os [relatórios pós-roteamento](releases/reports/), incluindo
`check_timing` e interação de clocks, e os [checksums](releases/SHA256SUMS).
Na cópia versionada dos relatórios, espaços no fim das linhas foram removidos;
os relatórios originais do Vivado ficam em `build/integration/reports/`.

```mermaid
flowchart LR
    PS["Linux no PS"] -->|"AXI4-Lite"| C["Controle + programa"]
    C --> F["Fetch + decoder"]
    F --> S["Scheduler"]
    S -->|"COMPUTE"| T["Tile INT8"]
    PS -->|"DMAEngine"| DMA["AXI DMA"]
    D["DDR"] -->|"MM2S"| DMA
    DMA -->|"Buffer AXI-Stream 64 bits"| T
    T -->|"Buffer AXI-Stream 32 bits"| DMA
    DMA -->|"S2MM"| D
```

## Primeiro marco

O módulo [`npu_tile_axis`](rtl/npu_tile_axis.v) calcula um bloco de 4 × 4 de
`C = A × B` com operandos INT8 assinados e acumuladores INT32. Em cada beat
de entrada, quatro valores de A e quatro de B alimentam 16 instâncias do
[`processing_element`](rtl/processing_element.v). O tile pode aceitar um
beat por ciclo durante o recebimento. O bloco
mantém cada beat de saída estável enquanto o consumidor estiver bloqueado.

```text
Linux no PS → DDR → AXI DMA MM2S → tile INT8 → AXI DMA S2MM → DDR → Linux
```

O projeto Vivado usa o preset ZCU102, `xczu9eg-ffvb1156-2-e` e `pl_clk0` a
100 MHz nominal. O AXI DMA usa modo simples e acessa a DDR pelo `S_AXI_HP0_FPD`.
O PS acessa o DMA em `0xA0000000`, o GPIO de reset em `0xA0010000` e o
controle da NPU em `0xA0020000`. As regiões têm 64 KiB. As interrupções
MM2S e S2MM chegam ao PS. O GPIO reinicia a lógica da NPU, incluindo o
controle e os buffers. O teste em Linux usa DMAEngine e compara a matriz
inteira com a referência em Python. [Guia de software](../../sw/v1/README.md).

O PS escreve `0x4100` em `0x400` na região da NPU, configura `INSTR_COUNT=1`
e envia `START` depois de preparar S2MM e MM2S. Esse programa executa um
`COMPUTE` do tile, com um pacote de entrada e um de saída. O despacho
habilita a entrada. O scheduler recebe a conclusão quando o DMA aceita
o último beat da resposta. O PS gerencia endereços e tamanhos das
transferências. A próxima evolução do programa é coordenar `LOAD` e
`STORE` com descritores. [Mapa de registradores](docs/npu-control.md).

O pico do bloco durante recebimento é **1,6 GMAC/s** a 100 MHz, contando uma
multiplicação e uma acumulação como um MAC. É um limite calculado para os
16 MACs, antes de contar transferência, emissão do resultado ou esperas.
A taxa de quadros de um detector depende também de memória, acurácia após
quantização, operadores na CPU e custo de captura e pós-processamento.

## Contrato do tile

| Campo | Formato |
| --- | --- |
| Operação | `A[4,K] × B[K,4]`, com `1 ≤ K ≤ 4096` |
| Entrada AXI4-Stream | 64 bits por beat. Bytes 0–3 são `A[0..3,k]`, bytes 4–7 são `B[k,0..3]`. Os bytes são INT8 assinados, do menos para o mais significativo. |
| Fronteira da entrada | Avança em `TVALID && TREADY`. Use `TKEEP=0xFF` em todos os beats e `TLAST` no último termo de K. |
| Saída AXI4-Stream | 17 palavras de 32 bits, com `TKEEP=0xF`. A primeira é o status e as 16 seguintes são `C` em ordem de linhas, INT32 little-endian. `TLAST` marca a palavra 17. |
| Status | `0` sucesso, `1` máscara inválida, `2` K excedido. Em erro, o bloco drena a entrada até `TLAST` e devolve status seguido de 16 zeros. |
| Reset | Síncrono, ativo em nível baixo. Um reset antes do fim descarta o pacote em andamento. |

Para matrizes maiores, o [executor da V1](../../sw/v1/yolo/gemm_runtime.py)
usa a variante GEMM16, divide as dimensões M e N e preenche as bordas com
zeros. A implementação rejeita K maior que 4096. O ARM aplica as escalas
de ativação e de peso, soma o bias e executa as ativações.

## Simular e gerar o XSA

Use Vivado 2024.2 com os arquivos de placa
`xilinx.com:zcu102:part0:3.4`. Na raiz do repositório, rode a simulação integrada.

```bash
mkdir -p dev/hw/v1/build/integration
vivado -mode batch -source dev/hw/v1/scripts/simulate.tcl \
  -nojournal -log dev/hw/v1/build/integration/sim-vivado.log -tclargs --integrated
```

O [testbench integrado](tb/tb_npu_system_axi.sv) programa a memória por
AXI-Lite, confere as matrizes, bloqueia a saída no `TLAST` e verifica
instruções recusadas, erro de pacote e recuperação. O resultado esperado
é `PASS NPU system`. O [testbench do tile isolado](tb/npu_tile_tb.sv) usa
o mesmo script sem `--integrated`.

Para repetir os sete testes individuais, o tile, o sistema, a convolução da v0
e os testes de software em uma única execução:

```bash
bash dev/hw/v1/scripts/run_regression.sh
```

Os logs ficam em `dev/hw/v1/build/integration/regression/`; a variável
`NPU_REGRESSION_DIR` pode selecionar outro diretório.

Para verificar a multiplicação de uma camada real, rode também:

```bash
bash dev/hw/v1/scripts/simulate_v0_conv.sh
```

O teste usa quatro janelas da imagem MNIST e os três filtros treinados de
5 × 5 da primeira convolução da v0. Ele envia os dados ao sistema integrado,
compara as 16 somas com uma referência Python e verifica a correção do ponto
zero entre a imagem UINT8 da v0 e as entradas INT8 da v1. A correção é aplicada
na referência do teste; ela ainda não é uma operação do hardware. O teste não
executa o bias, as ativações, a rede completa nem YOLO.

Para verificar a serialização, a referência numérica e a estrutura do ioctl
do software no computador, sem uma placa conectada:

```bash
python3 -m unittest discover -s dev/sw/v1/tests -v
```

Para preparar o Block Design e exportar a descrição do hardware:

```bash
vivado -mode batch -source dev/hw/v1/scripts/build_zcu102.tcl \
  -nojournal -log dev/hw/v1/build/integration/prepare-vivado.log \
  -tclargs --integrated --prepare
```

O projeto fica em `dev/hw/v1/build/integration/vivado/npu_v1.xpr`.
O arquivo `dev/hw/v1/build/integration/zcu102_npu_v1_handoff.xsa` contém os
metadados para preparar o Linux. Gere o XSA com bitstream pelo fluxo completo.

```bash
vivado -mode batch -source dev/hw/v1/scripts/build_zcu102.tcl \
  -nojournal -log dev/hw/v1/build/integration/vivado.log -tclargs --integrated
```

O script recria o projeto, implementa o design, confere setup, hold e DRC,
e exporta `dev/hw/v1/build/integration/zcu102_npu_v1.xsa`. Os relatórios
roteados ficam em `dev/hw/v1/build/integration/reports/`. A síntese requer
uma licença que cubra o `xczu9eg`. Use o XSA com bitstream no
[build PetaLinux da v1](../../sw/v1/README.md#montar-a-imagem-petalinux).

O fluxo sem `--integrated` recria a bancada do tile em `build/vivado/npu_tile.xpr`.
Use `npu_v1.xpr` para inspecionar a integração e registre mudanças do
Block Design no Tcl para que a equipe possa recriar o projeto.

## Câmera e GEMM16

A versão `0x00010001` mantém o tile 4 × 4 e acrescenta o
[GEMM16](docs/gemm16.md) e a [OV7670](../camera/README.md).
O PS envia uma instrução por pacote e programa os canais DMA. As unidades
LOAD e STORE dos testes isolados do escalonador são modelos de simulação.

```mermaid
flowchart LR
    Cam["OV7670"] -->|DVP| Cap["Captura RGB565 e FIFO"]
    Cap -->|S2MM| CDMA["DMA da câmera"]
    CDMA --> DDR["DDR do PS"]
    ARM["ARM e executor do grafo"] <-->|Tensores| DDR
    ARM -->|AXI4-Lite| Ctrl["Controle e escalonador"]
    Ctrl -->|0x4100| Tile["Tile 4 × 4"]
    Ctrl -->|0x4101| G["GEMM16"]
    DDR <-->|HP0| DMA["DMA da NPU"]
    DMA <-->|AXI4-Stream| Mux["Seleção do motor"]
    Mux <--> Tile
    Mux <--> G
```

| Base | Bloco | Função na variante com câmera |
| --- | --- | --- |
| `0xA0000000` | `axi_dma_0` | Entrada de 64 bits e resposta de 32 bits da NPU |
| `0xA0010000` | `npu_reset_gpio` | Reinicialização do caminho de cálculo |
| `0xA0020000` | `npu_system_0` | [Programa, versão, estado e erros](docs/npu-control.md) |
| `0xA0030000` | `camera_dma` | Quadro VGA de 614.400 bytes para a DDR |
| `0xA0040000` | `camera_gpio` | Armar, cancelar e acompanhar a captura |

Cada região ocupa 64 KiB. O pico aritmético do GEMM16 é 25,6 GMAC/s
durante o cálculo a 100 MHz. A taxa efetiva depende do transporte dos
painéis, das respostas INT32 e das etapas no PS. O tile e o GEMM16 se
alternam, de modo que seus picos não se somam.

### Reproduzir a variante com câmera

Use o Vivado 2024.2 na raiz do repositório. O primeiro comando verifica a integridade da entrega atual.
Os demais reproduzem o projeto e atualizam **somente** a entrega da variante.

```bash
python3 dev/hw/v1/scripts/release_gemm.py
vivado -mode batch -source dev/hw/v1/scripts/build_zcu102.tcl -tclargs --integrated --camera --gemm
python3 dev/hw/v1/scripts/release_gemm.py --from-build
```

A 100 MHz, a implementação usa 11.982 LUTs, 19.010 FFs, 64 BRAMs e 274 DSPs.
Os [relatórios roteados](releases/camera_gemm/reports/) registram WNS +3,777 ns,
WHS +0,011 ns e WPWS +3,500 ns. Há 285 avisos de DRC, concentrados nos
registradores de pipeline de DSP, e nenhum erro de DRC. Confira os
[avisos de reset e interface de câmera](../camera/README.md#verificações-do-primeiro-boot)
e os [testes do detector](../../sw/v1/yolo/README.md).

O fluxo `--integrated --camera --gemm` escreve em
`dev/hw/v1/build/integration_camera_gemm/` e a publicação verifica o
bitstream, a descrição HWH, a configuração dos DMAs, os endereços, a pinagem,
o roteamento e os tempos. O teste do XSA confirma a integridade dos arquivos.
A validação de hardware exige o [ensaio na ZCU102](../../../doc/zcu102-yolo-camera.md).
O modo `--camera` sozinho, sem `--gemm`, mantém apenas o motor original
quando combinado com `--integrated`.

## Fontes técnicas

- [AMD UG1182, placa ZCU102](https://docs.amd.com/api/khub/documents/rt6tROKcAceWoROXFPMY5w/content)
- [Arm IHI 0051B, AMBA AXI-Stream](https://documentation-service.arm.com/static/64819f1516f0f201aa6b963c)
- [AMD PG021, AXI DMA em modo simples](https://docs.amd.com/r/en-US/pg021_axi_dma/Direct-Register-Mode-Simple-DMA)
- [Jouppi et al., análise de um acelerador matricial e do impacto de memória](https://research.google/pubs/in-datacenter-performance-analysis-of-a-tensor-processing-unit/)

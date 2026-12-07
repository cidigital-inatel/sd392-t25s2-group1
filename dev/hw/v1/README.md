# NPU v1 na ZCU102

Desenvolvimento do G1-CIDigital sob a liderança técnica de Hyago Vieira Lemes
Barbosa Silva. A v0 registra o piloto com a CNN MNIST e a aplicação web. A v1
usa o mesmo modelo de placa para construir um acelerador programável e medir,
por etapas, cálculo, transferências e inferência completa.

## Integração PS/PL

O controle AXI4-Lite permite
carregar instruções. O fetch/decoder entrega as instruções ao scheduler,
que aciona o tile. O Linux configura o DMA e fornece os buffers na DDR.
[Revisão dos PRs](revisao-branches.md).

## Estado verificado em 06/12/2026

O XSim passou nos sete testbenches individuais dos blocos de controle e fluxo,
no tile, no sistema integrado e no teste de convolução com dados da v0.
A simulação integrada verifica os 16 resultados para `K=1`, `13` e `4096`,
além de bloquear a saída no `TLAST`, repetir erros e reiniciar após timeout.
Os testes de software no host passaram com o ioctl simulado. A compilação
PetaLinux do driver e a execução com DMA na placa ainda estão pendentes.

O Vivado 2024.2 concluiu síntese, roteamento e geração do bitstream para o
sistema com 16 PEs. O [XSA da entrega](releases/zcu102_npu_v1.xsa) passou na
verificação de integridade e contém `zcu102_npu_v1.bit`. A 100 MHz, o pior
slack de setup foi de +4,969 ns e o de hold foi de +0,010 ns, sem endpoints em
violação. O design roteado usa 5.009 LUTs, 7.342 registradores, 3 blocos BRAM
e 16 DSPs. A versão anterior do tile usava 32 DSPs no mesmo dispositivo.

O `check_timing` não apontou clocks ou endpoints internos sem restrição. O DRC
registrou 21 avisos e nenhum erro: 16 sobre o pipeline do multiplicador nos
DSPs, quatro sobre possíveis colisões nas memórias internas do AXI DMA e um
sobre redes sem cargas roteáveis. As colisões e o funcionamento real do DMA
ainda precisam ser verificados na integração e na placa; a simulação do
`npu_system_axi` não simula os IPs do PS ou do AXI DMA.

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

Para matrizes maiores, o futuro runtime terá de percorrer blocos de A, B e
C, preencher bordas e agregar as somas parciais de K. O protótipo opera com
INT8 simétrico e acumulação crua. Escalas, zero points, bias, requantização e
ativação fazem parte do fluxo de operadores a integrar.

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

## Evolução para detecção por câmera

1. Dar boot na ZCU102 e validar o programa matricial com o DMA, comparando
   as 16 saídas com a referência em software. Registrar latência e erros.
2. Reduzir movimentação de dados com buffers de blocos de ativação e pesos em
   BRAM, leitura em bursts e reutilização de pesos. Depois medir o ganho
   de buffers duplos e de executar transferência e cálculo em paralelo.
3. Mapear convoluções e multiplicações com um grafo ONNX pequeno para o tile
   e executar os operadores ainda sem unidade dedicada na CPU. Registrar
   quais operadores rodaram em cada lugar e o custo das cópias.
4. Com o pipeline de câmera medido, escalar o arranjo de MACs e avaliar
   largura dos fluxos, interfaces de memória, utilização de DSP/BRAM,
   frequência roteada e latência p50/p95. Uma matriz maior só ajuda quando
   o caminho DDR consegue alimentá-la.

O primeiro alvo por câmera é um detector leve, com operadores candidatos
na PL e medição de FPS, latência de ponta a ponta e qualidade. Segmentar
imagens ou avaliar um VLM exige mapear novos operadores e medir memória,
custo das cópias e desempenho do modelo escolhido.
[Critérios para a aplicação](../../application/v1/README.md).

## Fontes técnicas

- [AMD UG1182, placa ZCU102](https://docs.amd.com/api/khub/documents/rt6tROKcAceWoROXFPMY5w/content)
- [Arm IHI 0051B, AMBA AXI-Stream](https://documentation-service.arm.com/static/64819f1516f0f201aa6b963c)
- [AMD PG021, AXI DMA em modo simples](https://docs.amd.com/r/en-US/pg021_axi_dma/Direct-Register-Mode-Simple-DMA)
- [Jouppi et al., análise de um acelerador matricial e do impacto de memória](https://research.google/pubs/in-datacenter-performance-analysis-of-a-tensor-processing-unit/)

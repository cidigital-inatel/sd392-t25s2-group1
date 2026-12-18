# OV7670 RGB565 na ZCU102 · V1

A câmera usa o mesmo chicote da [V0.1](../v0/src/rtl/ov7670/README.md).
Na V1, o PS arma a captura de
um quadro VGA (640 × 480) e um AXI DMA de câmera grava 614 400 bytes na DDR,
em RGB565 little endian. O acelerador original continua com seu DMA e
seus endereços. A câmera OV7670 usa DVP paralelo para vídeo e SCCB para
configuração. SIOC e SIOD são saídas em dreno aberto.
A V0.1 tem arquitetura e driver próprios para a CNN de dígitos.

## Pinagem

Use **J55 (PL PMOD0)** e **J87 (PL PMOD1)**. J87 é o conector vertical indicado no
guia da placa. O **J160** visível ao lado do J55 é o PMOD do I2C0 do PS e não
recebe a pinagem desta variante. A tabela abaixo usa a numeração dos conectores
na Figura 3-29 e os pinos do FPGA na Tabela 3-31. A última linha dessa tabela
imprime J77.8. A Figura 3-29 mostra PMOD1_7 em J87.8.
[AMD UG1182, páginas 74–77](https://docs.amd.com/api/khub/documents/rt6tROKcAceWoROXFPMY5w/content#page=74).

| OV7670 | Conector | FPGA | Direção do sinal na ZCU102 |
| --- | --- | --- | --- |
| D0 | J55.1 | A20 | Entrada |
| D1 | J55.3 | B20 | Entrada |
| D2 | J55.5 | A22 | Entrada |
| D3 | J55.7 | A21 | Entrada |
| D4 | J55.2 | B21 | Entrada |
| D5 | J55.4 | C21 | Entrada |
| D6 | J55.6 | C22 | Entrada |
| D7 | J55.8 | D21 | Entrada |
| PLK / PCLK | J87.1 | D20 | Entrada |
| HREF | J87.3 | E20 | Entrada |
| VS / VSYNC | J87.5 | D22 | Entrada |
| XCLK | J87.7 | E22 | Saída |
| SCL / SIOC | J87.2 | F20 | Open drain |
| SDA / SIOD | J87.4 | G20 | Open drain |
| RET / RESET# | J87.6 | J20 | Saída |
| PWDN | J87.8 | J19 | Saída |
| GND | J55.9 ou J87.9 | — | Terra comum |
| 3.3V | J55.11 ou J87.11 | — | Alimentação do módulo, conforme sua serigrafia |

Os pinos **9/10 são GND**, e **11/12 são 3,3 V** em ambos os conectores.
Com a placa desligada e se os níveis permitirem ligação direta, separe dez
cabos fêmea–macho para J55 e oito fêmea–fêmea para J87. Use a
[folha de pinagem J55/J87](../../sw/v0/cnn_mnist/docs/pinagem-zcu102-v0.1.pdf)
da V0.1 apenas para conferir a fiação. Os comandos da V1 estão abaixo.
Identifique o pino 1 na placa e os nomes na face da câmera antes de montar o
chicote, pois o conector parece espelhado quando visto pelo verso.

**Confirme os níveis do módulo antes de conectar os sinais.** O banco 47 dos
PMODs é LVCMOS33. O chip OV7670 especifica DOVDD de 1,7 a 3,0 V. O rótulo `3.3V`
da alimentação do módulo não informa o nível dos sinais. Se o módulo não
garantir compatibilidade com 3,3 V nos sinais, use tradutores apropriados à
direção e frequência do DVP e aos sinais de controle. Dimensione os pull-ups de
SCCB para cada lado de acordo com o tradutor e a tensão do sensor. Não use
pull-up de 3,3 V direto no SCCB do sensor sem confirmar a tolerância.
[Ficha técnica da OmniVision](https://www.olimex.com/Products/Components/Camera/CAMERA-OV7670/resources/OV7670.pdf#page=5).

Na bancada, use fios curtos e terra comum. Após confirmar a interface elétrica,
verifique XCLK (~25 MHz), SIOC (~100 kHz), saída de RESET# após a inicialização e
PCLK de até ~12,5 MHz. O RTL sobreamostra DVP a ~100 MHz. Verifique PCLK no
osciloscópio antes de aumentar a taxa. `config_done` indica que a ROM terminou a
sequência de escritas. O controlador SCCB desta variante libera o nono bit
de cada byte e não lê ACK nem PID. A captura de uma imagem com as dimensões esperadas é o
teste de funcionamento do sensor.

## Simulação da captura

Com Vivado 2024.2 no PATH, Python e Pillow, execute na raiz do repositório.

```bash
python3 dev/hw/camera/sim/simulate_frame.py
python3 dev/hw/camera/sim/simulate_frame.py \
    --input dev/application/v1/test/00001__1024__1648___3296.png \
    --output /tmp/v1-camera-pcb.rgb565
python3 dev/sw/camera/capture.py --device /tmp/v1-camera-pcb.rgb565 --output /tmp/quadro.png
python3 -m unittest discover -s dev/sw/camera/tests -v
```

O primeiro comando testa as 73 escritas SCCB, XCLK, a ordem RGB565, os sinais
TKEEP e TLAST, uma linha curta, pausas no AXI-Stream, cancelamento e um
quadro VGA sintético. O segundo adapta a foto à tela VGA com margens cinza,
converte para RGB565 e envia pelo barramento DVP simulado. A saída é montada
a partir das palavras AXI aceitas pelo receptor e comparada byte a byte com
a entrada. O arquivo resultante serve como `--camera-device` no servidor
[YOLO](../../sw/v1/yolo/README.md) para repetir o quadro da PCB sem uma câmera.

O XSim 2024.2 passou nos dois cenários em 17/12/2026. Cada quadro válido
gerou 153.600 palavras, 614.400 bytes e um TLAST. O teste verifica o RTL
até a saída AXI-Stream. As transferências de DMA, os níveis de sinal e a
captura real precisam de validação na placa.

## Integração e bancada

O script [build_zcu102.tcl](../v1/scripts/build_zcu102.tcl) inclui a câmera
com `--integrated --camera`. Para a variante com GEMM, acrescente `--gemm`. Use o [guia de integração](../../../doc/zcu102-yolo-camera.md)
para selecionar o XSA, montar o SD e iniciar o detector. Na ZCU102, faça
primeiro uma captura isolada em uma sala bem iluminada.

```bash
sudo modprobe ov7670_frame
ls -l /dev/ov7670-frame
sudo python3 /usr/share/ov7670/capture.py --repeat 20 --output /tmp/quadro.png
sudo dmesg | grep -Ei 'a0030000|a0040000|ov7670'
```

A ferramenta salva o último quadro e mede p50 e p95 da leitura com conversão
para RGB. A gravação do PNG e a inferência ficam fora desse intervalo.
Confira foco, cores e orientação antes de iniciar a detecção. Em caso de
timeout, confira VSYNC, HREF, PCLK e os pull-ups de SCCB. O driver informa
o estado da captura no log do kernel. Em caso de erro de leitura, verifique
o tamanho e a conexão dos fios. Os objetos `ov7670_frame.o` e `npu_tile_dma.o`
compilaram juntos para ARM64 com linux-xlnx 6.6.40 e W=1. Um teste com
`dtc` verificou a aplicação dos dois fragmentos num device tree mínimo.
A imagem PetaLinux e o device tree gerado do XSA requerem teste próprio.

### Verificações do primeiro boot

O Vivado 2024.2 sinalizou `CRITICAL WARNING [BD 41-1347]` na entrada
`camera_fifo/s_axis_aresetn`. O Block Design classifica a origem como
assíncrona. O [RTL](rtl/ov7670_frame_dma.v) registra `fifo_aresetn` na borda
de subida do mesmo `pl_clk0` que alimenta a FIFO. A expressão combina o reset
periférico e o bit de cancelamento do GPIO, também no domínio da PL.
A simulação verifica a duração do cancelamento e o descarte da palavra
pendente, sem modelar o IP da FIFO. No checkpoint roteado, o registrador de
origem e o primeiro estágio de `xpm_cdc_sync_rst` da FIFO usam `clk_pl_0`
de 100 MHz. O relatório desse caminho indica `False Path`. Portanto, os
slacks globais não validam a liberação do reset. Os dois avisos `RPBF-3`
correspondem a SIOC e SIOD, implementados como `OBUFT` sem leitura de retorno.
Na bancada, confira uma captura após boot e outra após interrupção de
quadro ou timeout. Se necessário, observe `fifo_aresetn`, `TVALID`, `TREADY`
e `TLAST` com ILA. Não desconecte a câmera com a placa energizada.

No [driver Xilinx 2024.2](https://github.com/Xilinx/linux-xlnx/blob/xlnx_rebase_v6.6_LTS_2024.2/drivers/dma/xilinx/xilinx_dma.c),
o primeiro canal S2MM é `max_channels / 2`. Para AXI DMA simples são dois
índices por controlador. Mesmo com MM2S desativado em `camera_dma`, o RX da
câmera usa índice 1. A NPU usa os canais 0 e 1 do outro controlador,
`axi_dma_0`. No device tree do cartão, confirme que o nó em `0xA0040000`
referencia o DMA em `0xA0030000` e que existe um filho S2MM com interrupção.
A linha `s2mm_introut` entra em `pl_ps_irq1[0]`. Verifique o incremento
da interrupção de captura durante leituras consecutivas.

```bash
sudo cat /proc/iomem | grep -Ei 'a00[0-4]0000'
grep -Ei 'dma|a0030000' /proc/interrupts
sudo npu-v1-test --device /dev/npu_tile --repeat 20
sudo python3 /usr/share/ov7670/capture.py --repeat 20 --output /tmp/quadro2.png
grep -Ei 'dma|a0030000' /proc/interrupts
sudo npu-v1-test --device /dev/npu_tile --repeat 20
```

O autoteste da NPU deve continuar passando após capturas sucessivas.
Compare os quadros, os tempos de captura e a saída de `dmesg`.

## Contrato de captura

| Bloco | Endereço | Operação |
| --- | --- | --- |
| `camera_dma` | `0xA0030000` | DMA simples S2MM, `dmas = <&camera_dma 1>`, pacote de 614 400 bytes |
| `camera_gpio` | `0xA0040000` | GPIO de dois canais, controle no `+0x0`, estado no `+0x8` |

No controle, uma borda de subida no bit 0 arma um quadro. O bit 1 cancela uma
captura e limpa a FIFO quando mantido em 1 por pelo menos 16 ciclos PL. Termine
a transação DMA antes de cancelar. No estado, os bits 0 a 3 indicam,
respectivamente, sequência SCCB concluída, captura ocupada, erro e fim do
stream. O estado de fim é limpo quando o RTL aceita um novo armamento.

O DMA deve estar armado antes do GPIO. Cada amostra RGB565 contém R nos bits
15:11, G nos bits 10:5 e B nos bits 4:0. O primeiro pixel de cada par ocupa os
16 bits menos significativos da palavra. O RTL produz um `TLAST` ao fim de
cada quadro válido. Caso falte uma linha ou ocorra overflow, a captura rejeita
o quadro e o software deve tratar o erro ou timeout.

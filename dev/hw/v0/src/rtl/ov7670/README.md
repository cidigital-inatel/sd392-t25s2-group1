# V0.1 · OV7670 e CNN MNIST na ZCU102

A implementação de André Silva ([efb21e4](https://github.com/cidigital-inatel/sd392-t25s2-group1/commit/efb21e4))
foi adaptada para o driver DMA32 da V0, com nova pinagem de controle e SCCB em dreno aberto.
A câmera fica entre a FIFO de entrada e a CNN. O modo inicial aceita os desenhos da V0.

```text
DMA MM2S → FIFO 0 → ov7670_0 → CNN → ov7670_0 → FIFO 1 → DMA S2MM
                       ↑
                 OV7670 via DVP
```

## Ligações exclusivas desta revisão

**A pinagem J87 mudou em relação ao protótipo de André.** Confira os fios com a
placa desligada antes de conectar. A serigrafia PLK da câmera indica PCLK.
O [XDC da V0.1](../../xdc/zcu102_ov7670.xdc) usa J55 e J87 da PL.
O J160 ao lado do J55 é o conector I²C do PS. Confira a orientação na
[figura 3-29 e tabela 3-31 do guia AMD UG1182](https://docs.amd.com/api/khub/documents/rt6tROKcAceWoROXFPMY5w/content#page=74).
Na tabela, J77.8 é uma inconsistência de impressão da última linha. A figura identifica J87.8.

### Lista para a bancada

Para o módulo da foto com pinos macho, se os níveis permitirem ligação direta,
separe **10 cabos fêmea–macho** para J55 (fêmea na borda) e **8 fêmea–fêmea**
para J87 (macho vertical). Todos os terminais na câmera são fêmea.
Use cabos curtos e leve também multímetro e os tradutores de nível necessários.
A tabela segue os números de contato, não a posição aparente em uma foto.

| Pino | J55 · dados e alimentação | FPGA | J87 · sincronismo e controle | FPGA | Direção na ZCU102 em J87 |
|---|---|---|---|---|---|
| 1 | D0 | A20 | PLK / PCLK | D20 | Entrada |
| 2 | D4 | B21 | SCL / SIOC | F20 | Dreno aberto |
| 3 | D1 | B20 | HREF | E20 | Entrada |
| 4 | D5 | C21 | SDA / SIOD | G20 | Dreno aberto |
| 5 | D2 | A22 | VS / VSYNC | D22 | Entrada |
| 6 | D6 | C22 | RET / RESET# | J20 | Saída |
| 7 | D3 | A21 | XCLK | E22 | Saída |
| 8 | D7 | D21 | PWDN | J19 | Saída |
| 9 | GND | — | Livre ou segundo GND | — | Terra |
| 10 | Livre | — | Livre | — | — |
| 11 | 3,3 V se compatível | — | Livre | — | — |
| 12 | Livre | — | Livre | — | — |

**Não use a ligação antiga de J87.1 em XCLK e J87.7 em PCLK.** As duas saídas
de clock poderiam entrar em conflito. Mantenha J160 livre. Identifique os pinos
pelo nome na face do sensor. O verso espelha a disposição do conector.

Todos os dados em J55 entram na PL. Os contatos 9 e 10 são GND, e 11 e 12
são 3,3 V. Confira o pino 1 na placa, use terra comum e fios curtos.
O banco 47 opera em LVCMOS33. **Confirme a tensão de alimentação e a tolerância
de cada sinal do módulo antes de energizar.** A inscrição 3,3 V da placa do
sensor não garante essa tolerância. A [folha de dados do OV7670](https://www.olimex.com/Products/Components/Camera/CAMERA-OV7670/resources/OV7670.pdf#page=5)
especifica 1,7 a 3,0 V para a alimentação de E/S do chip. Consulte o esquema da
placa adaptadora para saber se ela já converte níveis. Na dúvida, não ligue
diretamente. Para XCLK, RESET# e PWDN, verifique a conversão da PL para o
sensor. Para D0–D7, PCLK, HREF e VSYNC, verifique a direção inversa. Use
componentes capazes de preservar as bordas e a fase dos clocks e dados.
SIOC e SIOD precisam de pull-ups externos aos pinos da FPGA, dimensionados
para as tensões de cada lado. Verifique se o módulo já os possui. Não há
pull-ups habilitados pelo XDC.

## Processamento

A câmera opera em VGA YUYV, com XCLK e PCLK de 12,5 MHz (cerca de 15 quadros/s). O bloco usa o
recorte central de 448 × 448, calcula a média do Y em blocos de 16 × 16 e obtém 28 × 28. Depois
inverte (tinta escura vira traço claro, como no MNIST) e estica o contraste. PCLK é amostrado a
100 MHz e não é usado como clock.

O enquadramento depende da estabilidade de D[7:0], HREF e VSYNC ao redor de
PCLK. As entradas passam por sincronizadores e o XDC declara caminhos
assíncronos. Verifique XCLK, PCLK, fase dos dados e integridade do quadro na
placa. Os relatórios internos de timing e CDC não validam o chicote.

## Simular e gerar a entrega

Na raiz do repositório com Tcl 8.6 e o ambiente Vivado 2024.2 ativo, execute em ordem.

```bash
tclsh dev/hw/v0/src/tcl/sim_ov7670.tcl
vivado -mode batch -source dev/hw/v0/src/tcl/finalize_zcu102_cnn_ov7670.tcl
python3 dev/sw/v0/cnn_mnist/release_hardware.py --ov7670 --from-build
python3 dev/sw/v0/cnn_mnist/release_hardware.py --ov7670
python3 dev/sw/v0/cnn_mnist/release_hardware.py
```

Para preparar o pacote de transferência, execute
`bash dev/sw/v0/cnn_mnist/scripts/package_ov7670.sh` após verificar a entrega.

A simulação exige PASS em `dev/hw/v0/build/ov7670_test/sim.log`.
O Vivado trabalha em uma cópia em `.synth/`, com uma síntese por vez.
A saída fica em `dev/hw/v0/build/cnn_ov7670_delivery/`. O verificador
confere bitstream, HWH, GPIO, DMA, FIFO e relatórios antes de publicar
em `dev/hw/v0/releases/ov7670/`. Mantenha a opção `--ov7670` ao publicar
a V0.1. A execução sem opções apenas verifica a V0 original.

## Registradores

`0xA0020000` é o controle, `0xA0020008` é o estado.

| Controle | Função | Inicial |
| --- | --- | --- |
| 0 | 0: DMA; 1: câmera | 0 |
| 1 | Disparo, na subida | 0 |
| 2 | 1: traço escuro em fundo claro | 1 |
| 3 | Ordem dos bytes. 0: YUYV; 1: UYVY | 0 |
| 4, 5 | Espelho horizontal e inversão vertical; exigem pulso no bit 6 | 0 |
| 6 | 1: mantém a câmera em reset; a descida reconfigura | 0 |
| 11:8 | Piso, em 1/16 da faixa (máximo 10): aumente se o fundo aparecer | 7 |
| 23:16 | Contraste mínimo | 40 |

| Estado | Função |
| --- | --- |
| 0 | Configuração terminada |
| 1 | PID 0x76 lido: a câmera respondeu |
| 2 | Algum byte sem ACK |
| 3 | Captura em andamento |
| 4 | Pouco contraste |
| 5 | Quadro incompleto |
| 15:8 | Contador de quadros |
| 23:16, 31:24 | Y mínimo e máximo da última captura |

## Protocolo do driver

No Linux, use os ioctls de /dev/cnn_mnist. O driver realiza as operações abaixo sob exclusão mútua.

1. Confira os bits 0 e 1 do estado.
2. Arme o S2MM com **785 bytes**.
3. Escreva `0x00280705`, `0x00280707` e `0x00280705` no controle.
4. Receba 784 pixels e 1 byte de resultado: bits 3:0 = classe; bit 7 = pouco contraste (ignore a classe).

Zerar o bit 0 cancela a espera por um quadro. Se o S2MM já estiver armado, reinicie também o DMA.
O driver e a aplicação Linux já usam esse protocolo: veja o
[guia da câmera](../../../../../sw/v0/cnn_mnist/docs/v0.1-ov7670.md).

`src/sw/ov7670_test.c` é um teste standalone (Vitis) que mostra a imagem na UART.

## Diagnóstico

| Sintoma | Verificar |
| --- | --- |
| PID sem resposta | VCC, GND, SIOC/SIOD trocados, pull-up, XCLK |
| PID correto, contador parado | PWDN, RESET, VSYNC |
| Contador anda, quadro incompleto | PCLK, HREF, comprimento dos fios |
| Imagem sem forma | Ordem de D0 a D7; bit 3 do controle |
| Imagem correta, classe errada | Centralize o dígito, use caneta grossa e luz uniforme |

A CNN foi treinada com dígitos MNIST centralizados, e o hardware não recentraliza a imagem. A
aplicação web faz isso no Linux.
A acurácia com imagens reais da câmera ainda não foi medida.

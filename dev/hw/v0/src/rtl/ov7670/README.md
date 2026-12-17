# OV7670 na ZCU102

A câmera entra entre o FIFO de entrada e a CNN. O caminho original pelo DMA continua disponível.

```text
DMA MM2S -> FIFO 0 -> ov7670_0 -> CNN -> ov7670_0 -> FIFO 1 -> DMA S2MM
                        ^
                     OV7670
```

**Situação:** simulado com a CNN e os pesos reais. Síntese, timing no Vivado e teste na placa estão pendentes.

## Ligações

Na foto do manual, J55 e J87 têm o número 19. O número 20 é o J160 (I2C0), que não serve: não tem
os sinais de vídeo, e o endereço da câmera (0x21) já pertence a um expansor da placa.

J20 e J19 são pinos do FPGA (PMOD1_6 e PMOD1_7), não conectores. Eles levam o SCCB; os outros
14 sinais usam o restante dos conectores PMOD **J55** e **J87** (UG1182 v1.6, tabela 3-31).

| OV7670 | Conector | Pino FPGA | | OV7670 | Conector | Pino FPGA |
| --- | --- | --- | --- | --- | --- | --- |
| D0 | J55.1 | A20 | | XCLK | J87.1 | D20 |
| D1 | J55.3 | B20 | | VSYNC | J87.3 | E20 |
| D2 | J55.5 | A22 | | HREF | J87.5 | D22 |
| D3 | J55.7 | A21 | | PCLK | J87.7 | E22 |
| D4 | J55.2 | B21 | | RESET | J87.2 | F20 |
| D5 | J55.4 | C21 | | PWDN | J87.4 | G20 |
| D6 | J55.6 | C22 | | SIOC | J87.6 | **J20** |
| D7 | J55.8 | D21 | | SIOD | J87.8 | **J19** |

Alimentação: pela convenção PMOD, nessa numeração 9 e 10 são GND e 11 e 12 são 3,3 V. O trecho do
manual consultado não lista esses quatro pinos: confirme no esquemático ou com multímetro.

- Ligue o GND primeiro, com a placa desligada. Nunca use 5 V.
- O datasheet do sensor limita a operação de DOVDD a 3,0 V. Confira se o módulo aceita 3,3 V.
- SIOD precisa de pull-up. Se o módulo não tiver, use 4,7 kΩ para 3,3 V; o pull-up interno é fraco.
- Use fios curtos (até cerca de 15 cm), principalmente em PCLK e XCLK.

## Processamento

A câmera opera em VGA YUYV, com XCLK e PCLK de 12,5 MHz (cerca de 15 quadros/s). O bloco usa o
recorte central de 448 × 448, calcula a média do Y em blocos de 16 × 16 e obtém 28 × 28. Depois
inverte (tinta escura vira traço claro, como no MNIST) e estica o contraste. PCLK é amostrado a
100 MHz e não é usado como clock.

## Gerar o XSA

```powershell
& 'C:\Xilinx\Vivado\2024.2\bin\vivado.bat' -mode batch -source dev/hw/v0/src/tcl/finalize_zcu102_cnn_ov7670.tcl
```

O script trabalha em uma cópia em `.synth/` e grava `dev/hw/v0/build/cnn_ov7670_delivery/zcu102_cnn_ov7670.xsa`.
Para conferir e publicar em `releases/ov7670/`, use `release_hardware.py --ov7670 --from-build`.
O `ai_fpga.xpr` original não é alterado. O XSA em `releases/` é o da v0, **sem** câmera.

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

## Uso pelo software

1. Confira os bits 0 e 1 do estado.
2. Arme o S2MM com **785 bytes**.
3. Escreva `0x00280705`, `0x00280707` e `0x00280705` no controle.
4. Receba 784 pixels e 1 byte de resultado: bits 3:0 = classe; bit 7 = pouco contraste (ignore a classe).

Zerar o bit 0 cancela a espera por um quadro. Se o S2MM já estiver armado, reinicie também o DMA.
O driver e a aplicação Linux já usam esse protocolo: veja o
[guia da câmera](../../../../../sw/v0/cnn_mnist/README.md#câmera-ov7670-opcional).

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

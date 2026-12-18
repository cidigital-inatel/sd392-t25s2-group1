# Aplicação V1 na ZCU102

A aplicação detecta componentes de placas de circuito impresso a partir de uma
foto ou da OV7670. O YOLO11n distingue resistores, capacitores, diodos,
transistores e circuitos integrados. Para concluir que uma peça está ausente,
deslocada ou incorreta, será preciso comparar as detecções com uma montagem de
referência ou treinar um modelo com rótulos de defeito.

## De onde partir

| Objetivo | Guia |
| --- | --- |
| Conferir pesos, exportador e classes | [Modelo](model/README.md) e [exportação original](docs/Documentacao_Exportacao_ONNX_YOLO_PCB.md) |
| Reproduzir as caixas no PC ou experimentar outro grafo | [Detector e simulação do GEMM16](../../sw/v1/yolo/README.md) |
| Preparar o SD e testar na ZCU102 | [Roteiro da V1 com câmera](../../../doc/zcu102-yolo-camera.md) |
| Entender a divisão de trabalho entre PS e PL | [Integração em RTL](../../hw/v1/README.md#câmera-e-gemm16) e [protocolo DMA](../../hw/v1/docs/gemm16.md) |

## Caminho da imagem

1. O controlador SCCB configura a OV7670. O receptor paralelo DVP entrega
   614.400 bytes RGB565 por quadro VGA ao DMA da câmera. O Linux lê
   `/dev/ov7670-frame`. O upload de PNG ou JPEG dispensa o sensor.
2. O ARM converte a imagem para RGB, preserva a proporção, completa as bordas
   com cinza de valor 114 e produz um tensor NCHW em FP32 na escala de 0 a 1.
3. O executor lê o plano NPZ, divide o trabalho em painéis INT8 e chama
   `/dev/npu_tile`. O GEMM16 calcula os produtos de 81 convoluções densas e
   dois MatMul. O ARM recompõe os resultados FP32, executa as sete convoluções
   por canal e os demais operadores e faz o pós-processamento.
4. O servidor associa caixas às coordenadas da imagem original, aplica o
   limiar de confiança e a supressão de caixas sobrepostas por classe (NMS).
   O navegador apresenta as detecções, os tempos e o backend selecionado.

## O que já foi comparado

O ensaio usa a [foto da PCB](test/00001__1024__1648___3296.png) convertida
para o [quadro de referência VGA](../../sw/v1/yolo/fixtures/pcb-vga.png)
pelo fluxo de simulação RGB565. Em 640 × 480, com confiança 0,25 e IoU 0,70,
as execuções FP32 e INT8 produziram cinco caixas. O ensaio com RTL comparou
os acumuladores INT32 dos 449 pacotes. Há também um teste de classificação
com os dígitos 1 e 3 que reutiliza os pesos do MNIST no mesmo motor.

A captura real, o novo DMA, a inferência completa no ARM com a PL e a taxa
de quadros na ZCU102 ainda aguardam o teste físico desta variante. A V1
original tem [medições do tile 4 × 4](../../sw/v1/README.md#resultado-na-bancada).

## Critérios para a demonstração e para novos modelos

- Compare FP32, emulação INT8 e NPU com as mesmas imagens, resolução, classes
  e limiares. Registre os hashes do ONNX e XSA e a versão do software.
- Avalie mAP e resultados por classe no conjunto rotulado. A contagem em um
  quadro serve para a regressão funcional. Confira em especial as peças pequenas.
- Meça a captura, os tempos p50/p95 da inferência, a taxa sustentada no
  navegador e os erros de DMA. Separe o tempo de chamadas ao GEMM16, já
  incluído na inferência, do tempo dos demais operadores.
- Para outra rede, confira opset, dimensões, operadores e limites do
  [executor](../../sw/v1/yolo/gemm_runtime.py). Teste o tensor com
  [run_graph.py](../../sw/v1/yolo/run_graph.py) antes de adaptar as entradas,
  saídas e métricas da aplicação. A interface web espera a saída das cinco
  classes de PCB.

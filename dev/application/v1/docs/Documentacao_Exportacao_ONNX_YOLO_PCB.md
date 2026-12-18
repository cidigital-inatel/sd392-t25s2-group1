# Documentação técnica — Exportação e validação ONNX do YOLO11n para detecção de componentes em PCBs

## 1. Objetivo

Este documento complementa o [notebook de treinamento](Documentacao_Treinamento_YOLO_PCB.ipynb), que descreve a preparação do dataset e o treinamento do YOLO11n para detectar componentes eletrônicos em placas de circuito impresso (PCB).

O objetivo desta etapa é registrar a exportação do modelo treinado em PyTorch (`.pt`) para o formato ONNX (`.onnx`), descrever as características do arquivo exportado e documentar a validação inicial com ONNX Runtime.


## 2. Modelo utilizado

Foi utilizado o melhor checkpoint do treinamento de cinco classes:

`yolo11n_pcb_personalizado_5classes_best.pt`

Classes de detecção:

| ID | Classe |
|---:|---|
| 0 | resistor |
| 1 | capacitor |
| 2 | diodo |
| 3 | transistor |
| 4 | circuito_integrado |


## 3. Ambiente e ferramentas de exportação

Parâmetros registrados na etapa de exportação:

| Item | Valor |
|---|---|
| Framework | Ultralytics |
| Versão Ultralytics | 8.4.239 |
| Python | 3.13.18 |
| PyTorch | 2.14.1+cu130 |
| Ambiente de exportação | Google Colab |
| GPU disponível | NVIDIA Tesla T4 |
| Formato de saída | ONNX |
| Opset ONNX | 17 |
| Precisão exportada | FP32 |
| Batch | 1 |
| Resolução de entrada | 640 × 640 |
| Dimensão dinâmica | Desativada |
| Simplificação do grafo | Ativada |

**Observação:** a resolução de exportação ONNX registrada nesta etapa é 640 × 640. Ela é uma configuração específica do artefato exportado e não deve ser confundida com a resolução de 1024 utilizada em etapas do notebook de treinamento e inferência.

## 4. Procedimento de exportação

O exemplo abaixo reproduz os parâmetros registrados no Colab. Para o ensaio atual, use o [ONNX já exportado](../model/README.md) para preservar o hash de referência.

```python
from ultralytics import YOLO

caminho_modelo = (
    "/content/drive/MyDrive/Projeto_PCB/modelos/"
    "yolo11n_pcb_personalizado_5classes_best.pt"
)

modelo = YOLO(caminho_modelo)

arquivo_onnx = modelo.export(
    format="onnx",
    imgsz=640,
    batch=1,
    dynamic=False,
    simplify=True,
    opset=17
)

print(arquivo_onnx)
```

O procedimento carrega o checkpoint treinado e gera uma representação ONNX com entrada de tamanho fixo, batch unitário e opset 17.

O arquivo `.pt` original deve ser mantido. O ONNX é um artefato adicional, destinado à interoperabilidade e aos testes de execução em outro runtime.

## 5. Características do arquivo ONNX

A inspeção do grafo exportado registrou as seguintes características:

| Característica | Resultado |
|---|---|
| Opset | 17 |
| Nome da entrada | `images` |
| Formato da entrada | `[1, 3, 640, 640]` |
| Nome da saída | `output0` |
| Formato da saída | `[1, 9, 8400]` |
| Inicializadores | 196 |
| Nós no grafo | 320 |
| Operadores Conv | 88 |
| Tamanho aproximado do arquivo | 10,67 MB |

A entrada `[1, 3, 640, 640]` representa um batch de uma imagem, com três canais de cor e resolução de 640 × 640 pixels.

A saída `[1, 9, 8400]` contém 9 valores por posição de predição: 4 valores relacionados às coordenadas da caixa e 5 pontuações correspondentes às classes treinadas. Existem 8400 posições de predição na saída.

### 5.1 Operadores identificados

O inventário do grafo registrou:

| Operador | Quantidade |
|---|---:|
| Conv | 88 |
| Mul | 79 |
| Sigmoid | 78 |
| Concat | 21 |
| Add | 16 |
| Reshape | 11 |
| Split | 10 |
| MaxPool | 3 |
| Transpose | 3 |
| MatMul | 2 |
| Softmax | 2 |
| Resize | 2 |
| Slice | 2 |
| Sub | 2 |
| Div | 1 |

A quantidade representa nós presentes no grafo ONNX. Ela não corresponde diretamente ao número de operações executadas por imagem, ao número de MACs ou ao custo de hardware.

## 6. Validação inicial com ONNX Runtime

Após a exportação, o modelo ONNX foi carregado e executado utilizando ONNX Runtime.

Ambiente registrado no teste:

| Item | Valor |
|---|---|
| Runtime | ONNX Runtime 1.32.0 |
| Provedor de execução | CPUExecutionProvider |
| Formato do modelo | ONNX FP32 |

Foi utilizada a mesma imagem como entrada para a inferência PyTorch e para a inferência ONNX Runtime. Os resultados foram associados por classe e sobreposição das caixas delimitadoras, utilizando IoU (*Intersection over Union*).

### 6.1 Resultados observados

| Indicador | Resultado |
|---|---:|
| Detecções no PyTorch | 18 |
| Detecções no ONNX Runtime | 18 |
| Detecções associadas | 18 |
| IoU médio das caixas associadas | 0,9777 |
| IoU mínimo | 0,8582 |
| Associações com IoU ≥ 0,95 | 15 de 18 |
| Diferença média de confiança | 0,00868 |

A ordem das detecções pode variar entre os formatos, sem que isso represente necessariamente divergência do modelo. Por esse motivo, a comparação foi feita associando as detecções por classe e sobreposição das caixas, em vez de comparar apenas a posição de cada detecção na lista.

Os resultados indicam boa correspondência entre PyTorch e ONNX Runtime para a imagem avaliada.

**Limitação:** esta verificação foi realizada em uma única imagem. Portanto, ela constitui uma validação funcional inicial da exportação, mas não comprova equivalência estatística em todo o conjunto de teste.

## 7. Pré-processamento e pós-processamento

Para que uma aplicação utilize corretamente o modelo ONNX, é necessário manter compatibilidade entre o tratamento da imagem usado na referência PyTorch e o tratamento aplicado antes da inferência ONNX.

O fluxo geral é:

```text
Imagem capturada
      |
      v
Pré-processamento
(redimensionamento e normalização)
      |
      v
Tensor de entrada
[1, 3, 640, 640]
      |
      v
Modelo YOLO11n em ONNX
      |
      v
Saída bruta
[1, 9, 8400]
      |
      v
Decodificação das caixas
e interpretação das classes
      |
      v
Filtro por confiança e NMS
      |
      v
Detecções finais
(classe, confiança e bounding box)
```

A implementação em [pcb_yolo.py](../../../sw/v1/yolo/pcb_yolo.py) usa RGB,
redimensionamento bilinear, preenchimento de valor 114 e divisão por 255.
A saída bruta contém centros, larguras e alturas das caixas, seguidos de
cinco pontuações de classe. O pós-processamento aplica confiança mínima
de 0,25 e NMS por classe com IoU de 0,70 por padrão.

## 8. Implantação na ZCU102

### Qual exportação usar

O projeto usa o ONNX FP32 gerado na seção 4. A escolha depende do acelerador
programado na PL. A [documentação da Ultralytics](https://docs.ultralytics.com/integrations/xilinx#deploying-on-other-amd-xilinx-targets)
destina `format="xilinx"` à NPU dos dispositivos Versal AI Edge Gen 2.

| Alvo | Fluxo de execução |
| --- | --- |
| NPU própria da V1 na ZCU102 | ONNX FP32 → plano NPZ → executor Python → pacotes INT8 via `/dev/npu_tile` |
| IP AMD DPUCZDX8G na ZCU102 | Quantização e compilação para a arquitetura definida em `arch.json` → `.xmodel` → VART, conforme o [guia da AMD](https://docs.amd.com/r/en-US/ug1414-vitis-ai/Compiling-for-DPU) |

O XSA da V1 contém a lógica GEMM16. A aplicação usa o protocolo desse motor,
sem precisar de uma nova exportação pela Ultralytics ou de um arquivo
`.xmodel`. O NPZ armazena o grafo e as constantes. O executor quantiza os
pesos densos por filtro e as entradas por janela. Os acumuladores INT32 voltam
ao ARM, que recupera os valores FP32 entre operadores.

### Formas e resultados

O [adaptador de dimensões](../../../sw/v1/yolo/pcb_shape.py) ajusta em memória
a atenção, a distribuição das distâncias das caixas (DFL) e as grades de
detecção deste ONNX. O arquivo exportado continua com 640 × 640.

| Entrada da rede | Saída bruta | Pacotes GEMM16 | Caixas no quadro VGA de referência |
| --- | --- | ---: | ---: |
| `[1,3,640,640]` | `[1,9,8400]` | 579 | 4 |
| `[1,3,480,640]` | `[1,9,6300]` | 449 | 5 |
| `[1,3,256,320]` | `[1,9,1680]` | 155 | 3 |

A seção 6 registra o teste original de exportação com 18 caixas. A tabela
acima usa um [quadro RGB565 convertido para PNG](../../../sw/v1/yolo/fixtures/pcb-vga.png)
para comparar FP32 e INT8 após simular a captura. As duas execuções
produziram as mesmas contagens em cada tamanho. As diferenças de entrada
impedem usar a contagem do ensaio original como critério para a câmera.

## 9. Estado da validação

O grafo foi verificado com `onnx.checker.check_model`. Na simulação, o motor
GEMM16 produziu resultados idênticos à referência inteira em todos os pacotes
das três resoluções. Essa verificação cobre a aritmética dos produtos
quantizados. Ainda é preciso avaliar a qualidade no conjunto rotulado,
a captura real e o desempenho da inferência na ZCU102.
Consulte o [guia de reprodução](../../../sw/v1/yolo/README.md) e o
[roteiro da bancada](../../../../doc/zcu102-yolo-camera.md).

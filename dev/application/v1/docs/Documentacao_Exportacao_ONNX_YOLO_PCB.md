# Documentação técnica — Exportação e validação ONNX do YOLO11n para detecção de componentes em PCBs

## 1. Objetivo

Este documento complementa o notebook `Documentacao_Treinamento_YOLO_PCB.ipynb`, que descreve a preparação do dataset e o treinamento do YOLO11n para detectar componentes eletrônicos em placas de circuito impresso (PCB).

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

A exportação foi realizada utilizando a API da Ultralytics:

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

O pré-processamento deve reproduzir as convenções esperadas pelo modelo, incluindo ordem dos canais, escala dos pixels, redimensionamento e preenchimento (*letterbox*, quando aplicável).

A saída ONNX não deve ser interpretada diretamente como uma lista final de objetos sem a etapa de decodificação e pós-processamento.

No primeiro teste de integração, recomenda-se manter o pré-processamento e o pós-processamento na CPU, isolando a avaliação do modelo ONNX. A integração desses estágios à plataforma embarcada deve ser documentada separadamente

## 9. Conclusão

O checkpoint YOLO11n treinado para cinco classes de componentes eletrônicos foi exportado para ONNX FP32, com opset 17, batch 1 e entrada fixa de 640 × 640 pixels.

A inspeção identificou a entrada `images` com formato `[1, 3, 640, 640]` e a saída `output0` com formato `[1, 9, 8400]`. O grafo contém 320 nós e não incorpora NMS.

A execução inicial no ONNX Runtime, utilizando CPUExecutionProvider, apresentou 18 detecções correspondentes às obtidas no PyTorch para a imagem avaliada, com IoU médio de 0,9777. A validação em todo o conjunto de teste e a integração com FPGA permanecem como etapas futuras.

---


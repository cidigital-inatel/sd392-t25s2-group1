# Pesos e grafo do detector de PCB

| Arquivo | Uso | SHA-256 |
| --- | --- | --- |
| [Checkpoint PyTorch](yolo11n_pcb_personalizado_5classes_best.pt) | Treinamento e nova exportação | `c46a0b6e73258a275ab46fe5c4074ffb4db63f5caef8f0366f916e9bb595ad7d` |
| [ONNX FP32](yolo11n_pcb_personalizado_5classes_best.onnx) | Referência no PC e entrada do conversor da NPU | `696fde9fd13ff301214ac0983e04a9cfecbe868608808b0829b8e9b9cc03cd63` |

A [exportação original](../docs/Documentacao_Exportacao_ONNX_YOLO_PCB.md)
usa `format="onnx"`, opset 17, batch 1, dimensões fixas e saída sem NMS.
O [conversor](../../../sw/v1/yolo/gemm_runtime.py) transforma esse arquivo
em `dev/hw/v1/build/pcb.npz` no PC. A receita da V1 instala o plano em
`/usr/share/pcb-detector/pcb.npz` na placa.

Mantenha o ONNX original para reproduzir o ensaio. A adaptação das resoluções
640 × 480 e 320 × 256 verifica o hash acima porque depende dos nomes e das
dimensões dos tensores. Ao trocar os pesos ou o exportador, gere um plano
separado, confira a grade de detecção e refaça a [comparação de referência](../../../sw/v1/yolo/README.md).

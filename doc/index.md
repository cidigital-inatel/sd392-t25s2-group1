![LogoCIDigital](./img/Logo_CIDigital.png)

# Documentação do projeto

Consulte o [plano de trabalho e cronograma](plano-e-cronograma.md) para acompanhar as metas do TCC, os prazos e as evidências de cada entrega.

[Plano de Trabalho do TCC em Word](plano-de-trabalho-tcc.docx)

## Piloto v0

| Área | Documentação |
| --- | --- |
| Aplicação | [Treinar a CNN e exportar pesos](../dev/application/v0/README.md) |
| Hardware | [Simular o RTL, sintetizar e gerar o XSA](../dev/hw/v0/README.md) |
| Software embarcado | [Integrar ao PetaLinux, gravar o SD e testar na ZCU102](../dev/sw/v0/cnn_mnist/README.md) |

Para começar pela placa, use o [XSA da ZCU102](../dev/hw/v0/releases/zcu102_cnn_mnist.xsa) e o [guia de PetaLinux 2024.2](../dev/sw/v0/cnn_mnist/README.md#1-gerar-a-imagem-no-pc-com-petalinux-20242).

Para o piloto com câmera, use o [guia da V0.1](../dev/sw/v0/cnn_mnist/docs/v0.1-ov7670.md)
e o [XSA da CNN com OV7670](../dev/hw/v0/releases/ov7670/zcu102_cnn_ov7670.xsa).

## NPU v1

- [V1 com OV7670 e YOLO11n, do XSA ao teste na placa](zcu102-yolo-camera.md)
- [XSA oficial da V1 com câmera e GEMM16](../dev/hw/v1/releases/camera_gemm/zcu102_npu_v1_camera_gemm.xsa)
- [Protocolo GEMM16, DMA e ioctl](../dev/hw/v1/docs/gemm16.md)
- [Teste do detector e reprodução no PC](../dev/sw/v1/yolo/README.md)
- [Referência histórica do teste DMA com tile 4 × 4](../dev/hw/v1/releases/zcu102_npu_v1.xsa)
- [Arquitetura PS/PL, simulação e projeto Vivado](../dev/hw/v1/README.md)
- [Mapa de registradores do acelerador](../dev/hw/v1/docs/npu-control.md)
- [PetaLinux e teste matricial na ZCU102](../dev/sw/v1/README.md)
- [YOLO11n, formato de exportação e validação do ONNX](../dev/application/v1/docs/Documentacao_Exportacao_ONNX_YOLO_PCB.md)
- [Pesos e hashes de referência](../dev/application/v1/model/README.md)
- [Critérios da demonstração por câmera](../dev/application/v1/README.md)
- [Chicote da OV7670 e verificações elétricas](../dev/hw/camera/README.md#pinagem)
- [Executar um segundo grafo na NPU](../dev/sw/v1/yolo/README.md#outro-grafo-na-mesma-npu)
- [Experimentos e validação em bancada](plano-e-cronograma.md#integração-da-v1)

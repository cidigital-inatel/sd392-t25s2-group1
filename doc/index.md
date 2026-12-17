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
| Câmera | [Ligar a OV7670](../dev/hw/v0/src/rtl/ov7670/README.md) e [usar na aplicação web](../dev/sw/v0/cnn_mnist/README.md#câmera-ov7670-opcional) |

Para começar pela placa, use o [XSA da ZCU102](../dev/hw/v0/releases/zcu102_cnn_mnist.xsa) e o [guia de PetaLinux 2024.2](../dev/sw/v0/cnn_mnist/README.md#1-gerar-a-imagem-no-pc-com-petalinux-20242).

## NPU v1

- [XSA com bitstream para a ZCU102](../dev/hw/v1/releases/zcu102_npu_v1.xsa)
- [Arquitetura PS/PL, simulação e projeto Vivado](../dev/hw/v1/README.md)
- [Mapa de registradores do acelerador](../dev/hw/v1/docs/npu-control.md)
- [PetaLinux e teste matricial na ZCU102](../dev/sw/v1/README.md)
- [Critérios da demonstração por câmera](../dev/application/v1/README.md)
- [Andamento da integração](plano-e-cronograma.md#integração-da-v1)

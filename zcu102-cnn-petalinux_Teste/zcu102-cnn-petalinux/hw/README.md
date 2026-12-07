# Hardware

Coloque aqui (ou aponte em `config.env`) o arquivo `zcu102_cnn_mnist.xsa`, gerado no Vivado 2024.2
com board preset `xilinx.com:zcu102:3.4`.

Mapa de endereços do design:

| IP | Endereço | Função |
|---|---|---|
| `axi_dma_0` | `0xA0000000` | AXI DMA (MM2S 32 bits / S2MM 8 bits) |
| `cnn_reset_gpio` | `0xA0010000` | GPIO de 1 bit, reset da CNN (ativo em nível baixo) |
| `zcu102_cnn_mnist_axis_0` | — | CNN (somente AXI-Stream) |

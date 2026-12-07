#ifndef CNN_HW_H
#define CNN_HW_H

/* Mapa de hardware do design zcu102_cnn_mnist (XSA, Vivado 2024.2). */

#define CNN_DMA_BASE        0xA0000000UL  /* axi_dma_0 (64 KB de registradores) */
#define CNN_GPIO_BASE       0xA0010000UL  /* cnn_reset_gpio: 1 bit, reset ativo em nível baixo */

/* Limites do AXI DMA (device tree) */
#define CNN_DMA_MAX_XFER    16383U        /* xlnx,sg-length-width = 14 bits */
#define CNN_MM2S_DATA_BYTES 4             /* canal de entrada: 32 bits */
#define CNN_S2MM_DATA_BYTES 1             /* canal de saída: 8 bits */

#endif /* CNN_HW_H */

/* SPDX-License-Identifier: GPL-2.0-only WITH Linux-syscall-note */
#ifndef CNN_MNIST_IOCTL_H
#define CNN_MNIST_IOCTL_H
#include <linux/ioctl.h>
#include <linux/types.h>

#define CNN_MNIST_PIXELS 784
struct cnn_mnist_request {
    __u8 pixels[CNN_MNIST_PIXELS];
    __u8 prediction;
    __u8 reserved[3];
    __u32 timeout_ms;
};
#define CNN_MNIST_INFER _IOWR('N', 1, struct cnn_mnist_request)

/* OV7670 (somente no XSA com camera; sem ela, os ioctls retornam EOPNOTSUPP). */
#define CNN_CAMERA_BRIGHT_INK 0x1     /* traco claro em fundo escuro */
#define CNN_CAMERA_SWAP_BYTES 0x2     /* UYVY em vez de YUYV */
#define CNN_CAMERA_MIRROR     0x4
#define CNN_CAMERA_FLIP       0x8
#define CNN_CAMERA_FLAGS      0xf

#define CNN_CAMERA_READY        0x01  /* bits de status */
#define CNN_CAMERA_ID_OK        0x02
#define CNN_CAMERA_NACK         0x04
#define CNN_CAMERA_BUSY         0x08
#define CNN_CAMERA_LOW_CONTRAST 0x10
#define CNN_CAMERA_BAD_FRAME    0x20  /* 15:8 quadros; 23:16 Y minimo; 31:24 Y maximo */

struct cnn_mnist_capture {
    __u8 pixels[CNN_MNIST_PIXELS];    /* saida: imagem enviada a CNN pela PL */
    __u8 prediction;                  /* saida: classe, sem centralizar o digito */
    __u8 flags;                       /* entrada: CNN_CAMERA_* */
    __u8 floor;                       /* entrada: 0 a 10, em 1/16 da faixa */
    __u8 min_contrast;                /* entrada: diferenca minima de Y */
    __u32 status;                     /* saida */
    __u32 timeout_ms;                 /* entrada: 0 usa 1000 */
};
#define CNN_MNIST_CAPTURE _IOWR('N', 2, struct cnn_mnist_capture)
#define CNN_MNIST_CAMERA_STATUS _IOR('N', 3, __u32)
#endif

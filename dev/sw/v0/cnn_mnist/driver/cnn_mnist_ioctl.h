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
#endif

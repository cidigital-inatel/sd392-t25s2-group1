SUMMARY = "ZCU102 CNN MNIST DMA interface"
LICENSE = "GPL-2.0-only"
LIC_FILES_CHKSUM = "file://COPYING;md5=b234ee4d69f5fce4486a80fdaf4a4263"
inherit module
SRC_URI = "file://Makefile file://cnn_mnist_dma.c file://cnn_mnist_ioctl.h file://COPYING"
S = "${WORKDIR}"
KERNEL_MODULE_AUTOLOAD += "cnn_mnist_dma"

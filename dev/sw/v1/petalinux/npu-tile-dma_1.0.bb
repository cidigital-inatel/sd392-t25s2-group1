SUMMARY = "CI Digital ZCU102 INT8 tile Linux DMA client"
LICENSE = "GPL-2.0-only"
LIC_FILES_CHKSUM = "file://COPYING;md5=b234ee4d69f5fce4486a80fdaf4a4263"
inherit module
SRC_URI = "file://Makefile file://npu_tile_dma.c file://npu_tile_ioctl.h file://COPYING"
S = "${WORKDIR}"
KERNEL_MODULE_AUTOLOAD += "npu_tile_dma"

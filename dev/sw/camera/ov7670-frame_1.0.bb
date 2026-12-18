SUMMARY = "ZCU102 OV7670 frame capture driver"
LICENSE = "GPL-2.0-only"
LIC_FILES_CHKSUM = "file://COPYING;md5=b234ee4d69f5fce4486a80fdaf4a4263"

inherit module

SRC_URI = "file://Makefile file://ov7670_frame.c file://COPYING"
S = "${WORKDIR}"
KERNEL_MODULE_AUTOLOAD += "ov7670_frame"

SUMMARY = "ZCU102 OV7670 RGB565 capture tools"
LICENSE = "Apache-2.0"
LIC_FILES_CHKSUM = "file://COPYING;md5=86d3f3a95c324c9479bd8986968f4327"
SRC_URI = "file://capture.py file://COPYING"
S = "${WORKDIR}"
DEPENDS = "ov7670-frame"
RDEPENDS:${PN} = "python3-core python3-modules python3-pillow kernel-module-ov7670-frame"

do_install() {
    install -d ${D}${datadir}/ov7670
    install -m 0644 ${S}/capture.py ${D}${datadir}/ov7670/
}
FILES:${PN} += "${datadir}/ov7670"

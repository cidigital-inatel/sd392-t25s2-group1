SUMMARY = "Matrix reference and smoke test for the ZCU102 INT8 tile"
LICENSE = "Apache-2.0"
LIC_FILES_CHKSUM = "file://COPYING;md5=86d3f3a95c324c9479bd8986968f4327"
SRC_URI = "file://npu_tile.py file://COPYING"
S = "${WORKDIR}"
RDEPENDS:${PN} = "python3-core python3-modules"

do_install() {
    install -Dm0755 "${S}/npu_tile.py" "${D}${bindir}/npu-v1-test"
}

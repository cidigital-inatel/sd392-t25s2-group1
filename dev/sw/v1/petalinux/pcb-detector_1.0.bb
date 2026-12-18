SUMMARY = "ZCU102 PCB inspection with GEMM16 and OV7670"
LICENSE = "Apache-2.0"
LIC_FILES_CHKSUM = "file://COPYING;md5=86d3f3a95c324c9479bd8986968f4327"
SRC_URI = "file://COPYING file://test_gemm.c file://npu_tile_ioctl.h \
           file://web.py file://run_graph.py file://pcb_yolo.py file://gemm_runtime.py file://pcb_shape.py \
           file://index.html file://pcb.npz file://pcb-web file://pcb-bench file://pcb-detect file://self_test.py file://fixtures file://pcb-self-test"
S = "${WORKDIR}"
DEPENDS = "npu-tile-dma ov7670-frame"
RDEPENDS:${PN} = "python3-core python3-modules python3-numpy python3-pillow npu-v1-tools ov7670-tools"
do_compile() {
    ${CC} ${CFLAGS} test_gemm.c -o npu-gemm-test ${LDFLAGS}
}
do_install() {
    install -d ${D}${datadir}/pcb-detector ${D}${bindir}
    install -m 0644 ${S}/*.py ${S}/index.html ${S}/pcb.npz ${D}${datadir}/pcb-detector/
    install -d ${D}${datadir}/pcb-detector/fixtures
    install -m 0644 ${S}/fixtures/* ${D}${datadir}/pcb-detector/fixtures/
    install -m 0755 ${S}/npu-gemm-test ${S}/pcb-web ${S}/pcb-bench ${S}/pcb-detect ${S}/pcb-self-test ${D}${bindir}/
}
FILES:${PN} += "${datadir}/pcb-detector"

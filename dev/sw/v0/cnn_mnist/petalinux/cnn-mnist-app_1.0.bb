SUMMARY = "ZCU102 CNN MNIST test and web application"
LICENSE = "Apache-2.0"
LIC_FILES_CHKSUM = "file://COPYING;md5=86d3f3a95c324c9479bd8986968f4327"
SRC_URI = "file://infer.py file://cpu_cnn.py file://web.py file://index.html file://COPYING \
           file://vectors file://weights \
           file://cnn-mnist-test file://cnn-mnist-web.service file://cnn-mnist-web.init file://99-cnn-mnist.rules"
S = "${WORKDIR}"
# Garante que o recipe do modulo seja construido antes do app.
DEPENDS = "cnn-mnist-dma"
inherit systemd update-rc.d
RDEPENDS:${PN} = "python3-core python3-modules python3-pillow kernel-module-cnn-mnist-dma"
SYSTEMD_SERVICE:${PN} = "cnn-mnist-web.service"
# Start the web server only after the board self-test has passed.
SYSTEMD_AUTO_ENABLE = "disable"
INITSCRIPT_NAME = "cnn-mnist-web"
INITSCRIPT_PARAMS = "stop 20 0 1 6 ."

do_install() {
    install -d ${D}${datadir}/cnn-mnist/vectors ${D}${datadir}/cnn-mnist/weights ${D}${bindir}
    install -m 0644 ${S}/infer.py ${S}/cpu_cnn.py ${S}/web.py ${S}/index.html ${D}${datadir}/cnn-mnist/
    install -m 0644 ${S}/weights/*.mem ${D}${datadir}/cnn-mnist/weights/
    install -m 0644 ${S}/vectors/*.bin ${D}${datadir}/cnn-mnist/vectors/
    install -m 0755 ${S}/cnn-mnist-test ${D}${bindir}/cnn-mnist-test
    install -d ${D}${sysconfdir}/init.d
    install -m 0755 ${S}/cnn-mnist-web.init ${D}${sysconfdir}/init.d/cnn-mnist-web
    install -d ${D}${systemd_system_unitdir} ${D}${nonarch_base_libdir}/udev/rules.d
    install -m 0644 ${S}/cnn-mnist-web.service ${D}${systemd_system_unitdir}/
    install -m 0644 ${S}/99-cnn-mnist.rules ${D}${nonarch_base_libdir}/udev/rules.d/
}
FILES:${PN} += "${datadir}/cnn-mnist ${systemd_system_unitdir}/cnn-mnist-web.service ${nonarch_base_libdir}/udev/rules.d/99-cnn-mnist.rules"

# SPDX-License-Identifier: Apache-2.0
"""Check the V1 camera capture format and its PetaLinux integration."""

import importlib.util
from pathlib import Path
import re
import shutil
import struct
import subprocess
import tempfile
import unittest

SW = Path(__file__).resolve().parents[1]
HW = SW.parents[1] / "hw"
SPEC = importlib.util.spec_from_file_location("capture", SW / "capture.py")
capture = importlib.util.module_from_spec(SPEC)
SPEC.loader.exec_module(capture)


class CameraTests(unittest.TestCase):
    def test_rgb565_order_and_short_read(self):
        with tempfile.TemporaryDirectory() as temp:
            src = Path(temp) / "frame.rgb565"
            pair = struct.pack("<HHHH", 0xf800, 0x07e0, 0x001f, 0xffff)
            src.write_bytes(pair * (640 * 480 // 4))
            image = capture.capture_frame(src)
            self.assertEqual(image.size, (640, 480))
            self.assertEqual(list(image.crop((0, 0, 4, 1)).getdata()),
                             [(255, 0, 0), (0, 255, 0), (0, 0, 255), (255, 255, 255)])
            src.write_bytes(pair)
            with self.assertRaisesRegex(OSError, "Quadro incompleto"):
                capture.capture_frame(src)

    def test_same_wiring_as_v01(self):
        def pins(xdc):
            pattern = r"PACKAGE_PIN (\w+) \[get_ports \{?(cam_\w+(?:\[\d+\])?)"
            return {name: pin for pin, name in re.findall(pattern, xdc.read_text())}

        aliases = {"cam_reset": "cam_reset_n", "cam_sioc": "cam_sccb_scl_io",
                   "cam_siod": "cam_sccb_sda_io"}
        current = pins(HW / "camera/constraints/ov7670_j55_j87.xdc")
        baseline = pins(HW / "v0/src/xdc/zcu102_ov7670.xdc")
        self.assertEqual(len(current), 16)
        self.assertEqual({aliases.get(k, k): v for k, v in current.items()}, baseline)

    def test_install_and_device_tree(self):
        with tempfile.TemporaryDirectory() as temp:
            spec = Path(temp) / "project-spec"
            meta = spec / "meta-user"
            dt = meta / "recipes-bsp/device-tree/files"
            dt.mkdir(parents=True)
            (spec / "configs").mkdir()
            (spec / "configs/config").touch()
            system = dt / "system-user.dtsi"
            system.write_text('/include/ "cnn-mnist.dtsi"\n')
            install = ["bash", str(SW / "install_in_petalinux.sh"), temp]
            result = subprocess.run(install, capture_output=True, text=True)
            self.assertNotEqual(result.returncode, 0)
            self.assertFalse((meta / "recipes-modules").exists())
            system.write_text("")
            subprocess.run(["bash", str(SW.parent / "v1/install_in_petalinux.sh"), temp],
                           check=True, capture_output=True)
            for _ in range(2):
                subprocess.run(install, check=True, capture_output=True)
            self.assertEqual(system.read_text().count("ov7670-frame.dtsi"), 1)
            self.assertEqual((meta / "conf/petalinuxbsp.conf").read_text().count("ov7670-tools"), 1)
            tools = meta / "recipes-apps/ov7670-tools/files"
            self.assertEqual((tools / "capture.py").read_bytes(), (SW / "capture.py").read_bytes())
            self.assertFalse((tools / "v0_web.py").exists())
            if not shutil.which("dtc"):
                self.skipTest("dtc unavailable")
            src = dt / "test.dts"
            src.write_text('''/dts-v1/;
/ {
    #address-cells = <2>;
    #size-cells = <2>;
    axi_dma_0: dma@a0000000 {
        reg = <0 0xa0000000 0 0x10000>;
        #dma-cells = <1>;
        phandle = <7>;
    };
    npu_reset_gpio: gpio@a0010000 {
        reg = <0 0xa0010000 0 0x10000>;
    };
    camera_dma: dma@a0030000 {
        phandle = <9>;
        reg = <0 0xa0030000 0 0x10000>;
        dma-coherent;
        #dma-cells = <1>;
    };
    camera_gpio: gpio@a0040000 {
        reg = <0 0xa0040000 0 0x10000>;
        gpio-controller;
        #gpio-cells = <2>;
    };
};
/include/ "system-user.dtsi"
''')
            dtb = dt / "test.dtb"
            subprocess.run(["dtc", "-I", "dts", "-O", "dtb", "-o", str(dtb), str(src)], check=True)
            compiled = subprocess.check_output(["dtc", "-I", "dtb", "-O", "dts", str(dtb)], text=True)
            self.assertEqual(compiled.count("gpio-controller"), 1)
            self.assertIn('compatible = "cidigital,npu-tile-v1"', compiled)
            self.assertNotIn("dma-coherent", compiled)
            self.assertIn('compatible = "cidigital,ov7670-frame"', compiled)
            self.assertRegex(compiled, r"dmas = <0x0*9 0x0*1>;")
            self.assertRegex(compiled, r"dmas = <0x0*7 0x0+ 0x0*7 0x0*1>;")


if __name__ == "__main__":
    unittest.main()

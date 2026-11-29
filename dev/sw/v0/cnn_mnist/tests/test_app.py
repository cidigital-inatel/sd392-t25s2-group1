import base64
from http.client import HTTPConnection
import io
import json
from pathlib import Path
import struct
import subprocess
import sys
import tempfile
import threading
import unittest
from unittest.mock import patch

from PIL import Image, ImageDraw

ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ROOT / "app"))
import infer
import web


class InterfaceTests(unittest.TestCase):
    def test_linux_abi_and_result(self):
        self.assertEqual(infer.REQUEST.size, 792)
        self.assertEqual(infer.INFER_IOCTL, 0xC3184E01)
        pixels = bytes(range(256)) * 3 + bytes(range(16))
        with tempfile.NamedTemporaryFile() as device:
            def ioctl(fd, command, request, mutate):
                self.assertEqual(command, 0xC3184E01)
                self.assertEqual(bytes(request[:784]), pixels)
                self.assertEqual(struct.unpack_from("=I", request, 788)[0], 1000)
                request[784] = 7
                return 0
            with patch("fcntl.ioctl", side_effect=ioctl):
                self.assertEqual(infer.infer(pixels, device.name), 7)

    def test_invalid_size_does_not_open_device(self):
        with self.assertRaises(ValueError):
            infer.infer(bytes(783), "/missing-device")

    def test_vectors_are_identical_to_rtl_inputs(self):
        dev = ROOT.parents[2]
        for name in ["1_0", "3_0"]:
            rtl = dev / f"hw/v0/src/tb/cnn_mnist/{name}.mem"
            pixels = bytes(int(s, 16) for s in rtl.read_text().split())
            self.assertEqual((ROOT / f"app/vectors/{name}.bin").read_bytes(), pixels)
            self.assertEqual(len(pixels), 784)

    def test_board_self_test_checks_repeat_frames(self):
        with patch("infer.infer", side_effect=[1, 3, 1, 3]) as backend:
            results = infer.self_test("/dev/test", ROOT / "app/vectors")
        self.assertEqual(len(results), 4)
        self.assertEqual(backend.call_count, 4)
        with patch("infer.infer", return_value=9):
            with self.assertRaises(RuntimeError):
                infer.self_test("/dev/test", ROOT / "app/vectors")


class WebTests(unittest.TestCase):
    @staticmethod
    def png(image):
        buffer = io.BytesIO()
        image.save(buffer, format="PNG")
        return "data:image/png;base64," + base64.b64encode(buffer.getvalue()).decode()

    def test_blank_canvas_is_rejected(self):
        with self.assertRaises(ValueError):
            web.prepare_drawing(self.png(Image.new("L", (280, 280))))

    def test_off_center_drawing_becomes_mnist_sized(self):
        image = Image.new("L", (280, 280))
        ImageDraw.Draw(image).line((30, 40, 30, 180), fill=255, width=14)
        pixels = web.prepare_drawing(self.png(image))
        self.assertEqual(len(pixels), 784)
        total = sum(pixels)
        self.assertGreater(total, 0)
        cx = sum((i % 28) * v for i, v in enumerate(pixels)) / total
        cy = sum((i // 28) * v for i, v in enumerate(pixels)) / total
        self.assertLess(abs(cx - 13.5), 0.6)
        self.assertLess(abs(cy - 13.5), 0.6)

    def test_http_reports_unavailable_hardware_and_validates_input(self):
        server = web.ThreadingHTTPServer(("127.0.0.1", 0), web.make_handler("/missing-cnn-device"))
        thread = threading.Thread(target=server.serve_forever, daemon=True)
        thread.start()
        try:
            client = HTTPConnection("127.0.0.1", server.server_port, timeout=5)
            client.request("POST", "/api/predict", json.dumps({"pixels": [0] * 784}), {"Content-Type": "application/json"})
            response = client.getresponse()
            self.assertEqual(response.status, 503)
            self.assertIn("error", json.loads(response.read()))
            client.request("POST", "/api/predict", json.dumps({"pixels": [False] * 784}))
            response = client.getresponse()
            self.assertEqual(response.status, 400)
            response.read()
            client.close()
        finally:
            server.shutdown()
            server.server_close()
            thread.join(timeout=5)


class InstallTests(unittest.TestCase):
    def test_installer_preserves_configuration_and_is_idempotent(self):
        with tempfile.TemporaryDirectory() as directory:
            project = Path(directory)
            meta = project / "project-spec/meta-user"
            config = project / "project-spec/configs/config"
            config.parent.mkdir(parents=True)
            config.write_text("CONFIG_EXISTING=y\n")
            dt = meta / "recipes-bsp/device-tree/files/system-user.dtsi"
            dt.parent.mkdir(parents=True)
            dt.write_text('/include/ "system-conf.dtsi"\n/ { };\n')
            for _ in range(2):
                subprocess.run(["bash", str(ROOT / "install_in_petalinux.sh"), str(project)], check=True, capture_output=True)
            self.assertEqual(config.read_text(), "CONFIG_EXISTING=y\n")
            self.assertEqual(dt.read_text().count('/include/ "cnn-mnist.dtsi"'), 1)
            self.assertEqual((meta / "conf/petalinuxbsp.conf").read_text().count("IMAGE_INSTALL:append"), 1)
            self.assertEqual((meta / "conf/petalinuxbsp.conf").read_text().count('BB_NUMBER_THREADS = "1"'), 1)
            self.assertEqual((meta / "conf/petalinuxbsp.conf").read_text().count('PARALLEL_MAKE = "-j 1"'), 1)
            self.assertTrue((meta / "recipes-apps/cnn-mnist-app/files/vectors/1_0.bin").is_file())
            self.assertTrue((meta / "recipes-apps/cnn-mnist-app/files/cnn-mnist-web.init").is_file())


if __name__ == "__main__":
    unittest.main()

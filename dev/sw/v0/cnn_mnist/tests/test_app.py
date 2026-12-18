import base64
import errno
from http.client import HTTPResponse
import io
import json
from pathlib import Path
import struct
import subprocess
import sys
import tempfile
import unittest
from unittest.mock import Mock, patch

from PIL import Image, ImageDraw

ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ROOT / "app"))
import infer
import web
from cpu_cnn import CpuCnn

WEIGHTS = ROOT.parents[2] / "hw/v0/src/rtl/cnn_mnist"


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


class CameraInterfaceTests(unittest.TestCase):
    def test_capture_abi(self):
        self.assertEqual(infer.CAPTURE.size, 796)
        self.assertEqual(infer.CAPTURE_IOCTL, 0xC31C4E02)
        self.assertEqual(infer.STATUS_IOCTL, 0x80044E03)
        with tempfile.NamedTemporaryFile() as device:
            def ioctl(fd, command, request, mutate):
                self.assertEqual(command, 0xC31C4E02)
                self.assertEqual(bytes(request[785:788]), bytes([12, 7, 40]))
                self.assertEqual(struct.unpack_from("=I", request, 792)[0], 1000)
                request[:784] = bytes([5]) * 784
                request[784] = 3
                struct.pack_into("=I", request, 788, 0xCD280903)
                return 0
            with patch("fcntl.ioctl", side_effect=ioctl):
                pixels, prediction, status = infer.capture(device.name, flags=infer.MIRROR | infer.FLIP)
        self.assertEqual((pixels, prediction), (bytes([5]) * 784, 3))
        self.assertEqual(status, {"ready": True, "id_ok": True, "nack": False, "busy": False, "low_contrast": False,
                                  "bad_frame": False, "frames": 9, "y_min": 0x28, "y_max": 0xCD})

    def test_camera_status_and_invalid_requests(self):
        self.assertIn("PID", infer.explain_camera_error(OSError(errno.ENXIO, "")))
        self.assertTrue(infer.decode_status(0x08)["busy"])
        for bad in ({"flags": 16}, {"floor": 11}, {"timeout_ms": 0}, {"min_contrast": -1}):
            with self.assertRaises(ValueError):
                infer.capture("/missing-cnn-device", **bad)

    def test_timeout_names_the_wiring_to_check(self):
        timeout = OSError(errno.ETIMEDOUT, "timeout")
        for value, expected in ((0x01, "SIOD"), (0x23, "PCLK"), (0x03, "VSYNC")):
            with patch("infer.camera_status", return_value=infer.decode_status(value)):
                self.assertIn(expected, infer.explain_camera_error(timeout))
        self.assertIn("não tem", infer.explain_camera_error(OSError(errno.EOPNOTSUPP, "")))


class WebTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.cpu = CpuCnn(WEIGHTS)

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

    def request_prediction(self, payload, path="/api/predict"):
        body = json.dumps(payload).encode()
        headers = (f"POST {path} HTTP/1.1\r\nHost: localhost\r\n"
                   f"Content-Length: {len(body)}\r\nConnection: close\r\n\r\n").encode()
        connection = Mock()
        connection.makefile.return_value = io.BytesIO(headers + body)
        response_buffer = io.BytesIO()
        connection.sendall.side_effect = response_buffer.write
        web.make_handler("/missing-cnn-device", self.cpu.predict)(connection, ("127.0.0.1", 0), None)
        response_source = Mock()
        response_source.makefile.return_value = io.BytesIO(response_buffer.getvalue())
        response = HTTPResponse(response_source)
        response.begin()
        return response.status, json.loads(response.read())

    def test_cpu_matches_known_rtl_vectors(self):
        for name, expected in (("1_0", 1), ("3_0", 3)):
            with self.subTest(vector=name):
                self.assertEqual(self.cpu.predict((ROOT / f"app/vectors/{name}.bin").read_bytes()),
                                 expected)

    def test_http_measures_both_backends_on_the_same_image(self):
        drawing = Image.new("L", (280, 280))
        ImageDraw.Draw(drawing).line((75, 35, 75, 245), fill=255, width=20)
        clock = patch("web.perf_counter_ns", side_effect=[1000, 2_001_000, 3_000_000, 3_250_000])
        cpu_patch = patch.object(self.cpu, "predict", wraps=self.cpu.predict)
        fpga_patch = patch("web.infer", return_value=8)
        with clock, cpu_patch as cpu, fpga_patch as fpga:
            status, data = self.request_prediction({"image": self.png(drawing)})
        self.assertEqual(status, 200)
        cpu_pixels = cpu.call_args.args[0]
        fpga.assert_called_once_with(cpu_pixels, "/missing-cnn-device")
        self.assertEqual(len(cpu_pixels), 784)
        self.assertEqual(data["cpu"], {"prediction": self.cpu.predict(cpu_pixels), "elapsed_ms": 2.0})
        self.assertEqual(data["fpga"], {"prediction": 8, "elapsed_ms": 0.25})
        self.assertEqual(data["prediction"], 8)
        self.assertEqual(data["backend"], "RTL")

    def test_http_reports_unavailable_hardware_and_validates_input(self):
        pixels = (ROOT / "app/vectors/3_0.bin").read_bytes()
        status, data = self.request_prediction({"pixels": list(pixels)})
        self.assertEqual(status, 503)
        self.assertEqual(data["cpu"]["prediction"], 3)
        self.assertGreaterEqual(data["cpu"]["elapsed_ms"], 0)
        self.assertIsNone(data["fpga"])
        self.assertIn("error", data)

        status, data = self.request_prediction({"pixels": [False] * 784})
        self.assertEqual(status, 400)
        self.assertIn("error", data)
        self.assertNotIn("cpu", data)


    def test_camera_frame_is_centered_before_comparison(self):
        # O digito 3 reduzido e encostado no canto: so e reconhecido depois de centralizado.
        digit = Image.frombytes("L", (28, 28), (ROOT / "app/vectors/3_0.bin").read_bytes())
        frame = Image.new("L", (28, 28))
        frame.paste(digit.resize((20, 20)), (0, 0))
        status = infer.decode_status(0xCD280003)
        camera = patch("web.capture", return_value=(frame.tobytes(), 5, status))
        fpga = patch("web.infer", side_effect=lambda pixels, device: self.cpu.predict(pixels))
        with camera as capture, fpga:
            code, data = self.request_prediction({"classify": True, "rotate": True}, "/api/camera")
        self.assertEqual(code, 200)
        capture.assert_called_once_with("/missing-cnn-device", flags=infer.MIRROR | infer.FLIP, floor=7)
        self.assertEqual(base64.b64decode(data["frame"]), frame.tobytes())
        self.assertEqual(data["direct_prediction"], 5)
        self.assertEqual((data["cpu"]["prediction"], data["fpga"]["prediction"]), (3, 3))

    def test_camera_byte_order_and_empty_frame(self):
        empty = (bytes(784), 0, infer.decode_status(3))
        with patch("web.capture", return_value=empty) as capture:
            code, data = self.request_prediction({"classify": True, "swap": True}, "/api/camera")
            self.assertEqual(code, 422)
            self.assertIn("capture_ms", data)
            capture.assert_called_once_with("/missing-cnn-device", flags=infer.SWAP_BYTES, floor=7)

    def test_camera_preview_and_failures(self):
        blank = (bytes(784), 1, infer.decode_status(0xCDC80013))
        with patch("web.capture", return_value=blank), patch("web.infer") as fpga:
            code, data = self.request_prediction({}, "/api/camera")
            self.assertEqual((code, data["direct_prediction"]), (200, None))
            code, data = self.request_prediction({"classify": True}, "/api/camera")
            self.assertEqual(code, 422)
            fpga.assert_not_called()
            for bad in ({"floor": 11}, {"floor": True}, {"rotate": 1}):
                self.assertEqual(self.request_prediction(bad, "/api/camera")[0], 400)
        with patch("web.capture", side_effect=OSError(errno.EOPNOTSUPP, "")):
            code, data = self.request_prediction({}, "/api/camera")
        self.assertEqual(code, 503)
        self.assertIn("OV7670", data["error"])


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
            self.assertIn('IMAGE_INSTALL:append = " cnn-mnist-dma cnn-mnist-app"',
                          (meta / "conf/petalinuxbsp.conf").read_text())
            self.assertNotIn("kernel-module-cnn-mnist-dma", (meta / "conf/petalinuxbsp.conf").read_text())
            self.assertEqual((meta / "conf/petalinuxbsp.conf").read_text().count('BB_NUMBER_THREADS = "1"'), 1)
            self.assertEqual((meta / "conf/petalinuxbsp.conf").read_text().count('PARALLEL_MAKE = "-j 1"'), 1)
            # A camera e opcional e pode ser retirada ao voltar para o XSA da v0.
            bbappend = meta / "recipes-bsp/device-tree/device-tree.bbappend"
            original = (dt.read_text().split(), bbappend.read_text().split())
            self.assertNotIn("ov7670", dt.read_text())
            for _ in range(2):
                subprocess.run(["bash", str(ROOT / "install_in_petalinux.sh"), "--ov7670", str(project)], check=True, capture_output=True)
            self.assertEqual(dt.read_text().count("cnn-mnist-ov7670.dtsi"), 1)
            self.assertEqual(bbappend.read_text().count("cnn-mnist-ov7670.dtsi"), 1)
            self.assertTrue((dt.parent / "cnn-mnist-ov7670.dtsi").is_file())
            subprocess.run(["bash", str(ROOT / "install_in_petalinux.sh"), str(project)], check=True, capture_output=True)
            self.assertEqual((dt.read_text().split(), bbappend.read_text().split()), original)
            app = meta / "recipes-apps/cnn-mnist-app/files"
            self.assertTrue((app / "vectors/1_0.bin").is_file())
            self.assertTrue((app / "cnn-mnist-web.init").is_file())
            self.assertTrue((app / "cpu_cnn.py").is_file())
            self.assertEqual(len(list((app / "weights").glob("*.mem"))), 16)
            self.assertEqual(CpuCnn(app / "weights").predict((app / "vectors/1_0.bin").read_bytes()), 1)

    def test_installer_replaces_legacy_image_install(self):
        with tempfile.TemporaryDirectory() as directory:
            project = Path(directory)
            meta = project / "project-spec/meta-user"
            config = project / "project-spec/configs/config"
            config.parent.mkdir(parents=True)
            config.write_text("CONFIG_EXISTING=y\n")
            dt = meta / "recipes-bsp/device-tree/files/system-user.dtsi"
            dt.parent.mkdir(parents=True)
            dt.write_text('/include/ "system-conf.dtsi"\n/ { };\n')
            bsp = meta / "conf/petalinuxbsp.conf"
            bsp.parent.mkdir(parents=True)
            bsp.write_text('MY_SETTING = "1"\n\n'
                           'IMAGE_INSTALL:append = " kernel-module-cnn-mnist-dma cnn-mnist-app"\n')
            subprocess.run(["bash", str(ROOT / "install_in_petalinux.sh"), str(project)], check=True, capture_output=True)
            text = bsp.read_text()
            self.assertIn('MY_SETTING = "1"', text)
            self.assertNotIn("kernel-module-cnn-mnist-dma", text)
            self.assertEqual(text.count("IMAGE_INSTALL:append"), 1)
            self.assertIn('IMAGE_INSTALL:append = " cnn-mnist-dma cnn-mnist-app"', text)


class RecipeTests(unittest.TestCase):
    def test_app_recipe_builds_after_the_module(self):
        recipe = (ROOT / "petalinux/cnn-mnist-app_1.0.bb").read_text()
        self.assertIn('DEPENDS = "cnn-mnist-dma"', recipe.splitlines())
        runtime = next(line for line in recipe.splitlines() if line.startswith("RDEPENDS:${PN} = "))
        self.assertIn("kernel-module-cnn-mnist-dma", runtime.split('"')[1].split())


if __name__ == "__main__":
    unittest.main()

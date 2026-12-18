# SPDX-License-Identifier: Apache-2.0
"""Serve the PCB detector and the camera preview on the bench network."""

import argparse
import base64
from functools import partial
from http.server import BaseHTTPRequestHandler, HTTPServer
import io
import json
from pathlib import Path
import sys
from time import perf_counter
from urllib.parse import parse_qs, urlsplit

from PIL import Image

from pcb_yolo import Detector, fraction, load_image, model_arguments

MAX_UPLOAD = 8 * 1024 * 1024
PAGE = Path(__file__).with_name("index.html")


def make_handler(detector, camera=None):
    class Handler(BaseHTTPRequestHandler):
        def setup(self):
            self.request.settimeout(15)
            super().setup()

        def reply(self, status, body, content_type):
            self.send_response(status)
            self.send_header("Content-Type", content_type)
            self.send_header("Content-Length", str(len(body)))
            self.send_header("Cache-Control", "no-store")
            self.send_header("X-Content-Type-Options", "nosniff")
            self.end_headers()
            self.wfile.write(body)

        def json_reply(self, status, data):
            body = json.dumps(data, ensure_ascii=False, allow_nan=False).encode("utf-8")
            self.reply(status, body, "application/json; charset=utf-8")

        def do_GET(self):
            if self.path == "/":
                self.reply(200, PAGE.read_bytes(), "text/html; charset=utf-8")
            elif self.path == "/api/status":
                self.json_reply(200, {
                    "backend": detector.backend,
                    "model": detector.model_name,
                    "network_size": detector.size,
                    "tile_device_present": bool(detector.device and Path(detector.device).exists()),
                    "camera_enabled": camera is not None,
                    "frame_source": getattr(camera, "source", None),
                })
            else:
                self.json_reply(404, {"error": "Rota inexistente."})

        def do_POST(self):
            target = urlsplit(self.path)
            if target.path not in ("/api/predict", "/api/camera"):
                self.json_reply(404, {"error": "Rota inexistente."})
                return
            if target.path == "/api/camera" and camera is None:
                self.json_reply(503, {"error": "A câmera ainda não está configurada."})
                return
            try:
                query = parse_qs(target.query, max_num_fields=4)
                confidence = fraction(query.get("conf", ["0.25"])[0])
                iou = fraction(query.get("iou", ["0.7"])[0])
                if target.path == "/api/camera":
                    started = perf_counter()
                    try:
                        image = camera()
                    except (OSError, ValueError) as exc:
                        self.json_reply(503, {"error": f"Falha de captura: {exc}"})
                        return
                    capture_ms = (perf_counter() - started) * 1000
                else:
                    length = int(self.headers.get("Content-Length", "0"))
                    if not 0 < length <= MAX_UPLOAD:
                        self.json_reply(413, {"error": "Envie um JPEG ou PNG de até 8 MiB."})
                        return
                    data = self.rfile.read(length)
                    if len(data) != length:
                        raise ValueError("O upload terminou antes do fim da imagem.")
                    image = load_image(io.BytesIO(data))
            except (ValueError, OSError, argparse.ArgumentTypeError, Image.DecompressionBombError) as exc:
                self.json_reply(400, {"error": f"Entrada inválida: {exc}"})
                return
            try:
                result = detector.predict(image, confidence, iou)
            except (OSError, RuntimeError, ValueError) as exc:
                self.json_reply(503, {"error": f"Falha de inferência ({detector.backend}): {exc}"})
                return
            if target.path == "/api/camera":
                jpeg = io.BytesIO()
                image.save(jpeg, format="JPEG", quality=85)
                result["ms"]["capture"] = capture_ms
                result["jpeg"] = base64.b64encode(jpeg.getvalue()).decode("ascii")
            self.json_reply(200, result)

    return Handler


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    model_arguments(parser)
    parser.add_argument("--host", default="127.0.0.1")
    parser.add_argument("--port", type=int, default=8081)
    parser.add_argument("--camera-device", type=Path, help="Ex.: /dev/ov7670-frame")
    args = parser.parse_args()
    try:
        detector = Detector(args.model, args.threads, args.backend, args.device, args.size)
        camera = None
        if args.camera_device:
            sys.path.insert(0, str(Path(__file__).resolve().parents[2] / "camera"))
            sys.path.insert(1, "/usr/share/ov7670")
            from capture import capture_frame

            camera = partial(capture_frame, args.camera_device)
            camera.source = "arquivo RGB565" if args.camera_device.is_file() else "OV7670"
        with HTTPServer((args.host, args.port), make_handler(detector, camera)) as server:
            print(f"YOLO PCB ({detector.backend}) em http://{args.host}:{server.server_port}", flush=True)
            server.serve_forever()
    except (OSError, ValueError, ImportError) as exc:
        parser.exit(1, f"{exc}\n")
    except KeyboardInterrupt:
        pass


if __name__ == "__main__":
    main()

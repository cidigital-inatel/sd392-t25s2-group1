import unittest
from pathlib import Path
import numpy as np

from pcb_yolo import Detector, load_image
from pcb_shape import SIZES, adapt_pcb
from gemm_runtime import GemmSession

MODEL = next((Path(__file__).resolve().parents[3]/"application/v1/model").glob("*.onnx"))
IMAGE = Path(__file__).parent/"fixtures/pcb-vga.png"


class Sizes(unittest.TestCase):
    def test_unknown_input(self):
        session = GemmSession(MODEL, "emulate")
        with self.assertRaises(ValueError):
            adapt_pcb(session, 640, 360)
        session.model_sha256 = "wrong"
        with self.assertRaises(ValueError):
            adapt_pcb(session, 640, 480)

    def test_vga(self):
        image = load_image(IMAGE)
        for (w, h), count in zip(SIZES, (4, 5, 3)):
            with self.subTest(w=w,h=h):
                args = dict(model=MODEL, size=f"{w}x{h}")
                ref = Detector(**args, backend="cpu").predict(image)
                sim = Detector(**args, backend="emulate").predict(image)
                self.assertEqual(len(sim["detections"]), count)
                self.assertEqual(sim["compute"]["pl_macs"], 0)
                remaining = ref["detections"].copy()
                for det in sim["detections"]:
                    matches = [r for r in remaining if r["class_id"] == det["class_id"]]
                    best = min(matches, key=lambda r: np.linalg.norm(np.subtract(r["xyxy"], det["xyxy"])))
                    np.testing.assert_allclose(best["xyxy"], det["xyxy"], atol=8)
                    remaining.remove(best)
                self.assertEqual(remaining, [])

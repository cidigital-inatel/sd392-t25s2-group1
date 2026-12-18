# SPDX-License-Identifier: Apache-2.0
"""PCB detector using the ZCU102 NPU, explicit emulation or FP32 reference."""

from __future__ import annotations

import argparse
import ast
from dataclasses import dataclass
import json
from pathlib import Path
from time import perf_counter

import numpy as np
from pcb_shape import SIZES, adapt_pcb, adapt_onnx
from PIL import Image, ImageDraw, ImageOps

CLASSES = ("resistor", "capacitor", "diodo", "transistor", "circuito_integrado")
INPUT_SIZE = (640, 640)
MAX_PIXELS = 16_000_000
MAX_DETECTIONS = 300


@dataclass(frozen=True)
class Letterbox:
    width: int
    height: int
    scale: float
    left: int
    top: int


def load_image(source):
    with Image.open(source, formats=("JPEG", "PNG")) as image:
        if image.width * image.height > MAX_PIXELS:
            raise ValueError("A imagem excede 16 megapixels.")
        return ImageOps.exif_transpose(image).convert("RGB")


def preprocess(image: Image.Image, size: tuple[int, int] = INPUT_SIZE):
    """Return a batch of RGB CHW pixels and the inverse box transform."""
    width, height = image.size
    target_width, target_height = size
    scale = min(target_width / width, target_height / height)
    resized_width = max(1, round(width * scale))
    resized_height = max(1, round(height * scale))
    left = (target_width - resized_width) // 2
    top = (target_height - resized_height) // 2
    padded = Image.new("RGB", size, (114, 114, 114))
    resized = image.resize((resized_width, resized_height), Image.Resampling.BILINEAR)
    padded.paste(resized, (left, top))
    chw = np.asarray(padded, dtype=np.float32).transpose(2, 0, 1)
    chw *= np.float32(1 / 255)
    return np.ascontiguousarray(chw[None]), Letterbox(width, height, scale, left, top)


def nms(boxes, scores, classes, iou):
    order = np.argsort(-scores, kind="stable")
    areas = (boxes[:, 2] - boxes[:, 0]) * (boxes[:, 3] - boxes[:, 1])
    keep = []
    while len(order) and len(keep) < MAX_DETECTIONS:
        first, order = order[0], order[1:]
        keep.append(first)
        upper_left = np.maximum(boxes[first, :2], boxes[order, :2])
        lower_right = np.minimum(boxes[first, 2:], boxes[order, 2:])
        intersection = np.maximum(lower_right - upper_left, 0).prod(axis=1)
        union = areas[first] + areas[order] - intersection
        order = order[(classes[order] != classes[first]) | (intersection <= iou * union)]
    return keep


def decode(tensor, geometry, confidence, iou):
    """Convert raw YOLO11 xywh and class scores into original-image boxes."""
    rows = tensor[0].T
    scores = rows[:, 4:].max(axis=1)
    valid = (scores > confidence) & np.isfinite(rows).all(axis=1)
    valid &= (rows[:, 2] > 0) & (rows[:, 3] > 0)
    rows, scores = rows[valid], scores[valid]
    classes = rows[:, 4:].argmax(axis=1)
    half = rows[:, 2:4] / 2
    boxes = np.concatenate((rows[:, :2] - half, rows[:, :2] + half), axis=1)
    keep = nms(boxes, scores, classes, iou)
    boxes = boxes[keep]
    boxes -= (geometry.left, geometry.top, geometry.left, geometry.top)
    boxes /= geometry.scale
    boxes[:, 0::2] = np.clip(boxes[:, 0::2], 0, geometry.width)
    boxes[:, 1::2] = np.clip(boxes[:, 1::2], 0, geometry.height)
    return [
        {
            "xyxy": box.tolist(),
            "class_id": int(classes[index]),
            "class_name": CLASSES[classes[index]],
            "score": float(scores[index]),
        }
        for index, box in zip(keep, boxes)
        if box[2] > box[0] and box[3] > box[1]
    ]


def fraction(value):
    result = float(value)
    if not 0 <= result <= 1:
        raise argparse.ArgumentTypeError("Use um valor entre 0 e 1.")
    return result


def positive(value):
    result = int(value)
    if result < 1:
        raise argparse.ArgumentTypeError("Use um inteiro positivo.")
    return result


class Detector:
    def __init__(self, model, threads=4, backend="npu", device="/dev/npu_tile", size="640x640"):
        self.size = tuple(map(int, size.split("x")))
        if self.size not in SIZES:
            raise ValueError("Resolução inválida.")
        self.model_name = Path(model).name
        self.backend = backend
        self.device = str(device) if backend == "npu" else None
        if backend == "cpu":
            import onnxruntime as ort

            options = ort.SessionOptions()
            options.intra_op_num_threads = threads
            options.inter_op_num_threads = 1
            self.session = ort.InferenceSession(
                (str(model) if self.size == INPUT_SIZE else adapt_onnx(model, *self.size)),
                sess_options=options, providers=["CPUExecutionProvider"]
            )
            inputs, outputs = self.session.get_inputs(), self.session.get_outputs()
            if (len(inputs) != 1 or len(outputs) != 1 or inputs[0].type != "tensor(float)"
                    or outputs[0].type != "tensor(float)"):
                raise ValueError("Esperada uma entrada e uma saída FP32.")
            self.input_name, self.output_name = inputs[0].name, outputs[0].name
            shapes = inputs[0].shape, outputs[0].shape
            names = self.session.get_modelmeta().custom_metadata_map.get("names", "")
        elif backend in ("npu", "emulate"):
            from gemm_runtime import GemmSession

            if backend == "npu" and (not self.device or self.device == "emulate"):
                raise ValueError("Informe o dispositivo físico com --device.")
            self.session = GemmSession(model, self.device if backend == "npu" else "emulate")
            if self.size != INPUT_SIZE:
                adapt_pcb(self.session, *self.size)
            self.input_name, self.output_name = self.session.input_name, self.session.output_name
            shapes = self.session.input_shape, self.session.output_shape
            names = self.session.metadata.get("names", "")
        else:
            raise ValueError("Backend desconhecido.")
        w, h = self.size
        if shapes != ([1, 3, h, w], [1, 9, sum((w//i)*(h//i) for i in (8,16,32))]):
            raise ValueError("Dimensões incompatíveis com o modelo de PCB.")
        expected_names = dict(enumerate(CLASSES))
        try:
            if not names or len(names) > 1024 or ast.literal_eval(names) != expected_names:
                raise ValueError
        except (SyntaxError, ValueError) as exc:
            raise ValueError("O ONNX deve declarar as cinco classes do detector PCB na ordem do PR 8.") from exc

    def predict(self, image, confidence=0.25, iou=0.7, profile=False):
        started = perf_counter()
        pixels, geometry = preprocess(image, self.size)
        preprocessed = perf_counter()
        if profile and self.backend == "cpu":
            raise ValueError("O perfil por camada requer o backend npu ou emulate.")
        options = {"profile": True} if profile else {}
        (tensor,) = self.session.run([self.output_name], {self.input_name: pixels}, **options)
        stats = getattr(self.session, "stats", None)
        if self.backend == "npu" and (not stats or not stats["pl_macs"] or not stats["jobs"]):
            raise RuntimeError("Nenhum cálculo na NPU foi confirmado.")
        inferred = perf_counter()
        detections = decode(tensor, geometry, confidence, iou)
        finished = perf_counter()
        return {
            "backend": self.backend,
            "compute": stats,
            "network_size": self.size,
            "model": self.model_name,
            "width": geometry.width,
            "height": geometry.height,
            "detections": detections,
            "ms": {
                "preprocess": (preprocessed - started) * 1000,
                "inference": (inferred - preprocessed) * 1000,
                "postprocess": (finished - inferred) * 1000,
                "total": (finished - started) * 1000,
            },
        }


def annotate(image, detections):
    canvas = image.copy()
    draw = ImageDraw.Draw(canvas)
    for detection in detections:
        box = detection["xyxy"]
        label = f"{detection['class_name']} {detection['score']:.0%}"
        draw.rectangle(box, outline="#25e7a7", width=2)
        draw.text((box[0] + 2, box[1] + 2), label, fill="white", stroke_width=1,
                  stroke_fill="black")
    return canvas


def model_arguments(parser):
    parser.add_argument("--model", type=Path, required=True, help="Modelo PCB .onnx ou plano .npz")
    parser.add_argument("--backend", choices=("npu", "emulate", "cpu"), default="npu",
                        help="NPU física por padrão. Emulação INT8 e referência CPU FP32 são explícitas.")
    parser.add_argument("--size", choices=[f"{w}x{h}" for w, h in SIZES], default="640x640")
    parser.add_argument("--device", default="/dev/npu_tile", help="Dispositivo do driver GEMM16")
    parser.add_argument("--threads", type=positive, default=4, help="Threads intra-op da CPU")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    model_arguments(parser)
    parser.add_argument("image", type=Path, help="Imagem JPEG ou PNG")
    parser.add_argument("--conf", type=fraction, default=0.25)
    parser.add_argument("--iou", type=fraction, default=0.7)
    parser.add_argument("--repeat", type=positive, default=1)
    parser.add_argument("--profile", action="store_true", help="Incluir métricas por operador no JSON")
    parser.add_argument("--output", type=Path, help="Salvar imagem anotada em JPEG ou PNG")
    args = parser.parse_args()
    try:
        detector = Detector(args.model, args.threads, args.backend, args.device, args.size)
        image = load_image(args.image)
        if args.repeat > 1:
            detector.predict(image, args.conf, args.iou)
        totals = []
        for _ in range(args.repeat):
            result = detector.predict(image, args.conf, args.iou, profile=args.profile)
            totals.append(result["ms"]["total"])
        if args.repeat > 1:
            result["benchmark"] = {
                "runs": args.repeat,
                "total_p50_ms": float(np.percentile(totals, 50)),
                "total_p95_ms": float(np.percentile(totals, 95)),
            }
        if args.output:
            annotate(image, result["detections"]).save(args.output)
    except (OSError, ValueError, ImportError, RuntimeError) as exc:
        parser.exit(1, f"{exc}\n")
    print(json.dumps(result, indent=2, ensure_ascii=False, allow_nan=False))


if __name__ == "__main__":
    main()

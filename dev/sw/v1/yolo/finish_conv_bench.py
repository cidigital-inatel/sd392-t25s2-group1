#!/usr/bin/env python3
# SPDX-License-Identifier: Apache-2.0
"""Continue PCB inference from INT32 accumulators produced by the ZCU102 tile."""

import argparse
from hashlib import sha256
import json
from pathlib import Path
from time import perf_counter

import numpy as np
import onnx
import onnxruntime as ort

from pcb_yolo import annotate, decode, fraction, load_image, positive, preprocess


def finish(model_path, image_path, metadata, accumulators, threads, confidence, iou):
    if sha256(model_path.read_bytes()).hexdigest() != metadata["model_sha256"]:
        raise ValueError("The ONNX does not match the one used for the benchmark.")
    if sha256(image_path.read_bytes()).hexdigest() != metadata["image_sha256"]:
        raise ValueError("The input image does not match the benchmark.")
    data = accumulators.read_bytes()
    if sha256(data).hexdigest() != metadata["accumulators_sha256"]:
        raise ValueError("Unexpected accumulator stream checksum. Use the complete FPGA output.")

    batch, channels, height, width = metadata["shape"]
    columns = (width + 3) // 4
    banks = (channels + 3) // 4
    tiles = np.frombuffer(data, dtype="<i4").reshape(height, columns, banks, 4, 4)
    spatial = tiles.transpose(0, 1, 3, 2, 4).reshape(height, columns * 4, banks * 4)
    raw = spatial[:height, :width, :channels]
    corrected = raw + np.array(metadata["zero_point_correction"], dtype=np.int32)
    scales = np.array(metadata["dequantization_scales"], dtype=np.float32)
    bias = np.array(metadata["bias_fp32"], dtype=np.float32)
    output = (corrected.astype(np.float32) * scales + bias).transpose(2, 0, 1)
    tensor = np.ascontiguousarray(output.reshape(batch, channels, height, width))

    model = onnx.shape_inference.infer_shapes(onnx.load(model_path))
    first_conv = next(node for node in model.graph.node
                      if node.op_type == "Conv" and (node.name or node.output[0]) == metadata["conv"])
    cut = first_conv.output[0]
    tail = onnx.utils.Extractor(model).extract_model([cut], [out.name for out in model.graph.output])
    settings = ort.SessionOptions()
    settings.intra_op_num_threads = threads
    settings.inter_op_num_threads = 1
    session = ort.InferenceSession(tail.SerializeToString(), sess_options=settings,
                                   providers=["CPUExecutionProvider"])
    image = load_image(image_path)
    _, geometry = preprocess(image)
    start = perf_counter()
    (predictions,) = session.run(None, {cut: tensor})
    tail_ms = (perf_counter() - start) * 1000
    detections = decode(predictions, geometry, confidence, iou)
    return image, {"conv": metadata["conv"], "remaining_graph": "CPUExecutionProvider",
                   "tail_ms": tail_ms, "detections": detections}


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--model", type=Path, required=True, help="Original PCB ONNX")
    parser.add_argument("--threads", type=positive, default=4)
    parser.add_argument("image", type=Path)
    parser.add_argument("--manifest", type=Path, required=True)
    parser.add_argument("--accumulators", type=Path, required=True)
    parser.add_argument("--conf", type=fraction, default=0.25)
    parser.add_argument("--iou", type=fraction, default=0.7)
    parser.add_argument("--output", type=Path)
    args = parser.parse_args()
    try:
        metadata = json.loads(args.manifest.read_text())
        image, report = finish(args.model, args.image, metadata, args.accumulators,
                               args.threads, args.conf, args.iou)
        if args.output:
            annotate(image, report["detections"]).save(args.output)
    except (OSError, ValueError) as exc:
        parser.exit(1, f"{exc}\n")
    print(json.dumps(report, ensure_ascii=False, indent=2))


if __name__ == "__main__":
    main()

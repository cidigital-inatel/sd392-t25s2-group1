# SPDX-License-Identifier: Apache-2.0
"""In-memory input sizes for the team's static PCB detector, without retraining."""

import hashlib
from pathlib import Path

import numpy as np

MODEL_SHA256 = "696fde9fd13ff301214ac0983e04a9cfecbe868608808b0829b8e9b9cc03cd63"
SIZES = ((640, 640), (640, 480), (320, 256))


def _dimensions(digest, width, height):
    if digest != MODEL_SHA256:
        raise ValueError("Size adaptation only supports the original PCB ONNX model")
    if (width, height) not in SIZES:
        raise ValueError(f"Unsupported PCB input size {width}x{height}")

    # The exporter concatenates feature maps in stride order, X changing fastest.
    anchors, strides = [], []
    for step in (8, 16, 32):
        h, w = height // step, width // step
        y, x = np.indices((h, w), dtype=np.float32)
        anchors.append(np.stack((x.ravel(), y.ravel())) + np.float32(0.5))
        strides.append(np.full(h * w, step, dtype=np.float32))
    grid = np.concatenate(anchors, axis=1)[None]
    count = grid.shape[2]
    h, w = height // 32, width // 32
    params = {
        "/model.10/m/m.0/attn/Constant_output_0": np.array([1, 2, 128, h * w], np.int64),
        "/model.10/m/m.0/attn/Constant_3_output_0": np.array([1, 128, h, w], np.int64),
        "/model.23/dfl/Constant_output_0": np.array([1, 4, 16, count], np.int64),
        "/model.23/dfl/Constant_1_output_0": np.array([1, 4, count], np.int64),
        "/model.23/Constant_12_output_0": grid,
        "/model.23/Constant_13_output_0": grid,
        "/model.23/Constant_15_output_0": np.concatenate(strides)[None],
    }
    return params, [1, 3, height, width], [1, 9, count]


def adapt_pcb(session, width, height):
    """Change only a fresh GemmSession. The exported ONNX/NPZ stays untouched."""
    params, image, output = _dimensions(session.model_sha256, width, height)
    if (session.input_shape != [1, 3, 640, 640] or session.output_shape != [1, 9, 8400]
            or not params.keys() <= session.constants.keys()):
        raise ValueError("Expected the original 640x640 PCB graph")
    if (width, height) != (640, 640):
        session.constants.update(params)
        session.input_shape = image
        session.output_shape = output
        session.metadata["imgsz"] = str(image[-2:])
    return session


def adapt_onnx(model_path, width, height):
    """Return ONNX bytes for the optional FP32 host reference at the same size."""
    data = Path(model_path).read_bytes()
    params, image, output = _dimensions(hashlib.sha256(data).hexdigest(), width, height)
    if (width, height) == (640, 640):
        return data

    import onnx
    from onnx import numpy_helper

    model = onnx.load_model_from_string(data)
    graph = model.graph
    for initializer in graph.initializer:
        if initializer.name in params:
            initializer.CopyFrom(numpy_helper.from_array(params[initializer.name], initializer.name))
    for tensor, dims in ((graph.input[0], image), (graph.output[0], output)):
        for axis, value in zip(tensor.type.tensor_type.shape.dim, dims):
            axis.dim_value = value
    for entry in model.metadata_props:
        if entry.key == "imgsz":
            entry.value = str(image[-2:])
    # The static export includes hundreds of intermediate 640x640 dimensions.
    del graph.value_info[:]
    onnx.checker.check_model(model, full_check=True)
    return model.SerializeToString()

# SPDX-License-Identifier: Apache-2.0
"""Exercise a second graph with the existing MNIST weights, without changing V0."""
import argparse
from pathlib import Path
import tempfile
import unittest

import numpy as np
import onnx
from onnx import helper, numpy_helper, TensorProto
import onnxruntime as ort

from gemm_runtime import GemmSession, export_plan, _host, _linear

ROOT = Path(__file__).resolve().parents[3] / "hw/v0/src"
WEIGHTS = ROOT / "rtl/cnn_mnist"


def create_classifier(directory):
    """Scale trained weights to FP32. This graph omits V0 fixed-point truncation."""
    def values(name):
        return np.frombuffer(bytes.fromhex((WEIGHTS / (name + ".mem")).read_text()),
                             dtype=np.int8).astype(np.float32)

    tensors = {
        "w1": np.stack([values(f"conv1_weight_{i}") for i in range(1, 4)]).reshape(3, 1, 5, 5) / 256,
        "b1": values("conv1_bias"),
        "w2": np.stack([values(f"conv2_weight_{i}{j}") for i in range(1, 4)
                        for j in range(1, 4)]).reshape(3, 3, 5, 5) / 128,
        "b2": values("conv2_bias"),
        "wf": values("fc_weight").reshape(10, 48) / 128,
        "bf": values("fc_bias") / 128,
    }
    nodes = []
    source = "pixels"
    for i in (1, 2):
        nodes.extend([
            helper.make_node("Conv", [source, f"w{i}", f"b{i}"], [f"conv{i}"]),
            helper.make_node("Relu", [f"conv{i}"], [f"relu{i}"]),
            helper.make_node("MaxPool", [f"relu{i}"], [f"pool{i}"],
                             kernel_shape=[2, 2], strides=[2, 2]),
        ])
        source = f"pool{i}"
    nodes.extend([
        helper.make_node("Flatten", [source], ["flat"], axis=1),
        helper.make_node("Gemm", ["flat", "wf", "bf"], ["scores"], transB=1),
    ])
    graph = helper.make_graph(
        nodes, "MNIST",
        [helper.make_tensor_value_info("pixels", TensorProto.FLOAT, [1, 1, 28, 28])],
        [helper.make_tensor_value_info("scores", TensorProto.FLOAT, [1, 10])],
        [numpy_helper.from_array(tensor, name) for name, tensor in tensors.items()])
    model = helper.make_model(graph, opset_imports=[helper.make_opsetid("", 17)], ir_version=9)
    directory.mkdir(exist_ok=True, parents=True)
    onnx.save(model, directory / "mnist.onnx")
    export_plan(directory / "mnist.onnx", directory / "mnist.npz")
    for digit in (1, 3):
        data = bytes.fromhex((ROOT / f"tb/cnn_mnist/{digit}_0.mem").read_text())
        image = np.frombuffer(data, dtype=np.uint8).astype(np.float32).reshape(1, 1, 28, 28)
        np.save(directory / f"digit-{digit}.npy", image, allow_pickle=False)


class Classifier(unittest.TestCase):
    def test_mnist_graph(self):
        with tempfile.TemporaryDirectory() as tmp:
            path = Path(tmp)
            create_classifier(path)
            ref = ort.InferenceSession(str(path / "mnist.onnx"), providers=["CPUExecutionProvider"])
            session = GemmSession(path / "mnist.npz", "emulate")
            for digit in (1, 3):
                inputs = {"pixels": np.load(path / f"digit-{digit}.npy", allow_pickle=False)}
                scores, = session.run(["scores"], inputs, profile=True)
                expected, = ref.run(None, inputs)
                self.assertEqual(int(expected.argmax()), digit)
                self.assertEqual(int(scores.argmax()), digit)
                self.assertEqual(session.stats["mapped_macs"], 576*25*3 + 64*75*3 + 48*10)
                self.assertEqual(session.stats["mapped_macs"], session.stats["total_macs"])
                layers = session.stats["layers"]
                self.assertEqual([v["op"] for v in layers if v["route"] == "emulate"],
                                 ["Conv", "Conv", "Gemm"])
                for key in ("tx_bytes", "rx_bytes", "jobs", "total_macs", "mapped_macs", "pl_macs"):
                    self.assertEqual(sum(v[key] for v in layers), session.stats[key])

    def test_linear_and_pool(self):
        from collections import Counter
        a = np.array([[127, 0, -127], [0, 127, 127]], np.float32)
        b = np.array([[127, 127], [0, -127]], np.float32)
        y = _linear(None, [a, b, np.array([2, 4], np.float32)],
                    dict(transA=1, alpha=0.5, beta=2), Counter())
        np.testing.assert_array_equal(y, (a.T @ b) / 2 + [4, 8])
        data = np.arange(24, dtype=np.float32).reshape(1, 2, 3, 4)
        pooled = _host("GlobalAveragePool", [data], {})
        np.testing.assert_array_equal(pooled, np.array([5.5, 17.5]).reshape(1, 2, 1, 1))
        self.assertEqual(_host("Flatten", [data], {"axis": -1}).shape, (6, 4))


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--export", type=Path, required=True)
    create_classifier(parser.parse_args().export)

# SPDX-License-Identifier: Apache-2.0
"""GEMM protocol, graph and PCB model regression tests without a ZCU102."""

from collections import Counter
import ctypes
import errno
import hashlib
from pathlib import Path
import tempfile
import unittest
from unittest.mock import patch

import numpy as np

import gemm_runtime as gemm

DATA = Path(__file__).resolve().parents[3] / "application/v1"
MODEL = DATA / "model/yolo11n_pcb_personalizado_5classes_best.onnx"
IMAGE = DATA / "test/00001__1024__1648___3296.png"


class PanelTests(unittest.TestCase):
    def test_panel_order_padding_and_signed_int32(self):
        rng = np.random.default_rng(392)
        for rows, k, cols in [(1, 1, 1), (17, 27, 47), (32, 4096, 32), (73, 8, 41)]:
            with self.subTest(shape=(rows, k, cols)):
                a = rng.integers(-128, 128, (rows, k), dtype=np.int8)
                b = rng.integers(-128, 128, (k, cols), dtype=np.int8)
                a[0, :] = -128
                b[:, 0] = 127
                payload, _, m, n = gemm.pack_panels(a, b)
                self.assertEqual(payload.nbytes, (m + n) * k * 16)
                self.assertEqual(payload[:min(rows, 16)].tolist(), a[:16, 0].tolist())
                j = m * k * 16
                self.assertEqual(payload[j:j + min(cols, 16)].tolist(), b[0, :16].tolist())
                result = gemm._submit(None, payload, k, m, n)
                self.assertEqual(result.dtype, np.int32)
                padded = np.zeros((m * 16, n * 16), dtype=np.int32)
                padded[:rows, :cols] = a.astype(np.int32) @ b.astype(np.int32)
                np.testing.assert_array_equal(
                    result, padded.reshape(m, 16, n, 16).transpose(0, 2, 1, 3)
                )

    def test_invalid_jobs(self):
        for rows, k, cols in [(0, 1, 1), (1, 4097, 1), (33, 4096, 1), (257, 1, 257)]:
            with self.assertRaises(ValueError):
                gemm.pack_panels(np.zeros((rows, k), np.int8), np.zeros((k, cols), np.int8))
        with self.assertRaises(ValueError):
            gemm.pack_panels(np.zeros((1, 1), np.int8), np.zeros((2, 1), np.int8))

    def test_mocked_ioctl_and_multi_job_matrix(self):
        def mock_ioctl(device, code, job):
            self.assertIs(device, handle)
            self.assertEqual(code, 0x40204E21)
            self.assertEqual(len(job), 32)
            src, dst, k, m, n, reserved = gemm.JOB.unpack(job)
            self.assertEqual(reserved, 0)
            self.assertLessEqual(m * n, 256)
            self.assertLessEqual(k * max(m, n), 8192)
            raw = ctypes.string_at(src, (m + n) * k * 16)
            panels = np.frombuffer(raw, np.int8).reshape(m + n, k, 16).astype(np.int32)
            result = np.einsum("mki,nkj->mnij", panels[:m], panels[m:])
            ctypes.memmove(dst, result.tobytes(), result.nbytes)
            return 0

        handle = object()
        rng = np.random.default_rng(42)
        a = rng.integers(-127, 128, (267, 61), dtype=np.int8)
        b = rng.integers(-127, 128, (61, 517), dtype=np.int8)
        stats = Counter()
        with patch.object(gemm.fcntl, "ioctl", side_effect=mock_ioctl) as ioctl:
            actual = gemm._gemm(handle, a.astype(np.float32), gemm._quantize(b.T), stats)
        self.assertGreater(ioctl.call_count, 1)
        self.assertEqual(ioctl.call_count, stats["jobs"])
        self.assertEqual(stats["pl_macs"], 267 * 61 * 517)
        np.testing.assert_array_equal(actual, gemm._gemm(None, a.astype(np.float32),
                                                        gemm._quantize(b.T), Counter()))

    def test_zero_patches_and_rows(self):
        a = np.zeros((2, 3), np.float32)
        b = np.ones((4, 3), np.float32)
        y = gemm._gemm(None, a, gemm._quantize(b), Counter())
        self.assertEqual(y.shape, (2, 4))
        np.testing.assert_array_equal(y, 0)


class GraphTests(unittest.TestCase):
    def test_dense_conv_asymmetric_padding_stride_and_depthwise(self):
        x = np.arange(40, dtype=np.float32).reshape(1, 2, 4, 5)
        w = np.ones((1, 2, 3, 3), np.float32)
        # Quantization scales are per patch, so define the reference using
        # integer activations before applying the bias.
        attrs = dict(pads=[1, 0, 0, 1], strides=[2, 2])
        bias = np.array([1], dtype=np.float32)
        stats = Counter()
        result = gemm._conv(None, [x, w, bias], attrs, gemm._quantize(w.reshape(1, -1)), stats)
        z = np.pad(x, ((0, 0), (0, 0), (1, 0), (0, 1)))
        expected = np.zeros((1, 1, 2, 2), np.float32)
        for i, j in np.ndindex(2, 2):
            patch = z[:, :, i*2:i*2+3, j*2:j*2+3]
            scale = patch.max() / 127
            expected[0, 0, i, j] = np.rint(patch / scale).sum() * scale + 1
        np.testing.assert_allclose(result, expected, rtol=1e-6)
        self.assertEqual(stats["mapped_conv"], 1)
        self.assertEqual(stats["pl_macs"], 0)
        dw = np.zeros((2, 1, 3, 3), np.float32)
        dw[:, :, 1, 1] = 1
        result = gemm._conv(None, [x, dw], dict(group=2, pads=[1]*4), None, stats)
        np.testing.assert_array_equal(result, x)
        self.assertEqual(stats["total_conv"], 2)
        self.assertEqual(stats["mapped_conv"], 1)

    def test_device_failure_never_falls_back_to_emulation(self):
        session = gemm.GemmSession(MODEL, "/dev/null")
        x = np.zeros(session.input_shape, np.float32)
        with patch.object(gemm.fcntl, "ioctl", side_effect=OSError(errno.ENOTTY, "old driver")):
            with self.assertRaises(OSError) as error:
                session.run([session.output_name], {session.input_name: x})
        self.assertEqual(error.exception.errno, errno.ENOTTY)
        self.assertEqual(session.stats, {})

    def test_pcb_graph_npz_and_onnx_same_outputs(self):
        from pcb_yolo import decode, load_image, preprocess

        x, geom = preprocess(load_image(IMAGE))
        with tempfile.TemporaryDirectory() as tmp:
            out = Path(tmp) / "pcb.npz"
            digest = gemm.export_plan(MODEL, out)
            self.assertEqual(digest, hashlib.sha256(MODEL.read_bytes()).hexdigest())
            source = gemm.GemmSession(MODEL, "emulate")
            with patch.dict("sys.modules", {"onnx": None, "onnxruntime": None}):
                plan = gemm.GemmSession(out, "emulate")
                self.assertEqual(plan.model_sha256, digest)
                self.assertEqual(plan.metadata, source.metadata)
                actual = plan.run(["output0"], {"images": x})[0]
            expected = source.run(["output0"], {"images": x})[0]
            np.testing.assert_array_equal(actual, expected)
            self.assertEqual(actual.shape, (1, 9, 8400))
            self.assertTrue(decode(actual, geom, 0.25, 0.7))
            self.assertEqual(plan.stats["mapped_conv"], 81)
            self.assertEqual(plan.stats["total_conv"], 88)
            self.assertEqual(plan.stats["mapped_macs"], 3207891200)
            self.assertEqual(plan.stats["total_macs"], 3220851200)
            self.assertEqual(plan.stats["pl_macs"], 0)
            self.assertLess(plan.stats["jobs"], 600)


if __name__ == "__main__":
    unittest.main()

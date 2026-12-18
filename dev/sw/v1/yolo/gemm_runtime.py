# SPDX-License-Identifier: Apache-2.0
"""Execute the static ONNX subset used by the PCB detector on GEMM16.

The graph stays FP32 between operators. INT8 inputs and weights are scaled per
patch and per filter, respectively. Every dense Conv and attention MatMul goes
through exactly the same packet layout in hardware and in emulation.
"""

import argparse
from collections import Counter
from contextlib import nullcontext
import fcntl
from functools import lru_cache
import hashlib
import json
from pathlib import Path
import struct
from time import perf_counter

import numpy as np

LANES = 16
MAX_K = 4096
PANEL_DEPTH = 8192
MAX_TILES = 256
JOB = struct.Struct("=QQIIII")
RUN = (1 << 30) | (JOB.size << 16) | (ord("N") << 8) | 0x21


def _block_rows(x):
    """Pack a signed [rows,K] matrix into [ceil(rows/16),K,16]."""
    rows, k = x.shape
    if x.dtype != np.int8 or not rows or not 1 <= k <= MAX_K:
        raise ValueError("GEMM16 expects nonempty INT8 matrices with K in 1..4096")
    if rows % LANES:
        x = np.pad(x, ((0, -rows % LANES), (0, 0)))
    return np.ascontiguousarray(x.reshape(-1, LANES, k).transpose(0, 2, 1))


def _packet(left, right):
    m, k, _ = left.shape
    n = len(right)
    if right.shape[1] != k or max(m, n) * k > PANEL_DEPTH or m * n > MAX_TILES:
        raise ValueError("Incompatible shapes or GEMM16 packet exceeds hardware limits")
    return np.concatenate((left, right)).ravel(), k, m, n


def pack_panels(a, b):
    """Pack one job A[M,K] × B[K,N], with zero-padded M/N tails."""
    return _packet(_block_rows(a), _block_rows(b.T))


@lru_cache(maxsize=256)
def _plan(m, n, k):
    """Minimize estimated transfer bytes plus a fixed setup cost per job.

    Dimensions m,n count 16-wide blocks. The same A or B panel can be reused
    in PL across up to 256 output blocks. The heuristic prices setup at 40 KiB
    (about 50 us at a 64-bit, 100 MHz MM2S interface). Output bytes are fixed.
    """
    limit = PANEL_DEPTH // k

    def cost(shape):
        rows, cols = shape
        am = (m + rows - 1) // rows
        bn = (n + cols - 1) // cols
        return (bn * m + am * n) * k * LANES + am * bn * 40960

    return min(((rows, min(n, limit, MAX_TILES // rows))
                for rows in range(1, min(m, limit, MAX_TILES) + 1)), key=cost)


def _submit(device, payload, k, m, n):
    """Return INT32 [M blocks, N blocks, M lanes, N lanes]."""
    if device is None:
        blocks = payload.reshape(m + n, k, LANES).astype(np.int32)
        a = blocks[:m].transpose(0, 2, 1).reshape(m * LANES, k)
        b = blocks[m:].transpose(0, 2, 1).reshape(n * LANES, k)
        return (a @ b.T).reshape(m, LANES, n, LANES).transpose(0, 2, 1, 3)
    reply = np.empty((m, n, LANES, LANES), dtype=np.int32)
    job = JOB.pack(payload.ctypes.data, reply.ctypes.data, k, m, n, 0)
    fcntl.ioctl(device, RUN, job)
    return reply


def _multiply(device, left, right, stats):
    """Restore row order, converting the device INT32 accumulators to FP32 once."""
    m, k, _ = left.shape
    n = len(right)
    rows, cols = _plan(m, n, k)
    out = np.empty((m, LANES, n, LANES), dtype=np.float32)
    for i in range(0, m, rows):
        for j in range(0, n, cols):
            packet = _packet(left[i:i + rows], right[j:j + cols])
            start = perf_counter()
            block = _submit(device, *packet)
            stats["gemm_ms"] += (perf_counter() - start) * 1000
            stats["jobs"] += 1
            # The driver adds the 64-bit header and strips the 32-bit status.
            stats["tx_bytes"] += packet[0].nbytes + 8
            stats["rx_bytes"] += block.nbytes + 4
            out[i:i + rows, :, j:j + cols, :] = block.transpose(0, 2, 1, 3)
    return out.reshape(m * LANES, n * LANES)


def _quantize(x):
    """Symmetric dynamic INT8 quantization. A row of zeros has unit scale."""
    scale = np.max(np.abs(x), axis=1) / np.float32(127)
    scale[scale == 0] = 1
    values = x / scale[:, None]
    np.rint(values, out=values)
    return _block_rows(values.astype(np.int8)), scale


def _gemm(device, a, weights, stats):
    """Apply A[M,K] to prequantized output-channel rows B.T[N,K]."""
    left, a_scale = _quantize(a)
    right, b_scale = weights
    m, k = a.shape
    n = len(b_scale)
    out = _multiply(device, left, right, stats)[:m, :n]
    stats["mapped_macs"] += m * k * n
    stats["total_macs"] += m * k * n
    if device is not None:
        stats["pl_macs"] += m * k * n
    out *= a_scale[:, None]
    out *= b_scale[None, :]
    return out


def _windows(x, attrs, fill=0):
    if (attrs.get("auto_pad", "NOTSET") != "NOTSET"
            or attrs.get("dilations", [1, 1]) != [1, 1] or attrs.get("ceil_mode", 0)):
        raise ValueError("Only explicit padding, unit dilation and floor sizes are supported")
    t, l, b, r = attrs.get("pads", [0] * 4)
    sy, sx = attrs.get("strides", [1, 1])
    if t or l or b or r:
        x = np.pad(x, ((0, 0), (0, 0), (t, b), (l, r)), constant_values=fill)
    view = np.lib.stride_tricks.sliding_window_view(x, attrs["kernel_shape"], axis=(2, 3))
    return view[:, :, ::sy, ::sx]


def _conv(device, inputs, attrs, weights, stats):
    x, w = inputs[:2]
    filters, channels, kh, kw = w.shape
    attrs.setdefault("kernel_shape", [kh, kw])
    group = attrs.get("group", 1)
    if (channels * group != x.shape[1] or attrs["kernel_shape"] != [kh, kw]
            or (group != 1 and (channels != 1 or filters != group))):
        raise ValueError("Supported Conv modes are dense and depthwise (multiplier one)")
    windows = _windows(x, attrs)
    batch, _, h, width = windows.shape[:4]
    stats["total_conv"] += 1
    if group == 1:
        # Collect neighboring spatial positions together to avoid a strided
        # copy per patch. K still indexes channel, kernel row, kernel column.
        patches = windows.transpose(1, 4, 5, 0, 2, 3).reshape(channels * kh * kw, -1).T
        y = _gemm(device, patches, weights, stats)
        y = y.reshape(batch, h, width, filters).transpose(0, 3, 1, 2)
        stats["mapped_conv"] += 1
    else:
        # A dense GEMM for depthwise would spend most lanes on zeros.
        y = np.einsum("bchwij,cij->bchw", windows, w[:, 0])
        stats["total_macs"] += batch * h * width * filters * kh * kw
    if len(inputs) == 3 and inputs[2] is not None:
        y += inputs[2][None, :, None, None]
    return y


def _matmul(device, a, b, stats):
    if a.ndim < 2 or a.shape[:-2] != b.shape[:-2] or a.shape[-1] != b.shape[-2]:
        raise ValueError("GEMM16 MatMul requires matching batch dimensions and K")
    out = np.empty(a.shape[:-1] + (b.shape[-1],), dtype=np.float32)
    for batch in np.ndindex(a.shape[:-2]):
        out[batch] = _gemm(device, a[batch], _quantize(b[batch].T), stats)
    return out


_BINARY = {"Add": np.add, "Sub": np.subtract, "Mul": np.multiply, "Div": np.divide}
_OPS = set(_BINARY) | {
    "Conv", "MatMul", "MaxPool", "Reshape", "Concat", "Transpose", "Softmax",
    "Sigmoid", "Split", "Slice", "Resize", "Gemm", "Relu", "Flatten", "GlobalAveragePool",
}


def _linear(device, inputs, attrs, stats):
    """ONNX Gemm, with transposition, scale and optional broadcast bias."""
    a, b = inputs[:2]
    if a.ndim != 2 or b.ndim != 2:
        raise ValueError("Gemm requires rank-two operands")
    if attrs.get("transA", 0):
        a = a.T
    if attrs.get("transB", 0):
        b = b.T
    y = _matmul(device, a, b, stats)
    y *= np.float32(attrs.get("alpha", 1))
    if len(inputs) == 3 and inputs[2] is not None:
        y += np.float32(attrs.get("beta", 1)) * inputs[2]
    return y


def _host(op, inputs, attrs):
    x = inputs[0]
    if op in _BINARY:
        return _BINARY[op](*inputs)
    if op == "Relu":
        return np.maximum(x, 0)
    if op == "GlobalAveragePool":
        if x.ndim < 3:
            raise ValueError("GlobalAveragePool expects N,C and spatial axes")
        return np.mean(x, axis=tuple(range(2, x.ndim)), keepdims=True)
    if op == "Flatten":
        axis = attrs.get("axis", 1)
        if not -x.ndim <= axis <= x.ndim:
            raise ValueError("Invalid Flatten axis")
        return x.reshape(int(np.prod(x.shape[:axis])), int(np.prod(x.shape[axis:])))
    if op == "Sigmoid":
        with np.errstate(over="ignore"):
            return 1 / (1 + np.exp(-x))
    if op == "Concat":
        return np.concatenate(inputs, axis=attrs["axis"])
    if op == "Split":
        sizes = inputs[1]
        axis = attrs.get("axis", 0)
        if sum(sizes) != x.shape[axis]:
            raise ValueError("Invalid ONNX split lengths")
        return np.split(x, np.cumsum(sizes)[:-1], axis=axis)
    if op == "Reshape":
        shape = inputs[1]
        if not attrs.get("allowzero", 0):
            shape = [d if d else x.shape[i] for i, d in enumerate(shape)]
        return x.reshape(shape)
    if op == "Transpose":
        return x.transpose(attrs.get("perm"))
    if op == "MaxPool":
        return _windows(x, attrs, -np.inf).max(axis=(-2, -1))
    if op == "Softmax":
        axis = attrs.get("axis", -1)
        y = np.exp(x - x.max(axis=axis, keepdims=True))
        return y / y.sum(axis=axis, keepdims=True)
    if op == "Slice":
        starts, stops = inputs[1:3]
        axes = inputs[3] if len(inputs) > 3 and inputs[3] is not None else range(len(starts))
        steps = inputs[4] if len(inputs) > 4 and inputs[4] is not None else [1] * len(starts)
        index = [slice(None)] * x.ndim
        for axis, start, stop, step in zip(axes, starts, stops, steps):
            index[axis] = slice(start, stop, step)
        return x[tuple(index)]
    if op == "Resize":
        if (attrs.get("mode", "nearest") != "nearest"
                or attrs.get("coordinate_transformation_mode") != "asymmetric"
                or attrs.get("nearest_mode") != "floor"
                or len(inputs) != 3 or not np.array_equal(inputs[2], [1, 1, 2, 2])):
            raise ValueError("Expected the PCB model's 2x nearest-neighbor resize")
        return x.repeat(2, axis=2).repeat(2, axis=3)
    raise ValueError(f"Unsupported ONNX operator {op}")


PLAN_FORMAT = "cidigital.gemm16.v1"


def _read_onnx(model):
    # ONNX is only a host dependency. Linux on the board reads a portable NPZ.
    import onnx
    from onnx import helper, numpy_helper

    data = Path(model).read_bytes()
    proto = onnx.load_model_from_string(data)
    onnx.checker.check_model(proto)
    graph = proto.graph
    versions = {v.domain: v.version for v in proto.opset_import}
    if (versions.get("") != 17 or len(graph.input) != 1 or len(graph.output) != 1
            or any(t.type.tensor_type.elem_type != onnx.TensorProto.FLOAT
                   for t in (graph.input[0], graph.output[0]))):
        raise ValueError("Expected opset 17 and a single FP32 input/output")
    constants = {v.name: numpy_helper.to_array(v) for v in graph.initializer}
    nodes = []
    for node in graph.node:
        if node.domain or node.op_type not in _OPS:
            raise ValueError(f"Unsupported ONNX operator {node.domain}:{node.op_type}")
        attrs = {}
        for attr in node.attribute:
            value = helper.get_attribute_value(attr)
            attrs[attr.name] = value.decode() if isinstance(value, bytes) else value
        nodes.append((node.op_type, list(node.input), list(node.output), attrs))
    plan = {
        "format": PLAN_FORMAT,
        "model_sha256": hashlib.sha256(data).hexdigest(),
        "metadata": {item.key: item.value for item in proto.metadata_props},
        "input_name": graph.input[0].name,
        "output_name": graph.output[0].name,
        "input_shape": [d.dim_value for d in graph.input[0].type.tensor_type.shape.dim],
        "output_shape": [d.dim_value for d in graph.output[0].type.tensor_type.shape.dim],
        "constants": list(constants),
        "nodes": nodes,
    }
    return plan, constants


def export_plan(model, destination):
    """Write graph metadata as JSON bytes and constants as numeric arrays."""
    if Path(destination).suffix.lower() != ".npz" or Path(model).resolve() == Path(destination).resolve():
        raise ValueError("Use a separate .npz plan file")
    plan, constants = _read_onnx(model)
    header = json.dumps(plan, allow_nan=False, separators=(",", ":")).encode()
    # Tensor names can contain slashes. Only numeric positions become ZIP members.
    with Path(destination).open("wb") as stream:
        np.savez(stream, *constants.values(), graph=np.frombuffer(header, dtype=np.uint8))
    return plan["model_sha256"]


def _read_plan(path):
    with np.load(path, allow_pickle=False) as archive:
        plan = json.loads(archive["graph"].tobytes())
        if plan.get("format") != PLAN_FORMAT:
            raise ValueError("Unsupported GEMM16 graph format")
        constants = {name: archive[f"arr_{i}"] for i, name in enumerate(plan["constants"])}
    return plan, constants


class GemmSession:
    """Static FP32 ONNX graph, with either GEMM16 ioctls or explicit emulation."""

    def __init__(self, model, device):
        if not device:
            raise ValueError("Specify the GEMM16 device or 'emulate'")
        self.device = str(device)
        read = _read_plan if Path(model).suffix.lower() == ".npz" else _read_onnx
        plan, self.constants = read(model)
        self.metadata = plan["metadata"]
        self.model_sha256 = plan["model_sha256"]
        self.input_name = plan["input_name"]
        self.output_name = plan["output_name"]
        self.input_shape = plan["input_shape"]
        self.output_shape = plan["output_shape"]
        self.uses = Counter()
        self.nodes = []
        self.stats = {}
        for op, inputs, outputs, attrs in plan["nodes"]:
            if op not in _OPS:
                raise ValueError(f"Unsupported ONNX operator {op}")
            self.uses.update(name for name in inputs if name)
            weights = None
            if op == "Conv" and attrs.get("group", 1) == 1:
                w = self.constants.get(inputs[1])
                if w is None or w.ndim != 4 or w.dtype != np.float32:
                    raise ValueError("Expected static FP32 Conv weights in OIHW order")
                weights = _quantize(w.reshape(len(w), -1))
            self.nodes.append((op, inputs, outputs, attrs, weights))

    def run(self, outputs, feeds, profile=False):
        if outputs != [self.output_name] or list(feeds) != [self.input_name]:
            raise ValueError("Incorrect model input or output names")
        x = feeds[self.input_name]
        if x.dtype != np.float32 or list(x.shape) != self.input_shape or not np.isfinite(x).all():
            raise ValueError("Invalid model input shape, dtype or values")
        stats = dict.fromkeys(("jobs", "tx_bytes", "rx_bytes", "mapped_macs", "total_macs",
                               "pl_macs", "mapped_conv", "total_conv", "gemm_ms"), 0)
        self.stats = {}
        layers = []
        values = {**self.constants, **feeds}
        remaining = self.uses.copy()
        context = nullcontext() if self.device == "emulate" else open(self.device, "rb", buffering=0)
        with context as device:
            for op, names, out, attrs, weights in self.nodes:
                if profile:
                    before = stats.copy()
                    started = perf_counter()
                inputs = [values[name] if name else None for name in names]
                if op == "Conv":
                    result = _conv(device, inputs, attrs, weights, stats)
                elif op == "Gemm":
                    result = _linear(device, inputs, attrs, stats)
                elif op == "MatMul":
                    result = _matmul(device, *inputs, stats)
                else:
                    result = _host(op, inputs, attrs)
                results = result if op == "Split" else [result]
                if len(results) != len(out):
                    raise ValueError(f"Unexpected output count for {op}")
                values.update(zip(out, results))
                if profile:
                    elapsed = (perf_counter() - started) * 1000
                    delta = {key: stats[key] - before[key] for key in (
                        "jobs", "tx_bytes", "rx_bytes", "total_macs", "mapped_macs",
                        "pl_macs", "gemm_ms")}
                    route = "cpu" if not delta["jobs"] else ("npu" if device is not None else "emulate")
                    layers.append(dict(op=op, output=out[0], route=route,
                                       operator_ms=elapsed, **delta))
                for name in names:
                    if name:
                        remaining[name] -= 1
                        if not remaining[name] and name != self.output_name:
                            del values[name]
        y = values[self.output_name]
        if list(y.shape) != self.output_shape or y.dtype != np.float32 or not np.isfinite(y).all():
            raise ValueError("Invalid model output shape, dtype or values")
        if profile:
            stats["layers"] = layers
        self.stats = stats
        return [y]


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description="Export an ONNX graph for GEMM16 without ONNX on the target")
    parser.add_argument("model", type=Path)
    parser.add_argument("plan", type=Path)
    args = parser.parse_args()
    digest = export_plan(args.model, args.plan)
    print(f"{args.plan}  source_sha256={digest}")

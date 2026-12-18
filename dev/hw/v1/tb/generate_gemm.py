"""Build AXIS packets and independent INT32 results, including a real YOLO job."""
from pathlib import Path
import ctypes
import sys
from unittest.mock import patch

import numpy as np

DEV = Path(__file__).resolve().parents[3]
sys.path.insert(0, str(DEV / "sw/v1/yolo"))
import gemm_runtime as rt
from pcb_yolo import preprocess, load_image


def packet(data, k, m, n):
    header = np.array([k, m, n, 0x474d], dtype="<u2")
    words = np.frombuffer(header.tobytes() + data.tobytes(), dtype="<u8")
    return words


def write(f, words, results=None):
    reply = [1] if results is None else [0] + results.astype("<u4").ravel().tolist()
    print(len(words), len(reply), file=f)
    for word in words:
        print(f"{word:016x}", file=f)
    for word in reply:
        print(f"{word:08x}", file=f)


def generate(f):
    rng = np.random.default_rng(42)
    for rows, cols, k in [(1, 1, 1), (33, 25, 13), (32, 32, 4096), (17, 35, 576)]:
        a = rng.integers(-128, 128, size=(rows,k), dtype=np.int8)
        b = rng.integers(-128, 128, size=(k,cols), dtype=np.int8)
        data, _, m, n = rt.pack_panels(a, b)
        words = packet(data, k, m, n)
        result = np.zeros((m*16, n*16), dtype=np.int32)
        result[:rows,:cols] = a.astype(np.int32) @ b.astype(np.int32)
        expected = result.reshape(m,16,n,16).transpose(0,2,1,3)
        if k == 13:
            write(f, words[:-1])
            write(f, np.append(words, np.uint64(0)))
            write(f, packet(data[:8], 4096, 3, 1))
            write(f, packet(data[:8], 1, 16, 17))
            write(f, [0])
        write(f, words, expected)

    # Capture a complete request from the model without touching the FPGA.
    class Captured(Exception):
        pass

    def intercept(fd, command, job):
        addr, _, k, m, n, reserved = rt.JOB.unpack(job)
        assert command == 0x40204e21 and reserved == 0 and k == 27
        raw = ctypes.string_at(addr, (m+n)*k*16)
        data = np.frombuffer(raw, dtype=np.int8).reshape(m+n, k, 16)
        a = data[:m].transpose(0, 2, 1).astype(np.int32)
        b = data[m:].astype(np.int32)
        expected = np.einsum('mik,nkj->mnij', a, b)
        write(f, packet(data, k, m, n), expected)
        print(f"YOLO11 PCB Conv0: {m}x{n} blocks, K={k}, {expected.size} results")
        raise Captured

    model = next((DEV / 'application/v1/model').glob('*.onnx'))
    image = next((DEV / 'application/v1/test').glob('*.png'))
    session = rt.GemmSession(model, '/dev/null')
    x, _ = preprocess(load_image(image))
    with patch.object(rt.fcntl, 'ioctl', side_effect=intercept):
        try:
            session.run([session.output_name], {session.input_name: x})
        except Captured:
            return
    raise RuntimeError("No job generated")


if __name__ == "__main__":
    with open("gemm.txt","w") as f:
        generate(f)
        print("0 0", file=f)

"""Run every GEMM16 job of one inference through the Verilated RTL."""
import argparse
from pathlib import Path
import json
import struct
import subprocess
import sys
from unittest.mock import patch

import numpy as np

HW = Path(__file__).resolve().parents[1]
DEV = HW.parents[1]
sys.path[:0] = [str(DEV / 'sw/v1/yolo'), str(DEV / 'sw/camera')]
import gemm_runtime as rt
from pcb_yolo import annotate, decode, preprocess, load_image
from pcb_shape import adapt_pcb
from capture import capture_frame


def run(model, image, build, size, tensor=None):
    session = rt.GemmSession(model, 'emulate')
    if tensor is None:
        if size != (640, 640):
            adapt_pcb(session, *size)
        pixels, geometry = preprocess(image, size)
    else:
        pixels = np.load(tensor, allow_pickle=False)
    original = rt._submit
    jobs = 0
    with subprocess.Popen([str(build / 'Vnpu_gemm16')], stdin=subprocess.PIPE,
                          stdout=subprocess.PIPE) as sim:
        def check(device, payload, k, m, n):
            nonlocal jobs
            sim.stdin.write(struct.pack('<4H', k, m, n, 0x474d))
            sim.stdin.write(payload.tobytes())
            sim.stdin.flush()
            raw = sim.stdout.read(4 + m*n*1024)
            if len(raw) != 4 + m*n*1024 or raw[:4] != bytes(4):
                raise RuntimeError(f"Invalid stream in job {jobs}")
            output = np.frombuffer(raw, dtype='<i4', offset=4).reshape(m,n,16,16)
            np.testing.assert_array_equal(output, original(None, payload, k, m, n))
            jobs += 1
            if jobs % 50 == 0:
                print('RTL verified jobs', jobs, flush=True)
            return output

        with patch.object(rt, '_submit', check):
            (result,) = session.run([session.output_name], {session.input_name: pixels})
        sim.stdin.close()
        if sim.wait(timeout=10) or not jobs or jobs != session.stats['jobs']:
            raise RuntimeError("Incomplete detector simulation")
    if tensor is not None:
        directory = build / "tensors"
        directory.mkdir(exist_ok=True)
        np.save(directory / (tensor.stem + "-result.npy"), result, allow_pickle=False)
        print(f"PASS graph RTL: {jobs} verified jobs, output shape {result.shape}")
        return
    detections = decode(result, geometry, .25, .70)
    report = dict(session.stats, network_size=size, rtl_jobs=jobs, detections=detections, model_sha256=session.model_sha256)
    build = build / ('%dx%d' % size)
    build.mkdir(exist_ok=True)
    (build / 'result.json').write_text(json.dumps(report, indent=2))
    annotate(image, detections).save(build / 'detections.png')
    print(f'PASS YOLO RTL: {jobs} verified jobs, {len(detections)} detections')


if __name__ == '__main__':
    cli = argparse.ArgumentParser(description=__doc__)
    cli.add_argument('--model', type=Path, default=next((DEV / 'application/v1/model').glob('*.onnx')))
    cli.add_argument('--size', default='640x640')
    source = cli.add_mutually_exclusive_group(required=True)
    source.add_argument('--frame', type=Path)
    source.add_argument('--image', type=Path)
    source.add_argument('--tensor', type=Path, help='Prepared FP32 .npy input for any supported model')
    args = cli.parse_args()
    image = capture_frame(args.frame) if args.frame else None
    if args.image:
        image = load_image(args.image)
    run(args.model, image, HW / 'build/detector-sim',
        tuple(map(int, args.size.split('x'))), args.tensor)

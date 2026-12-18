#!/usr/bin/env python3
# SPDX-License-Identifier: Apache-2.0
"""Exercise SCCB and DVP capture in XSim, optionally replaying a PCB image."""

import argparse
from pathlib import Path
import struct
import subprocess
import tempfile

CAMERA = Path(__file__).resolve().parents[1]
WIDTH, HEIGHT = 640, 480


def encode_scene(path, work):
    from PIL import Image, ImageOps

    with Image.open(path) as source:
        frame = ImageOps.pad(source.convert("RGB"), (WIDTH, HEIGHT), color=(114, 114, 114))
    pixels = [(r >> 3) << 11 | (g >> 2) << 5 | (b >> 3) for r, g, b in frame.getdata()]
    (work / "scene.hex").write_text("".join(f"{value:04x}\n" for value in pixels))
    return struct.pack(f"<{len(pixels)}H", *pixels)


def simulate(work, source, output):
    def run(*args):
        result = subprocess.run(args, cwd=work, stdout=subprocess.PIPE,
                                stderr=subprocess.STDOUT, text=True)
        print(result.stdout, end="", flush=True)
        result.check_returncode()
        return result.stdout

    expected = encode_scene(source, work) if source else None
    defines = ["-d", "FRAME_FILE"] if source else []
    run("xvlog", *sorted((CAMERA / "rtl").glob("*.v")))
    run("xvlog", "-sv", *defines, *sorted((CAMERA / "sim").glob("*.sv")))
    for test in ("frame_dma", "vga"):
        run("xelab", "-mt", "2", "tb_ov7670_" + test, "-s", test)
        log = run("xsim", test, "--runall")
        if not any(line.startswith("PASS:") for line in log.splitlines()):
            raise RuntimeError(f"{test} failed")
    if source:
        words = (work / "stream.hex").read_text().split()
        actual = b"".join(struct.pack("<I", int(word, 16)) for word in words)
        if actual != expected:
            raise RuntimeError("Captured bytes differ from the RGB565 input")
        output.write_bytes(actual)
        print(f"PASS: {len(actual)} bytes from AXI stream saved to {output}")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--input", type=Path, help="JPEG/PNG to replay on DVP")
    parser.add_argument("--output", type=Path, help="Raw little-endian RGB565 frame")
    args = parser.parse_args()
    if bool(args.input) != bool(args.output):
        parser.error("--input and --output must be used together")
    if args.input and args.input.resolve() == args.output.resolve():
        parser.error("Refusing to overwrite the source image")
    with tempfile.TemporaryDirectory() as temp:
        simulate(Path(temp), args.input, args.output)


if __name__ == "__main__":
    main()

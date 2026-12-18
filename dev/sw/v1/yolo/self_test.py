#!/usr/bin/env python3
"""Exercise the full detector on a known VGA frame before connecting the sensor."""
import argparse
from collections import Counter
import json
from pathlib import Path

from pcb_yolo import Detector, load_image

HERE = Path(__file__).resolve().parent


def compare(result, expected):
    stats = result["compute"]
    if result["backend"] == "npu" and stats["pl_macs"] != expected["mapped_macs"]:
        raise ValueError("Unexpected hardware MAC count")
    for key in ("jobs", "mapped_macs", "total_macs", "tx_bytes", "rx_bytes"):
        if stats[key] != expected[key]:
            raise ValueError(f"Unexpected {key}: {stats[key]}")
    boxes = result["detections"].copy()
    for ref in expected["detections"]:
        for i, box in enumerate(boxes):
            if (box["class_id"] == ref["class_id"] and abs(box["score"] - ref["score"]) <= 0.06
                    and max(abs(a-b) for a,b in zip(ref["xyxy"], box["xyxy"])) <= 5):
                boxes.pop(i)
                break
        else:
            raise ValueError(f"Missing reference detection {ref}")
    if boxes:
        raise ValueError(f"Unexpected extra detections {boxes}")


def main():
    cli = argparse.ArgumentParser(description=__doc__)
    cli.add_argument("--model", type=Path, default=HERE/"pcb.npz")
    cli.add_argument("--backend", choices=["npu", "emulate"], default="npu")
    cli.add_argument("--device", default="/dev/npu_tile")
    args = cli.parse_args()
    fixture = HERE/"fixtures"
    expected = json.loads((fixture/"expected-vga.json").read_text())
    try:
        detector = Detector(args.model, backend=args.backend, device=args.device, size="640x480")
        if detector.session.model_sha256 != expected["model_sha256"]:
            raise ValueError("Unexpected model")
        result = detector.predict(load_image(fixture/"pcb-vga.png"))
        print(json.dumps(result, indent=2))
        compare(result, expected)
        counts = Counter(b['class_name'] for b in result['detections'])
        print(f"PASS PCB {args.backend} 640x480: {dict(counts)}")
    except (OSError, ValueError, RuntimeError) as exc:
        cli.exit(1, f"FAIL PCB {args.backend}: {exc}\n")


if __name__ == "__main__":
    main()

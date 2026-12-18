"""Check the NPZ source and format using only Python's standard library."""
import hashlib
import json
import sys
from pathlib import Path
from zipfile import ZipFile

with ZipFile(sys.argv[2]) as archive:
    raw = archive.read("graph.npy")
    if raw[:6] != b"\x93NUMPY" or archive.testzip() is not None:
        raise SystemExit("Corrupt NPZ")
    width = 2 if raw[6] == 1 else 4
    start = 8 + width + int.from_bytes(raw[8:8+width], "little")
    graph = json.loads(raw[start:])
    if (graph["format"] != "cidigital.gemm16.v1"
            or graph["model_sha256"] != hashlib.sha256(Path(sys.argv[1]).read_bytes()).hexdigest()
            or any(f"arr_{i}.npy" not in archive.namelist() for i in range(len(graph["constants"])))):
        raise SystemExit("The detector plan does not match the ONNX file")

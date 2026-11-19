"""Verify a trained exported model predicts identically in Python, C++ and JS.

Usage: python3 scripts/verify_exported_model.py models/manifests/<model>.json

Exit codes: 0 = parity confirmed, 1 = mismatch, 2 = C++/Node not available.
"""

from __future__ import annotations

import json
import shutil
import subprocess
import sys
import tempfile
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ROOT / "engines" / "python"))

from neurosense_nn import from_json  # noqa: E402


def parse_cli_output(text: str) -> list[list[float]]:
    return [[float(value) for value in line.split()] for line in text.strip().splitlines() if line.strip()]


def main(argv: list[str]) -> int:
    if len(argv) != 2:
        print("usage: verify_exported_model.py <model.json>", file=sys.stderr)
        return 2
    model_path = Path(argv[1])
    cpp_binary = ROOT / "engines" / "cpp" / "build" / "infer"
    node_binary = shutil.which("node")
    js_tool = ROOT / "engines" / "javascript" / "tools" / "infer.js"
    if not cpp_binary.is_file() or node_binary is None or not js_tool.is_file():
        print("C++ binary or Node.js not available — run the C++ build first", file=sys.stderr)
        return 2

    model = from_json(model_path)
    inputs = [[0.0] * model.input_size for _ in range(3)]
    with tempfile.TemporaryDirectory() as directory:
        inputs_path = Path(directory) / "inputs.json"
        inputs_path.write_text(json.dumps({"inputs": inputs}), encoding="utf-8")
        cpp = subprocess.run(
            [str(cpp_binary), str(model_path), str(inputs_path)],
            capture_output=True, text=True, check=False,
        )
        js = subprocess.run(
            [node_binary, str(js_tool), str(model_path), str(inputs_path)],
            capture_output=True, text=True, check=False,
        )
    if cpp.returncode != 0 or js.returncode != 0:
        print(f"inference failed: cpp={cpp.stderr} js={js.stderr}", file=sys.stderr)
        return 1

    python_output = model.predict(inputs)
    cpp_output = parse_cli_output(cpp.stdout)
    js_output = parse_cli_output(js.stdout)
    if not (len(python_output) == len(cpp_output) == len(js_output)):
        print("parity FAILED: output row counts differ", file=sys.stderr)
        return 1

    worst = 0.0
    for py_row, cpp_row, js_row in zip(python_output, cpp_output, js_output):
        for py_value, cpp_value, js_value in zip(py_row, cpp_row, js_row):
            worst = max(worst, abs(py_value - cpp_value), abs(py_value - js_value))
    if worst > 1e-6:
        print(f"parity FAILED: max absolute difference {worst:.3e}", file=sys.stderr)
        return 1

    print(f"parity OK: Python, C++ and JS agree (max |diff| = {worst:.3e})")
    return 0


if __name__ == "__main__":
    raise SystemExit(main(sys.argv))

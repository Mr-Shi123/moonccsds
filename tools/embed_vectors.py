#!/usr/bin/env python3
"""Embed the JSON vectors as formatted MoonBit tests without running the reference code."""

import argparse
import json
from pathlib import Path
import subprocess
import sys

if __name__ == "__main__":
    sys.path.insert(0, str(Path(__file__).resolve().parent))

from gen_vectors import ROOT, TABLES, vector_path, write_outputs


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--check", action="store_true", help="compare without writing files")
    args = parser.parse_args()
    outputs = {}
    for name, module in TABLES.items():
        path = vector_path(name)
        try:
            data = json.loads(path.read_text(encoding="utf-8"))
            source = module.render(data)
        except (OSError, KeyError, TypeError, ValueError) as error:
            parser.error(f"{path.name}: {error}")
        formatted = subprocess.run(
            ["moonfmt", "-"], input=source, text=True, encoding="utf-8",
            stdout=subprocess.PIPE, check=True,
        )
        outputs[ROOT / (name + "_vectors_test.mbt")] = formatted.stdout
    write_outputs(outputs, args.check)


if __name__ == "__main__":
    main()

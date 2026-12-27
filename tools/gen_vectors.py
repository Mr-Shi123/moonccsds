#!/usr/bin/env python3
"""Regenerate the JSON differential vectors from fixed seeds."""

import argparse
from importlib.metadata import PackageNotFoundError, version
import json
from pathlib import Path
import sys

# Isolated Python (-I) leaves the script directory off the import path.
ROOT = Path(__file__).resolve().parents[1]
if __name__ == "__main__":
    sys.path.insert(0, str(ROOT / "tools"))

import gen_seqcount_vectors
import gen_spacepacket_vectors
import gen_timecode_vectors
import gen_tm_frame_vectors
import tmref


# Each module has an independent RNG and exposes both sides of the JSON file.
# Reference libraries are imported only by the generation side.
TABLES = {
    "packet/spacepacket": gen_spacepacket_vectors,
    "packet/seqcount": gen_seqcount_vectors,
    "timecode/timecode": gen_timecode_vectors,
    "tm/tm_frame": gen_tm_frame_vectors,
    "tm/tm_extract": tmref,
}


def vector_path(name):
    return ROOT / "vectors" / (Path(name).name + ".json")


def dump(data):
    """One row per line so a changed test case gets its own diff."""
    tables = []
    for name, rows in data.items():
        body = ",\n".join("    " + json.dumps(row, separators=(",", ":")) for row in rows)
        tables.append(f'  "{name}": [\n{body}\n  ]')
    return "{\n" + ",\n".join(tables) + "\n}\n"


def write_outputs(outputs, check):
    """Compare all outputs without touching the tree in check mode."""
    stale = []
    for path, text in outputs.items():
        name = path.relative_to(ROOT).as_posix()
        content = text.encode("utf-8")
        if path.is_file() and path.read_bytes() == content:
            print(f"OK {name}")
        elif check:
            stale.append(name)
        else:
            path.parent.mkdir(parents=True, exist_ok=True)
            path.write_bytes(content)
            print(f"Wrote {name}")
    if stale:
        sys.exit("Missing or stale: " + ", ".join(stale))


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--check", action="store_true", help="compare without writing files")
    args = parser.parse_args()
    try:
        reference = version("spacepackets")
    except PackageNotFoundError:
        reference = None
    if reference != "0.32.0":
        parser.error("install the reference version from tools/requirements.txt")
    outputs = {
        vector_path(name): dump(module.vectors()) for name, module in TABLES.items()
    }
    write_outputs(outputs, args.check)


if __name__ == "__main__":
    main()

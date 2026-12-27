#!/usr/bin/env python3
"""Generate MoonBit test vectors for the sequence counter from the reference implementation.

The vectors are produced by ``spacepackets`` (PyPI, Apache-2.0), see
``tools/requirements.txt``, and written as a MoonBit source file so that the
tests need no file access and run on every backend.

The reference counts with ``CcsdsFileSeqCountProvider``, which keeps its count
in a file and is the only counter in the package that rolls over from 16383 to
0. Each vector is the count written to that file first, then what
``get_and_increment`` returned for every call that followed.

Usage:
    python tools/gen_seqcount_vectors.py packet/seqcount_vectors_test.mbt

Run ``moon fmt`` afterwards; the formatter re-wraps long lines.
"""

import random
import sys
import tempfile
from pathlib import Path

RUNS = 100
SEED = 20261219
MODULUS = 16384
# How many packets a run counts; kept small so the generated file stays compact.
MAX_STEPS = 80


def vectors():
    """Random starting counts; every other run starts close to the wrap."""
    from spacepackets.seqcount import CcsdsFileSeqCountProvider

    rng = random.Random(SEED)
    runs = []
    with tempfile.TemporaryDirectory() as directory:
        file_name = Path(directory) / "seqcnt.txt"
        for _ in range(RUNS):
            if rng.randrange(2):
                start = rng.randint(MODULUS - MAX_STEPS - 1, MODULUS - 1)
            else:
                start = rng.randint(0, MODULUS - 1)
            file_name.write_text(f"{start}\n", encoding="ascii")
            counter = CcsdsFileSeqCountProvider(file_name=file_name)
            values = [
                counter.get_and_increment() for _ in range(rng.randint(1, MAX_STEPS))
            ]
            assert values[0] == start
            runs.append([start, values])
    return {"runs": runs}


def render(data):
    runs = data["runs"]
    return TEMPLATE.format(
        run_lines="\n".join(
            "  ({:d}, [{}]),".format(start, ", ".join(f"{n:d}" for n in values))
            for start, values in runs
        ),
        runs=len(runs),
        seed=SEED,
    )


def main():
    if len(sys.argv) != 2:
        sys.exit(__doc__)
    text = render(vectors())
    with open(sys.argv[1], "w", encoding="utf-8", newline="\n") as out:
        out.write(text)


TEMPLATE = """\
// Copyright 2026 Mr-Shi123
// SPDX-License-Identifier: Apache-2.0
//
// GENERATED FILE - DO NOT EDIT. Regenerate with
//     python tools/gen_seqcount_vectors.py packet/seqcount_vectors_test.mbt
// followed by `moon fmt`.
//
// The counts come from the Python reference implementation spacepackets 0.32.0
// (PyPI, Apache-2.0), seeded with {seed}, so every run produces the same file.

///|
/// (starting count, then the counts handed out by `get_and_increment`), for
/// {runs} runs. The starting count is the first of them.
let seqcount_vectors : Array[(Int, Array[Int])] = [
{run_lines}
]
"""


if __name__ == "__main__":
    main()

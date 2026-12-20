#!/usr/bin/env python3
"""Decode CDS time codes produced by moonccsds with the reference implementation.

Reads lines of the form produced by the MoonBit side::

    <time code octets in hex> <ccsds days> <ms of day>

and checks that ``spacepackets`` (see ``tools/requirements.txt``) decodes each
time code to exactly those fields. This is the reverse of the embedded
vectors: there the reference implementation produces the octets, here it
consumes them. Only the seven-octet form is covered, the one the reference
implementation knows.

Usage:
    python tools/check_cds_roundtrip.py < dump.txt
"""

import sys

from spacepackets.ccsds.time.cds import CdsShortTimestamp


def main():
    checked = 0
    for number, line in enumerate(sys.stdin, start=1):
        line = line.strip()
        if not line:
            continue
        fields = line.split()
        if len(fields) != 3:
            sys.exit(f"line {number}: expected 3 fields, got {len(fields)}")
        wire = bytes.fromhex(fields[0])
        days = int(fields[1])
        ms_of_day = int(fields[2])
        stamp = CdsShortTimestamp.unpack(wire)
        if (stamp.ccsds_days, stamp.ms_of_day) != (days, ms_of_day):
            sys.exit(
                f"line {number}: decoded {(stamp.ccsds_days, stamp.ms_of_day)}, "
                f"expected {(days, ms_of_day)}"
            )
        if bytes(stamp.pack()) != wire:
            sys.exit(f"line {number}: reference re-encoding differs from input")
        checked += 1
    if checked == 0:
        sys.exit("no input lines")
    print(f"OK: {checked} time codes decoded to the expected fields")


if __name__ == "__main__":
    main()

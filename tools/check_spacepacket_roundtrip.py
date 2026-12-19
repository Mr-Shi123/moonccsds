#!/usr/bin/env python3
"""Decode space packet headers produced by moonccsds with the reference implementation.

Reads lines of the form produced by the MoonBit side::

    <header octets in hex> <version> <type> <secondary header flag> <apid> <flags> <sequence count> <data length>

and checks that ``spacepackets`` (see ``tools/requirements.txt``) decodes each
header to exactly those fields. This is the reverse of the embedded vectors:
there the reference implementation produces the octets, here it consumes them.

Usage:
    python tools/check_spacepacket_roundtrip.py < dump.txt
"""

import sys

from spacepackets.ccsds.spacepacket import PacketType, SequenceFlags, SpacePacketHeader


def main():
    checked = 0
    for number, line in enumerate(sys.stdin, start=1):
        line = line.strip()
        if not line:
            continue
        fields = line.split()
        if len(fields) != 8:
            sys.exit(f"line {number}: expected 8 fields, got {len(fields)}")
        wire = bytes.fromhex(fields[0])
        expected = [int(value) for value in fields[1:]]
        header = SpacePacketHeader.unpack(wire)
        actual = [
            header.ccsds_version,
            int(header.packet_type),
            int(header.sec_header_flag),
            header.apid,
            int(header.seq_flags),
            header.seq_count,
            header.data_len,
        ]
        if actual != expected:
            sys.exit(f"line {number}: decoded {actual}, expected {expected}")
        if bytes(header.pack()) != wire:
            sys.exit(f"line {number}: reference re-encoding differs from input")
        checked += 1
    if checked == 0:
        sys.exit("no input lines")
    print(f"OK: {checked} headers decoded to the expected fields")


if __name__ == "__main__":
    main()

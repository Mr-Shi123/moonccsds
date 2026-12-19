#!/usr/bin/env python3
"""Generate MoonBit test vectors for space packets with the reference implementation.

The vectors are produced by ``spacepackets`` (PyPI, Apache-2.0), see
``tools/requirements.txt``, and written as a MoonBit source file so that the
tests need no file access and run on every backend.

Usage:
    python tools/gen_spacepacket_vectors.py packet/spacepacket_vectors_test.mbt

Run ``moon fmt`` afterwards; the formatter re-wraps long lines.
"""

import random
import sys

from spacepackets.ccsds.spacepacket import (
    PacketType,
    SequenceFlags,
    SpacePacket,
    SpacePacketHeader,
)

HEADER_COUNT = 1000
PACKET_COUNT = 200
SEED = 20261219
MAX_VERSION = 7
MAX_APID = 0x7FF
MAX_SEQ_COUNT = 0x3FFF
MAX_DATA_LEN = 0xFFFF


def random_header_fields(rng):
    """Header fields drawn uniformly from their full bit widths."""
    return {
        "ccsds_version": rng.randint(0, MAX_VERSION),
        "packet_type": PacketType(rng.randint(0, 1)),
        "sec_header_flag": rng.randrange(2) == 1,
        "apid": rng.randint(0, MAX_APID),
        "seq_flags": SequenceFlags(rng.randint(0, 3)),
        "seq_count": rng.randint(0, MAX_SEQ_COUNT),
        "data_len": rng.randint(0, MAX_DATA_LEN),
    }


def header_cases(rng):
    """Edge cases first, then random headers."""
    cases = [
        # Every field at its smallest value.
        dict(
            ccsds_version=0,
            packet_type=PacketType.TM,
            sec_header_flag=False,
            apid=0,
            seq_flags=SequenceFlags.CONTINUATION_SEGMENT,
            seq_count=0,
            data_len=0,
        ),
        # Every field at its largest value; the APID is the idle packet's.
        dict(
            ccsds_version=MAX_VERSION,
            packet_type=PacketType.TC,
            sec_header_flag=True,
            apid=MAX_APID,
            seq_flags=SequenceFlags.UNSEGMENTED,
            seq_count=MAX_SEQ_COUNT,
            data_len=MAX_DATA_LEN,
        ),
    ]
    # Each reserved-looking value on its own: versions 1 to 7 and the last
    # APID that is not the idle packet's.
    for version in range(1, MAX_VERSION + 1):
        cases.append(dict(random_header_fields(rng), ccsds_version=version))
    cases.append(dict(random_header_fields(rng), apid=0x7FE))
    while len(cases) < HEADER_COUNT:
        cases.append(random_header_fields(rng))
    return cases[:HEADER_COUNT]


def header_lines(rng):
    lines = []
    for case in header_cases(rng):
        header = SpacePacketHeader(
            packet_type=case["packet_type"],
            apid=case["apid"],
            seq_count=case["seq_count"],
            data_len=case["data_len"],
            sec_header_flag=case["sec_header_flag"],
            seq_flags=case["seq_flags"],
            ccsds_version=case["ccsds_version"],
        )
        lines.append(
            "  ({}, {}, {}, {}, {}, {}, {}, {}),".format(
                moonbit_bytes(header.pack()),
                case["ccsds_version"],
                int(case["packet_type"]),
                int(case["sec_header_flag"]),
                case["apid"],
                int(case["seq_flags"]),
                case["seq_count"],
                case["data_len"],
            )
        )
    return lines


def packet_cases(rng):
    """Whole packets small enough to keep the generated file compact."""
    cases = []
    while len(cases) < PACKET_COUNT:
        fields = random_header_fields(rng)
        if fields["sec_header_flag"]:
            secondary = rng.randbytes(rng.randint(1, 12))
        else:
            secondary = b""
        user = rng.randbytes(rng.randint(0, 20))
        if not secondary and not user:
            user = b"\x00"
        # The builder refuses a secondary header on an idle packet, so the
        # packet vectors stay clear of the idle APID.
        fields["apid"] = rng.randint(0, MAX_APID - 1)
        cases.append((fields, secondary, user))
    return cases


def packet_lines(rng):
    lines = []
    for fields, secondary, user in packet_cases(rng):
        data_len = len(secondary) + len(user) - 1
        header = SpacePacketHeader(
            packet_type=fields["packet_type"],
            apid=fields["apid"],
            seq_count=fields["seq_count"],
            data_len=data_len,
            sec_header_flag=fields["sec_header_flag"],
            seq_flags=fields["seq_flags"],
            ccsds_version=fields["ccsds_version"],
        )
        packet = SpacePacket(
            header, secondary or None, user or None
        ).pack()
        assert len(packet) == data_len + 7
        lines.append(
            "  ({}, {}, {}, {}, {}, {}, {}, {}),".format(
                moonbit_bytes(packet),
                fields["ccsds_version"],
                int(fields["packet_type"]),
                int(fields["sec_header_flag"]),
                fields["apid"],
                int(fields["seq_flags"]),
                fields["seq_count"],
                len(secondary),
            )
        )
    return lines


def moonbit_bytes(data):
    return 'b"{}"'.format("".join("\\x{:02X}".format(byte) for byte in data))


def main():
    if len(sys.argv) != 2:
        sys.exit(__doc__)
    rng = random.Random(SEED)
    text = TEMPLATE.format(
        header_count=HEADER_COUNT,
        header_lines="\n".join(header_lines(rng)),
        packet_count=PACKET_COUNT,
        packet_lines="\n".join(packet_lines(rng)),
        seed=SEED,
    )
    with open(sys.argv[1], "w", encoding="utf-8", newline="\n") as out:
        out.write(text)


TEMPLATE = """\
// Copyright 2026 Mr-Shi123
// SPDX-License-Identifier: Apache-2.0
//
// GENERATED FILE - DO NOT EDIT. Regenerate with
//     python tools/gen_spacepacket_vectors.py packet/spacepacket_vectors_test.mbt
// followed by `moon fmt`.
//
// The octets come from the Python reference implementation spacepackets 0.32.0
// (PyPI, Apache-2.0), seeded with {seed}, so every run produces the same file.

///|
/// (primary header octets, version, packet type, secondary header flag, APID,
/// sequence flags, sequence count, data length). The flag, type and flags are
/// their raw bit values: 0 or 1 for the flag and the type, 0 to 3 for the flags.
let spacepacket_header_vectors : Array[
  (Bytes, Int, Int, Int, Int, Int, Int, Int),
] = [
{header_lines}
]

///|
/// (packet octets, version, packet type, secondary header flag, APID, sequence
/// flags, sequence count, secondary header length in octets). The raw values
/// are as above; the secondary header is the start of the data field.
let spacepacket_packet_vectors : Array[
  (Bytes, Int, Int, Int, Int, Int, Int, Int),
] = [
{packet_lines}
]
"""


if __name__ == "__main__":
    main()

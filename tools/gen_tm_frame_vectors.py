#!/usr/bin/env python3
"""Generate MoonBit test vectors for TM transfer frames.

The vectors are written as a MoonBit source file so that the tests need no
file access and run on every backend. The frames are built here from random
managed parameters and packed by the Python reference implementation
``spacepackets`` (PyPI, Apache-2.0, see ``tools/requirements.txt``); what that
implementation reads back from each frame is recorded with it. The file holds
four tables.

``tm_frame_vectors``
    (frame, frame length, whether the channel has a frame error control
    field, summary) of 1000 frames that CCSDS 132.0-B-3 allows, in every
    combination of the optional fields and from the shortest to the longest
    frame the reference implementation takes. The summary gives every field of
    the primary header and the length and position of the secondary header, the
    data field, the operational control field and the frame error control
    field. Some frames carry a VCA_SDU, and some have their packet order flag
    or segment length identifier set to a value the standard does not define
    for packets and idle data; the reference implementation does not look at
    those bits.

``tm_bad_crc_vectors``
    (frame, frame length) of 200 of those frames with one to three bits
    flipped. The reference implementation refuses each of them with
    ``InvalidCrcCcitt16Error``.

``tm_truncated_vectors``
    (buffer, frame length, octets in the buffer) of every prefix of four
    frames of a channel with a frame error control field. The reference
    implementation refuses each of them.

``tm_divergent_vectors``
    (frame, frame length, frame error control field, what the reference
    implementation makes of it, the error of this package) of frames that the
    reference implementation takes although the standard does not allow them,
    or refuses for another reason: a secondary header of another version or
    with a length field of 0, a transfer frame version number other than 00, a
    secondary header that leaves no data field or runs past the end of the
    frame, and a frame of which the buffer holds only the first octets on a
    channel without a frame error control field. This package refuses each of
    them.

Usage:
    python tools/gen_tm_frame_vectors.py tm/tm_frame_vectors_test.mbt

Run ``moon fmt`` afterwards; the formatter re-wraps long lines.
"""

import json
import random
import sys

FRAME_COUNT = 1000
BAD_CRC_COUNT = 200
SEED = 20261220
# The coding standard caps the frame length at 2048 octets, and the reference
# implementation refuses a frame of exactly that length.
LONGEST_FRAME = 2047
HEADER_LENGTH = 6
OCF_LENGTH = 4
FECF_LENGTH = 2


def flag(value):
    return str(bool(value)).lower()


def pack(length, has_fecf, header, secondary, data, ocf):
    """The octets of a frame as the reference implementation packs it, with the
    frame error control field that its own check accepts."""
    import fastcrc
    from spacepackets.ccsds.tm_frame import TmTransferFrame

    body = None
    if has_fecf:
        # The field is the CRC of the frame without it, which the reference
        # implementation leaves to its caller.
        shorter = TmTransferFrame(length - FECF_LENGTH, header, secondary, data, ocf, None)
        field = fastcrc.crc16.ibm_3740(shorter.pack()).to_bytes(2, "big")
        body = field
    frame = TmTransferFrame(length, header, secondary, data, ocf, body)
    return frame.pack()


def summary(frame):
    """The fields of a frame as the reference implementation reads it."""
    header = frame.primary_header
    status = header.frame_datafield_status
    start = HEADER_LENGTH
    if frame.secondary_header is None:
        secondary = "-"
    else:
        end = start + 1 + frame.secondary_header.secondary_header_len
        secondary = f"{end - start}@{start}"
        start = end
    data_end = start + len(frame.data_field)
    fields = [
        f"len={frame.length}",
        f"tfvn={header.master_channel_id.transfer_frame_version}",
        f"scid={header.master_channel_id.spacecraft_id}",
        f"vcid={header.vc_id}",
        f"ocf={flag(header.ocf_flag)}",
        f"mc={header.master_ch_frame_count}",
        f"vc={header.vc_frame_count}",
        f"sync={flag(status.sync_flag)}",
        f"order={flag(status.packet_order_flag)}",
        f"slen={status.segment_len_id}",
        f"fhp={status.first_header_pointer}",
        f"sh={secondary}",
        f"data={len(frame.data_field)}@{start}",
    ]
    if frame.op_ctrl_field is None:
        fields.append("ocf=-")
    else:
        fields.append(f"ocf={len(frame.op_ctrl_field)}@{data_end}")
        data_end += len(frame.op_ctrl_field)
    if frame.frame_error_control is None:
        fields.append("fecf=-")
    else:
        fields.append(f"fecf={len(frame.frame_error_control)}@{data_end}")
    return " ".join(fields)


def unpack(wire, length, has_fecf):
    """What the reference implementation makes of a frame: its summary, or the
    name of the error."""
    from spacepackets.ccsds.tm_frame import TmTransferFrame
    from spacepackets.exceptions import BytesTooShortError, InvalidCrcCcitt16Error

    try:
        return "ok " + summary(TmTransferFrame.unpack(wire, length, has_fecf))
    except BytesTooShortError as err:
        return f"BytesTooShortError({err.expected_len}, {err.bytes_len})"
    except InvalidCrcCcitt16Error:
        return "InvalidCrcCcitt16Error"
    except IndexError:
        # A buffer of fewer than two octets, which the reference implementation
        # indexes without looking.
        return "IndexError"


def header(secondary, ocf=False, version=0):
    """The primary header of spacecraft 0x123, virtual channel 1."""
    from spacepackets.ccsds.tm_frame import (
        MasterChannelId, TmFramePrimaryHeader, TransferFrameDataFieldStatus,
    )

    return TmFramePrimaryHeader(
        MasterChannelId(version, 0x123),
        1,
        ocf,
        0x10,
        0x20,
        TransferFrameDataFieldStatus(secondary, False, False, 3, 0),
    )


def random_frame(rng, index):
    """A frame the standard allows, of a random shape with random contents:
    (frame, frame length, frame error control field). The first eight have
    every combination of the three optional fields and the last is the
    longest frame there is."""
    from spacepackets.ccsds.tm_frame import (
        MasterChannelId, TmFramePrimaryHeader, TransferFrameDataFieldStatus,
        TransferFrameSecondaryHeader,
    )

    if index < 8:
        secondary, ocf, fecf = bool(index & 1), bool(index & 2), bool(index & 4)
    else:
        secondary, ocf, fecf = rng.random() < 0.5, rng.random() < 0.4, rng.random() < 0.5
    secondary_data = rng.randint(1, 63)
    least = (
        HEADER_LENGTH
        + (1 + secondary_data if secondary else 0)
        + (OCF_LENGTH if ocf else 0)
        + (FECF_LENGTH if fecf else 0)
        + 1
    )
    if index == FRAME_COUNT - 1:
        length = LONGEST_FRAME
    elif rng.random() < 0.06:
        length = rng.randint(max(least, 300), LONGEST_FRAME)
    else:
        length = rng.randint(least, least + rng.choice([0, 4, 20, 120]))
    sync = rng.random() < 0.15
    if sync:
        # Both are undefined in a frame that carries a VCA_SDU.
        order, segment_len_id = rng.randrange(2), rng.randrange(4)
    else:
        order = int(rng.random() < 0.1)
        segment_len_id = rng.choice([3, 3, 3, 3, 3, 0, 1, 2])
    # The two first header pointers that have a meaning come up often.
    pointer = rng.choice(
        [0, 0x7FE, 0x7FF, rng.randrange(0x7FE), rng.randrange(0x800)]
    )
    wire = pack(
        length,
        fecf,
        TmFramePrimaryHeader(
            MasterChannelId(0, rng.randrange(1024)),
            rng.randrange(8),
            ocf,
            rng.randrange(256),
            rng.randrange(256),
            TransferFrameDataFieldStatus(
                secondary, sync, order, segment_len_id, pointer
            ),
        ),
        TransferFrameSecondaryHeader(0, secondary_data, rng.randbytes(secondary_data))
        if secondary
        else None,
        rng.randbytes(length - least + 1),
        rng.randbytes(OCF_LENGTH) if ocf else None,
    )
    return wire, length, fecf


def frame_rows(rng):
    rows = []
    for index in range(FRAME_COUNT):
        wire, length, fecf = random_frame(rng, index)
        got = unpack(wire, length, fecf)
        # The reference implementation takes every one of these frames.
        assert got.startswith("ok "), got
        rows.append([wire.hex(), length, fecf, got[3:]])
    return rows


def bad_crc_rows(rng):
    rows = []
    while len(rows) < BAD_CRC_COUNT:
        wire, length, fecf = random_frame(rng, rng.randrange(FRAME_COUNT))
        if not fecf:
            continue
        broken = bytearray(wire)
        bits = sorted(rng.sample(range(8 * length), rng.randint(1, 3)))
        for bit in bits:
            broken[bit // 8] ^= 1 << (bit % 8)
        assert unpack(bytes(broken), length, True) == "InvalidCrcCcitt16Error"
        rows.append([broken.hex(), length])
    return rows


def truncated_rows(rng):
    """Every prefix of four frames of a channel with a frame error control
    field: one without a secondary header, one with a secondary header and an
    operational control field, one with the longest secondary header there
    is, and one of 200 octets."""
    from spacepackets.ccsds.tm_frame import TransferFrameSecondaryHeader

    bases = [
        pack(11, True, header(False), None, rng.randbytes(3), None),
        pack(
            21,
            True,
            header(True, ocf=True),
            TransferFrameSecondaryHeader(0, 5, rng.randbytes(5)),
            rng.randbytes(3),
            rng.randbytes(4),
        ),
        pack(
            73,
            True,
            header(True),
            TransferFrameSecondaryHeader(0, 63, rng.randbytes(63)),
            b"\x61",
            None,
        ),
        pack(
            200,
            True,
            header(True),
            TransferFrameSecondaryHeader(0, 5, rng.randbytes(5)),
            rng.randbytes(186),
            None,
        ),
    ]
    rows = []
    for base in bases:
        for available in range(len(base)):
            got = unpack(base[:available], len(base), True)
            assert got.startswith(("BytesTooShortError", "IndexError")), got
            rows.append([base[:available].hex(), len(base), available])
    return rows


def divergent_rows(rng):
    from spacepackets.ccsds.tm_frame import TransferFrameSecondaryHeader

    cases = []

    def add(length, fecf, head, secondary, data, ocf, error, reference="ok "):
        wire = pack(length, fecf, head, secondary, data, ocf)
        got = unpack(wire, length, fecf)
        assert got.startswith(reference), got
        cases.append((wire, length, fecf, got, error))

    # Another version of the secondary header (section 4.1.3.2.2.2).
    for version in (1, 2, 3):
        add(
            HEADER_LENGTH + 4 + 1 + FECF_LENGTH,
            True,
            header(True),
            TransferFrameSecondaryHeader(version, 3, b"\x11\x22\x33"),
            b"\x61",
            None,
            f"tm frame: invalid secondary header: the version number is {version}, although only 0 is defined",
        )
    # A length field of 0, which would leave the data field of the secondary
    # header empty (section 4.1.3.3.3).
    for fecf in (False, True):
        add(
            HEADER_LENGTH + 1 + 3 + FECF_LENGTH * fecf,
            fecf,
            header(True),
            TransferFrameSecondaryHeader(0, 0, b""),
            b"\x61\x62\x63",
            None,
            "tm frame: invalid secondary header: the length field is 0, although the data field holds at least one octet",
        )
    # Another transfer frame version number (section 4.1.2.2.2).
    for version in (1, 2, 3):
        add(
            11,
            True,
            header(False, version=version),
            None,
            b"\x01\x02\x03",
            None,
            f"tm frame: transfer frame version {version}, although only 0 is defined",
        )
    # A secondary header that leaves no data field (section 4.1.4.2).
    for ocf in (False, True):
        for fecf in (False, True):
            total = rng.randint(2, 64)
            length = HEADER_LENGTH + total + OCF_LENGTH * ocf + FECF_LENGTH * fecf
            add(
                length,
                fecf,
                header(True, ocf),
                TransferFrameSecondaryHeader(0, total - 1, rng.randbytes(total - 1)),
                b"",
                rng.randbytes(4) if ocf else None,
                f"tm frame: the secondary header of {total} octets leaves no room for a data field in a frame of {length} octets",
            )
    # A secondary header that runs past the end of the frame. With an
    # operational control field the reference implementation refuses the frame
    # for want of the octets after the secondary header; without one it reads
    # an empty data field.
    for ocf in (False, True):
        for fecf in (False, True):
            total = rng.randint(8, 64)
            spare = rng.randint(0, 4)
            length = HEADER_LENGTH + 1 + OCF_LENGTH * ocf + FECF_LENGTH * fecf + spare
            add(
                length,
                fecf,
                header(True, ocf),
                TransferFrameSecondaryHeader(0, total - 1, b""),
                rng.randbytes(spare),
                rng.randbytes(4) if ocf else None,
                f"tm frame: {length - HEADER_LENGTH} octets available, {total} needed",
                reference="BytesTooShortError" if ocf else "ok ",
            )
    # The first octets of a frame, on a channel without a frame error control
    # field: nothing tells the reference implementation that the frame is
    # longer than the buffer.
    length = 30
    whole = pack(
        length, False, header(False), None, rng.randbytes(length - HEADER_LENGTH), None
    )
    for available in (6, 7, 12, 29):
        got = unpack(whole[:available], length, False)
        assert got.startswith("ok "), got
        cases.append(
            (
                whole[:available],
                length,
                False,
                got,
                f"tm frame: {available} octets available, {length} needed",
            )
        )
    return [
        [wire.hex(), length, fecf, got, error]
        for wire, length, fecf, got, error in cases
    ]


TEMPLATE = """\
// Copyright 2026 Mr-Shi123
// SPDX-License-Identifier: Apache-2.0
//
// GENERATED FILE - DO NOT EDIT. Regenerate with
//     python tools/gen_tm_frame_vectors.py tm/tm_frame_vectors_test.mbt
// followed by `moon fmt`.
//
// Seeded with {seed}, so every run produces the same file. The frames are
// packed by the Python reference implementation spacepackets 0.32.0 (PyPI,
// Apache-2.0), and what it reads back from each is recorded with it. See the
// script for what each column holds.

///|
/// (frame, frame length, frame error control field, summary) of {count}
/// frames the standard allows, with every combination of the secondary
/// header, the operational control field and the frame error control field.
/// The summary names every field of the primary header and gives the length
/// and the position of the secondary header, the data field, the operational
/// control field and the frame error control field, or `-` for one that is
/// not there. Some frames carry a VCA_SDU, and some have their packet order
/// flag or segment length identifier set to a value the standard does not
/// define for packets and idle data.
let tm_frame_vectors : Array[(Bytes, Int32, Bool, String)] = [
{frames}
]

///|
/// (frame, frame length) of {bad_crc_count} frames with one to three of
/// their bits flipped. Every frame has a frame error control field, which no
/// longer holds the CRC of the frame.
let tm_bad_crc_vectors : Array[(Bytes, Int32)] = [
{bad_crc}
]

///|
/// (buffer, frame length, octets in the buffer) of every prefix of four
/// frames of a channel with a frame error control field: without a secondary
/// header, with a secondary header and an operational control field, with the
/// longest secondary header there is, and 200 octets long.
let tm_truncated_vectors : Array[(Bytes, Int32, Int32)] = [
{truncated}
]

///|
/// (frame, frame length, frame error control field, what the reference
/// implementation makes of the frame, the error of this package) of frames
/// on which the two do not agree: a secondary header of another version or
/// with a length field of 0, another transfer frame version number, a
/// secondary header that leaves no data field or runs past the end of the
/// frame, and the first octets of a frame on a channel without a frame error
/// control field. The reference implementation takes these frames, or refuses
/// them for another reason; this package refuses them as the standard asks.
let tm_divergent_vectors : Array[(Bytes, Int32, Bool, String, String)] = [
{divergent}
]
"""


def vectors():
    rng = random.Random(SEED)
    return {
        "frames": frame_rows(rng),
        "bad_crc": bad_crc_rows(rng),
        "truncated": truncated_rows(rng),
        "divergent": divergent_rows(rng),
    }


def lines(rows):
    for wire, *fields in rows:
        literal = 'b"' + "".join(f"\\x{b:02X}" for b in bytes.fromhex(wire)) + '"'
        columns = [literal, *(json.dumps(value) for value in fields)]
        yield "  (\n    " + ",\n    ".join(columns) + ",\n  ),"


def render(data):
    return TEMPLATE.format(
        seed=SEED,
        count=len(data["frames"]),
        bad_crc_count=len(data["bad_crc"]),
        **{name: "\n".join(lines(rows)) for name, rows in data.items()},
    )


def main():
    if len(sys.argv) != 2:
        sys.exit(__doc__)
    data = vectors()
    text = render(data)
    with open(sys.argv[1], "w", encoding="utf-8", newline="\n") as out:
        out.write(text)
    print(
        len(data["frames"]),
        "frames,",
        len(data["bad_crc"]),
        "with a flipped bit,",
        len(data["truncated"]),
        "truncated,",
        len(data["divergent"]),
        "on which the implementations diverge",
    )


if __name__ == "__main__":
    main()

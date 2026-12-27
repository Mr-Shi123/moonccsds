#!/usr/bin/env python3
"""A second implementation of framing and extracting packets in TM transfer frames.

This is written from CCSDS 132.0-B-3 (sections 4.1.2.7.6, 4.2.2, 4.3.2 and
annex D) with the Python standard library only, and in another way than the
MoonBit code of this package: the packets of a stream are one flat array of
octets with the positions where packets begin marked, and a frame is a window
over that array; the extractor keeps what it has of a packet in one buffer.
The two are meant to agree, not to be alike.

``gen`` writes MoonBit test vectors: streams of random packets framed here,
some with frames that go missing on the way, with the packets this extractor
gets from the frames that arrive. ``check`` reads frames that the MoonBit
framer built and extracts the packets from them. ``selftest`` frames and
extracts random streams here and looks at what comes out.

Usage:
    python tools/tmref.py gen tm/tm_extract_vectors_test.mbt
    python tools/tmref.py selftest
    python tools/tmref.py check < dump.txt

The dump ``check`` reads holds one or more streams, all in hexadecimal: a
``packets`` line and the packets that were framed, one per line; a ``frames``
line and the frames, one per line; and, when frames went missing, a ``lost``
line with their numbers.
"""

import io
import random
import sys

HEADER_LENGTH = 6
FECF_LENGTH = 2
NO_START = 0x7FF
OID = 0x7FE
IDLE_APID = 0x7FF
SCID = 0x123
SEED = 20261226


def crc16_ccsds(data):
    """CRC-16/CCSDS bit by bit: the frame error control field (section 4.1.6)."""
    crc = 0xFFFF
    for byte in data:
        crc ^= byte << 8
        for _ in range(8):
            if crc & 0x8000:
                crc = ((crc << 1) ^ 0x1021) & 0xFFFF
            else:
                crc = (crc << 1) & 0xFFFF
    return crc


class IdleData:
    """The pseudo-random sequence that fills an OID frame (annex D, figure D-1)."""

    def __init__(self):
        self.cells = 0xFFFFFFFF

    def take(self, count):
        out = bytearray()
        for _ in range(count):
            value = 0
            for _ in range(8):
                out_bit = (self.cells >> 31) & 1
                feedback = (
                    out_bit
                    ^ ((self.cells >> 21) & 1)
                    ^ ((self.cells >> 1) & 1)
                    ^ (self.cells & 1)
                )
                self.cells = ((self.cells << 1) | feedback) & 0xFFFFFFFF
                value = (value << 1) | out_bit
            out.append(value)
        return bytes(out)


def idle_packet(length, fill):
    """An idle packet: the APID of all ones, then idle data (133.0-B-2)."""
    header = bytes([0x07, 0xFF, 0xC0, 0x00, (length - 7) >> 8, (length - 7) & 0xFF])
    return header + bytes([fill]) * (length - 6)


def pack_frame(fhp, data, frame_length, secondary, ocf, has_fecf, vcid, count):
    """One transfer frame of spacecraft 0x123 whose data field is ``data`` and
    whose two frame counts are ``count``, which wrap at 256."""
    word0 = (SCID << 4) | (vcid << 1) | int(bool(ocf))
    word1 = ((count & 0xFF) << 8) | (count & 0xFF)
    word2 = (int(bool(secondary)) << 15) | (3 << 11) | fhp
    body = word0.to_bytes(2, "big") + word1.to_bytes(2, "big") + word2.to_bytes(2, "big")
    if secondary:
        body += bytes([len(secondary)]) + secondary
    body += data + ocf
    if has_fecf:
        body += crc16_ccsds(body).to_bytes(2, "big")
    assert len(body) == frame_length, (len(body), frame_length)
    return body


def data_field_length(frame_length, secondary, ocf, has_fecf):
    """Octets of the data field of a frame (section 4.1.4.2)."""
    return (
        frame_length
        - HEADER_LENGTH
        - (1 + len(secondary) if secondary else 0)
        - len(ocf)
        - (FECF_LENGTH if has_fecf else 0)
    )


def frame_stream(packets, frame_length, secondary=b"", ocf=b"", has_fecf=True, vcid=0, fill=0, rng=None):
    """Frame the packets as a sender may (section 4.2.2), in whatever way
    comes up: a frame is cut whenever its data field is full; now and then an
    OID frame comes, or the frame in progress is released before it is full
    and filled out with idle packets, which the standard allows whenever not
    enough packets are at hand. Gives the frames."""
    size = data_field_length(frame_length, secondary, ocf, has_fecf)
    octets = bytearray()
    starts = []
    frames = []
    idle = IdleData()
    count = [0]

    def cut(fhp, data):
        frames.append(pack_frame(fhp, data, frame_length, secondary, ocf, has_fecf, vcid, count[0]))
        count[0] += 1

    def release():
        """Build the frames that are full: windows of octets, each with a
        pointer to the first packet that begins in it."""
        nonlocal octets, starts
        while len(octets) >= size:
            inside = [s for s in starts if s < size]
            cut(inside[0] if inside else NO_START, bytes(octets[:size]))
            octets = octets[size:]
            starts = [s - size for s in starts if s >= size]

    def pad(n):
        """Idle packets of ``n`` octets in all: one, or a few shorter ones, none
        of them shorter than a header."""
        out = b""
        while n > 0:
            taken = n if n < 14 or rng.random() < 0.6 else rng.randint(7, n - 7)
            out += idle_packet(taken, fill)
            n -= taken
        return out

    def cut_at(end):
        """Cut the frame that ends at ``end``, where a packet begins or where
        the octets at hand end, filling what is left with idle packets."""
        nonlocal octets, starts
        first = [s for s in starts if s < end]
        # The pointer is to the first packet that begins in the frame: the
        # idle packets too when no other does (section 4.2.2.4).
        cut(first[0] if first else end, bytes(octets[:end]) + pad(size - end))
        octets = octets[end:]
        starts = [s - end for s in starts if s >= end]

    def fitting_end():
        """Where the frame in progress may end so that idle packets, or
        nothing at all, come after the octets of the packets: where a packet
        begins among them, or where they end. None when nowhere does."""
        ends = [s for s in starts if s > 0] + [len(octets)]
        fits = [e for e in ends if size - e == 0 or size - e >= 7]
        return rng.choice(fits) if fits else None

    def release_early():
        """Release the frame in progress before it is full, at a packet
        boundary that leaves room for idle packets or nothing; the packets
        after it wait for the frames to come (section 4.2.2.5)."""
        release()
        if not octets:
            return
        end = fitting_end()
        if end is not None:
            cut_at(end)

    def close():
        """End the stream: the frames that are full, then the octets left in a
        frame that ends at a packet boundary followed by idle packets where
        that goes. Otherwise an idle packet is cut short at the end of the
        stream, as it must be when fewer than seven octets are left after
        every boundary there is."""
        nonlocal octets, starts
        release()
        if not octets:
            return
        end = fitting_end()
        if end is None:
            cut(starts[0] if starts else len(octets), bytes(octets) + idle_packet(7, fill)[: size - len(octets)])
            octets = bytearray()
            starts = []
            return
        cut_at(end)
        close()

    for packet in packets:
        starts.append(len(octets))
        octets += packet
        release()
        if rng.random() < 0.07:
            cut(OID, idle.take(size))
        if octets and rng.random() < 0.06:
            release_early()
    close()
    return frames


def extract(frames, frame_length, secondary=b"", ocf=b"", has_fecf=True, lost=()):
    """The complete packets that are not idle packets, in order, from the
    frames that arrived (section 4.3.2). A frame whose number is in ``lost``
    went missing: the packet that was being received is given up."""
    size = data_field_length(frame_length, secondary, ocf, has_fecf)
    first_octet = HEADER_LENGTH + (1 + len(secondary) if secondary else 0)
    out = []
    held = bytearray()
    total = None

    def abandon():
        nonlocal held, total
        held = bytearray()
        total = None

    for number, frame in enumerate(frames):
        if number in lost:
            abandon()
            continue
        fhp = int.from_bytes(frame[4:6], "big") & 0x7FF
        data = frame[first_octet:first_octet + size]
        if fhp == OID:
            continue
        if not held:
            # The octets before the pointer are the end of a packet that is
            # not being received.
            if fhp == NO_START or fhp >= len(data):
                continue
            position = fhp
        else:
            # The octets the first header pointer leaves complete the packet.
            upto = len(data) if fhp == NO_START else fhp
            if fhp != NO_START and upto > len(data):
                abandon()
                continue
            if upto == 0:
                abandon()
                position = 0
            else:
                keep = len(held)
                held += data[:upto]
                if total is None and len(held) >= 6:
                    total = 7 + int.from_bytes(held[4:6], "big")
                if total is None:
                    agreed = fhp == NO_START
                else:
                    agreed = len(held) == total or (len(held) < total and fhp == NO_START)
                if not agreed:
                    # The pointer is believed (section 4.3.2.4).
                    del held[keep:]
                    abandon()
                elif len(held) == total:
                    if int.from_bytes(held[0:2], "big") & 0x7FF != IDLE_APID:
                        out.append(bytes(held))
                    abandon()
                else:
                    continue
                position = None if fhp == NO_START else fhp
        # Packets are taken from where the first one starts, as long as the
        # length in each header says it fits.
        while position is not None and position < len(data):
            if len(data) - position < 6:
                held = bytearray(data[position:])
                total = None
                break
            length = 7 + int.from_bytes(data[position + 4:position + 6], "big")
            if position + length > len(data):
                held = bytearray(data[position:])
                total = length
                break
            if int.from_bytes(data[position:position + 2], "big") & 0x7FF != IDLE_APID:
                out.append(bytes(data[position:position + length]))
            position += length
    return out


def literal(wire):
    """A MoonBit bytes literal."""
    return 'b"' + "".join(f"\\x{b:02X}" for b in bytes.fromhex(wire)) + '"'


def random_packet(rng, longest):
    """A telemetry packet of version 0 with random fields and data, of 7 to
    ``longest`` octets; idle now and then."""
    length = rng.randint(7, longest)
    apid = IDLE_APID if rng.random() < 0.12 else rng.randrange(IDLE_APID)
    # Sequence flags, a sequence count, then the length count of the data field.
    header = bytes([apid >> 8, apid & 0xFF, rng.randrange(4) << 6, rng.randrange(256), (length - 7) >> 8, (length - 7) & 0xFF])
    return header + bytes(rng.randrange(256) for _ in range(length - 6))


def is_idle(packet):
    return int.from_bytes(packet[0:2], "big") & 0x7FF == IDLE_APID


LONG_FRAMES = [16, 20, 21, 24, 32, 40, 64, 96, 128, 200, 256]
SHORT_FRAMES = [16, 20, 21, 24, 32, 40, 48, 64]


def random_parameters(rng, frame_lengths):
    """A frame length, a secondary header data field, an operational control
    field and whether there is a frame error control field, leaving a data
    field of at least one octet."""
    frame_length = rng.choice(frame_lengths)
    secondary = bytes(rng.randrange(256) for _ in range(rng.randint(1, 8))) if rng.random() < 0.3 else b""
    ocf = bytes(rng.randrange(256) for _ in range(4)) if rng.random() < 0.25 else b""
    has_fecf = rng.random() < 0.8
    if data_field_length(frame_length, secondary, ocf, has_fecf) < 1:
        return random_parameters(rng, frame_lengths)
    return frame_length, secondary, ocf, has_fecf


def random_packets(rng, most_packets, frame_lengths):
    """The parameters of a channel and 1 to ``most_packets`` packets for it,
    some of them spanning several frames."""
    frame_length, secondary, ocf, has_fecf = random_parameters(rng, frame_lengths)
    size = data_field_length(frame_length, secondary, ocf, has_fecf)
    packets = [
        random_packet(rng, rng.choice([7, 12, 30, 80, size * 2 + 7]))
        for _ in range(rng.randint(1, most_packets))
    ]
    return frame_length, secondary, ocf, has_fecf, packets


def random_stream(rng, most_packets):
    """A random stream: its parameters, its packets, and its frames."""
    frame_length, secondary, ocf, has_fecf, packets = random_packets(rng, most_packets, LONG_FRAMES)
    frames = frame_stream(packets, frame_length, secondary, ocf, has_fecf, fill=rng.randrange(256), rng=rng)
    return frame_length, secondary, ocf, has_fecf, packets, frames


def lost_frames(rng, frames):
    """The numbers of one to three frames that go missing, never all of them."""
    if len(frames) < 2:
        return []
    return sorted(rng.sample(range(len(frames)), rng.randint(1, min(3, len(frames) - 1))))


def follows(part, whole):
    """Whether ``part`` is a part of ``whole`` that keeps its order."""
    rest = iter(whole)
    return all(any(candidate == packet for candidate in rest) for packet in part)


CLEAN_VECTORS = 120
LOST_VECTORS = 80


def vectors():
    """The original frames, missing frame indices and recovered packets."""
    rng = random.Random(SEED)
    streams = []
    for index in range(CLEAN_VECTORS + LOST_VECTORS):
        vcid = index % 8
        frame_length, secondary, ocf, has_fecf, packets = random_packets(rng, 8, SHORT_FRAMES)
        frames = frame_stream(packets, frame_length, secondary, ocf, has_fecf, vcid=vcid, fill=rng.randrange(256), rng=rng)
        wanted = [packet for packet in packets if not is_idle(packet)]
        assert extract(frames, frame_length, secondary, ocf, has_fecf) == wanted, f"vector {index}: the reference loses its way"
        lost = lost_frames(rng, frames) if index >= CLEAN_VECTORS else []
        kept = extract(frames, frame_length, secondary, ocf, has_fecf, lost=lost)
        assert follows(kept, wanted), f"vector {index}: a packet came out that was not sent"
        streams.append([
            vcid, frame_length, has_fecf, secondary.hex(), ocf.hex(),
            [frame.hex() for frame in frames], lost, [packet.hex() for packet in kept],
        ])
    return {"streams": streams}


def render(data):
    # The loss model always leaves at least one frame in a stream.
    with_loss = sum(bool(row[6]) for row in data["streams"])
    complete = len(data["streams"]) - with_loss
    with io.StringIO() as out:
        out.write(
            "// Copyright 2026 Mr-Shi123\n"
            "// SPDX-License-Identifier: Apache-2.0\n"
            "//\n"
            "// GENERATED FILE - DO NOT EDIT. Regenerate with\n"
            "//     python tools/tmref.py gen tm/tm_extract_vectors_test.mbt\n"
            "// followed by `moon fmt`.\n"
            "//\n"
            f"// Seeded with {SEED}, so every run produces the same file. The streams\n"
            "// are framed by the second implementation in tools/tmref.py, written\n"
            "// from the standard with the Python standard library only; what its\n"
            "// extractor gets from the frames that arrive is recorded with them.\n"
            "// See the script for what each field holds.\n"
            "\n"
            "///|\n"
            "/// One stream of packets as the second implementation framed it.\n"
            "struct TmExtractVector {\n"
            "  vcid : Int32\n"
            "  frame_length : Int32\n"
            "  has_fecf : Bool\n"
            "  /// The data field of the secondary header; empty when there is none.\n"
            "  secondary_header : Bytes\n"
            "  /// The operational control field; empty when there is none.\n"
            "  ocf : Bytes\n"
            "  /// The frames of the stream, idle frames included, those that went\n"
            "  /// missing too.\n"
            "  frames : Array[Bytes]\n"
            "  /// Numbers of the frames that went missing before the receiver.\n"
            "  lost : Array[Int32]\n"
            "  /// The packets the second implementation extracts from the frames\n"
            "  /// that arrive, idle packets left out.\n"
            "  packets : Array[Bytes]\n"
            "}\n"
            "\n"
            "///|\n"
            f"/// {complete} streams that arrive whole and {with_loss} that\n"
            "/// lose frames on the way, framed in every way the standard allows,\n"
            "/// on a frame length of at most 64 octets.\n"
            "let tm_extract_vectors : Array[TmExtractVector] = [\n"
        )
        for vcid, frame_length, has_fecf, secondary, ocf, frames, lost, kept in data["streams"]:
            out.write(
                "  {\n"
                f"    vcid: {vcid:d},\n"
                f"    frame_length: {frame_length:d},\n"
                f"    has_fecf: {str(bool(has_fecf)).lower()},\n"
                f"    secondary_header: {literal(secondary)},\n"
                f"    ocf: {literal(ocf)},\n"
                "    frames: [\n" + "".join(f"      {literal(frame)},\n" for frame in frames) + "    ],\n"
                "    lost: [" + ", ".join(f"{n:d}" for n in lost) + "],\n"
                "    packets: [\n" + "".join(f"      {literal(packet)},\n" for packet in kept) + "    ],\n"
                "  },\n"
            )
        out.write("]\n")
        return out.getvalue()


def generate(path):
    """Write the MoonBit file of vectors."""
    data = vectors()
    with open(path, "w", encoding="utf-8", newline="\n") as out:
        out.write(render(data))
    print(f"wrote {len(data['streams'])} vectors to {path}")


def selftest():
    """Frame and extract random streams here and look at what comes out."""
    rng = random.Random(SEED + 1)
    lost_all = 0
    frames_all = 0
    oid = 0
    no_start = 0
    short = 0
    for _ in range(2000):
        frame_length, secondary, ocf, has_fecf, packets, frames = random_stream(rng, 30)
        wanted = [packet for packet in packets if not is_idle(packet)]
        assert extract(frames, frame_length, secondary, ocf, has_fecf) == wanted, "a stream that arrives whole does not give its packets back"
        lost = lost_frames(rng, frames)
        kept = extract(frames, frame_length, secondary, ocf, has_fecf, lost=lost)
        assert follows(kept, wanted), "a packet came out that was not sent, or not in order"
        lost_all += len(wanted) - len(kept)
        frames_all += len(frames)
        oid += sum(int.from_bytes(frame[4:6], "big") & 0x7FF == OID for frame in frames)
        no_start += sum(int.from_bytes(frame[4:6], "big") & 0x7FF == NO_START for frame in frames)
        short += data_field_length(frame_length, secondary, ocf, has_fecf) < 7
    # OID frames, frames without a packet that starts in them and data fields
    # shorter than a packet header are all among the streams.
    assert oid > 300 and no_start > 5000 and short > 100, (oid, no_start, short)
    print(
        f"OK: 2000 streams, {frames_all} frames, framed and extracted; {oid} OID frames, "
        f"{short} streams with a data field shorter than a packet header; with frames lost, "
        f"{lost_all} packets were lost and nothing else came out"
    )


def check(lines):
    """Streams of frames that the MoonBit framer built: the packets must come
    out again. Each stream is a ``packets`` line and the packets that were
    framed, one per line, then a ``frames`` line and the frames, one per
    line, and a ``lost`` line with the numbers of the frames that went
    missing when some did."""
    streams = []
    section = None
    for number, line in enumerate(lines, start=1):
        fields = line.split()
        if not fields:
            continue
        if fields[0] == "lost":
            if section is None:
                sys.exit(f"line {number}: a `packets` line comes first")
            streams[-1][2].extend(int(value) for value in fields[1:])
            continue
        if len(fields) != 1:
            sys.exit(f"line {number}: expected one field of hexadecimal octets")
        if fields[0] == "packets":
            section = []
            streams.append([section, [], []])
            continue
        if fields[0] == "frames":
            if section is None:
                sys.exit(f"line {number}: a `packets` line comes first")
            section = streams[-1][1]
            continue
        if section is None:
            sys.exit(f"line {number}: a `packets` or `frames` line comes first")
        try:
            octets = bytes.fromhex(fields[0])
        except ValueError:
            sys.exit(f"line {number}: not hexadecimal octets")
        section.append(octets)
    if not streams:
        sys.exit("no streams")
    framed = 0
    lost_all = 0
    for number, (packets, frames, lost) in enumerate(streams):
        if not frames or len({len(frame) for frame in frames}) != 1:
            sys.exit(f"stream {number}: no frames, or frames of different lengths")
        frame_length = len(frames[0])
        # The parameters of the channel are read from the frames.
        has_secondary = bool(frames[0][4] & 0x80)
        secondary = frames[0][7:7 + (frames[0][6] & 0x3F)] if has_secondary else b""
        has_ocf = bool(frames[0][1] & 1)
        # With a frame error control field, every frame ends with the CRC of
        # the octets before it.
        has_fecf = all(crc16_ccsds(frame[:-2]).to_bytes(2, "big") == frame[-2:] for frame in frames)
        ocf = b"\x00" * 4 if has_ocf else b""
        wanted = [packet for packet in packets if not is_idle(packet)]
        got = extract(frames, frame_length, secondary, ocf, has_fecf, lost=lost)
        if got != wanted:
            sys.exit(
                f"stream {number} of frame length {frame_length}: the second implementation gets {len(got)} packets "
                f"where {len(wanted)} were framed"
            )
        framed += len(wanted)
        lost_all += len(lost)
    print(f"OK: {len(streams)} streams of the MoonBit framer, {framed} packets, come out as they went in" + (f"; {lost_all} frames were lost" if lost_all else ""))


def main():
    command = sys.argv[1] if len(sys.argv) > 1 else ""
    if command == "gen" and len(sys.argv) == 3:
        generate(sys.argv[2])
    elif command == "selftest":
        selftest()
    elif command == "check":
        check(sys.stdin.read().splitlines())
    else:
        sys.exit(__doc__)


if __name__ == "__main__":
    main()

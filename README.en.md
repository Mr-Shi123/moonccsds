# moonccsds

[简体中文](https://github.com/Mr-Shi123/moonccsds/blob/main/README.md) · **English**

CCSDS space packets, TM transfer frames and on-board time codes in pure MoonBit: synchronize a raw byte stream, decode the telemetry frames and extract the space packets they carry. The core is pure computation with no file or network I/O and no third-party dependencies, and builds and tests on the native, wasm, wasm-gc and js backends.

> **Status: under development.** CRC-16/CCSDS, space packets, and sequence count tracking, segment reassembly and routing of packets are complete and cross-checked against a reference implementation; the parts marked "planned" below are not usable yet. Everything implemented is on the `main` branch of the repository; version 0.1.0 on mooncakes holds CRC-16 and space packets only, the rest follows with the next release.

## Feature status

| Part | Specification | Status |
| --- | --- | --- |
| CRC-16/CCSDS (frame error control field, FECF) | CCSDS 132.0-B-3 §4.1.6 | Implemented |
| Space packets: primary header, packet parsing and building | CCSDS 133.0-B-2 §4.1 | Implemented |
| Packet sequence count tracking, segment reassembly, routing by APID | CCSDS 133.0-B-2 §4.3 | Implemented |
| CUC and CDS time codes | CCSDS 301.0-B-4 | Planned |
| TM transfer frames: parsing, acceptance, packet extraction | CCSDS 132.0-B-3 | Planned |
| Byte-stream frame synchronization (ASM `1ACFFC1D`) | CCSDS 132.0-B-3, 131.0-B | Planned |
| Command-line tool | — | Planned |

## Installation

The module is published on [mooncakes](https://mooncakes.io/):

```sh
moon add Mr-Shi123/moonccsds
```

Then import the package you need in the `moon.pkg` of your own package:

```json
import {
  "Mr-Shi123/moonccsds/packet",
}
```

The root package `Mr-Shi123/moonccsds` also holds two small helpers: `read_u16_be` reads a big-endian 16-bit word, and `bits16` extracts a bit field from a 16-bit word using CCSDS bit numbering (bit 0 is the most significant bit).

## Usage

### Space packets

```moonbit
// Build. The data length is derived from the secondary header and the user data.
let header = @packet.PacketPrimaryHeader::new(
  apid=0x42,
  sequence_count=7,
  secondary_header_flag=true,
)
let wire = @packet.build_packet(
  header~,
  secondary_header=b"\x1E\x00\x00\x30\x39\x80\x00",
  user_data=b"\x10\x20\x30",
)

// Parse. Returns a zero-copy view and the number of octets the packet occupies.
let (packet, consumed) = @packet.parse_packet(wire[:])
assert_eq(consumed, 16)
assert_eq(packet.header.apid, 0x42)

// The layout of the secondary header is mission specific, so its length is
// the caller's to supply; here it is a seven-octet CUC time code.
let user_data = packet.user_data(secondary_header_len=7).unwrap()
assert_eq(user_data.to_owned(), b"\x10\x20\x30")
```

By default `parse_packet` accepts packet version 0 only and packets of at most 65542 octets; both can be changed through `PacketOptions`. A packet that cannot be parsed raises `PacketError`, which is handled with `catch`:

```moonbit
try @packet.parse_packet(buffer[:]) catch {
  err => println("bad packet: \{err}")
} noraise {
  (packet, _) => println("received \{packet}")
}
```

Idle packets (APID all ones) are recognised by `is_idle()`; `0x7FE` is an ordinary APID and gets no special treatment.

For debugging, `packet.dump()` returns a multi-line text: the octets in hexadecimal, then one line per header field.

### Sequence counts, segment reassembly and routing by APID

The packet sequence count of an APID runs modulo 16384. A sender takes its counts from a `SequenceCounter`; a receiver keeps one `SequenceTracker` per APID and asks it about each packet:

```moonbit
let counter = @packet.SequenceCounter::new()
let outbound = @packet.PacketPrimaryHeader::new(
  apid=0x42,
  sequence_count=counter.next(),
)
assert_eq(outbound.sequence_count, 0)

let tracker = @packet.SequenceTracker::new()
for count in [5, 7, 6, 8] {
  println("\{count}: \{tracker.observe(count)}")
}
```

```text
5: in order
7: gap: expected 6, got 7, 1 lost
6: out of order
8: in order
```

There are six events. `InOrder` and `Wrapped` (across the step from 16383 to 0) mean the stream is fine. `Gap` means the count jumped ahead by at most `max_gap` (2048 by default) and says how many packets were lost. `Duplicate` is a count that was received before; `OutOfOrder` is a packet that arrived late, after it had been reported lost. Everything else is `Resync`, for example because the sender reset its counter: the tracker then follows the new count. Already received counts that come again, two or more in a row and rising, are taken as a reset too, so repeated packets re-sent in order are reported as `Resync`. Late and repeated packets leave the reference untouched.

User data that a sender split over several packets is put together again by a `SegmentReassembler`, one per APID. An unsegmented packet is passed through at once; a first segment starts a reassembly, every later segment must carry the count after the previous packet, and the last segment completes the data:

```moonbit
let reassembler = @packet.SegmentReassembler::new()
ignore(
  reassembler.observe(
    flags=@packet.SequenceFlags::First,
    sequence_count=10,
    data=b"ab"[:],
  ),
)
for event in reassembler.observe(
  flags=@packet.SequenceFlags::Last,
  sequence_count=11,
  data=b"cd"[:],
) {
  println(event)
}
```

```text
completed: user data of length 4
```

When a segment is missing, when there is no first segment, when a new first segment interrupts, or when the data outgrows the buffer limit (1 MiB by default), the partial data is dropped and the reason reported; a unit with a segment missing is never put together.

`PacketRouter` hands each packet to the handler of its APID. The length of the secondary header is given when the APID is registered, so the handler receives the user data; packets of an unregistered APID go to the default handler, and are dropped when there is none:

```moonbit
let routed = @packet.build_packet(
  header=@packet.PacketPrimaryHeader::new(
    apid=0x42,
    secondary_header_flag=true,
  ),
  secondary_header=b"\x1E\x00\x00\x30\x39\x80\x00",
  user_data=b"\x10\x20\x30",
)
let (incoming, _) = @packet.parse_packet(routed[:])
let router = @packet.PacketRouter::new()
router.on_apid(
  apid=0x42,
  secondary_header_len=7,
  handler=(parsed, user_data) =>
    println("apid \{parsed.header.apid}: \{user_data.length()} octets"),
)
assert_true(router.route(packet=incoming))
```

```text
apid 66: 3 octets
```

### CRC-16/CCSDS

```json
import {
  "Mr-Shi123/moonccsds/crc",
}
```

```moonbit
// One-shot computation. 0x29B1 is the check value of the ASCII string "123456789".
let checksum = @crc.crc16_ccsds(b"123456789"[:])
assert_eq(checksum, 0x29B1)

// Incremental computation: the input may be fed in any number of pieces.
let hasher = @crc.Crc16Ccsds::new()
hasher.update(b"1234"[:])
hasher.update(b"56789"[:])
assert_eq(hasher.finalize(), 0x29B1)

// Append the frame error control field (FECF) to a frame, then verify it.
let frame = @crc.append_fecf(b"\x12\x32\x10\x20\x18\x00\xA5")
assert_true(@crc.check_fecf(frame[:]))
```

## Runnable example

```sh
moon run examples/packet_roundtrip
```

```text
built  16 octets
       0842c00700091e000030398000102030
parsed 16 octets
       space packet of 16 octets: pvn=0 type=telemetry secondary_header=true apid=66 flags=unsegmented sequence_count=7 data_length=9 total=16 idle=false
data field      1e000030398000102030
user data field 102030
```

## Tests

```sh
moon test --target all
```

67 tests pass on all four backends. The code is cross-checked against the Python reference implementation [spacepackets](https://pypi.org/project/spacepackets/) 0.32.0: decoding and encoding of 1,000 space packet headers, parsing and rebuilding of 200 complete packets, and the output of the sequence counter over 100 runs (3,911 counts) all agree. There is also a property test: a random payload is cut into 1 to 12 segments, each sent as a real packet and parsed again, and put back together; 1,000 rounds all return the original payload. The vectors come from the scripts in `tools/` with a fixed random seed, so they regenerate identically.

## Development

Requires MoonBit toolchain `moonc v1.0.0-rc1+3c0520448`; CI pins the same version.

```sh
moon check --target all --deny-warn
moon test --target all --deny-warn
```

## License and specifications

Apache-2.0. This is an independent implementation based on CCSDS Blue Books 133.0-B-2 (Space Packet Protocol), 132.0-B-3 (TM Space Data Link Protocol) and 301.0-B-4 (Time Code Formats); the repository contains no text of the standards. The Blue Books can be downloaded free of charge from [the CCSDS web site](https://public.ccsds.org/publications/).

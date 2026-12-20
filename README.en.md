# moonccsds

[简体中文](https://github.com/Mr-Shi123/moonccsds/blob/main/README.md) · **English**

CCSDS space packets, TM transfer frames and on-board time codes in pure MoonBit: synchronize a raw byte stream, decode the telemetry frames and extract the space packets they carry. The core is pure computation with no file or network I/O and no third-party dependencies, and builds and tests on the native, wasm, wasm-gc and js backends.

> **Status: under development.** CRC-16/CCSDS, space packets, sequence count tracking, segment reassembly and routing of packets, and the CUC, CDS and CCS time codes are complete and cross-checked against a reference implementation or an independent calculation; the parts marked "planned" below are not usable yet. Everything implemented is on the `main` branch of the repository; version 0.1.0 on mooncakes holds CRC-16 and space packets only, the rest follows with the next release.

## Feature status

| Part | Specification | Status |
| --- | --- | --- |
| CRC-16/CCSDS (frame error control field, FECF) | CCSDS 132.0-B-3 §4.1.6 | Implemented |
| Space packets: primary header, packet parsing and building | CCSDS 133.0-B-2 §4.1 | Implemented |
| Packet sequence count tracking, segment reassembly, routing by APID | CCSDS 133.0-B-2 §4.3 | Implemented |
| CUC, CDS and CCS time codes: parsing, building, conversion | CCSDS 301.0-B-4 §3.1–§3.4, Annex A | Implemented |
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

### Time codes

Import the package `Mr-Shi123/moonccsds/timecode` (it arrives on mooncakes with the next release):

```json
import {
  "Mr-Shi123/moonccsds/timecode",
}
```

A time code of CCSDS 301.0-B-4 consists of an optional preamble field (P-field, which describes the format) and a time field (T-field, the value itself). This library parses the CUC, CDS and CCS codes; `decode` returns the time code and the number of octets it occupies.

CUC is a count of basic time units since the epoch, followed by a binary fraction; the basic time takes 1–7 octets, the fraction 0–10. The P-field gives both lengths and says whether the epoch is the standard 1958-01-01 or one defined by an agency:

```moonbit
// The seven-octet CUC time code of the secondary header. P-field 0x1E says:
// epoch 1958-01-01, four octets of basic time, two octets of fraction.
let (stamp, consumed) = @timecode.CucTime::decode(b"\x1E\x00\x00\x30\x39\x80\x00"[:])
assert_eq(consumed, 7)
assert_eq(stamp.basic, 12345UL)
assert_eq(stamp.fractional, b"\x80\x00")
assert_eq(stamp.to_milliseconds_since_epoch(), 12345500L)
println(stamp)
```

```text
CUC 1958-01-01T03:25:45.500 TAI
```

CUC runs on TAI, and this library carries no leap second table: to convert to Unix time or a calendar date, the caller supplies the TAI − UTC offset in force (37 seconds since 2017):

```moonbit
let (cuc, _) = @timecode.CucTime::decode(b"\x1E\x00\x00\x30\x39\x80\x00"[:])
assert_eq(cuc.to_unix_milliseconds(tai_minus_utc_seconds=37), -378678891500L)
assert_eq(cuc.to_civil_date(tai_minus_utc_seconds=37).to_string(), "1958-01-01")
```

CDS is the number of days since the epoch (16 or 24 bits), the milliseconds of the day (32 bits), and an optional submillisecond segment (16 or 32 bits, a binary fraction of one millisecond). It runs on UTC with days of 86400 seconds:

```moonbit
// P-field 0x41 says: epoch 1958-01-01, 16-bit day segment, 16-bit submillisecond segment.
let (cds, _) = @timecode.CdsTime::decode(b"\x41\x11\x1F\x05\x26\x58\x18\x80\x00"[:])
assert_eq(cds.day, 4383U)
assert_eq(cds.ms_of_day, 86399000U)
assert_eq(cds.submilliseconds, 0x8000U)
assert_eq(cds.to_unix_milliseconds(), 86399000L)
assert_eq(cds.to_unix_nanoseconds(), 86399000500000L)
println(cds)
```

```text
CDS 1970-01-01T23:59:59.000 + 0x8000/0x10000 ms UTC
```

In the second of a positive leap second the milliseconds of the day are 86,400,000–86,400,999, beyond the default limit of Annex A. Such a time code is accepted only when the caller relaxes the limit, and it converts to the first second of the next day:

```moonbit
// 1970-01-01 23:59:60.000, an imaginary leap second.
let leap = b"\x40\x11\x1F\x05\x26\x5C\x00"
try @timecode.CdsTime::decode(leap[:]) catch {
  err => println(err)
} noraise {
  _ => println("accepted without the relaxed limit")
}
let (at_leap, _) = @timecode.CdsTime::decode(
  leap[:],
  max_ms_of_day=@timecode.MAX_MS_OF_DAY_LEAP,
)
assert_eq(at_leap.to_unix_milliseconds(), 86400000L)
println(at_leap)
```

```text
time code: 86400000 milliseconds of day, 86399999 at most
CDS 1970-01-01T23:59:60.000 UTC
```

CCS writes a Gregorian date and a time of day in binary coded decimal, on UTC: two octets for the year, then the month and day (or a 16-bit day of the year) and the hour, minute and second, one octet each, then 0 to 6 subsecond segments of decimal digits, 10⁻² seconds down to 10⁻¹² seconds:

```moonbit
// P-field 0x59 says: day of the year, one subsecond segment.
// Day 354 of 2026, 12:34:56.25, which is 20 December.
let (ccs, _) = @timecode.CcsTime::decode(b"\x59\x20\x26\x03\x54\x12\x34\x56\x25"[:])
assert_eq(ccs.date.to_string(), "2026-12-20")
assert_eq(ccs.hour * 3600 + ccs.minute * 60 + ccs.second, 45296)
assert_eq(ccs.to_unix_milliseconds(), 1797770096250L)
println(ccs)
```

```text
CCS 2026-12-20T12:34:56.25 UTC
```

Decoding checks every segment against annex A: the date has to exist, and the second is at most 59. The 60 of a positive leap second is accepted only when `allow_leap_second=true` is passed, and it converts to the first second of the next minute.

A sender builds a time code from its fields with `new` and gets the octets with `encode`. When the P-field is left out, the caller supplies the layout:

```moonbit
let layout = @timecode.CucLayout::new(basic_octets=4, fractional_octets=2)
let encoded = @timecode.CucTime::new(
  layout~,
  basic=12345UL,
  fractional=b"\x80\x00",
).encode()
assert_eq(encoded, b"\x1E\x00\x00\x30\x39\x80\x00")

// A time code of known layout without its P-field: only the six T-field octets remain.
let (bare, consumed) = @timecode.CucTime::decode(
  b"\x00\x00\x30\x39\x80\x00"[:],
  layout~,
)
assert_eq(consumed, 6)
assert_eq(bare.basic, 12345UL)
```

A time code that cannot be read raises `TimecodeError`: `TooShort` when octets are missing, `UnknownTimeCode` when the identification is none of these three, `ReservedSubmilliseconds` or `ReservedResolution` when a submillisecond segment or a resolution uses its reserved value, `NotDecimal` when a binary coded decimal octet is not two decimal digits, `FieldOutOfRange` when a date or a time of day is outside the ranges of annex A, and `Overflow` when a conversion does not fit in 64 bits. The epoch is the CCSDS epoch 1958-01-01 unless a layout names another one. A P-field can only say that the epoch is agency-defined, not where it is, so such a time code needs `agency_epoch_unix_millis` (milliseconds relative to 1970-01-01), or the call raises `AgencyEpochRequired`. Conversions work in integers throughout and truncate fractions, never wrap; encoding a decoded time code gives back the original octets, including which of the permitted ways the P-field split the lengths over its two octets.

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
time stamp      CUC 1958-01-01T03:25:45.500 TAI
```

## Tests

```sh
moon test --target all
```

126 tests pass on all four backends. The code is cross-checked against the Python reference implementation [spacepackets](https://pypi.org/project/spacepackets/) 0.32.0: decoding and encoding of 1,000 space packet headers, parsing and rebuilding of 200 complete packets, and the output of the sequence counter over 100 runs (3,911 counts) all agree; so do the parsing and conversions of 1,000 CDS time codes (seven-octet form), and of 1,000 CDS time codes built by this library, which the reference implementation reads back to the same day and milliseconds of day. The reference implementation subtracts the time of day from the start of the day for dates before 1970, so the differential vectors stay on or after 1970-01-01 and earlier times are covered by hand-computed vectors. It supports neither CUC nor CCS: the conversions of 500 CUC time codes (covering all 77 layouts) are compared with a second, independent calculation in Python integers, and 500 CCS time codes (both calendar variations, all seven resolutions, years 1 to 9999) with the calendar of Python's `datetime`. There is also a property test: a random payload is cut into 1 to 12 segments, each sent as a real packet and parsed again, and put back together; 1,000 rounds all return the original payload. Random octets either fail to parse or encode back to the same bytes, 20,000 rounds each for CUC, CDS and CCS. The vectors come from the scripts in `tools/` with a fixed random seed, so they regenerate identically.

## Development

Requires MoonBit toolchain `moonc v1.0.0-rc1+3c0520448`; CI pins the same version.

```sh
moon check --target all --deny-warn
moon test --target all --deny-warn
```

## License and specifications

Apache-2.0. This is an independent implementation based on CCSDS Blue Books 133.0-B-2 (Space Packet Protocol), 132.0-B-3 (TM Space Data Link Protocol) and 301.0-B-4 (Time Code Formats); the repository contains no text of the standards. The Blue Books can be downloaded free of charge from [the CCSDS web site](https://public.ccsds.org/publications/).

# moonccsds

[简体中文](https://github.com/Mr-Shi123/moonccsds/blob/main/README.md) · **English**

CCSDS space packets, TM transfer frames and on-board time codes in pure MoonBit: synchronize a raw byte stream, decode the telemetry frames and extract the space packets they carry. The core is pure computation with no file or network I/O and no third-party dependencies, and builds and tests on the native, wasm, wasm-gc and js backends.

> **Under development.** Version 0.3.0 adds the `deframer` package. You can synchronize TM frames from a noisy capture, extract space packets per virtual channel and decode mission-specific time fields with `timecode`. The `main` branch includes the [command-line tool](#decode-a-capture-from-the-command-line) and a browser example.

## Feature status

| Part | Specification | Status |
| --- | --- | --- |
| CRC-16/CCSDS (frame error control field, FECF) | CCSDS 132.0-B-3 §4.1.6 | Implemented |
| Space packets: primary header, packet parsing and building | CCSDS 133.0-B-2 §4.1 | Implemented |
| Packet sequence count tracking, segment reassembly, routing by APID | CCSDS 133.0-B-2 §4.3 | Implemented |
| CUC, CDS and CCS time codes: parsing, building, conversion | CCSDS 301.0-B-4 §3.1–§3.4, Annex A | Implemented |
| TM transfer frames: header, managed parameters, frame parsing and building, OID pseudo-random sequence | CCSDS 132.0-B-3 §4.1, §5.1–§5.3, Annex D | Implemented |
| TM frame acceptance, frame count tracking, virtual channel demultiplexing, receiver and statistics | CCSDS 132.0-B-3 §4.3, §5 | Implemented |
| Packet extraction from TM frames, extraction in the receiver, and framing | CCSDS 132.0-B-3 §4.2, §4.3.2 | Implemented |
| Stream synchronization and deframing, raw frames, bit search, short-sequence derandomization and receiver pipeline | CCSDS 132.0-B-3 §4.1.1.2, 131.0-B-5 §§9–10 | Implemented |
| CLI and browser example | — | Available on `main` |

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

## Decode a capture from the command line

Run these commands from the repository root. The first two print one JSON object per record. The third prints a summary. The last shows timestamps and payloads for APID 42.

```sh
moon run cmd/moonccsds --target native -- packets examples/data/sample.tm --frame-length 1115
moon run cmd/moonccsds --target native -- frames examples/data/sample.tm --frame-length 1115
moon run cmd/moonccsds --target native -- stats examples/data/sample.tm --frame-length 1115 --pretty
moon run cmd/moonccsds --target native -- packets examples/data/sample.tm --frame-length 1115 --apid 42 --time cuc --payload hex
```

The [sample capture](examples/data/sample.tm) has five frames across two virtual channels, including one idle-only frame. The first command produces [six expected records](examples/data/sample.expected.jsonl). The 1,513-byte packet on APID 43 spans frames. Its `offset` of 4480 points to the first byte of the frame header that completes the packet. The last command prints the hex encodings of `TEMP=21C` and `TEMP=22C`.

- The required `--frame-length` counts bytes including the FECF and excluding the four-byte ASM. Use `--no-fecf` or `--no-asm` when the respective field is absent. Without an ASM, input must start on a frame boundary. Omit the filename or pass `-` to read binary stdin.
- `frames` prints accepted frames and `packets` prints complete non-idle packets. Filter channels with `--scid` and `--vcid`, and packets with `--apid`. Set `--max-packet-length` to limit total packet size including the primary header. Use `--payload hex` for the data field (default `none`) or `--pretty` for multiline JSON.
- `packets --time cuc|cds` reads a time code starting with the P-field at the beginning of the packet secondary header and skips the time code in the payload. If the header contains additional fields, set `--secondary-header-length N` to bound decoding and skip the whole header. Packets without secondary headers have a `null` time.
- In `stats`, both `frames` and `rejected` include candidates that failed CRC. Master channel count gaps determine `lost_frames`. Filters affect only `selected_frames`, `packets` and the channel breakdown. Diagnostics cover the entire input.
- Exit codes are 0 for clean input, 1 for a rejection, stream anomaly, time decoding or I/O error, and 2 for invalid arguments. Diagnostics go to stderr.

Run `moon run examples/decode_capture --target native` to follow the decoder or `moon run examples/generate_sample --target native` to regenerate the capture. Only the native CLI and file examples use `moonbitlang/async` for I/O. Try `moon run examples/packet_stream --target wasm` for in-memory framing and extraction, also available on native, wasm-gc and js. See the [drag-and-drop browser example](examples/browser/README.md) and [differential vector instructions](vectors/README.md).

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

Import the package `Mr-Shi123/moonccsds/timecode`:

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

### TM transfer frames

Import the package `Mr-Shi123/moonccsds/tm`:

```json
import {
  "Mr-Shi123/moonccsds/tm",
}
```

A TM transfer frame (132.0-B-3 §4.1) begins with a six-octet primary header: the transfer frame version number, the spacecraft identifier, the virtual channel identifier, the OCF flag, the master channel frame count, the virtual channel frame count, and the data field status—the secondary header flag, the synchronization flag, the packet order flag, the segment length identifier and the first header pointer. The optional transfer frame secondary header follows, then the data field, then the optional operational control field (OCF); on a physical channel with a frame error control field (FECF) the frame ends with two more octets. The frame length is a managed parameter of the physical channel, the same for every frame, so it is given up front:

```moonbit
// A frame of 11 octets: primary header, three octets of data, FECF.
let wire = b"\x12\x32\x10\x20\x18\x00\x01\x02\x03\x21\xA4"
let config = @tm.TmFrameConfig::new(
  channel=@tm.TmPhysicalChannel::new(frame_length=11),
)
let frame = @tm.TmFrame::parse(wire[:], config~)
assert_eq(frame.header.scid, 0x123)
assert_eq(frame.header.vcid, 1)
assert_eq(frame.data_field().to_owned(), b"\x01\x02\x03")
assert_eq(frame.fecf(), Some(0x21A4))
println(frame)
```

```text
tm transfer frame of 11 octets: tfvn=0 scid=291 vcid=1 ocf=false mc_count=16 vc_count=32 secondary_header=false sync=false packet_order=false segment_length_id=3 fhp=0 data field 3 octets
```

`TmFrame` copies nothing: `data_field()` and the other accessors return views into the buffer, and `to_bytes()` returns a copy of its own. Pass `has_fecf=false` for a channel without a frame error control field; the default limit on the frame length is 2048, and `max_frame_length` changes it.

Parsing checks the FECF: the CRC of the frame without it has to equal the field, or `CrcMismatch{expected, computed}` is raised. `check_fecf()` is the same check done the other way round: the CRC of the whole frame, field included, has to be zero.

The managed parameters of a virtual channel say whether its frames always carry a secondary header and an OCF, and how long the secondary header is. Where they are not given, every frame is taken as its flags say:

```moonbit
// Every frame of virtual channel 1 carries a secondary header of six octets and an OCF.
let of_vc_1 = @tm.TmFrameConfig::new(
  channel=@tm.TmPhysicalChannel::new(frame_length=21),
).with_vc(
  vcid=1,
  settings=@tm.TmVcSettings::new(
    secondary_header=@tm.FieldPresence::Present,
    secondary_header_length=6,
    ocf=@tm.FieldPresence::Present,
  ),
)
let full = @tm.TmFrame::parse(
  b"\x12\x33\x10\x20\x98\x00\x05\x11\x22\x33\x44\x55\x61\x62\x63\x01\x20\x00\x00\xB7\x7C"[:],
  config=of_vc_1,
)
let secondary = full.secondary_header().unwrap()
assert_eq(secondary.data_field().to_owned(), b"\x11\x22\x33\x44\x55")
assert_eq(full.data_field().to_owned(), b"\x61\x62\x63")
// Bit 0 of the OCF is 0: a Type-1 Report, which usually holds a CLCW.
let report = full.ocf().unwrap()
assert_eq(report.is_type_2_report, false)
assert_eq(report.raw().to_owned(), b"\x01\x20\x00\x00")
```

A frame that cannot be parsed raises `TmFrameError`: `TooShort` when fewer octets are available than the frame is long, `BadVersion` when the transfer frame version number is not `00`, `InvalidSecondaryHeader` when the version of the secondary header is not `00` or its length field is 0, `InconsistentSecondaryHeader` or `InconsistentFlags` when the frame disagrees with the managed parameters of its virtual channel, and `DataFieldTooSmall` when the secondary header and the trailer leave no data field. The data field holds at least one octet; the length field of the secondary header is its total length minus one, 1 to 63.

In a frame that carries packets or idle data, the packet order flag is reserved as 0 and the segment length identifier is fixed at `11`. The receiving procedures of the standard do not drop a frame over them, so they are not checked by default and `header.flag_faults()` reports them; with `strict=true`, parsing refuses such a frame:

```moonbit
// Segment length identifier 01, where the standard fixes 11.
let strict = @tm.TmFrameConfig::new(
  channel=@tm.TmPhysicalChannel::new(frame_length=9),
  strict=true,
)
try
  @tm.TmFrame::parse(b"\x12\x32\x10\x20\x08\x00\x61\xE4\xA8"[:], config=strict)
catch {
  err => println(err)
} noraise {
  _ => println("accepted")
}
```

```text
tm frame: the segment length identifier is 1, although only 3 is defined for packets and idle data
```

A frame whose first header pointer is `11111111110` carries idle data only (an OID frame). `is_oid()` recognises it, and its data field is filled with the pseudo-random sequence of annex D. The sequence runs from the moment the equipment is switched on and is never restarted, so each stream of frames has its own `OidSequence`: the sender takes octets from it with `take` or `fill`, the receiver compares with `matches`, which advances only on a match:

```moonbit
let idle = @tm.TmFrame::parse(
  b"\x12\x32\x10\x20\x1F\xFE\xFF\xFF\xFF\xFF\x6D\xB6\xD8\x61\x45\x1F\x11\xF9\xF3"[:],
  config=@tm.TmFrameConfig::new(
    channel=@tm.TmPhysicalChannel::new(frame_length=19),
  ),
)
assert_true(idle.is_oid())
let sequence = @tm.OidSequence::new()
assert_true(sequence.matches(idle.data_field()))
assert_eq(sequence.take(4), b"\xF1\x97\x16\x72")
```

A sender assembles a frame with `build_tm_frame`: it takes the primary header, the data field and the optional secondary header and OCF, checks them against the managed parameters and appends the FECF. The data field has to fill the frame exactly:

```moonbit
let built = @tm.build_tm_frame(
  header=@tm.TmFrameHeader::new(
    scid=0x123,
    vcid=1,
    master_channel_frame_count=0x10,
    vc_frame_count=0x20,
  ),
  data_field=b"\x01\x02\x03",
  config=@tm.TmFrameConfig::new(
    channel=@tm.TmPhysicalChannel::new(frame_length=11),
  ),
)
assert_eq(built, b"\x12\x32\x10\x20\x18\x00\x01\x02\x03\x21\xA4")
```

For debugging, `frame.dump()` returns a multi-line text: the octets in hexadecimal, eight to a line, then the fields of the primary header and the position and length of each part of the frame.

### Frame acceptance, frame counts and the receiver

The receiving end of the standard is a stack of functions (132.0-B-3 §4.3): all frames reception checks the CRC, master channel demultiplexing checks the transfer frame version number and the spacecraft identifier, virtual channel demultiplexing checks the virtual channel identifier, and virtual channel reception takes the frame apart as the managed parameters say. `FrameAcceptor` looks at a frame in that order and reports the first thing that is wrong with it. Management says which spacecraft have a master channel on the physical channel and which virtual channels each of them uses (tables 5-1 and 5-2):

```moonbit
let config = @tm.TmFrameConfig::new(
  channel=@tm.TmPhysicalChannel::new(frame_length=11),
)
let acceptor = @tm.FrameAcceptor::new(config~).with_master_channel(
  scid=0x123,
  vcids=[1, 3],
)
// Virtual channel 1 of spacecraft 0x123: handed on.
let frame = acceptor.accept(b"\x12\x32\x10\x20\x18\x00\x01\x02\x03\x21\xA4"[:])
assert_eq(frame.header.vcid, 1)
// Virtual channel 2 is not registered: refused, and the reason is given.
try
  acceptor.accept(b"\x12\x34\x10\x20\x18\x00\x01\x02\x03\xA1\x6F"[:])
catch {
  err => println(err)
} noraise {
  _ => println("handed on")
}
```

```text
tm frame: virtual channel 2 is not one spacecraft 291 uses
```

A frame is refused with a `TmFrameError`: `TooShort`, `CrcMismatch`, `BadVersion`, `UnknownScid`, `UnknownVcid`, or one of the reasons parsing gives (a secondary header the standard does not define, flags that disagree with the managed parameters, and so on). A new acceptor knows no spacecraft and refuses every frame with `UnknownScid`; `with_master_channel` registers a spacecraft and its virtual channels, and `with_vc` gives the settings of one virtual channel of one spacecraft.

`TmReceiver` puts acceptance, the frame counts and the statistics together. Each frame given returns one array of events: a refused frame gives `FrameRejected` with the reason; a frame handed on first reports what is wrong with its frame counts (`FrameCount`), then gives `FrameAccepted`, then the parts it carries, `SecondaryHeader`, `Ocf`, `OidFrame` or `VcaSdu`; with extraction switched on, a frame that carries packets then gives `Extraction` (see the next section):

```moonbit
let acceptor = @tm.FrameAcceptor::new(
  config=@tm.TmFrameConfig::new(
    channel=@tm.TmPhysicalChannel::new(frame_length=11),
  ),
).with_master_channel(scid=0x123, vcids=[1, 3])
let receiver = @tm.TmReceiver::new(acceptor~)
let frames = [
  b"\x12\x32\x10\x20\x18\x00\x01\x02\x03\x21\xA4",
  b"\x12\x32\x12\x22\x18\x00\x01\x02\x03\xCA\x07",
  b"\x12\x32\x10\x20\x18\x00\x01\x02\x83\x21\xA4",
]
for wire in frames {
  for event in receiver.push_frame(wire[:]) {
    println(event)
  }
}
println(receiver.stats())
```

```text
accepted: tm transfer frame of 11 octets: tfvn=0 scid=291 vcid=1 ocf=false mc_count=16 vc_count=32 secondary_header=false sync=false packet_order=false segment_length_id=3 fhp=0 data field 3 octets
frame count of master channel of spacecraft 291: gap: expected 17, got 18, 1 lost
frame count of virtual channel 1 of spacecraft 291: gap: expected 33, got 34, 1 lost
accepted: tm transfer frame of 11 octets: tfvn=0 scid=291 vcid=1 ocf=false mc_count=18 vc_count=34 secondary_header=false sync=false packet_order=false segment_length_id=3 fhp=0 data field 3 octets
rejected: tm frame: the frame error control field holds 0x21a4, the CRC of the frame is 0xb02c
3 frames of 33 octets: 2 handed on, 1 refused, 1 of those with a wrong frame error control field
```

The second frame skipped one count on both frame counts, so the master channel and virtual channel 1 each report a frame lost; the frame error control field of the third is wrong, so it is refused before anything is counted.

The master channel frame count and the virtual channel frame count both run modulo 256, each followed by a `FrameCountTracker`. It reports `InOrder`, `Gap{expected, got, lost}`, `Duplicate`, `OutOfOrder` or `Resync`; the step from 255 to 0 is not an event. The count has only 8 bits, so it cannot tell many lost frames from a counter that was set back: a jump from 202 to 0 is reported as 53 frames lost. Idle frames (OID frames) are counted like any other. `TmStats` holds the number of frames and octets, the frames refused and among them those with a wrong frame error control field, and for each master channel and each virtual channel the frames and the first and last frame counts. The octets in an event are a view of the buffer the frame was given in; leave the buffer alone for as long as they are used.

### Packet extraction and framing

On a virtual channel that carries packets, the space packets follow one another without a gap, so a packet may begin and end anywhere in a frame. The first header pointer says where the first packet begins in the data field; when no packet begins there, it is all ones. `PacketExtractor` is the packet extraction function of one virtual channel (132.0-B-3 §4.3.2): as each frame comes, give it the data field of the frame with its first header pointer, and it hands out the packets that are complete.

```moonbit
// Virtual channel 1 has frames of 21 octets: primary header, data field of 13
// octets, FECF.
let config = @tm.TmFrameConfig::new(
  channel=@tm.TmPhysicalChannel::new(frame_length=21),
)
let long = @packet.build_packet(
  header=@packet.PacketPrimaryHeader::new(apid=0x42),
  user_data=b"\x00\x01\x02\x03\x04\x05\x06\x07\x08\x09",
)
let short = @packet.build_packet(
  header=@packet.PacketPrimaryHeader::new(apid=0x43, sequence_count=1),
  user_data=b"\x0A\x0B\x0C\x0D",
)
// long is 16 octets, too many for one frame: its first 13 octets are in the
// first frame, the 3 left are at the start of the second, followed by short
// of 10 octets, which fills the second frame exactly.
let first = @tm.build_tm_frame(
  header=@tm.TmFrameHeader::new(
    scid=0x123,
    vcid=1,
    vc_frame_count=0,
    first_header_pointer=0,
  ),
  data_field=long[0:13].to_owned(),
  config~,
)
let second = @tm.build_tm_frame(
  header=@tm.TmFrameHeader::new(
    scid=0x123,
    vcid=1,
    vc_frame_count=1,
    first_header_pointer=3,
  ),
  data_field=long[13:].to_owned() + short,
  config~,
)
let extractor = @tm.PacketExtractor::new()
for wire in [first, second] {
  let frame = @tm.TmFrame::parse(wire[:], config~)
  for
    event in extractor.push_data_field(
      frame.data_field(),
      fhp=frame.header.first_header_pointer,
    ) {
    println(event)
  }
}
println(extractor.stats())
```

```text
packet of 16 octets, apid 66
packet of 10 octets, apid 67
2 packets extracted, 0 idle packets discarded, 0 packets given up; apid 66: 1 packet; apid 67: 1 packet
```

In the first frame `long` is not complete, so nothing comes out; the second completes it, and both packets are handed out. A packet spread over several frames is a copy, which stays valid; a packet that lies within one frame is a view into the buffer, valid for as long as the buffer is left alone. Idle packets (APID all ones) are counted and discarded; a frame that holds idle data only (first header pointer `11111111110`) is passed over, and the packet in progress waits for the next frame.

When frames go missing the receiver notices it from the frame counts and calls `on_frame_loss()`; the packet half received is given up and its remainder is not waited for. `finish` does the same at the end of a stream, and `reset` forgets everything. By default only the fact that the packet was given up is reported; with `deliver_incomplete=true` the octets received are handed out too (the managed parameter of table 5-4 that says whether incomplete packets are required to be delivered):

```moonbit
let extractor = @tm.PacketExtractor::new(deliver_incomplete=true)
// 13 octets of a packet of 16 arrived; then a frame went missing.
ignore(
  extractor.push_data_field(
    b"\x00\x42\xC0\x00\x00\x09\x00\x01\x02\x03\x04\x05\x06"[:],
    fhp=0,
  ),
)
for event in extractor.on_frame_loss() {
  println(event)
}
// The next data field continues a packet, but none is being received:
// discarded, and reported.
for
  event in extractor.push_data_field(
    b"\x07\x08\x09\x0A\x0B\x0C\x0D\x00\x01\x02\x03\x04\x05"[:],
    fhp=0x7FF,
  ) {
  println(event)
}
println(extractor.stats())
```

```text
packet given up after 13 of 16 octets
incomplete packet of 13 octets
continuation of a packet that is not being received: 13 octets discarded
0 packets extracted, 0 idle packets discarded, 1 packet given up
```

The other events tell what became of the octets of a data field. `SkippedLeadingBytes`: octets before the first packet that belong to no packet being received were skipped. `InconsistentFirstHeaderPointer`: the first header pointer does not agree with the length of the packet in progress, which was given up; the pointer is the one believed and packets are taken on from there (§4.3.2.4). `InvalidFirstHeaderPointer`: the first header pointer lies beyond the data field, or at its end with no packet ending exactly there; the whole data field is discarded. `PacketTooLong`: the length a packet header gives is beyond the maximum, so the packet is dropped with the rest of the data field. `UnsupportedPacketVersion`: the packet version number is not a valid one; the packet is skipped by its length. `IdlePackets`: the idle packets taken from the frame, with how many there were. The octets kept for a packet in progress never exceed the maximum packet length.

The `options` of `new` are those of `parse_packet`: the valid packet version numbers and the maximum packet length, version 0 and 65542 octets by default. `stats` gives the packets extracted, the idle packets discarded, the packets given up, and the packets per APID in ascending order.

`TmReceiver` extracts packets once `with_extraction()` is added; there is one extractor per virtual channel, and `with_vc_extraction` switches on one virtual channel only. The frame counts decide for the caller whether frames went missing: when the frame count of the virtual channel reports `Gap`, `Resync` or `OutOfOrder`, the packet in progress is given up first; a frame whose count is `Duplicate` or `OutOfOrder` was received already or came too late, and its data field is not extracted. For a frame that carries packets, every packet taken out and everything else that happens gives an `Extraction` event:

```moonbit
let receiver = @tm.TmReceiver::new(
  acceptor=@tm.FrameAcceptor::new(
    config=@tm.TmFrameConfig::new(
      channel=@tm.TmPhysicalChannel::new(frame_length=21),
    ),
  ).with_master_channel(scid=0x123, vcids=[1]),
).with_extraction()
// Frame 0 arrived, frame 1 went missing, frames 2 and 3 arrived. Frame 0
// holds the first 13 octets of a packet of 16; frame 2 holds the end of a
// packet that is not being received, then a packet of 8 octets; frame 3 holds
// a packet of 13 octets.
let frames = [
  b"\x12\x32\x00\x00\x18\x00\x00\x42\xC0\x00\x00\x09\x00\x01\x02\x03\x04\x05\x06\x27\x5F",
  b"\x12\x32\x02\x02\x18\x05\xEE\xEE\xEE\xEE\xEE\x00\x43\xC0\x01\x00\x01\x0A\x0B\xF7\xCF",
  b"\x12\x32\x03\x03\x18\x00\x00\x44\xC0\x02\x00\x06\x10\x11\x12\x13\x14\x15\x16\x92\x61",
]
for wire in frames {
  for event in receiver.push_frame(wire[:]) {
    match event {
      FrameAccepted(..) => ()
      other => println(other)
    }
  }
}
println(
  receiver.stats().master_channels[0].virtual_channels[0].extraction.unwrap(),
)
```

```text
frame count of master channel of spacecraft 291: gap: expected 1, got 2, 1 lost
frame count of virtual channel 1 of spacecraft 291: gap: expected 1, got 2, 1 lost
extraction from virtual channel 1 of spacecraft 291: packet given up after 13 of 16 octets
extraction from virtual channel 1 of spacecraft 291: 5 octets skipped before the first packet that starts here
extraction from virtual channel 1 of spacecraft 291: packet of 8 octets, apid 67
extraction from virtual channel 1 of spacecraft 291: packet of 13 octets, apid 68
2 packets extracted, 0 idle packets discarded, 1 packet given up; apid 67: 1 packet; apid 68: 1 packet
```

The packet in an `Extraction` can go straight to the `PacketRouter`, the `SequenceTracker` or the `SegmentReassembler` of the section before. `receiver.extractor(scid, vcid)` gives the extractor of a virtual channel, `receiver.finish()` ends the streams of all virtual channels, and `receiver.reset()` empties the extractors too; in the statistics, `extraction` of a virtual channel holds the statistics of its extractor, or `None` when packets are not extracted from it.

The sending side is simulated by `TmFramer`: the packets are given to `push_packet` one by one, concatenated without a gap, and a frame comes out whenever a data field is full; the first header pointer follows from where the packets begin in the frame. `finish` ends a stream, filling the last frame out with idle packets; where less than one idle packet would be left, the whole packets that begin in that frame are left to the frame after it, so that the stream ends at a packet boundary as far as that goes. It is meant for tests and for simulating a sender:

```moonbit
let config = @tm.TmFrameConfig::new(
  channel=@tm.TmPhysicalChannel::new(frame_length=21),
)
let framer = @tm.TmFramer::new(config~, scid=0x123, vcid=1)
let frames : Array[Bytes] = []
// Four packets of 16, 10, 7 and 7 octets, 40 octets in all.
for (apid, count, data) in [
  (0x42, 0, b"\x00\x01\x02\x03\x04\x05\x06\x07\x08\x09"),
  (0x43, 1, b"\x0A\x0B\x0C\x0D"),
  (0x44, 2, b"\x20"),
  (0x45, 3, b"\x30"),
] {
  let packet = @packet.build_packet(
    header=@packet.PacketPrimaryHeader::new(apid~, sequence_count=count),
    user_data=data,
  )
  frames.append(framer.push_packet(packet[:]))
}
// The stream ends: the last packet is one octet short, and an idle packet
// fills the rest of the frame after it.
frames.append(framer.finish())
for wire in frames {
  let frame = @tm.TmFrame::parse(wire[:], config~)
  println(
    "frame \{frame.header.vc_frame_count}: first header pointer \{frame.header.first_header_pointer}",
  )
}
// The frames built go to a receiver that extracts packets.
let receiver = @tm.TmReceiver::new(
  acceptor=@tm.FrameAcceptor::new(config~).with_master_channel(
    scid=0x123,
    vcids=[1],
  ),
).with_extraction()
for wire in frames {
  for event in receiver.push_frame(wire[:]) {
    match event {
      Extraction(scid=_, vcid=_, event~) => println(event)
      _ => ()
    }
  }
}
```

```text
frame 0: first header pointer 0
frame 1: first header pointer 3
frame 2: first header pointer 0
frame 3: first header pointer 1
packet of 16 octets, apid 66
packet of 10 octets, apid 67
packet of 7 octets, apid 68
packet of 7 octets, apid 69
1 idle packet discarded
```

`TmFramer::new` checks everything against `config`: when `secondary_header` and `ocf` are not empty every frame carries them, and what the managed parameters of the virtual channel ask for has to be passed; `fill` is the octet the idle packets hold that fill out the last frame; `frame_count` and `master_count` are the two frame counts of the first frame, and each frame adds one, modulo 256. When the frames of one master channel come from several framers, each call gives the master channel frame count in `master_count`. `push_packet` takes only the packets `parse_packet` takes and raises `PacketError` otherwise; `idle_frame()` gives a frame that holds idle data only at any time, and leaves the frame in progress alone.

### Stream synchronization, deframing and the receiver pipeline

Import the packages you need in `moon.pkg`. The first example only needs `deframer`.

```
import {
  "Mr-Shi123/moonccsds/deframer",
  "Mr-Shi123/moonccsds/tm",
  "Mr-Shi123/moonccsds/packet",
}
```

By default, `Deframer` searches for the attached sync marker (ASM) `1A CF FC 1D` and checks the FECF of each frame. The `frame_length` includes the FECF and excludes the ASM. This capture starts with two noise octets, and the first chunk ends halfway through the marker.

```moonbit
let config = @deframer.DeframerConfig::new(frame_length=12)
let stream = @deframer.Deframer::new(config)
let frame = b"\x12\x32\xfe\x01\x1f\xfe\xff\xff\xff\xff\x44\x0b"
let capture = b"xx" + @deframer.sync_marker + frame
assert_eq(stream.push(capture[:4]), [])
assert_eq(stream.push(capture[4:]), [
  SyncAcquired,
  Frame(offset=6L, bytes=frame),
])
assert_eq(stream.finish(), [])
```

Pass chunks of any size to `push`. The `offset` in `Frame` and `BadCrc` counts octets from zero to the start of the frame in the original input. On first lock, `SyncAcquired` precedes all the frames used to confirm it. Subsequent frames arrive immediately. Failed checks produce `BadCrc`. A missing ASM at an expected boundary or a failed CRC takes the stream out of lock, producing one `SyncLost`. The search considers possible markers inside a failed candidate.

On recovery, `Resumed` reports whole octets skipped and estimates frames lost from the master channel frame count. An advance of 1–128 steps modulo 256 on the same master channel gives an estimate. Other cases give `None`. A long gap can look like a counter reset. Call `finish()` at end of input. An incomplete frame or unconfirmed run produces `Truncated`, with offset and lengths measured from the first ASM in the run.

| Setting | Effect |
| --- | --- |
| `has_fecf=false` | The frame has no checksum. Consider `confirm_frames=2` or higher to reduce false locks. |
| `confirm_frames` | Consecutive complete frames needed to acquire or regain lock. Defaults to 1. |
| `max_buffer` | Defaults to 1 MiB. Allow at least one confirmation run including markers, plus one octet for bit search. While looking for a byte-aligned marker, only a possible prefix of up to three octets is retained. |
| `mode=Raw` | Split back-to-back frames starting at offset 0 without markers. Bad frames are skipped whole. Inserted or missing bytes cannot be corrected. |
| `mode=BitAsm` | Search bit by bit, MSB first. After acquisition or recovery, `BitAlignment` gives the bit index (0–7) in the first octet of the frame. |
| `derandomize=true` | Pass to `Deframer::new` or `TmPipeline::new` to remove the legacy short sequence from [131.0-B-5 §10.4.2](https://ccsds.org/Pubs/131x0b5.pdf#page=71) before checking the CRC. The sequence restarts each frame and repeats after 255 bits, realigning after 255 octets. Off by default. |

To get packets directly, give `TmPipeline` a `TmReceiver` configured for your channels. The 14-octet packet below fills one data field exactly.

```moonbit
let channel = @tm.TmPhysicalChannel::new(frame_length=22)
let config = @tm.TmFrameConfig::new(channel~)
let acceptor = @tm.FrameAcceptor::new(config~).with_master_channel(
  scid=9, vcids=[0],
)
let pipe = @deframer.TmPipeline::new(
  config=@deframer.DeframerConfig::new(frame_length=22),
  receiver=@tm.TmReceiver::new(acceptor~).with_extraction(),
)
let sender = @tm.TmFramer::new(config~, scid=9, vcid=0)
let packet = @packet.build_packet(
  header=@packet.PacketPrimaryHeader::new(apid=42),
  user_data=b"12345678",
)
let wire = @deframer.sync_marker + sender.push_packet(packet[:])[0]
for event in pipe.push(wire[:]) + pipe.finish() {
  match event {
    Reception(offset=Some(pos), event=Extraction(event=Packet(packet=p), ..)) =>
      println("frame at \{pos}, APID \{p.header.apid}, \{p.to_bytes().length()} octets")
    _ => ()
  }
}
```

```text
frame at 4, APID 42, 14 octets
```

`Deframing` carries synchronization and CRC reports. `Reception` carries acceptance, count and extraction events. The offset of a packet refers to the frame that completed it. Events from flushing partial packets at the end have offset `None`. Only frames passed to the receiver count towards `pipe.receiver.stats()`. Count `BadCrc` separately for candidates that failed earlier. Call `pipe.reset()` before the next independent capture.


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

295 tests pass on all four backends. The deframer tests check all events against sender records for 144 captures and 32 overlapping false markers, both in one piece and in chunks of 1, 2, 3, 7 and 1,000 octets. Additional tests cover 2,000 random inputs, all eight bit alignments and interleaved virtual channels. A stream from the independent framer in `tools/tmref.py` checks packet extraction across frame boundaries and a marker inside a payload.

The code is cross-checked against the Python reference implementation [spacepackets](https://pypi.org/project/spacepackets/) 0.32.0: decoding and encoding of 1,000 space packet headers, parsing and rebuilding of 200 complete packets, and the output of the sequence counter over 100 runs (3,911 counts) all agree; so do the parsing and conversions of 1,000 CDS time codes (seven-octet form), and of 1,000 CDS time codes built by this library, which the reference implementation reads back to the same day and milliseconds of day. The reference implementation subtracts the time of day from the start of the day for dates before 1970, so the differential vectors stay on or after 1970-01-01 and earlier times are covered by hand-computed vectors. It supports neither CUC nor CCS: the conversions of 500 CUC time codes (covering all 77 layouts) are compared with a second, independent calculation in Python integers, and 500 CCS time codes (both calendar variations, all seven resolutions, years 1 to 9999) with the calendar of Python's `datetime`. The parsing of TM transfer frames agrees with the reference implementation's `TmTransferFrame` on 1,000 frames: every field of the primary header, and the position and length of the secondary header, the data field, the OCF and the FECF. Of 200 of those frames with one to three bits flipped at random, both refuse every one, as they do every one of 305 truncated prefixes. In the other direction, the reference implementation reads 300 frames built by this library to the same fields and packs them back to the same octets. It is looser than the standard in a few places: it ignores the transfer frame version number and the reserved bits, accepts a secondary header of another version or with a length field of 0, does not check that there is a data field, and accepts a truncated frame on a channel without an FECF. This library refuses such frames as the standard asks; 20 of them are kept as vectors of the disagreement. There is also a property test: a random payload is cut into 1 to 12 segments, each sent as a real packet and parsed again, and put back together; 1,000 rounds all return the original payload. Random octets either fail to parse or encode back to the same bytes, 20,000 rounds each for CUC, CDS and CCS. 20,000 random octet strings are parsed as TM frames as well: every accessor of a frame that parses gives the octets its layout names, and one bit flipped at random makes the FECF check fail. The order in which the acceptor refuses a frame is checked clause by clause against the standard; the frame count tracker is compared, on 300 random streams of counts, with a second judge written from lists alone; and in 200 streams of frames with losses, the frames the receiver reports lost on each channel add up to the frames that were dropped. These comparisons also brought to light a defect the frame count tracker and the packet sequence tracker shared: after they took the sender for restarted, they forgot every count received before, and a repeated frame that followed was reported as late. Both are fixed, each with a regression test. Packet extraction and framing have 58 hand-worked scenarios (27 for the extractor, 18 for the framer, 13 for extraction in the receiver) and 4 property tests: of 1,000 random streams the `TmFramer` builds, with more than ten thousand packets, the `PacketExtractor` takes back every packet byte for byte; in 700 random streams with frames lost, the packets that come back are exactly those that lie in no lost frame; 20,000 pushes of random data fields and random octets never go wrong. Extraction and framing also have a second implementation, `tools/tmref.py`, written from 132.0-B-3 with the Python standard library only and in another way: the octets of a stream are one array with the positions where packets begin marked, and a frame is a window sliding over it. Of the 200 streams it frames (124 that arrive whole, 76 that lose frames), the extractor and the receiver of this package take back the packets its own extractor takes back, byte for byte; and of 590 streams the framer of this package builds (442 frames lost), its extractor takes back the packets the loss model says. These tests brought to light seven defects of the extractor, all fixed, each with a test: a packet waiting for the frames to come was taken for complete; a frame holding idle data only was not passed over while a packet was in progress; idle packets within a frame were missing from the statistics; packets taken out were parsed with the default packet options, so a valid version number other than 0 would abort; when the first header pointer did not agree with the length of the packet in progress, the octets just added were counted as received; a first header pointer equal to the length of the data field was taken for wrong in every case; and a packet header that arrived in three pieces was taken for inconsistent. `TmFramer::finish` used to leave an idle packet cut short in the middle; it now leaves the whole packets it can to the frame after. The vectors come from the scripts in `tools/` with a fixed random seed, so they regenerate identically.

## Development

Requires MoonBit toolchain `moonc v1.0.0-rc1+3c0520448`; CI pins the same version.

```sh
moon check --target all --deny-warn
moon test --target all --deny-warn
```

## License and specifications

Apache-2.0. This is an independent implementation based on CCSDS Blue Books 133.0-B-2 (Space Packet Protocol), 132.0-B-3 (TM Space Data Link Protocol), 301.0-B-4 (Time Code Formats) and [131.0-B-5 (TM Synchronization and Channel Coding)](https://ccsds.org/Pubs/131x0b5.pdf). Synchronization covers the 32-bit ASM and optional short-sequence derandomization. Channel decoding is outside the scope of this library. The repository contains no text of the standards. The Blue Books can be downloaded free of charge from [the CCSDS web site](https://public.ccsds.org/publications/).

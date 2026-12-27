# Changelog

## 0.4.0 · 2026-12-27

### Added

- Read TM captures from files or binary stdin with the native [CLI](README.en.md#decode-a-capture-from-the-command-line). Export frames and complete non-idle packets as JSON Lines or print channel and APID statistics. Decode CUC and CDS packet timestamps.
- Inspect an unknown channel roster with `FrameAcceptor::all_channels`. The explicit allowlist constructor still starts empty.
- Added a reproducible five-frame capture, expected JSONL, in-memory round trip, deframer benchmark and [differential vectors](vectors/README.md). See the [standards index](docs/standards.md) and [test instructions](docs/testing.md).
- The [browser example](examples/browser/README.md) shows how to load the sample or a local capture and inspect frames and packets.

### Toolchain and API compatibility

- Updated the development and CI toolchain to `moonc v1.0.0-rc3+59b6157b9`.
- For RC3 compatibility, `PacketRouter`, `SequenceCounter` and `OidSequence` now use opaque types to keep their fields private. Their public `::new` constructors and methods retain the same signatures.
- The internal `Route` record is now private and no longer appears in the generated package interface. Register handlers through `PacketRouter::on_apid`.

### CDS migration / CDS 迁移

[CCSDS 301.0-B-4 §3.3.2 and Annex A](https://ccsds.org/Pubs/301x0b4e1.pdf) define decimal units within each millisecond. Earlier releases treated the optional segment as a binary fraction. This changes validation, nanosecond conversions and display. The wire widths, public field names, CUC and CDS without optional fields stay unchanged.

| Layout | Input in 0.4.0 | Nanoseconds within the millisecond |
| --- | --- | --- |
| `Absent` | 0 | 0 |
| `Bits16` | 0–999 microseconds | count × 1,000 |
| `Bits32` | 0–999,999,999 picoseconds | floor(count / 1,000) |

**中文**　标准采集直接按新单位读取。若确认某份存档由旧版按二进制小数写出，先用旧版取出原始计数 `v`。截去新单位以下的精度时，16 位换成 `floor(v × 1000 / 65536)` 微秒，32 位换成 `floor(v × 1000000000 / 4294967296)` 皮秒，再用新构造器编码。乘法用 64 位整数。旧版半毫秒的 `0x8000` 对应新版的 `0x01F4`。仅凭字节无法区分两个版本的含义，务必先核对数据来源。

For archives known to use the older binary interpretation, recover the raw count with the older reader, then use the formulas above with 64-bit arithmetic and re-encode. For example, half a millisecond moves from `0x8000` to `0x01F4` in the 16-bit field. Never apply this conversion to standards-based input. Some counts are valid under both interpretations.

### Corrections and boundaries

- Explicit CUC, CDS and CCS layouts are validated even when supplied as public struct literals. CCS construction validates the calendar date.
- A configured packet limit cannot raise the wire maximum above 65,542 octets. Empty continuation segments advance the sequence without growing the chunk list.
- Out-of-range first-header pointers report an extraction event. Unknown or out-of-range VC queries return `None`. A version disabled during a spanning packet produces an event. Long continuations are checked before buffering.
- Simulated frame count overrides wrap modulo 256. Custom framing configurations must leave at most 2,046 data octets so that all packet starts fit ordinary first-header pointers.
- Native file tools use `moonbitlang/async`. The protocol packages still use only the core library and each other.

## [0.3.0](https://github.com/Mr-Shi123/moonccsds/tree/v0.3.0) · 2026-12-27

Added the streaming deframer, raw and bit-aligned modes, synchronization diagnostics, optional short-sequence derandomization and the TM receiver pipeline.

## [0.2.1](https://github.com/Mr-Shi123/moonccsds/tree/v0.2.1) · 2026-12-26

Added per-VC extraction, simulated TM framing and an independent reference implementation for differential checks.

## [0.2.0](https://github.com/Mr-Shi123/moonccsds/tree/v0.2.0) · 2026-12-26

Added packet sequence tracking, segment reassembly, routing, time codes, TM frame parsing and building, acceptance and channel statistics.

## [0.1.0](https://github.com/Mr-Shi123/moonccsds/tree/v0.1.0) · 2026-12-19

Initial release with byte helpers, CRC-16/CCSDS and the space packet codec.

# moonccsds

CCSDS space packets, TM transfer frames and on-board time codes in pure MoonBit: synchronize a raw byte stream, decode the telemetry frames and extract the space packets they carry. The core is pure computation with no file or network I/O and no third-party dependencies, and builds and tests on the native, wasm, wasm-gc and js backends.

> **Status: under development.** Only CRC-16/CCSDS is complete; the parts marked "in progress" and "planned" below are not usable yet.

## Feature status

| Part | Specification | Status |
| --- | --- | --- |
| CRC-16/CCSDS (frame error control field, FECF) | CCSDS 132.0-B-3 §4.1.6 | Implemented |
| Space packets: primary header, packet parsing and building | CCSDS 133.0-B-2 | In progress |
| CUC and CDS time codes | CCSDS 301.0-B-4 | Planned |
| TM transfer frames: parsing, acceptance, packet extraction | CCSDS 132.0-B-3 | Planned |
| Byte-stream frame synchronization (ASM `1ACFFC1D`) | CCSDS 132.0-B-3, 131.0-B | Planned |
| Command-line tool and runnable examples | — | Planned |

## Usage: CRC-16/CCSDS

Add the dependency to `moon.pkg`:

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

The root package `Mr-Shi123/moonccsds` also holds two small helpers: `read_u16_be` reads a big-endian 16-bit word, and `bits16` extracts a bit field from a 16-bit word using CCSDS bit numbering (bit 0 is the most significant bit).

## Installation

Not yet published to [mooncakes](https://mooncakes.io/).

## Development

Requires MoonBit toolchain `moonc v1.0.0-rc1+3c0520448`; CI pins the same version.

```sh
moon check --target all --deny-warn
moon test --target all --deny-warn
```

## License and specifications

Apache-2.0. This is an independent implementation based on CCSDS Blue Books 133.0-B-2 (Space Packet Protocol), 132.0-B-3 (TM Space Data Link Protocol) and 301.0-B-4 (Time Code Formats); the repository contains no text of the standards. The Blue Books can be downloaded free of charge from [the CCSDS web site](https://public.ccsds.org/publications/).

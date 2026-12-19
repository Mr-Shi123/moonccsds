// Copyright 2026 Mr-Shi123
// SPDX-License-Identifier: Apache-2.0

///|
test "read_u16_be is big-endian" {
  let view = b"\x12\x34\xAB"[:]
  assert_eq(@moonccsds.read_u16_be(view, 0), Some(0x1234))
  assert_eq(@moonccsds.read_u16_be(view, 1), Some(0x34AB))
}

///|
test "read_u16_be rejects every out-of-range offset" {
  assert_eq(@moonccsds.read_u16_be(b"\x12\x34\xAB"[:], 2), None)
  assert_eq(@moonccsds.read_u16_be(b"\x12\x34"[:], 1), None)
  assert_eq(@moonccsds.read_u16_be(b"\x12"[:], 0), None)
  assert_eq(@moonccsds.read_u16_be(b""[:], 0), None)
  assert_eq(@moonccsds.read_u16_be(b"\x12\x34"[:], -1), None)
  assert_eq(@moonccsds.read_u16_be(b"\x12\x34"[:], 2147483647), None)
}

///|
test "bits16 follows CCSDS bit numbering" {
  // Start of a TM transfer frame primary header (132.0-B-3 section 4.1.2):
  // TFVN, SCID, VCID, then the OCF flag.
  let w0 : UInt16 = 0x1232
  assert_eq(@moonccsds.bits16(w0, 0, 2), 0x0)
  assert_eq(@moonccsds.bits16(w0, 2, 10), 0x123)
  assert_eq(@moonccsds.bits16(w0, 12, 3), 0x1)
  assert_eq(@moonccsds.bits16(w0, 15, 1), 0x0)
}

///|
test "bits16 handles whole words, single bits and empty ranges" {
  assert_eq(@moonccsds.bits16(0xABCD, 0, 16), 0xABCD)
  assert_eq(@moonccsds.bits16(0xABCD, 0, 0), 0x0)
  assert_eq(@moonccsds.bits16(0xABCD, 16, 0), 0x0)
  assert_eq(@moonccsds.bits16(0xABCD, 4, 8), 0xBC)
  assert_eq(@moonccsds.bits16(0x8000, 0, 1), 0x1)
  assert_eq(@moonccsds.bits16(0x0001, 15, 1), 0x1)
  assert_eq(@moonccsds.bits16(0xFFFF, 0, 16), 0xFFFF)
}

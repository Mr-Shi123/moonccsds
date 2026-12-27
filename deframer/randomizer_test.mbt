// Copyright 2026 Mr-Shi123
// SPDX-License-Identifier: Apache-2.0

///|
test "the short randomizer starts afresh at the first bit after each ASM" {
  // CCSDS 131.0-B-5 section 10.4.3, note 2, first 40 bits.
  let capture = b"\x1A\xCF\xFC\x1D\xFF\x48\x0E\xC0\x9A"
  assert_eq(@deframer.derandomize(capture[4:]), b"\x00\x00\x00\x00\x00")
  assert_eq(
    @deframer.derandomize(b"\x00\xFF\x55\xAA\x0F"[:]),
    b"\xFF\xB7\x5B\x6A\x95",
  )
  assert_eq(@deframer.derandomize(b""[:]), b"")
}

///|
test "the short sequence repeats after 255 bits and realigns after 255 octets" {
  let input = Bytes::make(515, b'\x00')
  let result = @deframer.derandomize(input[:])
  // The second period begins at the last bit of octet 31. Its first
  // 40 bits straddle six octets here.
  assert_eq(result[31] & b'\x01', b'\x01')
  assert_eq(result[32:36].to_owned(), b"\xFE\x90\x1D\x81")
  assert_eq(result[36] & b'\xFE', b'\x34')
  assert_eq(result[255:510], result[:255])
  assert_eq(result[510:].to_owned(), b"\xFF\x48\x0E\xC0\x9A")
}

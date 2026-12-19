// Copyright 2026 Mr-Shi123
// SPDX-License-Identifier: Apache-2.0

///|
/// Reads a big-endian 16-bit word at `offset` of `view`.
///
/// Returns `None` when `offset` is negative or fewer than two octets remain
/// from `offset` on. Never reads out of bounds.
pub fn read_u16_be(view : BytesView, offset : Int32) -> UInt16? {
  guard offset >= 0 && offset <= view.length() - 2 else { return None }
  let hi = view[offset].to_uint16()
  let lo = view[offset + 1].to_uint16()
  Some((hi << 8) | lo)
}

///|
/// Extracts `width` bits starting at CCSDS bit `bit` of a 16-bit word.
///
/// CCSDS numbers bits from the most significant bit of the first octet, so
/// bit 0 is the sign bit of `word` (133.0-B-2 section 1.6.3). The range must
/// fit in the word; an invalid range is a programming error and aborts.
pub fn bits16(word : UInt16, bit : Int32, width : Int32) -> Int32 {
  guard bit >= 0 && width >= 0 && bit + width <= 16 else {
    abort("bits16: bit range \{bit}+\{width} does not fit in 16 bits")
  }
  (word.to_int() >> (16 - bit - width)) & ((1 << width) - 1)
}

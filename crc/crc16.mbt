// Copyright 2026 Mr-Shi123
// SPDX-License-Identifier: Apache-2.0

///|
/// CRC-16/CCSDS, the checksum of the frame error control field (FECF) of a
/// TM transfer frame (CCSDS 132.0-B-3, section 4.1.6).
///
/// Generator polynomial x^16 + x^12 + x^5 + 1, register preset to all ones,
/// most significant bit first, no final exclusive-or. The CRC of an empty
/// input is `0xFFFF`, and the check value of the ASCII string `"123456789"`
/// is `0x29B1`.
struct Crc16Ccsds {
  mut value : UInt16
}

///|
/// Generator polynomial without its leading x^16 term.
pub const CRC16_CCSDS_POLYNOMIAL : UInt16 = 0x1021

///|
/// Register preset before any octet is processed, also the CRC of empty input.
pub const CRC16_CCSDS_INIT : UInt16 = 0xFFFF

///|
/// Creates a hasher in its initial state.
pub fn Crc16Ccsds::new() -> Crc16Ccsds {
  { value: CRC16_CCSDS_INIT, }
}

///|
/// Feeds `data` into the hasher. Splitting one input into consecutive
/// `update` calls in any way yields the same final value.
pub fn Crc16Ccsds::update(self : Crc16Ccsds, data : BytesView) -> Unit {
  let mut crc = self.value
  for byte in data {
    crc = (crc << 8) ^ table[((crc >> 8) ^ byte.to_uint16()).to_int()]
  }
  self.value = crc
}

///|
/// Returns the CRC of everything fed so far. The hasher keeps its state, so
/// more data may be fed and `finalize` called again.
pub fn Crc16Ccsds::finalize(self : Crc16Ccsds) -> UInt16 {
  self.value
}

///|
/// Restores the initial state so the hasher can be reused for another input.
pub fn Crc16Ccsds::reset(self : Crc16Ccsds) -> Unit {
  self.value = CRC16_CCSDS_INIT
}

///|
/// Computes the CRC-16/CCSDS of `data` in one call.
pub fn crc16_ccsds(data : BytesView) -> UInt16 {
  let hasher = Crc16Ccsds::new()
  hasher.update(data)
  hasher.finalize()
}

///|
/// Returns `frame` with its frame error control field appended. The result is
/// `frame` followed by two octets holding the CRC of `frame`, most significant
/// octet first.
pub fn append_fecf(frame : Bytes) -> Bytes {
  let crc = crc16_ccsds(frame[:])
  frame + Bytes::from_array([(crc >> 8).to_byte(), crc.to_byte()])
}

///|
/// Checks the frame error control field: the last two octets of `frame` must
/// equal the CRC of all preceding octets. A frame shorter than three octets
/// protects no data and fails the check.
pub fn check_fecf(frame : BytesView) -> Bool {
  let len = frame.length()
  guard len >= 3 else { return false }
  let stored = (frame[len - 2].to_uint16() << 8) | frame[len - 1].to_uint16()
  crc16_ccsds(frame[:len - 2]) == stored
}

///|
/// Lookup table: entry `i` is `i * x^8` reduced modulo the generator polynomial.
let table : FixedArray[UInt16] = FixedArray::makei(256, table_entry)

///|
fn table_entry(i : Int32) -> UInt16 {
  let mut crc = i.to_uint16() << 8
  for _ in 0..<8 {
    crc = if (crc & 0x8000) != 0 {
      (crc << 1) ^ CRC16_CCSDS_POLYNOMIAL
    } else {
      crc << 1
    }
  }
  crc
}

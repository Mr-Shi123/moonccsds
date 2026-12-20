// Copyright 2026 Mr-Shi123
// SPDX-License-Identifier: Apache-2.0

///|
/// The pseudo-random sequence that fills the data field of an OID frame
/// (132.0-B-3 section 4.1.4.6 and annex D).
///
/// The sequence is the output of a 32-cell linear feedback shift register in
/// Fibonacci form with the polynomial D^32 + D^22 + D^2 + D + 1. It is seeded
/// with all ones when the device starts up and never restarted, so it runs on
/// from one OID frame to the next. Its first twenty octets are
/// `FF FF FF FF 6D B6 D8 61 45 1F 11 F1 97 16 72 3C BE 7E 00 B1`.
///
/// An instance stands for one stream of frames. Each octet taken, matched or
/// written advances the sequence; an OID frame that is not seen skips the
/// octets it would have carried.
pub struct OidSequence {
  priv mut state : UInt32
}

///|
/// A sequence at its start.
pub fn OidSequence::new() -> OidSequence {
  { state: 0xFFFFFFFFU, }
}

///|
/// The next `count` octets of the sequence, and advances past them.
pub fn OidSequence::take(self : OidSequence, count : Int32) -> Bytes {
  let buf = FixedArray::makei(count, fn(_) { self.next_octet() })
  Bytes::from_array(buf)
}

///|
/// Writes the next `count` octets of the sequence into `buf` at `offset`, and
/// advances past them. The range has to fit in `buf`; a range that does not is
/// a programming error and aborts.
pub fn OidSequence::fill(
  self : OidSequence,
  buf : FixedArray[Byte],
  offset~ : Int32 = 0,
  count~ : Int32,
) -> Unit {
  guard offset >= 0 && count >= 0 && offset <= buf.length() - count else {
    abort(
      "OidSequence::fill: range \{offset}+\{count} does not fit in \{buf.length()} octets",
    )
  }
  for i in 0..<count {
    buf[offset + i] = self.next_octet()
  }
}

///|
/// True when `data` equals the next octets of the sequence. The sequence
/// advances past them only then: after a mismatch it waits where it was, so
/// that the next frame can be compared from the same point.
pub fn OidSequence::matches(self : OidSequence, data : BytesView) -> Bool {
  let saved = self.state
  for byte in data {
    if byte != self.next_octet() {
      self.state = saved
      return false
    }
  }
  true
}

///|
fn OidSequence::next_octet(self : OidSequence) -> Byte {
  let mut value = 0U
  for _ in 0..<8 {
    // The output is cell 32; cells 32, 22, 2 and 1 are added modulo two and
    // the sum enters cell 1 as the register shifts towards cell 32.
    let output = (self.state >> 31) & 1U
    let feedback = output ^
      ((self.state >> 21) & 1U) ^
      ((self.state >> 1) & 1U) ^
      (self.state & 1U)
    self.state = (self.state << 1) | feedback
    value = (value << 1) | output
  }
  value.to_byte()
}

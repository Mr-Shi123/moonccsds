// Copyright 2026 Mr-Shi123
// SPDX-License-Identifier: Apache-2.0

///|
/// Removes the legacy 255-bit randomization of one TM transfer frame
/// (CCSDS 131.0-B-5 sections 10.3 and 10.4.2–10.4.3). Pass the whole frame,
/// including its FECF if present, without the attached sync marker.
/// Each call starts at the first bit of the sequence. Since the operation
/// is exclusive-or, it also randomizes a plain frame for transmission.
pub fn derandomize(frame : BytesView) -> Bytes {
  Bytes::makei(frame.length(), i => frame[i] ^ pn8[i % pn8.length()])
}

///|
/// Eight periods of 255 bits make one period aligned to octets.
let pn8 : FixedArray[Byte] = pn8_mask()

///|
fn pn8_mask() -> FixedArray[Byte] {
  let mut state = 0xFF
  FixedArray::makei(255, fn(_) {
    // The register holds the next eight bits, most significant first.
    // For x^8 + x^7 + x^5 + x^3 + 1, feed back bits 7, 5, 3 and 0
    // counted from the first transmitted bit.
    let octet = state.to_byte()
    for _ in 0..<8 {
      let feedback = (state ^ (state >> 2) ^ (state >> 4) ^ (state >> 7)) & 1
      state = ((state << 1) & 0xFF) | feedback
    }
    octet
  })
}

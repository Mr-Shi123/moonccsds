// Copyright 2026 Mr-Shi123
// SPDX-License-Identifier: Apache-2.0

///|
/// Attached sync marker for uncoded TM frames (131.0-B-5, figure 9-1).
pub let sync_marker : Bytes = b"\x1a\xcf\xfc\x1d"

///|
/// The head is the earliest possible start of a run. Keep the wire bytes
/// until the run is confirmed: a false candidate can contain another ASM.
priv struct Window {
  data : @deque.Deque[Byte]
  mut offset : Int64
  mut shift : Int32
}

///|
fn Window::new() -> Window {
  { data: @deque.Deque::Deque([]), offset: 0L, shift: 0, }
}

///|
/// Complete octets at this alignment. With a nonzero shift the last input
/// octet supplies bits to both this unit and the next one.
fn Window::available(self : Window) -> Int32 {
  if self.shift == 0 {
    self.data.length()
  } else {
    self.data.length() - 1
  }
}

///|
fn Window::octet(self : Window, i : Int32) -> Byte {
  let high = self.data[i]
  if self.shift == 0 {
    high
  } else {
    ((high.to_int() << self.shift) |
    (self.data[i + 1].to_int() >> (8 - self.shift))).to_byte()
  }
}

///|
/// A prefix may turn into a match on the next push.
fn Window::matches_asm(self : Window, start : Int32) -> Bool {
  let count = (self.available() - start).min(sync_marker.length())
  for i in 0..<count {
    if self.octet(start + i) != sync_marker[i] {
      return false
    }
  }
  true
}

///|
fn Window::drop(self : Window, count : Int32) -> Unit {
  for _ in 0..<count {
    ignore(self.data.pop_front())
  }
  self.offset = self.offset + count.to_int64()
}

///|
/// Resume searching a single bit or octet after the rejected candidate.
fn Window::slide(self : Window, mode : DeframerMode) -> Unit {
  if mode == BitAsm && self.shift < 7 {
    self.shift = self.shift + 1
  } else {
    self.shift = 0
    self.drop(1)
  }
}

///|
/// Every suffix of the tentative run has the same failing boundary. Skip
/// those starts without repeating their CRCs, but check all other positions
/// for a marker or prefix. Stop at the failed boundary itself so that a bad
/// frame there is reported once.
fn Window::retry(
  self : Window,
  mode : DeframerMode,
  stride : Int32,
  pending : Int32,
) -> Unit {
  if pending == 0 {
    self.slide(mode)
    return
  }
  let shift = self.shift
  for _ in 0..<pending {
    let next = self.offset + stride.to_int64()
    self.slide(mode)
    while self.offset != next || self.shift != shift {
      if self.matches_asm(0) {
        return
      }
      self.slide(mode)
    }
  }
}

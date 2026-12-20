// Copyright 2026 Mr-Shi123
// SPDX-License-Identifier: Apache-2.0

///|
/// Runs `f`, which must fail with exactly this message.
fn expect_error(
  f : () -> Unit raise @timecode.TimecodeError,
  message : String,
) -> Unit raise {
  try f() catch {
    err => assert_eq(err.to_string(), message)
  } noraise {
    _ => fail("expected error \"\{message}\", but the call succeeded")
  }
}

///|
/// Runs `f`, which must raise `Overflow`.
fn expect_overflow(f : () -> Unit raise @timecode.TimecodeError) -> Unit raise {
  try f() catch {
    @timecode.TimecodeError::Overflow => ()
    other => fail("expected Overflow, got: \{other}")
  } noraise {
    _ => fail("expected Overflow, but the call succeeded")
  }
}

///|
/// Runs `f`, which must raise `TooShort` with exactly these octet counts.
fn expect_too_short(
  f : () -> Unit raise @timecode.TimecodeError,
  needed : Int32,
  available : Int32,
) -> Unit raise {
  try f() catch {
    @timecode.TimecodeError::TooShort(
      needed=got_needed,
      available=got_available,
    ) => {
      assert_eq(got_needed, needed)
      assert_eq(got_available, available)
    }
    other => fail("expected TooShort, got: \{other}")
  } noraise {
    _ =>
      fail("expected TooShort(\{needed}, \{available}), but the call succeeded")
  }
}

///|
/// xorshift64* (Vigna), so every test run sees the same "random" octets.
struct Rng {
  mut state : UInt64
}

///|
fn Rng::next(self : Rng) -> UInt64 {
  self.state = self.state ^ (self.state >> 12)
  self.state = self.state ^ (self.state << 25)
  self.state = self.state ^ (self.state >> 27)
  self.state * 2685821657736338717
}

///|
fn random_bytes(rng : Rng, len : Int32) -> Bytes {
  Bytes::from_array(Array::makei(len, fn(_) { rng.next().to_byte() }))
}

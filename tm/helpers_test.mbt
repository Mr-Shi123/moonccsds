// Copyright 2026 Mr-Shi123
// SPDX-License-Identifier: Apache-2.0

///|
/// Runs `f`, which must fail with exactly this message.
fn expect_error(
  f : () -> Unit raise @tm.TmFrameError,
  message : String,
) -> Unit raise {
  try f() catch {
    err => assert_eq(err.to_string(), message)
  } noraise {
    _ => fail("expected error \"\{message}\", but the call succeeded")
  }
}

///|
/// Runs `f`, which must raise `TooShort` with exactly these octet counts.
fn expect_too_short(
  f : () -> Unit raise @tm.TmFrameError,
  needed : Int32,
  available : Int32,
) -> Unit raise {
  try f() catch {
    @tm.TmFrameError::TooShort(needed=got_needed, available=got_available) => {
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
/// The parameters of a channel whose frames are `frame_length` octets long.
/// Every field is taken as each frame signals it.
fn frame_config(
  frame_length : Int32,
  has_fecf~ : Bool = true,
  strict~ : Bool = false,
) -> @tm.TmFrameConfig raise @tm.TmFrameError {
  @tm.TmFrameConfig::new(
    channel=@tm.TmPhysicalChannel::new(frame_length~, has_fecf~),
    strict~,
  )
}

///|
/// Parses `data`, which must raise `CrcMismatch`, and gives the two words of
/// the error: what the frame error control field holds, and the CRC of the
/// frame without it.
fn crc_mismatch(
  data : BytesView,
  config~ : @tm.TmFrameConfig,
) -> (UInt16, UInt16) raise {
  try @tm.TmFrame::parse(data, config~) catch {
    @tm.TmFrameError::CrcMismatch(expected~, computed~) => (expected, computed)
    other => fail("expected CrcMismatch, got: \{other}")
  } noraise {
    _ => fail("expected CrcMismatch, but the call succeeded")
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

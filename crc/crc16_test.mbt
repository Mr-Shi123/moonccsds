// Copyright 2026 Mr-Shi123
// SPDX-License-Identifier: Apache-2.0

///|
test "check value, empty input and published constants" {
  assert_eq(@crc.crc16_ccsds(b"123456789"[:]), 0x29B1)
  assert_eq(@crc.crc16_ccsds(b""[:]), 0xFFFF)
  assert_eq(@crc.CRC16_CCSDS_POLYNOMIAL, 0x1021)
  assert_eq(@crc.CRC16_CCSDS_INIT, 0xFFFF)
}

///|
test "golden vectors from an independent implementation" {
  // Expected values were computed with a bit-at-a-time implementation written
  // directly from the encoding procedure in 132.0-B-3 section 4.1.6.2.
  assert_eq(@crc.crc16_ccsds(b"\x00"[:]), 0xE1F0)
  assert_eq(@crc.crc16_ccsds(b"\xFF"[:]), 0xFF00)
  assert_eq(@crc.crc16_ccsds(b"\x00\x00\x00\x01"[:]), 0x94E1)
  assert_eq(@crc.crc16_ccsds(b"12345678"[:]), 0xA12B)
  assert_eq(@crc.crc16_ccsds(b"\x12\x32\x10\x20\x18\x00\xA5"[:]), 0x3E03)
  assert_eq(@crc.crc16_ccsds(Bytes::make(1113, b'\x00')[:]), 0xF6F5)
  let ascending = Bytes::from_array(Array::makei(256, fn(i) { i.to_byte() }))
  assert_eq(@crc.crc16_ccsds(ascending[:]), 0x3FBD)
}

///|
test "incremental hashing matches one-shot hashing at every split" {
  let inputs = [
    b"",
    b"\x00",
    b"123456789",
    b"\xFF\xFF\xFF\xFF",
    Bytes::make(1115, b'\xA5'),
    random_bytes(0x243F6A8885A308D3, 1115),
  ]
  for input in inputs {
    let expected = @crc.crc16_ccsds(input[:])
    for split = 0; split <= input.length(); split = split + 1 {
      let hasher = @crc.Crc16Ccsds::new()
      hasher.update(input[:split])
      hasher.update(input[split:])
      assert_eq(hasher.finalize(), expected)
    }
    let bytewise = @crc.Crc16Ccsds::new()
    for byte in input {
      bytewise.update(Bytes::make(1, byte)[:])
    }
    assert_eq(bytewise.finalize(), expected)
  }
}

///|
test "incremental hashing survives irregular chunk boundaries" {
  let input = random_bytes(0xB7E151628AED2A6A, 4096)
  let expected = @crc.crc16_ccsds(input[:])
  let hasher = @crc.Crc16Ccsds::new()
  let rng = { state: 0x9E3779B97F4A7C15, }
  let mut pos = 0
  while pos < input.length() {
    let step = (rng.next() % 97).to_int() + 1
    let end = if pos + step < input.length() {
      pos + step
    } else {
      input.length()
    }
    hasher.update(input[pos:end])
    pos = end
  }
  assert_eq(pos, input.length())
  assert_eq(hasher.finalize(), expected)
}

///|
test "finalize keeps the state and reset restores the initial state" {
  let hasher = @crc.Crc16Ccsds::new()
  hasher.update(b"1234"[:])
  assert_eq(hasher.finalize(), @crc.crc16_ccsds(b"1234"[:]))
  hasher.update(b"56789"[:])
  assert_eq(hasher.finalize(), 0x29B1)
  hasher.reset()
  assert_eq(hasher.finalize(), 0xFFFF)
  hasher.update(b"123456789"[:])
  assert_eq(hasher.finalize(), 0x29B1)
}

///|
test "lookup table result equals bit-at-a-time reference" {
  for seed = 1; seed <= 50; seed = seed + 1 {
    let len = seed * 37 % 3000
    let data = random_bytes(seed.to_uint64() * 0x9E3779B97F4A7C15, len)
    assert_eq(@crc.crc16_ccsds(data[:]), crc16_bitwise(data[:]))
  }
}

///|
test "append_fecf and check_fecf round trip" {
  let body = random_bytes(0x13198A2E03707344, 1113)
  let frame = @crc.append_fecf(body)
  assert_eq(frame.length(), 1115)
  assert_true(frame[:1113].equal_to_bytes(body))
  assert_true(@crc.check_fecf(frame[:]))
  // Second, equivalent check from 132.0-B-3 section 4.1.6.3: the CRC of the
  // whole frame including its FECF is zero when no error was detected.
  assert_eq(@crc.crc16_ccsds(frame[:]), 0x0000)
}

///|
test "every single-bit error in a frame is detected" {
  let frame = @crc.append_fecf(b"\x12\x32\x10\x20\x18\x00\xA5")
  let len = frame.length()
  for i = 0; i < len; i = i + 1 {
    for bit = 0; bit < 8; bit = bit + 1 {
      let corrupted = frame.to_array()
      corrupted[i] = corrupted[i] ^ (1 << bit).to_byte()
      assert_false(@crc.check_fecf(Bytes::from_array(corrupted)[:]))
    }
  }
}

///|
test "check_fecf rejects frames that protect no data" {
  assert_false(@crc.check_fecf(b""[:]))
  assert_false(@crc.check_fecf(b"\x00"[:]))
  assert_false(@crc.check_fecf(b"\xFF\xFF"[:]))
  assert_true(@crc.check_fecf(@crc.append_fecf(b"\x00")[:]))
}

///|
/// xorshift64* (Vigna), so every test run sees the same "random" data.
priv struct Rng {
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
fn random_bytes(seed : UInt64, len : Int32) -> Bytes {
  let rng = { state: seed, }
  Bytes::from_array(Array::makei(len, fn(_) { rng.next().to_byte() }))
}

///|
/// Reference implementation that processes one bit at a time, following the
/// shift register description in 132.0-B-3 section 4.1.6.2.
fn crc16_bitwise(data : BytesView) -> UInt16 {
  let mut crc : UInt16 = 0xFFFF
  for byte in data {
    crc = crc ^ (byte.to_uint16() << 8)
    for _ in 0..<8 {
      crc = if (crc & 0x8000) != 0 { (crc << 1) ^ 0x1021 } else { crc << 1 }
    }
  }
  crc
}

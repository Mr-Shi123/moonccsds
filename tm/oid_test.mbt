// Copyright 2026 Mr-Shi123
// SPDX-License-Identifier: Apache-2.0

///|
test "the sequence starts with the octets annex D gives" {
  let sequence = @tm.OidSequence::new()
  assert_eq(
    sequence.take(20),
    b"\xFF\xFF\xFF\xFF\x6D\xB6\xD8\x61\x45\x1F\x11\xF1\x97\x16\x72\x3C\xBE\x7E\x00\xB1",
  )
  // The octets that follow, computed a second time with an independent
  // script.
  assert_eq(
    sequence.take(28),
    b"\xDE\x90\xB2\x62\x10\x7A\xF8\x34\x94\xCE\xE3\x32\x3F\x03\x54\xBE\xF5\xC1\x52\x8C\x9B\xB9\xED\x35\xFD\xBC\x23\xD9",
  )
}

///|
test "fill writes the same octets piece by piece" {
  let buf = FixedArray::make(1000, b'\x00')
  let sequence = @tm.OidSequence::new()
  let mut position = 0
  for count in [1, 7, 0, 13, 100, 250, 64, 565] {
    sequence.fill(buf, offset=position, count~)
    position = position + count
  }
  assert_eq(position, 1000)
  assert_eq(Bytes::from_array(buf), @tm.OidSequence::new().take(1000))
  // Filling nothing advances nothing.
  sequence.fill(buf, offset=0, count=0)
  assert_eq(buf[0], b'\xFF')
  assert_eq(sequence.take(1), b"\x76")
  // Octets 1000 to 1015 of the sequence, from the same script.
  assert_eq(
    @tm.OidSequence::new().take(1016)[1000:].to_owned(),
    b"\x76\xB9\xDD\x02\x1A\x67\xC7\x39\x6A\x94\x35\x74\x23\x01\x31\x20",
  )
  // The whole of a frame's data field fits one buffer.
  let frame = FixedArray::make(1024, b'\x00')
  @tm.OidSequence::new().fill(frame, offset=6, count=1016)
  assert_eq(
    Bytes::from_array(frame)[6:6 + 1016].to_owned(),
    @tm.OidSequence::new().take(1016),
  )
}

///|
test "matches advances only on a match" {
  let sequence = @tm.OidSequence::new()
  let first = @tm.OidSequence::new().take(11)
  assert_true(sequence.matches(first[:]))
  assert_eq(sequence.take(9), b"\xF1\x97\x16\x72\x3C\xBE\x7E\x00\xB1")
  // A mismatch leaves the sequence where it was.
  assert_false(sequence.matches(b"\x00\x00"[:]))
  assert_false(sequence.matches(b"\xDE\x90\xB3\x62"[:]))
  assert_true(sequence.matches(b"\xDE\x90\xB2\x62"[:]))
  assert_true(sequence.matches(b"\x10\x7A\xF8"[:]))
  // Empty data matches and advances nothing.
  assert_true(sequence.matches(b""[:]))
  assert_eq(sequence.take(1), b"\x34")
  // Octets that are right except for the last one do not match.
  assert_false(sequence.matches(b"\x94\xCE\x00"[:]))
  assert_true(sequence.matches(b"\x94\xCE\xE3"[:]))
  // Two sequences started alike run alike.
  assert_true(@tm.OidSequence::new().matches(first[:]))
}

///|
test "a frame's worth of octets does not repeat the start" {
  // The register has a period of 2^31 - 1 bits, far more than a frame; the
  // first sixteen octets come once in 2040.
  let long = @tm.OidSequence::new().take(2040)
  let mut found = 0
  for i in 0..<2025 {
    if long[i:i + 16] == long[0:16] {
      found = found + 1
    }
  }
  assert_eq(found, 1)
}

///|
test "OID frames in a row carry the sequence without a gap" {
  // A frame of 1024 octets with an operational control field and a frame
  // error control field has a data field of 1012 octets.
  let header = @tm.TmFrameHeader::new(
    scid=0x123,
    vcid=1,
    first_header_pointer=@tm.FHP_OID,
    ocf_flag=true,
  )
  let config = frame_config(1024)
  let sender = @tm.OidSequence::new()
  let receiver = @tm.OidSequence::new()
  for _ in 0..<3 {
    let wire = @tm.build_tm_frame(
      header~,
      data_field=sender.take(1012),
      config~,
      ocf=b"\x00\x00\x00\x00",
    )
    let frame = @tm.TmFrame::parse(wire[:], config~)
    assert_true(frame.is_oid())
    assert_eq(frame.data_field().length(), 1012)
    // The receiver compares each data field and follows the sequence.
    assert_true(receiver.matches(frame.data_field()))
  }
  // An idle frame that is not filled with the sequence does not match.
  let other = @tm.build_tm_frame(
    header~,
    data_field=Bytes::make(1012, b'\x00'),
    config~,
    ocf=b"\x00\x00\x00\x00",
  )
  assert_false(
    receiver.matches(@tm.TmFrame::parse(other[:], config~).data_field()),
  )
  // Both sequences have used the same number of octets.
  assert_eq(sender.take(4), receiver.take(4))
}

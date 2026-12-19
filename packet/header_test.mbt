// Copyright 2026 Mr-Shi123
// SPDX-License-Identifier: Apache-2.0

///|
test "hand-computed header decodes and re-encodes" {
  // Telemetry packet, no secondary header, APID 1, unsegmented, sequence
  // count 0, one octet of data: derived by hand from 133.0-B-2 section 4.1.3.
  let wire = b"\x00\x01\xC0\x00\x00\x00"
  let header = @packet.PacketPrimaryHeader::decode(wire[:])
  assert_eq(header.version, 0)
  assert_eq(header.packet_type, @packet.PacketType::Telemetry)
  assert_false(header.secondary_header_flag)
  assert_eq(header.apid, 1)
  assert_eq(header.sequence_flags, @packet.SequenceFlags::Unsegmented)
  assert_eq(header.sequence_count, 0)
  assert_eq(header.data_length, 0)
  assert_eq(header.total_length(), 7)
  assert_eq(header.encode(), wire)
}

///|
test "every field decodes from its bits and survives a round trip" {
  // Version 5, telecommand, secondary header, APID 0x5A5, last segment,
  // sequence count 0x3A5A, data length 0xB6B5. Confirmed byte for byte against
  // the Python reference implementation (spacepackets 0.32.0).
  let wire = b"\xBD\xA5\xBA\x5A\xB6\xB5"
  let header = @packet.PacketPrimaryHeader::decode(wire[:])
  assert_eq(header.version, 5)
  assert_eq(header.packet_type, @packet.PacketType::Telecommand)
  assert_true(header.secondary_header_flag)
  assert_eq(header.apid, 0x5A5)
  assert_eq(header.sequence_flags, @packet.SequenceFlags::Last)
  assert_eq(header.sequence_count, 0x3A5A)
  assert_eq(header.data_length, 0xB6B5)
  assert_eq(header.total_length(), 0xB6BC)
  assert_eq(header.encode(), wire)
  assert_eq(@packet.PacketPrimaryHeader::decode(header.encode()[:]), header)
}

///|
test "largest field values decode and encode" {
  let header = @packet.PacketPrimaryHeader::new(
    apid=0x7FE,
    data_length=0xFFFF,
    sequence_count=0x3FFF,
    packet_type=Telecommand,
    sequence_flags=Last,
    secondary_header_flag=true,
    version=7,
  )
  let wire = b"\xFF\xFE\xBF\xFF\xFF\xFF"
  assert_eq(header.encode(), wire)
  assert_eq(@packet.PacketPrimaryHeader::decode(wire[:]), header)
  assert_eq(header.total_length(), 65542)
  assert_eq(@packet.MAX_PACKET_LENGTH, 65542)
}

///|
test "decode rejects buffers shorter than a header" {
  let wire = b"\x00\x01\xC0\x00\x00\x00"
  for len = 0; len < 6; len = len + 1 {
    expect_too_short(
      () => ignore(@packet.PacketPrimaryHeader::decode(wire[:len])),
      6,
      len,
    )
  }
  expect_too_short(
    () => ignore(@packet.PacketPrimaryHeader::decode(wire[:], offset=1)),
    6,
    5,
  )

  // A negative offset is reported against the whole buffer.
  expect_too_short(
    () => ignore(@packet.PacketPrimaryHeader::decode(wire[:], offset=-1)),
    6,
    6,
  )
  expect_too_short(
    () => ignore(@packet.PacketPrimaryHeader::decode(wire[:], offset=100)),
    6,
    0,
  )
}

///|
test "decode honours the offset" {
  let stream = b"\xFF\xFF\x00\x2A\xC0\x07\x00\x03\xFF\xFF"[:]
  let header = @packet.PacketPrimaryHeader::decode(stream, offset=2)
  assert_eq(header.apid, 0x2A)
  assert_eq(header.sequence_count, 7)
  assert_eq(header.data_length, 3)
  assert_eq(header.total_length(), 10)
}

///|
test "new rejects every field that does not fit its bit width" {
  expect_out_of_range(
    () => ignore(@packet.PacketPrimaryHeader::new(apid=-1)),
    "apid",
    -1,
    0x7FF,
  )
  expect_out_of_range(
    () => ignore(@packet.PacketPrimaryHeader::new(apid=0x800)),
    "apid",
    0x800,
    0x7FF,
  )
  expect_out_of_range(
    () => ignore(@packet.PacketPrimaryHeader::new(apid=0, version=-1)),
    "version",
    -1,
    7,
  )
  expect_out_of_range(
    () => ignore(@packet.PacketPrimaryHeader::new(apid=0, version=8)),
    "version",
    8,
    7,
  )
  expect_out_of_range(
    () => ignore(@packet.PacketPrimaryHeader::new(apid=0, sequence_count=-1)),
    "sequence_count",
    -1,
    16383,
  )
  expect_out_of_range(
    () => {
      ignore(@packet.PacketPrimaryHeader::new(apid=0, sequence_count=0x4000))
    },
    "sequence_count",
    0x4000,
    16383,
  )
  expect_out_of_range(
    () => ignore(@packet.PacketPrimaryHeader::new(apid=0, data_length=-1)),
    "data_length",
    -1,
    65535,
  )
  expect_out_of_range(
    () => ignore(@packet.PacketPrimaryHeader::new(apid=0, data_length=0x10000)),
    "data_length",
    0x10000,
    65535,
  )
}

///|
test "encode_to writes at the requested offset and checks the buffer size" {
  let header = @packet.PacketPrimaryHeader::new(apid=0x2A, sequence_count=7)
  let buf = FixedArray::make(10, b'\xFF')
  header.encode_to(buf, offset=2)
  assert_eq(Bytes::from_array(buf), b"\xFF\xFF\x00\x2A\xC0\x07\x00\x00\xFF\xFF")
  let small = FixedArray::make(5, b'\x00')
  expect_too_short(() => header.encode_to(small), 6, 5)
  expect_too_short(() => header.encode_to(buf, offset=6), 6, 4)
}

///|
test "enum conversions are the inverse of each other" {
  for bit = 0; bit < 2; bit = bit + 1 {
    assert_eq(@packet.PacketType::from_bit(bit).to_bit(), bit)
  }
  for bits = 0; bits < 4; bits = bits + 1 {
    assert_eq(@packet.SequenceFlags::from_bits(bits).to_bits(), bits)
  }
  assert_eq(@packet.PacketType::Telecommand.to_string(), "telecommand")
  assert_eq(@packet.SequenceFlags::Unsegmented.to_string(), "unsegmented")
}

///|
test "header prints every field on one line" {
  let header = @packet.PacketPrimaryHeader::new(
    apid=0x2A,
    sequence_count=7,
    data_length=3,
  )
  assert_eq(
    header.to_string(),
    "pvn=0 type=telemetry secondary_header=false apid=42 flags=unsegmented sequence_count=7 data_length=3 total=10",
  )
}

///|
/// Runs `f`, which must raise `TooShort` with exactly these octet counts.
fn expect_too_short(
  f : () -> Unit raise @packet.PacketError,
  needed : Int32,
  available : Int32,
) -> Unit raise {
  try f() catch {
    @packet.PacketError::TooShort(needed=got_needed, available=got_available) => {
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
/// Runs `f`, which must raise `FieldOutOfRange` naming `field` and `value`.
fn expect_out_of_range(
  f : () -> Unit raise @packet.PacketError,
  field : String,
  value : Int32,
  max : Int32,
) -> Unit raise {
  try f() catch {
    @packet.PacketError::FieldOutOfRange(
      field=got_field,
      value=got_value,
      min=got_min,
      max=got_max,
    ) => {
      assert_eq(got_field, field)
      assert_eq(got_value, value)
      assert_eq(got_min, 0)
      assert_eq(got_max, max)
    }
    other => fail("expected FieldOutOfRange, got: \{other}")
  } noraise {
    _ => fail("expected FieldOutOfRange for \{field} = \{value}")
  }
}

// Copyright 2026 Mr-Shi123
// SPDX-License-Identifier: Apache-2.0

///|
test "parse reads a packet and reports how many octets it occupies" {
  let stream = b"\x00\x01\xC0\x00\x00\x00\x00\xDE\xAD\xBE\xEF"
  let (packet, consumed) = @packet.parse_packet(stream[:])
  assert_eq(consumed, 7)
  assert_eq(packet.total_length(), 7)
  assert_eq(packet.header.apid, 1)
  assert_false(packet.is_idle())
  assert_eq(packet.as_bytes().to_owned(), b"\x00\x01\xC0\x00\x00\x00\x00")
  assert_eq(packet.data_field().to_owned(), b"\x00")
  assert_eq(packet.user_data().map(x => x.to_owned()), Some(b"\x00"))
}

///|
test "parse rejects every truncated prefix" {
  let header = @packet.PacketPrimaryHeader::new(apid=5, sequence_count=9)
  let wire = @packet.build_packet(header~, user_data=b"\x01\x02\x03\x04\x05")
  assert_eq(wire.length(), 11)
  for len = 0; len < wire.length(); len = len + 1 {
    expect_too_short(
      () => ignore(@packet.parse_packet(wire[:len])),
      if len < 6 {
        6
      } else {
        11
      },
      len,
    )
  }
  let (packet, consumed) = @packet.parse_packet(wire[:])
  assert_eq(consumed, 11)
  assert_eq(packet.to_bytes(), wire)
  // A packet followed by more data is unaffected by that data.
  let padded = wire + b"\xFF\xFF\xFF"
  let (again, consumed_again) = @packet.parse_packet(padded[:])
  assert_eq(consumed_again, 11)
  assert_eq(again.to_bytes(), wire)
}

///|
test "parse accepts only the configured packet versions" {
  let header = @packet.PacketPrimaryHeader::new(apid=5, version=1)
  let wire = @packet.build_packet(header~, user_data=b"\x00")
  expect_error(
    () => ignore(@packet.parse_packet(wire[:])),
    "packet: unsupported version 1",
  )
  let options = @packet.PacketOptions::new(valid_versions=[0, 1])
  let (_, consumed) = @packet.parse_packet(wire[:], options~)
  assert_eq(consumed, 7)
}

///|
test "parse enforces the maximum packet length" {
  let header = @packet.PacketPrimaryHeader::new(apid=5)
  let wire = @packet.build_packet(header~, user_data=b"0123456789")
  let exact = @packet.PacketOptions::new(max_packet_length=16)
  let (packet, _) = @packet.parse_packet(wire[:], options=exact)
  assert_eq(packet.total_length(), 16)
  let strict = @packet.PacketOptions::new(max_packet_length=15)
  expect_error(
    () => ignore(@packet.parse_packet(wire[:], options=strict)),
    "packet: length 16 exceeds the maximum of 15",
  )
}

///|
test "parse walks a stream of concatenated packets from any offset" {
  let first = @packet.build_packet(
    header=@packet.PacketPrimaryHeader::new(apid=1),
    user_data=b"\x01\x02\x03",
  )
  let second_header = @packet.PacketPrimaryHeader::new(
    apid=2,
    packet_type=Telecommand,
    secondary_header_flag=true,
  )
  let second = @packet.build_packet(
    header=second_header,
    secondary_header=b"\xAA\xBB",
  )
  let third = @packet.build_packet(
    header=@packet.PacketPrimaryHeader::new(apid=3),
    user_data=b"tail",
  )
  let stream = b"\xFF\xFF" + first + second + third
  let packets : Array[@packet.PacketRef] = []
  let mut offset = 2
  for expected in [first, second, third] {
    let (packet, consumed) = @packet.parse_packet(stream[:], offset~)
    assert_eq(consumed, expected.length())
    assert_eq(packet.to_bytes(), expected)
    packets.push(packet)
    offset = offset + consumed
  }
  assert_eq(offset, stream.length())
  assert_eq(packets[1].header.apid, 2)
  assert_eq(packets[1].data_field().to_owned(), b"\xAA\xBB")
  expect_too_short(() => ignore(@packet.parse_packet(stream[:], offset~)), 6, 0)
}

///|
test "views slice the data field without copying" {
  let secondary = b"\x1E\x00\x00\x30\x39\x80\x00"
  let header = @packet.PacketPrimaryHeader::new(
    apid=0x42,
    secondary_header_flag=true,
  )
  let wire = @packet.build_packet(
    header~,
    secondary_header=secondary,
    user_data=b"hello",
  )
  let (packet, _) = @packet.parse_packet(wire[:])
  assert_eq(packet.data_field().to_owned(), secondary + b"hello")
  assert_eq(
    packet.user_data().map(x => x.to_owned()),
    Some(secondary + b"hello"),
  )
  assert_eq(
    packet.user_data(secondary_header_len=7).map(x => x.to_owned()),
    Some(b"hello"),
  )
  assert_eq(
    packet.user_data(secondary_header_len=12).map(x => x.to_owned()),
    Some(b""),
  )
  assert_eq(packet.user_data(secondary_header_len=13), None)
  assert_eq(packet.user_data(secondary_header_len=-1), None)
}

///|
test "only APID 0x7FF is the idle packet" {
  let last_normal = @packet.build_packet(
    header=@packet.PacketPrimaryHeader::new(apid=0x7FE),
    user_data=b"\x00",
  )
  let (last_normal_packet, _) = @packet.parse_packet(last_normal[:])
  assert_false(last_normal_packet.is_idle())
  let idle = @packet.build_packet(
    header=@packet.PacketPrimaryHeader::new(apid=0x7FF),
    user_data=b"\x00\x00\x00",
  )
  let (idle_packet, _) = @packet.parse_packet(idle[:])
  assert_true(idle_packet.is_idle())
  assert_eq(idle_packet.header.apid, @packet.APID_IDLE)
  let flagged = @packet.PacketPrimaryHeader::new(
    apid=0x7FF,
    secondary_header_flag=true,
  )
  expect_error(
    () => ignore(@packet.build_packet(header=flagged, user_data=b"\x00")),
    "packet: an idle packet carries no secondary header",
  )
  let idle_header = @packet.PacketPrimaryHeader::new(apid=0x7FF)
  expect_error(
    () => {
      ignore(@packet.build_packet(header=idle_header, secondary_header=b"\x00"))
    },
    "packet: an idle packet carries no secondary header",
  )
}

///|
test "build rejects a secondary header that disagrees with the flag" {
  let plain = @packet.PacketPrimaryHeader::new(apid=7)
  let flagged = @packet.PacketPrimaryHeader::new(
    apid=7,
    secondary_header_flag=true,
  )
  expect_error(
    () => ignore(@packet.build_packet(header=flagged, user_data=b"\x00")),
    "packet: secondary header flag is true but a secondary header is absent",
  )
  expect_error(
    () => {
      ignore(
        @packet.build_packet(
          header=plain,
          secondary_header=b"\x00",
          user_data=b"\x00",
        ),
      )
    },
    "packet: secondary header flag is false but a secondary header is supplied",
  )
  expect_error(
    () => ignore(@packet.build_packet(header=plain)),
    "packet: the data field must hold at least one octet",
  )
  // A secondary header alone is a valid data field, and the builder fills in
  // the data length whatever the header passed in said.
  let with_secondary = @packet.build_packet(
    header=flagged,
    secondary_header=b"\x00\x01",
  )
  assert_eq(with_secondary.length(), 8)
  assert_eq(with_secondary[4], b'\x00')
  assert_eq(with_secondary[5], b'\x01')
}

///|
test "build enforces the maximum packet length" {
  let header = @packet.PacketPrimaryHeader::new(apid=7)
  let options = @packet.PacketOptions::new(max_packet_length=8)
  let exact = @packet.build_packet(header~, user_data=b"\x00\x00", options~)
  assert_eq(exact.length(), 8)
  expect_error(
    () => {
      ignore(@packet.build_packet(header~, user_data=b"\x00\x00\x00", options~))
    },
    "packet: length 9 exceeds the maximum of 8",
  )
}

///|
test "a mission limit cannot widen the 16-bit packet length field" {
  let options = @packet.PacketOptions::new(max_packet_length=65543)
  let header = @packet.PacketPrimaryHeader::new(apid=7)
  let payload = Bytes::make(65536, b'x')
  let wire = @packet.build_packet(header~, user_data=payload, options~)
  let (parsed, size) = @packet.parse_packet(wire[:])
  assert_eq(size, 65542)
  assert_eq(parsed.header.data_length, 65535)
  expect_error(
    () => {
      ignore(@packet.build_packet(header~, user_data=payload + b"x", options~))
    },
    "packet: length 65543 exceeds the maximum of 65542",
  )
}

///|
test "built packets parse back byte for byte" {
  let rng = { state: 0x13198A2E03707344, }
  for _ in 0..<500 {
    let flagged = rng.next() % 2 == 0
    let secondary_length = if flagged {
      (rng.next() % 40).to_int() + 1
    } else {
      0
    }
    let user_length = (rng.next() % 600).to_int()
    let header = @packet.PacketPrimaryHeader::new(
      apid=(rng.next() % 0x7FF).to_int(),
      data_length=(rng.next() % 65536).to_int(),
      sequence_count=(rng.next() % 16384).to_int(),
      packet_type=@packet.PacketType::from_bit((rng.next() % 2).to_int()),
      sequence_flags=@packet.SequenceFlags::from_bits((rng.next() % 4).to_int()),
      secondary_header_flag=flagged,
    )
    let secondary = random_bytes(rng, secondary_length)
    let user = random_bytes(rng, user_length)
    let wire = @packet.build_packet(
      header~,
      secondary_header=secondary,
      user_data=user,
    )
    let (packet, consumed) = @packet.parse_packet(wire[:])
    assert_eq(consumed, wire.length())
    assert_eq(packet.to_bytes(), wire)
    // The builder derives the data length and leaves every other field alone.
    let expected = @packet.PacketPrimaryHeader::new(
      apid=header.apid,
      data_length=secondary_length + user_length - 1,
      sequence_count=header.sequence_count,
      packet_type=header.packet_type,
      sequence_flags=header.sequence_flags,
      secondary_header_flag=header.secondary_header_flag,
      version=header.version,
    )
    assert_eq(packet.header, expected)
    assert_eq(packet.data_field().to_owned(), secondary + user)
    assert_eq(
      packet
      .user_data(secondary_header_len=secondary_length)
      .map(x => x.to_owned()),
      Some(user),
    )
  }
}

///|
test "packet prints its header and size on one line" {
  let header = @packet.PacketPrimaryHeader::new(apid=0x2A, sequence_count=7)
  let wire = @packet.build_packet(header~, user_data=b"hi!")
  let (packet, _) = @packet.parse_packet(wire[:])
  assert_eq(
    packet.to_string(),
    "space packet of 9 octets: pvn=0 type=telemetry secondary_header=false apid=42 flags=unsegmented sequence_count=7 data_length=2 total=9 idle=false",
  )
}

///|
/// Runs `f`, which must fail with exactly this message.
fn expect_error(
  f : () -> Unit raise @packet.PacketError,
  message : String,
) -> Unit raise {
  try f() catch {
    err => assert_eq(err.to_string(), message)
  } noraise {
    _ => fail("expected error \"\{message}\", but the call succeeded")
  }
}

///|
/// xorshift64* (Vigna), so every test run sees the same "random" packets.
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

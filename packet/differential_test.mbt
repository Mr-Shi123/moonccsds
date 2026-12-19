// Copyright 2026 Mr-Shi123
// SPDX-License-Identifier: Apache-2.0

///|
test "header decoding agrees with spacepackets 0.32.0 on 1000 headers" {
  assert_eq(spacepacket_header_vectors.length(), 1000)
  for vector in spacepacket_header_vectors {
    let (
      wire,
      version,
      packet_type,
      sec,
      apid,
      flags,
      sequence_count,
      data_length,
    ) = vector
    let header = @packet.PacketPrimaryHeader::decode(wire[:])
    assert_eq(header.version, version)
    assert_eq(header.packet_type, @packet.PacketType::from_bit(packet_type))
    assert_eq(header.secondary_header_flag, sec == 1)
    assert_eq(header.apid, apid)
    assert_eq(header.sequence_flags, @packet.SequenceFlags::from_bits(flags))
    assert_eq(header.sequence_count, sequence_count)
    assert_eq(header.data_length, data_length)
    assert_eq(header.total_length(), 7 + data_length)
    assert_eq(header.is_idle(), apid == @packet.APID_IDLE)
  }
}

///|
test "header encoding is byte-identical to spacepackets 0.32.0 on 1000 headers" {
  for vector in spacepacket_header_vectors {
    let (_, version, packet_type, sec, apid, flags, sequence_count, data_length) = vector
    let header = @packet.PacketPrimaryHeader::new(
      apid~,
      data_length~,
      sequence_count~,
      packet_type=@packet.PacketType::from_bit(packet_type),
      sequence_flags=@packet.SequenceFlags::from_bits(flags),
      secondary_header_flag=sec == 1,
      version~,
    )
    assert_eq(header.encode(), vector.0)
  }
}

///|
test "packet parsing agrees with spacepackets 0.32.0 on 200 packets" {
  assert_eq(spacepacket_packet_vectors.length(), 200)
  let options = @packet.PacketOptions::new(valid_versions=[
    0, 1, 2, 3, 4, 5, 6, 7,
  ])
  for vector in spacepacket_packet_vectors {
    let (
      wire,
      version,
      packet_type,
      sec,
      apid,
      flags,
      sequence_count,
      secondary_length,
    ) = vector
    let (packet, consumed) = @packet.parse_packet(wire[:], options~)
    assert_eq(consumed, wire.length())
    let expected = @packet.PacketPrimaryHeader::new(
      apid~,
      data_length=wire.length() - 7,
      sequence_count~,
      packet_type=@packet.PacketType::from_bit(packet_type),
      sequence_flags=@packet.SequenceFlags::from_bits(flags),
      secondary_header_flag=sec == 1,
      version~,
    )
    assert_eq(packet.header, expected)
    let data_field = packet.data_field().to_owned()
    // The rebuilt packet is byte-identical to the reference implementation's.
    assert_eq(
      @packet.build_packet(
        header=expected,
        secondary_header=data_field[:secondary_length].to_owned(),
        user_data=data_field[secondary_length:].to_owned(),
        options~,
      ),
      wire,
    )
  }
}

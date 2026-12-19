// Copyright 2026 Mr-Shi123
// SPDX-License-Identifier: Apache-2.0

///|
test "dump lists the octets and the header fields of a packet" {
  let header = @packet.PacketPrimaryHeader::new(
    apid=0x42,
    sequence_count=7,
    secondary_header_flag=true,
  )
  let wire = @packet.build_packet(
    header~,
    secondary_header=b"\x1E\x00\x00\x30\x39\x80\x00",
    user_data=b"\x10\x20\x30",
  )
  let (packet, _) = @packet.parse_packet(wire[:])
  let expected =
    #|space packet, 16 octets, not idle
    #|  08 42 c0 07 00 09 1e 00
    #|  00 30 39 80 00 10 20 30
    #|  version             0
    #|  packet type         telemetry
    #|  secondary header    present
    #|  apid                66 (0x42)
    #|  sequence flags      unsegmented
    #|  sequence count      7
    #|  data length         9
    #|  packet length       16
    #|  data field          10 octets
  // A `#|` literal has no newline after its last line, and neither does `dump`,
  // so that `println` adds exactly one.
  assert_eq(packet.dump(), expected)
  assert_false(packet.dump().has_suffix("\n"))
}

///|
test "dump of a header shows its six octets" {
  let header = @packet.PacketPrimaryHeader::new(apid=1, data_length=0)
  let expected =
    #|packet primary header, 6 octets
    #|  00 01 c0 00 00 00
    #|  version             0
    #|  packet type         telemetry
    #|  secondary header    absent
    #|  apid                1 (0x1)
    #|  sequence flags      unsegmented
    #|  sequence count      0
    #|  data length         0
    #|  packet length       7
  assert_eq(header.dump(), expected)
}

///|
test "dump marks an idle packet and breaks the octets by eight" {
  let header = @packet.PacketPrimaryHeader::new(apid=0x7FF)
  let wire = @packet.build_packet(
    header~,
    user_data=b"\x00\x01\x02\x03\x04\x05\x06\x07\x08\x09\x0A",
  )
  let (packet, _) = @packet.parse_packet(wire[:])
  let expected =
    #|space packet, 17 octets, idle
    #|  07 ff c0 00 00 0a 00 01
    #|  02 03 04 05 06 07 08 09
    #|  0a
    #|  version             0
    #|  packet type         telemetry
    #|  secondary header    absent
    #|  apid                2047 (0x7ff)
    #|  sequence flags      unsegmented
    #|  sequence count      0
    #|  data length         10
    #|  packet length       17
    #|  data field          11 octets
  assert_eq(packet.dump(), expected)
}

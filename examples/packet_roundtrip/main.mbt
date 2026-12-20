// Copyright 2026 Mr-Shi123
// SPDX-License-Identifier: Apache-2.0

///|
/// Builds one telemetry packet the way an on-board application would, then
/// parses it back the way a ground station would.
///
/// Run with: moon run examples/packet_roundtrip
fn main {
  // Application process 0x42 sends a packet whose secondary header carries a
  // time code, followed by three octets of user data.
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
  println("built  \{wire.length()} octets")
  println("       \{@hex.encode(wire)}")

  // The ground station parses the first packet of a downlink buffer.
  let (packet, consumed) = @packet.parse_packet(wire[:])
  println("parsed \{consumed} octets")
  println("       \{packet}")
  println("data field      \{@hex.encode(packet.data_field())}")
  // The secondary header is mission specific; here it is a seven-octet CUC
  // time code, so the user data starts after seven octets.
  let user_data = packet.user_data(secondary_header_len=7).unwrap()
  println("user data field \{@hex.encode(user_data)}")

  // The P-field inside the time code says how to read it.
  let (stamp, _) = @timecode.CucTime::decode(packet.data_field()[:7])
  println("time stamp      \{stamp}")
}

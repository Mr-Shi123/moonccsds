// Copyright 2026 Mr-Shi123
// SPDX-License-Identifier: Apache-2.0

///|
/// What a handler was given.
struct Sink {
  apids : Array[Int32]
  payloads : Array[Bytes]
}

///|
fn new_sink() -> Sink {
  { apids: [], payloads: [], }
}

///|
fn Sink::record(
  self : Sink,
  packet : @packet.PacketRef,
  user_data : BytesView,
) -> Unit {
  self.apids.push(packet.header.apid)
  self.payloads.push(user_data.to_owned())
}

///|
/// A telemetry packet with the given fields; an empty `secondary` means none.
fn packet_of(
  apid : Int32,
  count : Int32,
  flags : @packet.SequenceFlags,
  secondary : Bytes,
  user : Bytes,
) -> Bytes raise {
  let header = @packet.PacketPrimaryHeader::new(
    apid~,
    sequence_count=count,
    sequence_flags=flags,
    secondary_header_flag=secondary.length() > 0,
  )
  @packet.build_packet(header~, secondary_header=secondary, user_data=user)
}

///|
test "packets reach the handler of their APID with the user data cut out" {
  let router = @packet.PacketRouter::new()
  let science = new_sink()
  let housekeeping = new_sink()
  router.on_apid(apid=0x42, secondary_header_len=4, handler=(packet, user_data) => {
    science.record(packet, user_data)
  })
  router.on_apid(apid=7, handler=(packet, user_data) => {
    housekeeping.record(packet, user_data)
  })
  let with_secondary = packet_of(
    0x42,
    1,
    @packet.SequenceFlags::Unsegmented,
    b"\x1E\x00\x00\x30",
    b"\xAA\xBB",
  )
  let plain = packet_of(
    7,
    2,
    @packet.SequenceFlags::Unsegmented,
    b"",
    b"\x01\x02\x03",
  )
  let (packet, _) = @packet.parse_packet(with_secondary[:])
  assert_true(router.route(packet~))
  let (packet, _) = @packet.parse_packet(plain[:])
  assert_true(router.route(packet~))
  assert_eq(science.apids, [0x42])
  assert_eq(science.payloads, [b"\xAA\xBB"])
  assert_eq(housekeeping.apids, [7])
  assert_eq(housekeeping.payloads, [b"\x01\x02\x03"])
}

///|
test "without a secondary header length the handler gets the whole data field" {
  let router = @packet.PacketRouter::new()
  let sink = new_sink()
  router.on_apid(apid=0x42, handler=(packet, user_data) => {
    sink.record(packet, user_data)
  })
  let wire = packet_of(
    0x42,
    0,
    @packet.SequenceFlags::Unsegmented,
    b"\x1E\x00\x00\x30",
    b"\xAA",
  )
  let (packet, _) = @packet.parse_packet(wire[:])
  assert_true(router.route(packet~))
  assert_eq(sink.payloads, [b"\x1E\x00\x00\x30\xAA"])
}

///|
test "packets of an unregistered APID go to the default handler or are dropped" {
  let router = @packet.PacketRouter::new()
  let fallback = new_sink()
  let wire = packet_of(
    9,
    0,
    @packet.SequenceFlags::Unsegmented,
    b"\x1E\x00\x00\x30",
    b"\xAA",
  )
  let (packet, _) = @packet.parse_packet(wire[:])
  // No handler at all: dropped without an error.
  assert_false(router.route(packet~))
  router.on_unregistered(handler=(packet, user_data) => {
    fallback.record(packet, user_data)
  })
  assert_true(router.route(packet~))
  assert_eq(fallback.apids, [9])
  // The default handler knows no secondary header length.
  assert_eq(fallback.payloads, [b"\x1E\x00\x00\x30\xAA"])
  // A registered APID does not go to the default handler.
  let own = new_sink()
  router.on_apid(apid=9, secondary_header_len=4, handler=(packet, user_data) => {
    own.record(packet, user_data)
  })
  assert_true(router.route(packet~))
  assert_eq(fallback.apids, [9])
  assert_eq(own.payloads, [b"\xAA"])
}

///|
test "registering an APID again replaces its handler and length" {
  let router = @packet.PacketRouter::new()
  let first = new_sink()
  let second = new_sink()
  router.on_apid(apid=1, handler=(packet, user_data) => {
    first.record(packet, user_data)
  })
  router.on_apid(apid=1, secondary_header_len=2, handler=(packet, user_data) => {
    second.record(packet, user_data)
  })
  let wire = packet_of(
    1,
    0,
    @packet.SequenceFlags::Unsegmented,
    b"\x00\x01",
    b"\xFF",
  )
  let (packet, _) = @packet.parse_packet(wire[:])
  assert_true(router.route(packet~))
  assert_eq(first.apids, [])
  assert_eq(second.payloads, [b"\xFF"])
}

///|
test "a secondary header longer than the data field is an error" {
  let router = @packet.PacketRouter::new()
  let sink = new_sink()
  router.on_apid(apid=3, secondary_header_len=8, handler=(packet, user_data) => {
    sink.record(packet, user_data)
  })
  let wire = packet_of(
    3,
    0,
    @packet.SequenceFlags::Unsegmented,
    b"\x00\x00\x00\x00",
    b"\x55",
  )
  let (packet, _) = @packet.parse_packet(wire[:])
  expect_error(
    () => ignore(router.route(packet~)),
    "packet: the secondary header of 8 octets does not fit in the data field of 5 octets",
  )
  assert_eq(sink.apids, [])
  // The registered length itself is bounded.
  expect_error(
    () => {
      ignore(
        router.on_apid(apid=4, secondary_header_len=-1, handler=(_, _) => ()),
      )
    },
    "packet: secondary_header_len is -1, allowed range is 0 to 65536",
  )
  expect_error(
    () => ignore(router.on_apid(apid=2048, handler=(_, _) => ())),
    "packet: apid is 2048, allowed range is 0 to 2047",
  )
  expect_error(
    () => ignore(router.on_apid(apid=-1, handler=(_, _) => ())),
    "packet: apid is -1, allowed range is 0 to 2047",
  )
}

///|
test "a packet stream runs through the router, the tracker and the reassembler" {
  let router = @packet.PacketRouter::new()
  let tracker = @packet.SequenceTracker::new()
  let reassembler = @packet.SegmentReassembler::new()
  let delivered : Array[Bytes] = []
  let events : Array[String] = []
  let housekeeping : Array[Int32] = []
  router.on_apid(apid=0x42, secondary_header_len=4, handler=(packet, user_data) => {
    events.push(tracker.observe(packet.header.sequence_count).to_string())
    for
      event in reassembler.observe(
        flags=packet.header.sequence_flags,
        sequence_count=packet.header.sequence_count,
        data=user_data,
      ) {
      match event {
        @packet.ReassemblyEvent::Completed(data) => delivered.push(data)
        @packet.ReassemblyEvent::ReassemblyAborted(reason) =>
          events.push(reason.to_string())
      }
    }
  })
  router.on_apid(apid=7, handler=(packet, _) => {
    housekeeping.push(packet.header.sequence_count)
  })
  // APID 0x42 sends one unit of user data in three segments whose counts run
  // across the wrap, with housekeeping and an idle packet in between.
  let science = b"\x00\x00\x30\x39"
  let stream = packet_of(
      0x42,
      16383,
      @packet.SequenceFlags::First,
      science,
      b"ab",
    ) +
    packet_of(0x42, 0, @packet.SequenceFlags::Continuation, science, b"cd") +
    packet_of(7, 5, @packet.SequenceFlags::Unsegmented, b"", b"\x01") +
    packet_of(0x42, 1, @packet.SequenceFlags::Last, science, b"ef") +
    packet_of(0x7FF, 0, @packet.SequenceFlags::Unsegmented, b"", b"\xFF\xFF") +
    packet_of(7, 6, @packet.SequenceFlags::Unsegmented, b"", b"\x02")
  let mut offset = 0
  while offset < stream.length() {
    let (packet, consumed) = @packet.parse_packet(stream[:], offset~)
    if !packet.is_idle() {
      assert_true(router.route(packet~))
    }
    offset = offset + consumed
  }
  assert_eq(offset, stream.length())
  assert_eq(delivered, [b"abcdef"])
  assert_eq(events, ["in order", "wrapped", "in order"])
  assert_eq(housekeeping, [5, 6])
}

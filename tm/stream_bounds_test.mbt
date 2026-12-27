// Copyright 2026 Mr-Shi123
// SPDX-License-Identifier: Apache-2.0

///|
test "a pointer outside eleven bits discards the field and the packet in progress" {
  let extractor = @tm.PacketExtractor::new()
  let packet = telepacket(apid=7, count=5)
  let field = Bytes::make(4096, b'\x00')
  for fhp in [-1, 2048, 0x7FFFFFFF] {
    ignore(extractor.push_data_field(packet[:7], fhp=0))
    let events = extractor.push_data_field(field[:], fhp~)
    assert_eq(events.length(), 2)
    match events[0] {
      InvalidFirstHeaderPointer(fhp=actual, data_length=4096) =>
        assert_eq(actual, fhp)
      other => fail("expected invalid pointer, got \{other}")
    }
    assert_true(events[1] is PacketAbandoned(received=7, expected=Some(11)))
    assert_eq(extractor.partial_length(), 0)
    assert_eq(packets_from(extractor, packet, fhp=0), [packet])
  }
}

///|
test "only configured virtual channels have extractors" {
  let acceptor = @tm.FrameAcceptor::new(config=frame_config(21)).with_master_channel(
    scid=1,
    vcids=[7],
  )
  let receiver = @tm.TmReceiver::new(acceptor~).with_extraction()
  assert_true(receiver.extractor(1, 7) is Some(_))
  for vcid in [0, -1, 8, 0x7FFFFFFF] {
    assert_true(receiver.extractor(1, vcid) is None)
  }
  assert_true(receiver.extractor(-1, 7) is None)
}

///|
test "a packet version disabled during reception is refused at completion" {
  let versions = [0, 1]
  let extractor = @tm.PacketExtractor::new(
    options=@packet.PacketOptions::new(valid_versions=versions),
  )
  let packet = versioned(version=1, apid=17, count=4)
  ignore(extractor.push_data_field(packet[:8], fhp=0))
  ignore(versions.pop())
  let next = telepacket(apid=42, count=1)
  let events = extractor.push_data_field(
    (packet[8:].to_owned() + next)[:],
    fhp=2,
  )
  assert_eq(events.length(), 2)
  assert_true(events[0] is UnsupportedPacketVersion(version=1, length=10))
  assert_true(events[1] is Packet(..))
  assert_eq(extractor.stats().apids, [{ apid: 42, packets: 1L, }])
  assert_eq(extractor.partial_length(), 0)
}

///|
test "the packet buffer limit also applies to skipped versions and long continuations" {
  let extractor = @tm.PacketExtractor::new(
    options=@packet.PacketOptions::new(max_packet_length=16),
    deliver_incomplete=true,
  )
  let too_long = versioned(version=1, apid=1, count=110)
  let rejected = extractor.push_data_field(too_long[:100], fhp=0)
  assert_true(rejected[0] is PacketTooLong(length=116, max=16))
  assert_eq(extractor.partial_length(), 0)
  let packet = telepacket(apid=42, count=10)
  for before in [4, 7] {
    ignore(extractor.push_data_field(packet[:before], fhp=0))
    let tail = packet[before:].to_owned() + Bytes::make(1000000, b'\xFF')
    let events = extractor.push_data_field(tail[:], fhp=@tm.FHP_NO_START)
    assert_eq(events.length(), 3)
    assert_true(events[0] is InconsistentFirstHeaderPointer(..))
    match events[2] {
      IncompletePacket(octets~) => assert_eq(octets, packet[:before].to_owned())
      other => fail("expected incomplete packet, got \{other}")
    }
    assert_eq(extractor.partial_length(), 0)
  }
}

///|
test "explicit master count overrides wrap without changing the internal count" {
  let framer = plain_framer()
  let config = frame_config(21)
  let idle = parsed(framer.idle_frame(master_count=256), config~)
  assert_eq(idle.header.master_channel_frame_count, 0)
  let packet = telepacket(apid=7, count=24)
  let frames = framer.push_packet(packet[:], master_count=-1)
  assert_eq(parsed(frames[0], config~).header.master_channel_frame_count, 255)
  assert_eq(parsed(frames[1], config~).header.master_channel_frame_count, 0)
  let last = parsed(framer.finish(master_count=0x7FFFFFFF)[0], config~)
  assert_eq(last.header.master_channel_frame_count, 255)
  assert_eq(framer.master_count(), 0)
}

///|
test "a custom frame length is usable only when every packet start fits the pointer" {
  // 2055 octets minus the primary header and FECF leave 2047 octets.
  // Offset 2046 is reserved for an OID frame.
  let channel = @tm.TmPhysicalChannel::new(
    frame_length=2055,
    max_frame_length=4096,
  )
  let config = @tm.TmFrameConfig::new(channel~)
  try @tm.TmFramer::new(config~, scid=2, vcid=0) catch {
    FieldOutOfRange(value=2047, min=1, max=2046, ..) => ()
    other => fail("expected a data field length error, got \{other}")
  } noraise {
    _ => fail("accepted a layout with a reserved packet start")
  }
  // Adding an OCF shortens the data field enough to use this channel.
  let framer = @tm.TmFramer::new(config~, scid=2, vcid=0, ocf=b"ABCD")
  assert_eq(parsed(framer.idle_frame(), config~).data_field().length(), 2043)
  // The exact limit permits a packet to start in the last octet.
  let channel = @tm.TmPhysicalChannel::new(
    frame_length=2054,
    max_frame_length=4096,
  )
  let config = @tm.TmFrameConfig::new(channel~)
  let framer = @tm.TmFramer::new(config~, scid=2, vcid=0)
  let long = telepacket(apid=7, count=4085)
  let short = telepacket(apid=8, count=1)
  let frames = framer.push_packet(long[:]) + framer.push_packet(short[:])
  assert_eq(pointers(frames, config~), [0, 2045])
}

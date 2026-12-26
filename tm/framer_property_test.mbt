// Copyright 2026 Mr-Shi123
// SPDX-License-Identifier: Apache-2.0

///|
/// A space packet of `length` octets whose header fields and data are random
/// apart from the version, which is 0, and the APID.
fn random_packet(
  rng : Rng,
  apid~ : Int32,
  length~ : Int32,
) -> Bytes raise @packet.PacketError {
  let idle = apid == @packet.APID_IDLE
  let has_secondary = !idle && (rng.next() & 1UL) == 1UL
  let header = @packet.PacketPrimaryHeader::new(
    apid~,
    data_length=length - @packet.PACKET_HEADER_LENGTH - 1,
    sequence_count=(rng.next() % 0x4000).to_int(),
    packet_type=@packet.PacketType::from_bit((rng.next() & 1).to_int()),
    sequence_flags=@packet.SequenceFlags::from_bits((rng.next() % 4).to_int()),
    secondary_header_flag=has_secondary,
  )
  let secondary = if has_secondary {
    random_bytes(rng, 1 + (rng.next() % 4).to_int())
  } else {
    b""
  }
  @packet.build_packet(
    header~,
    secondary_header=secondary,
    user_data=random_bytes(
      rng,
      length - @packet.PACKET_HEADER_LENGTH - secondary.length(),
    ),
  )
}

///|
/// The frame lengths the streams are framed with: those of the plan, the
/// longest frame there is, and short ones whose data fields hold a few
/// octets.
let frame_lengths : Array[Int32] = [1115, 1024, 256, 100, 21, 2048, 16]

///|
/// A stream of packets framed by a `TmFramer`.
struct Stream {
  /// The parameters of its channel.
  config : @tm.TmFrameConfig
  /// Its frames, those of `finish` included.
  frames : Array[Bytes]
  /// The packets that are not idle packets, and where each of them begins in
  /// the stream of octets.
  sent : Array[Bytes]
  starts : Array[Int32]
  /// Octets of the stream, idle packets included.
  octets : Int32
  /// Octets of the data field of a frame.
  data_field : Int32
}

///|
/// A random stream of 1 to `most_packets` packets of 7 to `longest_packet`
/// octets, on a channel taken at random, with an idle frame between two
/// packets now and then when asked for.
fn random_stream(
  rng : Rng,
  most_packets~ : Int32,
  longest_packet~ : Int32,
  with_idle_frames~ : Bool = false,
) -> Stream raise Error {
  let frame_length = frame_lengths[(rng.next() %
    frame_lengths.length().to_uint64()).to_int()]
  let has_fecf = (rng.next() & 1UL) == 1UL
  let config = frame_config(frame_length, has_fecf~)
  // A secondary header, an operational control field, both, or neither.
  let extra = (rng.next() % 4).to_int()
  let secondary = if extra == 1 || extra == 2 {
    1 + (rng.next() % 8).to_int()
  } else {
    0
  }
  let with_ocf = extra == 2 || extra == 3
  let data_field = frame_length -
    6 -
    (if secondary > 0 { 1 + secondary } else { 0 }) -
    (if with_ocf { 4 } else { 0 }) -
    (if has_fecf { 2 } else { 0 })
  if data_field < 1 || (data_field < 7 && (rng.next() & 3UL) != 0UL) {
    // A data field too short for a packet now and then, not most of the
    // time: other parameters, then.
    return random_stream(rng, most_packets~, longest_packet~, with_idle_frames~)
  }
  let framer = @tm.TmFramer::new(
    config~,
    scid=0x123,
    vcid=0,
    fill=(rng.next() & 0xFF).to_byte(),
    secondary_header=random_bytes(rng, secondary),
    ocf=if with_ocf { random_bytes(rng, 4) } else { b"" },
  )
  let count = 1 + (rng.next() % most_packets.to_uint64()).to_int()
  let sent : Array[Bytes] = []
  let starts : Array[Int32] = []
  let frames : Array[Bytes] = []
  let mut octets = 0
  for _ in 0..<count {
    let apid = (rng.next() % 0x800).to_int()
    let length = 7 + (rng.next() % (longest_packet - 6).to_uint64()).to_int()
    let packet = random_packet(rng, apid~, length~)
    frames.append(pushed(framer, packet))
    if apid != @packet.APID_IDLE {
      sent.push(packet)
      starts.push(octets)
    }
    octets = octets + length
    if with_idle_frames && rng.next() % 5 == 0 {
      frames.push(framer.idle_frame())
    }
  }
  frames.append(framer.finish())
  { config, frames, sent, starts, octets, data_field, }
}

///|
test "packets framed and extracted again come out as they went in, over 1000 streams" {
  let rng = { state: 0x243F6A8885A308D3, }
  let mut streams = 0
  let mut packets = 0
  let mut framed = 0
  while streams < 1000 {
    let stream = random_stream(
      rng,
      most_packets=30,
      longest_packet=2000,
      with_idle_frames=true,
    )
    let extractor = @tm.PacketExtractor::new()
    let got : Array[Bytes] = []
    for i in 0..<stream.frames.length() {
      let frame = @tm.TmFrame::parse(stream.frames[i][:], config=stream.config)
      assert_eq(frame.header.scid, 0x123)
      assert_eq(frame.header.vcid, 0)
      assert_eq(frame.header.vc_frame_count, i & 0xFF)
      assert_eq(frame.header.master_channel_frame_count, i & 0xFF)
      assert_eq(frame.check_fecf(), true)
      let fhp = frame.header.first_header_pointer
      assert_true(fhp < frame.data_field().length() || fhp >= 0x7FE)
      for event in extractor.push_data_field(frame.data_field(), fhp~) {
        match event {
          Packet(packet~) => {
            assert_eq(packet.to_bytes().length(), packet.total_length())
            got.push(packet.to_bytes())
          }
          IdlePackets(..) => ()
          other => fail("stream \{streams}, frame \{i}: \{other}")
        }
      }
    }
    assert_eq(got, stream.sent)
    // What may be left is an idle packet that was cut short at the end.
    assert_true(extractor.partial_length() < 7)
    streams = streams + 1
    packets = packets + stream.sent.length()
    framed = framed + stream.frames.length()
  }
  assert_true(packets > 10000)
  assert_true(framed > 10000)
}

///|
/// The frames of the stream that were cut because they were full, before the
/// frames `finish` padded: the stream of octets fills one after the other.
fn full_frames(stream : Stream) -> Int32 {
  stream.octets / stream.data_field
}

///|
/// The packets of the stream that a receiver gets when the frames `dropped`
/// go missing: those that do not lie in any of them. A packet lies in a frame
/// when it covers one of its octets; the frames of the end of the stream
/// always arrive.
fn packets_kept(stream : Stream, dropped~ : Array[Int32]) -> Array[Bytes] {
  let last_full = full_frames(stream) - 1
  let kept : Array[Bytes] = []
  for i in 0..<stream.sent.length() {
    let packet = stream.sent[i]
    let start = stream.starts[i]
    let first = start / stream.data_field
    let last = (start + packet.length() - 1) / stream.data_field
    let mut lost = false
    if last_full >= 0 {
      for frame in first..<=last.min(last_full) {
        if dropped.contains(frame) {
          lost = true
        }
      }
    }
    if !lost {
      kept.push(packet)
    }
  }
  kept
}

///|
/// One to three of the full frames of the stream, to go missing.
fn dropped_frames(rng : Rng, stream : Stream) -> Array[Int32] {
  let dropped : Array[Int32] = []
  let full = full_frames(stream)
  if full < 2 {
    return dropped
  }
  let count = 1 + (rng.next() % 3).to_int()
  for _ in 0..<count {
    let index = (rng.next() % full.to_uint64()).to_int()
    if !dropped.contains(index) {
      dropped.push(index)
    }
  }
  dropped
}

///|
test "frames lost on the way lose their packets and no others, over 400 streams" {
  let rng = { state: 0x13198A2E03707344, }
  let mut streams = 0
  let mut lost = 0
  while streams < 400 {
    let stream = random_stream(rng, most_packets=30, longest_packet=2000)
    let dropped = dropped_frames(rng, stream)
    let extractor = @tm.PacketExtractor::new()
    let got : Array[Bytes] = []
    let mut after_loss = false
    for i in 0..<stream.frames.length() {
      if dropped.contains(i) {
        after_loss = true
        continue
      }
      if after_loss {
        ignore(extractor.on_frame_loss())
        after_loss = false
      }
      let frame = @tm.TmFrame::parse(stream.frames[i][:], config=stream.config)
      for
        event in extractor.push_data_field(
          frame.data_field(),
          fhp=frame.header.first_header_pointer,
        ) {
        match event {
          Packet(packet~) => got.push(packet.to_bytes())
          _ => ()
        }
      }
    }
    let kept = packets_kept(stream, dropped~)
    assert_eq(got, kept)
    lost = lost + (stream.sent.length() - kept.length())
    streams = streams + 1
  }
  assert_true(lost > 200)
}

///|
test "through the receiver, frames lost on the way lose their packets and no others, over 300 streams" {
  let rng = { state: 0x0774_5D41_226B_8C32, }
  let mut streams = 0
  let mut lost = 0
  while streams < 300 {
    let stream = random_stream(rng, most_packets=20, longest_packet=2000)
    let dropped = dropped_frames(rng, stream)
    let acceptor = @tm.FrameAcceptor::new(config=stream.config).with_master_channel(
      scid=0x123,
      vcids=[0],
    )
    let receiver = @tm.TmReceiver::new(acceptor~).with_extraction()
    let got : Array[Bytes] = []
    for i in 0..<stream.frames.length() {
      if dropped.contains(i) {
        continue
      }
      for event in receiver.push_frame(stream.frames[i][:]) {
        match event {
          Extraction(event=Packet(packet~), ..) => got.push(packet.to_bytes())
          FrameRejected(..) => fail("stream \{streams}, frame \{i}: \{event}")
          _ => ()
        }
      }
    }
    let kept = packets_kept(stream, dropped~)
    assert_eq(got, kept)
    lost = lost + (stream.sent.length() - kept.length())
    let stats = receiver.stats().master_channels[0].virtual_channels[0]
    assert_eq(stats.extraction.unwrap().packets, got.length().to_int64())
    streams = streams + 1
  }
  assert_true(lost > 100)
}

///|
test "random data fields never upset the extractor, nor random octets the framer" {
  let rng = { state: 0xA4093822299F31D0, }
  let extractor = @tm.PacketExtractor::new(deliver_incomplete=true)
  let framer = plain_framer()
  let mut packets = 0
  let mut taken = 0
  let mut built = 0
  for _ in 0..<20000 {
    match (rng.next() % 16).to_int() {
      0 => ignore(extractor.on_frame_loss())
      1 => ignore(extractor.finish())
      2 => extractor.reset()
      _ =>
        if (rng.next() & 3UL) == 0UL {
          // A packet now and then, and otherwise whatever octets.
          let octets = if (rng.next() & 1UL) == 1UL {
            random_packet(
              rng,
              apid=(rng.next() % 0x800).to_int(),
              length=7 + (rng.next() % 300).to_int(),
            )
          } else {
            random_bytes(rng, (rng.next() % 2000).to_int())
          }
          let frames = try framer.push_packet(octets[:]) catch {
            _ => []
          } noraise {
            frames => {
              taken = taken + 1
              frames
            }
          }
          for frame in frames {
            let parsed_frame = @tm.TmFrame::parse(
              frame[:],
              config=full_channel(),
            )
            assert_eq(parsed_frame.check_fecf(), true)
            built = built + 1
          }
        } else {
          let data = random_bytes(rng, (rng.next() % 60).to_int())
          let fhp = match (rng.next() % 5).to_int() {
            0 => 0x7FE
            1 => 0x7FF
            2 => (rng.next() % 0x7FE).to_int()
            3 => data.length()
            _ => data.length() + 1 + (rng.next() % 8).to_int()
          }
          for event in extractor.push_data_field(data[:], fhp~) {
            match event {
              Packet(packet~) => {
                packets = packets + 1
                assert_eq(packet.to_bytes().length(), packet.total_length())
                assert_eq(packet.header.version, 0)
                assert_false(packet.is_idle())
              }
              PacketAbandoned(received~, ..) => assert_true(received <= 65542)
              IncompletePacket(octets~) => assert_true(octets.length() <= 65542)
              _ => ()
            }
          }
        }
    }
    assert_true(extractor.partial_length() <= 65542)
  }
  assert_eq(extractor.stats().packets, packets.to_int64())
  assert_true(taken > 500)
  assert_true(built > 100)
}

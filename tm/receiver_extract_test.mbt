// Copyright 2026 Mr-Shi123
// SPDX-License-Identifier: Apache-2.0

///|
/// A receiver that knows the frames of the plain framer and extracts the
/// packets of every virtual channel.
fn extracting(
  deliver_incomplete~ : Bool = false,
) -> @tm.TmReceiver raise @tm.TmFrameError {
  @tm.TmReceiver::new(acceptor=known_acceptor()).with_extraction(
    deliver_incomplete~,
  )
}

///|
/// What the extractors made of the frames, as text, one line per event.
fn extraction_text(events : Array[@tm.TmEvent]) -> String {
  let lines : Array[String] = []
  for event in events {
    match event {
      Extraction(scid~, vcid~, event~) =>
        lines.push("virtual channel \{vcid} of spacecraft \{scid}: \{event}")
      _ => ()
    }
  }
  lines.join("\n")
}

///|
/// Of what kind each event is.
fn outline(events : Array[@tm.TmEvent]) -> Array[String] {
  events.map(fn(event) {
    match event {
      FrameAccepted(..) => "accepted"
      FrameRejected(..) => "refused"
      FrameCount(..) => "count"
      SecondaryHeader(..) => "secondary header"
      Ocf(..) => "control field"
      OidFrame(..) => "oid frame"
      VcaSdu(..) => "vca_sdu"
      Extraction(..) => "extraction"
    }
  })
}

///|
/// The packets among the events, as octets.
fn packets_of(events : Array[@tm.TmEvent]) -> Array[Bytes] {
  let packets : Array[Bytes] = []
  for event in events {
    match event {
      Extraction(event=Packet(packet~), ..) => packets.push(packet.to_bytes())
      _ => ()
    }
  }
  packets
}

///|
/// Six frames of the plain framer: a packet of thirty octets over the first
/// three, then packets of 7, 7, 13, 7 and 9 octets, the last one ending in the
/// frame that `finish` pads. Gives the frames and the packets.
fn stream_of_six() -> (Array[Bytes], Array[Bytes]) raise Error {
  let framer = plain_framer()
  let long = telepacket(apid=5, count=24)
  let a = telepacket(apid=1, count=1)
  let b = telepacket(apid=2, count=1)
  let c = telepacket(apid=3, count=7)
  let d = telepacket(apid=4, count=1)
  let e = telepacket(apid=6, count=2)
  let frames = pushed(framer, long) +
    pushed(framer, a) +
    pushed(framer, b) +
    pushed(framer, c) +
    pushed(framer, d) +
    pushed(framer, e) +
    framer.finish()
  assert_eq(frames.length(), 6)
  (frames, [long, a, b, c, d, e])
}

///|
/// Gives a packet built by `build_packet` to the framer, which takes it.
fn pushed(framer : @tm.TmFramer, packet : Bytes) -> Array[Bytes] {
  framer.push_packet(packet[:]) catch {
    _ => abort("unreachable: the packet was built by build_packet")
  }
}

///|
test "the packets of a frame come out after the frame itself" {
  let receiver = extracting()
  let framer = plain_framer()
  let a = telepacket(apid=1, count=1)
  let b = telepacket(apid=2, count=3)
  let c = telepacket(apid=3, count=4)
  let d = telepacket(apid=4, count=1)
  let frames = framer.push_packet(a[:]) +
    framer.push_packet(b[:]) +
    framer.push_packet(c[:]) +
    framer.push_packet(d[:]) +
    framer.finish()
  assert_eq(frames.length(), 3)
  let first = receiver.push_frame(frames[0][:])
  assert_eq(outline(first), ["accepted", "extraction"])
  assert_eq(
    extraction_text(first),
    "virtual channel 0 of spacecraft 291: packet of 7 octets, apid 1",
  )
  let second = receiver.push_frame(frames[1][:])
  assert_eq(
    extraction_text(second),
    "virtual channel 0 of spacecraft 291: packet of 9 octets, apid 2\nvirtual channel 0 of spacecraft 291: packet of 10 octets, apid 3",
  )
  let third = receiver.push_frame(frames[2][:])
  assert_eq(
    extraction_text(third),
    "virtual channel 0 of spacecraft 291: packet of 7 octets, apid 4",
  )
  // The idle packet the last frame was filled out with is left incomplete,
  // and is not a packet to give up.
  assert_eq(receiver.finish().length(), 0)
  assert_eq(receiver.stats().master_channels[0].virtual_channels, [
    {
      vcid: 0,
      frames: 3L,
      first_count: 0,
      last_count: 2,
      extraction: Some({
        packets: 4L,
        idle_packets: 0L,
        abandoned_packets: 0L,
        apids: [
          { apid: 1, packets: 1L, },
          { apid: 2, packets: 1L, },
          { apid: 3, packets: 1L, },
          { apid: 4, packets: 1L, },
        ],
      }),
    },
  ])
}

///|
test "without extraction there is no packet event" {
  let receiver = @tm.TmReceiver::new(acceptor=known_acceptor())
  let framer = plain_framer()
  let a = telepacket(apid=1, count=1)
  let frames = framer.push_packet(a[:]) + framer.finish()
  assert_eq(outline(receiver.push_frame(frames[0][:])), ["accepted"])
  let stats = receiver.stats().master_channels[0].virtual_channels[0]
  assert_true(stats.extraction is None)
  assert_eq(receiver.finish().length(), 0)
}

///|
test "a frame that carries a VCA_SDU is not extracted, nor is an idle frame" {
  let receiver = extracting()
  let vca = frame(vcid=1, master_count=0, vc_count=5, sync=true)
  assert_eq(outline(receiver.push_frame(vca[:])), ["accepted", "vca_sdu"])
  // Another frame count, so that the idle frame is not taken for a repeat.
  let idle = plain_framer().idle_frame(master_count=1)
  let events = receiver.push_frame(idle[:])
  assert_eq(outline(events), ["accepted", "oid frame"])
  assert_eq(extraction_text(events), "")
}

///|
test "a lost frame gives the packet in progress up, and the packets after it come out" {
  for deliver_incomplete in [false, true] {
    let receiver = extracting(deliver_incomplete~)
    let (frames, packets) = stream_of_six()
    let a = packets[1]
    let b = packets[2]
    let c = packets[3]
    let d = packets[4]
    let e = packets[5]
    assert_eq(packets_of(receiver.push_frame(frames[0][:])), [])
    // The second frame went missing.
    let events = receiver.push_frame(frames[2][:])
    let kept = if deliver_incomplete { 4 } else { 3 }
    assert_eq(
      outline(events),
      ["count", "count", "accepted", ..Array::make(kept, "extraction")],
    )
    assert_eq(
      events[0].to_string(),
      "frame count of master channel of spacecraft 291: gap: expected 1, got 2, 1 lost",
    )
    assert_eq(
      events[1].to_string(),
      "frame count of virtual channel 0 of spacecraft 291: gap: expected 1, got 2, 1 lost",
    )
    let abandoned = if deliver_incomplete {
      "virtual channel 0 of spacecraft 291: packet given up after 13 of 30 octets\nvirtual channel 0 of spacecraft 291: incomplete packet of 13 octets\n"
    } else {
      "virtual channel 0 of spacecraft 291: packet given up after 13 of 30 octets\n"
    }
    assert_eq(
      extraction_text(events),
      abandoned +
      "virtual channel 0 of spacecraft 291: 4 octets skipped before the first packet that starts here\nvirtual channel 0 of spacecraft 291: packet of 7 octets, apid 1",
    )
    let delivered = [packets_of(events)] +
      [
        packets_of(receiver.push_frame(frames[3][:])),
        packets_of(receiver.push_frame(frames[4][:])),
        packets_of(receiver.push_frame(frames[5][:])),
      ]
    assert_eq(delivered, [[a], [b], [c, d], [e]])
    let stats = receiver.stats().master_channels[0].virtual_channels[0]
    assert_eq(stats.frames, 5L)
    assert_eq(stats.extraction.unwrap().packets, 5L)
    assert_eq(stats.extraction.unwrap().abandoned_packets, 1L)
    assert_eq(stats.extraction.unwrap().apids.map(entry => entry.apid), [
      1, 2, 3, 4, 6,
    ])
  }
}

///|
test "a frame that comes twice is extracted once" {
  let receiver = extracting()
  let framer = plain_framer()
  let a = telepacket(apid=1, count=1)
  let b = telepacket(apid=2, count=3)
  let frames = framer.push_packet(a[:]) +
    framer.push_packet(b[:]) +
    framer.finish()
  assert_eq(packets_of(receiver.push_frame(frames[0][:])), [a])
  let again = receiver.push_frame(frames[0][:])
  assert_eq(outline(again), ["count", "count", "accepted"])
  assert_eq(
    again[1].to_string(),
    "frame count of virtual channel 0 of spacecraft 291: duplicate",
  )
  assert_eq(extraction_text(again), "")
  // The packet in progress was left alone.
  assert_eq(packets_of(receiver.push_frame(frames[1][:])), [b])
  let stats = receiver.stats().master_channels[0].virtual_channels[0]
  // The frame that came twice was handed on twice.
  assert_eq(stats.frames, 3L)
  assert_eq(stats.extraction.unwrap().packets, 2L)
}

///|
test "a frame that comes late is not extracted, and the packet in progress is given up" {
  let receiver = extracting()
  let (frames, packets) = stream_of_six()
  let a = packets[1]
  let c = packets[3]
  let d = packets[4]
  let e = packets[5]
  assert_eq(packets_of(receiver.push_frame(frames[0][:])), [])
  // The third frame comes before the second.
  assert_eq(packets_of(receiver.push_frame(frames[2][:])), [a])
  let late = receiver.push_frame(frames[1][:])
  assert_eq(outline(late), ["count", "count", "accepted", "extraction"])
  assert_eq(
    late[1].to_string(),
    "frame count of virtual channel 0 of spacecraft 291: out of order",
  )
  assert_eq(
    extraction_text(late),
    "virtual channel 0 of spacecraft 291: packet given up after 2 octets, its header incomplete",
  )
  let rest = receiver.push_frame(frames[3][:]) +
    receiver.push_frame(frames[4][:]) +
    receiver.push_frame(frames[5][:])
  assert_eq(
    extraction_text(rest),
    [
      "virtual channel 0 of spacecraft 291: 5 octets skipped before the first packet that starts here",
      "virtual channel 0 of spacecraft 291: packet of 13 octets, apid 3", "virtual channel 0 of spacecraft 291: packet of 7 octets, apid 4",
      "virtual channel 0 of spacecraft 291: packet of 8 octets, apid 6",
    ].join("\n"),
  )
  // The long packet and b are lost; nothing damaged came out.
  assert_eq(packets_of(rest), [c, d, e])
  let stats = receiver.stats().master_channels[0].virtual_channels[0]
  assert_eq(stats.extraction.unwrap().apids.map(entry => entry.apid), [
    1, 3, 4, 6,
  ])
  assert_eq(stats.extraction.unwrap().abandoned_packets, 2L)
}

///|
test "a gap in the master channel frame count alone does not touch the packets" {
  let receiver = extracting()
  let framer = plain_framer()
  let a = telepacket(apid=1, count=1)
  let b = telepacket(apid=2, count=1)
  let long = telepacket(apid=9, count=14)
  let frames = framer.push_packet(a[:]) +
    framer.push_packet(b[:]) +
    framer.push_packet(long[:], master_count=5) +
    framer.finish(master_count=6)
  assert_eq(frames.length(), 3)
  assert_eq(packets_of(receiver.push_frame(frames[0][:])), [a])
  let second = receiver.push_frame(frames[1][:])
  assert_eq(outline(second), ["count", "accepted", "extraction"])
  assert_eq(
    second[0].to_string(),
    "frame count of master channel of spacecraft 291: gap: expected 1, got 5, 4 lost",
  )
  assert_eq(packets_of(second), [b])
  assert_eq(packets_of(receiver.push_frame(frames[2][:])), [long])
  let stats = receiver.stats().master_channels[0].virtual_channels[0]
  assert_eq(stats.extraction.unwrap().abandoned_packets, 0L)
  assert_eq(stats.extraction.unwrap().packets, 3L)
}

///|
test "when the sender starts its counter again, the packet in progress is given up" {
  let receiver = extracting()
  let first = plain_framer()
  let long = telepacket(apid=5, count=24)
  let a = telepacket(apid=1, count=1)
  let b = telepacket(apid=2, count=1)
  let c = telepacket(apid=3, count=7)
  let frames = first.push_packet(long[:]) +
    first.push_packet(a[:]) +
    first.push_packet(b[:]) +
    first.push_packet(c[:])
  assert_eq(frames.length(), 4)
  let got = frames.map(fn(frame) { packets_of(receiver.push_frame(frame[:])) })
  assert_eq(got, [[], [], [long, a], [b]])
  // The sender starts again, so the counts of the next frames are 0 and 1.
  let again = plain_framer()
  let g = telepacket(apid=6, count=1)
  let h = telepacket(apid=7, count=3)
  let i = telepacket(apid=8, count=1)
  let j = telepacket(apid=9, count=7)
  let restarted = again.push_packet(g[:]) +
    again.push_packet(h[:]) +
    again.push_packet(i[:]) +
    again.push_packet(j[:])
  assert_eq(restarted.length(), 2)
  let repeated = receiver.push_frame(restarted[0][:])
  assert_eq(outline(repeated), ["count", "count", "accepted"])
  assert_eq(
    repeated[1].to_string(),
    "frame count of virtual channel 0 of spacecraft 291: duplicate",
  )
  assert_eq(extraction_text(repeated), "")
  let events = receiver.push_frame(restarted[1][:])
  assert_eq(outline(events), [
    "count", "count", "accepted", "extraction", "extraction", "extraction",
  ])
  assert_eq(
    events[1].to_string(),
    "frame count of virtual channel 0 of spacecraft 291: resynchronised",
  )
  assert_eq(
    extraction_text(events),
    "virtual channel 0 of spacecraft 291: packet given up after 8 of 13 octets\nvirtual channel 0 of spacecraft 291: 3 octets skipped before the first packet that starts here\nvirtual channel 0 of spacecraft 291: packet of 7 octets, apid 8",
  )
}

///|
test "packets are extracted where asked for" {
  let plain = @tm.TmReceiver::new(acceptor=known_acceptor())
  assert_true(plain.extractor(0x123, 1) is None)
  let receiver = plain.with_vc_extraction(scid=0x123, vcid=1)
  assert_true(receiver.extractor(0x123, 1) is Some(_))
  assert_true(receiver.extractor(0x123, 0) is None)
  assert_true(receiver.extractor(0x345, 1) is None)
  // The receiver it was made from does not extract.
  assert_true(plain.extractor(0x123, 1) is None)
  let a = telepacket(apid=1, count=1)
  let framer_1 = plain_framer(vcid=1)
  let on_1 = framer_1.push_packet(a[:]) + framer_1.finish()
  let events = receiver.push_frame(on_1[0][:])
  assert_eq(outline(events), ["accepted", "extraction"])
  assert_eq(
    extraction_text(events),
    "virtual channel 1 of spacecraft 291: packet of 7 octets, apid 1",
  )
  // Another frame count, so that the frame is not taken for a repeat.
  let framer_0 = @tm.TmFramer::new(
    config=frame_config(21),
    scid=0x123,
    vcid=0,
    master_count=1,
  )
  let on_0 = framer_0.push_packet(a[:]) + framer_0.finish()
  assert_eq(outline(receiver.push_frame(on_0[0][:])), ["accepted"])
  assert_eq(receiver.stats().master_channels[0].virtual_channels, [
    { vcid: 0, frames: 1L, first_count: 0, last_count: 0, extraction: None, },
    {
      vcid: 1,
      frames: 1L,
      first_count: 0,
      last_count: 0,
      extraction: Some({
        packets: 1L,
        idle_packets: 0L,
        abandoned_packets: 0L,
        apids: [{ apid: 1, packets: 1L, }],
      }),
    },
  ])
  expect_error(
    () => ignore(plain.with_vc_extraction(scid=0x345, vcid=1)),
    "tm frame: spacecraft 837 is not one of the master channels of this physical channel",
  )
  expect_error(
    () => ignore(plain.with_vc_extraction(scid=0x123, vcid=2)),
    "tm frame: virtual channel 2 is not one spacecraft 291 uses",
  )
}

///|
/// An unsegmented telemetry packet of APID 8 with `count` as its sequence
/// count and `text` as its user data.
fn whole_packet(text : Bytes, count : Int32) -> Bytes {
  @packet.build_packet(
    header=@packet.PacketPrimaryHeader::new(apid=8, sequence_count=count),
    user_data=text,
  ) catch {
    _ => abort("unreachable: a packet of a valid header")
  }
}

///|
test "the packets go straight on to the router, the tracker and the reassembler" {
  let receiver = extracting()
  // Data fields of thirteen octets, which the packets run over.
  let framer = plain_framer()
  let first = @packet.build_packet(
    header=@packet.PacketPrimaryHeader::new(
      apid=7,
      sequence_count=10,
      sequence_flags=First,
    ),
    user_data=b"alpha-",
  )
  let last = @packet.build_packet(
    header=@packet.PacketPrimaryHeader::new(
      apid=7,
      sequence_count=11,
      sequence_flags=Last,
    ),
    user_data=b"beta",
  )
  let whole : Array[Bytes] = []
  for text in [b"one", b"two", b"three"] {
    whole.push(whole_packet(text, whole.length()))
  }
  let frames = framer.push_packet(first[:]) +
    framer.push_packet(whole[0][:]) +
    framer.push_packet(whole[1][:]) +
    framer.push_packet(last[:]) +
    framer.push_packet(whole[2][:]) +
    framer.finish()
  assert_eq(frames.length(), 5)
  let router = @packet.PacketRouter::new()
  let routed : Array[Int32] = []
  router.on_apid(apid=7, handler=fn(_, _) { routed.push(7) })
  router.on_apid(apid=8, handler=fn(_, _) { routed.push(8) })
  router.on_unregistered(handler=fn(_, _) { routed.push(-1) })
  let tracker_7 = @packet.SequenceTracker::new()
  let tracker_8 = @packet.SequenceTracker::new()
  let counts : Array[@packet.SequenceEvent] = []
  // One reassembler per APID, as the sequence count is per APID.
  let reassembler_7 = @packet.SegmentReassembler::new()
  let reassembler_8 = @packet.SegmentReassembler::new()
  let units : Array[Bytes] = []
  for frame in frames {
    for event in receiver.push_frame(frame[:]) {
      match event {
        Extraction(event=Packet(packet~), ..) => {
          ignore(router.route(packet~))
          let segmented = packet.header.apid == 7
          let tracker = if segmented { tracker_7 } else { tracker_8 }
          let reassembler = if segmented {
            reassembler_7
          } else {
            reassembler_8
          }
          counts.push(tracker.observe(packet.header.sequence_count))
          for
            result in reassembler.observe(
              flags=packet.header.sequence_flags,
              sequence_count=packet.header.sequence_count,
              data=packet.user_data().unwrap(),
            ) {
            match result {
              Completed(data) => units.push(data)
              aborted => fail("unexpected: \{aborted}")
            }
          }
        }
        _ => ()
      }
    }
  }
  assert_eq(routed, [7, 8, 8, 7, 8])
  assert_eq(counts, [InOrder, InOrder, InOrder, InOrder, InOrder])
  assert_eq(units, [b"one", b"two", b"alpha-beta", b"three"])
}

///|
test "the end of a stream gives up the packets in progress of every virtual channel" {
  let receiver = extracting(deliver_incomplete=true)
  let long = telepacket(apid=5, count=12)
  let framer_0 = plain_framer()
  let framer_1 = plain_framer(vcid=1)
  let on_0 = framer_0.push_packet(long[:])
  let on_1 = framer_1.push_packet(long[:])
  ignore(receiver.push_frame(on_0[0][:]))
  ignore(receiver.push_frame(on_1[0][:]))
  assert_eq(
    extraction_text(receiver.finish()),
    "virtual channel 0 of spacecraft 291: packet given up after 13 of 18 octets\nvirtual channel 0 of spacecraft 291: incomplete packet of 13 octets\nvirtual channel 1 of spacecraft 291: packet given up after 13 of 18 octets\nvirtual channel 1 of spacecraft 291: incomplete packet of 13 octets",
  )
  assert_eq(receiver.finish().length(), 0)
}

///|
test "the parts of a frame come out before its packets" {
  let framer = @tm.TmFramer::new(
    config=frame_config(21),
    scid=0x123,
    vcid=0,
    secondary_header=b"\xAA",
    ocf=b"\x00\x00\x00\x01",
  )
  let a = telepacket(apid=1, count=1)
  let frames = framer.push_packet(a[:])
  // Seven octets of data field: the packet fills it exactly.
  assert_eq(frames.length(), 1)
  let events = extracting().push_frame(frames[0][:])
  assert_eq(outline(events), [
    "accepted", "secondary header", "control field", "extraction",
  ])
  assert_eq(packets_of(events), [a])
}

///|
test "reset forgets the packets in progress and the statistics" {
  let receiver = extracting()
  let framer = plain_framer()
  let long = telepacket(apid=5, count=12)
  let a = telepacket(apid=1, count=1)
  let frames = pushed(framer, long) + pushed(framer, a) + framer.finish()
  assert_eq(frames.length(), 3)
  assert_eq(packets_of(receiver.push_frame(frames[0][:])), [])
  assert_eq(packets_of(receiver.push_frame(frames[1][:])), [long])
  assert_eq(packets_of(receiver.push_frame(frames[2][:])), [a])
  let stats = receiver.stats().master_channels[0].virtual_channels[0]
  assert_eq(stats.extraction.unwrap().packets, 2L)
  receiver.reset()
  assert_eq(receiver.finish().length(), 0)
  assert_eq(receiver.stats().master_channels, [])
}

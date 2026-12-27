// Copyright 2026 Mr-Shi123
// SPDX-License-Identifier: Apache-2.0

///|
/// Spacecraft 9 has two virtual channels, each with 14 octets of data per frame.
fn pipeline_receiver(
  has_fecf~ : Bool = true,
) -> @tm.TmReceiver raise @tm.TmFrameError {
  let channel = @tm.TmPhysicalChannel::new(
    frame_length=if has_fecf { 22 } else { 20 },
    has_fecf~,
  )
  let acceptor = @tm.FrameAcceptor::new(config=@tm.TmFrameConfig::new(channel~)).with_master_channel(
    scid=9,
    vcids=[0, 1],
  )
  @tm.TmReceiver::new(acceptor~)
}

///|
fn pipeline_packet(user_data : Bytes) -> Bytes raise @packet.PacketError {
  @packet.build_packet(
    header=@packet.PacketPrimaryHeader::new(apid=42),
    user_data~,
  )
}

///|
fn marked_frame(frame : Bytes) -> Bytes {
  b"\x1A\xCF\xFC\x1D" + frame
}

///|
/// Report the frame that completed each packet, the channel and the octets.
fn pipeline_packets(
  events : Array[@deframer.PipelineEvent],
) -> Array[(Int64?, Int32, Bytes)] {
  let packets = []
  for event in events {
    match event {
      Reception(offset~, event=Extraction(vcid~, event=Packet(packet~), ..)) =>
        packets.push((offset, vcid, packet.to_bytes()))
      _ => ()
    }
  }
  packets
}

///|
test "pipeline keeps packets across interleaved channels and noise between frames" {
  let receiver = pipeline_receiver().with_extraction()
  let config = receiver.acceptor.config
  let zero = @tm.TmFramer::new(config~, scid=9, vcid=0)
  let one = @tm.TmFramer::new(config~, scid=9, vcid=1)
  let long = pipeline_packet(b"abcdefghijklmno")
  let short = pipeline_packet(b"12345678")
  let first = zero.push_packet(long[:])[0]
  let middle = one.push_packet(short[:], master_count=1)[0]
  let last = zero.finish(master_count=2)[0]
  let data = b"xx" +
    marked_frame(first) +
    marked_frame(middle) +
    b"abc" +
    marked_frame(last)
  let pipe = @deframer.TmPipeline::new(
    config=@deframer.DeframerConfig::new(frame_length=22),
    receiver~,
  )
  let events : Array[@deframer.PipelineEvent] = []
  for i in 0..<data.length() {
    events.append(pipe.push(data[i:i + 1]))
  }
  events.append(pipe.finish())
  assert_true(events.get(0) is Some(Deframing(event=SyncAcquired)))
  let accepted : Array[(Int64?, Bytes)] = []
  let mut lost = 0
  let mut resumed = 0
  for event in events {
    match event {
      Reception(offset~, event=FrameAccepted(frame~)) =>
        accepted.push((offset, frame.to_bytes()))
      Deframing(event=SyncLost(..)) => lost = lost + 1
      Deframing(event=Resumed(skipped_bytes~, estimated_lost_frames~)) => {
        resumed = resumed + 1
        assert_eq(skipped_bytes, 3L)
        assert_eq(estimated_lost_frames, Some(0))
      }
      _ => ()
    }
  }
  assert_eq(accepted, [
    (Some(6L), first),
    (Some(32L), middle),
    (Some(61L), last),
  ])
  assert_eq((lost, resumed), (1, 1))
  assert_eq(pipeline_packets(events), [
    (Some(32L), 1, short),
    (Some(61L), 0, long),
  ])
  assert_eq(pipe.receiver.stats().accepted, 3L)
}

///|
test "pipeline agrees with tmref across chunk boundaries, even with a marker inside a packet" {
  // tools/tmref.py frame_stream and extract, seed 8. The second packet's
  // header straddles two frames and its data continues into a third.
  let data = marked_frame(
      b"\x12\x37\x00\x00\x98\x00\x01\x2A\x00\x01\xC0\x00\x00\x05ABCDEF\x00\x2A\x00\x01\x02\x03\xC8\x87",
    ) +
    marked_frame(
      b"\x12\x37\x01\x01\x9F\xFF\x01\x2A\xC0\x00\x00\x0D\x1A\xCF\xFC\x1D012345\x00\x01\x02\x03\xC0\xB8",
    ) +
    marked_frame(
      b"\x12\x37\x02\x02\x98\x04\x01\x2A6789\x00\x02\xC0\x00\x00\x03BLUE\x00\x01\x02\x03\x37\xB9",
    )
  let channel = @tm.TmPhysicalChannel::new(frame_length=28)
  let config = @tm.TmFrameConfig::new(channel~)
  let acceptor = @tm.FrameAcceptor::new(config~).with_master_channel(
    scid=0x123,
    vcids=[3],
  )
  for width in [1, 2, 3, 7, 1000] {
    let pipe = @deframer.TmPipeline::new(
      config=@deframer.DeframerConfig::new(frame_length=28, confirm_frames=2),
      receiver=@tm.TmReceiver::new(acceptor~).with_extraction(),
    )
    let events : Array[@deframer.PipelineEvent] = []
    for i = 0; i < data.length(); i = i + width {
      events.append(pipe.push(data[i:i + width]))
    }
    events.append(pipe.finish())
    assert_eq(events.length(), 13)
    for (start, offset) in [(1, 4L), (5, 36L), (8, 68L)] {
      assert_true(events[start] is Reception(event=FrameAccepted(..), ..))
      match events[start + 1] {
        Reception(offset=Some(at), event=SecondaryHeader(data~, ..)) => {
          assert_eq(at, offset)
          assert_eq(data.to_owned(), b"\x2A")
        }
        other => fail("expected secondary header, got \{other}")
      }
      match events[start + 2] {
        Reception(offset=Some(at), event=Ocf(report~, ..)) => {
          assert_eq(at, offset)
          assert_eq(report.raw().to_owned(), b"\x00\x01\x02\x03")
        }
        other => fail("expected OCF, got \{other}")
      }
    }
    assert_eq(pipeline_packets(events), [
      (Some(4L), 3, b"\x00\x01\xC0\x00\x00\x05ABCDEF"),
      (Some(68L), 3, b"\x00\x2A\xC0\x00\x00\x0D\x1A\xCF\xFC\x1D0123456789"),
      (Some(68L), 3, b"\x00\x02\xC0\x00\x00\x03BLUE"),
    ])
  }
}

///|
test "pipeline drops a bad CRC and lets the virtual channel gap retire the partial packet" {
  let receiver = pipeline_receiver().with_extraction()
  let framer = @tm.TmFramer::new(
    config=receiver.acceptor.config,
    scid=9,
    vcid=0,
  )
  let long = pipeline_packet(b"abcdefghijklmnopqrstuv")
  let short = pipeline_packet(b"12345678")
  let frames = framer.push_packet(long[:]) + framer.push_packet(short[:])
  let bad = frames[1].to_array()
  bad[6] = bad[6] ^ b'\x01'
  let data = marked_frame(frames[0]) +
    marked_frame(Bytes::from_array(bad)) +
    marked_frame(frames[2])
  let pipe = @deframer.TmPipeline::new(
    config=@deframer.DeframerConfig::new(frame_length=22),
    receiver~,
  )
  let events = pipe.push(data[:]) + pipe.finish()
  assert_true(events.any(e => e is Deframing(event=BadCrc(offset=30L))))
  assert_true(
    events.any(e => {
      e
      is Reception(
        offset=Some(56L),
        event=FrameCount(channel=Virtual(scid=9, vcid=0), event=Gap(lost=1, ..)),
      )
    }),
  )
  assert_true(
    events.any(e => {
      e
      is Reception(
        offset=Some(56L),
        event=Extraction(
          event=PacketAbandoned(received=14, expected=Some(28)),
          ..
        ),
      )
    }),
  )
  assert_eq(pipeline_packets(events), [(Some(56L), 0, short)])
  // The damaged frame never reached the receiver.
  assert_eq(receiver.stats().frames, 2L)
  assert_eq(receiver.stats().rejected, 0L)
}

///|
test "pipeline keeps receiver rejections distinct from synchronization failures" {
  let receiver = pipeline_receiver().with_extraction()
  let config = receiver.acceptor.config
  let wrong = @tm.TmFramer::new(config~, scid=10, vcid=0).idle_frame()
  let right = @tm.TmFramer::new(config~, scid=9, vcid=1).idle_frame()
  let pipe = @deframer.TmPipeline::new(
    config=@deframer.DeframerConfig::new(frame_length=22, confirm_frames=2),
    receiver~,
  )
  assert_eq(pipe.push(marked_frame(wrong)[:]).length(), 0)
  let events = pipe.push(marked_frame(right)[:])
  assert_eq(events.length(), 4)
  assert_true(events[0] is Deframing(event=SyncAcquired))
  assert_true(
    events[1]
    is Reception(
      offset=Some(4L),
      event=FrameRejected(reason=UnknownScid(scid=10)),
    ),
  )
  assert_true(events[2] is Reception(offset=Some(30L), event=FrameAccepted(..)))
  assert_true(
    events[3] is Reception(offset=Some(30L), event=OidFrame(scid=9, vcid=1)),
  )
  assert_eq(
    events[0].to_string(),
    @deframer.DeframerEvent::SyncAcquired.to_string(),
  )
  assert_true(events[1].to_string().has_prefix("at octet 4: rejected"))
  assert_eq(receiver.stats().rejected, 1L)
}

///|
test "pipeline preserves selective extraction on a raw channel without FECF" {
  let receiver = pipeline_receiver(has_fecf=false).with_vc_extraction(
    scid=9,
    vcid=1,
  )
  let config = receiver.acceptor.config
  let packet = pipeline_packet(b"12345678")
  let data = @tm.TmFramer::new(config~, scid=9, vcid=0).push_packet(packet[:])[0] +
    @tm.TmFramer::new(config~, scid=9, vcid=1).push_packet(
      packet[:],
      master_count=1,
    )[0]
  let pipe = @deframer.TmPipeline::new(
    config=@deframer.DeframerConfig::new(
      frame_length=20,
      has_fecf=false,
      mode=Raw,
    ),
    receiver~,
  )
  let events = pipe.push(data[:]) + pipe.finish()
  assert_eq(pipeline_packets(events), [(Some(20L), 1, packet)])
  assert_eq(receiver.stats().accepted, 2L)
}

///|
test "pipeline removes randomization from the frame before reception" {
  let receiver = pipeline_receiver().with_extraction()
  let framer = @tm.TmFramer::new(
    config=receiver.acceptor.config,
    scid=9,
    vcid=1,
  )
  let packet = pipeline_packet(b"12345678")
  let frame = framer.push_packet(packet[:])[0]
  let data = marked_frame(@deframer.derandomize(frame[:]))
  let pipe = @deframer.TmPipeline::new(
    config=@deframer.DeframerConfig::new(frame_length=22),
    receiver~,
    derandomize=true,
  )
  assert_eq(pipeline_packets(pipe.push(data[:])), [(Some(4L), 1, packet)])
}

///|
test "pipeline reports truncation before flushing incomplete packets once" {
  let receiver = pipeline_receiver().with_extraction(deliver_incomplete=true)
  let framer = @tm.TmFramer::new(
    config=receiver.acceptor.config,
    scid=9,
    vcid=0,
  )
  let packet = pipeline_packet(b"abcdefghijklmnopqrstuv")
  let frames = framer.push_packet(packet[:])
  let data = marked_frame(frames[0]) + marked_frame(frames[1])
  let pipe = @deframer.TmPipeline::new(
    config=@deframer.DeframerConfig::new(frame_length=22),
    receiver~,
  )
  ignore(pipe.push(data[:42]))
  let tail = pipe.finish()
  assert_eq(tail.length(), 3)
  assert_true(
    tail[0] is Deframing(event=Truncated(offset=26L, received=16, needed=26)),
  )
  assert_true(
    tail[1]
    is Reception(
      offset=None,
      event=Extraction(event=PacketAbandoned(received=14, ..), ..),
    ),
  )
  match tail[2] {
    Reception(
      offset=None,
      event=Extraction(event=IncompletePacket(octets~), ..),
    ) => assert_eq(octets, packet[:14].to_owned())
    _ => fail("missing incomplete packet at end of stream")
  }
  assert_true(tail[2].to_string().has_prefix("end of stream: "))
  assert_eq(pipe.finish().length(), 0)
}

///|
test "pipeline reset clears the partial frame, partial packet, offsets and counters" {
  let receiver = pipeline_receiver().with_extraction()
  let framer = @tm.TmFramer::new(
    config=receiver.acceptor.config,
    scid=9,
    vcid=0,
  )
  let packet = pipeline_packet(b"abcdefghijklmnopqrstuv")
  let frames = framer.push_packet(packet[:])
  let data = marked_frame(frames[0]) + marked_frame(frames[1])
  let pipe = @deframer.TmPipeline::new(
    config=@deframer.DeframerConfig::new(frame_length=22),
    receiver~,
  )
  ignore(pipe.push(data[:42]))
  assert_eq(receiver.stats().accepted, 1L)
  pipe.reset()
  assert_eq(receiver.stats().frames, 0L)
  assert_eq(receiver.extractor(9, 0).unwrap().partial_length(), 0)
  let events = pipe.push(data[:]) + pipe.finish()
  assert_true(events.get(0) is Some(Deframing(event=SyncAcquired)))
  assert_eq(pipeline_packets(events), [(Some(30L), 0, packet)])
}

///|
test "pipeline refuses mismatched frame lengths and FECF settings" {
  let receiver = pipeline_receiver()
  for
    config in [
      @deframer.DeframerConfig::new(frame_length=21),
      @deframer.DeframerConfig::new(frame_length=22, has_fecf=false),
    ] {
    try @deframer.TmPipeline::new(config~, receiver~) catch {
      ChannelMismatch(frame_length~, has_fecf~) => {
        assert_eq(frame_length, 22)
        assert_true(has_fecf)
      }
      other => fail("unexpected error \{other}")
    } noraise {
      _ => fail("accepted incompatible physical channel")
    }
  }
}

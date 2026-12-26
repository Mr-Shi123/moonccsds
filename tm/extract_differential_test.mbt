// Copyright 2026 Mr-Shi123
// SPDX-License-Identifier: Apache-2.0

///|
test "packets are extracted as the second implementation extracts them, from 200 streams" {
  // The vectors are streams of packets that the second implementation framed
  // in every way the standard allows, with the packets its own extractor gets
  // from the frames that arrive. The packet in progress is given up before
  // the first frame after one that went missing, as the receiver does.
  assert_eq(tm_extract_vectors.length(), 200)
  let mut streams = 0
  let mut frames = 0
  let mut packets = 0
  let mut oid_frames = 0
  let mut idle_frames = 0
  let mut lost_frames = 0
  for stream in 0..<tm_extract_vectors.length() {
    let vector = tm_extract_vectors[stream]
    let config = frame_config(vector.frame_length, has_fecf=vector.has_fecf)
    let extractor = @tm.PacketExtractor::new()
    let got : Array[Bytes] = []
    let mut after_loss = false
    for i in 0..<vector.frames.length() {
      let wire = vector.frames[i]
      if vector.lost.contains(i) {
        lost_frames = lost_frames + 1
        after_loss = true
        continue
      }
      if after_loss {
        ignore(extractor.on_frame_loss())
        after_loss = false
      }
      let frame = @tm.TmFrame::parse(wire[:], config~)
      assert_eq(frame.header.scid, 0x123)
      assert_eq(frame.header.vcid, vector.vcid)
      assert_eq(frame.check_fecf(), true)
      // The frame carries the secondary header and the operational control
      // field the vector says it does.
      if vector.secondary_header.length() > 0 {
        assert_true(frame.secondary_header() is Some(_))
        assert_eq(
          frame.secondary_header().unwrap().data_field().to_owned(),
          vector.secondary_header,
        )
      } else {
        assert_true(frame.secondary_header() is None)
      }
      if vector.ocf.length() > 0 {
        assert_eq(frame.ocf().unwrap().raw().to_owned(), vector.ocf)
      } else {
        assert_true(frame.ocf() is None)
      }
      if frame.header.first_header_pointer == 0x7FE {
        oid_frames = oid_frames + 1
      }
      if frame.header.first_header_pointer == 0x7FF {
        idle_frames = idle_frames + 1
      }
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
    if got != vector.packets {
      fail(
        "stream \{stream}: \{got.length()} packets extracted, where the second implementation gets \{vector.packets.length()}",
      )
    }
    streams = streams + 1
    frames = frames + vector.frames.length()
    packets = packets + got.length()
  }
  // Streams of every kind are among the vectors: OID frames, frames without
  // a packet that starts in them, and frames that went missing.
  assert_true(frames > 1200)
  assert_true(packets > 500)
  assert_true(oid_frames > 30)
  assert_true(idle_frames > 400)
  assert_true(lost_frames > 100)
  ignore(streams)
}

///|
test "the receiver extracts the packets the second implementation extracts, from the frames that arrive" {
  // The same streams through a receiver that has frame counts to look at: it
  // notices the frames that went missing itself from the counts, and gives
  // up the packet in progress as it does.
  let mut streams = 0
  let mut packets = 0
  for stream in 0..<tm_extract_vectors.length() {
    let vector = tm_extract_vectors[stream]
    let acceptor = @tm.FrameAcceptor::new(
      config=frame_config(vector.frame_length, has_fecf=vector.has_fecf),
    ).with_master_channel(scid=0x123, vcids=[vector.vcid])
    let receiver = @tm.TmReceiver::new(acceptor~).with_extraction()
    let got : Array[Bytes] = []
    for i in 0..<vector.frames.length() {
      if vector.lost.contains(i) {
        continue
      }
      for event in receiver.push_frame(vector.frames[i][:]) {
        match event {
          Extraction(event=Packet(packet~), ..) => got.push(packet.to_bytes())
          FrameRejected(..) => fail("stream \{stream}, frame \{i}: \{event}")
          _ => ()
        }
      }
    }
    if got != vector.packets {
      fail(
        "stream \{stream}: \{got.length()} packets extracted, where the second implementation gets \{vector.packets.length()}",
      )
    }
    let stats = receiver.stats().master_channels[0].virtual_channels[0]
    let extraction = stats.extraction.unwrap()
    assert_eq(extraction.packets, got.length().to_int64())
    streams = streams + 1
    packets = packets + got.length()
  }
  assert_eq(streams, 200)
  assert_true(packets > 500)
}

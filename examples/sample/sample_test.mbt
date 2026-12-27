// Copyright 2026 Mr-Shi123
// SPDX-License-Identifier: Apache-2.0

///|
test "the sample contains five complete frames and six timestamped telemetry packets" {
  let data = @sample.capture()
  assert_eq(data.length(), 5595)
  let pipe = @sample.pipeline()
  let frames = []
  let packets = []
  let idle = []
  let mut starts = 0
  let mut headers = 0
  let mut padding = 0
  for event in pipe.push(data[:]) + pipe.finish() {
    match event {
      Deframing(event=SyncAcquired) => starts = starts + 1
      Reception(offset~, event=FrameAccepted(frame~)) => {
        let h = frame.header
        assert_eq(h.scid, 0x123)
        assert_true(frame.check_fecf())
        frames.push(
          (
            offset,
            h.vcid,
            h.master_channel_frame_count,
            h.vc_frame_count,
            h.first_header_pointer,
          ),
        )
      }
      Reception(event=SecondaryHeader(vcid~, data~, ..), ..) => {
        headers = headers + 1
        let (stamp, length) = @timecode.CucTime::decode(data)
        assert_eq(length, 7)
        assert_eq(stamp.basic, 2145916837UL)
        assert_eq(
          stamp.fractional,
          if vcid == 0 {
            b"\x00\x00"
          } else {
            b"\x40\x00"
          },
        )
      }
      Reception(offset~, event=OidFrame(vcid~, ..)) => idle.push((offset, vcid))
      Reception(event=Extraction(event=IdlePackets(count~), ..), ..) =>
        padding = padding + count
      Reception(offset~, event=Extraction(vcid~, event=Packet(packet~), ..)) => {
        let h = packet.header
        assert_true(h.packet_type is Telemetry)
        assert_true(h.sequence_flags is Unsegmented)
        assert_true(h.secondary_header_flag)
        let (stamp, length) = @timecode.CucTime::decode(packet.data_field())
        assert_eq(length, 7)
        assert_eq(stamp.preamble_octets, 1)
        packets.push(
          (
            offset,
            vcid,
            h.apid,
            h.sequence_count,
            packet.total_length(),
            stamp.to_milliseconds_since_epoch(),
          ),
        )
      }
      other => fail("unexpected event in sample: \{other}")
    }
  }
  assert_eq(starts, 1)
  assert_eq(headers, 5)
  assert_eq(frames, [
    (Some(4L), 0, 0, 0, 0),
    (Some(1123L), 1, 1, 0, 0),
    (Some(2242L), 0, 2, 1, 0x7FE),
    (Some(3361L), 1, 3, 1, 0),
    (Some(4480L), 0, 4, 2, 435),
  ])
  assert_eq(idle, [(Some(2242L), 0)])
  assert_eq(padding, 2)
  assert_eq(packets, [
    (Some(4L), 0, 42, 0, 21, 2145916837000L),
    (Some(1123L), 1, 100, 0, 21, 2145916837250L),
    (Some(1123L), 1, 101, 0, 1078, 2145916837375L),
    (Some(3361L), 1, 100, 1, 21, 2145916837500L),
    (Some(4480L), 0, 43, 0, 1513, 2145916837125L),
    (Some(4480L), 0, 42, 1, 21, 2145916837625L),
  ])
}

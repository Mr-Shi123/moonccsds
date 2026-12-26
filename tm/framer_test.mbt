// Copyright 2026 Mr-Shi123
// SPDX-License-Identifier: Apache-2.0

///|
/// A framer on a channel of `frame_length`-octet frames with a frame error
/// control field, for spacecraft 0x123 and virtual channel `vcid`; no
/// secondary header and no operational control field.
fn plain_framer(
  frame_length~ : Int32 = 21,
  vcid~ : Int32 = 0,
) -> @tm.TmFramer raise @tm.TmFrameError {
  @tm.TmFramer::new(config=frame_config(frame_length), scid=0x123, vcid~)
}

///|
/// Parses a frame of the channel `config` describes.
fn parsed(
  frame : Bytes,
  config~ : @tm.TmFrameConfig,
) -> @tm.TmFrame raise @tm.TmFrameError {
  @tm.TmFrame::parse(frame[:], config~)
}

///|
/// Runs `f`, which must fail with exactly this packet error message.
fn expect_packet_error(
  f : () -> Unit raise @packet.PacketError,
  message : String,
) -> Unit raise {
  try f() catch {
    err => assert_eq(err.to_string(), message)
  } noraise {
    _ => fail("expected error \"\{message}\", but the call succeeded")
  }
}

///|
/// The first header pointers of `frames`.
fn pointers(
  frames : Array[Bytes],
  config~ : @tm.TmFrameConfig,
) -> Array[Int32] raise {
  frames.map(frame => parsed(frame, config~).header.first_header_pointer)
}

///|
test "a frame is built once its data field is filled" {
  let framer = plain_framer()
  let a = telepacket(apid=1, count=1)
  let b = telepacket(apid=2, count=4)
  assert_eq(b.length(), 10)
  assert_eq(framer.push_packet(a[:]), [])
  assert_eq(framer.pending_octets(), 7)
  let frames = framer.push_packet(b[:])
  assert_eq(frames.length(), 1)
  assert_eq(framer.pending_octets(), 4)
  assert_eq(framer.built(), 1L)
  assert_eq(framer.frame_count(), 1)
  assert_eq(framer.master_count(), 1)
  let frame = parsed(frames[0], config=full_channel())
  assert_eq(frame.length(), 21)
  assert_eq(frame.data_field().to_owned(), a + b[0:6].to_owned())
  assert_eq(frame.header.first_header_pointer, 0)
  assert_eq(frame.header.scid, 0x123)
  assert_eq(frame.header.vcid, 0)
  assert_eq(frame.header.vc_frame_count, 0)
  assert_eq(frame.header.master_channel_frame_count, 0)
  assert_eq(frame.header.ocf_flag, false)
  assert_eq(frame.header.secondary_header_flag, false)
  assert_eq(frame.header.sync_flag, false)
  assert_eq(frame.header.packet_order_flag, false)
  assert_eq(frame.header.segment_length_id, 3)
  assert_eq(frame.header.version, 0)
  assert_eq(frame.check_fecf(), true)
  let c = telepacket(apid=3, count=3)
  let frames = framer.push_packet(c[:])
  assert_eq(frames.length(), 1)
  let frame = parsed(frames[0], config=full_channel())
  assert_eq(frame.data_field().to_owned(), b[6:].to_owned() + c)
  assert_eq(frame.header.first_header_pointer, 4)
  assert_eq(frame.header.vc_frame_count, 1)
  assert_eq(frame.header.master_channel_frame_count, 1)
  assert_eq(framer.pending_octets(), 0)
}

///|
test "a packet longer than a data field runs over several frames" {
  let framer = plain_framer()
  let long = telepacket(apid=5, count=24)
  let a = telepacket(apid=1, count=1)
  let b = telepacket(apid=2, count=1)
  assert_eq(long.length(), 30)
  let frames = framer.push_packet(long[:])
  assert_eq(frames.length(), 2)
  assert_eq(framer.pending_octets(), 4)
  assert_eq(framer.push_packet(a[:]).length(), 0)
  let frames = frames + framer.push_packet(b[:])
  assert_eq(frames.length(), 3)
  assert_eq(pointers(frames, config=full_channel()), [0, 0x7FF, 4])
  let first = parsed(frames[0], config=full_channel())
  let second = parsed(frames[1], config=full_channel())
  let third = parsed(frames[2], config=full_channel())
  assert_eq(first.data_field().to_owned(), long[0:13].to_owned())
  assert_eq(second.data_field().to_owned(), long[13:26].to_owned())
  assert_eq(
    third.data_field().to_owned(),
    long[26:30].to_owned() + a + b[0:2].to_owned(),
  )
  assert_eq([first, second, third].map(frame => frame.header.vc_frame_count), [
    0, 1, 2,
  ])
}

///|
test "packets that end exactly at the end of a frame leave the next one to a packet" {
  let framer = plain_framer(frame_length=22)
  let config = frame_config(22)
  let a = telepacket(apid=1, count=1)
  // Two packets of seven octets fill a data field of fourteen exactly.
  let frames = framer.push_packet(a[:]) + framer.push_packet(a[:])
  assert_eq(frames.length(), 1)
  assert_eq(framer.pending_octets(), 0)
  assert_eq(framer.finish().length(), 0)
  // The next frame starts with the next packet.
  let frames = framer.push_packet(a[:]) + framer.push_packet(a[:])
  assert_eq(frames.length(), 1)
  let frame = parsed(frames[0], config~)
  assert_eq(frame.data_field().to_owned(), a + a)
  assert_eq(frame.header.first_header_pointer, 0)
  assert_eq(frame.header.vc_frame_count, 1)
}

///|
test "finish fills the last frame with idle packets" {
  let framer = plain_framer(frame_length=25)
  let config = frame_config(25)
  let a = telepacket(apid=1, count=1)
  assert_eq(framer.finish().length(), 0)
  ignore(framer.push_packet(a[:]))
  assert_eq(framer.pending_octets(), 7)
  let frames = framer.finish()
  assert_eq(frames.length(), 1)
  let frame = parsed(frames[0], config~)
  // Ten octets are left, which is one idle packet.
  let idle : Bytes = b"\x07\xFF\xC0\x00\x00\x03\x00\x00\x00\x00"
  assert_eq(frame.data_field().to_owned(), a + idle)
  assert_eq(frame.header.first_header_pointer, 0)
  assert_eq(framer.pending_octets(), 0)
  assert_eq(framer.built(), 1L)
  assert_eq(framer.frame_count(), 1)
  assert_eq(framer.finish().length(), 0)
  // The framer goes on after the end of a stream.
  ignore(framer.push_packet(a[:]))
  assert_eq(framer.pending_octets(), 7)
  let frames = framer.finish()
  let frame = parsed(frames[0], config~)
  assert_eq(frame.header.vc_frame_count, 1)
  assert_eq(frame.data_field().to_owned(), a + idle)
}

///|
test "the idle data of a last frame holds the fill octet" {
  let framer = @tm.TmFramer::new(
    config=frame_config(24),
    scid=0x123,
    vcid=0,
    fill=b'\x5A',
  )
  let a = telepacket(apid=1, count=1)
  ignore(framer.push_packet(a[:]))
  let frame = parsed(framer.finish()[0], config=frame_config(24))
  // Nine octets are left, which is one idle packet of three idle octets.
  let idle : Bytes = b"\x07\xFF\xC0\x00\x00\x02\x5A\x5A\x5A"
  assert_eq(frame.data_field().to_owned(), a + idle)
  assert_eq(frame.header.first_header_pointer, 0)
}

///|
test "less than an idle packet at the end is cut short" {
  let framer = plain_framer()
  let a = telepacket(apid=1, count=1)
  ignore(framer.push_packet(a[:]))
  let frame = parsed(framer.finish()[0], config=full_channel())
  // Six octets are left: the header of an idle packet, and nothing of its data.
  assert_eq(frame.data_field().to_owned(), a + b"\x07\xFF\xC0\x00\x00\x00")
  assert_eq(frame.header.first_header_pointer, 0)
}

///|
test "the idle packets of a last frame start where the pointer says" {
  let framer = plain_framer()
  let long = telepacket(apid=5, count=14)
  assert_eq(long.length(), 20)
  let frames = framer.push_packet(long[:])
  assert_eq(frames.length(), 1)
  assert_eq(framer.pending_octets(), 7)
  let last = framer.finish()
  let frame = parsed(last[0], config=full_channel())
  assert_eq(
    frame.data_field().to_owned(),
    long[13:20].to_owned() + b"\x07\xFF\xC0\x00\x00\x00",
  )
  assert_eq(frame.header.first_header_pointer, 7)
  let first = parsed(frames[0], config=full_channel())
  assert_eq(first.header.first_header_pointer, 0)
}

///|
test "an idle frame may come in the middle of a packet" {
  let framer = plain_framer()
  let long = telepacket(apid=5, count=14)
  ignore(framer.push_packet(long[:]))
  assert_eq(framer.pending_octets(), 7)
  let sequence = @tm.OidSequence::new()
  let idle = framer.idle_frame()
  let frame = parsed(idle, config=full_channel())
  assert_eq(frame.header.first_header_pointer, 0x7FE)
  assert_eq(frame.is_oid(), true)
  assert_eq(frame.data_field().to_owned(), sequence.take(13))
  assert_eq(frame.header.vc_frame_count, 1)
  assert_eq(frame.header.master_channel_frame_count, 1)
  let again = framer.idle_frame()
  let frame = parsed(again, config=full_channel())
  // The sequence runs on from one idle frame to the next.
  assert_eq(frame.data_field().to_owned(), sequence.take(13))
  assert_eq(frame.header.vc_frame_count, 2)
  assert_eq(framer.pending_octets(), 7)
  let last = framer.finish()
  let frame = parsed(last[0], config=full_channel())
  assert_eq(frame.header.first_header_pointer, 7)
  assert_eq(frame.header.vc_frame_count, 3)
  assert_eq(framer.built(), 4L)
}

///|
test "the frame counts advance by one and wrap around" {
  let framer = @tm.TmFramer::new(
    config=frame_config(21),
    scid=0x123,
    vcid=0,
    frame_count=254,
    master_count=100,
  )
  let a = telepacket(apid=1, count=7)
  let frames = framer.push_packet(a[:]) +
    framer.push_packet(a[:]) +
    framer.push_packet(a[:])
  assert_eq(frames.length(), 3)
  let parsed_frames = frames.map(frame => parsed(frame, config=full_channel()))
  assert_eq(parsed_frames.map(frame => frame.header.vc_frame_count), [
    254, 255, 0,
  ])
  assert_eq(
    parsed_frames.map(frame => frame.header.master_channel_frame_count),
    [100, 101, 102],
  )
  assert_eq(framer.frame_count(), 1)
  assert_eq(framer.master_count(), 103)
  // The idle frame counts as any frame does.
  let frame = parsed(framer.idle_frame(), config=full_channel())
  assert_eq(frame.header.vc_frame_count, 1)
  assert_eq(frame.header.master_channel_frame_count, 103)
  assert_eq(framer.frame_count(), 2)
  assert_eq(framer.master_count(), 104)
}

///|
test "a call may say where the master channel frame count stands" {
  let framer = @tm.TmFramer::new(
    config=frame_config(21),
    scid=0x123,
    vcid=0,
    frame_count=254,
    master_count=100,
  )
  let a = telepacket(apid=1, count=7)
  let long = telepacket(apid=1, count=20)
  // One call that builds two frames: they carry the count given, and the next.
  let frames = framer.push_packet(long[:], master_count=200)
  assert_eq(frames.length(), 2)
  let counts = frames.map(frame => {
    parsed(frame, config=full_channel()).header.master_channel_frame_count
  })
  assert_eq(counts, [200, 201])
  // The framer's own count is left alone.
  assert_eq(framer.master_count(), 100)
  let frame = parsed(framer.idle_frame(), config=full_channel())
  assert_eq(frame.header.master_channel_frame_count, 100)
  let frame = parsed(framer.idle_frame(master_count=9), config=full_channel())
  assert_eq(frame.header.master_channel_frame_count, 9)
  let frames = framer.push_packet(a[:]) + framer.push_packet(a[:])
  let counts = frames.map(frame => {
    parsed(frame, config=full_channel()).header.master_channel_frame_count
  })
  assert_eq(counts, [101, 102])
  ignore(framer.push_packet(telepacket(apid=1, count=1)[:]))
  let frame = parsed(framer.finish(master_count=50)[0], config=full_channel())
  assert_eq(frame.header.master_channel_frame_count, 50)
  assert_eq(framer.master_count(), 103)
}

///|
test "every frame carries the secondary header and the control field given" {
  let settings = @tm.TmVcSettings::new(
    secondary_header=Present,
    secondary_header_length=3,
    ocf=Present,
  )
  let config = frame_config(21).with_vc(vcid=0, settings~)
  let framer = @tm.TmFramer::new(
    config~,
    scid=0x123,
    vcid=0,
    secondary_header=b"\xAA\xBB",
    ocf=b"\x01\x20\x00\x00",
  )
  let a = telepacket(apid=1, count=1)
  let frames = framer.push_packet(a[:])
  // Six octets of data field: the first six of the packet.
  assert_eq(frames.length(), 1)
  let frame = parsed(frames[0], config~)
  assert_eq(frame.header.secondary_header_flag, true)
  assert_eq(frame.header.ocf_flag, true)
  assert_eq(
    frame.secondary_header().unwrap().data_field().to_owned(),
    b"\xAA\xBB",
  )
  assert_eq(frame.ocf().unwrap().raw().to_owned(), b"\x01\x20\x00\x00")
  assert_eq(frame.data_field().to_owned(), a[0:6].to_owned())
  assert_eq(frame.header.first_header_pointer, 0)
  let last = framer.finish()
  let frame = parsed(last[0], config~)
  // One octet of the packet, then an idle packet that is cut short.
  assert_eq(
    frame.data_field().to_owned(),
    a[6:7].to_owned() + b"\x07\xFF\xC0\x00\x00",
  )
  assert_eq(frame.header.first_header_pointer, 1)
  assert_eq(
    frame.secondary_header().unwrap().data_field().to_owned(),
    b"\xAA\xBB",
  )
  assert_eq(frame.ocf().unwrap().raw().to_owned(), b"\x01\x20\x00\x00")
}

///|
test "what does not fit together is reported when the framer is created" {
  let present = @tm.TmVcSettings::new(secondary_header=Present, ocf=Present)
  let absent = @tm.TmVcSettings::new(secondary_header=Absent, ocf=Absent)
  let fixed = @tm.TmVcSettings::new(
    secondary_header=Present,
    secondary_header_length=5,
  )
  expect_error(
    () => {
      ignore(
        @tm.TmFramer::new(
          config=frame_config(21).with_vc(vcid=0, settings=present),
          scid=0x123,
          vcid=0,
        ),
      )
    },
    "tm frame: secondary header does not match the configuration: the secondary header flag is clear, but a secondary header is expected",
  )
  expect_error(
    () => {
      ignore(
        @tm.TmFramer::new(
          config=frame_config(21).with_vc(vcid=0, settings=present),
          scid=0x123,
          vcid=0,
          secondary_header=b"\xAA\xBB",
        ),
      )
    },
    "tm frame: the OCF flag is clear, but an operational control field is expected",
  )
  expect_error(
    () => {
      ignore(
        @tm.TmFramer::new(
          config=frame_config(21).with_vc(vcid=0, settings=absent),
          scid=0x123,
          vcid=0,
          secondary_header=b"\xAA\xBB",
        ),
      )
    },
    "tm frame: secondary header does not match the configuration: the secondary header flag is set, but none is expected",
  )
  expect_error(
    () => {
      ignore(
        @tm.TmFramer::new(
          config=frame_config(21).with_vc(vcid=0, settings=absent),
          scid=0x123,
          vcid=0,
          ocf=b"\x01\x20\x00\x00",
        ),
      )
    },
    "tm frame: the OCF flag is set, but none is expected",
  )
  expect_error(
    () => {
      ignore(
        @tm.TmFramer::new(
          config=frame_config(21).with_vc(vcid=0, settings=fixed),
          scid=0x123,
          vcid=0,
          secondary_header=b"\xAA\xBB",
        ),
      )
    },
    "tm frame: secondary header does not match the configuration: the length is 3 octets, but 5 are configured",
  )
  expect_error(
    () => {
      ignore(
        @tm.TmFramer::new(
          config=frame_config(21),
          scid=0x123,
          vcid=0,
          secondary_header=pattern(64),
        ),
      )
    },
    "tm frame: secondary header data field is 64, allowed range is 1 to 63",
  )
  expect_error(
    () => {
      ignore(
        @tm.TmFramer::new(
          config=frame_config(21),
          scid=0x123,
          vcid=0,
          ocf=b"\x01\x20\x00",
        ),
      )
    },
    "tm frame: ocf is 3, but must be 4",
  )
  expect_error(
    () => ignore(@tm.TmFramer::new(config=frame_config(21), scid=0x400, vcid=0)),
    "tm frame: scid is 1024, allowed range is 0 to 1023",
  )
  expect_error(
    () => ignore(@tm.TmFramer::new(config=frame_config(21), scid=0x123, vcid=8)),
    "tm frame: vcid is 8, allowed range is 0 to 7",
  )
  expect_error(
    () => {
      ignore(
        @tm.TmFramer::new(
          config=frame_config(21),
          scid=0x123,
          vcid=0,
          frame_count=256,
        ),
      )
    },
    "tm frame: frame_count is 256, allowed range is 0 to 255",
  )
  expect_error(
    () => {
      ignore(
        @tm.TmFramer::new(
          config=frame_config(21),
          scid=0x123,
          vcid=0,
          master_count=-1,
        ),
      )
    },
    "tm frame: master_count is -1, allowed range is 0 to 255",
  )
  expect_error(
    () => {
      ignore(
        @tm.TmFramer::new(
          config=frame_config(9),
          scid=0x123,
          vcid=0,
          secondary_header=b"\xAA\xBB",
          ocf=b"\x01\x20\x00\x00",
        ),
      )
    },
    "tm frame: the secondary header of 3 octets leaves no room for a data field in a frame of 9 octets",
  )
}

///|
test "what is not a packet is refused" {
  let framer = plain_framer()
  let a = telepacket(apid=1, count=1)
  expect_packet_error(
    () => ignore(framer.push_packet(a[0:5])),
    "packet: 5 octets available, 6 needed",
  )
  expect_packet_error(
    () => ignore(framer.push_packet(telepacket(apid=1, count=4)[0:8])),
    "packet: 8 octets available, 10 needed",
  )
  expect_packet_error(
    () => ignore(framer.push_packet(versioned(version=1, apid=1, count=1))),
    "packet: unsupported version 1",
  )
  assert_eq(framer.pending_octets(), 0)
  // Octets after the packet are not framed.
  assert_eq(framer.push_packet((a + b"\xEE\xEE\xEE")[:]), [])
  assert_eq(framer.pending_octets(), 7)
  let frame = parsed(framer.finish()[0], config=full_channel())
  assert_eq(frame.data_field().to_owned(), a + b"\x07\xFF\xC0\x00\x00\x00")
}

///|
test "an idle packet given is framed like any other" {
  let framer = plain_framer()
  let idle = telepacket(apid=0x7FF, count=6)
  let a = telepacket(apid=1, count=1)
  assert_eq(idle.length(), 12)
  let frames = framer.push_packet(idle[:]) + framer.push_packet(a[:])
  assert_eq(frames.length(), 1)
  let frame = parsed(frames[0], config=full_channel())
  assert_eq(frame.data_field().to_owned(), idle + a[0:1].to_owned())
  assert_eq(frame.header.first_header_pointer, 0)
  let last = framer.finish()
  let frame = parsed(last[0], config=full_channel())
  assert_eq(
    frame.data_field().to_owned(),
    a[1:].to_owned() + b"\x07\xFF\xC0\x00\x00\x00\x00",
  )
  assert_eq(frame.header.first_header_pointer, 6)
}

///|
test "a channel without a frame error control field leaves more room" {
  let config = frame_config(21, has_fecf=false)
  let framer = @tm.TmFramer::new(config~, scid=0x123, vcid=0)
  let a = telepacket(apid=1, count=7)
  let b = telepacket(apid=2, count=1)
  // Fifteen octets of data field.
  let frames = framer.push_packet(a[:]) + framer.push_packet(b[:])
  assert_eq(frames.length(), 1)
  let frame = parsed(frames[0], config~)
  assert_eq(frame.data_field().to_owned(), a + b[0:2].to_owned())
  assert_eq(frame.fecf(), None)
  assert_eq(frame.check_fecf(), true)
}

///|
test "a framer says what it is" {
  let framer = plain_framer()
  assert_eq(
    framer.to_string(),
    "framer for virtual channel 0 of spacecraft 291: frame of 21 octets: secondary header 0, data field 13, operational control field false, frame error control true, 0 octets waiting, 0 frames built",
  )
  ignore(framer.push_packet(telepacket(apid=1, count=1)[:]))
  assert_true(framer.to_string().has_suffix("7 octets waiting, 0 frames built"))
}

///|
test "packets that cannot be followed by an idle packet go to the frame after" {
  let framer = plain_framer(frame_length=24)
  let config = frame_config(24)
  let a = telepacket(apid=1, count=1)
  let b = telepacket(apid=2, count=1)
  // Fourteen of sixteen octets: two are left, too little for an idle packet.
  ignore(framer.push_packet(a[:]))
  ignore(framer.push_packet(b[:]))
  let frames = framer.finish()
  assert_eq(frames.length(), 2)
  let first = parsed(frames[0], config~)
  let second = parsed(frames[1], config~)
  let idle : Bytes = b"\x07\xFF\xC0\x00\x00\x02\x00\x00\x00"
  assert_eq(first.data_field().to_owned(), a + idle)
  assert_eq(first.header.first_header_pointer, 0)
  assert_eq(second.data_field().to_owned(), b + idle)
  assert_eq(second.header.first_header_pointer, 0)
  assert_eq(second.header.vc_frame_count, 1)
  assert_eq(framer.built(), 2L)
  assert_eq(framer.pending_octets(), 0)
  // Nothing is left over for the receiver to give up.
  let extractor = @tm.PacketExtractor::new()
  let kept : Array[Bytes] = []
  for frame in frames {
    let parsed_frame = parsed(frame, config~)
    kept.append(
      packets_from(
        extractor,
        parsed_frame.data_field().to_owned(),
        fhp=parsed_frame.header.first_header_pointer,
      ),
    )
  }
  assert_eq(kept, [a, b])
  assert_eq(extractor.finish().length(), 0)
}

///|
test "the end of a packet that runs over cannot go to the frame after" {
  let framer = plain_framer()
  let long = telepacket(apid=5, count=12)
  let a = telepacket(apid=1, count=1)
  // The first frame holds thirteen of the eighteen octets of long.
  assert_eq(framer.push_packet(long[:]).length(), 1)
  // Five octets of long, then a: twelve octets, so one is left.
  ignore(framer.push_packet(a[:]))
  let last = framer.finish()
  assert_eq(last.length(), 2)
  let second = parsed(last[0], config=full_channel())
  let third = parsed(last[1], config=full_channel())
  // a goes to the frame after; eight octets are left for an idle packet.
  assert_eq(
    second.data_field().to_owned(),
    long[13:18].to_owned() + b"\x07\xFF\xC0\x00\x00\x01\x00\x00",
  )
  assert_eq(second.header.first_header_pointer, 5)
  // a is alone in the last frame, where six octets are left: an idle packet
  // is cut short, as it would be in the frame before.
  assert_eq(third.data_field().to_owned(), a + b"\x07\xFF\xC0\x00\x00\x00")
  assert_eq(third.header.first_header_pointer, 0)
  assert_eq(third.header.vc_frame_count, 2)
}

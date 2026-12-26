// Copyright 2026 Mr-Shi123
// SPDX-License-Identifier: Apache-2.0

///|
/// The events as text, one per line.
fn shown(events : Array[@tm.TmEvent]) -> String {
  events.map(fn(event) { event.to_string() }).join("\n")
}

///|
test "a frame handed on comes out as its parts" {
  let receiver = @tm.TmReceiver::new(acceptor=known_acceptor())
  assert_eq(receiver.stats(), {
    frames: 0L,
    octets: 0L,
    accepted: 0L,
    rejected: 0L,
    crc_failures: 0L,
    master_channels: [],
  })
  let with_both = frame(
    vcid=1,
    master_count=10,
    vc_count=20,
    secondary=5,
    ocf=true,
  )
  let events = receiver.push_frame(with_both[:])
  assert_eq(events.length(), 3)
  match events[0] {
    @tm.TmEvent::FrameAccepted(frame~) => {
      assert_eq(frame.as_bytes().to_owned(), with_both)
      assert_eq(frame.header.scid, 0x123)
      assert_eq(frame.header.vcid, 1)
      assert_eq(frame.header.master_channel_frame_count, 10)
      assert_eq(frame.header.vc_frame_count, 20)
      assert_eq(frame.data_field().to_owned(), b"\x61\x62\x63")
    }
    other => fail("expected FrameAccepted, got: \{other}")
  }
  match events[1] {
    @tm.TmEvent::SecondaryHeader(scid~, vcid~, data~) => {
      assert_eq(scid, 0x123)
      assert_eq(vcid, 1)
      assert_eq(data.to_owned(), b"\x61\x62\x63\x64\x65")
    }
    other => fail("expected SecondaryHeader, got: \{other}")
  }
  match events[2] {
    @tm.TmEvent::Ocf(scid~, vcid~, report~) => {
      assert_eq(scid, 0x123)
      assert_eq(vcid, 1)
      assert_eq(report.raw().to_owned(), b"\x01\x20\x00\x00")
      assert_eq(report.is_type_2_report, false)
    }
    other => fail("expected Ocf, got: \{other}")
  }
  assert_eq(
    shown(events),
    "accepted: tm transfer frame of 21 octets: tfvn=0 scid=291 vcid=1 ocf=true mc_count=10 vc_count=20 secondary_header=true sync=false packet_order=false segment_length_id=3 fhp=0 data field 3 octets\nsecondary header of virtual channel 1 of spacecraft 291: 5 octets\noperational control field of virtual channel 1 of spacecraft 291: operational control field, type-1 report, sdls=false, raw 01200000",
  )
  assert_eq(receiver.stats(), {
    frames: 1L,
    octets: 21L,
    accepted: 1L,
    rejected: 0L,
    crc_failures: 0L,
    master_channels: [
      {
        scid: 0x123,
        frames: 1L,
        first_count: 10,
        last_count: 10,
        virtual_channels: [
          {
            vcid: 1,
            frames: 1L,
            first_count: 20,
            last_count: 20,
            extraction: None,
          },
        ],
      },
    ],
  })
  assert_eq(
    receiver.to_string(),
    "receiver with an acceptor for frames of 21 octets, frame error control present; spacecraft 291: virtual channels 0,1,3",
  )
}

///|
test "an idle frame and a VCA_SDU are told apart from a frame with packets" {
  let receiver = @tm.TmReceiver::new(acceptor=known_acceptor())
  // A frame that carries packets gives the frame and nothing else.
  let packets = frame(vcid=1, master_count=10, vc_count=20)
  assert_eq(receiver.push_frame(packets[:]).length(), 1)
  // An idle frame: its first header pointer says so.
  let idle = frame(vcid=0, master_count=11, vc_count=5, fhp=@tm.FHP_OID)
  let events = receiver.push_frame(idle[:])
  assert_eq(events.length(), 2)
  match events[1] {
    @tm.TmEvent::OidFrame(scid~, vcid~) => {
      assert_eq(scid, 0x123)
      assert_eq(vcid, 0)
    }
    other => fail("expected OidFrame, got: \{other}")
  }
  // A frame with its synchronization flag set carries a VCA_SDU.
  let vca = frame(vcid=3, master_count=12, vc_count=0, sync=true)
  let events = receiver.push_frame(vca[:])
  assert_eq(events.length(), 2)
  match events[1] {
    @tm.TmEvent::VcaSdu(scid~, vcid~, data~) => {
      assert_eq(scid, 0x123)
      assert_eq(vcid, 3)
      assert_eq(data.length(), 13)
      assert_eq(data.to_owned(), vca[6:19].to_owned())
    }
    other => fail("expected VcaSdu, got: \{other}")
  }
  assert_eq(
    events[1].to_string(),
    "vca_sdu of virtual channel 3 of spacecraft 291: 13 octets",
  )
}

///|
test "a refused frame gives one event with the reason" {
  let receiver = @tm.TmReceiver::new(acceptor=known_acceptor())
  let cases = [
    (
      () => frame(vcid=2, master_count=0, vc_count=0),
      "tm frame: virtual channel 2 is not one spacecraft 291 uses",
    ),
    (
      () => frame(vcid=1, master_count=0, vc_count=0, scid=0x345),
      "tm frame: spacecraft 837 is not one of the master channels of this physical channel",
    ),
    (
      () => frame(vcid=1, master_count=0, vc_count=0, version=2),
      "tm frame: transfer frame version 2, although only 0 is defined",
    ),
  ]
  for (build, message) in cases {
    let events = receiver.push_frame(build()[:])
    assert_eq(events.length(), 1)
    match events[0] {
      @tm.TmEvent::FrameRejected(reason~) =>
        assert_eq(reason.to_string(), message)
      other => fail("expected FrameRejected, got: \{other}")
    }
  }
  // A frame whose frame error control field is wrong: one bit of the fifth
  // octet of the secondary header of `full` flipped.
  let broken = FixedArray::makei(full.length(), fn(i) { full[i] })
  broken[9] = (broken[9].to_int() ^ 1).to_byte()
  let events = receiver.push_frame(Bytes::from_array(broken)[:])
  assert_eq(events.length(), 1)
  match events[0] {
    @tm.TmEvent::FrameRejected(reason~) =>
      assert_eq(
        reason.to_string(),
        "tm frame: the frame error control field holds 0xb77c, the CRC of the frame is 0xd839",
      )
    other => fail("expected FrameRejected, got: \{other}")
  }
  // A frame that is not all there.
  assert_eq(
    shown(receiver.push_frame(full[:8])),
    "rejected: tm frame: 8 octets available, 21 needed",
  )
  // A refused frame is not counted anywhere but as refused.
  let stats = receiver.stats()
  assert_eq(stats.frames, 5L)
  assert_eq(stats.octets, 92L)
  assert_eq(stats.accepted, 0L)
  assert_eq(stats.rejected, 5L)
  assert_eq(stats.crc_failures, 1L)
  assert_eq(stats.master_channels, [])
  assert_eq(
    stats.to_string(),
    "5 frames of 92 octets: 0 handed on, 5 refused, 1 of those with a wrong frame error control field",
  )
  // What comes next is counted from scratch, as if nothing had been refused.
  assert_eq(
    receiver
    .push_frame(frame(vcid=1, master_count=250, vc_count=100)[:])
    .length(),
    1,
  )
}

///|
test "the frame counts are kept for each master channel and each virtual channel" {
  let receiver = @tm.TmReceiver::new(acceptor=known_acceptor())
  // Virtual channel 1 counts 20, 21, 22 and virtual channel 0 counts 5, 6, 7,
  // one after the other; the master channel counts 10 to 15. Nothing is
  // reported.
  let mut master = 10
  for (vcid, vc_count) in [(1, 20), (0, 5), (1, 21), (0, 6), (1, 22), (0, 7)] {
    let events = receiver.push_frame(
      frame(vcid~, master_count=master, vc_count~)[:],
    )
    assert_eq(events.length(), 1)
    master = master + 1
  }
  // Frames 23 and 24 of virtual channel 1 are missing, and so is frame 16 of
  // the master channel. The next frame of virtual channel 1 says so; virtual
  // channel 0, which is not missing anything, says nothing.
  let events = receiver.push_frame(
    frame(vcid=1, master_count=17, vc_count=25)[:],
  )
  assert_eq(events.length(), 3)
  assert_eq(
    shown(events),
    "frame count of master channel of spacecraft 291: gap: expected 16, got 17, 1 lost\nframe count of virtual channel 1 of spacecraft 291: gap: expected 23, got 25, 2 lost\naccepted: tm transfer frame of 21 octets: tfvn=0 scid=291 vcid=1 ocf=false mc_count=17 vc_count=25 secondary_header=false sync=false packet_order=false segment_length_id=3 fhp=0 data field 13 octets",
  )
  assert_eq(
    receiver.push_frame(frame(vcid=0, master_count=18, vc_count=8)[:]).length(),
    1,
  )
}

///|
test "the counts wrap from 255 to 0 without a report" {
  let receiver = @tm.TmReceiver::new(acceptor=known_acceptor())
  for (master, vc) in [(254, 100), (255, 101), (0, 102), (1, 103)] {
    let events = receiver.push_frame(
      frame(vcid=3, master_count=master, vc_count=vc)[:],
    )
    assert_eq(events.length(), 1)
  }
  let stats = receiver.stats()
  assert_eq(stats.master_channels[0].first_count, 254)
  assert_eq(stats.master_channels[0].last_count, 1)
  assert_eq(stats.master_channels[0].virtual_channels, [
    {
      vcid: 3,
      frames: 4L,
      first_count: 100,
      last_count: 103,
      extraction: None,
    },
  ])
}

///|
test "two master channels count on their own" {
  let acceptor = @tm.FrameAcceptor::new(config=full_channel())
    .with_master_channel(scid=0x123, vcids=[1])
    .with_master_channel(scid=0x345, vcids=[1])
  let receiver = @tm.TmReceiver::new(acceptor~)
  for (scid, master) in [(0x123, 10), (0x345, 200), (0x123, 11), (0x345, 201)] {
    let events = receiver.push_frame(
      frame(vcid=1, master_count=master, vc_count=master, scid~)[:],
    )
    assert_eq(events.length(), 1)
  }
  // Spacecraft 0x345 loses a frame; spacecraft 0x123 is not affected, and
  // when it goes on nothing is reported for it.
  let events = receiver.push_frame(
    frame(vcid=1, master_count=203, vc_count=203, scid=0x345)[:],
  )
  assert_eq(events.length(), 3)
  assert_eq(
    shown(events),
    "frame count of master channel of spacecraft 837: gap: expected 202, got 203, 1 lost\nframe count of virtual channel 1 of spacecraft 837: gap: expected 202, got 203, 1 lost\naccepted: tm transfer frame of 21 octets: tfvn=0 scid=837 vcid=1 ocf=false mc_count=203 vc_count=203 secondary_header=false sync=false packet_order=false segment_length_id=3 fhp=0 data field 13 octets",
  )
  assert_eq(
    receiver
    .push_frame(frame(vcid=1, master_count=12, vc_count=12, scid=0x123)[:])
    .length(),
    1,
  )
  assert_eq(receiver.stats().master_channels.length(), 2)
  assert_eq(receiver.stats().master_channels[1].scid, 0x345)
}

///|
test "a late frame and a repeated frame are reported where they belong" {
  let receiver = @tm.TmReceiver::new(acceptor=known_acceptor())
  let lines : Array[String] = []
  for count in [20, 22, 21, 21, 23] {
    let events = receiver.push_frame(
      frame(vcid=1, master_count=count, vc_count=count)[:],
    )
    // The frame itself is the last event; what comes before tells of the
    // counts.
    for event in events[0:events.length() - 1] {
      lines.push(event.to_string())
    }
  }
  assert_eq(lines, [
    "frame count of master channel of spacecraft 291: gap: expected 21, got 22, 1 lost",
    "frame count of virtual channel 1 of spacecraft 291: gap: expected 21, got 22, 1 lost",
    "frame count of master channel of spacecraft 291: out of order", "frame count of virtual channel 1 of spacecraft 291: out of order",
    "frame count of master channel of spacecraft 291: duplicate", "frame count of virtual channel 1 of spacecraft 291: duplicate",
  ])
  // A sender that counts up again from an earlier point: the first of its
  // repeated frames is a duplicate, the second a resync.
  let again = receiver.push_frame(
    frame(vcid=1, master_count=20, vc_count=20)[:],
  )
  let resync = receiver.push_frame(
    frame(vcid=1, master_count=21, vc_count=21)[:],
  )
  assert_eq(again.length(), 3)
  assert_eq(resync.length(), 3)
  assert_eq(
    shown(resync),
    "frame count of master channel of spacecraft 291: resynchronised\nframe count of virtual channel 1 of spacecraft 291: resynchronised\naccepted: tm transfer frame of 21 octets: tfvn=0 scid=291 vcid=1 ocf=false mc_count=21 vc_count=21 secondary_header=false sync=false packet_order=false segment_length_id=3 fhp=0 data field 13 octets",
  )
}

///|
test "idle frames are counted like any other" {
  let receiver = @tm.TmReceiver::new(acceptor=known_acceptor())
  assert_eq(
    receiver
    .push_frame(frame(vcid=0, master_count=50, vc_count=5, fhp=@tm.FHP_OID)[:])
    .length(),
    2,
  )
  // Frame 6 of virtual channel 0, an idle one, is missing.
  let events = receiver.push_frame(
    frame(vcid=0, master_count=52, vc_count=7, fhp=@tm.FHP_OID)[:],
  )
  assert_eq(events.length(), 4)
  assert_eq(
    shown(events),
    "frame count of master channel of spacecraft 291: gap: expected 51, got 52, 1 lost\nframe count of virtual channel 0 of spacecraft 291: gap: expected 6, got 7, 1 lost\naccepted: tm transfer frame of 21 octets: tfvn=0 scid=291 vcid=0 ocf=false mc_count=52 vc_count=7 secondary_header=false sync=false packet_order=false segment_length_id=3 fhp=2046 data field 13 octets\noid frame of virtual channel 0 of spacecraft 291",
  )
}

///|
test "a frame is found at an offset, and its events refer to the buffer" {
  let receiver = @tm.TmReceiver::new(acceptor=known_acceptor())
  let wire = frame(vcid=3, master_count=1, vc_count=1, sync=true)
  let padded = b"\xAA\xBB" + wire + b"\xCC"
  let events = receiver.push_frame(padded[:], offset=2)
  assert_eq(events.length(), 2)
  match events[1] {
    @tm.TmEvent::VcaSdu(scid=_, vcid~, data~) => {
      assert_eq(vcid, 3)
      // The octets are those of the buffer, not a copy of them.
      assert_eq(data.to_owned(), padded[8:21].to_owned())
    }
    other => fail("expected VcaSdu, got: \{other}")
  }
  // Only the octets of the frame are counted.
  assert_eq(receiver.stats().octets, 21L)
  expect_error(
    () => ignore(@tm.TmReceiver::new(acceptor=known_acceptor(), max_gap=0)),
    "tm frame: max_gap is 0, allowed range is 1 to 128",
  )
}

///|
test "reset forgets the counts and the statistics" {
  let receiver = @tm.TmReceiver::new(acceptor=known_acceptor())
  ignore(receiver.push_frame(frame(vcid=1, master_count=10, vc_count=20)[:]))
  ignore(receiver.push_frame(frame(vcid=1, master_count=15, vc_count=9)[:]))
  assert_eq(receiver.stats().accepted, 2L)
  receiver.reset()
  assert_eq(receiver.stats(), {
    frames: 0L,
    octets: 0L,
    accepted: 0L,
    rejected: 0L,
    crc_failures: 0L,
    master_channels: [],
  })
  // The next frame is the first, whatever its count.
  assert_eq(
    receiver.push_frame(frame(vcid=1, master_count=99, vc_count=99)[:]).length(),
    1,
  )
  assert_eq(
    receiver
    .push_frame(frame(vcid=1, master_count=100, vc_count=100)[:])
    .length(),
    1,
  )
  assert_eq(receiver.stats().accepted, 2L)
}

///|
test "every frame of a stream with losses is accounted for" {
  // Frames of three virtual channels are sent, each counted on its virtual
  // channel and on the master channel, and every fourth or so is dropped on
  // the way. What the receiver reports lost adds up to what was dropped, on
  // each channel, except for frames dropped before the first one of that
  // channel arrived and after its last one did: nothing reveals those.
  let rng = { state: 0x2545F4914F6CDD1D, }
  let vcids = [0, 1, 3]
  for _ in 0..<200 {
    let receiver = @tm.TmReceiver::new(acceptor=known_acceptor())
    let start = (rng.next() % 256UL).to_int()
    let mut master = start
    let counts = [start, start, start]
    let mut sent = 0
    let mut pushes = 0
    let dropped = [0, 0, 0]
    let lost = [0, 0, 0]
    let arrived = [false, false, false]
    let before = [0, 0, 0]
    let pending = [0, 0, 0]
    let mut trailing = 0
    let mut lost_master = 0
    for _ in 0..<60 {
      let pick = (rng.next() % 3UL).to_int()
      let vcid = vcids[pick]
      master = (master + 1) % 256
      counts[pick] = (counts[pick] + 1) % 256
      sent = sent + 1
      // The first frame always arrives, so that there is a reference.
      if rng.next() % 4UL == 0UL && sent > 1 {
        dropped[pick] = dropped[pick] + 1
        pending[pick] = pending[pick] + 1
        if !arrived[pick] {
          before[pick] = before[pick] + 1
        }
        trailing = trailing + 1
      } else {
        arrived[pick] = true
        pending[pick] = 0
        trailing = 0
        pushes = pushes + 1
        for
          event in receiver.push_frame(
            frame(vcid~, master_count=master, vc_count=counts[pick])[:],
          ) {
          match event {
            @tm.TmEvent::FrameCount(
              channel=@tm.CountChannel::Master(scid~),
              event=@tm.FrameCountEvent::Gap(expected=_, got=_, lost=n),
            ) => {
              assert_eq(scid, 0x123)
              lost_master = lost_master + n
            }
            @tm.TmEvent::FrameCount(
              channel=@tm.CountChannel::Virtual(scid~, vcid~),
              event=@tm.FrameCountEvent::Gap(expected=_, got=_, lost=n),
            ) => {
              assert_eq(scid, 0x123)
              assert_eq(vcid, vcids[pick])
              lost[pick] = lost[pick] + n
            }
            _ => ()
          }
        }
      }
    }
    let dropped_master = dropped[0] + dropped[1] + dropped[2]
    assert_eq(lost_master, dropped_master - trailing)
    for i in 0..<3 {
      let after_last = if arrived[i] { pending[i] } else { 0 }
      assert_eq(lost[i], dropped[i] - before[i] - after_last)
    }
    let stats = receiver.stats()
    assert_eq(stats.rejected, 0L)
    assert_eq(stats.crc_failures, 0L)
    assert_eq(stats.accepted, stats.frames)
    assert_eq(stats.octets, stats.frames * 21L)
    assert_eq(stats.frames, pushes.to_int64())
    assert_eq(stats.master_channels[0].frames, stats.frames)
  }
}

///|
test "random octets never upset the receiver" {
  let receiver = @tm.TmReceiver::new(acceptor=known_acceptor())
  let rng = { state: 0x9E3779B97F4A7C15, }
  let mut handed_on = 0
  for _ in 0..<20000 {
    let bytes = random_bytes(rng, (rng.next() % 30).to_int())
    let offset = (rng.next() % 4).to_int() - 1
    let events = receiver.push_frame(bytes[:], offset~)
    assert_true(events.length() >= 1)
    match events[0] {
      @tm.TmEvent::FrameRejected(reason~) => {
        assert_eq(events.length(), 1)
        assert_true(reason.to_string().has_prefix("tm frame: "))
      }
      @tm.TmEvent::FrameAccepted(frame~) => {
        assert_eq(frame.length(), 21)
        handed_on = handed_on + 1
      }
      other => fail("expected a frame handed on or refused, got: \{other}")
    }
  }
  let stats = receiver.stats()
  assert_eq(stats.frames, 20000L)
  assert_eq(stats.accepted, handed_on.to_int64())
  assert_eq(stats.accepted + stats.rejected, 20000L)
  assert_true(stats.octets <= 20000L * 21L)
}

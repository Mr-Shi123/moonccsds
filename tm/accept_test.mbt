// Copyright 2026 Mr-Shi123
// SPDX-License-Identifier: Apache-2.0

///|
test "an open capture accepts every channel and keeps their counts separate" {
  let acceptor = @tm.FrameAcceptor::all_channels(config=frame_config(21))
  let receiver = @tm.TmReceiver::new(acceptor~)
  for scid in [0, 1023, 42] {
    for vcid in 0..<8 {
      let wire = frame(scid~, vcid~, master_count=vcid, vc_count=99)
      let events = receiver.push_frame(wire[:])
      assert_eq(events.length(), 1)
      assert_true(events[0] is FrameAccepted(..))
    }
  }
  let stats = receiver.stats()
  assert_eq(stats.accepted, 24L)
  assert_eq(stats.master_channels.map(m => m.scid), [0, 42, 1023])
  let restricted = acceptor.with_master_channel(scid=42, vcids=[1])
  assert_false(restricted.accepts(42, 7))
  assert_true(acceptor.accepts(42, 7))
  assert_false(acceptor.accepts(1024, 1))
  let invalid = frame(scid=42, vcid=1, master_count=8, vc_count=100, version=1)
  assert_true(
    receiver.push_frame(invalid[:])[0] is FrameRejected(reason=BadVersion(..)),
  )
}

///|
test "a frame is handed on only from a spacecraft and a virtual channel management named" {
  let acceptor = known_acceptor()
  assert_eq(acceptor.scids(), [0x123])
  assert_eq(acceptor.vcids(0x123), [0, 1, 3])
  assert_eq(acceptor.vcids(0x345), [])
  assert_true(acceptor.knows_scid(0x123))
  assert_false(acceptor.knows_scid(0x345))
  assert_true(acceptor.accepts(0x123, 0))
  assert_true(acceptor.accepts(0x123, 3))
  assert_false(acceptor.accepts(0x123, 2))
  assert_false(acceptor.accepts(0x345, 1))
  // The hand-computed frame is handed on as it is, at any offset, and is the
  // frame TmFrame::parse gives.
  let taken = acceptor.accept(full[:])
  assert_eq(taken.as_bytes().to_owned(), full)
  let padded = b"\xAA" + full + b"\xBB"
  let inside = acceptor.accept(padded[:], offset=1)
  assert_eq(inside.header.vcid, 1)
  assert_eq(inside.data_field().to_owned(), b"\x61\x62\x63")
  assert_eq(inside.fecf(), Some(0xB77C))
  // A frame of a virtual channel the spacecraft does not use.
  let other_vc = frame(vcid=2, master_count=0, vc_count=0)
  try acceptor.accept(other_vc[:]) catch {
    @tm.TmFrameError::UnknownVcid(scid~, vcid~) => {
      assert_eq(scid, 0x123)
      assert_eq(vcid, 2)
    }
    other => fail("expected UnknownVcid, got: \{other}")
  } noraise {
    _ => fail("expected UnknownVcid, but the frame was handed on")
  }
  expect_error(
    () => ignore(acceptor.accept(other_vc[:])),
    "tm frame: virtual channel 2 is not one spacecraft 291 uses",
  )
  // A frame of another spacecraft.
  let other_scid = frame(vcid=1, master_count=0, vc_count=0, scid=0x345)
  expect_error(
    () => ignore(acceptor.accept(other_scid[:])),
    "tm frame: spacecraft 837 is not one of the master channels of this physical channel",
  )
  // An acceptor that was told no master channel hands nothing on.
  let empty = @tm.FrameAcceptor::new(config=full_channel())
  assert_eq(empty.scids(), [])
  assert_false(empty.accepts(0x123, 1))
  expect_error(
    () => ignore(empty.accept(full[:])),
    "tm frame: spacecraft 291 is not one of the master channels of this physical channel",
  )
}

///|
test "what is wrong with a frame is reported in the order the standard looks" {
  // All Frames Reception looks first: a frame that is not all there, or whose
  // frame error control field is wrong, is refused for that, whatever else is
  // wrong with it (section 4.3.7).
  let acceptor = @tm.FrameAcceptor::new(config=full_channel()).with_master_channel(
    scid=0x123,
    vcids=[1],
  )
  expect_error(
    () => ignore(acceptor.accept(full[:5])),
    "tm frame: 5 octets available, 21 needed",
  )
  // The hand-computed frame with two bits of its first octet flipped: its
  // transfer frame version number, its spacecraft identifier and its frame
  // error control field are all wrong, and it is the field that is reported.
  let broken = FixedArray::makei(full.length(), fn(i) { full[i] })
  broken[0] = (broken[0].to_int() ^ 0x81).to_byte()
  try acceptor.accept(Bytes::from_array(broken)[:]) catch {
    @tm.TmFrameError::CrcMismatch(expected~, computed~) => {
      assert_eq(expected, 0xB77C)
      assert_true(computed != 0xB77C)
    }
    other => fail("expected CrcMismatch, got: \{other}")
  } noraise {
    _ => fail("expected CrcMismatch, but the frame was handed on")
  }
  // Master Channel Demultiplexing looks next: the transfer frame version
  // number comes before the spacecraft identifier (section 4.3.6).
  let bad_version = frame(
    vcid=1,
    master_count=0,
    vc_count=0,
    scid=0x345,
    version=1,
  )
  expect_error(
    () => ignore(acceptor.accept(bad_version[:])),
    "tm frame: transfer frame version 1, although only 0 is defined",
  )
  // The spacecraft identifier comes before the virtual channel identifier
  // (section 4.3.4), and that before anything in the rest of the frame
  // (section 4.3.3).
  let stranger = frame(vcid=2, master_count=0, vc_count=0, scid=0x345)
  expect_error(
    () => ignore(acceptor.accept(stranger[:])),
    "tm frame: spacecraft 837 is not one of the master channels of this physical channel",
  )
  expect_error(
    () => {
      ignore(
        @tm.FrameAcceptor::new(config=frame_config(version_1.length()))
        .with_master_channel(scid=0x123, vcids=[0])
        .accept(version_1[:]),
      )
    },
    "tm frame: virtual channel 1 is not one spacecraft 291 uses",
  )
  // What is left is what TmFrame::parse refuses a frame for.
  let cases = [
    (
      flipped, "tm frame: the frame error control field holds 0x21a4, the CRC of the frame is 0xb02c",
    ),
    (tfvn_1, "tm frame: transfer frame version 1, although only 0 is defined"),
    (
      version_1, "tm frame: invalid secondary header: the version number is 1, although only 0 is defined",
    ),
    (
      version_3, "tm frame: invalid secondary header: the version number is 3, although only 0 is defined",
    ),
    (
      no_data, "tm frame: invalid secondary header: the length field is 0, although the data field holds at least one octet",
    ),
    (truncated_secondary, "tm frame: 4 octets available, 6 needed"),
    (
      no_data_field, "tm frame: the secondary header of 64 octets leaves no room for a data field in a frame of 72 octets",
    ),
  ]
  for (wire, message) in cases {
    let of_its_own = @tm.FrameAcceptor::new(config=frame_config(wire.length())).with_master_channel(
      scid=0x123,
      vcids=[1],
    )
    expect_error(() => ignore(of_its_own.accept(wire[:])), message)
  }
}

///|
test "the settings of a virtual channel belong to its master channel" {
  let with_secondary = @tm.TmVcSettings::new(
    secondary_header=@tm.FieldPresence::Present,
    secondary_header_length=6,
  )
  let acceptor = @tm.FrameAcceptor::new(config=full_channel())
    .with_master_channel(scid=0x123, vcids=[1])
    .with_master_channel(scid=0x345, vcids=[1, 2])
    .with_vc(scid=0x123, vcid=1, settings=with_secondary)
  // Spacecraft 0x123 always carries a secondary header on virtual channel 1;
  // spacecraft 0x345 signals it in each frame.
  expect_error(
    () => ignore(acceptor.accept(frame(vcid=1, master_count=0, vc_count=0)[:])),
    "tm frame: secondary header does not match the configuration: the secondary header flag is clear, but a secondary header is expected",
  )
  let of_456 = acceptor.accept(
    frame(vcid=1, master_count=0, vc_count=0, scid=0x345)[:],
  )
  assert_eq(of_456.data_field().length(), 13)
  let with_one = acceptor.accept(
    frame(vcid=1, master_count=0, vc_count=0, secondary=5)[:],
  )
  assert_eq(with_one.secondary_header().unwrap().length(), 6)
  assert_eq(
    acceptor.config_for(0x123).unwrap().settings_for(1).secondary_header_length,
    Some(6),
  )
  assert_eq(
    acceptor.config_for(0x345).unwrap().settings_for(1).secondary_header_length,
    None,
  )
  assert_true(acceptor.config_for(0x789) is None)
  // The physical channel is the same for every master channel.
  assert_eq(
    acceptor.config_for(0x345).unwrap().channel,
    acceptor.config.channel,
  )
}

///|
test "a master channel is added once and replaced" {
  let acceptor = @tm.FrameAcceptor::new(config=full_channel()).with_master_channel(
    scid=0x123,
    vcids=[3, 0, 3, 1, 0],
  )
  assert_eq(acceptor.vcids(0x123), [0, 1, 3])
  let two = acceptor.with_master_channel(scid=0x345, vcids=[])
  assert_eq(two.scids(), [0x123, 0x345])
  assert_eq(two.vcids(0x345), [])
  let replaced = two.with_master_channel(scid=0x123, vcids=[7])
  assert_eq(replaced.scids(), [0x123, 0x345])
  assert_eq(replaced.vcids(0x123), [7])
  assert_false(replaced.accepts(0x123, 1))
  // The acceptor it was made from is untouched.
  assert_eq(acceptor.vcids(0x123), [0, 1, 3])
  assert_eq(two.vcids(0x123), [0, 1, 3])
  // The list of virtual channels is the acceptor's own.
  let vcids = [0, 1]
  let own = @tm.FrameAcceptor::new(config=full_channel()).with_master_channel(
    scid=1,
    vcids~,
  )
  vcids[0] = 5
  assert_eq(own.vcids(1), [0, 1])
  // What is out of range is refused, as is a setting for a virtual channel
  // the spacecraft does not use.
  expect_error(
    () => ignore(acceptor.with_master_channel(scid=1, vcids=[0, 8])),
    "tm frame: vcid is 8, allowed range is 0 to 7",
  )
  expect_error(
    () => ignore(acceptor.with_master_channel(scid=0x400, vcids=[0])),
    "tm frame: scid is 1024, allowed range is 0 to 1023",
  )
  expect_error(
    () => {
      ignore(
        acceptor.with_vc(scid=0x123, vcid=2, settings=@tm.TmVcSettings::new()),
      )
    },
    "tm frame: virtual channel 2 is not one spacecraft 291 uses",
  )
  expect_error(
    () => {
      ignore(
        acceptor.with_vc(scid=0x345, vcid=0, settings=@tm.TmVcSettings::new()),
      )
    },
    "tm frame: spacecraft 837 is not one of the master channels of this physical channel",
  )
  assert_eq(
    acceptor.to_string(),
    "acceptor for frames of 21 octets, frame error control present; spacecraft 291: virtual channels 0,1,3",
  )
  assert_eq(
    @tm.FrameAcceptor::new(config=full_channel()).to_string(),
    "acceptor for frames of 21 octets, frame error control present",
  )
}

///|
test "every spacecraft can be a master channel" {
  let mut acceptor = @tm.FrameAcceptor::new(config=full_channel())
  for scid in 0..<=0x3FF {
    acceptor = acceptor.with_master_channel(scid~, vcids=[scid % 8])
  }
  assert_eq(acceptor.scids().length(), 1024)
  assert_true(acceptor.knows_scid(0x3FF))
  assert_true(acceptor.accepts(0x123, 3))
  assert_false(acceptor.accepts(0x123, 1))
  assert_eq(acceptor.vcids(0x345), [5])
}

///|
test "the differential frames pass an acceptor that knows their spacecraft" {
  // Every frame of the vectors is handed on by an acceptor for a channel of
  // its length that knows its spacecraft and virtual channel, as the frame
  // TmFrame::parse gives, and refused with UnknownScid by one that knows
  // another spacecraft, with UnknownVcid by one that knows its spacecraft
  // but not its virtual channel.
  let mut refused_scid = 0
  let mut refused_vcid = 0
  for (wire, frame_length, has_fecf, _) in tm_frame_vectors {
    let config = frame_config(frame_length, has_fecf~)
    let parsed = @tm.TmFrame::parse(wire[:], config~)
    let scid = parsed.header.scid
    let vcid = parsed.header.vcid
    let acceptor = @tm.FrameAcceptor::new(config~).with_master_channel(scid~, vcids=[
      vcid,
    ])
    let frame = acceptor.accept(wire[:])
    assert_eq(frame.as_bytes().to_owned(), wire)
    assert_eq(frame.layout, parsed.layout)
    let other = @tm.FrameAcceptor::new(config~).with_master_channel(
      scid=(scid + 1) % 1024,
      vcids=[vcid],
    )
    try other.accept(wire[:]) catch {
      @tm.TmFrameError::UnknownScid(scid=got) => assert_eq(got, scid)
      other => fail("expected UnknownScid, got: \{other}")
    } noraise {
      _ => fail("expected UnknownScid, but the frame was handed on")
    }
    refused_scid = refused_scid + 1
    // Of the eight virtual channels, the one the frame is on is left out.
    let rest = Array::makei(7, fn(i) { if i < vcid { i } else { i + 1 } })
    let stranger_vc = acceptor.with_master_channel(scid~, vcids=rest)
    try stranger_vc.accept(wire[:]) catch {
      @tm.TmFrameError::UnknownVcid(scid=got_scid, vcid=got_vcid) => {
        assert_eq(got_scid, scid)
        assert_eq(got_vcid, vcid)
      }
      other => fail("expected UnknownVcid, got: \{other}")
    } noraise {
      _ => fail("expected UnknownVcid, but the frame was handed on")
    }
    refused_vcid = refused_vcid + 1
  }
  assert_eq(refused_scid, 1000)
  assert_eq(refused_vcid, 1000)
}

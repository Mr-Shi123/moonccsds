// Copyright 2026 Mr-Shi123
// SPDX-License-Identifier: Apache-2.0

///|
test "a physical channel has a length every frame fits in" {
  // A frame holds at least the primary header, one octet of data and, when
  // the channel has one, the frame error control field (section 4.1.1.1).
  let shortest = @tm.TmPhysicalChannel::new(frame_length=9)
  assert_eq(shortest.frame_length, 9)
  assert_eq(shortest.has_fecf, true)
  assert_eq(
    shortest.to_string(),
    "frames of 9 octets, frame error control present",
  )
  assert_eq(
    @tm.TmPhysicalChannel::new(frame_length=7, has_fecf=false).has_fecf,
    false,
  )
  assert_eq(
    @tm.TmPhysicalChannel::new(frame_length=7, has_fecf=false).to_string(),
    "frames of 7 octets, frame error control absent",
  )
  // 2048 octets is the longest frame by default.
  assert_eq(@tm.TmPhysicalChannel::new(frame_length=2048).frame_length, 2048)
  let outside = "tm frame: the frame length "
  expect_error(
    () => ignore(@tm.TmPhysicalChannel::new(frame_length=8)),
    outside + "8 is outside the range this physical channel allows, 9 to 2048",
  )
  expect_error(
    () => ignore(@tm.TmPhysicalChannel::new(frame_length=6, has_fecf=false)),
    outside + "6 is outside the range this physical channel allows, 7 to 2048",
  )
  expect_error(
    () => ignore(@tm.TmPhysicalChannel::new(frame_length=0)),
    outside + "0 is outside the range this physical channel allows, 9 to 2048",
  )
  expect_error(
    () => ignore(@tm.TmPhysicalChannel::new(frame_length=2049)),
    outside +
    "2049 is outside the range this physical channel allows, 9 to 2048",
  )
  // A channel with longer frames has to say so.
  assert_eq(
    @tm.TmPhysicalChannel::new(frame_length=4096, max_frame_length=8192).frame_length,
    4096,
  )
  expect_error(
    () => {
      ignore(
        @tm.TmPhysicalChannel::new(frame_length=4096, max_frame_length=4095),
      )
    },
    outside +
    "4096 is outside the range this physical channel allows, 9 to 4095",
  )
}

///|
test "the settings of a virtual channel fix a secondary header length from 2 to 64 octets" {
  let fixed = @tm.TmVcSettings::new(
    secondary_header=@tm.FieldPresence::Present,
    secondary_header_length=64,
    ocf=@tm.FieldPresence::Absent,
  )
  assert_eq(
    fixed.to_string(),
    "secondary header present, 64 octets, operational control field absent",
  )
  assert_eq(fixed.secondary_header_length, Some(64))
  assert_eq(
    @tm.TmVcSettings::new(secondary_header_length=2).secondary_header_length,
    Some(2),
  )
  // Without settings, every field is taken as each frame signals it.
  assert_eq(
    @tm.TmVcSettings::new().to_string(),
    "secondary header as signalled, length as signalled, operational control field as signalled",
  )
  expect_error(
    () => ignore(@tm.TmVcSettings::new(secondary_header_length=1)),
    "tm frame: secondary_header_length is 1, allowed range is 2 to 64",
  )
  expect_error(
    () => ignore(@tm.TmVcSettings::new(secondary_header_length=65)),
    "tm frame: secondary_header_length is 65, allowed range is 2 to 64",
  )
  assert_eq(@tm.FieldPresence::Unspecified.to_string(), "as signalled")
  assert_eq(@tm.FieldPresence::Present.to_string(), "present")
  assert_eq(@tm.FieldPresence::Absent.to_string(), "absent")
}

///|
test "settings apply to every virtual channel unless one has its own" {
  let master = @tm.TmVcSettings::new(ocf=@tm.FieldPresence::Present)
  let config = @tm.TmFrameConfig::new(
    channel=@tm.TmPhysicalChannel::new(frame_length=20),
    settings=master,
  )
  assert_eq(config.strict, false)
  for vcid in 0..<8 {
    assert_eq(config.settings_for(vcid), master)
  }
  let own = @tm.TmVcSettings::new(secondary_header=@tm.FieldPresence::Absent)
  let mixed = config.with_vc(vcid=3, settings=own)
  assert_eq(mixed.settings_for(3), own)
  for vcid in [0, 1, 2, 4, 5, 6, 7] {
    assert_eq(mixed.settings_for(vcid), master)
  }
  // The configuration it was derived from is untouched.
  assert_eq(config.settings_for(3), master)
  assert_eq(
    @tm.TmFrameConfig::new(channel=config.channel, strict=true).strict,
    true,
  )
  expect_error(
    () => ignore(config.with_vc(vcid=8, settings=own)),
    "tm frame: vcid is 8, allowed range is 0 to 7",
  )
  expect_error(
    () => ignore(config.settings_for(-1)),
    "tm frame: vcid is -1, allowed range is 0 to 7",
  )
}

///|
test "resolve works out where the fields lie" {
  let config = frame_config(100)
  let plain = @tm.TmFrameHeader::new(scid=1)
  let bare = config.resolve(header=plain, secondary_header_length=0)
  assert_eq(bare.frame_length(), 100)
  assert_eq(bare.data_field_length, 92)
  assert_eq(bare.secondary_header_range(), (6, 6))
  assert_eq(bare.data_field_range(), (6, 98))
  assert_eq(bare.ocf_range(), None)
  assert_eq(bare.fecf_range(), Some((98, 100)))
  assert_eq(
    bare.to_string(),
    "frame of 100 octets: secondary header 0, data field 92, operational control field false, frame error control true",
  )
  // A secondary header of eight octets and an operational control field.
  let full = config.resolve(
    header=@tm.TmFrameHeader::new(
      scid=1,
      secondary_header_flag=true,
      ocf_flag=true,
    ),
    secondary_header_length=8,
  )
  assert_eq(full, {
    secondary_header_length: 8,
    data_field_length: 80,
    has_ocf: true,
    has_fecf: true,
  })
  assert_eq(full.frame_length(), 100)
  assert_eq(full.secondary_header_range(), (6, 14))
  assert_eq(full.data_field_range(), (14, 94))
  assert_eq(full.ocf_range(), Some((94, 98)))
  assert_eq(full.fecf_range(), Some((98, 100)))
  // Without a frame error control field the data field is two octets longer.
  let no_fecf = frame_config(100, has_fecf=false).resolve(
    header=@tm.TmFrameHeader::new(scid=1, ocf_flag=true),
    secondary_header_length=0,
  )
  assert_eq(no_fecf.data_field_length, 90)
  assert_eq(no_fecf.ocf_range(), Some((96, 100)))
  assert_eq(no_fecf.fecf_range(), None)
  assert_eq(no_fecf.frame_length(), 100)
}

///|
test "resolve checks the secondary header against the settings" {
  let plain = @tm.TmFrameHeader::new(scid=1)
  let signalled = @tm.TmFrameHeader::new(scid=1, secondary_header_flag=true)
  let expects_one = frame_config(40).with_vc(
    vcid=0,
    settings=@tm.TmVcSettings::new(secondary_header=@tm.FieldPresence::Present),
  )
  expect_error(
    () => ignore(expects_one.resolve(header=plain, secondary_header_length=0)),
    "tm frame: secondary header does not match the configuration: the secondary header flag is clear, but a secondary header is expected",
  )
  let forbids_one = frame_config(40).with_vc(
    vcid=0,
    settings=@tm.TmVcSettings::new(secondary_header=@tm.FieldPresence::Absent),
  )
  expect_error(
    () => {
      ignore(forbids_one.resolve(header=signalled, secondary_header_length=8))
    },
    "tm frame: secondary header does not match the configuration: the secondary header flag is set, but none is expected",
  )
  // The length the frame gives has to be the configured one.
  let fixed = frame_config(40).with_vc(
    vcid=0,
    settings=@tm.TmVcSettings::new(secondary_header_length=8),
  )
  assert_eq(
    fixed.resolve(header=signalled, secondary_header_length=8).secondary_header_length,
    8,
  )
  try fixed.resolve(header=signalled, secondary_header_length=6) catch {
    @tm.TmFrameError::InconsistentSecondaryHeader(fault~) =>
      assert_eq(fault, @tm.SecondaryHeaderFault::Length(value=6, configured=8))
    other => fail("expected InconsistentSecondaryHeader, got: \{other}")
  } noraise {
    _ => fail("expected InconsistentSecondaryHeader, but the call succeeded")
  }
  expect_error(
    () => ignore(fixed.resolve(header=signalled, secondary_header_length=6)),
    "tm frame: secondary header does not match the configuration: the length is 6 octets, but 8 are configured",
  )
  // The length of a frame without a secondary header is not compared.
  assert_eq(
    fixed.resolve(header=plain, secondary_header_length=0).data_field_length,
    32,
  )
  // The settings of another virtual channel do not matter.
  assert_eq(
    expects_one.settings_for(1).secondary_header,
    @tm.FieldPresence::Unspecified,
  )
}

///|
test "resolve checks the OCF flag against the settings" {
  let plain = @tm.TmFrameHeader::new(scid=1)
  let with_ocf = @tm.TmFrameHeader::new(scid=1, ocf_flag=true)
  let expects_one = frame_config(40).with_vc(
    vcid=0,
    settings=@tm.TmVcSettings::new(ocf=@tm.FieldPresence::Present),
  )
  try expects_one.resolve(header=plain, secondary_header_length=0) catch {
    @tm.TmFrameError::InconsistentFlags(fault~) =>
      assert_eq(fault, @tm.FlagFault::OcfPresence(flag=false, configured=true))
    other => fail("expected InconsistentFlags, got: \{other}")
  } noraise {
    _ => fail("expected InconsistentFlags, but the call succeeded")
  }
  expect_error(
    () => ignore(expects_one.resolve(header=plain, secondary_header_length=0)),
    "tm frame: the OCF flag is clear, but an operational control field is expected",
  )
  let forbids_one = frame_config(40).with_vc(
    vcid=0,
    settings=@tm.TmVcSettings::new(ocf=@tm.FieldPresence::Absent),
  )
  expect_error(
    () => {
      ignore(forbids_one.resolve(header=with_ocf, secondary_header_length=0))
    },
    "tm frame: the OCF flag is set, but none is expected",
  )
  assert_eq(
    expects_one.resolve(header=with_ocf, secondary_header_length=0).data_field_length,
    28,
  )
}

///|
test "a data field of at least one octet has to remain" {
  // Primary header, a secondary header of 64 octets and the frame error
  // control field leave one octet in a frame of 73 octets.
  let signalled = @tm.TmFrameHeader::new(scid=1, secondary_header_flag=true)
  assert_eq(
    frame_config(73).resolve(header=signalled, secondary_header_length=64).data_field_length,
    1,
  )
  try
    frame_config(72).resolve(header=signalled, secondary_header_length=64)
  catch {
    @tm.TmFrameError::DataFieldTooSmall(secondary_header_length~, frame_length~) => {
      assert_eq(secondary_header_length, 64)
      assert_eq(frame_length, 72)
    }
    other => fail("expected DataFieldTooSmall, got: \{other}")
  } noraise {
    _ => fail("expected DataFieldTooSmall, but the call succeeded")
  }
  expect_error(
    () => {
      ignore(
        frame_config(9).resolve(header=signalled, secondary_header_length=64),
      )
    },
    "tm frame: the secondary header of 64 octets leaves no room for a data field in a frame of 9 octets",
  )
  // An operational control field takes four of the octets that are left.
  let with_ocf = @tm.TmFrameHeader::new(
    scid=1,
    secondary_header_flag=true,
    ocf_flag=true,
  )
  assert_eq(
    frame_config(77).resolve(header=with_ocf, secondary_header_length=64).data_field_length,
    1,
  )
  expect_error(
    () => {
      ignore(
        frame_config(76).resolve(header=with_ocf, secondary_header_length=64),
      )
    },
    "tm frame: the secondary header of 64 octets leaves no room for a data field in a frame of 76 octets",
  )
}

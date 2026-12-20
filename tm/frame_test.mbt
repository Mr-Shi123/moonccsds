// Copyright 2026 Mr-Shi123
// SPDX-License-Identifier: Apache-2.0

///|
test "the hand-computed frame decodes into its fields" {
  // The frame error control field is the CRC-16/CCSDS of the nine octets
  // before it, as the reference implementation computes it.
  let config = frame_config(plain.length())
  let frame = @tm.TmFrame::parse(plain[:], config~)
  assert_eq(frame.length(), 11)
  assert_eq(frame.to_bytes(), plain)
  assert_eq(frame.as_bytes().length(), 11)
  assert_eq(
    frame.header,
    @tm.TmFrameHeader::new(
      scid=0x123,
      vcid=1,
      master_channel_frame_count=0x10,
      vc_frame_count=0x20,
    ),
  )
  assert_eq(frame.layout, {
    secondary_header_length: 0,
    data_field_length: 3,
    has_ocf: false,
    has_fecf: true,
  })
  assert_eq(frame.is_oid(), false)
  assert_eq(frame.data_field().to_owned(), b"\x01\x02\x03")
  match frame.secondary_header() {
    None => ()
    Some(_) => fail("the frame has no secondary header")
  }
  match frame.ocf() {
    None => ()
    Some(_) => fail("the frame has no operational control field")
  }
  assert_eq(frame.fecf(), Some(0x21A4))
  assert_true(frame.check_fecf())
  assert_eq(
    frame.to_string(),
    "tm transfer frame of 11 octets: tfvn=0 scid=291 vcid=1 ocf=false mc_count=16 vc_count=32 secondary_header=false sync=false packet_order=false segment_length_id=3 fhp=0 data field 3 octets",
  )
  // Octets before the frame do not count against it, and it is found at any
  // offset.
  let padded = b"\xAA\xBB" + plain + b"\xCC"
  let inside = @tm.TmFrame::parse(padded[:], offset=2, config~)
  assert_eq(inside.to_bytes(), plain)
  // The same frame on a channel without a frame error control field.
  let bare = @tm.TmFrame::parse(
    plain_body[:],
    config=frame_config(9, has_fecf=false),
  )
  assert_eq(bare.fecf(), None)
  assert_true(bare.check_fecf())
  assert_eq(bare.data_field().to_owned(), b"\x01\x02\x03")
  assert_eq(
    bare.to_string(),
    "tm transfer frame of 9 octets: tfvn=0 scid=291 vcid=1 ocf=false mc_count=16 vc_count=32 secondary_header=false sync=false packet_order=false segment_length_id=3 fhp=0 data field 3 octets",
  )
}

///|
test "a frame with a secondary header and an operational control field" {
  let config = frame_config(full.length())
  let frame = @tm.TmFrame::parse(full[:], config~)
  assert_eq(frame.layout, {
    secondary_header_length: 6,
    data_field_length: 3,
    has_ocf: true,
    has_fecf: true,
  })
  let secondary = frame.secondary_header().unwrap()
  assert_eq(secondary.version, 0)
  assert_eq(secondary.length(), 6)
  assert_eq(secondary.as_bytes().to_owned(), b"\x05\x11\x22\x33\x44\x55")
  assert_eq(secondary.data_field().to_owned(), b"\x11\x22\x33\x44\x55")
  assert_eq(
    secondary.to_string(),
    "secondary header of 6 octets, version 0, data field 1122334455",
  )
  assert_eq(frame.data_field().to_owned(), b"\x61\x62\x63")
  let ocf = frame.ocf().unwrap()
  assert_eq(ocf.raw().to_owned(), b"\x01\x20\x00\x00")
  assert_eq(ocf.is_type_2_report, false)
  assert_eq(ocf.is_sdls_report, false)
  assert_eq(
    ocf.to_string(),
    "operational control field, type-1 report, sdls=false, raw 01200000",
  )
  assert_eq(frame.fecf(), Some(0xB77C))
  assert_true(frame.check_fecf())
  assert_eq(
    frame.to_string(),
    "tm transfer frame of 21 octets: tfvn=0 scid=291 vcid=1 ocf=true mc_count=16 vc_count=32 secondary_header=true sync=false packet_order=false segment_length_id=3 fhp=0 data field 3 octets",
  )
  // The same frame without its frame error control field.
  let bare = @tm.TmFrame::parse(
    full_body[:],
    config=frame_config(full_body.length(), has_fecf=false),
  )
  assert_eq(bare.data_field().to_owned(), b"\x61\x62\x63")
  assert_eq(bare.secondary_header().unwrap().to_string(), secondary.to_string())
  assert_eq(bare.ocf().unwrap().raw().to_owned(), b"\x01\x20\x00\x00")
  assert_eq(bare.fecf(), None)
  assert_true(bare.check_fecf())
}

///|
test "a wrong frame error control field is refused" {
  // One bit of the third data octet flipped: the field still says 21 A4, the
  // CRC of the frame is now B0 2C.
  let config = frame_config(flipped.length())
  expect_error(
    () => ignore(@tm.TmFrame::parse(flipped[:], config~)),
    "tm frame: the frame error control field holds 0x21a4, the CRC of the frame is 0xb02c",
  )
  try @tm.TmFrame::parse(flipped[:], config~) catch {
    @tm.TmFrameError::CrcMismatch(expected~, computed~) => {
      assert_eq(expected, 0x21A4)
      assert_eq(computed, 0xB02C)
    }
    other => fail("expected CrcMismatch, got: \{other}")
  } noraise {
    _ => fail("expected CrcMismatch, but the call succeeded")
  }
  // A frame without the field, read on a channel that has one: the last two
  // octets of the operational control field pass for the field.
  expect_error(
    () => {
      ignore(
        @tm.TmFrame::parse(
          full_body[:],
          config=frame_config(full_body.length()),
        ),
      )
    },
    "tm frame: the frame error control field holds 0x0000, the CRC of the frame is 0x6e7e",
  )
}

///|
test "every single-bit error is caught" {
  let config = frame_config(full.length())
  // Both ways of checking the field agree: the CRC of the frame with its
  // field is zero, and the CRC of the frame without it is the field. Neither
  // holds once a bit of the frame is flipped.
  let frame = @tm.TmFrame::parse(full[:], config~)
  assert_true(frame.check_fecf())
  assert_eq(frame.fecf(), Some(0xB77C))
  let buf = FixedArray::makei(full.length(), fn(i) { full[i] })
  let mut checked = 0
  for i in 0..<full.length() {
    for bit in 0..<8 {
      buf[i] = (buf[i].to_int() ^ (1 << bit)).to_byte()
      let broken = Bytes::from_array(buf)
      // The CRC of the frame with its field, which `check_fecf` takes.
      assert_true(@crc.crc16_ccsds(broken[:]) != 0)
      try @tm.TmFrame::parse(broken[:], config~) catch {
        @tm.TmFrameError::CrcMismatch(expected~, computed~) => {
          // A flip before the field leaves it as it was and changes the CRC;
          // a flip inside it leaves the CRC and changes the field.
          assert_true(expected != computed)
          if i < full.length() - 2 {
            assert_eq(expected, 0xB77C)
            assert_true(computed != 0xB77C)
          } else {
            assert_eq(computed, 0xB77C)
          }
          checked = checked + 1
        }
        other =>
          fail("expected CrcMismatch for octet \{i} bit \{bit}, got: \{other}")
      } noraise {
        _ => fail("the frame with octet \{i} bit \{bit} flipped was accepted")
      }
      buf[i] = (buf[i].to_int() ^ (1 << bit)).to_byte()
    }
  }
  assert_eq(checked, 21 * 8)
  assert_eq(Bytes::from_array(buf), full)
}

///|
test "a secondary header is two to 64 octets long" {
  // One octet of data: the secondary header is two octets, and the data
  // field of the frame is one octet.
  let short = @tm.TmFrame::parse(
    short_secondary[:],
    config=frame_config(short_secondary.length()),
  )
  let small = short.secondary_header().unwrap()
  assert_eq(small.length(), 2)
  assert_eq(small.data_field().to_owned(), b"\x61")
  assert_eq(short.data_field().to_owned(), b"\x62")
  assert_eq(short.fecf(), Some(0x218A))
  // 63 octets of data: the secondary header is 64 octets and leaves room for
  // one octet of data in a frame of 73 octets.
  assert_eq(long_secondary.length(), 73)
  let long = @tm.TmFrame::parse(
    long_secondary[:],
    config=frame_config(long_secondary.length()),
  )
  let secondary = long.secondary_header().unwrap()
  assert_eq(secondary.length(), 64)
  assert_eq(secondary.data_field().length(), 63)
  assert_eq(secondary.data_field()[62], b'\x3F')
  assert_eq(long.data_field().to_owned(), b"\x62")
  assert_eq(long.fecf(), Some(0xF6F8))
}

///|
test "a secondary header has to be one the standard defines" {
  // The length field is the total length minus one, and the data field holds
  // at least one octet, so 0 is no length (sections 4.1.3.2.3 and 4.1.3.3.3).
  for wire in [no_data, no_data_longer] {
    let config = frame_config(wire.length())
    expect_error(
      () => ignore(@tm.TmFrame::parse(wire[:], config~)),
      "tm frame: invalid secondary header: the length field is 0, although the data field holds at least one octet",
    )
    try @tm.TmFrame::parse(wire[:], config~) catch {
      @tm.TmFrameError::InvalidSecondaryHeader(fault~) =>
        assert_eq(fault, @tm.SecondaryHeaderFault::NoData)
      other => fail("expected InvalidSecondaryHeader, got: \{other}")
    } noraise {
      _ => fail("expected InvalidSecondaryHeader, but the call succeeded")
    }
  }
  // Only the version 00 is defined (section 4.1.3.2.2.2).
  for (wire, version) in [(version_1, 1), (version_3, 3)] {
    let config = frame_config(wire.length())
    expect_error(
      () => ignore(@tm.TmFrame::parse(wire[:], config~)),
      "tm frame: invalid secondary header: the version number is \{version}, although only 0 is defined",
    )
  }
  // The secondary header on its own.
  let whole = @tm.TmSecondaryHeader::decode(
    b"\xAA\x05\x11\x22\x33\x44\x55\xBB"[:],
    offset=1,
  )
  assert_eq(whole.length(), 6)
  assert_eq(whole.data_field().to_owned(), b"\x11\x22\x33\x44\x55")
  expect_error(
    () => ignore(@tm.TmSecondaryHeader::decode(b"\x85\x61\x62\x63\x64"[:])),
    "tm frame: invalid secondary header: the version number is 2, although only 0 is defined",
  )
  expect_error(
    () => ignore(@tm.TmSecondaryHeader::decode(b"\x00\x61\x62"[:])),
    "tm frame: invalid secondary header: the length field is 0, although the data field holds at least one octet",
  )
  // A secondary header the buffer ends before: 05 asks for six octets.
  expect_too_short(
    () => ignore(@tm.TmSecondaryHeader::decode(b"\x05\x11\x22"[:])),
    6,
    3,
  )
  expect_too_short(
    () => {
      ignore(
        @tm.TmSecondaryHeader::decode(
          b"\xAA\xBB\xCC\xDD\x05\x11\x22"[:],
          offset=4,
        ),
      )
    },
    6,
    3,
  )
  expect_too_short(
    () => ignore(@tm.TmSecondaryHeader::decode(b"\x05\x11\x22"[:], offset=5)),
    1,
    0,
  )
}

///|
test "a frame with a version other than 00 is refused" {
  // The transfer frame version number is 01. The frame error control field
  // is right, so the version is what is wrong (section 4.1.2.2.2).
  let config = frame_config(tfvn_1.length())
  expect_error(
    () => ignore(@tm.TmFrame::parse(tfvn_1[:], config~)),
    "tm frame: transfer frame version 1, although only 0 is defined",
  )
  try @tm.TmFrame::parse(tfvn_1[:], config~) catch {
    @tm.TmFrameError::BadVersion(version~) => assert_eq(version, 1)
    other => fail("expected BadVersion, got: \{other}")
  } noraise {
    _ => fail("expected BadVersion, but the call succeeded")
  }
  // The header alone is decoded as it is.
  assert_eq(@tm.TmFrameHeader::decode(tfvn_1[:]).version, 1)
}

///|
test "every prefix of a frame is TooShort" {
  let config = frame_config(plain.length())
  for len in 0..<plain.length() {
    expect_too_short(
      () => ignore(@tm.TmFrame::parse(plain[:len], config~)),
      plain.length(),
      len,
    )
  }
  let padded = b"\xAA\xBB\xCC" + plain + b"\xDD"
  for len in 0..<plain.length() {
    expect_too_short(
      () => ignore(@tm.TmFrame::parse(padded[:3 + len], offset=3, config~)),
      plain.length(),
      len,
    )
  }
  expect_too_short(
    () => ignore(@tm.TmFrame::parse(padded[:], offset=-1, config~)),
    plain.length(),
    15,
  )
  expect_too_short(
    () => ignore(@tm.TmFrame::parse(padded[:], offset=100, config~)),
    plain.length(),
    0,
  )
  // The frame is found at any offset.
  let behind = @tm.TmFrame::parse(padded[:], offset=3, config~)
  assert_eq(behind.length(), plain.length())
}

///|
test "a secondary header the frame ends before is TooShort" {
  // Six octets asked for, four there; 64 asked for, three there.
  let cases = [
    (truncated_secondary, 6, 4),
    (truncated_long_secondary, 64, 3),
    (truncated_long_secondary_ocf, 64, 3),
  ]
  for (wire, needed, available) in cases {
    expect_too_short(
      () => {
        ignore(@tm.TmFrame::parse(wire[:], config=frame_config(wire.length())))
      },
      needed,
      available,
    )
  }
}

///|
test "the operational control field is read by its first two bits" {
  // C0: a Type-2 Report that is an SDLS Frame Security Report. 80: a Type-2
  // Report that is not. 01: a Type-1 Report, which holds a CLCW
  // (sections 4.1.5.4 and 4.1.5.5).
  let sdls = @tm.TmFrame::parse(
      sdls_report[:],
      config=frame_config(sdls_report.length()),
    )
    .ocf()
    .unwrap()
  assert_eq(sdls.is_type_2_report, true)
  assert_eq(sdls.is_sdls_report, true)
  assert_eq(sdls.raw().to_owned(), b"\xC0\xFF\x00\x01")
  assert_eq(
    sdls.to_string(),
    "operational control field, type-2 report, sdls=true, raw c0ff0001",
  )
  let project = @tm.TmFrame::parse(
      project_report[:],
      config=frame_config(project_report.length()),
    )
    .ocf()
    .unwrap()
  assert_eq(project.is_type_2_report, true)
  assert_eq(project.is_sdls_report, false)
  let clcw = @tm.OcfReport::decode(b"\x01\x20\x00\x00"[:])
  assert_eq(clcw.is_type_2_report, false)
  assert_eq(clcw.is_sdls_report, false)
  assert_eq(
    clcw.to_string(),
    "operational control field, type-1 report, sdls=false, raw 01200000",
  )
  // The second bit of a Type-1 Report belongs to the control word, and is
  // given as it is.
  let versioned = @tm.OcfReport::decode(b"\x40\x00\x00\x00"[:])
  assert_eq(versioned.is_type_2_report, false)
  assert_eq(versioned.is_sdls_report, true)
  let inside = @tm.OcfReport::decode(b"\xAA\x01\x20\x00\x00\xBB"[:], offset=1)
  assert_eq(inside.raw().to_owned(), b"\x01\x20\x00\x00")
  for len in 0..<4 {
    expect_too_short(
      () => ignore(@tm.OcfReport::decode(b"\x01\x20\x00\x00"[:len])),
      4,
      len,
    )
  }
}

///|
test "reserved bits are refused in strict mode and reported otherwise" {
  // The packet order flag and the segment length identifier
  // (sections 4.1.2.7.4 and 4.1.2.7.5).
  let cases = [
    (order_flag, @tm.FlagFault::PacketOrderFlag),
    (segment_length_1, @tm.FlagFault::SegmentLengthId(value=1)),
  ]
  for (wire, fault) in cases {
    // Lenient by default: the frame is parsed, and the fault can be read.
    let frame = @tm.TmFrame::parse(wire[:], config=frame_config(wire.length()))
    assert_eq(frame.data_field().to_owned(), b"\x61")
    assert_eq(frame.header.flag_faults(), [fault])
    // Strict: the frame is refused.
    try
      @tm.TmFrame::parse(
        wire[:],
        config=frame_config(wire.length(), strict=true),
      )
    catch {
      @tm.TmFrameError::InconsistentFlags(fault=got) => assert_eq(got, fault)
      other => fail("expected InconsistentFlags, got: \{other}")
    } noraise {
      _ => fail("expected InconsistentFlags, but the call succeeded")
    }
  }
  expect_error(
    () => {
      ignore(
        @tm.TmFrame::parse(
          order_flag[:],
          config=frame_config(order_flag.length(), strict=true),
        ),
      )
    },
    "tm frame: the packet order flag is set, although only 0 is defined for packets and idle data",
  )
  expect_error(
    () => {
      ignore(
        @tm.TmFrame::parse(
          segment_length_1[:],
          config=frame_config(segment_length_1.length(), strict=true),
        ),
      )
    },
    "tm frame: the segment length identifier is 1, although only 3 is defined for packets and idle data",
  )
  // Both wrong. Lenient mode reports both, the flag first; strict mode
  // refuses the frame for the flag.
  let both = @tm.TmFrame::parse(
    both_faults[:],
    config=frame_config(both_faults.length()),
  )
  assert_eq(both.header.flag_faults(), [
    @tm.FlagFault::PacketOrderFlag,
    @tm.FlagFault::SegmentLengthId(value=1),
  ])
  try
    @tm.TmFrame::parse(
      both_faults[:],
      config=frame_config(both_faults.length(), strict=true),
    )
  catch {
    @tm.TmFrameError::InconsistentFlags(fault=got) =>
      assert_eq(got, @tm.FlagFault::PacketOrderFlag)
    other => fail("expected InconsistentFlags, got: \{other}")
  } noraise {
    _ => fail("expected InconsistentFlags, but the call succeeded")
  }
  // A VCA_SDU leaves both bits undefined, so strict mode takes the frame as
  // it is.
  let lenient = @tm.TmFrame::parse(
    vca_sdu[:],
    config=frame_config(vca_sdu.length()),
  )
  assert_eq(lenient.header.sync_flag, true)
  assert_eq(lenient.header.flag_faults(), [])
  assert_eq(
    @tm.TmFrame::parse(
      vca_sdu[:],
      config=frame_config(vca_sdu.length(), strict=true),
    )
    .data_field()
    .to_owned(),
    b"\x61\x62\x63",
  )
}

///|
test "the data field holds at least one octet" {
  // A secondary header of 64 octets that fills a frame of 72 octets, and one
  // that fills a frame of 76 octets together with an operational control
  // field (section 4.1.3.3.3).
  let cases = [(no_data_field, 72), (no_data_field_ocf, 76)]
  for (wire, length) in cases {
    assert_eq(wire.length(), length)
    expect_error(
      () => ignore(@tm.TmFrame::parse(wire[:], config=frame_config(length))),
      "tm frame: the secondary header of 64 octets leaves no room for a data field in a frame of \{length} octets",
    )
    try @tm.TmFrame::parse(wire[:], config=frame_config(length)) catch {
      @tm.TmFrameError::DataFieldTooSmall(
        secondary_header_length~,
        frame_length~,
      ) => {
        assert_eq(secondary_header_length, 64)
        assert_eq(frame_length, length)
      }
      other => fail("expected DataFieldTooSmall, got: \{other}")
    } noraise {
      _ => fail("expected DataFieldTooSmall, but the call succeeded")
    }
  }
}

///|
test "the flags have to agree with the settings of the virtual channel" {
  // The frames are of virtual channel 1 (12 3x), which the configuration
  // says always carries a secondary header of six octets and an OCF.
  let settings = @tm.TmVcSettings::new(
    secondary_header=@tm.FieldPresence::Present,
    secondary_header_length=6,
    ocf=@tm.FieldPresence::Present,
  )
  let frame = @tm.TmFrame::parse(
    full[:],
    config=frame_config(full.length()).with_vc(vcid=1, settings~),
  )
  assert_eq(frame.data_field().to_owned(), b"\x61\x62\x63")
  // A frame without the secondary header the channel always carries.
  expect_error(
    () => {
      ignore(
        @tm.TmFrame::parse(
          plain[:],
          config=frame_config(plain.length()).with_vc(vcid=1, settings~),
        ),
      )
    },
    "tm frame: secondary header does not match the configuration: the secondary header flag is clear, but a secondary header is expected",
  )
  // A secondary header of two octets, where six are configured.
  expect_error(
    () => {
      ignore(
        @tm.TmFrame::parse(
          other_length[:],
          config=frame_config(other_length.length()).with_vc(vcid=1, settings~),
        ),
      )
    },
    "tm frame: secondary header does not match the configuration: the length is 2 octets, but 6 are configured",
  )
  // A frame without the OCF the channel always carries.
  expect_error(
    () => {
      ignore(
        @tm.TmFrame::parse(
          no_ocf[:],
          config=frame_config(no_ocf.length()).with_vc(vcid=1, settings~),
        ),
      )
    },
    "tm frame: the OCF flag is clear, but an operational control field is expected",
  )
  // The same frame goes through where the settings leave the OCF to the
  // frame.
  let signalled = @tm.TmVcSettings::new(
    secondary_header=@tm.FieldPresence::Present,
    secondary_header_length=6,
  )
  assert_eq(
    @tm.TmFrame::parse(
      no_ocf[:],
      config=frame_config(no_ocf.length()).with_vc(vcid=1, settings=signalled),
    )
    .data_field()
    .length(),
    15,
  )
  // Virtual channel 0 keeps the settings of the master channel, which here
  // leave everything to the frame.
  let other = @tm.TmFrame::parse(
    other_vcid[:],
    config=frame_config(other_vcid.length()).with_vc(vcid=1, settings~),
  )
  assert_eq(other.header.vcid, 0)
  assert_eq(other.data_field().to_owned(), b"\x01\x02\x03")
  // The other way round: the channel never carries an OCF or a secondary
  // header, and the frame does.
  expect_error(
    () => {
      ignore(
        @tm.TmFrame::parse(
          full[:],
          config=frame_config(full.length()).with_vc(
            vcid=1,
            settings=@tm.TmVcSettings::new(ocf=@tm.FieldPresence::Absent),
          ),
        ),
      )
    },
    "tm frame: the OCF flag is set, but none is expected",
  )
  expect_error(
    () => {
      ignore(
        @tm.TmFrame::parse(
          full[:],
          config=frame_config(full.length()).with_vc(
            vcid=1,
            settings=@tm.TmVcSettings::new(
              secondary_header=@tm.FieldPresence::Absent,
            ),
          ),
        ),
      )
    },
    "tm frame: secondary header does not match the configuration: the secondary header flag is set, but none is expected",
  )
}

///|
test "an OID frame is recognised" {
  // The first header pointer is 11111111110 (section 4.1.2.7.6.5), and the
  // data field is the start of the pseudo-random sequence of annex D.
  let frame = @tm.TmFrame::parse(oid[:], config=frame_config(oid.length()))
  assert_eq(frame.is_oid(), true)
  assert_eq(frame.header.first_header_pointer, @tm.FHP_OID)
  assert_eq(
    frame.data_field().to_owned(),
    b"\xFF\xFF\xFF\xFF\x6D\xB6\xD8\x61\x45\x1F\x11",
  )
  // The sequence runs on from one OID frame to the next.
  let sequence = @tm.OidSequence::new()
  assert_true(sequence.matches(frame.data_field()))
  assert_eq(sequence.take(9), b"\xF1\x97\x16\x72\x3C\xBE\x7E\x00\xB1")
  // An OID frame that is not filled with the sequence is still an OID frame.
  let small = @tm.TmFrame::parse(
    small_oid[:],
    config=frame_config(small_oid.length()),
  )
  assert_eq(small.is_oid(), true)
  assert_false(@tm.OidSequence::new().matches(small.data_field()))
}

///|
test "a frame prints its fields" {
  let frame = @tm.TmFrame::parse(full[:], config=frame_config(full.length()))
  assert_eq(
    frame.dump(),
    "tm transfer frame, 21 octets, not idle, frame error control 0xb77c, ok\n  12 33 10 20 98 00 05 11\n  22 33 44 55 61 62 63 01\n  20 00 00 b7 7c\n  tfvn                0\n  scid                291 (0x123)\n  vcid                1\n  ocf flag            set\n  mc frame count      16\n  vc frame count      32\n  secondary hdr flag  set\n  sync flag           clear\n  packet order flag   clear\n  segment length id   3\n  first header ptr    0\n  secondary header    6 octets at 6, 5 octets of data\n  data field          3 octets at 12\n  ocf                 01200000 (type-1 report)\n  fecf                0xb77c",
  )
  let idle = @tm.TmFrame::parse(
    small_oid[:],
    config=frame_config(small_oid.length()),
  )
  assert_eq(
    idle.dump(),
    "tm transfer frame, 9 octets, oid frame, frame error control 0x1295, ok\n  12 32 10 20 1f fe 61 12\n  95\n  tfvn                0\n  scid                291 (0x123)\n  vcid                1\n  ocf flag            clear\n  mc frame count      16\n  vc frame count      32\n  secondary hdr flag  clear\n  sync flag           clear\n  packet order flag   clear\n  segment length id   3\n  first header ptr    2046 (oid frame)\n  data field          1 octet at 6\n  ocf                 absent\n  fecf                0x1295",
  )
  // A frame whose field was tampered with is parsed on a channel without a
  // frame error control field, and says so.
  let unchecked = @tm.TmFrame::parse(
    full_body[:],
    config=frame_config(full_body.length(), has_fecf=false),
  )
  assert_true(
    unchecked
    .dump()
    .has_prefix(
      "tm transfer frame, 19 octets, not idle, no frame error control field\n",
    ),
  )
}

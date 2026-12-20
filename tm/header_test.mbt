// Copyright 2026 Mr-Shi123
// SPDX-License-Identifier: Apache-2.0

///|
test "the hand-computed primary header decodes and re-encodes" {
  // 0x1232 is 00 01000010011 001 0: version 0, spacecraft 0x123, virtual
  // channel 1 and no OCF flag (132.0-B-3 section 4.1.2.2 to 4.1.2.4). The
  // frame counts are 0x10 and 0x20. 0x1800 is 0 0 0 11 00000000000: no
  // secondary header, packets or idle data, the reserved bits as fixed, and
  // a first header pointer of 0.
  let wire = b"\x12\x32\x10\x20\x18\x00"
  let header = @tm.TmFrameHeader::decode(wire[:])
  assert_eq(header.version, 0)
  assert_eq(header.scid, 0x123)
  assert_eq(header.vcid, 1)
  assert_eq(header.ocf_flag, false)
  assert_eq(header.master_channel_frame_count, 0x10)
  assert_eq(header.vc_frame_count, 0x20)
  assert_eq(header.secondary_header_flag, false)
  assert_eq(header.sync_flag, false)
  assert_eq(header.packet_order_flag, false)
  assert_eq(header.segment_length_id, 3)
  assert_eq(header.first_header_pointer, 0)
  assert_eq(header.is_oid(), false)
  assert_eq(
    header,
    @tm.TmFrameHeader::new(
      scid=0x123,
      vcid=1,
      master_channel_frame_count=0x10,
      vc_frame_count=0x20,
    ),
  )
  assert_eq(header.encode(), wire)
  assert_eq(
    header.to_string(),
    "tfvn=0 scid=291 vcid=1 ocf=false mc_count=16 vc_count=32 secondary_header=false sync=false packet_order=false segment_length_id=3 fhp=0",
  )
}

///|
test "the two special first header pointers tell an idle frame" {
  // All ones: no packet starts in the data field (section 4.1.2.7.6.4).
  let no_start = @tm.TmFrameHeader::decode(b"\x12\x32\x10\x20\x1F\xFF"[:])
  assert_eq(no_start.first_header_pointer, @tm.FHP_NO_START)
  assert_eq(no_start.is_oid(), false)
  // All ones but the last: only idle data (section 4.1.2.7.6.5).
  let oid = @tm.TmFrameHeader::decode(b"\x12\x32\x10\x20\x1F\xFE"[:])
  assert_eq(oid.first_header_pointer, @tm.FHP_OID)
  assert_eq(oid.is_oid(), true)
  // The pointer of a frame that carries a VCA_SDU is undefined, so the same
  // value does not make it an OID frame.
  let vca_sdu = @tm.TmFrameHeader::decode(b"\x12\x32\x10\x20\x5F\xFE"[:])
  assert_eq(vca_sdu.sync_flag, true)
  assert_eq(vca_sdu.first_header_pointer, @tm.FHP_OID)
  assert_eq(vca_sdu.is_oid(), false)
  // A pointer one short of the idle value is an ordinary position.
  let last_octet = @tm.TmFrameHeader::decode(b"\x12\x32\x10\x20\x1F\xFD"[:])
  assert_eq(last_octet.first_header_pointer, 0x7FD)
  assert_eq(last_octet.is_oid(), false)
}

///|
test "every field takes its largest value" {
  let header = @tm.TmFrameHeader::decode(b"\xFF\xFF\xFF\xFF\xFF\xFF"[:])
  assert_eq(header.version, 3)
  assert_eq(header.scid, 0x3FF)
  assert_eq(header.vcid, 7)
  assert_eq(header.ocf_flag, true)
  assert_eq(header.master_channel_frame_count, 255)
  assert_eq(header.vc_frame_count, 255)
  assert_eq(header.secondary_header_flag, true)
  assert_eq(header.sync_flag, true)
  assert_eq(header.packet_order_flag, true)
  assert_eq(header.segment_length_id, 3)
  assert_eq(header.first_header_pointer, 0x7FF)
  assert_eq(header.encode(), b"\xFF\xFF\xFF\xFF\xFF\xFF")
  let none = @tm.TmFrameHeader::decode(b"\x00\x00\x00\x00\x00\x00"[:])
  assert_eq(none, @tm.TmFrameHeader::new(scid=0, vcid=0, segment_length_id=0))
}

///|
test "every prefix of the header is TooShort" {
  let wire = b"\x12\x32\x10\x20\x18\x00"
  for len in 0..<6 {
    expect_too_short(
      () => ignore(@tm.TmFrameHeader::decode(wire[:len])),
      6,
      len,
    )
  }
  // Octets before the header do not count against it, and it is found at
  // any offset.
  let padded = b"\xAA\xBB" + wire
  for len in 0..<6 {
    expect_too_short(
      () => ignore(@tm.TmFrameHeader::decode(padded[:2 + len], offset=2)),
      6,
      len,
    )
  }
  expect_too_short(
    () => ignore(@tm.TmFrameHeader::decode(padded[:], offset=-1)),
    6,
    8,
  )
  expect_too_short(
    () => ignore(@tm.TmFrameHeader::decode(padded[:], offset=100)),
    6,
    0,
  )
  let inside = @tm.TmFrameHeader::decode(padded[:], offset=2)
  assert_eq(inside.encode(), wire)
}

///|
test "new checks that every field fits its bit width" {
  let cases = [
    (
      () => ignore(@tm.TmFrameHeader::new(scid=1, version=4)),
      "tm frame: version is 4, allowed range is 0 to 3",
    ),
    (
      () => ignore(@tm.TmFrameHeader::new(scid=1, version=-1)),
      "tm frame: version is -1, allowed range is 0 to 3",
    ),
    (
      () => ignore(@tm.TmFrameHeader::new(scid=0x400)),
      "tm frame: scid is 1024, allowed range is 0 to 1023",
    ),
    (
      () => ignore(@tm.TmFrameHeader::new(scid=1, vcid=8)),
      "tm frame: vcid is 8, allowed range is 0 to 7",
    ),
    (
      () => {
        ignore(@tm.TmFrameHeader::new(scid=1, master_channel_frame_count=256))
      },
      "tm frame: master_channel_frame_count is 256, allowed range is 0 to 255",
    ),
    (
      () => ignore(@tm.TmFrameHeader::new(scid=1, vc_frame_count=-1)),
      "tm frame: vc_frame_count is -1, allowed range is 0 to 255",
    ),
    (
      () => ignore(@tm.TmFrameHeader::new(scid=1, segment_length_id=4)),
      "tm frame: segment_length_id is 4, allowed range is 0 to 3",
    ),
    (
      () => ignore(@tm.TmFrameHeader::new(scid=1, first_header_pointer=0x800)),
      "tm frame: first_header_pointer is 2048, allowed range is 0 to 2047",
    ),
  ]
  for (header, message) in cases {
    expect_error(header, message)
  }
}

///|
test "the reserved bits of the data field status are reported" {
  // For packets or idle data the packet order flag is reserved as 0 and the
  // segment length identifier is fixed at binary 11 (sections 4.1.2.7.4 and
  // 4.1.2.7.5). The status word is 0 0 0 11 00000000000, 0x1800, when both
  // are right.
  let clean = @tm.TmFrameHeader::decode(b"\x00\x00\x00\x00\x18\x00"[:])
  assert_eq(clean.flag_faults(), [])
  // 0x3800: the packet order flag set.
  let ordered = @tm.TmFrameHeader::decode(b"\x00\x00\x00\x00\x38\x00"[:])
  assert_eq(ordered.packet_order_flag, true)
  assert_eq(ordered.segment_length_id, 3)
  assert_eq(ordered.flag_faults(), [@tm.FlagFault::PacketOrderFlag])
  // 0x0800: the identifier 01.
  let segmented = @tm.TmFrameHeader::decode(b"\x00\x00\x00\x00\x08\x00"[:])
  assert_eq(segmented.segment_length_id, 1)
  assert_eq(segmented.flag_faults(), [@tm.FlagFault::SegmentLengthId(value=1)])
  // 0x0000: the identifier 00.
  let zero = @tm.TmFrameHeader::decode(b"\x00\x00\x00\x00\x00\x00"[:])
  assert_eq(zero.flag_faults(), [@tm.FlagFault::SegmentLengthId(value=0)])
  // 0x2800: both wrong, the flag first.
  let both = @tm.TmFrameHeader::decode(b"\x00\x00\x00\x00\x28\x00"[:])
  assert_eq(both.flag_faults(), [
    @tm.FlagFault::PacketOrderFlag,
    @tm.FlagFault::SegmentLengthId(value=1),
  ])
  // 0x6000: a VCA_SDU leaves both undefined.
  let vca_sdu = @tm.TmFrameHeader::decode(b"\x00\x00\x00\x00\x60\x00"[:])
  assert_eq(vca_sdu.sync_flag, true)
  assert_eq(vca_sdu.packet_order_flag, true)
  assert_eq(vca_sdu.segment_length_id, 0)
  assert_eq(vca_sdu.flag_faults(), [])
}

///|
test "encode_to writes at the offset and checks the buffer" {
  let header = @tm.TmFrameHeader::new(
    scid=0x123,
    vcid=1,
    first_header_pointer=0x456,
  )
  let buf = FixedArray::make(9, b'\xAA')
  header.encode_to(buf, offset=2)
  assert_eq(Bytes::from_array(buf), b"\xAA\xAA\x12\x32\x00\x00\x1C\x56\xAA")
  expect_too_short(() => ignore(header.encode_to(buf, offset=4)), 6, 5)
  expect_too_short(() => ignore(header.encode_to(buf, offset=-1)), 6, 9)
}

///|
test "a header prints its fields" {
  let header = @tm.TmFrameHeader::decode(b"\x12\x32\x10\x20\x1F\xFE"[:])
  assert_eq(
    header.dump(),
    "tm frame primary header, 6 octets\n  12 32 10 20 1f fe\n  tfvn                0\n  scid                291 (0x123)\n  vcid                1\n  ocf flag            clear\n  mc frame count      16\n  vc frame count      32\n  secondary hdr flag  clear\n  sync flag           clear\n  packet order flag   clear\n  segment length id   3\n  first header ptr    2046 (oid frame)",
  )
}

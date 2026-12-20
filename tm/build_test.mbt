// Copyright 2026 Mr-Shi123
// SPDX-License-Identifier: Apache-2.0

///|
test "a built frame carries the frame error control field the reference gives" {
  // The frames equal the hand-computed ones, whose frame error control
  // fields are the ones the reference implementation computes.
  let header = @tm.TmFrameHeader::new(
    scid=0x123,
    vcid=1,
    master_channel_frame_count=0x10,
    vc_frame_count=0x20,
  )
  let wire = @tm.build_tm_frame(
    header~,
    data_field=b"\x01\x02\x03",
    config=frame_config(plain.length()),
  )
  assert_eq(wire, plain)
  let full_built = @tm.build_tm_frame(
    header=@tm.TmFrameHeader::new(
      scid=0x123,
      vcid=1,
      master_channel_frame_count=0x10,
      vc_frame_count=0x20,
      secondary_header_flag=true,
      ocf_flag=true,
    ),
    data_field=b"\x61\x62\x63",
    config=frame_config(full.length()),
    secondary_header=b"\x11\x22\x33\x44\x55",
    ocf=b"\x01\x20\x00\x00",
  )
  // 05: the version 00 and the length 6 - 1; the data field of the secondary
  // header follows.
  assert_eq(full_built, full)
  let long = @tm.build_tm_frame(
    header=@tm.TmFrameHeader::new(
      scid=0x123,
      vcid=1,
      master_channel_frame_count=0x10,
      vc_frame_count=0x20,
      secondary_header_flag=true,
    ),
    data_field=b"\x61\x62\x63\x64\x65\x66\x67\x68\x69\x6A\x6B\x6C\x6D\x6E\x6F",
    config=frame_config(no_ocf.length()),
    secondary_header=b"\x11\x22\x33\x44\x55",
  )
  assert_eq(long, no_ocf)
  // On a channel without a frame error control field, the frame ends with
  // the last octet of the data field.
  assert_eq(
    @tm.build_tm_frame(
      header~,
      data_field=b"\x01\x02\x03",
      config=frame_config(plain_body.length(), has_fecf=false),
    ),
    plain_body,
  )
}

///|
test "the eight shapes of a frame build and parse back" {
  // The secondary header, the operational control field and the frame error
  // control field are each present or absent (132.0-B-3 section 4.1.1.1).
  let data = b"\x61\x62"
  let ocf = b"\x80\x00\x00\x00"
  let secondary = b"\x11\x22"
  let mut shapes = 0
  for has_secondary in [false, true] {
    for has_ocf in [false, true] {
      for has_fecf in [false, true] {
        shapes = shapes + 1
        let header = @tm.TmFrameHeader::new(
          scid=7,
          vcid=3,
          secondary_header_flag=has_secondary,
          ocf_flag=has_ocf,
        )
        let frame_length = 6 +
          (if has_secondary { 3 } else { 0 }) +
          data.length() +
          (if has_ocf { 4 } else { 0 }) +
          (if has_fecf { 2 } else { 0 })
        let config = frame_config(frame_length, has_fecf~)
        let wire = @tm.build_tm_frame(
          header~,
          data_field=data,
          config~,
          secondary_header=if has_secondary { secondary } else { b"" },
          ocf=if has_ocf { ocf } else { b"" },
        )
        assert_eq(wire.length(), frame_length)
        let frame = @tm.TmFrame::parse(wire[:], config~)
        assert_eq(frame.as_bytes().to_owned(), wire)
        assert_eq(frame.header, header)
        assert_eq(frame.data_field().to_owned(), data)
        assert_eq(frame.layout.has_ocf, has_ocf)
        assert_eq(frame.layout.has_fecf, has_fecf)
        assert_eq(
          frame.layout.secondary_header_length,
          if has_secondary {
            3
          } else {
            0
          },
        )
        match frame.secondary_header() {
          None => assert_false(has_secondary)
          Some(built) => {
            assert_true(has_secondary)
            assert_eq(built.length(), 3)
            assert_eq(built.data_field().to_owned(), secondary)
            assert_eq(built.as_bytes().to_owned(), b"\x02\x11\x22")
          }
        }
        match frame.ocf() {
          None => assert_false(has_ocf)
          Some(report) => {
            assert_true(has_ocf)
            assert_eq(report.raw().to_owned(), ocf)
            assert_true(report.is_type_2_report)
            assert_false(report.is_sdls_report)
          }
        }
        match frame.fecf() {
          None => assert_false(has_fecf)
          Some(stored) => {
            assert_true(has_fecf)
            let end = frame_length - 2
            let expected = (wire[end].to_uint16() << 8) |
              wire[end + 1].to_uint16()
            assert_eq(stored, expected)
          }
        }
        assert_true(frame.check_fecf())
      }
    }
  }
  assert_eq(shapes, 8)
}

///|
test "the builder refuses parts that do not go together" {
  let plain_header = @tm.TmFrameHeader::new(scid=1)
  let signalled = @tm.TmFrameHeader::new(scid=1, secondary_header_flag=true)
  let with_ocf = @tm.TmFrameHeader::new(scid=1, ocf_flag=true)
  // The secondary header flag and the secondary header passed.
  expect_error(
    () => {
      ignore(
        @tm.build_tm_frame(
          header=signalled,
          data_field=b"\x01",
          config=frame_config(9),
        ),
      )
    },
    "tm frame: secondary header does not match the configuration: the secondary header flag is set, but none is expected",
  )
  expect_error(
    () => {
      ignore(
        @tm.build_tm_frame(
          header=plain_header,
          data_field=b"\x01",
          config=frame_config(9),
          secondary_header=b"\x11",
        ),
      )
    },
    "tm frame: secondary header does not match the configuration: the secondary header flag is clear, but a secondary header is expected",
  )
  // The data field of a secondary header holds one to 63 octets.
  expect_error(
    () => {
      ignore(
        @tm.build_tm_frame(
          header=signalled,
          data_field=b"\x01",
          config=frame_config(72),
          secondary_header=Bytes::make(64, b'\x11'),
        ),
      )
    },
    "tm frame: secondary header data field is 64, allowed range is 1 to 63",
  )
  assert_eq(
    @tm.build_tm_frame(
      header=signalled,
      data_field=b"\x01",
      config=frame_config(73),
      secondary_header=Bytes::make(63, b'\x11'),
    ).length(),
    73,
  )
  // The OCF flag and the operational control field passed.
  expect_error(
    () => {
      ignore(
        @tm.build_tm_frame(
          header=with_ocf,
          data_field=b"\x01",
          config=frame_config(13),
        ),
      )
    },
    "tm frame: the OCF flag is set, but none is expected",
  )
  expect_error(
    () => {
      ignore(
        @tm.build_tm_frame(
          header=plain_header,
          data_field=b"\x01\x02\x03\x04\x05\x06\x07\x08\x09\x0A\x0B\x0C",
          config=frame_config(15),
          ocf=b"\x01\x20\x00\x00",
        ),
      )
    },
    "tm frame: the OCF flag is clear, but an operational control field is expected",
  )
  // The operational control field is four octets.
  expect_error(
    () => {
      ignore(
        @tm.build_tm_frame(
          header=with_ocf,
          data_field=b"\x01",
          config=frame_config(13),
          ocf=b"\x01\x20\x00",
        ),
      )
    },
    "tm frame: ocf is 3, but must be 4",
  )
  // The data field has to fill the frame.
  expect_error(
    () => {
      ignore(
        @tm.build_tm_frame(
          header=plain_header,
          data_field=b"\x01\x02",
          config=frame_config(plain.length()),
        ),
      )
    },
    "tm frame: the data field is 2 octets long, but the frame leaves room for 3",
  )
  expect_error(
    () => {
      ignore(
        @tm.build_tm_frame(
          header=plain_header,
          data_field=b"\x01\x02\x03\x04",
          config=frame_config(plain.length()),
        ),
      )
    },
    "tm frame: the data field is 4 octets long, but the frame leaves room for 3",
  )
  // The settings of the virtual channel apply as they do to parsing.
  let expects_one = frame_config(plain.length()).with_vc(
    vcid=0,
    settings=@tm.TmVcSettings::new(secondary_header=@tm.FieldPresence::Present),
  )
  expect_error(
    () => {
      ignore(
        @tm.build_tm_frame(
          header=plain_header,
          data_field=b"\x01\x02\x03",
          config=expects_one,
        ),
      )
    },
    "tm frame: secondary header does not match the configuration: the secondary header flag is clear, but a secondary header is expected",
  )
  // A data field has to remain.
  expect_error(
    () => {
      ignore(
        @tm.build_tm_frame(
          header=signalled,
          data_field=b"\x01",
          config=frame_config(12),
          secondary_header=Bytes::make(5, b'\x11'),
        ),
      )
    },
    "tm frame: the secondary header of 6 octets leaves no room for a data field in a frame of 12 octets",
  )
}

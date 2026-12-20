// Copyright 2026 Mr-Shi123
// SPDX-License-Identifier: Apache-2.0

///|
/// The fields of a frame, and the length and position of its secondary header,
/// data field, operational control field and frame error control field, in the
/// form the vectors record the reference implementation's reading in.
fn summary(frame : @tm.TmFrame) -> String {
  let header = frame.header
  let (sh_start, sh_end) = frame.layout.secondary_header_range()
  let (data_start, data_end) = frame.layout.data_field_range()
  let none = "-"
  let secondary = if sh_end > sh_start {
    "\{sh_end - sh_start}@\{sh_start}"
  } else {
    none
  }
  let ocf = match frame.layout.ocf_range() {
    None => none
    Some((start, end)) => "\{end - start}@\{start}"
  }
  let fecf = match frame.layout.fecf_range() {
    None => none
    Some((start, end)) => "\{end - start}@\{start}"
  }
  "len=\{frame.length()} tfvn=\{header.version} scid=\{header.scid} vcid=\{header.vcid} ocf=\{header.ocf_flag} mc=\{header.master_channel_frame_count} vc=\{header.vc_frame_count} sync=\{header.sync_flag} order=\{header.packet_order_flag} slen=\{header.segment_length_id} fhp=\{header.first_header_pointer} sh=\{secondary} data=\{data_end - data_start}@\{data_start} ocf=\{ocf} fecf=\{fecf}"
}

///|
test "TM frame parsing agrees with spacepackets 0.32.0 on 1000 frames" {
  // The vectors are frames the reference implementation packs, with what it
  // reads back from them. The reference implementation does not look at the
  // reserved bits, so strict mode is compared with the faults the header
  // reports.
  assert_eq(tm_frame_vectors.length(), 1000)
  let mut reserved_bits_right = 0
  let mut reserved_bits_wrong = 0
  for (wire, frame_length, has_fecf, expected) in tm_frame_vectors {
    let config = frame_config(frame_length, has_fecf~)
    let frame = @tm.TmFrame::parse(wire[:], config~)
    assert_eq(summary(frame), expected)
    // The frame is a view of the octets it was parsed from, wherever they
    // lie; the copy no longer depends on them.
    assert_eq(frame.as_bytes().to_owned(), wire)
    assert_eq(frame.length(), frame_length)
    assert_eq(frame.layout.frame_length(), frame_length)
    let padded = b"\x5A" + wire + b"\xA5"
    let inside = @tm.TmFrame::parse(padded[:], offset=1, config~)
    assert_eq(inside.as_bytes().to_owned(), wire)
    assert_eq(inside.to_bytes(), wire)
    // Every accessor gives the octets of the frame at the place the summary
    // names.
    let (_, data_end) = frame.layout.data_field_range()
    let (sh_start, sh_end) = frame.layout.secondary_header_range()
    assert_eq(sh_start, 6)
    assert_eq(frame.data_field().to_owned(), wire[sh_end:data_end].to_owned())
    match frame.secondary_header() {
      None => assert_eq(sh_start, sh_end)
      Some(secondary) => {
        assert_eq(secondary.version, 0)
        assert_eq(
          secondary.as_bytes().to_owned(),
          wire[sh_start:sh_end].to_owned(),
        )
        assert_eq(
          secondary.data_field().to_owned(),
          wire[sh_start + 1:sh_end].to_owned(),
        )
      }
    }
    match frame.layout.ocf_range() {
      None => {
        assert_eq(frame.layout.has_ocf, false)
        assert_true(frame.ocf() is None)
      }
      Some((start, end)) => {
        assert_eq(end - start, 4)
        assert_eq(
          frame.ocf().unwrap().raw().to_owned(),
          wire[start:end].to_owned(),
        )
      }
    }
    match frame.layout.fecf_range() {
      None => {
        assert_eq(has_fecf, false)
        assert_eq(frame.fecf(), None)
        assert_eq(expected.has_suffix("fecf=-"), true)
      }
      Some((start, end)) => {
        assert_eq(has_fecf, true)
        assert_eq(end, frame_length)
        let stored = (wire[start].to_uint16() << 8) |
          wire[start + 1].to_uint16()
        assert_eq(frame.fecf(), Some(stored))
        // The field holds the CRC of the frame without it, as the reference
        // implementation checks it.
        assert_eq(@crc.crc16_ccsds(wire[:start]), stored)
      }
    }
    assert_eq(frame.check_fecf(), true)
    assert_eq(
      frame.is_oid(),
      frame.header.first_header_pointer == @tm.FHP_OID &&
      !frame.header.sync_flag,
    )
    // Strict mode takes exactly the frames whose reserved bits are as the
    // standard fixes them.
    let faults = frame.header.flag_faults()
    let strict = frame_config(frame_length, has_fecf~, strict=true)
    let strict_frame = try @tm.TmFrame::parse(wire[:], config=strict) catch {
      @tm.TmFrameError::InconsistentFlags(fault~) => {
        assert_eq(fault, faults[0])
        None
      }
      other => fail("expected InconsistentFlags, got: \{other}")
    } noraise {
      parsed => Some(parsed)
    }
    match strict_frame {
      None => {
        assert_true(faults.length() > 0)
        reserved_bits_wrong = reserved_bits_wrong + 1
      }
      Some(parsed) => {
        assert_eq(faults, [])
        assert_eq(summary(parsed), expected)
        reserved_bits_right = reserved_bits_right + 1
      }
    }
    // The primary header encodes back to its six octets, and the builder
    // gives the octets the reference implementation packed.
    assert_eq(frame.header.encode(), wire[0:6].to_owned())
    let secondary_header = match frame.secondary_header() {
      None => b""
      Some(secondary) => secondary.data_field().to_owned()
    }
    let ocf = match frame.ocf() {
      None => b""
      Some(report) => report.raw().to_owned()
    }
    assert_eq(
      @tm.build_tm_frame(
        header=frame.header,
        data_field=frame.data_field().to_owned(),
        config~,
        secondary_header~,
        ocf~,
      ),
      wire,
    )
  }
  // Frames of both kinds are among the vectors.
  assert_true(reserved_bits_right > 300)
  assert_true(reserved_bits_wrong > 100)
}

///|
test "a flipped bit is caught where the reference implementation catches it, on 200 frames" {
  assert_eq(tm_bad_crc_vectors.length(), 200)
  for (wire, frame_length) in tm_bad_crc_vectors {
    assert_eq(wire.length(), frame_length)
    // The frame error control field is checked before anything else in the
    // frame is, so a frame whose header was hit by the flipped bits is
    // refused for the field all the same.
    let (expected, computed) = crc_mismatch(
      wire[:],
      config=frame_config(frame_length),
    )
    // The error names the field as the frame carries it.
    let end = wire.length() - 2
    assert_eq(
      expected,
      (wire[end].to_uint16() << 8) | wire[end + 1].to_uint16(),
    )
    assert_true(computed != expected)
  }
}

///|
test "every prefix of a frame is TooShort, as the reference implementation refuses it" {
  // The prefixes of frames of 11, 21, 73 and 200 octets.
  assert_eq(tm_truncated_vectors.length(), 305)
  for (buffer, frame_length, available) in tm_truncated_vectors {
    assert_eq(buffer.length(), available)
    assert_true(available < frame_length)
    expect_too_short(
      () => {
        ignore(@tm.TmFrame::parse(buffer[:], config=frame_config(frame_length)))
      },
      frame_length,
      available,
    )
  }
}

///|
test "frames the reference implementation lets through are refused as the standard asks" {
  // What the reference implementation makes of each frame is on record: it
  // takes the frame, or refuses it for another reason. This package refuses
  // each of them, for one of five reasons.
  assert_eq(tm_divergent_vectors.length(), 20)
  let prefixes = [
    "tm frame: invalid secondary header: the version number is", "tm frame: invalid secondary header: the length field is 0",
    "tm frame: transfer frame version", "tm frame: the secondary header of",
  ]
  // The fifth reason is a secondary header that is not all there.
  let counts = Array::make(prefixes.length() + 1, 0)
  let mut taken = 0
  let mut refused = 0
  for
    (wire, frame_length, has_fecf, reference, expected) in tm_divergent_vectors {
    // The buffer holds the whole frame, or only its first octets.
    assert_true(wire.length() <= frame_length)
    if reference.has_prefix("ok ") {
      taken = taken + 1
    } else {
      assert_true(reference.has_prefix("BytesTooShortError("))
      refused = refused + 1
    }
    let mut kind = prefixes.length()
    for i in 0..<prefixes.length() {
      if expected.has_prefix(prefixes[i]) {
        kind = i
      }
    }
    if kind == prefixes.length() {
      assert_true(expected.has_prefix("tm frame: "))
      assert_true(expected.contains(" octets available, "))
      assert_true(expected.has_suffix(" needed"))
    }
    counts[kind] = counts[kind] + 1
    expect_error(
      () => {
        ignore(
          @tm.TmFrame::parse(
            wire[:],
            config=frame_config(frame_length, has_fecf~),
          ),
        )
      },
      expected,
    )
  }
  // Three other versions and two empty secondary headers, three other
  // transfer frame version numbers, four frames without a data field, and
  // eight whose secondary header is not all there.
  assert_eq(counts, [3, 2, 3, 4, 8])
  // The reference implementation refuses the two of the last eight that have
  // an operational control field; it takes the other eighteen.
  assert_eq(taken, 18)
  assert_eq(refused, 2)
}

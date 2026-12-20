// Copyright 2026 Mr-Shi123
// SPDX-License-Identifier: Apache-2.0

///|
test "hand-computed CUC time code decodes and re-encodes" {
  // P-field 0x1E = 0 001 11 10: no extension, CUC with the 1958 epoch, four
  // octets of basic time and two of fractional time (301.0-B-4
  // section 3.2.2). The basic time 0x00003039 is 12345 seconds, that is
  // 3 h 25 min 45 s into 1958-01-01; the fraction 0x8000 is 32768/65536 of a
  // second, half a second.
  let wire = b"\x1E\x00\x00\x30\x39\x80\x00"
  let (stamp, consumed) = @timecode.CucTime::decode(wire[:])
  assert_eq(consumed, 7)
  assert_eq(
    stamp.layout,
    @timecode.CucLayout::new(basic_octets=4, fractional_octets=2),
  )
  assert_eq(stamp.preamble_octets, 1)
  assert_eq(stamp.mission_bits, 0)
  assert_eq(stamp.basic, 12345UL)
  assert_eq(stamp.fractional, b"\x80\x00")
  assert_eq(stamp.to_parts(), (12345UL, b"\x80\x00"))
  assert_eq(stamp.length(), 7)
  assert_eq(stamp.encode(), wire)
  assert_eq(stamp.to_string(), "CUC 1958-01-01T03:25:45.500 TAI")
  assert_eq(stamp.to_milliseconds_since_epoch(), 12345500L)
  assert_eq(stamp.to_nanoseconds_since_epoch(), 12345500000000L)
  // 1958-01-01 lies 378,691,200,000 ms before the Unix epoch, and CUC counts
  // on TAI. The offset to pass is TAI - UTC; without one the result stays on
  // TAI.
  assert_eq(stamp.to_unix_milliseconds(tai_minus_utc_seconds=0), -378678854500L)
  assert_eq(
    stamp.to_unix_milliseconds(tai_minus_utc_seconds=37),
    -378678891500L,
  )
  assert_eq(
    stamp.to_unix_nanoseconds(tai_minus_utc_seconds=37),
    -378678891500000000L,
  )
  assert_eq(
    stamp.to_civil_date(tai_minus_utc_seconds=37),
    @timecode.CivilDate::new(year=1958, month=1, day=1),
  )
  // Packed again from its parts, the time code is the same.
  assert_eq(
    @timecode.CucTime::new(
      layout=stamp.layout,
      basic=12345UL,
      fractional=b"\x80\x00",
    ),
    stamp,
  )
}

///|
test "the longest time code uses the extension octet" {
  // Seven octets of basic time and ten of fractional time are the most there
  // can be, 19 octets with the P-field. Only one split fits two octets:
  //   0x9F = 1 001 11 11: the extension octet follows; four octets of basic
  //                        time, three of fractional time,
  //   0x7C = 0  11 111 00: three more of basic time, seven more of fractional
  //                        time, and no mission bits.
  let field = b"\x01\x02\x03\x04\x05\x06\x07\xF0\xE0\xD0\xC0\xB0\xA0\x90\x80\x70\x60"
  let wire = b"\x9F\x7C" + field
  let (stamp, consumed) = @timecode.CucTime::decode(wire[:])
  assert_eq(consumed, 19)
  assert_eq(stamp.length(), 19)
  assert_eq(stamp.preamble_octets, 2)
  assert_eq(
    stamp.layout,
    @timecode.CucLayout::new(basic_octets=7, fractional_octets=10),
  )
  assert_eq(stamp.basic, 0x01020304050607UL)
  assert_eq(stamp.fractional.length(), 10)
  assert_eq(stamp.encode(), wire)
  assert_eq(stamp.to_milliseconds_since_epoch(), 283686952306183940L)
  assert_eq(
    stamp.to_unix_milliseconds(tai_minus_utc_seconds=37),
    283686573614946940L,
  )
  // The same time in nanoseconds needs 78 bits.
  expect_overflow(() => ignore(stamp.to_nanoseconds_since_epoch()))
  // Built from its parts, it comes out the same way.
  assert_eq(
    @timecode.CucTime::new(
      layout=stamp.layout,
      basic=0x01020304050607UL,
      fractional=field[7:].to_owned(),
    ),
    stamp,
  )
}

///|
test "the two octets of the P-field may count the lengths either way" {
  // Five octets of basic time and five of fractional time. The first octet
  // counts up to four octets of basic time and three of fractional time; the
  // rest is counted in the extension octet, and the standard leaves open
  // which octet counts what.
  let field = b"\x00\x00\x00\x00\x2A\xFF\xFF\xFF\xFF\xFF"
  //   0x9F = 1 001 11 11 and 0x28 = 0 001 010 00
  let full = b"\x9F\x28" + field
  //   0x95 = 1 001 01 01 and 0x70 = 0 011 100 00
  let split = b"\x95\x70" + field
  // Mission bits live in the two last bits of the extension octet.
  //   0x2B = 0 001 010 11
  let mission = b"\x9F\x2B" + field
  let (a, consumed_a) = @timecode.CucTime::decode(full[:])
  let (b, _) = @timecode.CucTime::decode(split[:])
  let (c, consumed_c) = @timecode.CucTime::decode(mission[:])
  assert_eq(consumed_a, 12)
  assert_eq(consumed_c, 12)
  assert_eq(
    a.layout,
    @timecode.CucLayout::new(basic_octets=5, fractional_octets=5),
  )
  assert_eq(b.layout, a.layout)
  assert_eq(c.layout, a.layout)
  assert_eq(a.basic, 42UL)
  assert_eq(b.basic, 42UL)
  assert_eq(c.basic, 42UL)
  assert_eq(a.preamble_octets, 2)
  assert_eq(a.mission_bits, 0)
  assert_eq(c.mission_bits, 3)
  assert_eq(a.fractional, b.fractional)
  assert_eq(a.fractional, c.fractional)
  // Each one encodes back to the octets it came from.
  assert_eq(a.encode(), full)
  assert_eq(b.encode(), split)
  assert_eq(c.encode(), mission)
  // An extension octet that adds nothing is kept as well.
  let idle = b"\x9E\x00\x00\x00\x30\x39\x80\x00"
  let (d, _) = @timecode.CucTime::decode(idle[:])
  assert_eq(d.preamble_octets, 2)
  assert_eq(d.basic, 12345UL)
  assert_eq(d.encode(), idle)
}

///|
test "every length of basic and fractional time decodes, whichever octet counts it" {
  for basic_octets = 1; basic_octets <= 7; basic_octets = basic_octets + 1 {
    for fractional_octets = 0
        fractional_octets <= 10
        fractional_octets = fractional_octets + 1 {
      // The first octet leaves the extension octet as much as it can carry:
      // from five octets of basic time on, the first counts one to three and
      // the extension three; from eight octets of fractional time on, the
      // first counts one to three and the extension seven.
      let basic_here = if basic_octets > 4 {
        basic_octets - 4
      } else {
        basic_octets - 1
      }
      let fractional_here = if fractional_octets > 7 {
        fractional_octets - 7
      } else if fractional_octets > 3 {
        3
      } else {
        fractional_octets
      }
      let first = 0x80 | 0x10 | (basic_here << 2) | fractional_here
      let second = ((basic_octets - 1 - basic_here) << 5) |
        ((fractional_octets - fractional_here) << 2)
      let field = Bytes::makei(basic_octets + fractional_octets, i => {
        (i * 7 + 3).to_byte()
      })
      let wire = Bytes::make(1, first.to_byte()) +
        Bytes::make(1, second.to_byte()) +
        field
      let (stamp, consumed) = @timecode.CucTime::decode(wire[:])
      assert_eq(consumed, 2 + basic_octets + fractional_octets)
      assert_eq(
        stamp.layout,
        @timecode.CucLayout::new(basic_octets~, fractional_octets~),
      )
      assert_eq(stamp.preamble_octets, 2)
      assert_eq(stamp.basic, read_big_endian(field[:basic_octets]))
      assert_eq(stamp.fractional, field[basic_octets:].to_owned())
      assert_eq(stamp.encode(), wire)
      // The same lengths in one octet where they fit.
      if basic_octets <= 4 && fractional_octets <= 3 {
        let single = Bytes::make(
            1,
            (0x10 | ((basic_octets - 1) << 2) | fractional_octets).to_byte(),
          ) +
          field
        let (short, consumed_short) = @timecode.CucTime::decode(single[:])
        assert_eq(consumed_short, 1 + field.length())
        assert_eq(short.preamble_octets, 1)
        assert_eq(short.layout, stamp.layout)
        assert_eq(short.basic, stamp.basic)
        assert_eq(short.fractional, stamp.fractional)
        assert_eq(short.encode(), single)
      }
    }
  }
}

///|
/// The octets as a big-endian count.
fn read_big_endian(octets : BytesView) -> UInt64 {
  let mut value = 0UL
  for octet in octets {
    value = (value << 8) | octet.to_uint64()
  }
  value
}

///|
test "a time field without its P-field is read by the layout the caller gives" {
  let layout = @timecode.CucLayout::new(basic_octets=4, fractional_octets=2)
  let (stamp, consumed) = @timecode.CucTime::decode(
    b"\x00\x00\x30\x39\x80\x00"[:],
    layout~,
  )
  assert_eq(consumed, 6)
  assert_eq(stamp.preamble_octets, 0)
  assert_eq(stamp.length(), 6)
  assert_eq(stamp.basic, 12345UL)
  assert_eq(stamp.encode(), b"\x00\x00\x30\x39\x80\x00")
  assert_eq(stamp.to_string(), "CUC 1958-01-01T03:25:45.500 TAI")
  // The layout names the epoch, so there is nothing left to ask for.
  let anchored = @timecode.CucLayout::new(
    basic_octets=2,
    epoch=@timecode.TimeEpoch::Agency(unix_millis=0L),
  )
  let (later, _) = @timecode.CucTime::decode(b"\x04\xD2"[:], layout=anchored)
  assert_eq(later.to_milliseconds_since_epoch(), 1234000L)
  assert_eq(later.to_unix_milliseconds(tai_minus_utc_seconds=0), 1234000L)
  assert_eq(
    later.to_string(),
    "CUC 1970-01-01T00:20:34.000, agency-defined epoch",
  )
  assert_eq(later.preamble_octets, 0)
  // The layout is the caller's to get right: octets are never second-guessed.
  let (other, _) = @timecode.CucTime::decode(
    b"\x1E\x00\x00\x30\x39\x80\x00"[:],
    layout=@timecode.CucLayout::new(basic_octets=1, fractional_octets=2),
  )
  assert_eq(other.basic, 0x1EUL)
  assert_eq(other.fractional, b"\x00\x00")
}

///|
test "every truncated prefix of a time code is TooShort" {
  let wire = b"\x9F\x7C\x01\x02\x03\x04\x05\x06\x07\xF0\xE0\xD0\xC0\xB0\xA0\x90\x80\x70\x60"
  for len = 0; len < wire.length(); len = len + 1 {
    // One octet is enough to see that the P-field has two, and the second
    // says how long the time field is.
    let needed = if len == 0 { 1 } else if len == 1 { 2 } else { 19 }
    expect_too_short(
      () => ignore(@timecode.CucTime::decode(wire[:len])),
      needed,
      len,
    )
  }
  // Octets before the time code do not count against it, and it is found
  // at any offset.
  let padded = b"\xAA\xBB\xCC" + wire
  expect_too_short(
    () => ignore(@timecode.CucTime::decode(padded[:10], offset=3)),
    19,
    7,
  )
  expect_too_short(
    () => ignore(@timecode.CucTime::decode(padded[:], offset=-1)),
    1,
    22,
  )
  expect_too_short(
    () => ignore(@timecode.CucTime::decode(padded[:], offset=100)),
    1,
    0,
  )
  let (inside, consumed_inside) = @timecode.CucTime::decode(padded[:], offset=3)
  assert_eq(consumed_inside, 19)
  assert_eq(inside.encode(), wire)
  // The same with a layout from the caller: the whole time field is needed.
  let layout = @timecode.CucLayout::new(basic_octets=7, fractional_octets=10)
  expect_too_short(
    () => ignore(@timecode.CucTime::decode(wire[:5], layout~)),
    17,
    5,
  )
  expect_too_short(
    () => ignore(@timecode.CucTime::decode(wire[:], offset=-1, layout~)),
    17,
    19,
  )
  let (whole, consumed) = @timecode.CucTime::decode(wire[2:], layout~)
  assert_eq(consumed, 17)
  assert_eq(whole.basic, 0x01020304050607UL)
}

///|
test "P-fields of other time codes are UnknownTimeCode" {
  // 001 and 010 are the two CUC identifications. 100 is CDS, 101 CCS,
  // 110 an agency-defined code, and 000, 011 and 111 are reserved.
  for id = 0; id < 8; id = id + 1 {
    if id != 1 && id != 2 {
      let first = (id << 4) | 0x0E
      expect_error(
        () => {
          ignore(@timecode.CucTime::decode(Bytes::make(1, first.to_byte())[:]))
        },
        "time code: unknown time code identification \{id}",
      )
    }
  }
  // Reserved identifications are refused before anything else is looked at.
  expect_error(
    () => ignore(@timecode.CucTime::decode(b"\x30\x00\x00\x00\x00\x00\x00"[:])),
    "time code: unknown time code identification 3",
  )
}

///|
test "a P-field that goes on into a third octet is PreambleTooLong" {
  // 0x90 = 1 001 0000 and 0x80: the extension octet says one more follows,
  // which no recommended time code has.
  expect_error(
    () => ignore(@timecode.CucTime::decode(b"\x90\x80\x00"[:])),
    "time code: the P-field goes on into an octet the time code does not define",
  )
  expect_error(
    () => ignore(@timecode.CucTime::decode(b"\xA0\xFF\x00\x00\x00\x00\x00"[:])),
    "time code: the P-field goes on into an octet the time code does not define",
  )
}

///|
test "an agency-defined epoch is where the caller says" {
  // P-field 0x20 = 0 010 0000: CUC with an agency-defined epoch and one
  // octet of basic time.
  let wire = b"\x20\x07"
  expect_error(
    () => ignore(@timecode.CucTime::decode(wire[:])),
    "time code: the epoch is agency-defined, so its offset from the Unix epoch must be given",
  )
  let (stamp, consumed) = @timecode.CucTime::decode(
    wire[:],
    agency_epoch_unix_millis=1000000L,
  )
  assert_eq(consumed, 2)
  assert_eq(
    stamp.layout.epoch,
    @timecode.TimeEpoch::Agency(unix_millis=1000000L),
  )
  assert_eq(stamp.to_milliseconds_since_epoch(), 7000L)
  assert_eq(stamp.to_unix_milliseconds(tai_minus_utc_seconds=0), 1007000L)
  // The offset passed is subtracted, whatever the epoch.
  assert_eq(stamp.to_unix_milliseconds(tai_minus_utc_seconds=37), 970000L)
  assert_eq(stamp.to_unix_nanoseconds(tai_minus_utc_seconds=37), 970000000000L)
  assert_eq(
    stamp.to_string(),
    "CUC 1970-01-01T00:16:47.000, agency-defined epoch",
  )
  assert_eq(stamp.encode(), wire)
  // An offset is ignored where the P-field names the 1958 epoch.
  let (ccsds, _) = @timecode.CucTime::decode(
    b"\x1E\x00\x00\x30\x39\x80\x00"[:],
    agency_epoch_unix_millis=1000000L,
  )
  assert_eq(ccsds.layout.epoch, @timecode.TimeEpoch::Ccsds)
  assert_eq(ccsds.to_unix_milliseconds(tai_minus_utc_seconds=0), -378678854500L)
  assert_eq(@timecode.TimeEpoch::Ccsds.to_unix_millis(), -378691200000L)
  assert_eq(
    @timecode.TimeEpoch::Agency(unix_millis=-631152000000L).to_unix_millis(),
    -631152000000L,
  )
}

///|
/// A time code with the 1958 epoch for `basic` seconds and the fraction.
fn cuc(
  basic : UInt64,
  basic_octets : Int32,
  fraction : Bytes,
) -> @timecode.CucTime raise @timecode.TimecodeError {
  let layout = @timecode.CucLayout::new(
    basic_octets~,
    fractional_octets=fraction.length(),
  )
  let wire = @timecode.CucTime::new(layout~, basic~, fractional=fraction).encode()
  let (stamp, _) = @timecode.CucTime::decode(wire[:])
  stamp
}

///|
test "the fraction is cut off at milliseconds and at nanoseconds" {
  // 0x0001/0x10000 of a second is 15.26 microseconds: no millisecond, and
  // 15258 nanoseconds once cut off.
  let tick = cuc(0UL, 4, b"\x00\x01")
  assert_eq(tick.to_milliseconds_since_epoch(), 0L)
  assert_eq(tick.to_nanoseconds_since_epoch(), 15258L)
  assert_eq(
    tick.to_string(),
    "CUC 1958-01-01T00:00:00.000 + 0x0001/0x10000 s TAI",
  )
  // Ten octets resolve less than a picosecond; 999,999,999 ns is the most
  // that is below a second.
  let deep = cuc(0UL, 1, b"\xFF\xFF\xFF\xFF\xFF\xFF\xFF\xFF\xFF\xFF")
  assert_eq(deep.to_nanoseconds_since_epoch(), 999999999L)
  assert_eq(deep.to_milliseconds_since_epoch(), 999L)
  assert_eq(
    deep.to_string(),
    "CUC 1958-01-01T00:00:00.999 + 0xffffffffffffffffffff/0x100000000000000000000 s TAI",
  )
  let half = cuc(0UL, 1, b"\x80\x00\x00\x00\x00\x00\x00\x00\x00\x00")
  assert_eq(half.to_nanoseconds_since_epoch(), 500000000L)
  assert_eq(half.to_string(), "CUC 1958-01-01T00:00:00.500 TAI")
}

///|
test "conversions report what does not fit in 64 bits" {
  // The largest basic time, 2^56 - 1 seconds, is too long for 64 bits of
  // milliseconds, and all the more of nanoseconds.
  let largest = cuc(0xFFFFFFFFFFFFFFUL, 7, b"")
  assert_eq(largest.basic, 72057594037927935UL)
  expect_overflow(() => ignore(largest.to_milliseconds_since_epoch()))
  expect_overflow(() => ignore(largest.to_nanoseconds_since_epoch()))
  expect_overflow(() => {
    ignore(largest.to_unix_milliseconds(tai_minus_utc_seconds=37))
  })
  expect_overflow(() => {
    ignore(largest.to_unix_nanoseconds(tai_minus_utc_seconds=37))
  })
  expect_error(
    () => ignore(largest.to_civil_date(tai_minus_utc_seconds=37)),
    "time code: the value does not fit in 64 bits",
  )
  assert_eq(
    largest.to_string(),
    "CUC basic=72057594037927935, fractional=0x0, epoch 1958-01-01",
  )

  // 9,223,372,036,854,775 seconds are the last whose milliseconds fit. The
  // octet 0xCE adds 804 of the 807 milliseconds left; 0xCF adds 808.
  let last = cuc(9223372036854775UL, 7, b"\x00")
  assert_eq(last.to_milliseconds_since_epoch(), 9223372036854775000L)
  let nearly = cuc(9223372036854775UL, 7, b"\xCE")
  assert_eq(nearly.to_milliseconds_since_epoch(), 9223372036854775804L)
  expect_overflow(() => {
    ignore(cuc(9223372036854775UL, 7, b"\xCF").to_milliseconds_since_epoch())
  })
  expect_overflow(() => {
    ignore(cuc(9223372036854776UL, 7, b"\x00").to_milliseconds_since_epoch())
  })

  // 9,223,372,036 seconds are the last whose nanoseconds fit; 0x02 adds
  // 7,812,500 of the 8,547,758 nanoseconds left, 0xE0 adds 875,000,000.
  assert_eq(
    cuc(9223372036UL, 5, b"\x00").to_nanoseconds_since_epoch(),
    9223372036000000000L,
  )
  assert_eq(
    cuc(9223372036UL, 5, b"\x02").to_nanoseconds_since_epoch(),
    9223372036007812500L,
  )
  expect_overflow(() => {
    ignore(cuc(9223372036UL, 5, b"\xE0").to_nanoseconds_since_epoch())
  })
  expect_overflow(() => {
    ignore(cuc(9223372037UL, 5, b"\x00").to_nanoseconds_since_epoch())
  })

  // What does not fit from the epoch fits from the Unix epoch, which lies
  // 378,691,200,000 ms earlier, so the conversion goes through.
  let early = cuc(9223372036854776UL, 7, b"\x00")
  expect_overflow(() => ignore(early.to_milliseconds_since_epoch()))
  assert_eq(
    early.to_unix_milliseconds(tai_minus_utc_seconds=37),
    9223371658163539000L,
  )
  assert_eq(
    early.to_unix_milliseconds(tai_minus_utc_seconds=0),
    9223371658163576000L,
  )
  // That is about 292,000 years from now: beyond what a date can name.
  expect_error(
    () => ignore(early.to_civil_date(tai_minus_utc_seconds=37)),
    "time code: 106751986784 days from 1970-01-01 is outside the years 1 to 9999",
  )
  // With the agency-defined epoch 37 seconds after that, it no longer fits.
  let layout = @timecode.CucLayout::new(
    basic_octets=7,
    epoch=@timecode.TimeEpoch::Agency(unix_millis=37000L),
  )
  let shifted = @timecode.CucTime::new(layout~, basic=9223372036854776UL)
  expect_overflow(() => {
    ignore(shifted.to_unix_milliseconds(tai_minus_utc_seconds=0))
  })
}

///|
test "new checks the parts against the layout" {
  expect_error(
    () => ignore(@timecode.CucLayout::new(basic_octets=0)),
    "time code: basic_octets is 0, allowed range is 1 to 7",
  )
  expect_error(
    () => ignore(@timecode.CucLayout::new(basic_octets=8)),
    "time code: basic_octets is 8, allowed range is 1 to 7",
  )
  expect_error(
    () => ignore(@timecode.CucLayout::new(basic_octets=1, fractional_octets=11)),
    "time code: fractional_octets is 11, allowed range is 0 to 10",
  )
  assert_eq(
    @timecode.CucLayout::new(basic_octets=7, fractional_octets=10).length(),
    17,
  )
  let layout = @timecode.CucLayout::new(basic_octets=4, fractional_octets=2)
  expect_error(
    () => ignore(@timecode.CucTime::new(layout~, basic=1UL, fractional=b"\x80")),
    "time code: the layout has 2 octets of fractional time, but 1 were passed",
  )
  expect_error(
    () => ignore(@timecode.CucTime::new(layout~, basic=1UL)),
    "time code: the layout has 2 octets of fractional time, but 0 were passed",
  )
  expect_error(
    () => {
      ignore(
        @timecode.CucTime::new(
          layout~,
          basic=0x100000000UL,
          fractional=b"\x80\x00",
        ),
      )
    },
    "time code: basic is 4294967296, which does not fit; the largest value is 4294967295",
  )
  expect_error(
    () => {
      ignore(
        @timecode.CucTime::new(
          layout~,
          basic=1UL,
          fractional=b"\x80\x00",
          mission_bits=4,
        ),
      )
    },
    "time code: mission_bits is 4, allowed range is 0 to 3",
  )
  expect_error(
    () => {
      ignore(
        @timecode.CucTime::new(
          layout~,
          basic=1UL,
          fractional=b"\x80\x00",
          preamble_octets=3,
        ),
      )
    },
    "time code: preamble_octets is 3, allowed range is 0 to 2",
  )
  // The layout says how many octets the basic time takes, leading zeros or not.
  assert_eq(
    @timecode.CucTime::new(layout~, basic=12345UL, fractional=b"\x80\x00").encode(),
    b"\x1E\x00\x00\x30\x39\x80\x00",
  )
  assert_eq(
    @timecode.CucTime::new(layout~, basic=7UL, fractional=b"\x00\x00").encode(),
    b"\x1E\x00\x00\x00\x07\x00\x00",
  )
  // No fractional time at all.
  assert_eq(
    @timecode.CucTime::new(
      layout=@timecode.CucLayout::new(basic_octets=2),
      basic=0x1234UL,
    ).encode(),
    b"\x14\x12\x34",
  )
  // A layout longer than the first octet can say needs the extension octet,
  // and so do mission bits.
  let long = @timecode.CucTime::new(
    layout=@timecode.CucLayout::new(basic_octets=5, fractional_octets=5),
    basic=42UL,
    fractional=b"\xFF\xFF\xFF\xFF\xFF",
  )
  assert_eq(long.preamble_octets, 2)
  assert_eq(long.encode(), b"\x9F\x28\x00\x00\x00\x00\x2A\xFF\xFF\xFF\xFF\xFF")
  let mission = @timecode.CucTime::new(
    layout~,
    basic=1UL,
    fractional=b"\x80\x00",
    mission_bits=3,
  )
  assert_eq(mission.preamble_octets, 2)
  assert_eq(mission.encode(), b"\x9E\x03\x00\x00\x00\x01\x80\x00")
  // Without a P-field, the octets are the time field alone.
  let bare = @timecode.CucTime::new(
    layout~,
    basic=1UL,
    fractional=b"\x80\x00",
    preamble_octets=0,
  )
  assert_eq(bare.preamble_octets, 0)
  assert_eq(bare.length(), 6)
  assert_eq(bare.encode(), b"\x00\x00\x00\x01\x80\x00")
  // Mission bits cannot travel without the extension octet.
  assert_eq(
    @timecode.CucTime::new(
      layout~,
      basic=1UL,
      fractional=b"\x80\x00",
      mission_bits=1,
      preamble_octets=0,
    ).preamble_octets,
    0,
  )
}

///|
test "encode_to writes at the offset and checks the buffer" {
  let stamp = @timecode.CucTime::new(
    layout=@timecode.CucLayout::new(basic_octets=4, fractional_octets=2),
    basic=12345UL,
    fractional=b"\x80\x00",
  )
  let buf = FixedArray::make(10, b'\xFF')
  assert_eq(stamp.encode_to(buf, offset=2), 7)
  assert_eq(Bytes::from_array(buf), b"\xFF\xFF\x1E\x00\x00\x30\x39\x80\x00\xFF")
  expect_too_short(() => ignore(stamp.encode_to(buf, offset=4)), 7, 6)
  let small = FixedArray::make(6, b'\x00')
  expect_too_short(() => ignore(stamp.encode_to(small)), 7, 6)
  expect_too_short(() => ignore(stamp.encode_to(buf, offset=-1)), 7, 10)
}

///|
test "random octets decode or fail, and what decodes encodes back" {
  let rng = { state: 0x2545F4914F6CDD1D, }
  for _ in 0..<20000 {
    let bytes = random_bytes(rng, (rng.next() % 22).to_int())
    let offset = (rng.next() % 4).to_int() - 1
    let decoded = try
      @timecode.CucTime::decode(
        bytes[:],
        offset~,
        agency_epoch_unix_millis=-631152000000L,
      )
    catch {
      _ => None
    } noraise {
      (stamp, consumed) => Some((stamp, consumed))
    }
    match decoded {
      None => ()
      Some((stamp, consumed)) => {
        let start = if offset < 0 { 0 } else { offset }
        assert_eq(stamp.length(), consumed)
        assert_eq(stamp.encode(), bytes[start:start + consumed].to_owned())
        // Read again by the layout that was found, the time field is the same.
        let (again, used) = @timecode.CucTime::decode(
          bytes[:],
          offset=start + stamp.preamble_octets,
          layout=stamp.layout,
        )
        assert_eq(used, consumed - stamp.preamble_octets)
        assert_eq(again.basic, stamp.basic)
        assert_eq(again.fractional, stamp.fractional)
        // Whatever the octets, the conversions either answer or raise.
        let _ = stamp.to_milliseconds_since_epoch() catch { _ => 0L }
        let _ = stamp.to_unix_milliseconds(tai_minus_utc_seconds=-37) catch {
          _ => 0L
        }
        ignore(stamp.to_string())
      }
    }
  }
}

///|
test "a fraction means the same with zero octets added after it" {
  let rng = { state: 0x13198A2E03707344, }
  for _ in 0..<3000 {
    let basic_octets = (rng.next() % 7).to_int() + 1
    let fractional_octets = (rng.next() % 10).to_int()
    let fraction = random_bytes(rng, fractional_octets)
    let width = if basic_octets < 4 { basic_octets } else { 4 }
    let basic = rng.next() >> (64 - 8 * width)
    let short = cuc(basic, basic_octets, fraction)
    let long = cuc(basic, basic_octets, fraction + b"\x00")
    assert_eq(
      long.to_nanoseconds_since_epoch(),
      short.to_nanoseconds_since_epoch(),
    )
    assert_eq(
      long.to_milliseconds_since_epoch(),
      short.to_milliseconds_since_epoch(),
    )
    assert_eq(
      long.to_unix_milliseconds(tai_minus_utc_seconds=37),
      short.to_unix_milliseconds(tai_minus_utc_seconds=37),
    )
  }
}

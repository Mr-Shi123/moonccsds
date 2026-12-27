// Copyright 2026 Mr-Shi123
// SPDX-License-Identifier: Apache-2.0

///|
test "hand-computed CDS time codes decode and re-encodes" {
  // P-field 0x41 = 0 100 0 0 01: no extension, CDS, the 1958 epoch, a 16-bit
  // day segment and a 16-bit submillisecond segment (301.0-B-4
  // section 3.3.2). Day 0x111F is 4383, which is 1970-01-01; 0x05265818 is
  // 86,399,000 ms of day, one second before midnight; 500 us is half a
  // millisecond.
  let wire = b"\x41\x11\x1F\x05\x26\x58\x18\x01\xF4"
  let (stamp, consumed) = @timecode.CdsTime::decode(wire[:])
  assert_eq(consumed, 9)
  assert_eq(
    stamp.layout,
    @timecode.CdsLayout::new(
      submillisecond_segment=@timecode.SubmillisecondSegment::Bits16,
    ),
  )
  assert_eq(stamp.preamble_octets, 1)
  assert_eq(stamp.length(), 9)
  assert_eq(stamp.day, 4383U)
  assert_eq(stamp.ms_of_day, 86399000U)
  assert_eq(stamp.submilliseconds, 500U)
  assert_eq(stamp.to_parts(), (4383U, 86399000U, 500U))
  assert_eq(stamp.encode(), wire)
  assert_eq(stamp.to_string(), "CDS 1970-01-01T23:59:59.000 + 500 us UTC")
  assert_eq(stamp.to_milliseconds_since_epoch(), 378777599000L)
  assert_eq(stamp.to_nanoseconds_since_epoch(), 378777599000500000L)
  assert_eq(stamp.to_unix_milliseconds(), 86399000L)
  assert_eq(stamp.to_unix_nanoseconds(), 86399000500000L)
  assert_eq(
    stamp.to_civil_date(),
    @timecode.CivilDate::new(year=1970, month=1, day=1),
  )
  // Packed again from its parts, the time code is the same.
  assert_eq(
    @timecode.CdsTime::new(
      layout=stamp.layout,
      day=4383U,
      ms_of_day=86399000U,
      submilliseconds=500U,
    ),
    stamp,
  )

  // The same second without a submillisecond segment: P-field 0x40, seven
  // octets. This is the only form the reference implementation knows.
  let short = b"\x40\x11\x1F\x05\x26\x58\x18"
  let (plain, consumed_short) = @timecode.CdsTime::decode(short[:])
  assert_eq(consumed_short, 7)
  assert_eq(plain.layout, @timecode.CdsLayout::new())
  assert_eq(plain.submilliseconds, 0U)
  assert_eq(plain.length(), 7)
  assert_eq(plain.encode(), short)
  assert_eq(plain.to_milliseconds_since_epoch(), 378777599000L)
  assert_eq(plain.to_nanoseconds_since_epoch(), 378777599000000000L)
  assert_eq(plain.to_unix_milliseconds(), 86399000L)
  assert_eq(plain.to_string(), "CDS 1970-01-01T23:59:59.000 UTC")
}

///|
test "every layout decodes from its P-field and re-encodes byte for byte" {
  // P-field: the extension flag 0, the identification 100, one bit for the
  // epoch, one for the width of the day segment and two for the
  // submillisecond segment (section 3.3.2).
  let segments = [
    (0, @timecode.SubmillisecondSegment::Absent, b""),
    (1, @timecode.SubmillisecondSegment::Bits16, b"\x01\x39"),
    (2, @timecode.SubmillisecondSegment::Bits32, b"\x07\x5B\xCD\x15"),
  ]
  for agency in [0, 1] {
    for day_bits in [16, 24] {
      for (sub_bits, segment, tail) in segments {
        let first = 0x40 |
          (agency << 3) |
          ((day_bits - 16) >> 3 << 2) |
          sub_bits
        let day = if day_bits == 16 { b"\x11\x1F" } else { b"\x00\x11\x1F" }
        let wire = Bytes::make(1, first.to_byte()) +
          day +
          b"\x05\x26\x58\x18" +
          tail
        let (stamp, consumed) = @timecode.CdsTime::decode(
          wire[:],
          agency_epoch_unix_millis=0L,
        )
        assert_eq(consumed, wire.length())
        assert_eq(stamp.preamble_octets, 1)
        assert_eq(stamp.length(), wire.length())
        let epoch = if agency == 1 {
          @timecode.TimeEpoch::Agency(unix_millis=0L)
        } else {
          @timecode.TimeEpoch::Ccsds
        }
        assert_eq(
          stamp.layout,
          @timecode.CdsLayout::new(
            day_bits~,
            submillisecond_segment=segment,
            epoch~,
          ),
        )
        assert_eq(stamp.day, 4383U)
        assert_eq(stamp.ms_of_day, 86399000U)
        assert_eq(stamp.layout.length(), wire.length() - 1)
        assert_eq(stamp.encode(), wire)
        // 1958-01-01, or 1970-01-01 for the agency-defined one, puts day
        // 4383 on 1970-01-01 and on 1982-01-01.
        let offset = if agency == 1 { 0L } else { -378691200000L }
        assert_eq(stamp.to_unix_milliseconds(), offset + 378777599000L)
        assert_eq(
          stamp.to_civil_date().to_string(),
          if agency == 1 {
            "1982-01-01"
          } else {
            "1970-01-01"
          },
        )
      }
    }
  }
}

///|
test "CDS uses microseconds or picoseconds within a millisecond" {
  let (one, _) = @timecode.CdsTime::decode(
    b"\x41\x00\x00\x00\x00\x00\x01\x00\x01"[:],
  )
  assert_eq(one.to_milliseconds_since_epoch(), 1L)
  assert_eq(one.to_nanoseconds_since_epoch(), 1001000L)
  assert_eq(one.to_string(), "CDS 1958-01-01T00:00:00.001 + 1 us UTC")
  let (many, _) = @timecode.CdsTime::decode(
    b"\x41\x00\x00\x00\x00\x00\x01\x03\xe7"[:],
  )
  assert_eq(many.to_nanoseconds_since_epoch(), 1999000L)
  let (fine, _) = @timecode.CdsTime::decode(
    b"\x42\x00\x00\x00\x00\x00\x01\x3b\x9a\xc9\xff"[:],
  )
  assert_eq(
    fine.layout.submillisecond_segment,
    @timecode.SubmillisecondSegment::Bits32,
  )
  assert_eq(fine.to_nanoseconds_since_epoch(), 1999999L)
  assert_eq(fine.to_string(), "CDS 1958-01-01T00:00:00.001 + 999999999 ps UTC")
  let (partial, _) = @timecode.CdsTime::decode(
    b"\x42\x00\x00\x00\x00\x00\x00\x07\x5b\xcd\x15"[:],
  )
  assert_eq(partial.to_nanoseconds_since_epoch(), 123456L)
}

///|
test "CDS rejects submilliseconds that reach the next millisecond" {
  expect_error(
    () => {
      ignore(
        @timecode.CdsTime::decode(b"\x41\x00\x00\x00\x00\x00\x00\x03\xe8"[:]),
      )
    },
    "time code: submilliseconds is 1000, which does not fit; the largest value is 999",
  )
  let wire = b"\x42\x00\x00\x00\x00\x00\x00\x3b\x9a\xca\x00"
  let message = "time code: submilliseconds is 1000000000, which does not fit; the largest value is 999999999"
  expect_error(() => ignore(@timecode.CdsTime::decode(wire[:])), message)
  let layout = @timecode.CdsLayout::new(submillisecond_segment=Bits32)
  expect_error(
    () => ignore(@timecode.CdsTime::decode(wire[1:], layout~)),
    message,
  )
  expect_error(
    () => {
      ignore(
        @timecode.CdsTime::new(
          layout~,
          day=0U,
          ms_of_day=0U,
          submilliseconds=1000000000U,
        ),
      )
    },
    message,
  )
}

///|
test "a time field without its P-field is read by the layout the caller gives" {
  let layout = @timecode.CdsLayout::new(
    day_bits=24,
    submillisecond_segment=@timecode.SubmillisecondSegment::Bits32,
  )
  let field = b"\x00\x11\x1F\x05\x26\x58\x18\x07\x5B\xCD\x15"
  let (stamp, consumed) = @timecode.CdsTime::decode(field[:], layout~)
  assert_eq(consumed, 11)
  assert_eq(stamp.preamble_octets, 0)
  assert_eq(stamp.length(), 11)
  assert_eq(stamp.day, 4383U)
  assert_eq(stamp.submilliseconds, 123456789U)
  assert_eq(stamp.encode(), field)
  assert_eq(stamp.to_unix_milliseconds(), 86399000L)
  // The layout names the epoch, so nothing is left to ask for.
  let anchored = @timecode.CdsLayout::new(
    epoch=@timecode.TimeEpoch::Agency(unix_millis=-631152000000L),
  )
  let (stamp2, _) = @timecode.CdsTime::decode(
    b"\x11\x1F\x05\x26\x58\x18"[:],
    layout=anchored,
  )
  assert_eq(stamp2.to_unix_milliseconds(), -631152000000L + 378777599000L)
  assert_eq(stamp2.layout.epoch, anchored.epoch)
}

///|
test "every truncated prefix of a time code is TooShort" {
  // P-field 0x46 = 0 100 0 1 10: 24-bit day, 32-bit submilliseconds, so
  // twelve octets.
  let wire = b"\x46\xFF\xFF\xFF\x05\x26\x5B\xFF\x3B\x9A\xC9\xFF"
  assert_eq(wire.length(), 12)
  for len = 0; len < wire.length(); len = len + 1 {
    let needed = if len == 0 { 1 } else { 12 }
    expect_too_short(
      () => ignore(@timecode.CdsTime::decode(wire[:len])),
      needed,
      len,
    )
  }
  // Octets before the time code do not count against it, and it is found at
  // any offset.
  let padded = b"\xAA\xBB\xCC" + wire
  expect_too_short(
    () => ignore(@timecode.CdsTime::decode(padded[:8], offset=3)),
    12,
    5,
  )
  expect_too_short(
    () => ignore(@timecode.CdsTime::decode(padded[:], offset=-1)),
    1,
    15,
  )
  expect_too_short(
    () => ignore(@timecode.CdsTime::decode(padded[:], offset=100)),
    1,
    0,
  )
  let (inside, consumed_inside) = @timecode.CdsTime::decode(padded[:], offset=3)
  assert_eq(consumed_inside, 12)
  assert_eq(inside.encode(), wire)
  // The same with a layout from the caller: the whole time field is needed.
  let layout = @timecode.CdsLayout::new(
    day_bits=24,
    submillisecond_segment=@timecode.SubmillisecondSegment::Bits32,
  )
  expect_too_short(
    () => ignore(@timecode.CdsTime::decode(wire[:5], layout~)),
    11,
    5,
  )
  expect_too_short(
    () => ignore(@timecode.CdsTime::decode(wire[:], offset=-1, layout~)),
    11,
    12,
  )
  let (whole, consumed) = @timecode.CdsTime::decode(wire[1:], layout~)
  assert_eq(consumed, 11)
  assert_eq(whole.day, 0xFFFFFFU)
  assert_eq(whole.submilliseconds, 999999999U)
}

///|
test "P-fields of other time codes are UnknownTimeCode" {
  // 100 is the CDS identification. 001 and 010 are CUC, 101 CCS, 110 an
  // agency-defined code, and 000, 011 and 111 are reserved.
  for id = 0; id < 8; id = id + 1 {
    if id != 4 {
      let first = (id << 4) | 0x0F
      expect_error(
        () => {
          ignore(@timecode.CdsTime::decode(Bytes::make(1, first.to_byte())[:]))
        },
        "time code: unknown time code identification \{id}",
      )
    }
  }
}

///|
test "the reserved submillisecond length is refused" {
  // Bits 6-7 of the P-field: 00 none, 01 16 bits, 10 32 bits, 11 reserved.
  expect_error(
    () => ignore(@timecode.CdsTime::decode(b"\x43\x11\x1F\x05\x26\x58\x18"[:])),
    "time code: the submillisecond segment length 11 is reserved",
  )
  // With an agency-defined epoch and a 24-bit day segment as well.
  expect_error(
    () => ignore(@timecode.CdsTime::decode(b"\x4F\x11\x1F\x05\x26\x58\x18"[:])),
    "time code: the submillisecond segment length 11 is reserved",
  )
}

///|
test "a P-field that goes on is PreambleTooLong" {
  // 0xC0 = 1 100 0000: the extension flag is set, and CDS has no second
  // P-field octet.
  expect_error(
    () => {
      ignore(@timecode.CdsTime::decode(b"\xC0\x00\x00\x00\x00\x00\x00\x00"[:]))
    },
    "time code: the P-field goes on into an octet the time code does not define",
  )
}

///|
test "milliseconds of day are checked against annex A" {
  // 86,400,000 is the first millisecond of a leap second.
  let leap = b"\x40\x11\x1F\x05\x26\x5C\x00"
  expect_error(
    () => ignore(@timecode.CdsTime::decode(leap[:])),
    "time code: 86400000 milliseconds of day, 86399999 at most",
  )
  // A decoder told to expect a positive leap second reads it.
  let (stamp, _) = @timecode.CdsTime::decode(
    leap[:],
    max_ms_of_day=@timecode.MAX_MS_OF_DAY_LEAP,
  )
  assert_eq(stamp.ms_of_day, 86400000U)
  assert_eq(stamp.to_milliseconds_since_epoch(), 378777600000L)
  // In Unix time the leap second is the first second of the next day, and
  // the date is still the day of the time code.
  assert_eq(stamp.to_unix_milliseconds(), 86400000L)
  assert_eq(
    stamp.to_civil_date(),
    @timecode.CivilDate::new(year=1970, month=1, day=1),
  )
  assert_eq(stamp.to_string(), "CDS 1970-01-01T23:59:60.000 UTC")
  // The last millisecond of the leap second, and the first one after it.
  let (last, _) = @timecode.CdsTime::decode(
    b"\x40\x11\x1F\x05\x26\x5F\xE7"[:],
    max_ms_of_day=@timecode.MAX_MS_OF_DAY_LEAP,
  )
  assert_eq(last.ms_of_day, 86400999U)
  assert_eq(last.to_string(), "CDS 1970-01-01T23:59:60.999 UTC")
  expect_error(
    () => {
      ignore(
        @timecode.CdsTime::decode(
          b"\x40\x11\x1F\x05\x26\x5F\xE8"[:],
          max_ms_of_day=@timecode.MAX_MS_OF_DAY_LEAP,
        ),
      )
    },
    "time code: 86401000 milliseconds of day, 86400999 at most",
  )
  // A negative leap second leaves the day one second short.
  expect_error(
    () => {
      ignore(
        @timecode.CdsTime::decode(
          b"\x40\x11\x1F\x05\x26\x58\x18"[:],
          max_ms_of_day=86398999,
        ),
      )
    },
    "time code: 86399000 milliseconds of day, 86398999 at most",
  )
  // The limit itself is checked, so that a day stays a day.
  expect_error(
    () => ignore(@timecode.CdsTime::decode(leap[:], max_ms_of_day=-1)),
    "time code: max_ms_of_day is -1, allowed range is 0 to 86400999",
  )
  expect_error(
    () => ignore(@timecode.CdsTime::decode(leap[:], max_ms_of_day=86401000)),
    "time code: max_ms_of_day is 86401000, allowed range is 0 to 86400999",
  )
}

///|
test "times before 1970 are counted forward from 1958-01-01" {
  // The start of the CCSDS epoch.
  let (start, _) = @timecode.CdsTime::decode(b"\x40\x00\x00\x00\x00\x00\x00"[:])
  assert_eq(start.day, 0U)
  assert_eq(start.to_milliseconds_since_epoch(), 0L)
  assert_eq(start.to_unix_milliseconds(), -378691200000L)
  assert_eq(start.to_unix_nanoseconds(), -378691200000000000L)
  assert_eq(start.to_string(), "CDS 1958-01-01T00:00:00.000 UTC")
  assert_eq(@timecode.CCSDS_EPOCH_UNIX_MILLIS, -378691200000L)
  assert_eq(@timecode.CCSDS_EPOCH_UNIX_DAYS, 4383)
  // The last second of 1969: day 4382, 86,399,000 ms of day.
  let (eve, _) = @timecode.CdsTime::decode(b"\x40\x11\x1E\x05\x26\x58\x18"[:])
  assert_eq(eve.day, 4382U)
  assert_eq(eve.to_unix_milliseconds(), -1000L)
  assert_eq(eve.to_unix_nanoseconds(), -1000000000L)
  assert_eq(eve.to_civil_date().to_string(), "1969-12-31")
  assert_eq(eve.to_string(), "CDS 1969-12-31T23:59:59.000 UTC")
  // One millisecond before the Unix epoch, and half a millisecond before it.
  let (last, _) = @timecode.CdsTime::decode(b"\x40\x11\x1E\x05\x26\x5B\xFF"[:])
  assert_eq(last.to_unix_milliseconds(), -1L)
  assert_eq(last.to_unix_nanoseconds(), -1000000L)
  let (half, _) = @timecode.CdsTime::decode(
    b"\x41\x11\x1E\x05\x26\x5B\xFF\x01\xF4"[:],
  )
  assert_eq(half.to_unix_milliseconds(), -1L)
  assert_eq(half.to_unix_nanoseconds(), -500000L)
}

///|
test "the largest time code converts as far as 64 bits reach" {
  // P-field 0x46 = 0 100 0 1 10: 24-bit day, 32-bit submilliseconds.
  let wire = b"\x46\xFF\xFF\xFF\x05\x26\x5B\xFF\x3B\x9A\xC9\xFF"
  let (stamp, consumed) = @timecode.CdsTime::decode(wire[:])
  assert_eq(consumed, 12)
  assert_eq(stamp.day, 16777215U)
  assert_eq(stamp.to_milliseconds_since_epoch(), 1449551462399999L)
  assert_eq(stamp.to_unix_milliseconds(), 1449172771199999L)
  // In nanoseconds that is 1.45 × 10^21, and the limit is 9.22 × 10^18.
  expect_overflow(() => ignore(stamp.to_nanoseconds_since_epoch()))
  expect_overflow(() => ignore(stamp.to_unix_nanoseconds()))
  // Day 16,772,832 after 1970-01-01 is in the year 47,894, beyond what a
  // date can name.
  expect_error(
    () => ignore(stamp.to_civil_date()),
    "time code: 16772832 days from 1970-01-01 is outside the years 1 to 9999",
  )
  assert_eq(
    stamp.to_string(),
    "CDS day=16777215, ms_of_day=86399999, submilliseconds=999999999, epoch 1958-01-01",
  )
  // The first day whose nanoseconds since the epoch do not fit is day
  // 106,752. P-field 0x44 = 0 100 0 1 00: a 24-bit day segment.
  let (fits, _) = @timecode.CdsTime::decode(
    b"\x44\x01\xA0\xFF\x00\x00\x00\x00"[:],
  )
  assert_eq(fits.day, 106751U)
  assert_eq(fits.to_nanoseconds_since_epoch(), 9223286400000000000L)
  let (spills, _) = @timecode.CdsTime::decode(
    b"\x44\x01\xA1\x00\x00\x00\x00\x00"[:],
  )
  assert_eq(spills.day, 106752U)
  expect_overflow(() => ignore(spills.to_nanoseconds_since_epoch()))
  // From the Unix epoch, 4383 days earlier, they fit again.
  assert_eq(spills.to_unix_nanoseconds(), 8844681600000000000L)
  assert_eq(spills.to_civil_date().to_string(), "2250-04-12")
}

///|
test "an agency-defined epoch is where the caller says" {
  // P-field 0x48 = 0 100 1 0 00: CDS with an agency-defined epoch.
  let wire = b"\x48\x00\x00\x05\x26\x5B\xFF"
  expect_error(
    () => ignore(@timecode.CdsTime::decode(wire[:])),
    "time code: the epoch is agency-defined, so its offset from the Unix epoch must be given",
  )
  // The epoch 1950-01-01 is 2922 days, 631,152,000,000 ms, before the CCSDS
  // epoch.
  let (stamp, _) = @timecode.CdsTime::decode(
    wire[:],
    agency_epoch_unix_millis=-631152000000L,
  )
  assert_eq(
    stamp.layout.epoch,
    @timecode.TimeEpoch::Agency(unix_millis=-631152000000L),
  )
  assert_eq(stamp.to_milliseconds_since_epoch(), 86399999L)
  assert_eq(stamp.to_unix_milliseconds(), -631065600001L)
  assert_eq(
    stamp.to_civil_date(),
    @timecode.CivilDate::new(year=1950, month=1, day=1),
  )
  assert_eq(
    stamp.to_string(),
    "CDS 1950-01-01T23:59:59.999, agency-defined epoch",
  )
  assert_eq(stamp.encode(), wire)
  // The offset is ignored where the P-field names the 1958 epoch.
  let (ccsds, _) = @timecode.CdsTime::decode(
    b"\x40\x00\x00\x00\x00\x00\x00"[:],
    agency_epoch_unix_millis=-631152000000L,
  )
  assert_eq(ccsds.layout.epoch, @timecode.TimeEpoch::Ccsds)
  assert_eq(ccsds.to_unix_milliseconds(), -378691200000L)
}

///|
test "new checks the parts against the layout" {
  expect_error(
    () => ignore(@timecode.CdsLayout::new(day_bits=32)),
    "time code: day_bits is 32, allowed range is 16 to 24",
  )
  expect_error(
    () => ignore(@timecode.CdsLayout::new(day_bits=0)),
    "time code: day_bits is 0, allowed range is 16 to 24",
  )
  let layout = @timecode.CdsLayout::new(
    submillisecond_segment=@timecode.SubmillisecondSegment::Bits16,
  )
  let stamp = @timecode.CdsTime::new(
    layout~,
    day=4383U,
    ms_of_day=86400000U,
    submilliseconds=500U,
    max_ms_of_day=@timecode.MAX_MS_OF_DAY_LEAP,
  )
  assert_eq(stamp.encode(), b"\x41\x11\x1F\x05\x26\x5C\x00\x01\xF4")
  expect_error(
    () => {
      ignore(@timecode.CdsTime::new(layout~, day=4383U, ms_of_day=86400000U))
    },
    "time code: 86400000 milliseconds of day, 86399999 at most",
  )
  expect_error(
    () => ignore(@timecode.CdsTime::new(layout~, day=65536U, ms_of_day=0U)),
    "time code: day is 65536, which does not fit; the largest value is 65535",
  )
  expect_error(
    () => {
      ignore(
        @timecode.CdsTime::new(
          layout~,
          day=1U,
          ms_of_day=0U,
          submilliseconds=0x10000U,
        ),
      )
    },
    "time code: submilliseconds is 65536, which does not fit; the largest value is 999",
  )
  // Without a submillisecond segment there is nothing to hold one.
  expect_error(
    () => {
      ignore(
        @timecode.CdsTime::new(
          layout=@timecode.CdsLayout::new(),
          day=1U,
          ms_of_day=0U,
          submilliseconds=1U,
        ),
      )
    },
    "time code: submilliseconds is 1, which does not fit; the largest value is 0",
  )
  expect_error(
    () => {
      ignore(
        @timecode.CdsTime::new(layout~, day=1U, ms_of_day=0U, preamble_octets=2),
      )
    },
    "time code: preamble_octets is 2, allowed range is 0 to 1",
  )
  expect_error(
    () => {
      ignore(
        @timecode.CdsTime::new(
          layout~,
          day=1U,
          ms_of_day=0U,
          max_ms_of_day=86401000,
        ),
      )
    },
    "time code: max_ms_of_day is 86401000, allowed range is 0 to 86400999",
  )
  // Without the P-field, the octets are the time field alone.
  assert_eq(
    @timecode.CdsTime::new(
      layout~,
      day=1U,
      ms_of_day=2U,
      submilliseconds=3U,
      preamble_octets=0,
    ).encode(),
    b"\x00\x01\x00\x00\x00\x02\x00\x03",
  )
  // A 24-bit day segment holds more.
  assert_eq(
    @timecode.CdsTime::new(
      layout=@timecode.CdsLayout::new(day_bits=24),
      day=65536U,
      ms_of_day=0U,
    ).encode(),
    b"\x44\x01\x00\x00\x00\x00\x00\x00",
  )
  assert_eq(@timecode.CdsLayout::new().length(), 6)
  assert_eq(layout.length(), 8)
}

///|
test "encode_to writes at the offset and checks the buffer" {
  let stamp = @timecode.CdsTime::new(
    layout=@timecode.CdsLayout::new(),
    day=4383U,
    ms_of_day=86399000U,
  )
  let buf = FixedArray::make(10, b'\xFF')
  assert_eq(stamp.encode_to(buf, offset=2), 7)
  assert_eq(Bytes::from_array(buf), b"\xFF\xFF\x40\x11\x1F\x05\x26\x58\x18\xFF")
  expect_too_short(() => ignore(stamp.encode_to(buf, offset=4)), 7, 6)
  let small = FixedArray::make(6, b'\x00')
  expect_too_short(() => ignore(stamp.encode_to(small)), 7, 6)
  expect_too_short(() => ignore(stamp.encode_to(buf, offset=-1)), 7, 10)
}

///|
test "random octets decode or fail, and what decodes encodes back" {
  let rng = { state: 0x94D049BB133111EB, }
  for _ in 0..<20000 {
    let bytes = random_bytes(rng, (rng.next() % 14).to_int())
    let offset = (rng.next() % 4).to_int() - 1
    let decoded = try
      @timecode.CdsTime::decode(
        bytes[:],
        offset~,
        agency_epoch_unix_millis=-631152000000L,
        max_ms_of_day=@timecode.MAX_MS_OF_DAY_LEAP,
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
        let (again, used) = @timecode.CdsTime::decode(
          bytes[:],
          offset=start + 1,
          layout=stamp.layout,
          max_ms_of_day=@timecode.MAX_MS_OF_DAY_LEAP,
        )
        assert_eq(used, consumed - 1)
        assert_eq(again.day, stamp.day)
        assert_eq(again.ms_of_day, stamp.ms_of_day)
        assert_eq(again.submilliseconds, stamp.submilliseconds)
        // Built from its parts, the time code is the same.
        assert_eq(
          @timecode.CdsTime::new(
            layout=stamp.layout,
            day=stamp.day,
            ms_of_day=stamp.ms_of_day,
            submilliseconds=stamp.submilliseconds,
            max_ms_of_day=@timecode.MAX_MS_OF_DAY_LEAP,
            preamble_octets=stamp.preamble_octets,
          ),
          stamp,
        )
        // Whatever the octets, the conversions either answer or raise.
        let _ = stamp.to_nanoseconds_since_epoch() catch { _ => 0L }
        let _ = stamp.to_civil_date() catch {
          _ => @timecode.CivilDate::new(year=1970, month=1, day=1)
        }
        ignore(stamp.to_string())
      }
    }
  }
}

// Copyright 2026 Mr-Shi123
// SPDX-License-Identifier: Apache-2.0

///|
test "hand-computed CCS time codes decode and re-encodes" {
  // P-field 0x59 = 0 101 1 001: no extension, CCS, the day-of-year
  // variation, one subsecond segment (301.0-B-4 section 3.4.2). The year is
  // 2026; day 0x0354 is 354, 20 December; then 12:34:56 and 0x25, a quarter
  // of a second.
  let wire = b"\x59\x20\x26\x03\x54\x12\x34\x56\x25"
  let (stamp, consumed) = @timecode.CcsTime::decode(wire[:])
  assert_eq(consumed, 9)
  assert_eq(
    stamp.layout,
    @timecode.CcsLayout::new(
      calendar=@timecode.CcsCalendar::DayOfYear,
      resolution=1,
    ),
  )
  assert_eq(stamp.preamble_octets, 1)
  assert_eq(stamp.length(), 9)
  // The parts are the date the day of the year names.
  assert_eq(stamp.date, @timecode.CivilDate::new(year=2026, month=12, day=20))
  assert_eq(stamp.date.to_day_of_year(), 354)
  assert_eq(stamp.hour, 12)
  assert_eq(stamp.minute, 34)
  assert_eq(stamp.second, 56)
  assert_eq(stamp.subseconds, b"\x25")
  assert_eq(
    stamp.to_parts(),
    (@timecode.CivilDate::new(year=2026, month=12, day=20), 12, 34, 56, b"\x25"),
  )
  assert_eq(stamp.encode(), wire)
  assert_eq(stamp.to_string(), "CCS 2026-12-20T12:34:56.25 UTC")
  assert_eq(stamp.to_unix_milliseconds(), 1797770096250L)
  assert_eq(stamp.to_unix_nanoseconds(), 1797770096250000000L)
  // Packed again from its parts, the time code is the same.
  assert_eq(
    @timecode.CcsTime::new(
      layout=stamp.layout,
      date=stamp.date,
      hour=12,
      minute=34,
      second=56,
      subseconds=b"\x25",
    ),
    stamp,
  )

  // The same moment in the month and day of month variation, to the second:
  // P-field 0x50, eight octets.
  let plain = b"\x50\x20\x26\x12\x20\x12\x34\x56"
  let (plain_stamp, consumed_plain) = @timecode.CcsTime::decode(plain[:])
  assert_eq(consumed_plain, 8)
  assert_eq(plain_stamp.layout, @timecode.CcsLayout::new())
  assert_eq(plain_stamp.subseconds, b"")
  assert_eq(plain_stamp.length(), 8)
  assert_eq(plain_stamp.date, stamp.date)
  assert_eq(plain_stamp.to_unix_milliseconds(), 1797770096000L)
  assert_eq(plain_stamp.to_string(), "CCS 2026-12-20T12:34:56 UTC")
  assert_eq(plain_stamp.encode(), plain)
}

///|
test "hand-computed moments agree with a second calculation" {
  // The Unix times come from Python's datetime, which keeps the proleptic
  // Gregorian calendar; the nanosecond counts that do not fit in 64 bits are
  // `None`. A second of 60 counts as the first second of the next minute.
  let vectors = [
    (
      b"\x50\x20\x26\x12\x20\x12\x34\x56",
      "CCS 2026-12-20T12:34:56 UTC",
      "2026-12-20",
      12,
      34,
      56,
      b"",
      1797770096000L,
      Some(1797770096000000000L),
    ),
    (
      b"\x59\x20\x26\x03\x54\x12\x34\x56\x25",
      "CCS 2026-12-20T12:34:56.25 UTC",
      "2026-12-20",
      12,
      34,
      56,
      b"\x25",
      1797770096250L,
      Some(1797770096250000000L),
    ),
    (
      b"\x56\x19\x70\x01\x01\x00\x00\x00\x00\x00\x00\x00\x00\x00",
      "CCS 1970-01-01T00:00:00.000000000000 UTC",
      "1970-01-01",
      0,
      0,
      0,
      b"\x00\x00\x00\x00\x00\x00",
      0L,
      Some(0L),
    ),
    (
      b"\x5D\x20\x24\x03\x66\x23\x59\x59\x99\x99\x99\x99\x99",
      "CCS 2024-12-31T23:59:59.9999999999 UTC",
      "2024-12-31",
      23,
      59,
      59,
      b"\x99\x99\x99\x99\x99",
      1735689599999L,
      Some(1735689599999999999L),
    ),
    (
      b"\x50\x00\x01\x01\x01\x00\x00\x00",
      "CCS 0001-01-01T00:00:00 UTC",
      "0001-01-01",
      0,
      0,
      0,
      b"",
      -62135596800000L,
      None,
    ),
    (
      b"\x50\x99\x99\x12\x31\x23\x59\x59",
      "CCS 9999-12-31T23:59:59 UTC",
      "9999-12-31",
      23,
      59,
      59,
      b"",
      253402300799000L,
      None,
    ),
    (
      b"\x50\x20\x16\x12\x31\x23\x59\x60",
      "CCS 2016-12-31T23:59:60 UTC",
      "2016-12-31",
      23,
      59,
      60,
      b"",
      1483228800000L,
      Some(1483228800000000000L),
    ),
    (
      b"\x54\x22\x62\x04\x11\x23\x47\x16\x85\x47\x75\x80",
      "CCS 2262-04-11T23:47:16.85477580 UTC",
      "2262-04-11",
      23,
      47,
      16,
      b"\x85\x47\x75\x80",
      9223372036854L,
      Some(9223372036854775800L),
    ),
    (
      b"\x55\x22\x62\x04\x11\x23\x47\x16\x85\x47\x75\x80\x70",
      "CCS 2262-04-11T23:47:16.8547758070 UTC",
      "2262-04-11",
      23,
      47,
      16,
      b"\x85\x47\x75\x80\x70",
      9223372036854L,
      Some(9223372036854775807L),
    ),
    (
      b"\x55\x22\x62\x04\x11\x23\x47\x16\x85\x47\x75\x80\x71",
      "CCS 2262-04-11T23:47:16.8547758071 UTC",
      "2262-04-11",
      23,
      47,
      16,
      b"\x85\x47\x75\x80\x71",
      9223372036854L,
      // The tenth digit does not reach the nanoseconds.
      Some(9223372036854775807L),
    ),
    (
      b"\x54\x22\x62\x04\x11\x23\x47\x16\x85\x47\x75\x81",
      "CCS 2262-04-11T23:47:16.85477581 UTC",
      "2262-04-11",
      23,
      47,
      16,
      b"\x85\x47\x75\x81",
      9223372036854L,
      None,
    ),
    (
      b"\x55\x16\x77\x09\x21\x00\x12\x44\x14\x52\x24\x19\x20",
      "CCS 1677-09-21T00:12:44.1452241920 UTC",
      "1677-09-21",
      0,
      12,
      44,
      b"\x14\x52\x24\x19\x20",
      -9223372035855L,
      Some(-9223372035854775808L),
    ),
    (
      b"\x55\x16\x77\x09\x21\x00\x12\x43\x14\x52\x24\x19\x20",
      "CCS 1677-09-21T00:12:43.1452241920 UTC",
      "1677-09-21",
      0,
      12,
      43,
      b"\x14\x52\x24\x19\x20",
      -9223372036855L,
      Some(-9223372036854775807L - 1L),
    ),
    (
      b"\x55\x16\x77\x09\x21\x00\x12\x43\x14\x52\x24\x19\x19",
      "CCS 1677-09-21T00:12:43.1452241919 UTC",
      "1677-09-21",
      0,
      12,
      43,
      b"\x14\x52\x24\x19\x19",
      -9223372036855L,
      None,
    ),
    (
      b"\x50\x19\x58\x01\x01\x00\x00\x00",
      "CCS 1958-01-01T00:00:00 UTC",
      "1958-01-01",
      0,
      0,
      0,
      b"",
      -378691200000L,
      Some(-378691200000000000L),
    ),
    (
      b"\x50\x15\x82\x10\x15\x12\x00\x00",
      "CCS 1582-10-15T12:00:00 UTC",
      "1582-10-15",
      12,
      0,
      0,
      b"",
      -12219249600000L,
      None,
    ),
    (
      b"\x50\x16\x00\x02\x29\x12\x00\x00",
      "CCS 1600-02-29T12:00:00 UTC",
      "1600-02-29",
      12,
      0,
      0,
      b"",
      -11670955200000L,
      None,
    ),
    (
      b"\x50\x20\x00\x02\x29\x00\x00\x00",
      "CCS 2000-02-29T00:00:00 UTC",
      "2000-02-29",
      0,
      0,
      0,
      b"",
      951782400000L,
      Some(951782400000000000L),
    ),
    (
      b"\x58\x20\x24\x00\x01\x00\x00\x00",
      "CCS 2024-01-01T00:00:00 UTC",
      "2024-01-01",
      0,
      0,
      0,
      b"",
      1704067200000L,
      Some(1704067200000000000L),
    ),
    (
      b"\x58\x20\x24\x03\x66\x00\x00\x00",
      "CCS 2024-12-31T00:00:00 UTC",
      "2024-12-31",
      0,
      0,
      0,
      b"",
      1735603200000L,
      Some(1735603200000000000L),
    ),
    (
      b"\x51\x20\x26\x12\x20\x12\x34\x56\x01",
      "CCS 2026-12-20T12:34:56.01 UTC",
      "2026-12-20",
      12,
      34,
      56,
      b"\x01",
      1797770096010L,
      Some(1797770096010000000L),
    ),
    (
      b"\x51\x20\x26\x12\x20\x12\x34\x56\x99",
      "CCS 2026-12-20T12:34:56.99 UTC",
      "2026-12-20",
      12,
      34,
      56,
      b"\x99",
      1797770096990L,
      Some(1797770096990000000L),
    ),
    (
      b"\x51\x20\x16\x12\x31\x23\x59\x60\x00",
      "CCS 2016-12-31T23:59:60.00 UTC",
      "2016-12-31",
      23,
      59,
      60,
      b"\x00",
      1483228800000L,
      Some(1483228800000000000L),
    ),
  ]
  for vector in vectors {
    let (wire, text, date, hour, minute, second, subseconds, millis, nanos) = vector
    let (stamp, consumed) = @timecode.CcsTime::decode(
      wire[:],
      allow_leap_second=true,
    )
    assert_eq(consumed, wire.length())
    assert_eq(stamp.length(), wire.length())
    assert_eq(stamp.date.to_string(), date)
    assert_eq(stamp.hour, hour)
    assert_eq(stamp.minute, minute)
    assert_eq(stamp.second, second)
    assert_eq(stamp.subseconds, subseconds)
    assert_eq(stamp.to_string(), text)
    assert_eq(stamp.to_unix_milliseconds(), millis)
    expect_int64(() => stamp.to_unix_nanoseconds(), nanos)
    // Every time code encodes back to the octets it came from.
    assert_eq(stamp.encode(), wire)
  }
}

///|
test "every layout decodes from its P-field and re-encodes byte for byte" {
  // P-field: the extension flag 0, the identification 101, one bit for the
  // calendar variation and three for the resolution (section 3.4.2). The
  // subsecond segments count 11, 22, 33 and so on.
  for calendar in [0, 1] {
    for resolution in 0..<7 {
      let first = 0x50 | (calendar << 3) | resolution
      let date = if calendar == 0 { b"\x12\x20" } else { b"\x03\x54" }
      let tail = Array::makei(resolution, fn(i) { (0x11 * (i + 1)).to_byte() })
      let wire = Bytes::make(1, first.to_byte()) +
        b"\x20\x26" +
        date +
        b"\x12\x34\x56" +
        Bytes::from_array(tail)
      let (stamp, consumed) = @timecode.CcsTime::decode(wire[:])
      assert_eq(consumed, wire.length())
      assert_eq(stamp.preamble_octets, 1)
      assert_eq(stamp.length(), wire.length())
      assert_eq(
        stamp.layout,
        @timecode.CcsLayout::new(
          calendar=if calendar == 0 {
            @timecode.CcsCalendar::MonthAndDay
          } else {
            @timecode.CcsCalendar::DayOfYear
          },
          resolution~,
        ),
      )
      assert_eq(stamp.layout.length(), wire.length() - 1)
      assert_eq(
        stamp.date,
        @timecode.CivilDate::new(year=2026, month=12, day=20),
      )
      assert_eq(stamp.hour, 12)
      assert_eq(stamp.minute, 34)
      assert_eq(stamp.second, 56)
      assert_eq(stamp.subseconds, Bytes::from_array(tail))
      assert_eq(stamp.encode(), wire)
      // The digits the time code has: 0.11 seconds, then 0.112 and so on.
      let sub_millis = match resolution {
        0 => 0L
        1 => 110L
        _ => 112L
      }
      assert_eq(stamp.to_unix_milliseconds(), 1797770096000L + sub_millis)
    }
  }
}

///|
test "the date has to exist" {
  // Annex A: the month is 1 to 12, the day at most the length of the month,
  // and February has a 29th in every year divisible by 4, except the years
  // divisible by 100 that are not divisible by 400.
  let cases = [
    (
      b"\x50\x20\x26\x00\x01\x00\x00\x00", "time code: month is 0, allowed range is 1 to 12",
    ),
    (
      b"\x50\x20\x26\x13\x01\x00\x00\x00", "time code: month is 13, allowed range is 1 to 12",
    ),
    (
      b"\x50\x20\x26\x01\x00\x00\x00\x00", "time code: day is 0, allowed range is 1 to 31",
    ),
    (
      b"\x50\x20\x26\x01\x32\x00\x00\x00", "time code: day is 32, allowed range is 1 to 31",
    ),
    (
      b"\x50\x20\x26\x04\x31\x00\x00\x00", "time code: day is 31, allowed range is 1 to 30",
    ),
    (
      b"\x50\x20\x24\x02\x30\x00\x00\x00", "time code: day is 30, allowed range is 1 to 29",
    ),
    (
      b"\x50\x20\x23\x02\x29\x00\x00\x00", "time code: day is 29, allowed range is 1 to 28",
    ),
    (
      b"\x50\x19\x00\x02\x29\x00\x00\x00", "time code: day is 29, allowed range is 1 to 28",
    ),
    (
      b"\x50\x21\x00\x02\x29\x00\x00\x00", "time code: day is 29, allowed range is 1 to 28",
    ),
    (
      b"\x50\x00\x00\x01\x01\x00\x00\x00", "time code: year is 0, allowed range is 1 to 9999",
    ),
  ]
  for (wire, message) in cases {
    expect_error(() => ignore(@timecode.CcsTime::decode(wire[:])), message)
  }
  // 29 February exists in 1600 and in 2000, which are divisible by 400.
  for
    wire in [
      b"\x50\x16\x00\x02\x29\x00\x00\x00", b"\x50\x20\x00\x02\x29\x00\x00\x00",
    ] {
    let (stamp, _) = @timecode.CcsTime::decode(wire[:])
    assert_eq(stamp.date.month, 2)
    assert_eq(stamp.date.day, 29)
  }
  // The first bad field is the one reported.
  expect_error(
    () => {
      ignore(@timecode.CcsTime::decode(b"\x50\x20\x26\x13\x32\x24\x60\x61"[:]))
    },
    "time code: month is 13, allowed range is 1 to 12",
  )
}

///|
test "the day of the year is checked against the length of the year" {
  let cases = [
    (
      b"\x58\x20\x24\x00\x00\x00\x00\x00", "time code: day of year is 0, allowed range is 1 to 366",
    ),
    (
      b"\x58\x20\x23\x03\x66\x00\x00\x00", "time code: day of year is 366, allowed range is 1 to 365",
    ),
    (
      b"\x58\x20\x24\x03\x67\x00\x00\x00", "time code: day of year is 367, allowed range is 1 to 366",
    ),
    // The first four bits are reserved for zero, so 1000 is out as well.
    (
      b"\x58\x20\x24\x10\x00\x00\x00\x00", "time code: day of year is 1000, allowed range is 1 to 366",
    ),
    (
      b"\x58\x00\x00\x00\x01\x00\x00\x00", "time code: year is 0, allowed range is 1 to 9999",
    ),
  ]
  for (wire, message) in cases {
    expect_error(() => ignore(@timecode.CcsTime::decode(wire[:])), message)
  }
  // The 366th day is 31 December of a leap year.
  let (stamp, _) = @timecode.CcsTime::decode(
    b"\x58\x20\x24\x03\x66\x00\x00\x00"[:],
  )
  assert_eq(stamp.date.to_string(), "2024-12-31")
  // The first of March is one day further in a leap year.
  let (march, _) = @timecode.CcsTime::decode(
    b"\x58\x20\x24\x00\x61\x00\x00\x00"[:],
  )
  assert_eq(march.date.to_string(), "2024-03-01")
  let (march_again, _) = @timecode.CcsTime::decode(
    b"\x58\x20\x23\x00\x60\x00\x00\x00"[:],
  )
  assert_eq(march_again.date.to_string(), "2023-03-01")
}

///|
test "a second of 60 is a leap second only when allowed" {
  // Annex A: the second of the minute is 0 to 59, or 0 to 60 when leap second
  // adjustments are introduced.
  let leap = b"\x50\x20\x16\x12\x31\x23\x59\x60"
  expect_error(
    () => ignore(@timecode.CcsTime::decode(leap[:])),
    "time code: second is 60, allowed range is 0 to 59",
  )
  let (stamp, _) = @timecode.CcsTime::decode(leap[:], allow_leap_second=true)
  assert_eq(stamp.second, 60)
  assert_eq(stamp.to_string(), "CCS 2016-12-31T23:59:60 UTC")
  assert_eq(stamp.encode(), leap)
  // The leap second is the first second of 2017 once it is counted as a
  // time on the Unix clock.
  assert_eq(stamp.to_unix_milliseconds(), 1483228800000L)
  assert_eq(stamp.date.to_string(), "2016-12-31")
  // It counts 60 seconds into the minute wherever it is placed.
  let (noon, _) = @timecode.CcsTime::decode(
    b"\x50\x20\x26\x12\x20\x12\x34\x60"[:],
    allow_leap_second=true,
  )
  assert_eq(noon.to_string(), "CCS 2026-12-20T12:34:60 UTC")
  assert_eq(noon.to_unix_milliseconds(), 1797770096000L + 4000L)
  // 61 is no second at all, allowed or not.
  expect_error(
    () => {
      ignore(
        @timecode.CcsTime::decode(
          b"\x50\x20\x26\x12\x20\x12\x34\x61"[:],
          allow_leap_second=true,
        ),
      )
    },
    "time code: second is 61, allowed range is 0 to 60",
  )
}

///|
test "the time of day is checked" {
  let cases = [
    (
      b"\x50\x20\x26\x12\x20\x24\x00\x00", "time code: hour is 24, allowed range is 0 to 23",
    ),
    (
      b"\x50\x20\x26\x12\x20\x23\x60\x00", "time code: minute is 60, allowed range is 0 to 59",
    ),
  ]
  for (wire, message) in cases {
    expect_error(() => ignore(@timecode.CcsTime::decode(wire[:])), message)
  }
  // The last second of a day without a leap second is fine.
  let (stamp, _) = @timecode.CcsTime::decode(
    b"\x50\x20\x26\x12\x20\x23\x59\x59"[:],
  )
  assert_eq(stamp.to_unix_milliseconds(), 1797811199000L)
}

///|
test "octets that are not two decimal digits are refused" {
  let cases = [
    (
      b"\x50\x20\x9A\x01\x01\x00\x00\x00", "time code: the year octet 0x9a is not two decimal digits",
    ),
    (
      b"\x50\xA0\x01\x01\x01\x00\x00\x00", "time code: the year octet 0xa0 is not two decimal digits",
    ),
    (
      b"\x50\x20\x26\x1A\x01\x00\x00\x00", "time code: the month octet 0x1a is not two decimal digits",
    ),
    (
      b"\x50\x20\x26\x12\x2B\x00\x00\x00", "time code: the day octet 0x2b is not two decimal digits",
    ),
    (
      b"\x50\x20\x26\x12\x20\xA0\x00\x00", "time code: the hour octet 0xa0 is not two decimal digits",
    ),
    (
      b"\x50\x20\x26\x12\x20\x12\x5C\x00", "time code: the minute octet 0x5c is not two decimal digits",
    ),
    (
      b"\x50\x20\x26\x12\x20\x12\x34\x6A", "time code: the second octet 0x6a is not two decimal digits",
    ),
    (
      b"\x50\x20\x26\x12\x20\x12\x34\xF0", "time code: the second octet 0xf0 is not two decimal digits",
    ),
    (
      b"\x51\x20\x26\x12\x20\x12\x34\x56\x5A", "time code: the subseconds octet 0x5a is not two decimal digits",
    ),
    (
      b"\x52\x20\x26\x12\x20\x12\x34\x56\x99\xFA", "time code: the subseconds octet 0xfa is not two decimal digits",
    ),
    (
      b"\x58\x20\x26\x1A\x54\x12\x34\x56", "time code: the day of year octet 0x1a is not two decimal digits",
    ),
    (
      b"\x58\x20\x26\x03\xF4\x12\x34\x56", "time code: the day of year octet 0xf4 is not two decimal digits",
    ),
  ]
  for (wire, message) in cases {
    expect_error(() => ignore(@timecode.CcsTime::decode(wire[:])), message)
  }
}

///|
test "a time field without its P-field is read by the layout the caller gives" {
  let layout = @timecode.CcsLayout::new(
    calendar=@timecode.CcsCalendar::DayOfYear,
    resolution=2,
  )
  let field = b"\x20\x26\x03\x54\x12\x34\x56\x25\x50"
  let (stamp, consumed) = @timecode.CcsTime::decode(field[:], layout~)
  assert_eq(consumed, 9)
  assert_eq(stamp.preamble_octets, 0)
  assert_eq(stamp.length(), 9)
  assert_eq(stamp.layout, layout)
  assert_eq(stamp.date.to_string(), "2026-12-20")
  assert_eq(stamp.subseconds, b"\x25\x50")
  assert_eq(stamp.encode(), field)
  assert_eq(stamp.to_string(), "CCS 2026-12-20T12:34:56.2550 UTC")
  assert_eq(stamp.to_unix_milliseconds(), 1797770096255L)
  assert_eq(stamp.to_unix_nanoseconds(), 1797770096255000000L)
  // The same time field, with the layout the octets suggest instead, is
  // January the 54th, which does not exist.
  expect_error(
    () => {
      ignore(
        @timecode.CcsTime::decode(
          field[:],
          layout=@timecode.CcsLayout::new(resolution=2),
        ),
      )
    },
    "time code: day is 54, allowed range is 1 to 31",
  )
  // A leap second goes by the same flag.
  let leap_field = b"\x20\x16\x12\x31\x23\x59\x60"
  expect_error(
    () => {
      ignore(
        @timecode.CcsTime::decode(
          leap_field[:],
          layout=@timecode.CcsLayout::new(),
        ),
      )
    },
    "time code: second is 60, allowed range is 0 to 59",
  )
  let (leap, _) = @timecode.CcsTime::decode(
    leap_field[:],
    layout=@timecode.CcsLayout::new(),
    allow_leap_second=true,
  )
  assert_eq(leap.encode(), leap_field)
}

///|
test "every truncated prefix of a time code is TooShort" {
  let wire = b"\x59\x20\x26\x03\x54\x12\x34\x56\x25"
  // Without even its P-field, only that octet is asked for.
  expect_too_short(() => ignore(@timecode.CcsTime::decode(wire[:0])), 1, 0)
  for len in 1..<wire.length() {
    expect_too_short(
      () => ignore(@timecode.CcsTime::decode(wire[:len])),
      wire.length(),
      len,
    )
  }
  // Octets before the time code do not count against it, and it is found
  // at any offset.
  let padded = b"\xAA\xBB\xCC" + wire
  expect_too_short(
    () => ignore(@timecode.CcsTime::decode(padded[:3], offset=3)),
    1,
    0,
  )
  for len in 1..<wire.length() {
    expect_too_short(
      () => ignore(@timecode.CcsTime::decode(padded[:3 + len], offset=3)),
      wire.length(),
      len,
    )
  }
  expect_too_short(
    () => ignore(@timecode.CcsTime::decode(padded[:], offset=-1)),
    1,
    12,
  )
  expect_too_short(
    () => ignore(@timecode.CcsTime::decode(padded[:], offset=100)),
    1,
    0,
  )
  // Without the P-field the time field alone is what has to fit.
  let layout = @timecode.CcsLayout::new(
    calendar=@timecode.CcsCalendar::DayOfYear,
    resolution=1,
  )
  for len in 0..<8 {
    expect_too_short(
      () => ignore(@timecode.CcsTime::decode(wire[1:1 + len], layout~)),
      8,
      len,
    )
  }
  let (whole, consumed) = @timecode.CcsTime::decode(padded[:], offset=3)
  assert_eq(consumed, 9)
  assert_eq(whole.encode(), wire)
}

///|
test "P-fields of other time codes are UnknownTimeCode" {
  for first in [0x40, 0x41, 0x1E, 0x90, 0x60, 0x70, 0x00] {
    let id = (first >> 4) & 7
    expect_error(
      () => {
        ignore(
          @timecode.CcsTime::decode(
            Bytes::make(1, first.to_byte()) +
            b"\x20\x26\x12\x20\x12\x34\x56\x00\x00\x00",
          ),
        )
      },
      "time code: unknown time code identification \{id}",
    )
  }
}

///|
test "the reserved resolution is refused" {
  for first in [0x57, 0x5F] {
    expect_error(
      () => {
        ignore(
          @timecode.CcsTime::decode(
            Bytes::make(1, first.to_byte()) + b"\x20\x26\x12\x20\x12\x34\x56",
          ),
        )
      },
      "time code: the resolution 111 is reserved",
    )
  }
}

///|
test "a P-field with its extension flag set is PreambleTooLong" {
  expect_error(
    () => {
      ignore(@timecode.CcsTime::decode(b"\xD0\x20\x26\x12\x20\x12\x34\x56"[:]))
    },
    "time code: the P-field goes on into an octet the time code does not define",
  )
}

///|
test "nanosecond conversion stops where 64 bits end" {
  // 2262-04-11T23:47:16.854775807 is the last nanosecond a 64-bit integer
  // reaches from 1970-01-01, and 1677-09-21T00:12:43.145224192 the first
  // one before it.
  let (last, _) = @timecode.CcsTime::decode(
    b"\x55\x22\x62\x04\x11\x23\x47\x16\x85\x47\x75\x80\x70"[:],
  )
  assert_eq(last.to_unix_nanoseconds(), 9223372036854775807L)
  // A tenth digit does not reach the nanoseconds.
  let (tenth, _) = @timecode.CcsTime::decode(
    b"\x55\x22\x62\x04\x11\x23\x47\x16\x85\x47\x75\x80\x71"[:],
  )
  assert_eq(tenth.to_unix_nanoseconds(), last.to_unix_nanoseconds())
  let (past, _) = @timecode.CcsTime::decode(
    b"\x54\x22\x62\x04\x11\x23\x47\x16\x85\x47\x75\x81"[:],
  )
  expect_overflow(() => ignore(past.to_unix_nanoseconds()))
  // The ninth digit does not reach the milliseconds.
  assert_eq(past.to_unix_milliseconds(), last.to_unix_milliseconds())
  let (first, _) = @timecode.CcsTime::decode(
    b"\x55\x16\x77\x09\x21\x00\x12\x43\x14\x52\x24\x19\x20"[:],
  )
  assert_eq(first.to_unix_nanoseconds(), -9223372036854775807L - 1L)
  let (before, _) = @timecode.CcsTime::decode(
    b"\x55\x16\x77\x09\x21\x00\x12\x43\x14\x52\x24\x19\x19"[:],
  )
  expect_overflow(() => ignore(before.to_unix_nanoseconds()))
  // The nanosecond that is missing does not show in the milliseconds.
  assert_eq(before.to_unix_milliseconds(), first.to_unix_milliseconds())
  // Milliseconds reach the whole range of the calendar.
  let (early, _) = @timecode.CcsTime::decode(
    b"\x50\x00\x01\x01\x01\x00\x00\x00"[:],
  )
  assert_eq(early.to_unix_milliseconds(), -62135596800000L)
  expect_overflow(() => ignore(early.to_unix_nanoseconds()))
  let (late, _) = @timecode.CcsTime::decode(
    b"\x50\x99\x99\x12\x31\x23\x59\x59"[:],
  )
  assert_eq(late.to_unix_milliseconds(), 253402300799000L)
  expect_overflow(() => ignore(late.to_unix_nanoseconds()))
}

///|
test "new checks the parts against the layout" {
  expect_error(
    () => ignore(@timecode.CcsLayout::new(resolution=7)),
    "time code: resolution is 7, allowed range is 0 to 6",
  )
  expect_error(
    () => ignore(@timecode.CcsLayout::new(resolution=-1)),
    "time code: resolution is -1, allowed range is 0 to 6",
  )
  let date = @timecode.CivilDate::new(year=2026, month=12, day=20)
  expect_error(
    () => {
      ignore(
        @timecode.CcsTime::new(
          layout=@timecode.CcsLayout::new(resolution=2),
          date~,
          hour=12,
          minute=34,
          second=56,
          subseconds=b"\x25",
        ),
      )
    },
    "time code: the layout has 2 octets of fractional time, but 1 were passed",
  )
  expect_error(
    () => {
      ignore(
        @timecode.CcsTime::new(
          layout=@timecode.CcsLayout::new(),
          date~,
          hour=12,
          minute=34,
          second=56,
          subseconds=b"\x25",
        ),
      )
    },
    "time code: the layout has 0 octets of fractional time, but 1 were passed",
  )
  expect_error(
    () => {
      ignore(
        @timecode.CcsTime::new(
          layout=@timecode.CcsLayout::new(resolution=1),
          date~,
          hour=12,
          minute=34,
          second=56,
          subseconds=b"\xFA",
        ),
      )
    },
    "time code: the subseconds octet 0xfa is not two decimal digits",
  )
  expect_error(
    () => {
      ignore(
        @timecode.CcsTime::new(
          layout=@timecode.CcsLayout::new(),
          date~,
          hour=24,
          minute=0,
          second=0,
        ),
      )
    },
    "time code: hour is 24, allowed range is 0 to 23",
  )
  expect_error(
    () => {
      ignore(
        @timecode.CcsTime::new(
          layout=@timecode.CcsLayout::new(),
          date~,
          hour=23,
          minute=59,
          second=60,
        ),
      )
    },
    "time code: second is 60, allowed range is 0 to 59",
  )
  expect_error(
    () => {
      ignore(
        @timecode.CcsTime::new(
          layout=@timecode.CcsLayout::new(),
          date~,
          hour=23,
          minute=59,
          second=60,
          allow_leap_second=true,
          preamble_octets=2,
        ),
      )
    },
    "time code: preamble_octets is 2, allowed range is 0 to 1",
  )
  // A leap second can be sent.
  let leap = @timecode.CcsTime::new(
    layout=@timecode.CcsLayout::new(),
    date=@timecode.CivilDate::new(year=2016, month=12, day=31),
    hour=23,
    minute=59,
    second=60,
    allow_leap_second=true,
  )
  assert_eq(leap.encode(), b"\x50\x20\x16\x12\x31\x23\x59\x60")
}

///|
test "encode_to writes at the offset and checks the buffer" {
  let (stamp, _) = @timecode.CcsTime::decode(
    b"\x59\x20\x26\x03\x54\x12\x34\x56\x25"[:],
  )
  let buf = FixedArray::make(13, b'\xAA')
  assert_eq(stamp.encode_to(buf, offset=3), 9)
  // The octets before and after are left alone.
  assert_eq(
    Bytes::from_array(buf),
    b"\xAA\xAA\xAA\x59\x20\x26\x03\x54\x12\x34\x56\x25\xAA",
  )
  expect_too_short(() => ignore(stamp.encode_to(buf, offset=5)), 9, 8)
  expect_too_short(() => ignore(stamp.encode_to(buf, offset=-1)), 9, 13)
  // A time field without its P-field takes one octet less.
  let layout = stamp.layout
  let (bare, _) = @timecode.CcsTime::decode(
    b"\x20\x26\x03\x54\x12\x34\x56\x25"[:],
    layout~,
  )
  assert_eq(bare.encode_to(buf, offset=4), 8)
  assert_eq(
    Bytes::from_array(buf)[4:12].to_owned(),
    b"\x20\x26\x03\x54\x12\x34\x56\x25",
  )
}

///|
test "both calendar variations name the same moment" {
  // (date, day of the year)
  let dates = [
    (@timecode.CivilDate::new(year=2024, month=2, day=29), 60),
    (@timecode.CivilDate::new(year=2023, month=12, day=31), 365),
    (@timecode.CivilDate::new(year=2000, month=2, day=29), 60),
    (@timecode.CivilDate::new(year=1900, month=3, day=1), 60),
    (@timecode.CivilDate::new(year=1, month=1, day=1), 1),
    (@timecode.CivilDate::new(year=9999, month=12, day=31), 365),
    (@timecode.CivilDate::new(year=2100, month=12, day=31), 365),
    (@timecode.CivilDate::new(year=2026, month=12, day=20), 354),
  ]
  for (date, day_of_year) in dates {
    assert_eq(date.to_day_of_year(), day_of_year)
    let by_date = @timecode.CcsTime::new(
      layout=@timecode.CcsLayout::new(),
      date~,
      hour=23,
      minute=59,
      second=59,
      subseconds=b"",
    )
    let by_day = @timecode.CcsTime::new(
      layout=@timecode.CcsLayout::new(calendar=@timecode.CcsCalendar::DayOfYear),
      date~,
      hour=23,
      minute=59,
      second=59,
    )
    // Both time codes are eight octets long: month and day of month take
    // the room of the day of the year.
    assert_eq(by_date.length(), 8)
    assert_eq(by_day.length(), 8)
    assert_eq(by_date.to_parts(), by_day.to_parts())
    assert_eq(by_date.to_unix_milliseconds(), by_day.to_unix_milliseconds())
    assert_eq(by_date.to_string(), by_day.to_string())
    let wire = by_day.encode()
    // The year and the day of the year in binary coded decimal, the first
    // four bits of the day of the year zero.
    let year = date.year
    assert_eq(wire[0], b'\x58')
    assert_eq(wire[1], (((year / 1000) << 4) | (year / 100 % 10)).to_byte())
    assert_eq(wire[2], (((year / 10 % 10) << 4) | (year % 10)).to_byte())
    assert_eq(wire[3], (day_of_year / 100).to_byte())
    assert_eq(
      wire[4],
      (((day_of_year / 10 % 10) << 4) | (day_of_year % 10)).to_byte(),
    )
    let (read, consumed) = @timecode.CcsTime::decode(wire[:])
    assert_eq(consumed, 8)
    assert_eq(read, by_day)
    assert_eq(read.date, date)
  }
}

///|
test "layouts print their calendar variation and resolution" {
  assert_eq(
    @timecode.CcsLayout::new().to_string(),
    "month and day of month, resolution 1 s",
  )
  assert_eq(
    @timecode.CcsLayout::new(resolution=2).to_string(),
    "month and day of month, resolution 10^-4 s",
  )
  assert_eq(
    @timecode.CcsLayout::new(
      calendar=@timecode.CcsCalendar::DayOfYear,
      resolution=6,
    ).to_string(),
    "day of year, resolution 10^-12 s",
  )
  assert_eq(@timecode.CcsCalendar::DayOfYear.to_string(), "day of year")
  assert_eq(
    @timecode.CcsCalendar::MonthAndDay.to_string(),
    "month and day of month",
  )
}

///|
test "random octets decode or fail, and what decodes encodes back" {
  let rng = { state: 0x94D049BB133111EB, }
  for _ in 0..<20000 {
    let bytes = random_bytes(rng, (rng.next() % 16).to_int())
    let offset = (rng.next() % 4).to_int() - 1
    let allow_leap_second = (rng.next() & 1UL) == 1UL
    let decoded = try
      @timecode.CcsTime::decode(bytes[:], offset~, allow_leap_second~)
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
        // Read again by the layout that was found, the time field is the
        // same, leap second or not.
        let (again, used) = @timecode.CcsTime::decode(
          bytes[:],
          offset=start + 1,
          layout=stamp.layout,
          allow_leap_second~,
        )
        assert_eq(used, consumed - 1)
        assert_eq(again, stamp)
        // Built from its parts, the time code is the same.
        assert_eq(
          @timecode.CcsTime::new(
            layout=stamp.layout,
            date=stamp.date,
            hour=stamp.hour,
            minute=stamp.minute,
            second=stamp.second,
            subseconds=stamp.subseconds,
            allow_leap_second~,
          ),
          stamp,
        )
        // The other calendar variation names the same moment.
        let other = @timecode.CcsTime::new(
          layout=@timecode.CcsLayout::new(
            calendar=match stamp.layout.calendar {
              @timecode.CcsCalendar::MonthAndDay =>
                @timecode.CcsCalendar::DayOfYear
              @timecode.CcsCalendar::DayOfYear =>
                @timecode.CcsCalendar::MonthAndDay
            },
            resolution=stamp.layout.resolution,
          ),
          date=stamp.date,
          hour=stamp.hour,
          minute=stamp.minute,
          second=stamp.second,
          subseconds=stamp.subseconds,
          allow_leap_second~,
        )
        let (read, _) = @timecode.CcsTime::decode(
          other.encode()[:],
          allow_leap_second~,
        )
        assert_eq(read.to_parts(), stamp.to_parts())
        // The milliseconds always answer; the nanoseconds answer or raise
        // with `Overflow`, and agree with the milliseconds when they answer.
        let millis = stamp.to_unix_milliseconds()
        try stamp.to_unix_nanoseconds() catch {
          @timecode.TimecodeError::Overflow => ()
          other_error => fail("expected Overflow, got: \{other_error}")
        } noraise {
          nanos => assert_eq(nanos / 1000000L, millis)
        }
        assert_true(stamp.to_string().has_prefix("CCS "))
        assert_true(stamp.to_string().has_suffix(" UTC"))
      }
    }
  }
}

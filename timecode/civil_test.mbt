// Copyright 2026 Mr-Shi123
// SPDX-License-Identifier: Apache-2.0

///|
test "days since 1970-01-01 and calendar dates convert both ways" {
  // Day numbers of the proleptic Gregorian calendar. 1958-01-01, the CCSDS
  // epoch, is 4383 days before 1970-01-01.
  let pairs : Array[(Int64, Int32, Int32, Int32)] = [
    (0L, 1970, 1, 1),
    (1L, 1970, 1, 2),
    (-1L, 1969, 12, 31),
    (-4383L, 1958, 1, 1),
    (10957L, 2000, 1, 1),
    (11016L, 2000, 2, 29),
    (11017L, 2000, 3, 1),
    (16860L, 2016, 2, 29),
    (17154L, 2016, 12, 19),
    (19723L, 2024, 1, 1),
    (47540L, 2100, 2, 28),
    (47541L, 2100, 3, 1),
    (-719162L, 1, 1, 1),
    (2932896L, 9999, 12, 31),
  ]
  for (days, year, month, day) in pairs {
    let date = @timecode.CivilDate::from_days_since_unix_epoch(days)
    assert_eq(date, @timecode.CivilDate::new(year~, month~, day~))
    assert_eq(date.to_days_since_unix_epoch(), days)
  }
}

///|
test "every sampled day from 0001-01-01 to 9999-12-31 converts back to itself" {
  let first = -719162L
  let last = 2932896L
  // Every 97th day of the range ...
  let mut days = first
  while days <= last {
    round_trips(days)
    days = days + 97L
  }
  // ... and every day of the years around the leap year rules and the CCSDS
  // epoch, with the first and the last year.
  for
    year in [
      1582, 1600, 1899, 1900, 1901, 1957, 1958, 1969, 1970, 1971, 1999, 2000, 2001,
      2099, 2100, 2101, 2400, 9998, 9999,
    ] {
    let start = @timecode.CivilDate::new(year~, month=1, day=1).to_days_since_unix_epoch()
    let end = if year == 9999 {
      last + 1L
    } else {
      @timecode.CivilDate::new(year=year + 1, month=1, day=1).to_days_since_unix_epoch()
    }
    for day = start; day < end; day = day + 1L {
      round_trips(day)
    }
  }
}

///|
/// The day converts to a valid date that converts back to the same day.
fn round_trips(days : Int64) -> Unit raise {
  let date = @timecode.CivilDate::from_days_since_unix_epoch(days)
  assert_eq(date.to_days_since_unix_epoch(), days)
  assert_true(date.year >= 1 && date.year <= 9999)
  assert_true(date.month >= 1 && date.month <= 12)
  assert_true(date.day >= 1)
  assert_true(
    date.day <= @timecode.days_in_month(year=date.year, month=date.month),
  )
}

///|
test "leap years follow the divisible by 4, 100 and 400 rule" {
  for year in [1600, 1996, 2000, 2016, 2024, 2400] {
    assert_true(@timecode.is_leap_year(year))
  }
  for year in [1700, 1800, 1900, 1999, 2019, 2100, 2200, 2300] {
    assert_false(@timecode.is_leap_year(year))
  }
  assert_eq(@timecode.days_in_month(year=2000, month=2), 29)
  assert_eq(@timecode.days_in_month(year=1900, month=2), 28)
  assert_eq(@timecode.days_in_month(year=2026, month=2), 28)
  for month in [1, 3, 5, 7, 8, 10, 12] {
    assert_eq(@timecode.days_in_month(year=2026, month~), 31)
  }
  for month in [4, 6, 9, 11] {
    assert_eq(@timecode.days_in_month(year=2026, month~), 30)
  }
  expect_error(
    () => ignore(@timecode.days_in_month(year=2026, month=13)),
    "time code: month is 13, allowed range is 1 to 12",
  )
}

///|
test "the day of the year counts from 1" {
  assert_eq(
    @timecode.CivilDate::new(year=2016, month=1, day=1).to_day_of_year(),
    1,
  )
  assert_eq(
    @timecode.CivilDate::new(year=2016, month=12, day=31).to_day_of_year(),
    366,
  )
  assert_eq(
    @timecode.CivilDate::new(year=2015, month=12, day=31).to_day_of_year(),
    365,
  )
  assert_eq(
    @timecode.CivilDate::new(year=2016, month=2, day=29).to_day_of_year(),
    60,
  )
  assert_eq(
    @timecode.CivilDate::new(year=2015, month=3, day=1).to_day_of_year(),
    60,
  )
}

///|
test "a date has to exist" {
  expect_error(
    () => ignore(@timecode.CivilDate::new(year=2026, month=2, day=29)),
    "time code: day is 29, allowed range is 1 to 28",
  )
  expect_error(
    () => ignore(@timecode.CivilDate::new(year=2000, month=2, day=30)),
    "time code: day is 30, allowed range is 1 to 29",
  )
  expect_error(
    () => ignore(@timecode.CivilDate::new(year=2026, month=4, day=31)),
    "time code: day is 31, allowed range is 1 to 30",
  )
  expect_error(
    () => ignore(@timecode.CivilDate::new(year=2026, month=13, day=1)),
    "time code: month is 13, allowed range is 1 to 12",
  )
  expect_error(
    () => ignore(@timecode.CivilDate::new(year=2026, month=0, day=1)),
    "time code: month is 0, allowed range is 1 to 12",
  )
  expect_error(
    () => ignore(@timecode.CivilDate::new(year=0, month=1, day=1)),
    "time code: year is 0, allowed range is 1 to 9999",
  )
  expect_error(
    () => ignore(@timecode.CivilDate::new(year=10000, month=1, day=1)),
    "time code: year is 10000, allowed range is 1 to 9999",
  )
  // 29 February is a date in a leap year.
  assert_eq(
    @timecode.CivilDate::new(year=2000, month=2, day=29).to_days_since_unix_epoch(),
    11016L,
  )
}

///|
test "days outside the years 1 to 9999 are DateOutOfRange" {
  expect_error(
    () => ignore(@timecode.CivilDate::from_days_since_unix_epoch(2932897L)),
    "time code: 2932897 days from 1970-01-01 is outside the years 1 to 9999",
  )
  expect_error(
    () => ignore(@timecode.CivilDate::from_days_since_unix_epoch(-719163L)),
    "time code: -719163 days from 1970-01-01 is outside the years 1 to 9999",
  )
  expect_error(
    () => {
      ignore(
        @timecode.CivilDate::from_days_since_unix_epoch(9223372036854775807L),
      )
    },
    "time code: 9223372036854775807 days from 1970-01-01 is outside the years 1 to 9999",
  )
  expect_error(
    () => {
      ignore(
        @timecode.CivilDate::from_days_since_unix_epoch(
          -9223372036854775807L - 1L,
        ),
      )
    },
    "time code: -9223372036854775808 days from 1970-01-01 is outside the years 1 to 9999",
  )
  // Both ends are dates.
  assert_eq(
    @timecode.CivilDate::from_days_since_unix_epoch(-719162L).to_string(),
    "0001-01-01",
  )
  assert_eq(
    @timecode.CivilDate::from_days_since_unix_epoch(2932896L).to_string(),
    "9999-12-31",
  )
}

///|
test "a date prints with four digits for the year and two for the rest" {
  assert_eq(
    @timecode.CivilDate::new(year=1958, month=1, day=1).to_string(),
    "1958-01-01",
  )
  assert_eq(
    @timecode.CivilDate::new(year=1, month=12, day=31).to_string(),
    "0001-12-31",
  )
  assert_eq(
    @timecode.CivilDate::from_days_since_unix_epoch(0L).to_string(),
    "1970-01-01",
  )
}

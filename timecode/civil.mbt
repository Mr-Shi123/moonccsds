// Copyright 2026 Mr-Shi123
// SPDX-License-Identifier: Apache-2.0

///|
/// Days from 0001-01-01 to 1970-01-01.
const DAYS_TO_UNIX_EPOCH : Int64 = 719162L

///|
/// Days from 1970-01-01 to 9999-12-31.
const DAYS_TO_LAST_DATE : Int64 = 2932896L

///|
/// The latest year a time code can name (301.0-B-4 annex A).
const LAST_YEAR : Int32 = 9999

///|
/// A date of the Gregorian calendar from 0001-01-01 to 9999-12-31, the range
/// that 301.0-B-4 annex A gives for the year.
///
/// Dates before 1582 follow the rules of the calendar as well: that is what a
/// date read from a time code means.
#derive(Eq, Debug)
pub(all) struct CivilDate {
  /// The year, 1 to 9999.
  year : Int32
  /// The month, 1 to 12.
  month : Int32
  /// The day of the month, at most the length of the month.
  day : Int32
}

///|
/// Creates the date after checking that it exists.
pub fn CivilDate::new(
  year~ : Int32,
  month~ : Int32,
  day~ : Int32,
) -> CivilDate raise TimecodeError {
  let date : CivilDate = { year, month, day, }
  date.validate()
  date
}

///|
fn CivilDate::validate(self : CivilDate) -> Unit raise TimecodeError {
  check_field("year", self.year, 1, LAST_YEAR)
  check_field("month", self.month, 1, 12)
  check_field("day", self.day, 1, month_length(self.year, self.month))
}

///|
/// True when `year` has a 29 February: every year divisible by 4, except the
/// years divisible by 100 that are not divisible by 400.
pub fn is_leap_year(year : Int32) -> Bool {
  (year % 4 == 0 && year % 100 != 0) || year % 400 == 0
}

///|
/// The number of days of `month` in `year`.
pub fn days_in_month(
  year~ : Int32,
  month~ : Int32,
) -> Int32 raise TimecodeError {
  check_field("month", month, 1, 12)
  month_length(year, month)
}

///|
/// The date that comes `days` days after 1970-01-01, or before it when `days`
/// is negative.
pub fn CivilDate::from_days_since_unix_epoch(
  days : Int64,
) -> CivilDate raise TimecodeError {
  guard days >= -DAYS_TO_UNIX_EPOCH && days <= DAYS_TO_LAST_DATE else {
    raise DateOutOfRange(days~)
  }
  // The day counted from 0001-01-01, which is day 1.
  let index = days + DAYS_TO_UNIX_EPOCH + 1L
  let year = year_of(index)
  let day_of_year = index - start_of_year(year) + 1L
  let (month, day) = month_and_day(year, day_of_year)
  { year: year.to_int(), month, day, }
}

///|
/// Days from 1970-01-01 to the start of `date`; negative before 1970.
pub fn CivilDate::to_days_since_unix_epoch(self : CivilDate) -> Int64 {
  start_of_year(self.year.to_int64()) +
  self.to_day_of_year().to_int64() -
  1L -
  DAYS_TO_UNIX_EPOCH -
  1L
}

///|
/// The day of the year, counting from 1: 1 for 1 January and 365 or 366 for
/// 31 December.
pub fn CivilDate::to_day_of_year(self : CivilDate) -> Int32 {
  let mut days = self.day
  for month in 1..<self.month {
    days = days + month_length(self.year, month)
  }
  days
}

///|
/// Formats the proleptic Gregorian date with zero-padded fields.
pub impl Show for CivilDate with fn output(self, logger) {
  logger.write_string(
    "\{digits(self.year.to_int64(), 4)}-\{digits(self.month.to_int64(), 2)}-\{digits(self.day.to_int64(), 2)}",
  )
}

///|
/// Days of `month`, which is 1 to 12.
fn month_length(year : Int32, month : Int32) -> Int32 {
  match month {
    2 => if is_leap_year(year) { 29 } else { 28 }
    4 | 6 | 9 | 11 => 30
    _ => 31
  }
}

///|
/// Days from 0001-01-01 to the first day of `year`: the days of the years
/// before it, each with its leap day.
fn start_of_year(year : Int64) -> Int64 {
  let before = year - 1L
  365L * before + before / 4L - before / 100L + before / 400L + 1L
}

///|
/// The year of the day numbered `index`, counted from 0001-01-01 as day 1.
fn year_of(index : Int64) -> Int64 {
  // A year has 365.2425 days on average, which gets within a year or two;
  // the loops close the gap.
  let mut year = index * 400L / 146097L + 1L
  while index < start_of_year(year) {
    year = year - 1L
  }
  while index >= start_of_year(year + 1L) {
    year = year + 1L
  }
  year
}

///|
/// The month and the day of the month of the `day_of_year`-th day of `year`,
/// counted from 1.
fn month_and_day(year : Int64, day_of_year : Int64) -> (Int32, Int32) {
  let mut month = 1L
  let mut day = day_of_year
  let mut length = month_length(year.to_int(), month.to_int()).to_int64()
  while day > length {
    day = day - length
    month = month + 1L
    length = month_length(year.to_int(), month.to_int()).to_int64()
  }
  (month.to_int(), day.to_int())
}

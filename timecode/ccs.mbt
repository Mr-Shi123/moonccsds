// Copyright 2026 Mr-Shi123
// SPDX-License-Identifier: Apache-2.0

///|
/// Time code identification of a CCS time code: `101` (301.0-B-4
/// section 3.4.2).
const CCS_ID : Int32 = 5

///|
/// The largest resolution (section 3.4.2): six subsecond segments, which tell
/// moments apart by 10^-12 seconds. `111`, a seventh, is not used.
const MAX_RESOLUTION : Int32 = 6

///|
/// The date segments that follow the year in a CCS time field (section 3.4.1).
#derive(Eq, Debug)
pub(all) enum CcsCalendar {
  /// The month of the year and the day of the month, one octet each.
  MonthAndDay
  /// The day of the year, in a 16-bit segment whose first four bits are zero.
  DayOfYear
}

///|
/// Names the calendar representation of the date within the year.
pub impl Show for CcsCalendar with fn output(self, logger) {
  logger.write_string(
    match self {
      MonthAndDay => "month and day of month"
      DayOfYear => "day of year"
    },
  )
}

///|
/// The shape of a CCS time field (section 3.4): the date segments it uses and
/// how many subsecond segments follow the seconds.
#derive(Eq, Debug)
pub(all) struct CcsLayout {
  /// How the two octets following the year identify a date within it.
  calendar : CcsCalendar
  /// Subsecond segments, 0 to 6: the time code resolves a second, then
  /// 10^-2 seconds down to 10^-12 seconds.
  resolution : Int32
}

///|
/// Creates a layout.
pub fn CcsLayout::new(
  calendar~ : CcsCalendar = MonthAndDay,
  resolution~ : Int32 = 0,
) -> CcsLayout raise TimecodeError {
  let layout : CcsLayout = { calendar, resolution, }
  layout.validate()
  layout
}

///|
fn CcsLayout::validate(self : CcsLayout) -> Unit raise TimecodeError {
  check_field("resolution", self.resolution, 0, MAX_RESOLUTION)
}

///|
/// Octets of the time field: two for the year, two for the date within the
/// year, one each for the hour, the minute and the second, then the subsecond
/// segments.
pub fn CcsLayout::length(self : CcsLayout) -> Int32 {
  7 + self.resolution
}

///|
/// `1 s` without a subsecond segment, then `10^-2 s` down to `10^-12 s`.
fn resolution_unit(resolution : Int32) -> String {
  if resolution == 0 {
    "1 s"
  } else {
    "10^-\{2 * resolution} s"
  }
}

///|
/// Describes the date representation and subsecond resolution.
pub impl Show for CcsLayout with fn output(self, logger) {
  logger.write_string(
    "\{self.calendar}, resolution \{resolution_unit(self.resolution)}",
  )
}

///|
/// A CCS time code (301.0-B-4 section 3.4): a Gregorian date and a time of
/// day in binary coded decimal, followed by as many decimal subsecond
/// segments as the resolution gives. The time scale is UTC.
///
/// The parts are numbers, whichever date segments the layout uses: a time
/// code of the day-of-year variation keeps the month and day of month that
/// its day of the year names. A second of 60 is a positive leap second
/// (annex A), which decoding accepts only when `allow_leap_second` is set.
#derive(Eq, Debug)
pub struct CcsTime {
  /// The date segments and the number of subsecond segments.
  layout : CcsLayout
  /// The date.
  date : CivilDate
  /// Hour of the day, 0 to 23.
  hour : Int32
  /// Minute of the hour, 0 to 59.
  minute : Int32
  /// Second of the minute, 0 to 59, or 60 during a positive leap second.
  second : Int32
  /// The subsecond segments, one octet of two decimal digits each: 10^-2
  /// seconds, then 10^-4 seconds, and so on.
  subseconds : Bytes
  /// 1 when the encoded time code carries its P-field, 0 when its layout is
  /// known by other means (section 3.1.1).
  preamble_octets : Int32
}

///|
/// Creates a time code from its parts. `subseconds` must have one octet of
/// two decimal digits for every subsecond segment the layout names.
///
/// A second of 60 is admitted only when `allow_leap_second` is set.
pub fn CcsTime::new(
  layout~ : CcsLayout,
  date~ : CivilDate,
  hour~ : Int32,
  minute~ : Int32,
  second~ : Int32,
  subseconds~ : Bytes = b"",
  allow_leap_second~ : Bool = false,
  preamble_octets~ : Int32 = 1,
) -> CcsTime raise TimecodeError {
  layout.validate()
  date.validate()
  check_field("preamble_octets", preamble_octets, 0, 1)
  check_field("hour", hour, 0, 23)
  check_field("minute", minute, 0, 59)
  check_second(second, allow_leap_second~)
  guard subseconds.length() == layout.resolution else {
    raise FractionalLengthMismatch(
      expected=layout.resolution,
      got=subseconds.length(),
    )
  }
  check_subseconds(subseconds)
  { layout, date, hour, minute, second, subseconds, preamble_octets, }
}

///|
/// Decodes the time code that starts at `offset`.
///
/// Without `layout`, the time code carries its P-field (section 3.4.2), which
/// says which date segments the time field has and how many subsecond
/// segments follow. With `layout`, the time code is the time field alone.
///
/// Every segment is checked against the ranges of annex A: the date has to
/// exist, and the second has to be at most 59 unless `allow_leap_second` is
/// set.
///
/// Returns the time and the number of octets it occupies.
pub fn CcsTime::decode(
  data : BytesView,
  offset~ : Int32 = 0,
  layout? : CcsLayout,
  allow_leap_second~ : Bool = false,
) -> (CcsTime, Int32) raise TimecodeError {
  let (layout, preamble_octets) = match layout {
    Some(layout) => {
      layout.validate()
      (layout, 0)
    }
    None => {
      let first = octet(data, offset, needed=1)
      let id = (first >> 4) & 7
      guard id == CCS_ID else { raise UnknownTimeCode(id~) }
      guard (first & 0x80) == 0 else { raise PreambleTooLong }
      let resolution = first & 7
      guard resolution != 7 else { raise ReservedResolution }
      let layout = CcsLayout::new(
        calendar=if (first & 0x08) == 0 { MonthAndDay } else { DayOfYear },
        resolution~,
      )
      (layout, 1)
    }
  }
  let total = preamble_octets + layout.length()
  guard offset >= 0 && offset <= data.length() - total else {
    raise TooShort(needed=total, available=available(data.length(), offset))
  }
  let pos = offset + preamble_octets
  let year = bcd("year", data[pos].to_int()) * 100 +
    bcd("year", data[pos + 1].to_int())
  let date = match layout.calendar {
    MonthAndDay =>
      CivilDate::new(
        year~,
        month=bcd("month", data[pos + 2].to_int()),
        day=bcd("day", data[pos + 3].to_int()),
      )
    DayOfYear =>
      date_of_day_of_year(
        year,
        bcd("day of year", data[pos + 2].to_int()) * 100 +
        bcd("day of year", data[pos + 3].to_int()),
      )
  }
  let hour = bcd("hour", data[pos + 4].to_int())
  check_field("hour", hour, 0, 23)
  let minute = bcd("minute", data[pos + 5].to_int())
  check_field("minute", minute, 0, 59)
  let second = bcd("second", data[pos + 6].to_int())
  check_second(second, allow_leap_second~)
  let subseconds = data[pos + 7:pos + 7 + layout.resolution].to_owned()
  check_subseconds(subseconds)
  ({ layout, date, hour, minute, second, subseconds, preamble_octets, }, total)
}

///|
/// Octets of the encoded time code: its P-field, if any, and its time field.
pub fn CcsTime::length(self : CcsTime) -> Int32 {
  self.preamble_octets + self.layout.length()
}

///|
/// Writes the time code into `buf` at `offset`: the P-field when the time code
/// has one, then the time field. Returns the number of octets written.
pub fn CcsTime::encode_to(
  self : CcsTime,
  buf : FixedArray[Byte],
  offset~ : Int32 = 0,
) -> Int32 raise TimecodeError {
  let total = self.length()
  guard offset >= 0 && offset <= buf.length() - total else {
    raise TooShort(needed=total, available=available(buf.length(), offset))
  }
  let mut pos = offset
  if self.preamble_octets > 0 {
    let calendar_bit = match self.layout.calendar {
      MonthAndDay => 0
      DayOfYear => 0x08
    }
    buf[pos] = ((CCS_ID << 4) | calendar_bit | self.layout.resolution).to_byte()
    pos = pos + 1
  }
  buf[pos] = to_bcd(self.date.year / 100)
  buf[pos + 1] = to_bcd(self.date.year % 100)
  match self.layout.calendar {
    MonthAndDay => {
      buf[pos + 2] = to_bcd(self.date.month)
      buf[pos + 3] = to_bcd(self.date.day)
    }
    DayOfYear => {
      // The day of the year has three digits at most, so the first four bits
      // stay zero as the standard asks.
      let day_of_year = self.date.to_day_of_year()
      buf[pos + 2] = to_bcd(day_of_year / 100)
      buf[pos + 3] = to_bcd(day_of_year % 100)
    }
  }
  buf[pos + 4] = to_bcd(self.hour)
  buf[pos + 5] = to_bcd(self.minute)
  buf[pos + 6] = to_bcd(self.second)
  for i in 0..<self.subseconds.length() {
    buf[pos + 7 + i] = self.subseconds[i]
  }
  total
}

///|
/// The octets of the time code.
pub fn CcsTime::encode(self : CcsTime) -> Bytes {
  let buf = FixedArray::make(self.length(), b'\x00')
  ignore(self.encode_to(buf)) catch {
    _ => abort("unreachable: the buffer holds the whole time code")
  }
  Bytes::from_array(buf)
}

///|
/// The parts of the time code: the date, the hour, the minute, the second and
/// the subsecond segments.
pub fn CcsTime::to_parts(
  self : CcsTime,
) -> (CivilDate, Int32, Int32, Int32, Bytes) {
  (self.date, self.hour, self.minute, self.second, self.subseconds)
}

///|
/// Milliseconds from the Unix epoch, 1970-01-01T00:00:00 UTC, every day being
/// 86400 seconds. The subsecond segments are cut off at milliseconds, and a
/// second of 60 counts as the first second of the next minute.
pub fn CcsTime::to_unix_milliseconds(self : CcsTime) -> Int64 {
  self.date.to_days_since_unix_epoch() * MILLISECONDS_PER_DAY +
  self.milliseconds_of_day()
}

///|
/// Nanoseconds from the Unix epoch, counted as `to_unix_milliseconds` does;
/// the subsecond segments are cut off at nanoseconds. `Overflow` when the
/// count does not fit in 64 bits, which it does from 1677 to 2262.
pub fn CcsTime::to_unix_nanoseconds(
  self : CcsTime,
) -> Int64 raise TimecodeError {
  let of_day = self.nanoseconds_of_day().reinterpret_as_uint64()
  let days = self.date.to_days_since_unix_epoch()
  // The whole days in nanoseconds do not always fit in 64 bits on their own:
  // a day before 1970-01-01 lies below the range until the time of day is
  // added. So the days are taken as a magnitude, summed wide, and narrowed
  // at the end.
  let whole_days = (if days < 0 { -days } else { days }).reinterpret_as_uint64() *
    86400UL
  let (high, low) = mul_wide(whole_days, 1000000000UL)
  if days >= 0 {
    let (high, low) = wide_add(high, low, of_day)
    or_overflow(wide_to_int64(high, low))
  } else if high != 0UL {
    raise Overflow
  } else if low <= of_day {
    (of_day - low).reinterpret_as_int64()
  } else {
    or_overflow(negated(low - of_day))
  }
}

///|
/// The `day_of_year`-th day of `year`, counted from 1. `year` is 1 to 9999
/// and `day_of_year` at most the length of the year (annex A).
fn date_of_day_of_year(
  year : Int32,
  day_of_year : Int32,
) -> CivilDate raise TimecodeError {
  check_field("year", year, 1, LAST_YEAR)
  let length = if is_leap_year(year) { 366 } else { 365 }
  check_field("day of year", day_of_year, 1, length)
  let first_of_year = CivilDate::new(year~, month=1, day=1)
  CivilDate::from_days_since_unix_epoch(
    first_of_year.to_days_since_unix_epoch() + (day_of_year - 1).to_int64(),
  )
}

///|
/// Checks the second of the minute. A second of 60 is a positive leap second
/// (annex A), which only `allow_leap_second` admits.
fn check_second(
  second : Int32,
  allow_leap_second~ : Bool,
) -> Unit raise TimecodeError {
  check_field("second", second, 0, if allow_leap_second { 60 } else { 59 })
}

///|
/// Checks that every octet is two decimal digits.
fn check_subseconds(subseconds : BytesView) -> Unit raise TimecodeError {
  for byte in subseconds {
    guard is_decimal(byte.to_int()) else {
      raise NotDecimal(field="subseconds", octet=byte.to_int())
    }
  }
}

///|
/// True when both halves of the octet are below 10, so the octet is two
/// decimal digits in binary coded decimal.
fn is_decimal(octet : Int32) -> Bool {
  octet >> 4 < 10 && (octet & 0x0F) < 10
}

///|
/// The number the octet holds as two decimal digits, the more significant one
/// first. `NotDecimal` when a digit is above 9.
fn bcd(field : String, octet : Int32) -> Int32 raise TimecodeError {
  guard is_decimal(octet) else { raise NotDecimal(field~, octet~) }
  (octet >> 4) * 10 + (octet & 0x0F)
}

///|
/// `value`, which is below 100, as two decimal digits in one octet.
fn to_bcd(value : Int32) -> Byte {
  (((value / 10) << 4) | (value % 10)).to_byte()
}

///|
/// Milliseconds of the day, a leap second counted in, with the subsecond
/// segments cut off.
fn CcsTime::milliseconds_of_day(self : CcsTime) -> Int64 {
  let seconds = (self.hour * 3600 + self.minute * 60 + self.second).to_int64()
  seconds * 1000L + decimal_prefix(self.subseconds, 3).reinterpret_as_int64()
}

///|
/// Nanoseconds of the day, a leap second counted in, with the subsecond
/// segments cut off. Always fits in 64 bits.
fn CcsTime::nanoseconds_of_day(self : CcsTime) -> Int64 {
  let seconds = (self.hour * 3600 + self.minute * 60 + self.second).to_int64()
  seconds * 1000000000L +
  decimal_prefix(self.subseconds, 9).reinterpret_as_int64()
}

///|
/// The first `count` decimal digits of the subsecond segments as a number,
/// digits the segments do not have counting as zero. `count` is at most 9, so
/// the number is below 10^9.
fn decimal_prefix(subseconds : BytesView, count : Int32) -> UInt64 {
  let mut value = 0UL
  for i in 0..<count {
    let octet = if i / 2 < subseconds.length() {
      subseconds[i / 2].to_int()
    } else {
      0
    }
    let digit = if i % 2 == 0 { octet >> 4 } else { octet & 0x0F }
    value = value * 10UL + digit.to_uint64()
  }
  value
}

///|
/// `CCS 2026-12-20T12:34:56 UTC`, with the decimal digits of the subsecond
/// segments after a point.
fn CcsTime::describe(self : CcsTime) -> String {
  let buf = StringBuilder::StringBuilder()
  buf.write_string("CCS \{self.date}T")
  buf.write_string(digits(self.hour.to_int64(), 2))
  buf.write_char(':')
  buf.write_string(digits(self.minute.to_int64(), 2))
  buf.write_char(':')
  buf.write_string(digits(self.second.to_int64(), 2))
  if !self.subseconds.is_empty() {
    buf.write_char('.')
    for byte in self.subseconds {
      buf.write_string((byte.to_int() >> 4).to_string())
      buf.write_string((byte.to_int() & 0x0F).to_string())
    }
  }
  buf.write_string(" UTC")
  buf.to_string()
}

///|
/// Formats the UTC date and time with all encoded fractional digits.
pub impl Show for CcsTime with fn output(self, logger) {
  logger.write_string(self.describe())
}

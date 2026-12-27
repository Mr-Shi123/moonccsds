// Copyright 2026 Mr-Shi123
// SPDX-License-Identifier: Apache-2.0

///|
/// Time code identification of a CDS time code: `100` (301.0-B-4
/// section 3.3.2).
const CDS_ID : Int32 = 4

///|
/// Length of the submillisecond segment of a CDS time code (section 3.3.2).
/// Counts elapsed microseconds or picoseconds within the current millisecond.
#derive(Eq, Debug)
pub(all) enum SubmillisecondSegment {
  /// No submillisecond segment: the time code resolves milliseconds.
  Absent
  /// Microseconds, 0 through 999.
  Bits16
  /// Picoseconds, 0 through 999,999,999.
  Bits32
}

///|
/// Octets of the segment in the time field.
pub fn SubmillisecondSegment::octets(self : SubmillisecondSegment) -> Int32 {
  match self {
    Absent => 0
    Bits16 => 2
    Bits32 => 4
  }
}

///|
/// Bits of the segment.
pub fn SubmillisecondSegment::bits(self : SubmillisecondSegment) -> Int32 {
  self.octets() * 8
}

///|
/// Reports whether the segment is absent or holds 16 or 32 bits.
pub impl Show for SubmillisecondSegment with fn output(self, logger) {
  logger.write_string(
    match self {
      Absent => "absent"
      Bits16 => "16 bits"
      Bits32 => "32 bits"
    },
  )
}

///|
/// The shape of a CDS time field (section 3.3): the width of the day segment,
/// whether there is a submillisecond segment, and the epoch.
#derive(Eq, Debug)
pub(all) struct CdsLayout {
  /// Width of the day segment in bits, 16 or 24.
  day_bits : Int32
  /// Width of the optional segment following the milliseconds of day.
  submillisecond_segment : SubmillisecondSegment
  /// Where the days are counted from.
  epoch : TimeEpoch
}

///|
/// Creates a layout.
pub fn CdsLayout::new(
  day_bits~ : Int32 = 16,
  submillisecond_segment~ : SubmillisecondSegment = Absent,
  epoch~ : TimeEpoch = Ccsds,
) -> CdsLayout raise TimecodeError {
  let layout : CdsLayout = { day_bits, submillisecond_segment, epoch, }
  layout.validate()
  layout
}

///|
fn CdsLayout::validate(self : CdsLayout) -> Unit raise TimecodeError {
  guard self.day_bits == 16 || self.day_bits == 24 else {
    raise FieldOutOfRange(field="day_bits", value=self.day_bits, min=16, max=24)
  }
}

///|
/// Octets of the time field: day, milliseconds of day and, if there is one,
/// the submillisecond segment.
pub fn CdsLayout::length(self : CdsLayout) -> Int32 {
  self.day_bits / 8 + 4 + self.submillisecond_segment.octets()
}

///|
/// Lists the day width, submillisecond field and reference epoch.
pub impl Show for CdsLayout with fn output(self, logger) {
  logger.write_string(
    "\{self.day_bits}-bit day segment, submillisecond segment \{self.submillisecond_segment}, epoch \{self.epoch}",
  )
}

///|
/// A CDS time code (301.0-B-4 section 3.3): days from an epoch, milliseconds
/// of the day and, optionally, microseconds or picoseconds within the millisecond.
///
/// The time scale is the one of the epoch, UTC for the CCSDS epoch. A day is
/// taken to be 86400 seconds. A positive leap second is the last second of
/// its day: the milliseconds of day then run past 86,399,999 up to 86,400,999
/// (annex A), which decoding accepts only when `max_ms_of_day` allows it.
#derive(Eq, Debug)
pub struct CdsTime {
  /// Width of the day segment, the submillisecond segment and the epoch.
  layout : CdsLayout
  /// Days from the epoch.
  day : UInt32
  /// Milliseconds of the day: 0 to 86,399,999, or up to 86,400,999 during a
  /// positive leap second.
  ms_of_day : UInt32
  /// Microseconds in Bits16, picoseconds in Bits32, or zero when absent.
  submilliseconds : UInt32
  /// 1 when the encoded time code carries its P-field, 0 when its layout is
  /// known by other means (section 3.1.1).
  preamble_octets : Int32
}

///|
/// Creates a time code from its parts. `submilliseconds` must fit the segment
/// the layout names.
///
/// `max_ms_of_day` is the largest count of milliseconds of day accepted:
/// `MAX_MS_OF_DAY`, or `MAX_MS_OF_DAY_LEAP` for a day with a positive leap
/// second.
pub fn CdsTime::new(
  layout~ : CdsLayout,
  day~ : UInt32,
  ms_of_day~ : UInt32,
  submilliseconds~ : UInt32 = 0,
  max_ms_of_day~ : Int32 = MAX_MS_OF_DAY,
  preamble_octets~ : Int32 = 1,
) -> CdsTime raise TimecodeError {
  layout.validate()
  check_field("preamble_octets", preamble_octets, 0, 1)
  let max_day = max_of_octets(layout.day_bits / 8)
  guard day.to_uint64() <= max_day else {
    raise ValueTooLarge(field="day", value=day.to_uint64(), max=max_day)
  }
  let max_submilliseconds = match layout.submillisecond_segment {
    Absent => 0UL
    Bits16 => 999UL
    Bits32 => 999999999UL
  }
  guard submilliseconds.to_uint64() <= max_submilliseconds else {
    raise ValueTooLarge(
      field="submilliseconds",
      value=submilliseconds.to_uint64(),
      max=max_submilliseconds,
    )
  }
  check_ms_of_day(ms_of_day, max_ms_of_day~)
  { layout, day, ms_of_day, submilliseconds, preamble_octets, }
}

///|
/// Decodes the time code that starts at `offset`.
///
/// Without `layout`, the time code carries its P-field (section 3.3.2), which
/// says how long the time field is. With `layout`, the time code is the time
/// field alone. A time code that counts from an agency-defined epoch does not
/// say where that epoch is, so `agency_epoch_unix_millis` must then give its
/// offset from the Unix epoch in milliseconds.
///
/// The milliseconds of day must not exceed `max_ms_of_day`, which defaults to
/// the last millisecond of a day without a leap second.
///
/// Returns the time and the number of octets it occupies.
pub fn CdsTime::decode(
  data : BytesView,
  offset~ : Int32 = 0,
  layout? : CdsLayout,
  agency_epoch_unix_millis? : Int64,
  max_ms_of_day~ : Int32 = MAX_MS_OF_DAY,
) -> (CdsTime, Int32) raise TimecodeError {
  let (layout, preamble_octets) = match layout {
    Some(layout) => {
      layout.validate()
      (layout, 0)
    }
    None => {
      let first = octet(data, offset, needed=1)
      let id = (first >> 4) & 7
      guard id == CDS_ID else { raise UnknownTimeCode(id~) }
      guard (first & 0x80) == 0 else { raise PreambleTooLong }
      let submillisecond_segment = match first & 3 {
        0 => Absent
        1 => Bits16
        2 => Bits32
        _ => raise ReservedSubmilliseconds
      }
      let epoch = resolve_epoch((first & 0x08) != 0, agency_epoch_unix_millis)
      let layout = CdsLayout::new(
        day_bits=if (first & 0x04) == 0 { 16 } else { 24 },
        submillisecond_segment~,
        epoch~,
      )
      (layout, 1)
    }
  }
  let total = preamble_octets + layout.length()
  guard offset >= 0 && offset <= data.length() - total else {
    raise TooShort(needed=total, available=available(data.length(), offset))
  }
  let day_octets = layout.day_bits / 8
  let mut day = 0UL
  for i in 0..<day_octets {
    day = (day << 8) | data[offset + preamble_octets + i].to_uint64()
  }
  let ms_start = offset + preamble_octets + day_octets
  let mut ms_of_day = 0UL
  for i in 0..<4 {
    ms_of_day = (ms_of_day << 8) | data[ms_start + i].to_uint64()
  }
  let sub_start = ms_start + 4
  let mut submilliseconds = 0UL
  for i in 0..<layout.submillisecond_segment.octets() {
    submilliseconds = (submilliseconds << 8) | data[sub_start + i].to_uint64()
  }
  (
    CdsTime::new(
      layout~,
      day=day.to_uint(),
      ms_of_day=ms_of_day.to_uint(),
      submilliseconds=submilliseconds.to_uint(),
      preamble_octets~,
      max_ms_of_day~,
    ),
    total,
  )
}

///|
/// Octets of the encoded time code: its P-field, if any, and its time field.
pub fn CdsTime::length(self : CdsTime) -> Int32 {
  self.preamble_octets + self.layout.length()
}

///|
/// Writes the time code into `buf` at `offset`: the P-field when the time code
/// has one, then the time field. Returns the number of octets written.
pub fn CdsTime::encode_to(
  self : CdsTime,
  buf : FixedArray[Byte],
  offset~ : Int32 = 0,
) -> Int32 raise TimecodeError {
  let total = self.length()
  guard offset >= 0 && offset <= buf.length() - total else {
    raise TooShort(needed=total, available=available(buf.length(), offset))
  }
  let mut pos = offset
  if self.preamble_octets > 0 {
    let epoch_bit = match self.layout.epoch {
      Ccsds => 0
      Agency(_) => 0x08
    }
    let day_length_bit = ((self.layout.day_bits - 16) / 8) << 2
    let submillisecond_bits = self.layout.submillisecond_segment.octets() / 2
    buf[pos] = ((CDS_ID << 4) | epoch_bit | day_length_bit | submillisecond_bits).to_byte()
    pos = pos + 1
  }
  let day_octets = self.layout.day_bits / 8
  for i in 0..<day_octets {
    let shift = 8 * (day_octets - 1 - i)
    buf[pos + i] = ((self.day.to_uint64() >> shift) & 0xFFUL).to_byte()
  }
  pos = pos + day_octets
  for i in 0..<4 {
    buf[pos + i] = ((self.ms_of_day >> (8 * (3 - i))) & 0xFFU).to_byte()
  }
  pos = pos + 4
  let octets = self.layout.submillisecond_segment.octets()
  for i in 0..<octets {
    buf[pos + i] = ((self.submilliseconds >> (8 * (octets - 1 - i))) & 0xFFU).to_byte()
  }
  total
}

///|
/// The octets of the time code.
pub fn CdsTime::encode(self : CdsTime) -> Bytes {
  let buf = FixedArray::make(self.length(), b'\x00')
  ignore(self.encode_to(buf)) catch {
    _ => abort("unreachable: the buffer holds the whole time code")
  }
  Bytes::from_array(buf)
}

///|
/// The three segments of the time field: days from the epoch, milliseconds
/// of the day, and the submillisecond segment.
pub fn CdsTime::to_parts(self : CdsTime) -> (UInt32, UInt32, UInt32) {
  (self.day, self.ms_of_day, self.submilliseconds)
}

///|
/// Milliseconds from the epoch, the submillisecond segment cut off.
/// `Overflow` when the count does not fit in 64 bits.
pub fn CdsTime::to_milliseconds_since_epoch(
  self : CdsTime,
) -> Int64 raise TimecodeError {
  let (high, low) = self.wide_milliseconds()
  or_overflow(wide_to_int64(high, low))
}

///|
/// Nanoseconds from the epoch, the fraction of a nanosecond cut off.
/// `Overflow` when the count does not fit in 64 bits.
pub fn CdsTime::to_nanoseconds_since_epoch(
  self : CdsTime,
) -> Int64 raise TimecodeError {
  let (high, low) = self.wide_nanoseconds()
  or_overflow(wide_to_int64(high, low))
}

///|
/// Milliseconds from the Unix epoch, 1970-01-01T00:00:00, every day being
/// 86400 seconds. A leap second counts as the first second of the next day.
pub fn CdsTime::to_unix_milliseconds(
  self : CdsTime,
) -> Int64 raise TimecodeError {
  let (high, low) = self.wide_milliseconds()
  or_overflow(
    wide_to_int64_offset(high, low, self.layout.epoch.to_unix_millis()),
  )
}

///|
/// Nanoseconds from the Unix epoch, counted as `to_unix_milliseconds` does.
pub fn CdsTime::to_unix_nanoseconds(
  self : CdsTime,
) -> Int64 raise TimecodeError {
  let (high, low) = self.wide_nanoseconds()
  let epoch = or_overflow(
    mul_checked(self.layout.epoch.to_unix_millis(), 1000000L),
  )
  or_overflow(wide_to_int64_offset(high, low, epoch))
}

///|
/// The calendar date of the day.
pub fn CdsTime::to_civil_date(self : CdsTime) -> CivilDate raise TimecodeError {
  CivilDate::from_days_since_unix_epoch(
    floor_div(or_overflow(self.start_of_day()), MILLISECONDS_PER_DAY),
  )
}

///|
/// The day in milliseconds plus the milliseconds of day, which always fits in
/// 64 bits.
fn CdsTime::wide_milliseconds(self : CdsTime) -> (UInt64, UInt64) {
  let days = self.day.to_uint64() * 86400000UL
  (0UL, days + self.ms_of_day.to_uint64())
}

///|
/// The milliseconds since the epoch in nanoseconds plus the submillisecond
/// segment in nanoseconds, which may need 78 bits.
fn CdsTime::wide_nanoseconds(self : CdsTime) -> (UInt64, UInt64) {
  let (_, milliseconds) = self.wide_milliseconds()
  let (high, low) = mul_wide(milliseconds, 1000000UL)
  wide_add(high, low, self.submilliseconds_in_nanoseconds())
}

///|
/// Milliseconds from the Unix epoch to the start of the day, or `None` when
/// they do not fit in 64 bits.
fn CdsTime::start_of_day(self : CdsTime) -> Int64? {
  let days = self.day.to_int64() * MILLISECONDS_PER_DAY
  add_checked(self.layout.epoch.to_unix_millis(), days)
}

///|
/// The submillisecond segment in nanoseconds, cut off at a nanosecond.
fn CdsTime::submilliseconds_in_nanoseconds(self : CdsTime) -> UInt64 {
  let value = self.submilliseconds.to_uint64()
  match self.layout.submillisecond_segment {
    Absent => 0UL
    Bits16 => value * 1000UL
    Bits32 => value / 1000UL
  }
}

///|
/// Checks `max_ms_of_day` and that `ms_of_day` is a time of day.
fn check_ms_of_day(
  ms_of_day : UInt32,
  max_ms_of_day~ : Int32,
) -> Unit raise TimecodeError {
  check_field("max_ms_of_day", max_ms_of_day, 0, MAX_MS_OF_DAY_LEAP)
  guard ms_of_day.to_int64() <= max_ms_of_day.to_int64() else {
    raise MillisecondsOfDayOutOfRange(value=ms_of_day, max=max_ms_of_day)
  }
}

///|
/// The calendar date and the milliseconds of the day; `None` when the date
/// does not fit.
fn CdsTime::calendar(self : CdsTime) -> (CivilDate, Int64)? {
  let start_of_day = match self.start_of_day() {
    Some(start_of_day) => start_of_day
    None => return None
  }
  try {
    let date = CivilDate::from_days_since_unix_epoch(
      floor_div(start_of_day, MILLISECONDS_PER_DAY),
    )
    Some((date, self.ms_of_day.to_int64()))
  } catch {
    _ => None
  }
}

///|
/// CDS calendar time with an optional microsecond or picosecond count for a
/// submillisecond segment. When the date does not fit, the parts.
fn CdsTime::describe(self : CdsTime) -> String {
  let buf = StringBuilder::StringBuilder()
  buf.write_string("CDS ")
  match self.calendar() {
    None =>
      buf.write_string(
        "day=\{self.day}, ms_of_day=\{self.ms_of_day}, submilliseconds=\{self.submilliseconds}, epoch \{self.layout.epoch}",
      )
    Some((date, ms_of_day)) => {
      write_date_time(buf, date, ms_of_day)
      if self.submilliseconds != 0U {
        let unit = if self.layout.submillisecond_segment is Bits16 {
          "us"
        } else {
          "ps"
        }
        buf.write_string(" + \{self.submilliseconds} \{unit}")
      }
      buf.write_string(
        match self.layout.epoch {
          Ccsds => " UTC"
          Agency(_) => ", agency-defined epoch"
        },
      )
    }
  }
  buf.to_string()
}

///|
/// Shows calendar time when representable, otherwise the encoded parts.
pub impl Show for CdsTime with fn output(self, logger) {
  logger.write_string(self.describe())
}

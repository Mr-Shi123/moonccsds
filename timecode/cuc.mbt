// Copyright 2026 Mr-Shi123
// SPDX-License-Identifier: Apache-2.0

///|
/// Time code identification of a CUC time code that counts from the 1958
/// epoch: `001` (301.0-B-4 section 3.2.2).
const CUC_ID_CCSDS_EPOCH : Int32 = 1

///|
/// Time code identification of a CUC time code that counts from an
/// agency-defined epoch: `010`.
const CUC_ID_AGENCY_EPOCH : Int32 = 2

///|
/// The shape of a CUC time field (section 3.2): how many octets hold the basic
/// time and how many the fractional time, and which epoch they count from.
#derive(Eq, Debug)
pub(all) struct CucLayout {
  /// Octets of the basic time, 1 to 7: a big-endian count of basic time units
  /// from the epoch. The unit is taken to be the second, the one the standard
  /// recommends for correlating with Earth-based clocks (section 3.2.1).
  basic_octets : Int32
  /// Octets of the fractional time, 0 to 10: a binary fraction of one basic
  /// time unit, most significant octet first.
  fractional_octets : Int32
  /// Where the count starts.
  epoch : TimeEpoch
}

///|
/// Creates a layout.
pub fn CucLayout::new(
  basic_octets~ : Int32,
  fractional_octets~ : Int32 = 0,
  epoch~ : TimeEpoch = Ccsds,
) -> CucLayout raise TimecodeError {
  let layout : CucLayout = { basic_octets, fractional_octets, epoch, }
  layout.validate()
  layout
}

///|
fn CucLayout::validate(self : CucLayout) -> Unit raise TimecodeError {
  check_field("basic_octets", self.basic_octets, 1, 7)
  check_field("fractional_octets", self.fractional_octets, 0, 10)
}

///|
/// Octets of the time field: basic time and fractional time.
pub fn CucLayout::length(self : CucLayout) -> Int32 {
  self.basic_octets + self.fractional_octets
}

///|
/// Reports the basic and fractional field lengths and the origin of time.
pub impl Show for CucLayout with fn output(self, logger) {
  logger.write_string(
    "\{self.basic_octets} octets of basic time, \{self.fractional_octets} octets of fractional time, epoch \{self.epoch}",
  )
}

///|
/// A CUC time code (301.0-B-4 section 3.2): a count of seconds from an epoch
/// with a binary fraction of a second.
///
/// The time scale is the one of the epoch. For the CCSDS epoch that is TAI, so
/// a CUC time code has no leap seconds. This library carries no leap second
/// table: converting to UTC takes the TAI - UTC offset from the caller.
#derive(Eq, Debug)
pub struct CucTime {
  /// Octets of basic and fractional time, and the epoch they count from.
  layout : CucLayout
  /// The basic time: seconds from the epoch.
  basic : UInt64
  /// The fractional time as transmitted: a binary fraction of one second,
  /// most significant octet first. It is kept as it came, so that encoding
  /// gives back the octets that were decoded.
  fractional : Bytes
  /// Octets of P-field in the encoded time code: 0 when its layout is known by
  /// other means (section 3.1.1), 1, or 2 when the extension octet is there.
  preamble_octets : Int32
  /// Bits 6-7 of the extension octet, reserved for mission definition. 0 when
  /// there is no extension octet.
  mission_bits : Int32
  /// Octets of basic time that the first P-field octet counts, the rest being
  /// counted in the extension octet.
  priv basic_in_first : Int32
  /// Octets of fractional time that the first P-field octet counts.
  priv fractional_in_first : Int32
}

///|
/// Creates a time code from its parts. `fractional` must have the length the
/// layout gives.
///
/// `preamble_octets` says how many octets of P-field `encode_to` writes, and
/// is a minimum: the extension octet is written whenever the layout needs it,
/// that is with more than four octets of basic time or more than three of
/// fractional time, or when `mission_bits` is not 0.
pub fn CucTime::new(
  layout~ : CucLayout,
  basic~ : UInt64,
  fractional~ : Bytes = b"",
  mission_bits~ : Int32 = 0,
  preamble_octets~ : Int32 = 1,
) -> CucTime raise TimecodeError {
  layout.validate()
  check_field("mission_bits", mission_bits, 0, 3)
  check_field("preamble_octets", preamble_octets, 0, 2)
  guard fractional.length() == layout.fractional_octets else {
    raise FractionalLengthMismatch(
      expected=layout.fractional_octets,
      got=fractional.length(),
    )
  }
  let max_basic = max_of_octets(layout.basic_octets)
  guard basic <= max_basic else {
    raise ValueTooLarge(field="basic", value=basic, max=max_basic)
  }
  // The first P-field octet counts up to four octets of basic time and three
  // of fractional time; the extension octet counts the rest.
  let basic_in_first = if layout.basic_octets < 4 {
    layout.basic_octets - 1
  } else {
    3
  }
  let fractional_in_first = if layout.fractional_octets < 3 {
    layout.fractional_octets
  } else {
    3
  }
  let needs_extension = layout.basic_octets - 1 > basic_in_first ||
    layout.fractional_octets > fractional_in_first ||
    mission_bits != 0
  let preamble_octets = if preamble_octets == 0 {
    0
  } else if needs_extension {
    2
  } else {
    preamble_octets
  }
  {
    layout,
    basic,
    fractional,
    preamble_octets,
    mission_bits,
    basic_in_first,
    fractional_in_first,
  }
}

///|
/// Decodes the time code that starts at `offset`.
///
/// Without `layout`, the time code carries its P-field (section 3.2.2): one
/// octet, or two with the extension octet, which say how long the time field
/// is. With `layout`, the time code is the time field alone. A time code that
/// counts from an agency-defined epoch does not say where that epoch is, so
/// `agency_epoch_unix_millis` must then give its offset from the Unix epoch
/// in milliseconds.
///
/// Returns the time and the number of octets it occupies.
pub fn CucTime::decode(
  data : BytesView,
  offset~ : Int32 = 0,
  layout? : CucLayout,
  agency_epoch_unix_millis? : Int64,
) -> (CucTime, Int32) raise TimecodeError {
  let (
    layout,
    preamble_octets,
    basic_in_first,
    fractional_in_first,
    mission_bits,
  ) = match layout {
    Some(layout) => {
      layout.validate()
      (layout, 0, 0, 0, 0)
    }
    None => {
      let first = octet(data, offset, needed=1)
      let id = (first >> 4) & 7
      guard id == CUC_ID_CCSDS_EPOCH || id == CUC_ID_AGENCY_EPOCH else {
        raise UnknownTimeCode(id~)
      }
      let extended = (first & 0x80) != 0
      guard !extended || offset + 1 < data.length() else {
        raise TooShort(needed=2, available=available(data.length(), offset))
      }
      let second = if extended { data[offset + 1].to_int() } else { 0 }
      guard (second & 0x80) == 0 else { raise PreambleTooLong }
      let basic_octets = ((first >> 2) & 3) + ((second >> 5) & 3) + 1
      let fractional_octets = (first & 3) + ((second >> 2) & 7)
      let epoch = resolve_epoch(
        id == CUC_ID_AGENCY_EPOCH,
        agency_epoch_unix_millis,
      )
      (
        CucLayout::new(basic_octets~, fractional_octets~, epoch~),
        if extended {
          2
        } else {
          1
        },
        (first >> 2) & 3,
        first & 3,
        second & 3,
      )
    }
  }
  let total = preamble_octets + layout.length()
  guard offset >= 0 && offset <= data.length() - total else {
    raise TooShort(needed=total, available=available(data.length(), offset))
  }
  let start = offset + preamble_octets
  let mut basic = 0UL
  for i in 0..<layout.basic_octets {
    basic = (basic << 8) | data[start + i].to_uint64()
  }
  let fractional = data[start + layout.basic_octets:offset + total].to_owned()
  (
    {
      layout,
      basic,
      fractional,
      preamble_octets,
      mission_bits,
      basic_in_first,
      fractional_in_first,
    },
    total,
  )
}

///|
/// Octets of the encoded time code: its P-field, if any, and its time field.
pub fn CucTime::length(self : CucTime) -> Int32 {
  self.preamble_octets + self.layout.length()
}

///|
/// Writes the time code into `buf` at `offset`: the P-field when the time code
/// has one, then the time field. Returns the number of octets written.
pub fn CucTime::encode_to(
  self : CucTime,
  buf : FixedArray[Byte],
  offset~ : Int32 = 0,
) -> Int32 raise TimecodeError {
  let total = self.length()
  guard offset >= 0 && offset <= buf.length() - total else {
    raise TooShort(needed=total, available=available(buf.length(), offset))
  }
  let mut pos = offset
  if self.preamble_octets > 0 {
    let id = match self.layout.epoch {
      Ccsds => CUC_ID_CCSDS_EPOCH
      Agency(_) => CUC_ID_AGENCY_EPOCH
    }
    let extension = if self.preamble_octets == 2 { 0x80 } else { 0 }
    buf[pos] = (extension |
    (id << 4) |
    (self.basic_in_first << 2) |
    self.fractional_in_first).to_byte()
    pos = pos + 1
    if self.preamble_octets == 2 {
      let basic_extra = self.layout.basic_octets - 1 - self.basic_in_first
      let fractional_extra = self.layout.fractional_octets -
        self.fractional_in_first
      buf[pos] = ((basic_extra << 5) |
      (fractional_extra << 2) |
      self.mission_bits).to_byte()
      pos = pos + 1
    }
  }
  for i in 0..<self.layout.basic_octets {
    let shift = 8 * (self.layout.basic_octets - 1 - i)
    buf[pos + i] = ((self.basic >> shift) & 0xFFUL).to_byte()
  }
  pos = pos + self.layout.basic_octets
  for i in 0..<self.fractional.length() {
    buf[pos + i] = self.fractional[i]
  }
  total
}

///|
/// The octets of the time code.
pub fn CucTime::encode(self : CucTime) -> Bytes {
  let buf = FixedArray::make(self.length(), b'\x00')
  ignore(self.encode_to(buf)) catch {
    _ => abort("unreachable: the buffer holds the whole time code")
  }
  Bytes::from_array(buf)
}

///|
/// The two parts of the time field: the basic time, and the fractional
/// octets as transmitted.
pub fn CucTime::to_parts(self : CucTime) -> (UInt64, Bytes) {
  (self.basic, self.fractional)
}

///|
/// Milliseconds from the epoch, the fraction of a millisecond cut off.
/// `Overflow` when the count does not fit in 64 bits.
pub fn CucTime::to_milliseconds_since_epoch(
  self : CucTime,
) -> Int64 raise TimecodeError {
  let (high, low) = self.wide_milliseconds()
  or_overflow(wide_to_int64(high, low))
}

///|
/// Nanoseconds from the epoch, the fraction of a nanosecond cut off.
/// `Overflow` when the count does not fit in 64 bits.
pub fn CucTime::to_nanoseconds_since_epoch(
  self : CucTime,
) -> Int64 raise TimecodeError {
  let (high, low) = self.wide_nanoseconds()
  or_overflow(wide_to_int64(high, low))
}

///|
/// Milliseconds from the Unix epoch, 1970-01-01T00:00:00, less
/// `tai_minus_utc_seconds` seconds.
///
/// This library has no leap second table, so the caller says how far the time
/// scale of the time code is ahead of the one wanted. For the CCSDS epoch,
/// whose CUC time codes count on TAI, that is TAI - UTC at the instant: 37
/// seconds since 2017. An agency-defined epoch lies where the caller put it;
/// pass 0 when its offset was given in the time scale wanted here.
pub fn CucTime::to_unix_milliseconds(
  self : CucTime,
  tai_minus_utc_seconds~ : Int32,
) -> Int64 raise TimecodeError {
  let (high, low) = self.wide_milliseconds()
  or_overflow(
    wide_to_int64_offset(
      high,
      low,
      self.epoch_offset_milliseconds(tai_minus_utc_seconds),
    ),
  )
}

///|
/// Nanoseconds from the Unix epoch, counted as `to_unix_milliseconds` does.
pub fn CucTime::to_unix_nanoseconds(
  self : CucTime,
  tai_minus_utc_seconds~ : Int32,
) -> Int64 raise TimecodeError {
  let (high, low) = self.wide_nanoseconds()
  let offset = self.epoch_offset_milliseconds(tai_minus_utc_seconds)
  let epoch = or_overflow(mul_checked(offset, 1000000L))
  or_overflow(wide_to_int64_offset(high, low, epoch))
}

///|
/// The calendar date, counted as `to_unix_milliseconds` does.
pub fn CucTime::to_civil_date(
  self : CucTime,
  tai_minus_utc_seconds~ : Int32,
) -> CivilDate raise TimecodeError {
  CivilDate::from_days_since_unix_epoch(
    floor_div(
      self.to_unix_milliseconds(tai_minus_utc_seconds~),
      MILLISECONDS_PER_DAY,
    ),
  )
}

///|
/// Where the epoch lies relative to the Unix epoch in milliseconds, on the
/// time scale wanted.
fn CucTime::epoch_offset_milliseconds(
  self : CucTime,
  tai_minus_utc_seconds : Int32,
) -> Int64 raise TimecodeError {
  let offset = tai_minus_utc_seconds.to_int64() * 1000L
  or_overflow(sub_checked(self.layout.epoch.to_unix_millis(), offset))
}

///|
/// `basic × 1000` plus the fraction in milliseconds, as a value that may
/// need 66 bits.
fn CucTime::wide_milliseconds(self : CucTime) -> (UInt64, UInt64) {
  let (high, low) = mul_wide(self.basic, 1000UL)
  wide_add(high, low, scale_fraction(self.fractional[:], 1000UL))
}

///|
/// `basic × 10^9` plus the fraction in nanoseconds, as a value that may need
/// 66 bits.
fn CucTime::wide_nanoseconds(self : CucTime) -> (UInt64, UInt64) {
  let (high, low) = mul_wide(self.basic, 1000000000UL)
  wide_add(high, low, scale_fraction(self.fractional[:], 1000000000UL))
}

///|
/// The calendar date and the milliseconds of the day, in the calendar of the
/// Unix epoch on the time scale of the time code; `None` when that does not
/// fit.
fn CucTime::calendar(self : CucTime) -> (CivilDate, Int64)? {
  try {
    let (high, low) = self.wide_milliseconds()
    let unix = match
      wide_to_int64_offset(high, low, self.epoch_offset_milliseconds(0)) {
      Some(unix) => unix
      None => return None
    }
    let days = floor_div(unix, MILLISECONDS_PER_DAY)
    let date = CivilDate::from_days_since_unix_epoch(days)
    Some((date, unix - days * MILLISECONDS_PER_DAY))
  } catch {
    _ => None
  }
}

///|
/// `CUC 1958-01-01T03:25:45.500 TAI`, with ` + 0x0001/0x10000 s` for a
/// fraction beyond the millisecond. When the date does not fit, the parts.
fn CucTime::describe(self : CucTime) -> String {
  let buf = StringBuilder::StringBuilder()
  buf.write_string("CUC ")
  match self.calendar() {
    None =>
      buf.write_string(
        "basic=\{self.basic}, fractional=\{hex(self.fractional[:])}, epoch \{self.layout.epoch}",
      )
    Some((date, ms_of_day)) => {
      write_date_time(buf, date, ms_of_day)
      if has_sub_millisecond(self.fractional[:]) {
        buf.write_string(
          " + \{hex(self.fractional[:])}/\{hex_power_of_two(8 * self.fractional.length())} s",
        )
      }
      buf.write_string(
        match self.layout.epoch {
          Ccsds => " TAI"
          Agency(_) => ", agency-defined epoch"
        },
      )
    }
  }
  buf.to_string()
}

///|
/// Shows a calendar reading when possible, otherwise the encoded parts.
pub impl Show for CucTime with fn output(self, logger) {
  logger.write_string(self.describe())
}

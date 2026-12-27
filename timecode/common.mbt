// Copyright 2026 Mr-Shi123
// SPDX-License-Identifier: Apache-2.0

///|
/// Days from the CCSDS epoch, 1958-01-01, to the Unix epoch, 1970-01-01.
pub const CCSDS_EPOCH_UNIX_DAYS : Int32 = 4383

///|
/// Where the CCSDS epoch lies relative to the Unix epoch, in milliseconds.
pub const CCSDS_EPOCH_UNIX_MILLIS : Int64 = -378691200000L

///|
/// Milliseconds in a day, which the time codes take to be 86400 seconds.
pub const MILLISECONDS_PER_DAY : Int64 = 86400000L

///|
/// Largest milliseconds of day of a day without a leap second (301.0-B-4
/// annex A).
pub const MAX_MS_OF_DAY : Int32 = 86399999

///|
/// Largest milliseconds of day of a day with a positive leap second
/// (annex A).
pub const MAX_MS_OF_DAY_LEAP : Int32 = 86400999

///|
/// The epoch a time code counts from.
#derive(Eq, Debug)
pub(all) enum TimeEpoch {
  /// 1958 January 1, 00:00:00, the epoch the CCSDS recommends (301.0-B-4
  /// sections 3.2.1 and 3.3.1). CUC counts from it on TAI, CDS on UTC.
  Ccsds
  /// An epoch defined by an agency, given as its offset in milliseconds from
  /// the Unix epoch, 1970-01-01T00:00:00; negative for an epoch before it.
  Agency(unix_millis~ : Int64)
}

///|
/// Offset of the epoch from the Unix epoch in milliseconds.
pub fn TimeEpoch::to_unix_millis(self : TimeEpoch) -> Int64 {
  match self {
    Ccsds => CCSDS_EPOCH_UNIX_MILLIS
    Agency(unix_millis~) => unix_millis
  }
}

///|
/// Identifies the CCSDS origin or the agency offset from the Unix epoch.
pub impl Show for TimeEpoch with fn output(self, logger) {
  logger.write_string(
    match self {
      Ccsds => "1958-01-01"
      Agency(unix_millis~) =>
        "an agency-defined epoch, \{unix_millis} ms from the Unix epoch"
    },
  )
}

///|
const I64_MAX : UInt64 = 0x7FFFFFFFFFFFFFFFUL

///|
const I64_MAX_SIGNED : Int64 = 9223372036854775807L

///|
const I64_MIN : Int64 = -9223372036854775807 - 1

///|
/// `a + b`, or `None` when the sum does not fit in 64 bits.
fn add_checked(a : Int64, b : Int64) -> Int64? {
  if b > 0 && a > I64_MAX_SIGNED - b {
    None
  } else if b < 0 && a < I64_MIN - b {
    None
  } else {
    Some(a + b)
  }
}

///|
/// `a - b`, or `None` when the difference does not fit in 64 bits.
fn sub_checked(a : Int64, b : Int64) -> Int64? {
  if b == I64_MIN {
    // Only a negative `a` stays in range once the minimum is subtracted.
    if a < 0 {
      Some(a - b)
    } else {
      None
    }
  } else {
    add_checked(a, -b)
  }
}

///|
/// `a × b`, or `None` when the product does not fit in 64 bits. `b` is
/// above zero.
fn mul_checked(a : Int64, b : Int64) -> Int64? {
  // Both bounds hold as they are: the upper bound rounds down and the lower
  // bound rounds up, which is what integer division does to a negative value.
  if a > I64_MAX_SIGNED / b || a < I64_MIN / b {
    None
  } else {
    Some(a * b)
  }
}

///|
/// The value, or `Overflow` when there is none.
fn[T] or_overflow(value : T?) -> T raise TimecodeError {
  match value {
    Some(value) => value
    None => raise Overflow
  }
}

///|
/// `high × 2^64 + low + part` as its high and low 64 bits.
fn wide_add(high : UInt64, low : UInt64, part : UInt64) -> (UInt64, UInt64) {
  let (carry, low) = add_with_carry(low, part)
  (high + carry, low)
}

///|
/// `high × 2^64 + low` as a signed 64-bit integer, or `None` when it does not
/// fit.
fn wide_to_int64(high : UInt64, low : UInt64) -> Int64? {
  if high == 0UL && low <= I64_MAX {
    Some(low.reinterpret_as_int64())
  } else {
    None
  }
}

///|
/// `high × 2^64 + low + d` as a signed 64-bit integer, or `None` when it does
/// not fit. The wide value is non-negative, and `d` may pull it back into
/// range.
fn wide_to_int64_offset(high : UInt64, low : UInt64, d : Int64) -> Int64? {
  if d >= 0 {
    let limit = I64_MAX - d.reinterpret_as_uint64()
    if high == 0UL && low <= limit {
      Some((low + d.reinterpret_as_uint64()).reinterpret_as_int64())
    } else {
      None
    }
  } else if high != 0UL {
    // At least 2^64, with at most 2^63 subtracted from it.
    None
  } else {
    let magnitude = d.lnot().reinterpret_as_uint64() + 1UL
    if low >= magnitude {
      if low - magnitude <= I64_MAX {
        Some((low - magnitude).reinterpret_as_int64())
      } else {
        None
      }
    } else {
      negated(magnitude - low)
    }
  }
}

///|
/// `-magnitude`, or `None` when it does not fit in 64 bits.
fn negated(magnitude : UInt64) -> Int64? {
  if magnitude < 0x8000000000000000UL {
    Some(-magnitude.reinterpret_as_int64())
  } else if magnitude == 0x8000000000000000UL {
    Some(I64_MIN)
  } else {
    None
  }
}

///|
/// The largest value that fits in `octets` octets.
fn max_of_octets(octets : Int32) -> UInt64 {
  (1UL << (8 * octets)) - 1UL
}

///|
/// `a × b` as its high and low 64 bits. `b` must be below 2^32.
fn mul_wide(a : UInt64, b : UInt64) -> (UInt64, UInt64) {
  let low = (a & 0xFFFFFFFFUL) * b
  let high = (a >> 32) * b
  let middle = (low >> 32) + (high & 0xFFFFFFFFUL)
  (
    (high >> 32) + (middle >> 32),
    ((middle & 0xFFFFFFFFUL) << 32) | (low & 0xFFFFFFFFUL),
  )
}

///|
/// `a + b` as the carry out of bit 63 and the low 64 bits of the sum.
fn add_with_carry(a : UInt64, b : UInt64) -> (UInt64, UInt64) {
  let low = (a & 0xFFFFFFFFUL) + (b & 0xFFFFFFFFUL)
  let middle = (a >> 32) + (b >> 32) + (low >> 32)
  (middle >> 32, ((middle & 0xFFFFFFFFUL) << 32) | (low & 0xFFFFFFFFUL))
}

///|
/// Multiplies the binary fraction in `fraction` by `multiplier`, which must be
/// below 2^32, and cuts the product off at the binary point. The octets of
/// `fraction` are the bits after the binary point, the first octet the most
/// significant ones.
fn scale_fraction(fraction : BytesView, multiplier : UInt64) -> UInt64 {
  let count = fraction.length()
  if count == 0 {
    return 0UL
  }
  let top = if count < 8 { count } else { 8 }
  let mut value = 0UL
  for i in 0..<top {
    value = (value << 8) | fraction[i].to_uint64()
  }
  let (high, low) = mul_wide(value, multiplier)
  if count < 8 {
    let bits = 8 * count
    (high << (64 - bits)) | (low >> bits)
  } else if count == 8 {
    high
  } else {
    // Octets beyond the eighth can only carry 1 into the result.
    let bits = 8 * (count - 8)
    let mut tail = 0UL
    for i in top..<count {
      tail = (tail << 8) | fraction[i].to_uint64()
    }
    let lower_high = low >> (64 - bits)
    let lower_low = (low & ((1UL << (64 - bits)) - 1UL)) << bits
    let (carry, _) = add_with_carry(lower_low, tail * multiplier)
    high + ((lower_high + carry) >> bits)
  }
}

///|
/// True when the binary fraction `fraction` is not a whole number of
/// thousandths.
fn has_sub_millisecond(fraction : BytesView) -> Bool {
  // The fraction is a whole number of thousandths exactly when its last
  // 8n - 3 bits are zero: 1000 = 2^3 × 125 and 125 is odd.
  let count = fraction.length()
  let mut last = -1
  for i in 0..<count {
    if fraction[i].to_int() != 0 {
      last = i
    }
  }
  if last < 0 {
    return false
  }
  // Trailing zero bits of the fraction: whole zero octets, then the low bits
  // of the last octet that is not zero.
  let octet = fraction[last].to_int()
  let mut low_bits = 0
  while ((octet >> low_bits) & 1) == 0 {
    low_bits = low_bits + 1
  }
  (count - 1 - last) * 8 + low_bits < 8 * count - 3
}

///|
/// The octet at `offset`. `needed` is the number of octets the time code
/// needs from `offset` on, as far as it is known.
fn octet(
  data : BytesView,
  offset : Int32,
  needed~ : Int32,
) -> Int32 raise TimecodeError {
  guard offset >= 0 && offset < data.length() else {
    raise TooShort(needed~, available=available(data.length(), offset))
  }
  data[offset].to_int()
}

///|
/// The epoch a P-field names. `agency` says whether it is agency-defined, in
/// which case the time code does not say where it lies and `offset` has to.
fn resolve_epoch(
  agency : Bool,
  offset : Int64?,
) -> TimeEpoch raise TimecodeError {
  if agency {
    match offset {
      Some(unix_millis) => Agency(unix_millis~)
      None => raise AgencyEpochRequired
    }
  } else {
    Ccsds
  }
}

///|
/// Checks that `value` is in `min..=max`, or raises `FieldOutOfRange`.
fn check_field(
  field : String,
  value : Int32,
  min : Int32,
  max : Int32,
) -> Unit raise TimecodeError {
  if value < min || value > max {
    raise FieldOutOfRange(field~, value~, min~, max~)
  }
}

///|
/// Octets from `offset` to the end of a buffer of `length` octets. A
/// non-positive `offset` reports the whole buffer, an offset past the end
/// reports nothing.
fn available(length : Int32, offset : Int32) -> Int32 {
  if offset <= 0 {
    length
  } else if offset >= length {
    0
  } else {
    length - offset
  }
}

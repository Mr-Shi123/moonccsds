// Copyright 2026 Mr-Shi123
// SPDX-License-Identifier: Apache-2.0

///|
/// `a / b` rounded towards minus infinity. `b` is positive.
fn floor_div(a : Int64, b : Int64) -> Int64 {
  let quotient = a / b
  if a % b < 0 {
    quotient - 1
  } else {
    quotient
  }
}

///|
/// `value` in decimal digits, with leading zeros up to `width`.
fn digits(value : Int64, width : Int32) -> String {
  value.to_string().pad_start(width, '0')
}

///|
/// The octets in lower-case hexadecimal, two digits each: `0x0500`. No octets
/// print as `0x0`.
fn hex(bytes : BytesView) -> String {
  let buf = StringBuilder::StringBuilder()
  buf.write_string("0x")
  if bytes.is_empty() {
    buf.write_char('0')
  }
  for byte in bytes {
    buf.write_string(byte.to_int().to_string(radix=16).pad_start(2, '0'))
  }
  buf.to_string()
}

///|
/// `2^bits` in hexadecimal, for a multiple of four bits: `0x10000`.
fn hex_power_of_two(bits : Int32) -> String {
  "0x1" + "0".repeat(bits / 4)
}

///|
/// Writes `date` and the time `ms_of_day` into the day as 1958-01-01T03:25:45.500.
/// A leap second, which is past the last millisecond of the day, prints as
/// 23:59:60.
fn write_date_time(
  buf : StringBuilder,
  date : CivilDate,
  ms_of_day : Int64,
) -> Unit {
  let (hour, minute, second, millisecond) = if ms_of_day < MILLISECONDS_PER_DAY {
    (
      ms_of_day / 3600000L,
      ms_of_day / 60000L % 60L,
      ms_of_day / 1000L % 60L,
      ms_of_day % 1000L,
    )
  } else {
    (23L, 59L, 60L, ms_of_day - MILLISECONDS_PER_DAY)
  }
  buf.write_string(date.to_string())
  buf.write_char('T')
  buf.write_string(digits(hour, 2))
  buf.write_char(':')
  buf.write_string(digits(minute, 2))
  buf.write_char(':')
  buf.write_string(digits(second, 2))
  buf.write_char('.')
  buf.write_string(digits(millisecond, 3))
}

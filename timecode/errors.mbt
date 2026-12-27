// Copyright 2026 Mr-Shi123
// SPDX-License-Identifier: Apache-2.0

///|
/// Reasons a time code cannot be decoded, built or converted.
#derive(Debug, Eq)
pub suberror TimecodeError {
  /// The buffer ends before the time code does.
  TooShort(needed~ : Int32, available~ : Int32)
  /// The time code identification in the P-field is not one the function decodes.
  UnknownTimeCode(id~ : Int32)
  /// The P-field goes on into an octet that the time code does not define.
  PreambleTooLong
  /// The P-field gives the submillisecond segment of a CDS time code its
  /// reserved length, `11`.
  ReservedSubmilliseconds
  /// The P-field gives the resolution of a CCS time code its reserved value,
  /// `111`.
  ReservedResolution
  /// An octet of a CCS time field is not two decimal digits.
  NotDecimal(field~ : String, octet~ : Int32)
  /// The time code counts from an agency-defined epoch, which it does not
  /// locate.
  AgencyEpochRequired
  /// A parameter is outside its allowed range.
  FieldOutOfRange(field~ : String, value~ : Int32, min~ : Int32, max~ : Int32)
  /// A value does not fit the segment that has to carry it.
  ValueTooLarge(field~ : String, value~ : UInt64, max~ : UInt64)
  /// The fractional time passed does not have the length the layout gives.
  FractionalLengthMismatch(expected~ : Int32, got~ : Int32)
  /// The milliseconds of day are above the largest value accepted (301.0-B-4
  /// annex A).
  MillisecondsOfDayOutOfRange(value~ : UInt32, max~ : Int32)
  /// A conversion does not fit in a signed 64-bit integer.
  Overflow
  /// The calendar date lies outside the years 1 to 9999.
  DateOutOfRange(days~ : Int64)
}

///|
/// Describes a time code field, layout or conversion error.
pub impl Show for TimecodeError with fn output(self, logger) {
  logger.write_string(message(self))
}

///|
fn message(err : TimecodeError) -> String {
  match err {
    TooShort(needed~, available~) =>
      "time code: \{available} octets available, \{needed} needed"
    UnknownTimeCode(id~) => "time code: unknown time code identification \{id}"
    PreambleTooLong =>
      "time code: the P-field goes on into an octet the time code does not define"
    ReservedSubmilliseconds =>
      "time code: the submillisecond segment length 11 is reserved"
    ReservedResolution => "time code: the resolution 111 is reserved"
    NotDecimal(field~, octet~) => {
      let digits = octet.to_string(radix=16).pad_start(2, '0')
      "time code: the \{field} octet 0x\{digits} is not two decimal digits"
    }
    AgencyEpochRequired =>
      "time code: the epoch is agency-defined, so its offset from the Unix epoch must be given"
    FieldOutOfRange(field~, value~, min~, max~) =>
      "time code: \{field} is \{value}, allowed range is \{min} to \{max}"
    ValueTooLarge(field~, value~, max~) =>
      "time code: \{field} is \{value}, which does not fit; the largest value is \{max}"
    FractionalLengthMismatch(expected~, got~) =>
      "time code: the layout has \{expected} octets of fractional time, but \{got} were passed"
    MillisecondsOfDayOutOfRange(value~, max~) =>
      "time code: \{value} milliseconds of day, \{max} at most"
    Overflow => "time code: the value does not fit in 64 bits"
    DateOutOfRange(days~) =>
      "time code: \{days} days from 1970-01-01 is outside the years 1 to 9999"
  }
}

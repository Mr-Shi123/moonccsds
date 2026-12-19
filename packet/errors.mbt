// Copyright 2026 Mr-Shi123
// SPDX-License-Identifier: Apache-2.0

///|
/// Reasons a space packet cannot be parsed or built.
#derive(Debug, Eq)
pub suberror PacketError {
  /// The buffer ends before the packet does.
  TooShort(needed~ : Int32, available~ : Int32)
  /// A header field does not fit its bit width.
  FieldOutOfRange(field~ : String, value~ : Int32, min~ : Int32, max~ : Int32)
}

///|
pub impl Show for PacketError with fn output(self, logger) {
  logger.write_string(message(self))
}

///|
fn message(err : PacketError) -> String {
  match err {
    TooShort(needed~, available~) =>
      "packet: \{available} octets available, \{needed} needed"
    FieldOutOfRange(field~, value~, min~, max~) =>
      "packet: \{field} is \{value}, allowed range is \{min} to \{max}"
  }
}

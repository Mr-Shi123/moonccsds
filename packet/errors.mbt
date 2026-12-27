// Copyright 2026 Mr-Shi123
// SPDX-License-Identifier: Apache-2.0

///|
/// Reasons a space packet cannot be parsed or built.
#derive(Debug, Eq)
pub suberror PacketError {
  /// The buffer ends before the packet does.
  TooShort(needed~ : Int32, available~ : Int32)
  /// The packet version number is not one of the accepted versions.
  UnsupportedVersion(version~ : Int32)
  /// The packet is longer than the configured maximum.
  ExceedsMaxPacketLength(length~ : Int32, max~ : Int32)
  /// A header field does not fit its bit width.
  FieldOutOfRange(field~ : String, value~ : Int32, min~ : Int32, max~ : Int32)
  /// The secondary header flag and the supplied data disagree.
  SecondaryHeaderMismatch(flag~ : Bool, supplied~ : Bool)
  /// An idle packet has its secondary header flag set or carries a secondary header.
  InvalidIdlePacket
  /// The packet data field would hold no octet.
  EmptyDataField
  /// The secondary header length registered for the APID is longer than the
  /// data field of the packet.
  SecondaryHeaderTooLong(secondary_header_len~ : Int32, data_length~ : Int32)
}

///|
/// Describes the failing packet operation and its field or length limits.
pub impl Show for PacketError with fn output(self, logger) {
  logger.write_string(message(self))
}

///|
fn message(err : PacketError) -> String {
  match err {
    TooShort(needed~, available~) =>
      "packet: \{available} octets available, \{needed} needed"
    UnsupportedVersion(version~) => "packet: unsupported version \{version}"
    ExceedsMaxPacketLength(length~, max~) =>
      "packet: length \{length} exceeds the maximum of \{max}"
    FieldOutOfRange(field~, value~, min~, max~) =>
      "packet: \{field} is \{value}, allowed range is \{min} to \{max}"
    SecondaryHeaderMismatch(flag~, supplied~) => {
      let what = if supplied { "supplied" } else { "absent" }
      "packet: secondary header flag is \{flag} but a secondary header is \{what}"
    }
    InvalidIdlePacket => "packet: an idle packet carries no secondary header"
    EmptyDataField => "packet: the data field must hold at least one octet"
    SecondaryHeaderTooLong(secondary_header_len~, data_length~) =>
      "packet: the secondary header of \{secondary_header_len} octets does not fit in the data field of \{data_length} octets"
  }
}

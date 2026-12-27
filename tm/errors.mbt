// Copyright 2026 Mr-Shi123
// SPDX-License-Identifier: Apache-2.0

///|
/// A flag of a frame that does not have the value the standard or the managed
/// parameters ask for.
#derive(Eq, Debug)
pub(all) enum FlagFault {
  /// The OCF flag does not agree with the managed parameters of the virtual
  /// channel, which say whether every frame carries an operational control
  /// field, or with the field passed to the builder.
  OcfPresence(flag~ : Bool, configured~ : Bool)
  /// The packet order flag is set in a frame that carries packets or idle
  /// data, where the standard reserves it as `0` (132.0-B-3 section 4.1.2.7.4).
  PacketOrderFlag
  /// The segment length identifier is not binary `11` in a frame that carries
  /// packets or idle data, where the standard fixes it to that value
  /// (section 4.1.2.7.5).
  SegmentLengthId(value~ : Int32)
}

///|
/// Identifies a flag that disagrees with the layout or packet mode.
pub impl Show for FlagFault with fn output(self, logger) {
  logger.write_string(
    match self {
      OcfPresence(flag~, configured~) => {
        let what = if configured {
          "an operational control field is"
        } else {
          "none is"
        }
        "the OCF flag is \{set_or_clear(flag)}, but \{what} expected"
      }
      PacketOrderFlag =>
        "the packet order flag is set, although only 0 is defined for packets and idle data"
      SegmentLengthId(value~) =>
        "the segment length identifier is \{value}, although only 3 is defined for packets and idle data"
    },
  )
}

///|
/// What is wrong with the secondary header of a frame.
#derive(Eq, Debug)
pub(all) enum SecondaryHeaderFault {
  /// The version number is not binary `00`, the only version the standard
  /// defines (section 4.1.3.2.2).
  Version(value~ : Int32)
  /// The length field is 0, although the data field of a secondary header
  /// holds at least one octet (section 4.1.3.3.3).
  NoData
  /// The secondary header flag does not agree with the managed parameters of
  /// the virtual channel, or with the secondary header at hand.
  Presence(flag~ : Bool, expected~ : Bool)
  /// The total length the frame gives is not the length the managed
  /// parameters give.
  Length(value~ : Int32, configured~ : Int32)
}

///|
/// Describes the invalid or unexpected part of a frame secondary header.
pub impl Show for SecondaryHeaderFault with fn output(self, logger) {
  logger.write_string(
    match self {
      Version(value~) =>
        "the version number is \{value}, although only 0 is defined"
      NoData =>
        "the length field is 0, although the data field holds at least one octet"
      Presence(flag~, expected~) => {
        let what = if expected { "a secondary header is" } else { "none is" }
        "the secondary header flag is \{set_or_clear(flag)}, but \{what} expected"
      }
      Length(value~, configured~) =>
        "the length is \{value} octets, but \{configured} are configured"
    },
  )
}

///|
/// Reasons a TM transfer frame cannot be parsed or built.
#derive(Debug, Eq)
pub suberror TmFrameError {
  /// The buffer ends before the frame does.
  TooShort(needed~ : Int32, available~ : Int32)
  /// The transfer frame version number is not binary `00`, the version this
  /// standard defines (132.0-B-3 section 4.1.2.2.2).
  BadVersion(version~ : Int32)
  /// The spacecraft identifier is not that of a master channel of the physical
  /// channel, so the frame is discarded (section 4.3.6.3).
  UnknownScid(scid~ : Int32)
  /// The virtual channel identifier is not one the frame's master channel
  /// uses, so the frame is discarded (section 4.3.4.3).
  UnknownVcid(scid~ : Int32, vcid~ : Int32)
  /// The secondary header is not one the standard defines: another version,
  /// or no data.
  InvalidSecondaryHeader(fault~ : SecondaryHeaderFault)
  /// The secondary header does not agree with the managed parameters of the
  /// virtual channel, or with the secondary header passed to the builder.
  InconsistentSecondaryHeader(fault~ : SecondaryHeaderFault)
  /// A flag does not have the value the managed parameters ask for, or the
  /// one strict mode insists on.
  InconsistentFlags(fault~ : FlagFault)
  /// The secondary header and the trailer leave no room for the data field,
  /// which holds at least one octet (section 4.1.4.2).
  DataFieldTooSmall(secondary_header_length~ : Int32, frame_length~ : Int32)
  /// The frame error control field is not the CRC of the frame. `expected` is
  /// what the field holds, `computed` the CRC of the frame without it.
  CrcMismatch(expected~ : UInt16, computed~ : UInt16)
  /// A field does not fit its bit width, or a length is outside its range.
  FieldOutOfRange(field~ : String, value~ : Int32, min~ : Int32, max~ : Int32)
  /// The frame length of a physical channel cannot hold a frame.
  InvalidFrameLength(length~ : Int32, min~ : Int32, max~ : Int32)
  /// The data field passed to the builder is not as long as the frame leaves
  /// room for.
  DataFieldLengthMismatch(expected~ : Int32, got~ : Int32)
}

///|
/// Reports the failed frame check, including both CRCs on a mismatch.
pub impl Show for TmFrameError with fn output(self, logger) {
  logger.write_string(message(self))
}

///|
fn message(err : TmFrameError) -> String {
  match err {
    TooShort(needed~, available~) =>
      "tm frame: \{available} octets available, \{needed} needed"
    BadVersion(version~) =>
      "tm frame: transfer frame version \{version}, although only 0 is defined"
    UnknownScid(scid~) =>
      "tm frame: spacecraft \{scid} is not one of the master channels of this physical channel"
    UnknownVcid(scid~, vcid~) =>
      "tm frame: virtual channel \{vcid} is not one spacecraft \{scid} uses"
    InvalidSecondaryHeader(fault~) =>
      "tm frame: invalid secondary header: \{fault}"
    InconsistentSecondaryHeader(fault~) =>
      "tm frame: secondary header does not match the configuration: \{fault}"
    InconsistentFlags(fault~) => "tm frame: \{fault}"
    DataFieldTooSmall(secondary_header_length~, frame_length~) =>
      "tm frame: the secondary header of \{secondary_header_length} octets leaves no room for a data field in a frame of \{frame_length} octets"
    CrcMismatch(expected~, computed~) => {
      let expected_hex = hex_word(expected)
      let computed_hex = hex_word(computed)
      "tm frame: the frame error control field holds 0x\{expected_hex}, the CRC of the frame is 0x\{computed_hex}"
    }
    FieldOutOfRange(field~, value~, min~, max~) =>
      if min == max {
        "tm frame: \{field} is \{value}, but must be \{min}"
      } else {
        "tm frame: \{field} is \{value}, allowed range is \{min} to \{max}"
      }
    InvalidFrameLength(length~, min~, max~) =>
      "tm frame: the frame length \{length} is outside the range this physical channel allows, \{min} to \{max}"
    DataFieldLengthMismatch(expected~, got~) =>
      "tm frame: the data field is \{got} octets long, but the frame leaves room for \{expected}"
  }
}

///|
fn set_or_clear(flag : Bool) -> String {
  if flag {
    "set"
  } else {
    "clear"
  }
}

///|
/// A 16-bit word in hexadecimal, four digits.
fn hex_word(word : UInt16) -> String {
  word.to_int().to_string(radix=16).pad_start(4, '0')
}

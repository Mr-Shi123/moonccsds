// Copyright 2026 Mr-Shi123
// SPDX-License-Identifier: Apache-2.0

///|
/// What failed at the expected boundary of a synchronized stream.
#derive(Eq, Debug)
pub(all) enum SyncLossReason {
  MissingAsm
  CrcMismatch
}

///|
/// Offsets count input octets from zero. For bit search the offset refers to
/// the octet containing the first bit. A frame owns its bytes.
#derive(Eq, Debug)
pub(all) enum DeframerEvent {
  /// First confirmed run, before the frames that confirmed it.
  SyncAcquired
  /// Alignment of a run in BitAsm mode, from bit 0 (MSB) through 7.
  BitAlignment(shift~ : Int32)
  /// Emitted only on leaving lock.
  SyncLost(reason~ : SyncLossReason)
  /// First confirmed run after losing lock. The estimate is unavailable for
  /// unrelated master channels, repeated counts and jumps over half the range.
  Resumed(skipped_bytes~ : Int64, estimated_lost_frames~ : Int32?)
  /// A full candidate failed FECF validation. The offset excludes its marker.
  BadCrc(offset~ : Int64)
  /// The transfer frame alone, at its offset immediately after any ASM.
  Frame(offset~ : Int64, bytes~ : Bytes)
  /// EOF inside a unit or confirmation run, starting at its first marker
  /// (first frame for Raw). Sizes include markers.
  Truncated(offset~ : Int64, received~ : Int32, needed~ : Int32)
}

///|
pub impl Show for DeframerEvent with fn output(self, logger) {
  match self {
    SyncAcquired => logger <+ "sync acquired"
    BitAlignment(shift~) => logger <+ "frame starts at bit \{shift}"
    SyncLost(reason=MissingAsm) => logger <+ "sync lost: missing ASM"
    SyncLost(reason=CrcMismatch) => logger <+ "sync lost: bad CRC"
    Resumed(skipped_bytes~, estimated_lost_frames~) => {
      logger <+ "sync resumed after \{skipped_bytes} octets"
      if estimated_lost_frames is Some(count) {
        logger <+ ", estimated frames lost: \{count}"
      }
    }
    BadCrc(offset~) => logger <+ "bad CRC at offset \{offset}"
    Frame(offset~, bytes~) =>
      logger <+ "frame of \{bytes.length()} octets at offset \{offset}"
    Truncated(offset~, received~, needed~) =>
      logger <+
        "truncated input at offset \{offset}: \{received} of \{needed} octets"
  }
}

///|
pub extend DeframerEvent with Show::{to_string}

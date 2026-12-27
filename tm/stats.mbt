// Copyright 2026 Mr-Shi123
// SPDX-License-Identifier: Apache-2.0

///|
/// What a `TmReceiver` has made of the frames it was given so far.
#derive(Eq, Debug)
pub(all) struct TmStats {
  /// Frames the receiver was given, handed on or not.
  frames : Int64
  /// Their octets: a whole frame for each, or what there was of a frame that
  /// was cut short.
  octets : Int64
  /// Frames the acceptor handed on.
  accepted : Int64
  /// Frames the acceptor refused.
  rejected : Int64
  /// Frames refused because their frame error control field did not hold the
  /// CRC of the frame.
  crc_failures : Int64
  /// The master channels that carried a handed-on frame, in the order in which
  /// the acceptor knows them.
  master_channels : Array[MasterChannelStats]
}

///|
/// What the receiver has made of the frames of one master channel.
#derive(Eq, Debug)
pub(all) struct MasterChannelStats {
  /// Spacecraft identifier of this master channel.
  scid : Int32
  /// Frames handed on from this master channel.
  frames : Int64
  /// Master channel frame count of the first accepted frame.
  first_count : Int32
  /// Master channel frame count of the most recent accepted frame.
  last_count : Int32
  /// The virtual channels that carried a handed-on frame, by identifier.
  virtual_channels : Array[VirtualChannelStats]
}

///|
/// What the receiver has made of the frames of one virtual channel.
#derive(Eq, Debug)
pub(all) struct VirtualChannelStats {
  /// Virtual channel identifier within the spacecraft.
  vcid : Int32
  /// Frames handed on from this virtual channel.
  frames : Int64
  /// Virtual channel frame count of the first accepted frame.
  first_count : Int32
  /// Virtual channel frame count of the most recent accepted frame.
  last_count : Int32
  /// The packets extracted from the data fields of these frames, when packets
  /// are extracted from this virtual channel; `None` otherwise.
  extraction : ExtractStats?
}

///|
/// Reports totals for input octets, frame decisions and CRC failures.
pub impl Show for TmStats with fn output(self, logger) {
  logger <+
    "\{self.frames} frames of \{self.octets} octets: \{self.accepted} handed on, \{self.rejected} refused, \{self.crc_failures} of those with a wrong frame error control field"
}

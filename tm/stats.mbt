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
  scid : Int32
  /// Frames handed on from this master channel.
  frames : Int64
  /// The master channel frame count of the first and of the last of them; -1
  /// before the first frame.
  first_count : Int32
  last_count : Int32
  /// The virtual channels that carried a handed-on frame, by identifier.
  virtual_channels : Array[VirtualChannelStats]
}

///|
/// What the receiver has made of the frames of one virtual channel.
#derive(Eq, Debug)
pub(all) struct VirtualChannelStats {
  vcid : Int32
  /// Frames handed on from this virtual channel.
  frames : Int64
  /// The virtual channel frame count of the first and of the last of them; -1
  /// before the first frame.
  first_count : Int32
  last_count : Int32
  /// The packets extracted from the data fields of these frames, when packets
  /// are extracted from this virtual channel; `None` otherwise.
  extraction : ExtractStats?
}

///|
pub impl Show for TmStats with fn output(self, logger) {
  logger <+
    "\{self.frames} frames of \{self.octets} octets: \{self.accepted} handed on, \{self.rejected} refused, \{self.crc_failures} of those with a wrong frame error control field"
}

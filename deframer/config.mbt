// Copyright 2026 Mr-Shi123
// SPDX-License-Identifier: Apache-2.0

///|
/// How to locate a transfer frame in the input stream.
#derive(Eq, Debug)
pub(all) enum DeframerMode {
  /// Search for the 32-bit attached sync marker at octet boundaries.
  Asm
  /// The stream starts with a frame and contains no markers.
  Raw
  /// Search at every bit position, most significant bit first.
  BitAsm
}

///|
/// Fixed parameters of a stream. Checked when creating the deframer.
#derive(Eq, Debug)
pub(all) struct DeframerConfig {
  /// Transfer frame length in octets, including the FECF and excluding the ASM.
  frame_length : Int32
  /// Check the final two octets of every frame against the CRC when set.
  has_fecf : Bool
  /// Search for markers on octet or bit boundaries, or use fixed raw frames.
  mode : DeframerMode
  /// Consecutive complete units required to acquire or regain lock.
  confirm_frames : Int32
  /// Maximum input octets retained, including unconfirmed frames and markers.
  max_buffer : Int32
}

///|
/// By default, check the FECF and accept a single frame following an ASM.
/// The default buffer limit is 1 MiB. Space is used as input arrives.
pub fn DeframerConfig::new(
  frame_length~ : Int32,
  has_fecf~ : Bool = true,
  mode~ : DeframerMode = Asm,
  confirm_frames~ : Int32 = 1,
  max_buffer~ : Int32 = 1048576,
) -> DeframerConfig {
  { frame_length, has_fecf, mode, confirm_frames, max_buffer, }
}

///|
/// Configuration errors. Errors in the input stream are events instead.
#derive(Eq, Debug)
pub suberror DeframerError {
  /// The physical channel cannot carry frames of the requested length.
  InvalidChannel(reason~ : @tm.TmFrameError)
  /// At least one complete frame is required to confirm synchronization.
  InvalidConfirmation(count~ : Int32)
  /// The run needs more input octets than the configured limit.
  BufferTooSmall(needed~ : Int64, limit~ : Int32)
  /// The receiver expects the following parameters.
  ChannelMismatch(frame_length~ : Int32, has_fecf~ : Bool)
}

///|
/// Explains why the channel, confirmation count or buffer is invalid.
pub impl Show for DeframerError with fn output(self, logger) {
  match self {
    InvalidChannel(reason~) => logger <+ "\{reason}"
    InvalidConfirmation(count~) =>
      logger <+ "confirm_frames must be positive, got \{count}"
    BufferTooSmall(needed~, limit~) =>
      logger <+ "synchronization needs \{needed} octets, max_buffer is \{limit}"
    ChannelMismatch(frame_length~, has_fecf~) =>
      logger <+
        "receiver expects frame_length=\{frame_length} and has_fecf=\{has_fecf}"
  }
}

///|
/// Returns a diagnostic for the rejected deframer settings.
pub extend DeframerError with Show::{to_string}

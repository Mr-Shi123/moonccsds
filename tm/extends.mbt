// Copyright 2026 Mr-Shi123
// SPDX-License-Identifier: Apache-2.0

///|
/// Returns a diagnostic for a frame or its channel configuration.
pub extend TmFrameError with Show::{to_string}

///|
/// Explains the unexpected OCF, packet order or segment length setting.
pub extend FlagFault with Show::{to_string}

///|
/// Returns a diagnostic for the secondary header field or presence rule.
pub extend SecondaryHeaderFault with Show::{to_string}

///|
/// Returns `present`, `absent` or `as signalled`.
pub extend FieldPresence with Show::{to_string}

///|
/// Returns a summary of physical channel framing.
pub extend TmPhysicalChannel with Show::{to_string}

///|
/// Describes the optional fields expected on this virtual channel.
pub extend TmVcSettings with Show::{to_string}

///|
/// Returns the field layout resolved for one TM frame.
pub extend FrameLayout with Show::{to_string}

///|
/// Returns the TM primary header fields on one line.
pub extend TmFrameHeader with Show::{to_string}

///|
/// Returns a frame secondary header summary including its data octets.
pub extend TmSecondaryHeader with Show::{to_string}

///|
/// Returns the interpretation and four octets of the control field.
pub extend OcfReport with Show::{to_string}

///|
/// Returns a single-line summary. Use `dump` for a field listing.
pub extend TmFrame with Show::{to_string}

///|
/// Returns a gap estimate or the name of the frame count event.
pub extend FrameCountEvent with Show::{to_string}

///|
/// Returns the expected frame count, shown as zero before the first frame.
pub extend FrameCountTracker with Show::{to_string}

///|
/// Describes the frame requirements and complete channel roster.
pub extend FrameAcceptor with Show::{to_string}

///|
/// Names the master or virtual channel to which a frame count applies.
pub extend CountChannel with Show::{to_string}

///|
/// Returns a summary of one receiver event for logging.
pub extend TmEvent with Show::{to_string}

///|
/// Returns the receiver configuration. Use `stats` for counts.
pub extend TmReceiver with Show::{to_string}

///|
/// Returns a receiver summary omitting the per-channel breakdown.
pub extend TmStats with Show::{to_string}

///|
/// Summarizes one extraction event without printing packet contents.
pub extend ExtractEvent with Show::{to_string}

///|
/// Returns counts of delivered, discarded and abandoned packets by category.
pub extend ExtractStats with Show::{to_string}

///|
/// Summarizes extractor settings and progress on a virtual channel.
pub extend PacketExtractor with Show::{to_string}

///|
/// Returns a snapshot of progress without flushing the current frame.
pub extend TmFramer with Show::{to_string}

// Copyright 2026 Mr-Shi123
// SPDX-License-Identifier: Apache-2.0

///|
/// Returns a diagnostic for a packet or its configuration.
pub extend PacketError with Show::{to_string}

///|
/// Returns `telemetry` or `telecommand`.
pub extend PacketType with Show::{to_string}

///|
/// Returns the lowercase name of the segment position.
pub extend SequenceFlags with Show::{to_string}

///|
/// Returns a single-line header summary. Use `dump` for a field listing.
pub extend PacketPrimaryHeader with Show::{to_string}

///|
/// Returns a packet summary without its data field.
pub extend PacketRef with Show::{to_string}

///|
/// Returns a gap estimate or the name of the count event.
pub extend SequenceEvent with Show::{to_string}

///|
/// Returns a summary of the current sender count.
pub extend SequenceCounter with Show::{to_string}

///|
/// Returns the reason the receiver could not assemble the segments.
pub extend AbortReason with Show::{to_string}

///|
/// Summarizes the outcome without including user data.
pub extend ReassemblyEvent with Show::{to_string}

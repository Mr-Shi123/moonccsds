// Copyright 2026 Mr-Shi123
// SPDX-License-Identifier: Apache-2.0

///|
/// Returns a diagnostic for the invalid time or conversion.
pub extend TimecodeError with Show::{to_string}

///|
/// Returns the date of the CCSDS epoch or a signed agency offset in ms.
pub extend TimeEpoch with Show::{to_string}

///|
/// Returns a date in `YYYY-MM-DD` form.
pub extend CivilDate with Show::{to_string}

///|
/// Returns the width of the CDS submillisecond field or `absent`.
pub extend SubmillisecondSegment with Show::{to_string}

///|
/// Returns a CUC layout summary with the field lengths in octets.
pub extend CucLayout with Show::{to_string}

///|
/// Describes the fields of the CDS time code.
pub extend CdsLayout with Show::{to_string}

///|
/// Returns a CUC timestamp identifying its time scale or agency epoch.
pub extend CucTime with Show::{to_string}

///|
/// Returns a CDS timestamp with any submillisecond fraction.
pub extend CdsTime with Show::{to_string}

///|
/// Returns the calendar form used by this CCS layout.
pub extend CcsCalendar with Show::{to_string}

///|
/// Summarizes the calendar and unit of the least significant digits.
pub extend CcsLayout with Show::{to_string}

///|
/// Returns a CCS timestamp in UTC, preserving the encoded precision.
pub extend CcsTime with Show::{to_string}

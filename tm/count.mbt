// Copyright 2026 Mr-Shi123
// SPDX-License-Identifier: Apache-2.0

///|
/// The modulus of the two frame counts of a transfer frame: they run from 0 to
/// 255 and start again (132.0-B-3 sections 4.1.2.5 and 4.1.2.6).
pub const FRAME_COUNT_MODULUS : Int32 = 256

///|
/// Default `max_gap` of a `FrameCountTracker`, in counts.
pub const DEFAULT_MAX_GAP : Int32 = FRAME_COUNT_MODULUS / 2

///|
/// Longest gap, in counts, that a `FrameCountTracker` reports as lost frames:
/// half the range of the count. A count further ahead than that is taken to be
/// behind.
pub const MAX_FRAME_GAP : Int32 = FRAME_COUNT_MODULUS / 2

///|
/// Already received counts that arrive one after the other, ascending, before
/// the tracker concludes that the sender started its counter again.
const REPEATS_BEFORE_RESYNC : Int32 = 2

///|
/// What a `FrameCountTracker` concluded about one frame.
#derive(Eq, Debug)
pub(all) enum FrameCountEvent {
  /// The frame carries the next expected count. The step from 255 to 0 is
  /// nothing special.
  InOrder
  /// The count of the frame jumps ahead: the `lost` frames counted from
  /// `expected` on are missing.
  Gap(expected~ : Int32, got~ : Int32, lost~ : Int32)
  /// The frame repeats a count that was received before.
  Duplicate
  /// The frame arrives late: its count was skipped and reported lost before.
  OutOfOrder
  /// The count changed in a way that is neither a gap nor a late or a repeated
  /// frame, or received counts keep coming again, each higher than the last:
  /// the sender started its counter again. The tracker takes the new count as
  /// its reference.
  Resync
}

///|
/// Tracks one of the frame counts of a transfer frame (132.0-B-3 sections
/// 4.1.2.5 and 4.1.2.6), as a receiver derives a loss flag from it.
///
/// The count is 8 bits and wraps from 255 to 0, so distances are taken modulo
/// 256. Each frame is reported as one `FrameCountEvent`. The tracker remembers
/// which counts it has received, up to `max_gap` behind the newest one, which
/// is how it tells a late frame from a repeated one. A count that is further
/// ahead than `max_gap` is taken to be behind; with the default of 128 that
/// covers every distance, and a smaller `max_gap` leaves distances that are
/// neither, reported as `Resync`.
///
/// An 8-bit count cannot tell a counter that was set back from a long gap: a
/// jump from 202 to 0 is either 53 lost frames or a counter that started
/// again, and the tracker reports the gap. The standard says so itself: once
/// the count is re-set, the completeness of a sequence of frames cannot be
/// determined.
pub struct FrameCountTracker {
  /// Largest forward distance, in counts, that is reported as a gap.
  max_gap : Int32
  priv state : CountState
}

///|
priv struct CountState {
  /// Count of the last frame that moved the reference; -1 before the first.
  mut last : Int32
  /// Received counts, one bit each, indexed by the count itself. Only those up
  /// to `max_gap` behind `last` are kept.
  seen : FixedArray[UInt64]
  /// Received counts in a row that arrived ascending, and the last of them.
  mut repeat_run : Int32
  mut repeat_prev : Int32
}

///|
/// Creates a tracker. `max_gap` is the largest forward distance, in counts,
/// that is reported as a gap of `distance - 1` lost frames; a longer jump is
/// taken to be behind. It is also how far behind the newest count a late or
/// repeated frame is still recognised. The default is 128.
pub fn FrameCountTracker::new(
  max_gap~ : Int32 = DEFAULT_MAX_GAP,
) -> FrameCountTracker raise TmFrameError {
  check_field("max_gap", max_gap, 1, MAX_FRAME_GAP)
  FrameCountTracker::unchecked(max_gap~)
}

///|
/// A tracker for a `max_gap` that was checked.
fn FrameCountTracker::unchecked(max_gap~ : Int32) -> FrameCountTracker {
  {
    max_gap,
    state: {
      last: -1,
      seen: FixedArray::makei(FRAME_COUNT_MODULUS / 64, _ => 0UL),
      repeat_run: 0,
      repeat_prev: -1,
    },
  }
}

///|
/// Reports `count`, the frame count of the next frame. The first frame
/// reported is always `InOrder`, whatever its count.
pub fn FrameCountTracker::observe(
  self : FrameCountTracker,
  count : Int32,
) -> FrameCountEvent {
  let state = self.state
  let count = wrap(count)
  if state.last < 0 {
    state.last = count
    mark(state, count)
    return InOrder
  }
  let distance = wrap(count - state.last)
  if distance == 1 {
    state.repeat_run = 0
    self.advance(count)
    return InOrder
  }
  if distance == 0 {
    return Duplicate
  }
  if distance <= self.max_gap {
    let expected = wrap(state.last + 1)
    state.repeat_run = 0
    self.advance(count)
    return Gap(expected~, got=count, lost=distance - 1)
  }
  let behind = FRAME_COUNT_MODULUS - distance
  if behind <= self.max_gap {
    if is_seen(state, count) {
      // A count that was received before: one repeated frame, or the sender
      // is counting up again from an earlier point.
      state.repeat_run = if state.repeat_run > 0 &&
        wrap(state.repeat_prev + 1) == count {
        state.repeat_run + 1
      } else {
        1
      }
      state.repeat_prev = count
      if state.repeat_run >= REPEATS_BEFORE_RESYNC {
        state.repeat_run = 0
        self.advance(count)
        return Resync
      }
      return Duplicate
    }
    // Skipped and reported lost before: the frame just arrived late.
    state.repeat_run = 0
    mark(state, count)
    return OutOfOrder
  }
  state.repeat_run = 0
  self.advance(count)
  return Resync
}

///|
/// The count of the last frame that moved the reference, that is the count
/// before the next in-order frame. -1 before the first frame.
pub fn FrameCountTracker::last(self : FrameCountTracker) -> Int32 {
  self.state.last
}

///|
/// Forgets every count. The next frame is reported as `InOrder`, as if it
/// were the first.
pub fn FrameCountTracker::reset(self : FrameCountTracker) -> Unit {
  let state = self.state
  for i in 0..<state.seen.length() {
    state.seen[i] = 0UL
  }
  state.last = -1
  state.repeat_run = 0
  state.repeat_prev = -1
}

///|
/// Moves the reference to `count` and forgets the received counts that are
/// not within the window behind it.
fn FrameCountTracker::advance(self : FrameCountTracker, count : Int32) -> Unit {
  let state = self.state
  let distance = wrap(count - state.last)
  if distance <= self.max_gap {
    // The reference moved ahead: the counts that fell out of the window
    // behind it are forgotten.
    for i in 1..<=distance {
      clear(state, wrap(state.last - self.max_gap + i))
    }
  } else {
    // The reference went back, within reach or out of it: of the counts that
    // were received, those not within reach behind the new reference are
    // forgotten.
    for i in 0..<=self.max_gap {
      let received = wrap(state.last - i)
      if wrap(count - received) > self.max_gap {
        clear(state, received)
      }
    }
  }
  state.last = count
  mark(state, count)
}

///|
fn mark(state : CountState, count : Int32) -> Unit {
  state.seen[count / 64] = state.seen[count / 64] | bit_mask(count)
}

///|
fn clear(state : CountState, count : Int32) -> Unit {
  state.seen[count / 64] = state.seen[count / 64] & bit_mask(count).lnot()
}

///|
fn is_seen(state : CountState, count : Int32) -> Bool {
  ((state.seen[count / 64] >> (count % 64)) & 1UL) == 1UL
}

///|
fn bit_mask(count : Int32) -> UInt64 {
  1UL << (count % 64)
}

///|
/// `count` reduced to the 8 bits of a frame count.
fn wrap(count : Int32) -> Int32 {
  (count % FRAME_COUNT_MODULUS + FRAME_COUNT_MODULUS) % FRAME_COUNT_MODULUS
}

///|
/// Describes a frame count transition, including the size of any gap.
pub impl Show for FrameCountEvent with fn output(self, logger) {
  logger.write_string(
    match self {
      InOrder => "in order"
      Gap(expected~, got~, lost~) =>
        "gap: expected \{expected}, got \{got}, \{lost} lost"
      Duplicate => "duplicate"
      OutOfOrder => "out of order"
      Resync => "resynchronised"
    },
  )
}

///|
/// Shows the next expected count modulo 256 without updating the tracker.
pub impl Show for FrameCountTracker with fn output(self, logger) {
  logger <+ "frame count tracker expecting \{wrap(self.state.last + 1)}"
}

// Copyright 2026 Mr-Shi123
// SPDX-License-Identifier: Apache-2.0

///|
/// What a `SequenceTracker` concluded about one packet.
#derive(Eq, Debug)
pub(all) enum SequenceEvent {
  /// The packet carries the next expected count.
  InOrder
  /// The packet carries the next expected count across the wrap from 16383 to 0.
  Wrapped
  /// The packet jumps ahead: the `lost` counts from `expected` on were skipped.
  Gap(expected~ : Int32, got~ : Int32, lost~ : Int32)
  /// The packet repeats a count that was already received.
  Duplicate
  /// The packet arrives late: its count was skipped and reported lost before.
  OutOfOrder
  /// The counter of the sender changed in a way that is neither a small jump
  /// nor a late or repeated packet, for example because it was reset. The
  /// tracker takes the new count as its reference.
  Resync
}

///|
/// Default `max_gap` of a `SequenceTracker`, in counts.
pub const DEFAULT_MAX_GAP : Int32 = 2048

///|
/// Already received counts that arrive one after the other, ascending, before
/// the tracker concludes that the sender restarted its counter.
const REPEATS_BEFORE_RESYNC : Int32 = 2

///|
/// Tracks the packet sequence count of one APID (133.0-B-2 section 4.1.3.4.3).
///
/// The count is a 14-bit counter that wraps from 16383 to 0, so distances are
/// taken modulo 16384. Each packet is reported as one `SequenceEvent`. The
/// tracker remembers which counts it has received, up to `max_gap` behind the
/// newest one, which is how it tells a late packet from a repeated one. Two or
/// more already received counts in a row, each one higher than the last, are
/// taken as a restarted counter and reported as `Resync`; a run of repeated
/// packets re-sent in order looks the same and is reported that way too.
pub struct SequenceTracker {
  /// Largest forward distance, in counts, that is reported as a gap.
  max_gap : Int32
  priv state : SequenceState
}

///|
struct SequenceState {
  /// Count of the last packet that moved the reference; -1 before the first.
  mut last : Int32
  /// Received counts, from `last - max_gap` up to `last`, one bit each. The
  /// bits form a circle of `window` positions indexed by the count itself.
  seen : FixedArray[UInt64]
  window : Int32
  /// Received counts in a row that arrived ascending, and the last of them.
  mut repeat_run : Int32
  mut repeat_prev : Int32
}

///|
/// Creates a tracker. `max_gap` is the largest forward distance, in counts,
/// that is reported as a gap of `distance - 1` lost packets; a longer jump is
/// a `Resync`. It is also how far behind the newest count a late or repeated
/// packet is still recognised. The default is 2048.
pub fn SequenceTracker::new(
  max_gap~ : Int32 = DEFAULT_MAX_GAP,
) -> SequenceTracker raise PacketError {
  check_field("max_gap", max_gap, 1, SEQUENCE_COUNT_MODULUS - 1)
  let window = (max_gap + 64) / 64 * 64
  {
    max_gap,
    state: {
      last: -1,
      seen: FixedArray::makei(window / 64, _ => 0UL),
      window,
      repeat_run: 0,
      repeat_prev: -1,
    },
  }
}

///|
/// Reports `count`, the packet sequence count of the next packet of the APID.
/// The first packet reported is always `InOrder`, whatever its count.
pub fn SequenceTracker::observe(
  self : SequenceTracker,
  count : Int32,
) -> SequenceEvent {
  let state = self.state
  let count = wrap(count)
  if state.last < 0 {
    state.last = count
    mark(state, count)
    return InOrder
  }
  let distance = wrap(count - state.last)
  if distance == 1 {
    let event = if count == 0 { Wrapped } else { InOrder }
    state.repeat_run = 0
    self.advance(count)
    return event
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
  let behind = SEQUENCE_COUNT_MODULUS - distance
  if behind <= self.max_gap {
    if is_seen(state, count) {
      // A count that was received before: one repeated packet, or the sender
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
    // Skipped and reported lost before: it just arrived late.
    state.repeat_run = 0
    mark(state, count)
    return OutOfOrder
  }
  state.repeat_run = 0
  self.advance(count)
  return Resync
}

///|
/// The count of the last packet that moved the reference, that is the count
/// before the next in-order packet. -1 before the first packet.
pub fn SequenceTracker::last(self : SequenceTracker) -> Int32 {
  self.state.last
}

///|
/// Forgets every count. The next packet is reported as `InOrder`, as if it
/// were the first.
pub fn SequenceTracker::reset(self : SequenceTracker) -> Unit {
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
fn SequenceTracker::advance(self : SequenceTracker, count : Int32) -> Unit {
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
fn mark(state : SequenceState, count : Int32) -> Unit {
  let bit = count % state.window
  state.seen[bit / 64] = state.seen[bit / 64] | bit_mask(bit)
}

///|
fn clear(state : SequenceState, count : Int32) -> Unit {
  let bit = count % state.window
  state.seen[bit / 64] = state.seen[bit / 64] & bit_mask(bit).lnot()
}

///|
fn is_seen(state : SequenceState, count : Int32) -> Bool {
  let bit = count % state.window
  ((state.seen[bit / 64] >> (bit % 64)) & 1UL) == 1UL
}

///|
fn bit_mask(bit : Int32) -> UInt64 {
  1UL << (bit % 64)
}

///|
/// `count` reduced to the 14 bits of a packet sequence count.
fn wrap(count : Int32) -> Int32 {
  (count % SEQUENCE_COUNT_MODULUS + SEQUENCE_COUNT_MODULUS) %
  SEQUENCE_COUNT_MODULUS
}

///|
/// Describes the packet count transition and any inferred loss.
pub impl Show for SequenceEvent with fn output(self, logger) {
  logger.write_string(
    match self {
      InOrder => "in order"
      Wrapped => "wrapped"
      Gap(expected~, got~, lost~) =>
        "gap: expected \{expected}, got \{got}, \{lost} lost"
      Duplicate => "duplicate"
      OutOfOrder => "out of order"
      Resync => "resynchronised"
    },
  )
}

///|
/// The packet sequence count a sender gives to the consecutive packets of one
/// APID. It counts modulo 16384, so 16383 is followed by 0.
pub struct SequenceCounter {
  priv mut value : Int32
}

///|
/// Creates a counter whose first `next` returns `value`. The default is 0.
pub fn SequenceCounter::new(
  value~ : Int32 = 0,
) -> SequenceCounter raise PacketError {
  check_field("value", value, 0, SEQUENCE_COUNT_MODULUS - 1)
  { value, }
}

///|
/// Returns the count for the next packet, then advances.
pub fn SequenceCounter::next(self : SequenceCounter) -> Int32 {
  let current = self.value
  self.value = wrap(current + 1)
  current
}

///|
/// The count `next` returns now.
pub fn SequenceCounter::current(self : SequenceCounter) -> Int32 {
  self.value
}

///|
/// Sets the count `next` returns.
pub fn SequenceCounter::set(
  self : SequenceCounter,
  value~ : Int32,
) -> Unit raise PacketError {
  check_field("value", value, 0, SEQUENCE_COUNT_MODULUS - 1)
  self.value = value
}

///|
/// Shows the next packet count without incrementing it.
pub impl Show for SequenceCounter with fn output(self, logger) {
  logger.write_string("sequence counter at \{self.value}")
}

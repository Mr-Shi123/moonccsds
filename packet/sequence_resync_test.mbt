// Copyright 2026 Mr-Shi123
// SPDX-License-Identifier: Apache-2.0

///|
test "a resync does not forget the counts received before it" {
  // The sender counts up again from 100: 100 is a duplicate, 101 the resync.
  // 102 was received before and comes next, in order; 100 again is a
  // duplicate, not a late packet.
  let tracker = @packet.SequenceTracker::new()
  for count in [100, 101, 102] {
    assert_eq(tracker.observe(count), @packet.SequenceEvent::InOrder)
  }
  assert_eq(tracker.observe(100), @packet.SequenceEvent::Duplicate)
  assert_eq(tracker.observe(101), @packet.SequenceEvent::Resync)
  assert_eq(tracker.last(), 101)
  assert_eq(tracker.observe(102), @packet.SequenceEvent::InOrder)
  assert_eq(tracker.observe(100), @packet.SequenceEvent::Duplicate)
  assert_eq(tracker.observe(99), @packet.SequenceEvent::OutOfOrder)
}

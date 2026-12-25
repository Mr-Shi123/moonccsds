// Copyright 2026 Mr-Shi123
// SPDX-License-Identifier: Apache-2.0

///|
/// Creates a tracker, reports every count of `counts` to it, and gives the
/// events.
fn tracked(
  counts~ : Array[Int32],
  max_gap~ : Int32 = @tm.DEFAULT_MAX_GAP,
) -> Array[@tm.FrameCountEvent] raise {
  let tracker = @tm.FrameCountTracker::new(max_gap~)
  Array::makei(counts.length(), fn(i) { tracker.observe(counts[i]) })
}

///|
test "the count runs in order and wraps from 255 to 0" {
  let tracker = @tm.FrameCountTracker::new()
  assert_eq(tracker.last(), -1)
  assert_eq(tracker.to_string(), "frame count tracker expecting 0")
  // The first frame is in order, whatever its count.
  assert_eq(tracker.observe(252), @tm.FrameCountEvent::InOrder)
  assert_eq(tracker.last(), 252)
  assert_eq(tracker.to_string(), "frame count tracker expecting 253")
  for count in [253, 254, 255, 0, 1, 2] {
    assert_eq(tracker.observe(count), @tm.FrameCountEvent::InOrder)
    assert_eq(tracker.last(), count)
  }
  // A count is taken modulo 256, whatever it was given.
  assert_eq(tracker.observe(3 + 256), @tm.FrameCountEvent::InOrder)
  assert_eq(tracker.observe(-252), @tm.FrameCountEvent::InOrder)
  assert_eq(tracker.last(), 4)
  assert_eq(tracker.to_string(), "frame count tracker expecting 5")
  assert_eq(@tm.FRAME_COUNT_MODULUS, 256)
  assert_eq(@tm.DEFAULT_MAX_GAP, 128)
  assert_eq(@tm.MAX_FRAME_GAP, 128)
}

///|
test "a jump ahead is a gap of lost frames" {
  assert_eq(tracked(counts=[10, 13]), [
    @tm.FrameCountEvent::InOrder,
    @tm.FrameCountEvent::Gap(expected=11, got=13, lost=2),
  ])
  // The largest gap there is with the default max_gap: 128 counts ahead.
  assert_eq(tracked(counts=[10, 138]), [
    @tm.FrameCountEvent::InOrder,
    @tm.FrameCountEvent::Gap(expected=11, got=138, lost=127),
  ])
  // A gap across the wrap from 255 to 0.
  assert_eq(tracked(counts=[250, 2]), [
    @tm.FrameCountEvent::InOrder,
    @tm.FrameCountEvent::Gap(expected=251, got=2, lost=7),
  ])
  assert_eq(
    tracked(counts=[255, 0, 3])[2],
    @tm.FrameCountEvent::Gap(expected=1, got=3, lost=2),
  )
  assert_eq(@tm.FrameCountTracker::new().observe(5).to_string(), "in order")
  assert_eq(
    tracked(counts=[250, 2])[1].to_string(),
    "gap: expected 251, got 2, 7 lost",
  )
}

///|
test "a repeated count is a duplicate" {
  // The same frame twice.
  assert_eq(tracked(counts=[10, 10]), [
    @tm.FrameCountEvent::InOrder,
    @tm.FrameCountEvent::Duplicate,
  ])
  // A frame received before, not the last one; the reference does not move.
  assert_eq(tracked(counts=[10, 11, 10, 10]), [
    @tm.FrameCountEvent::InOrder,
    @tm.FrameCountEvent::InOrder,
    @tm.FrameCountEvent::Duplicate,
    @tm.FrameCountEvent::Duplicate,
  ])
  let tracker = @tm.FrameCountTracker::new()
  ignore(tracker.observe(10))
  ignore(tracker.observe(11))
  // The frame from one back comes again; the one from two back was never
  // received and arrives late. Neither moves the reference.
  assert_eq(tracker.observe(10), @tm.FrameCountEvent::Duplicate)
  assert_eq(tracker.observe(9), @tm.FrameCountEvent::OutOfOrder)
  assert_eq(tracker.last(), 11)
  // Both have been received now.
  assert_eq(tracker.observe(9), @tm.FrameCountEvent::Duplicate)
  assert_eq(tracker.observe(12), @tm.FrameCountEvent::InOrder)
  assert_eq(tracked(counts=[10, 10])[1].to_string(), "duplicate")
}

///|
test "a late frame is out of order" {
  assert_eq(tracked(counts=[10, 12, 11, 13]), [
    @tm.FrameCountEvent::InOrder,
    @tm.FrameCountEvent::Gap(expected=11, got=12, lost=1),
    @tm.FrameCountEvent::OutOfOrder,
    @tm.FrameCountEvent::InOrder,
  ])
  // The late frame has been received now: coming again, it is a duplicate.
  assert_eq(tracked(counts=[10, 12, 11, 11, 11]), [
    @tm.FrameCountEvent::InOrder,
    @tm.FrameCountEvent::Gap(expected=11, got=12, lost=1),
    @tm.FrameCountEvent::OutOfOrder,
    @tm.FrameCountEvent::Duplicate,
    @tm.FrameCountEvent::Duplicate,
  ])
  // Across the wrap.
  assert_eq(tracked(counts=[0, 2, 255])[2], @tm.FrameCountEvent::OutOfOrder)
  assert_eq(tracked(counts=[10, 12, 11])[2].to_string(), "out of order")
}

///|
test "a counter that started again is a resync" {
  // A distance that is neither a gap nor within reach behind: with a max_gap
  // of 32, a jump of 70 counts is neither.
  assert_eq(tracked(max_gap=32, counts=[10, 80, 81]), [
    @tm.FrameCountEvent::InOrder,
    @tm.FrameCountEvent::Resync,
    @tm.FrameCountEvent::InOrder,
  ])
  let tracker = @tm.FrameCountTracker::new(max_gap=32)
  ignore(tracker.observe(200))
  assert_eq(tracker.observe(30), @tm.FrameCountEvent::Resync)
  assert_eq(tracker.last(), 30)
  // Received counts that come again, each higher than the last: the sender
  // is counting up again from an earlier point.
  assert_eq(tracked(counts=[10, 11, 12, 10, 11, 12]), [
    @tm.FrameCountEvent::InOrder,
    @tm.FrameCountEvent::InOrder,
    @tm.FrameCountEvent::InOrder,
    @tm.FrameCountEvent::Duplicate,
    @tm.FrameCountEvent::Resync,
    @tm.FrameCountEvent::InOrder,
  ])
  assert_eq(
    tracked(max_gap=32, counts=[10, 12, 80])[2].to_string(),
    "resynchronised",
  )
}

///|
test "what fell out of the window is out of reach" {
  // With a max_gap of 4, counts up to 4 behind the newest are remembered.
  assert_eq(tracked(max_gap=4, counts=[10, 14, 13, 12, 11, 10, 9, 10]), [
    @tm.FrameCountEvent::InOrder,
    @tm.FrameCountEvent::Gap(expected=11, got=14, lost=3),
    @tm.FrameCountEvent::OutOfOrder,
    @tm.FrameCountEvent::OutOfOrder,
    @tm.FrameCountEvent::OutOfOrder,
    @tm.FrameCountEvent::OutOfOrder,
    @tm.FrameCountEvent::Resync,
    @tm.FrameCountEvent::InOrder,
  ])
  // The same gap with the default max_gap, which reaches all the way: the
  // frames from before the gap are still remembered.
  assert_eq(tracked(counts=[10, 11, 14, 10, 11, 12, 9]), [
    @tm.FrameCountEvent::InOrder,
    @tm.FrameCountEvent::InOrder,
    @tm.FrameCountEvent::Gap(expected=12, got=14, lost=2),
    @tm.FrameCountEvent::Duplicate,
    @tm.FrameCountEvent::Resync,
    @tm.FrameCountEvent::InOrder,
    @tm.FrameCountEvent::OutOfOrder,
  ])
}

///|
test "the first count is in order, before and after a reset" {
  let tracker = @tm.FrameCountTracker::new()
  assert_eq(tracker.observe(77), @tm.FrameCountEvent::InOrder)
  assert_eq(
    tracker.observe(200),
    @tm.FrameCountEvent::Gap(expected=78, got=200, lost=122),
  )
  tracker.reset()
  assert_eq(tracker.last(), -1)
  assert_eq(tracker.observe(3), @tm.FrameCountEvent::InOrder)
  // What was received before the reset is forgotten: the count from one back
  // was never received, so it arrives late; again, it is a duplicate.
  assert_eq(tracker.observe(2), @tm.FrameCountEvent::OutOfOrder)
  assert_eq(tracker.observe(2), @tm.FrameCountEvent::Duplicate)
}

///|
test "what was received before a resync is still remembered after it" {
  // The sender counts up again from 100: the first of the repeated frames is
  // a duplicate and the second the resync. 102 was received before and comes
  // next, in order; 100 again is a duplicate, not a late frame.
  assert_eq(tracked(counts=[100, 101, 102, 100, 101, 102, 100, 99]), [
    @tm.FrameCountEvent::InOrder,
    @tm.FrameCountEvent::InOrder,
    @tm.FrameCountEvent::InOrder,
    @tm.FrameCountEvent::Duplicate,
    @tm.FrameCountEvent::Resync,
    @tm.FrameCountEvent::InOrder,
    @tm.FrameCountEvent::Duplicate,
    @tm.FrameCountEvent::OutOfOrder,
  ])
}

///|
test "max_gap is checked" {
  expect_error(
    () => ignore(@tm.FrameCountTracker::new(max_gap=0)),
    "tm frame: max_gap is 0, allowed range is 1 to 128",
  )
  expect_error(
    () => ignore(@tm.FrameCountTracker::new(max_gap=129)),
    "tm frame: max_gap is 129, allowed range is 1 to 128",
  )
  expect_error(
    () => ignore(@tm.FrameCountTracker::new(max_gap=-1)),
    "tm frame: max_gap is -1, allowed range is 1 to 128",
  )
  assert_eq(@tm.FrameCountTracker::new(max_gap=1).max_gap, 1)
  assert_eq(@tm.FrameCountTracker::new(max_gap=128).max_gap, 128)
}

///|
/// Those of the `counts` that are within reach behind `last`: all a tracker
/// remembers of them.
fn within_reach(counts : Array[Int32], last : Int32) -> Array[Int32] {
  let kept : Array[Int32] = []
  for count in counts {
    if (last - count + 256) % 256 <= 128 {
      kept.push(count)
    }
  }
  kept
}

///|
test "random streams of counts are judged as a second calculation judges them" {
  // The second calculation keeps the last count that moved the reference, the
  // counts received, and the run of ascending repeats in plain lists, and
  // judges each count from those, and forgets a received count once it is out
  // of reach behind the reference, as the tracker does.
  let rng = { state: 0x2545F4914F6CDD1D, }
  for _ in 0..<300 {
    let tracker = @tm.FrameCountTracker::new()
    let mut received : Array[Int32] = []
    let mut last = -1
    let mut run = 0
    let mut prev = -1
    for step in 0..<30 {
      let roll = rng.next() % 10UL
      let got = if step == 0 {
        (rng.next() % 256UL).to_int()
      } else if roll < 6UL {
        // The next count, or up to two lost frames.
        (last + 1 + (rng.next() % 3UL).to_int()) % 256
      } else if roll < 9UL {
        // Up to six counts back: late, repeated, or the start of a run.
        (last + 256 - 1 - (rng.next() % 6UL).to_int()) % 256
      } else {
        // The same frame again.
        last
      }
      let judged = if last < 0 {
        received.push(got)
        last = got
        @tm.FrameCountEvent::InOrder
      } else {
        let distance = (got - last + 256) % 256
        if distance == 1 {
          last = got
          received.push(got)
          run = 0
          @tm.FrameCountEvent::InOrder
        } else if distance == 0 {
          @tm.FrameCountEvent::Duplicate
        } else if distance <= 128 {
          let expected = (last + 1) % 256
          let lost = distance - 1
          last = got
          received.push(got)
          run = 0
          @tm.FrameCountEvent::Gap(expected~, got~, lost~)
        } else if received.contains(got) {
          run = if run > 0 && (prev + 1) % 256 == got { run + 1 } else { 1 }
          prev = got
          if run >= 2 {
            last = got
            run = 0
            @tm.FrameCountEvent::Resync
          } else {
            @tm.FrameCountEvent::Duplicate
          }
        } else {
          received.push(got)
          run = 0
          @tm.FrameCountEvent::OutOfOrder
        }
      }
      assert_eq(tracker.observe(got), judged)
      received = within_reach(received, last)
      assert_eq(tracker.last(), last)
    }
  }
}

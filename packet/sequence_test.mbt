// Copyright 2026 Mr-Shi123
// SPDX-License-Identifier: Apache-2.0

///|
/// Feeds `counts` to a fresh tracker and returns what it reported, one line per
/// count.
fn track(counts : Array[Int32]) -> Array[String] raise {
  let tracker = @packet.SequenceTracker::new()
  let events : Array[String] = []
  for count in counts {
    events.push(tracker.observe(count).to_string())
  }
  events
}

///|
test "a clean stream is in order and wraps from 16383 to 0" {
  assert_eq(track([16380, 16381, 16382, 16383, 0, 1, 2]), [
    "in order", "in order", "in order", "in order", "wrapped", "in order", "in order",
  ])
  // The first packet is in order whatever count it carries.
  assert_eq(track([9000, 9001]), ["in order", "in order"])
}

///|
test "skipped counts are a gap that says which counts were lost" {
  let tracker = @packet.SequenceTracker::new()
  assert_eq(tracker.observe(5), @packet.SequenceEvent::InOrder)
  assert_eq(
    tracker.observe(7),
    @packet.SequenceEvent::Gap(expected=6, got=7, lost=1),
  )
  assert_eq(
    tracker.observe(20),
    @packet.SequenceEvent::Gap(expected=8, got=20, lost=12),
  )
  assert_eq(tracker.last(), 20)
  // A gap across the wrap: 16383 and 0 are the two counts skipped here.
  assert_eq(track([16382, 1]), [
    "in order", "gap: expected 16383, got 1, 2 lost",
  ])
  assert_eq(track([16382, 2]), [
    "in order", "gap: expected 16383, got 2, 3 lost",
  ])
}

///|
test "the largest gap is taken and a longer jump is a resynchronisation" {
  assert_eq(track([100, 2148]), [
    "in order", "gap: expected 101, got 2148, 2047 lost",
  ])
  assert_eq(track([100, 2149, 2150]), ["in order", "resynchronised", "in order"])
}

///|
test "a count that was received before is a duplicate" {
  assert_eq(track([5, 5, 6, 6, 7]), [
    "in order", "duplicate", "in order", "duplicate", "in order",
  ])
  // Also with other packets in between; the reference does not move.
  assert_eq(track([5, 6, 7, 5, 8]), [
    "in order", "in order", "in order", "duplicate", "in order",
  ])
}

///|
test "a late packet is out of order and leaves the reference alone" {
  assert_eq(track([5, 7, 6, 8]), [
    "in order", "gap: expected 6, got 7, 1 lost", "out of order", "in order",
  ])
  // A burst that arrives late, then the same packet a second time.
  assert_eq(track([10, 13, 11, 12, 12, 14]), [
    "in order", "gap: expected 11, got 13, 2 lost", "out of order", "out of order",
    "duplicate", "in order",
  ])
}

///|
test "a sender that restarts its counter is a resynchronisation" {
  // Far outside the counts seen recently: at once.
  assert_eq(track([12000, 12001, 0, 1]), [
    "in order", "in order", "resynchronised", "in order",
  ])
  // Counting up again through counts that were received: the first is a
  // duplicate on its own, the second in a row shows that the sender restarted.
  let up_to_105 = Array::makei(16, i => 90 + i)
  up_to_105.push(100)
  up_to_105.push(101)
  up_to_105.push(102)
  assert_eq(track(up_to_105), [
    "in order", "in order", "in order", "in order", "in order", "in order", "in order",
    "in order", "in order", "in order", "in order", "in order", "in order", "in order",
    "in order", "in order", "duplicate", "resynchronised", "in order",
  ])
  // A jump forward that is too long to be a gap.
  assert_eq(track([12000, 9000, 9001]), [
    "in order", "resynchronised", "in order",
  ])
}

///|
test "max_gap sets the largest gap and how far back a late packet is known" {
  let tracker = @packet.SequenceTracker::new(max_gap=5)
  assert_eq(tracker.observe(10).to_string(), "in order")
  assert_eq(tracker.observe(15).to_string(), "gap: expected 11, got 15, 4 lost")
  // Six ahead is no longer a gap.
  assert_eq(tracker.observe(21).to_string(), "resynchronised")
  // One behind the newest count: skipped before, so late.
  assert_eq(tracker.observe(20).to_string(), "out of order")
  // Sixteen behind: no longer recognised as late.
  assert_eq(tracker.observe(5).to_string(), "resynchronised")
  expect_error(
    () => ignore(@packet.SequenceTracker::new(max_gap=0)),
    "packet: max_gap is 0, allowed range is 1 to 16383",
  )
  expect_error(
    () => ignore(@packet.SequenceTracker::new(max_gap=16384)),
    "packet: max_gap is 16384, allowed range is 1 to 16383",
  )
}

///|
test "reset makes the tracker start over" {
  let tracker = @packet.SequenceTracker::new()
  assert_eq(tracker.last(), -1)
  ignore(tracker.observe(500))
  ignore(tracker.observe(501))
  assert_eq(tracker.last(), 501)
  tracker.reset()
  assert_eq(tracker.last(), -1)
  // The same count again is no longer a duplicate.
  assert_eq(tracker.observe(501).to_string(), "in order")
  assert_eq(tracker.observe(502).to_string(), "in order")
}

///|
test "random counts always get an event that agrees with the reference" {
  let rng = { state: 0x2545F4914F6CDD1D, }
  let tracker = @packet.SequenceTracker::new()
  for _ in 0..<20000 {
    let count = (rng.next() % 16384).to_int()
    let before = tracker.last()
    let event = tracker.observe(count)
    let moved = match event {
      @packet.SequenceEvent::Gap(expected~, got~, lost~) => {
        assert_eq(got, count)
        assert_true(lost >= 1 && lost <= 2047)
        // The lost counts are exactly those from `expected` up to `got`.
        assert_eq((got - expected - lost + 32768) % 16384, 0)
        true
      }
      @packet.SequenceEvent::Duplicate => false
      @packet.SequenceEvent::OutOfOrder => false
      _ => true
    }
    if moved {
      // The reference now sits on this count, so the next one is in order.
      assert_eq(tracker.last(), count)
      let next = tracker.observe(count + 1).to_string()
      assert_true(next == "in order" || next == "wrapped")
    } else {
      assert_eq(tracker.last(), before)
    }
  }
}

///|
test "the counter starts where told and wraps after 16383" {
  let counter = @packet.SequenceCounter::new()
  assert_eq(counter.current(), 0)
  assert_eq(counter.next(), 0)
  assert_eq(counter.next(), 1)
  assert_eq(counter.current(), 2)
  assert_eq(counter.to_string(), "sequence counter at 2")
  let late = @packet.SequenceCounter::new(value=16382)
  assert_eq(Array::makei(5, _ => late.next()), [16382, 16383, 0, 1, 2])
  // Three full turns.
  let full = @packet.SequenceCounter::new()
  for i in 0..<(3 * 16384 + 3) {
    assert_eq(full.next(), i % 16384)
  }
  full.set(value=16000)
  assert_eq(full.next(), 16000)
}

///|
test "counts outside 0 to 16383 are rejected" {
  expect_error(
    () => ignore(@packet.SequenceCounter::new(value=16384)),
    "packet: value is 16384, allowed range is 0 to 16383",
  )
  expect_error(
    () => ignore(@packet.SequenceCounter::new(value=-1)),
    "packet: value is -1, allowed range is 0 to 16383",
  )
  let counter = @packet.SequenceCounter::new()
  expect_error(
    () => counter.set(value=16384),
    "packet: value is 16384, allowed range is 0 to 16383",
  )
  assert_eq(counter.current(), 0)
}

///|
test "the counter agrees with spacepackets 0.32.0 on 100 runs" {
  assert_eq(seqcount_vectors.length(), 100)
  for run in seqcount_vectors {
    let (start, values) = run
    let counter = @packet.SequenceCounter::new(value=start)
    for expected in values {
      assert_eq(counter.next(), expected)
    }
    // The run goes on in order after the last value of the vector.
    let last = values[values.length() - 1]
    assert_eq(counter.next(), (last + 1) % 16384)
  }
}

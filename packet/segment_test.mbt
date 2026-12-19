// Copyright 2026 Mr-Shi123
// SPDX-License-Identifier: Apache-2.0

///|
/// Feeds one packet to `reassembler` and returns what it reported, one line
/// per event.
fn feed(
  reassembler : @packet.SegmentReassembler,
  flags : @packet.SequenceFlags,
  count : Int32,
  data : Bytes,
) -> Array[String] {
  let lines : Array[String] = []
  for event in reassembler.observe(flags~, sequence_count=count, data=data[:]) {
    lines.push(event.to_string())
  }
  lines
}

///|
fn segments(n : Int32) -> Bytes {
  Bytes::from_array(Array::makei(n, i => (i % 10).to_byte()))
}

///|
test "an unsegmented packet passes straight through" {
  let reassembler = @packet.SegmentReassembler::new()
  assert_eq(
    feed(reassembler, @packet.SequenceFlags::Unsegmented, 5, b"\x01\x02"),
    ["completed: user data of length 2"],
  )
  assert_false(reassembler.is_reassembling())
  assert_eq(reassembler.buffered_length(), 0)
}

///|
test "segments in order are joined when the last one arrives" {
  let reassembler = @packet.SegmentReassembler::new()
  let first = @packet.SequenceFlags::First
  let continuation = @packet.SequenceFlags::Continuation
  let last = @packet.SequenceFlags::Last
  assert_eq(feed(reassembler, first, 10, b"ab"), [])
  assert_true(reassembler.is_reassembling())
  assert_eq(reassembler.buffered_length(), 2)
  assert_eq(feed(reassembler, continuation, 11, b"cd"), [])
  assert_eq(feed(reassembler, continuation, 12, b"ef"), [])
  assert_eq(reassembler.buffered_length(), 6)
  let events = reassembler.observe(flags=last, sequence_count=13, data=b"gh"[:])
  assert_eq(events, [@packet.ReassemblyEvent::Completed(b"abcdefgh")])
  assert_false(reassembler.is_reassembling())
  assert_eq(reassembler.buffered_length(), 0)
}

///|
test "the counts of the segments run on across the wrap" {
  let reassembler = @packet.SegmentReassembler::new()
  assert_eq(feed(reassembler, @packet.SequenceFlags::First, 16382, b"ab"), [])
  assert_eq(
    feed(reassembler, @packet.SequenceFlags::Continuation, 16383, b"cd"),
    [],
  )
  assert_eq(feed(reassembler, @packet.SequenceFlags::Continuation, 0, b"ef"), [])
  assert_eq(feed(reassembler, @packet.SequenceFlags::Last, 1, b"gh"), [
    "completed: user data of length 8",
  ])
}

///|
test "a segment without a first segment is reported" {
  let reassembler = @packet.SegmentReassembler::new()
  let reason = @packet.AbortReason::NoFirstSegment
  assert_eq(
    reassembler.observe(
      flags=@packet.SequenceFlags::Continuation,
      sequence_count=10,
      data=b"ab"[:],
    ),
    [@packet.ReassemblyEvent::ReassemblyAborted(reason)],
  )
  assert_eq(feed(reassembler, @packet.SequenceFlags::Last, 10, b"ab"), [
    "reassembly aborted: a segment arrived before a first segment",
  ])
  assert_false(reassembler.is_reassembling())
}

///|
test "a missing segment aborts the reassembly and it picks up again later" {
  let reassembler = @packet.SegmentReassembler::new()
  assert_eq(feed(reassembler, @packet.SequenceFlags::First, 10, b"ab"), [])
  // Count 11 never arrived.
  assert_eq(feed(reassembler, @packet.SequenceFlags::Continuation, 12, b"cd"), [
    "reassembly aborted: segment count is 12 where 11 was expected",
  ])
  assert_false(reassembler.is_reassembling())
  assert_eq(reassembler.buffered_length(), 0)
  // The rest of that unit cannot start a reassembly on its own.
  assert_eq(feed(reassembler, @packet.SequenceFlags::Last, 13, b"ef"), [
    "reassembly aborted: a segment arrived before a first segment",
  ])
  // The next unit is unaffected.
  assert_eq(feed(reassembler, @packet.SequenceFlags::First, 20, b"xy"), [])
  assert_eq(feed(reassembler, @packet.SequenceFlags::Last, 21, b"zw"), [
    "completed: user data of length 4",
  ])
  let expected = @packet.ReassemblyEvent::ReassemblyAborted(
    @packet.AbortReason::SequenceGap(expected=11, got=12),
  )
  let other = @packet.SegmentReassembler::new()
  ignore(feed(other, @packet.SequenceFlags::First, 10, b"ab"))
  assert_eq(
    other.observe(
      flags=@packet.SequenceFlags::Last,
      sequence_count=12,
      data=b"cd"[:],
    ),
    [expected],
  )
}

///|
test "a first segment during a reassembly drops the older one" {
  let reassembler = @packet.SegmentReassembler::new()
  assert_eq(feed(reassembler, @packet.SequenceFlags::First, 10, b"ab"), [])
  assert_eq(feed(reassembler, @packet.SequenceFlags::First, 11, b"xy"), [
    "reassembly aborted: a first segment arrived during a reassembly",
  ])
  assert_true(reassembler.is_reassembling())
  assert_eq(reassembler.buffered_length(), 2)
  assert_eq(feed(reassembler, @packet.SequenceFlags::Last, 12, b"zw"), [
    "completed: user data of length 4",
  ])
}

///|
test "an unsegmented packet between two segments takes one count" {
  let reassembler = @packet.SegmentReassembler::new()
  assert_eq(feed(reassembler, @packet.SequenceFlags::First, 10, b"ab"), [])
  assert_eq(feed(reassembler, @packet.SequenceFlags::Unsegmented, 11, b"X"), [
    "completed: user data of length 1",
  ])
  assert_true(reassembler.is_reassembling())
  assert_eq(feed(reassembler, @packet.SequenceFlags::Continuation, 12, b"cd"), [])
  assert_eq(feed(reassembler, @packet.SequenceFlags::Last, 13, b"ef"), [
    "completed: user data of length 6",
  ])
}

///|
test "the buffer limit stops a reassembly that grows too large" {
  let small = @packet.SegmentReassembler::new(max_buffer=10)
  let too_long = "reassembly aborted: the reassembly outgrew the buffer limit of 10 octets"
  assert_eq(feed(small, @packet.SequenceFlags::First, 10, segments(5)), [])
  assert_eq(feed(small, @packet.SequenceFlags::Continuation, 11, segments(5)), [])
  assert_eq(small.buffered_length(), 10)
  assert_eq(feed(small, @packet.SequenceFlags::Continuation, 12, b"x"), [
    too_long,
  ])
  assert_false(small.is_reassembling())
  // A first segment too large on its own is refused as well.
  assert_eq(feed(small, @packet.SequenceFlags::First, 20, segments(11)), [
    too_long,
  ])
  assert_false(small.is_reassembling())
  // Exactly the limit is allowed.
  assert_eq(feed(small, @packet.SequenceFlags::First, 30, segments(10)), [])
  assert_eq(feed(small, @packet.SequenceFlags::Last, 31, b""), [
    "completed: user data of length 10",
  ])
  expect_error(
    () => ignore(@packet.SegmentReassembler::new(max_buffer=0)),
    "packet: max_buffer is 0, allowed range is 1 to 2147483647",
  )
}

///|
test "abort drops the reassembly without reporting it" {
  let reassembler = @packet.SegmentReassembler::new()
  assert_eq(feed(reassembler, @packet.SequenceFlags::First, 10, b"ab"), [])
  reassembler.abort()
  assert_false(reassembler.is_reassembling())
  assert_eq(feed(reassembler, @packet.SequenceFlags::Last, 11, b"cd"), [
    "reassembly aborted: a segment arrived before a first segment",
  ])
}

///|
test "random payloads split into random segments reassemble byte for byte" {
  let rng = { state: 0xA0761B7E38B434C5, }
  let reassembler = @packet.SegmentReassembler::new()
  // Every packet carries the same four-octet secondary header, so a segment
  // may hold no user data at all.
  let secondary = b"\x00\x00\x30\x39"
  for _ in 0..<1000 {
    let payload = random_bytes(rng, (rng.next() % 3000).to_int())
    let segments = 1 + (rng.next() % 12).to_int()
    let start = (rng.next() % 16384).to_int()
    // Offsets where the payload is cut; equal offsets leave empty segments.
    let cuts : Array[Int32] = [0]
    for _ in 1..<segments {
      cuts.push((rng.next() % (payload.length() + 1).to_uint64()).to_int())
    }
    cuts.push(payload.length())
    cuts.sort()
    let output : Array[Bytes] = []
    let reports : Array[String] = []
    for i in 1..<cuts.length() {
      let count = (start + i - 1) % 16384
      let flags = if segments == 1 {
        @packet.SequenceFlags::Unsegmented
      } else if i == 1 {
        @packet.SequenceFlags::First
      } else if i == cuts.length() - 1 {
        @packet.SequenceFlags::Last
      } else {
        @packet.SequenceFlags::Continuation
      }
      // Each segment travels as a real packet.
      let header = @packet.PacketPrimaryHeader::new(
        apid=0x21,
        sequence_count=count,
        sequence_flags=flags,
        secondary_header_flag=true,
      )
      let wire = @packet.build_packet(
        header~,
        secondary_header=secondary,
        user_data=payload[cuts[i - 1]:cuts[i]].to_owned(),
      )
      let (packet, _) = @packet.parse_packet(wire[:])
      for
        event in reassembler.observe(
          flags=packet.header.sequence_flags,
          sequence_count=packet.header.sequence_count,
          data=packet.user_data(secondary_header_len=4).unwrap(),
        ) {
        match event {
          @packet.ReassemblyEvent::Completed(data) => output.push(data)
          @packet.ReassemblyEvent::ReassemblyAborted(reason) =>
            reports.push(reason.to_string())
        }
      }
    }
    assert_eq(reports, [])
    assert_eq(output, [payload])
  }
}

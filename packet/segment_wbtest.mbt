// Copyright 2026 Mr-Shi123
// SPDX-License-Identifier: Apache-2.0

///|
test "empty continuations use no chunk slots even across count rollover" {
  let r = SegmentReassembler::new(max_buffer=2)
  ignore(r.observe(flags=First, sequence_count=0, data=b"a"[:]))
  for count in 1..<=16384 {
    assert_true(
      r
      .observe(flags=Continuation, sequence_count=count & 0x3fff, data=b""[:])
      .is_empty(),
    )
  }
  assert_eq(r.state.chunks.length(), 1)
  assert_eq(r.buffered_length(), 1)
  assert_eq(r.observe(flags=Last, sequence_count=1, data=b"b"[:]), [
    Completed(b"ab"),
  ])
}

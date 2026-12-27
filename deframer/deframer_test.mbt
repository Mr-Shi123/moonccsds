// Copyright 2026 Mr-Shi123
// SPDX-License-Identifier: Apache-2.0

///|
let marker = b"\x1a\xcf\xfc\x1d"

///|
/// A ten-octet frame on spacecraft 0x123, with independent MC and VC counts.
fn short_frame(count : Int32) -> Bytes {
  @crc.append_fecf(
    b"\x12\x30" + Bytes::from_array([count.to_byte()]) + b"\x00\x18\x00\xab\xcd",
  )
}

///|
test "the first marker may straddle four chunks after a false prefix" {
  let d = @deframer.Deframer::new(
    @deframer.DeframerConfig::new(frame_length=10),
  )
  let frame = short_frame(10)
  for part in [b"\x00\x1a\xcf\x1a", b"\xcf", b"", b"\xfc", b"\x1d"] {
    assert_eq(d.push(part[:]), [])
  }
  assert_eq(d.push(frame[:9]), [])
  assert_eq(d.push(frame[9:]), [SyncAcquired, Frame(offset=7L, bytes=frame)])
  assert_eq(d.finish(), [])
}

///|
test "CRC failures lose lock once, count across wrap and recover without dropping good frames" {
  let d = @deframer.Deframer::new(
    @deframer.DeframerConfig::new(frame_length=10),
  )
  let first = short_frame(254)
  let next = short_frame(1)
  let bad = marker + b"0123456789"
  let stream = marker + first + bad + bad + marker + next
  assert_eq(d.push(stream[:]), [
    SyncAcquired,
    Frame(offset=4L, bytes=first),
    BadCrc(offset=18L),
    SyncLost(reason=CrcMismatch),
    BadCrc(offset=32L),
    Resumed(skipped_bytes=28L, estimated_lost_frames=Some(2)),
    Frame(offset=46L, bytes=next),
  ])
  assert_eq(d.finish(), [])
}

///|
test "inter-frame noise and a false marker before a real one do not consume the real frame" {
  let d = @deframer.Deframer::new(
    @deframer.DeframerConfig::new(frame_length=10),
  )
  let first = short_frame(3)
  let next = short_frame(4)
  let stream = marker + first + b"!" + marker + b"x" + marker + next
  assert_eq(d.push(stream[:]), [
    SyncAcquired,
    Frame(offset=4L, bytes=first),
    SyncLost(reason=MissingAsm),
    BadCrc(offset=19L),
    Resumed(skipped_bytes=6L, estimated_lost_frames=Some(0)),
    Frame(offset=24L, bytes=next),
  ])
}

///|
test "no estimate across spacecraft, repeated counts or implausible jumps" {
  let d = @deframer.Deframer::new(
    @deframer.DeframerConfig::new(frame_length=10),
  )
  let other = @crc.append_fecf(b"\x12\x40\x05\x00\x18\x00\xab\xcd")
  for next in [other, short_frame(4), short_frame(200)] {
    let stream = marker + short_frame(4) + b"?" + marker + next
    assert_eq(
      d.push(stream[:])[3],
      Resumed(skipped_bytes=1L, estimated_lost_frames=None),
    )
    d.reset()
  }
}

///|
test "confirmation holds frames until the whole run validates and only then locks" {
  let config : @deframer.DeframerConfig = {
    frame_length: 10,
    has_fecf: true,
    mode: Asm,
    confirm_frames: 2,
    max_buffer: 28,
  }
  let d = @deframer.Deframer::new(config)
  let good = marker + short_frame(1)
  let bad = marker + b"0123456789"
  assert_eq(d.push(good[:]), [])
  assert_eq(d.push(bad[:]), [BadCrc(offset=18L)])
  assert_eq(d.push(good[:]), [])
  assert_eq(d.push(good[:]), [
    SyncAcquired,
    Frame(offset=32L, bytes=short_frame(1)),
    Frame(offset=46L, bytes=short_frame(1)),
  ])
  assert_eq(d.push(good[:]), [Frame(offset=60L, bytes=short_frame(1))])
  assert_eq(d.push(bad[:]), [BadCrc(offset=74L), SyncLost(reason=CrcMismatch)])
  assert_eq(d.push(good[:]), [])
  assert_eq(d.push(good[:]), [
    Resumed(skipped_bytes=14L, estimated_lost_frames=None),
    Frame(offset=88L, bytes=short_frame(1)),
    Frame(offset=102L, bytes=short_frame(1)),
  ])
}

///|
test "a short run at EOF is never promoted to a lock" {
  let d = @deframer.Deframer::new(
    @deframer.DeframerConfig::new(frame_length=10, confirm_frames=2),
  )
  let stream = marker + short_frame(1) + marker
  assert_eq(d.push(stream[:]), [])
  assert_eq(d.finish(), [Truncated(offset=0L, received=18, needed=28)])
  assert_eq(d.finish(), [])
}

///|
test "a failed long confirmation run reports the bad boundary exactly once" {
  let d = @deframer.Deframer::new(
    @deframer.DeframerConfig::new(frame_length=10, confirm_frames=2048),
  )
  let good = marker + short_frame(11)
  let bad = marker + b"0123456789"
  for _ in 0..<2047 {
    assert_eq(d.push(good[:]), [])
  }
  assert_eq(d.push(bad[:]), [BadCrc(offset=28662L)])
  assert_eq(d.buffered_bytes(), 0)
  assert_eq(d.finish(), [])
}

///|
test "finish reports each truncated prefix and reset removes the partial frame" {
  let d = @deframer.Deframer::new(
    @deframer.DeframerConfig::new(frame_length=10),
  )
  let stream = marker + short_frame(3)
  for i in 1..<14 {
    ignore(d.push(stream[:]))
    assert_eq(d.push(stream[:i]), [])
    assert_eq(d.finish(), [Truncated(offset=14L, received=i, needed=14)])
    assert_eq(d.buffered_bytes(), 0)
  }
  ignore(d.push(stream[:13]))
  d.reset()
  assert_eq(d.push(stream[:]), [
    SyncAcquired,
    Frame(offset=4L, bytes=short_frame(3)),
  ])
}

///|
test "the search window retains only a possible ASM prefix through long noise" {
  let d = @deframer.Deframer::new(
    @deframer.DeframerConfig::new(frame_length=10, max_buffer=14),
  )
  let noise = Bytes::make(100000, b'\x1a')
  assert_eq(d.push(noise[:]), [])
  assert_eq(d.buffered_bytes(), 1)
  let tail = marker[1:].to_owned() + short_frame(7)
  assert_eq(d.push(tail[:]), [
    SyncAcquired,
    Frame(offset=100003L, bytes=short_frame(7)),
  ])
}

///|
test "raw frames keep their original boundaries even after a bad CRC" {
  let d = @deframer.Deframer::new(
    @deframer.DeframerConfig::new(frame_length=10, mode=Raw, max_buffer=10),
  )
  let input = short_frame(0) + b"0123456789" + short_frame(2) + b"!"
  assert_eq(d.push(input[:]), [
    SyncAcquired,
    Frame(offset=0L, bytes=short_frame(0)),
    BadCrc(offset=10L),
    SyncLost(reason=CrcMismatch),
    Resumed(skipped_bytes=10L, estimated_lost_frames=Some(1)),
    Frame(offset=20L, bytes=short_frame(2)),
  ])
  assert_eq(d.finish(), [Truncated(offset=30L, received=1, needed=10)])
}

///|
test "raw confirmation discards the tentative run as well as the bad frame" {
  let d = @deframer.Deframer::new(
    @deframer.DeframerConfig::new(frame_length=10, mode=Raw, confirm_frames=2),
  )
  let stream = short_frame(1) + b"0123456789" + short_frame(3) + short_frame(4)
  assert_eq(d.push(stream[:]), [
    BadCrc(offset=10L),
    SyncAcquired,
    Frame(offset=20L, bytes=short_frame(3)),
    Frame(offset=30L, bytes=short_frame(4)),
  ])
}

///|
test "confirmation can reject an isolated marker even without FECF" {
  let d = @deframer.Deframer::new(
    @deframer.DeframerConfig::new(
      frame_length=7,
      has_fecf=false,
      confirm_frames=2,
    ),
  )
  let frame = b"\x12\x30\x01\x01\x18\x00A"
  let unit = marker + frame
  let stream = unit + b"!" + unit + unit
  assert_eq(d.push(stream[:]), [
    SyncAcquired,
    Frame(offset=16L, bytes=frame),
    Frame(offset=27L, bytes=frame),
  ])
}

///|
test "impossible sizes fail before buffering, including integer overflow" {
  for
    config in [
      @deframer.DeframerConfig::new(frame_length=8),
      @deframer.DeframerConfig::new(frame_length=6, has_fecf=false),
      @deframer.DeframerConfig::new(frame_length=2049),
      @deframer.DeframerConfig::new(frame_length=0x7fffffff),
      @deframer.DeframerConfig::new(frame_length=10, confirm_frames=0),
      @deframer.DeframerConfig::new(frame_length=10, confirm_frames=-1),
      @deframer.DeframerConfig::new(frame_length=10, confirm_frames=0x7fffffff),
      @deframer.DeframerConfig::new(frame_length=10, max_buffer=13),
      @deframer.DeframerConfig::new(frame_length=10, max_buffer=-1),
      @deframer.DeframerConfig::new(
        frame_length=10,
        confirm_frames=2,
        max_buffer=27,
      ),
      @deframer.DeframerConfig::new(frame_length=10, mode=BitAsm, max_buffer=14),
    ] {
    try @deframer.Deframer::new(config) catch {
      error => assert_true(error.to_string().length() > 0)
    } noraise {
      _ => fail("accepted invalid deframer settings")
    }
  }
}

// Copyright 2026 Mr-Shi123
// SPDX-License-Identifier: Apache-2.0

///|
/// Pack marker and frame bits between one-bit slips, padding only the end.
fn pack_bits(parts : Array[(Int32, Bytes)]) -> Bytes {
  let out : Array[Byte] = []
  let mut value = 0
  let mut n = 0
  for part in parts {
    let (skip, bytes) = part
    for _ in 0..<skip {
      value = (value << 1) | 1
      n = n + 1
      if n == 8 {
        out.push(value.to_byte())
        n = 0
        value = 0
      }
    }
    for b in bytes {
      value = (value << 8) | b.to_int()
      out.push((value >> n).to_byte())
      value = value & ((1 << n) - 1)
    }
  }
  if n != 0 {
    out.push((value << (8 - n)).to_byte())
  }
  Bytes::from_array(out)
}

///|
test "all eight phases preserve frames, confirmation, CRC and offsets" {
  let config = @deframer.DeframerConfig::new(
    frame_length=10,
    mode=BitAsm,
    confirm_frames=2,
    max_buffer=29,
  )
  let first = short_frame(0)
  let second = short_frame(1)
  let last = short_frame(2)
  for shift in 0..<8 {
    let d = @deframer.Deframer::new(config)
    let stream = pack_bits([
      (shift, marker + first + marker + second + marker + last),
    ])
    let events : Array[@deframer.DeframerEvent] = []
    for i in 0..<stream.length() {
      events.append(d.push(stream[i:i + 1]))
    }
    events.append(d.finish())
    assert_eq(events, [
      SyncAcquired,
      BitAlignment(shift~),
      Frame(offset=4L, bytes=first),
      Frame(offset=18L, bytes=second),
      Frame(offset=32L, bytes=last),
    ])
  }
}

///|
test "a bit slip after lock is recovered even when the next marker crosses an octet" {
  let first = short_frame(7)
  let last = short_frame(9)
  let d = @deframer.Deframer::new(
    @deframer.DeframerConfig::new(frame_length=10, mode=BitAsm),
  )
  let stream = pack_bits([(6, marker + first), (3, marker + last)])
  assert_eq(d.push(stream[:]), [
    SyncAcquired,
    BitAlignment(shift=6),
    Frame(offset=4L, bytes=first),
    SyncLost(reason=MissingAsm),
    Resumed(skipped_bytes=0L, estimated_lost_frames=Some(1)),
    BitAlignment(shift=1),
    Frame(offset=19L, bytes=last),
  ])
  assert_eq(d.finish(), [])
}

///|
test "failed confirmation at each bit phase preserves a new run after a slip" {
  let config = @deframer.DeframerConfig::new(
    frame_length=10,
    mode=BitAsm,
    confirm_frames=3,
    max_buffer=43,
  )
  let pair = marker + short_frame(0) + marker + short_frame(1)
  for phase in 0..<8 {
    let d = @deframer.Deframer::new(config)
    let stream = pack_bits([(phase, pair), (1, pair + marker + short_frame(2))])
    let start = if phase == 7 { 33L } else { 32L }
    assert_eq(d.push(stream[:]), [
      SyncAcquired,
      BitAlignment(shift=(phase + 1) % 8),
      Frame(offset=start, bytes=short_frame(0)),
      Frame(offset=start + 14L, bytes=short_frame(1)),
      Frame(offset=start + 28L, bytes=short_frame(2)),
    ])
    assert_eq(d.finish(), [])
  }
}

///|
test "PN8 reverses the whole frame before FECF validation and restarts after every marker" {
  let wire = b"\xed\x7a\xf0\xc1\x85\xf3\x8f\x43\x71\xd3\xd7\xa6"
  let plain = b"\x12\x32\xfe\x01\x1f\xfe\xff\xff\xff\xff\x44\x0b"
  let config = @deframer.DeframerConfig::new(frame_length=12)
  let stream = marker + wire + marker + wire
  assert_eq(@deframer.Deframer::new(config, derandomize=true).push(stream[:]), [
    SyncAcquired,
    Frame(offset=4L, bytes=plain),
    Frame(offset=20L, bytes=plain),
  ])
  assert_eq(@deframer.Deframer::new(config).push(stream[:]), [
    BadCrc(offset=4L),
    BadCrc(offset=20L),
  ])
}

// Copyright 2026 Mr-Shi123
// SPDX-License-Identifier: Apache-2.0

///|
/// Compare every event with the sender's log, including offsets and
/// diagnostics at the end of the capture. The first push takes it all.
fn check_capture(
  config : @deframer.DeframerConfig,
  capture : Bytes,
  expected : Array[@deframer.DeframerEvent],
) -> Unit raise {
  for width in [capture.length(), 1, 2, 3, 7, 1000] {
    let stream = @deframer.Deframer::new(config)
    let events : Array[@deframer.DeframerEvent] = []
    for start = 0; start < capture.length(); start = start + width {
      events.append(stream.push(capture[start:start + width]))
      assert_true(stream.buffered_bytes() <= config.max_buffer)
    }
    events.append(stream.finish())
    assert_eq(events, expected)
    assert_eq(stream.buffered_bytes(), 0)
  }
}

///|
test "a good CRC on a false candidate cannot hide the real marker inside it" {
  // The false frame ends two octets into the real frame's data field.
  // Its own CRC is data in the real frame. Only the second marker can tell
  // the two alignments apart. Vary the position of the inner marker.
  let header = b"\x12\x30\x00\x00\x18\x00"
  for pad in 0..<32 {
    let prefix = header + Bytes::make(pad, b'X') + marker
    let false_frame = @crc.append_fecf(prefix + header)
    let first = @crc.append_fecf(
      false_frame[prefix.length():].to_owned() + Bytes::make(8 + pad, b'Y'),
    )
    let second = @crc.append_fecf(
      b"\x12\x30\x01\x01\x18\x00" + Bytes::make(10 + pad, b'Z'),
    )
    let config = @deframer.DeframerConfig::new(
      frame_length=18 + pad,
      confirm_frames=2,
      max_buffer=2 * (22 + pad),
    )
    check_capture(config, marker + prefix + first + marker + second, [
      SyncAcquired,
      Frame(offset=(14 + pad).to_int64(), bytes=first),
      Frame(offset=(36 + 2 * pad).to_int64(), bytes=second),
    ])
  }
}

///|
/// xorshift64* as in the TM package's property tests.
struct CaptureRng {
  mut state : UInt64
}

///|
fn CaptureRng::below(self : CaptureRng, limit : Int32) -> Int32 {
  self.state = self.state ^ (self.state >> 12)
  self.state = self.state ^ (self.state << 25)
  self.state = self.state ^ (self.state >> 27)
  (self.state * 2685821657736338717 % limit.to_uint64()).to_int()
}

///|
fn CaptureRng::noise(self : CaptureRng, len : Int32) -> Bytes {
  Bytes::from_array(Array::makei(len, _ => self.below(256).to_byte()))
}

///|
/// Two bursts each long enough to acquire lock, a gap of damaged frames
/// and/or noise, and a last frame cut short at a random point.
fn check_bursts(
  rng : CaptureRng,
  raw~ : Bool,
  has_fecf~ : Bool,
  frame_length~ : Int32,
  confirm_frames~ : Int32,
) -> Unit raise {
  let channel = @tm.TmPhysicalChannel::new(frame_length~, has_fecf~)
  let sender = @tm.TmFramer::new(
    config=@tm.TmFrameConfig::new(channel~),
    scid=0x123,
    vcid=rng.below(8),
    master_count=253,
  )
  let prefix = if raw { b"" } else { marker }
  let config = @deframer.DeframerConfig::new(
    frame_length~,
    has_fecf~,
    mode=if raw { Raw } else { Asm },
    confirm_frames~,
    max_buffer=confirm_frames * (frame_length + prefix.length()),
  )
  let mut capture = if raw { b"" } else { rng.noise(rng.below(80)) }
  let expected : Array[@deframer.DeframerEvent] = [SyncAcquired]
  for burst in 0..<2 {
    if burst == 1 {
      let before = capture.length()
      let lost = if has_fecf { 2 + rng.below(3) } else { 0 }
      for k in 0..<lost {
        let bad = sender.idle_frame().to_array()
        let i = rng.below(frame_length)
        bad[i] = bad[i] ^ b'\x01'
        capture = capture + prefix
        expected.push(BadCrc(offset=capture.length().to_int64()))
        if k == 0 {
          expected.push(SyncLost(reason=CrcMismatch))
        }
        capture = capture + Bytes::from_array(bad)
      }
      if !raw {
        capture = capture + rng.noise(1 + rng.below(100))
        if lost == 0 {
          expected.push(SyncLost(reason=MissingAsm))
        }
      }
      if capture.length() > before {
        expected.push(
          Resumed(
            skipped_bytes=(capture.length() - before).to_int64(),
            estimated_lost_frames=Some(lost),
          ),
        )
      }
    }
    for _ in 0..<(confirm_frames + rng.below(4)) {
      let bytes = sender.idle_frame()
      capture = capture + prefix
      expected.push(Frame(offset=capture.length().to_int64(), bytes~))
      capture = capture + bytes
    }
  }
  let tail = prefix + sender.idle_frame()
  let cut = rng.below(tail.length())
  if cut > 0 {
    expected.push(
      Truncated(
        offset=capture.length().to_int64(),
        received=cut,
        needed=tail.length(),
      ),
    )
  }
  check_capture(config, capture + tail[:cut].to_owned(), expected)
}

///|
test "deframing is independent of chunk boundaries across 144 noisy and raw captures" {
  let rng = CaptureRng::{ state: 0x13198A2E03707344, }
  for raw in [false, true] {
    for has_fecf in [true, false] {
      let min = if has_fecf { 9 } else { 7 }
      let lengths = [
        min,
        min + 1,
        11,
        13,
        16,
        21,
        32,
        100,
        256,
        1024,
        1115,
        2048,
      ]
      for confirm_frames in 1..<=3 {
        for frame_length in lengths {
          check_bursts(rng, raw~, has_fecf~, frame_length~, confirm_frames~)
        }
      }
    }
  }
}

///|
test "arbitrary bytes can only yield frames at their recorded wire offsets" {
  let rng = CaptureRng::{ state: 0xA4093822299F31D0, }
  let mut count = 0
  for _ in 0..<2000 {
    let frame_length = 9 + rng.below(64)
    let has_fecf = rng.below(2) == 0
    let raw = rng.below(2) == 0
    let confirm_frames = 1 + rng.below(3)
    let max_buffer = (frame_length + 4) * confirm_frames
    let config = @deframer.DeframerConfig::new(
      frame_length~,
      has_fecf~,
      mode=if raw { Raw } else { Asm },
      confirm_frames~,
      max_buffer~,
    )
    let stream = @deframer.Deframer::new(config)
    let capture = rng.noise(rng.below(100)) +
      marker +
      rng.noise(rng.below(100)) +
      marker +
      rng.noise(rng.below(100))
    let mut start = 0
    while start < capture.length() {
      let end = start + 1 + rng.below(80)
      for event in stream.push(capture[start:end]) {
        match event {
          Frame(offset~, bytes~) => {
            count = count + 1
            let pos = offset.to_int()
            if raw {
              assert_eq(pos % frame_length, 0)
            } else {
              assert_eq(capture[pos - 4:pos].to_owned(), marker)
            }
            assert_true(pos + frame_length <= end)
            assert_eq(bytes.length(), frame_length)
            assert_eq(bytes, capture[pos:pos + frame_length].to_owned())
            assert_true(!has_fecf || @crc.check_fecf(bytes[:]))
          }
          BadCrc(offset~) => {
            let pos = offset.to_int()
            assert_true(has_fecf)
            assert_false(@crc.check_fecf(capture[pos:pos + frame_length]))
          }
          _ => ()
        }
      }
      assert_true(stream.buffered_bytes() <= max_buffer)
      start = end
    }
    ignore(stream.finish())
    assert_eq(stream.buffered_bytes(), 0)
  }
  assert_true(count > 1000)
}

// Copyright 2026 Mr-Shi123
// SPDX-License-Identifier: Apache-2.0

///|
/// Count successful frames so a shortened decode cannot look faster.
fn measure(decoder : @deframer.Deframer, data : Bytes) -> Double raise {
  decoder.reset()
  let mut frames = 0
  let mut locks = 0
  let start = @bench.monotonic_clock_start()
  for pos = 0; pos < data.length(); pos = pos + 65536 {
    for event in decoder.push(data[pos:(pos + 65536).min(data.length())]) {
      match event {
        SyncAcquired => locks = locks + 1
        Frame(..) => frames = frames + 1
        other => fail(other.to_string())
      }
    }
  }
  let tail = decoder.finish()
  let elapsed_us = @bench.monotonic_clock_end(start)
  guard locks == 1 && frames == 10240 && tail.is_empty() && elapsed_us > 0.0 else {
    fail(
      "unexpected result: \{locks} locks, \{frames} frames, \{tail.length()} trailing events",
    )
  }
  // Bytes per microsecond are decimal MB/s.
  data.length().to_double() / elapsed_us
}

///|
fn main {
  let sample = @sample.capture()
  let data = Bytes::makei(sample.length() * 2048, i => {
    sample[i % sample.length()]
  })
  let decoder = @deframer.Deframer::new(
    @deframer.DeframerConfig::new(frame_length=1115, has_fecf=true, mode=Asm),
  )
  // The warm-up and generation of the input are outside the reported runs.
  ignore(measure(decoder, data))
  let results : Array[Double] = []
  for i in 1..<=7 {
    let rate = measure(decoder, data)
    results.push(rate)
    println("run \{i}: \{rate} MB/s")
  }
  results.sort()
  println("\{data.length()} bytes, 10240 frames, median \{results[3]} MB/s")
}

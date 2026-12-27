// Copyright 2026 Mr-Shi123
// SPDX-License-Identifier: Apache-2.0

///|
/// From the repository root, run: moon run examples/generate_sample --target native
async fn main {
  let data = @sample.capture()
  @fs.write_file("examples/data/sample.tm", data)
  println("wrote \{data.length()} octets to examples/data/sample.tm")
}

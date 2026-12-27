// Copyright 2026 Mr-Shi123
// SPDX-License-Identifier: Apache-2.0

///|
/// From the repository root, run: moon run examples/decode_capture --target native
async fn main {
  let file = @fs.open("examples/data/sample.tm", mode=ReadOnly)
  defer file.close()
  let pipe = @sample.pipeline()
  while file.read_some(max_len=1024) is Some(chunk) {
    display(pipe.push(chunk[:]))
  }
  display(pipe.finish())
  println(pipe.receiver.stats())
}

///|
/// In this capture the packet secondary header contains a self-describing
/// CUC time. A packet spanning frames is reported when it is complete.
fn display(events : Array[@deframer.PipelineEvent]) -> Unit raise {
  for event in events {
    match event {
      Reception(event=FrameAccepted(frame~), ..) => {
        let h = frame.header
        println(
          "frame \{h.master_channel_frame_count}  SCID \{h.scid}  VC \{h.vcid}  count \{h.vc_frame_count}",
        )
      }
      Reception(event=SecondaryHeader(data~, ..), ..) => {
        let (start, _) = @timecode.CucTime::decode(data)
        println("  channel start  \{start}")
      }
      Reception(event=Extraction(event=Packet(packet~), ..), ..) => {
        let (stamp, _) = @timecode.CucTime::decode(packet.data_field())
        let h = packet.header
        println(
          "  APID \{h.apid}  sequence \{h.sequence_count}  \{packet.total_length()} octets  \{stamp}",
        )
      }
      other => println(other)
    }
  }
}

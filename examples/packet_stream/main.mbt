// Copyright 2026 Mr-Shi123
// SPDX-License-Identifier: Apache-2.0

///|
/// Run with: moon run examples/packet_stream
fn main {
  // On board, build two packets. Only 14 data octets fit per frame, so
  // the second packet's header will be split across a frame boundary.
  let channel = @tm.TmPhysicalChannel::new(frame_length=22)
  let config = @tm.TmFrameConfig::new(channel~)
  let framer = @tm.TmFramer::new(config~, scid=0x123, vcid=1)
  let frames : Array[Bytes] = []
  for sequence_count, user_data in [b"Hello", b"MoonBit CCSDS!"] {
    let header = @packet.PacketPrimaryHeader::new(apid=42, sequence_count~)
    let packet = @packet.build_packet(header~, user_data~)
    frames.append(framer.push_packet(packet[:]))
  }
  frames.append(framer.finish())

  // The ASM precedes every frame. The FECF is already in the frame.
  let wire = @buffer.Buffer::Buffer()
  for frame in frames {
    wire.write_bytesview(@deframer.sync_marker[:])
    wire.write_bytesview(frame[:])
  }
  let stream = wire.to_bytes()
  println("\{frames.length()} frames, \{stream.length()} octets with markers")

  // On the ground, reads may split both the ASM and the transfer frame.
  let acceptor = @tm.FrameAcceptor::new(config~).with_master_channel(
    scid=0x123,
    vcids=[1],
  )
  let pipe = @deframer.TmPipeline::new(
    config=@deframer.DeframerConfig::new(frame_length=channel.frame_length),
    receiver=@tm.TmReceiver::new(acceptor~).with_extraction(),
  )
  for i = 0; i < stream.length(); i = i + 7 {
    for event in pipe.push(stream[i:i + 7]) {
      match event {
        Reception(event=Extraction(event=Packet(packet~), ..), ..) => {
          let text = @utf8.decode(packet.data_field())
          println(
            "APID \{packet.header.apid} sequence \{packet.header.sequence_count}  \{text}",
          )
        }
        _ => ()
      }
    }
  }
  for event in pipe.finish() {
    println(event)
  }
}

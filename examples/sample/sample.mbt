// Copyright 2026 Mr-Shi123
// SPDX-License-Identifier: Apache-2.0

///|
const FRAME_LENGTH : Int32 = 1115

///|
const SCID : Int32 = 0x123

///|
fn frame_config() -> @tm.TmFrameConfig raise @tm.TmFrameError {
  let channel = @tm.TmPhysicalChannel::new(frame_length=FRAME_LENGTH)
  @tm.TmFrameConfig::new(channel~)
}

///|
/// A receiver for both virtual channels of the synthetic downlink.
pub fn pipeline() -> @deframer.TmPipeline raise {
  let acceptor = @tm.FrameAcceptor::new(config=frame_config()).with_master_channel(
    scid=SCID,
    vcids=[0, 1],
  )
  @deframer.TmPipeline::new(
    config=@deframer.DeframerConfig::new(frame_length=FRAME_LENGTH),
    receiver=@tm.TmReceiver::new(acceptor~).with_extraction(),
  )
}

///|
/// The first tick is 2026-01-01 00:00:37 TAI. One tick is 1/8 s.
/// The P-field describes four octets of seconds and two of fractional time.
fn stamp(tick : Int32) -> Bytes raise @timecode.TimecodeError {
  @timecode.CucTime::new(
    layout=@timecode.CucLayout::new(basic_octets=4, fractional_octets=2),
    basic=2145916837UL + (tick / 8).to_uint64(),
    fractional=Bytes::from_array([((tick % 8) << 5).to_byte(), b'\x00']),
  ).encode()
}

///|
fn telemetry(
  apid : Int32,
  seq : Int32,
  tick : Int32,
  data : Bytes,
) -> Bytes raise {
  @packet.build_packet(
    header=@packet.PacketPrimaryHeader::new(
      apid~,
      sequence_count=seq,
      secondary_header_flag=true,
    ),
    secondary_header=stamp(tick),
    user_data=data,
  )
}

///|
/// Builds the five frames of examples/data/sample.tm. Each frame has an ASM,
/// a secondary header recording the start time of its virtual channel, 1099
/// octets of data and an FECF. Each packet carries its own CUC time.
pub fn capture() -> Bytes raise {
  let config = frame_config()
  let vc0 = @tm.TmFramer::new(
    config~,
    scid=SCID,
    vcid=0,
    secondary_header=stamp(0),
  )
  let vc1 = @tm.TmFramer::new(
    config~,
    scid=SCID,
    vcid=1,
    secondary_header=stamp(2),
  )
  let frames : Array[Bytes] = []

  // VC 0 starts a long packet whose last 435 octets will arrive after
  // the idle frame. The two framers share a master count.
  frames.append(
    vc0.push_packet(
      telemetry(42, 0, 0, b"TEMP=21C")[:],
      master_count=frames.length(),
    ),
  )
  let image = Bytes::makei(1500, i => (i % 256).to_byte())
  frames.append(
    vc0.push_packet(telemetry(43, 0, 1, image)[:], master_count=frames.length()),
  )

  // VC 1 fills one frame exactly before the OID frame on VC 0.
  frames.append(
    vc1.push_packet(
      telemetry(100, 0, 2, b"MODE=SCI")[:],
      master_count=frames.length(),
    ),
  )
  let spectrum = Bytes::makei(1065, i => (255 - i % 256).to_byte())
  frames.append(
    vc1.push_packet(
      telemetry(101, 0, 3, spectrum)[:],
      master_count=frames.length(),
    ),
  )
  frames.push(vc0.idle_frame(master_count=frames.length()))

  // Both channels end with complete idle packets.
  frames.append(
    vc1.push_packet(
      telemetry(100, 1, 4, b"MODE=END")[:],
      master_count=frames.length(),
    ),
  )
  frames.append(vc1.finish(master_count=frames.length()))
  frames.append(
    vc0.push_packet(
      telemetry(42, 1, 5, b"TEMP=22C")[:],
      master_count=frames.length(),
    ),
  )
  frames.append(vc0.finish(master_count=frames.length()))

  let wire = @buffer.Buffer::Buffer()
  for frame in frames {
    wire.write_bytesview(@deframer.sync_marker[:])
    wire.write_bytesview(frame[:])
  }
  wire.to_bytes()
}

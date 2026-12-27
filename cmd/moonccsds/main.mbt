// Copyright 2026 Mr-Shi123
// SPDX-License-Identifier: Apache-2.0

///|
async fn main {
  let opts = match cli().parse_outcome(argv=@env.args()[1:]) {
    Help(text) | Version(text) => return println(text)
    Failed(error) => {
      eprintln(error)
      @env.exit(2)
    }
    Parsed(matches) =>
      options(matches) catch {
        err => {
          eprintln("moonccsds: \{err}")
          @env.exit(2)
        }
      }
  }
  let status = run(opts) catch {
    err => {
      eprintln("moonccsds: \{err}")
      1
    }
  }
  if status != 0 {
    @env.exit(status)
  }
}

///|
async fn run(opts : Options) -> Int32 {
  match opts.file {
    None | Some("-") => decode(@stdio.stdin, opts)
    Some(path) => {
      let file = @fs.open(path, mode=ReadOnly)
      defer file.close()
      decode(file, opts)
    }
  }
}

///|
async fn decode(reader : &@io.Reader, opts : Options) -> Int32 {
  let config = @tm.TmFrameConfig::new(channel=opts.channel, strict=true)
  let acceptor = @tm.FrameAcceptor::all_channels(config~)
  let receiver = @tm.TmReceiver::new(acceptor~)
  let pipe = @deframer.TmPipeline::new(
    config=@deframer.DeframerConfig::new(
      frame_length=opts.channel.frame_length,
      has_fecf=opts.channel.has_fecf,
      mode=if opts.raw { Raw } else { Asm },
    ),
    receiver=if opts.command == Frames {
      receiver
    } else {
      receiver.with_extraction(
        options=@packet.PacketOptions::new(max_packet_length=opts.max_length),
      )
    },
  )
  let report = Report::new(opts)
  while reader.read_some(max_len=65536) is Some(chunk) {
    report.input_bytes = report.input_bytes + chunk.length().to_int64()
    for event in pipe.push(chunk[:]) {
      report.handle(event)
    }
  }
  for event in pipe.finish() {
    report.handle(event)
  }
  if report.acquired == 0L && !report.error {
    report.warn("no complete TM frames found")
  }
  if opts.command == Stats {
    opts.print(report.summary(pipe.receiver.stats()))
  }
  if report.error {
    1
  } else {
    0
  }
}

///|
/// Filtering affects output only. Keep the counts and partial packets of
/// every channel intact across interleaved frames.
fn Report::handle(self : Report, event : @deframer.PipelineEvent) -> Unit {
  let opts = self.opts
  // Deframing can skip noise and CRC failures before the first lock.
  // A frame rejected by the receiver still marks the end of that prefix.
  if self.first && event is Reception(offset=Some(offset), ..) {
    self.first = false
    let prefix = offset - (if opts.raw { 0L } else { 4L })
    if prefix > 0L {
      self.skipped = self.skipped + prefix
      self.warn("skipped \{prefix} bytes before first frame")
    }
  }
  match event {
    Deframing(event~) => self.sync_event(event)
    Reception(offset=Some(offset), event=FrameAccepted(frame~)) =>
      if opts.command == Frames &&
        opts.includes_channel(frame.header.scid, frame.header.vcid) {
        opts.print(frame_json(offset, frame, opts.payload))
      }
    Reception(
      offset=Some(offset),
      event=Extraction(scid~, vcid~, event=Packet(packet~)),
    ) =>
      if opts.command == Packets &&
        opts.includes_channel(scid, vcid) &&
        opts.includes_apid(packet.header.apid) {
        let fields = packet_fields(offset, scid, vcid, packet)
        packet_data(opts, packet, fields) catch {
          err =>
            self.warn("frame at \{offset}, APID \{packet.header.apid}: \{err}")
        }
        opts.print(Json::object(fields))
      }
    Reception(event=FrameCount(channel~, event=Gap(lost~, ..)), ..) => {
      self.gap(channel, lost)
      self.warn(event.to_string())
    }
    Reception(event=Extraction(event=IdlePackets(..), ..), ..) => ()
    Reception(event=FrameRejected(..) | Extraction(..) | FrameCount(..), ..) =>
      self.warn(event.to_string())
    _ => ()
  }
}

// Copyright 2026 Mr-Shi123
// SPDX-License-Identifier: Apache-2.0

///|
/// A capture opened by a browser worker. Only a bounded preview is retained.
struct Capture {
  pipeline : @deframer.TmPipeline
  frames : Array[Json]
  packets : Array[Json]
  warnings : Array[String]
  mut packet_count : Int64
  mut crc_failures : Int64
  mut warning_count : Int64
}

///|
const PREVIEW_ROWS : Int32 = 500

///|
/// Open one capture, or return None for an invalid physical channel.
#export_name("begin")
pub fn begin(frame_length : Int32, has_asm : Bool, has_fecf : Bool) -> Capture? {
  let pipeline = open_pipeline(frame_length, has_asm, has_fecf) catch {
    _ => return None
  }
  Some({
    pipeline,
    frames: [],
    packets: [],
    warnings: [],
    packet_count: 0L,
    crc_failures: 0L,
    warning_count: 0L,
  })
}

///|
fn open_pipeline(
  frame_length : Int32,
  has_asm : Bool,
  has_fecf : Bool,
) -> @deframer.TmPipeline raise {
  let channel = @tm.TmPhysicalChannel::new(frame_length~, has_fecf~)
  let acceptor = @tm.FrameAcceptor::all_channels(
    config=@tm.TmFrameConfig::new(channel~, strict=true),
  )
  @deframer.TmPipeline::new(
    config=@deframer.DeframerConfig::new(
      frame_length~,
      has_fecf~,
      mode=if has_asm { Asm } else { Raw },
    ),
    receiver=@tm.TmReceiver::new(acceptor~).with_extraction(),
  )
}

///|
/// Feed a Uint8Array from the local file.
#export_name("push")
pub fn push(capture : Capture, chunk : Bytes) -> Unit {
  capture.record(capture.pipeline.push(chunk[:]))
}

///|
fn Capture::record(
  self : Capture,
  events : Array[@deframer.PipelineEvent],
) -> Unit {
  for item in events {
    match item {
      Reception(offset=Some(offset), event=FrameAccepted(frame~)) =>
        if self.frames.length() < PREVIEW_ROWS {
          let h = frame.header
          self.frames.push({
            "offset": offset.to_double(),
            "scid": h.scid,
            "vcid": h.vcid,
            "mc": h.master_channel_frame_count,
            "vc": h.vc_frame_count,
            "fhp": h.first_header_pointer,
            "length": frame.data_field().length(),
            "kind": if frame.is_oid() {
              "OID"
            } else if h.sync_flag {
              "VCA_SDU"
            } else {
              "空间包"
            },
          })
        }
      Reception(
        offset=Some(offset),
        event=Extraction(scid~, vcid~, event=Packet(packet~)),
      ) => {
        self.packet_count = self.packet_count + 1L
        if self.packets.length() < PREVIEW_ROWS {
          self.packets.push({
            "offset": offset.to_double(),
            "scid": scid,
            "vcid": vcid,
            "apid": packet.header.apid,
            "sequence": packet.header.sequence_count,
            "length": packet.total_length(),
            "preview": @hex.encode(packet.data_field()[:12]),
          })
        }
      }
      Deframing(event=SyncAcquired | Resumed(..) | BitAlignment(..) | Frame(..))
      | Reception(
        event=SecondaryHeader(..)
        | Ocf(..)
        | VcaSdu(..)
        | OidFrame(..)
        | Extraction(event=IdlePackets(..), ..),
        ..
      ) => ()
      _ => {
        if item is Deframing(event=BadCrc(..)) {
          self.crc_failures = self.crc_failures + 1L
        }
        self.warning_count = self.warning_count + 1L
        if self.warnings.length() < 6 {
          self.warnings.push(item.to_string())
        }
      }
    }
  }
}

///|
/// Flush the decoders and return a JSON report for the UI.
#export_name("finish")
pub fn finish(capture : Capture) -> String {
  capture.record(capture.pipeline.finish())
  let stats = capture.pipeline.receiver.stats()
  let mut channels = 0
  for master in stats.master_channels {
    channels = channels + master.virtual_channels.length()
  }
  let report : Json = {
    "frame_count": stats.accepted.to_double(),
    "channels": channels,
    "frames": capture.frames,
    "packets": capture.packets,
    "warnings": capture.warnings,
    "packet_count": capture.packet_count.to_double(),
    "crc_failures": capture.crc_failures.to_double(),
    "warning_count": capture.warning_count.to_double(),
  }
  report.stringify()
}

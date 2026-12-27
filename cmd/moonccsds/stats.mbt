// Copyright 2026 Mr-Shi123
// SPDX-License-Identifier: Apache-2.0

///|
/// The receiver already counts every accepted channel and APID. Only keep
/// information absent from its snapshot here, independent of capture size.
priv struct Report {
  opts : Options
  mut first : Bool
  mut error : Bool
  mut input_bytes : Int64
  mut crc_failures : Int64
  mut acquired : Int64
  mut lost : Int64
  mut resumed : Int64
  mut skipped : Int64
  mut truncated : Int64
  mut master_gaps : Int64
  vc_gaps : Map[(Int32, Int32), Int64]
}

///|
fn Report::new(opts : Options) -> Report {
  {
    opts,
    first: true,
    error: false,
    input_bytes: 0L,
    crc_failures: 0L,
    acquired: 0L,
    lost: 0L,
    resumed: 0L,
    skipped: 0L,
    truncated: 0L,
    master_gaps: 0L,
    vc_gaps: Map::Map([]),
  }
}

///|
fn Report::warn(self : Report, message : String) -> Unit {
  self.error = true
  eprintln("moonccsds: \{message}")
}

///|
fn Report::sync_event(self : Report, event : @deframer.DeframerEvent) -> Unit {
  match event {
    SyncAcquired => {
      self.acquired = self.acquired + 1L
      return
    }
    BadCrc(..) => self.crc_failures = self.crc_failures + 1L
    SyncLost(..) => self.lost = self.lost + 1L
    Resumed(skipped_bytes~, ..) => {
      self.resumed = self.resumed + 1L
      self.skipped = self.skipped + skipped_bytes
    }
    Truncated(..) => self.truncated = self.truncated + 1L
    BitAlignment(..) | Frame(..) => return
  }
  self.warn(event.to_string())
}

///|
fn Report::gap(self : Report, channel : @tm.CountChannel, lost : Int32) -> Unit {
  match channel {
    Master(..) => self.master_gaps = self.master_gaps + lost.to_int64()
    Virtual(scid~, vcid~) => {
      let key = (scid, vcid)
      self.vc_gaps[key] = self.vc_gaps.get_or_default(key, 0L) + lost.to_int64()
    }
  }
}

///|
/// Capture-wide losses come from master counts only. Summing the matching
/// VC gaps or the deframer's estimates as well would count a loss twice.
fn Report::summary(self : Report, stats : @tm.TmStats) -> Json {
  let channels : Array[Json] = []
  let mut frames = 0L
  let mut packets = 0L
  for master in stats.master_channels {
    for vc in master.virtual_channels {
      if !self.opts.includes_channel(master.scid, vc.vcid) {
        continue
      }
      let apids : Array[Json] = []
      let mut count = 0L
      if vc.extraction is Some(extraction) {
        for entry in extraction.apids {
          if self.opts.includes_apid(entry.apid) {
            count = count + entry.packets
            apids.push({
              "apid": Json(entry.apid),
              "packets": integer(entry.packets),
            })
          }
        }
      }
      frames = frames + vc.frames
      packets = packets + count
      let lost = self.vc_gaps.get_or_default((master.scid, vc.vcid), 0L)
      channels.push({
        "scid": Json(master.scid),
        "vcid": Json(vc.vcid),
        "frames": integer(vc.frames),
        "lost_frames": integer(lost),
        "packets": integer(count),
        "apids": Json::array(apids),
      })
    }
  }
  {
    "bytes": integer(self.input_bytes),
    "frames": integer(stats.frames + self.crc_failures),
    "accepted": integer(stats.accepted),
    "rejected": integer(stats.rejected + self.crc_failures),
    "crc_failures": integer(self.crc_failures + stats.crc_failures),
    "lost_frames": integer(self.master_gaps),
    "selected_frames": integer(frames),
    "packets": integer(packets),
    "sync": {
      "acquired": integer(self.acquired),
      "lost": integer(self.lost),
      "resumed": integer(self.resumed),
      "skipped_bytes": integer(self.skipped),
      "truncated": integer(self.truncated),
    },
    "virtual_channels": Json::array(channels),
  }
}

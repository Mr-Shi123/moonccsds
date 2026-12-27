// Copyright 2026 Mr-Shi123
// SPDX-License-Identifier: Apache-2.0

///|
/// Preserve the decimal digits of offsets and counters even beyond 2^53.
/// The default Int64 JSON conversion would produce a quoted string.
fn integer(n : Int64) -> Json {
  Json::number(n.to_double(), repr=n.to_string())
}

///|
fn frame_json(offset : Int64, frame : @tm.TmFrame, payload : Bool) -> Json {
  let h = frame.header
  let fields : Map[String, Json] = {
    "offset": integer(offset),
    "length": Json(frame.length()),
    "version": Json(h.version),
    "scid": Json(h.scid),
    "vcid": Json(h.vcid),
    "master_channel_frame_count": Json(h.master_channel_frame_count),
    "vc_frame_count": Json(h.vc_frame_count),
    "secondary_header_flag": Json(h.secondary_header_flag),
    "secondary_header_length": Json(frame.layout.secondary_header_length),
    "ocf_flag": Json(h.ocf_flag),
    "sync_flag": Json(h.sync_flag),
    "packet_order_flag": Json(h.packet_order_flag),
    "segment_length_id": Json(h.segment_length_id),
    "first_header_pointer": Json(h.first_header_pointer),
    "oid": Json(frame.is_oid()),
    "data_field_length": Json(frame.layout.data_field_length),
    "has_fecf": Json(frame.layout.has_fecf),
  }
  if payload {
    fields["payload"] = Json(@hex.encode(frame.data_field()))
  }
  Json::object(fields)
}

///|
fn packet_fields(
  offset : Int64,
  scid : Int32,
  vcid : Int32,
  packet : @packet.PacketRef,
) -> Map[String, Json] {
  let h = packet.header
  {
    "offset": integer(offset),
    "scid": Json(scid),
    "vcid": Json(vcid),
    "version": Json(h.version),
    "packet_type": Json(h.packet_type.to_string()),
    "secondary_header_flag": Json(h.secondary_header_flag),
    "apid": Json(h.apid),
    "sequence_flags": Json(h.sequence_flags.to_string()),
    "sequence_count": Json(h.sequence_count),
    "data_length": Json(h.data_length),
    "length": Json(packet.total_length()),
  }
}

///|
/// When the mission supplies a length, a timestamp cannot consume even one
/// byte of application data. Otherwise the P-field describes the time code.
fn packet_data(
  opts : Options,
  packet : @packet.PacketRef,
  fields : Map[String, Json],
) -> Unit raise {
  let data = packet.data_field()
  if opts.time is Some(_) {
    fields["time"] = Json::null()
  }
  let start = if packet.header.secondary_header_flag {
    opts.secondary_length
  } else {
    Some(0)
  }
  if start is Some(n) && n > data.length() {
    fail(
      "secondary header of \{n} bytes exceeds data field of \{data.length()} bytes",
    )
  }
  // A known header boundary remains usable even if time decoding fails.
  if opts.payload && (start is Some(_) || opts.time is None) {
    fields["payload"] = Json(@hex.encode(data[start.unwrap_or(0):]))
  }
  if packet.header.secondary_header_flag && opts.time is Some(clock) {
    let header = data[:opts.secondary_length.unwrap_or(data.length())]
    let (text, used) = match clock {
      Cuc => {
        let (cuc, used) = @timecode.CucTime::decode(header)
        (cuc.to_string(), used)
      }
      Cds => {
        let (cds, used) = @timecode.CdsTime::decode(header)
        (cds.to_string(), used)
      }
    }
    fields["time"] = Json(text)
    if opts.payload && start is None {
      fields["payload"] = Json(@hex.encode(data[used:]))
    }
  }
}

///|
fn Options::print(self : Options, record : Json) -> Unit {
  if self.pretty {
    println(record.stringify(indent=2))
  } else {
    println(record.stringify())
  }
}

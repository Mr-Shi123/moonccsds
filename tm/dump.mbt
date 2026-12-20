// Copyright 2026 Mr-Shi123
// SPDX-License-Identifier: Apache-2.0

///|
/// A multi-line description of the frame for debugging and the command-line
/// tool: a heading, the octets in lower-case hexadecimal with eight to a line,
/// then one line per header field, then the data field and the trailer. Lines
/// are separated by newlines and none follows the last line, so
/// `println(frame.dump())` prints it as it is.
pub fn TmFrame::dump(self : TmFrame) -> String {
  let buf = StringBuilder::StringBuilder()
  let kind = if self.is_oid() { "oid frame" } else { "not idle" }
  buf.write_string(
    "tm transfer frame, \{self.length()} octets, \{kind}, \{fecf_text(self)}\n",
  )
  dump_octets(buf, self.bytes)
  buf.write_char('\n')
  buf.write_string(header_lines(self.header).join("\n"))
  let (secondary_start, secondary_end) = self.layout.secondary_header_range()
  if secondary_start != secondary_end {
    buf.write_string(
      "\n  secondary header    \{octets(secondary_end - secondary_start)} at \{secondary_start}, \{secondary_end - secondary_start - 1} octets of data",
    )
  }
  let (data_start, data_end) = self.layout.data_field_range()
  buf.write_string(
    "\n  data field          \{octets(data_end - data_start)} at \{data_start}",
  )
  buf.write_string("\n  ocf                 \{ocf_text(self)}")
  buf.write_string("\n  fecf                \{stored_fecf_text(self)}")
  buf.to_string()
}

///|
/// A multi-line description of the six header octets and their fields, in the
/// same format as `TmFrame::dump`.
pub fn TmFrameHeader::dump(self : TmFrameHeader) -> String {
  let buf = StringBuilder::StringBuilder()
  buf.write_string("tm frame primary header, \{TM_HEADER_LENGTH} octets\n")
  dump_octets(buf, self.encode()[:])
  buf.write_char('\n')
  buf.write_string(header_lines(self).join("\n"))
  buf.to_string()
}

///|
/// The frame error control field of the heading: absent, or its value and
/// whether it holds the CRC of the frame.
fn fecf_text(frame : TmFrame) -> String {
  match frame.layout.fecf_range() {
    None => "no frame error control field"
    Some(_) => {
      let verdict = if frame.check_fecf() { "ok" } else { "WRONG" }
      "frame error control \{stored_fecf_text(frame)}, \{verdict}"
    }
  }
}

///|
/// The frame error control field as the frame carries it.
fn stored_fecf_text(frame : TmFrame) -> String {
  match frame.fecf() {
    None => "absent"
    Some(stored) => "0x\{stored.to_int().to_string(radix=16).pad_start(4, '0')}"
  }
}

///|
/// The operational control field: absent, or its octets and what its first
/// two bits say.
fn ocf_text(frame : TmFrame) -> String {
  match frame.ocf() {
    None => "absent"
    Some(report) => {
      let kind = if report.is_type_2_report { "type-2" } else { "type-1" }
      let sdls = if report.is_sdls_report { ", sdls report" } else { "" }
      "\{hex(report.raw())} (\{kind} report\{sdls})"
    }
  }
}

///|
/// One line per header field, each starting with two spaces.
fn header_lines(header : TmFrameHeader) -> Array[String] {
  let scid = header.scid.to_string(radix=16)
  let pointer = header.first_header_pointer.to_string() + pointer_text(header)
  [
    "  tfvn                \{header.version}",
    "  scid                \{header.scid} (0x\{scid})",
    "  vcid                \{header.vcid}",
    "  ocf flag            \{flag_text(header.ocf_flag)}",
    "  mc frame count      \{header.master_channel_frame_count}",
    "  vc frame count      \{header.vc_frame_count}",
    "  secondary hdr flag  \{flag_text(header.secondary_header_flag)}",
    "  sync flag           \{flag_text(header.sync_flag)}",
    "  packet order flag   \{flag_text(header.packet_order_flag)}",
    "  segment length id   \{header.segment_length_id}",
    "  first header ptr    \{pointer}",
  ]
}

///|
fn pointer_text(header : TmFrameHeader) -> String {
  if header.sync_flag {
    " (undefined for a VCA_SDU)"
  } else if header.first_header_pointer == FHP_NO_START {
    " (no packet starts here)"
  } else if header.first_header_pointer == FHP_OID {
    " (oid frame)"
  } else {
    ""
  }
}

///|
fn octets(count : Int32) -> String {
  if count == 1 {
    "1 octet"
  } else {
    "\{count} octets"
  }
}

///|
fn flag_text(flag : Bool) -> String {
  if flag {
    "set"
  } else {
    "clear"
  }
}

///|
/// Writes `data` in lower-case hexadecimal, indented by two spaces, eight
/// octets to a line, without a newline after the last line.
fn dump_octets(buf : StringBuilder, data : BytesView) -> Unit {
  for i in 0..<data.length() {
    if i % 8 == 0 {
      buf.write_string("  ")
    } else {
      buf.write_char(' ')
    }
    buf.write_string(data[i].to_int().to_string(radix=16).pad_start(2, '0'))
    if i % 8 == 7 && i < data.length() - 1 {
      buf.write_char('\n')
    }
  }
}

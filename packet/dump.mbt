// Copyright 2026 Mr-Shi123
// SPDX-License-Identifier: Apache-2.0

///|
/// A multi-line description of the packet for debugging and the command-line
/// tool: a heading, the octets in lower-case hexadecimal with eight to a line,
/// then one line per header field. Lines are separated by newlines and none
/// follows the last line, so `println(packet.dump())` prints it as it is.
pub fn PacketRef::dump(self : PacketRef) -> String {
  let buf = StringBuilder::StringBuilder()
  let idle_text = if self.is_idle() { "idle" } else { "not idle" }
  buf.write_string(
    "space packet, \{self.total_length()} octets, \{idle_text}\n",
  )
  dump_octets(buf, self.bytes)
  buf.write_char('\n')
  dump_fields(buf, self.header)
  buf.write_string(
    "\n  data field          \{self.data_field().length()} octets",
  )
  buf.to_string()
}

///|
/// A multi-line description of the six header octets and their fields, in the
/// same format as `PacketRef::dump`.
pub fn PacketPrimaryHeader::dump(self : PacketPrimaryHeader) -> String {
  let buf = StringBuilder::StringBuilder()
  buf.write_string("packet primary header, \{PACKET_HEADER_LENGTH} octets\n")
  dump_octets(buf, self.encode()[:])
  buf.write_char('\n')
  dump_fields(buf, self)
  buf.to_string()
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
    buf.write_char(hex_digit(data[i].to_int() >> 4))
    buf.write_char(hex_digit(data[i].to_int() & 0xF))
    if i % 8 == 7 && i < data.length() - 1 {
      buf.write_char('\n')
    }
  }
}

///|
/// Writes one line per header field, without a newline after the last line.
fn dump_fields(buf : StringBuilder, header : PacketPrimaryHeader) -> Unit {
  let secondary = if header.secondary_header_flag {
    "present"
  } else {
    "absent"
  }
  buf.write_string("  version             \{header.version}\n")
  buf.write_string("  packet type         \{header.packet_type}\n")
  buf.write_string("  secondary header    \{secondary}\n")
  buf.write_string(
    "  apid                \{header.apid} (0x\{header.apid.to_string(radix=16)})\n",
  )
  buf.write_string("  sequence flags      \{header.sequence_flags}\n")
  buf.write_string("  sequence count      \{header.sequence_count}\n")
  buf.write_string("  data length         \{header.data_length}\n")
  buf.write_string("  packet length       \{header.total_length()}")
}

///|
/// One hexadecimal digit of `value`, which must be in `0..15`.
fn hex_digit(value : Int32) -> Char {
  if value < 10 {
    (value + 0x30).to_char().unwrap()
  } else {
    (value - 10 + 0x61).to_char().unwrap()
  }
}

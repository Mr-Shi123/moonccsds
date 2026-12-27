// Copyright 2026 Mr-Shi123
// SPDX-License-Identifier: Apache-2.0

///|
/// The managed parameters of packet transfer that parsing and building need
/// (133.0-B-2 section 5.2).
pub(all) struct PacketOptions {
  /// Packet version numbers `parse_packet` accepts. Defaults to `[0]`: version 1
  /// is binary `000` (section 4.1.3.2).
  valid_versions : Array[Int32]
  /// Longest packet accepted, in octets. Defaults to `MAX_PACKET_LENGTH`.
  max_packet_length : Int32
}

///|
/// Sets the version list for parsing and the maximum total packet length,
/// including the six-octet primary header. The version list is shared.
pub fn PacketOptions::new(
  valid_versions~ : Array[Int32] = [0],
  max_packet_length~ : Int32 = MAX_PACKET_LENGTH,
) -> PacketOptions {
  { valid_versions, max_packet_length, }
}

///|
/// A space packet viewed in place: its primary header plus a zero-copy view of
/// the octets it was parsed from. The view stays valid only as long as the
/// buffer it points into; call `to_bytes` for an independent copy.
pub struct PacketRef {
  /// The decoded primary header.
  header : PacketPrimaryHeader
  priv bytes : BytesView
}

///|
/// Total length of the packet in octets.
pub fn PacketRef::total_length(self : PacketRef) -> Int32 {
  self.bytes.length()
}

///|
/// The octets of the whole packet, primary header included.
pub fn PacketRef::as_bytes(self : PacketRef) -> BytesView {
  self.bytes
}

///|
/// A copy of the whole packet that no longer depends on the parsed buffer.
pub fn PacketRef::to_bytes(self : PacketRef) -> Bytes {
  self.bytes.to_owned()
}

///|
/// The packet data field: the secondary header, if any, followed by the user
/// data field (section 4.1.4).
pub fn PacketRef::data_field(self : PacketRef) -> BytesView {
  self.bytes[PACKET_HEADER_LENGTH:]
}

///|
/// The user data field, that is the data field minus the first
/// `secondary_header_len` octets. The layout of the secondary header is
/// mission specific, so its length is not in the packet and must be supplied
/// (section 4.1.4.2.1.4). Returns `None` when the length is negative or longer
/// than the data field.
pub fn PacketRef::user_data(
  self : PacketRef,
  secondary_header_len~ : Int32 = 0,
) -> BytesView? {
  guard secondary_header_len >= 0 &&
    secondary_header_len <= self.data_field().length() else {
    return None
  }
  Some(self.bytes[PACKET_HEADER_LENGTH + secondary_header_len:])
}

///|
/// True for an idle packet (133.0-B-2 section 4.1.3.3.4.4).
/// The TM extractor discards these packets. Parsing alone preserves them.
pub fn PacketRef::is_idle(self : PacketRef) -> Bool {
  self.header.is_idle()
}

///|
/// Lists the packet length, primary header and idle status.
pub impl Show for PacketRef with fn output(self, logger) {
  logger <+
    "space packet of \{self.total_length()} octets: \{self.header} idle=\{self.is_idle()}"
}

///|
/// Parses the space packet that starts at `offset` of `data`.
///
/// Returns the packet and the number of octets it occupies, so the next packet
/// in a stream starts at `offset` plus that count. Nothing is copied: the
/// returned packet is a view into `data`.
pub fn parse_packet(
  data : BytesView,
  offset~ : Int32 = 0,
  options~ : PacketOptions = PacketOptions::new(),
) -> (PacketRef, Int32) raise PacketError {
  let header = PacketPrimaryHeader::decode(data, offset~)
  guard options.valid_versions.contains(header.version) else {
    raise UnsupportedVersion(version=header.version)
  }
  let total = header.total_length()
  guard total <= options.max_packet_length else {
    raise ExceedsMaxPacketLength(length=total, max=options.max_packet_length)
  }
  guard total <= available(data.length(), offset) else {
    raise TooShort(needed=total, available=available(data.length(), offset))
  }
  ({ header, bytes: data[offset:offset + total], }, total)
}

///|
/// Builds a complete space packet from `header`, `secondary_header` and
/// `user_data`.
///
/// The packet data field is the secondary header followed by the user data, and
/// the data length in the result is derived from their combined size; whatever
/// `data_length` `header` carries is replaced. The secondary header flag of
/// `header` must agree with whether a secondary header is passed.
pub fn build_packet(
  header~ : PacketPrimaryHeader,
  secondary_header~ : Bytes = b"",
  user_data~ : Bytes = b"",
  options~ : PacketOptions = PacketOptions::new(),
) -> Bytes raise PacketError {
  let has_secondary = secondary_header.length() > 0
  let data_length = secondary_header.length().to_int64() +
    user_data.length().to_int64()
  guard data_length >= 1L else { raise EmptyDataField }
  if header.apid == APID_IDLE && (header.secondary_header_flag || has_secondary) {
    raise InvalidIdlePacket
  }
  guard header.secondary_header_flag == has_secondary else {
    raise SecondaryHeaderMismatch(
      flag=header.secondary_header_flag,
      supplied=has_secondary,
    )
  }
  // The wire length stores data octets minus one in 16 bits, even if a
  // caller configures a larger limit. Widen before adding the header.
  let requested = PACKET_HEADER_LENGTH.to_int64() + data_length
  let limit = options.max_packet_length.min(MAX_PACKET_LENGTH)
  guard requested <= limit.to_int64() else {
    raise ExceedsMaxPacketLength(
      length=requested.min(0x7fffffffL).to_int(),
      max=limit,
    )
  }
  let total = requested.to_int()
  let buf = FixedArray::make(total, b'\x00')
  copy_into(buf, PACKET_HEADER_LENGTH, secondary_header)
  copy_into(buf, PACKET_HEADER_LENGTH + secondary_header.length(), user_data)
  let with_length = { ..header, data_length: data_length.to_int() - 1, }
  with_length.encode_to(buf)
  Bytes::from_array(buf)
}

///|
fn copy_into(buf : FixedArray[Byte], offset : Int32, src : Bytes) -> Unit {
  for i in 0..<src.length() {
    buf[offset + i] = src[i]
  }
}

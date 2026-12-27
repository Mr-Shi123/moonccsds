// Copyright 2026 Mr-Shi123
// SPDX-License-Identifier: Apache-2.0

///|
/// Telemetry or telecommand packet: the Packet Type (133.0-B-2 section 4.1.3.3.2).
#derive(Eq, Debug)
pub(all) enum PacketType {
  /// `0`: telemetry (or reporting) packet.
  Telemetry
  /// `1`: telecommand (or requesting) packet.
  Telecommand
}

///|
/// Sequence Flags (133.0-B-2 section 4.1.3.4.2). The standard only defines what
/// the values mean; reassembling segmented user data is left to the user.
#derive(Eq, Debug)
pub(all) enum SequenceFlags {
  /// `00`: continuation segment of user data.
  Continuation
  /// `01`: first segment of user data.
  First
  /// `10`: last segment of user data.
  Last
  /// `11`: unsegmented user data.
  Unsegmented
}

///|
/// Decodes the packet type bit. Only 1 selects `Telecommand`.
pub fn PacketType::from_bit(bit : Int32) -> PacketType {
  if bit == 1 {
    Telecommand
  } else {
    Telemetry
  }
}

///|
/// Encodes telemetry as 0 and telecommand as 1.
pub fn PacketType::to_bit(self : PacketType) -> Int32 {
  match self {
    Telemetry => 0
    Telecommand => 1
  }
}

///|
/// Decodes the two sequence flag bits. Values other than 0, 1 and 2
/// select `Unsegmented`.
pub fn SequenceFlags::from_bits(bits : Int32) -> SequenceFlags {
  match bits {
    0 => Continuation
    1 => First
    2 => Last
    _ => Unsegmented
  }
}

///|
/// Returns the two-bit value of the flags before shifting into the header.
pub fn SequenceFlags::to_bits(self : SequenceFlags) -> Int32 {
  match self {
    Continuation => 0
    First => 1
    Last => 2
    Unsegmented => 3
  }
}

///|
/// Writes the lowercase name of the packet type.
pub impl Show for PacketType with fn output(self, logger) {
  logger.write_string(
    match self {
      Telemetry => "telemetry"
      Telecommand => "telecommand"
    },
  )
}

///|
/// Writes the segment position indicated by the sequence flags.
pub impl Show for SequenceFlags with fn output(self, logger) {
  logger.write_string(
    match self {
      Continuation => "continuation"
      First => "first"
      Last => "last"
      Unsegmented => "unsegmented"
    },
  )
}

///|
/// APID of an idle packet, all ones. It is the only reserved APID value (section 4.1.3.3.4.4).
pub const APID_IDLE : Int32 = 0x7FF

///|
/// Largest APID that does not belong to the idle packet.
pub const MAX_APID : Int32 = 0x7FE

///|
/// Modulus of the packet sequence count (section 4.1.3.4.3).
pub const SEQUENCE_COUNT_MODULUS : Int32 = 16384

///|
/// Longest packet data field in octets (section 4.1.2.1).
pub const MAX_PACKET_DATA_LENGTH : Int32 = 65536

///|
/// Longest space packet in octets: primary header plus a full data field (section 4.1.2.2).
pub const MAX_PACKET_LENGTH : Int32 = 65542

///|
/// Length of the packet primary header in octets.
pub const PACKET_HEADER_LENGTH : Int32 = 6

///|
/// The six-octet packet primary header (133.0-B-2 section 4.1.3).
#derive(Eq, Debug)
pub struct PacketPrimaryHeader {
  /// Packet version number, 3 bits. Version 1 is binary `000`.
  version : Int32
  /// Whether this packet carries telemetry or a telecommand.
  packet_type : PacketType
  /// Set when a packet secondary header follows the primary header.
  secondary_header_flag : Bool
  /// Application process identifier, 11 bits. All ones marks an idle packet.
  apid : Int32
  /// Position of this segment within the user data, or `Unsegmented`.
  sequence_flags : SequenceFlags
  /// Packet sequence count, 14 bits. A telecommand packet may carry a packet name here.
  sequence_count : Int32
  /// Number of octets in the packet data field minus one, 16 bits.
  data_length : Int32
}

///|
/// Creates a header and checks that every field fits its bit width. `data_length`
/// is the number of octets in the packet data field, secondary header included,
/// minus one; the value passed here must already follow that rule.
pub fn PacketPrimaryHeader::new(
  apid~ : Int32,
  data_length~ : Int32 = 0,
  sequence_count~ : Int32 = 0,
  packet_type~ : PacketType = Telemetry,
  sequence_flags~ : SequenceFlags = Unsegmented,
  secondary_header_flag~ : Bool = false,
  version~ : Int32 = 0,
) -> PacketPrimaryHeader raise PacketError {
  check_field("version", version, 0, 7)
  check_field("apid", apid, 0, APID_IDLE)
  check_field("sequence_count", sequence_count, 0, SEQUENCE_COUNT_MODULUS - 1)
  check_field("data_length", data_length, 0, MAX_PACKET_DATA_LENGTH - 1)
  {
    version,
    packet_type,
    secondary_header_flag,
    apid,
    sequence_flags,
    sequence_count,
    data_length,
  }
}

///|
/// Total length of the packet in octets: primary header plus data field (section 4.1.2.2).
pub fn PacketPrimaryHeader::total_length(self : PacketPrimaryHeader) -> Int32 {
  PACKET_HEADER_LENGTH + 1 + self.data_length
}

///|
/// True when the APID is all ones, which identifies an idle packet (section 4.1.3.3.4.4).
pub fn PacketPrimaryHeader::is_idle(self : PacketPrimaryHeader) -> Bool {
  self.apid == APID_IDLE
}

///|
/// Decodes the primary header at `offset`. The packet version number is
/// returned as is; callers decide which versions they accept.
pub fn PacketPrimaryHeader::decode(
  data : BytesView,
  offset~ : Int32 = 0,
) -> PacketPrimaryHeader raise PacketError {
  guard offset >= 0 && offset <= data.length() - PACKET_HEADER_LENGTH else {
    raise TooShort(
      needed=PACKET_HEADER_LENGTH,
      available=available(data.length(), offset),
    )
  }
  let b0 = data[offset].to_int()
  let w0 = @moonccsds.read_u16_be(data, offset).unwrap()
  let w1 = @moonccsds.read_u16_be(data, offset + 2).unwrap()
  {
    version: (b0 >> 5) & 7,
    packet_type: PacketType::from_bit((b0 >> 4) & 1),
    secondary_header_flag: ((b0 >> 3) & 1) == 1,
    apid: @moonccsds.bits16(w0, 5, 11),
    sequence_flags: SequenceFlags::from_bits(w1.to_int() >> 14),
    sequence_count: @moonccsds.bits16(w1, 2, 14),
    data_length: (data[offset + 4].to_int() << 8) | data[offset + 5].to_int(),
  }
}

///|
/// Writes the six octets of the header into `buf` at `offset`.
pub fn PacketPrimaryHeader::encode_to(
  self : PacketPrimaryHeader,
  buf : FixedArray[Byte],
  offset~ : Int32 = 0,
) -> Unit raise PacketError {
  guard offset >= 0 && offset <= buf.length() - PACKET_HEADER_LENGTH else {
    raise TooShort(
      needed=PACKET_HEADER_LENGTH,
      available=available(buf.length(), offset),
    )
  }
  let sec = if self.secondary_header_flag { 1 } else { 0 }
  let w0 = (self.version << 13) |
    (PacketType::to_bit(self.packet_type) << 12) |
    (sec << 11) |
    self.apid
  let w1 = (SequenceFlags::to_bits(self.sequence_flags) << 14) |
    self.sequence_count
  buf[offset] = (w0 >> 8).to_byte()
  buf[offset + 1] = w0.to_byte()
  buf[offset + 2] = (w1 >> 8).to_byte()
  buf[offset + 3] = w1.to_byte()
  buf[offset + 4] = (self.data_length >> 8).to_byte()
  buf[offset + 5] = self.data_length.to_byte()
}

///|
/// Returns the six octets of the header.
pub fn PacketPrimaryHeader::encode(self : PacketPrimaryHeader) -> Bytes {
  let buf = FixedArray::make(PACKET_HEADER_LENGTH, b'\x00')
  self.encode_to(buf) catch {
    _ => abort("unreachable: the buffer holds the whole header")
  }
  Bytes::from_array(buf)
}

///|
/// Lists the primary header fields together with the total packet length.
pub impl Show for PacketPrimaryHeader with fn output(self, logger) {
  logger <+
    "pvn=\{self.version} type=\{self.packet_type} secondary_header=\{self.secondary_header_flag} apid=\{self.apid} flags=\{self.sequence_flags} sequence_count=\{self.sequence_count} data_length=\{self.data_length} total=\{self.total_length()}"
}

///|
fn check_field(
  field : String,
  value : Int32,
  min : Int32,
  max : Int32,
) -> Unit raise PacketError {
  if value < min || value > max {
    raise FieldOutOfRange(field~, value~, min~, max~)
  }
}

///|
/// Octets from `offset` to the end of a buffer of `length` octets. A non-positive
/// `offset` reports the whole buffer, an offset past the end reports nothing.
fn available(length : Int32, offset : Int32) -> Int32 {
  if offset <= 0 {
    length
  } else if offset >= length {
    0
  } else {
    length - offset
  }
}

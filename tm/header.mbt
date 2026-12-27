// Copyright 2026 Mr-Shi123
// SPDX-License-Identifier: Apache-2.0

///|
/// Length of the TM transfer frame primary header in octets (132.0-B-3
/// section 4.1.2).
pub const TM_HEADER_LENGTH : Int32 = 6

///|
/// Length of the operational control field in octets (section 4.1.5.1).
pub const OCF_LENGTH : Int32 = 4

///|
/// Length of the frame error control field in octets (section 4.1.6.1.1).
pub const FECF_LENGTH : Int32 = 2

///|
/// The transfer frame version number of a TM transfer frame, binary `00`
/// (section 4.1.2.2.2). No other version is defined.
pub const TM_FRAME_VERSION : Int32 = 0

///|
/// Largest spacecraft identifier, 10 bits (section 4.1.2.2.3).
pub const MAX_SCID : Int32 = 0x3FF

///|
/// Largest virtual channel identifier, 3 bits (section 4.1.2.3).
pub const MAX_VCID : Int32 = 7

///|
/// First Header Pointer of a frame in whose data field no packet starts: all
/// ones (section 4.1.2.7.6.4).
pub const FHP_NO_START : Int32 = 0x7FF

///|
/// First Header Pointer of an OID frame, whose data field holds idle data
/// only: all ones but the last (section 4.1.2.7.6.5).
pub const FHP_OID : Int32 = 0x7FE

///|
/// The segment length identifier of a frame that carries packets or idle
/// data: binary `11` (section 4.1.2.7.5).
pub const SEGMENT_LENGTH_ID_NO_SEGMENTS : Int32 = 3

///|
/// The six-octet transfer frame primary header (132.0-B-3 section 4.1.2).
#derive(Eq, Debug)
pub struct TmFrameHeader {
  /// Transfer frame version number, 2 bits. Binary `00` for the transfer
  /// frames this standard defines.
  version : Int32
  /// Spacecraft identifier, 10 bits.
  scid : Int32
  /// Virtual channel identifier, 3 bits.
  vcid : Int32
  /// Set when an operational control field follows the data field
  /// (section 4.1.2.4).
  ocf_flag : Bool
  /// Master channel frame count, modulo 256 (section 4.1.2.5).
  master_channel_frame_count : Int32
  /// Virtual channel frame count, modulo 256 (section 4.1.2.6).
  vc_frame_count : Int32
  /// Set when a transfer frame secondary header follows the primary header
  /// (section 4.1.2.7.2).
  secondary_header_flag : Bool
  /// Set when the data field holds a VCA_SDU; clear when it holds packets or
  /// idle data (section 4.1.2.7.3).
  sync_flag : Bool
  /// Packet order flag. It is reserved as `0` for packets or idle data, and
  /// undefined for a VCA_SDU (section 4.1.2.7.4).
  packet_order_flag : Bool
  /// Segment length identifier, 2 bits. It is binary `11` for packets or
  /// idle data, and undefined for a VCA_SDU (section 4.1.2.7.5).
  segment_length_id : Int32
  /// First header pointer, 11 bits (section 4.1.2.7.6).
  first_header_pointer : Int32
}

///|
/// Creates a header and checks that every field fits its bit width.
pub fn TmFrameHeader::new(
  scid~ : Int32,
  vcid~ : Int32 = 0,
  first_header_pointer~ : Int32 = 0,
  master_channel_frame_count~ : Int32 = 0,
  vc_frame_count~ : Int32 = 0,
  ocf_flag~ : Bool = false,
  secondary_header_flag~ : Bool = false,
  sync_flag~ : Bool = false,
  packet_order_flag~ : Bool = false,
  segment_length_id~ : Int32 = SEGMENT_LENGTH_ID_NO_SEGMENTS,
  version~ : Int32 = TM_FRAME_VERSION,
) -> TmFrameHeader raise TmFrameError {
  check_field("version", version, 0, 3)
  check_field("scid", scid, 0, MAX_SCID)
  check_field("vcid", vcid, 0, MAX_VCID)
  check_field("master_channel_frame_count", master_channel_frame_count, 0, 255)
  check_field("vc_frame_count", vc_frame_count, 0, 255)
  check_field("segment_length_id", segment_length_id, 0, 3)
  check_field("first_header_pointer", first_header_pointer, 0, FHP_NO_START)
  {
    version,
    scid,
    vcid,
    ocf_flag,
    master_channel_frame_count,
    vc_frame_count,
    secondary_header_flag,
    sync_flag,
    packet_order_flag,
    segment_length_id,
    first_header_pointer,
  }
}

///|
/// True for an OID frame, whose first header pointer is all ones but the
/// last and whose data field therefore holds idle data only
/// (section 4.1.2.7.6.5).
pub fn TmFrameHeader::is_oid(self : TmFrameHeader) -> Bool {
  !self.sync_flag && self.first_header_pointer == FHP_OID
}

///|
/// The bits of the data field status whose value is not the one the standard
/// fixes for a frame that carries packets or idle data: the packet order
/// flag, and the segment length identifier. A frame that carries a VCA_SDU
/// leaves both undefined, so nothing is reported for it.
///
/// The receiving procedures of the standard do not reject a frame for these
/// bits; they are reported so that the receiver can decide.
pub fn TmFrameHeader::flag_faults(self : TmFrameHeader) -> Array[FlagFault] {
  let faults : Array[FlagFault] = []
  if !self.sync_flag {
    if self.packet_order_flag {
      faults.push(PacketOrderFlag)
    }
    if self.segment_length_id != SEGMENT_LENGTH_ID_NO_SEGMENTS {
      faults.push(SegmentLengthId(value=self.segment_length_id))
    }
  }
  faults
}

///|
/// Decodes the primary header at `offset`. The transfer frame version number
/// is returned as is; `TmFrame::parse` checks it.
pub fn TmFrameHeader::decode(
  data : BytesView,
  offset~ : Int32 = 0,
) -> TmFrameHeader raise TmFrameError {
  guard offset >= 0 && offset <= data.length() - TM_HEADER_LENGTH else {
    raise TooShort(
      needed=TM_HEADER_LENGTH,
      available=available(data.length(), offset),
    )
  }
  let w0 = @moonccsds.read_u16_be(data, offset).unwrap()
  let w1 = @moonccsds.read_u16_be(data, offset + 2).unwrap()
  let w2 = @moonccsds.read_u16_be(data, offset + 4).unwrap()
  {
    version: @moonccsds.bits16(w0, 0, 2),
    scid: @moonccsds.bits16(w0, 2, 10),
    vcid: @moonccsds.bits16(w0, 12, 3),
    ocf_flag: @moonccsds.bits16(w0, 15, 1) == 1,
    master_channel_frame_count: w1.to_int() >> 8,
    vc_frame_count: w1.to_int() & 0xFF,
    secondary_header_flag: @moonccsds.bits16(w2, 0, 1) == 1,
    sync_flag: @moonccsds.bits16(w2, 1, 1) == 1,
    packet_order_flag: @moonccsds.bits16(w2, 2, 1) == 1,
    segment_length_id: @moonccsds.bits16(w2, 3, 2),
    first_header_pointer: @moonccsds.bits16(w2, 5, 11),
  }
}

///|
/// Writes the six octets of the header into `buf` at `offset`.
pub fn TmFrameHeader::encode_to(
  self : TmFrameHeader,
  buf : FixedArray[Byte],
  offset~ : Int32 = 0,
) -> Unit raise TmFrameError {
  guard offset >= 0 && offset <= buf.length() - TM_HEADER_LENGTH else {
    raise TooShort(
      needed=TM_HEADER_LENGTH,
      available=available(buf.length(), offset),
    )
  }
  let w0 = (self.version << 14) |
    (self.scid << 4) |
    (self.vcid << 1) |
    bit(self.ocf_flag)
  let w1 = (self.master_channel_frame_count << 8) | self.vc_frame_count
  let w2 = (bit(self.secondary_header_flag) << 15) |
    (bit(self.sync_flag) << 14) |
    (bit(self.packet_order_flag) << 13) |
    (self.segment_length_id << 11) |
    self.first_header_pointer
  buf[offset] = (w0 >> 8).to_byte()
  buf[offset + 1] = w0.to_byte()
  buf[offset + 2] = (w1 >> 8).to_byte()
  buf[offset + 3] = w1.to_byte()
  buf[offset + 4] = (w2 >> 8).to_byte()
  buf[offset + 5] = w2.to_byte()
}

///|
/// The six octets of the header.
pub fn TmFrameHeader::encode(self : TmFrameHeader) -> Bytes {
  let buf = FixedArray::make(TM_HEADER_LENGTH, b'\x00')
  self.encode_to(buf) catch {
    _ => abort("unreachable: the buffer holds the whole header")
  }
  Bytes::from_array(buf)
}

///|
/// Lists the header values including both frame counts and the pointer.
pub impl Show for TmFrameHeader with fn output(self, logger) {
  logger <+
    "tfvn=\{self.version} scid=\{self.scid} vcid=\{self.vcid} ocf=\{self.ocf_flag} mc_count=\{self.master_channel_frame_count} vc_count=\{self.vc_frame_count} secondary_header=\{self.secondary_header_flag} sync=\{self.sync_flag} packet_order=\{self.packet_order_flag} segment_length_id=\{self.segment_length_id} fhp=\{self.first_header_pointer}"
}

///|
fn bit(flag : Bool) -> Int32 {
  if flag {
    1
  } else {
    0
  }
}

///|
fn check_field(
  field : String,
  value : Int32,
  min : Int32,
  max : Int32,
) -> Unit raise TmFrameError {
  if value < min || value > max {
    raise FieldOutOfRange(field~, value~, min~, max~)
  }
}

///|
/// Octets from `offset` to the end of a buffer of `length` octets. A
/// non-positive `offset` reports the whole buffer, an offset past the end
/// reports nothing.
fn available(length : Int32, offset : Int32) -> Int32 {
  if offset <= 0 {
    length
  } else if offset >= length {
    0
  } else {
    length - offset
  }
}

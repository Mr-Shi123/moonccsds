// Copyright 2026 Mr-Shi123
// SPDX-License-Identifier: Apache-2.0

///|
/// The transfer frame secondary header of a frame, viewed in place
/// (132.0-B-3 section 4.1.3): its identification octet and its data field.
pub struct TmSecondaryHeader {
  /// Version number, binary `00`: the only version the standard defines.
  version : Int32
  priv bytes : BytesView
}

///|
/// Decodes the secondary header that starts at `offset`: an identification
/// octet that gives the version and the total length minus one, then the data
/// field. The version has to be `00` and the length field 1 to 63, since the
/// data field holds at least one octet (sections 4.1.3.2.2, 4.1.3.2.3 and
/// 4.1.3.3.3).
pub fn TmSecondaryHeader::decode(
  data : BytesView,
  offset~ : Int32 = 0,
) -> TmSecondaryHeader raise TmFrameError {
  let identification = octet(data, offset~)
  let version = identification >> 6
  guard version == TM_SECONDARY_HEADER_VERSION else {
    raise InvalidSecondaryHeader(fault=Version(value=version))
  }
  let data_length = identification & 0x3F
  guard data_length > 0 else { raise InvalidSecondaryHeader(fault=NoData) }
  let total = 1 + data_length
  guard offset <= data.length() - total else {
    raise TooShort(needed=total, available=available(data.length(), offset))
  }
  { version, bytes: data[offset:offset + total], }
}

///|
/// Total length of the secondary header in octets, the identification octet
/// included.
pub fn TmSecondaryHeader::length(self : TmSecondaryHeader) -> Int32 {
  self.bytes.length()
}

///|
/// The data field of the secondary header.
pub fn TmSecondaryHeader::data_field(self : TmSecondaryHeader) -> BytesView {
  self.bytes[1:]
}

///|
/// The octets of the whole secondary header.
pub fn TmSecondaryHeader::as_bytes(self : TmSecondaryHeader) -> BytesView {
  self.bytes
}

///|
/// Writes the total length, version and hexadecimal data field.
pub impl Show for TmSecondaryHeader with fn output(self, logger) {
  logger <+
    "secondary header of \{self.length()} octets, version \{self.version}, data field \{hex(self.data_field())}"
}

///|
/// The version number of the transfer frame secondary header (section 4.1.3.2.2.2).
const TM_SECONDARY_HEADER_VERSION : Int32 = 0

///|
/// The operational control field of a frame, viewed in place (132.0-B-3
/// section 4.1.5). The standard defines its first two bits; what the rest
/// holds depends on the type of report.
pub struct OcfReport {
  /// Bit 0: `true` for a Type-2 Report, `false` for a Type-1 Report, which
  /// holds a Communications Link Control Word (section 4.1.5.4).
  is_type_2_report : Bool
  /// Bit 1. In a Type-2 Report it is set when the report is an SDLS Frame
  /// Security Report (section 4.1.5.5); in a Type-1 Report the bit belongs to
  /// the control word and this says nothing.
  is_sdls_report : Bool
  priv bytes : BytesView
}

///|
/// Reads the operational control field that starts at `offset`.
pub fn OcfReport::decode(
  data : BytesView,
  offset~ : Int32 = 0,
) -> OcfReport raise TmFrameError {
  guard offset >= 0 && offset <= data.length() - OCF_LENGTH else {
    raise TooShort(
      needed=OCF_LENGTH,
      available=available(data.length(), offset),
    )
  }
  OcfReport::view(data[offset:offset + OCF_LENGTH])
}

///|
/// The four octets of the field as they came.
pub fn OcfReport::raw(self : OcfReport) -> BytesView {
  self.bytes
}

///|
/// Views the four octets of a field.
fn OcfReport::view(bytes : BytesView) -> OcfReport {
  let first = bytes[0].to_int()
  {
    is_type_2_report: first >> 7 == 1,
    is_sdls_report: ((first >> 6) & 1) == 1,
    bytes,
  }
}

///|
/// Displays the report type, SDLS flag and raw control field in hex.
pub impl Show for OcfReport with fn output(self, logger) {
  let kind = if self.is_type_2_report { "type-2" } else { "type-1" }
  logger <+
    "operational control field, \{kind} report, sdls=\{self.is_sdls_report}, raw \{hex(self.bytes)}"
}

///|
/// A TM transfer frame viewed in place (132.0-B-3 section 4.1.1): its primary
/// header, the lengths of its fields, and a zero-copy view of the octets it
/// was parsed from. The view stays valid only as long as the buffer it points
/// into; call `to_bytes` for an independent copy.
pub struct TmFrame {
  /// The decoded primary header.
  header : TmFrameHeader
  /// How long the fields of this frame are.
  layout : FrameLayout
  priv bytes : BytesView
}

///|
/// Parses the frame that starts at `offset` of `data`.
///
/// The frame is as long as the physical channel of `config` says. Its frame
/// error control field, if the channel has one, has to hold the CRC of the
/// frame; then the version, the secondary header, and the flags are checked
/// against the standard and against the settings of the frame's virtual
/// channel. Nothing is copied: the returned frame is a view into `data`.
pub fn TmFrame::parse(
  data : BytesView,
  offset~ : Int32 = 0,
  config~ : TmFrameConfig,
) -> TmFrame raise TmFrameError {
  let (header, bytes) = TmFrame::receive(data, offset~, channel=config.channel)
  TmFrame::decommute(bytes, header~, config~)
}

///|
/// What the All Frames Reception Function and the Master Channel
/// Demultiplexing Function look at (132.0-B-3 sections 4.3.7 and 4.3.6): the
/// frame is there in one piece, its frame error control field holds the CRC of
/// the frame, and its transfer frame version number is the one this standard
/// defines. Gives the primary header and the octets of the frame.
fn TmFrame::receive(
  data : BytesView,
  offset~ : Int32,
  channel~ : TmPhysicalChannel,
) -> (TmFrameHeader, BytesView) raise TmFrameError {
  let frame_length = channel.frame_length
  guard offset >= 0 && offset <= data.length() - frame_length else {
    raise TooShort(
      needed=frame_length,
      available=available(data.length(), offset),
    )
  }
  let bytes = data[offset:offset + frame_length]
  let header = TmFrameHeader::decode(bytes)
  if channel.has_fecf {
    check_frame_error_control(bytes)
  }
  guard header.version == TM_FRAME_VERSION else {
    raise BadVersion(version=header.version)
  }
  (header, bytes)
}

///|
/// What the Virtual Channel Reception Function does with a frame (section
/// 4.3.3): reads its secondary header and checks that the flags agree with the
/// managed parameters of its virtual channel. `config` has to be that of the
/// frame's master channel, on the channel the frame was received on.
fn TmFrame::decommute(
  bytes : BytesView,
  header~ : TmFrameHeader,
  config~ : TmFrameConfig,
) -> TmFrame raise TmFrameError {
  let secondary_header_length = if header.secondary_header_flag {
    TmSecondaryHeader::decode(bytes, offset=TM_HEADER_LENGTH).length()
  } else {
    0
  }
  let layout = config.resolve(header~, secondary_header_length~)
  if config.strict {
    for fault in header.flag_faults() {
      raise InconsistentFlags(fault~)
    }
  }
  { header, layout, bytes, }
}

///|
/// Length of the frame in octets.
pub fn TmFrame::length(self : TmFrame) -> Int32 {
  self.bytes.length()
}

///|
/// The octets of the whole frame, headers and trailer included.
pub fn TmFrame::as_bytes(self : TmFrame) -> BytesView {
  self.bytes
}

///|
/// A copy of the whole frame that no longer depends on the parsed buffer.
pub fn TmFrame::to_bytes(self : TmFrame) -> Bytes {
  self.bytes.to_owned()
}

///|
/// True for an OID frame, whose data field holds idle data only
/// (section 4.1.2.7.6.5).
pub fn TmFrame::is_oid(self : TmFrame) -> Bool {
  self.header.is_oid()
}

///|
/// The secondary header, or `None` when the frame has none.
pub fn TmFrame::secondary_header(self : TmFrame) -> TmSecondaryHeader? {
  let (start, end) = self.layout.secondary_header_range()
  if start == end {
    None
  } else {
    Some({ version: TM_SECONDARY_HEADER_VERSION, bytes: self.bytes[start:end], })
  }
}

///|
/// The data field (section 4.1.4).
pub fn TmFrame::data_field(self : TmFrame) -> BytesView {
  let (start, end) = self.layout.data_field_range()
  self.bytes[start:end]
}

///|
/// The operational control field (section 4.1.5), or `None` when the frame has
/// none.
pub fn TmFrame::ocf(self : TmFrame) -> OcfReport? {
  match self.layout.ocf_range() {
    None => None
    Some((start, _)) =>
      Some(OcfReport::view(self.bytes[start:start + OCF_LENGTH]))
  }
}

///|
/// The frame error control field as the frame carries it (section 4.1.6), or
/// `None` when the channel has none.
pub fn TmFrame::fecf(self : TmFrame) -> UInt16? {
  match self.layout.fecf_range() {
    None => None
    Some((start, _)) =>
      Some(
        (self.bytes[start].to_uint16() << 8) | self.bytes[start + 1].to_uint16(),
      )
  }
}

///|
/// True when the frame error control field holds the CRC of the frame, or
/// when the channel has no such field. The CRC is taken over the whole frame
/// with its field, which comes out as zero when the field is right
/// (section 4.1.6.3).
pub fn TmFrame::check_fecf(self : TmFrame) -> Bool {
  match self.layout.fecf_range() {
    None => true
    Some(_) => @crc.crc16_ccsds(self.bytes) == 0
  }
}

///|
/// Shows the header and lengths of the frame and its data field.
pub impl Show for TmFrame with fn output(self, logger) {
  logger <+
    "tm transfer frame of \{self.length()} octets: \{self.header} data field \{self.data_field().length()} octets"
}

///|
/// Compares the frame error control field with the CRC of the frame without
/// it (section 4.1.6.2).
fn check_frame_error_control(bytes : BytesView) -> Unit raise TmFrameError {
  let end = bytes.length() - FECF_LENGTH
  let computed = @crc.crc16_ccsds(bytes[:end])
  let expected = (bytes[end].to_uint16() << 8) | bytes[end + 1].to_uint16()
  guard computed == expected else { raise CrcMismatch(expected~, computed~) }
}

///|
/// The octet at `offset`.
fn octet(data : BytesView, offset~ : Int32) -> Int32 raise TmFrameError {
  guard offset >= 0 && offset < data.length() else {
    raise TooShort(needed=1, available=available(data.length(), offset))
  }
  data[offset].to_int()
}

///|
/// The octets in lower-case hexadecimal, two digits each.
fn hex(bytes : BytesView) -> String {
  let buf = StringBuilder::StringBuilder()
  for byte in bytes {
    buf.write_string(byte.to_int().to_string(radix=16).pad_start(2, '0'))
  }
  buf.to_string()
}

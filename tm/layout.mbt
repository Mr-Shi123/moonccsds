// Copyright 2026 Mr-Shi123
// SPDX-License-Identifier: Apache-2.0

///|
/// Longest transfer frame `TmPhysicalChannel::new` accepts unless it is told
/// otherwise, in octets. The TM Synchronization and Channel Coding standard
/// fixes the frame length at no more than 2048 octets; 132.0-B-3 itself only
/// asks for a constant length (section 4.1.1.2).
pub const MAX_FRAME_LENGTH : Int32 = 2048

///|
/// Shortest transfer frame secondary header in octets: the identification
/// octet and one octet of data (section 4.1.3.1.3).
pub const MIN_SECONDARY_HEADER_LENGTH : Int32 = 2

///|
/// Longest transfer frame secondary header in octets (section 4.1.3.1.3).
pub const MAX_SECONDARY_HEADER_LENGTH : Int32 = 64

///|
/// Whether every frame of a channel carries a secondary header or an
/// operational control field: fixed by management, or signalled by each
/// frame.
#derive(Eq, Debug)
pub(all) enum FieldPresence {
  /// Management does not fix it; the flag in the frame decides.
  Unspecified
  /// Every frame of the channel carries the field.
  Present
  /// No frame of the channel carries the field.
  Absent
}

///|
/// Describes the managed presence rule for a frame field.
pub impl Show for FieldPresence with fn output(self, logger) {
  logger.write_string(
    match self {
      Unspecified => "as signalled"
      Present => "present"
      Absent => "absent"
    },
  )
}

///|
/// The managed parameters of a physical channel that parsing a frame needs
/// (132.0-B-3 section 5.1, table 5-1).
#derive(Eq, Debug)
pub struct TmPhysicalChannel {
  /// The constant length of every transfer frame on the channel, in octets.
  frame_length : Int32
  /// Whether every frame ends with a frame error control field.
  has_fecf : Bool
}

///|
/// Creates the parameters of a channel whose frames are `frame_length` octets
/// long. A frame holds at least the primary header, one octet of data and,
/// when `has_fecf`, the frame error control field; `max_frame_length` caps the
/// length from above.
pub fn TmPhysicalChannel::new(
  frame_length~ : Int32,
  has_fecf~ : Bool = true,
  max_frame_length~ : Int32 = MAX_FRAME_LENGTH,
) -> TmPhysicalChannel raise TmFrameError {
  let min = TM_HEADER_LENGTH + 1 + (if has_fecf { FECF_LENGTH } else { 0 })
  guard frame_length >= min && frame_length <= max_frame_length else {
    raise InvalidFrameLength(length=frame_length, min~, max=max_frame_length)
  }
  { frame_length, has_fecf, }
}

///|
/// Writes the fixed frame length and whether a frame carries an FECF.
pub impl Show for TmPhysicalChannel with fn output(self, logger) {
  let fecf = if self.has_fecf { "present" } else { "absent" }
  logger <+ "frames of \{self.frame_length} octets, frame error control \{fecf}"
}

///|
/// The managed parameters of a virtual channel that parsing a frame needs
/// (132.0-B-3 section 5.3, table 5-3): whether its frames carry a transfer
/// frame secondary header and an operational control field, and how long the
/// secondary header is.
///
/// A secondary header or an operational control field may be associated with
/// the master channel instead; its settings then apply to every virtual
/// channel of that master channel.
#derive(Eq, Debug)
pub struct TmVcSettings {
  /// Presence rule for the transfer frame secondary header.
  secondary_header : FieldPresence
  /// Total length of the secondary header in octets when management fixes it,
  /// which the length field of every frame has to confirm; `None` to take the
  /// length from each frame.
  secondary_header_length : Int32?
  /// Presence rule for the four-octet operational control field.
  ocf : FieldPresence
}

///|
/// Creates the settings of a virtual channel.
pub fn TmVcSettings::new(
  secondary_header~ : FieldPresence = Unspecified,
  secondary_header_length? : Int32,
  ocf~ : FieldPresence = Unspecified,
) -> TmVcSettings raise TmFrameError {
  match secondary_header_length {
    Some(length) =>
      check_field(
        "secondary_header_length",
        length,
        MIN_SECONDARY_HEADER_LENGTH,
        MAX_SECONDARY_HEADER_LENGTH,
      )
    None => ()
  }
  { secondary_header, secondary_header_length, ocf, }
}

///|
/// Lists the secondary header and operational control field settings.
pub impl Show for TmVcSettings with fn output(self, logger) {
  let length = match self.secondary_header_length {
    Some(length) => ", \{length} octets"
    None => ", length as signalled"
  }
  logger <+
    "secondary header \{self.secondary_header}\{length}, operational control field \{self.ocf}"
}

///|
/// The managed parameters that parsing the frames of a master channel needs
/// (132.0-B-3 section 5): the physical channel, the settings of its virtual
/// channels, and whether parsing is strict about reserved bits.
#derive(Eq, Debug)
pub struct TmFrameConfig {
  /// The physical channel the frames arrive on.
  channel : TmPhysicalChannel
  /// When set, `TmFrame::parse` refuses a frame whose packet order flag or
  /// segment length identifier does not have the value the standard fixes
  /// (`TmFrameHeader::flag_faults`). The receiving procedures of the standard
  /// do not ask for that, so it is off by default.
  strict : Bool
  priv virtual_channels : Array[TmVcSettings]
}

///|
/// Creates the parameters of a master channel. `settings` apply to every one
/// of its virtual channels; `with_vc` replaces them for a single one. Without
/// `settings`, every field is taken as each frame signals it.
pub fn TmFrameConfig::new(
  channel~ : TmPhysicalChannel,
  settings? : TmVcSettings,
  strict~ : Bool = false,
) -> TmFrameConfig raise TmFrameError {
  let settings = match settings {
    Some(settings) => settings
    None => TmVcSettings::new()
  }
  { channel, strict, virtual_channels: Array::make(MAX_VCID + 1, settings), }
}

///|
/// The same parameters with those of virtual channel `vcid` replaced by
/// `settings`.
pub fn TmFrameConfig::with_vc(
  self : TmFrameConfig,
  vcid~ : Int32,
  settings~ : TmVcSettings,
) -> TmFrameConfig raise TmFrameError {
  check_field("vcid", vcid, 0, MAX_VCID)
  let virtual_channels = self.virtual_channels.copy()
  virtual_channels[vcid] = settings
  { ..self, virtual_channels, }
}

///|
/// The settings that apply to the frames of virtual channel `vcid`.
pub fn TmFrameConfig::settings_for(
  self : TmFrameConfig,
  vcid : Int32,
) -> TmVcSettings raise TmFrameError {
  check_field("vcid", vcid, 0, MAX_VCID)
  self.virtual_channels[vcid]
}

///|
/// Works out where the fields of a frame with this header lie, given the total
/// length of its secondary header, which is 0 when the frame has none. The
/// flags have to agree with the settings of the frame's virtual channel, and a
/// data field has to remain.
pub fn TmFrameConfig::resolve(
  self : TmFrameConfig,
  header~ : TmFrameHeader,
  secondary_header_length~ : Int32,
) -> FrameLayout raise TmFrameError {
  let settings = self.virtual_channels[header.vcid]
  if settings.secondary_header == Present && !header.secondary_header_flag {
    raise InconsistentSecondaryHeader(fault=Presence(flag=false, expected=true))
  }
  if settings.secondary_header == Absent && header.secondary_header_flag {
    raise InconsistentSecondaryHeader(fault=Presence(flag=true, expected=false))
  }
  match settings.secondary_header_length {
    Some(configured) =>
      if header.secondary_header_flag && secondary_header_length != configured {
        raise InconsistentSecondaryHeader(
          fault=Length(value=secondary_header_length, configured~),
        )
      }
    None => ()
  }
  if settings.ocf == Present && !header.ocf_flag {
    raise InconsistentFlags(fault=OcfPresence(flag=false, configured=true))
  }
  if settings.ocf == Absent && header.ocf_flag {
    raise InconsistentFlags(fault=OcfPresence(flag=true, configured=false))
  }
  let has_ocf = header.ocf_flag
  let has_fecf = self.channel.has_fecf
  let data_field_length = self.channel.frame_length -
    TM_HEADER_LENGTH -
    secondary_header_length -
    (if has_ocf { OCF_LENGTH } else { 0 }) -
    (if has_fecf { FECF_LENGTH } else { 0 })
  guard data_field_length >= 1 else {
    raise DataFieldTooSmall(
      secondary_header_length~,
      frame_length=self.channel.frame_length,
    )
  }
  { secondary_header_length, data_field_length, has_ocf, has_fecf, }
}

///|
/// The lengths of the fields of a frame, once its header and the managed
/// parameters agree (132.0-B-3 section 4.1.1.1). The ranges below count octets
/// from the first octet of the frame; the primary header is always 0 to 6.
#derive(Eq, Debug)
pub(all) struct FrameLayout {
  /// Octets of the transfer frame secondary header, its identification octet
  /// included; 0 when the frame has none.
  secondary_header_length : Int32
  /// Octets of the data field, at least one.
  data_field_length : Int32
  /// Whether the frame carries an operational control field.
  has_ocf : Bool
  /// Whether the frame carries a frame error control field.
  has_fecf : Bool
}

///|
/// Total length of the frame in octets.
pub fn FrameLayout::frame_length(self : FrameLayout) -> Int32 {
  TM_HEADER_LENGTH +
  self.secondary_header_length +
  self.data_field_length +
  (if self.has_ocf { OCF_LENGTH } else { 0 }) +
  (if self.has_fecf { FECF_LENGTH } else { 0 })
}

///|
/// Start and end of the secondary header, the end excluded; equal when the
/// frame has none.
pub fn FrameLayout::secondary_header_range(
  self : FrameLayout,
) -> (Int32, Int32) {
  (TM_HEADER_LENGTH, TM_HEADER_LENGTH + self.secondary_header_length)
}

///|
/// Start and end of the data field, the end excluded.
pub fn FrameLayout::data_field_range(self : FrameLayout) -> (Int32, Int32) {
  let (_, end) = self.secondary_header_range()
  (end, end + self.data_field_length)
}

///|
/// Start and end of the operational control field, the end excluded, or
/// `None`.
pub fn FrameLayout::ocf_range(self : FrameLayout) -> (Int32, Int32)? {
  if self.has_ocf {
    let (_, end) = self.data_field_range()
    Some((end, end + OCF_LENGTH))
  } else {
    None
  }
}

///|
/// Start and end of the frame error control field, the end excluded, or
/// `None`.
pub fn FrameLayout::fecf_range(self : FrameLayout) -> (Int32, Int32)? {
  if self.has_fecf {
    let end = self.frame_length()
    Some((end - FECF_LENGTH, end))
  } else {
    None
  }
}

///|
/// Reports the total frame size and the lengths and presence of its fields.
pub impl Show for FrameLayout with fn output(self, logger) {
  logger <+
    "frame of \{self.frame_length()} octets: secondary header \{self.secondary_header_length}, data field \{self.data_field_length}, operational control field \{self.has_ocf}, frame error control \{self.has_fecf}"
}

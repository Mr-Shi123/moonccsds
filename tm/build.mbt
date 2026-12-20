// Copyright 2026 Mr-Shi123
// SPDX-License-Identifier: Apache-2.0

///|
/// Builds one transfer frame of the length the physical channel of `config`
/// fixes (132.0-B-3 section 4.1.1.1).
///
/// The frame is the primary header `header`, the secondary header
/// `secondary_header` when its flag is set, the data field `data_field`, the
/// operational control field `ocf` when its flag is set, and, when the channel
/// has one, the frame error control field. `secondary_header` is passed
/// without its identification octet, which is written here; it holds one to 63
/// octets. `data_field` has to be exactly as long as the frame leaves room
/// for, which `TmFrameConfig::resolve` works out.
pub fn build_tm_frame(
  header~ : TmFrameHeader,
  data_field~ : Bytes,
  config~ : TmFrameConfig,
  secondary_header~ : Bytes = b"",
  ocf~ : Bytes = b"",
) -> Bytes raise TmFrameError {
  let has_secondary_header = secondary_header.length() > 0
  guard header.secondary_header_flag == has_secondary_header else {
    raise InconsistentSecondaryHeader(
      fault=Presence(
        flag=header.secondary_header_flag,
        expected=has_secondary_header,
      ),
    )
  }
  if has_secondary_header {
    check_field(
      "secondary header data field",
      secondary_header.length(),
      MIN_SECONDARY_HEADER_LENGTH - 1,
      MAX_SECONDARY_HEADER_LENGTH - 1,
    )
  }
  guard ocf.length() == 0 || ocf.length() == OCF_LENGTH else {
    raise FieldOutOfRange(
      field="ocf",
      value=ocf.length(),
      min=OCF_LENGTH,
      max=OCF_LENGTH,
    )
  }
  guard header.ocf_flag == (ocf.length() > 0) else {
    raise InconsistentFlags(
      fault=OcfPresence(flag=header.ocf_flag, configured=ocf.length() > 0),
    )
  }
  let secondary_header_length = if has_secondary_header {
    1 + secondary_header.length()
  } else {
    0
  }
  let layout = config.resolve(header~, secondary_header_length~)
  guard data_field.length() == layout.data_field_length else {
    raise DataFieldLengthMismatch(
      expected=layout.data_field_length,
      got=data_field.length(),
    )
  }
  let identification = if has_secondary_header {
    // The version, then the total length minus one, which is the number of
    // data octets (section 4.1.3.2).
    Bytes::from_array([
      ((TM_SECONDARY_HEADER_VERSION << 6) | secondary_header.length()).to_byte(),
    ])
  } else {
    b""
  }
  let body = header.encode() +
    identification +
    secondary_header +
    data_field +
    ocf
  if layout.has_fecf {
    @crc.append_fecf(body)
  } else {
    body
  }
}

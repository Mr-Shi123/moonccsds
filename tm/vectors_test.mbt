// Copyright 2026 Mr-Shi123
// SPDX-License-Identifier: Apache-2.0

///|
/// The primary header 12 32 10 20 18 00, which is version 0, spacecraft 0x123,
/// // virtual channel 1, no OCF, frame counts 0x10 and 0x20, no secondary
/// // header, packets, the reserved bits as fixed and a first header pointer of
/// // 0, followed by three octets of data. For a channel without a frame error
/// // control field.
let plain_body : Bytes = b"\x12\x32\x10\x20\x18\x00\x01\x02\x03"

///|
/// The same frame with its frame error control field.
let plain : Bytes = b"\x12\x32\x10\x20\x18\x00\x01\x02\x03\x21\xA4"

///|
/// The secondary header flag is set: a secondary header of six octets, of
/// // which five are data. The OCF flag is set too. Without the frame error
/// // control field.
let full_body : Bytes = b"\x12\x33\x10\x20\x98\x00\x05\x11\x22\x33\x44\x55\x61\x62\x63\x01\x20\x00\x00"

///|
/// The same frame with its frame error control field: a secondary header,
/// // three octets of data, a Type-1 Report in the operational control field.
let full : Bytes = b"\x12\x33\x10\x20\x98\x00\x05\x11\x22\x33\x44\x55\x61\x62\x63\x01\x20\x00\x00\xB7\x7C"

///|
/// A secondary header of two octets, one octet of data.
let short_secondary : Bytes = b"\x12\x32\x10\x20\x98\x00\x01\x61\x62\x21\x8A"

///|
/// A secondary header of 64 octets, which leaves one octet of data.
let long_secondary : Bytes = b"\x12\x32\x10\x20\x98\x00\x3F\x01\x02\x03\x04\x05\x06\x07\x08\x09\x0A\x0B\x0C\x0D\x0E\x0F\x10\x11\x12\x13\x14\x15\x16\x17\x18\x19\x1A\x1B\x1C\x1D\x1E\x1F\x20\x21\x22\x23\x24\x25\x26\x27\x28\x29\x2A\x2B\x2C\x2D\x2E\x2F\x30\x31\x32\x33\x34\x35\x36\x37\x38\x39\x3A\x3B\x3C\x3D\x3E\x3F\x62\xF6\xF8"

///|
/// A secondary header whose length field is 0.
let no_data : Bytes = b"\x12\x32\x10\x20\x98\x00\x00\x61\x97\xA9"

///|
/// The same, with three octets after the identification octet.
let no_data_longer : Bytes = b"\x12\x32\x10\x20\x98\x00\x00\x61\x62\x63\x94\x32"

///|
/// A secondary header of version 01.
let version_1 : Bytes = b"\x12\x32\x10\x20\x98\x00\x45\x61\x62\x63\x64\xEF\x20"

///|
/// A secondary header of version 11.
let version_3 : Bytes = b"\x12\x32\x10\x20\x98\x00\xC5\x61\x62\x63\x64\xCD\xF0"

///|
/// The transfer frame version number is 01.
let tfvn_1 : Bytes = b"\x52\x32\x10\x20\x18\x00\x01\x02\x03\x7E\x7D"

///|
/// The secondary header asks for six octets; the frame ends after four.
let truncated_secondary : Bytes = b"\x12\x32\x10\x20\x98\x00\x05\x11\x16\xCB"

///|
/// The packet order flag is set.
let order_flag : Bytes = b"\x12\x32\x10\x20\x38\x00\x61\x21\x0D"

///|
/// The segment length identifier is 01.
let segment_length_1 : Bytes = b"\x12\x32\x10\x20\x08\x00\x61\xE4\xA8"

///|
/// The packet order flag is set and the identifier is 01.
let both_faults : Bytes = b"\x12\x32\x10\x20\x28\x00\x61\x62\x6E"

///|
/// The secondary header asks for 64 octets; the frame ends after three.
let truncated_long_secondary : Bytes = b"\x12\x32\x10\x20\x98\x00\x3F\x27\xAA"

///|
/// The same, with the OCF flag set.
let truncated_long_secondary_ocf : Bytes = b"\x12\x33\x10\x20\x98\x00\x3F\x62\x0A"

///|
/// A secondary header of 64 octets that fills a frame of 72 octets: nothing
/// // is left for the data field.
let no_data_field : Bytes = b"\x12\x32\x10\x20\x98\x00\x3F\x01\x02\x03\x04\x05\x06\x07\x08\x09\x0A\x0B\x0C\x0D\x0E\x0F\x10\x11\x12\x13\x14\x15\x16\x17\x18\x19\x1A\x1B\x1C\x1D\x1E\x1F\x20\x21\x22\x23\x24\x25\x26\x27\x28\x29\x2A\x2B\x2C\x2D\x2E\x2F\x30\x31\x32\x33\x34\x35\x36\x37\x38\x39\x3A\x3B\x3C\x3D\x3E\x3F\x95\x69"

///|
/// The same in a frame of 76 octets, with an operational control field.
let no_data_field_ocf : Bytes = b"\x12\x33\x10\x20\x98\x00\x3F\x01\x02\x03\x04\x05\x06\x07\x08\x09\x0A\x0B\x0C\x0D\x0E\x0F\x10\x11\x12\x13\x14\x15\x16\x17\x18\x19\x1A\x1B\x1C\x1D\x1E\x1F\x20\x21\x22\x23\x24\x25\x26\x27\x28\x29\x2A\x2B\x2C\x2D\x2E\x2F\x30\x31\x32\x33\x34\x35\x36\x37\x38\x39\x3A\x3B\x3C\x3D\x3E\x3F\x01\x20\x00\x00\x0B\x72"

///|
/// A Type-2 Report that is an SDLS Frame Security Report.
let sdls_report : Bytes = b"\x12\x33\x10\x20\x18\x00\x61\xC0\xFF\x00\x01\x6E\xFE"

///|
/// A Type-2 Report that is not an SDLS report.
let project_report : Bytes = b"\x12\x33\x10\x20\x18\x00\x61\x80\xFF\x00\x01\x00\x62"

///|
/// The synchronization flag is set: the frame carries a VCA_SDU.
let vca_sdu : Bytes = b"\x12\x32\x10\x20\x70\x7F\x61\x62\x63\x50\x29"

///|
/// An OID frame: the first header pointer is 11111111110 and the data field
/// // is the start of the pseudo-random sequence of annex D.
let oid : Bytes = b"\x12\x32\x10\x20\x1F\xFE\xFF\xFF\xFF\xFF\x6D\xB6\xD8\x61\x45\x1F\x11\xF9\xF3"

///|
/// An OID frame of one octet of data that is not the sequence.
let small_oid : Bytes = b"\x12\x32\x10\x20\x1F\xFE\x61\x12\x95"

///|
/// A secondary header of two octets and an OCF, on a channel configured with
/// // six octets of secondary header.
let other_length : Bytes = b"\x12\x33\x10\x20\x98\x00\x01\x61\x62\x63\x64\x65\x66\x67\x68\x69\x6A\x80\x00\x00\x00\x0E\x0B"

///|
/// A secondary header of six octets and fifteen octets of data, no OCF: on a
/// // channel configured with an OCF.
let no_ocf : Bytes = b"\x12\x32\x10\x20\x98\x00\x05\x11\x22\x33\x44\x55\x61\x62\x63\x64\x65\x66\x67\x68\x69\x6A\x6B\x6C\x6D\x6E\x6F\x5A\xA9"

///|
/// The plain frame with one bit of its third data octet flipped: the field
/// // still says 21 A4.
let flipped : Bytes = b"\x12\x32\x10\x20\x18\x00\x01\x02\x83\x21\xA4"

///|
/// The plain frame on virtual channel 0.
let other_vcid : Bytes = b"\x12\x30\x10\x20\x18\x00\x01\x02\x03\xAE\x02"

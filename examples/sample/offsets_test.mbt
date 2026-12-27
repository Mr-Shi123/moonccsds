// Copyright 2026 Mr-Shi123
// SPDX-License-Identifier: Apache-2.0

///|
/// Every byte-oriented entry point should refuse an invalid offset before
/// indexing. Test both extremes because adding a header size can overflow.
test "parsers reject extreme offsets before reading a header" {
  let bytes = @sample.capture()
  let channel = @tm.TmPhysicalChannel::new(frame_length=1115)
  let config = @tm.TmFrameConfig::new(channel~)
  let acceptor = @tm.FrameAcceptor::all_channels(config~)
  for offset in [-2147483648, -1, bytes.length(), 2147483647] {
    rejects_offset(() => {
      ignore(@packet.PacketPrimaryHeader::decode(bytes[:], offset~))
    })
    rejects_offset(() => ignore(@packet.parse_packet(bytes[:], offset~)))
    rejects_offset(() => ignore(@tm.TmFrameHeader::decode(bytes[:], offset~)))
    rejects_offset(() => ignore(@tm.TmFrame::parse(bytes[:], offset~, config~)))
    rejects_offset(() => {
      ignore(@tm.TmSecondaryHeader::decode(bytes[:], offset~))
    })
    rejects_offset(() => ignore(@tm.OcfReport::decode(bytes[:], offset~)))
    rejects_offset(() => ignore(acceptor.accept(bytes[:], offset~)))
    rejects_offset(() => ignore(@timecode.CdsTime::decode(bytes[:], offset~)))
    rejects_offset(() => ignore(@timecode.CucTime::decode(bytes[:], offset~)))
    rejects_offset(() => ignore(@timecode.CcsTime::decode(bytes[:], offset~)))
  }
}

///|
fn rejects_offset(parse : () -> Unit raise) -> Unit raise {
  try parse() catch {
    @packet.PacketError::TooShort(..)
    | @tm.TmFrameError::TooShort(..)
    | @timecode.TimecodeError::TooShort(..) => ()
    err => fail("unexpected offset error: \{err}")
  } noraise {
    _ => fail("accepted an invalid offset")
  }
}

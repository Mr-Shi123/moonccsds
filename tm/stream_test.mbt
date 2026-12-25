// Copyright 2026 Mr-Shi123
// SPDX-License-Identifier: Apache-2.0

///|
/// The channel of the hand-computed frame `full`: frames of 21 octets with a
/// frame error control field.
fn full_channel() -> @tm.TmFrameConfig raise @tm.TmFrameError {
  frame_config(21)
}

///|
/// An acceptor that knows spacecraft 0x123 on virtual channels 0, 1 and 3,
/// and takes every field as each frame signals it.
fn known_acceptor() -> @tm.FrameAcceptor raise @tm.TmFrameError {
  @tm.FrameAcceptor::new(config=full_channel()).with_master_channel(
    scid=0x123,
    vcids=[0, 1, 3],
  )
}

///|
/// `a`, `b`, `c`, …, each once around, then again.
fn pattern(count : Int32) -> Bytes {
  Bytes::from_array(Array::makei(count, fn(i) { (0x61 + i % 26).to_byte() }))
}

///|
/// A frame of the channel of `full`, built by the library: spacecraft `scid`,
/// virtual channel `vcid`, the frame counts `master_count` and `vc_count`, a
/// secondary header of `secondary` octets of data and an operational control
/// field when asked for, and as many octets of data as the frame leaves room
/// for. The octets of each part are `pattern`.
fn frame(
  vcid~ : Int32,
  master_count~ : Int32,
  vc_count~ : Int32,
  secondary~ : Int32 = 0,
  ocf~ : Bool = false,
  sync~ : Bool = false,
  fhp~ : Int32 = 0,
  scid~ : Int32 = 0x123,
  version~ : Int32 = 0,
) -> Bytes raise @tm.TmFrameError {
  let header = @tm.TmFrameHeader::new(
    scid~,
    vcid~,
    first_header_pointer=fhp,
    master_channel_frame_count=master_count,
    vc_frame_count=vc_count,
    ocf_flag=ocf,
    secondary_header_flag=secondary > 0,
    sync_flag=sync,
    version~,
  )
  let data_length = 21 -
    6 -
    (if secondary > 0 { 1 + secondary } else { 0 }) -
    (if ocf { 4 } else { 0 }) -
    2
  @tm.build_tm_frame(
    header~,
    data_field=pattern(data_length),
    config=full_channel(),
    secondary_header=pattern(secondary),
    ocf=if ocf { b"\x01\x20\x00\x00" } else { b"" },
  )
}

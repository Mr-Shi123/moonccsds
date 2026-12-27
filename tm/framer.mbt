// Copyright 2026 Mr-Shi123
// SPDX-License-Identifier: Apache-2.0

///|
/// Builds the transfer frames of one virtual channel that carries packets, as
/// the sending end does (132.0-B-3 sections 4.2.2 and 4.2.3).
///
/// The packets given are concatenated without a gap and cut into data fields
/// of the length the frame leaves for them, so a packet may start and end
/// anywhere in a frame. The first header pointer of each frame says where in
/// its data field the first packet starts, or that no packet does. A frame is
/// built once its data field is full.
///
/// `finish` pads the final frame with idle packets containing the `fill`
/// octet. When fewer than seven octets remain, it moves a packet to the
/// next frame if possible. Otherwise the simulation ends partway through
/// an idle packet. A continuous sender would carry the rest into the next
/// frame (section 4.2.2.5). `idle_frame` can insert an OID frame even in
/// the middle of a packet, leaving the frame in progress untouched.
///
/// The frames are for tests and for simulating a sender. Their virtual channel
/// frame count advances by one per frame; so does the master channel frame
/// count, unless each call supplies its own `master_count`. A per-call
/// override is taken modulo 256 and leaves the internal master count alone.
pub struct TmFramer {
  /// The physical channel and the settings of the virtual channels.
  config : TmFrameConfig
  /// The spacecraft the frames are from.
  scid : Int32
  /// The virtual channel the frames belong to.
  vcid : Int32
  /// The octet the idle packets hold that fill out the last frame of a stream.
  fill : Byte
  priv layout : FrameLayout
  /// The data field of the transfer frame secondary header, which every frame
  /// carries when it is not empty.
  priv secondary_header : Bytes
  /// The operational control field, which every frame carries when it is not
  /// empty.
  priv ocf : Bytes
  /// The data field of the frame being built.
  priv frame : FixedArray[Byte]
  /// Octets of it that hold packet data.
  priv mut filled : Int32
  /// Where in it the packets that start in it begin, in order; none when it
  /// only holds the end of a packet that began in the frame before.
  priv starts : Array[Int32]
  /// The virtual channel frame count of the next frame.
  priv mut frame_count : Int32
  /// The master channel frame count of the next frame, for calls that do not
  /// say where it stands.
  priv mut master_count : Int32
  priv oid : OidSequence
  priv mut built : Int64
}

///|
/// Creates a framer for virtual channel `vcid` of spacecraft `scid`, on the
/// physical channel of `config` and with the settings `config` gives that
/// virtual channel.
///
/// Every frame carries `secondary_header` as the data field of its transfer
/// frame secondary header, and `ocf` as its operational control field, when
/// they are not empty; what the settings of the virtual channel ask for has to
/// be passed. `fill` is the octet the idle packets hold that fill out the last
/// frame of a stream. The first frame carries the frame counts `frame_count`
/// and `master_count`. What does not fit together is reported here, and not
/// when the first frame is built. Even with a custom physical channel, the
/// data field must fit in 2046 octets so every packet start is representable.
pub fn TmFramer::new(
  config~ : TmFrameConfig,
  scid~ : Int32,
  vcid~ : Int32,
  fill~ : Byte = b'\x00',
  secondary_header~ : Bytes = b"",
  ocf~ : Bytes = b"",
  frame_count~ : Int32 = 0,
  master_count~ : Int32 = 0,
) -> TmFramer raise TmFrameError {
  check_field("scid", scid, 0, MAX_SCID)
  check_field("vcid", vcid, 0, MAX_VCID)
  check_field("frame_count", frame_count, 0, 255)
  check_field("master_count", master_count, 0, 255)
  let has_secondary_header = secondary_header.length() > 0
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
  let header = TmFrameHeader::new(
    scid~,
    vcid~,
    first_header_pointer=FHP_OID,
    master_channel_frame_count=master_count,
    vc_frame_count=frame_count,
    ocf_flag=ocf.length() > 0,
    secondary_header_flag=has_secondary_header,
  )
  let secondary_header_length = if has_secondary_header {
    1 + secondary_header.length()
  } else {
    0
  }
  let layout = config.resolve(header~, secondary_header_length~)
  // The two highest first header pointers are reserved. A data field of
  // FHP_OID octets has FHP_OID - 1 as its last possible packet start.
  check_field("data_field_length", layout.data_field_length, 1, FHP_OID)
  // A frame built here and thrown away, so that what is wrong with these
  // parameters is reported now.
  ignore(
    build_tm_frame(
      header~,
      data_field=Bytes::make(layout.data_field_length, fill),
      config~,
      secondary_header~,
      ocf~,
    ),
  )
  {
    config,
    scid,
    vcid,
    fill,
    layout,
    secondary_header,
    ocf,
    frame: FixedArray::make(layout.data_field_length, b'\x00'),
    filled: 0,
    starts: [],
    frame_count,
    master_count,
    oid: OidSequence::new(),
    built: 0L,
  }
}

///|
/// Adds `packet` to the stream and gives the frames that are now complete,
/// which is none until a data field is filled.
///
/// `packet` is a space packet as `@packet.parse_packet` accepts it; anything
/// else would put the receiver on the wrong track, so it is refused. When
/// `master_count` is given, the frames built carry it and the counts that
/// follow, which serves a master channel whose frames come from several
/// framers; otherwise the framer counts on from where it stopped.
pub fn TmFramer::push_packet(
  self : TmFramer,
  packet : BytesView,
  master_count? : Int32,
) -> Array[Bytes] raise @packet.PacketError {
  let (_, length) = @packet.parse_packet(packet)
  let (frames, count) = self.place(
    packet,
    length,
    first_count=master_count.unwrap_or(self.master_count),
  )
  if master_count is None {
    self.master_count = count
  }
  frames
}

///|
/// Ends the stream: the frame in progress is filled out with idle packets and
/// built, and gives the frames that takes. There is none when no frame is in
/// progress. The framer is empty afterwards and may be used for another
/// stream.
pub fn TmFramer::finish(self : TmFramer, master_count? : Int32) -> Array[Bytes] {
  let (frames, count) = self.end(
    first_count=master_count.unwrap_or(self.master_count),
  )
  if master_count is None {
    self.master_count = count
  }
  frames
}

///|
/// Builds an OID frame, whose data field holds idle data only
/// (section 4.1.4.6), and gives it. The frame in progress is left as it is, so
/// an OID frame may come in the middle of a packet (section 4.1.4.6.3).
pub fn TmFramer::idle_frame(self : TmFramer, master_count? : Int32) -> Bytes {
  let count = master_count.unwrap_or(self.master_count)
  let frame = self.cut(
    data=self.oid.take(self.frame.length()),
    fhp=FHP_OID,
    master_count=count,
  )
  if master_count is None {
    self.master_count = following(count)
  }
  frame
}

///|
/// The virtual channel frame count the next frame carries.
pub fn TmFramer::frame_count(self : TmFramer) -> Int32 {
  self.frame_count
}

///|
/// The master channel frame count the next frame carries when a call does not
/// say where it stands.
pub fn TmFramer::master_count(self : TmFramer) -> Int32 {
  self.master_count
}

///|
/// Octets of the frame being built that hold packet data.
pub fn TmFramer::pending_octets(self : TmFramer) -> Int32 {
  self.filled
}

///|
/// Frames built so far.
pub fn TmFramer::built(self : TmFramer) -> Int64 {
  self.built
}

///|
/// Puts the `length` octets of a packet at `packet` into the frames, building
/// the frame in progress whenever it is full. The frames built carry
/// `first_count` and the master channel frame counts that follow. Gives them
/// and the count that follows them.
fn TmFramer::place(
  self : TmFramer,
  packet : BytesView,
  length : Int32,
  first_count~ : Int32,
) -> (Array[Bytes], Int32) {
  let frames : Array[Bytes] = []
  let capacity = self.frame.length()
  let mut count = first_count
  let mut position = 0
  // The packet begins where the frame in progress ends, and a frame in
  // progress always ends at a packet boundary between the calls.
  self.starts.push(self.filled)
  while position < length {
    let take = (length - position).min(capacity - self.filled)
    self.frame.blit_from_bytesview(
      self.filled,
      packet[position:position + take],
    )
    self.filled = self.filled + take
    position = position + take
    if self.filled == capacity {
      frames.push(
        self.cut(
          data=Bytes::from_array(self.frame),
          fhp=self.first_start(),
          master_count=count,
        ),
      )
      count = following(count)
      self.filled = 0
      self.starts.clear()
    }
  }
  (frames, count)
}

///|
/// Ends the stream with the frames whose first carries `first_count`. Gives
/// them and the master channel frame count that follows them.
fn TmFramer::end(
  self : TmFramer,
  first_count~ : Int32,
) -> (Array[Bytes], Int32) {
  let frames : Array[Bytes] = []
  if self.filled == 0 {
    return (frames, first_count)
  }
  let capacity = self.frame.length()
  let mut count = first_count
  // Less than an idle packet is left: the packets that start in the frame
  // cannot be followed by one, so they go to the frame after it.
  let later : Array[Bytes] = []
  while capacity - self.filled < @packet.PACKET_HEADER_LENGTH + 1 &&
        self.starts.length() > 0 {
    let from = self.starts[self.starts.length() - 1]
    if from == 0 {
      // The packet is alone in the frame: in the frame after it would be
      // just the same.
      break
    }
    ignore(self.starts.pop())
    let octets : Array[Byte] = []
    for i in from..<self.filled {
      octets.push(self.frame[i])
    }
    later.insert(0, Bytes::from_array(octets))
    self.filled = from
  }
  // The idle packets start where the packet data ends.
  let padding = self.filled
  let mut remaining = capacity - self.filled
  while remaining > 0 {
    // One idle packet fills what is left; the last may be cut short.
    let idle = idle_packet(
      if remaining >= @packet.PACKET_HEADER_LENGTH + 1 {
        remaining
      } else {
        @packet.PACKET_HEADER_LENGTH + 1
      },
      self.fill,
    )
    let take = remaining.min(idle.length())
    self.frame.blit_from_bytes(self.filled, idle, 0, take)
    self.filled = self.filled + take
    remaining = remaining - take
  }
  frames.push(
    self.cut(
      data=Bytes::from_array(self.frame),
      fhp=if self.starts.length() == 0 { padding } else { self.first_start() },
      master_count=count,
    ),
  )
  count = following(count)
  self.filled = 0
  self.starts.clear()
  for packet in later {
    let (built, next) = self.place(
      packet[:],
      packet.length(),
      first_count=count,
    )
    count = next
    frames.append(built)
  }
  let (rest, next) = self.end(first_count=count)
  frames.append(rest)
  (frames, next)
}

///|
/// Where in the frame in progress the first packet starts, or all ones when
/// no packet starts in it.
fn TmFramer::first_start(self : TmFramer) -> Int32 {
  if self.starts.length() == 0 {
    FHP_NO_START
  } else {
    self.starts[0]
  }
}

///|
/// Builds a frame whose data field is `data`, which has to be as long as the
/// frame leaves room for.
fn TmFramer::cut(
  self : TmFramer,
  data~ : Bytes,
  fhp~ : Int32,
  master_count~ : Int32,
) -> Bytes {
  let header = TmFrameHeader::new(
    scid=self.scid,
    vcid=self.vcid,
    first_header_pointer=fhp,
    master_channel_frame_count=master_count & 0xFF,
    vc_frame_count=self.frame_count,
    ocf_flag=self.ocf.length() > 0,
    secondary_header_flag=self.secondary_header.length() > 0,
  ) catch {
    _ =>
      abort(
        "unreachable: the parameters were checked when the framer was created",
      )
  }
  let frame = build_tm_frame(
    header~,
    data_field=data,
    config=self.config,
    secondary_header=self.secondary_header,
    ocf=self.ocf,
  ) catch {
    _ =>
      abort(
        "unreachable: a frame of these parameters was built when the framer was created",
      )
  }
  self.frame_count = following(self.frame_count)
  self.built = self.built + 1L
  frame
}

///|
/// The frame count that follows `count` (section 4.1.2.6).
fn following(count : Int32) -> Int32 {
  (count + 1) & 0xFF
}

///|
/// An idle packet of `length` octets: a primary header with the APID of all
/// ones (133.0-B-2 section 4.1.3.3.4.4), then `length` minus six octets of
/// idle data. The pattern of idle data is the mission's (section 4.1.4.3.4).
fn idle_packet(length : Int32, fill : Byte) -> Bytes {
  let data_length = length - @packet.PACKET_HEADER_LENGTH
  let header = @packet.PacketPrimaryHeader::new(
    apid=@packet.APID_IDLE,
    data_length=data_length - 1,
  ) catch {
    _ => abort("unreachable: an idle packet of at least seven octets")
  }
  header.encode() + Bytes::make(data_length, fill)
}

///|
/// Reports the channel, layout, queued octets and completed frames.
pub impl Show for TmFramer with fn output(self, logger) {
  logger <+
    "framer for virtual channel \{self.vcid} of spacecraft \{self.scid}: \{self.layout}, \{self.pending_octets()} octets waiting, \{self.built} frames built"
}

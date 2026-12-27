// Copyright 2026 Mr-Shi123
// SPDX-License-Identifier: Apache-2.0

///|
/// Which frame count an event is about.
#derive(Eq, Debug)
pub(all) enum CountChannel {
  /// The master channel frame count of spacecraft `scid`, which advances with
  /// every frame of that spacecraft.
  Master(scid~ : Int32)
  /// The virtual channel frame count of virtual channel `vcid` of spacecraft
  /// `scid`, which advances with every frame of that virtual channel.
  Virtual(scid~ : Int32, vcid~ : Int32)
}

///|
/// What a `TmReceiver` makes of one frame it was given.
///
/// A frame that is handed on gives `FrameCount` events for the frame counts
/// that did not advance by one, then `FrameAccepted`, then what else the frame
/// carries: its secondary header, its operational control field, and whether it
/// holds idle data or a VCA_SDU. When packets are extracted, each frame that
/// carries packets gives an `Extraction` event for every packet it yields and
/// for everything else the extractor makes of it. A frame that is refused gives
/// `FrameRejected` and nothing else. The octets an event refers to are those of
/// the buffer the frame was given in; they stay valid only as long as the
/// buffer is left alone.
pub(all) enum TmEvent {
  /// A frame the acceptor handed on. The events that follow belong to it.
  FrameAccepted(frame~ : TmFrame)
  /// A frame the acceptor refused, and why. The frame is dropped.
  FrameRejected(reason~ : TmFrameError)
  /// A frame count did not advance by one: frames are missing, or one came
  /// late or twice, or the sender started its counter again.
  FrameCount(channel~ : CountChannel, event~ : FrameCountEvent)
  /// The data field of the secondary header of a frame handed on.
  SecondaryHeader(scid~ : Int32, vcid~ : Int32, data~ : BytesView)
  /// The operational control field of a frame handed on.
  Ocf(scid~ : Int32, vcid~ : Int32, report~ : OcfReport)
  /// A frame handed on that carries idle data only (section 4.1.4.6).
  OidFrame(scid~ : Int32, vcid~ : Int32)
  /// The data field of a frame handed on whose synchronization flag is set,
  /// so that it carries a VCA_SDU and no packets (section 4.1.2.7.3).
  VcaSdu(scid~ : Int32, vcid~ : Int32, data~ : BytesView)
  /// What the extractor of virtual channel `vcid` of spacecraft `scid` made of
  /// the data field of a frame handed on: a packet, or why octets were skipped
  /// or a packet given up.
  Extraction(scid~ : Int32, vcid~ : Int32, event~ : ExtractEvent)
}

///|
/// The frame count of one channel, with what was counted.
priv struct ChannelCount {
  channel : CountChannel
  tracker : FrameCountTracker
  /// Frames reported to this count.
  mut frames : Int64
  /// The first and the last count reported; -1 before the first frame.
  mut first_count : Int32
  mut last_count : Int32
}

///|
priv struct MasterChannelState {
  scid : Int32
  master : ChannelCount
  /// One for every virtual channel identifier. Only those the acceptor knows
  /// are ever reported to.
  virtual_channels : Array[ChannelCount]
}

///|
priv struct Totals {
  mut frames : Int64
  mut octets : Int64
  mut accepted : Int64
  mut rejected : Int64
  mut crc_failures : Int64
}

///|
/// Takes the frames of a physical channel one by one, as they come out of a
/// deframer, and tells what became of each (132.0-B-3 section 4.3).
///
/// Every frame is given to a `FrameAcceptor`. A frame that is refused is
/// reported and dropped. For a frame that is handed on, the two frame counts
/// are checked, one for its master channel and one for its virtual channel,
/// and the frame is reported with the parts it carries: its secondary header,
/// its operational control field, and whether it holds idle data or a VCA_SDU.
/// The receiver also keeps statistics, which `stats` gives.
///
/// `with_extraction` has a `PacketExtractor` take the data field of every
/// frame that carries packets. The frame count of the virtual channel then
/// decides what the extractor is given: when frames went missing the packet in
/// progress is given up first, and the data field of a frame that came late or
/// twice is not extracted at all, since it belongs earlier in the stream or was
/// extracted already.
pub struct TmReceiver {
  /// The acceptor that decides which frames are handed on.
  acceptor : FrameAcceptor
  priv totals : Totals
  priv master_channels : Array[MasterChannelState]
  /// For every master channel of the acceptor and every virtual channel
  /// identifier, the extractor of that virtual channel, if it has one.
  priv extractors : Array[Array[PacketExtractor?]]
}

///|
/// Creates a receiver that hands frames to `acceptor`. `max_gap` is the
/// largest gap in a frame count that is reported as lost frames; the default
/// is 128, see `FrameCountTracker`.
pub fn TmReceiver::new(
  acceptor~ : FrameAcceptor,
  max_gap~ : Int32 = DEFAULT_MAX_GAP,
) -> TmReceiver raise TmFrameError {
  check_field("max_gap", max_gap, 1, MAX_FRAME_GAP)
  let master_channels = Array::makei(acceptor.master_channels.length(), fn(i) {
    let master = acceptor.master_channels[i]
    let scid = master.scid
    {
      scid,
      master: new_count(Master(scid~), max_gap~),
      virtual_channels: Array::makei(MAX_VCID + 1, fn(vcid) {
        new_count(Virtual(scid~, vcid~), max_gap~)
      }),
    }
  })
  {
    acceptor,
    totals: {
      frames: 0L,
      octets: 0L,
      accepted: 0L,
      rejected: 0L,
      crc_failures: 0L,
    },
    master_channels,
    extractors: Array::makei(acceptor.master_channels.length(), fn(_) {
      Array::make(MAX_VCID + 1, None)
    }),
  }
}

///|
/// The same receiver with the packets of every virtual channel extracted, by a
/// `PacketExtractor` with these settings; see `PacketExtractor::new`.
pub fn TmReceiver::with_extraction(
  self : TmReceiver,
  options~ : @packet.PacketOptions = @packet.PacketOptions::new(),
  deliver_incomplete~ : Bool = false,
) -> TmReceiver {
  let extractors = Array::makei(self.master_channels.length(), fn(i) {
    let channels = Array::make(MAX_VCID + 1, None)
    for vcid in self.acceptor.master_channels[i].vcids {
      channels[vcid] = Some(PacketExtractor::new(options~, deliver_incomplete~))
    }
    channels
  })
  { ..self, extractors, }
}

///|
/// The same receiver with the packets of virtual channel `vcid` of spacecraft
/// `scid` extracted, by a `PacketExtractor` with these settings; see
/// `PacketExtractor::new`. `vcid` has to be one that spacecraft uses.
pub fn TmReceiver::with_vc_extraction(
  self : TmReceiver,
  scid~ : Int32,
  vcid~ : Int32,
  options~ : @packet.PacketOptions = @packet.PacketOptions::new(),
  deliver_incomplete~ : Bool = false,
) -> TmReceiver raise TmFrameError {
  guard self.acceptor.knows_scid(scid) else { raise UnknownScid(scid~) }
  let master = self.master_channel_of(scid)
  guard self.acceptor.accepts(scid, vcid) else {
    raise UnknownVcid(scid~, vcid~)
  }
  let extractors = self.extractors.copy()
  let virtual_channels = extractors[master].copy()
  virtual_channels[vcid] = Some(
    PacketExtractor::new(options~, deliver_incomplete~),
  )
  extractors[master] = virtual_channels
  { ..self, extractors, }
}

///|
/// The extractor of virtual channel `vcid` of spacecraft `scid`. Returns
/// `None` for unknown channels and channels with extraction disabled.
pub fn TmReceiver::extractor(
  self : TmReceiver,
  scid : Int32,
  vcid : Int32,
) -> PacketExtractor? {
  guard vcid >= 0 && vcid <= MAX_VCID else { return None }
  for i in 0..<self.master_channels.length() {
    if self.master_channels[i].scid == scid {
      return self.extractors[i][vcid]
    }
  }
  None
}

///|
/// Ends the stream of frames: in every extractor, a packet still in progress
/// is given up.
pub fn TmReceiver::finish(self : TmReceiver) -> Array[TmEvent] {
  let events : Array[TmEvent] = []
  for i in 0..<self.master_channels.length() {
    let scid = self.master_channels[i].scid
    for vcid in 0..<=MAX_VCID {
      match self.extractors[i][vcid] {
        Some(extractor) =>
          for event in extractor.finish() {
            events.push(Extraction(scid~, vcid~, event~))
          }
        None => ()
      }
    }
  }
  events
}

///|
/// Gives the receiver the frame that starts at `offset` of `data`, and returns
/// what it makes of it; one event at least, always.
///
/// The frame is as long as the physical channel of the acceptor says. What
/// comes back refers to `data`, which has to be left alone for as long as the
/// events are used.
pub fn TmReceiver::push_frame(
  self : TmReceiver,
  data : BytesView,
  offset~ : Int32 = 0,
) -> Array[TmEvent] {
  let events : Array[TmEvent] = []
  let frame_length = self.acceptor.config.channel.frame_length
  let present = available(data.length(), offset)
  self.totals.frames = self.totals.frames + 1L
  self.totals.octets = self.totals.octets +
    (if present > frame_length { frame_length } else { present }).to_int64()
  let handed_on = try self.acceptor.accept(data, offset~) catch {
    reason => {
      self.totals.rejected = self.totals.rejected + 1L
      match reason {
        CrcMismatch(..) =>
          self.totals.crc_failures = self.totals.crc_failures + 1L
        _ => ()
      }
      events.push(FrameRejected(reason~))
      None
    }
  } noraise {
    frame => Some(frame)
  }
  match handed_on {
    None => ()
    Some(frame) => {
      self.totals.accepted = self.totals.accepted + 1L
      self.hand_on(frame, events)
    }
  }
  events
}

///|
/// What the receiver has made of the frames so far. A frame that is refused
/// counts in the totals only.
pub fn TmReceiver::stats(self : TmReceiver) -> TmStats {
  let master_channels : Array[MasterChannelStats] = []
  for i in 0..<self.master_channels.length() {
    let master = self.master_channels[i]
    let extractors = self.extractors[i]
    let count = master.master
    if count.frames > 0L {
      let virtual_channels : Array[VirtualChannelStats] = []
      for vcid in 0..<master.virtual_channels.length() {
        let channel = master.virtual_channels[vcid]
        if channel.frames > 0L {
          virtual_channels.push({
            vcid,
            frames: channel.frames,
            first_count: channel.first_count,
            last_count: channel.last_count,
            extraction: match extractors[vcid] {
              Some(extractor) => Some(extractor.stats())
              None => None
            },
          })
        }
      }
      master_channels.push({
        scid: master.scid,
        frames: count.frames,
        first_count: count.first_count,
        last_count: count.last_count,
        virtual_channels,
      })
    }
  }
  {
    frames: self.totals.frames,
    octets: self.totals.octets,
    accepted: self.totals.accepted,
    rejected: self.totals.rejected,
    crc_failures: self.totals.crc_failures,
    master_channels,
  }
}

///|
/// Forgets every frame count and every statistic, as if no frame had been
/// given. Which frames the acceptor hands on does not change.
pub fn TmReceiver::reset(self : TmReceiver) -> Unit {
  let totals = self.totals
  totals.frames = 0L
  totals.octets = 0L
  totals.accepted = 0L
  totals.rejected = 0L
  totals.crc_failures = 0L
  for master in self.master_channels {
    forget(master.master)
    for channel in master.virtual_channels {
      forget(channel)
    }
  }
  for extractors in self.extractors {
    for extractor in extractors {
      match extractor {
        Some(extractor) => extractor.reset()
        None => ()
      }
    }
  }
}

///|
/// Counts a frame handed on, and reports what it carries.
fn TmReceiver::hand_on(
  self : TmReceiver,
  frame : TmFrame,
  events : Array[TmEvent],
) -> Unit {
  let header = frame.header
  let (master, channel) = self.channels_of(header.scid, header.vcid)
  ignore(count(master, header.master_channel_frame_count, events))
  let count_event = count(channel, header.vc_frame_count, events)
  events.push(FrameAccepted(frame~))
  let scid = header.scid
  let vcid = header.vcid
  match frame.secondary_header() {
    Some(secondary) =>
      events.push(SecondaryHeader(scid~, vcid~, data=secondary.data_field()))
    None => ()
  }
  match frame.ocf() {
    Some(report) => events.push(Ocf(scid~, vcid~, report~))
    None => ()
  }
  if header.sync_flag {
    events.push(VcaSdu(scid~, vcid~, data=frame.data_field()))
  } else {
    if frame.is_oid() {
      events.push(OidFrame(scid~, vcid~))
    }
    match self.extractors[self.master_channel_of(scid)][vcid] {
      Some(extractor) => extract(extractor, frame, count_event~, events)
      None => ()
    }
  }
}

///|
/// Has `extractor` take the data field of `frame`, after what the frame count
/// of its virtual channel (`count_event`) asks for.
fn extract(
  extractor : PacketExtractor,
  frame : TmFrame,
  count_event~ : FrameCountEvent,
  events : Array[TmEvent],
) -> Unit {
  let scid = frame.header.scid
  let vcid = frame.header.vcid
  match count_event {
    // The frame that would have continued the packet in progress may be
    // missing, so nothing more can be done for it.
    Gap(..) | Resync | OutOfOrder =>
      for event in extractor.on_frame_loss() {
        events.push(Extraction(scid~, vcid~, event~))
      }
    InOrder | Duplicate => ()
  }
  match count_event {
    // The data field was extracted already, or belongs earlier in the stream.
    Duplicate | OutOfOrder => ()
    InOrder | Gap(..) | Resync =>
      for
        event in extractor.push_data_field(
          frame.data_field(),
          fhp=frame.header.first_header_pointer,
        ) {
        events.push(Extraction(scid~, vcid~, event~))
      }
  }
}

///|
/// The frame counts of spacecraft `scid` and of its virtual channel `vcid`.
fn TmReceiver::channels_of(
  self : TmReceiver,
  scid : Int32,
  vcid : Int32,
) -> (ChannelCount, ChannelCount) {
  let master = self.master_channels[self.master_channel_of(scid)]
  (master.master, master.virtual_channels[vcid])
}

///|
/// Where the master channel of spacecraft `scid` is kept.
fn TmReceiver::master_channel_of(self : TmReceiver, scid : Int32) -> Int32 {
  if self.master_channels.get(scid) is Some(master) && master.scid == scid {
    return scid
  }
  for i in 0..<self.master_channels.length() {
    if self.master_channels[i].scid == scid {
      return i
    }
  }
  abort(
    "unreachable: the acceptor handed on the frame, so its spacecraft is one of its master channels",
  )
}

///|
/// Reports `count` to the frame count of a channel, gathers the statistics
/// of the frame, and gives what the frame count came to.
fn count(
  state : ChannelCount,
  count : Int32,
  events : Array[TmEvent],
) -> FrameCountEvent {
  let event = state.tracker.observe(count)
  if event != InOrder {
    events.push(FrameCount(channel=state.channel, event~))
  }
  state.frames = state.frames + 1L
  if state.first_count < 0 {
    state.first_count = count
  }
  state.last_count = count
  event
}

///|
fn forget(state : ChannelCount) -> Unit {
  state.tracker.reset()
  state.frames = 0L
  state.first_count = -1
  state.last_count = -1
}

///|
fn new_count(channel : CountChannel, max_gap~ : Int32) -> ChannelCount {
  {
    channel,
    tracker: FrameCountTracker::unchecked(max_gap~),
    frames: 0L,
    first_count: -1,
    last_count: -1,
  }
}

///|
/// Identifies the spacecraft and, for a virtual channel, the VCID.
pub impl Show for CountChannel with fn output(self, logger) {
  logger.write_string(
    match self {
      Master(scid~) => "master channel of spacecraft \{scid}"
      Virtual(scid~, vcid~) => "virtual channel \{vcid} of spacecraft \{scid}"
    },
  )
}

///|
/// Describes a reception decision, channel event or extraction result.
pub impl Show for TmEvent with fn output(self, logger) {
  logger.write_string(
    match self {
      FrameAccepted(frame~) => "accepted: \{frame}"
      FrameRejected(reason~) => "rejected: \{reason}"
      FrameCount(channel~, event~) => "frame count of \{channel}: \{event}"
      SecondaryHeader(scid~, vcid~, data~) =>
        "secondary header of virtual channel \{vcid} of spacecraft \{scid}: \{data.length()} octets"
      Ocf(scid~, vcid~, report~) =>
        "operational control field of virtual channel \{vcid} of spacecraft \{scid}: \{report}"
      OidFrame(scid~, vcid~) =>
        "oid frame of virtual channel \{vcid} of spacecraft \{scid}"
      VcaSdu(scid~, vcid~, data~) =>
        "vca_sdu of virtual channel \{vcid} of spacecraft \{scid}: \{data.length()} octets"
      Extraction(scid~, vcid~, event~) =>
        "extraction from virtual channel \{vcid} of spacecraft \{scid}: \{event}"
    },
  )
}

///|
/// Lists the physical channel and spacecraft accepted by the receiver.
pub impl Show for TmReceiver with fn output(self, logger) {
  logger <+ "receiver with an \{self.acceptor}"
}

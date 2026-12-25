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
/// carries. A frame that is refused gives `FrameRejected` and nothing else.
/// The octets an event refers to are those of the buffer the frame was given
/// in; they stay valid only as long as the buffer is left alone.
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
pub struct TmReceiver {
  /// The acceptor that decides which frames are handed on.
  acceptor : FrameAcceptor
  priv totals : Totals
  priv master_channels : Array[MasterChannelState]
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
  }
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
  for master in self.master_channels {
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
  count(master, header.master_channel_frame_count, events)
  count(channel, header.vc_frame_count, events)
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
  } else if frame.is_oid() {
    events.push(OidFrame(scid~, vcid~))
  }
}

///|
/// The frame counts of spacecraft `scid` and of its virtual channel `vcid`.
fn TmReceiver::channels_of(
  self : TmReceiver,
  scid : Int32,
  vcid : Int32,
) -> (ChannelCount, ChannelCount) {
  for master in self.master_channels {
    if master.scid == scid {
      return (master.master, master.virtual_channels[vcid])
    }
  }
  abort(
    "unreachable: the acceptor handed on the frame, so its spacecraft is one of its master channels",
  )
}

///|
/// Reports `count` to the frame count of a channel and gathers the statistics
/// of the frame.
fn count(state : ChannelCount, count : Int32, events : Array[TmEvent]) -> Unit {
  let event = state.tracker.observe(count)
  if event != InOrder {
    events.push(FrameCount(channel=state.channel, event~))
  }
  state.frames = state.frames + 1L
  if state.first_count < 0 {
    state.first_count = count
  }
  state.last_count = count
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
pub impl Show for CountChannel with fn output(self, logger) {
  logger.write_string(
    match self {
      Master(scid~) => "master channel of spacecraft \{scid}"
      Virtual(scid~, vcid~) => "virtual channel \{vcid} of spacecraft \{scid}"
    },
  )
}

///|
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
    },
  )
}

///|
pub impl Show for TmReceiver with fn output(self, logger) {
  logger <+ "receiver with an \{self.acceptor}"
}

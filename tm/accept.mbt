// Copyright 2026 Mr-Shi123
// SPDX-License-Identifier: Apache-2.0

///|
/// A master channel of a physical channel as management describes it
/// (132.0-B-3 section 5.2, table 5-2).
priv struct MasterChannel {
  scid : Int32
  /// The valid virtual channel identifiers, ascending, each once.
  vcids : Array[Int32]
  /// The managed parameters of its virtual channels, on the channel of the
  /// acceptor.
  config : TmFrameConfig
}

///|
/// Decides which frames of a physical channel are handed on, in the order in
/// which the receiving functions of the standard look at a frame (132.0-B-3
/// section 4.3).
///
/// Management says which spacecraft have a master channel on the physical
/// channel and which virtual channels each of them uses (tables 5-1 and 5-2).
/// A frame is handed on when its frame error control field is right, its
/// transfer frame version number is `00`, its spacecraft identifier and
/// virtual channel identifier are among those, and its flags agree with the
/// managed parameters of its virtual channel; otherwise it is refused with the
/// reason. The first thing that is wrong is what is reported.
pub struct FrameAcceptor {
  /// The physical channel, whether parsing is strict, and the settings every
  /// master channel starts with.
  config : TmFrameConfig
  priv master_channels : Array[MasterChannel]
}

///|
/// Creates an acceptor for the physical channel of `config`. No spacecraft is
/// valid until `with_master_channel` adds its master channel, so every frame
/// is refused as from an unknown spacecraft. The settings of the virtual
/// channels in `config` are what every master channel starts with.
pub fn FrameAcceptor::new(config~ : TmFrameConfig) -> FrameAcceptor {
  { config, master_channels: [], }
}

///|
/// For captures without a channel roster, accept all spacecraft and virtual
/// channel identifiers. Version, layout, flags and FECF checks still apply.
/// Use `new` with `with_master_channel` for an explicit allowlist.
pub fn FrameAcceptor::all_channels(config~ : TmFrameConfig) -> FrameAcceptor {
  let vcids = Array::makei(MAX_VCID + 1, i => i)
  let master_channels = Array::makei(MAX_SCID + 1, scid => MasterChannel::{
    scid,
    vcids,
    config,
  })
  { config, master_channels, }
}

///|
/// The same acceptor with the master channel of spacecraft `scid`, which uses
/// the virtual channels `vcids` and no others. A master channel of that
/// spacecraft that is already there is replaced.
pub fn FrameAcceptor::with_master_channel(
  self : FrameAcceptor,
  scid~ : Int32,
  vcids~ : Array[Int32],
) -> FrameAcceptor raise TmFrameError {
  check_field("scid", scid, 0, MAX_SCID)
  self.replacing(master={
    scid,
    vcids: sorted_vcids(vcids),
    config: self.config,
  })
}

///|
/// The same acceptor with the settings of virtual channel `vcid` of spacecraft
/// `scid` replaced by `settings`. `vcid` has to be one that spacecraft uses.
pub fn FrameAcceptor::with_vc(
  self : FrameAcceptor,
  scid~ : Int32,
  vcid~ : Int32,
  settings~ : TmVcSettings,
) -> FrameAcceptor raise TmFrameError {
  let master = self.master_channel_of(scid)
  guard master.vcids.contains(vcid) else { raise UnknownVcid(scid~, vcid~) }
  let config = master.config.with_vc(vcid~, settings~)
  self.replacing(master={ ..master, config, })
}

///|
/// Parses the frame that starts at `offset` and hands it on, or refuses it
/// with the reason.
///
/// The frame is looked at as the receiving functions of the standard see it
/// (section 4.3): the frame error control field first (`CrcMismatch`), then
/// the transfer frame version number (`BadVersion`) and the spacecraft
/// identifier (`UnknownScid`), then the virtual channel identifier
/// (`UnknownVcid`), and last its secondary header and flags against the managed
/// parameters of its virtual channel. Nothing is copied: the frame handed on is
/// a view into `data`.
pub fn FrameAcceptor::accept(
  self : FrameAcceptor,
  data : BytesView,
  offset~ : Int32 = 0,
) -> TmFrame raise TmFrameError {
  let (header, bytes) = TmFrame::receive(
    data,
    offset~,
    channel=self.config.channel,
  )
  let master = self.master_channel_of(header.scid)
  guard master.vcids.contains(header.vcid) else {
    raise UnknownVcid(scid=header.scid, vcid=header.vcid)
  }
  TmFrame::decommute(bytes, header~, config=master.config)
}

///|
/// The spacecraft identifiers of the master channels, in the order they were
/// added.
pub fn FrameAcceptor::scids(self : FrameAcceptor) -> Array[Int32] {
  Array::makei(self.master_channels.length(), fn(i) {
    self.master_channels[i].scid
  })
}

///|
/// The virtual channels spacecraft `scid` uses, ascending; none when it is not
/// a master channel.
pub fn FrameAcceptor::vcids(self : FrameAcceptor, scid : Int32) -> Array[Int32] {
  for master in self.master_channels {
    if master.scid == scid {
      return master.vcids.copy()
    }
  }
  []
}

///|
/// Whether spacecraft `scid` is one of the master channels.
pub fn FrameAcceptor::knows_scid(self : FrameAcceptor, scid : Int32) -> Bool {
  for master in self.master_channels {
    if master.scid == scid {
      return true
    }
  }
  false
}

///|
/// Whether spacecraft `scid` is a master channel that uses virtual channel
/// `vcid`.
pub fn FrameAcceptor::accepts(
  self : FrameAcceptor,
  scid : Int32,
  vcid : Int32,
) -> Bool {
  for master in self.master_channels {
    if master.scid == scid {
      return master.vcids.contains(vcid)
    }
  }
  false
}

///|
/// The managed parameters of the frames of spacecraft `scid`, or `None` when
/// it is not a master channel.
pub fn FrameAcceptor::config_for(
  self : FrameAcceptor,
  scid : Int32,
) -> TmFrameConfig? {
  for master in self.master_channels {
    if master.scid == scid {
      return Some(master.config)
    }
  }
  None
}

///|
fn FrameAcceptor::master_channel_of(
  self : FrameAcceptor,
  scid : Int32,
) -> MasterChannel raise TmFrameError {
  // An open capture stores each master at the index of its identifier.
  if self.master_channels.get(scid) is Some(master) && master.scid == scid {
    return master
  }
  for master in self.master_channels {
    if master.scid == scid {
      return master
    }
  }
  raise UnknownScid(scid~)
}

///|
/// The same acceptor with the master channel of that spacecraft replaced by
/// `master`, or added when there was none.
fn FrameAcceptor::replacing(
  self : FrameAcceptor,
  master~ : MasterChannel,
) -> FrameAcceptor {
  let master_channels : Array[MasterChannel] = []
  let mut replaced = false
  for existing in self.master_channels {
    if existing.scid == master.scid {
      master_channels.push(master)
      replaced = true
    } else {
      master_channels.push(existing)
    }
  }
  if !replaced {
    master_channels.push(master)
  }
  { ..self, master_channels, }
}

///|
/// The virtual channel identifiers in ascending order, each once.
fn sorted_vcids(vcids : Array[Int32]) -> Array[Int32] raise TmFrameError {
  let sorted : Array[Int32] = []
  for vcid in vcids {
    check_field("vcid", vcid, 0, MAX_VCID)
    let mut place = sorted.length()
    for i in 0..<sorted.length() {
      if sorted[i] >= vcid {
        place = i
        break
      }
    }
    if place == sorted.length() || sorted[place] != vcid {
      sorted.insert(place, vcid)
    }
  }
  sorted
}

///|
/// Lists the physical channel and all allowed spacecraft and VCIDs.
pub impl Show for FrameAcceptor with fn output(self, logger) {
  logger <+ "acceptor for \{self.config.channel}"
  for master in self.master_channels {
    logger <+
      "; spacecraft \{master.scid}: virtual channels \{master.vcids.map(fn(vcid) { vcid.to_string() }).join(",")}"
  }
}

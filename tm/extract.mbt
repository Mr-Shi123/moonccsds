// Copyright 2026 Mr-Shi123
// SPDX-License-Identifier: Apache-2.0

///|
/// What a `PacketExtractor` makes of the data field of a frame
/// (132.0-B-3 section 4.3.2).
///
/// What went wrong is reported first, then the packets, then the idle packets
/// that were discarded. The octets of a packet that lies within one frame are
/// a view into the buffer its data field was taken from, and stay valid only as
/// long as that buffer is left alone; a packet that was spread over several
/// frames is a copy, which stays valid.
pub(all) enum ExtractEvent {
  /// A complete packet that is not an idle packet.
  Packet(packet~ : @packet.PacketRef)
  /// A packet in progress was given up before it was complete, because frames
  /// went missing, because the frame that should have continued it did not, or
  /// because the stream ended. `received` is how many octets of it had
  /// arrived; `expected` is how long it is, as far as its header told, or
  /// `None` when fewer than its six header octets had arrived. Idle packets and
  /// packets of a version that is not valid are given up without a word.
  PacketAbandoned(received~ : Int32, expected~ : Int32?)
  /// The octets received of a packet that was given up. Reported right after
  /// `PacketAbandoned`, and only to a user who asked for incomplete packets
  /// (table 5-4).
  IncompletePacket(octets~ : Bytes)
  /// The data field continues a packet, but none is being received: the packet
  /// started in a frame that went missing, or in one that came before the
  /// first. The octets were discarded.
  OrphanContinuation(length~ : Int32)
  /// The first header pointer does not agree with the length of the packet in
  /// progress, which was given up: the first header pointer is the one
  /// believed, as section 4.3.2.4 asks. `expected` is the number of octets the
  /// packet still needed, or `None` when fewer than its six header octets had
  /// arrived.
  InconsistentFirstHeaderPointer(fhp~ : Int32, expected~ : Int32?)
  /// Octets before the first packet that starts in the data field. They are
  /// the end of a packet that is not being received, and were skipped.
  SkippedLeadingBytes(count~ : Int32)
  /// The pointer exceeds its 11-bit range or cannot identify a position in
  /// the data field. The extractor discards the field and any partial packet.
  InvalidFirstHeaderPointer(fhp~ : Int32, data_length~ : Int32)
  /// A packet header gives a length beyond the maximum packet length, so the
  /// packet was dropped, and with it the rest of the data field, where the next
  /// packet cannot be found.
  PacketTooLong(length~ : Int32, max~ : Int32)
  /// A packet header carries a packet version number that is not valid, so the
  /// packet was skipped (table 5-4).
  UnsupportedPacketVersion(version~ : Int32, length~ : Int32)
  /// Idle packets were completed and discarded; `count` says how many. Idle
  /// packets carry no application data (section 4.3.2.5).
  IdlePackets(count~ : Int32)
}

///|
/// The packets extracted so far.
#derive(Eq, Debug)
pub(all) struct ExtractStats {
  /// Complete packets that are not idle packets.
  packets : Int64
  /// Idle packets, which were discarded.
  idle_packets : Int64
  /// Packets given up before they were complete, delivered or not. Idle
  /// packets and packets of a version that is not valid are not counted.
  abandoned_packets : Int64
  /// The packets per APID, by ascending APID. Only APIDs a packet came for
  /// are listed.
  apids : Array[ApidCount]
}

///|
/// The packets extracted so far for one APID.
#derive(Eq, Debug)
pub(all) struct ApidCount {
  /// Application process identifier of the non-idle packets.
  apid : Int32
  /// Complete packets delivered for this identifier since the last reset.
  packets : Int64
}

///|
/// What is done with a packet in progress once it is complete.
priv enum PartialKind {
  /// It is delivered.
  Deliver
  /// It is an idle packet: counted and discarded.
  Idle
  /// Its version is not valid: discarded, which was reported.
  Skip
}

///|
/// A packet in progress.
priv struct Partial {
  /// The octets received so far.
  octets : Array[Byte]
  /// The length of the packet as its header says; 0 until six octets are in.
  mut total : Int32
  /// What is done with the packet once it is complete.
  mut kind : PartialKind
}

///|
priv struct Counts {
  mut packets : Int64
  mut idle_packets : Int64
  mut abandoned_packets : Int64
  /// Complete packets per APID.
  apids : Map[Int32, Int64]
}

///|
/// The Packet Extraction Function of one virtual channel that carries packets
/// (132.0-B-3 section 4.3.2).
///
/// The packets of a virtual channel are concatenated without a gap, so a
/// packet may start and end anywhere in a frame. `push_data_field` takes the
/// data field of each frame with the first header pointer of that frame, and
/// reports the packets that are complete. A packet that runs on into the next
/// frame is kept until it is complete, or until it is given up: when frames go
/// missing (`on_frame_loss`), when the first header pointer of a frame shows
/// that it is not continued as its header says, or when the stream ends
/// (`finish`). Idle packets are counted and discarded; so are data fields that
/// hold idle data only.
///
/// The octets held for a packet in progress never exceed the maximum packet
/// length, since a header that gives more makes the packet be dropped at once.
pub struct PacketExtractor {
  /// The packet version numbers that are valid, and the longest packet
  /// accepted (table 5-4). The defaults are those of `@packet.parse_packet`.
  options : @packet.PacketOptions
  /// Whether the octets received of a packet that is given up are reported, as
  /// `IncompletePacket` (table 5-4: whether incomplete packets are required to
  /// be delivered).
  deliver_incomplete : Bool
  priv mut partial : Partial?
  priv counts : Counts
}

///|
/// Creates an extractor that accepts the packets `options` accepts and reports
/// the packets of a virtual channel.
pub fn PacketExtractor::new(
  options~ : @packet.PacketOptions = @packet.PacketOptions::new(),
  deliver_incomplete~ : Bool = false,
) -> PacketExtractor {
  {
    options,
    deliver_incomplete,
    partial: None,
    counts: {
      packets: 0L,
      idle_packets: 0L,
      abandoned_packets: 0L,
      apids: Map::Map([]),
    },
  }
}

///|
/// Gives the extractor the data field of a frame and the first header pointer
/// of that frame, and returns what it makes of them.
///
/// A frame whose first header pointer is all ones but the last holds idle data
/// only: it is passed over and a packet in progress waits for the next frame
/// (section 4.1.2.7.6.5). A pointer of all ones says that no packet starts in
/// the data field, which then continues the packet in progress. Any other
/// value is where the first packet starts: the octets before it complete the
/// packet in progress, and when its length does not agree, the packet in
/// progress is given up and the pointer is believed (section 4.3.2.4). From
/// there packets are taken as long as their headers say they fit; what is left
/// is the beginning of a packet that the next frame continues.
///
/// Values outside 0 to 2047 and ordinary pointers beyond the data field
/// cause the extractor to discard the field and any partial packet. A
/// pointer equal to the data field length is valid only when the packet
/// in progress ends exactly at that boundary.
pub fn PacketExtractor::push_data_field(
  self : PacketExtractor,
  data : BytesView,
  fhp~ : Int32,
) -> Array[ExtractEvent] {
  let events : Array[ExtractEvent] = []
  guard fhp >= 0 && fhp <= FHP_NO_START else {
    events.push(InvalidFirstHeaderPointer(fhp~, data_length=data.length()))
    if self.partial is Some(partial) {
      self.give_up(partial, events)
    }
    return events
  }
  if fhp == FHP_OID {
    // Only idle data, which is discarded; a packet in progress waits.
    return events
  }
  let length = data.length()
  let (from, idle) = match self.partial {
    None =>
      if fhp == FHP_NO_START {
        if length > 0 {
          events.push(OrphanContinuation(length~))
        }
        (-1, 0)
      } else if fhp >= length {
        events.push(InvalidFirstHeaderPointer(fhp~, data_length=length))
        (-1, 0)
      } else {
        if fhp > 0 {
          events.push(SkippedLeadingBytes(count=fhp))
        }
        (fhp, 0)
      }
    Some(partial) => self.prolong(partial, data, fhp~, events)
  }
  let idle = if from < 0 {
    idle
  } else {
    idle + self.take_packets(data, from, events)
  }
  if idle > 0 {
    let counts = self.counts
    counts.idle_packets = counts.idle_packets + idle.to_int64()
    events.push(IdlePackets(count=idle))
  }
  events
}

///|
/// Tells the extractor that frames of the virtual channel went missing, which
/// the virtual channel frame count shows. The packet in progress, if any,
/// cannot be completed as things stand, and is given up; extraction is taken up
/// again from the first header pointer of the next frame.
pub fn PacketExtractor::on_frame_loss(
  self : PacketExtractor,
) -> Array[ExtractEvent] {
  let events : Array[ExtractEvent] = []
  match self.partial {
    Some(partial) => self.give_up(partial, events)
    None => ()
  }
  events
}

///|
/// Ends the stream of frames: a packet still in progress is given up.
pub fn PacketExtractor::finish(self : PacketExtractor) -> Array[ExtractEvent] {
  self.on_frame_loss()
}

///|
/// Forgets the packet in progress and every count, as if no data field had
/// been given. The settings do not change.
pub fn PacketExtractor::reset(self : PacketExtractor) -> Unit {
  self.partial = None
  let counts = self.counts
  counts.packets = 0L
  counts.idle_packets = 0L
  counts.abandoned_packets = 0L
  counts.apids.clear()
}

///|
/// Octets held for the packet in progress; 0 when there is none.
pub fn PacketExtractor::partial_length(self : PacketExtractor) -> Int32 {
  match self.partial {
    Some(partial) => partial.octets.length()
    None => 0
  }
}

///|
/// What the extractor has extracted so far.
pub fn PacketExtractor::stats(self : PacketExtractor) -> ExtractStats {
  let counts = self.counts
  let apids : Array[Int32] = []
  counts.apids.each(fn(apid, _) { apids.push(apid) })
  apids.sort()
  {
    packets: counts.packets,
    idle_packets: counts.idle_packets,
    abandoned_packets: counts.abandoned_packets,
    apids: apids.map(fn(apid) {
      { apid, packets: counts.apids.get(apid).unwrap(), }
    }),
  }
}

///|
/// The data field `data` with the first header pointer `fhp` continues the
/// packet in progress `partial`. Gives where packets are to be taken from
/// (-1: nowhere) and the number of idle packets completed.
fn PacketExtractor::prolong(
  self : PacketExtractor,
  partial : Partial,
  data : BytesView,
  fhp~ : Int32,
  events : Array[ExtractEvent],
) -> (Int32, Int32) {
  let length = data.length()
  let no_start = fhp == FHP_NO_START
  if no_start && length == 0 {
    return (-1, 0)
  }
  // The octets of this data field that continue the packet.
  let continuation = if no_start { length } else { fhp }
  if !no_start && continuation > length {
    events.push(InvalidFirstHeaderPointer(fhp~, data_length=length))
    self.give_up(partial, events)
    return (-1, 0)
  }
  if continuation == 0 {
    // A packet starts right here, so the one in progress is not continued.
    self.inconsistent(partial, fhp~, events)
    return (0, 0)
  }
  let after = if no_start { -1 } else { fhp }
  let before = partial.octets.length()
  // Read only enough to determine the length. A caller may supply a
  // continuation much larger than any packet we can hold.
  let header_part = if partial.total == 0 {
    (@packet.PACKET_HEADER_LENGTH - before).min(continuation)
  } else {
    0
  }
  for i in 0..<header_part {
    partial.octets.push(data[i])
  }
  if partial.total == 0 &&
    partial.octets.length() >= @packet.PACKET_HEADER_LENGTH &&
    !self.look_at(partial, events) {
    // Its header turned out not to be one of a packet that can be taken.
    return (after, 0)
  }
  let needed = partial.total - before
  let complete = continuation == needed
  // A header that is not all here yet waits for more, as does a packet that
  // is not complete; both only while no packet is said to start.
  let waiting = no_start && (partial.total == 0 || continuation < needed)
  if !complete && !waiting {
    // No packet can start before the one in progress is complete, and it
    // cannot be complete past where the pointer says the next one starts. The
    // octets of this data field are not its after all.
    partial.octets.truncate(before)
    self.inconsistent(partial, fhp~, events)
    return (after, 0)
  }
  for i in header_part..<continuation {
    partial.octets.push(data[i])
  }
  if waiting {
    // Nothing starts in this data field, so there is nothing more to take.
    return (after, 0)
  }
  (after, self.complete(partial, events))
}

///|
/// The header of the packet in progress is complete at last: takes its length
/// and what to do with the packet from it. Gives `False` when the packet was
/// given up instead, which is reported.
fn PacketExtractor::look_at(
  self : PacketExtractor,
  partial : Partial,
  events : Array[ExtractEvent],
) -> Bool {
  let octets = partial.octets
  let header = Bytes::from_array([
    octets[0],
    octets[1],
    octets[2],
    octets[3],
    octets[4],
    octets[5],
  ])
  let decoded = @packet.PacketPrimaryHeader::decode(header[:]) catch {
    _ => abort("unreachable: the six octets of the header are in")
  }
  let total = decoded.total_length()
  if total > self.options.max_packet_length {
    events.push(PacketTooLong(length=total, max=self.options.max_packet_length))
    self.partial = None
    return false
  }
  if !self.options.valid_versions.contains(decoded.version) {
    events.push(UnsupportedPacketVersion(version=decoded.version, length=total))
    self.partial = None
    return false
  }
  partial.total = total
  partial.kind = if decoded.is_idle() { Idle } else { Deliver }
  true
}

///|
/// The first header pointer does not agree with the packet in progress.
fn PacketExtractor::inconsistent(
  self : PacketExtractor,
  partial : Partial,
  fhp~ : Int32,
  events : Array[ExtractEvent],
) -> Unit {
  let expected = if partial.total > 0 {
    Some(partial.total - partial.octets.length())
  } else {
    None
  }
  events.push(InconsistentFirstHeaderPointer(fhp~, expected~))
  self.give_up(partial, events)
}

///|
/// Gives the packet in progress up.
fn PacketExtractor::give_up(
  self : PacketExtractor,
  partial : Partial,
  events : Array[ExtractEvent],
) -> Unit {
  self.partial = None
  if partial.kind is Deliver {
    let received = partial.octets.length()
    let expected = if partial.total > 0 { Some(partial.total) } else { None }
    let counts = self.counts
    counts.abandoned_packets = counts.abandoned_packets + 1L
    events.push(PacketAbandoned(received~, expected~))
    if self.deliver_incomplete {
      events.push(IncompletePacket(octets=Bytes::from_array(partial.octets)))
    }
  }
}

///|
/// The packet in progress is complete: counts it, and reports it unless it is
/// to be discarded. Gives 1 for an idle packet.
fn PacketExtractor::complete(
  self : PacketExtractor,
  partial : Partial,
  events : Array[ExtractEvent],
) -> Int32 {
  self.partial = None
  match partial.kind {
    Deliver => {
      let (packet, _) = @packet.parse_packet(
        Bytes::from_array(partial.octets)[:],
        options=self.options,
      ) catch {
        // The caller can change valid_versions between two data fields.
        UnsupportedVersion(version~) => {
          events.push(UnsupportedPacketVersion(version~, length=partial.total))
          return 0
        }
        _ => abort("unreachable: the packet was checked as it grew")
      }
      self.counted(packet)
      events.push(Packet(packet~))
      0
    }
    Idle => 1
    Skip => 0
  }
}

///|
/// Takes packets from `data`, starting at `from`, as long as their headers say
/// they fit; a packet that does not is held as the packet in progress. Gives
/// the number of idle packets.
fn PacketExtractor::take_packets(
  self : PacketExtractor,
  data : BytesView,
  from : Int32,
  events : Array[ExtractEvent],
) -> Int32 {
  let length = data.length()
  let mut position = from
  let mut idle = 0
  while position < length {
    let remaining = length - position
    if remaining < @packet.PACKET_HEADER_LENGTH {
      // The header is not all here; the packet runs on into the next frame.
      self.hold(data, position, total=0, kind=Deliver)
      break
    }
    let header = @packet.PacketPrimaryHeader::decode(data, offset=position) catch {
      _ => abort("unreachable: the six octets of the header are in")
    }
    let total = header.total_length()
    if total > self.options.max_packet_length {
      // Even an unsupported version must not bypass the buffer limit.
      events.push(
        PacketTooLong(length=total, max=self.options.max_packet_length),
      )
      break
    }
    if !self.options.valid_versions.contains(header.version) {
      events.push(
        UnsupportedPacketVersion(version=header.version, length=total),
      )
      if total > remaining {
        self.hold(data, position, total~, kind=Skip)
        break
      }
      position = position + total
      continue
    }
    if total > remaining {
      self.hold(
        data,
        position,
        total~,
        kind=if header.is_idle() { Idle } else { Deliver },
      )
      break
    }
    if header.is_idle() {
      idle = idle + 1
    } else {
      let (packet, _) = @packet.parse_packet(
        data,
        offset=position,
        options=self.options,
      ) catch {
        _ => abort("unreachable: the header was checked")
      }
      self.counted(packet)
      events.push(Packet(packet~))
    }
    position = position + total
  }
  idle
}

///|
/// Keeps the octets from `from` to the end of `data` as the start of a packet.
fn PacketExtractor::hold(
  self : PacketExtractor,
  data : BytesView,
  from : Int32,
  total~ : Int32,
  kind~ : PartialKind,
) -> Unit {
  let octets : Array[Byte] = []
  for i in from..<data.length() {
    octets.push(data[i])
  }
  self.partial = Some({ octets, total, kind, })
}

///|
fn PacketExtractor::counted(
  self : PacketExtractor,
  packet : @packet.PacketRef,
) -> Unit {
  let counts = self.counts
  counts.packets = counts.packets + 1L
  let apid = packet.header.apid
  counts.apids.set(
    apid,
    match counts.apids.get(apid) {
      Some(packets) => packets + 1L
      None => 1L
    },
  )
}

///|
/// Reports the extraction result, including lengths and APIDs if known.
pub impl Show for ExtractEvent with fn output(self, logger) {
  logger.write_string(
    match self {
      Packet(packet~) =>
        "packet of \{octets(packet.total_length())}, apid \{packet.header.apid}"
      PacketAbandoned(received~, expected=None) =>
        "packet given up after \{octets(received)}, its header incomplete"
      PacketAbandoned(received~, expected=Some(expected)) =>
        "packet given up after \{received} of \{octets(expected)}"
      IncompletePacket(octets=held) =>
        "incomplete packet of \{octets(held.length())}"
      OrphanContinuation(length~) =>
        "continuation of a packet that is not being received: \{octets(length)} discarded"
      InconsistentFirstHeaderPointer(fhp~, expected=None) =>
        "first header pointer \{fhp} does not agree with the packet in progress, whose header is incomplete; it was given up"
      InconsistentFirstHeaderPointer(fhp~, expected=Some(expected)) =>
        "first header pointer \{fhp} does not agree with the packet in progress, which needed \{octets(expected)} more; it was given up"
      SkippedLeadingBytes(count~) =>
        "\{octets(count)} skipped before the first packet that starts here"
      InvalidFirstHeaderPointer(fhp~, data_length~) =>
        "first header pointer \{fhp} is not within the data field of \{octets(data_length)}; the data field was discarded"
      PacketTooLong(length~, max~) =>
        "packet of \{octets(length)} is longer than the \{max} allowed; the rest of the data field was discarded"
      UnsupportedPacketVersion(version~, length~) =>
        "packet of version \{version}, which is not valid, of \{octets(length)}; skipped"
      IdlePackets(count~) =>
        "\{counted(count.to_int64(), "idle packet")} discarded"
    },
  )
}

///|
/// Lists packet totals and the number delivered for each APID.
pub impl Show for ExtractStats with fn output(self, logger) {
  let packets = counted(self.packets, "packet")
  let idle = counted(self.idle_packets, "idle packet")
  let abandoned = counted(self.abandoned_packets, "packet")
  logger <+ "\{packets} extracted, \{idle} discarded, \{abandoned} given up"
  for entry in self.apids {
    let packets = counted(entry.packets, "packet")
    logger <+ "; apid \{entry.apid}: \{packets}"
  }
}

///|
/// How many, and of what, with the plural where it belongs.
fn counted(n : Int64, thing : String) -> String {
  let plural = if n == 1L { "" } else { "s" }
  "\{n} \{thing}\{plural}"
}

///|
/// Shows the incomplete-packet policy and total delivered packet count.
pub impl Show for PacketExtractor with fn output(self, logger) {
  let incomplete = if self.deliver_incomplete {
    "delivered"
  } else {
    "not delivered"
  }
  logger <+
    "packet extractor; incomplete packets \{incomplete}; \{self.counts.packets} packets"
}

// Copyright 2026 Mr-Shi123
// SPDX-License-Identifier: Apache-2.0

///|
/// Default `max_buffer` of a `SegmentReassembler`, in octets.
pub const DEFAULT_REASSEMBLY_BUFFER_LIMIT : Int32 = 1048576

///|
/// Why a reassembly was given up.
#derive(Eq, Debug)
pub(all) enum AbortReason {
  /// A continuation or a last segment arrived while nothing was being reassembled.
  NoFirstSegment
  /// A first segment arrived while a reassembly was still in progress; the
  /// older one was dropped.
  OverlappingFirst
  /// The segment does not carry the count that follows the previous segment,
  /// so a segment went missing. `expected` is the count it should carry, `got`
  /// the one it does.
  SequenceGap(expected~ : Int32, got~ : Int32)
  /// The segment would make the reassembly larger than the buffer limit.
  BufferLimitReached(limit~ : Int32)
}

///|
/// What a `SegmentReassembler` did with a packet.
#derive(Eq, Debug)
pub(all) enum ReassemblyEvent {
  /// A complete unit of user data: an unsegmented packet, or the last segment
  /// of a reassembly.
  Completed(Bytes)
  /// Partial data was dropped, or a segment could not be used. Nothing is
  /// output for it.
  ReassemblyAborted(AbortReason)
}

///|
/// Reassembles user data that a sender split over several packets of one APID
/// (133.0-B-2 section 4.1.3.4.2).
///
/// The Sequence Flags say what each packet holds. An unsegmented packet is
/// passed through at once. A first segment starts a reassembly, each following
/// segment must carry the next packet sequence count, and the last segment
/// completes it. When a segment breaks that pattern the partial data is
/// dropped and reported, because the standard leaves reassembly to the user
/// and a unit with a segment missing cannot be told apart from a complete one.
pub struct SegmentReassembler {
  /// Most octets one reassembly may hold.
  max_buffer : Int32
  priv state : ReassemblyState
}

///|
struct ReassemblyState {
  /// User data of the segments received so far.
  mut chunks : Array[Bytes]
  /// Their total length in octets.
  mut buffered : Int32
  /// Count the next segment must carry; -1 when nothing is in progress.
  mut expected : Int32
}

///|
/// Creates a reassembler that holds at most `max_buffer` octets of one
/// reassembly. The default is 1048576.
pub fn SegmentReassembler::new(
  max_buffer~ : Int32 = DEFAULT_REASSEMBLY_BUFFER_LIMIT,
) -> SegmentReassembler raise PacketError {
  check_field("max_buffer", max_buffer, 1, 0x7FFFFFFF)
  { max_buffer, state: { chunks: [], buffered: 0, expected: -1, }, }
}

///|
/// Feeds one packet of the APID: its Sequence Flags, its packet sequence count
/// and its user data. Returns the completed data unit, or the reason partial
/// data was dropped; a segment that only extends the reassembly returns
/// nothing.
pub fn SegmentReassembler::observe(
  self : SegmentReassembler,
  flags~ : SequenceFlags,
  sequence_count~ : Int32,
  data~ : BytesView,
) -> Array[ReassemblyEvent] {
  let state = self.state
  let count = wrap(sequence_count)
  match flags {
    Unsegmented => {
      // Complete on its own. A reassembly in progress waits for the count
      // after this packet, which took one count of the APID as any packet does.
      if state.expected >= 0 {
        state.expected = wrap(count + 1)
      }
      [Completed(data.to_owned())]
    }
    First => {
      let events : Array[ReassemblyEvent] = []
      if state.expected >= 0 {
        events.push(ReassemblyAborted(OverlappingFirst))
      }
      self.clear()
      if data.length() > self.max_buffer {
        events.push(
          ReassemblyAborted(BufferLimitReached(limit=self.max_buffer)),
        )
        return events
      }
      state.chunks.push(data.to_owned())
      state.buffered = data.length()
      state.expected = wrap(count + 1)
      events
    }
    Continuation | Last => {
      if state.expected < 0 {
        return [ReassemblyAborted(NoFirstSegment)]
      }
      if count != state.expected {
        let reason = SequenceGap(expected=state.expected, got=count)
        self.clear()
        return [ReassemblyAborted(reason)]
      }
      if data.length() > self.max_buffer - state.buffered {
        let reason = BufferLimitReached(limit=self.max_buffer)
        self.clear()
        return [ReassemblyAborted(reason)]
      }
      // Empty segments advance the count without consuming buffer space.
      if data.length() > 0 {
        state.chunks.push(data.to_owned())
        state.buffered = state.buffered + data.length()
      }
      state.expected = wrap(count + 1)
      if flags == Last {
        return [Completed(self.take())]
      }
      []
    }
  }
}

///|
/// True while a first segment was received and its last segment is still missing.
pub fn SegmentReassembler::is_reassembling(self : SegmentReassembler) -> Bool {
  self.state.expected >= 0
}

///|
/// Octets held for the reassembly in progress, 0 when there is none.
pub fn SegmentReassembler::buffered_length(self : SegmentReassembler) -> Int32 {
  self.state.buffered
}

///|
/// Drops the reassembly in progress, if any, without reporting it.
pub fn SegmentReassembler::abort(self : SegmentReassembler) -> Unit {
  self.clear()
}

///|
fn SegmentReassembler::clear(self : SegmentReassembler) -> Unit {
  let state = self.state
  state.chunks = []
  state.buffered = 0
  state.expected = -1
}

///|
/// Joins the segments received so far.
fn SegmentReassembler::take(self : SegmentReassembler) -> Bytes {
  let state = self.state
  let out = FixedArray::make(state.buffered, b'\x00')
  let mut offset = 0
  for chunk in state.chunks {
    out.blit_from_bytes(offset, chunk, 0, chunk.length())
    offset = offset + chunk.length()
  }
  self.clear()
  Bytes::from_array(out)
}

///|
/// Explains what interrupted reassembly on an APID.
pub impl Show for AbortReason with fn output(self, logger) {
  logger.write_string(
    match self {
      NoFirstSegment => "a segment arrived before a first segment"
      OverlappingFirst => "a first segment arrived during a reassembly"
      SequenceGap(expected~, got~) =>
        "segment count is \{got} where \{expected} was expected"
      BufferLimitReached(limit~) =>
        "the reassembly outgrew the buffer limit of \{limit} octets"
    },
  )
}

///|
/// Reports the completed user data length or why reassembly stopped.
pub impl Show for ReassemblyEvent with fn output(self, logger) {
  logger.write_string(
    match self {
      Completed(data) => "completed: user data of length \{data.length()}"
      ReassemblyAborted(reason) => "reassembly aborted: \{reason}"
    },
  )
}

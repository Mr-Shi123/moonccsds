// Copyright 2026 Mr-Shi123
// SPDX-License-Identifier: Apache-2.0

///|
/// Synchronization reports and the receiver's events in stream order.
pub(all) enum PipelineEvent {
  /// A report from the deframer. Each complete frame is passed to the
  /// receiver and comes out as one or more `Reception` events.
  Deframing(event~ : DeframerEvent)
  /// The zero-based offset of the octet containing the first bit of the
  /// transfer frame, excluding the ASM. In `BitAsm` mode, `BitAlignment`
  /// gives the bit within that octet, counting from the most significant bit.
  /// For a packet spanning frames this is where the completing frame began.
  /// Events from flushing the receiver at the end have no frame offset.
  Reception(offset~ : Int64?, event~ : @tm.TmEvent)
}

///|
/// Feeds a stream of octets to a TM receiver, including any packet
/// extractors configured on its virtual channels.
pub struct TmPipeline {
  priv deframer : Deframer
  /// Only complete frames that pass deframing reach the receiver. Count
  /// bad CRC reports from `Deframing` separately from its statistics.
  receiver : @tm.TmReceiver
}

///|
/// Uses `receiver` with its existing acceptance rules, counts and extraction
/// settings. Its physical channel must agree with `config` on the length of
/// a frame and the presence of its FECF. Set `derandomize` for randomized
/// frames as in `Deframer::new`.
pub fn TmPipeline::new(
  config~ : DeframerConfig,
  receiver~ : @tm.TmReceiver,
  derandomize~ : Bool = false,
) -> TmPipeline raise DeframerError {
  let channel = receiver.acceptor.config.channel
  guard config.frame_length == channel.frame_length &&
    config.has_fecf == channel.has_fecf else {
    raise ChannelMismatch(
      frame_length=channel.frame_length,
      has_fecf=channel.has_fecf,
    )
  }
  { deframer: Deframer::new(config, derandomize~), receiver, }
}

///|
/// Takes the next chunk, which may end anywhere in a marker or frame.
pub fn TmPipeline::push(
  self : TmPipeline,
  data : BytesView,
) -> Array[PipelineEvent] {
  self.receive(self.deframer.push(data))
}

///|
/// Ends the byte stream, then flushes packets still in progress on each
/// virtual channel. Use `reset` to clear the receiver's counts and statistics
/// before a separate capture.
pub fn TmPipeline::finish(self : TmPipeline) -> Array[PipelineEvent] {
  let events = self.receive(self.deframer.finish())
  for event in self.receiver.finish() {
    events.push(Reception(offset=None, event~))
  }
  events
}

///|
/// Starts a fresh stream, clearing offsets, buffered input, partial packets
/// and statistics. Channel and extraction settings are kept.
pub fn TmPipeline::reset(self : TmPipeline) -> Unit {
  self.deframer.reset()
  self.receiver.reset()
}

///|
/// Noise may interrupt synchronization without losing a frame. Let the
/// receiver decide which packets to abandon from the virtual channel counts.
fn TmPipeline::receive(
  self : TmPipeline,
  input : Array[DeframerEvent],
) -> Array[PipelineEvent] {
  let events : Array[PipelineEvent] = []
  for event in input {
    match event {
      Frame(offset~, bytes~) =>
        for result in self.receiver.push_frame(bytes[:]) {
          events.push(Reception(offset=Some(offset), event=result))
        }
      _ => events.push(Deframing(event~))
    }
  }
  events
}

///|
/// Prefixes reception events with the capture offset or end of stream.
pub impl Show for PipelineEvent with fn output(self, logger) {
  match self {
    Deframing(event~) => logger <+ "\{event}"
    Reception(offset=Some(offset), event~) =>
      logger <+ "at octet \{offset}: \{event}"
    Reception(offset=None, event~) => logger <+ "end of stream: \{event}"
  }
}

///|
/// Reports the deframer or receiver event at its position in the capture.
pub extend PipelineEvent with Show::{to_string}

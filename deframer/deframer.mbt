// Copyright 2026 Mr-Shi123
// SPDX-License-Identifier: Apache-2.0

///|
/// The last delivered frame gives us a reference for loss estimates.
/// A master channel is identified by the version and spacecraft identifier.
priv struct Reference {
  master : Int32
  count : Int32
  end_offset : Int64
  shift : Int32
}

///|
/// Incremental frame synchronization for one physical channel. The input
/// window starts at a possible ASM, or at a known frame boundary in Raw mode.
/// Only a confirmed run is handed on. The TM receiver decides which frames
/// are valid on the configured master and virtual channels.
pub struct Deframer {
  /// Parameters checked on opening the stream and retained across resets.
  config : DeframerConfig
  priv randomization : Bool
  priv marker_length : Int32
  priv stride : Int32
  priv mut window : Window
  priv mut locked : Bool
  /// Number of complete, valid units at the head awaiting confirmation.
  priv mut pending : Int32
  priv mut previous : Reference?
}

///|
/// The buffer must accommodate a complete confirmation run including
/// markers, plus one octet for bit alignment in BitAsm mode. Setting
/// derandomize removes the legacy PN8 sequence before CRC validation.
pub fn Deframer::new(
  config : DeframerConfig,
  derandomize~ : Bool = false,
) -> Deframer raise DeframerError {
  try
    @tm.TmPhysicalChannel::new(
      frame_length=config.frame_length,
      has_fecf=config.has_fecf,
    )
  catch {
    reason => raise InvalidChannel(reason~)
  } noraise {
    _ => ()
  }
  guard config.confirm_frames > 0 else {
    raise InvalidConfirmation(count=config.confirm_frames)
  }
  let marker_length = if config.mode == Raw { 0 } else { sync_marker.length() }
  let stride = marker_length + config.frame_length
  let needed = stride.to_int64() * config.confirm_frames.to_int64() +
    (if config.mode == BitAsm { 1L } else { 0L })
  guard needed <= config.max_buffer.to_int64() else {
    raise BufferTooSmall(needed~, limit=config.max_buffer)
  }
  {
    config,
    randomization: derandomize,
    marker_length,
    stride,
    window: Window::new(),
    locked: false,
    pending: 0,
    previous: None,
  }
}

///|
/// Input octets retained between calls, including any partial marker.
pub fn Deframer::buffered_bytes(self : Deframer) -> Int32 {
  self.window.data.length()
}

///|
/// Discards partial input, lock and the previous master count. Offsets
/// restart at zero for the next stream.
pub fn Deframer::reset(self : Deframer) -> Unit {
  self.window = Window::new()
  self.locked = false
  self.pending = 0
  self.previous = None
}

///|
/// Ends the stream. A partial unit or a run that never reached the
/// confirmation threshold is reported once and discarded.
pub fn Deframer::finish(self : Deframer) -> Array[DeframerEvent] {
  let events = []
  let received = self.window.available()
  if received > 0 {
    let count = if self.locked { 1 } else { self.config.confirm_frames }
    events.push(
      DeframerEvent::Truncated(
        offset=self.window.offset,
        received~,
        needed=count * self.stride,
      ),
    )
  }
  self.reset()
  events
}

///|
/// Feeds an arbitrary chunk, even a single octet. Drain the window before
/// accepting another octet, so a large chunk cannot exceed the buffer limit.
pub fn Deframer::push(
  self : Deframer,
  bytes : BytesView,
) -> Array[DeframerEvent] {
  let events = []
  for byte in bytes {
    self.window.data.push_back(byte)
    // Once the marker matches, no decision can change until the last
    // octet of this candidate arrives.
    let available = self.window.available() - self.pending * self.stride
    if available <= self.marker_length || available >= self.stride {
      self.scan(events)
    }
  }
  events
}

///|
/// A failed candidate may hide a valid marker in its payload. Until lock,
/// retain the original wire image and retry at the next possible position.
fn Deframer::scan(self : Deframer, events : Array[DeframerEvent]) -> Unit {
  let window = self.window
  while true {
    let start = self.pending * self.stride
    let remaining = window.available() - start
    if remaining <= 0 {
      return
    }
    if self.marker_length > 0 && !window.matches_asm(start) {
      self.reject(MissingAsm, events)
      continue
    }
    if remaining < self.stride {
      return
    }
    let frame = self.read_frame(start)
    if self.config.has_fecf && !@crc.check_fecf(frame[:]) {
      // An ASM in a failed lookahead will be visited again when it
      // reaches the head. Report its CRC once, at that point.
      if start == 0 || self.config.mode == Raw {
        events.push(
          BadCrc(offset=window.offset + (start + self.marker_length).to_int64()),
        )
      }
      self.reject(CrcMismatch, events)
      continue
    }
    if !self.locked && self.pending + 1 < self.config.confirm_frames {
      self.pending = self.pending + 1
      continue
    }
    // The last candidate is already decoded. Re-read earlier frames only
    // when confirmed, avoiding a second persistent buffer of frame copies.
    for _ in 0..<self.pending {
      self.deliver(self.read_frame(0), events)
    }
    self.pending = 0
    self.deliver(frame, events)
  }
}

///|
fn Deframer::read_frame(self : Deframer, start : Int32) -> Bytes {
  let first = start + self.marker_length
  let bytes = Bytes::makei(self.config.frame_length, i => {
    self.window.octet(first + i)
  })
  if self.randomization {
    derandomize(bytes[:])
  } else {
    bytes
  }
}

///|
fn Deframer::reject(
  self : Deframer,
  reason : SyncLossReason,
  events : Array[DeframerEvent],
) -> Unit {
  if self.locked {
    events.push(SyncLost(reason~))
    self.locked = false
  }
  if self.config.mode == Raw {
    // Without markers there is no basis for shifting the original grid.
    self.window.drop((self.pending + 1) * self.stride)
  } else {
    self.window.retry(self.config.mode, self.stride, self.pending)
  }
  self.pending = 0
}

///|
fn Deframer::deliver(
  self : Deframer,
  bytes : Bytes,
  events : Array[DeframerEvent],
) -> Unit {
  let window = self.window
  let master = (bytes[0].to_int() << 4) | (bytes[1].to_int() >> 4)
  let count = bytes[2].to_int()
  if !self.locked {
    match self.previous {
      None => events.push(SyncAcquired)
      Some(prev) => {
        let step = (count - prev.count) & 0xff
        let estimate = if prev.master == master &&
          step > 0 &&
          step <= @tm.MAX_FRAME_GAP {
          Some(step - 1)
        } else {
          None
        }
        let skipped = window.offset -
          prev.end_offset -
          (if window.shift < prev.shift { 1L } else { 0L })
        events.push(
          Resumed(skipped_bytes=skipped, estimated_lost_frames=estimate),
        )
      }
    }
    if self.config.mode == BitAsm {
      events.push(BitAlignment(shift=window.shift))
    }
    self.locked = true
  }
  events.push(
    Frame(offset=window.offset + self.marker_length.to_int64(), bytes~),
  )
  window.drop(self.stride)
  self.previous = Some({
    master,
    count,
    end_offset: window.offset,
    shift: window.shift,
  })
}

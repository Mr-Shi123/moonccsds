// Copyright 2026 Mr-Shi123
// SPDX-License-Identifier: Apache-2.0

///|
#derive(Eq)
priv enum Command {
  Frames
  Packets
  Stats
}

///|
priv enum Clock {
  Cuc
  Cds
}

///|
priv struct Options {
  command : Command
  file : String?
  channel : @tm.TmPhysicalChannel
  raw : Bool
  scid : Int32?
  vcid : Int32?
  apid : Int32?
  max_length : Int32
  payload : Bool
  time : Clock?
  secondary_length : Int32?
  pretty : Bool
}

///|
fn subcommand(name : String, about : String) -> @argparse.Command {
  let options : Array[@argparse.OptionArg] = [
    OptionArg(
      "frame-length",
      required=true,
      about="TM frame size in bytes, including FECF and excluding ASM",
    ),
    OptionArg("scid", about="Show this spacecraft (0-1023)"),
    OptionArg("vcid", about="Show this virtual channel (0-7)"),
  ]
  if name != "frames" {
    options.push(OptionArg("apid", about="Show this application (0-2046)"))
    options.push(
      OptionArg(
        "max-packet-length",
        about="Maximum total packet size (7-65542)",
      ),
    )
  }
  if name != "stats" {
    options.push(
      OptionArg(
        "payload",
        about="Include the data field as hex or omit it (hex|none, default none)",
      ),
    )
  }
  if name == "packets" {
    options.push(
      OptionArg(
        "time",
        about="Read a CUC or CDS time at the start of the packet secondary header (cuc|cds)",
      ),
    )
    options.push(
      OptionArg(
        "secondary-header-length",
        about="Packet secondary header size in bytes, including any time code",
      ),
    )
  }
  @argparse.Command(
    name,
    about~,
    options=options[:],
    flags=[
      FlagArg("no-fecf", about="Frames have no CRC field"),
      FlagArg("no-asm", about="Read aligned frames without sync markers"),
      FlagArg("pretty", about="Indent each JSON value"),
    ],
    positionals=[
      PositionArg(
        "file",
        about="Binary capture (default: stdin)",
        num_args=ValueRange(lower=0, upper=1),
      ),
    ],
  )
}

///|
fn cli() -> @argparse.Command {
  @argparse.Command(
    "moonccsds",
    about="Read a TM capture. Exit 0 for clean input, 1 for stream or I/O errors, 2 for usage errors.",
    subcommand_required=true,
    subcommands=[
      subcommand("frames", "Print the header and layout of each accepted frame"),
      subcommand("packets", "Extract complete non-idle space packets"),
      subcommand(
        "stats", "Summarize synchronization, frames, virtual channels and APIDs",
      ),
    ],
  )
}

///|
fn value(m : @argparse.Matches, key : String) -> String? {
  match m.values.get(key) {
    Some([s]) => Some(s)
    _ => None
  }
}

///|
fn number_option(
  m : @argparse.Matches,
  key : String,
  min : Int32,
  max : Int32,
) -> Int32? raise {
  guard value(m, key) is Some(s) else { return None }
  let n = @string.parse_int(s) catch {
    _ => fail("--\{key} expects an integer, got '\{s}'")
  }
  guard n >= min && n <= max else {
    fail("--\{key} must be in \{min}..\{max}, got \{n}")
  }
  Some(n)
}

///|
fn options(matches : @argparse.Matches) -> Options raise {
  guard matches.subcommand is Some((name, m)) else {
    fail("missing subcommand")
  }
  let command = match name {
    "frames" => Frames
    "packets" => Packets
    _ => Stats
  }
  let has_fecf = !m.flags.get_or_default("no-fecf", false)
  guard number_option(m, "frame-length", 1, @tm.MAX_FRAME_LENGTH)
    is Some(frame_length) else {
    fail("--frame-length is required")
  }
  let channel = @tm.TmPhysicalChannel::new(frame_length~, has_fecf~)
  let payload = match value(m, "payload") {
    Some("hex") => true
    Some("none") | None => false
    _ => fail("--payload expects hex or none")
  }
  let time = match value(m, "time") {
    Some("cuc") => Some(Cuc)
    Some("cds") => Some(Cds)
    None => None
    _ => fail("--time expects cuc or cds")
  }
  let secondary_length = number_option(
    m,
    "secondary-header-length",
    0,
    @packet.MAX_PACKET_DATA_LENGTH,
  )
  if time is Some(_) && secondary_length is Some(0) {
    fail("--time requires a non-empty secondary header")
  }
  {
    command,
    file: value(m, "file"),
    channel,
    raw: m.flags.get_or_default("no-asm", false),
    scid: number_option(m, "scid", 0, @tm.MAX_SCID),
    vcid: number_option(m, "vcid", 0, @tm.MAX_VCID),
    apid: number_option(m, "apid", 0, @packet.MAX_APID),
    max_length: number_option(
      m,
      "max-packet-length",
      @packet.PACKET_HEADER_LENGTH + 1,
      @packet.MAX_PACKET_LENGTH,
    ).unwrap_or(@packet.MAX_PACKET_LENGTH),
    payload,
    time,
    secondary_length,
    pretty: m.flags.get_or_default("pretty", false),
  }
}

///|
fn Options::includes_channel(
  self : Options,
  scid : Int32,
  vcid : Int32,
) -> Bool {
  self.scid.unwrap_or(scid) == scid && self.vcid.unwrap_or(vcid) == vcid
}

///|
fn Options::includes_apid(self : Options, apid : Int32) -> Bool {
  self.apid.unwrap_or(apid) == apid
}

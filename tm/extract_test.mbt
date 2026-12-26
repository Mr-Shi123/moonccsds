// Copyright 2026 Mr-Shi123
// SPDX-License-Identifier: Apache-2.0

///|
/// What the extractor made of the data fields it was given, as text, one per
/// line.
fn extract_shown(events : Array[@tm.ExtractEvent]) -> String {
  events.map(fn(event) { event.to_string() }).join("\n")
}

///|
/// A telemetry packet of `apid` with `count` octets of user data, so of
/// `count` plus six octets.
fn telepacket(apid~ : Int32, count~ : Int32) -> Bytes raise @packet.PacketError {
  versioned(version=0, apid~, count~)
}

///|
/// A telemetry packet of another packet version number.
fn versioned(
  version~ : Int32,
  apid~ : Int32,
  count~ : Int32,
) -> Bytes raise @packet.PacketError {
  @packet.build_packet(
    header=@packet.PacketPrimaryHeader::new(apid~, version~),
    user_data=pattern(count),
  )
}

///|
/// The octets of the packets the extractor reports for the data field `data`
/// with the first header pointer `fhp`.
fn packets_from(
  extractor : @tm.PacketExtractor,
  data : Bytes,
  fhp~ : Int32,
) -> Array[Bytes] {
  let packets : Array[Bytes] = []
  for event in extractor.push_data_field(data[:], fhp~) {
    match event {
      Packet(packet~) => packets.push(packet.to_bytes())
      _ => ()
    }
  }
  packets
}

///|
/// Gives the extractor `data` with the first header pointer `fhp`, without
/// looking at what it reports.
fn feed(extractor : @tm.PacketExtractor, data : Bytes, fhp~ : Int32) -> Unit {
  ignore(extractor.push_data_field(data[:], fhp~))
}

///|
test "a packet spread over several frames comes out whole" {
  let extractor = @tm.PacketExtractor::new()
  let long = telepacket(apid=42, count=34)
  assert_eq(long.length(), 40)
  assert_eq(packets_from(extractor, long[0:13].to_owned(), fhp=0), [])
  assert_eq(extractor.partial_length(), 13)
  assert_eq(packets_from(extractor, long[13:26].to_owned(), fhp=0x7FF), [])
  assert_eq(packets_from(extractor, long[26:39].to_owned(), fhp=0x7FF), [])
  assert_eq(extractor.partial_length(), 39)
  let short = telepacket(apid=7, count=6)
  let last = long[39:40].to_owned() + short
  assert_eq(packets_from(extractor, last, fhp=1), [long, short])
  assert_eq(extractor.partial_length(), 0)
}

///|
test "several packets in one data field come out one by one" {
  let extractor = @tm.PacketExtractor::new()
  let a = telepacket(apid=1, count=1)
  let b = telepacket(apid=2, count=3)
  let c = telepacket(apid=3, count=4)
  assert_eq(a.length() + b.length(), 16)
  let events = extractor.push_data_field((a + b)[:], fhp=0)
  assert_eq(
    extract_shown(events),
    "packet of 7 octets, apid 1\npacket of 9 octets, apid 2",
  )
  assert_eq(extractor.partial_length(), 0)
  assert_eq(packets_from(extractor, c, fhp=0), [c])
}

///|
test "a packet that does not fit runs on into the next data field" {
  let extractor = @tm.PacketExtractor::new()
  let a = telepacket(apid=1, count=1)
  let b = telepacket(apid=2, count=3)
  assert_eq(b.length(), 9)
  assert_eq(packets_from(extractor, a + b[0:4].to_owned(), fhp=0), [a])
  assert_eq(extractor.partial_length(), 4)
  // The rest of b is the whole of the next data field.
  assert_eq(packets_from(extractor, b[4:].to_owned(), fhp=0x7FF), [b])
  // A pointer equal to the length of the data field says the same thing.
  assert_eq(packets_from(extractor, a + b[0:4].to_owned(), fhp=0), [a])
  assert_eq(packets_from(extractor, b[4:].to_owned(), fhp=b.length() - 4), [b])
}

///|
test "a packet header that starts at the end of a data field is read in the next" {
  let extractor = @tm.PacketExtractor::new()
  let a = telepacket(apid=1, count=1)
  let b = telepacket(apid=2, count=10)
  assert_eq(b.length(), 16)
  let events = extractor.push_data_field((a + b[0:6].to_owned())[:], fhp=0)
  assert_eq(extract_shown(events), "packet of 7 octets, apid 1")
  assert_eq(extractor.partial_length(), 6)
  assert_eq(packets_from(extractor, b[6:].to_owned(), fhp=b.length() - 6), [b])
}

///|
test "less than a header at the end of a data field is completed by the next" {
  let extractor = @tm.PacketExtractor::new()
  let a = telepacket(apid=1, count=1)
  let b = telepacket(apid=2, count=2)
  assert_eq(b.length(), 8)
  assert_eq(packets_from(extractor, a + b[0:3].to_owned(), fhp=0), [a])
  assert_eq(extractor.partial_length(), 3)
  assert_eq(packets_from(extractor, b[3:].to_owned(), fhp=0x7FF), [b])
}

///|
test "when the pointer leaves too little for the packet in progress, it is given up" {
  let extractor = @tm.PacketExtractor::new()
  let a = telepacket(apid=1, count=1)
  let b = telepacket(apid=2, count=2)
  assert_eq(packets_from(extractor, a + b[0:5].to_owned(), fhp=0), [a])
  assert_eq(extractor.partial_length(), 5)
  // b needs three octets more, as its header says now that it is complete.
  let events = extractor.push_data_field((b[5:7].to_owned() + a)[:], fhp=2)
  assert_eq(
    extract_shown(events),
    "first header pointer 2 does not agree with the packet in progress, which needed 3 octets more; it was given up\npacket given up after 5 of 8 octets\npacket of 7 octets, apid 1",
  )
  assert_eq(extractor.partial_length(), 0)
}

///|
test "a packet that cannot be as short as the pointer says is given up" {
  let extractor = @tm.PacketExtractor::new()
  let b = telepacket(apid=2, count=2)
  feed(extractor, b[0:2].to_owned(), fhp=0)
  assert_eq(extractor.partial_length(), 2)
  let events = extractor.push_data_field((b[2:5].to_owned() + b)[:], fhp=3)
  assert_eq(
    extract_shown(events),
    "first header pointer 3 does not agree with the packet in progress, whose header is incomplete; it was given up\npacket given up after 2 octets, its header incomplete\npacket of 8 octets, apid 2",
  )
}

///|
test "an OID frame in the middle of a packet leaves the packet in progress alone" {
  let extractor = @tm.PacketExtractor::new()
  let long = telepacket(apid=5, count=20)
  feed(extractor, long[0:13].to_owned(), fhp=0)
  let idle : Bytes = b"\xFF\xFF\xFF\xFF\x6D\xB6\xD8\x61\x45\x1F\x11\xF1\x97"
  assert_eq(extractor.push_data_field(idle[:], fhp=0x7FE).length(), 0)
  assert_eq(extractor.partial_length(), 13)
  assert_eq(
    packets_from(extractor, long[13:].to_owned(), fhp=long.length() - 13),
    [long],
  )
}

///|
test "a continuation with no packet in progress is reported and discarded" {
  let extractor = @tm.PacketExtractor::new()
  let a = telepacket(apid=1, count=7)
  let events = extractor.push_data_field(a[:], fhp=0x7FF)
  assert_eq(
    extract_shown(events),
    "continuation of a packet that is not being received: 13 octets discarded",
  )
  assert_eq(extractor.partial_length(), 0)
  assert_eq(packets_from(extractor, a, fhp=0), [a])
}

///|
test "octets before the first packet of a data field are skipped and reported" {
  let extractor = @tm.PacketExtractor::new()
  let a = telepacket(apid=1, count=2)
  let events = extractor.push_data_field(
    (b"\xEE\xEE\xEE\xEE\xEE" + a)[:],
    fhp=5,
  )
  assert_eq(
    extract_shown(events),
    "5 octets skipped before the first packet that starts here\npacket of 8 octets, apid 1",
  )
}

///|
test "a first header pointer at or beyond the end of the data field discards it" {
  let extractor = @tm.PacketExtractor::new()
  let a = telepacket(apid=1, count=7)
  for fhp in [13, 100, 0x7FD] {
    let events = extractor.push_data_field(a[:], fhp~)
    assert_eq(
      extract_shown(events),
      "first header pointer \{fhp} is not within the data field of 13 octets; the data field was discarded",
    )
  }
  // At the end, the pointer does not agree with a packet that needs five octets.
  let long = telepacket(apid=2, count=12)
  feed(extractor, long[0:13].to_owned(), fhp=0)
  let events = extractor.push_data_field(a[:], fhp=13)
  assert_eq(
    extract_shown(events),
    "first header pointer 13 does not agree with the packet in progress, which needed 5 octets more; it was given up\npacket given up after 13 of 18 octets",
  )
  feed(extractor, long[0:13].to_owned(), fhp=0)
  let events = extractor.push_data_field(a[:], fhp=14)
  assert_eq(
    extract_shown(events),
    "first header pointer 14 is not within the data field of 13 octets; the data field was discarded\npacket given up after 13 of 18 octets",
  )
  assert_eq(extractor.partial_length(), 0)
}

///|
test "a wrong first header pointer is believed until the next one" {
  let extractor = @tm.PacketExtractor::new()
  let a = telepacket(apid=1, count=7)
  // Nothing tells that octet 3 is not the start of a packet: the octets from
  // there read as a header that asks for far more than the data field holds.
  let events = extractor.push_data_field(a[:], fhp=3)
  assert_eq(
    extract_shown(events),
    "3 octets skipped before the first packet that starts here",
  )
  assert_eq(extractor.partial_length(), 10)
  // The next pointer shows it: the "packet" would need 25184 octets more.
  let events = extractor.push_data_field(a[:], fhp=0)
  assert_eq(
    extract_shown(events),
    "first header pointer 0 does not agree with the packet in progress, which needed 25184 octets more; it was given up\npacket given up after 10 of 25194 octets\npacket of 13 octets, apid 1",
  )
}

///|
test "when the packet in progress does not agree with the pointer, the pointer is believed" {
  let extractor = @tm.PacketExtractor::new(deliver_incomplete=true)
  let long = telepacket(apid=5, count=12)
  let a = telepacket(apid=1, count=6)
  feed(extractor, long[0:13].to_owned(), fhp=0)
  // Three octets more, then a packet starts.
  let events = extractor.push_data_field(
    (b"\xEE\xEE\xEE" + a[0:10].to_owned())[:],
    fhp=3,
  )
  assert_eq(
    extract_shown(events),
    "first header pointer 3 does not agree with the packet in progress, which needed 5 octets more; it was given up\npacket given up after 13 of 18 octets\nincomplete packet of 13 octets",
  )
  assert_eq(extractor.partial_length(), 10)
  assert_eq(packets_from(extractor, a[10:].to_owned(), fhp=a.length() - 10), [a])
  feed(extractor, long[0:13].to_owned(), fhp=0)
  let events = extractor.push_data_field(a[:], fhp=0)
  assert_eq(
    extract_shown(events),
    "first header pointer 0 does not agree with the packet in progress, which needed 5 octets more; it was given up\npacket given up after 13 of 18 octets\nincomplete packet of 13 octets\npacket of 12 octets, apid 1",
  )
  feed(extractor, long[0:13].to_owned(), fhp=0)
  let events = extractor.push_data_field(a[:], fhp=0x7FF)
  assert_eq(
    extract_shown(events),
    "first header pointer 2047 does not agree with the packet in progress, which needed 5 octets more; it was given up\npacket given up after 13 of 18 octets\nincomplete packet of 13 octets",
  )
  assert_eq(extractor.partial_length(), 0)
}

///|
test "a packet longer than the maximum drops the rest of the data field with it" {
  let extractor = @tm.PacketExtractor::new(options={
    valid_versions: [0],
    max_packet_length: 100,
  })
  let big = telepacket(apid=1, count=94)
  let bigger = telepacket(apid=2, count=95)
  let a = telepacket(apid=3, count=1)
  assert_eq(big.length(), 100)
  assert_eq(bigger.length(), 101)
  let events = extractor.push_data_field(
    (bigger[0:10].to_owned() + a)[:],
    fhp=0,
  )
  assert_eq(
    extract_shown(events),
    "packet of 101 octets is longer than the 100 allowed; the rest of the data field was discarded",
  )
  assert_eq(extractor.partial_length(), 0)
  assert_eq(packets_from(extractor, big, fhp=0), [big])
  assert_eq(packets_from(extractor, a, fhp=0), [a])
}

///|
test "a length beyond the maximum is caught as soon as the header is complete" {
  let extractor = @tm.PacketExtractor::new(options={
    valid_versions: [0],
    max_packet_length: 100,
  })
  let bigger = telepacket(apid=2, count=95)
  let a = telepacket(apid=3, count=1)
  feed(extractor, bigger[0:4].to_owned(), fhp=0)
  let events = extractor.push_data_field(
    (bigger[4:].to_owned() + a)[:],
    fhp=bigger.length() - 4,
  )
  assert_eq(
    extract_shown(events),
    "packet of 101 octets is longer than the 100 allowed; the rest of the data field was discarded\npacket of 7 octets, apid 3",
  )
  assert_eq(extractor.partial_length(), 0)
}

///|
test "a packet of the maximum length comes out whole" {
  let extractor = @tm.PacketExtractor::new()
  let widest = @packet.PacketPrimaryHeader::new(
    apid=0x7FE,
    data_length=0xFFFF,
    sequence_count=0x3FFF,
  )
  let packet = widest.encode() +
    random_bytes({ state: 0x1234_5678_9ABC_DEF0, }, 65536)
  assert_eq(packet.length(), 65542)
  // Data fields of 1090 octets, as in a frame of 1115 octets.
  let packets : Array[Bytes] = []
  let mut position = 0
  while position < packet.length() {
    let take = (packet.length() - position).min(1090)
    packets.append(
      packets_from(
        extractor,
        packet[position:position + take].to_owned(),
        fhp=if position == 0 { 0 } else { 0x7FF },
      ),
    )
    position = position + take
  }
  assert_eq(packets, [packet])
  assert_eq(extractor.stats().packets, 1L)
}

///|
test "idle packets are counted and discarded" {
  let extractor = @tm.PacketExtractor::new()
  let idle = telepacket(apid=0x7FF, count=1)
  let long_idle = telepacket(apid=0x7FF, count=9)
  let a = telepacket(apid=1, count=1)
  let events = extractor.push_data_field(
    (idle + a + long_idle[0:6].to_owned())[:],
    fhp=0,
  )
  assert_eq(
    extract_shown(events),
    "packet of 7 octets, apid 1\n1 idle packet discarded",
  )
  let events = extractor.push_data_field(
    (long_idle[6:].to_owned() + idle)[:],
    fhp=9,
  )
  assert_eq(extract_shown(events), "2 idle packets discarded")
  assert_eq(extractor.stats().packets, 1L)
  assert_eq(extractor.stats().idle_packets, 3L)
}

///|
test "an idle packet given up is not reported" {
  let extractor = @tm.PacketExtractor::new(deliver_incomplete=true)
  feed(extractor, telepacket(apid=0x7FF, count=20)[0:13].to_owned(), fhp=0)
  assert_eq(extractor.partial_length(), 13)
  assert_eq(extractor.on_frame_loss().length(), 0)
  assert_eq(extractor.stats().abandoned_packets, 0L)
}

///|
test "a packet of a version that is not valid is skipped" {
  let extractor = @tm.PacketExtractor::new()
  let odd = versioned(version=3, apid=9, count=4)
  let a = telepacket(apid=1, count=1)
  assert_eq(odd.length(), 10)
  let events = extractor.push_data_field((odd + a)[:], fhp=0)
  assert_eq(
    extract_shown(events),
    "packet of version 3, which is not valid, of 10 octets; skipped\npacket of 7 octets, apid 1",
  )
  // One that runs on into the next data field is skipped just the same.
  let events = extractor.push_data_field(odd[0:8].to_owned()[:], fhp=0)
  assert_eq(
    extract_shown(events),
    "packet of version 3, which is not valid, of 10 octets; skipped",
  )
  assert_eq(extractor.partial_length(), 8)
  let events = extractor.push_data_field((odd[8:].to_owned() + a)[:], fhp=2)
  assert_eq(extract_shown(events), "packet of 7 octets, apid 1")
  assert_eq(extractor.stats().packets, 2L)
  assert_eq(extractor.stats().apids, [{ apid: 1, packets: 2L, }])
}

///|
test "the versions that are valid are a setting" {
  let extractor = @tm.PacketExtractor::new(options={
    valid_versions: [0, 1],
    max_packet_length: 65542,
  })
  let version_1 = versioned(version=1, apid=9, count=4)
  let version_2 = versioned(version=2, apid=9, count=4)
  let events = extractor.push_data_field((version_1 + version_2)[:], fhp=0)
  assert_eq(
    extract_shown(events),
    "packet of 10 octets, apid 9\npacket of version 2, which is not valid, of 10 octets; skipped",
  )
  // Also one that runs on into the next data field.
  feed(extractor, version_1[0:8].to_owned(), fhp=0)
  let events = extractor.push_data_field(
    version_1[8:].to_owned(),
    fhp=version_1.length() - 8,
  )
  assert_eq(extract_shown(events), "packet of 10 octets, apid 9")
  assert_eq(extractor.stats().apids, [{ apid: 9, packets: 2L, }])
}

///|
test "a frame loss gives the packet in progress up" {
  let extractor = @tm.PacketExtractor::new()
  assert_eq(extractor.on_frame_loss().length(), 0)
  let long = telepacket(apid=5, count=12)
  feed(extractor, long[0:13].to_owned(), fhp=0)
  let events = extractor.on_frame_loss()
  assert_eq(extract_shown(events), "packet given up after 13 of 18 octets")
  assert_eq(extractor.partial_length(), 0)
  assert_eq(extractor.on_frame_loss().length(), 0)
  assert_eq(extractor.stats().abandoned_packets, 1L)
  let a = telepacket(apid=1, count=1)
  let events = extractor.push_data_field(
    (b"\xEE\xEE\xEE\xEE\xEE\xEE" + a)[:],
    fhp=6,
  )
  assert_eq(
    extract_shown(events),
    "6 octets skipped before the first packet that starts here\npacket of 7 octets, apid 1",
  )
  let events = extractor.push_data_field(a[:], fhp=0x7FF)
  assert_eq(
    extract_shown(events),
    "continuation of a packet that is not being received: 7 octets discarded",
  )
}

///|
test "incomplete packets are reported when asked for" {
  let extractor = @tm.PacketExtractor::new(deliver_incomplete=true)
  let long = telepacket(apid=5, count=12)
  feed(extractor, long[0:13].to_owned(), fhp=0)
  let events = extractor.finish()
  assert_eq(events.length(), 2)
  match events[1] {
    IncompletePacket(octets~) => assert_eq(octets, long[0:13].to_owned())
    other => fail("expected the octets of the packet, got \{other}")
  }
  assert_eq(events[0].to_string(), "packet given up after 13 of 18 octets")
  assert_eq(extractor.finish().length(), 0)
  feed(extractor, long[0:3].to_owned(), fhp=0)
  let events = extractor.on_frame_loss()
  assert_eq(
    extract_shown(events),
    "packet given up after 3 octets, its header incomplete\nincomplete packet of 3 octets",
  )
}

///|
test "only the octets that were the packet's are delivered of a packet given up" {
  let extractor = @tm.PacketExtractor::new(deliver_incomplete=true)
  let long = telepacket(apid=5, count=12)
  feed(extractor, long[0:13].to_owned(), fhp=0)
  // The pointer says a packet starts after three octets, where five are
  // needed; what follows is too little for a header, and is held.
  let events = extractor.push_data_field(
    b"\xEE\xEE\xEE\x00\x00\x00\x00\x00"[:],
    fhp=3,
  )
  assert_eq(events.length(), 3)
  match events[2] {
    IncompletePacket(octets~) => assert_eq(octets, long[0:13].to_owned())
    other => fail("expected the octets of the packet, got \{other}")
  }
}

///|
test "a packet spread over frames keeps its octets when the extractor moves on" {
  let extractor = @tm.PacketExtractor::new()
  let long = telepacket(apid=5, count=8)
  let a = telepacket(apid=1, count=1)
  feed(extractor, long[0:13].to_owned(), fhp=0)
  let events = extractor.push_data_field((long[13:].to_owned() + a)[:], fhp=1)
  assert_eq(events.length(), 2)
  let packet = match events[0] {
    Packet(packet~) => packet
    other => fail("expected a packet, got \{other}")
  }
  assert_eq(packet.to_bytes(), long)
  assert_eq(packet.user_data().unwrap().to_owned(), pattern(8))
  feed(extractor, telepacket(apid=2, count=20)[0:13].to_owned(), fhp=0)
  extractor.reset()
  assert_eq(packet.to_bytes(), long)
}

///|
test "a packet within one data field is a view into it, not a copy" {
  let extractor = @tm.PacketExtractor::new()
  let a = telepacket(apid=1, count=6)
  let data = b"\xEE\xEE\xEE\xEE\xEE" + a + b"\xEE\xEE"
  let events = extractor.push_data_field(data[:], fhp=5)
  assert_eq(events.length(), 2)
  let packet = match events[1] {
    Packet(packet~) => packet
    other => fail("expected a packet, got \{other}")
  }
  assert_eq(packet.as_bytes().to_owned(), a)
  assert_eq(packet.as_bytes().start_offset(), 5)
  assert_eq(packet.as_bytes().data(), data)
}

///|
test "the statistics count packets, idle packets and packets given up" {
  let extractor = @tm.PacketExtractor::new()
  let a = telepacket(apid=3, count=1)
  let b = telepacket(apid=1, count=9)
  let idle = telepacket(apid=0x7FF, count=1)
  feed(extractor, a + a + idle, fhp=0)
  feed(extractor, b, fhp=0)
  feed(extractor, b[0:13].to_owned(), fhp=0)
  ignore(extractor.on_frame_loss())
  assert_eq(extractor.stats(), {
    packets: 3L,
    idle_packets: 1L,
    abandoned_packets: 1L,
    apids: [{ apid: 1, packets: 1L, }, { apid: 3, packets: 2L, }],
  })
  assert_eq(
    extractor.stats().to_string(),
    "3 packets extracted, 1 idle packet discarded, 1 packet given up; apid 1: 1 packet; apid 3: 2 packets",
  )
  assert_eq(
    extractor.to_string(),
    "packet extractor; incomplete packets not delivered; 3 packets",
  )
  extractor.reset()
  assert_eq(extractor.partial_length(), 0)
  assert_eq(extractor.stats(), {
    packets: 0L,
    idle_packets: 0L,
    abandoned_packets: 0L,
    apids: [],
  })
}

///|
test "a header that is spread over three data fields is read once it is complete" {
  let extractor = @tm.PacketExtractor::new()
  let b = telepacket(apid=2, count=2)
  let a = telepacket(apid=1, count=1)
  // Data fields of four octets, as in a frame of 21 octets with a secondary
  // header and an operational control field: the first octet of b, after
  // three octets of a packet that is not being received.
  let events = extractor.push_data_field(
    (b"\xEE\xEE\xEE" + b[0:1].to_owned())[:],
    fhp=3,
  )
  assert_eq(
    extract_shown(events),
    "3 octets skipped before the first packet that starts here",
  )
  // Four more octets of b: five, still less than a header, and nothing starts.
  assert_eq(
    extractor.push_data_field(b[1:5].to_owned()[:], fhp=0x7FF).length(),
    0,
  )
  assert_eq(extractor.partial_length(), 5)
  // The rest of b, then the first octet of a.
  let events = extractor.push_data_field(
    (b[5:8].to_owned() + a[0:1].to_owned())[:],
    fhp=3,
  )
  assert_eq(extract_shown(events), "packet of 8 octets, apid 2")
  assert_eq(extractor.partial_length(), 1)
  assert_eq(
    extractor.push_data_field(a[1:5].to_owned()[:], fhp=0x7FF).length(),
    0,
  )
  assert_eq(extractor.partial_length(), 5)
  // The rest of a fills a data field of its own.
  let events = extractor.push_data_field(a[5:7].to_owned()[:], fhp=2)
  assert_eq(extract_shown(events), "packet of 7 octets, apid 1")
  assert_eq(extractor.partial_length(), 0)
  assert_eq(extractor.stats().abandoned_packets, 0L)
}

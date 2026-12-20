// Copyright 2026 Mr-Shi123
// SPDX-License-Identifier: Apache-2.0

///|
test "CDS decoding agrees with spacepackets 0.32.0 on 1000 time codes" {
  assert_eq(cds_vectors.length(), 1000)
  for vector in cds_vectors {
    let (wire, ccsds_day, ms_of_day, unix_millis, date, clock, day_of_year) = vector
    let (stamp, consumed) = @timecode.CdsTime::decode(wire[:])
    assert_eq(consumed, 7)
    assert_eq(stamp.day.reinterpret_as_int(), ccsds_day)
    assert_eq(stamp.ms_of_day.reinterpret_as_int(), ms_of_day)
    // The count from the epoch is the days times 86,400,000 plus the time of
    // day, and 1958-01-01 is 4383 days before 1970-01-01.
    assert_eq(
      stamp.to_milliseconds_since_epoch(),
      ccsds_day.to_int64() * 86400000L + ms_of_day.to_int64(),
    )
    assert_eq(stamp.to_unix_milliseconds(), unix_millis)
    assert_eq(stamp.to_unix_nanoseconds(), unix_millis * 1000000L)
    // The date comes out of the reference implementation's own calendar.
    assert_eq(stamp.to_civil_date().to_string(), date)
    assert_eq(stamp.to_civil_date().to_day_of_year(), day_of_year)
    assert_eq(stamp.to_string(), "CDS \{date}T\{clock} UTC")
    // Encoding gives back the octets of the reference implementation, from
    // the decoded time code and from one built of its parts.
    assert_eq(stamp.encode(), wire)
    assert_eq(
      @timecode.CdsTime::new(
        layout=stamp.layout,
        day=stamp.day,
        ms_of_day=stamp.ms_of_day,
      ),
      stamp,
    )
    // Without its P-field, the time code is the last six octets.
    let (bare, consumed_bare) = @timecode.CdsTime::decode(
      wire[1:],
      layout=@timecode.CdsLayout::new(),
    )
    assert_eq(consumed_bare, 6)
    assert_eq(bare.encode(), wire[1:].to_owned())
    assert_eq(bare.day, stamp.day)
    assert_eq(bare.ms_of_day, stamp.ms_of_day)
  }
}

///|
test "CUC conversions agree with a second calculation on 500 time codes" {
  assert_eq(cuc_vectors.length(), 500)
  // The vectors cover all 77 layouts, 7 lengths of basic time times 11 of
  // fractional time, and have counts that do
  // not fit in 64 bits in each conversion.
  let layouts : Array[Int32] = []
  let mut no_millis = 0
  let mut no_unix = 0
  let mut no_unix_nanos = 0
  let agency_epoch = @timecode.TimeEpoch::Agency(unix_millis=-631152000000L)
  for vector in cuc_vectors {
    let (
      wire,
      basic_octets,
      fractional_octets,
      agency,
      mission_bits,
      basic,
      millis,
      nanos,
      unix_millis,
      unix_nanos,
    ) = vector
    let (stamp, consumed) = @timecode.CucTime::decode(
      wire[:],
      agency_epoch_unix_millis=-631152000000L,
    )
    assert_eq(consumed, wire.length())
    assert_eq(stamp.length(), wire.length())
    assert_eq(stamp.layout.basic_octets, basic_octets)
    assert_eq(stamp.layout.fractional_octets, fractional_octets)
    assert_eq(stamp.basic, basic)
    assert_eq(
      stamp.fractional,
      wire[wire.length() - fractional_octets:].to_owned(),
    )
    assert_eq(stamp.mission_bits, mission_bits)
    assert_eq(stamp.layout.epoch == agency_epoch, agency == 1)
    layouts.push(basic_octets * 16 + fractional_octets)
    match millis {
      None => no_millis = no_millis + 1
      Some(_) => ()
    }
    match unix_millis {
      None => no_unix = no_unix + 1
      Some(_) => ()
    }
    match unix_nanos {
      None => no_unix_nanos = no_unix_nanos + 1
      Some(_) => ()
    }
    expect_int64(() => stamp.to_milliseconds_since_epoch(), millis)
    expect_int64(() => stamp.to_nanoseconds_since_epoch(), nanos)
    expect_int64(
      () => stamp.to_unix_milliseconds(tai_minus_utc_seconds=37),
      unix_millis,
    )
    expect_int64(
      () => stamp.to_unix_nanoseconds(tai_minus_utc_seconds=37),
      unix_nanos,
    )
    // Every time code encodes back to the octets it came from, whichever way
    // its P-field counts the lengths.
    assert_eq(stamp.encode(), wire)
  }
  layouts.sort()
  let mut distinct = 0
  let mut previous = -1
  for layout in layouts {
    if layout != previous {
      distinct = distinct + 1
      previous = layout
    }
  }
  assert_eq(distinct, 77)
  assert_true(no_millis > 0)
  assert_true(no_unix > 0)
  assert_true(no_unix_nanos > 0)
}

///|
/// Runs `f`, which must give `expected`: the value, or `Overflow` for `None`.
fn expect_int64(
  f : () -> Int64 raise @timecode.TimecodeError,
  expected : Int64?,
) -> Unit raise {
  try f() catch {
    @timecode.TimecodeError::Overflow => assert_eq(expected, None)
    other => fail("expected a value, got error: \{other}")
  } noraise {
    value => assert_eq(Some(value), expected)
  }
}

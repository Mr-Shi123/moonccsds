// Copyright 2026 Mr-Shi123
// SPDX-License-Identifier: Apache-2.0

///|
test "explicit layouts have the same limits as their constructors" {
  let cuc : @timecode.CucLayout = {
    basic_octets: 8,
    fractional_octets: 0,
    epoch: Ccsds,
  }
  expect_error(
    () => ignore(@timecode.CucTime::decode(b""[:], layout=cuc)),
    "time code: basic_octets is 8, allowed range is 1 to 7",
  )
  expect_error(
    () => ignore(@timecode.CucTime::new(layout=cuc, basic=0UL)),
    "time code: basic_octets is 8, allowed range is 1 to 7",
  )
  let cds : @timecode.CdsLayout = {
    day_bits: -32,
    epoch: Ccsds,
    submillisecond_segment: Absent,
  }
  expect_error(
    () => ignore(@timecode.CdsTime::decode(b""[:], layout=cds)),
    "time code: day_bits is -32, allowed range is 16 to 24",
  )
  expect_error(
    () => ignore(@timecode.CdsTime::new(layout=cds, day=0U, ms_of_day=0U)),
    "time code: day_bits is -32, allowed range is 16 to 24",
  )
  let ccs : @timecode.CcsLayout = { calendar: MonthAndDay, resolution: -7, }
  expect_error(
    () => ignore(@timecode.CcsTime::decode(b""[:], layout=ccs)),
    "time code: resolution is -7, allowed range is 0 to 6",
  )
  let invalid_date : @timecode.CivilDate = { year: 2026, month: 2, day: 29, }
  let normal = @timecode.CcsLayout::new()
  expect_error(
    () => {
      ignore(
        @timecode.CcsTime::new(
          layout=normal,
          date=invalid_date,
          hour=0,
          minute=0,
          second=0,
        ),
      )
    },
    "time code: day is 29, allowed range is 1 to 28",
  )
}

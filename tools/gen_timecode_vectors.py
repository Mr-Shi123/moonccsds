#!/usr/bin/env python3
"""Generate MoonBit test vectors for time codes.

The vectors are written as a MoonBit source file so that the tests need no
file access and run on every backend. The file holds three tables.

``cds_vectors``
    Seven-octet CDS time codes packed by the Python reference implementation
    ``spacepackets`` (PyPI, Apache-2.0, see ``tools/requirements.txt``), with
    the days and milliseconds of day it reads back, the Unix milliseconds it
    computes, and the date and time of day it converts them to. The reference
    implementation subtracts the time of day instead of adding it for dates
    before 1970, so every vector is on or after 1970-01-01; the time codes
    before that are hand-computed in ``cds_test.mbt``.

``cuc_vectors``
    CUC time codes of every layout, with the milliseconds and nanoseconds
    since the epoch computed with Python integers. The reference
    implementation has no CUC support, so this table is a second, independent
    calculation: Python multiplies with arbitrary precision where the library
    works with 64-bit integers. The P-field splits the lengths between its two
    octets in more than one of the ways the standard allows, and some entries
    carry a fraction that only rounds down correctly when the octets beyond
    the eighth are taken into account.

``ccs_vectors``
    CCS time codes of both calendar variations and every resolution, packed
    from moments chosen here, with the Unix milliseconds and nanoseconds and
    the day of the year that Python's ``datetime`` computes for them. Neither
    the reference implementation nor the library's calendar is consulted:
    ``datetime`` keeps the proleptic Gregorian calendar in its own way, so
    this table cross-checks the library's calendar from the year 1 to 9999,
    around the leap days of the years divisible by 100, and at both ends of
    the range of 64-bit nanoseconds.

Usage:
    python tools/gen_timecode_vectors.py timecode/timecode_vectors_test.mbt

Run ``moon fmt`` afterwards; the formatter re-wraps long lines.
"""

import datetime
import json
import random
import sys

CDS_COUNT = 1000
CUC_COUNT = 500
CCS_COUNT = 500
SEED = 20261219
CCSDS_EPOCH_UNIX_DAYS = 4383
MS_PER_DAY = 86_400_000
MS_PER_SECOND = 1000
NS_PER_SECOND = 1_000_000_000
I64_MIN = -(2**63)
I64_MAX = 2**63 - 1
TAI_MINUS_UTC_SECONDS = 37
# Where the vectors put the agency-defined epoch: 1950-01-01, 2922 days
# before the CCSDS epoch.
AGENCY_EPOCH_UNIX_MILLIS = -(7305 * MS_PER_DAY)


def checked(value):
    return value if I64_MIN <= value <= I64_MAX else None


def option(value):
    """An ``Int64?`` literal: ``Some(..)`` when the value fits, else ``None``."""
    if value is not None:
        return f"Some({value:d}L)"
    return "None"


def cds_cases(rng):
    """Days on or after 1970-01-01: calendar edge cases first, then random."""
    unix = datetime.datetime(1970, 1, 1, tzinfo=datetime.timezone.utc)
    dates = [
        datetime.datetime(1970, 1, 1, tzinfo=datetime.timezone.utc),
        datetime.datetime(1970, 1, 2, tzinfo=datetime.timezone.utc),
        datetime.datetime(1972, 2, 29, tzinfo=datetime.timezone.utc),
        datetime.datetime(2000, 2, 29, tzinfo=datetime.timezone.utc),
        datetime.datetime(2000, 3, 1, tzinfo=datetime.timezone.utc),
        datetime.datetime(2016, 2, 29, tzinfo=datetime.timezone.utc),
        datetime.datetime(2016, 12, 31, tzinfo=datetime.timezone.utc),
        datetime.datetime(2017, 1, 1, tzinfo=datetime.timezone.utc),
        datetime.datetime(2024, 2, 29, tzinfo=datetime.timezone.utc),
        datetime.datetime(2100, 2, 28, tzinfo=datetime.timezone.utc),
        datetime.datetime(2100, 3, 1, tzinfo=datetime.timezone.utc),
    ]
    # 16 bits of days reach 2137-06-06.
    days = [(date - unix).days + CCSDS_EPOCH_UNIX_DAYS for date in dates]
    assert all(0 <= day <= 0xFFFF for day in days)
    times = [0, 1, 86_399_998, 86_399_999, 43_199_999, 43_200_000]
    cases = [(day, ms) for day in days for ms in times]
    while len(cases) < CDS_COUNT:
        cases.append((rng.randint(CCSDS_EPOCH_UNIX_DAYS, 0xFFFF), rng.randint(0, MS_PER_DAY - 1)))
    return cases[:CDS_COUNT]


def cds_rows(rng):
    from spacepackets.ccsds.time.cds import CdsShortTimestamp

    unix = datetime.datetime(1970, 1, 1, tzinfo=datetime.timezone.utc)
    one_millisecond = datetime.timedelta(milliseconds=1)
    rows = []
    for ccsds_days, ms_of_day in cds_cases(rng):
        stamp = CdsShortTimestamp(ccsds_days=ccsds_days, ms_of_day=ms_of_day)
        octets = stamp.pack()
        assert octets[0] == 0x40 and len(octets) == 7
        # What the reference implementation makes of the time code.
        unix_millis = round(stamp.as_unix_seconds() * 1000)
        moment = stamp.as_datetime()
        assert unix_millis == (ccsds_days - CCSDS_EPOCH_UNIX_DAYS) * MS_PER_DAY + ms_of_day
        assert (moment - unix) // one_millisecond == unix_millis
        date = moment.strftime("%Y-%m-%d")
        clock = moment.strftime("%H:%M:%S.%f")[:12]
        days_of_year = moment.timetuple().tm_yday
        rows.append([
            octets.hex(), ccsds_days, ms_of_day, unix_millis, date, clock, days_of_year,
        ])
    return rows


def cuc_preamble(basic_octets, fractional_octets, agency, mission_bits, split):
    """The P-field octets. A first octet that counts `a` octets of basic time
    and `f` of fractional time and an extension octet that adds `x` and `y`
    stands for `a + x + 1` and `f + y` octets, whichever way the total is
    split."""
    tci = 0b010 if agency else 0b001
    extended = basic_octets > 4 or fractional_octets > 3 or mission_bits != 0
    if split == 0:
        # As much as fits in the first octet.
        basic_in_first = min(basic_octets - 1, 3)
        fractional_in_first = min(fractional_octets, 3)
    elif split == 1:
        # As little as the extension octet can carry.
        basic_in_first = max(basic_octets - 4, 0)
        fractional_in_first = max(fractional_octets - 7, 0)
        extended = True
    else:
        # An extension octet that adds nothing.
        basic_in_first = min(basic_octets - 1, 3)
        fractional_in_first = min(fractional_octets, 3)
        extended = True
    assert 0 <= basic_in_first <= 3 and 0 <= fractional_in_first <= 3
    first = 0x80 if extended else 0
    octets = [first | (tci << 4) | (basic_in_first << 2) | fractional_in_first]
    if extended:
        basic_extra = basic_octets - 1 - basic_in_first
        fractional_extra = fractional_octets - fractional_in_first
        assert 0 <= basic_extra <= 3 and 0 <= fractional_extra <= 7
        octets.append(basic_extra << 5 | fractional_extra << 2 | mission_bits)
    return bytes(octets)


def cuc_cases(rng):
    """(basic octets, fractional octets, octets of the fraction, agency epoch,
    mission bits, split of the P-field), edge cases first."""
    cases = []

    def add(basic_octets, basic, fraction, agency=False, mission=0, split=0):
        cases.append(
            (
                basic_octets,
                len(fraction),
                basic.to_bytes(basic_octets, "big") + fraction,
                agency,
                mission,
                split,
            )
        )

    # The largest basic time, with and without a fraction.
    for fractional_octets in [0, 1, 3, 8, 9, 10]:
        add(7, 2**56 - 1, b"\xff" * fractional_octets)
    # The last basic times whose milliseconds and nanoseconds still fit, and
    # the first fraction that tips each over.
    for basic, fraction in [
        (9_223_372_036_854_775, b"\x00"),
        (9_223_372_036_854_775, b"\xce"),
        (9_223_372_036_854_775, b"\xcf"),
        (9_223_372_036_854_775, b"\x80\x00"),
        (9_223_372_036_854_775, b"\x80\x00\x00\x00"),
        (9_223_372_036_854_776, b"\x00"),
    ]:
        add(7, basic, fraction)
    for basic, fraction in [
        (9_223_372_036, b"\x00"),
        (9_223_372_036, b"\x02"),
        (9_223_372_036, b"\xe0"),
        (9_223_372_036, b"\x00\x00\x00\x00\x40"),
        (9_223_372_037, b"\x00"),
    ]:
        add(5, basic, fraction)
    # The start of the epoch.
    add(1, 0, b"")
    add(4, 0, b"\x00\x01")
    add(4, 0, b"\xff\xff")
    add(2, 255, b"\xff")
    # Fractions of nine and ten octets whose last octets carry into the
    # result; without them the product would be cut off one unit lower.
    carried = 0
    for fractional_octets in [9, 10]:
        for odd, exponent in [(125, 3), (1953125, 9)]:
            # A fraction of eight octets `high` whose product with 10^exp
            # leaves 2^(64 - exp) before the next multiple of 2^64, so that
            # the octets after it decide which side of the binary point the
            # product ends on.
            modulus = 2 ** (64 - exponent)
            base = -pow(odd, -1, modulus) % modulus
            for _ in range(3):
                high = (base + rng.randrange(2**exponent) * modulus) % 2**64
                for tail in [255, 128, 1]:
                    fraction = high.to_bytes(8, "big") + bytes([tail] * (fractional_octets - 8))
                    carried += carries(fraction, 10**exponent)
                    add(4, 0, fraction)
    assert carried >= 20, carried
    # Every layout, with and without an agency epoch and mission bits.
    for basic_octets in range(1, 8):
        for fractional_octets in range(0, 11):
            add(
                basic_octets,
                rng.randrange(2 ** (8 * basic_octets)),
                rng.randbytes(fractional_octets),
                agency=bool(rng.getrandbits(1)),
                mission=rng.randint(0, 3),
                split=rng.randint(0, 2),
            )
    while len(cases) < CUC_COUNT:
        basic_octets = rng.randint(1, 7)
        add(
            basic_octets,
            rng.randrange(2 ** (8 * basic_octets)),
            rng.randbytes(rng.randint(0, 10)),
            agency=bool(rng.getrandbits(1)),
            mission=rng.randint(0, 3),
            split=rng.randint(0, 2),
        )
    return cases[:CUC_COUNT]


def carries(fraction, multiplier):
    """True when cutting the product off needs the octets beyond the eighth."""
    octets = len(fraction)
    assert octets > 8
    whole = int.from_bytes(fraction, "big") * multiplier >> (8 * octets)
    top_only = int.from_bytes(fraction[:8], "big") * multiplier >> 64
    return whole != top_only


def cuc_rows(rng):
    rows = []
    for basic_octets, fractional_octets, field, agency, mission, split in cuc_cases(rng):
        basic = int.from_bytes(field[:basic_octets], "big")
        fraction = field[basic_octets:]
        preamble = cuc_preamble(basic_octets, fractional_octets, agency, mission, split)
        octets = preamble + field
        bits = 8 * fractional_octets
        value = int.from_bytes(fraction, "big")
        millis = basic * MS_PER_SECOND + (value * MS_PER_SECOND >> bits)
        nanos = basic * NS_PER_SECOND + (value * NS_PER_SECOND >> bits)
        epoch = AGENCY_EPOCH_UNIX_MILLIS if agency else -CCSDS_EPOCH_UNIX_DAYS * MS_PER_DAY
        unix_millis = millis + epoch - TAI_MINUS_UTC_SECONDS * 1000
        unix_nanos = nanos + (epoch - TAI_MINUS_UTC_SECONDS * 1000) * 10**6
        rows.append([
            octets.hex(), basic_octets, fractional_octets, int(agency), mission, basic,
            checked(millis), checked(nanos), checked(unix_millis), checked(unix_nanos),
        ])
    return rows


def bcd(value):
    """A number below 100 as two decimal digits in one octet."""
    assert 0 <= value <= 99, value
    return (value // 10 << 4) | value % 10


def ccs_cases(rng):
    """(moment, resolution, subsecond octets) of CCS time codes: calendar edge
    cases in every resolution first, then random moments of the whole range
    of years."""
    first = datetime.datetime(1, 1, 1)
    last = datetime.datetime(9999, 12, 31, 23, 59, 59)
    dates = [
        datetime.datetime(1, 1, 1),
        datetime.datetime(4, 2, 29),
        datetime.datetime(100, 3, 1),
        datetime.datetime(400, 2, 29),
        datetime.datetime(1582, 10, 15),
        datetime.datetime(1600, 2, 29),
        # The first and the last moment 64 bits of nanoseconds reach.
        datetime.datetime(1677, 9, 21, 0, 12, 43),
        datetime.datetime(1700, 3, 1),
        datetime.datetime(1900, 2, 28, 23, 59, 59),
        datetime.datetime(1900, 3, 1),
        datetime.datetime(1958, 1, 1),
        datetime.datetime(1970, 1, 1),
        datetime.datetime(2000, 2, 29),
        datetime.datetime(2016, 12, 31, 23, 59, 59),
        datetime.datetime(2024, 2, 29),
        datetime.datetime(2100, 3, 1),
        datetime.datetime(2262, 4, 11, 23, 47, 16),
        datetime.datetime(2400, 2, 29),
        last,
    ]

    def subseconds(resolution):
        return bytes(bcd(rng.randrange(100)) for _ in range(resolution))

    cases = [
        (date, resolution, subseconds(resolution))
        for date in dates
        for resolution in range(7)
    ]
    span = (last - first).days * 86400 + 86399
    while len(cases) < CCS_COUNT:
        resolution = rng.randint(0, 6)
        cases.append(
            (
                first + datetime.timedelta(seconds=rng.randrange(span)),
                resolution,
                subseconds(resolution),
            )
        )
    return cases[:CCS_COUNT]


def ccs_rows(rng):
    """The ``ccs_vectors`` table. The calendar variation alternates, so that
    both appear with every edge-case date."""
    unix = datetime.datetime(1970, 1, 1)
    rows = []
    for index, (moment, resolution, sub) in enumerate(ccs_cases(rng)):
        by_day_of_year = index % 2 == 1
        day_of_year = moment.timetuple().tm_yday
        octets = bytes(
            [0x50 | (by_day_of_year << 3) | resolution]
            + [bcd(moment.year // 100), bcd(moment.year % 100)]
            + (
                [bcd(day_of_year // 100), bcd(day_of_year % 100)]
                if by_day_of_year
                else [bcd(moment.month), bcd(moment.day)]
            )
            + [bcd(moment.hour), bcd(moment.minute), bcd(moment.second)]
        ) + sub
        # The octets come back as the moment they were made of, whichever
        # segments they carry.
        read_back = datetime.datetime(
            moment.year,
            1 if by_day_of_year else moment.month,
            1 if by_day_of_year else moment.day,
            moment.hour,
            moment.minute,
            moment.second,
        ) + datetime.timedelta(days=day_of_year - 1 if by_day_of_year else 0)
        assert read_back == moment
        seconds = (moment - unix).days * 86400 + moment.hour * 3600
        seconds += moment.minute * 60 + moment.second
        digits = "".join(f"{octet >> 4}{octet & 0x0F}" for octet in sub)
        unix_millis = seconds * 1000 + int((digits + "000")[:3])
        unix_nanos = seconds * 10**9 + int((digits + "000000000")[:9])
        date = f"{moment.year:04d}-{moment.month:02d}-{moment.day:02d}"
        rows.append([octets.hex(), unix_millis, checked(unix_nanos), date, day_of_year])
    return rows


def vectors():
    rng = random.Random(SEED)
    return {"cds": cds_rows(rng), "cuc": cuc_rows(rng), "ccs": ccs_rows(rng)}


def moonbit_bytes(wire):
    return 'b"' + "".join(f"\\x{b:02X}" for b in bytes.fromhex(wire)) + '"'


def render(data):
    return TEMPLATE.format(
        cds_count=len(data["cds"]),
        cds_lines="\n".join(
            "  ({}, {:d}, {:d}, {:d}L, {}, {}, {:d}),".format(
                moonbit_bytes(wire), days, ms, unix, json.dumps(date), json.dumps(clock), doy,
            )
            for wire, days, ms, unix, date, clock, doy in data["cds"]
        ),
        cuc_count=len(data["cuc"]),
        cuc_lines="\n".join(
            "  ({}, {:d}, {:d}, {:d}, {:d}, {:d}UL, {}, {}, {}, {}),".format(
                moonbit_bytes(wire), basic_size, frac_size, agency, mission, basic,
                option(ms), option(ns), option(unix_ms), option(unix_ns),
            )
            for wire, basic_size, frac_size, agency, mission, basic, ms, ns, unix_ms, unix_ns
            in data["cuc"]
        ),
        ccs_count=len(data["ccs"]),
        ccs_lines="\n".join(
            "  ({}, {:d}L, {}, {}, {:d}),".format(
                moonbit_bytes(wire), ms, option(ns), json.dumps(date), doy,
            )
            for wire, ms, ns, date, doy in data["ccs"]
        ),
        agency_epoch_unix_millis=AGENCY_EPOCH_UNIX_MILLIS,
        seed=SEED,
    )


def main():
    if len(sys.argv) != 2:
        sys.exit(__doc__)
    text = render(vectors())
    with open(sys.argv[1], "w", encoding="utf-8", newline="\n") as out:
        out.write(text)


TEMPLATE = """\
// Copyright 2026 Mr-Shi123
// SPDX-License-Identifier: Apache-2.0
//
// GENERATED FILE - DO NOT EDIT. Regenerate with
//     python tools/gen_timecode_vectors.py timecode/timecode_vectors_test.mbt
// followed by `moon fmt`.
//
// Seeded with {seed}, so every run produces the same file. The CDS vectors
// come from the Python reference implementation spacepackets 0.32.0 (PyPI,
// Apache-2.0); the CUC vectors are computed with Python integers and the CCS
// vectors with Python's calendar. See the script for what each column holds.

///|
/// (time code, CCSDS days, milliseconds of day, Unix milliseconds, date, time
/// of day, day of the year) of {cds_count} seven-octet CDS time codes, as the
/// reference implementation packs and reads them. All lie on or after
/// 1970-01-01, because the reference implementation goes wrong before it.
let cds_vectors : Array[(Bytes, Int, Int, Int64, String, String, Int)] = [
{cds_lines}
]

///|
/// (time code, octets of basic time, octets of fractional time, 1 for an
/// agency-defined epoch, mission bits of the P-field, basic time,
/// milliseconds since the epoch, nanoseconds since the epoch, Unix
/// milliseconds and Unix nanoseconds with a TAI - UTC offset of 37 seconds),
/// for {cuc_count} CUC
/// time codes. A count that does not fit in 64 bits is `None`. The
/// agency-defined epoch is {agency_epoch_unix_millis} milliseconds from the
/// Unix epoch.
let cuc_vectors : Array[
  (Bytes, Int, Int, Int, Int, UInt64, Int64?, Int64?, Int64?, Int64?),
] = [
{cuc_lines}
]

///|
/// (time code, Unix milliseconds, Unix nanoseconds, date, day of the year)
/// of {ccs_count} CCS time codes of both calendar variations and every
/// resolution, as Python's datetime converts them. A nanosecond count that
/// does not fit in 64 bits is `None`.
let ccs_vectors : Array[(Bytes, Int64, Int64?, String, Int32)] = [
{ccs_lines}
]
"""


if __name__ == "__main__":
    main()

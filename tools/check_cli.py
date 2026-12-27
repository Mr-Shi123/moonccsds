#!/usr/bin/env python3
# Copyright 2026 Mr-Shi123
# SPDX-License-Identifier: Apache-2.0
"""Build the native CLI and exercise it as a subprocess, including binary stdin."""

import binascii
import json
from pathlib import Path
import struct
import subprocess

ROOT = Path(__file__).resolve().parents[1]
PACKAGE = "cmd/moonccsds"
SAMPLE = "examples/data/sample.tm"
LENGTH = ["--frame-length", "1115"]
BUILD_DIR = ROOT / "_build/native/debug/build" / PACKAGE


def run(*args, data=b"", code=0):
    result = subprocess.run(
        [EXE, *args], cwd=ROOT, input=data, capture_output=True, timeout=30
    )
    assert result.returncode == code, (args, result.returncode, result.stderr)
    if code:
        assert result.stderr, args
    else:
        assert not result.stderr, (args, result.stderr)
    return result.stdout.decode("utf-8").splitlines()


def tiny_frame(data, *, scid=7, secondary=True, count=0, version=0):
    """One complete space packet fills a frame without a secondary frame header."""
    packet_id = (int(secondary) << 11) | 42
    packet = struct.pack(">HHH", packet_id, 0xC000, len(data) - 1) + data
    header = struct.pack(">HBBH", version << 14 | scid << 4, count, count, 0x1800)
    body = header + packet
    return bytes.fromhex("1acffc1d") + body + struct.pack(">H", binascii.crc_hqx(body, 0xFFFF))


def check_options():
    assert "packets" in "\n".join(run("--help"))
    assert "--frame-length" in "\n".join(run("packets", "--help"))
    for args in [
        [], ["invalid"], ["frames"], ["packets", "a", "b", *LENGTH],
        ["stats", "--frame-length", "8"], ["stats", "--frame-length", "2049"],
        ["packets", "--frame-length", "not-a-number"], ["frames", *LENGTH, "--bogus"],
        *[["packets", *LENGTH, key, value] for key, value in [
            ("--vcid", "8"), ("--scid", "1024"), ("--apid", "2048"),
            ("--payload", "base64"), ("--time", "gps"),
            ("--max-packet-length", "6"), ("--max-packet-length", "65543"),
            ("--secondary-header-length", "-1"),
        ]],
    ]:
        assert run(*args, code=2) == []
    assert run("stats", "examples/data/does-not-exist.tm", *LENGTH, code=1) == []


def check_wire():
    # CDS day 1, 1000 ms, one extra mission-header octet and a binary payload.
    wire = tiny_frame(bytes.fromhex("400001000003e8ff000a0d1aff"))
    size = ["--frame-length", str(len(wire) - 4)]
    rows = run("packets", *size, "--time", "cds", "--secondary-header-length", "8",
               "--payload", "hex", data=wire)
    row = json.loads(rows[0])
    assert "1958-01-02T00:00:01" in row["time"]
    assert row["payload"] == "000a0d1aff"
    run("packets", *size, "--time", "cuc", data=wire, code=1)
    bad_time = run("packets", *size, "--time", "cuc", "--secondary-header-length", "8",
                   "--payload", "hex", data=wire, code=1)
    row = json.loads(bad_time[0])
    assert row["time"] is None and row["payload"] == "000a0d1aff"
    run("packets", *size, "--time", "cds", "--secondary-header-length", "6",
        data=wire, code=1)
    other = tiny_frame(b"x" * 13, scid=1023, secondary=False)
    assert len(run("packets", *size, data=wire + other)) == 2
    raw = wire[4:-2] + other[4:-2]
    lines = run("frames", "--no-asm", "--no-fecf", "--frame-length", "25", data=raw)
    assert [json.loads(line)["offset"] for line in lines] == [0, 25]
    invalid = tiny_frame(b"x" * 13, version=1)
    assert json.loads(run("stats", *size, data=invalid, code=1)[0])["rejected"] == 1
    for bad in [b"", b"noise", wire[:-1], b"x" + wire, wire + wire, wire + b"x"]:
        run("packets", *size, data=bad, code=1)
    broken = wire[:-1] + bytes([wire[-1] ^ 1])
    for prefix, skipped in [(broken, len(broken)), (b"x" + invalid, 1)]:
        stats = json.loads(run("stats", *size, data=prefix + wire, code=1)[0])
        assert stats["sync"]["skipped_bytes"] == skipped, stats
        assert (stats["accepted"], stats["rejected"]) == (1, 1)
    after = tiny_frame(b"x" * 13, count=2, secondary=False)
    stats = json.loads(run("stats", *size, data=wire + broken + after, code=1)[0])
    assert stats["accepted"] == 2 and stats["crc_failures"] == 1
    assert stats["lost_frames"] == 1 and stats["virtual_channels"][0]["lost_frames"] == 1
    assert stats["sync"]["lost"] == 1 and stats["sync"]["resumed"] == 1
    assert stats["sync"]["skipped_bytes"] == len(wire)
    assert len(run("packets", *size, data=wire + broken + after, code=1)) == 2
    # Cross multiple read boundaries and wrap both 8-bit frame counts.
    stream = b"".join(tiny_frame(b"x" * 13, count=i % 256) for i in range(5000))
    stats = json.loads(run("stats", *size, data=stream)[0])
    assert stats["bytes"] == len(stream) and stats["lost_frames"] == 0
    assert stats["frames"] == stats["packets"] == 5000


def check_sample():
    expected = (ROOT / "examples/data/sample.expected.jsonl").read_text(encoding="utf-8").splitlines()
    actual = subprocess.check_output(
        ["moon", "run", PACKAGE, "--target", "native", "--", "packets", SAMPLE, *LENGTH],
        cwd=ROOT, timeout=90,
    ).decode("utf-8").splitlines()
    assert actual == expected, actual
    sample = (ROOT / SAMPLE).read_bytes()
    assert run("packets", *LENGTH, data=sample) == expected
    assert run("packets", "-", *LENGTH, data=sample) == expected
    frames = [json.loads(line) for line in run("frames", SAMPLE, *LENGTH)]
    assert [f["vcid"] for f in frames] == [0, 1, 0, 1, 0]
    assert [f["first_header_pointer"] for f in frames] == [0, 0, 2046, 0, 435]
    assert frames[2]["oid"] and frames[4]["offset"] == 4480
    lines = run("packets", SAMPLE, *LENGTH, "--scid", "291", "--vcid", "0", "--apid", "42",
                "--payload", "hex", "--time", "cuc")
    packets = [json.loads(line) for line in lines]
    assert [bytes.fromhex(p["payload"]) for p in packets] == [b"TEMP=21C", b"TEMP=22C"]
    assert "2026-01-01T00:00:37.000" in packets[0]["time"]
    assert "2026-01-01T00:00:37.625" in packets[1]["time"]
    assert run("packets", SAMPLE, *LENGTH, "--scid", "8") == []
    assert run("packets", SAMPLE, *LENGTH, "--payload", "none") == expected
    assert len(run("frames", SAMPLE, *LENGTH, "--vcid", "1")) == 2
    run("packets", SAMPLE, *LENGTH, "--max-packet-length", "1100", code=1)
    stats = json.loads("\n".join(run("stats", *LENGTH, SAMPLE, "--pretty")))
    assert (stats["frames"], stats["accepted"], stats["packets"]) == (5, 5, 6)
    assert stats["rejected"] == stats["crc_failures"] == stats["lost_frames"] == 0
    assert stats["sync"]["acquired"] == 1
    channels = stats["virtual_channels"]
    assert [v["frames"] for v in channels] == [3, 2]
    assert [v["packets"] for v in channels] == [3, 3]
    assert channels[0]["apids"] == [{"apid": 42, "packets": 2}, {"apid": 43, "packets": 1}]
    assert json.loads(run("stats", SAMPLE, *LENGTH, "--apid", "100")[0])["packets"] == 2


if __name__ == "__main__":
    subprocess.run(["moon", "build", PACKAGE, "--target", "native"], cwd=ROOT, check=True)
    EXE = BUILD_DIR / "moonccsds.exe"
    if not EXE.is_file():
        EXE = BUILD_DIR / "moonccsds"
    check_options()
    check_wire()
    check_sample()
    print("OK: CLI sample JSONL, stdin, flags, time codes, filtering, diagnostics and exit codes")

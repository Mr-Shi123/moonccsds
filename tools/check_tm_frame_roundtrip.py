#!/usr/bin/env python3
"""Decode TM transfer frames produced by moonccsds with the reference implementation.

Reads lines of the form produced by the MoonBit side::

    <frame in hex> <frame length> <frame error control field> <tfvn> <scid> <vcid> <ocf flag> <mc frame count> <vc frame count> <sync flag> <packet order flag> <segment length id> <first header pointer> <secondary header length> <secondary header data in hex> <data field in hex> <ocf in hex> <fecf in hex or ->

The four last columns are the octets of the parts the frame was built from.
The data field is always there, the secondary header data and the operational
control field when their flag says so, and the frame error control field is
`-` when the channel has none.

and checks that ``spacepackets`` (see ``tools/requirements.txt``) decodes each
frame to exactly those fields and encodes it back to the same octets. This is
the reverse of the embedded vectors: there the reference implementation
produces the octets, here it consumes them.

Usage:
    python tools/check_tm_frame_roundtrip.py < dump.txt
"""

import sys

from spacepackets.ccsds.tm_frame import TmTransferFrame


def main():
    checked = 0
    for number, line in enumerate(sys.stdin, start=1):
        fields = line.split()
        if not fields:
            continue
        if not 16 <= len(fields) <= 18:
            sys.exit(f"line {number}: expected 16 to 18 fields, got {len(fields)}")
        wire = bytes.fromhex(fields[0])
        frame_length, fecf, tfvn, scid, vcid, ocf, mc, vc, sync, order, slen, fhp, sh_length = (
            int(value) for value in fields[1:14]
        )
        parts = fields[14:]
        sh_data = bytes.fromhex(parts.pop(0)) if sh_length > 0 else b""
        data = bytes.fromhex(parts.pop(0))
        ocf_field = bytes.fromhex(parts.pop(0)) if ocf else b""
        fecf_octets = parts.pop(0)
        fecf_field = None if fecf_octets == "-" else bytes.fromhex(fecf_octets)
        if parts:
            sys.exit(f"line {number}: {len(parts)} fields too many")

        frame = TmTransferFrame.unpack(wire, frame_length, bool(fecf))
        header = frame.primary_header
        status = header.frame_datafield_status
        actual = [
            frame.length,
            header.master_channel_id.transfer_frame_version,
            header.master_channel_id.spacecraft_id,
            header.vc_id,
            int(header.ocf_flag),
            header.master_ch_frame_count,
            header.vc_frame_count,
            int(status.sync_flag),
            int(status.packet_order_flag),
            status.segment_len_id,
            status.first_header_pointer,
        ]
        expected = [frame_length, tfvn, scid, vcid, ocf, mc, vc, sync, order, slen, fhp]
        if actual != expected:
            sys.exit(f"line {number}: decoded {actual}, expected {expected}")
        secondary = (
            None
            if frame.secondary_header is None
            else (
                1 + frame.secondary_header.secondary_header_len,
                frame.secondary_header.data_field,
            )
        )
        expected_secondary = (sh_length, sh_data) if sh_length > 0 else None
        if secondary != expected_secondary:
            sys.exit(f"line {number}: secondary header {secondary}, expected {expected_secondary}")
        if frame.data_field != data:
            sys.exit(f"line {number}: data field differs")
        if frame.op_ctrl_field != (ocf_field if ocf else None):
            sys.exit(f"line {number}: operational control field differs")
        if frame.frame_error_control != fecf_field:
            sys.exit(f"line {number}: frame error control field differs")
        if bytes(frame.pack()) != wire:
            sys.exit(f"line {number}: reference re-encoding differs from input")
        checked += 1
    if checked == 0:
        sys.exit("no input lines")
    print(
        f"OK: {checked} frames decoded to the expected fields "
        "and encoded back to the same octets"
    )


if __name__ == "__main__":
    main()

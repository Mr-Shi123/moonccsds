// Copyright 2026 Mr-Shi123
// SPDX-License-Identifier: Apache-2.0
// Run with node examples/browser/check.mjs after moon build --target js.
import assert from "node:assert/strict";
import { readFile } from "node:fs/promises";
import { begin, push, finish } from "../../_build/js/debug/build/examples/browser/browser.js";

function decode(bytes, width, length = 12, asm = true, fecf = true) {
  const stream = begin(length, asm, fecf);
  for (let i = 0; i < bytes.length; i += width) {
    push(stream, bytes.subarray(i, i + width));
  }
  return JSON.parse(finish(stream));
}

// One OID frame on spacecraft 291, VC 1, with a valid FECF.
const frame = Buffer.from("1acffc1d1232fe011ffeffffffff440b", "hex");
const oid = decode(frame, 1);
assert.equal(oid.frame_count, 1);
assert.equal(oid.frames[0].kind, "OID");
assert.equal(oid.frames[0].offset, 4);
assert.equal(oid.frames[0].vcid, 1);
assert.equal(oid.packet_count, 0);
assert.equal(oid.warning_count, 0);
assert.equal(decode(frame.subarray(4, -2), 7, 10, false, false).frame_count, 1);
const short = Buffer.from("123200001800002ac0000000ab", "hex");
assert.equal(decode(short, 2, short.length, false, false).packets[0].preview, "ab");
const reserved = Buffer.from(short);
reserved[4] = 0;
assert.equal(decode(reserved, 2, reserved.length, false, false).frame_count, 0);
assert.equal(decode(frame.subarray(0, -1), 2).warning_count, 1);
const bad = Buffer.from(frame);
bad[10] ^= 1;
const recovered = decode(Buffer.concat([bad, frame]), 3);
assert.equal(recovered.crc_failures, 1);
assert.equal(recovered.frame_count, 1);
assert.equal(decode(new Uint8Array(), 1).frame_count, 0);
assert.equal(begin(1, true, true), undefined);

// Repeating the same frame yields count warnings but should not grow either preview.
const repeated = decode(Buffer.concat(Array(4200).fill(frame)), 65536);
assert.equal(repeated.frame_count, 4200);
assert.equal(repeated.frames.length, 500);
assert.equal(repeated.warnings.length, 6);
assert.ok(repeated.warning_count > repeated.warnings.length);

const sample = await readFile(new URL("../data/sample.tm", import.meta.url));
const report = decode(sample, sample.length, 1115);
assert.deepEqual(decode(sample, 7, 1115), report);
assert.equal(report.frame_count, 5);
assert.equal(report.frames.filter(f => f.kind === "OID").length, 1);
assert.equal(report.channels, 2);
assert.equal(report.packet_count, 6);
assert.equal(report.packets.find(p => p.apid === 43).offset, 4480);
assert.equal(report.warning_count, 0);
assert.deepEqual(new Set(report.packets.map(p => p.apid)), new Set([42, 43, 100, 101]));
console.log("Browser decoder OK · sample.tm · 5 frames · 6 packets · 2 virtual channels");

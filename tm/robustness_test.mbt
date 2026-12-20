// Copyright 2026 Mr-Shi123
// SPDX-License-Identifier: Apache-2.0

///|
test "random octets decode or fail, and what decodes is consistent" {
  let rng = { state: 0x2545F4914F6CDD1D, }
  let mut decoded = 0
  for _ in 0..<20000 {
    let bytes = random_bytes(rng, (rng.next() % 30).to_int())
    let frame_length = (rng.next() % 20).to_int() + 9
    let has_fecf = (rng.next() & 1UL) == 1UL
    let offset = (rng.next() % 4).to_int() - 1
    let config = frame_config(frame_length, has_fecf~)
    let decoded_frame = try
      @tm.TmFrame::parse(bytes[:], offset~, config~)
    catch {
      _ => None
    } noraise {
      frame => Some(frame)
    }
    match decoded_frame {
      None => ()
      Some(frame) => {
        decoded = decoded + 1
        assert_eq(frame.length(), frame_length)
        assert_eq(frame.layout.frame_length(), frame_length)
        // Every accessor gives the octets the layout names.
        let all = frame.as_bytes()
        let (data_start, data_end) = frame.layout.data_field_range()
        assert_eq(
          frame.data_field().to_owned(),
          all[data_start:data_end].to_owned(),
        )
        let (secondary_start, secondary_end) = frame.layout.secondary_header_range()
        match frame.secondary_header() {
          None => assert_eq(secondary_start, secondary_end)
          Some(secondary) => {
            assert_eq(secondary.version, 0)
            assert_true(secondary_end - secondary_start >= 2)
            assert_true(secondary_end - secondary_start <= 64)
            assert_eq(
              secondary.as_bytes().to_owned(),
              all[secondary_start:secondary_end].to_owned(),
            )
            assert_eq(
              secondary.data_field().to_owned(),
              all[secondary_start + 1:secondary_end].to_owned(),
            )
          }
        }
        match frame.ocf() {
          None => assert_eq(frame.layout.has_ocf, false)
          Some(report) => {
            assert_eq(frame.layout.has_ocf, true)
            let (ocf_start, ocf_end) = frame.layout.ocf_range().unwrap()
            assert_eq(
              report.raw().to_owned(),
              all[ocf_start:ocf_end].to_owned(),
            )
          }
        }
        match frame.fecf() {
          None => assert_eq(has_fecf, false)
          Some(stored) => {
            assert_eq(has_fecf, true)
            assert_true(frame.check_fecf())
            let (fecf_start, fecf_end) = frame.layout.fecf_range().unwrap()
            assert_eq(fecf_end - fecf_start, 2)
            let field = (all[fecf_start].to_uint16() << 8) |
              all[fecf_start + 1].to_uint16()
            assert_eq(stored, field)
            // One bit flipped anywhere, and the frame error control field no
            // longer fits.
            let bit = (rng.next() % (8 * frame_length.to_uint64())).to_int()
            let broken = FixedArray::makei(frame_length, fn(i) { all[i] })
            broken[bit / 8] = (broken[bit / 8].to_int() ^ (1 << (bit % 8))).to_byte()
            let (expected, computed) = crc_mismatch(
              Bytes::from_array(broken)[:],
              config~,
            )
            assert_true(expected != computed)
          }
        }
        // An OID frame is one whose first header pointer says so.
        assert_eq(
          frame.is_oid(),
          frame.header.first_header_pointer == @tm.FHP_OID &&
          !frame.header.sync_flag,
        )
        // The copy no longer depends on the buffer.
        assert_eq(frame.to_bytes().length(), frame_length)
        // The faults of the reserved bits are those of the header.
        assert_eq(frame.header.flag_faults().length() <= 2, true)
        // The description ends as it began.
        assert_true(
          frame
          .to_string()
          .has_prefix("tm transfer frame of \{frame_length} octets: tfvn=0 "),
        )
      }
    }
  }
  // Most random frames fail a check: a good many octets have to line up for
  // the frame to be right. A few hundred of them pass, which is enough to
  // check that what decodes is consistent.
  assert_true(decoded > 100)
}

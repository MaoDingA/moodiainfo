///|
// ts_adts_verify1：两处变参反例各自独立成测（T 的 ts_adts_test.mbt 里「ID 位 / profile」合在一条测里，首败只记到合并项；
// 这里拆开，便于在首次接入版快照上分别记哪一条真失败）。口径同 T：两帧一致性含采样率 / 声道配置 / profile / ID 位（与 probe.mbt 既有 ADTS 链同）。
// 助手复用 ts_adts_test.mbt（tad_frame / tad_payload / tad_pmt / tad_stream / tad_clock）、ts_es_test.mbt（tse_*）。

///|
async test "ts_adts_param 独立反例 1：仅切第二帧 ID 位（MPEG-4 → MPEG-2，其余全同）→ 采样率 / 声道空；两帧同 ID 位各一为正例" {
  let flip = tad_frame(3, 2, id_bit=0) + tad_frame(3, 2, id_bit=1)
  let r = @moodiainfo.probe(
    tse_reader(tse_cat(tad_stream(tad_pmt(), tse_pes(0xC0, payload=flip)))),
  )
  assert_eq(tad_clock(r), (Some("aac"), None, None, 0, None, None))
  let same0 = tad_frame(3, 2, id_bit=0) + tad_frame(3, 2, id_bit=0)
  let r0 = @moodiainfo.probe(
    tse_reader(tse_cat(tad_stream(tad_pmt(), tse_pes(0xC0, payload=same0)))),
  )
  assert_eq(tad_clock(r0), (Some("aac"), Some(48000), Some(2), 0, None, None))
  let same1 = tad_frame(3, 2, id_bit=1) + tad_frame(3, 2, id_bit=1)
  let r1 = @moodiainfo.probe(
    tse_reader(tse_cat(tad_stream(tad_pmt(), tse_pes(0xC0, payload=same1)))),
  )
  assert_eq(tad_clock(r1), (Some("aac"), Some(48000), Some(2), 0, None, None))
}

///|
async test "ts_adts_param 独立反例 2：仅切第二帧 profile（LC → SSR，其余全同）→ 采样率 / 声道空；两帧同 profile 各一为正例" {
  let flip = tad_frame(3, 2, profile=1) + tad_frame(3, 2, profile=2)
  let r = @moodiainfo.probe(
    tse_reader(tse_cat(tad_stream(tad_pmt(), tse_pes(0xC0, payload=flip)))),
  )
  assert_eq(tad_clock(r), (Some("aac"), None, None, 0, None, None))
  let same2 = tad_frame(3, 2, profile=2) + tad_frame(3, 2, profile=2)
  let r2 = @moodiainfo.probe(
    tse_reader(tse_cat(tad_stream(tad_pmt(), tse_pes(0xC0, payload=same2)))),
  )
  assert_eq(tad_clock(r2), (Some("aac"), Some(48000), Some(2), 0, None, None))
}

///|
// mkv_track_bps2 · ④ 同输入对照 dump（留档用，无断言）：同一含 BPS 样本 → 请求序列 (at, want, got) + 标签 + JSON。
// 本文件逐字节复制到 U 原产品对照副本（_build/u_ref）跑一次，再在本实现定稿跑一次；两边日志按 at/want/got 逐项核，
// JSON 归一（只去目标轨 bitrate）后比。只用两边都有的夹具（ts_track / ts_tag_el / ts_tuid / ts_simple / tse_reader）。

///|
async test "dump2：同一含 BPS 样本（视频 UID 11 BPS 1000 + 音频 UID 22 无；文件级 TITLE 一条）→ 请求 + 标签 + JSON" {
  let v = 11L
  let a = 22L
  let sample = ts_file(
    a_el(
      0x1654AE6B,
      ts_track(1L, v, 1L, b"V_VP9", extra=a_el(0x23E383, a_u(100000000L))) +
      ts_track(2L, a, 2L, b"A_OPUS"),
    ) +
    a_el(
      0x1254C367,
      ts_tag_el(simples=ts_simple(b"TITLE", b"t")) +
      ts_tag_el(targets=ts_tuid(v), simples=ts_simple(b"BPS", b"1000")),
    ),
  )
  let rd = tse_reader(sample)
  let r = @moodiainfo.probe(rd)
  println("DUMP2 file_len=\{sample.length()} reads=\{rd.log.length()}")
  for i in 0..<rd.log.length() {
    println(
      "DUMP2 req \{i} at=\{rd.log[i].0} want=\{rd.log[i].1} got=\{rd.log[i].2}",
    )
  }
  println(
    "DUMP2 tags=\{r.tags.length()} k0=\{if r.tags.length() > 0 { r.tags[0].key } else { "-" }}",
  )
  println("DUMP2 json=\{r.to_json_string(indent=0)}")
  assert_true(true)
}

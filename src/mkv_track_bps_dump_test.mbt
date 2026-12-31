///|
// mkv_track_bps1 · 读量 dump（留档用，无断言）：同一含 BPS 样本的请求序列 (at, want, got) + JSON。
// 校核 :421「在本实现 U 对照实现副本和修改版跑同一含 BPS 的样本」——U 原副本冻结不可写，用 33 日志（首败时 U 原产品跑
// 同一样本请求 15 次）作对照基线；本 dump 是修改版的请求序列，两者按 (at, want) 逐项比（got 由产品决定）。
async test "dump：同一含 BPS 样本 → 请求序列 + JSON（留档）" {
  let vuid = 11L
  let auid = 22L
  let sample = ts_file(
    tb_two_tracks(vuid, auid) + a_el(0x1254C367, tb_bps_tag(vuid, b"1000")),
  )
  let rd = tse_reader(sample)
  let r = @moodiainfo.probe(rd)
  println("DUMP file_len=\{sample.length()} reads=\{rd.log.length()}")
  for i in 0..<rd.log.length() {
    println(
      "DUMP req \{i} at=\{rd.log[i].0} want=\{rd.log[i].1} got=\{rd.log[i].2}",
    )
  }
  println("DUMP json=\{r.to_json_string(indent=0)}")
  assert_true(true)
}

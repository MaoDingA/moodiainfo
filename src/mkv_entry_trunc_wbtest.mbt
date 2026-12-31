// mkv_entry_trunc1 白盒：①记录型短读 Reader（复用 mkv_audio_trunc_wbtest 的 AtShortReader）止于完整轨尾——
// TrackEntry 完整、末子元素（Name）声明超界 1 字节、Reader 对跨过轨尾的请求只给到轨尾 → 残字节不当名称、轨照收；
// 对照（Name 完整）照读，两份请求日志相同；②不增读取：截断轨与同长度完整轨读取序列与字节数逐一相同。

///|
/// 一条音频轨（mkf 编码器）：轨号 + TrackType 2 + CodecID + 可选 Name 体（由调用方给整个 Name 元素）。
fn ew_track(n : Int64, name : Bytes) -> Bytes {
  mkf_el(
    0xAE,
    mkf_el(0xD7, mkf_uint(n)) +
    mkf_el(0x83, mkf_uint(2L)) +
    mkf_el(0x86, mkf_s("A_AC3")) +
    name,
  )
}

///|
async fn ew_probe_short(
  file : Bytes,
  stop_at~ : Int64,
) -> (Report, Array[(Int64, Int32)]) {
  let r : AtShortReader = { data: file, stop_at, log: [], }
  let report = probe(r)
  (report, r.log)
}

///|
/// 截断子元素：ID + 声明尺寸 = 体长 + 1 + 现有体。
fn ew_cut(id : Int32, body : Bytes) -> Bytes {
  mkf_id(id) + mkf_size(body.length().to_int64() + 1L) + body
}

///|
async test "entry trunc 真实短读止于完整轨尾：轨 1 [轨号][类型][A_AC3][Name 声明 6 只剩 abcde]、轨 2 在后；Reader 对跨过轨 1 末尾的请求只给到轨 1 末尾 → 轨 1 收、title null（不是 abcde）、轨 2 不见；对照 Name 完整 → abcde；两份请求日志相同" {
  let t1 = ew_track(1L, ew_cut(0x536E, b"abcde"))
  let t2 = ew_track(2L, mkf_el(0x536E, b"second"))
  let info = mkf_info(scale=Some(1000000L), duration=None)
  let tracks_body = t1 + t2
  let file = mkf_file(info + mkf_el(0x1654AE6B, tracks_body))
  let tracks_body_at = mkf_ebml("matroska").length().to_int64() +
    mkf_id(0x18538067).length().to_int64() +
    mkf_size((info + mkf_el(0x1654AE6B, tracks_body)).length().to_int64())
    .length()
    .to_int64() +
    info.length().to_int64() +
    mkf_id(0x1654AE6B).length().to_int64() +
    mkf_size(tracks_body.length().to_int64()).length().to_int64()
  let stop_at = tracks_body_at + t1.length().to_int64()
  let (r, log) = ew_probe_short(file, stop_at~)
  assert_eq(r.tracks.length(), 1)
  let a = mkf_audio_of(r, 0)
  assert_eq((a.id, a.title, a.codec_id), (1, None, Some("A_AC3")))
  // 实际请求：计划对 Tracks 体一次要了整段，是 Reader 只给到轨 1 末尾
  assert_eq(log.contains((tracks_body_at, tracks_body.length())), true)
  let t1_ok = ew_track(1L, mkf_el(0x536E, b"abcde"))
  let tracks_ok = t1_ok + t2
  let file_ok = mkf_file(info + mkf_el(0x1654AE6B, tracks_ok))
  assert_eq(file_ok.length(), file.length())
  let (r2, log2) = ew_probe_short(file_ok, stop_at~)
  assert_eq(r2.tracks.length(), 1)
  assert_eq(mkf_audio_of(r2, 0).title, Some("abcde"))
  assert_eq(log2, log)
}

///|
test "entry trunc 不增读取：截断轨与同长度完整轨经 mkf_run_bytes 的读取序列与字节数逐一相同" {
  let cut = mkf_file(
    mkf_info(scale=Some(1000000L), duration=None) +
    mkf_el(0x1654AE6B, ew_track(1L, ew_cut(0x536E, b"abcde"))),
  )
  let ok = mkf_file(
    mkf_info(scale=Some(1000000L), duration=None) +
    mkf_el(0x1654AE6B, ew_track(1L, mkf_el(0x536E, b"abcde"))),
  )
  assert_eq(cut.length(), ok.length())
  let (rc, run_c) = mkf_run_bytes(cut)
  let (ro, run_o) = mkf_run_bytes(ok)
  assert_eq(run_c.reads, run_o.reads)
  assert_eq(run_c.bytes, run_o.bytes)
  assert_eq(
    (mkf_audio_of(rc, 0).title, mkf_audio_of(ro, 0).title),
    (None, Some("abcde")),
  )
}

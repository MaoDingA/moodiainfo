// mkv_trunc1 白盒：①mkv_child 的完整性标志在「贴父体末的完整子元素」与「截断子元素」上各是什么；②直接解析与计划路径下
// PixelWidth 截断不当值；③截断文件与同长度完整对照的读取序列相同（不增读取）；④Tracks 读窗边界：跨过 cap 的 TrackEntry
// 整条不收（既有口径）、Tracks 体请求长度恰为 cap。产品改动只在 mkv_parse_video / mkv_parse_colour 加完整性判定。

///|
/// 一条轨：V_MPEG4/ISO/AVC + Video 体由调用方给。
fn tr_track(video_body : Bytes) -> Bytes {
  mkf_el(
    0xAE,
    mkf_el(0xD7, mkf_uint(1L)) +
    mkf_el(0x83, mkf_uint(1L)) +
    mkf_el(0x86, mkf_s("V_MPEG4/ISO/AVC")) +
    mkf_el(0xE0, video_body),
  )
}

///|
test "trunc mkv_child：E0 83 | B0 81 07（完整，贴父体末）→ ok=true；E0 83 | B0 82 07（声明 2 剩 1）→ ok=false、体被夹到 1 字节" {
  let complete = b"\xE0\x83\xB0\x81\x07"
  let cut = b"\xE0\x83\xB0\x82\x07"
  guard mkv_child(complete, 2, end=5) is Some((_, cbs, cbe, _, cok)) else {
    fail("complete")
  }
  guard mkv_child(cut, 2, end=5) is Some((_, kbs, kbe, _, kok)) else {
    fail("cut")
  }
  assert_eq((cok, cbe - cbs), (true, 1))
  assert_eq((kok, kbe - kbs), (false, 1))
}

///|
test "trunc 直接解析：Video 体 B0 81 07（完整）→ width 7；B0 82 07（截断）→ width 0；完整 1920 + 截断在末 → 1920" {
  let p1 = mkv_plan_new(100L)
  let t1 = tr_track(b"\xB0\x81\x07")
  mkv_parse_tracks(t1, 0, t1.length(), p1.tracks)
  let p2 = mkv_plan_new(100L)
  let t2 = tr_track(b"\xB0\x82\x07")
  mkv_parse_tracks(t2, 0, t2.length(), p2.tracks)
  let p3 = mkv_plan_new(100L)
  let t3 = tr_track(mkf_el(0xB0, mkf_uint(1920L)) + b"\xB0\x82\x07")
  mkv_parse_tracks(t3, 0, t3.length(), p3.tracks)
  assert_eq(
    (p1.tracks[0].width, p2.tracks[0].width, p3.tracks[0].width),
    (7, 0, 1920),
  )
}

///|
test "trunc 直接解析 Colour：Matrix 完整 9 + Range 截断在末 → full_range None、matrix 9；完整 Range 1 → full_range false" {
  let p1 = mkv_plan_new(100L)
  let t1 = tr_track(
    mkf_el(0x55B0, mkf_el(0x55B1, mkf_uint(9L)) + b"\x55\xB9\x82\x01"),
  )
  mkv_parse_tracks(t1, 0, t1.length(), p1.tracks)
  assert_eq((p1.tracks[0].matrix, p1.tracks[0].full_range), (9, None))
  let p2 = mkv_plan_new(100L)
  let t2 = tr_track(
    mkf_el(0x55B0, mkf_el(0x55B1, mkf_uint(9L)) + mkf_el(0x55B9, mkf_uint(1L))),
  )
  mkv_parse_tracks(t2, 0, t2.length(), p2.tracks)
  assert_eq((p2.tracks[0].matrix, p2.tracks[0].full_range), (9, Some(false)))
}

///|
test "trunc 不增读取：截断文件（B0 82 07）与同长度完整对照（B0 81 07）读取序列与字节数逐一相同" {
  let file_cut = mkf_file(
    mkf_info(scale=Some(1000000L), duration=None) +
    mkf_el(0x1654AE6B, tr_track(b"\xB0\x82\x07")),
  )
  let file_ok = mkf_file(
    mkf_info(scale=Some(1000000L), duration=None) +
    mkf_el(0x1654AE6B, tr_track(b"\xB0\x81\x07")),
  )
  assert_eq(file_cut.length(), file_ok.length())
  let (rc, run_c) = mkf_run_bytes(file_cut)
  let (ro, run_o) = mkf_run_bytes(file_ok)
  assert_eq(run_c.reads, run_o.reads)
  assert_eq(run_c.bytes, run_o.bytes)
  assert_eq((rc.tracks.length(), ro.tracks.length()), (1, 1))
  assert_eq((mkf_video_of(rc, 0).width, mkf_video_of(ro, 0).width), (0, 7))
}

///|
test "trunc Tracks 读窗边界：TrackEntry 跨过 mkv_tracks_cap → 窗里不完整、整条不收；Tracks 体请求恰一次、长度 = cap；整体在窗内的对照 1 轨" {
  let track = tr_track(mkf_el(0xB0, mkf_uint(1920L)))
  // 填充：认不出的已知尺寸子元素，让 TrackEntry（31 字节）的起点落在 cap 之前 10 字节、终点越过 cap
  //（初版按 cap − 40 放，TrackEntry 整个落在窗内，根本没跨窗——算错）
  let filler_total = mkv_tracks_cap.to_int64() - 10L
  // 头 = ID 4 字节 + 尺寸 4 字节（≥ 2 MiB 的尺寸是 4 字节 vint）
  let filler = mkf_el(
    0x1254C367,
    Bytes::make((filler_total - 8L).to_int(), b'\x00'),
  )
  assert_eq(filler.length().to_int64(), filler_total)
  let big = mkf_file(
    mkf_info(scale=Some(1000000L), duration=None) +
    mkf_el(0x1654AE6B, filler + track),
  )
  let (r, run) = mkf_run_bytes(big)
  assert_eq(r.tracks.length(), 0)
  let mut cap_reads = 0
  for (_, len) in run.reads {
    if len == mkv_tracks_cap {
      cap_reads = cap_reads + 1
    }
  }
  assert_eq(cap_reads, 1)
  // 对照：同一条轨整体在窗内 → 收
  let small = mkf_file(
    mkf_info(scale=Some(1000000L), duration=None) + mkf_el(0x1654AE6B, track),
  )
  let (r2, _) = mkf_run_bytes(small)
  assert_eq((r2.tracks.length(), mkf_video_of(r2, 0).width), (1, 1920))
}

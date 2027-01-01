///|
// 字幕轨（TrackType 17）要读 Cluster 体：末块 BlockDuration 才是字幕轨时长的来源。

///|
fn msd_track(typ : Int64, num : Int64) -> MkvTrack {
  let t = mkv_track_default()
  t.track_type = typ.to_int()
  t.number = num.to_int()
  t
}

///|
test "mkv_track_wants_payload：视频 / 音频 / 字幕轨为 true，数据轨与无效轨号为 false" {
  assert_true(mkv_track_wants_payload(msd_track(1L, 1L)))
  assert_true(mkv_track_wants_payload(msd_track(2L, 1L)))
  assert_true(mkv_track_wants_payload(msd_track(17L, 1L)))
  assert_false(mkv_track_wants_payload(msd_track(33L, 1L)))
  assert_false(mkv_track_wants_payload(msd_track(17L, 0L)))
}

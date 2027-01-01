///|
// IVF 轨码率：单视频轨、无音频，码率 = 四舍五入((文件大小 − 32 字节头) × 8 ÷ 时长)；时长未知（帧数声明 0）或文件只有头时不给。

///|
async test "IVF 轨码率：100 字节载荷、2 帧 30 fps → 时长 2/30 s → 100×8÷(2/30) = 12000 bit/s；vp8 / vp9 都给" {
  let r = cp_probe(cp_ivf(b"VP80", 320, 240, 30L, 1L, 2L, 104))
  assert_eq(r.container, @moodiainfo.Ivf)
  let v = cp_video(r, 0)
  assert_eq(v.bitrate, Some(12000L))
  let r9 = cp_probe(cp_ivf(b"VP90", 320, 240, 30L, 1L, 2L, 104))
  let v9 = cp_video(r9, 0)
  assert_eq(v9.bitrate, Some(12000L))
}

///|
async test "IVF 轨码率反例：帧数声明 0（无时长）→ None；文件只有 32 字节头 → None；30000/1001 两帧 200 字节 → 四舍五入到 23976" {
  let r0 = cp_probe(cp_ivf(b"VP80", 320, 240, 30L, 1L, 0L, 104))
  assert_eq(cp_video(r0, 0).bitrate, None)
  let rh = cp_probe(cp_ivf(b"VP80", 320, 240, 30L, 1L, 2L, 0))
  // 只有 32 字节头：既有口径零轨，自然也没有码率
  assert_eq(rh.tracks.length(), 0)
  // 时长 2002/30000 s：200×8×30000/2002 = 23976.02… → 23976
  let rt = cp_probe(cp_ivf(b"VP80", 320, 240, 30000L, 1001L, 2L, 204))
  assert_eq(cp_video(rt, 0).bitrate, Some(23976L))
}

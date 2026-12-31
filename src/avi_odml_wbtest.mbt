///|
// AVI 解析助手白盒测试（二，#22）：BITMAPINFOHEADER 合法性、Int32 最小值高度、strf 先于 strh 的暂存、handler 全 0、
// extensible 音频冲突、零采样率 / 声道、avih 矛盾不兜底尺寸、strf 矛盾不取第一份压缩标识。助手 avw_* 在 avi_wbtest.mbt。

///|
/// BITMAPINFOHEADER：biSize、biWidth、biHeight、biPlanes(1)、biBitCount(24)、biCompression、20 字节保留
fn avw_bmp(
  size~ : Int64,
  width~ : Int64,
  height~ : Int64,
  planes~ : Int64,
  compression~ : Bytes,
) -> Bytes {
  avw_le32(size) +
  avw_le32(width & 0xFFFFFFFFL) +
  avw_le32(height & 0xFFFFFFFFL) +
  avw_le16(planes) +
  avw_le16(24L) +
  compression +
  avw_zeros(20)
}

///|
test "avi_parse_strf 视频：biSize < 40 或 biPlanes 不是 0 / 1 → 不猜尺寸；Int32 最小值高度的绝对值超 Int32 → 0；负宽度 → 0" {
  let ok = avi_stream_default()
  ok.fcc_type = "vids"
  ok.strh_count = 1
  avi_parse_strf(
    ok,
    avw_bmp(
      size=40L,
      width=1920L,
      height=-1080L,
      planes=1L,
      compression=b"H264",
    ),
    be=false,
  )
  assert_eq(ok.width, 1920)
  assert_eq(ok.height, 1080)
  assert_eq(ok.strf_count, 1)
  // biSize 24：不是合法 BITMAPINFOHEADER
  let s = avi_stream_default()
  s.fcc_type = "vids"
  s.strh_count = 1
  avi_parse_strf(
    s,
    avw_bmp(size=24L, width=1920L, height=1080L, planes=1L, compression=b"H264"),
    be=false,
  )
  assert_eq(s.strf_count, 0)
  assert_eq(s.width, 0)
  // biPlanes 2
  let p = avi_stream_default()
  p.fcc_type = "vids"
  p.strh_count = 1
  avi_parse_strf(
    p,
    avw_bmp(size=40L, width=1920L, height=1080L, planes=2L, compression=b"H264"),
    be=false,
  )
  assert_eq(p.strf_count, 0)
  // biPlanes 0（#23）：不认（规范写 1，不猜）
  let p0 = avi_stream_default()
  p0.fcc_type = "vids"
  p0.strh_count = 1
  avi_parse_strf(
    p0,
    avw_bmp(size=40L, width=1920L, height=1080L, planes=0L, compression=b"H264"),
    be=false,
  )
  assert_eq(p0.strf_count, 0)
  assert_eq(p0.width, 0)
  // biSize 52（扩展头）但实读只有 40：头长不可信 → 不认；实读 52（合法扩展）→ 认
  let e40 = avi_stream_default()
  e40.fcc_type = "vids"
  e40.strh_count = 1
  avi_parse_strf(
    e40,
    avw_bmp(size=52L, width=1920L, height=1080L, planes=1L, compression=b"H264"),
    be=false,
  )
  assert_eq(e40.strf_count, 0)
  let e52 = avi_stream_default()
  e52.fcc_type = "vids"
  e52.strh_count = 1
  avi_parse_strf(
    e52,
    avw_bmp(size=52L, width=1920L, height=1080L, planes=1L, compression=b"H264") +
    avw_zeros(12),
    be=false,
  )
  assert_eq(e52.width, 1920)
  assert_eq(e52.strf_count, 1)
  // biSize 40 但实读 20：不够基本头 → 不认
  let s20 = avi_stream_default()
  s20.fcc_type = "vids"
  s20.strh_count = 1
  avi_parse_strf(
    s20,
    avw_bmp(size=40L, width=1920L, height=1080L, planes=1L, compression=b"H264")[:20].to_owned(),
    be=false,
  )
  assert_eq(s20.strf_count, 0)
  // 高度 = Int32 最小值（0x80000000）：绝对值 2^31 超 Int32 最大 → 0（不报负数也不回绕）
  let h = avi_stream_default()
  h.fcc_type = "vids"
  h.strh_count = 1
  avi_parse_strf(
    h,
    avw_bmp(
      size=40L,
      width=1920L,
      height=-2147483648L,
      planes=1L,
      compression=b"H264",
    ),
    be=false,
  )
  assert_eq(h.height, 0)
  assert_eq(h.width, 1920)
  // 负宽度 → 0；高度 −2147483647（绝对值恰在 Int32 内）→ 2147483647
  let nw = avi_stream_default()
  nw.fcc_type = "vids"
  nw.strh_count = 1
  avi_parse_strf(
    nw,
    avw_bmp(
      size=40L,
      width=-5L,
      height=-2147483647L,
      planes=1L,
      compression=b"H264",
    ),
    be=false,
  )
  assert_eq(nw.width, 0)
  assert_eq(nw.height, 2147483647)
  assert_eq(avi_dim(-2147483648L), 0)
  assert_eq(avi_dim(0x7FFFFFFFL), 2147483647)
}

///|
test "avi_parse_strf 先于 strh：暂存有界体，strh 到了按类型补解析；两份 strf 在 strh 前且不同 → 矛盾；fccHandler 全 0 按原始字节记" {
  let s = avi_stream_default()
  avi_parse_strf(
    s,
    avw_bmp(size=40L, width=320L, height=240L, planes=1L, compression=b"XVID"),
    be=false,
  )
  assert_eq(s.strf_count, 0)
  assert_eq(s.pending_strf_count, 1)
  assert_true(s.pending_strf is Some(_))
  // strh：handler 四字节全 0 → handler_zero（不是凭 "????"）
  let strh = b"vids" +
    b"\x00\x00\x00\x00" +
    avw_le32(0L) +
    avw_le16(0L) +
    avw_le16(0L) +
    avw_le32(0L) +
    avw_le32(1L) +
    avw_le32(25L) +
    avw_le32(0L) +
    avw_le32(50L) +
    avw_le32(0L) +
    avw_le32(0L) +
    avw_le32(0L) +
    avw_zeros(8)
  avi_parse_strh(s, strh, be=false)
  assert_true(s.handler_zero)
  assert_eq(s.handler, "????")
  assert_eq(s.strh_count, 1)
  assert_eq(s.strf_count, 1)
  assert_eq(s.width, 320)
  assert_eq(s.height, 240)
  assert_eq(s.compression, "XVID")
  assert_eq(s.pending_strf, None)
  // 两份不同的 strf 先于 strh → 矛盾（strh 之后 strf_conflict 生效）
  let t = avi_stream_default()
  avi_parse_strf(
    t,
    avw_bmp(size=40L, width=320L, height=240L, planes=1L, compression=b"XVID"),
    be=false,
  )
  avi_parse_strf(
    t,
    avw_bmp(size=40L, width=640L, height=480L, planes=1L, compression=b"XVID"),
    be=false,
  )
  assert_eq(t.strf_conflict, true)
  // 全 0 的 fccHandler 以外：四个 '?' 真字符不是全 0
  let q = avi_stream_default()
  avi_parse_strh(
    q,
    b"vids" +
    b"????" +
    avw_le32(0L) +
    avw_le16(0L) +
    avw_le16(0L) +
    avw_le32(0L) +
    avw_le32(1L) +
    avw_le32(25L) +
    avw_le32(0L) +
    avw_le32(50L) +
    avw_le32(0L) +
    avw_le32(0L) +
    avw_le32(0L) +
    avw_zeros(8),
    be=false,
  )
  assert_false(q.handler_zero)
  assert_eq(q.handler, "????")
}

///|
test "avi_parse_strf 音频 extensible：不同 SubFormat GUID 或不同有效位深 → 矛盾；零采样率 / 零声道在报告里留空" {
  // extensible：tag 0xFFFE、cbSize 22、有效位深 24 / 16、同一标准 GUID（子格式 1）
  let ext = fn(valid : Int64) -> Bytes {
    avw_le16(0xFFFEL) +
    avw_le16(2L) +
    avw_le32(48000L) +
    avw_le32(48000L * 6L) +
    avw_le16(6L) +
    avw_le16(24L) +
    avw_le16(22L) +
    avw_le16(valid) +
    avw_le32(3L) +
    avw_le16(1L) +
    Bytes::from_array([0, 0, 0, 0]) +
    Bytes::from_array([0x10, 0, 0x80, 0, 0, 0xAA, 0, 0x38, 0x9B, 0x71])
  }
  let a = avi_stream_default()
  a.fcc_type = "auds"
  a.strh_count = 1
  avi_parse_strf(a, ext(24L), be=false)
  assert_false(a.strf_conflict)
  avi_parse_strf(a, ext(16L), be=false)
  assert_true(a.strf_conflict)
  // 不同子格式 GUID（子格式 3 = float）→ 矛盾
  let b = avi_stream_default()
  b.fcc_type = "auds"
  b.strh_count = 1
  avi_parse_strf(b, ext(24L), be=false)
  avi_parse_strf(
    b,
    avw_le16(0xFFFEL) +
    avw_le16(2L) +
    avw_le32(48000L) +
    avw_le32(48000L * 6L) +
    avw_le16(6L) +
    avw_le16(24L) +
    avw_le16(22L) +
    avw_le16(24L) +
    avw_le32(3L) +
    avw_le16(3L) +
    Bytes::from_array([0, 0, 0, 0]) +
    Bytes::from_array([0x10, 0, 0x80, 0, 0, 0xAA, 0, 0x38, 0x9B, 0x71]),
    be=false,
  )
  assert_true(b.strf_conflict)
  // 零采样率 / 零声道：报告里 channels / sample_rate 留空，轨仍报
  let l = avi_layout_default()
  l.usec_per_frame = Some(40000L)
  l.total_frames = Some(50L)
  let z = avi_stream_default()
  z.fcc_type = "auds"
  z.strh_count = 1
  z.scale = 1L
  z.rate = 1L
  z.length = 1L
  z.strf_count = 1
  z.fmt = wav_parse_fmt(
    avw_le16(1L) +
    avw_le16(0L) +
    avw_le32(0L) +
    avw_le32(0L) +
    avw_le16(0L) +
    avw_le16(16L),
    be=false,
  )
  l.streams.push(z)
  match
    avi_report(container=Container::Riff("AVI "), file_size=10L, l).tracks[0] {
    Audio(x) => {
      assert_eq(x.channels, None)
      assert_eq(x.sample_rate, None)
      assert_eq(x.bitrate, None)
      assert_eq(x.bit_depth, Some(16))
    }
    _ => fail("应音频")
  }
}

///|
test "avi_report：avih 矛盾时不拿 avih 尺寸兜底；strf 矛盾时不取第一份 biCompression 当编码（fccHandler 仍可用）；缺证 / 矛盾时总码率留空不退到轨值" {
  let l = avi_layout_default()
  l.usec_per_frame = Some(40000L)
  l.total_frames = Some(50L)
  l.frame_width = Some(640L)
  l.frame_height = Some(480L)
  l.avih_conflict = true
  let v = avi_stream_default()
  v.strh_count = 1
  v.fcc_type = "vids"
  v.handler = "H264"
  v.scale = 1L
  v.rate = 25L
  v.length = 50L
  l.streams.push(v)
  let r = avi_report(container=Container::Riff("AVI "), file_size=10L, l)
  match r.tracks[0] {
    Video(x) => {
      assert_eq(x.width, 0)
      assert_eq(x.height, 0)
      assert_eq(x.codec, Some("h264"))
    }
    _ => fail("应视频")
  }
  // avih 矛盾 → 容器时长留空 → 总码率留空（不退到视频轨 2 秒）
  assert_eq(r.duration, None)
  assert_eq(r.bitrate, None)
  // strf 矛盾：handler 全 0 时编码不退到第一份 biCompression
  let s = avi_layout_default()
  s.usec_per_frame = Some(40000L)
  s.total_frames = Some(50L)
  let v2 = avi_stream_default()
  v2.strh_count = 1
  v2.fcc_type = "vids"
  v2.handler = "????"
  v2.handler_zero = true
  v2.scale = 1L
  v2.rate = 25L
  v2.length = 50L
  v2.strf_count = 2
  v2.strf_conflict = true
  v2.compression = "XVID"
  s.streams.push(v2)
  match
    avi_report(container=Container::Riff("AVI "), file_size=10L, s).tracks[0] {
    Video(x) => {
      assert_eq(x.codec, None)
      assert_eq(x.codec_id, None)
      assert_eq(x.width, 0)
    }
    _ => fail("应视频")
  }
  // 缺证：有续段没 dmlh → 时长 / 总码率留空，轨照报
  let g = avi_layout_default()
  g.usec_per_frame = Some(40000L)
  g.total_frames = Some(50L)
  g.continuations = 1
  g.streams.push(v)
  let rg = avi_report(container=Container::Riff("AVI "), file_size=10L, g)
  assert_eq(rg.duration, None)
  assert_eq(rg.bitrate, None)
  assert_eq(rg.tracks.length(), 1)
}

///|
test "avi_report（#23）：rate 0 / scale 0 → 帧率与时长留空（Rational::make(0, n) 会给 0/1，不能放行）；avih 高位尺寸兜底按 0 不取绝对值；首段或续段物理截断 → 总码率留空、时长照声明" {
  let mk = fn(rate : Int64, scale : Int64) -> AviStream {
    let s = avi_stream_default()
    s.strh_count = 1
    s.fcc_type = "vids"
    s.handler = "H264"
    s.scale = scale
    s.rate = rate
    s.length = 50L
    s
  }
  let l = avi_layout_default()
  l.usec_per_frame = Some(40000L)
  l.total_frames = Some(50L)
  l.streams.push(mk(0L, 25L))
  l.streams.push(mk(25L, 0L))
  match
    avi_report(container=Container::Riff("AVI "), file_size=10L, l).tracks[0] {
    Video(x) => {
      assert_eq(x.frame_rate, None)
      assert_eq(x.duration, None)
      assert_eq(x.codec_id, Some("H264"))
    }
    _ => fail("应视频")
  }
  // avih 尺寸高位（有符号读为负）：不取绝对值当正常 → 0
  let h = avi_layout_default()
  h.usec_per_frame = Some(40000L)
  h.total_frames = Some(50L)
  h.frame_width = Some(-2147483648L)
  h.frame_height = Some(-1L)
  h.streams.push(mk(25L, 1L))
  match
    avi_report(container=Container::Riff("AVI "), file_size=10L, h).tracks[0] {
    Video(x) => {
      assert_eq(x.width, 0)
      assert_eq(x.height, 0)
    }
    _ => fail("应视频")
  }
  // 物理截断：时长照声明（2 秒），总码率留空（文件大小不是整片大小）
  let t = avi_layout_default()
  t.usec_per_frame = Some(40000L)
  t.total_frames = Some(50L)
  t.root_truncated = true
  t.streams.push(mk(25L, 1L))
  let rt = avi_report(container=Container::Riff("AVI "), file_size=1000L, t)
  assert_eq(rt.duration, Some({ units: 2000000, timescale: 1000000, }))
  assert_eq(rt.bitrate, None)
  let c = avi_layout_default()
  c.usec_per_frame = Some(40000L)
  c.total_frames = Some(50L)
  c.dmlh_total = Some(100L)
  c.continuations = 1
  c.continuation_truncated = true
  c.streams.push(mk(25L, 1L))
  let rc = avi_report(container=Container::Riff("AVI "), file_size=1000L, c)
  assert_eq(rc.duration, Some({ units: 4000000, timescale: 1000000, }))
  assert_eq(rc.bitrate, None)
}

///|
test "avi_total_status（#24）：续段头实回短 = 证据不足（2），不是「证明无续段」——无 dmlh → 留空；dmlh 等于 avih 仍可信；dmlh 多于 avih → 缺证 2（与读了全头确实没有的矛盾 1 分开）；root_invalid → 无轨、时长 / 总码率留空" {
  let g = avi_layout_default()
  g.total_frames = Some(50L)
  g.usec_per_frame = Some(40000L)
  g.continuation_unproven = true
  assert_eq(avi_total_status(g), (None, 2))
  let eq = avi_layout_default()
  eq.total_frames = Some(50L)
  eq.dmlh_total = Some(50L)
  eq.continuation_unproven = true
  assert_eq(avi_total_status(eq), (Some(50L), 0))
  let more = avi_layout_default()
  more.total_frames = Some(50L)
  more.dmlh_total = Some(100L)
  more.continuation_unproven = true
  assert_eq(avi_total_status(more), (None, 2))
  let gone = avi_layout_default()
  gone.total_frames = Some(50L)
  gone.dmlh_total = Some(100L)
  assert_eq(avi_total_status(gone), (None, 1))
  // 报告：证据不足 → 时长 / 总码率留空、轨照报
  let v = avi_stream_default()
  v.strh_count = 1
  v.fcc_type = "vids"
  v.handler = "H264"
  v.scale = 1L
  v.rate = 25L
  v.length = 50L
  g.streams.push(v)
  let rg = avi_report(container=Container::Riff("AVI "), file_size=1000L, g)
  assert_eq(rg.duration, None)
  assert_eq(rg.bitrate, None)
  assert_eq(rg.tracks.length(), 1)
  // root_invalid：即使 layout 里有流也不报
  let bad = avi_layout_default()
  bad.root_invalid = true
  bad.total_frames = Some(50L)
  bad.usec_per_frame = Some(40000L)
  let v2 = avi_stream_default()
  v2.strh_count = 1
  v2.fcc_type = "vids"
  bad.streams.push(v2)
  let rb = avi_report(container=Container::Riff("AVI "), file_size=1000L, bad)
  assert_eq(rb.tracks.length(), 0)
  assert_eq(rb.duration, None)
  assert_eq(rb.bitrate, None)
  assert_eq(rb.tags.length(), 0)
}

///|
// AVI 解析助手的白盒测试（同步）：avih / strh / strf / strn / dmlh 的字段偏移与符号、重复冲突、编码名、
// 时长 / 总帧数口径与溢出防护。

///|
fn avw_le32(v : Int64) -> Bytes {
  Bytes::from_array([
    (v & 0xFFL).to_int().to_byte(),
    ((v >> 8) & 0xFFL).to_int().to_byte(),
    ((v >> 16) & 0xFFL).to_int().to_byte(),
    ((v >> 24) & 0xFFL).to_int().to_byte(),
  ])
}

///|
fn avw_le16(v : Int64) -> Bytes {
  Bytes::from_array([
    (v & 0xFFL).to_int().to_byte(),
    ((v >> 8) & 0xFFL).to_int().to_byte(),
  ])
}

///|
fn avw_zeros(n : Int32) -> Bytes {
  Bytes::make(n, b'\x00')
}

///|
/// fmt 体（WAVEFORMATEX，16 字节小端）：帧长 = 声道 × 位深 ÷ 8
fn avw_fmt(
  tag~ : Int32,
  channels~ : Int32,
  rate~ : Int64,
  bits~ : Int32,
) -> Bytes {
  let align = channels * bits / 8
  avw_le16(tag.to_int64()) +
  avw_le16(channels.to_int64()) +
  avw_le32(rate) +
  avw_le32(rate * align.to_int64()) +
  avw_le16(align.to_int64()) +
  avw_le16(bits.to_int64())
}

///|
test "avi_parse_avih：偏移 0 / 16 / 24 / 32 / 36（μs、总帧、流数、宽、高）；不足 40 不认；重复不同 → 矛盾；dwMaxBytesPerSec 不进事实" {
  let l = avi_layout_default()
  avi_parse_avih(
    l,
    avw_le32(41708L) +
    avw_le32(9999999L) +
    avw_le32(0L) +
    avw_le32(0L) +
    avw_le32(240L) +
    avw_le32(0L) +
    avw_le32(3L) +
    avw_le32(0L) +
    avw_le32(1920L) +
    avw_le32(1080L) +
    avw_zeros(16),
  )
  assert_eq(l.usec_per_frame, Some(41708L))
  assert_eq(l.total_frames, Some(240L))
  assert_eq(l.streams_declared, Some(3L))
  assert_eq(l.frame_width, Some(1920L))
  assert_eq(l.frame_height, Some(1080L))
  assert_false(l.avih_conflict)
  // 不足 40：不认、不计数
  let s = avi_layout_default()
  avi_parse_avih(s, avw_zeros(39))
  assert_eq(s.avih_count, 0)
  // 重复相同：不矛盾；不同（总帧）→ 矛盾
  avi_parse_avih(
    l,
    avw_le32(41708L) +
    avw_le32(1L) +
    avw_le32(0L) +
    avw_le32(0L) +
    avw_le32(240L) +
    avw_le32(0L) +
    avw_le32(3L) +
    avw_le32(0L) +
    avw_le32(1920L) +
    avw_le32(1080L) +
    avw_zeros(16),
  )
  assert_false(l.avih_conflict)
  avi_parse_avih(
    l,
    avw_le32(41708L) +
    avw_le32(0L) +
    avw_le32(0L) +
    avw_le32(0L) +
    avw_le32(241L) +
    avw_le32(0L) +
    avw_le32(3L) +
    avw_le32(0L) +
    avw_le32(1920L) +
    avw_le32(1080L),
  )
  assert_true(l.avih_conflict)
  assert_eq(l.avih_count, 3)
}

///|
test "avi_parse_strh：偏移 0 / 4 / 20 / 24 / 32 / 44；不足 56 不认；重复不同 → 矛盾；avi_stream_duration 的乘法溢出防护" {
  let s = avi_stream_default()
  let body = b"auds" +
    b"\x00\x00\x00\x00" +
    avw_le32(0L) +
    avw_le16(0L) +
    avw_le16(0L) +
    avw_le32(0L) +
    avw_le32(1L) +
    avw_le32(48000L) +
    avw_le32(0L) +
    avw_le32(144000L) +
    avw_le32(0L) +
    avw_le32(0L) +
    avw_le32(4L) +
    avw_zeros(8)
  assert_eq(body.length(), 56)
  avi_parse_strh(s, body, be=false)
  assert_eq(s.fcc_type, "auds")
  assert_eq(s.handler, "????")
  assert_eq(s.scale, 1L)
  assert_eq(s.rate, 48000L)
  assert_eq(s.length, 144000L)
  assert_eq(s.sample_size, 4L)
  assert_eq(avi_stream_duration(s), Some({ units: 144000, timescale: 48000, }))
  // 不足 56：不认
  let t = avi_stream_default()
  avi_parse_strh(t, body[:48].to_owned(), be=false)
  assert_eq(t.strh_count, 0)
  // 重复不同（rate）→ 矛盾 → 时长留空
  avi_parse_strh(
    s,
    b"auds" +
    b"\x00\x00\x00\x00" +
    avw_le32(0L) +
    avw_le16(0L) +
    avw_le16(0L) +
    avw_le32(0L) +
    avw_le32(1L) +
    avw_le32(44100L) +
    avw_le32(0L) +
    avw_le32(144000L) +
    avw_le32(0L) +
    avw_le32(0L) +
    avw_le32(4L) +
    avw_zeros(8),
    be=false,
  )
  assert_true(s.strh_conflict)
  assert_eq(avi_stream_duration(s), None)
  // 乘法溢出：length × scale 超 Int64 → 留空
  let o = avi_stream_default()
  o.rate = 1L
  o.scale = 0x7FFFFFFFFFFFFFFFL
  o.length = 2L
  assert_eq(avi_stream_duration(o), None)
  // rate 0 → 留空
  o.length = 1L
  o.rate = 0L
  assert_eq(avi_stream_duration(o), None)
}

///|
test "avi_parse_strf：视频 BITMAPINFOHEADER 偏移 4 / 8（有符号）/ 14 / 16，负高度取绝对值；音频 WAVEFORMATEX 复用 wav_parse_fmt；重复不同 → 矛盾" {
  let v = avi_stream_default()
  v.fcc_type = "vids"
  v.strh_count = 1
  let bmp = avw_le32(40L) +
    avw_le32(1920L) +
    avw_le32(-1080L & 0xFFFFFFFFL) +
    avw_le16(1L) +
    avw_le16(24L) +
    b"XVID" +
    avw_zeros(20)
  avi_parse_strf(v, bmp, be=false)
  assert_eq(v.width, 1920)
  assert_eq(v.height, 1080)
  assert_eq(v.bit_count, 24)
  assert_eq(v.compression, "XVID")
  // 不足 20：不认
  let w = avi_stream_default()
  w.fcc_type = "vids"
  w.strh_count = 1
  avi_parse_strf(w, bmp[:16].to_owned(), be=false)
  assert_eq(w.strf_count, 0)
  // 重复不同（宽）→ 矛盾
  avi_parse_strf(
    v,
    avw_le32(40L) +
    avw_le32(1280L) +
    avw_le32(720L) +
    avw_le16(1L) +
    avw_le16(24L) +
    b"XVID" +
    avw_zeros(20),
    be=false,
  )
  assert_true(v.strf_conflict)
  // 音频：WAVEFORMATEX 16 字节 → wav_parse_fmt
  let a = avi_stream_default()
  a.fcc_type = "auds"
  a.strh_count = 1
  avi_parse_strf(a, avw_fmt(tag=1, channels=2, rate=48000L, bits=16), be=false)
  let f = a.fmt.unwrap()
  assert_eq(f.tag, 1)
  assert_eq(f.channels, 2)
  assert_eq(f.sample_rate, 48000L)
  assert_eq(f.bits, 16)
  // 重复相同：不矛盾；不同 → 矛盾
  avi_parse_strf(a, avw_fmt(tag=1, channels=2, rate=48000L, bits=16), be=false)
  assert_false(a.strf_conflict)
  avi_parse_strf(a, avw_fmt(tag=1, channels=1, rate=48000L, bits=16), be=false)
  assert_true(a.strf_conflict)
}

///|
test "avi_parse_dmlh / avi_total_status：无 dmlh 无续段按 avih；dmlh 等于 avih 按 dmlh；dmlh 多于 avih 要有续段在文件里（没有 → 矛盾 1）；少于 avih 矛盾；有续段没 dmlh 缺证 2；dmlh 重复不同、avih 矛盾都留空" {
  let l = avi_layout_default()
  l.total_frames = Some(240L)
  assert_eq(avi_total_status(l), (Some(240L), 0))
  // dmlh 短 4（只有总帧数）也认；只收前 4 字节，第二个字段不读
  avi_parse_dmlh(l, avw_le32(480L))
  assert_eq(l.dmlh_count, 1)
  assert_eq(l.dmlh_total, Some(480L))
  // 480 > 240 但没有续段：声明的总数不在文件里 → 矛盾
  assert_eq(avi_total_status(l), (None, 1))
  l.continuations = 1
  assert_eq(avi_total_status(l), (Some(480L), 0))
  assert_eq(avi_total_frames(l), Some(480L))
  // 续段声明超出文件：仍按声明（截断只记录）
  l.continuation_truncated = true
  assert_eq(avi_total_status(l), (Some(480L), 0))
  assert_eq(_avi_truncation_flags(l), (false, true))
  let eq = avi_layout_default()
  eq.total_frames = Some(240L)
  avi_parse_dmlh(eq, avw_le32(240L) + avw_le32(0L))
  assert_eq(avi_total_status(eq), (Some(240L), 0))
  let m = avi_layout_default()
  m.total_frames = Some(240L)
  avi_parse_dmlh(m, avw_le32(100L) + avw_le32(0L))
  assert_eq(avi_total_status(m), (None, 1))
  m.continuations = 3
  assert_eq(avi_total_status(m), (None, 1))
  // 有续段没 dmlh：缺证（与矛盾分开）
  let g = avi_layout_default()
  g.total_frames = Some(240L)
  g.continuations = 1
  assert_eq(avi_total_status(g), (None, 2))
  // 没有 avih：缺证
  let n = avi_layout_default()
  assert_eq(avi_total_status(n), (None, 2))
  let d = avi_layout_default()
  d.total_frames = Some(240L)
  avi_parse_dmlh(d, avw_le32(480L) + avw_le32(0L))
  avi_parse_dmlh(d, avw_le32(481L) + avw_le32(0L))
  assert_true(d.dmlh_conflict)
  assert_eq(avi_total_status(d), (None, 1))
  let c = avi_layout_default()
  c.total_frames = Some(240L)
  c.avih_conflict = true
  assert_eq(avi_total_status(c), (None, 1))
  // 不足 4：不认
  let e = avi_layout_default()
  avi_parse_dmlh(e, avw_zeros(3))
  assert_eq(e.dmlh_count, 0)
}

///|
test "avi_video_codec：先 handler 后 compression（H264 / X264 / DX50 / MJPG / DIB / VP90 / 认不出）" {
  assert_eq(avi_video_codec("H264", "DIB "), Some("h264"))
  assert_eq(avi_video_codec("X264", ""), Some("h264"))
  assert_eq(avi_video_codec("DX50", ""), Some("mpeg4"))
  assert_eq(avi_video_codec("????", "MJPG"), Some("mjpeg"))
  assert_eq(avi_video_codec("DIB ", "DIB "), Some("rawvideo"))
  assert_eq(avi_video_codec("VP90", ""), Some("vp9"))
  assert_eq(avi_video_codec("ZZZZ", "YYYY"), None)
}

///|
test "avi_report：没有 strh 的流不报、id 按顺序、vids 没有 strf 且唯一视频流时用 avih 尺寸、strf 矛盾尺寸清零；txts 出数据轨；容器时长溢出防护" {
  let l = avi_layout_default()
  l.usec_per_frame = Some(40000L)
  l.total_frames = Some(50L)
  l.frame_width = Some(640L)
  l.frame_height = Some(480L)
  // 空流：没有 strh
  l.streams.push(avi_stream_default())
  // 唯一视频流、没有 strf → avih 尺寸
  let v = avi_stream_default()
  v.strh_count = 1
  v.fcc_type = "vids"
  v.handler = "H264"
  v.scale = 1L
  v.rate = 25L
  v.length = 50L
  l.streams.push(v)
  // 字幕流
  let t = avi_stream_default()
  t.strh_count = 1
  t.fcc_type = "txts"
  t.handler = "text"
  t.scale = 1L
  t.rate = 1000L
  t.length = 5000L
  l.streams.push(t)
  let r = avi_report(container=Container::Riff("AVI "), file_size=1000L, l)
  assert_eq(r.tracks.length(), 2)
  match r.tracks[0] {
    Video(x) => {
      assert_eq(x.id, 1)
      assert_eq(x.width, 640)
      assert_eq(x.height, 480)
      assert_eq(x.frame_rate, Some({ num: 25, den: 1, }))
      assert_eq(x.duration, Some({ units: 50, timescale: 25, }))
      assert_eq(x.bit_depth, None)
      assert_eq(x.bitrate, None)
      assert_eq(x.codec_id, Some("H264"))
    }
    _ => fail("应视频")
  }
  match r.tracks[1] {
    Data(d) => {
      assert_eq(d.id, 2)
      assert_eq(d.handler, Some("txts"))
      assert_eq(d.duration, Some({ units: 5000, timescale: 1000, }))
    }
    _ => fail("应数据")
  }
  assert_eq(r.duration, Some({ units: 2000000, timescale: 1000000, }))
  // 容器时长：frames × usec 溢出 → 留空
  let o = avi_layout_default()
  o.usec_per_frame = Some(0x7FFFFFFFFFFFFFFFL)
  o.total_frames = Some(2L)
  assert_eq(
    avi_report(container=Container::Riff("AVI "), file_size=10L, o).duration,
    None,
  )
  // strf 矛盾：尺寸清零
  let s = avi_layout_default()
  s.usec_per_frame = Some(40000L)
  s.total_frames = Some(50L)
  let v2 = avi_stream_default()
  v2.strh_count = 1
  v2.fcc_type = "vids"
  v2.handler = "H264"
  v2.scale = 1L
  v2.rate = 25L
  v2.length = 50L
  v2.strf_count = 2
  v2.strf_conflict = true
  v2.width = 320
  v2.height = 240
  s.streams.push(v2)
  match
    avi_report(container=Container::Riff("AVI "), file_size=10L, s).tracks[0] {
    Video(x) => {
      assert_eq(x.width, 0)
      assert_eq(x.height, 0)
      assert_eq(x.frame_rate, Some({ num: 25, den: 1, }))
    }
    _ => fail("应视频")
  }
}

///|
test "avi_report：音频 PCM 标称码率要块长自洽（声道 × 位深 ÷ 8）才给；块长不自洽、压缩格式、strf 矛盾都留空；声道 / 采样率 / 位深照报" {
  let l = avi_layout_default()
  l.usec_per_frame = Some(40000L)
  l.total_frames = Some(50L)
  let mk = fn(fmt : WavFmt?, conflict : Bool) -> AviStream {
    let a = avi_stream_default()
    a.strh_count = 1
    a.fcc_type = "auds"
    a.scale = 1L
    a.rate = 48000L
    a.length = 48000L
    a.sample_size = 4L
    a.fmt = fmt
    a.strf_count = 1
    a.strf_conflict = conflict
    a
  }
  // 自洽 PCM：2 声道 16 位 → 1536000
  l.streams.push(
    mk(
      wav_parse_fmt(avw_fmt(tag=1, channels=2, rate=48000L, bits=16), be=false),
      false,
    ),
  )
  // 块长不自洽（align 3）：码率留空，其它照报
  l.streams.push(
    mk(
      wav_parse_fmt(
        avw_fmt(tag=1, channels=2, rate=48000L, bits=16)[:12].to_owned() +
        avw_le16(3L) +
        avw_le16(16L),
        be=false,
      ),
      false,
    ),
  )
  // MP3（tag 0x55）：码率留空
  l.streams.push(
    mk(
      wav_parse_fmt(
        avw_fmt(tag=0x55, channels=2, rate=44100L, bits=0),
        be=false,
      ),
      false,
    ),
  )
  // strf 矛盾：格式事实全留空
  l.streams.push(
    mk(
      wav_parse_fmt(avw_fmt(tag=1, channels=2, rate=48000L, bits=16), be=false),
      true,
    ),
  )
  let r = avi_report(container=Container::Riff("AVI "), file_size=10L, l)
  assert_eq(r.tracks.length(), 4)
  match r.tracks[0] {
    Audio(a) => {
      assert_eq(a.bitrate, Some(1536000))
      assert_eq(a.codec, Some("pcm_s16le"))
      assert_eq(a.codec_id, Some("0001"))
      assert_eq(a.duration, Some({ units: 48000, timescale: 48000, }))
    }
    _ => fail("应音频")
  }
  match r.tracks[1] {
    Audio(a) => {
      assert_eq(a.bitrate, None)
      assert_eq(a.channels, Some(2))
      assert_eq(a.bit_depth, Some(16))
    }
    _ => fail("应音频")
  }
  match r.tracks[2] {
    Audio(a) => {
      assert_eq(a.bitrate, None)
      assert_eq(a.codec, Some("mp3"))
      assert_eq(a.bit_depth, None)
    }
    _ => fail("应音频")
  }
  match r.tracks[3] {
    Audio(a) => {
      assert_eq(a.bitrate, None)
      assert_eq(a.channels, None)
      assert_eq(a.codec, None)
    }
    _ => fail("应音频")
  }
}

///|
test "avi_parse_strn：第一份名保留，第二份不同 → 名留空；全空白不收" {
  let s = avi_stream_default()
  avi_parse_strn(s, b"video\x00")
  assert_eq(s.name, Some("video"))
  avi_parse_strn(s, b"other\x00")
  assert_eq(s.name, None)
  let t = avi_stream_default()
  avi_parse_strn(t, b"   ")
  assert_eq(t.name, Some(""))
}

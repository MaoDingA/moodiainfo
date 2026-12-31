///|
/// mkv.mbt 解析层的白盒测试：元素头、UTF-8、Info、Tracks 都是包内私有，这里同包直测。
/// 夹具全部手造（mkv_fixture_wbtest.mbt 的 EBML 编码器），驱动 `mkf_run` 模仿 probe_read_window
/// 的预算规则喂字节，并记录每次读取的位置与长度——断言的是真实读取范围。
/// 这些是合成单测，不计入 MediaInfo 字段覆盖率。

///|
fn mkf_file(seg_body : Bytes) -> Bytes {
  mkf_ebml("matroska") + mkf_segment(seg_body)
}

///|
/// 一条最小的视频轨：轨号 `n`、H.264，宽高可选。
fn mkf_vtrack(n : Int64, width~ : Int64?, height~ : Int64?) -> Bytes {
  mkf_track(
    mkf_el(0xD7, mkf_uint(n)) +
    mkf_el(0x83, mkf_uint(1)) +
    mkf_el(0x86, mkf_s("V_MPEG4/ISO/AVC")) +
    mkf_video(width~, height~),
  )
}

///|
/// 一条最小的 Opus 音频轨。
fn mkf_atrack(n : Int64) -> Bytes {
  mkf_track(
    mkf_el(0xD7, mkf_uint(n)) +
    mkf_el(0x83, mkf_uint(2)) +
    mkf_el(0x86, mkf_s("A_OPUS")) +
    mkf_audio(sampling=Some(48000.0), channels=Some(2L), bit_depth=None),
  )
}

///|
fn track_id_of(t : Track) -> Int32 {
  match t {
    Video(v) => v.id
    Audio(a) => a.id
    Subtitle(s) => s.id
    Data(d) => d.id
    Timecode(tc) => tc.id
    Chapter(c) => c.id
  }
}

// ---------- 元素头与字符串 ----------

///|
test "元素头：最短与非最短编码、4 字节 ID、未知尺寸、大尺寸、非法" {
  // 最短：1 字节 ID + 1 字节尺寸
  match mkv_read_header(mkf_id(0xAE) + mkf_size(5L), at=0) {
    Some(h) => {
      assert_eq(h.id, 0xAE)
      assert_eq(h.size, 5L)
      assert_true(h.known)
      assert_eq(h.len, 2)
    }
    None => fail("应为 Some")
  }
  // 非最短：尺寸补齐到 3 字节，值不变
  match mkv_read_header(mkf_id(0xAE) + mkf_size_padded(5L, 3), at=0) {
    Some(h) => {
      assert_eq(h.size, 5L)
      assert_eq(h.len, 4)
    }
    None => fail("应为 Some")
  }
  // 4 字节 ID（含标记位）+ 2 字节尺寸
  match mkv_read_header(mkf_id(0x1A45DFA3) + mkf_size(300L), at=0) {
    Some(h) => {
      assert_eq(h.id, 0x1A45DFA3)
      assert_eq(h.size, 300L)
      assert_eq(h.len, 6)
    }
    None => fail("应为 Some")
  }
  // 未知尺寸：1 字节 0xFF、2 字节 7F FF、8 字节 01 FF…FF
  for w in [1, 2, 8] {
    match mkv_read_header(mkf_id(0x1F43B675) + mkf_size_unknown(w), at=0) {
      Some(h) => {
        assert_false(h.known)
        assert_eq(h.len, 4 + w)
      }
      None => fail("应为 Some")
    }
  }
  // 8 字节尺寸 01 80 00 00 00 00 00 00 = 2^55，不是未知
  match
    mkv_read_header(mkf_id(0xEC) + b"\x01\x80\x00\x00\x00\x00\x00\x00", at=0) {
    Some(h) => {
      assert_true(h.known)
      assert_eq(h.size, 36028797018963968L)
    }
    None => fail("应为 Some")
  }
  // 2 字节尺寸 7F 7F 是已知尺寸 0x3F7F = 16255，7F FF 才是未知
  match mkv_read_header(mkf_id(0xEC) + b"\x7F\x7F", at=0) {
    Some(h) => {
      assert_true(h.known)
      assert_eq(h.size, 16255L)
    }
    None => fail("应为 Some")
  }
  // 截断：只有 ID；尺寸缺一半；ID 缺一半
  assert_true(mkv_read_header(mkf_id(0xAE), at=0) is None)
  assert_true(
    mkv_read_header(mkf_id(0x1A45DFA3) + b"\x01\x80\x00", at=0) is None,
  )
  assert_true(mkv_read_header(b"\x1A\x45", at=0) is None)
  // 首字节 0、ID 超过 4 字节（首字节 0x10）：非法
  assert_true(mkv_read_header(b"\x00\x01", at=0) is None)
  assert_true(mkv_read_header(b"\x10\x00\x00\x00\x00\x01", at=0) is None)
  // 负偏移
  assert_true(mkv_read_header(mkf_id(0xAE) + mkf_size(5L), at=-1) is None)
}

///|
test "UTF-8：标准库 decode_lossy——非法字节各换一个 U+FFFD，整段截断的尾巴只换一个" {
  assert_eq(mkv_utf8(mkf_s("夜航"), 0, end=6), "夜航")
  assert_eq(mkv_utf8(mkf_s("a😀b"), 0, end=6), "a😀b")
  assert_eq(mkv_utf8(b"abc", 0, end=3), "abc")
  // 孤立的续字节
  assert_eq(mkv_utf8(b"\x80ab", 0, end=3), "\u{FFFD}ab")
  // 长编码 C00 80
  assert_eq(mkv_utf8(b"\xC0\x80", 0, end=2), "\u{FFFD}\u{FFFD}")
  // 代理区 ED A0 80
  assert_eq(mkv_utf8(b"\xED\xA0\x80", 0, end=3), "\u{FFFD}\u{FFFD}\u{FFFD}")
  // 超过 U+10FFFF
  assert_eq(
    mkv_utf8(b"\xF4\x90\x80\x80", 0, end=4),
    "\u{FFFD}\u{FFFD}\u{FFFD}\u{FFFD}",
  )
  // 末尾截断的序列：标准库对整段截断的尾巴只换一个 U+FFFD（手写版曾逐字节换成 2 / 1 / 3 个，这是唯一差异）
  assert_eq(mkv_utf8(b"\xE4\xB8", 0, end=2), "\u{FFFD}")
  assert_eq(mkv_utf8(b"\xC3", 0, end=1), "\u{FFFD}")
  assert_eq(mkv_utf8(b"\xF0\x9F\x98", 0, end=3), "\u{FFFD}")
  // 首字节合法、后续不是续字节：坏字节换一个，好字节照留
  assert_eq(mkv_utf8(b"\xC2\x41", 0, end=2), "\u{FFFD}A")
  assert_eq(mkv_utf8(b"\xFF\xE4\xB8\xAD", 0, end=4), "\u{FFFD}中")
  // 开头的 BOM 原样保留成 U+FEFF，不丢字节也不特殊处理
  assert_eq(mkv_utf8(b"\xEF\xBB\xBFx", 0, end=4), "\u{FEFF}x")
  // 空范围、起点为负、起点越界都是空串
  assert_eq(mkv_utf8(b"abc", 2, end=2), "")
  assert_eq(mkv_utf8(b"abc", -1, end=3), "")
  assert_eq(mkv_utf8(b"abc", 5, end=9), "")
  // 终点越界按数据长度截
  assert_eq(mkv_utf8(b"ab\xC3\xA9", 0, end=100), "abé")
  // 最多解码 mkv_max_string 字节
  let long = Bytes::makei(mkv_max_string + 100, fn(_) { b'\x61' })
  assert_eq(mkv_utf8(long, 0, end=long.length()).length(), mkv_max_string)
}

// ---------- Info ----------

///|
test "Info：Duration × TimestampScale 换成整数纳秒；TimestampScale 缺省 1 毫秒 tick" {
  // 5.5 tick × 1 ms = 5_500_000 ns（5.5 毫秒）；总平均码率 = 文件字节 × 8 ÷ 0.0055 s = 字节 × 16000 / 11
  let file = mkf_file(mkf_info(scale=Some(1000000L), duration=Some(5.5)))
  let (r, _) = mkf_run_bytes(file)
  assert_eq(r.container, Matroska("matroska"))
  assert_eq(r.file_size, file.length().to_int64())
  assert_eq(r.duration, Some(mkf_ns(5500000L)))
  assert_eq(r.bitrate, Some(file.length().to_int64() * 16000L / 11L))
  assert_eq(r.tracks, [])
  assert_eq(r.chapters, [])
  // 100 µs tick × 1000 = 0.1 s
  let (r2, _) = mkf_run_bytes(
    mkf_file(mkf_info(scale=Some(100000L), duration=Some(1000.0))),
  )
  assert_eq(r2.duration, Some(mkf_ns(100000000L)))
  // 没有 TimestampScale：按规范默认 1_000_000
  let (r3, _) = mkf_run_bytes(
    mkf_file(mkf_info(scale=None, duration=Some(2.0))),
  )
  assert_eq(r3.duration, Some(mkf_ns(2000000L)))
  // 4 字节浮点的 Duration 1.5
  let info32 = mkf_el(
    0x1549A966,
    mkf_el(0x4489, mkf_f32(Float::from_double(1.5))),
  )
  let (r4, _) = mkf_run_bytes(mkf_file(info32))
  assert_eq(r4.duration, Some(mkf_ns(1500000L)))
  // 没有时长就没有码率
  let (r5, _) = mkf_run_bytes(
    mkf_file(mkf_info(scale=Some(1000000L), duration=None)),
  )
  assert_true(r5.duration is None)
  assert_true(r5.bitrate is None)
}

///|
test "Info：非法的 TimestampScale 或 Duration 不报假时长；空体按缺省" {
  // TimestampScale 为 0
  let zero = mkf_el(
    0x1549A966,
    mkf_el(0x2AD7B1, mkf_uint(0L)) + mkf_el(0x4489, mkf_f64(3.0)),
  )
  assert_true(mkf_run_bytes(mkf_file(zero)).0.duration is None)
  // 8 字节但首位 ≥ 0x80：放不进 Int64
  let big = mkf_el(
    0x1549A966,
    mkf_el(0x2AD7B1, mkf_be(0x8000000000000000L, 8)) +
    mkf_el(0x4489, mkf_f64(3.0)),
  )
  assert_true(mkf_run_bytes(mkf_file(big)).0.duration is None)
  // 9 字节的 TimestampScale
  let wide = mkf_el(
    0x1549A966,
    mkf_el(0x2AD7B1, b"\x00\x00\x00\x00\x00\x00\x00\x00\x01") +
    mkf_el(0x4489, mkf_f64(3.0)),
  )
  assert_true(mkf_run_bytes(mkf_file(wide)).0.duration is None)
  // 负数、NaN、无穷、3 字节的 Duration
  for bad in [-1.0, 0.0 / 0.0, 1.0 / 0.0] {
    let d = mkf_el(0x1549A966, mkf_el(0x4489, mkf_f64(bad)))
    assert_true(mkf_run_bytes(mkf_file(d)).0.duration is None)
  }
  let short = mkf_el(0x1549A966, mkf_el(0x4489, b"\x3F\x80\x00"))
  assert_true(mkf_run_bytes(mkf_file(short)).0.duration is None)
  // TimestampScale 空体（长度 0）：按缺省 1_000_000
  let empty = mkf_el(
    0x1549A966,
    mkf_el(0x2AD7B1, b"") + mkf_el(0x4489, mkf_f64(2.0)),
  )
  assert_eq(mkf_run_bytes(mkf_file(empty)).0.duration, Some(mkf_ns(2000000L)))
  // Duration 空体：没有时长
  let empty_dur = mkf_el(0x1549A966, mkf_el(0x4489, b""))
  assert_true(mkf_run_bytes(mkf_file(empty_dur)).0.duration is None)
}

///|
test "重复的 Info / Tracks：只认第一个" {
  let info1 = mkf_info(scale=Some(1000000L), duration=Some(1.0))
  let info2 = mkf_info(scale=Some(1000000L), duration=Some(9.0))
  let tracks1 = mkf_tracks(mkf_vtrack(1L, width=None, height=None))
  let tracks2 = mkf_tracks(mkf_vtrack(2L, width=None, height=None))
  let (r, _) = mkf_run_bytes(mkf_file(info1 + info2 + tracks1 + tracks2))
  assert_eq(r.duration, Some(mkf_ns(1000000L)))
  assert_eq(r.tracks.length(), 1)
  assert_eq(mkf_video_of(r, 0).id, 1)
}

// ---------- Tracks ----------

///|
test "Tracks：视频、音频、字幕、数据多条轨，子元素顺序随意，字段可靠" {
  // 视频轨：Video 在轨号之前，名称是中文，CodecPrivate 不解析
  let t_video = mkf_track(
    mkf_video(width=Some(1920L), height=Some(1080L), interlaced=Some(1L)) +
    mkf_el(0x83, mkf_uint(1)) +
    mkf_el(0x86, mkf_s("V_MPEG4/ISO/AVC")) +
    mkf_el(0xD7, mkf_uint(1L)) +
    mkf_el(0x536E, mkf_s("夜航正片")) +
    mkf_el(0x22B59C, mkf_s("zho")) +
    mkf_el(0x63A2, b"\x01\x02\x03"),
  )
  // 音频轨：AAC 带后缀、48 kHz、2 声道、24 位；没写语言 → 规范默认 eng
  let t_audio = mkf_track(
    mkf_el(0xD7, mkf_uint(2L)) +
    mkf_el(0x83, mkf_uint(2)) +
    mkf_el(0x86, mkf_s("A_AAC/MPEG4/LC")) +
    mkf_audio(sampling=Some(48000.0), channels=Some(2L), bit_depth=Some(24L)) +
    mkf_el(0x536E, mkf_s("评论")),
  )
  // 字幕轨：只有 LanguageIETF
  let t_sub = mkf_track(
    mkf_el(0xD7, mkf_uint(3L)) +
    mkf_el(0x83, mkf_uint(17L)) +
    mkf_el(0x86, mkf_s("S_TEXT/UTF8")) +
    mkf_el(0x22B59D, mkf_s("en-US")),
  )
  // 元数据轨（类型 33）：装成数据轨，处理器名 metadata
  let t_meta = mkf_track(
    mkf_el(0xD7, mkf_uint(4L)) + mkf_el(0x83, mkf_uint(33L)),
  )
  // 没有轨号：不进报告
  let t_nonum = mkf_track(mkf_el(0x83, mkf_uint(1)))
  // 认不出的类型和编码：数据轨，编码留空、原始 ID 保留
  let t_unk = mkf_track(
    mkf_el(0xD7, mkf_uint(5L)) +
    mkf_el(0x83, mkf_uint(99L)) +
    mkf_el(0x86, mkf_s("X_FOO")),
  )
  let file = mkf_file(
    mkf_info(scale=Some(1000000L), duration=Some(10.0)) +
    mkf_tracks(t_video + t_audio + t_sub + t_meta + t_nonum + t_unk),
  )
  let (r, _) = mkf_run_bytes(file)
  assert_eq(r.tracks.length(), 5)
  let v = mkf_video_of(r, 0)
  assert_eq(v.id, 1)
  assert_eq(v.codec, Some("h264"))
  assert_eq(v.codec_id, Some("V_MPEG4/ISO/AVC"))
  assert_eq(v.title, Some("夜航正片"))
  assert_eq(v.language, Some("zho"))
  assert_eq(v.width, 1920)
  assert_eq(v.height, 1080)
  assert_eq(v.interlaced, Some(true))
  assert_true(v.frame_rate is None)
  assert_true(v.duration is None)
  assert_true(v.playback_duration is None)
  assert_true(v.bitrate is None)
  let a = mkf_audio_of(r, 0)
  assert_eq(a.id, 2)
  assert_eq(a.codec, Some("aac"))
  assert_eq(a.codec_id, Some("A_AAC/MPEG4/LC"))
  assert_eq(a.title, Some("评论"))
  assert_eq(a.language, Some("eng"))
  assert_eq(a.sample_rate, Some(48000))
  assert_eq(a.channels, Some(2))
  assert_eq(a.bit_depth, Some(24))
  assert_true(a.duration is None)
  for t in r.tracks {
    match t {
      Track::Subtitle(s) => {
        assert_eq(s.id, 3)
        assert_eq(s.codec, Some("subrip"))
        assert_eq(s.language, Some("en-US"))
      }
      Track::Data(d) =>
        if d.id == 4 {
          assert_eq(d.handler, Some("metadata"))
        } else {
          assert_eq(d.id, 5)
          assert_eq(d.handler, None)
          assert_eq(d.codec, None)
          assert_eq(d.codec_id, Some("X_FOO"))
        }
      _ => ()
    }
  }
  // 轨道按文件里的顺序
  let ids = [ for t in r.tracks => track_id_of(t) ]
  assert_eq(ids, [1, 2, 3, 4, 5])
}

///|
test "Tracks：缺省值与非法值——隔行标志、音频缺省、输出采样率、PCM 按位深、非法尺寸" {
  let t_v0 = mkf_track(
    mkf_el(0xD7, mkf_uint(1L)) +
    mkf_el(0x83, mkf_uint(1)) +
    mkf_video(width=Some(10L), height=Some(20L), interlaced=Some(0L)),
  )
  let t_v2 = mkf_track(
    mkf_el(0xD7, mkf_uint(2L)) +
    mkf_el(0x83, mkf_uint(1)) +
    mkf_video(width=Some(10L), height=Some(20L), interlaced=Some(2L)),
  )
  let t_vn = mkf_track(
    mkf_el(0xD7, mkf_uint(3L)) +
    mkf_el(0x83, mkf_uint(1)) +
    mkf_video(width=Some(10L), height=Some(20L)),
  )
  // 像素尺寸 0 和超过 Int32：都按未知 0
  let t_vbad = mkf_track(
    mkf_el(0xD7, mkf_uint(4L)) +
    mkf_el(0x83, mkf_uint(1)) +
    mkf_video(width=Some(0L), height=Some(4294967296L)),
  )
  // 空 Audio：按规范默认 8000 Hz、1 声道
  let t_a_empty = mkf_track(
    mkf_el(0xD7, mkf_uint(5L)) +
    mkf_el(0x83, mkf_uint(2)) +
    mkf_audio(sampling=None, channels=None, bit_depth=None),
  )
  // 连 Audio 元素都没有：同样按缺省
  let t_a_none = mkf_track(
    mkf_el(0xD7, mkf_uint(6L)) + mkf_el(0x83, mkf_uint(2)),
  )
  // OutputSamplingFrequency 优先
  let t_a_out = mkf_track(
    mkf_el(0xD7, mkf_uint(7L)) +
    mkf_el(0x83, mkf_uint(2)) +
    mkf_audio(
      sampling=Some(48000.0),
      channels=Some(6L),
      bit_depth=None,
      output=Some(96000.0),
    ),
  )
  // PCM 24 位小端
  let t_pcm24 = mkf_track(
    mkf_el(0xD7, mkf_uint(8L)) +
    mkf_el(0x83, mkf_uint(2)) +
    mkf_el(0x86, mkf_s("A_PCM/INT/LIT")) +
    mkf_audio(sampling=None, channels=None, bit_depth=Some(24L)),
  )
  // PCM 没写位深：编码留空
  let t_pcm_unk = mkf_track(
    mkf_el(0xD7, mkf_uint(9L)) +
    mkf_el(0x83, mkf_uint(2)) +
    mkf_el(0x86, mkf_s("A_PCM/INT/BIG")) +
    mkf_audio(sampling=None, channels=None, bit_depth=None),
  )
  // PCM 32 位大端
  let t_pcm32 = mkf_track(
    mkf_el(0xD7, mkf_uint(10L)) +
    mkf_el(0x83, mkf_uint(2)) +
    mkf_el(0x86, mkf_s("A_PCM/INT/BIG")) +
    mkf_audio(sampling=None, channels=None, bit_depth=Some(32L)),
  )
  // 声道 0、采样率是 3 字节的坏浮点：留空
  let t_a_bad = mkf_track(
    mkf_el(0xD7, mkf_uint(11L)) +
    mkf_el(0x83, mkf_uint(2)) +
    mkf_audio(
      sampling=None,
      channels=Some(0L),
      bit_depth=None,
      extra=mkf_el(0xB5, b"\x3F\x80\x00"),
    ),
  )
  // 采样率无穷
  let t_a_inf = mkf_track(
    mkf_el(0xD7, mkf_uint(12L)) +
    mkf_el(0x83, mkf_uint(2)) +
    mkf_audio(sampling=Some(1.0 / 0.0), channels=None, bit_depth=None),
  )
  // 类型超过 Int32：装成数据轨，处理器名留空
  let t_type_big = mkf_track(
    mkf_el(0xD7, mkf_uint(13L)) + mkf_el(0x83, mkf_be(4294967296L, 8)),
  )
  let file = mkf_file(
    mkf_tracks(
      t_v0 +
      t_v2 +
      t_vn +
      t_vbad +
      t_a_empty +
      t_a_none +
      t_a_out +
      t_pcm24 +
      t_pcm_unk +
      t_pcm32 +
      t_a_bad +
      t_a_inf +
      t_type_big,
    ),
  )
  let (r, _) = mkf_run_bytes(file)
  assert_eq(r.tracks.length(), 13)
  // FlagInterlaced 规范：0 未指定 → None（avc1 修正：上一版把 0 当「不隔行」）；2 逐行 → false
  assert_true(mkf_video_of(r, 0).interlaced is None)
  assert_eq(mkf_video_of(r, 1).interlaced, Some(false))
  assert_true(mkf_video_of(r, 2).interlaced is None)
  assert_eq(mkf_video_of(r, 3).width, 0)
  assert_eq(mkf_video_of(r, 3).height, 0)
  let a_empty = mkf_audio_of(r, 0)
  assert_eq(a_empty.sample_rate, Some(8000))
  assert_eq(a_empty.channels, Some(1))
  assert_true(a_empty.bit_depth is None)
  assert_true(a_empty.codec is None)
  assert_eq(mkf_audio_of(r, 1).sample_rate, Some(8000))
  assert_eq(mkf_audio_of(r, 1).channels, Some(1))
  assert_eq(mkf_audio_of(r, 2).sample_rate, Some(96000))
  assert_eq(mkf_audio_of(r, 2).channels, Some(6))
  let pcm24 = mkf_audio_of(r, 3)
  assert_eq(pcm24.codec, Some("pcm_s24le"))
  assert_eq(pcm24.sample_rate, Some(8000))
  assert_eq(pcm24.channels, Some(1))
  assert_eq(pcm24.bit_depth, Some(24))
  assert_true(mkf_audio_of(r, 4).codec is None)
  assert_eq(mkf_audio_of(r, 5).codec, Some("pcm_s32be"))
  assert_eq(mkf_audio_of(r, 6).channels, None)
  assert_eq(mkf_audio_of(r, 6).sample_rate, None)
  assert_eq(mkf_audio_of(r, 7).sample_rate, None)
  for t in r.tracks {
    match t {
      Data(d) => {
        assert_eq(d.id, 13)
        assert_eq(d.handler, None)
      }
      _ => ()
    }
  }
}

///|
test "编码映射：带后缀的家族、DTS 系、字幕几种" {
  let ids = [
    ("A_AAC", "aac"),
    ("A_AAC/MPEG2/LC", "aac"),
    ("A_DTS", "dts"),
    ("A_DTS/EXPRESS", "dts"),
    ("A_EAC3", "eac3"),
    ("A_TRUEHD", "truehd"),
    ("A_MPEG/L2", "mp2"),
    ("A_FLAC", "flac"),
    ("A_MS/ACM", ""),
    ("A_WAVPACK4", "wavpack"),
  ]
  for (cid, want) in ids {
    let got = mkv_audio_codec(cid, bit_depth=None)
    assert_eq(
      match got {
        Some(v) => v
        None => ""
      },
      want,
    )
  }
  let vids = [
    ("V_MPEGH/ISO/HEVC", "hevc"),
    ("V_AV1", "av1"),
    ("V_VP9", "vp9"),
    ("V_MPEG4/ISO/ASP", "mpeg4"),
    ("V_THEORA", "theora"),
    ("V_MS/VFW/FOURCC", ""),
    ("V_MPEG2", "mpeg2video"),
  ]
  for (cid, want) in vids {
    let got = mkv_video_codec(cid)
    assert_eq(
      match got {
        Some(v) => v
        None => ""
      },
      want,
    )
  }
  let subs = [
    ("S_TEXT/UTF8", "subrip"),
    ("S_TEXT/ASS", "ass"),
    ("S_TEXT/WEBVTT", "webvtt"),
    ("S_HDMV/PGS", "pgssub"),
    ("S_DVBSUB", "dvbsub"),
    ("S_VOBSUB", "dvdsub"),
    ("S_NOPE", ""),
  ]
  for (cid, want) in subs {
    let got = mkv_subtitle_codec(cid)
    assert_eq(
      match got {
        Some(v) => v
        None => ""
      },
      want,
    )
  }
  // PCM 浮点 32 / 64
  assert_eq(
    mkv_audio_codec("A_PCM/FLOAT/IEEE", bit_depth=Some(32)),
    Some("pcm_f32le"),
  )
  assert_eq(
    mkv_audio_codec("A_PCM/FLOAT/IEEE", bit_depth=Some(64)),
    Some("pcm_f64le"),
  )
  assert_eq(mkv_audio_codec("A_PCM/FLOAT/IEEE", bit_depth=Some(16)), None)
  assert_eq(mkv_audio_codec("A_PCM/INT/LIT", bit_depth=Some(8)), Some("pcm_u8"))
}

///|
/// 夹具独立锚点：不经 mkf_id，直接拿 Matroska 规范里的原始 ID 字节核元素头，
/// 免得夹具和解析器互相自证。
test "元素头锚点：规范原始字节——TrackEntry AE、Segment 18 53 80 67、EBML 头 1A 45 DF A3" {
  match mkv_read_header(b"\xAE\x81\x01", at=0) {
    Some(h) => {
      assert_eq(h.id, 0xAE)
      assert_eq(h.size, 1L)
      assert_eq(h.len, 2)
    }
    None => fail("TrackEntry 头应为 Some")
  }
  match
    mkv_read_header(b"\x18\x53\x80\x67\x01\x00\x00\x00\x00\x00\x00\x00", at=0) {
    Some(h) => {
      assert_eq(h.id, 0x18538067)
      assert_eq(h.size, 0L)
      assert_eq(h.len, 12)
      assert_true(h.known)
    }
    None => fail("Segment 头应为 Some")
  }
  match mkv_read_header(b"\x1A\x45\xDF\xA3\x8F", at=0) {
    Some(h) => {
      assert_eq(h.id, 0x1A45DFA3)
      assert_eq(h.size, 15L)
      assert_eq(h.len, 5)
    }
    None => fail("EBML 头应为 Some")
  }
  // 用规范原始字节核夹具编码器本身：mkf_id 对这三个 ID 必须产出同样的字节
  assert_eq(mkf_id(0xAE), b"\xAE")
  assert_eq(mkf_id(0x18538067), b"\x18\x53\x80\x67")
  assert_eq(mkf_id(0x1A45DFA3), b"\x1A\x45\xDF\xA3")
  assert_eq(mkf_size(15L), b"\x8F")
}

///|
/// 一条带语言标签的视频轨：`lang` 是 Language，`ietf` 是 LanguageIETF。
fn mkf_lang_track(n : Int64, lang~ : Bytes, ietf~ : Bytes) -> Bytes {
  mkf_track(
    mkf_el(0xD7, mkf_uint(n)) +
    mkf_el(0x83, mkf_uint(1)) +
    mkf_el(0x86, b"V_VP9") +
    mkf_el(0x22B59C, lang) +
    mkf_el(0x22B59D, ietf),
  )
}

///|

///|
/// 重复 `n` 次同一个字符：Bytes 版给元素体，String 版给期望值。
fn mkf_rep_bytes(n : Int32, c : Char) -> Bytes {
  Bytes::makei(n, fn(_) { c.to_int().to_byte() })
}

///|
fn mkf_rep_str(n : Int32, c : Char) -> String {
  let sb = StringBuilder()
  for _ in 0..<n {
    sb.write_char(c)
  }
  sb.to_string()
}

///|
test "语言：LanguageIETF 有效时优先（规范口径），无效或缺失时退回 Language，都没有是 eng" {
  let cases : Array[(Bytes, Bytes, String)] = [
    (b"zho", b"en-US", "en-US"),
    (b"zho", b"zh-Hans-CN", "zh-Hans-CN"),
    (b"zho", b"", "zho"),
    (b"zho", b"zh_CN", "zho"),
    (b"zho", b"en US", "zho"),
    (b"zho", b"?", "zho"),
    (b"zho", mkf_rep_bytes(36, 'a'), "zho"),
    (b"zho", mkf_rep_bytes(35, 'b'), mkf_rep_str(35, 'b')),
    (b"", b"ja", "ja"),
    (b"", b"", "eng"),
  ]
  let mut tracks = b""
  let mut n = 1
  for (lang, ietf, _) in cases {
    tracks = tracks + mkf_lang_track(n.to_int64(), lang~, ietf~)
    n = n + 1
  }
  let (r, _) = mkf_run_bytes(mkf_file(mkf_tracks(tracks)))
  assert_eq(r.tracks.length(), cases.length())
  for i, t in r.tracks {
    match t {
      Video(v) => assert_eq(v.language, Some(cases[i].2))
      _ => fail("应为视频轨")
    }
  }
}

///|
/// 一条音频轨，只带 OutputSamplingFrequency 的给定值（走取整路径）。
fn mkf_hz_track(n : Int64, hz : Double) -> Bytes {
  mkf_track(
    mkf_el(0xD7, mkf_uint(n)) +
    mkf_el(0x83, mkf_uint(2)) +
    mkf_el(0x86, b"A_OPUS") +
    mkf_el(0xE1, mkf_el(0x78B5, mkf_f64(hz))),
  )
}

///|
test "采样率：先取整再核范围——不报 0，不让 2^31 附近饱和成 Int32 最大值" {
  let cases : Array[(Double, Int32?)] = [
    (0.4, None),
    (0.5, Some(1)),
    (0.6, Some(1)),
    (1.0, Some(1)),
    (8000.4, Some(8000)),
    (8000.5, Some(8001)),
    (44100.0, Some(44100)),
    (192000.0, Some(192000)),
    (2147483646.5, Some(2147483647)),
    (2147483647.0, Some(2147483647)),
    (2147483647.5, None),
    (2147483648.0, None),
    (4294967296.0, None),
    (-1.0, None),
    (0.0, None),
    (1.0 / 0.0, None),
    (0.0 / 0.0, None),
  ]
  let mut tracks = b""
  let mut n = 1
  for (hz, _) in cases {
    tracks = tracks + mkf_hz_track(n.to_int64(), hz)
    n = n + 1
  }
  let (r, _) = mkf_run_bytes(mkf_file(mkf_tracks(tracks)))
  assert_eq(r.tracks.length(), cases.length())
  for i, t in r.tracks {
    match t {
      Audio(a) => assert_eq(a.sample_rate, cases[i].1)
      _ => fail("应为音频轨")
    }
  }
  // 没写 OutputSamplingFrequency 时 SamplingFrequency 走同一条取整路径
  let t = mkf_track(
    mkf_el(0xD7, mkf_uint(1L)) +
    mkf_el(0x83, mkf_uint(2)) +
    mkf_el(0xE1, mkf_el(0xB5, mkf_f64(0.4))),
  )
  let (r2, _) = mkf_run_bytes(mkf_file(mkf_tracks(t)))
  assert_eq(mkf_audio_of(r2, 0).sample_rate, None)
}

///|
fn mkf_vtrack_colour(n : Int64, colour : Bytes) -> Bytes {
  mkf_track(
    mkf_el(0xD7, mkf_uint(n)) +
    mkf_el(0x83, mkf_uint(1)) +
    mkf_el(0x86, b"V_MPEGH/ISO/HEVC") +
    mkf_video(width=Some(1920L), height=Some(1080L), colour~),
  )
}

///|
test "Colour：写了的代码原样进 ColorInfo，缺省 / 未定义（2）/ 非法留 None，BitsPerChannel 进位深" {
  let full = mkf_colour(
    matrix=Some(1L),
    transfer=Some(16L),
    primaries=Some(9L),
    range=Some(1L),
    bits=Some(10L),
  )
  // 矩阵 / 传递 / 原色的规范值 2 是「未定义」→ 留空；Range 的 2 是 Full（mkv6 修正），所以这里不写 Range
  let undefined = mkf_colour(
    matrix=Some(2L),
    transfer=Some(2L),
    primaries=Some(2L),
    range=None,
    bits=None,
  )
  let reserved = mkf_colour(
    matrix=Some(3L),
    transfer=Some(18L),
    primaries=Some(12L),
    range=Some(5L),
    bits=Some(256L),
  )
  let limited = mkf_colour(
    matrix=None,
    transfer=None,
    primaries=None,
    range=Some(0L),
    bits=Some(8L),
  )
  let bits_zero = mkf_colour(
    matrix=None,
    transfer=None,
    primaries=None,
    range=None,
    bits=Some(0L),
  )
  let too_big = mkf_colour(
    matrix=Some(256L),
    transfer=None,
    primaries=None,
    range=None,
    bits=None,
  )
  let empty = mkf_colour(
    matrix=None,
    transfer=None,
    primaries=None,
    range=None,
    bits=None,
  )
  let file = mkf_file(
    mkf_tracks(
      mkf_vtrack_colour(1L, full) +
      mkf_vtrack_colour(2L, undefined) +
      mkf_vtrack_colour(3L, reserved) +
      mkf_vtrack_colour(4L, limited) +
      mkf_vtrack_colour(5L, bits_zero) +
      mkf_vtrack_colour(6L, too_big) +
      mkf_vtrack_colour(7L, empty) +
      mkf_vtrack_colour(8L, b""),
    ),
  )
  let (r, _) = mkf_run_bytes(file)
  assert_eq(r.tracks.length(), 8)
  // 1：全有；位深来自 BitsPerChannel
  let v1 = mkf_video_of(r, 0)
  // 规范：Range 1 = Broadcast Limited → full_range=false（mkv6 修正：上一版把 0/1 弄反）
  assert_eq(
    v1.color,
    Some({
      primaries: Some(9),
      transfer: Some(16),
      matrix: Some(1),
      full_range: Some(false),
    }),
  )
  assert_eq(v1.bit_depth, Some(10))
  // 2：规范值 2 是「未定义」，各项留空，整个 color 为 None
  let v2 = mkf_video_of(r, 1)
  assert_true(v2.color is None)
  assert_true(v2.bit_depth is None)
  // 3：保留值按整数代码原样存；Range 只认 0 / 1；BitsPerChannel 256 非法
  let v3 = mkf_video_of(r, 2)
  assert_eq(
    v3.color,
    Some({
      primaries: Some(12),
      transfer: Some(18),
      matrix: Some(3),
      full_range: None,
    }),
  )
  assert_true(v3.bit_depth is None)
  // 4：只写 Range 0 和 BitsPerChannel 8——Range 0 = 未指定 → 证实不了范围，整个 color 为 None；位深照读
  let v4 = mkf_video_of(r, 3)
  assert_true(v4.color is None)
  assert_eq(v4.bit_depth, Some(8))
  // 5：BitsPerChannel 0 非法；6：代码超出一字节非法；7：空 Colour；8：Video 里没有 Colour
  assert_true(mkf_video_of(r, 4).color is None)
  assert_true(mkf_video_of(r, 4).bit_depth is None)
  let t_undef = mkv_track_default()
  t_undef.primaries = -2
  t_undef.matrix = -2
  assert_eq(mkv_colour_info(t_undef), None)
  assert_true(mkf_video_of(r, 5).color is None)
  assert_true(mkf_video_of(r, 6).color is None)
  assert_true(mkf_video_of(r, 7).color is None)
  assert_true(mkf_video_of(r, 7).bit_depth is None)
}

///|
test "Colour：子元素顺序变化、认不出的子元素、长度非法的项、元素被截断——只记能核实的" {
  // 顺序反过来写（原色 → 范围 → 位数 → 矩阵 → 传递），中间夹一个未知 ID；位数（55B2）在 Colour 里
  let reordered = mkf_el(
    0x55B0,
    mkf_el(0x55BB, mkf_uint(1L)) +
    mkf_el(0x55B9, mkf_uint(0L)) +
    mkf_el(0x6D7A, b"\x01") +
    mkf_el(0x55B2, mkf_uint(12L)) +
    mkf_el(0x55B1, mkf_uint(5L)) +
    mkf_el(0x55BA, mkf_uint(1L)),
  )
  // 长度非法：矩阵 0 字节（当缺省）、传递 9 字节（放不进 Int64 以外，非法）、原色用 2 字节带前导零写 1
  //（EBML 允许 uint 这样补零，是合法编码）
  let bad_len = mkf_colour(
    matrix=None,
    transfer=None,
    primaries=None,
    range=None,
    bits=None,
    raw=mkf_el(0x55B1, b"") +
      mkf_el(0x55BA, b"\x00\x00\x00\x00\x00\x00\x00\x00\x01") +
      mkf_el(0x55BB, mkf_be(1L, 2)),
  )
  // 截断：Colour 体只给了矩阵和半个传递（传递有头无体）
  let partial_body = mkf_el(0x55B1, mkf_uint(9L)) + b"\x55\xBA\x08"
  let partial = mkf_el(0x55B0, partial_body)
  let (r, _) = mkf_run_bytes(
    mkf_file(
      mkf_tracks(
        mkf_vtrack_colour(1L, reordered) +
        mkf_vtrack_colour(2L, bad_len) +
        mkf_vtrack_colour(3L, partial),
      ),
    ),
  )
  assert_eq(
    mkf_video_of(r, 0).color,
    Some({
      primaries: Some(1),
      transfer: Some(1),
      matrix: Some(5),
      // 范围写的是 0（未指定）→ None
      full_range: None,
    }),
  )
  assert_eq(mkf_video_of(r, 0).bit_depth, Some(12))
  // 矩阵当缺省、9 字节的传递非法留空；带前导零的原色照样读出 1
  assert_eq(
    mkf_video_of(r, 1).color,
    Some({ primaries: Some(1), transfer: None, matrix: None, full_range: None, }),
  )
  // 截断：矩阵读到了，传递没读全就不记（经整条轨解析和直接解析两条路核同一结果）
  assert_eq(
    mkf_video_of(r, 2).color,
    Some({ primaries: None, transfer: None, matrix: Some(9), full_range: None, }),
  )
  assert_eq(
    mkv_colour_info(mkv_parse_colour_direct(partial_body)),
    Some({ primaries: None, transfer: None, matrix: Some(9), full_range: None, }),
  )
}

///|
/// 直接把 Colour 元素体喂给解析器（白盒），返回装好的轨道事实。
fn mkv_parse_colour_direct(colour : Bytes) -> MkvTrack {
  let t = mkv_track_default()
  mkv_parse_colour(colour, 0, colour.length(), t)
  t
}

// ---------- 第三批：Title / Tags / Chapters ----------

///|
fn mkf_has_tag(r : Report, key : String) -> Bool {
  for t in r.tags {
    if t.key == key {
      return true
    }
  }
  false
}

///|
fn mkf_tag_pairs(r : Report) -> Array[(String, String)] {
  let out : Array[(String, String)] = []
  for t in r.tags {
    out.push((t.key, t.value))
  }
  out
}

///|
test "Info Title：第一个非空的成键 Title 排在 tags 第一位；空的不收；控制字符原样保留" {
  let (r, _) = mkf_run_bytes(
    mkf_file(
      mkf_info(
        scale=Some(1000000L),
        duration=Some(1.0),
        extra=mkf_title("夜航 星"),
      ),
    ),
  )
  assert_eq(r.tags.length(), 1)
  assert_eq(r.tags[0].key, "Title")
  assert_eq(r.tags[0].value, "夜航 星")
  // 空的跳过、第二个不收；NUL / 换行 / ESC 原样保留，由输出层转义
  let (r2, _) = mkf_run_bytes(
    mkf_file(
      mkf_info(
        scale=Some(1000000L),
        duration=Some(1.0),
        extra=mkf_el(0x7BA9, b"") +
          mkf_title("a\u{0000}b\n\u{1B}") +
          mkf_title("later"),
      ),
    ),
  )
  assert_eq(r2.tags.length(), 1)
  assert_eq(r2.tags[0].value, "a\u{0000}b\n\u{1B}")
  // Title 声明 10 字节只给了 3 字节（Info 到此为止，子元素不完整）：不收；前面完整的 Title 照收
  let (r3, _) = mkf_run_bytes(
    mkf_ebml("matroska") +
    mkf_segment(
      mkf_el(
        0x1549A966,
        mkf_title("real") + mkf_id(0x7BA9) + mkf_size(10L) + b"abc",
      ),
    ),
  )
  assert_eq(r3.tags.length(), 1)
  assert_eq(r3.tags[0].value, "real")
  // 没有 Title
  let (r4, _) = mkf_run_bytes(
    mkf_file(mkf_info(scale=Some(1000000L), duration=Some(1.0))),
  )
  assert_eq(r4.tags.length(), 0)
}

///|
test "Tags：文件级 SimpleTag 按顺序收，同键多值和重复都留，嵌套用「父/子」，TagBinary / 空名 / 空值 / 无值不收" {
  let simple = mkf_simple_tag("TITLE", string=Some("夜航")) +
    mkf_simple_tag("ARTIST", string=Some("甲")) +
    mkf_simple_tag("ARTIST", string=Some("乙")) +
    mkf_simple_tag("ARTIST", string=Some("甲")) +
    mkf_simple_tag("COMMENT", string=Some("a\u{0001}b\tc")) +
    mkf_simple_tag(
      "RELEASE",
      children=mkf_simple_tag("DATE", string=Some("2026")) +
        mkf_simple_tag("DATE", string=Some("2027")) +
        mkf_simple_tag("SUB", children=mkf_simple_tag("X", string=Some("deep"))),
    ) +
    mkf_simple_tag("COVER", binary=Some(b"\x00\x01")) +
    mkf_simple_tag("BOTH", string=Some("s"), binary=Some(b"\x00")) +
    mkf_simple_tag("EMPTY", string=Some("")) +
    mkf_simple_tag("", string=Some("x"), omit_name=true) +
    mkf_simple_tag("NOVALUE") +
    mkf_simple_tag(
      "DUPNAME",
      string=Some("first"),
      raw=mkf_el(0x4487, mkf_s("second")),
    ) +
    mkf_simple_tag(
      "TARGET_TYPE_IN_TAG",
      string=Some("v"),
      raw=mkf_el(0x63CA, b"album"),
    )
  // 两个 Tags 元素都收；同一 Tags 里还夹了一个针对轨的 Tag（见下个用例），这里先只放文件级
  let file = mkf_file(
    mkf_tags(
      mkf_tag(simple~) +
      mkf_tag(simple=mkf_simple_tag("SECOND_TAGS", string=Some("v"))),
    ) +
    mkf_tracks(mkf_atrack(1L)),
  )
  let (r, _) = mkf_run_bytes(file)
  assert_eq(r.tracks.length(), 1)
  assert_eq(mkf_tag_pairs(r), [
    ("TITLE", "夜航"),
    ("ARTIST", "甲"),
    ("ARTIST", "乙"),
    ("ARTIST", "甲"),
    ("COMMENT", "a\u{0001}b\tc"),
    ("RELEASE/DATE", "2026"),
    ("RELEASE/DATE", "2027"),
    ("RELEASE/SUB/X", "deep"),
    ("DUPNAME", "first"),
    ("TARGET_TYPE_IN_TAG", "v"),
    ("SECOND_TAGS", "v"),
  ])
}

///|
test "Tags 的 Targets：任一 UID 非 0、写了读不出或被截断就不是文件级；全 0 / 空 / 没有 Targets 是文件级" {
  let st = mkf_simple_tag("K", string=Some("v"))
  let cases : Array[(Bytes?, Bool)] = [
    (None, true),
    (Some(mkf_targets()), true),
    (
      Some(
        mkf_targets(
          track_uid=Some(0L),
          edition_uid=Some(0L),
          chapter_uid=Some(0L),
          attachment_uid=Some(0L),
        ),
      ),
      true,
    ),
    (Some(mkf_targets(track_uid=Some(1L))), false),
    (Some(mkf_targets(edition_uid=Some(2L))), false),
    (Some(mkf_targets(chapter_uid=Some(3L))), false),
    (Some(mkf_targets(attachment_uid=Some(4L))), false),
    (Some(mkf_targets(track_uid=Some(1L), chapter_uid=Some(0L))), false),
    (Some(mkf_targets(raw=mkf_el(0x63C5, b""))), false),
    (
      Some(
        mkf_targets(raw=mkf_el(0x63C5, b"\xFF\xFF\xFF\xFF\xFF\xFF\xFF\xFF\xFF")),
      ),
      false,
    ),
    (
      Some(
        mkf_targets(
          raw=mkf_el(0x63C5, b"\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00"),
        ),
      ),
      false,
    ),
    (Some(mkf_targets(raw=mkf_el(0x63CA, b"album"))), true),
    (Some(mkf_targets(raw=mkf_el(0x68CA, mkf_uint(70L)))), true),
  ]
  let mut body = b""
  for i, (targets, _) in cases {
    match targets {
      Some(t) =>
        body = body +
          mkf_tag(
            targets=Some(t),
            simple=mkf_simple_tag("K" + i.to_string(), string=Some("v")),
          )
      None =>
        body = body +
          mkf_tag(simple=mkf_simple_tag("K" + i.to_string(), string=Some("v")))
    }
  }
  ignore(st)
  // 同一个 Tags 里：一个针对轨的 Tag 夹在两个文件级 Tag 之间，只收文件级的
  body = body +
    mkf_tag(
      targets=Some(mkf_targets(track_uid=Some(7L))),
      simple=mkf_simple_tag("TRACK_ONLY", string=Some("t")),
    )
  let (r, _) = mkf_run_bytes(
    mkf_file(mkf_tags(body) + mkf_tracks(mkf_atrack(1L))),
  )
  for i, (_, is_file) in cases {
    assert_eq(mkf_has_tag(r, "K" + i.to_string()), is_file)
  }
  assert_false(mkf_has_tag(r, "TRACK_ONLY"))
}

///|
test "Chapters：多个 Chapters 元素只读第一个有内容的，后面的即使标默认也不读" {
  let (r, _) = mkf_run_bytes(
    mkf_file(
      mkf_chapters(
        mkf_edition(
          mkf_atom(0L, displays=mkf_display("first-chapters-element")),
        ),
      ) +
      mkf_chapters(
        mkf_edition(mkf_atom(9L, displays=mkf_display("second")), default=true),
      ) +
      mkf_tracks(mkf_atrack(1L)),
    ),
  )
  assert_eq(r.chapters.length(), 1)
  assert_eq(r.chapters[0].title, Some("first-chapters-element"))
  assert_eq(r.chapters[0].start.units, 0L)
  assert_eq(r.chapters[0].start.timescale, 1000000000L)
  assert_true(r.chapters[0].end is None)
}

///|
test "Chapters 细则：默认版本、起止、嵌套、标题选择、溢出与截断" {
  let ed_first = mkf_edition(
    mkf_atom(
      0L,
      end_ns=Some(5000000000L),
      displays=mkf_display("first-edition"),
    ),
  )
  let ed_default = mkf_edition(
    mkf_atom(
      0L,
      end_ns=Some(1000000000L),
      displays=mkf_display("一", lang=Some("chi")) +
        mkf_display("One", lang=Some("eng")),
    ) +
    mkf_atom(
      1000000000L,
      displays=mkf_display("") + mkf_display("第二个显示"),
    ) +
    mkf_atom(
      2000000000L,
      end_ns=Some(1999999999L),
      displays=mkf_display("终点早于起点"),
    ) +
    mkf_atom(
      3000000000L,
      displays=mkf_display("父"),
      children=mkf_atom(3100000000L, displays=mkf_display("子")) +
        mkf_atom(3200000000L, displays=mkf_display("孙")),
    ) +
    mkf_atom(0L, omit_start=true, displays=mkf_display("没有起点")) +
    mkf_atom(0L, start_raw=Some(b""), displays=mkf_display("起点空体")) +
    mkf_atom(
      0L,
      start_raw=Some(b"\xFF\xFF\xFF\xFF\xFF\xFF\xFF\xFF\xFF"),
      displays=mkf_display("起点溢出"),
    ) +
    mkf_atom(
      4000000000L,
      end_ns=Some(0x7FFFFFFFFFFFFFFFL),
      displays=mkf_display("终点 Int64 最大"),
    ) +
    mkf_atom(
      5000000000L,
      displays=mkf_display("终点 9 字节溢出"),
      raw=mkf_el(0x92, b"\x00\x00\x00\x00\x00\x00\x00\x00\x00\x01"),
    ),
    default=true,
    ordered=true,
  )
  let (r, _) = mkf_run_bytes(
    mkf_file(mkf_chapters(ed_first + ed_default) + mkf_tracks(mkf_atrack(1L))),
  )
  let ch = r.chapters
  assert_eq(ch.length(), 8)
  // 0：默认版本优先；标题取第一个有非空 ChapString 的显示（不按语言挑）；终点 1 s
  assert_eq(ch[0].title, Some("一"))
  assert_eq(ch[0].start.units, 0L)
  assert_eq(ch[0].start.timescale, 1000000000L)
  assert_eq(ch[0].end.unwrap().units, 1000000000L)
  assert_eq(ch[0].end.unwrap().timescale, 1000000000L)
  // 1：第一个显示空 → 取第二个；没有终点
  assert_eq(ch[1].title, Some("第二个显示"))
  assert_eq(ch[1].start.units, 1000000000L)
  assert_true(ch[1].end is None)
  // 2：终点早于起点 → None
  assert_eq(ch[2].title, Some("终点早于起点"))
  assert_true(ch[2].end is None)
  // 3–5：嵌套深度优先摊平：父、子、孙
  assert_eq(ch[3].title, Some("父"))
  assert_eq(ch[4].title, Some("子"))
  assert_eq(ch[4].start.units, 3100000000L)
  assert_eq(ch[5].title, Some("孙"))
  assert_eq(ch[5].start.units, 3200000000L)
  // 6：终点放得进 Int64 最大值照收；7：终点 9 字节溢出 → None
  assert_eq(ch[6].title, Some("终点 Int64 最大"))
  assert_eq(ch[6].end.unwrap().units, 0x7FFFFFFFFFFFFFFFL)
  assert_eq(ch[7].title, Some("终点 9 字节溢出"))
  assert_true(ch[7].end is None)
}

///|
test "Chapters：起点溢出 / 空体 / 缺失的章不报；终点 9 字节溢出留 None；半截标题不收" {
  let ed = mkf_edition(
    mkf_atom(
      5000000000L,
      displays=mkf_display("终点 9 字节溢出"),
      raw=mkf_el(0x92, b"\x00\x00\x00\x00\x00\x00\x00\x00\x00\x01"),
    ) +
    mkf_atom(0L, omit_start=true, displays=mkf_display("没有起点")) +
    mkf_atom(0L, start_raw=Some(b""), displays=mkf_display("起点空体")) +
    mkf_atom(
      0L,
      start_raw=Some(b"\xFF\xFF\xFF\xFF\xFF\xFF\xFF\xFF\xFF"),
      displays=mkf_display("起点溢出"),
    ) +
    // 标题元素声明 9 字节只给了 3 字节：不收，标题 None
    mkf_atom(
      7000000000L,
      displays=mkf_el(0x80, mkf_id(0x85) + mkf_size(9L) + b"\xE7\xAC\xAC"),
    ),
  )
  let (r, _) = mkf_run_bytes(
    mkf_file(mkf_chapters(ed) + mkf_tracks(mkf_atrack(1L))),
  )
  assert_eq(r.chapters.length(), 2)
  assert_eq(r.chapters[0].title, Some("终点 9 字节溢出"))
  assert_true(r.chapters[0].end is None)
  assert_true(r.chapters[1].title is None)
}

///|
test "上限：标签超过 1024 条只收前 1024 条；SimpleTag 嵌套超过 8 层不再进；章节超过 4096 只收前 4096" {
  let mut many = b""
  for i = 1; i <= mkv_max_tags + 50; i = i + 1 {
    many = many + mkf_simple_tag("K" + i.to_string(), string=Some("v"))
  }
  // 9 层嵌套：第 8 层之后不进
  let mut nested = mkf_simple_tag("L8", string=Some("leaf"))
  for _ in 0..<8 {
    nested = mkf_simple_tag("P", string=Some("p"), children=nested)
  }
  let (r, _) = mkf_run_bytes(
    mkf_file(mkf_tags(mkf_tag(simple=many) + mkf_tag(simple=nested))),
  )
  assert_eq(r.tags.length(), mkv_max_tags.to_int())
  assert_eq(r.tags[0].key, "K1")
  assert_eq(
    r.tags[mkv_max_tags.to_int() - 1].key,
    "K" + mkv_max_tags.to_string(),
  )
  let (r2, _) = mkf_run_bytes(mkf_file(mkf_tags(mkf_tag(simple=nested))))
  // 顶层 P + 7 层 P/… + 第 8 层的 P 键，再往下的 L8 在第 9 层不进
  assert_false(mkf_has_tag(r2, "P/P/P/P/P/P/P/P/L8"))
  assert_eq(r2.tags.length(), 8)
  let mut atoms = b""
  for i = 0; i < mkv_max_chapters + 10; i = i + 1 {
    atoms = atoms + mkf_atom(i.to_int64() * 1000000000L)
  }
  let (r3, _) = mkf_run_bytes(
    mkf_file(mkf_chapters(mkf_edition(atoms)) + mkf_tracks(mkf_atrack(1L))),
  )
  assert_eq(r3.chapters.length(), mkv_max_chapters.to_int())
}

///|
test "av1_1：AV1 配置记录固定头——marker/版本、第 4 字节保留位；位深按规范 color_config（profile 2 high=0 → 8）；单色/子采样/tier-level 合法组合（无序列头时）" {
  // 真文件 av1_8bit / av1_10bit 的记录（mkv6 samples）：81 00 0c 00 / 81 00 4c 00
  assert_eq(avc1_cfg(b"\x81\x00\x0c\x00"), Some((1, 8)))
  assert_eq(avc1_cfg(b"\x81\x00\x4c\x00"), Some((1, 10)))
  // 第 4 字节：delay_present=1 且低 4 位任意 → 合法
  assert_eq(avc1_cfg(b"\x81\x00\x0c\x1f"), Some((1, 8)))
  assert_eq(avc1_cfg(b"\x81\x00\x0c\x10"), Some((1, 8)))
  // 高 3 位保留位非 0 → 整条不采信
  assert_true(avc1_cfg(b"\x81\x00\x0c\x20") is None)
  assert_true(avc1_cfg(b"\x81\x00\x0c\x80") is None)
  assert_true(avc1_cfg(b"\x81\x00\x0c\xe0") is None)
  // delay_present=0 但低 4 位非 0（保留位）→ 整条不采信
  assert_true(avc1_cfg(b"\x81\x00\x0c\x01") is None)
  assert_true(avc1_cfg(b"\x81\x00\x0c\x0f") is None)
  // profile 2（4:2:2，byte1 高 3 位 = 2）：8/10 位子采样固定 (1,0)；high=0 → 8（av1_1 按规范原文 color_config 改正：旧版无原文不采信）；
  // high=1 twelve=0 → 10；high=1 twelve=1 → 12
  assert_eq(avc1_cfg(b"\x81\x40\x08\x00"), Some((2, 8)))
  assert_eq(avc1_cfg(b"\x81\x40\x48\x00"), Some((2, 10)))
  assert_eq(avc1_cfg(b"\x81\x40\x68\x00"), Some((2, 12)))
  // profile 2 8/10 位写 4:2:0 → 不采信；12 位 4:2:0 / 4:4:4 合法（规范 seq_profile 表）；profile 2 单色合法（旧版只许 4:2:2 → 改正）
  assert_true(avc1_cfg(b"\x81\x40\x0c\x00") is None)
  assert_eq(avc1_cfg(b"\x81\x40\x6c\x00"), Some((1, 12)))
  assert_eq(avc1_cfg(b"\x81\x40\x60\x00"), Some((3, 12)))
  assert_eq(avc1_cfg(b"\x81\x40\x1c\x00"), Some((0, 8)))
  // profile 0（真文件字节）：high=0 → 8；high=1 → 10；twelve_bit 只在 profile 2 才读 → profile 0 / 1 带 twelve=1 不采信
  assert_eq(avc1_cfg(b"\x81\x00\x0c\x00"), Some((1, 8)))
  assert_eq(avc1_cfg(b"\x81\x00\x4c\x00"), Some((1, 10)))
  assert_true(avc1_cfg(b"\x81\x00\x6c\x00") is None)
  // profile 1（4:4:4，ss=(0,0)）：high=0 → 8；high=1 → 10；twelve=1 → 不采信；profile 1 单色不采信
  assert_eq(avc1_cfg(b"\x81\x20\x00\x00"), Some((3, 8)))
  assert_eq(avc1_cfg(b"\x81\x20\x40\x00"), Some((3, 10)))
  assert_true(avc1_cfg(b"\x81\x20\x60\x00") is None)
  assert_true(avc1_cfg(b"\x81\x20\x10\x00") is None)
  // 单色必须 ss=(1,1)、采样位置 0（规范：单色 subsampling 置 (1,1)、CSP_UNKNOWN）
  assert_eq(avc1_cfg(b"\x81\x00\x1c\x00"), Some((0, 8)))
  assert_true(avc1_cfg(b"\x81\x00\x14\x00") is None)
  assert_true(avc1_cfg(b"\x81\x00\x1f\x00") is None)
  // tier / level：seq_tier[0] 只在 level>7 时读 → tier=1 且 level<=7 自相矛盾不采信；level 8 tier 1 合法
  assert_true(avc1_cfg(b"\x81\x00\x8c\x00") is None)
  assert_eq(avc1_cfg(b"\x81\x08\x8c\x00"), Some((1, 8)))
  // 保留 profile（≥3）→ 不采信
  assert_true(avc1_cfg(b"\x81\x60\x0c\x00") is None)
  // 截断到 3 字节 → 不采信
  assert_true(avc1_cfg(b"\x81\x00\x0c") is None)
}

///|
/// 只取（色度代码, 位深）的薄包装（av1_1 起解析在 av1.mbt，不再有 mkv_av1_config）。
fn avc1_cfg(cp : Bytes) -> (Int32, Int32)? {
  match av1_parse_config(cp) {
    Some(i) => Some((i.chroma, i.bit_depth))
    None => None
  }
}

///|
/// TrackEntry 级：DefaultDuration 元素（0x23E383）放在 Video 之后；`tail` 直接追加 TrackEntry 体片段。
fn mkf_track_dd(
  n : Int64,
  dd~ : Bytes = b"",
  video~ : Bytes = mkf_video(width=Some(64L), height=Some(64L)),
  tail~ : Bytes = b"",
) -> Bytes {
  mkf_track(
    mkf_el(0xD7, mkf_uint(n)) +
    mkf_el(0x83, mkf_uint(1)) +
    mkf_el(0x86, b"V_MPEG4/ISO/AVC") +
    video +
    dd +
    tail,
  )
}

///|
fn mkf_dd(ns : Int64, width~ : Int32 = 4) -> Bytes {
  mkf_el(0x23E383, mkf_be(ns, width))
}

///|
test "mkv_timing1：DefaultDuration 槽——合法 > 0 记原值；重复相同不动；重复不同 / 0 / 空体 / 9 字节 / 截断 → 槽不采信且后面不补；帧率 = 1e9 / 纳秒 精确约分；TimestampScale 不参与；FlagInterlaced=1 → 不猜；音频轨不用" {
  let (r, _) = mkf_run_bytes(
    mkf_file(
      mkf_info(scale=Some(1000000L), duration=Some(1.0)) +
      mkf_tracks(
        mkf_track_dd(1L, dd=mkf_dd(100000000L)) + // 10/1
        mkf_track_dd(2L, dd=mkf_dd(33366667L)) + // 1000000000/33366667，不是 30000/1001
        mkf_track_dd(3L, dd=mkf_dd(100000000L) + mkf_dd(100000000L)) + // 重复相同
        mkf_track_dd(4L, dd=mkf_dd(100000000L) + mkf_dd(40000000L)) + // 重复冲突
        mkf_track_dd(5L, dd=mkf_dd(0L) + mkf_dd(100000000L)) + // 0 后再写
        mkf_track_dd(6L, dd=b"\x23\xE3\x83\x80") + // 空体
        mkf_track_dd(7L, dd=mkf_dd(1L, width=9)) + // 9 字节放不进 Int64
        mkf_track_dd(
          8L,
          dd=mkf_dd(100000000L),
          video=mkf_video(
            width=Some(64L),
            height=Some(64L),
            interlaced=Some(1L),
          ),
        ) + // 隔行
        mkf_track_dd(
          9L,
          dd=mkf_dd(100000000L),
          video=mkf_video(
            width=Some(64L),
            height=Some(64L),
            interlaced=Some(2L),
          ),
        ) + // 逐行
        mkf_track_dd(10L, dd=mkf_dd(0x7FFFFFFFFFFFFFFFL, width=8)) +
        mkf_track( // 音频轨：DefaultDuration 是包时长
          mkf_el(0xD7, mkf_uint(11L)) +
          mkf_el(0x83, mkf_uint(2)) +
          mkf_el(0x86, b"A_VORBIS") +
          mkf_dd(8640028L, width=3),
        ),
      ),
    ),
  )
  assert_eq(r.tracks.length(), 11)
  fn rate(n : Int32) -> String {
    let v = mkf_video_of(r, n)
    match v.frame_rate {
      None => "null"
      Some(x) => "\{x.num}/\{x.den}"
    }
  }

  assert_eq(rate(0), "10/1")
  assert_eq(rate(1), "1000000000/33366667")
  assert_eq(rate(2), "10/1")
  assert_eq(rate(3), "null")
  assert_eq(rate(4), "null")
  assert_eq(rate(5), "null")
  assert_eq(rate(6), "null")
  assert_eq(rate(7), "null")
  assert_eq(rate(8), "10/1")
  assert_eq(rate(9), "1000000000/9223372036854775807")
  match r.tracks[10] {
    Track::Audio(a) => {
      // 音频轨：DefaultDuration 是包时长，不当视频帧时长；采样率 / 声道没写按规范默认 8000 / 1
      assert_eq(a.sample_rate, Some(8000))
      assert_eq(a.channels, Some(1))
    }
    _ => fail("第 11 条应是音频轨")
  }
  // TimestampScale 不参与：同一轨在 500 000 / 1 000 000 000 刻度下帧率不变
  let (r2, _) = mkf_run_bytes(
    mkf_file(
      mkf_info(scale=Some(500000L), duration=Some(1.0)) +
      mkf_tracks(mkf_track_dd(1L, dd=mkf_dd(100000000L))),
    ),
  )
  assert_eq(
    mkf_video_of(r2, 0).frame_rate.map(fn(x) -> String { "\{x.num}/\{x.den}" }),
    Some("10/1"),
  )
  // 截断：TrackEntry 体末尾的 DefaultDuration 声明 4 字节只给 1 字节 → 元素不完整 → 槽不采信
  let (r3, _) = mkf_run_bytes(
    mkf_file(
      mkf_info(scale=Some(1000000L), duration=Some(1.0)) +
      mkf_tracks(mkf_track_dd(1L, tail=b"\x23\xE3\x84\x05")),
    ),
  )
  assert_true(mkf_video_of(r3, 0).frame_rate is None)
}

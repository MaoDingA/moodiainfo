///|
// MKV 字幕轨（S_TEXT/*）的时长：Cluster > BlockGroup 的末块 BlockDuration + 末块时间戳。
// 夹具为纯内存合成的最小 MKV（EBML 头 + Segment{Info, Tracks, Cluster}），不含任何第三方素材。

///|
/// BlockGroup > Block（轨号单字节 vint 0x80|track、相对时间戳 int16、帧数据）+ BlockDuration（ID 0x9B，单位 TimestampScale）
fn msd_blockgroup(
  track : Int32,
  rel : Int32,
  duration~ : Int64?,
  frame~ : Bytes = b"x",
) -> Bytes {
  let block = mkbt_el(
    b"\xA1",
    Bytes::from_array([
      ((0x80 | track) & 0xFF).to_byte(),
      ((rel >> 8) & 0xFF).to_byte(),
      (rel & 0xFF).to_byte(),
    ]) +
    frame,
  )
  match duration {
    Some(d) => mkbt_el(b"\xA0", block + mkbt_el(b"\x9B", mkbt_uint(d)))
    None => mkbt_el(b"\xA0", block)
  }
}

///|
/// 一个 Cluster：Timestamp = 0 + 若干块
fn msd_cluster(blocks : Bytes) -> Bytes {
  mkbt_el(b"\x1F\x43\xB6\x75", mkbt_el(b"\xE7", mkbt_uint(0L)) + blocks)
}

///|
/// 最小 MKV：TimestampScale 1 ms、Duration 2000 ms、给定轨道与 Cluster 体
fn msd_file(tracks : Bytes, cluster~ : Bytes? = Some(b"")) -> Bytes {
  let info = mkbt_el(
    mkbt_info_id,
    mkbt_el(b"\x2A\xD7\xB1", mkbt_uint(1000000L)) +
    mkbt_el(b"\x44\x89", mkbt_f64(2000.0)),
  )
  let body = mkbt_el(mkbt_tracks_id, tracks) +
    (match cluster {
      None => b""
      Some(b) => if b.length() == 0 { b"" } else { b }
    })
  mkbt_ebml(b"matroska") + mkbt_el(b"\x18\x53\x80\x67", info + body)
}

///|
/// 第 i 条字幕轨（没有 → None）
fn msd_subtitle(
  report : @moodiainfo.Report,
  i : Int32,
) -> @moodiainfo.SubtitleTrack? {
  let mut seen = 0
  for t in report.tracks {
    match t {
      Subtitle(s) => if seen == i { return Some(s) } else { seen += 1 }
      _ => ()
    }
  }
  None
}

///|
/// 第 i 条字幕轨的时长（没有轨 → None）
fn msd_dur(report : @moodiainfo.Report, i : Int32) -> @moodiainfo.Duration? {
  match msd_subtitle(report, i) {
    Some(s) => s.duration
    None => None
  }
}

///|
async test "MKV 字幕轨时长·S_TEXT/UTF8：两 cue（0→1500、1500→2000 ms）各带 BlockDuration → 2.000 s（与对照工具一致）" {
  let tracks = mkbt_track(1L, 17L, b"S_TEXT/UTF8", b"")
  let cluster = msd_cluster(
    msd_blockgroup(
      1,
      0,
      duration=Some(1500L),
      frame=b"1\n00:00:00,000 --> 00:00:01,500\na\n",
    ) +
    msd_blockgroup(
      1,
      1500,
      duration=Some(500L),
      frame=b"2\n00:00:01,500 --> 00:00:02,000\nb\n",
    ),
  )
  let r = @moodiainfo.probe(
    @moodiainfo.memory_reader(msd_file(tracks, cluster=Some(cluster))),
  )
  assert_eq(r.tracks.length(), 1)
  guard msd_subtitle(r, 0) is Some(s) else { fail("应有字幕轨") }
  assert_eq(s.codec, Some("subrip"))
  assert_eq(s.codec_id, Some("S_TEXT/UTF8"))
  assert_eq(s.duration, Some({ units: 2000000000L, timescale: 1000000000L, }))
}

///|
async test "MKV 字幕轨时长·S_TEXT/ASS：首 cue 从 200 ms 起、末 cue 1500→2000 → 轨时长按末块 + BlockDuration 减首块 = 1.800 s" {
  let tracks = mkbt_track(1L, 17L, b"S_TEXT/ASS", b"")
  let cluster = msd_cluster(
    msd_blockgroup(
      1,
      200,
      duration=Some(1300L),
      frame=b"[Events]\nDialogue: 0,0:00:00.20,0:00:01.50,Default,,0,0,0,,a\n",
    ) +
    msd_blockgroup(
      1,
      1500,
      duration=Some(500L),
      frame=b"Dialogue: 0,0:00:01.50,0:00:02.00,Default,,0,0,0,,b\n",
    ),
  )
  let r = @moodiainfo.probe(
    @moodiainfo.memory_reader(msd_file(tracks, cluster=Some(cluster))),
  )
  guard msd_subtitle(r, 0) is Some(s) else { fail("应有字幕轨") }
  assert_eq(s.codec, Some("ass"))
  assert_eq(s.duration, Some({ units: 1800000000L, timescale: 1000000000L, }))
}

///|
async test "MKV 字幕轨时长·反例：没有字幕块 / 块不带 BlockDuration 且间隔不唯一 / BlockDuration 为 0 → 不给时长；截断的 Cluster → 不给" {
  let tracks = mkbt_track(1L, 17L, b"S_TEXT/UTF8", b"")
  // 只有轨头，没有 Cluster
  let r0 = @moodiainfo.probe(@moodiainfo.memory_reader(msd_file(tracks)))
  assert_eq(msd_dur(r0, 0), None)
  // 两个块间隔 300 / 700 ms 不唯一、没有 BlockDuration
  let c1 = msd_cluster(
    msd_blockgroup(1, 0, duration=None) +
    msd_blockgroup(1, 300, duration=None) +
    msd_blockgroup(1, 1000, duration=None),
  )
  let r1 = @moodiainfo.probe(
    @moodiainfo.memory_reader(msd_file(tracks, cluster=Some(c1))),
  )
  assert_eq(msd_dur(r1, 0), None)
  // 末块 BlockDuration 为 0：没有可证的剩余时长，仍按间隔口径（不唯一）→ 不给
  let c2 = msd_cluster(
    msd_blockgroup(1, 0, duration=Some(1500L)) +
    msd_blockgroup(1, 1500, duration=Some(0L)),
  )
  let r2 = @moodiainfo.probe(
    @moodiainfo.memory_reader(msd_file(tracks, cluster=Some(c2))),
  )
  assert_eq(msd_dur(r2, 0), None)
  // 截断：文件比 Cluster 声明短 → 载荷不完整 → 不给
  let full = msd_file(
    tracks,
    cluster=Some(msd_cluster(msd_blockgroup(1, 0, duration=Some(2000L)))),
  )
  let cut = full[0:full.length() - 3].to_owned()
  let r3 = @moodiainfo.probe(@moodiainfo.memory_reader(cut))
  assert_eq(msd_dur(r3, 0), None)
}

///|
async test "MKV 字幕轨时长·放开字幕后视频轨的载荷事实不变：同一 Cluster 里视频 SimpleBlock 恒定 40 ms × 50 → 视频 2.000 s / 字幕 2.000 s" {
  let tracks = mkbt_track(1L, 1L, b"V_MPEG4/ISO/AVC", b"") +
    mkbt_track(2L, 17L, b"S_TEXT/UTF8", b"")
  let mut blocks = b""
  let mut i = 0
  while i < 50 {
    blocks = blocks +
      mkbt_el(
        b"\xA3",
        Bytes::from_array([
          (0x81).to_byte(),
          (((i * 40) >> 8) & 0xFF).to_byte(),
          ((i * 40) & 0xFF).to_byte(),
          (0x80).to_byte(),
        ]) +
        b"\x00\x00\x00\x01\x65",
      )
    i += 1
  }
  let cluster = msd_cluster(
    blocks +
    msd_blockgroup(2, 0, duration=Some(1500L)) +
    msd_blockgroup(2, 1500, duration=Some(500L)),
  )
  let r = @moodiainfo.probe(
    @moodiainfo.memory_reader(msd_file(tracks, cluster=Some(cluster))),
  )
  assert_eq(r.tracks.length(), 2)
  guard r.tracks[0] is Video(v) else { fail("首轨应为视频") }
  assert_eq(v.duration, Some({ units: 2000000000L, timescale: 1000000000L, }))
  assert_true(v.bitrate is Some(_), msg="视频轨应有码率")
  assert_eq(
    msd_dur(r, 0),
    Some({ units: 2000000000L, timescale: 1000000000L, }),
  )
}

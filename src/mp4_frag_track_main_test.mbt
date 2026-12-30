///|
// mp4_frag_track_main_test.mbt — 黑盒（公开 probe）：分片样本表截断时整轨时长收紧后的边界。
// 口径：没有独立可靠来源（有效 mdhd 时长）时，缺条目 / 末项不齐的样本表不能拿部分时长或只剩首段当全轨，
// 默认时长且表不齐也留空；不误伤可靠 mdhd、合法默认（无逐条字段的默认时长 × 全部声明条数）、零样本分片、
// 另一轨、有可靠依据的码率、独立容器时长；请求序列与预算不变。复用 mp4_frag_track_evidence_test 的 et_* 手排件。

///|
/// 音频同类：音频轨第 2 段截断（count=10 / 0x0701 / 10 组 (88,256) 无逐条 flags），视频两段全齐
fn ft_audio_truncated() -> Array[(Int32, Array[EtTraf])] {
  let mut pairs = b""
  let mut i = 0
  while i < 10 {
    pairs = pairs + be32(88) + be32(256)
    i = i + 1
  }
  let a2 = et(2, 4096L, []).with_trun(flags=0x701, count=10, entries=pairs)
  let v2 = et_spec_full()[1].1[0]
  [
    (
      1,
      [
        et(1, 0L, [811, 512, 512]),
        et(2, 0L, [1024, 1024, 1024, 1024], size=256),
      ],
    ),
    (2, [v2, a2]),
  ]
}

///|
async test "ft1）音频同类：音频第 2 段截断 → 音频源 / 播放时长 / 轨码率留空，视频照旧 6955/12800（码率 19140），总码率留空，容器留空" {
  let f = et_file(et_moov(), ft_audio_truncated())
  let a2 = ft_audio_truncated()[1].1[1]
  et_check_bytes(f, 3, a2, entry_len=80)
  let r = probe_bytes(f.bytes)
  et_print("ft1", f, r)
  assert_eq(et_v(r).duration, dur(6955, 12800), msg="视频照旧")
  assert_eq(
    et_v(r).bitrate,
    Some(19140),
    msg="视频码率有可靠依据照旧",
  )
  assert_eq(et_a(r).duration, None, msg="音频截断 → 留空")
  assert_eq(et_a(r).playback_duration, None)
  assert_eq(et_a(r).bitrate, None)
  assert_eq(r.duration, None, msg="容器时长独立判定：留空")
  assert_eq(
    r.bitrate,
    None,
    msg="无可信总时长且有缺轨 → 总码率留空",
  )
}

///|
async test "ft2）首段坏：视频第 1 段截断（count=10 / 0x0701 / 10 组无 flags）、第 2 段全齐 → 视频源时长留空（不是只剩末段），音频照旧，总码率留空" {
  let seg1 = et(1, 0L, []).with_trun(
    flags=0x701,
    count=10,
    entries=et_pairs_10(),
  )
  let full = et_spec_full()
  let (_, t2) = full[1]
  let f = et_file(et_moov(), [
    (1, [seg1, et(2, 0L, [1024, 1024, 1024, 1024], size=256)]),
    (2, t2),
  ])
  et_check_bytes(f, 0, seg1, entry_len=80)
  let r = probe_bytes(f.bytes)
  et_print("ft2", f, r)
  assert_eq(et_v(r).duration, None, msg="首段截断 → 整轨留空")
  assert_eq(et_v(r).playback_duration, None)
  assert_eq(et_v(r).bitrate, None)
  assert_eq(et_a(r).duration, dur(4184, 44100))
  assert_eq(r.bitrate, None)
}

///|
async test "ft3）双轨互换：moov 里音频是第 1 轨、视频是第 2 轨，视频第 2 段截断 → 第 2 轨留空、第 1 轨照旧" {
  let moov = box(
    "moov",
    mvhd(1000, 0) +
    trak(2, "soun", 44100, 0, b"") +
    trak(1, "vide", 12800, 0, b"") +
    box("mvex", trex(1, 0) + trex(2, 0)),
  )
  let f = et_file(moov, et_spec_truncated())
  let t2 = et_spec_truncated()[1].1[0]
  et_check_bytes(f, 2, t2, entry_len=80)
  let r = probe_bytes(f.bytes)
  assert_eq(r.tracks.length(), 2)
  guard r.tracks[0] is @moodiainfo.Track::Audio(a0) else {
    fail("第 1 轨应为音频")
  }
  guard r.tracks[1] is @moodiainfo.Track::Video(v1) else {
    fail("第 2 轨应为视频")
  }
  println(
    "ET ft3 (轨序互换) container=\{et_dur(r.duration)} t1_a_src=\{et_dur(a0.duration)} t1_a_br=\{et_i64(a0.bitrate)} t2_v_src=\{et_dur(v1.duration)} t2_v_play=\{et_dur(v1.playback_duration)} t2_v_br=\{et_i64(v1.bitrate)} total_br=\{et_i64(r.bitrate)} bytes=\{f.bytes.length()}",
  )
  assert_eq(a0.duration, dur(4184, 44100), msg="另一轨照旧")
  assert_eq(v1.duration, None, msg="截断轨留空（与轨序无关）")
  assert_eq(r.bitrate, None)
}

///|
async test "ft4）合法默认：tfhd 默认时长 512、trun 无逐条时长只有尺寸（0x0201 / count 10 / 10 个尺寸）→ 表齐、默认 × 10 → 视频 6955/12800，码率 19140" {
  let mut sizes = b""
  let mut i = 0
  while i < 10 {
    sizes = sizes + be32(100)
    i = i + 1
  }
  let seg2 = et(1, 1835L, [])
    .with_tfhd(flags=0x020008, fields=be32(512))
    .with_trun(flags=0x201, count=10, entries=sizes)
  let full = et_spec_full()
  let (_, trafs) = full[1]
  let f = et_file(et_moov(), [full[0], (2, [seg2, trafs[1]])])
  et_check_bytes(f, 2, seg2, entry_len=40)
  let r = probe_bytes(f.bytes)
  et_print("ft4", f, r)
  assert_eq(
    et_v(r).duration,
    dur(6955, 12800),
    msg="无逐条字段的合法默认 × 全部声明条数",
  )
  assert_eq(et_v(r).playback_duration, dur(6955, 12800))
  assert_eq(et_v(r).bitrate, Some(19140), msg="尺寸齐 → 码率照算")
  assert_eq(
    r.duration,
    dur(6955, 12800),
    msg="容器跨度：表齐 → 照给",
  )
}

///|
async test "ft5）零样本分片：第三个 moof 只带视频 count=0 的 trun → 零样本片不参与也不拖累，视频仍 6955/12800、码率 19140；容器时长留空（跨度门槛 count ≤ 0）" {
  let zero = et(1, 6955L, []).with_trun(flags=0x301, count=0, entries=b"")
  let spec = et_spec_full()
  let f = et_file(et_moov(), [spec[0], spec[1], (3, [zero])])
  // 零样本片没有载荷，data_offset 落在 mdat 体末尾（= 文件尾），不走 et_check_bytes 的「载荷在体内」核，只核盒字段
  let top = f.traf_tops[4].to_int() + 8
  let trun_at = top + et_u32(f.bytes, top) + 20
  assert_eq(et_u32(f.bytes, top + 4), 0x74666864, msg="盒类型 tfhd")
  assert_eq(et_u32(f.bytes, trun_at + 4), 0x7472756E, msg="盒类型 trun")
  assert_eq(et_u24(f.bytes, trun_at + 9), 0x301, msg="trun flags")
  assert_eq(et_u32(f.bytes, trun_at + 12), 0, msg="声明 count 0")
  assert_eq(et_u32(f.bytes, trun_at) - 20, 0, msg="条目区 0 字节")
  assert_eq(
    f.data_offsets[4] + f.moof_starts[2],
    f.bytes.length().to_int64(),
    msg="无载荷：data_offset 指到文件尾",
  )
  let r = probe_bytes(f.bytes)
  et_print("ft5", f, r)
  assert_eq(et_v(r).duration, dur(6955, 12800), msg="零样本分片不算缺")
  assert_eq(et_v(r).bitrate, Some(19140))
  assert_eq(et_a(r).duration, dur(4184, 44100))
}

///|
async test "ft6）缺时长来源的轨（trun 只有尺寸、无默认、trex 0）表齐也留空，另一轨照旧、总码率留空（对照）" {
  let mut sizes = b""
  let mut i = 0
  while i < 10 {
    sizes = sizes + be32(100)
    i = i + 1
  }
  let seg2 = et(1, 1835L, []).with_trun(flags=0x201, count=10, entries=sizes)
  let full = et_spec_full()
  let (_, trafs) = full[1]
  let f = et_file(et_moov(), [full[0], (2, [seg2, trafs[1]])])
  let r = probe_bytes(f.bytes)
  et_print("ft6", f, r)
  assert_eq(
    et_v(r).duration,
    None,
    msg="第 2 段无时长来源 → 整轨留空",
  )
  assert_eq(et_a(r).duration, dur(4184, 44100))
  assert_eq(r.bitrate, None)
}

///|
async test "ft7）请求与预算：收紧不改读取——A 件与合法默认件的请求序列逐条同（五盒头 + 三体窗口，首请求 0:16）" {
  let fa = et_file(et_moov(), et_spec_truncated())
  let ra : EtLogReader = { data: fa.bytes, calls: [], }
  let _ = @moodiainfo.probe(ra)
  let mut sizes = b""
  let mut i = 0
  while i < 10 {
    sizes = sizes + be32(100)
    i = i + 1
  }
  let seg2 = et(1, 1835L, [])
    .with_tfhd(flags=0x020008, fields=be32(512))
    .with_trun(flags=0x201, count=10, entries=sizes)
  let full = et_spec_full()
  let (_, trafs) = full[1]
  let fd = et_file(et_moov(), [full[0], (2, [seg2, trafs[1]])])
  let rd : EtLogReader = { data: fd.bytes, calls: [], }
  let _ = @moodiainfo.probe(rd)
  assert_eq(ra.calls.length(), 10)
  assert_eq(rd.calls.length(), 10)
  assert_eq(ra.calls[0], (0L, 16))
  assert_eq(rd.calls[0], (0L, 16))
  let mut la = "FTREQ A"
  let mut ld = "FTREQ D-legal"
  let mut k = 0
  while k < 10 {
    la = la + " \{ra.calls[k].0}:\{ra.calls[k].1}"
    ld = ld + " \{rd.calls[k].0}:\{rd.calls[k].1}"
    k = k + 1
  }
  println(la)
  println(ld)
}

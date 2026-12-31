///|
// mp4_frag_track_zero_test.mbt — 黑盒（公开 probe）：零样本 trun 与不可表示 / 坏表的口径（frag_track 勘误）。
// 口径：完整合法的零样本 trun（count 0，无条目字节）既不贡献时长、也不需要默认时长、不能清掉前表；不能用最后一张表决定整片去留
// （按整条 traf 的声明总数 > 0 保留）；全段空不补假时长（整条全空的 traf 不算缺、也不贡献）；坏表（截断 / 不可表示 / 缺时长来源）
// 不可伪装成空表——任一位置（首 / 中 / 尾）出现都让整轨的源 / 播放时长、帧率、轨码率、总码率留空，不报剩余表的部分值；
// 原始 sample_count 超出 Int32（0x80000000 / 0xffffffff）= 不可表示；Int32 最大值本身可表示（无逐条字段 + 合法默认 → 默认 × 条数，
// 不循环、不回绕），累计超过 Int32 上限才留空。复用 mp4_frag_track_evidence_test / mp4_frag_track_multi_test 的 zt_* / etm_* 手排件。

///|
/// 视频第 2 段：给定 trun 列表
fn tz_v2(truns : Array[EtTrun]) -> EtTrafM {
  etm(1, 1835L, truns)
}

///|
async test "tz1）两表前后空·[10×512, 0]：零样本 trun 不清前表 → 1835+5120+0 = 6955/12800；音频 4184；多 trun 载荷逐段可证 → 轨码率 1300×8×12800/6955 = 19140、总码率按最长轨" {
  let v2 = tz_v2([etr(0x301, 10, zt_pairs(10, 512, 100)), etr(0x000, 0, b"")])
  let f = etm_file(zt_moov(), [
    (1, [etm_v1(), etm_audio()[0]], b""),
    (2, [v2, etm_audio()[1]], b""),
  ])
  let r = probe_bytes(f.bytes)
  zt_print("tz1", f_bytes(f), r)
  assert_eq(zt_v(r).duration, dur(6955, 12800), msg="[10×512, 0] → 6955")
  assert_eq(zt_v(r).playback_duration, dur(6955, 12800))
  assert_eq(
    zt_v(r).frame_rate,
    Some(@moodiainfo.Rational::make(num=12800, den=512).unwrap()),
    msg="完整 → 帧率按显式众数 512",
  )
  // 轨码率：片 1（etm_v1：3×100 = 300 B）+ 片 2（10×100 + 0 条 = 1000 B）= 1300 B，各 trun 载荷区间都落在 mdat 内且不重叠
  //（第 3 轮 mp4frag1 / mp4frag2 逐 trun 载荷区间证明；旧版单 data_start 证不了多 trun 才留空）；
  // 源时长 6955/12800 s → 手算 1300 × 8 × 12800 / 6955 = 133120000 / 6955 = 19140 bit/s
  assert_eq(zt_v(r).bitrate, Some(19140L))
  assert_eq(zt_a(r).duration, dur(4184, 44100))
  assert_eq(r.bitrate, Some(f.bytes.length().to_int64() * 8L * 12800L / 6955L))
}

///|
async test "tz2）两表前后空·[0, 10×512]：空表在前不清后表 → 6955/12800；不用最后表也不是最后表决定去留" {
  let v2 = tz_v2([etr(0x000, 0, b""), etr(0x301, 10, zt_pairs(10, 512, 100))])
  let f = etm_file(zt_moov(), [
    (1, [etm_v1(), etm_audio()[0]], b""),
    (2, [v2, etm_audio()[1]], b""),
  ])
  let r = probe_bytes(f.bytes)
  zt_print("tz2", f_bytes(f), r)
  assert_eq(zt_v(r).duration, dur(6955, 12800), msg="[0, 10×512] → 6955")
  assert_eq(zt_a(r).duration, dur(4184, 44100))
}

///|
async test "tz3）三表中间空·[10×512, 0, 4×256]：1835+5120+0+1024 = 7979/12800" {
  let v2 = tz_v2([
    etr(0x301, 10, zt_pairs(10, 512, 100)),
    etr(0x000, 0, b""),
    etr(0x301, 4, zt_pairs(4, 256, 100)),
  ])
  let f = etm_file(zt_moov(), [
    (1, [etm_v1(), etm_audio()[0]], b""),
    (2, [v2, etm_audio()[1]], b""),
  ])
  let r = probe_bytes(f.bytes)
  zt_print("tz3", f_bytes(f), r)
  assert_eq(
    zt_v(r).duration,
    dur(7979, 12800),
    msg="插空后加 4×256 → 7979",
  )
  assert_eq(zt_a(r).duration, dur(4184, 44100))
}

///|
async test "tz4）全空·第 2 段 [0, 0]：全段空不补假时长——这段不贡献也不算缺 → 视频只剩第 1 段 1835/12800（完整，不是留空）；音频 4184" {
  let v2 = tz_v2([etr(0x000, 0, b""), etr(0x000, 0, b"")])
  let f = etm_file(zt_moov(), [
    (1, [etm_v1(), etm_audio()[0]], b""),
    (2, [v2, etm_audio()[1]], b""),
  ])
  let r = probe_bytes(f.bytes)
  zt_print("tz4", f_bytes(f), r)
  assert_eq(
    zt_v(r).duration,
    dur(1835, 12800),
    msg="全空段不贡献、不算缺",
  )
  assert_eq(zt_v(r).playback_duration, dur(1835, 12800))
  assert_eq(zt_a(r).duration, dur(4184, 44100))
  assert_eq(
    r.bitrate,
    Some(f.bytes.length().to_int64() * 8L * 12800L / 1835L),
    msg="总码率按最长轨（音频 4184/44100 更短 → 视频 1835）",
  )
}

///|
async test "tz5）空表前后坏·截断：[声明 10 只给 4, 0] 与 [0, 声明 10 只给 4] → 坏表不伪装成空表 → 视频源 / 播放 / 帧率 / 轨码率留空、总码率留空；音频照旧" {
  let v2a = tz_v2([etr(0x301, 10, zt_pairs(4, 512, 100)), etr(0x000, 0, b"")])
  let fa = etm_file(zt_moov(), [
    (1, [etm_v1(), etm_audio()[0]], b""),
    (2, [v2a, etm_audio()[1]], b""),
  ])
  let ra = probe_bytes(fa.bytes)
  zt_print("tz5-bad-then-empty", f_bytes(fa), ra)
  assert_eq(zt_v(ra).duration, None, msg="[坏, 0] → 留空")
  assert_eq(zt_v(ra).frame_rate, None, msg="不报剩余表的帧率")
  assert_eq(zt_v(ra).bitrate, None)
  assert_eq(ra.bitrate, None)
  assert_eq(zt_a(ra).duration, dur(4184, 44100))
  let v2b = tz_v2([etr(0x000, 0, b""), etr(0x301, 10, zt_pairs(4, 512, 100))])
  let fb = etm_file(zt_moov(), [
    (1, [etm_v1(), etm_audio()[0]], b""),
    (2, [v2b, etm_audio()[1]], b""),
  ])
  let rb = probe_bytes(fb.bytes)
  zt_print("tz5-empty-then-bad", f_bytes(fb), rb)
  assert_eq(zt_v(rb).duration, None, msg="[0, 坏] → 留空")
  assert_eq(zt_v(rb).frame_rate, None)
  assert_eq(rb.bitrate, None)
}

///|
async test "tz6）不可表示·首中尾：[0x80000000, 10×512] / [10×512, 0x80000000] / [10×512, 0xffffffff, 4×256] / [0x80000000, 0] → 全部留空（含帧率 / 码率）；不是空表、不能只报 6 条或 10 条的部分值" {
  let cases : Array[Array[EtTrun]] = [
    [
      etr(0x000, -2147483648, b"", size=0),
      etr(0x301, 10, zt_pairs(10, 512, 100)),
    ],
    [
      etr(0x301, 10, zt_pairs(10, 512, 100)),
      etr(0x000, -2147483648, b"", size=0),
    ],
    [
      etr(0x301, 10, zt_pairs(10, 512, 100)),
      etr(0x000, -1, b"", size=0),
      etr(0x301, 4, zt_pairs(4, 256, 100)),
    ],
    [etr(0x000, -2147483648, b"", size=0), etr(0x000, 0, b"")],
  ]
  let names = ["hi-first", "hi-last", "hi-middle", "hi-with-empty"]
  let mut k = 0
  while k < cases.length() {
    let f = etm_file(zt_moov(), [
      (1, [etm_v1(), etm_audio()[0]], b""),
      (2, [tz_v2(cases[k]), etm_audio()[1]], b""),
    ])
    let r = probe_bytes(f.bytes)
    println(
      "ET tz6 \{names[k]} v_src=\{zt_dur(zt_v(r).duration)} v_play=\{zt_dur(zt_v(r).playback_duration)} v_br=\{zt_i64(zt_v(r).bitrate)} a_src=\{zt_dur(zt_a(r).duration)} total_br=\{zt_i64(r.bitrate)}",
    )
    assert_eq(zt_v(r).duration, None, msg=names[k])
    assert_eq(zt_v(r).playback_duration, None, msg=names[k])
    assert_eq(zt_v(r).frame_rate, None, msg=names[k])
    assert_eq(zt_v(r).bitrate, None, msg=names[k])
    assert_eq(r.bitrate, None, msg=names[k])
    assert_eq(zt_a(r).duration, dur(4184, 44100), msg="邻轨照旧")
    k = k + 1
  }
}

///|
async test "tz7）Int32 最大值本身 vs 累计越界：[0x7fffffff 无逐条字段 + tfhd 默认 512] 可表示 → 1835 + 512×2147483647（不循环、不回绕）；[0x7fffffff 无逐条字段 + 6×512 显式] 累计超过 Int32 上限 → 留空；[0x7fffffff 带逐条字段（只给 3 条）] 截断 → 留空" {
  let alone = tz_v2([etr(0x000, 0x7FFFFFFF, b"", size=0)]).with_tfhd(
    flags=0x020008,
    fields=be32(512),
  )
  let f1 = etm_file(zt_moov(), [
    (1, [etm_v1(), etm_audio()[0]], b""),
    (2, [alone, etm_audio()[1]], b""),
  ])
  let r1 = probe_bytes(f1.bytes)
  println(
    "ET tz7-max-alone v_src=\{et1_units(zt_v(r1).duration)} v_br=\{zt_i64(zt_v(r1).bitrate)} total_br=\{zt_i64(r1.bitrate)}",
  )
  let want = 1835L + 512L * 2147483647L
  assert_eq(
    zt_v(r1).duration,
    Some(@moodiainfo.Duration::{ units: want, timescale: 12800L, }),
    msg="Int32 最大值本身：默认 × 条数，Int64 不回绕",
  )
  assert_eq(zt_v(r1).bitrate, None, msg="无尺寸来源")
  assert_eq(zt_a(r1).duration, dur(4184, 44100))
  let over = tz_v2([
    etr(0x000, 0x7FFFFFFF, b"", size=0),
    etr(0x301, 6, zt_pairs(6, 512, 100)),
  ]).with_tfhd(flags=0x020008, fields=be32(512))
  let f2 = etm_file(zt_moov(), [
    (1, [etm_v1(), etm_audio()[0]], b""),
    (2, [over, etm_audio()[1]], b""),
  ])
  let r2 = probe_bytes(f2.bytes)
  println(
    "ET tz7-max-plus-6 v_src=\{zt_dur(zt_v(r2).duration)} total_br=\{zt_i64(r2.bitrate)}",
  )
  assert_eq(zt_v(r2).duration, None, msg="累计超过 Int32 上限 → 留空")
  assert_eq(zt_v(r2).frame_rate, None)
  assert_eq(r2.bitrate, None)
  let trunc = tz_v2([etr(0x301, 0x7FFFFFFF, zt_pairs(3, 512, 100), size=0)])
  let f3 = etm_file(zt_moov(), [
    (1, [etm_v1(), etm_audio()[0]], b""),
    (2, [trunc, etm_audio()[1]], b""),
  ])
  let r3 = probe_bytes(f3.bytes)
  println(
    "ET tz7-max-entries v_src=\{zt_dur(zt_v(r3).duration)} total_br=\{zt_i64(r3.bitrate)}",
  )
  assert_eq(
    zt_v(r3).duration,
    None,
    msg="带逐条字段但只给 3 条 → 截断 → 留空",
  )
  assert_eq(zt_v(r3).frame_rate, None)
}

///|
fn et1_units(d : @moodiainfo.Duration?) -> String {
  match d {
    Some(x) => x.units.to_string() + "/" + x.timescale.to_string()
    None => "null"
  }
}

///|
async test "tz8）多段双轨：视频两段 [3 条] + [10×512, 0] = 6955；音频第 2 段 [0, 声明 4 只给 2] → 音频留空、视频照旧 6955 / 帧率 12800/512、总码率留空；双轨互换同形" {
  let a2 = etm(2, 4096L, [
    etr(0x000, 0, b""),
    etr(0x301, 4, zt_pairs(2, 88, 256), size=256),
  ])
  let f = etm_file(zt_moov(), [
    (1, [etm_v1(), etm_audio()[0]], b""),
    (
      2,
      [tz_v2([etr(0x301, 10, zt_pairs(10, 512, 100)), etr(0x000, 0, b"")]), a2],
      b"",
    ),
  ])
  let r = probe_bytes(f.bytes)
  zt_print("tz8", f_bytes(f), r)
  assert_eq(zt_v(r).duration, dur(6955, 12800))
  assert_eq(
    zt_v(r).frame_rate,
    Some(@moodiainfo.Rational::make(num=12800, den=512).unwrap()),
  )
  assert_eq(zt_a(r).duration, None, msg="音频 [0, 坏] → 留空")
  assert_eq(zt_a(r).bitrate, None)
  assert_eq(r.bitrate, None)
  let moov = box(
    "moov",
    mvhd(1000, 0) +
    trak(2, "soun", 44100, 0, b"") +
    trak(1, "vide", 12800, 0, b"") +
    box("mvex", trex(1, 0) + trex(2, 0)),
  )
  let f2 = etm_file(moov, [
    (1, [etm_audio()[0], etm_v1()], b""),
    (
      2,
      [a2, tz_v2([etr(0x301, 10, zt_pairs(10, 512, 100)), etr(0x000, 0, b"")])],
      b"",
    ),
  ])
  let r2 = probe_bytes(f2.bytes)
  guard r2.tracks[0] is @moodiainfo.Track::Audio(a0) else {
    fail("第 1 轨应为音频")
  }
  guard r2.tracks[1] is @moodiainfo.Track::Video(v1) else {
    fail("第 2 轨应为视频")
  }
  println(
    "ET tz8-swap container=\{zt_dur(r2.duration)} t1_a_src=\{zt_dur(a0.duration)} t2_v_src=\{zt_dur(v1.duration)} t2_v_br=\{zt_i64(v1.bitrate)} total_br=\{zt_i64(r2.bitrate)}",
  )
  assert_eq(v1.duration, dur(6955, 12800), msg="与轨序无关")
  assert_eq(a0.duration, None)
  assert_eq(r2.bitrate, None)
}

///|
async test "tz9）零样本 trun 不需要默认时长：[10×512 显式, 0（flags 0，无 tfhd 默认、trex 0）] → 6955；对照 [0 单独一表] 全空 → 1835" {
  let v2 = tz_v2([etr(0x301, 10, zt_pairs(10, 512, 100)), etr(0x000, 0, b"")])
  let f = etm_file(zt_moov(), [
    (1, [etm_v1(), etm_audio()[0]], b""),
    (2, [v2, etm_audio()[1]], b""),
  ])
  let r = probe_bytes(f.bytes)
  zt_print("tz9", f_bytes(f), r)
  assert_eq(
    zt_v(r).duration,
    dur(6955, 12800),
    msg="零样本表不需要默认时长",
  )
  let only = etm_file(zt_moov(), [
    (1, [etm_v1(), etm_audio()[0]], b""),
    (2, [tz_v2([etr(0x000, 0, b"")]), etm_audio()[1]], b""),
  ])
  let r2 = probe_bytes(only.bytes)
  zt_print("tz9-only-empty", f_bytes(only), r2)
  assert_eq(
    zt_v(r2).duration,
    dur(1835, 12800),
    msg="单独一张空表 = 全空段，不贡献",
  )
  assert_eq(
    zt_v(r2).frame_rate,
    Some(@moodiainfo.Rational::make(num=12800, den=512).unwrap()),
    msg="完整轨的帧率照给",
  )
}

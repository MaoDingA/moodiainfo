///|
// mp4_frag_track_overflow_test.mbt — 黑盒（公开 probe + JSON）：MP4 两处整型溢出（分片时长累加、总码率交叉乘）。
// ① 分片时长累加溢出：同轨每片单独可表示（tfhd 默认 2147483647 × 声明条数 2147483647，无逐条字段），多片相加超过 Int64 回绕
//    （回绕后可成正数）——现误报 4611685996952553264/12800；修后无独立依据时源 / 播放时长与依赖它的码率留空，不饱和、不报部分；
//    可表示的（2 片 = 9223372028274843053 恰在上限内）照报；保留可靠 mdhd / elst、独立显式帧率（stbl 公共间隔）、单片已解析小计、邻轨。
// ② 总码率交叉乘溢出：无容器时长时按最长轨取，视频 4294969129/12800（1835 + 2×2147483647）比音频 4184/2147483647 长，交叉乘溢出误选音频；
//    修后比较精确不溢出（整商 + 余数互换倒数的欧几里得式比较，不用浮点、不裸乘），按最长视频整除 → Some(0)，不强改 None。
// 复用 mp4_frag_track_multi_test（etm / etr / et_pairs / etm_file / f_bytes）、mp4_frag_track_evidence_test（et_* / et_print / et_v / et_a）、
// trex_bitrate_test（trak / mvhd / trex / box / dur）。

///|
/// ① 的视频大片：一条 trun（flags 0x001、无逐条字段、声明条数 2147483647），tfhd 默认时长 2147483647 → 单片 4611686014132420609 tick（可表示）
fn of_big_seg(tfdt : Int64) -> EtTrafM {
  etm(1, tfdt, [etr(0x001, 2147483647, b"", size=0)]).with_tfhd(
    flags=0x020008,
    fields=be32(2147483647),
  )
}

///|
/// ① 的文件：第 1 段显式 1835 + n 段大片；音频两段照旧（4184/44100），后续段各带一条零样本音频表（不清前表）
fn of_file(n_big : Int32, mdhd_dur~ : Int32 = 0) -> EtFileM {
  let moov = box(
    "moov",
    mvhd(1000, 0) +
    trak(1, "vide", 12800, mdhd_dur, b"") +
    trak(2, "soun", 44100, 0, b"") +
    box("mvex", trex(1, 0) + trex(2, 0)),
  )
  let a = etm_audio()
  let moofs : Array[(Int32, Array[EtTrafM], Bytes)] = [
    (1, [etm_v1(), a[0]], b""),
  ]
  let mut k = 0
  while k < n_big {
    let a_seg = if k == 0 { a[1] } else { etm(2, 4096L, [etr(0x000, 0, b"")]) }
    moofs.push((2 + k, [of_big_seg(1835L + 4096L * k.to_int64()), a_seg], b""))
    k = k + 1
  }
  etm_file(moov, moofs)
}

///|
fn of_units(d : @moodiainfo.Duration?) -> String {
  match d {
    Some(x) => x.units.to_string() + "/" + x.timescale.to_string()
    None => "null"
  }
}

///|
async test "of1）累加溢出留空：1 片显式 1835 + 5 片各 tfhd 默认 2147483647 × 条数 2147483647（每片可表示、总和回绕成正数）→ 视频源 / 播放时长 None、轨码率 None、总码率 None；音频照旧 4184/44100（107931）" {
  let fm = of_file(5)
  let r = probe_bytes(fm.bytes)
  et_print("of1", f_bytes(fm), r)
  assert_eq(
    et_v(r).duration,
    None,
    msg="回绕后不得报 4611685996952553264",
  )
  assert_eq(et_v(r).playback_duration, None)
  assert_eq(et_v(r).bitrate, None)
  assert_eq(r.bitrate, None)
  assert_eq(et_a(r).duration, dur(4184, 44100))
  assert_eq(et_a(r).bitrate, Some(107931))
  // 求和越界不是帧率无证据：第 1 段逐条显式间隔的众数 512 仍给出 25/1（表齐全，门槛不动）
  guard et_v(r).frame_rate is Some(fr) else { fail("帧率应保留") }
  assert_eq((fr.num, fr.den), (25L, 1L), msg="显式间隔众数 512 → 25/1")
}

///|
async test "of2）2 / 3 / 4 片与边界：2 片总和 1835 + 2×4611686014132420609 = 9223372028264843053 < Int64 上限 → 照报；3 / 4 片超上限 → 留空（不饱和、不报部分）" {
  let f2 = of_file(2)
  let r2 = probe_bytes(f2.bytes)
  println(
    "ET of2 n=2 v_src=\{of_units(et_v(r2).duration)} total_br=\{et_i64(r2.bitrate)}",
  )
  assert_eq(
    et_v(r2).duration,
    Some(@moodiainfo.Duration::{
      units: 9223372028264843053L,
      timescale: 12800L,
    }),
    msg="恰在上限内：照报",
  )
  assert_eq(r2.bitrate, Some(0L), msg="按它整除得 0")
  let f3 = of_file(3)
  let r3 = probe_bytes(f3.bytes)
  println(
    "ET of2 n=3 v_src=\{of_units(et_v(r3).duration)} total_br=\{et_i64(r3.bitrate)}",
  )
  assert_eq(et_v(r3).duration, None, msg="3 片超上限 → 留空")
  assert_eq(r3.bitrate, None)
  let f4 = of_file(4)
  let r4 = probe_bytes(f4.bytes)
  println(
    "ET of2 n=4 v_src=\{of_units(et_v(r4).duration)} total_br=\{et_i64(r4.bitrate)}",
  )
  assert_eq(et_v(r4).duration, None)
  assert_eq(r4.bitrate, None)
}

///|
async test "of3）保留可靠依据：① 的 5 片文件视频带 mdhd 2000 → 时长仍 2000/12800、总码率按它算；正常对照 1835 + 10×512 → 6955 不受影响" {
  let fm = of_file(5, mdhd_dur=2000)
  let r = probe_bytes(fm.bytes)
  et_print("of3-mdhd", f_bytes(fm), r)
  assert_eq(
    et_v(r).duration,
    dur(2000, 12800),
    msg="mdhd 优先（独立依据）",
  )
  assert_eq(r.bitrate, Some(fm.bytes.length().to_int64() * 8L * 12800L / 2000L))
  let g = etm_file(et_moov(), [
    (1, [etm_v1(), etm_audio()[0]], b""),
    (
      2,
      [etm(1, 1835L, [etr(0x301, 10, et_pairs(10, 512, 100))]), etm_audio()[1]],
      b"",
    ),
  ])
  let rg = probe_bytes(g.bytes)
  et_print("of3-normal", f_bytes(g), rg)
  assert_eq(et_v(rg).duration, dur(6955, 12800), msg="正常对照不受影响")
  assert_eq(rg.bitrate, Some(g.bytes.length().to_int64() * 8L * 12800L / 6955L))
}

///|
async test "of4）同一 traf 多 trun 的累加同一口径：第 2 段一个 traf 里 5 条 trun 各默认 2147483647 × 条数 2147483647 → 留空（解析侧累加溢出按回绕检测，不只看符号）" {
  let truns : Array[EtTrun] = []
  let mut k = 0
  while k < 5 {
    truns.push(etr(0x001, 2147483647, b"", size=0))
    k = k + 1
  }
  let v2 = etm(1, 1835L, truns).with_tfhd(
    flags=0x020008,
    fields=be32(2147483647),
  )
  let a = etm_audio()
  let f = etm_file(et_moov(), [(1, [etm_v1(), a[0]], b""), (2, [v2, a[1]], b"")])
  let r = probe_bytes(f.bytes)
  println(
    "ET of4 v_src=\{of_units(et_v(r).duration)} v_play=\{of_units(et_v(r).playback_duration)} v_br=\{et_i64(et_v(r).bitrate)} total_br=\{et_i64(r.bitrate)} a_src=\{of_units(et_a(r).duration)}",
  )
  assert_eq(
    et_v(r).duration,
    None,
    msg="同 traf 多 trun 累加溢出 → 留空",
  )
  assert_eq(r.bitrate, None)
  assert_eq(et_a(r).duration, dur(4184, 44100))
}

///|
/// ② 的文件：无容器时长；视频 = 第 1 段 1835 + 第 2 段 tfhd 默认 2147483647 × 条数 2 = 4294969129/12800（原令按第二段 512×8388608 = 4294967296 算得 4294969131，差 2 来自第二段）；
/// 音频 4184 / `a_timescale`（默认 Int32 最大值）。swap：音频轨在前
fn of2_file(swap~ : Bool, a_timescale~ : Int32 = 2147483647) -> EtFileM {
  let v2 = etm(1, 1835L, [etr(0x001, 2, b"", size=0)]).with_tfhd(
    flags=0x020008,
    fields=be32(2147483647),
  )
  let a = etm_audio()
  let moov = if swap {
    box(
      "moov",
      mvhd(1000, 0) +
      trak(2, "soun", a_timescale, 0, b"") +
      trak(1, "vide", 12800, 0, b"") +
      box("mvex", trex(1, 0) + trex(2, 0)),
    )
  } else {
    box(
      "moov",
      mvhd(1000, 0) +
      trak(1, "vide", 12800, 0, b"") +
      trak(2, "soun", a_timescale, 0, b"") +
      box("mvex", trex(1, 0) + trex(2, 0)),
    )
  }
  etm_file(moov, [(1, [etm_v1(), a[0]], b""), (2, [v2, a[1]], b"")])
}

///|
async test "of5）总码率交叉乘溢出：视频 4294969129/12800（1835 + 2×2147483647）比音频 4184/2147483647 长 → 按最长视频整除 Some(0)（不是误选音频的大数、也不是 None）；换轨序同" {
  let f = of2_file(swap=false)
  let r = probe_bytes(f.bytes)
  et_print("of5", f_bytes(f), r)
  let want = f.bytes.length().to_int64() * 8L * 12800L / 4294969129L
  println(
    "ET of5 bytes=\{f.bytes.length()} v_src=\{of_units(et_v(r).duration)} a_src=\{of_units(et_a(r).duration)} total_br=\{et_i64(r.bitrate)} want=\{want}",
  )
  assert_eq(
    et_v(r).duration,
    Some(@moodiainfo.Duration::{ units: 4294969129L, timescale: 12800L, }),
    msg="1835 + 2×2147483647 = 4294969129（原令按第二段 512×8388608 算得 4294969131，差 2 来自第二段）",
  )
  assert_eq(
    et_a(r).duration,
    Some(@moodiainfo.Duration::{ units: 4184L, timescale: 2147483647L, }),
  )
  assert_eq(want, 0L, msg="按最长视频整除为 0")
  assert_eq(r.bitrate, Some(0L), msg="整数截断得 0，别强改 None")
  let g = of2_file(swap=true)
  let rg = probe_bytes(g.bytes)
  guard rg.tracks[0] is @moodiainfo.Track::Audio(a0) else {
    fail("第 1 轨应为音频")
  }
  guard rg.tracks[1] is @moodiainfo.Track::Video(v1) else {
    fail("第 2 轨应为视频")
  }
  println(
    "ET of5-swap t1_a_src=\{of_units(a0.duration)} t2_v_src=\{of_units(v1.duration)} total_br=\{et_i64(rg.bitrate)}",
  )
  assert_eq(rg.bitrate, Some(0L), msg="换轨序同")
}

///|
async test "of6）相近 / 相等不同时基（mdhd 独立依据）、缺时长、正常正码率：视频 12801/12800 比音频 1/1 长一根头发 → 按视频；相等（9000/9000 vs 1/1）→ 1 秒；视频缺时长 → 总码率 None" {
  let moov = box(
    "moov",
    mvhd(1000, 0) +
    trak(1, "vide", 12800, 12801, b"") +
    trak(2, "soun", 1, 1, b"") +
    box("mvex", trex(1, 0) + trex(2, 0)),
  )
  let none : Array[(Int32, Array[EtTrafM], Bytes)] = []
  let f = etm_file(moov, none)
  let r = probe_bytes(f.bytes)
  et_print("of6-close", f_bytes(f), r)
  assert_eq(et_v(r).duration, dur(12801, 12800))
  assert_eq(et_a(r).duration, dur(1, 1))
  assert_eq(
    r.bitrate,
    Some(f.bytes.length().to_int64() * 8L * 12800L / 12801L),
    msg="视频略长 → 按视频",
  )
  let moov_eq = box(
    "moov",
    mvhd(1000, 0) +
    trak(1, "vide", 9000, 9000, b"") +
    trak(2, "soun", 1, 1, b"") +
    box("mvex", trex(1, 0) + trex(2, 0)),
  )
  let fe = etm_file(moov_eq, none)
  let re = probe_bytes(fe.bytes)
  et_print("of6-equal", f_bytes(fe), re)
  assert_eq(
    re.bitrate,
    Some(fe.bytes.length().to_int64() * 8L),
    msg="相等 → 1 秒",
  )
  let moov_miss = box(
    "moov",
    mvhd(1000, 0) +
    trak(1, "vide", 12800, 0, b"") +
    trak(2, "soun", 1, 1, b"") +
    box("mvex", trex(1, 0) + trex(2, 0)),
  )
  let fm = etm_file(moov_miss, none)
  let rm = probe_bytes(fm.bytes)
  et_print("of6-missing", f_bytes(fm), rm)
  assert_eq(et_v(rm).duration, None)
  assert_eq(rm.bitrate, None)
}

///|
async test "of7）tz7 的 1099511629099/12800（约 2.72 年）：Int32 最大值 × 默认 512 单片可表示 → 时长照报；总码率按它整除得 Some(0)，不改 None" {
  let alone = etm(1, 1835L, [etr(0x000, 0x7FFFFFFF, b"", size=0)]).with_tfhd(
    flags=0x020008,
    fields=be32(512),
  )
  let a = etm_audio()
  let f = etm_file(et_moov(), [
    (1, [etm_v1(), a[0]], b""),
    (2, [alone, a[1]], b""),
  ])
  let r = probe_bytes(f.bytes)
  println(
    "ET of7 v_src=\{of_units(et_v(r).duration)} a_src=\{of_units(et_a(r).duration)} total_br=\{et_i64(r.bitrate)} bytes=\{f.bytes.length()}",
  )
  assert_eq(
    et_v(r).duration,
    Some(@moodiainfo.Duration::{ units: 1099511629099L, timescale: 12800L, }),
  )
  assert_eq(r.bitrate, Some(0L), msg="整数截断 0，不是 None")
}

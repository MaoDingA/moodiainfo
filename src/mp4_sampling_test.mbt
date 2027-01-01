///|
// MP4/MOV 视频采样计时事实（只测试与证据）：
// 黑盒经公开 probe 到 VideoTrack.sampling（嵌套可选对象：samples 解码样本数 / constant_interval 解码间隔是否固定 /
// last_interval 最后一个解码采样在表里的间隔——不是最后显示帧）。夹具复用 mp4_stts_test.mbt / mp4_frag_test.mbt 的手排字节。
// 口径：初段（stbl 的 stts）与分片（moof/trun）分开证再合：stts 整表可信且与每张合法 stsz 核得上才用；分片只在轨号唯一、
// 顶层遍历走完、每条 trun 条目解析齐了才用；间隔来源 trun 显式 > tfhd 默认 > trex；任一处未知就留空，不拿前缀当全片。

///|
fn smp_of(
  report : @moodiainfo.Report,
  idx : Int32,
) -> @moodiainfo.VideoSampling? raise {
  match report.tracks[idx.to_int()] {
    Video(v) => v.sampling
    _ => fail("应视频轨")
  }
}

///|
/// 自建分片文件（时间基 1000、mdhd 时长 0）：每条轨同一份 stbl（stts + stsz count）+ trex（trex_dur）+ moofs + mdat(2000)
fn smp_file(
  ids : Array[Int32],
  stts : Bytes,
  count : Int32,
  moofs : Bytes,
  trex_dur~ : Int32 = 100,
) -> Bytes {
  let sd = vc2_sd(vc2_avcc_box() + c1_nclc(1, 1, 1))
  let stbl = box(
    "stbl",
    sd + box("stsc", zeros(8)) + stts + stsz_box(count) + box("stco", zeros(8)),
  )
  let mut traks = b""
  let mut trexs = b""
  for id in ids {
    traks = traks +
      box(
        "trak",
        tkhd(id) + box("mdia", mdhd(1000, 0) + hdlr("vide") + box("minf", stbl)),
      )
    trexs = trexs + vc2_trex(id, 1, trex_dur)
  }
  let moov = box("moov", mvhd(1000, 0) + traks + box("mvex", trexs))
  ftyp() + moov + moofs + box("mdat", zeros(2000))
}

///|
async test "采样计时·固定间隔：stts [(24, 1001)]、stsz 24、时间基 30000 → samples 24、constant true、last 1001/30000；常见帧率不变" {
  let file = stts_file(
    stts_trak(1, 30000, stts_box(0, 0, [(24, 1001)]), 24, true),
  )
  let report = probe_bytes(file)
  let s = smp_of(report, 0).unwrap()
  assert_eq(s.samples, Some(24L))
  assert_eq(s.constant_interval, Some(true))
  assert_eq(s.last_interval, dur(1001, 30000))
  assert_eq(stts_vrate(report, 0), Some({ num: 30000, den: 1001, }))
}

///|
async test "采样计时·变化：[(1, 3000), (240, 1001)] → samples 241、constant false、last = 末条目 1001（解码顺序的末采样间隔）" {
  let file = stts_file(
    stts_trak(1, 30000, stts_box(0, 0, [(1, 3000), (240, 1001)]), 241, true),
  )
  let s = smp_of(probe_bytes(file), 0).unwrap()
  assert_eq(s.samples, Some(241L))
  assert_eq(s.constant_interval, Some(false))
  assert_eq(s.last_interval, dur(1001, 30000))
}

///|
async test "采样计时·只有末项不同：[(10, 1000), (1, 2000)] → constant false、last 2000（不是常见值 1000）" {
  let file = stts_file(
    stts_trak(1, 1000, stts_box(0, 0, [(10, 1000), (1, 2000)]), 11, false),
  )
  let s = smp_of(probe_bytes(file), 0).unwrap()
  assert_eq(
    (s.samples, s.constant_interval, s.last_interval),
    (Some(11L), Some(false), dur(2000, 1000)),
  )
}

///|
async test "采样计时·单样本：[(1, 1000)] → samples 1、constant true（只有一个不同的 delta）、last 1000" {
  let file = stts_file(stts_trak(1, 1000, stts_box(0, 0, [(1, 1000)]), 1, true))
  let s = smp_of(probe_bytes(file), 0).unwrap()
  assert_eq(
    (s.samples, s.constant_interval, s.last_interval),
    (Some(1L), Some(true), dur(1000, 1000)),
  )
}

///|
async test "采样计时·count 0 的条目不算不同的 delta、不当末项：[(0, 7), (5, 1000), (0, 9)] → samples 5、constant true、last 1000" {
  let file = stts_file(
    stts_trak(1, 1000, stts_box(0, 0, [(0, 7), (5, 1000), (0, 9)]), 5, true),
  )
  let s = smp_of(probe_bytes(file), 0).unwrap()
  assert_eq(
    (s.samples, s.constant_interval, s.last_interval),
    (Some(5L), Some(true), dur(1000, 1000)),
  )
}

///|
async test "采样计时·缺证不宣称：stts 与 stsz 不符 / 坏表（版本 1）/ 时间基 0 → 该空的空；空表 + stsz 0 → 零是事实：samples 0、其余 None" {
  // 空 stts（count 0）+ stsz 0 → 零个解码样本是能证的（与「缺失」区分），间隔 / 末项没有 → None
  let empty = smp_of(
    probe_bytes(stts_file(stts_trak(1, 1000, stts_box(0, 0, []), 0, true))),
    0,
  ).unwrap()
  assert_eq(
    (empty.samples, empty.constant_interval, empty.last_interval),
    (Some(0L), None, None),
  )
  // stts 说 10 个、stsz 说 11 个 → 矛盾
  let conflict = stts_file(
    stts_trak(1, 1000, stts_box(0, 0, [(10, 1000)]), 11, true),
  )
  assert_eq(smp_of(probe_bytes(conflict), 0), None)
  // 坏表：版本 1
  let bad = stts_file(
    stts_trak(1, 1000, stts_box(1, 0, [(10, 1000)]), 10, true),
  )
  assert_eq(smp_of(probe_bytes(bad), 0), None)
  // 时间基 0：样本数与「间隔是否固定」只看表、仍能证；末间隔换不成时长 → None
  let ts0 = stts_file(stts_trak(1, 0, stts_box(0, 0, [(10, 1000)]), 10, true))
  let s0 = smp_of(probe_bytes(ts0), 0).unwrap()
  assert_eq(
    (s0.samples, s0.constant_interval, s0.last_interval),
    (Some(10L), Some(true), None),
  )
}

///|
async test "采样计时·UInt32 高位条目数（0x80000000）与 count 高位 → 坏表 → None（既有规则不放宽）" {
  let hi = stts_raw(
    b"\x00\x00\x00\x00" + b"\x80\x00\x00\x00",
    b"\x00\x00\x00\x01" + b"\x00\x00\x03\xE8",
  )
  assert_eq(
    smp_of(probe_bytes(stts_file(stts_trak(1, 1000, hi, 1, true))), 0),
    None,
  )
  let hc = stts_raw(
    b"\x00\x00\x00\x00" + b"\x00\x00\x00\x01",
    b"\x80\x00\x00\x00" + b"\x00\x00\x03\xE8",
  )
  assert_eq(
    smp_of(probe_bytes(stts_file(stts_trak(1, 1000, hc, 1, true))), 0),
    None,
  )
}

///|
async test "采样计时·多轨各自算：轨 1 固定 24 个 1001、轨 2 变化 3 个（1000/2000）→ 两条轨的 sampling 互不串" {
  let t1 = stts_trak(1, 30000, stts_box(0, 0, [(24, 1001)]), 24, true)
  let t2 = stts_trak(2, 1000, stts_box(0, 0, [(2, 1000), (1, 2000)]), 3, true)
  let report = probe_bytes(stts_file(t1 + t2))
  assert_eq(report.tracks.length(), 2)
  let a = smp_of(report, 0).unwrap()
  let b = smp_of(report, 1).unwrap()
  assert_eq(
    (a.samples, a.constant_interval, a.last_interval),
    (Some(24L), Some(true), dur(1001, 30000)),
  )
  assert_eq(
    (b.samples, b.constant_interval, b.last_interval),
    (Some(3L), Some(false), dur(2000, 1000)),
  )
}

///|
async test "采样计时·纯分片（显式逐样本时长齐全）：fg_first_no_offset 两条 trun 5 条 [10,20,30,40,50] → samples 5、constant false、last 50/1000" {
  let v = fg_track(probe_bytes(fg_first_no_offset(with_base=true)), 0)
  let s = v.sampling.unwrap()
  assert_eq(
    (s.samples, s.constant_interval, s.last_interval),
    (Some(5L), Some(false), dur(50, 1000)),
  )
}

///|
async test "采样计时·tfhd/trex 优先级与缺默认值：tfhd 200 压过 trex 100 → 固定 200；tfhd 未置 → trex 100；都没有 → 只给 samples" {
  // fg_default_dur_file：tfhd bit3 显式 dur，trun 声明 2 条无显式时长
  let a = fg_track(probe_bytes(fg_default_dur_file(200)), 0).sampling.unwrap()
  assert_eq(
    (a.samples, a.constant_interval, a.last_interval),
    (Some(2L), Some(true), dur(200, 1000)),
  )
  // tfhd 不带默认时长（bit3 未置）→ 回退 trex（fg_one_track_file 的 trex_dur=100）
  let two = fg_trun(0x0, 0, [], [], count=2)
  let fb = smp_file(
    [1],
    stts_box(0, 0, []),
    0,
    moof(1, box("traf", fg_tfhd(1, 0x0) + two)),
  )
  let b = fg_track(probe_bytes(fb), 0).sampling.unwrap()
  assert_eq(
    (b.samples, b.constant_interval, b.last_interval),
    (Some(2L), Some(true), dur(100, 1000)),
  )
  // trex 也没有（0）→ 间隔未知、末间隔未知；样本数仍可证
  let fc = smp_file(
    [1],
    stts_box(0, 0, []),
    0,
    moof(1, box("traf", fg_tfhd(1, 0x0) + two)),
    trex_dur=0,
  )
  let c = fg_track(probe_bytes(fc), 0).sampling.unwrap()
  assert_eq(
    (c.samples, c.constant_interval, c.last_interval),
    (Some(2L), None, None),
  )
}

///|
async test "采样计时·跨片变化与同段混合：片 1 [100,100] 片 2 [200,200] → constant false、last 200；同段一条显式一条默认 → 位置不明 → None" {
  let m1 = moof(
    1,
    box("traf", fg_tfhd(1, 0x0) + fg_trun(0x100, 0, [100, 100], [])),
  )
  let m2 = moof(
    2,
    box("traf", fg_tfhd(1, 0x0) + fg_trun(0x100, 0, [200, 200], [])),
  )
  let a = fg_track(
    probe_bytes(smp_file([1], stts_box(0, 0, []), 0, m1 + m2)),
    0,
  ).sampling.unwrap()
  assert_eq(
    (a.samples, a.constant_interval, a.last_interval),
    (Some(4L), Some(false), dur(200, 1000)),
  )
  // 同段：trun A 显式 [100,100]、trun B 声明 2 条靠默认（trex 100）→ durs_mixed → 不猜
  let mixed = moof(
    1,
    box(
      "traf",
      fg_tfhd(1, 0x0) +
      fg_trun(0x100, 0, [100, 100], []) +
      fg_trun(0x0, 0, [], [], count=2),
    ),
  )
  let b = fg_track(probe_bytes(smp_file([1], stts_box(0, 0, []), 0, mixed)), 0).sampling.unwrap()
  assert_eq(
    (b.samples, b.constant_interval, b.last_interval),
    (Some(4L), None, None),
  )
}

///|
async test "采样计时·显式时长超限读量（513 条只记 512）→ 间隔不全知 → constant / last None，samples 仍给" {
  let durs : Array[Int32] = []
  let mut i = 0
  while i < 513 {
    durs.push(100)
    i = i + 1
  }
  let m = moof(1, box("traf", fg_tfhd(1, 0x0) + fg_trun(0x100, 0, durs, [])))
  let s = fg_track(probe_bytes(smp_file([1], stts_box(0, 0, []), 0, m)), 0).sampling.unwrap()
  assert_eq(
    (s.samples, s.constant_interval, s.last_interval),
    (Some(513L), None, None),
  )
}

///|
async test "采样计时·混合非空 stts + trun：初段 [(3, 1000)] + 分片 [200, 200] → samples 5（不是只取 stts 的 3）、constant false、last 200；同值 200 → constant true" {
  let m = moof(
    1,
    box("traf", fg_tfhd(1, 0x0) + fg_trun(0x100, 0, [200, 200], [])),
  )
  let a = fg_track(
    probe_bytes(smp_file([1], stts_box(0, 0, [(3, 1000)]), 3, m)),
    0,
  ).sampling.unwrap()
  assert_eq(
    (a.samples, a.constant_interval, a.last_interval),
    (Some(5L), Some(false), dur(200, 1000)),
  )
  let b = fg_track(
    probe_bytes(smp_file([1], stts_box(0, 0, [(3, 200)]), 3, m)),
    0,
  ).sampling.unwrap()
  assert_eq(
    (b.samples, b.constant_interval, b.last_interval),
    (Some(5L), Some(true), dur(200, 1000)),
  )
}

///|
async test "采样计时·分片截断 / 缺尾 → 不报全轨总数：trun 声明 5 只给 2 条 → sampling None；第二个 moof 被截 → 整轨 None" {
  // 截断：声明 5、只有 2 条显式时长（已解析 2 < 5）
  let cut = moof(
    1,
    box("traf", fg_tfhd(1, 0x0) + fg_trun(0x100, 0, [100, 100], [], count=5)),
  )
  let a = fg_track(probe_bytes(smp_file([1], stts_box(0, 0, []), 0, cut)), 0)
  assert_eq(a.sampling, None)
  // 缺尾：两片，文件在第二个 moof 中间被截 → 顶层遍历没走完
  let m1 = moof(
    1,
    box("traf", fg_tfhd(1, 0x0) + fg_trun(0x100, 0, [100, 100], [])),
  )
  let m2 = moof(
    2,
    box("traf", fg_tfhd(1, 0x0) + fg_trun(0x100, 0, [200, 200], [])),
  )
  let full = smp_file([1], stts_box(0, 0, []), 0, m1 + m2)
  let keep = full.length() - 2008 - (m2.length() - 8)
  let truncated = full[0:keep].to_owned()
  let b = fg_track(probe_bytes(truncated), 0)
  assert_eq(b.sampling, None)
  // 对照：没截的同一文件给 4
  let c = fg_track(probe_bytes(full), 0).sampling.unwrap()
  assert_eq(
    (c.samples, c.constant_interval, c.last_interval),
    (Some(4L), Some(false), dur(200, 1000)),
  )
}

///|
async test "采样计时·重复轨号：两条 trak 都是 id 1 且有分片 → 分片归属不明，两条轨 sampling 都 None；没有分片时各按自己的 stts 给" {
  let m = moof(
    1,
    box("traf", fg_tfhd(1, 0x0) + fg_trun(0x100, 0, [200, 200], [])),
  )
  let with_frag = probe_bytes(
    smp_file([1, 1], stts_box(0, 0, [(3, 1000)]), 3, m),
  )
  assert_eq(with_frag.tracks.length(), 2)
  assert_eq(smp_of(with_frag, 0), None)
  assert_eq(smp_of(with_frag, 1), None)
  let no_frag = probe_bytes(
    smp_file([1, 1], stts_box(0, 0, [(3, 1000)]), 3, b""),
  )
  let s = smp_of(no_frag, 0).unwrap()
  assert_eq(
    (s.samples, s.constant_interval, s.last_interval),
    (Some(3L), Some(true), dur(1000, 1000)),
  )
  assert_eq(smp_of(no_frag, 1), Some(s))
}

///|
async test "采样计时·JSON 与 schema_version：视频对象末尾有 sampling / profile / level / tier 键（缺证写 null）；schema 1.1" {
  let file = stts_file(
    stts_trak(1, 30000, stts_box(0, 0, [(1, 3000), (240, 1001)]), 241, true),
  )
  let j = probe_bytes(file).to_json_string(indent=0)
  assert_true(j.contains("\"schema_version\":\"1.3\""), msg=j)
  assert_true(
    j.contains(
      "\"sampling\":{\"samples\":241,\"constant_interval\":false,\"last_interval\":{\"units\":1001,\"timescale\":30000}}",
    ),
    msg=j,
  )
  // 坏表 → 整个 null
  let j2 = probe_bytes(
    stts_file(stts_trak(1, 1000, stts_box(1, 0, [(10, 1000)]), 10, true)),
  ).to_json_string(indent=0)
  assert_true(j2.contains("\"sampling\":null"), msg=j2)
  // 空表 + stsz 0 → 零是事实
  let j3 = probe_bytes(
    stts_file(stts_trak(1, 1000, stts_box(0, 0, []), 0, true)),
  ).to_json_string(indent=0)
  assert_true(
    j3.contains(
      "\"sampling\":{\"samples\":0,\"constant_interval\":null,\"last_interval\":null}",
    ),
    msg=j3,
  )
}

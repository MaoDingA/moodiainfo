///|
// mp4_tmcd_count_test.mbt — 黑盒（公开 probe）：分片 MP4 时间码轨 frame_count 的跨片条数。
// 时间码轨（tmcd）的帧数在轨时长换算不出时退回「stsz 条数 + 各 moof/trun 声明的 sample_count 之和」。
// 这里核：正常累加、恰 Int32 上限、超一、五片 0x7fffffff（旧版 Int32 回绕成 2147483643）、
// 0x80000000 / 0xffffffff 与正常值前后混排（旧版按 Int32 回绕后把剩余小数值误报出来）、邻轨隔离、
// 时长换算优先与换算超界、零与无效字段、stsz 条数与分片相加超界。复用 trex_bitrate_test 的手排件与 probe_bytes。

///|
/// tmcd 采样条目（33 字节）：+20 flags、+24 TimeScale、+28 FrameDuration、末 1 字节保留
fn tc_tmcd_entry(ts : Int32, frame_dur : Int32) -> Bytes {
  b"\x00\x00\x00\x21tmcd" +
  zeros(4) +
  zeros(4) +
  zeros(4) +
  be32(1) +
  be32(ts) +
  be32(frame_dur) +
  b"\x19"
}

///|
/// 时间码轨的 mdia：mdhd(ts 1000, 时长可配) + hdlr(tmcd) + minf(stbl(stsd + stsz + stco + stsc))。
/// stsz 的 sample_count 可配（正常 0：时间码轨的样本都在分片里）。
/// 非空 stsz 必须是固定尺寸表（ISO 14496-12 §8.7.3.2：sample_size ≠ 0 时没有条目字节表；时间码每帧 4 字节大端帧号 → 4）；
/// stsz_size 显式给 0 且 count > 0 = 变长表却没有条目字节 = 截断坏 stsz（反例专用）
fn tc_mdia(
  duration : Int32,
  ts : Int32,
  frame_dur : Int32,
  stsz_count~ : Int32 = 0,
  stsz_size~ : Int32 = -1,
) -> Bytes {
  let stsd = b"\x00\x00\x00\x31stsd" +
    zeros(4) +
    be32(1) +
    tc_tmcd_entry(ts, frame_dur)
  let uniform = if stsz_size >= 0 {
    stsz_size
  } else if stsz_count != 0 {
    4
  } else {
    0
  }
  let stsz = box("stsz", zeros(4) + be32(uniform) + be32(stsz_count))
  let stco = box("stco", zeros(4) + be32(0))
  let stsc = box("stsc", zeros(4) + be32(0))
  box(
    "mdia",
    mdhd(1000, duration) +
    hdlr("tmcd") +
    box("minf", box("stbl", stsd + stsz + stco + stsc)),
  )
}

///|
/// moov：mvhd + 时间码轨（id 3）+ 可选邻轨（trak(id 1, vide)）+ mvex(trex 3 默认时长 100)
fn tc_moov(
  duration~ : Int32 = 0,
  tc_ts~ : Int32 = 12800,
  tc_fd~ : Int32 = 512,
  stsz_count~ : Int32 = 0,
  stsz_size~ : Int32 = -1,
  neighbor~ : Bool = false,
) -> Bytes {
  let neighbor_trak = if neighbor { trak(1, "vide", 1000, 0, b"") } else { b"" }
  box(
    "moov",
    mvhd(1000, 0) +
    box(
      "trak",
      tkhd(3) + tc_mdia(duration, tc_ts, tc_fd, stsz_count~, stsz_size~),
    ) +
    neighbor_trak +
    box("mvex", trex(3, 100) + trex(1, 100)),
  )
}

///|
/// trun 只声明 sample_count（不带条目字段）：ver/flags 0、sample_count 原始 4 字节大端
fn tc_trun(count : Int64) -> Bytes {
  box("trun", be32(0) + be32((count % 4294967296L).to_int()))
}

///|
/// 一个 moof：mfhd(seq) + 若干 traf，每个 traf = tfhd(id, default-base-is-moof) + trun(count)
fn tc_moof(seq : Int32, trafs : Array[(Int32, Int64)]) -> Bytes {
  let mut body = box("mfhd", zeros(4) + be32(seq))
  for (id, count) in trafs {
    body = body + box("traf", tfhd(id, 0x020000, 0) + tc_trun(count))
  }
  box("moof", body)
}

///|
/// 整文件：ftyp + moov + 若干 moof + mdat
fn tc_file(moov : Bytes, moofs : Array[Bytes]) -> Bytes {
  let mut out = ftyp() + moov
  for m in moofs {
    out = out + m
  }
  out + box("mdat", zeros(100))
}

///|
/// 便捷：时间码轨 + 一串每片一个 traf(id 3, count) 的 moof
fn tc_file_counts(counts : Array[Int64], moov~ : Bytes = tc_moov()) -> Bytes {
  let moofs : Array[Bytes] = []
  let mut seq = 1
  for c in counts {
    moofs.push(tc_moof(seq, [(3, c)]))
    seq = seq + 1
  }
  tc_file(moov, moofs)
}

///|
/// 时间码轨的 frame_count（没成轨才 fail；成轨但留空返回 None）
fn tc_frame_count(r : @moodiainfo.Report) -> Int32? raise {
  let mut seen = false
  let mut found : Int32? = None
  for t in r.tracks {
    match t {
      @moodiainfo.Track::Timecode(tc) => {
        seen = true
        found = tc.frame_count
      }
      _ => ()
    }
  }
  if !seen {
    fail("应为时间码轨")
  }
  found
}

///|
/// 字节自核：按文件顺序逐个核 trun 的 sample_count 实写 4 字节 = 各片声明的原始值（防夹具写错）
fn tc_check_trun_counts(f : Bytes, wants : Array[Int64]) -> Unit raise {
  let n = f.length()
  let mut pos = 0
  let mut k = 0
  while k < wants.length() {
    let mut i = pos
    let mut hit = -1
    while i + 4 <= n && hit < 0 {
      if f[i:i + 4] == b"trun" {
        hit = i
      }
      i = i + 1
    }
    assert_true(hit >= 0, msg="第 \{k + 1} 个 trun 不存在")
    let want = wants[k]
    let want_bytes = be32((want % 4294967296L).to_int())
    assert_eq(
      f[hit + 8:hit + 12].to_owned(),
      want_bytes,
      msg="第 \{k + 1} 个 trun 的 sample_count 实写字节",
    )
    pos = hit + 4
    k = k + 1
  }
}

///|
async test "tc1）两片各 1000 → 2000；单条恰 Int32 上限 → 2147483647；两片 2147483647 + 1（超一）→ None" {
  let f1 = tc_file_counts([1000L, 1000L])
  tc_check_trun_counts(f1, [1000L, 1000L])
  assert_eq(tc_frame_count(probe_bytes(f1)), Some(2000))
  let f2 = tc_file_counts([2147483647L])
  tc_check_trun_counts(f2, [2147483647L])
  assert_eq(
    tc_frame_count(probe_bytes(f2)),
    Some(2147483647),
    msg="恰 Int32 上限",
  )
  let f3 = tc_file_counts([2147483647L, 1L])
  tc_check_trun_counts(f3, [2147483647L, 1L])
  assert_eq(tc_frame_count(probe_bytes(f3)), None, msg="超一")
}

///|
async test "tc2）五片 0x7fffffff（旧版 Int32 回绕成 2147483643）→ None；两片 0x7fffffff + 3（旧版回绕成 1）→ None" {
  let f1 = tc_file_counts([
    0x7FFFFFFFL, 0x7FFFFFFFL, 0x7FFFFFFFL, 0x7FFFFFFFL, 0x7FFFFFFFL,
  ])
  tc_check_trun_counts(f1, [
    0x7FFFFFFFL, 0x7FFFFFFFL, 0x7FFFFFFFL, 0x7FFFFFFFL, 0x7FFFFFFFL,
  ])
  assert_eq(
    tc_frame_count(probe_bytes(f1)),
    None,
    msg="五片 0x7fffffff 不得回绕",
  )
  let f2 = tc_file_counts([0x7FFFFFFFL, 0x7FFFFFFFL, 3L])
  tc_check_trun_counts(f2, [0x7FFFFFFFL, 0x7FFFFFFFL, 3L])
  assert_eq(
    tc_frame_count(probe_bytes(f2)),
    None,
    msg="两片 0x7fffffff + 3 不得回绕成 1",
  )
}

///|
async test "tc3）0x80000000 / 0xffffffff 与正常值前后混排 → None（高位计数被丢后不得误报剩余小数值）" {
  let a = tc_file_counts([0x80000000L, 1000L])
  tc_check_trun_counts(a, [0x80000000L, 1000L])
  assert_eq(tc_frame_count(probe_bytes(a)), None)
  let b = tc_file_counts([1000L, 0x80000000L])
  tc_check_trun_counts(b, [1000L, 0x80000000L])
  assert_eq(tc_frame_count(probe_bytes(b)), None)
  let c = tc_file_counts([0x80000000L, 0x80000000L, 1000L])
  tc_check_trun_counts(c, [0x80000000L, 0x80000000L, 1000L])
  assert_eq(
    tc_frame_count(probe_bytes(c)),
    None,
    msg="两片 0x80000000 + 1000 不得误报 1000",
  )
  let d = tc_file_counts([1000L, 0xFFFFFFFFL, 0xFFFFFFFFL])
  tc_check_trun_counts(d, [1000L, 0xFFFFFFFFL, 0xFFFFFFFFL])
  assert_eq(
    tc_frame_count(probe_bytes(d)),
    None,
    msg="1000 + 两片 0xffffffff 不得误报 998",
  )
}

///|
async test "tc4）邻轨隔离：同一 moof 里邻轨（id 1）的 traf 与另一片只有邻轨的声明都不计入时间码轨；邻轨照常成轨" {
  let f = tc_file(tc_moov(neighbor=true), [
    tc_moof(1, [(3, 1000L), (1, 777L)]),
    tc_moof(2, [(1, 500L)]),
  ])
  tc_check_trun_counts(f, [1000L, 777L, 500L])
  let r = probe_bytes(f)
  assert_eq(r.tracks.length(), 2)
  assert_eq(tc_frame_count(r), Some(1000))
  let g = tc_file(tc_moov(neighbor=true), [tc_moof(1, [(1, 500L)])])
  tc_check_trun_counts(g, [500L])
  let rg = probe_bytes(g)
  assert_eq(rg.tracks.length(), 2)
  assert_eq(tc_frame_count(rg), None, msg="只有邻轨的分片")
}

///|
async test "tc5）时长换算优先：轨时长 3000/1000、TimeScale 12800、FrameDuration 512 → 75，分片声明 1000 不参与；无分片同 75；换算超 Int32 上限 → None" {
  let f = tc_file_counts([1000L], moov=tc_moov(duration=3000))
  tc_check_trun_counts(f, [1000L])
  let r = probe_bytes(f)
  match r.tracks[0] {
    @moodiainfo.Track::Timecode(tc) => {
      assert_eq(tc.timescale, Some(12800L))
      assert_eq(tc.frame_duration, Some(512))
      assert_eq(
        tc.frame_count,
        Some(75),
        msg="时长换算优先于声明条数",
      )
    }
    _ => fail("应为时间码轨")
  }
  let g = tc_file(tc_moov(duration=3000), [])
  assert_eq(tc_frame_count(probe_bytes(g)), Some(75), msg="无分片")
  // 换算超界：mdhd ts 1、时长 0x7fffffff；TimeScale 0x7fffffff、FrameDuration 1 → 4.6e18 > Int32 上限
  let h = tc_file_counts(
    [1000L],
    moov=tc_moov(duration=0x7FFFFFFF, tc_ts=0x7FFFFFFF, tc_fd=1),
  )
  tc_check_trun_counts(h, [1000L])
  assert_eq(
    tc_frame_count(probe_bytes(h)),
    None,
    msg="换算超界不得截断成小数",
  )
}

///|
async test "tc6）零与无效字段：声明 0 → None；无分片 → None；tfhd track_id 0 → None；stsz 条数 0x7fffffff + 分片 1（相加超一）→ None；stsz 条数 0x80000000（Int32 视图为负）→ None" {
  assert_eq(
    tc_frame_count(probe_bytes(tc_file_counts([0L]))),
    None,
    msg="声明 0",
  )
  assert_eq(
    tc_frame_count(probe_bytes(tc_file_counts([]))),
    None,
    msg="无分片",
  )
  let bad = tc_file(tc_moov(), [
    box(
      "moof",
      box("mfhd", zeros(4) + be32(1)) +
      box("traf", tfhd(0, 0x020000, 0) + tc_trun(1000L)),
    ),
  ])
  tc_check_trun_counts(bad, [1000L])
  assert_eq(tc_frame_count(probe_bytes(bad)), None, msg="track_id 0")
  let s1 = tc_file_counts([1L], moov=tc_moov(stsz_count=0x7FFFFFFF))
  tc_check_trun_counts(s1, [1L])
  assert_eq(
    tc_frame_count(probe_bytes(s1)),
    None,
    msg="stsz 0x7fffffff + 分片 1 不得截断成负数",
  )
  let s2 = tc_file_counts([1000L], moov=tc_moov(stsz_count=0x80000000))
  tc_check_trun_counts(s2, [1000L])
  assert_eq(
    tc_frame_count(probe_bytes(s2)),
    None,
    msg="stsz 0x80000000 视图为负",
  )
  // 对照：stsz 条数 10（固定尺寸 4）+ 分片 15 → 25
  let s3 = tc_file_counts([15L], moov=tc_moov(stsz_count=10))
  assert_eq(tc_frame_count(probe_bytes(s3)), Some(25))
  // 截断坏 stsz（sample_size 0 变长却声明 10 条、没有条目字节）：初段帧数未知（不是 0），退路不得只报 0 + 15
  let sbad = tc_file_counts([15L], moov=tc_moov(stsz_count=10, stsz_size=0))
  tc_check_trun_counts(sbad, [15L])
  assert_eq(
    tc_frame_count(probe_bytes(sbad)),
    None,
    msg="坏 stsz 不伪装成 0",
  )
}

///|
/// 一个 moof：mfhd(seq) + 一个 traf(id) 里若干 trun，各声明一个 sample_count（不带条目字段）
fn tc_moof_multi(seq : Int32, id : Int32, counts : Array[Int64]) -> Bytes {
  let mut trafs = tfhd(id, 0x020000, 0)
  for c in counts {
    trafs = trafs + tc_trun(c)
  }
  box("moof", box("mfhd", zeros(4) + be32(seq)) + box("traf", trafs))
}

///|
/// 非时码对照文件：视频轨（id 1）片 A = 显式时长 5×700 的 trun + 高位计数 trun，片 B = 显式 5×100；音频轨（id 2）两片各 5×800
fn tc_nontmcd_file() -> Bytes {
  let moov = box(
    "moov",
    mvhd(1000, 0) +
    trak(1, "vide", 1000, 0, b"") +
    trak(2, "soun", 8000, 0, b"") +
    box("mvex", trex(1, 100) + trex(2, 800)),
  )
  let fragA = box(
    "moof",
    box("mfhd", zeros(4) + be32(1)) +
    box(
      "traf",
      tfhd(1, 0x020000, 0) +
      trun(0x100, [700, 700, 700, 700, 700], 0) +
      tc_trun(0x80000000L),
    ) +
    box(
      "traf",
      tfhd(2, 0x020000, 0) + trun(0x100, [800, 800, 800, 800, 800], 0),
    ),
  )
  let fragB = box(
    "moof",
    box("mfhd", zeros(4) + be32(2)) +
    box(
      "traf",
      tfhd(1, 0x020000, 0) + trun(0x100, [100, 100, 100, 100, 100], 0),
    ) +
    box(
      "traf",
      tfhd(2, 0x020000, 0) + trun(0x100, [800, 800, 800, 800, 800], 0),
    ),
  )
  ftyp() + moov + fragA + fragB + box("mdat", zeros(100))
}

///|
async test "tc7）同一 traf 多 trun：声明条数按 traf 累加——2 + 3 → 5；最大值 + 1 → None；高位值与小值两序 → None；末项 0 → 2（不能只报最后一段）；跨 traf / 跨片与 stsz 合计；邻轨隔离" {
  let a = tc_file(tc_moov(), [tc_moof_multi(1, 3, [2L, 3L])])
  tc_check_trun_counts(a, [2L, 3L])
  assert_eq(tc_frame_count(probe_bytes(a)), Some(5), msg="同一 traf 2 + 3")
  let b = tc_file(tc_moov(), [tc_moof_multi(1, 3, [2147483647L, 1L])])
  tc_check_trun_counts(b, [2147483647L, 1L])
  assert_eq(
    tc_frame_count(probe_bytes(b)),
    None,
    msg="同一 traf 最大值 + 1 超一",
  )
  let c = tc_file(tc_moov(), [tc_moof_multi(1, 3, [0x80000000L, 1000L])])
  tc_check_trun_counts(c, [0x80000000L, 1000L])
  assert_eq(
    tc_frame_count(probe_bytes(c)),
    None,
    msg="高位在前、小值在后：不得只报最后一段 1000",
  )
  let d = tc_file(tc_moov(), [tc_moof_multi(1, 3, [1000L, 0x80000000L])])
  tc_check_trun_counts(d, [1000L, 0x80000000L])
  assert_eq(
    tc_frame_count(probe_bytes(d)),
    None,
    msg="小值在前、高位在后",
  )
  let e = tc_file(tc_moov(), [tc_moof_multi(1, 3, [2L, 0L])])
  tc_check_trun_counts(e, [2L, 0L])
  assert_eq(
    tc_frame_count(probe_bytes(e)),
    Some(2),
    msg="末项 0 不吞掉前段",
  )
  // 跨片：片 1 一个 traf 1000；片 2 一个 traf 2 + 3 → 1005
  let f = tc_file(tc_moov(), [
    tc_moof(1, [(3, 1000L)]),
    tc_moof_multi(2, 3, [2L, 3L]),
  ])
  tc_check_trun_counts(f, [1000L, 2L, 3L])
  assert_eq(tc_frame_count(probe_bytes(f)), Some(1005))
  // stsz 10 + 同一 traf 2 + 3 → 15
  let g = tc_file(tc_moov(stsz_count=10), [tc_moof_multi(1, 3, [2L, 3L])])
  tc_check_trun_counts(g, [2L, 3L])
  assert_eq(tc_frame_count(probe_bytes(g)), Some(15))
  // 邻轨隔离：同一 moof 里邻轨 traf(1) 的 7 + 8 不计入时间码轨
  let h = tc_file(tc_moov(neighbor=true), [
    tc_moof(1, [(3, 1000L), (1, 777L)]),
    tc_moof_multi(2, 3, [2L, 3L]),
    tc_moof_multi(3, 1, [7L, 8L]),
  ])
  tc_check_trun_counts(h, [1000L, 777L, 2L, 3L, 7L, 8L])
  let rh = probe_bytes(h)
  assert_eq(rh.tracks.length(), 2)
  assert_eq(tc_frame_count(rh), Some(1005))
}

///|
async test "tc8）非时码行为（frag_track 勘误）：视频轨片 A 同一 traf = 显式时长 5×700 的 trun + 高位计数 trun（原始条数超出 Int32 = 不可表示），片 B 显式 5×100；音频轨两片各 5×800——片 A 没有独立时长 / 帧率依据、表又不可表示 → 视频时长 None、帧率 None（不能把片 B 的 500/1000、10 帧当完整视频）、码率 None；音频 8000/8000；对照：只有片 B 的文件仍读出 500/1000 与 10 帧" {
  let f = tc_nontmcd_file()
  tc_check_trun_counts(f, [5L, 0x80000000L, 5L, 5L, 5L])
  let r = probe_bytes(f)
  assert_eq(r.tracks.length(), 2)
  match r.tracks[0] {
    @moodiainfo.Track::Video(v) => {
      // 勘误（原件：dur(500, 1000)「视频时长只算可表示的片」、帧率 10/1「只按可表示的片」——与「不可表示时不得忽略该表后
      // 照报剩余时长 / 帧率」冲突，修后按新口径、原件失败记录留档）：片 A 的表不可表示，整轨留空
      assert_eq(
        v.duration,
        None,
        msg="片 A 含不可表示表 → 视频时长留空",
      )
      assert_eq(v.playback_duration, None)
      assert_eq(v.frame_rate, None, msg="不拿片 B 的部分值算帧率")
      assert_eq(v.bitrate, None)
    }
    _ => fail("应为视频轨")
  }
  match r.tracks[1] {
    @moodiainfo.Track::Audio(a) => {
      assert_eq(
        a.duration,
        dur(8000, 8000),
        msg="音频两片各 5×800 / 8000",
      )
      assert_eq(a.channels, None)
    }
    _ => fail("应为音频轨")
  }
  // 对照：同一 moov、只有片 B（正常 5×100）→ 视频 500/1000、帧率 10/1（对照值本身可读，不是解析器读不到）
  let g = tc_nontmcd_file_b_only()
  let rg = probe_bytes(g)
  assert_eq(rg.tracks.length(), 2)
  match rg.tracks[0] {
    @moodiainfo.Track::Video(v) => {
      assert_eq(
        v.duration,
        dur(500, 1000),
        msg="只有正常片 B → 500/1000",
      )
      assert_eq(
        v.frame_rate,
        Some(@moodiainfo.Rational::make(num=10, den=1).unwrap()),
        msg="只有正常片 B → 10 帧",
      )
      assert_eq(v.bitrate, None)
    }
    _ => fail("对照应为视频轨")
  }
  match rg.tracks[1] {
    @moodiainfo.Track::Audio(a) => assert_eq(a.duration, dur(4000, 8000))
    _ => fail("对照应为音频轨")
  }
}

///|
/// 对照夹具：与 tc_nontmcd_file 同一 moov，只带片 B（视频 5×100、音频 5×800）
fn tc_nontmcd_file_b_only() -> Bytes {
  let moov = box(
    "moov",
    mvhd(1000, 0) +
    trak(1, "vide", 1000, 0, b"") +
    trak(2, "soun", 8000, 0, b"") +
    box("mvex", trex(1, 100) + trex(2, 800)),
  )
  let fragB = box(
    "moof",
    box("mfhd", zeros(4) + be32(2)) +
    box(
      "traf",
      tfhd(1, 0x020000, 0) + trun(0x100, [100, 100, 100, 100, 100], 0),
    ) +
    box(
      "traf",
      tfhd(2, 0x020000, 0) + trun(0x100, [800, 800, 800, 800, 800], 0),
    ),
  )
  ftyp() + moov + fragB + box("mdat", zeros(100))
}

///|
/// 三种片 A 的 trun 序列（显式时长条目用 `tick`）：高位在前、显式在前末项 0、最大值在前
fn tc_variant(kind : String, tick : Int32) -> Bytes {
  let six = [tick, tick, tick, tick, tick, tick]
  if kind == "hi_then_explicit" {
    tc_trun(0x80000000L) + trun(0x100, six, 0)
  } else if kind == "explicit_then_zero" {
    trun(0x100, six, 0) + tc_trun(0)
  } else {
    tc_trun(2147483647L) + trun(0x100, six, 0)
  }
}

///|
/// 非时码对照文件：视频轨（id 1，ts 1000）片 A 按 `v_kind`、音频轨（id 2，ts 8000）片 A 按 `a_kind`，
/// 片 B 两轨各 5 条显式时长（视频 5×100、音频 5×800）。片 A 显式条目 6 条、片 B 5 条——两组不等量，
/// 帧率众数不会被并列掩盖
fn tc_parity_file(v_kind : String, a_kind : String) -> Bytes {
  let moov = box(
    "moov",
    mvhd(1000, 0) +
    trak(1, "vide", 1000, 0, b"") +
    trak(2, "soun", 8000, 0, b"") +
    box("mvex", trex(1, 100) + trex(2, 800)),
  )
  let fragA = box(
    "moof",
    box("mfhd", zeros(4) + be32(1)) +
    box("traf", tfhd(1, 0x020000, 0) + tc_variant(v_kind, 700)) +
    box("traf", tfhd(2, 0x020000, 0) + tc_variant(a_kind, 800)),
  )
  let fragB = box(
    "moof",
    box("mfhd", zeros(4) + be32(2)) +
    box(
      "traf",
      tfhd(1, 0x020000, 0) + trun(0x100, [100, 100, 100, 100, 100], 0),
    ) +
    box(
      "traf",
      tfhd(2, 0x020000, 0) + trun(0x100, [800, 800, 800, 800, 800], 0),
    ),
  )
  ftyp() + moov + fragA + fragB + box("mdat", zeros(100))
}

///|
async test "tc9）非时码行为（frag_track 勘误）：[高位, 显式 6×700] 与 [最大值, 显式 6×700] 的首表不可表示 / 总数越界、无独立依据 → 视频 / 音频时长与帧率留空（原件 4700/1000、1000/700）；[显式 6×700, 0] 的零样本表不清前表、不由最后一张表决定去留 → 视频 4700/1000、帧率 1000/700、音频 8800/8000（原件 500/1000、10、4000/8000）；轨数 2、码率 None" {
  // 高位在前、显式在后（勘误）：首表原始条数超出 Int32 = 不可表示，不能忽略后只报 6 条加片 B 的部分值 → 整轨留空
  let a = tc_parity_file("hi_then_explicit", "hi_then_explicit")
  tc_check_trun_counts(a, [0x80000000L, 6L, 0x80000000L, 6L, 5L, 5L])
  let ra = probe_bytes(a)
  assert_eq(ra.tracks.length(), 2)
  match ra.tracks[0] {
    @moodiainfo.Track::Video(v) => {
      assert_eq(
        v.duration,
        None,
        msg="[高位, 显式 6×700] 首表不可表示 → 视频时长留空",
      )
      assert_eq(
        v.frame_rate,
        None,
        msg="不可表示 → 不报剩余表的帧率",
      )
      assert_eq(v.bitrate, None)
    }
    _ => fail("应为视频轨")
  }
  match ra.tracks[1] {
    @moodiainfo.Track::Audio(x) =>
      assert_eq(
        x.duration,
        None,
        msg="[高位, 显式 6×800] 音频同理留空",
      )
    _ => fail("应为音频轨")
  }
  // 显式在前、末项 0（勘误）：零样本表合法、不清前表、也不由最后一张表决定整片去留 → 整片保留，6×700 + 片 B 5×100
  let b = tc_parity_file("explicit_then_zero", "explicit_then_zero")
  tc_check_trun_counts(b, [6L, 0L, 6L, 0L, 5L, 5L])
  let rb = probe_bytes(b)
  assert_eq(rb.tracks.length(), 2)
  match rb.tracks[0] {
    @moodiainfo.Track::Video(v) => {
      assert_eq(
        v.duration,
        dur(4700, 1000),
        msg="[显式 6×700, 0] 零样本表不清前片 → 4700/1000（原件 500/1000）",
      )
      assert_eq(
        v.frame_rate,
        Some(@moodiainfo.Rational::make(num=1000, den=700).unwrap()),
        msg="帧率按完整样本既有规则取众数 700（原件 10/1）",
      )
      assert_eq(v.bitrate, None)
    }
    _ => fail("应为视频轨")
  }
  match rb.tracks[1] {
    @moodiainfo.Track::Audio(x) =>
      assert_eq(
        x.duration,
        dur(8800, 8000),
        msg="[显式 6×800, 0] 音频同理 8800/8000（原件 4000/8000）",
      )
    _ => fail("应为音频轨")
  }
  // 最大值在前（勘误）：Int32 最大值本身可表示，但与后面 6 条累加超过 Int32 上限 → 无独立依据 → 整轨留空
  let c = tc_parity_file("max_then_explicit", "max_then_explicit")
  tc_check_trun_counts(c, [2147483647L, 6L, 2147483647L, 6L, 5L, 5L])
  let rc = probe_bytes(c)
  assert_eq(rc.tracks.length(), 2)
  match rc.tracks[0] {
    @moodiainfo.Track::Video(v) => {
      assert_eq(
        v.duration,
        None,
        msg="[最大值, 显式 6×700] 总数越界 → 视频时长留空（原件 4700/1000）",
      )
      assert_eq(
        v.frame_rate,
        None,
        msg="总数越界 → 不报剩余表的帧率",
      )
      assert_eq(v.bitrate, None)
    }
    _ => fail("应为视频轨")
  }
  match rc.tracks[1] {
    @moodiainfo.Track::Audio(x) =>
      assert_eq(
        x.duration,
        None,
        msg="[最大值, 显式 6×800] 音频同理留空",
      )
    _ => fail("应为音频轨")
  }
}

///|
async test "tc10）时码条数只看声明事实，不随整片去留：[高位, 6] → None；[2147483647, 6] → None；[6, 0] → 11（整片虽按基准丢弃，声明事实 6 仍计）；[0, 5] → 10；各接正常片 B（5）" {
  let build = fn(kind : String) -> Bytes {
    let fragA = box(
      "moof",
      box("mfhd", zeros(4) + be32(1)) +
      box("traf", tfhd(3, 0x020000, 0) + tc_variant(kind, 1)),
    )
    tc_file(tc_moov(), [fragA, tc_moof(2, [(3, 5L)])])
  }
  let a = build("hi_then_explicit")
  tc_check_trun_counts(a, [0x80000000L, 6L, 5L])
  assert_eq(
    tc_frame_count(probe_bytes(a)),
    None,
    msg="[高位, 6] 整轨不可表示",
  )
  let c = build("max_then_explicit")
  tc_check_trun_counts(c, [2147483647L, 6L, 5L])
  assert_eq(tc_frame_count(probe_bytes(c)), None, msg="[最大值, 6] 超一")
  let b = build("explicit_then_zero")
  tc_check_trun_counts(b, [6L, 0L, 5L])
  assert_eq(
    tc_frame_count(probe_bytes(b)),
    Some(11),
    msg="[6, 0] 声明事实 6 仍计：6 + 5",
  )
  // 逆序 [0, 5] + 片 B 5
  let fragA0 = box(
    "moof",
    box("mfhd", zeros(4) + be32(1)) +
    box("traf", tfhd(3, 0x020000, 0) + tc_trun(0) + tc_trun(5L)),
  )
  let d = tc_file(tc_moov(), [fragA0, tc_moof(2, [(3, 5L)])])
  tc_check_trun_counts(d, [0L, 5L, 5L])
  assert_eq(
    tc_frame_count(probe_bytes(d)),
    Some(10),
    msg="[0, 5] 声明事实 5 仍计",
  )
}

///|
/// 按给定顺序拼：ftyp + 各部件（moof / moov 任意先后）+ mdat
fn tc_file_parts(parts : Array[Bytes]) -> Bytes {
  let mut out = ftyp()
  for p in parts {
    out = out + p
  }
  out + box("mdat", zeros(100))
}

///|
async test "tc11）分片事实的先后与暂存：分片先于 moov（含未知轨 9）→ 挂得上 1005；moov 之后才到的未知轨不留存、已知轨照挂 5；前后混合含未知轨 → 1005；先来的超界只毒自己的轨（3 → None，9 的超界不毒 3 → 5）；第二个 moov 不重复挂账 → 1012" {
  let moov = tc_moov()
  // 分片先来：moof(3:1000, 9:777) + moov + moof(3:5) → 1005；未知轨 9 的事实挂不上、也不留
  let a = tc_file_parts([
    tc_moof(1, [(3, 1000L), (9, 777L)]),
    moov,
    tc_moof(2, [(3, 5L)]),
  ])
  tc_check_trun_counts(a, [1000L, 777L, 5L])
  assert_eq(tc_frame_count(probe_bytes(a)), Some(1005), msg="分片先于 moov")
  // 后到：moov + moof(9:777) + moof(3:5) → 5
  let b = tc_file_parts([moov, tc_moof(1, [(9, 777L)]), tc_moof(2, [(3, 5L)])])
  tc_check_trun_counts(b, [777L, 5L])
  assert_eq(
    tc_frame_count(probe_bytes(b)),
    Some(5),
    msg="moov 之后未知轨不计",
  )
  // 前后混合含未知轨：moof(3:1000, 9:777) + moov + moof(9:5) + moof(3:2+3) → 1005
  let c = tc_file_parts([
    tc_moof(1, [(3, 1000L), (9, 777L)]),
    moov,
    tc_moof(2, [(9, 5L)]),
    tc_moof_multi(3, 3, [2L, 3L]),
  ])
  tc_check_trun_counts(c, [1000L, 777L, 5L, 2L, 3L])
  assert_eq(
    tc_frame_count(probe_bytes(c)),
    Some(1005),
    msg="前后混合含未知轨",
  )
  // 交叉超界：先来的 3 超界 + moov + 3:1 → None；先来的 9 超界不毒 3 → 5
  let d = tc_file_parts([
    tc_moof(1, [(3, 2147483647L)]),
    moov,
    tc_moof(2, [(3, 1L)]),
  ])
  tc_check_trun_counts(d, [2147483647L, 1L])
  assert_eq(
    tc_frame_count(probe_bytes(d)),
    None,
    msg="先来的超界 +1 仍超一",
  )
  let e = tc_file_parts([
    tc_moof(1, [(9, 2147483647L)]),
    moov,
    tc_moof(2, [(3, 5L)]),
  ])
  tc_check_trun_counts(e, [2147483647L, 5L])
  assert_eq(
    tc_frame_count(probe_bytes(e)),
    Some(5),
    msg="未知轨的超界不毒已知轨",
  )
  // 第二个 moov 不重复挂账：moof(3:1000) + moov + moof(3:5) + moov + moof(3:7) → 1012（不是 2005+）
  let f = tc_file_parts([
    tc_moof(1, [(3, 1000L)]),
    moov,
    tc_moof(2, [(3, 5L)]),
    moov,
    tc_moof(3, [(3, 7L)]),
  ])
  tc_check_trun_counts(f, [1000L, 5L, 7L])
  assert_eq(
    tc_frame_count(probe_bytes(f)),
    Some(1012),
    msg="第二个 moov 不重复挂账",
  )
  let rf = probe_bytes(f)
  assert_eq(rf.tracks.length(), 1)
}

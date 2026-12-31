///|
// MP4 分片黑盒：只走公开 probe。夹具手排，不造媒体。
// 助手 box / be32 / zeros / tkhd / mdhd / hdlr / mvhd / stts_box / ftyp / moof / probe_bytes / dur 在 trex_bitrate_test.mbt；
// vc2_sd / vc2_avcc_box / vc2_trex 在 mp4_vc_test.mbt；c1_nclc 在 mp4_colr_test.mbt。

///|
/// 首 trun 不带 data_offset（只时长 + 尺寸）、第二 trun 显式偏移 1000 的单轨文件；
/// tfhd 三选：显式 base（两遍法回填）/ 无 base 无 default-base-is-moof / default-base-is-moof（bit 17）
fn fg_first_no_offset(
  with_base~ : Bool = true,
  moof_base~ : Bool = false,
) -> Bytes {
  let t1 = fg_trun(0x300, 0, [10, 20], [100, 100])
  let t2 = fg_trun(0x301, 1000, [30, 40, 50], [200, 200, 200])
  let mk = fn(p : Int64) -> Bytes {
    let tf = if with_base {
      fg_tfhd(1, 0x1, base=p)
    } else if moof_base {
      fg_tfhd(1, 0x020000)
    } else {
      fg_tfhd(1, 0x0)
    }
    moof(1, box("traf", tf + t1 + t2))
  }
  let probe = fg_one_track_file(100, mk(0L), payload=zeros(2000))
  let p = (probe.length() - 2000).to_int64()
  fg_one_track_file(100, mk(p), payload=zeros(2000))
}

///|
/// tfhd bit3 默认时长（按 Int32 位型写 u32；cut > 0 为盒长，16 = 字段 0 字节、17–19 = 1–3 字节）+ 两条无时长行宽 0 的 trun；trex 100
fn fg_default_dur_file(dur32 : Int32, cut~ : Int32 = 0) -> Bytes {
  let two = fg_trun(0x0, 0, [], [], count=2)
  fg_one_track_file(
    100,
    moof(1, box("traf", fg_tfhd(1, 0x8, dur=dur32, cut~) + two)),
    payload=zeros(2000),
  )
}

///|
async test "mp4frag4 首 trun 不带 data_offset（公开 probe）：tfhd 合法显式 base → 首段按基址起、后段显式偏移不替首段 → 时长 150/1000、帧率 100、码率 800×8×1000/150；无 base 也无 default-base-is-moof → 起点算不出 → 码率 None（时长 / 帧率照报）；default-base-is-moof 下首段从 moof 盒起、不在 mdat → 码率 None" {
  let vb = fg_track(probe_bytes(fg_first_no_offset(with_base=true)), 0)
  assert_eq(
    (vb.duration, vb.frame_rate, vb.bitrate),
    (dur(150, 1000), fg_rate(100, 1), Some(800L * 8L * 1000L / 150L)),
  )
  let vn = fg_track(probe_bytes(fg_first_no_offset(with_base=false)), 0)
  assert_eq(
    (vn.duration, vn.frame_rate, vn.bitrate),
    (dur(150, 1000), fg_rate(100, 1), None),
  )
  let vm = fg_track(
    probe_bytes(fg_first_no_offset(with_base=false, moof_base=true)),
    0,
  )
  assert_eq(
    (vm.duration, vm.frame_rate, vm.bitrate),
    (dur(150, 1000), fg_rate(100, 1), None),
  )
}

///|
async test "mp4frag4 tfhd 默认时长四态（公开 probe，#35 纠错版）：明确缺省（bit3 未置）→ trex 100 → 200/1000、10；损坏（bit3 置位、字段 0 / 1 / 3 字节）→ 未知：时长 None、帧率 None（不回退、不借邻盒字节）；显式零 → 时长 / 帧率 None（零不回退）；高位 0x80000000 → 4294967296/1000、1000/2^31，0xFFFFFFFF → 8589934590/1000、1000/(2^32−1)；相邻轨按自己的 trex 100 → 200/1000、10" {
  let two = fg_trun(0x0, 0, [], [], count=2)
  let absent = fg_one_track_file(
    100,
    moof(1, box("traf", fg_tfhd(1, 0x0) + two)),
    payload=zeros(2000),
  )
  let v_absent = fg_track(probe_bytes(absent), 0)
  assert_eq(
    (v_absent.duration, v_absent.frame_rate),
    (dur(200, 1000), fg_rate(10, 1)),
  )
  for cut in [16, 17, 19] {
    let v_bad = fg_track(probe_bytes(fg_default_dur_file(100, cut~)), 0)
    assert_eq((v_bad.duration, v_bad.frame_rate), (None, None))
  }
  let v_zero = fg_track(probe_bytes(fg_default_dur_file(0)), 0)
  assert_eq((v_zero.duration, v_zero.frame_rate), (None, None))
  let v_hi = fg_track(probe_bytes(fg_default_dur_file(-2147483648)), 0)
  assert_eq(
    (v_hi.duration, v_hi.frame_rate),
    (dur(4294967296L, 1000), fg_rate(1000, 2147483648L)),
  )
  let v_ff = fg_track(probe_bytes(fg_default_dur_file(-1)), 0)
  assert_eq(
    (v_ff.duration, v_ff.frame_rate),
    (dur(8589934590L, 1000), fg_rate(1000, 4294967295L)),
  )
  // 相邻轨：轨 1 默认 0x80000000、轨 2 只有 trex 100
  let r2 = probe_bytes(
    fg_two_track_file(
      100,
      100,
      moof(
        1,
        box(
          "traf",
          fg_tfhd(1, 0x8, dur=-2147483648) + two + fg_tfhd(2, 0x0) + two,
        ),
      ),
    ),
  )
  let (a, b) = (fg_track(r2, 0), fg_track(r2, 1))
  assert_eq(
    (a.duration, a.frame_rate),
    (dur(4294967296L, 1000), fg_rate(1000, 2147483648L)),
  )
  assert_eq((b.duration, b.frame_rate), (dur(200, 1000), fg_rate(10, 1)))
}

///|
fn fg_be64(n : Int64) -> Bytes {
  Bytes::from_array([
    ((n >> 56) & 0xFF).to_byte(),
    ((n >> 48) & 0xFF).to_byte(),
    ((n >> 40) & 0xFF).to_byte(),
    ((n >> 32) & 0xFF).to_byte(),
    ((n >> 24) & 0xFF).to_byte(),
    ((n >> 16) & 0xFF).to_byte(),
    ((n >> 8) & 0xFF).to_byte(),
    (n & 0xFF).to_byte(),
  ])
}

///|
/// tfhd：按位序写 base_data_offset / 描述索引 / 默认时长 / 默认尺寸；cut > 0 时声明长只给到 cut 字节、体也只留 cut − 8 字节
/// （置了位却装不下的字段是真的不在盒里，后面的 trun 紧接着开始）
fn fg_tfhd(
  id : Int32,
  flags : Int32,
  base~ : Int64 = 0L,
  desc~ : Int32 = 0,
  dur~ : Int32 = 0,
  size~ : Int32 = 0,
  cut~ : Int32 = 0,
) -> Bytes {
  let mut body = be32(flags) + be32(id)
  if (flags & 0x1) != 0 {
    body = body + fg_be64(base)
  }
  if (flags & 0x2) != 0 {
    body = body + be32(desc)
  }
  if (flags & 0x8) != 0 {
    body = body + be32(dur)
  }
  if (flags & 0x10) != 0 {
    body = body + be32(size)
  }
  if cut > 0 {
    be32(cut) + b"tfhd" + body[0:cut - 8].to_owned()
  } else {
    box("tfhd", body)
  }
}

///|
/// trun：flags bit0 data_offset、bit8 时长、bit9 尺寸；行数取 durs / sizes 里长的那个，缺的那一列写 0；count 可大于行数（声明多、装不下）
fn fg_trun(
  flags : Int32,
  data_offset : Int32,
  durs : Array[Int32],
  sizes : Array[Int32],
  count~ : Int32 = -1,
) -> Bytes {
  let rows_n = if durs.length() >= sizes.length() {
    durs.length()
  } else {
    sizes.length()
  }
  let n = if count < 0 { rows_n } else { count }
  let mut body = be32(flags) + be32(n)
  if (flags & 0x1) != 0 {
    body = body + be32(data_offset)
  }
  let mut rows = b""
  let mut i = 0
  while i < rows_n {
    if (flags & 0x100) != 0 {
      rows = rows + be32(if i < durs.length() { durs[i] } else { 0 })
    }
    if (flags & 0x200) != 0 {
      rows = rows + be32(if i < sizes.length() { sizes[i] } else { 0 })
    }
    i = i + 1
  }
  box("trun", body + rows)
}

///|
/// 单轨分片文件：ftyp + moov(mvhd 0 + 轨 1 空 stbl + trex) + moofs + mdat(payload)；mdhd 时长 0 → 源时长只能来自分片
fn fg_one_track_file(
  trex_dur : Int32,
  moofs : Bytes,
  payload~ : Bytes = zeros(2000),
) -> Bytes {
  let sd = vc2_sd(vc2_avcc_box() + c1_nclc(1, 1, 1))
  let stbl = box(
    "stbl",
    sd +
    box("stsc", zeros(8)) +
    stts_box(0, 0, []) +
    box("stsz", zeros(12)) +
    box("stco", zeros(8)),
  )
  let moov = box(
    "moov",
    mvhd(1000, 0) +
    box(
      "trak",
      tkhd(1) + box("mdia", mdhd(1000, 0) + hdlr("vide") + box("minf", stbl)),
    ) +
    box("mvex", vc2_trex(1, 1, trex_dur)),
  )
  ftyp() + moov + moofs + box("mdat", payload)
}

///|
/// 两轨分片文件（mdhd 时长 0）
fn fg_two_track_file(
  trex1_dur : Int32,
  trex2_dur : Int32,
  moofs : Bytes,
  payload~ : Bytes = zeros(4000),
) -> Bytes {
  let sd = vc2_sd(vc2_avcc_box() + c1_nclc(1, 1, 1))
  let trak_of = fn(id : Int32) -> Bytes {
    let stbl = box(
      "stbl",
      sd +
      box("stsc", zeros(8)) +
      stts_box(0, 0, []) +
      box("stsz", zeros(12)) +
      box("stco", zeros(8)),
    )
    box(
      "trak",
      tkhd(id) + box("mdia", mdhd(1000, 0) + hdlr("vide") + box("minf", stbl)),
    )
  }
  let moov = box(
    "moov",
    mvhd(1000, 0) +
    trak_of(1) +
    trak_of(2) +
    box("mvex", vc2_trex(1, 1, trex1_dur) + vc2_trex(2, 1, trex2_dur)),
  )
  ftyp() + moov + moofs + box("mdat", payload)
}

///|
fn fg_track(r : @moodiainfo.Report, i : Int32) -> @moodiainfo.VideoTrack raise {
  match r.tracks[i] {
    @moodiainfo.Track::Video(v) => v
    _ => fail("应为视频轨")
  }
}

///|
fn fg_rate(n : Int64, d : Int64) -> @moodiainfo.Rational? {
  @moodiainfo.Rational::make(num=n, den=d)
}

///|
async test "mp4frag1 段归属（公开 probe）：轨 1 的 tfhd 独有默认时长 / 尺寸 / 基址，轨 2 的 tfhd 什么都不写、trun 不带值 → 轨 2 的源时长 / 帧率按自己的 trex 回退、码率 None（不借轨 1 的默认尺寸）；轨 1 时长 300/1000、帧率 10；顺序对调 / 轨号对调同；显式零 → 时长 0；字段截断 → 按没给；无 trex 也无 tfhd → 时长 / 帧率 None" {
  let tr = fg_trun(0x0, 0, [], [], count=3)
  let tr2 = fg_trun(0x0, 0, [], [], count=2)
  // 轨 1：bit3 默认时长 100、bit4 默认尺寸 300、bit0 基址 0；轨 2：只有 track_id
  let tf1 = fg_tfhd(1, 0x19, base=0L, dur=100, size=300)
  let tf2 = fg_tfhd(2, 0x0)
  let r = probe_bytes(
    fg_two_track_file(50, 50, moof(1, box("traf", tf1 + tr + tf2 + tr2))),
  )
  let (v1, v2) = (fg_track(r, 0), fg_track(r, 1))
  // 轨 1：3 条 × 100 tick = 300；尺寸 300 × 3 = 900；trun 不带 data_offset → 载荷位置不明 → 码率 None
  assert_eq(
    (v1.duration, v1.frame_rate, v1.bitrate),
    (dur(300, 1000), fg_rate(10, 1), None),
  )
  // 轨 2：不借轨 1 的默认时长 / 尺寸 → 按 trex 50 × 2 = 100 tick、帧率 20；尺寸算不出 → 码率 None
  assert_eq(
    (v2.duration, v2.frame_rate, v2.bitrate),
    (dur(100, 1000), fg_rate(20, 1), None),
  )
  // 顺序对调：轨 2 在前
  let rr = probe_bytes(
    fg_two_track_file(50, 50, moof(1, box("traf", tf2 + tr2 + tf1 + tr))),
  )
  assert_eq(
    (fg_track(rr, 0).duration, fg_track(rr, 0).frame_rate),
    (v1.duration, v1.frame_rate),
  )
  assert_eq(
    (fg_track(rr, 1).duration, fg_track(rr, 1).frame_rate),
    (v2.duration, v2.frame_rate),
  )
  // 轨号对调：默认值写给轨 2、轨 1 什么都不写
  let rs = probe_bytes(
    fg_two_track_file(
      50,
      50,
      moof(
        1,
        box(
          "traf",
          fg_tfhd(2, 0x19, base=0L, dur=100, size=300) +
          tr +
          fg_tfhd(1, 0x0) +
          tr2,
        ),
      ),
    ),
  )
  assert_eq(
    (fg_track(rs, 1).duration, fg_track(rs, 1).frame_rate),
    (dur(300, 1000), fg_rate(10, 1)),
  )
  assert_eq(
    (fg_track(rs, 0).duration, fg_track(rs, 0).frame_rate),
    (dur(100, 1000), fg_rate(20, 1)),
  )
  // 显式零：轨 1 默认时长显式 0 → 时长和 0 = 不齐（不往 trex 找、不报假 0）→ 时长 / 帧率 None；轨 2 不受影响
  let rz = probe_bytes(
    fg_two_track_file(
      50,
      50,
      moof(1, box("traf", fg_tfhd(1, 0x8, dur=0) + tr + tf2 + tr2)),
    ),
  )
  assert_eq(
    (fg_track(rz, 0).duration, fg_track(rz, 0).frame_rate),
    (None, None),
  )
  assert_eq(fg_track(rz, 1).duration, dur(100, 1000))
  // 字段截断（mp4frag4 #35 纠错）：轨 1 置了 bit3 却只装到 track_id → 值未知：不回退 trex（不再是 150 / 20）、
  // 不借邻盒字节 → 时长 / 帧率 None；轨 2 不变
  let rc = probe_bytes(
    fg_two_track_file(
      50,
      50,
      moof(1, box("traf", fg_tfhd(1, 0x8, dur=100, cut=16) + tr + tf2 + tr2)),
    ),
  )
  assert_eq(
    (fg_track(rc, 0).duration, fg_track(rc, 0).frame_rate),
    (None, None),
  )
  assert_eq(fg_track(rc, 1).duration, dur(100, 1000))
  // 无 trex 也无 tfhd 默认（轨 2 的 trex 默认时长 0）→ 时长 / 帧率 None，码率 None；轨 1 照报
  let rn = probe_bytes(
    fg_two_track_file(50, 0, moof(1, box("traf", tf1 + tr + tf2 + tr2))),
  )
  assert_eq(
    (
      fg_track(rn, 1).duration,
      fg_track(rn, 1).frame_rate,
      fg_track(rn, 1).bitrate,
    ),
    (None, None, None),
  )
  assert_eq(fg_track(rn, 0).duration, dur(300, 1000))
}

///|
/// 用显式 base 指向 mdat 载荷的单轨文件：base 由 build(payload_at) 给出
fn fg_base_file(base : Int64, off : Int32, big~ : Bool = false) -> Bytes {
  let ten = [100, 100, 100, 100, 100, 100, 100, 100, 100, 100]
  let sizes = [50, 50, 50, 50, 50, 50, 50, 50, 50, 50]
  let traf = fn(b : Int64) -> Bytes {
    box("traf", fg_tfhd(1, 0x1, base=b) + fg_trun(0x301, off, ten, sizes))
  }
  let m = fn(b : Int64) -> Bytes {
    let body = box("mfhd", zeros(4) + be32(1)) + traf(b)
    if big {
      be32(1) + b"moof" + fg_be64(16L + body.length().to_int64()) + body
    } else {
      box("moof", body)
    }
  }
  // 先用 base 0 量长度，再按真实载荷起点重算（moof 长度与 base 值无关）
  let probe = fg_one_track_file(100, m(0L), payload=zeros(500))
  let payload_at = (probe.length() - 500).to_int64()
  fg_one_track_file(100, m(payload_at + base), payload=zeros(500))
}

///|
async test "mp4frag1 moof 起点与载荷边界（公开 probe）：largesize 头的 moof + default-base-is-moof → 首样本偏移正确、码率 4000；恰到 mdat 载荷尾 → 有；越界 1 字节 / 载荷头前 1 字节 / 虚拟大基址 → None（时长照报）；带符号 data_offset 回到载荷起点 → 有" {
  let ten = [100, 100, 100, 100, 100, 100, 100, 100, 100, 100]
  let sizes = [50, 50, 50, 50, 50, 50, 50, 50, 50, 50]
  let tf = fg_tfhd(1, 0x020000)
  // 普通 moof：data_offset 以 moof 起点为基准 → mdat 载荷起点
  let m0 = moof(1, box("traf", tf + fg_trun(0x301, 0, ten, sizes)))
  let off0 = m0.length() + 8
  let v0 = fg_track(
    probe_bytes(
      fg_one_track_file(
        100,
        moof(1, box("traf", tf + fg_trun(0x301, off0, ten, sizes))),
        payload=zeros(500),
      ),
    ),
    0,
  )
  assert_eq((v0.duration, v0.bitrate), (dur(1000, 1000), Some(4000L)))
  // largesize 头的 moof：基准仍是 moof 真实起点 → 同样 4000（旧实现按 bs − 8 会差 8 → 载荷越界 → None）
  let body0 = box("mfhd", zeros(4) + be32(1)) +
    box("traf", tf + fg_trun(0x301, 0, ten, sizes))
  let mb_len = 16L + body0.length().to_int64()
  let bodyb = box("mfhd", zeros(4) + be32(1)) +
    box("traf", tf + fg_trun(0x301, mb_len.to_int() + 8, ten, sizes))
  let mbb = be32(1) + b"moof" + fg_be64(16L + bodyb.length().to_int64()) + bodyb
  let vb = fg_track(
    probe_bytes(fg_one_track_file(100, mbb, payload=zeros(500))),
    0,
  )
  assert_eq((vb.duration, vb.bitrate), (dur(1000, 1000), Some(4000L)))
  // 显式 base：恰到载荷尾（500 字节恰满）→ 有
  let ve = fg_track(probe_bytes(fg_base_file(0L, 0)), 0)
  assert_eq((ve.duration, ve.bitrate), (dur(1000, 1000), Some(4000L)))
  // 越界 1 字节 → None；载荷头前 1 字节 → None；虚拟大基址 2^62 → None；时长都照报
  let vo = fg_track(probe_bytes(fg_base_file(1L, 0)), 0)
  assert_eq((vo.duration, vo.bitrate), (dur(1000, 1000), None))
  let vh = fg_track(probe_bytes(fg_base_file(-1L, 0)), 0)
  assert_eq((vh.duration, vh.bitrate), (dur(1000, 1000), None))
  let vv = fg_track(probe_bytes(fg_base_file(4611686018427387904L, 0)), 0)
  assert_eq((vv.duration, vv.bitrate), (dur(1000, 1000), None))
  // 带符号 data_offset：base = 载荷起点 + 100、offset −100 → 回到载荷起点 → 有
  let vs = fg_track(probe_bytes(fg_base_file(100L, -100)), 0)
  assert_eq(vs.bitrate, Some(4000L))
  // largesize 头 + 显式 base 同样可用
  let vbb = fg_track(probe_bytes(fg_base_file(0L, 0, big=true)), 0)
  assert_eq(vbb.bitrate, Some(4000L))
}

///|
/// 两 trun 的单轨文件：tfhd 显式 base 指向 mdat 载荷起点，第一 trun (10,20)/(100,100)，第二 trun 自定；declared > 0 时 traf 只声明到该长度（伸到父外）；
/// trex~ 是 trex 默认时长（默认 100；0 = 没默认）
fn fg_build_two_truns(
  second : Bytes,
  declared~ : Int32 = 0,
  trex~ : Int32 = 100,
) -> Bytes {
  let probe0 = fg_one_track_file(
    trex,
    moof(
      1,
      box(
        "traf",
        fg_tfhd(1, 0x1, base=0L) +
        fg_trun(0x301, 0, [10, 20], [100, 100]) +
        second,
      ),
    ),
    payload=zeros(2000),
  )
  let payload_at = (probe0.length() - 2000).to_int64()
  let tf = fg_tfhd(1, 0x1, base=payload_at)
  let t1 = fg_trun(0x301, 0, [10, 20], [100, 100])
  let traf = if declared == 0 {
    box("traf", tf + t1 + second)
  } else {
    be32(declared) + b"traf" + tf + t1 + second
  }
  fg_one_track_file(trex, moof(1, traf), payload=zeros(2000))
}

///|
async test "mp4frag1 同段多 trun（公开 probe）：全部显式 → 时长 = 两 trun 和、码率按尺寸和；一个显式一个回退 → 时长 / 帧率 / 码率 None（算不清）；尺寸一个带一个不带且无默认 → 码率 None、时长照报；traf 声明伸到父外 → 只解析父内条目（时长按已解析）、尺寸不完整 → 码率 None" {
  // 两个显式 trun（第二个 data_offset 接在第一个 200 字节之后）：时长 150、尺寸 800 → 码率 800 × 8 × 1000 / 150
  let t_explicit = fg_trun(0x301, 200, [30, 40, 50], [200, 200, 200])
  let v = fg_track(probe_bytes(fg_build_two_truns(t_explicit)), 0)
  assert_eq(
    (v.duration, v.bitrate),
    (dur(150, 1000), Some(800L * 8L * 1000L / 150L)),
  )
  // 混着（mp4frag3 校正 #34）：第二 trun 不带时长、tfhd 没默认 → 回退按 trex 默认 100 × 3 = 300，显式 10+20 = 30 → 330（各来源可证）；
  // 尺寸两段都带 → 800 → 码率 800 × 8 × 1000 / 330；帧率按显式众数 10 → 100
  let vm = fg_track(
    probe_bytes(fg_build_two_truns(fg_trun(0x201, 200, [], [200, 200, 200]))),
    0,
  )
  assert_eq(
    (vm.duration, vm.frame_rate, vm.bitrate),
    (dur(330, 1000), fg_rate(100, 1), Some(800L * 8L * 1000L / 330L)),
  )
  // 缺回退来源：同上但 trex 也没默认 → 回退三条算不出 → 时长 / 码率 None（帧率仍按显式众数照给）
  let vn0 = fg_track(
    probe_bytes(
      fg_build_two_truns(fg_trun(0x201, 200, [], [200, 200, 200]), trex=0),
    ),
    0,
  )
  assert_eq(
    (vn0.duration, vn0.frame_rate, vn0.bitrate),
    (None, fg_rate(100, 1), None),
  )
  // 尺寸：第二 trun 不带尺寸又无默认 → 码率 None；时长（全显式）照报
  let vn = fg_track(
    probe_bytes(fg_build_two_truns(fg_trun(0x101, 200, [30, 40, 50], []))),
    0,
  )
  assert_eq((vn.duration, vn.bitrate), (dur(150, 1000), None))
  // traf 声明伸到父外：只到第二 trun（盒头 8 + verflags 4 + count 4 + data_offset 4）的前两条 → 第二 trun 声明 3 条只证 2 条：
  // mp4frag2 起缺证不冒充完整时长 → 时长 / 帧率 None（旧口径报已解析 100）；尺寸不完整 → 码率 None
  let tf_len = fg_tfhd(1, 0x1, base=0L).length()
  let t1_len = fg_trun(0x301, 0, [10, 20], [100, 100]).length()
  let declared = 8 + tf_len + t1_len + 20 + 2 * 8
  let vc = fg_track(probe_bytes(fg_build_two_truns(t_explicit, declared~)), 0)
  // 帧率是独立可证事实（显式 trun 的 10 / 20 / 30 / 40 → 众数 10 → 100）照给；时长 / 码率 None
  assert_eq(
    (vc.duration, vc.frame_rate, vc.bitrate),
    (None, fg_rate(100, 1), None),
  )
}

///|
/// 两轨各带显式间隔的分片文件（mdhd 时长 0）：轨 1 三条 100 tick / 50 B、轨 2 两条 40 tick / 80 B，各带 data_offset 指向 mdat 里各自的区
fn fg_two_explicit(reversed~ : Bool = false) -> Bytes {
  let t100 = fg_trun(0x301, 0, [100, 100, 100], [50, 50, 50])
  let t40 = fg_trun(0x301, 1000, [40, 40], [80, 80])
  let tf1 = fg_tfhd(1, 0x1, base=0L)
  let tf2 = fg_tfhd(2, 0x1, base=0L)
  let traf = if reversed {
    box("traf", tf2 + t40 + tf1 + t100)
  } else {
    box("traf", tf1 + t100 + tf2 + t40)
  }
  let probe = fg_two_track_file(5, 5, moof(1, traf), payload=zeros(2000))
  let p = (probe.length() - 2000).to_int64()
  let tf1b = fg_tfhd(1, 0x1, base=p)
  let tf2b = fg_tfhd(2, 0x1, base=p)
  let traf2 = if reversed {
    box("traf", tf2b + t40 + tf1b + t100)
  } else {
    box("traf", tf1b + t100 + tf2b + t40)
  }
  fg_two_track_file(5, 5, moof(1, traf2), payload=zeros(2000))
}

///|
async test "mp4frag2 段间不串（公开 probe）：同 traf 两轨各带显式间隔——轨 1 100 tick → 帧率 10、时长 300/1000、码率 150×8×1000/300；轨 2 40 tick → 帧率 25、时长 80/1000、码率 160×8×1000/80；顺序对调结果不变（旧实现两轨共用同一 deltas 数组：后段 clear 会把前段的间隔清掉 / 改成后段的）" {
  let r = probe_bytes(fg_two_explicit())
  let (v1, v2) = (fg_track(r, 0), fg_track(r, 1))
  assert_eq(
    (v1.duration, v1.frame_rate, v1.bitrate),
    (dur(300, 1000), fg_rate(10, 1), Some(150L * 8L * 1000L / 300L)),
  )
  assert_eq(
    (v2.duration, v2.frame_rate, v2.bitrate),
    (dur(80, 1000), fg_rate(25, 1), Some(160L * 8L * 1000L / 80L)),
  )
  let rr = probe_bytes(fg_two_explicit(reversed=true))
  let (w1, w2) = (fg_track(rr, 0), fg_track(rr, 1))
  assert_eq(
    (w1.duration, w1.frame_rate, w1.bitrate),
    (v1.duration, v1.frame_rate, v1.bitrate),
  )
  assert_eq(
    (w2.duration, w2.frame_rate, w2.bitrate),
    (v2.duration, v2.frame_rate, v2.bitrate),
  )
}

///|
async test "mp4frag2 逐 trun 载荷证明（公开 probe）：首段起点 + 总尺寸在 mdat 内、第二段实在 mdat 外（偏移 1900，mdat 2000）→ 码率 None、时长照报；与首段重叠（偏移 100）→ None；合法不连续（偏移 1000）→ 码率按实际字节 800 求和；坏 tfhd（体 4 字节）切断前段 → 后面 trun 不借前轨；trun 可选头截断 → 时长 / 帧率 None" {
  // 两 trun 都带尺寸和时长；总时长 150、总尺寸 800
  let outside = fg_build_two_truns(
    fg_trun(0x301, 1900, [30, 40, 50], [200, 200, 200]),
  )
  let vo = fg_track(probe_bytes(outside), 0)
  assert_eq((vo.duration, vo.bitrate), (dur(150, 1000), None))
  let overlap = fg_build_two_truns(
    fg_trun(0x301, 100, [30, 40, 50], [200, 200, 200]),
  )
  assert_eq(fg_track(probe_bytes(overlap), 0).bitrate, None)
  let gap = fg_build_two_truns(
    fg_trun(0x301, 1000, [30, 40, 50], [200, 200, 200]),
  )
  let vg = fg_track(probe_bytes(gap), 0)
  assert_eq(
    (vg.duration, vg.bitrate),
    (dur(150, 1000), Some(800L * 8L * 1000L / 150L)),
  )
  // 坏 tfhd（体只 4 字节）切断前段：轨 1 只有前一条 trun（2 条 × 10），后一条 trun（3 条 × 40）不归任何轨
  let tf_bad = be32(12) + b"tfhd" + be32(2)
  let traf_cut = fn(pa : Int64) -> Bytes {
    box(
      "traf",
      fg_tfhd(1, 0x1, base=pa) +
      fg_trun(0x301, 0, [10, 20], [100, 100]) +
      tf_bad +
      fg_trun(0x301, 600, [40, 40, 40], [50, 50, 50]),
    )
  }
  let probe = fg_one_track_file(100, moof(1, traf_cut(0L)), payload=zeros(2000))
  let p = (probe.length() - 2000).to_int64()
  let vb = fg_track(
    probe_bytes(
      fg_one_track_file(100, moof(1, traf_cut(p)), payload=zeros(2000)),
    ),
    0,
  )
  assert_eq(
    (vb.duration, vb.frame_rate, vb.bitrate),
    (dur(30, 1000), fg_rate(100, 1), Some(200L * 8L * 1000L / 30L)),
  )
  // trun 可选头截断（置了 data_offset 却只装到 count、行宽 0、声明 3 条；tfhd 默认时长 7）→ parsed 0 → 时长 None（缺证）；
  // 帧率是 tfhd 默认的独立可证事实（1000/7）照给
  let tr_head_cut = be32(8 + 8) + b"trun" + be32(0x1) + be32(3)
  let vh = fg_track(
    probe_bytes(
      fg_one_track_file(
        100,
        moof(1, box("traf", fg_tfhd(1, 0x8, dur=7) + tr_head_cut)),
        payload=zeros(100),
      ),
    ),
    0,
  )
  assert_eq((vh.duration, vh.frame_rate), (None, fg_rate(1000, 7)))
}

///|
/// 时间码分片轨文件：moov(mvhd + tmcd 轨〔id 3、空 stbl、mdhd 时长 0〕+ mvex trex 3) + N 个 moof（tfhd 3 + trun count）+ mdat
fn fg_tmcd_frag_file(count : Int32, moofs~ : Int32 = 1) -> Bytes {
  let stsd = b"\x00\x00\x00\x31stsd" +
    b"\x00\x00\x00\x00" +
    b"\x00\x00\x00\x01" +
    bb_tmcd_entry
  let stbl = box(
    "stbl",
    stsd +
    box("stsz", zeros(12)) +
    box("stco", zeros(8)) +
    box("stsc", zeros(8)),
  )
  let tmcd_trak = box(
    "trak",
    st3_tkhd_tmcd() +
    box("mdia", mdhd(1000, 0) + st3_hdlr_tmcd() + box("minf", stbl)),
  )
  let moov = box(
    "moov",
    st3_mvhd_tc() + tmcd_trak + box("mvex", vc2_trex(3, 1, 100)),
  )
  let one = moof(
    1,
    box("traf", fg_tfhd(3, 0) + fg_trun(0x0, 0, [], [], count~)),
  )
  let m2 = one + one
  let m4 = m2 + m2
  let moofs_bytes = if moofs == 1 {
    one
  } else if moofs == 2 {
    m2
  } else {
    m4 + one
  }
  ftyp() + moov + moofs_bytes + box("mdat", zeros(100))
}

///|
async test "mp4frag3 时间码分片条数（公开 probe）：跨片声明条数 Int64 累加——两个 moof 各 1000 条 → frame_count 2000（正例）；五个 moof 各 0x7FFFFFFF 条 = 10737418235 > Int32 → 不报（旧实现 Int32 累加回绕成 2147483643 冒充真值）；同轨 trun 声明 ≥ 2^31（0x80000000）也不按 0" {
  let r_ok = probe_bytes(fg_tmcd_frag_file(1000, moofs=2))
  match r_ok.tracks[0] {
    Timecode(tc) => {
      assert_eq(tc.frame_count, Some(2000))
      assert_eq((tc.timescale, tc.frame_duration), (Some(12800L), Some(512)))
    }
    _ => fail("应为时间码轨")
  }
  let r_big = probe_bytes(fg_tmcd_frag_file(0x7FFFFFFF, moofs=5))
  match r_big.tracks[0] {
    Timecode(tc) => assert_eq(tc.frame_count, None)
    _ => fail("应为时间码轨")
  }
  let r_hi = probe_bytes(fg_tmcd_frag_file(-2147483648, moofs=1))
  match r_hi.tracks[0] {
    Timecode(tc) => assert_eq(tc.frame_count, None)
    _ => fail("应为时间码轨")
  }
}

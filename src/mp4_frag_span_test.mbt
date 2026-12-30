///|
// mp4_frag_span_test.mbt — 黑盒（公开 probe）：分片 MP4 没有有效 mvhd 时长时的容器时长（呈现跨度）。
// 手排两轨分片文件（视频 12800 / 音频 44100），每条 traf = tfhd(default-base-is-moof) + tfdt + trun，
// 载荷按 data_offset 落在 mdat 体内。只核容器时长（Report.duration）；轨时长 / 码率 / 轨数照旧。
// 复用 trex_bitrate_test 的手排件与 probe_bytes。

///|
/// 一条 traf 的规格
struct FsTraf {
  id : Int32
  tfdt : Int64
  tfdt_ver : Int32
  default_dur : Int32
  durations : Array[Int32]
  size : Int32
  ct : Bool
  extra_trun : Bool
  resid : Bytes
  shift : Int32
  declared : Int32
  n : Int32
  // 结构缺口旋钮（缺省全关 = 原夹具）：trun 声明比实装多 trun_over 字节；trun2_trunc = 好 trun 后跟一条
  // 只剩 8 字节头（声明 16）的残缺 trun；tfhd_dup = 多一个同样的 tfhd；tfhd_short = 多一个只有 4 字节体的短 tfhd
  trun_over : Int32
  trun2_trunc : Bool
  tfhd_dup : Bool
  tfhd_short : Bool
}

///|
/// 一条 traf 的规格：`n` 是样本条数（用默认时长的片段必须给；显式时长片段缺省 = 条目数）
fn fs_traf(
  id : Int32,
  tfdt : Int64,
  default_dur : Int32,
  durations : Array[Int32],
  size~ : Int32 = 100,
  n~ : Int32 = -1,
  tfdt_ver~ : Int32 = 1,
  ct~ : Bool = false,
  extra_trun~ : Bool = false,
  resid~ : Bytes = b"",
  shift~ : Int32 = 0,
  declared~ : Int32 = -1,
  no_tfdt~ : Bool = false,
  trun_over~ : Int32 = 0,
  trun2_trunc~ : Bool = false,
  tfhd_dup~ : Bool = false,
  tfhd_short~ : Bool = false,
) -> FsTraf {
  {
    id,
    tfdt,
    tfdt_ver: if no_tfdt {
      -1
    } else {
      tfdt_ver
    },
    default_dur,
    durations,
    size,
    ct,
    extra_trun,
    resid,
    shift,
    declared,
    n,
    trun_over,
    trun2_trunc,
    tfhd_dup,
    tfhd_short,
  }
}

///|
/// 样本条数（声明值另算）
fn FsTraf::samples(self : FsTraf) -> Int32 {
  if self.n >= 0 {
    self.n
  } else {
    self.durations.length()
  }
}

///|
fn fs_be64(v : Int64) -> Bytes {
  let mut out = b""
  let mut k = 7
  while k >= 0 {
    out = out + Bytes::from_array([((v >> (k * 8)) & 0xFF).to_byte()])
    k = k - 1
  }
  out
}

///|
/// tfhd：default-base-is-moof（0x020000）+ 可选默认时长（0x8）+ 默认尺寸（0x10）
fn fs_tfhd(t : FsTraf) -> Bytes {
  let flags = 0x020010 + (if t.default_dur >= 0 { 0x8 } else { 0 })
  let mut body = be32(flags) + be32(t.id)
  if t.default_dur >= 0 {
    body = body + be32(t.default_dur)
  }
  box("tfhd", body + be32(t.size))
}

///|
fn fs_tfdt(t : FsTraf) -> Bytes {
  if t.tfdt_ver < 0 {
    return b""
  }
  let head = be32(t.tfdt_ver << 24)
  let base = if t.tfdt_ver == 1 {
    fs_be64(t.tfdt)
  } else {
    be32(t.tfdt.to_int())
  }
  box("tfdt", head + base)
}

///|
/// trun：data_offset(0x1) + 尺寸(0x200) + 可选显式时长(0x100) + 可选合成偏移(0x800)。
/// 声明条数 = declared（≥0 时）或实际条数；实装条目数 = min(声明, 实际)——声明多于实装就是「装不下的截断 trun」
fn fs_trun(t : FsTraf, data_offset : Int32, count~ : Int32 = -1) -> Bytes {
  let actual = if count >= 0 { count } else { t.samples() }
  let declared = if t.declared >= 0 { t.declared } else { actual }
  let written = if declared < actual { declared } else { actual }
  let explicit = t.durations.length() > 0 && count < 0
  let flags = 0x201 +
    (if explicit { 0x100 } else { 0 }) +
    (if t.ct { 0x800 } else { 0 })
  let body = be32(flags) + be32(declared) + be32(data_offset)
  let mut rows = b""
  let mut i = 0
  while i < written {
    if explicit {
      rows = rows + be32(t.deltas_at(i))
    }
    rows = rows + be32(t.size)
    if t.ct {
      rows = rows + be32(0)
    }
    i = i + 1
  }
  let whole = box("trun", body + rows)
  // 声明比实装多 trun_over 字节（字节不变，只改 size 字段；traf 自身 size 照实装算，于是子盒声明越过父尾）
  if t.trun_over > 0 {
    be32(whole.length() + t.trun_over) + whole[4:].to_owned()
  } else {
    whole
  }
}

///|
fn FsTraf::deltas_at(self : FsTraf, i : Int32) -> Int32 {
  if i < self.durations.length() {
    self.durations[i]
  } else {
    0
  }
}

///|
/// 一条 traf 的 trun 条数（载荷占位 = 条数 × 尺寸）
fn fs_count(t : FsTraf) -> Int64 {
  (if t.declared >= 0 { t.declared } else { t.samples() }).to_int64() +
  (if t.extra_trun { 1L } else { 0L })
}

///|
/// 组一条 traf（data_offset 已算好）
fn fs_traf_bytes(t : FsTraf, off : Int64) -> Bytes {
  let trun = fs_trun(t, (off + t.shift.to_int64()).to_int())
  let more = if t.extra_trun {
    fs_trun(t, (off + t.shift.to_int64()).to_int(), count=1)
  } else {
    b""
  }
  // 残缺 trun：只剩 8 字节盒头、声明 16（体一个字节都没有）
  let trunc = if t.trun2_trunc { be32(16) + b"trun" } else { b"" }
  // 短 tfhd：12 字节盒、体只有 4 字节 flags（没有 track_id）；重复 tfhd：好 tfhd 后再放一个一样的
  let short = if t.tfhd_short { box("tfhd", be32(0x020008)) } else { b"" }
  let dup = if t.tfhd_dup { fs_tfhd(t) } else { b"" }
  box(
    "traf",
    short + fs_tfhd(t) + dup + fs_tfdt(t) + trun + more + trunc + t.resid,
  )
}

///|
/// moof：mfhd(seq)（版本可配 / 可缺 / 可多一个）+ 各 traf；`traf_over` 只把最后一条 traf 的 size 字段
/// 加这么多（字节不变 → 声明越过 moof 尾）；`resid` 追加在 moof 体内最后（父尾残字节）；`pad_to` 用一个
/// free 盒把 moof 体补到这个长度（给读窗上限用）
fn fs_moof(
  seq : Int32,
  trafs : Array[FsTraf],
  offs : Array[Int64],
  mfhd_ver~ : Int32 = 0,
  mfhd_mode~ : Int32 = 0,
  traf_over~ : Int32 = 0,
  resid~ : Bytes = b"",
  pad_to~ : Int64 = 0L,
) -> Bytes {
  let mfhd = box("mfhd", be32(mfhd_ver << 24) + be32(seq))
  let head = if mfhd_mode == 1 {
    b""
  } else if mfhd_mode == 2 {
    mfhd + mfhd
  } else {
    mfhd
  }
  let mut body = head
  let mut i = 0
  while i < trafs.length() {
    let tb = fs_traf_bytes(trafs[i], offs[i])
    if i == trafs.length() - 1 && traf_over > 0 {
      body = body + be32(tb.length() + traf_over) + tb[4:].to_owned()
    } else {
      body = body + tb
    }
    i = i + 1
  }
  body = body + resid
  if pad_to > body.length().to_int64() + 8L {
    let pad = pad_to - body.length().to_int64() - 8L
    body = body + box("free", zeros(pad.to_int()))
  }
  box("moof", body)
}

///|
/// moov：mvhd(ts 1000, 时长可配) + 视频 12800 + 音频 44100 + mvex(trex)；可挂 elst / 初始采样 / trex 改动 / 多一条轨
fn fs_moov(
  mvhd_dur~ : Int32 = 0,
  elst~ : Bool = false,
  stts~ : Bool = false,
  trex_ids~ : Array[Int32] = [1, 2],
  extra_trak~ : Bytes = b"",
) -> Bytes {
  let video_extra = if elst {
    box(
      "edts",
      box("elst", zeros(4) + be32(1) + be32(1000) + be32(0) + be32(0x00010000)),
    )
  } else {
    b""
  }
  // 初始采样：音频轨 mdia 里多挂一个带 stts(1 条) + stsz(10) 的 minf/stbl
  let audio_stbl = if stts {
    box(
      "minf",
      box(
        "stbl",
        box("stts", zeros(4) + be32(1) + be32(10) + be32(512)) +
        box("stsz", zeros(4) + be32(0) + be32(10)),
      ),
    )
  } else {
    b""
  }
  let mut trexs = b""
  let mut i = 0
  while i < trex_ids.length() {
    trexs = trexs + trex(trex_ids[i], 0)
    i = i + 1
  }
  box(
    "moov",
    mvhd(1000, mvhd_dur) +
    box(
      "trak",
      tkhd(1) + box("mdia", mdhd(12800, 0) + hdlr("vide")) + video_extra,
    ) +
    box(
      "trak",
      tkhd(2) + box("mdia", mdhd(44100, 0) + hdlr("soun") + audio_stbl),
    ) +
    extra_trak +
    box("mvex", trexs),
  )
}

///|
/// 整文件：ftyp + moov + 各 moof + mdat；两遍：先量 moof 长度（data_offset 定宽），再算每条 trun 的载荷位置
fn fs_file(
  moov : Bytes,
  moofs_spec : Array[(Int32, Array[FsTraf], Int32, Int32)],
  tail~ : Bytes = b"",
  cut~ : Int32 = 0,
  mdat_over~ : Int32 = 0,
  mdat_largesize~ : Bool = false,
  mdat_size0~ : Bool = false,
  tail_box~ : Bytes = b"",
  last_traf_over~ : Int32 = 0,
  last_moof_resid~ : Bytes = b"",
  last_moof_pad_to~ : Int64 = 0L,
) -> Bytes {
  let n_moof = moofs_spec.length()
  // 最后一个 moof 的三个结构旋钮（声明越过尾 / 父尾残字节 / 补到读窗上限）
  fn moof_knobs(m : Int32) -> (Int32, Bytes, Int64) {
    if m == moofs_spec.length() - 1 {
      (last_traf_over, last_moof_resid, last_moof_pad_to)
    } else {
      (0, b"", 0L)
    }
  }

  // 第一遍：全部 data_offset = 0，量各 moof 长度（data_offset 定宽 4 字节，长度不随值变）
  let lens : Array[Int64] = []
  let mut m = 0
  while m < n_moof {
    let (seq, trafs, ver, mode) = moofs_spec[m]
    let (t_over, resid, pad_to) = moof_knobs(m)
    let zero_offs : Array[Int64] = []
    let mut i = 0
    while i < trafs.length() {
      zero_offs.push(0L)
      i = i + 1
    }
    lens.push(
      fs_moof(
        seq,
        trafs,
        zero_offs,
        mfhd_ver=ver,
        mfhd_mode=mode,
        traf_over=t_over,
        resid~,
        pad_to~,
      )
      .length()
      .to_int64(),
    )
    m = m + 1
  }
  // 各 moof 起点、mdat 体起点（largesize 的 16 字节头也算进去）
  let mdat_head = if mdat_largesize { 16L } else { 8L }
  let moof_start : Array[Int64] = []
  let mut pos = ftyp().length().to_int64() + moov.length().to_int64()
  m = 0
  while m < n_moof {
    moof_start.push(pos)
    pos = pos + lens[m]
    m = m + 1
  }
  let mdat_body = pos + mdat_head
  // 第二遍：按文件顺序给每条 traf 的 trun 分配载荷位置，拼出真 data_offset
  let mut out = ftyp() + moov
  let mut cursor = 0L
  m = 0
  while m < n_moof {
    let (seq, trafs, ver, mode) = moofs_spec[m]
    let (t_over, resid, pad_to) = moof_knobs(m)
    let offs : Array[Int64] = []
    let mut i = 0
    while i < trafs.length() {
      offs.push(mdat_body - moof_start[m] + cursor)
      cursor = cursor + fs_count(trafs[i]) * trafs[i].size.to_int64()
      i = i + 1
    }
    out = out +
      fs_moof(
        seq,
        trafs,
        offs,
        mfhd_ver=ver,
        mfhd_mode=mode,
        traf_over=t_over,
        resid~,
        pad_to~,
      )
    m = m + 1
  }
  // mdat：普通 32 位头（声明可加 mdat_over 字节）/ 64 位扩展头（声明也可加）/ size=0（到文件尾）
  let payload = zeros(cursor.to_int())
  let mdat = if mdat_largesize {
    let total = 16 + payload.length() + mdat_over.to_int()
    be32(1) + b"mdat" + fs_be64(total.to_int64()) + payload
  } else if mdat_size0 {
    be32(0) + b"mdat" + payload
  } else if mdat_over > 0 {
    be32(8 + payload.length() + mdat_over.to_int()) + b"mdat" + payload
  } else {
    box("mdat", payload)
  }
  out = out + mdat + tail_box + tail
  if cut > 0 {
    out[0:out.length() - cut].to_owned()
  } else {
    out
  }
}

///|
/// 正例规格：视频 [811,512,512]→1835 再默认 512×2 → 2859；音频默认 1024×4 → 4096 再 [88] → 4184
fn fs_positive() -> Array[(Int32, Array[FsTraf], Int32, Int32)] {
  [
    (
      1,
      [
        fs_traf(1, 0L, 512, [811, 512, 512]),
        fs_traf(2, 0L, 1024, [], size=256, n=4),
      ],
      0,
      0,
    ),
    (
      2,
      [fs_traf(1, 1835L, 512, [], n=2), fs_traf(2, 4096L, 1024, [88], size=256)],
      0,
      0,
    ),
  ]
}

///|
fn fs_v(r : @moodiainfo.Report) -> @moodiainfo.Duration? raise {
  match r.tracks[0] {
    @moodiainfo.Track::Video(v) => v.duration
    _ => fail("应为视频轨")
  }
}

///|
fn fs_a(r : @moodiainfo.Report) -> @moodiainfo.Duration? raise {
  match r.tracks[1] {
    @moodiainfo.Track::Audio(a) => a.duration
    _ => fail("应为音频轨")
  }
}

///|
async test "fs1）正例：mvhd 时长 0、两轨分片各有 tfdt 链 → 容器时长 = 最晚呈现终点 2859/12800（视频胜出，不取整到影片时间基）；轨时长 / 码率 / 轨数不变" {
  let f = fs_file(fs_moov(), fs_positive())
  let r = probe_bytes(f)
  assert_eq(r.tracks.length(), 2)
  assert_eq(
    r.duration,
    dur(2859, 12800),
    msg="容器时长应为视频轨最晚终点 2859/12800",
  )
  assert_eq(
    fs_v(r),
    dur(2859, 12800),
    msg="视频轨时长照旧（分片时长之和）",
  )
  assert_eq(fs_a(r), dur(4184, 44100), msg="音频轨时长照旧")
  // 总码率口径不变：容器时长按 mvhd（空）→ 退到最长轨源时长（视频 2859/12800）算，向零截断；
  // 不拿新推导的容器时长去算（码率计算依据不改）
  let expect_bitrate = f.length().to_int64() * 8L * 12800L / 2859L
  assert_eq(
    r.bitrate,
    Some(expect_bitrate),
    msg="总码率仍按最长轨退路算，与改前同",
  )
}

///|
async test "fs2）音频更晚时胜出、保留音频时间基：音频显式 1024×90 → 92160 再 [88] → 92248/44100" {
  let ninety : Array[Int32] = []
  let mut i = 0
  while i < 90 {
    ninety.push(1024)
    i = i + 1
  }
  let spec = [
    (
      1,
      [
        fs_traf(1, 0L, 512, [811, 512, 512]),
        fs_traf(2, 0L, 1024, ninety, size=256),
      ],
      0,
      0,
    ),
    (
      2,
      [
        fs_traf(1, 1835L, 512, [], n=2),
        fs_traf(2, 92160L, 1024, [88], size=256),
      ],
      0,
      0,
    ),
  ]
  let r = probe_bytes(fs_file(fs_moov(), spec))
  assert_eq(r.duration, dur(92248, 44100), msg="音频更晚 → 92248/44100")
  assert_eq(fs_v(r), dur(2859, 12800))
}

///|
async test "fs3）有效 mvhd 优先：mvhd 时长 2000/1000 → 容器时长照 mvhd，不进跨度推导（分片照旧）" {
  let r = probe_bytes(fs_file(fs_moov(mvhd_dur=2000), fs_positive()))
  assert_eq(r.duration, dur(2000, 1000), msg="mvhd 有效时长优先")
  assert_eq(fs_v(r), dur(2859, 12800))
}

///|
async test "fs4）tfdt 链与合成偏移：视频第二段 tfdt≠1835 → None；第二段不带 tfdt → None；trun 带合成时间偏移 → None；tfdt 版本 0（4 字节）且链连续 → 照给" {
  let dis = [
    (
      1,
      [
        fs_traf(1, 0L, 512, [811, 512, 512]),
        fs_traf(2, 0L, 1024, [], size=256, n=4),
      ],
      0,
      0,
    ),
    (
      2,
      [fs_traf(1, 1834L, 512, [], n=2), fs_traf(2, 4096L, 1024, [88], size=256)],
      0,
      0,
    ),
  ]
  assert_eq(
    probe_bytes(fs_file(fs_moov(), dis)).duration,
    None,
    msg="tfdt 断链",
  )
  let notfdt = [
    (
      1,
      [
        fs_traf(1, 0L, 512, [811, 512, 512]),
        fs_traf(2, 0L, 1024, [], size=256, n=4),
      ],
      0,
      0,
    ),
    (
      2,
      [
        fs_traf(1, 1835L, 512, [], n=2, no_tfdt=true),
        fs_traf(2, 4096L, 1024, [88], size=256),
      ],
      0,
      0,
    ),
  ]
  assert_eq(
    probe_bytes(fs_file(fs_moov(), notfdt)).duration,
    None,
    msg="缺 tfdt",
  )
  let ct = [
    (
      1,
      [
        fs_traf(1, 0L, 512, [811, 512, 512], ct=true),
        fs_traf(2, 0L, 1024, [], size=256, n=4),
      ],
      0,
      0,
    ),
    (
      2,
      [fs_traf(1, 1835L, 512, [], n=2), fs_traf(2, 4096L, 1024, [88], size=256)],
      0,
      0,
    ),
  ]
  assert_eq(
    probe_bytes(fs_file(fs_moov(), ct)).duration,
    None,
    msg="合成时间偏移不解析",
  )
  let v0 = [
    (
      1,
      [
        fs_traf(1, 0L, 512, [811, 512, 512], tfdt_ver=0),
        fs_traf(2, 0L, 1024, [], size=256, n=4, tfdt_ver=0),
      ],
      0,
      0,
    ),
    (
      2,
      [
        fs_traf(1, 1835L, 512, [], n=2, tfdt_ver=0),
        fs_traf(2, 4096L, 1024, [88], size=256, tfdt_ver=0),
      ],
      0,
      0,
    ),
  ]
  assert_eq(
    probe_bytes(fs_file(fs_moov(), v0)).duration,
    dur(2859, 12800),
    msg="tfdt v0 链连续照给",
  )
  let first = [
    (
      1,
      [
        fs_traf(1, 100L, 512, [811, 512, 512]),
        fs_traf(2, 0L, 1024, [], size=256, n=4),
      ],
      0,
      0,
    ),
    (
      2,
      [fs_traf(1, 1935L, 512, [], n=2), fs_traf(2, 4096L, 1024, [88], size=256)],
      0,
      0,
    ),
  ]
  assert_eq(
    probe_bytes(fs_file(fs_moov(), first)).duration,
    None,
    msg="首段 tfdt ≠ 0",
  )
}

///|
async test "fs5）mfhd：第二段序号 3（应 2）→ None；版本 1 → None；缺 mfhd → None；两个 mfhd → None" {
  let bad_seq = [
    (
      1,
      [
        fs_traf(1, 0L, 512, [811, 512, 512]),
        fs_traf(2, 0L, 1024, [], size=256, n=4),
      ],
      0,
      0,
    ),
    (
      3,
      [fs_traf(1, 1835L, 512, [], n=2), fs_traf(2, 4096L, 1024, [88], size=256)],
      0,
      0,
    ),
  ]
  assert_eq(
    probe_bytes(fs_file(fs_moov(), bad_seq)).duration,
    None,
    msg="mfhd 序号断",
  )
  let ver1 = [
    (
      1,
      [
        fs_traf(1, 0L, 512, [811, 512, 512]),
        fs_traf(2, 0L, 1024, [], size=256, n=4),
      ],
      0,
      0,
    ),
    (
      2,
      [fs_traf(1, 1835L, 512, [], n=2), fs_traf(2, 4096L, 1024, [88], size=256)],
      1,
      0,
    ),
  ]
  assert_eq(
    probe_bytes(fs_file(fs_moov(), ver1)).duration,
    None,
    msg="mfhd 版本 1",
  )
  let nomfhd = [
    (
      1,
      [
        fs_traf(1, 0L, 512, [811, 512, 512]),
        fs_traf(2, 0L, 1024, [], size=256, n=4),
      ],
      0,
      0,
    ),
    (
      2,
      [fs_traf(1, 1835L, 512, [], n=2), fs_traf(2, 4096L, 1024, [88], size=256)],
      0,
      1,
    ),
  ]
  assert_eq(
    probe_bytes(fs_file(fs_moov(), nomfhd)).duration,
    None,
    msg="缺 mfhd",
  )
  let two = [
    (
      1,
      [
        fs_traf(1, 0L, 512, [811, 512, 512]),
        fs_traf(2, 0L, 1024, [], size=256, n=4),
      ],
      0,
      0,
    ),
    (
      2,
      [fs_traf(1, 1835L, 512, [], n=2), fs_traf(2, 4096L, 1024, [88], size=256)],
      0,
      2,
    ),
  ]
  assert_eq(
    probe_bytes(fs_file(fs_moov(), two)).duration,
    None,
    msg="两个 mfhd",
  )
}

///|
async test "fs6）结构坏：同 traf 多条 trun → None；traf 末尾 3 字节残尾 → None；trun 声明 5 条只装 3 条 → None；顶层尾部 1 字节残尾 / 8 字节坏盒 → None；截掉 mdat 末 1 字节（声明超文件）→ None" {
  let multi = [
    (
      1,
      [
        fs_traf(1, 0L, 512, [811, 512, 512], extra_trun=true),
        fs_traf(2, 0L, 1024, [], size=256, n=4),
      ],
      0,
      0,
    ),
    (
      2,
      [fs_traf(1, 1835L, 512, [], n=2), fs_traf(2, 4096L, 1024, [88], size=256)],
      0,
      0,
    ),
  ]
  assert_eq(
    probe_bytes(fs_file(fs_moov(), multi)).duration,
    None,
    msg="多 trun",
  )
  let resid = [
    (
      1,
      [
        fs_traf(1, 0L, 512, [811, 512, 512], resid=b"\x00\x00\x00"),
        fs_traf(2, 0L, 1024, [], size=256, n=4),
      ],
      0,
      0,
    ),
    (
      2,
      [fs_traf(1, 1835L, 512, [], n=2), fs_traf(2, 4096L, 1024, [88], size=256)],
      0,
      0,
    ),
  ]
  assert_eq(
    probe_bytes(fs_file(fs_moov(), resid)).duration,
    None,
    msg="traf 残尾",
  )
  let decl = [
    (
      1,
      [
        fs_traf(1, 0L, 512, [811, 512, 512]),
        fs_traf(2, 0L, 1024, [], size=256, n=4, declared=5),
      ],
      0,
      0,
    ),
    (
      2,
      [fs_traf(1, 1835L, 512, [], n=2), fs_traf(2, 4096L, 1024, [88], size=256)],
      0,
      0,
    ),
  ]
  assert_eq(
    probe_bytes(fs_file(fs_moov(), decl)).duration,
    None,
    msg="声明多于实装",
  )
  let base = fs_positive()
  assert_eq(
    probe_bytes(fs_file(fs_moov(), base, tail=b"\x00")).duration,
    None,
    msg="顶层 1 字节残尾",
  )
  assert_eq(
    probe_bytes(fs_file(fs_moov(), base, tail=b"\x00\x00\x00\x08moof")).duration,
    None,
    msg="顶层坏盒",
  )
  assert_eq(
    probe_bytes(fs_file(fs_moov(), base, cut=1)).duration,
    None,
    msg="mdat 截短",
  )
}

///|
async test "fs7）载荷：第二条 traf 的 data_offset 退 8（压进 mdat 头）→ None；两轨同一段载荷（重叠）→ None" {
  let into_hdr = [
    (
      1,
      [
        fs_traf(1, 0L, 512, [811, 512, 512]),
        fs_traf(2, 0L, 1024, [], size=256, n=4, shift=-8),
      ],
      0,
      0,
    ),
    (
      2,
      [fs_traf(1, 1835L, 512, [], n=2), fs_traf(2, 4096L, 1024, [88], size=256)],
      0,
      0,
    ),
  ]
  assert_eq(
    probe_bytes(fs_file(fs_moov(), into_hdr)).duration,
    None,
    msg="载荷起点在 mdat 头",
  )
  let overlap = [
    (
      1,
      [
        fs_traf(1, 0L, 512, [811, 512, 512]),
        fs_traf(2, 0L, 1024, [], size=256, n=4, shift=-1515),
      ],
      0,
      0,
    ),
    (
      2,
      [fs_traf(1, 1835L, 512, [], n=2), fs_traf(2, 4096L, 1024, [88], size=256)],
      0,
      0,
    ),
  ]
  assert_eq(
    probe_bytes(fs_file(fs_moov(), overlap)).duration,
    None,
    msg="两轨载荷重叠",
  )
}

///|
async test "fs8）轨表 / trex：视频轨带 elst → None；音频轨带初始采样（stts 1 条、stsz 10）→ None；trex 缺音频 → None；trex 多出未知轨 3 → None；轨表重复视频轨 → None；分片里出现未知轨 3 → None；同 moof 同轨两条 traf → None" {
  let base = fs_positive()
  assert_eq(
    probe_bytes(fs_file(fs_moov(elst=true), base)).duration,
    None,
    msg="elst",
  )
  assert_eq(
    probe_bytes(fs_file(fs_moov(stts=true), base)).duration,
    None,
    msg="初始采样",
  )
  assert_eq(
    probe_bytes(fs_file(fs_moov(trex_ids=[1]), base)).duration,
    None,
    msg="trex 缺轨",
  )
  assert_eq(
    probe_bytes(fs_file(fs_moov(trex_ids=[1, 2, 3]), base)).duration,
    None,
    msg="trex 未知轨",
  )
  assert_eq(
    probe_bytes(fs_file(fs_moov(trex_ids=[1, 1, 2]), base)).duration,
    None,
    msg="trex 重复",
  )
  let dup_trak = fs_file(
    fs_moov(
      extra_trak=box(
        "trak",
        tkhd(1) + box("mdia", mdhd(12800, 0) + hdlr("vide")),
      ),
    ),
    base,
  )
  assert_eq(probe_bytes(dup_trak).duration, None, msg="轨表重复")
  let unknown = [
    (
      1,
      [
        fs_traf(1, 0L, 512, [811, 512, 512]),
        fs_traf(2, 0L, 1024, [], size=256, n=4),
        fs_traf(3, 0L, 512, [], size=100, n=1),
      ],
      0,
      0,
    ),
    (
      2,
      [fs_traf(1, 1835L, 512, [], n=2), fs_traf(2, 4096L, 1024, [88], size=256)],
      0,
      0,
    ),
  ]
  assert_eq(
    probe_bytes(fs_file(fs_moov(), unknown)).duration,
    None,
    msg="分片未知轨",
  )
  let same_twice = [
    (
      1,
      [
        fs_traf(1, 0L, 512, [811, 512, 512]),
        fs_traf(1, 0L, 512, [], size=100, n=1),
        fs_traf(2, 0L, 1024, [], size=256, n=4),
      ],
      0,
      0,
    ),
    (
      2,
      [fs_traf(1, 1835L, 512, [], n=2), fs_traf(2, 4096L, 1024, [88], size=256)],
      0,
      0,
    ),
  ]
  assert_eq(
    probe_bytes(fs_file(fs_moov(), same_twice)).duration,
    None,
    msg="同 moof 同轨两条",
  )
}

///|
async test "fs9）时长来源与计数：零样本片段（trun 0 条）→ None；tfhd 不带默认时长且无显式时长 → None；首段 tfdt 2^62（非零 → 链规则先拦，不证终点上限；终点界值见 fs9b/fs9c）→ None；只有 moov + mdat 没有分片 → None" {
  let zero = [
    (
      1,
      [
        fs_traf(1, 0L, 512, [811, 512, 512]),
        fs_traf(2, 0L, 1024, [], size=256, n=4, declared=0),
      ],
      0,
      0,
    ),
    (
      2,
      [fs_traf(1, 1835L, 512, [], n=2), fs_traf(2, 4096L, 1024, [88], size=256)],
      0,
      0,
    ),
  ]
  assert_eq(
    probe_bytes(fs_file(fs_moov(), zero)).duration,
    None,
    msg="零样本片段",
  )
  let nodefault = [
    (
      1,
      [
        fs_traf(1, 0L, -1, [811, 512, 512]),
        fs_traf(2, 0L, -1, [1024, 1024, 1024, 1024], size=256),
      ],
      0,
      0,
    ),
    (
      2,
      [fs_traf(1, 1835L, -1, [512, 512]), fs_traf(2, 4096L, -1, [88], size=256)],
      0,
      0,
    ),
  ]
  // 无默认时长但每条都显式 → 仍可给（来源齐全）
  assert_eq(
    probe_bytes(fs_file(fs_moov(), nodefault)).duration,
    dur(2859, 12800),
    msg="全显式时长照给",
  )
  let mixed = [
    (
      1,
      [
        fs_traf(1, 0L, -1, [811, 512, 512]),
        fs_traf(2, 0L, -1, [], size=256, n=4),
      ],
      0,
      0,
    ),
    (
      2,
      [fs_traf(1, 1835L, 512, [], n=2), fs_traf(2, 4096L, 1024, [88], size=256)],
      0,
      0,
    ),
  ]
  assert_eq(
    probe_bytes(fs_file(fs_moov(), mixed)).duration,
    None,
    msg="无默认又无显式 → 留空",
  )
  let huge = [
    (
      1,
      [
        fs_traf(1, 4611686018427387904L, 512, [811, 512, 512]),
        fs_traf(2, 0L, 1024, [], size=256, n=4),
      ],
      0,
      0,
    ),
    (
      2,
      [
        fs_traf(1, 4611686018427389739L, 512, [], n=2),
        fs_traf(2, 4096L, 1024, [88], size=256),
      ],
      0,
      0,
    ),
  ]
  assert_eq(
    probe_bytes(fs_file(fs_moov(), huge)).duration,
    None,
    msg="首段 tfdt 非 0 → 链规则拦下留空（此例不证终点上限）",
  )
  assert_eq(
    probe_bytes(ftyp() + fs_moov() + box("mdat", zeros(16))).duration,
    None,
    msg="无分片",
  )
}

///|
/// 终点界值对照的规格：两轨各一段、首段 tfdt 都是 0；视频显式时长由调用方给（只差这一项），音轨默认 1024×4
fn fs9_spec(
  video_durations : Array[Int32],
) -> Array[(Int32, Array[FsTraf], Int32, Int32)] {
  [
    (
      1,
      [
        fs_traf(1, 0L, -1, video_durations),
        fs_traf(2, 0L, 1024, [], size=256, n=4),
      ],
      0,
      0,
    ),
  ]
}

///|
/// 读 4 字节大端无符号整数（只给下面的字段核验用）
fn fs9_u32(f : Bytes, at : Int32) -> Int64 {
  (f[at].to_int64() << 24) |
  (f[at + 1].to_int64() << 16) |
  (f[at + 2].to_int64() << 8) |
  f[at + 3].to_int64()
}

///|
/// 定位首个 trun 的第二条目 duration 字段：先核边界与结构——类型字段位置 t ≥ 4、盒长 = 8 头 + 4 版本 / flags +
/// 4 条数 + 4 data_offset + 2 × (duration 4 + size 4) = 36、盒尾 ≤ 件长、版本 / flags = 0x0301、条数 2——再返回字段起点 t + 24
fn fs9_second_duration_at(f : Bytes, tag : String) -> Int32 raise {
  let t = fs_find_box(f, "trun", 0)
  assert_true(
    t >= 4,
    msg=tag + " 应找到首个 trun；实得 " + t.to_string(),
  )
  let expect_size = 8L + 4L + 4L + 4L + 2L * (4L + 4L)
  let size = fs9_u32(f, t - 4)
  assert_eq(
    size,
    expect_size,
    msg=tag +
      " trun 盒长应 " +
      expect_size.to_string() +
      "；实得 " +
      size.to_string(),
  )
  assert_true(
    t - 4 + size.to_int() <= f.length(),
    msg=tag + " trun 盒应整段在件内",
  )
  assert_eq(
    fs9_u32(f, t + 4),
    0x0301L,
    msg=tag +
      " trun 版本 / flags 应 0x0301；实得 " +
      fs9_u32(f, t + 4).to_string(),
  )
  assert_eq(
    fs9_u32(f, t + 8),
    2L,
    msg=tag + " trun 条数应 2；实得 " + fs9_u32(f, t + 8).to_string(),
  )
  let field = t + 24
  assert_true(
    field + 4 <= t - 4 + size.to_int(),
    msg=tag + " 第二条目 duration 字段应整段在盒内",
  )
  field
}

///|
async test "fs9b）终点界值（恰上限）：首段 tfdt 0、视频显式 [2^30, 2^30−1] → 和 = 2147483647 = 2^31−1 → 容器时长 2147483647/12800、视频轨同、音轨 4096/44100、两轨" {
  let half : Int64 = 1073741824L
  let sum = half + (half - 1L)
  assert_eq(
    sum,
    2147483647L,
    msg="独立算术：2^30 + (2^30 − 1) = 2^31 − 1",
  )
  let f = fs_file(fs_moov(), fs9_spec([1073741824, 1073741823]))
  let r = probe_bytes(f)
  println(
    "ET FS fs9b tracks=" +
    r.tracks.length().to_string() +
    " dur=" +
    r.duration
    .map(fn(d) { d.units.to_string() + "/" + d.timescale.to_string() })
    .unwrap_or("none") +
    " v=" +
    fs_v(r)
    .map(fn(d) { d.units.to_string() + "/" + d.timescale.to_string() })
    .unwrap_or("none") +
    " a=" +
    fs_a(r)
    .map(fn(d) { d.units.to_string() + "/" + d.timescale.to_string() })
    .unwrap_or("none"),
  )
  assert_eq(r.tracks.length(), 2, msg="两轨")
  assert_eq(
    r.duration,
    dur(2147483647, 12800),
    msg="终点恰为上限 → 照给",
  )
  assert_eq(
    fs_v(r),
    dur(2147483647, 12800),
    msg="视频轨时长 = 显式之和",
  )
  assert_eq(fs_a(r), dur(4096, 44100), msg="音轨照常")
}

///|
async test "fs9c）终点界值（超 1）：视频显式 [2^30, 2^30] → 和 = 2147483648 = 2^31 → 容器时长 None（保守）；视频轨 2147483648/12800 仍可读、音轨 4096/44100、两轨；与 fs9b 输入只差 4 字节" {
  let half : Int64 = 1073741824L
  assert_eq(half + half, 2147483648L, msg="独立算术：2^30 + 2^30 = 2^31")
  let fb = fs_file(fs_moov(), fs9_spec([1073741824, 1073741823]))
  let fc = fs_file(fs_moov(), fs9_spec([1073741824, 1073741824]))
  assert_eq(fb.length(), fc.length(), msg="两件总长应相等")
  let pb = fs9_second_duration_at(fb, "fb")
  let pc = fs9_second_duration_at(fc, "fc")
  assert_eq(pb, pc, msg="两件首个 trun 应同处")
  let vb = fs9_u32(fb, pb)
  let vc = fs9_u32(fc, pc)
  println(
    "ET FS fs9c file_len=" +
    fb.length().to_string() +
    " trun_type_at=" +
    fs_find_box(fb, "trun", 0).to_string() +
    " field_at=" +
    pb.to_string() +
    " fb_field=" +
    vb.to_string() +
    " fc_field=" +
    vc.to_string(),
  )
  assert_eq(
    vb,
    0x3FFFFFFFL,
    msg="fs9b 件第二 duration 应 0x3FFFFFFF（2^30 − 1）",
  )
  assert_eq(
    vc,
    0x40000000L,
    msg="fs9c 件第二 duration 应 0x40000000（2^30）",
  )
  assert_true(fb[0:pb] == fc[0:pc], msg="字段之前切片应完全相同")
  assert_true(
    fb[pb + 4:] == fc[pc + 4:],
    msg="字段之后切片应完全相同",
  )
  let r = probe_bytes(fc)
  println(
    "ET FS fs9c tracks=" +
    r.tracks.length().to_string() +
    " dur=" +
    r.duration
    .map(fn(d) { d.units.to_string() + "/" + d.timescale.to_string() })
    .unwrap_or("none") +
    " v=" +
    fs_v(r)
    .map(fn(d) { d.units.to_string() + "/" + d.timescale.to_string() })
    .unwrap_or("none") +
    " a=" +
    fs_a(r)
    .map(fn(d) { d.units.to_string() + "/" + d.timescale.to_string() })
    .unwrap_or("none"),
  )
  assert_eq(r.tracks.length(), 2, msg="两轨")
  assert_eq(r.duration, None, msg="终点超上限 1 → 留空")
  assert_eq(fs_v(r), dur(2147483648, 12800), msg="视频轨时长仍可读")
  assert_eq(fs_a(r), dur(4096, 44100), msg="音轨不变")
}

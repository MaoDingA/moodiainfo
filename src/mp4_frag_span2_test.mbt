///|
// mp4_frag_span2_test.mbt — 黑盒（公开 probe）：分片呈现跨度退路的第二批——顶层 / 子盒「声明越过尾」的坐标、
// 结构残缺（残缺 trun / 重复或短 tfhd / 父尾残字节）、moof 读窗恰限 / 超 1、短读、Io 原样中止、请求序列留档。
// 全部自造小内存件（moof 读窗上限那条是一个 1 MiB 的 free 盒，仍是内存件）；字节构造用下方 zfs_* 手排件（见说明）。
// 口径：只对「缺总时长时的退路」收紧——任一证据不足 → 容器时长 None；轨时长 / 码率 / 轨数照旧。

///|
// zfs_*：分片 MP4 时长退路系列测试共用的手排件构造函数（规格结构体 ZfsTraf；traf / moof / moov / 整文件的字节拼装；取视频 / 音频轨时长），
// 与 mp4_frag_span_test 里的 fs_* 同源。本包已有同名但签名不同的 fs_* 辅助函数，故统一加 zfs_ 前缀放在本文件，
// 供本文件与 mp4_frag_span3_test 使用；只构造字节、不含断言。
struct ZfsTraf {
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
fn zfs_traf(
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
) -> ZfsTraf {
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
fn ZfsTraf::samples(self : ZfsTraf) -> Int32 {
  if self.n >= 0 {
    self.n
  } else {
    self.durations.length()
  }
}

///|
fn zfs_be64(v : Int64) -> Bytes {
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
fn zfs_tfhd(t : ZfsTraf) -> Bytes {
  let flags = 0x020010 + (if t.default_dur >= 0 { 0x8 } else { 0 })
  let mut body = be32(flags) + be32(t.id)
  if t.default_dur >= 0 {
    body = body + be32(t.default_dur)
  }
  box("tfhd", body + be32(t.size))
}

///|
fn zfs_tfdt(t : ZfsTraf) -> Bytes {
  if t.tfdt_ver < 0 {
    return b""
  }
  let head = be32(t.tfdt_ver << 24)
  let base = if t.tfdt_ver == 1 {
    zfs_be64(t.tfdt)
  } else {
    be32(t.tfdt.to_int())
  }
  box("tfdt", head + base)
}

///|
/// trun：data_offset(0x1) + 尺寸(0x200) + 可选显式时长(0x100) + 可选合成偏移(0x800)。
/// 声明条数 = declared（≥0 时）或实际条数；实装条目数 = min(声明, 实际)——声明多于实装就是「装不下的截断 trun」
fn zfs_trun(t : ZfsTraf, data_offset : Int32, count~ : Int32 = -1) -> Bytes {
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
fn ZfsTraf::deltas_at(self : ZfsTraf, i : Int32) -> Int32 {
  if i < self.durations.length() {
    self.durations[i]
  } else {
    0
  }
}

///|
/// 一条 traf 的 trun 条数（载荷占位 = 条数 × 尺寸）
fn zfs_count(t : ZfsTraf) -> Int64 {
  (if t.declared >= 0 { t.declared } else { t.samples() }).to_int64() +
  (if t.extra_trun { 1L } else { 0L })
}

///|
/// 组一条 traf（data_offset 已算好）
fn zfs_traf_bytes(t : ZfsTraf, off : Int64) -> Bytes {
  let trun = zfs_trun(t, (off + t.shift.to_int64()).to_int())
  let more = if t.extra_trun {
    zfs_trun(t, (off + t.shift.to_int64()).to_int(), count=1)
  } else {
    b""
  }
  // 残缺 trun：只剩 8 字节盒头、声明 16（体一个字节都没有）
  let trunc = if t.trun2_trunc { be32(16) + b"trun" } else { b"" }
  // 短 tfhd：12 字节盒、体只有 4 字节 flags（没有 track_id）；重复 tfhd：好 tfhd 后再放一个一样的
  let short = if t.tfhd_short { box("tfhd", be32(0x020008)) } else { b"" }
  let dup = if t.tfhd_dup { zfs_tfhd(t) } else { b"" }
  box(
    "traf",
    short + zfs_tfhd(t) + dup + zfs_tfdt(t) + trun + more + trunc + t.resid,
  )
}

///|
/// moof：mfhd(seq)（版本可配 / 可缺 / 可多一个）+ 各 traf；`traf_over` 只把最后一条 traf 的 size 字段
/// 加这么多（字节不变 → 声明越过 moof 尾）；`resid` 追加在 moof 体内最后（父尾残字节）；`pad_to` 用一个
/// free 盒把 moof 体补到这个长度（给读窗上限用）
fn zfs_moof(
  seq : Int32,
  trafs : Array[ZfsTraf],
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
    let tb = zfs_traf_bytes(trafs[i], offs[i])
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
fn zfs_moov(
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
fn zfs_file(
  moov : Bytes,
  moofs_spec : Array[(Int32, Array[ZfsTraf], Int32, Int32)],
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
      zfs_moof(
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
      cursor = cursor + zfs_count(trafs[i]) * trafs[i].size.to_int64()
      i = i + 1
    }
    out = out +
      zfs_moof(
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
    be32(1) + b"mdat" + zfs_be64(total.to_int64()) + payload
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
fn zfs_v(r : @moodiainfo.Report) -> @moodiainfo.Duration? raise {
  match r.tracks[0] {
    @moodiainfo.Track::Video(v) => v.duration
    _ => fail("应为视频轨")
  }
}

///|
fn zfs_a(r : @moodiainfo.Report) -> @moodiainfo.Duration? raise {
  match r.tracks[1] {
    @moodiainfo.Track::Audio(a) => a.duration
    _ => fail("应为音频轨")
  }
}

///|

///|
/// 在 `data` 里找第 `nth`（0 起）个 `typ` 盒的类型字段偏移（盒起点 = 结果 − 4）；找不到 → −1
fn fs_find_box(data : Bytes, typ : String, nth : Int32) -> Int32 {
  let want = str_bytes(typ)
  let mut found = 0
  let mut i = 0
  let limit = data.length() - 4
  while i <= limit {
    let mut same = true
    let mut k = 0
    while k < 4 {
      if data[i + k].to_int() != want[k].to_int() {
        same = false
      }
      k = k + 1
    }
    if same {
      if found == nth {
        return i
      }
      found = found + 1
    }
    i = i + 1
  }
  -1
}

///|
/// 一段规格：两个 moof，各带视频 + 音频两条 traf（规格同 mp4_frag_span_test 的正例）
fn fs_two() -> Array[(Int32, Array[ZfsTraf], Int32, Int32)] {
  [
    (
      1,
      [
        zfs_traf(1, 0L, 512, [811, 512, 512]),
        zfs_traf(2, 0L, 1024, [], size=256, n=4),
      ],
      0,
      0,
    ),
    (
      2,
      [
        zfs_traf(1, 1835L, 512, [], n=2),
        zfs_traf(2, 4096L, 1024, [88], size=256),
      ],
      0,
      0,
    ),
  ]
}

///|
/// 把一组规格里第 m 个 moof 的第 i 条 traf 换掉
fn fs_with(
  moofs : Array[(Int32, Array[ZfsTraf], Int32, Int32)],
  m : Int32,
  i : Int32,
  t : ZfsTraf,
) -> Array[(Int32, Array[ZfsTraf], Int32, Int32)] {
  let (seq, trafs, ver, mode) = moofs[m]
  let copy : Array[ZfsTraf] = []
  let mut k = 0
  while k < trafs.length() {
    copy.push(if k == i { t } else { trafs[k] })
    k = k + 1
  }
  let out : Array[(Int32, Array[ZfsTraf], Int32, Int32)] = []
  let mut j = 0
  while j < moofs.length() {
    if j == m {
      out.push((seq, copy, ver, mode))
    } else {
      out.push(moofs[j])
    }
    j = j + 1
  }
  out
}

///|
async test "fs10）mdat 声明越过文件尾：载荷完整、只把盒声明 +1（仍小于全文件）→ None；+100 → None；64 位扩展头 +1 → None；扩展头恰好到尾 → 2859/12800；size=0（到文件尾）→ 照给" {
  let base = fs_two()
  assert_eq(
    probe_bytes(zfs_file(zfs_moov(), base, mdat_over=1)).duration,
    None,
    msg="mdat 声明 +1 越尾",
  )
  assert_eq(
    probe_bytes(zfs_file(zfs_moov(), base, mdat_over=100)).duration,
    None,
    msg="mdat 声明 +100 越尾",
  )
  assert_eq(
    probe_bytes(zfs_file(zfs_moov(), base, mdat_largesize=true, mdat_over=1)).duration,
    None,
    msg="扩展头 +1 越尾",
  )
  assert_eq(
    probe_bytes(zfs_file(zfs_moov(), base, mdat_largesize=true)).duration,
    dur(2859, 12800),
    msg="扩展头恰好到尾照给",
  )
  assert_eq(
    probe_bytes(zfs_file(zfs_moov(), base, mdat_size0=true)).duration,
    dur(2859, 12800),
    msg="size=0 到文件尾照给",
  )
}

///|
async test "fs11）尾部空闲盒：恰好的 16 字节 free 盒 → 照给；声明 17（多 1 字节，实装 16）→ None；声明 9（少报，剩 7 字节残尾）→ None" {
  let base = fs_two()
  assert_eq(
    probe_bytes(zfs_file(zfs_moov(), base, tail_box=box("free", zeros(8)))).duration,
    dur(2859, 12800),
    msg="恰好 free 盒",
  )
  assert_eq(
    probe_bytes(
      zfs_file(zfs_moov(), base, tail_box=be32(17) + b"free" + zeros(8)),
    ).duration,
    None,
    msg="free 盒声明越尾 1 字节",
  )
  assert_eq(
    probe_bytes(
      zfs_file(zfs_moov(), base, tail_box=be32(9) + b"free" + zeros(8)),
    ).duration,
    None,
    msg="free 盒少报 → 残尾",
  )
}

///|
async test "fs12）子盒 / 父盒声明越过尾：最后一个 moof 末尾音频 traf 的 trun 声明 +1（条目完整、恰到缓冲尾）→ None；不在尾部的视频 traf trun +1 → None（原有钳位路径）；最后一条 traf 声明 +1 越过 moof 尾 → None；moof 父尾 3 字节残字节 → None" {
  let base = fs_two()
  let audio = zfs_traf(2, 4096L, 1024, [88], size=256, trun_over=1)
  assert_eq(
    probe_bytes(zfs_file(zfs_moov(), fs_with(base, 1, 1, audio))).duration,
    None,
    msg="缓冲尾 trun 声明 +1",
  )
  let video = zfs_traf(1, 0L, 512, [811, 512, 512], trun_over=1)
  assert_eq(
    probe_bytes(zfs_file(zfs_moov(), fs_with(base, 0, 0, video))).duration,
    None,
    msg="非尾部 trun 声明 +1",
  )
  assert_eq(
    probe_bytes(zfs_file(zfs_moov(), base, last_traf_over=1)).duration,
    None,
    msg="traf 声明 +1 越过 moof 尾",
  )
  assert_eq(
    probe_bytes(zfs_file(zfs_moov(), base, last_moof_resid=b"\x00\x00\x00")).duration,
    None,
    msg="moof 父尾残字节",
  )
}

///|
async test "fs13）好 trun 后的残缺 trun（只剩 8 字节头、声明 16）：在末尾 traf（钳到缓冲尾）→ None；在非末尾 traf → None" {
  let base = fs_two()
  let audio = zfs_traf(2, 4096L, 1024, [88], size=256, trun2_trunc=true)
  assert_eq(
    probe_bytes(zfs_file(zfs_moov(), fs_with(base, 1, 1, audio))).duration,
    None,
    msg="缓冲尾残缺 trun",
  )
  let video = zfs_traf(1, 0L, 512, [811, 512, 512], trun2_trunc=true)
  assert_eq(
    probe_bytes(zfs_file(zfs_moov(), fs_with(base, 0, 0, video))).duration,
    None,
    msg="非尾部残缺 trun",
  )
}

///|
async test "fs14）tfhd 不恰一个：好 tfhd 后再放一个一样的 → None；前面多一个只有 4 字节体的短 tfhd → None；轨时长照旧（结构坏只收紧退路）" {
  let base = fs_two()
  let dup = zfs_traf(1, 0L, 512, [811, 512, 512], tfhd_dup=true)
  assert_eq(
    probe_bytes(zfs_file(zfs_moov(), fs_with(base, 0, 0, dup))).duration,
    None,
    msg="重复 tfhd",
  )
  let short = zfs_traf(1, 0L, 512, [811, 512, 512], tfhd_short=true)
  let r = probe_bytes(zfs_file(zfs_moov(), fs_with(base, 0, 0, short)))
  assert_eq(r.duration, None, msg="短 tfhd")
  assert_eq(zfs_v(r), dur(2859, 12800), msg="轨时长照旧")
  assert_eq(zfs_a(r), dur(4184, 44100), msg="轨时长照旧")
}

///|
async test "fs15）moof 读窗上限（1 MiB）：moof 体恰好 1048576（free 盒补齐）→ 照给 1835/12800；体 1048577（超 1）→ None；载荷与轨时长照旧" {
  let one = [
    (
      1,
      [
        zfs_traf(1, 0L, 512, [811, 512, 512]),
        zfs_traf(2, 0L, 1024, [], size=256, n=4),
      ],
      0,
      0,
    ),
  ]
  let f_ok = zfs_file(zfs_moov(), one, last_moof_pad_to=1048576L)
  let r_ok = probe_bytes(f_ok)
  assert_eq(r_ok.duration, dur(1835, 12800), msg="moof 体恰 1 MiB 读全")
  assert_eq(zfs_v(r_ok), dur(1835, 12800))
  let f_over = zfs_file(zfs_moov(), one, last_moof_pad_to=1048577L)
  let r_over = probe_bytes(f_over)
  assert_eq(r_over.duration, None, msg="moof 体超 1 MiB → 没读全")
  assert_eq(zfs_v(r_over), dur(1835, 12800), msg="轨时长照旧")
  assert_eq(zfs_a(r_over), dur(4096, 44100), msg="轨时长照旧")
}

///|
/// 每次读最多给 `cap` 字节的 reader（短读）
struct FsShortReader {
  data : Bytes
  cap : Int32
  mut short_count : Int32
}

///|
impl @moodiainfo.Reader for FsShortReader with fn length(self) -> Int64 {
  self.data.length().to_int64()
}

///|
impl @moodiainfo.Reader for FsShortReader with fn read(
  self,
  at~ : Int64,
  len~ : Int32,
) -> Bytes raise @moodiainfo.ReaderError {
  let want = if len > self.cap { self.cap } else { len }
  if want < len {
    self.short_count = self.short_count + 1
  }
  @moodiainfo.memory_reader(self.data).read(at~, len=want)
}

///|
/// 从 `fail_at` 起的读一律抛 Io（原样中止）
struct FsIoReader {
  data : Bytes
  fail_at : Int64
  mut reads : Int32
}

///|
impl @moodiainfo.Reader for FsIoReader with fn length(self) -> Int64 {
  self.data.length().to_int64()
}

///|
impl @moodiainfo.Reader for FsIoReader with fn read(
  self,
  at~ : Int64,
  len~ : Int32,
) -> Bytes raise @moodiainfo.ReaderError {
  self.reads = self.reads + 1
  if at >= self.fail_at {
    raise @moodiainfo.ReaderError::Io(source="disk")
  }
  @moodiainfo.memory_reader(self.data).read(at~, len~)
}

///|
/// 记录请求序列的 reader
struct FsLogReader {
  data : Bytes
  calls : Array[(Int64, Int32)]
}

///|
impl @moodiainfo.Reader for FsLogReader with fn length(self) -> Int64 {
  self.data.length().to_int64()
}

///|
impl @moodiainfo.Reader for FsLogReader with fn read(
  self,
  at~ : Int64,
  len~ : Int32,
) -> Bytes raise @moodiainfo.ReaderError {
  self.calls.push((at, len))
  @moodiainfo.memory_reader(self.data).read(at~, len~)
}

///|
async test "fs16）短读：每次最多 1000 字节、最后一个 moof 体补到 2000 → 只有它读不全 → None、轨时长照旧；同件每次 4000 → 照给；Io：第二个 moof 盒头读时抛 Io → probe 原样抛同一个错" {
  // 短读只落在最后一个 moof（moov / 第一个 moof 都装得下），轨表完整——退路留空、轨照旧
  let f_pad = zfs_file(zfs_moov(), fs_two(), last_moof_pad_to=2000L)
  let short : FsShortReader = { data: f_pad, cap: 1000, short_count: 0, }
  let r_short = @moodiainfo.probe(short)
  assert_true(short.short_count > 0, msg="确实发生了短读")
  assert_eq(r_short.duration, None, msg="moof 短读 → 留空")
  assert_eq(zfs_v(r_short), dur(2859, 12800), msg="轨时长照旧")
  assert_eq(zfs_a(r_short), dur(4184, 44100), msg="轨时长照旧")
  let full : FsShortReader = { data: f_pad, cap: 4000, short_count: 0, }
  assert_eq(
    @moodiainfo.probe(full).duration,
    dur(2859, 12800),
    msg="不短读 → 照给",
  )
  assert_eq(full.short_count, 0)
  // 第二个 moof 盒起点（类型偏移 − 4）：从这里起的读一律 Io（用不补齐的件）
  let f = zfs_file(zfs_moov(), fs_two())
  let moof2 = fs_find_box(f, "moof", 1)
  assert_true(moof2 > 0, msg="找到第二个 moof")
  let io : FsIoReader = { data: f, fail_at: (moof2 - 4).to_int64(), reads: 0, }
  let mut io_count = 0
  try @moodiainfo.probe(io) catch {
    @moodiainfo.ReaderError::Io(source~) => {
      io_count = io_count + 1
      assert_eq(source, "disk", msg="Io 原样中止（同一个错）")
    }
    _ => fail("wrong reader error")
  } noraise {
    _ => fail("应在第二个 moof 盒头读时抛 Io")
  }
  assert_eq(io_count, 1)
  assert_true(io.reads > 0, msg="抛之前读过")
}

///|
async test "fs17）请求序列留档：正例文件的每次读（at len）打印到 stdout，供与基准逐条比；首个请求是 0 起 16 字节文件头、没有 0 长度请求" {
  let f = zfs_file(zfs_moov(), fs_two())
  let rd : FsLogReader = { data: f, calls: [], }
  let r = @moodiainfo.probe(rd)
  assert_eq(r.duration, dur(2859, 12800))
  assert_true(rd.calls.length() > 0)
  let mut line = "REQS"
  let mut i = 0
  while i < rd.calls.length() {
    let (at, len) = rd.calls[i]
    assert_true(len > 0, msg="没有 0 长度请求")
    line = line + " \{at}:\{len}"
    i = i + 1
  }
  println(line)
  assert_eq(rd.calls[0], (0L, 16), msg="首请求 = 文件头 16 字节")
}

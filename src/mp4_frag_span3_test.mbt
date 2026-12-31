///|
// mp4_frag_span3_test.mbt — 黑盒（公开 probe）：分片时长退路第三批——tfhd / mfhd / trun 的保守门槛。
// 每项一个独立测试（单项失败不遮别项）；每项先核原始字节（tfhd 盒头 / 版本 / flags / 体长、trun 的 data_offset）、
// 轨级结果（视频 2859/12800、音频 4184/44100、总码率按最长轨）与载荷位置（data_offset 落在 mdat 体内），
// 再断言容器时长。全部自造小内存件；复用 trex_bitrate_test 的手排件与 mp4_frag_span2_test 的 zfs_moov / probe_bytes。
// 口径：只对「缺总时长时的退路」收紧——布局不能完整解释就留空；轨时长 / 码率 / 轨数 / 请求序列照旧。

///|
/// 一条 traf 的完整规格：tfhd（版本 / 声明的可选字段位 / 额外 flag 位 / 从体尾切掉的字节数）+ tfdt(v1) + trun
/// （版本 / 额外 flag 位 / 显式时长与尺寸）。时长全部显式给，默认时长字段只是「声明了」而已。
struct FxTraf {
  id : Int32
  tfdt : Int64
  durations : Array[Int32]
  size : Int32
  tfhd_ver : Int32
  tfhd_bits : Int32
  tfhd_extra : Int32
  tfhd_cut : Int32
  default_dur : Int32
  default_size : Int32
  trun_ver : Int32
  trun_extra : Int32
}

///|
/// 缺省：tfhd 只有 default-base-is-moof、不带任何可选字段；trun v0，data_offset + 时长 + 尺寸
fn fx(
  id : Int32,
  tfdt : Int64,
  durations : Array[Int32],
  size~ : Int32 = 100,
) -> FxTraf {
  {
    id,
    tfdt,
    durations,
    size,
    tfhd_ver: 0,
    tfhd_bits: 0,
    tfhd_extra: 0,
    tfhd_cut: 0,
    default_dur: 512,
    default_size: 100,
    trun_ver: 0,
    trun_extra: 0,
  }
}

///|
fn FxTraf::with_tfhd(
  self : FxTraf,
  ver~ : Int32 = 0,
  bits~ : Int32 = 0,
  extra~ : Int32 = 0,
  cut~ : Int32 = 0,
) -> FxTraf {
  { ..self, tfhd_ver: ver, tfhd_bits: bits, tfhd_extra: extra, tfhd_cut: cut, }
}

///|
fn FxTraf::with_trun(
  self : FxTraf,
  ver~ : Int32 = 0,
  extra~ : Int32 = 0,
) -> FxTraf {
  { ..self, trun_ver: ver, trun_extra: extra, }
}

///|
/// tfhd：ver/flags(4) + track_id(4) + 按声明位顺序排列的可选字段（bit0 8 字节，其余 4 字节），再从体尾切 cut 字节
fn fx_tfhd(t : FxTraf) -> Bytes {
  let flags = 0x020000 | t.tfhd_bits | t.tfhd_extra
  let mut body = be32((t.tfhd_ver << 24) | flags) + be32(t.id)
  if (t.tfhd_bits & 0x1) != 0 {
    body = body + zfs_be64(0L)
  }
  if (t.tfhd_bits & 0x2) != 0 {
    body = body + be32(1)
  }
  if (t.tfhd_bits & 0x8) != 0 {
    body = body + be32(t.default_dur)
  }
  if (t.tfhd_bits & 0x10) != 0 {
    body = body + be32(t.default_size)
  }
  if (t.tfhd_bits & 0x20) != 0 {
    body = body + be32(0x01010000)
  }
  if t.tfhd_cut > 0 {
    body = body[0:body.length() - t.tfhd_cut].to_owned()
  }
  box("tfhd", body)
}

///|
fn fx_tfdt(t : FxTraf) -> Bytes {
  box("tfdt", be32(0x01000000) + zfs_be64(t.tfdt))
}

///|
/// trun：ver/flags(4) + sample_count(4) + data_offset(4) + 条目（时长、尺寸，合成偏移位另加 4 字节零）
fn fx_trun(t : FxTraf, data_offset : Int32) -> Bytes {
  let flags = 0x201 + 0x100 + (t.trun_extra & 0xFFFF)
  let mut body = be32((t.trun_ver << 24) | flags) +
    be32(t.durations.length()) +
    be32(data_offset)
  let mut i = 0
  while i < t.durations.length() {
    body = body + be32(t.durations[i]) + be32(t.size)
    if (t.trun_extra & 0x800) != 0 {
      body = body + be32(0)
    }
    i = i + 1
  }
  box("trun", body)
}

///|
fn fx_traf_bytes(t : FxTraf, off : Int64) -> Bytes {
  box("traf", fx_tfhd(t) + fx_tfdt(t) + fx_trun(t, off.to_int()))
}

///|
/// moof：mfhd（flags 可配）+ 各 traf
fn fx_moof(
  seq : Int32,
  trafs : Array[FxTraf],
  offs : Array[Int64],
  mfhd_flags~ : Int32 = 0,
) -> Bytes {
  let mut body = box("mfhd", be32(mfhd_flags) + be32(seq))
  let mut i = 0
  while i < trafs.length() {
    body = body + fx_traf_bytes(trafs[i], offs[i])
    i = i + 1
  }
  box("moof", body)
}

///|
/// 整件与位置账：各 moof 起点、mdat 体起点、每条 traf 的 data_offset 与绝对起点
struct FxFile {
  bytes : Bytes
  mdat_body : Int64
  moof_starts : Array[Int64]
  data_offsets : Array[Int64]
  traf_tops : Array[Int64]
}

///|
/// 整件：ftyp + moov + 各 moof + mdat；两遍：先量 moof 长度（data_offset 定宽 4 字节），再算载荷位置
fn fx_file(
  moov : Bytes,
  moofs : Array[(Int32, Array[FxTraf], Int32)],
) -> FxFile {
  let n_moof = moofs.length()
  let lens : Array[Int64] = []
  let mut m = 0
  while m < n_moof {
    let (seq, trafs, mf) = moofs[m]
    let zero : Array[Int64] = []
    let mut i = 0
    while i < trafs.length() {
      zero.push(0L)
      i = i + 1
    }
    lens.push(fx_moof(seq, trafs, zero, mfhd_flags=mf).length().to_int64())
    m = m + 1
  }
  let moof_starts : Array[Int64] = []
  let mut pos = ftyp().length().to_int64() + moov.length().to_int64()
  m = 0
  while m < n_moof {
    moof_starts.push(pos)
    pos = pos + lens[m]
    m = m + 1
  }
  let mdat_body = pos + 8L
  let mut out = ftyp() + moov
  let mut cursor = 0L
  let data_offsets : Array[Int64] = []
  let traf_tops : Array[Int64] = []
  m = 0
  while m < n_moof {
    let (seq, trafs, mf) = moofs[m]
    let offs : Array[Int64] = []
    let mut top = moof_starts[m] + 8L + 16L
    let mut i = 0
    while i < trafs.length() {
      let off = mdat_body - moof_starts[m] + cursor
      offs.push(off)
      data_offsets.push(off)
      traf_tops.push(top)
      top = top + fx_traf_bytes(trafs[i], off).length().to_int64()
      cursor = cursor +
        trafs[i].durations.length().to_int64() * trafs[i].size.to_int64()
      i = i + 1
    }
    out = out + fx_moof(seq, trafs, offs, mfhd_flags=mf)
    m = m + 1
  }
  out = out + box("mdat", zeros(cursor.to_int()))
  { bytes: out, mdat_body, moof_starts, data_offsets, traf_tops, }
}

///|
/// 正例规格：视频 [811,512,512]→1835 再 [512,512]；音频 1024×4→4096 再 [88]；trun 全显式
fn fx_two() -> Array[(Int32, Array[FxTraf], Int32)] {
  [
    (
      1,
      [
        fx(1, 0L, [811, 512, 512]),
        fx(2, 0L, [1024, 1024, 1024, 1024], size=256),
      ],
      0,
    ),
    (2, [fx(1, 1835L, [512, 512]), fx(2, 4096L, [88], size=256)], 0),
  ]
}

///|
/// 把 moofs[m] 的第 i 条 traf 换掉
fn fx_with(
  moofs : Array[(Int32, Array[FxTraf], Int32)],
  m : Int32,
  i : Int32,
  t : FxTraf,
) -> Array[(Int32, Array[FxTraf], Int32)] {
  let (seq, trafs, mf) = moofs[m]
  let copy : Array[FxTraf] = []
  let mut k = 0
  while k < trafs.length() {
    copy.push(if k == i { t } else { trafs[k] })
    k = k + 1
  }
  let out : Array[(Int32, Array[FxTraf], Int32)] = []
  let mut j = 0
  while j < moofs.length() {
    if j == m {
      out.push((seq, copy, mf))
    } else {
      out.push(moofs[j])
    }
    j = j + 1
  }
  out
}

///|
fn fx_u32(d : Bytes, at : Int32) -> Int32 {
  ((d[at].to_int() & 0xFF) << 24) +
  ((d[at + 1].to_int() & 0xFF) << 16) +
  ((d[at + 2].to_int() & 0xFF) << 8) +
  (d[at + 3].to_int() & 0xFF)
}

///|
/// 3 字节 flags（full box 的 ver/flags 后三字节）
fn fx_u24(d : Bytes, at : Int32) -> Int32 {
  ((d[at].to_int() & 0xFF) << 16) +
  ((d[at + 1].to_int() & 0xFF) << 8) +
  (d[at + 2].to_int() & 0xFF)
}

///|
/// 原始字节核：第 k 条 traf（起点是 traf 盒）里的 tfhd 盒 = 版本 / flags / 体长（= 8 + 声明字段长 − 切掉）；trun 的 data_offset 字段 = 位置账
fn fx_check_bytes(f : FxFile, k : Int32, t : FxTraf) -> Unit raise {
  let top = f.traf_tops[k].to_int() + 8
  assert_eq(fx_u32(f.bytes, top + 4), 0x74666864, msg="盒类型 tfhd")
  assert_eq(f.bytes[top + 8].to_int(), t.tfhd_ver, msg="tfhd 版本字节")
  let want_flags = 0x020000 | t.tfhd_bits | t.tfhd_extra
  assert_eq(fx_u24(f.bytes, top + 9), want_flags, msg="tfhd flags")
  let mut fields = 0
  if (t.tfhd_bits & 0x1) != 0 {
    fields = fields + 8
  }
  if (t.tfhd_bits & 0x2) != 0 {
    fields = fields + 4
  }
  if (t.tfhd_bits & 0x8) != 0 {
    fields = fields + 4
  }
  if (t.tfhd_bits & 0x10) != 0 {
    fields = fields + 4
  }
  if (t.tfhd_bits & 0x20) != 0 {
    fields = fields + 4
  }
  assert_eq(
    fx_u32(f.bytes, top),
    8 + 8 + fields - t.tfhd_cut,
    msg="tfhd 盒长",
  )
  // trun 的 data_offset 字段：tfdt(20) 紧随 tfhd，trun 头 8 + ver/flags 4 + count 4
  let trun_at = top + fx_u32(f.bytes, top) + 20
  assert_eq(fx_u32(f.bytes, trun_at + 4), 0x7472756E, msg="盒类型 trun")
  assert_eq(
    fx_u32(f.bytes, trun_at + 16),
    f.data_offsets[k].to_int(),
    msg="trun data_offset = 位置账",
  )
}

///|
/// 轨级 / 载荷核：轨时长与总码率照旧；每条 data_offset 落在 mdat 体内
fn fx_check_tracks(f : FxFile, r : @moodiainfo.Report) -> Unit raise {
  assert_eq(r.tracks.length(), 2)
  assert_eq(zfs_v(r), dur(2859, 12800), msg="视频轨时长照旧")
  assert_eq(zfs_a(r), dur(4184, 44100), msg="音频轨时长照旧")
  let expect_bitrate = f.bytes.length().to_int64() * 8L * 12800L / 2859L
  assert_eq(
    r.bitrate,
    Some(expect_bitrate),
    msg="总码率照旧（按最长轨退路）",
  )
  let mut i = 0
  while i < f.data_offsets.length() {
    let abs = f.data_offsets[i] + f.moof_starts[i / 2]
    assert_true(abs >= f.mdat_body, msg="载荷起点在 mdat 体内")
    assert_true(
      abs < f.bytes.length().to_int64(),
      msg="载荷起点在 mdat 体内（文件尾之前）",
    )
    i = i + 1
  }
}

///|
async test "fx1）tfhd 只声明 bit1（描述索引 4 字节）但少 1 字节：trun 虽显式给全时长与尺寸，容器时长仍 None；同件字段补齐 → 2859/12800；两项轨级 / 载荷照旧" {
  let cut = fx(1, 0L, [811, 512, 512]).with_tfhd(bits=0x2, cut=1)
  let f = fx_file(zfs_moov(), fx_with(fx_two(), 0, 0, cut))
  fx_check_bytes(f, 0, cut)
  let r = probe_bytes(f.bytes)
  fx_check_tracks(f, r)
  assert_eq(
    r.duration,
    None,
    msg="bit1 少 1 字节 → 布局不能完整解释 → 留空",
  )
  let full = fx(1, 0L, [811, 512, 512]).with_tfhd(bits=0x2)
  let f2 = fx_file(zfs_moov(), fx_with(fx_two(), 0, 0, full))
  fx_check_bytes(f2, 0, full)
  let r2 = probe_bytes(f2.bytes)
  fx_check_tracks(f2, r2)
  assert_eq(r2.duration, dur(2859, 12800), msg="bit1 补齐 → 照给")
}

///|
async test "fx2）tfhd 只声明 bit4（默认尺寸 4 字节）但少 1 字节 → None；补齐 → 照给" {
  let cut = fx(1, 0L, [811, 512, 512]).with_tfhd(bits=0x10, cut=1)
  let f = fx_file(zfs_moov(), fx_with(fx_two(), 0, 0, cut))
  fx_check_bytes(f, 0, cut)
  let r = probe_bytes(f.bytes)
  fx_check_tracks(f, r)
  assert_eq(r.duration, None, msg="bit4 少 1 字节 → 留空")
  let full = fx(1, 0L, [811, 512, 512]).with_tfhd(bits=0x10)
  let f2 = fx_file(zfs_moov(), fx_with(fx_two(), 0, 0, full))
  fx_check_bytes(f2, 0, full)
  let r2 = probe_bytes(f2.bytes)
  fx_check_tracks(f2, r2)
  assert_eq(r2.duration, dur(2859, 12800), msg="bit4 补齐 → 照给")
}

///|
async test "fx3）tfhd 只声明 bit5（默认标志 4 字节）但少 1 字节 → None；补齐 → 照给" {
  let cut = fx(1, 0L, [811, 512, 512]).with_tfhd(bits=0x20, cut=1)
  let f = fx_file(zfs_moov(), fx_with(fx_two(), 0, 0, cut))
  fx_check_bytes(f, 0, cut)
  let r = probe_bytes(f.bytes)
  fx_check_tracks(f, r)
  assert_eq(r.duration, None, msg="bit5 少 1 字节 → 留空")
  let full = fx(1, 0L, [811, 512, 512]).with_tfhd(bits=0x20)
  let f2 = fx_file(zfs_moov(), fx_with(fx_two(), 0, 0, full))
  fx_check_bytes(f2, 0, full)
  let r2 = probe_bytes(f2.bytes)
  fx_check_tracks(f2, r2)
  assert_eq(r2.duration, dur(2859, 12800), msg="bit5 补齐 → 照给")
}

///|
async test "fx4）tfhd 声明 bit3+4+5（12 字节）最后一项少 1 字节 → None；补齐 → 照给（默认时长字段只是声明，时长全由 trun 显式给）" {
  let cut = fx(1, 0L, [811, 512, 512]).with_tfhd(bits=0x38, cut=1)
  let f = fx_file(zfs_moov(), fx_with(fx_two(), 0, 0, cut))
  fx_check_bytes(f, 0, cut)
  let r = probe_bytes(f.bytes)
  fx_check_tracks(f, r)
  assert_eq(r.duration, None, msg="bit3+4+5 末项少 1 字节 → 留空")
  let full = fx(1, 0L, [811, 512, 512]).with_tfhd(bits=0x38)
  let f2 = fx_file(zfs_moov(), fx_with(fx_two(), 0, 0, full))
  fx_check_bytes(f2, 0, full)
  let r2 = probe_bytes(f2.bytes)
  fx_check_tracks(f2, r2)
  assert_eq(r2.duration, dur(2859, 12800), msg="bit3+4+5 补齐 → 照给")
}

///|
async test "fx5）mfhd flags 非零（0x000001）→ None；flags 为 0 → 照给（moof1 的 mfhd 改）" {
  let (s1, t1, _) = fx_two()[0]
  let (_, t2, mf2) = fx_two()[1]
  let bad : Array[(Int32, Array[FxTraf], Int32)] = [(s1, t1, 1), (2, t2, mf2)]
  let f = fx_file(zfs_moov(), bad)
  let mfhd_at = f.moof_starts[0].to_int() + 8
  assert_eq(fx_u32(f.bytes, mfhd_at), 16, msg="mfhd 盒长")
  assert_eq(fx_u32(f.bytes, mfhd_at + 4), 0x6D666864, msg="盒类型 mfhd")
  assert_eq(fx_u24(f.bytes, mfhd_at + 9), 1, msg="mfhd flags 非零")
  assert_eq(fx_u32(f.bytes, mfhd_at + 12), 1, msg="mfhd 序号仍是 1")
  let r = probe_bytes(f.bytes)
  fx_check_tracks(f, r)
  assert_eq(r.duration, None, msg="mfhd flags 非零 → 留空")
  let ok = fx_file(zfs_moov(), fx_two())
  let r2 = probe_bytes(ok.bytes)
  assert_eq(r2.duration, dur(2859, 12800), msg="mfhd flags 0 → 照给")
}

///|
async test "fx6）tfhd duration-is-empty（0x010000）却带非空样本（trun 3 条）→ None；去掉该位 → 照给" {
  let de = fx(1, 0L, [811, 512, 512]).with_tfhd(extra=0x010000)
  let f = fx_file(zfs_moov(), fx_with(fx_two(), 0, 0, de))
  fx_check_bytes(f, 0, de)
  let r = probe_bytes(f.bytes)
  fx_check_tracks(f, r)
  assert_eq(
    r.duration,
    None,
    msg="duration-is-empty 与非空样本矛盾 → 留空",
  )
  let ok = fx_file(
    zfs_moov(),
    fx_with(fx_two(), 0, 0, fx(1, 0L, [811, 512, 512])),
  )
  assert_eq(
    probe_bytes(ok.bytes).duration,
    dur(2859, 12800),
    msg="无该位 → 照给",
  )
}

///|
async test "fx7）tfhd 未支持位 bit2（0x4）→ None；去掉 → 照给" {
  let b2 = fx(1, 0L, [811, 512, 512]).with_tfhd(extra=0x4)
  let f = fx_file(zfs_moov(), fx_with(fx_two(), 0, 0, b2))
  fx_check_bytes(f, 0, b2)
  let r = probe_bytes(f.bytes)
  fx_check_tracks(f, r)
  assert_eq(r.duration, None, msg="tfhd bit2 未支持 → 留空")
  let ok = fx_file(
    zfs_moov(),
    fx_with(fx_two(), 0, 0, fx(1, 0L, [811, 512, 512])),
  )
  assert_eq(
    probe_bytes(ok.bytes).duration,
    dur(2859, 12800),
    msg="去掉 → 照给",
  )
}

///|
async test "fx8）tfhd version 1 → None；version 0 → 照给" {
  let v1 = fx(1, 0L, [811, 512, 512]).with_tfhd(ver=1)
  let f = fx_file(zfs_moov(), fx_with(fx_two(), 0, 0, v1))
  fx_check_bytes(f, 0, v1)
  let r = probe_bytes(f.bytes)
  fx_check_tracks(f, r)
  assert_eq(r.duration, None, msg="tfhd 版本 1 → 留空")
  let ok = fx_file(
    zfs_moov(),
    fx_with(fx_two(), 0, 0, fx(1, 0L, [811, 512, 512]).with_tfhd(ver=0)),
  )
  assert_eq(
    probe_bytes(ok.bytes).duration,
    dur(2859, 12800),
    msg="版本 0 → 照给",
  )
}

///|
async test "fx9）trun version 2 → None；trun version 1 且无合成偏移 → 照给（两条视频轨 trun 都改）" {
  let v2a = fx(1, 0L, [811, 512, 512]).with_trun(ver=2)
  let v2b = fx(1, 1835L, [512, 512]).with_trun(ver=2)
  let spec = fx_with(fx_with(fx_two(), 0, 0, v2a), 1, 0, v2b)
  let f = fx_file(zfs_moov(), spec)
  fx_check_bytes(f, 0, v2a)
  let trun_at = f.traf_tops[0].to_int() +
    8 +
    fx_u32(f.bytes, f.traf_tops[0].to_int() + 8) +
    20
  assert_eq(f.bytes[trun_at + 8].to_int(), 2, msg="trun 版本字节 = 2")
  let r = probe_bytes(f.bytes)
  fx_check_tracks(f, r)
  assert_eq(r.duration, None, msg="trun 版本 2 → 留空")
  let v1a = fx(1, 0L, [811, 512, 512]).with_trun(ver=1)
  let v1b = fx(1, 1835L, [512, 512]).with_trun(ver=1)
  let f2 = fx_file(zfs_moov(), fx_with(fx_with(fx_two(), 0, 0, v1a), 1, 0, v1b))
  let trun2 = f2.traf_tops[0].to_int() +
    8 +
    fx_u32(f2.bytes, f2.traf_tops[0].to_int() + 8) +
    20
  assert_eq(f2.bytes[trun2 + 8].to_int(), 1, msg="trun 版本字节 = 1")
  let r2 = probe_bytes(f2.bytes)
  fx_check_tracks(f2, r2)
  assert_eq(
    r2.duration,
    dur(2859, 12800),
    msg="trun 版本 1 无合成偏移 → 照给",
  )
}

///|
async test "fx10）trun 未支持位 bit12（0x1000）→ 留空（字段级畸形，源时长也不给）；trun 版本 1 + 合成偏移位（0x800）→ 呈现跨度留空、容器时长回退最长轨源时长 2859/12800" {
  let b12 = fx(1, 0L, [811, 512, 512]).with_trun(extra=0x1000)
  let f = fx_file(zfs_moov(), fx_with(fx_two(), 0, 0, b12))
  fx_check_bytes(f, 0, b12)
  let trun_at = f.traf_tops[0].to_int() +
    8 +
    fx_u32(f.bytes, f.traf_tops[0].to_int() + 8) +
    20
  assert_eq(
    fx_u24(f.bytes, trun_at + 9),
    0x301 + 0x1000,
    msg="trun flags 含 bit12",
  )
  let r = probe_bytes(f.bytes)
  fx_check_tracks(f, r)
  assert_eq(r.duration, None, msg="trun bit12 未支持 → 留空")
  let ct = fx(1, 0L, [811, 512, 512]).with_trun(ver=1, extra=0x800)
  let f2 = fx_file(zfs_moov(), fx_with(fx_two(), 0, 0, ct))
  let trun2 = f2.traf_tops[0].to_int() +
    8 +
    fx_u32(f2.bytes, f2.traf_tops[0].to_int() + 8) +
    20
  assert_eq(
    fx_u24(f2.bytes, trun2 + 9),
    0x301 + 0x800,
    msg="trun flags 含合成偏移位",
  )
  let r2 = probe_bytes(f2.bytes)
  fx_check_tracks(f2, r2)
  // 合成偏移只挪呈现位置 → 呈现跨度留空；mvhd 为 0 时容器时长回退最长轨源时长（本夹具 = 2859 / 12800）
  assert_eq(r2.duration, Some({ units: 2859, timescale: 12800, }))
}

///|
async test "fx11）有效电影时长优先：mvhd 时长 2000/1000 时，tfhd bit1 少 1 字节的退路根本不进 → 容器时长 = mvhd；轨照旧" {
  let cut = fx(1, 0L, [811, 512, 512]).with_tfhd(bits=0x2, cut=1)
  let f = fx_file(zfs_moov(mvhd_dur=2000), fx_with(fx_two(), 0, 0, cut))
  fx_check_bytes(f, 0, cut)
  let r = probe_bytes(f.bytes)
  assert_eq(r.duration, dur(2000, 1000), msg="mvhd 有效时长优先")
  assert_eq(zfs_v(r), dur(2859, 12800), msg="视频轨照旧")
  assert_eq(zfs_a(r), dur(4184, 44100), msg="音频轨照旧")
}

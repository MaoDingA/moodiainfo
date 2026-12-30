///|
// mp4_frag_track_evidence_test.mbt — 只采证（黑盒、公开 probe）：分片 trun 截断时「轨级时长」的实际值与正确性预期分开记。
// 两份产品（正式版 33ca4d07 / 第三版三件换入）跑同一文件、逐字节同。复用 trex_bitrate_test 的 box / be32 / zeros / ftyp /
// mvhd / trak / trex / probe_bytes / dur / str_bytes（两版同）。
// 口径：截断且无独立可靠来源（有效 mdhd 时长 / tfhd 或 trex 默认时长）时，不应把半截或只剩首段的时长当全轨值；
// 每项先核原始字节（tfhd 版本 / flags / 盒长、trun 版本 / flags / count / 条目区长、tfdt、data_offset = 位置账），
// 再打印实际值（容器时长、目标轨源 / 播放时长与码率、另一轨、总码率、请求序列），最后按正确性预期断言——
// 实际值不对的那条就留失败，不改期望。

///|
fn et_be64(v : Int64) -> Bytes {
  let mut out = b""
  let mut k = 7
  while k >= 0 {
    out = out + Bytes::from_array([((v >> (k * 8)) & 0xFF).to_byte()])
    k = k - 1
  }
  out
}

///|
/// moov：mvhd(ts 1000, 时长可配) + 视频 12800（mdhd 时长可配）+ 音频 44100 + mvex(trex 1 / 2 默认 0)
fn et_moov(mvhd_dur~ : Int32 = 0, v_mdhd_dur~ : Int32 = 0) -> Bytes {
  box(
    "moov",
    mvhd(1000, mvhd_dur) +
    trak(1, "vide", 12800, v_mdhd_dur, b"") +
    trak(2, "soun", 44100, 0, b"") +
    box("mvex", trex(1, 0) + trex(2, 0)),
  )
}

///|
/// tfhd：ver/flags(4) + track_id(4) + 原始可选字段字节（调用方按声明位自己给、自己切）
fn et_tfhd(id : Int32, flags : Int32, fields : Bytes) -> Bytes {
  box("tfhd", be32(flags) + be32(id) + fields)
}

///|
/// tfdt v1
fn et_tfdt(base : Int64) -> Bytes {
  box("tfdt", be32(0x01000000) + et_be64(base))
}

///|
/// trun：ver/flags(4) + count(4) + 可选 data_offset(bit0) + 原始条目字节（调用方自己给）
fn et_trun(
  ver : Int32,
  flags : Int32,
  count : Int32,
  data_offset : Int32,
  entries : Bytes,
) -> Bytes {
  let mut body = be32((ver << 24) | flags) + be32(count)
  if (flags & 0x1) != 0 {
    body = body + be32(data_offset)
  }
  box("trun", body + entries)
}

///|
/// 一条 traf 的规格
struct EtTraf {
  id : Int32
  tfdt : Int64
  tfhd_flags : Int32
  tfhd_fields : Bytes
  trun_ver : Int32
  trun_flags : Int32
  count : Int32
  entries : Bytes
}

///|
/// 缺省：tfhd 只有 default-base-is-moof；trun v0、data_offset + 时长 + 尺寸（0x301），条目 (dur,size) × n
fn et(
  id : Int32,
  tfdt : Int64,
  durs : Array[Int32],
  size~ : Int32 = 100,
) -> EtTraf {
  let mut entries = b""
  let mut i = 0
  while i < durs.length() {
    entries = entries + be32(durs[i]) + be32(size)
    i = i + 1
  }
  {
    id,
    tfdt,
    tfhd_flags: 0x020000,
    tfhd_fields: b"",
    trun_ver: 0,
    trun_flags: 0x301,
    count: durs.length(),
    entries,
  }
}

///|
fn EtTraf::with_tfhd(self : EtTraf, flags~ : Int32, fields~ : Bytes) -> EtTraf {
  { ..self, tfhd_flags: flags, tfhd_fields: fields, }
}

///|
fn EtTraf::with_trun(
  self : EtTraf,
  ver~ : Int32 = 0,
  flags~ : Int32,
  count~ : Int32,
  entries~ : Bytes,
) -> EtTraf {
  { ..self, trun_ver: ver, trun_flags: flags, count, entries, }
}

///|
fn et_traf(t : EtTraf, off : Int64) -> Bytes {
  box(
    "traf",
    et_tfhd(t.id, t.tfhd_flags, t.tfhd_fields) +
    et_tfdt(t.tfdt) +
    et_trun(t.trun_ver, t.trun_flags, t.count, off.to_int(), t.entries),
  )
}

///|
/// 整件与位置账：moof 起点、mdat 体起点、每条 traf 的绝对起点 / data_offset / 条目区绝对起点
struct EtFile {
  bytes : Bytes
  mdat_body : Int64
  moof_starts : Array[Int64]
  data_offsets : Array[Int64]
  traf_tops : Array[Int64]
  entry_tops : Array[Int64]
}

///|
/// 整件：ftyp + moov + 各 moof（mfhd seq + 各 traf）+ mdat；两遍：先量长度（data_offset 定宽），再算载荷位置。
/// 载荷占位按「声明条数 × 8192」给每条 traf 一段够大的区（截断件也按声明条数），保证各轨载荷互不重叠
fn et_file(moov : Bytes, moofs : Array[(Int32, Array[EtTraf])]) -> EtFile {
  let n_moof = moofs.length()
  let lens : Array[Int64] = []
  let mut m = 0
  while m < n_moof {
    let (seq, trafs) = moofs[m]
    let mut body = box("mfhd", be32(0) + be32(seq))
    let mut i = 0
    while i < trafs.length() {
      body = body + et_traf(trafs[i], 0L)
      i = i + 1
    }
    lens.push((body.length() + 8).to_int64())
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
  let entry_tops : Array[Int64] = []
  m = 0
  while m < n_moof {
    let (seq, trafs) = moofs[m]
    let offs : Array[Int64] = []
    let mut top = moof_starts[m] + 8L + 16L
    let mut i = 0
    while i < trafs.length() {
      let off = mdat_body - moof_starts[m] + cursor
      offs.push(off)
      data_offsets.push(off)
      traf_tops.push(top)
      let tfhd_len = (8 + 8 + trafs[i].tfhd_fields.length()).to_int64()
      let trun_head = 8L +
        4L +
        4L +
        (if (trafs[i].trun_flags & 0x1) != 0 { 4L } else { 0L })
      entry_tops.push(top + 8L + tfhd_len + 20L + trun_head)
      top = top + et_traf(trafs[i], off).length().to_int64()
      // 载荷占位：按声明条数给足够大的区（每条 8192），保证产品按任何字段错位读出的 (起点, 长度)
      // 都落在本 traf 自己的区内、不与别的 traf 重叠、也不出 mdat
      cursor = cursor + trafs[i].count.to_int64() * 8192L
      i = i + 1
    }
    let mut body = box("mfhd", be32(0) + be32(seq))
    let mut k = 0
    while k < trafs.length() {
      body = body + et_traf(trafs[k], offs[k])
      k = k + 1
    }
    out = out + box("moof", body)
    m = m + 1
  }
  out = out + box("mdat", zeros(cursor.to_int()))
  { bytes: out, mdat_body, moof_starts, data_offsets, traf_tops, entry_tops, }
}

///|
fn et_u32(d : Bytes, at : Int32) -> Int32 {
  ((d[at].to_int() & 0xFF) << 24) +
  ((d[at + 1].to_int() & 0xFF) << 16) +
  ((d[at + 2].to_int() & 0xFF) << 8) +
  (d[at + 3].to_int() & 0xFF)
}

///|
fn et_u24(d : Bytes, at : Int32) -> Int32 {
  ((d[at].to_int() & 0xFF) << 16) +
  ((d[at + 1].to_int() & 0xFF) << 8) +
  (d[at + 2].to_int() & 0xFF)
}

///|
/// 原始字节核：第 k 条 traf 的 tfhd（版本 / flags / 盒长）、tfdt（版本 1 / base）、trun（版本 / flags / count / data_offset / 条目区长）
fn et_check_bytes(
  f : EtFile,
  k : Int32,
  t : EtTraf,
  entry_len~ : Int32,
) -> Unit raise {
  let top = f.traf_tops[k].to_int() + 8
  assert_eq(et_u32(f.bytes, top + 4), 0x74666864, msg="盒类型 tfhd")
  assert_eq(f.bytes[top + 8].to_int(), 0, msg="tfhd 版本 0")
  assert_eq(et_u24(f.bytes, top + 9), t.tfhd_flags & 0xFFFFFF, msg="tfhd flags")
  assert_eq(
    et_u32(f.bytes, top),
    16 + t.tfhd_fields.length(),
    msg="tfhd 盒长 = 8 + 8 + 声明字段实装字节",
  )
  let tfdt_at = top + et_u32(f.bytes, top)
  assert_eq(et_u32(f.bytes, tfdt_at + 4), 0x74666474, msg="盒类型 tfdt")
  assert_eq(f.bytes[tfdt_at + 8].to_int(), 1, msg="tfdt 版本 1")
  let trun_at = tfdt_at + 20
  assert_eq(et_u32(f.bytes, trun_at + 4), 0x7472756E, msg="盒类型 trun")
  assert_eq(f.bytes[trun_at + 8].to_int(), t.trun_ver, msg="trun 版本")
  assert_eq(
    et_u24(f.bytes, trun_at + 9),
    t.trun_flags & 0xFFFFFF,
    msg="trun flags",
  )
  assert_eq(et_u32(f.bytes, trun_at + 12), t.count, msg="trun 声明 count")
  assert_eq(
    et_u32(f.bytes, trun_at + 16),
    f.data_offsets[k].to_int(),
    msg="trun data_offset = 位置账",
  )
  assert_eq(
    et_u32(f.bytes, trun_at) - 8 - 12,
    t.entries.length(),
    msg="条目区实装字节",
  )
  assert_eq(
    t.entries.length(),
    entry_len,
    msg="条目区实装字节 = 用例给定",
  )
  assert_eq(
    f.entry_tops[k].to_int(),
    trun_at + 20,
    msg="条目区绝对起点 = 位置账",
  )
  let abs = f.data_offsets[k] + f.moof_starts[k / 2]
  assert_true(
    abs >= f.mdat_body && abs < f.bytes.length().to_int64(),
    msg="载荷起点在 mdat 体内",
  )
}

///|
fn et_v(r : @moodiainfo.Report) -> @moodiainfo.VideoTrack raise {
  match r.tracks[0] {
    @moodiainfo.Track::Video(v) => v
    _ => fail("应为视频轨")
  }
}

///|
fn et_a(r : @moodiainfo.Report) -> @moodiainfo.AudioTrack raise {
  match r.tracks[1] {
    @moodiainfo.Track::Audio(a) => a
    _ => fail("应为音频轨")
  }
}

///|
/// 时长按「units/timescale」直排，None 写 null（不走 Show）
fn et_dur(d : @moodiainfo.Duration?) -> String {
  match d {
    Some(v) => "\{v.units}/\{v.timescale}"
    None => "null"
  }
}

///|
fn et_i64(x : Int64?) -> String {
  match x {
    Some(v) => "\{v}"
    None => "null"
  }
}

///|
/// 打印实际值（证据行）
fn et_print(tag : String, f : EtFile, r : @moodiainfo.Report) -> Unit raise {
  let v = et_v(r)
  let a = et_a(r)
  println(
    "ET \{tag} container=\{et_dur(r.duration)} v_src=\{et_dur(v.duration)} v_play=\{et_dur(v.playback_duration)} v_br=\{et_i64(v.bitrate)} a_src=\{et_dur(a.duration)} a_play=\{et_dur(a.playback_duration)} a_br=\{et_i64(a.bitrate)} total_br=\{et_i64(r.bitrate)} bytes=\{f.bytes.length()}",
  )
}

///|
/// 正例规格：视频 [811,512,512] 再 [512×10 全齐]；音频 1024×4 再 [88]
fn et_spec_full() -> Array[(Int32, Array[EtTraf])] {
  [
    (
      1,
      [
        et(1, 0L, [811, 512, 512]),
        et(2, 0L, [1024, 1024, 1024, 1024], size=256),
      ],
    ),
    (
      2,
      [
        et(1, 1835L, [512, 512, 512, 512, 512, 512, 512, 512, 512, 512]),
        et(2, 4096L, [88], size=256),
      ],
    ),
  ]
}

///|
/// 10 组 (512,100)：8 字节一条、没有逐条 flags
fn et_pairs_10() -> Bytes {
  let mut b = b""
  let mut i = 0
  while i < 10 {
    b = b + be32(512) + be32(100)
    i = i + 1
  }
  b
}

///|
/// 第二段 trun：count=10、flags 0x0701（data_offset + 时长 + 尺寸 + 标志）、条目区只给 10 组 (dur,size) → 12 字节步长只容 6 条
fn et_spec_truncated() -> Array[(Int32, Array[EtTraf])] {
  let seg2 = et(1, 1835L, []).with_trun(
    flags=0x701,
    count=10,
    entries=et_pairs_10(),
  )
  [et_spec_full()[0], (2, [seg2, et(2, 4096L, [88], size=256)])]
}

///|
/// 记录请求序列的 reader
struct EtLogReader {
  data : Bytes
  calls : Array[(Int64, Int32)]
}

///|
impl @moodiainfo.Reader for EtLogReader with fn length(self) -> Int64 {
  self.data.length().to_int64()
}

///|
impl @moodiainfo.Reader for EtLogReader with fn read(
  self,
  at~ : Int64,
  len~ : Int32,
) -> Bytes raise @moodiainfo.ReaderError {
  self.calls.push((at, len))
  @moodiainfo.memory_reader(self.data).read(at~, len~)
}

// ---------- A：第二段 count=10、0x0701、只给 10 组 (dur,size) ----------

///|
async test "ETA-字节）第二段 count=10 / 0x0701 / 条目区 80 字节：声明步长 12 只容 6 条（72 ≤ 80 < 84）；原始字节与位置账" {
  let f = et_file(et_moov(), et_spec_truncated())
  let t2 = et_spec_truncated()[1].1[0]
  et_check_bytes(f, 2, t2, entry_len=80)
  // 条目区前 24 字节：(512,100,512),(100,512,100) —— 第二条起字段错位
  let e = f.entry_tops[2].to_int()
  assert_eq(et_u32(f.bytes, e), 512, msg="第 1 条读到的 duration 字段")
  assert_eq(
    et_u32(f.bytes, e + 12),
    100,
    msg="第 2 条读到的 duration 字段（错位）",
  )
  assert_eq(
    et_u32(f.bytes, e + 60),
    100,
    msg="第 6 条读到的 duration 字段",
  )
  assert_eq(t2.entries.length() / 12, 6, msg="按 12 字节步长容 6 条")
}

///|
async test "ETA-实测）第二段 count=10 / 0x0701 / 条目只给 10 组 (dur,size)：打印两版实际值与请求序列" {
  let f = et_file(et_moov(), et_spec_truncated())
  let rd : EtLogReader = { data: f.bytes, calls: [], }
  let r = @moodiainfo.probe(rd)
  et_print("A", f, r)
  let mut line = "ETREQ A"
  let mut i = 0
  while i < rd.calls.length() {
    line = line + " \{rd.calls[i].0}:\{rd.calls[i].1}"
    i = i + 1
  }
  println(line)
  assert_eq(r.tracks.length(), 2)
}

///|
async test "ETA-预期）第二段截断、无独立可靠来源（mdhd 0、无默认时长）→ 视频轨源时长应为 None，而不是首段 + 6 条错位读数之和；另一轨照旧" {
  let f = et_file(et_moov(), et_spec_truncated())
  let r = probe_bytes(f.bytes)
  et_print("A-exp", f, r)
  assert_eq(et_a(r).duration, dur(4184, 44100), msg="另一轨照旧")
  assert_eq(
    et_v(r).duration,
    None,
    msg="截断且无独立来源 → 全轨时长应留空",
  )
}

// ---------- B：字段全齐（对照） ----------

///|
async test "ETB-实测+预期）第二段 count=10 / 0x0701 / 10 组 (dur,size,flags) 全齐：视频 1835+5120 = 6955/12800" {
  let full = et_spec_full()
  let (s2, trafs) = full[1]
  let mut entries = b""
  let mut i = 0
  while i < 10 {
    entries = entries + be32(512) + be32(100) + be32(0)
    i = i + 1
  }
  let seg2 = et(1, 1835L, []).with_trun(flags=0x701, count=10, entries~)
  let f = et_file(et_moov(), [full[0], (s2, [seg2, trafs[1]])])
  et_check_bytes(f, 2, seg2, entry_len=120)
  let r = probe_bytes(f.bytes)
  et_print("B", f, r)
  assert_eq(et_v(r).duration, dur(6955, 12800))
  assert_eq(et_a(r).duration, dur(4184, 44100))
}

// ---------- C：末条只短 1 字节 ----------

///|
async test "ETC-字节+实测）第二段 0x0301 / count=10 / 9 整条 + 7 字节（末条短 1 字节）→ 只容 9 条；打印实际值" {
  let mut entries = b""
  let mut i = 0
  while i < 9 {
    entries = entries + be32(512) + be32(100)
    i = i + 1
  }
  entries = entries + be32(512) + be32(100)[0:3].to_owned()
  let seg2 = et(1, 1835L, []).with_trun(flags=0x301, count=10, entries~)
  let full = et_spec_full()
  let (_, trafs) = full[1]
  let f = et_file(et_moov(), [full[0], (2, [seg2, trafs[1]])])
  et_check_bytes(f, 2, seg2, entry_len=79)
  assert_eq(seg2.entries.length(), 79, msg="9×8 + 7 = 79")
  let r = probe_bytes(f.bytes)
  et_print("C", f, r)
}

///|
async test "ETC-预期）末条短 1 字节 = 截断、无独立来源 → 视频轨源时长应为 None，而不是首段 + 9 条之和（6443/12800）" {
  let mut entries = b""
  let mut i = 0
  while i < 9 {
    entries = entries + be32(512) + be32(100)
    i = i + 1
  }
  entries = entries + be32(512) + be32(100)[0:3].to_owned()
  let seg2 = et(1, 1835L, []).with_trun(flags=0x301, count=10, entries~)
  let full = et_spec_full()
  let (_, trafs) = full[1]
  let f = et_file(et_moov(), [full[0], (2, [seg2, trafs[1]])])
  let r = probe_bytes(f.bytes)
  et_print("C-exp", f, r)
  assert_eq(et_v(r).duration, None, msg="截断且无独立来源 → 留空")
}

// ---------- D：只给默认时长、条目不足 ----------

///|
async test "ETD-字节+实测）tfhd bit3 默认时长 512；第二段 0x0201 / count=10 / 只给 6 个尺寸（24 字节）→ 只容 6 条；打印实际值" {
  let entries = zeros(24)
  let seg2 = et(1, 1835L, [])
    .with_tfhd(flags=0x020008, fields=be32(512))
    .with_trun(flags=0x201, count=10, entries~)
  let full = et_spec_full()
  let (_, trafs) = full[1]
  let f = et_file(et_moov(), [full[0], (2, [seg2, trafs[1]])])
  et_check_bytes(f, 2, seg2, entry_len=24)
  assert_eq(seg2.entries.length() / 4, 6, msg="4 字节步长容 6 条")
  let r = probe_bytes(f.bytes)
  et_print("D", f, r)
}

///|
async test "ETD-预期）默认时长 512 对全部 10 条声明样本成立 → 第二段 5120（视频 6955/12800）；若不信任声明条数则应留空；两种读法都不是 6×512=3072" {
  let entries = zeros(24)
  let seg2 = et(1, 1835L, [])
    .with_tfhd(flags=0x020008, fields=be32(512))
    .with_trun(flags=0x201, count=10, entries~)
  let full = et_spec_full()
  let (_, trafs) = full[1]
  let f = et_file(et_moov(), [full[0], (2, [seg2, trafs[1]])])
  let r = probe_bytes(f.bytes)
  et_print("D-exp", f, r)
  let half = dur(1835L + 3072L, 12800)
  assert_true(
    et_v(r).duration != half,
    msg="不应是 6×512 的半截值 \{et_dur(half)}，实得 \{et_dur(et_v(r).duration)}",
  )
}

// ---------- E：完整有效 mdhd 优先 ----------

///|
async test "ETE-实测+预期）视频 mdhd 时长 2000 有效时优先于分片之和：同一截断件视频轨 = 2000/12800" {
  let f = et_file(et_moov(v_mdhd_dur=2000), et_spec_truncated())
  let t2 = et_spec_truncated()[1].1[0]
  et_check_bytes(f, 2, t2, entry_len=80)
  let r = probe_bytes(f.bytes)
  et_print("E", f, r)
  assert_eq(et_v(r).duration, dur(2000, 12800), msg="mdhd 优先")
}

// ---------- F：tfhd bit3 单独声明 3 字节 vs 4 字节 ----------

///|
async test "ETF-实测+预期）tfhd bit3 单独声明：3 字节（短 1）vs 4 字节；trun 全显式两段：视频轨源时长两版都只看显式之和 6955/12800；容器时长分版打印" {
  let full = et_spec_full()
  let short3 = et(1, 0L, [811, 512, 512]).with_tfhd(
    flags=0x020008,
    fields=be32(512)[0:3].to_owned(),
  )
  let full4 = et(1, 0L, [811, 512, 512]).with_tfhd(
    flags=0x020008,
    fields=be32(512),
  )
  let f3 = et_file(et_moov(), [
    (1, [short3, et(2, 0L, [1024, 1024, 1024, 1024], size=256)]),
    full[1],
  ])
  et_check_bytes(f3, 0, short3, entry_len=24)
  let r3 = probe_bytes(f3.bytes)
  et_print("F-bit3-3bytes", f3, r3)
  let f4 = et_file(et_moov(), [
    (1, [full4, et(2, 0L, [1024, 1024, 1024, 1024], size=256)]),
    full[1],
  ])
  et_check_bytes(f4, 0, full4, entry_len=24)
  let r4 = probe_bytes(f4.bytes)
  et_print("F-bit3-4bytes", f4, r4)
  assert_eq(
    et_v(r3).duration,
    dur(6955, 12800),
    msg="3 字节：轨级仍按显式之和（tfhd 默认时长没被读到）",
  )
  assert_eq(
    et_v(r4).duration,
    dur(6955, 12800),
    msg="4 字节：轨级按显式之和",
  )
}

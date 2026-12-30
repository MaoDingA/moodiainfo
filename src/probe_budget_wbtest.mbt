///|
// probe_budget_wbtest.mbt — 白盒、单一职责：probe_walk 的读窗上限 / 预算路径（黑盒碰不到 ProbeBudget 与 layout 标记）。
// 自造两轨两 moof 的小内存件，记每次读（at, len）；核：默认预算下只有「顶层盒头 16 字节 + moov/moof 体窗口」两类读、
// 没有多余请求；moof 体恰 1 MiB 读全、超 1 字节没读全；预算 = 全部读量 → 照给；少 8 字节（最后那个盒头窗口只读到 8）→ 照给；
// 少 9 字节 → 盒头读不满、遍历提前停 → 留空；预算落在最后一个 moof 体上差 1 字节 → moof_unread → 留空；预算 0 → 全空。
// 退路只看 layout 标记；轨时长 / 码率不在这里（黑盒 fs15/fs16 已核）。

///|
fn bw_be32(n : Int32) -> Bytes {
  Bytes::from_array([
    ((n >> 24) & 0xFF).to_byte(),
    ((n >> 16) & 0xFF).to_byte(),
    ((n >> 8) & 0xFF).to_byte(),
    (n & 0xFF).to_byte(),
  ])
}

///|
fn bw_be64(v : Int64) -> Bytes {
  let mut out = b""
  let mut k = 7
  while k >= 0 {
    out = out + Bytes::from_array([((v >> (k * 8)) & 0xFF).to_byte()])
    k = k - 1
  }
  out
}

///|
fn bw_zeros(n : Int32) -> Bytes {
  Bytes::make(n, 0)
}

///|
/// ASCII 串转字节（盒类型 / 品牌）
fn bw_str(s : String) -> Bytes {
  let a : Array[Byte] = []
  for c in s {
    a.push(c.to_int().to_byte())
  }
  Bytes::from_array(a)
}

///|
fn bw_box(typ : String, body : Bytes) -> Bytes {
  bw_be32(8 + body.length()) + bw_str(typ) + body
}

///|
/// 最小 trak：tkhd（id@体+12）+ mdia(mdhd(ts@体+12) + hdlr(handler@体+8) + minf(stbl(stsd)))——解析只要时间基 / id / 类型
fn bw_trak(id : Int32, handler : String, timescale : Int32) -> Bytes {
  let tkhd = bw_box(
    "tkhd",
    bw_be32(0) + bw_zeros(8) + bw_be32(id) + bw_zeros(76),
  )
  let mdhd = bw_box(
    "mdhd",
    bw_be32(0) + bw_zeros(8) + bw_be32(timescale) + bw_be32(0) + bw_zeros(4),
  )
  let hdlr = bw_box(
    "hdlr",
    bw_be32(0) + bw_be32(0) + bw_str(handler) + bw_zeros(12) + bw_be32(0),
  )
  let stsd = bw_box("stsd", bw_be32(0) + bw_be32(0))
  let minf = bw_box("minf", bw_box("stbl", stsd))
  bw_box("trak", tkhd + bw_box("mdia", mdhd + hdlr + minf))
}

///|
/// moov：mvhd(ts 1000, dur 0) + 视频 12800 + 音频 44100 + mvex(trex 1 / 2 默认 0)
fn bw_moov() -> Bytes {
  let mvhd = bw_box(
    "mvhd",
    bw_be32(0) + bw_zeros(8) + bw_be32(1000) + bw_be32(0) + bw_zeros(80),
  )
  let trex = fn(id : Int32) -> Bytes {
    bw_box(
      "trex",
      bw_be32(0) +
      bw_be32(id) +
      bw_be32(1) +
      bw_be32(0) +
      bw_be32(0) +
      bw_be32(0),
    )
  }
  bw_box(
    "moov",
    mvhd +
    bw_trak(1, "vide", 12800) +
    bw_trak(2, "soun", 44100) +
    bw_box("mvex", trex(1) + trex(2)),
  )
}

///|
/// 一条 traf：tfhd(default-base-is-moof + 默认时长 + 默认尺寸) + tfdt(v1) + trun(显式时长 + 尺寸 + data_offset)
fn bw_traf(
  id : Int32,
  tfdt : Int64,
  durations : Array[Int32],
  data_offset : Int32,
) -> Bytes {
  let tfhd = bw_box(
    "tfhd",
    bw_be32(0x020018) + bw_be32(id) + bw_be32(durations[0]) + bw_be32(4),
  )
  let tfdt = bw_box("tfdt", bw_be32(0x01000000) + bw_be64(tfdt))
  let mut rows = b""
  let mut i = 0
  while i < durations.length() {
    rows = rows + bw_be32(durations[i]) + bw_be32(4)
    i = i + 1
  }
  let trun = bw_box(
    "trun",
    bw_be32(0x301) + bw_be32(durations.length()) + bw_be32(data_offset) + rows,
  )
  bw_box("traf", tfhd + tfdt + trun)
}

///|
/// 整件：ftyp + moov + moof1(视频 [811,512,512] / 音频 [1024,1024,1024,1024]) + moof2(视频 [512,512] / 音频 [88]) + mdat。
/// `moof2_pad_to` 用 free 盒把第二个 moof 体补到这个长度（给读窗上限用）
fn bw_file(moof2_pad_to~ : Int64 = 0L) -> Bytes {
  let ftyp = bw_box("ftyp", bw_str("isom") + bw_be32(0) + bw_str("isom"))
  let moov = bw_moov()
  let base = ftyp.length().to_int64() + moov.length().to_int64()
  // 量 moof 长度（data_offset 定宽，不随值变）
  let m1 = bw_box(
    "moof",
    bw_box("mfhd", bw_be32(0) + bw_be32(1)) +
    bw_traf(1, 0L, [811, 512, 512], 0) +
    bw_traf(2, 0L, [1024, 1024, 1024, 1024], 0),
  )
  let m2_body0 = bw_box("mfhd", bw_be32(0) + bw_be32(2)) +
    bw_traf(1, 1835L, [512, 512], 0) +
    bw_traf(2, 4096L, [88], 0)
  // 第二个 moof 的体 = mfhd + 两条 traf + （可选）free 盒；free 盒把体补到 pad_to（体长，不含 8 字节 moof 头）
  let body0 = m2_body0.length().to_int64()
  let pad = if moof2_pad_to > body0 + 8L {
    moof2_pad_to - body0 - 8L
  } else {
    0L
  }
  let m2_body_len = body0 + (if pad > 0L { 8L + pad } else { 0L })
  let m2_len0 = m2_body_len + 8L
  let mdat_body = base + m1.length().to_int64() + m2_len0 + 8L
  // 载荷：视频 3×4 + 音频 4×4 + 视频 2×4 + 音频 1×4（data_offset 相对各自 moof 起点）
  let pay_v1 = mdat_body - base
  let pay_a1 = pay_v1 + 12L
  let m2_start = base + m1.length().to_int64()
  let pay_v2 = mdat_body - m2_start + 28L
  let pay_a2 = pay_v2 + 8L
  let moof1 = bw_box(
    "moof",
    bw_box("mfhd", bw_be32(0) + bw_be32(1)) +
    bw_traf(1, 0L, [811, 512, 512], pay_v1.to_int()) +
    bw_traf(2, 0L, [1024, 1024, 1024, 1024], pay_a1.to_int()),
  )
  let mut m2 = bw_box("mfhd", bw_be32(0) + bw_be32(2)) +
    bw_traf(1, 1835L, [512, 512], pay_v2.to_int()) +
    bw_traf(2, 4096L, [88], pay_a2.to_int())
  if pad > 0L {
    m2 = m2 + bw_box("free", bw_zeros(pad.to_int()))
  }
  let moof2 = bw_box("moof", m2)
  let mdat = bw_box("mdat", bw_zeros(40))
  ftyp + moov + moof1 + moof2 + mdat
}

///|
/// 记录每次读的白盒 reader
struct BwReader {
  data : Bytes
  calls : Array[(Int64, Int32, Int32)]
}

///|
impl Reader for BwReader with fn length(self) -> Int64 {
  self.data.length().to_int64()
}

///|
impl Reader for BwReader with fn read(self, at~ : Int64, len~ : Int32) -> Bytes raise ReaderError {
  let got = MemoryReader::from_bytes(self.data).read(at~, len~)
  self.calls.push((at, len, got.length()))
  got
}

///|
/// 跑一遍遍历，返回 (layout, reader)
async fn bw_walk(
  data : Bytes,
  budget_left~ : Int64 = 67108864L,
) -> (IsoLayout, BwReader) raise ReaderError {
  let layout = iso_layout_default()
  let rd : BwReader = { data, calls: [], }
  probe_walk(rd, data.length().to_int64(), layout, { left: budget_left, })
  (layout, rd)
}

///|
async test "bw1）默认预算：只有「顶层盒头 16 字节」与「moov/moof 体窗口」两类读、恰 8 次（mdat 不另读：8 字节盒头的 16 字节窗口会连带取到前 8 字节载荷，只用来定位、不解析）；标记齐、跨度 2859/12800" {
  let (layout, rd) = bw_walk(bw_file())
  let ftyp_len = 8L + 4L + 4L + 4L
  let moov_len = bw_moov().length().to_int64()
  let moov_body = moov_len - 8L
  assert_eq(rd.calls[0], (0L, 16, 16), msg="ftyp 盒头")
  assert_eq(rd.calls[1], (ftyp_len, 16, 16), msg="moov 盒头")
  assert_eq(
    rd.calls[2],
    (ftyp_len + 8L, moov_body.to_int(), moov_body.to_int()),
    msg="moov 体一次读全",
  )
  let m1_start = ftyp_len + moov_len
  assert_eq(rd.calls[3], (m1_start, 16, 16), msg="moof1 盒头")
  assert_eq(rd.calls[4].2, rd.calls[4].1, msg="moof1 体读全")
  assert_true(rd.calls[4].0 == m1_start + 8L, msg="moof1 体起点")
  let m2_start = m1_start + 8L + rd.calls[4].2.to_int64()
  assert_eq(rd.calls[5], (m2_start, 16, 16), msg="moof2 盒头")
  assert_eq(rd.calls[6].2, rd.calls[6].1, msg="moof2 体读全")
  assert_true(rd.calls[6].0 == m2_start + 8L, msg="moof2 体起点")
  let md_start = m2_start + 8L + rd.calls[6].2.to_int64()
  assert_eq(rd.calls[7], (md_start, 16, 16), msg="mdat 盒头")
  assert_eq(
    rd.calls.length(),
    8,
    msg="恰 8 次读：五个盒头 + 三个体窗口；mdat 不另读（盒头 16 字节窗口连带取到前 8 字节载荷，只定位不解析）",
  )
  assert_true(layout.top_exact_eof && !layout.top_truncated)
  assert_false(layout.moov_unread || layout.moof_unread)
  assert_eq(layout.frag_times.length(), 4)
  assert_eq(
    iso_frag_presentation_span(layout),
    Duration::make(units=2859, timescale=12800),
  )
}

///|
async test "bw2）moof 读窗上限：第二个 moof 体补到 1048576 → 读全、跨度照给；补到 1048577 → 只读到 1048576、moof_unread、留空；请求序列形状不变（仍 8 次）" {
  let (ok, rd_ok) = bw_walk(bw_file(moof2_pad_to=1048576L))
  assert_false(ok.moof_unread)
  assert_true(ok.top_exact_eof)
  assert_eq(
    iso_frag_presentation_span(ok),
    Duration::make(units=2859, timescale=12800),
  )
  assert_eq(rd_ok.calls.length(), 8)
  let (over, rd_over) = bw_walk(bw_file(moof2_pad_to=1048577L))
  assert_eq(
    rd_over.calls[6],
    (rd_over.calls[6].0, 1048576, 1048576),
    msg="第二个 moof 体只读到上限",
  )
  assert_true(over.moof_unread, msg="体比读到的多 1 字节 → 没读全")
  assert_eq(iso_frag_presentation_span(over), None)
  assert_eq(rd_over.calls.length(), 8, msg="请求次数不变")
}

///|
async test "bw3）预算：默认 → 8 次读全；预算 = 全部读量 → 照给；少 8 字节（最后那个 16 字节盒头窗口只拿到 8）→ 照给；少 9 字节 → 盒头读不满、提前停、没到尾 → 留空；预算落在最后一个 moof 体差 1 字节 → moof_unread → 留空；预算 0 → 一次读都没有、全空" {
  let data = bw_file()
  let (_, rd) = bw_walk(data)
  // 全部读量（按实际读到的字节数算）
  let mut total = 0L
  let mut i = 0
  while i < rd.calls.length() {
    total = total + rd.calls[i].2.to_int64()
    i = i + 1
  }
  // 到最后一个 moof 体为止（含）的读量
  let mut upto_moof2_body = 0L
  i = 0
  while i <= 6 {
    upto_moof2_body = upto_moof2_body + rd.calls[i].2.to_int64()
    i = i + 1
  }
  let (exact, _) = bw_walk(data, budget_left=total)
  assert_true(exact.top_exact_eof && !exact.moof_unread)
  assert_eq(
    iso_frag_presentation_span(exact),
    Duration::make(units=2859, timescale=12800),
    msg="预算恰够 → 照给",
  )
  let (less8, rd8) = bw_walk(data, budget_left=total - 8L)
  assert_eq(
    rd8.calls[7],
    (rd8.calls[7].0, 8, 8),
    msg="最后的盒头窗口只要到 8 字节",
  )
  assert_eq(
    iso_frag_presentation_span(less8),
    Duration::make(units=2859, timescale=12800),
    msg="盒头 8 字节仍够解析 → 照给",
  )
  let (less9, rd9) = bw_walk(data, budget_left=total - 9L)
  assert_eq(
    rd9.calls[7],
    (rd9.calls[7].0, 7, 7),
    msg="最后的盒头窗口只拿到 7 字节",
  )
  assert_false(
    less9.top_exact_eof,
    msg="盒头读不满 → 遍历提前停，不置确切 EOF",
  )
  assert_eq(iso_frag_presentation_span(less9), None, msg="留空")
  let (short_moof, rd_m) = bw_walk(data, budget_left=upto_moof2_body - 1L)
  assert_eq(
    rd_m.calls[6].2.to_int(),
    rd.calls[6].2.to_int() - 1,
    msg="最后一个 moof 体差 1 字节",
  )
  assert_true(short_moof.moof_unread, msg="→ moof 没读全")
  assert_eq(iso_frag_presentation_span(short_moof), None)
  let (zero, rd0) = bw_walk(data, budget_left=0L)
  assert_eq(rd0.calls.length(), 0, msg="预算 0 → 一次读都不发")
  assert_false(zero.top_exact_eof)
  assert_eq(iso_frag_presentation_span(zero), None)
}

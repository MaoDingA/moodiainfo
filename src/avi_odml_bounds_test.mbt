// avi_odml_bounds_test.mbt — avi_odml1：AVI 每声道采样数的续段容量、流归属与容量核补漏（黑盒，只走公开 probe）。
// 每条用带逐次记录的内存 Reader（OdReader：每次 read 记「at:want:give」），改前（N 原产品，见 before/ 副本日志）与改后各跑一遍、
// 日志逐条比对：产品不得多一次 Reader 调用。夹具按真实偏移稀疏布置，AVIX 续段头 + 体按真实偏移排，各层长度互相核验。
// 续段声明口径（08:44 校核后修正构造，首败与原构造见 21/22 日志）：declared = AVIX 4 + LIST 头与类型 12 + NNwb 块头 8 + body + 奇数补齐。
// 期望：续段物理容量合计不够 → null（尾巴 / JUNK / idx1 不算）；跨段容量够 → 按声明；64 段正好到 EOF 可算、65 段缺证 → null；
// 无头 strl 占着流号时块名按真实流号找，展示 id 照旧紧排；movi 里非空 LIST rec → 结构没看全，分组按未知容量算，不猜；
// 可见的别轨 / JUNK 字节不贡献本轨上限，已读本轨块头与填充不重复计；直接块走完连下一个块头都装不下 → 没有回退总量。

///|
struct OdReader {
  length : Int64
  gen : (Int64, Int32) -> Bytes
  trace : Array[String]
  mut bytes : Int64
}

///|
impl @moodiainfo.Reader for OdReader with fn length(self : OdReader) -> Int64 raise @moodiainfo.ReaderError {
  self.length
}

///|
impl @moodiainfo.Reader for OdReader with fn read(
  self : OdReader,
  at~ : Int64,
  len~ : Int32,
) -> Bytes raise @moodiainfo.ReaderError {
  let n = if at + len.to_int64() > self.length {
    (self.length - at).to_int()
  } else {
    len
  }
  let out = if n <= 0 { b"" } else { (self.gen)(at, n) }
  self.trace.push("\{at}:\{len}:\{out.length()}")
  self.bytes = self.bytes + out.length().to_int64()
  out
}

///|
/// 稀疏内容 + 逐次记录：chunks 之外全 0
fn od_sparse(length~ : Int64, chunks~ : Array[(Int64, Bytes)]) -> OdReader {
  {
    length,
    gen: fn(at, n) {
      Bytes::makei(n, fn(i) {
        let p = at + i.to_int64()
        let mut b = b'\x00'
        for (off, bs) in chunks {
          let k = p - off
          if k >= 0L && k < bs.length().to_int64() {
            b = bs[k.to_int()]
          }
        }
        b
      })
    },
    trace: [],
    bytes: 0L,
  }
}

///|
struct OdSeg {
  // AVIX 续段声明长度（含 "AVIX" 4 字节）；续段体 = declared − 4
  declared : Int64
  // 续段体里真实给出的前缀（RIFF AVIX 头之后的字节；其余稀疏 0）
  body_real : Bytes
}

///|
struct OdLayout {
  segs : Array[(Int64, Bytes)]
  payload_start : Int64
  idx1_off : Int64
  idx1_end : Int64
  // 每个续段的起点（与 conts 同序）
  seg_at : Array[Int64]
  total : Int64
}

///|
/// 首段：RIFF（声明按完整布局）+ hdrl + LIST movi（子块按真实偏移：块头 + 前 16 B 真实）+ idx1；
/// 之后逐个 AVIX 续段（头 + 体前缀真实，按「8 + 声明 + 奇数补齐」排开）；tail 为最后一段之外的全 0 尾巴。
/// 夹具自检：每个续段的真实前缀不超出它自己的声明体（allow_malformed 只给登记畸形用）。
fn od_build(
  streams~ : Array[Bytes],
  chunks~ : Array[BndChunk],
  conts~ : Array[OdSeg] = [],
  tail~ : Int64 = 0L,
  movi_declared_override~ : Int64 = -1L,
  hdrl_extra~ : Bytes = b"",
  allow_malformed~ : Bool = false,
) -> OdLayout raise {
  let n = streams.length()
  let avih = av_chunk(
    b"avih",
    av_avih(
      usec_per_frame=40000L,
      total_frames=50L,
      streams=n.to_int64(),
      width=320L,
      height=240L,
    ),
  )
  let mut strls = b""
  for s in streams {
    strls = strls + av_list(b"strl", s)
  }
  let hdrl = av_list(b"hdrl", avih + strls + hdrl_extra)
  let payload_start = 12L + hdrl.length().to_int64() + 12L
  let segs : Array[(Int64, Bytes)] = []
  let mut cur = payload_start
  for c in chunks {
    let body_real = if c.declared < 16L {
      wv_zeros(c.declared.to_int())
    } else {
      wv_zeros(16)
    }
    segs.push((cur, c.fcc + av_le32(c.declared) + body_real))
    let padded = if (c.declared & 1L) == 1L {
      c.declared + 1L
    } else {
      c.declared
    }
    cur = cur + 8L + padded
  }
  let idx1 = av_chunk(b"idx1", wv_zeros(n * 16))
  let idx1_off = cur
  let idx1_end = idx1_off + idx1.length().to_int64()
  let movi_declared = if movi_declared_override < 0L {
    4L + (idx1_off - payload_start)
  } else {
    movi_declared_override
  }
  let riff_declared = idx1_end - 8L
  let head = b"RIFF" +
    av_le32(riff_declared) +
    b"AVI " +
    hdrl +
    b"LIST" +
    av_le32(movi_declared) +
    b"movi"
  segs.push((0L, head))
  segs.push((idx1_off, idx1))
  let seg_at : Array[Int64] = []
  let mut at = idx1_end + (idx1_end & 1L)
  for s in conts {
    if !allow_malformed {
      // 各层长度互相核验：真实前缀 ≤ 续段体 = declared − 4
      assert_true(s.body_real.length().to_int64() <= s.declared - 4L)
    }
    seg_at.push(at)
    segs.push((at, b"RIFF" + av_le32(s.declared) + b"AVIX" + s.body_real))
    let padded = if (s.declared & 1L) == 1L {
      s.declared + 1L
    } else {
      s.declared
    }
    at = at + 8L + padded
  }
  { segs, payload_start, idx1_off, idx1_end, seg_at, total: at + tail, }
}

///|
fn od_audio(length~ : Int64 = 96000L) -> Bytes {
  aps_strl(
    rate=48000L,
    length~,
    sample_size=2L,
    fmt=aps_fmt(tag=1, channels=1, rate=48000L, bits=16),
  )
}

///|
/// 续段体前缀：LIST movi + 「01wb」块头（声明 body）；外层声明 = AVIX 4 + LIST 12 + 块头 8 + body + 奇数补齐
fn od_seg_wb(body~ : Int64) -> OdSeg {
  let pad = if (body & 1L) == 1L { 1L } else { 0L }
  {
    declared: 4L + 12L + 8L + body + pad,
    body_real: b"LIST" +
    av_le32(4L + 8L + body + pad) +
    b"movi" +
    b"01wb" +
    av_le32(body) +
    wv_zeros(16),
  }
}

///|
/// 续段体前缀：LIST movi 空（声明 16 = AVIX 4 + LIST 12）
fn od_seg_empty() -> OdSeg {
  { declared: 16L, body_real: b"LIST" + av_le32(4L) + b"movi", }
}

///|
fn od_trace(r : OdReader) -> String {
  let parts : Array[String] = []
  for t in r.trace {
    parts.push(t)
  }
  "\{parts.join(" ")} total=\{r.bytes}"
}

///|
/// O1 首段空 movi + 续段只有 12 B 头（declared 4，无体）→ 物理容量 0 → null（声明 96000）
async test "O1 续段只有 12 B 头 + 首段空 → null" {
  let l = od_build(
    streams=[aps_video(), od_audio(length=96000L)],
    chunks=[],
    conts=[{ declared: 4L, body_real: b"", }],
    movi_declared_override=4L,
  )
  let r = od_sparse(length=l.total, chunks=l.segs)
  let rep = @moodiainfo.probe(r)
  println("O1 trace：\{od_trace(r)}")
  assert_eq(aps_json_samples(rep), ["null"])
}

///|
/// O2a 首段很小（01wb 1000）+ 续段完整但只是空 movi → 合计不够 192000 → null
async test "O2a 首段 1000 B + 续段空 movi → null" {
  let l = od_build(
    streams=[aps_video(), od_audio(length=96000L)],
    chunks=[{ fcc: b"00dc", declared: 4L, }, { fcc: b"01wb", declared: 1000L, }],
    conts=[od_seg_empty()],
  )
  let r = od_sparse(length=l.total, chunks=l.segs)
  let rep = @moodiainfo.probe(r)
  println("O2a trace：\{od_trace(r)}")
  assert_eq(aps_json_samples(rep), ["null"])
}

///|
/// O2b 同上，声明 0x40000000 → null
async test "O2b 首段 1000 B + 续段空 movi，声明 0x40000000 → null" {
  let l = od_build(
    streams=[aps_video(), od_audio(length=0x40000000L)],
    chunks=[{ fcc: b"01wb", declared: 1000L, }],
    conts=[od_seg_empty()],
  )
  let r = od_sparse(length=l.total, chunks=l.segs)
  let rep = @moodiainfo.probe(r)
  println("O2b trace：\{od_trace(r)}")
  assert_eq(aps_json_samples(rep), ["null"])
}

///|
/// O3 真实跨段容量足：首段 01wb 96000 B + 续段 01wb 96000 B → 合计 192000 → 按声明报 96000
async test "O3 首段 96000 B + 续段 96000 B → 96000" {
  let l = od_build(
    streams=[aps_video(), od_audio(length=96000L)],
    chunks=[{ fcc: b"01wb", declared: 96000L, }],
    conts=[od_seg_wb(body=96000L)],
  )
  assert_eq(l.seg_at[0], l.idx1_end)
  assert_eq(l.idx1_off, l.payload_start + 8L + 96000L)
  let r = od_sparse(length=l.total, chunks=l.segs)
  let rep = @moodiainfo.probe(r)
  println("O3 trace：\{od_trace(r)}")
  assert_eq(aps_json_samples(rep), ["96000"])
}

///|
/// O4 大尾巴不算：首段 1000 + 续段空 + 文件后缀 1 MiB 全 0（不是 RIFF AVIX）→ null
async test "O4 首段 1000 + 续段空 + 1 MiB 尾巴 → null" {
  let l = od_build(
    streams=[aps_video(), od_audio(length=96000L)],
    chunks=[{ fcc: b"01wb", declared: 1000L, }],
    conts=[od_seg_empty()],
    tail=1048576L,
  )
  let r = od_sparse(length=l.total, chunks=l.segs)
  let rep = @moodiainfo.probe(r)
  println("O4 trace：\{od_trace(r)}")
  assert_eq(aps_json_samples(rep), ["null"])
}

///|
/// O5a 多段：首段 1000 + 续段 A 空 + 续段 B 01wb 96000 → 合计 97000 → null
async test "O5a 多段：合计不够 → null" {
  let l = od_build(
    streams=[aps_video(), od_audio(length=96000L)],
    chunks=[{ fcc: b"01wb", declared: 1000L, }],
    conts=[od_seg_empty(), od_seg_wb(body=96000L)],
  )
  let r = od_sparse(length=l.total, chunks=l.segs)
  let rep = @moodiainfo.probe(r)
  println("O5a trace：\{od_trace(r)}")
  assert_eq(aps_json_samples(rep), ["null"])
}

///|
/// O5b 多段：首段 1000 + 续段空 + 续段 01wb 191000 → 1000 + 191000 = 192000（续段扣 LIST 头与 NNwb 头后正好）→ 96000
async test "O5b 多段：1000 + 191000 → 96000" {
  let l = od_build(
    streams=[aps_video(), od_audio(length=96000L)],
    chunks=[{ fcc: b"01wb", declared: 1000L, }],
    conts=[od_seg_empty(), od_seg_wb(body=191000L)],
  )
  let r = od_sparse(length=l.total, chunks=l.segs)
  let rep = @moodiainfo.probe(r)
  println("O5b trace：\{od_trace(r)}")
  assert_eq(aps_json_samples(rep), ["96000"])
}

///|
/// O5c 多段：1000 + 190998 → 191998 不够 → null（与 O5b 正反对照：差 2 字节）
async test "O5c 多段：1000 + 190998 → null" {
  let l = od_build(
    streams=[aps_video(), od_audio(length=96000L)],
    chunks=[{ fcc: b"01wb", declared: 1000L, }],
    conts=[od_seg_empty(), od_seg_wb(body=190998L)],
  )
  let r = od_sparse(length=l.total, chunks=l.segs)
  let rep = @moodiainfo.probe(r)
  println("O5c trace：\{od_trace(r)}")
  assert_eq(aps_json_samples(rep), ["null"])
}

///|
/// O6m 畸形登记：续段声明 21（体 17）却拼入 20 字节体前缀，越过下一段起点 2 B——只作畸形输入登记，不是合格正例。
/// 产品看不到前缀越界：第一续段声明 21 贡献 0，结果由第二续段（01wb 191000）决定 → 与 O5b 同为 96000；改前（N）也是 96000
async test "O6m 畸形登记：续段声明 21 只余 17 B 体却放 20 B 前缀 → 结果由第二续段决定 96000（不作正例）" {
  let l = od_build(
    streams=[aps_video(), od_audio(length=96000L)],
    chunks=[{ fcc: b"01wb", declared: 1000L, }],
    conts=[
      {
        declared: 21L,
        body_real: b"LIST" + av_le32(13L) + b"movi" + b"01wb" + av_le32(1L),
      },
      od_seg_wb(body=191000L),
    ],
    allow_malformed=true,
  )
  // 下一段起点按 8 + 21 + 1 补齐走；畸形前缀 20 B 越过下一段起点 2 B（登记）
  assert_eq(l.seg_at[1], l.seg_at[0] + 30L)
  assert_true(l.seg_at[0] + 12L + 20L > l.seg_at[1])
  let r = od_sparse(length=l.total, chunks=l.segs)
  let rep = @moodiainfo.probe(r)
  println("O6m trace：\{od_trace(r)}")
  assert_eq(aps_json_samples(rep), ["96000"])
}

///|
/// O6c 合格奇数：续段内 01wb 191001（奇数补齐 1）→ 续段声明 = 24 + 191001 + 1，前缀不越界；1000 + 191002 ≥ 192000 → 96000
async test "O6c 续段内奇数块 191001（补齐）→ 96000" {
  let l = od_build(
    streams=[aps_video(), od_audio(length=96000L)],
    chunks=[{ fcc: b"01wb", declared: 1000L, }],
    conts=[od_seg_wb(body=191001L)],
  )
  assert_eq(l.seg_at[0], l.idx1_end)
  assert_eq(l.total, l.seg_at[0] + 8L + 24L + 191001L + 1L)
  let r = od_sparse(length=l.total, chunks=l.segs)
  let rep = @moodiainfo.probe(r)
  println("O6c trace：\{od_trace(r)}")
  assert_eq(aps_json_samples(rep), ["96000"])
}

///|
/// O6d 合格奇数反例：续段内 01wb 190997 → 1000 + 190998 不够 → null
async test "O6d 续段内奇数块 190997 → null" {
  let l = od_build(
    streams=[aps_video(), od_audio(length=96000L)],
    chunks=[{ fcc: b"01wb", declared: 1000L, }],
    conts=[od_seg_wb(body=190997L)],
  )
  let r = od_sparse(length=l.total, chunks=l.segs)
  let rep = @moodiainfo.probe(r)
  println("O6d trace：\{od_trace(r)}")
  assert_eq(aps_json_samples(rep), ["null"])
}

///|
/// 多段构造：n 个续段各 01wb 3000 B（续段上界各 3000）；首段 01wb 1000
fn od_many(n : Int32) -> OdLayout raise {
  let conts : Array[OdSeg] = []
  let mut i = 0
  while i < n {
    conts.push(od_seg_wb(body=3000L))
    i = i + 1
  }
  od_build(
    streams=[aps_video(), od_audio(length=96000L)],
    chunks=[{ fcc: b"01wb", declared: 1000L, }],
    conts~,
  )
}

///|
/// O7a 63 段（未到上限）：1000 + 63 × 3000 = 190000 不够 → null
async test "O7a 63 段合计不够 → null" {
  let l = od_many(63)
  let r = od_sparse(length=l.total, chunks=l.segs)
  let rep = @moodiainfo.probe(r)
  println("O7a trace：\{od_trace(r)}")
  assert_eq(aps_json_samples(rep), ["null"])
}

///|
/// O7b 64 段正好到文件尾（可证没有第 65 段）：1000 + 64 × 3000 = 193000 够 → 96000（不一律清空）
async test "O7b 64 段到 EOF 合计够 → 96000" {
  let l = od_many(64)
  assert_eq(l.total, l.seg_at[63] + 8L + 24L + 3000L)
  let r = od_sparse(length=l.total, chunks=l.segs)
  let rep = @moodiainfo.probe(r)
  println("O7b trace：\{od_trace(r)}")
  assert_eq(aps_json_samples(rep), ["96000"])
}

///|
/// O7c 65 段：读到上限 64 后还有未核段 → 上界缺证 → null
async test "O7c 65 段（第 65 段未核）→ 缺证 null" {
  let l = od_many(65)
  let r = od_sparse(length=l.total, chunks=l.segs)
  let rep = @moodiainfo.probe(r)
  println("O7c trace：\{od_trace(r)}")
  assert_eq(aps_json_samples(rep), ["null"])
}

///|
/// O8a 头窗里可见的 JUNK 不贡献本轨上限：JUNK 100000 + 01wb 100000 → 可用 200020 − JUNK 100008 − 块头 → 192000 装不下 → null
async test "O8a 可见 JUNK 不算本轨容量 → null" {
  let l = od_build(streams=[aps_video(), od_audio(length=96000L)], chunks=[
    { fcc: b"JUNK", declared: 100000L, },
    { fcc: b"01wb", declared: 100000L, },
  ])
  let r = od_sparse(length=l.total, chunks=l.segs)
  let rep = @moodiainfo.probe(r)
  println("O8a trace：\{od_trace(r)}")
  assert_eq(aps_json_samples(rep), ["null"])
}

///|
/// O8b JUNK 100000 + 01wb 192000 → 可用 292028 − 100008 − 8 − 8 够 → 96000
async test "O8b JUNK 100000 + 01wb 192000 → 96000" {
  let l = od_build(streams=[aps_video(), od_audio(length=96000L)], chunks=[
    { fcc: b"JUNK", declared: 100000L, },
    { fcc: b"01wb", declared: 192000L, },
  ])
  let r = od_sparse(length=l.total, chunks=l.segs)
  let rep = @moodiainfo.probe(r)
  println("O8b trace：\{od_trace(r)}")
  assert_eq(aps_json_samples(rep), ["96000"])
}

///|
/// O9 直接块走完连下一个块头都装不下：00dc 4 + 01wb 191997（奇数补 1）+ 剩 2 B → 没有「回退总量」：只按 01wb 声明体核 → null
async test "O9 剩余 2 B 装不下块头 → 不回退总量 → null" {
  let l = od_build(
    streams=[aps_video(), od_audio(length=96000L)],
    chunks=[
      { fcc: b"00dc", declared: 4L, },
      { fcc: b"01wb", declared: 191997L, },
    ],
    movi_declared_override=4L + 12L + 8L + 191997L + 1L + 2L,
  )
  let r = od_sparse(length=l.total, chunks=l.segs)
  let rep = @moodiainfo.probe(r)
  println("O9 trace：\{od_trace(r)}")
  assert_eq(aps_json_samples(rep), ["null"])
}

///|
/// rec 夹具：movi = LIST rec（声明 4 + 8 + rec_body；体内 01wb 声明 rec_body）+ 直接 01wb direct
fn od_rec_build(
  rec_body~ : Int64,
  direct~ : Int64,
  conts~ : Array[OdSeg] = [],
) -> OdLayout raise {
  let l = od_build(
    streams=[aps_video(), od_audio(length=96000L)],
    chunks=[
      { fcc: b"LIST", declared: 4L + 8L + rec_body, },
      { fcc: b"01wb", declared: direct, },
    ],
    conts~,
  )
  // rec 体内前 16 B：rec + 01wb 块头（真实偏移）
  let segs = l.segs
  let mut k = 0
  let mut done = false
  while k < segs.length() {
    let off = segs[k].0
    if !done && off == l.payload_start {
      segs[k] = (
        off,
        b"LIST" +
        av_le32(4L + 8L + rec_body) +
        b"rec " +
        b"01wb" +
        av_le32(rec_body) +
        wv_zeros(12),
      )
      done = true
    }
    k = k + 1
  }
  assert_true(done)
  { ..l, segs, }
}

///|
/// O10a 非空 LIST rec（100000，归属不明）+ 直接 01wb 91992：可证 = 分组上界 100000 + 其后未知（8 + 91992 − 8）= 191992 < 192000 → null
async test "O10a 非空 rec + 直接 01wb 91992 → 按未知容量口径不够 → null" {
  let l = od_rec_build(rec_body=100000L, direct=91992L)
  let r = od_sparse(length=l.total, chunks=l.segs)
  let rep = @moodiainfo.probe(r)
  println("O10a trace：\{od_trace(r)}")
  assert_eq(aps_json_samples(rep), ["null"])
}

///|
/// O10b 同上，直接 01wb 92000 → 100000 + (8 + 92000 − 8) = 192000 → 96000（分组仍按未知上界，不猜归属）
async test "O10b 非空 rec + 直接 01wb 92000 → 96000" {
  let l = od_rec_build(rec_body=100000L, direct=92000L)
  let r = od_sparse(length=l.total, chunks=l.segs)
  let rep = @moodiainfo.probe(r)
  println("O10b trace：\{od_trace(r)}")
  assert_eq(aps_json_samples(rep), ["96000"])
}

///|
/// O10c 首段只有 rec（无本轨直接块）+ 续段 01wb 92000：可证 = 99988 + 92000 = 191988 → null
async test "O10c 首段无本轨块只有 rec + 续段 91992 → 100000 + 91992 不够 → null" {
  let l = od_build(
    streams=[aps_video(), od_audio(length=96000L)],
    chunks=[{ fcc: b"LIST", declared: 4L + 8L + 100000L, }],
    conts=[od_seg_wb(body=91992L)],
  )
  let segs = l.segs
  let mut k = 0
  while k < segs.length() {
    let off = segs[k].0
    if off == l.payload_start {
      segs[k] = (
        off,
        b"LIST" +
        av_le32(4L + 8L + 100000L) +
        b"rec " +
        b"01wb" +
        av_le32(100000L) +
        wv_zeros(12),
      )
    }
    k = k + 1
  }
  let r = od_sparse(length=l.total, chunks=segs)
  let rep = @moodiainfo.probe(r)
  println("O10c trace：\{od_trace(r)}")
  assert_eq(aps_json_samples(rep), ["null"])
}

///|
/// O10d 首段只有 rec + 续段 01wb 92012 → 99988 + 92012 = 192000 → 96000
async test "O10d 首段无本轨块只有 rec + 续段 92000 → 100000 + 92000 = 192000 → 96000" {
  let l = od_build(
    streams=[aps_video(), od_audio(length=96000L)],
    chunks=[{ fcc: b"LIST", declared: 4L + 8L + 100000L, }],
    conts=[od_seg_wb(body=92000L)],
  )
  let segs = l.segs
  let mut k = 0
  while k < segs.length() {
    let off = segs[k].0
    if off == l.payload_start {
      segs[k] = (
        off,
        b"LIST" +
        av_le32(4L + 8L + 100000L) +
        b"rec " +
        b"01wb" +
        av_le32(100000L) +
        wv_zeros(12),
      )
    }
    k = k + 1
  }
  let r = od_sparse(length=l.total, chunks=segs)
  let rep = @moodiainfo.probe(r)
  println("O10d trace：\{od_trace(r)}")
  assert_eq(aps_json_samples(rep), ["96000"])
}

///|
/// O11a 流归属：前置一个只有 JUNK 的无头 strl（占流号 0），真实音轨是流 1 → 块名按「01wb」找 → 96000；展示 id 仍是 1（紧排）
async test "O11a 无头 strl 占流号：01wb 真实流号 → 96000，id 仍 1" {
  let headless = av_chunk(b"JUNK", wv_zeros(8))
  let l = od_build(streams=[headless, od_audio(length=96000L)], chunks=[
    { fcc: b"01wb", declared: 192000L, },
  ])
  let r = od_sparse(length=l.total, chunks=l.segs)
  let rep = @moodiainfo.probe(r)
  println("O11a trace：\{od_trace(r)}")
  let a = aps_audios(rep)
  assert_eq(a.length(), 1)
  assert_eq(a[0].id, 1)
  assert_eq(a[0].samples, Some(96000L))
}

///|
/// O11b 同头，movi 只有「00wb」（属于无头流的流号）→ 本轨没有块 → null
async test "O11b 只有 00wb（别的流号）→ null，id 仍 1" {
  let headless = av_chunk(b"JUNK", wv_zeros(8))
  let l = od_build(streams=[headless, od_audio(length=96000L)], chunks=[
    { fcc: b"00wb", declared: 192000L, },
  ])
  let r = od_sparse(length=l.total, chunks=l.segs)
  let rep = @moodiainfo.probe(r)
  println("O11b trace：\{od_trace(r)}")
  let b = aps_audios(rep)
  assert_eq(b.length(), 1)
  assert_eq(b[0].id, 1)
  assert_eq(b[0].samples, None)
}

///|
/// O12 头窗外的 movi：hdrl 里塞一个 600 B JUNK，movi 载荷起点 > 512 → 首窗切片为空（Int64 先判范围）→ 只核容量 → 96000
async test "O12 movi 起点在头窗外 → 切片为空、不越界 → 按容量 96000" {
  let l = od_build(
    streams=[aps_video(), od_audio(length=96000L)],
    chunks=[{ fcc: b"01wb", declared: 192000L, }],
    hdrl_extra=av_chunk(b"JUNK", wv_zeros(600)),
  )
  assert_true(l.payload_start > 512L)
  let r = od_sparse(length=l.total, chunks=l.segs)
  let rep = @moodiainfo.probe(r)
  println("O12 trace：\{od_trace(r)}")
  assert_eq(aps_json_samples(rep), ["96000"])
}

///|
/// O13a 首段无本轨块（只有 00dc 4 B，链看全）+ 续段 01wb 192000 → 续段上界 192000 够 → 96000
async test "O13a 首段无本轨块 + 续段 192000 → 96000" {
  let la = od_build(
    streams=[aps_video(), od_audio(length=96000L)],
    chunks=[{ fcc: b"00dc", declared: 4L, }],
    conts=[od_seg_wb(body=192000L)],
  )
  let ra = od_sparse(length=la.total, chunks=la.segs)
  let repa = @moodiainfo.probe(ra)
  println("O13a trace：\{od_trace(ra)}")
  assert_eq(aps_json_samples(repa), ["96000"])
}

///|
/// O13b 首段无本轨块 + 续段 191998 → 191998 不够 → null
async test "O13b 首段无本轨块 + 续段 191998 → null" {
  let lb = od_build(
    streams=[aps_video(), od_audio(length=96000L)],
    chunks=[{ fcc: b"00dc", declared: 4L, }],
    conts=[od_seg_wb(body=191998L)],
  )
  let rb = od_sparse(length=lb.total, chunks=lb.segs)
  let repb = @moodiainfo.probe(rb)
  println("O13b trace：\{od_trace(rb)}")
  assert_eq(aps_json_samples(repb), ["null"])
}

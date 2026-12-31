///|
// AVI 测试专用记录 Reader（黑盒）：每次 read 记 (at, 请求 len, 实回 len)，稀疏内容按绝对偏移放块，
// 可指定某个偏移的读取只回 cap 字节（续段头实回短）、或第 N 次读取抛 I/O。只验证探测逻辑在 64 位偏移上的正确性与读量有界。
// 夹具自包含，只用公开接口；助手 av_* / avw_zeros 在 avi_test.mbt / avi_wbtest.mbt 之外的黑盒文件里各自定义。

///|
struct AviRec {
  at : Int64
  want : Int32
  got : Int32
}

///|
struct AviRecReader {
  length : Int64
  chunks : Array[(Int64, Bytes)]
  log : Array[AviRec]
  // 只对这个偏移的读取限 cap 字节（-1 = 不限；0 = 回 0 字节）
  mut short_at : Int64
  mut short_cap : Int32
  // 第几次读取时抛 I/O 错误（0 表示从不）
  fail_at_read : Int32
  // 对这个偏移的读取抛 I/O（-1 = 不抛）
  mut fail_at : Int64
}

///|
fn avr_new(length~ : Int64, chunks~ : Array[(Int64, Bytes)]) -> AviRecReader {
  {
    length,
    chunks,
    log: [],
    short_at: -1L,
    short_cap: -1,
    fail_at_read: 0,
    fail_at: -1L,
  }
}

///|
impl @moodiainfo.Reader for AviRecReader with fn length(self : AviRecReader) -> Int64 raise @moodiainfo.ReaderError {
  self.length
}

///|
impl @moodiainfo.Reader for AviRecReader with fn read(
  self : AviRecReader,
  at~ : Int64,
  len~ : Int32,
) -> Bytes raise @moodiainfo.ReaderError {
  if (
      self.fail_at_read > 0 &&
      self.log.length() == self.fail_at_read.to_int() - 1
    ) ||
    at == self.fail_at {
    raise @moodiainfo.ReaderError::Io(source="virtual read failure")
  }
  let mut n = @moodiainfo.readable_count(length=self.length, at~, len~)
  if at == self.short_at && self.short_cap >= 0 && n > self.short_cap {
    n = self.short_cap
  }
  let out = Bytes::makei(n, fn(i) { avr_byte(self, at + i.to_int64()) })
  self.log.push({ at, want: len, got: n, })
  out
}

///|
fn avr_byte(r : AviRecReader, p : Int64) -> Byte {
  for (off, b) in r.chunks {
    let i = p - off
    if i >= 0L && i < b.length().to_int64() {
      return b[i.to_int()]
    }
  }
  b'\x00'
}

///|
/// 不记日志地核对虚拟内容（独立验算偏移）
fn avr_peek(r : AviRecReader, at : Int64, n : Int32) -> Bytes {
  Bytes::makei(n, fn(i) { avr_byte(r, at + i.to_int64()) })
}

///|
/// 所有记录的读取（跳过前 skip 次，即头窗口）是否都恰好落在这几个允许的半开区间里、且实回 = 请求；
/// 返回违规描述（空 = 全合规）。
fn avr_violations(
  r : AviRecReader,
  skip~ : Int32,
  allowed~ : Array[(Int64, Int64)],
) -> Array[String] {
  let out : Array[String] = []
  let mut i = skip
  while i < r.log.length() {
    let e = r.log[i]
    let mut inside = false
    for a in allowed {
      if e.at >= a.0 && e.at + e.got.to_int64() <= a.1 {
        inside = true
      }
    }
    let ok = e.got == e.want && inside
    if !ok {
      out.push(
        "read(\{e.at}, want \{e.want}, got \{e.got}) 不在允许区间 / 短读",
      )
    }
    i = i + 1
  }
  out
}

///|
/// 某个偏移上恰好一次、恰好 n 字节的读取
fn avr_exact_reads(r : AviRecReader, at : Int64, n : Int32) -> Int32 {
  let mut hits = 0
  for e in r.log {
    if e.at == at && e.want == n && e.got == n {
      hits = hits + 1
    }
  }
  hits
}

///|
fn avr_bytes(r : AviRecReader) -> Int64 {
  let mut total = 0L
  for e in r.log {
    total = total + e.got.to_int64()
  }
  total
}

///|
/// 首段 RIFF（avih 50 帧视频）+ JUNK 填满到 a1 的前缀：RIFF 长度 riff_size；JUNK 体 = riff_size − 4 − hdrl − 8 − 12
///（文件里 a1 − 12 处放 12 字节 LIST movi，所以 JUNK 体止于 a1 − 12）。返回 (前缀, a1)。
fn avr_first_segment(hdrl~ : Bytes, riff_size~ : Int64) -> (Bytes, Int64) raise {
  let junk_body = riff_size - 4L - hdrl.length().to_int64() - 8L - 12L
  assert_true(junk_body > 0L && junk_body < 0x100000000L)
  let prefix = b"RIFF" +
    av_le32(riff_size) +
    b"AVI " +
    hdrl +
    b"JUNK" +
    av_le32(junk_body)
  // 独立验算：前缀只到 JUNK 头结束；首段尾 = 8 + riff_size；JUNK 载荷 = [前缀长, a1 − 12)
  let a1 = 8L + riff_size
  assert_eq(prefix.length().to_int64(), 12L + hdrl.length().to_int64() + 8L)
  assert_eq(prefix.length().to_int64() + junk_body, a1 - 12L)
  (prefix, a1)
}

///|
/// 旧布局（avi2 及之前）：LIST movi 紧拼在 JUNK 头之后——按声明它落在 JUNK 载荷里
fn avr_old_layout(hdrl~ : Bytes, riff_size~ : Int64) -> (Bytes, Int64) {
  let junk_body = riff_size - 4L - hdrl.length().to_int64() - 8L - 12L
  let prefix = b"RIFF" +
    av_le32(riff_size) +
    b"AVI " +
    hdrl +
    b"JUNK" +
    av_le32(junk_body) +
    b"LIST" +
    av_le32(4L) +
    b"movi"
  (prefix, 8L + riff_size)
}

///|
fn avr_video() -> Bytes {
  av_chunk(
    b"strh",
    av_strh(fcc_type=b"vids", handler=b"H264", scale=1L, rate=25L, length=50L),
  ) +
  av_chunk(
    b"strf",
    av_strf_v(width=320L, height=240L, bitcount=24, compression=b"H264"),
  )
}

///|
/// 新布局（avi3）：前缀截到 JUNK 头结束；a1 − 12 放 12 字节 LIST movi；AVIX #1 长 0xFFFFFFF0、体内
/// "AVIX" 4 + LIST movi（声明 = 0xFFFFFFF0 − 12，正好填到段尾）；AVIX #2 长 16（体 = "AVIX" 4 + LIST movi 12），块 24。
/// 偏移独立验算：a1 = 8 + 0xFFFFFFF8 = 4294967296；a2 = a1 + 8 + 0xFFFFFFF0 = 8589934584；文件 = a2 + 24。
fn avr_new_layout(
  dmlh_total~ : Int64,
) -> (AviRecReader, Int64, Int64, Int64, Int64) raise {
  let hdrl = av_hdrl(
    avih=av_avih(usec_per_frame=40000L, total_frames=50L, streams=1L),
    streams=[avr_video()],
    dmlh_total~,
  )
  let (prefix, a1) = avr_first_segment(hdrl~, riff_size=0xFFFFFFF8L)
  assert_eq(a1, 4294967296L)
  let movi_tail = b"LIST" + av_le32(4L) + b"movi"
  assert_eq(movi_tail.length(), 12)
  let avix1_size = 0xFFFFFFF0L
  let avix1 = b"RIFF" +
    av_le32(avix1_size) +
    b"AVIX" +
    b"LIST" +
    av_le32(avix1_size - 12L) +
    b"movi"
  let a2 = a1 + 8L + avix1_size
  assert_eq(a2, 8589934584L)
  // AVIX #1 的 LIST movi 体 = avix1_size − 12（"movi" 4 + 载荷）→ 段尾 = a1 + 12 + 8 + (avix1_size − 12) = a2 ✓
  assert_eq(a1 + 12L + 8L + (avix1_size - 12L), a2)
  let avix2 = b"RIFF" + av_le32(16L) + b"AVIX" + b"LIST" + av_le32(4L) + b"movi"
  assert_eq(avix2.length(), 24)
  let total = a2 + 24L
  let r = avr_new(length=total, chunks=[
    (0L, prefix),
    (a1 - 12L, movi_tail),
    (a1, avix1),
    (a2, avix2),
  ])
  // 虚拟内容独立验算：各块首字节与关键偏移
  assert_eq(avr_peek(r, 0L, 4), b"RIFF")
  assert_eq(avr_peek(r, 8L, 4), b"AVI ")
  assert_eq(avr_peek(r, a1 - 12L, 12), movi_tail)
  assert_eq(avr_peek(r, a1, 8), b"RIFF" + av_le32(avix1_size))
  assert_eq(avr_peek(r, a1 + 8L, 4), b"AVIX")
  assert_eq(avr_peek(r, a1 + 12L, 4), b"LIST")
  assert_eq(avr_peek(r, a2, 12), b"RIFF" + av_le32(16L) + b"AVIX")
  assert_eq(avr_peek(r, a2 + 12L, 12), avix2[12:].to_owned())
  assert_eq(avr_peek(r, a1 - 13L, 1), Bytes::make(1, b'\x00'))
  (r, a1, a2, prefix.length().to_int64(), total)
}

///|
/// 允许区间：首段前缀 [0, prefix_len)、首段末 LIST 头 + 种类 [a1 − 12, a1)、两个续段头 [a1, a1 + 12)、[a2, a2 + 12)
fn avr_allowed(
  prefix_len~ : Int64,
  a1~ : Int64,
  a2~ : Int64,
) -> Array[(Int64, Int64)] {
  [(0L, prefix_len), (a1 - 12L, a1), (a1, a1 + 12L), (a2, a2 + 12L)]
}

///|
async test "AVI 旧布局在新断言下必败：LIST movi 紧拼 JUNK 头时整个落在 JUNK 载荷里、且在首窗 512 内——首窗之后未按块读取任何 JUNK 内容就跳到段尾（「跳过 movi」是空证明）；首段末 a1 − 12 读到的是 0 不是 LIST（>4 GiB 虚拟文件）" {
  let hdrl = av_hdrl(
    avih=av_avih(usec_per_frame=40000L, total_frames=50L, streams=1L),
    streams=[avr_video()],
  )
  let (prefix_old, a1) = avr_old_layout(hdrl~, riff_size=0xFFFFFFF8L)
  let r = avr_new(length=a1, chunks=[(0L, prefix_old)])
  let _ = @moodiainfo.probe(r)
  // 初始头窗口 = 两次读：嗅探 16 字节 @0、头窗口 512 字节 @0（probe_read_head 的既有协议）
  assert_eq(r.log[0].at, 0L)
  assert_eq(r.log[0].want, 16)
  assert_eq(r.log[1].at, 0L)
  assert_eq(r.log[1].want, 512)
  // 旧布局的事实（#24 更正说明）：按声明 JUNK 载荷 = [prefix_old 长 − 12, a1 − 12)，那 12 字节 LIST movi 整个落在 JUNK 载荷里，
  // 而且 JUNK 头与这 12 字节都在初始头窗口（512）覆盖范围内——首窗之后遍历没有按块读取 JUNK 的任何内容，直接跳到 a1 − 12
  // 读到 0（不是 LIST）。所以旧用例只证明了「按声明跳到段尾」，既没证明「按块读取并跳过 movi」，也没证明段尾有 LIST
  let junk_start = prefix_old.length().to_int64() - 12L
  assert_true(junk_start < a1 - 12L)
  assert_true(prefix_old.length() < 512)
  assert_eq(avr_peek(r, junk_start, 12), b"LIST" + av_le32(4L) + b"movi")
  assert_eq(avr_peek(r, a1 - 12L, 12), wv_zeros(12))
  // 首窗之后按块读取只发生在 a1 − 12（8 字节头，读到 0）
  let mut after_window = 0
  for e in r.log {
    if e.at >= 512L && e.at != a1 - 12L {
      after_window = after_window + 1
    }
  }
  assert_eq(after_window, 0)
  // 新断言 1：首段末必须是 12 字节 LIST（头 8 + 种类 4）恰在 a1 − 12 / a1 − 4 被读 —— 旧布局下 a1 − 4 读到的是 0 不是 "movi"
  assert_eq(avr_exact_reads(r, a1 - 12L, 8), 1)
  assert_eq(avr_exact_reads(r, a1 - 4L, 4), 0)
  // 新断言 2：JUNK 载荷内不得有任何读取 —— 旧布局里那 12 字节 movi 在载荷内，从未被读，证明不了「按尺寸跳过 movi」
  let mut in_junk = 0
  for e in r.log {
    if e.at >= junk_start && e.at < a1 - 12L {
      in_junk = in_junk + 1
    }
  }
  assert_eq(in_junk, 0)
  let allowed = avr_allowed(
    prefix_len=prefix_old.length().to_int64() - 12L,
    a1~,
    a2=a1,
  )
  let bad = avr_violations(r, skip=2, allowed~)
  // 旧布局：a1 − 4 的 4 字节读落在允许区间内但内容是 0 → 区间断言抓不到，只有「种类必须是 movi」抓得到
  assert_eq(bad.length(), 0)
}

///|
async test "AVI 新布局（>4 GiB，AVIX ×2）：头窗口后每次读取都在允许区间内且实回 = 请求；JUNK / movi 载荷禁读；首段末 LIST 头与种类在 a1 − 12 / a1 − 4；两续段头各恰 12 字节一次；第二个头在 > 4 GiB" {
  let (r, a1, a2, prefix_len, total) = avr_new_layout(dmlh_total=100L)
  let report = @moodiainfo.probe(r)
  // 初始头窗口 = 两次读（16 嗅探 + 512 头窗口），与后续跳读分列
  assert_eq(r.log[0].at, 0L)
  assert_eq(r.log[0].want, 16)
  assert_eq(r.log[0].got, 16)
  assert_eq(r.log[1].at, 0L)
  assert_eq(r.log[1].want, 512)
  assert_eq(r.log[1].got, 512)
  let allowed = avr_allowed(prefix_len~, a1~, a2~)
  let bad = avr_violations(r, skip=2, allowed~)
  let msg = StringBuilder()
  for b in bad {
    msg.write_string(b)
    msg.write_char(';')
  }
  assert_eq(msg.to_string(), "")
  // 首段末 LIST：8 字节头 @a1 − 12、4 字节种类 "movi" @a1 − 4（不进）
  assert_eq(avr_exact_reads(r, a1 - 12L, 8), 1)
  assert_eq(avr_exact_reads(r, a1 - 4L, 4), 1)
  // 两续段头各恰一次 12 字节
  assert_eq(avr_exact_reads(r, a1, 12), 1)
  assert_eq(avr_exact_reads(r, a2, 12), 1)
  assert_true(a2 > 4294967296L)
  // 报告：dmlh 100 ≥ avih 50 且续段在文件里 → 4 秒；总码率按整片（未截断）
  assert_eq(report.duration, Some({ units: 4000000, timescale: 1000000, }))
  assert_eq(report.bitrate, Some(total * 8L / 4L))
  assert_eq(report.tracks.length(), 1)
  assert_true(avr_bytes(r) <= 1024L)
}

///|
async test "AVI 单段 >4 GiB：前缀截到 JUNK 头结束、a1 − 12 放 LIST movi；JUNK 载荷与 movi 体禁读；RIFF 声明超出文件（真截断）时长时间照报但总码率留空" {
  let hdrl = av_hdrl(
    avih=av_avih(usec_per_frame=40000L, total_frames=50L, streams=1L),
    streams=[avr_video()],
  )
  let (prefix, a1) = avr_first_segment(hdrl~, riff_size=0xFFFFFFF8L)
  let movi_tail = b"LIST" + av_le32(4L) + b"movi"
  let r = avr_new(length=a1, chunks=[(0L, prefix), (a1 - 12L, movi_tail)])
  let report = @moodiainfo.probe(r)
  let allowed = [(0L, prefix.length().to_int64()), (a1 - 12L, a1)]
  let bad = avr_violations(r, skip=2, allowed~)
  assert_eq(bad.length(), 0)
  assert_eq(avr_exact_reads(r, a1 - 12L, 8), 1)
  assert_eq(avr_exact_reads(r, a1 - 4L, 4), 1)
  assert_eq(report.duration, Some({ units: 2000000, timescale: 1000000, }))
  assert_true(avr_bytes(r) <= 1024L)
  // 真截断：RIFF 声明 0xFFFFFFF8 但文件只有 1000 字节（JUNK 载荷与首段末 LIST 都不在）→ 声明照报、物理截断 → 总码率留空
  let rt = avr_new(length=1000L, chunks=[(0L, prefix)])
  let report_t = @moodiainfo.probe(rt)
  assert_eq(report_t.duration, Some({ units: 2000000, timescale: 1000000, }))
  assert_eq(report_t.bitrate, None)
  assert_eq(rt.log[1].got, 512)
}

///|
async test "AVI 续段头合法性：RIFF 长度 0..3 的伪造 AVIX 不算续段（dmlh > avih → 留空）；混合字节序（RIFX 根 + RIFF 续段 / RIFF 根 + RIFX 续段）照认；续段头实回短不算；奇数长度续段下一段按偶数对齐；dmlh 只认 4 字节总帧数、标准长 8 或短 4" {
  let hdrl = fn(dmlh_total : Int64?) -> Bytes {
    match dmlh_total {
      Some(t) =>
        av_hdrl(
          avih=av_avih(usec_per_frame=40000L, total_frames=50L, streams=1L),
          streams=[avr_video()],
          dmlh_total=t,
        )
      None =>
        av_hdrl(
          avih=av_avih(usec_per_frame=40000L, total_frames=50L, streams=1L),
          streams=[avr_video()],
        )
    }
  }
  let seg = fn(h : Bytes, tail : Bytes) -> Bytes {
    let b = h + av_movi()
    b"RIFF" + av_le32(b.length().to_int64() + 4L) + b"AVI " + b + tail
  }
  // 伪造：RIFF 长度 0 / 1 / 2 / 3 + "AVIX"
  for n in [0L, 1L, 2L, 3L] {
    let forged = b"RIFF" + av_le32(n) + b"AVIX"
    let report = @moodiainfo.probe(
      @moodiainfo.memory_reader(seg(hdrl(Some(100L)), forged)),
    )
    assert_eq(report.duration, None)
    assert_eq(report.bitrate, None)
    assert_eq(report.tracks.length(), 1)
  }
  // 混合字节序 1：小端 RIFF 根 + 小端 RIFF AVIX（基准）
  let ok = @moodiainfo.probe(
    @moodiainfo.memory_reader(
      seg(
        hdrl(Some(100L)),
        b"RIFF" + av_le32(16L) + b"AVIX" + b"LIST" + av_le32(4L) + b"movi",
      ),
    ),
  )
  assert_eq(ok.duration, Some({ units: 4000000, timescale: 1000000, }))
  // 混合字节序 2：RIFF 根 + RIFX（大端长度）AVIX：长度 16 的大端
  let be_avix = b"RIFX" +
    cx_be32(16L) +
    b"AVIX" +
    b"LIST" +
    cx_be32(4L) +
    b"movi"
  let mixed = @moodiainfo.probe(
    @moodiainfo.memory_reader(seg(hdrl(Some(100L)), be_avix)),
  )
  assert_eq(mixed.duration, Some({ units: 4000000, timescale: 1000000, }))
  // 续段头实回短（只回 5）：不算续段 → dmlh > avih 留空。续段头要落到头窗口（512）之外才会真经 Reader：
  // 前面垫 600 字节 JUNK，AVIX 头在 12 + 608 + hdrl + 12 之后
  let junk = av_chunk(b"JUNK", wv_zeros(600))
  let body = junk + hdrl(Some(100L)) + av_movi()
  let file = b"RIFF" +
    av_le32(body.length().to_int64() + 4L) +
    b"AVI " +
    body +
    b"RIFF" +
    av_le32(16L) +
    b"AVIX" +
    b"LIST" +
    av_le32(4L) +
    b"movi"
  let at = 8L + body.length().to_int64() + 4L
  assert_true(at > 512L)
  let rs = avr_new(length=file.length().to_int64(), chunks=[(0L, file)])
  rs.short_at = at
  rs.short_cap = 5
  let report_s = @moodiainfo.probe(rs)
  assert_eq(report_s.duration, None)
  assert_eq(avr_exact_reads(rs, at, 12), 0)
  // 奇数长度续段：AVIX 声明 21（体 21 字节：AVIX 4 + LIST 头 8 + movi 4 + 5 字节载荷）+ 1 字节奇数填充 = 30 → 下一段在 +30
  let avix_odd = b"RIFF" +
    av_le32(21L) +
    b"AVIX" +
    b"LIST" +
    av_le32(9L) +
    b"movi" +
    b"abcde" +
    b"\x00"
  assert_eq(avix_odd.length(), 30)
  let avix_after = b"RIFF" +
    av_le32(16L) +
    b"AVIX" +
    b"LIST" +
    av_le32(4L) +
    b"movi"
  // 垫 600 字节 JUNK 让两个续段头都落到头窗口之外，才会真经 Reader 被记录
  let odd_body = junk + hdrl(None) + av_movi()
  let odd_file = b"RIFF" +
    av_le32(odd_body.length().to_int64() + 4L) +
    b"AVI " +
    odd_body +
    avix_odd +
    avix_after
  let second_at = 8L + odd_body.length().to_int64() + 4L + 30L
  assert_true(second_at > 512L)
  assert_eq(
    avr_peek(
      avr_new(length=odd_file.length().to_int64(), chunks=[(0L, odd_file)]),
      second_at,
      4,
    ),
    b"RIFF",
  )
  // 奇数续段 + 一个正常续段：没有 dmlh → 缺证；第二个头按偶数对齐被读到
  let ro = avr_new(length=odd_file.length().to_int64(), chunks=[(0L, odd_file)])
  let report_o = @moodiainfo.probe(ro)
  assert_eq(report_o.duration, None)
  assert_eq(avr_exact_reads(ro, second_at, 12), 1)
  // dmlh 标准长 8 与短 4 都认总帧数；< 4 不认
  let dmlh4 = av_list(b"odml", b"dmlh" + av_le32(4L) + av_le32(100L))
  let h4 = av_list(
    b"hdrl",
    av_chunk(
      b"avih",
      av_avih(usec_per_frame=40000L, total_frames=50L, streams=1L),
    ) +
    av_list(b"strl", avr_video()) +
    dmlh4,
  )
  let b4 = h4 + av_movi()
  let f4 = b"RIFF" +
    av_le32(b4.length().to_int64() + 4L) +
    b"AVI " +
    b4 +
    b"RIFF" +
    av_le32(16L) +
    b"AVIX" +
    b"LIST" +
    av_le32(4L) +
    b"movi"
  assert_eq(
    @moodiainfo.probe(@moodiainfo.memory_reader(f4)).duration,
    Some({ units: 4000000, timescale: 1000000, }),
  )
  let dmlh2 = av_list(b"odml", b"dmlh" + av_le32(2L) + b"\x64\x00")
  let h2 = av_list(
    b"hdrl",
    av_chunk(
      b"avih",
      av_avih(usec_per_frame=40000L, total_frames=50L, streams=1L),
    ) +
    av_list(b"strl", avr_video()) +
    dmlh2,
  )
  let b2 = h2 + av_movi()
  let f2 = b"RIFF" +
    av_le32(b2.length().to_int64() + 4L) +
    b"AVI " +
    b2 +
    b"RIFF" +
    av_le32(16L) +
    b"AVIX" +
    b"LIST" +
    av_le32(4L) +
    b"movi"
  assert_eq(@moodiainfo.probe(@moodiainfo.memory_reader(f2)).duration, None)
}

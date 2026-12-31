///|
// mp4_avc_scan2 黑盒：扫描类型（interlaced）在短读与 I/O 错误下的实证——
// 1）公开 probe、文件 length 不变，只让「真实 moov 体那一次请求」实际少返回字节：SioLogReader 的 cap 只对 len > cap 的请求生效
//    （文件头 16 / 20 字节与 moov 盒头 16 字节的请求都小于 cap，不受影响），覆盖：avcC 盒头内、SPS 体内、moov 末字节前、avcC 后 fiel 未读全、
//    stsd 之前（无轨）；每例打印并核 at / want / got（0 < got < want），区分「无轨」与「有轨但扫描空」；位深等既有字段按实际完整性断言，不改读取预算。
// 2）先从同输入的完整读日志（三元组直接记在读取器里，不解析字符串）定位「读 moov 体」的请求序号，再用只在这一次抛 ReaderError::Io 的读取器：
//    核错误类型与 source 内容、抛后不再多读、抛前请求序列与完整跑逐条相同（不靠固定第三次冒充读到了 avcC）。
// 读取器结构照 mp4_mdta_verify_reads_test.mbt 的 MvrLogReader（short cap + 日志），多了按序号抛 Io。
// 助手复用 mp4_scan_test.mbt（sc_avcc / sc_scan / sc_file）、mp4_colr_test.mbt（c1_entry / c1_head / c1_file / ftyp）、mp4_vc_test.mbt（vc2_vc）。

///|
/// 可控读取器：完整数据；cap > 0 时 len > cap 的请求只给 cap 字节；fail_at ≥ 0 的那一次抛 Io（source 固定）；日志记 (at, len, got)，抛的记 -1
struct SioLogReader {
  data : Bytes
  cap : Int32
  fail_at : Int32
  mut calls : Int32
  log : Array[(Int64, Int64, Int64)]
}

///|
fn sio_reader(
  data : Bytes,
  cap~ : Int32 = 0,
  fail_at~ : Int32 = -1,
) -> SioLogReader {
  { data, cap, fail_at, calls: 0, log: [], }
}

///|
impl @moodiainfo.Reader for SioLogReader with fn length(self : SioLogReader) -> Int64 raise @moodiainfo.ReaderError {
  self.data.length().to_int64()
}

///|
impl @moodiainfo.Reader for SioLogReader with fn read(
  self : SioLogReader,
  at~ : Int64,
  len~ : Int32,
) -> Bytes raise @moodiainfo.ReaderError {
  let idx = self.calls
  self.calls = self.calls + 1
  if idx == self.fail_at {
    self.log.push((at, len.to_int64(), -1L))
    raise @moodiainfo.ReaderError::Io(
      source="scan2 fixture: moov body io error",
    )
  }
  let want = if self.cap > 0 && len > self.cap { self.cap } else { len }
  let n = self.data.length().to_int64()
  let got = if at >= n {
    b""
  } else if at + want.to_int64() > n {
    self.data[at.to_int():n.to_int()].to_owned()
  } else {
    self.data[at.to_int():(at + want.to_int64()).to_int()].to_owned()
  }
  self.log.push((at, len.to_int64(), got.length().to_int64()))
  got
}

///|
/// `needle` 在 `data` 里的首个偏移；找不到 -1
fn sio_find(data : Bytes, needle : Bytes) -> Int64 {
  let n = data.length()
  let m = needle.length()
  let mut i = 0
  while i + m <= n {
    let mut same = true
    let mut k = 0
    while k < m && same {
      if data[i + k] != needle[k] {
        same = false
      }
      k = k + 1
    }
    if same {
      return i.to_int64()
    }
    i = i + 1
  }
  -1L
}

///|
/// 日志里「读 moov 体」的那一条：at == moov 体起点 且 len 最大的一次；返回序号（0 起）；没有 -1
fn sio_moov_read_index(rd : SioLogReader, body_at : Int64) -> Int32 {
  let mut idx = -1
  let mut best = -1L
  for i, t in rd.log {
    if t.0 == body_at && t.1 > best {
      best = t.1
      idx = i
    }
  }
  idx
}

///|
/// 场景文件：avc1 + avcC（frame-only SPS）+ fiel（field_count 1）
fn sio_file() -> Bytes {
  c1_file(c1_entry("avc1", c1_head(0, 0), sc_avcc() + box("fiel", b"\x01\x00")))
}

///|
/// 无 fiel 的场景文件（基线用：完整输入应逐行）
fn sio_file_plain() -> Bytes {
  sc_file(sc_avcc())
}

///|
/// moov 体起点 / 长度（文件里 ftyp 之后那个顶层盒：盒头 8 字节之后）
fn sio_moov_span(data : Bytes) -> (Int64, Int64) {
  let fl = ftyp().length()
  let size = (data[fl].to_int() << 24) |
    (data[fl + 1].to_int() << 16) |
    (data[fl + 2].to_int() << 8) |
    data[fl + 3].to_int()
  (fl.to_int64() + 8L, size.to_int64() - 8L)
}

///|
/// 核「读 moov 体」那一次：at = 体起点、got = cap、0 < got < len；打印三元组
fn sio_check_cut(
  rd : SioLogReader,
  tag : String,
  body_at : Int64,
  cap : Int32,
) -> Unit raise {
  let idx = sio_moov_read_index(rd, body_at)
  assert_true(idx >= 0, msg=tag + " 没找到读 moov 体的请求")
  let t = rd.log[idx.to_int()]
  println(
    "\{tag} read_index=\{idx} at=\{t.0} len=\{t.1} got=\{t.2} cap=\{cap} calls=\{rd.calls}",
  )
  assert_eq(t.0, body_at)
  assert_eq(t.2, cap.to_int64())
  assert_true(t.2 > 0L && t.2 < t.1, msg=tag)
}

///|
/// 诊断打印：给定读取器跑出的轨 0 关键字段（宽 / 高 / 位深 / 色度 / 扫描）
fn sio_diag(tag : String, r : @moodiainfo.Report) -> Unit raise {
  if r.tracks.length() == 0 {
    println("DIAG \{tag} tracks=0")
  } else {
    let v = vc2_vc(r, 0)
    println(
      "DIAG \{tag} tracks=\{r.tracks.length()} w=\{v.width} h=\{v.height} bd=\{tv_opt(v.bit_depth)} cs=\{tv_chroma(v.chroma_subsampling)} scan=\{sc_scan(r)}",
    )
  }
}

///|
async test "mp4_avc_scan2 短读 · 诊断：tail-1 无 fiel / fiel+1 / stsd 前三例的轨字段（宽 / 高 / 位深 / 色度 / 扫描）" {
  let data = sio_file()
  let (body_at, body_len) = sio_moov_span(data)
  ignore(body_at)
  let rdA = sio_reader(data, cap=(body_len - 1L).to_int())
  sio_diag("tail-1_fiel", @moodiainfo.probe(rdA))
  let data2 = sc_file(sc_avcc())
  let (_, body_len2) = sio_moov_span(data2)
  let rdB = sio_reader(data2, cap=(body_len2 - 1L).to_int())
  sio_diag("tail-1_no-fiel", @moodiainfo.probe(rdB))
  let (body_at3, _) = sio_moov_span(data)
  let fiel_at = sio_find(data, b"fiel") - 4L
  let rdC = sio_reader(data, cap=(fiel_at + 1L - body_at3).to_int())
  sio_diag("fiel+1", @moodiainfo.probe(rdC))
  let rdD = sio_reader(data2)
  sio_diag("full_no-fiel", @moodiainfo.probe(rdD))
  assert_true(true)
}

///|
async test "mp4_avc_scan2 短读 · 基线：完整输入（无 fiel）→ 逐行；从读日志定位「读 moov 体」的请求（at = moov 体起点、len = moov 体长、读满）并打印序号与三元组" {
  let data = sio_file_plain()
  let (body_at, body_len) = sio_moov_span(data)
  let rd = sio_reader(data)
  let r = @moodiainfo.probe(rd)
  assert_eq(sc_scan(r), "false")
  let idx = sio_moov_read_index(rd, body_at)
  assert_true(idx >= 0, msg="没找到读 moov 体的请求")
  let t = rd.log[idx.to_int()]
  println(
    "BASE moov_body_at=\{body_at} body_len=\{body_len} read_index=\{idx} at=\{t.0} len=\{t.1} got=\{t.2} calls=\{rd.calls}",
  )
  assert_eq((t.0, t.1, t.2), (body_at, body_len, body_len))
}

///|
async test "mp4_avc_scan2 短读 · avcC 盒头内截断（cap 到 avcC 起点 + 4）：moov 体请求 0<got<want、got 恰在 avcC 头内；有轨、扫描空；位深不借（avcC 头都不全）；宽高保持条目原值" {
  let data = sio_file()
  let (body_at, _) = sio_moov_span(data)
  let avcc_at = sio_find(data, b"avcC") - 4L
  assert_true(avcc_at > body_at)
  let cap = (avcc_at + 4L - body_at).to_int()
  let rd = sio_reader(data, cap~)
  let r = @moodiainfo.probe(rd)
  sio_check_cut(rd, "CUT1_avcC_hdr", body_at, cap)
  assert_eq(r.tracks.length(), 1)
  let v = vc2_vc(r, 0)
  assert_eq((v.interlaced, v.bit_depth, v.width, v.height), (None, None, 0, 0))
}

///|
async test "mp4_avc_scan2 短读 · SPS 体内截断（cap 到 SPS NAL 起点 + 5）：0<got<want；有轨、扫描空；avcC 声明越过窗口尾 → 位深也不借" {
  let data = sio_file()
  let (body_at, _) = sio_moov_span(data)
  let sps_at = sio_find(data, b"\x67\x64\xC0\x0A\xAC\xB4\x21")
  assert_true(sps_at > body_at)
  let cap = (sps_at + 5L - body_at).to_int()
  let rd = sio_reader(data, cap~)
  let r = @moodiainfo.probe(rd)
  sio_check_cut(rd, "CUT2_sps", body_at, cap)
  assert_eq(r.tracks.length(), 1)
  let v = vc2_vc(r, 0)
  assert_eq((v.interlaced, v.bit_depth), (None, None))
}

///|
async test "mp4_avc_scan2 短读 · moov 末字节前（cap = moov 体长 − 1）：有 fiel（field_count 1）的文件 avcC 与 fiel 都读全 → 按 fiel 判逐行、位深 8 照借；无 fiel 的同文件 → 借 avcC 判逐行（avcC 完整即完整）" {
  let data = sio_file()
  let (body_at, body_len) = sio_moov_span(data)
  let cap = (body_len - 1L).to_int()
  let rd = sio_reader(data, cap~)
  let r = @moodiainfo.probe(rd)
  sio_check_cut(rd, "CUT3_tail-1_fiel", body_at, cap)
  let v = vc2_vc(r, 0)
  assert_eq((v.interlaced, v.bit_depth), (Some(false), Some(8)))
  let data2 = sc_file(sc_avcc())
  let (body_at2, body_len2) = sio_moov_span(data2)
  let cap2 = (body_len2 - 1L).to_int()
  let rd2 = sio_reader(data2, cap=cap2)
  let r2 = @moodiainfo.probe(rd2)
  sio_check_cut(rd2, "CUT3b_tail-1_no-fiel", body_at2, cap2)
  assert_eq(sc_scan(r2), "false")
  assert_eq(vc2_vc(r2, 0).bit_depth, Some(8))
}

///|
async test "mp4_avc_scan2 短读 · avcC 后 fiel 未读全（cap 到 fiel 起点 + 1）：0<got<want；stsd 自己的声明越过窗口尾（fiel 在 stsd 内）→ 整条 stsd 不借：有轨、扫描空、位深 / 宽高也不借（与 avcC 头内截断同一保守口径；avcC 字节虽全，但产品按 stsd 整体判）" {
  let data = sio_file()
  let (body_at, _) = sio_moov_span(data)
  let fiel_at = sio_find(data, b"fiel") - 4L
  assert_true(fiel_at > body_at)
  let cap = (fiel_at + 1L - body_at).to_int()
  let rd = sio_reader(data, cap~)
  let r = @moodiainfo.probe(rd)
  sio_check_cut(rd, "CUT4_fiel", body_at, cap)
  assert_eq(r.tracks.length(), 1)
  let v = vc2_vc(r, 0)
  assert_eq((v.interlaced, v.bit_depth, v.width, v.height), (None, None, 0, 0))
}

///|
async test "mp4_avc_scan2 短读 · stsd 之前截断（cap 到 stsd 起点）：0<got<want；轨仍在（trak / mdia 在、stsd 不在）但全空——扫描空、宽高 0、位深空；与「有轨扫描空」同形，区别只在 stsd 是否读过" {
  let data = sio_file()
  let (body_at, _) = sio_moov_span(data)
  let stsd_at = sio_find(data, b"stsd") - 4L
  let cap = (stsd_at - body_at).to_int()
  assert_true(cap > 20)
  let rd = sio_reader(data, cap~)
  let r = @moodiainfo.probe(rd)
  sio_check_cut(rd, "CUT5_before_stsd", body_at, cap)
  println("CUT5 tracks=\{r.tracks.length()}")
  assert_eq(r.tracks.length(), 1)
  let v = vc2_vc(r, 0)
  assert_eq((v.interlaced, v.bit_depth, v.width, v.height), (None, None, 0, 0))
}

///|
async test "mp4_avc_scan2 I/O · 只在「读 moov 体」那一次抛 ReaderError::Io：probe 抛 Io、source 原样；抛后无任何请求；抛的那次 at / len 对、got 未返回；抛前请求序列与完整跑逐条相同" {
  let data = sio_file()
  let (body_at, body_len) = sio_moov_span(data)
  let rd0 = sio_reader(data)
  ignore(@moodiainfo.probe(rd0))
  let idx = sio_moov_read_index(rd0, body_at)
  assert_true(idx >= 0)
  assert_true(
    idx > 0,
    msg="moov 体不会是第 0 次请求（前面有文件头）",
  )
  let io = sio_reader(data, fail_at=idx)
  try {
    ignore(@moodiainfo.probe(io))
    fail("expected Io")
  } catch {
    @moodiainfo.ReaderError::Io(source~) =>
      assert_eq(source, "scan2 fixture: moov body io error")
    _ => fail("expected Io")
  }
  let fl = io.log[idx.to_int()]
  println(
    "IO read_index=\{idx} calls=\{io.calls} failing_at=\{fl.0} failing_len=\{fl.1} failing_got=\{fl.2}",
  )
  assert_eq(io.calls, idx + 1)
  assert_eq(io.log[idx.to_int()], (body_at, body_len, -1L))
  assert_eq(rd0.log.length().to_int() > idx, true)
  for i in 0..<idx {
    assert_eq(io.log[i.to_int()], rd0.log[i.to_int()], msg="prefix \{i}")
  }
}

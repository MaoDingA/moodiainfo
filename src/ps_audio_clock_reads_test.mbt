///|
// PS 0xBD AC-3 计时·读量对照（ps_audio_clock1 复核意见）：同一 Reader、同一内存输入，在 J 原产品（before2/）与改后各跑一次，
// 逐请求打印「at / len / got」与总量（READS / TOTAL 行），两份日志逐序对照必须逐字同；CLOCK 行（计时结果）允许不同（J 全 None，改后给数）。
// 场景：A 63 帧 25 包 EOF；B 帧头跨 3 包（2 / 1 / 5）+ 帧体跨多包；C 终止码后拖 100 字节；C02 终止码后接第二段音频程序；
// D 短读（每次 ≤ 3）；E 读次上限（填充包撑到 > 4096 次窗读、每次 ≤ 500 → capped；公开路径触不到 64 MiB ProbeBudget，见 ps_limits_test 头注）。
// 夹具 psa_* 在 ps_audio_test.mbt、pst_* 在 ps_test.mbt、psv_* 在 ps_video_test.mbt、psk_* 在 ps_audio_clock_test.mbt。

///|
/// 记录型 Reader：真实内存输入 + 可选短读上限；每次读都记 at / len / got
struct PskLogReader {
  data : Bytes
  /// 短读上限（0 = 不限）
  cap : Int32
  mut calls : Int32
  mut req : Int64
  mut got : Int64
  log : Array[String]
}

///|
impl @moodiainfo.Reader for PskLogReader with fn length(self : PskLogReader) -> Int64 raise @moodiainfo.ReaderError {
  self.data.length().to_int64()
}

///|
impl @moodiainfo.Reader for PskLogReader with fn read(
  self : PskLogReader,
  at~ : Int64,
  len~ : Int32,
) -> Bytes raise @moodiainfo.ReaderError {
  self.calls = self.calls + 1
  self.req = self.req + len.to_int64()
  let n = self.data.length().to_int64()
  let got = if at >= n {
    b""
  } else {
    let want = if self.cap > 0 && len > self.cap { self.cap } else { len }
    let stop = if at + want.to_int64() > n { n } else { at + want.to_int64() }
    self.data[at.to_int():stop.to_int()].to_owned()
  }
  self.got = self.got + got.length().to_int64()
  self.log.push("READS at=\{at} len=\{len} got=\{got.length()}")
  got
}

///|
fn pskr_reader(data : Bytes, cap~ : Int32 = 0) -> PskLogReader {
  { data, cap, calls: 0, req: 0L, got: 0L, log: [], }
}

///|
/// Option[Int64] 的文本（不走已弃用的 Show 插值）
fn pskr_opt(o : Int64?) -> String {
  match o {
    None => "None"
    Some(n) => "Some(\{n})"
  }
}

///|
/// 打印一个场景：SCN 名 → 逐请求 → 总量 → 计时结果
fn pskr_dump(name : String, r : @moodiainfo.Report, rd : PskLogReader) -> Unit {
  println("SCN \{name}")
  for l in rd.log {
    println(l)
  }
  println("TOTAL calls=\{rd.calls} req=\{rd.req} got=\{rd.got}")
  let c = psk_clock_if_any(r)
  println(
    "CLOCK tracks=\{r.tracks.length()} samples=\{pskr_opt(c.0)} units=\{pskr_opt(c.1)} timescale=\{pskr_opt(c.2)}",
  )
}

///|
/// 两帧两包（每包一帧 768 B）
fn pskr_two() -> Array[Bytes] {
  [
    psa_pes_bd(
      0x80,
      Bytes::from_array([(0x80).to_byte(), 1, 0x00, 0x01]),
      psa_frame(),
    ),
    psa_pes_bd(
      0x80,
      Bytes::from_array([(0x80).to_byte(), 1, 0x00, 0x01]),
      psa_frame(),
    ),
  ]
}

///|
/// pack + 系统头 + 视频 PES（无 PSM）
fn pskr_head() -> Bytes {
  pst_pack("000103", 0) +
  pst_sys(pst_sys_entries_a()) +
  psv_pes_e0(psv_seq_hdr(320, 240) + psv_seq_ext())
}

///|
/// 填充 PES 包 0xBE（长度后直接数据，Table 2-21 例外流）：6 + len 字节
fn pskr_padding(len : Int32) -> Bytes {
  Bytes::from_array([
    0x00,
    0x00,
    0x01,
    0xBE,
    ((len >> 8) & 0xFF).to_byte(),
    (len & 0xFF).to_byte(),
  ]) +
  Bytes::make(len, 0xFF)
}

///|
async test "ps_audio_clock 读量对照 A：63 帧 25 包、恰在 EOF 结束（不限短读）" {
  let rd = pskr_reader(psa_file(psa_audio_ok()))
  let r = @moodiainfo.probe(rd)
  pskr_dump("A_63frames_eof", r, rd)
}

///|
async test "ps_audio_clock 读量对照 B：帧头跨 3 包（2 / 1 / 5）+ 帧体跨多包，35 包 63 帧（不限短读）" {
  let sizes : Array[Int32] = [770, 1, 764]
  for _ in 0..<31 {
    sizes.push(1500)
  }
  sizes.push(349)
  let rd = pskr_reader(psa_file(psk_packets(psa_frame(), sizes, 63)))
  let r = @moodiainfo.probe(rd)
  pskr_dump("B_span_35pkts_63frames", r, rd)
}

///|
async test "ps_audio_clock 读量对照 C / C02：终止码后拖 100 字节垃圾 / 接第二段音频程序（不限短读）" {
  let two = pskr_two()
  let junk = pskr_head() +
    two[0] +
    two[1] +
    pst_hex("000001B9") +
    Bytes::make(100, 0xA5)
  let rd = pskr_reader(junk)
  let r = @moodiainfo.probe(rd)
  pskr_dump("C_end_then_junk100", r, rd)
  let concat = pskr_head() +
    two[0] +
    two[1] +
    pst_hex("000001B9") +
    two[0] +
    two[1]
  let rd2 = pskr_reader(concat)
  let r2 = @moodiainfo.probe(rd2)
  pskr_dump("C2_end_then_second_program", r2, rd2)
}

///|
async test "ps_audio_clock 读量对照 D：短读（每次 ≤ 3 字节），两帧 + 终止码" {
  let two = pskr_two()
  let f = pskr_head() + two[0] + two[1] + pst_hex("000001B9")
  let rd = pskr_reader(f, cap=3)
  let r = @moodiainfo.probe(rd)
  pskr_dump("D_short_read_cap3", r, rd)
}

///|
async test "ps_audio_clock 读量对照 E：读次上限——两帧后接 4300 个 4206 字节填充包（每个 > 4096 窗 → 各占一次窗读）、每次 ≤ 500 字节 → 窗读超过 4096 次（capped），音轨拒绝、无计时" {
  let two = pskr_two()
  let head = pskr_head() + two[0] + two[1]
  let pad = pskr_padding(4200)
  let end = pst_hex("000001B9")
  let arr : Array[Byte] = []
  for b in head {
    arr.push(b)
  }
  for _ in 0..<4300 {
    for b in pad {
      arr.push(b)
    }
  }
  for b in end {
    arr.push(b)
  }
  let f = Bytes::from_array(arr)
  assert_true(f.length() > 18000000)
  let rd = pskr_reader(f, cap=500)
  let r = @moodiainfo.probe(rd)
  pskr_dump("E_read_cap_4096", r, rd)
}

///|
// au_recognition1 · 白盒（校正版 06:3x）：cmd 文本 / JSON 全文逐字断言 + 逐请求 at/want/got 逐次实录 + 真·短读（length 不变、
// 读量封顶）+ Io 两处（length 抛 / length 成功后第二读抛）强核错误类型与来源。
// 复用 iso_brand_wbtest 的 IbrReader（可记请求、不可控短读）；本文件自带 AucReader（可控短读 / 可控 Io 位）。

///|
fn auc_be32(v : Int64) -> Bytes {
  Bytes::from_array([
    ((v >> 24) & 0xFF).to_byte(),
    ((v >> 16) & 0xFF).to_byte(),
    ((v >> 8) & 0xFF).to_byte(),
    (v & 0xFF).to_byte(),
  ])
}

///|
/// AU 文件：header_size 可指定；data_size 可指定；体 body 字节
fn auc_file(
  header_size~ : Int64 = 24L,
  data_size~ : Int64 = 16L,
  encoding~ : Int64 = 3L,
  rate~ : Int64 = 44100L,
  chans~ : Int64 = 2L,
  body~ : Int32 = 16,
) -> Bytes {
  b".snd" +
  auc_be32(header_size) +
  auc_be32(data_size) +
  auc_be32(encoding) +
  auc_be32(rate) +
  auc_be32(chans) +
  Bytes::makei(body, fn(i) { (i % 251).to_byte() })
}

///|
/// 可控短读 / Io 的 Reader：
///   · length 永远返 data.length()（不截）；read 按 cap 封顶（真·短读：length 完整、读量不足）
///   · fail_length=true：length 抛 Io；fail_read_at=n：第 n 次 read 抛 Io（n 从 0 起）
struct AucReader {
  data : Bytes
  log : Array[(Int64, Int32, Int32)]
  cap : Int32
  fail_length : Bool
  fail_read_at : Int32
  mut reads : Int32
}

///|
impl @moodiainfo.Reader for AucReader with fn length(self : AucReader) -> Int64 raise @moodiainfo.ReaderError {
  if self.fail_length {
    raise @moodiainfo.ReaderError::Io(source="auc fixture: length io")
  }
  self.data.length().to_int64()
}

///|
impl @moodiainfo.Reader for AucReader with fn read(
  self : AucReader,
  at~ : Int64,
  len~ : Int32,
) -> Bytes raise @moodiainfo.ReaderError {
  if self.reads == self.fail_read_at {
    self.reads = self.reads + 1
    self.log.push((at, len, -1))
    raise @moodiainfo.ReaderError::Io(source="auc fixture: read io")
  }
  self.reads = self.reads + 1
  let n = self.data.length().to_int64()
  let give0 = if at >= n {
    0
  } else if at + len.to_int64() > n {
    (n - at).to_int()
  } else {
    len
  }
  let give = if give0 > self.cap { self.cap } else { give0 }
  self.log.push((at, len, give))
  if give <= 0 {
    return b""
  }
  Bytes::makei(give, fn(i) { self.data[(at + i.to_int64()).to_int()] })
}

///|
fn auc_reader(
  data : Bytes,
  log : Array[(Int64, Int32, Int32)],
  cap~ : Int32 = 1000000,
  fail_length~ : Bool = false,
  fail_read_at~ : Int32 = -1,
) -> AucReader {
  { data, log, cap, fail_length, fail_read_at, reads: 0, }
}

///|
/// 逐次实录 + 断言 at/want/got
fn auc_check_reqs(
  tag : String,
  lg : Array[(Int64, Int32, Int32)],
  expect : Array[(Int64, Int32, Int32)],
) -> Unit raise {
  let mut total = 0L
  let mut i = 0
  while i < lg.length() {
    println("AUC \{tag} REQ \{i} at=\{lg[i].0} want=\{lg[i].1} got=\{lg[i].2}")
    total = total + lg[i].2.to_int64()
    i = i + 1
  }
  println("AUC \{tag} TOTAL \{total} reqs=\{lg.length()}")
  assert_eq(
    lg.length(),
    expect.length(),
    msg="\{tag} 请求数 \{lg.length()} 应 \{expect.length()}",
  )
  let mut k = 0
  while k < expect.length() {
    assert_eq(lg[k].0, expect[k].0, msg="\{tag} req\{k} at")
    assert_eq(lg[k].1, expect[k].1, msg="\{tag} req\{k} want")
    assert_eq(lg[k].2, expect[k].2, msg="\{tag} req\{k} got")
    k = k + 1
  }
}

///|
async test "W1）cmd 文本 + JSON 全文逐字：AU 单文件（header 24 + 16 字节数据 = 40）→ 容器 AU、1 条 pcm_s16be 轨、samples 4 / 时长 4/44100 / 码率 1411200（数据闭合、整除精确）" {
  let f = auc_file()
  let r = @moodiainfo.probe(@moodiainfo.memory_reader(f))
  let t = text_report("a.au", r)
  println("AUC W1 TEXT<<<")
  println(t)
  println("AUC W1 >>>TEXT")
  let j = r.to_json_string(indent=0)
  println("AUC W1 JSON<<<")
  println(j)
  println("AUC W1 >>>JSON")
  // 文本全文逐字：文件 / 容器 / 大小 + 容器时长 + 总码率 / 一条音频轨（采样率 / 声道 / 位深 / 每声道采样数 / 源时长 / 播放时长 / 码率）；无尾换行
  //（text_report 不追加尾换行，println 才加）。手算：pcm_s16be 每帧 16×2/8 = 4 字节 → 16/4 = 4 采样；时长 4/44100（约 0.00009 → ratio_text 按原分数显示）；
  // 码率 44100×4×8 = 1411200。历史：识别时代此处锁「四行无时长码率零轨」，接线后按真实事实更新（产品不动）
  assert_eq(
    t,
    "文件：a.au\n容器：AU\n文件大小：40 字节  容器时长：4/44100 秒  总码率：1411200 bit/s\n音频轨 #1  编码：pcm_s16be  编码标识：「3」\n  采样率：44100 Hz  声道数：2  位深：16 位\n  每声道采样数：4\n  源时长：4/44100 秒  播放时长：4/44100 秒  码率：1411200 bit/s",
    msg="文本全文应恰为六行无尾换行：\{t}",
  )
  // JSON 全文逐字（schema 0.5、kind au、label AU、duration 对象、bitrate、tags/chapters 空数组、tracks 一条）
  assert_eq(
    j,
    "{\"schema_version\":\"1.0\",\"container\":{\"kind\":\"au\",\"label\":\"AU\"},\"file_size\":40,\"duration\":{\"units\":4,\"timescale\":44100},\"bitrate\":1411200,\"profile\":null,\"is_streamable\":null,\"created\":null,\"modified\":null,\"tags\":[],\"tracks\":[{\"kind\":\"audio\",\"id\":1,\"codec\":\"pcm_s16be\",\"codec_id\":\"3\",\"title\":null,\"language\":null,\"duration\":{\"units\":4,\"timescale\":44100},\"playback_duration\":{\"units\":4,\"timescale\":44100},\"bitrate\":1411200,\"created\":null,\"modified\":null,\"channels\":2,\"sample_rate\":44100,\"bit_depth\":16,\"samples\":4}],\"chapters\":[]}",
    msg="JSON 全文：\{j}",
  )
  assert_eq(r.duration, @moodiainfo.Duration::make(units=4L, timescale=44100L))
  assert_eq(r.bitrate, Some(1411200L))
  assert_eq(r.tracks.length(), 1)
  assert_eq(r.chapters.length(), 0)
}

///|
async test "W2）逐请求逐次实录：小文件（40 B）= [16@0, 40@0]；24 字节大文件（1 MiB+64 KiB，header 写 24）= [16@0, 512@0]；header 写 1048576 的大文件 = 同 [16@0, 512@0]（不按声明分配）" {
  // 小文件：首读 16 认出 .snd → 头窗按文件长 40 读满
  let f_small = auc_file(body=16)
  assert_eq(f_small.length(), 40)
  let lg : Array[(Int64, Int32, Int32)] = []
  let rd : IbrReader = { data: f_small, log: lg, }
  let r = @moodiainfo.probe(rd)
  assert_eq(r.container.label(), "AU")
  auc_check_reqs("W2 SMALL", lg, [(0L, 16, 16), (0L, 40, 40)])
  // 大文件 A：header 写 24（原例保留）
  let f_big24 = auc_file(
    header_size=24L,
    data_size=0xFFFFFFFFL,
    body=1048576 + 65536,
  )
  assert_eq(f_big24.length(), 24 + 1048576 + 65536)
  let lg24 : Array[(Int64, Int32, Int32)] = []
  let rd24 : IbrReader = { data: f_big24, log: lg24, }
  let r24 = @moodiainfo.probe(rd24)
  assert_eq(r24.container.label(), "AU")
  auc_check_reqs("W2 BIG24", lg24, [(0L, 16, 16), (0L, 512, 512)])
  // 大文件 B：header 明确写 1048576（1 MiB）——字节核 + 前 512 视图 + 完整 probe
  let f_big1m = auc_file(
    header_size=1048576L,
    data_size=0xFFFFFFFFL,
    body=1048576 + 65536,
  )
  // 字节核：偏移 4..8 = 00 10 00 00
  assert_eq(f_big1m[4].to_int(), 0x00)
  assert_eq(f_big1m[5].to_int(), 0x10)
  assert_eq(f_big1m[6].to_int(), 0x00)
  assert_eq(f_big1m[7].to_int(), 0x00)
  // 前 512 视图 sniff：仍 Au（只看头 24 字节；不按 1 MiB 声明要更多）
  let view512 = f_big1m[0:512].to_owned()
  assert_eq(@moodiainfo.sniff(view512), @moodiainfo.Container::Au)
  // 完整文件 probe：逐请求同大文件 A（首 16 + 头窗 512，不读 1 MiB）
  let lg1m : Array[(Int64, Int32, Int32)] = []
  let rd1m : IbrReader = { data: f_big1m, log: lg1m, }
  let r1m = @moodiainfo.probe(rd1m)
  assert_eq(r1m.container.label(), "AU")
  auc_check_reqs("W2 BIG1M", lg1m, [(0L, 16, 16), (0L, 512, 512)])
  // 轨只从头窗 24 字节出；数据长度 0xFFFFFFFF 未知 → 不给采样数 / 时长
  assert_eq(r1m.tracks.length(), 1)
  assert_true(r1m.duration is None)
}

///|
async test "W3）真·短读（length 40 不变、读量封顶）：首读 16 满；第二读 want=40、got=20 → Unknown；got=23 → Unknown；got=24 → Au；逐次实录 + 断言" {
  let f = auc_file()
  assert_eq(f.length(), 40)
  // got=20：头 24 不全 → Unknown
  let lg20 : Array[(Int64, Int32, Int32)] = []
  let rd20 = auc_reader(f, lg20, cap=20)
  assert_eq(
    rd20.data.length().to_int64(),
    40L,
    msg="length 不变（Reader 的 length 返 data.length()）",
  )
  let r20 = @moodiainfo.probe(rd20)
  println("AUC W3 cap20 label=\{r20.container.label()}")
  assert_eq(r20.container.label(), "Unknown")
  assert_eq(r20.tracks.length(), 0)
  // 首读 16 满（cap 20 > 16），第二读 want 40 got 20
  auc_check_reqs("W3 CAP20", lg20, [(0L, 16, 16), (0L, 40, 20)])
  // got=23：差 1 字节 → Unknown
  let lg23 : Array[(Int64, Int32, Int32)] = []
  let rd23 = auc_reader(f, lg23, cap=23)
  let r23 = @moodiainfo.probe(rd23)
  println("AUC W3 cap23 label=\{r23.container.label()}")
  assert_eq(r23.container.label(), "Unknown")
  auc_check_reqs("W3 CAP23", lg23, [(0L, 16, 16), (0L, 40, 23)])
  // got=24：头恰全 → Au（数据未读也不要紧）
  let lg24 : Array[(Int64, Int32, Int32)] = []
  let rd24 = auc_reader(f, lg24, cap=24)
  let r24 = @moodiainfo.probe(rd24)
  println("AUC W3 cap24 label=\{r24.container.label()}")
  assert_eq(r24.container.label(), "AU")
  auc_check_reqs("W3 CAP24", lg24, [(0L, 16, 16), (0L, 40, 24)])
}

///|
async test "W4）Io 两处强核：① length 抛 → probe 抛 ReaderError::Io、source 本夹具、抛后零读请求；② length 成功、第二读（req#1）抛 Io → 抛 Io、source 本夹具、抛后无后续请求" {
  let f = auc_file()
  // ① length 抛 → probe 抛 ReaderError::Io、source 本夹具；抛后零读请求
  let lgio : Array[(Int64, Int32, Int32)] = []
  let rdio = auc_reader(f, lgio, fail_length=true)
  try @moodiainfo.probe(rdio) catch {
    @moodiainfo.ReaderError::Io(source~) => {
      println("AUC W4 length-io source=\{source}")
      inspect(source, content="auc fixture: length io")
    }
    _ => fail("length 抛 Io 时应是 ReaderError::Io，实得其它变体")
  } noraise {
    _ => fail("length 抛 Io 时 probe 不应成功")
  }
  assert_eq(lgio.length(), 0, msg="length 抛后应零读请求")
  // ② length 成功、第二读抛（fail_read_at=1：首读 16 成功、第二次 read 抛）
  let lgio2 : Array[(Int64, Int32, Int32)] = []
  let rdio2 = auc_reader(f, lgio2, fail_read_at=1)
  assert_eq(rdio2.data.length().to_int64(), 40L)
  try @moodiainfo.probe(rdio2) catch {
    @moodiainfo.ReaderError::Io(source~) => {
      println("AUC W4 read-io source=\{source}")
      inspect(source, content="auc fixture: read io")
    }
    _ => fail("第二读抛 Io 时应是 ReaderError::Io，实得其它变体")
  } noraise {
    _ => fail("第二读抛 Io 时 probe 不应成功")
  }
  // 请求记录：req0 (0,16,16) 成功；req1 (0,40,-1) 抛（log 记 -1）；无 req2
  println("AUC W4 read-io reqs=\{lgio2.length()}")
  let mut i = 0
  while i < lgio2.length() {
    println(
      "AUC W4 REQ \{i} at=\{lgio2[i].0} want=\{lgio2[i].1} got=\{lgio2[i].2}",
    )
    i = i + 1
  }
  assert_eq(
    lgio2.length(),
    2,
    msg="抛后无后续请求：应恰 2 条（成功 + 抛）",
  )
  assert_eq(lgio2[0].0, 0L)
  assert_eq(lgio2[0].1, 16)
  assert_eq(lgio2[0].2, 16)
  assert_eq(lgio2[1].0, 0L)
  assert_eq(lgio2[1].1, 40)
  assert_eq(lgio2[1].2, -1)
}

///|
async test "W5）邻近容器在 cmd 文本里不串：WAV / AIFF / CAF 各自标签不变；AU 不被抢" {
  let wav = @moodiainfo.probe(
    @moodiainfo.memory_reader(b"RIFF\x00\x00\x00\x10WAVEfmt "),
  )
  assert_eq(wav.container.label(), "WAV")
  let caf = @moodiainfo.probe(
    @moodiainfo.memory_reader(
      b"caff\x00\x00\x00\x00" + Bytes::makei(32, fn(_) { b'\x00' }),
    ),
  )
  assert_eq(caf.container.label(), "CAF")
  let au = @moodiainfo.probe(@moodiainfo.memory_reader(auc_file()))
  assert_eq(au.container.label(), "AU")
}

///|
// MPEG-TS / M2TS 黑盒测试（ts1）：经公开 probe 到 Report / JSON。夹具字节全部手排：
// 包头 4 字节按位手写、PSI 节按 16 进进制字面量整段写死（section_length 手算、CRC_32/MPEG-2 由独立的 python 实现算好后写死，
// 不调包内任何常量 / 函数），负载用 0xFF 填充；M2TS 每包前加 4 字节前缀。
// 受控 Reader 记录每次读取；稀疏 Reader 造 2^40 大小文件、空隙只给 1 字节零。

///|
fn tst_hex(hex : String) -> Bytes {
  let out : Array[Byte] = []
  let mut i = 0
  while i + 1 < hex.length() {
    let hi = hex[i].to_int()
    let lo = hex[i + 1].to_int()
    // 大小写十六进制都认（节字面量是大写）
    let hv = if hi >= 'a'.to_int() {
      hi - 'a'.to_int() + 10
    } else if hi >= 'A'.to_int() {
      hi - 'A'.to_int() + 10
    } else {
      hi - '0'.to_int()
    }
    let lv = if lo >= 'a'.to_int() {
      lo - 'a'.to_int() + 10
    } else if lo >= 'A'.to_int() {
      lo - 'A'.to_int() + 10
    } else {
      lo - '0'.to_int()
    }
    out.push((hv * 16 + lv).to_byte())
    i = i + 2
  }
  Bytes::from_array(out)
}

///|
/// PAT：table 0x00、tsid 0x1234、版本 0、current_next 1、节目 1 → PMT PID 0x0100、节目 2 → PMT PID 0x0200
fn tst_pat() -> Bytes {
  tst_hex("00B0111234C100000001E1000002E200C354EBF0")
}

///|
/// PMT 节目 1（PID 0x0100）：PCR 0x0101；AVC 0x0101；AAC ADTS 0x0102 带语言 eng
fn tst_pmt1() -> Bytes {
  tst_hex("02B01D0001C10000E101F0001BE101F0000FE102F0060A04656E6701D66F2235")
}

///|
/// PMT 节目 2（PID 0x0200）：PCR 0x0201；HEVC 0x0201；私有数据 0x0202 带注册 AC-3；stream_type 0x81 的 0x0203（不猜）
fn tst_pmt2() -> Bytes {
  tst_hex(
    "02B0220002C10000E201F00024E201F00006E202F006050441432D3381E203F000A84E5E18",
  )
}

///|
/// 跨包的长 PMT（214 字节）：program_info 里塞 182 字节私有描述符，其余同 PMT1；CRC 由独立实现算好
fn tst_pmt1_long() -> Bytes {
  tst_hex("02B0D30001C10000E101F0B680B4") +
  Bytes::make(180, 0) +
  tst_hex("1BE101F0000FE102F0060A04656E6701592276CA")
}

///|
/// 多节 PAT（同包两节）：section 0 / last 1，各列一个节目
fn tst_pat_s0() -> Bytes {
  tst_hex("00B00D1234C100010001E1009A3E2CE9")
}

///|
fn tst_pat_s1() -> Bytes {
  tst_hex("00B00D1234C101010002E200F1948BCB")
}

///|
/// 只有负载的包（afc 01）：负载 + 0xFF 填充到 184
fn tst_packet(pid : Int32, pusi : Bool, cc : Int32, payload : Bytes) -> Bytes {
  let b1 = (if pusi { 0x40 } else { 0 }) | ((pid >> 8) & 0x1F)
  let head = Bytes::from_array([
    0x47,
    b1.to_byte(),
    (pid & 0xFF).to_byte(),
    (0x10 | (cc & 0x0F)).to_byte(),
  ])
  let fill = 184 - payload.length()
  head + payload + Bytes::make(fill, 0xFF)
}

///|
/// 负载起始的 PSI 包：pointer_field = 0 + 节
fn tst_psi_packet(pid : Int32, cc : Int32, section : Bytes) -> Bytes {
  tst_packet(pid, true, cc, b"\x00" + section)
}

///|
/// 带适配字段的包（afc 11）：afl = 1 + 6，random_access + PCR 标志、PCR 6 字节零，再接负载
fn tst_af_packet(
  pid : Int32,
  pusi : Bool,
  cc : Int32,
  payload : Bytes,
) -> Bytes {
  let b1 = (if pusi { 0x40 } else { 0 }) | ((pid >> 8) & 0x1F)
  let head = Bytes::from_array([
    0x47,
    b1.to_byte(),
    (pid & 0xFF).to_byte(),
    (0x30 | (cc & 0x0F)).to_byte(),
  ])
  let af = Bytes::from_array([0x07, 0x50, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00])
  let fill = 184 - af.length() - payload.length()
  head + af + payload + Bytes::make(fill, 0xFF)
}

///|
/// 空包（PID 0x1FFF）
fn tst_null_packet() -> Bytes {
  Bytes::from_array([0x47, 0x1F, 0xFF, 0x10]) + Bytes::make(184, 0xFF)
}

///|
/// PES 包（本质，PID 0x0101 / 0x0102）：PES 起始码 00 00 01 E0，后面随意
fn tst_pes_packet(pid : Int32, cc : Int32) -> Bytes {
  tst_af_packet(pid, true, cc, b"\x00\x00\x01\xE0\x00\x00\x80\x00\x00")
}

///|
/// M2TS：每包前 4 字节 TP_extra_header
fn tst_m2ts(packets : Bytes) -> Bytes {
  let out : Array[Byte] = []
  let mut i = 0
  while i < packets.length() {
    for k in [0x20, 0x00, 0x00, 0x00] {
      out.push(k.to_byte())
    }
    for k in 0..<188 {
      out.push(packets[i + k])
    }
    i = i + 188
  }
  Bytes::from_array(out)
}

///|
/// 基本正例的包序列：PAT、PMT1、PMT2、PES（适配字段）、空包、PES
fn tst_basic_packets() -> Bytes {
  tst_psi_packet(0x0000, 0, tst_pat()) +
  tst_psi_packet(0x0100, 0, tst_pmt1()) +
  tst_psi_packet(0x0200, 0, tst_pmt2()) +
  tst_pes_packet(0x0101, 0) +
  tst_null_packet() +
  tst_pes_packet(0x0102, 0)
}

///|
struct TstReader {
  data : Bytes
  mut calls : Int32
  mut bytes : Int64
  mut fail_from : Int64
}

///|
impl @moodiainfo.Reader for TstReader with fn length(self : TstReader) -> Int64 raise @moodiainfo.ReaderError {
  self.data.length().to_int64()
}

///|
impl @moodiainfo.Reader for TstReader with fn read(
  self : TstReader,
  at~ : Int64,
  len~ : Int32,
) -> Bytes raise @moodiainfo.ReaderError {
  if self.fail_from >= 0L && at >= self.fail_from {
    raise @moodiainfo.ReaderError::Io(source="tst fixture: io error")
  }
  self.calls = self.calls + 1
  let n = self.data.length().to_int64()
  if at >= n {
    return b""
  }
  let stop = if at + len.to_int64() > n { n } else { at + len.to_int64() }
  self.bytes = self.bytes + (stop - at)
  self.data[at.to_int():stop.to_int()].to_owned()
}

///|
fn tst_reader(data : Bytes) -> TstReader {
  { data, calls: 0, bytes: 0L, fail_from: -1L, }
}

///|
/// 稀疏 Reader：只有 prefix 是真实数据，其后全是空隙（只给 1 字节零、不分配）；文件大小 2^40
struct TstSparseReader {
  prefix : Bytes
  mut calls : Int32
  mut gap_bytes : Int64
  mut max_end : Int64
}

///|
impl @moodiainfo.Reader for TstSparseReader with fn length(
  self : TstSparseReader,
) -> Int64 raise @moodiainfo.ReaderError {
  ignore(self)
  1099511627776L
}

///|
impl @moodiainfo.Reader for TstSparseReader with fn read(
  self : TstSparseReader,
  at~ : Int64,
  len~ : Int32,
) -> Bytes raise @moodiainfo.ReaderError {
  self.calls = self.calls + 1
  let n = self.prefix.length().to_int64()
  if at >= n {
    self.gap_bytes = self.gap_bytes + 1L
    b"\x00"
  } else {
    let stop = if at + len.to_int64() > n { n } else { at + len.to_int64() }
    // 只记实际给出的末端（请求长度可以很大，按 size 封顶是产品的事）
    if stop > self.max_end {
      self.max_end = stop
    }
    self.prefix[at.to_int():stop.to_int()].to_owned()
  }
}

///|
/// 轨 ID / 编码名（不分轨种，只读前两个公共字段）
fn tst_track_id(t : @moodiainfo.Track) -> Int32 raise {
  match t {
    @moodiainfo.Track::Video(v) => v.id
    @moodiainfo.Track::Audio(a) => a.id
    @moodiainfo.Track::Data(d) => d.id
    _ => fail("unexpected track kind")
  }
}

///|
fn tst_track_codec(t : @moodiainfo.Track) -> String? raise {
  match t {
    @moodiainfo.Track::Video(v) => v.codec
    @moodiainfo.Track::Audio(a) => a.codec
    @moodiainfo.Track::Data(d) => d.codec
    _ => fail("unexpected track kind")
  }
}

///|
/// ts_timing_joint1：extra = 第二段标签的精确增量（ts_packet_stats 恒 1 条 + 有包的绑定 PID 每条 pes 标签 + 有 PCR 的节目每条 pcr 标签）
fn tst_expect_basic_tracks(
  r : @moodiainfo.Report,
  extra~ : Int32 = 0,
) -> Unit raise {
  assert_eq(r.container, @moodiainfo.Container::MpegTs(false))
  assert_eq(r.duration, None)
  assert_eq(r.bitrate, None)
  assert_eq(r.tracks.length(), 5)
  let v = match r.tracks[0] {
    @moodiainfo.Track::Video(v) => v
    _ => fail("expected video")
  }
  assert_eq(
    (v.id, v.codec, v.codec_id, v.language),
    (0x101, Some("h264"), Some("stream_type 0x1B"), None),
  )
  assert_eq(
    (v.width, v.height, v.frame_rate, v.duration, v.bitrate),
    (0, 0, None, None, None),
  )
  let a = match r.tracks[1] {
    @moodiainfo.Track::Audio(a) => a
    _ => fail("expected audio")
  }
  assert_eq(
    (a.id, a.codec, a.codec_id, a.language, a.duration, a.sample_rate),
    (0x102, Some("aac"), Some("stream_type 0x0F"), Some("eng"), None, None),
  )
  let v2 = match r.tracks[2] {
    @moodiainfo.Track::Video(v2) => v2
    _ => fail("expected video 2")
  }
  assert_eq(
    (v2.id, v2.codec, v2.codec_id),
    (0x201, Some("hevc"), Some("stream_type 0x24")),
  )
  let d1 = match r.tracks[3] {
    @moodiainfo.Track::Data(d1) => d1
    _ => fail("expected data")
  }
  assert_eq(
    (d1.id, d1.codec, d1.codec_id),
    (0x202, None, Some("stream_type 0x06, registration AC-3")),
  )
  let d2 = match r.tracks[4] {
    @moodiainfo.Track::Data(d2) => d2
    _ => fail("expected data 2")
  }
  assert_eq(
    (d2.id, d2.codec, d2.codec_id),
    (0x203, None, Some("stream_type 0x81")),
  )
  assert_eq(r.tags.length(), 3 + extra)
  assert_eq((r.tags[0].key, r.tags[0].value), ("transport_stream_id", "4660"))
  assert_eq(r.tags[1].key, "program 1")
  assert_eq(r.tags[1].value, "pmt_pid 0x100, pcr_pid 0x101")
  assert_eq(
    (r.tags[2].key, r.tags[2].value),
    ("program 2", "pmt_pid 0x200, pcr_pid 0x201"),
  )
}

///|
async test "TS probe 正例：PAT → 两个 PMT → 五条轨（AVC / AAC-ADTS eng / HEVC / 私有 AC-3 注册 / 0x81 原值），时长码率帧率不报；PES 与空包不碰；读量有界" {
  let f = tst_basic_packets()
  let rd = tst_reader(f)
  let r = @moodiainfo.probe(rd)
  // 增量 4 = ts_packet_stats 1 + pcr 0x101 诊断 1 + pes 0x0101 / pes 0x0102 两条（两个 PES 包都在绑定 PID 上）。
  // 计时 PCR 坏值归属复核：PES 包的适配字段带 PCR 标志 + 六个零字节（reserved 非法），0x101 是节目 1 的时钟源 →
  // 恰新增一条诊断标签（program 1、pcr 0、pcr_bad 1，无有效读数）；首败见复核记录
  tst_expect_basic_tracks(r, extra=4)
  // 第二段标签的键与顺序：接在既有 PSI 标签之后
  assert_eq(r.tags[3].key, "ts_packet_stats")
  assert_eq(r.tags[4].key, "pcr 0x101")
  assert_eq(
    r.tags[4].value,
    "program 1, pcr 0 (no valid PCR on this pid), pcr_bad 1",
  )
  assert_eq(r.tags[5].key, "pes 0x101")
  assert_eq(r.tags[6].key, "pes 0x102")
  assert_eq(r.file_size, f.length().to_int64())
  // 头窗 2 次 + 一窗；总字节 < 64 包 × 188 + 头
  assert_true(rd.calls <= 4)
  assert_true(rd.bytes < 13000L)
}

///|
async test "TS probe JSON：kind mpeg_ts、label MPEG-TS、轨 codec / codec_id / language / 空字段为 null、无帧率码率" {
  let r = @moodiainfo.probe(@moodiainfo.memory_reader(tst_basic_packets()))
  let j = r.to_json_string(indent=0)
  assert_true(j.contains("\"kind\":\"mpeg_ts\",\"label\":\"MPEG-TS\""))
  assert_true(
    j.contains("\"codec\":\"h264\",\"codec_id\":\"stream_type 0x1B\""),
  )
  assert_true(
    j.contains(
      "\"codec\":\"aac\",\"codec_id\":\"stream_type 0x0F\",\"title\":null,\"language\":\"eng\"",
    ),
  )
  assert_true(
    j.contains(
      "\"codec\":null,\"codec_id\":\"stream_type 0x06, registration AC-3\"",
    ),
  )
  assert_true(j.contains("\"key\":\"transport_stream_id\",\"value\":\"4660\""))
  assert_false(j.contains("\"frame_rate\":{"))
  assert_false(j.contains("\"bitrate\":{\""))
}

///|
async test "M2TS（192 字节包、4 字节前缀）probe：容器 MpegTs(true)、轨同 TS 正例；JSON label M2TS" {
  let f = tst_m2ts(tst_basic_packets())
  let r = @moodiainfo.probe(@moodiainfo.memory_reader(f))
  assert_eq(r.container, @moodiainfo.Container::MpegTs(true))
  assert_eq(r.tracks.length(), 5)
  let v = match r.tracks[0] {
    @moodiainfo.Track::Video(v) => v
    _ => fail("expected video")
  }
  assert_eq((v.id, v.codec), (0x101, Some("h264")))
  let a = match r.tracks[1] {
    @moodiainfo.Track::Audio(a) => a
    _ => fail("expected audio")
  }
  assert_eq((a.id, a.language), (0x102, Some("eng")))
  let j = r.to_json_string(indent=0)
  assert_true(j.contains("\"label\":\"M2TS\""))
}

///|
async test "多包拼节 + 同包多节 + 多节 PAT：214 字节的 PMT1 跨两包（首包装 183 字节、续包装余下 31 + 填充）、PAT 两节同包 → 五条轨齐" {
  let pmt1 = tst_pmt1_long()
  let f = tst_packet(0x0000, true, 0, b"\x00" + tst_pat_s0() + tst_pat_s1()) +
    tst_packet(0x0100, true, 0, b"\x00" + pmt1[0:183].to_owned()) +
    tst_packet(0x0100, false, 1, pmt1[183:].to_owned()) +
    tst_psi_packet(0x0200, 0, tst_pmt2())
  let r = @moodiainfo.probe(@moodiainfo.memory_reader(f))
  // 增量 1 = 只有 ts_packet_stats（纯 PSI 文件）
  tst_expect_basic_tracks(r, extra=1)
}

///|
async test "PMT 在 PAT 之前：PMT1、PMT2 先到，PAT 后到 → 照样接回，五条轨" {
  let f = tst_psi_packet(0x0100, 0, tst_pmt1()) +
    tst_psi_packet(0x0200, 0, tst_pmt2()) +
    tst_psi_packet(0x0000, 0, tst_pat())
  let r = @moodiainfo.probe(@moodiainfo.memory_reader(f))
  // 增量 1 = 只有 ts_packet_stats（纯 PSI 文件）
  tst_expect_basic_tracks(r, extra=1)
}

///|
async test "坏 CRC 隔离：PAT CRC 坏 → 零轨、容器仍是 TS、标签空；只有 PMT1 坏 → 节目 2 的三条轨照出、节目 1 不出" {
  let bad_pat = tst_hex("00B0111234C100000001E1000002E200C354EBF1")
  let r0 = @moodiainfo.probe(
    @moodiainfo.memory_reader(
      tst_psi_packet(0x0000, 0, bad_pat) + tst_psi_packet(0x0100, 0, tst_pmt1()),
    ),
  )
  assert_eq(r0.container, @moodiainfo.Container::MpegTs(false))
  // 坏 CRC 的 PAT 没应用：零轨；标签 = psi_scan（bad_crc 1）+ 增量 1 = ts_packet_stats（无绑定 PES、无 PCR 包）
  assert_eq((r0.tracks.length(), r0.tags.length()), (0, 2))
  // 坏 PAT 后文件就完了（PMT 没到）：psi_scan 同时记截断
  assert_eq(
    (r0.tags[0].key, r0.tags[0].value),
    ("psi_scan", "truncated, bad_crc 1"),
  )
  let bad_pmt1 = tst_hex(
    "02B01D0001C10000E101F0001BE101F0000FE102F0060A04656E6701D66F2230",
  )
  let r = @moodiainfo.probe(
    @moodiainfo.memory_reader(
      tst_psi_packet(0x0000, 0, tst_pat()) +
      tst_psi_packet(0x0100, 0, bad_pmt1) +
      tst_psi_packet(0x0200, 0, tst_pmt2()),
    ),
  )
  assert_eq(r.tracks.length(), 3)
  assert_eq(tst_track_id(r.tracks[0]), 0x201)
  // 增量 1 = ts_packet_stats（纯 PSI 文件）
  assert_eq(r.tags.length(), 4)
  assert_eq(r.tags[1].key, "program 2")
  assert_eq(
    (r.tags[2].key, r.tags[2].value),
    ("psi_scan", "truncated, bad_crc 1"),
  )
  assert_eq(r.tags[3].key, "ts_packet_stats")
}

///|
async test "截断：文件在 PMT2 包中途结束 → 只有节目 1 的两条轨；容器仍是 TS" {
  let whole = tst_basic_packets()
  let cut = whole[0:2 * 188 + 100].to_owned()
  let r = @moodiainfo.probe(@moodiainfo.memory_reader(cut))
  assert_eq(r.container, @moodiainfo.Container::MpegTs(false))
  assert_eq(r.tracks.length(), 2)
  assert_eq(
    (tst_track_id(r.tracks[0]), tst_track_id(r.tracks[1])),
    (0x101, 0x102),
  )
}

///|
async test "失步：前三个 PSI 包好、第四包同步字节坏 → 已证的五条轨保留、停在坏包；不崩、容器仍是 TS、psi_scan 记 bad_sync 1" {
  // sniff 要前三包（0 / 188 / 376）同步字节都对才认 TS，所以坏包放第四个
  let bad = Bytes::from_array([0x46, 0x1F, 0xFF, 0x10]) + Bytes::make(184, 0xFF)
  let f = tst_psi_packet(0x0000, 0, tst_pat()) +
    tst_psi_packet(0x0100, 0, tst_pmt1()) +
    tst_psi_packet(0x0200, 0, tst_pmt2()) +
    bad
  let r = @moodiainfo.probe(@moodiainfo.memory_reader(f))
  assert_eq(r.container, @moodiainfo.Container::MpegTs(false))
  assert_eq(r.tracks.length(), 5)
  // 增量 1 = ts_packet_stats（纯 PSI 文件 + 一个坏包）
  assert_eq(r.tags.length(), 5)
  assert_eq(
    (r.tags[3].key, r.tags[3].value),
    ("psi_scan", "truncated, bad_sync 1"),
  )
}

///|
async test "非节目数据不冒充媒体：NIT（table 0x40，PID 0x10）、SDT（0x42，PID 0x11）、PES 都不出轨；只有 PAT 时标签只有 tsid" {
  let nit = tst_hex("40F00A0001C10000000001E010000000000000000")
  let sdt = tst_hex("42F00A0001C10000000001F010000000000000000")
  let f = tst_psi_packet(0x0010, 0, nit) +
    tst_psi_packet(0x0011, 0, sdt) +
    tst_pes_packet(0x0101, 0) +
    tst_psi_packet(0x0000, 0, tst_pat())
  let r = @moodiainfo.probe(@moodiainfo.memory_reader(f))
  assert_eq(r.container, @moodiainfo.Container::MpegTs(false))
  assert_eq(r.tracks.length(), 0)
  // 增量 1 = ts_packet_stats（那个 PES 包没绑定 → unmapped，不出 pes 标签）
  assert_eq(r.tags.length(), 3)
  assert_eq(r.tags[0].key, "transport_stream_id")
  // 文件到尾 PMT 没来：psi_scan 如实记截断
  assert_eq((r.tags[1].key, r.tags[1].value), ("psi_scan", "truncated"))
}

///|
async test "版本与 current_next：PAT 版本 1 重列（节目 1 → PMT 0x0300）后只出新映射的轨；同版 current_next = 0 的 PAT 不应用；PMT 版本 1 替换版本 0 的流" {
  // PAT v1：tsid 0x1234、节目 1 → 0x0300（无节目 2）
  let pat_v1 = tst_hex("00B00D1234C300000001E300ED6F0549")
  // PAT 版本 1、current_next = 0（C02 → 节目 1 改指 0x0400）：不应应用
  let pat_v1_next0 = tst_hex("00B00D1234C200000001E40095F71322")
  // PMT 节目 1 on 0x0300 v0：一条 MPEG-2 视频 0x0301
  let pmt_v0 = tst_hex("02B0120001C10000E301F00002E301F0009828323E")
  // PMT 节目 1 v1：换成 AVC 0x0302 + 一条 0x05 私有节 0x0303
  let pmt_v1 = tst_hex("02B0170001C30000E301F0001BE302F00005E303F0005C725982")
  let f = tst_psi_packet(0x0000, 0, tst_pat()) +
    tst_psi_packet(0x0100, 0, tst_pmt1()) +
    tst_psi_packet(0x0300, 0, pmt_v0) +
    tst_psi_packet(0x0000, 1, pat_v1) +
    tst_psi_packet(0x0000, 2, pat_v1_next0) +
    tst_psi_packet(0x0300, 1, pmt_v1)
  let r = @moodiainfo.probe(@moodiainfo.memory_reader(f))
  assert_eq(r.tracks.length(), 2)
  let v = match r.tracks[0] {
    @moodiainfo.Track::Video(v) => v
    _ => fail("expected video")
  }
  assert_eq(
    (v.id, v.codec, v.codec_id),
    (0x302, Some("h264"), Some("stream_type 0x1B")),
  )
  let ids : Array[Int32] = []
  for t in r.tracks {
    ids.push(tst_track_id(t))
  }
  assert_eq(ids, [0x302, 0x303])
  // 增量 1 = ts_packet_stats（纯 PSI 文件）
  assert_eq(r.tags.length(), 3)
  assert_eq(r.tags[1].value, "pmt_pid 0x300, pcr_pid 0x301")
}

///|
async test "描述符界与节长度：PMT 的 ES_info_length 越过节尾（CRC 对）→ 整节作废、节目无 PMT；PAT section_length 0x3FF 超 1021 → 作废；适配字段长度 184 → 该包跳过" {
  let pmt_bad_eil = tst_hex("02B0120001C10000E301F00002E301F00FA0678F83")
  let pat_huge = tst_hex("00B3FF1234C10000")
  let af_bad = Bytes::from_array([0x47, 0x40, 0x00, 0x30, 0xB8]) +
    Bytes::make(183, 0xFF)
  let r0 = @moodiainfo.probe(
    @moodiainfo.memory_reader(
      tst_psi_packet(0x0000, 0, tst_pat()) +
      tst_psi_packet(0x0100, 0, pmt_bad_eil),
    ),
  )
  // 增量 1 = ts_packet_stats（纯 PSI 文件；节目 1 无 PMT → 不出 pes）
  assert_eq((r0.tracks.length(), r0.tags.length()), (0, 3))
  assert_eq(r0.tags[1].value, "truncated, bad_sections 1")
  let r1 = @moodiainfo.probe(
    @moodiainfo.memory_reader(
      tst_psi_packet(0x0000, 0, pat_huge) +
      tst_psi_packet(0x0100, 0, tst_pmt1()),
    ),
  )
  // 增量 1 = ts_packet_stats（PAT 作废、PMT 待接 → 零轨）
  assert_eq((r1.tracks.length(), r1.tags.length()), (0, 2))
  assert_eq(r1.tags[0].value, "truncated, bad_sections 1")
  let r2 = @moodiainfo.probe(
    @moodiainfo.memory_reader(af_bad + tst_psi_packet(0x0000, 0, tst_pat())),
  )
  assert_eq(
    (r2.container, r2.tracks.length()),
    (@moodiainfo.Container::MpegTs(false), 0),
  )
}

///|
async test "冲突 / 重复 PID：同一 PMT 里同一基本 PID 两次 → 只出一条；两个节目各指同一 PID 0x0101 → 两条都出、ID 相同" {
  // PMT 节目 1：0x0101 两次 + 0x0102
  let pmt_dup = tst_hex(
    "02B01C0001C10000E101F0001BE101F0001BE101F0000FE102F000D961B983",
  )
  // PMT 节目 2：HEVC 0x0101
  let pmt2_share = tst_hex("02B0120002C10000E201F00024E101F0005A941A0F")
  let f = tst_psi_packet(0x0000, 0, tst_pat()) +
    tst_psi_packet(0x0100, 0, pmt_dup) +
    tst_psi_packet(0x0200, 0, pmt2_share)
  let r = @moodiainfo.probe(@moodiainfo.memory_reader(f))
  assert_eq(r.tracks.length(), 3)
  assert_eq(
    (tst_track_id(r.tracks[0]), tst_track_codec(r.tracks[0])),
    (0x101, Some("h264")),
  )
  assert_eq(
    (tst_track_id(r.tracks[1]), tst_track_codec(r.tracks[1])),
    (0x102, Some("aac")),
  )
  assert_eq(
    (tst_track_id(r.tracks[2]), tst_track_codec(r.tracks[2])),
    (0x101, Some("hevc")),
  )
}

///|
async test "超大虚拟 Reader（2^40）：真实数据只有前三包，之后空隙 → 收齐 PSI 即停、不按 size 分配、不无限扫；读请求 ≤ 3、空隙字节 0" {
  let rd = TstSparseReader::{
    prefix: tst_psi_packet(0x0000, 0, tst_pat()) +
    tst_psi_packet(0x0100, 0, tst_pmt1()) +
    tst_psi_packet(0x0200, 0, tst_pmt2()),
    calls: 0,
    gap_bytes: 0L,
    max_end: 0L,
  }
  let r = @moodiainfo.probe(rd)
  assert_eq(r.file_size, 1099511627776L)
  assert_eq(r.container, @moodiainfo.Container::MpegTs(false))
  assert_eq(r.tracks.length(), 5)
  assert_true(rd.calls <= 3)
  assert_eq(rd.gap_bytes, 0L)
  assert_true(rd.max_end <= 564L)
}

///|
/// 恰 1024 字节的 PMT（section_length 1021 = 上限）：program_info 塞 998 字节私有描述符（3×257 + 227），再接 AVC + AAC；
/// CRC 由独立实现算好。跨 6 个包：首包 183、四个满包 184、末包 105 + 79 字节填充
fn tst_pmt_1024() -> Bytes {
  let desc = Bytes::from_array([0x80, 0xFF]) +
    Bytes::make(255, 0) +
    (Bytes::from_array([0x80, 0xFF]) + Bytes::make(255, 0)) +
    (Bytes::from_array([0x80, 0xFF]) + Bytes::make(255, 0)) +
    (Bytes::from_array([0x80, 0xE1]) + Bytes::make(225, 0))
  tst_hex("02B3FD0001C10000E101F3E6") +
  desc +
  tst_hex("1BE101F0000FE102F00055083832")
}

///|
/// 把一个节按 TS 负载切成包：首包 PUSI（pointer 0 + 183 字节）、后续满包 184、末包余下 + 填充
fn tst_section_packets(pid : Int32, cc0 : Int32, section : Bytes) -> Bytes {
  let first = tst_packet(pid, true, cc0, b"\x00" + section[0:183].to_owned())
  let rest = section[183:].to_owned()
  let mut out = first
  let mut i = 0
  let mut cc = cc0 + 1
  while i < rest.length() {
    let take = if rest.length() - i > 184 { 184 } else { rest.length() - i }
    out = out + tst_packet(pid, false, cc, rest[i:i + take].to_owned())
    i = i + take
    cc = cc + 1
  }
  out
}

///|
/// 短读 Reader：每次最多给 max_read 字节（真实短读：一整包 + 半包），到尾给空
struct TstShortReader {
  data : Bytes
  max_read : Int32
  mut calls : Int32
}

///|
impl @moodiainfo.Reader for TstShortReader with fn length(self : TstShortReader) -> Int64 raise @moodiainfo.ReaderError {
  self.data.length().to_int64()
}

///|
impl @moodiainfo.Reader for TstShortReader with fn read(
  self : TstShortReader,
  at~ : Int64,
  len~ : Int32,
) -> Bytes raise @moodiainfo.ReaderError {
  self.calls = self.calls + 1
  let n = self.data.length().to_int64()
  if at >= n {
    return b""
  }
  let want = if len > self.max_read { self.max_read } else { len }
  let stop = if at + want.to_int64() > n { n } else { at + want.to_int64() }
  self.data[at.to_int():stop.to_int()].to_owned()
}

///|
async test "多节 PAT 跨 512 头窗：节 0（last 1）+ PMT1 在前两包，节 1 + 第二节目在第三包起 → TS 与 M2TS 都出齐五条轨" {
  let pkts = tst_psi_packet(0x0000, 0, tst_pat_s0()) +
    tst_psi_packet(0x0100, 0, tst_pmt1()) +
    tst_psi_packet(0x0000, 1, tst_pat_s1()) +
    tst_psi_packet(0x0200, 0, tst_pmt2())
  let r = @moodiainfo.probe(@moodiainfo.memory_reader(pkts))
  // 增量 1 = 只有 ts_packet_stats（纯 PSI 文件）
  tst_expect_basic_tracks(r, extra=1)
  let r2 = @moodiainfo.probe(@moodiainfo.memory_reader(tst_m2ts(pkts)))
  assert_eq(r2.container, @moodiainfo.Container::MpegTs(true))
  assert_eq(r2.tracks.length(), 5)
  // 增量 1 = ts_packet_stats（M2TS 同样；192 字节包）
  assert_eq(r2.tags.length(), 4)
}

///|
async test "缺节：PAT 节 0 说 last 1 但节 1 永远不来 → 不算收齐，到文件尾如实记截断；只有节目 1 的轨" {
  let f = tst_psi_packet(0x0000, 0, tst_pat_s0()) +
    tst_psi_packet(0x0100, 0, tst_pmt1()) +
    tst_null_packet()
  let r = @moodiainfo.probe(@moodiainfo.memory_reader(f))
  assert_eq(r.tracks.length(), 2)
  // 增量 1 = ts_packet_stats（PSI + 空包；无 PES、无 PCR）
  assert_eq(r.tags.length(), 4)
  assert_eq(r.tags[1].key, "program 1")
  assert_eq((r.tags[2].key, r.tags[2].value), ("psi_scan", "truncated"))
}

///|
async test "乱序：PAT 节 1 先到、节 0 后到（各带自己的 PMT）→ 两个节目都出、五条轨齐" {
  let f = tst_psi_packet(0x0000, 0, tst_pat_s1()) +
    tst_psi_packet(0x0200, 0, tst_pmt2()) +
    tst_psi_packet(0x0000, 1, tst_pat_s0()) +
    tst_psi_packet(0x0100, 0, tst_pmt1())
  let r = @moodiainfo.probe(@moodiainfo.memory_reader(f))
  // 节目顺序按 PAT 解析顺序：这里节 1 先到 → 节目 2 在前
  assert_eq(r.tracks.length(), 5)
  assert_eq(tst_track_id(r.tracks[0]), 0x201)
  assert_eq(tst_track_id(r.tracks[3]), 0x101)
  // 增量 1 = ts_packet_stats（纯 PSI 文件）
  assert_eq(r.tags.length(), 4)
  assert_eq(r.tags[1].key, "program 2")
  assert_eq(r.tags[2].key, "program 1")
}

///|
async test "恰 1024 字节的合法节 + 包尾填充：按需续拼、拼够即解析，填充不算超限 → 节目 1 两条轨" {
  let f = tst_psi_packet(0x0000, 0, tst_pat()) +
    tst_section_packets(0x0100, 0, tst_pmt_1024())
  let r = @moodiainfo.probe(@moodiainfo.memory_reader(f))
  assert_eq(r.tracks.length(), 2)
  assert_eq(
    (tst_track_id(r.tracks[0]), tst_track_id(r.tracks[1])),
    (0x101, 0x102),
  )
  let tags : Array[String] = []
  for t in r.tags {
    tags.push(t.key + "=" + t.value)
  }
  // PAT 还列了节目 2（没给 PMT）→ PSI 没收齐，如实记截断；不影响本例要证的节解析
  // 增量 1 = ts_packet_stats（7 包全是 PSI / 填充续包；无 PES、无 PCR）
  assert_eq(tags, [
    "transport_stream_id=4660", "program 1=pmt_pid 0x100, pcr_pid 0x101", "psi_scan=truncated",
    "ts_packet_stats=packets 7 (188 bytes), null 0, error 0, scrambled 0, duplicate 0, dup_conflict 0, cc_jump 0, psi 7, unmapped 0, ambiguous 0, coverage full",
  ])
}

///|
/// 版本 1 的 PMT（节目 1、section 0 / last 0、只一条 AVC 0x0101）：长度、节号、CRC 全对的「异内容」对照
fn tst_pmt_v1_avc() -> Bytes {
  tst_hex("02B0120001C30000E101F0001BE101F0004029FB17")
}

///|
async test "相同计数：真重复（内容相同）不断链；异内容（同 cc0 的 PUSI 包、另一份合法 PMT）→ 旧片段作废、按独立新起点恢复成版本 1 的一条轨；异内容无 PUSI → 旧片段作废且丢弃 → 零轨" {
  // 真重复：起始包原样重发 → 第二个丢掉，cc1 续拼照常 → 版本 0 两条轨
  let f1 = tst_psi_packet(0x0000, 0, tst_pat()) +
    tst_long_start() +
    tst_long_start() +
    tst_long_cont(1)
  tst_assert_packets(f1[188:].to_owned(), pid=0x100)
  let r1 = @moodiainfo.probe(@moodiainfo.memory_reader(f1))
  assert_eq(r1.tracks.length(), 2)
  assert_eq(
    (tst_track_id(r1.tracks[0]), tst_track_id(r1.tracks[1])),
    (0x101, 0x102),
  )
  // 异内容（PUSI、同 cc0）：旧片段不可接续；新节独立解析 → 版本 1 的一条轨
  let f2 = tst_psi_packet(0x0000, 0, tst_pat()) +
    tst_long_start() +
    tst_psi_packet(0x0100, 0, tst_pmt_v1_avc()) +
    tst_long_cont(1)
  let r2 = @moodiainfo.probe(@moodiainfo.memory_reader(f2))
  assert_eq(r2.tracks.length(), 1)
  assert_eq(tst_track_id(r2.tracks[0]), 0x101)
  let v = match r2.tracks[0] {
    @moodiainfo.Track::Video(v) => v
    _ => fail("expected video")
  }
  assert_eq((v.codec, v.codec_id), (Some("h264"), Some("stream_type 0x1B")))
  // 异内容（无 PUSI、同 cc0）：旧片段作废，这包负载也丢 → 零轨
  let f3 = tst_psi_packet(0x0000, 0, tst_pat()) +
    tst_long_start() +
    tst_packet(0x0100, false, 0, Bytes::make(184, 0x5A))
  let r3 = @moodiainfo.probe(@moodiainfo.memory_reader(f3))
  assert_eq(r3.tracks.length(), 0)
}

///|
async test "缓存槽不等于未完节：上一节完整后，同 PID 再来无 PUSI 的整节（版本 1 的合法 PMT）不得当新节（轨仍是版本 0 的两条）；pointer 之前的伪节没有残节可补 → 忽略、只解析 pointer 之后的节" {
  let f1 = tst_psi_packet(0x0000, 0, tst_pat()) +
    tst_psi_packet(0x0100, 0, tst_pmt1()) +
    tst_packet(0x0100, false, 1, tst_pmt_v1_avc())
  let r1 = @moodiainfo.probe(@moodiainfo.memory_reader(f1))
  assert_eq(r1.tracks.length(), 2)
  assert_eq(
    (tst_track_id(r1.tracks[0]), tst_track_id(r1.tracks[1])),
    (0x101, 0x102),
  )
  // pointer_field = 4：前 4 字节是伪节尾巴（没有残节），pointer 之后才是真节
  let f2 = tst_psi_packet(0x0000, 0, tst_pat()) +
    tst_packet(0x0100, true, 0, b"\x04\x02\xB0\x12\x00" + tst_pmt1())
  let r2 = @moodiainfo.probe(@moodiainfo.memory_reader(f2))
  assert_eq(r2.tracks.length(), 2)
  assert_eq(
    (tst_track_id(r2.tracks[0]), tst_track_id(r2.tracks[1])),
    (0x101, 0x102),
  )
}

///|
/// 【勘误·ts_timing_joint2】夹具原为 afc 10 + afl 1（h222 2.4.3.5：afc=10 时 afl 必须 183，那个包其实是结构不合规的坏包，
/// 走的是坏包断链不是 discontinuity 断链）。按规范改成合法的仅适配字段包（afl 183、flags 0x80、填充 177），本例要证的
/// 「discontinuity 置位 → 续拼的节作废」才真正由 discontinuity 触发
async test "仅适配字段的中断：起始包之后来一个 afc 10（afl 183）、discontinuity 置位、无负载的包 → 续拼的节作废，续包不凭空开节 → 节目 1 无 PMT、零轨、如实记截断" {
  let long = tst_pmt1_long()
  let af_only = Bytes::from_array([0x47, 0x01, 0x00, 0x20, 0xB7, 0x80]) +
    Bytes::make(182, 0xFF)
  assert_eq(af_only.length(), 188)
  let f = tst_psi_packet(0x0000, 0, tst_pat()) +
    tst_packet(0x0100, true, 0, b"\x00" + long[0:183].to_owned()) +
    af_only +
    tst_packet(0x0100, false, 1, long[183:].to_owned())
  let r = @moodiainfo.probe(@moodiainfo.memory_reader(f))
  assert_eq(r.tracks.length(), 0)
  // 增量 1 = ts_packet_stats（PSI + 仅适配字段包；无绑定 PES、无 PCR）
  assert_eq(r.tags.length(), 3)
  assert_eq((r.tags[1].key, r.tags[1].value), ("psi_scan", "truncated"))
}

///|
/// 夹具自检：每个包都是 188 字节、0x47 打头、PID 0x0100 的包头是 0x41 0x00（错位的包不能拿来证明隔离）
fn tst_assert_packets(f : Bytes, pid~ : Int32 = -1) -> Unit raise {
  assert_eq(f.length() % 188, 0)
  let mut i = 0
  while i < f.length() {
    assert_eq(f[i].to_int(), 0x47)
    if pid >= 0 {
      assert_eq(((f[i + 1].to_int() & 0x1F) << 8) | f[i + 2].to_int(), pid)
    }
    i = i + 188
  }
}

///|
/// 起始包（cc0，长 PMT 前 183 字节）+ 续包（cc1，余下 31 + 填充）
fn tst_long_start() -> Bytes {
  tst_packet(0x0100, true, 0, b"\x00" + tst_pmt1_long()[0:183].to_owned())
}

///|
fn tst_long_cont(cc : Int32) -> Bytes {
  tst_packet(0x0100, false, cc, tst_pmt1_long()[183:].to_owned())
}

///|
async test "坏包前后不得拼成一节：起始 cc0 + 续包 cc1，中间夹同计数的坏包（tei 带负载 cc1 / 适配字段 184 的 afc 11 cc1）或不消耗计数的坏包（适配字段 184 的 afc 10）→ 续拼作废、零轨；无坏包对照出轨" {
  // 对照：没有坏包 → 两条轨
  let ctl = tst_psi_packet(0x0000, 0, tst_pat()) +
    tst_long_start() +
    tst_long_cont(1)
  // 对照里有 PAT（PID 0），只自检包长与同步字
  tst_assert_packets(ctl)
  let r0 = @moodiainfo.probe(@moodiainfo.memory_reader(ctl))
  assert_eq(r0.tracks.length(), 2)
  // 坏包 1：传输错误（tei），带负载、计数 cc1 被消耗；满 188 字节
  let tei = Bytes::from_array([0x47, 0xC1, 0x00, 0x11]) + Bytes::make(184, 0xFF)
  let f1 = tst_psi_packet(0x0000, 0, tst_pat()) +
    tst_long_start() +
    tei +
    tst_long_cont(1)
  tst_assert_packets(f1[188:].to_owned(), pid=0x100)
  let r1 = @moodiainfo.probe(@moodiainfo.memory_reader(f1))
  assert_eq(r1.tracks.length(), 0)
  // 坏包 2：afc 11（带负载）、适配字段长度 184 > 183，计数 cc1 被消耗
  let af_bad11 = Bytes::from_array([0x47, 0x41, 0x00, 0x31, 0xB8]) +
    Bytes::make(183, 0xFF)
  let r2 = @moodiainfo.probe(
    @moodiainfo.memory_reader(
      tst_psi_packet(0x0000, 0, tst_pat()) +
      tst_long_start() +
      af_bad11 +
      tst_long_cont(1),
    ),
  )
  assert_eq(r2.tracks.length(), 0)
  // 坏包 3：afc 10（无负载，不消耗计数）、适配字段长度 184 → 流不可信，续拼同样作废
  let af_bad10 = Bytes::from_array([0x47, 0x01, 0x00, 0x20, 0xB8]) +
    Bytes::make(183, 0xFF)
  let r3 = @moodiainfo.probe(
    @moodiainfo.memory_reader(
      tst_psi_packet(0x0000, 0, tst_pat()) +
      tst_long_start() +
      af_bad10 +
      tst_long_cont(1),
    ),
  )
  assert_eq(r3.tracks.length(), 0)
}

///|
/// 仅适配字段的包（afc 10），独立字面量：0x47 0x01 0x00 0x20 | afl 0xB7（=183）| 标志 0x00 | 182 个填充 = 188 字节
fn tst_af_only_ok() -> Bytes {
  Bytes::from_array([0x47, 0x01, 0x00, 0x20, 0xB7, 0x00]) +
  Bytes::make(182, 0xFF)
}

///|
/// 同上、只把标志改成 0x80（discontinuity_indicator）→ 中断对照
fn tst_af_only_disc() -> Bytes {
  Bytes::from_array([0x47, 0x01, 0x00, 0x20, 0xB7, 0x80]) +
  Bytes::make(182, 0xFF)
}

///|
/// 夹具自检：包长 188、同步字、afc、afl、标志字节
fn tst_assert_af_packet(
  p : Bytes,
  afc~ : Int32,
  afl~ : Int32,
  flags~ : Int32,
) -> Unit raise {
  assert_eq(p.length(), 188)
  assert_eq(p[0].to_int(), 0x47)
  assert_eq((p[3].to_int() >> 4) & 0x03, afc)
  assert_eq(p[4].to_int(), afl)
  assert_eq(p[5].to_int(), flags)
}

///|
async test "仅适配字段 afc 10、afl 0xB7（183）、标志 0x00 夹在起始与续包之间（无负载、不计数）→ 不断链，两条轨" {
  tst_assert_af_packet(tst_af_only_ok(), afc=2, afl=0xB7, flags=0x00)
  let f = tst_psi_packet(0x0000, 0, tst_pat()) +
    tst_long_start() +
    tst_af_only_ok() +
    tst_long_cont(1)
  tst_assert_packets(f[188:].to_owned(), pid=0x100)
  let r = @moodiainfo.probe(@moodiainfo.memory_reader(f))
  assert_eq(r.tracks.length(), 2)
}

///|
async test "仅适配字段 afc 10、afl 0xB7、标志 0x80（discontinuity）夹在中间 → 续拼的节作废、续包不凭空开节 → 零轨" {
  tst_assert_af_packet(tst_af_only_disc(), afc=2, afl=0xB7, flags=0x80)
  let f = tst_psi_packet(0x0000, 0, tst_pat()) +
    tst_long_start() +
    tst_af_only_disc() +
    tst_long_cont(1)
  tst_assert_packets(f[188:].to_owned(), pid=0x100)
  let r = @moodiainfo.probe(@moodiainfo.memory_reader(f))
  assert_eq(r.tracks.length(), 0)
}

///|
async test "仅适配字段 afl 0xBD（189 > 183）是异常反例：夹在中间 → 流不可信、续拼作废 → 零轨（产品不迎合错误夹具）" {
  let af_bad = Bytes::from_array([0x47, 0x01, 0x00, 0x20, 0xBD, 0x00]) +
    Bytes::make(182, 0xFF)
  tst_assert_af_packet(af_bad, afc=2, afl=0xBD, flags=0x00)
  let f = tst_psi_packet(0x0000, 0, tst_pat()) +
    tst_long_start() +
    af_bad +
    tst_long_cont(1)
  tst_assert_packets(f[188:].to_owned(), pid=0x100)
  let r = @moodiainfo.probe(@moodiainfo.memory_reader(f))
  assert_eq(r.tracks.length(), 0)
}

///|
/// 【勘误·ts_timing_joint2】h222 2.4.3.5（2181–2184）原文：afc=11 时 adaptation_field_length 只许 0..182、afc=10 时必须 183。
/// 初版这里写「按无负载处理、不断链（规范原文未核）」——原文核了：afc=11 声明 183 是结构不合规的坏包，
/// 按 ts_es.mbt 一直以来的口径：节作废（断链）、记 bad_sections 1、不带负载进续拼
async test "边界分开核（勘误）：afc 11 声明有负载、afl 0xB7（183）占满 = 规范不许的结构 → 坏包、续拼作废（bad_sections 1）、零轨" {
  let af11_full = Bytes::from_array([0x47, 0x41, 0x00, 0x30, 0xB7, 0x00]) +
    Bytes::make(182, 0xFF)
  tst_assert_af_packet(af11_full, afc=3, afl=0xB7, flags=0x00)
  let f = tst_psi_packet(0x0000, 0, tst_pat()) +
    tst_long_start() +
    af11_full +
    tst_long_cont(1)
  tst_assert_packets(f[188:].to_owned(), pid=0x100)
  let r = @moodiainfo.probe(@moodiainfo.memory_reader(f))
  assert_eq(r.tracks.length(), 0)
  // 标签 = tsid + psi_scan + 增量 1（ts_packet_stats）
  assert_eq(r.tags.length(), 3)
  assert_eq(
    (r.tags[1].key, r.tags[1].value),
    ("psi_scan", "truncated, bad_sections 1"),
  )
}

///|
async test "afc 11 带适配字段 1 字节标志 0x00（有负载、计数前进）的续包：负载正是余下字节 → 不断链，两条轨" {
  let rest = tst_pmt1_long()[183:].to_owned()
  let cont = Bytes::from_array([0x47, 0x01, 0x00, 0x31, 0x01, 0x00]) +
    rest +
    Bytes::make(184 - 2 - rest.length(), 0xFF)
  assert_eq(cont.length(), 188)
  let f = tst_psi_packet(0x0000, 0, tst_pat()) + tst_long_start() + cont
  tst_assert_packets(f[188:].to_owned(), pid=0x100)
  let r = @moodiainfo.probe(@moodiainfo.memory_reader(f))
  assert_eq(r.tracks.length(), 2)
}

///|
async test "带负载且指示中断的续包不能沿用旧片段：起始 cc0 之后来的续包 afc 11、discontinuity 置位、负载正是余下字节 → 旧片段作废、续包负载丢弃 → 零轨；同一续包不置 discontinuity 则两条轨" {
  let rest = tst_pmt1_long()[183:].to_owned()
  let mk = fn(flags : Int32) -> Bytes {
    Bytes::from_array([0x47, 0x01, 0x00, 0x31, 0x01, flags.to_byte()]) +
    rest +
    Bytes::make(184 - 2 - rest.length(), 0xFF)
  }
  let f1 = tst_psi_packet(0x0000, 0, tst_pat()) + tst_long_start() + mk(0x80)
  tst_assert_packets(f1[188:].to_owned(), pid=0x100)
  let r1 = @moodiainfo.probe(@moodiainfo.memory_reader(f1))
  assert_eq(r1.tracks.length(), 0)
  let f2 = tst_psi_packet(0x0000, 0, tst_pat()) + tst_long_start() + mk(0x00)
  let r2 = @moodiainfo.probe(@moodiainfo.memory_reader(f2))
  assert_eq(r2.tracks.length(), 2)
}

///|
async test "真实短读：每次最多给 1.5 包 → 不按读窗长度推进、按包边界续读，收齐五条轨且不记截断；文件在半包处结束 → 记截断不记预算耗尽" {
  let whole = tst_basic_packets()
  let rd2 = TstShortReader::{ data: whole, max_read: 282, calls: 0, }
  let r = @moodiainfo.probe(rd2)
  assert_eq(r.tracks.length(), 5)
  // 增量 1 = ts_packet_stats（短读下 PSI 收齐即停、只扫到 3 个 PSI 包；后面的 PES 包没被读到 → 没有 pes 标签）
  assert_eq(r.tags.length(), 4)
  assert_eq(
    (r.tags[3].key, r.tags[3].value),
    (
      "ts_packet_stats", "packets_scanned 3 (188 bytes; total unknown, coverage prefix 564/1128 bytes, stop psi_complete), null 0, error 0, scrambled 0, duplicate 0, dup_conflict 0, cc_jump 0, psi 3, unmapped 0, ambiguous 0",
    ),
  )
  assert_true(rd2.calls <= 6)
  // 半包结束：头窗 512 后只剩 90 字节
  let cut = whole[0:2 * 188 + 90].to_owned()
  let r3 = @moodiainfo.probe(TstShortReader::{
    data: cut,
    max_read: 282,
    calls: 0,
  })
  assert_eq(r3.tracks.length(), 2)
  // 增量 1 = ts_packet_stats（第 3 包只剩 90 字节、不整包 → 没有 PES 包被处理）
  assert_eq(r3.tags.length(), 4)
  assert_eq((r3.tags[2].key, r3.tags[2].value), ("psi_scan", "truncated"))
}

///|
/// 零读 Reader：数据到 data 末尾为止，之后（文件没到尾）一律给空读
struct TstZeroReader {
  data : Bytes
  mut calls : Int32
}

///|
impl @moodiainfo.Reader for TstZeroReader with fn length(self : TstZeroReader) -> Int64 raise @moodiainfo.ReaderError {
  ignore(self)
  1099511627776L
}

///|
impl @moodiainfo.Reader for TstZeroReader with fn read(
  self : TstZeroReader,
  at~ : Int64,
  len~ : Int32,
) -> Bytes raise @moodiainfo.ReaderError {
  self.calls = self.calls + 1
  let n = self.data.length().to_int64()
  if at >= n {
    return b""
  }
  let stop = if at + len.to_int64() > n { n } else { at + len.to_int64() }
  self.data[at.to_int():stop.to_int()].to_owned()
}

///|
async test "读空但预算仍有：PSI 没收齐（节目 2 没 PMT）、数据到头后文件没到尾、读窗给空 → 如实记截断，不记预算耗尽" {
  let f = tst_psi_packet(0x0000, 0, tst_pat()) +
    tst_psi_packet(0x0100, 0, tst_pmt1())
  let rd = TstZeroReader::{ data: f, calls: 0, }
  let r = @moodiainfo.probe(rd)
  assert_eq(r.file_size, 1099511627776L)
  assert_eq(r.tracks.length(), 2)
  // 增量 1 = ts_packet_stats（纯 PSI 文件）
  assert_eq(r.tags.length(), 4)
  assert_eq(r.tags[1].key, "program 1")
  assert_eq((r.tags[2].key, r.tags[2].value), ("psi_scan", "truncated"))
  // 头读 2 次（16 + 头窗）+ 读窗 1 次（第 3 包）+ 读空 1 次 = 4；数据只有 2 包时头窗一次读完 → 3 次
  assert_true(rd.calls >= 3)
}

///|
async test "I/O 错误原样抛出：头读处失败、PSI 读窗处失败都抛 ReaderError::Io，不吞成空报告" {
  let f = tst_basic_packets()
  let rd0 = tst_reader(f)
  rd0.fail_from = 0L
  let mut hits0 = 0
  try {
    ignore(@moodiainfo.probe(rd0))
    fail("expected Io")
  } catch {
    @moodiainfo.ReaderError::Io(source~) => {
      assert_eq(source, "tst fixture: io error")
      hits0 = hits0 + 1
    }
    _ => fail("expected Io")
  }
  assert_eq(hits0, 1)
  let rd1 = tst_reader(f)
  // 头窗（0..512）读得到，第一个 PSI 读窗从 376 起 → 在那里抛
  rd1.fail_from = 376L
  let mut hits1 = 0
  try {
    ignore(@moodiainfo.probe(rd1))
    fail("expected Io")
  } catch {
    @moodiainfo.ReaderError::Io(source~) => {
      assert_eq(source, "tst fixture: io error")
      hits1 = hits1 + 1
    }
    _ => fail("expected Io")
  }
  assert_eq(hits1, 1)
}

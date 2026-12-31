///|
// MXF 黑盒测试：内存里按 ST 377-1:2019 手排 OP1a 形状的文件，经公开 probe 入口到 Report / JSON。
// 夹具字节全部手算（UL 抄 Annex H 原文），不复用包内常量；受控 Reader 记录每次读取，核「只读头分区、不碰本质」。
// 覆盖：无 Fill / Fill v1 / Fill v2 / 零长 Fill → 两条轨；大偏移 Fill、分区包声明长度超剩余、HeaderByteCount<17 → 截断 / 不合规无轨；
// I/O 错误原样抛出；读量边界。

///|
fn mxft_be(v : Int64, n~ : Int32) -> Bytes {
  let out : Array[Byte] = []
  for i in 0..<n {
    out.push(((v >> ((n - 1 - i) * 8)) & 0xFFL).to_int().to_byte())
  }
  Bytes::from_array(out)
}

///|
fn mxft_ber(len : Int32) -> Bytes {
  let n = if len < 256 {
    1
  } else if len < 65536 {
    2
  } else if len < 16777216 {
    3
  } else {
    4
  }
  Bytes::from_array([(0x80 + n).to_byte()]) + mxft_be(len.to_int64(), n~)
}

///|
fn mxft_klv(key : Bytes, value : Bytes) -> Bytes {
  key + mxft_ber(value.length()) + value
}

///|
fn mxft_um(i : Int32) -> Bytes {
  Bytes::make(15, b'\x00') + Bytes::from_array([i.to_byte()])
}

///|
fn mxft_umid(i : Int32) -> Bytes {
  Bytes::from_array([
    0x06, 0x0A, 0x2B, 0x34, 0x01, 0x01, 0x01, 0x05, 0x01, 0x01, 0x0D,
  ]) +
  Bytes::make(20, b'\x00') +
  Bytes::from_array([i.to_byte()])
}

///|
fn mxft_ul(hex : String) -> Bytes {
  let out : Array[Byte] = []
  let mut i = 0
  while i + 1 < hex.length() {
    let hi = hex[i].to_int()
    let lo = hex[i + 1].to_int()
    let hv = if hi >= 'a'.to_int() {
      hi - 'a'.to_int() + 10
    } else {
      hi - '0'.to_int()
    }
    let lv = if lo >= 'a'.to_int() {
      lo - 'a'.to_int() + 10
    } else {
      lo - '0'.to_int()
    }
    out.push((hv * 16 + lv).to_byte())
    i = i + 2
  }
  Bytes::from_array(out)
}

///|
fn mxft_item(tag : Int32, value : Bytes) -> Bytes {
  mxft_be(tag.to_int64(), n=2) + mxft_be(value.length().to_int64(), n=2) + value
}

///|
fn mxft_refs(ums : Array[Bytes]) -> Bytes {
  let mut out = mxft_be(ums.length().to_int64(), n=4) + mxft_be(16, n=4)
  for u in ums {
    out = out + u
  }
  out
}

///|
fn mxft_set(kind : Int32, items : Array[Bytes]) -> Bytes {
  let key = Bytes::from_array([
    0x06,
    0x0E,
    0x2B,
    0x34,
    0x02,
    0x53,
    0x01,
    0x01,
    0x0D,
    0x01,
    0x01,
    0x01,
    0x01,
    0x01,
    kind.to_byte(),
    0x00,
  ])
  let mut body = b""
  for it in items {
    body = body + it
  }
  mxft_klv(key, body)
}

///|
fn mxft_primer(drop_3001~ : Bool = false) -> Bytes {
  let key = Bytes::from_array([
    0x06, 0x0E, 0x2B, 0x34, 0x02, 0x05, 0x01, 0x01, 0x0D, 0x01, 0x02, 0x01, 0x01,
    0x05, 0x01, 0x00,
  ])
  let uls : Array[(Int32, String)] = [
    (0x3C0A, "060e2b34010101010101150200000000"), // Instance UID（10727）
    (0x3B03, "060e2b34010101020601010402010000"), // Preface → Content Storage（10700）
    (0x1901, "060e2b34010101020601010405010000"), // ContentStorage Packages（10541）
    (0x1902, "060e2b34010101020601010405020000"), // ContentStorage EssenceContainerData（10542）
    (0x2701, "060e2b34010101020601010601000000"), // ECD Linked Package UID（10599）
    // mxf5 更正：原字串多一个 01、少一个 04；Annex H 行 10780 原文 06.0E.2B.34.01.01.01.04.01.03.04.04.00.00.00.00
    (0x3F07, "060e2b34010101040103040400000000"), // ECD BodySID（10780，A.5 行 6868–6871）
    (0x4401, "060e2b34010101010101151000000000"), // Package UID（10795）
    (0x4403, "060e2b34010101020601010406050000"), // Package Tracks（10797）
    (0x4701, "060e2b34010101020601010402030000"), // SP Descriptor（10808）
    (0x3F01, "060e2b340101010406010104060b0000"), // SubDescriptor UIDs（10777）
    (0x4801, "060e2b34010101020107010100000000"), // Track ID（10809）
    (0x4803, "060e2b34010101020601010402040000"), // Track → Sequence（10811）
    (0x4B01, "060e2b34010101020530040500000000"), // Edit Rate（10824）
    (0x0202, "060e2b34010101020702020101030000"), // Sequence Duration（10483）
    (0x1001, "060e2b34010101020601010406090000"), // Structural Components（10511）
    (0x1101, "060e2b34010101020601010301000000"), // SourceClip → Source Package（10512）
    (0x1102, "060e2b34010101020601010302000000"), // SourceClip → Source Track（10513）
    (0x3006, "060e2b34010101050601010305000000"), // Linked Track ID（10607）
    // mxfwire2（#36）：CDCI 写了 30.01 Sample Rate，Primer 原先漏了它的映射 → 产品按「有标签无映射 = lost」不猜帧率；
    // UL 抄 ST 377-1 Annex H 行 10603 原文 06.0E.2B.34.01.01.01.01.04.06.01.01.00.00.00.00（同 mxf.mbt / mxf_wbtest）
    (0x3001, "060e2b34010101010406010100000000"), // Sample Rate（10603）
    (0x3002, "060e2b34010101010406010200000000"), // Container Duration（10604）
    (0x3004, "060e2b34010101020601010401020000"), // Essence Container（10605）
    (0x3202, "060e2b34010101010401050201000000"), // Stored Height（10610）
    (0x3203, "060e2b34010101010401050202000000"), // Stored Width（10611）
    (0x320C, "060e2b34010101010401030104000000"), // Frame Layout（10629）
    (0x3D01, "060e2b34010101040402030304000000"), // Quantization bits（10728）
    (0x3D03, "060e2b34010101050402030101010000"), // Audio sampling rate（10730）
    (0x3D07, "060e2b34010101050402010104000000"), // Channel Count（10734）
  ]
  // 反例开关：丢掉 0x3001 的映射（mxfwire1 旧夹具的样子）→ 帧率必须 None（不猜 25、不回退 Edit Rate）
  let uls = if drop_3001 { uls.filter(fn(e) { e.0 != 0x3001 }) } else { uls }
  let mut body = mxft_be(uls.length().to_int64(), n=4) + mxft_be(18, n=4)
  for e in uls {
    body = body + mxft_be(e.0.to_int64(), n=2) + mxft_ul(e.1)
  }
  mxft_klv(key, body)
}

///|
fn mxft_fill(version : Int32, len : Int32) -> Bytes {
  let key = Bytes::from_array([
    0x06,
    0x0E,
    0x2B,
    0x34,
    0x01,
    0x01,
    0x01,
    version.to_byte(),
    0x03,
    0x01,
    0x02,
    0x10,
    0x01,
    0x00,
    0x00,
    0x00,
  ])
  key + mxft_ber(len) + Bytes::make(len, b'\x00')
}

///|
/// 头元数据：Preface → CS → 素材包（轨 1 视频 25/1 时长 250、轨 2 音频 48000/1 时长 480000）→
/// 文件包（轨 2 视频、轨 3 音频；47.01 → Multiple → 3F.01 → [CDCI 1920×1080, Wave 48k 2ch 16bit]）→ ECD（Linked = 文件包 UMID）。
fn mxft_meta(primer_drop_3001~ : Bool = false) -> Bytes {
  let gc_picture = mxft_ul("060e2b34040101010d01030102010100")
  let bwf = mxft_ul("060e2b34040101010d01030102060100")
  let mp_v_track = mxft_set(0x3B, [
    mxft_item(0x3C0A, mxft_um(6)),
    mxft_item(0x4801, mxft_be(1, n=4)),
    mxft_item(0x4B01, mxft_be(25, n=4) + mxft_be(1, n=4)),
    mxft_item(0x4803, mxft_um(8)),
  ])
  let mp_v_seq = mxft_set(0x0F, [
    mxft_item(0x3C0A, mxft_um(8)),
    mxft_item(0x0202, mxft_be(250, n=8)),
    mxft_item(0x1001, mxft_refs([mxft_um(9)])),
  ])
  let mp_v_clip = mxft_set(0x11, [
    mxft_item(0x3C0A, mxft_um(9)),
    mxft_item(0x1101, mxft_umid(20)),
    mxft_item(0x1102, mxft_be(2, n=4)),
  ])
  let mp_a_track = mxft_set(0x3B, [
    mxft_item(0x3C0A, mxft_um(7)),
    mxft_item(0x4801, mxft_be(2, n=4)),
    mxft_item(0x4B01, mxft_be(48000, n=4) + mxft_be(1, n=4)),
    mxft_item(0x4803, mxft_um(10)),
  ])
  let mp_a_seq = mxft_set(0x0F, [
    mxft_item(0x3C0A, mxft_um(10)),
    mxft_item(0x0202, mxft_be(480000, n=8)),
    mxft_item(0x1001, mxft_refs([mxft_um(11)])),
  ])
  let mp_a_clip = mxft_set(0x11, [
    mxft_item(0x3C0A, mxft_um(11)),
    mxft_item(0x1101, mxft_umid(20)),
    mxft_item(0x1102, mxft_be(3, n=4)),
  ])
  let mp = mxft_set(0x36, [
    mxft_item(0x3C0A, mxft_um(3)),
    mxft_item(0x4401, mxft_umid(10)),
    mxft_item(0x4403, mxft_refs([mxft_um(6), mxft_um(7)])),
  ])
  let sp_v_track = mxft_set(0x3B, [
    mxft_item(0x3C0A, mxft_um(12)),
    mxft_item(0x4801, mxft_be(2, n=4)),
    mxft_item(0x4B01, mxft_be(25, n=4) + mxft_be(1, n=4)),
    mxft_item(0x4803, mxft_um(14)),
  ])
  let sp_v_seq = mxft_set(0x0F, [
    mxft_item(0x3C0A, mxft_um(14)),
    mxft_item(0x0202, mxft_be(250, n=8)),
    mxft_item(0x1001, mxft_refs([mxft_um(15)])),
  ])
  let sp_v_clip = mxft_set(0x11, [
    mxft_item(0x3C0A, mxft_um(15)),
    mxft_item(0x1101, Bytes::make(32, b'\x00')),
    mxft_item(0x1102, mxft_be(0, n=4)),
  ])
  let sp_a_track = mxft_set(0x3B, [
    mxft_item(0x3C0A, mxft_um(13)),
    mxft_item(0x4801, mxft_be(3, n=4)),
    mxft_item(0x4B01, mxft_be(48000, n=4) + mxft_be(1, n=4)),
    mxft_item(0x4803, mxft_um(16)),
  ])
  let sp_a_seq = mxft_set(0x0F, [
    mxft_item(0x3C0A, mxft_um(16)),
    mxft_item(0x0202, mxft_be(480000, n=8)),
    mxft_item(0x1001, mxft_refs([mxft_um(17)])),
  ])
  let sp_a_clip = mxft_set(0x11, [
    mxft_item(0x3C0A, mxft_um(17)),
    mxft_item(0x1101, Bytes::make(32, b'\x00')),
    mxft_item(0x1102, mxft_be(0, n=4)),
  ])
  let sp = mxft_set(0x37, [
    mxft_item(0x3C0A, mxft_um(4)),
    mxft_item(0x4401, mxft_umid(20)),
    mxft_item(0x4403, mxft_refs([mxft_um(12), mxft_um(13)])),
    mxft_item(0x4701, mxft_um(32)),
  ])
  let cdci = mxft_set(0x28, [
    mxft_item(0x3C0A, mxft_um(30)),
    mxft_item(0x3006, mxft_be(2, n=4)),
    // 30.01 Sample Rate（行 8473 / G.2.2）：帧率取它，不取轨的 Edit Rate
    mxft_item(0x3001, mxft_be(25, n=4) + mxft_be(1, n=4)),
    mxft_item(0x3002, mxft_be(250, n=8)),
    mxft_item(0x3004, gc_picture),
    mxft_item(0x3203, mxft_be(1920, n=4)),
    mxft_item(0x3202, mxft_be(1080, n=4)),
    mxft_item(0x320C, Bytes::from_array([0x00])), // FULL_FRAME
  ])
  let wave = mxft_set(0x48, [
    mxft_item(0x3C0A, mxft_um(31)),
    mxft_item(0x3006, mxft_be(3, n=4)),
    mxft_item(0x3002, mxft_be(480000, n=8)),
    mxft_item(0x3004, bwf),
    mxft_item(0x3D03, mxft_be(48000, n=4) + mxft_be(1, n=4)),
    mxft_item(0x3D07, mxft_be(2, n=4)), // Channel Count 是 UInt32（行 8994）
    mxft_item(0x3D01, mxft_be(16, n=4)),
  ])
  let multi = mxft_set(0x44, [
    mxft_item(0x3C0A, mxft_um(32)),
    mxft_item(0x3F01, mxft_refs([mxft_um(30), mxft_um(31)])),
  ])
  // Preface 的 3B.03 指向 ContentStorage（UM 2）：包引用链可证
  let preface = mxft_set(0x2F, [
    mxft_item(0x3C0A, mxft_um(1)),
    mxft_item(0x3B03, mxft_um(2)),
  ])
  let cs = mxft_set(0x18, [
    mxft_item(0x3C0A, mxft_um(2)),
    mxft_item(0x1901, mxft_refs([mxft_um(3), mxft_um(4)])),
    // 19.02 → EssenceContainerData（行 6830 / 10542）：ECD 只认可信 ContentStorage 所指的
    mxft_item(0x1902, mxft_refs([mxft_um(5)])),
  ])
  // mxf5：ECD 的必需项写全（A.5 行 6857–6871：27.01 + 3F.07 都是 Req）；BodySID 1 = 本质在本文件（内嵌）
  let ecd = mxft_set(0x23, [
    mxft_item(0x3C0A, mxft_um(5)),
    mxft_item(0x2701, mxft_umid(20)),
    mxft_item(0x3F07, mxft_be(1, n=4)),
  ])
  mxft_primer(drop_3001=primer_drop_3001) +
  preface +
  cs +
  mp +
  mp_v_track +
  mp_v_seq +
  mp_v_clip +
  mp_a_track +
  mp_a_seq +
  mp_a_clip +
  sp +
  sp_v_track +
  sp_v_seq +
  sp_v_clip +
  sp_a_track +
  sp_a_seq +
  sp_a_clip +
  multi +
  cdci +
  wave +
  ecd
}

///|
/// 整份文件：分区包（Footer 0x1234、HeaderByteCount = meta 长度、IndexByteCount 0、OP1a）+ [Fill] + 头元数据 + 本质占位。
fn mxft_file(
  fill_version~ : Int32 = 2,
  fill_len~ : Int32 = -1,
  header_bytes~ : Int64 = -1L,
  pack_len~ : Int64 = -1L,
  primer_drop_3001~ : Bool = false,
) -> Bytes {
  let key = Bytes::from_array([
    0x06, 0x0E, 0x2B, 0x34, 0x02, 0x05, 0x01, 0x01, 0x0D, 0x01, 0x02, 0x01, 0x01,
    0x02, 0x04, 0x00,
  ])
  let op1a = mxft_ul("060e2b34040101010d01020101010900")
  let meta = mxft_meta(primer_drop_3001~)
  let hb = if header_bytes >= 0L {
    header_bytes
  } else {
    meta.length().to_int64()
  }
  let value = mxft_be(1, n=2) +
    mxft_be(3, n=2) +
    mxft_be(1, n=4) +
    mxft_be(0, n=8) +
    mxft_be(0, n=8) +
    mxft_be(0x1234, n=8) +
    mxft_be(hb, n=8) +
    mxft_be(0, n=8) +
    mxft_be(0, n=4) +
    mxft_be(0, n=8) +
    mxft_be(1, n=4) +
    op1a +
    mxft_be(1, n=4) +
    mxft_be(16, n=4) +
    mxft_ul("060e2b34040101010d01030102060100")
  let pack = if pack_len >= 0L {
    key + Bytes::from_array([0x88]) + mxft_be(pack_len, n=8) + value
  } else {
    mxft_klv(key, value)
  }
  let fill = if fill_len >= 0 { mxft_fill(fill_version, fill_len) } else { b"" }
  pack + fill + meta + Bytes::make(4096, 0xFF)
}

///|
/// 头分区末尾（分区包 122 + Fill + HeaderByteCount），受控 Reader 的读取不该越过它。
fn mxft_header_end(fill_len~ : Int32, pack_len~ : Int64) -> Int64 {
  let fill_total = if fill_len >= 0 {
    (16 + mxft_ber(fill_len).length() + fill_len).to_int64()
  } else {
    0L
  }
  let pack_total = if pack_len >= 0L { 25L + 104L } else { 122L }
  pack_total + fill_total + mxft_meta().length().to_int64()
}

///|
/// 受控 Reader：记录读取次数、累计字节、最大末端；`fail_from` ≥ 0 时从该偏移起抛 I/O 错。
struct MxftReader {
  data : Bytes
  mut calls : Int32
  mut bytes : Int64
  mut max_end : Int64
  mut fail_from : Int64
}

///|
impl @moodiainfo.Reader for MxftReader with fn length(self : MxftReader) -> Int64 raise @moodiainfo.ReaderError {
  self.data.length().to_int64()
}

///|
impl @moodiainfo.Reader for MxftReader with fn read(
  self : MxftReader,
  at~ : Int64,
  len~ : Int32,
) -> Bytes raise @moodiainfo.ReaderError {
  if self.fail_from >= 0L && at >= self.fail_from {
    raise @moodiainfo.ReaderError::Io(source="mxft fixture: io error")
  }
  self.calls = self.calls + 1
  let n = self.data.length().to_int64()
  if at + len.to_int64() > self.max_end {
    self.max_end = at + len.to_int64()
  }
  if at >= n {
    return b""
  }
  let stop = if at + len.to_int64() > n { n } else { at + len.to_int64() }
  self.bytes = self.bytes + (stop - at)
  self.data[at.to_int():stop.to_int()].to_owned()
}

///|
fn mxft_reader(data : Bytes) -> MxftReader {
  { data, calls: 0, bytes: 0L, max_end: 0L, fail_from: -1L, }
}

///|
/// 公开入口的两条轨：视频 1920×1080、帧率取 30.01 Sample Rate 25/1、时长 250/25、编码标识 None（夹具没写 32.01）；
/// 音频 2ch 48000 Hz 16bit、`pcm`（3D.06 缺失 → 规范缺省非压缩）、标识 = 缺省 UL；总时长 250/25。
fn mxft_expect_two_tracks(
  report : @moodiainfo.Report,
  file_size~ : Int64,
) -> Unit raise {
  assert_eq(report.container, @moodiainfo.Container::Mxf)
  assert_eq(report.file_size, file_size)
  assert_eq(report.tracks.length(), 2)
  let v = match report.tracks[0] {
    @moodiainfo.Track::Video(v) => v
    _ => fail("expected video")
  }
  assert_eq((v.id, v.width, v.height), (2, 1920, 1080))
  // 空值安全（mxfwire2 #36）：Option 直接比，None 时给出可读的断言失败而不是 unwrap 崩（rc 255）
  assert_eq(v.frame_rate, @moodiainfo.Rational::make(num=25, den=1))
  assert_eq(v.duration, Some({ units: 250, timescale: 25, }))
  assert_eq(v.codec_id, None)
  let a = match report.tracks[1] {
    @moodiainfo.Track::Audio(a) => a
    _ => fail("expected audio")
  }
  assert_eq(
    (a.id, a.channels, a.sample_rate, a.bit_depth),
    (3, Some(2), Some(48000), Some(16)),
  )
  assert_eq(a.codec, Some("pcm"))
  assert_eq(a.codec_id, Some("06.0E.2B.34.04.01.01.0A.04.02.02.01.01.00.00.00"))
  assert_eq(a.duration, Some({ units: 480000, timescale: 48000, }))
  assert_eq(report.duration, Some({ units: 250, timescale: 25, }))
}

///|
async test "MXF probe 反例（mxfwire2 #36）：Primer 缺 0x3001 Sample Rate 映射（mxfwire1 旧夹具）——Set 里有 30.01 但 Primer 无映射 → 帧率 None（不猜 25 帧、不回退轨的 Edit Rate 25），宽高 / 时长 / 音频 / 容器同正例；同文件只差这一条映射即 25/1；JSON 里 frame_rate 为 null、不出现 25/1" {
  let f = mxft_file(primer_drop_3001=true)
  let report = @moodiainfo.probe(@moodiainfo.memory_reader(f))
  assert_eq(report.container, @moodiainfo.Container::Mxf)
  assert_eq(report.tracks.length(), 2)
  let v = match report.tracks[0] {
    @moodiainfo.Track::Video(v) => v
    _ => fail("expected video")
  }
  assert_eq((v.id, v.width, v.height), (2, 1920, 1080))
  assert_eq(v.frame_rate, None)
  assert_eq(v.duration, Some({ units: 250, timescale: 25, }))
  let a = match report.tracks[1] {
    @moodiainfo.Track::Audio(a) => a
    _ => fail("expected audio")
  }
  assert_eq(
    (a.sample_rate, a.channels, a.bit_depth),
    (Some(48000), Some(2), Some(16)),
  )
  // 正例：同一构造只差 Primer 里这一条映射 → 25/1
  let ok = @moodiainfo.probe(@moodiainfo.memory_reader(mxft_file()))
  match ok.tracks[0] {
    @moodiainfo.Track::Video(v2) =>
      assert_eq(v2.frame_rate, @moodiainfo.Rational::make(num=25, den=1))
    _ => fail("expected video")
  }
  let j = report.to_json_string(indent=0)
  assert_true(j.contains("\"frame_rate\":null"))
  assert_false(j.contains("\"frame_rate\":{\"num\":25"))
}

///|
async test "MXF probe→JSON：OP1a 无 Fill——容器 MXF、视频 + 音频两条轨、时长按素材包轨、编码标识" {
  let f = mxft_file()
  let report = @moodiainfo.probe(@moodiainfo.memory_reader(f))
  mxft_expect_two_tracks(report, file_size=f.length().to_int64())
  let json = report.to_json_string(indent=0)
  assert_true(json.contains("\"kind\":\"mxf\",\"label\":\"MXF\""))
  assert_true(
    json.contains(
      "\"width\":1920,\"height\":1080,\"frame_rate\":{\"num\":25,\"den\":1}",
    ),
  )
  assert_true(
    json.contains(
      "\"codec\":\"pcm\",\"codec_id\":\"06.0E.2B.34.04.01.01.0A.04.02.02.01.01.00.00.00\"",
    ),
  )
  assert_true(
    json.contains("\"channels\":2,\"sample_rate\":48000,\"bit_depth\":16"),
  )
  assert_true(json.contains("\"duration\":{\"units\":250,\"timescale\":25}"))
}

///|
async test "MXF probe：分区包后 Fill v1 / v2 / 零长 Fill 再 Primer——照样两条轨；读量只落在头分区、不碰本质" {
  let cases = [(2, 100), (1, 100), (2, 0)]
  for c in cases {
    let f = mxft_file(fill_version=c.0, fill_len=c.1)
    let rd = mxft_reader(f)
    let report = @moodiainfo.probe(rd)
    mxft_expect_two_tracks(report, file_size=f.length().to_int64())
    // 读取边界：sniff 头窗 [0, 512)；之后元数据读取都落在 [0, 头分区末尾) 内 → 最大末端 = max(512, 头分区末尾)
    let header_end = mxft_header_end(fill_len=c.1, pack_len=-1L)
    let want_max_end = if header_end > 512L { header_end } else { 512L }
    assert_eq(rd.max_end, want_max_end)
    // 读取总量：sniff 512 + 分区包头 18 + 包值 104 + Fill 头 ≤ 25 + Primer 头 ≤ 25 + 头元数据窗口
    assert_true(
      rd.bytes <=
      512L + 18L + 104L + 25L + 25L + mxft_meta().length().to_int64(),
    )
  }
}

///|
async test "MXF probe：大偏移 Fill（真 2^40；旧字面量实为 2^32 一并更正）/ 分区包声明长度超剩余 / HeaderByteCount<17——容器仍是 MXF、不出轨" {
  // 旧字面量 `88 00 00 00 01 00 00 00 00` = 0x1_0000_0000 = 2^32，不是 2^40；先把这条按实际值更正保留（拼接也改成只换长度字段）
  let f32 = mxft_file(fill_version=2, fill_len=100)
  let huge32 = f32[0:138].to_owned() +
    Bytes::from_array([0x88, 0x00, 0x00, 0x00, 0x01, 0x00, 0x00, 0x00, 0x00]) +
    f32[142:].to_owned()
  let rd32 = mxft_reader(huge32)
  let r32 = @moodiainfo.probe(rd32)
  assert_eq(
    (r32.container, r32.tracks.length()),
    (@moodiainfo.Container::Mxf, 0),
  )
  assert_true(rd32.max_end <= 512L)
  // 真 2^40 = 0x100_0000_0000 → 长格式 0x88 + 8 字节大端 00 00 01 00 00 00 00 00（mxf3 只写了 7 字节、借了下一键一字节 ✗，mxf4 更正；
  // mxf4 初版又多写一个 00 成了 2^32，被下面的独立手算抓出）
  let f = mxft_file(fill_version=2, fill_len=100)
  let len40 = Bytes::from_array([
    0x88, 0x00, 0x00, 0x01, 0x00, 0x00, 0x00, 0x00, 0x00,
  ])
  // 原 Fill：键 [122, 138) + BER 4 字节 [138, 142) + 值 100 字节 [142, 242) + 元数据从 242 起；
  // 换成 9 字节长度字段 → 后面整体后移 5，Fill 值 100 字节照旧、Primer 键落在 247
  let huge = f[0:138].to_owned() + len40 + f[142:].to_owned()
  // 独立核长度字段与下一键边界：0x88 → 8 个长度字节；值 = 2^40；Primer 键 = 原文件 242 起的 16 字节
  assert_eq(huge[138].to_int(), 0x88)
  assert_eq(
    huge[139:147].to_owned(),
    Bytes::from_array([0x00, 0x00, 0x01, 0x00, 0x00, 0x00, 0x00, 0x00]),
  )
  let mut v = 0L
  for i in 139..<147 {
    v = v * 256L + huge[i].to_int64()
  }
  assert_eq(v, 1099511627776L)
  assert_eq(huge[147 + 100:147 + 100 + 16].to_owned(), f[242:258].to_owned())
  assert_eq(huge.length().to_int64(), f.length().to_int64() + 5L)
  let rd = mxft_reader(huge)
  let r1 = @moodiainfo.probe(rd)
  assert_eq(r1.container, @moodiainfo.Container::Mxf)
  assert_eq(r1.tracks.length(), 0)
  assert_true(rd.max_end <= 512L) // 只读了 sniff 头窗；Fill 的值与后面的本质一个字节没读
  // 分区包声明 120（实际 104）而文件在头后只剩 114
  let f2 = mxft_file(pack_len=120L)
  let short = f2[0:25 + 104 + 10].to_owned()
  let r2 = @moodiainfo.probe(@moodiainfo.memory_reader(short))
  assert_eq((r2.container, r2.tracks.length()), (@moodiainfo.Container::Mxf, 0))
  // HeaderByteCount = 16（连 Primer 键都放不下）
  let r3 = @moodiainfo.probe(
    @moodiainfo.memory_reader(mxft_file(header_bytes=16L)),
  )
  assert_eq((r3.container, r3.tracks.length()), (@moodiainfo.Container::Mxf, 0))
  let json = r3.to_json_string(indent=0)
  assert_true(json.contains("\"tracks\":[]"))
}

///|
/// 虚拟 Reader：`prefix` 放在文件开头，`far` 放在 `far_at`（2^40 量级）处，中间是 Fill 值（全 0，不存，按需合成零），
/// 不造大文件。记录最大末端与合成过的空隙字节数；`fail_from` / `fail_to` 之间的读取抛 I/O 错（读禁区）。
struct MxftSparseReader {
  prefix : Bytes
  far_at : Int64
  far : Bytes
  mut max_end : Int64
  mut gap_bytes : Int64
  fail_from : Int64
  fail_to : Int64
}

///|
impl @moodiainfo.Reader for MxftSparseReader with fn length(
  self : MxftSparseReader,
) -> Int64 raise @moodiainfo.ReaderError {
  self.far_at + self.far.length().to_int64()
}

///|
impl @moodiainfo.Reader for MxftSparseReader with fn read(
  self : MxftSparseReader,
  at~ : Int64,
  len~ : Int32,
) -> Bytes raise @moodiainfo.ReaderError {
  let stop = at + len.to_int64()
  if self.fail_to > self.fail_from && stop > self.fail_from && at < self.fail_to {
    raise @moodiainfo.ReaderError::Io(source="mxft sparse: forbidden zone")
  }
  if stop > self.max_end {
    self.max_end = stop
  }
  let n = self.far_at + self.far.length().to_int64()
  if at >= n {
    return b""
  }
  let plen = self.prefix.length().to_int64()
  if stop <= plen {
    return self.prefix[at.to_int():stop.to_int()].to_owned()
  }
  let far_len = self.far.length().to_int64()
  if at >= self.far_at {
    let e = if stop - self.far_at > far_len {
      far_len
    } else {
      stop - self.far_at
    }
    return self.far[(at - self.far_at).to_int():e.to_int()].to_owned()
  }
  // 跨空隙（Fill 值）：空隙里起读不碰 prefix（head 只在 at < plen 时切）；合成零一次最多 mxft_gap_cap 字节，
  // 请求再大就短读（不分配巨大零串）；过了 far_at 再接 far（尾部按实际长度截）
  let head = if at < plen {
    self.prefix[at.to_int():plen.to_int()].to_owned()
  } else {
    b""
  }
  let gap_start = if at > plen { at } else { plen }
  let gap_stop = if stop > self.far_at { self.far_at } else { stop }
  let gap = gap_stop - gap_start
  if gap > mxft_gap_cap.to_int64() {
    self.gap_bytes = self.gap_bytes + mxft_gap_cap.to_int64()
    return head + Bytes::make(mxft_gap_cap, b'\x00')
  }
  self.gap_bytes = self.gap_bytes + gap
  let zeros = Bytes::make(gap.to_int(), b'\x00')
  if stop > self.far_at {
    let tail_len = if stop - self.far_at > far_len {
      far_len
    } else {
      stop - self.far_at
    }
    head + zeros + self.far[0:tail_len.to_int()].to_owned()
  } else {
    head + zeros
  }
}

///|
/// 空隙合成零的上限：超过就短读，不按请求长度分配。
let mxft_gap_cap : Int32 = 65536

///|
/// 2^40 处放元数据的虚拟文件：分区包（HeaderByteCount = 元数据长度）+ Fill（键 16 + 9 字节长格式长度，
/// 值长 = 2^40 − 147，值不存）→ Primer 正好在 2^40。`primer_len_byte` ≥ 0 时把 Primer 的长度首字节改成它。
fn mxft_sparse_file(primer_len_byte~ : Int32 = -1) -> MxftSparseReader {
  let far_at = 1099511627776L // 2^40
  let f = mxft_file(fill_version=2, fill_len=0)
  let pack = f[0:122].to_owned()
  let fill_key = f[122:138].to_owned()
  let fill_len_val = far_at - 147L
  let tmp : Array[Byte] = []
  let mut v = fill_len_val
  for _ in 0..<8 {
    tmp.push((v & 0xFFL).to_int().to_byte())
    v = v >> 8
  }
  let len_bytes : Array[Byte] = [0x88]
  for i in 0..<8 {
    len_bytes.push(tmp[7 - i])
  }
  let prefix = pack + fill_key + Bytes::from_array(len_bytes)
  let mut far = mxft_meta()
  if primer_len_byte >= 0 {
    let bytes : Array[Byte] = []
    for i in 0..<far.length() {
      if i == 16 {
        bytes.push(primer_len_byte.to_byte())
      } else {
        bytes.push(far[i])
      }
    }
    far = Bytes::from_array(bytes)
  }
  {
    prefix,
    far_at,
    far,
    max_end: 0L,
    gap_bytes: 0L,
    fail_from: -1L,
    fail_to: -1L,
  }
}

///|
async test "MXF probe：真 2^40 虚拟 Reader——Fill 值不存，Primer 在 2^40 处照样读到两条轨；空隙只有 sniff 头窗碰到" {
  let rd = mxft_sparse_file()
  let r = @moodiainfo.probe(rd)
  mxft_expect_two_tracks(r, file_size=rd.far_at + rd.far.length().to_int64())
  // 读取区间：[0, 512) 的 sniff 头窗（其中 [147, 512) 是合成的 Fill 值零）+ [2^40, 2^40 + 元数据窗口)
  assert_eq(rd.gap_bytes, 512L - 147L)
  assert_eq(rd.max_end, rd.far_at + mxft_meta().length().to_int64())
}

///|
async test "MXF probe：Primer 在 512 之外、HeaderByteCount = 17、长度首字节 0x58（短格式）/ 0x88（真长格式）——只读键 + 1 字节，后 8 字节读禁区不碰，不出轨" {
  // mxf4：0x58 是短格式（88 字节），保留；再加真 0x88（要 8 个续字节）——窗口只剩 1 个长度字节，续字节一个不读
  for first in [0x58, 0x88] {
    let rd0 = mxft_sparse_file(primer_len_byte=first)
    // 分区包 HeaderByteCount 改成 17（值偏移 32 → 文件偏移 50 起 8 字节）
    let hb : Array[Byte] = []
    for i in 0..<122 {
      if i >= 50 && i < 58 {
        hb.push(if i == 57 { 17 } else { 0 })
      } else {
        hb.push(rd0.prefix[i])
      }
    }
    // Fill：键 + 4 字节长格式 400（0x84 00 00 01 90），值不存 → Primer 在 122 + 21 + 400 = 543 > 512
    let fill400 = rd0.prefix[122:138].to_owned() +
      Bytes::from_array([0x84, 0x00, 0x00, 0x01, 0x90])
    let primer_at = 543L
    let rd2 : MxftSparseReader = {
      prefix: Bytes::from_array(hb) + fill400,
      far_at: primer_at,
      far: rd0.far,
      max_end: 0L,
      gap_bytes: 0L,
      fail_from: primer_at + 17L,
      fail_to: primer_at + 25L,
    }
    let r = @moodiainfo.probe(rd2)
    assert_eq((r.container, r.tracks.length()), (@moodiainfo.Container::Mxf, 0))
    // 最大末端 = Primer 键 16 + 1 个长度字节 = 560；读禁区 [560, 568) 没碰（碰了会抛 Io）；
    // 空隙（Fill 值零）只有 sniff 头窗 [143, 512) 碰过
    assert_eq(rd2.max_end, 560L)
    assert_eq(rd2.gap_bytes, 512L - 143L)
    assert_true(r.to_json_string(indent=0).contains("\"tracks\":[]"))
  }
}

///|
async test "MXF 稀疏 Reader 自检：空隙内起读不越界切 prefix、不分配巨大零串（超上限短读）、过 far_at 按实际长度截" {
  let rd = mxft_sparse_file()
  let far_len = rd.far.length().to_int64()
  // 空隙里起读（离 far_at 100 字节）、要 2^31 字节：空隙只有 100 → head 空 + 100 个零 + far 整段（按实际长度截），不分配 2^31
  let a = @moodiainfo.Reader::read(rd, at=rd.far_at - 100L, len=0x7FFFFFFF)
  assert_eq(a.length().to_int64(), 100L + far_len)
  // 空隙很宽（100000）、要 2^31：合成零封顶 mxft_gap_cap 短读，不碰 far
  let b = @moodiainfo.Reader::read(rd, at=rd.far_at - 100000L, len=0x7FFFFFFF)
  assert_eq(b.length(), mxft_gap_cap)
  // prefix 末尾起读跨空隙 100 字节：head 只切 prefix 剩余 + 零
  let c = @moodiainfo.Reader::read(
    rd,
    at=rd.prefix.length().to_int64() - 10L,
    len=100,
  )
  assert_eq(c.length(), 100)
  assert_true(rd.prefix.length() >= 10)
  // far 内起读、要 2^31：按 far 实际长度截
  let d = @moodiainfo.Reader::read(rd, at=rd.far_at + 10L, len=0x7FFFFFFF)
  assert_eq(d.length().to_int64(), far_len - 10L)
  // 文件尾之外 → 空
  assert_eq(@moodiainfo.Reader::read(rd, at=rd.far_at + far_len, len=16), b"")
}

///|
async test "MXF probe：I/O 错误从 Primer 头起原样抛出 ReaderError::Io" {
  let f = mxft_file()
  let rd = mxft_reader(f)
  rd.fail_from = 122L
  let mut hits = 0
  try {
    ignore(@moodiainfo.probe(rd))
    fail("expected Io")
  } catch {
    @moodiainfo.ReaderError::Io(source~) => {
      assert_eq(source, "mxft fixture: io error")
      hits = hits + 1
    }
    _ => fail("expected Io")
  }
  assert_eq(hits, 1)
}

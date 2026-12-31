///|
// MXF（OP1a）文本报告与 JSON 的 CLI 用例（mxfwire2 #36；cmd/main 只在 native 构建）。
// 合成文件按 ST 377-1:2019 手排：分区包（OP1a、HeaderByteCount = 头元数据长）→ Primer → Preface → ContentStorage（含 19.02 ECD）
// → 素材包（视频 / 音频两条时间线轨）→ 序列 → SourceClip → 文件包（轨 7 视频、轨 8 音频；描述符 → Multiple → CDCI + Wave）→ ECD。
// 夹具独立于 src/mxf_test.mbt：值不同（1280×720、Sample Rate 50/1、Edit Rate 25/1、音频 48 kHz 2ch 24bit），UL 逐字节抄 Annex H 原文；
// 不复用包内常量、不拿 mxf1–mxf3 的旧 CLI 用例。只核 CLI 自己的文本 / JSON 出口，字段值按规范含义独立算。

///|
/// 大端整数（n 字节）
fn mxc_be(v : Int64, n~ : Int32) -> Bytes {
  let out : Array[Byte] = []
  for i in 0..<n {
    out.push(((v >> ((n - 1 - i) * 8)) & 0xFFL).to_int().to_byte())
  }
  Bytes::from_array(out)
}

///|
/// BER 短格式 / 长格式（≤ 4 字节长度）
fn mxc_ber(len : Int32) -> Bytes {
  let n = if len < 128 {
    0
  } else if len < 256 {
    1
  } else if len < 65536 {
    2
  } else {
    3
  }
  if n == 0 {
    Bytes::from_array([len.to_byte()])
  } else {
    Bytes::from_array([(0x80 + n).to_byte()]) + mxc_be(len.to_int64(), n~)
  }
}

///|
/// KLV：16 字节键 + BER 长度 + 值
fn mxc_klv(key : Bytes, value : Bytes) -> Bytes {
  key + mxc_ber(value.length()) + value
}

///|
/// UMID / UID：前 15 字节 0 + 1 字节序号
fn mxc_um(i : Int32) -> Bytes {
  Bytes::make(15, b'\x00') + Bytes::from_array([i.to_byte()])
}

///|
/// UMID（32 字节）：06.0A.2B.34.01.01.01.05.01.01.0D + 20 字节 0 + 1 字节序号
fn mxc_umid(i : Int32) -> Bytes {
  Bytes::from_array([
    0x06, 0x0A, 0x2B, 0x34, 0x01, 0x01, 0x01, 0x05, 0x01, 0x01, 0x0D,
  ]) +
  Bytes::make(20, b'\x00') +
  Bytes::from_array([i.to_byte()])
}

///|
/// 十六进制串 → 字节（UL 用）
fn mxc_ul(hex : String) -> Bytes {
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
/// 本地标签项：标签 2 字节 + 长度 2 字节 + 值
fn mxc_item(tag : Int32, value : Bytes) -> Bytes {
  mxc_be(tag.to_int64(), n=2) + mxc_be(value.length().to_int64(), n=2) + value
}

///|
/// 强引用数组 / 批：项数 4 + 项长 4 + n × 16
fn mxc_refs(ums : Array[Bytes]) -> Bytes {
  let mut out = mxc_be(ums.length().to_int64(), n=4) + mxc_be(16, n=4)
  for u in ums {
    out = out + u
  }
  out
}

///|
/// 元数据 Set：键 06.0E.2B.34.02.53.01.01.0D.01.01.01.01.01.<kind>.00
fn mxc_set(kind : Int32, items : Array[Bytes]) -> Bytes {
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
  mxc_klv(key, body)
}

///|
/// 本质容器 UL（GC Picture / GC Sound）
fn mxc_gc_picture() -> Bytes {
  mxc_ul("060e2b34040101010d01030102010100")
}

///|
fn mxc_bwf() -> Bytes {
  mxc_ul("060e2b34040101010d01030102060100")
}

///|
/// Primer Pack：项长 18；表里每个实际用到的本地标签都有映射（含 30.01 Sample Rate，行 10603 原文）
fn mxc_primer() -> Bytes {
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
    (0x3F07, "060e2b34010101040103040400000000"), // ECD BodySID（10780，A.5）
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
  let mut body = mxc_be(uls.length().to_int64(), n=4) + mxc_be(18, n=4)
  for e in uls {
    body = body + mxc_be(e.0.to_int64(), n=2) + mxc_ul(e.1)
  }
  mxc_klv(key, body)
}

///|
/// 头元数据（本地标签按 Primer 表）：素材包轨 1 视频 25/1 × 250、轨 2 音频 48000/1 × 480000；
/// 文件包轨 7 视频、轨 8 音频；CDCI Sample Rate 50/1（帧率取它、不取 Edit Rate 25）、1280×720、FULL_FRAME；Wave 48 kHz 2ch 24bit
fn mxc_meta() -> Bytes {
  let preface = mxc_set(0x2F, [
    mxc_item(0x3C0A, mxc_um(1)),
    mxc_item(0x3B03, mxc_um(2)),
  ])
  let cs = mxc_set(0x18, [
    mxc_item(0x3C0A, mxc_um(2)),
    mxc_item(0x1901, mxc_refs([mxc_um(3), mxc_um(4)])),
    mxc_item(0x1902, mxc_refs([mxc_um(5)])),
  ])
  let mp_v_track = mxc_set(0x3B, [
    mxc_item(0x3C0A, mxc_um(6)),
    mxc_item(0x4801, mxc_be(1, n=4)),
    mxc_item(0x4B01, mxc_be(25, n=4) + mxc_be(1, n=4)),
    mxc_item(0x4803, mxc_um(8)),
  ])
  let mp_v_seq = mxc_set(0x0F, [
    mxc_item(0x3C0A, mxc_um(8)),
    mxc_item(0x0202, mxc_be(250, n=8)),
    mxc_item(0x1001, mxc_refs([mxc_um(9)])),
  ])
  let mp_v_clip = mxc_set(0x11, [
    mxc_item(0x3C0A, mxc_um(9)),
    mxc_item(0x1101, mxc_umid(20)),
    mxc_item(0x1102, mxc_be(7, n=4)),
  ])
  let mp_a_track = mxc_set(0x3B, [
    mxc_item(0x3C0A, mxc_um(10)),
    mxc_item(0x4801, mxc_be(2, n=4)),
    mxc_item(0x4B01, mxc_be(48000, n=4) + mxc_be(1, n=4)),
    mxc_item(0x4803, mxc_um(11)),
  ])
  let mp_a_seq = mxc_set(0x0F, [
    mxc_item(0x3C0A, mxc_um(11)),
    mxc_item(0x0202, mxc_be(480000, n=8)),
    mxc_item(0x1001, mxc_refs([mxc_um(12)])),
  ])
  let mp_a_clip = mxc_set(0x11, [
    mxc_item(0x3C0A, mxc_um(12)),
    mxc_item(0x1101, mxc_umid(20)),
    mxc_item(0x1102, mxc_be(8, n=4)),
  ])
  let mp = mxc_set(0x36, [
    mxc_item(0x3C0A, mxc_um(3)),
    mxc_item(0x4401, mxc_umid(10)),
    mxc_item(0x4403, mxc_refs([mxc_um(6), mxc_um(10)])),
  ])
  let sp_v_track = mxc_set(0x3B, [
    mxc_item(0x3C0A, mxc_um(13)),
    mxc_item(0x4801, mxc_be(7, n=4)),
    mxc_item(0x4B01, mxc_be(25, n=4) + mxc_be(1, n=4)),
    mxc_item(0x4803, mxc_um(14)),
  ])
  let sp_v_seq = mxc_set(0x0F, [
    mxc_item(0x3C0A, mxc_um(14)),
    mxc_item(0x0202, mxc_be(250, n=8)),
    mxc_item(0x1001, mxc_refs([mxc_um(15)])),
  ])
  let sp_v_clip = mxc_set(0x11, [
    mxc_item(0x3C0A, mxc_um(15)),
    mxc_item(0x1101, Bytes::make(32, b'\x00')),
    mxc_item(0x1102, mxc_be(0, n=4)),
  ])
  let sp_a_track = mxc_set(0x3B, [
    mxc_item(0x3C0A, mxc_um(16)),
    mxc_item(0x4801, mxc_be(8, n=4)),
    mxc_item(0x4B01, mxc_be(48000, n=4) + mxc_be(1, n=4)),
    mxc_item(0x4803, mxc_um(17)),
  ])
  let sp_a_seq = mxc_set(0x0F, [
    mxc_item(0x3C0A, mxc_um(17)),
    mxc_item(0x0202, mxc_be(480000, n=8)),
    mxc_item(0x1001, mxc_refs([mxc_um(18)])),
  ])
  let sp_a_clip = mxc_set(0x11, [
    mxc_item(0x3C0A, mxc_um(18)),
    mxc_item(0x1101, Bytes::make(32, b'\x00')),
    mxc_item(0x1102, mxc_be(0, n=4)),
  ])
  let sp = mxc_set(0x37, [
    mxc_item(0x3C0A, mxc_um(4)),
    mxc_item(0x4401, mxc_umid(20)),
    mxc_item(0x4403, mxc_refs([mxc_um(13), mxc_um(16)])),
    mxc_item(0x4701, mxc_um(32)),
  ])
  let multi = mxc_set(0x44, [
    mxc_item(0x3C0A, mxc_um(32)),
    mxc_item(0x3F01, mxc_refs([mxc_um(30), mxc_um(31)])),
  ])
  let cdci = mxc_set(0x28, [
    mxc_item(0x3C0A, mxc_um(30)),
    mxc_item(0x3006, mxc_be(7, n=4)),
    mxc_item(0x3001, mxc_be(50, n=4) + mxc_be(1, n=4)),
    mxc_item(0x3002, mxc_be(250, n=8)),
    mxc_item(0x3004, mxc_gc_picture()),
    mxc_item(0x3203, mxc_be(1280, n=4)),
    mxc_item(0x3202, mxc_be(720, n=4)),
    mxc_item(0x320C, Bytes::from_array([0x00])),
  ])
  let wave = mxc_set(0x48, [
    mxc_item(0x3C0A, mxc_um(31)),
    mxc_item(0x3006, mxc_be(8, n=4)),
    mxc_item(0x3002, mxc_be(480000, n=8)),
    mxc_item(0x3004, mxc_bwf()),
    mxc_item(0x3D03, mxc_be(48000, n=4) + mxc_be(1, n=4)),
    mxc_item(0x3D07, mxc_be(2, n=4)),
    mxc_item(0x3D01, mxc_be(24, n=4)),
  ])
  let ecd = mxc_set(0x23, [
    mxc_item(0x3C0A, mxc_um(5)),
    mxc_item(0x2701, mxc_umid(20)),
    mxc_item(0x3F07, mxc_be(1, n=4)),
  ])
  mxc_primer() +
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
/// 整份文件：头分区包（OP1a，HeaderByteCount = 头元数据长，IndexByteCount 0）+ 头元数据 + 本质占位（不读）
fn mxc_file() -> Bytes {
  let key = Bytes::from_array([
    0x06, 0x0E, 0x2B, 0x34, 0x02, 0x05, 0x01, 0x01, 0x0D, 0x01, 0x02, 0x01, 0x01,
    0x02, 0x04, 0x00,
  ])
  let meta = mxc_meta()
  let value = mxc_be(1, n=2) +
    mxc_be(3, n=2) +
    mxc_be(1, n=4) +
    mxc_be(0, n=8) +
    mxc_be(0, n=8) +
    mxc_be(0x1234, n=8) +
    mxc_be(meta.length().to_int64(), n=8) +
    mxc_be(0, n=8) +
    mxc_be(0, n=4) +
    mxc_be(0, n=8) +
    mxc_be(1, n=4) +
    mxc_ul("060e2b34040101010d01020101010900") +
    mxc_be(1, n=4) +
    mxc_be(16, n=4) +
    mxc_ul("060e2b34040101010d01030102060100")
  mxc_klv(key, value) + meta + Bytes::make(4096, 0xFF)
}

///|
async test "MXF CLI 文本报告（mxfwire2）：容器 MXF、文件大小、容器时长 10 秒（250/25）；视频轨 #7 编码未知、1280 × 720、帧率 50 帧/秒（Sample Rate，不是 Edit Rate 25）、逐行、源 / 播放时长同；音频轨 #8 编码 pcm、标识 BWF UL、48000 Hz、2 声道、24 位；本质占位不读也照报" {
  let f = mxc_file()
  let r = @moodiainfo.probe(@moodiainfo.memory_reader(f))
  let t = text_report("mxc1.mxf", r)
  assert_true(t.contains("容器：MXF"))
  assert_true(t.contains("文件大小：\{f.length()} 字节"))
  assert_true(t.contains("容器时长：10 秒（250/25）"))
  assert_true(t.contains("视频轨 #7  编码：未知"))
  assert_true(
    t.contains(
      "分辨率：1280 × 720 像素  帧率：50 帧/秒  扫描：逐行",
    ),
  )
  assert_true(
    t.contains(
      "源时长：10 秒（250/25）  播放时长：10 秒（250/25）",
    ),
  )
  assert_false(t.contains("视频轨 #7  编码：pcm"))
  assert_true(
    t.contains(
      "音频轨 #8  编码：pcm  编码标识：「06.0E.2B.34.04.01.01.0A.04.02.02.01.01.00.00.00」",
    ),
  )
  assert_true(t.contains("采样率：48000 Hz"))
  assert_true(t.contains("声道数：2"))
  assert_true(t.contains("位深：24 位"))
  assert_true(t.contains("源时长：10 秒（480000/48000）"))
  assert_false(t.contains("视频轨 #1"))
  assert_false(t.contains("帧率：25 帧/秒"))
}

///|
async test "MXF CLI JSON（mxfwire2，--json 出口 probe_report json=true）：kind mxf / label MXF、file_size、duration 250/25；视频 width 1280 / height 720 / frame_rate 50/1 / interlaced false / codec null；音频 codec pcm / codec_id BWF UL / sample_rate 48000 / channels 2 / bit_depth 24 / duration 480000/48000；tracks 恰两条" {
  let f = mxc_file()
  let reader = @moodiainfo.memory_reader(f)
  let r = probe_report(reader, json=true)
  let j = r.to_json_string(indent=0)
  assert_true(j.contains("\"kind\":\"mxf\",\"label\":\"MXF\""))
  assert_true(j.contains("\"file_size\":\{f.length()}"))
  assert_true(j.contains("\"duration\":{\"units\":250,\"timescale\":25}"))
  assert_true(
    j.contains(
      "\"width\":1280,\"height\":720,\"frame_rate\":{\"num\":50,\"den\":1}",
    ),
  )
  assert_true(j.contains("\"interlaced\":false"))
  assert_true(
    j.contains(
      "\"codec\":\"pcm\",\"codec_id\":\"06.0E.2B.34.04.01.01.0A.04.02.02.01.01.00.00.00\"",
    ),
  )
  assert_true(
    j.contains("\"channels\":2,\"sample_rate\":48000,\"bit_depth\":24"),
  )
  assert_true(j.contains("\"duration\":{\"units\":480000,\"timescale\":48000}"))
  assert_eq(r.tracks.length(), 2)
  // 文本出口与 JSON 出口同一次 probe 的字段一致（CLI 文本由同一 Report 渲染）
  let t = text_report("mxc1.mxf", r)
  assert_true(t.contains("帧率：50 帧/秒"))
}

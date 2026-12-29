///|
// ftyp 品牌读取的白盒测试（probe 级，经 Reader）：3GP 轨级 + 文本 / JSON + 读量。
// 自带最小手排件：ftyp（32 / 64 位头可换）+ moov(mvhd + 一条视频 trak(tkhd + mdia(mdhd + hdlr vide + minf(stbl(stsd avc1 78 字节体)))))。
// 读量用 IbrReader 逐请求记 (at, want, got)：首请求 16 字节；ftyp 窗 = min(65536, 声明, 文件长)；不读 ftyp 外。
// 盒体：第 1–4 字节主品牌，第 5–8 字节 minor_version（不是品牌），其后每 4 字节一个兼容品牌。

///|
struct IbrReader {
  data : Bytes
  log : Array[(Int64, Int32, Int32)]
}

///|
impl @moodiainfo.Reader for IbrReader with fn length(self : IbrReader) -> Int64 raise @moodiainfo.ReaderError {
  self.data.length().to_int64()
}

///|
impl @moodiainfo.Reader for IbrReader with fn read(
  self : IbrReader,
  at~ : Int64,
  len~ : Int32,
) -> Bytes raise @moodiainfo.ReaderError {
  let n = self.data.length().to_int64()
  let give = if at >= n {
    0
  } else if at + len.to_int64() > n {
    (n - at).to_int()
  } else {
    len
  }
  self.log.push((at, len, give))
  if give == 0 {
    return b""
  }
  Bytes::makei(give, fn(i) { self.data[(at + i.to_int64()).to_int()] })
}

///|
fn ibc_b32(n : Int64) -> Bytes {
  Bytes::from_array([
    ((n >> 24) & 0xFFL).to_int().to_byte(),
    ((n >> 16) & 0xFFL).to_int().to_byte(),
    ((n >> 8) & 0xFFL).to_int().to_byte(),
    (n & 0xFFL).to_int().to_byte(),
  ])
}

///|
fn ibc_b16(n : Int64) -> Bytes {
  Bytes::from_array([
    ((n >> 8) & 0xFFL).to_int().to_byte(),
    (n & 0xFFL).to_int().to_byte(),
  ])
}

///|
fn ibc_box(typ : Bytes, body : Bytes) -> Bytes {
  ibc_b32(body.length().to_int64() + 8L) + typ + body
}

///|
fn ibc_zeros(n : Int32) -> Bytes {
  Bytes::makei(n, fn(_) { b'\x00' })
}

///|
fn ibc_ftyp32(
  size : Int64,
  major : Bytes,
  minor~ : Bytes = b"\x00\x00\x00\x00",
  compat~ : Bytes = b"",
) -> Bytes {
  ibc_b32(size) + b"ftyp" + major + minor + compat
}

///|
/// 64 位扩展头：size 字段 = 1，后 8 字节 = total（< 2^32，高 4 字节写 0）
fn ibc_ftyp64(total : Int64, major : Bytes, compat~ : Bytes = b"") -> Bytes {
  ibc_b32(1) +
  b"ftyp" +
  ibc_b32(total / 4294967296L) +
  ibc_b32(total % 4294967296L) +
  major +
  b"\x00\x00\x00\x00" +
  compat
}

///|
/// 单视频轨 moov：mvhd(ts 1000) + trak(tkhd 1 + mdia(mdhd 12800 + hdlr vide + minf(stbl(stsd avc1 1920×1080)))))
fn ibc_moov() -> Bytes {
  let matrix = ibc_b32(0x00010000) +
    ibc_zeros(12) +
    ibc_b32(0x00010000) +
    ibc_zeros(12) +
    ibc_b32(0x40000000)
  let mvhd = ibc_box(
    b"mvhd",
    ibc_zeros(4) +
    ibc_zeros(8) +
    ibc_b32(1000) +
    ibc_b32(0) +
    ibc_b32(0x00010000) +
    ibc_b16(0x0100) +
    ibc_zeros(10) +
    matrix +
    ibc_zeros(24) +
    ibc_b32(2),
  )
  let tkhd = ibc_box(
    b"tkhd",
    ibc_zeros(4) + ibc_zeros(8) + ibc_b32(1) + ibc_zeros(76),
  )
  let mdhd = ibc_box(
    b"mdhd",
    ibc_zeros(4) +
    ibc_zeros(8) +
    ibc_b32(12800) +
    ibc_b32(0) +
    ibc_b16(0x55C4) +
    ibc_zeros(2),
  )
  let hdlr = ibc_box(
    b"hdlr",
    ibc_zeros(4) + ibc_zeros(4) + b"vide" + ibc_zeros(12),
  )
  let avc1 = ibc_box(
    b"avc1",
    ibc_zeros(24) + ibc_b16(1920) + ibc_b16(1080) + ibc_zeros(50),
  )
  let stbl = ibc_box(
    b"stbl",
    ibc_box(b"stsd", ibc_zeros(4) + ibc_b32(1) + avc1) +
    ibc_box(b"stsc", ibc_zeros(8)) +
    ibc_box(b"stts", ibc_zeros(8)) +
    ibc_box(b"stsz", ibc_zeros(12)) +
    ibc_box(b"stco", ibc_zeros(8)),
  )
  let trak = ibc_box(
    b"trak",
    tkhd + ibc_box(b"mdia", mdhd + hdlr + ibc_box(b"minf", stbl)),
  )
  ibc_box(b"moov", mvhd + trak)
}

///|
fn ibc_file(ftyp : Bytes) -> Bytes {
  ftyp + ibc_moov()
}

///|
async fn ibc_probe(
  f : Bytes,
  log : Array[(Int64, Int32, Int32)],
) -> @moodiainfo.Report {
  let r : IbrReader = { data: f, log, }
  @moodiainfo.probe(r)
}

///|
async test "11）3GP 轨级·普通 32 位头：3gp6 主品牌 + 兼容 3gp6/isom/avc1/mp41 → 容器 3GP；avc1 视频轨 1920×1080；文本 / JSON；读量首 16、ftyp 窗恰 32" {
  let f = ibc_file(ibc_ftyp32(32, b"3gp6", compat=b"3gp6isomavc1mp41"))
  let lg : Array[(Int64, Int32, Int32)] = []
  let r = ibc_probe(f, lg)
  assert_eq(r.container.label(), "3GP", msg=r.container.label())
  assert_eq(r.tracks.length(), 1)
  let j = r.to_json_string(indent=0)
  assert_true(j.contains("\"label\":\"3GP\""), msg=j)
  assert_true(
    j.contains("\"kind\":\"video\"") && j.contains("\"codec_id\":\"avc1\""),
    msg=j,
  )
  assert_true(
    j.contains("\"width\":1920") && j.contains("\"height\":1080"),
    msg=j,
  )
  let t = text_report("v.3gp", r)
  assert_true(
    t.contains("3GP") && t.contains("avc1") && t.contains("1920"),
    msg=t,
  )
  assert_eq(lg[0].0, 0L)
  assert_eq(lg[0].1, 16)
  assert_eq(lg[1].0, 0L)
  assert_eq(
    lg[1].1,
    32,
    msg="ftyp 窗应恰为声明 32：at=\{lg[1].0} want=\{lg[1].1} got=\{lg[1].2}",
  )
  assert_eq(lg[1].2, 32)
}

///|
async test "12）3GP 轨级·64 位扩展头（size=1，总长 = 16 + 4 + 4 + 16 = 40）：同一 3gp6 → 3GP；读量首 16、ftyp 窗恰 40；不比 32 位头多读请求" {
  let ft = ibc_ftyp64(40L, b"3gp6", compat=b"3gp6isomavc1mp41")
  assert_eq(ft.length(), 40)
  let lg : Array[(Int64, Int32, Int32)] = []
  let r = ibc_probe(ibc_file(ft), lg)
  assert_eq(r.container.label(), "3GP", msg=r.container.label())
  assert_eq(r.tracks.length(), 1)
  assert_true(r.to_json_string(indent=0).contains("\"codec_id\":\"avc1\""))
  assert_eq(lg[0].1, 16)
  assert_eq(
    lg[1].1,
    40,
    msg="ftyp 窗应恰为声明 40：at=\{lg[1].0} want=\{lg[1].1} got=\{lg[1].2}",
  )
  assert_eq(lg[1].2, 40)
  let lg32 : Array[(Int64, Int32, Int32)] = []
  let r32 = ibc_probe(
    ibc_file(ibc_ftyp32(32, b"3gp6", compat=b"3gp6isomavc1mp41")),
    lg32,
  )
  assert_eq(r32.container.label(), "3GP")
  assert_eq(
    lg.length(),
    lg32.length(),
    msg="扩展头不得新增读请求：\{lg.length()} vs \{lg32.length()}",
  )
}

///|
async test "13）兼容品牌里 qt（主 3gp6 + 兼容 qt）→ 旧约定 QuickTime；minor 写 qt → MP4；ftyp 后紧跟 moov，moov 体内不读作品牌" {
  let l1 : Array[(Int64, Int32, Int32)] = []
  let r1 = ibc_probe(ibc_file(ibc_ftyp32(24, b"3gp6", compat=b"isomqt  ")), l1)
  assert_eq(r1.container.label(), "QuickTime", msg=r1.container.label())
  assert_eq(r1.tracks.length(), 1)
  let l2 : Array[(Int64, Int32, Int32)] = []
  let r2 = ibc_probe(ibc_file(ibc_ftyp32(16, b"isom", minor=b"qt  ")), l2)
  assert_eq(r2.container.label(), "MP4", msg=r2.container.label())
  assert_true(text_report("x.3gp", r2).contains("MP4"))
}

///|
async test "14）M4A / M4V / HEIF / AVIF / MP4 轨级回归：同一视频轨换主品牌 → 标签各自对、轨字段不变" {
  let cases : Array[(Bytes, String)] = [
    (b"M4A ", "M4A"),
    (b"M4V ", "M4V"),
    (b"heic", "HEIF"),
    (b"avif", "AVIF"),
    (b"isom", "MP4"),
  ]
  for c in cases {
    let lg : Array[(Int64, Int32, Int32)] = []
    let r = ibc_probe(ibc_file(ibc_ftyp32(16, c.0)), lg)
    assert_eq(
      r.container.label(),
      c.1,
      msg="主品牌 \{c.1} → 实得 \{r.container.label()}",
    )
    assert_eq(r.tracks.length(), 1)
    let j = r.to_json_string(indent=0)
    assert_true(
      j.contains("\"width\":1920") && j.contains("\"height\":1080"),
      msg="\{c.1}: \{j}",
    )
  }
}

///|
async test "15）读量：ftyp 声明 16 时窗恰 16（不读 512 / 不读 64KiB）；声明 1000 > 文件 → 窗 = 文件长；声明 1 MiB → 窗封顶 65536" {
  let lg : Array[(Int64, Int32, Int32)] = []
  let r = ibc_probe(ibc_file(ibc_ftyp32(16, b"isom")), lg)
  assert_eq(r.container.label(), "MP4")
  assert_eq(lg[0].1, 16)
  assert_eq(
    lg[1].1,
    16,
    msg="窗应恰 16：at=\{lg[1].0} want=\{lg[1].1} got=\{lg[1].2}",
  )
  assert_eq(lg[1].2, 16)
  let f_big = ibc_file(ibc_ftyp32(1000, b"isom", compat=b"isom"))
  let lg_big : Array[(Int64, Int32, Int32)] = []
  let r_big = ibc_probe(f_big, lg_big)
  assert_eq(r_big.container.label(), "MP4")
  assert_eq(lg_big[0].1, 16)
  assert_eq(
    lg_big[1].1.to_int64(),
    f_big.length().to_int64(),
    msg="短窗应夹到文件长：at=\{lg_big[1].0} want=\{lg_big[1].1} got=\{lg_big[1].2} / \{f_big.length()}",
  )
  assert_eq(lg_big[1].2.to_int64(), f_big.length().to_int64())
  let big = ibc_b32(1048576L + 64L) +
    b"ftyp" +
    b"3gp6" +
    ibc_zeros(4) +
    ibc_zeros(1048576 + 64 - 16)
  let lg_cap : Array[(Int64, Int32, Int32)] = []
  let r_cap = ibc_probe(ibc_file(big), lg_cap)
  assert_eq(r_cap.container.label(), "3GP", msg=r_cap.container.label())
  assert_eq(lg_cap[0].1, 16)
  assert_eq(
    lg_cap[1].1,
    65536,
    msg="ftyp 窗应封顶 65536：at=\{lg_cap[1].0} want=\{lg_cap[1].1} got=\{lg_cap[1].2}",
  )
  assert_eq(lg_cap[1].2, 65536)
  assert_eq(r_cap.tracks.length(), 1)
}

///|
async test "16）声明不可信（非短窗）：声明 40、ftyp 实体只 20 字节、后接 moov → 按声明读入 moov 头 4 字节当兼容品牌；标签仍 3GP" {
  let f = ibc_ftyp32(40, b"3gp6", compat=b"isom") + ibc_moov()
  let lg : Array[(Int64, Int32, Int32)] = []
  let r = ibc_probe(f, lg)
  assert_eq(r.container.label(), "3GP", msg=r.container.label())
  // 按声明读满 40 字节：兼容品牌从 moov 头起算（size 字节非打印 → ????、类型 moov、mvhd……）
  assert_eq(
    r.container,
    @moodiainfo.Isobmff(["3gp6", "isom", "????", "moov", "???l", "mvhd", "????"]),
  )
  // 声明 40：窗按声明读满 40 字节（文件足够），不是短窗
  assert_eq(lg[1].1, 40)
  assert_eq(lg[1].2, 40)
}

///|
async test "16b）真截断短窗：声明 40 但文件只给 ftyp 的 20 字节 → 窗 = 文件长 20、只认可见完整品牌（主 3gp6 + 兼容 isom）、轨 0" {
  let f = ibc_ftyp32(40, b"3gp6", compat=b"isom")
  assert_eq(f.length(), 20)
  let lg : Array[(Int64, Int32, Int32)] = []
  let r = ibc_probe(f, lg)
  assert_eq(r.container.label(), "3GP", msg=r.container.label())
  assert_eq(r.container, @moodiainfo.Isobmff(["3gp6", "isom"]))
  assert_eq(r.tracks.length(), 0)
  assert_eq(lg[0].1, 16)
  assert_eq(lg[1].0, 0L)
  assert_eq(
    lg[1].1,
    20,
    msg="真短窗：窗应夹到文件长 20：at=\{lg[1].0} want=\{lg[1].1} got=\{lg[1].2}",
  )
  assert_eq(lg[1].2, 20)
}

///|
async test "17）截断与非法：非法短声明 10 → Unknown、轨 0、文本 Unknown；头 8 字节恰 8 字节（无体）→ Unknown；真 7 字节 → Unknown" {
  let f_bad = ibc_ftyp32(10, b"3gp6") + ibc_box(b"moov", ibc_zeros(64))
  let lg_bad : Array[(Int64, Int32, Int32)] = []
  let r_bad = ibc_probe(f_bad, lg_bad)
  assert_eq(r_bad.container.label(), "Unknown", msg=r_bad.container.label())
  assert_eq(r_bad.tracks.length(), 0)
  let t_bad = text_report("bad.3gp", r_bad)
  assert_true(t_bad.contains("Unknown"), msg=t_bad)
  // 恰 8 字节：只有 32 位头（size=0x20、ftyp），无体
  let f8 = b"\x00\x00\x00\x20ftyp"
  assert_eq(f8.length(), 8)
  let lg8 : Array[(Int64, Int32, Int32)] = []
  let r8 = ibc_probe(f8, lg8)
  assert_eq(r8.container.label(), "Unknown", msg=r8.container.label())
  assert_eq(r8.tracks.length(), 0)
  // 真 7 字节：头都不全
  let f7 = b"\x00\x00\x00\x20fty"
  assert_eq(f7.length(), 7)
  let lg7 : Array[(Int64, Int32, Int32)] = []
  let r7 = ibc_probe(f7, lg7)
  assert_eq(r7.container.label(), "Unknown", msg=r7.container.label())
  assert_eq(r7.tracks.length(), 0)
}

///|
async test "18）错位反例：ftyp 在偏移 1024（前置垃圾）直接 probe → sniff 只看视图起点 → Unknown；轨 0" {
  let f = ibc_zeros(1024) + ibc_file(ibc_ftyp32(16, b"isom"))
  let lg : Array[(Int64, Int32, Int32)] = []
  let r = ibc_probe(f, lg)
  assert_eq(r.container.label(), "Unknown", msg=r.container.label())
  assert_eq(r.tracks.length(), 0)
}

///|
async test "19）文本 / JSON 逐项：普通头 3GP 文件的文本行与 JSON 键逐项在（容器 / 品牌 / 轨 / 分辨率）" {
  let lg : Array[(Int64, Int32, Int32)] = []
  let r = ibc_probe(
    ibc_file(ibc_ftyp32(32, b"3gp6", compat=b"3gp6isomavc1mp41")),
    lg,
  )
  let t = text_report("v.3gp", r)
  assert_true(t.contains("容器：3GP"), msg=t)
  assert_true(
    t.contains("主品牌：「3gp6」") &&
    t.contains("兼容品牌：「3gp6」「isom」「avc1」「mp41」"),
    msg=t,
  )
  assert_true(
    t.contains("视频轨 #1") && t.contains("分辨率：1920 × 1080"),
    msg=t,
  )
  let j = r.to_json_string(indent=0)
  assert_true(
    j.contains("\"brands\":[\"3gp6\",\"3gp6\",\"isom\",\"avc1\",\"mp41\"]") ||
    j.contains("\"brands\": [\"3gp6\", \"3gp6\", \"isom\", \"avc1\", \"mp41\"]"),
    msg=j,
  )
}

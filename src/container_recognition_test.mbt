///|
// 容器识别补全：LXF / WTV / DTS / TrueHD 裸流识别的四点纠正，黑盒。
// 只走公开 sniff / probe / JSON；输入全是内存字节；只加识别不出轨、不新增读取、不改接口。字节依据见规范与官方解码器源码。
// 本批纠正（相对首版）：① WTV root_size 须 ∈ [1, 4096]（GUID 后全零拒）；② LXF 声明的 header_size 须整个落在读窗内；
// ③ DTS 完整核心帧头 CPF=0 = 13 字节 / CPF=1 = 15 字节，前面的字段够读不放行截短头；
// ④ TrueHD 校验和：标准 16 位 MSB-first 长除（0x002D），线上字节 = 大端编码的长除值（长除手算记录）；
//    固定头显式字节、非零折入、交换拒绝、只改外层偏移 2/3 不影响。

///|
async fn cr_probe(data : Bytes) -> @moodiainfo.Report {
  @moodiainfo.probe(@moodiainfo.memory_reader(data))
}

///|
/// 可变字节缓冲（Bytes 不可变；按 FixedArray 攒，最后 Bytes::from_array）
struct CrBuf {
  arr : FixedArray[Byte]
}

///|
fn CrBuf::new(n : Int32) -> CrBuf {
  { arr: FixedArray::makei(n, fn(_i) { b'\x00' }), }
}

///|
fn CrBuf::set(self : CrBuf, at : Int32, v : Byte) -> Unit {
  self.arr[at] = v
}

///|
fn CrBuf::put_le32(self : CrBuf, at : Int32, v : Int32) -> Unit {
  self.arr[at] = (v & 0xFF).to_byte()
  self.arr[at + 1] = ((v >> 8) & 0xFF).to_byte()
  self.arr[at + 2] = ((v >> 16) & 0xFF).to_byte()
  self.arr[at + 3] = ((v >> 24) & 0xFF).to_byte()
}

///|
fn CrBuf::copy_at(self : CrBuf, at : Int32, src : Bytes) -> Unit {
  for i in 0..<src.length() {
    self.arr[at + i] = src[i]
  }
}

///|
fn CrBuf::bytes(self : CrBuf) -> Bytes {
  Bytes::from_array(self.arr)
}

///|
/// WTV 文件头：16 字节 GUID + 零到 0x30 + root_size LE + 4 字节 0 + root_sector LE，共 64 字节
fn cr_wtv(root_size~ : Int32 = 32, root_sector~ : Int32 = 1) -> Bytes {
  let b = CrBuf::new(64)
  b.copy_at(
    0, b"\xB7\xD8\x00\x20\x37\x49\xDA\x11\xA6\x4E\x00\x07\xE9\x5E\xAD\x8D",
  )
  b.put_le32(0x30, root_size)
  b.put_le32(0x38, root_sector)
  b.bytes()
}

///|
/// LXF 包头：ident 8 + version LE + header_size LE + packet_type LE + stream_id LE，填到 header_size（4 对齐，含 checksum 占位）
fn cr_lxf(
  version~ : Int32 = 0,
  header_size~ : Int32 = 60,
  packet_type~ : Int32 = 0,
) -> Bytes {
  let hs = if header_size < 24 { 24 } else { header_size }
  let b = CrBuf::new(hs)
  b.copy_at(0, b"LEITCH\x00\x00")
  b.put_le32(8, version)
  b.put_le32(12, hs)
  b.put_le32(16, packet_type)
  b.put_le32(20, 1)
  b.bytes()
}

///|
/// 按位写器（MSB first）：DTS 帧头按 ETSI Table 5-1 逐字段拼，避免手算错位
struct CrBits {
  buf : Array[Byte]
  mut bit : Int32
}

///|
fn CrBits::new() -> CrBits {
  { buf: [], bit: 0, }
}

///|
fn CrBits::put(self : CrBits, value : Int32, n : Int32) -> Unit {
  for k in 0..<n {
    let b = (value >> (n - 1 - k)) & 1
    if self.bit % 8 == 0 {
      self.buf.push(b'\x00')
    }
    if b == 1 {
      let idx = self.buf.length() - 1
      self.buf[idx] = self.buf[idx] | (1 << (7 - self.bit % 8)).to_byte()
    }
    self.bit = self.bit + 1
  }
}

///|
fn CrBits::bytes(self : CrBits) -> Bytes {
  Bytes::from_array(self.buf)
}

///|
/// DTS 核心帧头（ETSI TS 102 114 V1.6.1 §5.4.2 Table 5-1；VERNUM=6 → DIALNORM 4 位）。
/// 位宽按表累加：SYNC 32 + FTYPE 1 + SHORT 5 + CPF 1 + NBLKS 7 + FSIZE 14 + AMODE 6 + SFREQ 4 + RATE 5 + FixedBit 1 +
/// DYNF 1 + TIMEF 1 + AUXF 1 + HDCD 1 + EXT_AUDIO_ID 3 + EXT_AUDIO 1 + ASPF 1 + LFF 2 + HFLAG 1 = 88；
/// [CPF=1: HCRC 16] + FILTS 1 + VERNUM 4 + CHIST 2 + PCMR 3 + SUMF 1 + SUMS 1 + DIALNORM 4 = 16。
/// 完整头：CPF=0 → 104 位 = 13 字节；CPF=1 → 120 位 = 15 字节。夹具补到 FSIZE+1 字节（载荷区 0 填，识别只看帧头）。
fn cr_dts_head(
  ftype~ : Int32 = 1,
  short~ : Int32 = 31,
  nblks~ : Int32 = 15,
  fsize~ : Int32 = 1023,
  amode~ : Int32 = 2,
  sfreq~ : Int32 = 13,
  rate~ : Int32 = 18,
  cpf~ : Int32 = 0,
) -> Bytes {
  let w = CrBits::new()
  w.put(0x7FFE8001, 32)
  w.put(ftype, 1)
  w.put(short, 5)
  w.put(cpf, 1)
  w.put(nblks, 7)
  w.put(fsize, 14)
  w.put(amode, 6)
  w.put(sfreq, 4)
  w.put(rate, 5)
  w.put(0, 1) // FixedBit
  w.put(0, 1) // DYNF
  w.put(0, 1) // TIMEF
  w.put(0, 1) // AUXF
  w.put(0, 1) // HDCD
  w.put(0, 3) // EXT_AUDIO_ID
  w.put(0, 1) // EXT_AUDIO
  w.put(0, 1) // ASPF
  w.put(0, 2) // LFF
  w.put(0, 1) // HFLAG
  if cpf == 1 {
    w.put(0, 16) // HCRC
  }
  w.put(0, 1) // FILTS
  w.put(6, 4) // VERNUM
  w.put(0, 2) // CHIST
  w.put(2, 3) // PCMR
  w.put(1, 1) // SUMF
  w.put(0, 1) // SUMS
  w.put(0, 4) // DIALNORM（VERNUM 6）
  let head = w.bytes()
  let total = fsize + 1
  if head.length() >= total {
    head
  } else {
    head + Bytes::make(total - head.length(), b'\x00')
  }
}

///|
/// 标准 16 位 MSB-first CRC 长除（测试侧；与产品 truehd_crc16 同为长除，但固定头期望值**不用它算**——
/// 固定头的校验字节由 tools/longdiv.mbtx 独立算出后手抄成显式字节，见 cr_thd_noext / cr_thd_ext1）。
fn cr_crc16(
  data : Bytes,
  start~ : Int32,
  len~ : Int32,
  poly~ : Int32 = 0x002D,
) -> Int32 {
  let mut crc = 0
  for i in 0..<len {
    crc = (crc ^ (data[start + i].to_int() << 8)) & 0xFFFF
    for _k in 0..<8 {
      if (crc & 0x8000) != 0 {
        crc = ((crc << 1) ^ poly) & 0xFFFF
      } else {
        crc = (crc << 1) & 0xFFFF
      }
    }
  }
  crc
}

///|
/// 固定向量锚定算法形状（独立来源：ffmpeg libavutil/tests/crc.c L28–33）：buf[i] = (i + i*i) & 0xFF，1999 字节，
/// poly 0x8005 → 长除得 0x1FBB（标准 CRC 值；验证记录/10_longdiv.log）。ffmpeg FATE 实际输出为 BB1F（av_crc 返回 bswap16 的标准值，
/// tests/crc.c 源码第三列 0x1FBB 是未被打印的常量；mpeg_es_recognition1 勘误，原称「公开打印值 1FBB」有误）。
test "CRC·固定向量：标准长除对公开自测值（16_ANSI 0x8005，1999B）= 0x1FBB" {
  let n = 1999
  let arr : FixedArray[Byte] = FixedArray::makei(n, fn(i) {
    ((i + i * i) & 0xFF).to_byte()
  })
  let data = Bytes::from_array(arr)
  assert_eq(cr_crc16(data, start=0, len=n, poly=0x8005), 0x1FBB)
}

///|
/// 固定头 A · 算例（无扩展 N=28，32 字节；**显式字节**，不依赖生成器；字段区全零——只作校验顺序向量，**不自称合法内容**）：
/// 偏移 0–1 `00 10`（length_words 16 → 32 字节）；偏移 2–3 `00 00`（access unit 头其余，识别不读）；
/// 偏移 4–7 `F8 72 6F BA`（major sync + stream_type BA）；偏移 8–27 全 00（字段区 major[4..24)）；
/// 偏移 28–29 `00 00`（折入 = major[24..26)）；偏移 30–31 `28 F5`（存储 = 长除值 0x28F5 的大端编码）。
/// 校验字节来源：tools/longdiv.mbtx 对 major[0..24) 长除得 0x28F5（验证记录/10、16）；线上字节序依据 验证记录/13b（FATE BB1F）、14d（AV_WL16）。
let cr_thd_noext : Bytes = b"\x00\x10\x00\x00\xF8\x72\x6F\xBA\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x28\xF5"

///|
/// 固定头 B · 算例（有扩展 N=32，36 字节；**显式字节**；字段区全零——只作校验顺序向量）：
/// 偏移 0–1 `00 12`（length_words 18 → 36 字节）；偏移 2–3 `00 00`；偏移 4–7 `F8 72 6F BA`；
/// 偏移 8–28 = major[4..25) 全 00；偏移 29 = major[25] = `01`（has_extension）；偏移 30 = major[26] = `10`（扩展数 1）；
/// 偏移 31 = major[27] = `00`；偏移 32–33 = major[28..30) = 折入 `A5 5A`（非零，BE 读 0xA55A）；偏移 34–35 = major[30..32) = 存储 `2D 8B`。
/// 校验字节：长除 major[0..28) = 0x88D1（验证记录/16）；stored = 0x88D1 ^ 0xA55A = 0x2D8B → `2D 8B`。
let cr_thd_ext1 : Bytes = b"\x00\x12\x00\x00\xF8\x72\x6F\xBA\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x01\x10\x00\xA5\x5A\x2D\x8B"

///|
/// 通用夹具：按真实 N 生成（校验字节由长除算，用于边界扫描；固定头以上面两个显式常量为准）
fn cr_truehd(
  length_words~ : Int32 = 40,
  hi_nibble~ : Int32 = 0,
  stream_type~ : Int32 = 0xBA,
  ext~ : Int32 = 0,
  crc_ok~ : Bool = true,
  mut_at~ : Int32 = -1,
  swap_stored~ : Bool = false,
  fold_be~ : Int32 = 0,
) -> Bytes {
  let major_len = if ext > 0 { 30 + ext * 2 } else { 28 }
  let need = 4 + major_len
  let total = if length_words * 2 < need { need } else { length_words * 2 }
  let b = CrBuf::new(total)
  b.set(0, (((hi_nibble & 0x0F) << 4) | ((length_words >> 8) & 0x0F)).to_byte())
  b.set(1, (length_words & 0xFF).to_byte())
  let s = 4
  b.set(s, 0xF8)
  b.set(s + 1, 0x72)
  b.set(s + 2, 0x6F)
  b.set(s + 3, stream_type.to_byte())
  if ext > 0 {
    b.set(s + 25, 0x01)
    b.set(s + 26, ((ext & 0x0F) << 4).to_byte())
  }
  // 非零折入（BE）：major[N−4..N−2)
  b.set(s + major_len - 4, ((fold_be >> 8) & 0xFF).to_byte())
  b.set(s + major_len - 3, (fold_be & 0xFF).to_byte())
  let raw = cr_crc16(b.bytes(), start=s, len=major_len - 4)
  let stored = raw ^ fold_be
  let hi = if crc_ok {
    (stored >> 8) & 0xFF
  } else {
    ((stored >> 8) & 0xFF) ^ 0x01
  }
  let lo = stored & 0xFF
  if swap_stored {
    b.set(s + major_len - 2, lo.to_byte())
    b.set(s + major_len - 1, hi.to_byte())
  } else {
    b.set(s + major_len - 2, hi.to_byte())
    b.set(s + major_len - 1, lo.to_byte())
  }
  if mut_at >= 0 {
    b.set(s + mut_at, (b.bytes()[s + mut_at].to_int() ^ 0x01).to_byte())
  }
  b.bytes()
}

///|
test "识别·WTV 正例：GUID + root_size ∈ [1, 4096] → Wtv；label \"WTV\"；root_size 1 与 4096 边界都认" {
  assert_eq(@moodiainfo.sniff(cr_wtv()), @moodiainfo.Container::Wtv)
  assert_eq(@moodiainfo.sniff(cr_wtv()).label(), "WTV")
  assert_eq(@moodiainfo.sniff(cr_wtv(root_size=1)), @moodiainfo.Container::Wtv)
  assert_eq(
    @moodiainfo.sniff(cr_wtv(root_size=4096)),
    @moodiainfo.Container::Wtv,
  )
}

///|
test "识别·WTV 反例：GUID 后全零（root_size 0）/ 超 4096 / 头不足 0x34 / GUID 任一字节错 → Unknown；ASF 不串" {
  // GUID 后全零：root_size = 0 → ffmpeg wtvfile_open(root, 0) 失败「timeline data missing」→ 拒
  assert_eq(
    @moodiainfo.sniff(cr_wtv(root_size=0)),
    @moodiainfo.Container::Unknown,
  )
  // 整个 GUID 后 48 字节全零（root_size、root_sector 皆 0）
  let allzero = b"\xB7\xD8\x00\x20\x37\x49\xDA\x11\xA6\x4E\x00\x07\xE9\x5E\xAD\x8D" +
    Bytes::make(48, b'\x00')
  assert_eq(@moodiainfo.sniff(allzero), @moodiainfo.Container::Unknown)
  assert_eq(
    @moodiainfo.sniff(cr_wtv(root_size=4097)),
    @moodiainfo.Container::Unknown,
  )
  assert_eq(
    @moodiainfo.sniff(cr_wtv(root_size=0x7FFFFFFF)),
    @moodiainfo.Container::Unknown,
  )
  let full = cr_wtv()
  // 头不足 0x34（52）：root_size 字段本身不齐 → 拒
  assert_eq(
    @moodiainfo.sniff(full[0:51].to_owned()),
    @moodiainfo.Container::Unknown,
  )
  assert_eq(
    @moodiainfo.sniff(full[0:40].to_owned()),
    @moodiainfo.Container::Unknown,
  )
  assert_eq(
    @moodiainfo.sniff(full[0:15].to_owned()),
    @moodiainfo.Container::Unknown,
  )
  // 恰 0x34（52）：够读 root_size → 认
  assert_eq(
    @moodiainfo.sniff(full[0:52].to_owned()),
    @moodiainfo.Container::Wtv,
  )
  // GUID 末字节错
  let bad = Bytes::makei(64, fn(i) { if i == 15 { b'\x8C' } else { full[i] } })
  assert_eq(@moodiainfo.sniff(bad), @moodiainfo.Container::Unknown)
  // 与 ASF 不串
  assert_eq(
    @moodiainfo.sniff(
      b"\x30\x26\xB2\x75\x8E\x66\xCF\x11\xA6\xD9\x00\xAA\x00\x62\xCE\x6C",
    ),
    @moodiainfo.Container::Asf,
  )
}

///|
test "识别·LXF 正例：LEITCH + version 0/1 + header_size 合理（4 对齐、≥ 60/72、≤ 256）且整个包头在读窗内 → Lxf" {
  assert_eq(
    @moodiainfo.sniff(cr_lxf(version=0, header_size=60)),
    @moodiainfo.Container::Lxf,
  )
  assert_eq(@moodiainfo.sniff(cr_lxf(version=0, header_size=60)).label(), "LXF")
  assert_eq(
    @moodiainfo.sniff(cr_lxf(version=1, header_size=72)),
    @moodiainfo.Container::Lxf,
  )
  // 256 边界：v0 / v1 都认
  assert_eq(
    @moodiainfo.sniff(cr_lxf(version=1, header_size=256)),
    @moodiainfo.Container::Lxf,
  )
  assert_eq(
    @moodiainfo.sniff(cr_lxf(version=0, header_size=256)),
    @moodiainfo.Container::Lxf,
  )
  assert_eq(
    @moodiainfo.sniff(cr_lxf(version=0, header_size=64)),
    @moodiainfo.Container::Lxf,
  )
}

///|
test "识别·LXF 反例：version > 1 / header_size < 下限 / 不 4 对齐 / > 256 / **声明合法但读窗不足（减一、刚好够边界）** / ident 错 → Unknown" {
  assert_eq(
    @moodiainfo.sniff(cr_lxf(version=2, header_size=72)),
    @moodiainfo.Container::Unknown,
  )
  assert_eq(
    @moodiainfo.sniff(cr_lxf(version=0, header_size=56)),
    @moodiainfo.Container::Unknown,
  )
  assert_eq(
    @moodiainfo.sniff(cr_lxf(version=1, header_size=68)),
    @moodiainfo.Container::Unknown,
  )
  assert_eq(
    @moodiainfo.sniff(cr_lxf(version=0, header_size=62)),
    @moodiainfo.Container::Unknown,
  )
  assert_eq(
    @moodiainfo.sniff(cr_lxf(version=0, header_size=260)),
    @moodiainfo.Container::Unknown,
  )
  // 声明合法但读窗不足：v0 header_size 60，只给 59 字节 → ffmpeg avio_read 读不满 → EOF → 拒
  let v60 = cr_lxf(version=0, header_size=60)
  assert_eq(
    @moodiainfo.sniff(v60[0:59].to_owned()),
    @moodiainfo.Container::Unknown,
  )
  // 减一之后再多给也不够：16 字节只够读 ident+version+header_size，包头剩余 44 字节不在窗 → 拒
  assert_eq(
    @moodiainfo.sniff(v60[0:16].to_owned()),
    @moodiainfo.Container::Unknown,
  )
  // 刚好够：恰 60 字节 → 认
  assert_eq(@moodiainfo.sniff(v60[0:60].to_owned()), @moodiainfo.Container::Lxf)
  // v1 72：71 拒 / 72 认
  let v72 = cr_lxf(version=1, header_size=72)
  assert_eq(
    @moodiainfo.sniff(v72[0:71].to_owned()),
    @moodiainfo.Container::Unknown,
  )
  assert_eq(@moodiainfo.sniff(v72[0:72].to_owned()), @moodiainfo.Container::Lxf)
  // 256：255 拒 / 256 认（不要求读完载荷）
  let v256 = cr_lxf(version=0, header_size=256)
  assert_eq(
    @moodiainfo.sniff(v256[0:255].to_owned()),
    @moodiainfo.Container::Unknown,
  )
  assert_eq(
    @moodiainfo.sniff(v256[0:256].to_owned()),
    @moodiainfo.Container::Lxf,
  )
  // 头不足 16 字节 → 拒
  assert_eq(
    @moodiainfo.sniff(cr_lxf()[0:15].to_owned()),
    @moodiainfo.Container::Unknown,
  )
  // ident 第 7 字节写成空格（LEITCH␠\0）→ Unknown
  let bad = Bytes::makei(60, fn(i) {
    if i < 6 {
      b"LEITCH"[i]
    } else if i == 6 {
      b'\x20'
    } else {
      b'\x00'
    }
  })
  assert_eq(@moodiainfo.sniff(bad), @moodiainfo.Container::Unknown)
}

///|
test "识别·DTS 正例：完整核心帧头在窗内（CPF=0 13 字节 / CPF=1 15 字节）+ 字段合法 → Dts；SFREQ 全表 9 个有效码" {
  assert_eq(@moodiainfo.sniff(cr_dts_head()), @moodiainfo.Container::Dts)
  assert_eq(@moodiainfo.sniff(cr_dts_head()).label(), "DTS")
  // 正常帧扩展同步字 111111（FTYPE=1 SHORT=31）；termination 帧 FTYPE=0 SHORT≤30 也认
  assert_eq(
    @moodiainfo.sniff(cr_dts_head(ftype=0, short=0)),
    @moodiainfo.Container::Dts,
  )
  assert_eq(
    @moodiainfo.sniff(cr_dts_head(nblks=5, fsize=95)),
    @moodiainfo.Container::Dts,
  )
  assert_eq(
    @moodiainfo.sniff(cr_dts_head(nblks=127, fsize=16383, sfreq=8, amode=0)),
    @moodiainfo.Container::Dts,
  )
  // 带 HCRC（CPF=1，完整头 15 字节）的帧同样认——HCRC 值本身不校验，只要求位置可见
  assert_eq(@moodiainfo.sniff(cr_dts_head(cpf=1)), @moodiainfo.Container::Dts)
  // SFREQ Table 5-5 全部 9 个有效码：1=8k 2=16k 3=32k 6=11025 7=22050 8=44100 11=12k 12=24k 13=48k
  assert_eq(@moodiainfo.sniff(cr_dts_head(sfreq=1)), @moodiainfo.Container::Dts)
  assert_eq(@moodiainfo.sniff(cr_dts_head(sfreq=2)), @moodiainfo.Container::Dts)
  assert_eq(@moodiainfo.sniff(cr_dts_head(sfreq=3)), @moodiainfo.Container::Dts)
  assert_eq(@moodiainfo.sniff(cr_dts_head(sfreq=6)), @moodiainfo.Container::Dts)
  assert_eq(@moodiainfo.sniff(cr_dts_head(sfreq=7)), @moodiainfo.Container::Dts)
  assert_eq(@moodiainfo.sniff(cr_dts_head(sfreq=8)), @moodiainfo.Container::Dts)
  assert_eq(
    @moodiainfo.sniff(cr_dts_head(sfreq=11)),
    @moodiainfo.Container::Dts,
  )
  assert_eq(
    @moodiainfo.sniff(cr_dts_head(sfreq=12)),
    @moodiainfo.Container::Dts,
  )
  assert_eq(
    @moodiainfo.sniff(cr_dts_head(sfreq=13)),
    @moodiainfo.Container::Dts,
  )
  // 完整头边界：CPF=0 恰 13 字节认；CPF=1 恰 15 字节认
  assert_eq(
    @moodiainfo.sniff(cr_dts_head()[0:13].to_owned()),
    @moodiainfo.Container::Dts,
  )
  assert_eq(
    @moodiainfo.sniff(cr_dts_head(cpf=1)[0:15].to_owned()),
    @moodiainfo.Container::Dts,
  )
}

///|
test "识别·DTS 反例：NBLKS < 5 / FSIZE < 95 / SFREQ 全部 7 个 Invalid 码 / 扩展同步字不合规 / **短头 CPF=0 12、CPF=1 12·13·14** / LE 序 / 子流 SYNC → Unknown" {
  assert_eq(
    @moodiainfo.sniff(cr_dts_head(nblks=4)),
    @moodiainfo.Container::Unknown,
  )
  assert_eq(
    @moodiainfo.sniff(cr_dts_head(fsize=94)),
    @moodiainfo.Container::Unknown,
  )
  assert_eq(
    @moodiainfo.sniff(cr_dts_head(sfreq=0)),
    @moodiainfo.Container::Unknown,
  )
  assert_eq(
    @moodiainfo.sniff(cr_dts_head(sfreq=4)),
    @moodiainfo.Container::Unknown,
  )
  assert_eq(
    @moodiainfo.sniff(cr_dts_head(sfreq=5)),
    @moodiainfo.Container::Unknown,
  )
  assert_eq(
    @moodiainfo.sniff(cr_dts_head(sfreq=9)),
    @moodiainfo.Container::Unknown,
  )
  assert_eq(
    @moodiainfo.sniff(cr_dts_head(sfreq=10)),
    @moodiainfo.Container::Unknown,
  )
  assert_eq(
    @moodiainfo.sniff(cr_dts_head(sfreq=14)),
    @moodiainfo.Container::Unknown,
  )
  assert_eq(
    @moodiainfo.sniff(cr_dts_head(sfreq=15)),
    @moodiainfo.Container::Unknown,
  )
  // FTYPE=1（正常帧）但 SHORT≠31 → 既不是正常帧（SHORT 应 31）也不是 termination（FTYPE 应 0）
  assert_eq(
    @moodiainfo.sniff(cr_dts_head(ftype=1, short=10)),
    @moodiainfo.Container::Unknown,
  )
  // FTYPE=0 但 SHORT=31 → termination 帧 SHORT 必须 ≤ 30
  assert_eq(
    @moodiainfo.sniff(cr_dts_head(ftype=0, short=31)),
    @moodiainfo.Container::Unknown,
  )
  // 短头：完整核心帧头 CPF=0 = 13 字节（104 位）、CPF=1 = 15 字节（120 位）；前面的字段够读不放行截短头
  // CPF=0：12 / 11 / 6 字节 → 拒
  assert_eq(
    @moodiainfo.sniff(cr_dts_head()[0:12].to_owned()),
    @moodiainfo.Container::Unknown,
  )
  assert_eq(
    @moodiainfo.sniff(cr_dts_head()[0:11].to_owned()),
    @moodiainfo.Container::Unknown,
  )
  assert_eq(
    @moodiainfo.sniff(cr_dts_head()[0:6].to_owned()),
    @moodiainfo.Container::Unknown,
  )
  // CPF=1：12 / 13 / 14 字节 → 拒（HCRC 位置不齐）
  assert_eq(
    @moodiainfo.sniff(cr_dts_head(cpf=1)[0:12].to_owned()),
    @moodiainfo.Container::Unknown,
  )
  assert_eq(
    @moodiainfo.sniff(cr_dts_head(cpf=1)[0:13].to_owned()),
    @moodiainfo.Container::Unknown,
  )
  assert_eq(
    @moodiainfo.sniff(cr_dts_head(cpf=1)[0:14].to_owned()),
    @moodiainfo.Container::Unknown,
  )
  // SYNC 低 16 位错（0x7FFE8000 不是 0x7FFE8001）
  assert_eq(
    @moodiainfo.sniff(b"\x7F\xFE\x80\x00" + Bytes::make(60, b'\x00')),
    @moodiainfo.Container::Unknown,
  )
  // 大端位序：SYNC 以 LE 存（01 80 FE 7F）→ 不认（ETSI 位流 MSB first）
  assert_eq(
    @moodiainfo.sniff(b"\x01\x80\xFE\x7F" + Bytes::make(60, b'\x00')),
    @moodiainfo.Container::Unknown,
  )
  // 不支持的形态（明示）：DTS-HD / XLL / LBR 子流（SYNC 0x6458A80F 等）、DTS-ES 扩展——本单只认核心流 SYNC 0x7FFE8001
  assert_eq(
    @moodiainfo.sniff(b"\x64\x58\xA8\x0F" + Bytes::make(60, b'\x00')),
    @moodiainfo.Container::Unknown,
  )
}

///|
test "识别·TrueHD 固定字节头（显式常量，不依赖生成器）：无扩展（零折入，存 28 F5）/ 有扩展（非零折入 A5 5A，存 2D 8B）→ Truehd；两例校验两字节不同" {
  assert_eq(@moodiainfo.sniff(cr_thd_noext), @moodiainfo.Container::Truehd)
  assert_eq(@moodiainfo.sniff(cr_thd_ext1), @moodiainfo.Container::Truehd)
  assert_eq(@moodiainfo.sniff(cr_thd_noext).label(), "TrueHD")
  // 两例存储两字节互不相同
  let s1 = (cr_thd_noext[30].to_int() << 8) | cr_thd_noext[31].to_int()
  let s2 = (cr_thd_ext1[34].to_int() << 8) | cr_thd_ext1[35].to_int()
  assert_eq(s1, 0x28F5)
  assert_eq(s2, 0x2D8B)
  assert_true(s1 != s2)
  // 固定头的内部一致性（测试侧长除互证；期望值本身来自 tools/longdiv.mbtx 手抄，不由此处生成）：
  // 无扩展：长除 major[0..24) = 0x28F5，fold BE = 0，stored BE = 0x28F5
  assert_eq(cr_crc16(cr_thd_noext, start=4, len=24), 0x28F5)
  // 有扩展：长除 major[0..28) = 0x88D1，fold BE = 0xA55A，stored BE = 0x88D1 ^ 0xA55A = 0x2D8B
  assert_eq(cr_crc16(cr_thd_ext1, start=4, len=28), 0x88D1)
  assert_eq(0x88D1 ^ 0xA55A, 0x2D8B)
}

///|
test "识别·TrueHD 正例：外层 length 高 4 位（识别不依赖）任意 / 只改外层偏移 2、3 字节（major 不变）/ 非零折入 → 仍认；MLP（BB）不认" {
  // 外层 length 高 4 位：被 & 0xFFF 掩掉
  assert_eq(
    @moodiainfo.sniff(cr_truehd(hi_nibble=0x0F)),
    @moodiainfo.Container::Truehd,
  )
  assert_eq(
    @moodiainfo.sniff(cr_truehd(hi_nibble=0x05, ext=2)),
    @moodiainfo.Container::Truehd,
  )
  // 只改外层偏移 2、3（access unit 头其余字节，ffmpeg 从偏移 4 起读 major）：major 与校验不变 → 仍认
  let o23 = Bytes::makei(cr_thd_noext.length(), fn(i) {
    if i == 2 {
      b'\xDE'
    } else if i == 3 {
      b'\xAD'
    } else {
      cr_thd_noext[i]
    }
  })
  assert_eq(@moodiainfo.sniff(o23), @moodiainfo.Container::Truehd)
  // 非零折入（夹具按 BE 写、长除算）
  assert_eq(
    @moodiainfo.sniff(cr_truehd(fold_be=0xA55A)),
    @moodiainfo.Container::Truehd,
  )
  assert_eq(
    @moodiainfo.sniff(cr_truehd(ext=1, fold_be=0x5A5A)),
    @moodiainfo.Container::Truehd,
  )
  // 有扩展 N=32 / N=60 都认
  assert_eq(@moodiainfo.sniff(cr_truehd(ext=1)), @moodiainfo.Container::Truehd)
  assert_eq(@moodiainfo.sniff(cr_truehd(ext=15)), @moodiainfo.Container::Truehd)
  // MLP（stream_type BB）本单不认
  assert_eq(
    @moodiainfo.sniff(cr_truehd(stream_type=0xBB)),
    @moodiainfo.Container::Unknown,
  )
}

///|
test "识别·TrueHD 反例：**存储两字节交换（反序）/ 折入两字节交换** / 受校验 major 字节翻转 / CRC 错 / length 装不下 N / 扩展声明超读窗 / 头不足 32 → Unknown" {
  // 固定头存储两字节交换：无扩展 F5 28 / 有扩展 8B 2D → 拒（长除值按 BE 比才对，反序不认）
  let sw1 = Bytes::makei(32, fn(i) {
    if i == 30 {
      cr_thd_noext[31]
    } else if i == 31 {
      cr_thd_noext[30]
    } else {
      cr_thd_noext[i]
    }
  })
  assert_eq(@moodiainfo.sniff(sw1), @moodiainfo.Container::Unknown)
  let sw2 = Bytes::makei(36, fn(i) {
    if i == 34 {
      cr_thd_ext1[35]
    } else if i == 35 {
      cr_thd_ext1[34]
    } else {
      cr_thd_ext1[i]
    }
  })
  assert_eq(@moodiainfo.sniff(sw2), @moodiainfo.Container::Unknown)
  // 折入两字节交换（有扩展：A5 5A → 5A A5）：存储未随之变 → 拒
  let fw = Bytes::makei(36, fn(i) {
    if i == 32 {
      cr_thd_ext1[33]
    } else if i == 33 {
      cr_thd_ext1[32]
    } else {
      cr_thd_ext1[i]
    }
  })
  assert_eq(@moodiainfo.sniff(fw), @moodiainfo.Container::Unknown)
  // 受校验 major 字节翻转（无扩展 major[10] = 偏移 14；有扩展 major[29] = 偏移 33，在 N=32 校验范围内）→ 拒
  let m1 = Bytes::makei(32, fn(i) {
    if i == 14 {
      (cr_thd_noext[14].to_int() ^ 0x01).to_byte()
    } else {
      cr_thd_noext[i]
    }
  })
  assert_eq(@moodiainfo.sniff(m1), @moodiainfo.Container::Unknown)
  assert_eq(
    @moodiainfo.sniff(cr_truehd(ext=1, mut_at=29)),
    @moodiainfo.Container::Unknown,
  )
  // CRC 错（存储高字节翻 1 位）
  let ce = Bytes::makei(32, fn(i) {
    if i == 30 {
      (cr_thd_noext[30].to_int() ^ 0x01).to_byte()
    } else {
      cr_thd_noext[i]
    }
  })
  assert_eq(@moodiainfo.sniff(ce), @moodiainfo.Container::Unknown)
  // length 装不下 N：无扩展 length_words 13（26 字节 < 32）→ 拒；有扩展 ext=1 但 length_words 16（32 字节 < 4+32）→ 拒
  assert_eq(
    @moodiainfo.sniff(cr_truehd(length_words=13)),
    @moodiainfo.Container::Unknown,
  )
  assert_eq(
    @moodiainfo.sniff(cr_truehd(ext=1, length_words=16)),
    @moodiainfo.Container::Unknown,
  )
  // 扩展声明超读窗：ext=15 → N=60，切到 36 字节 → 装不下 → 拒（缺证不强认）
  assert_eq(
    @moodiainfo.sniff(cr_truehd(ext=15)[0:36].to_owned()),
    @moodiainfo.Container::Unknown,
  )
  // sync 第 2 字节错（F8 73 6F BA）→ 拒
  let bad = Bytes::makei(32, fn(i) {
    if i == 5 {
      b'\x73'
    } else {
      cr_thd_noext[i]
    }
  })
  assert_eq(@moodiainfo.sniff(bad), @moodiainfo.Container::Unknown)
  // 头不足 32 字节（无扩展最小需求）→ 拒
  assert_eq(
    @moodiainfo.sniff(cr_thd_noext[0:31].to_owned()),
    @moodiainfo.Container::Unknown,
  )
  // stream_type 非 BA/BB → 拒
  assert_eq(
    @moodiainfo.sniff(cr_truehd(stream_type=0xBC)),
    @moodiainfo.Container::Unknown,
  )
}

///|
test "识别·相邻格式不串：MP3 / ADTS 同步字 FF Fx、AC-3 0B77、RIFF、GXF、TS、PS 原判定不变" {
  assert_eq(
    @moodiainfo.sniff(
      b"\xFF\xF1\x50\x80\x00\x1F\xFC" + Bytes::make(32, b'\x00'),
    ),
    @moodiainfo.Container::Adts,
  )
  assert_eq(
    @moodiainfo.sniff(b"\xFF\xFB\x90\x64" + Bytes::make(32, b'\x00')),
    @moodiainfo.Container::MpegAudio,
  )
  assert_eq(
    @moodiainfo.sniff(b"RIFF\x24\x00\x00\x00WAVEfmt "),
    @moodiainfo.Container::Riff("WAVE"),
  )
  assert_eq(
    @moodiainfo.sniff(b"\x00\x00\x01\xBA" + Bytes::make(32, b'\x00')),
    @moodiainfo.Container::MpegPs,
  )
  assert_eq(
    @moodiainfo.sniff(packets(3, packet=188, offset=0)),
    @moodiainfo.Container::MpegTs(false),
  )
  assert_eq(@moodiainfo.sniff(gxf_sample()), @moodiainfo.Container::Gxf)
}

///|
async test "probe·WTV：识别为 Wtv，零轨、无时长 / 码率、file_size 对；JSON kind \"wtv\" label \"WTV\"；schema 1.1" {
  let data = cr_wtv() + Bytes::make(100, b'\x00')
  let r = cr_probe(data)
  assert_eq(r.container, @moodiainfo.Container::Wtv)
  assert_eq(r.tracks.length(), 0)
  assert_eq(r.chapters.length(), 0)
  assert_eq((r.duration, r.bitrate), (None, None))
  assert_eq(r.file_size, data.length().to_int64())
  let j = r.to_json_string(indent=0)
  assert_true(j.contains("\"kind\":\"wtv\",\"label\":\"WTV\""), msg=j)
  assert_true(j.contains("\"tracks\":[]"), msg=j)
  assert_true(j.contains("\"schema_version\":\"1.6\""), msg=j)
}

///|
async test "probe·LXF / DTS / TrueHD：各自识别；LXF 零轨；DTS 一帧闭合 → 1 轨（48 kHz / 2 声道 / 20 位 / 512 采样）；TrueHD major sync 全零字段 → 1 轨（48 kHz、声道不猜）；有扩展 TrueHD 同；JSON kind 各对" {
  let rl = cr_probe(cr_lxf())
  assert_eq(rl.container, @moodiainfo.Container::Lxf)
  assert_eq(rl.tracks.length(), 0)
  assert_true(
    rl.to_json_string(indent=0).contains("\"kind\":\"lxf\",\"label\":\"LXF\""),
  )
  let rd = cr_probe(cr_dts_head())
  assert_eq(rd.container, @moodiainfo.Container::Dts)
  assert_eq(rd.tracks.length(), 1)
  assert_true(
    rd.to_json_string(indent=0).contains("\"kind\":\"dts\",\"label\":\"DTS\""),
  )
  // cr_dts_head：SFREQ 13 → 48000、AMODE 2 → 2 声道、PCMR 2 → 20 位；NBLKS 15 → 16×32 = 512 采样；一帧 1024 字节恰闭合
  // 时长 512/48000；码率 1024×8×48000/512 = 768000（整除）
  let dj = rd.to_json_string(indent=0)
  assert_true(dj.contains("\"codec\":\"dts\""), msg=dj)
  assert_true(
    dj.contains(
      "\"channels\":2,\"sample_rate\":48000,\"bit_depth\":20,\"samples\":512",
    ),
    msg=dj,
  )
  assert_true(
    dj.contains("\"duration\":{\"units\":512,\"timescale\":48000}"),
    msg=dj,
  )
  assert_true(dj.contains("\"bitrate\":768000"), msg=dj)
  assert_eq(
    (rd.duration, rd.bitrate),
    (@moodiainfo.Duration::make(units=512L, timescale=48000L), Some(768000L)),
  )
  let rt = cr_probe(cr_thd_noext)
  assert_eq(rt.container, @moodiainfo.Container::Truehd)
  assert_eq(rt.tracks.length(), 1)
  assert_true(
    rt
    .to_json_string(indent=0)
    .contains("\"kind\":\"truehd\",\"label\":\"TrueHD\""),
  )
  // 字段区全零：采样率码 0 → 48000；13 位声道掩码 0 → 不猜
  let tj = rt.to_json_string(indent=0)
  assert_true(tj.contains("\"codec\":\"truehd\""), msg=tj)
  assert_true(
    tj.contains("\"sample_rate\":48000,\"channels\":null") ||
    tj.contains("\"channels\":null,\"sample_rate\":48000"),
    msg=tj,
  )
  let rte = cr_probe(cr_thd_ext1)
  assert_eq(rte.container, @moodiainfo.Container::Truehd)
  assert_eq((rte.tracks.length(), rte.duration, rte.bitrate), (1, None, None))
  assert_eq(rte.file_size, cr_thd_ext1.length().to_int64())
}

///|
test "识别·短读与大小端：WTV root_size LE 读法（BE 写法会得到超大值 → 拒）；LXF version LE（BE 写 0x01000000 → version 16777216 拒）" {
  // root_size 用 BE 写 1（00 00 00 01）→ LE 读成 16777216 > 4096 → Unknown
  let le = cr_wtv(root_size=1)
  let be = Bytes::makei(64, fn(i) {
    if i == 0x33 {
      b'\x01'
    } else if i >= 0x30 && i <= 0x32 {
      b'\x00'
    } else {
      le[i]
    }
  })
  assert_eq(@moodiainfo.sniff(be), @moodiainfo.Container::Unknown)
  // LXF version 用 BE 写 1（00 00 00 01）→ LE 读成 16777216 > 1 → Unknown
  let ll = cr_lxf(version=1, header_size=72)
  let lb = Bytes::makei(72, fn(i) {
    if i == 11 {
      b'\x01'
    } else if i >= 8 && i <= 10 {
      b'\x00'
    } else {
      ll[i]
    }
  })
  assert_eq(@moodiainfo.sniff(lb), @moodiainfo.Container::Unknown)
}

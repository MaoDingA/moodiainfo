///|
/// 造 `count` 个定长包：每包 `packet` 字节，从包首偏移 `offset` 处是 0x47，其余是 0。
fn packets(count : Int32, packet~ : Int32, offset~ : Int32) -> Bytes {
  Bytes::makei(count * packet, fn(i) {
    if (i - offset) % packet == 0 {
      b"\x47"[0]
    } else {
      b"\x00"[0]
    }
  })
}

///|
test "ftyp：MP4 的主品牌和兼容品牌" {
  let head = b"\x00\x00\x00\x20ftypisom\x00\x00\x02\x00isomiso2avc1mp41"
  assert_eq(
    @moodiainfo.sniff(head),
    @moodiainfo.Isobmff(["isom", "isom", "iso2", "avc1", "mp41"]),
  )
  assert_eq(@moodiainfo.sniff(head).label(), "MP4")
}

///|
test "ftyp：按品牌分出 QuickTime、HEIC、AVIF、M4A、M4V、3GP" {
  let cases = [
    (b"qt  ", "QuickTime"),
    (b"isom", "MP4"),
    (b"heic", "HEIF"),
    (b"mif1", "HEIF"),
    (b"avif", "AVIF"),
    (b"M4A ", "M4A"),
    (b"M4V ", "M4V"),
    (b"3gp6", "3GP"),
    (b"jp2 ", "JPEG 2000"),
  ]
  for case in cases {
    let (brand, expected) = case
    let head = b"\x00\x00\x00\x14ftyp" + brand + b"\x00\x00\x00\x00"
    assert_eq(@moodiainfo.sniff(head).label(), expected)
  }
}

///|
test "ftyp：兼容品牌里有 qt 时算 QuickTime" {
  // 盒长 28 字节，qt  在盒里
  let head = b"\x00\x00\x00\x1Cftypmp42\x00\x00\x00\x00mp42isomqt  "
  assert_eq(@moodiainfo.sniff(head).label(), "QuickTime")
  // 盒长只有 24 字节时，qt  在盒外，不读
  let outside = b"\x00\x00\x00\x18ftypmp42\x00\x00\x00\x00mp42isomqt  "
  assert_eq(@moodiainfo.sniff(outside).label(), "MP4")
}

///|
test "ftyp：盒长度超出数据时，只读已有的字节" {
  // 声明 0x100 字节，实际只有 24 字节
  let head = b"\x00\x00\x01\x00ftypisom\x00\x00\x02\x00isomiso2"
  assert_eq(
    @moodiainfo.sniff(head),
    @moodiainfo.Isobmff(["isom", "isom", "iso2"]),
  )
}

///|
test "没有 ftyp 盒的早期 QuickTime 文件" {
  for box_type in [b"moov", b"mdat", b"wide", b"free", b"skip"] {
    let head = b"\x00\x00\x00\x08" + box_type
    assert_eq(@moodiainfo.sniff(head), @moodiainfo.Isobmff([]))
    assert_eq(@moodiainfo.sniff(head).label(), "QuickTime")
  }
}

///|
test "Matroska 和 WebM：读 EBML 头里的 DocType" {
  let mkv = b"\x1A\x45\xDF\xA3\x8E\x42\x86\x81\x01\x42\x82\x88matroska"
  let webm = b"\x1A\x45\xDF\xA3\x8A\x42\x86\x81\x01\x42\x82\x84webm"
  assert_eq(@moodiainfo.sniff(mkv), @moodiainfo.Matroska("matroska"))
  assert_eq(@moodiainfo.sniff(mkv).label(), "Matroska")
  assert_eq(@moodiainfo.sniff(webm), @moodiainfo.Matroska("webm"))
  assert_eq(@moodiainfo.sniff(webm).label(), "WebM")
}

///|
test "EBML：头里没有 DocType 时返回空字符串" {
  // 头里只有 EBMLVersion，没有 DocType
  let head = b"\x1A\x45\xDF\xA3\x84\x42\x86\x81\x01"
  assert_eq(@moodiainfo.sniff(head), @moodiainfo.Matroska(""))
  assert_eq(@moodiainfo.sniff(head).label(), "EBML")
}

///|
test "RIFF：AVI、WAV，以及 RF64 和 RIFX" {
  let cases = [
    (b"RIFF\x00\x00\x00\x00AVI ", @moodiainfo.Riff("AVI "), "AVI"),
    (b"RIFF\x00\x00\x00\x00WAVE", @moodiainfo.Riff("WAVE"), "WAV"),
    (b"RF64\x00\x00\x00\x00WAVE", @moodiainfo.Riff("WAVE"), "WAV"),
    (b"RIFX\x00\x00\x00\x00AVI ", @moodiainfo.Riff("AVI "), "AVI"),
    // 其它窗体类型照原样返回
    (b"RIFF\x00\x00\x00\x00ACON", @moodiainfo.Riff("ACON"), "ACON"),
  ]
  for case in cases {
    let (head, container, label) = case
    assert_eq(@moodiainfo.sniff(head), container)
    assert_eq(@moodiainfo.sniff(head).label(), label)
  }
}

///|
test "只有魔数的容器" {
  let cases = [
    (b"OggS\x00\x02", @moodiainfo.Ogg, "Ogg"),
    (b"fLaC", @moodiainfo.Flac, "FLAC"),
    (b"ID3\x04\x00", @moodiainfo.MpegAudio, "MP3"),
    (b"FLV\x01", @moodiainfo.Flv, "FLV"),
    (b"caff", @moodiainfo.Caff, "CAF"),
    (b".RMF", @moodiainfo.RealMedia, "RealMedia"),
    (b"DKIF\x00\x00", @moodiainfo.Ivf, "IVF"),
    (b"\x00\x00\x01\xBA", @moodiainfo.MpegPs, "MPEG-PS"),
    (
      b"\x06\x0E\x2B\x34\x02\x05\x01\x01\x0D\x01\x02\x01\x01\x09",
      @moodiainfo.Mxf,
      "MXF",
    ),
    (
      b"\x30\x26\xB2\x75\x8E\x66\xCF\x11\xA6\xD9\x00\xAA\x00\x62\xCE\x6C",
      @moodiainfo.Asf,
      "ASF",
    ),
    (b"FORM\x00\x00\x00\x00AIFF", @moodiainfo.Aiff, "AIFF"),
    (b"FORM\x00\x00\x00\x00AIFC", @moodiainfo.Aiff, "AIFF"),
    (b"SDPX", @moodiainfo.Dpx, "DPX"),
    (b"XPDS", @moodiainfo.Dpx, "DPX"),
  ]
  for case in cases {
    let (head, container, label) = case
    assert_eq(@moodiainfo.sniff(head), container)
    assert_eq(@moodiainfo.sniff(head).label(), label)
  }
}

///|
test "裸音频流：同步字后面区分 ADTS 和 MPEG 音频帧" {
  // 0xFFF1：layer 位是 00，是 AAC 的 ADTS 流
  assert_eq(@moodiainfo.sniff(b"\xFF\xF1\x50\x80"), @moodiainfo.Adts)
  assert_eq(@moodiainfo.sniff(b"\xFF\xF1\x50\x80").label(), "ADTS")
  // 0xFFFB：layer 位是 01，是 MP3 帧
  assert_eq(@moodiainfo.sniff(b"\xFF\xFB\x90\x64"), @moodiainfo.MpegAudio)
}

///|
test "传输流：每 188 字节一个 0x47 是 TS，每 192 字节一个（前面多 4 字节）是 M2TS" {
  let ts = packets(3, packet=188, offset=0)
  let m2ts = packets(3, packet=192, offset=4)
  assert_eq(@moodiainfo.sniff(ts), @moodiainfo.MpegTs(false))
  assert_eq(@moodiainfo.sniff(ts).label(), "MPEG-TS")
  assert_eq(@moodiainfo.sniff(m2ts), @moodiainfo.MpegTs(true))
  assert_eq(@moodiainfo.sniff(m2ts).label(), "M2TS")
}

///|
test "传输流：同步字节对不上就不算" {
  // 第二个包的同步字节坏了
  let broken = Bytes::makei(188 * 3, fn(i) {
    if i == 188 {
      b"\x00"[0]
    } else if i % 188 == 0 {
      b"\x47"[0]
    } else {
      b"\x00"[0]
    }
  })
  assert_eq(@moodiainfo.sniff(broken), @moodiainfo.Unknown)
}

///|
test "认不出的数据" {
  let heads = [b"", b"\x00\x00\x00\x00", b"\x00", b"%PDF-1.7", b"\x89PNG"]
  for head in heads {
    assert_eq(@moodiainfo.sniff(head), @moodiainfo.Unknown)
    assert_eq(@moodiainfo.sniff(head).label(), "Unknown")
  }
}

///|
test "截断的文件头不会越界" {
  let samples = [
    b"\x00\x00\x00\x20ftypisom\x00\x00\x02\x00isomiso2avc1mp41",
    b"\x1A\x45\xDF\xA3\x8E\x42\x86\x81\x01\x42\x82\x88matroska",
    b"RIFF\x00\x00\x00\x00AVI ",
    b"\x06\x0E\x2B\x34\x02\x05\x01\x01\x0D\x01\x02\x01\x01\x09",
    packets(3, packet=188, offset=0),
    packets(3, packet=192, offset=4),
    b"FORM\x00\x00\x00\x00AIFF",
  ]
  for sample in samples {
    for length = 0; length <= sample.length(); length = length + 1 {
      let prefix = sample.clamped_view(end=length)
      ignore(@moodiainfo.sniff(prefix))
    }
  }
}

///|
/// 手排位域：按 (值, 位宽) 从高位到低位拼成字节，末尾补零到字节边界。AC-3 / E-AC-3 帧头都用它排。
fn ac3t_bits(fields : Array[(Int32, Int32)]) -> Bytes {
  // 逐位写（不用 Int64 累加：超过 64 位的头会把同步字移丢）
  let bits : Array[Int32] = []
  for f in fields {
    for i = 0; i < f.1; i = i + 1 {
      bits.push((f.0 >> (f.1 - 1 - i)) & 1)
    }
  }
  let n = (bits.length() + 7) / 8
  Bytes::makei(n, fn(i) {
    let mut v = 0
    for k in 0..<8 {
      // 每位都先左移再或：末字节补零也要占位（只跳过或、不移位会把末字节右对齐）
      v = v << 1
      let idx = i * 8 + k
      if idx < bits.length() {
        v = v | bits[idx]
      }
    }
    v.to_byte()
  })
}

///|
/// 手排 AC-3 同步帧头（ATSC A/52 Annex A 布局；原文未核，标「依据未核」）：同步字 0x0B77、CRC1 = 0、fscod、frmsizecod、
/// bsid、bsmod = 0、acmod、acmod 为 111 时跟 cmixlev = 0 与 surmixlev = 0、lfeon、dialnorm = 0。
fn ac3t_header(
  fscod~ : Int32,
  code~ : Int32,
  bsid~ : Int32 = 8,
  acmod~ : Int32 = 7,
  lfe~ : Bool = true,
) -> Bytes {
  let fields : Array[(Int32, Int32)] = [
    (0x0B77, 16),
    (0, 16),
    (fscod, 2),
    (code, 6),
    (bsid, 5),
    (0, 3),
    (acmod, 3),
  ]
  if (acmod & 1) == 1 && acmod != 1 {
    fields.push((0, 2))
  }
  if (acmod & 4) != 0 {
    fields.push((0, 2))
  }
  if acmod == 2 {
    fields.push((0, 2))
  }
  fields.push((if lfe { 1 } else { 0 }, 1))
  fields.push((0, 5))
  ac3t_bits(fields)
}

///|
/// 手排 E-AC-3 子流头（ETSI TS 102 366 V1.4.1 E.1.2.2）：同步字、strmtyp、substreamid、frmsiz（11 位）、fscod、numblkscod（无条件）、
/// acmod、lfeon、bsid、dialnorm = 0、compre = 0、（acmod = 0）dialnorm2 = 0·compr2e = 0、（依赖子流）chanmape = 0。
fn ac3t_sub(
  strmtyp~ : Int32 = 0,
  substreamid~ : Int32 = 0,
  frmsiz~ : Int32 = 255,
  fscod~ : Int32 = 0,
  numblkscod~ : Int32 = 3,
  acmod~ : Int32 = 2,
  lfe~ : Bool = false,
  bsid~ : Int32 = 16,
) -> Bytes {
  let fields : Array[(Int32, Int32)] = [
    (0x0B77, 16),
    (strmtyp, 2),
    (substreamid, 3),
    (frmsiz, 11),
    (fscod, 2),
    (numblkscod, 2),
    (acmod, 3),
  ]
  if acmod == 0 {
    fields.push((0, 5))
    fields.push((0, 1))
  }
  if strmtyp == 1 {
    fields.push((0, 1))
  }
  fields.push((if lfe { 1 } else { 0 }, 1))
  fields.push((bsid, 5))
  fields.push((0, 5))
  fields.push((0, 1))
  ac3t_bits(fields)
}

///|
/// 头后面补零到 `len` 字节，凑成一帧 / 一段。
fn ac3t_pad(head : Bytes, len~ : Int32) -> Bytes {
  head + Bytes::make(len - head.length(), b'\x00')
}

///|
test "AC-3 裸流嗅探：同步字 + fscod / frmsizecod / bsid ≤ 8 合法、第二帧同步字对上 → Ac3；label 与 JSON kind" {
  // 手算帧长（表 4.13，码率档 = 码 ÷ 2：第 8 档 128 kbps、第 0 档 32 kbps、第 18 档 640 kbps）：
  // 48 kHz 码 16 → 2 × 128 = 256 字 → 512 字节；44.1 kHz 码 0 → 69 字 → 138、码 1 → 70 字 → 140；32 kHz 码 37 → 3840 字节
  let f48 = ac3t_pad(ac3t_header(fscod=0, code=16), len=512)
  assert_eq(@moodiainfo.sniff(f48 + f48), @moodiainfo.Ac3)
  assert_eq(@moodiainfo.sniff(f48 + f48).label(), "AC-3")
  assert_eq(
    @moodiainfo.Ac3.to_json().stringify(),
    "{\"kind\":\"ac3\",\"label\":\"AC-3\"}",
  )
  let f441a = ac3t_pad(ac3t_header(fscod=1, code=0), len=138)
  let f441b = ac3t_pad(ac3t_header(fscod=1, code=1), len=140)
  assert_eq(@moodiainfo.sniff(f441a + f441b), @moodiainfo.Ac3)
  // 44.1 kHz 448 kbps 码 30 / 31 = 975 / 976 字 → 1950 / 1952 字节（表 4.13）
  let f30 = ac3t_pad(ac3t_header(fscod=1, code=30), len=1950)
  let f31 = ac3t_pad(ac3t_header(fscod=1, code=31), len=1952)
  assert_eq(@moodiainfo.sniff(f30 + f31), @moodiainfo.Ac3)
  let f32 = ac3t_pad(
    ac3t_header(fscod=2, code=37, acmod=1, lfe=false),
    len=3840,
  )
  assert_eq(@moodiainfo.sniff(f32 + f32), @moodiainfo.Ac3)
  // 只给第一帧头（第二帧不在视野内）：按帧头结构判；bsid 0 / 6 / 8 都是 AC-3（4.4.2.1：≤ 8 都解码）
  assert_eq(@moodiainfo.sniff(ac3t_header(fscod=0, code=16)), @moodiainfo.Ac3)
  assert_eq(@moodiainfo.sniff(ac3t_header(fscod=0, code=8)), @moodiainfo.Ac3)
  assert_eq(
    @moodiainfo.sniff(ac3t_header(fscod=0, code=16, bsid=0)),
    @moodiainfo.Ac3,
  )
  assert_eq(
    @moodiainfo.sniff(ac3t_header(fscod=0, code=16, bsid=6)),
    @moodiainfo.Ac3,
  )
  // 第二帧只露同步字 / 前 5 字节：没露出坏头，接受
  assert_eq(
    @moodiainfo.sniff(f48 + f48.clamped_view(end=2).to_owned()),
    @moodiainfo.Ac3,
  )
  assert_eq(
    @moodiainfo.sniff(f48 + f48.clamped_view(end=5).to_owned()),
    @moodiainfo.Ac3,
  )
}

///|
test "E-AC-3 裸流嗅探：真布局（E.1.2.2，独立 0B 77 00 FF 34 80 00）、独立子流打头、子流末仍是同步字 → Eac3；bsid 11–16；label 与 JSON kind" {
  // 手排：00 FF → frmsiz 255 → 512 字节；34 = fscod 00、numblkscod 11、acmod 010、lfeon 0；80 = bsid 10000、dialnorm 高 3 位；00 = dialnorm 低 2 位、compre 0
  let v = b"\x0B\x77\x00\xFF\x34\x80\x00\x00"
  assert_eq(ac3t_pad(ac3t_sub(frmsiz=255), len=8), v)
  assert_eq(@moodiainfo.sniff(v), @moodiainfo.Eac3)
  let s = ac3t_pad(ac3t_sub(frmsiz=255), len=512)
  assert_eq(@moodiainfo.sniff(s + s), @moodiainfo.Eac3)
  assert_eq(@moodiainfo.sniff(s + s).label(), "E-AC-3")
  assert_eq(
    @moodiainfo.Eac3.to_json().stringify(),
    "{\"kind\":\"e_ac3\",\"label\":\"E-AC-3\"}",
  )
  let s441 = ac3t_pad(ac3t_sub(frmsiz=99, fscod=1), len=200)
  assert_eq(@moodiainfo.sniff(s441 + s441), @moodiainfo.Eac3)
  // 1 块 / 2 块（numblkscod 00 / 01）：byte4 = 04 / 14
  assert_eq(
    @moodiainfo.sniff(ac3t_pad(ac3t_sub(numblkscod=0), len=8)),
    @moodiainfo.Eac3,
  )
  assert_eq(
    @moodiainfo.sniff(ac3t_pad(ac3t_sub(numblkscod=1), len=8)),
    @moodiainfo.Eac3,
  )
  // bsid 11（向后兼容版本）也认
  assert_eq(
    @moodiainfo.sniff(ac3t_pad(ac3t_sub(bsid=11), len=8)),
    @moodiainfo.Eac3,
  )
  // 子流末只露同步字 / 前 5 字节：接受；7 字节头按设计不认（嗅探至少看 8 字节）
  assert_eq(
    @moodiainfo.sniff(s + s.clamped_view(end=2).to_owned()),
    @moodiainfo.Eac3,
  )
  assert_eq(
    @moodiainfo.sniff(s + s.clamped_view(end=5).to_owned()),
    @moodiainfo.Eac3,
  )
  assert_eq(@moodiainfo.sniff(ac3t_sub(frmsiz=127)), @moodiainfo.Unknown)
}

///|
test "AC-3 反例（每个都够 16 字节以上、单因素变异）：fscod 保留 / frmsizecod 保留 / bsid 9、10、11、16 / 第二帧明确坏头 / 不足 8 字节 → Unknown" {
  let f48 = ac3t_pad(ac3t_header(fscod=0, code=16), len=512)
  // fscod = 3 保留
  assert_eq(
    @moodiainfo.sniff(ac3t_pad(ac3t_header(fscod=3, code=16), len=512) + f48),
    @moodiainfo.Unknown,
  )
  // frmsizecod 38 / 63 保留
  assert_eq(
    @moodiainfo.sniff(ac3t_pad(ac3t_header(fscod=0, code=38), len=512) + f48),
    @moodiainfo.Unknown,
  )
  assert_eq(
    @moodiainfo.sniff(ac3t_pad(ac3t_header(fscod=0, code=63), len=512) + f48),
    @moodiainfo.Unknown,
  )
  // bsid：9 / 10（AC-3 侧 > 8 静音、E-AC-3 侧 9 / 10 静音）、11 / 16（不是 AC-3）、17 / 31 → Unknown（都补成两帧，排除长度门槛）
  assert_eq(
    @moodiainfo.sniff(
      ac3t_pad(ac3t_header(fscod=0, code=16, bsid=9), len=512) + f48,
    ),
    @moodiainfo.Unknown,
  )
  assert_eq(
    @moodiainfo.sniff(
      ac3t_pad(ac3t_header(fscod=0, code=16, bsid=10), len=512) + f48,
    ),
    @moodiainfo.Unknown,
  )
  assert_eq(
    @moodiainfo.sniff(
      ac3t_pad(ac3t_header(fscod=0, code=16, bsid=11), len=512) + f48,
    ),
    @moodiainfo.Unknown,
  )
  assert_eq(
    @moodiainfo.sniff(
      ac3t_pad(ac3t_header(fscod=0, code=16, bsid=16), len=512) + f48,
    ),
    @moodiainfo.Unknown,
  )
  assert_eq(
    @moodiainfo.sniff(
      ac3t_pad(ac3t_header(fscod=0, code=16, bsid=17), len=512) + f48,
    ),
    @moodiainfo.Unknown,
  )
  assert_eq(
    @moodiainfo.sniff(
      ac3t_pad(ac3t_header(fscod=0, code=16, bsid=31), len=512) + f48,
    ),
    @moodiainfo.Unknown,
  )
  // 第二帧该起同步字的地方不是同步字（数据够看到那里）→ 不认
  assert_eq(
    @moodiainfo.sniff(f48 + Bytes::make(512, b'\x00')),
    @moodiainfo.Unknown,
  )
  // 第二帧同步字在但头坏：fscod 变了 / frmsizecod 保留
  assert_eq(
    @moodiainfo.sniff(f48 + ac3t_pad(ac3t_header(fscod=1, code=0), len=138)),
    @moodiainfo.Unknown,
  )
  assert_eq(
    @moodiainfo.sniff(f48 + ac3t_pad(ac3t_header(fscod=0, code=38), len=512)),
    @moodiainfo.Unknown,
  )
  // 不足 8 字节
  assert_eq(
    @moodiainfo.sniff(ac3t_header(fscod=0, code=16).clamped_view(end=7)),
    @moodiainfo.Unknown,
  )
}

///|
test "E-AC-3 反例（够字节、单因素）：依赖子流打头 / 独立子流 substreamid ≠ 0 / strmtyp 2（AC-3 转来）与 3 / fscod 11 保留 / 子流末明确不是同步字 / bsid 9、10、17 → Unknown" {
  let s = ac3t_pad(ac3t_sub(frmsiz=255), len=512)
  assert_eq(
    @moodiainfo.sniff(ac3t_pad(ac3t_sub(strmtyp=1), len=512) + s),
    @moodiainfo.Unknown,
  )
  assert_eq(
    @moodiainfo.sniff(ac3t_pad(ac3t_sub(substreamid=1), len=512) + s),
    @moodiainfo.Unknown,
  )
  assert_eq(
    @moodiainfo.sniff(ac3t_pad(ac3t_sub(strmtyp=2), len=512) + s),
    @moodiainfo.Unknown,
  )
  assert_eq(
    @moodiainfo.sniff(ac3t_pad(ac3t_sub(strmtyp=3), len=512) + s),
    @moodiainfo.Unknown,
  )
  assert_eq(
    @moodiainfo.sniff(ac3t_pad(ac3t_sub(fscod=3), len=512) + s),
    @moodiainfo.Unknown,
  )
  assert_eq(
    @moodiainfo.sniff(ac3t_pad(ac3t_sub(bsid=9), len=512) + s),
    @moodiainfo.Unknown,
  )
  assert_eq(
    @moodiainfo.sniff(ac3t_pad(ac3t_sub(bsid=10), len=512) + s),
    @moodiainfo.Unknown,
  )
  assert_eq(
    @moodiainfo.sniff(ac3t_pad(ac3t_sub(bsid=17), len=512) + s),
    @moodiainfo.Unknown,
  )
  assert_eq(
    @moodiainfo.sniff(ac3t_pad(ac3t_sub(frmsiz=0), len=512) + s),
    @moodiainfo.Unknown,
  )
  // 子流末（偏移 512）该是下一子流或下一帧的同步字，却是 0
  assert_eq(
    @moodiainfo.sniff(s + Bytes::make(16, b'\x00')),
    @moodiainfo.Unknown,
  )
  // 子流末同步字在但头坏：fscod 变了（给够 8 字节）
  assert_eq(
    @moodiainfo.sniff(s + ac3t_pad(ac3t_sub(frmsiz=255, fscod=1), len=512)),
    @moodiainfo.Unknown,
  )
}

///|
test "AC-3 / E-AC-3 与 ADTS、MPEG 音频、ID3、随机头交叉否定；前缀截断不越界" {
  let not_ac3 = [
    b"\xFF\xF1\x50\x80\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00", b"\xFF\xFB\x90\x64\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00",
    b"ID3\x04\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00",
    // 同步字 + fscod 00 / 码 0 / bsid 01001 = 9（byte5 = 0x48）：两边都静音的 bsid → Unknown
    //（ac3_2 这里放的是 0B 77 00 00 00 00 …，按 4.4.2.1 bsid 0 是合法 AC-3 版本、不再是反例，换掉）
     b"\x0B\x77\x00\x00\x00\x48\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00", b"\x0B\x78\x00\x00\x10\x40\xE1\x00\x00\x00\x00\x00\x00\x00\x00",
    b"\x0B\x77",
  ]
  for head in not_ac3 {
    let got = @moodiainfo.sniff(head)
    assert_false(got == @moodiainfo.Ac3)
    assert_false(got == @moodiainfo.Eac3)
  }
  let sample = ac3t_pad(ac3t_header(fscod=0, code=16), len=512) +
    ac3t_pad(ac3t_sub(frmsiz=255), len=512)
  for length = 0; length <= sample.length(); length = length + 1 {
    ignore(@moodiainfo.sniff(sample.clamped_view(end=length)))
  }
}

///|
test "公开 sniff 在帧边界遇到 ID3v1 尾标（256 字节单帧 + 128 字节尾标 = 384，全落头窗）：尾标齐且到文件末 → 认容器；截断 TAG / 垃圾 / TAG 后还有字节 → Unknown；只认容器、不凭 3 字节报标签" {
  let tag = b"TAG" + Bytes::make(125, b'\x00')
  let f256 = ac3t_pad(ac3t_header(fscod=0, code=8), len=256)
  let s256 = ac3t_pad(ac3t_sub(frmsiz=127), len=256)
  assert_eq(@moodiainfo.sniff(f256 + tag), @moodiainfo.Ac3)
  assert_eq(@moodiainfo.sniff(s256 + tag), @moodiainfo.Eac3)
  assert_eq(@moodiainfo.sniff(f256 + tag).label(), "AC-3")
  assert_eq(@moodiainfo.sniff(s256 + tag).label(), "E-AC-3")
  // 截断 TAG / 只有 TAG 三个字节 / 垃圾 / TAG 后还有字节 → Unknown
  assert_eq(
    @moodiainfo.sniff(f256 + tag.clamped_view(end=100).to_owned()),
    @moodiainfo.Unknown,
  )
  assert_eq(@moodiainfo.sniff(f256 + b"TAG"), @moodiainfo.Unknown)
  assert_eq(
    @moodiainfo.sniff(f256 + Bytes::make(128, b'\x00')),
    @moodiainfo.Unknown,
  )
  assert_eq(
    @moodiainfo.sniff(s256 + tag + Bytes::make(1, b'\x00')),
    @moodiainfo.Unknown,
  )
  // 前缀截断不越界
  let sample = f256 + tag
  for length = 0; length <= sample.length(); length = length + 1 {
    ignore(@moodiainfo.sniff(sample.clamped_view(end=length)))
  }
}

///|
/// Y4M（YUV4MPEG2，mjpegtools yuv4mpeg(5)）正例与反例。头行 = `YUV4MPEG2` + 若干「空格 + 单字符标签 + 不含空白的值」+ 单个 `\n`；
/// W / H 必填且 > 0；帧行 = `FRAME` + 同样的字段 + `\n`。
test "Y4M：YUV4MPEG2 头行（W/H 必填）+ FRAME 行 → Y4m；只有头行的空流也认；label 与 JSON kind" {
  let hdr = b"YUV4MPEG2 W176 H144 F25:1 Ip A1:1 C420jpeg\n"
  let frame = b"FRAME\n" + Bytes::make(64, b'\x80')
  assert_eq(@moodiainfo.sniff(hdr + frame), @moodiainfo.Y4m)
  assert_eq(@moodiainfo.sniff(hdr + frame).label(), "Y4M")
  assert_eq(
    @moodiainfo.Y4m.to_json().stringify(),
    "{\"kind\":\"y4m\",\"label\":\"Y4M\"}",
  )
  // 只有头行（W/H 齐）→ 空流，认
  assert_eq(@moodiainfo.sniff(b"YUV4MPEG2 W176 H144\n"), @moodiainfo.Y4m)
  // 帧行带字段（I 标签三字符）；头行最短 W/H
  assert_eq(
    @moodiainfo.sniff(
      b"YUV4MPEG2 W2 H2 F30:1\nFRAME Itb\n" + Bytes::make(8, b'\x00'),
    ),
    @moodiainfo.Y4m,
  )
  // 头行后文件末尾紧跟 FRAME 的前几个字节（不足一行）也认：只认容器
  assert_eq(@moodiainfo.sniff(b"YUV4MPEG2 W2 H2\nFRAM"), @moodiainfo.Y4m)
}

///|
test "Y4M 反例（单因素）：同前缀文本无 W/H / 头行截断无 \n / 头行超 256 / 值含非可见 ASCII / 空字段（空格接 \n、双空格）/ W 或 H 为 0 或非数字 / 头行后不是 FRAME → Unknown" {
  // 同前缀文本：没有 W/H，像说明文字
  assert_eq(
    @moodiainfo.sniff(b"YUV4MPEG2 is a stream format\nFRAME\n"),
    @moodiainfo.Unknown,
  )
  // 头行截断：没有 \n
  assert_eq(@moodiainfo.sniff(b"YUV4MPEG2 W176 H144"), @moodiainfo.Unknown)
  // 头行超 256 字节才结束 → 不认（有界）
  let long = b"YUV4MPEG2 W176 H144 X" + Bytes::make(300, b'a') + b"\nFRAME\n"
  assert_eq(@moodiainfo.sniff(long), @moodiainfo.Unknown)
  // 值里有非可见 ASCII（0x7F / 制表符）
  assert_eq(
    @moodiainfo.sniff(b"YUV4MPEG2 W176 H144 X\x7F\nFRAME\n"),
    @moodiainfo.Unknown,
  )
  assert_eq(
    @moodiainfo.sniff(b"YUV4MPEG2 W176 H144\t\nFRAME\n"),
    @moodiainfo.Unknown,
  )
  // 空字段：空格后直接 \n、双空格
  assert_eq(
    @moodiainfo.sniff(b"YUV4MPEG2 W176 H144 \nFRAME\n"),
    @moodiainfo.Unknown,
  )
  assert_eq(
    @moodiainfo.sniff(b"YUV4MPEG2  W176 H144\nFRAME\n"),
    @moodiainfo.Unknown,
  )
  // W / H 为 0 或非数字
  assert_eq(
    @moodiainfo.sniff(b"YUV4MPEG2 W0 H144\nFRAME\n"),
    @moodiainfo.Unknown,
  )
  assert_eq(
    @moodiainfo.sniff(b"YUV4MPEG2 W176 H0\nFRAME\n"),
    @moodiainfo.Unknown,
  )
  assert_eq(
    @moodiainfo.sniff(b"YUV4MPEG2 Wabc H144\nFRAME\n"),
    @moodiainfo.Unknown,
  )
  assert_eq(
    @moodiainfo.sniff(b"YUV4MPEG2 W176 H14x\nFRAME\n"),
    @moodiainfo.Unknown,
  )
  assert_eq(
    @moodiainfo.sniff(b"YUV4MPEG2 W H144\nFRAME\n"),
    @moodiainfo.Unknown,
  )
  // 头行后不是 FRAME（别的行 / FRAMES 变体）
  assert_eq(@moodiainfo.sniff(b"YUV4MPEG2 W2 H2\nHELLO\n"), @moodiainfo.Unknown)
  assert_eq(
    @moodiainfo.sniff(b"YUV4MPEG2 W2 H2\nFRAMES\n"),
    @moodiainfo.Unknown,
  )
  // 魔数少了字符 / 第 10 字节既不是空格也不是 \n
  assert_eq(
    @moodiainfo.sniff(b"YUV4MPEG W176 H144\nFRAME\n"),
    @moodiainfo.Unknown,
  )
  assert_eq(
    @moodiainfo.sniff(b"YUV4MPEG2XW176 H144\nFRAME\n"),
    @moodiainfo.Unknown,
  )
}

///|
async fn y4m_probe(data : Bytes) -> @moodiainfo.Report {
  @moodiainfo.probe(@moodiainfo.memory_reader(data))
}

///|
/// y4mwire1 同步（旧期望「不出轨」→ 新「一条视频轨」）：旧依据 = 接线前 probe 的 Y4M 落 `_` 兜底（原底实跑
/// 验证记录/10_base_y4m_header_test.txt / 11_base_sniff_test.txt：32/32 过、0 轨）；新依据 = 流头 W176 H144 F25:1 Ip
/// C420jpeg + 完整固定首帧行 FRAME\n → 宽高 176×144、帧率 25/1、逐行、4:2:0（y4m_wire_test 同口径）。断言只增不删。
async test "Y4M 经 memory_reader → probe → JSON：容器 kind y4m / label Y4M，一条视频轨（176×144、25/1、逐行、4:2:0），恰一帧完整 → 时长 1/25 s、码率按文件字节，file_size 是全长" {
  let data = b"YUV4MPEG2 W176 H144 F25:1 Ip A1:1 C420jpeg\nFRAME\n" +
    Bytes::make(38016, b'\x80')
  let report = y4m_probe(data)
  assert_eq(report.container, @moodiainfo.Y4m)
  assert_eq(report.container.label(), "Y4M")
  assert_eq(report.tracks.length(), 1)
  // 帧字节数 38016（176×144×1.5），恰一个完整帧到文件尾：时长 = 1 帧 ÷ 25 = 1/25 s；码率 = 文件字节 × 8 ÷ 时长
  assert_eq(report.duration, @moodiainfo.Duration::make(units=1, timescale=25))
  assert_eq(report.bitrate, Some(data.length().to_int64() * 8L * 25L))
  match report.tracks[0] {
    Video(v) => {
      assert_eq((v.width, v.height), (176, 144))
      assert_eq(v.frame_rate, @moodiainfo.Rational::make(num=25, den=1))
      assert_eq(v.interlaced, Some(false))
      assert_eq(v.chroma_subsampling, Some(@moodiainfo.ChromaFormat::Yuv420))
      assert_eq((v.bit_depth, v.codec), (None, Some("rawvideo")))
    }
    _ => fail("expected video")
  }
  // 头行 43 字节（9 + 5 + 5 + 6 + 3 + 5 + 9 + \n）+ 帧行 6 + 38016 = 38065（初版我把头行数成 35，改正）
  assert_eq(data.length(), 38065)
  assert_eq(report.file_size, 38065L)
  assert_eq(report.to_json().stringify().contains("\"kind\":\"y4m\""), true)
}

///|
async test "Y4M 同前缀文本经 probe：仍是 Unknown，不出轨；前缀截断逐字节不越界" {
  let report = y4m_probe(b"YUV4MPEG2 is a stream format\nFRAME\n")
  assert_eq(report.container, @moodiainfo.Unknown)
  assert_eq(report.tracks.length(), 0)
  // 前缀契约（不再只 ignore）：头行 22 字节含 \n，凑齐前 22 个截点全部 Unknown；凑齐后（空流 / FRAME 可见前缀 / 帧行 / 帧数据）全部 Y4m
  y4m_prefix_contract(
    b"YUV4MPEG2 W176 H144\n",
    b"FRAME\n" + Bytes::make(32, b'\x00'),
    tail_ok=true,
  )
}

///|
/// Y4M 前缀契约：头行（含结尾 \n）凑齐前每个截点都必须 Unknown；刚凑齐（空流）是 Y4m；
/// 之后每个截点——tail 以 FRAME 行打头 → Y4m，否则 Unknown（首帧行分隔符的细分用例另测）。
fn y4m_prefix_contract(
  header : Bytes,
  tail : Bytes,
  tail_ok~ : Bool,
) -> Unit raise {
  let h = header.length()
  let sample = header + tail
  for length = 0; length < h; length = length + 1 {
    assert_eq(
      @moodiainfo.sniff(sample.clamped_view(end=length)),
      @moodiainfo.Unknown,
    )
  }
  assert_eq(@moodiainfo.sniff(sample.clamped_view(end=h)), @moodiainfo.Y4m)
  for length = h + 1; length <= sample.length(); length = length + 1 {
    assert_eq(
      @moodiainfo.sniff(sample.clamped_view(end=length)),
      if tail_ok {
        @moodiainfo.Y4m
      } else {
        @moodiainfo.Unknown
      },
    )
  }
}

///|
test "Y4M 前缀契约：完整头行 43 字节——凑齐前 43 个截点全 Unknown；凑齐后空流 / F / FR / FRAM / FRAME / 帧行 / 帧数据每个截点全 Y4m；头行后是别的行 → 刚凑齐 Y4m、之后全 Unknown" {
  let hdr = b"YUV4MPEG2 W176 H144 F25:1 Ip A1:1 C420jpeg\n"
  assert_eq(hdr.length(), 43)
  y4m_prefix_contract(hdr, b"FRAME\n" + Bytes::make(16, b'\x00'), tail_ok=true)
  y4m_prefix_contract(
    hdr,
    b"FRAME Itb\n" + Bytes::make(8, b'\x00'),
    tail_ok=true,
  )
  y4m_prefix_contract(hdr, b"HELLO\n", tail_ok=false)
  y4m_prefix_contract(hdr, b"YUV4MPEG2 W2 H2\n", tail_ok=false)
}

///|
test "Y4M 首帧行分隔符：FRAME 后是文件末 / 空格 / \n / 空格+字段 → 认；FRAME 后是字母（FRAMES）/ 制表符 / 空格插在中间 → 不认；只看得到 FRAME 的前缀按前缀认，别的字母开头不认" {
  let hdr = b"YUV4MPEG2 W176 H144\n"
  assert_eq(@moodiainfo.sniff(hdr + b"FRAME"), @moodiainfo.Y4m)
  assert_eq(@moodiainfo.sniff(hdr + b"FRAME "), @moodiainfo.Y4m)
  assert_eq(@moodiainfo.sniff(hdr + b"FRAME\n"), @moodiainfo.Y4m)
  assert_eq(
    @moodiainfo.sniff(hdr + b"FRAME Ixyz\n" + Bytes::make(4, b'\x00')),
    @moodiainfo.Y4m,
  )
  assert_eq(@moodiainfo.sniff(hdr + b"FRAME\t"), @moodiainfo.Unknown)
  assert_eq(@moodiainfo.sniff(hdr + b"FRAMEX\n"), @moodiainfo.Unknown)
  assert_eq(@moodiainfo.sniff(hdr + b"FRAMES\n"), @moodiainfo.Unknown)
  assert_eq(@moodiainfo.sniff(hdr + b"FRAM"), @moodiainfo.Y4m)
  assert_eq(@moodiainfo.sniff(hdr + b"FRAM E"), @moodiainfo.Unknown)
  assert_eq(@moodiainfo.sniff(hdr + b"F"), @moodiainfo.Y4m)
  assert_eq(@moodiainfo.sniff(hdr + b"X"), @moodiainfo.Unknown)
}

///|
test "Y4M 魔数 9 字节逐位单字节变异（72 种）全 Unknown；错位伪头（前导字节 / 前导空格 / 魔数从第 2 字节起）Unknown；第 10 字节既不是空格也不是 \n → Unknown" {
  let good = b"YUV4MPEG2 W176 H144\nFRAME\n"
  assert_eq(@moodiainfo.sniff(good), @moodiainfo.Y4m)
  for i in 0..<9 {
    for bit in 0..<8 {
      // Bytes 不支持按下标赋值：按位生成变异副本（只翻第 i 字节的第 bit 位）
      let m = Bytes::makei(good.length(), fn(k) {
        if k == i {
          (good[k].to_int() ^ (1 << bit)).to_byte()
        } else {
          good[k]
        }
      })
      assert_eq(@moodiainfo.sniff(m), @moodiainfo.Unknown)
    }
  }
  assert_eq(@moodiainfo.sniff(b"\x00" + good), @moodiainfo.Unknown)
  assert_eq(@moodiainfo.sniff(b" " + good), @moodiainfo.Unknown)
  assert_eq(
    @moodiainfo.sniff(b"XYUV4MPEG2 W176 H144\nFRAME\n"),
    @moodiainfo.Unknown,
  )
  assert_eq(
    @moodiainfo.sniff(b"YUV4MPEG2\tW176 H144\nFRAME\n"),
    @moodiainfo.Unknown,
  )
  assert_eq(
    @moodiainfo.sniff(b"YUV4MPEG20W176 H144\nFRAME\n"),
    @moodiainfo.Unknown,
  )
}

///|
test "Y4M W/H 只认头行：换行后的行才有 W/H 不算；缺 W / 缺 H / 两者都缺不认；头行里 W/H 位置不限" {
  assert_eq(
    @moodiainfo.sniff(b"YUV4MPEG2 F30:1\nW176 H144\nFRAME\n"),
    @moodiainfo.Unknown,
  )
  assert_eq(
    @moodiainfo.sniff(b"YUV4MPEG2 X1\nW176 H144\n"),
    @moodiainfo.Unknown,
  )
  assert_eq(
    @moodiainfo.sniff(b"YUV4MPEG2\nW176 H144\nFRAME\n"),
    @moodiainfo.Unknown,
  )
  assert_eq(
    @moodiainfo.sniff(b"YUV4MPEG2 F30:1 A1:1 C420jpeg\nFRAME\n"),
    @moodiainfo.Unknown,
  )
  assert_eq(
    @moodiainfo.sniff(b"YUV4MPEG2 W176 F30:1\nFRAME\n"),
    @moodiainfo.Unknown,
  )
  assert_eq(
    @moodiainfo.sniff(b"YUV4MPEG2 H144 F30:1\nFRAME\n"),
    @moodiainfo.Unknown,
  )
  assert_eq(
    @moodiainfo.sniff(b"YUV4MPEG2 F30:1 H144 Ip W176\nFRAME\n"),
    @moodiainfo.Y4m,
  )
}

///|
test "Y4M 头行长度边界（含 \n）：255 / 256 认、257 不认——256 是本库的识别窗、不是规范限制；W/H 超长数字（30 位）仍认、全零不认、前导零 + 有效数字认、带正负号 / 小数点不认" {
  let base = b"YUV4MPEG2 W176 H144 X"
  assert_eq(base.length(), 21)
  let h255 = base + Bytes::make(233, b'a') + b"\n"
  let h256 = base + Bytes::make(234, b'a') + b"\n"
  let h257 = base + Bytes::make(235, b'a') + b"\n"
  assert_eq((h255.length(), h256.length(), h257.length()), (255, 256, 257))
  assert_eq(@moodiainfo.sniff(h255 + b"FRAME\n"), @moodiainfo.Y4m)
  assert_eq(@moodiainfo.sniff(h256 + b"FRAME\n"), @moodiainfo.Y4m)
  assert_eq(@moodiainfo.sniff(h257 + b"FRAME\n"), @moodiainfo.Unknown)
  assert_eq(@moodiainfo.sniff(h256), @moodiainfo.Y4m)
  assert_eq(@moodiainfo.sniff(h257), @moodiainfo.Unknown)
  assert_eq(
    @moodiainfo.sniff(
      b"YUV4MPEG2 W123456789012345678901234567890 H144\nFRAME\n",
    ),
    @moodiainfo.Y4m,
  )
  assert_eq(
    @moodiainfo.sniff(b"YUV4MPEG2 W000 H144\nFRAME\n"),
    @moodiainfo.Unknown,
  )
  assert_eq(
    @moodiainfo.sniff(b"YUV4MPEG2 W176 H000000\nFRAME\n"),
    @moodiainfo.Unknown,
  )
  assert_eq(
    @moodiainfo.sniff(b"YUV4MPEG2 W0001 H0144\nFRAME\n"),
    @moodiainfo.Y4m,
  )
  assert_eq(
    @moodiainfo.sniff(b"YUV4MPEG2 W+176 H144\nFRAME\n"),
    @moodiainfo.Unknown,
  )
  assert_eq(
    @moodiainfo.sniff(b"YUV4MPEG2 W176.0 H144\nFRAME\n"),
    @moodiainfo.Unknown,
  )
  assert_eq(
    @moodiainfo.sniff(b"YUV4MPEG2 W-176 H144\nFRAME\n"),
    @moodiainfo.Unknown,
  )
}

///|
test "Y4M 规则不抢相邻格式：DPX（SDPX / XPDS）、IVF（DKIF）、RIFF WEBP / AVI / WAVE 照旧各自认出" {
  assert_eq(
    @moodiainfo.sniff(b"SDPX" + Bytes::make(1020, b'\x00')),
    @moodiainfo.Dpx,
  )
  assert_eq(
    @moodiainfo.sniff(b"XPDS" + Bytes::make(1020, b'\x00')),
    @moodiainfo.Dpx,
  )
  assert_eq(
    @moodiainfo.sniff(b"DKIF\x20\x00\x00\x00AV01" + Bytes::make(24, b'\x00')),
    @moodiainfo.Ivf,
  )
  assert_eq(
    @moodiainfo.sniff(
      b"RIFF\x00\x00\x00\x00WEBPVP8 " + Bytes::make(16, b'\x00'),
    ),
    @moodiainfo.Riff("WEBP"),
  )
  assert_eq(
    @moodiainfo.sniff(b"RIFF\x00\x00\x00\x00AVI LIST"),
    @moodiainfo.Riff("AVI "),
  )
  assert_eq(
    @moodiainfo.sniff(b"RIFF\x00\x00\x00\x00WAVEfmt "),
    @moodiainfo.Riff("WAVE"),
  )
}

///|
async test "Y4M 头窗外超长头行（600 字节）经 memory_reader → probe：Unknown、不出轨、不报时长" {
  // 头行 21 + 578 + \n = 600 字节，再加 FRAME\n 6 字节 = 606（初版我写成 607）
  let data = b"YUV4MPEG2 W176 H144 X" + Bytes::make(578, b'a') + b"\nFRAME\n"
  assert_eq(data.length(), 606)
  let report = y4m_probe(data)
  assert_eq(report.container, @moodiainfo.Unknown)
  assert_eq(
    (report.tracks.length(), report.duration, report.bitrate),
    (0, None, None),
  )
}

///|
/// y4mwire1 同步（旧期望「tracks 空、没有宽高 / 帧率」→ 新「一条视频轨、有宽高 / 帧率」）：旧依据 = 接线前 `_` 兜底
/// 空 tracks；新依据 = 同一流头 + 完整 FRAME\n 出轨（宽 176 高 144 帧率 25/1）。「没有采样率」照旧保留。
async test "Y4M 经 probe → JSON：容器对象只有 kind / label；duration / bitrate 写 null、一条视频轨（有宽高 / 帧率）；报告里没有采样率" {
  let report = y4m_probe(
    b"YUV4MPEG2 W176 H144 F25:1 Ip A1:1 C420jpeg\nFRAME\n" +
    Bytes::make(64, b'\x80'),
  )
  let json = report.to_json().stringify()
  assert_eq(json.contains("\"kind\":\"y4m\""), true)
  assert_eq(json.contains("\"label\":\"Y4M\""), true)
  // stringify() 是紧凑格式（冒号后无空格）
  assert_eq(json.contains("\"duration\":null"), true)
  assert_eq(json.contains("\"bitrate\":null"), true)
  assert_eq(json.contains("\"tracks\":["), true)
  assert_eq(json.contains("\"tracks\":[]"), false)
  assert_eq(
    json.contains(
      "\"width\":176,\"height\":144,\"frame_rate\":{\"num\":25,\"den\":1}",
    ),
    true,
  )
  assert_eq(json.contains("sample_rate"), false)
  assert_eq(
    report.container.to_json().stringify(),
    "{\"kind\":\"y4m\",\"label\":\"Y4M\"}",
  )
}

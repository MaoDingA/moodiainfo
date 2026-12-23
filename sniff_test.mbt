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

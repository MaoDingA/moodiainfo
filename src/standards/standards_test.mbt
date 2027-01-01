///|
/// 六标准的黑盒测试：全部 `Report` 都由 `probe(memory_reader)` 从纯内存合成字节读出，不手写任何 `Report` / `Track` 字面量。
/// 夹具按 ISO BMFF 盒结构合成（ftyp / moov / mvhd / trak / tkhd / mdia / mdhd / hdlr / minf / stbl / stsd / stts / stsz / stco /
/// esds / colr / tmcd / udta / meta / ilst），WAV 按 RIFF/WAVE 合成。

// ────────────────────────── 夹具工具 ──────────────────────────

///|
fn sb_be32(v : Int32) -> Bytes {
  [
    ((v >> 24) & 0xFF).to_byte(),
    ((v >> 16) & 0xFF).to_byte(),
    ((v >> 8) & 0xFF).to_byte(),
    (v & 0xFF).to_byte(),
  ]
}

///|
fn sb_le32(v : Int32) -> Bytes {
  [
    (v & 0xFF).to_byte(),
    ((v >> 8) & 0xFF).to_byte(),
    ((v >> 16) & 0xFF).to_byte(),
    ((v >> 24) & 0xFF).to_byte(),
  ]
}

///|
fn sb_be16(v : Int32) -> Bytes {
  [((v >> 8) & 0xFF).to_byte(), (v & 0xFF).to_byte()]
}

///|
fn sb_zeros(n : Int32) -> Bytes {
  Bytes::make(n, b'\x00')
}

///|
fn sb_box(typ : String, body : Bytes) -> Bytes {
  sb_be32(8 + body.length()) + sb_str(typ) + body
}

///|
fn sb_str(s : String) -> Bytes {
  let a : Array[Byte] = []
  for c in s {
    a.push(c.to_int().to_byte())
  }
  Bytes::from_array(a)
}

///|
fn sb_identity() -> Bytes {
  sb_be32(0x00010000) +
  sb_be32(0) +
  sb_be32(0) +
  sb_be32(0) +
  sb_be32(0) +
  sb_be32(0x00010000) +
  sb_be32(0) +
  sb_be32(0) +
  sb_be32(0) +
  sb_be32(0x40000000)
}

///|
/// mvhd v0：可写 creation / modification（1904 纪元秒；0 = 未写）
fn sb_mvhd(
  timescale : Int32,
  duration : Int32,
  created~ : Int32 = 0,
  modified~ : Int32 = 0,
) -> Bytes {
  sb_box(
    "mvhd",
    sb_zeros(4) +
    sb_be32(created) +
    sb_be32(modified) +
    sb_be32(timescale) +
    sb_be32(duration) +
    sb_be32(0x00010000) +
    sb_be16(0x0100) +
    sb_be16(0) +
    sb_zeros(8) +
    sb_identity() +
    sb_zeros(24) +
    sb_be32(3),
  )
}

///|
/// tkhd v0：可写 creation / modification
fn sb_tkhd(id : Int32, created~ : Int32 = 0) -> Bytes {
  sb_box(
    "tkhd",
    sb_zeros(4) +
    sb_be32(created) +
    sb_be32(created) +
    sb_be32(id) +
    sb_zeros(4) +
    sb_zeros(4) +
    sb_zeros(8) +
    sb_be16(0) +
    sb_be16(0) +
    sb_be16(0) +
    sb_be16(0) +
    sb_identity() +
    sb_be32(0) +
    sb_be32(0),
  )
}

///|
fn sb_mdhd(timescale : Int32, duration : Int32) -> Bytes {
  sb_box(
    "mdhd",
    sb_zeros(4) +
    sb_zeros(4) +
    sb_zeros(4) +
    sb_be32(timescale) +
    sb_be32(duration) +
    sb_be16(0x55C4) +
    sb_be16(0),
  )
}

///|
fn sb_hdlr(handler : String) -> Bytes {
  sb_box(
    "hdlr",
    sb_zeros(4) + sb_zeros(4) + sb_str(handler) + sb_zeros(12) + b"\x00",
  )
}

///|
fn sb_stsc() -> Bytes {
  sb_box(
    "stsc",
    sb_zeros(4) + sb_be32(1) + sb_be32(1) + sb_be32(1) + sb_be32(1),
  )
}

///|
fn sb_stco(offsets : Array[Int32]) -> Bytes {
  let mut body = sb_zeros(4) + sb_be32(offsets.length())
  for o in offsets {
    body = body + sb_be32(o)
  }
  sb_box("stco", body)
}

///|
fn sb_stts(entries : Array[(Int32, Int32)]) -> Bytes {
  let mut body = sb_zeros(4) + sb_be32(entries.length())
  for e in entries {
    body = body + sb_be32(e.0) + sb_be32(e.1)
  }
  sb_box("stts", body)
}

///|
fn sb_stsz(count : Int32, size~ : Int32 = 1000) -> Bytes {
  sb_box("stsz", sb_zeros(4) + sb_be32(size) + sb_be32(count))
}

///|
/// VisualSampleEntry 78 字节头：width / height 在 +32 / +34
fn sb_visual_head(width : Int32, height : Int32) -> Bytes {
  sb_zeros(24) + sb_be16(width) + sb_be16(height) + sb_zeros(50)
}

///|
fn sb_nclx(p : Int32, t : Int32, m : Int32, full_range : Bool) -> Bytes {
  sb_box(
    "colr",
    b"nclx" +
    sb_be16(p) +
    sb_be16(t) +
    sb_be16(m) +
    (if full_range { b"\x80" } else { b"\x00" }),
  )
}

///|
/// ISO BMFF 描述符长度
fn sb_desc(tag : Int32, body : Bytes) -> Bytes {
  let n = body.length()
  let len = if n < 128 {
    Bytes::from_array([n.to_byte()])
  } else {
    Bytes::from_array([(0x80 | (n >> 7)).to_byte(), (n & 0x7F).to_byte()])
  }
  Bytes::from_array([tag.to_byte()]) + len + body
}

///|
/// esds：AAC-LC（oti 0x40，streamType 0x15），DecoderSpecificInfo 给 ASC
fn sb_esds(asc : Bytes) -> Bytes {
  let dc = sb_desc(
    4,
    [0x40, 0x15] +
    b"\x00\x00\x00" +
    b"\x00\x01\x00\x00" +
    b"\x00\x00\x80\x00" +
    sb_desc(5, asc),
  )
  let es = sb_desc(3, b"\x00\x01\x00" + dc)
  sb_box("esds", b"\x00\x00\x00\x00" + es)
}

///|
/// mp4a 条目（ver 0 固定头：声道 / 采样率 16.16 / sample_size 16）
fn sb_mp4a(channels : Int32, rate : Int32, children : Bytes) -> Bytes {
  let head = sb_zeros(8) +
    sb_be16(0) +
    sb_zeros(6) +
    sb_be16(channels) +
    sb_be16(16) +
    sb_zeros(4) +
    sb_be32(rate << 16)
  sb_box("mp4a", head + children)
}

///|
fn sb_tmcd_entry(
  timescale : Int32,
  frame_duration : Int32,
  flags : Int32,
) -> Bytes {
  b"\x00\x00\x00\x21tmcd" +
  sb_zeros(4) +
  sb_zeros(4) +
  sb_zeros(4) +
  sb_be32(1) +
  sb_be32(timescale) +
  sb_be32(frame_duration) +
  Bytes::from_array([flags.to_byte()])
}

///|
fn sb_ftyp() -> Bytes {
  sb_box("ftyp", sb_str("isom") + sb_be32(0) + sb_str("isomiso2avc1mp41"))
}

///|
/// ilst 条目：size + 4 字节键 + `data` 子盒（type 1 = UTF-8，4 字节 locale 空白，载荷）
fn sb_item(key : String, text : String) -> Bytes {
  let data = sb_box("data", sb_be32(1) + sb_zeros(4) + sb_str(text))
  sb_be32(8 + data.length()) + sb_str(key) + data
}

///|
fn sb_ilst(items : Bytes) -> Bytes {
  sb_box(
    "udta",
    sb_box("meta", sb_zeros(4) + sb_hdlr("mdir") + sb_box("ilst", items)),
  )
}

// ────────────────────────── 合成文件 ──────────────────────────

///|
/// 2020-09-13T12:26:40Z 的 1904 纪元秒（mvhd/tkhd creation_time）
fn sb_created_1904() -> Int32 {
  1600000000 + 2082844800
}

///|
/// MP4：H.264 1920×1080 29.97（stts 72×1001/30000，2.4024 s）+ AAC-LC 48 kHz 立体声 + tmcd 时间码轨（起始帧 24，30000/1001，丢帧标志）
/// + ilst 标签（含 `& < > " '` 与控制字符）+ creation / modification。时间码样本放在 mdat，stco 指到 mdat 载荷起点。
fn sb_mp4_file(
  tc_flags~ : Int32 = 0x19,
  with_tags~ : Bool = true,
  width~ : Int32 = 1920,
  height~ : Int32 = 1080,
  color~ : (Int32, Int32, Int32, Bool) = (1, 1, 1, true),
  with_color~ : Bool = true,
) -> Bytes {
  let created = sb_created_1904()
  let modified = created + 3600
  let video = sb_box(
    "trak",
    sb_tkhd(1, created~) +
    sb_box(
      "mdia",
      sb_mdhd(30000, 72072) +
      sb_hdlr("vide") +
      sb_box(
        "minf",
        sb_box(
          "stbl",
          sb_box(
            "stsd",
            sb_zeros(4) +
            sb_be32(1) +
            sb_box(
              "avc1",
              sb_visual_head(width, height) +
              (if with_color {
                sb_nclx(color.0, color.1, color.2, color.3)
              } else {
                b""
              }),
            ),
          ) +
          sb_stsc() +
          sb_stts([(72, 1001)]) +
          sb_stsz(72) +
          sb_stco([0]),
        ),
      ),
    ),
  )
  let audio = sb_box(
    "trak",
    sb_tkhd(2) +
    sb_box(
      "mdia",
      sb_mdhd(48000, 120000) +
      sb_hdlr("soun") +
      sb_box(
        "minf",
        sb_box(
          "stbl",
          sb_box(
            "stsd",
            sb_zeros(4) + sb_be32(1) + sb_mp4a(2, 48000, sb_esds([0x11, 0x90])),
          ) +
          sb_stsc() +
          sb_stts([(50, 2400)]) +
          sb_stsz(50, size=576) +
          sb_stco([0]),
        ),
      ),
    ),
  )
  let tags = if with_tags {
    sb_ilst(
      sb_item("\u{00A9}nam", "Title & <Tag> \"quoted\" 'apos' end") +
      sb_item("\u{00A9}too", "Lavf63.1.102"),
    )
  } else {
    b""
  }
  let ftyp = sb_ftyp()
  let mdat = sb_box("mdat", sb_be32(24))
  let probe = sb_moov(0, tags, video, audio, tc_flags~, created~, modified~)
  let offset = ftyp.length() + probe.length() + 8
  ftyp +
  sb_moov(offset, tags, video, audio, tc_flags~, created~, modified~) +
  mdat
}

///|
/// moov：mvhd + 视频 / 音频轨 + 时间码轨（stco 指向 mdat 载荷）+ 可选 udta/meta/ilst
fn sb_moov(
  tc_offset : Int32,
  tags : Bytes,
  video : Bytes,
  audio : Bytes,
  tc_flags~ : Int32,
  created~ : Int32,
  modified~ : Int32,
) -> Bytes {
  let tc_mdia = sb_box(
    "mdia",
    sb_mdhd(1000, 2402) +
    sb_hdlr("tmcd") +
    sb_box(
      "minf",
      sb_box(
        "stbl",
        b"\x00\x00\x00\x31stsd" +
        sb_zeros(4) +
        sb_be32(1) +
        sb_tmcd_entry(30000, 1001, tc_flags) +
        sb_stsz(1, size=4) +
        sb_stco([tc_offset]) +
        sb_stsc(),
      ),
    ),
  )
  let tc = sb_box("trak", sb_tkhd(3) + tc_mdia)
  sb_box(
    "moov",
    sb_mvhd(1000, 2402, created~, modified~) + video + audio + tc + tags,
  )
}

///|
/// WAV PCM 24-bit 48 kHz 立体声，4800 字节数据（50 帧）
fn sb_wav_file() -> Bytes {
  // PCM 24-bit 48 kHz 立体声：byte rate 288000，块对齐 6
  let fmt = b"\x01\x00\x02\x00\x80\xBB\x00\x00\x00\x65\x04\x00\x06\x00\x18\x00"
  let data = Bytes::make(4800, b'\x00')
  b"RIFF" +
  sb_le32(36 + data.length()) +
  b"WAVE" +
  b"fmt " +
  sb_le32(16) +
  fmt +
  b"data" +
  sb_le32(data.length()) +
  data
}

///|
async fn sb_probe(data : Bytes) -> @moodiainfo.Report {
  @moodiainfo.probe(@moodiainfo.MemoryReader::from_bytes(data))
}

///|
fn sb_count(xml : String, needle : String) -> Int32 {
  let mut n = 0
  let mut start = 0
  while start + needle.length() <= xml.length() {
    match xml[start:].find(needle) {
      Some(k) => {
        n += 1
        start += k + needle.length()
      }
      None => break
    }
  }
  n
}

// ────────────────────────── 通用：六标准共有的性质 ──────────────────────────

///|
async test "six standards: declaration, root element, namespace, well-formedness and determinism on an MP4 report" {
  let report = sb_probe(sb_mp4_file())
  let expected : Array[(@standards.StandardFormat, String, String)] = [
    (
      @standards.Pbcore,
      "pbcoreDescriptionDocument",
      "http://www.pbcore.org/PBCore#",
    ),
    (@standards.Ebucore, "ebuCoreMain", "urn:ebu:metadata-schema:ebuCore"),
    (@standards.Fims, "bms:bmContent", "http://base.fims.tv"),
    (@standards.NisoMix, "mix:mix", "http://www.loc.gov/mix/v20"),
    (@standards.Revtmd, "revtmd", "http://nysa.nyu.edu/revtmd"),
    (@standards.Mpeg7, "Mpeg7", "urn:mpeg:mpeg7:schema:2004"),
  ]
  for (fmt, root, ns) in expected {
    let xml = @standards.render_standard(report, fmt)
    assert_eq(
      xml.has_prefix("<?xml version=\"1.0\" encoding=\"UTF-8\"?>\n"),
      true,
    )
    assert_eq(sb_wellformed(xml), Ok(root))
    assert_true(xml.contains(ns), msg="\{root} 缺命名空间 \{ns}")
    assert_eq(xml.contains("MoodiaInfo"), false)
    // 重复渲染逐字节相同
    assert_eq(@standards.render_standard(report, fmt), xml)
    // 直接入口与分派一致
    let direct = match fmt {
      @standards.Pbcore => @standards.render_pbcore(report)
      @standards.Ebucore => @standards.render_ebucore(report)
      @standards.Fims => @standards.render_fims(report)
      @standards.NisoMix => @standards.render_niso_mix(report)
      @standards.Revtmd => @standards.render_revtmd(report)
      @standards.Mpeg7 => @standards.render_mpeg7(report)
    }
    assert_eq(direct, xml)
    // 没有占位 / 空元素 / NaN 之类的假值
    assert_false(xml.contains("None"))
    assert_false(xml.contains("Some("))
    assert_false(xml.contains("NaN"))
    assert_false(xml.contains(">null<"))
  }
}

///|
async test "six standards: empty and unknown containers yield honest minimal documents without invented fields" {
  let empty = sb_probe(b"")
  assert_eq(empty.container, @moodiainfo.Container::Unknown)
  assert_eq(empty.tracks.length(), 0)
  for
    fmt in [
      @standards.Pbcore,
      @standards.Ebucore,
      @standards.Fims,
      @standards.NisoMix,
      @standards.Revtmd,
      @standards.Mpeg7,
    ] {
    let xml = @standards.render_standard(empty, fmt)
    assert_true(sb_wellformed(xml) is Ok(_))
    assert_eq(xml.contains("1920"), false)
    assert_eq(xml.contains("48000"), false)
    assert_false(xml.contains("frame"))
    assert_false(xml.contains("Frame"))
    assert_false(xml.contains("imageWidth"))
    assert_false(xml.contains("Video"))
  }
  let pb = @standards.render_standard(empty, @standards.Pbcore)
  assert_true(
    pb.contains(
      "<instantiationFileSize unitsOfMeasure=\"bytes\">0</instantiationFileSize>",
    ),
  )
  assert_true(pb.contains("<instantiationTracks>0</instantiationTracks>"))
  assert_false(pb.contains("instantiationMediaType"))
  assert_false(pb.contains("instantiationDuration"))
  let mix = @standards.render_standard(empty, @standards.NisoMix)
  assert_false(mix.contains("BasicImageInformation"))
  assert_false(mix.contains("ImageAssessmentMetadata"))
  assert_true(mix.contains("<mix:fileSize>0</mix:fileSize>"))
  let mp7 = @standards.render_standard(empty, @standards.Mpeg7)
  assert_true(mp7.contains("xsi:type=\"AudioType\""))
  assert_true(mp7.contains("<Audio>"))
  assert_false(mp7.contains("MediaTime"))
  let unknown = sb_probe(sb_str("not a media file at all, just bytes"))
  assert_eq(unknown.container, @moodiainfo.Container::Unknown)
  for
    fmt in [
      @standards.Pbcore,
      @standards.Ebucore,
      @standards.Fims,
      @standards.NisoMix,
      @standards.Revtmd,
      @standards.Mpeg7,
    ] {
    assert_true(
      sb_wellformed(@standards.render_standard(unknown, fmt)) is Ok(_),
    )
  }
}

///|
async test "six standards: tag text with & < > and both quotes is escaped, never injected" {
  let report = sb_probe(sb_mp4_file())
  for
    fmt in [
      @standards.Pbcore,
      @standards.Ebucore,
      @standards.Fims,
      @standards.NisoMix,
      @standards.Revtmd,
    ] {
    let xml = @standards.render_standard(report, fmt)
    // 文本节点只转义 & < >；引号在文本里本来就合法，原样保留
    assert_eq(
      xml.contains("Title &amp; &lt;Tag&gt; \"quoted\" 'apos' end"),
      true,
      msg="\{@standards.standard_name(fmt)} 标签转义不对",
    )
    assert_false(xml.contains("Title & <Tag>"))
    assert_false(xml.contains("\u{0001}"))
    assert_true(sb_wellformed(xml) is Ok(_))
  }
  // MPEG-7 的 MediaFormat 没有承载标签的元素：整个标签不输出，而不是塞进别的字段
  let mp7 = @standards.render_standard(report, @standards.Mpeg7)
  assert_false(mp7.contains("Title"))
  assert_false(mp7.contains("Lavf63"))
  // 没有标签时不会出现空标签
  let plain = sb_probe(sb_mp4_file(with_tags=false))
  assert_false(
    @standards.render_standard(plain, @standards.Pbcore).contains("Lavf63"),
  )
}

// ────────────────────────── PBCore 2.1 ──────────────────────────

///|
async test "pbcore 2.1: instantiation facts, essence tracks, timecode annotation and dates" {
  let report = sb_probe(sb_mp4_file())
  let xml = @standards.render_standard(report, @standards.Pbcore)
  assert_true(
    xml.contains(
      "<pbcoreDescriptionDocument xmlns=\"http://www.pbcore.org/PBCore#\"",
    ),
  )
  assert_true(xml.contains("version=\"2.1\""))
  assert_true(
    xml.contains(
      "<instantiationMediaType>Moving Image</instantiationMediaType>",
    ),
  )
  assert_true(
    xml.contains(
      "<instantiationFileSize unitsOfMeasure=\"bytes\">\{report.file_size}</instantiationFileSize>",
    ),
  )
  assert_true(xml.contains("<instantiationTracks>3</instantiationTracks>"))
  assert_true(
    xml.contains("<instantiationDuration>00:00:02.402</instantiationDuration>"),
  )
  assert_true(
    xml.contains(
      "<instantiationDate dateType=\"created\">2020-09-13T12:26:40Z</instantiationDate>",
    ),
  )
  assert_true(
    xml.contains(
      "<instantiationDate dateType=\"modified\">2020-09-13T13:26:40Z</instantiationDate>",
    ),
  )
  assert_true(
    xml.contains(
      "<instantiationAnnotation annotationType=\"container format\">MP4</instantiationAnnotation>",
    ) ||
    xml.contains(
      "<instantiationAnnotation annotationType=\"container format\">",
    ),
  )
  // 视频 essenceTrack
  assert_true(xml.contains("<essenceTrackType>Video</essenceTrackType>"))
  assert_true(xml.contains("<essenceTrackEncoding>h264</essenceTrackEncoding>"))
  assert_true(
    xml.contains("<essenceTrackFrameRate>30000/1001</essenceTrackFrameRate>"),
  )
  assert_true(
    xml.contains(
      "<essenceTrackFrameSize frameSizeUnits=\"pixels\">1920 x 1080</essenceTrackFrameSize>",
    ),
  )
  assert_true(
    xml.contains("<essenceTrackAspectRatio>16:9</essenceTrackAspectRatio>"),
  )
  assert_true(
    xml.contains("annotationType=\"color primaries (ITU-T H.273)\">1<"),
  )
  assert_true(xml.contains("annotationType=\"color full range\">true<"))
  assert_true(
    xml.contains("<essenceTrackDuration>00:00:02.402</essenceTrackDuration>"),
  )
  // 音频 essenceTrack
  assert_true(xml.contains("<essenceTrackType>Audio</essenceTrackType>"))
  assert_true(xml.contains("<essenceTrackEncoding>aac</essenceTrackEncoding>"))
  assert_true(
    xml.contains("<essenceTrackSamplingRate>48000</essenceTrackSamplingRate>"),
  )
  // AAC-LC 的 ASC 不带位深、avc1 条目无 avcC → 根包不给位深 / 色度，这里就不能出现
  assert_false(xml.contains("<essenceTrackBitDepth>"))
  assert_false(xml.contains("chroma subsampling"))
  assert_true(xml.contains("annotationType=\"channels\">2<"))
  // 时间码轨 → Data 轨 + 时间码注记（丢帧标志 → 分号）
  assert_true(xml.contains("annotationType=\"source track kind\">timecode<"))
  assert_true(xml.contains("annotationType=\"timecode\">00:00:00;24<"))
  assert_true(xml.contains("annotationType=\"timecode start frame\">24<"))
  // 缺失字段不造假：视频没有采样率 / 位深，音频没有帧率
  assert_eq(sb_count(xml, "<essenceTrackSamplingRate>"), 1)
  assert_eq(sb_count(xml, "<essenceTrackFrameRate>"), 1)
  assert_eq(sb_count(xml, "<essenceTrackAspectRatio>"), 1)
  assert_false(xml.contains("instantiationLanguage"))
  assert_false(xml.contains("pbcoreAsset"))
}

// ────────────────────────── EBUCore 1.10 ──────────────────────────

///|
async test "ebucore 1.10: format, duration in both encodings, fileInfo, video/audio/data formats" {
  let report = sb_probe(sb_mp4_file())
  let xml = @standards.render_standard(report, @standards.Ebucore)
  assert_true(
    xml.contains(
      "<ebuCoreMain xmlns=\"urn:ebu:metadata-schema:ebuCore\" schema=\"EBUCore 1.10 (EBU Tech 3293)\" version=\"1.10\"",
    ),
  )
  assert_true(
    xml.contains("<format formatName=\"MP4\" formatType=\"container\">"),
  )
  assert_true(
    xml.contains(
      "<duration normalPlayTime=\"PT2.402S\" editUnitNumber=\"1201\" editUnitBase=\"500\"/>",
    ),
  )
  assert_true(xml.contains("<fileInfo tracks=\"3\">"))
  assert_true(xml.contains("<fileSize>\{report.file_size}</fileSize>"))
  assert_true(xml.contains("<width>1920</width>"))
  assert_true(xml.contains("<height>1080</height>"))
  assert_true(xml.contains("<aspectRatio>16:9</aspectRatio>"))
  assert_true(xml.contains("<videoEncoding>h264</videoEncoding>"))
  assert_true(
    xml.contains(
      "<technicalAttributeRational typeLabel=\"frame rate (frames per second)\" factorNumerator=\"30000\" factorDenominator=\"1001\">30000/1001</technicalAttributeRational>",
    ),
  )
  assert_true(
    xml.contains(
      "<technicalAttributeInteger typeLabel=\"color primaries (ITU-T H.273)\">1</technicalAttributeInteger>",
    ),
  )
  assert_true(
    xml.contains(
      "<technicalAttributeBoolean typeLabel=\"color full range\">true</technicalAttributeBoolean>",
    ),
  )
  assert_true(xml.contains("<audioEncoding>aac</audioEncoding>"))
  assert_true(xml.contains("<channels>2</channels>"))
  assert_true(xml.contains("<samplingRate>48000</samplingRate>"))
  assert_false(xml.contains("typeLabel=\"bit depth\""))
  assert_true(xml.contains("<dataFormat formatName=\"timecode\">"))
  assert_true(
    xml.contains(
      "<technicalAttributeString typeLabel=\"timecode\">00:00:00;24</technicalAttributeString>",
    ),
  )
  assert_true(
    xml.contains(
      "<technicalAttributeString typeLabel=\"tag: \u{00A9}nam\">Title &amp; &lt;Tag&gt; \"quoted\" 'apos' end</technicalAttributeString>",
    ),
  )
  assert_eq(sb_count(xml, "<videoFormat>"), 1)
  assert_eq(sb_count(xml, "<audioFormat>"), 1)
  assert_eq(sb_count(xml, "<dataFormat "), 1)
}

// ────────────────────────── FIMS 1.3 ──────────────────────────

///|
async test "fims 1.3: bmContent with container, file, video, audio and data formats plus refs, duration and bitrate" {
  let report = sb_probe(sb_mp4_file())
  let xml = @standards.render_standard(report, @standards.Fims)
  assert_true(
    xml.contains(
      "<bms:bmContent xmlns:bms=\"http://base.fims.tv\" xmlns:desc=\"http://description.fims.tv\"",
    ),
  )
  assert_true(xml.contains("<desc:containerFormat formatId=\"container-1\">"))
  assert_true(xml.contains("<desc:formatName>MP4</desc:formatName>"))
  assert_true(xml.contains("<desc:videoFormat formatId=\"video-1\">"))
  assert_true(xml.contains("<desc:width>1920</desc:width>"))
  assert_true(xml.contains("<desc:height>1080</desc:height>"))
  assert_true(xml.contains("<desc:aspectRatio>16:9</desc:aspectRatio>"))
  assert_true(
    xml.contains(
      "<bms:bmTechnicalAttributeRational typeLabel=\"frame rate (frames per second)\">30000/1001</bms:bmTechnicalAttributeRational>",
    ),
  )
  assert_true(xml.contains("<desc:audioFormat formatId=\"audio-1\">"))
  assert_true(
    xml.contains("<desc:audioChannelCount>2</desc:audioChannelCount>"),
  )
  assert_true(
    xml.contains("<desc:audioSampleRate>48000</desc:audioSampleRate>"),
  )
  assert_true(xml.contains("<desc:dataFormat formatId=\"data-1\">"))
  assert_true(
    xml.contains("<desc:dataFormatName>timecode</desc:dataFormatName>"),
  )
  assert_true(
    xml.contains(
      "containerFormatRef=\"container-1\" videoFormatRef=\"video-1\" audioFormatRef=\"audio-1\" dataFormatRef=\"data-1\"",
    ),
  )
  assert_true(
    xml.contains("<desc:fileSize>\{report.file_size}</desc:fileSize>"),
  )
  assert_true(xml.contains("<bms:duration>PT2.402S</bms:duration>"))
  assert_true(xml.contains("<bms:totalBitRate>"))
  assert_false(xml.contains("bmEssenceLocators"))
}

// ────────────────────────── NISO Z39.87 / MIX 2.0 ──────────────────────────

///|
async test "niso mix 2.0: object information, image size, change history and assessment for the first video track" {
  let report = sb_probe(sb_mp4_file())
  let xml = @standards.render_standard(report, @standards.NisoMix)
  assert_true(
    xml.contains("<mix:mix xmlns:mix=\"http://www.loc.gov/mix/v20\">"),
  )
  assert_true(xml.contains("<mix:fileSize>\{report.file_size}</mix:fileSize>"))
  assert_true(xml.contains("<mix:formatName>MP4</mix:formatName>"))
  // formatVersion 只写 1.3 的 container_version；profile（"Base Media"）是档位不是版本，不再写进该元素，
  // 合成 MP4 没有容器版本 → 整个元素省略
  assert_false(xml.contains("<mix:formatVersion>"), msg=xml)
  assert_true(xml.contains("<mix:imageWidth>1920</mix:imageWidth>"))
  assert_true(xml.contains("<mix:imageHeight>1080</mix:imageHeight>"))
  assert_true(
    xml.contains(
      "<mix:DateTimeCreated>2020-09-13T12:26:40Z</mix:DateTimeCreated>",
    ),
  )
  assert_true(
    xml.contains(
      "<mix:DateTimeProcessed>2020-09-13T13:26:40Z</mix:DateTimeProcessed>",
    ),
  )
  // 视频位深根包没给 → 不写 ImageColorEncoding
  assert_false(xml.contains("ImageColorEncoding"))
  assert_true(
    xml.contains("<mix:compressionScheme>h264</mix:compressionScheme>"),
  )
  // MIX 没有诚实对应元素：帧率 / 色彩原值不写
  assert_false(xml.contains("30000/1001"))
  assert_false(xml.contains("colorSpace"))
  assert_false(xml.contains("PhotometricInterpretation"))
  // 纯音频：只有对象信息
  let wav = sb_probe(sb_wav_file())
  let wx = @standards.render_standard(wav, @standards.NisoMix)
  assert_false(wx.contains("BasicImageInformation"))
  assert_false(wx.contains("ImageAssessmentMetadata"))
  assert_false(wx.contains("ImageCaptureMetadata"))
}

// ────────────────────────── reVTMD 0.1 ──────────────────────────

///|
async test "revtmd 0.1: object, dimensions, codec, frame, color, audio tracks and other tracks" {
  let report = sb_probe(sb_mp4_file())
  let xml = @standards.render_standard(report, @standards.Revtmd)
  assert_true(
    xml.contains(
      "<revtmd xmlns=\"http://nysa.nyu.edu/revtmd\" version=\"0.1\">",
    ),
  )
  assert_true(xml.contains("<format>MP4</format>"))
  assert_true(
    xml.contains(
      "<dimensions><width>1920</width><height>1080</height></dimensions>",
    ) ||
    xml.contains("<dimensions>"),
  )
  assert_true(xml.contains("<width>1920</width>"))
  assert_true(xml.contains("<height>1080</height>"))
  assert_true(xml.contains("<codec>h264</codec>"))
  assert_true(xml.contains("<rate>30000/1001</rate>"))
  assert_true(xml.contains("<primaries>1</primaries>"))
  assert_true(xml.contains("<fullRange>true</fullRange>"))
  assert_true(xml.contains("<audio>"))
  assert_true(xml.contains("<track kind=\"timecode\">"))
  assert_true(xml.contains("<timecode>00:00:00;24</timecode>"))
  assert_true(xml.contains("<startFrame>24</startFrame>"))
  assert_true(xml.contains("<duration>3003/1250</duration>"))
  assert_true(xml.contains("<tag key=\"\u{00A9}nam\">Title &amp; &lt;Tag&gt; "))
}

// ────────────────────────── MPEG-7 ──────────────────────────

///|
async test "mpeg7: AudioVisual content, media profile, visual / audio coding and media duration" {
  let report = sb_probe(sb_mp4_file())
  let xml = @standards.render_standard(report, @standards.Mpeg7)
  assert_true(xml.contains("<Mpeg7 xmlns=\"urn:mpeg:mpeg7:schema:2004\""))
  assert_true(xml.contains("<MultimediaContent xsi:type=\"AudioVisualType\">"))
  assert_true(xml.contains("<AudioVisual>"))
  assert_true(xml.contains("<MediaProfile>"))
  assert_true(xml.contains("<FileSize>\{report.file_size}</FileSize>"))
  assert_true(xml.contains("<BitRate>"))
  assert_true(
    xml.contains(
      "<Frame width=\"1920\" height=\"1080\" rate=\"29.97003\" aspectRatio=\"16:9\"/>",
    ),
  )
  assert_true(xml.contains("<AudioChannels>2</AudioChannels>"))
  assert_true(xml.contains("<Sample sampleRate=\"48000\"/>"))
  assert_false(xml.contains("bitsPerSample=\"16\""))
  assert_true(
    xml.contains("<MediaDuration unit=\"seconds\">2.402</MediaDuration>"),
  )
  assert_eq(sb_count(xml, "<MediaProfile>"), 1)
  // 只有视频 → VideoType / Video；只有音频 → AudioType / Audio
  let wav = sb_probe(sb_wav_file())
  let wx = @standards.render_standard(wav, @standards.Mpeg7)
  assert_true(wx.contains("xsi:type=\"AudioType\""))
  assert_true(wx.contains("<Audio>"))
  assert_false(wx.contains("VisualCoding"))
  assert_true(wx.contains("<AudioChannels>2</AudioChannels>"))
  assert_true(
    wx.contains("<Sample sampleRate=\"48000\" bitsPerSample=\"24\"/>"),
  )
  assert_true(
    wx.contains("<MediaDuration unit=\"seconds\">0.016667</MediaDuration>"),
  )
}

///|
async test "wav pcm: audio-only facts land in every standard without video elements" {
  let report = sb_probe(sb_wav_file())
  assert_eq(sb_videos_count(report), 0)
  assert_eq(report.tracks.length(), 1)
  let pb = @standards.render_standard(report, @standards.Pbcore)
  assert_true(
    pb.contains("<instantiationMediaType>Sound</instantiationMediaType>"),
  )
  assert_true(
    pb.contains("<instantiationDuration>00:00:00.017</instantiationDuration>"),
  )
  assert_true(
    pb.contains("<essenceTrackEncoding>pcm_s24le</essenceTrackEncoding>"),
  )
  assert_true(
    pb.contains("<essenceTrackSamplingRate>48000</essenceTrackSamplingRate>"),
  )
  assert_true(pb.contains("<essenceTrackBitDepth>24</essenceTrackBitDepth>"))
  assert_false(pb.contains("<essenceTrackType>Video</essenceTrackType>"))
  let eb = @standards.render_standard(report, @standards.Ebucore)
  assert_false(eb.contains("<videoFormat>"))
  assert_true(eb.contains("<audioEncoding>pcm_s24le</audioEncoding>"))
  assert_true(eb.contains("<samplingRate>48000</samplingRate>"))
  let rev = @standards.render_standard(report, @standards.Revtmd)
  assert_false(rev.contains("<dimensions>"))
  assert_false(rev.contains("<frame>"))
  assert_true(rev.contains("<bitDepth>24</bitDepth>"))
}

///|
/// Report 上的视频轨数（测试辅助，不手写结构）
fn sb_videos_count(report : @moodiainfo.Report) -> Int32 {
  let mut n = 0
  for t in report.tracks {
    match t {
      Video(_) => n += 1
      _ => ()
    }
  }
  n
}

///|
/// 视频轨尺寸没读到（根包 `width` / `height` 为非可选 `Int32`，0 = 未读到）：六个标准都不得把 0 当事实写出。
/// 夹具是视觉条目尺寸字段写 0 的合成 MP4，经 `probe` 产出有视频轨且 `width == 0` 的 `Report`。
async test "zero video dimensions: every standard stays well-formed and omits width / height instead of writing 0" {
  for (w, h) in [(0, 0), (0, 1080), (1920, 0)] {
    let report = sb_probe(sb_mp4_file(width=w, height=h))
    assert_eq(sb_videos_count(report), 1)
    let mut saw_zero = false
    for t in report.tracks {
      match t {
        @moodiainfo.Video(v) =>
          if v.width == 0 || v.height == 0 {
            saw_zero = true
          }
        _ => ()
      }
    }
    assert_true(saw_zero)
    for
      fmt in [
        @standards.Pbcore,
        @standards.Ebucore,
        @standards.Fims,
        @standards.NisoMix,
        @standards.Revtmd,
        @standards.Mpeg7,
      ] {
      let xml = @standards.render_standard(report, fmt)
      assert_true(
        sb_wellformed(xml) is Ok(_),
        msg="\{@standards.standard_name(fmt)} 不良构",
      )
      assert_false(
        xml.contains("0 x 0"),
        msg="\{@standards.standard_name(fmt)} 写了 0 x 0",
      )
      assert_false(
        xml.contains(">0</width>"),
        msg="\{@standards.standard_name(fmt)} 写了 width 0",
      )
      assert_false(
        xml.contains(">0</height>"),
        msg="\{@standards.standard_name(fmt)} 写了 height 0",
      )
      assert_false(xml.contains(">0</desc:width>"))
      assert_false(xml.contains(">0</desc:height>"))
      assert_false(
        xml.contains("imageWidth"),
        msg="\{@standards.standard_name(fmt)} 写了 imageWidth",
      )
      assert_false(
        xml.contains("imageHeight"),
        msg="\{@standards.standard_name(fmt)} 写了 imageHeight",
      )
      assert_false(
        xml.contains("width=\"0\""),
        msg="\{@standards.standard_name(fmt)} 写了 width=\"0\"",
      )
      assert_false(xml.contains("height=\"0\""))
      assert_false(xml.contains("<dimensions>"))
      assert_false(xml.contains("<width>"))
      assert_false(xml.contains("<height>"))
      // 编码等其它事实照常落位；帧率在 MIX、编码名在 MPEG-7 没有诚实对应元素，本来就不写
      if !(fmt is @standards.Mpeg7) {
        assert_true(xml.contains("h264"))
      }
      if !(fmt is @standards.NisoMix) {
        assert_true(xml.contains("30000/1001") || xml.contains("29.97003"))
      }
    }
  }
  // MIX：没有尺寸时 BasicImageInformation 整节不出，位深 / 编码的评估节仍按事实
  let mix = @standards.render_standard(
    sb_probe(sb_mp4_file(width=0, height=0)),
    @standards.NisoMix,
  )
  assert_false(mix.contains("BasicImageInformation"))
  assert_true(mix.contains("mix:compressionScheme"))
  // MPEG-7：Frame 只剩 rate / aspectRatio 之外的有值属性（rate 仍在，无 width / height）
  let mp7 = @standards.render_standard(
    sb_probe(sb_mp4_file(width=0, height=0)),
    @standards.Mpeg7,
  )
  assert_true(mp7.contains("<Frame rate=\"29.97003\"/>"))
  assert_false(mp7.contains("aspectRatio"))
}

///|
/// 六标准 XML 的色彩三元组：整数码条目保留，另按 ITU-T H.273 规范简称写出（HDR10：bt2020 / smpte2084 / bt2020nc / limited；
/// HLG：bt2020 / arib-std-b67 / bt2020nc）；无色彩时不出现任何色彩条目。NISO-MIX 有意不写（受控词表口径，见 README）。
async test "color triplets: H.273 names alongside integer codes across six standards; HDR10 and HLG; no color means no color tags" {
  let hdr10 = sb_probe(sb_mp4_file(color=(9, 16, 9, false)))
  let hlg = sb_probe(sb_mp4_file(color=(9, 18, 9, false)))
  let plain = sb_probe(sb_mp4_file(with_color=false))
  guard stdt_video_color(hdr10) is Some(c10) else {
    fail("HDR10 夹具应有色彩")
  }
  assert_eq(c10.primaries, Some(9))
  assert_eq(c10.transfer, Some(16))
  assert_eq(c10.matrix, Some(9))
  assert_eq(c10.full_range, Some(false))
  guard stdt_video_color(hlg) is Some(chlg) else {
    fail("HLG 夹具应有色彩")
  }
  assert_eq(chlg.transfer, Some(18))
  guard stdt_video_color(plain) is None else {
    fail("无 colr 的夹具不应有色彩")
  }

  // 六种标准的输出（含注释节点）都要过严格良构校验
  let renders : Array[(String, (@moodiainfo.Report) -> String)] = [
    ("pbcore", fn(r) { @standards.render_pbcore(r) }),
    ("ebucore", fn(r) { @standards.render_ebucore(r) }),
    ("fims", fn(r) { @standards.render_fims(r) }),
    ("niso-mix", fn(r) { @standards.render_niso_mix(r) }),
    ("revtmd", fn(r) { @standards.render_revtmd(r) }),
    ("mpeg7", fn(r) { @standards.render_mpeg7(r) }),
  ]
  for (name, render) in renders {
    for (label, report) in [("HDR10", hdr10), ("HLG", hlg), ("no-color", plain)] {
      match sb_wellformed(render(report)) {
        Ok(_) => ()
        Err(message) => fail("\{name} / \{label} 应良构：\{message}")
      }
    }
  }
  // PBCore 2.1：既有整数条目保留，名称走 essenceTrackAnnotation（XSD 没有 ColorSpace 元素）
  let pb = @standards.render_pbcore(hdr10)
  assert_true(
    pb.contains("annotationType=\"color transfer (ITU-T H.273)\">16<"),
  )
  assert_true(pb.contains("annotationType=\"color primaries\">bt2020<"))
  assert_true(pb.contains("annotationType=\"color transfer\">smpte2084<"))
  assert_true(pb.contains("annotationType=\"color matrix\">bt2020nc<"))
  assert_true(pb.contains("annotationType=\"color range\">limited<"))
  assert_true(
    @standards.render_pbcore(hlg).contains(
      "annotationType=\"color transfer\">arib-std-b67<",
    ),
  )
  assert_true(
    @standards.render_pbcore(hlg).contains(
      "annotationType=\"color range\">limited<",
    ),
  )

  // EBUCore 1.10：technicalAttributeString
  let ebu = @standards.render_ebucore(hdr10)
  assert_true(
    ebu.contains(
      "technicalAttributeInteger typeLabel=\"color transfer (ITU-T H.273)\">16<",
    ),
  )
  assert_true(
    ebu.contains(
      "technicalAttributeString typeLabel=\"color primaries\">bt2020<",
    ),
  )
  assert_true(
    ebu.contains(
      "technicalAttributeString typeLabel=\"color transfer\">smpte2084<",
    ),
  )
  assert_true(
    ebu.contains(
      "technicalAttributeString typeLabel=\"color matrix\">bt2020nc<",
    ),
  )
  assert_true(
    ebu.contains("technicalAttributeString typeLabel=\"color range\">limited<"),
  )
  assert_true(
    @standards.render_ebucore(hlg).contains(
      "technicalAttributeString typeLabel=\"color transfer\">arib-std-b67<",
    ),
  )

  // FIMS 1.3：bmTechnicalAttributeString
  let fims = @standards.render_fims(hdr10)
  assert_true(
    fims.contains(
      "bmTechnicalAttributeInteger typeLabel=\"color transfer (ITU-T H.273)\">16<",
    ),
  )
  assert_true(
    fims.contains(
      "bmTechnicalAttributeString typeLabel=\"color primaries\">bt2020<",
    ),
  )
  assert_true(
    fims.contains(
      "bmTechnicalAttributeString typeLabel=\"color transfer\">smpte2084<",
    ),
  )
  assert_true(
    fims.contains(
      "bmTechnicalAttributeString typeLabel=\"color matrix\">bt2020nc<",
    ),
  )
  assert_true(
    fims.contains(
      "bmTechnicalAttributeString typeLabel=\"color range\">limited<",
    ),
  )
  assert_true(
    @standards.render_fims(hlg).contains(
      "bmTechnicalAttributeString typeLabel=\"color transfer\">arib-std-b67<",
    ),
  )

  // reVTMD 0.1：既有 <color> 的整数子元素保留，名称子元素并列
  let rev = @standards.render_revtmd(hdr10)
  assert_true(rev.contains("<transfer>16</transfer>"))
  assert_true(rev.contains("<primariesName>bt2020</primariesName>"))
  assert_true(rev.contains("<transferName>smpte2084</transferName>"))
  assert_true(rev.contains("<matrixName>bt2020nc</matrixName>"))
  assert_true(rev.contains("<range>limited</range>"))
  assert_true(
    @standards.render_revtmd(hlg).contains(
      "<transferName>arib-std-b67</transferName>",
    ),
  )

  // MPEG-7：MediaFormat 没有色彩元素，用注释节点如实记（任务允许的诚实注释）
  let m7 = @standards.render_mpeg7(hdr10)
  assert_true(
    m7.contains(
      "color primaries: bt2020 (H.273 9); color transfer: smpte2084 (H.273 16); color matrix: bt2020nc (H.273 9); color range: limited",
    ),
  )
  assert_true(m7.contains("<!--") && m7.contains("-->"))
  assert_true(
    @standards.render_mpeg7(hlg).contains(
      "color transfer: arib-std-b67 (H.273 18)",
    ),
  )

  // NISO-MIX 2.0：有意不写（受控词表不是 H.273 码），不得出现名称或整数条目
  let niso = @standards.render_niso_mix(hdr10)
  assert_false(niso.contains("bt2020"))
  assert_false(niso.contains("smpte2084"))
  assert_false(niso.contains("color"))

  // 无色彩：六标准都不出现色彩条目（没有空标签、没有占位值）
  for
    (name, render) in [
      ("pbcore", @standards.render_pbcore),
      ("ebucore", @standards.render_ebucore),
      ("fims", @standards.render_fims),
      ("revtmd", @standards.render_revtmd),
      ("mpeg7", @standards.render_mpeg7),
      ("niso-mix", @standards.render_niso_mix),
    ] {
    let xml = render(plain)
    assert_false(xml.contains("color primaries"), msg=name)
    assert_false(xml.contains("color transfer"), msg=name)
    assert_false(xml.contains("color matrix"), msg=name)
    assert_false(xml.contains("color range"), msg=name)
    assert_false(xml.contains("color full range"), msg=name)
    assert_false(xml.contains("<color>"), msg=name)
    assert_false(xml.contains("primariesName"), msg=name)
    assert_false(xml.contains("color primaries:"), msg=name)
  }
  // 整数码在表外（如 200）→ 没有名称条目，整数条目照旧
  let odd = sb_probe(sb_mp4_file(color=(200, 2, 3, true)))
  let pbo = @standards.render_pbcore(odd)
  assert_true(
    pbo.contains("annotationType=\"color primaries (ITU-T H.273)\">200<"),
  )
  assert_false(pbo.contains("annotationType=\"color primaries\">"))
  assert_false(pbo.contains("annotationType=\"color transfer\">"))
  assert_false(pbo.contains("annotationType=\"color matrix\">"))
  assert_true(pbo.contains("annotationType=\"color range\">full<"))
}

///|
/// 从报告取第一条视频轨的色彩
fn stdt_video_color(report : @moodiainfo.Report) -> @moodiainfo.ColorInfo? {
  for t in report.tracks {
    match t {
      @moodiainfo.Video(v) => return v.color
      _ => ()
    }
  }
  None
}

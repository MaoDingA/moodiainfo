///|
/// 黑盒：全部 `Report` 由纯内存合成字节经 `probe(memory_reader)` 产出，不手写任何 `Report` / `Track` 字面量。
/// 夹具按 ISO BMFF 盒结构合成（ftyp / moov / mvhd / trak / tkhd / tref / mdia / mdhd / hdlr / minf / stbl / stsd / stts / stsz /
/// stco / esds / colr / tmcd / udta / meta / ilst / text 章节轨），WAV 按 RIFF/WAVE 合成。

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
  @utf8.encode(s)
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
/// tkhd v0；`flags` 写在 version/flags 字（bit 0 = 启用）
fn sb_tkhd(id : Int32, flags~ : Int32 = 0, created~ : Int32 = 0) -> Bytes {
  sb_box(
    "tkhd",
    sb_be32(flags) +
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
fn sb_stsc(entries : Array[(Int32, Int32, Int32)]) -> Bytes {
  let mut body = sb_zeros(4) + sb_be32(entries.length())
  for e in entries {
    body = body + sb_be32(e.0) + sb_be32(e.1) + sb_be32(e.2)
  }
  sb_box("stsc", body)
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
fn sb_stsz_uniform(count : Int32, size~ : Int32 = 1000) -> Bytes {
  sb_box("stsz", sb_zeros(4) + sb_be32(size) + sb_be32(count))
}

///|
fn sb_stsz_table(sizes : Array[Int32]) -> Bytes {
  let mut body = sb_zeros(4) + sb_be32(0) + sb_be32(sizes.length())
  for s in sizes {
    body = body + sb_be32(s)
  }
  sb_box("stsz", body)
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
/// esds：AAC-LC（oti 0x40，streamType 0x15）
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
/// ilst 条目：size + 4 字节键 + `data` 子盒（type 1 = UTF-8）
fn sb_item(key : Bytes, text : String) -> Bytes {
  let data = sb_box("data", sb_be32(1) + sb_zeros(4) + sb_str(text))
  sb_be32(8 + data.length()) + key + data
}

///|
fn sb_ilst(items : Bytes) -> Bytes {
  sb_box(
    "udta",
    sb_box("meta", sb_zeros(4) + sb_hdlr("mdir") + sb_box("ilst", items)),
  )
}

///|
/// QuickTime 文本章节样本：u16 长度 + UTF-8 文本
fn sb_chap_sample(text : String) -> Bytes {
  let t = sb_str(text)
  sb_be16(t.length()) + t
}

///|
fn sb_created_1904() -> Int32 {
  1600000000 + 2082844800
}

// ────────────────────────── 合成文件 ──────────────────────────

///|
/// MP4：H.264（尺寸可配，0 = 未写）+ AAC-LC 48 kHz 立体声 + tmcd 时间码轨（起始帧 24，丢帧标志）+ ilst 标签（含 `& < > " '`）
/// + 可选 QuickTime 章节列表（视频轨 `tref/chap` → `text` 章节轨，三样本 Intro / Part 2 / 尾声）+ 创建 / 修改时间。
/// 时间码样本与章节样本放在 mdat，stco 指到各自载荷起点。
fn sb_mp4_file(
  tc_flags~ : Int32 = 0x19,
  with_tags~ : Bool = true,
  width~ : Int32 = 1920,
  height~ : Int32 = 1080,
  with_chapters~ : Bool = false,
) -> Bytes {
  let created = sb_created_1904()
  let modified = created + 3600
  let video = sb_box(
    "trak",
    sb_tkhd(1, flags=if with_chapters { 1 } else { 0 }, created~) +
    (if with_chapters {
      sb_box("tref", sb_box("chap", sb_be32(4)))
    } else {
      b""
    }) +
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
              sb_visual_head(width, height) + sb_nclx(1, 1, 1, true),
            ),
          ) +
          sb_stsc([(1, 1, 1)]) +
          sb_stts([(72, 1001)]) +
          sb_stsz_uniform(72) +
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
          sb_stsc([(1, 1, 1)]) +
          sb_stts([(50, 2400)]) +
          sb_stsz_uniform(50, size=576) +
          sb_stco([0]),
        ),
      ),
    ),
  )
  let tags = if with_tags {
    sb_ilst(
      sb_item(b"\xA9nam", "Title & <Tag> \"quoted\" 'apos' end") +
      sb_item(b"\xA9too", "Lavf63.1.102"),
    )
  } else {
    b""
  }
  let samples = [
    sb_chap_sample("Intro"),
    sb_chap_sample("Part 2"),
    sb_chap_sample("尾声"),
  ]
  let sizes = samples.map(fn(s) { s.length() })
  let ftyp = sb_ftyp()
  let mdat_payload = sb_be32(24) +
    (if with_chapters { samples[0] + samples[1] + samples[2] } else { b"" })
  let mdat = sb_box("mdat", mdat_payload)
  let probe = sb_moov(
    0,
    0,
    video,
    audio,
    tc_flags~,
    with_chapters~,
    sizes,
    created~,
    modified~,
    tags,
  )
  let tc_offset = ftyp.length() + probe.length() + 8
  ftyp +
  sb_moov(
    tc_offset,
    tc_offset + 4,
    video,
    audio,
    tc_flags~,
    with_chapters~,
    sizes,
    created~,
    modified~,
    tags,
  ) +
  mdat
}

///|
/// moov：mvhd + 视频 / 音频轨 + 时间码轨（stco 指向 mdat 载荷）+ 可选章节轨 + 可选 udta/meta/ilst
fn sb_moov(
  tc_offset : Int32,
  chap_offset : Int32,
  video : Bytes,
  audio : Bytes,
  tc_flags~ : Int32,
  with_chapters~ : Bool,
  sizes : Array[Int32],
  created~ : Int32,
  modified~ : Int32,
  tags : Bytes,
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
        sb_stsz_uniform(1, size=4) +
        sb_stco([tc_offset]) +
        sb_stsc([(1, 1, 1)]),
      ),
    ),
  )
  let tc = sb_box("trak", sb_tkhd(3) + tc_mdia)
  let chap = if with_chapters {
    let text_entry = sb_box("text", sb_zeros(8) + sb_zeros(24))
    let stbl = sb_box(
      "stbl",
      sb_box("stsd", sb_zeros(4) + sb_be32(1) + text_entry) +
      sb_stsc([(1, 3, 1)]) +
      sb_stts([(1, 5000), (1, 3000), (1, 1000)]) +
      sb_stsz_table(sizes) +
      sb_stco([chap_offset]),
    )
    sb_box(
      "trak",
      sb_tkhd(4) +
      sb_box(
        "mdia",
        sb_mdhd(1000, 9000) + sb_hdlr("text") + sb_box("minf", stbl),
      ),
    )
  } else {
    b""
  }
  sb_box(
    "moov",
    sb_mvhd(1000, 2402, created~, modified~) + video + audio + tc + chap + tags,
  )
}

///|
/// WAV PCM 24-bit 48 kHz 立体声，4800 字节数据（800 帧）
fn sb_wav_file() -> Bytes {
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
fn sb_videos(report : @moodiainfo.Report) -> Array[@moodiainfo.VideoTrack] {
  let out = []
  for t in report.tracks {
    match t {
      @moodiainfo.Video(v) => out.push(v)
      _ => ()
    }
  }
  out
}

// ────────────────────────── 英文报告 ──────────────────────────

///|
async test "english report: general, video, audio, timecode, chapters and tags with facts in fixed order" {
  let report = sb_probe(sb_mp4_file(with_chapters=true))
  let en = @i18n.render_text_localized(report, @i18n.En)
  inspect(
    en,
    content=(
      #|General
      #|  Format: MP4
      #|  Profile: Base Media
      #|  File size: 1819 bytes
      #|  Duration: 00:00:02.402
      #|  Duration (ms): 2402
      #|  Overall bit rate: 6058 bit/s
      #|  Streamable layout: true
      #|  Creation time: 2020-09-13T12:26:40Z
      #|  Modification time: 2020-09-13T13:26:40Z
      #|  Track count: 4
      #|  Header size: 1784 bytes
      #|  Data size: 35 bytes
      #|  Footer size: 0 bytes
      #|  Stream size: 1792 bytes
      #|  Bitrate mode: vbr
      #|Video #1
      #|  ID: 1
      #|  Codec: h264
      #|  Codec ID: avc1
      #|  Width: 1920 pixels
      #|  Height: 1080 pixels
      #|  Display aspect ratio: 16:9
      #|  Frame rate: 29.97003 fps
      #|  Frame rate (ratio): 30000/1001
      #|  Color primaries: 1
      #|  Transfer characteristics: 1
      #|  Matrix coefficients: 1
      #|  Color range: Full
      #|  Frame count: 72
      #|  Constant decode interval: true
      #|  Duration: 00:00:02.402
      #|  Duration (ms): 2402
      #|  Default track: false
      #|  Bitrate mode: cbr
      #|Audio #1
      #|  ID: 2
      #|  Codec: aac
      #|  Codec ID: mp4a-40-2
      #|  Channel(s): 2
      #|  Sampling rate: 48000 Hz
      #|  Duration: 00:00:02.500
      #|  Duration (ms): 2500
      #|  Default track: false
      #|  Bitrate mode: vbr
      #|  AAC object type: 2
      #|  Samples per frame: 1024
      #|Timecode #1
      #|  ID: 3
      #|  Codec ID: tmcd
      #|  Start timecode: 00:00:00;24
      #|  Drop frame: true
      #|  Start frame: 24
      #|  Timescale: 30000
      #|  Frame duration: 1001
      #|  Frame count: 71
      #|  Bit rate: 13 bit/s
      #|  Duration: 00:00:02.402
      #|  Duration (ms): 2402
      #|Data #1
      #|  ID: 4
      #|  Source track kind: chapter
      #|  Codec ID: text
      #|  Bit rate: 20 bit/s
      #|  Duration: 00:00:09.000
      #|  Duration (ms): 9000
      #|Chapter #1
      #|  Index: 1
      #|  Title: Intro
      #|  Start: 00:00:00.000
      #|  Start (ms): 0
      #|  End: 00:00:05.000
      #|  End (ms): 5000
      #|Chapter #2
      #|  Index: 2
      #|  Title: Part 2
      #|  Start: 00:00:05.000
      #|  Start (ms): 5000
      #|  End: 00:00:08.000
      #|  End (ms): 8000
      #|Chapter #3
      #|  Index: 3
      #|  Title: 尾声
      #|  Start: 00:00:08.000
      #|  Start (ms): 8000
      #|Tags
      #|  ©nam: Title & <Tag> "quoted" 'apos' end
      #|  ©too: Lavf63.1.102
    ),
  )
  // 确定性
  assert_eq(@i18n.render_text_localized(report, @i18n.En), en)
}

///|
async test "chinese report: same structure, consistent terms, same facts, no english labels leak" {
  let report = sb_probe(sb_mp4_file(with_chapters=true))
  let zh = @i18n.render_text_localized(report, @i18n.Zh)
  assert_true(zh.has_prefix("常规\n  格式: MP4\n  档位: Base Media\n"))
  assert_true(zh.contains("  文件大小: \{report.file_size} 字节\n"))
  assert_true(zh.contains("  时长: 00:00:02.402\n"))
  assert_true(
    zh.contains(
      "视频 #1\n  编号: 1\n  编解码器: h264\n  编解码器标识: avc1\n",
    ),
  )
  assert_true(
    zh.contains(
      "  宽度: 1920 像素\n  高度: 1080 像素\n  显示宽高比: 16:9\n",
    ),
  )
  assert_true(
    zh.contains(
      "  帧率: 29.97003 帧/秒\n  帧率（分数）: 30000/1001\n",
    ),
  )
  assert_true(
    zh.contains(
      "  色彩原色: 1\n  传递特性: 1\n  矩阵系数: 1\n  色彩范围: 全范围\n",
    ),
  )
  assert_true(
    zh.contains(
      "音频 #1\n  编号: 2\n  编解码器: aac\n  编解码器标识: mp4a-40-2\n  声道数: 2\n  采样率: 48000 赫兹\n",
    ),
  )
  assert_true(
    zh.contains(
      "时间码 #1\n  编号: 3\n  编解码器标识: tmcd\n  起始时间码: 00:00:00;24\n  丢帧: true\n  起始帧: 24\n",
    ),
  )
  assert_true(
    zh.contains("数据 #1\n  编号: 4\n  源轨道种类: chapter\n"),
  )
  assert_true(
    zh.contains(
      "章节 #1\n  序号: 1\n  标题: Intro\n  开始: 00:00:00.000\n",
    ),
  )
  assert_true(zh.contains("章节 #3\n  序号: 3\n  标题: 尾声\n"))
  assert_true(
    zh.contains("标签\n  ©nam: Title & <Tag> \"quoted\" 'apos' end\n"),
  )
  // 英文标签不漏进中文报告（键名/原值除外）
  for
    leak in [
      "General", "Video #", "Frame rate", "Channel(s)", "Duration:", "Tags",
    ] {
    assert_false(
      zh.contains(leak),
      msg="中文报告漏出英文标签 \{leak}",
    )
  }
  // 两种语言行数相同（同样的省略规则）
  let en = @i18n.render_text_localized(report, @i18n.En)
  assert_eq(
    zh.split("\n").collect().length(),
    en.split("\n").collect().length(),
  )
}

// ────────────────────────── 缺失省略 / 零尺寸 / 边界 ──────────────────────────

///|
async test "missing facts are omitted as whole lines; aac without bit depth and avc1 without avcC have none" {
  let report = sb_probe(sb_mp4_file(with_tags=false))
  let en = @i18n.render_text_localized(report, @i18n.En)
  // AAC-LC 的 ASC 不带位深 → 音频节没有 Bit depth；avc1 无 avcC → 视频节没有 Chroma subsampling / Scan type
  assert_false(en.contains("Bit depth"))
  assert_false(en.contains("Chroma subsampling"))
  assert_false(en.contains("Scan type"))
  assert_false(en.contains("Title:"))
  assert_false(en.contains("Language:"))
  // 没有章节 / 标签 → 这两节不出现
  assert_false(en.contains("Chapter #"))
  assert_false(en.contains("Tags"))
  assert_false(en.contains("Data #"))
  // 没有 Level / Tier / Rotation / HDR
  for absent in ["Level", "Tier", "Rotation", "Maximum content light level"] {
    assert_false(en.contains(absent), msg="不应出现 \{absent}")
  }
}

///|
async test "zero video dimensions: width / height / aspect lines omitted, other video facts kept" {
  for (w, h) in [(0, 0), (0, 1080), (1920, 0)] {
    let report = sb_probe(sb_mp4_file(width=w, height=h))
    assert_eq(sb_videos(report).length(), 1)
    for locale in [@i18n.En, @i18n.Zh] {
      let text = @i18n.render_text_localized(report, locale)
      assert_false(text.contains("Width"), msg="宽为 0 不应写 Width")
      assert_false(text.contains("Height"), msg="高为 0 不应写 Height")
      assert_false(text.contains("宽度"))
      assert_false(text.contains("高度"))
      assert_false(text.contains("aspect"))
      assert_false(text.contains("宽高比"))
      assert_false(text.contains(" 0 pixels"))
      assert_false(text.contains(" 0 像素"))
      // 编码 / 帧率 / 色彩照常
      assert_true(text.contains("h264"))
      assert_true(text.contains("29.97003"))
      assert_true(text.contains("30000/1001"))
    }
  }
}

///|
async test "wav, empty and unknown containers: honest minimal reports in both languages" {
  let wav = sb_probe(sb_wav_file())
  let en = @i18n.render_text_localized(wav, @i18n.En)
  assert_true(en.contains("General\n  Format: WAV\n"))
  assert_true(en.contains("Audio #1\n  ID: 1\n  Codec: pcm_s24le\n"))
  assert_true(
    en.contains(
      "  Channel(s): 2\n  Sampling rate: 48000 Hz\n  Bit depth: 24 bits\n",
    ),
  )
  assert_true(en.contains("  Duration: 00:00:00.017\n"))
  assert_false(en.contains("Video"))
  assert_false(en.contains("Timecode"))
  let zh = @i18n.render_text_localized(wav, @i18n.Zh)
  assert_true(zh.contains("常规\n  格式: WAV\n"))
  assert_true(
    zh.contains("音频 #1\n  编号: 1\n  编解码器: pcm_s24le\n"),
  )
  assert_true(
    zh.contains("  声道数: 2\n  采样率: 48000 赫兹\n  位深: 24 位\n"),
  )
  // 空文件 / 未知容器：只有 General 的格式与大小
  let empty = sb_probe(b"")
  assert_eq(empty.container, @moodiainfo.Container::Unknown)
  let e = @i18n.render_text_localized(empty, @i18n.En)
  assert_eq(
    e, "General\n  Format: Unknown\n  File size: 0 bytes\n  Track count: 0",
  )
  let z = @i18n.render_text_localized(empty, @i18n.Zh)
  assert_eq(
    z, "常规\n  格式: Unknown\n  文件大小: 0 字节\n  轨道数: 0",
  )
  let unknown = sb_probe(sb_str("not a media file at all, just bytes"))
  assert_eq(
    @i18n.render_text_localized(unknown, @i18n.En),
    "General\n  Format: Unknown\n  File size: 35 bytes\n  Track count: 0",
  )
  assert_eq(
    @i18n.render_text_localized(unknown, @i18n.Zh),
    "常规\n  格式: Unknown\n  文件大小: 35 字节\n  轨道数: 0",
  )
}

///|
/// 黑盒：全部 `Report` 由纯内存合成字节经 `probe(memory_reader)` 产出，不手写任何 `Report` / `Track` 字面量；
/// 夹具与 i18n 包的测试各自独立持有（两包解耦）。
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

// ────────────────────────── 渲染 ──────────────────────────

///|
async test "general section: file-level facts land, missing facts are empty strings, no units" {
  let report = sb_probe(sb_mp4_file())
  let out = @template.format_with_template(
    report, "General;%Format%|%Profile%|%FileSize%|%Duration%|%DurationMs%|%OverallBitRate%|%Streamable%|%Created%|%TrackCount%",
  ).unwrap()
  inspect(
    out,
    content="MP4|Base Media|\{report.file_size}|00:00:02.402|2402|\{report.bitrate.unwrap()}|true|2020-09-13T12:26:40Z|3",
  )
  // 缺失字段展开为空串，不是 None / 0
  let missing = @template.format_with_template(
    sb_probe(sb_mp4_file(with_tags=false)),
    "General;[%Modified%][%Tag:absent%]",
  ).unwrap()
  assert_eq(missing, "[2020-09-13T13:26:40Z][]")
  let no_mod = @template.format_with_template(
    sb_probe(sb_mp4_file()),
    "General;<%Tag:\u{00A9}nam%>",
  ).unwrap()
  assert_eq(no_mod, "<Title & <Tag> \"quoted\" 'apos' end>")
  // 同键多条标签按序 ", " 连接
  assert_eq(
    @template.format_with_template(
      sb_probe(sb_mp4_file()),
      "General;%Tag:\u{00A9}too%",
    ).unwrap(),
    "Lavf63.1.102",
  )
}

///|
async test "track sections render once per track in order; section without tracks emits nothing" {
  let report = sb_probe(sb_mp4_file(with_chapters=true))
  let out = @template.format_with_template(
    report, "Video;%ID%:%Codec%:%CodecID%:%Width%x%Height%\nAudio;%ID%:%Codec%:%Channels%/%SampleRate%\nTimecode;%ID%:%StartTimecode%\nData;%ID%:%Kind%\nChapter;%Index%:%Title%@%Start%\nSubtitle;%ID%",
  ).unwrap()
  assert_eq(
    out,
    (
      #|1:h264:avc1:1920x1080
      #|2:aac:2/48000
      #|3:00:00:00;24
      #|4:chapter
      #|1:Intro@00:00:00.000
      #|2:Part 2@00:00:05.000
      #|3:尾声@00:00:08.000
    ),
  )
  // 重复节各成一段、保持行序
  let twice = @template.format_with_template(
    report, "Audio;%ID%\nVideo;%Width%\nAudio;%SampleRate%",
  ).unwrap()
  assert_eq(twice, "2\n1920\n48000")
  // 单行模式：没有节前缀 → 整体按 General
  let single = @template.format_with_template(
    report, "%Format% (%TrackCount% tracks)",
  ).unwrap()
  assert_eq(single, "MP4 (4 tracks)")
  // 换行保留在单行模式里
  assert_eq(
    @template.format_with_template(report, "%Format%\n%FileSize%").unwrap(),
    "MP4\n\{report.file_size}",
  )
}

///|
async test "field values are bare numbers and ratios; aspect / framerate exact; color as original ints" {
  let report = sb_probe(sb_mp4_file())
  let out = @template.format_with_template(
    report, "Video;%FrameRate%|%FrameRateRatio%|%AspectRatio%|%ColorPrimaries%|%Transfer%|%Matrix%|%ColorSpace%|%ColorRange%|%FrameCount%|%ConstantFrameRate%|%ScanType%|%BitDepth%|%ChromaSubsampling%|%Rotation%|%Level%|%Tier%",
  ).unwrap()
  // AAC/avc1 夹具没有扫描方式 / 位深 / 色度 / 旋转 / 层级 / 档位层级 → 空串
  assert_eq(out, "29.97003|30000/1001|16:9|1|1|1|1|Full|72|true||||||")
  // 全部轨道字段名都能在同一节编译并渲染（不适用者为空）
  let all = @template.supported_fields().map(fn(f) { "%\{f}%" }).join("|")
  let video = @template.format_with_template(report, "Video;\{all}").unwrap()
  assert_true(video.contains("|29.97003|"))
  assert_true(video.contains("|30000/1001|"))
  assert_false(video.contains("None"))
  assert_false(video.contains("Some("))
}

///|
async test "zero dimensions: Width / Height / AspectRatio expand to empty, other facts stay" {
  for (w, h) in [(0, 0), (0, 1080), (1920, 0)] {
    let report = sb_probe(sb_mp4_file(width=w, height=h))
    assert_eq(sb_videos(report).length(), 1)
    let out = @template.format_with_template(
      report, "Video;[%Width%][%Height%][%AspectRatio%][%Codec%][%FrameRateRatio%]",
    ).unwrap()
    assert_eq(out, "[][][][h264][30000/1001]", msg="\{w}x\{h}")
  }
}

///|
async test "wav, empty and unknown containers: honest output, compile error propagates" {
  let wav = sb_probe(sb_wav_file())
  assert_eq(
    @template.format_with_template(
      wav, "General;%Format%;%FileSize%\nAudio;%Codec%;%Channels%;%SampleRate%;%BitDepth%;%DurationMs%;%Samples%\nVideo;%Width%",
    ).unwrap(),
    "WAV;\{wav.file_size}\npcm_s24le;2;48000;24;17;\{sb_audio_samples(wav)}",
  )
  let empty = sb_probe(b"")
  assert_eq(
    @template.format_with_template(
      empty, "General;%Format%/%FileSize%/%TrackCount%\nVideo;%Width%\nChapter;%Title%",
    ).unwrap(),
    "Unknown/0/0",
  )
  let unknown = sb_probe(sb_str("not a media file at all, just bytes"))
  assert_eq(
    @template.format_with_template(unknown, "%Format%").unwrap(),
    "Unknown",
  )
  // 编译错误原样透传，不渲染
  let e = @template.format_with_template(empty, "Video;%ChannelLayout%").unwrap_err()
  assert_eq(e.to_string(), "未知字段 ChannelLayout (at offset 6)")
  // 渲染两次相同；先编译再渲染与便捷组合一致
  let t = @template.compile_template("General;%Format%").unwrap()
  assert_eq(
    @template.render_template(empty, t),
    @template.render_template(empty, t),
  )
  assert_eq(
    @template.render_template(empty, t),
    @template.format_with_template(empty, "General;%Format%").unwrap(),
  )
}

///|
/// 第一条音频轨的每声道采样数（测试辅助）
fn sb_audio_samples(report : @moodiainfo.Report) -> String {
  for t in report.tracks {
    match t {
      @moodiainfo.Audio(a) => return a.samples.unwrap_or(-1L).to_string()
      _ => ()
    }
  }
  "-1"
}

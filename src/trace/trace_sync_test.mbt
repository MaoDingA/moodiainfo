///|
/// 同步黑盒：全部输入是纯内存合成字节（ISO BMFF / RIFF 家族 / EBML / FLAC），不读文件系统。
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
fn sb_le16(v : Int32) -> Bytes {
  [(v & 0xFF).to_byte(), ((v >> 8) & 0xFF).to_byte()]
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
/// QuickTime `tmcd` 介质盒（36 字节：8 头 + 28 字节体），镜像项目真样本 `timecode_mov_qt.mov` 的布局：
/// +0..11 保留 / +12 时间码标志位（4 字节 BE）/ +16 TimeScale / +20 FrameDuration / +24..27 尾部（真样本为 `00 19 00 00`）
fn sb_tmcd_entry(
  timescale : Int32,
  frame_duration : Int32,
  flags : Int32,
  tail~ : Bytes = b"\x00\x19\x00\x00",
) -> Bytes {
  b"\x00\x00\x00\x24tmcd" +
  sb_zeros(12) +
  sb_be32(flags) +
  sb_be32(timescale) +
  sb_be32(frame_duration) +
  tail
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
  tc_tail~ : Bytes = b"\x00\x19\x00\x00",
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
    tc_tail~,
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
    tc_tail~,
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
  tc_tail~ : Bytes,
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
        sb_box(
          "stsd",
          sb_zeros(4) +
          sb_be32(1) +
          sb_tmcd_entry(30000, 1001, tc_flags, tail=tc_tail),
        ) +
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

// ────────────────────────── 更多合成输入 ──────────────────────────

///|
/// RIFF chunk：id + le32 长度 + 载荷 + 奇数补齐
fn sb_chunk(id : Bytes, body : Bytes) -> Bytes {
  let padded = if body.length() % 2 == 1 { body + b"\x00" } else { body }
  id + sb_le32(body.length()) + padded
}

///|
fn sb_list(list_type : Bytes, body : Bytes) -> Bytes {
  sb_chunk(b"LIST", list_type + body)
}

///|
/// RIFF / RF64 根：kind + le32 + form + 体；size 按实际长度算（或显式给）
fn sb_riff(
  form : Bytes,
  body : Bytes,
  kind~ : Bytes = b"RIFF",
  declared_size~ : Int32 = -1,
) -> Bytes {
  let n = if declared_size < 0 { body.length() + 4 } else { declared_size }
  kind + sb_le32(n) + form + body
}

///|
/// AVI：LIST hdrl{avih, LIST strl{strh(vids), strf(40 字节位图头)}} + LIST movi{00dc} + idx1
fn sb_avi_file() -> Bytes {
  // avih：micro_sec_per_frame / max_bytes_per_sec / padding / flags / total_frames / initial_frames / streams / suggested_buffer / width / height
  let avih_body = sb_le32(33367) +
    sb_le32(1000000) +
    sb_le32(0) +
    sb_le32(0x10) +
    sb_le32(250) +
    sb_le32(0) +
    sb_le32(2) +
    sb_le32(0) +
    sb_le32(1920) +
    sb_le32(1080) +
    Bytes::make(16, b'\x00')
  let strh_body = b"vids" +
    b"DIB " +
    Bytes::make(12, b'\x00') +
    sb_le32(1) +
    sb_le32(25) +
    sb_le32(0) +
    sb_le32(250) +
    Bytes::make(16, b'\x00')
  let strf_body = sb_le32(40) +
    sb_le32(1920) +
    sb_le32(1080) +
    sb_le16(1) +
    sb_le16(24) +
    b"DIB " +
    sb_le32(0) +
    sb_le32(0) +
    sb_le32(0) +
    sb_le32(0) +
    sb_le32(0)
  let hdrl = sb_list(
    b"hdrl",
    sb_chunk(b"avih", avih_body) +
    sb_list(
      b"strl",
      sb_chunk(b"strh", strh_body) + sb_chunk(b"strf", strf_body),
    ),
  )
  let movi = sb_list(b"movi", sb_chunk(b"00dc", Bytes::make(100, b'\x5A')))
  let idx1 = sb_chunk(
    b"idx1",
    sb_le32(1) + b"00dc" + sb_le32(0x10) + sb_le32(4) + sb_le32(100),
  )
  sb_riff(b"AVI ", hdrl + movi + idx1)
}

///|
/// EBML VINT 编码：`len` 字节，首字节 marker；值必须能放进 7×len 位
fn sb_vint(value : Int64, len~ : Int32) -> Bytes {
  let out = Bytes::makei(len, fn(i) {
    ((value >> (8 * (len - 1 - i))) & 0xFF).to_byte()
  })
  Bytes::from_array([out[0] | (0x80 >> (len - 1)).to_byte()]) +
  out[1:].to_owned()
}

///|
/// EBML 元素：id（1–4 字节 VINT，带 marker）+ size VINT（按值选最短长度）+ 载荷
fn sb_el(id : Int64, payload : Bytes, size~ : Int64 = -1L) -> Bytes {
  let id_len = if id > 0xFFFFFF {
    4
  } else if id > 0xFFFF {
    3
  } else if id > 0xFF {
    2
  } else {
    1
  }
  let id_bytes = Bytes::makei(id_len, fn(i) {
    ((id >> (8 * (id_len - 1 - i))) & 0xFF).to_byte()
  })
  let real = if size < 0L { payload.length().to_int64() } else { size }
  let size_bytes = if real < 127L {
    sb_vint(real, len=1)
  } else if real < 16383L {
    sb_vint(real, len=2)
  } else if real < 2097151L {
    sb_vint(real, len=3)
  } else {
    // 未知尺寸：8 字节，去 marker 后 56 位全 1
    b"\x01\xFF\xFF\xFF\xFF\xFF\xFF\xFF"
  }
  id_bytes + size_bytes + payload
}

///|
fn sb_uint_el(id : Int64, v : Int64) -> Bytes {
  sb_el(
    id,
    if v <= 0xFFL {
      Bytes::from_array([v.to_byte()])
    } else {
      sb_be16(v.to_int())
    },
  )
}

///|
fn sb_float_el(id : Int64, bits : Int32) -> Bytes {
  sb_el(id, sb_be32(bits))
}

///|
/// Matroska：EBML 头 + 未知尺寸 Segment{Info{TimecodeScale, Duration 10000.0}, Tracks{TrackEntry{…, Video}}, Cluster{Timecode, SimpleBlock}}
fn sb_mkv_file() -> Bytes {
  let ebml = sb_el(
    0x1A45DFA3,
    sb_uint_el(0x4286, 1) +
    sb_uint_el(0x42F7, 4) +
    sb_uint_el(0x42F2, 2) +
    sb_el(0x4282, b"matroska") +
    sb_uint_el(0x4287, 4) +
    sb_uint_el(0x4285, 2),
  )
  let info = sb_el(
    0x1549A966,
    sb_el(0x2AD7B1, b"\x0F\x42\x40") +
    sb_float_el(0x4489, 0x461C4000) +
    sb_el(0x4D80, b"mux") +
    sb_el(0x5741, b"writer"),
  )
  let video = sb_el(0xE0, sb_uint_el(0xB0, 1920) + sb_uint_el(0xBA, 1080))
  let entry = sb_el(
    0xAE,
    sb_uint_el(0xD7, 1) +
    sb_uint_el(0x73C5, 1) +
    sb_uint_el(0x83, 1) +
    sb_el(0x86, b"V_MPEG4/ISO/AVC") +
    video,
  )
  let tracks = sb_el(0x1654AE6B, entry)
  let cluster = sb_el(
    0x1F43B675,
    sb_uint_el(0xE7, 0) + sb_el(0xA3, Bytes::make(20, b'\x7F')),
  )
  let segment = sb_el(0x18538067, info + tracks + cluster, size=9999999L)
  ebml + segment
}

///|
/// FLAC：魔数 + STREAMINFO（is_last）+ 音频帧区
fn sb_flac_file(frames~ : Int32 = 300) -> Bytes {
  // 10 字节块大小 / 帧大小 + 8 字节（20 位采样率 48000、3 位声道 2、5 位位深 24、36 位总采样 800）+ 16 字节 MD5
  let si = sb_be16(4096) +
    sb_be16(4096) +
    b"\x00\x00\x00\x00\x00\x00" +
    b"\x0B\xB8\x03\x70\x00\x00\x03\x20" +
    Bytes::make(16, b'\x00')
  let head = Bytes::from_array([0x80, 0x00, 0x00, 0x22])
  b"fLaC" + head + si + Bytes::make(frames, b'\xF8')
}

///|
/// RF64：ds64 + fmt + data（声明 0xFFFFFFFF）
fn sb_rf64_file() -> Bytes {
  let ds64 = sb_chunk(
    b"ds64",
    sb_le32(100) + sb_le32(4844) + sb_le32(800) + sb_le32(0),
  )
  let fmt = sb_chunk(
    b"fmt ", b"\x01\x00\x02\x00\x80\xBB\x00\x00\x00\x65\x04\x00\x06\x00\x18\x00",
  )
  let data = b"data" + sb_le32(0xFFFFFFFF) + Bytes::make(4800, b'\x00')
  sb_riff(b"WAVE", ds64 + fmt + data, kind=b"RF64")
}

// ────────────────────────── 工具 ──────────────────────────

///|
/// 与文本渲染一致的 size 列：十进制右对齐 10 位。
fn tt_pad10(v : Int64) -> String {
  let mut s = v.to_string()
  while s.length() < 10 {
    s = " " + s
  }
  s
}

///|
fn tr_find(
  nodes : Array[@trace.TraceNode],
  name : String,
) -> Array[@trace.TraceNode] {
  let out = []
  for n in nodes {
    if n.name == name {
      out.push(n)
    }
    out.append(tr_find(n.children, name))
  }
  out
}

///|
fn tr_first(
  nodes : Array[@trace.TraceNode],
  name : String,
) -> @trace.TraceNode raise {
  let all = tr_find(nodes, name)
  if all.length() == 0 {
    fail("no node \{name}")
  }
  all[0]
}

///|
fn tr_field(node : @trace.TraceNode, key : String) -> String? {
  for f in node.fields {
    if f.key == key {
      return Some(f.value)
    }
  }
  None
}

///|
fn tr_top_names(r : @trace.TraceReport) -> Array[String] {
  r.nodes.map(fn(n) { n.name })
}

// ────────────────────────── ISO BMFF ──────────────────────────

///|
test "isobmff: mp4 top boxes, container nesting and key header fields" {
  let data = sb_mp4_file()
  let r = @trace.trace_bytes(data)
  assert_eq(r.schema_version, "1.0")
  assert_eq(r.format, "isobmff")
  assert_eq(r.total_size, data.length().to_int64())
  assert_eq(r.bytes_analyzed, r.total_size)
  assert_false(r.truncated)
  assert_eq(r.stop_reason, None)
  assert_eq(tr_top_names(r), ["ftyp", "moov", "mdat"])
  let ftyp = r.nodes[0]
  assert_eq(ftyp.offset, 0L)
  assert_eq(ftyp.header_size, 8)
  assert_eq(tr_field(ftyp, "major_brand"), Some("isom"))
  assert_eq(tr_field(ftyp, "minor_version"), Some("0"))
  assert_eq(tr_field(ftyp, "compatible_brands"), Some("isom,iso2,avc1,mp41"))
  let moov = r.nodes[1]
  assert_eq(moov.kind, "box")
  assert_eq(moov.children.map(fn(c) { c.name }), [
    "mvhd", "trak", "trak", "trak", "udta",
  ])
  let mvhd = moov.children[0]
  assert_eq(tr_field(mvhd, "timescale"), Some("1000"))
  assert_eq(tr_field(mvhd, "duration"), Some("2402"))
  let video_trak = moov.children[1]
  let tkhd = video_trak.children[0]
  assert_eq(tr_field(tkhd, "track_id"), Some("1"))
  assert_eq(tr_field(tkhd, "enabled"), Some("false"))
  let mdia = video_trak.children[1]
  assert_eq(mdia.children.map(fn(c) { c.name }), ["mdhd", "hdlr", "minf"])
  assert_eq(tr_field(mdia.children[0], "timescale"), Some("30000"))
  assert_eq(tr_field(mdia.children[1], "handler_type"), Some("vide"))
  let stbl = mdia.children[2].children[0]
  assert_eq(stbl.name, "stbl")
  assert_eq(stbl.children.map(fn(c) { c.name }), [
    "stsd", "stsc", "stts", "stsz", "stco",
  ])
  let stsd = stbl.children[0]
  assert_eq(tr_field(stsd, "entry_count"), Some("1"))
  assert_eq(tr_field(stsd, "first_entry_type"), Some("avc1"))
  assert_eq(tr_field(stbl.children[2], "entry_count"), Some("1"))
  assert_eq(tr_field(stbl.children[3], "sample_count"), Some("72"))
  let stbl_off = stbl.offset
  assert_eq(stsd.offset, stbl_off + 8L)
  assert_eq(stsd.size, 8L + 8L + 8L + 78L + 19L) // 盒头 + version/flags 与计数 + avc1 条目头 + 78 固定头 + colr 盒(8+11)
  let mdat = r.nodes[2]
  assert_eq(mdat.size, 8L + 4L) // 盒头 + tmcd 样本（无章节时 mdat 只有 4 字节载荷）
  // 52 = 顶层 3（ftyp moov mdat）+ moov 直接子 5（mvhd trak×3 udta）+ 视频 trak 子树 13（tkhd mdia mdhd hdlr minf stbl stsd avc1 colr stsc stts stsz stco）
  //    + 音频 trak 子树 13（同上，条目 mp4a 下是 esds）+ tmcd trak 子树 11（无 stts、条目 tmcd 无子盒）+ udta 子树 7（meta hdlr ilst ©nam data ©too data）
  assert_eq(@trace.tr_count_nodes(r.nodes), 52)
}

///|
test "isobmff: colr fields, tmcd fields, chapter track tref, ilst nesting and 16.16 width" {
  let data = sb_mp4_file(with_chapters=true)
  let r = @trace.trace_bytes(data)
  let colr = tr_first(r.nodes, "colr")
  assert_eq(tr_field(colr, "colour_type"), Some("nclx"))
  assert_eq(tr_field(colr, "primaries"), Some("1"))
  assert_eq(tr_field(colr, "transfer"), Some("1"))
  assert_eq(tr_field(colr, "matrix"), Some("1"))
  assert_eq(tr_field(colr, "full_range"), Some("true"))
  let tmcd = tr_first(r.nodes, "tmcd")
  assert_eq(tr_field(tmcd, "timescale"), Some("30000"))
  assert_eq(tr_field(tmcd, "frame_duration"), Some("1001"))
  // 标志位在体内 +12（4 字节 BE）：夹具写 25（bit0 = 1 丢帧）；尾部 +24..27 镜像真样本为 00 19 00 00（25 落在 +25），不读
  assert_eq(tr_field(tmcd, "flags"), Some("25"))
  assert_eq(tr_field(tmcd, "drop_frame"), Some("true"))
  assert_eq(tr_field(tmcd, "num_frames"), None)
  assert_eq(tmcd.header_size, 8)
  assert_eq(tmcd.size, 36L)
  assert_false(
    @trace.trace_to_text(@trace.trace_bytes(sb_mp4_file())).contains("1638400"),
  )
  // 非丢帧（bit0 = 0）与丢帧（bit0 = 1）靠体内 +12 区分；尾部 +25 仍是 0x19 = 25，证明 +12 与尾部不混读
  let nd = tr_first(
    @trace.trace_bytes(sb_mp4_file(tc_flags=0x18, with_tags=false)).nodes,
    "tmcd",
  )
  assert_eq(tr_field(nd, "flags"), Some("24"))
  assert_eq(tr_field(nd, "drop_frame"), Some("false"))
  assert_eq(tr_field(nd, "num_frames"), None)
  assert_eq(tr_field(nd, "timescale"), Some("30000"))
  assert_eq(tr_field(nd, "frame_duration"), Some("1001"))
  // 项目真样本 timecode_mov_qt.mov 的 tmcd 盒原字节（36 字节，尾部 00 19 00 00）：flags=0 / ts=50 / fd=2，不吐 +24 的假值
  let real_tmcd = Bytes::from_array([
    0x00, 0x00, 0x00, 0x24, 0x74, 0x6D, 0x63, 0x64, 0x00, 0x00, 0x00, 0x00, 0x00,
    0x00, 0x00, 0x01, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00,
    0x00, 0x32, 0x00, 0x00, 0x00, 0x02, 0x00, 0x19, 0x00, 0x00,
  ])
  assert_eq(real_tmcd.length(), 36)
  let real_moov = sb_box(
    "moov",
    sb_mvhd(1000, 1) +
    sb_box(
      "trak",
      sb_tkhd(3) +
      sb_box(
        "mdia",
        sb_mdhd(50, 1) +
        sb_hdlr("tmcd") +
        sb_box(
          "minf",
          sb_box("stbl", sb_box("stsd", sb_zeros(4) + sb_be32(1) + real_tmcd)),
        ),
      ),
    ),
  )
  let rr = @trace.trace_bytes(sb_ftyp() + real_moov)
  assert_eq(rr.stop_reason, None)
  let rt = tr_first(rr.nodes, "tmcd")
  assert_eq(rt.size, 36L)
  assert_eq(tr_field(rt, "flags"), Some("0"))
  assert_eq(tr_field(rt, "drop_frame"), Some("false"))
  assert_eq(tr_field(rt, "timescale"), Some("50"))
  assert_eq(tr_field(rt, "frame_duration"), Some("2"))
  assert_eq(tr_field(rt, "num_frames"), None)
  assert_false(@trace.trace_to_text(rr).contains("1638400"))
  let tref = tr_first(r.nodes, "tref")
  assert_eq(tref.children.map(fn(c) { c.name }), ["chap"])
  let ilst = tr_first(r.nodes, "ilst")
  assert_eq(ilst.children.length(), 2)
  assert_eq(ilst.children[0].name, "\\xA9nam")
  assert_eq(ilst.children[0].children.map(fn(c) { c.name }), ["data"])
  // tkhd 末尾 8 字节是 16.16 定点：夹具写 0 → width / height 显示 0.000000（定点换算的白盒断言另测）
  let tkhd = tr_first(r.nodes, "tkhd")
  assert_eq(tr_field(tkhd, "width"), Some("0.000000"))
  assert_eq(tr_field(tkhd, "height"), Some("0.000000"))
}

///|
test "isobmff: mdat size=0 extends to end (to-end), largesize header, oversized largesize truncated" {
  // size=0 的 mdat：size_known=false，size 到末尾
  let ftyp = sb_ftyp()
  let moov = sb_box("moov", sb_mvhd(1000, 10))
  let data = ftyp + moov + b"\x00\x00\x00\x00mdat" + Bytes::make(5, b'\x11')
  let r = @trace.trace_bytes(data)
  let mdat = r.nodes[2]
  assert_false(mdat.size_known)
  assert_eq(mdat.size, 8L + 5L)
  assert_false(mdat.truncated)
  assert_true(@trace.trace_to_text(r).contains("(to-end)"))
  // largesize：头 16 字节
  let big = sb_ftyp() +
    sb_box("moov", sb_mvhd(1000, 10)) +
    b"\x00\x00\x00\x01mdat" +
    sb_be32(0) +
    sb_be32(16 + 3) +
    Bytes::make(3, b'\x22')
  let r2 = @trace.trace_bytes(big)
  assert_eq(r2.nodes[2].header_size, 16)
  assert_eq(r2.nodes[2].size, 16L + 3L)
  // largesize 声明超出输入：裁短并标 truncated
  let big2 = sb_ftyp() +
    b"\x00\x00\x00\x01mdat" +
    sb_be32(0) +
    sb_be32(100000) +
    Bytes::make(3, b'\x22')
  let r3 = @trace.trace_bytes(big2)
  assert_true(r3.nodes[1].truncated)
  assert_eq(r3.nodes[1].size, r3.total_size - r3.nodes[1].offset)
}

///|
test "isobmff: truncated head, size below header and overflowing offset are reported without panic" {
  // 顶层只剩 5 字节：不足一个头 → truncated_input
  let r = @trace.trace_bytes(sb_ftyp() + b"\x00\x00\x00\x08")
  assert_true(r.truncated)
  assert_eq(r.stop_reason, Some("truncated_input"))
  assert_eq(r.nodes.length(), 1)
  // size=4 < 8 → invalid
  let bad = sb_ftyp() + b"\x00\x00\x00\x04moov"
  let r2 = @trace.trace_bytes(bad)
  assert_eq(r2.stop_reason, Some("invalid"))
  assert_eq(r2.nodes.length(), 1)
  // 容器内的子盒声明越过父边界：裁到父边界
  let moov = sb_box("moov", b"\x00\x00\x00\x20mvhd" + Bytes::make(12, b'\x00'))
  let r3 = @trace.trace_bytes(sb_ftyp() + moov)
  let mvhd = r3.nodes[1].children[0]
  assert_true(mvhd.truncated)
  assert_eq(mvhd.size, r3.nodes[1].size - 8L)
}

///|
test "isobmff: max_nodes and max_depth limits stop with reason and keep partial tree" {
  let data = sb_mp4_file()
  let r = @trace.trace_bytes(data, limits={
    max_depth: 16,
    max_nodes: 3,
    max_bytes: 0L,
  })
  assert_eq(r.stop_reason, Some("max_nodes"))
  assert_true(r.truncated)
  assert_eq(@trace.tr_count_nodes(r.nodes), 3)
  let r2 = @trace.trace_bytes(data, limits={
    max_depth: 1,
    max_nodes: 4096,
    max_bytes: 0L,
  })
  assert_eq(r2.stop_reason, Some("max_depth"))
  // moov 的子（depth 1）已列出，但不再下钻到 trak 内
  let moov = r2.nodes[1]
  assert_eq(moov.children.length(), 5)
  assert_eq(moov.children[1].children.length(), 0)
  assert_eq(r2.limits.max_depth, 1)
}

// ────────────────────────── RIFF 家族 ──────────────────────────

///|
test "riff: wav chunks, fmt fields, odd-size pad alignment and INFO list text" {
  let fmt = sb_chunk(
    b"fmt ", b"\x01\x00\x02\x00\x80\xBB\x00\x00\x00\x65\x04\x00\x06\x00\x18\x00",
  )
  let data = sb_chunk(b"data", Bytes::make(4800, b'\x00'))
  let info = sb_list(
    b"INFO",
    sb_chunk(b"INAM", b"Track 7") + sb_chunk(b"IART", b"Someone"),
  )
  let wav = sb_riff(b"WAVE", fmt + data + info)
  let r = @trace.trace_bytes(wav)
  assert_eq(r.format, "riff")
  assert_eq(r.nodes.length(), 1)
  let root = r.nodes[0]
  assert_eq(root.kind, "list")
  assert_eq(root.name, "RIFF")
  assert_eq(root.header_size, 12)
  assert_eq(tr_field(root, "form_type"), Some("WAVE"))
  assert_eq(root.children.map(fn(c) { c.name }), ["fmt ", "data", "LIST"])
  assert_eq(tr_field(root.children[0], "format_tag"), Some("1"))
  assert_eq(tr_field(root.children[0], "channels"), Some("2"))
  assert_eq(tr_field(root.children[0], "samples_per_sec"), Some("48000"))
  assert_eq(tr_field(root.children[0], "bits_per_sample"), Some("24"))
  assert_eq(root.children[1].size, 8L + 4800L)
  let info_list = root.children[2]
  assert_eq(tr_field(info_list, "list_type"), Some("INFO"))
  assert_eq(tr_field(info_list.children[0], "text"), Some("Track 7"))
  // INAM 载荷 7 字节（奇数）→ pad=1，下一个 chunk 起点对齐到偶数
  assert_eq(tr_field(info_list.children[0], "pad"), Some("1"))
  assert_eq(
    info_list.children[1].offset,
    info_list.children[0].offset + 8L + 7L + 1L,
  )
  assert_eq(r.stop_reason, None)
}

///|
test "riff: avi hdrl/strl structure, avih/strh/strf fields, movi and idx1" {
  let r = @trace.trace_bytes(sb_avi_file())
  assert_eq(r.format, "riff")
  let root = r.nodes[0]
  assert_eq(tr_field(root, "form_type"), Some("AVI "))
  assert_eq(root.children.map(fn(c) { c.name }), ["LIST", "LIST", "idx1"])
  let hdrl = root.children[0]
  assert_eq(tr_field(hdrl, "list_type"), Some("hdrl"))
  let avih = hdrl.children[0]
  assert_eq(avih.name, "avih")
  assert_eq(tr_field(avih, "micro_sec_per_frame"), Some("33367"))
  assert_eq(tr_field(avih, "total_frames"), Some("250"))
  assert_eq(tr_field(avih, "width"), Some("1920"))
  assert_eq(tr_field(avih, "height"), Some("1080"))
  let strl = hdrl.children[1]
  assert_eq(tr_field(strl, "list_type"), Some("strl"))
  let strh = strl.children[0]
  assert_eq(tr_field(strh, "fcc_type"), Some("vids"))
  assert_eq(tr_field(strh, "fcc_handler"), Some("DIB "))
  assert_eq(tr_field(strh, "rate"), Some("25"))
  let strf = strl.children[1]
  assert_eq(tr_field(strf, "bi_width"), Some("1920"))
  assert_eq(tr_field(strf, "bi_height"), Some("1080"))
  let movi = root.children[1]
  assert_eq(tr_field(movi, "list_type"), Some("movi"))
  assert_eq(movi.children[0].name, "00dc")
  assert_eq(root.children[2].name, "idx1")
}

///|
test "riff: rf64 ds64 fields, data declared 0xffffffff is to-end with size_known false" {
  let r = @trace.trace_bytes(sb_rf64_file())
  let root = r.nodes[0]
  assert_eq(root.name, "RF64")
  assert_eq(tr_field(root, "form_type"), Some("WAVE"))
  let ds64 = root.children[0]
  assert_eq(tr_field(ds64, "riff_size"), Some("100"))
  assert_eq(tr_field(ds64, "data_size"), Some("4844"))
  let data = root.children[2]
  assert_false(data.size_known)
  assert_eq(data.size, root.size - data.offset)
}

///|
test "riff: truncated root, chunk size below header and odd pad beyond end" {
  let r = @trace.trace_bytes(b"RIFF\x10\x00\x00\x00WAVE")
  assert_eq(r.format, "riff")
  assert_true(r.nodes[0].truncated)
  // id 为 4 个 0 字节的 chunk：如实记为 ????，不猜
  let r2 = @trace.trace_bytes(
    sb_riff(b"WAVE", b"\x00\x00\x00\x00\x02\x00\x00\x00"),
  )
  assert_eq(r2.nodes[0].children.map(fn(c) { c.name }), ["\\x00\\x00\\x00\\x00"])
  // 奇数载荷在输入末尾：pad 超出末尾时下一个起点裁到末尾，不死循环
  let short = sb_riff(b"WAVE", b"JUNK\x01\x00\x00\x00\x7F")
  let r3 = @trace.trace_bytes(short)
  assert_eq(r3.nodes[0].children.length(), 1)
  assert_eq(tr_field(r3.nodes[0].children[0], "pad"), Some("1"))
}

// ────────────────────────── EBML ──────────────────────────

///|
test "ebml: header, unknown-size segment, info/tracks/cluster elements with key values" {
  let data = sb_mkv_file()
  let r = @trace.trace_bytes(data)
  assert_eq(r.format, "ebml")
  assert_eq(tr_top_names(r), ["EBML", "Segment"])
  let ebml = r.nodes[0]
  assert_eq(tr_field(ebml, "id"), Some("0x1A45DFA3"))
  assert_eq(
    tr_field(tr_first(ebml.children, "DocType"), "value"),
    Some("matroska"),
  )
  assert_eq(
    tr_field(tr_first(ebml.children, "EBMLVersion"), "value"),
    Some("1"),
  )
  let segment = r.nodes[1]
  assert_false(segment.size_known)
  assert_eq(segment.size, r.total_size - segment.offset)
  assert_eq(segment.children.map(fn(c) { c.name }), [
    "Info", "Tracks", "Cluster",
  ])
  let info = segment.children[0]
  assert_eq(tr_field(info.children[0], "value"), Some("1000000"))
  assert_eq(info.children[0].name, "TimecodeScale")
  assert_eq(info.children[1].name, "Duration")
  assert_eq(tr_field(info.children[1], "value"), Some("10000"))
  let entry = segment.children[1].children[0]
  assert_eq(entry.name, "TrackEntry")
  assert_eq(tr_field(entry.children[0], "value"), Some("1"))
  assert_eq(tr_field(entry.children[3], "value"), Some("V_MPEG4/ISO/AVC"))
  let video = entry.children[4]
  assert_eq(tr_field(video.children[0], "value"), Some("1920"))
  assert_eq(tr_field(video.children[1], "value"), Some("1080"))
  let cluster = segment.children[2]
  assert_eq(tr_field(cluster.children[0], "value"), Some("0"))
  assert_eq(tr_field(cluster.children[1], "payload_bytes"), Some("20"))
  assert_eq(r.stop_reason, None)
}

///|
test "ebml: invalid vint (leading zero), size overruns and unknown-size on a leaf are invalid, never loop" {
  // 首字节 0：前导零 ≥ 8 → invalid
  let r = @trace.trace_bytes(b"\x1A\x45\xDF\xA3\x80\x00\x00\x00\x00\x00")
  assert_eq(r.format, "ebml")
  assert_eq(r.stop_reason, Some("invalid"))
  // id 长度超出剩余 → invalid
  let r2 = @trace.trace_bytes(b"\x1A\x45\xDF\xA3\x80\x1F\x43")
  assert_eq(r2.stop_reason, Some("invalid"))
  // 叶元素（Timecode）未知尺寸 → invalid
  let leaf_unknown = b"\x1A\x45\xDF\xA3\x80" +
    b"\xE7\xFF" +
    b"\x18\x53\x80\x67\x80"
  let r3 = @trace.trace_bytes(leaf_unknown)
  assert_eq(r3.stop_reason, Some("invalid"))
  // size 声明超出输入：裁短并标 truncated
  let r4 = @trace.trace_bytes(
    b"\x1A\x45\xDF\xA3\x80" + b"\x18\x53\x80\x67\x0F\xFF\xFF\xFF\xFE",
  )
  assert_true(r4.nodes[1].truncated)
  // 空输入 / 太短：unknown
  assert_eq(@trace.trace_bytes(b"").format, "unknown")
  assert_eq(@trace.trace_bytes(b"\x1A\x45\xDF").format, "unknown")
}

///|
test "ebml: nested depth limit stops inside Segment" {
  let r = @trace.trace_bytes(sb_mkv_file(), limits={
    max_depth: 1,
    max_nodes: 4096,
    max_bytes: 0L,
  })
  assert_eq(r.stop_reason, Some("max_depth"))
  // Segment 的直接子（depth 1）已列出但不下钻
  assert_eq(r.nodes[1].children.map(fn(c) { c.name }), [
    "Info", "Tracks", "Cluster",
  ])
  assert_eq(r.nodes[1].children[0].children.length(), 0)
}

// ────────────────────────── FLAC ──────────────────────────

///|
test "flac: magic, STREAMINFO fields, audio frame range and no decoding" {
  let data = sb_flac_file(frames=300)
  let r = @trace.trace_bytes(data)
  assert_eq(r.format, "flac")
  assert_eq(r.nodes.length(), 1)
  let root = r.nodes[0]
  assert_eq(root.kind, "block")
  assert_eq(root.name, "fLaC")
  assert_eq(root.size, 4L)
  assert_eq(root.children.map(fn(c) { c.name }), ["STREAMINFO", "audio_frames"])
  let si = root.children[0]
  assert_eq(si.offset, 4L)
  assert_eq(si.header_size, 4)
  assert_eq(si.size, 38L)
  assert_eq(tr_field(si, "block_type"), Some("0"))
  assert_eq(tr_field(si, "is_last"), Some("true"))
  assert_eq(tr_field(si, "length"), Some("34"))
  assert_eq(tr_field(si, "min_blocksize"), Some("4096"))
  assert_eq(tr_field(si, "max_blocksize"), Some("4096"))
  assert_eq(tr_field(si, "sample_rate"), Some("48000"))
  assert_eq(tr_field(si, "channels"), Some("2"))
  assert_eq(tr_field(si, "bits_per_sample"), Some("24"))
  assert_eq(tr_field(si, "total_samples"), Some("800"))
  assert_eq(tr_field(si, "md5"), Some("00000000000000000000000000000000"))
  let frames = root.children[1]
  assert_eq(frames.kind, "frames")
  assert_eq(frames.offset, 42L)
  assert_eq(frames.size, 300L)
  assert_eq(frames.children.length(), 0)
  assert_eq(r.stop_reason, None)
}

///|
test "flac: truncated block head, block shorter than declared, reserved type 127" {
  let r = @trace.trace_bytes(b"fLaC\x80\x00\x22\x10\x00")
  assert_eq(r.stop_reason, Some("truncated_input"))
  // STREAMINFO 块声明 34 却只有 10 字节体：裁短并标 truncated
  let short = b"fLaC\x80\x00\x22" + Bytes::make(10, b'\x11')
  let r2 = @trace.trace_bytes(short)
  assert_true(r2.nodes[0].children[0].truncated)
  assert_eq(r2.nodes[0].children[0].size, r2.total_size - 4L)
  // type 127：无效，停止
  let r3 = @trace.trace_bytes(b"fLaC\xFF\x00\x00\x00")
  assert_eq(r3.stop_reason, Some("invalid"))
  assert_eq(r3.nodes[0].children[0].name, "reserved")
  // 没有 is_last 且输入结束：没有 audio_frames 节点
  let r4 = @trace.trace_bytes(b"fLaC\x00\x00\x00\x00")
  assert_eq(r4.nodes[0].children.length(), 1)
}

// ────────────────────────── 未知 / 渲染 / 幂等 / JSON ──────────────────────────

///|
test "unknown format: honest empty report; detect_format on short inputs" {
  let r = @trace.trace_bytes(sb_str("not a media file at all"))
  assert_eq(r.format, "unknown")
  assert_eq(r.nodes, [])
  assert_eq(r.stop_reason, None)
  assert_false(r.truncated)
  assert_eq(r.total_size, sb_str("not a media file at all").length().to_int64())
  assert_eq(@trace.detect_format(b""), "unknown")
  // 只有 4 字节魔数：格式仍是 riff，解析后根被裁短
  assert_eq(@trace.detect_format(b"RIFF"), "riff")
  assert_eq(@trace.detect_format(b"RIFF\x00\x00\x00\x00WAVE"), "riff")
  assert_eq(@trace.detect_format(b"\x00\x00\x00\x18ftypisom"), "isobmff")
  assert_eq(@trace.detect_format(b"\x00\x00\x00\x18XXXXisom"), "unknown")
}

///|
test "text rendering: header line, hex offsets, indentation, size column, markers; deterministic" {
  let r = @trace.trace_bytes(sb_mp4_file())
  let text = @trace.trace_to_text(r)
  let lines = text.split("\n").collect()
  assert_true(
    lines[0].has_prefix(
      "format=isobmff total_size=\{r.total_size} bytes_analyzed=\{r.total_size} nodes=\{@trace.tr_count_nodes(r.nodes)} truncated=false schema_version=1.0",
    ),
  )
  assert_eq(lines[0].contains("stop_reason"), false)
  assert_eq(
    lines[1],
    "[00000000] size=\{tt_pad10(r.nodes[0].size)} ftyp major_brand=isom minor_version=0 compatible_brands=isom,iso2,avc1,mp41",
  )
  // size 列右对齐 10 位
  assert_true(lines[1].contains("size=\{tt_pad10(r.nodes[0].size)} ftyp"))
  // 缩进：moov 的子两空格，孙四空格
  let moov_line = lines[2]
  assert_true(moov_line.has_prefix("[000000"))
  assert_true(moov_line.contains("] size=\{tt_pad10(r.nodes[1].size)} moov"))
  assert_true(lines[3].has_prefix("  [000000"))
  assert_true(
    lines[3].contains("mvhd version=0 flags=0 timescale=1000 duration=2402"),
  )
  // 第 4 行是 moov 的第一个子 trak（两空格），第 5 行是 trak 的子 tkhd（四空格）
  assert_true(lines[4].has_prefix("  [000000"))
  assert_true(lines[5].has_prefix("    [000000"))
  assert_true(text.has_suffix("\n"))
  // 截断 / to-end 标记
  let t2 = @trace.trace_to_text(
    @trace.trace_bytes(sb_ftyp() + b"\x00\x00\x00\x00mdat" + b"\x01"),
  )
  assert_true(t2.contains("(to-end)"))
  assert_true(t2.contains("truncated=false"))
  let t3 = @trace.trace_to_text(
    @trace.trace_bytes(sb_ftyp() + b"\x00\x00\x00\x08"),
  )
  assert_true(t3.contains("truncated=true stop_reason=truncated_input"))
  // 幂等
  assert_eq(@trace.trace_to_text(r), text)
}

///|
test "json: well-formed, stable key order, int64 numbers exact, null for stop_reason, determinism" {
  let r = @trace.trace_bytes(sb_mp4_file())
  let text = @trace.trace_to_json_string(r, indent=0)
  let parsed = @json.parse(text)
  // 顶层键序
  assert_true(
    text.has_prefix(
      "{\"schema_version\":\"1.0\",\"format\":\"isobmff\",\"total_size\":\{r.total_size},\"bytes_analyzed\":",
    ),
  )
  assert_true(
    text.contains(
      "\"truncated\":false,\"stop_reason\":null,\"limits\":{\"max_depth\":16,\"max_nodes\":4096,\"max_bytes\":67108864},\"nodes\":[",
    ),
  )
  assert_true(
    text.contains(
      "\"kind\":\"box\",\"name\":\"ftyp\",\"offset\":0,\"size\":\{r.nodes[0].size},\"header_size\":8,\"size_known\":true,\"truncated\":false,\"fields\":[{\"key\":\"major_brand\",\"value\":\"isom\"}",
    ),
  )
  // 值可按结构取回
  guard parsed is Object(obj) else { fail("顶层应是对象") }
  assert_eq(obj.get("schema_version"), Some(@json.Json::string("1.0")))
  assert_eq(obj.get("stop_reason"), Some(@json.null))
  guard obj.get("nodes") is Some(Array(nodes)) else {
    fail("nodes 应是数组")
  }
  assert_eq(nodes.length(), 3)
  guard nodes[1] is Object(moov) else { fail("moov 应是对象") }
  guard moov.get("children") is Some(Array(children)) else {
    fail("children 应是数组")
  }
  assert_eq(children.length(), 5)
  // Int64 原样数字：max_bytes 67108864 不带引号；大数 limit 也不丢位
  assert_true(text.contains("\"max_bytes\":67108864"))
  let big = @trace.trace_bytes(b"", limits={
    max_depth: 1,
    max_nodes: 1,
    max_bytes: 9007199254740993L,
  })
  assert_true(
    @trace.trace_to_json_string(big, indent=0).contains(
      "\"max_bytes\":9007199254740993",
    ),
  )
  // 转义：字段值含引号 / 反斜杠时仍是良构 JSON
  let weird = sb_box("ftyp", b"isom" + sb_be32(0) + b"is\"o")
  let w = @trace.trace_to_json_string(@trace.trace_bytes(weird), indent=0)
  guard @json.parse(w) is Object(_) else {
    fail("含引号的 brands 应仍可解析")
  }
  // 节点里的 stop_reason 截断报告
  let tr = @trace.trace_to_json_string(
    @trace.trace_bytes(sb_ftyp() + b"\x00\x00\x00\x08"),
    indent=0,
  )
  assert_true(
    tr.contains("\"truncated\":true,\"stop_reason\":\"truncated_input\""),
  )
  // 幂等
  assert_eq(@trace.trace_to_json_string(r), @trace.trace_to_json_string(r))
  assert_true(
    @trace.trace_to_json_string(r).contains("\n  \"schema_version\": \"1.0\","),
  )
}

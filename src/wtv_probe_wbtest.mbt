///|
// wtv_probe_wbtest.mbt — WTV 解析的白盒测试：合成扇区文件（纯内存）：文件头、根目录、timeline 流描述、属性表、时间索引；
// 覆盖一层 / 两层 FAT、cpfilters 包装、坏 GUID / 坏长度 / 越界 / 截断。同步纯函数四目标全跑；端到端 probe 用 async。

///|
fn wtt_le16(v : Int64) -> Bytes {
  Bytes::from_array([(v & 0xFF).to_byte(), ((v >> 8) & 0xFF).to_byte()])
}

///|
fn wtt_le32(v : Int64) -> Bytes {
  Bytes::from_array([
    (v & 0xFF).to_byte(),
    ((v >> 8) & 0xFF).to_byte(),
    ((v >> 16) & 0xFF).to_byte(),
    ((v >> 24) & 0xFF).to_byte(),
  ])
}

///|
fn wtt_le64(v : Int64) -> Bytes {
  wtt_le32(v & 0xFFFFFFFFL) + wtt_le32((v >> 32) & 0xFFFFFFFFL)
}

///|
/// ASCII 字符串 → UTF-16LE（够合成夹具用）
fn wtt_utf16(s : String) -> Bytes {
  let out : Array[Byte] = []
  for c in s {
    let v = c.to_int().to_int64()
    out.push((v & 0xFF).to_byte())
    out.push(((v >> 8) & 0xFF).to_byte())
  }
  Bytes::from_array(out)
}

///|
/// 以 NUL 结尾的 UTF-16LE 键
fn wtt_key(s : String) -> Bytes {
  wtt_utf16(s) + b"\x00\x00"
}

///|
fn wtt_pad8(b : Bytes) -> Bytes {
  let r = b.length() % 8
  if r == 0 {
    b
  } else {
    b + Bytes::make(8 - r, b'\x00')
  }
}

///|
/// 一个扇区（4096 字节）：内容靠左，余零
fn wtt_sector(content : Bytes) -> Bytes {
  if content.length() >= 4096 {
    content[0:4096].to_owned()
  } else {
    content + Bytes::make(4096 - content.length(), b'\x00')
  }
}

///|
/// 目录项：GUID + dir_length u16 + 6 零 + file_length u64 + name_size u32 + 4 零 + 名字 + first_sector u32 + depth u32
fn wtt_dir_entry(
  name : String,
  length~ : Int64,
  first_sector~ : Int64,
  depth~ : Int64,
  small~ : Bool = true,
) -> Bytes {
  let n = wtt_utf16(name)
  let dir_length = 48L + n.length().to_int64()
  let raw_length = if small { length | (1L << 63) } else { length }
  wtv_guid_dir_entry +
  wtt_le16(dir_length) +
  Bytes::make(6, b'\x00') +
  wtt_le64(raw_length) +
  wtt_le32((n.length() / 2).to_int64()) +
  Bytes::make(4, b'\x00') +
  n +
  wtt_le32(first_sector) +
  wtt_le32(depth)
}

///|
/// 文件头：GUID + 0x30 root_size + 0x38 root_sector
fn wtt_file_head(root_size~ : Int64 = 512L, root_sector~ : Int64 = 1L) -> Bytes {
  b"\xB7\xD8\x00\x20\x37\x49\xDA\x11\xA6\x4E\x00\x07\xE9\x5E\xAD\x8D" +
  Bytes::make(0x30 - 16, b'\x00') +
  wtt_le32(root_size) +
  Bytes::make(4, b'\x00') +
  wtt_le32(root_sector) +
  Bytes::make(0x3C - 0x3C, b'\x00')
}

///|
/// timeline chunk：GUID + len u32（含 32 头）+ sid u32 + 8 零 + 体，8 对齐
fn wtt_chunk(guid : Bytes, body : Bytes, sid~ : Int64 = 1L) -> Bytes {
  let len = 32L + body.length().to_int64()
  wtt_pad8(
    guid + wtt_le32(len) + wtt_le32(sid) + Bytes::make(8, b'\x00') + body,
  )
}

///|
/// 流描述体：28 零 + mediatype + subtype + 12 零 + formattype + size u32 + data
fn wtt_stream_desc(
  mediatype : Bytes,
  subtype : Bytes,
  formattype : Bytes,
  data : Bytes,
) -> Bytes {
  Bytes::make(28, b'\x00') +
  mediatype +
  subtype +
  Bytes::make(12, b'\x00') +
  formattype +
  wtt_le32(data.length().to_int64()) +
  data
}

///|
/// VIDEOINFOHEADER2 体：72 零 + BMP 头 40（biSize、宽、高、平面 1、位深、fourcc、20 零）
fn wtt_videoinfo2(
  width~ : Int64,
  height~ : Int64,
  bits~ : Int64,
  fourcc~ : Bytes,
) -> Bytes {
  Bytes::make(72, b'\x00') +
  wtt_le32(40L) +
  wtt_le32(width) +
  wtt_le32(height) +
  wtt_le16(1L) +
  wtt_le16(bits) +
  fourcc +
  Bytes::make(20, b'\x00')
}

///|
/// WAVEFORMATEX 体（18 字节）
fn wtt_waveformatex(
  tag~ : Int64,
  channels~ : Int64,
  rate~ : Int64,
  bytes_per_sec~ : Int64,
  block_align~ : Int64,
  bits~ : Int64,
) -> Bytes {
  wtt_le16(tag) +
  wtt_le16(channels) +
  wtt_le32(rate) +
  wtt_le32(bytes_per_sec) +
  wtt_le16(block_align) +
  wtt_le16(bits)
}

///|
/// 基础子类型：tag u32 LE + 基础 GUID 后 12 字节
fn wtt_subtype_tag(tag : Int64) -> Bytes {
  wtt_le32(tag) + wtv_guid_subtype_base_tail
}

///|
/// 属性：字符串
fn wtt_attrib_str(key : String, value : String) -> Bytes {
  let v = wtt_utf16(value)
  wtv_guid_metadata +
  wtt_le32(1L) +
  wtt_le32((v.length() + 2).to_int64()) +
  wtt_key(key) +
  v +
  b"\x00\x00"
}

///|
/// 属性：u64
fn wtt_attrib_u64(key : String, v : Int64) -> Bytes {
  wtv_guid_metadata + wtt_le32(4L) + wtt_le32(8L) + wtt_key(key) + wtt_le64(v)
}

///|
/// 属性：bool
fn wtt_attrib_bool(key : String, v : Bool) -> Bytes {
  wtv_guid_metadata +
  wtt_le32(3L) +
  wtt_le32(4L) +
  wtt_key(key) +
  wtt_le32(if v { 1L } else { 0L })
}

///|
/// 典型 timeline：视频（h264 via 基础子类型）+ 音频（pcm 48k 立体声）+ 数据块
fn wtt_timeline() -> Bytes {
  wtt_chunk(
    wtv_guid_stream_desc,
    wtt_stream_desc(
      wtv_guid_mediatype_video,
      wtt_subtype_tag(0x34363248L), // "H264"
      wtv_guid_format_videoinfo2,
      wtt_videoinfo2(width=720L, height=576L, bits=24L, fourcc=b"H264"),
    ),
  ) +
  wtt_chunk(
    wtv_guid_stream_desc,
    wtt_stream_desc(
      wtv_guid_mediatype_audio,
      wtt_subtype_tag(1L),
      wtv_guid_format_waveformatex,
      wtt_waveformatex(
        tag=1L,
        channels=2L,
        rate=48000L,
        bytes_per_sec=192000L,
        block_align=4L,
        bits=16L,
      ),
    ),
    sid=2L,
  ) +
  wtt_chunk(wtv_guid_data, Bytes::make(16, b'\x00'))
}

///|
/// 属性表：标题、比特率（跳过）、录制时间（FILETIME 2024-05-21T00:00:00Z = 133607232000000000）
fn wtt_attrib() -> Bytes {
  wtt_attrib_str("WM/Title", "News at six") +
  wtt_attrib_u64("WM/WMRVBitrate", 8000000L) +
  wtt_attrib_u64("WM/EncodingTime", 133607232000000000L) +
  wtt_attrib_bool("WM/IsStereo", true)
}

///|
/// 时间索引：两条（0 s 与 10 s，100 ns 单位）
fn wtt_time_index() -> Bytes {
  wtt_le64(10000000L) + wtt_le64(0L) + wtt_le64(110000000L) + wtt_le64(250L)
}

///|
/// 完整样本：5 个扇区
fn wtt_file(
  timeline~ : Bytes = wtt_timeline(),
  attrib~ : Bytes = wtt_attrib(),
  time_index~ : Bytes = wtt_time_index(),
  root~ : Bytes = wtt_root_dir(),
  root_sector~ : Int64 = 1L,
) -> Bytes {
  wtt_sector(wtt_file_head(root_sector~)) +
  wtt_sector(root) +
  wtt_sector(timeline) +
  wtt_sector(attrib) +
  wtt_sector(time_index)
}

///|
fn wtt_root_dir() -> Bytes {
  wtt_dir_entry(
    "timeline",
    length=wtt_timeline().length().to_int64(),
    first_sector=2L,
    depth=0L,
  ) +
  wtt_dir_entry(
    "table.0.entries.legacy_attrib",
    length=wtt_attrib().length().to_int64(),
    first_sector=3L,
    depth=0L,
  ) +
  wtt_dir_entry(
    "table.0.entries.time",
    length=wtt_time_index().length().to_int64(),
    first_sector=4L,
    depth=0L,
  )
}

///|
fn wtt_tag(report : Report, key : String) -> String? {
  for t in report.tags {
    if t.key == key {
      return Some(t.value)
    }
  }
  None
}

///|
test "wtv: sniff 对 GUID / root_size 范围 / 短头" {
  assert_eq(sniff(wtt_file()[:]), Container::Wtv)
  assert_eq(
    sniff(wtt_file_head() + Bytes::make(4096 - 0x3C, b'\x00')),
    Container::Wtv,
  )
  // root_size 0 与 4097 不认
  assert_eq(
    sniff(wtt_file_head(root_size=0L) + Bytes::make(4096 - 0x3C, b'\x00')),
    Container::Unknown,
  )
  assert_eq(
    sniff(wtt_file_head(root_size=4097L) + Bytes::make(4096 - 0x3C, b'\x00')),
    Container::Unknown,
  )
  // 首字节不同
  let bad = Bytes::from_array([
    0xB8, 0xD8, 0x00, 0x20, 0x37, 0x49, 0xDA, 0x11, 0xA6, 0x4E, 0x00, 0x07, 0xE9,
    0x5E, 0xAD, 0x8D,
  ])
  assert_eq(
    sniff(bad + wtt_file_head()[16:].to_owned() + Bytes::make(4096, b'\x00')),
    Container::Unknown,
  )
  // 短头（< 0x34）
  assert_eq(sniff(wtt_file()[0:0x33]), Container::Unknown)
}

///|
test "wtv_parse_root: 目录项名 / 长度 / 扇区 / 深度 / 小扇区标志；坏 GUID、坏长度、名字越界都停" {
  let root = wtt_root_dir()
  let entries = wtv_parse_root(root)
  assert_eq(entries.length(), 3)
  assert_eq(entries[0].name, "timeline")
  assert_eq(entries[0].first_sector, 2L)
  assert_eq(entries[0].depth, 0L)
  assert_true(entries[0].small_sector)
  assert_eq(entries[0].length, wtt_timeline().length().to_int64())
  assert_eq(entries[1].name, "table.0.entries.legacy_attrib")
  assert_eq(entries[2].name, "table.0.entries.time")
  // 大扇区（bit63 = 0）
  let big = wtt_dir_entry(
    "big",
    length=1000000L,
    first_sector=9L,
    depth=1L,
    small=false,
  )
  let e = wtv_parse_root(big)
  assert_eq(e.length(), 1)
  assert_false(e[0].small_sector)
  assert_eq(e[0].length, 1000000L)
  assert_eq(e[0].depth, 1L)
  // 坏 GUID → 零项
  assert_eq(wtv_parse_root(Bytes::make(128, b'\x00')).length(), 0)
  // dir_length = 0 → 零项
  let zl : Array[Byte] = wtt_dir_entry(
    "x",
    length=10L,
    first_sector=1L,
    depth=0L,
  ).to_array()
  zl[16] = b'\x00'
  zl[17] = b'\x00'
  assert_eq(wtv_parse_root(Bytes::from_array(zl)).length(), 0)
  // 第二项 GUID 坏：只收到第一项
  let two = wtt_dir_entry("a", length=1L, first_sector=1L, depth=0L) +
    Bytes::make(48, b'\x00')
  assert_eq(wtv_parse_root(two).length(), 1)
  // depth 3：记下但停止（后面项不收）
  let deep = wtt_dir_entry("d", length=1L, first_sector=1L, depth=3L) +
    wtt_dir_entry("e", length=1L, first_sector=1L, depth=0L)
  let de = wtv_parse_root(deep)
  assert_eq(de.length(), 1)
  assert_eq(de[0].depth, 3L)
}

///|
test "wtv_parse_timeline: 视频 / 音频流描述、chunk 数、到数据块止；cpfilters 包装与 mpeg2 GUID；坏长度停" {
  let s = wtv_parse_timeline(wtt_timeline())
  assert_eq(s.chunks, 2)
  assert_true(s.reached_data)
  guard s.video is Some(v) else { fail("应有视频轨") }
  assert_eq(v.width, 720)
  assert_eq(v.height, 576)
  assert_eq(v.bit_depth, Some(24))
  assert_eq(v.codec, Some("h264"))
  assert_eq(v.codec_id, Some("H264"))
  guard s.audio is Some(a) else { fail("应有音频轨") }
  assert_eq(a.codec, Some("pcm_s16le"))
  assert_eq(a.sample_rate, Some(48000))
  assert_eq(a.channels, Some(2))
  assert_eq(a.bit_depth, Some(16))
  assert_eq(a.bitrate, Some(1536000L))
  assert_eq(a.codec_id, Some("0001"))
  // 坏 chunk 长度（< 32）→ 停，无轨
  let bad = wtv_guid_stream_desc + wtt_le32(31L) + Bytes::make(64, b'\x00')
  let sb = wtv_parse_timeline(bad)
  assert_eq(sb.chunks, 0)
  assert_false(sb.reached_data)
  assert_true(sb.video is None)
  // cpfilters_processed 包装：真实子类型 / 格式类型在末尾 32 字节
  let inner_data = wtt_videoinfo2(
    width=1920L,
    height=1080L,
    bits=16L,
    fourcc=b"MPG2",
  )
  let wrapped = Bytes::make(28, b'\x00') +
    wtv_guid_mediatype_video +
    wtv_guid_subtype_cpfilters +
    Bytes::make(12, b'\x00') +
    wtv_guid_format_cpfilters +
    wtt_le32(inner_data.length().to_int64() + 32L) +
    inner_data +
    wtv_guid_video_mpeg2 +
    wtv_guid_format_mpeg2_video
  let sw = wtv_parse_timeline(wtt_chunk(wtv_guid_stream_desc, wrapped))
  guard sw.video is Some(vw) else { fail("包装内应有视频轨") }
  assert_eq(vw.codec, Some("mpeg2video"))
  assert_eq(vw.codec_id, Some("mpeg2-video-guid"))
  assert_eq(vw.width, 1920)
  assert_eq(vw.height, 1080)
  // 高度为负（自下而上位图）取绝对值
  let neg = wtt_chunk(
    wtv_guid_stream_desc,
    wtt_stream_desc(
      wtv_guid_mediatype_video,
      wtt_subtype_tag(0x34363248L),
      wtv_guid_format_mpeg2_video,
      wtt_videoinfo2(width=640L, height=-480L, bits=12L, fourcc=b"H264"),
    ),
  )
  guard wtv_parse_timeline(neg).video is Some(vn) else {
    fail("应有视频轨")
  }
  assert_eq(vn.height, 480)
  // 空 timeline → 无轨
  let se = wtv_parse_timeline(b"")
  assert_eq(se.chunks, 0)
  assert_true(se.video is None)
}

///|
test "wtv_parse_attrib: 字符串 / bool / u64 → 标签，EncodingTime → created；未知类型跳过、WMRVBitrate 跳过、坏 GUID 停" {
  let (tags, created) = wtv_parse_attrib(wtt_attrib())
  assert_eq(created, Some(1716249600L)) // FILETIME 133607232000000000 → 2024-05-21T00:00:00Z
  assert_eq(tags.length(), 3)
  assert_eq(tags[0].key, "title")
  assert_eq(tags[0].value, "News at six")
  // WM/WMRVBitrate 是 double：跳过；WM/EncodingTime 的 u64 原值入标签
  assert_eq(tags[1].key, "WM/EncodingTime")
  assert_eq(tags[1].value, "133607232000000000")
  assert_eq(tags[2].key, "WM/IsStereo")
  assert_eq(tags[2].value, "true")
  // 键名归一
  let (t2, _) = wtv_parse_attrib(
    wtt_attrib_str("WM/Author", "someone") +
    wtt_attrib_str("WM/Genre", "news") +
    wtt_attrib_str("WM/MediaThumbType", "x") +
    wtt_attrib_str("Custom/Key", "v"),
  )
  assert_eq(t2.map(fn(t) { t.key }), ["artist", "genre", "Custom/Key"])
  // 未知类型（2）→ 跳过；坏 GUID → 停
  let (t3, _) = wtv_parse_attrib(
    wtv_guid_metadata +
    wtt_le32(2L) +
    wtt_le32(4L) +
    wtt_key("WM/X") +
    wtt_le32(7L) +
    wtt_attrib_str("WM/Title", "later"),
  )
  assert_eq(t3.map(fn(t) { t.key }), ["title"])
  let (t4, _) = wtv_parse_attrib(
    Bytes::make(64, b'\x00') + wtt_attrib_str("WM/Title", "x"),
  )
  assert_eq(t4.length(), 0)
  // length = 0 → 停
  let (t5, _) = wtv_parse_attrib(
    wtv_guid_metadata +
    wtt_le32(1L) +
    wtt_le32(0L) +
    wtt_key("WM/Title") +
    wtt_attrib_str("WM/Title", "x"),
  )
  assert_eq(t5.length(), 0)
}

///|
test "wtv_parse_time_index: 末条 − 首条；单条 / 空 / 递减 → 时长 None，首条与条数照记" {
  let (d, first, count) = wtv_parse_time_index(wtt_time_index())
  guard d is Some(dd) else { fail("应有时长") }
  assert_eq(dd.units, 100000000L)
  assert_eq(dd.timescale, 10000000L)
  assert_eq(first, 10000000L)
  assert_eq(count, 2)
  let (d1, f1, c1) = wtv_parse_time_index(wtt_le64(5L) + wtt_le64(0L))
  assert_true(d1 is None)
  assert_eq(f1, 5L)
  assert_eq(c1, 1)
  let (d0, f0, c0) = wtv_parse_time_index(b"")
  assert_true(d0 is None)
  assert_eq(f0, -1L)
  assert_eq(c0, 0)
  // 三条：末 − 首
  let (d3, _, c3) = wtv_parse_time_index(
    wtt_le64(30000000L) +
    wtt_le64(0L) +
    wtt_le64(40000000L) +
    wtt_le64(1L) +
    wtt_le64(60000000L) +
    wtt_le64(2L),
  )
  guard d3 is Some(dd3) else { fail("应有时长") }
  assert_eq(dd3.units, 30000000L)
  assert_eq(c3, 3)
  // 递减：时长 None
  let (dd, _, _) = wtv_parse_time_index(
    wtt_le64(9L) + wtt_le64(0L) + wtt_le64(3L) + wtt_le64(1L),
  )
  assert_true(dd is None)
}

///|
async test "wtv: 完整样本——轨、标签、created、时长、码率" {
  let data = wtt_file()
  let report = probe(MemoryReader::from_bytes(data))
  assert_eq(report.container, Container::Wtv)
  assert_eq(report.file_size, 5L * 4096L)
  assert_eq(wtt_tag(report, "wtv.root_sector"), Some("1"))
  assert_eq(wtt_tag(report, "wtv.root_size"), Some("512"))
  assert_eq(wtt_tag(report, "wtv.embedded_files"), Some("3"))
  assert_eq(wtt_tag(report, "wtv.timeline_fat_depth"), Some("0"))
  assert_eq(wtt_tag(report, "wtv.timeline_chunks"), Some("2"))
  assert_eq(wtt_tag(report, "wtv.timeline_reached_data"), Some("true"))
  assert_eq(wtt_tag(report, "title"), Some("News at six"))
  assert_eq(wtt_tag(report, "WM/IsStereo"), Some("true"))
  assert_eq(report.created, Some(1716249600L))
  assert_eq(wtt_tag(report, "wtv.time_index_entries"), Some("2"))
  assert_eq(wtt_tag(report, "wtv.time_index_first"), Some("10000000"))
  assert_eq(report.tracks.length(), 2)
  guard report.tracks[0] is Video(v) else { fail("首轨应为视频") }
  assert_eq(v.width, 720)
  guard report.tracks[1] is Audio(a) else { fail("次轨应为音频") }
  assert_eq(a.sample_rate, Some(48000))
  guard report.duration is Some(d) else { fail("应有时长") }
  assert_eq(d.units, 100000000L)
  assert_eq(d.timescale, 10000000L)
  assert_eq(report.bitrate, Some(5L * 4096L * 8L / 10L))
}

///|
async test "wtv: 一层与两层 FAT 打开 timeline；扇区表越界截到文件内" {
  // depth 1：扇区表在追加的扇区 5，列 [2]（timeline 内容仍在扇区 2）
  let fat1 = wtt_sector(wtt_le32(2L)) // 首项非零即扇区 2，其后为 0 = 表尾
  let root1 = wtt_dir_entry(
      "timeline",
      length=wtt_timeline().length().to_int64(),
      first_sector=5L,
      depth=1L,
    ) +
    wtt_dir_entry(
      "table.0.entries.legacy_attrib",
      length=wtt_attrib().length().to_int64(),
      first_sector=3L,
      depth=0L,
    )
  let data1 = wtt_file(root=root1) + fat1
  let r1 = probe(MemoryReader::from_bytes(data1))
  assert_eq(wtt_tag(r1, "wtv.timeline_fat_depth"), Some("1"))
  assert_eq(r1.tracks.length(), 2)
  // depth 2：一级表在追加的扇区 6，列 [5]；二级表在扇区 5，列 [2]
  let fat_l1 = wtt_sector(wtt_le32(5L))
  let root2 = wtt_dir_entry(
    "timeline",
    length=wtt_timeline().length().to_int64(),
    first_sector=6L,
    depth=2L,
  )
  let data2 = wtt_file(root=root2) + fat1 + fat_l1
  let r2 = probe(MemoryReader::from_bytes(data2))
  assert_eq(wtt_tag(r2, "wtv.timeline_fat_depth"), Some("2"))
  assert_eq(r2.tracks.length(), 2)
  // 表项指向文件外：读到文件尾为止，轨仍解出（timeline 内容在扇区 2，而表只列了越界扇区 → 读不到）
  let fat_out = wtt_sector(wtt_le32(9999L))
  let root3 = wtt_dir_entry(
    "timeline",
    length=wtt_timeline().length().to_int64(),
    first_sector=5L,
    depth=1L,
  )
  let r3 = probe(MemoryReader::from_bytes(wtt_file(root=root3) + fat_out))
  assert_eq(r3.tracks.length(), 0)
}

///|
async test "wtv: root_sector 越界 / 目录 GUID 坏 / 时间索引单条 / 缺 timeline" {
  // root_sector 指向文件外：只报头里的两项事实，无轨
  let r = probe(MemoryReader::from_bytes(wtt_file(root_sector=99L)))
  assert_eq(r.container, Container::Wtv)
  assert_eq(r.tracks.length(), 0)
  assert_eq(r.tags.length(), 2)
  assert_eq(wtt_tag(r, "wtv.root_sector"), Some("99"))
  // 目录 GUID 坏：embedded_files 0、无轨、无属性
  let r2 = probe(
    MemoryReader::from_bytes(wtt_file(root=Bytes::make(256, b'\x00'))),
  )
  assert_eq(wtt_tag(r2, "wtv.embedded_files"), Some("0"))
  assert_eq(r2.tracks.length(), 0)
  assert_eq(r2.created, None)
  // 时间索引单条：时长留空、码率留空，轨仍在
  let r3 = probe(
    MemoryReader::from_bytes(
      wtt_file(time_index=wtt_le64(10000000L) + wtt_le64(0L)),
    ),
  )
  assert_eq(r3.tracks.length(), 2)
  assert_eq(r3.duration, None)
  assert_eq(r3.bitrate, None)
  // 缺 timeline：只有属性与时长
  let root4 = wtt_dir_entry(
      "table.0.entries.legacy_attrib",
      length=wtt_attrib().length().to_int64(),
      first_sector=3L,
      depth=0L,
    ) +
    wtt_dir_entry("table.0.entries.time", length=32L, first_sector=4L, depth=0L)
  let r4 = probe(MemoryReader::from_bytes(wtt_file(root=root4)))
  assert_eq(r4.tracks.length(), 0)
  assert_eq(wtt_tag(r4, "title"), Some("News at six"))
  assert_true(r4.duration is Some(_))
  // 截断：只有文件头扇区
  let r5 = probe(MemoryReader::from_bytes(wtt_sector(wtt_file_head())))
  assert_eq(r5.tracks.length(), 0)
  assert_eq(r5.tags.length(), 2)
}

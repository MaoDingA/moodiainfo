///|
/// mkv_test.mbt —— MKV/WebM 经公开 `probe` 的黑盒测试（只在接线验证副本里：主线 probe.mbt 未接线）。
/// 夹具是独立的最小 EBML 编码器（不经 mkv.mbt 任何私有函数，尺寸一律由编码器算，不手填），
/// 读取范围用 probe_bounds_test.mbt 的 VirtualReader 计数。

///|

///|
/// EBML 尺寸 vint：按字节数升宽，首字节 marker 1 + 高位数据，续字节是 8 位一组。
/// 全 1 是「未知尺寸」，不能当真尺寸用——w 字节能编的最大合法值是 2^(7w) − 2，刚好全 1 的 127 / 16383 / 2097151 / … 必须升一档
///（hevc2 修；旧版 1 字节只到 63 但 2 字节到 16383 会生成 7f ff）。1 字节仍只到 63（项目既有保守口径，64 → 40 40 非最短但合法）。
/// 显式未知尺寸不要用本函数——测试里直接写字节（如 CodecPrivate 的 `63 A2 7F FF`）。
fn mkbt_size(n : Int64) -> Bytes {
  // 1 字节只到 63 是项目既有保守口径（不动）；从 2 字节起按 2^(7w) − 1 判全 1 升宽，最多 8 字节
  let mut w = if n < 0x40L { 1 } else { 2 }
  let mut all_ones = (1L << (7 * w)) - 1L
  while n >= all_ones && w < 8 {
    w = w + 1
    all_ones = (all_ones + 1L) * 128L - 1L
  }
  Bytes::makei(w, fn(i) {
    if i == 0 {
      ((0x80 >> (w - 1)) | ((n >> (8 * (w - 1 - i))) & 0xFFL).to_int()).to_byte()
    } else {
      ((n >> (8 * (w - 1 - i))) & 0xFFL).to_int().to_byte()
    }
  })
}

///|
fn mkbt_el(id : Bytes, body : Bytes) -> Bytes {
  id + mkbt_size(body.length().to_int64()) + body
}

///|
fn mkbt_uint(n : Int64) -> Bytes {
  let mut w = 1
  let mut limit = 256L
  while n >= limit && w < 8 {
    w = w + 1
    limit = limit * 256L
  }
  Bytes::makei(w, fn(i) {
    ((n >> (8 * (w - 1 - i))) & 0xFFL).to_int().to_byte()
  })
}

///|
fn mkbt_f64(x : Double) -> Bytes {
  let bits = x.reinterpret_as_int64()
  Bytes::makei(8, fn(i) { ((bits >> (8 * (7 - i))) & 0xFFL).to_int().to_byte() })
}

///|
/// 定宽大端（SeekPosition 用，允许前导零）。
fn mkbt_be(n : Int64, w : Int32) -> Bytes {
  Bytes::makei(w, fn(i) {
    ((n >> (8 * (w - 1 - i))) & 0xFFL).to_int().to_byte()
  })
}

///|
fn mkbt_ebml(doc : Bytes) -> Bytes {
  mkbt_el(
    b"\x1A\x45\xDF\xA3",
    mkbt_el(b"\x42\x86", mkbt_uint(1L)) +
    mkbt_el(b"\x42\xF7", mkbt_uint(1L)) +
    mkbt_el(b"\x42\x82", doc) +
    mkbt_el(b"\x42\x87", mkbt_uint(2L)) +
    mkbt_el(b"\x42\x85", mkbt_uint(2L)),
  )
}

///|
let mkbt_info_id : Bytes = b"\x15\x49\xA9\x66"

///|
let mkbt_tracks_id : Bytes = b"\x16\x54\xAE\x6B"

///|
fn mkbt_seek(id : Bytes, pos : Int64, w : Int32) -> Bytes {
  mkbt_el(
    b"\x4D\xBB",
    mkbt_el(b"\x53\xAB", id) +
    b"\x53\xAC" +
    mkbt_size(w.to_int64()) +
    mkbt_be(pos, w),
  )
}

///|
fn mkbt_track(num : Int64, typ : Int64, codec : Bytes, extra : Bytes) -> Bytes {
  mkbt_el(
    b"\xAE",
    mkbt_el(b"\xD7", mkbt_uint(num)) +
    mkbt_el(b"\x83", mkbt_uint(typ)) +
    mkbt_el(b"\x86", codec) +
    extra,
  )
}

///|
async test "probe：MKV 走 mkv 入口——时长、码率、视频与音频轨字段、JSON" {
  // Info：TimestampScale 1 ms、Duration 1000 tick = 1 s
  let info = mkbt_el(
    mkbt_info_id,
    mkbt_el(b"\x2A\xD7\xB1", mkbt_uint(1000000L)) +
    mkbt_el(b"\x44\x89", mkbt_f64(1000.0)),
  )
  let tracks = mkbt_el(
    mkbt_tracks_id,
    mkbt_track(
      1L,
      1L,
      b"V_MPEG4/ISO/AVC",
      mkbt_el(
        b"\xE0",
        mkbt_el(b"\xB0", mkbt_uint(1920)) + mkbt_el(b"\xBA", mkbt_uint(1080)),
      ),
    ) +
    mkbt_track(
      2L,
      2L,
      b"A_OPUS",
      mkbt_el(
        b"\xE1",
        mkbt_el(b"\xB5", mkbt_f64(48000.0)) + mkbt_el(b"\x9F", mkbt_uint(2L)),
      ),
    ) +
    mkbt_track(3L, 17L, b"S_TEXT/UTF8", b""),
  )
  // 已知尺寸的 Cluster 排在 Tracks 之后：只按声明跳过
  let data = mkbt_ebml(b"matroska") +
    mkbt_el(
      b"\x18\x53\x80\x67",
      info + tracks + mkbt_el(b"\x1F\x43\xB6\x75", b"\x00\x00"),
    )
  let report = @moodiainfo.probe(@moodiainfo.memory_reader(data))
  assert_eq(report.container, @moodiainfo.Matroska("matroska"))
  assert_eq(report.container.label(), "Matroska")
  assert_eq(report.file_size, data.length().to_int64())
  assert_eq(
    report.duration,
    Some({ units: 1000000000L, timescale: 1000000000L, }),
  )
  // 文件字节 × 8 ÷ 1 s
  assert_eq(report.bitrate, Some(data.length().to_int64() * 8L))
  assert_eq(report.tracks.length(), 3)
  for t in report.tracks {
    match t {
      @moodiainfo.Track::Video(v) => {
        assert_eq(v.id, 1)
        assert_eq(v.codec, Some("h264"))
        assert_eq(v.width, 1920)
        assert_eq(v.height, 1080)
      }
      @moodiainfo.Track::Audio(a) => {
        assert_eq(a.id, 2)
        assert_eq(a.codec, Some("opus"))
        assert_eq(a.sample_rate, Some(48000))
        assert_eq(a.channels, Some(2))
      }
      @moodiainfo.Track::Subtitle(s) => {
        assert_eq(s.id, 3)
        assert_eq(s.codec, Some("subrip"))
      }
      _ => fail("不该有其它轨")
    }
  }
  let json = report.to_json_string()
  assert_true(json.contains("\"kind\": \"video\""))
  assert_true(json.contains("\"doctype\": \"matroska\""))
}

///|
async test "probe：WebM 保留 DocType；Info/Tracks 在未知尺寸 Cluster 之后按 SeekHead 读到" {
  let info = mkbt_el(mkbt_info_id, mkbt_el(b"\x44\x89", mkbt_f64(500.0)))
  let tracks = mkbt_el(
    mkbt_tracks_id,
    mkbt_track(
      1L,
      1L,
      b"V_VP9",
      mkbt_el(b"\xE0", mkbt_el(b"\xB0", mkbt_uint(640))),
    ),
  )
  // 未知尺寸 Cluster + 300 字节伪载荷；SeekHead 两条，位置定宽 2 字节（前导零合法）
  let cluster = b"\x1F\x43\xB6\x75" +
    b"\x01\xFF\xFF\xFF\xFF\xFF\xFF\xFF" +
    Bytes::makei(300, fn(_) { b'\xAB' })
  let sh_len = mkbt_el(
    b"\x11\x4D\x9B\x74",
    mkbt_seek(mkbt_info_id, 0L, 2) + mkbt_seek(mkbt_tracks_id, 0L, 2),
  ).length()
  let info_pos = sh_len.to_int64() + cluster.length().to_int64()
  let tracks_pos = info_pos + info.length().to_int64()
  let seekhead = mkbt_el(
    b"\x11\x4D\x9B\x74",
    mkbt_seek(mkbt_info_id, info_pos, 2) +
    mkbt_seek(mkbt_tracks_id, tracks_pos, 2),
  )
  assert_eq(seekhead.length(), sh_len)
  let ebml = mkbt_ebml(b"webm")
  let seg_body = seekhead + cluster + info + tracks
  let seg_start = ebml.length().to_int64() +
    4L +
    mkbt_size(seg_body.length().to_int64()).length().to_int64()
  let data = ebml + mkbt_el(b"\x18\x53\x80\x67", seg_body)
  let vr = vr_short(data, 0)
  let report = @moodiainfo.probe(vr)
  assert_eq(report.container, @moodiainfo.Matroska("webm"))
  assert_eq(report.container.label(), "WebM")
  assert_eq(
    report.duration,
    Some({ units: 500000000L, timescale: 1000000000L, }),
  )
  assert_eq(report.tracks.length(), 1)
  // 读到了 SeekHead 指的 Info / Tracks 元素头；没有任何读取起点落在伪载荷中段
  assert_true(vr.ats.contains(seg_start + info_pos))
  assert_true(vr.ats.contains(seg_start + tracks_pos))
  for at in vr.ats {
    let rel = at - seg_start
    assert_false(rel >= sh_len.to_int64() + 32L && rel < info_pos)
  }
  assert_true(vr.bytes < 2048L)
}

///|
async test "probe：>4 GiB 虚拟 MKV，大 Cluster 不读，Info/Tracks 按需读，读量有界" {
  let gib4 = 4294967296L
  let info = mkbt_el(mkbt_info_id, mkbt_el(b"\x44\x89", mkbt_f64(6000.0)))
  let tracks = mkbt_el(
    mkbt_tracks_id,
    mkbt_track(
      1L,
      1L,
      b"V_MPEGH/ISO/HEVC",
      mkbt_el(b"\xE0", mkbt_el(b"\xB0", mkbt_uint(3840))),
    ),
  )
  let info_rel = gib4 + 1000L
  let tracks_rel = info_rel + info.length().to_int64()
  let seg_len = tracks_rel + tracks.length().to_int64()
  let ebml = mkbt_ebml(b"matroska")
  let seg_start = ebml.length().to_int64() + 4L + 8L
  // SeekHead（位置 8 字节定宽）+ 已知尺寸的大 Cluster（头 12 字节，体就是空洞，正好到 Info）
  // 8 字节变长尺寸 = 0x01 + 7 字节值，Segment 头 = 4 + 8
  let sh_len = mkbt_el(
    b"\x11\x4D\x9B\x74",
    mkbt_seek(mkbt_info_id, 0L, 8) + mkbt_seek(mkbt_tracks_id, 0L, 8),
  ).length()
  let seekhead = mkbt_el(
    b"\x11\x4D\x9B\x74",
    mkbt_seek(mkbt_info_id, info_rel, 8) +
    mkbt_seek(mkbt_tracks_id, tracks_rel, 8),
  )
  assert_eq(seekhead.length(), sh_len)
  let cluster_hdr = b"\x1F\x43\xB6\x75" +
    b"\x01" +
    mkbt_be(info_rel - sh_len.to_int64() - 12L, 7)
  let seg_hdr = b"\x18\x53\x80\x67" + b"\x01" + mkbt_be(seg_len, 7)
  let total = seg_start + seg_len
  let vr = vr_sparse(length=total, chunks=[
    (0L, ebml),
    (ebml.length().to_int64(), seg_hdr),
    (seg_start, seekhead),
    (seg_start + sh_len.to_int64(), cluster_hdr),
    (seg_start + info_rel, info),
    (seg_start + tracks_rel, tracks),
  ])
  let report = @moodiainfo.probe(vr)
  assert_eq(report.file_size, total)
  assert_eq(report.container.label(), "Matroska")
  assert_eq(
    report.duration,
    Some({ units: 6000000000L, timescale: 1000000000L, }),
  )
  assert_eq(report.tracks.length(), 1)
  // 码率 = 文件字节 × 8 ÷ 6 s（纳秒时长约分后分母为 1，不触发 1e9 timescale 的溢出误判）
  assert_eq(report.bitrate, Some(total * 8L / 6L))
  // 读取只碰：文件头窗口、SeekHead、Cluster 头、Info、Tracks；没有读取落在 4 GiB 的空洞里
  for at in vr.ats {
    let rel = at - seg_start
    assert_true(
      rel < sh_len.to_int64() + 16L ||
      (rel >= info_rel && rel < tracks_rel + tracks.length().to_int64()),
    )
  }
  assert_true(vr.bytes < 4096L)
  assert_true(vr.reads < 32)
}

///|
async test "probe：MKV 的 I/O 错误原样抛出，不伪造空报告" {
  let info = mkbt_el(mkbt_info_id, mkbt_el(b"\x44\x89", mkbt_f64(1.0)))
  let data = mkbt_ebml(b"matroska") + mkbt_el(b"\x18\x53\x80\x67", info)
  // 第 3 次读取（16 字节头、512 字节头窗口之后，EBML 头）抛 I/O 错误
  let vr = vr_fail(data, 3)
  try @moodiainfo.probe(vr) catch {
    @moodiainfo.ReaderError::Io(source~) =>
      inspect(source, content="virtual read failure")
    _ => fail("应抛 Io")
  } noraise {
    _ => fail("应抛 ReaderError")
  }
}

///|
/// 严格替身：记录每次请求；越出文件范围、或在嗅探窗口之外越过已知段尾，直接抛 I/O 错误让测试失败。
/// `probe` 开头的嗅探窗口（起点 0、最多 512 字节）允许跨进段里，所以只对起点 > 0 的请求核段边界。
struct StrictReader {
  data : Bytes
  seg_end : Int64
  requests : Array[(Int64, Int32)]
  /// 禁区区间 [from, to)：任何读取按完整区间都不得与之相交（用来放 Cluster 载荷）。
  forbidden : Array[(Int64, Int64)]
}

///|
impl @moodiainfo.Reader for StrictReader with fn length(self : StrictReader) -> Int64 {
  self.data.length().to_int64()
}

///|
impl @moodiainfo.Reader for StrictReader with fn read(
  self : StrictReader,
  at~ : Int64,
  len~ : Int32,
) -> Bytes raise @moodiainfo.ReaderError {
  self.requests.push((at, len))
  let n = self.data.length().to_int64()
  if at < 0L || len < 0 || at + len.to_int64() > n {
    raise @moodiainfo.ReaderError::Io(
      source="strict: request beyond file: at=\{at} len=\{len} size=\{n}",
    )
  }
  if at > 0L && at + len.to_int64() > self.seg_end {
    raise @moodiainfo.ReaderError::Io(
      source="strict: request beyond segment end \{self.seg_end}: at=\{at} len=\{len}",
    )
  }
  // 禁区检查单列嗅探：probe 开头在起点 0 读的 16 字节 + 最多 512 字节窗口是既有行为，不按禁区算
  if at > 0L {
    for (from, to) in self.forbidden {
      if at < to && at + len.to_int64() > from {
        raise @moodiainfo.ReaderError::Io(
          source="strict: request \{at}+\{len} touches forbidden [\{from}, \{to})",
        )
      }
    }
  }
  @moodiainfo.memory_reader(self.data).read(at~, len~)
}

///|
pub extend StrictReader with @moodiainfo.Reader::{length, read, read_exactly}

///|
async test "probe（严格替身）：MKV 的每次请求都不越文件、不越已知段尾，段尾外垃圾不读，段尾不再请求" {
  let info = mkbt_el(mkbt_info_id, mkbt_el(b"\x44\x89", mkbt_f64(1000.0)))
  let tracks = mkbt_el(mkbt_tracks_id, mkbt_track(1L, 1L, b"V_VP9", b""))
  let seg_body = info + tracks
  let ebml = mkbt_ebml(b"matroska")
  let seg_start = ebml.length().to_int64() +
    4L +
    mkbt_size(seg_body.length().to_int64()).length().to_int64()
  let seg_end = seg_start + seg_body.length().to_int64()
  // 段后接 300 字节垃圾：不在段内，一个字节都不该读
  let data = ebml +
    mkbt_el(b"\x18\x53\x80\x67", seg_body) +
    Bytes::makei(300, fn(_) { b'\xEE' })
  let sr = StrictReader::{ data, seg_end, requests: [], forbidden: [], }
  let report = @moodiainfo.probe(sr)
  assert_eq(report.container.label(), "Matroska")
  assert_eq(
    report.duration,
    Some({ units: 1000000000L, timescale: 1000000000L, }),
  )
  assert_eq(report.tracks.length(), 1)
  assert_true(sr.requests.length() > 0)
  // 嗅探：16 字节 + 最多 512 字节窗口，都在起点 0
  assert_eq(sr.requests[0], (0L, 16))
  assert_eq(sr.requests[1].0, 0L)
  assert_true(sr.requests[1].1 <= 512)
  // 之后每个请求都完整落在段内，且没有请求起点正好在段尾
  for (at, len) in sr.requests {
    if at > 0L {
      assert_true(at + len.to_int64() <= seg_end)
      assert_false(at == seg_end)
    }
  }
  // 最后一次请求是 Tracks 的体，不在段尾再发
  let last = sr.requests[sr.requests.length() - 1]
  assert_eq(last.0 + last.1.to_int64(), seg_end)
  assert_true(last.1 < 16 || last.1 <= 64)
}

///|
async test "probe → JSON：Colour 的原色 / 传递 / 矩阵 / 范围 / 每通道位数据实输出，没写的轨是 null" {
  // BitsPerChannel（55B2）是 Colour（55B0）的子元素（规范路径 Video > Colour > BitsPerChannel）；
  // 范围写 1（有限）→ full_range=false（mkv6 修正：上一版把 0/1 弄反）
  let colour = mkbt_el(
    b"\x55\xB0",
    mkbt_el(b"\x55\xB1", mkbt_uint(1L)) +
    mkbt_el(b"\x55\xBA", mkbt_uint(16L)) +
    mkbt_el(b"\x55\xBB", mkbt_uint(9L)) +
    mkbt_el(b"\x55\xB9", mkbt_uint(1L)) +
    mkbt_el(b"\x55\xB2", mkbt_uint(10L)),
  )
  let info = mkbt_el(mkbt_info_id, mkbt_el(b"\x44\x89", mkbt_f64(1.0)))
  let tracks = mkbt_el(
    mkbt_tracks_id,
    mkbt_track(
      1L,
      1L,
      b"V_MPEGH/ISO/HEVC",
      mkbt_el(b"\xE0", mkbt_el(b"\xB0", mkbt_uint(3840)) + colour),
    ) +
    mkbt_track(
      2L,
      1L,
      b"V_MPEG4/ISO/AVC",
      mkbt_el(b"\xE0", mkbt_el(b"\xB0", mkbt_uint(1920))),
    ) +
    mkbt_track(3L, 2L, b"A_OPUS", b""),
  )
  let data = mkbt_ebml(b"matroska") +
    mkbt_el(b"\x18\x53\x80\x67", info + tracks)
  let report = @moodiainfo.probe(@moodiainfo.memory_reader(data))
  let json = report.to_json_string()
  // 第一条视频轨：color 对象里四项齐全，bit_depth 来自 BitsPerChannel
  assert_true(json.contains("\"bit_depth\": 10"))
  assert_true(json.contains("\"color\": {"))
  assert_true(json.contains("\"primaries\": 9"))
  assert_true(json.contains("\"transfer\": 16"))
  assert_true(json.contains("\"matrix\": 1"))
  assert_true(json.contains("\"full_range\": false"))
  // 第二条视频轨：没写 Colour → color null、bit_depth null（结构断言在下面逐轨核）
  assert_true(json.contains("\"color\": null"))
  assert_true(json.contains("\"bit_depth\": null"))
  // 直接核结构，不只看字符串
  for t in report.tracks {
    match t {
      @moodiainfo.Track::Video(v) =>
        if v.id == 1 {
          assert_eq(
            v.color,
            Some({
              primaries: Some(9),
              transfer: Some(16),
              matrix: Some(1),
              // Range 1 = Broadcast Limited → false
              full_range: Some(false),
            }),
          )
          assert_eq(v.bit_depth, Some(10))
        } else {
          assert_true(v.color is None)
          assert_true(v.bit_depth is None)
        }
      _ => ()
    }
  }
}

///|
async test "probe：真实短读——每次只给 20 字节，容器照认、元素头和 Info 读全、Tracks 读不全就不报轨，不崩" {
  let info = mkbt_el(
    mkbt_info_id,
    mkbt_el(b"\x2A\xD7\xB1", mkbt_uint(1000000L)) +
    mkbt_el(b"\x44\x89", mkbt_f64(1000.0)),
  )
  let tracks = mkbt_el(
    mkbt_tracks_id,
    mkbt_track(
      1L,
      1L,
      b"V_VP9",
      mkbt_el(b"\xE0", mkbt_el(b"\xB0", mkbt_uint(640))),
    ),
  )
  let data = mkbt_ebml(b"matroska") +
    mkbt_el(b"\x18\x53\x80\x67", info + tracks)
  // 每次最多 20 字节：DocType（8 字节只给到 4 字节）被嗅探层按既有口径补成 "matr????"；
  // 元素头 16 字节读得全、Info 体 16 字节读得全；Tracks 体 20 多字节只读到 20 → TrackEntry 不完整 → 不报轨
  let vr = vr_short(data, 20)
  let report = @moodiainfo.probe(vr)
  assert_eq(report.container, @moodiainfo.Matroska("matr????"))
  assert_eq(
    report.duration,
    Some({ units: 1000000000L, timescale: 1000000000L, }),
  )
  assert_eq(report.tracks.length(), 0)
  assert_eq(report.bitrate, Some(data.length().to_int64() * 8L))
  // 不限短读：同一文件读全
  let vr2 = vr_short(data, 0)
  let full = @moodiainfo.probe(vr2)
  assert_eq(full.container, @moodiainfo.Matroska("matroska"))
  assert_eq(
    full.duration,
    Some({ units: 1000000000L, timescale: 1000000000L, }),
  )
  assert_eq(full.tracks.length(), 1)
  assert_eq(mkbt_width(full), Some(640))
}

///|
fn mkbt_width(report : @moodiainfo.Report) -> Int32? {
  for t in report.tracks {
    match t {
      @moodiainfo.Track::Video(v) => return Some(v.width)
      _ => ()
    }
  }
  None
}

// ---------- 第三批：Title / Tags / Chapters 经公开 probe ----------

///|
let mkbt_tags_id : Bytes = b"\x12\x54\xC3\x67"

///|
let mkbt_chapters_id : Bytes = b"\x10\x43\xA7\x70"

///|
fn mkbt_tags(body : Bytes) -> Bytes {
  mkbt_el(mkbt_tags_id, body)
}

///|
/// 一个文件级 Tag（Targets 只写 TagTrackUID=0），`simple` 是若干 SimpleTag 拼好的体。
fn mkbt_tag_file(simple : Bytes) -> Bytes {
  mkbt_el(
    b"\x73\x73",
    mkbt_el(b"\x63\xC0", mkbt_el(b"\x63\xC5", mkbt_uint(0L))) + simple,
  )
}

///|
/// 一个针对轨（TagTrackUID=1）的 Tag。
fn mkbt_tag_track(simple : Bytes) -> Bytes {
  mkbt_el(
    b"\x73\x73",
    mkbt_el(b"\x63\xC0", mkbt_el(b"\x63\xC5", mkbt_uint(1L))) + simple,
  )
}

///|
fn mkbt_simple(name : Bytes, value : Bytes, children~ : Bytes = b"") -> Bytes {
  mkbt_el(
    b"\x67\xC8",
    mkbt_el(b"\x45\xA3", name) + mkbt_el(b"\x44\x87", value) + children,
  )
}

///|
fn mkbt_chapters(body : Bytes) -> Bytes {
  mkbt_el(mkbt_chapters_id, body)
}

///|
fn mkbt_chapter(
  start : Int64,
  end~ : Int64? = None,
  title~ : Bytes = b"",
  raw~ : Bytes = b"",
) -> Bytes {
  let mut body = mkbt_el(b"\x91", mkbt_uint(start))
  match end {
    Some(e) => body = body + mkbt_el(b"\x92", mkbt_uint(e))
    None => ()
  }
  if title.length() > 0 {
    body = body + mkbt_el(b"\x80", mkbt_el(b"\x85", title))
  }
  mkbt_el(b"\xB6", body + raw)
}

///|
fn mkbt_keys(report : @moodiainfo.Report) -> Array[String] {
  let out : Array[String] = []
  for t in report.tags {
    out.push(t.key)
  }
  out
}

///|
async test "probe → JSON：Info Title、文件级标签（同键多值 / 嵌套 / 控制字符）、章节起止与标题；针对轨的标签不进" {
  let info = mkbt_el(
    mkbt_info_id,
    mkbt_el(b"\x2A\xD7\xB1", mkbt_uint(1000000L)) +
    mkbt_el(b"\x44\x89", mkbt_f64(3.0)) +
    mkbt_el(b"\x7B\xA9", b"T\x01x"),
  )
  let tags = mkbt_tags(
    mkbt_tag_file(
      mkbt_simple(b"ARTIST", b"A") +
      mkbt_simple(b"ARTIST", b"B") +
      mkbt_simple(b"P", b"pv", children=mkbt_simple(b"C", b"cv")) +
      mkbt_simple(b"CTRL", b"a\x00b"),
    ) +
    mkbt_tag_track(mkbt_simple(b"TRACK_ONLY", b"x")),
  )
  let chapters = mkbt_chapters(
    mkbt_el(
      b"\x45\xB9",
      mkbt_chapter(0L, end=Some(1500000000L), title=b"Intro") +
      mkbt_chapter(1500000000L, title=b"Main"),
    ),
  )
  let tracks = mkbt_el(mkbt_tracks_id, mkbt_track(1L, 1L, b"V_VP9", b""))
  // Info、Tracks 在前，Tags / Chapters 在一个已知尺寸的 Cluster 之后
  let data = mkbt_ebml(b"matroska") +
    mkbt_el(
      b"\x18\x53\x80\x67",
      info +
      tracks +
      mkbt_el(b"\x1F\x43\xB6\x75", Bytes::makei(70000, fn(_) { b'\xAB' })) +
      tags +
      chapters,
    )
  let report = @moodiainfo.probe(@moodiainfo.memory_reader(data))
  assert_eq(mkbt_keys(report), ["Title", "ARTIST", "ARTIST", "P", "P/C", "CTRL"])
  assert_eq(report.tags[0].value, "T\u{0001}x")
  assert_eq(report.tags[1].value, "A")
  assert_eq(report.tags[2].value, "B")
  assert_eq(report.tags[3].value, "pv")
  assert_eq(report.tags[4].value, "cv")
  assert_eq(report.tags[5].value, "a\u{0000}b")
  assert_eq(report.chapters.length(), 2)
  assert_eq(report.chapters[0].title, Some("Intro"))
  assert_eq(report.chapters[0].start.units, 0L)
  assert_eq(report.chapters[0].end.unwrap().units, 1500000000L)
  assert_eq(report.chapters[1].title, Some("Main"))
  assert_eq(report.chapters[1].start.units, 1500000000L)
  assert_true(report.chapters[1].end is None)
  let json = report.to_json_string()
  assert_true(json.contains("\"key\": \"Title\""))
  assert_true(json.contains("\"value\": \"T\\u0001x\""))
  assert_true(json.contains("\"value\": \"a\\u0000b\""))
  assert_true(json.contains("\"key\": \"P/C\""))
  assert_true(json.contains("\"title\": \"Intro\""))
  assert_true(json.contains("\"title\": \"Main\""))
  assert_false(json.contains("TRACK_ONLY"))
}

///|
async test "probe（严格替身）：段尾 Tags / Chapters 按 SeekHead 跳读；Cluster 体有界一次读完（不逐块反复读、不越过体尾）；体里没有合法块 → 载荷事实不完整、不报" {
  let info = mkbt_el(mkbt_info_id, mkbt_el(b"\x44\x89", mkbt_f64(2.0)))
  let tracks = mkbt_el(mkbt_tracks_id, mkbt_track(1L, 1L, b"V_VP9", b""))
  let payload = 1000
  let cluster = mkbt_el(
    b"\x1F\x43\xB6\x75",
    Bytes::makei(payload, fn(_) { b'\xAB' }),
  )
  let cluster_hdr_len = 4L + mkbt_size(payload.to_int64()).length().to_int64()
  let tags = mkbt_tags(mkbt_tag_file(mkbt_simple(b"K", b"v")))
  let chapters = mkbt_chapters(
    mkbt_el(b"\x45\xB9", mkbt_chapter(0L, title=b"c1")),
  )
  // SeekHead（位置 2 字节定宽）指向 Tags / Chapters
  let sh_len = mkbt_el(
    b"\x11\x4D\x9B\x74",
    mkbt_seek(mkbt_tags_id, 0L, 2) + mkbt_seek(mkbt_chapters_id, 0L, 2),
  ).length()
  let tags_at = sh_len.to_int64() +
    info.length().to_int64() +
    tracks.length().to_int64() +
    cluster.length().to_int64()
  let chapters_at = tags_at + tags.length().to_int64()
  let seekhead = mkbt_el(
    b"\x11\x4D\x9B\x74",
    mkbt_seek(mkbt_tags_id, tags_at, 2) +
    mkbt_seek(mkbt_chapters_id, chapters_at, 2),
  )
  assert_eq(seekhead.length(), sh_len)
  let ebml = mkbt_ebml(b"matroska")
  let seg_body = seekhead + info + tracks + cluster + tags + chapters
  let seg_start = ebml.length().to_int64() +
    4L +
    mkbt_size(seg_body.length().to_int64()).length().to_int64()
  let seg_end = seg_start + seg_body.length().to_int64()
  let cluster_at = seg_start +
    sh_len.to_int64() +
    info.length().to_int64() +
    tracks.length().to_int64()
  let data = ebml +
    mkbt_el(b"\x18\x53\x80\x67", seg_body) +
    Bytes::makei(300, fn(_) { b'\xEE' })
  // 禁区 = Cluster 体尾之后到段尾（Tags / Chapters 除外由 SeekHead 跳读）：体读不得越界
  let sr = StrictReader::{
    data,
    seg_end,
    requests: [],
    forbidden: [(cluster_at + cluster.length().to_int64(), tags_at)],
  }
  let report = @moodiainfo.probe(sr)
  assert_eq(mkbt_keys(report), ["K"])
  assert_eq(report.chapters.length(), 1)
  assert_eq(report.chapters[0].title, Some("c1"))
  // 落在 Cluster 里的读取：头 2 / 3 / 1 三段（止于头长）读两轮——第一轮遇到时 SeekHead 还有 Tags / Chapters 要跳读，
  // 打断点记在 Cluster 起点，跳读完回来再读一轮头，然后体恰一次（整个体，一次读完，不逐块反复读）
  let mut head_reads = 0
  let mut body_reads = 0
  for (at, len) in sr.requests {
    if at >= cluster_at && at < cluster_at + cluster.length().to_int64() {
      if at < cluster_at + cluster_hdr_len {
        head_reads = head_reads + 1
        assert_true(at + len.to_int64() <= cluster_at + cluster_hdr_len)
      } else {
        body_reads = body_reads + 1
        assert_eq(at, cluster_at + cluster_hdr_len)
        assert_eq(len, payload)
      }
    }
  }
  assert_eq(head_reads, 6)
  assert_eq(body_reads, 1)
  // 33 次：顶层 / Info / Tracks / SeekHead 的头与体 + 跳读 Tags / Chapters + 回到 Cluster 的第二轮头 + 体 1 次
  assert_true(sr.requests.length() <= 40)
  // 体里没有 Timestamp / 块（全是 0xAB）：块序列不完整 → 这条 VP9 轨的时长 / 采样计时 / 首帧档位都不报
  let v = mkbt_video_of(report, 0)
  assert_eq((v.duration, v.sampling, v.profile), (None, None, None))
}

///|
async test "probe：短读——每次只给 12 字节时头读得全、Tags 体读不全就不收，不崩" {
  let info = mkbt_el(mkbt_info_id, mkbt_el(b"\x44\x89", mkbt_f64(1.0)))
  let tags = mkbt_tags(mkbt_tag_file(mkbt_simple(b"K", b"v")))
  let data = mkbt_ebml(b"matroska") + mkbt_el(b"\x18\x53\x80\x67", info + tags)
  let vr = vr_short(data, 12)
  let report = @moodiainfo.probe(vr)
  // 每次 12 字节：DocType（第 16 字节起）完全读不到，容器按嗅探层既有口径记成 Matroska("")
  assert_eq(report.container, @moodiainfo.Matroska(""))
  assert_eq(report.duration, Some({ units: 1000000L, timescale: 1000000000L, }))
  // Tags 体 15 字节只读到 12：外层 Tag 元素不完整，一条都不收
  assert_eq(report.tags.length(), 0)
  let vr2 = vr_short(data, 0)
  let full = @moodiainfo.probe(vr2)
  assert_eq(mkbt_keys(full), ["K"])
}

///|
async test "probe：>4 GiB 虚拟文件，Tags / Chapters 在段尾按 SeekHead 定位读到，空洞一个字节不读" {
  let gib4 = 4294967296L
  let ebml = mkbt_ebml(b"matroska")
  let info = mkbt_el(mkbt_info_id, mkbt_el(b"\x44\x89", mkbt_f64(6.0)))
  let tracks = mkbt_el(mkbt_tracks_id, mkbt_track(1L, 1L, b"V_VP9", b""))
  let tags = mkbt_tags(mkbt_tag_file(mkbt_simple(b"K", b"v")))
  let chapters = mkbt_chapters(
    mkbt_el(b"\x45\xB9", mkbt_chapter(0L, title=b"c1")),
  )
  let tags_rel = gib4 + 1000L
  let chapters_rel = tags_rel + tags.length().to_int64()
  let seg_len = chapters_rel + chapters.length().to_int64()
  let seg_start = ebml.length().to_int64() + 4L + 8L
  let sh_len = mkbt_el(
    b"\x11\x4D\x9B\x74",
    mkbt_seek(mkbt_info_id, 0L, 8) +
    mkbt_seek(mkbt_tracks_id, 0L, 8) +
    mkbt_seek(mkbt_tags_id, 0L, 8) +
    mkbt_seek(mkbt_chapters_id, 0L, 8),
  ).length()
  let info_rel = sh_len.to_int64() + 12L + 10L
  let tracks_rel = info_rel + info.length().to_int64()
  let seekhead = mkbt_el(
    b"\x11\x4D\x9B\x74",
    mkbt_seek(mkbt_info_id, info_rel, 8) +
    mkbt_seek(mkbt_tracks_id, tracks_rel, 8) +
    mkbt_seek(mkbt_tags_id, tags_rel, 8) +
    mkbt_seek(mkbt_chapters_id, chapters_rel, 8),
  )
  assert_eq(seekhead.length(), sh_len)
  let cluster_hdr = b"\x1F\x43\xB6\x75" +
    b"\x01" +
    mkbt_be(info_rel - sh_len.to_int64() - 12L, 7)
  let seg_hdr = b"\x18\x53\x80\x67" + b"\x01" + mkbt_be(seg_len, 7)
  let total = seg_start + seg_len
  let vr = vr_sparse(length=total, chunks=[
    (0L, ebml),
    (ebml.length().to_int64(), seg_hdr),
    (seg_start, seekhead),
    (seg_start + sh_len.to_int64(), cluster_hdr),
    (seg_start + info_rel, info),
    (seg_start + tracks_rel, tracks),
    (seg_start + tags_rel, tags),
    (seg_start + chapters_rel, chapters),
  ])
  let report = @moodiainfo.probe(vr)
  assert_eq(report.file_size, total)
  assert_eq(mkbt_keys(report), ["K"])
  assert_eq(report.chapters.length(), 1)
  assert_eq(report.tracks.length(), 1)
  for at in vr.ats {
    let rel = at - seg_start
    // Tracks 之后会有一次 2 字节的探头判断「后面还有没有元素」，落在空洞开头，合法
    assert_true(
      rel < tracks_rel + tracks.length().to_int64() + 2L ||
      (rel >= tags_rel && rel < chapters_rel + chapters.length().to_int64()),
    )
  }
  assert_true(vr.bytes < 4096L)
  assert_true(vr.reads < 48)
}

// ---------- fix1：章节排序 / 标签文件顺序 / 截断 Targets / 键放大（先写失败例再修） ----------

///|
/// 一个 Tag：`targets` 为 None 不写 Targets；`simple` 是若干 SimpleTag 拼好的体。
fn mkbt_tag(targets~ : Bytes? = None, simple~ : Bytes = b"") -> Bytes {
  let mut body = b""
  match targets {
    Some(t) => body = body + t
    None => ()
  }
  mkbt_el(b"\x73\x73", body + simple)
}

///|
/// Targets 体：TagTrackUID=1（针对轨）。
fn mkbt_targets_track1() -> Bytes {
  mkbt_el(b"\x63\xC0", mkbt_el(b"\x63\xC5", mkbt_uint(1L)))
}

///|
/// 只含一条轨的最小 Tracks，让 Info / Tracks / Tags / Chapters 四类能凑齐。
fn mkbt_min_tracks() -> Bytes {
  mkbt_el(mkbt_tracks_id, mkbt_track(1L, 1L, b"V_VP9", b""))
}

///|
fn mkbt_titles(report : @moodiainfo.Report) -> Array[String?] {
  let out : Array[String?] = []
  for c in report.chapters {
    out.push(c.title)
  }
  out
}

///|
async test "fix1 失败例：章节按开始时间排，同起点保持文件顺序" {
  let atoms = mkbt_chapter(3000000000L, title=b"c3") +
    mkbt_chapter(1000000000L, title=b"c1") +
    mkbt_chapter(2000000000L, title=b"c2") +
    mkbt_chapter(1000000000L, title=b"c1b")
  let chapters = mkbt_chapters(mkbt_el(b"\x45\xB9", atoms))
  let data = mkbt_ebml(b"matroska") +
    mkbt_el(
      b"\x18\x53\x80\x67",
      mkbt_el(mkbt_info_id, mkbt_el(b"\x44\x89", mkbt_f64(1.0))) +
      mkbt_min_tracks() +
      chapters,
    )
  let report = @moodiainfo.probe(@moodiainfo.memory_reader(data))
  assert_eq(mkbt_titles(report), [
    Some("c1"),
    Some("c1b"),
    Some("c2"),
    Some("c3"),
  ])
  assert_eq(report.chapters[0].start.units, 1000000000L)
  assert_eq(report.chapters[3].start.units, 3000000000L)
}

///|
async test "fix1 失败例：Tags 元素排在 Info 之前时，标签按文件顺序（Tags 的在前，Title 在后）" {
  let tags = mkbt_tags(mkbt_tag_file(mkbt_simple(b"K", b"v")))
  let info = mkbt_el(
    mkbt_info_id,
    mkbt_el(b"\x44\x89", mkbt_f64(1.0)) + mkbt_el(b"\x7B\xA9", b"T"),
  )
  let data = mkbt_ebml(b"matroska") +
    mkbt_el(b"\x18\x53\x80\x67", tags + info + mkbt_min_tracks())
  let report = @moodiainfo.probe(@moodiainfo.memory_reader(data))
  assert_eq(mkbt_keys(report), ["K", "Title"])
}

///|
async test "fix1 失败例：四类都齐了之后的第二个 Tags 也要收（无 SeekHead 线性走 / 有 SeekHead 跳读两种）" {
  let info = mkbt_el(
    mkbt_info_id,
    mkbt_el(b"\x44\x89", mkbt_f64(1.0)) + mkbt_el(b"\x7B\xA9", b"T"),
  )
  let tags1 = mkbt_tags(mkbt_tag_file(mkbt_simple(b"A", b"1")))
  let tags2 = mkbt_tags(mkbt_tag_file(mkbt_simple(b"B", b"2")))
  let chapters = mkbt_chapters(
    mkbt_el(b"\x45\xB9", mkbt_chapter(0L, title=b"c")),
  )
  let cluster = mkbt_el(
    b"\x1F\x43\xB6\x75",
    Bytes::makei(200, fn(_) { b'\xAB' }),
  )
  // 无 SeekHead：Info、Tracks、Tags#1、Chapters、Cluster、Tags#2
  let data = mkbt_ebml(b"matroska") +
    mkbt_el(
      b"\x18\x53\x80\x67",
      info + mkbt_min_tracks() + tags1 + chapters + cluster + tags2,
    )
  let report = @moodiainfo.probe(@moodiainfo.memory_reader(data))
  assert_eq(mkbt_keys(report), ["Title", "A", "B"])
  // 有 SeekHead：只指向段尾的 Tags#1 与 Chapters，Tags#2 在 Chapters 之后——跳读完要接着线性走
  let body_wo_sh = info + mkbt_min_tracks() + cluster + tags1 + chapters + tags2
  let sh_len = mkbt_el(
    b"\x11\x4D\x9B\x74",
    mkbt_seek(mkbt_tags_id, 0L, 4) + mkbt_seek(mkbt_chapters_id, 0L, 4),
  ).length()
  let tags1_at = sh_len.to_int64() +
    info.length().to_int64() +
    mkbt_min_tracks().length().to_int64() +
    cluster.length().to_int64()
  let chapters_at = tags1_at + tags1.length().to_int64()
  let seekhead = mkbt_el(
    b"\x11\x4D\x9B\x74",
    mkbt_seek(mkbt_tags_id, tags1_at, 4) +
    mkbt_seek(mkbt_chapters_id, chapters_at, 4),
  )
  assert_eq(seekhead.length(), sh_len)
  let data2 = mkbt_ebml(b"matroska") +
    mkbt_el(b"\x18\x53\x80\x67", seekhead + body_wo_sh)
  let report2 = @moodiainfo.probe(@moodiainfo.memory_reader(data2))
  assert_eq(mkbt_keys(report2), ["Title", "A", "B"])
  assert_eq(report2.chapters.length(), 1)
  // SeekHead 条目逆序且重复指向（4 条，比上面 2 条的长，偏移要按 4 条的长度重算）：不重复、不漏
  let sh_len4 = mkbt_el(
    b"\x11\x4D\x9B\x74",
    mkbt_seek(mkbt_chapters_id, 0L, 4) +
    mkbt_seek(mkbt_tags_id, 0L, 4) +
    mkbt_seek(mkbt_chapters_id, 0L, 4) +
    mkbt_seek(mkbt_tags_id, 0L, 4),
  ).length()
  let tags1_at4 = sh_len4.to_int64() +
    info.length().to_int64() +
    mkbt_min_tracks().length().to_int64() +
    cluster.length().to_int64()
  let chapters_at4 = tags1_at4 + tags1.length().to_int64()
  let seekhead_rev = mkbt_el(
    b"\x11\x4D\x9B\x74",
    mkbt_seek(mkbt_chapters_id, chapters_at4, 4) +
    mkbt_seek(mkbt_tags_id, tags1_at4, 4) +
    mkbt_seek(mkbt_chapters_id, chapters_at4, 4) +
    mkbt_seek(mkbt_tags_id, tags1_at4, 4),
  )
  assert_eq(seekhead_rev.length(), sh_len4)
  let data3 = mkbt_ebml(b"matroska") +
    mkbt_el(b"\x18\x53\x80\x67", seekhead_rev + body_wo_sh)
  let report3 = @moodiainfo.probe(@moodiainfo.memory_reader(data3))
  assert_eq(mkbt_keys(report3), ["Title", "A", "B"])
  assert_eq(report3.chapters.length(), 1)
}

///|
async test "fix1 失败例：Targets 被截断 / 非法 / 外层 Tag 不完整时，归属不明的 SimpleTag 不能当文件级；完整独立的照留" {
  // Tags#1（完整）：Tag X 针对 TrackUID=1 → 不收；Tag D 文件级 → 收；
  // Tag F 文件级（Targets TrackUID=0 完整）：F 收，同 Tag 里 TagString 半截的 G 不收
  let targets_zero = mkbt_el(b"\x63\xC0", mkbt_el(b"\x63\xC5", mkbt_uint(0L)))
  let tags1 = mkbt_tags(
    mkbt_tag(
      targets=Some(mkbt_targets_track1()),
      simple=mkbt_simple(b"X", b"x"),
    ) +
    mkbt_tag_file(mkbt_simple(b"D", b"d")) +
    mkbt_tag(
      targets=Some(targets_zero),
      simple=mkbt_simple(b"F", b"f") +
        // G：TagString 声明 8 字节只给 3 字节（SimpleTag 本身按实际长度算，所以是 TagString 不完整）
        mkbt_el(
          b"\x67\xC8",
          mkbt_el(b"\x45\xA3", b"G") + mkbt_id2(0x4487) + b"\x88" + b"abc",
        ),
    ),
  )
  // Tags#2：三个 SimpleTag 在前的 Tag——
  //   B：Targets 声明 20 字节只给了 4 字节（Targets 不完整，归属不明）
  //   E：Targets 里 TrackUID 写了 9 字节（放不进，归属不明）
  //   C：SimpleTag 之后 Targets 的头被文件截断只剩 1 字节（Tag 本身不完整）
  let tag_b = mkbt_tag(
    simple=mkbt_simple(b"B", b"b"),
    targets=Some(b"\x63\xC0" + b"\x94" + b"\x63\xC5\x81"),
  )
  let tag_e = mkbt_tag(
    simple=mkbt_simple(b"E", b"e"),
    targets=Some(
      mkbt_el(
        b"\x63\xC0",
        b"\x63\xC5\x89" + b"\x00\x00\x00\x00\x00\x00\x00\x00\x01",
      ),
    ),
  )
  let tag_c = mkbt_el(b"\x73\x73", mkbt_simple(b"C", b"c") + b"\x63")
  let tags2 = mkbt_tags(tag_b + tag_e + tag_c)
  let info = mkbt_el(mkbt_info_id, mkbt_el(b"\x44\x89", mkbt_f64(1.0)))
  let seg = mkbt_el(
    b"\x18\x53\x80\x67",
    info + mkbt_min_tracks() + tags1 + tags2,
  )
  let data = mkbt_ebml(b"matroska") + seg
  let report = @moodiainfo.probe(@moodiainfo.memory_reader(data))
  assert_eq(mkbt_keys(report), ["D", "F"])
}

///|
/// 2 字节元素 ID 的字节。
fn mkbt_id2(id : Int32) -> Bytes {
  Bytes::makei(2, fn(i) { ((id >> (8 * (1 - i))) & 0xFF).to_byte() })
}

///|
async test "fix1 失败例：长父名 × 多子项不能把键放大到预算之外（最终键+值总量 ≤ 4 MiB）" {
  let long_name = Bytes::makei(60000, fn(_) { b'P' })
  let mut leaf_children = b""
  for i = 1; i <= 200; i = i + 1 {
    leaf_children = leaf_children +
      mkbt_simple(@utf8.encode("c" + i.to_string()), b"v")
  }
  // 链：P(60000) → P → … 共 4 层，最后一层带 200 个子项
  let mut chain = mkbt_el(
    b"\x67\xC8",
    mkbt_el(b"\x45\xA3", long_name) +
    mkbt_el(b"\x44\x87", b"pv") +
    leaf_children,
  )
  for _ in 0..<3 {
    chain = mkbt_el(
      b"\x67\xC8",
      mkbt_el(b"\x45\xA3", long_name) + mkbt_el(b"\x44\x87", b"pv") + chain,
    )
  }
  let tags = mkbt_tags(mkbt_tag_file(chain))
  let info = mkbt_el(mkbt_info_id, mkbt_el(b"\x44\x89", mkbt_f64(1.0)))
  let data = mkbt_ebml(b"matroska") +
    mkbt_el(b"\x18\x53\x80\x67", info + mkbt_min_tracks() + tags)
  let report = @moodiainfo.probe(@moodiainfo.memory_reader(data))
  let mut total = 0
  for t in report.tags {
    total = total + t.key.length() + t.value.length()
  }
  assert_true(total <= 4194304)
  assert_true(report.tags.length() >= 1)
}

// ---------- mkv4 next：外部章节引用 / 有序版本 / CodecPrivate ----------

///|
/// WebM OpusHead：magic + version 1 + channels + pre-skip + 原始输入采样率（LE32）+ 增益 + mapping family 0。
fn mkbt_opus_head(channels : Int64, input_rate : Int64) -> Bytes {
  b"OpusHead" +
  b"\x01" +
  Bytes::makei(1, fn(_) { channels.to_byte() }) +
  b"\x38\x01" +
  mkbt_le32(input_rate) +
  b"\x00\x00" +
  b"\x00"
}

///|
fn mkbt_le32(v : Int64) -> Bytes {
  Bytes::makei(4, fn(i) { ((v >> (8 * i)) & 0xFFL).to_int().to_byte() })
}

///|
/// 一个 Vorbis 识别头（30 字节，01 "vorbis" 开头；Matroska 封装由 mkbt_vorbis_xiph 套）：
/// version0 + 声道 + 采样率 + max 0 + 标称码率 + min 0 + blocksize 0xb8 + framing 1。
fn mkbt_vorbis_ident(channels : Int64, rate : Int64, nominal : Int64) -> Bytes {
  b"\x01vorbis" +
  mkbt_le32(0L) +
  Bytes::makei(1, fn(_) { channels.to_byte() }) +
  mkbt_le32(rate) +
  mkbt_le32(0L) +
  mkbt_le32(nominal) +
  mkbt_le32(0L) +
  b"\xB8\x01"
}

///|
/// Matroska 的 Vorbis CodecPrivate 封装：0x02 + 识别头长（30 → 1e）+ 注释头长（300 → ff 2d）+ 01/03/05 三个头。
fn mkbt_vorbis_xiph(ident : Bytes) -> Bytes {
  b"\x02\x1e\xff\x2d" +
  ident +
  b"\x03vorbis" +
  Bytes::makei(293, fn(_) { b'\x00' }) +
  b"\x05" +
  Bytes::makei(20, fn(_) { b'\x5a' })
}

///|
/// AV1CodecConfigurationRecord 头 4 字节：marker=1 version=1 profile level；tier/high_bitdepth/twelve_bit/mono/ss_x/ss_y/pos。
fn mkbt_av1_cfg(
  profile : Int64,
  high_bd : Int64,
  twelve : Int64,
  mono : Int64,
  ssx : Int64,
  ssy : Int64,
) -> Bytes {
  // byte2 位序：seq_tier_0(7) high_bitdepth(6) twelve_bit(5) monochrome(4) ss_x(3) ss_y(2) pos(1..0)
  let b1 = ((profile << 5) & 0xFFL).to_int().to_byte()
  let b2 = ((high_bd << 6) |
    (twelve << 5) |
    (mono << 4) |
    (ssx << 3) |
    (ssy << 2))
    .to_int()
    .to_byte()
  let arr : Array[Byte] = [b'\x81', b1, b2, b'\x00']
  Bytes::from_array(arr)
}

///|
/// CodecPrivate（TrackEntry 直接子元素）。
fn mkbt_codec_private(body : Bytes) -> Bytes {
  mkbt_el(b"\x63\xA2", body)
}

///|
fn mkbt_audio_el(
  sampling~ : Double? = None,
  channels~ : Int64? = None,
) -> Bytes {
  let mut body = b""
  match sampling {
    Some(s) => body = body + mkbt_el(b"\xB5", mkbt_f64(s))
    None => ()
  }
  match channels {
    Some(c) => body = body + mkbt_el(b"\x9F", mkbt_uint(c))
    None => ()
  }
  mkbt_el(b"\xE1", body)
}

///|
fn mkbt_min_file(
  tracks : Bytes,
  chapters~ : Bytes = b"",
  info_extra~ : Bytes = b"",
) -> Bytes {
  mkbt_ebml(b"matroska") +
  mkbt_el(
    b"\x18\x53\x80\x67",
    mkbt_el(mkbt_info_id, mkbt_el(b"\x44\x89", mkbt_f64(1.0)) + info_extra) +
    mkbt_el(mkbt_tracks_id, tracks) +
    chapters,
  )
}

///|
fn mkbt_audio_of(
  report : @moodiainfo.Report,
  n : Int32,
) -> @moodiainfo.AudioTrack {
  let mut seen = 0
  for t in report.tracks {
    match t {
      @moodiainfo.Track::Audio(a) =>
        if seen == n {
          return a
        } else {
          seen = seen + 1
        }
      _ => ()
    }
  }
  abort("没有这条音频轨")
}

///|
fn mkbt_video_of(
  report : @moodiainfo.Report,
  n : Int32,
) -> @moodiainfo.VideoTrack {
  let mut seen = 0
  for t in report.tracks {
    match t {
      @moodiainfo.Track::Video(v) =>
        if seen == n {
          return v
        } else {
          seen = seen + 1
        }
      _ => ()
    }
  }
  abort("没有这条视频轨")
}

///|
async test "mkv4 反例：ChapterSegmentUID 引用外部段的章节（含其子章）不能登记成本段章节；有序版本仍按开始时间排" {
  let own_ch = mkbt_chapter(0L, title=b"local")
  let external = mkbt_chapter(
    5000000000L,
    title=b"external",
    raw=mkbt_el(b"\x6E\x67", mkbt_uint(777L)) +
      mkbt_chapter(6000000000L, title=b"ext-child"),
  )
  let child_of_local = mkbt_chapter(7000000000L, title=b"local-child")
  let ordered_edition = mkbt_el(
    b"\x45\xB9",
    mkbt_el(b"\x45\xDD", mkbt_uint(1L)) +
    mkbt_chapter(3000000000L, title=b"o3") +
    mkbt_chapter(
      1000000000L,
      title=b"o1",
      raw=mkbt_el(b"\x6E\x67", Bytes::makei(16, fn(_) { b'\x00' })) +
        child_of_local,
    ) +
    mkbt_chapter(2000000000L, title=b"o2"),
  )
  let data = mkbt_min_file(
    mkbt_track(1L, 1L, b"V_VP9", b""),
    chapters=mkbt_chapters(mkbt_el(b"\x45\xB9", own_ch + external)),
  )
  let report = @moodiainfo.probe(@moodiainfo.memory_reader(data))
  assert_eq(mkbt_titles(report), [Some("local")])
  // 父章 ChapterSegmentUID=0（本段）→ 它自己和无 UID 的子章都是本段章节；有序版本照开始时间排
  let data2 = mkbt_min_file(
    mkbt_track(1L, 1L, b"V_VP9", b""),
    chapters=mkbt_chapters(ordered_edition),
  )
  let report2 = @moodiainfo.probe(@moodiainfo.memory_reader(data2))
  assert_eq(mkbt_titles(report2), [
    Some("o1"),
    Some("o2"),
    Some("o3"),
    Some("local-child"),
  ])
  assert_eq(report2.chapters[3].start.units, 7000000000L)
}

///|
async test "mkv4 反例：Opus 的声道来自 OpusHead，采样率只认播放采样率，不把原始输入采样率当播放率；轨元素优先" {
  // 轨 1：Audio 只写了 SamplingFrequency 48000 → 声道从 OpusHead 取；OpusHead 原始输入率 16000 不进报告
  let t1 = mkbt_track(
    1L,
    2L,
    b"A_OPUS",
    mkbt_audio_el(sampling=Some(48000.0)) +
    mkbt_codec_private(mkbt_opus_head(2L, 16000L)),
  )
  // 轨 2：Audio.Channels=6 与 OpusHead 声道 2 冲突 → 以轨元素为准（容器事实），不猜
  let t2 = mkbt_track(
    2L,
    2L,
    b"A_OPUS",
    mkbt_audio_el(sampling=Some(48000.0), channels=Some(6L)) +
    mkbt_codec_private(mkbt_opus_head(2L, 48000L)),
  )
  // 轨 3：没有 Audio 元素、OpusHead 坏 magic → 不采信它的声道，按规范缺省 1；采样率按规范缺省 8000
  let t3 = mkbt_track(
    3L,
    2L,
    b"A_OPUS",
    mkbt_codec_private(
      b"OpusXXX\x01\x02\x38\x01" + mkbt_le32(48000L) + b"\x00\x00\x00",
    ),
  )
  // 轨 4：OpusHead version≠1 → 不采信
  let t4 = mkbt_track(
    4L,
    2L,
    b"A_OPUS",
    mkbt_codec_private(
      b"OpusHead\x02\x02\x38\x01" + mkbt_le32(48000L) + b"\x00\x00\x00",
    ),
  )
  let report = @moodiainfo.probe(
    @moodiainfo.memory_reader(mkbt_min_file(t1 + t2 + t3 + t4)),
  )
  assert_eq(report.tracks.length(), 4)
  let a1 = mkbt_audio_of(report, 0)
  assert_eq(a1.channels, Some(2))
  assert_eq(a1.sample_rate, Some(48000))
  assert_eq(mkbt_audio_of(report, 1).channels, Some(6))
  assert_eq(mkbt_audio_of(report, 2).channels, Some(1))
  assert_eq(mkbt_audio_of(report, 2).sample_rate, Some(8000))
  assert_eq(mkbt_audio_of(report, 3).channels, Some(1))
}

///|
async test "mkv4 反例：Vorbis 的声道 / 采样率 / 标称码率来自 CodecPrivate 识别头；AV1 的位深与色度来自配置记录；坏的 / 截断的不采信，多轨互不串" {
  // Vorbis 轨 1：Audio 什么都没写 → 声道 6、采样率 44100、标称码率 128000 来自识别头
  let v1 = mkbt_track(
    1L,
    2L,
    b"A_VORBIS",
    mkbt_codec_private(mkbt_vorbis_xiph(mkbt_vorbis_ident(6L, 44100L, 128000L))),
  )
  // Vorbis 轨 2：识别头 magic 不对、且体被截断 → 不采信（声道按规范缺省 1、码率 None）；采样率按规范缺省 8000
  let v2 = mkbt_track(
    2L,
    2L,
    b"A_VORBIS",
    mkbt_codec_private(
      mkbt_vorbis_xiph(
        b"\x01vorbX" + mkbt_vorbis_ident(2L, 48000L, 0L)[7:].to_owned(),
      ),
    ),
  )
  // AV1 轨 3：profile 0、high_bitdepth=1、twelve=0、mono=0、4:2:0 → 10 位、Yuv420
  // 尾部 0A 0B 00 00 是序列头 OBU 头 + obu_size 11 却只剩 2 字节 → 序列头截断（av1_1 起解析 configOBUs）：
  // 固定头仍是容器声明照报；码流里的色彩 / range 不取（这条不是合法序列正例）
  let a3 = mkbt_track(
    3L,
    1L,
    b"V_AV1",
    mkbt_el(b"\xE0", mkbt_el(b"\xB0", mkbt_uint(1920))) +
    mkbt_codec_private(
      mkbt_av1_cfg(0L, 1L, 0L, 0L, 1L, 1L) + b"\x0A\x0B\x00\x00",
    ),
  )
  // AV1 轨 4：profile 2、12 位、4:2:2（profile 0 不许 12 位，见 mkv5 反例）→ 12 位、Yuv422
  let a4 = mkbt_track(
    4L,
    1L,
    b"V_AV1",
    mkbt_codec_private(mkbt_av1_cfg(2L, 1L, 1L, 0L, 1L, 0L)),
  )
  // AV1 轨 5：marker 不是 1 → 不采信
  let a5 = mkbt_track(5L, 1L, b"V_AV1", mkbt_codec_private(b"\x01\xA0\xC0\x0C"))
  // AV1 轨 6：profile 1 的 4:4:4 10 位 → 10 位、Yuv444（profile 1 位深映射同 profile 0）
  let a6 = mkbt_track(
    6L,
    1L,
    b"V_AV1",
    mkbt_codec_private(mkbt_av1_cfg(1L, 1L, 0L, 0L, 0L, 0L)),
  )
  let report = @moodiainfo.probe(
    @moodiainfo.memory_reader(mkbt_min_file(v1 + v2 + a3 + a4 + a5 + a6)),
  )
  assert_eq(report.tracks.length(), 6)
  let vor1 = mkbt_audio_of(report, 0)
  assert_eq(vor1.channels, Some(6))
  assert_eq(vor1.sample_rate, Some(44100))
  assert_eq(vor1.bitrate, Some(128000L))
  let vor2 = mkbt_audio_of(report, 1)
  assert_eq(vor2.channels, Some(1))
  assert_eq(vor2.sample_rate, Some(8000))
  assert_eq(vor2.bitrate, None)
  let av3 = mkbt_video_of(report, 0)
  assert_eq(av3.bit_depth, Some(10))
  assert_eq(av3.chroma_subsampling, Some(@moodiainfo.ChromaFormat::Yuv420))
  assert_eq(av3.width, 1920)
  let av4 = mkbt_video_of(report, 1)
  assert_eq(av4.bit_depth, Some(12))
  assert_eq(av4.chroma_subsampling, Some(@moodiainfo.ChromaFormat::Yuv422))
  let av5 = mkbt_video_of(report, 2)
  assert_true(av5.bit_depth is None)
  assert_true(av5.chroma_subsampling is None)
  let av6 = mkbt_video_of(report, 3)
  assert_eq(av6.bit_depth, Some(10))
  assert_eq(av6.chroma_subsampling, Some(@moodiainfo.ChromaFormat::Yuv444))
  let json = report.to_json_string()
  assert_true(json.contains("\"chroma_subsampling\": \"4:2:0\""))
  assert_true(json.contains("\"bit_depth\": 12"))
}

// ---------- mkv5：独立字面量反例（Vorbis Xiph 三包 / Opus 映射表 / AV1 profile 组合 / 16 字节外部章节 UID） ----------
// 字节全部按规范逐字写出，不经 mkbt_* 编码助手（避免解析器和夹具共用假设）；Opus / AV1 字面量取自
// 真实编码器产出的文件字节（W/mkv5/samples，ffmpeg 9.0.2 libopus / libsvtav1）。

///|
/// 一个 Vorbis 识别头（30 字节）：01 "vorbis" version0 声道 采样率(LE) max(LE) nominal(LE) min(LE) blocksize framing。
fn mkbt_vorbis_ident_bytes(
  channels : Byte,
  rate_le : Bytes,
  nominal_le : Bytes,
  blocksize : Byte,
) -> Bytes {
  b"\x01vorbis\x00\x00\x00\x00" +
  Bytes::makei(1, fn(_) { channels }) +
  rate_le +
  b"\x00\x00\x00\x00" +
  nominal_le +
  b"\x00\x00\x00\x00" +
  Bytes::makei(2, fn(i) { if i == 0 { blocksize } else { b'\x01' } })
}

///|
/// 300 字节、以 03 "vorbis" 开头的注释包（内容不解析，只核头标记与长度）。
fn mkbt_vorbis_comment(total : Int32) -> Bytes {
  b"\x03vorbis" + Bytes::makei(total - 7, fn(_) { b'\x00' })
}

///|
async test "mkv5 反例：Vorbis CodecPrivate 是 Matroska Xiph 三包编码——按字面量核 0x02 / 前两包长度 / 01 03 05 头、255 连续长度、截断、坏魔数、framing、标称码率符号" {
  let rate44 = b"\x44\xac\x00\x00"
  let ident_zero = mkbt_vorbis_ident_bytes(
    b'\x02', rate44, b"\x00\x00\x00\x00", b'\xb8',
  )
  assert_eq(ident_zero.length(), 30)
  // 真文件同款手写字面量（逐字节）：version0 / 2 ch / 44100 / 三个码率 0 / blocksize 0xb8 / framing 1
  assert_eq(
    ident_zero, b"\x01vorbis\x00\x00\x00\x00\x02\x44\xac\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\xb8\x01",
  )
  let comment300 = mkbt_vorbis_comment(300)
  let setup = b"\x05" + Bytes::makei(20, fn(_) { b'\x5a' })
  // 包长：ident 30 → 1e；comment 300 → 255 + 45 → ff 2d（手写）
  let lace_std = b"\x02\x1e\xff\x2d"
  let t1 = mkbt_track(
    1L,
    2L,
    b"A_VORBIS",
    mkbt_codec_private(lace_std + ident_zero + comment300 + setup),
  )
  // nominal 128000（LE 00 f4 01 00）→ 标称码率 128000
  let ident_nom = mkbt_vorbis_ident_bytes(
    b'\x02', rate44, b"\x00\xf4\x01\x00", b'\xb8',
  )
  let t2 = mkbt_track(
    2L,
    2L,
    b"A_VORBIS",
    mkbt_codec_private(lace_std + ident_nom + comment300 + setup),
  )
  // nominal 全 ff（有符号 -1）、0：都不是码率
  let ident_neg = mkbt_vorbis_ident_bytes(
    b'\x02', rate44, b"\xff\xff\xff\xff", b'\xb8',
  )
  let t3 = mkbt_track(
    3L,
    2L,
    b"A_VORBIS",
    mkbt_codec_private(lace_std + ident_neg + comment300 + setup),
  )
  // 前两包长度正好 255 / 510：lace 写法 ff 00 / ff ff 00
  let t4 = mkbt_track(
    4L,
    2L,
    b"A_VORBIS",
    mkbt_codec_private(
      b"\x02\x1e\xff\x00" + ident_zero + mkbt_vorbis_comment(255) + setup,
    ),
  )
  let t5 = mkbt_track(
    5L,
    2L,
    b"A_VORBIS",
    mkbt_codec_private(
      b"\x02\x1e\xff\xff\x00" + ident_zero + mkbt_vorbis_comment(510) + setup,
    ),
  )
  // 长度声明超过实际（comment 声明 300 只有 100 字节就结束）→ 不采信
  let t6 = mkbt_track(
    6L,
    2L,
    b"A_VORBIS",
    mkbt_codec_private(lace_std + ident_zero + mkbt_vorbis_comment(100)),
  )
  // 识别头第一字节写成 02、魔数错、framing 字节 0、blocksize 低半字节 5：都不采信
  // （b7 01 是合法块长 2048/128 + framing 1，不能拿它当 framing 0 的反例）
  let t7 = mkbt_track(
    7L,
    2L,
    b"A_VORBIS",
    mkbt_codec_private(
      lace_std +
      b"\x02vorbis\x00\x00\x00\x00\x02\x44\xac\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\xb8\x01" +
      comment300 +
      setup,
    ),
  )
  let t8 = mkbt_track(
    8L,
    2L,
    b"A_VORBIS",
    mkbt_codec_private(
      lace_std +
      b"\x01vorbXs\x00\x00\x00\x00\x02\x44\xac\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\xb8\x01" +
      comment300 +
      setup,
    ),
  )
  let t9 = mkbt_track(
    9L,
    2L,
    b"A_VORBIS",
    mkbt_codec_private(
      lace_std +
      b"\x01vorbis\x00\x00\x00\x00\x02\x44\xac\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\xb8\x00" +
      comment300 +
      setup,
    ),
  )
  let t10 = mkbt_track(
    10L,
    2L,
    b"A_VORBIS",
    mkbt_codec_private(
      lace_std +
      b"\x01vorbis\x00\x00\x00\x00\x02\x44\xac\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x58\x01" +
      comment300 +
      setup,
    ),
  )
  // 第二包头不是 03 / 第三包头不是 05：不采信
  let t11 = mkbt_track(
    11L,
    2L,
    b"A_VORBIS",
    mkbt_codec_private(
      lace_std +
      ident_zero +
      b"\x01vorbis" +
      Bytes::makei(293, fn(_) { b'\x00' }) +
      setup,
    ),
  )
  let t12 = mkbt_track(
    12L,
    2L,
    b"A_VORBIS",
    mkbt_codec_private(
      lace_std +
      ident_zero +
      comment300 +
      b"\x01" +
      Bytes::makei(20, fn(_) { b'\x5a' }),
    ),
  )
  // 旧夹具那种「裸识别头」（第一个字节不是 02 的 Xiph 封装）：不采信
  let t13 = mkbt_track(13L, 2L, b"A_VORBIS", mkbt_codec_private(ident_zero))
  // 版本号不是 0：不采信
  let t14 = mkbt_track(
    14L,
    2L,
    b"A_VORBIS",
    mkbt_codec_private(
      lace_std +
      b"\x01vorbis\x00\x00\x00\x01\x02\x44\xac\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\xb8\x01" +
      comment300 +
      setup,
    ),
  )
  let report = @moodiainfo.probe(
    @moodiainfo.memory_reader(
      mkbt_min_file(
        t1 + t2 + t3 + t4 + t5 + t6 + t7 + t8 + t9 + t10 + t11 + t12 + t13 + t14,
      ),
    ),
  )
  assert_eq(report.tracks.length(), 14)
  let a1 = mkbt_audio_of(report, 0)
  assert_eq(a1.channels, Some(2))
  assert_eq(a1.sample_rate, Some(44100))
  assert_eq(a1.bitrate, None)
  assert_eq(mkbt_audio_of(report, 1).bitrate, Some(128000L))
  let a3 = mkbt_audio_of(report, 2)
  assert_eq(a3.channels, Some(2))
  assert_eq(a3.bitrate, None)
  assert_eq(mkbt_audio_of(report, 3).channels, Some(2))
  assert_eq(mkbt_audio_of(report, 4).channels, Some(2))
  for i = 5; i <= 13; i = i + 1 {
    let bad = mkbt_audio_of(report, i)
    assert_eq(bad.channels, Some(1))
    assert_eq(bad.sample_rate, Some(8000))
    assert_eq(bad.bitrate, None)
  }
}

///|
async test "mkv5 反例：Opus 映射表——family 0 只许 1/2 声道，非零 family 的映射表必须完整且索引合法；原始输入率不当播放率（字面量取自 libopus 真文件）" {
  // 真文件 opus_stereo.webm 的 OpusHead（19 字节）：version 1 / 2 ch / pre-skip 312 / 输入率 48000 / 增益 0 / family 0
  let stereo19 = b"OpusHead\x01\x02\x38\x01\x80\xbb\x00\x00\x00\x00\x00"
  assert_eq(stereo19.length(), 19)
  // 真文件 opus_51.webm 的 OpusHead（27 字节 = 19 + stream 1 + coupled 1 + mapping 6）：6 ch / family 1 /
  // stream 4 / coupled 2 / mapping 0 4 1 2 3 5
  let six25 = b"OpusHead\x01\x06\x38\x01\x80\xbb\x00\x00\x00\x00\x01\x04\x02\x00\x04\x01\x02\x03\x05"
  assert_eq(six25.length(), 27)
  // family 0 却写 6 声道：不采信
  let f0_6 = b"OpusHead\x01\x06\x38\x01\x80\xbb\x00\x00\x00\x00\x00"
  // 映射表截断（只有 5 个映射字节）、stream 数不对（5）、映射索引越界（6）、coupled 大于 stream、family 255：都不采信
  let map_cut = b"OpusHead\x01\x06\x38\x01\x80\xbb\x00\x00\x00\x00\x01\x04\x02\x00\x04\x01\x02\x03"
  let map_stream = b"OpusHead\x01\x06\x38\x01\x80\xbb\x00\x00\x00\x00\x01\x05\x02\x00\x04\x01\x02\x03\x05"
  let map_index = b"OpusHead\x01\x06\x38\x01\x80\xbb\x00\x00\x00\x00\x01\x04\x02\x00\x04\x01\x02\x03\x06"
  let map_coupled = b"OpusHead\x01\x06\x38\x01\x80\xbb\x00\x00\x00\x00\x01\x02\x03\x00\x04\x01\x02\x03\x05"
  let fam255 = b"OpusHead\x01\x04\x38\x01\x80\xbb\x00\x00\x00\x00\xff\x02\x02\x00\x02\x01\x03"
  // 四声道 family 1：stream 2 / coupled 2 / mapping 0 2 1 3 → 采信
  let quad = b"OpusHead\x01\x04\x38\x01\x80\xbb\x00\x00\x00\x00\x01\x02\x02\x00\x02\x01\x03"
  // version 0 / 声道 0：不采信
  let ver0 = b"OpusHead\x00\x02\x38\x01\x80\xbb\x00\x00\x00\x00\x00"
  let ch0 = b"OpusHead\x01\x00\x38\x01\x80\xbb\x00\x00\x00\x00\x00"
  // 输入率 16000（80 3e 00 00）：轨写了 48000 → 报 48000；轨没写 → 规范缺省 8000，不是 16000
  let in16k = b"OpusHead\x01\x02\x38\x01\x80\x3e\x00\x00\x00\x00\x00"
  let tracks = mkbt_track(1L, 2L, b"A_OPUS", mkbt_codec_private(stereo19)) +
    mkbt_track(2L, 2L, b"A_OPUS", mkbt_codec_private(six25)) +
    mkbt_track(3L, 2L, b"A_OPUS", mkbt_codec_private(f0_6)) +
    mkbt_track(4L, 2L, b"A_OPUS", mkbt_codec_private(map_cut)) +
    mkbt_track(5L, 2L, b"A_OPUS", mkbt_codec_private(map_stream)) +
    mkbt_track(6L, 2L, b"A_OPUS", mkbt_codec_private(map_index)) +
    mkbt_track(7L, 2L, b"A_OPUS", mkbt_codec_private(map_coupled)) +
    mkbt_track(8L, 2L, b"A_OPUS", mkbt_codec_private(fam255)) +
    mkbt_track(9L, 2L, b"A_OPUS", mkbt_codec_private(quad)) +
    mkbt_track(10L, 2L, b"A_OPUS", mkbt_codec_private(ver0)) +
    mkbt_track(11L, 2L, b"A_OPUS", mkbt_codec_private(ch0)) +
    mkbt_track(
      12L,
      2L,
      b"A_OPUS",
      mkbt_audio_el(sampling=Some(48000.0)) + mkbt_codec_private(in16k),
    ) +
    mkbt_track(13L, 2L, b"A_OPUS", mkbt_codec_private(in16k))
  let report = @moodiainfo.probe(
    @moodiainfo.memory_reader(mkbt_min_file(tracks)),
  )
  assert_eq(report.tracks.length(), 13)
  assert_eq(mkbt_audio_of(report, 0).channels, Some(2))
  assert_eq(mkbt_audio_of(report, 1).channels, Some(6))
  for i = 2; i <= 7; i = i + 1 {
    let bad = mkbt_audio_of(report, i)
    assert_eq(bad.channels, Some(1))
    assert_eq(bad.sample_rate, Some(8000))
  }
  assert_eq(mkbt_audio_of(report, 8).channels, Some(4))
  assert_eq(mkbt_audio_of(report, 9).channels, Some(1))
  assert_eq(mkbt_audio_of(report, 10).channels, Some(1))
  assert_eq(mkbt_audio_of(report, 11).sample_rate, Some(48000))
  assert_eq(mkbt_audio_of(report, 12).channels, Some(2))
  assert_eq(mkbt_audio_of(report, 12).sample_rate, Some(8000))
}

///|
async test "mkv5 反例：AV1 配置记录按字面量核 marker/版本/profile 与位深/色度组合——profile 0 的 twelve_bit 不是 12 位正例、profile 2 才有 4:2:2/12 位、保留 profile 不猜位深" {
  // 真文件 av1_8bit.webm / av1_10bit.mkv 的 CodecPrivate 前 4 字节
  let av1_8 = b"\x81\x00\x0c\x00"
  let av1_10 = b"\x81\x00\x4c\x00"
  // profile 1（byte1 高 3 位 001）4:4:4 10 位；profile 2（010）4:2:2 10 / 12 位（ss_x=1 ss_y=0 → byte2 = 0x48 / 0x68）；
  // profile 2 写成 4:2:0 → 不采信
  let p1_444_10 = b"\x81\x20\x40\x00"
  let p2_422_10 = b"\x81\x40\x48\x00"
  let p2_422_12 = b"\x81\x40\x68\x00"
  let p2_420 = b"\x81\x40\x0c\x00"
  // profile 0 的 twelve_bit=1：非法，不猜成 12 位（上一版当成 12 位正例）
  let p0_twelve = b"\x81\x00\x2c\x00"
  // profile 0 单色 8 位；profile 0 写 4:4:4 → 不采信；保留 profile 7 的 4:2:0：色度照报、位深不猜
  let p0_mono = b"\x81\x00\x1c\x00"
  let p0_444 = b"\x81\x00\x00\x00"
  let p7_420 = b"\x81\xe0\x0c\x00"
  // marker 0 / version 0 / 截断 3 字节 / 空：不采信
  let bad_marker = b"\x01\x00\x0c\x00"
  let bad_version = b"\x80\x00\x0c\x00"
  let cut3 = b"\x81\x00\x0c"
  let empty = b""
  let tracks = mkbt_track(
      1L,
      1L,
      b"V_AV1",
      mkbt_codec_private(av1_8 + b"\x0a\x0b\x02\x00"),
    ) +
    mkbt_track(
      2L,
      1L,
      b"V_AV1",
      mkbt_codec_private(av1_10 + b"\x0a\x0b\x02\x00"),
    ) +
    mkbt_track(3L, 1L, b"V_AV1", mkbt_codec_private(p1_444_10)) +
    mkbt_track(4L, 1L, b"V_AV1", mkbt_codec_private(p2_422_10)) +
    mkbt_track(5L, 1L, b"V_AV1", mkbt_codec_private(p2_422_12)) +
    mkbt_track(6L, 1L, b"V_AV1", mkbt_codec_private(p2_420)) +
    mkbt_track(7L, 1L, b"V_AV1", mkbt_codec_private(p0_twelve)) +
    mkbt_track(8L, 1L, b"V_AV1", mkbt_codec_private(p0_mono)) +
    mkbt_track(9L, 1L, b"V_AV1", mkbt_codec_private(p0_444)) +
    mkbt_track(10L, 1L, b"V_AV1", mkbt_codec_private(p7_420)) +
    mkbt_track(11L, 1L, b"V_AV1", mkbt_codec_private(bad_marker)) +
    mkbt_track(12L, 1L, b"V_AV1", mkbt_codec_private(bad_version)) +
    mkbt_track(13L, 1L, b"V_AV1", mkbt_codec_private(cut3)) +
    mkbt_track(14L, 1L, b"V_AV1", mkbt_codec_private(empty)) +
    // 轨元素 Video > Colour > BitsPerChannel（0x55B2）=16 与配置记录冲突 → 轨元素优先
    mkbt_track(
      15L,
      1L,
      b"V_AV1",
      mkbt_el(
        b"\xE0",
        mkbt_el(b"\x55\xB0", mkbt_el(b"\x55\xB2", mkbt_uint(16L))),
      ) +
      mkbt_codec_private(av1_10),
    )
  let report = @moodiainfo.probe(
    @moodiainfo.memory_reader(mkbt_min_file(tracks)),
  )
  assert_eq(report.tracks.length(), 15)
  let v1 = mkbt_video_of(report, 0)
  assert_eq(v1.bit_depth, Some(8))
  assert_eq(v1.chroma_subsampling, Some(@moodiainfo.ChromaFormat::Yuv420))
  let v2 = mkbt_video_of(report, 1)
  assert_eq(v2.bit_depth, Some(10))
  assert_eq(v2.chroma_subsampling, Some(@moodiainfo.ChromaFormat::Yuv420))
  let v3 = mkbt_video_of(report, 2)
  assert_eq(v3.bit_depth, Some(10))
  assert_eq(v3.chroma_subsampling, Some(@moodiainfo.ChromaFormat::Yuv444))
  let v4 = mkbt_video_of(report, 3)
  assert_eq(v4.bit_depth, Some(10))
  assert_eq(v4.chroma_subsampling, Some(@moodiainfo.ChromaFormat::Yuv422))
  let v5 = mkbt_video_of(report, 4)
  assert_eq(v5.bit_depth, Some(12))
  assert_eq(v5.chroma_subsampling, Some(@moodiainfo.ChromaFormat::Yuv422))
  // 应当不采信的：i=5 profile 2 写 4:2:0、6 profile 0 twelve_bit=1、8 profile 0 写 4:2:2、9 保留 profile 7
  // （mkv6 起整条不采信，不凭无效配置报色度）、10 marker 0、11 version 0、12 截断、13 空（7 单色另有断言）
  for i in [5, 6, 8, 9, 10, 11, 12, 13] {
    let bad = mkbt_video_of(report, i)
    assert_true(bad.bit_depth is None)
    assert_true(bad.chroma_subsampling is None)
  }
  let v8 = mkbt_video_of(report, 7)
  assert_eq(v8.bit_depth, Some(8))
  assert_eq(v8.chroma_subsampling, Some(@moodiainfo.ChromaFormat::Monochrome))
  let v15 = mkbt_video_of(report, 14)
  assert_eq(v15.bit_depth, Some(16))
}

///|
async test "mkv5 反例：ChapterSegmentUID 是 16 字节 UID——等于本段 SegmentUID / 全 0 才算本段；不等、截断、短整数、本段 UID 未知时非 0 都按外部；子章随父" {
  let own_uid = b"\x01\x23\x45\x67\x89\xab\xcd\xef\xfe\xdc\xba\x98\x76\x54\x32\x10"
  let other_uid = b"\xff\xee\xdd\xcc\xbb\xaa\x99\x88\x77\x66\x55\x44\x33\x22\x11\x00"
  let zero16 = Bytes::makei(16, fn(_) { b'\x00' })
  let uid = fn(u : Bytes) -> Bytes { mkbt_el(b"\x6E\x67", u) }
  let chapters = mkbt_chapters(
    mkbt_el(
      b"\x45\xB9",
      mkbt_chapter(1000000000L, title=b"same-as-own", raw=uid(own_uid)) +
      mkbt_chapter(
        2000000000L,
        title=b"other-seg",
        raw=uid(other_uid) + mkbt_chapter(2500000000L, title=b"other-child"),
      ) +
      mkbt_chapter(3000000000L, title=b"zero", raw=uid(zero16)) +
      mkbt_chapter(
        4000000000L,
        title=b"cut15",
        raw=uid(other_uid[:15].to_owned()),
      ) +
      mkbt_chapter(5000000000L, title=b"short-int", raw=uid(mkbt_uint(777L))) +
      mkbt_chapter(6000000000L, title=b"no-uid") +
      mkbt_chapter(
        7000000000L,
        title=b"same-with-child",
        raw=uid(own_uid) + mkbt_chapter(7500000000L, title=b"own-child"),
      ),
    ),
  )
  let report = @moodiainfo.probe(
    @moodiainfo.memory_reader(
      mkbt_min_file(
        mkbt_track(1L, 1L, b"V_VP9", b""),
        chapters~,
        info_extra=mkbt_el(b"\x73\xA4", own_uid),
      ),
    ),
  )
  assert_eq(mkbt_titles(report), [
    Some("same-as-own"),
    Some("zero"),
    Some("no-uid"),
    Some("same-with-child"),
    Some("own-child"),
  ])
  // 本段 SegmentUID 没写：非 0 的 ChapterSegmentUID 一律按外部（归属证明不了）
  let report2 = @moodiainfo.probe(
    @moodiainfo.memory_reader(
      mkbt_min_file(mkbt_track(1L, 1L, b"V_VP9", b""), chapters~),
    ),
  )
  assert_eq(mkbt_titles(report2), [Some("zero"), Some("no-uid")])
  // 本段 SegmentUID 自己被截断（15 字节）：当没写
  let report3 = @moodiainfo.probe(
    @moodiainfo.memory_reader(
      mkbt_min_file(
        mkbt_track(1L, 1L, b"V_VP9", b""),
        chapters~,
        info_extra=mkbt_el(b"\x73\xA4", own_uid[:15].to_owned()),
      ),
    ),
  )
  assert_eq(mkbt_titles(report3), [Some("zero"), Some("no-uid")])
}

// ---------- mkv6：Colour > Range 语义 / BitsPerChannel 规范路径（Video > Colour > BitsPerChannel）/ AV1 保留 profile ----------

///|
/// Video 体：PixelWidth/Height + 给定的 Colour 片段（`colour` 已含 55B0 头）。
fn mkbt_video_colour(colour : Bytes) -> Bytes {
  mkbt_el(
    b"\xE0",
    mkbt_el(b"\xB0", mkbt_uint(64)) + mkbt_el(b"\xBA", mkbt_uint(64)) + colour,
  )
}

///|
async test "mkv6 反例：Colour > Range 的 0=未知 / 1=有限 / 2=全 / 3=由其他信息决定；真文件字节是 55 B9 81 01（Limited），上一版报成 full_range=true" {
  // 真文件字节（W/mkv5/samples 四个视频轨相同）：55 B0 84 | 55 B9 81 01 → Range=1
  let real = b"\x55\xB0\x84\x55\xB9\x81\x01"
  let r0 = mkbt_el(b"\x55\xB0", mkbt_el(b"\x55\xB9", mkbt_uint(0L)))
  let r2 = mkbt_el(b"\x55\xB0", mkbt_el(b"\x55\xB9", mkbt_uint(2L)))
  let r3 = mkbt_el(b"\x55\xB0", mkbt_el(b"\x55\xB9", mkbt_uint(3L)))
  let r255 = mkbt_el(b"\x55\xB0", mkbt_el(b"\x55\xB9", mkbt_uint(255L)))
  // 声明 1 字节却没体（截断）
  let rcut = b"\x55\xB0\x83\x55\xB9\x81"
  let none = b""
  let tracks = mkbt_track(1L, 1L, b"V_VP9", mkbt_video_colour(real)) +
    mkbt_track(2L, 1L, b"V_VP9", mkbt_video_colour(r0)) +
    mkbt_track(3L, 1L, b"V_VP9", mkbt_video_colour(r2)) +
    mkbt_track(4L, 1L, b"V_VP9", mkbt_video_colour(r3)) +
    mkbt_track(5L, 1L, b"V_VP9", mkbt_video_colour(r255)) +
    mkbt_track(6L, 1L, b"V_VP9", mkbt_video_colour(rcut)) +
    mkbt_track(7L, 1L, b"V_VP9", mkbt_video_colour(none))
  let report = @moodiainfo.probe(
    @moodiainfo.memory_reader(mkbt_min_file(tracks)),
  )
  assert_eq(report.tracks.length(), 7)
  let v1 = mkbt_video_of(report, 0)
  assert_eq(v1.color.map(fn(c) -> Bool? { c.full_range }), Some(Some(false)))
  // 0 / 3 / 255 / 截断：证实不了范围——要么 color 整个为 null，要么 full_range 为 null
  for i in [1, 3, 4, 5] {
    let v = mkbt_video_of(report, i)
    assert_true(
      v.color is None ||
      v.color.map(fn(c) -> Bool? { c.full_range }) == Some(None),
    )
  }
  assert_eq(
    mkbt_video_of(report, 2).color.map(fn(c) -> Bool? { c.full_range }),
    Some(Some(true)),
  )
  assert_true(mkbt_video_of(report, 6).color is None)
  let json = report.to_json_string()
  assert_true(json.contains("\"full_range\": false"))
  assert_true(json.contains("\"full_range\": true"))
  // 证实不了范围的轨整个 color 是 null（不是塞一个 full_range: null 进去）
  assert_true(json.contains("\"color\": null"))
}

///|
async test "mkv6 反例：BitsPerChannel（55B2）的规范路径是 Video > Colour > BitsPerChannel——写在 Colour 下才读，直接挂 Video 下不读，截断不采信；CodecPrivate 回退保留" {
  let under_colour = mkbt_el(b"\x55\xB0", mkbt_el(b"\x55\xB2", mkbt_uint(10L)))
  let under_video = mkbt_el(b"\x55\xB2", mkbt_uint(10L))
  // Colour 体里 BitsPerChannel 头在、体被截断（Colour 只含 55 B2 81 三字节）
  let cut = b"\x55\xB0\x83\x55\xB2\x81"
  let av1_10 = mkbt_codec_private(b"\x81\x00\x4c\x00")
  let tracks = mkbt_track(1L, 1L, b"V_VP9", mkbt_video_colour(under_colour)) +
    mkbt_track(2L, 1L, b"V_VP9", mkbt_video_colour(under_video)) +
    mkbt_track(3L, 1L, b"V_VP9", mkbt_video_colour(cut)) +
    // 回退：Colour 没写位数 → 用 AV1 配置记录的 10 位
    mkbt_track(
      4L,
      1L,
      b"V_AV1",
      mkbt_video_colour(under_colour[:0].to_owned()) + av1_10,
    ) +
    // 冲突：Colour 写 12、AV1 配置记录写 10 → 轨元素优先
    mkbt_track(
      5L,
      1L,
      b"V_AV1",
      mkbt_video_colour(
        mkbt_el(b"\x55\xB0", mkbt_el(b"\x55\xB2", mkbt_uint(12L))),
      ) +
      av1_10,
    ) +
    // 0 非法
    mkbt_track(
      6L,
      1L,
      b"V_VP9",
      mkbt_video_colour(
        mkbt_el(b"\x55\xB0", mkbt_el(b"\x55\xB2", mkbt_uint(0L))),
      ),
    )
  let report = @moodiainfo.probe(
    @moodiainfo.memory_reader(mkbt_min_file(tracks)),
  )
  assert_eq(report.tracks.length(), 6)
  assert_eq(mkbt_video_of(report, 0).bit_depth, Some(10))
  assert_true(mkbt_video_of(report, 1).bit_depth is None)
  assert_true(mkbt_video_of(report, 2).bit_depth is None)
  assert_eq(mkbt_video_of(report, 3).bit_depth, Some(10))
  assert_eq(mkbt_video_of(report, 4).bit_depth, Some(12))
  assert_true(mkbt_video_of(report, 5).bit_depth is None)
}

///|
async test "mkv6 反例：AV1 保留 profile（≥3）不凭无效配置报色度；chroma_sample_position 保留值 3 不采信；合法组合照报" {
  let p7_420 = b"\x81\xe0\x0c\x00"
  // chroma_sample_position 是 byte2 的低 2 位：保留值 3 → 0x0c | 0x03 = 0x0f
  let pos3 = b"\x81\x00\x0f\x00"
  let mono8 = b"\x81\x00\x1c\x00"
  let ten420 = b"\x81\x00\x4c\x00"
  // profile 2 写单色（av1_1 起按规范：profile 2 支持单色 → 8 位、Monochrome；旧版「只许 4:2:2」改正）
  let p2_mono = b"\x81\x40\x1c\x00"
  let tracks = mkbt_track(1L, 1L, b"V_AV1", mkbt_codec_private(p7_420)) +
    mkbt_track(2L, 1L, b"V_AV1", mkbt_codec_private(pos3)) +
    mkbt_track(3L, 1L, b"V_AV1", mkbt_codec_private(mono8)) +
    mkbt_track(4L, 1L, b"V_AV1", mkbt_codec_private(ten420)) +
    mkbt_track(5L, 1L, b"V_AV1", mkbt_codec_private(p2_mono))
  let report = @moodiainfo.probe(
    @moodiainfo.memory_reader(mkbt_min_file(tracks)),
  )
  for i in [0, 1] {
    let v = mkbt_video_of(report, i)
    assert_true(v.bit_depth is None)
    assert_true(v.chroma_subsampling is None)
  }
  let v3 = mkbt_video_of(report, 2)
  assert_eq(v3.bit_depth, Some(8))
  assert_eq(v3.chroma_subsampling, Some(@moodiainfo.ChromaFormat::Monochrome))
  let v4 = mkbt_video_of(report, 3)
  assert_eq(v4.bit_depth, Some(10))
  assert_eq(v4.chroma_subsampling, Some(@moodiainfo.ChromaFormat::Yuv420))
  // profile 2 单色：av1_1 按规范 seq_profile 表采信（旧版 None）
  let v5 = mkbt_video_of(report, 4)
  assert_eq(v5.bit_depth, Some(8))
  assert_eq(v5.chroma_subsampling, Some(@moodiainfo.ChromaFormat::Monochrome))
}

///|
/// hevc2：`mkbt_size` 只能生成合法的最短 EBML 尺寸——全 1 是「未知尺寸」，127 / 16383 / 2097151 这三个刚好全 1 的值必须升一档宽；
/// 1 字节只到 63 是项目既有保守口径（64 → 40 40 非最短但合法，保留）。极大值只核编码字节，不分配大体。首败 hevc2/logs/01。
test "hevc2 mkbt_size：63 bf；64 40 40；126 40 7e；127 40 7f；16382 7f fe；16383 20 3f ff；2097150 3f ff fe；2097151 10 1f ff ff" {
  assert_eq(mkbt_size(0L), b"\x80")
  assert_eq(mkbt_size(63L), b"\xBF")
  assert_eq(mkbt_size(64L), b"\x40\x40")
  assert_eq(mkbt_size(126L), b"\x40\x7E")
  assert_eq(mkbt_size(127L), b"\x40\x7F")
  assert_eq(mkbt_size(16382L), b"\x7F\xFE")
  assert_eq(mkbt_size(16383L), b"\x20\x3F\xFF")
  assert_eq(mkbt_size(16384L), b"\x20\x40\x00")
  assert_eq(mkbt_size(2097150L), b"\x3F\xFF\xFE")
  assert_eq(mkbt_size(2097151L), b"\x10\x1F\xFF\xFF")
  assert_eq(mkbt_size(2097152L), b"\x10\x20\x00\x00")
  // 268435454 = 2^28 − 2：4 字节首字节 = marker 0x10 + 4 位数据 0x0F → 1f（首版我把 w=4 的 marker 写成 0x08，logs/06 首败改正）
  assert_eq(mkbt_size(268435454L), b"\x1F\xFF\xFF\xFE")
  assert_eq(mkbt_size(268435455L), b"\x08\x0F\xFF\xFF\xFF")
}

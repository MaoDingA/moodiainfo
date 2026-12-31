///|
/// vp9_2：V_VP9 的 CodecPrivate **布局未验证**——WebM 容器指南页（https://www.webmproject.org/docs/container/ 的
///「VP9 Codec Feature Metadata」节）三次读不到；Matroska 官方 codec_specs 只说「CodecPrivate 含一个 VP9 特征列表，布局见 WebM 指南，
/// 且与 VPCodecConfigurationRecord 不同」（验证记录/10、11）；三份 ffmpeg 真样本又都没有私有头（验证记录/20）。
/// 所以正式候选**不带任何 VP9 私有头解析**：不管 CodecPrivate 长什么样，位深与色度一律留空（不从 profile 推、不猜），
/// 容器显式字段（PixelWidth/Height、Colour > BitsPerChannel、Range）照报。
/// vp9_1 的旧实现把 `00 0a 80 00` 报成 8 位 4:2:0——那是夹具与实现同一个猜法；本文件先对着旧实现跑红（logs/01），再在干净底上跑绿。
/// 下面字节按「特征 ID / 长度 / 值」的猜法手排（01 profile / 02 level / 03 bitDepth / 04 chroma / 05 fullRange）和旧 4 字节猜法各列一组，
/// **只是反例语料，不是规范**。合成单测，不计覆盖率。

///|
fn mkbt_vp9_track2(
  n : Int64,
  cps~ : Array[Bytes] = [],
  wh~ : (Int64, Int64)? = None,
  bpc~ : Int64? = None,
) -> Bytes {
  let mut video = b""
  match wh {
    Some((w, h)) =>
      video = video +
        mkbt_el(b"\xB0", mkbt_uint(w)) +
        mkbt_el(b"\xBA", mkbt_uint(h))
    None => ()
  }
  match bpc {
    Some(b) =>
      video = video + mkbt_el(b"\x55\xB0", mkbt_el(b"\x55\xB2", mkbt_uint(b)))
    None => ()
  }
  let mut children = mkbt_el(b"\xE0", video)
  for c in cps {
    children = children + mkbt_codec_private(c)
  }
  mkbt_track(n, 1L, b"V_VP9", children)
}

///|
/// 所有反例语料：旧 4 字节猜法 + 特征列表猜法（乱序 / 缺项 / 重复冲突双序 / 同值重复 / 未知 ID / 长度错 / 截断 / 不同 profile）。
fn mkbt_vp9_corpus() -> Array[Bytes] {
  [
    // 旧 4 字节猜法（vp9_1 误报过的四种）
    mkt_bytes("000a8000"),
    mkt_bytes("020aa300"),
    mkt_bytes("010ac200"),
    mkt_bytes("000a8100"),
    // 特征列表猜法：单项
    mkt_bytes("010100"), // profile 0
    mkt_bytes("010103"), // profile 3
    mkt_bytes("02010a"), // level 10
    mkt_bytes("030108"), // bitDepth 8
    mkt_bytes("03010a"), // bitDepth 10
    mkt_bytes("040101"), // chroma 1
    mkt_bytes("040103"), // chroma 3
    mkt_bytes("050101"), // full range
    // 全套、乱序
    mkt_bytes("01010202010a03010a040103"),
    mkt_bytes("04010303010a02010a010102"),
    // 缺项（只有位深 / 只有色度）
    mkt_bytes("03010a"),
    mkt_bytes("040103"),
    // 重复冲突双序、同值重复
    mkt_bytes("03010803010a"),
    mkt_bytes("03010a030108"),
    mkt_bytes("040101040103"),
    mkt_bytes("040103040101"),
    mkt_bytes("030108030108"),
    // 未知 ID 前后夹着已知项
    mkt_bytes("7f0101030108"),
    mkt_bytes("0301087f0101"),
    mkt_bytes("ff02aabb040103"),
    // 长度错 / 截断
    mkt_bytes("03020800"),
    mkt_bytes("0300"),
    mkt_bytes("0301"),
    mkt_bytes("04"),
    mkt_bytes("00"),
    mkt_bytes("0101010101"),
    // 空
    b"",
  ]
}

///|
async test "vp9_2：V_VP9 CodecPrivate 布局未验证——旧 4 字节猜法与特征列表猜法（乱序/缺项/重复双序/同值/未知ID/长度错/截断）一律不报位深与色度" {
  let corpus = mkbt_vp9_corpus()
  let mut tracks = b""
  let mut n = 1L
  for c in corpus {
    tracks = tracks + mkbt_vp9_track2(n, cps=[c])
    n = n + 1L
  }
  let report = @moodiainfo.probe(
    @moodiainfo.memory_reader(mkbt_min_file(tracks)),
  )
  assert_eq(report.tracks.length(), corpus.length())
  for i in 0..<corpus.length() {
    let v = mkbt_video_of(report, i)
    assert_eq(
      (v.bit_depth, v.chroma_subsampling, v.codec),
      (None, None, Some("vp9")),
    )
    assert_true(v.color is None)
  }
  let json = report.to_json_string()
  // JSON 里键总在（值 null）：核的是没有任何数字位深、没有 4:2:x 色度串（首版我写成「不含 "bit_depth" 键」，logs/02 首败改正）
  assert_eq(json.contains("\"bit_depth\": null"), true)
  assert_eq(
    json.contains("\"bit_depth\": 8") ||
    json.contains("\"bit_depth\": 10") ||
    json.contains("\"bit_depth\": 12"),
    false,
  )
  assert_eq(json.contains("\"chroma_subsampling\": \"4"), false)
}

///|
async test "vp9_2：容器显式字段照报且优先——PixelWidth/Height、Colour > BitsPerChannel 10、Range 1；重复 CodecPrivate 双序都不解释；多轨隔离" {
  let report = @moodiainfo.probe(
    @moodiainfo.memory_reader(
      mkbt_min_file(
        mkbt_vp9_track2(
          1L,
          cps=[mkt_bytes("000a8000")],
          wh=Some((100L, 50L)),
          bpc=Some(10L),
        ) +
        mkbt_track(
          2L,
          1L,
          b"V_VP9",
          mkbt_el(
            b"\xE0",
            mkbt_el(b"\x55\xB0", mkbt_el(b"\x55\xB9", mkbt_uint(1L))),
          ) +
          mkbt_codec_private(mkt_bytes("030108")) +
          mkbt_codec_private(mkt_bytes("03010a")),
        ) +
        mkbt_track(
          3L,
          1L,
          b"V_VP9",
          mkbt_el(b"\xE0", b"") +
          mkbt_codec_private(mkt_bytes("03010a")) +
          mkbt_codec_private(mkt_bytes("030108")),
        ) +
        mkbt_vp9_track2(
          4L,
          cps=[mkt_bytes("03010a040103")],
          wh=Some((64L, 64L)),
        ),
      ),
    ),
  )
  assert_eq(report.tracks.length(), 4)
  let v1 = mkbt_video_of(report, 0)
  assert_eq((v1.width, v1.height, v1.bit_depth), (100, 50, Some(10))) // 位深来自容器 BitsPerChannel
  assert_eq(v1.chroma_subsampling, None)
  let v2 = mkbt_video_of(report, 1)
  assert_eq((v2.bit_depth, v2.chroma_subsampling), (None, None))
  assert_eq(v2.color is Some(_), true) // Range 来自容器
  let v3 = mkbt_video_of(report, 2)
  assert_eq((v3.bit_depth, v3.chroma_subsampling), (None, None))
  let v4 = mkbt_video_of(report, 3)
  assert_eq(
    (v4.width, v4.height, v4.bit_depth, v4.chroma_subsampling),
    (64, 64, None, None),
  )
}

///|
/// 真样本形状（ffmpeg 的 V_VP9 轨没有 CodecPrivate）：留空；短读替身 20 字节不报轨；I/O 错误第 3 次读取抛出。
async test "vp9_2：无私有头留空；短读 / I/O" {
  let shaped = mkbt_track(
    1L,
    1L,
    b"V_VP9",
    mkbt_el(
      b"\xE0",
      mkbt_el(b"\xB0", mkbt_uint(64L)) +
      mkbt_el(b"\xBA", mkbt_uint(64L)) +
      mkbt_el(b"\x9A", mkbt_uint(2L)) +
      mkbt_el(b"\x55\xB0", mkbt_el(b"\x55\xB9", mkbt_uint(1L))),
    ),
  )
  let data = mkbt_min_file(shaped)
  let report = @moodiainfo.probe(@moodiainfo.memory_reader(data))
  let v = mkbt_video_of(report, 0)
  assert_eq(
    (v.width, v.height, v.bit_depth, v.chroma_subsampling, v.interlaced),
    (64, 64, None, None, Some(false)),
  )
  let short = @moodiainfo.probe(vr_short(data, 20))
  assert_eq(short.tracks.length(), 0)
  let vr = vr_fail(data, 3)
  try @moodiainfo.probe(vr) catch {
    @moodiainfo.ReaderError::Io(source~) =>
      inspect(source, content="virtual read failure")
    _ => fail("应抛 Io")
  } noraise {
    _ => fail("应抛 ReaderError")
  }
}

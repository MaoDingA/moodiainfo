///|
// mxf_cdci1 黑盒：CDCI（28h）与 MPEG Video（51h）描述符的 Component Depth（33.01，UInt32）→ 视频轨位深，
// Horizontal / Vertical Subsampling（33.02 / 33.08，UInt32）→ 色度采样。夹具 = mxf_op1a_file_test 的真实头字节（只读复用），
// 期望按 ST 377-1:2019：F.4 表（行 8795 / 8803 / 8808：33.01 UL …01.01.01.02.04.01.05.03.0A、33.02 …01.01.01.01.04.01.05.01.05、
// 33.08 Vertical …01.01.01.02.04.01.05.01.10；33.03 Color Siting …0501.06 是 UInt8、不是垂直因子）、G.2.26（253/254/255 = 浮点特殊值）、
// G.2.27 表（4:4:4 1×1 / 4:2:2 2×1 / 4:2:0 2×2 / 4:1:1 4×1）、G.2.28（垂直缺省 = 1，只在确系省略时可证）。
// 样本 51h 集合原字节：tag 3301 = 8（4 字节）、3302 = 2（4 字节）、3308 = 2（4 字节）→ 8 位、4:2:0；3303 = FF（1 字节，Color Siting 未知）。
// Groups Register（ST 2123:2025-03）CDCIDescriptor 的 Records 与上述三条 UL 逐字节同。音频 3D.01 量化不受影响。

///|
/// 真实头文件 + 原字节补丁（文件绝对偏移）。
fn ofb_patched(patches : Array[(Int32, Byte)]) -> Bytes {
  let f = ofb_file()
  let arr : Array[Byte] = Array::make(f.length(), b'\x00')
  for i in 0..<f.length() {
    arr[i] = f[i]
  }
  for p in patches {
    let (at, b) = p
    arr[at] = b
  }
  Bytes::from_array(arr)
}

///|
async fn ofb_video(patches : Array[(Int32, Byte)]) -> @moodiainfo.VideoTrack? {
  let r = ofb_probe(ofb_patched(patches))
  let (vs, _) = ofb_split(r)
  if vs.length() == 1 {
    Some(vs[0])
  } else {
    None
  }
}

///|
/// UInt32 项 4 字节大端的补丁。
fn ofb_u32(at : Int32, v : Int32) -> Array[(Int32, Byte)] {
  [
    (at, ((v >> 24) & 0xFF).to_byte()),
    (at + 1, ((v >> 16) & 0xFF).to_byte()),
    (at + 2, ((v >> 8) & 0xFF).to_byte()),
    (at + 3, (v & 0xFF).to_byte()),
  ]
}

///|
async test "cdci 事实：真实样本视频 #2 位深 8（33.01 = 8）、色度 4:2:0（33.02 = 2 × 33.08 = 2）；编码 mpeg2video / 标识 / 尺寸 / 帧率 / 时长不变；音频 #3 位深 16 不变" {
  let r = ofb_probe(ofb_file())
  let (vs, as_) = ofb_split(r)
  assert_eq((vs.length(), as_.length()), (1, 1))
  let v = vs[0]
  assert_eq(
    (v.id, v.bit_depth, v.chroma_subsampling),
    (2, Some(8), Some(@moodiainfo.ChromaFormat::Yuv420)),
  )
  assert_eq(
    (v.codec, v.codec_id),
    (
      Some("mpeg2video"),
      Some("06.0E.2B.34.04.01.01.03.04.01.02.02.01.01.11.00"),
    ),
  )
  assert_eq((v.width, v.height), (320, 240))
  match v.frame_rate {
    Some(fr) => assert_eq((fr.num, fr.den), (25L, 1L))
    None => fail("frame rate missing")
  }
  match v.duration {
    Some(d) => assert_eq((d.units, d.timescale), (50L, 25L))
    None => fail("video duration missing")
  }
  assert_eq(
    (as_[0].bit_depth, as_[0].sample_rate, as_[0].channels),
    (Some(16), Some(48000), Some(2)),
  )
}

///|
async test "cdci JSON（解析后按轨精确核）：视频轨 bit_depth = 8、chroma_subsampling = 「4:2:0」；音频轨 bit_depth = 16" {
  let r = ofb_probe(ofb_file())
  let j = r.to_json_string(indent=0)
  let fields = jsonb_fields(j) catch { e => fail("json parse failed: \{e}") }
  let tracks = match fields.get("tracks") {
    Some(@json.Json::Array(items)) => items
    _ => fail("no tracks array")
  }
  let mut v_ok = false
  let mut a_ok = false
  for t in tracks {
    guard t is @json.Json::Object(o) else { continue }
    if jsonb_str(o, "kind") == "video" {
      let chroma = jsonb_str(o, "chroma_subsampling")
      v_ok = jsonb_int(o, "bit_depth") == 8.0 &&
        chroma == "4:2:0" &&
        jsonb_int(o, "width") == 320.0
    }
    if jsonb_str(o, "kind") == "audio" {
      a_ok = jsonb_int(o, "bit_depth") == 16.0 &&
        jsonb_int(o, "sample_rate") == 48000.0
    }
  }
  assert_true(v_ok && a_ok, msg="video_ok=\{v_ok} audio_ok=\{a_ok} json=\{j}")
}

///|
/// JSON 字符串字段（不是字符串 → "-"）
fn jsonb_str(o : Map[String, @json.Json], key : String) -> String {
  match o.get(key) {
    Some(@json.Json::String(s)) => s
    _ => "-"
  }
}

///|
async test "cdci 色度映射（原字节补丁 33.02 / 33.08）：2×1 → 4:2:2；1×1 → 4:4:4；4×1（4:1:1）不可表达 → 留空；2×4 / 0×2 / 2×0 → 留空" {
  // 3302 值 @0x1477（meta 0x1277）、3308 值 @0x147F；文件偏移直接用
  match ofb_video(ofb_u32(0x147F, 1)) {
    Some(v) =>
      assert_eq(
        (v.chroma_subsampling, v.bit_depth),
        (Some(@moodiainfo.ChromaFormat::Yuv422), Some(8)),
      )
    None => fail("video track missing")
  }
  match ofb_video(ofb_u32(0x1477, 1) + ofb_u32(0x147F, 1)) {
    Some(v) =>
      assert_eq(v.chroma_subsampling, Some(@moodiainfo.ChromaFormat::Yuv444))
    None => fail("video track missing")
  }
  match ofb_video(ofb_u32(0x1477, 4) + ofb_u32(0x147F, 1)) {
    Some(v) =>
      assert_eq(
        v.chroma_subsampling,
        None,
        msg="4:1:1 当前枚举不可表达",
      )
    None => fail("video track missing")
  }
  match ofb_video(ofb_u32(0x147F, 4)) {
    Some(v) => assert_eq(v.chroma_subsampling, None)
    None => fail("video track missing")
  }
  match ofb_video(ofb_u32(0x1477, 0)) {
    Some(v) => assert_eq(v.chroma_subsampling, None)
    None => fail("video track missing")
  }
  match ofb_video(ofb_u32(0x147F, 0)) {
    Some(v) => assert_eq(v.chroma_subsampling, None)
    None => fail("video track missing")
  }
}

///|
async test "cdci 垂直因子缺省（G.2.28）：33.08 真省略（tag 改成 Primer 有、产品不认识的 3303 → 项被忽略、不算失映射）→ V = 1 → 2×1 = 4:2:2；33.08 失映射（tag 改成 Primer 没有的 33 FE）→ 缺省不可证 → 留空" {
  // 3308 tag @0x147B（两字节）
  match ofb_video([(0x147B, b'\x33'), (0x147C, b'\x03')]) {
    Some(v) =>
      assert_eq(
        (v.chroma_subsampling, v.bit_depth),
        (Some(@moodiainfo.ChromaFormat::Yuv422), Some(8)),
        msg="omitted → V=1",
      )
    None => fail("video track missing")
  }
  match ofb_video([(0x147B, b'\x33'), (0x147C, b'\xFE')]) {
    Some(v) =>
      assert_eq(
        (v.chroma_subsampling, v.bit_depth),
        (None, Some(8)),
        msg="unmapped → V unknown; 33.01 仍在",
      )
    None => fail("video track missing")
  }
}

///|
async test "cdci 位深（33.01 原字节补丁）：0 / 253 / 254 / 255（浮点特殊值，G.2.26）/ 256 → 留空；10 / 16 → 照报；色度不受影响" {
  for bad in [0, 253, 254, 255, 256] {
    match ofb_video(ofb_u32(0x146F, bad)) {
      Some(v) =>
        assert_eq(
          (v.bit_depth, v.chroma_subsampling),
          (None, Some(@moodiainfo.ChromaFormat::Yuv420)),
          msg="33.01=\{bad}",
        )
      None => fail("video track missing")
    }
  }
  for ok in [10, 16] {
    match ofb_video(ofb_u32(0x146F, ok)) {
      Some(v) =>
        assert_eq(
          (v.bit_depth, v.chroma_subsampling),
          (Some(ok), Some(@moodiainfo.ChromaFormat::Yuv420)),
          msg="33.01=\{ok}",
        )
      None => fail("video track missing")
    }
  }
}

///|
async test "cdci 重复冲突（同一元素两次）：33.01 两项值不同（tag 3304 Black Ref 改成 3301、值 16 ≠ 8）→ 整项不采信 → 位深留空、色度照出；两项值同（值改 8）→ 只算一个 → 位深 8" {
  // 3304 tag @0x148E，值 @0x1492
  match ofb_video([(0x148F, b'\x01')]) {
    Some(v) =>
      assert_eq(
        (v.bit_depth, v.chroma_subsampling),
        (None, Some(@moodiainfo.ChromaFormat::Yuv420)),
        msg="conflict",
      )
    None => fail("video track missing")
  }
  match ofb_video([(0x148F, b'\x01')] + ofb_u32(0x1492, 8)) {
    Some(v) => assert_eq(v.bit_depth, Some(8), msg="dup same value")
    None => fail("video track missing")
  }
}

///|
async test "cdci 只给 CDCI / MPEG Video：51h 键改成 RGBA（29h）→ 轨照出但位深 / 色度留空（不拿 33.xx 冒充）" {
  // 51h 集合键字节 15 在文件 0x13D9（白盒里是 meta 相对 0x11D9）
  match ofb_video([(0x13D9, b'\x29')]) {
    Some(v) =>
      assert_eq((v.width, v.bit_depth, v.chroma_subsampling), (320, None, None))
    None => fail("video track missing")
  }
}

///|
async test "cdci 截断：33.01 长度 4 → 16（吞掉后续项）→ 集合项错位 / 截断，不崩、不伪造位深" {
  // 3301 长度低字节 @0x146E：04 → 10（吞后续项）
  let r = ofb_probe(ofb_patched([(0x146E, b'\x10')]))
  let (vs, _) = ofb_split(r)
  for v in vs {
    assert_eq(
      (v.bit_depth, v.chroma_subsampling),
      (None, None),
      msg="truncated set must not yield depth/chroma",
    )
  }
}

///|
/// 记录型 Reader（黑盒自带）：记录 (at, len)。
pub(all) struct CdiRecReader {
  data : Bytes
  log : Array[(Int64, Int32)]
}

///|
pub impl Reader for CdiRecReader with fn length(self : CdiRecReader) -> Int64 {
  self.data.length().to_int64()
}

///|
pub impl Reader for CdiRecReader with fn read(
  self : CdiRecReader,
  at~ : Int64,
  len~ : Int32,
) -> Bytes raise @moodiainfo.ReaderError {
  self.log.push((at, len))
  let n = self.data.length().to_int64()
  let to = if at + len.to_int64() > n { n } else { at + len.to_int64() }
  if at >= to {
    return b""
  }
  self.data[at.to_int():to.to_int()].to_owned()
}

///|
pub extend CdiRecReader with Reader::{length, read, read_exactly}

///|
async test "cdci 读量：真实头经公开 probe，头元数据窗 (512, 5632) 一次；本质容器走查只读 KLV 头（每个 ≤ 25 字节 + 分区包 40 字节），停在本体之前、不读值" {
  let file = ofb_file()
  let r : CdiRecReader = { data: file, log: [], }
  let report = @moodiainfo.probe(r)
  // mxf_tc_api1：+2 条已证时间码轨（真实头两包各一条）
  assert_eq(report.tracks.length(), 4)
  assert_true(r.log.contains((512L, 5632)), msg="log=\{r.log.length()}")
  let mut sum = 0L
  for entry in r.log {
    let (at, len) = entry
    assert_false(at >= 0x1B00L, msg="essence read at \{at}")
    sum = sum + len.to_int64()
  }
  // 头部 5 次 / 6185 字节 + 本质容器 KLV 头走查 11 次 / 131 字节（夹具本体不是合法 KLV，走查在 0x1B00 前停）
  assert_eq(
    (r.log.length(), sum),
    (16, 6316L),
    msg="reads=\{r.log.length()} sum=\{sum}",
  )
}

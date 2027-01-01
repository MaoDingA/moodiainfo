///|
// MKV 静态亮度与母版信息的对外输出（hdr_api1，方案 A）：黑盒，只用公开 probe + JSON。
// 夹具：自带最小 EBML 编码器（不依赖白盒的 mkf_*），元素 ID / 尺寸 / 整数按规范最短编码，
// 坐标与亮度用手排 4 / 8 字节 IEEE-754 大端；期望 JSON 全部手写（Double 按 MoonBit `to_string`：42.0→"42"、-0.0→"0"）。
// 口径：缺项 null、显式零保留、不推断 HDR 标志、原色次序不互换、非有限值不写。

///|
fn h_id(id : Int32) -> Bytes {
  if id < 0x100 {
    Bytes::makei(1, fn(_k) { id.to_byte() })
  } else if id < 0x10000 {
    Bytes::makei(2, fn(k) { ((id >> (8 * (1 - k))) & 0xFF).to_byte() })
  } else if id < 0x1000000 {
    Bytes::makei(3, fn(k) { ((id >> (8 * (2 - k))) & 0xFF).to_byte() })
  } else {
    Bytes::makei(4, fn(k) { ((id >> (8 * (3 - k))) & 0xFF).to_byte() })
  }
}

///|
/// 尺寸 vint：1 字节（< 127）或 2 字节（< 16383，避开全 1 未知尺寸）。
fn h_size(n : Int64) -> Bytes {
  if n < 127L {
    Bytes::makei(1, fn(_k) { (0x80L + n).to_byte() })
  } else {
    Bytes::makei(2, fn(k) {
      (if k == 0 { 0x40L + ((n >> 8) & 0x3FL) } else { n & 0xFFL }).to_byte()
    })
  }
}

///|
fn h_el(id : Int32, body : Bytes) -> Bytes {
  h_id(id) + h_size(body.length().to_int64()) + body
}

///|
/// 无符号整数最短编码（0 → 1 字节 0x00；负数不收）。
fn h_u(v : Int64) -> Bytes {
  let mut w = 1
  let mut shift = 56
  while shift > 0 && v >> shift == 0L {
    w = w + 1
    shift = shift - 8
  }
  let width = 9 - w
  Bytes::makei(width, fn(k) { ((v >> (8 * (width - 1 - k))) & 0xFFL).to_byte() })
}

///|
/// 定宽大端整数（测前导零与极值）。
fn h_be(v : Int64, width : Int32) -> Bytes {
  Bytes::makei(width, fn(k) { ((v >> (8 * (width - 1 - k))) & 0xFFL).to_byte() })
}

///|
fn h_f64(x : Double) -> Bytes {
  h_be(x.reinterpret_as_int64(), 8)
}

///|
fn h_f32(x : Float) -> Bytes {
  h_be(x.reinterpret_as_int().to_int64(), 4)
}

///|
/// 整文件：EBML 头（DocType matroska）+ Segment > Tracks。
fn h_file(tracks : Bytes) -> Bytes {
  h_el(
    0x1A45DFA3,
    h_el(0x4286, h_u(1L)) +
    h_el(0x42F7, h_u(1L)) +
    h_el(0x42F2, h_u(4L)) +
    h_el(0x42F3, h_u(8L)) +
    h_el(0x4282, b"matroska") +
    h_el(0x4287, h_u(4L)) +
    h_el(0x4285, h_u(2L)),
  ) +
  h_el(0x18538067, h_el(0x1654AE6B, tracks))
}

///|
/// 一条视频轨：轨号、HEVC、1920×1080，Colour 体由调用方给（空串 = 不写 Colour）。
fn h_vtrack(n : Int64, colour : Bytes) -> Bytes {
  let video = h_el(0xB0, h_u(1920L)) +
    h_el(0xBA, h_u(1080L)) +
    (if colour.length() > 0 { h_el(0x55B0, colour) } else { b"" })
  h_el(
    0xAE,
    h_el(0xD7, h_u(n)) +
    h_el(0x83, h_u(1L)) +
    h_el(0x86, b"V_MPEGH/ISO/HEVC") +
    h_el(0xE0, video),
  )
}

///|
/// 一条 Opus 音频轨（48000 Hz 双声道）。
fn h_atrack(n : Int64) -> Bytes {
  h_el(
    0xAE,
    h_el(0xD7, h_u(n)) +
    h_el(0x83, h_u(2L)) +
    h_el(0x86, b"A_OPUS") +
    h_el(0xE1, h_el(0xB5, h_f64(48000.0)) + h_el(0x9F, h_u(2L))),
  )
}

///|
async fn hdr_json(tracks : Bytes) -> String {
  let r = @moodiainfo.probe(@moodiainfo.memory_reader(h_file(tracks)))
  r.to_json_string(indent=0)
}

///|
/// 母版元素：十项按给定字节写（顺序：rx ry gx gy bx by wx wy lmax lmin），传空串 = 不写这一项。
fn h_master(
  rx : Bytes,
  ry : Bytes,
  gx : Bytes,
  gy : Bytes,
  bx : Bytes,
  by : Bytes,
  wx : Bytes,
  wy : Bytes,
  lmax : Bytes,
  lmin : Bytes,
) -> Bytes {
  let mut body = b""
  let ids = [
    0x55D1, 0x55D2, 0x55D3, 0x55D4, 0x55D5, 0x55D6, 0x55D7, 0x55D8, 0x55D9, 0x55DA,
  ]
  let vals = [rx, ry, gx, gy, bx, by, wx, wy, lmax, lmin]
  for k in 0..<10 {
    if vals[k].length() > 0 {
      body = body + h_el(ids[k], vals[k])
    }
  }
  if body.length() > 0 {
    h_el(0x55D0, body)
  } else {
    b""
  }
}

///|
/// 锚点：MaxCLL 1000、MaxFALL 400、十项各不相同（f32 八项 + f64 两项），与 mkvhdr1 白盒锚点同值。
fn h_anchor_colour() -> Bytes {
  h_el(0x55BC, h_u(1000L)) +
  h_el(0x55BD, h_u(400L)) +
  h_master(
    h_f32(Float::from_double(0.25)),
    h_f32(Float::from_double(0.5)),
    h_f32(Float::from_double(0.75)),
    h_f32(Float::from_double(1.0)),
    h_f32(Float::from_double(0.0)),
    h_f32(Float::from_double(0.125)),
    h_f32(Float::from_double(0.625)),
    h_f32(Float::from_double(0.375)),
    h_f64(1000.0),
    h_f64(0.0),
  )
}

///|
let hdr_anchor_json : String = "\"static_hdr\":{\"max_cll\":1000,\"max_fall\":400,\"mastering\":{\"red_x\":0.25,\"red_y\":0.5,\"green_x\":0.75,\"green_y\":1,\"blue_x\":0,\"blue_y\":0.125,\"white_x\":0.625,\"white_y\":0.375,\"max_luminance\":1000,\"min_luminance\":0}}"

///|
async test "hdr_api1 JSON：锚点十二项各不相同——static_hdr 紧跟 color、键序固定、schema 1.1、原色不互换" {
  let colour = h_el(0x55BB, h_u(9L)) +
    h_el(0x55BA, h_u(16L)) +
    h_el(0x55B1, h_u(9L)) +
    h_el(0x55B9, h_u(1L)) +
    h_anchor_colour()
  let json = hdr_json(h_vtrack(1L, colour))
  assert_eq(json.contains("\"schema_version\":\"1.1\""), true)
  assert_eq(
    json.contains(
      "\"color\":{\"primaries\":9,\"transfer\":16,\"matrix\":9,\"full_range\":false}," +
      hdr_anchor_json +
      ",\"rotation\":null,\"interlaced\":null,\"sampling\":null,\"profile\":null,\"level\":null,\"tier\":null}",
    ),
    true,
  )
}

///|
async test "hdr_api1 JSON：纯亮度无母版、纯母版无亮度、没写 Colour 时 color 是 null" {
  let lum_only = hdr_json(
    h_vtrack(1L, h_el(0x55BC, h_u(1000L)) + h_el(0x55BD, h_u(400L))),
  )
  assert_eq(
    lum_only.contains(
      "\"color\":null,\"static_hdr\":{\"max_cll\":1000,\"max_fall\":400,\"mastering\":null}",
    ),
    true,
  )
  let master_only = hdr_json(
    h_vtrack(
      2L,
      h_master(
        h_f32(Float::from_double(0.25)),
        b"",
        b"",
        b"",
        b"",
        b"",
        b"",
        b"",
        b"",
        b"",
      ),
    ),
  )
  assert_eq(
    master_only.contains(
      "\"static_hdr\":{\"max_cll\":null,\"max_fall\":null,\"mastering\":{\"red_x\":0.25,\"red_y\":null,\"green_x\":null,\"green_y\":null,\"blue_x\":null,\"blue_y\":null,\"white_x\":null,\"white_y\":null,\"max_luminance\":null,\"min_luminance\":null}}",
    ),
    true,
  )
}

///|
async test "hdr_api1 JSON：没写 HDR 时 static_hdr 是 null；显式零与零长都保留为 0；缺项 null 不填零" {
  let none = hdr_json(h_vtrack(1L, h_el(0x55BB, h_u(1L))))
  assert_eq(
    none.contains(
      "\"color\":{\"primaries\":1,\"transfer\":null,\"matrix\":null,\"full_range\":null},\"static_hdr\":null",
    ),
    true,
  )
  let explicit_zero = hdr_json(
    h_vtrack(1L, h_el(0x55BC, b"\x00") + h_el(0x55BD, b"\x00")),
  )
  assert_eq(
    explicit_zero.contains(
      "\"static_hdr\":{\"max_cll\":0,\"max_fall\":0,\"mastering\":null}",
    ),
    true,
  )
  let zero_len = hdr_json(h_vtrack(1L, h_el(0x55BC, b"") + h_el(0x55BD, b"")))
  assert_eq(
    zero_len.contains(
      "\"static_hdr\":{\"max_cll\":0,\"max_fall\":0,\"mastering\":null}",
    ),
    true,
  )
  let one_child = hdr_json(
    h_vtrack(1L, h_el(0x55D0, h_el(0x55D9, h_f64(1000.0)))),
  )
  assert_eq(
    one_child.contains(
      "\"mastering\":{\"red_x\":null,\"red_y\":null,\"green_x\":null,\"green_y\":null,\"blue_x\":null,\"blue_y\":null,\"white_x\":null,\"white_y\":null,\"max_luminance\":1000,\"min_luminance\":null}",
    ),
    true,
  )
}

///|
async test "hdr_api1 JSON：截断 / 非法 / 冲突 / 非有限——只坏一槽、整组无有效项时 null、不写 NaN" {
  // MaxCLL 合法 + MaxFALL 9 字节非法：只有 max_fall 是 null
  let mixed = hdr_json(
    h_vtrack(1L, h_el(0x55BC, h_u(1000L)) + h_el(0x55BD, h_be(1L, 9))),
  )
  assert_eq(
    mixed.contains(
      "\"static_hdr\":{\"max_cll\":1000,\"max_fall\":null,\"mastering\":null}",
    ),
    true,
  )
  // 只有截断的 MaxCLL（声明 2 只剩 1，放末尾）→ 没有有效项 → 整组 null
  let truncated = hdr_json(h_vtrack(1L, b"\x55\xBC\x82\x03"))
  assert_eq(truncated.contains("\"static_hdr\":null"), true)
  // 重复冲突（1000 后 400）→ 槽锁死；没有其它有效值 → 整组 null（与 mkv_static_hdr 一致；更正：初版写成三项 null 的对象）
  let conflict = hdr_json(
    h_vtrack(1L, h_el(0x55BC, h_u(1000L)) + h_el(0x55BC, h_u(400L))),
  )
  assert_eq(conflict.contains("\"static_hdr\":null"), true)
  // NaN / Inf / 负亮度 / 坐标越界：各槽 null，有限值照写；JSON 里没有 NaN / Infinity 字样
  let nonfinite = hdr_json(
    h_vtrack(
      1L,
      h_master(
        b"\x7F\xC0\x00\x00",
        b"\x7F\x80\x00\x00",
        b"\xBF\x00\x00\x00",
        b"\x3F\xC0\x00\x00",
        h_f32(Float::from_double(0.5)),
        b"",
        b"",
        b"",
        b"\xBF\x80\x00\x00",
        h_f64(0.5),
      ),
    ),
  )
  assert_eq(
    nonfinite.contains(
      "\"mastering\":{\"red_x\":null,\"red_y\":null,\"green_x\":null,\"green_y\":null,\"blue_x\":0.5,\"blue_y\":null,\"white_x\":null,\"white_y\":null,\"max_luminance\":null,\"min_luminance\":0.5}",
    ),
    true,
  )
  assert_eq(nonfinite.contains("NaN") || nonfinite.contains("Infinity"), false)
}

///|
async test "hdr_api1 JSON：多轨不串值——视频 1 与视频 2 各自的值、音频轨没有 static_hdr 键" {
  let json = hdr_json(
    h_vtrack(1L, h_el(0x55BC, h_u(1000L))) +
    h_atrack(2L) +
    h_vtrack(3L, h_el(0x55BC, h_u(400L)) + h_el(0x55BD, h_u(300L))),
  )
  // 夹具没写 Language / LanguageIETF → 规范缺省 eng（既有白盒口径）；初版误写成 und，是夹具期望错
  assert_eq(
    json.contains(
      "\"id\":1,\"codec\":\"hevc\",\"codec_id\":\"V_MPEGH/ISO/HEVC\",\"title\":null,\"language\":\"eng\"",
    ),
    true,
  )
  assert_eq(
    json.contains(
      "\"color\":null,\"static_hdr\":{\"max_cll\":1000,\"max_fall\":null,\"mastering\":null},\"rotation\":null,\"interlaced\":null,\"sampling\":null,\"profile\":null,\"level\":null,\"tier\":null},{\"kind\":\"audio\"",
    ),
    true,
  )
  assert_eq(
    json.contains(
      "\"color\":null,\"static_hdr\":{\"max_cll\":400,\"max_fall\":300,\"mastering\":null},\"rotation\":null",
    ),
    true,
  )
  let audio_start = json.find("\"kind\":\"audio\"").unwrap()
  let after_audio = json[audio_start:].to_owned()
  let audio_len = after_audio.find("\"kind\":\"video\"").unwrap()
  assert_eq(after_audio[:audio_len].to_owned().contains("static_hdr"), false)
}

///|
async test "hdr_api1 JSON：4 / 8 字节原值保留——f32 0.1 按加宽后的 Double 写、f64 0.1 是 0.1；坐标槽 1000 越界为 null（反例），亮度槽 1000 写 1000" {
  // 更正：初版把 1000 放进第 4 槽 green_y 又期望 1000——坐标限定 0..1（mkv_hdr.mbt），越界为空是对的；
  // 保留它作反例，数值表示改用第 9 槽 max_luminance。
  let json = hdr_json(
    h_vtrack(
      1L,
      h_master(
        b"\x3D\xCC\xCC\xCD",
        b"\x3F\xB9\x99\x99\x99\x99\x99\x9A",
        h_f32(Float::from_double(0.25)),
        h_f64(1000.0),
        b"",
        b"",
        b"",
        b"",
        h_f64(1000.0),
        b"",
      ),
    ),
  )
  // f32 的 0.1 加宽成 Double 后的文本由标准库 to_string 给出（不拿产品生成期望）
  let widened = Float::from_double(0.1).to_double().to_string()
  assert_eq(widened != "0.1", true)
  assert_eq(
    json.contains(
      "\"red_x\":" +
      widened +
      ",\"red_y\":0.1,\"green_x\":0.25,\"green_y\":null,",
    ),
    true,
  )
  assert_eq(
    json.contains("\"max_luminance\":1000,\"min_luminance\":null}"),
    true,
  )
}

///|
async test "hdr_api1 JSON：Int64 极值不丢位——2^53+1 与 Int64 最大值原样写成数字" {
  let json = hdr_json(
    h_vtrack(
      1L,
      h_el(0x55BC, h_be(9007199254740993L, 8)) +
      h_el(0x55BD, h_be(9223372036854775807L, 8)),
    ),
  )
  assert_eq(
    json.contains(
      "\"max_cll\":9007199254740993,\"max_fall\":9223372036854775807",
    ),
    true,
  )
}

///|
async test "hdr_api1 JSON：旧字段不变——带 HDR 的轨去掉 static_hdr 段后，与「同长度未知子元素」的轨 JSON 逐字节相同；null 与对象两种形态各核" {
  let base = h_el(0x55BB, h_u(9L)) +
    h_el(0x55BA, h_u(16L)) +
    h_el(0x55B9, h_u(1L)) +
    h_el(0x55B2, h_u(10L))
  // 更正：初版拿不带 HDR 的更短文件对照，file_size 199 vs 105 必然不同（夹具错，不是产品缺陷）；
  // 改成同长度对照——一个认不出的子元素（6D7A + 零），长度与锚点相同，文件大小一致，只差 static_hdr。
  let anchor = h_anchor_colour()
  let filler = h_el(0x6D7A, Bytes::make(anchor.length() - 3, b'\x00'))
  assert_eq(filler.length(), anchor.length())
  let without = hdr_json(h_vtrack(1L, base + filler))
  let with_hdr = hdr_json(h_vtrack(1L, base + anchor))
  // 无 HDR 的轨：static_hdr 是 null（紧跟 color 对象、在 rotation 前）；初版把中间的 color 对象漏了（夹具错）
  assert_eq(
    without.contains(
      "\"color\":{\"primaries\":9,\"transfer\":16,\"matrix\":null,\"full_range\":false},\"static_hdr\":null,\"rotation\":null",
    ),
    true,
  )
  // 有 HDR 的轨：是对象
  assert_eq(with_hdr.contains("," + hdr_anchor_json + ","), true)
  // 对照轨的 static_hdr 键是 null（键保留），所以替换是「对象 → null」而不是删键（初版删键，夹具错）
  let stripped = with_hdr.replace(
    old=hdr_anchor_json,
    new="\"static_hdr\":null",
  )
  assert_eq(stripped, without)
}

///|
async fn hdr_report(tracks : Bytes) -> @moodiainfo.Report {
  @moodiainfo.probe(@moodiainfo.memory_reader(h_file(tracks)))
}

///|
/// 第 n 条轨的 static_hdr（必须是视频轨）。
fn hdr_video(r : @moodiainfo.Report, n : Int32) -> @moodiainfo.StaticHdr? raise {
  let t = r.tracks[n]
  guard t is @moodiainfo.Track::Video(v) else { fail("not a video track") }
  v.static_hdr
}

///|
async test "hdr_api1 公开字段：StaticHdr / MasteringDisplay 的值与次序、显式零、部分非法、Int64 极值、跨轨不串" {
  let r = hdr_report(
    h_vtrack(1L, h_anchor_colour()) +
    h_atrack(2L) +
    h_vtrack(
      3L,
      h_el(0x55BC, b"\x00") +
      h_el(0x55BD, h_be(9007199254740993L, 8)) +
      h_el(
        0x55D0,
        h_el(0x55D3, h_f32(Float::from_double(0.5))) + b"\x55\xD4\x84\x3F\xC0",
      ),
    ),
  )
  assert_eq(r.tracks.length(), 3)
  let a = hdr_video(r, 0)
  guard a is Some(h) else { fail("static_hdr of track 1") }
  assert_eq((h.max_cll, h.max_fall), (Some(1000L), Some(400L)))
  guard h.mastering is Some(m) else { fail("mastering of track 1") }
  assert_eq(
    (m.red_x, m.red_y, m.green_x, m.green_y),
    (Some(0.25), Some(0.5), Some(0.75), Some(1.0)),
  )
  assert_eq((m.blue_x, m.blue_y), (Some(0.0), Some(0.125)))
  assert_eq((m.white_x, m.white_y), (Some(0.625), Some(0.375)))
  assert_eq((m.max_luminance, m.min_luminance), (Some(1000.0), Some(0.0)))
  // 音频轨不是 Video
  assert_eq(r.tracks[1] is @moodiainfo.Track::Audio(_), true)
  // 第二条视频轨：显式零、Int64 2^53+1 原值、母版一项合法一项截断（放末尾）
  let b = hdr_video(r, 2)
  guard b is Some(h2) else { fail("static_hdr of track 3") }
  assert_eq((h2.max_cll, h2.max_fall), (Some(0L), Some(9007199254740993L)))
  guard h2.mastering is Some(m2) else { fail("mastering of track 3") }
  assert_eq((m2.red_x, m2.green_x, m2.green_y), (None, Some(0.5), None))
}

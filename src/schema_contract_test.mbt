///|
// schema_contract_test.mbt — 自家 JSON 输出与 schema/report.schema.json 的契约锁死（黑盒，只走 ToJson，不碰私有实现）。
//
// 两层：①内存规则（四目标含 wasm-gc 全跑）：Report 顶层 / 31 种容器 / 六类轨道（最小态全 null、满字段态全非 null）/
// Timecode.mxf 两态 / Int64 > 2^53 原样——逐项核键集合、必填、可空性、枚举、无多余键；
// ②只在 native：读盘上的 schema/report.schema.json，核它是合法 JSON、Draft 2020-12、与内存规则逐项一致，并用一个迷你校验器
// 把全部夹具按文件里的 schema 走一遍（required / additionalProperties / type / const / enum / oneOf / items / $ref）。

// ---------- 内存规则 ----------

///|
/// 顶层键（固定顺序）
/// 1.0 的 12 个顶层键（required 恒等于它；缺证写 null、键总在）
let sc_report_base_keys : Array[String] = [
  "schema_version", "container", "file_size", "duration", "bitrate", "profile", "is_streamable",
  "created", "modified", "tags", "tracks", "chapters",
]

///|
/// 全部顶层键（含 1.2 的四个可选键与 1.3 的 container_version / bitrate_mode：进 properties、不进 required，缺证省略键）；只在 native 的 sc6 用到
#cfg(target="native")
let sc_report_keys : Array[String] = sc_report_base_keys +
  [
    "header_size", "data_size", "footer_size", "stream_size", "container_version",
    "bitrate_mode",
  ]

///|
/// 所有轨道都有的键（固定顺序）
let sc_common_keys : Array[String] = [
  "kind", "id", "codec", "codec_id", "title", "language", "duration", "playback_duration",
  "bitrate", "created", "modified",
]

///|
/// 每类轨道在公共键之后追加的键（固定顺序）；timecode 的 `mxf` 只在有值时出现（不在必填里）
let sc_track_extra : Array[(String, Array[String])] = [
  (
    "video",
    [
      "width", "height", "frame_rate", "bit_depth", "chroma_subsampling", "color",
      "static_hdr", "rotation", "interlaced", "sampling", "profile", "level", "tier",
    ],
  ),
  ("audio", ["channels", "sample_rate", "bit_depth", "samples"]),
  ("subtitle", []),
  ("data", ["handler"]),
  (
    "timecode",
    ["start_frame", "timescale", "frame_duration", "frame_count", "flags"],
  ),
  ("chapter", []),
]

///|
/// 容器：kind → 必填键（label 都有；31 种）
let sc_container_keys : Array[(String, Array[String])] = [
  ("isobmff", ["brands", "kind", "label"]),
  ("matroska", ["doctype", "kind", "label"]),
  ("riff", ["form_type", "kind", "label"]),
  ("mpeg_ts", ["kind", "label", "m2ts"]),
  ("ogg", ["kind", "label"]),
  ("flac", ["kind", "label"]),
  ("mpeg_audio", ["kind", "label"]),
  ("adts", ["kind", "label"]),
  ("ac3", ["kind", "label"]),
  ("e_ac3", ["kind", "label"]),
  ("mpeg_ps", ["kind", "label"]),
  ("mxf", ["kind", "label"]),
  ("gxf", ["kind", "label"]),
  ("asf", ["kind", "label"]),
  ("real_media", ["kind", "label"]),
  ("flv", ["kind", "label"]),
  ("aiff", ["kind", "label"]),
  ("caf", ["kind", "label"]),
  ("dpx", ["kind", "label"]),
  ("ivf", ["kind", "label"]),
  ("y4m", ["kind", "label"]),
  ("lxf", ["kind", "label"]),
  ("wtv", ["kind", "label"]),
  ("dts", ["kind", "label"]),
  ("truehd", ["kind", "label"]),
  ("mpeg_video", ["kind", "label"]),
  ("mpeg4_visual", ["kind", "label"]),
  ("bdmv", ["kind", "label"]),
  ("dvd_video", ["kind", "label"]),
  ("au", ["kind", "label"]),
  ("unknown", ["kind", "label"]),
]

///|
fn sc_sorted(keys : Array[String]) -> Array[String] {
  let copy = keys.copy()
  copy.sort()
  copy
}

///|
/// JSON 对象的键（排序后）；不是对象返回空
fn sc_keys(j : @json.Json) -> Array[String] {
  guard j is @json.Json::Object(fields) else { return [] }
  let keys : Array[String] = []
  for k, _ in fields {
    keys.push(k)
  }
  sc_sorted(keys)
}

///|
fn sc_parse(text : String) -> @json.Json raise @json.ParseError {
  @json.parse(text)
}

///|
fn sc_field(j : @json.Json, key : String) -> @json.Json raise {
  guard j is @json.Json::Object(fields) else { fail("不是对象") }
  guard fields.get(key) is Some(v) else { fail("缺键 \{key}") }
  v
}

///|
/// 顶层可能缺的键：缺了给 null 字面量（sc_field 以缺键失败或断言以值差失败，不 unwrap；只在 native 的 sc6 用到）
#cfg(target="native")
fn sc_opt(j : @json.Json?) -> @json.Json {
  match j {
    Some(v) => v
    None => @json.Json::null()
  }
}

///|
fn sc_kind(j : @json.Json) -> String raise {
  guard sc_field(j, "kind") is @json.Json::String(s) else {
    fail("kind 不是字符串")
  }
  s
}

///|
fn sc_is_null(j : @json.Json) -> Bool {
  j is @json.Json::Null
}

///|
fn sc_is_number(j : @json.Json) -> Bool {
  j is @json.Json::Number(_, ..)
}

///|
fn sc_is_string(j : @json.Json) -> Bool {
  j is @json.Json::String(_)
}

///|
fn sc_is_bool(j : @json.Json) -> Bool {
  j is @json.Json::True || j is @json.Json::False
}

///|
fn sc_is_object(j : @json.Json) -> Bool {
  j is @json.Json::Object(_)
}

///|
fn sc_is_array(j : @json.Json) -> Bool {
  j is @json.Json::Array(_)
}

///|
/// Number 的 repr 文本（Int64 原值走 repr；Int32 没写 repr 时用 double 的整数字面）
fn sc_number_text(j : @json.Json) -> String raise {
  guard j is @json.Json::Number(d, repr~) else { fail("不是数字") }
  match repr {
    Some(s) => s
    None => d.to_int().to_string()
  }
}

///|
fn sc_expect_keys(
  j : @json.Json,
  expected : Array[String],
  at~ : String,
) -> Unit raise {
  let got = sc_keys(j)
  let want = sc_sorted(expected)
  assert_eq(got, want, msg="\{at}：键集合应精确相等，无多余键")
}

///|
/// 字符串数组（JSON 数组 → MoonBit 数组）
fn sc_strings(j : @json.Json) -> Array[String] raise {
  guard j is @json.Json::Array(items) else { fail("应是字符串数组") }
  let out : Array[String] = []
  for x in items {
    guard x is @json.Json::String(s) else { fail("数组项应是字符串") }
    out.push(s)
  }
  out
}

///|
fn sc_str_array(items : Array[String]) -> @json.Json {
  @json.Json::array(items.map(@json.Json::string))
}

// ---------- 夹具 ----------

///|
/// 31 种容器（Isobmff / Matroska / MpegTs 各多一项，共 34 个值）
fn sc_containers() -> Array[@moodiainfo.Container] {
  [
    @moodiainfo.Isobmff([]),
    @moodiainfo.Isobmff(["isom", "iso2", "avc1", "mp41"]),
    @moodiainfo.Matroska(""),
    @moodiainfo.Matroska("matroska"),
    @moodiainfo.Riff("WAVE"),
    @moodiainfo.Ogg,
    @moodiainfo.Flac,
    @moodiainfo.MpegAudio,
    @moodiainfo.Adts,
    @moodiainfo.Ac3,
    @moodiainfo.Eac3,
    @moodiainfo.MpegPs,
    @moodiainfo.MpegTs(true),
    @moodiainfo.MpegTs(false),
    @moodiainfo.Mxf,
    @moodiainfo.Gxf,
    @moodiainfo.Asf,
    @moodiainfo.RealMedia,
    @moodiainfo.Flv,
    @moodiainfo.Aiff,
    @moodiainfo.Caff,
    @moodiainfo.Dpx,
    @moodiainfo.Ivf,
    @moodiainfo.Y4m,
    @moodiainfo.Lxf,
    @moodiainfo.Wtv,
    @moodiainfo.Dts,
    @moodiainfo.Truehd,
    @moodiainfo.Mpeg12Video,
    @moodiainfo.Mpeg4Visual,
    @moodiainfo.Bdmv,
    @moodiainfo.DvdVideo,
    @moodiainfo.Au,
    @moodiainfo.Unknown,
  ]
}

///|
fn sc_dur(units : Int64, timescale : Int64) -> @moodiainfo.Duration {
  @moodiainfo.Duration::make(units~, timescale~).unwrap()
}

///|
fn sc_rat(num : Int64, den : Int64) -> @moodiainfo.Rational {
  @moodiainfo.Rational::make(num~, den~).unwrap()
}

///|
fn sc_report(
  container : @moodiainfo.Container,
  tracks : Array[@moodiainfo.Track],
) -> @moodiainfo.Report {
  {
    container,
    file_size: 9007199254740993L,
    duration: None,
    bitrate: None,
    tags: [],
    tracks,
    chapters: [],
    profile: None,
    is_streamable: None,
    created: None,
    modified: None,
    header_size: None,
    data_size: None,
    footer_size: None,
    stream_size: None,
    container_version: None,
    bitrate_mode: None,
  }
}

///|
/// 最小态轨道：所有 Option 都是 None，只有必填的非 Option 字段有值
fn sc_min_track(kind : String) -> @moodiainfo.Track raise {
  match kind {
    "video" =>
      @moodiainfo.Video({
        id: 1,
        codec: None,
        codec_id: None,
        title: None,
        language: None,
        duration: None,
        playback_duration: None,
        bitrate: None,
        width: 0,
        height: 0,
        frame_rate: None,
        bit_depth: None,
        chroma_subsampling: None,
        color: None,
        static_hdr: None,
        rotation: None,
        interlaced: None,
        sampling: None,
        profile: None,
        level: None,
        tier: None,
        created: None,
        modified: None,
        ref_frames: None,
        matrix_default: None,
        default: None,
        alternate_group: None,
        stream_size: None,
        cabac: None,
        forced: None,
        bitrate_mode: None,
        mpeg2_gop_timecode: None,
        mpeg2_first_gop_closed: None,
        vbv_buffer_size: None,
        mpeg2_gop_length: None,
        mpeg2_b_frames: None,
        stored_width: None,
        stored_height: None,
        mxf_wrapping: None,
        first_packet_order: None,
      })
    "audio" =>
      @moodiainfo.Audio({
        id: 2,
        codec: None,
        codec_id: None,
        title: None,
        language: None,
        duration: None,
        playback_duration: None,
        bitrate: None,
        channels: None,
        sample_rate: None,
        bit_depth: None,
        samples: None,
        created: None,
        modified: None,
        ac3_acmod: None,
        ac3_lfeon: None,
        ac3_bsid: None,
        mp3_version: None,
        mp3_layer: None,
        aac_profile: None,
        samples_per_frame: None,
        block_align: None,
        default: None,
        alternate_group: None,
        stream_size: None,
        aac_object_type: None,
        sbr: None,
        bitrate_mode: None,
        encoder: None,
        ac3_service_kind: None,
        mxf_wrapping: None,
        first_packet_order: None,
      })
    "subtitle" =>
      @moodiainfo.Subtitle({
        id: 3,
        codec: None,
        codec_id: None,
        title: None,
        language: None,
        duration: None,
        playback_duration: None,
        bitrate: None,
        created: None,
        modified: None,
      })
    "data" =>
      @moodiainfo.Data({
        id: 4,
        codec: None,
        codec_id: None,
        title: None,
        language: None,
        duration: None,
        playback_duration: None,
        bitrate: None,
        handler: None,
        created: None,
        modified: None,
      })
    "timecode" =>
      @moodiainfo.Timecode({
        id: 5,
        codec: None,
        codec_id: None,
        title: None,
        language: None,
        duration: None,
        playback_duration: None,
        bitrate: None,
        start_frame: None,
        timescale: None,
        frame_duration: None,
        frame_count: None,
        flags: None,
        mxf: None,
        created: None,
        modified: None,
      })
    "chapter" =>
      @moodiainfo.Chapter({
        id: 6,
        codec: None,
        codec_id: None,
        title: None,
        language: None,
        duration: None,
        playback_duration: None,
        bitrate: None,
        created: None,
        modified: None,
      })
    _ => fail("未知轨类 \{kind}")
  }
}

///|
/// 满字段态轨道：所有 Option 都是 Some（MXF 时间码轨的旧 tmcd 五字段按定义全 None）
fn sc_full_track(kind : String) -> @moodiainfo.Track raise {
  let dur = Some(sc_dur(1001L, 30000L))
  match kind {
    "video" =>
      @moodiainfo.Video({
        id: 1,
        codec: Some("h264"),
        codec_id: Some("avc1"),
        title: Some("正片"),
        language: Some("und"),
        duration: dur,
        playback_duration: dur,
        bitrate: Some(9007199254740993L),
        width: 1920,
        height: 1080,
        frame_rate: Some(sc_rat(30000L, 1001L)),
        bit_depth: Some(8),
        chroma_subsampling: Some(@moodiainfo.Yuv420),
        color: Some({
          primaries: Some(1),
          transfer: Some(1),
          matrix: Some(1),
          full_range: Some(false),
        }),
        static_hdr: Some({
          max_cll: Some(1000L),
          max_fall: Some(400L),
          mastering: Some({
            red_x: Some(0.68),
            red_y: Some(0.32),
            green_x: Some(0.265),
            green_y: Some(0.69),
            blue_x: Some(0.15),
            blue_y: Some(0.06),
            white_x: Some(0.3127),
            white_y: Some(0.329),
            max_luminance: Some(1000.0),
            min_luminance: Some(0.0),
          }),
        }),
        rotation: Some(0),
        interlaced: Some(false),
        sampling: Some({
          samples: Some(241L),
          constant_interval: Some(false),
          last_interval: Some(sc_dur(1001L, 30000L)),
        }),
        profile: Some("High"),
        level: Some("4.0"),
        tier: Some("Main"),
        created: Some(1L),
        modified: Some(2L),
        ref_frames: None,
        matrix_default: None,
        default: None,
        alternate_group: None,
        stream_size: None,
        cabac: None,
        forced: None,
        bitrate_mode: None,
        mpeg2_gop_timecode: None,
        mpeg2_first_gop_closed: None,
        vbv_buffer_size: None,
        mpeg2_gop_length: None,
        mpeg2_b_frames: None,
        stored_width: None,
        stored_height: None,
        mxf_wrapping: None,
        first_packet_order: None,
      })
    "audio" =>
      @moodiainfo.Audio({
        id: 2,
        codec: Some("aac"),
        codec_id: Some("mp4a"),
        title: Some("配音"),
        language: Some("zho"),
        duration: dur,
        playback_duration: dur,
        bitrate: Some(128000L),
        channels: Some(2),
        sample_rate: Some(48000),
        bit_depth: Some(16),
        samples: Some(9007199254740993L),
        created: Some(1L),
        modified: Some(2L),
        ac3_acmod: None,
        ac3_lfeon: None,
        ac3_bsid: None,
        mp3_version: None,
        mp3_layer: None,
        aac_profile: None,
        samples_per_frame: None,
        block_align: None,
        default: None,
        alternate_group: None,
        stream_size: None,
        aac_object_type: None,
        sbr: None,
        bitrate_mode: None,
        encoder: None,
        ac3_service_kind: None,
        mxf_wrapping: None,
        first_packet_order: None,
      })
    "subtitle" =>
      @moodiainfo.Subtitle({
        id: 3,
        codec: Some("tx3g"),
        codec_id: Some("tx3g"),
        title: Some("字幕"),
        language: Some("chi"),
        duration: dur,
        playback_duration: dur,
        bitrate: Some(1000L),
        created: Some(1L),
        modified: Some(2L),
      })
    "data" =>
      @moodiainfo.Data({
        id: 4,
        codec: Some("metadata"),
        codec_id: Some("mett"),
        title: Some("数据"),
        language: Some("und"),
        duration: dur,
        playback_duration: dur,
        bitrate: Some(1L),
        handler: Some("meta"),
        created: Some(1L),
        modified: Some(2L),
      })
    "timecode" =>
      @moodiainfo.Timecode({
        id: 5,
        codec: Some("mxf_tc"),
        codec_id: Some("urn:smpte:ul:060E2B34.01010101.010D0101.01040201"),
        title: Some("时间码"),
        language: None,
        duration: None,
        playback_duration: None,
        bitrate: None,
        start_frame: None,
        timescale: None,
        frame_duration: None,
        frame_count: None,
        flags: None,
        mxf: Some({
          package_role: "material",
          package_instance_uid: "00.00.00.00.00.00.00.00.00.00.00.00.00.00.00.00",
          edit_rate: sc_rat(25L, 1L),
          origin: Some(0L),
          segments: [
            {
              start_frame: 0L,
              base: 25,
              drop_frame: false,
              duration_units: 2500L,
            },
          ],
        }),
        created: Some(1L),
        modified: Some(2L),
      })
    "chapter" =>
      @moodiainfo.Chapter({
        id: 6,
        codec: Some("text"),
        codec_id: Some("text"),
        title: Some("章节"),
        language: Some("und"),
        duration: dur,
        playback_duration: dur,
        bitrate: Some(1L),
        created: Some(1L),
        modified: Some(2L),
      })
    _ => fail("未知轨类 \{kind}")
  }
}

///|
fn sc_expected_track_keys(
  kind : String,
  with_mxf~ : Bool = false,
) -> Array[String] {
  let keys = sc_common_keys.copy()
  for (k, extra) in sc_track_extra {
    if k == kind {
      for e in extra {
        keys.push(e)
      }
    }
  }
  if with_mxf {
    keys.push("mxf")
  }
  keys
}

// ---------- 内存规则测试 ----------

///|
test "sc1）Report 顶层：12 个键精确、schema_version 1.7、31 种容器的键集合与参数字段类型" {
  let containers = sc_containers()
  let seen : Array[String] = []
  for c in containers {
    let report = sc_report(c, [])
    let j = ToJson::to_json(report)
    // 夹具的 1.2 四个可选键全为 None（缺证省略键）→ 输出恰是 1.0 的 12 个键
    sc_expect_keys(j, sc_report_base_keys, at="Report")
    assert_eq(sc_field(j, "schema_version").stringify(), "\"1.7\"")
    // 1.0 新增的四个容器级键：缺证写 null、键必须出现
    for k in ["profile", "is_streamable", "created", "modified"] {
      assert_true(sc_is_null(sc_field(j, k)), msg="Report.\{k} 缺证应 null")
    }
    assert_eq(sc_number_text(sc_field(j, "file_size")), "9007199254740993")
    assert_true(sc_is_null(sc_field(j, "duration")))
    assert_true(sc_is_null(sc_field(j, "bitrate")))
    assert_true(sc_is_array(sc_field(j, "tags")))
    assert_true(sc_is_array(sc_field(j, "tracks")))
    assert_true(sc_is_array(sc_field(j, "chapters")))
    let cj = sc_field(j, "container")
    let kind = sc_kind(cj)
    seen.push(kind)
    let mut expected : Array[String] = []
    for (k, keys) in sc_container_keys {
      if k == kind {
        expected = keys
      }
    }
    assert_false(expected.is_empty(), msg="内存规则里没有容器 \{kind}")
    sc_expect_keys(cj, expected, at="Container \{kind}")
    assert_true(sc_is_string(sc_field(cj, "label")))
    match kind {
      "isobmff" => assert_true(sc_is_array(sc_field(cj, "brands")))
      "matroska" => assert_true(sc_is_string(sc_field(cj, "doctype")))
      "riff" => assert_true(sc_is_string(sc_field(cj, "form_type")))
      "mpeg_ts" => assert_true(sc_is_bool(sc_field(cj, "m2ts")))
      _ => ()
    }
  }
  // 31 种 kind 全部出现（MpegTs 两态合并为一种），与内存规则一一对应
  seen.sort()
  let dedup : Array[String] = []
  for k in seen {
    if dedup.is_empty() || dedup[dedup.length() - 1] != k {
      dedup.push(k)
    }
  }
  let kinds_in_rule = sc_container_keys.map(fn(p) { p.0 })
  assert_eq(
    dedup,
    sc_sorted(kinds_in_rule),
    msg="31 种 kind 与内存规则一一对应",
  )
  assert_eq(dedup.length(), 31)
}

///|
test "sc2）六类轨道最小态：公共 10 键 + 各自追加键精确；所有 Option 写 null；非 Option 字段是数字；无 mxf 键" {
  for (kind, _) in sc_track_extra {
    let t = sc_min_track(kind)
    let j = ToJson::to_json(t)
    sc_expect_keys(j, sc_expected_track_keys(kind), at="\{kind} 最小态")
    assert_eq(sc_kind(j), kind)
    assert_true(sc_is_number(sc_field(j, "id")))
    for k in sc_common_keys {
      if k != "kind" && k != "id" {
        assert_true(
          sc_is_null(sc_field(j, k)),
          msg="\{kind}.\{k} 最小态应 null",
        )
      }
    }
    for (k, extra) in sc_track_extra {
      if k == kind {
        for e in extra {
          if (kind == "video" && e == "width") ||
            (kind == "video" && e == "height") {
            assert_true(sc_is_number(sc_field(j, e)))
          } else {
            assert_true(
              sc_is_null(sc_field(j, e)),
              msg="\{kind}.\{e} 最小态应 null",
            )
          }
        }
      }
    }
    assert_false(sc_keys(j).contains("mxf"), msg="\{kind} 不应出现 mxf 键")
  }
}

///|
test "sc3）六类轨道满字段态：全非 null（MXF 时间码轨旧字段除外）；嵌套对象键集合精确；枚举与分数原值" {
  for (kind, _) in sc_track_extra {
    let t = sc_full_track(kind)
    let j = ToJson::to_json(t)
    let with_mxf = kind == "timecode"
    sc_expect_keys(
      j,
      sc_expected_track_keys(kind, with_mxf~),
      at="\{kind} 满字段态",
    )
    let mxf_none_fields = [
      "language", "duration", "playback_duration", "bitrate", "start_frame", "timescale",
      "frame_duration", "frame_count", "flags",
    ]
    for k in sc_keys(j) {
      if kind == "timecode" && mxf_none_fields.contains(k) {
        assert_true(
          sc_is_null(sc_field(j, k)),
          msg="\{kind}.\{k} MXF 时间码轨旧字段应 null",
        )
      } else {
        assert_false(
          sc_is_null(sc_field(j, k)),
          msg="\{kind}.\{k} 满字段态应非 null",
        )
      }
    }
    match kind {
      "video" => {
        let fr = sc_field(j, "frame_rate")
        sc_expect_keys(fr, ["num", "den"], at="frame_rate")
        assert_eq(sc_number_text(sc_field(fr, "num")), "30000")
        assert_eq(sc_number_text(sc_field(fr, "den")), "1001")
        assert_eq(sc_field(j, "chroma_subsampling").stringify(), "\"4:2:0\"")
        sc_expect_keys(
          sc_field(j, "color"),
          ["full_range", "matrix", "primaries", "transfer"],
          at="color",
        )
        let hdr = sc_field(j, "static_hdr")
        sc_expect_keys(
          hdr,
          ["mastering", "max_cll", "max_fall"],
          at="static_hdr",
        )
        sc_expect_keys(
          sc_field(hdr, "mastering"),
          [
            "blue_x", "blue_y", "green_x", "green_y", "max_luminance", "min_luminance",
            "red_x", "red_y", "white_x", "white_y",
          ],
          at="mastering",
        )
        let sampling = sc_field(j, "sampling")
        sc_expect_keys(
          sampling,
          ["constant_interval", "last_interval", "samples"],
          at="sampling",
        )
        sc_expect_keys(
          sc_field(sampling, "last_interval"),
          ["timescale", "units"],
          at="last_interval",
        )
        assert_eq(sc_number_text(sc_field(j, "bitrate")), "9007199254740993")
      }
      "audio" => {
        assert_eq(sc_number_text(sc_field(j, "samples")), "9007199254740993")
        assert_eq(sc_number_text(sc_field(j, "sample_rate")), "48000")
      }
      "timecode" => {
        let m = sc_field(j, "mxf")
        sc_expect_keys(
          m,
          [
            "edit_rate", "origin", "package_instance_uid", "package_role", "segments",
          ],
          at="mxf",
        )
        sc_expect_keys(sc_field(m, "edit_rate"), ["den", "num"], at="edit_rate")
        guard sc_field(m, "segments") is @json.Json::Array(items) else {
          fail("segments 应是数组")
        }
        assert_eq(items.length(), 1)
        sc_expect_keys(
          items[0],
          ["base", "drop_frame", "duration_units", "start_frame"],
          at="segment",
        )
        assert_true(sc_is_bool(sc_field(items[0], "drop_frame")))
      }
      _ => ()
    }
    // 时长只在非 null 时核（MXF 时间码轨的 duration 按定义是 None）
    let d = sc_field(j, "duration")
    if !sc_is_null(d) {
      sc_expect_keys(d, ["timescale", "units"], at="duration")
      assert_eq(sc_number_text(sc_field(d, "units")), "1001")
    }
  }
}

///|
test "sc4）Timecode.mxf 两态：None 省略键、既有 JSON 不多键；Some 为非空 MxfTimecode 对象且必填 5 键" {
  let none = ToJson::to_json(sc_min_track("timecode"))
  assert_false(sc_keys(none).contains("mxf"))
  let text = none.stringify()
  assert_false(
    text.contains("\"mxf\""),
    msg="None 时不应写出 mxf 键：\{text}",
  )
  let some = ToJson::to_json(sc_full_track("timecode"))
  assert_true(sc_keys(some).contains("mxf"))
  let m = sc_field(some, "mxf")
  assert_true(sc_is_object(m))
  sc_expect_keys(
    m,
    ["edit_rate", "origin", "package_instance_uid", "package_role", "segments"],
    at="mxf",
  )
  for (kind, _) in sc_track_extra {
    if kind != "timecode" {
      assert_false(
        sc_keys(ToJson::to_json(sc_full_track(kind))).contains("mxf"),
      )
    }
  }
}

///|
test "sc5）Int64 > 2^53 原样输出：file_size / bitrate / samples / units / timescale / num / den 不经 Double 舍入" {
  let big = "9007199254740993"
  let report = {
    ..sc_report(@moodiainfo.Isobmff(["isom"]), [
      sc_full_track("audio"),
      sc_full_track("video"),
    ]),
    bitrate: Some(9007199254740993L),
    duration: Some(sc_dur(9007199254740993L, 9007199254740995L)),
  }
  let text = report.to_json_string(indent=0)
  assert_true(text.contains("\"file_size\":\{big}"), msg=text)
  assert_true(text.contains("\"bitrate\":\{big}"), msg=text)
  assert_true(text.contains("\"samples\":\{big}"), msg=text)
  assert_true(text.contains("\"units\":\{big}"), msg=text)
  assert_true(text.contains("\"timescale\":9007199254740995"), msg=text)
  let fr = ToJson::to_json(sc_rat(9007199254740993L, 9007199254740995L))
  let ft = fr.stringify()
  assert_true(ft.contains("\"num\":\{big}"), msg=ft)
  assert_true(ft.contains("\"den\":9007199254740995"), msg=ft)
  // 重新解析（保留数字 repr）后原样
  guard @json.parse(text, preserve_number_repr=true)
    is @json.Json::Object(fields) else {
    fail("应解析为对象")
  }
  guard fields.get("file_size")
    is Some(@json.Json::Number(_, repr=Some(repr_text))) else {
    fail("file_size 应是数字")
  }
  assert_eq(repr_text, big)
}

///|
test "sc5b）标签 / 章节 / 时长 / 分数契约：键集合与可空性" {
  let tag : @moodiainfo.Tag = { key: "©ART", value: "a,\"b\"", }
  sc_expect_keys(ToJson::to_json(tag), ["key", "value"], at="Tag")
  let ch : @moodiainfo.Chapter = {
    title: None,
    start: sc_dur(0L, 1000L),
    end: None,
  }
  let cj = ToJson::to_json(ch)
  sc_expect_keys(cj, ["end", "start", "title"], at="Chapter")
  assert_true(sc_is_null(sc_field(cj, "title")))
  assert_true(sc_is_null(sc_field(cj, "end")))
  sc_expect_keys(
    sc_field(cj, "start"),
    ["timescale", "units"],
    at="Chapter.start",
  )
  assert_eq(ToJson::to_json(@moodiainfo.Yuv444).stringify(), "\"4:4:4\"")
  assert_eq(ToJson::to_json(@moodiainfo.Monochrome).stringify(), "\"4:0:0\"")
  assert_eq(ToJson::to_json(@moodiainfo.Yuv422).stringify(), "\"4:2:2\"")
  assert_eq(ToJson::to_json(@moodiainfo.Yuv420).stringify(), "\"4:2:0\"")
}

// ---------- 迷你校验器（四目标） ----------

///|
fn sc_defs(root : @json.Json) -> Map[String, @json.Json] raise {
  guard root is @json.Json::Object(fields) else {
    fail("schema 根不是对象")
  }
  guard fields.get("$defs") is Some(@json.Json::Object(defs)) else {
    fail("schema 缺 $defs")
  }
  defs
}

///|
/// 解 `$ref: "#/$defs/X"`；不是 $ref 原样返回
fn sc_resolve(schema : @json.Json, root : @json.Json) -> @json.Json raise {
  guard schema is @json.Json::Object(fields) else { return schema }
  match fields.get("$ref") {
    Some(@json.Json::String(ref_text)) => {
      assert_true(
        ref_text.has_prefix("#/$defs/"),
        msg="只支持本文件 $ref：\{ref_text}",
      )
      let name = ref_text[8:].to_owned()
      guard sc_defs(root).get(name) is Some(def) else {
        fail("schema 缺 $defs.\{name}")
      }
      def
    }
    _ => schema
  }
}

///|
fn sc_type_matches(value : @json.Json, type_name : String) -> Bool {
  match type_name {
    "null" => value is @json.Json::Null
    "boolean" => value is @json.Json::True || value is @json.Json::False
    "string" => value is @json.Json::String(_)
    "number" => value is @json.Json::Number(_, ..)
    "integer" =>
      match value {
        @json.Json::Number(_, repr=Some(repr)) =>
          !repr.contains(".") && !repr.contains("e") && !repr.contains("E")
        @json.Json::Number(d, repr=None) => d == d.to_int().to_double()
        _ => false
      }
    "array" => value is @json.Json::Array(_)
    "object" => value is @json.Json::Object(_)
    _ => false
  }
}

///|
#cfg(target="native")
fn sc_is_null_type(j : @json.Json) -> Bool {
  match j {
    @json.Json::String(s) => s == "null"
    @json.Json::Object(xf) =>
      match xf.get("type") {
        Some(@json.Json::String(t)) => t == "null"
        _ => false
      }
    _ => false
  }
}

///|
/// 按 schema 走一遍；错误收进 errors（不中断，便于一次看全）
fn sc_validate(
  value : @json.Json,
  schema0 : @json.Json,
  root : @json.Json,
  path : String,
  errors : Array[String],
) -> Unit raise {
  let schema = sc_resolve(schema0, root)
  guard schema is @json.Json::Object(fields) else {
    errors.push("\{path}：schema 不是对象")
    return
  }
  match fields.get("const") {
    Some(c) =>
      if value.stringify() != c.stringify() {
        errors.push(
          "\{path}：应等于常量 \{c.stringify()}，实得 \{value.stringify()}",
        )
      }
    None => ()
  }
  match fields.get("enum") {
    Some(enum_json) => {
      let allowed = sc_strings(enum_json)
      let mut ok = false
      for it in allowed {
        if value.stringify() == @json.Json::string(it).stringify() {
          ok = true
        }
      }
      if !ok {
        errors.push(
          "\{path}：不在枚举 \{allowed.join("|")} 内：\{value.stringify()}",
        )
      }
    }
    None => ()
  }
  match fields.get("type") {
    Some(@json.Json::String(t)) =>
      if !sc_type_matches(value, t) {
        errors.push("\{path}：类型应 \{t}，实得 \{value.stringify()}")
      }
    Some(@json.Json::Array(ts)) => {
      let mut ok = false
      for t in ts {
        guard t is @json.Json::String(name) else { continue }
        if sc_type_matches(value, name) {
          ok = true
        }
      }
      if !ok {
        let ts_text = @json.Json::array(ts.copy()).stringify()
        errors.push(
          "\{path}：类型应 \{ts_text}，实得 \{value.stringify()}",
        )
      }
    }
    _ => ()
  }
  match fields.get("oneOf") {
    Some(@json.Json::Array(branches)) => {
      let mut matched = 0
      for b in branches {
        let sub : Array[String] = []
        sc_validate(value, b, root, path, sub)
        if sub.is_empty() {
          matched = matched + 1
        }
      }
      if matched != 1 {
        errors.push(
          "\{path}：oneOf 应恰匹配 1 个分支，实得 \{matched}",
        )
      }
    }
    _ => ()
  }
  if value is @json.Json::Object(vfields) {
    match fields.get("required") {
      Some(req_json) => {
        let req = sc_strings(req_json)
        for name in req {
          if vfields.get(name) is None {
            errors.push("\{path}：缺必填键 \{name}")
          }
        }
      }
      None => ()
    }
    let props : Map[String, @json.Json] = match fields.get("properties") {
      Some(@json.Json::Object(p)) => p
      _ => Map([])
    }
    let additional_allowed = match fields.get("additionalProperties") {
      Some(@json.Json::False) => false
      _ => true
    }
    for k, v in vfields {
      match props.get(k) {
        Some(ps) => sc_validate(v, ps, root, "\{path}.\{k}", errors)
        None =>
          if !additional_allowed {
            errors.push("\{path}：多余键 \{k}")
          } else {
            ()
          }
      }
    }
  }
  if value is @json.Json::Array(items) {
    match fields.get("items") {
      Some(item_schema) =>
        for i, it in items {
          sc_validate(it, item_schema, root, "\{path}[\{i}]", errors)
        }
      None => ()
    }
  }
}

///|
#cfg(target="native")
fn sc_all_fixture_reports() -> Array[@moodiainfo.Report] raise {
  let reports : Array[@moodiainfo.Report] = []
  for c in sc_containers() {
    reports.push(sc_report(c, []))
  }
  let tracks : Array[@moodiainfo.Track] = []
  for (kind, _) in sc_track_extra {
    tracks.push(sc_min_track(kind))
    tracks.push(sc_full_track(kind))
  }
  reports.push({
    ..sc_report(@moodiainfo.Isobmff(["isom", "iso2"]), tracks),
    duration: Some(sc_dur(9007199254740993L, 30000L)),
    bitrate: Some(1L),
    tags: [{ key: "TIT2", value: "标题", }],
    chapters: [
      { title: None, start: sc_dur(0L, 1000L), end: None, },
      {
        title: Some("二"),
        start: sc_dur(1L, 1000L),
        end: Some(sc_dur(2L, 1000L)),
      },
    ],
  })
  reports
}

///|
fn sc_json_object(pairs : Array[(String, @json.Json)]) -> @json.Json {
  let object : Map[String, @json.Json] = Map([])
  for pair in pairs {
    object[pair.0] = pair.1
  }
  @json.Json::object(object)
}

///|
fn sc_type_array(names : Array[String]) -> @json.Json {
  sc_str_array(names)
}

///|
/// 内存里的最小 schema（顶层 + 两分支容器 + 一分支轨道），用来证明校验器本身在四目标上工作
fn sc_memory_schema() -> @json.Json {
  sc_json_object([
    ("type", @json.Json::string("object")),
    ("additionalProperties", @json.Json::boolean(false)),
    (
      "required",
      sc_str_array([
        "schema_version", "container", "file_size", "duration", "bitrate", "profile",
        "is_streamable", "created", "modified", "tags", "tracks", "chapters",
      ]),
    ),
    (
      "properties",
      sc_json_object([
        (
          "schema_version",
          sc_json_object([("const", @json.Json::string("1.7"))]),
        ),
        (
          "container",
          sc_json_object([("$ref", @json.Json::string("#/$defs/Container"))]),
        ),
        ("file_size", sc_json_object([("type", @json.Json::string("integer"))])),
        (
          "duration",
          sc_json_object([("type", sc_type_array(["object", "null"]))]),
        ),
        (
          "bitrate",
          sc_json_object([("type", sc_type_array(["integer", "null"]))]),
        ),
        (
          "profile",
          sc_json_object([("type", sc_type_array(["string", "null"]))]),
        ),
        (
          "is_streamable",
          sc_json_object([("type", sc_type_array(["boolean", "null"]))]),
        ),
        (
          "created",
          sc_json_object([("type", sc_type_array(["integer", "null"]))]),
        ),
        (
          "modified",
          sc_json_object([("type", sc_type_array(["integer", "null"]))]),
        ),
        ("tags", sc_json_object([("type", @json.Json::string("array"))])),
        (
          "tracks",
          sc_json_object([
            ("type", @json.Json::string("array")),
            (
              "items",
              sc_json_object([("$ref", @json.Json::string("#/$defs/Track"))]),
            ),
          ]),
        ),
        ("chapters", sc_json_object([("type", @json.Json::string("array"))])),
      ]),
    ),
    (
      "$defs",
      sc_json_object([
        (
          "Container",
          sc_json_object([
            (
              "oneOf",
              @json.Json::array([
                sc_json_object([
                  ("type", @json.Json::string("object")),
                  ("additionalProperties", @json.Json::boolean(false)),
                  ("required", sc_str_array(["kind", "label", "brands"])),
                  (
                    "properties",
                    sc_json_object([
                      (
                        "kind",
                        sc_json_object([
                          ("const", @json.Json::string("isobmff")),
                        ]),
                      ),
                      (
                        "label",
                        sc_json_object([("type", @json.Json::string("string"))]),
                      ),
                      (
                        "brands",
                        sc_json_object([
                          ("type", @json.Json::string("array")),
                          (
                            "items",
                            sc_json_object([
                              ("type", @json.Json::string("string")),
                            ]),
                          ),
                        ]),
                      ),
                    ]),
                  ),
                ]),
                sc_json_object([
                  ("type", @json.Json::string("object")),
                  ("additionalProperties", @json.Json::boolean(false)),
                  ("required", sc_str_array(["kind", "label"])),
                  (
                    "properties",
                    sc_json_object([
                      (
                        "kind",
                        sc_json_object([
                          ("const", @json.Json::string("unknown")),
                        ]),
                      ),
                      (
                        "label",
                        sc_json_object([("type", @json.Json::string("string"))]),
                      ),
                    ]),
                  ),
                ]),
              ]),
            ),
          ]),
        ),
        (
          "Track",
          sc_json_object([
            ("type", @json.Json::string("object")),
            ("required", sc_str_array(["kind", "id"])),
            (
              "properties",
              sc_json_object([
                (
                  "kind",
                  sc_json_object([("const", @json.Json::string("video"))]),
                ),
                (
                  "id",
                  sc_json_object([("type", @json.Json::string("integer"))]),
                ),
              ]),
            ),
          ]),
        ),
      ]),
    ),
  ])
}

///|
test "sc7）迷你校验器自检（四目标）：通过 / 拒绝 各形态" {
  let root = sc_memory_schema()
  let ok : Array[String] = []
  sc_validate(
    sc_parse(
      "{\"schema_version\":\"1.7\",\"container\":{\"kind\":\"unknown\",\"label\":\"x\"},\"file_size\":1,\"duration\":null,\"bitrate\":null,\"profile\":null,\"is_streamable\":null,\"created\":null,\"modified\":null,\"tags\":[],\"tracks\":[{\"kind\":\"video\",\"id\":1}],\"chapters\":[]}",
    ),
    root,
    root,
    "$",
    ok,
  )
  assert_eq(ok, [])
  let bad : Array[String] = []
  sc_validate(
    sc_parse(
      "{\"schema_version\":\"0.5\",\"container\":{\"kind\":\"isobmff\",\"label\":\"x\"},\"file_size\":1.5,\"duration\":null,\"bitrate\":null,\"profile\":null,\"is_streamable\":null,\"created\":null,\"modified\":null,\"tags\":[],\"tracks\":[{\"kind\":\"audio\",\"id\":1}],\"chapters\":[],\"extra\":1}",
    ),
    root,
    root,
    "$",
    bad,
  )
  // 0.5 常量错（已冻结为 1.0）、isobmff 缺 brands（oneOf 0 匹配）、file_size 非整数、tracks[0].kind 常量错、extra 多余键
  assert_eq(bad.length(), 5, msg=bad.join(" / "))
  let oneof : Array[String] = []
  sc_validate(
    sc_parse("{\"kind\":\"riff\",\"label\":\"x\"}"),
    sc_json_object([("$ref", @json.Json::string("#/$defs/Container"))]),
    root,
    "$.c",
    oneof,
  )
  assert_eq(
    oneof.length(),
    1,
    msg="riff 不在内存 Container 的两分支里应报 oneOf 不匹配",
  )
  let real : Array[String] = []
  sc_validate(
    sc_parse(sc_report(@moodiainfo.Unknown, []).to_json_string(indent=0)),
    root,
    root,
    "$",
    real,
  )
  assert_eq(real, [], msg=real.join(" / "))
}

// ---------- native：读盘上的 schema 文件，与内存规则逐项核对 ----------

///|
#cfg(target="native")
async fn sc_schema_text() -> String {
  let path = "schema/report.schema.json"
  let text = @fs.read_text(path)
  assert_true(
    text.length() > 0,
    msg="读不到 \{path}（工作目录应为仓库根）",
  )
  text
}

///|
#cfg(target="native")
async test "sc6）native：盘上 schema 合法、Draft 2020-12、与内存规则逐项一致；全部夹具通过校验" {
  let root = sc_parse(sc_schema_text())
  guard root is @json.Json::Object(fields) else {
    fail("schema 根不是对象")
  }
  assert_eq(
    fields.get("$schema").unwrap().stringify(),
    "\"https://json-schema.org/draft/2020-12/schema\"",
  )
  let top_props = match fields.get("properties") {
    Some(@json.Json::Object(p)) => p
    _ => fail("顶层缺 properties")
  }
  let top_required = match fields.get("required") {
    Some(items) => sc_strings(items)
    _ => fail("顶层缺 required")
  }
  let top_keys : Array[String] = []
  for k, _ in top_props {
    top_keys.push(k)
  }
  assert_eq(
    sc_sorted(top_keys),
    sc_sorted(sc_report_keys),
    msg="顶层 properties 与内存规则一致",
  )
  assert_eq(
    sc_sorted(top_required),
    sc_sorted(sc_report_base_keys),
    msg="顶层 required = 1.0 的 12 键（1.2 可选键不进 required）",
  )
  assert_eq(fields.get("additionalProperties").unwrap().stringify(), "false")
  assert_eq(
    sc_field(sc_opt(top_props.get("schema_version")), "const").stringify(),
    "\"1.7\"",
  )
  assert_eq(@moodiainfo.schema_version, "1.7")
  // 容器：oneOf 31 分支，kind 常量与必填键逐项一致，全部 additionalProperties false
  let container_schema = sc_defs(root).get("Container").unwrap()
  let branches = match sc_field(container_schema, "oneOf") {
    @json.Json::Array(b) => b
    _ => fail("Container 应是 oneOf 数组")
  }
  assert_eq(branches.length(), 31)
  for b in branches {
    guard b is @json.Json::Object(bf) else { fail("分支应是对象") }
    let props = match bf.get("properties") {
      Some(@json.Json::Object(p)) => p
      _ => fail("分支缺 properties")
    }
    let kind = match props.get("kind") {
      Some(kj) =>
        match sc_field(kj, "const") {
          @json.Json::String(s) => s
          _ => fail("分支 kind 缺 const")
        }
      None => fail("分支缺 kind")
    }
    let req = match bf.get("required") {
      Some(items) => sc_strings(items)
      _ => fail("分支缺 required")
    }
    let prop_keys : Array[String] = []
    for k, _ in props {
      prop_keys.push(k)
    }
    let mut expected : Array[String] = []
    for (k, keys) in sc_container_keys {
      if k == kind {
        expected = keys
      }
    }
    assert_false(expected.is_empty(), msg="内存规则没有容器 \{kind}")
    assert_eq(
      sc_sorted(req),
      sc_sorted(expected),
      msg="Container.\{kind} required",
    )
    assert_eq(
      sc_sorted(prop_keys),
      sc_sorted(expected),
      msg="Container.\{kind} properties",
    )
    assert_eq(bf.get("additionalProperties").unwrap().stringify(), "false")
  }
  // 轨道：六类 def 的 properties（去掉可省略的 mxf）与内存规则一致、required 精确
  for (kind, _) in sc_track_extra {
    let name = "\{sc_capitalize(kind)}Track"
    guard sc_defs(root).get(name) is Some(def) else {
      fail("缺 $defs.\{name}")
    }
    let props = match sc_field(def, "properties") {
      @json.Json::Object(p) => p
      _ => fail("\{name} 缺 properties")
    }
    let req = sc_strings(sc_field(def, "required"))
    let prop_keys : Array[String] = []
    for k, _ in props {
      prop_keys.push(k)
    }
    let want_required = sc_expected_track_keys(kind)
    let want_props = want_required.copy()
    if kind == "timecode" {
      want_props.push("mxf")
    }
    // 1.1 可选键：进 properties、不进 required（缺证省略键）
    if kind == "video" {
      want_props.push("ref_frames")
      want_props.push("matrix_default")
    }
    // 1.2 可选键（ISO BMFF 容器层）：视频 / 音频轨都有，进 properties、不进 required
    if kind == "video" || kind == "audio" {
      want_props.push("default")
      want_props.push("alternate_group")
      want_props.push("stream_size")
    }
    // 1.3 可选键（码流层 / Matroska 容器层）：进 properties、不进 required
    if kind == "video" {
      want_props.push("cabac")
      want_props.push("forced")
      want_props.push("bitrate_mode")
      // 1.4 可选键：MPEG-1/2 首个 GOP 的 time_code / closed_gop
      want_props.push("mpeg2_gop_timecode")
      want_props.push("mpeg2_first_gop_closed")
      // 1.5 可选键：MPEG-1/2 的 VBV 缓冲区大小
      want_props.push("vbv_buffer_size")
      // 1.6 可选键：MPEG-2 图像头 GOP 长度与 B 帧标志
      want_props.push("mpeg2_gop_length")
      want_props.push("mpeg2_b_frames")
      // 1.7 可选键：编码尺寸 / MXF 封装 / PS 首包序
      want_props.push("stored_width")
      want_props.push("stored_height")
      want_props.push("mxf_wrapping")
      want_props.push("first_packet_order")
    }
    if kind == "audio" {
      want_props.push("aac_object_type")
      want_props.push("sbr")
      want_props.push("bitrate_mode")
      want_props.push("encoder")
      // 1.5 可选键：AC-3 服务类型
      want_props.push("ac3_service_kind")
      // 1.7 可选键：MXF 封装 / PS 首包序
      want_props.push("mxf_wrapping")
      want_props.push("first_packet_order")
    }
    if kind == "audio" {
      for
        k in [
          "ac3_acmod", "ac3_lfeon", "ac3_bsid", "mp3_version", "mp3_layer", "aac_profile",
          "samples_per_frame", "block_align",
        ] {
        want_props.push(k)
      }
    }
    assert_eq(sc_sorted(req), sc_sorted(want_required), msg="\{name} required")
    assert_eq(
      sc_sorted(prop_keys),
      sc_sorted(want_props),
      msg="\{name} properties",
    )
    assert_eq(sc_field(def, "additionalProperties").stringify(), "false")
    assert_eq(
      sc_field(props.get("kind").unwrap(), "const").stringify(),
      "\"\{kind}\"",
    )
    // Option 字段在 schema 里都允许 null（type 数组含 null，或 oneOf 里含 null 分支；枚举 ChromaFormat 走 Nullable 包装）
    for k in want_required {
      if k == "kind" || k == "id" || k == "width" || k == "height" {
        continue
      }
      let ps = props.get(k).unwrap()
      let resolved = sc_resolve(ps, root)
      // Nullable 包装是 oneOf [X, null]（没有 type 键），其余是 type 数组含 null
      let rfields : Map[String, @json.Json] = match resolved {
        @json.Json::Object(o) => o
        _ => Map([])
      }
      let nullable = match rfields.get("type") {
        Some(@json.Json::Array(ts)) => ts.exists(fn(x) { sc_is_null_type(x) })
        _ =>
          match rfields.get("oneOf") {
            Some(@json.Json::Array(bs)) =>
              bs.exists(fn(x) { sc_is_null_type(x) })
            _ => false
          }
      }
      assert_true(nullable, msg="\{name}.\{k} 应允许 null")
    }
  }
  // 枚举
  let chroma = sc_defs(root).get("ChromaFormat").unwrap()
  assert_eq(sc_strings(sc_field(chroma, "enum")), [
    "4:2:0", "4:2:2", "4:4:4", "4:0:0",
  ])
  let range = sc_defs(root).get("ColorRange").unwrap()
  assert_eq(sc_strings(sc_field(range, "enum")), ["limited", "full"])
  // Timecode.mxf：不在 required 里
  let tc = sc_defs(root).get("TimecodeTrack").unwrap()
  let tc_req = sc_strings(sc_field(tc, "required"))
  assert_false(tc_req.contains("mxf"), msg="mxf 可省略，不进 required")
  // 盘目录契约节
  let disc = sc_defs(root).get("DiscReport").unwrap()
  assert_eq(sc_strings(sc_field(disc, "required")), ["schema_version", "disc"])
  // 全部夹具按盘上 schema 校验
  for report in sc_all_fixture_reports() {
    let text = report.to_json_string(indent=0)
    let errors : Array[String] = []
    sc_validate(sc_parse(text), root, root, "$", errors)
    assert_eq(errors, [], msg=text)
  }
}

///|
/// 首字母大写（video → Video）
#cfg(target="native")
fn sc_capitalize(s : String) -> String {
  if s.length() == 0 {
    s
  } else {
    let head = s[0:1].to_owned().to_upper()
    head + s[1:].to_owned()
  }
}

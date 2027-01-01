///|
// spec_test.mbt — 交付规范子包的黑盒测试（四目标同步单测 + native 盘上契约）。
// ①parse_spec 正反例（未知键 / min>max / 坏分数 / 溢出 / 重复键 / 坏版本号 …）与大整数精确；
// ②check_report / check_batch：精确帧率（30000/1001 ≠ 30/1）、缺轨 track_present、缺证 None、HDR10 三元组、MXF 时间码、to_json 契约；
// ③compare_reports：完全一致 / 同值异分母时长 / 轨增减 / 标签章节色彩 / > 2^53 整数；
// ④native：读盘上 schema 与 5 份规范 JSON，parse 往返 + 迷你 JSON Schema 结构校验 + 匹配 / 违规 Report 逐份 PASS / FAIL。

// ---------- 夹具 ----------

///|
fn tr_rat(n : Int64, d : Int64) -> @moodiainfo.Rational {
  @moodiainfo.Rational::make(num=n, den=d).unwrap()
}

///|
fn tr_dur(u : Int64, t : Int64) -> @moodiainfo.Duration {
  @moodiainfo.Duration::make(units=u, timescale=t).unwrap()
}

///|
fn tr_video(
  codec~ : String,
  codec_id~ : String,
  width~ : Int32,
  height~ : Int32,
  frame_rate~ : @moodiainfo.Rational,
  bit_depth~ : Int32,
  chroma~ : @moodiainfo.ChromaFormat,
) -> @moodiainfo.Track {
  @moodiainfo.Video({
    id: 1,
    codec: Some(codec),
    codec_id: Some(codec_id),
    title: None,
    language: None,
    duration: Some(tr_dur(24000L, 1001L)),
    playback_duration: None,
    bitrate: Some(50000000L),
    width,
    height,
    frame_rate: Some(frame_rate),
    bit_depth: Some(bit_depth),
    chroma_subsampling: Some(chroma),
    color: None,
    static_hdr: None,
    rotation: None,
    interlaced: Some(false),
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
}

///|
fn tr_audio(
  codec~ : String,
  rate~ : Int32,
  depth~ : Int32,
  channels~ : Int32,
) -> @moodiainfo.Track {
  @moodiainfo.Audio({
    id: 2,
    codec: Some(codec),
    codec_id: Some("twos"),
    title: None,
    language: None,
    duration: Some(tr_dur(1L, 1L)),
    playback_duration: None,
    bitrate: Some(2304000L),
    channels: Some(channels),
    sample_rate: Some(rate),
    bit_depth: Some(depth),
    samples: Some(48000L),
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
}

///|
fn tr_timecode(
  edit_rate~ : @moodiainfo.Rational,
  drop_frame~ : Bool,
) -> @moodiainfo.Track {
  @moodiainfo.Timecode({
    id: 3,
    codec: Some("tmcd"),
    codec_id: None,
    title: None,
    language: None,
    duration: Some(tr_dur(25L, 1L)),
    playback_duration: None,
    bitrate: None,
    start_frame: None,
    timescale: None,
    frame_duration: None,
    frame_count: None,
    flags: None,
    mxf: Some({
      package_role: "SourcePackage",
      package_instance_uid: "0000000000000000",
      edit_rate,
      origin: Some(0L),
      segments: [
        { start_frame: 0L, base: 25, drop_frame, duration_units: 25L, },
        { start_frame: 25L, base: 25, drop_frame, duration_units: 25L, },
      ],
    }),
    created: None,
    modified: None,
  })
}

///|
fn tr_report(
  container~ : @moodiainfo.Container,
  tracks~ : Array[@moodiainfo.Track],
) -> @moodiainfo.Report {
  {
    container,
    file_size: 123456789L,
    duration: Some(tr_dur(24000L, 1001L)),
    bitrate: Some(52000000L),
    profile: None,
    is_streamable: None,
    created: None,
    modified: None,
    tags: [],
    tracks,
    chapters: [],
    header_size: None,
    data_size: None,
    footer_size: None,
    stream_size: None,
    container_version: None,
    bitrate_mode: None,
  }
}

///|
/// 基础前缀（不带尾 `}`，调用处自己追加节并闭合）
fn tr_base_spec() -> String {
  "{\"spec_schema_version\":\"0.1\",\"id\":\"t\",\"name\":\"T\",\"spec_version\":\"1.0.0\""
}

// ---------- ① parse ----------

///|
test "sp-1）parse 正例：全节解析 + to_json 往返一致 + 缺省 scope=all" {
  let text =
    #|{"spec_schema_version":"0.1","id":"post.prores_hd","name":"后期母版","spec_version":"1.2.3",
    #| "description":"d","container":{"kinds":["isobmff","mxf"],"isobmff_brands_any":["qt  ","isom"],"isobmff_brands_all":["qt  "],
    #| "matroska_doctypes":["matroska"],"riff_form_types":["WAVE"],"mpeg_ts_m2ts":true,"file_size":{"min":1024,"max":9007199254740993},
    #| "duration_sec":{"min":"1/2","max":"3600/1"},"bitrate":{"min":1000}},
    #| "track_counts":{"video":{"min":1,"max":1},"audio":{"min":1},"subtitle":{"max":0},"data":{"max":0},"timecode":{"min":1},"chapter":{"max":0}},
    #| "video":{"codecs":["prores"],"codec_ids":["apch"],"width":{"min":1920,"max":1920},"height":{"min":1080,"max":1080},
    #|   "frame_rates":["24000/1001","24/1","25/1"],"bit_depths":[10],"chroma_subsamplings":["4:2:2"],"interlaced":false,"rotations":[0],
    #|   "color_primaries":[1],"color_transfers":[1],"color_matrices":[1],"color_full_range":false,"constant_interval":true,
    #|   "static_hdr_required":false,"bitrate":{"min":1}},
    #| "audio":{"scope":"first","codecs":["pcm_s24le"],"codec_ids":["twos"],"channels":[1,2],"sample_rates":[48000],"bit_depths":[24],"bitrate":{"max":999999}},
    #| "subtitle":{"codecs":["subtt"],"languages_any":["zho","eng"]},
    #| "timecode":{"codecs":["tmcd"],"mxf_drop_frame":true,"mxf_edit_rates":["25/1","30000/1001"]},
    #| "tags_required":["com.apple.quicktime.software"],"chapters_required":true}
  let spec = match @spec.parse_spec(text) {
    Err(e) => {
      assert_true(false, msg=e)
      return
    }
    Ok(s) => s
  }
  assert_eq(spec.id, "post.prores_hd")
  assert_eq(spec.name, "后期母版")
  assert_eq(spec.spec_version, "1.2.3")
  assert_eq(spec.description, Some("d"))
  let c = spec.container.unwrap()
  assert_eq(c.kinds, Some(["isobmff", "mxf"]))
  assert_eq(c.mpeg_ts_m2ts, Some(true))
  assert_eq(c.file_size.unwrap().max, Some(9007199254740993L))
  assert_eq(c.duration_sec.unwrap().min.unwrap().num, 1L)
  assert_eq(c.duration_sec.unwrap().max.unwrap().num, 3600L)
  assert_eq(c.duration_sec.unwrap().max.unwrap().den, 1L)
  assert_eq(spec.video.unwrap().scope, "all")
  assert_eq(spec.video.unwrap().frame_rates.unwrap().length(), 3)
  assert_eq(spec.audio.unwrap().scope, "first")
  assert_eq(spec.timecode.unwrap().mxf_drop_frame, Some(true))
  assert_eq(spec.tags_required, Some(["com.apple.quicktime.software"]))
  assert_eq(spec.chapters_required, Some(true))
  // 往返：to_json_string → parse → to_json_string 逐字节同
  let once = spec.to_json_string()
  let again = match @spec.parse_spec(once) {
    Err(e) => {
      assert_true(false, msg=e)
      return
    }
    Ok(s) => s.to_json_string()
  }
  assert_eq(once, again)
  assert_true(once.contains("\"spec_schema_version\": \"0.1\""))
  assert_true(once.contains("\"scope\": \"first\""))
  assert_true(once.contains("\"scope\": \"all\""))
  assert_true(once.contains("\"max\": 9007199254740993"), msg=once)
}

///|
test "sp-2）parse 反例：每条都 Err 单行中文（无换行）" {
  let bad : Array[(String, String)] = [
    (
      "未知键", "{\"spec_schema_version\":\"0.1\",\"id\":\"a\",\"name\":\"n\",\"spec_version\":\"1.0\",\"typo\":1}",
    ),
    (
      "嵌套未知键",
      tr_base_spec() + ",\"container\":{\"kind\":[\"isobmff\"]}}",
    ),
    (
      "min>max",
      tr_base_spec() + ",\"track_counts\":{\"video\":{\"min\":2,\"max\":1}}}",
    ),
    (
      "有理区间 min>max",
      tr_base_spec() +
      ",\"container\":{\"duration_sec\":{\"min\":\"3/1\",\"max\":\"2/1\"}}}",
    ),
    ("分母 0", tr_base_spec() + ",\"video\":{\"frame_rates\":[\"24/0\"]}}"),
    ("分母负", tr_base_spec() + ",\"video\":{\"frame_rates\":[\"1/-2\"]}}"),
    ("三段", tr_base_spec() + ",\"video\":{\"frame_rates\":[\"1/2/3\"]}}"),
    (
      "空 id", "{\"spec_schema_version\":\"0.1\",\"id\":\"\",\"name\":\"n\",\"spec_version\":\"1.0\"}",
    ),
    (
      "id 含空白", "{\"spec_schema_version\":\"0.1\",\"id\":\"a b\",\"name\":\"n\",\"spec_version\":\"1.0\"}",
    ),
    (
      "空 name", "{\"spec_schema_version\":\"0.1\",\"id\":\"a\",\"name\":\"\",\"spec_version\":\"1.0\"}",
    ),
    (
      "坏版本", "{\"spec_schema_version\":\"0.1\",\"id\":\"a\",\"name\":\"n\",\"spec_version\":\"v1\"}",
    ),
    (
      "版本一段", "{\"spec_schema_version\":\"0.1\",\"id\":\"a\",\"name\":\"n\",\"spec_version\":\"1\"}",
    ),
    (
      "版本四段", "{\"spec_schema_version\":\"0.1\",\"id\":\"a\",\"name\":\"n\",\"spec_version\":\"1.0.0.0\"}",
    ),
    (
      "缺 schema 版本", "{\"id\":\"a\",\"name\":\"n\",\"spec_version\":\"1.0\"}",
    ),
    (
      "错 schema 版本", "{\"spec_schema_version\":\"0.2\",\"id\":\"a\",\"name\":\"n\",\"spec_version\":\"1.0\"}",
    ),
    (
      "重复键", "{\"spec_schema_version\":\"0.1\",\"id\":\"a\",\"id\":\"b\",\"name\":\"n\",\"spec_version\":\"1.0\"}",
    ),
    ("非对象", "[1,2]"),
    ("空文本", ""),
    ("语法错", "{"),
    (
      "整数溢出",
      tr_base_spec() +
      ",\"container\":{\"file_size\":{\"min\":9223372036854775808}}}",
    ),
    (
      "Int32 越界",
      tr_base_spec() + ",\"track_counts\":{\"video\":{\"min\":2147483648}}}",
    ),
    (
      "小数当整数",
      tr_base_spec() + ",\"track_counts\":{\"video\":{\"min\":1.5}}}",
    ),
    ("区间两端都缺", tr_base_spec() + ",\"track_counts\":{\"video\":{}}}"),
    (
      "chroma 非法",
      tr_base_spec() + ",\"video\":{\"chroma_subsamplings\":[\"4:1:1\"]}}",
    ),
    ("scope 非法", tr_base_spec() + ",\"audio\":{\"scope\":\"second\"}}"),
    ("数组空", tr_base_spec() + ",\"tags_required\":[]}"),
    ("数组元素空", tr_base_spec() + ",\"tags_required\":[\"\"]}"),
    ("数组重复", tr_base_spec() + ",\"tags_required\":[\"a\",\"a\"]}"),
    (
      "有理数数组重复",
      tr_base_spec() + ",\"video\":{\"frame_rates\":[\"1/2\",\"2/4\"]}}",
    ),
    ("类型错", tr_base_spec() + ",\"chapters_required\":\"yes\"}"),
  ]
  for (label, text) in bad {
    match @spec.parse_spec(text) {
      Ok(_) => assert_true(false, msg="「\{label}」应被拒绝")
      Err(e) => {
        assert_true(e.length() > 0, msg=label)
        assert_false(
          e.contains("\n"),
          msg="「\{label}」错误须单行：\{e}",
        )
        assert_true(
          e.contains("规范 JSON"),
          msg="「\{label}」错误前缀：\{e}",
        )
      }
    }
  }
}

///|
test "sp-12）零约束空规范：只有 id / name / 版本、各大块全为空对象、块内只给 scope 或只给 null → Err 单行中文；任一处有一条约束（条数 / 容器 kinds / 必填标签 / chapters_required=false）→ Ok" {
  let bad : Array[(String, String)] = [
    ("只有 id / name / 版本", tr_base_spec() + "}"),
    (
      "五大块全为空对象",
      tr_base_spec() +
      ",\"container\":{},\"video\":{},\"audio\":{},\"subtitle\":{},\"timecode\":{}}",
    ),
    (
      "条数块也为空对象",
      tr_base_spec() +
      ",\"container\":{},\"track_counts\":{},\"video\":{},\"audio\":{},\"subtitle\":{},\"timecode\":{}}",
    ),
    (
      "块内只给 scope 选择器",
      tr_base_spec() +
      ",\"video\":{\"scope\":\"first\"},\"audio\":{\"scope\":\"first\"}}",
    ),
    (
      "块内只给 null 字段",
      tr_base_spec() +
      ",\"video\":{\"codecs\":null,\"width\":null},\"container\":{\"kinds\":null}}",
    ),
  ]
  for (label, text) in bad {
    match @spec.parse_spec(text) {
      Ok(_) =>
        assert_true(false, msg="「\{label}」零约束规范应被拒绝")
      Err(e) => {
        assert_true(
          e.contains("没有任何检查约束"),
          msg="「\{label}」错误：\{e}",
        )
        assert_false(
          e.contains("\n"),
          msg="「\{label}」错误须单行：\{e}",
        )
      }
    }
  }
  let good : Array[(String, String)] = [
    (
      "只给条数",
      tr_base_spec() + ",\"track_counts\":{\"video\":{\"min\":1}}}",
    ),
    (
      "只给容器 kinds",
      tr_base_spec() + ",\"container\":{\"kinds\":[\"isobmff\"]}}",
    ),
    ("只给必填标签", tr_base_spec() + ",\"tags_required\":[\"title\"]}"),
    ("只要求无章节", tr_base_spec() + ",\"chapters_required\":false}"),
  ]
  for (label, text) in good {
    match @spec.parse_spec(text) {
      Ok(_) => ()
      Err(e) =>
        assert_true(false, msg="「\{label}」有一条约束应通过：\{e}")
    }
  }
}

///|
test "sp-3）大整数与有理数：> 2^53 精确保留；辗转相除比较不溢出" {
  let text = tr_base_spec() +
    ",\"container\":{\"file_size\":{\"min\":9007199254740993}},\"video\":{\"frame_rates\":[\"9223372036854775807/1\",\"-1/2\"]}}"
  let spec = match @spec.parse_spec(text) {
    Err(e) => {
      assert_true(false, msg="sp-3 parse：\{e}")
      return
    }
    Ok(s) => s
  }
  assert_eq(
    spec.container.unwrap().file_size.unwrap().min,
    Some(9007199254740993L),
  )
  let fr = spec.video.unwrap().frame_rates.unwrap()
  assert_eq(fr[0].num, 9223372036854775807L)
  assert_eq(fr[1].num, -1L)
  assert_eq(fr[1].den, 2L)
  // 辗转比较：2^62/1 与 2^61/1 × 比较不溢出；1/3 < 1/2；-1/2 < 1/3；30000/1001 ≠ 30/1；1000/1000 = 1/1
  let report = tr_report(container=Isobmff(["isom"]), tracks=[
    tr_video(
      codec="h264",
      codec_id="avc1",
      width=1920,
      height=1080,
      frame_rate=tr_rat(9223372036854775807L, 1L),
      bit_depth=8,
      chroma=Yuv420,
    ),
  ])
  let r = @spec.check_report(spec, report)
  let fr_rule = r.checks.filter(fn(c) { c.rule_id == "video.frame_rates" })[0]
  assert_true(fr_rule.passed)
  assert_eq(fr_rule.actual, Some("9223372036854775807/1"))
  assert_eq(fr_rule.expected, "9223372036854775807/1 | -1/2")
}

// ---------- ② check ----------

///|
test "sp-4）帧率精确：30000/1001 命中自身、不命中 30/1；30/1 的报告不命中 30000/1001" {
  let s1 = @spec.parse_spec(
    tr_base_spec() + ",\"video\":{\"frame_rates\":[\"30000/1001\"]}}",
  ).unwrap()
  let s2 = @spec.parse_spec(
    tr_base_spec() + ",\"video\":{\"frame_rates\":[\"30/1\"]}}",
  ).unwrap()
  let r_ntsc = tr_report(container=Isobmff(["isom"]), tracks=[
    tr_video(
      codec="h264",
      codec_id="avc1",
      width=1920,
      height=1080,
      frame_rate=tr_rat(30000L, 1001L),
      bit_depth=8,
      chroma=Yuv420,
    ),
  ])
  let r_30 = tr_report(container=Isobmff(["isom"]), tracks=[
    tr_video(
      codec="h264",
      codec_id="avc1",
      width=1920,
      height=1080,
      frame_rate=tr_rat(30L, 1L),
      bit_depth=8,
      chroma=Yuv420,
    ),
  ])
  let a = @spec.check_report(s1, r_ntsc, path="a.mov")
  assert_true(a.passed)
  assert_eq(a.passed_count, 1)
  assert_eq(a.failed_count, 0)
  assert_eq(a.path, "a.mov")
  let b = @spec.check_report(s2, r_ntsc)
  assert_false(b.passed)
  assert_eq(b.failed_count, 1)
  assert_eq(b.checks[0].rule_id, "video.frame_rates")
  assert_eq(b.checks[0].actual, Some("30000/1001"))
  assert_eq(b.checks[0].expected, "30/1")
  assert_false(@spec.check_report(s1, r_30).passed)
  assert_true(@spec.check_report(s2, r_30).passed)
}

///|
test "sp-5）缺轨 track_present 未通过（actual null）；缺证 None 未通过；零违规 passed（非空规范被报告全满足）" {
  let s = match
    @spec.parse_spec(
      tr_base_spec() +
      ",\"track_counts\":{\"audio\":{\"min\":1}},\"video\":{\"width\":{\"min\":1920}},\"audio\":{\"codecs\":[\"aac\"]},\"subtitle\":{\"codecs\":[\"tx3g\"]},\"timecode\":{\"mxf_drop_frame\":false},\"container\":{\"duration_sec\":{\"min\":\"1/1\",\"max\":\"3600/1\"}},\"tags_required\":[\"software\"],\"chapters_required\":true}",
    ) {
    Err(e) => {
      assert_true(false, msg="sp-5 parse：\{e}")
      return
    }
    Ok(s) => s
  }
  let empty = tr_report(container=Isobmff(["isom"]), tracks=[])
  let r = @spec.check_report(s, empty)
  assert_false(r.passed)
  let ids = r.checks.map(fn(c) { c.rule_id })
  assert_true(ids.contains("track_counts.audio"))
  assert_true(ids.contains("video.track_present"))
  assert_true(ids.contains("audio.track_present"))
  assert_true(ids.contains("subtitle.track_present"))
  assert_true(ids.contains("timecode.track_present"))
  for c in r.checks {
    if c.field == "track_present" {
      assert_false(c.passed)
      assert_eq(c.actual, None)
      assert_eq(c.expected, "≥1")
    }
  }
  // 缺证：帧率 None → actual null 未通过；标签无 software → null；无章节 → chapters 未通过
  let nov = tr_video(
    codec="h264",
    codec_id="avc1",
    width=1920,
    height=1080,
    frame_rate=tr_rat(25L, 1L),
    bit_depth=8,
    chroma=Yuv420,
  )
  let nov_none = @moodiainfo.Video({ ..nov_match(nov), frame_rate: None, })
  let rep2 = tr_report(container=Isobmff(["isom"]), tracks=[nov_none])
  let s2 = @spec.parse_spec(
    tr_base_spec() +
    ",\"video\":{\"frame_rates\":[\"25/1\"]},\"tags_required\":[\"software\"],\"chapters_required\":true}",
  ).unwrap()
  let r2 = @spec.check_report(s2, rep2)
  let fr = r2.checks.filter(fn(c) { c.rule_id == "video.frame_rates" })[0]
  assert_false(fr.passed)
  assert_eq(fr.actual, None)
  let tg = r2.checks.filter(fn(c) { c.rule_id == "tags.required" })[0]
  assert_eq(tg.actual, None)
  assert_false(tg.passed)
  let ch = r2.checks.filter(fn(c) { c.rule_id == "chapters.required" })[0]
  assert_eq(ch.actual, Some("0"))
  assert_false(ch.passed)
  // 零违规：规范须至少一条约束（全空的规范由 sp-12 在解析时拒绝），这里给空报告能全部满足的两条
  let none = @spec.parse_spec(
    tr_base_spec() +
    ",\"track_counts\":{\"video\":{\"max\":0}},\"chapters_required\":false}",
  ).unwrap()
  let r3 = @spec.check_report(none, empty)
  assert_true(r3.passed)
  assert_eq(r3.passed_count, 2)
  assert_eq(r3.failed_count, 0)
}

///|
fn nov_match(t : @moodiainfo.Track) -> @moodiainfo.VideoTrack {
  match t {
    @moodiainfo.Video(v) => v
    _ => abort("not video")
  }
}

///|
test "sp-6）HDR10 三元组 + full_range + static_hdr_required；缺 static_hdr 未通过（actual absent）" {
  let s = match
    @spec.parse_spec(
      tr_base_spec() +
      ",\"video\":{\"color_primaries\":[9],\"color_transfers\":[16],\"color_matrices\":[9],\"color_full_range\":false,\"static_hdr_required\":true}}",
    ) {
    Err(e) => {
      assert_true(false, msg="sp-6 parse：\{e}")
      return
    }
    Ok(s) => s
  }
  let base = tr_video(
    codec="hevc",
    codec_id="hvc1",
    width=3840,
    height=2160,
    frame_rate=tr_rat(24L, 1L),
    bit_depth=10,
    chroma=Yuv420,
  )
  let v = nov_match(base)
  let with_hdr = @moodiainfo.Video({
    ..v,
    color: Some({
      primaries: Some(9),
      transfer: Some(16),
      matrix: Some(9),
      full_range: Some(false),
    }),
    static_hdr: Some({
      max_cll: Some(1000L),
      max_fall: Some(400L),
      mastering: None,
    }),
  })
  let r = @spec.check_report(
    s,
    tr_report(container=Matroska("matroska"), tracks=[with_hdr]),
  )
  assert_true(
    r.passed,
    msg=r.checks
      .filter(fn(c) { c.passed == false })
      .map(fn(c) { c.rule_id })
      .join(","),
  )
  assert_eq(r.passed_count, 5)
  // 缺 HDR：color 全缺 → 三条 null 未通过；static_hdr absent 未通过
  let r2 = @spec.check_report(
    s,
    tr_report(container=Matroska("matroska"), tracks=[base]),
  )
  assert_false(r2.passed)
  assert_eq(r2.failed_count, 5)
  let hdr = r2.checks.filter(fn(c) { c.rule_id == "video.static_hdr_required" })[0]
  assert_eq(hdr.actual, Some("absent"))
  assert_eq(hdr.expected, "present")
  let cp = r2.checks.filter(fn(c) { c.rule_id == "video.color_primaries" })[0]
  assert_eq(cp.actual, None)
  // scope=first：两条轨只检首条
  let sf = @spec.parse_spec(
    tr_base_spec() + ",\"video\":{\"scope\":\"first\",\"bit_depths\":[10]}}",
  ).unwrap()
  let ok = tr_video(
    codec="hevc",
    codec_id="hvc1",
    width=3840,
    height=2160,
    frame_rate=tr_rat(24L, 1L),
    bit_depth=10,
    chroma=Yuv420,
  )
  let bad = tr_video(
    codec="hevc",
    codec_id="hvc1",
    width=3840,
    height=2160,
    frame_rate=tr_rat(24L, 1L),
    bit_depth=8,
    chroma=Yuv420,
  )
  assert_true(
    @spec.check_report(
      sf,
      tr_report(container=Matroska("matroska"), tracks=[ok, bad]),
    ).passed,
  )
  let sa = @spec.parse_spec(
    tr_base_spec() + ",\"video\":{\"bit_depths\":[10]}}",
  ).unwrap()
  let multi = @spec.check_report(
    sa,
    tr_report(container=Matroska("matroska"), tracks=[ok, bad]),
  )
  assert_false(multi.passed)
  assert_eq(multi.checks[0].actual, Some("10; 8"))
}

///|
test "sp-7）MXF 时间码：drop_frame 全段一致才判；edit_rate 精确；无 MXF 段 → null 未通过" {
  let s = @spec.parse_spec(
    tr_base_spec() +
    ",\"timecode\":{\"codecs\":[\"tmcd\"],\"mxf_drop_frame\":true,\"mxf_edit_rates\":[\"30000/1001\"]}}",
  ).unwrap()
  let good = tr_timecode(edit_rate=tr_rat(30000L, 1001L), drop_frame=true)
  let r = @spec.check_report(s, tr_report(container=Mxf, tracks=[good]))
  assert_true(
    r.passed,
    msg=r.checks
      .filter(fn(c) { c.passed == false })
      .map(fn(c) { c.rule_id + ":" + c.actual.unwrap_or("null") })
      .join(","),
  )
  assert_eq(r.passed_count, 3)
  let ndf = tr_timecode(edit_rate=tr_rat(25L, 1L), drop_frame=false)
  let r2 = @spec.check_report(s, tr_report(container=Mxf, tracks=[ndf]))
  assert_false(r2.passed)
  assert_eq(r2.failed_count, 2)
  let df = r2.checks.filter(fn(c) { c.rule_id == "timecode.mxf_drop_frame" })[0]
  assert_eq(df.actual, Some("false"))
  assert_eq(df.expected, "true")
  let er = r2.checks.filter(fn(c) { c.rule_id == "timecode.mxf_edit_rates" })[0]
  assert_eq(er.actual, Some("25/1"))
  let mut no_mxf = tr_timecode(edit_rate=tr_rat(30000L, 1001L), drop_frame=true)
  no_mxf = match no_mxf {
    @moodiainfo.Timecode(x) => @moodiainfo.Timecode({ ..x, mxf: None, })
    _ => abort("not tc")
  }
  let r3 = @spec.check_report(s, tr_report(container=Mxf, tracks=[no_mxf]))
  let df3 = r3.checks.filter(fn(c) { c.rule_id == "timecode.mxf_drop_frame" })[0]
  assert_eq(df3.actual, None)
  assert_false(df3.passed)
}

///|
test "sp-8）to_json 契约：schema_version=报告 1.7、spec_version、actual null、passed 布尔" {
  let s = @spec.parse_spec(
    tr_base_spec() +
    ",\"track_counts\":{\"video\":{\"min\":1}},\"video\":{\"width\":{\"min\":1}}}",
  ).unwrap()
  let r = @spec.check_report(
    s,
    tr_report(container=Isobmff(["isom"]), tracks=[]),
    path="p.mov",
  )
  let j = r.to_json_string()
  assert_true(j.contains("\"schema_version\": \"1.7\""))
  assert_true(j.contains("\"spec_version\": \"1.0.0\""))
  assert_true(j.contains("\"spec_id\": \"t\""))
  assert_true(j.contains("\"path\": \"p.mov\""))
  assert_true(j.contains("\"passed\": false"))
  assert_true(j.contains("\"actual\": null"), msg=j)
  assert_true(j.contains("\"rule_id\": \"track_counts.video\""))
  assert_true(j.contains("\"rule_id\": \"video.track_present\""))
  assert_true(j.contains("\"actual\": \"0\""))
  assert_eq(r.failed_count, 2)
  assert_eq(r.schema_version, @moodiainfo.schema_version)
}

///|
test "sp-9）check_batch：一过一挂 → passed false、1/1；空列表 → passed false、file_count 0" {
  let s = @spec.parse_spec(
    tr_base_spec() + ",\"container\":{\"kinds\":[\"isobmff\"]}}",
  ).unwrap()
  let ok = tr_report(container=Isobmff(["isom"]), tracks=[])
  let bad = tr_report(container=Mxf, tracks=[])
  let b = @spec.check_batch(s, [("a", ok), ("b", bad)])
  assert_false(b.passed)
  assert_eq(b.file_count, 2)
  assert_eq(b.passed_count, 1)
  assert_eq(b.failed_count, 1)
  assert_eq(b.results.length(), 2)
  assert_eq(b.results[0].path, "a")
  assert_true(b.to_json_string().contains("\"file_count\": 2"))
  let e = @spec.check_batch(s, [])
  assert_false(e.passed)
  assert_eq(e.file_count, 0)
  let all_ok = @spec.check_batch(s, [("a", ok), ("b", ok)])
  assert_true(all_ok.passed)
}

// ---------- ③ compare ----------

///|
test "sp-10）compare：完全一致；同值异分母时长等价；轨增减 / 标签 / 章节 / 色彩 / > 2^53 差异" {
  let a = tr_report(container=Isobmff(["isom"]), tracks=[
    tr_video(
      codec="h264",
      codec_id="avc1",
      width=1920,
      height=1080,
      frame_rate=tr_rat(24000L, 1001L),
      bit_depth=8,
      chroma=Yuv420,
    ),
    tr_audio(codec="aac", rate=48000, depth=16, channels=2),
  ])
  let same = @spec.compare_reports("l", a, "r", a)
  assert_true(same.identical)
  assert_eq(same.diff_count, 0)
  assert_true(same.equal_count > 20)
  assert_eq(same.left_path, "l")
  assert_eq(same.schema_version, @moodiainfo.schema_version)
  // 同值异分母时长：容器时长 24000/1001 vs 48000/2002 → duration identical，但展示文本不同
  let b = { ..a, duration: Some(tr_dur(48000L, 2002L)), }
  let d = @spec.compare_reports("l", a, "r", b)
  let dur = d.entries.filter(fn(e) { e.path == "duration" })[0]
  assert_true(dur.identical)
  assert_eq(dur.left, Some("24000/1001"))
  assert_eq(dur.right, Some("48000/2002"))
  // 轨增减：右多一条音轨 → audio[1] 差异 + track_counts.audio 差异
  let c = {
    ..a,
    tracks: [
      a.tracks[0],
      a.tracks[1],
      tr_audio(codec="aac", rate=44100, depth=16, channels=2),
    ],
  }
  let d2 = @spec.compare_reports("l", a, "r", c)
  assert_false(d2.identical)
  assert_eq(
    d2.entries.filter(fn(e) { e.path == "track_counts.audio" })[0].right,
    Some("2"),
  )
  assert_eq(
    d2.entries.filter(fn(e) { e.path == "audio[1]" })[0].right,
    Some("present"),
  )
  assert_eq(d2.entries.filter(fn(e) { e.path == "audio[1]" })[0].left, None)
  // 标签 / 章节 / 色彩 / 文件大小
  let va = nov_match(a.tracks[0])
  let e = {
    ..a,
    tags: [{ key: "software", value: "x", }],
    chapters: [
      { title: Some("ch1"), start: tr_dur(0L, 1L), end: Some(tr_dur(10L, 1L)), },
    ],
    file_size: 9007199254740993L,
    tracks: [
      @moodiainfo.Video({
        ..va,
        color: Some({
          primaries: Some(1),
          transfer: Some(1),
          matrix: Some(1),
          full_range: None,
        }),
      }),
      a.tracks[1],
    ],
  }
  let d3 = @spec.compare_reports("l", a, "r", e)
  let paths = d3.entries
    .filter(fn(x) { x.identical == false })
    .map(fn(x) { x.path })
  assert_eq(paths, [
    "file_size", "video[0].color.primaries", "video[0].color.transfer", "video[0].color.matrix",
    "tags.software", "chapters.count", "chapters[0]",
  ])
  let fs = d3.entries.filter(fn(x) { x.path == "file_size" })[0]
  assert_eq(fs.right, Some("9007199254740993"))
  // 右侧时长缺证 → 不等价
  let f = { ..a, duration: None, }
  assert_false(
    @spec.compare_reports("l", a, "r", f).entries.filter(fn(x) {
      x.path == "duration"
    })[0].identical,
  )
  // to_json 契约
  let j = d3.to_json_string()
  assert_true(j.contains("\"identical\": false"))
  assert_true(j.contains("\"left_path\": \"l\""))
  assert_true(j.contains("\"path\": \"file_size\""))
  assert_true(j.contains("\"left\": \"123456789\""))
  assert_true(j.contains("\"right\": \"9007199254740993\""))
}

// ---------- ④ native 盘上契约 ----------

///|
/// 迷你 JSON Schema 结构校验（只支持本 schema 用到的子集：type / properties / required / additionalProperties /
/// items / enum / const / minLength / minItems / uniqueItems / minimum / maximum / $ref → #/$defs/x / 两个固定 pattern）
#cfg(target="native")
fn sd_validate(
  schema : @json.Json,
  defs : Map[String, @json.Json],
  node : @json.Json,
  value : @json.Json,
  path : String,
  errs : Array[String],
) -> Unit {
  // $ref 先解
  let node = match node {
    @json.Json::Object(m) =>
      match m.get("$ref") {
        Some(@json.Json::String(r)) =>
          if r.has_prefix("#/$defs/") {
            defs.get(r[8:].to_owned()).unwrap()
          } else {
            errs.push("\{path}: 不支持的 $ref \{r}")
            node
          }
        _ => node
      }
    _ => node
  }
  let obj = match node {
    @json.Json::Object(m) => m
    _ => {
      errs.push("\{path}: schema 节点不是对象")
      return
    }
  }
  match obj.get("type") {
    Some(@json.Json::String(t)) =>
      match (t, value) {
        ("object", @json.Json::Object(_)) => ()
        ("array", @json.Json::Array(_)) => ()
        ("string", @json.Json::String(_)) => ()
        ("boolean", @json.Json::True) => ()
        ("boolean", @json.Json::False) => ()
        ("integer", @json.Json::Number(x, ..)) =>
          if !(x == x.floor() &&
            x >= -9007199254740992.0 &&
            x <= 9007199254740992.0) {
            errs.push("\{path}: 类型应为 integer")
          }
        (_, _) => errs.push("\{path}: 类型应为 \{t}")
      }
    _ => ()
  }
  match obj.get("const") {
    Some(c) =>
      if c != value {
        errs.push("\{path}: 须等于常量 \{c.stringify()}")
      }
    None => ()
  }
  match obj.get("enum") {
    Some(@json.Json::Array(items)) => {
      let mut hit = false
      for it in items {
        if it == value {
          hit = true
        }
      }
      if !hit {
        errs.push("\{path}: 不在枚举内")
      }
    }
    _ => ()
  }
  match (obj.get("minLength"), value) {
    (Some(@json.Json::Number(r, ..)), @json.Json::String(s)) =>
      if s.length() < r.to_int() {
        errs.push("\{path}: 长度 < \{r}")
      }
    _ => ()
  }
  match (obj.get("minimum"), value) {
    (Some(@json.Json::Number(r, ..)), @json.Json::Number(v, ..)) =>
      if v < r {
        errs.push("\{path}: 小于 \{r}")
      }
    _ => ()
  }
  match obj.get("pattern") {
    Some(@json.Json::String(p)) =>
      match value {
        @json.Json::String(s) =>
          if p == "^[0-9]+(\\.[0-9]+){0,2}$" {
            let ok = sd_is_version(s)
            if !ok {
              errs.push("\{path}: 不匹配 \{p}")
            }
          } else if p == "^-?[0-9]+/[0-9]+$" {
            let ok = sd_is_rat(s)
            if !ok {
              errs.push("\{path}: 不匹配 \{p}")
            }
          } else {
            errs.push("\{path}: 不支持的 pattern \{p}")
          }
        _ => ()
      }
    _ => ()
  }
  match value {
    @json.Json::Object(vm) => {
      match obj.get("required") {
        Some(@json.Json::Array(req)) =>
          for r in req {
            match r {
              @json.Json::String(k) =>
                if !(vm.get(k) is Some(_)) {
                  errs.push("\{path}: 缺必填键 \{k}")
                }
              _ => ()
            }
          }
        _ => ()
      }
      let props = match obj.get("properties") {
        Some(@json.Json::Object(p)) => Some(p)
        _ => None
      }
      match obj.get("minProperties") {
        Some(@json.Json::Number(r, ..)) =>
          if vm.length() < r.to_int() {
            errs.push("\{path}: 对象至少 \{r} 个键")
          }
        _ => ()
      }
      for k, v in vm.iter2() {
        let sub = match props {
          Some(p) => p.get(k)
          None => None
        }
        match sub {
          Some(s) => sd_validate(schema, defs, s, v, "\{path}.\{k}", errs)
          None =>
            match obj.get("additionalProperties") {
              Some(@json.Json::False) => errs.push("\{path}: 未知键 \{k}")
              _ => ()
            }
        }
      }
    }
    @json.Json::Array(arr) => {
      match obj.get("minItems") {
        Some(@json.Json::Number(r, ..)) =>
          if arr.length() < r.to_int() {
            errs.push("\{path}: 数组至少 \{r} 项")
          }
        _ => ()
      }
      match obj.get("uniqueItems") {
        Some(@json.Json::True) =>
          for i in 0..<arr.length() {
            for j in 0..<i {
              if arr[i] == arr[j] {
                errs.push("\{path}: 数组元素重复")
              }
            }
          }
        _ => ()
      }
      match obj.get("items") {
        Some(it) =>
          for i, v in arr {
            sd_validate(schema, defs, it, v, "\{path}[\{i}]", errs)
          }
        None => ()
      }
    }
    _ => ()
  }
}

///|
#cfg(target="native")
fn sd_is_version(s : String) -> Bool {
  let parts = s.split(".").collect()
  if parts.length() < 2 || parts.length() > 3 {
    return false
  }
  for p in parts {
    if p.length() == 0 {
      return false
    }
    for ch in p {
      if ch < '0' || ch > '9' {
        return false
      }
    }
  }
  true
}

///|
#cfg(target="native")
fn sd_is_rat(s : String) -> Bool {
  let parts = s.split("/").collect()
  if parts.length() != 2 {
    return false
  }
  let num = parts[0]
  let start = if num.length() > 0 && num[0] == '-' { 1 } else { 0 }
  if start >= num.length() {
    return false
  }
  for i = start; i < num.length(); i = i + 1 {
    if num[i] < '0' || num[i] > '9' {
      return false
    }
  }
  let den = parts[1]
  if den.length() == 0 {
    return false
  }
  for i = 0; i < den.length(); i = i + 1 {
    if den[i] < '0' || den[i] > '9' {
      return false
    }
  }
  true
}

///|
#cfg(target="native")
async fn sd_read(path : String) -> String {
  let text = @fs.read_text(path)
  assert_true(
    text.length() > 0,
    msg="读不到 \{path}（工作目录应为仓库根）",
  )
  text
}

///|
#cfg(target="native")
async test "sp-11）native：盘上 schema 合法 Draft 2020-12；5 份规范 parse 往返 + 结构校验；匹配 / 违规 Report 逐份 PASS / FAIL" {
  let schema_text = sd_read("schema/delivery-spec.schema.json")
  let schema = @json.parse(schema_text)
  guard schema is @json.Json::Object(sm) else { abort("schema 须是对象") }
  assert_eq(
    sm.get("$schema"),
    Some(@json.Json::string("https://json-schema.org/draft/2020-12/schema")),
  )
  let defs = match sm.get("$defs") {
    Some(@json.Json::Object(d)) => d
    _ => abort("schema 缺 $defs")
  }
  let names = [
    "post_prores_422hq_hd", "uhd_hdr10_hevc_master", "broadcast_mxf_op1a_hd", "web_streaming_mp4_h264_aac",
    "audio_bwf_48k24b",
  ]
  let prores = tr_video(
    codec="prores",
    codec_id="apch",
    width=1920,
    height=1080,
    frame_rate=tr_rat(24000L, 1001L),
    bit_depth=10,
    chroma=Yuv422,
  )
  let hevc = tr_video(
    codec="hevc",
    codec_id="hvc1",
    width=3840,
    height=2160,
    frame_rate=tr_rat(24L, 1L),
    bit_depth=10,
    chroma=Yuv420,
  )
  let hevc_hdr = @moodiainfo.Video({
    ..nov_match(hevc),
    color: Some({
      primaries: Some(9),
      transfer: Some(16),
      matrix: Some(9),
      full_range: Some(false),
    }),
    static_hdr: Some({
      max_cll: Some(1000L),
      max_fall: Some(400L),
      mastering: None,
    }),
  })
  let pcm24 = fn(rate : Int32) {
    tr_audio(codec="pcm_s24le", rate~, depth=24, channels=2)
  }
  let x264 = tr_video(
    codec="h264",
    codec_id="avc1",
    width=1920,
    height=1080,
    frame_rate=tr_rat(30L, 1L),
    bit_depth=8,
    chroma=Yuv420,
  )
  let good_bad : Array[(String, @moodiainfo.Report, @moodiainfo.Report)] = [
    (
      "post_prores_422hq_hd",
      tr_report(container=Isobmff(["qt  "]), tracks=[prores, pcm24(48000)]),
      tr_report(container=Isobmff(["qt  "]), tracks=[x264, pcm24(48000)]),
    ),
    (
      "uhd_hdr10_hevc_master",
      tr_report(container=Matroska("matroska"), tracks=[hevc_hdr]),
      tr_report(container=Matroska("matroska"), tracks=[hevc]),
    ),
    (
      "broadcast_mxf_op1a_hd",
      tr_report(container=Mxf, tracks=[
        tr_video(
          codec="mpeg2video",
          codec_id="mpeg2",
          width=1920,
          height=1080,
          frame_rate=tr_rat(25L, 1L),
          bit_depth=8,
          chroma=Yuv422,
        ),
        pcm24(48000),
        tr_timecode(edit_rate=tr_rat(25L, 1L), drop_frame=false),
      ]),
      tr_report(container=Mxf, tracks=[
        tr_video(
          codec="mpeg2video",
          codec_id="mpeg2",
          width=1920,
          height=1080,
          frame_rate=tr_rat(25L, 1L),
          bit_depth=8,
          chroma=Yuv422,
        ),
        pcm24(48000),
      ]),
    ),
    (
      "web_streaming_mp4_h264_aac",
      tr_report(container=Isobmff(["isom"]), tracks=[
        x264,
        tr_audio(codec="aac", rate=44100, depth=16, channels=2),
      ]),
      tr_report(container=Isobmff(["isom"]), tracks=[
        x264,
        tr_audio(codec="aac", rate=44100, depth=16, channels=2),
        tr_audio(codec="aac", rate=48000, depth=16, channels=2),
      ]),
    ),
    (
      "audio_bwf_48k24b",
      tr_report(container=Riff("WAVE"), tracks=[pcm24(48000)]),
      tr_report(container=Riff("WAVE"), tracks=[pcm24(44100)]),
    ),
  ]
  for (name, good, bad) in good_bad {
    assert_true(names.contains(name))
    let text = sd_read("specs/\{name}.json")
    let spec = match @spec.parse_spec(text) {
      Err(e) => {
        assert_true(false, msg="\{name}: \{e}")
        return
      }
      Ok(s) => s
    }
    assert_eq(spec.id, name)
    // 往返一致
    let once = spec.to_json_string()
    assert_eq(@spec.parse_spec(once).unwrap().to_json_string(), once)
    // 结构校验：原文件与 to_json 产物都过 schema
    let errs : Array[String] = []
    sd_validate(schema, defs, schema, @json.parse(text), name, errs)
    sd_validate(
      schema,
      defs,
      schema,
      @json.parse(once),
      name + "(to_json)",
      errs,
    )
    assert_eq(errs, [], msg="\{name}: \{errs.join("; ")}")
    // 反例：未知键被 schema 拒
    let bad_errs : Array[String] = []
    sd_validate(
      schema,
      defs,
      schema,
      @json.parse(tr_base_spec() + ",\"typo\":1}"),
      "typo",
      bad_errs,
    )
    assert_eq(bad_errs.length(), 1)
    // 匹配 → PASS；违规 → FAIL
    let ok = @spec.check_report(spec, good, path=good_bad_name(name))
    assert_true(
      ok.passed,
      msg="\{name}: 未通过项 \{ok.checks.filter(fn(c) { c.passed == false }).map(fn(c) { c.rule_id + "(" + c.field + ") exp=" + c.expected + " act=" + c.actual.unwrap_or("null") }).join("; ")}",
    )
    assert_true(
      ok.passed_count >= 3,
      msg="\{name}: 通过项数 \{ok.passed_count}",
    )
    let ng = @spec.check_report(spec, bad, path=good_bad_name(name))
    assert_false(ng.passed, msg="\{name}: 违规报告不应通过")
    assert_true(ng.failed_count >= 1)
  }
}

///|
#cfg(target="native")
fn good_bad_name(name : String) -> String {
  "\{name}/sample"
}

///|
test "sp-13）容器 kind 表：只识别的新容器（JPEG 2000 / SubRip / ASS / WebVTT）与报告 JSON 的 container.kind 同表" {
  let cases = [
    (@moodiainfo.Jpeg2000, "jpeg2000"),
    (@moodiainfo.Subrip, "subrip"),
    (@moodiainfo.Ass, "ass"),
    (@moodiainfo.WebVtt, "webvtt"),
  ]
  for c in cases {
    let (container, want) = c
    assert_eq(@spec.container_kind(container), want)
    let report : @moodiainfo.Report = {
      container,
      file_size: 0L,
      duration: None,
      bitrate: None,
      profile: None,
      is_streamable: None,
      created: None,
      modified: None,
      tags: [],
      tracks: [],
      chapters: [],
      header_size: None,
      data_size: None,
      footer_size: None,
      stream_size: None,
      container_version: None,
      bitrate_mode: None,
    }
    assert_true(
      report.to_json_string(indent=0).contains("\"kind\":\"\{want}\""),
      msg=want,
    )
  }
}

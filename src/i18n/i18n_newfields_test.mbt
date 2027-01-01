///|
// schema 1.1–1.4 的 31 个新字段在本地化文本里的读取：只测「Report → 文本」这一步，Report 直接构造
//（与 i18n_test.mbt 的 probe 口径分工）。口径：字节数带单位（bytes / 字节）、布尔 true / false、码率模式原值、
// 其余整数与字串原值；None → 整行省略。

///|
fn nf_v() -> @moodiainfo.VideoTrack {
  {
    id: 1,
    codec: Some("h264"),
    codec_id: Some("avc1"),
    title: None,
    language: None,
    duration: None,
    playback_duration: None,
    bitrate: None,
    width: 1920,
    height: 1080,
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
    ref_frames: Some(4),
    matrix_default: Some(true),
    default: Some(true),
    alternate_group: Some(2),
    stream_size: Some(5000000L),
    cabac: Some(true),
    forced: Some(false),
    bitrate_mode: Some("vbr"),
    mpeg2_gop_timecode: Some("01:02:03:04"),
    mpeg2_first_gop_closed: Some(false),
    vbv_buffer_size: None,
    mpeg2_gop_length: None,
    mpeg2_b_frames: None,
    stored_width: None,
    stored_height: None,
    mxf_wrapping: None,
    first_packet_order: None,
  }
}

///|
fn nf_a() -> @moodiainfo.AudioTrack {
  {
    id: 2,
    codec: Some("mp3"),
    codec_id: None,
    title: None,
    language: None,
    duration: None,
    playback_duration: None,
    bitrate: None,
    channels: Some(2),
    sample_rate: Some(44100),
    bit_depth: None,
    samples: None,
    created: None,
    modified: None,
    default: Some(true),
    alternate_group: Some(2),
    stream_size: Some(16000L),
    ac3_acmod: Some(7),
    ac3_lfeon: Some(true),
    ac3_bsid: Some(6),
    mp3_version: Some(1),
    mp3_layer: Some(3),
    aac_profile: Some(2),
    samples_per_frame: Some(1152),
    block_align: Some(576),
    aac_object_type: Some(2),
    sbr: Some(false),
    bitrate_mode: Some("cbr"),
    encoder: Some("Lavc63.1."),
    ac3_service_kind: None,
    mxf_wrapping: None,
    first_packet_order: None,
  }
}

///|
fn nf_report(minimal~ : Bool = false) -> @moodiainfo.Report {
  {
    container: @moodiainfo.Matroska("matroska"),
    file_size: 100L,
    duration: None,
    bitrate: None,
    profile: None,
    is_streamable: None,
    created: None,
    modified: None,
    tags: [],
    tracks: if minimal {
      []
    } else {
      [Video(nf_v()), Audio(nf_a())]
    },
    chapters: [],
    header_size: if minimal {
      None
    } else {
      Some(4096L)
    },
    data_size: if minimal {
      None
    } else {
      Some(90L)
    },
    footer_size: if minimal {
      None
    } else {
      Some(0L)
    },
    stream_size: if minimal {
      None
    } else {
      Some(95904L)
    },
    container_version: if minimal {
      None
    } else {
      Some("4")
    },
    bitrate_mode: if minimal {
      None
    } else {
      Some("vbr")
    },
  }
}

///|
/// 取渲染文本里以 `label` 开头的那一行（含值）；找不到返回空串
fn nf_line(text : String, label : String) -> String {
  for line in text.split("\n") {
    if line.trim_start().has_prefix(label) {
      return line.trim().to_owned()
    }
  }
  ""
}

///|
test "新字段·本地化：容器级 6 个在英文 / 中文文本里各有一行，字节带单位、码率模式原值" {
  let en = @i18n.render_text_localized(nf_report(), @i18n.En)
  let zh = @i18n.render_text_localized(nf_report(), @i18n.Zh)
  assert_true(nf_line(en, "Container version").has_suffix("4"), msg=en)
  assert_true(nf_line(zh, "容器版本").has_suffix("4"), msg=zh)
  assert_true(nf_line(en, "Header size").has_suffix("4096 bytes"), msg=en)
  assert_true(nf_line(zh, "文件头大小").has_suffix("4096 字节"), msg=zh)
  assert_true(nf_line(en, "Data size").has_suffix("90 bytes"), msg=en)
  assert_true(nf_line(en, "Footer size").has_suffix("0 bytes"), msg=en)
  assert_true(nf_line(en, "Stream size").has_suffix("95904 bytes"), msg=en)
  assert_true(nf_line(zh, "结构字节数").has_suffix("95904 字节"), msg=zh)
  assert_true(nf_line(en, "Bitrate mode").has_suffix("vbr"), msg=en)
  assert_true(nf_line(zh, "码率模式").has_suffix("vbr"), msg=zh)
}

///|
test "新字段·本地化：视频轨 10 个（参考帧 / 缺省量化矩阵 / 默认轨 / 备用组 / 流字节数 / CABAC / 强制 / 码率模式 / 首 GOP 时间码 / 首 GOP 闭合）" {
  let en = @i18n.render_text_localized(nf_report(), @i18n.En)
  let zh = @i18n.render_text_localized(nf_report(), @i18n.Zh)
  assert_true(nf_line(en, "Reference frames").has_suffix("4"), msg=en)
  assert_true(nf_line(zh, "参考帧数").has_suffix("4"), msg=zh)
  assert_true(
    nf_line(en, "Default quantizer matrix").has_suffix("true"),
    msg=en,
  )
  assert_true(nf_line(en, "Default track").has_suffix("true"), msg=en)
  assert_true(nf_line(zh, "默认轨").has_suffix("true"), msg=zh)
  assert_true(nf_line(en, "Alternate group").has_suffix("2"), msg=en)
  assert_true(nf_line(en, "CABAC").has_suffix("true"), msg=en)
  assert_true(nf_line(zh, "CABAC").has_suffix("true"), msg=zh)
  assert_true(nf_line(en, "Forced").has_suffix("false"), msg=en)
  assert_true(
    nf_line(en, "First GOP timecode").has_suffix("01:02:03:04"),
    msg=en,
  )
  assert_true(
    nf_line(zh, "首个 GOP 时间码").has_suffix("01:02:03:04"),
    msg=zh,
  )
  assert_true(nf_line(en, "First GOP closed").has_suffix("false"), msg=en)
}

///|
test "新字段·本地化：音频轨 15 个（默认轨 / 备用组 / 流字节数 / AC-3 acmod·lfeon·bsid / MPEG 音频版本·层 / AAC profile·对象类型 / 每帧采样 / 块对齐 / SBR / 码率模式 / 编码器）" {
  let en = @i18n.render_text_localized(nf_report(), @i18n.En)
  let zh = @i18n.render_text_localized(nf_report(), @i18n.Zh)
  assert_true(nf_line(en, "AC-3 acmod").has_suffix("7"), msg=en)
  assert_true(nf_line(en, "AC-3 lfeon").has_suffix("true"), msg=en)
  assert_true(nf_line(en, "AC-3 bsid").has_suffix("6"), msg=en)
  assert_true(nf_line(en, "MPEG audio version").has_suffix("1"), msg=en)
  assert_true(nf_line(zh, "MPEG 音频版本").has_suffix("1"), msg=zh)
  assert_true(nf_line(en, "MPEG audio layer").has_suffix("3"), msg=en)
  assert_true(nf_line(en, "AAC profile").has_suffix("2"), msg=en)
  assert_true(nf_line(en, "AAC object type").has_suffix("2"), msg=en)
  assert_true(nf_line(en, "Samples per frame").has_suffix("1152"), msg=en)
  assert_true(nf_line(zh, "每帧采样数").has_suffix("1152"), msg=zh)
  assert_true(nf_line(en, "Block alignment").has_suffix("576 bytes"), msg=en)
  assert_true(nf_line(zh, "块对齐").has_suffix("576 字节"), msg=zh)
  assert_true(nf_line(en, "SBR").has_suffix("false"), msg=en)
  assert_true(nf_line(en, "Encoder").has_suffix("Lavc63.1."), msg=en)
  assert_true(nf_line(zh, "编码器").has_suffix("Lavc63.1."), msg=zh)
}

///|
test "新字段·本地化：最小报告全部 None → 相关行整体省略" {
  let en = @i18n.render_text_localized(nf_report(minimal=true), @i18n.En)
  let zh = @i18n.render_text_localized(nf_report(minimal=true), @i18n.Zh)
  for
    label in [
      "Container version", "Header size", "Data size", "Footer size", "Stream size",
      "Bitrate mode",
    ] {
    assert_eq(nf_line(en, label), "", msg="英文不应有 \{label}")
  }
  for
    label in [
      "容器版本", "文件头大小", "数据大小", "尾部大小", "结构字节数",
      "码率模式",
    ] {
    assert_eq(nf_line(zh, label), "", msg="中文不应有 \{label}")
  }
}

///|
test "新字段·本地化：supported_field_keys 含 25 个新键且 en / zh 都有标签" {
  let keys = @i18n.supported_field_keys()
  let want = [
    "ContainerVersion", "HeaderSize", "DataSize", "FooterSize", "StreamSize", "BitrateMode",
    "RefFrames", "MatrixDefault", "Default", "AlternateGroup", "Cabac", "Forced",
    "Mpeg2GopTimecode", "Mpeg2FirstGopClosed", "Ac3Acmod", "Ac3Lfeon", "Ac3Bsid",
    "MpegAudioVersion", "MpegAudioLayer", "AacProfile", "AacObjectType", "SamplesPerFrame",
    "BlockAlign", "Sbr", "Encoder",
  ]
  for w in want {
    assert_true(keys.contains(w), msg="缺 \{w}")
    assert_true(@i18n.field_label(@i18n.En, w) is Some(_), msg="英文缺 \{w}")
    assert_true(@i18n.field_label(@i18n.Zh, w) is Some(_), msg="中文缺 \{w}")
  }
}

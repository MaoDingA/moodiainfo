///|
// schema 1.1–1.4 的 31 个新字段在模板里的读取：本文件只测「Report → 文本」这一步，Report 直接构造
//（与 template_test.mbt「全部 Report 由 probe 从合成字节读出」的口径分工）。
// 口径：纯值不带单位；字节数 / 整数原值；布尔 true / false；码率模式 cbr / vbr 原值；GOP 时间码 HH:MM:SS:FF 原值；None → 空串。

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
    mpeg2_gop_timecode: Some("00:00:00:00"),
    mpeg2_first_gop_closed: Some(true),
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
fn nf_render(report : @moodiainfo.Report, tpl : String) -> String {
  // 编译不过（未知字段）时返回固定标记，让断言把它打出来，而不是 panic 中止整批
  match @template.format_with_template(report, tpl) {
    Ok(s) => s
    Err(e) => "ERR: \{e.to_string()}"
  }
}

///|
test "新字段·模板：容器级 6 个（版本 / 文件头 / 数据 / 尾部 / 结构字节数 / 码率模式）" {
  let out = nf_render(
    nf_report(),
    "General;%ContainerVersion%|%HeaderSize%|%DataSize%|%FooterSize%|%StreamSize%|%BitrateMode%",
  )
  assert_eq(out, "4|4096|90|0|95904|vbr")
}

///|
test "新字段·模板：视频轨 10 个（参考帧 / 缺省矩阵 / 默认 / 备用组 / 流字节 / CABAC / 强制 / 码率模式 / GOP 时间码 / 首 GOP 闭合）" {
  let out = nf_render(
    nf_report(),
    "Video;%RefFrames%|%MatrixDefault%|%Default%|%AlternateGroup%|%StreamSize%|%Cabac%|%Forced%|%BitrateMode%|%Mpeg2GopTimecode%|%Mpeg2FirstGopClosed%",
  )
  assert_eq(out, "4|true|true|2|5000000|true|false|vbr|00:00:00:00|true")
}

///|
test "新字段·模板：音频轨 15 个（默认 / 备用组 / 流字节 / AC-3 三项 / MPEG 版本与层 / AAC 两项 / 每帧采样 / 块对齐 / SBR / 码率模式 / 编码器）" {
  let out = nf_render(
    nf_report(),
    "Audio;%Default%|%AlternateGroup%|%StreamSize%|%Ac3Acmod%|%Ac3Lfeon%|%Ac3Bsid%|%MpegAudioVersion%|%MpegAudioLayer%|%AacProfile%|%AacObjectType%|%SamplesPerFrame%|%BlockAlign%|%Sbr%|%BitrateMode%|%Encoder%",
  )
  assert_eq(out, "true|2|16000|7|true|6|1|3|2|2|1152|576|false|cbr|Lavc63.1.")
}

///|
test "新字段·模板：最小报告全部 None → 全部空串（不补默认值）；无轨道的节不输出" {
  let g = nf_render(
    nf_report(minimal=true),
    "General;%ContainerVersion%|%HeaderSize%|%DataSize%|%FooterSize%|%StreamSize%|%BitrateMode%",
  )
  assert_eq(g, "|||||")
  assert_eq(nf_render(nf_report(minimal=true), "Video;%RefFrames%|%Cabac%"), "")
  assert_eq(nf_render(nf_report(minimal=true), "Audio;%Encoder%"), "")
}

///|
test "新字段·模板：supported_fields 含 25 个新字段名且编译接受、未知仍拒绝" {
  let f = @template.supported_fields()
  let want = [
    "ContainerVersion", "HeaderSize", "DataSize", "FooterSize", "StreamSize", "BitrateMode",
    "RefFrames", "MatrixDefault", "Default", "AlternateGroup", "Cabac", "Forced",
    "Mpeg2GopTimecode", "Mpeg2FirstGopClosed", "Ac3Acmod", "Ac3Lfeon", "Ac3Bsid",
    "MpegAudioVersion", "MpegAudioLayer", "AacProfile", "AacObjectType", "SamplesPerFrame",
    "BlockAlign", "Sbr", "Encoder",
  ]
  for w in want {
    assert_true(f.contains(w), msg="缺 \{w}")
  }
  assert_true(
    @template.compile_template("General;%NotAFieldV2%") is Err(_),
    msg="不在清单里的字段必须拒绝",
  )
}

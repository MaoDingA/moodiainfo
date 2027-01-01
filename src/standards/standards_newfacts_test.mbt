///|
// 六标准对 schema 1.2 / 1.3 新事实的映射测试：本文件只测「Report → XML」这一步，Report 直接构造
//（不是解析路径，与 standards_test.mbt「全部 Report 由 probe 从合成字节读出」的口径分工）。
// 三条口径：① 新事实有值 → 各标准出现对应元素 / 属性，NISO-MIX 的 formatVersion 读容器版本而不是 profile；
// ② 新事实全空 → 对应元素整个省略（不补默认值、不写空串）；③ 同一 Report 渲染两次逐字节相同。

///|
fn nf_duration(units~ : Int64, timescale~ : Int64) -> @moodiainfo.Duration {
  { units, timescale, }
}

///|
/// 富视频轨：schema 1.2 / 1.3 的全部可选字段都有值（1.0 / 1.1 的字段沿用既有值）
fn nf_video() -> @moodiainfo.VideoTrack {
  {
    id: 1,
    codec: Some("h264"),
    codec_id: Some("avc1"),
    title: Some("主视频"),
    language: Some("zho"),
    duration: Some(nf_duration(units=100, timescale=25)),
    playback_duration: Some(nf_duration(units=100, timescale=25)),
    bitrate: Some(2000000L),
    width: 1920,
    height: 1080,
    frame_rate: Some({ num: 25, den: 1, }),
    bit_depth: Some(8),
    chroma_subsampling: Some(@moodiainfo.Yuv420),
    color: None,
    static_hdr: None,
    rotation: None,
    interlaced: Some(false),
    sampling: None,
    profile: Some("High"),
    level: Some("4.0"),
    tier: None,
    created: None,
    modified: None,
    ref_frames: Some(4),
    matrix_default: Some(true),
    default: Some(true),
    alternate_group: None,
    stream_size: Some(5000000L),
    cabac: Some(true),
    forced: Some(false),
    bitrate_mode: Some("vbr"),
    // schema 1.4 的两个可选键不在本夹具的「全部有值」范围内：按缺证给 None
    mpeg2_gop_timecode: None,
    mpeg2_first_gop_closed: None,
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
/// 富音频轨：schema 1.1 / 1.2 / 1.3 的全部可选字段都有值
fn nf_audio() -> @moodiainfo.AudioTrack {
  {
    id: 2,
    codec: Some("mp3"),
    codec_id: None,
    title: None,
    language: None,
    duration: Some(nf_duration(units=44100, timescale=44100)),
    playback_duration: Some(nf_duration(units=44100, timescale=44100)),
    bitrate: Some(128000L),
    channels: Some(2),
    sample_rate: Some(44100),
    bit_depth: None,
    samples: Some(44100L),
    created: None,
    modified: None,
    default: Some(true),
    alternate_group: Some(1),
    stream_size: Some(16000L),
    ac3_acmod: None,
    ac3_lfeon: None,
    ac3_bsid: None,
    mp3_version: Some(1),
    mp3_layer: Some(3),
    aac_profile: None,
    samples_per_frame: Some(1152),
    block_align: None,
    aac_object_type: None,
    sbr: None,
    bitrate_mode: Some("cbr"),
    encoder: Some("Lavc63.1."),
    ac3_service_kind: None,
    mxf_wrapping: None,
    first_packet_order: None,
  }
}

///|
/// 富报告：容器级 1.2 / 1.3 字段全部有值
fn nf_rich() -> @moodiainfo.Report {
  {
    container: @moodiainfo.Matroska("matroska"),
    file_size: 6000000L,
    duration: Some(nf_duration(units=100, timescale=25)),
    bitrate: Some(2100000L),
    profile: Some("OP1a"),
    is_streamable: None,
    created: None,
    modified: None,
    tags: [],
    tracks: [Video(nf_video()), Audio(nf_audio())],
    chapters: [],
    header_size: Some(4096L),
    data_size: Some(5900000L),
    footer_size: Some(0L),
    stream_size: Some(95904L),
    container_version: Some("4"),
    bitrate_mode: Some("vbr"),
  }
}

///|
/// 最小报告：schema 1.2 / 1.3 的字段全部 None（1.0 字段沿用最小值）
fn nf_minimal() -> @moodiainfo.Report {
  {
    container: @moodiainfo.Matroska("matroska"),
    file_size: 100L,
    duration: None,
    bitrate: None,
    profile: Some("OP1a"),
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
}

///|
/// 全部六种标准的渲染结果
fn nf_six(report : @moodiainfo.Report) -> Array[(String, String)] {
  [
    ("pbcore", @standards.render_pbcore(report)),
    ("ebucore", @standards.render_ebucore(report)),
    ("fims", @standards.render_fims(report)),
    ("niso", @standards.render_niso_mix(report)),
    ("revtmd", @standards.render_revtmd(report)),
    ("mpeg7", @standards.render_mpeg7(report)),
  ]
}

///|
/// 按名字取某种标准的渲染结果（名字不对返回占位串，后续 contains 断言会把它原样打出来）
fn nf_get(six : Array[(String, String)], name : String) -> String {
  for pair in six {
    if pair.0 == name {
      return pair.1
    }
  }
  "<没有这种标准：\{name}>"
}

///|
test "新事实·容器级：version / header / data / footer / stream size / bitrate mode 在 EBUCore / FIMS / PBCore / reVTMD / NISO-MIX 各自出现" {
  let six = nf_six(nf_rich())
  let ebu = nf_get(six, "ebucore")
  assert_true(ebu.contains("typeLabel=\"container version\">4<"), msg=ebu)
  assert_true(ebu.contains("typeLabel=\"header size (bytes)\">4096<"), msg=ebu)
  assert_true(ebu.contains("typeLabel=\"data size (bytes)\">5900000<"), msg=ebu)
  assert_true(ebu.contains("typeLabel=\"footer size (bytes)\">0<"), msg=ebu)
  assert_true(ebu.contains("typeLabel=\"stream size (bytes)\">95904<"), msg=ebu)
  assert_true(ebu.contains("typeLabel=\"bitrate mode\">vbr<"), msg=ebu)
  let fims = nf_get(six, "fims")
  assert_true(fims.contains("typeLabel=\"container version\">4<"), msg=fims)
  assert_true(
    fims.contains("typeLabel=\"stream size (bytes)\">95904<"),
    msg=fims,
  )
  let pbc = nf_get(six, "pbcore")
  assert_true(pbc.contains("annotationType=\"container version\">4<"), msg=pbc)
  assert_true(
    pbc.contains("annotationType=\"header size (bytes)\">4096<"),
    msg=pbc,
  )
  assert_true(pbc.contains("annotationType=\"bitrate mode\">vbr<"), msg=pbc)
  let rev = nf_get(six, "revtmd")
  assert_true(rev.contains("<version>4</version>"), msg=rev)
  assert_true(rev.contains("<headerSize>4096</headerSize>"), msg=rev)
  assert_true(rev.contains("<streamSize>95904</streamSize>"), msg=rev)
  assert_true(rev.contains("<bitrateMode>vbr</bitrateMode>"), msg=rev)
  let niso = nf_get(six, "niso")
  assert_true(
    niso.contains("<mix:formatVersion>4</mix:formatVersion>"),
    msg=niso,
  )
  assert_false(niso.contains("<mix:formatVersion>OP1a<"), msg=niso)
  assert_true(
    niso.contains("otherInformationType=\"header size (bytes)\">4096<"),
    msg=niso,
  )
  assert_true(
    niso.contains("otherInformationType=\"stream size (bytes)\">95904<"),
    msg=niso,
  )
}

///|
test "新事实·视频轨：stream size / bitrate mode / default / forced / cabac / ref frames / matrix 在 EBUCore / FIMS / PBCore / reVTMD 出现" {
  let six = nf_six(nf_rich())
  let ebu = nf_get(six, "ebucore")
  assert_true(
    ebu.contains("typeLabel=\"stream size (bytes)\">5000000<"),
    msg=ebu,
  )
  assert_true(ebu.contains("typeLabel=\"bitrate mode\">vbr<"), msg=ebu)
  assert_true(ebu.contains("typeLabel=\"default track\">true<"), msg=ebu)
  assert_true(ebu.contains("typeLabel=\"forced\">false<"), msg=ebu)
  assert_true(ebu.contains("typeLabel=\"CABAC\">true<"), msg=ebu)
  assert_true(ebu.contains("typeLabel=\"reference frames\">4<"), msg=ebu)
  assert_true(
    ebu.contains("typeLabel=\"default quantizer matrix\">true<"),
    msg=ebu,
  )
  let fims = nf_get(six, "fims")
  assert_true(fims.contains("typeLabel=\"CABAC\">true<"), msg=fims)
  assert_true(fims.contains("typeLabel=\"reference frames\">4<"), msg=fims)
  let pbc = nf_get(six, "pbcore")
  assert_true(pbc.contains("annotationType=\"CABAC\">true<"), msg=pbc)
  assert_true(pbc.contains("annotationType=\"reference frames\">4<"), msg=pbc)
  assert_true(pbc.contains("annotationType=\"default track\">true<"), msg=pbc)
  let rev = nf_get(six, "revtmd")
  assert_true(rev.contains("<cabac>true</cabac>"), msg=rev)
  assert_true(rev.contains("<refFrames>4</refFrames>"), msg=rev)
  assert_true(rev.contains("<matrixDefault>true</matrixDefault>"), msg=rev)
  assert_true(rev.contains("<streamSize>5000000</streamSize>"), msg=rev)
  assert_true(rev.contains("<bitrateMode>vbr</bitrateMode>"), msg=rev)
  assert_true(rev.contains("<default>true</default>"), msg=rev)
  assert_true(rev.contains("<forced>false</forced>"), msg=rev)
}

///|
test "新事实·音频轨：encoder / MPEG 版本与层 / 每帧采样数 / stream size / bitrate mode / default 在 EBUCore / FIMS / PBCore / reVTMD 出现" {
  let six = nf_six(nf_rich())
  let ebu = nf_get(six, "ebucore")
  assert_true(ebu.contains("typeLabel=\"encoder\">Lavc63.1.<"), msg=ebu)
  assert_true(ebu.contains("typeLabel=\"MPEG audio version\">1<"), msg=ebu)
  assert_true(ebu.contains("typeLabel=\"MPEG audio layer\">3<"), msg=ebu)
  assert_true(ebu.contains("typeLabel=\"samples per frame\">1152<"), msg=ebu)
  assert_true(ebu.contains("typeLabel=\"stream size (bytes)\">16000<"), msg=ebu)
  assert_true(ebu.contains("typeLabel=\"bitrate mode\">cbr<"), msg=ebu)
  assert_true(ebu.contains("typeLabel=\"alternate group\">1<"), msg=ebu)
  let fims = nf_get(six, "fims")
  assert_true(fims.contains("typeLabel=\"encoder\">Lavc63.1.<"), msg=fims)
  assert_true(fims.contains("typeLabel=\"samples per frame\">1152<"), msg=fims)
  let pbc = nf_get(six, "pbcore")
  assert_true(pbc.contains("annotationType=\"encoder\">Lavc63.1.<"), msg=pbc)
  assert_true(pbc.contains("annotationType=\"MPEG audio version\">1<"), msg=pbc)
  let rev = nf_get(six, "revtmd")
  assert_true(rev.contains("<encoder>Lavc63.1.</encoder>"), msg=rev)
  assert_true(rev.contains("<mpegVersion>1</mpegVersion>"), msg=rev)
  assert_true(rev.contains("<layer>3</layer>"), msg=rev)
  assert_true(rev.contains("<samplesPerFrame>1152</samplesPerFrame>"), msg=rev)
  assert_true(rev.contains("<streamSize>16000</streamSize>"), msg=rev)
}

///|
test "新事实·全空：最小报告里六种标准都不出现任何新元素，NISO-MIX 省略 formatVersion（profile 不再冒充版本）" {
  let six = nf_six(nf_minimal())
  for name in ["pbcore", "ebucore", "fims", "revtmd"] {
    let x = nf_get(six, name)
    for
      needle in [
        "container version", "header size", "data size", "footer size", "stream size",
        "bitrate mode", "bitrateMode", "headerSize", "streamSize", "encoder", "samples per frame",
        "samplesPerFrame", "CABAC", "cabac", "reference frames", "refFrames", "matrixDefault",
        "<default>", "<forced>", "MPEG audio version", "mpegVersion", "<layer>",
        "<version>",
      ] {
      assert_false(x.contains(needle), msg="\{name} 不应含 \{needle}：\{x}")
    }
  }
  let niso = nf_get(six, "niso")
  assert_false(niso.contains("mix:formatVersion"), msg=niso)
  assert_false(niso.contains("header size"), msg=niso)
  assert_false(
    niso.contains("OP1a"),
    msg="profile 不应再写进 NISO-MIX 的任何元素：\{niso}",
  )
  let m7 = nf_get(six, "mpeg7")
  assert_true(m7.contains("<Mpeg7"), msg=m7)
}

///|
test "新事实·确定性：同一富报告与同一最小报告各渲染两次，六种标准逐字节相同" {
  for report in [nf_rich(), nf_minimal()] {
    let a = nf_six(report)
    let b = nf_six(report)
    for i in 0..<a.length() {
      assert_eq(a[i].0, b[i].0)
      assert_true(a[i].1 == b[i].1, msg="\{a[i].0} 两次渲染不同")
    }
  }
}

///|
// schema_11_expose_test.mbt — schema 1.1 新外露字段的黑盒测试：全部来自解析器已读事实；
// 覆盖 Some 真实值、未适用时字段为 None 且 JSON 省略键（不写 null）、顶层 schema_version 与键序不变。
// 夹具复用同包既有测试文件的构造函数（AC-3 / MP3 / ADTS / WAV / TS-AVC / 裸 MPEG-2 / FLAC / GXF）。

///|
fn x11_audio_json(report : @moodiainfo.Report) -> String {
  report.to_json_string(indent=0)
}

///|
async test "1.1 AC-3 裸流：acmod / lfeon / bsid 原值与每帧采样数 1536（6 块 × 256）外露；JSON 在 samples 之后写四个键" {
  let f = ac3x_ac3_frame(0, 16, 512) + ac3x_ac3_frame(0, 16, 512)
  let (r, _) = ac3x_probe(f)
  guard r.tracks[0] is Audio(a) else { fail("应有一条音频轨") }
  assert_eq(a.ac3_acmod, Some(2))
  assert_eq(a.ac3_lfeon, Some(false))
  assert_eq(a.ac3_bsid, Some(8))
  assert_eq(a.samples_per_frame, Some(1536))
  let j = x11_audio_json(r)
  // 1.5：AC-3 多一个服务类型键（bsmod 0 → CM）
  assert_true(
    j.contains(
      "\"samples\":3072,\"ac3_acmod\":2,\"ac3_lfeon\":false,\"ac3_bsid\":8,\"samples_per_frame\":1536,\"stream_size\":1024,\"bitrate_mode\":\"cbr\",\"ac3_service_kind\":\"CM\"}",
    ),
    msg=j,
  )
  assert_false(j.contains("\"mp3_version\":"))
  assert_false(j.contains("\"block_align\""))
  // 变体：acmod 7（3/2）、带 LFE、bsid 6
  // acmod 7：位 48–50 acmod、51–52 cmixlev、53–54 surmixlev、55 lfeon → b[6] = 0xE0 | 1；bsid 6 → b[5] = 6 << 3
  let h = Bytes::from_array([
      0x0B,
      0x77,
      0x00,
      0x00,
      ((0 << 6) | 16).to_byte(),
      (6 << 3).to_byte(),
      0xE1,
      0x00,
    ]) +
    Bytes::make(8, 0)
  let f2 = h + Bytes::make(496, 0) + h + Bytes::make(496, 0)
  let (r2, _) = ac3x_probe(f2)
  guard r2.tracks[0] is Audio(a2) else { fail("") }
  assert_eq(a2.ac3_acmod, Some(7))
  assert_eq(a2.ac3_lfeon, Some(true))
  assert_eq(a2.ac3_bsid, Some(6))
  assert_eq(a2.samples_per_frame, Some(1536))
}

///|
async test "1.1 MPEG 音频：version / layer 归一值（MPEG 1 → 1、Layer III → 3）与每帧采样数 1152 外露" {
  let report = mp3_probe(mp3_frame() + mp3_frame() + Bytes::make(16, 0))
  let a = wv_audio(report)
  assert_eq(a.mp3_version, Some(1))
  assert_eq(a.mp3_layer, Some(3))
  assert_eq(a.samples_per_frame, Some(1152))
  assert_eq(a.ac3_acmod, None)
  let j = x11_audio_json(report)
  assert_true(
    j.contains("\"mp3_version\":1,\"mp3_layer\":3,\"samples_per_frame\":1152"),
    msg=j,
  )
  assert_false(j.contains("\"aac_profile\""))
}

///|
async test "1.1 ADTS：profile 原值（LC 1 / SSR 2）与每帧采样数 1024 外露；blocks 不影响每帧采样数" {
  let f = adts_frame(adts_hdr(frame_len=200)) +
    adts_frame(adts_hdr(frame_len=200)) +
    Bytes::make(16, 0)
  let report = adts_probe(f)
  let a = wv_audio(report)
  assert_eq(a.aac_profile, Some(1))
  assert_eq(a.samples_per_frame, Some(1024))
  assert_eq(a.ac3_acmod, None)
  assert_true(
    x11_audio_json(report).contains(
      "\"aac_profile\":1,\"samples_per_frame\":1024",
    ),
  )
  // SSR：profile 2（帧头原值）；轨仍在，时长口径不在此测
  let f2 = adts_frame(adts_hdr(frame_len=200, profile=2)) +
    adts_frame(adts_hdr(frame_len=200, profile=2)) +
    Bytes::make(16, 0)
  let report2 = adts_probe(f2)
  let a2 = wv_audio(report2)
  assert_eq(a2.aac_profile, Some(2))
  assert_eq(a2.samples_per_frame, Some(1024))
}

///|
async test "1.1 WAV：fmt 块的块对齐字节数外露为 block_align；非 WAV 音轨不写该键" {
  let report = wv_probe(
    wv_wave(
      wv_chunk(b"fmt ", wv_fmt(tag=1, channels=2)) +
      wv_chunk(b"data", Bytes::make(1600, 0)),
    ),
  )
  guard report.tracks[0] is Audio(a) else { fail("") }
  assert_eq(a.block_align, Some(4))
  let j = x11_audio_json(report)
  assert_true(j.contains("\"samples\":400,\"block_align\":4"), msg=j)
  assert_false(j.contains("\"ac3_acmod\""))
  assert_false(j.contains("\"samples_per_frame\""))
}

///|
async test "1.1 AVC：SPS 的 max_num_ref_frames 外露为视频轨 ref_frames（TS 夹具 SPS 写 1）；JSON 只在有值时写键" {
  let r = @moodiainfo.probe(tse_reader(tvc_file(tvc_bt709_limited())))
  guard r.tracks[0] is Video(v) else { fail("") }
  assert_eq(v.ref_frames, Some(1))
  assert_eq(v.matrix_default, None)
  let j = r.to_json_string(indent=0)
  assert_true(j.contains("\"ref_frames\":1"), msg=j)
  assert_false(j.contains("\"matrix_default\""))
}

///|
async test "1.1 MPEG-2 序列头：两个量化矩阵装载标志都为 0 → matrix_default true；任一装载 → false；只写有值的键" {
  // F0：bit1 / bit0 都 0
  let d = me_probe(me_m1_seq + me_m2_ext + me_picture + Bytes::make(64, 0))
  guard d.tracks[0] is Video(v0) else { fail("") }
  assert_eq(v0.matrix_default, Some(true))
  assert_true(d.to_json_string(indent=0).contains("\"matrix_default\":true"))
  // F1：只 non_intra 装载 → false
  let ni_seq = Bytes::makei(12, fn(i) {
    if i == 11 {
      b'\xF1'
    } else {
      me_m1_seq[i]
    }
  })
  let ni = ni_seq +
    Bytes::makei(64, fn(i) { (16 + i).to_byte() }) +
    me_m2_ext +
    me_picture
  let d1 = me_probe(ni)
  guard d1.tracks[0] is Video(v1) else { fail("") }
  assert_eq(v1.matrix_default, Some(false))
  // F2：只 intra 装载 → false
  let ia_seq = Bytes::makei(12, fn(i) {
    if i == 11 {
      b'\xF2'
    } else {
      me_m1_seq[i]
    }
  })
  let ia = ia_seq +
    Bytes::makei(64, fn(i) { (if i == 63 { 78 } else { 16 + i }).to_byte() }) +
    me_m2_ext +
    me_picture
  let d2 = me_probe(ia)
  guard d2.tracks[0] is Video(v2) else { fail("") }
  assert_eq(v2.matrix_default, Some(false))
  assert_true(d2.to_json_string(indent=0).contains("\"matrix_default\":false"))
  // 裸 MPEG-2 没有 AVC 的 ref_frames → 不写键
  assert_false(d2.to_json_string(indent=0).contains("\"ref_frames\""))
}

///|
async test "1.1 省略键：FLAC 音轨无 AC-3 / MP3 / AAC / 块对齐事实 → 八个新键一个都不写；schema_version 1.5 且 1.0 的键序不变" {
  let data = fl_file(
    fl_block(typ=0, last=false, body=fl_streaminfo()) +
    fl_block(typ=4, last=false, body=fl_comment(comment=[])) +
    fl_block(typ=1, last=true, body=Bytes::make(100, 0)),
  )
  let report = fl_probe(data)
  guard report.tracks[0] is Audio(a) else { fail("") }
  assert_eq(a.ac3_acmod, None)
  assert_eq(a.ac3_lfeon, None)
  assert_eq(a.ac3_bsid, None)
  assert_eq(a.mp3_version, None)
  assert_eq(a.mp3_layer, None)
  assert_eq(a.aac_profile, None)
  assert_eq(a.samples_per_frame, None)
  assert_eq(a.block_align, None)
  let j = report.to_json_string(indent=0)
  for
    k in [
      "ac3_acmod", "ac3_lfeon", "ac3_bsid", "mp3_version", "mp3_layer", "aac_profile",
      "samples_per_frame", "block_align", "ref_frames", "matrix_default",
    ] {
    assert_false(j.contains("\"\{k}\""), msg="不应写键 \{k}：\{j}")
  }
  assert_true(j.has_prefix("{\"schema_version\":\"1.7\",\"container\":"))
  assert_eq(@moodiainfo.schema_version, "1.7")
}

///|
async test "1.1 GXF：夹具的媒体包头不足以证出序列头 → matrix_default 如实 None 且不写键；时间码轨仍按既有口径" {
  let g = gt_probe(gt_sample())
  let v = gt_video(g, 0)
  assert_eq(v.matrix_default, None)
  assert_eq(v.ref_frames, None)
  assert_false(g.to_json_string(indent=0).contains("\"matrix_default\""))
}

///|
/// 同步（四目标）：直接构造轨道，验证 1.1 的省略键规则与键序——有值写键、无值不写、既有键序不变、不写 null
fn x11_track_json(t : @moodiainfo.Track) -> String {
  let r : @moodiainfo.Report = {
    container: Unknown,
    file_size: 0L,
    duration: None,
    bitrate: None,
    profile: None,
    is_streamable: None,
    created: None,
    modified: None,
    tags: [],
    tracks: [t],
    chapters: [],
    header_size: None,
    data_size: None,
    footer_size: None,
    stream_size: None,
    container_version: None,
    bitrate_mode: None,
  }
  r.to_json_string(indent=0)
}

///|
test "1.1 同步·音轨八个新键：有值才写、按固定顺序紧跟 samples；全 None 时一个都不写；既有键与 null 写法不变" {
  let base : @moodiainfo.AudioTrack = {
    id: 1,
    codec: Some("ac3"),
    codec_id: None,
    title: None,
    language: None,
    duration: None,
    playback_duration: None,
    bitrate: None,
    channels: Some(2),
    sample_rate: Some(48000),
    bit_depth: None,
    samples: Some(1536L),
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
  }
  let none_j = x11_track_json(Audio(base))
  assert_true(none_j.contains("\"samples\":1536}"), msg=none_j)
  for
    k in [
      "ac3_acmod", "ac3_lfeon", "ac3_bsid", "mp3_version", "mp3_layer", "aac_profile",
      "samples_per_frame", "block_align",
    ] {
    assert_false(none_j.contains("\"\{k}\""))
  }
  let full : @moodiainfo.AudioTrack = {
    ..base,
    ac3_acmod: Some(7),
    ac3_lfeon: Some(true),
    ac3_bsid: Some(6),
    mp3_version: Some(1),
    mp3_layer: Some(3),
    aac_profile: Some(1),
    samples_per_frame: Some(1152),
    block_align: Some(4),
  }
  let full_j = x11_track_json(Audio(full))
  assert_true(
    full_j.contains(
      "\"samples\":1536,\"ac3_acmod\":7,\"ac3_lfeon\":true,\"ac3_bsid\":6,\"mp3_version\":1,\"mp3_layer\":3,\"aac_profile\":1,\"samples_per_frame\":1152,\"block_align\":4}",
    ),
    msg=full_j,
  )
  // 1.0 既有键仍写 null（不是省略）：codec_id / bit_depth
  assert_true(full_j.contains("\"codec_id\":null"))
  assert_true(full_j.contains("\"bit_depth\":null"))
  assert_false(full_j.contains("\"null\":"))
  // 只给中间一个键：顺序仍固定、其它不写
  let mid : @moodiainfo.AudioTrack = { ..base, aac_profile: Some(2), }
  let mid_j = x11_track_json(Audio(mid))
  assert_true(mid_j.contains("\"samples\":1536,\"aac_profile\":2}"), msg=mid_j)
}

///|
test "1.1 同步·视频轨两个新键：有值才写且在 tier 之后；全 None 不写；schema_version 为 1.7、顶层键序不变" {
  let v : @moodiainfo.VideoTrack = {
    id: 1,
    codec: Some("h264"),
    codec_id: None,
    title: None,
    language: None,
    duration: None,
    playback_duration: None,
    bitrate: None,
    width: 64,
    height: 64,
    frame_rate: None,
    bit_depth: None,
    chroma_subsampling: None,
    color: None,
    static_hdr: None,
    rotation: None,
    interlaced: None,
    sampling: None,
    profile: Some("Baseline"),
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
  }
  let j0 = x11_track_json(Video(v))
  assert_true(j0.contains("\"tier\":null}"), msg=j0)
  assert_false(j0.contains("\"ref_frames\""))
  let j1 = x11_track_json(Video({ ..v, ref_frames: Some(1), }))
  assert_true(j1.contains("\"tier\":null,\"ref_frames\":1}"), msg=j1)
  let j2 = x11_track_json(
    Video({ ..v, ref_frames: Some(16), matrix_default: Some(false), }),
  )
  assert_true(
    j2.contains("\"tier\":null,\"ref_frames\":16,\"matrix_default\":false}"),
    msg=j2,
  )
  assert_true(
    j2.has_prefix(
      "{\"schema_version\":\"1.7\",\"container\":{\"kind\":\"unknown\",\"label\":\"Unknown\"},\"file_size\":0,",
    ),
  )
  assert_eq(@moodiainfo.schema_version, "1.7")
}

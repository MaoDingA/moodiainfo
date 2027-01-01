///|
// schema_13_wbtest.mbt — schema 1.3 新外露事实的白盒测试（码流层 / Matroska 容器层）：
// ASC SyncExtension（显式 SBR）、esds DecoderConfig 码率字段、PPS entropy_coding_mode_flag、MKV FlagDefault / FlagForced /
// DocTypeVersion、PS 序列头矩阵装载标志、容器级码率模式合成。全部按字节手排，先红后绿。

///|
/// AudioSpecificConfig 的 SyncExtension：真样本形状 `12 08 56 E5 00`（AOT 2 / 44100 / 单声道 / GAS 0 0 0 / 0x2B7 / extAOT 5 / sbr=0 / 7 位 0 填充）
test "1.3 ASC SyncExtension：12 08 56 E5 00 → Some((44100, 1))，aot 2、sbr 显式为假、frameLengthFlag 0" {
  let oi : Mp4aOtiRef = { oti: -1, aot: -1, sbr: -1, fl: -1, bitrate_mode: -1, }
  let r = mp4a_parse_asc(b"\x12\x08\x56\xE5\x00", aot_out=Some(oi))
  assert_eq(r, Some((44100, 1)))
  assert_eq(oi.aot, 2)
  assert_eq(oi.sbr, 0)
  assert_eq(oi.fl, 0)
  // 同步码不对（0x2B6）→ 不是扩展，按尾随字节拒
  assert_true(mp4a_parse_asc(b"\x12\x08\x53\xE5\x00") is None)
  // extAOT 22（PS）本地无原文不认
  assert_true(mp4a_parse_asc(b"\x12\x08\x56\xB0\x00") is None)
  // extAOT 5 + sbrPresentFlag=1 → 显式 SBR 为真（2048 采样属规范推断，报告不给 samples_per_frame）
  let oi2 : Mp4aOtiRef = {
    oti: -1,
    aot: -1,
    sbr: -1,
    fl: -1,
    bitrate_mode: -1,
  }
  let r2 = mp4a_parse_asc(b"\x12\x08\x56\xE5\x80", aot_out=Some(oi2))
  assert_eq(r2, Some((44100, 1)))
  assert_eq(oi2.sbr, 1)
  // 剩余不足 16 位（tail 8 位）不进扩展 → 长度校验拒；既有反例口径不变
  assert_true(mp4a_parse_asc(b"\x12\x08\x56") is None)
  assert_true(mp4a_parse_asc(b"\x12\x08\x00") is None)
}

///|
/// DecoderConfig 的 maxBitrate / avgBitrate：夹具默认 0x00010000 / 0x00008000（不等）→ vbr；相等且 > 0 → cbr；任一 0 → 不判
test "1.3 esds 码率字段：max ≠ avg → vbr；max = avg > 0 → cbr；任一 0 → 不判" {
  let oi : Mp4aOtiRef = { oti: -1, aot: -1, sbr: -1, fl: -1, bitrate_mode: -1, }
  let r = mp4a_parse_esds(esds_body(b"\x12\x08"), oti_out=Some(oi))
  assert_eq(r, Some((44100, 1)))
  assert_eq(oi.oti, 0x40)
  assert_eq(oi.aot, 2)
  assert_eq(oi.bitrate_mode, 1)
  // 相等：手排 DecoderConfig（oti 0x40、streamType 0x15、bufferSizeDB 0、max = avg = 0x00011066 = 69734）+ DSI
  let dc = desc(
    4,
    Bytes::from_array([0x40, 0x15]) +
    b"\x00\x00\x00" +
    b"\x00\x01\x10\x66" +
    b"\x00\x01\x10\x66" +
    desc(5, b"\x12\x08"),
  )
  let es = desc(3, b"\x00\x01\x00" + dc)
  let oi2 : Mp4aOtiRef = {
    oti: -1,
    aot: -1,
    sbr: -1,
    fl: -1,
    bitrate_mode: -1,
  }
  let r2 = mp4a_parse_esds(
    Bytes::from_array([0, 0, 0, 0]) + es,
    oti_out=Some(oi2),
  )
  assert_eq(r2, Some((44100, 1)))
  assert_eq(oi2.bitrate_mode, 0)
  // 任一 0：max 0 → 不判
  let dc0 = desc(
    4,
    Bytes::from_array([0x40, 0x15]) +
    b"\x00\x00\x00" +
    b"\x00\x00\x00\x00" +
    b"\x00\x01\x10\x66" +
    desc(5, b"\x12\x08"),
  )
  let oi3 : Mp4aOtiRef = {
    oti: -1,
    aot: -1,
    sbr: -1,
    fl: -1,
    bitrate_mode: -1,
  }
  let _ = mp4a_parse_esds(
    Bytes::from_array([0, 0, 0, 0]) + desc(3, b"\x00\x01\x00" + dc0),
    oti_out=Some(oi3),
  )
  assert_eq(oi3.bitrate_mode, -1)
}

///|
/// PPS（7.3.2.2）：ue(pps_id) ue(sps_id) entropy_coding_mode_flag —— 手排 NAL 0x68 + RBSP
test "1.3 PPS entropy_coding_mode_flag：位 1 → true、位 0 → false；类型不是 8 / 位流读不满 → None" {
  // RBSP：'1'(pps_id 0) '1'(sps_id 0) '1'(cabac) → 0b1110_0000；'1''1''0' → 0b1100_0000
  assert_eq(avc_parse_pps_cabac(b"\x68\xE0"), Some(true))
  assert_eq(avc_parse_pps_cabac(b"\x68\xC0"), Some(false))
  // 类型 7（SPS）不是 PPS
  assert_true(avc_parse_pps_cabac(b"\x67\xE0") is None)
  // forbidden_zero_bit 置位
  assert_true(avc_parse_pps_cabac(b"\xE8\xE0") is None)
  // 位流读不满（只有 NAL 头）
  assert_true(avc_parse_pps_cabac(b"\x68") is None)
  // 防竞争字节：00 00 03 00 → 00 00 00 不影响前三位
  assert_eq(avc_parse_pps_cabac(b"\x68\xE0\x00\x00\x03\x00"), Some(true))
}

///|
/// 容器级码率模式合成：任一 vbr → vbr；全 cbr → cbr；有轨给了判定、另有音视频轨无判 → None；没有任何判定 → None；非音视频轨不参与
test "1.3 容器级 bitrate_mode 合成规则" {
  let v : VideoTrack = {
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
    bitrate_mode: Some("vbr"),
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
  let a : AudioTrack = {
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
    aac_object_type: None,
    sbr: None,
    bitrate_mode: Some("cbr"),
    encoder: None,
    default: None,
    alternate_group: None,
    stream_size: None,
    ac3_acmod: None,
    ac3_lfeon: None,
    ac3_bsid: None,
    mp3_version: None,
    mp3_layer: None,
    aac_profile: None,
    samples_per_frame: None,
    block_align: None,
    ac3_service_kind: None,
    mxf_wrapping: None,
    first_packet_order: None,
  }
  assert_eq(
    report_bitrate_mode([Video({ ..v, bitrate_mode: Some("cbr"), }), Audio(a)]),
    Some("cbr"),
  )
  assert_eq(report_bitrate_mode([Video(v), Audio(a)]), Some("vbr"))
  assert_eq(
    report_bitrate_mode([Video({ ..v, bitrate_mode: None, }), Audio(a)]),
    None,
  )
  assert_eq(report_bitrate_mode([Video({ ..v, bitrate_mode: None, })]), None)
  assert_eq(report_bitrate_mode([]), None)
}

///|
/// MKV TrackEntry > FlagDefault(0x88) / FlagForced(0x89)：只认完整体的 0 / 1；缺省 / 其它值 / 截断 → None；重复以首份为准
test "1.3 MKV FlagDefault / FlagForced：0x88=1、0x89=0 → Some(true) / Some(false)；缺省 → None；值 2 → None" {
  let t = mkv_track_default()
  let body = mkf_el(0x88, b"\x01") + mkf_el(0x89, b"\x00")
  let entry = mkf_el(0xAE, body)
  mkv_parse_track_entry(
    entry,
    (entry.length() - body.length()).to_int(),
    entry.length(),
    t,
  )
  assert_eq(t.flag_default, Some(1L))
  assert_eq(t.flag_forced, Some(0L))
  assert_eq(mkv_flag_bool(t.flag_default), Some(true))
  assert_eq(mkv_flag_bool(t.flag_forced), Some(false))
  let t2 = mkv_track_default()
  let body2 = mkf_el(0xD7, b"\x01")
  let entry2 = mkf_el(0xAE, body2)
  mkv_parse_track_entry(
    entry2,
    (entry2.length() - body2.length()).to_int(),
    entry2.length(),
    t2,
  )
  assert_eq(t2.flag_default, None)
  assert_eq(t2.flag_forced, None)
  let t3 = mkv_track_default()
  // 值 2（非 0 / 1）→ 两标志都不采信
  let body3 = mkf_el(0x88, b"\x02") + mkf_el(0x89, b"\x02")
  let entry3 = mkf_el(0xAE, body3)
  mkv_parse_track_entry(
    entry3,
    (entry3.length() - body3.length()).to_int(),
    entry3.length(),
    t3,
  )
  assert_eq(t3.flag_default, None)
  assert_eq(t3.flag_forced, None)
  // 两字节编码的 1（EBML 合法 uint）→ 仍认
  let t4 = mkv_track_default()
  let body4 = mkf_el(0x88, b"\x00\x01") + mkf_el(0x89, b"\x00\x00")
  let entry4 = mkf_el(0xAE, body4)
  mkv_parse_track_entry(
    entry4,
    (entry4.length() - body4.length()).to_int(),
    entry4.length(),
    t4,
  )
  assert_eq(t4.flag_default, Some(1L))
  assert_eq(t4.flag_forced, Some(0L))
}

///|
/// MKV Info > DocTypeVersion(0x4287)：完整体 → 原值；没写 → None
test "1.3 MKV DocTypeVersion：Info 体里 0x4287=4 → Some(4)；没有 → None" {
  let p = mkv_plan_new(1024L)
  let ibody = mkf_el(0x4287, b"\x04") + mkf_el(0x2AD7B1, b"\x0F\x42\x40")
  let info = mkf_el(0x1549A966, ibody)
  mkv_parse_info(
    info,
    (info.length() - ibody.length()).to_int(),
    info.length(),
    p,
  )
  assert_eq(p.info.doc_type_version, Some(4L))
  let p2 = mkv_plan_new(1024L)
  let ibody2 = mkf_el(0x2AD7B1, b"\x0F\x42\x40")
  let info2 = mkf_el(0x1549A966, ibody2)
  mkv_parse_info(
    info2,
    (info2.length() - ibody2.length()).to_int(),
    info2.length(),
    p2,
  )
  assert_eq(p2.info.doc_type_version, None)
}

///|
/// PS 序列头的矩阵装载标志：与裸流同一助手（无装载 → 默认矩阵 true；仅 intra 装载 → false；头不足 → None）
test "1.3 PS matrix_default：复用 mpeg12_matrix_default —— 无装载 true、仅 intra false、头不足 None" {
  let ext = wl_hex("000001B5148A00010000")
  let (none, _) = wlv_seq_bits(intra=false, non=false)
  let p1 = ps_video_parse(none + ext)
  assert_eq(p1.status, 1)
  assert_eq(p1.matrix_default, Some(true))
  let (only_intra, _) = wlv_seq_bits(intra=true, non=false)
  let p2 = ps_video_parse(only_intra + ext)
  assert_eq(p2.matrix_default, Some(false))
  let (only_non, _) = wlv_seq_bits(intra=false, non=true)
  let p3 = ps_video_parse(only_non + ext)
  assert_eq(p3.matrix_default, Some(false))
  assert_eq(ps_video_parse(b"\x00\x00\x01\xB3\x00").matrix_default, None)
  assert_eq(mpeg12_matrix_default(b"\x00\x00\x01\xB3"), None)
}

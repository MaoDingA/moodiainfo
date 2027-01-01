///|
// audio_samples1 — CLI 文本「每声道采样数」白盒：只测文本层（结构已由黑盒 probe 证），精确 inspect 原文。

///|
test "文本：音频轨 samples 有值出一行「每声道采样数」在位深之后；缺省不出这一行" {
  let base : @moodiainfo.Report = {
    container: Riff("WAVE"),
    file_size: 44,
    duration: None,
    bitrate: None,
    tags: [],
    chapters: [],
    tracks: [
      Audio({
        id: 1,
        codec: Some("pcm_s16le"),
        codec_id: Some("0001"),
        title: None,
        language: None,
        duration: None,
        playback_duration: None,
        bitrate: None,
        channels: Some(2),
        sample_rate: Some(48000),
        bit_depth: Some(16),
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
      }),
    ],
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
  inspect(
    text_report("a.wav", base),
    content=(
      #|文件：a.wav
      #|容器：WAV  窗体类型：「WAVE」
      #|文件大小：44 字节
      #|音频轨 #1  编码：pcm_s16le  编码标识：「0001」
      #|  采样率：48000 Hz  声道数：2  位深：16 位
      #|  每声道采样数：48000
    ),
  )
  let none : @moodiainfo.Report = {
    container: base.container,
    file_size: base.file_size,
    duration: None,
    bitrate: None,
    tags: [],
    chapters: [],
    tracks: [
      @moodiainfo.Track::Audio({
        id: 1,
        codec: Some("aac"),
        codec_id: None,
        title: None,
        language: None,
        duration: None,
        playback_duration: None,
        bitrate: None,
        channels: Some(2),
        sample_rate: Some(48000),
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
      }),
    ],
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
  let t = text_report("b.m4a", none)
  assert_false(t.contains("每声道采样数"))
  inspect(
    t,
    content=(
      #|文件：b.m4a
      #|容器：WAV  窗体类型：「WAVE」
      #|文件大小：44 字节
      #|音频轨 #1  编码：aac
      #|  采样率：48000 Hz  声道数：2
    ),
  )
}

///|
test "文本：大整数采样数照原文（2^53+1、超 32 位），不加千分位、不取整" {
  fn mk(n : Int64) -> String {
    let r : @moodiainfo.Report = {
      container: Flac,
      file_size: 1,
      duration: None,
      bitrate: None,
      tags: [],
      chapters: [],
      tracks: [
        @moodiainfo.Track::Audio({
          id: 1,
          codec: Some("flac"),
          codec_id: None,
          title: None,
          language: None,
          duration: None,
          playback_duration: None,
          bitrate: None,
          channels: Some(1),
          sample_rate: Some(8000),
          bit_depth: Some(8),
          samples: Some(n),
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
        }),
      ],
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
    text_report("x.flac", r)
  }
  // 文本末行无换行：从「每声道采样数」起到串尾精确比
  let tail_of = fn(s : String) {
    let at = s.find("每声道采样数").unwrap_or(s.length())
    s[at:].to_owned()
  }
  assert_eq(
    tail_of(mk(9007199254740993L)),
    "每声道采样数：9007199254740993",
  )
  assert_eq(tail_of(mk(4294967295L)), "每声道采样数：4294967295")
}

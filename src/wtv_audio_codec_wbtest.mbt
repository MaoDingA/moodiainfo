///|
// wtv_audio_codec_wbtest.mbt — WTV 音频轨编码名的白盒测试：复用 ASF 的 WMA 名表（经 effective_tag）、
// WAV 的 tag 表（MP3 / PCM 等）兜底，再认 WTV 里常见的 AC-3（WAVE_FORMAT_DVM_AC3，0x2000）。

///|
/// 以给定 tag 驱动 wtv_audio_desc：base=true 时子类型是 base GUID（有效 tag 取其首 u32，WAVEFORMATEX 里写 0xFFFE），
/// 否则子类型非 base（有效 tag 取 WAVEFORMATEX 的 wFormatTag）。返回轨的 codec。
fn wac_codec_of(tag~ : Int64, base~ : Bool, bits~ : Int64 = 16L) -> String? {
  let subtype = if base {
    wtt_subtype_tag(tag)
  } else {
    Bytes::make(16, b'\x00')
  }
  let wave_tag = if base { 0xFFFEL } else { tag }
  let tl = subtype +
    wtv_guid_format_waveformatex +
    wtt_waveformatex(
      tag=wave_tag,
      channels=2L,
      rate=48000L,
      bytes_per_sec=192000L,
      block_align=4L,
      bits~,
    )
  let result : WtvStreams = {
    video: None,
    audio: None,
    chunks: 0,
    reached_data: false,
  }
  wtv_audio_desc(tl, 32, 18, 0, base, 16, result)
  match result.audio {
    Some(a) => a.codec
    None => None
  }
}

///|
test "WTV 音频 codec：WMA 四种经 base 子类型取 ASF 名表；MP3 / PCM 两条路径都认；AC-3 0x2000；未知与 EXTENSIBLE 不给" {
  // WMA（base 子类型 → effective_tag → asf_audio_codec）
  assert_eq(wac_codec_of(tag=0x0160L, base=true), Some("wmav1"))
  assert_eq(wac_codec_of(tag=0x0161L, base=true), Some("wmav2"))
  assert_eq(wac_codec_of(tag=0x0162L, base=true), Some("wmapro"))
  assert_eq(wac_codec_of(tag=0x0163L, base=true), Some("wmalossless"))
  // 非 base 子类型：wFormatTag 直用，MP3 两条路径一致
  assert_eq(wac_codec_of(tag=0x0055L, base=true), Some("mp3"))
  assert_eq(wac_codec_of(tag=0x0055L, base=false), Some("mp3"))
  // PCM：位深决定名字
  assert_eq(wac_codec_of(tag=0x0001L, base=false, bits=16L), Some("pcm_s16le"))
  assert_eq(wac_codec_of(tag=0x0001L, base=false, bits=8L), Some("pcm_u8"))
  // AC-3（真样片 lt_wtv：子类型 base 0x2000、ffprobe codec_tag 0x2000 → ac3）
  assert_eq(wac_codec_of(tag=0x2000L, base=true), Some("ac3"))
  assert_eq(wac_codec_of(tag=0x2000L, base=false), Some("ac3"))
  // 未知 tag → 不给；EXTENSIBLE 而子类型非 base（读不到子格式）→ 不给
  assert_eq(wac_codec_of(tag=0x1234L, base=false), None)
  assert_eq(wac_codec_of(tag=0xFFFEL, base=false), None)
}

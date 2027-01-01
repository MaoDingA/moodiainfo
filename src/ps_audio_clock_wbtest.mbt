///|
// PS 0xBD AC-3 计时纯函数白盒（ps_audio_clock1）：ps_audio_samples 只在 clock 且 state 1 时按 帧数 × 块数 × 256 算，Int64 乘法前核上限。

///|
/// 一份 48 kHz / acmod 2 的 AC-3 帧头解析结果（blocks 固定 6）
fn pscw_head() -> Ac3Info raise {
  guard ac3_parse_ac3_head(b"\x0B\x77\xFB\x79\x14\x40\x43\xE1") is Some(h) else {
    fail("帧头应可解析")
  }
  h
}

///|
test "ps_audio_clock 白盒·ps_audio_samples：63 帧 → 96768；2 帧 → 3072；frames 0 → None；clock 假 → None；state ≠ 1 → None；frames 超 Int64 上限 / 1536 → None（防溢出，不回绕）" {
  let h = pscw_head()
  assert_eq(h.blocks, 6)
  let a = ps_audio_default()
  a.state = 1
  a.clock = true
  a.frames = 63L
  assert_eq(ps_audio_samples(a, h), Some(96768L))
  a.frames = 2L
  assert_eq(ps_audio_samples(a, h), Some(3072L))
  a.frames = 0L
  assert_eq(ps_audio_samples(a, h), None)
  a.frames = 63L
  a.clock = false
  assert_eq(ps_audio_samples(a, h), None)
  a.clock = true
  a.state = 2
  assert_eq(ps_audio_samples(a, h), None)
  a.state = 1
  a.frames = 9223372036854775807L
  assert_eq(ps_audio_samples(a, h), None)
  a.frames = 9223372036854775807L / 1536L + 1L
  assert_eq(ps_audio_samples(a, h), None)
  // 恰在界限内：floor(max / 1536) × 1536 ≤ max
  a.frames = 9223372036854775807L / 1536L
  assert_eq(ps_audio_samples(a, h), Some(a.frames * 1536L))
}

///|
test "ps_audio_clock 白盒·ps_audio_track 的计时归属：clock 假 → samples / duration None（轨仍出、采样率与声道照报）；clock 真 → 96768 / Duration(96768, 48000)，播放时长仍 None、声明码率照首帧头给" {
  let h = pscw_head()
  let a = ps_audio_default()
  a.state = 1
  a.first = Some(h)
  a.sub = 0x80
  a.frames = 63L
  guard ps_audio_track(a, ps_layout_default())
    is Track::Audio(
      {
        samples,
        duration,
        playback_duration,
        bitrate,
        sample_rate,
        channels,
        ..
      },
    ) else {
    fail("应是音频轨")
  }
  // 声明码率只看首帧头，与计时归属无关
  assert_eq((samples, playback_duration, bitrate), (None, None, Some(192000L)))
  assert_eq(duration, None)
  assert_eq((sample_rate, channels), (Some(48000), Some(2)))
  a.clock = true
  guard ps_audio_track(a, ps_layout_default())
    is Track::Audio({ samples, duration, playback_duration, bitrate, .. }) else {
    fail("应是音频轨")
  }
  assert_eq(samples, Some(96768L))
  guard duration is Some(d) else { fail("应给源时长") }
  assert_eq((d.units, d.timescale), (96768L, 48000L))
  assert_eq((playback_duration, bitrate), (None, Some(192000L)))
}

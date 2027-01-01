///|
// mp4_pcm_test.mbt — QuickTime / MP4 的非 16 位 PCM（in24 / in32 / fl32 / fl64）：位深按条目标识的规范定义
//（Apple QuickTime File Format「Sound Sample Descriptions」：in24 = 24 位小端整数、in32 = 32 位小端整数、fl32 = 32 位 IEEE float、
// fl64 = 64 位 IEEE float；ISO/IEC 14496-12 注册的四字符码同义）。编码名按同一规范定义：pcm_s24le / pcm_s32le / pcm_f32le / pcm_f64le。SoundDescription 的 samplesize 字段对 in24 恒写 16
//（真实样本 mov_prores_pcm_tc_df2997.mov：69 6E 32 34 … 00 10）→ 位深不再取它。
// 每声道采样数：stsz 统一尺寸恰等于「声道数 × 每样本字节」且样本数与 stts 总数一致时 = 样本数（一样本一帧，与 WAV / AIFF 同口径）。
// 黑盒经公开 probe；助手复用 mp4_colr_test / mp4_stts_test / trex_bitrate_test。

///|
/// 单音频轨文件：stsd 条目体（28 字节基础体：声道 channels、samplesize ssize、采样率 rate）、时间基、stts、stsz（统一尺寸 unit、样本数 count）
fn mp_pcm_file(
  fourcc : String,
  channels~ : Int32,
  ssize~ : Int32,
  rate~ : Int32,
  stts_count~ : Int32,
  stts_delta~ : Int32,
  stsz_unit~ : Int32,
  stsz_count~ : Int32,
) -> Bytes {
  let entry = box(
    fourcc,
    zeros(8) +
    zeros(8) +
    be16(channels) +
    be16(ssize) +
    zeros(4) +
    be32(rate << 16),
  )
  let stsd = box("stsd", zeros(4) + be32(1) + entry)
  let stsz = box("stsz", zeros(4) + be32(stsz_unit) + be32(stsz_count))
  let stbl = box(
    "stbl",
    stsd +
    st2_stsc() +
    stts_box(0, 0, [(stts_count, stts_delta)]) +
    stsz +
    st2_stco(),
  )
  ftyp() +
  box(
    "moov",
    mvhd(rate, stts_count * stts_delta) +
    trak_stbl(1, "soun", rate, stts_count * stts_delta, box("minf", stbl)),
  )
}

///|
/// 取音频轨的 (codec, bit_depth, samples, duration 秒数分子/分母)
fn mp_pcm_facts(
  r : @moodiainfo.Report,
) -> (String, Int32?, Int64?, Int64, Int64) raise {
  let a = mc_audio_at(r, 0)
  let c = match a.codec {
    Some(x) => x
    None => "none"
  }
  let (u, t) = match a.duration {
    Some(d) => (d.units, d.timescale)
    None => (0L, 0L)
  }
  (c, a.bit_depth, a.samples, u, t)
}

///|
async test "in24：SoundDescription samplesize 写 16（真实 ffmpeg 写法）→ codec pcm_s24le、位深 24 按标识；单声道 48 kHz、stsz 统一 3 字节 × 96000、stts (96000, 1) → samples 96000、时长 96000/48000" {
  let f = mp_pcm_file(
    "in24",
    channels=1,
    ssize=16,
    rate=48000,
    stts_count=96000,
    stts_delta=1,
    stsz_unit=3,
    stsz_count=96000,
  )
  let r = probe_bytes(f)
  let (c, bd, sp, u, t) = mp_pcm_facts(r)
  assert_eq(c, "pcm_s24le")
  assert_eq(bd, Some(24))
  assert_eq(sp, Some(96000L))
  // 时长按原始 (units, timescale) = (样本数, 采样率)，不约分
  assert_eq((u, t), (96000L, 48000L))
  assert_eq(mc_audio_at(r, 0).codec_id, Some("in24"))
  assert_eq(mc_audio_at(r, 0).channels, Some(1))
}

///|
async test "in32 / fl32 / fl64：pcm_s32le / pcm_f32le / pcm_f64le，位深 32 / 32 / 64 按标识；采样数按 stsz 统一尺寸 = 声道 × 每样本字节" {
  // in32 双声道：8 字节 × 48000 样本 → 1 s
  let i32 = probe_bytes(
    mp_pcm_file(
      "in32",
      channels=2,
      ssize=16,
      rate=48000,
      stts_count=48000,
      stts_delta=1,
      stsz_unit=8,
      stsz_count=48000,
    ),
  )
  assert_eq(
    mp_pcm_facts(i32),
    ("pcm_s32le", Some(32), Some(48000L), 48000L, 48000L),
  )
  // fl32 双声道：8 字节
  let f32 = probe_bytes(
    mp_pcm_file(
      "fl32",
      channels=2,
      ssize=32,
      rate=44100,
      stts_count=44100,
      stts_delta=1,
      stsz_unit=8,
      stsz_count=44100,
    ),
  )
  assert_eq(
    mp_pcm_facts(f32),
    ("pcm_f32le", Some(32), Some(44100L), 44100L, 44100L),
  )
  // fl64 单声道：8 字节
  let f64 = probe_bytes(
    mp_pcm_file(
      "fl64",
      channels=1,
      ssize=64,
      rate=48000,
      stts_count=96000,
      stts_delta=1,
      stsz_unit=8,
      stsz_count=96000,
    ),
  )
  assert_eq(
    mp_pcm_facts(f64),
    ("pcm_f64le", Some(64), Some(96000L), 96000L, 48000L),
  )
}

///|
async test "PCM 采样数反例：stsz 统一尺寸 ≠ 声道 × 每样本字节 / stsz 变长（unit 0）/ stsz 样本数 ≠ stts 总数 → samples 留空，编码名 / 位深照给；sowt 双声道 4 字节一样本一帧 → samples 照给（位深仍取 samplesize 16）" {
  // in24 双声道但 stsz 统一 3（应 6）
  let bad_unit = probe_bytes(
    mp_pcm_file(
      "in24",
      channels=2,
      ssize=16,
      rate=48000,
      stts_count=100,
      stts_delta=1,
      stsz_unit=3,
      stsz_count=100,
    ),
  )
  assert_eq(
    (mp_pcm_facts(bad_unit).0, mp_pcm_facts(bad_unit).1),
    ("pcm_s24le", Some(24)),
  )
  assert_true(mp_pcm_facts(bad_unit).2 is None)
  // 变长 stsz
  let varying = probe_bytes(
    mp_pcm_file(
      "in24",
      channels=1,
      ssize=16,
      rate=48000,
      stts_count=100,
      stts_delta=1,
      stsz_unit=0,
      stsz_count=100,
    ),
  )
  assert_true(mp_pcm_facts(varying).2 is None)
  // 样本数不符（stts 100，stsz 声明 50）
  let mismatch = probe_bytes(
    mp_pcm_file(
      "in24",
      channels=1,
      ssize=16,
      rate=48000,
      stts_count=100,
      stts_delta=1,
      stsz_unit=3,
      stsz_count=50,
    ),
  )
  assert_true(mp_pcm_facts(mismatch).2 is None)
  // sowt：既有位深口径不变（samplesize 16），采样数同样本一帧
  let sowt = probe_bytes(
    mp_pcm_file(
      "sowt",
      channels=2,
      ssize=16,
      rate=48000,
      stts_count=48000,
      stts_delta=1,
      stsz_unit=4,
      stsz_count=48000,
    ),
  )
  assert_eq(
    mp_pcm_facts(sowt),
    ("pcm_s16le", Some(16), Some(48000L), 48000L, 48000L),
  )
  // 未知 PCM（lpcm / rawb）：不猜编码名，位深按既有 samplesize 口径（8..32），采样数仍按一样本一帧证
  let raw = probe_bytes(
    mp_pcm_file(
      "rawb",
      channels=1,
      ssize=16,
      rate=48000,
      stts_count=48000,
      stts_delta=1,
      stsz_unit=2,
      stsz_count=48000,
    ),
  )
  assert_eq(mp_pcm_facts(raw).0, "none")
  assert_true(mp_pcm_facts(raw).2 is None)
}

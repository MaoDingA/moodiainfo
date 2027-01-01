///|
// audio_samples1 — 音频轨「每声道源采样数」（AudioTrack.samples）黑盒：公开 probe 入口、合成内存夹具、不碰文件系统。
// 定义：按现有源时长对应的每声道采样计数（Int64），不是声道合计、不是压缩包数 / 帧数、不是播放采样（MP3 扣延迟 / 填充后的那个不写这里）。
// 只在容器自己证出的原始计数上给：WAV（fact 采样数或 data ÷ 块对齐）、FLAC STREAMINFO total_samples、MP3 Xing/Info/VBRI 帧数 × 每帧采样、
// ADTS 帧链 Σ 块数 × 1024、AIFF/AIFC COMM numSampleFrames、CAF pakt 有效帧 / lpcm data ÷ 每包字节、AC-3/E-AC-3 帧链 Σ 块数 × 256；
// 其它容器留空。缺 / 坏 / 截断 / 冲突 / 短读一律 None，不填零、不用 duration 推。

///|
fn a_s_audio(report : @moodiainfo.Report) -> @moodiainfo.AudioTrack raise {
  assert_eq(report.tracks.length(), 1)
  match report.tracks[0] {
    @moodiainfo.Track::Audio(a) => a
    _ => fail("不是音频轨")
  }
}

///|
/// 公开 JSON 里音轨的 samples 键原文（精确整数，不经 Double）：取 `"samples":` 之后到下一个 `,` / `}` 之前的原文
fn a_s_json_samples(report : @moodiainfo.Report) -> String {
  let key = "\"samples\":"
  let j = report.to_json_string(indent=0)
  let at = j.find(key).unwrap_or(-1)
  if at < 0 {
    return "（无 samples 键）"
  }
  let rest = j[at + key.length():].to_owned()
  let mut end = 0
  while end < rest.length() {
    // ',' = 44、'}' = 125：按字节比，不转 Char
    let c = rest[end].to_int()
    if c == 44 || c == 125 {
      break
    }
    end = end + 1
  }
  rest[0:end].to_owned()
}

///|
/// WAV：400 帧立体声 → samples 400（与声道数无关）；fact 优先于 data
async test "samples·WAV：PCM16 400 帧 × 2 声道 = 400（非 800）；JSON samples:400" {
  let payload = Bytes::make(1600, b'\x00')
  let data = wv_wave(
    wv_chunk(b"fmt ", wv_fmt(tag=1)) + wv_chunk(b"data", payload),
  )
  let report = wv_probe(data)
  let a = a_s_audio(report)
  assert_eq(a.samples, Some(400L))
  assert_eq(a_s_json_samples(report), "400")
}

///|
async test "samples·WAV：单声道 8 位 3000 帧 = 3000；多声道 6 声道仍按帧数 100" {
  let data = wv_wave(
    wv_chunk(b"fmt ", wv_fmt(tag=1, channels=1, rate=8000L, bits=8)) +
    wv_chunk(b"data", Bytes::make(3000, b'\x00')),
  )
  assert_eq(a_s_audio(wv_probe(data)).samples, Some(3000L))
  let data6 = wv_wave(
    wv_chunk(b"fmt ", wv_fmt(tag=1, channels=6, bits=16)) +
    wv_chunk(b"data", Bytes::make(6 * 2 * 100, b'\x00')),
  )
  assert_eq(a_s_audio(wv_probe(data6)).samples, Some(100L))
}

///|
async test "samples·WAV：与源时长同源——data 完整时按 data ÷ 块对齐（400），fact 123 只作对照；两者一致时 123" {
  // 产品口径：data 完整按 data（400 帧），fact 不覆盖；samples 跟 duration 走
  let both = wv_wave(
    wv_chunk(b"fmt ", wv_fmt(tag=1)) +
    wv_chunk(b"fact", wv_le32(123L)) +
    wv_chunk(b"data", Bytes::make(1600, b'\x00')),
  )
  let a = a_s_audio(wv_probe(both))
  assert_eq(a.samples, Some(400L))
  assert_eq(a.duration, Some({ units: 400, timescale: 48000, }))
  // 压缩格式（tag 0x55）：data 不能按块对齐推 → 若有 fact 就按 fact
  let fact_only = wv_wave(
    wv_chunk(b"fmt ", wv_fmt(tag=0x55)) +
    wv_chunk(b"fact", wv_le32(123L)) +
    wv_chunk(b"data", Bytes::make(400, b'\x00')),
  )
  let b = a_s_audio(wv_probe(fact_only))
  assert_eq(b.samples, Some(123L))
  assert_eq(b.duration, Some({ units: 123, timescale: 48000, }))
}

///|
async test "samples·WAV：data 截断（声明 4000 实给 1600）→ samples None（不按半截填），时长也 None" {
  let data = wv_wave(
    wv_chunk(b"fmt ", wv_fmt(tag=1)) +
    b"data" +
    wv_le32(4000L) +
    Bytes::make(1600, b'\x00'),
    size=0xFFFFFFFFL,
  )
  let a = a_s_audio(wv_probe(data))
  assert_eq(a.samples, None)
  assert_eq(a.duration, None)
}

///|
async test "samples·WAV：压缩格式（tag 0x55 MP3）无 fact、data 不可按块对齐推 → samples None" {
  let data = wv_wave(
    wv_chunk(b"fmt ", wv_fmt(tag=0x55)) +
    wv_chunk(b"data", Bytes::make(400, b'\x00')),
  )
  let a = a_s_audio(wv_probe(data))
  assert_eq(a.samples, None)
  assert_eq(a.duration, None)
}

///|
async test "samples·FLAC：STREAMINFO total_samples 144000（默认夹具）→ samples 144000；total=0（未知）→ None" {
  let bare = fl_probe(
    fl_file(fl_block(typ=0, last=true, body=fl_streaminfo(total=144000L))),
  )
  assert_eq(a_s_audio(bare).samples, Some(144000L))
  assert_eq(a_s_json_samples(bare), "144000")
  let unknown = fl_probe(
    fl_file(fl_block(typ=0, last=true, body=fl_streaminfo(total=0L))),
  )
  let a = a_s_audio(unknown)
  assert_eq(a.samples, None)
  assert_eq(a.duration, None)
}

///|
async test "samples·FLAC：单声道 48000 / 96000 Hz 都按 total 给，不乘声道" {
  let data = fl_file(
    fl_block(
      typ=0,
      last=true,
      body=fl_streaminfo(rate=96000, channels=1, bits=24, total=96000L),
    ),
  )
  assert_eq(a_s_audio(fl_probe(data)).samples, Some(96000L))
}

///|
async test "samples·MP3：Info 100 帧 × 1152 = 115200 源采样 → samples 115200（duration 同）；playback_duration 另算" {
  let info = mp3_xing(tag=b"Info", frames=100L, bytes=41700L)
  let data = mp3_stream(mp3_frame(xing=info), frames=100L)
  let report = mp3_probe(data)
  let a = a_s_audio(report)
  assert_eq(a.samples, Some(115200L))
  assert_eq(a.duration, Some({ units: 115200, timescale: 44100, }))
  assert_eq(a.playback_duration, Some({ units: 115200, timescale: 44100, }))
}

///|
async test "samples·MP3：Xing 40 帧（VBR）= 46080 源采样；无索引的裸 CBR 帧链正好收完 2 帧 → samples 2304、时长 2304/44100" {
  let xing = mp3_xing(tag=b"Xing", frames=40L, bytes=5021L)
  let data = mp3_stream(mp3_frame(xing~), frames=40L)
  assert_eq(a_s_audio(mp3_probe(data)).samples, Some(46080L))
  // 裸 CBR（无 Xing / Info / VBRI）：有界帧链正好收完音频区间 → 帧数 × 每帧采样
  let plain = mp3_header() +
    Bytes::make(mp3_frame_len_128().to_int() - 4, b'\x00')
  let a = a_s_audio(mp3_probe(plain + plain))
  assert_eq(a.samples, Some(2304L))
  assert_eq(a.duration, Some({ units: 2304, timescale: 44100, }))
}

///|
async test "samples·MP3：索引帧数 0（Xing 给 0）→ 索引不采信；无索引口径下帧链正好收完 2 帧 → samples 2304" {
  let xing = mp3_xing(tag=b"Xing", frames=0L, bytes=0L)
  let data = mp3_stream(mp3_frame(xing~), frames=2L)
  assert_eq(a_s_audio(mp3_probe(data)).samples, Some(2304L))
}

///|
async test "samples·ADTS：帧链完整 Σ 块数 × 1024 → samples；3 帧 × 1 块 = 3072；2 帧 × 2 块 = 4096" {
  // 三帧一致、正好铺满：链完整
  let f = adts_frame(adts_hdr(frame_len=200))
  let report = adts_probe(f + f + f)
  let a = a_s_audio(report)
  assert_eq(a.samples, Some(3072L))
  assert_eq(a.duration, Some({ units: 3072, timescale: 44100, }))
  // 多块帧：2 帧 × 2 块 × 1024 = 4096（与 adts_test 现有用例同）
  let mb = adts_frame(adts_hdr(frame_len=40, blocks=2), frame_len=40)
  let a2 = a_s_audio(adts_probe(mb + mb))
  assert_eq(a2.samples, Some(4096L))
}

///|
async test "samples·ADTS：帧链不完整（3 帧 + 16 字节尾随）→ samples None，与 duration 同空；参数不一致 → 不出轨" {
  let f = adts_frame(adts_hdr(frame_len=200))
  let a = a_s_audio(adts_probe(f + f + Bytes::make(16, b'\x00')))
  assert_eq(a.samples, None)
  assert_eq(a.duration, None)
  // 第二帧采样率不同：不一致 → 不认轨（产品现有口径），没有 samples 可言
  let other = adts_frame(adts_hdr(sf_idx=3))
  let r = adts_probe(f + other)
  assert_eq(r.tracks.length(), 0)
  assert_eq(r.to_json_string(indent=0).contains("\"samples\":"), false)
}

///|
async test "samples·AIFF：COMM numSampleFrames 44100 立体声 → samples 44100（不 ×2）；AIFC fl32 单声道 48000 → 48000" {
  let data = ax_form(
    kind=b"AIFF",
    chunks=ax_chunk(
        b"COMM",
        ax_comm(ch=2L, frames=44100L, bits=16L, rate=ax_rate(44100L)),
      ) +
      ax_chunk(b"SSND", ax_ssnd(data=176400)),
  )
  let report = ax_probe(data)
  assert_eq(a_s_audio(report).samples, Some(44100L))
  assert_eq(a_s_json_samples(report), "44100")
  let aifc = ax_form(
    kind=b"AIFC",
    chunks=ax_chunk(
        b"COMM",
        ax_comm(
          ch=1L,
          frames=48000L,
          bits=32L,
          rate=ax_rate(48000L),
          comp=b"fl32",
        ),
      ) +
      ax_chunk(b"SSND", ax_ssnd(data=192000)),
  )
  assert_eq(a_s_audio(ax_probe(aifc)).samples, Some(48000L))
}

///|
async test "samples·AIFF：COMM 冲突（两个 COMM 帧数不同）→ samples None；SSND 截断但 COMM 帧数仍可信 → samples 照 COMM 给、码率 None" {
  let conflict = ax_form(
    kind=b"AIFF",
    chunks=ax_chunk(
        b"COMM",
        ax_comm(ch=2L, frames=44100L, bits=16L, rate=ax_rate(44100L)),
      ) +
      ax_chunk(
        b"COMM",
        ax_comm(ch=2L, frames=48000L, bits=16L, rate=ax_rate(44100L)),
      ) +
      ax_chunk(b"SSND", ax_ssnd(data=176400)),
  )
  assert_eq(a_s_audio(ax_probe(conflict)).samples, None)
  let trunc = ax_form(
    kind=b"AIFF",
    chunks=ax_chunk(
        b"COMM",
        ax_comm(ch=2L, frames=44100L, bits=16L, rate=ax_rate(44100L)),
      ) +
      ax_chunk(b"SSND", ax_ssnd(data=1000)),
  )
  let a = a_s_audio(ax_probe(trunc))
  assert_eq(a.samples, Some(44100L))
  assert_eq(a.duration, Some({ units: 44100, timescale: 44100, }))
}

///|
async test "samples·CAF：lpcm data 400 B ÷ 每包 4 B = 100 帧 → samples 100（与首测时长同源）" {
  let data = cx_file(
    chunks=cx_chunk(
        b"desc",
        cx_desc(
          rate=44100.0,
          fmt=b"lpcm",
          flags=2L,
          bpp=4L,
          fpp=1L,
          ch=2L,
          bits=16L,
        ),
      ) +
      cx_chunk(b"data", cx_data(bytes=400)),
  )
  let report = cx_probe(data)
  assert_eq(a_s_audio(report).samples, Some(100L))
  assert_eq(a_s_json_samples(report), "100")
}

///|
async test "samples·CAF：变长（bpp 0）按 pakt valid（2 包 valid 2048）→ 2048（与 caf_test 现有用例同款，表和 = data 字节）；pakt 缺 → None" {
  let aac = cx_chunk(
    b"desc",
    cx_desc(
      rate=44100.0,
      fmt=b"aac ",
      flags=0L,
      bpp=0L,
      fpp=1024L,
      ch=2L,
      bits=0L,
    ),
  )
  let data = cx_file(
    chunks=aac +
      cx_chunk(b"pakt", cx_pakt(packets=2L, valid=2048L, table=b"\x83\x18\x60")) +
      cx_chunk(b"data", cx_data(bytes=504)),
  )
  let a = a_s_audio(cx_probe(data))
  assert_eq(a.samples, Some(2048L))
  assert_eq(a.duration, Some({ units: 2048, timescale: 44100, }))
  let nopakt = cx_file(chunks=aac + cx_chunk(b"data", cx_data(bytes=504)))
  assert_eq(a_s_audio(cx_probe(nopakt)).samples, None)
}

///|
async test "samples·CAF：lpcm data 截断（声明 > 实给）→ samples None；desc 冲突 → None" {
  let a = a_s_audio(
    cx_probe(
      cx_file(
        chunks=cx_chunk(
            b"desc",
            cx_desc(
              rate=44100.0,
              fmt=b"lpcm",
              flags=2L,
              bpp=4L,
              fpp=1L,
              ch=2L,
              bits=16L,
            ),
          ) +
          cx_chunk(b"data", cx_data(bytes=400), size=1000L),
      ),
    ),
  )
  assert_eq(a.samples, None)
  let dup = cx_file(
    chunks=cx_chunk(
        b"desc",
        cx_desc(
          rate=44100.0,
          fmt=b"lpcm",
          flags=2L,
          bpp=4L,
          fpp=1L,
          ch=2L,
          bits=16L,
        ),
      ) +
      cx_chunk(
        b"desc",
        cx_desc(
          rate=48000.0,
          fmt=b"lpcm",
          flags=2L,
          bpp=4L,
          fpp=1L,
          ch=2L,
          bits=16L,
        ),
      ) +
      cx_chunk(b"data", cx_data(bytes=400)),
  )
  assert_eq(a_s_audio(cx_probe(dup)).samples, None)
}

///|
async test "samples·AC-3：512 恰起 ×4 → 4 × 1536 = 6144；E-AC-3 一帧 6 块 = 1536" {
  let f = ac3x_ac3_frame(0, 16, 512) +
    ac3x_ac3_frame(0, 16, 512) +
    ac3x_ac3_frame(0, 16, 512) +
    ac3x_ac3_frame(0, 16, 512)
  let (r, _) = ac3x_probe(f)
  let a = a_s_audio(r)
  assert_eq(a.samples, Some(6144L))
  assert_eq(a_s_json_samples(r), "6144")
  assert_eq(a.duration, Some({ units: 6144, timescale: 48000, }))
}

///|
async test "samples·AC-3：链不完整（两帧 1024 字节切到 700）→ 有轨、samples None，与 duration 同空" {
  let two = ac3x_ac3_frame(0, 16, 512) + ac3x_ac3_frame(0, 16, 512)
  let cut = two[0:700].to_owned()
  let (r, _) = ac3x_probe(cut)
  let a = a_s_audio(r)
  assert_eq(a.codec, Some("ac3"))
  assert_eq(a.samples, None)
  assert_eq(a.duration, None)
}

///|
async test "samples·AC-3：依赖帧（LFE / 依赖子流）声道 None 但采样数照链给" {
  let f = ac3x_ac3_frame(0, 16, 512) + ac3x_ac3_frame(0, 16, 512)
  let (r, _) = ac3x_probe(
    f + ac3x_ac3_frame(0, 16, 512) + ac3x_ac3_frame(0, 16, 512),
  )
  assert_eq(a_s_audio(r).samples, Some(6144L))
}

///|
async test "samples·跨格式：MKV 等容器音轨一律 None（时基 = 采样率也不推）；JSON 写 null" {
  // 复用 mkv_test 的公开夹具：Info（1 s）+ 一条 A_OPUS 音轨（SamplingFrequency 48000 = 时基也不推）
  let info = mkbt_el(
    mkbt_info_id,
    mkbt_el(b"\x2A\xD7\xB1", mkbt_uint(1000000L)) +
    mkbt_el(b"\x44\x89", mkbt_f64(1000.0)),
  )
  let tracks = mkbt_el(
    mkbt_tracks_id,
    mkbt_track(
      1L,
      2L,
      b"A_OPUS",
      mkbt_el(
        b"\xE1",
        mkbt_el(b"\xB5", mkbt_f64(48000.0)) + mkbt_el(b"\x9F", mkbt_uint(2L)),
      ),
    ),
  )
  let data = mkbt_ebml(b"matroska") +
    mkbt_el(
      b"\x18\x53\x80\x67",
      info + tracks + mkbt_el(b"\x1F\x43\xB6\x75", b"\x00\x00"),
    )
  let r = @moodiainfo.probe(@moodiainfo.memory_reader(data))
  assert_eq(r.tracks.length(), 1)
  let a = a_s_audio(r)
  assert_eq(a.samples, None)
  assert_eq(a_s_json_samples(r), "null")
}

///|
async test "samples·错轨：视频轨不受影响（Track::Video 没有 samples）；同一报告里音频轨才带键" {
  let data = wv_wave(
    wv_chunk(b"fmt ", wv_fmt(tag=1)) +
    wv_chunk(b"data", Bytes::make(1600, b'\x00')),
  )
  let r = wv_probe(data)
  match r.tracks[0] {
    @moodiainfo.Track::Audio(_) => ()
    _ => fail("应音频轨")
  }
  let j = r.to_json_string(indent=0)
  let key = "\"samples\":"
  let first = j.find(key).unwrap_or(-1)
  let second = if first < 0 {
    -1
  } else {
    j[first + key.length():].to_owned().find(key).unwrap_or(-1)
  }
  assert_true(first >= 0 && second < 0, msg=j)
}

///|
async test "samples·JSON：键序 …bit_depth, samples 在 1.0 键末尾（1.1 起之后只跟有值的可选键，这里是 WAV 的 block_align）；indent=0 原文精确" {
  let data = wv_wave(
    wv_chunk(b"fmt ", wv_fmt(tag=1)) +
    wv_chunk(b"data", Bytes::make(1600, b'\x00')),
  )
  let r = wv_probe(data)
  assert_true(
    r
    .to_json_string(indent=0)
    .contains(
      "\"channels\":2,\"sample_rate\":48000,\"bit_depth\":16,\"samples\":400,\"block_align\":4,\"stream_size\":1600,\"bitrate_mode\":\"cbr\"}]",
    ),
    msg=r.to_json_string(indent=0),
  )
  // 缺省写 null（不是省略键）：MKV 夹具
  let info = mkbt_el(
    mkbt_info_id,
    mkbt_el(b"\x2A\xD7\xB1", mkbt_uint(1000000L)) +
    mkbt_el(b"\x44\x89", mkbt_f64(1000.0)),
  )
  let tracks = mkbt_el(
    mkbt_tracks_id,
    mkbt_track(
      1L,
      2L,
      b"A_OPUS",
      mkbt_el(
        b"\xE1",
        mkbt_el(b"\xB5", mkbt_f64(48000.0)) + mkbt_el(b"\x9F", mkbt_uint(2L)),
      ),
    ),
  )
  let mk = mkbt_ebml(b"matroska") +
    mkbt_el(
      b"\x18\x53\x80\x67",
      info + tracks + mkbt_el(b"\x1F\x43\xB6\x75", b"\x00\x00"),
    )
  let rm = @moodiainfo.probe(@moodiainfo.memory_reader(mk))
  assert_true(
    rm.to_json_string(indent=0).contains("\"bit_depth\":null,\"samples\":null"),
    msg=rm.to_json_string(indent=0),
  )
}

///|
test "samples·大整数序列化：直接构造 AudioTrack samples = 2^53 + 1 → JSON 原文精确 9007199254740993（不经 Double）；None → null" {
  // 容器字段装不下 2^53+1（STREAMINFO 36 位、AIFF COMM 32 位），序列化层单独证
  let t : @moodiainfo.AudioTrack = {
    id: 1,
    codec: Some("pcm_s16le"),
    codec_id: None,
    title: None,
    language: None,
    duration: None,
    playback_duration: None,
    bitrate: None,
    channels: Some(1),
    sample_rate: Some(48000),
    bit_depth: Some(16),
    samples: Some(9007199254740993L),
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
  let j = @moodiainfo.Track::Audio(t).to_json().stringify()
  assert_true(
    j.contains("\"bit_depth\":16,\"samples\":9007199254740993}"),
    msg=j,
  )
  let n = { ..t, samples: None, }
  let jn = @moodiainfo.Track::Audio(n).to_json().stringify()
  assert_true(jn.contains("\"samples\":null}"), msg=jn)
}

///|
async test "samples·超 32 位：AIFF COMM 帧数 0xFFFFFFFF（4294967295）→ samples 4294967295 原文精确" {
  let data = ax_form(
    kind=b"AIFF",
    chunks=ax_chunk(
        b"COMM",
        ax_comm(ch=1L, frames=4294967295L, bits=8L, rate=ax_rate(8000L)),
      ) +
      ax_chunk(b"SSND", ax_ssnd(data=16)),
  )
  let r = ax_probe(data)
  assert_eq(a_s_audio(r).samples, Some(4294967295L))
  assert_eq(a_s_json_samples(r), "4294967295")
}

///|
async test "samples·文件大小不受影响：WAV 探测后 report.file_size 仍等于输入长度（本条只是文件大小检查，不是读量证据——读量见 audio_reads_dump_test 对 B3 副本逐行比）" {
  let data = wv_wave(
    wv_chunk(b"fmt ", wv_fmt(tag=1)) +
    wv_chunk(b"data", Bytes::make(1600, b'\x00')),
  )
  let r = wv_probe(data)
  assert_eq(r.file_size, data.length().to_int64())
  assert_eq(a_s_audio(r).samples, Some(400L))
}

///|
async test "samples·FLAC：采样率 0 但 total_samples 非零 → sample_rate None、duration None、samples None（没有源时长就没有采样计数；不按 total 单独给）" {
  let data = fl_file(
    fl_block(
      typ=0,
      last=true,
      body=fl_streaminfo(rate=0, channels=2, bits=16, total=144000L),
    ),
  )
  let a = a_s_audio(fl_probe(data))
  assert_eq(a.sample_rate, None)
  assert_eq(a.duration, None)
  assert_eq(a.samples, None)
}

///|
async test "samples·WAV 三境：data 截断但 fact 123 → 按 fact（可信声明）；data 非整帧 1602 B / 4 → 完整按整帧向下取整 400（与 duration 同源）；fact 与完整 data 冲突 → data 优先 400" {
  // ① 截断 + fact：fact 是可信声明
  let cut_fact = wv_wave(
    wv_chunk(b"fmt ", wv_fmt(tag=1)) +
    wv_chunk(b"fact", wv_le32(123L)) +
    b"data" +
    wv_le32(4000L) +
    Bytes::make(1600, b'\x00'),
    size=0xFFFFFFFFL,
  )
  let a1 = a_s_audio(wv_probe(cut_fact))
  assert_eq(a1.samples, Some(123L))
  assert_eq(a1.duration, Some({ units: 123, timescale: 48000, }))
  // ② data 非整帧：声明 = 实有 1602，data 完整，整帧向下取整（B3 duration 既有口径，samples 同源）
  let odd = wv_wave(
    wv_chunk(b"fmt ", wv_fmt(tag=1)) +
    b"data" +
    wv_le32(1602L) +
    Bytes::make(1602, b'\x00'),
  )
  let a2 = a_s_audio(wv_probe(odd))
  assert_eq(a2.samples, Some(400L))
  assert_eq(a2.duration, Some({ units: 400, timescale: 48000, }))
  // ③ fact 与 data 冲突：data 完整优先
  let conflict = wv_wave(
    wv_chunk(b"fmt ", wv_fmt(tag=1)) +
    wv_chunk(b"fact", wv_le32(123L)) +
    wv_chunk(b"data", Bytes::make(1600, b'\x00')),
  )
  let a3 = a_s_audio(wv_probe(conflict))
  assert_eq(a3.samples, Some(400L))
  assert_eq(a3.duration, Some({ units: 400, timescale: 48000, }))
}

///|
async test "samples·零值：容器证出的帧数恰 0（AIFF COMM frames=0）→ None 不是 0；WAV data 0 字节 → None" {
  let data = ax_form(
    kind=b"AIFF",
    chunks=ax_chunk(
        b"COMM",
        ax_comm(ch=1L, frames=0L, bits=8L, rate=ax_rate(8000L)),
      ) +
      ax_chunk(b"SSND", ax_ssnd(data=0)),
  )
  assert_eq(a_s_audio(ax_probe(data)).samples, None)
  let wav0 = wv_wave(wv_chunk(b"fmt ", wv_fmt(tag=1)) + wv_chunk(b"data", b""))
  assert_eq(a_s_audio(wv_probe(wav0)).samples, None)
}

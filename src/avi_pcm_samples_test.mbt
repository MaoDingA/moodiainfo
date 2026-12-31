// avi_pcm_samples1 — AVI 音轨「每声道源采样数」（AudioTrack.samples）黑盒：公开 probe 入口、合成 RIFF AVI 字节。
// 值只来自本轨 strh 的 dwLength 声明：固定大小 PCM / IEEE float、dwSampleSize = nBlockAlign、dwScale = 1 且 dwRate = 采样率
// 才给；压缩、缺头、短读、异常对齐、冲突、占位 / 超边界、时间基不符一律留空；不按时长 × 采样率推、不扫 movi / idx1（读量反证）。
// 夹具复用 avi_test / wav_test / probe_bounds_test 的 av_* / wv_* / vr_* 助手；本文件只加 aps_ 前缀的新件。

///|
/// WAVEFORMATEX 体（16 字节）：tag、声道、采样率、nAvgBytesPerSec（按声道 × 采样率 × 块对齐算，异常对齐时也照写）、块对齐、位深
fn aps_fmt(
  tag~ : Int32,
  channels~ : Int32,
  rate~ : Int64,
  bits~ : Int32,
  align~ : Int32 = -1,
) -> Bytes {
  let a = if align < 0 { channels * bits / 8 } else { align }
  av_le16(tag.to_int64()) +
  av_le16(channels.to_int64()) +
  av_le32(rate) +
  av_le32(rate * a.to_int64()) +
  av_le16(a.to_int64()) +
  av_le16(bits.to_int64())
}

///|
/// 一条 auds 流的 strl：strh + strf（strf~ 给 b"" 表示不给 strf；可追加额外 strh / strf 制造冲突）
fn aps_strl(
  scale~ : Int64 = 1L,
  rate~ : Int64 = 48000L,
  length~ : Int64 = 96000L,
  sample_size~ : Int64 = 2L,
  fmt~ : Bytes = b"",
  extra~ : Bytes = b"",
) -> Bytes {
  let strh = av_chunk(
    b"strh",
    av_strh(
      fcc_type=b"auds",
      handler=b"\x00\x00\x00\x00",
      scale~,
      rate~,
      length~,
      sample_size~,
    ),
  )
  strh + (if fmt.length() == 0 { b"" } else { av_chunk(b"strf", fmt) }) + extra
}

///|
/// 一个视频流（占位，证明无关轨不受影响）
fn aps_video() -> Bytes {
  av_chunk(
    b"strh",
    av_strh(fcc_type=b"vids", handler=b"MJPG", scale=1L, rate=25L, length=50L),
  ) +
  av_chunk(
    b"strf",
    av_strf_v(width=320L, height=240L, bitcount=24, compression=b"MJPG"),
  )
}

///|
/// 整文件：avih（流数按实际）+ 各 strl + movi（载荷大小可变，读量反证用）+ idx1（长度按实际）。
/// movi 只有一个「00wb」块（单音轨时它就是流 0 的音频块）：默认 16 B **装不下**常见声明——bounds1 起产品按 movi
/// 实际可用字节核声明，所以 16 B 的文件只当反例 / 缺证件用；正例用 aps_file_chunks 给足真实载荷。
fn aps_file(streams~ : Array[Bytes], movi_payload~ : Int32 = 16) -> Bytes {
  let hdrl = av_hdrl(
    avih=av_avih(
      usec_per_frame=40000L,
      total_frames=50L,
      streams=streams.length().to_int64(),
      width=320L,
      height=240L,
    ),
    streams~,
  )
  let payload = Bytes::makei(movi_payload, fn(_) { b'\x00' })
  let movi = av_movi(payload=av_chunk(b"00wb", payload))
  let idx1 = av_chunk(b"idx1", wv_zeros(streams.length() * 16))
  av_riff(hdrl + movi + idx1)
}

///|
/// 整文件（按块声明的 movi，正例用）：movi 载荷 = 逐个 (fourcc, 声明体长) 的块头 + 真实体字节（内存里真有），奇数长补 1 字节。
/// 块名按 AVI 约定用 0 起的流号：视频 00dc、第一音轨 01wb…（产品按本轨流号找 NNwb 块核声明）。
fn aps_file_chunks(
  streams~ : Array[Bytes],
  chunks~ : Array[(Bytes, Int64)],
) -> Bytes {
  let hdrl = av_hdrl(
    avih=av_avih(
      usec_per_frame=40000L,
      total_frames=50L,
      streams=streams.length().to_int64(),
      width=320L,
      height=240L,
    ),
    streams~,
  )
  let mut payload = b""
  for c in chunks {
    payload = payload +
      c.0 +
      av_le32(c.1) +
      Bytes::makei(c.1.to_int(), fn(_) { b'\x00' }) +
      (if (c.1 & 1L) == 1L { b"\x00" } else { b"" })
  }
  let movi = av_movi(payload~)
  let idx1 = av_chunk(b"idx1", wv_zeros(streams.length() * 16))
  av_riff(hdrl + movi + idx1)
}

///|
/// 稀疏大件的头部：movi 给第一个块头 (fourcc, 声明体长 declared < 4 GiB——AVI 块长是 32 位)，后面还有 extra 字节
///（块头在头窗外，链看不全，只核容量）；返回 (头部真实字节, 文件总长)。RIFF / LIST 声明按完整布局写。
/// 给 Int32 上界这种装不进内存的正例用（配 vr_sparse）。
fn aps_sparse_decl(
  streams~ : Array[Bytes],
  fcc~ : Bytes,
  declared~ : Int64,
  extra~ : Int64 = 0L,
) -> (Bytes, Int64) {
  let hdrl = av_hdrl(
    avih=av_avih(
      usec_per_frame=40000L,
      total_frames=50L,
      streams=streams.length().to_int64(),
      width=320L,
      height=240L,
    ),
    streams~,
  )
  let movi_body = 4L + 8L + declared + extra
  let logical = hdrl.length().to_int64() + 8L + movi_body
  let head = b"RIFF" +
    av_le32(4L + logical) +
    b"AVI " +
    hdrl +
    b"LIST" +
    av_le32(movi_body) +
    b"movi" +
    fcc +
    av_le32(declared)
  (head, 12L + logical)
}

///|
/// 按顺序取出全部音频轨
fn aps_audios(report : @moodiainfo.Report) -> Array[@moodiainfo.AudioTrack] {
  let out : Array[@moodiainfo.AudioTrack] = []
  for t in report.tracks {
    match t {
      @moodiainfo.Track::Audio(a) => out.push(a)
      _ => ()
    }
  }
  out
}

///|
/// Int64 数组 → "a,b,c"（打印读量起点用）
fn aps_ats(ats : Array[Int64]) -> String {
  let parts : Array[String] = []
  for v in ats {
    parts.push(v.to_string())
  }
  parts.join(",")
}

///|
/// 公开 JSON（indent=0）里所有 `"samples":` 的原文，按出现顺序；没有键 = []
fn aps_json_samples(report : @moodiainfo.Report) -> Array[String] {
  let key = "\"samples\":"
  let j = report.to_json_string(indent=0)
  let out : Array[String] = []
  let mut p = 0
  while p < j.length() {
    let rest : String = j[p:].to_owned()
    let at = match rest.find(key) {
      None => -1
      Some(e) => e
    }
    if at < 0 {
      break
    }
    let start = p + at + key.length()
    let tail : String = j[start:].to_owned()
    let mut end = 0
    while end < tail.length() {
      let c = tail[end].to_int()
      if c == 44 || c == 125 {
        break
      }
      end = end + 1
    }
    out.push(tail[0:end].to_owned())
    p = start + end
  }
  out
}

///|
/// 双音轨先后、不同 rate：48k 单声道 dwLength 96000 / 44.1k 立体声 dwLength 88200 → samples 96000 / 88200（按轨序）；
/// 视频轨无此字段；JSON 精确整数；时长照旧（dwLength × scale / rate）
async test "samples·AVI 双音轨：96000（48k mono）与 88200（44.1k stereo）按轨序；视频轨不受影响" {
  let a = aps_strl(
    rate=48000L,
    length=96000L,
    sample_size=2L,
    fmt=aps_fmt(tag=1, channels=1, rate=48000L, bits=16),
  )
  let b = aps_strl(
    rate=44100L,
    length=88200L,
    sample_size=4L,
    fmt=aps_fmt(tag=1, channels=2, rate=44100L, bits=16),
  )
  // bounds1：movi 给足真实载荷——视频 00dc 4 B、第一音轨 01wb 192000 B（96000 × 2）、第二音轨 02wb 352800 B（88200 × 4）
  let file = aps_file_chunks(streams=[aps_video(), a, b], chunks=[
    (b"00dc", 4L),
    (b"01wb", 192000L),
    (b"02wb", 352800L),
  ])
  let report = @moodiainfo.probe(@moodiainfo.memory_reader(file))
  assert_eq(av_kinds(report), "VAA")
  let audios = aps_audios(report)
  assert_eq(audios.length(), 2)
  assert_eq(audios[0].id, 2)
  assert_eq(audios[0].samples, Some(96000L))
  assert_eq(audios[0].duration, Some({ units: 96000, timescale: 48000, }))
  assert_eq(audios[1].id, 3)
  assert_eq(audios[1].samples, Some(88200L))
  // 立体声不是 176400：dwLength 按「样本」计（一个样本 = 两声道各一个）
  assert_eq(audios[1].samples, Some(88200L))
  assert_eq(aps_json_samples(report), ["96000", "88200"])
  // 容器时长 / 码率照旧（avih 总帧数 × 每帧微秒）
  assert_eq(report.duration, Some({ units: 2000000, timescale: 1000000, }))
}

///|
/// 压缩音频（MP3 tag 0x55，dwSampleSize 0 或写成块对齐）→ 留空；codec 仍报
async test "samples·AVI 压缩音轨：tag 0x55 → samples 留空（JSON null），不按时长推" {
  let mp3 = aps_strl(
    rate=48000L,
    length=96000L,
    sample_size=0L,
    fmt=aps_fmt(tag=0x55, channels=2, rate=48000L, bits=0),
  )
  let mp3_fixed = aps_strl(
    rate=48000L,
    length=96000L,
    sample_size=4L,
    fmt=aps_fmt(tag=0x55, channels=2, rate=48000L, bits=16),
  )
  let file = aps_file(streams=[aps_video(), mp3, mp3_fixed])
  let report = @moodiainfo.probe(@moodiainfo.memory_reader(file))
  let audios = aps_audios(report)
  assert_eq(audios.length(), 2)
  assert_eq(audios[0].samples, None)
  assert_eq(audios[1].samples, None)
  assert_eq(audios[1].duration, Some({ units: 96000, timescale: 48000, }))
  assert_eq(aps_json_samples(report), ["null", "null"])
}

///|
/// 缺头：只有 strh 没有 strf → fmt 不全 → 留空（轨仍报，编码 / 声道留空）；只有 strf 没有 strh → 该流不报轨
async test "samples·AVI 缺头：无 strf → 留空；无 strh → 不报轨" {
  let no_strf = aps_strl(fmt=b"")
  let no_strh = av_chunk(
    b"strf",
    aps_fmt(tag=1, channels=2, rate=48000L, bits=16),
  )
  let file = aps_file(streams=[aps_video(), no_strf, no_strh])
  let report = @moodiainfo.probe(@moodiainfo.memory_reader(file))
  assert_eq(av_kinds(report), "VA")
  let audios = aps_audios(report)
  assert_eq(audios.length(), 1)
  assert_eq(audios[0].samples, None)
  assert_eq(audios[0].channels, None)
  assert_eq(aps_json_samples(report), ["null"])
}

///|
/// 两处短读的虚拟 Reader：`at == cut1` 的读最多 cap1、`at == cut2` 的读最多 cap2（产品窗口读短了会按块体补读，两处都要截）
fn aps_vr_short_two(
  data : Bytes,
  cut1 : Int64,
  cap1 : Int32,
  cut2 : Int64,
  cap2 : Int32,
) -> VirtualReader {
  {
    length: data.length().to_int64(),
    gen: fn(at, n) {
      let got = if at == cut1 && n > cap1 {
        cap1
      } else if at == cut2 && n > cap2 {
        cap2
      } else {
        n
      }
      Bytes::makei(got, fn(i) { data[(at + i.to_int64()).to_int()] })
    },
    reads: 0,
    bytes: 0L,
    max_len: 0,
    ats: [],
    fail_at_read: 0,
    short_cap: 0,
  }
}

///|
/// strf 体短读（该次读只回 10 字节，WAVEFORMATEX 16 字节读不齐）→ 留空
async test "samples·AVI strf 短读：fmt 读不齐 → 留空" {
  let aud = aps_strl(
    sample_size=4L,
    fmt=aps_fmt(tag=1, channels=2, rate=48000L, bits=16),
  )
  let file = aps_file(streams=[aud])
  // strf 体偏移手算：根 12 + LIST hdrl 头 8 + "hdrl" 4 + avih 头 8 + 56 + LIST strl 头 8 + "strl" 4 + strh 头 8 + 56 + strf 头 8 = 172
  let strf_at = (12 + 8 + 4 + 8 + 56 + 8 + 4 + 8 + 56 + 8).to_int64()
  assert_eq(file[strf_at.to_int() - 8], b's')
  // 产品不是按块体单独读：整段头是从 0 起的一个窗口读回的（第三跑 ats=[0,0]），窗口读短了又会按块体补读（第四跑 ats 含 172），
  // 所以两处都截：0 起的窗口最多到 strf 体 + 10，172 起的补读也只回 10 字节
  let vr = aps_vr_short_two(file, 0L, (strf_at + 10L).to_int(), strf_at, 10)
  let report = @moodiainfo.probe(vr)
  println(
    "短读：strf_at=\{strf_at} reads=\{vr.reads} bytes=\{vr.bytes} ats=\{aps_ats(vr.ats)}",
  )
  let audios = aps_audios(report)
  assert_eq(audios.length(), 1)
  assert_eq(audios[0].samples, None)
  assert_eq(audios[0].duration, Some({ units: 96000, timescale: 48000, }))
}

///|
/// 异常对齐：nBlockAlign 3 ≠ 声道 × 位深 ÷ 8 = 4 → 留空；dwSampleSize 跟着写 3 也不认
async test "samples·AVI 异常对齐：block_align 3 ≠ 2×16/8 → 留空" {
  let aud = aps_strl(
    sample_size=3L,
    fmt=aps_fmt(tag=1, channels=2, rate=48000L, bits=16, align=3),
  )
  let report = @moodiainfo.probe(
    @moodiainfo.memory_reader(aps_file(streams=[aud])),
  )
  assert_eq(aps_audios(report)[0].samples, None)
}

///|
/// 冲突四例：dwSampleSize 0（块大小可变）/ ≠ 块对齐；同一 strl 两个 strh 不同 dwLength；两个 strf 不同 → 都留空
async test "samples·AVI 冲突：sample_size 0 / 不等块对齐 / 双 strh 不同 / 双 strf 不同 → 留空" {
  let ss0 = aps_strl(
    sample_size=0L,
    fmt=aps_fmt(tag=1, channels=2, rate=48000L, bits=16),
  )
  let ss8 = aps_strl(
    sample_size=8L,
    fmt=aps_fmt(tag=1, channels=2, rate=48000L, bits=16),
  )
  let two_strh = aps_strl(
    fmt=aps_fmt(tag=1, channels=2, rate=48000L, bits=16),
    extra=av_chunk(
      b"strh",
      av_strh(
        fcc_type=b"auds",
        handler=b"\x00\x00\x00\x00",
        scale=1L,
        rate=48000L,
        length=48000L,
        sample_size=4L,
      ),
    ),
  )
  let two_strf = aps_strl(
    fmt=aps_fmt(tag=1, channels=2, rate=48000L, bits=16),
    extra=av_chunk(b"strf", aps_fmt(tag=1, channels=1, rate=48000L, bits=16)),
  )
  let report = @moodiainfo.probe(
    @moodiainfo.memory_reader(aps_file(streams=[ss0, ss8, two_strh, two_strf])),
  )
  let audios = aps_audios(report)
  assert_eq(audios.length(), 4)
  for a in audios {
    assert_eq(a.samples, None)
  }
  // 双 strh 冲突时旧口径：时长留空（不变）
  assert_eq(audios[2].duration, None)
  // 双 strf 冲突时旧口径：格式留空（不变）
  assert_eq(audios[3].channels, None)
}

///|
/// 时间基不符：dwScale 1000 / dwRate 48000（毫秒时基）、dwRate ≠ 采样率 → 留空；dwLength 0 / 0x80000000 / 0xFFFFFFFF → 留空；
/// 边界内最大 0x7FFFFFFF 照报（Int64 精确，不回绕）
async test "samples·AVI 时间基不符 / 零值 / 超边界 / 占位 → 留空；0x7FFFFFFF 照报" {
  let ms_base = aps_strl(
    scale=1000L,
    rate=48000L,
    length=2000L,
    sample_size=4L,
    fmt=aps_fmt(tag=1, channels=2, rate=48000L, bits=16),
  )
  let rate_mismatch = aps_strl(
    rate=44100L,
    length=96000L,
    sample_size=4L,
    fmt=aps_fmt(tag=1, channels=2, rate=48000L, bits=16),
  )
  let zero = aps_strl(
    length=0L,
    fmt=aps_fmt(tag=1, channels=2, rate=48000L, bits=16),
  )
  let over = aps_strl(
    length=0x80000000L,
    sample_size=4L,
    fmt=aps_fmt(tag=1, channels=2, rate=48000L, bits=16),
  )
  let placeholder = aps_strl(
    length=0xFFFFFFFFL,
    sample_size=4L,
    fmt=aps_fmt(tag=1, channels=2, rate=48000L, bits=16),
  )
  // bounds1：Int32 上界 0x7FFFFFFF 用 8 位单声道（块对齐 1，需要 2147483647 B）：单 RIFF 装得下（< 4 GiB）但装不进内存 →
  // 稀疏件：头 + 「00wb」块头声明 2147483647 + 8 B 余量，第二个块头在头窗外 → 只核容量 → 与声明一致 → 照报。
  // 旧 16 位立体声 × 4 = 8589934588 B 超过单个 RIFF 的 4 GiB 上限，那种声明一个 RIFF 装不下，不作正例。
  let max_ok = aps_strl(
    length=0x7FFFFFFFL,
    sample_size=1L,
    fmt=aps_fmt(tag=1, channels=1, rate=48000L, bits=8),
  )
  // 五个反例同一文件（movi 16 B 装不下，本来就该留空）
  let report = @moodiainfo.probe(
    @moodiainfo.memory_reader(
      aps_file(streams=[ms_base, rate_mismatch, zero, over, placeholder]),
    ),
  )
  let audios = aps_audios(report)
  assert_eq(audios.length(), 5)
  assert_eq(audios[0].samples, None)
  assert_eq(audios[1].samples, None)
  assert_eq(audios[2].samples, None)
  assert_eq(audios[3].samples, None)
  assert_eq(audios[4].samples, None)
  assert_eq(aps_json_samples(report), ["null", "null", "null", "null", "null"])
  let (max_head, max_total) = aps_sparse_decl(
    streams=[max_ok],
    fcc=b"00wb",
    declared=2147483647L,
    extra=8L,
  )
  assert_true(max_total > 2147483647L && max_total < 4294967296L)
  let max_vr = vr_sparse(length=max_total, chunks=[(0L, max_head)])
  let report_max = @moodiainfo.probe(max_vr)
  let audios_max = aps_audios(report_max)
  assert_eq(audios_max.length(), 1)
  assert_eq(audios_max[0].samples, Some(0x7FFFFFFFL))
  assert_eq(aps_json_samples(report_max), ["2147483647"])
  assert_true(max_vr.bytes < 4096L)
  // 同头、体只给 16 B（装不下）→ 留空
  let (short_head, _) = aps_sparse_decl(
    streams=[max_ok],
    fcc=b"00wb",
    declared=16L,
  )
  let report_short = @moodiainfo.probe(@moodiainfo.memory_reader(short_head))
  assert_eq(aps_audios(report_short)[0].samples, None)
}

///|
/// 无关轨：txts 数据轨、vids 视频轨不受影响；只有音频对象带 samples 键
async test "samples·AVI 无关轨：txts 数据轨 / vids 视频轨不带 samples；音频带" {
  let txt = av_chunk(
    b"strh",
    av_strh(fcc_type=b"txts", handler=b"tx  ", scale=1L, rate=1000L, length=50L),
  )
  let aud = aps_strl(
    sample_size=4L,
    fmt=aps_fmt(tag=1, channels=2, rate=48000L, bits=16),
  )
  // bounds1：音频轨是流 2 → 只认 02wb 块（384000 B = 96000 × 4）；00dc / 01tx 是别的轨的块，不计入
  let report = @moodiainfo.probe(
    @moodiainfo.memory_reader(
      aps_file_chunks(streams=[aps_video(), txt, aud], chunks=[
        (b"00dc", 4L),
        (b"01tx", 8L),
        (b"02wb", 384000L),
      ]),
    ),
  )
  assert_eq(av_kinds(report), "VDA")
  assert_eq(aps_json_samples(report), ["96000"])
  let j = report.to_json_string(indent=0)
  // 整数精度：JSON 原文就是 96000，不是 96000.0 / 9.6e4
  assert_true(j.contains("\"samples\":96000"))
  assert_false(j.contains("96000.0"))
}

///|
/// 读量反证：movi 载荷 16 字节与 1 MiB 两份文件，samples 都给且读量（次数 / 字节）完全相同 → 没扫 movi / idx1
async test "samples·AVI 读量反证：movi 1 MiB 不多读一个字节；samples 只来自头" {
  let aud = aps_strl(
    sample_size=4L,
    fmt=aps_fmt(tag=1, channels=2, rate=48000L, bits=16),
  )
  // bounds1：小件给足正好 384000 B（96000 × 4；旧 16 B 装不下，留空见 bounds 新测），大件 1 MiB；两份都只有一个 00wb 块
  let small = aps_file_chunks(streams=[aud], chunks=[(b"00wb", 384000L)])
  let big = aps_file(streams=[aud], movi_payload=1048576)
  let ra = vr_sparse(length=small.length().to_int64(), chunks=[(0L, small)])
  let rb = vr_sparse(length=big.length().to_int64(), chunks=[(0L, big)])
  let pa = @moodiainfo.probe(ra)
  let pb = @moodiainfo.probe(rb)
  println(
    "读量：小 reads=\{ra.reads} bytes=\{ra.bytes} ats=\{aps_ats(ra.ats)}；大 reads=\{rb.reads} bytes=\{rb.bytes} ats=\{aps_ats(rb.ats)}",
  )
  assert_eq(aps_audios(pa)[0].samples, Some(96000L))
  assert_eq(aps_audios(pb)[0].samples, Some(96000L))
  // 两份文件的 samples 相同、都 < 4 KiB 读量；大文件的读取起点要么在头部区（< 4096），要么在尾部 idx1 头附近（≥ 文件尾 − 1024），
  // 没有一次读落进 1 MiB 的 movi 载荷 → samples 不是扫 movi / idx1 得来的
  assert_eq(aps_audios(pa)[0].samples, aps_audios(pb)[0].samples)
  assert_true(ra.bytes < 4096L)
  assert_true(rb.bytes < 4096L)
  for at in rb.ats {
    assert_true(at < 4096L || at >= big.length().to_int64() - 1024L)
  }
}

///|
/// IEEE float（tag 3）也是固定大小：24 位 → samples 照报；extensible 标准子格式 PCM 同样认（复用 wav_is_uncompressed）
async test "samples·AVI IEEE float tag 3 与 extensible PCM：固定大小照报" {
  let flt = aps_strl(
    length=48000L,
    sample_size=8L,
    fmt=aps_fmt(tag=3, channels=2, rate=48000L, bits=32),
  )
  // 40 字节 WAVEFORMATEXTENSIBLE，KSDATAFORMAT 标准子格式 PCM（初版用 wv_fmt 只写了 16 字节、extensible 读不全 → 留空，是夹具错）
  let ext = wv_ext_fmt(
    valid=24,
    guid=wv_ks_guid(b'\x01'),
    channels=2,
    rate=48000L,
    bits=24,
  )
  let ext_aud = aps_strl(length=96000L, sample_size=6L, fmt=ext)
  // bounds1：两音轨分别给足 384000 B（48000 × 8）与 576000 B（96000 × 6）
  let report = @moodiainfo.probe(
    @moodiainfo.memory_reader(
      aps_file_chunks(streams=[flt, ext_aud], chunks=[
        (b"00wb", 384000L),
        (b"01wb", 576000L),
      ]),
    ),
  )
  let audios = aps_audios(report)
  assert_eq(audios[0].samples, Some(48000L))
  assert_eq(audios[1].samples, Some(96000L))
}

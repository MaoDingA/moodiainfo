///|
// AVI 的黑盒测试：合成内存夹具和虚拟 reader 走公开的 probe 入口。
// 覆盖：RIFF 根与 LIST 嵌套（hdrl / strl / odml / INFO）、avih / strh / strf / strn / dmlh、movi / JUNK / idx1 有界跳过、
// 视频单轨 / 音视频 PCM / 多音轨、非整数帧率、负高度、空流、块序与奇数填充、重复冲突、截断、超长声明、I/O 错误与短读、
// >4 GiB 虚拟读、WAV 回归。预期值按 AVI 原始字段与偏移手算，不从实现反推。

///|
fn av_le16(v : Int64) -> Bytes {
  Bytes::from_array([
    (v & 0xFFL).to_int().to_byte(),
    ((v >> 8) & 0xFFL).to_int().to_byte(),
  ])
}

///|
fn av_le32(v : Int64) -> Bytes {
  Bytes::from_array([
    (v & 0xFFL).to_int().to_byte(),
    ((v >> 8) & 0xFFL).to_int().to_byte(),
    ((v >> 16) & 0xFFL).to_int().to_byte(),
    ((v >> 24) & 0xFFL).to_int().to_byte(),
  ])
}

///|
/// chunk：id + 长度（不含填充）+ 体 + 奇数补 1 字节
fn av_chunk(id : Bytes, body : Bytes) -> Bytes {
  let padded = if body.length() % 2 == 1 { body + b"\x00" } else { body }
  id + av_le32(body.length().to_int64()) + padded
}

///|
/// LIST：kind + 子块序列
fn av_list(kind : Bytes, body : Bytes) -> Bytes {
  av_chunk(b"LIST", kind + body)
}

///|
/// RIFF 根：种类 + 长度（体 + 4）+ "AVI " + 体；`size` 不给按实际算，给了就按给的写（做截断 / 超长用例）
fn av_riff(body : Bytes, kind~ : Bytes = b"RIFF", size? : Int64) -> Bytes {
  let n = size.unwrap_or((body.length() + 4).to_int64())
  kind + av_le32(n) + b"AVI " + body
}

///|
/// avih（56 字节）：dwMicroSecPerFrame、dwMaxBytesPerSec、dwPaddingGranularity、dwFlags、dwTotalFrames、dwInitialFrames、
/// dwStreams、dwSuggestedBufferSize、dwWidth、dwHeight、4 个保留
fn av_avih(
  usec_per_frame~ : Int64,
  total_frames~ : Int64,
  streams~ : Int64,
  width~ : Int64 = 1920L,
  height~ : Int64 = 1080L,
  max_bytes~ : Int64 = 0L,
) -> Bytes {
  av_le32(usec_per_frame) +
  av_le32(max_bytes) +
  av_le32(0L) +
  av_le32(0L) +
  av_le32(total_frames) +
  av_le32(0L) +
  av_le32(streams) +
  av_le32(0L) +
  av_le32(width) +
  av_le32(height) +
  wv_zeros(16)
}

///|
/// strh（56 字节）：fccType、fccHandler、dwFlags、wPriority、wLanguage、dwInitialFrames、dwScale、dwRate、dwStart、dwLength、
/// dwSuggestedBufferSize、dwQuality、dwSampleSize、rcFrame（4 个 int16）
fn av_strh(
  fcc_type~ : Bytes,
  handler~ : Bytes,
  scale~ : Int64,
  rate~ : Int64,
  length~ : Int64,
  sample_size~ : Int64 = 0L,
) -> Bytes {
  fcc_type +
  handler +
  av_le32(0L) +
  av_le16(0L) +
  av_le16(0L) +
  av_le32(0L) +
  av_le32(scale) +
  av_le32(rate) +
  av_le32(0L) +
  av_le32(length) +
  av_le32(0L) +
  av_le32(0L) +
  av_le32(sample_size) +
  wv_zeros(8)
}

///|
/// strf 视频 = BITMAPINFOHEADER（40 字节）：biSize 40、biWidth、biHeight（有符号，负 = 自上而下）、biPlanes 1、biBitCount、
/// biCompression、biSizeImage、biXPelsPerMeter、biYPelsPerMeter、biClrUsed、biClrImportant
fn av_strf_v(
  width~ : Int64,
  height~ : Int64,
  bitcount~ : Int32,
  compression~ : Bytes = b"DIB ",
) -> Bytes {
  av_le32(40L) +
  av_le32(width) +
  av_le32(height) +
  av_le16(1L) +
  av_le16(bitcount.to_int64()) +
  compression +
  av_le32(0L) +
  av_le32(0L) +
  av_le32(0L) +
  av_le32(0L) +
  av_le32(0L)
}

///|
/// 常用拼法：一个 hdrl（avih + 若干 strl + 可选 odml/dmlh）
fn av_hdrl(
  avih~ : Bytes,
  streams~ : Array[Bytes],
  dmlh_total? : Int64,
) -> Bytes {
  let mut body = av_chunk(b"avih", avih)
  for s in streams {
    body = body + av_list(b"strl", s)
  }
  if dmlh_total is Some(total) {
    body = body +
      av_list(b"odml", av_chunk(b"dmlh", av_le32(total) + av_le32(0L)))
  }
  av_list(b"hdrl", body)
}

///|
fn av_movi(payload~ : Bytes = b"") -> Bytes {
  av_list(b"movi", payload)
}

///|
fn av_vtrack(report : @moodiainfo.Report) -> @moodiainfo.VideoTrack raise {
  for t in report.tracks {
    match t {
      Video(v) => return v
      _ => ()
    }
  }
  fail("应视频轨")
}

///|
fn av_kinds(report : @moodiainfo.Report) -> String {
  let out = StringBuilder()
  for t in report.tracks {
    out.write_char(
      match t {
        Video(_) => 'V'
        Audio(_) => 'A'
        Subtitle(_) => 'S'
        Data(_) => 'D'
        Timecode(_) => 'T'
        Chapter(_) => 'C'
      },
    )
  }
  out.to_string()
}

///|
async test "AVI 独立字面量：按原始字段与偏移手算的最小文件（视频 24000/1001 × 240 帧 + odml 总 480），每个尺寸都是手算的" {
  // 偏移手算：根头 12；hdrl LIST 头 @12、体 @20（"hdrl"）；avih 头 @24、体 @32（56）→ 88；strl LIST 头 @88、体 @96（"strl"）；
  // strh 头 @100、体 @108（56）→ 164；strn 头 @164、体 @172（3 + 1 补）→ 176；strf 头 @176、体 @184（40）→ 224（strl 止）；
  // odml LIST 头 @224、体 @232（"odml"）；dmlh 头 @236、体 @244（8）→ 252（hdrl 止）；movi LIST 头 @252、体 @260（"movi" + 00dc 空）→ 272；
  // idx1 头 @272、体 @280（16）→ 296。hdrl 体 232 = 0xE8、movi 体 12 = 0x0C、idx1 体 16、RIFF 体 288 = 0x120。
  let file = b"RIFF" +
    b"\x20\x01\x00\x00" +
    b"AVI " +
    b"LIST" +
    b"\xE8\x00\x00\x00" +
    b"hdrl" +
    b"avih" +
    b"\x38\x00\x00\x00" +
    b"\xEC\xA2\x00\x00" + // 41708 μs / 帧（23.976）= 0xA2EC
    b"\x00\x00\x00\x00" +
    b"\x00\x00\x00\x00" +
    b"\x00\x00\x00\x00" +
    b"\xF0\x00\x00\x00" + // dwTotalFrames 240
    b"\x00\x00\x00\x00" +
    b"\x01\x00\x00\x00" + // dwStreams 1
    b"\x00\x00\x00\x00" +
    b"\x80\x07\x00\x00" + // 1920
    b"\x38\x04\x00\x00" + // 1080
    wv_zeros(16) +
    b"LIST" +
    b"\x80\x00\x00\x00" +
    b"strl" +
    b"strh" +
    b"\x38\x00\x00\x00" +
    b"vids" +
    b"H264" +
    b"\x00\x00\x00\x00" +
    b"\x00\x00" +
    b"\x00\x00" +
    b"\x00\x00\x00\x00" +
    b"\xE9\x03\x00\x00" + // dwScale 1001
    b"\xC0\x5D\x00\x00" + // dwRate 24000
    b"\x00\x00\x00\x00" +
    b"\xF0\x00\x00\x00" + // dwLength 240
    b"\x00\x00\x00\x00" +
    b"\x00\x00\x00\x00" +
    b"\x00\x00\x00\x00" +
    wv_zeros(8) +
    b"strn" +
    b"\x03\x00\x00\x00" +
    b"vid\x00" +
    b"strf" +
    b"\x28\x00\x00\x00" +
    b"\x28\x00\x00\x00" +
    b"\x00\x08\x00\x00" + // biWidth 2048
    b"\x00\x04\x00\x00" + // biHeight 1024
    b"\x01\x00" +
    b"\x18\x00" + // biBitCount 24
    b"H264" +
    b"\x00\x00\x00\x00" +
    b"\x00\x00\x00\x00" +
    b"\x00\x00\x00\x00" +
    b"\x00\x00\x00\x00" +
    b"\x00\x00\x00\x00" +
    b"LIST" +
    b"\x14\x00\x00\x00" +
    b"odml" +
    b"dmlh" +
    b"\x08\x00\x00\x00" +
    b"\xE0\x01\x00\x00" + // dmlh dwTotalFrames 480
    b"\x00\x00\x00\x00" +
    b"LIST" +
    b"\x0C\x00\x00\x00" +
    b"movi" +
    b"00dc" +
    b"\x00\x00\x00\x00" +
    b"idx1" +
    b"\x10\x00\x00\x00" +
    wv_zeros(16)
  assert_eq(file.length(), 296)
  // 偏移手算：avih 体 @32；strh 体 @108；strf 体 @184；dmlh 体 @244
  assert_eq(file[32:36].to_owned(), b"\xEC\xA2\x00\x00")
  assert_eq(file[108:112].to_owned(), b"vids")
  assert_eq(file[184:188].to_owned(), b"\x28\x00\x00\x00")
  assert_eq(file[244:248].to_owned(), b"\xE0\x01\x00\x00")
  let report = @moodiainfo.probe(@moodiainfo.memory_reader(file))
  assert_eq(report.container.label(), "AVI")
  assert_eq(report.file_size, 296L)
  assert_eq(report.tracks.length(), 1)
  let v = av_vtrack(report)
  assert_eq(v.id, 1)
  assert_eq(v.codec, Some("h264"))
  assert_eq(v.codec_id, Some("H264"))
  assert_eq(v.title, Some("vid"))
  assert_eq(v.width, 2048)
  assert_eq(v.height, 1024)
  // 帧率 = dwRate ÷ dwScale = 24000/1001（不转浮点）；源时长 = dwLength × dwScale ÷ dwRate = 240240/24000
  assert_eq(v.frame_rate, Some({ num: 24000, den: 1001, }))
  assert_eq(v.duration, Some({ units: 240240, timescale: 24000, }))
  // biBitCount 是像素位数，不是分量位深 → 位深留空；码率没有数据依据 → 留空
  assert_eq(v.bit_depth, None)
  assert_eq(v.bitrate, None)
  // dmlh 总 480 > avih 首段 240，但文件里没有 RIFF AVIX 续段：声明的总数不在文件里 → 矛盾留空（#22 口径）
  assert_eq(report.duration, None)
  assert_eq(report.bitrate, None)
  // 接一个手算的 RIFF AVIX（长度 16：体 = "AVIX" 4 + LIST movi 12；块 24；文件 296 + 24 = 320）→ 续段在文件里，按 dmlh 480 × 41708 μs
  let avix = b"RIFF" +
    b"\x10\x00\x00\x00" +
    b"AVIX" +
    b"LIST" +
    b"\x08\x00\x00\x00" +
    b"movi"
  let with_avix = file + avix
  assert_eq(with_avix.length(), 320)
  let report = @moodiainfo.probe(@moodiainfo.memory_reader(with_avix))
  assert_eq(report.duration, Some({ units: 20019840, timescale: 1000000, }))
  // 总码率 = 整片 320 字节 × 8 ÷ 时长，不是 avih.dwMaxBytesPerSec
  assert_eq(report.bitrate, Some(320L * 8L * 1000000L / 20019840L))
  assert_eq(report.tags.length(), 0)
}

///|
async test "AVI 音视频（PCM 2 声道 48 kHz 16 位，3 秒）+ 多音轨 + 非整数帧率 30000/1001 + 负高度：轨序、id、各轨时长、音频标称码率、INFO 标签" {
  let video = av_chunk(
      b"strh",
      av_strh(
        fcc_type=b"vids",
        handler=b"XVID",
        scale=1001L,
        rate=30000L,
        length=300L,
      ),
    ) +
    av_chunk(
      b"strf",
      av_strf_v(width=640L, height=-480L, bitcount=24, compression=b"XVID"),
    ) +
    av_chunk(b"strn", b"video")
  let pcm = av_chunk(
      b"strh",
      av_strh(
        fcc_type=b"auds",
        handler=b"\x00\x00\x00\x00",
        scale=1L,
        rate=48000L,
        length=144000L,
        sample_size=4L,
      ),
    ) +
    av_chunk(b"strf", wv_fmt(tag=1, channels=2, rate=48000L, bits=16)) +
    av_chunk(b"strn", b"pcm l")
  let pcm2 = av_chunk(
      b"strh",
      av_strh(
        fcc_type=b"auds",
        handler=b"\x00\x00\x00\x00",
        scale=1L,
        rate=44100L,
        length=88200L,
        sample_size=2L,
      ),
    ) +
    av_chunk(b"strf", wv_fmt(tag=1, channels=1, rate=44100L, bits=16)) +
    av_chunk(b"strn", b"pcm r")
  let file = av_riff(
    av_hdrl(
      avih=av_avih(
        usec_per_frame=33367L,
        total_frames=300L,
        streams=3L,
        width=640L,
        height=480L,
        max_bytes=9999999L,
      ),
      streams=[video, pcm, pcm2],
    ) +
    av_movi(
      payload=av_chunk(b"00dc", b"\x00\x00\x00\x00") +
        av_chunk(b"01wb", b"\x00\x00\x00\x00"),
    ) +
    av_chunk(b"idx1", wv_zeros(48)),
  )
  let report = @moodiainfo.probe(@moodiainfo.memory_reader(file))
  assert_eq(report.container.label(), "AVI")
  assert_eq(av_kinds(report), "VAA")
  assert_eq(
    report.duration,
    Some({ units: 300L * 33367L, timescale: 1000000, }),
  )
  let v = av_vtrack(report)
  assert_eq(v.id, 1)
  assert_eq(v.codec, Some("mpeg4"))
  assert_eq(v.codec_id, Some("XVID"))
  assert_eq(v.width, 640)
  assert_eq(v.height, 480)
  assert_eq(v.frame_rate, Some({ num: 30000, den: 1001, }))
  assert_eq(v.duration, Some({ units: 300300, timescale: 30000, }))
  assert_eq(v.title, Some("video"))
  match report.tracks[1] {
    Audio(a) => {
      assert_eq(a.id, 2)
      assert_eq(a.codec, Some("pcm_s16le"))
      assert_eq(a.codec_id, Some("0001"))
      assert_eq(a.channels, Some(2))
      assert_eq(a.sample_rate, Some(48000))
      assert_eq(a.bit_depth, Some(16))
      assert_eq(a.duration, Some({ units: 144000, timescale: 48000, }))
      // 标称码率 = 声道 × 位深 × 采样率（PCM 可证）
      assert_eq(a.bitrate, Some(1536000))
      assert_eq(a.title, Some("pcm l"))
    }
    _ => fail("应音频轨")
  }
  match report.tracks[2] {
    Audio(a) => {
      assert_eq(a.id, 3)
      assert_eq(a.sample_rate, Some(44100))
      assert_eq(a.channels, Some(1))
      assert_eq(a.bitrate, Some(705600))
      assert_eq(a.duration, Some({ units: 88200, timescale: 44100, }))
    }
    _ => fail("应音频轨")
  }
  // INFO 标签在根级：键 = 原始 fourcc
  let info = av_list(
    b"INFO",
    av_chunk(b"INAM", b"标题\x00") +
    av_chunk(b"IART", b"作者\x00") +
    av_chunk(b"ISFT", b"Lavf\x00"),
  )
  let file2 = av_riff(
    av_hdrl(avih=av_avih(usec_per_frame=33367L, total_frames=1L, streams=1L), streams=[
      video,
    ]) +
    info +
    av_movi(),
  )
  let report2 = @moodiainfo.probe(@moodiainfo.memory_reader(file2))
  let tags = StringBuilder()
  for t in report2.tags {
    tags.write_string(t.key)
    tags.write_char('=')
    tags.write_string(t.value)
    tags.write_char(';')
  }
  assert_eq(tags.to_string(), "INAM=标题;IART=作者;ISFT=Lavf;")
}

///|
async test "AVI 空流（strl 只有 strn）、块序（movi 在 hdrl 前、INFO 在 movi 后）、奇数填充：轨数按有 strh 的算、不崩、填充字节越过正确" {
  let video = av_chunk(
      b"strh",
      av_strh(fcc_type=b"vids", handler=b"H264", scale=1L, rate=25L, length=50L),
    ) +
    av_chunk(
      b"strf",
      av_strf_v(width=320L, height=240L, bitcount=24, compression=b"H264"),
    )
  let empty = av_chunk(b"strn", b"nothing") // 没有 strh / strf 的空流
  let file = av_riff(
    av_movi(
      payload=av_chunk(b"00dc", b"\x00\x00\x00\x00") +
        av_chunk(b"JUNK", b"\x01"),
    ) + // JUNK 奇数体：声明 1、补 1
    av_hdrl(avih=av_avih(usec_per_frame=40000L, total_frames=50L, streams=2L), streams=[
      empty, video,
    ]) +
    av_list(b"INFO", av_chunk(b"ICMT", b"x")) +
    av_chunk(b"idx1", wv_zeros(16)),
  )
  let report = @moodiainfo.probe(@moodiainfo.memory_reader(file))
  assert_eq(av_kinds(report), "V")
  let v = av_vtrack(report)
  assert_eq(v.id, 1)
  assert_eq(v.frame_rate, Some({ num: 25, den: 1, }))
  assert_eq(v.duration, Some({ units: 50, timescale: 25, }))
  assert_eq(v.title, None)
  assert_eq(wv_tags(report), [("ICMT", "x")])
}

///|
async test "AVI 重复冲突：两个 avih 总帧数不同 → 容器时长留空；同一 strl 两个 strh 帧率不同 → 轨的时长 / 帧率留空、编码与尺寸保留；dmlh 总帧数少于 avih → 容器时长留空" {
  let video = av_chunk(
      b"strh",
      av_strh(fcc_type=b"vids", handler=b"H264", scale=1L, rate=25L, length=50L),
    ) +
    av_chunk(
      b"strf",
      av_strf_v(width=320L, height=240L, bitcount=24, compression=b"H264"),
    )
  let two_avih = av_list(
    b"hdrl",
    av_chunk(
      b"avih",
      av_avih(usec_per_frame=40000L, total_frames=50L, streams=1L),
    ) +
    av_chunk(
      b"avih",
      av_avih(usec_per_frame=40000L, total_frames=60L, streams=1L),
    ) +
    av_list(b"strl", video),
  )
  let report = @moodiainfo.probe(
    @moodiainfo.memory_reader(av_riff(two_avih + av_movi())),
  )
  assert_eq(report.duration, None)
  assert_eq(av_vtrack(report).duration, Some({ units: 50, timescale: 25, }))
  // 同一 strl 两个 strh：第二个帧率不同 → 冲突
  let bad_strl = av_list(
    b"strl",
    av_chunk(
      b"strh",
      av_strh(fcc_type=b"vids", handler=b"H264", scale=1L, rate=25L, length=50L),
    ) +
    av_chunk(
      b"strh",
      av_strh(
        fcc_type=b"vids",
        handler=b"H264",
        scale=1001L,
        rate=24000L,
        length=50L,
      ),
    ) +
    av_chunk(
      b"strf",
      av_strf_v(width=320L, height=240L, bitcount=24, compression=b"H264"),
    ),
  )
  let report = @moodiainfo.probe(
    @moodiainfo.memory_reader(
      av_riff(
        av_list(
          b"hdrl",
          av_chunk(
            b"avih",
            av_avih(usec_per_frame=40000L, total_frames=50L, streams=1L),
          ) +
          bad_strl,
        ) +
        av_movi(),
      ),
    ),
  )
  let v = av_vtrack(report)
  assert_eq(v.duration, None)
  assert_eq(v.frame_rate, None)
  assert_eq(v.codec, Some("h264"))
  assert_eq(v.width, 320)
  assert_eq(report.duration, Some({ units: 2000000, timescale: 1000000, }))
  // dmlh 总帧数 30 < avih 50：冲突 → 留空
  let report = @moodiainfo.probe(
    @moodiainfo.memory_reader(
      av_riff(
        av_hdrl(
          avih=av_avih(usec_per_frame=40000L, total_frames=50L, streams=1L),
          streams=[video],
          dmlh_total=30L,
        ) +
        av_movi(),
      ),
    ),
  )
  assert_eq(report.duration, None)
}

///|
async test "AVI 截断与超长：RIFF 声明超出文件按文件截；strh 声明 56 只剩 20 → 该流没有事实；strf 声明 1 MiB 只读上限；JUNK 声明 3 GiB 在 >4 GiB 虚拟文件里跳过不读" {
  let video = av_chunk(
      b"strh",
      av_strh(fcc_type=b"vids", handler=b"H264", scale=1L, rate=25L, length=50L),
    ) +
    av_chunk(
      b"strf",
      av_strf_v(width=320L, height=240L, bitcount=24, compression=b"H264"),
    )
  // RIFF 声明比文件大：仍按文件里的块走
  let ok = av_riff(
    av_hdrl(avih=av_avih(usec_per_frame=40000L, total_frames=50L, streams=1L), streams=[
      video,
    ]) +
    av_movi(),
    size=999999L,
  )
  let report = @moodiainfo.probe(@moodiainfo.memory_reader(ok))
  assert_eq(av_vtrack(report).duration, Some({ units: 50, timescale: 25, }))
  // 真截断：RIFF 声明超出文件 → 时长照报（声明）、总码率留空（文件大小不是整片大小）
  assert_eq(report.duration, Some({ units: 2000000, timescale: 1000000, }))
  assert_eq(report.bitrate, None)
  // strh 截断：流没有事实 → 不报轨（avih 时长仍给）
  let cut = av_chunk(
      b"strh",
      av_strh(fcc_type=b"vids", handler=b"H264", scale=1L, rate=25L, length=50L)[:20].to_owned(),
    ) +
    av_chunk(
      b"strf",
      av_strf_v(width=320L, height=240L, bitcount=24, compression=b"H264"),
    )
  let file = av_riff(
    av_hdrl(avih=av_avih(usec_per_frame=40000L, total_frames=50L, streams=1L), streams=[
      cut,
    ]) +
    av_movi(),
  )
  let report = @moodiainfo.probe(@moodiainfo.memory_reader(file))
  assert_eq(report.tracks.length(), 0)
  assert_eq(report.duration, Some({ units: 2000000, timescale: 1000000, }))
  // strf 超长声明：体只读了上限，BITMAPINFOHEADER 前 40 字节够用
  let long_strf = b"strf" +
    av_le32(1048576L) +
    av_strf_v(width=320L, height=240L, bitcount=24, compression=b"H264")
  let long_stream = av_chunk(
      b"strh",
      av_strh(fcc_type=b"vids", handler=b"H264", scale=1L, rate=25L, length=50L),
    ) +
    long_strf
  let body = av_hdrl(
    avih=av_avih(usec_per_frame=40000L, total_frames=50L, streams=1L),
    streams=[long_stream],
  )
  let file = av_riff(body) // 文件到此为止（strf 的 1 MiB 其实不在）
  let report = @moodiainfo.probe(@moodiainfo.memory_reader(file))
  let v = av_vtrack(report)
  assert_eq(v.width, 320)
  assert_eq(v.height, 240)
  // >4 GiB 虚拟文件、单段：RIFF 长度字段 32 位，取可编码的 0xFFFFFFF8（4294967288）；前缀截到 JUNK 头结束（#23 纠正：
  // avi2 把 LIST movi 紧拼在 JUNK 头后，按声明它落在 JUNK 载荷里，是空证明），首段末 12 字节 LIST movi 按绝对偏移放在 a1 − 12；
  // 文件 = 8 + 4294967288 = 4294967296（恰好 4 GiB）。JUNK / movi 都只按尺寸跳过，不读载荷；头窗口（两次读 16 + 512）与后续跳读分列
  let hdrl = av_hdrl(
    avih=av_avih(usec_per_frame=40000L, total_frames=50L, streams=1L),
    streams=[video],
  )
  let (prefix, a1) = avr_first_segment(hdrl~, riff_size=0xFFFFFFF8L)
  let movi_tail = b"LIST" + av_le32(4L) + b"movi"
  let vr = avr_new(length=a1, chunks=[(0L, prefix), (a1 - 12L, movi_tail)])
  let report = @moodiainfo.probe(vr)
  assert_eq(av_vtrack(report).duration, Some({ units: 50, timescale: 25, }))
  // 没有 AVIX、没有 dmlh：单段文件，容器时长 = 首段 50 帧；文件未截断 → 总码率按文件字节
  assert_eq(report.duration, Some({ units: 2000000, timescale: 1000000, }))
  assert_eq(report.bitrate, Some(a1 * 8L / 2L))
  assert_eq(vr.log[0].at, 0L)
  assert_eq(vr.log[0].want, 16)
  assert_eq(vr.log[1].want, 512)
  // JUNK 载荷区 [前缀长, a1 − 12) 禁读：头窗口后每次读取都落在前缀或首段末 LIST 头 + 种类上，实回 = 请求
  let allowed = [(0L, prefix.length().to_int64()), (a1 - 12L, a1)]
  assert_eq(avr_violations(vr, skip=2, allowed~).length(), 0)
  assert_eq(avr_exact_reads(vr, a1 - 12L, 8), 1)
  assert_eq(avr_exact_reads(vr, a1 - 4L, 4), 1)
  assert_true(avr_bytes(vr) <= 1024L)
}

///|
async test "AVI 受限 Reader：头窗口外经 Reader 读（JUNK 600 字节垫在前面）、请求区间完整（不越界）；avih 实际短读（只回 20）→ 容器时长留空；I/O 错误透传；WAVE 不被抢、RIFX 大端 AVI 照读" {
  let video = av_chunk(
      b"strh",
      av_strh(fcc_type=b"vids", handler=b"H264", scale=1L, rate=25L, length=50L),
    ) +
    av_chunk(
      b"strf",
      av_strf_v(width=320L, height=240L, bitcount=24, compression=b"H264"),
    )
  let hdrl = av_hdrl(
    avih=av_avih(usec_per_frame=40000L, total_frames=50L, streams=1L),
    streams=[video],
  )
  let junk = av_chunk(b"JUNK", wv_zeros(600))
  let file = av_riff(junk + hdrl + av_movi())
  // avih 体偏移手算：根 12 + JUNK 块 608 + hdrl LIST 头 8 + "hdrl" 4 + avih 头 8 = 640
  let avih_at = (12 + junk.length() + 8 + 4 + 8).to_int64()
  assert_true(avih_at > 512L)
  let vr = vr_sparse(length=file.length().to_int64(), chunks=[(0L, file)])
  let report = @moodiainfo.probe(vr)
  assert_eq(report.duration, Some({ units: 2000000, timescale: 1000000, }))
  assert_eq(av_vtrack(report).duration, Some({ units: 50, timescale: 25, }))
  for at in vr.ats {
    assert_true(at >= 0L && at < file.length().to_int64())
  }
  assert_true(vr.bytes <= 528L + 1024L)
  // avih 实际短读：只回 20 字节 → 56 字节头读不齐 → 容器时长留空（轨事实仍来自 strh）
  let vr_short = cx_vr_short_at(file, avih_at, 20)
  let report = @moodiainfo.probe(vr_short)
  assert_eq(report.duration, None)
  assert_eq(av_vtrack(report).duration, Some({ units: 50, timescale: 25, }))
  // I/O 错误透传（avih 在窗外，第 2 次读抛）
  let vr_fail = vr_fail(file, 2)
  try @moodiainfo.probe(vr_fail) catch {
    @moodiainfo.ReaderError::Io(source~) =>
      inspect(source, content="virtual read failure")
    _ => fail("应抛 Io")
  } noraise {
    _ => fail("应抛 ReaderError")
  }
  // WAVE 不被抢：同是 RIFF，窗体 WAVE 走 WAV
  let wave = wv_wave(
    wv_chunk(b"fmt ", wv_fmt(tag=1)) + wv_chunk(b"data", wv_zeros(1600)),
  )
  assert_eq(
    @moodiainfo.probe(@moodiainfo.memory_reader(wave)).container.label(),
    "WAV",
  )
  // RIFX 大端：avih / strh / strf 全按大端写
  let be_avih = wv_i32(40000L, be=true) +
    wv_i32(0L, be=true) +
    wv_i32(0L, be=true) +
    wv_i32(0L, be=true) +
    wv_i32(50L, be=true) +
    wv_i32(0L, be=true) +
    wv_i32(1L, be=true) +
    wv_zeros(28)
  let be_strh = b"vids" +
    b"H264" +
    wv_i32(0L, be=true) +
    wv_i16(0, be=true) +
    wv_i16(0, be=true) +
    wv_i32(0L, be=true) +
    wv_i32(1L, be=true) +
    wv_i32(25L, be=true) +
    wv_i32(0L, be=true) +
    wv_i32(50L, be=true) +
    wv_zeros(20)
  let be_strf = wv_i32(40L, be=true) +
    wv_i32(320L, be=true) +
    wv_i32(240L, be=true) +
    wv_i16(1, be=true) +
    wv_i16(24, be=true) +
    b"H264" +
    wv_zeros(20)
  let be_strl = wv_chunk(
    b"LIST",
    b"strl" +
    wv_chunk(b"strh", be_strh, be=true) +
    wv_chunk(b"strf", be_strf, be=true),
    be=true,
  )
  let be_hdrl = wv_chunk(
    b"LIST",
    b"hdrl" + wv_chunk(b"avih", be_avih, be=true) + be_strl,
    be=true,
  )
  let be_body = be_hdrl + wv_chunk(b"LIST", b"movi", be=true)
  let be_file = b"RIFX" +
    wv_i32(be_body.length().to_int64() + 4L, be=true) +
    b"AVI " +
    be_body
  let report = @moodiainfo.probe(@moodiainfo.memory_reader(be_file))
  assert_eq(report.container.label(), "AVI")
  let v = av_vtrack(report)
  assert_eq(v.width, 320)
  assert_eq(v.height, 240)
  assert_eq(v.frame_rate, Some({ num: 25, den: 1, }))
  assert_eq(v.duration, Some({ units: 50, timescale: 25, }))
  assert_eq(report.duration, Some({ units: 2000000, timescale: 1000000, }))
}

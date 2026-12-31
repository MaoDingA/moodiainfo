///|
// CAF 的黑盒测试：合成内存夹具和虚拟 reader 走公开的 probe 入口。
// 覆盖：caff 版本与标志、64 位有符号块长（−1 到文件尾、< −1 停）、desc（f64 采样率 / 格式 ID / 标志 / 每包字节 / 帧数 /
// 声道 / 位深）、data（编辑计数、数据字节）、pakt（有效帧数）、info 标签；PCM 与压缩的帧数口径、矛盾留空、
// 截断、>4 GiB 虚拟读、I/O 错误透传、短读、WAV / MP3 回归。

///|
fn cx_be16(v : Int64) -> Bytes {
  Bytes::from_array([
    ((v >> 8) & 0xFFL).to_int().to_byte(),
    (v & 0xFFL).to_int().to_byte(),
  ])
}

///|
fn cx_be32(v : Int64) -> Bytes {
  Bytes::from_array([
    ((v >> 24) & 0xFFL).to_int().to_byte(),
    ((v >> 16) & 0xFFL).to_int().to_byte(),
    ((v >> 8) & 0xFFL).to_int().to_byte(),
    (v & 0xFFL).to_int().to_byte(),
  ])
}

///|
fn cx_be64(v : Int64) -> Bytes {
  cx_be32(v >> 32) + cx_be32(v & 0xFFFFFFFFL)
}

///|
/// f64 的位模式（大端）
fn cx_f64(d : Double) -> Bytes {
  cx_be64(d.reinterpret_as_int64())
}

///|
fn cx_chunk(id : Bytes, body : Bytes, size~ : Int64 = -2L) -> Bytes {
  id + cx_be64(if size == -2L { body.length().to_int64() } else { size }) + body
}

///|
/// desc 体：采样率、格式 ID、标志、每包字节、每包帧数、声道、位深
fn cx_desc(
  rate~ : Double,
  fmt~ : Bytes,
  flags~ : Int64,
  bpp~ : Int64,
  fpp~ : Int64,
  ch~ : Int64,
  bits~ : Int64,
) -> Bytes {
  cx_f64(rate) +
  fmt +
  cx_be32(flags) +
  cx_be32(bpp) +
  cx_be32(fpp) +
  cx_be32(ch) +
  cx_be32(bits)
}

///|
fn cx_data(bytes~ : Int32) -> Bytes {
  cx_be32(0L) + Bytes::make(bytes, b'\x00')
}

///|
/// pakt 固定头 24 字节：numberPackets 8（大端有符号）、numberValidFrames 8、primingFrames 4、remainderFrames 4；
/// 变长格式（每包字节数 0）时 `table` 是各包长度（7 位变长整数，每条至少 1 字节），和要等于 data 字节
fn cx_pakt(
  packets~ : Int64,
  valid~ : Int64,
  priming~ : Int64 = 0L,
  remainder~ : Int64 = 0L,
  table~ : Bytes = b"",
) -> Bytes {
  cx_be64(packets) +
  cx_be64(valid) +
  cx_be32(priming) +
  cx_be32(remainder) +
  table
}

///|
/// info 体：4 字节条目计数 + 交替的 NUL 结尾键 / 值
fn cx_info(entries~ : Array[(String, String)]) -> Bytes {
  let mut out = cx_be32(entries.length().to_int64())
  for (k, v) in entries {
    out = out + @utf8.encode(k) + b"\x00" + @utf8.encode(v) + b"\x00"
  }
  out
}

///|
fn cx_file(
  chunks~ : Bytes,
  version~ : Int64 = 1L,
  flags~ : Int64 = 0L,
) -> Bytes {
  b"caff" + cx_be16(version) + cx_be16(flags) + chunks
}

///|
async fn cx_probe(data : Bytes) -> @moodiainfo.Report {
  @moodiainfo.probe(@moodiainfo.memory_reader(data))
}

///|
async test "CAF PCM：lpcm 16 位小端（标志位 1 = IsLittleEndian，ffmpeg 真文件写 2）44.1 kHz 立体声、每包 1 帧 4 字节、data 400 字节 → 100 帧；时长 / 码率证出；info 标签" {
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
      cx_chunk(b"data", cx_data(bytes=400)) +
      cx_chunk(
        b"info",
        cx_info(entries=[("title", "caf title"), ("artist", "someone")]),
      ),
  )
  let report = cx_probe(data)
  assert_eq(report.container.label(), "CAF")
  let a = wv_audio(report)
  assert_eq(a.codec, Some("pcm_s16le"))
  assert_eq(a.codec_id, Some("lpcm"))
  assert_eq(a.channels, Some(2))
  assert_eq(a.sample_rate, Some(44100))
  assert_eq(a.bit_depth, Some(16))
  assert_eq(a.duration, Some({ units: 100, timescale: 44100, }))
  assert_eq(a.playback_duration, Some({ units: 100, timescale: 44100, }))
  assert_eq(a.bitrate, Some(1411200))
  assert_eq(report.duration, Some({ units: 100, timescale: 44100, }))
  assert_eq(wv_tags(report), [("title", "caf title"), ("artist", "someone")])
  let json = report.to_json_string(indent=0)
  assert_true(json.contains("\"kind\":\"caf\",\"label\":\"CAF\""))
  // 位 0 浮点、位 1 小端、位 2 有符号整数（CAF 原生大端，置位 1 才是小端）：大端浮点 32 位 pcm_f32be；置位 1 → pcm_f32le
  let report = cx_probe(
    cx_file(
      chunks=cx_chunk(
          b"desc",
          cx_desc(
            rate=48000.0,
            fmt=b"lpcm",
            flags=1L,
            bpp=4L,
            fpp=1L,
            ch=1L,
            bits=32L,
          ),
        ) +
        cx_chunk(b"data", cx_data(bytes=192)),
    ),
  )
  assert_eq(wv_audio(report).codec, Some("pcm_f32be"))
  let report = cx_probe(
    cx_file(
      chunks=cx_chunk(
          b"desc",
          cx_desc(
            rate=48000.0,
            fmt=b"lpcm",
            flags=3L,
            bpp=4L,
            fpp=1L,
            ch=1L,
            bits=32L,
          ),
        ) +
        cx_chunk(b"data", cx_data(bytes=192)),
    ),
  )
  assert_eq(wv_audio(report).codec, Some("pcm_f32le"))
  // 大端有符号 16 位（不置位 1，位 2 = 有符号整数）
  let report = cx_probe(
    cx_file(
      chunks=cx_chunk(
          b"desc",
          cx_desc(
            rate=44100.0,
            fmt=b"lpcm",
            flags=4L,
            bpp=2L,
            fpp=1L,
            ch=1L,
            bits=16L,
          ),
        ) +
        cx_chunk(b"data", cx_data(bytes=44100)),
    ),
  )
  assert_eq(wv_audio(report).codec, Some("pcm_s16be"))
  let report = cx_probe(
    cx_file(
      chunks=cx_chunk(
          b"desc",
          cx_desc(
            rate=8000.0,
            fmt=b"lpcm",
            flags=0L,
            bpp=1L,
            fpp=1L,
            ch=1L,
            bits=8L,
          ),
        ) +
        cx_chunk(b"data", cx_data(bytes=8000)),
    ),
  )
  let a = wv_audio(report)
  // 8 位：CAF 专用声明（CAFFile.h:81-87）没有符号位 → 编码留空，位深 / 时长 / 码率照报
  assert_eq(a.codec, None)
  assert_eq(a.codec_id, Some("lpcm"))
  assert_eq(a.bit_depth, Some(8))
  assert_eq(a.duration, Some({ units: 8000, timescale: 8000, }))
  assert_eq(a.bitrate, Some(64000))
}

///|
async test "CAF 压缩（aac）：帧数来自 pakt 有效帧数；码率 = data 字节 × 8 ÷ 时长；没有 pakt 就留空；PCM 与 pakt 矛盾留空" {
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
  let with_pakt = cx_file(
    chunks=aac +
      // 两包 408 + 96 = 504 = data 字节（0x83 0x18 = 408、0x60 = 96）
      cx_chunk(b"pakt", cx_pakt(packets=2L, valid=2048L, table=b"\x83\x18\x60")) +
      cx_chunk(b"data", cx_data(bytes=504)),
  )
  let report = cx_probe(with_pakt)
  let a = wv_audio(report)
  assert_eq(a.duration, Some({ units: 2048, timescale: 44100, }))
  assert_eq(a.codec, Some("aac"))
  assert_eq(a.codec_id, Some("aac "))
  assert_eq(a.bit_depth, None)
  // 码率 = 504 数据字节 × 8 × 44100 ÷ 2048 = 86821（整数除）
  assert_eq(a.bitrate, Some(86821))
  // 填充：44 包 × 1024 = 45056 = 44100 有效 + 956 remainder（每包帧数来自 desc）→ 时长按有效帧
  let report = cx_probe(
    cx_file(
      chunks=aac +
        cx_chunk(
          b"pakt",
          // 43 × 11 + 31 = 504 = data 字节
          cx_pakt(
            packets=44L,
            valid=44100L,
            remainder=956L,
            table=Bytes::make(43, b'\x0b') + b"\x1f",
          ),
        ) +
        cx_chunk(b"data", cx_data(bytes=504)),
    ),
  )
  let a = wv_audio(report)
  assert_eq(a.duration, Some({ units: 44100, timescale: 44100, }))
  // 旧伪头（20 字节）：截断，不采信
  let report = cx_probe(
    cx_file(
      chunks=aac +
        cx_chunk(b"pakt", cx_be64(2L) + cx_be64(2048L) + cx_be32(0L)) +
        cx_chunk(b"data", cx_data(bytes=504)),
    ),
  )
  assert_eq(wv_audio(report).duration, None)
  // 没有 pakt：帧数缺证 → 时长 / 码率留空，轨仍报
  let report = cx_probe(
    cx_file(chunks=aac + cx_chunk(b"data", cx_data(bytes=504))),
  )
  let a = wv_audio(report)
  assert_eq(a.codec, Some("aac"))
  assert_eq(a.duration, None)
  assert_eq(a.bitrate, None)
  // PCM 算出 100 帧、pakt 说 200 帧：矛盾 → 留空
  let report = cx_probe(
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
        cx_chunk(b"pakt", cx_pakt(packets=100L, valid=200L)) +
        cx_chunk(b"data", cx_data(bytes=400)),
    ),
  )
  let a = wv_audio(report)
  assert_eq(a.duration, None)
  assert_eq(a.bitrate, None)
  // PCM 与 pakt 一致：照常
  let report = cx_probe(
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
        cx_chunk(b"pakt", cx_pakt(packets=100L, valid=100L)) +
        cx_chunk(b"data", cx_data(bytes=400)),
    ),
  )
  assert_eq(wv_audio(report).duration, Some({ units: 100, timescale: 44100, }))
  // 其它已知格式 ID：alac / ulaw / alaw；未知 codec 留空、codec_id 原样
  for
    (fmt, codec) in [
      (b"alac", "alac"),
      (b"ulaw", "pcm_mulaw"),
      (b"alaw", "pcm_alaw"),
    ] {
    let report = cx_probe(
      cx_file(
        chunks=cx_chunk(
            b"desc",
            cx_desc(
              rate=44100.0,
              fmt~,
              flags=0L,
              bpp=0L,
              fpp=1024L,
              ch=2L,
              bits=0L,
            ),
          ) +
          cx_chunk(b"pakt", cx_pakt(packets=1L, valid=1024L, table=b"\x40")),
      ),
    )
    assert_eq(wv_audio(report).codec, Some(codec))
  }
  let report = cx_probe(
    cx_file(
      chunks=cx_chunk(
          b"desc",
          cx_desc(
            rate=44100.0,
            fmt=b"xyz ",
            flags=0L,
            bpp=0L,
            fpp=1024L,
            ch=2L,
            bits=0L,
          ),
        ) +
        cx_chunk(b"pakt", cx_pakt(packets=1L, valid=1024L, table=b"\x40")),
    ),
  )
  let a = wv_audio(report)
  assert_eq(a.codec, None)
  assert_eq(a.codec_id, Some("xyz "))
  assert_eq(a.duration, Some({ units: 1024, timescale: 44100, }))
  assert_eq(a.bitrate, None)
}

///|
async test "CAF 文件头与块长：版本 ≠ 1 不走块；尺寸 −1 = 到文件尾；< −1 停；块越出文件 → 截断、PCM 时长留空；两个 desc 矛盾留空；非整数采样率留空" {
  let desc = cx_chunk(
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
  )
  // 版本 2：只有容器
  let report = cx_probe(
    cx_file(chunks=desc + cx_chunk(b"data", cx_data(bytes=400)), version=2L),
  )
  assert_eq(report.container.label(), "CAF")
  assert_eq(report.tracks.length(), 0)
  // data 尺寸 −1：到文件尾（体 404 字节 = 4 编辑计数 + 400 数据 → 100 帧）
  let data = cx_file(
    chunks=desc + cx_chunk(b"data", cx_data(bytes=400), size=-1L),
  )
  let report = cx_probe(data)
  let a = wv_audio(report)
  assert_eq(a.duration, Some({ units: 100, timescale: 44100, }))
  // 400 × 8 × 44100 ÷ 100 = 1411200
  assert_eq(a.bitrate, Some(1411200))
  // < −1：停 → 没有 data → 时长留空
  let report = cx_probe(
    cx_file(chunks=desc + cx_chunk(b"data", cx_data(bytes=400), size=-5L)),
  )
  let a = wv_audio(report)
  assert_eq(a.channels, Some(2))
  assert_eq(a.duration, None)
  // 声明的 data 比文件大：截断 → PCM 帧数不从截断的数据算 → 时长 / 码率留空
  let report = cx_probe(
    cx_file(chunks=desc + cx_chunk(b"data", cx_data(bytes=400), size=1000000L)),
  )
  let a = wv_audio(report)
  assert_eq(a.duration, None)
  assert_eq(a.bitrate, None)
  // 两个 desc 不同：矛盾 → 留空；相同：照常
  let desc2 = cx_chunk(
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
  )
  let report = cx_probe(
    cx_file(chunks=desc + desc2 + cx_chunk(b"data", cx_data(bytes=400))),
  )
  let a = wv_audio(report)
  assert_eq(a.duration, None)
  assert_eq(a.sample_rate, Some(44100))
  let report = cx_probe(
    cx_file(chunks=desc + desc + cx_chunk(b"data", cx_data(bytes=400))),
  )
  assert_eq(wv_audio(report).duration, Some({ units: 100, timescale: 44100, }))
  // 非整数采样率（44100.5）：采样率留空 → 时长 / 码率留空、轨仍报
  let report = cx_probe(
    cx_file(
      chunks=cx_chunk(
          b"desc",
          cx_desc(
            rate=44100.5,
            fmt=b"lpcm",
            flags=2L,
            bpp=4L,
            fpp=1L,
            ch=2L,
            bits=16L,
          ),
        ) +
        cx_chunk(b"data", cx_data(bytes=400)),
    ),
  )
  let a = wv_audio(report)
  assert_eq(a.sample_rate, None)
  assert_eq(a.duration, None)
  assert_eq(a.bitrate, None)
  // 没有 desc：只有容器
  let report = cx_probe(cx_file(chunks=cx_chunk(b"data", cx_data(bytes=400))))
  assert_eq(report.tracks.length(), 0)
  // 头不足
  let report = cx_probe(b"caff" + cx_be16(1L))
  assert_eq(report.tracks.length(), 0)
}

///|
async test "CAF info：交替 NUL 结尾键值、UTF-8 中文、落单的串不收、最多 256 条；uuid / chan 等块跳过" {
  let info = cx_info(entries=[("曲名", "夜曲"), ("comment", "中文注释")]) +
    b"lonely"
  let report = cx_probe(
    cx_file(
      chunks=cx_chunk(b"uuid", Bytes::make(16, b'\x01')) +
        cx_chunk(
          b"desc",
          cx_desc(
            rate=44100.0,
            fmt=b"lpcm",
            flags=2L,
            bpp=2L,
            fpp=1L,
            ch=1L,
            bits=16L,
          ),
        ) +
        cx_chunk(b"chan", Bytes::make(16, b'\x00')) +
        cx_chunk(b"info", info) +
        cx_chunk(b"data", cx_data(bytes=400)),
    ),
  )
  let a = wv_audio(report)
  assert_eq(a.duration, Some({ units: 200, timescale: 44100, }))
  assert_eq(wv_tags(report), [("曲名", "夜曲"), ("comment", "中文注释")])
  // 300 对：只收 256 条
  let mut big = cx_be32(300L)
  let mut i = 0
  while i < 300 {
    big = big + b"k\x00v\x00"
    i = i + 1
  }
  let report = cx_probe(cx_file(chunks=cx_chunk(b"info", big)))
  assert_eq(report.tags.length(), 256)
  // 不足 4 字节的 info：不收
  let report = cx_probe(cx_file(chunks=cx_chunk(b"info", b"k\x00")))
  assert_eq(report.tags.length(), 0)
}

///|
async test "CAF 读量有界：>4 GiB 虚拟文件（data 尺寸 −1）只读头窗口；I/O 错误透传；短读不崩" {
  let desc = cx_chunk(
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
  )
  let head = cx_file(chunks=desc + cx_chunk(b"data", cx_be32(0L), size=-1L))
  let total = 4294967296L + 16L
  let data_bytes = total - 8L - desc.length().to_int64() - 12L - 4L
  let vr = vr_sparse(length=total, chunks=[(0L, head)])
  let report = @moodiainfo.probe(vr)
  assert_eq(report.file_size, total)
  let a = wv_audio(report)
  assert_eq(a.channels, Some(2))
  let frames = data_bytes / 4L
  assert_eq(a.duration, Some({ units: frames, timescale: 44100, }))
  assert_true(vr.bytes <= 528L)
  // I/O：desc 放在头窗口外（前面垫 600 字节的 uuid 块），第 3 次读（desc 体）抛 I/O
  let data = cx_file(
    chunks=cx_chunk(b"uuid", Bytes::make(600, b'\x00')) +
      desc +
      cx_chunk(b"data", cx_data(bytes=400)),
  )
  let vr = vr_fail(data, 3)
  try @moodiainfo.probe(vr) catch {
    @moodiainfo.ReaderError::Io(source~) =>
      inspect(source, content="virtual read failure")
    _ => fail("应抛 Io")
  } noraise {
    _ => fail("应抛 ReaderError")
  }
  let vr = vr_short(data, 20)
  let report = @moodiainfo.probe(vr)
  assert_eq(report.container.label(), "CAF")
}

///|
async test "pakt 固定头 24 字节：包数 / 有效帧数各 8 字节有符号（ffmpeg 真文件形状）；负数、超量级、截断、与 desc 每包帧数 + priming + remainder 矛盾都不采信" {
  let aac = cx_chunk(
    b"desc",
    cx_desc(
      rate=44100.0,
      fmt=b"aac ",
      flags=0L,
      bpp=0L,
      fpp=4096L,
      ch=2L,
      bits=0L,
    ),
  )
  // 11 包 × 4096 = 45056 = 44100 有效 + 0 priming + 956 remainder（真样本 caf_alac.caf 的形状）
  let ff = cx_be64(11L) +
    cx_be64(44100L) +
    cx_be32(0L) +
    cx_be32(956L) +
    Bytes::make(10, b'\x20') +
    b"\x24"
  let report = cx_probe(
    cx_file(
      chunks=aac + cx_chunk(b"pakt", ff) + cx_chunk(b"data", cx_data(bytes=356)),
    ),
  )
  let a = wv_audio(report)
  assert_eq(a.duration, Some({ units: 44100, timescale: 44100, }))
  assert_eq(a.bitrate, Some(2848))
  // 负包数 / 负有效帧数 / 截断到 20 字节 / 包数 × 每包帧数 对不上的超大包数：都不采信
  for
    bad in [
      cx_be64(-1L) + cx_be64(44100L) + cx_be32(0L) + cx_be32(956L),
      cx_be64(11L) + cx_be64(-5L) + cx_be32(0L) + cx_be32(956L),
      cx_be64(11L) + cx_be64(44100L) + cx_be32(0L),
      cx_be64(0x100000003L) + cx_be64(44100L) + cx_be32(0L) + cx_be32(956L),
      cx_be64(0x300000000L) + cx_be64(44100L) + cx_be32(0L) + cx_be32(956L),
    ] {
    let report = cx_probe(
      cx_file(
        chunks=aac +
          cx_chunk(b"pakt", bad) +
          cx_chunk(b"data", cx_data(bytes=356)),
      ),
    )
    assert_eq(wv_audio(report).duration, None)
  }
  let tbl = Bytes::make(10, b'\x20') + b"\x24"
  // 包数 × 每包帧数 ≠ 有效 + priming + remainder：矛盾 → 留空
  let report = cx_probe(
    cx_file(
      chunks=aac +
        cx_chunk(
          b"pakt",
          cx_be64(11L) + cx_be64(40000L) + cx_be32(0L) + cx_be32(956L) + tbl,
        ) +
        cx_chunk(b"data", cx_data(bytes=356)),
    ),
  )
  assert_eq(wv_audio(report).duration, None)
  let report = cx_probe(
    cx_file(
      chunks=aac +
        cx_chunk(
          b"pakt",
          cx_be64(11L) + cx_be64(44100L) + cx_be32(100L) + cx_be32(956L) + tbl,
        ) +
        cx_chunk(b"data", cx_data(bytes=356)),
    ),
  )
  assert_eq(wv_audio(report).duration, None)
  // 一致（priming 100、remainder 956 → 有效 44000）就认
  let report = cx_probe(
    cx_file(
      chunks=aac +
        cx_chunk(
          b"pakt",
          cx_be64(11L) + cx_be64(44000L) + cx_be32(100L) + cx_be32(956L) + tbl,
        ) +
        cx_chunk(b"data", cx_data(bytes=356)),
    ),
  )
  assert_eq(
    wv_audio(report).duration,
    Some({ units: 44000, timescale: 44100, }),
  )
}

///|
async test "desc 与 PCM 步长矛盾 / 数据余数 / 重复 data / 编辑计数短读 → 时长 / 码率留空；轨仍报" {
  // lpcm 16 位 2 声道却每包 3 字节：矛盾
  let report = cx_probe(
    cx_file(
      chunks=cx_chunk(
          b"desc",
          cx_desc(
            rate=44100.0,
            fmt=b"lpcm",
            flags=2L,
            bpp=3L,
            fpp=1L,
            ch=2L,
            bits=16L,
          ),
        ) +
        cx_chunk(b"data", cx_data(bytes=600)),
    ),
  )
  let a = wv_audio(report)
  assert_eq(a.codec, Some("pcm_s16le"))
  assert_eq(a.duration, None)
  assert_eq(a.bitrate, None)
  // 数据 401 字节不是 4 的倍数：有余数 → 不报伪精确时长
  let report = cx_probe(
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
        cx_chunk(b"data", cx_data(bytes=401)),
    ),
  )
  let a = wv_audio(report)
  assert_eq(a.duration, None)
  assert_eq(a.bitrate, None)
  // 重复 data：矛盾
  let report = cx_probe(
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
        cx_chunk(b"data", cx_data(bytes=400)) +
        cx_chunk(b"data", cx_data(bytes=400)),
    ),
  )
  let a = wv_audio(report)
  assert_eq(a.duration, None)
  assert_eq(a.bitrate, None)
  // 编辑计数短读（data 体只 2 字节）：data 字节留空
  let report = cx_probe(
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
        cx_chunk(b"data", b"\x00\x00"),
    ),
  )
  let a = wv_audio(report)
  assert_eq(a.channels, Some(2))
  assert_eq(a.duration, None)
  // 浮点 32 位 1 声道每包 4 字节、数据 192 → 一致 → 48 帧
  let report = cx_probe(
    cx_file(
      chunks=cx_chunk(
          b"desc",
          cx_desc(
            rate=48000.0,
            fmt=b"lpcm",
            flags=1L,
            bpp=4L,
            fpp=1L,
            ch=1L,
            bits=32L,
          ),
        ) +
        cx_chunk(b"data", cx_data(bytes=192)),
    ),
  )
  assert_eq(wv_audio(report).duration, Some({ units: 48, timescale: 48000, }))
}

///|
async test "版本 / 标志 / −1 只许 data / Int64 回绕：版本 1 标志任意都走块；desc 尺寸 −1 不认（停）；块尺寸接近 Int64 最大不回绕、标截断；data 尺寸 −1 到文件尾" {
  let desc = cx_chunk(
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
  )
  // 文件头标志 1（有 uuid 块）：照常
  let report = cx_probe(
    cx_file(
      chunks=cx_chunk(b"uuid", Bytes::make(16, b'\x01')) +
        desc +
        cx_chunk(b"data", cx_data(bytes=400)),
      flags=1L,
    ),
  )
  assert_eq(wv_audio(report).duration, Some({ units: 100, timescale: 44100, }))
  // desc 尺寸 −1：不是 data → 停，没有 desc 事实
  let report = cx_probe(
    cx_file(
      chunks=b"desc" +
        cx_be64(-1L) +
        cx_desc(
          rate=44100.0,
          fmt=b"lpcm",
          flags=2L,
          bpp=4L,
          fpp=1L,
          ch=2L,
          bits=16L,
        ),
    ),
  )
  assert_eq(report.tracks.length(), 0)
  // 块尺寸 Int64 最大：不回绕、标截断、范围按文件截，不崩
  let report = cx_probe(
    cx_file(
      chunks=b"junk" +
        cx_be64(0x7FFFFFFFFFFFFFFFL) +
        b"\x00\x00" +
        desc +
        cx_chunk(b"data", cx_data(bytes=400)),
    ),
  )
  assert_eq(report.tracks.length(), 0)
  // data 尺寸 Int64 最大：截断 → PCM 时长留空
  let report = cx_probe(
    cx_file(
      chunks=desc +
        cx_chunk(b"data", cx_data(bytes=400), size=0x7FFFFFFFFFFFFFFFL),
    ),
  )
  let a = wv_audio(report)
  assert_eq(a.channels, Some(2))
  assert_eq(a.duration, None)
  // data 尺寸 −1：到文件尾
  let report = cx_probe(
    cx_file(chunks=desc + cx_chunk(b"data", cx_data(bytes=400), size=-1L)),
  )
  assert_eq(wv_audio(report).duration, Some({ units: 100, timescale: 44100, }))
}

///|
async test "CAF 读量上限：1025 个零尺寸小块停在上限、后面的 desc 不读；data 大块（1 MiB）不读载荷；受限替身只放行头窗口" {
  let mut many = b""
  let mut i = 0
  while i < 1025 {
    many = many + b"junk" + cx_be64(0L)
    i = i + 1
  }
  let report = cx_probe(
    cx_file(
      chunks=many +
        cx_chunk(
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
        ),
    ),
  )
  assert_eq(report.tracks.length(), 0)
  // 1 MiB data：只读头窗口 + 块头（都在头窗口里）
  let desc = cx_chunk(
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
  )
  let head = cx_file(
    chunks=desc + b"data" + cx_be64(1048576L + 4L) + cx_be32(0L),
  )
  let total = head.length().to_int64() + 1048576L
  let vr = vr_sparse(length=total, chunks=[(0L, head)])
  let report = @moodiainfo.probe(vr)
  let a = wv_audio(report)
  assert_eq(a.duration, Some({ units: 262144, timescale: 44100, }))
  assert_true(vr.bytes <= 528L)
}

///|
/// 对 `cut_at` 起的读取最多只回 `cap` 字节（模拟 Reader 对窗外的块体短读）；其余照文件内容
fn cx_vr_short_at(data : Bytes, cut_at : Int64, cap : Int32) -> VirtualReader {
  {
    length: data.length().to_int64(),
    gen: fn(at, n) {
      let got = if at == cut_at && n > cap { cap } else { n }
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
/// 对 `cut_at` 起、长度恰为 4 的读取只回 `cut` 字节（模拟 Reader 对 data 编辑计数短读）；其余照文件内容
fn cx_vr_edit_short(data : Bytes, cut_at : Int64, cut : Int32) -> VirtualReader {
  {
    length: data.length().to_int64(),
    gen: fn(at, n) {
      if at == cut_at && n == 4 {
        Bytes::make(cut, b'\x00')
      } else {
        Bytes::makei(n, fn(i) { data[(at + i.to_int64()).to_int()] })
      }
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
async test "data 在预读窗外：Reader 对编辑计数（声明 ≥ 4 字节）只回 2 / 0 字节 → 时长 / 码率留空，desc 事实保留；正常回 4 字节照给；声明只 2 字节本来就留空" {
  let desc = cx_chunk(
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
  )
  // 600 字节的 free 块把 data 块推到 512 字节预读窗之外
  let free = cx_chunk(b"free", Bytes::make(600, b'\x00'))
  let data_at = (8 + desc.length() + free.length() + 12).to_int64()
  let file = cx_file(chunks=desc + free + cx_chunk(b"data", cx_data(bytes=400)))
  assert_true(data_at > 512L)
  assert_eq(file.length() > 512, true)
  for (cut, label) in [(2, "回 2"), (0, "回 0")] {
    let vr = cx_vr_edit_short(file, data_at, cut)
    let report = @moodiainfo.probe(vr)
    let a = wv_audio(report)
    assert_eq(a.channels, Some(2))
    assert_eq(a.sample_rate, Some(44100))
    assert_eq(a.codec, Some("pcm_s16le"))
    assert_eq(a.duration, None)
    assert_eq(a.bitrate, None)
    assert_eq(report.duration, None)
    assert_eq(report.bitrate, None)
    ignore(label)
  }
  // 正常回 4 字节：照给
  let vr_ok = cx_vr_edit_short(file, data_at, 4)
  let a = wv_audio(@moodiainfo.probe(vr_ok))
  assert_eq(a.duration, Some({ units: 100, timescale: 44100, }))
  assert_eq(a.bitrate, Some(1411200))
  // 声明只 2 字节（旧口径）：留空
  let a = wv_audio(
    cx_probe(cx_file(chunks=desc + cx_chunk(b"data", b"\x00\x00"))),
  )
  assert_eq(a.duration, None)
  assert_eq(a.bitrate, None)
}

///|
async test "首块尾靠近 Int64.max：size − pos 不足 12 字节时不再读、不回绕（没有任何读取落在最后 12 字节内）；csz = Int64.max 按文件截、标截断" {
  let size = 0x7FFFFFFFFFFFFFFFL
  // 第一块 free 的尺寸让块尾 = size − 5（之后只剩 5 字节，不足一个块头）
  let csz = size - 5L - 20L
  let head = b"caff" + b"\x00\x01" + b"\x00\x00" + b"free" + cx_be64(csz)
  let vr = vr_sparse(length=size, chunks=[(0L, head)])
  let report = @moodiainfo.probe(vr)
  assert_eq(report.container.label(), "CAF")
  assert_eq(report.tracks.length(), 0)
  for at in vr.ats {
    assert_true(at < size - 12L)
  }
  assert_true(vr.reads <= 3)
  // 块尺寸 Int64.max：越出文件 → 截断标记、范围按文件截，后面的 data 读不到
  let desc = cx_chunk(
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
  )
  let head2 = b"caff" +
    b"\x00\x01" +
    b"\x00\x00" +
    desc +
    b"free" +
    cx_be64(0x7FFFFFFFFFFFFFFFL) +
    cx_chunk(b"data", cx_data(bytes=400))
  let vr2 = vr_sparse(length=2000L, chunks=[(0L, head2)])
  let report = @moodiainfo.probe(vr2)
  let a = wv_audio(report)
  assert_eq(a.channels, Some(2))
  assert_eq(a.duration, None)
  for at in vr2.ats {
    assert_true(at < 2000L)
  }
}

///|
async test "PCM 步长矛盾 / 余数 / 截断时 pakt 不能绕过：2 声道 16 位 bpp 3 + 300 字节 + 自洽 pakt(100,100,0,0) → 轨与容器时长 / 码率留空、声道 / 采样率 / 编码保留；bpp 4 + 401 字节 + 同 pakt → 留空；data 截断 + 同 pakt → 留空" {
  let pakt = cx_chunk(
    b"pakt",
    cx_be64(100L) + cx_be64(100L) + cx_be32(0L) + cx_be32(0L),
  )
  let bad_stride = cx_chunk(
    b"desc",
    cx_desc(
      rate=44100.0,
      fmt=b"lpcm",
      flags=2L,
      bpp=3L,
      fpp=1L,
      ch=2L,
      bits=16L,
    ),
  )
  let report = cx_probe(
    cx_file(chunks=bad_stride + cx_chunk(b"data", cx_data(bytes=300)) + pakt),
  )
  let a = wv_audio(report)
  assert_eq(a.channels, Some(2))
  assert_eq(a.sample_rate, Some(44100))
  assert_eq(a.codec, Some("pcm_s16le"))
  assert_eq(a.duration, None)
  assert_eq(a.bitrate, None)
  assert_eq(report.duration, None)
  assert_eq(report.bitrate, None)
  // pakt 在 data 前（顺序无关）
  let report = cx_probe(
    cx_file(chunks=pakt + cx_chunk(b"data", cx_data(bytes=300)) + bad_stride),
  )
  assert_eq(wv_audio(report).duration, None)
  // 余数：bpp 4、401 字节
  let ok_desc = cx_chunk(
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
  )
  let report = cx_probe(
    cx_file(chunks=ok_desc + cx_chunk(b"data", cx_data(bytes=401)) + pakt),
  )
  assert_eq(wv_audio(report).duration, None)
  assert_eq(wv_audio(report).bitrate, None)
  // data 声明越出文件（截断）+ 自洽 pakt：不能靠 pakt 给时长
  let report = cx_probe(
    cx_file(
      chunks=ok_desc + cx_chunk(b"data", cx_data(bytes=400), size=4000L) + pakt,
    ),
  )
  assert_eq(wv_audio(report).duration, None)
  assert_eq(wv_audio(report).bitrate, None)
}

///|
async test "合法填充：PCM 总帧（data ÷ bpp = 包数）与有效帧分开——data 404 字节 = 101 包、pakt(101, 100, 1, 0) → 时长 100 帧、码率按 PCM；pakt(101, 99, 1, 1) → 99 帧；没有 pakt → 101 帧" {
  let desc = cx_chunk(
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
  )
  let data = cx_chunk(b"data", cx_data(bytes=404))
  let report = cx_probe(
    cx_file(
      chunks=desc +
        data +
        cx_chunk(
          b"pakt",
          cx_be64(101L) + cx_be64(100L) + cx_be32(1L) + cx_be32(0L),
        ),
    ),
  )
  let a = wv_audio(report)
  assert_eq(a.duration, Some({ units: 100, timescale: 44100, }))
  assert_eq(a.bitrate, Some(1411200))
  let report = cx_probe(
    cx_file(
      chunks=desc +
        data +
        cx_chunk(
          b"pakt",
          cx_be64(101L) + cx_be64(99L) + cx_be32(1L) + cx_be32(1L),
        ),
    ),
  )
  assert_eq(wv_audio(report).duration, Some({ units: 99, timescale: 44100, }))
  let report = cx_probe(cx_file(chunks=desc + data))
  assert_eq(wv_audio(report).duration, Some({ units: 101, timescale: 44100, }))
  // 包数 ≠ data ÷ bpp（pakt 说 100 包）：矛盾 → 留空
  let report = cx_probe(
    cx_file(
      chunks=desc +
        data +
        cx_chunk(
          b"pakt",
          cx_be64(100L) + cx_be64(100L) + cx_be32(0L) + cx_be32(0L),
        ),
    ),
  )
  assert_eq(wv_audio(report).duration, None)
}

///|
async test "pakt 边界：priming / remainder 最高位置位（按有符号读是负）→ 不采信；64 位包数 2^32+3 定长自洽 → 虚拟 Reader 真声明足量才认、实 data 356 字节矛盾则拒；变长无包表 → 拒；乘法 / 加法溢出用可编码值（fpp ≤ 2^32−1）先核" {
  let alac = cx_chunk(
    b"desc",
    cx_desc(rate=44100.0, fmt=b"alac", flags=0L, bpp=0L, fpp=1L, ch=2L, bits=0L),
  )
  let data = cx_chunk(b"data", cx_data(bytes=356))
  // 有符号负的 priming / remainder
  for
    bad in [
      cx_be64(11L) + cx_be64(100L) + cx_be32(0x80000000L) + cx_be32(0L),
      cx_be64(11L) + cx_be64(100L) + cx_be32(0L) + cx_be32(0xFFFFFFFFL),
    ] {
    let report = cx_probe(cx_file(chunks=alac + cx_chunk(b"pakt", bad) + data))
    assert_eq(wv_audio(report).duration, None)
  }
  // 64 位包数：定长格式（每包 4 字节）2^32 + 3 包 × 1 帧 = 有效 2^32 + 3，自洽 → 认（不被 32 位截断；定长不看包表）
  let big = 0x100000003L
  let cbr = cx_chunk(
    b"desc",
    cx_desc(rate=44100.0, fmt=b"alac", flags=0L, bpp=4L, fpp=1L, ch=2L, bits=0L),
  )
  let report = cx_probe(
    cx_file(
      chunks=cbr +
        cx_chunk(
          b"pakt",
          cx_be64(big) + cx_be64(big) + cx_be32(0L) + cx_be32(0L),
        ) +
        data,
    ),
  )
  // 拒绝例（#19 指出）：定长 4 字节 × (2^32 + 3) 包 ≈ 16 GiB，却只有 356 字节 data → 包数 × 步长 ≠ data → 矛盾
  assert_eq(wv_audio(report).duration, None)
  assert_eq(wv_audio(report).bitrate, None)
  // 正例：虚拟 Reader 真声明足量——data 到文件尾，data 字节 = 包数 × 4，不落大文件
  let head = b"caff" +
    b"\x00\x01" +
    b"\x00\x00" +
    cbr +
    cx_chunk(b"pakt", cx_be64(big) + cx_be64(big) + cx_be32(0L) + cx_be32(0L)) +
    b"data" +
    cx_be64(-1L)
  let data_at = head.length().to_int64() + 4L
  let total = data_at + big * 4L
  let vr = vr_sparse(length=total, chunks=[(0L, head)])
  let report = @moodiainfo.probe(vr)
  let a = wv_audio(report)
  assert_eq(a.duration, Some({ units: big, timescale: 44100, }))
  assert_eq(a.bitrate, Some(1411200))
  assert_true(vr.bytes <= 528L)
  // 变长格式却没有任何包表：表装不下这么多包 → 留空
  let report = cx_probe(
    cx_file(
      chunks=alac +
        cx_chunk(
          b"pakt",
          cx_be64(big) + cx_be64(big) + cx_be32(0L) + cx_be32(0L),
        ) +
        data,
    ),
  )
  assert_eq(wv_audio(report).duration, None)
  // 乘法溢出（可编码值）：fpp = 2^32 − 1、包数 2^32 + 3 → 包数 > Int64 最大 ÷ fpp → 留空
  let wide = cx_chunk(
    b"desc",
    cx_desc(
      rate=44100.0,
      fmt=b"alac",
      flags=0L,
      bpp=4L,
      fpp=0xFFFFFFFFL,
      ch=2L,
      bits=0L,
    ),
  )
  let report = cx_probe(
    cx_file(
      chunks=wide +
        cx_chunk(
          b"pakt",
          cx_be64(0x100000003L) + cx_be64(1L) + cx_be32(0L) + cx_be32(0L),
        ) +
        data,
    ),
  )
  assert_eq(wv_audio(report).duration, None)
  // 加法溢出：有效帧（Int64 最大 − 5）+ priming 2^31 − 1 + remainder 2^31 − 1 会回绕 → 留空
  let wide2 = cx_chunk(
    b"desc",
    cx_desc(rate=44100.0, fmt=b"alac", flags=0L, bpp=4L, fpp=1L, ch=2L, bits=0L),
  )
  let report = cx_probe(
    cx_file(
      chunks=wide2 +
        cx_chunk(
          b"pakt",
          cx_be64(0x7FFFFFFFFFFFFFFAL) +
          cx_be64(0x7FFFFFFFFFFFFFFAL - 5L) +
          cx_be32(0x7FFFFFFFL) +
          cx_be32(0x7FFFFFFFL),
        ) +
        data,
    ),
  )
  assert_eq(wv_audio(report).duration, None)
}

///|
async test "定长压缩包：包数 × 每包字节 要等于 data 字节——自洽认；不整除 / 少包 / 多包都拒（pakt 在 data 前、后两种块序）；PCM fpp ≠ 1 或步长无效不得被 pakt 绕过" {
  let cbr = cx_chunk(
    b"desc",
    cx_desc(rate=44100.0, fmt=b"alac", flags=0L, bpp=4L, fpp=1L, ch=2L, bits=0L),
  )
  // 自洽：12 包 × 4 = 48 = data
  let ok = cx_chunk(
    b"pakt",
    cx_be64(12L) + cx_be64(12L) + cx_be32(0L) + cx_be32(0L),
  )
  let d48 = cx_chunk(b"data", cx_data(bytes=48))
  let a = wv_audio(cx_probe(cx_file(chunks=cbr + ok + d48)))
  assert_eq(a.duration, Some({ units: 12, timescale: 44100, }))
  assert_eq(a.bitrate, Some(1411200))
  let a = wv_audio(cx_probe(cx_file(chunks=cbr + d48 + ok)))
  assert_eq(a.duration, Some({ units: 12, timescale: 44100, }))
  // 不整除：data 50（12 × 4 = 48 ≠ 50），两种块序
  let d50 = cx_chunk(b"data", cx_data(bytes=50))
  let a = wv_audio(cx_probe(cx_file(chunks=cbr + ok + d50)))
  assert_eq(a.duration, None)
  assert_eq(a.bitrate, None)
  let a = wv_audio(cx_probe(cx_file(chunks=cbr + d50 + ok)))
  assert_eq(a.duration, None)
  // 少包：10 包 × 4 = 40 ≠ 48；多包：13 包 × 4 = 52 ≠ 48（两种块序）
  for
    bad in [
      cx_be64(10L) + cx_be64(10L) + cx_be32(0L) + cx_be32(0L),
      cx_be64(13L) + cx_be64(13L) + cx_be32(0L) + cx_be32(0L),
    ] {
    let p = cx_chunk(b"pakt", bad)
    assert_eq(wv_audio(cx_probe(cx_file(chunks=cbr + p + d48))).duration, None)
    assert_eq(wv_audio(cx_probe(cx_file(chunks=cbr + d48 + p))).duration, None)
  }
  // PCM fpp = 2（每包 2 帧 × 8 字节）+ 自洽 pakt(50, 100, 0, 0) + data 400：data ÷ bpp = 50 包 ≠ 可核的总帧口径 → 不被 pakt 绕过
  let pcm2 = cx_chunk(
    b"desc",
    cx_desc(
      rate=44100.0,
      fmt=b"lpcm",
      flags=2L,
      bpp=8L,
      fpp=2L,
      ch=2L,
      bits=16L,
    ),
  )
  let p50 = cx_chunk(
    b"pakt",
    cx_be64(50L) + cx_be64(100L) + cx_be32(0L) + cx_be32(0L),
  )
  let a = wv_audio(
    cx_probe(cx_file(chunks=pcm2 + p50 + cx_chunk(b"data", cx_data(bytes=400)))),
  )
  assert_eq(a.duration, None)
  assert_eq(a.bitrate, None)
  // PCM 步长无效（bpp 0）+ 自洽 pakt → 留空
  let pcm0 = cx_chunk(
    b"desc",
    cx_desc(
      rate=44100.0,
      fmt=b"lpcm",
      flags=2L,
      bpp=0L,
      fpp=1L,
      ch=2L,
      bits=16L,
    ),
  )
  let p100 = cx_chunk(
    b"pakt",
    cx_be64(100L) + cx_be64(100L) + cx_be32(0L) + cx_be32(0L),
  )
  let a = wv_audio(
    cx_probe(
      cx_file(chunks=pcm0 + p100 + cx_chunk(b"data", cx_data(bytes=400))),
    ),
  )
  assert_eq(a.duration, None)
}

///|
async test "包表读量上限 64 切在多字节变长值中间是预算截断（和未知、按有效帧给），不是表坏；真实体尾截断才是坏；100 个 1 字节包 data 100 自洽；已读前缀和已超过 data 必错；重复 pakt 同头不同表拒（两种块序）；定长格式不按变长解释包表" {
  let desc = cx_chunk(
    b"desc",
    cx_desc(rate=44100.0, fmt=b"alac", flags=0L, bpp=0L, fpp=1L, ch=2L, bits=0L),
  )
  // 39 个单字节 + 0x81 0x00 跨第 64 字节：这只表示 40 包（39 × 1 + 128 = 167 字节），体长 65、只读到 64 → 预算截断 →
  // 和未知 → 按有效帧给；正例：40 包 40 帧、data 167
  let tbl_cross = Bytes::make(39, b'\x01') + b"\x81\x00"
  let body_cross = cx_be64(40L) +
    cx_be64(40L) +
    cx_be32(0L) +
    cx_be32(0L) +
    tbl_cross
  assert_eq(body_cross.length(), 65)
  let report = cx_probe(
    cx_file(
      chunks=desc +
        cx_chunk(b"pakt", body_cross) +
        cx_chunk(b"data", cx_data(bytes=167)),
    ),
  )
  let a = wv_audio(report)
  assert_eq(a.duration, Some({ units: 40, timescale: 44100, }))
  assert_eq(a.bitrate, Some(167 * 8 * 44100 / 40))
  // 反例（#20 指出）：同一张表却说 41 包、data 41——前缀末的 0x81 说明本包至少还要 1 字节，余量放不下第 41 包；
  // 而且已知下界 39 + 128 = 167 > 41 → 不可认
  let body_cross41 = cx_be64(41L) +
    cx_be64(41L) +
    cx_be32(0L) +
    cx_be32(0L) +
    tbl_cross
  let report = cx_probe(
    cx_file(
      chunks=desc +
        cx_chunk(b"pakt", body_cross41) +
        cx_chunk(b"data", cx_data(bytes=41)),
    ),
  )
  assert_eq(wv_audio(report).duration, None)
  assert_eq(wv_audio(report).bitrate, None)
  // 真实体尾截断：声明 40 包、表 39 × 0x01 + 0x80（第 40 个值没有后续）→ 表坏 → 留空
  let body_cut = cx_be64(40L) +
    cx_be64(40L) +
    cx_be32(0L) +
    cx_be32(0L) +
    Bytes::make(39, b'\x01') +
    b"\x80"
  let report = cx_probe(
    cx_file(
      chunks=desc +
        cx_chunk(b"pakt", body_cut) +
        cx_chunk(b"data", cx_data(bytes=40)),
    ),
  )
  assert_eq(wv_audio(report).duration, None)
  // 100 个 1 字节包、表 100 字节、data 100：只读到 64 → 和未知不核 → 自洽正例
  let body100 = cx_be64(100L) +
    cx_be64(100L) +
    cx_be32(0L) +
    cx_be32(0L) +
    Bytes::make(100, b'\x01')
  let report = cx_probe(
    cx_file(
      chunks=desc +
        cx_chunk(b"pakt", body100) +
        cx_chunk(b"data", cx_data(bytes=100)),
    ),
  )
  assert_eq(wv_audio(report).duration, Some({ units: 100, timescale: 44100, }))
  // 已读前缀和已超过 data：100 包、每包 10 字节、data 50 → 前 40 个就读出 400 > 50 → 必错
  let body10 = cx_be64(100L) +
    cx_be64(100L) +
    cx_be32(0L) +
    cx_be32(0L) +
    Bytes::make(100, b'\x0a')
  let report = cx_probe(
    cx_file(
      chunks=desc +
        cx_chunk(b"pakt", body10) +
        cx_chunk(b"data", cx_data(bytes=50)),
    ),
  )
  assert_eq(wv_audio(report).duration, None)
  // 重复 pakt 同头不同表：第一张和 = 356、第二张 300 → 矛盾（两种块序）；同头同表不矛盾
  let ff_desc = cx_chunk(
    b"desc",
    cx_desc(
      rate=44100.0,
      fmt=b"alac",
      flags=0L,
      bpp=0L,
      fpp=4096L,
      ch=2L,
      bits=0L,
    ),
  )
  let hdr = cx_be64(11L) + cx_be64(44100L) + cx_be32(0L) + cx_be32(956L)
  let p1 = cx_chunk(b"pakt", hdr + Bytes::make(10, b'\x20') + b"\x24")
  // 第二张：10 × 32 + 300（0x82 0x2c = 300）= 620 ≠ 356（旧构造 0x00 0xac 0x02 是 12 个值、和 5954，注释写 300 是错的）
  let p2 = cx_chunk(b"pakt", hdr + Bytes::make(10, b'\x20') + b"\x82\x2c")
  let d356 = cx_chunk(b"data", cx_data(bytes=356))
  assert_eq(
    wv_audio(cx_probe(cx_file(chunks=ff_desc + p1 + d356 + p2))).duration,
    None,
  )
  assert_eq(
    wv_audio(cx_probe(cx_file(chunks=ff_desc + p2 + p1 + d356))).duration,
    None,
  )
  assert_eq(
    wv_audio(cx_probe(cx_file(chunks=ff_desc + p1 + d356 + p1))).duration,
    Some({ units: 44100, timescale: 44100, }),
  )
  // 同头、同和、不同表（#20 指出）：2 包 [1, 3] 与 [2, 2]，和都是 4 = data → 两张表互相矛盾（两种块序）；完全相同才认
  let two = cx_chunk(
    b"desc",
    cx_desc(rate=44100.0, fmt=b"alac", flags=0L, bpp=0L, fpp=1L, ch=2L, bits=0L),
  )
  let hdr2 = cx_be64(2L) + cx_be64(2L) + cx_be32(0L) + cx_be32(0L)
  let t13 = cx_chunk(b"pakt", hdr2 + b"\x01\x03")
  let t22 = cx_chunk(b"pakt", hdr2 + b"\x02\x02")
  let d4 = cx_chunk(b"data", cx_data(bytes=4))
  assert_eq(
    wv_audio(cx_probe(cx_file(chunks=two + t13 + d4 + t22))).duration,
    None,
  )
  assert_eq(
    wv_audio(cx_probe(cx_file(chunks=two + t22 + d4 + t13))).duration,
    None,
  )
  let a = wv_audio(cx_probe(cx_file(chunks=two + t13 + d4 + t13)))
  assert_eq(a.duration, Some({ units: 2, timescale: 44100, }))
  // 超限的两张表：只比有证据的可读前缀——前缀不同 → 矛盾；前缀相同但都没读全 → 证明不了一致 → 不报精确值
  let hdr100 = cx_be64(100L) + cx_be64(100L) + cx_be32(0L) + cx_be32(0L)
  let big_a = cx_chunk(b"pakt", hdr100 + Bytes::make(100, b'\x01'))
  let big_b = cx_chunk(b"pakt", hdr100 + b"\x02" + Bytes::make(99, b'\x01'))
  let d100 = cx_chunk(b"data", cx_data(bytes=100))
  assert_eq(
    wv_audio(cx_probe(cx_file(chunks=two + big_a + d100 + big_b))).duration,
    None,
  )
  assert_eq(
    wv_audio(cx_probe(cx_file(chunks=two + big_a + d100 + big_a))).duration,
    None,
  )
  // Reader 实回短于请求（完整 35 字节 pakt 只回 24 / 30）：不是预算截断，不放行（pakt 放在预读窗外）
  let real = cx_chunk(
    b"desc",
    cx_desc(
      rate=44100.0,
      fmt=b"alac",
      flags=0L,
      bpp=0L,
      fpp=4096L,
      ch=2L,
      bits=0L,
    ),
  )
  let pakt35 = cx_chunk(b"pakt", hdr + Bytes::make(10, b'\x20') + b"\x24")
  assert_eq(pakt35.length(), 12 + 35)
  let free = cx_chunk(b"free", Bytes::make(600, b'\x00'))
  let file_a = cx_file(chunks=real + free + pakt35 + d356)
  let pakt_at_a = (8 + real.length() + free.length() + 12).to_int64()
  assert_true(pakt_at_a > 512L)
  let report = @moodiainfo.probe(cx_vr_short_at(file_a, pakt_at_a, 24))
  let a = wv_audio(report)
  assert_eq(a.codec, Some("alac"))
  assert_eq(a.duration, None)
  assert_eq(a.bitrate, None)
  let file_b = cx_file(chunks=real + free + d356 + pakt35)
  let pakt_at_b = (8 + real.length() + free.length() + d356.length() + 12).to_int64()
  let report = @moodiainfo.probe(cx_vr_short_at(file_b, pakt_at_b, 30))
  let a = wv_audio(report)
  assert_eq(a.duration, None)
  assert_eq(a.bitrate, None)
  // 同一位置正常回满 35：照给
  let a = wv_audio(@moodiainfo.probe(cx_vr_short_at(file_a, pakt_at_a, 35)))
  assert_eq(a.duration, Some({ units: 44100, timescale: 44100, }))
  // 定长格式：包表字节不按变长解释（截断的 0x80 不算坏）
  let cbr = cx_chunk(
    b"desc",
    cx_desc(rate=44100.0, fmt=b"alac", flags=0L, bpp=4L, fpp=1L, ch=2L, bits=0L),
  )
  let report = cx_probe(
    cx_file(
      chunks=cbr +
        cx_chunk(
          b"pakt",
          cx_be64(12L) + cx_be64(12L) + cx_be32(0L) + cx_be32(0L) + b"\x80",
        ) +
        cx_chunk(b"data", cx_data(bytes=48)),
    ),
  )
  assert_eq(wv_audio(report).duration, Some({ units: 12, timescale: 44100, }))
}

///|
async test "data 编辑计数短读 + 自洽 pakt（两种块序）→ 轨与总报告的时长 / 码率都留空；完全缺 data + 自洽 pakt → 时长照有效帧、轨码率与总码率留空（不把头文件当完整音频）" {
  let cbr = cx_chunk(
    b"desc",
    cx_desc(rate=44100.0, fmt=b"alac", flags=0L, bpp=4L, fpp=1L, ch=2L, bits=0L),
  )
  let p12 = cx_chunk(
    b"pakt",
    cx_be64(12L) + cx_be64(12L) + cx_be32(0L) + cx_be32(0L),
  )
  let d48 = cx_chunk(b"data", cx_data(bytes=48))
  let free = cx_chunk(b"free", Bytes::make(600, b'\x00'))
  // data 放到预读窗外，Reader 对编辑计数只回 2 字节；pakt 在 data 前 / 后
  let file_a = cx_file(chunks=cbr + free + p12 + d48)
  let data_at_a = (8 + cbr.length() + free.length() + p12.length() + 12).to_int64()
  assert_true(data_at_a > 512L)
  let report = @moodiainfo.probe(cx_vr_edit_short(file_a, data_at_a, 2))
  let a = wv_audio(report)
  assert_eq(a.codec, Some("alac"))
  assert_eq(a.duration, None)
  assert_eq(a.bitrate, None)
  assert_eq(report.duration, None)
  assert_eq(report.bitrate, None)
  let file_b = cx_file(chunks=cbr + free + d48 + p12)
  let data_at_b = (8 + cbr.length() + free.length() + 12).to_int64()
  assert_true(data_at_b > 512L)
  let report = @moodiainfo.probe(cx_vr_edit_short(file_b, data_at_b, 2))
  let a = wv_audio(report)
  assert_eq(a.duration, None)
  assert_eq(a.bitrate, None)
  assert_eq(report.duration, None)
  assert_eq(report.bitrate, None)
  // 完全缺 data：时长按有效帧；轨码率、总码率都留空
  let report = cx_probe(cx_file(chunks=cbr + p12))
  let a = wv_audio(report)
  assert_eq(a.duration, Some({ units: 12, timescale: 44100, }))
  assert_eq(a.bitrate, None)
  assert_eq(report.duration, Some({ units: 12, timescale: 44100, }))
  assert_eq(report.bitrate, None)
}

///|
async test "变包长（bpp 0）包表：真 ALAC 11 包 10×32 + 36 = 356 的独立字节 → 认；包长和 ≠ data 字节 → 留空；表短于最小长度（包数 > 表字节）→ 留空；变长值截断（末字节 0x80 无后续）→ 留空；表超出读量上限（包数 > 可读字节）→ 不核和、按有效帧给" {
  let alac = cx_chunk(
    b"desc",
    cx_desc(
      rate=44100.0,
      fmt=b"alac",
      flags=0L,
      bpp=0L,
      fpp=4096L,
      ch=2L,
      bits=0L,
    ),
  )
  let table = Bytes::make(10, b'\x20') + b"\x24"
  let hdr = cx_be64(11L) + cx_be64(44100L) + cx_be32(0L) + cx_be32(956L)
  let report = cx_probe(
    cx_file(
      chunks=alac +
        cx_chunk(b"pakt", hdr + table) +
        cx_chunk(b"data", cx_data(bytes=356)),
    ),
  )
  let a = wv_audio(report)
  assert_eq(a.duration, Some({ units: 44100, timescale: 44100, }))
  assert_eq(a.bitrate, Some(2848))
  // 包长和 356 ≠ data 353：矛盾 → 时长 / 码率留空
  let report = cx_probe(
    cx_file(
      chunks=alac +
        cx_chunk(b"pakt", hdr + table) +
        cx_chunk(b"data", cx_data(bytes=353)),
    ),
  )
  assert_eq(wv_audio(report).duration, None)
  assert_eq(wv_audio(report).bitrate, None)
  // 多字节变长值：0x82 0x00 = 256；11 包里一包 256、其余 32 → 和 = 10×32 + 224 + 32 = 576；data 576 → 认
  let table2 = Bytes::make(9, b'\x20') + b"\x82\x00" + b"\x20"
  let report = cx_probe(
    cx_file(
      chunks=alac +
        cx_chunk(b"pakt", hdr + table2) +
        cx_chunk(b"data", cx_data(bytes=576)),
    ),
  )
  assert_eq(
    wv_audio(report).duration,
    Some({ units: 44100, timescale: 44100, }),
  )
  // 表短于最小长度：11 包至少 11 字节，只给 5
  let report = cx_probe(
    cx_file(
      chunks=alac +
        cx_chunk(b"pakt", hdr + table[:5].to_owned()) +
        cx_chunk(b"data", cx_data(bytes=356)),
    ),
  )
  assert_eq(wv_audio(report).duration, None)
  // 变长值截断：末字节 0x80 后没有后续
  let report = cx_probe(
    cx_file(
      chunks=alac +
        cx_chunk(b"pakt", hdr + table[:10].to_owned() + b"\x80") +
        cx_chunk(b"data", cx_data(bytes=356)),
    ),
  )
  assert_eq(wv_audio(report).duration, None)
  // 表超出读量上限：100 包至少 100 字节，体只读 64 → 不核和，按有效帧给；data 100 = 100 包 × 1 字节，自洽
  let hdr100 = cx_be64(100L) +
    cx_be64(100L) +
    cx_be32(0L) +
    cx_be32(409600L - 100L)
  let alac1 = cx_chunk(
    b"desc",
    cx_desc(
      rate=44100.0,
      fmt=b"alac",
      flags=0L,
      bpp=0L,
      fpp=4096L,
      ch=2L,
      bits=0L,
    ),
  )
  let report = cx_probe(
    cx_file(
      chunks=alac1 +
        cx_chunk(b"pakt", hdr100 + Bytes::make(100, b'\x01')) +
        cx_chunk(b"data", cx_data(bytes=100)),
    ),
  )
  assert_eq(wv_audio(report).duration, Some({ units: 100, timescale: 44100, }))
}

///|
async test "CAF lpcm 标志（按本机 SDK CAFFile.h:81-87 的 CAF 专用声明：只有位 0 浮点、位 1 小端）：其它位不解释、不猜；8 位符号无 CAF 依据 → 编码留空；16 / 24 / 32 位整数按有符号；浮点位深 16 / 整数位深 12 / 位深 0 → 留空；位深与帧数照报" {
  let data = cx_chunk(b"data", cx_data(bytes=400))
  // 位 8 置位（CAF 专用声明里没有）：不解释 → 16 位小端照报，帧数照算
  let report = cx_probe(
    cx_file(
      chunks=cx_chunk(
          b"desc",
          cx_desc(
            rate=44100.0,
            fmt=b"lpcm",
            flags=0x102L,
            bpp=4L,
            fpp=1L,
            ch=2L,
            bits=16L,
          ),
        ) +
        data,
    ),
  )
  let a = wv_audio(report)
  assert_eq(a.codec, Some("pcm_s16le"))
  assert_eq(a.bit_depth, Some(16))
  assert_eq(a.duration, Some({ units: 100, timescale: 44100, }))
  // 浮点 + 位 2（通用 ASBD 的 signed 位，CAF 专用声明没有）：不套用 → 浮点 32 位大端
  let report = cx_probe(
    cx_file(
      chunks=cx_chunk(
          b"desc",
          cx_desc(
            rate=44100.0,
            fmt=b"lpcm",
            flags=5L,
            bpp=4L,
            fpp=1L,
            ch=1L,
            bits=32L,
          ),
        ) +
        cx_chunk(b"data", cx_data(bytes=400)),
    ),
  )
  let a = wv_audio(report)
  assert_eq(a.codec, Some("pcm_f32be"))
  assert_eq(a.codec_id, Some("lpcm"))
  // 浮点位深 16 → 留空
  let report = cx_probe(
    cx_file(
      chunks=cx_chunk(
          b"desc",
          cx_desc(
            rate=44100.0,
            fmt=b"lpcm",
            flags=1L,
            bpp=2L,
            fpp=1L,
            ch=1L,
            bits=16L,
          ),
        ) +
        cx_chunk(b"data", cx_data(bytes=400)),
    ),
  )
  assert_eq(wv_audio(report).codec, None)
  // 浮点 64 位小端 → pcm_f64le
  let report = cx_probe(
    cx_file(
      chunks=cx_chunk(
          b"desc",
          cx_desc(
            rate=48000.0,
            fmt=b"lpcm",
            flags=3L,
            bpp=16L,
            fpp=1L,
            ch=2L,
            bits=64L,
          ),
        ) +
        cx_chunk(b"data", cx_data(bytes=480)),
    ),
  )
  let a = wv_audio(report)
  assert_eq(a.codec, Some("pcm_f64le"))
  assert_eq(a.duration, Some({ units: 30, timescale: 48000, }))
  // 整数位深 12 → 留空；位深 0 → 留空
  let report = cx_probe(
    cx_file(
      chunks=cx_chunk(
          b"desc",
          cx_desc(
            rate=44100.0,
            fmt=b"lpcm",
            flags=0L,
            bpp=2L,
            fpp=1L,
            ch=1L,
            bits=12L,
          ),
        ) +
        cx_chunk(b"data", cx_data(bytes=400)),
    ),
  )
  assert_eq(wv_audio(report).codec, None)
  let report = cx_probe(
    cx_file(
      chunks=cx_chunk(
          b"desc",
          cx_desc(
            rate=44100.0,
            fmt=b"lpcm",
            flags=0L,
            bpp=2L,
            fpp=1L,
            ch=1L,
            bits=0L,
          ),
        ) +
        cx_chunk(b"data", cx_data(bytes=400)),
    ),
  )
  assert_eq(wv_audio(report).codec, None)
  // 8 位：CAF 专用声明没有符号位，AudioConverter.h:542 的通用清单 8 位分 signed / unsigned → 无依据，留空；位 2 也不套用
  for flags in [0L, 4L] {
    let report = cx_probe(
      cx_file(
        chunks=cx_chunk(
            b"desc",
            cx_desc(
              rate=44100.0,
              fmt=b"lpcm",
              flags~,
              bpp=1L,
              fpp=1L,
              ch=1L,
              bits=8L,
            ),
          ) +
          cx_chunk(b"data", cx_data(bytes=400)),
      ),
    )
    let a = wv_audio(report)
    assert_eq(a.codec, None)
    assert_eq(a.codec_id, Some("lpcm"))
    assert_eq(a.bit_depth, Some(8))
  }
}

///|
async test "没有 data 只有 pakt（压缩）：时长按有效帧、码率留空；desc / pakt 都在预读窗外时经 Reader 短读（pakt 不足 24 字节）→ 留空" {
  let alac = cx_chunk(
    b"desc",
    cx_desc(
      rate=44100.0,
      fmt=b"alac",
      flags=0L,
      bpp=4L,
      fpp=4096L,
      ch=2L,
      bits=0L,
    ),
  )
  let report = cx_probe(
    cx_file(
      chunks=alac +
        cx_chunk(
          b"pakt",
          cx_be64(11L) + cx_be64(44100L) + cx_be32(0L) + cx_be32(956L),
        ),
    ),
  )
  let a = wv_audio(report)
  assert_eq(a.duration, Some({ units: 44100, timescale: 44100, }))
  assert_eq(a.bitrate, None)
  // 容器总码率按文件大小 ÷ 时长照算（文件大小与时长都是事实）
  // pakt 放到预读窗外，Reader 对它的第一次读（≤ 64 字节）只回 20 字节 → 头不完整 → 留空
  let free = cx_chunk(b"free", Bytes::make(600, b'\x00'))
  let pakt_body_at = (8 + alac.length() + free.length() + 12).to_int64()
  let file = cx_file(
    chunks=alac +
      free +
      cx_chunk(
        b"pakt",
        cx_be64(11L) + cx_be64(44100L) + cx_be32(0L) + cx_be32(956L),
      ),
  )
  assert_true(pakt_body_at > 512L)
  let vr = cx_vr_short_at(file, pakt_body_at, 20)
  let report = @moodiainfo.probe(vr)
  let a = wv_audio(report)
  assert_eq(a.codec, Some("alac"))
  assert_eq(a.duration, None)
}

///|
async test "CAF 不影响既有格式：WAV / MP3 / AIFF 回归" {
  let wav = wv_wave(
    wv_chunk(b"fmt ", wv_fmt(tag=1)) +
    wv_chunk(b"data", Bytes::make(1600, b'\x00')),
  )
  assert_eq(wv_audio(cx_probe(wav)).codec, Some("pcm_s16le"))
  let mp3 = b"\xFF\xFB\x90\x40" +
    Bytes::make(413, b'\x00') +
    b"\xFF\xFB\x90\x40" +
    Bytes::make(413, b'\x00')
  let report = cx_probe(mp3)
  assert_eq(report.container.label(), "MP3")
  assert_eq(wv_audio(report).codec, Some("mp3"))
  let aiff = b"FORM" +
    cx_be32(4L + 26L) +
    b"AIFF" +
    b"COMM" +
    cx_be32(18L) +
    cx_be16(2L) +
    cx_be32(44100L) +
    cx_be16(16L) +
    b"\x40\x0E\xAC\x44\x00\x00\x00\x00\x00\x00"
  let report = cx_probe(aiff)
  assert_eq(report.container.label(), "AIFF")
  assert_eq(wv_audio(report).sample_rate, Some(44100))
}

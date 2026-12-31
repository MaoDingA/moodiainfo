///|
// AIFF / AIFC 的黑盒测试：合成内存夹具和虚拟 reader 走公开的 probe 入口。
// 覆盖：FORM 范围、偶数对齐、COMM（声道 / 帧数 / 位深 / 80 位采样率 / AIFC 压缩类型）、SSND 偏移与数据边界、
// 文本标签、两个 COMM 矛盾、截断、非整数采样率、>4 GiB 虚拟读、I/O 错误透传、短读、WAV / MP3 回归。

///|
fn ax_be16(v : Int64) -> Bytes {
  Bytes::from_array([((v >> 8) & 0xFF).to_byte(), (v & 0xFF).to_byte()])
}

///|
fn ax_be32(v : Int64) -> Bytes {
  Bytes::from_array([
    ((v >> 24) & 0xFF).to_byte(),
    ((v >> 16) & 0xFF).to_byte(),
    ((v >> 8) & 0xFF).to_byte(),
    (v & 0xFF).to_byte(),
  ])
}

///|
fn ax_be64(v : Int64) -> Bytes {
  ax_be32(v >> 32) + ax_be32(v & 0xFFFFFFFFL)
}

///|
/// 正整数采样率的 80 位扩展浮点：左移到第 63 位为 1，指数 = 16446 − 移位数；`odd` 加一位小数（非整数）
fn ax_rate(rate : Int64, odd~ : Bool = false) -> Bytes {
  let mut k = 0
  let mut m = rate
  while m > 0L && (m & 0x8000000000000000L) == 0L {
    m = m << 1
    k = k + 1
  }
  if odd {
    m = m | 1L
  }
  let e = 16446L - k.to_int64()
  Bytes::from_array([
    (0x40 | ((e >> 8) & 0x7FL).to_int()).to_byte(),
    (e & 0xFFL).to_int().to_byte(),
  ]) +
  ax_be64(m)
}

///|
/// AIFC COMM 内压缩类型后的压缩名：规范是 Pascal 串（ffmpeg 9.0.2 写 `\x00` 空名，真样本 aifc_f32be.aifc 核过）
fn ax_pstring(s : Bytes) -> Bytes {
  Bytes::from_array([s.length().to_byte()]) +
  s +
  Bytes::make((s.length() + 1) & 1, b'\x00')
}

///|
/// 文本块（NAME / AUTH / ANNO / (c)）：ffmpeg 9.0.2 写的是 NUL 结尾串、没有长度字节（真样本 aiff_s16be.aiff 核过）
fn ax_text(s : Bytes) -> Bytes {
  s + b"\x00"
}

///|
fn ax_chunk(id : Bytes, body : Bytes) -> Bytes {
  id +
  ax_be32(body.length().to_int64()) +
  body +
  Bytes::make(body.length() & 1, b'\x00')
}

///|
fn ax_comm(
  ch~ : Int64,
  frames~ : Int64,
  bits~ : Int64,
  rate~ : Bytes,
  comp~ : Bytes = b"",
) -> Bytes {
  ax_be16(ch) +
  ax_be32(frames) +
  ax_be16(bits) +
  rate +
  (if comp.length() > 0 { comp + ax_pstring(b"name") } else { b"" })
}

///|
fn ax_ssnd(data~ : Int32, offset~ : Int64 = 0L) -> Bytes {
  ax_be32(offset) + ax_be32(0L) + Bytes::make(data, b'\x00')
}

///|
fn ax_form(kind~ : Bytes, chunks~ : Bytes, size~ : Int64 = -1L) -> Bytes {
  b"FORM" +
  ax_be32(if size < 0L { 4L + chunks.length().to_int64() } else { size }) +
  kind +
  chunks
}

///|
async fn ax_probe(data : Bytes) -> @moodiainfo.Report {
  @moodiainfo.probe(@moodiainfo.memory_reader(data))
}

///|
async test "AIFF 基本件：COMM + NAME + SSND（大端 PCM 16 位 44.1 kHz 立体声 1 秒）——容器 AIFF、一条 pcm_s16be 轨、时长 / 码率证出、标签收" {
  let data = ax_form(
    kind=b"AIFF",
    chunks=ax_chunk(
        b"COMM",
        ax_comm(ch=2L, frames=44100L, bits=16L, rate=ax_rate(44100L)),
      ) +
      ax_chunk(b"NAME", ax_text(b"my title")) +
      ax_chunk(b"SSND", ax_ssnd(data=176400)),
  )
  let report = ax_probe(data)
  assert_eq(report.container.label(), "AIFF")
  let a = wv_audio(report)
  assert_eq(a.codec, Some("pcm_s16be"))
  assert_eq(a.codec_id, None)
  assert_eq(a.channels, Some(2))
  assert_eq(a.sample_rate, Some(44100))
  assert_eq(a.bit_depth, Some(16))
  assert_eq(a.duration, Some({ units: 44100, timescale: 44100, }))
  assert_eq(a.playback_duration, Some({ units: 44100, timescale: 44100, }))
  // PCM 码率 = 声道 × 位深 × 采样率（SSND 数据装得下帧数 × 4 字节）
  assert_eq(a.bitrate, Some(1411200))
  assert_eq(report.duration, Some({ units: 44100, timescale: 44100, }))
  assert_eq(wv_tags(report), [("NAME", "my title")])
  let json = report.to_json_string(indent=0)
  assert_true(json.contains("\"kind\":\"aiff\",\"label\":\"AIFF\""))
  assert_true(json.contains("\"codec\":\"pcm_s16be\",\"codec_id\":null"))
  // 其它位深 / 采样率
  let report = ax_probe(
    ax_form(
      kind=b"AIFF",
      chunks=ax_chunk(
          b"COMM",
          ax_comm(ch=1L, frames=8000L, bits=8L, rate=ax_rate(8000L)),
        ) +
        ax_chunk(b"SSND", ax_ssnd(data=8000)),
    ),
  )
  let a = wv_audio(report)
  assert_eq(a.codec, Some("pcm_s8"))
  assert_eq(a.sample_rate, Some(8000))
  assert_eq(a.bitrate, Some(64000))
}

///|
async test "AIFC：压缩类型与字节序——sowt = 小端 PCM、NONE / twos = 大端；ima4 等压缩 codec 留空、codec_id 原样、码率按 SSND 数据字节" {
  let sowt = ax_form(
    kind=b"AIFC",
    chunks=ax_chunk(b"FVER", ax_be32(0xA2805140L)) +
      ax_chunk(
        b"COMM",
        ax_comm(
          ch=1L,
          frames=48000L,
          bits=24L,
          rate=ax_rate(48000L),
          comp=b"sowt",
        ),
      ) +
      ax_chunk(b"SSND", ax_ssnd(data=144000)),
  )
  let report = ax_probe(sowt)
  let a = wv_audio(report)
  assert_eq(report.container.label(), "AIFF")
  assert_eq(a.codec, Some("pcm_s24le"))
  assert_eq(a.codec_id, Some("sowt"))
  assert_eq(a.duration, Some({ units: 48000, timescale: 48000, }))
  assert_eq(a.bitrate, Some(1152000))
  for (comp, codec) in [(b"NONE", "pcm_s24be"), (b"twos", "pcm_s24be")] {
    let report = ax_probe(
      ax_form(
        kind=b"AIFC",
        chunks=ax_chunk(
            b"COMM",
            ax_comm(ch=1L, frames=48000L, bits=24L, rate=ax_rate(48000L), comp~),
          ) +
          ax_chunk(b"SSND", ax_ssnd(data=144000)),
      ),
    )
    assert_eq(wv_audio(report).codec, Some(codec))
  }
  // 压缩（ima4）：codec 留空、codec_id 原样、位深留空、码率 = 数据字节 × 8 ÷ 时长
  let ima = ax_form(
    kind=b"AIFC",
    chunks=ax_chunk(
        b"COMM",
        ax_comm(
          ch=2L,
          frames=44100L,
          bits=16L,
          rate=ax_rate(44100L),
          comp=b"ima4",
        ),
      ) +
      ax_chunk(b"SSND", ax_ssnd(data=22050)),
  )
  let report = ax_probe(ima)
  let a = wv_audio(report)
  assert_eq(a.codec, None)
  assert_eq(a.codec_id, Some("ima4"))
  assert_eq(a.bit_depth, None)
  assert_eq(a.duration, Some({ units: 44100, timescale: 44100, }))
  assert_eq(a.bitrate, Some(176400))
}

///|
async test "AIFF 80 位采样率表：96000 / 48000 / 22050 / 7350 认；非整数、指数 0、尾数 0 → 采样率留空 → 时长 / 码率留空、轨仍报" {
  for rate in [96000L, 48000L, 22050L, 7350L] {
    let report = ax_probe(
      ax_form(
        kind=b"AIFF",
        chunks=ax_chunk(
          b"COMM",
          ax_comm(ch=1L, frames=rate, bits=16L, rate=ax_rate(rate)),
        ),
      ),
    )
    assert_eq(wv_audio(report).sample_rate, Some(rate.to_int()))
    assert_eq(
      wv_audio(report).duration,
      Some({ units: rate, timescale: rate, }),
    )
  }
  let odd = ax_form(
    kind=b"AIFF",
    chunks=ax_chunk(
        b"COMM",
        ax_comm(ch=2L, frames=44100L, bits=16L, rate=ax_rate(44100L, odd=true)),
      ) +
      ax_chunk(b"SSND", ax_ssnd(data=176400)),
  )
  let report = ax_probe(odd)
  let a = wv_audio(report)
  assert_eq(a.channels, Some(2))
  assert_eq(a.sample_rate, None)
  assert_eq(a.duration, None)
  assert_eq(a.bitrate, None)
  // 指数 0 / 尾数 0
  for
    bad in [
      Bytes::make(10, b'\x00'),
      b"\x40\x0E\x00\x00\x00\x00\x00\x00\x00\x00",
    ] {
    let report = ax_probe(
      ax_form(
        kind=b"AIFF",
        chunks=ax_chunk(
          b"COMM",
          ax_comm(ch=1L, frames=100L, bits=16L, rate=bad),
        ),
      ),
    )
    assert_eq(wv_audio(report).sample_rate, None)
  }
}

///|
async test "AIFF 矛盾 / 截断 / 边界：两个 COMM 不同 → 时长 / 码率留空；FORM 比文件大 → 截断、码率留空；块越出 FORM → 停；SSND 偏移与过短" {
  // 两个 COMM 矛盾
  let report = ax_probe(
    ax_form(
      kind=b"AIFF",
      chunks=ax_chunk(
          b"COMM",
          ax_comm(ch=2L, frames=44100L, bits=16L, rate=ax_rate(44100L)),
        ) +
        ax_chunk(
          b"COMM",
          ax_comm(ch=2L, frames=22050L, bits=16L, rate=ax_rate(44100L)),
        ) +
        ax_chunk(b"SSND", ax_ssnd(data=176400)),
    ),
  )
  let a = wv_audio(report)
  assert_eq(a.duration, None)
  assert_eq(a.bitrate, None)
  // 两个 COMM 相同：照常
  let report = ax_probe(
    ax_form(
      kind=b"AIFF",
      chunks=ax_chunk(
          b"COMM",
          ax_comm(ch=2L, frames=44100L, bits=16L, rate=ax_rate(44100L)),
        ) +
        ax_chunk(
          b"COMM",
          ax_comm(ch=2L, frames=44100L, bits=16L, rate=ax_rate(44100L)),
        ) +
        ax_chunk(b"SSND", ax_ssnd(data=176400)),
    ),
  )
  assert_eq(wv_audio(report).bitrate, Some(1411200))
  // 声明的 FORM 比文件大：截断，时长仍按 COMM，码率留空
  let chunks = ax_chunk(
      b"COMM",
      ax_comm(ch=2L, frames=44100L, bits=16L, rate=ax_rate(44100L)),
    ) +
    ax_chunk(b"SSND", ax_ssnd(data=176400))
  let report = ax_probe(
    ax_form(kind=b"AIFF", chunks~, size=4L + chunks.length().to_int64() + 1000L),
  )
  let a = wv_audio(report)
  assert_eq(a.duration, Some({ units: 44100, timescale: 44100, }))
  assert_eq(a.bitrate, None)
  // FORM 声明得小：SSND 越出 FORM → 停，码率留空、时长仍按 COMM
  let comm = ax_chunk(
    b"COMM",
    ax_comm(ch=2L, frames=44100L, bits=16L, rate=ax_rate(44100L)),
  )
  let report = ax_probe(
    b"FORM" +
    ax_be32(4L + comm.length().to_int64()) +
    b"AIFF" +
    comm +
    ax_chunk(b"SSND", ax_ssnd(data=176400)),
  )
  let a = wv_audio(report)
  assert_eq(a.duration, Some({ units: 44100, timescale: 44100, }))
  assert_eq(a.bitrate, None)
  // SSND 偏移 8：数据 = 尺寸 − 8 − 8；偏移超过尺寸 → 数据留空
  let report = ax_probe(
    ax_form(
      kind=b"AIFF",
      chunks=ax_chunk(
          b"COMM",
          ax_comm(ch=1L, frames=44100L, bits=16L, rate=ax_rate(44100L)),
        ) +
        ax_chunk(b"SSND", ax_ssnd(data=88208, offset=8L)),
    ),
  )
  assert_eq(wv_audio(report).bitrate, Some(705600))
  let report = ax_probe(
    ax_form(
      kind=b"AIFF",
      chunks=ax_chunk(
          b"COMM",
          ax_comm(ch=1L, frames=44100L, bits=16L, rate=ax_rate(44100L)),
        ) +
        ax_chunk(b"SSND", ax_ssnd(data=88200, offset=88300L)),
    ),
  )
  assert_eq(wv_audio(report).bitrate, None)
  // SSND 数据过短（帧数 × 4 = 176400 > 1000）：时长仍按 COMM，码率留空
  let report = ax_probe(
    ax_form(
      kind=b"AIFF",
      chunks=ax_chunk(
          b"COMM",
          ax_comm(ch=2L, frames=44100L, bits=16L, rate=ax_rate(44100L)),
        ) +
        ax_chunk(b"SSND", ax_ssnd(data=1000)),
    ),
  )
  let a = wv_audio(report)
  assert_eq(a.duration, Some({ units: 44100, timescale: 44100, }))
  assert_eq(a.bitrate, None)
}

///|
async test "AIFF 偶数对齐与文本块：奇数长度块补 1 字节后 COMM / SSND 照读；NAME / AUTH / ANNO / (c) / 空格 收标签；未知块跳过；没有 COMM 就只有容器" {
  let data = ax_form(
    kind=b"AIFF",
    chunks=ax_chunk(b"ANNO", ax_text(b"abcd")) +
      ax_chunk(b"FVER", ax_be32(0xA2805140L)) +
      ax_chunk(
        b"COMM",
        ax_comm(ch=1L, frames=44100L, bits=16L, rate=ax_rate(44100L)),
      ) +
      ax_chunk(b"NAME", ax_text(b"t")) +
      ax_chunk(b"AUTH", ax_text(b"a")) +
      ax_chunk(b"(c) ", ax_text(b"c")) +
      ax_chunk(b"SSND", ax_ssnd(data=88200)),
  )
  let report = ax_probe(data)
  let a = wv_audio(report)
  assert_eq(a.duration, Some({ units: 44100, timescale: 44100, }))
  assert_eq(a.bitrate, Some(705600))
  assert_eq(wv_tags(report), [
    ("ANNO", "abcd"),
    ("NAME", "t"),
    ("AUTH", "a"),
    ("(c) ", "c"),
  ])
  // 没有 COMM：只有容器
  let report = ax_probe(
    ax_form(kind=b"AIFF", chunks=ax_chunk(b"NAME", ax_text(b"x"))),
  )
  assert_eq(report.container.label(), "AIFF")
  assert_eq(report.tracks.length(), 0)
  assert_eq(report.duration, None)
  assert_eq(wv_tags(report), [("NAME", "x")])
  // ffmpeg 9.0.2 的 NAME：没有长度字节，NUL 结尾 UTF-8（真样本 aiff_s16be.aiff 形状）
  let report = ax_probe(
    ax_form(
      kind=b"AIFF",
      chunks=ax_chunk(b"NAME", @utf8.encode("AIFF 标题") + b"\x00") +
        ax_chunk(
          b"COMM",
          ax_comm(ch=2L, frames=44100L, bits=16L, rate=ax_rate(44100L)),
        ),
    ),
  )
  assert_eq(wv_tags(report), [("NAME", "AIFF 标题")])
  // FORM 尺寸 < 4、头不足：裸报告
  let report = ax_probe(b"FORM" + ax_be32(0L) + b"AIFF")
  assert_eq(report.tracks.length(), 0)
  let report = ax_probe(b"FORM" + ax_be32(4L))
  assert_eq(report.tracks.length(), 0)
}

///|
async test "AIFC 浮点压缩类型：fl32 / fl64（大小写都认）→ pcm_f32be / pcm_f64be、位深 32 / 64、码率证出；COMM 截到 18..21 字节的 AIFC 不按大端 PCM 认" {
  for
    (comp, id, codec, bits) in [
      (b"fl32", "fl32", "pcm_f32be", 32),
      (b"FL32", "FL32", "pcm_f32be", 32),
      (b"fl64", "fl64", "pcm_f64be", 64),
      (b"FL64", "FL64", "pcm_f64be", 64),
    ] {
    let data = ax_form(
      kind=b"AIFC",
      chunks=ax_chunk(
          b"COMM",
          ax_comm(
            ch=2L,
            frames=44100L,
            bits=bits.to_int64(),
            rate=ax_rate(44100L),
            comp~,
          ),
        ) +
        ax_chunk(b"SSND", ax_ssnd(data=44100 * 2 * bits / 8)),
    )
    let report = ax_probe(data)
    let a = wv_audio(report)
    assert_eq(a.codec, Some(codec))
    assert_eq(a.codec_id, Some(id))
    assert_eq(a.bit_depth, Some(bits))
    assert_eq(a.duration, Some({ units: 44100, timescale: 44100, }))
    assert_eq(a.bitrate, Some((2 * bits * 44100).to_int64()))
  }
  // COMM 截到 21 / 18 字节：AIFC 的压缩类型读不到 → 不是已知 PCM，codec / codec_id / 位深留空；时长仍按帧数
  for cut in [21, 18] {
    let report = ax_probe(
      ax_form(
        kind=b"AIFC",
        chunks=ax_chunk(
            b"COMM",
            ax_comm(
              ch=2L,
              frames=44100L,
              bits=16L,
              rate=ax_rate(44100L),
              comp=b"sowt",
            )[:cut].to_owned(),
          ) +
          ax_chunk(b"SSND", ax_ssnd(data=176400)),
      ),
    )
    let a = wv_audio(report)
    assert_eq(a.codec, None)
    assert_eq(a.codec_id, None)
    assert_eq(a.bit_depth, None)
    assert_eq(a.duration, Some({ units: 44100, timescale: 44100, }))
    assert_eq(a.bitrate, Some(1411200))
  }
}

///|
async test "文本块按普通文本读、不凭长度猜 Pascal：NAME / AUTH / ANNO / (c) 的「A」+ 65 个 x（66 字节）与末尾带 NUL（67 字节）都保留首字符；ffmpeg 的 NUL 结尾串保留完整长标题；AIFC COMM 内压缩名是另一回事（不进标签）" {
  let title = "A very long English title that keeps going and going and going until it is well over one hundred characters long 0123456789"
  let comm = ax_chunk(
    b"COMM",
    ax_comm(ch=1L, frames=100L, bits=16L, rate=ax_rate(44100L)),
  )
  let body = b"A" + Bytes::make(65, b'x')
  for id in [b"NAME", b"AUTH", b"ANNO", b"(c) "] {
    for tail in [b"", b"\x00"] {
      let report = ax_probe(
        ax_form(kind=b"AIFF", chunks=ax_chunk(id, body + tail) + comm),
      )
      let tags = wv_tags(report)
      assert_eq(tags.length(), 1)
      assert_eq(tags[0].1.length(), 66)
      assert_true(tags[0].1.has_prefix("Ax"))
    }
  }
  // ffmpeg 真样本形状：UTF-8 + NUL，无长度字节，长标题完整
  let report = ax_probe(
    ax_form(
      kind=b"AIFF",
      chunks=ax_chunk(b"NAME", @utf8.encode(title) + b"\x00") + comm,
    ),
  )
  assert_eq(wv_tags(report), [("NAME", title)])
  // 带长度前缀的串：当普通文本读（长度字节是控制字符 → '?'），不解释为长度
  let report = ax_probe(
    ax_form(kind=b"AIFF", chunks=ax_chunk(b"ANNO", b"\x03abc")),
  )
  assert_eq(wv_tags(report), [("ANNO", "?abc")])
  // AIFC COMM 内的压缩名（pstring，ffmpeg 写 \x00 空名）：不是标签，只影响 codec_id
  let report = ax_probe(
    ax_form(
      kind=b"AIFC",
      chunks=ax_chunk(
          b"COMM",
          ax_comm(
            ch=1L,
            frames=100L,
            bits=16L,
            rate=ax_rate(44100L),
            comp=b"sowt",
          ),
        ) +
        ax_chunk(b"NAME", ax_text(b"name")),
    ),
  )
  let a = wv_audio(report)
  assert_eq(a.codec_id, Some("sowt"))
  assert_eq(wv_tags(report), [("NAME", "name")])
}

///|
/// 对 `cut_at` 起、长度恰为 `want` 的读取只回 `cut` 字节（模拟 Reader 对 SSND 头短读）；其余照文件内容
fn ax_vr_cut(
  data : Bytes,
  cut_at : Int64,
  cut : Int32,
  want : Int32,
) -> VirtualReader {
  {
    length: data.length().to_int64(),
    gen: fn(at, n) {
      if at == cut_at && n == want {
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
async test "SSND 重复（先大后小 / 先小后大）→ 码率留空、时长照 COMM；SSND 头在预读窗外且 Reader 对 8 字节只回 2 → 码率留空；单个 SSND 照给" {
  let comm = ax_chunk(
    b"COMM",
    ax_comm(ch=2L, frames=44100L, bits=16L, rate=ax_rate(44100L)),
  )
  let big = ax_chunk(b"SSND", ax_ssnd(data=176400))
  let small = ax_chunk(b"SSND", ax_ssnd(data=1000))
  for
    (chunks, label) in [
      (comm + big + small, "先大后小"),
      (comm + small + big, "先小后大"),
    ] {
    let report = ax_probe(ax_form(kind=b"AIFF", chunks~))
    let a = wv_audio(report)
    assert_eq(a.duration, Some({ units: 44100, timescale: 44100, }))
    assert_eq(a.bitrate, None)
    assert_eq(report.duration, Some({ units: 44100, timescale: 44100, }))
    ignore(label)
  }
  // 单个 SSND：码率照给
  let a = wv_audio(ax_probe(ax_form(kind=b"AIFF", chunks=comm + big)))
  assert_eq(a.bitrate, Some(1411200))
  // 短读：600 字节的未知块把 SSND 推到 512 字节预读窗外，Reader 对 SSND 的 8 字节头只回 2
  let free = ax_chunk(b"junk", Bytes::make(600, b'\x00'))
  let ssnd_at = (12 + comm.length() + free.length() + 8).to_int64()
  let file = ax_form(kind=b"AIFF", chunks=comm + free + big)
  assert_true(ssnd_at > 512L)
  let vr = ax_vr_cut(file, ssnd_at, 2, 8)
  let report = @moodiainfo.probe(vr)
  let a = wv_audio(report)
  assert_eq(a.duration, Some({ units: 44100, timescale: 44100, }))
  assert_eq(a.bitrate, None)
  // 同一位置正常回 8 字节：码率照给
  let a = wv_audio(@moodiainfo.probe(ax_vr_cut(file, ssnd_at, 8, 8)))
  assert_eq(a.bitrate, Some(1411200))
}

///|
async test "AIFF 读量有界：>4 GiB 虚拟文件（SSND 声明 3 GiB）只读头窗口；I/O 错误透传；短读不崩" {
  let comm = ax_chunk(
    b"COMM",
    ax_comm(ch=2L, frames=805306368L, bits=16L, rate=ax_rate(44100L)),
  )
  // SSND 声明 8（offset / blockSize）+ 3221225472 数据字节（= 帧数 × 2 声道 × 2 字节），头窗口里只放块头和 8 字节体
  let ssnd = b"SSND" + ax_be32(3221225480L) + ax_be32(0L) + ax_be32(0L)
  let head = b"FORM" +
    ax_be32(4L + comm.length().to_int64() + 12L + 3221225480L) +
    b"AIFF" +
    comm +
    ssnd
  let total = 4294967296L + 16L
  let vr = vr_sparse(length=total, chunks=[(0L, head)])
  let report = @moodiainfo.probe(vr)
  assert_eq(report.file_size, total)
  let a = wv_audio(report)
  assert_eq(a.channels, Some(2))
  assert_eq(a.duration, Some({ units: 805306368, timescale: 44100, }))
  // 声明的 FORM 正好等于文件、SSND 数据正好装下 → 码率照给
  assert_eq(a.bitrate, Some(1411200))
  assert_true(vr.bytes <= 528L)
  // I/O：COMM 放在头窗口外（前面垫 600 字节的 JUNK 块），第 3 次读（COMM 体）抛 I/O
  let data = ax_form(
    kind=b"AIFF",
    chunks=ax_chunk(b"JUNK", Bytes::make(600, b'\x00')) +
      ax_chunk(
        b"COMM",
        ax_comm(ch=2L, frames=44100L, bits=16L, rate=ax_rate(44100L)),
      ) +
      ax_chunk(b"SSND", ax_ssnd(data=176400)),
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
  assert_eq(report.container.label(), "AIFF")
}

///|
async test "AIFF 不影响既有格式：WAV / MP3 / FLAC 回归" {
  let wav = wv_wave(
    wv_chunk(b"fmt ", wv_fmt(tag=1)) +
    wv_chunk(b"data", Bytes::make(1600, b'\x00')),
  )
  assert_eq(wv_audio(ax_probe(wav)).codec, Some("pcm_s16le"))
  let mp3 = b"\xFF\xFB\x90\x40" +
    Bytes::make(413, b'\x00') +
    b"\xFF\xFB\x90\x40" +
    Bytes::make(413, b'\x00')
  let report = ax_probe(mp3)
  assert_eq(report.container.label(), "MP3")
  assert_eq(wv_audio(report).codec, Some("mp3"))
  let flac = b"fLaC" +
    b"\x80\x00\x00\x22" +
    b"\x10\x00\x10\x00\x00\x00\x00\x00\x00\x00\x0B\xB8\x02\xF0\x00\x02\x32\x80" +
    Bytes::make(16, b'\x00')
  assert_eq(wv_audio(ax_probe(flac)).codec, Some("flac"))
}

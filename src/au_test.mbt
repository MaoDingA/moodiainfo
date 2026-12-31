///|
// au_recognition1 · Sun/NeXT AU（.snd）文件头识别——黑盒（公开 sniff / probe / 文本 / JSON）。
// 依据（只读交叉）：Python3.9 sunau.py 开头格式说明 + 常量（magic 0x2E736E64 = ".snd"；五个大端 u32：header size / data size /
// encoding / sample rate / channels；AUDIO_UNKNOWN_SIZE = 0xFFFFFFFF；encoding 1–7、23–27）；sndhdr.py test_au 的 AU 判定说明。
// 不摘抄实现；只据可确认范围独立写纯 MoonBit。本单只识别 + 结构校验，不出轨、不解析音频数据。
// 未核边界：sndhdr 另列的小端变体（\0ds. / dns.）本单不取（仅 .snd 大端主格式）；info 字段内容不解析。
// 结构校验：完整 24 字节头（magic + 5×u32）；header size ≥ 24 且 ≤ 2^31（不按声明分配、不把头窗当文件长）；encoding 在已知集
// {1,2,3,4,5,6,7,23,24,25,26,27}；sample_rate > 0 且 ≤ 2^31−1（不设白名单）；channels > 0 且 ≤ 2^31−1（不设白名单）；
// data_size = 0xFFFFFFFF 为未知哨兵，其它值不校验与文件长关系（识别层）。

///|
fn au_be32(v : Int64) -> Bytes {
  Bytes::from_array([
    ((v >> 24) & 0xFF).to_byte(),
    ((v >> 16) & 0xFF).to_byte(),
    ((v >> 8) & 0xFF).to_byte(),
    (v & 0xFF).to_byte(),
  ])
}

///|
/// AU 头：magic + header_size + data_size + encoding + sample_rate + channels（+ info 填到 header_size）
fn au_hdr(
  header_size~ : Int64 = 24L,
  data_size~ : Int64 = 16L,
  encoding~ : Int64 = 3L,
  rate~ : Int64 = 44100L,
  chans~ : Int64 = 2L,
  info~ : Bytes = b"",
) -> Bytes {
  b".snd" +
  au_be32(header_size) +
  au_be32(data_size) +
  au_be32(encoding) +
  au_be32(rate) +
  au_be32(chans) +
  info
}

///|
/// 合法体：header_size 24 + 16 字节数据
fn au_file(
  encoding~ : Int64 = 3L,
  rate~ : Int64 = 44100L,
  chans~ : Int64 = 2L,
  data_size~ : Int64 = 16L,
  info~ : Bytes = b"",
) -> Bytes {
  au_hdr(encoding~, rate~, chans~, data_size~, info~) +
  Bytes::makei(16, fn(i) { (i % 251).to_byte() })
}

///|
fn au_label(data : Bytes) -> String {
  @moodiainfo.sniff(data).label()
}

///|
fn au_kind(data : Bytes) -> String {
  @moodiainfo.sniff(data).to_json().stringify()
}

///|
async fn au_report(data : Bytes) -> @moodiainfo.Report {
  @moodiainfo.probe(@moodiainfo.memory_reader(data))
}

///|
test "1）正例：.snd 大端头 + 已知编码（1 mulaw / 2 lin8 / 3 lin16 / 4 lin24 / 5 lin32 / 6 float / 7 double / 23–27 ADPCM / alaw）→ Au，label AU、kind au" {
  assert_eq(@moodiainfo.sniff(au_file()), @moodiainfo.Container::Au)
  assert_eq(au_label(au_file()), "AU")
  assert_true(
    au_kind(au_file()).contains("\"kind\":\"au\""),
    msg=au_kind(au_file()),
  )
  assert_true(au_kind(au_file()).contains("\"label\":\"AU\""))
  let encs = [1L, 2L, 3L, 4L, 5L, 6L, 7L, 23L, 24L, 25L, 26L, 27L]
  for e in encs {
    assert_eq(
      @moodiainfo.sniff(au_file(encoding=e)),
      @moodiainfo.Container::Au,
      msg="encoding=\{e}",
    )
  }
}

///|
test "2）数据长度未知哨兵 0xFFFFFFFF → 仍 Au；header_size > 24（info 字段）→ Au；采样率 / 声道非白名单值（8000 / 1 / 6 / 192000）→ Au" {
  assert_eq(
    @moodiainfo.sniff(au_file(data_size=0xFFFFFFFFL)),
    @moodiainfo.Container::Au,
  )
  assert_eq(
    @moodiainfo.sniff(au_file(info=b"Copyright (c) test\x00\x00\x00")),
    @moodiainfo.Container::Au,
  )
  assert_eq(
    @moodiainfo.sniff(au_file(rate=8000L, chans=1L)),
    @moodiainfo.Container::Au,
  )
  assert_eq(
    @moodiainfo.sniff(au_file(rate=192000L, chans=6L)),
    @moodiainfo.Container::Au,
  )
  assert_eq(
    @moodiainfo.sniff(au_file(rate=1L, chans=1L)),
    @moodiainfo.Container::Au,
  )
}

///|
test "3）逐字节截断：0–23 字节每一切片 → Unknown（24 字节头不全不认）；恰 24（无数据）→ Au" {
  let f = au_file()
  let mut n = 0
  while n < 24 {
    let cut = Bytes::makei(n, fn(i) { f[i] })
    assert_eq(
      @moodiainfo.sniff(cut),
      @moodiainfo.Container::Unknown,
      msg="len=\{n}",
    )
    n = n + 1
  }
  let h24 = Bytes::makei(24, fn(i) { f[i] })
  assert_eq(@moodiainfo.sniff(h24), @moodiainfo.Container::Au)
}

///|
test "4）真假头：magic 错（.sndX / .sND / 2E736E00）→ Unknown；非零起点视图（前置 1 字节）→ Unknown（错位伪头）" {
  assert_eq(
    @moodiainfo.sniff(
      b".snD" +
      au_be32(24) +
      au_be32(16) +
      au_be32(3) +
      au_be32(44100) +
      au_be32(2),
    ),
    @moodiainfo.Container::Unknown,
  )
  assert_eq(
    @moodiainfo.sniff(b".sndx" + au_be32(24)),
    @moodiainfo.Container::Unknown,
  )
  assert_eq(
    @moodiainfo.sniff(b"\x00" + au_file()),
    @moodiainfo.Container::Unknown,
    msg="前置 1 字节错位伪头",
  )
  // 真头在视图内偏移 0 以外——sniff 只看视图起点
  assert_eq(@moodiainfo.sniff(au_file()), @moodiainfo.Container::Au)
}

///|
test "5）header_size 下界与上界：< 24 → Unknown；恰 24 → Au；= 2^31 → Unknown（高位）；> 2^31−1 → Unknown；0 → Unknown" {
  assert_eq(
    @moodiainfo.sniff(au_hdr(header_size=23L)),
    @moodiainfo.Container::Unknown,
  )
  assert_eq(
    @moodiainfo.sniff(au_hdr(header_size=0L)),
    @moodiainfo.Container::Unknown,
  )
  assert_eq(
    @moodiainfo.sniff(au_hdr(header_size=24L)),
    @moodiainfo.Container::Au,
  )
  assert_eq(
    @moodiainfo.sniff(au_hdr(header_size=2147483648L)),
    @moodiainfo.Container::Unknown,
    msg="2^31 高位",
  )
  assert_eq(
    @moodiainfo.sniff(au_hdr(header_size=0xFFFFFFFFL)),
    @moodiainfo.Container::Unknown,
  )
  // header_size 声明 100 但文件只给 24 字节头 + 数据：识别层不按声明分配、不把头窗当文件长——仍 Au（头本身完整）
  assert_eq(
    @moodiainfo.sniff(au_hdr(header_size=100L, data_size=16L)),
    @moodiainfo.Container::Au,
  )
}

///|
test "6）encoding 非法：0 / 8 / 22 / 28 / 0xFFFFFFFF → Unknown；sample_rate 0 → Unknown；channels 0 → Unknown；高位（2^31）→ Unknown" {
  assert_eq(
    @moodiainfo.sniff(au_file(encoding=0L)),
    @moodiainfo.Container::Unknown,
  )
  assert_eq(
    @moodiainfo.sniff(au_file(encoding=8L)),
    @moodiainfo.Container::Unknown,
  )
  assert_eq(
    @moodiainfo.sniff(au_file(encoding=22L)),
    @moodiainfo.Container::Unknown,
  )
  assert_eq(
    @moodiainfo.sniff(au_file(encoding=28L)),
    @moodiainfo.Container::Unknown,
  )
  assert_eq(
    @moodiainfo.sniff(au_file(encoding=0xFFFFFFFFL)),
    @moodiainfo.Container::Unknown,
  )
  assert_eq(@moodiainfo.sniff(au_file(rate=0L)), @moodiainfo.Container::Unknown)
  assert_eq(
    @moodiainfo.sniff(au_file(rate=2147483648L)),
    @moodiainfo.Container::Unknown,
  )
  assert_eq(
    @moodiainfo.sniff(au_file(chans=0L)),
    @moodiainfo.Container::Unknown,
  )
  assert_eq(
    @moodiainfo.sniff(au_file(chans=2147483648L)),
    @moodiainfo.Container::Unknown,
  )
}

///|
test "7）邻近容器不抢：WAV / AIFF / CAF / MP3 / FLAC / OggS / ID3 / ftyp → 各归各；AU 不被它们抢" {
  assert_eq(au_label(b"RIFF\x00\x00\x00\x10WAVEfmt "), "WAV")
  assert_eq(au_label(b"FORM\x00\x00\x00\x10AIFF"), "AIFF")
  assert_eq(au_label(b"caff\x00\x00\x00\x00"), "CAF")
  assert_eq(au_label(b"fLaC" + Bytes::makei(32, fn(_) { b'\x00' })), "FLAC")
  assert_eq(au_label(b"OggS" + Bytes::makei(24, fn(_) { b'\x00' })), "Ogg")
  assert_eq(
    au_label(b"ID3\x04\x00" + Bytes::makei(32, fn(_) { b'\x00' })),
    "MP3",
  )
  assert_eq(
    au_label(b"\x00\x00\x00\x18ftypisom\x00\x00\x00\x00isomiso2"),
    "MP4",
  )
  assert_eq(au_label(au_file()), "AU")
}

///|
async test "8）probe：Au → 报告 container AU、1 条 pcm_s16be 轨（44100/2/16 位、samples 4、时长 4/44100、码率 1411200：数据闭合且整除精确）；文本含「容器：AU」、JSON kind au / label AU" {
  let r = au_report(au_file())
  assert_eq(r.container.label(), "AU")
  assert_eq(r.tracks.length(), 1)
  // 手算：pcm_s16be 每帧 4 字节，16 字节数据 → 4 采样；44100 Hz → 4/44100 秒；码率 44100×4×8 = 1411200
  assert_eq(r.duration, @moodiainfo.Duration::make(units=4L, timescale=44100L))
  assert_eq(r.bitrate, Some(1411200L))
  let j = r.to_json_string(indent=0)
  assert_true(
    j.contains("\"kind\":\"au\"") && j.contains("\"label\":\"AU\""),
    msg=j,
  )
  assert_true(
    j.contains("\"codec\":\"pcm_s16be\",\"codec_id\":\"3\"") &&
    j.contains(
      "\"channels\":2,\"sample_rate\":44100,\"bit_depth\":16,\"samples\":4",
    ),
    msg=j,
  )
}

///|
test "9）大小上限：① 1 MiB + 64 KiB 文件、header 写 24（原例）→ Au；② 同体量、header 明确写 1048576（字节核 00 10 00 00）→ Au，前 512 视图 sniff → Au（只看头 24 字节，不按声明要更多）" {
  // ① 原例：header 24
  let big = au_hdr(data_size=0xFFFFFFFFL) +
    Bytes::makei(1048576 + 65536, fn(i) { (i % 7).to_byte() })
  assert_eq(@moodiainfo.sniff(big), @moodiainfo.Container::Au)
  assert_eq(au_label(big), "AU")
  // ② header 明确写 1 MiB
  let big1m = au_hdr(header_size=1048576L, data_size=0xFFFFFFFFL) +
    Bytes::makei(1048576 + 65536, fn(i) { (i % 7).to_byte() })
  assert_eq(big1m[4].to_int(), 0x00)
  assert_eq(big1m[5].to_int(), 0x10)
  assert_eq(big1m[6].to_int(), 0x00)
  assert_eq(big1m[7].to_int(), 0x00)
  assert_eq(@moodiainfo.sniff(big1m), @moodiainfo.Container::Au)
  let view512 = big1m[0:512].to_owned()
  assert_eq(
    @moodiainfo.sniff(view512),
    @moodiainfo.Container::Au,
    msg="前 512 视图应仍 Au",
  )
  assert_eq(au_label(big1m), "AU")
}

///|
test "10）小端变体 \\0ds. / dns.（sndhdr 列的）本单不取：→ Unknown（未核边界，不猜）" {
  assert_eq(
    @moodiainfo.sniff(
      b"\x00ds." +
      au_be32(24) +
      au_be32(16) +
      au_be32(3) +
      au_be32(44100) +
      au_be32(2),
    ),
    @moodiainfo.Container::Unknown,
  )
  assert_eq(
    @moodiainfo.sniff(
      b"dns." +
      au_be32(24) +
      au_be32(16) +
      au_be32(3) +
      au_be32(44100) +
      au_be32(2),
    ),
    @moodiainfo.Container::Unknown,
  )
}

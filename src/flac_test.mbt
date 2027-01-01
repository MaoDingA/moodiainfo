///|
// 原生 FLAC 的黑盒测试：合成内存夹具和虚拟 reader 走公开的 probe 入口，不碰文件系统、不读样本。
// 覆盖：STREAMINFO 位域（采样率 / 声道 / 位深 / 36 位总采样数、0 未知）、首块类型与固定长度、
// 末块标记、重复块、截断、超大长度、坏标签、读量有界与跳读、块数上限、Vorbis Comment 多值与 UTF-8、
// WAV 回归。夹具复用 wav_test.mbt 的小端整数和「取唯一音频轨」助手。

///|
/// 16 位大端
fn fl_be16(v : Int32) -> Bytes {
  Bytes::from_array([(v / 256).to_byte(), (v % 256).to_byte()])
}

///|
/// 24 位大端
fn fl_be24(v : Int32) -> Bytes {
  Bytes::from_array([
    (v / 65536).to_byte(),
    (v / 256 % 256).to_byte(),
    (v % 256).to_byte(),
  ])
}

///|
/// STREAMINFO（34 字节，大端位打包）：min / max 块长 4096、min / max 帧长 0、20 位采样率、
/// 3 位「声道 − 1」、5 位「位深 − 1」、36 位总采样数、16 字节 MD5 全 0
fn fl_streaminfo(
  rate~ : Int32 = 48000,
  channels~ : Int32 = 2,
  bits~ : Int32 = 16,
  total~ : Int64 = 144000L,
) -> Bytes {
  let ch = (channels - 1) & 7
  let bps = bits - 1
  let t = total
  fl_be16(4096) +
  fl_be16(4096) +
  fl_be24(0) +
  fl_be24(0) +
  Bytes::from_array([
    (rate >> 12).to_byte(),
    ((rate >> 4) & 0xFF).to_byte(),
    (((rate & 0xF) << 4) | (ch << 1) | (bps >> 4)).to_byte(),
    (((bps & 0xF) << 4) | ((t >> 32) & 0xFL).to_int()).to_byte(),
    ((t >> 24) & 0xFFL).to_int().to_byte(),
    ((t >> 16) & 0xFFL).to_int().to_byte(),
    ((t >> 8) & 0xFFL).to_int().to_byte(),
    (t & 0xFFL).to_int().to_byte(),
  ]) +
  Bytes::make(16, b'\x00')
}

///|
/// 元数据块：1 位末块标记 + 7 位类型 + 24 位长度（`len` 不给就按体的实际长度），体原样拼
fn fl_block(body~ : Bytes, typ~ : Int32, last~ : Bool, len? : Int32) -> Bytes {
  let n = len.unwrap_or(body.length())
  Bytes::from_array([
    ((if last { 0x80 } else { 0 }) | (typ & 0x7F)).to_byte(),
    ((n >> 16) & 0xFF).to_byte(),
    ((n >> 8) & 0xFF).to_byte(),
    (n & 0xFF).to_byte(),
  ]) +
  body
}

///|
/// Vorbis Comment 体：小端 vendor 长度 + vendor + 小端条目数 + 每条「小端长度 + KEY=value」
fn fl_comment(
  comment~ : Array[(Bytes, Bytes)],
  vendor~ : Bytes = b"libFLAC 1.4.3",
) -> Bytes {
  let mut out = wv_le32(vendor.length().to_int64()) +
    vendor +
    wv_le32(comment.length().to_int64())
  for (k, v) in comment {
    let entry = k + b"=" + v
    out = out + wv_le32(entry.length().to_int64()) + entry
  }
  out
}

///|
/// 原生 FLAC 文件：fLaC + 元数据块 + `audio` 字节的音频占位（探测不读）
fn fl_file(blocks : Bytes, audio~ : Int32 = 16) -> Bytes {
  b"fLaC" + blocks + Bytes::make(audio, b'\x00')
}

///|
async fn fl_probe(data : Bytes) -> @moodiainfo.Report {
  @moodiainfo.probe(@moodiainfo.memory_reader(data))
}

///|
async test "FLAC 基本：STREAMINFO + VORBIS_COMMENT（多值、UTF-8、NUL 截断、控制符）+ PADDING + 末块标记" {
  let comment = fl_comment(comment=[
    (b"TITLE", b"\xE6\xA0\x87\xE9\xA2\x98\xE4\xB8\x80"), // 标题一
    (b"ARTIST", b"\xE7\x94\xB2"), // 甲
    (b"ARTIST", b"\xE4\xB9\x99\x00junk"), // 乙（第二个值，NUL 后截断）
    (b"COMMENT", b"red\x1b[31m"), // 控制符换 ?
  ])
  let data = fl_file(
    fl_block(typ=0, last=false, body=fl_streaminfo()) +
    fl_block(typ=4, last=false, body=comment) +
    fl_block(typ=1, last=true, body=Bytes::make(100, b'\x00')),
  )
  let report = fl_probe(data)
  assert_eq(report.container.label(), "FLAC")
  assert_eq(report.file_size, data.length().to_int64())
  let a = wv_audio(report)
  assert_eq(a.id, 1)
  assert_eq(a.codec, Some("flac"))
  assert_eq(a.codec_id, None)
  assert_eq(a.channels, Some(2))
  assert_eq(a.sample_rate, Some(48000))
  assert_eq(a.bit_depth, Some(16))
  assert_eq(a.duration, Some({ units: 144000, timescale: 48000, }))
  assert_eq(a.playback_duration, Some({ units: 144000, timescale: 48000, }))
  // 轨码率 = 音频帧区（末块之后到文件尾）字节 × 8 ÷ 时长（夹具：音频帧区 63 字节 / 12 s → 42）
  assert_eq(a.bitrate, Some(42L))
  assert_eq(a.title, None)
  assert_eq(a.language, None)
  assert_eq(report.duration, Some({ units: 144000, timescale: 48000, }))
  let size = data.length().to_int64()
  assert_eq(report.bitrate, Some(size * 8L * 48000L / 144000L))
  assert_eq(wv_tags(report), [
    ("vendor", "libFLAC 1.4.3"),
    ("TITLE", "标题一"),
    ("ARTIST", "甲"),
    ("ARTIST", "乙"),
    ("COMMENT", "red?[31m"),
  ])
  let br = size * 8L * 48000L / 144000L
  // 轨码率 = 音频帧区（末块之后 16 字节）× 8 ÷ 时长
  let tbr = 16L * 8L * 48000L / 144000L
  assert_eq(
    report.to_json_string(indent=0),
    "{\"schema_version\":\"1.4\",\"container\":{\"kind\":\"flac\",\"label\":\"FLAC\"}," +
    "\"file_size\":\{size},\"duration\":{\"units\":144000,\"timescale\":48000},\"bitrate\":\{br}," +
    "\"profile\":null,\"is_streamable\":null,\"created\":null,\"modified\":null," +
    "\"tags\":[{\"key\":\"vendor\",\"value\":\"libFLAC 1.4.3\"},{\"key\":\"TITLE\",\"value\":\"标题一\"}," +
    "{\"key\":\"ARTIST\",\"value\":\"甲\"},{\"key\":\"ARTIST\",\"value\":\"乙\"},{\"key\":\"COMMENT\",\"value\":\"red?[31m\"}]," +
    "\"tracks\":[{\"kind\":\"audio\",\"id\":1,\"codec\":\"flac\",\"codec_id\":null,\"title\":null,\"language\":null," +
    "\"duration\":{\"units\":144000,\"timescale\":48000},\"playback_duration\":{\"units\":144000,\"timescale\":48000}," +
    "\"bitrate\":\{tbr},\"created\":null,\"modified\":null,\"channels\":2,\"sample_rate\":48000,\"bit_depth\":16,\"samples\":144000,\"stream_size\":16}],\"chapters\":[]}",
  )
  // 只有 STREAMINFO、直接末块：没有标签，轨道照报
  let bare = fl_probe(fl_file(fl_block(typ=0, last=true, body=fl_streaminfo())))
  assert_eq(wv_audio(bare).duration, Some({ units: 144000, timescale: 48000, }))
  assert_eq(bare.tags.length(), 0)
}

///|
async test "36 位总采样数：超过 32 位、最大 36 位值都按 Int64 原样报；0 是未知，时长留空" {
  let big = fl_probe(
    fl_file(fl_block(typ=0, last=true, body=fl_streaminfo(total=5000000000L))),
  )
  let a = wv_audio(big)
  assert_eq(a.duration, Some({ units: 5000000000L, timescale: 48000, }))
  assert_eq(big.bitrate, Some(big.file_size * 8L * 48000L / 5000000000L))
  assert_true(big.to_json_string(indent=0).contains("\"units\":5000000000"))
  let max = fl_probe(
    fl_file(fl_block(typ=0, last=true, body=fl_streaminfo(total=0xFFFFFFFFFL))),
  )
  assert_eq(
    wv_audio(max).duration,
    Some({ units: 68719476735L, timescale: 48000, }),
  )
  // 0 = 未知：不猜
  let unknown = fl_probe(
    fl_file(
      fl_block(typ=0, last=true, body=fl_streaminfo(total=0L)) +
      fl_block(typ=4, last=false, body=fl_comment(comment=[])),
      audio=1024,
    ),
  )
  let a = wv_audio(unknown)
  assert_eq(a.duration, None)
  assert_eq(a.playback_duration, None)
  assert_eq(a.bitrate, None)
  assert_eq(unknown.duration, None)
  assert_eq(unknown.bitrate, None)
  assert_eq(a.channels, Some(2))
  assert_eq(a.sample_rate, Some(48000))
}

///|
async test "STREAMINFO 位域边界：声道 1 / 8、位深 1 / 32、采样率 0 和 20 位最大值" {
  let cases : Array[(Int32, Int32, Int32, Int32?, Int32?, Int32?)] = [
    (0, 1, 1, None, Some(1), Some(1)),
    (1, 8, 32, Some(1), Some(8), Some(32)),
    (1048575, 8, 24, Some(1048575), Some(8), Some(24)),
    (655350, 3, 20, Some(655350), Some(3), Some(20)),
  ]
  for (rate, ch, bits, want_rate, want_ch, want_bits) in cases {
    let report = fl_probe(
      fl_file(
        fl_block(
          typ=0,
          last=true,
          body=fl_streaminfo(rate~, channels=ch, bits~),
        ),
      ),
    )
    let a = wv_audio(report)
    assert_eq(a.sample_rate, want_rate)
    assert_eq(a.channels, want_ch)
    assert_eq(a.bit_depth, want_bits)
    // 采样率 0 的时候就算总采样数非零也算不出时长
    if want_rate is None {
      assert_eq(a.duration, None)
      assert_eq(report.bitrate, None)
    } else {
      assert_eq(
        a.duration,
        Some({ units: 144000, timescale: rate.to_int64(), }),
      )
    }
  }
}

///|
async test "首块必须是 STREAMINFO 且长度恰 34：不是首块、长度 33 / 40 都不报轨（标签照收）；第二个 STREAMINFO 不覆盖" {
  let comment = fl_comment(comment=[(b"TITLE", b"still a fact")])
  // PADDING 排在前面
  let not_first = fl_probe(
    fl_file(
      fl_block(typ=1, last=false, body=b"") +
      fl_block(typ=0, last=false, body=fl_streaminfo()) +
      fl_block(typ=4, last=true, body=comment),
    ),
  )
  assert_eq(not_first.container.label(), "FLAC")
  assert_eq(not_first.tracks.length(), 0)
  assert_eq(not_first.duration, None)
  assert_eq(wv_tags(not_first), [
    ("vendor", "libFLAC 1.4.3"),
    ("TITLE", "still a fact"),
  ])
  // 长度 33：体给 33 字节
  let short = fl_probe(
    fl_file(fl_block(typ=0, last=true, body=fl_streaminfo()[:33].to_owned())),
  )
  assert_eq(short.tracks.length(), 0)
  // 长度 40：体给 40 字节
  let long = fl_probe(
    fl_file(
      fl_block(typ=0, last=true, body=fl_streaminfo() + Bytes::make(6, b'\x00')),
    ),
  )
  assert_eq(long.tracks.length(), 0)
  // 声明 34 但文件只到 20 字节：截断，不报轨
  let cut = fl_probe(
    fl_file(
      fl_block(typ=0, last=true, body=fl_streaminfo()[:20].to_owned()),
      audio=0,
    ),
  )
  assert_eq(cut.tracks.length(), 0)
  // 第二个 STREAMINFO（96 k）不覆盖第一个
  let twice = fl_probe(
    fl_file(
      fl_block(typ=0, last=false, body=fl_streaminfo()) +
      fl_block(typ=0, last=false, body=fl_streaminfo(rate=96000)) +
      fl_block(typ=1, last=true, body=b""),
    ),
  )
  assert_eq(wv_audio(twice).sample_rate, Some(48000))
}

///|
async test "截断与末块标记：块头不完整、注释块截断按已读部分解析、没有末块标记读到文件尾也照报" {
  // 只有 3 字节块头
  let hdr3 = fl_probe(b"fLaC" + b"\x00\x00\x22")
  assert_eq(hdr3.container.label(), "FLAC")
  assert_eq(hdr3.tracks.length(), 0)
  // 注释块声明 1000、计数写 2：第一条完整收，第二条长度 50 超出已读体 → 丢
  let partial = wv_le32(13L) +
    b"libFLAC 1.4.3" +
    wv_le32(2L) +
    wv_le32(3L) +
    b"A=1" +
    wv_le32(50L) +
    b"B=truncated"
  let trunc = fl_probe(
    fl_file(
      fl_block(typ=0, last=false, body=fl_streaminfo()) +
      fl_block(typ=4, last=false, body=partial, len=1000) +
      fl_block(typ=1, last=true, body=b""),
      audio=0,
    ),
  )
  let a = wv_audio(trunc)
  assert_eq(a.duration, Some({ units: 144000, timescale: 48000, }))
  assert_eq(wv_tags(trunc), [("vendor", "libFLAC 1.4.3"), ("A", "1")])
  // 没有末块标记，文件尾就停：轨道和标签都在
  let no_last = fl_probe(
    fl_file(
      fl_block(typ=0, last=false, body=fl_streaminfo()) +
      fl_block(typ=4, last=false, body=fl_comment(comment=[(b"B", b"2")])),
      audio=0,
    ),
  )
  assert_eq(
    wv_audio(no_last).duration,
    Some({ units: 144000, timescale: 48000, }),
  )
  assert_eq(wv_tags(no_last), [("vendor", "libFLAC 1.4.3"), ("B", "2")])
  // 末块标记之后的字节（音频占位 / 垃圾）不当块
  let after = fl_probe(
    fl_file(
      fl_block(typ=0, last=true, body=fl_streaminfo()) +
      fl_block(typ=4, last=false, body=fl_comment(comment=[(b"C", b"3")])),
      audio=0,
    ),
  )
  assert_eq(after.tags.length(), 0)
  assert_eq(
    wv_audio(after).duration,
    Some({ units: 144000, timescale: 48000, }),
  )
}

///|
async test "超大长度：注释块声明 16 MiB 但文件很小按截断有界读；PADDING 声明 0xFFFFFF 停在文件尾；读量有界" {
  let big_comment = fl_probe(
    fl_file(
      fl_block(typ=0, last=false, body=fl_streaminfo()) +
      fl_block(
        typ=4,
        last=true,
        body=fl_comment(comment=[(b"K", b"v")]),
        len=0xFFFFFF,
      ),
      audio=0,
    ),
  )
  assert_eq(
    wv_audio(big_comment).duration,
    Some({ units: 144000, timescale: 48000, }),
  )
  assert_eq(wv_tags(big_comment), [("vendor", "libFLAC 1.4.3"), ("K", "v")])
  let big_pad = fl_probe(
    fl_file(
      fl_block(typ=0, last=false, body=fl_streaminfo()) +
      fl_block(typ=1, last=false, body=b"", len=0xFFFFFF) +
      fl_block(typ=4, last=true, body=fl_comment(comment=[(b"K", b"v")])),
      audio=0,
    ),
  )
  assert_eq(
    wv_audio(big_pad).duration,
    Some({ units: 144000, timescale: 48000, }),
  )
  // PADDING 超出文件：其后内容不解析
  assert_eq(big_pad.tags.length(), 0)
  // 1 MiB 的注释块（虚拟 reader，零字节）：只读上限 1 MiB，不读满
  let comment_len = 1048576 + 40
  let head = fl_comment(comment=[(b"K", b"v")])
  let body = Bytes::makei(comment_len, fn(i) {
    if i < head.length() {
      head[i]
    } else {
      b'\x00'
    }
  })
  let data = b"fLaC" +
    fl_block(typ=0, last=false, body=fl_streaminfo()) +
    fl_block(body~, typ=4, last=true) +
    b"\xFF\xF8"
  let vr = vr_procedural(length=data.length().to_int64(), byte_at=fn(p) {
    data[p.to_int()]
  })
  let report = @moodiainfo.probe(vr)
  assert_eq(
    wv_audio(report).duration,
    Some({ units: 144000, timescale: 48000, }),
  )
  assert_eq(wv_tags(report), [("vendor", "libFLAC 1.4.3"), ("K", "v")])
  // 文件头 528 + 注释块上限 1 MiB，远小于块的 1 MiB + 40
  assert_true(vr.bytes <= 528L + 1048576L)
  assert_true(vr.max_len <= 1048576)
}

///|
async test "坏标签：计数 0xFFFFFFFF、长度越界、没有 = 的条目、空值、键里的控制符、METADATA_BLOCK_PICTURE 跳过、vendor 空" {
  // 条目长度按实际字节数：ARTIST=y 8、novalue 7、EMPTY= 6、A\x1bB=c 5、ok=zz 5；最后一条声明 1000000 超出已读体
  let body = wv_le32(5L) +
    b"vends" +
    wv_le32(0xFFFFFFFFL) +
    wv_le32(8L) +
    b"ARTIST=y" +
    wv_le32(7L) +
    b"novalue" + // 没有 =：丢
    wv_le32(6L) +
    b"EMPTY=" + // 空值：丢
    wv_le32(5L) +
    b"A\x1bB=c" + // 键里的控制符换 ?
    wv_le32(5L) +
    b"ok=zz" +
    wv_le32(1000000L) +
    b"HUGE=v" // 长度超出已读体：丢，停
  let report = fl_probe(
    fl_file(
      fl_block(typ=0, last=false, body=fl_streaminfo()) +
      fl_block(body~, typ=4, last=true),
      audio=0,
    ),
  )
  assert_eq(wv_tags(report), [
    ("vendor", "vends"),
    ("ARTIST", "y"),
    ("A?B", "c"),
    ("ok", "zz"),
  ])
  // 图片塞在注释里（METADATA_BLOCK_PICTURE）：不收；vendor 空也不收
  let pic = fl_comment(vendor=b"", comment=[
    (b"TITLE", b"t"),
    (b"metadata_block_picture", b"AAAA"),
    (b"METADATA_BLOCK_PICTURE", b"BBBB"),
  ])
  let report = fl_probe(
    fl_file(
      fl_block(typ=0, last=false, body=fl_streaminfo()) +
      fl_block(typ=4, last=true, body=pic),
      audio=0,
    ),
  )
  assert_eq(wv_tags(report), [("TITLE", "t")])
  // 键超长（300 个 x）截到 256 字符；值超长截到 4096 字符
  let long_key = Bytes::make(300, b'x')
  let long_val = Bytes::make(5000, b'v')
  let report = fl_probe(
    fl_file(
      fl_block(typ=0, last=false, body=fl_streaminfo()) +
      fl_block(
        typ=4,
        last=true,
        body=fl_comment(comment=[(long_key, long_val)]),
      ),
      audio=0,
    ),
  )
  assert_eq(report.tags.length(), 2)
  assert_eq(report.tags[1].key.length(), 256)
  assert_eq(report.tags[1].value.length(), 4096)
}

///|
async test "跳过图片 / 填充 / 应用 / seektable / cuesheet / 未知块 / 127：不读体；1 MiB 图片在头窗口外也不读" {
  // 内存版：各类块体都不读，只有 STREAMINFO 和注释块读体
  let data = fl_file(
    fl_block(typ=0, last=false, body=fl_streaminfo()) +
    fl_block(typ=2, last=false, body=b"riff\x00\x01\x02") +
    fl_block(typ=3, last=false, body=Bytes::make(18 * 100, b'\x00')) +
    fl_block(typ=5, last=false, body=Bytes::make(400, b'\x00')) +
    fl_block(typ=6, last=false, body=Bytes::make(2000, b'\x00')) +
    fl_block(typ=42, last=false, body=b"reserved") +
    fl_block(typ=127, last=false, body=b"invalid") +
    fl_block(typ=4, last=true, body=fl_comment(comment=[(b"K", b"v")])) +
    fl_block(typ=4, last=false, body=fl_comment(comment=[(b"K", b"ignored")])),
    audio=0,
  )
  let cr = CountingReader::{
    inner: @moodiainfo.MemoryReader::from_bytes(data),
    reads: 0,
    bytes: 0L,
    max_len: 0,
  }
  let report = @moodiainfo.probe(cr)
  assert_eq(
    wv_audio(report).duration,
    Some({ units: 144000, timescale: 48000, }),
  )
  // 第二个注释块在末块之后，不读；只有第一个的标签
  assert_eq(wv_tags(report), [("vendor", "libFLAC 1.4.3"), ("K", "v")])
  // 文件头 528 + 窗口外注释块的 4 字节头和几十字节体；其他块的体都没读
  assert_true(cr.bytes < 1024L)
  assert_true(cr.max_len <= 512)
  // 虚拟 reader：1 MiB 图片把注释块挤到文件头窗口之外，头窗口外的块头从 reader 读，图片体不读
  let pic_len = 1048576
  let si = fl_block(typ=0, last=false, body=fl_streaminfo())
  let pic = fl_block(typ=6, last=false, body=b"", len=pic_len)
  let cm = fl_block(typ=4, last=true, body=fl_comment(comment=[(b"K", b"v")]))
  let total = 4L +
    si.length().to_int64() +
    pic.length().to_int64() +
    pic_len.to_int64() +
    cm.length().to_int64() +
    16L
  let pic_at = 4L + si.length().to_int64()
  let cm_at = pic_at + 4L + pic_len.to_int64()
  let vr = vr_sparse(length=total, chunks=[
    (0L, b"fLaC"),
    (4L, si),
    (pic_at, pic),
    (cm_at, cm),
  ])
  let report = @moodiainfo.probe(vr)
  assert_eq(
    wv_audio(report).duration,
    Some({ units: 144000, timescale: 48000, }),
  )
  assert_eq(wv_tags(report), [("vendor", "libFLAC 1.4.3"), ("K", "v")])
  // 文件头 528 + 窗口外两个块头 8 + 注释体（< 100）
  assert_true(vr.bytes < 1024L)
  assert_true(vr.max_len <= 512)
}

///|
async test "重复 VORBIS_COMMENT 只认第一个；块数上限 4096：5000 个空块之后的注释不读，读量有界" {
  let twice = fl_probe(
    fl_file(
      fl_block(typ=0, last=false, body=fl_streaminfo()) +
      fl_block(typ=4, last=false, body=fl_comment(comment=[(b"K", b"first")])) +
      fl_block(typ=4, last=true, body=fl_comment(comment=[(b"K", b"second")])),
      audio=0,
    ),
  )
  assert_eq(wv_tags(twice), [("vendor", "libFLAC 1.4.3"), ("K", "first")])
  let mut pads : Bytes = b""
  for _ in 0..<5000 {
    pads = pads + fl_block(typ=1, last=false, body=b"")
  }
  let data = fl_file(
    fl_block(typ=0, last=false, body=fl_streaminfo()) +
    pads +
    fl_block(typ=4, last=true, body=fl_comment(comment=[(b"K", b"late")])),
    audio=0,
  )
  let cr = CountingReader::{
    inner: @moodiainfo.MemoryReader::from_bytes(data),
    reads: 0,
    bytes: 0L,
    max_len: 0,
  }
  let report = @moodiainfo.probe(cr)
  assert_eq(
    wv_audio(report).duration,
    Some({ units: 144000, timescale: 48000, }),
  )
  assert_eq(report.tags.length(), 0)
  // 文件头 528 + 最多 4096 个块头 × 4 字节
  assert_true(cr.bytes <= 528L + 4096L * 4L)
}

///|
async test "标签上限 256 条；WAV 回归：RIFF 文件不受 FLAC 分支影响" {
  let subs : Array[(Bytes, Bytes)] = []
  for i in 0..<300 {
    subs.push((b"T", b"v" + Bytes::from_array([(48 + i % 10).to_byte()])))
  }
  let report = fl_probe(
    fl_file(
      fl_block(typ=0, last=false, body=fl_streaminfo()) +
      fl_block(typ=4, last=true, body=fl_comment(comment=subs)),
      audio=0,
    ),
  )
  assert_eq(report.tags.length(), 256)
  // 第 0 条是 vendor，第 255 条是第 254 个注释（i=254 → v4）
  assert_eq(report.tags[255].value, "v4")
  // WAV 回归（复用 wav_test 的夹具）：仍是 WAV 的轨道事实
  let wav = wv_wave(
    wv_chunk(b"fmt ", wv_fmt(tag=1)) +
    wv_chunk(b"data", Bytes::make(1600, b'\x00')),
  )
  let report = fl_probe(wav)
  assert_eq(report.container.label(), "WAV")
  assert_eq(wv_audio(report).codec, Some("pcm_s16le"))
  // fLaC 打头但什么块都没有：容器是 FLAC，没有轨
  let empty = fl_probe(b"fLaC")
  assert_eq(empty.container.label(), "FLAC")
  assert_eq(empty.tracks.length(), 0)
}

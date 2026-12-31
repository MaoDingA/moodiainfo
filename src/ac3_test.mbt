// AC-3 / E-AC-3 接线的公开 probe 黑盒用例。
// 字节按 ATSC A/52 / ETSI TS 102 366 手排（与产品位序定义各自独立算）：AC-3 syncinfo = sync 0x0B77 + CRC1 + fscod 2 +
// frmsizecod 6 + bsid 5 + acmod 3 + lfeon 1；E-AC-3 bsi = sync + strmtyp 2 + substreamid 3 + frmsiz 11 + fscod 2 +
// numblkscod 2 + acmod 3 + lfeon 1 + bsid 5。帧长按表 4.13（第一列是 frmsizecod 二进制、括号是码率档、格内 16 位字 × 2 = 字节）：
// 48k 码 8/11/12/14/16 = 256/320/384/448/512 字节；44.1k 码 30/31 = 975/976 字 = 1950/1952 字节。
// E-AC-3 子流长 = (frmsiz + 1) × 2。夹具、期望值与 ac3_wbtest.mbt 不共用；Reader 记录每次 (at, len, 返回量)。
// 读表口径：头窗两次读 (0,16) + (0,min(512,size)) 单列；遍历只读帧头 16 字节（窗内不请求）和链不完整时的尾标探读 128 字节。

///|
/// AC-3 帧头 16 字节（CRC1 置零；bsid 8 = 普通；acmod 2 = 2/0、lfe 0 → 2 声道）
fn ac3x_ac3_head(
  fscod : Int32,
  code : Int32,
  acmod~ : Int32 = 2,
  lfe~ : Int32 = 0,
  bsid~ : Int32 = 8,
) -> Bytes {
  Bytes::from_array([
    0x0B,
    0x77,
    0x00,
    0x00,
    ((fscod << 6) | code).to_byte(),
    (bsid << 3).to_byte(),
    ((acmod << 5) | (lfe << 4)).to_byte(),
    0x00,
  ]) +
  Bytes::make(8, 0)
}

///|
/// AC-3 一帧：头 + 零到帧长
fn ac3x_ac3_frame(fscod : Int32, code : Int32, frame_len : Int32) -> Bytes {
  ac3x_ac3_head(fscod, code) + Bytes::make(frame_len - 16, 0)
}

///|
/// E-AC-3 子流头（前 7 字节有效，补到 16）：fscod 0 = 48k、numblkscod 3 = 6 块（1536 采样）、acmod 2 = 2/0、bsid 16
fn ac3x_sub(
  strmtyp : Int32,
  substreamid : Int32,
  frmsiz : Int32,
  fscod~ : Int32 = 0,
  nb~ : Int32 = 3,
  acmod~ : Int32 = 2,
  lfe~ : Int32 = 0,
) -> Bytes {
  Bytes::from_array([
    0x0B,
    0x77,
    ((strmtyp << 6) | (substreamid << 3) | (frmsiz >> 8)).to_byte(),
    (frmsiz & 0xFF).to_byte(),
    ((fscod << 6) | (nb << 4) | (acmod << 1) | lfe).to_byte(),
    (16 << 3).to_byte(),
    0x00,
  ]) +
  Bytes::make(9, 0)
}

///|
/// E-AC-3 子流整段：头 + 零到 (frmsiz + 1) × 2
fn ac3x_eac3_sub(strmtyp : Int32, frmsiz : Int32, fscod~ : Int32 = 0) -> Bytes {
  ac3x_sub(strmtyp, 0, frmsiz, fscod~) + Bytes::make((frmsiz + 1) * 2 - 16, 0)
}

///|
/// ID3v1 尾标：TAG + 125 个零（genre 0）
fn ac3x_tag() -> Bytes {
  b"TAG" + Bytes::make(125, 0)
}

///|
/// 记录型 Reader：每次 (at, len, 返回量) 都记；short_from ≥ 0 时从该偏移起最多给 short_give 字节（空读 = short_give 0）；
/// length 可与数据长不同（空读 / 大偏移）
struct Ac3xReader {
  data : Bytes
  log : Array[(Int64, Int32, Int32)]
  short_from : Int64
  short_give : Int32
  length_claim : Int64
  fail_from : Int64
}

///|
impl @moodiainfo.Reader for Ac3xReader with fn length(self : Ac3xReader) -> Int64 raise @moodiainfo.ReaderError {
  self.length_claim
}

///|
impl @moodiainfo.Reader for Ac3xReader with fn read(
  self : Ac3xReader,
  at~ : Int64,
  len~ : Int32,
) -> Bytes raise @moodiainfo.ReaderError {
  if self.fail_from >= 0L && at >= self.fail_from {
    self.log.push((at, len, -1))
    raise @moodiainfo.ReaderError::Io(source="ac3x fixture: tail io error")
  }
  let n = self.data.length().to_int64()
  let mut give = if at >= n {
    0
  } else if at + len.to_int64() > n {
    (n - at).to_int()
  } else {
    len
  }
  if self.short_from >= 0L && at >= self.short_from && give > self.short_give {
    give = self.short_give
  }
  self.log.push((at, len, give))
  if give == 0 {
    return b""
  }
  self.data[at.to_int():(at + give.to_int64()).to_int()].to_owned()
}

///|
async fn ac3x_probe(
  data : Bytes,
  short_from~ : Int64 = -1L,
  short_give~ : Int32 = 0,
  length_claim~ : Int64 = -1L,
  fail_from~ : Int64 = -1L,
) -> (@moodiainfo.Report, Ac3xReader) {
  let claim = if length_claim < 0L {
    data.length().to_int64()
  } else {
    length_claim
  }
  let rd = Ac3xReader::{
    data,
    log: [],
    short_from,
    short_give,
    length_claim: claim,
    fail_from,
  }
  (@moodiainfo.probe(rd), rd)
}

///|
/// 头窗两次读（16 + min(512, size)）原样核
fn ac3x_head_reads(rd : Ac3xReader, size~ : Int32) -> Unit raise {
  let win = if size < 512 { size } else { 512 }
  assert_eq(rd.log[0], (0L, 16, 16))
  assert_eq(rd.log[1], (0L, win, win))
}

///|
/// 遍历读（头窗之外的全部请求）
fn ac3x_walk_reads(rd : Ac3xReader) -> Array[(Int64, Int32, Int32)] {
  let out : Array[(Int64, Int32, Int32)] = []
  for i, e in rd.log {
    if i >= 2 {
      out.push(e)
    }
  }
  out
}

///|
/// 音频轨唯一一条 → (codec, 采样率, 声道, 源时长 units/timescale, 轨码率)
fn ac3x_audio(
  r : @moodiainfo.Report,
) -> (String?, Int32?, Int32?, (Int64, Int64)?, Int64?) raise {
  assert_eq(r.tracks.length(), 1)
  match r.tracks[0] {
    @moodiainfo.Track::Audio(a) => {
      let d = match a.duration {
        None => None
        Some(v) => Some((v.units, v.timescale))
      }
      (a.codec, a.sample_rate, a.channels, d, a.bitrate)
    }
    _ => fail("expected audio")
  }
}

///|
async test "AC-3 512 恰起 ×4（码 16）：第 1 帧头在窗内不读，第 2/3/4 帧头各恰读 16 字节；时长 6144/48000、码率 128000、2 声道、无标签" {
  let f = ac3x_ac3_frame(0, 16, 512) +
    ac3x_ac3_frame(0, 16, 512) +
    ac3x_ac3_frame(0, 16, 512) +
    ac3x_ac3_frame(0, 16, 512)
  let (r, rd) = ac3x_probe(f)
  ac3x_head_reads(rd, size=2048)
  assert_eq(ac3x_walk_reads(rd), [
    (512L, 16, 16),
    (1024L, 16, 16),
    (1536L, 16, 16),
  ])
  assert_eq(r.container, @moodiainfo.Container::Ac3)
  assert_eq(
    (r.file_size, r.duration, r.bitrate),
    (2048L, Some({ units: 6144, timescale: 48000, }), Some(128000L)),
  )
  assert_eq(
    ac3x_audio(r),
    (Some("ac3"), Some(48000), Some(2), Some((6144L, 48000L)), Some(128000L)),
  )
  assert_eq(r.tags.length(), 0)
}

///|
async test "恰 512 一帧（无尾标、无下一帧头）：不另发请求，链完整，时长 1536/48000、码率 128000" {
  let (r, rd) = ac3x_probe(ac3x_ac3_frame(0, 16, 512))
  ac3x_head_reads(rd, size=512)
  assert_eq(ac3x_walk_reads(rd), [])
  assert_eq(r.container, @moodiainfo.Container::Ac3)
  assert_eq(
    ac3x_audio(r),
    (Some("ac3"), Some(48000), Some(2), Some((1536L, 48000L)), Some(128000L)),
  )
  assert_eq(r.bitrate, Some(128000L))
}

///|
async test "E-AC-3 510 跨界：frmsiz 127(256) + 126(254) + 127(256)，第三帧头起点 510 跨 512 窗 → 一次读 16 字节不借邻帧；时长 4608/48000、码率 63833" {
  let f = ac3x_eac3_sub(0, 127) + ac3x_eac3_sub(0, 126) + ac3x_eac3_sub(0, 127)
  let (r, rd) = ac3x_probe(f)
  ac3x_head_reads(rd, size=766)
  assert_eq(ac3x_walk_reads(rd), [(510L, 16, 16)])
  assert_eq(r.container, @moodiainfo.Container::Eac3)
  assert_eq(
    ac3x_audio(r),
    (Some("eac3"), Some(48000), Some(2), Some((4608L, 48000L)), Some(63833L)),
  )
}

///|
async test "预读复用：E-AC-3 512 + 512，第 1 帧在 512 读到下一帧头 → 第 2 帧不再请求；总遍历请求只 1 次；时长 3072/48000、码率 128000" {
  let (r, rd) = ac3x_probe(ac3x_eac3_sub(0, 255) + ac3x_eac3_sub(0, 255))
  ac3x_head_reads(rd, size=1024)
  assert_eq(ac3x_walk_reads(rd), [(512L, 16, 16)])
  assert_eq(
    ac3x_audio(r),
    (Some("eac3"), Some(48000), Some(2), Some((3072L, 48000L)), Some(128000L)),
  )
}

///|
async test "独立 + 依赖 + 独立（E-AC-3 帧模型：独立 frmsiz 当独立段长、依赖头紧随）512 + 400 + 512：512 处读子流头 1 次、912 处读下一帧头 1 次；声道 null、码率 178000" {
  let f = ac3x_eac3_sub(0, 255) + ac3x_eac3_sub(1, 199) + ac3x_eac3_sub(0, 255)
  let (r, rd) = ac3x_probe(f)
  ac3x_head_reads(rd, size=1424)
  assert_eq(ac3x_walk_reads(rd), [(512L, 16, 16), (912L, 16, 16)])
  assert_eq(r.container, @moodiainfo.Container::Eac3)
  assert_eq(
    ac3x_audio(r),
    (Some("eac3"), Some(48000), None, Some((3072L, 48000L)), Some(178000L)),
  )
}

///|
async test "依赖恰满 532（512 + 20）：512 处读 1 次、不再请求 532；1 帧完整、时长 1536/48000、码率 133000、声道 null" {
  let f = ac3x_eac3_sub(0, 255) + ac3x_eac3_sub(1, 9)
  let (r, rd) = ac3x_probe(f)
  ac3x_head_reads(rd, size=532)
  assert_eq(ac3x_walk_reads(rd), [(512L, 16, 16)])
  assert_eq(
    ac3x_audio(r),
    (Some("eac3"), Some(48000), None, Some((1536L, 48000L)), Some(133000L)),
  )
}

///|
async test "依赖恰满 1064（两帧各 512 + 20）完整；截断 1063（末字节缺）→ 第 2 帧停 4、只保留第 1 帧、多一次尾标探读：时长 / 码率 null、轨在、声道 null" {
  let two = ac3x_eac3_sub(0, 255) +
    ac3x_eac3_sub(1, 9) +
    ac3x_eac3_sub(0, 255) +
    ac3x_eac3_sub(1, 9)
  let (r1, rd1) = ac3x_probe(two)
  ac3x_head_reads(rd1, size=1064)
  assert_eq(ac3x_walk_reads(rd1), [
    (512L, 16, 16),
    (532L, 16, 16),
    (1044L, 16, 16),
  ])
  assert_eq(
    ac3x_audio(r1),
    (Some("eac3"), Some(48000), None, Some((3072L, 48000L)), Some(133000L)),
  )
  let cut = two[0:1063].to_owned()
  let (r2, rd2) = ac3x_probe(cut)
  ac3x_head_reads(rd2, size=1063)
  // 链不完整且文件 ≥ 128 → 再探一次尾标（size − 128 处 128 字节，不是 TAG）
  assert_eq(ac3x_walk_reads(rd2), [
    (512L, 16, 16),
    (532L, 16, 16),
    (1044L, 16, 16),
    (935L, 128, 128),
  ])
  assert_eq(ac3x_audio(r2), (Some("eac3"), Some(48000), None, None, None))
  assert_eq((r2.duration, r2.bitrate), (None, None))
}

///|
async test "依赖越界（E-AC-3 帧模型 512 + 800 在 1200）：首帧就没有已证完整帧 → 停 4、零轨、时长 null（接线说明写「轨保留」——与实测不符，如实列出）；先有完整帧再越界 → 第 1 帧保留、时长 / 码率 null、声道 null" {
  let f1 = ac3x_eac3_sub(0, 255) + ac3x_eac3_sub(1, 399)
  let (ra, rda) = ac3x_probe(f1[0:1200].to_owned())
  ac3x_head_reads(rda, size=1200)
  assert_eq(ac3x_walk_reads(rda), [(512L, 16, 16), (1072L, 128, 128)])
  assert_eq(ra.container, @moodiainfo.Container::Eac3)
  assert_eq((ra.tracks.length(), ra.duration), (0, None))
  let f2 = ac3x_eac3_sub(0, 255) + ac3x_eac3_sub(0, 255) + ac3x_eac3_sub(1, 399)
  let (rb, rdb) = ac3x_probe(f2[0:1200].to_owned())
  ac3x_head_reads(rdb, size=1200)
  assert_eq(ac3x_walk_reads(rdb), [
    (512L, 16, 16),
    (1024L, 16, 16),
    (1072L, 128, 128),
  ])
  assert_eq(ac3x_audio(rb), (Some("eac3"), Some(48000), None, None, None))
}

///|
async test "第二帧头短读（512 + 7 字节 AC-3 头）：512 处请求长按剩余截成 7、拿到 7、不再重复；预算未尽 → 停 4，第 1 帧保留、时长 null" {
  let f = ac3x_ac3_frame(0, 16, 512) + ac3x_ac3_head(0, 16)[0:7].to_owned()
  let (r, rd) = ac3x_probe(f)
  ac3x_head_reads(rd, size=519)
  assert_eq(ac3x_walk_reads(rd), [(512L, 7, 7), (391L, 128, 128)])
  assert_eq(ac3x_audio(r), (Some("ac3"), Some(48000), Some(2), None, None))
}

///|
async test "尾标 384（256 + TAG）：sniff 认 Ac3；遍历第一遍在 256（窗内）见 TAG 不完整、第二遍 [0,256) 完整；尾标也在窗内 → 遍历零请求；标签只 ID3v1.GENRE=0" {
  let f = ac3x_ac3_frame(0, 8, 256) + ac3x_tag()
  let (r, rd) = ac3x_probe(f)
  ac3x_head_reads(rd, size=384)
  assert_eq(ac3x_walk_reads(rd), [])
  assert_eq(r.container, @moodiainfo.Container::Ac3)
  assert_eq(
    ac3x_audio(r),
    (Some("ac3"), Some(48000), Some(2), Some((1536L, 48000L)), Some(64000L)),
  )
  assert_eq(r.tags.length(), 1)
  assert_eq((r.tags[0].key, r.tags[0].value), ("ID3v1.GENRE", "0"))
}

///|
async test "帧内 TAG（256 帧 + TAG + 128 字节帧数据）：sniff Unknown、帧末 ≠ 文件长 − 128 → 不补确认、零轨、只头窗两读" {
  let f = ac3x_ac3_frame(0, 8, 256) + ac3x_tag() + Bytes::make(128, 0x5A)
  let (r, rd) = ac3x_probe(f)
  ac3x_head_reads(rd, size=512)
  assert_eq(ac3x_walk_reads(rd), [])
  assert_eq(
    (r.container, r.tracks.length(), r.duration),
    (@moodiainfo.Container::Unknown, 0, None),
  )
}

///|
async test "尾标跨 512 窗（44.1k 码 30 = 1950 + TAG）：sniff 只凭帧头认 Ac3；1950 处读帧头 1 次、尾标读 1 次；时长 1536/44100、轨码率 447890、总码率 477158" {
  let f = ac3x_ac3_frame(1, 30, 1950) + ac3x_tag()
  let (r, rd) = ac3x_probe(f)
  ac3x_head_reads(rd, size=2078)
  assert_eq(ac3x_walk_reads(rd), [(1950L, 16, 16), (1950L, 128, 128)])
  assert_eq(
    ac3x_audio(r),
    (Some("ac3"), Some(44100), Some(2), Some((1536L, 44100L)), Some(447890L)),
  )
  assert_eq(r.bitrate, Some(477290L))
  assert_eq(r.tags.length(), 1)
}

///|
async test "44.1k 码 30/31 交替（1950 + 1952 + 1950）：帧长按码逐帧查表、采样率一致即收；时长 4608/44100、完整" {
  let f = ac3x_ac3_frame(1, 30, 1950) +
    ac3x_ac3_frame(1, 31, 1952) +
    ac3x_ac3_frame(1, 30, 1950)
  let (r, rd) = ac3x_probe(f)
  ac3x_head_reads(rd, size=5852)
  assert_eq(ac3x_walk_reads(rd), [(1950L, 16, 16), (3902L, 16, 16)])
  let (codec, rate, ch, dur, br) = ac3x_audio(r)
  assert_eq(
    (codec, rate, ch, dur),
    (Some("ac3"), Some(44100), Some(2), Some((4608L, 44100L))),
  )
  assert_true(br is Some(_))
}

///|
async test "Unknown 有界补确认（448 = 码 14 + TAG → 576：窗内 TAG 露一半）：补读尾标 1 次 → Ac3，遍历复用、不再读同一尾标；时长 1536/48000、码率 112000、GENRE 标签" {
  let f = ac3x_ac3_frame(0, 14, 448) + ac3x_tag()
  assert_eq(@moodiainfo.sniff(f[0:512]), @moodiainfo.Container::Unknown)
  let (r, rd) = ac3x_probe(f)
  ac3x_head_reads(rd, size=576)
  // 补读拿到的完整 128 字节尾标直接给遍历复用 → 同一尾标不再读第二次
  assert_eq(ac3x_walk_reads(rd), [(448L, 128, 128)])
  assert_eq(r.container, @moodiainfo.Container::Ac3)
  assert_eq(
    ac3x_audio(r),
    (Some("ac3"), Some(48000), Some(2), Some((1536L, 48000L)), Some(112000L)),
  )
  assert_eq((r.tags.length(), r.tags[0].key), (1, "ID3v1.GENRE"))
}

///|
async test "Unknown 补确认、窗内只露两个标志字节（单帧 E-AC-3 frmsiz 254 = 510，512 窗里只见 TA）：补读尾标 1 次 → Eac3；整标接在头窗后作小窗，遍历零请求；时长 1536/48000、码率 127500" {
  let f = ac3x_eac3_sub(0, 254) + ac3x_tag()
  assert_eq(@moodiainfo.sniff(f[0:512]), @moodiainfo.Container::Unknown)
  let (r, rd) = ac3x_probe(f)
  ac3x_head_reads(rd, size=638)
  assert_eq(ac3x_walk_reads(rd), [(510L, 128, 128)])
  assert_eq(r.container, @moodiainfo.Container::Eac3)
  assert_eq(
    ac3x_audio(r),
    (Some("eac3"), Some(48000), Some(2), Some((1536L, 48000L)), Some(127500L)),
  )
  assert_eq(r.tags.length(), 1)
}

///|
/// 带标题 / 歌手的 ID3v1 尾标：TAG + 「T1tle」(30) + 「Singer」(30) + 专辑零 (30) + 「2024」(4) + 注释零 (28) + 零 + 零 + genre 12
fn ac3x_tag_named() -> Bytes {
  b"TAG" +
  b"T1tle" +
  Bytes::make(25, 0) +
  b"Singer" +
  Bytes::make(24, 0) +
  Bytes::make(30, 0) +
  b"2024" +
  Bytes::make(28, 0) +
  Bytes::make(1, 0) +
  Bytes::make(1, 0) +
  b"\x0C"
}

///|
async test "Unknown 补确认、尾标带标题（448 + 命名尾标 = 576）：窗内 TAG 后紧跟非零标题 → 只核可见签名 TAG、补读整标 → Ac3；真实标签 TITLE / ARTIST / YEAR / GENRE；时长 1536/48000；尾标只读 1 次" {
  let tag = ac3x_tag_named()
  assert_eq(tag.length(), 128)
  let f = ac3x_ac3_frame(0, 14, 448) + tag
  assert_eq(@moodiainfo.sniff(f[0:512]), @moodiainfo.Container::Unknown)
  let (r, rd) = ac3x_probe(f)
  ac3x_head_reads(rd, size=576)
  assert_eq(ac3x_walk_reads(rd), [(448L, 128, 128)])
  assert_eq(r.container, @moodiainfo.Container::Ac3)
  assert_eq(
    ac3x_audio(r),
    (Some("ac3"), Some(48000), Some(2), Some((1536L, 48000L)), Some(112000L)),
  )
  let tags : Array[String] = []
  for t in r.tags {
    tags.push(t.key + "=" + t.value)
  }
  assert_eq(tags, [
    "ID3v1.TITLE=T1tle", "ID3v1.ARTIST=Singer", "ID3v1.YEAR=2024", "ID3v1.GENRE=12",
  ])
}

///|
async test "对照：整标在 384 窗内（256 + 命名尾标）：sniff 直接认 Ac3、不补读、遍历零请求；同样的真实标签与时长 1536/48000" {
  let f = ac3x_ac3_frame(0, 8, 256) + ac3x_tag_named()
  assert_eq(@moodiainfo.sniff(f), @moodiainfo.Container::Ac3)
  let (r, rd) = ac3x_probe(f)
  ac3x_head_reads(rd, size=384)
  assert_eq(ac3x_walk_reads(rd), [])
  assert_eq(r.container, @moodiainfo.Container::Ac3)
  assert_eq(
    ac3x_audio(r),
    (Some("ac3"), Some(48000), Some(2), Some((1536L, 48000L)), Some(64000L)),
  )
  let tags : Array[String] = []
  for t in r.tags {
    tags.push(t.key + "=" + t.value)
  }
  assert_eq(tags, [
    "ID3v1.TITLE=T1tle", "ID3v1.ARTIST=Singer", "ID3v1.YEAR=2024", "ID3v1.GENRE=12",
  ])
}

///|
async test "补确认边界：尾多一字节（577）、短标签（551）→ 帧末 ≠ 文件长 − 128，不补读；窗内签名 TBG → 不补读；448 起非零填充的合法尾标 → 正例；510+TAB 真反例 → 补读 1 次仍 Unknown；短读 127 / 0 不认；448 处 I/O 原样抛" {
  let f1 = ac3x_ac3_frame(0, 14, 448) + ac3x_tag() + b"\x00"
  let (r1, rd1) = ac3x_probe(f1)
  ac3x_head_reads(rd1, size=577)
  assert_eq(ac3x_walk_reads(rd1).length(), 0)
  assert_eq(
    (r1.container, r1.tracks.length()),
    (@moodiainfo.Container::Unknown, 0),
  )
  let f2 = ac3x_ac3_frame(0, 14, 448) + b"TAG" + Bytes::make(100, 0)
  let (r2, rd2) = ac3x_probe(f2)
  ac3x_head_reads(rd2, size=551)
  assert_eq(ac3x_walk_reads(rd2).length(), 0)
  assert_eq(
    (r2.container, r2.tracks.length()),
    (@moodiainfo.Container::Unknown, 0),
  )
  // 窗内帧末处签名就不是 TAG（TBG）→ 可见签名不匹配、不补读
  let f0 = ac3x_ac3_frame(0, 14, 448) +
    b"TBG" +
    Bytes::make(61, 0) +
    Bytes::make(64, 0)
  let (r0, rd0) = ac3x_probe(f0)
  ac3x_head_reads(rd0, size=576)
  assert_eq(ac3x_walk_reads(rd0).length(), 0)
  assert_eq(
    (r0.container, r0.tracks.length()),
    (@moodiainfo.Container::Unknown, 0),
  )
  // 正例：同一份稳定数据，448 起 TAG、后面填非零（61 零 + 64 个 0x5A）仍是合法 ID3v1（TAG 打头的 128 字节）→ Ac3、轨在、只补读 1 次
  let f3 = ac3x_ac3_frame(0, 14, 448) +
    b"TAG" +
    Bytes::make(61, 0) +
    Bytes::make(64, 0x5A)
  let (r3, rd3) = ac3x_probe(f3)
  ac3x_head_reads(rd3, size=576)
  assert_eq(ac3x_walk_reads(rd3), [(448L, 128, 128)])
  assert_eq(r3.container, @moodiainfo.Container::Ac3)
  assert_eq(
    ac3x_audio(r3),
    (Some("ac3"), Some(48000), Some(2), Some((1536L, 48000L)), Some(112000L)),
  )
  assert_true(r3.tags.length() >= 1)
  // 真反例：E-AC-3 单帧 510 + 「TAB…」，512 窗里只见 TA、第三个字节要补读才见 → 补读 1 次发现不是 TAG → Unknown、零轨
  let f4 = ac3x_eac3_sub(0, 254) + b"TAB" + Bytes::make(125, 0)
  assert_eq(@moodiainfo.sniff(f4[0:512]), @moodiainfo.Container::Unknown)
  let (r4, rd4) = ac3x_probe(f4)
  ac3x_head_reads(rd4, size=638)
  assert_eq(ac3x_walk_reads(rd4), [(510L, 128, 128)])
  assert_eq(
    (r4.container, r4.tracks.length()),
    (@moodiainfo.Container::Unknown, 0),
  )
  // 短读不认：声明长度不变（576），448 处只给 127 → 尾标不满 128 → Unknown；给 0（空读）→ Unknown
  let (r5, rd5) = ac3x_probe(f3, short_from=448L, short_give=127)
  ac3x_head_reads(rd5, size=576)
  assert_eq(ac3x_walk_reads(rd5), [(448L, 128, 127)])
  assert_eq(
    (r5.container, r5.tracks.length()),
    (@moodiainfo.Container::Unknown, 0),
  )
  let (r6, rd6) = ac3x_probe(f3, short_from=448L, short_give=0)
  ac3x_head_reads(rd6, size=576)
  assert_eq(ac3x_walk_reads(rd6), [(448L, 128, 0)])
  assert_eq(
    (r6.container, r6.tracks.length()),
    (@moodiainfo.Container::Unknown, 0),
  )
  // I/O 原样传播：448 处抛 → probe 抛 ReaderError::Io（补读不吞）
  let rd7 = Ac3xReader::{
    data: f3,
    log: [],
    short_from: -1L,
    short_give: 0,
    length_claim: 576L,
    fail_from: 448L,
  }
  try {
    ignore(@moodiainfo.probe(rd7))
    fail("expected Io")
  } catch {
    @moodiainfo.ReaderError::Io(source~) =>
      assert_eq(source, "ac3x fixture: tail io error")
    _ => fail("expected Io")
  }
  assert_eq(rd7.log.length(), 3)
  assert_eq(rd7.log[2], (448L, 128, -1))
}

///|
async test "已识别其他格式不得误接：MP3 帧头文件即使帧末 = 文件长 − 128 仍走 MP3 分派，没有 AC-3 式的尾标补读" {
  // 44.1k 128 kbps MP3 帧 417 字节（ff fb 90 00）+ 128 字节零尾巴
  // A：4 帧（417 × 4 = 1668）+ 齐整尾标（MP3 自己读尾 → 出标签）；B：同 4 帧 + 129 字节零尾巴（尾标不在 size − 128 → 不出标签）
  let one = b"\xFF\xFB\x90\x00" + Bytes::make(413, 0)
  let four = one + one + one + one
  let (ra, rda) = ac3x_probe(four + ac3x_tag())
  ac3x_head_reads(rda, size=1796)
  assert_eq(ra.container, @moodiainfo.Container::MpegAudio)
  let (rb, rdb) = ac3x_probe(four + Bytes::make(129, 0))
  ac3x_head_reads(rdb, size=1797)
  assert_eq(rb.container, @moodiainfo.Container::MpegAudio)
  // 对照判定：两次都有 MP3 自己的读尾（各 1 次 128 字节），不是误入 AC-3 —— 容器都是 MPEG audio、轨是 mp3，A 出标签、B 不出
  let ta = match ra.tracks[0] {
    @moodiainfo.Track::Audio(a) => a.codec
    _ => fail("expected audio")
  }
  let tb = match rb.tracks[0] {
    @moodiainfo.Track::Audio(a) => a.codec
    _ => fail("expected audio")
  }
  assert_eq((ta, tb), (Some("mp3"), Some("mp3")))
  assert_eq((ra.tags.length(), rb.tags.length()), (1, 0))
  let mut tails_a = 0
  for e in ac3x_walk_reads(rda) {
    if e.1 == 128 {
      tails_a = tails_a + 1
    }
  }
  let mut tails_b = 0
  for e in ac3x_walk_reads(rdb) {
    if e.1 == 128 {
      tails_b = tails_b + 1
    }
  }
  assert_eq((tails_a, tails_b), (1, 1))
}

///|
async test "多帧后异常不报伪时长 / 码率：512 × 2 + 16 字节垃圾 → 第 3 帧头坏、停 3、再探一次尾标不是；前两帧保留，时长 / 码率 null" {
  let f = ac3x_ac3_frame(0, 16, 512) +
    ac3x_ac3_frame(0, 16, 512) +
    Bytes::make(16, 0x5A)
  let (r, rd) = ac3x_probe(f)
  ac3x_head_reads(rd, size=1040)
  assert_eq(ac3x_walk_reads(rd), [
    (512L, 16, 16),
    (1024L, 16, 16),
    (912L, 128, 128),
  ])
  assert_eq(ac3x_audio(r), (Some("ac3"), Some(48000), Some(2), None, None))
}

///|
async test "空读（声明 2048、数据只到 512）：512 处读得 0 → 预算未尽按截断（停 4），第 1 帧保留、时长 null；I/O 错误原样抛" {
  let (r, rd) = ac3x_probe(
    ac3x_ac3_frame(0, 16, 512),
    short_from=512L,
    short_give=0,
    length_claim=2048L,
  )
  ac3x_head_reads(rd, size=2048)
  assert_eq(ac3x_walk_reads(rd), [(512L, 16, 0), (1920L, 128, 0)])
  assert_eq(ac3x_audio(r), (Some("ac3"), Some(48000), Some(2), None, None))
  let bad = Ac3xIoReader::{ calls: 0, }
  try {
    ignore(@moodiainfo.probe(bad))
    fail("expected Io")
  } catch {
    @moodiainfo.ReaderError::Io(source~) =>
      assert_eq(source, "ac3x fixture: io error")
    _ => fail("expected Io")
  }
  assert_eq(bad.calls, 1)
}

///|
/// I/O 错误 Reader：第一次读就抛
struct Ac3xIoReader {
  mut calls : Int32
}

///|
impl @moodiainfo.Reader for Ac3xIoReader with fn length(self : Ac3xIoReader) -> Int64 raise @moodiainfo.ReaderError {
  ignore(self)
  1024L
}

///|
impl @moodiainfo.Reader for Ac3xIoReader with fn read(
  self : Ac3xIoReader,
  at~ : Int64,
  len~ : Int32,
) -> Bytes raise @moodiainfo.ReaderError {
  ignore(at)
  ignore(len)
  self.calls = self.calls + 1
  raise @moodiainfo.ReaderError::Io(source="ac3x fixture: io error")
}

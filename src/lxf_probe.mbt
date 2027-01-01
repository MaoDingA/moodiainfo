///|
// lxf_probe.mbt — LXF（Leitch / Harris 广播录像交换格式）只读解析。布局依据公开的解码器实现
// （libavformat/lxfdec.c，release/9.0）：
//   包头：`LEITCH\0\0` 8 字节 + Version u32 LE（0 / 1）+ HeaderSize u32 LE（v0 ≥ 60、v1 ≥ 72、≤ 256、4 对齐）
//         + PacketType u32 LE + 保留（v0 12 字节 / v1 20 字节）+ 按类型：video{format, size, VBI 长, 元数据长}
//         audio{（v0 再 8 字节）audio_format, 声道掩码, track_size} other{tmp, size, tmp==1 时 extended_size}
//   校验和：包头按 4 字节 LE 累加为零。
//   首包（other 类型）载荷固定 120 字节头数据：+32 视频帧数 u32、+40 video_params u32（[14..22] 码率 Mbps、[0..4] 视频格式 tag、
//         bit22 VBI）、+56 录制日期 u16、+58 过期日期 u16（年 = 1900 + [0..7]、月 [7..11]、日 [11..16]）、+116 disk_params u32
//         （[4..6] 声道档位：2 / 4 / 8 / 16）。
//   采样率固定 48000；视频帧率由首个音频包的样本数定：8008 → 30000/1001，1920 → 25，其它不给（不猜）。
// 头里没有的（宽高、像素格式等）一律不写。

///|
/// 包走查上限：只为找到首个音频包（定帧率与 PCM 位深），通常在文件开头附近
let lxf_walk_packets_cap : Int32 = 64

///|
/// 规范固定的音频采样率
let lxf_sample_rate : Int64 = 48000L

///|
/// 首包载荷（头数据）长度
let lxf_header_data_size : Int32 = 120

///|
priv struct LxfHead {
  version : Int64
  header_size : Int64
  packet_type : Int64
  /// 载荷大小（按类型解析；解析不了为 None）
  payload : Int64?
  extended_size : Int64
  checksum_ok : Bool
}

///|
/// 包头校验和：按 4 字节 LE 累加，低 32 位为零即通过
fn lxf_checksum_ok(buf : Bytes, len : Int32) -> Bool {
  let mut sum = 0xFFFFFFFFL & 0L
  let mut p = 0
  while p + 4 <= len {
    sum = (sum + (cf_le32(buf, at=p) & 0xFFFFFFFFL)) & 0xFFFFFFFFL
    p += 4
  }
  sum == 0L
}

///|
/// 解析一个包头（`buf` 至少含 `header_size` 字节，从 0 起）。结构不合法 → None。
fn lxf_parse_header(buf : Bytes, len : Int32) -> LxfHead? {
  if len < 16 || !has_bytes(buf[:], at=0, b"LEITCH\x00\x00") {
    return None
  }
  let version = cf_le32(buf, at=8)
  let header_size = cf_le32(buf, at=12)
  if version > 1L {
    return None
  }
  let lower = if version == 0L { 60L } else { 72L }
  if header_size < lower || header_size > 256L || header_size % 4L != 0L {
    return None
  }
  if header_size > len.to_int64() {
    return None
  }
  let packet_type = cf_le32(buf, at=16)
  let base = if version == 1L { 40 } else { 32 }
  let mut payload : Int64? = None
  let mut extended = 0L
  let ok32 = fn(at : Int32) -> Bool { at + 4 <= header_size.to_int() }
  match packet_type {
    0L =>
      if ok32(base + 24) {
        // 载荷 = 视频大小 + VBI + 元数据（VBI / 元数据长度分别在 base+12 / base+20）
        let size = cf_le32(buf, at=base + 4)
        let vbi = cf_le32(buf, at=base + 12)
        let meta = cf_le32(buf, at=base + 20)
        payload = Some(size + vbi + meta)
      }
    1L => {
      let ab = base + 8
      if ok32(ab + 8) {
        let mask = cf_le32(buf, at=ab + 4)
        let track = cf_le32(buf, at=ab + 8)
        payload = Some(lxf_popcount32(mask) * track)
      }
    }
    _ =>
      if ok32(base + 4) {
        let tmp = cf_le32(buf, at=base)
        let size = cf_le32(buf, at=base + 4)
        if tmp == 1L && ok32(base + 12) {
          extended = cf_le32(buf, at=base + 8)
        }
        payload = Some(size)
      }
  }
  Some({
    version,
    header_size,
    packet_type,
    payload,
    extended_size: extended,
    checksum_ok: lxf_checksum_ok(buf, header_size.to_int()),
  })
}

///|
fn lxf_popcount32(v : Int64) -> Int64 {
  cf_popcount(v.to_int()).to_int64()
}

///|
/// 视频格式 tag（video_params 低 4 位）→ 编码名；表来自解码器实现
fn lxf_video_codec(tag : Int64) -> String? {
  match tag {
    0L => Some("mjpeg")
    1L => Some("mpeg1video")
    2L | 3L | 9L => Some("mpeg2video")
    4L | 5L | 6L => Some("dvvideo")
    7L | 8L => Some("rawvideo")
    _ => None
  }
}

///|
/// 紧密打包 PCM 的位深（audio_format 高 6 位）；低位 6 位是容器位深，两者不等即非紧密打包 → None
fn lxf_audio_bits(audio_format : Int64) -> Int32? {
  let bits = (audio_format >> 6) & 0x3FL
  let container = audio_format & 0x3FL
  if bits != container {
    return None
  }
  match bits {
    16L => Some(16)
    20L => Some(20)
    24L => Some(24)
    32L => Some(32)
    _ => None
  }
}

///|
fn lxf_pcm_codec_opt(bits : Int32?) -> String? {
  match bits {
    Some(b) => lxf_pcm_codec(b)
    None => None
  }
}

///|
fn lxf_pcm_codec(bits : Int32) -> String? {
  match bits {
    16 => Some("pcm_s16le")
    20 => Some("pcm_lxf")
    24 => Some("pcm_s24le")
    32 => Some("pcm_s32le")
    _ => None
  }
}

///|
/// 打包日期（年 = 1900 + 低 7 位、月 4 位、日 5 位）→ `YYYY-MM-DD`；月日不在范围 → None（不猜）
fn lxf_packed_date(v : Int64) -> String? {
  let year = 1900L + (v & 0x7FL)
  let month = (v >> 7) & 0xFL
  let day = (v >> 11) & 0x1FL
  if month < 1L || month > 12L || day < 1L || day > 31L {
    return None
  }
  let mut ms = month.to_string()
  if ms.length() < 2 {
    ms = "0" + ms
  }
  let mut ds = day.to_string()
  if ds.length() < 2 {
    ds = "0" + ds
  }
  Some("\{year}-\{ms}-\{ds}")
}

///|
/// 首个音频包的 PCM 位深与帧率判定样本数（track_size × 8 ÷ 位深）
priv struct LxfAudioPacket {
  bits : Int32?
  samples : Int64?
  track_size : Int64
}

///|
/// 从 `pos` 起有界走包，找到首个音频包就停；走不动（坏结构 / 越界 / 预算尽）返回 None。
/// 每个包只读包头（≤ 256 字节）。
async fn lxf_find_first_audio(
  r : &Reader,
  start : Int64,
  size : Int64,
  budget : ProbeBudget,
  version : Int64,
) -> LxfAudioPacket? raise ReaderError {
  let mut pos = start
  let mut walked = 0
  while walked < lxf_walk_packets_cap && pos < size {
    let want = probe_clamp(256, size - pos)
    let buf = probe_read_window(r, pos, want, budget)
    if buf.length() < 16 {
      return None
    }
    let head = match lxf_parse_header(buf, buf.length()) {
      Some(h) => h
      None => return None
    }
    if head.version != version {
      return None
    }
    if head.packet_type == 1L {
      let base = if version == 1L { 40 } else { 32 }
      let ab = base + 8
      let af = cf_le32(buf, at=ab)
      let track = cf_le32(buf, at=ab + 8)
      let bits = lxf_audio_bits(af)
      let samples = match bits {
        Some(b) => if b > 0 { Some(track * 8L / b.to_int64()) } else { None }
        None => None
      }
      return Some({ bits, samples, track_size: track, })
    }
    let payload = match head.payload {
      Some(p) => p
      None => return None
    }
    let step = match lxf_add3(head.header_size, payload, head.extended_size) {
      Some(s) => s
      None => return None
    }
    if step <= 0L || pos + step > size {
      return None
    }
    pos = pos + step
    walked += 1
  }
  None
}

///|
/// 三个非负数相加，溢出 Int64 → None
fn lxf_add3(a : Int64, b : Int64, c : Int64) -> Int64? {
  if a < 0L || b < 0L || c < 0L {
    return None
  }
  if a > 9223372036854775807L - b {
    return None
  }
  let ab = a + b
  if ab > 9223372036854775807L - c {
    return None
  }
  Some(ab + c)
}

///|
/// 按包类型说名字（只用于标签）
fn lxf_packet_type_name(t : Int64) -> String {
  match t {
    0L => "video"
    1L => "audio"
    _ => "other"
  }
}

///|
async fn lxf_make_report(
  r : &Reader,
  head : Bytes,
  size : Int64,
  budget : ProbeBudget,
) -> Report raise ReaderError {
  let first = match lxf_parse_header(head, head.length()) {
    Some(h) => h
    None => return cf_empty_report(container=Lxf, file_size=size)
  }
  let tags : Array[Tag] = []
  tags.push({ key: "lxf.version", value: first.version.to_string(), })
  tags.push({ key: "lxf.header_size", value: first.header_size.to_string(), })
  tags.push({
    key: "lxf.header_checksum",
    value: if first.checksum_ok {
      "ok"
    } else {
      "error"
    },
  })
  // 首包必须是「other」类型且载荷恰为 120 字节的头数据；否则头数据不可信，只报包头事实
  // 首包载荷解析不出（None）按「不是 120」处理：头数据不可信，只报包头事实
  let payload_is_header_data = match first.payload {
    Some(p) => p == lxf_header_data_size.to_int64()
    None => false
  }
  if first.packet_type == 0L ||
    first.packet_type == 1L ||
    !payload_is_header_data {
    tags.push({
      key: "lxf.header_packet_type",
      value: lxf_packet_type_name(first.packet_type),
    })
    return Report::{
      ..cf_empty_report(container=Lxf, file_size=size),
      tags,
      header_size: None,
      data_size: None,
      footer_size: None,
      stream_size: None,
    }
  }
  if first.extended_size > 0L {
    tags.push({
      key: "lxf.extended_size",
      value: first.extended_size.to_string(),
    })
  }
  let data_at = first.header_size.to_int()
  if data_at + lxf_header_data_size > head.length() {
    return Report::{
      ..cf_empty_report(container=Lxf, file_size=size),
      tags,
      header_size: None,
      data_size: None,
      footer_size: None,
      stream_size: None,
    }
  }
  let frames = cf_le32(head, at=data_at + 32)
  let video_params = cf_le32(head, at=data_at + 40)
  let record_date = cf_le16(head, at=data_at + 56).to_int64()
  let expiration_date = cf_le16(head, at=data_at + 58).to_int64()
  let disk_params = cf_le32(head, at=data_at + 116)
  let mbps = (video_params >> 14) & 0xFFL
  let video_tag = video_params & 0xFL
  let has_vbi = ((video_params >> 22) & 1L) == 1L
  let channels = 1L << (((disk_params >> 4) & 3L) + 1L).to_int()
  tags.push({ key: "lxf.video_format_tag", value: video_tag.to_string(), })
  match lxf_packed_date(record_date) {
    Some(d) => tags.push({ key: "lxf.record_date", value: d, })
    None => ()
  }
  match lxf_packed_date(expiration_date) {
    Some(d) => tags.push({ key: "lxf.expiration_date", value: d, })
    None => ()
  }
  if has_vbi {
    tags.push({ key: "lxf.vbi", value: "present", })
  }
  // 首个音频包：定 PCM 位深与帧率
  let walk_from = match
    lxf_add3(
      first.header_size,
      lxf_header_data_size.to_int64(),
      first.extended_size,
    ) {
    Some(v) => v
    None =>
      return Report::{
        ..cf_empty_report(container=Lxf, file_size=size),
        tags,
        header_size: None,
        data_size: None,
        footer_size: None,
        stream_size: None,
      }
  }
  let audio = lxf_find_first_audio(r, walk_from, size, budget, first.version)
  let mut frame_rate = None
  match audio {
    Some(a) => {
      tags.push({
        key: "lxf.audio_track_size",
        value: a.track_size.to_string(),
      })
      match a.samples {
        Some(n) =>
          if n == lxf_sample_rate * 5005L / 30000L {
            frame_rate = cf_rate(30000L, den=1001L)
          } else if n == lxf_sample_rate / 25L {
            frame_rate = cf_rate(25L, den=1L)
          }
        None => ()
      }
    }
    None => ()
  }
  // 视频轨：时长 = 帧数 ÷ 帧率（先比后乘）
  let mut video_duration = None
  if frames > 0L {
    match frame_rate {
      Some(fr) =>
        if frames <= 9223372036854775807L / fr.den {
          video_duration = cf_dur(frames * fr.den, timescale=fr.num)
        }
      None => ()
    }
  }
  let video_bitrate = if mbps > 0L { Some(mbps * 1000000L) } else { None }
  let tracks : Array[Track] = []
  // 编码名认不出就 None（可选字段的本意），不写占位词
  tracks.push(
    Video({
      ..cf_video(
        id=1,
        codec="",
        codec_id=Some(video_tag.to_string()),
        width=0,
        height=0,
        frame_rate~,
        bitrate=video_bitrate,
        duration=video_duration,
      ),
      codec: lxf_video_codec(video_tag),
    }),
  )
  match audio {
    Some(a) =>
      if channels > 0L {
        tracks.push(
          Audio({
            ..cf_audio(
              id=2,
              codec="",
              codec_id=a.bits.map(fn(b) { b.to_string() }),
              sample_rate=cf_i32(lxf_sample_rate),
              channels=cf_i32(channels),
              bit_depth=a.bits,
            ),
            codec: lxf_pcm_codec_opt(a.bits),
          }),
        )
      }
    None => ()
  }
  // 容器：时长跟视频；码率 = 文件 × 8 ÷ 秒（先比后乘）
  let duration = video_duration
  let mut bitrate : Int64? = None
  match duration {
    Some(d) =>
      match d.seconds() {
        Some(sec) =>
          if sec.num > 0L && size <= 9223372036854775807L / 8L / sec.num {
            bitrate = Some(size * 8L * sec.den / sec.num)
          }
        None => ()
      }
    None => ()
  }
  let report = cf_empty_report(container=Lxf, file_size=size, tags~)
  Report::{
    ..report,
    duration,
    bitrate,
    tracks,
    header_size: None,
    data_size: None,
    footer_size: None,
    stream_size: None,
  }
}

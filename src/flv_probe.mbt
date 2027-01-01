///|
// flv_probe.mbt — FLV（Adobe Flash Video v1）：9 字节 `FLV\x01` 头 + 有界 Tag 头跳读（11 字节 Tag 头 + 跳载荷 + 4 字节 PreviousTagSize）。
//   Script Tag（18）：有界解析 AMF0 `onMetaData`（深度 ≤ 8）——文本键值入 tags；数字只在双精度值恰为整数时取 width / height（不做浮点近似）。
//   Video Tag（9）：codec_id 2 flv1 / 3 flashsv / 4 vp6f / 5 vp6a / 6 flashsv2 / 7 h264 / 12 hevc；Enhanced（低 4 位 0xF）按四字符码 hvc1 / av01 / vp09；
//     序列头直接复用 avc.mbt / hevc.mbt / av1.mbt 取精确宽高、位深、色度、色彩。
//   Audio Tag（8）：sound_format 1 adpcm_swf / 2 mp3 / 7 pcm_alaw / 8 pcm_mulaw / 10 aac / 11 speex 等；aac 序列头直接复用 mp4_aac.mbt AudioSpecificConfig。
//   起点：DataOffset 处按规范先有 4 字节 PreviousTagSize0（恒 0），其后才是首个 Tag；没有它而直接是合法 Tag 头的文件也接。
//   全文件有界 Tag 走查（预算 + flv_scan_cap + Tag 数上限，只读 11 字节 Tag 头与 Tag 体首 2 字节）：视频帧 = 帧类型 1/2 且
//     AVC / HEVC / Enhanced 的包类型 1 的 Tag（序列头 / 结束标记不算），音频 AAC 帧 = 包类型 1 的 Tag；各流记首末时间戳、帧数、
//     帧数据字节。时长 / 码率：视频 = 帧数 ÷ onMetaData 声明的整数帧率；AAC 音频 = 帧数 × 1024 ÷ 采样率；码率 = 帧数据字节 × 8 ÷ 时长。
//   尾部：末 4 字节 PreviousTagSize 回跳核末尾完整 Tag 头（32 位毫秒时间戳），轨都没有时长时才用它给容器时长。载荷不解码。

///|
let flv_amf_max_depth : Int32 = 8

///|
let flv_seq_cap : Int32 = 65536

///|
/// 全文件 Tag 走查的累计字节上限（Tag 头 + 声明体长）
let flv_scan_cap : Int64 = 67108864L

///|
/// 全文件 Tag 走查的 Tag 数上限
let flv_max_tags : Int64 = 1048576L

///|
/// AAC 每帧采样数（ISO/IEC 14496-3 4.5.3 解码器输出帧长 1024）
let flv_aac_samples_per_frame : Int64 = 1024L

///|
fn flv_audio_codec(fmt : Int32, rate_code : Int32) -> (String, Int32?) {
  // rate_code 0 5500 / 1 11025 / 2 22050 / 3 44100（AAC 的真实采样率来自序列头，这里不给）
  let rate = match rate_code {
    0 => Some(5500)
    1 => Some(11025)
    2 => Some(22050)
    3 => Some(44100)
    _ => None
  }
  match fmt {
    0 => ("pcm_s16be", rate)
    1 => ("adpcm_swf", rate)
    2 => ("mp3", rate)
    3 => ("pcm_s16le", rate)
    4 => ("nellymoser", rate)
    5 => ("pcm_s8", rate)
    6 => ("nellymoser", rate)
    7 => ("pcm_alaw", rate)
    8 => ("pcm_mulaw", rate)
    9 => ("aac", None)
    10 => ("aac", None)
    11 => ("speex", rate)
    14 => ("mp3", rate)
    _ => ("", rate)
  }
}

///|
fn flv_video_codec(id : Int32) -> String? {
  match id {
    2 => Some("flv1")
    3 => Some("flashsv")
    4 => Some("vp6f")
    5 => Some("vp6a")
    6 => Some("flashsv2")
    7 => Some("h264")
    12 => Some("hevc")
    _ => None
  }
}

///|
/// 双精度大端（位重解释，精确；只用于判定是否恰为整数，非整数不取）
fn flv_f64(b : Bytes, at~ : Int32) -> Double {
  let bits = cf_be32(b, at~)
  let lo = cf_be32(b, at=at + 4)
  ((bits << 32) | lo).reinterpret_as_double()
}

///|
fn flv_int_of_f64(v : Double) -> Int32? {
  if v.is_finite() && v >= 0.0 && v <= 2147483647.0 && v == v.floor() {
    Some(v.to_int())
  } else {
    None
  }
}

// ---------- AMF0 有界解析（游标） ----------

///|
/// onMetaData 里只取整数事实（非整数不取）
priv struct FlvMeta {
  mut width : Int32
  mut height : Int32
  /// onMetaData 的 `framerate`：只在双精度值恰为整数时取（不做浮点近似）
  mut frame_rate : Int32?
}

///|
/// 一路流（视频 / 音频）的 Tag 走查统计
priv struct FlvStreamStats {
  /// 首个帧 Tag 的毫秒时间戳（-1 = 没有帧）
  mut first_ts : Int64
  mut last_ts : Int64
  /// 帧 Tag 数（视频按帧类型 + 包类型判；音频只数 AAC 包类型 1）
  mut frames : Int64
  /// 帧 Tag 的声明体字节之和（含 FLV 的 Tag 体头几字节，与 Matroska 块载荷同口径）
  mut bytes : Int64
}

///|
/// AMF0 游标（方法内推进位置、置坏标志）
priv struct FlvAmf {
  b : Bytes
  mut p : Int32
  mut bad : Bool
}

///|
fn FlvAmf::u8(self : FlvAmf) -> Int32 {
  if self.bad || self.p >= self.b.length() {
    self.bad = true
    return -1
  }
  let v = byte_at(self.b, at=self.p) & 0xFF
  self.p += 1
  v
}

///|
fn FlvAmf::u16(self : FlvAmf) -> Int32 {
  if self.bad || self.p + 2 > self.b.length() {
    self.bad = true
    return -1
  }
  let v = cf_be16(self.b, at=self.p) & 0xFFFF
  self.p += 2
  v
}

///|
fn FlvAmf::u32(self : FlvAmf) -> Int64 {
  if self.bad || self.p + 4 > self.b.length() {
    self.bad = true
    return -1L
  }
  let v = cf_be32(self.b, at=self.p) & 0xFFFFFFFFL
  self.p += 4
  v
}

///|
/// 读一个字符串（u16 长度 + 字节），返回原文（去 NUL 不可信时 None，位置仍前移）
fn FlvAmf::str(self : FlvAmf) -> String? {
  let l = self.u16()
  if l < 0 || self.p + l > self.b.length() {
    self.bad = true
    return None
  }
  let s = cf_text(self.b, at=self.p, len=l)
  self.p += l
  s
}

///|
/// 数字值：恰为整数时 Some
fn FlvAmf::number(self : FlvAmf) -> Int32? {
  if self.bad || self.p + 8 > self.b.length() {
    self.bad = true
    return None
  }
  let v = flv_int_of_f64(flv_f64(self.b, at=self.p))
  self.p += 8
  v
}

///|
/// 对象 / ECMA 数组的条目循环（key 字符串 + 值），到空 key + 0x09 止；字符串入标签、整数 width / height 入 meta
fn FlvAmf::entries(
  self : FlvAmf,
  depth : Int32,
  tags : Array[Tag],
  out : FlvMeta,
) -> Unit {
  while !self.bad {
    let kl = self.u16()
    if kl < 0 {
      return
    }
    if kl == 0 {
      let end = self.u8()
      if end != 9 {
        self.bad = true
      }
      return
    }
    if self.p + kl > self.b.length() {
      self.bad = true
      return
    }
    let key = cf_text(self.b, at=self.p, len=kl)
    self.p += kl
    let vt = if self.p < self.b.length() {
      byte_at(self.b, at=self.p) & 0xFF
    } else {
      self.bad = true
      return
    }
    if vt == 2 && key is Some(k) {
      let at = self.p + 1
      let l = if at + 2 <= self.b.length() {
        cf_be16(self.b, at~) & 0xFFFF
      } else {
        self.bad = true
        return
      }
      if at + 2 + l > self.b.length() {
        self.bad = true
        return
      }
      match cf_text(self.b, at=at + 2, len=l) {
        Some(text) => tags.push({ key: k, value: text, })
        None => ()
      }
    }
    if vt == 0 && key is Some(k) {
      let at = self.p + 1
      if at + 8 <= self.b.length() {
        match flv_int_of_f64(flv_f64(self.b, at~)) {
          Some(v) =>
            if k == "width" && out.width == 0 {
              out.width = v
            } else if k == "height" && out.height == 0 {
              out.height = v
            } else if k == "framerate" && out.frame_rate is None && v > 0 {
              out.frame_rate = Some(v)
            }
          None => ()
        }
      }
    }
    self.skip(depth + 1, tags, out)
  }
}

///|
/// 跳过一个值（深度上限）；字符串 / 整数 width·height 已在 entries 里取过，这里只推进
fn FlvAmf::skip(
  self : FlvAmf,
  depth : Int32,
  tags : Array[Tag],
  out : FlvMeta,
) -> Unit {
  if depth > flv_amf_max_depth {
    self.bad = true
    return
  }
  let t = self.u8()
  match t {
    0 => {
      let _ = self.number()
      ()
    }
    1 => {
      let _ = self.u8()
      ()
    }
    2 => {
      let _ = self.str()
      ()
    }
    3 => self.entries(depth, tags, out)
    5 | 6 => ()
    8 => {
      let _ = self.u32()
      self.entries(depth, tags, out)
    }
    10 => {
      let count = self.u32()
      if count < 0L || count > 1048576L {
        self.bad = true
        return
      }
      for _i = 0L; _i < count; _i = _i + 1L {
        self.skip(depth + 1, tags, out)
        if self.bad {
          return
        }
      }
    }
    11 => {
      if self.p + 10 > self.b.length() {
        self.bad = true
        return
      }
      self.p += 10
    }
    12 => {
      let l = self.u32()
      if l < 0L || l > 16777215L || self.p + l.to_int() > self.b.length() {
        self.bad = true
        return
      }
      self.p += l.to_int()
    }
    _ => self.bad = true
  }
}

///|
/// Script Tag 体：第一项通常是 "onMetaData"，第二项是 ECMA 数组 / 对象
fn flv_parse_amf0(b : Bytes, tags : Array[Tag], out : FlvMeta) -> Unit {
  let cur = FlvAmf::{ b, p: 0, bad: false, }
  cur.skip(0, tags, out)
  if !cur.bad {
    cur.skip(0, tags, out)
  }
}

// ---------- 事实收集 ----------

///|
priv struct FlvFacts {
  mut video_codec : String?
  mut video_id : String?
  mut vwidth : Int32
  /// 1.7：SPS 编码尺寸（只在 ≠ 显示尺寸时给）
  mut vstored_width : Int32?
  mut vstored_height : Int32?
  mut vheight : Int32
  mut vbit_depth : Int32?
  mut vchroma : ChromaFormat?
  mut vcolor : ColorInfo?
  mut audio_codec : String?
  mut audio_id : String?
  mut asr : Int32?
  mut ach : Int32?
}

///|
/// 色彩三元组接线：解析器的「未知」哨兵 -1 → None（其余非负值照给）；三个分量与范围全缺 → 整个 color 为 None
/// （与 colr 盒缺失同口径），有任一已知分量才给对象
fn flv_color_of(
  primaries : Int32,
  transfer : Int32,
  matrix : Int32,
  full_range : Bool?,
) -> ColorInfo? {
  let p : Int32? = if primaries < 0 { None } else { Some(primaries) }
  let t : Int32? = if transfer < 0 { None } else { Some(transfer) }
  let m : Int32? = if matrix < 0 { None } else { Some(matrix) }
  if p is None && t is None && m is None && full_range is None {
    None
  } else {
    Some(cf_color(primaries=p, transfer=t, matrix=m, full_range~))
  }
}

///|
fn flv_video_facts(facts : FlvFacts, d : Bytes) -> Unit {
  if d.length() < 2 {
    return
  }
  let b0 = byte_at(d, at=0) & 0xFF
  let cid = b0 & 0x0F
  if cid == 0x0F {
    // Enhanced（E-RTMP）：[1] packet type（0 = 序列起始）、[2..6] 四字符码、其后配置
    if d.length() < 6 {
      return
    }
    let pt = byte_at(d, at=1) & 0xFF
    let fourcc = cf_fourcc(d, at=2)
    facts.video_id = Some(fourcc)
    if pt != 0 || facts.vwidth > 0 {
      return
    }
    let cfg = d[6:].to_owned()
    if fourcc == "hvc1" || fourcc == "hev1" {
      facts.video_codec = Some("hevc")
      match hevc_parse_config(cfg) {
        Some(h) => {
          facts.vwidth = h.width
          facts.vheight = h.height
          let (sw, sh) = vc_stored_dims(
            h.stored_width,
            h.stored_height,
            h.width,
            h.height,
          )
          facts.vstored_width = sw
          facts.vstored_height = sh
          facts.vbit_depth = Some(h.bit_depth)
          facts.vchroma = cf_chroma(h.chroma)
        }
        None => ()
      }
    } else if fourcc == "av01" {
      facts.video_codec = Some("av1")
      match av1_parse_config(cfg) {
        Some(a) => {
          facts.vchroma = cf_chroma(a.chroma)
          facts.vbit_depth = Some(a.bit_depth)
          // 序列头没写 / 不可知的分量在解析器里是 -1：这里按 None 接线（与 ISO / MKV 的 colr 口径一致），不把 -1 当值
          facts.vcolor = flv_color_of(
            a.primaries,
            a.transfer,
            a.matrix,
            a.full_range,
          )
        }
        None => ()
      }
    } else if fourcc == "vp09" {
      facts.video_codec = Some("vp9")
    }
    return
  }
  let codec = match flv_video_codec(cid) {
    Some(c) => c
    None => return
  }
  facts.video_codec = Some(codec)
  // 经典编码的 CodecID 就是 FLV 视频 Tag 头低 4 位的编号（与音频的 sound_format 编号同一写法）
  facts.video_id = Some(cid.to_string())
  if (cid == 7 || cid == 12) && d.length() >= 5 {
    // AVC / HEVC：[1] 包类型（0 = 序列头）、[2..5] 组合时间、[5..] 配置记录
    let pt = byte_at(d, at=1) & 0xFF
    if pt != 0 || facts.vwidth > 0 {
      return
    }
    let cfg = d[5:].to_owned()
    if cid == 7 {
      match avc_parse_config(cfg) {
        Some(a) => {
          facts.vwidth = a.width
          facts.vheight = a.height
          let (sw, sh) = vc_stored_dims(
            a.stored_width,
            a.stored_height,
            a.width,
            a.height,
          )
          facts.vstored_width = sw
          facts.vstored_height = sh
          facts.vbit_depth = Some(a.bit_depth)
          facts.vchroma = cf_chroma(a.chroma)
          // 序列头没写 / 不可知的分量在解析器里是 -1：这里按 None 接线（与 ISO / MKV 的 colr 口径一致），不把 -1 当值
          facts.vcolor = flv_color_of(
            a.primaries,
            a.transfer,
            a.matrix,
            a.full_range,
          )
        }
        None => ()
      }
    } else {
      match hevc_parse_config(cfg) {
        Some(h) => {
          facts.vwidth = h.width
          facts.vheight = h.height
          let (sw, sh) = vc_stored_dims(
            h.stored_width,
            h.stored_height,
            h.width,
            h.height,
          )
          facts.vstored_width = sw
          facts.vstored_height = sh
          facts.vbit_depth = Some(h.bit_depth)
          facts.vchroma = cf_chroma(h.chroma)
        }
        None => ()
      }
    }
  }
}

///|
fn flv_audio_facts(facts : FlvFacts, d : Bytes) -> Unit {
  if d.length() < 1 || facts.audio_codec is Some(_) {
    return
  }
  let b0 = byte_at(d, at=0) & 0xFF
  let fmt = (b0 >> 4) & 0x0F
  let rate_code = (b0 >> 2) & 0x03
  let (codec, rate) = flv_audio_codec(fmt, rate_code)
  if codec.length() == 0 {
    return
  }
  facts.audio_codec = Some(codec)
  facts.audio_id = Some(fmt.to_string())
  if fmt == 10 || fmt == 9 {
    // AAC：[1] 包类型（0 = 序列头）、[2..] AudioSpecificConfig
    if d.length() >= 3 && (byte_at(d, at=1) & 0xFF) == 0 {
      match flv_aac_asc(d[2:].to_owned()) {
        Some((sr, ch)) => {
          facts.asr = Some(sr)
          facts.ach = Some(ch)
        }
        None => ()
      }
    }
  } else if fmt == 11 {
    facts.asr = Some(16000)
    facts.ach = Some(1)
  } else {
    facts.asr = rate
    facts.ach = Some(2)
  }
}

///|
fn FlvStreamStats::observe(
  self : FlvStreamStats,
  ts~ : Int64,
  bytes~ : Int64,
) -> Unit {
  if self.first_ts < 0L || ts < self.first_ts {
    self.first_ts = ts
  }
  if ts > self.last_ts {
    self.last_ts = ts
  }
  self.frames = self.frames + 1L
  // 先比后加
  if self.bytes <= 9223372036854775807L - bytes {
    self.bytes = self.bytes + bytes
  }
}

///|
/// Tag 起点决策（同步，供白盒测）：`w` 是 DataOffset 处的 ≤ 15 字节。按规范先有 4 字节 PreviousTagSize0
///（恒 0）→ 首个 Tag 在 +4；没有它而直接是合法 Tag 头（类型 8 / 9 / 18、流号 0）→ 0；其余 → -1（不接）。
fn flv_tag_start(w : Bytes) -> Int64 {
  if w.length() >= 15 && w[0] == 0 && w[1] == 0 && w[2] == 0 && w[3] == 0 {
    if flv_tag_head_ok(w[4:15]) {
      return 4L
    }
    return -1L
  }
  if flv_tag_head_ok(w[0:w.length()]) {
    return 0L
  }
  -1L
}

///|
/// 11 字节 Tag 头是否合法：类型 8 / 9 / 18、流号 0
fn flv_tag_head_ok(h : BytesView) -> Bool {
  h.length() >= 11 &&
  (h[0] == 8 || h[0] == 9 || h[0] == 18) &&
  h[8] == 0 &&
  h[9] == 0 &&
  h[10] == 0
}

///|
/// 视频采样计时（走查完整、有帧、帧率已知）：帧 Tag 数、一 Tag 一帧、间隔 = 声明帧率分之一
fn flv_video_sampling(
  vstats : FlvStreamStats,
  frame_rate~ : Rational?,
  complete~ : Bool,
) -> VideoSampling? {
  if !complete || vstats.frames <= 0L {
    return None
  }
  match frame_rate {
    None => None
    Some(fr) =>
      match Duration::make(units=fr.den, timescale=fr.num) {
        None => None
        Some(last) =>
          Some({
            samples: Some(vstats.frames),
            constant_interval: Some(true),
            last_interval: Some(last),
          })
      }
  }
}

///|
/// FLV 的 AAC 序列头 AudioSpecificConfig：先按 mp4a_parse_asc；不认时再看尾随字节是不是 HE-AAC 同步扩展
/// （ISO/IEC 14496-3 4.5.1.31：syncExtensionType 0x2B7、SBR 不存在；复用器给 AAC LC 也附这 5 位 + 填充）——
/// 是则核心配置（前 2 字节）成立；SBR / PS 存在或同步类型对不上 → None。
fn flv_aac_asc(b : Bytes) -> (Int32, Int32)? {
  match mp4a_parse_asc(b) {
    Some(v) => return Some(v)
    None => ()
  }
  if b.length() != 5 {
    return None
  }
  let br : AvcBits = { data: b, pos: 16, }
  // 跳过核心配置 13 位 + GASpecificConfig 3 位后的 11 位同步类型
  let sync = match br.u(11) {
    Some(v) => v
    None => return None
  }
  if sync != 0x2B7L {
    return None
  }
  match br.flag() {
    Some(false) => ()
    _ => return None
  }
  mp4a_parse_asc(b[0:2].to_owned())
}

///|
/// 视频 Tag 是不是帧 Tag：帧类型 1 / 2；codec 7（AVC）/ 12（HEVC）/ 15（Enhanced）还要求包类型 1（0 = 序列头、2 = 结束标记）。
fn flv_video_is_frame(d : BytesView) -> Bool {
  if d.length() < 1 {
    return false
  }
  let ft = (d[0].to_int() >> 4) & 0x0F
  if ft != 1 && ft != 2 {
    return false
  }
  let codec = d[0].to_int() & 0x0F
  if codec == 7 || codec == 12 || codec == 15 {
    return d.length() >= 2 && d[1] == 1
  }
  true
}

///|
/// 音频 Tag 是不是 AAC 帧 Tag：sound_format 10 且 AAC 包类型 1（0 = 序列头）
fn flv_audio_is_aac_frame(d : BytesView) -> Bool {
  d.length() >= 2 && ((d[0].to_int() >> 4) & 0x0F) == 10 && d[1] == 1
}

///|
async fn flv_make_report(
  r : &Reader,
  head : Bytes,
  size : Int64,
  budget : ProbeBudget,
) -> Report raise ReaderError {
  if head.length() < 9 || !has_bytes(head, at=0, b"FLV") {
    return cf_empty_report(container=Flv, file_size=size)
  }
  let data_offset = cf_be32(head, at=5)
  if data_offset < 9L || data_offset > size {
    return cf_empty_report(container=Flv, file_size=size)
  }
  // 起点：规范是 DataOffset 处的 4 字节 PreviousTagSize0 之后；没有它而直接是合法 Tag 头也接
  let start_w = riff_read(r, head, data_offset, 15, budget)
  let tag_start = flv_tag_start(start_w)
  if tag_start < 0L {
    return cf_empty_report(container=Flv, file_size=size)
  }
  let facts = FlvFacts::{
    video_codec: None,
    video_id: None,
    vwidth: 0,
    vstored_width: None,
    vstored_height: None,
    vheight: 0,
    vbit_depth: None,
    vchroma: None,
    vcolor: None,
    audio_codec: None,
    audio_id: None,
    asr: None,
    ach: None,
  }
  let tags : Array[Tag] = []
  let meta = FlvMeta::{ width: 0, height: 0, frame_rate: None, }
  let vstats = FlvStreamStats::{
    first_ts: -1L,
    last_ts: -1L,
    frames: 0L,
    bytes: 0L,
  }
  let astats = FlvStreamStats::{
    first_ts: -1L,
    last_ts: -1L,
    frames: 0L,
    bytes: 0L,
  }
  let mut pos = data_offset + tag_start
  let mut scanned = 0L
  let mut tag_count = 0L
  let mut complete = false
  // 全文件有界 Tag 走查：只读 Tag 头 + Tag 体首 2 字节；序列头 / 首个 onMetaData 各读一次有界的体
  while true {
    if pos + 11L > size {
      complete = pos == size
      break
    }
    if tag_count >= flv_max_tags || scanned > flv_scan_cap {
      break
    }
    let h = riff_read(r, head, pos, 11, budget)
    if h.length() < 11 || !flv_tag_head_ok(h) {
      break
    }
    let ttype = byte_at(h, at=0) & 0xFF
    let dsize = (((byte_at(h, at=1) & 0xFF) << 16) |
    ((byte_at(h, at=2) & 0xFF) << 8) |
    (byte_at(h, at=3) & 0xFF)).to_int64()
    let ts = (((byte_at(h, at=4) & 0xFF) << 16) |
    ((byte_at(h, at=5) & 0xFF) << 8) |
    (byte_at(h, at=6) & 0xFF) |
    ((byte_at(h, at=7) & 0xFF) << 24)).to_int64()
    // Tag 头 + 体 + 后继 4 字节 PreviousTagSize 必须都在文件里
    if dsize > size - (pos + 15L) {
      break
    }
    if ttype == 9 && facts.vwidth == 0 {
      let d = riff_read(
        r,
        head,
        pos + 11L,
        probe_clamp(flv_seq_cap, dsize),
        budget,
      )
      flv_video_facts(facts, d)
    } else if ttype == 8 && facts.asr is None {
      let d = riff_read(r, head, pos + 11L, probe_clamp(64, dsize), budget)
      flv_audio_facts(facts, d)
    }
    if ttype == 9 {
      let d = riff_read(r, head, pos + 11L, 2, budget)
      if flv_video_is_frame(d) {
        vstats.observe(ts~, bytes=dsize)
      }
    } else if ttype == 8 {
      let d = riff_read(r, head, pos + 11L, 2, budget)
      if flv_audio_is_aac_frame(d) {
        astats.observe(ts~, bytes=dsize)
      }
    } else if tags.length() == 0 && meta.width == 0 && meta.frame_rate is None {
      let d = riff_read(r, head, pos + 11L, probe_clamp(65536, dsize), budget)
      flv_parse_amf0(d, tags, meta)
    }
    scanned += 15L + dsize
    pos += 15L + dsize
    tag_count += 1L
  }
  // 尾部：末 4 字节 PreviousTagSize → 末 Tag 起点 → 核 11 字节 Tag 头闭合（轨都没有时长时才用作容器时长）
  let tail = riff_read(r, head, size - 4L, 4, budget)
  let mut tail_duration : Duration? = None
  if tail.length() == 4 && size >= 15L {
    let prev = cf_be32(tail, at=0)
    let start = size - 4L - prev
    if prev >= 11L && start >= data_offset {
      let h = riff_read(r, head, start, 11, budget)
      if h.length() == 11 && flv_tag_head_ok(h) {
        let dsize = (((byte_at(h, at=1) & 0xFF) << 16) |
        ((byte_at(h, at=2) & 0xFF) << 8) |
        (byte_at(h, at=3) & 0xFF)).to_int64()
        if prev == 11L + dsize {
          let ts = (((byte_at(h, at=4) & 0xFF) << 16) |
          ((byte_at(h, at=5) & 0xFF) << 8) |
          (byte_at(h, at=6) & 0xFF) |
          ((byte_at(h, at=7) & 0xFF) << 24)).to_int64()
          tail_duration = cf_dur(ts, timescale=1000L)
        }
      }
    }
  }
  // 轨级时长只在走查完整（恰走到文件尾）时给
  let frame_rate : Rational? = match meta.frame_rate {
    Some(v) if v > 0 => Rational::make(num=v.to_int64(), den=1L)
    _ => None
  }
  let video_duration : Duration? = if complete && vstats.frames > 0L {
    match frame_rate {
      None => None
      Some(fr) =>
        if vstats.frames > 9223372036854775807L / fr.den {
          None
        } else {
          Duration::make(units=vstats.frames * fr.den, timescale=fr.num)
        }
    }
  } else {
    None
  }
  let audio_duration : Duration? = if complete &&
    astats.frames > 0L &&
    facts.asr is Some(rate) &&
    rate > 0 &&
    astats.frames <= 9223372036854775807L / flv_aac_samples_per_frame {
    Duration::make(
      units=astats.frames * flv_aac_samples_per_frame,
      timescale=rate.to_int64(),
    )
  } else {
    None
  }
  let tracks : Array[Track] = []
  if facts.video_codec is Some(codec) {
    let width = if facts.vwidth > 0 { facts.vwidth } else { meta.width }
    let height = if facts.vheight > 0 { facts.vheight } else { meta.height }
    let v = cf_video(
      id=1,
      codec~,
      codec_id=facts.video_id,
      width~,
      height~,
      frame_rate~,
      bitrate=iso_bitrate_of(vstats.bytes, video_duration),
      duration=video_duration,
      bit_depth=facts.vbit_depth,
      chroma_subsampling=facts.vchroma,
      color=facts.vcolor,
    )
    tracks.push(
      Video({
        ..v,
        sampling: flv_video_sampling(vstats, frame_rate~, complete~),
        // 1.7：SPS 编码尺寸（只在 ≠ 显示尺寸时给）
        stored_width: facts.vstored_width,
        stored_height: facts.vstored_height,
      }),
    )
  }
  if facts.audio_codec is Some(codec) {
    let aac_frames = astats.frames
    tracks.push(
      Audio(
        cf_audio(
          id=2,
          codec~,
          codec_id=facts.audio_id,
          sample_rate=facts.asr,
          channels=facts.ach,
          // AAC：帧 Tag 数 × 1024（走查完整）；其它编码不从时间戳推
          samples=if complete &&
            aac_frames > 0L &&
            aac_frames <= 9223372036854775807L / flv_aac_samples_per_frame {
            Some(aac_frames * flv_aac_samples_per_frame)
          } else {
            None
          },
          duration=audio_duration,
          bitrate=iso_bitrate_of(astats.bytes, audio_duration),
        ),
      ),
    )
  }
  // 容器时长：轨时长里最长的一条；轨都没有时长时退回末 Tag 时间戳
  let mut duration : Duration? = None
  for t in tracks {
    let d = match t {
      Video(v) => v.duration
      Audio(a) => a.duration
      _ => None
    }
    match (d, duration) {
      (Some(x), None) => duration = Some(x)
      (Some(x), Some(cur)) =>
        if iso_frac_greater(x.units, x.timescale, cur.units, cur.timescale) {
          duration = Some(x)
        }
      _ => ()
    }
  }
  if duration is None {
    duration = tail_duration
  }
  Report::{
    container: Flv,
    file_size: size,
    duration,
    bitrate: iso_total_bitrate(size, duration, tracks),
    tags,
    tracks,
    chapters: [],
    profile: None,
    is_streamable: None,
    created: None,
    modified: None,
    header_size: None,
    data_size: None,
    footer_size: None,
    stream_size: None,
    container_version: None,
    bitrate_mode: None,
  }
}

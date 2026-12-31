///|
// flv_probe.mbt — FLV（Adobe Flash Video v1）：9 字节 `FLV\x01` 头 + 有界 Tag 头跳读（11 字节 Tag 头 + 跳载荷 + 4 字节 PreviousTagSize）。
//   Script Tag（18）：有界解析 AMF0 `onMetaData`（深度 ≤ 8）——文本键值入 tags；数字只在双精度值恰为整数时取 width / height（不做浮点近似）。
//   Video Tag（9）：codec_id 2 flv1 / 3 flashsv / 4 vp6f / 5 vp6a / 6 flashsv2 / 7 h264 / 12 hevc；Enhanced（低 4 位 0xF）按四字符码 hvc1 / av01 / vp09；
//     序列头直接复用 avc.mbt / hevc.mbt / av1.mbt 取精确宽高、位深、色度、色彩。
//   Audio Tag（8）：sound_format 1 adpcm_swf / 2 mp3 / 7 pcm_alaw / 8 pcm_mulaw / 10 aac / 11 speex 等；aac 序列头直接复用 mp4_aac.mbt AudioSpecificConfig。
//   尾部：末 4 字节 PreviousTagSize 回跳核末尾完整 Tag 头（32 位毫秒时间戳），闭合时给精确 duration（timescale 1000）。载荷不扫。

///|
let flv_head_cap : Int64 = 1048576L

///|
let flv_amf_max_depth : Int32 = 8

///|
let flv_seq_cap : Int32 = 65536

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
          facts.vcolor = Some(
            cf_color(
              primaries=Some(a.primaries),
              transfer=Some(a.transfer),
              matrix=Some(a.matrix),
              full_range=a.full_range,
            ),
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
          facts.vbit_depth = Some(a.bit_depth)
          facts.vchroma = cf_chroma(a.chroma)
          facts.vcolor = Some(
            cf_color(
              primaries=Some(a.primaries),
              transfer=Some(a.transfer),
              matrix=Some(a.matrix),
              full_range=a.full_range,
            ),
          )
        }
        None => ()
      }
    } else {
      match hevc_parse_config(cfg) {
        Some(h) => {
          facts.vwidth = h.width
          facts.vheight = h.height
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
      match mp4a_parse_asc(d[2:].to_owned()) {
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
  let facts = FlvFacts::{
    video_codec: None,
    video_id: None,
    vwidth: 0,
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
  let meta = FlvMeta::{ width: 0, height: 0, }
  let mut pos = data_offset
  let mut scanned = 0L
  // 只在头部一段（≤ flv_head_cap）里跳 Tag 头；音视频事实只从首个序列头取
  while pos + 11L <= size && scanned < flv_head_cap {
    let h = riff_read(r, head, pos, 11, budget)
    if h.length() < 11 {
      break
    }
    let ttype = byte_at(h, at=0) & 0xFF
    let dsize = (((byte_at(h, at=1) & 0xFF) << 16) |
    ((byte_at(h, at=2) & 0xFF) << 8) |
    (byte_at(h, at=3) & 0xFF)).to_int64()
    let sid = ((byte_at(h, at=8) & 0xFF) << 16) |
      ((byte_at(h, at=9) & 0xFF) << 8) |
      (byte_at(h, at=10) & 0xFF)
    if sid != 0 || (ttype != 8 && ttype != 9 && ttype != 18) {
      break
    }
    let need = if ttype == 18 {
      probe_clamp(65536, dsize)
    } else if ttype == 9 && facts.vwidth == 0 {
      probe_clamp(flv_seq_cap, dsize)
    } else if ttype == 8 && facts.asr is None {
      probe_clamp(64, dsize)
    } else {
      0
    }
    if need > 0 && pos + 11L + dsize <= size {
      let d = riff_read(r, head, pos + 11L, need, budget)
      if ttype == 18 {
        flv_parse_amf0(d, tags, meta)
      } else if ttype == 9 {
        flv_video_facts(facts, d)
      } else {
        flv_audio_facts(facts, d)
      }
    }
    scanned += 11L + dsize
    pos += 11L + dsize + 4L
  }
  // 尾部：末 4 字节 PreviousTagSize → 末 Tag 起点 → 核 11 字节 Tag 头闭合
  let tail = riff_read(r, head, size - 4L, 4, budget)
  let mut duration = None
  if tail.length() == 4 && size >= 15L {
    let prev = cf_be32(tail, at=0)
    let start = size - 4L - prev
    if prev >= 11L && start >= data_offset {
      let h = riff_read(r, head, start, 11, budget)
      if h.length() == 11 {
        let ttype = byte_at(h, at=0) & 0xFF
        let dsize = (((byte_at(h, at=1) & 0xFF) << 16) |
        ((byte_at(h, at=2) & 0xFF) << 8) |
        (byte_at(h, at=3) & 0xFF)).to_int64()
        if prev == 11L + dsize && (ttype == 8 || ttype == 9 || ttype == 18) {
          let ts = (((byte_at(h, at=4) & 0xFF) << 16) |
          ((byte_at(h, at=5) & 0xFF) << 8) |
          (byte_at(h, at=6) & 0xFF) |
          ((byte_at(h, at=7) & 0xFF) << 24)).to_int64()
          duration = cf_dur(ts, timescale=1000L)
        }
      }
    }
  }
  let tracks : Array[Track] = []
  if facts.video_codec is Some(codec) {
    let width = if facts.vwidth > 0 { facts.vwidth } else { meta.width }
    let height = if facts.vheight > 0 { facts.vheight } else { meta.height }
    tracks.push(
      Video(
        cf_video(
          id=1,
          codec~,
          codec_id=facts.video_id,
          width~,
          height~,
          duration~,
          bit_depth=facts.vbit_depth,
          chroma_subsampling=facts.vchroma,
          color=facts.vcolor,
        ),
      ),
    )
  }
  if facts.audio_codec is Some(codec) {
    tracks.push(
      Audio(
        cf_audio(
          id=2,
          codec~,
          codec_id=facts.audio_id,
          sample_rate=facts.asr,
          channels=facts.ach,
          duration~,
        ),
      ),
    )
  }
  Report::{
    container: Flv,
    file_size: size,
    duration,
    bitrate: None,
    tags,
    tracks,
    chapters: [],
    profile: None,
    is_streamable: None,
    created: None,
    modified: None,
  }
}

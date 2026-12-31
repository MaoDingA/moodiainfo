///|
// asf_rm_probe.mbt — 对象封装两族：
//   ASF：有界读 ASF_Header_Object（≤ 1 MiB，全小端 GUID）：File_Properties（非直播：play_duration − preroll×10000 → timescale 10⁷ 精确时长；
//     max_bitrate）、Stream_Properties（音频：直接复用 wav.mbt WAVEFORMATEX 并补 0x0160..0x0163 → wmav1/wmav2/wmapro/wmalossless；
//     视频：跳 11 字节封装头后按 BITMAPINFOHEADER 取宽高与 fourcc，fourcc 映射复用 avi.mbt 并补 WMV1/2/3/WVC1/WMVA）、
//     Content_Description 与 Extended_Content_Description 的 UTF-16LE 标签入 tags。载荷对象不读。
//   RealMedia：有界走 .RMF / PROP（毫秒时长、码率）/ MDPR（VIDO + RV10..RV40 宽高；.ra\xfd v5 采样率 / 位深 / 声道与 cook / atrac3 / sipr / ac3 / aac / ralf）/
//     CONT（标题 / 作者 / 版权 / 备注），遇 DATA 即停不扫载荷。RV 帧率与 .ra\xfd v4 的位序未经真片核对 → 留空。

///|
let asf_header_cap : Int32 = 1048576

///|
let rm_header_cap : Int32 = 1048576

///|
fn cf_has_guid(b : Bytes, at~ : Int32, g : Array[Int32]) -> Bool {
  if at + 16 > b.length() {
    return false
  }
  for i = 0; i < 16; i = i + 1 {
    if (byte_at(b, at=at + i) & 0xFF) != g[i] {
      return false
    }
  }
  true
}

///|
let asf_guid_header : Array[Int32] = [
  0x30, 0x26, 0xB2, 0x75, 0x8E, 0x66, 0xCF, 0x11, 0xA6, 0xD9, 0x00, 0xAA, 0x00, 0x62,
  0xCE, 0x6C,
]

///|
let asf_guid_file_props : Array[Int32] = [
  0xA1, 0xDC, 0xAB, 0x8C, 0x47, 0xA9, 0xCF, 0x11, 0x8E, 0xE4, 0x00, 0xC0, 0x0C, 0x20,
  0x53, 0x65,
]

///|
let asf_guid_stream_props : Array[Int32] = [
  0x91, 0x07, 0xDC, 0xB7, 0xB7, 0xA9, 0xCF, 0x11, 0x8E, 0xE6, 0x00, 0xC0, 0x0C, 0x20,
  0x53, 0x65,
]

///|
let asf_guid_content_desc : Array[Int32] = [
  0x33, 0x26, 0xB2, 0x75, 0x8E, 0x66, 0xCF, 0x11, 0xA6, 0xD9, 0x00, 0xAA, 0x00, 0x62,
  0xCE, 0x6C,
]

///|
let asf_guid_ext_content_desc : Array[Int32] = [
  0x40, 0xA4, 0xD0, 0xD2, 0x07, 0xE3, 0xD2, 0x11, 0x97, 0xF0, 0x00, 0xA0, 0xC9, 0x5E,
  0xA8, 0x50,
]

///|
/// 流类型 GUID 前缀：音频 f8699e40 / 视频 c0ef19bc（MS ASF 规范 2.3 §4.2.2 Stream Properties Object）
fn asf_stream_is_audio(b : Bytes, at~ : Int32) -> Bool {
  (byte_at(b, at~) & 0xFF) == 0x40 &&
  (byte_at(b, at=at + 1) & 0xFF) == 0x9E &&
  (byte_at(b, at=at + 2) & 0xFF) == 0x69 &&
  (byte_at(b, at=at + 3) & 0xFF) == 0xF8
}

///|
fn asf_stream_is_video(b : Bytes, at~ : Int32) -> Bool {
  (byte_at(b, at~) & 0xFF) == 0xC0 &&
  (byte_at(b, at=at + 1) & 0xFF) == 0xEF &&
  (byte_at(b, at=at + 2) & 0xFF) == 0x19 &&
  (byte_at(b, at=at + 3) & 0xFF) == 0xBC
}

///|
/// UTF-16LE → String（合法代理对合并成码点；孤立高 / 低代理按替换字符 U+FFFD 记、不吞相邻码元；遇奇数长度截尾）
fn cf_utf16le(b : Bytes, at~ : Int32, len~ : Int32) -> String? {
  if len <= 0 || at < 0 || at + len > b.length() {
    return None
  }
  let mut s = ""
  let mut i = at
  let end = at + len
  while i + 2 <= end {
    let u = cf_le16(b, at=i) & 0xFFFF
    i += 2
    if u >= 0xD800 && u <= 0xDBFF {
      // 高代理：下一码元确为低代理（DC00..DFFF）才合成码点并消费它；孤立高代理（后面是别的字符 / 到尾 / 奇数截尾）
      // 按替换字符记，不消费下一码元——它自己按普通字符处理
      if i + 2 <= end {
        let v = cf_le16(b, at=i) & 0xFFFF
        if v >= 0xDC00 && v <= 0xDFFF {
          i += 2
          let cp = 0x10000 + ((u - 0xD800) << 10) + (v - 0xDC00)
          s = s + cp.unsafe_to_char().to_string()
        } else {
          s = s + "\u{FFFD}"
        }
      } else {
        s = s + "\u{FFFD}"
      }
    } else if u >= 0xDC00 && u <= 0xDFFF {
      // 孤立低代理（前面没有高代理）：同样按替换字符记
      s = s + "\u{FFFD}"
    } else if u == 0 {
      // NUL：字符串到此为止（规范不要求 NUL，文件里偶有）
      return if s.length() == 0 { None } else { Some(s) }
    } else {
      s = s + u.unsafe_to_char().to_string()
    }
  }
  if s.length() == 0 {
    None
  } else {
    Some(s)
  }
}

///|
/// WAVEFORMATEX → 自家编码名（复用 wav.mbt 口径；0x0160..0x0163 为 WMA 族）
fn asf_audio_codec(fmt : WavFmt) -> String? {
  match fmt.tag {
    0x0160 => Some("wmav1")
    0x0161 => Some("wmav2")
    0x0162 => Some("wmapro")
    0x0163 => Some("wmalossless")
    _ => wav_codec(fmt, be=false)
  }
}

///|
/// 视频 fourcc（BIH biCompression 或 wmvid 旧式 id）→ 自家编码名
fn asf_video_codec(handler : String, compression : String) -> String? {
  match compression {
    "WMV1" => Some("wmv1")
    "WMV2" => Some("wmv2")
    "WMV3" => Some("wmv3")
    "WVC1" | "WMVA" => Some("vc1")
    _ => avi_video_codec(handler, compression)
  }
}

///|
priv struct AsfFacts {
  mut duration : Duration?
  mut bitrate : Int64?
  tracks : Array[Track]
  mut next_id : Int32
}

///|
async fn asf_make_report(
  r : &Reader,
  head : Bytes,
  size : Int64,
  budget : ProbeBudget,
) -> Report raise ReaderError {
  if head.length() < 24 || !cf_has_guid(head, at=0, asf_guid_header) {
    return cf_empty_report(container=Asf, file_size=size)
  }
  let declared = cf_le32(head, at=16) | (cf_le32(head, at=20) << 32)
  if declared < 24L || declared > asf_header_cap.to_int64() {
    return cf_empty_report(container=Asf, file_size=size)
  }
  let hdr = riff_read(r, head, 0, declared.to_int(), budget)
  if hdr.length() < declared.to_int() {
    return cf_empty_report(container=Asf, file_size=size)
  }
  let facts = AsfFacts::{
    duration: None,
    bitrate: None,
    tracks: [],
    next_id: 1,
  }
  let tags : Array[Tag] = []
  let mut pos = 30L
  while pos + 24L <= declared {
    let obj_size = cf_le32(hdr, at=pos.to_int() + 16) |
      (cf_le32(hdr, at=pos.to_int() + 20) << 32)
    if obj_size < 24L || pos + obj_size > declared {
      break
    }
    let p = pos.to_int()
    if cf_has_guid(hdr, at=p, asf_guid_file_props) && obj_size >= 24L + 80L {
      // File ID 16、File Size 8、Creation 8、Packets 8 → Play Duration @+40、Send @+48、Preroll @+56、Flags @+64、MinPkt @+68、MaxPkt @+72、MaxBitrate @+76
      let play = cf_le32(hdr, at=p + 24 + 40) |
        (cf_le32(hdr, at=p + 24 + 44) << 32)
      let preroll = cf_le32(hdr, at=p + 24 + 56) |
        (cf_le32(hdr, at=p + 24 + 60) << 32)
      let flags = cf_le32(hdr, at=p + 24 + 64) & 0xFFFFFFFFL
      let max_br = cf_le32(hdr, at=p + 24 + 76) & 0xFFFFFFFFL
      // 直播标志（flags bit 1）：无精确时长。preroll 按规范是 u32（毫秒）：读成负数或超 2^32−1 的畸形值不参与时长——
      // 否则 preroll × 10000 可能回绕 Int64 成 0 / 负数，让下面的比较失真、产出伪时长
      let preroll_ok = preroll >= 0L && preroll <= 0xFFFFFFFFL
      if (flags & 0x02L) == 0L && preroll_ok && play >= preroll * 10000L {
        facts.duration = cf_dur(play - preroll * 10000L, timescale=10000000L)
      }
      facts.bitrate = Some(max_br)
    } else if cf_has_guid(hdr, at=p, asf_guid_stream_props) &&
      obj_size >= 24L + 54L {
      // Stream Type 16、EC Type 16、Time Offset 8、Specific Len 4、EC Len 4、Flags 2、Reserved 4 → EC data → specific data
      let spec_len = cf_le32(hdr, at=p + 24 + 40) & 0xFFFFFFFFL
      let ec_len = cf_le32(hdr, at=p + 24 + 44) & 0xFFFFFFFFL
      let spec_at = p + 24 + 54 + ec_len.to_int()
      if spec_len >= 0L && spec_at + spec_len.to_int() <= p + obj_size.to_int() {
        let spec = hdr[spec_at:spec_at + spec_len.to_int()].to_owned()
        if asf_stream_is_audio(hdr, at=p + 24) && spec.length() >= 16 {
          match wav_parse_fmt(spec[0:16].to_owned(), be=false) {
            Some(fmt) =>
              match asf_audio_codec(fmt) {
                Some(codec) => {
                  facts.tracks.push(
                    Audio(
                      cf_audio(
                        id=facts.next_id,
                        codec~,
                        codec_id=Some(fmt.tag.to_string()),
                        sample_rate=cf_i32(fmt.sample_rate),
                        channels=Some(fmt.channels),
                        bit_depth=Some(fmt.bits),
                        duration=facts.duration,
                      ),
                    ),
                  )
                  facts.next_id += 1
                }
                None => ()
              }
            None => ()
          }
        } else if asf_stream_is_video(hdr, at=p + 24) &&
          spec.length() >= 11 + 40 {
          // 11 字节封装头：wWidth @0、wHeight @2；其后 BITMAPINFOHEADER（biSize 4、biWidth 4、biHeight 4、planes 2、bitcount 2、compression 4）
          let w = cf_le16(spec, at=0) & 0xFFFF
          let h = cf_le16(spec, at=2) & 0xFFFF
          let bih = spec[11:].to_owned()
          let biw = (cf_le32(bih, at=4) & 0xFFFFFFFFL).to_int()
          let bihgt = (cf_le32(bih, at=8) & 0xFFFFFFFFL).to_int()
          let bits = cf_le16(bih, at=14) & 0xFFFF
          let compression = cf_fourcc(bih, at=16)
          match asf_video_codec("", compression) {
            Some(codec) => {
              let width = if biw > 0 { biw } else { w }
              let height = if bihgt != 0 { bihgt.abs() } else { h }
              facts.tracks.push(
                Video(
                  cf_video(
                    id=facts.next_id,
                    codec~,
                    codec_id=Some(compression),
                    width~,
                    height~,
                    duration=facts.duration,
                    bit_depth=if bits > 0 { Some(bits) } else { None },
                  ),
                ),
              )
              facts.next_id += 1
            }
            None => ()
          }
        }
      }
    } else if cf_has_guid(hdr, at=p, asf_guid_content_desc) &&
      obj_size >= 24L + 10L {
      let tl = cf_le16(hdr, at=p + 24) & 0xFFFF
      let al = cf_le16(hdr, at=p + 26) & 0xFFFF
      let cl = cf_le16(hdr, at=p + 28) & 0xFFFF
      let dl = cf_le16(hdr, at=p + 30) & 0xFFFF
      let rl = cf_le16(hdr, at=p + 32) & 0xFFFF
      let mut q = p + 34
      let fields = [
        ("title", tl),
        ("author", al),
        ("copyright", cl),
        ("comment", dl),
        ("rating", rl),
      ]
      for (key, len) in fields {
        match cf_utf16le(hdr, at=q, len~) {
          Some(text) => tags.push({ key, value: text, })
          None => ()
        }
        q += len
      }
    } else if cf_has_guid(hdr, at=p, asf_guid_ext_content_desc) &&
      obj_size >= 24L + 2L {
      // 条目数 u16；每条：名长 u16 + UTF-16LE 名、类型 u16、值长 u16、值（字符串类型 0 为 UTF-16LE）
      let count = cf_le16(hdr, at=p + 24) & 0xFFFF
      let mut q = p + 26
      let end = p + obj_size.to_int()
      for _i = 0; _i < count && q + 2 <= end; _i = _i + 1 {
        let nl = cf_le16(hdr, at=q) & 0xFFFF
        q += 2
        if q + nl > end {
          break
        }
        let name = cf_utf16le(hdr, at=q, len=nl)
        q += nl
        if q + 6 > end {
          break
        }
        let dtype = cf_le16(hdr, at=q) & 0xFFFF
        let vl = cf_le16(hdr, at=q + 2) & 0xFFFF
        q += 4
        if dtype == 0 && q + vl <= end {
          match (name, cf_utf16le(hdr, at=q, len=vl)) {
            (Some(k), Some(v)) => tags.push({ key: k, value: v, })
            _ => ()
          }
        }
        q += vl
      }
    }
    pos += obj_size
  }
  // 轨时长与容器时长同口径（File Properties 给的是整文件播放时长）
  Report::{
    container: Asf,
    file_size: size,
    duration: facts.duration,
    bitrate: facts.bitrate,
    tags,
    tracks: facts.tracks,
    chapters: [],
    profile: None,
    is_streamable: None,
    created: None,
    modified: None,
  }
}

// ---------- RealMedia ----------

///|
fn rm_codec_video(tag : String) -> String? {
  match tag {
    "RV10" => Some("rv10")
    "RV20" => Some("rv20")
    "RV30" => Some("rv30")
    "RV40" => Some("rv40")
    _ => avi_video_codec("", tag)
  }
}

///|
fn rm_codec_audio(tag : String) -> String? {
  match tag {
    "cook" => Some("cook")
    "atrc" => Some("atrac3")
    "sipr" => Some("sipr")
    "dnet" => Some("ac3")
    "raac" | "racp" => Some("aac")
    "ralf" => Some("ralf")
    "lpcJ" => Some("cook")
    _ => None
  }
}

///|
priv struct RmFacts {
  mut duration : Duration?
  mut bitrate : Int64?
  tracks : Array[Track]
}

///|
/// MDPR 里的 .ra\xfd（v5）→ 音频轨；码率取 MDPR 的 avg_bitrate（@16）
fn rm_push_audio(
  facts : RmFacts,
  id : Int32,
  ts : Bytes,
  avg_br : Int64,
) -> Unit {
  // .ra\xfd：魔数 4、version u16 BE @4；v5：flavor u16 @6、coded_framesize u32 @8、sub_packet_size u16 @12、sub_packet_h u16 @14、
  // coded_framesize u32 @16、audio_framesize u16 @20、audiodata u16 @22、fourcc u32 @24、bit_depth u16 @28、sample_rate u16 @30、channels u16 @32
  if ts.length() < 34 || !has_bytes(ts, at=0, b".ra\xfd") {
    return
  }
  let version = cf_be16(ts, at=4) & 0xFFFF
  if version != 5 {
    return
  }
  let tag = ts[24:28].to_owned()
  let fourcc = cf_fourcc(tag, at=0)
  match rm_codec_audio(fourcc) {
    Some(codec) => {
      let bits = cf_be16(ts, at=28) & 0xFFFF
      let rate = cf_be16(ts, at=30) & 0xFFFF
      let chans = cf_be16(ts, at=32) & 0xFFFF
      facts.tracks.push(
        Audio(
          cf_audio(
            id~,
            codec~,
            codec_id=Some(fourcc),
            sample_rate=if rate > 0 { Some(rate) } else { None },
            channels=if chans > 0 { Some(chans) } else { None },
            bit_depth=if bits > 0 { Some(bits) } else { None },
            duration=facts.duration,
            bitrate=if avg_br > 0L { Some(avg_br) } else { None },
          ),
        ),
      )
    }
    None => ()
  }
}

///|
/// MDPR 里的 VIDO → 视频轨：魔数 4、version u32 @4、width u16 @8、height u16 @10、16 字节其它、fourcc @28
fn rm_push_video(
  facts : RmFacts,
  id : Int32,
  ts : Bytes,
  avg_br : Int64,
) -> Unit {
  if ts.length() < 32 || !has_bytes(ts, at=0, b"VIDO") {
    return
  }
  let width = cf_be16(ts, at=8) & 0xFFFF
  let height = cf_be16(ts, at=10) & 0xFFFF
  let fourcc = cf_fourcc(ts, at=28)
  match rm_codec_video(fourcc) {
    Some(codec) =>
      facts.tracks.push(
        Video(
          cf_video(
            id~,
            codec~,
            codec_id=Some(fourcc),
            width~,
            height~,
            duration=facts.duration,
            bitrate=if avg_br > 0L { Some(avg_br) } else { None },
          ),
        ),
      )
    None => ()
  }
}

///|
async fn rm_make_report(
  r : &Reader,
  head : Bytes,
  size : Int64,
  budget : ProbeBudget,
) -> Report raise ReaderError {
  if head.length() < 18 || !has_bytes(head, at=0, b".RMF") {
    return cf_empty_report(container=RealMedia, file_size=size)
  }
  let facts = RmFacts::{ duration: None, bitrate: None, tracks: [], }
  let tags : Array[Tag] = []
  let mut pos = 0L
  let mut chunks = 0
  while pos + 8L <= size && chunks < 64 {
    let h = riff_read(r, head, pos, 18, budget)
    if h.length() < 8 {
      break
    }
    let chunk_size = cf_be32(h, at=4)
    if chunk_size < 8L ||
      pos + chunk_size > size ||
      chunk_size > rm_header_cap.to_int64() {
      break
    }
    let body = riff_read(r, head, pos, chunk_size.to_int(), budget)
    if body.length() < chunk_size.to_int() {
      break
    }
    if has_bytes(body, at=0, b"DATA") {
      break
    }
    if has_bytes(body, at=0, b"PROP") && body.length() >= 50 {
      // max_bitrate u32 @10、avg u32 @14 …、duration u32 @30（毫秒）、preroll u32 @34
      facts.bitrate = Some(cf_be32(body, at=10) & 0xFFFFFFFFL)
      let ms = cf_be32(body, at=30) & 0xFFFFFFFFL
      facts.duration = cf_dur(ms, timescale=1000L)
    } else if has_bytes(body, at=0, b"MDPR") && body.length() >= 46 {
      let id = cf_be16(body, at=10) & 0xFFFF
      // @40 stream_name_size、名、mime_type_size 1、mime、type_specific_size u32、数据
      let name_len = (byte_at(body, at=40) & 0xFF).to_int64()
      let mut q = 41L + name_len
      if q >= body.length().to_int64() {
        pos += chunk_size
        chunks += 1
        continue
      }
      let mime_len = (byte_at(body, at=q.to_int()) & 0xFF).to_int64()
      q += 1
      let mime_at = q.to_int()
      q += mime_len
      let mime = if q <= body.length().to_int64() {
        cf_text(body, at=mime_at, len=mime_len.to_int())
      } else {
        None
      }
      if q + 4 > body.length().to_int64() {
        pos += chunk_size
        chunks += 1
        continue
      }
      let ts_len = cf_be32(body, at=q.to_int())
      q += 4
      let ts_at = q.to_int()
      let ts = if ts_len >= 0L && ts_at + ts_len.to_int() <= body.length() {
        body[ts_at:ts_at + ts_len.to_int()].to_owned()
      } else {
        b""
      }
      let avg_br = cf_be32(body, at=16) & 0xFFFFFFFFL
      match mime {
        Some("video/x-pn-realvideo") => rm_push_video(facts, id, ts, avg_br)
        Some("audio/x-pn-realaudio") => rm_push_audio(facts, id, ts, avg_br)
        _ => ()
      }
    } else if has_bytes(body, at=0, b"CONT") && body.length() >= 18 {
      let tl = cf_be16(body, at=10) & 0xFFFF
      let al = cf_be16(body, at=12) & 0xFFFF
      let cl = cf_be16(body, at=14) & 0xFFFF
      let dl = cf_be16(body, at=16) & 0xFFFF
      let mut q = 18
      let fields = [
        ("title", tl),
        ("author", al),
        ("copyright", cl),
        ("comment", dl),
      ]
      for (key, len) in fields {
        match cf_text(body, at=q, len~) {
          Some(text) => tags.push({ key, value: text, })
          None => ()
        }
        q += len
      }
    }
    pos += chunk_size
    chunks += 1
  }
  Report::{
    container: RealMedia,
    file_size: size,
    duration: facts.duration,
    bitrate: facts.bitrate,
    tags,
    tracks: facts.tracks,
    chapters: [],
    profile: None,
    is_streamable: None,
    created: None,
    modified: None,
  }
}

///|
// webp_probe.mbt — WebP（RIFF 表单 WEBP）：按 RIFF 块边界有界遍历（只读块头与 VP8X / VP8 / VP8L / ANMF 的固定头，帧体跳过）。
//   VP8X 画布：24 位 (w−1, h−1) → webp / VP8X；动画标志置位时累加 ANMF 帧时长（24 位毫秒），全部块闭合才给精确时长与帧率。
//   单帧 VP8 ：核同步码 9D 01 2A 取 14 位宽高 → vp8；单帧 VP8L：核 0x2F 签名取 14 位 (w−1, h−1) → webp。
// 任一块截断 / 越界：已证事实保留、时长留空；绝不猜。

///|
let webp_max_frames : Int32 = 4096

///|
priv struct WebpFacts {
  mut canvas_w : Int32
  mut canvas_h : Int32
  mut animated : Bool
  mut closed : Bool
  mut frames : Int32
  mut total_ms : Int64
  mut single : VideoTrack?
}

///|
/// RIFF 根声明末端：8 + 根体长（与文件长取小）
fn webp_root_end(head : Bytes, size : Int64) -> Int64 {
  if head.length() < 12 {
    return size
  }
  let riff_size = cf_le32(head, at=4)
  let end = riff_size + 8L
  if end < 12L || end > size {
    size
  } else {
    end
  }
}

///|
async fn webp_make_report(
  r : &Reader,
  head : Bytes,
  size : Int64,
  budget : ProbeBudget,
) -> Report raise ReaderError {
  let root_end = webp_root_end(head, size)
  let facts = WebpFacts::{
    canvas_w: 0,
    canvas_h: 0,
    animated: false,
    closed: true,
    frames: 0,
    total_ms: 0L,
    single: None,
  }
  let mut pos = 12L
  while pos + 8L <= root_end {
    let hdr = riff_read(r, head, pos, 8, budget)
    if hdr.length() < 8 {
      facts.closed = false
      break
    }
    let id = cf_fourcc(hdr, at=0)
    let body = cf_le32(hdr, at=4)
    let body_at = pos + 8L
    // 数据末端必须在根内；奇数长度的填充字节在文件末尾允许缺席（不少写手不补最后一字节）
    let data_end = body_at + body
    if body < 0L || data_end > root_end || data_end <= pos {
      facts.closed = false
      break
    }
    let mut next = data_end + (body & 1L)
    if next > root_end {
      next = data_end
    }
    match id {
      "VP8X" => {
        let b = riff_read(r, head, body_at, probe_clamp(10, body), budget)
        if b.length() >= 10 {
          let flags = byte_at(b, at=0) & 0xFF
          facts.animated = (flags & 0x02) != 0
          facts.canvas_w = cf_le24(b, at=4) + 1
          facts.canvas_h = cf_le24(b, at=7) + 1
        }
      }
      "VP8 " =>
        if facts.single is None {
          let b = riff_read(r, head, body_at, probe_clamp(10, body), budget)
          if b.length() >= 10 &&
            (byte_at(b, at=3) & 0xFF) == 0x9D &&
            (byte_at(b, at=4) & 0xFF) == 0x01 &&
            (byte_at(b, at=5) & 0xFF) == 0x2A {
            facts.single = Some(
              cf_video(
                id=1,
                codec="vp8",
                codec_id=Some("VP8 "),
                width=cf_le16(b, at=6) & 0x3FFF,
                height=cf_le16(b, at=8) & 0x3FFF,
              ),
            )
          }
        }
      "VP8L" =>
        if facts.single is None {
          let b = riff_read(r, head, body_at, probe_clamp(5, body), budget)
          if b.length() >= 5 && (byte_at(b, at=0) & 0xFF) == 0x2F {
            let bits = cf_le32(b, at=1)
            facts.single = Some(
              cf_video(
                id=1,
                codec="webp",
                codec_id=Some("VP8L"),
                width=(bits & 0x3FFFL).to_int() + 1,
                height=((bits >> 14) & 0x3FFFL).to_int() + 1,
              ),
            )
          }
        }
      "ANMF" => {
        // 帧头 16 字节：x(3) y(3) w−1(3) h−1(3) 时长−1(3, 毫秒) 保留(1) 标志(1)
        if facts.frames >= webp_max_frames {
          facts.closed = false
          break
        }
        let b = riff_read(r, head, body_at, probe_clamp(16, body), budget)
        if b.length() < 16 {
          facts.closed = false
          break
        }
        facts.frames += 1
        facts.total_ms += (cf_le24(b, at=12) + 1).to_int64()
      }
      _ => ()
    }
    pos = next
  }
  let tracks : Array[Track] = if facts.animated &&
    facts.canvas_w > 0 &&
    facts.canvas_h > 0 {
    // VP8X 画布是动画的总尺寸；帧级尺寸不等于画布时以画布为准
    let duration = if facts.closed && facts.frames > 0 && facts.total_ms > 0L {
      cf_dur(facts.total_ms, timescale=1000L)
    } else {
      None
    }
    let rate = if facts.closed && facts.frames > 0 && facts.total_ms > 0L {
      cf_rate(facts.frames.to_int64() * 1000L, den=facts.total_ms)
    } else {
      None
    }
    [
      Video(
        cf_video(
          id=1,
          codec="webp",
          codec_id=Some("VP8X"),
          width=facts.canvas_w,
          height=facts.canvas_h,
          frame_rate=rate,
          duration~,
        ),
      ),
    ]
  } else if facts.single is Some(vt) {
    if facts.canvas_w > 0 && facts.canvas_h > 0 {
      [Video({ ..vt, width: facts.canvas_w, height: facts.canvas_h, })]
    } else {
      [Video(vt)]
    }
  } else {
    []
  }
  let duration = if tracks.length() > 0 {
    match tracks[0] {
      Video(v) => v.duration
      _ => None
    }
  } else {
    None
  }
  Report::{
    container: Riff("WEBP"),
    file_size: size,
    duration,
    bitrate: None,
    tags: [],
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

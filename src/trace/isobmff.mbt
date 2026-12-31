///|
/// ISO BMFF（MP4 / MOV）结构追踪：按 `size + fourcc` 线性扫描，容器盒下钻，叶盒抽关键头字段。
/// 只读结构不解码；每步 `offset + size` 受检，声明超出父边界 / 可用数据时裁短并标 `truncated`。

///|
fn tr_be32(data : Bytes, at : Int32) -> Int64 {
  (data[at].to_int64() << 24) |
  (data[at + 1].to_int64() << 16) |
  (data[at + 2].to_int64() << 8) |
  data[at + 3].to_int64()
}

///|
fn tr_be64(data : Bytes, at : Int32) -> Int64 {
  (tr_be32(data, at) << 32) | (tr_be32(data, at + 4) & 0xFFFFFFFFL)
}

///|
fn tr_be16(data : Bytes, at : Int32) -> Int64 {
  (data[at].to_int64() << 8) | data[at + 1].to_int64()
}

///|
fn tr_ascii4(data : Bytes, at : Int32) -> String {
  let sb = StringBuilder()
  for i in 0..<4 {
    let b = data[at + i]
    if b >= 0x20 && b <= 0x7E {
      sb.write_char(b.to_char())
    } else {
      // 非可打印（如 Apple ilst 键的 0xA9）：按字节十六进制写，不用问号糊
      sb.write_string("\\x\{b.to_hex().to_upper()}")
    }
  }
  sb.to_string()
}

///|
fn tr_isobmff_top(
  data : Bytes,
  state : TrState,
  out : Array[TraceNode],
) -> Unit {
  tr_isobmff_range(data, state, out, 0L, state.available, 0, "")
}

///|
/// 容器盒：子元素紧跟在头（及 FullBox 固定字段）之后。
fn tr_isobmff_is_container(fourcc : String, parent : String) -> Bool {
  if parent == "ilst" {
    // ilst 的直接子项是 4 字节键名（如 Apple 的 ©nam），其内是 data 子盒
    return true
  }
  if parent == "stsd" {
    // 采样描述条目：视觉 / 音频条目有固定头，之后是子盒（avcC / colr / esds …）
    return tr_is_visual_entry(fourcc) || tr_is_audio_entry(fourcc)
  }
  match fourcc {
    "moov"
    | "trak"
    | "mdia"
    | "minf"
    | "stbl"
    | "udta"
    | "edts"
    | "dinf"
    | "mvex"
    | "moof"
    | "traf"
    | "mfra"
    | "meta"
    | "iprp"
    | "ipco"
    | "sinf"
    | "schi"
    | "ilst"
    | "tref"
    | "stsd"
    | "dref" => true
    _ => false
  }
}

///|
/// 容器头之外、子元素之前的固定字节数（FullBox 的 version/flags 与计数）。
fn tr_isobmff_container_extra(fourcc : String, parent : String) -> Int64 {
  if parent == "stsd" {
    if tr_is_visual_entry(fourcc) {
      78L
    } else if tr_is_audio_entry(fourcc) {
      28L
    } else {
      0L
    }
  } else {
    match fourcc {
      "meta" => 4L
      "stsd" | "dref" => 8L
      _ => 0L
    }
  }
}

///|
/// 视觉采样条目（VisualSampleEntry：8 盒头 + 78 字节固定头 + 子盒）。
fn tr_is_visual_entry(fourcc : String) -> Bool {
  match fourcc {
    "avc1"
    | "avc2"
    | "avc3"
    | "avc4"
    | "hev1"
    | "hvc1"
    | "dov1"
    | "av01"
    | "vp08"
    | "vp09"
    | "mp4v"
    | "s263"
    | "jpeg"
    | "png"
    | "mjpa"
    | "mjpb"
    | "dvc "
    | "dvcp"
    | "dvpp"
    | "apcn"
    | "apch"
    | "apcs"
    | "ap4x"
    | "ap4h"
    | "icod" => true
    _ => false
  }
}

///|
/// 音频采样条目（AudioSampleEntry：8 盒头 + 28 字节固定头 + 子盒）。
fn tr_is_audio_entry(fourcc : String) -> Bool {
  match fourcc {
    "mp4a"
    | "ac-3"
    | "ec-3"
    | "alac"
    | "Opus"
    | "flac"
    | "fLaC"
    | "lpcm"
    | "sowt"
    | "twos"
    | "raw "
    | "in24"
    | "in32"
    | "ima4"
    | "ulaw"
    | "alaw"
    | "samr"
    | "enca"
    | "encv" => true
    _ => false
  }
}

///|
fn tr_isobmff_range(
  data : Bytes,
  state : TrState,
  out : Array[TraceNode],
  start : Int64,
  end : Int64,
  depth : Int32,
  parent : String,
) -> Unit {
  let mut pos = start
  while pos < end {
    if end - pos < 8L {
      // 剩余不足一个盒头：如实记截断，不猜
      state.stop_reason = Some("truncated_input")
      return
    }
    if !state.can_add() {
      return
    }
    let off = pos.to_int()
    let declared = tr_be32(data, off)
    let fourcc = tr_ascii4(data, off + 4)
    let mut header = 8L
    let mut size = declared
    let mut size_known = true
    if declared == 1L {
      // largesize：真实大小在接下来 8 字节
      if end - pos < 16L {
        state.stop_reason = Some("truncated_input")
        return
      }
      size = tr_be64(data, off + 8)
      header = 16L
      if size < header {
        state.invalid = true
        return
      }
    } else if declared == 0L {
      // 到父边界（顶层即到输入末尾）
      size = end - pos
      size_known = false
    }
    let (elem_end, truncated) = match
      tr_element_end(pos, size, header.to_int(), end) {
      Ok(pair) => pair
      Err(_) => {
        state.invalid = true
        return
      }
    }
    let node : TraceNode = {
      kind: "box",
      name: fourcc,
      offset: pos,
      size: elem_end - pos,
      header_size: header.to_int(),
      size_known,
      truncated,
      fields: [],
      children: [],
    }
    state.add()
    tr_isobmff_fields(
      data,
      node,
      pos.to_int() + header.to_int(),
      elem_end.to_int(),
    )
    if tr_isobmff_is_container(fourcc, parent) &&
      depth + 1 > state.limits.max_depth {
      // 再下钻就超深度：只剪这一枝，兄弟照常，整体标 truncated
      state.stop_reason = Some("max_depth")
    } else if tr_isobmff_is_container(fourcc, parent) {
      let extra = tr_isobmff_container_extra(fourcc, parent)
      let child_start = match tr_add(pos + header, extra) {
        Some(v) => v
        None => {
          state.invalid = true
          out.push(node)
          return
        }
      }
      if child_start <= elem_end {
        tr_isobmff_range(
          data,
          state,
          node.children,
          child_start,
          elem_end,
          depth + 1,
          fourcc,
        )
      } else {
        // 固定字段都放不下：没有子元素，也不猜
        node.fields.push({ key: "children", value: "none", })
      }
    }
    out.push(node)
    if state.stop_now {
      return
    }
    pos = elem_end
  }
}

///|
/// 关键头字段：按 fourcc 读原值；放不下就少给，不补默认。
fn tr_isobmff_fields(
  data : Bytes,
  node : TraceNode,
  body : Int32,
  body_end : Int32,
) -> Unit {
  let have = body_end - body
  let fourcc = node.name
  match fourcc {
    "ftyp" | "styp" =>
      if have >= 8 {
        node.fields.push({ key: "major_brand", value: tr_ascii4(data, body), })
        node.fields.push({
          key: "minor_version",
          value: tr_be32(data, body + 4).to_string(),
        })
        let brands = StringBuilder()
        let mut p = body + 8
        while p + 4 <= body_end {
          if !(brands.to_string() is "") {
            brands.write_char(',')
          }
          brands.write_string(tr_ascii4(data, p))
          p += 4
        }
        node.fields.push({
          key: "compatible_brands",
          value: brands.to_string(),
        })
      }
    "mvhd" | "tkhd" | "mdhd" =>
      if have >= 4 {
        let version = data[body].to_int()
        node.fields.push({ key: "version", value: version.to_string(), })
        let flags = tr_be32(data, body) & 0xFFFFFFL
        node.fields.push({ key: "flags", value: flags.to_string(), })
        match fourcc {
          "mvhd" =>
            if version == 1 && have >= 32 {
              node.fields.push({
                key: "timescale",
                value: tr_be32(data, body + 20).to_string(),
              })
              node.fields.push({
                key: "duration",
                value: tr_be64(data, body + 24).to_string(),
              })
            } else if version == 0 && have >= 20 {
              node.fields.push({
                key: "timescale",
                value: tr_be32(data, body + 12).to_string(),
              })
              node.fields.push({
                key: "duration",
                value: tr_be32(data, body + 16).to_string(),
              })
            }
          "tkhd" => {
            node.fields.push({
              key: "enabled",
              value: if (flags & 1L) == 1L {
                "true"
              } else {
                "false"
              },
            })
            if version == 1 && have >= 24 {
              node.fields.push({
                key: "track_id",
                value: tr_be32(data, body + 20).to_string(),
              })
            } else if version == 0 && have >= 16 {
              node.fields.push({
                key: "track_id",
                value: tr_be32(data, body + 12).to_string(),
              })
            }
            if have >= 8 {
              // 末尾 8 字节是 16.16 定点的宽 / 高
              node.fields.push({
                key: "width",
                value: tr_fixed_16_16(tr_be32(data, body_end - 8)),
              })
              node.fields.push({
                key: "height",
                value: tr_fixed_16_16(tr_be32(data, body_end - 4)),
              })
            }
          }
          "mdhd" =>
            if version == 1 && have >= 32 {
              node.fields.push({
                key: "timescale",
                value: tr_be32(data, body + 20).to_string(),
              })
              node.fields.push({
                key: "duration",
                value: tr_be64(data, body + 24).to_string(),
              })
            } else if version == 0 && have >= 20 {
              node.fields.push({
                key: "timescale",
                value: tr_be32(data, body + 12).to_string(),
              })
              node.fields.push({
                key: "duration",
                value: tr_be32(data, body + 16).to_string(),
              })
            }
          _ => ()
        }
      }
    "hdlr" =>
      if have >= 12 {
        // version/flags(4) + pre_defined(4) + handler_type(4)
        node.fields.push({
          key: "handler_type",
          value: tr_ascii4(data, body + 8),
        })
      }
    "stsd" | "stts" | "stsc" | "stco" | "co64" | "ctts" | "elst" | "trun" => {
      if have >= 8 {
        node.fields.push({
          key: "entry_count",
          value: tr_be32(data, body + 4).to_string(),
        })
      }
      if fourcc == "stsd" && have >= 16 {
        // 首个条目的类型（条目本身不作为容器：其内部布局随条目类型变化，首版不下钻）
        node.fields.push({
          key: "first_entry_type",
          value: tr_ascii4(data, body + 12),
        })
      }
    }
    "stsz" =>
      if have >= 12 {
        node.fields.push({
          key: "sample_size",
          value: tr_be32(data, body + 4).to_string(),
        })
        node.fields.push({
          key: "sample_count",
          value: tr_be32(data, body + 8).to_string(),
        })
      }
    "dref" =>
      if have >= 8 {
        node.fields.push({
          key: "entry_count",
          value: tr_be32(data, body + 4).to_string(),
        })
      }
    "colr" =>
      if have >= 4 {
        let ctype = tr_ascii4(data, body)
        node.fields.push({ key: "colour_type", value: ctype, })
        if have >= 10 && (ctype == "nclc" || ctype == "nclx") {
          node.fields.push({
            key: "primaries",
            value: tr_be16(data, body + 4).to_string(),
          })
          node.fields.push({
            key: "transfer",
            value: tr_be16(data, body + 6).to_string(),
          })
          node.fields.push({
            key: "matrix",
            value: tr_be16(data, body + 8).to_string(),
          })
          if ctype == "nclx" && have >= 11 {
            let fr = (data[body + 10].to_int() & 0x80) != 0
            node.fields.push({
              key: "full_range",
              value: if fr {
                "true"
              } else {
                "false"
              },
            })
          }
        }
      }
    "tref" => ()
    "mfhd" | "tfhd" | "trex" =>
      if have >= 8 {
        let key = if fourcc == "mfhd" { "sequence_number" } else { "track_id" }
        node.fields.push({ key, value: tr_be32(data, body + 4).to_string(), })
      }
    "tmcd" => {
      // QuickTime 时间码介质盒：只给根包已实证的 4 个字段——+12 时间码标志位（4 字节，bit0 = 丢帧）、+16 TimeScale、
      // +20 FrameDuration；+24 起的尾部布局随写入器不同（真样本为 00 19 00 00），不读、不猜
      if have >= 16 {
        let flags = tr_be32(data, body + 12)
        node.fields.push({ key: "flags", value: flags.to_string(), })
        node.fields.push({
          key: "drop_frame",
          value: if (flags & 1L) == 1L {
            "true"
          } else {
            "false"
          },
        })
      }
      if have >= 20 {
        node.fields.push({
          key: "timescale",
          value: tr_be32(data, body + 16).to_string(),
        })
      }
      if have >= 24 {
        node.fields.push({
          key: "frame_duration",
          value: tr_be32(data, body + 20).to_string(),
        })
      }
    }
    _ => ()
  }
}

///|
/// 16.16 定点数文本：整数部分 + 六位小数（整数运算，不经浮点）。
fn tr_fixed_16_16(v : Int64) -> String {
  let neg = v < 0L
  let mag = if neg { -v } else { v }
  let int_part = mag >> 16
  let frac = ((mag & 0xFFFFL) * 1000000L) >> 16
  let mut fs = frac.to_string()
  while fs.length() < 6 {
    fs = "0" + fs
  }
  "\{if neg { "-" } else { "" }}\{int_part}.\{fs}"
}

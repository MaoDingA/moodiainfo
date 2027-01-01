///|
// id3v2.mbt — ID3v2.2 / v2.3 / v2.4 只读解析（布局按 libavformat/id3v2.c，release/9.0）：
//   头 10 字节："ID3" + major(1) + revision(1) + flags(1) + size（4 字节 syncsafe；任一字节 > 0x7F 非法）。
//   flags：0x80 全局反同步（体先解回：FF 00 → FF）；0x40 扩展头（v2.3 / v2.4：长度 4 字节，v2.4 为 syncsafe 且含自身 → 跳过；
//          v2.2 的 0x40 是压缩，不支持 → 整块不认）；0x20 实验（忽略）。
//   帧：v2.2 = 3 字节 ID + 3 字节大端 size；v2.3 = 4 字节 ID + 4 字节大端 size + 2 字节 flags；
//       v2.4 = 4 字节 ID + 4 字节 syncsafe size + 2 字节 flags。
//   帧 flags（第二个字节）：v2.4 bit0 数据长度指示（跳 4 字节）、bit1 帧级反同步、bit2 加密、bit3 压缩；
//       v2.3 bit7 压缩、bit6 加密、bit5 分组。加密 / 压缩 / 分组 → 跳过不读体。
//   文本帧（T***，TXXX 除外）：编码字节 0 = ISO-8859-1、1 = UTF-16 带 BOM、2 = UTF-16 大端、3 = UTF-8；
//       v2.4 多值以编码对应的 NUL（1 或 2 字节）分隔 → 拆成同键多条。
//   TXXX：编码 + 描述（NUL 结尾）+ 值 → 键 `TXXX:<描述>`；COMM（v2.2 为 COM）/ USLT（v2.2 为 ULT）：编码 + 语言 3 字节 + 描述 + 文本
//       → 键 `COMM:<lang>:<描述>`（描述空则 `COMM:<lang>`）。其它帧（APIC 等）不读体，计入 skipped。
//   ID 全零 = 填充区 → 正常停止。

///|
fn tg_syncsafe(data : Bytes, at~ : Int32) -> Int64? {
  let mut v = 0L
  for i in 0..<4 {
    let b = data[at + i]
    if b > 0x7F {
      return None
    }
    v = (v << 7) | b.to_int64()
  }
  Some(v)
}

///|
fn tg_be32(data : Bytes, at~ : Int32) -> Int64 {
  (data[at].to_int64() << 24) |
  (data[at + 1].to_int64() << 16) |
  (data[at + 2].to_int64() << 8) |
  data[at + 3].to_int64()
}

///|
fn tg_be24(data : Bytes, at~ : Int32) -> Int64 {
  (data[at].to_int64() << 16) |
  (data[at + 1].to_int64() << 8) |
  data[at + 2].to_int64()
}

///|
/// 反同步解回：FF 00 → FF（长度严格减少或不变，必终止）
fn tg_deunsync(data : Bytes) -> Bytes {
  let out : Array[Byte] = []
  let n = data.length()
  let mut i = 0
  while i < n {
    let b = data[i]
    out.push(b)
    if b == 0xFF && i + 1 < n && data[i + 1] == 0 {
      i += 2
    } else {
      i += 1
    }
  }
  Bytes::from_array(out)
}

///|
/// 文本编码字节 → 终止符宽度（1 或 2）；非法编码字节 → None
fn tg_encoding_unit(enc : Int32) -> Int32? {
  match enc {
    0 | 3 => Some(1)
    1 | 2 => Some(2)
    _ => None
  }
}

///|
/// 按编码解码一段文本（到 `stop`）；非法编码 / 坏 BOM / 非法 UTF-8 → None
fn tg_decode(data : Bytes, at~ : Int32, stop~ : Int32, enc~ : Int32) -> String? {
  match enc {
    0 => Some(tg_latin1(data, at~, stop~))
    1 => tg_utf16_bom(data, at~, stop~)
    2 => Some(tg_utf16(data, at~, stop~, be=true))
    3 => tg_utf8(data, at~, stop~)
    _ => None
  }
}

///|
/// 读一个 NUL 结尾的字段：返回 (文本, 下一个位置)；解码失败 → None
fn tg_decode_field(
  data : Bytes,
  at~ : Int32,
  stop~ : Int32,
  enc~ : Int32,
) -> (String, Int32)? {
  let unit = match tg_encoding_unit(enc) {
    Some(u) => u
    None => return None
  }
  let term = tg_find_terminator(data, at~, stop~, unit~)
  match tg_decode(data, at~, stop=term, enc~) {
    Some(text) => {
      let next = if term < stop { term + unit } else { stop }
      Some((text, next))
    }
    None => None
  }
}

///|
/// 解析一个 ID3v2 标签：`tag` 从 "ID3" 起整个标签（含 10 字节头；调用方按头里 syncsafe 大小读满）。
/// 版本不是 2 / 3 / 4、size 非法、v2.2 带压缩标志 → None；传入字节少于头声明的大小时仍解析，并标 `truncated_input`。
pub fn parse_id3v2(tag : Bytes) -> TagBlock? {
  if tag.length() < 10 || !tg_has(tag, at=0, b"ID3") {
    return None
  }
  let major = tag[3].to_int()
  let flags = tag[5].to_int64()
  let size = match tg_syncsafe(tag, at=6) {
    Some(s) => s
    None => return None
  }
  if size <= 0L || size > tg_id3v2_max_bytes {
    return None
  }
  match major {
    2 | 3 | 4 => ()
    _ => return None
  }
  if major == 2 && (flags & 0x40L) != 0L {
    // v2.2 的压缩标志：不支持，整块不认
    return None
  }
  let declared_total = 10L + size
  let total = if declared_total > tag.length().to_int64() {
    tag.length().to_int64()
  } else {
    declared_total
  }
  let kind = match major {
    2 => "id3v2.2"
    3 => "id3v2.3"
    _ => "id3v2.4"
  }
  let b = tg_block(kind~, offset=0L, size=total, version=major, flags~)
  if total < declared_total {
    tg_stop(b, "truncated_input")
  }
  // 体：先裁到声明大小，再按全局反同步解回
  let body = tag[10:total.to_int()].to_owned()
  let body = if (flags & 0x80L) != 0L { tg_deunsync(body) } else { body }
  let mut p = 0
  // 扩展头（v2.3 / v2.4）
  if major >= 3 && (flags & 0x40L) != 0L {
    if body.length() < 4 {
      tg_stop(b, "invalid")
      return Some(tg_finish(b))
    }
    let extlen = if major == 4 {
      match tg_syncsafe(body, at=0) {
        Some(v) => v - 4L
        None => {
          tg_stop(b, "invalid")
          return Some(tg_finish(b))
        }
      }
    } else {
      tg_be32(body, at=0)
    }
    if extlen < 0L || 4L + extlen > body.length().to_int64() {
      tg_stop(b, "invalid")
      return Some(tg_finish(b))
    }
    p = (4L + extlen).to_int()
  }
  let head_len = if major == 2 { 6 } else { 10 }
  let id_len = if major == 2 { 3 } else { 4 }
  let mut frames = 0
  let n = body.length()
  while frames < tg_id3v2_max_frames && p + head_len <= n {
    let id = tg_ascii(body, at=p, len=id_len)
    let zero = body[p] == 0
    // 帧 flags 两个字节：第一字节在前
    let fflags = if major == 2 {
      0
    } else {
      (body[p + 8].to_int() << 8) | body[p + 9].to_int()
    }
    let flen = if major == 2 {
      tg_be24(body, at=p + 3)
    } else if major == 3 {
      tg_be32(body, at=p + 4)
    } else {
      match tg_syncsafe(body, at=p + 4) {
        Some(v) => v
        None => {
          tg_stop(b, "invalid")
          break
        }
      }
    }
    if zero {
      // 填充区：正常停止
      break
    }
    if flen <= 0L || flen > 0x10000000L {
      tg_stop(b, "invalid")
      break
    }
    let body_at = p + head_len
    let body_end_i = body_at.to_int64() + flen
    if body_end_i > n.to_int64() {
      tg_stop(b, "truncated_input")
      break
    }
    let body_end = body_end_i.to_int()
    frames += 1
    // 帧级处理
    let fdata = body[body_at:body_end].to_owned()
    let skip = if major == 3 {
      (fflags & 0xE0) != 0
    } else if major == 4 {
      (fflags & 0x0C) != 0
    } else {
      false
    }
    if skip {
      b.skipped += 1
    } else if major == 4 && (fflags & 0x02) != 0 {
      tg_id3v2_frame(
        b,
        id,
        tg_deunsync(fdata),
        major,
        major == 4 && (fflags & 0x01) != 0,
      )
    } else {
      tg_id3v2_frame(b, id, fdata, major, major == 4 && (fflags & 0x01) != 0)
    }
    p = body_end
  }
  if frames >= tg_id3v2_max_frames && p + head_len <= n {
    tg_stop(b, "limit")
  }
  Some(tg_finish(b))
}

///|
/// 纯 ASCII（只保留 0x20..0x7E，其它当 `?`）
fn tg_ascii(data : Bytes, at~ : Int32, len~ : Int32) -> String {
  let sb = StringBuilder()
  for i in 0..<len {
    let c = data[at + i]
    if c >= 0x20 && c <= 0x7E {
      sb.write_char(c.to_char())
    } else {
      sb.write_char('?')
    }
  }
  sb.to_string()
}

///|
/// 文本帧分派（已去掉加密 / 压缩 / 分组）
fn tg_id3v2_frame(
  b : TagBuilder,
  id : String,
  data : Bytes,
  major : Int32,
  dli : Bool,
) -> Unit {
  let mut p = 0
  if dli {
    // v2.4 数据长度指示：4 字节，跳过
    if data.length() < 4 {
      b.skipped += 1
      return
    }
    p = 4
  }
  let is_text = id.has_prefix("T") && id != "TXXX"
  let is_txxx = id == "TXXX"
  let is_comm = id == "COMM" || (major == 2 && id == "COM")
  let is_uslt = id == "USLT" || (major == 2 && id == "ULT")
  if !is_text && !is_txxx && !is_comm && !is_uslt {
    b.skipped += 1
    return
  }
  if p >= data.length() {
    b.skipped += 1
    return
  }
  let enc = data[p].to_int()
  if tg_encoding_unit(enc) is None {
    b.skipped += 1
    return
  }
  p += 1
  let stop = data.length()
  if is_text {
    let unit = match tg_encoding_unit(enc) {
      Some(u) => u
      None => {
        b.skipped += 1
        return
      }
    }
    let mut q = p
    while q < stop {
      let term = tg_find_terminator(data, at=q, stop~, unit~)
      match tg_decode(data, at=q, stop=term, enc~) {
        Some(text) => if !text.is_empty() { tg_push(b, id, text) }
        None => b.skipped = b.skipped + 1
      }
      // v2.2 / v2.3 不拆多值：整段一次
      if major != 4 {
        break
      }
      if term >= stop {
        break
      }
      q = term + unit
    }
    return
  }
  if is_txxx {
    match tg_decode_field(data, at=p, stop~, enc~) {
      Some((desc, next)) =>
        match tg_decode(data, at=next, stop~, enc~) {
          Some(text) =>
            if !text.is_empty() {
              tg_push(
                b,
                if desc.is_empty() {
                  "TXXX"
                } else {
                  "TXXX:\{desc}"
                },
                text,
              )
            }
          None => b.skipped += 1
        }
      None => b.skipped += 1
    }
    return
  }
  // COMM / USLT：语言 3 字节 + 描述 + 文本
  if p + 3 > stop {
    b.skipped += 1
    return
  }
  let lang = tg_ascii(data, at=p, len=3)
  p += 3
  // 键保留原文：v2.2 是 COM / ULT
  let base = if is_comm {
    if major == 2 {
      "COM"
    } else {
      "COMM"
    }
  } else if major == 2 {
    "ULT"
  } else {
    "USLT"
  }
  match tg_decode_field(data, at=p, stop~, enc~) {
    Some((desc, next)) =>
      match tg_decode(data, at=next, stop~, enc~) {
        Some(text) =>
          if !text.is_empty() {
            let key = if desc.is_empty() {
              "\{base}:\{lang}"
            } else {
              "\{base}:\{lang}:\{desc}"
            }
            tg_push(b, key, text)
          }
        None => b.skipped += 1
      }
    None => b.skipped += 1
  }
}

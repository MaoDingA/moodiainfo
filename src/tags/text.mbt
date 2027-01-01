///|
// text.mbt — 标签值的文本解码（纯同步）：ISO-8859-1 → UTF-8、UTF-16（BOM 定端序 / 固定大端）、UTF-8 校验。
// 原则：解码不了（坏 BOM、非法 UTF-8）就返回 None 让调用方跳过这一条，不替换成别的字符、不猜。

///|
/// ISO-8859-1：每个字节就是一个码点（0x00..0xFF），到 NUL 或 `stop` 为止；NUL 不进结果。
fn tg_latin1(data : Bytes, at~ : Int32, stop~ : Int32) -> String {
  let sb = StringBuilder()
  let mut p = at
  while p < stop {
    let b = data[p]
    if b == 0 {
      break
    }
    tg_put_char(sb, b.to_int())
    p += 1
  }
  sb.to_string()
}

///|
/// UTF-16：由首 2 字节 BOM 定端序（FF FE = LE，FE FF = BE），到 0x0000 或 `stop` 为止；合法代理对合并成码点，
/// 孤立代理按 U+FFFD 记；遇奇数长度截尾。无 BOM 或未知 BOM → None（不猜端序）。
fn tg_utf16_bom(data : Bytes, at~ : Int32, stop~ : Int32) -> String? {
  if at + 2 > stop {
    return None
  }
  let b0 = data[at].to_int()
  let b1 = data[at + 1].to_int()
  let be = if b0 == 0xFF && b1 == 0xFE {
    false
  } else if b0 == 0xFE && b1 == 0xFF {
    true
  } else {
    return None
  }
  Some(tg_utf16(data, at=at + 2, stop~, be~))
}

///|
/// UTF-16 读一个 16 位单元（按端序）
fn tg_u16(data : Bytes, at~ : Int32, be~ : Bool) -> Int32 {
  if be {
    (data[at].to_int() << 8) | data[at + 1].to_int()
  } else {
    data[at].to_int() | (data[at + 1].to_int() << 8)
  }
}

///|
/// UTF-16 按给定端序解码（无 BOM 检查）
fn tg_utf16(data : Bytes, at~ : Int32, stop~ : Int32, be~ : Bool) -> String {
  let sb = StringBuilder()
  let mut p = at
  while p + 2 <= stop {
    let u = tg_u16(data, at=p, be~)
    p += 2
    if u == 0 {
      break
    }
    if u >= 0xD800 && u <= 0xDBFF {
      // 高代理：后随低代理才合并；否则孤立代理
      if p + 2 <= stop {
        let lo = tg_u16(data, at=p, be~)
        if lo >= 0xDC00 && lo <= 0xDFFF {
          p += 2
          let cp = 0x10000 + ((u - 0xD800) << 10) + (lo - 0xDC00)
          tg_put_char(sb, cp)
          continue
        }
      }
      sb.write_char('\u{FFFD}')
    } else if u >= 0xDC00 && u <= 0xDFFF {
      sb.write_char('\u{FFFD}')
    } else {
      tg_put_char(sb, u)
    }
  }
  sb.to_string()
}

///|
/// UTF-8：到 NUL 或 `stop` 为止；按标准库校验，非法 → None
fn tg_utf8(data : Bytes, at~ : Int32, stop~ : Int32) -> String? {
  let mut end = at
  while end < stop && data[end] != 0 {
    end += 1
  }
  if end == at {
    return Some("")
  }
  let bytes = data[at:end].to_owned()
  Some(@utf8.decode(bytes[:])) catch {
    _ => None
  }
}

///|
/// 给定终止符长度（1 或 2 字节 0）找到从 `at` 到 `stop` 的第一处终止位置；没有则 `stop`
fn tg_find_terminator(
  data : Bytes,
  at~ : Int32,
  stop~ : Int32,
  unit~ : Int32,
) -> Int32 {
  let mut p = at
  if unit == 1 {
    while p < stop {
      if data[p] == 0 {
        return p
      }
      p += 1
    }
  } else {
    while p + 2 <= stop {
      if data[p] == 0 && data[p + 1] == 0 {
        return p
      }
      p += 2
    }
  }
  stop
}

///|
/// 控制字符（C0 除 \t \n、DEL、C1）转成 `\u{..}` 转义文本（渲染层用；解析保留原样）
fn tg_escape_controls(value : String) -> String {
  let sb = StringBuilder()
  for c in value {
    let cp = c.to_int()
    let ctrl = (cp < 0x20 && cp != 0x09 && cp != 0x0A) ||
      cp == 0x7F ||
      (cp >= 0x80 && cp <= 0x9F)
    if ctrl {
      sb.write_string("\\u{\{cp.to_string(radix=16)}}")
    } else {
      sb.write_char(c)
    }
  }
  sb.to_string()
}

///|
/// 码点 → 字符追加（越界码点不会出现：Latin-1 ≤ 0xFF、UTF-16 合并 ≤ 0x10FFFF；防御性不追加）
fn tg_put_char(sb : StringBuilder, cp : Int32) -> Unit {
  match cp.to_char() {
    Some(c) => sb.write_char(c)
    None => ()
  }
}

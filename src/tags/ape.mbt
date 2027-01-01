///|
// ape.mbt — APEv2 只读解析（布局按 libavformat/apetag.c，release/9.0）：
//   页脚 32 字节（文件尾，可接在 ID3v1 前）："APETAGEX" + version u32 LE（≤ 2000）+ tag_size u32 LE（项 + 页脚，不含页头）
//   + item_count u32 LE + flags u32 LE + 64 位 reserved。页头与页脚同构，flags bit29 = 这是页头、bit31 = 含页头、bit30 = 无页脚。
//   项：size u32 LE + flags u32 LE + 键（0x20..0x7E，NUL 结尾，≤ 1024）+ 值；flags bit1 = 二进制（值首段是文件名 NUL 结尾）。
//   文本项按 UTF-8 校验；二进制项只记字节数，不输出内容。version 1000 / 2000 都认（1000 只改键大小写语义，本包按原样保留键）。

///|
let tg_ape_footer : Int32 = 32

///|
fn tg_le32(data : Bytes, at~ : Int32) -> Int64 {
  data[at].to_int64() |
  (data[at + 1].to_int64() << 8) |
  (data[at + 2].to_int64() << 16) |
  (data[at + 3].to_int64() << 24)
}

///|
/// 解析 APEv2：`tail` 是从标签起点（页头或首项）到文件尾的字节，页脚必须在最后 32 字节。
/// 版本 > 2000、size 超 16 MiB、项数 > 65536、页脚标成页头、size 超出传入字节 → None。
pub fn parse_apev2(tail : Bytes) -> TagBlock? {
  let n = tail.length()
  if n < tg_ape_footer || !tg_has(tail, at=n - tg_ape_footer, b"APETAGEX") {
    return None
  }
  let f = n - tg_ape_footer
  let version = tg_le32(tail, at=f + 8)
  let tag_size = tg_le32(tail, at=f + 12)
  let item_count = tg_le32(tail, at=f + 16)
  let flags = tg_le32(tail, at=f + 20)
  if version > 2000L || version < 1000L {
    return None
  }
  if (flags & (1L << 29)) != 0L {
    // 页脚位置上却是页头：不认
    return None
  }
  let items_size = tag_size - tg_ape_footer.to_int64()
  if items_size < 0L {
    return None
  }
  if items_size > tg_ape_max_bytes || item_count > tg_ape_max_items.to_int64() {
    return None
  }
  let has_header = (flags & (1L << 31)) != 0L
  // 标签起点：tag_size（项 + 页脚）+ 可选 32 字节页头，从文件尾向前数
  let start_i = n.to_int64() - tag_size - (if has_header { 32L } else { 0L })
  if start_i < 0L {
    return None
  }
  let start = start_i.to_int()
  let mut p = start
  if has_header {
    // 页头必须真的是页头
    if !tg_has(tail, at=p, b"APETAGEX") {
      return None
    }
    p += 32
  }
  let b = tg_block(
    kind="apev2",
    offset=start_i,
    size=n.to_int64() - start_i,
    version=version.to_int(),
    flags~,
  )
  let items_end = f
  let mut i = 0L
  while i < item_count && p + 8 <= items_end {
    let vsize = tg_le32(tail, at=p)
    let vflags = tg_le32(tail, at=p + 4)
    p += 8
    // 键
    let key_start = p
    while p < items_end && tail[p] != 0 && p - key_start < tg_ape_key_max {
      let c = tail[p]
      if c < 0x20 || c > 0x7E {
        tg_stop(b, "invalid")
        return Some(tg_finish(b))
      }
      p += 1
    }
    if p >= items_end || tail[p] != 0 || p == key_start {
      tg_stop(b, "invalid")
      return Some(tg_finish(b))
    }
    let key = tg_ascii(tail, at=key_start, len=p - key_start)
    p += 1
    if vsize < 0L ||
      vsize > tg_ape_max_bytes ||
      p.to_int64() + vsize > items_end.to_int64() {
      tg_stop(b, "truncated_input")
      return Some(tg_finish(b))
    }
    let vend = p + vsize.to_int()
    i += 1
    if (vflags & 0x2L) != 0L {
      // 二进制：不输出内容，只记字节数
      b.entries.push({ key, value: vsize.to_string(), binary: true, })
    } else {
      match tg_utf8(tail, at=p, stop=vend) {
        Some(text) => tg_push(b, key, text)
        None => b.skipped += 1
      }
    }
    p = vend
  }
  if i < item_count {
    if b.stop_reason is None {
      tg_stop(b, "truncated_input")
    }
  }
  Some(tg_finish(b))
}

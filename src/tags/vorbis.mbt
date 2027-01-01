///|
// vorbis.mbt — VorbisComment 只读解析（布局按 libavformat/vorbiscomment.c 与 FLAC 的 VORBIS_COMMENT 块体，release/9.0）：
//   小端 32 位 vendor 长度 + vendor（UTF-8）+ 小端 32 位条目数 + 每条「小端 32 位长度 + KEY=VALUE」。
//   键取第一个 `=` 之前的原文（无 `=` 的条目不收，计入 skipped）；值在之后；同一键多次出现都保留。
//   vendor 收成键 `vendor`。长度超 16 MiB、条目数超 65536、长度越过块体 → 截断 / 停止并标明。

///|
/// 解析 VorbisComment：`body` 从 vendor 长度字段起（FLAC 的 VORBIS_COMMENT 块体，或 Ogg 注释包去掉 `\x03vorbis` 之后的体）。
pub fn parse_vorbis_comment(body : Bytes) -> TagBlock? {
  if body.length() < 8 {
    return None
  }
  let b = tg_block(kind="vorbis", offset=0L, size=body.length().to_int64())
  let n = body.length()
  let mut p = 0
  let vendor_len = tg_le32(body, at=p)
  p += 4
  if vendor_len < 0L || vendor_len > tg_vorbis_max_bytes {
    return None
  }
  if p.to_int64() + vendor_len > n.to_int64() {
    tg_stop(b, "truncated_input")
    return Some(tg_finish(b))
  }
  let vendor_end = p + vendor_len.to_int()
  match tg_utf8(body, at=p, stop=vendor_end) {
    Some(text) => tg_push(b, "vendor", text)
    None => b.skipped += 1
  }
  p = vendor_end
  if p + 4 > n {
    tg_stop(b, "truncated_input")
    return Some(tg_finish(b))
  }
  let count = tg_le32(body, at=p)
  p += 4
  if count > tg_vorbis_max_comments.to_int64() {
    tg_stop(b, "limit")
    return Some(tg_finish(b))
  }
  let mut i = 0L
  while i < count {
    if p + 4 > n {
      tg_stop(b, "truncated_input")
      break
    }
    let len = tg_le32(body, at=p)
    p += 4
    if len < 0L ||
      len > tg_vorbis_max_bytes ||
      p.to_int64() + len > n.to_int64() {
      tg_stop(b, "truncated_input")
      break
    }
    let e = p + len.to_int()
    i += 1
    if len == 0L {
      b.skipped += 1
    } else {
      // 找第一个 '='
      let mut eq = -1
      let mut q = p
      while q < e {
        if body[q] == 0x3D {
          eq = q
          break
        }
        q += 1
      }
      if eq < 0 || eq == p {
        b.skipped += 1
      } else {
        match tg_utf8(body, at=p, stop=e) {
          Some(full) => {
            let key = full[0:eq - p].to_owned()
            let value = full[eq - p + 1:e - p].to_owned()
            if value.is_empty() {
              b.skipped += 1
            } else {
              tg_push(b, key, value)
            }
          }
          None => b.skipped += 1
        }
      }
    }
    p = e
  }
  Some(tg_finish(b))
}

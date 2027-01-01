///|
// lyrics3.mbt — Lyrics3 v2（v2.00）与 v1 只读解析，按 Lyrics3 v2.00 公开规范实现：
//   位置：紧接在音频之后、ID3v1（若有）之前。
//   v2：`LYRICSBEGIN`（11）+ 字段序列 + `LYRICS200`（9）+ 6 字节 ASCII 十进制 size；
//       size = 从 `LYRICSBEGIN` 起到 `LYRICS200` 止（含两端标记、不含 size 自身 6 字节）的字节数。
//   字段：3 字节 ID + 5 字节 ASCII 十进制长度 + 该长度的文本；已知 ID：IND（指示）、AUT（作者）、EAL（扩展专辑）、
//       EAR（扩展艺人）、ETT（扩展标题）、ETY、INF（信息）、LYR（歌词）、IMG（图片引用）；未知 ID 也按同样结构走。
//   v1：`LYRICSBEGIN` + 文本 + `LYRICSEND`（9），没有字段结构。
//   本环境没有可用的权威工具实证此布局（解码器实现里没有 Lyrics3），README 已标注。

///|
fn tg_ascii_digits(data : Bytes, at~ : Int32, len~ : Int32) -> Int64? {
  let mut v = 0L
  for i in 0..<len {
    let c = data[at + i]
    if c < 0x30 || c > 0x39 {
      return None
    }
    v = v * 10L + (c.to_int() - 0x30).to_int64()
  }
  Some(v)
}

///|
/// 解析 Lyrics3：`tail` 是文件尾（可含 ID3v1 的 128 字节在最末）。识别 v2 页脚（`LYRICS200` + 6 位 size）或 v1 尾（`LYRICSEND`）。
/// size 非数字 / 超 16 MiB / 超出传入字节 / 起点不是 `LYRICSBEGIN` / 字段数超 4096 → None 或标 truncated。
pub fn parse_lyrics3(tail : Bytes) -> TagBlock? {
  let n = tail.length()
  // 跳过 ID3v1
  let end0 = if n >= 128 && tg_has(tail, at=n - 128, b"TAG") {
    n - 128
  } else {
    n
  }
  // v2：末 15 字节 = "LYRICS200" + 6 位 size
  if end0 >= 15 && tg_has(tail, at=end0 - 15, b"LYRICS200") {
    let size = match tg_ascii_digits(tail, at=end0 - 6, len=6) {
      Some(v) => v
      None => return None
    }
    // size 含两端标记：至少 11 + 9
    if size < 20L || size > tg_lyrics3_max_bytes {
      return None
    }
    // size 已含 LYRICSBEGIN 与 LYRICS200：起点 = 页脚 size 字段之前 size 字节
    let start_i = end0.to_int64() - 6L - size
    if start_i < 0L {
      return None
    }
    let start = start_i.to_int()
    if !tg_has(tail, at=start, b"LYRICSBEGIN") {
      return None
    }
    let body_start = start + 11
    let body_end = end0 - 15
    // 块总长 = size（含两端标记）+ 6 字节 size 字段
    let b = tg_block(
      kind="lyrics3v2",
      offset=start_i,
      size=size + 6L,
      version=2,
    )
    let mut p = body_start
    let mut fields = 0
    while p < body_end && fields < tg_lyrics3_max_fields {
      if p + 8 > body_end {
        tg_stop(b, "truncated_input")
        break
      }
      let id = tg_ascii(tail, at=p, len=3)
      let flen = match tg_ascii_digits(tail, at=p + 3, len=5) {
        Some(v) => v
        None => {
          tg_stop(b, "invalid")
          break
        }
      }
      p += 8
      if p.to_int64() + flen > body_end.to_int64() {
        tg_stop(b, "truncated_input")
        break
      }
      let fend = p + flen.to_int()
      fields += 1
      match tg_utf8(tail, at=p, stop=fend) {
        Some(text) => tg_push(b, id, text)
        None => b.skipped += 1
      }
      p = fend
    }
    if fields >= tg_lyrics3_max_fields && p < body_end {
      tg_stop(b, "limit")
    }
    return Some(tg_finish(b))
  }
  // v1：LYRICSBEGIN .. LYRICSEND（文本整体一条）
  if end0 >= 19 {
    // 向前找 LYRICSEND：规范上它紧接在 LYRICSBEGIN 文本之后；本包只认 LYRICSEND 后面直接是文件尾（或 ID3v1）
    if tg_has(tail, at=end0 - 9, b"LYRICSEND") {
      // 向前找最近的 LYRICSBEGIN（有界：最多 16 MiB）
      let mut s = end0 - 9 - 11
      let limit = if end0 - 9 - 11 - tg_lyrics3_max_bytes.to_int() > 0 {
        end0 - 9 - 11 - tg_lyrics3_max_bytes.to_int()
      } else {
        0
      }
      let mut found = -1
      while s >= limit {
        if tg_has(tail, at=s, b"LYRICSBEGIN") {
          found = s
          break
        }
        s -= 1
      }
      if found < 0 {
        return None
      }
      let b = tg_block(
        kind="lyrics3v1",
        offset=found.to_int64(),
        size=(end0 - found).to_int64(),
        version=1,
      )
      match tg_utf8(tail, at=found + 11, stop=end0 - 9) {
        Some(text) => tg_push(b, "LYRICS", text)
        None => b.skipped += 1
      }
      return Some(tg_finish(b))
    }
  }
  None
}

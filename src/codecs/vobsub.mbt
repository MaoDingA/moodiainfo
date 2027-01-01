///|
// vobsub.mbt — VobSub 文本索引（`.idx`）：首行 `# VobSub index file`；`size: WxH`；`palette: 16 个 6 位 RGB`；
// `id: <lang>, index: <n>`；`timestamp: HH:MM:SS:mmm, filepos: <hex>`（格式按解复用器实现 `mpeg.c` 的 sscanf 核对）；
// `#` 行为注释（skipped）；`size:` / `palette:` 行解复用器不解析，按 VobSub 公开格式读并标注。
// 严格 ASCII：任何非 ASCII 字节行按 skipped 处理（不猜编码）；行数与字节数都有上限；非法数值行按 skipped 不猜。

///|
fn cd_vs_hex_val(c : Int32) -> Int64 {
  if c >= 0x30 && c <= 0x39 {
    (c - 0x30).to_int64()
  } else if c >= 0x61 && c <= 0x66 {
    (c - 0x61 + 10).to_int64()
  } else if c >= 0x41 && c <= 0x46 {
    (c - 0x41 + 10).to_int64()
  } else {
    -1L
  }
}

///|
/// 解析一行里的数字（十进制，有长度上限）；非法 → -1
fn cd_vs_dec(s : String) -> Int64 {
  if s.length() == 0 || s.length() > 10 {
    return -1L
  }
  let mut v = 0L
  for c in s {
    let d = c.to_int()
    if d < 0x30 || d > 0x39 {
      return -1L
    }
    v = v * 10L + (d - 0x30).to_int64()
  }
  v
}

///|
/// 六位 RGB 十六进制 → 0xBBGGRR（VobSub 调色板字节序：rrggbb 文本 → 存 bbggrr）；非法 → -1
fn cd_vs_rgb(s : String) -> Int64 {
  if s.length() != 6 {
    return -1L
  }
  let mut v = 0L
  for c in s {
    let d = cd_vs_hex_val(c.to_int())
    if d < 0L {
      return -1L
    }
    v = v * 16L + d
  }
  // 文本 rrggbb → 0xBBGGRR
  let rr = (v >> 16) & 0xFF
  let gg = (v >> 8) & 0xFF
  let bb = v & 0xFF
  (bb << 16) | (gg << 8) | rr
}

///|
fn cd_vs_hex(s : String) -> Int64 {
  if s.length() == 0 || s.length() > 16 {
    return -1L
  }
  let mut v = 0L
  for c in s {
    let d = cd_vs_hex_val(c.to_int())
    if d < 0L {
      return -1L
    }
    // 先比后乘防溢出
    if v > 576460752303423487L {
      return -1L
    }
    v = v * 16L + d
  }
  v
}

///|
/// `HH:MM:SS:mmm` → 毫秒；非法 → -1
fn cd_vs_time(s : String) -> Int64 {
  let parts = s.split(":").collect()
  if parts.length() != 4 {
    return -1L
  }
  let p3 = parts[3].to_owned()
  let h = cd_vs_dec(parts[0].to_owned())
  let m = cd_vs_dec(parts[1].to_owned())
  let sec = cd_vs_dec(parts[2].to_owned())
  let ms = cd_vs_dec(p3)
  if h < 0L || m < 0L || sec < 0L || ms < 0L || p3.length() != 3 {
    return -1L
  }
  if h > 9999L || m > 59L || sec > 59L || ms > 999L {
    return -1L
  }
  match cd_add(h * 3600000L, m * 60000L) {
    Some(hm) =>
      match cd_add(sec * 1000L, ms) {
        Some(sm) =>
          match cd_add(hm, sm) {
            Some(v) => v
            None => -1L
          }
        None => -1L
      }
    None => -1L
  }
}

///|
fn cd_vs_trim(s : String) -> String {
  let mut start = 0
  let mut end = s.length()
  while start < end {
    let c = s[start].to_int()
    if c == 0x20 || c == 0x09 {
      start += 1
    } else {
      break
    }
  }
  while end > start {
    let c = s[end - 1].to_int()
    if c == 0x20 || c == 0x09 {
      end -= 1
    } else {
      break
    }
  }
  s[start:end].to_owned()
}

///|
pub fn parse_vobsub_idx(
  data : Bytes,
  limits~ : CodecLimits = CodecLimits::default(),
) -> CodecReport {
  let total = data.length().to_int64()
  let r = cd_report("vobsub_idx", total, limits)
  let st = CdState::new(total, limits)
  let facts = r.facts
  let items = r.items
  let n = data.length()
  // 整体 ASCII 校验：任一非 ASCII 字节 → invalid（文本格式，不猜编码）
  let mut ascii_ok = true
  let mut i = 0
  while i < n {
    if data[i] >= 0x80 {
      ascii_ok = false
      break
    }
    i += 1
  }
  if !ascii_ok {
    st.stop("invalid")
    cd_fact(facts, "text", "non_ascii")
    return cd_finish(r, st, i.to_int64())
  }
  let mut pos = 0L
  let mut lines = 0L
  let tracks : Array[(Int64, String)] = []
  let palette : Array[Int64] = []
  let mut size_w = -1L
  let mut size_h = -1L
  let mut cues = 0L
  let mut first_ms = -1L
  let mut last_ms = -1L
  let mut first_filepos = -1L
  let mut last_filepos = -1L
  let mut first_line = true
  let mut custom_colors = ""
  let mut langidx = -1L
  while pos < total {
    // 找行尾
    let mut le = pos
    while le < total && data[le.to_int()] != 0x0A {
      le += 1
    }
    let line_len = le - pos
    // 去掉 \r
    let content_end = if line_len > 0L && data[(le - 1L).to_int()] == 0x0D {
      le - 1L
    } else {
      le
    }
    if line_len > limits.max_line.to_int64() {
      st.stop("max_line")
      break
    }
    lines += 1
    if lines > limits.max_items.to_int64() {
      st.stop("max_items")
      break
    }
    let line = cd_ascii(data, at=pos.to_int(), len=(content_end - pos).to_int())
    let t = cd_vs_trim(line)
    let consumed = le + 1L
    if first_line {
      first_line = false
      if !t.has_prefix("# VobSub index file") {
        st.stop("invalid")
        pos = consumed
        break
      }
      cd_fact(facts, "header", cd_escape(t))
    } else if t.length() == 0 || t[0] == '#' {
      st.skipped += 1
    } else if t.has_prefix("size:") {
      let v = cd_vs_trim(t[5:].to_owned())
      let xy = v.split("x").collect()
      if xy.length() == 2 {
        let w = cd_vs_dec(xy[0].to_owned())
        let h = cd_vs_dec(xy[1].to_owned())
        if w > 0L && h > 0L {
          size_w = w
          size_h = h
        } else {
          st.skipped += 1
        }
      } else {
        st.skipped += 1
      }
    } else if t.has_prefix("palette:") {
      let v = cd_vs_trim(t[8:].to_owned())
      for part in v.split(",").collect() {
        let rgb = cd_vs_rgb(cd_vs_trim(part.to_owned()))
        if rgb < 0L {
          st.skipped += 1
        } else {
          palette.push(rgb)
        }
      }
    } else if t.has_prefix("custom colors:") {
      custom_colors = cd_escape(cd_vs_trim(t[14:].to_owned()))
    } else if t.has_prefix("langidx:") {
      langidx = cd_vs_dec(cd_vs_trim(t[8:].to_owned()))
    } else if t.has_prefix("id:") {
      // id: <lang>, index: <n>
      let v = t[3:].to_owned()
      let comma = cd_find_char(v, ',')
      match comma {
        Some(ci) => {
          let lang = cd_vs_trim(v[0:ci].to_owned())
          let rest = cd_vs_trim(v[ci + 1:].to_owned())
          let idx = if rest.has_prefix("index:") {
            cd_vs_dec(cd_vs_trim(rest[6:].to_owned()))
          } else {
            -1L
          }
          if lang.length() > 0 && lang.length() <= 63 && idx >= 0L {
            let mut exists = false
            for (ti, _) in tracks {
              if ti == idx {
                exists = true
              }
            }
            if !exists {
              tracks.push((idx, lang))
              if !st.can_add() {
                pos = consumed
                break
              }
              items.push({
                kind: "track",
                offset: pos,
                size: content_end - pos,
                fields: [
                  { key: "index", value: idx.to_string(), },
                  { key: "language", value: lang, },
                ],
                truncated: false,
              })
              st.add()
            } else {
              st.skipped += 1
            }
          } else {
            st.skipped += 1
          }
        }
        None => st.skipped += 1
      }
    } else if t.has_prefix("timestamp:") {
      // timestamp: HH:MM:SS:mmm, filepos: <hex>
      let v = t[10:].to_owned()
      let comma = cd_find_char(v, ',')
      match comma {
        Some(ci) => {
          let ms = cd_vs_time(cd_vs_trim(v[0:ci].to_owned()))
          let rest = cd_vs_trim(v[ci + 1:].to_owned())
          let fp = if rest.has_prefix("filepos:") {
            cd_vs_hex(cd_vs_trim(rest[9:].to_owned()))
          } else {
            -1L
          }
          if ms >= 0L && fp >= 0L {
            if !st.can_add() {
              pos = consumed
              break
            }
            cues += 1
            if first_ms < 0L {
              first_ms = ms
              first_filepos = fp
            }
            last_ms = ms
            last_filepos = fp
            items.push({
              kind: "cue",
              offset: pos,
              size: content_end - pos,
              fields: [
                { key: "time_ms", value: ms.to_string(), },
                { key: "filepos", value: fp.to_string(), },
                { key: "filepos_hex", value: "0x" + cd_hex32(fp), },
              ],
              truncated: false,
            })
            st.add()
          } else {
            st.skipped += 1
          }
        }
        None => st.skipped += 1
      }
    } else {
      st.skipped += 1
    }
    pos = consumed
  }
  cd_fact(facts, "lines", lines.to_string())
  cd_fact(
    facts,
    "size",
    if size_w > 0L {
      "\{size_w}x\{size_h}"
    } else {
      "unknown"
    },
  )
  cd_fact(facts, "palette_entries", palette.length().to_string())
  if palette.length() > 0 {
    let sb = StringBuilder()
    for i in 0..<palette.length() {
      if i > 0 {
        sb.write_char(' ')
      }
      sb.write_string("0x" + cd_hex32(palette[i]))
    }
    cd_fact(facts, "palette_bbggrr", sb.to_string())
  }
  cd_fact(facts, "custom_colors", custom_colors)
  cd_fact(
    facts,
    "langidx",
    if langidx >= 0L {
      langidx.to_string()
    } else {
      "unknown"
    },
  )
  cd_fact(facts, "tracks", tracks.length().to_string())
  let lang_sb = StringBuilder()
  for i in 0..<tracks.length() {
    if i > 0 {
      lang_sb.write_char(' ')
    }
    lang_sb.write_string("\{tracks[i].0}:\{tracks[i].1}")
  }
  cd_fact(facts, "track_list", lang_sb.to_string())
  cd_fact(facts, "cues", cues.to_string())
  cd_fact(
    facts,
    "first_time_ms",
    if first_ms >= 0L {
      first_ms.to_string()
    } else {
      "unknown"
    },
  )
  cd_fact(
    facts,
    "last_time_ms",
    if last_ms >= 0L {
      last_ms.to_string()
    } else {
      "unknown"
    },
  )
  cd_fact(
    facts,
    "first_filepos",
    if first_filepos >= 0L {
      first_filepos.to_string()
    } else {
      "unknown"
    },
  )
  cd_fact(
    facts,
    "last_filepos",
    if last_filepos >= 0L {
      last_filepos.to_string()
    } else {
      "unknown"
    },
  )
  cd_finish({ ..r, facts, items, }, st, pos)
}

///|
// wv.mbt — WavPack 块链追踪（`.wv`）：块头 32 字节全小端（布局与 flags 位定义见 README）。
// 每块一条目；块长 = ckSize + 8；version 不在 0x402–0x410 → invalid（与解码器一致，不猜）；块越界 → truncated_input；
// 总采样数 0xFFFFFFFF 记"未知"；DSD 块采样率 ×4；多声道块（非 INITIAL 的后续块）按同一个块链列出。
// 真实样本（本机编码器）逐字节核过：stereo.wv / tag.wv。

///|
let cd_wv_rates : Array[Int64] = [
  6000, 8000, 9600, 11025, 12000, 16000, 22050, 24000, 32000, 44100, 48000, 64000,
  88200, 96000, 192000, 0,
]

///|
fn cd_wv_rate_name(idx : Int32) -> String {
  if idx >= 0 && idx < 16 {
    let v = cd_wv_rates[idx]
    if v == 0L {
      "unknown"
    } else {
      v.to_string()
    }
  } else {
    "unknown"
  }
}

///|
fn cd_wv_rate(idx : Int32) -> Int64 {
  if idx >= 0 && idx < 15 {
    cd_wv_rates[idx]
  } else {
    0L
  }
}

///|
pub fn parse_wavpack(
  data : Bytes,
  limits~ : CodecLimits = CodecLimits::default(),
) -> CodecReport {
  let total = data.length().to_int64()
  let r = cd_report("wavpack", total, limits)
  if total < 32L {
    let short = cd_finish(r, CdState::new(total, limits), 0L)
    return { ..short, stop_reason: Some("truncated_input"), truncated: true, }
  }
  let st = CdState::new(total, limits)
  let facts = r.facts
  let items = r.items
  let mut pos = 0L
  let mut first = true
  let mut total_samples_known = false
  let mut total_samples = 0L
  let mut blocks = 0L
  let mut dsd = false
  let mut rate_idx = -1
  while pos < total {
    if total - pos < 32L {
      st.stop("truncated_input")
      break
    }
    if !st.can_add() {
      break
    }
    let off = pos.to_int()
    if data[off] != 0x77 ||
      data[off + 1] != 0x76 ||
      data[off + 2] != 0x70 ||
      data[off + 3] != 0x6B {
      // 不是 wvpk：只有能证明是尾随标签（此处起 ID3v2，或文件末 32 字节是 APEv2 页脚）才按尾随停，否则 invalid
      let id3_here = total - pos >= 3L &&
        data[off] == 0x49 &&
        data[off + 1] == 0x44 &&
        data[off + 2] == 0x33
      let ape_footer = total >= 32L &&
        data[(total - 32L).to_int()] == 0x41 &&
        data[(total - 31L).to_int()] == 0x50 &&
        data[(total - 30L).to_int()] == 0x45 &&
        data[(total - 29L).to_int()] == 0x54
      if blocks == 0L || !(id3_here || ape_footer) {
        st.stop("invalid")
      }
      break
    }
    let ck_size = cd_le32(data, off + 4)
    let version = cd_le16(data, off + 8)
    let block_size = match cd_add(ck_size, 8L) {
      Some(v) => v
      None => {
        st.stop("invalid")
        break
      }
    }
    if block_size < 32L {
      st.stop("invalid")
      break
    }
    let (elem_end, truncated) = match cd_item_end(pos, block_size, total) {
      Ok(pair) => pair
      Err(_) => {
        st.stop("invalid")
        break
      }
    }
    let ts_field = cd_le32(data, off + 12)
    let block_index = cd_le32(data, off + 16)
    let block_samples = cd_le32(data, off + 20)
    let flags = cd_le32(data, off + 24)
    let crc = cd_le32(data, off + 28)
    let is_dsd = (flags & 0x80000000L) != 0L
    let mono = (flags & 0x4L) != 0L
    let bpp = if is_dsd { 1 } else { (((flags & 3L) + 1L) * 8L).to_int() }
    let ridx = ((flags >> 23) & 0xF).to_int()
    let rate_base = cd_wv_rate(ridx)
    let rate = if is_dsd {
      match cd_add(rate_base, rate_base) {
        Some(x) =>
          match cd_add(x, rate_base) {
            Some(y) =>
              match cd_add(y, rate_base) {
                Some(z) => z
                None => 0L
              }
            None => 0L
          }
        None => 0L
      }
    } else {
      rate_base
    }
    let fields : Array[CodecField] = []
    cd_fact(fields, "ck_size", ck_size.to_string())
    cd_fact(fields, "version", "0x" + cd_hex32(version)[5:].to_owned())
    cd_fact(fields, "block_index_u8", data[off + 10].to_int().to_string())
    cd_fact(fields, "total_samples_u8", data[off + 11].to_int().to_string())
    cd_fact(
      fields,
      "total_samples",
      if ts_field == 0xFFFFFFFFL {
        "unknown"
      } else {
        ts_field.to_string()
      },
    )
    cd_fact(fields, "block_index", block_index.to_string())
    cd_fact(fields, "block_samples", block_samples.to_string())
    cd_fact(fields, "flags", "0x" + cd_hex32(flags))
    cd_fact(fields, "crc", "0x" + cd_hex32(crc))
    cd_fact(fields, "bytes_per_sample", bpp.to_string())
    cd_fact(fields, "mono", if mono { "true" } else { "false" })
    cd_fact(
      fields,
      "hybrid",
      if (flags & 0x8L) != 0L {
        "true"
      } else {
        "false"
      },
    )
    cd_fact(
      fields,
      "joint_stereo",
      if (flags & 0x10L) != 0L {
        "true"
      } else {
        "false"
      },
    )
    cd_fact(
      fields,
      "float",
      if (flags & 0x80L) != 0L {
        "true"
      } else {
        "false"
      },
    )
    cd_fact(
      fields,
      "int32",
      if (flags & 0x100L) != 0L {
        "true"
      } else {
        "false"
      },
    )
    cd_fact(fields, "dsd", if is_dsd { "true" } else { "false" })
    cd_fact(
      fields,
      "initial_block",
      if (flags & 0x800L) != 0L {
        "true"
      } else {
        "false"
      },
    )
    cd_fact(
      fields,
      "final_block",
      if (flags & 0x1000L) != 0L {
        "true"
      } else {
        "false"
      },
    )
    cd_fact(
      fields,
      "false_stereo",
      if (flags & 0x40000000L) != 0L {
        "true"
      } else {
        "false"
      },
    )
    cd_fact(fields, "sample_rate_index", ridx.to_string())
    cd_fact(
      fields,
      "sample_rate",
      cd_wv_rate_name(if is_dsd { ridx } else { ridx }),
    )
    if is_dsd {
      // DSD 块的采样率是表值 ×4；表值 0 时仍记未知
      if rate_base != 0L {
        ignore(fields.pop())
        cd_fact(fields, "sample_rate", rate.to_string())
      }
    }
    items.push({
      kind: "block",
      offset: pos,
      size: elem_end - pos,
      fields,
      truncated,
    })
    st.add()
    blocks += 1
    if first {
      first = false
      dsd = is_dsd
      rate_idx = ridx
      if ts_field != 0xFFFFFFFFL {
        total_samples_known = true
        total_samples = ts_field
      }
    }
    if version < 0x402L || version > 0x410L {
      // 列出这一个块后停下，不猜版本
      st.stop("invalid")
      break
    }
    if block_samples > 150000L {
      st.stop("invalid")
      break
    }
    if truncated {
      st.stop("truncated_input")
      break
    }
    pos = elem_end
  }
  cd_fact(facts, "blocks", blocks.to_string())
  cd_fact(
    facts,
    "total_samples",
    if total_samples_known {
      total_samples.to_string()
    } else {
      "unknown"
    },
  )
  cd_fact(
    facts,
    "sample_rate",
    if rate_idx < 0 {
      ""
    } else if dsd {
      (cd_wv_rate(rate_idx) * 4L).to_string()
    } else {
      cd_wv_rate(rate_idx).to_string()
    },
  )
  cd_fact(facts, "dsd", if dsd { "true" } else { "false" })
  let base_rate = if rate_idx < 0 { 0L } else { cd_wv_rate(rate_idx) }
  let eff_rate = if dsd { base_rate * 4L } else { base_rate }
  if total_samples_known && total_samples > 0L && eff_rate > 0L {
    cd_fact(facts, "duration_seconds", cd_fixed(total_samples, eff_rate))
  }
  cd_fact(
    facts,
    "duration_seconds_known",
    if total_samples_known && eff_rate > 0L {
      "true"
    } else {
      "false"
    },
  )
  let tail = total - pos
  if tail > 0L && st.stop_reason is None && blocks > 0L {
    // 块链之后有尾随（通常是 APEv2 标签，由 tags 子包读）：只记范围
    cd_fact(facts, "trailing_bytes", tail.to_string())
    cd_fact(facts, "trailing_offset", pos.to_string())
  }
  cd_finish({ ..r, facts, items, }, st, pos)
}

///|
/// 有理数 → 固定 9 位小数的文本（秒）；分母 0 不调
fn cd_fixed(num : Int64, den : Int64) -> String {
  let whole = num / den
  let rem = num % den
  let mut frac = 0L
  let scale = 1000000000L
  let r = rem
  // 先比后乘防溢出：rem < den ≤ 192000*…；scale 固定 1e9，rem * 1e9 对 rem < 9.2e9 安全
  if r < 9223372036L {
    frac = r * scale / den
  } else {
    let q = r / den
    ignore(q)
    frac = r / 1000L * scale / den * 1000L + r % 1000L * scale / den
  }
  let fs = frac.to_string()
  let mut padded = fs
  while padded.length() < 9 {
    padded = "0" + padded
  }
  "\{whole}.\{padded}"
}

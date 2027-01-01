///|
// dsd.mbt — DSD 两种文件：DSF（全小端；`DSD ` 28 B + `fmt ` 52 B + `data`）与 DSDIFF（全大端；`FRM8` + `DSD ` + `FVER` / `PROP` / `DSD `）。
// 字段全无符号；u64 ≥ 2^63 不窄化、不强转 → invalid；format_version ≠ 1 / format_id ≠ 0 → invalid（与解码器一致）；
// DSD 采样率 ÷ 8 记 PCM 等效采样率；DSDIFF 的 PROP 子块只读 FS / CHNL / CMPR / LSCO / ABSS，其它子块只跳过计数。
// 合成样本经解码器解复用器读回核过。

///|
/// channel_type 直接作解码器布局表的索引（0 基）
fn cd_dsf_channel_type(t : Int64) -> String {
  match t {
    0 => "mono"
    1 => "stereo"
    2 => "3.0"
    3 => "quad"
    4 => "4.0"
    5 => "5.0"
    6 => "5.1"
    _ => "unknown"
  }
}

///|
pub fn parse_dsf(
  data : Bytes,
  limits~ : CodecLimits = CodecLimits::default(),
) -> CodecReport {
  let total = data.length().to_int64()
  let r = cd_report("dsf", total, limits)
  let st = CdState::new(total, limits)
  let facts = r.facts
  if total < 28L {
    st.stop("truncated_input")
    return cd_finish(r, st, total)
  }
  if !(data[0] == 0x44 && data[1] == 0x53 && data[2] == 0x44 && data[3] == 0x20) {
    st.stop("invalid")
    return cd_finish(r, st, 0L)
  }
  let dsd_size = cd_le64(data, 0 + 4)
  let file_size = cd_le64(data, 12)
  let meta_ptr = cd_le64(data, 20)
  match dsd_size {
    Some(v) => cd_fact(facts, "dsd_chunk_size", v.to_string())
    None => {
      st.stop("invalid")
      return cd_finish(r, st, 28L)
    }
  }
  cd_fact(
    facts,
    "file_size",
    match file_size {
      Some(v) => v.to_string()
      None => "overflow"
    },
  )
  cd_fact(
    facts,
    "metadata_offset",
    match meta_ptr {
      Some(v) => v.to_string()
      None => "overflow"
    },
  )
  let items = r.items
  items.push({
    kind: "block",
    offset: 0L,
    size: 28L,
    fields: [{ key: "chunk", value: "DSD ", }, { key: "size", value: "28", }],
    truncated: false,
  })
  st.add()
  if total < 80L {
    st.stop("truncated_input")
    return cd_finish({ ..r, facts, items, }, st, 28L)
  }
  if !(data[28] == 0x66 &&
    data[29] == 0x6D &&
    data[30] == 0x74 &&
    data[31] == 0x20) {
    st.stop("invalid")
    return cd_finish({ ..r, facts, items, }, st, 28L)
  }
  let fmt_size = cd_le64(data, 32)
  match fmt_size {
    Some(v) =>
      if v != 52L {
        st.stop("invalid")
        return cd_finish({ ..r, facts, items, }, st, 28L)
      }
    None => {
      st.stop("invalid")
      return cd_finish({ ..r, facts, items, }, st, 28L)
    }
  }
  let format_version = cd_le32(data, 40)
  let format_id = cd_le32(data, 44)
  let channel_type = cd_le32(data, 48)
  let channel_num = cd_le32(data, 52)
  let dsd_rate = cd_le32(data, 56)
  let bits_per_sample = cd_le32(data, 60)
  let sample_count = cd_le64(data, 64)
  let block_size = cd_le32(data, 72)
  let reserved = cd_le32(data, 76)
  cd_fact(facts, "format_version", format_version.to_string())
  cd_fact(facts, "format_id", format_id.to_string())
  cd_fact(facts, "channel_type", channel_type.to_string())
  cd_fact(facts, "channel_type_name", cd_dsf_channel_type(channel_type))
  cd_fact(facts, "channel_num", channel_num.to_string())
  cd_fact(facts, "dsd_sampling_frequency", dsd_rate.to_string())
  cd_fact(facts, "sampling_frequency", (dsd_rate / 8L).to_string())
  cd_fact(facts, "bits_per_sample", bits_per_sample.to_string())
  cd_fact(
    facts,
    "sample_count",
    match sample_count {
      Some(v) => v.to_string()
      None => "overflow"
    },
  )
  cd_fact(facts, "block_size_per_channel", block_size.to_string())
  cd_fact(facts, "reserved", reserved.to_string())
  items.push({
    kind: "block",
    offset: 28L,
    size: 52L,
    fields: [{ key: "chunk", value: "fmt ", }, { key: "size", value: "52", }],
    truncated: false,
  })
  st.add()
  if format_version != 1L || format_id != 0L {
    st.stop("invalid")
    return cd_finish({ ..r, facts, items, }, st, 80L)
  }
  if bits_per_sample != 1L && bits_per_sample != 8L {
    st.stop("invalid")
    return cd_finish({ ..r, facts, items, }, st, 80L)
  }
  if total < 92L {
    st.stop("truncated_input")
    return cd_finish({ ..r, facts, items, }, st, 80L)
  }
  if !(data[80] == 0x64 &&
    data[81] == 0x61 &&
    data[82] == 0x74 &&
    data[83] == 0x61) {
    st.stop("invalid")
    return cd_finish({ ..r, facts, items, }, st, 80L)
  }
  let data_size = cd_le64(data, 84)
  let data_declared = match data_size {
    Some(v) => v
    None => {
      st.stop("invalid")
      return cd_finish({ ..r, facts, items, }, st, 80L)
    }
  }
  if data_declared < 12L {
    st.stop("invalid")
    return cd_finish({ ..r, facts, items, }, st, 80L)
  }
  let data_total = data_declared
  let (data_end, data_truncated) = match cd_item_end(80L, data_total, total) {
    Ok(pair) => pair
    Err(_) => {
      st.stop("invalid")
      return cd_finish({ ..r, facts, items, }, st, 80L)
    }
  }
  cd_fact(facts, "data_chunk_size", data_total.to_string())
  cd_fact(facts, "data_bytes", (data_total - 12L).to_string())
  items.push({
    kind: "block",
    offset: 80L,
    size: data_end - 80L,
    fields: [
      { key: "chunk", value: "data", },
      { key: "size", value: data_total.to_string(), },
    ],
    truncated: data_truncated,
  })
  st.add()
  if data_truncated {
    st.stop("truncated_input")
  }
  // 时长：sample_count / dsd_rate（两者都是 DSD 域）
  match sample_count {
    Some(sc) =>
      if dsd_rate > 0L {
        cd_fact(facts, "duration_seconds", cd_fixed(sc, dsd_rate))
      }
    None => ()
  }
  // metadata（ID3v2）位置由 tags 子包读；这里只记
  let mp = match meta_ptr {
    Some(v) => v
    None => -1L
  }
  if mp > 0L && mp < total {
    cd_fact(facts, "metadata_present", "true")
    cd_fact(facts, "metadata_offset", mp.to_string())
  }
  cd_finish({ ..r, facts, items, }, st, data_end)
}

///|
/// DSDIFF：`FRM8` + size u64 BE + `DSD `；子块 tag(4) + size u64 BE + body（奇数补 1）
pub fn parse_dsdiff(
  data : Bytes,
  limits~ : CodecLimits = CodecLimits::default(),
) -> CodecReport {
  let total = data.length().to_int64()
  let r = cd_report("dsdiff", total, limits)
  let st = CdState::new(total, limits)
  let facts = r.facts
  let items = r.items
  if total < 16L {
    st.stop("truncated_input")
    return cd_finish(r, st, total)
  }
  if !(data[0] == 0x46 && data[1] == 0x52 && data[2] == 0x4D && data[3] == 0x38) {
    st.stop("invalid")
    return cd_finish(r, st, 0L)
  }
  let form_size = cd_be64(data, 4)
  cd_fact(facts, "form_type", cd_ascii(data, at=12, len=4))
  cd_fact(
    facts,
    "form_size",
    match form_size {
      Some(v) => v.to_string()
      None => "overflow"
    },
  )
  items.push({
    kind: "block",
    offset: 0L,
    size: 16L,
    fields: [
      { key: "chunk", value: "FRM8", },
      { key: "form", value: cd_ascii(data, at=12, len=4), },
    ],
    truncated: false,
  })
  st.add()
  let mut pos = 16L
  let mut data_bytes = 0L
  let mut dsd_rate = 0L
  let mut channels = 0L
  let mut compression = ""
  let mut version = -1L
  while pos < total {
    if total - pos < 12L {
      st.stop("truncated_input")
      break
    }
    if !st.can_add() {
      break
    }
    let off = pos.to_int()
    let tag = cd_ascii(data, at=off, len=4)
    let size = match cd_be64(data, off + 4) {
      Some(v) => v
      None => {
        st.stop("invalid")
        break
      }
    }
    let (body_end, truncated) = match cd_item_end(pos + 12L, size, total) {
      Ok(pair) => pair
      Err(_) => {
        st.stop("invalid")
        break
      }
    }
    let fields : Array[CodecField] = [{ key: "size", value: size.to_string(), }]
    match tag {
      "FVER" =>
        if size >= 4L && total - pos >= 16L {
          version = cd_be32(data, off + 12)
          cd_fact(
            fields,
            "version",
            "\{version >> 24}.\{(version >> 16) & 0xFF}.\{(version >> 8) & 0xFF}.\{version & 0xFF}",
          )
          cd_fact(fields, "version_raw", "0x" + cd_hex32(version))
        }
      "PROP" =>
        if size >= 4L {
          cd_fact(fields, "prop_type", cd_ascii(data, at=off + 12, len=4))
          // 子块：tag 4 + size u64 BE；只读 FS / CHNL / CMPR / LSCO / ABSS
          let mut sp = pos + 16L
          while sp + 12L <= body_end {
            let soff = sp.to_int()
            let stag = cd_ascii(data, at=soff, len=4)
            let ssize = match cd_be64(data, soff + 4) {
              Some(v) => v
              None => {
                st.stop("invalid")
                break
              }
            }
            let (send, strunc) = match cd_item_end(sp + 12L, ssize, body_end) {
              Ok(pair) => pair
              Err(_) => {
                st.stop("invalid")
                break
              }
            }
            match stag {
              "FS  " =>
                if ssize >= 4L {
                  dsd_rate = cd_be32(data, soff + 12)
                  cd_fact(
                    fields,
                    "dsd_sampling_frequency",
                    dsd_rate.to_string(),
                  )
                  cd_fact(
                    fields,
                    "sampling_frequency",
                    (dsd_rate / 8L).to_string(),
                  )
                }
              "CHNL" =>
                if ssize >= 2L {
                  channels = cd_be16(data, soff + 12)
                  cd_fact(fields, "channels", channels.to_string())
                  // 通道 id：每通道 4 字节
                  let mut ci = 0L
                  let names = StringBuilder()
                  while ci < channels && ci < 32L && ssize >= 2L + ci * 4L + 4L {
                    if ci > 0L {
                      names.write_char(' ')
                    }
                    names.write_string(
                      cd_ascii(data, at=soff + 14 + (ci * 4L).to_int(), len=4),
                    )
                    ci += 1
                  }
                  cd_fact(fields, "channel_ids", names.to_string())
                }
              "CMPR" =>
                if ssize >= 4L {
                  compression = cd_ascii(data, at=soff + 12, len=4)
                  cd_fact(fields, "compression_type", compression)
                  // 压缩名在 type(4) + 0 之后，以 NUL 结尾（可能没有尾 NUL）：读到首个 NUL 或子块末尾
                  if ssize > 5L {
                    let name_max = (ssize - 5L).to_int()
                    let mut nl = 0
                    while nl < name_max && data[soff + 17 + nl] != 0 {
                      nl += 1
                    }
                    cd_fact(
                      fields,
                      "compression_name",
                      cd_ascii(data, at=soff + 17, len=nl),
                    )
                  }
                }
              "LSCO" =>
                if ssize >= 2L {
                  let cfg = cd_be16(data, soff + 12)
                  cd_fact(
                    fields,
                    "loudspeaker_config",
                    if cfg == 0xFFFFL {
                      "undefined"
                    } else {
                      cfg.to_string()
                    },
                  )
                }
              "ABSS" =>
                if ssize >= 8L {
                  cd_fact(
                    fields,
                    "abs_start",
                    "\{cd_be16(data, soff + 12)}h:\{data[soff + 14].to_int()}m:\{data[soff + 15].to_int()}s",
                  )
                }
              _ => st.skipped += 1
            }
            if strunc {
              st.stop("truncated_input")
              break
            }
            // 内层子块同样按奇数长度补 1 字节（与解码器一致）；补齐字节必须落在父边界内
            let padded_sp = if ssize % 2L != 0L { send + 1L } else { send }
            if padded_sp > body_end {
              st.stop("truncated_input")
              break
            }
            sp = padded_sp
          }
        }
      "DSD " | "DST " => {
        data_bytes += size
        if truncated {
          st.stop("truncated_input")
        }
      }
      _ => st.skipped += 1
    }
    items.push({
      kind: "block",
      offset: pos,
      size: body_end - pos,
      fields,
      truncated,
    })
    st.add()
    if st.stop_reason is Some("invalid") {
      break
    }
    // 奇数长度补 1 字节
    let padded = if size % 2L != 0L { body_end + 1L } else { body_end }
    if padded <= pos {
      st.stop("invalid")
      break
    }
    pos = padded
    if truncated {
      break
    }
  }
  cd_fact(
    facts,
    "format_version",
    if version < 0L {
      "unknown"
    } else {
      "\{version >> 24}.\{(version >> 16) & 0xFF}.\{(version >> 8) & 0xFF}.\{version & 0xFF}"
    },
  )
  cd_fact(facts, "compression_type", compression)
  cd_fact(facts, "channels", channels.to_string())
  cd_fact(facts, "dsd_sampling_frequency", dsd_rate.to_string())
  cd_fact(
    facts,
    "sampling_frequency",
    if dsd_rate > 0L {
      (dsd_rate / 8L).to_string()
    } else {
      "unknown"
    },
  )
  cd_fact(facts, "data_bytes", data_bytes.to_string())
  if dsd_rate > 0L && channels > 0L && data_bytes > 0L {
    // 每 DSD 字节 8 位 / 每通道；采样数 = data_bytes * 8 / channels；先比后乘防溢出
    if data_bytes > 9223372036854775807L / 8L {
      cd_fact(facts, "duration_seconds", "overflow")
    } else {
      let samples = data_bytes * 8L / channels
      if samples > 0L {
        cd_fact(facts, "duration_seconds", cd_fixed(samples, dsd_rate))
      }
    }
  }
  cd_finish({ ..r, facts, items, }, st, pos)
}

///|
// amr.mbt — AMR 文件（RFC 3267 NB / RFC 4867 WB）：魔数 `#!AMR\n`（6）或 `#!AMR-WB\n`（9）；多声道变体
// `#!AMR_MC1.0\n`（12）/ `#!AMR-WB_MC1.0\n`（15）只报名字与通道数（+12 / +15 处 u32 LE），不下钻多声道帧。
// 帧头 1 字节：bit7 P · bits6–3 FT · bits2–0 Q；帧大小表（含头字节）NB {13,14,16,18,20,21,27,32,6,1,…} / WB {18,24,33,37,41,47,51,59,61,6,1,…}；
// 每帧 20 ms；码率（NB 4.75…12.2 / WB 6.60…23.85 kbps）只在完整无截断时按帧数加权估算。
// 合成样本经解码器解复用器读回核过。

///|
let cd_amr_nb_size : Array[Int64] = [
  13, 14, 16, 18, 20, 21, 27, 32, 6, 1, 1, 1, 1, 1, 1, 1,
]

///|
let cd_amr_wb_size : Array[Int64] = [
  18, 24, 33, 37, 41, 47, 51, 59, 61, 6, 1, 1, 1, 1, 1, 1,
]

///|
let cd_amr_nb_kbps : Array[Int64] = [
  475, 515, 590, 670, 740, 795, 1020, 1220, 0, 0, 0, 0, 0, 0, 0, 0,
]

///|
let cd_amr_wb_kbps : Array[Int64] = [
  660, 885, 1265, 1425, 1585, 1825, 1985, 2305, 2385, 0, 0, 0, 0, 0, 0, 0,
]

///|
fn cd_amr_kbps_100(kbps : Array[Int64], ft : Int64) -> Int64 {
  if ft >= 0L && ft < 16L {
    kbps[ft.to_int()]
  } else {
    0L
  }
}

///|
fn cd_amr_frame_name(ft : Int64, wb : Bool) -> String {
  let speech_max = if wb { 8L } else { 7L }
  let sid = if wb { 9L } else { 8L }
  if ft <= speech_max {
    "speech"
  } else if ft == sid {
    "sid"
  } else if ft >= 10L && ft <= 13L {
    "reserved"
  } else if ft == 14L {
    "reserved"
  } else if ft == 15L {
    "no_data"
  } else {
    "unknown"
  }
}

///|
pub fn parse_amr(
  data : Bytes,
  limits~ : CodecLimits = CodecLimits::default(),
) -> CodecReport {
  let total = data.length().to_int64()
  let n = data.length()
  let wb = n >= 9 && data[0:9] == b"#!AMR-WB\n"[:]
  let mc = (n >= 12 && data[0:12] == b"#!AMR_MC1.0\n"[:]) ||
    (n >= 15 && data[0:15] == b"#!AMR-WB_MC1.0\n"[:])
  let wb_mc = n >= 15 && data[0:15] == b"#!AMR-WB_MC1.0\n"[:]
  let kind = if wb || wb_mc { "amr_wb" } else { "amr_nb" }
  let r = cd_report(kind, total, limits)
  let st = CdState::new(total, limits)
  let facts = r.facts
  let magic_len = if mc {
    if wb_mc {
      15
    } else {
      12
    }
  } else if wb {
    9
  } else {
    6
  }
  let magic_band = if wb || wb_mc { "#!AMR-WB" } else { "#!AMR" }
  let magic_mc = if mc { "_MC1.0" } else { "" }
  cd_fact(facts, "magic", magic_band + magic_mc + "\\n")
  cd_fact(facts, "band", if wb || wb_mc { "wideband" } else { "narrowband" })
  cd_fact(facts, "sample_rate", if wb || wb_mc { "16000" } else { "8000" })
  if mc {
    let ch_off = if wb_mc { 15 } else { 12 }
    if total >= ch_off.to_int64() + 4L {
      cd_fact(facts, "multichannel", "true")
      cd_fact(facts, "channels", cd_le32(data, ch_off).to_string())
      // 多声道帧格式（帧头 + 子帧流）不在本包范围：只报到魔数
      cd_fact(facts, "frame_chain", "not_parsed_multichannel")
      return cd_finish(r, st, ch_off.to_int64() + 4L)
    }
    st.stop("truncated_input")
    return cd_finish(r, st, total)
  }
  cd_fact(facts, "channels", "1")
  let items = r.items
  let sizes = if wb { cd_amr_wb_size } else { cd_amr_nb_size }
  let kbps = if wb { cd_amr_wb_kbps } else { cd_amr_nb_kbps }
  let speech_max = if wb { 8L } else { 7L }
  let mut pos = magic_len.to_int64()
  let mut frames = 0L
  let mut speech_frames = 0L
  let mut sid_frames = 0L
  let mut no_data_frames = 0L
  let mut bits_total = 0L
  let mut first_ft = -1L
  let mut last_ft = -1L
  while pos < total {
    if !st.can_add() {
      break
    }
    let off = pos.to_int()
    let b = data[off].to_int64()
    let ft = (b >> 3) & 0xF
    let quality = b & 0x7L
    // 解码器探测要求：bit2 置位、bit1–0 为 0 才是有效帧头
    let valid_header = (quality & 0x4L) == 0x4L && (quality & 0x3L) == 0L
    let size = if ft <= 15L { sizes[ft.to_int()] } else { 1L }
    let (elem_end, truncated) = match cd_item_end(pos, size, total) {
      Ok(pair) => pair
      Err(_) => {
        st.stop("invalid")
        break
      }
    }
    let fields : Array[CodecField] = [
      { key: "ft", value: ft.to_string(), },
      { key: "frame_type", value: cd_amr_frame_name(ft, wb), },
      { key: "size", value: size.to_string(), },
      { key: "quality_bits", value: quality.to_string(), },
      {
        key: "header_valid",
        value: if valid_header {
          "true"
        } else {
          "false"
        },
      },
    ]
    let k = cd_amr_kbps_100(kbps, ft)
    if k > 0L {
      cd_fact(fields, "kbps", cd_fixed(k, 100L))
    }
    items.push({
      kind: "frame",
      offset: pos,
      size: elem_end - pos,
      fields,
      truncated,
    })
    st.add()
    frames += 1
    if first_ft < 0L {
      first_ft = ft
    }
    last_ft = ft
    if ft <= speech_max {
      speech_frames += 1
    } else if ft == speech_max + 1L {
      sid_frames += 1
    } else if ft == 15L {
      no_data_frames += 1
    }
    bits_total = bits_total + size * 8L
    if !valid_header {
      st.stop("invalid")
      break
    }
    if ft >= 10L && ft <= 14L {
      // 保留 FT：解码器按 1 字节处理，本包如实标出并停（不猜）
      st.stop("invalid")
      break
    }
    if truncated {
      st.stop("truncated_input")
      break
    }
    pos = elem_end
  }
  cd_fact(facts, "frames", frames.to_string())
  cd_fact(facts, "speech_frames", speech_frames.to_string())
  cd_fact(facts, "sid_frames", sid_frames.to_string())
  cd_fact(facts, "no_data_frames", no_data_frames.to_string())
  cd_fact(facts, "duration_ms", (frames * 20L).to_string())
  cd_fact(facts, "first_ft", first_ft.to_string())
  cd_fact(facts, "last_ft", last_ft.to_string())
  cd_fact(facts, "payload_bytes", (total - magic_len.to_int64()).to_string())
  // 码率估算只在完整无截断时给：bits / (frames × 20 ms) = bits × 50 / frames bps
  if st.stop_reason is None && frames > 0L && pos == total {
    if bits_total < 9223372036854775807L / 50L {
      let bps = bits_total * 50L / frames
      cd_fact(facts, "estimated_bitrate_bps", bps.to_string())
    } else {
      cd_fact(facts, "estimated_bitrate_bps", "overflow")
    }
  } else {
    cd_fact(facts, "estimated_bitrate_bps", "unknown")
  }
  cd_finish({ ..r, facts, items, }, st, pos)
}

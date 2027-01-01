///|
// ape.mbt — Monkey's Audio 文件头（`.ape`）：`MAC ` + version u16 LE（解码器接受 3800–3990；超出 → invalid，不猜）。
// ≥ 3980：descriptor（52 B：padding / descriptorlength / headerlength / seektablelength / wavheaderlength / audiodatalength /
// audiodatalength_high / wavtaillength / md5）+ 头 24 B（compressiontype / formatflags / blocksperframe / finalframeblocks /
// totalframes / bps / channels / samplerate）+ seek 表；< 3980：旧头 24 B，bps 由 formatflags 决定。
// 压缩等级名（1000 Fast … 5000 Insane）取自公开规范，解码器不映射名字。合成样本经解码器解复用器读回核过。

///|
fn cd_ape_level(v : Int64) -> String {
  match v {
    1000 => "Fast"
    2000 => "Normal"
    3000 => "High"
    4000 => "Extra High"
    5000 => "Insane"
    _ => "unknown"
  }
}

///|
pub fn parse_ape(
  data : Bytes,
  limits~ : CodecLimits = CodecLimits::default(),
) -> CodecReport {
  let total = data.length().to_int64()
  let r = cd_report("ape", total, limits)
  let st = CdState::new(total, limits)
  let facts = r.facts
  if total < 6L {
    st.stop("truncated_input")
    return cd_finish(r, st, total)
  }
  if !(data[0] == 0x4D && data[1] == 0x41 && data[2] == 0x43 && data[3] == 0x20) {
    st.stop("invalid")
    return cd_finish(r, st, 0L)
  }
  let version = cd_le16(data, 4)
  cd_fact(facts, "version", version.to_string())
  cd_fact(facts, "version_text", "\{version / 1000}.\{(version % 1000) / 10}")
  if version < 3800L || version > 3990L {
    st.stop("invalid")
    return cd_finish(r, st, 6L)
  }
  let items = r.items
  let mut pos = 0L
  if version >= 3980L {
    if total < 58L {
      st.stop("truncated_input")
      return cd_finish(r, st, total)
    }
    let descriptor_length = cd_le32(data, 8)
    let header_length = cd_le32(data, 12)
    let seektable_length = cd_le32(data, 16)
    let wavheader_length = cd_le32(data, 20)
    let audio_length = cd_le32(data, 24)
    let audio_length_high = cd_le32(data, 28)
    let wavtail_length = cd_le32(data, 32)
    cd_fact(facts, "padding", cd_le16(data, 6).to_string())
    cd_fact(facts, "descriptor_length", descriptor_length.to_string())
    cd_fact(facts, "header_length", header_length.to_string())
    cd_fact(facts, "seektable_length", seektable_length.to_string())
    cd_fact(facts, "wavheader_length", wavheader_length.to_string())
    // 64 位音频长度：高 32 位先比上限再合成
    let audio_total = if audio_length_high == 0L {
      audio_length
    } else if audio_length_high <= 0x7FFFFFFFL &&
      audio_length_high * 4294967296L <= 9223372036854775807L - audio_length {
      audio_length_high * 4294967296L + audio_length
    } else {
      -1L
    }
    cd_fact(
      facts,
      "audio_data_length",
      if audio_total < 0L {
        "overflow"
      } else {
        audio_total.to_string()
      },
    )
    cd_fact(facts, "wavtail_length", wavtail_length.to_string())
    let md5 = StringBuilder()
    for i in 0..<16 {
      let b = data[36 + i].to_int()
      let hex = "0123456789abcdef"
      match hex.get_char((b >> 4) & 0xF) {
        Some(c) => md5.write_char(c)
        None => ()
      }
      match hex.get_char(b & 0xF) {
        Some(c) => md5.write_char(c)
        None => ()
      }
    }
    cd_fact(facts, "md5", md5.to_string())
    // descriptor_length 是整个描述符（含 `MAC ` + version）的长度，规范值 52；解码器对 > 52 的部分跳过
    if descriptor_length < 52L || descriptor_length > total {
      st.stop("invalid")
      return cd_finish(r, st, 58L)
    }
    pos = descriptor_length
    if total - pos < 24L {
      st.stop("truncated_input")
      return cd_finish(r, st, pos)
    }
    let hoff = pos.to_int()
    let ctype = cd_le16(data, hoff)
    let fflags = cd_le16(data, hoff + 2)
    let blocks_per_frame = cd_le32(data, hoff + 4)
    let final_blocks = cd_le32(data, hoff + 8)
    let total_frames = cd_le32(data, hoff + 12)
    let bps = cd_le16(data, hoff + 16)
    let channels = cd_le16(data, hoff + 18)
    let sample_rate = cd_le32(data, hoff + 20)
    cd_fact(facts, "compression_type", ctype.to_string())
    cd_fact(facts, "compression_level", cd_ape_level(ctype))
    cd_fact(facts, "format_flags", "0x" + cd_hex32(fflags))
    cd_fact(facts, "blocks_per_frame", blocks_per_frame.to_string())
    cd_fact(facts, "final_frame_blocks", final_blocks.to_string())
    cd_fact(facts, "total_frames", total_frames.to_string())
    cd_fact(facts, "bits_per_sample", bps.to_string())
    cd_fact(facts, "channels", channels.to_string())
    cd_fact(facts, "sample_rate", sample_rate.to_string())
    cd_ape_duration(
      facts, blocks_per_frame, final_blocks, total_frames, sample_rate,
    )
    // seek 表：每条 u32；条目数 = seektable_length / 4（与解码器一致：不等于 total_frames 时只记，不改）
    let seek_entries = seektable_length / 4L
    cd_fact(facts, "seektable_entries", seek_entries.to_string())
    cd_fact(
      facts,
      "seektable_matches_frames",
      if seek_entries == total_frames {
        "true"
      } else {
        "false"
      },
    )
    // seek 表原值（有界，≤ max_items）
    let seek_start = pos + 24L
    let mut i = 0L
    while i < seek_entries && seek_start + i * 4L + 4L <= total {
      if !st.can_add() {
        break
      }
      let v = cd_le32(data, (seek_start + i * 4L).to_int())
      let fields : Array[CodecField] = [
        { key: "offset", value: v.to_string(), },
      ]
      items.push({
        kind: "block",
        offset: seek_start + i * 4L,
        size: 4L,
        fields,
        truncated: false,
      })
      st.add()
      i += 1
    }
    pos = seek_start + seektable_length
  } else {
    // 旧版（3800–3970）
    if total < 30L {
      st.stop("truncated_input")
      return cd_finish(r, st, total)
    }
    let ctype = cd_le16(data, 6)
    let fflags = cd_le16(data, 8)
    let channels = cd_le16(data, 10)
    let sample_rate = cd_le32(data, 12)
    let wavheader_length = cd_le32(data, 16)
    let wavtail_length = cd_le32(data, 20)
    let total_frames = cd_le32(data, 24)
    let final_blocks = cd_le32(data, 28)
    let bps = if (fflags & 0x1L) != 0L {
      8L
    } else if (fflags & 0x8L) != 0L {
      24L
    } else {
      16L
    }
    cd_fact(facts, "compression_type", ctype.to_string())
    cd_fact(facts, "compression_level", cd_ape_level(ctype))
    cd_fact(facts, "format_flags", "0x" + cd_hex32(fflags))
    cd_fact(facts, "channels", channels.to_string())
    cd_fact(facts, "sample_rate", sample_rate.to_string())
    cd_fact(facts, "wavheader_length", wavheader_length.to_string())
    cd_fact(facts, "wavtail_length", wavtail_length.to_string())
    cd_fact(facts, "total_frames", total_frames.to_string())
    cd_fact(facts, "final_frame_blocks", final_blocks.to_string())
    cd_fact(facts, "bits_per_sample", bps.to_string())
    cd_fact(facts, "blocks_per_frame", "unknown")
    cd_ape_duration(facts, 0L, final_blocks, total_frames, sample_rate)
    pos = 32L
    if (fflags & 0x4L) != 0L {
      pos += 4L
    }
    if (fflags & 0x10L) != 0L {
      if total - pos < 4L {
        st.stop("truncated_input")
        return cd_finish(r, st, pos)
      }
      let seektable_length = cd_le32(data, pos.to_int()) * 4L
      cd_fact(facts, "seektable_length", seektable_length.to_string())
      pos += 4L
    }
  }
  if pos > total {
    st.stop("truncated_input")
    return cd_finish(r, st, total)
  }
  cd_fact(facts, "audio_offset", pos.to_string())
  cd_finish({ ..r, facts, items, }, st, pos)
}

///|
/// 总样本数 = (total_frames − 1) × blocks_per_frame + final_frame_blocks；旧版 blocks_per_frame 未知 → 不给时长
fn cd_ape_duration(
  facts : Array[CodecField],
  blocks_per_frame : Int64,
  final_blocks : Int64,
  total_frames : Int64,
  sample_rate : Int64,
) -> Unit {
  if blocks_per_frame <= 0L || total_frames <= 0L || sample_rate <= 0L {
    cd_fact(facts, "duration_seconds", "unknown")
    return
  }
  let main = match
    cd_add((total_frames - 1L) * blocks_per_frame, final_blocks) {
    // 先比后乘：(total_frames − 1) * blocks_per_frame 可能溢出，用除法预检
    Some(v) => v
    None => {
      cd_fact(facts, "duration_seconds", "overflow")
      return
    }
  }
  cd_fact(facts, "total_samples", main.to_string())
  cd_fact(facts, "duration_seconds", cd_fixed(main, sample_rate))
}

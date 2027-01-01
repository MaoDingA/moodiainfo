///|
// pgs.mbt — Blu-ray Presentation Graphic Stream（`.sup`）：`PG` + PTS u32 BE + DTS u32 BE（90 kHz），之后段
// segment_type u8 + segment_size u16 BE + body；类型 0x16 PCS / 0x17 WDS / 0x14 PDS / 0x15 ODS / 0x80 END。
// 一个显示单元 = 若干段直到 END；PCS 载荷 ≥ 11 B 读 video_width / video_height / frame_rate_code / composition_number /
// composition_state / object_count。段越界 → truncated_input；非 PG 起头 → invalid。合成样本经解码器解复用器读回核过。

///|
fn cd_pgs_seg_name(t : Int64) -> String {
  match t {
    0x16 => "PCS"
    0x17 => "WDS"
    0x14 => "PDS"
    0x15 => "ODS"
    0x80 => "END"
    _ => "unknown"
  }
}

///|
fn cd_pgs_state(s : Int64) -> String {
  match (s >> 6) & 0x3 {
    0 => "normal"
    1 => "acquisition_point"
    2 => "epoch_start"
    _ => "epoch_continue"
  }
}

///|
pub fn parse_pgs(
  data : Bytes,
  limits~ : CodecLimits = CodecLimits::default(),
) -> CodecReport {
  let total = data.length().to_int64()
  let r = cd_report("pgs", total, limits)
  let st = CdState::new(total, limits)
  let facts = r.facts
  let items = r.items
  let mut pos = 0L
  let mut units = 0L
  let mut pcs = 0L
  let mut wds = 0L
  let mut pds = 0L
  let mut ods = 0L
  let mut ends = 0L
  let mut first_pts = -1L
  let mut last_pts = -1L
  let mut width = -1L
  let mut height = -1L
  let mut frc = -1L
  while pos < total {
    if total - pos < 13L {
      st.stop("truncated_input")
      break
    }
    if !st.can_add() {
      break
    }
    let uoff = pos.to_int()
    if !(data[uoff] == 0x50 && data[uoff + 1] == 0x47) {
      st.stop("invalid")
      break
    }
    let pts = cd_be32(data, uoff + 2)
    let dts = cd_be32(data, uoff + 6)
    let unit_fields : Array[CodecField] = [
      { key: "pts", value: pts.to_string(), },
      { key: "dts", value: dts.to_string(), },
      { key: "pts_seconds", value: cd_fixed(pts, 90000L), },
    ]
    let seg_names = StringBuilder()
    let mut seg_count = 0
    let unit_start = pos
    pos += 10L
    let mut unit_size = 10L
    let mut unit_end_seen = false
    let mut pcs_fields = ""
    while pos < total {
      if total - pos < 3L {
        st.stop("truncated_input")
        break
      }
      let soff = pos.to_int()
      let stype = data[soff].to_int64()
      let ssize = cd_be16(data, soff + 1)
      // 段允许零长度（END 段 size=0）；只查上界
      let send_declared = pos + 3L + ssize
      let strunc = send_declared > total
      let send = if strunc { total } else { send_declared }
      if seg_count > 0 {
        seg_names.write_char(' ')
      }
      seg_names.write_string("\{cd_pgs_seg_name(stype)}:\{ssize}")
      seg_count += 1
      match stype {
        0x16 => {
          pcs += 1
          if ssize >= 11L && total - pos >= 14L {
            width = cd_be16(data, soff + 3)
            height = cd_be16(data, soff + 5)
            frc = data[soff + 7].to_int64()
            let comp = cd_be16(data, soff + 8)
            let state = data[soff + 10].to_int64()
            // 载荷 +8 palette_update_flag、+9 palette_id、+10 object_count（段头 3 字节起算）
            let palette_id = data[soff + 12].to_int64()
            let objs = data[soff + 13].to_int64()
            pcs_fields = "video_width=\{width} video_height=\{height} frame_rate_code=\{frc} composition_number=\{comp} composition_state=\{cd_pgs_state(state)} palette_id=\{palette_id} object_count=\{objs}"
          }
        }
        0x17 => wds += 1
        0x14 => pds += 1
        0x15 => ods += 1
        0x80 => {
          ends += 1
          unit_end_seen = true
        }
        _ => st.skipped += 1
      }
      unit_size += send - pos
      pos = send
      if strunc {
        st.stop("truncated_input")
        break
      }
      if unit_end_seen {
        break
      }
    }
    cd_fact(unit_fields, "segments", seg_names.to_string())
    items.push({
      kind: "display_unit",
      offset: unit_start,
      size: unit_size,
      fields: unit_fields,
      truncated: st.stop_reason is Some("truncated_input") && !unit_end_seen,
    })
    st.add()
    units += 1
    if first_pts < 0L {
      first_pts = pts
    }
    last_pts = pts
    if pcs_fields != "" && pcs == 1L {
      for kv in pcs_fields.split(" ").collect() {
        let kvs = kv.to_owned()
        let i = cd_find_char(kvs, '=')
        if i is Some(idx) {
          cd_fact(facts, kvs[0:idx].to_owned(), kvs[idx + 1:].to_owned())
        }
      }
    }
    if st.stop_reason is Some(_) {
      break
    }
  }
  cd_fact(facts, "display_units", units.to_string())
  cd_fact(facts, "pcs_segments", pcs.to_string())
  cd_fact(facts, "wds_segments", wds.to_string())
  cd_fact(facts, "pds_segments", pds.to_string())
  cd_fact(facts, "ods_segments", ods.to_string())
  cd_fact(facts, "end_segments", ends.to_string())
  cd_fact(facts, "first_pts", first_pts.to_string())
  cd_fact(facts, "last_pts", last_pts.to_string())
  if width < 0L {
    cd_fact(facts, "video_width", "unknown")
    cd_fact(facts, "video_height", "unknown")
    cd_fact(facts, "frame_rate_code", "unknown")
  }
  cd_finish({ ..r, facts, items, }, st, pos)
}

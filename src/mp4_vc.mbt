// mp4_vc.mbt — MP4/MOV 视觉条目的 avcC / hvcC 配置盒 → 可证的位深 / 色度 / 缺失尺寸 / VUI 明确色彩。
//
// 口径：只补空、不覆盖容器已写值——条目里的宽高非 0 就不动；colr 盒（nclc / nclx）给了颜色就不借 VUI；
// colr 损坏（colr_bad）也不借 VUI 恢复。解析入口与 MKV CodecPrivate 同一套（avc_parse_config / hevc_parse_config，只读复用），
// 不改时长 / 帧率。配置盒与条目类型要匹配：原定四种 avc1 / avc3 只认 avcC，hvc1 / hev1 只认 hvcC（avc2 / avc4 缺依据不接）；
// av01 只认 av1C（mp4av1_1，记录体交给 av1_parse_config，只补位深 / 色度 / 序列头明确写了的色彩，不拿最大尺寸当显示尺寸）；
// 同类第二张先用有界比较证同一张（含盒头），证不了 → vc_conflict；同类可辨的坏盒（声明小于头 / 缺扩展头 / 扩展高位 / 嵌套 size=0 /
// 声明越过条目尾）不分先后一律 vc_conflict——不能只停遍历而保留在前的合法值。VP9 不接；AV1 见下（av01 ↔ av1C）。

///|
/// 子盒区 [start, end) 里找与条目类型匹配的配置盒（avcC / hvcC）。头一律 iso_box_header，声明先和条目剩余量比；
/// 类型只从本盒自己的头读。同类坏盒（头 None / 嵌套 size=0 / 越条目尾）→ 走到停并记 vc_conflict（粘性，不分先后）；
/// 同类第二张：原始字节（含盒头，有界 iso_stts_compare_cap）可证相同才沿用，不同 → vc_conflict。
/// 不匹配条目类型的配置盒（如 hvc1 下的 avcC、拼错的 avvC）与无关子盒：坏也只停遍历，不算冲突。
fn iso_parse_entry_vc(
  data : Bytes,
  start : Int32,
  end : Int32,
  codec : String,
  info : MdiaInfo,
) -> Unit {
  let want : Int32 = if codec == "avc1" || codec == "avc3" {
    1
  } else if codec == "hvc1" || codec == "hev1" {
    2
  } else if codec == "av01" {
    // AV1：av01 条目只认 av1C（mp4av1_1；记录体 ≥ 4 字节交给 av1_parse_config，见 mp4_av1.mbt）
    3
  } else {
    0
  }
  if want == 0 {
    return
  }
  let end64 = end.to_int64()
  let mut cp = start
  while cp + 8 <= end {
    let sz_field = iso_uint(data, cp, 4)
    let typ = iso_fourcc(data, cp + 4)
    let is_vc = (want == 1 && typ == "avcC") ||
      (want == 2 && typ == "hvcC") ||
      (want == 3 && typ == "av1C")
    // 独立场声明 fiel：这里只用于子盒链走查（field_count 由 iso_parse_entry_fiel 对所有视觉条目读，mp4_vc.mbt）
    let mut stop = false
    match iso_box_header(data, cp, length=end64) {
      None => {
        // 头非法：声明小于 8 / 缺扩展头 / 扩展高位——同类可辨就是冲突；子盒链走不完（mp4_avc_scan1）
        if is_vc {
          info.vc_conflict = true
        }
        info.vc_chain_bad = true
        stop = true
      }
      Some((hdr, sz)) =>
        if sz_field == 0L || sz > end64 - cp.to_int64() {
          // 嵌套 size=0 / 声明越过条目尾：同类可辨就是冲突；子盒链走不完（mp4_avc_scan1）
          if is_vc {
            info.vc_conflict = true
          }
          info.vc_chain_bad = true
          stop = true
        } else {
          let cend = cp.to_int64() + sz
          if typ == "fiel" {
            // fiel 体 2 字节：field_count、detail；体不足 2 字节不读
            let fb = cp + hdr.to_int()
            if fb + 2 <= cend.to_int() {
              info.fiel_fields = data[fb].to_int()
            }
          }
          if is_vc {
            let declared_len = sz
            if info.vc_seen {
              if declared_len != info.vc_len ||
                !iso_stts_same_bytes(data, info.vc_at, cp, declared_len) {
                info.vc_conflict = true
              }
            } else {
              info.vc_seen = true
              info.vc_at = cp
              info.vc_len = declared_len
              let body = cp + hdr.to_int()
              let body_len = (cend - body.to_int64()).to_int()
              // 先核体范围（起点 + 长度恰到盒尾）再复制
              if body_len >= 0 && body.to_int64() + body_len.to_int64() == cend {
                let cp_bytes = data[body:body + body_len].to_owned()
                if want == 1 {
                  match avc_parse_config(cp_bytes) {
                    Some(a) => {
                      info.vc_bit_depth = a.bit_depth
                      info.vc_chroma = a.chroma
                      info.vc_width = a.width
                      info.vc_height = a.height
                      let (sw, sh) = vc_stored_dims(
                        a.stored_width,
                        a.stored_height,
                        a.width,
                        a.height,
                      )
                      info.vc_stored_width = sw
                      info.vc_stored_height = sh
                      // 编码档位原值（mp4_facts.mbt 换规范名）
                      info.vc_profile = a.profile_idc
                      info.vc_constraints = a.constraint_flags
                      info.vc_level = a.level_idc
                      // SPS 的 max_num_ref_frames 原值（avc_parse_config 已读）
                      info.vc_ref_frames = a.ref_frames
                      // 1.3：PPS 的 entropy_coding_mode_flag（avc_parse_config 逐条 PPS 读，多条一致才给）
                      info.vc_cabac = match a.cabac {
                        Some(true) => 1
                        Some(false) => 0
                        None => -1
                      }
                      // 扫描类型（mp4_avc_scan1）：同一可信 avcC 的 SPS frame_mbs_only_flag=1 才记「只含帧」；=0 可能 MBAFF / PAFF 不记
                      if a.frame_only is Some(true) {
                        info.vc_frame_only = true
                      }
                      // VUI 明确写了 video_signal_type（full_range 为 Some）才算；代码 2（未指定）在 avc.mbt 记成 -2，不当明确
                      if a.full_range is Some(_) {
                        info.vc_vui = true
                        info.vc_primaries = if a.primaries >= 0 {
                          a.primaries
                        } else {
                          -1
                        }
                        info.vc_transfer = if a.transfer >= 0 {
                          a.transfer
                        } else {
                          -1
                        }
                        info.vc_matrix = if a.matrix >= 0 {
                          a.matrix
                        } else {
                          -1
                        }
                        info.vc_full_range = a.full_range
                      }
                    }
                    None => ()
                  }
                } else if want == 2 {
                  match hevc_parse_config(cp_bytes) {
                    Some(h) => {
                      info.vc_bit_depth = h.bit_depth
                      info.vc_chroma = h.chroma
                      info.vc_width = h.width
                      info.vc_height = h.height
                      // 编码档位原值（mp4_facts.mbt 换规范名）
                      info.vc_profile = h.profile_idc
                      info.vc_level = h.level_idc
                      info.vc_tier = if h.tier { 1 } else { 0 }
                      info.vc_compat_rext = h.compat_rext
                      // VUI 的 field_seq_flag = 0 是逐行（与 avcC 分支的 frame_mbs_only_flag 同口径，组装处只认 hvc1 / hev1 + 首条目 + 可信）
                      if h.field_seq is Some(false) {
                        info.vc_frame_only = true
                      }
                      // VUI 明确写了 video_signal_type（与 avcC 分支同口径：范围必有，三个代码只在描述存在时给）
                      match h.vui {
                        None => ()
                        Some(v) => {
                          info.vc_vui = true
                          info.vc_primaries = if v.primaries >= 0 {
                            v.primaries
                          } else {
                            -1
                          }
                          info.vc_transfer = if v.transfer >= 0 {
                            v.transfer
                          } else {
                            -1
                          }
                          info.vc_matrix = if v.matrix >= 0 {
                            v.matrix
                          } else {
                            -1
                          }
                          info.vc_full_range = Some(v.full_range)
                        }
                      }
                    }
                    None => ()
                  }
                } else {
                  iso_apply_av1c(info, cp_bytes)
                }
              }
            }
          }
          cp = cend.to_int()
        }
    }
    if stop {
      return
    }
  }
  // 子盒链须恰好走到条目尾（尾随不足 8 字节的残段 = 走不完；mp4_avc_scan1 只用于扫描类型，不影响其它字段的既有借用）
  if cp != end {
    info.vc_chain_bad = true
  }
}

///|
/// 视觉条目子盒区里的 fiel 盒（QuickTime 的独立场声明）：体 2 字节 = field_count、detail；field_count 1 逐行 / 2 隔行。
/// 只记第一个 fiel 的 field_count（体不足 2 字节不读）；组装处按它优先于 SPS 给扫描类型。子盒头非法 / 声明越过条目尾就停。
fn iso_parse_entry_fiel(
  data : Bytes,
  start : Int32,
  end : Int32,
  info : MdiaInfo,
) -> Unit {
  let end64 = end.to_int64()
  let mut cp = start
  while cp + 8 <= end {
    match iso_box_header(data, cp, length=end64) {
      None => return
      Some((hdr, sz)) => {
        if sz < hdr || cp.to_int64() + sz > end64 {
          return
        }
        if iso_fourcc(data, cp + 4) == "fiel" {
          let fb = cp + hdr.to_int()
          if (fb + 2).to_int64() <= cp.to_int64() + sz {
            info.fiel_fields = data[fb].to_int()
            return
          }
        }
        cp = (cp.to_int64() + sz).to_int()
      }
    }
  }
}

///|
/// 配置盒可证、stsd 可信、首条目确实被样本使用时给 SPS 显示尺寸（条目没写宽高时才用，调用处决定）；冲突 / 损坏 / 没解析到 → (0, 0)。

///|
/// 配置盒可证、stsd 可信、首条目确实被样本使用时给 SPS 编码尺寸（与显示尺寸相同 → None）；其余 (None, None)。
fn iso_vc_stored(info : MdiaInfo, desc_ok : Bool) -> (Int32?, Int32?) {
  if !desc_ok || !iso_stsd_trusted(info) || info.vc_conflict || !info.vc_seen {
    (None, None)
  } else {
    (info.vc_stored_width, info.vc_stored_height)
  }
}

///|
fn iso_vc_size(info : MdiaInfo, desc_ok : Bool) -> (Int32, Int32) {
  if !desc_ok || !iso_stsd_trusted(info) || info.vc_conflict || !info.vc_seen {
    (0, 0)
  } else {
    (info.vc_width, info.vc_height)
  }
}

///|
/// 配置盒可证、stsd 可信、首条目确实被样本使用（与颜色同一道描述选择）时给位深；冲突 / 损坏 / 没解析到 → None。
fn iso_vc_bit_depth(info : MdiaInfo, desc_ok : Bool) -> Int32? {
  if !desc_ok ||
    !iso_stsd_trusted(info) ||
    info.vc_conflict ||
    !info.vc_seen ||
    info.vc_bit_depth < 1 {
    None
  } else {
    Some(info.vc_bit_depth)
  }
}

///|
/// 色度：复用 MKV 的代码映射（0 单色 / 1 4:2:0 / 2 4:2:2 / 3 4:4:4）。
fn iso_vc_chroma(info : MdiaInfo, desc_ok : Bool) -> ChromaFormat? {
  if !desc_ok ||
    !iso_stsd_trusted(info) ||
    info.vc_conflict ||
    !info.vc_seen ||
    info.vc_chroma < 0 {
    None
  } else {
    mkv_chroma_format(info.vc_chroma)
  }
}

///|
/// 颜色：容器 colr 优先（含 colr 损坏时不借 VUI）；没有 colr 且配置盒 VUI 明确写了 video_signal_type 才给 VUI 的 H.273 代码。
fn iso_track_colour(info : MdiaInfo, desc_ok : Bool) -> ColorInfo? {
  let c = iso_colour_info(info, desc_ok)
  if c is Some(_) {
    return c
  }
  if info.colr_bad ||
    info.colr_seen ||
    !desc_ok ||
    !iso_stsd_trusted(info) ||
    info.vc_conflict ||
    !info.vc_vui {
    return None
  }
  let primaries = if info.vc_primaries >= 0 {
    Some(info.vc_primaries)
  } else {
    None
  }
  let transfer = if info.vc_transfer >= 0 {
    Some(info.vc_transfer)
  } else {
    None
  }
  let matrix = if info.vc_matrix >= 0 { Some(info.vc_matrix) } else { None }
  let full_range = info.vc_full_range
  if primaries is None &&
    transfer is None &&
    matrix is None &&
    full_range is None {
    None
  } else {
    Some({ primaries, transfer, matrix, full_range, })
  }
}

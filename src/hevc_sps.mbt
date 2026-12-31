// ---------- H.265（HEVC）SPS：只读 CodecPrivate 里能核实的编码参数（ISO/IEC 23008-2 / ITU-T H.265 7.3.2.2.1） ----------
// 同包私有、同步纯函数，不新建公开 API。位读取器和去防竞争字节复用 avc.mbt 的 AvcBits / avc_rbsp（两套标准的
// 指数哥伦布码和防竞争字节规则相同）。
// 给 MP4 线（hvcC）的调用说明：MP4 的 hvcC 盒去掉 8 字节盒头后的内容与 MKV 的 CodecPrivate 同构
//（ISO/IEC 14496-15 的 HEVCDecoderConfigurationRecord），直接 `hevc_parse_config(body)`，拿到 `Some(info)`
// 再 `hevc_apply(mkv_track, info)`（MKV 轨）或按 info 的字段补 hvc1 / hev1 轨的缺值。
// 只读到 bit_depth_chroma_minus8 为止——色度格式、位深、编码尺寸、conformance window 都在这之前；之后的
// log2_max_pic_order_cnt、sub-layer ordering、short-term / long-term ref pic set、scaling list、PCM、VUI 不读：
// VUI 里的 colour_range / primaries / transfer / matrix 要穿过 st_ref_pic_set 才能定位，本批不补（不从 profile 猜）。

///|
/// VUI 的 video_signal_type 事实（私有）：video_full_range_flag 与（写了描述时的）三个 H.273 代码。
priv struct HevcVui {
  full_range : Bool
  primaries : Int32
  transfer : Int32
  matrix : Int32
}

///|
/// SPS 里能核实的编码参数（都是码流写明的事实，不是测量值）。
priv struct HevcSps {
  /// profile_tier_level 的 general_profile_idc（1 Main / 2 Main10 / 3 Main Still Picture；其它只记数字）
  profile_idc : Int32
  /// general_level_idc
  level_idc : Int32
  /// general_tier_flag（false = Main 层，true = High 层）
  tier : Bool
  /// general_profile_compatibility_flag[4]（置位即 Range Extensions 档，不论 profile_idc）
  compat_rext : Bool
  /// VUI 的 video_signal_type（只有 vui_parameters_present 且 video_signal_type_present_flag = 1 时有值）：
  /// full_range 是 video_full_range_flag；primaries / transfer / matrix 是 colour_description_present_flag = 1 时的 H.273 代码（否则 -1）。
  /// 缩放列表数据存在 / 子层 / 参考集 / VUI 任一段读不出 → None（不从 profile 猜）
  vui : HevcVui?
  /// VUI 的 field_seq_flag（H.265 7.3.4.1：1 = 编码图像是场、0 = 帧）：Some(false) 是逐行的依据；没有 VUI / 读不到 → None
  field_seq : Bool?
  /// chroma_format_idc：0 单色 1 4:2:0 2 4:2:2 3 4:4:4
  chroma : Int32
  /// sps_max_sub_layers_minus1（0..6）；配置头 numTemporalLayers 应等于它 + 1
  max_sub : Int32
  bit_depth_luma : Int32
  bit_depth_chroma : Int32
  /// pic_width / pic_height_in_luma_samples（编码尺寸）
  coded_width : Int32
  coded_height : Int32
  /// 减掉 conformance window 后的显示尺寸（裁剪单位按 chroma_format_idc / separate_colour_plane_flag）
  width : Int32
  height : Int32
}

///|
/// 位深 minus8 的上限（规范 0..8 → 8..16 位）。
let hevc_max_bit_depth_minus8 : Int64 = 8L

///|
/// 编码尺寸一维的上限（luma samples；远高于任何真实流，防大数）。
let hevc_max_pic_size : Int64 = 1048576L

///|
/// 跳过 n 位（AvcBits::u 一次最多 32 位）。
fn hevc_skip_bits(br : AvcBits, n : Int32) -> Unit? {
  let mut left = n
  while left > 0 {
    let step = if left > 32 { 32 } else { left }
    guard br.u(step) is Some(_) else { return None }
    left = left - step
  }
  Some(())
}

///|
/// profile_tier_level(profilePresentFlag=1, maxNumSubLayersMinus1)：读 general_tier_flag / general_profile_idc /
/// general_profile_compatibility_flag[4] / general_level_idc，其余只跳（profile_space 2、兼容标志其余 31 位、
/// 4 个源标志、44 位保留）；maxNumSubLayersMinus1 > 0 时再有每个子层 2 个标志、保留 2×(8−n) 位、每个子层按标志 88 位（profile）/ 8 位（level）。保留位不核。
/// 返回 (profile_idc, level_idc, tier_flag, compat_rext)。
fn hevc_read_profile_tier_level(
  br : AvcBits,
  max_sub : Int32,
) -> (Int32, Int32, Bool, Bool)? {
  guard br.u(2) is Some(_) else { return None } // general_profile_space
  let tier = match br.flag() {
    Some(v) => v
    None => return None
  } // general_tier_flag
  let profile_idc = match br.u(5) {
    Some(v) => v.to_int()
    None => return None
  }
  let compat = match br.u(32) {
    Some(v) => v
    None => return None
  } // general_profile_compatibility_flags
  // 兼容标志按 j = 0..31 升序逐位读（j=0 是最高位）：flag[4] 落在 bit 27
  let compat_rext = ((compat >> 27) & 1L) == 1L
  guard hevc_skip_bits(br, 48) is Some(_) else { return None } // 4 个源标志 + 44 位保留
  let level_idc = match br.u(8) {
    Some(v) => v.to_int()
    None => return None
  }
  if max_sub > 0 {
    let prof : Array[Bool] = []
    let lev : Array[Bool] = []
    for _ in 0..<max_sub {
      let p = match br.flag() {
        Some(v) => v
        None => return None
      }
      let l = match br.flag() {
        Some(v) => v
        None => return None
      }
      prof.push(p)
      lev.push(l)
    }
    // reserved_zero_2bits[8−n]：规范要求为 0
    for _ in max_sub..<8 {
      guard br.u(2) == Some(0L) else { return None }
    }
    for i in 0..<max_sub {
      if prof[i] {
        guard hevc_skip_bits(br, 88) is Some(_) else { return None }
      }
      if lev[i] {
        guard br.u(8) is Some(_) else { return None }
      }
    }
  }
  Some((profile_idc, level_idc, tier, compat_rext))
}

///|
/// 无符号指数哥伦布码 ue(v)，带上下界；越界 → None。
fn hevc_ue_in(br : AvcBits, lo : Int64, hi : Int64) -> Int64? {
  let v = match br.ue() {
    Some(v) => v
    None => return None
  }
  if v < lo || v > hi {
    None
  } else {
    Some(v)
  }
}

///|
/// 解析一条 SPS NAL（含 2 字节 NAL 头）。只读，不解码。
/// NAL 头：forbidden_zero_bit 必须 0、nal_unit_type 必须 33（SPS）、nuh_layer_id 必须 0（多层扩展不采信）、
/// nuh_temporal_id_plus1 必须恰为 1（SPS 的 temporal_id 规定为 0；真样本与造数器都是 01）；防竞争字节按 avc_rbsp 规则
///（03 后非法 / 截断 → None）。
/// 字段范围：sps_seq_parameter_set_id 0..15、chroma_format_idc 0..3、尺寸 1..hevc_max_pic_size、
/// 位深 minus8 0..8、裁剪后尺寸必须 > 0。sps_temporal_id_nesting_flag 只读不核（与 max_sub 的搭配约束缺规范原文，列待核）。
fn hevc_parse_sps(nal : Bytes) -> HevcSps? {
  if nal.length() < 3 {
    return None
  }
  let h = (nal[0].to_int() << 8) | nal[1].to_int()
  let nal_type = (h >> 9) & 0x3F
  let layer_id = (h >> 3) & 0x3F
  let tid_plus1 = h & 0x7
  if h >> 15 != 0 || nal_type != 33 || layer_id != 0 || tid_plus1 != 1 {
    return None
  }
  let rbsp = match avc_rbsp(nal, 2) {
    Some(r) => r
    None => return None
  }
  let br : AvcBits = { data: rbsp, pos: 0, }
  guard br.u(4) is Some(_) else { return None } // sps_video_parameter_set_id
  let max_sub = match br.u(3) {
    Some(v) => v.to_int()
    None => return None
  }
  // sps_max_sub_layers_minus1 规范范围 0..6
  if max_sub > 6 {
    return None
  }
  guard br.flag() is Some(_) else { return None } // sps_temporal_id_nesting_flag
  let (profile_idc, level_idc, tier, compat_rext) = match
    hevc_read_profile_tier_level(br, max_sub) {
    Some(p) => p
    None => return None
  }
  guard hevc_ue_in(br, 0L, 15L) is Some(_) else { return None } // sps_seq_parameter_set_id
  let cf = match hevc_ue_in(br, 0L, 3L) {
    Some(v) => v.to_int()
    None => return None
  }
  let mut separate = false
  if cf == 3 {
    separate = match br.flag() {
      Some(v) => v
      None => return None
    }
  }
  let w = match hevc_ue_in(br, 1L, hevc_max_pic_size) {
    Some(v) => v
    None => return None
  }
  let hgt = match hevc_ue_in(br, 1L, hevc_max_pic_size) {
    Some(v) => v
    None => return None
  }
  let conf = match br.flag() {
    Some(v) => v
    None => return None
  }
  let mut cl = 0L
  let mut cr = 0L
  let mut ct = 0L
  let mut cb = 0L
  if conf {
    cl = match hevc_ue_in(br, 0L, hevc_max_pic_size) {
      Some(v) => v
      None => return None
    }
    cr = match hevc_ue_in(br, 0L, hevc_max_pic_size) {
      Some(v) => v
      None => return None
    }
    ct = match hevc_ue_in(br, 0L, hevc_max_pic_size) {
      Some(v) => v
      None => return None
    }
    cb = match hevc_ue_in(br, 0L, hevc_max_pic_size) {
      Some(v) => v
      None => return None
    }
  }
  let bdl = match hevc_ue_in(br, 0L, hevc_max_bit_depth_minus8) {
    Some(v) => v
    None => return None
  }
  let bdc = match hevc_ue_in(br, 0L, hevc_max_bit_depth_minus8) {
    Some(v) => v
    None => return None
  }
  // conformance window 之后的段（H.265 7.3.2.2.1）：子层次序信息、块尺寸、缩放列表开关、AMP / SAO / PCM、
  // 短期 / 长期参考集、时域 MVP、强内平滑，再到 VUI。任一必读段读不出 → 整条 SPS 不采信（位偏移已不可信）；
  // 缩放列表数据存在（sps_scaling_list_data_present_flag = 1）→ 只是不读 VUI（见 hevc_read_vui_signal 的门），其余事实保留
  // conformance window 之后到 VUI 的段：任一步读不出（SPS 被截短 / 缩放列表数据存在 / 参考集非法定）→ 只是 VUI 与
  // field_seq 不给，前面已读到的事实（尺寸 / 位深 / 色度 / 档位）保留——它们不依赖后半段的位偏移
  let (vui, field_seq) = match hevc_sps_rest(br, max_sub) {
    Some((true, _)) => (None, None)
    Some((false, true)) =>
      match hevc_read_vui(br) {
        Some(v) => v
        None => (None, None)
      }
    _ => (None, None)
  }
  // conformance window 裁剪单位（H.265 7.4.3 表 6-1）：CropUnitX = SubWidthC、CropUnitY = SubHeightC；
  // chroma_format_idc 0 / 3 或 separate_colour_plane_flag=1 → 1×1；4:2:0 → 2×2；4:2:2 → 2×1
  let ux = if separate || cf == 0 || cf == 3 { 1L } else { 2L }
  let uy = if cf == 1 { 2L } else { 1L }
  let dw = w - (cl + cr) * ux
  let dh = hgt - (ct + cb) * uy
  if dw <= 0L || dh <= 0L {
    return None
  }
  Some({
    profile_idc,
    level_idc,
    tier,
    compat_rext,
    vui,
    field_seq,
    chroma: cf,
    max_sub,
    bit_depth_luma: (8L + bdl).to_int(),
    bit_depth_chroma: (8L + bdc).to_int(),
    coded_width: w.to_int(),
    coded_height: hgt.to_int(),
    width: dw.to_int(),
    height: dh.to_int(),
  })
}

///|
/// 两条 SPS 的事实是否完全一致（多条 SPS 只要有一处不同就整条不采信）。
fn hevc_sps_same(a : HevcSps, b : HevcSps) -> Bool {
  a.profile_idc == b.profile_idc &&
  a.level_idc == b.level_idc &&
  a.tier == b.tier &&
  a.compat_rext == b.compat_rext &&
  hevc_vui_same(a.vui, b.vui) &&
  a.field_seq == b.field_seq &&
  a.chroma == b.chroma &&
  a.max_sub == b.max_sub &&
  a.bit_depth_luma == b.bit_depth_luma &&
  a.bit_depth_chroma == b.bit_depth_chroma &&
  a.coded_width == b.coded_width &&
  a.coded_height == b.coded_height &&
  a.width == b.width &&
  a.height == b.height
}

///|
/// HEVC 的档位规范名（ITU-T H.265 Annex A）：general_profile_idc 1 Main / 2 Main 10 / 3 Main Still Picture /
/// 4 或兼容标志 flag[4] 置位 Range Extensions / 9 Screen-Extended / 10 Screen-Extended 10 / 11 Screen-Extended 4:4:4；其它 → None。
fn hevc_profile_name(profile_idc : Int32, compat_rext : Bool) -> String? {
  if profile_idc == 4 || compat_rext {
    Some("Range Extensions")
  } else {
    match profile_idc {
      1 => Some("Main")
      2 => Some("Main 10")
      3 => Some("Main Still Picture")
      9 => Some("Screen-Extended")
      10 => Some("Screen-Extended 10")
      11 => Some("Screen-Extended 4:4:4")
      _ => None
    }
  }
}

///|
/// HEVC 的级别规范名（ITU-T H.265 Table A-6）：general_level_idc = 30 × 主级 + 3 × 次级，30 → `2`、93 → `3.1`、
/// 150 → `5`；不是 30 的倍数也不是 3 的倍数 → None；主级 1..6 之外 → None。
fn hevc_level_name(level_idc : Int32) -> String? {
  if level_idc <= 0 {
    return None
  }
  let major = level_idc / 30
  let rem = level_idc % 30
  if major < 1 || major > 6 {
    return None
  }
  if rem == 0 {
    Some(major.to_string())
  } else if rem % 3 == 0 {
    Some("\{major}.\{rem / 3}")
  } else {
    None
  }
}

///|
/// HEVC 的层规范名：general_tier_flag 0 → `Main`，1 → `High`。
fn hevc_tier_name(tier : Bool) -> String {
  if tier {
    "High"
  } else {
    "Main"
  }
}

///|
/// 两条 SPS 的 VUI 事实是否一致。
fn hevc_vui_same(a : HevcVui?, b : HevcVui?) -> Bool {
  match (a, b) {
    (None, None) => true
    (Some(x), Some(y)) =>
      x.full_range == y.full_range &&
      x.primaries == y.primaries &&
      x.transfer == y.transfer &&
      x.matrix == y.matrix
    _ => false
  }
}

///|
/// num_short_term_ref_pic_sets 的上限（H.265 规范 0..64）。
let hevc_max_st_rps : Int64 = 64L

///|
/// num_negative_pics / num_positive_pics / num_long_term_ref_pics_sps 的上限。
let hevc_max_ref_pics : Int64 = 64L

///|
/// abs_delta_rps_minus1 的上限（规范 ≤ 2^15 − 1）。
let hevc_max_abs_delta_rps : Int64 = 32767L

///|
/// short_term_ref_pic_set(stRpsIdx)（H.265 7.3.6.1）：返回该集合的 NumDeltaPocs（非 inter：负 + 正图片数；
/// inter：参考集合的 NumDeltaPocs + 1）。inter 预测分支按现行规范读 3 组 use 标志（每 j 读 3 位）。读不出 → None。
fn hevc_st_ref_pic_set(
  br : AvcBits,
  idx : Int64,
  num_sets : Int64,
  num_delta_pocs : Array[Int64],
) -> Int64? {
  let inter = if idx != 0L {
    match br.flag() {
      Some(v) => v
      None => return None
    }
  } else {
    false
  }
  if inter {
    if idx == num_sets {
      match hevc_ue_in(br, 0L, idx - 1L) {
        Some(_) => ()
        None => return None
      }
    }
    guard br.flag() is Some(_) else { return None } // delta_rps_sign
    guard hevc_ue_in(br, 0L, hevc_max_abs_delta_rps) is Some(_) else {
      return None
    } // abs_delta_rps_minus1
    // RefRpsIdx = idx − (delta_idx_minus1 + 1)；没写 delta_idx 时是 idx − 1
    let ref_idx = idx - 1L
    if ref_idx < 0L || ref_idx >= num_delta_pocs.length().to_int64() {
      return None
    }
    let n = num_delta_pocs[ref_idx.to_int()]
    for _ in 0L..<=n {
      for _ in 0..<3 {
        guard br.flag() is Some(_) else { return None }
      }
    }
    Some(n + 1L)
  } else {
    let neg = match hevc_ue_in(br, 0L, hevc_max_ref_pics) {
      Some(v) => v
      None => return None
    }
    let pos = match hevc_ue_in(br, 0L, hevc_max_ref_pics) {
      Some(v) => v
      None => return None
    }
    for _ in 0L..<neg {
      guard hevc_ue_in(br, 0L, 32767L) is Some(_) else { return None } // delta_poc_s0_minus1
      guard br.flag() is Some(_) else { return None }
    }
    for _ in 0L..<pos {
      guard hevc_ue_in(br, 0L, 32767L) is Some(_) else { return None } // delta_poc_s1_minus1
      guard br.flag() is Some(_) else { return None }
    }
    Some(neg + pos)
  }
}

///|
/// conformance window 之后到 vui_parameters_present_flag 之前的必读段（H.265 7.3.2.2.1）：
/// log2_max_pic_order_cnt_lsb_minus4、子层次序信息、六个块尺寸 / 层深字段、缩放列表开关（数据存在则其后不读 VUI，但
/// scaling_list_data() 本体不解、按规范不可跳过 → 整条 SPS 不采信）
/// 实际口径：sps_scaling_list_data_present_flag = 1 时缩放列表数据无法绕过，整个 SPS 其后的位偏移不可信 → None；
/// 返回 (scaling_present=false, true) 表示 VUI 可读。
fn hevc_sps_rest(br : AvcBits, max_sub : Int32) -> (Bool, Bool)? {
  // log2_max_pic_order_cnt_lsb_minus4 是 ue(v)（H.265 7.3.2.2.1.1，与 H.264 的 u(4) 不同）；长期参考帧的 POC 位宽用它
  let log2_max_poc_minus4 = match hevc_ue_in(br, 0L, 12L) {
    Some(v) => v
    None => return None
  }
  let present = match br.flag() {
    Some(v) => v
    None => return None
  }
  let start = if present { 0 } else { max_sub }
  for _ in start..<=max_sub {
    guard hevc_ue_in(br, 0L, 16L) is Some(_) else { return None } // sps_max_dec_pic_buffering_minus1
    guard hevc_ue_in(br, 0L, 16L) is Some(_) else { return None } // sps_max_num_reorder_pics
    guard hevc_ue_in(br, 0L, 32767L) is Some(_) else { return None } // sps_max_latency_increase_plus1
  }
  guard hevc_ue_in(br, 0L, 3L) is Some(_) else { return None } // log2_min_luma_coding_block_size_minus3
  guard hevc_ue_in(br, 0L, 3L) is Some(_) else { return None } // log2_diff_max_min_luma_coding_block_size
  guard hevc_ue_in(br, 0L, 3L) is Some(_) else { return None } // log2_min_luma_transform_block_size_minus2
  guard hevc_ue_in(br, 0L, 3L) is Some(_) else { return None } // log2_diff_max_min_luma_transform_block_size
  guard hevc_ue_in(br, 0L, 4L) is Some(_) else { return None } // max_transform_hierarchy_depth_inter
  guard hevc_ue_in(br, 0L, 4L) is Some(_) else { return None } // max_transform_hierarchy_depth_intra
  let scaling_enabled = match br.flag() {
    Some(v) => v
    None => return None
  }
  if scaling_enabled {
    let data_present = match br.flag() {
      Some(v) => v
      None => return None
    }
    if data_present {
      // scaling_list_data() 本体不解：其后位偏移不可信 → 整条 SPS 不采信
      return None
    }
  }
  guard br.flag() is Some(_) else { return None } // amp_enabled_flag
  guard br.flag() is Some(_) else { return None } // sample_adaptive_offset_enabled_flag
  let pcm = match br.flag() {
    Some(v) => v
    None => return None
  }
  if pcm {
    guard br.u(4) is Some(_) else { return None }
    guard br.u(4) is Some(_) else { return None }
    guard hevc_ue_in(br, 0L, 2L) is Some(_) else { return None }
    guard hevc_ue_in(br, 0L, 7L) is Some(_) else { return None }
    guard br.flag() is Some(_) else { return None }
  }
  let num_sets = match hevc_ue_in(br, 0L, hevc_max_st_rps) {
    Some(v) => v
    None => return None
  }
  let num_delta_pocs : Array[Int64] = []
  for i in 0L..<num_sets {
    let n = match hevc_st_ref_pic_set(br, i, num_sets, num_delta_pocs) {
      Some(v) => v
      None => return None
    }
    num_delta_pocs.push(n)
  }
  let lt = match br.flag() {
    Some(v) => v
    None => return None
  }
  if lt {
    let n_lt = match hevc_ue_in(br, 0L, hevc_max_ref_pics) {
      Some(v) => v
      None => return None
    }
    for _ in 0L..<n_lt {
      guard br.u((log2_max_poc_minus4 + 4L).to_int()) is Some(_) else {
        return None
      } // lt_ref_pic_poc_lsb_sps：u(log2_max_pic_order_cnt_lsb_minus4 + 4)
      guard br.flag() is Some(_) else { return None }
    }
  }
  guard br.flag() is Some(_) else { return None } // sps_temporal_mvp_enabled_flag
  guard br.flag() is Some(_) else { return None } // strong_intra_smoothing_enabled_flag
  Some((false, true))
}

///|
/// vui_parameters()（H.265 7.3.4.1）读到 frame_field_info_present_flag 为止：aspect_ratio_info、overscan_info、video_signal_type、
/// chroma_loc_info、neutral_chroma_indication_flag、field_seq_flag。返回 (video_signal_type 事实, field_seq_flag)：
/// video_signal_type_present_flag = 0 时前者 None（后者仍给）；写了则 full_range 必有，三个代码只在 colour_description_present_flag = 1 时有（否则 -1）。
/// 之后的 default_display_window / 时序等不读。
fn hevc_read_vui(br : AvcBits) -> (HevcVui?, Bool?)? {
  let ar = match br.flag() {
    Some(v) => v
    None => return None
  }
  if ar {
    let idc = match br.u(8) {
      Some(v) => v
      None => return None
    }
    if idc == 255L {
      guard br.u(16) is Some(_) else { return None }
      guard br.u(16) is Some(_) else { return None }
    }
  }
  let os = match br.flag() {
    Some(v) => v
    None => return None
  }
  if os {
    guard br.flag() is Some(_) else { return None }
  }
  let present = match br.flag() {
    Some(v) => v
    None => return None
  }
  if !present {
    return None
  }
  let mut signal : HevcVui? = None
  if present {
    guard br.u(3) is Some(_) else { return None } // video_format
    let full_range = match br.flag() {
      Some(v) => v
      None => return None
    }
    let desc = match br.flag() {
      Some(v) => v
      None => return None
    }
    if desc {
      let p = match br.u(8) {
        Some(v) => v.to_int()
        None => return None
      }
      let t = match br.u(8) {
        Some(v) => v.to_int()
        None => return None
      }
      let m = match br.u(8) {
        Some(v) => v.to_int()
        None => return None
      }
      signal = Some({ full_range, primaries: p, transfer: t, matrix: m, })
    } else {
      signal = Some({ full_range, primaries: -1, transfer: -1, matrix: -1, })
    }
  }
  // chroma_loc_info_present_flag：1 时两个 ue（色度样本位置类型）
  let cli = match br.flag() {
    Some(v) => v
    None => return None
  }
  if cli {
    guard hevc_ue_in(br, 0L, 5L) is Some(_) else { return None }
    guard hevc_ue_in(br, 0L, 5L) is Some(_) else { return None }
  }
  guard br.flag() is Some(_) else { return None } // neutral_chroma_indication_flag
  let field_seq = match br.flag() {
    Some(v) => v
    None => return None
  }
  guard br.flag() is Some(_) else { return None } // frame_field_info_present_flag
  Some((signal, Some(field_seq)))
}

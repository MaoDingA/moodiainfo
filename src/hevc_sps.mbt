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
/// SPS 里能核实的编码参数（都是码流写明的事实，不是测量值）。
priv struct HevcSps {
  /// profile_tier_level 的 general_profile_idc（1 Main / 2 Main10 / 3 Main Still Picture；其它只记数字）
  profile_idc : Int32
  /// general_level_idc
  level_idc : Int32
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
/// profile_tier_level(profilePresentFlag=1, maxNumSubLayersMinus1)：读 general_profile_idc / general_level_idc，
/// 其余只跳（profile_space 2、tier 1、兼容标志 32、4 个源标志、44 位保留 = 96 位）；maxNumSubLayersMinus1 > 0 时
/// 再有每个子层 2 个标志、保留 2×(8−n) 位、每个子层按标志 88 位（profile）/ 8 位（level）。保留位不核。
fn hevc_read_profile_tier_level(
  br : AvcBits,
  max_sub : Int32,
) -> (Int32, Int32)? {
  guard br.u(2) is Some(_) else { return None } // general_profile_space
  guard br.flag() is Some(_) else { return None } // general_tier_flag
  let profile_idc = match br.u(5) {
    Some(v) => v.to_int()
    None => return None
  }
  guard br.u(32) is Some(_) else { return None } // general_profile_compatibility_flags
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
  Some((profile_idc, level_idc))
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
  let (profile_idc, level_idc) = match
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
  a.chroma == b.chroma &&
  a.max_sub == b.max_sub &&
  a.bit_depth_luma == b.bit_depth_luma &&
  a.bit_depth_chroma == b.bit_depth_chroma &&
  a.coded_width == b.coded_width &&
  a.coded_height == b.coded_height &&
  a.width == b.width &&
  a.height == b.height
}

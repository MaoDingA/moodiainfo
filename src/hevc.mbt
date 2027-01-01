// ---------- H.265（HEVC）配置头：HEVCDecoderConfigurationRecord（ISO/IEC 14496-15）+ SPS ----------
// 供 mkv.mbt 的 CodecPrivate（CodecID V_MPEGH/ISO/HEVC）调用，同包私有、同步纯函数，不新建公开 API。
// SPS 解析在 hevc_sps.mbt；位读取器 / 去防竞争字节 / 大端 16 位复用 avc.mbt（AvcBits / avc_rbsp / avc_be16）。
// 给 MP4 线（hvcC）的调用说明见 hevc_sps.mbt 文件头。
// 只产出码流写明的事实：不从 profile_idc 猜位深、不从 avgFrameRate / constantFrameRate 猜帧率或恒定帧率、
// 不猜 HDR；配置头与 SPS 矛盾 → 整条不采信；容器显式值（PixelWidth/Height、Colour > BitsPerChannel）优先。

///|
/// 配置头 + SPS 里能核实的事实。
priv struct HevcInfo {
  /// 配置头 chromaFormat（= SPS chroma_format_idc）：0 单色 1 4:2:0 2 4:2:2 3 4:4:4
  chroma : Int32
  /// 8 + bitDepthLumaMinus8（= SPS bit_depth_luma_minus8；色度位深另核相等）
  bit_depth : Int32
  /// SPS 显示尺寸（编码尺寸减 conformance window，裁剪单位按色度格式）
  width : Int32
  height : Int32
  /// SPS 编码尺寸（pic_width / pic_height_in_luma_samples，裁剪前）
  stored_width : Int32
  stored_height : Int32
  /// SPS 的 general_profile_idc / general_level_idc / general_tier_flag（false = Main / true = High）与兼容标志 flag[4]
  profile_idc : Int32
  level_idc : Int32
  tier : Bool
  compat_rext : Bool
  /// SPS VUI 的 video_signal_type（只有写了才有；缩放列表 / 参考集任一段读不出 → None）
  vui : HevcVui?
  /// SPS VUI 的 field_seq_flag：Some(false) 是逐行的依据（编码图像为帧）；没有 VUI → None
  field_seq : Bool?
}

///|
/// numOfArrays 上限（规范里只有十来种 NAL 类型会放进记录）。
let hevc_max_arrays : Int32 = 32

///|
/// 记录里 NAL 总条数上限。
let hevc_max_nals : Int32 = 256

///|
/// SPS 条数上限（多条必须事实一致）。
let hevc_max_sps : Int32 = 16

///|
/// HEVCDecoderConfigurationRecord（ISO/IEC 14496-15，零基偏移，23 字节固定头 + 数组）：
/// [0] configurationVersion 必须 1；[1] general_profile_space(2) tier(1) profile_idc(5)；[2..5] 兼容标志；
/// [6..11] 约束标志；[12] general_level_idc；[13] 高 4 位保留 '1111' + min_spatial_segmentation_idc 高 4 位、[14] 低 8 位；
/// [15] 高 6 位保留 '111111' + parallelismType(2)；[16] 高 6 位保留 '111111' + chromaFormat(2)；
/// [17] 高 5 位保留 '11111' + bitDepthLumaMinus8(3)；[18] 高 5 位保留 '11111' + bitDepthChromaMinus8(3)；
/// [19..20] avgFrameRate（不采信：不据此猜帧率）；[21] constantFrameRate(2，不采信) numTemporalLayers(3)
/// temporalIdNested(1) lengthSizeMinusOne(2)；[22] numOfArrays；
/// 每个数组：array_completeness(1) reserved(1，必须 0) NAL_unit_type(6)、numNalus(16)、每条 nalUnitLength(16) + NAL。
/// 保留位不全 1 → None；lengthSizeMinusOne 只许 0 / 1 / 3（1 / 2 / 4 字节），值 2（3 字节）非法；
/// 每条 NAL 长度 ≥ 2、头 2 字节 forbidden_zero_bit=0、nuh_temporal_id_plus1 ≥ 1、nal_unit_type 必须等于所在数组的类型；
/// SPS（类型 33，nuh_layer_id 必须 0）至少一条、多条事实必须一致；配置头 profile_idc / chromaFormat / bitDepth 与 SPS 冲突 → None；
/// 数组之后不允许残字节；PPS 等只核长度与头不解。
fn hevc_parse_config(cp : Bytes) -> HevcInfo? {
  let n = cp.length()
  if n < 23 {
    return None
  }
  if cp[0] != b'\x01' {
    return None
  }
  let profile_idc = cp[1].to_int() & 0x1F
  // [13] 高 4 位保留 '1111'
  if cp[13].to_int() >> 4 != 0xF {
    return None
  }
  if cp[15].to_int() >> 2 != 0x3F || cp[16].to_int() >> 2 != 0x3F {
    return None
  }
  let chroma = cp[16].to_int() & 3
  if cp[17].to_int() >> 3 != 0x1F || cp[18].to_int() >> 3 != 0x1F {
    return None
  }
  let bd_luma = 8 + (cp[17].to_int() & 7)
  let bd_chroma = 8 + (cp[18].to_int() & 7)
  // lengthSizeMinusOne：NAL 长度字段 = 值 + 1 字节，规范只许 1 / 2 / 4（值 0 / 1 / 3）；不是画面尺寸、不作帧率
  let flags21 = cp[21].to_int()
  if (flags21 & 3) == 2 {
    return None
  }
  // numTemporalLayers（位 5..3）须等于 SPS 的 sps_max_sub_layers_minus1 + 1（在 SPS 解析后核）；
  // constantFrameRate / temporalIdNested / avgFrameRate 都不采信
  let ntl = (flags21 >> 3) & 7
  let n_arrays = cp[22].to_int()
  if n_arrays > hevc_max_arrays {
    return None
  }
  let mut pos = 23
  let mut sps : HevcSps? = None
  let mut n_sps = 0
  let mut n_nals = 0
  for _ in 0..<n_arrays {
    if pos >= n {
      return None
    }
    let ah = cp[pos].to_int()
    pos = pos + 1
    if (ah & 0x40) != 0 {
      return None
    }
    let arr_type = ah & 0x3F
    if pos + 2 > n {
      return None
    }
    let n_nalus = avc_be16(cp, pos).to_int()
    pos = pos + 2
    for _ in 0..<n_nalus {
      if pos + 2 > n {
        return None
      }
      let nl = avc_be16(cp, pos)
      pos = pos + 2
      if nl < 2L || pos + nl.to_int() > n {
        return None
      }
      n_nals = n_nals + 1
      if n_nals > hevc_max_nals {
        return None
      }
      let len = nl.to_int()
      // Bytes 切片是视图（BytesView），解析函数收 Bytes：拷一份有界副本（≤ CodecPrivate 64 KiB 上限之内）
      let nal = cp[pos:pos + len].to_owned()
      let h = (nal[0].to_int() << 8) | nal[1].to_int()
      if h >> 15 != 0 || (h & 7) == 0 || ((h >> 9) & 0x3F) != arr_type {
        return None
      }
      if arr_type == 33 {
        n_sps = n_sps + 1
        if n_sps > hevc_max_sps {
          return None
        }
        let one = match hevc_parse_sps(nal) {
          Some(s) => s
          None => return None
        }
        match sps {
          None => sps = Some(one)
          Some(prev) => if !hevc_sps_same(prev, one) { return None }
        }
      }
      pos = pos + len
    }
  }
  if pos != n {
    return None
  }
  let s = match sps {
    Some(s) => s
    None => return None
  }
  // 配置头与 SPS 冲突 → None；不从 profile 猜位深 / 色度
  if s.profile_idc != profile_idc ||
    s.chroma != chroma ||
    s.bit_depth_luma != bd_luma ||
    s.bit_depth_chroma != bd_chroma ||
    ntl != s.max_sub + 1 {
    return None
  }
  Some({
    chroma,
    bit_depth: bd_luma,
    width: s.width,
    height: s.height,
    stored_width: s.coded_width,
    stored_height: s.coded_height,
    profile_idc: s.profile_idc,
    level_idc: s.level_idc,
    tier: s.tier,
    compat_rext: s.compat_rext,
    vui: s.vui,
    field_seq: s.field_seq,
  })
}

///|
/// 把 SPS 事实补进 MKV 轨的缺值槽：轨里写了的（PixelWidth / Height、Colour > BitsPerChannel）一律优先；
/// 帧率、隔行、色彩（原色 / 传递 / 矩阵 / 范围）没有可采信的来源，不补、不猜。
fn hevc_apply(t : MkvTrack, info : HevcInfo) -> Unit {
  if t.stored_width is None {
    let (sw, sh) = vc_stored_dims(
      info.stored_width,
      info.stored_height,
      info.width,
      info.height,
    )
    t.stored_width = sw
    t.stored_height = sh
  }
  if t.grade is None {
    t.grade = Some({
      profile: info.profile_idc,
      constraints: -1,
      level: info.level_idc,
      tier: if info.tier {
        1
      } else {
        0
      },
      compat_rext: info.compat_rext,
      ref_frames: -1L,
      cabac: None,
    })
  }
  if t.width == 0 {
    t.width = info.width
  }
  if t.height == 0 {
    t.height = info.height
  }
  if t.bits_per_channel < 1 && t.cp_bit_depth < 1 {
    t.cp_bit_depth = info.bit_depth
  }
  if t.cp_chroma < 0 {
    t.cp_chroma = info.chroma
  }
  // VUI 的 field_seq_flag = 0 是逐行（编码图像为帧）；轨写了 FlagInterlaced 的优先、重复冲突时不下结论
  if t.interlaced is None &&
    !t.interlaced_conflict &&
    info.field_seq is Some(false) {
    t.interlaced = Some(false)
  }
  // VUI 明确写了 video_signal_type：范围必有、三个代码只在描述存在时有（≥ 0）；轨里写了的一律优先
  match info.vui {
    None => ()
    Some(v) => {
      if t.full_range is None {
        t.full_range = Some(v.full_range)
      }
      if v.primaries >= 0 && t.primaries < 0 {
        t.primaries = v.primaries
      }
      if v.transfer >= 0 && t.transfer < 0 {
        t.transfer = v.transfer
      }
      if v.matrix >= 0 && t.matrix < 0 {
        t.matrix = v.matrix
      }
    }
  }
}

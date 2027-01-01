// ---------- H.264（AVC）配置头：AVCDecoderConfigurationRecord + SPS ----------
// 供 mkv.mbt 的 CodecPrivate（CodecID V_MPEG4/ISO/AVC）调用，同包私有、同步纯函数，不新建公开 API。
// MP4 线的调用说明：MP4 的 avcC 盒去掉 8 字节盒头后的内容与 MKV 的 CodecPrivate 同构
//（ISO/IEC 14496-15 的 AVCDecoderConfigurationRecord），直接 `avc_parse_config(body)`，拿到 `Some(info)`
// 再 `avc_apply(mkv_track, info)`（MKV 轨）或按 info 的字段补 avc1 轨的缺值；两个字段全是有依据的事实，不猜。
// 只读元数据：不解码、不读 Cluster；所有长度、位数、指数哥伦布前导零、缩放列表、裁剪都有上限，
// 读不到 / 越界 / 非法一律 None，不影响其他轨。

///|
/// SPS 里能核实的事实（私有）。-1 / -2 与 MkvTrack 的槽一致：-1 没写、-2 规范值 2（未定义）或非法。
priv struct AvcInfo {
  /// 显示宽 / 高（编码尺寸减去裁剪偏移），像素
  width : Int32
  height : Int32
  /// 编码宽 / 高（裁剪前：(w_mbs+1)*16 × (h_mbs+1)*16·fmo），像素
  stored_width : Int32
  stored_height : Int32
  /// 0 单色 / 1 4:2:0 / 2 4:2:2 / 3 4:4:4
  chroma : Int32
  /// 亮度位深
  bit_depth : Int32
  /// H.273 代码（VUI 的 colour_primaries / transfer_characteristics / matrix_coefficients）
  primaries : Int32
  transfer : Int32
  matrix : Int32
  /// VUI 的 video_full_range_flag；VUI 没写 video_signal_type 时 None
  full_range : Bool?
  /// frame_mbs_only_flag=1 → Some(true)（只含帧）；0 时可能 MBAFF / PAFF，不猜 → None
  frame_only : Bool?
  /// 色度位深（高档 profile 的 bit_depth_chroma_minus8 + 8，其它 8）：只用来核 avcC 扩展字段的冲突，不进报告
  chroma_bit_depth : Int32
  /// VUI timing：只在 fixed_frame_rate_flag=1、frame_mbs_only_flag=1、num_units_in_tick 与 time_scale 都 > 0 时
  /// = time_scale / (2 × num_units_in_tick)（精确有理数）；其余 None。是编码层声明的时钟，不是测量值
  frame_rate : Rational?
  /// profile_idc 与 constraint_set0..5 标志（SPS 第 2、3 字节原值）；档位名由 `avc_profile_name` 给
  profile_idc : Int32
  constraint_flags : Int32
  /// level_idc（SPS 第 4 字节原值）；级别名由 `avc_level_name` 给
  level_idc : Int32
  /// max_num_ref_frames（SPS 已读的 ue(v) 原值；1.1 起保留并外露为视频轨 `ref_frames`）
  ref_frames : Int64
  /// 1.3：PPS 的 entropy_coding_mode_flag（ISO/IEC 14496-10 7.3.2.2；avc_parse_config 逐条 PPS 读，多条不一致 / 没读 → None）
  cabac : Bool?
}

///|
/// 指数哥伦布码允许的最大前导零数：再大就放不进 Int32。
let avc_max_leading_zeros : Int32 = 30

///|
/// pic_width_in_mbs_minus1 / pic_height_in_map_units_minus1 / 裁剪偏移的上限（像素级 ≤ 1 Mi）。
let avc_max_mbs : Int64 = 65535L

///|
/// RBSP 位读取器：只读 `data` 的位，越界返回 None。
priv struct AvcBits {
  data : Bytes
  mut pos : Int32
}

///|
fn AvcBits::u(self : AvcBits, n : Int32) -> Int64? {
  if n < 0 || n > 32 || self.pos + n > self.data.length() * 8 {
    return None
  }
  let mut v = 0L
  for _ in 0..<n {
    let bit = (self.data[self.pos >> 3].to_int() >> (7 - (self.pos & 7))) & 1
    v = (v << 1) | bit.to_int64()
    self.pos = self.pos + 1
  }
  Some(v)
}

///|
fn AvcBits::flag(self : AvcBits) -> Bool? {
  match self.u(1) {
    Some(0L) => Some(false)
    Some(_) => Some(true)
    None => None
  }
}

///|
/// 无符号指数哥伦布码：前导零最多 avc_max_leading_zeros 个，结果放得进 Int32。
fn AvcBits::ue(self : AvcBits) -> Int64? {
  let mut zeros = 0
  while zeros <= avc_max_leading_zeros {
    match self.u(1) {
      Some(1L) => {
        let rest = match zeros {
          0 => Some(0L)
          _ => self.u(zeros)
        }
        return match rest {
          Some(r) => Some((1L << zeros) - 1L + r)
          None => None
        }
      }
      Some(_) => zeros = zeros + 1
      None => return None
    }
  }
  None
}

///|
/// 有符号指数哥伦布码 se(v)。
fn AvcBits::se(self : AvcBits) -> Int64? {
  let k = match self.ue() {
    Some(k) => k
    None => return None
  }
  if k % 2L == 1L {
    Some((k + 1L) / 2L)
  } else {
    Some(-(k / 2L))
  }
}

///|
fn AvcBits::u8(self : AvcBits) -> Int32? {
  match self.u(8) {
    Some(v) => Some(v.to_int())
    None => None
  }
}

///|
/// 去掉防竞争字节（00 00 03 → 00 00）：从 `start` 起的 NAL 单元体变成 RBSP；输出不超过输入长度。
/// 03 只有在两个 00 之后才是防竞争字节，且后面必须跟 00..03；跟大于 03 的字节是非法序列、落在 NAL 末尾是截断 → None。
fn avc_rbsp(nal : Bytes, start : Int32) -> Bytes? {
  let n = nal.length()
  let out : Array[Byte] = []
  let mut zeros = 0
  let mut i = start
  while i < n {
    let b = nal[i]
    if zeros >= 2 && b == b'\x03' {
      if i + 1 >= n {
        return None
      }
      if nal[i + 1].to_int() > 3 {
        return None
      }
      // 去掉这个 03，零计数归零（下一字节由循环正常处理）
      zeros = 0
      i = i + 1
      continue
    }
    out.push(b)
    zeros = if b == b'\x00' { zeros + 1 } else { 0 }
    i = i + 1
  }
  Some(Bytes::from_array(out))
}

///|
/// 跳过一个 scaling_list（size 16 或 64），按 ISO 14496-10 7.3.2.1.1.1：
/// nextScale 初值 8；只有 nextScale != 0 时才读 delta_scale，nextScale = (lastScale + delta_scale + 256) % 256；
/// nextScale 变 0 后（例如初值 8 加 −8）后面不再读；普通 delta_scale = 0 后面照读。
fn avc_skip_scaling_list(br : AvcBits, size : Int32) -> Unit? {
  let mut last = 8L
  let mut next = 8L
  for _ in 0..<size {
    if next != 0L {
      let d = match br.se() {
        Some(d) => d
        None => return None
      }
      if d < -128L || d > 127L {
        return None
      }
      next = (last + d + 256L) % 256L
      if next != 0L {
        last = next
      }
    }
  }
  Some(())
}

///|
/// profile_idc 在这些值里 SPS 才带 chroma_format_idc / 位深 / 缩放列表（ISO 14496-10 7.3.2.1）。
fn avc_high_profile(profile : Int32) -> Bool {
  profile == 100 ||
  profile == 110 ||
  profile == 122 ||
  profile == 244 ||
  profile == 44 ||
  profile == 83 ||
  profile == 86 ||
  profile == 118 ||
  profile == 128 ||
  profile == 138 ||
  profile == 139 ||
  profile == 134 ||
  profile == 135
}

///|
/// 解析一个 SPS NAL 单元（含 1 字节 NAL 头）：尺寸、色度、位深、裁剪、VUI 颜色、仅帧标志。
/// 任何越界 / 非法 / 读不出都 None。
fn avc_parse_sps(nal : Bytes) -> AvcInfo? {
  if nal.length() < 4 {
    return None
  }
  let h = nal[0].to_int()
  // forbidden_zero_bit 必须为 0，nal_unit_type 必须是 7（SPS）
  if (h & 0x80) != 0 || (h & 0x1F) != 7 {
    return None
  }
  let rbsp = match avc_rbsp(nal, 1) {
    Some(r) => r
    None => return None
  }
  let br : AvcBits = { data: rbsp, pos: 0, }
  let profile = match br.u8() {
    Some(p) => p
    None => return None
  }
  let constraints = match br.u8() {
    Some(c) => c
    None => return None
  }
  let level_idc = match br.u8() {
    Some(l) => l
    None => return None
  }
  let sps_id = match br.ue() {
    Some(v) => v
    None => return None
  }
  if sps_id > 31L {
    return None
  }
  // 非高档 profile：规范缺省 4:2:0、8 位
  let mut chroma = 1
  let mut separate = false
  let mut bd_luma = 8
  let mut bd_chroma = 8
  if avc_high_profile(profile) {
    let c = match br.ue() {
      Some(v) => v
      None => return None
    }
    if c > 3L {
      return None
    }
    chroma = c.to_int()
    if chroma == 3 {
      separate = match br.flag() {
        Some(v) => v
        None => return None
      }
    }
    let bl = match br.ue() {
      Some(v) => v
      None => return None
    }
    let bc = match br.ue() {
      Some(v) => v
      None => return None
    }
    // 位深minus8 规范 0..6（8..14 位）；色度位深只核不报
    if bl > 6L || bc > 6L {
      return None
    }
    bd_luma = 8 + bl.to_int()
    bd_chroma = 8 + bc.to_int()
    guard br.flag() is Some(_) else { return None }
    let scaling = match br.flag() {
      Some(v) => v
      None => return None
    }
    if scaling {
      let lists = if chroma == 3 { 12 } else { 8 }
      for i = 0; i < lists; i = i + 1 {
        let present = match br.flag() {
          Some(v) => v
          None => return None
        }
        if present {
          let size = if i < 6 { 16 } else { 64 }
          guard avc_skip_scaling_list(br, size) is Some(_) else { return None }
        }
      }
    }
  }
  let l2fn = match br.ue() {
    Some(v) => v
    None => return None
  }
  if l2fn > 12L {
    return None
  }
  let poc_type = match br.ue() {
    Some(v) => v
    None => return None
  }
  if poc_type > 2L {
    return None
  }
  if poc_type == 0L {
    let l2poc = match br.ue() {
      Some(v) => v
      None => return None
    }
    if l2poc > 12L {
      return None
    }
  } else if poc_type == 1L {
    guard br.flag() is Some(_) else { return None }
    guard br.se() is Some(_) else { return None }
    guard br.se() is Some(_) else { return None }
    let cycle = match br.ue() {
      Some(v) => v
      None => return None
    }
    if cycle > 255L {
      return None
    }
    for _ in 0..<cycle.to_int() {
      guard br.se() is Some(_) else { return None }
    }
  }
  let ref_frames = match br.ue() {
    Some(v) => v
    None => return None
  } // max_num_ref_frames
  guard br.flag() is Some(_) else { return None } // gaps_in_frame_num_value_allowed_flag
  let w_mbs = match br.ue() {
    Some(v) => v
    None => return None
  }
  let h_map = match br.ue() {
    Some(v) => v
    None => return None
  }
  if w_mbs > avc_max_mbs || h_map > avc_max_mbs {
    return None
  }
  let frame_only = match br.flag() {
    Some(v) => v
    None => return None
  }
  if !frame_only {
    guard br.flag() is Some(_) else { return None } // mb_adaptive_frame_field_flag
  }
  guard br.flag() is Some(_) else { return None } // direct_8x8_inference_flag
  let crop = match br.flag() {
    Some(v) => v
    None => return None
  }
  let mut cl = 0L
  let mut cr = 0L
  let mut ct = 0L
  let mut cb = 0L
  if crop {
    cl = match br.ue() {
      Some(v) => v
      None => return None
    }
    cr = match br.ue() {
      Some(v) => v
      None => return None
    }
    ct = match br.ue() {
      Some(v) => v
      None => return None
    }
    cb = match br.ue() {
      Some(v) => v
      None => return None
    }
    if cl > avc_max_mbs ||
      cr > avc_max_mbs ||
      ct > avc_max_mbs ||
      cb > avc_max_mbs {
      return None
    }
  }
  let fmo = if frame_only { 1 } else { 2 }
  let width = (w_mbs + 1L) * 16L
  let height = (h_map + 1L) * 16L * fmo.to_int64()
  // 裁剪单位（ISO 14496-10 7.4.2.1）：单色 / 分平面 1:1；4:2:0 x=2 y=2·fmo；4:2:2 x=2 y=1·fmo；4:4:4 1:1
  let unit_x = if chroma == 0 || separate {
    1L
  } else if chroma == 1 || chroma == 2 {
    2L
  } else {
    1L
  }
  let unit_y = if chroma == 0 || separate {
    fmo.to_int64()
  } else if chroma == 1 {
    2L * fmo.to_int64()
  } else {
    fmo.to_int64()
  }
  let dw = width - unit_x * (cl + cr)
  let dh = height - unit_y * (ct + cb)
  if dw <= 0L || dh <= 0L || dw > 2147483647L || dh > 2147483647L {
    return None
  }
  // VUI：取 video_signal_type 的颜色字段和 timing_info 的时钟；aspect / SAR / chroma_loc 只核不报
  let mut primaries = -1
  let mut transfer = -1
  let mut matrix = -1
  let mut full_range : Bool? = None
  let mut frame_rate : Rational? = None
  let vui = match br.flag() {
    Some(v) => v
    None => return None
  }
  if vui {
    let ar = match br.flag() {
      Some(v) => v
      None => return None
    }
    if ar {
      let idc = match br.u8() {
        Some(v) => v
        None => return None
      }
      if idc == 255 {
        guard br.u(16) is Some(_) else { return None } // sar_num
        guard br.u(16) is Some(_) else { return None } // sar_den
      }
    }
    let osc = match br.flag() {
      Some(v) => v
      None => return None
    }
    if osc {
      guard br.flag() is Some(_) else { return None }
    }
    let vs = match br.flag() {
      Some(v) => v
      None => return None
    }
    if vs {
      guard br.u(3) is Some(_) else { return None } // video_format
      full_range = match br.flag() {
        Some(v) => Some(v)
        None => return None
      }
      let cd = match br.flag() {
        Some(v) => v
        None => return None
      }
      if cd {
        let p = match br.u8() {
          Some(v) => v
          None => return None
        }
        let t = match br.u8() {
          Some(v) => v
          None => return None
        }
        let m = match br.u8() {
          Some(v) => v
          None => return None
        }
        // 规范值 2 是「未定义」，和非法一样不报
        primaries = if p == 2 { -2 } else { p }
        transfer = if t == 2 { -2 } else { t }
        matrix = if m == 2 { -2 } else { m }
      }
    }
    // chroma_loc_info_present_flag + 两个 ue（只核不报）
    let cli = match br.flag() {
      Some(v) => v
      None => return None
    }
    if cli {
      guard br.ue() is Some(_) else { return None }
      guard br.ue() is Some(_) else { return None }
    }
    // timing_info（ISO 14496-10 E.1.1）：num_units_in_tick u(32)、time_scale u(32)、fixed_frame_rate_flag u(1)；
    // 之后直接是 nal_hrd_parameters_present_flag u(1)（有则 hrd_parameters()：cpb_cnt_minus1 ue、bit_rate_scale u(4)、
    // cpb_size_scale u(4)、每个 cpb 的 bit_rate_value_minus1 ue / cpb_size_value_minus1 ue / cbr_flag u(1)、四个 u(5) 长度）、
    // vcl_hrd_parameters_present_flag u(1)（有则 hrd_parameters()）、任一 HRD 存在时 low_delay_hrd_flag u(1)、
    // pic_struct_present_flag u(1)、bitstream_restriction_flag u(1)……
    // AVC 的 vui_timing_info 没有 poc_proportional_to_timing_flag（那是 HEVC 的）；mkv_timing1 把 fixed 后一位当 SPS 的 poc_type 读、
    // mkv_timing2 又把 HEVC 的标志写进夹具，都是混入别的结构。本库只读到 fixed 为止（时序够用），余部不读。
    // 两个时钟值都读到、都 > 0、fixed=1 且 frame_mbs_only_flag=1 时，帧率 = time_scale / (2 × num_units_in_tick)
    //（精确有理数）；fixed=0 只是不保证固定、不能据此断定 VFR，本库不给；帧 / 场编码分不清 → 不给；单一时钟值 / 0 → 不给。
    // 这是编码层声明的时钟，不是测量值。时序到 fixed 为止已够用，余部不再读。
    let ti = match br.flag() {
      Some(v) => v
      None => return None
    }
    if ti {
      let nut = match br.u(32) {
        Some(v) => v
        None => return None
      }
      let ts = match br.u(32) {
        Some(v) => v
        None => return None
      }
      let fixed = match br.flag() {
        Some(v) => v
        None => return None
      }
      if fixed && frame_only && nut > 0L && ts > 0L {
        frame_rate = Rational::make(num=ts, den=2L * nut)
      }
    }
  }
  Some({
    width: dw.to_int(),
    height: dh.to_int(),
    stored_width: width.to_int(),
    stored_height: height.to_int(),
    chroma,
    bit_depth: bd_luma,
    primaries,
    transfer,
    matrix,
    full_range,
    frame_only: if frame_only {
      Some(true)
    } else {
      None
    },
    chroma_bit_depth: bd_chroma,
    frame_rate,
    profile_idc: profile,
    ref_frames,
    cabac: None,
    constraint_flags: constraints,
    level_idc,
  })
}

///|
/// AVC 的档位规范名（ITU-T H.264 Annex A）：按 profile_idc 与 constraint 标志。
/// 66 且 constraint_set1（或 set2）置位是 `Constrained Baseline`，否则 `Baseline`；
/// 110 / 122 / 244 / 44 在 constraint_set3 置位时是各自的 Intra 档；认不出的 profile_idc → None。
fn avc_profile_name(profile_idc : Int32, constraint_flags : Int32) -> String? {
  let set1 = (constraint_flags & 0x40) != 0
  let set2 = (constraint_flags & 0x20) != 0
  let set3 = (constraint_flags & 0x10) != 0
  match profile_idc {
    44 => Some(if set3 { "CAVLC 4:4:4 Intra" } else { "CAVLC 4:4:4" })
    66 => Some(if set1 || set2 { "Constrained Baseline" } else { "Baseline" })
    77 => Some("Main")
    83 => Some("Scalable Baseline")
    86 => Some("Scalable High")
    88 => Some("Extended")
    100 => Some("High")
    110 => Some(if set3 { "High 10 Intra" } else { "High 10" })
    118 => Some("Multiview High")
    122 => Some(if set3 { "High 4:2:2 Intra" } else { "High 4:2:2" })
    128 => Some("Stereo High")
    138 => Some("Multiview Depth High")
    244 => Some(if set3 { "High 4:4:4 Intra" } else { "High 4:4:4 Predictive" })
    _ => None
  }
}

///|
/// AVC 的级别规范名（ITU-T H.264 Table A-1）：level_idc 10 → `1`，11 → `1b`（constraint_set3 置位）或 `1.1`，
/// 12 → `1.2`，13 → `1.3`，20 → `2`，21 → `2.1` … 62 → `6.2`（十位是主级，个位 0 省略）；表外的值 → None。
fn avc_level_name(level_idc : Int32, constraint_flags : Int32) -> String? {
  let set3 = (constraint_flags & 0x10) != 0
  match level_idc {
    10 => Some("1")
    11 => Some(if set3 { "1b" } else { "1.1" })
    12 => Some("1.2")
    13 => Some("1.3")
    20 => Some("2")
    21 => Some("2.1")
    22 => Some("2.2")
    30 => Some("3")
    31 => Some("3.1")
    32 => Some("3.2")
    40 => Some("4")
    41 => Some("4.1")
    42 => Some("4.2")
    50 => Some("5")
    51 => Some("5.1")
    52 => Some("5.2")
    60 => Some("6")
    61 => Some("6.1")
    62 => Some("6.2")
    _ => None
  }
}

///|
/// 大端 16 位。
fn avc_be16(data : Bytes, at : Int32) -> Int64 {
  (data[at].to_int64() << 8) | data[at + 1].to_int64()
}

///|
/// 两条 SPS 的事实是否完全一致。
fn avc_same(a : AvcInfo, b : AvcInfo) -> Bool {
  a.width == b.width &&
  a.height == b.height &&
  a.stored_width == b.stored_width &&
  a.stored_height == b.stored_height &&
  a.chroma == b.chroma &&
  a.bit_depth == b.bit_depth &&
  a.primaries == b.primaries &&
  a.transfer == b.transfer &&
  a.matrix == b.matrix &&
  a.full_range == b.full_range &&
  a.frame_only == b.frame_only &&
  a.chroma_bit_depth == b.chroma_bit_depth &&
  a.frame_rate == b.frame_rate &&
  a.profile_idc == b.profile_idc &&
  a.constraint_flags == b.constraint_flags &&
  a.level_idc == b.level_idc &&
  a.cabac == b.cabac
}

///|
/// PPS（ISO/IEC 14496-10 7.3.2.2）的 entropy_coding_mode_flag：去防竞争字节后 pic_parameter_set_id ue、seq_parameter_set_id ue、
/// 第三字段 u(1) 就是它。NAL 类型须为 8、forbidden_zero_bit 0；位流读不满 → None。只读这一个字段，不猜其它。
fn avc_parse_pps_cabac(nal : Bytes) -> Bool? {
  if nal.length() < 2 {
    return None
  }
  let h = nal[0].to_int()
  if (h & 0x80) != 0 || (h & 0x1F) != 8 {
    return None
  }
  let rbsp = match avc_rbsp(nal, 1) {
    Some(r) => r
    None => return None
  }
  let br : AvcBits = { data: rbsp, pos: 0, }
  guard br.ue() is Some(_) else { return None } // pic_parameter_set_id
  guard br.ue() is Some(_) else { return None } // seq_parameter_set_id
  br.flag()
}

///|
/// AVCDecoderConfigurationRecord（ISO/IEC 14496-15，零基偏移）：[0] configurationVersion 必须 1；
/// [1] profile [2] 兼容 [3] 级别；[4] 高 6 位保留必须 '111111'、低 2 位 lengthSizeMinusOne → NAL 长度字段
/// = 值 + 1 字节，规范只许 1 / 2 / 4（值 0 / 1 / 3），值 2（3 字节）非法；它不是画面尺寸；
/// [5] 高 3 位保留必须 '111'、低 5 位 numOfSequenceParameterSets；[6..] 每条 SPS 大端 16 位长度 + NAL（类型 7）；
/// 然后 numOfPictureParameterSets、每条 PPS 长度 + NAL（类型 8）；profile 100/110/122/144 只要后面还有字节就按扩展解
///（n_pps=0 不绕过）：chroma_format（高 6 位保留 '111111' + 2 位值）、bit_depth_luma_minus8 / bit_depth_chroma_minus8
///（高 5 位保留 '11111' + 3 位值）、numOfSequenceParameterSetsExt（整字节计数）、每条扩展 NAL（类型 13）长度 + NAL，
/// 之后不允许残字节；合法旧文件省略扩展照常。
/// 每条长度必须在记录内、至少一个能解析的 SPS、多个 SPS 事实冲突 → None；扩展字段与 SPS 冲突 → None；PPS / 扩展 NAL 只核类型与长度不解。
fn avc_parse_config(cp : Bytes) -> AvcInfo? {
  let n = cp.length()
  if n < 7 {
    return None
  }
  if cp[0] != b'\x01' {
    return None
  }
  let profile = cp[1].to_int()
  // [4]：6 位保留必须 '111111'；低 2 位 lengthSizeMinusOne → NAL 长度字段 = 值 + 1 字节，
  // 规范只许 1 / 2 / 4 字节（值 0 / 1 / 3）；值 2（3 字节）非法（avc2 修正：上一版当合法）
  let b4 = cp[4].to_int()
  if b4 >> 2 != 0x3F || (b4 & 3) == 2 {
    return None
  }
  // [5]：3 位保留必须 '111'
  if cp[5].to_int() >> 5 != 7 {
    return None
  }
  let n_sps = cp[5].to_int() & 0x1F
  if n_sps == 0 {
    return None
  }
  let mut pos = 6
  let mut info : AvcInfo? = None
  for _ in 0..<n_sps {
    if pos + 2 > n {
      return None
    }
    let sl = avc_be16(cp, pos)
    pos = pos + 2
    if sl < 4L || pos + sl.to_int() > n {
      return None
    }
    let one = match avc_parse_sps(cp[pos:pos + sl.to_int()].to_owned()) {
      Some(x) => x
      None => return None
    }
    match info {
      None => info = Some(one)
      Some(prev) => if !avc_same(prev, one) { return None }
    }
    pos = pos + sl.to_int()
  }
  if pos >= n {
    return None
  }
  let n_pps = cp[pos].to_int()
  pos = pos + 1
  // 1.3：逐条 PPS 读 entropy_coding_mode_flag；多条必须一致（不一致 → 整份 None，与多条 SPS 冲突同口径）；读不出就当没读到（None）
  let mut cabac : Bool? = None
  for _ in 0..<n_pps {
    if pos + 2 > n {
      return None
    }
    let pl = avc_be16(cp, pos)
    pos = pos + 2
    if pl == 0L || pos + pl.to_int() > n {
      return None
    }
    // PPS 的 NAL 类型必须是 8、forbidden_zero_bit 必须为 0（avc2 补）
    let ph = cp[pos].to_int()
    if (ph & 0x80) != 0 || (ph & 0x1F) != 8 {
      return None
    }
    match avc_parse_pps_cabac(cp[pos:pos + pl.to_int()].to_owned()) {
      Some(c) =>
        match cabac {
          None => cabac = Some(c)
          Some(prev) => if prev != c { return None }
        }
      None => ()
    }
    pos = pos + pl.to_int()
  }
  let out0 = match info {
    Some(x) => x
    None => return None
  }
  let out : AvcInfo = { ..out0, cabac, }
  // 高档 profile 的扩展字段（14496-15）：只要记录还带字节就核（n_pps=0 不绕过）；掩码取值、保留位检查、
  // 与 SPS 冲突 → None；合法旧文件省略扩展（PPS 后没有字节）照常
  if (profile == 100 || profile == 110 || profile == 122 || profile == 144) &&
    pos < n {
    if pos + 3 > n {
      return None
    }
    let ext_chroma_b = cp[pos].to_int()
    let ext_bl_b = cp[pos + 1].to_int()
    let ext_bc_b = cp[pos + 2].to_int()
    if ext_chroma_b >> 2 != 0x3F ||
      ext_bl_b >> 3 != 0x1F ||
      ext_bc_b >> 3 != 0x1F {
      return None
    }
    let ext_chroma = ext_chroma_b & 0x03
    let ext_bl = ext_bl_b & 0x07
    let ext_bc = ext_bc_b & 0x07
    if ext_bl > 6 || ext_bc > 6 {
      return None
    }
    // 扩展字段与 SPS 冲突 → None；色度位深也要和 SPS 的 bit_depth_chroma 核（avc2 只查了范围，mkv_timing1 补）
    if ext_chroma != out.chroma ||
      8 + ext_bl != out.bit_depth ||
      8 + ext_bc != out.chroma_bit_depth {
      return None
    }
    pos = pos + 3
    // numOfSequenceParameterSetsExt：整字节计数（avc2 修正：上一版只取低 3 位）；每条长度 + SPS 扩展 NAL（类型 13）
    if pos >= n {
      return None
    }
    let ext_n = cp[pos].to_int()
    pos = pos + 1
    for _ in 0..<ext_n {
      if pos + 2 > n {
        return None
      }
      let xl = avc_be16(cp, pos)
      pos = pos + 2
      if xl == 0L || pos + xl.to_int() > n {
        return None
      }
      let xh = cp[pos].to_int()
      if (xh & 0x80) != 0 || (xh & 0x1F) != 13 {
        return None
      }
      pos = pos + xl.to_int()
    }
    // 扩展条目之后不允许再有残字节
    if pos != n {
      return None
    }
  }
  Some(out)
}

///|
/// 把 SPS 事实补进 MKV 轨的缺值槽：轨里写了的（PixelWidth / Height、Colour > BitsPerChannel、原色 / 传递 /
/// 矩阵 / Range、FlagInterlaced）一律优先；-2（未定义）和 None 不互相覆盖。
/// frame_mbs_only_flag=1 是「只含帧」= 逐行，所以 interlaced 填 Some(false)；=0 时可能 MBAFF / PAFF，不猜。

///|
/// AVC/HEVC 的编码尺寸 → 对外的 stored_width / stored_height：只在编码尺寸 ≠ 显示尺寸（有裁剪）时给；
/// 对照工具对无裁剪样片也不报 Stored_Width / Stored_Height（扩展语料 18 份 AVC/HEVC 样片仅 1 份有裁剪的报）
fn vc_stored_dims(
  stored_width : Int32,
  stored_height : Int32,
  width : Int32,
  height : Int32,
) -> (Int32?, Int32?) {
  if stored_width != width || stored_height != height {
    (Some(stored_width), Some(stored_height))
  } else {
    (None, None)
  }
}

///|
fn avc_apply(t : MkvTrack, info : AvcInfo) -> Unit {
  if t.grade is None {
    t.grade = Some({
      profile: info.profile_idc,
      constraints: info.constraint_flags,
      level: info.level_idc,
      tier: -1,
      compat_rext: false,
      ref_frames: info.ref_frames,
      cabac: info.cabac,
    })
  }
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
  if t.primaries < 0 {
    t.primaries = info.primaries
  }
  if t.transfer < 0 {
    t.transfer = info.transfer
  }
  if t.matrix < 0 {
    t.matrix = info.matrix
  }
  if t.full_range is None {
    t.full_range = info.full_range
  }
  // SPS frame_only=true 是逐行；容器 FlagInterlaced 重复冲突（分不清帧 / 场）时不替它下结论（mkv_timing3）
  if t.interlaced is None &&
    !t.interlaced_conflict &&
    info.frame_only is Some(true) {
    t.interlaced = Some(false)
  }
  // 帧率：轨声明的 DefaultDuration 优先（mkv_apply_default_duration 先落槽）；只有轨**没写**时序才用 SPS VUI timing 补；
  // 轨写了但不可信（DD 重复冲突 / 0 / 截断 / 溢出、FlagInterlaced=1）→ frame_rate_blocked，VUI 不得回填（mkv_timing2）；
  // 两者都有时按精确整数关系核（见 avc_rate_consistent），不一致 → 矛盾清空
  match info.frame_rate {
    Some(v) =>
      match t.frame_rate {
        None => if !t.frame_rate_blocked { t.frame_rate = Some(v) }
        Some(_) =>
          match t.default_duration_ns {
            Some(dd) => if !avc_rate_consistent(dd, v) { t.frame_rate = None }
            None => ()
          }
      }
    None => ()
  }
}

///|
/// 轨声明的 DefaultDuration（整数纳秒）和 VUI 时钟是否指向同一个帧间隔——纯整数、不走浮点、不做大数相乘：
/// VUI 帧间隔 = 1e9 × den / num 纳秒（vui 已约分，num ≤ 2^32、den ≤ 2·(2^32)，乘积 ≤ 8.59e18 放得进 Int64）；
/// q = 整除、r = 余数：r = 0（帧间隔恰为整数 ns）只接受 dd = q；r > 0 接受 dd = q（向下）或 q + 1（向上）；
/// 恰差 1 整纳秒（q 或 q+1 之外）不接受。
fn avc_rate_consistent(dd : Int64, vui : Rational) -> Bool {
  if dd <= 0L || vui.num <= 0L || vui.den <= 0L {
    return false
  }
  let period_x1e9 = 1000000000L * vui.den
  let q = period_x1e9 / vui.num
  let r = period_x1e9 % vui.num
  if r == 0L {
    dd == q
  } else {
    dd == q || dd == q + 1L
  }
}

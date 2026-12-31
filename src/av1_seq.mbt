// ---------- AV1 序列头 OBU（AOM AV1 规范 5.5.1；原文见 av1_1/验证记录/17_av1_spec_export.md 1325–1548 行） ----------
// 同包私有、同步纯函数，不新建公开 API。位读取器复用 avc.mbt 的 AvcBits。
// 给 MKV 的 V_AV1（CodecPrivate = av1C 4 字节 + configOBUs）和 MP4 的 av1C 盒复用：调用方先核 av1C 固定头（av1.mbt），
// 再把 configOBUs 整段交给 av1_seq_from_obus；拿到 Av1SeqFound 就与 av1C 交叉核（isobmff 2.3.4：SHALL 相等），再采信色彩。
// 只读序列头到 film_grain_params_present 为止：不读帧头 / 码流载荷；max_frame_width / height 是「最大」尺寸不是显示尺寸，
// 不取；timing_info / decoder_model 只跳过不解释（不从时钟猜帧率）；HDR 元数据 OBU 不读（不猜 HDR）。

///|
/// 序列头里能核实的事实。
priv struct Av1Seq {
  /// seq_profile 0..2
  profile : Int32
  /// seq_level_idx[0] / seq_tier[0]（tier 只在 level > 7 时读，否则 0）
  level_idx : Int32
  tier : Int32
  /// 8 / 10 / 12
  bit_depth : Int32
  /// mono_chrome（profile 1 恒为 false）
  mono : Bool
  /// subsampling_x / subsampling_y
  ss_x : Bool
  ss_y : Bool
  /// chroma_sample_position：只在 ss_x && ss_y 时读；单色 = 0（CSP_UNKNOWN）；4:4:4 / sRGB 特例未赋值 → -1
  chroma_pos : Int32
  /// color_description_present_flag
  color_desc : Bool
  /// color_primaries / transfer_characteristics / matrix_coefficients（没写时规范缺省 2 = unspecified）
  primaries : Int32
  transfer : Int32
  matrix : Int32
  /// color_range（true = full）；sRGB 特例（BT.709 / sRGB / identity）规范直接置 1
  full_range : Bool
}

///|
/// configOBUs 里序列头的四种结局：找到 / 没有序列头（全部 OBU 按尺寸跳过成功）/ 截断 / 规范冲突。
priv enum Av1SeqResult {
  Av1SeqFound(Av1Seq)
  Av1SeqAbsent
  Av1SeqTruncated
  Av1SeqConflict
}

///|
priv suberror Av1SeqErr {
  Av1SeqErrTruncated
  Av1SeqErrInvalid
}

///|
/// 读 n 位；位不够 → Av1SeqErrTruncated。
fn av1_u(br : AvcBits, n : Int32) -> Int64 raise Av1SeqErr {
  match br.u(n) {
    Some(v) => v
    None => raise Av1SeqErr::Av1SeqErrTruncated
  }
}

///|
/// 跳过 n 位（只用来前进，不取值）。
fn av1_skip(br : AvcBits, n : Int32) -> Unit raise Av1SeqErr {
  ignore(av1_u(br, n))
}

///|
/// uvlc()（规范描述符）：读到 done 位为止；只用来跳过 num_ticks_per_picture_minus_1，不取值。
fn av1_uvlc(br : AvcBits) -> Unit raise Av1SeqErr {
  let mut zeros = 0
  while true {
    if av1_u(br, 1) == 1L {
      break
    }
    zeros = zeros + 1
    if zeros > 32 {
      // 规范：leadingZeros >= 32 返回 (1 << 32) - 1，不再读 value
      return
    }
  }
  if zeros > 0 {
    av1_skip(br, zeros)
  } else {
    ()
  }
}

///|
/// 解析一条序列头 OBU 的 payload（不含 OBU 头与尺寸）。逐字段按规范 5.5.1：
/// seq_profile / still_picture / reduced_still_picture_header；非 reduced 时 timing_info（含 uvlc）、decoder_model_info、
/// operating_point_idc / seq_level_idx / seq_tier（条件位）/ decoder_model / initial_display_delay（条件位）；
/// max_frame_width / height（只跳过）；frame_id（条件位）；工具开关；color_config；film_grain。
/// 位不够 → Av1SeqErrTruncated；profile > 2、reduced 但非 still 等 → Av1SeqErrInvalid。
fn av1_parse_seq_header(payload : Bytes) -> Av1Seq raise Av1SeqErr {
  let br : AvcBits = { data: payload, pos: 0, }
  let profile = av1_u(br, 3).to_int()
  let still = av1_u(br, 1) == 1L
  let reduced = av1_u(br, 1) == 1L
  // 规范：seq_profile 不大于 2（3..7 保留）；reduced_still_picture_header = 1 时 still_picture 必须 = 1
  if profile > 2 || (reduced && !still) {
    raise Av1SeqErr::Av1SeqErrInvalid
  }
  let mut decoder_model_present = false
  let mut buffer_delay_len = 0
  let mut level0 = 0
  let mut tier0 = 0
  if reduced {
    level0 = av1_u(br, 5).to_int()
  } else {
    let timing_present = av1_u(br, 1) == 1L
    if timing_present {
      av1_skip(br, 32) // num_units_in_display_tick
      av1_skip(br, 32) // time_scale
      if av1_u(br, 1) == 1L {
        av1_uvlc(br) // num_ticks_per_picture_minus_1
      }
      decoder_model_present = av1_u(br, 1) == 1L
      if decoder_model_present {
        buffer_delay_len = (av1_u(br, 5) + 1L).to_int()
        av1_skip(br, 32) // num_units_in_decoding_tick
        av1_skip(br, 5) // buffer_removal_time_length_minus_1
        av1_skip(br, 5) // frame_presentation_time_length_minus_1
      }
    }
    let initial_delay_present = av1_u(br, 1) == 1L
    let op_cnt = (av1_u(br, 5) + 1L).to_int()
    for i in 0..<op_cnt {
      av1_skip(br, 12) // operating_point_idc[i]
      let lvl = av1_u(br, 5).to_int()
      // seq_tier[i] 只在 seq_level_idx[i] > 7 时读
      let tier = if lvl > 7 { av1_u(br, 1).to_int() } else { 0 }
      if decoder_model_present {
        if av1_u(br, 1) == 1L {
          av1_skip(br, buffer_delay_len) // decoder_buffer_delay
          av1_skip(br, buffer_delay_len) // encoder_buffer_delay
          av1_skip(br, 1) // low_delay_mode_flag
        }
      }
      if initial_delay_present {
        if av1_u(br, 1) == 1L {
          av1_skip(br, 4) // initial_display_delay_minus_1[i]
        }
      }
      if i == 0 {
        level0 = lvl
        tier0 = tier
      }
    }
  }
  // max_frame_width / height_minus_1：序列层「最大」尺寸，不是显示尺寸（显示尺寸来自帧头 render_size）——只跳过。
  // 规范顺序：frame_width_bits_minus_1、frame_height_bits_minus_1、max_frame_width_minus_1、max_frame_height_minus_1
  //（首版把 max_w 提到 height_bits 之前 → 真字节解到 Truncated，logs/10 首败）
  let wb = (av1_u(br, 4) + 1L).to_int()
  let hb = (av1_u(br, 4) + 1L).to_int()
  av1_skip(br, wb)
  av1_skip(br, hb)
  let frame_id = if reduced { false } else { av1_u(br, 1) == 1L }
  if frame_id {
    av1_skip(br, 4) // delta_frame_id_length_minus_2
    av1_skip(br, 3) // additional_frame_id_length_minus_1
  }
  av1_skip(br, 1) // use_128x128_superblock
  av1_skip(br, 1) // enable_filter_intra
  av1_skip(br, 1) // enable_intra_edge_filter
  if !reduced {
    av1_skip(br, 1) // enable_interintra_compound
    av1_skip(br, 1) // enable_masked_compound
    av1_skip(br, 1) // enable_warped_motion
    av1_skip(br, 1) // enable_dual_filter
    let order_hint = av1_u(br, 1) == 1L
    if order_hint {
      av1_skip(br, 1) // enable_jnt_comp
      av1_skip(br, 1) // enable_ref_frame_mvs
    }
    // seq_choose_screen_content_tools / seq_force_screen_content_tools / seq_force_integer_mv
    let choose_tools = av1_u(br, 1) == 1L
    let force_tools = if choose_tools { 2 } else { av1_u(br, 1).to_int() }
    if force_tools > 0 {
      if av1_u(br, 1) == 0L {
        av1_skip(br, 1) // seq_force_integer_mv
      }
    }
    if order_hint {
      av1_skip(br, 3) // order_hint_bits_minus_1
    }
  }
  av1_skip(br, 1) // enable_superres
  av1_skip(br, 1) // enable_cdef
  av1_skip(br, 1) // enable_restoration
  // color_config()：位深、单色、色彩描述、色度子采样、采样位置、separate_uv_delta_q
  let high = av1_u(br, 1) == 1L
  // 规范：profile 2 且 high_bitdepth → 读 twelve_bit；否则（profile <= 2）high ? 10 : 8
  let bit_depth = if profile == 2 && high {
    if av1_u(br, 1) == 1L {
      12
    } else {
      10
    }
  } else if high {
    10
  } else {
    8
  }
  // 规范：profile 1 不读 mono_chrome（恒 0）；单色只在 profile 0 / 2 可信
  let mono = if profile == 1 { false } else { av1_u(br, 1) == 1L }
  let color_desc = av1_u(br, 1) == 1L
  let primaries = if color_desc { av1_u(br, 8).to_int() } else { 2 }
  let transfer = if color_desc { av1_u(br, 8).to_int() } else { 2 }
  let matrix = if color_desc { av1_u(br, 8).to_int() } else { 2 }
  let mut ss_x = true
  let mut ss_y = true
  let mut chroma_pos = 0
  let mut full_range = false
  if mono {
    // 单色：color_range 读一位；subsampling 置 (1,1)、采样位置 CSP_UNKNOWN、不读 separate_uv_delta_q（函数返回）
    full_range = av1_u(br, 1) == 1L
  } else if color_desc && primaries == 1 && transfer == 13 && matrix == 0 {
    // sRGB 特例（BT.709 / sRGB / identity）：不读 color_range，置 full；subsampling 置 (0,0)
    full_range = true
    ss_x = false
    ss_y = false
    chroma_pos = -1
    // av1_2 ②：强制 4:4:4 只有 profile 1（8/10 位）或 profile 2 的 12 位才与 seq_profile 表相容
    //（profile 0 只许 4:2:0；profile 2 的 8/10 位只许 4:2:2）——其它组合是非合规码流，不采信
    if profile == 0 || (profile == 2 && bit_depth != 12) {
      raise Av1SeqErr::Av1SeqErrInvalid
    }
  } else {
    full_range = av1_u(br, 1) == 1L
    if profile == 0 {
      ss_x = true
      ss_y = true
    } else if profile == 1 {
      ss_x = false
      ss_y = false
      chroma_pos = -1
    } else if bit_depth == 12 {
      // profile 2 + 12 位才读 subsampling_x / subsampling_y
      ss_x = av1_u(br, 1) == 1L
      ss_y = if ss_x { av1_u(br, 1) == 1L } else { false }
      if !ss_x {
        chroma_pos = -1
      }
    } else {
      ss_x = true
      ss_y = false
      chroma_pos = -1
    }
    if ss_x && ss_y {
      chroma_pos = av1_u(br, 2).to_int()
    }
  }
  // av1_2 ② / av1_3 ①：规范「matrix_coefficients 等于 MC_IDENTITY(0) 时 subsampling_x / subsampling_y 必须都为 0」——
  // 放在所有分支共用处：单色分支把子采样置 (1,1)（color_config 单色分支），同样受此约束
  //（av1_2 只在非 sRGB 分支里判，单色 + 显式 identity 漏掉）。没有色彩描述时 matrix 缺省 2，不触发
  if matrix == 0 && (ss_x || ss_y) {
    raise Av1SeqErr::Av1SeqErrInvalid
  }
  // separate_uv_delta_q：单色时函数已返回（不读）；其它情况读一位。只跳过
  if !mono {
    av1_skip(br, 1)
  }
  av1_skip(br, 1) // film_grain_params_present
  // av1_2 ③：按 open_bitstream_unit，payload 之后是 trailing_bits(obu_size*8 − payloadBits)——规范「Trailing bits semantics」：
  // nbBits 必须大于 0、trailing_one_bit = 1、其后全是 trailing_zero_bit。缺或错 = 序列头不合规，不输出伪序列色彩。
  //（补零到 obu_size 边界规范允许：trailing 1 之后的全 0 位不论多少都合法）
  let remaining = payload.length() * 8 - br.pos
  if remaining < 1 {
    raise Av1SeqErr::Av1SeqErrInvalid
  }
  if av1_u(br, 1) != 1L {
    raise Av1SeqErr::Av1SeqErrInvalid
  }
  for _ in 0..<(remaining - 1) {
    if av1_u(br, 1) != 0L {
      raise Av1SeqErr::Av1SeqErrInvalid
    }
  }
  {
    profile,
    level_idx: level0,
    tier: tier0,
    bit_depth,
    mono,
    ss_x,
    ss_y,
    chroma_pos,
    color_desc,
    primaries,
    transfer,
    matrix,
    full_range,
  }
}

///|
/// 结局归并：已经读出合法序列头就返回 Found（交给调用方与配置交叉核——**已证的冲突不能被后面的截断吞掉**）；
/// 没有头才返回给定的 Absent / Truncated。av1_2 ①：旧版把这两条路分开写，后面的 OBU 一截断就 Truncated →
/// 退回「固定头单独合法」，配置记录与头的位深冲突被掩盖。
fn av1_seq_end(found : Av1Seq?, fallback~ : Av1SeqResult) -> Av1SeqResult {
  match found {
    Some(s) => Av1SeqFound(s)
    None => fallback
  }
}

///|
/// 在 configOBUs 里按 open_bitstream_unit（低开销码流格式）逐条走：obu_header（forbidden 0、type、extension、has_size、
/// reserved 忽略）、obu_size leb128（has_size 必须为 1——isobmff 2.3.4 SHALL；为 0 无法按尺寸走 → 冲突）、payload 按尺寸跳过。
/// 判定顺序（av1_2 ①）：**只凭头字节就能判的规范冲突先于任何截断判定**——forbidden≠0、序列头（type 1）重复 / 不在首位 /
/// 带 extension（序列头不是 layer-specific）、has_size=0 → Av1SeqConflict；然后才读长度和体，长度 / 体不够 → 截断。
/// 已读出的合法序列头不被后面的截断吞掉（返回 Found）；序列头自身不全 → Av1SeqTruncated（此时没有已读出的头）。
/// leb128 尺寸先按 Int64 与剩余字节比再转 Int（2^32−1 转 Int32 会回绕成负数）。
fn av1_seq_from_obus(obus : Bytes) -> Av1SeqResult {
  let n = obus.length()
  let mut pos = 0
  let mut idx = 0
  let mut found : Av1Seq? = None
  while pos < n {
    let h = obus[pos].to_int()
    pos = pos + 1
    if h >> 7 != 0 {
      // obu_forbidden_bit must be 0
      return Av1SeqConflict
    }
    let typ = (h >> 3) & 0xF
    let ext = (h >> 2) & 1
    let has_size = (h >> 1) & 1
    // obu_reserved_1bit：must be 0 但解码器忽略
    if typ == 1 {
      // 序列头至多一条、若有必是第一条 OBU、不是 layer-specific（isobmff 2.3.4）——只凭头字节就能判
      if found is Some(_) {
        return Av1SeqConflict
      }
      if idx != 0 {
        return Av1SeqConflict
      }
      if ext == 1 {
        return Av1SeqConflict
      }
    }
    // av1_3 ②：has_size=0 只凭头字节就能判（isobmff 2.3.4 SHALL 为 1），放在读扩展头之前——
    // 旧版先读扩展头，`2C`（Metadata 带 extension、无 size）单字节被当截断 → 退回固定头单独合法 / 已证头被「恢复」
    if has_size == 0 {
      return Av1SeqConflict
    }
    if ext == 1 {
      if n - pos < 1 {
        return av1_seq_end(found, fallback=Av1SeqTruncated)
      }
      pos = pos + 1 // obu_extension_header：temporal_id 3 / spatial_id 2 / reserved 3
    }
    // leb128：最多 8 字节，第 8 字节最高位必须 0，值 <= 2^32 − 1
    let mut size = 0L
    let mut bytes = 0
    let mut done = false
    while bytes < 8 {
      if n - pos < 1 {
        return av1_seq_end(found, fallback=Av1SeqTruncated)
      }
      let b = obus[pos].to_int()
      pos = pos + 1
      size = size | ((b & 0x7F).to_int64() << (7 * bytes))
      bytes = bytes + 1
      if (b & 0x80) == 0 {
        done = true
        break
      }
    }
    if !done || size > 0xFFFFFFFFL {
      return Av1SeqConflict
    }
    // 先按 Int64 与剩余字节比，再转 Int
    if size > (n - pos).to_int64() {
      return av1_seq_end(found, fallback=Av1SeqTruncated)
    }
    let sz = size.to_int()
    if typ == 1 {
      let payload = obus[pos:pos + sz].to_owned()
      let parsed : Result[Av1Seq, Av1SeqResult] = Ok(
        av1_parse_seq_header(payload),
      ) catch {
        Av1SeqErr::Av1SeqErrTruncated => Err(Av1SeqTruncated)
        Av1SeqErr::Av1SeqErrInvalid => Err(Av1SeqConflict)
      }
      match parsed {
        Ok(s) => found = Some(s)
        Err(r) => return r
      }
    }
    pos = pos + sz
    idx = idx + 1
  }
  av1_seq_end(found, fallback=Av1SeqAbsent)
}

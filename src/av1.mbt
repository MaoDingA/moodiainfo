// ---------- AV1 配置记录（AV1CodecConfigurationRecord，av1-isobmff v1.3.0 §2.3；原文见 av1_1/验证记录/20、21） ----------
// 供 mkv.mbt 的 CodecPrivate（CodecID V_AV1）调用，同包私有、同步纯函数，不新建公开 API。
// Matroska 官方 codec 映射：V_AV1 的 CodecPrivate 就是这个记录（evidence 见 vp9_2/验证记录/10 的 V_AV1 段）。
// 记录 4 字节固定头 + configOBUs（零个或多个 OBU，低开销码流格式，obu_has_size_field 必为 1；至多一个序列头且若有必是第一条）。
// 规范要求记录里的 seq_profile / seq_level_idx_0 / seq_tier_0 / high_bitdepth / twelve_bit / monochrome / 子采样 / 采样位置
// SHALL 等于序列头 OBU 的对应值——有可解析的序列头时逐项交叉核，任一不符整条不采信；序列头截断时保留固定头声明的值、
// 不取码流值；没有序列头时按规范 color_config 的合法组合核固定头。
// 只产出码流写明的事实：不从 profile 猜位深（位深由 high_bitdepth / twelve_bit 按规范 color_config 规则算）、不从
// initial_presentation_delay 推任何东西、不猜 HDR。容器显式字段（Colour > BitsPerChannel 等）由调用方优先。

///|
/// 配置记录 + 序列头里能核实的事实。
priv struct Av1Info {
  /// 0 单色 1 4:2:0 2 4:2:2 3 4:4:4
  chroma : Int32
  /// 8 / 10 / 12
  bit_depth : Int32
  /// 序列头 color_description_present_flag = 1 时才有；否则 -1（规范缺省 2 = unspecified，不报）
  primaries : Int32
  transfer : Int32
  matrix : Int32
  /// 序列头 color_range；没有可解析的序列头 → None
  full_range : Bool?
  /// av1C 固定头的 seq_profile（0..2）、seq_level_idx_0（0..31）、seq_tier_0（只在 level > 7 时有意义）
  profile : Int32
  level : Int32
  tier : Int32
}

///|
/// AV1CodecConfigurationRecord 固定头（零基偏移）：[0] marker(1)=1 version(7)=1；[1] seq_profile(3) seq_level_idx_0(5)；
/// [2] seq_tier_0(1) high_bitdepth(1) twelve_bit(1) monochrome(1) chroma_subsampling_x(1) chroma_subsampling_y(1)
/// chroma_sample_position(2)；[3] reserved(3)=0 initial_presentation_delay_present(1) 然后 delay_minus_one(4) 或 reserved(4)=0；
/// [4..] configOBUs。保留位非 0 → None。
fn av1_parse_config(cp : Bytes) -> Av1Info? {
  if cp.length() < 4 ||
    (cp[0].to_int() & 0x80) == 0 ||
    (cp[0].to_int() & 0x7F) != 1 {
    return None
  }
  let b3 = cp[3].to_int()
  if (b3 & 0xE0) != 0 || ((b3 & 0x10) == 0 && (b3 & 0x0F) != 0) {
    return None
  }
  let profile = cp[1].to_int() >> 5
  let level = cp[1].to_int() & 0x1F
  let b2 = cp[2].to_int()
  let tier = (b2 >> 7) & 1
  let high = (b2 >> 6) & 1
  let twelve = (b2 >> 5) & 1
  let mono = (b2 >> 4) & 1
  let ssx = (b2 >> 3) & 1
  let ssy = (b2 >> 2) & 1
  let pos = b2 & 0x03
  // seq_profile 不大于 2（3..7 保留）；seq_tier[0] 只在 seq_level_idx[0] > 7 时读，否则为 0 → tier=1 且 level<=7 自相矛盾
  if profile > 2 || (tier == 1 && level <= 7) {
    return None
  }
  // chroma_sample_position 保留值 3 整条不采信
  if pos == 3 {
    return None
  }
  // twelve_bit 只在 profile 2 且 high_bitdepth=1 时有意义；其它情况出现 twelve=1 非法
  if twelve == 1 && !(profile == 2 && high == 1) {
    return None
  }
  // 位深（规范 color_config）：profile 2 且 high → twelve ? 12 : 10；其它 profile<=2 → high ? 10 : 8
  let depth = if profile == 2 && high == 1 {
    if twelve == 1 {
      12
    } else {
      10
    }
  } else if high == 1 {
    10
  } else {
    8
  }
  // 单色：只在 profile 0 / 2；序列头把 subsampling 置 (1,1)、采样位置置 CSP_UNKNOWN(0) → 记录必须一致
  if mono == 1 {
    if profile == 1 || ssx != 1 || ssy != 1 || pos != 0 {
      return None
    }
  }
  // (ss_x, ss_y) = (0, 1) 不存在
  if mono == 0 && ssx == 0 && ssy == 1 {
    return None
  }
  // av1_2 ②：序列头只在 4:2:0（ss 都为 1）时读 chroma_sample_position；其它子采样（4:4:4 / 4:2:2）未指定
  // → isobmff 2.3.4：未指定时记录里的 pos SHALL 为 0
  if mono == 0 && !(ssx == 1 && ssy == 1) && pos != 0 {
    return None
  }
  // 没有序列头可核时，按规范的合法子采样组合核固定头（profile 0 → 4:2:0；1 → 4:4:4；2 → 8/10 位 4:2:2、12 位任意）
  let standalone_ok = if mono == 1 {
    true
  } else if profile == 0 {
    ssx == 1 && ssy == 1
  } else if profile == 1 {
    ssx == 0 && ssy == 0
  } else if depth == 12 {
    true
  } else {
    ssx == 1 && ssy == 0
  }
  let chroma = if mono == 1 {
    0
  } else if ssx == 1 && ssy == 1 {
    1
  } else if ssx == 1 {
    2
  } else {
    3
  }
  match av1_seq_from_obus(cp[4:].to_owned()) {
    Av1SeqFound(s) => {
      // SHALL 相等：profile / level / tier / 位深 / 单色 / 子采样；采样位置：头读（4:2:0）时核相等，
      // 头不读（4:4:4 / 4:2:2）时记录里 SHALL 为 0（isobmff 2.3.4，av1_2 ②）
      let ss_match = s.ss_x == (ssx == 1) && s.ss_y == (ssy == 1)
      let pos_match = if s.ss_x && s.ss_y {
        s.chroma_pos == pos
      } else {
        pos == 0
      }
      if s.profile != profile ||
        s.level_idx != level ||
        s.tier != tier ||
        s.bit_depth != depth ||
        s.mono != (mono == 1) ||
        !ss_match ||
        !pos_match {
        return None
      }
      Some({
        chroma,
        bit_depth: depth,
        primaries: if s.color_desc {
          s.primaries
        } else {
          -1
        },
        transfer: if s.color_desc {
          s.transfer
        } else {
          -1
        },
        matrix: if s.color_desc {
          s.matrix
        } else {
          -1
        },
        full_range: Some(s.full_range),
        profile,
        level,
        tier,
      })
    }
    // 没有 configOBUs（Absent）/ 序列头自身不全（Truncated，确实没读到、也没有矛盾）：记录里的固定头仍是容器声明，
    // 单独合法时保留位深 / 色度；码流里的值（色彩）不取。av1_3：这两支原本逐字相同，合并成一支
    Av1SeqAbsent | Av1SeqTruncated =>
      if standalone_ok {
        Some({
          chroma,
          bit_depth: depth,
          primaries: -1,
          transfer: -1,
          matrix: -1,
          full_range: None,
          profile,
          level,
          tier,
        })
      } else {
        None
      }
    // 两条序列头 / 不在首位 / 序列头语义非法 / 无法按尺寸走 OBU → 整条不采信
    Av1SeqConflict => None
  }
}

///|
/// 把配置记录事实补进 MKV 轨的缺值槽：轨里写了的（Colour > BitsPerChannel、色彩三件、Range）一律优先。
fn av1_apply(t : MkvTrack, info : Av1Info) -> Unit {
  if t.grade is None {
    t.grade = Some({
      profile: info.profile,
      constraints: -1,
      level: info.level,
      tier: info.tier,
      compat_rext: false,
      ref_frames: -1L,
      cabac: None,
    })
  }
  if t.bits_per_channel < 1 && t.cp_bit_depth < 1 {
    t.cp_bit_depth = info.bit_depth
  }
  if t.cp_chroma < 0 {
    t.cp_chroma = info.chroma
  }
  if t.primaries < 0 && info.primaries >= 0 {
    t.primaries = info.primaries
  }
  if t.transfer < 0 && info.transfer >= 0 {
    t.transfer = info.transfer
  }
  if t.matrix < 0 && info.matrix >= 0 {
    t.matrix = info.matrix
  }
  if t.full_range is None && info.full_range is Some(_) {
    t.full_range = info.full_range
  }
}

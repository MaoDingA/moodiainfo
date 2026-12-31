///|
// MPEG-1/2 Video 裸流与 MPEG-4 Visual 裸流的识别。
// 只识别不出轨、不新增读取、不改 PS / TS 逻辑。字节依据与可证范围见规范与官方解码器源码：
//   · MPEG-1/2：ISO/IEC 13818-2 6.2.2.1 序列头 / 6.2.2.3 序列扩展（11172-2 同布局）；交叉核 ffmpeg n7.1
//     libavformat/mpegvideodec.c L37–90 `mpegvideo_probe` 与 libavcodec/mpeg12dec.c L1056 `mpeg_decode_sequence_extension`。
//     矩阵四组合位序沿用 ps_video.mbt 已核结论（load_intra = b[11] bit1、load_non_intra = b[11] bit0 或 intra 后的 b[75] bit0）。
//   · MPEG-4 Visual：ISO/IEC 14496-2 起始码表（VOS B0 / VOS End B1 / user_data B2 / GOV B3 / visual_object B5 / VOP B6 /
//     video_object 100–11F / VOL 120–12F）；交叉核 ffmpeg n7.1 libavformat/m4vdec.c `mpeg4video_probe` 与
//     libavcodec/mpeg4videodec.c `decode_vol_header` L2549–2662（VOL：… shape → marker → time_res 16 → marker → fixed_vop 1 →
//     [固定增量 ceil(log2(time_res)) 位，至少 1] → **直接** marker → width 13 → marker → height 13 → marker）与 L3523（0x1B1 = VOS End）。
// 两者各自独立判定，不共用家族名；不推出轨、不解码；扫描限首窗（≤ 512）内、单遍、不增加读请求。
// 本文件注释里的 b[k] = 文件偏移 k（起始码在 0 时）；`s` 参数指起始码位置。
// 每次位读取前核实际剩余：上限 = min(512, 下一个起始码位置, 输入末端)，越界一律拒（不用 −1 代替合法位、不借 VOP 补齐 VOL）。

///|
/// MPEG-1/2 Video 序列头固定部分（12 字节，含起始码）校验。位序（bit 0 = 文件第 0 字节最高位）：
///   0–31 起始码；32–43 horizontal_size_value；44–55 vertical_size_value；56–59 aspect_ratio_information；60–63 frame_rate_code；
///   64–81 bit_rate_value；82 marker；83–92 vbv_buffer_size_value；93 constrained_parameters_flag；
///   94 load_intra_quantiser_matrix；95 load_non_intra_quantiser_matrix。
/// 字节：b[4] hs 高 8；b[5] hs 低 4 | vs 高 4；b[6] vs 低 8；b[7] aspect<<4 | frc；b[8..10) bitrate 高 14；
/// b[10] = 码率低 2 位（bit7–6）| marker（bit5）| vbv 高 5 位（bit4–0）；b[11] = vbv 低 5 位（bit7–3）| constrained（bit2）| load_intra（bit1）| load_non（bit0）。
/// marker 掩码 0x20，与 ps_video.mbt:88「正文第 6 字节 bit 5」及 ffmpeg mpegvideo_probe `ptr[6] & 0x20` 一致。
fn mpeg12_seq_header_ok(data : BytesView, s~ : Int32, n~ : Int32) -> Bool {
  if s + 12 > n {
    return false
  }
  let hs = ((byte_at(data, at=s + 4) << 4) | (byte_at(data, at=s + 5) >> 4)) &
    0xFFF
  let vs = (((byte_at(data, at=s + 5) & 0xF) << 8) | byte_at(data, at=s + 6)) &
    0xFFF
  if hs == 0 || vs == 0 {
    return false
  }
  let aspect = byte_at(data, at=s + 7) >> 4
  // 13818-2 表 6-2.2-1：0000 与 1111 forbidden
  if aspect == 0 || aspect == 15 {
    return false
  }
  let frc = byte_at(data, at=s + 7) & 0xF
  // 13818-2 表 6-4-1：frame_rate_code 1–8
  if frc == 0 || frc > 8 {
    return false
  }
  let br_hi = (byte_at(data, at=s + 8) << 10) |
    (byte_at(data, at=s + 9) << 2) |
    (byte_at(data, at=s + 10) >> 6)
  if br_hi == 0 {
    return false
  }
  // marker bit 82 = b[10] bit5 → 0x20
  if (byte_at(data, at=s + 10) & 0x20) == 0 {
    return false
  }
  true
}

///|
/// 序列头之后的位置（矩阵四组合；`s` = 起始码位置）：无矩阵 → s+12；只 non_intra → s+76；只 intra → s+76
/// （load_non_intra 在 b[75] 最低位）；两矩阵 → s+140。返回 −1 表示读窗不足。
fn mpeg12_after_matrices(data : BytesView, s~ : Int32, n~ : Int32) -> Int32 {
  let load_intra = (byte_at(data, at=s + 11) >> 1) & 1
  if load_intra == 1 {
    if s + 76 > n {
      return -1
    }
    let load_non_after = byte_at(data, at=s + 75) & 1
    if load_non_after == 1 {
      if s + 140 > n {
        return -1
      }
      s + 140
    } else {
      s + 76
    }
  } else {
    let load_non = byte_at(data, at=s + 11) & 1
    if load_non == 1 {
      if s + 76 > n {
        return -1
      }
      s + 76
    } else {
      s + 12
    }
  }
}

///|
/// 起始码 `00 00 01 xx` 是否在 `at`；返回 xx（−1 = 不是）
fn start_code_at(data : BytesView, at~ : Int32, n~ : Int32) -> Int32 {
  if at + 4 > n {
    return -1
  }
  if byte_at(data, at~) == 0 &&
    byte_at(data, at=at + 1) == 0 &&
    byte_at(data, at=at + 2) == 1 {
    byte_at(data, at=at + 3)
  } else {
    -1
  }
}

///|
/// 从 `from` 起找下一个 `00 00 01` 起始码的位置（含 from）；上限 `limit`；找不到返回 limit。
fn next_start_code(data : BytesView, from~ : Int32, limit~ : Int32) -> Int32 {
  let mut i = from
  while i + 4 <= limit {
    if start_code_at(data, at=i, n=limit) >= 0 {
      return i
    }
    i = i + 1
  }
  limit
}

///|
/// MPEG-1/2 Video 裸流识别：文件以序列头 `00 00 01 B3` 起、序列头合法、矩阵四组合定位后**紧跟合法后继结构**
/// （序列扩展 B5〔identifier 须为 1、marker 须为 1〕或图像起始码 00 或 user_data B2 或 GOV B8），且首窗（≤ 512）内
/// 能看到图像起始码 00 00 01 00（ffmpeg 的 seq/pic 结构要求子集：只认「有图像」的流，不认孤立序列头）。不扫载荷、不推出轨。
fn mpeg12_video_header_ok(data : BytesView) -> Bool {
  let n = data.length()
  if n < 16 {
    return false
  }
  if start_code_at(data, at=0, n~) != 0xB3 {
    return false
  }
  if !mpeg12_seq_header_ok(data, s=0, n~) {
    return false
  }
  let after = mpeg12_after_matrices(data, s=0, n~)
  if after < 0 {
    return false
  }
  let sc = start_code_at(data, at=after, n~)
  if sc < 0 {
    return false
  }
  // 结构化单遍（纠偏：原版直接扫图像起始码，中间插入的 PS pack / PES / B7 会被跳过借到后面的图像）：
  // 从序列头后起按起始码对齐走，只允许 13818-2 视频层的合法相邻结构——
  //   B5 序列扩展（只在首个后继位置核 identifier 0001 + marker）、B2 user_data、B8 GOV、00 图像；
  //   B7 sequence_end_code → 序列结束，停（后面不再认）；其它任何起始码（BA pack、BC–FF PES、保留）→ 拒。
  // 非起始码字节按 1 字节步进跳过（user_data / 扩展 payload 内不扫、不读）。
  let limit = if n < 512 { n } else { 512 }
  let mut i = after
  let mut ext_checked = false
  while i + 4 <= limit {
    let c = start_code_at(data, at=i, n~)
    if c < 0 {
      i = i + 1
      continue
    }
    if c == 0x00 {
      return true
    } else if c == 0xB5 {
      // 序列扩展只允许出现在后继首个位置；identifier 0001 + marker
      if ext_checked || i != after {
        return false
      }
      if i + 10 > n {
        return false
      }
      if byte_at(data, at=i + 4) >> 4 != 1 {
        return false
      }
      if (byte_at(data, at=i + 7) & 0x01) == 0 {
        return false
      }
      ext_checked = true
      i = i + 10
    } else if c == 0xB2 || c == 0xB8 {
      i = i + 4
    } else if c == 0xB7 {
      // sequence_end_code：序列结束，之后不应再有图像
      return false
    } else {
      return false
    }
  }
  false
}

///|
/// 有界位读取器：`base` 为起始位（绝对），`end_bit` 为读取上限（绝对，不含）；越界读返回 −1。
priv struct M4Bits {
  data : BytesView
  base : Int32
  end_bit : Int32
}

///|
fn M4Bits::make(data : BytesView, at~ : Int32, n~ : Int32) -> M4Bits {
  // 读取上限 = min(512, 下一个起始码位置, 输入末端)——头必须在这个范围内完整
  let hard = if n < 512 { n } else { 512 }
  let nxt = next_start_code(data, from=at + 4, limit=hard)
  { data, base: (at + 4) * 8, end_bit: nxt * 8, }
}

///|
fn M4Bits::b1(self : M4Bits, bit : Int32) -> Int32 {
  if self.base + bit + 1 > self.end_bit {
    -1
  } else {
    bits_be(self.data, bit=self.base + bit, n=1)
  }
}

///|
fn M4Bits::bn(self : M4Bits, bit : Int32, k : Int32) -> Int32 {
  if k <= 0 || self.base + bit + k > self.end_bit {
    -1
  } else {
    bits_be(self.data, bit=self.base + bit, n=k)
  }
}

///|
/// MPEG-4 Visual VOL 头**一次有界解析**：`at` 指向 `00 00 01 2x`。按 14496-2 video_object_layer() 字段顺序逐位读
/// （ffmpeg decode_vol_header L2549–2662 同序），每个可选字段与每次位读取前核实际剩余；三个 marker、尺寸与时基非 0 必核。
/// 不支持的形态明示拒：binary / binary-only shape、vbv_parameters=1。
/// 返回 vop_time_increment 位数（≥ 1，供同一 VOL 对应的 VOP 头校验）；读窗不足 / 越界 / 不支持 → −1（缺证不认）。
fn mpeg4_vol_parse(data : BytesView, at~ : Int32, n~ : Int32) -> Int32 {
  if at + 14 > n {
    return -1
  }
  let r = M4Bits::make(data, at~, n~)
  // random_accessible_vol 1
  if r.b1(0) < 0 {
    return -1
  }
  // video_object_type_indication 8：1–7、9–0x0D 公开已定义；0 / 8 / 0x0E+ 不认
  let vo_type = r.bn(1, 8)
  if vo_type < 0 || vo_type == 0 || vo_type == 8 || vo_type >= 0x0E {
    return -1
  }
  // is_object_layer_identifier 1；=1 时 vo_ver_id 4 + vo_priority 3
  let is_ol = r.b1(9)
  if is_ol < 0 {
    return -1
  }
  let mut p = 10
  if is_ol == 1 {
    p = 17
  }
  // aspect_ratio_info 4：0000 forbidden；1111 = extended（par 8 + 8）
  let aspect = r.bn(p, 4)
  if aspect < 0 || aspect == 0 {
    return -1
  }
  p = p + 4
  if aspect == 15 {
    if r.bn(p, 16) < 0 {
      return -1
    }
    p = p + 16
  }
  // vol_control_parameters 1；=1 时 chroma 2 + low_delay 1 + vbv_parameters 1（=1 不支持，拒）
  let vc = r.b1(p)
  if vc < 0 {
    return -1
  }
  p = p + 1
  if vc == 1 {
    let vbv_flag = r.b1(p + 3)
    if vbv_flag < 0 {
      return -1
    }
    if vbv_flag == 1 {
      return -1
    }
    p = p + 4
  }
  // video_object_layer_shape 2：只认 rectangular（0）
  let shape = r.bn(p, 2)
  if shape < 0 || shape != 0 {
    return -1
  }
  p = p + 2
  // marker
  if r.b1(p) != 1 {
    return -1
  }
  p = p + 1
  // vop_time_increment_resolution 16：非 0
  let time_res = r.bn(p, 16)
  if time_res <= 0 {
    return -1
  }
  p = p + 16
  // marker
  if r.b1(p) != 1 {
    return -1
  }
  p = p + 1
  // fixed_vop_rate 1；=1 时 fixed_vop_time_increment 位数 = ceil(log2(time_res))，至少 1、至多 16
  let fixed_vop = r.b1(p)
  if fixed_vop < 0 {
    return -1
  }
  p = p + 1
  if fixed_vop == 1 {
    let mut bits = 1
    let mut v = time_res - 1
    while v > 1 {
      bits = bits + 1
      v = v >> 1
    }
    if bits > 16 || r.bn(p, bits) < 0 {
      return -1
    }
    p = p + bits
  }
  // marker → width 13 → marker → height 13 → marker（ffmpeg L2651–2658：fixed_vop 后直接到这里）
  if r.b1(p) != 1 {
    return -1
  }
  p = p + 1
  let width = r.bn(p, 13)
  if width <= 0 {
    return -1
  }
  p = p + 13
  if r.b1(p) != 1 {
    return -1
  }
  p = p + 1
  let height = r.bn(p, 13)
  if height <= 0 {
    return -1
  }
  p = p + 13
  if r.b1(p) != 1 {
    return -1
  }
  // vop_time_increment 位数（供 VOP 头校验）
  let mut bits = 1
  let mut v = time_res - 1
  while v > 1 {
    bits = bits + 1
    v = v >> 1
  }
  bits
}

///|
/// MPEG-4 VOP 头校验：`at` 指向 `00 00 01 B6`，`tib` 来自同一 VOL 的 mpeg4_vol_parse 返回值。
/// 按 14496-2 video_object_plane() 必要字段：vop_coding_type 2 → modulo_time_base（每位 1 则继续、0 止，上限 8）→ marker 1 →
/// vop_time_increment（tib 位）→ marker 1 → vop_coded 1。两个 marker 必核；读取上限 = min(512, 下个起始码, 末端)。
fn mpeg4_vop_ok(
  data : BytesView,
  at~ : Int32,
  n~ : Int32,
  tib~ : Int32,
) -> Bool {
  if tib < 1 || at + 6 > n {
    return false
  }
  let r = M4Bits::make(data, at~, n~)
  if r.bn(0, 2) < 0 {
    return false
  }
  let mut p = 2
  let mut mtb = 0
  let mut stop = false
  while mtb < 8 {
    let v = r.b1(p)
    if v < 0 {
      return false
    }
    p = p + 1
    if v == 0 {
      stop = true
      break
    }
    mtb = mtb + 1
  }
  if !stop {
    return false
  }
  if r.b1(p) != 1 {
    return false
  }
  p = p + 1
  if r.bn(p, tib) < 0 {
    return false
  }
  p = p + tib
  if r.b1(p) != 1 {
    return false
  }
  p = p + 1
  r.b1(p) >= 0
}

///|
/// MPEG-4 Visual 裸流识别：文件以 VOS `B0` / visual_object `B5` / video_object `00–1F` / VOL `20–2F` 起；
/// 首窗内单遍扫起始码，**序列状态机**：
///   · 必须先有合法 VOL（记其 tib），其后才接受 VOP；VOP 在 VOL 前 → 不算；
///   · VOP 必须带合法头（mpeg4_vop_ok，用对应 VOL 的 tib）；**VOL 之后出现的任何 B6 若头不合法 → 整体拒**（不扫过借后面的 VOP）；
///   · **清状态的边界**：video_object `00–1F`（新对象）、VOS `B0`（新序列）、visual_object `B5`（对象切换）都清当前 VOL 与 vop_ok，
///     后续 VOP 不得借前一时基；user_data `B2` / GOV `B3` 是同一 VOL 内的辅助结构，不重置（joint2 纠偏：原 B0/B5 与 B2/B3 同分支跳过）；
///   · B1 = Visual Object Sequence End（合法尾码，非保留）：出现后序列已结束，其后的 VOP 不再计入；
///   · 混流结构校验：MPEG-PS pack `BA`、PES `BC–FF`（含视频 E0–EF、音频 C00–DF）、TS 同步 47 等不属于 MPEG-4 Visual
///     起始码空间（14496-2 表 6-1：VOS B0、VOS End B1、user_data B2、GOV B3、VOP B6、slice B7、ext B8、video_object 00–1F、
///     VOL 20–2F）→ 一律拒（不以「BA 不在 ffmpeg reserved 计数」放过；B4 / B9 / 0x30–0xAF / 0xC4+ 为未定义或保留，同拒）。
/// 返回 = 有合法 VOL 且其后（序列结束前）有合法 VOP。
fn mpeg4_visual_header_ok(data : BytesView) -> Bool {
  let n = data.length()
  if n < 8 {
    return false
  }
  let first = start_code_at(data, at=0, n~)
  let first_ok = first == 0xB0 ||
    first == 0xB5 ||
    (first >= 0x00 && first <= 0x2F)
  if !first_ok {
    return false
  }
  let limit = if n < 512 { n } else { 512 }
  // 状态：vol_tib = 当前合法 VOL 的 tib（−1 = 无）；vop_ok = 当前 VOL 之后已有合法 VOP；ended = B1 后
  // 纠偏（原版只认首个 VOL）：**每个 VOL 都解析**，新的合法 VOL 替换当前 tib 并清 vop_ok（新对象层 → 重新要求 VOP）；
  // VOL 解析失败 → 整体拒（声明了 VOL 但不完整 / 不支持，缺证不认，不借旧 VOL）。
  // video_object（00–1F）= 新对象开始 → 清当前 VOL 与 vop_ok（每个 VOP 必须对应当前合法 VOL）。
  // VOP 用**当前** VOL 的 tib 核：VOL 前 VOP 不计；VOL 后 VOP 头不合法 → 整体拒。
  let mut vol_tib = -1
  let mut vop_ok = false
  let mut ended = false
  let mut i = 0
  while i + 4 <= limit {
    let sc = start_code_at(data, at=i, n~)
    if sc >= 0 {
      if ended {
        // 序列已结束（B1 之后）：后续起始码不属于本序列——直接停
        break
      }
      if sc >= 0x00 && sc <= 0x1F {
        // video_object：新对象开始，清状态（后续须有自己的 VOL）
        vol_tib = -1
        vop_ok = false
      } else if sc >= 0x20 && sc <= 0x2F {
        let t = mpeg4_vol_parse(data, at=i, n~)
        if t < 1 {
          return false
        }
        vol_tib = t
        vop_ok = false
      } else if sc == 0xB6 {
        if vol_tib >= 1 {
          if !mpeg4_vop_ok(data, at=i, n~, tib=vol_tib) {
            return false
          }
          vop_ok = true
        }
      } else if sc == 0xB0 || sc == 0xB5 {
        // VOS B0 = 新序列、visual_object B5 = 对象切换：与 video_object 同样清状态（后续须有自己的 VOL）——
        // 纠偏（joint2）：原与 B2/B3 同分支直接跳过，VOP 可借前一时基
        vol_tib = -1
        vop_ok = false
      } else if sc == 0xB2 || sc == 0xB3 {
        // user_data / GOV：不核、不重置（同一 VOL 内的辅助结构）
        ()
      } else if sc == 0xB1 {
        ended = true
      } else {
        // 其余（B4、B7、B8、B9、0x30–0xAF、0xBA pack、0xBC–0xFF PES、0xC4+、TS 47 等）→ 混流 / 保留 → 拒
        return false
      }
      i = i + 4
    } else {
      i = i + 1
    }
  }
  vol_tib >= 1 && vop_ok
}

///|
/// avc.mbt 的白盒测试：AVCDecoderConfigurationRecord + SPS 解析。
/// 两组夹具：① ffmpeg 9.0.2_1 libx264 真文件的 CodecPrivate 字面量（W/avc1/samples，字节用 mkv_child 探针取出，
/// 见 logs/12_avcc_bytes.log）；② 测试内自写的位写入器按 ISO 14496-10 7.3.2.1 构造 SPS（独立于解析器），
/// 覆盖裁剪 / MBAFF / VUI / 缩放列表 / 分平面 / 各种截断与非法。合成单测，不计 MediaInfo 字段覆盖率。

///|
/// 位写入器（MSB 先行）。
priv struct AvcW {
  bytes : Array[Byte]
  mut nbits : Int32
}

///|
fn avcw_new() -> AvcW {
  { bytes: [], nbits: 0, }
}

///|
fn avcw_put(w : AvcW, v : Int64, n : Int32) -> Unit {
  for i = n - 1; i >= 0; i = i - 1 {
    let bit = ((v >> i) & 1L).to_byte()
    if w.nbits == 0 {
      // 新字节的第一位放在最高位
      w.bytes.push(bit << 7)
      w.nbits = 1
    } else {
      let last = w.bytes.length() - 1
      w.bytes[last] = w.bytes[last] | (bit << (7 - w.nbits))
      w.nbits = w.nbits + 1
      if w.nbits == 8 {
        w.nbits = 0
      }
    }
  }
}

///|
fn avcw_ue(w : AvcW, v : Int64) -> Unit {
  // v ≥ 0：k = v + 1，前导零 = floor(log2 k)
  let k = v + 1L
  let mut z = 0
  let mut kk = k
  while kk > 1L {
    kk = kk >> 1
    z = z + 1
  }
  for _ in 0..<z {
    avcw_put(w, 0L, 1)
  }
  avcw_put(w, k, z + 1)
}

///|
fn avcw_se(w : AvcW, v : Int64) -> Unit {
  if v > 0L {
    avcw_ue(w, 2L * v - 1L)
  } else {
    avcw_ue(w, -2L * v)
  }
}

///|
/// 加 rbsp_stop_one_bit 并补零，再按规范插防竞争字节（两个 00 后跟 ≤ 03 时插 03），输出 NAL 体。
fn avcw_rbsp(w : AvcW) -> Bytes {
  avcw_put(w, 1L, 1)
  while w.nbits != 0 {
    avcw_put(w, 0L, 1)
  }
  let raw = Bytes::from_array(w.bytes)
  let out : Array[Byte] = []
  let mut zeros = 0
  for b in raw {
    if zeros >= 2 && b.to_int() <= 3 {
      out.push(b'\x03')
      zeros = 0
    }
    out.push(b)
    zeros = if b == b'\x00' { zeros + 1 } else { 0 }
  }
  Bytes::from_array(out)
}

///|
/// 一个 SPS NAL（默认 nal_ref_idc 3、type 7；测非法头时换 `header`）。
fn avcw_nal(rbsp : Bytes, header~ : Byte = b'\x67') -> Bytes {
  Bytes::makei(1, fn(_) { header }) + rbsp
}

///|
/// 按规范顺序写一个 SPS 的 RBSP（不含 NAL 头）。`vui` 为 None 不写 VUI。
fn avcw_sps(
  profile~ : Int32 = 66,
  chroma~ : Int32 = 1,
  separate~ : Bool = false,
  bd_luma~ : Int32 = 8,
  bd_chroma~ : Int32 = 8,
  scaling~ : Int32 = 0,
  w_mbs~ : Int64 = 3L,
  h_map~ : Int64 = 3L,
  frame_only~ : Bool = true,
  crop~ : (Int64, Int64, Int64, Int64)? = None,
  vui~ : ((AvcW) -> Unit)? = None,
) -> Bytes {
  let w = avcw_new()
  avcw_put(w, profile.to_int64(), 8)
  avcw_put(w, 0xC0L, 8) // constraint_set flags
  avcw_put(w, 10L, 8) // level_idc 1.0
  avcw_ue(w, 0L) // seq_parameter_set_id
  if avc_high_profile(profile) {
    avcw_ue(w, chroma.to_int64())
    if chroma == 3 {
      avcw_put(w, if separate { 1L } else { 0L }, 1)
    }
    avcw_ue(w, (bd_luma - 8).to_int64())
    avcw_ue(w, (bd_chroma - 8).to_int64())
    avcw_put(w, 0L, 1) // qpprime_y_zero_transform_bypass_flag
    avcw_put(w, if scaling > 0 { 1L } else { 0L }, 1)
    if scaling > 0 {
      // 第 2 个（16 项）和第 7 个（64 项）scaling list 存在：
      // 模式 1：每个元素都写 delta_scale=0（nextScale 一直是 8，普通 0 差值后面还要读）；
      // 模式 2：第一个元素写 delta_scale=-8（8−8 → nextScale=0，之后不再读）——规范 7.3.2.1.1.1 的口径
      // 列表条数：4:4:4 是 12 条、其它 8 条（第 0..5 条 16 项、第 6..11 条 64 项）
      let lists = if chroma == 3 { 12 } else { 8 }
      for i = 0; i < lists; i = i + 1 {
        let present = i == 1 || i == 6
        avcw_put(w, if present { 1L } else { 0L }, 1)
        if present {
          let size = if i < 6 { 16 } else { 64 }
          if scaling == 1 {
            for _ in 0..<size {
              avcw_se(w, 0L)
            }
          } else {
            avcw_se(w, -8L)
          }
        }
      }
    }
  }
  avcw_ue(w, 0L) // log2_max_frame_num_minus4
  avcw_ue(w, 2L) // pic_order_cnt_type = 2
  avcw_ue(w, 1L) // max_num_ref_frames
  avcw_put(w, 0L, 1) // gaps_in_frame_num_value_allowed_flag
  avcw_ue(w, w_mbs)
  avcw_ue(w, h_map)
  avcw_put(w, if frame_only { 1L } else { 0L }, 1)
  if !frame_only {
    avcw_put(w, 0L, 1) // mb_adaptive_frame_field_flag
  }
  avcw_put(w, 1L, 1) // direct_8x8_inference_flag
  match crop {
    Some((l, r, t, b)) => {
      avcw_put(w, 1L, 1)
      avcw_ue(w, l)
      avcw_ue(w, r)
      avcw_ue(w, t)
      avcw_ue(w, b)
    }
    None => avcw_put(w, 0L, 1)
  }
  match vui {
    Some(f) => {
      avcw_put(w, 1L, 1)
      f(w)
    }
    None => avcw_put(w, 0L, 1)
  }
  avcw_rbsp(w)
}

///|
/// VUI：aspect(1 方形) → overscan 无 → video_signal_type（video_format 5 / full_range / colour_description）
/// → chroma_loc（可选，两个 ue(0)）→ timing（可选：num_units / time_scale / fixed）→ nal_hrd_parameters_present_flag
///（AVC 的 vui_timing_info 没有 poc_proportional_to_timing_flag）→ 有则 hrd_parameters → vcl_hrd_parameters_present_flag
/// → 有则 hrd_parameters → 任一 HRD 存在才 low_delay_hrd_flag（一次）→ pic_struct 无 → bitstream_restriction 无（mkv_timing3 改正）。
fn avcw_vui_colour(
  full_range~ : Bool = false,
  primaries~ : Int32 = 1,
  transfer~ : Int32 = 1,
  matrix~ : Int32 = 1,
  with_desc~ : Bool = true,
  timing_after~ : Bool = false,
  num_units~ : Int64 = 1L,
  time_scale~ : Int64 = 20L,
  fixed~ : Bool = true,
  hrd~ : Bool = false,
  vcl~ : Bool = false,
  chroma_loc~ : Bool = false,
) -> (AvcW) -> Unit {
  fn(w) {
    avcw_put(w, 1L, 1) // aspect_ratio_info_present
    avcw_put(w, 1L, 8) // aspect_ratio_idc = 1 square
    avcw_put(w, 0L, 1) // overscan_info_present
    avcw_put(w, 1L, 1) // video_signal_type_present
    avcw_put(w, 5L, 3) // video_format
    avcw_put(w, if full_range { 1L } else { 0L }, 1)
    avcw_put(w, if with_desc { 1L } else { 0L }, 1)
    if with_desc {
      avcw_put(w, primaries.to_int64(), 8)
      avcw_put(w, transfer.to_int64(), 8)
      avcw_put(w, matrix.to_int64(), 8)
    }
    avcw_put(w, if chroma_loc { 1L } else { 0L }, 1) // chroma_loc_info_present
    if chroma_loc {
      avcw_ue(w, 0L)
      avcw_ue(w, 0L)
    }
    if timing_after {
      avcw_put(w, 1L, 1) // timing_info_present
      avcw_put(w, num_units, 32) // num_units_in_tick
      avcw_put(w, time_scale, 32) // time_scale
      avcw_put(w, if fixed { 1L } else { 0L }, 1) // fixed_frame_rate_flag
    } else {
      avcw_put(w, 0L, 1) // timing_info_present
    }
    avcw_put(w, if hrd { 1L } else { 0L }, 1) // nal_hrd_parameters_present_flag
    if hrd {
      avcw_hrd(w)
    }
    avcw_put(w, if vcl { 1L } else { 0L }, 1) // vcl_hrd_parameters_present_flag
    if vcl {
      avcw_hrd(w)
    }
    if hrd || vcl {
      avcw_put(w, 0L, 1) // low_delay_hrd_flag：任一 HRD 存在才写、只写一次
    }
    avcw_put(w, 0L, 1) // pic_struct_present_flag
    avcw_put(w, 0L, 1) // bitstream_restriction
  }
}

///|
/// 最小 hrd_parameters（ISO 14496-10 E.1.2）：cpb_cnt_minus1 ue(0)、bit_rate_scale u(4)、cpb_size_scale u(4)、
/// cpb[0] 的 bit_rate_value_minus1 ue(0) / cpb_size_value_minus1 ue(0) / cbr_flag 0、四个长度字段各 **u(5)**
///（mkv_timing2 写成 4 位、还漏了 vcl 标志）。
fn avcw_hrd(w : AvcW) -> Unit {
  avcw_ue(w, 0L)
  avcw_put(w, 0L, 4)
  avcw_put(w, 0L, 4)
  avcw_ue(w, 0L)
  avcw_ue(w, 0L)
  avcw_put(w, 0L, 1)
  avcw_put(w, 0L, 5)
  avcw_put(w, 0L, 5)
  avcw_put(w, 0L, 5)
  avcw_put(w, 0L, 5)
}

///|
/// 一个最小的 PPS NAL（不解析，只占位）。
fn avcw_pps() -> Bytes {
  b"\x68\xEB\xEC\xB2\x2C"
}

///|
/// AVCDecoderConfigurationRecord（零基偏移）：[0] 版本 / [1] profile / [2] 兼容 / [3] 级别 /
/// [4] 0xFF（保留 6 位全 1 + lengthSizeMinusOne=3）/ [5] 0xE1（保留 3 位全 1 + 1 个 SPS）/ [6..] SPS 长度 + NAL /
/// 1 个 PPS / 可选扩展字段。
fn avcw_avcc(
  sps : Bytes,
  pps~ : Bytes = avcw_pps(),
  version~ : Byte = b'\x01',
  byte4~ : Byte = b'\xFF',
  profile~ : Byte = b'\x42',
  sps_len~ : Int32? = None,
  sps2~ : Bytes? = None,
  with_pps~ : Bool = true,
  ext~ : Bytes = b"",
) -> Bytes {
  let sl = match sps_len {
    Some(v) => v
    None => sps.length()
  }
  let n_sps = if sps2 is Some(_) { 2 } else { 1 }
  let mut out = Bytes::makei(1, fn(_) { version }) +
    Bytes::makei(1, fn(_) { profile }) +
    b"\xC0\x0A" +
    Bytes::makei(1, fn(_) { byte4 }) +
    Bytes::makei(1, fn(_) { (0xE0 | n_sps).to_byte() }) +
    Bytes::makei(1, fn(_) { (sl >> 8).to_byte() }) +
    Bytes::makei(1, fn(_) { (sl & 0xFF).to_byte() }) +
    sps
  match sps2 {
    Some(s2) => {
      let l2 = s2.length()
      out = out +
        Bytes::makei(1, fn(_) { (l2 >> 8).to_byte() }) +
        Bytes::makei(1, fn(_) { (l2 & 0xFF).to_byte() }) +
        s2
    }
    None => ()
  }
  if with_pps {
    out = out +
      b"\x01" +
      Bytes::makei(1, fn(_) { (pps.length() >> 8).to_byte() }) +
      Bytes::makei(1, fn(_) { (pps.length() & 0xFF).to_byte() }) +
      pps
  } else {
    out = out + b"\x00"
  }
  out + ext
}

///|
/// 十六进制字串 → 字节（真文件 CodecPrivate 字面量用）。
fn avc_hex(hex : String) -> Bytes {
  Bytes::makei(hex.length() / 2, fn(i) {
    let hi = hex[2 * i].to_int()
    let lo = hex[2 * i + 1].to_int()
    (((if hi >= 97 { hi - 97 + 10 } else { hi - 48 }) << 4) |
    (if lo >= 97 { lo - 97 + 10 } else { lo - 48 })).to_byte()
  })
}

///|
/// ffmpeg libx264 真文件的 CodecPrivate（W/avc1/samples，mkv_child 探针取出的十六进制，logs/12）。
/// 六件：base 4:2:0 8 位、high10 4:2:0 10 位 Full、high422、high444、裁剪 56x56、high444 无颜色参数。
let avc_real_base420 = "0142c00affe1001a6742c00ad90426c05a810100a000000300200000030281e244c901000568cb83cb20"

///|
let avc_real_high10 = "016e000affe10019676e000aa6cd94426c05b2000003000200000300281e244b2c01000668ebe3cb22c0fdfafa00"

///|
let avc_real_high422 = "017a000affe10018677a000abcd94426c044000003000400000300503c48965801000668ebe3cb22c0fef8f800"

///|
let avc_real_high444 = "01f4000affe1001767f4000a919b2884d80880000003008000000a078912cb01000668ebe3c44844fff8f800"

///|
let avc_real_crop = "0164000affe100196764000aacd94427965c0440000003004000000503c489658001000668ebe3cb22c0fdf8f800"

///|
test "avc：真文件 avcC（libx264 baseline 4:2:0 8 位）——64x64、4:2:0、8 位、逐行；VUI 只给了 matrix=BT.709，原色 / 传递是 2 → 留空；full_range=false" {
  let cp = avc_hex(avc_real_base420)
  assert_eq(cp.length(), 42)
  assert_eq(cp[0], b'\x01')
  assert_eq(cp[4], b'\xFF')
  assert_eq(cp[5], b'\xE1')
  assert_eq(avc_be16(cp, 6), 26L)
  let info = match avc_parse_config(cp) {
    Some(x) => x
    None => fail("真文件的 avcC 应能解析")
  }
  assert_eq(info.width, 64)
  assert_eq(info.height, 64)
  assert_eq(info.chroma, 1)
  assert_eq(info.bit_depth, 8)
  assert_eq(info.primaries, -2)
  assert_eq(info.transfer, -2)
  assert_eq(info.matrix, 1)
  assert_eq(info.full_range, Some(false))
  assert_eq(info.frame_only, Some(true))
}

///|
test "avc：真文件 avcC——high10 4:2:0 10 位 Full（扩展尾 fd fa fa 00 按掩码 = chroma 1 / 10 / 10 / 0 条扩展）；high422 → 4:2:2；high444 → 4:4:4；裁剪 56x56" {
  let cp10 = avc_hex(avc_real_high10)
  assert_eq(cp10.length(), 46)
  assert_eq(cp10[42], b'\xFD')
  let i10 = match avc_parse_config(cp10) {
    Some(x) => x
    None => fail("high10 真文件应能解析")
  }
  assert_eq(i10.bit_depth, 10)
  assert_eq(i10.chroma, 1)
  assert_eq(i10.full_range, Some(true))
  assert_eq((i10.width, i10.height), (64, 64))
  let i422 = avc_parse_config(avc_hex(avc_real_high422)).unwrap()
  assert_eq(i422.chroma, 2)
  assert_eq(i422.bit_depth, 8)
  // high422 这份造样本时没给 -color_range：SPS 的 VUI 没写 video_signal_type → full_range 来自不了 SPS
  //（容器 Colour > Range 另有，轨元素优先；ffprobe 的 color_range=tv 是从容器读的）
  assert_eq(i422.full_range, None)
  let i444 = avc_parse_config(avc_hex(avc_real_high444)).unwrap()
  assert_eq(i444.chroma, 3)
  assert_eq(i444.primaries, -1)
  assert_eq(i444.full_range, None)
  let ic = avc_parse_config(avc_hex(avc_real_crop)).unwrap()
  assert_eq((ic.width, ic.height), (56, 56))
  // 第六份（high444 无颜色参数）与第四份字节相同
  assert_eq(
    avc_real_high444, "01f4000affe1001767f4000a919b2884d80880000003008000000a078912cb01000668ebe3c44844fff8f800",
  )
}

///|
test "avc：自造 SPS——无 VUI 颜色全空、逐行；裁剪单位按色度：4:2:0 x=2/y=2·fmo、4:2:2 x=2/y=1、4:4:4 1:1；单色；MBAFF 高度×2 且不猜隔行" {
  let base = avc_parse_config(avcw_avcc(avcw_nal(avcw_sps(w_mbs=3L, h_map=3L)))).unwrap()
  assert_eq(
    (base.width, base.height, base.chroma, base.bit_depth),
    (64, 64, 1, 8),
  )
  assert_eq((base.primaries, base.transfer, base.matrix), (-1, -1, -1))
  assert_eq(base.full_range, None)
  assert_eq(base.frame_only, Some(true))
  // 4:2:0：crop 2/2/2/2 → 64 − 2·4 = 56 两边
  let c420 = avc_parse_config(
    avcw_avcc(avcw_nal(avcw_sps(profile=100, crop=Some((2L, 2L, 2L, 2L))))),
  ).unwrap()
  assert_eq((c420.width, c420.height), (56, 56))
  // 4:2:2：y 单位是 1·fmo → 高 64 − 4 = 60
  let c422 = avc_parse_config(
    avcw_avcc(
      avcw_nal(avcw_sps(profile=100, chroma=2, crop=Some((2L, 2L, 2L, 2L)))),
    ),
  ).unwrap()
  assert_eq((c422.width, c422.height, c422.chroma), (56, 60, 2))
  // 4:4:4：x/y 单位 1 → 60x60
  let c444 = avc_parse_config(
    avcw_avcc(
      avcw_nal(avcw_sps(profile=100, chroma=3, crop=Some((2L, 2L, 2L, 2L)))),
    ),
  ).unwrap()
  assert_eq((c444.width, c444.height, c444.chroma), (60, 60, 3))
  // 单色：x 单位 1，y 单位 fmo
  let mono = avc_parse_config(
    avcw_avcc(
      avcw_nal(avcw_sps(profile=100, chroma=0, crop=Some((2L, 2L, 2L, 2L)))),
    ),
  ).unwrap()
  assert_eq((mono.width, mono.height, mono.chroma), (60, 60, 0))
  // MBAFF：frame_mbs_only=0 → 高度 = map_units·16·2，隔行不猜
  let mbaff = avc_parse_config(
    avcw_avcc(avcw_nal(avcw_sps(w_mbs=3L, h_map=3L, frame_only=false))),
  ).unwrap()
  assert_eq((mbaff.width, mbaff.height), (64, 128))
  assert_eq(mbaff.frame_only, None)
  // 分平面（chroma 3 + separate_colour_plane_flag）：裁剪单位 1:fmo，色度按 4:4:4
  let sep = avc_parse_config(
    avcw_avcc(
      avcw_nal(
        avcw_sps(
          profile=100,
          chroma=3,
          separate=true,
          frame_only=false,
          crop=Some((1L, 1L, 1L, 1L)),
        ),
      ),
    ),
  ).unwrap()
  assert_eq((sep.width, sep.height, sep.chroma), (62, 124, 3))
}

///|
test "avc：自造 SPS——VUI 颜色：原色/传递/矩阵照记、值 2 → -2、full_range 照记；video_signal 没写 → None；带时序也不报帧率；高档位深 10/12 与缩放列表" {
  let c = avc_parse_config(
    avcw_avcc(
      avcw_nal(
        avcw_sps(
          vui=Some(
            avcw_vui_colour(full_range=true, primaries=9, transfer=16, matrix=1),
          ),
        ),
      ),
    ),
  ).unwrap()
  assert_eq((c.primaries, c.transfer, c.matrix), (9, 16, 1))
  assert_eq(c.full_range, Some(true))
  let u = avc_parse_config(
    avcw_avcc(
      avcw_nal(
        avcw_sps(vui=Some(avcw_vui_colour(primaries=2, transfer=2, matrix=2))),
      ),
    ),
  ).unwrap()
  assert_eq((u.primaries, u.transfer, u.matrix), (-2, -2, -2))
  let nd = avc_parse_config(
    avcw_avcc(avcw_nal(avcw_sps(vui=Some(avcw_vui_colour(with_desc=false))))),
  ).unwrap()
  assert_eq((nd.primaries, nd.transfer, nd.matrix), (-1, -1, -1))
  assert_eq(nd.full_range, Some(false))
  let t = avc_parse_config(
    avcw_avcc(avcw_nal(avcw_sps(vui=Some(avcw_vui_colour(timing_after=true))))),
  ).unwrap()
  assert_eq(t.matrix, 1)
}

///|
/// 位串字面量 → 字节（MSB 先行，长度补到整字节、末尾不加 rbsp 尾位）——与 avcw_put 无关的独立造数。
fn avcw_bits(bits : String) -> Bytes {
  let n = (bits.length() + 7) / 8
  Bytes::makei(n, fn(i) {
    let mut v = 0
    for j = 0; j < 8; j = j + 1 {
      let k = i * 8 + j
      if k < bits.length() && bits[k] == '1' {
        v = v | (1 << (7 - j))
      }
    }
    v.to_byte()
  })
}

///|
/// 手写的高档 SPS 位串（profile 100）：chroma 4:2:0、8/8 位、缩放列表存在（第 0 个 16 项全 0 差值、
/// 第 6 个 64 项首项 −8 停读、其余不存在）、64x64、无裁剪、无 VUI，加 rbsp 尾位 1 和 7 个 0 凑整字节。
/// 不用 avcw_sps 造数，专门防造数助手与解析器共用同一错假设（avc2）。
fn avcw_hand_sps_scaling_bits() -> String {
  let bits = "01100100" + // profile_idc 100
    "11000000" + // constraint flags
    "00001010" + // level_idc 10
    "1" + // seq_parameter_set_id ue(0)
    "010" + // chroma_format_idc ue(1)
    "1" + // bit_depth_luma_minus8 ue(0)
    "1" + // bit_depth_chroma_minus8 ue(0)
    "0" + // qpprime_y_zero_transform_bypass_flag
    "1" + // seq_scaling_matrix_present_flag
    "1" + // list 0 present
    "1111111111111111" + // 16 × delta_scale se(0) = ue(0) = 1
    "0" +
    "0" +
    "0" +
    "0" +
    "0" + // lists 1..5 absent
    "1" + // list 6 present (64 项)
    "000010001" + // delta_scale se(−8) = ue(16) → nextScale 0，之后 63 项不再读
    "0" + // list 7 absent
    "1" + // log2_max_frame_num_minus4 ue(0)
    "011" + // pic_order_cnt_type ue(2)
    "010" + // max_num_ref_frames ue(1)
    "0" + // gaps_in_frame_num_value_allowed_flag
    "00100" + // pic_width_in_mbs_minus1 ue(3) → 64
    "00100" + // pic_height_in_map_units_minus1 ue(3) → 64
    "1" + // frame_mbs_only_flag
    "1" + // direct_8x8_inference_flag
    "0" + // frame_cropping_flag
    "0" + // vui_parameters_present_flag
    "1" + // rbsp_stop_one_bit
    "0000000" // 凑整字节
  bits
}

///|
fn avcw_hand_sps_scaling() -> Bytes {
  avcw_bits(avcw_hand_sps_scaling_bits())
}

///|
test "avc2：缩放列表按规范 7.3.2.1.1.1——只在 nextScale 变 0 时停止读 delta_scale；普通 0 差值后面照读；16 / 64 项、后续列表、裁剪和颜色不移位；恶意截断 → None；手写位串字面量；非法配置不补轨" {
  // 模式 1：16 项全 0 差值、64 项全 0 差值，后面字段照常读出
  let s1 = avc_parse_config(
    avcw_avcc(
      avcw_nal(
        avcw_sps(
          profile=110,
          bd_luma=10,
          scaling=1,
          crop=Some((2L, 2L, 2L, 2L)),
          vui=Some(avcw_vui_colour(full_range=true, primaries=9)),
        ),
      ),
    ),
  ).unwrap()
  assert_eq((s1.width, s1.height, s1.bit_depth, s1.chroma), (56, 56, 10, 1))
  assert_eq((s1.primaries, s1.full_range), (9, Some(true)))
  // 模式 2：首项 −8 → nextScale 0 → 后面不读；裁剪与颜色同样不移位
  let s2 = avc_parse_config(
    avcw_avcc(
      avcw_nal(
        avcw_sps(
          profile=122,
          bd_luma=12,
          bd_chroma=12,
          scaling=2,
          chroma=2,
          crop=Some((0L, 0L, 2L, 2L)),
          vui=Some(avcw_vui_colour(matrix=5)),
        ),
      ),
    ),
  ).unwrap()
  assert_eq((s2.width, s2.height, s2.bit_depth, s2.chroma), (64, 60, 12, 2))
  assert_eq((s2.matrix, s2.full_range), (5, Some(false)))
  // 4:4:4 高档（12 条列表）模式 1 也照常
  let s3 = avc_parse_config(
    avcw_avcc(avcw_nal(avcw_sps(profile=100, chroma=3, scaling=1))),
  ).unwrap()
  assert_eq((s3.width, s3.chroma), (64, 3))
  // 恶意截断：把模式 1 的 SPS 截在缩放列表中间（SPS 长度按剩下的字节数）
  let full = avcw_nal(avcw_sps(profile=110, scaling=1))
  let cut = full[:full.length() / 2].to_owned()
  assert_true(avc_parse_sps(cut) is None)
  // 手写位串（不依赖 avcw_sps）：第 0 列表 16 个 0 差值照读完、第 6 列表 −8 后停读 → 64x64 / 420 / 8 位
  let hand = avcw_nal(avcw_hand_sps_scaling())
  let sh = match avc_parse_sps(hand) {
    Some(x) => x
    None => fail("手写缩放列表 SPS 应能解析")
  }
  assert_eq((sh.width, sh.height, sh.chroma, sh.bit_depth), (64, 64, 1, 8))
  assert_eq(
    (sh.primaries, sh.full_range, sh.frame_only),
    (-1, None, Some(true)),
  )
  // 手写位串拼出来的 NAL 字节（按位逐个手算：67 64 c0 0a ad ff ff 82 11 5a 10 99 00）
  assert_eq(hand, avc_hex("6764c00aadffff82115a109900"))
  // 手写位串截到 64 位（缩放列表刚读完、log2_max_frame_num 读不出）→ None；
  //（注意截到 83 位不行：补零会被当成合法标志位读完）
  let all = avcw_hand_sps_scaling_bits()
  let short = avcw_bits(all[:64].to_owned())
  assert_true(avc_parse_sps(avcw_nal(short)) is None)
  // 非法配置不补轨：截断的 SPS 经 avcC → None，轨一个字段都不填
  let bad = avcw_avcc(cut)
  assert_true(avc_parse_config(bad) is None)
  let t = mkv_track_default()
  t.track_type = 1
  assert_eq((t.width, t.height, t.cp_bit_depth), (0, 0, -1))
}

///|
test "avc：avcC 头的版本 / [4] [5] 保留位 / SPS 长度 0 或越界 / PPS 截断 / 多 SPS 冲突 → None；相同双 SPS 照常" {
  let sps = avcw_nal(avcw_sps())
  // 版本不是 1
  assert_true(avc_parse_config(avcw_avcc(sps, version=b'\x02')) is None)
  // [4] 保留位不全 1（0x3F = 0011 1111）
  assert_true(avc_parse_config(avcw_avcc(sps, byte4=b'\x3F')) is None)
  // [4] 保留位全 1 时低 2 位是 lengthSizeMinusOne：NAL 长度字段 = 值 + 1 字节，规范只许 1 / 2 / 4（FC / FD / FF）；
  // FE = 3 字节非法 → 整条不采信（avc2 修正：上一版把 FE 当合法）
  assert_eq(
    avc_parse_config(avcw_avcc(sps, byte4=b'\xFC')).map(fn(x) -> Int32 {
      x.width
    }),
    Some(64),
  )
  assert_eq(
    avc_parse_config(avcw_avcc(sps, byte4=b'\xFD')).map(fn(x) -> Int32 {
      x.width
    }),
    Some(64),
  )
  assert_true(avc_parse_config(avcw_avcc(sps, byte4=b'\xFE')) is None)
  assert_eq(
    avc_parse_config(avcw_avcc(sps, byte4=b'\xFF')).map(fn(x) -> Int32 {
      x.width
    }),
    Some(64),
  )
  // [5] 保留位不全 1（0x61 = 011 00001）
  let full = avcw_avcc(sps)
  let bad6 = full[:5].to_owned() + b"\x61" + full[6:].to_owned()
  assert_true(avc_parse_config(bad6) is None)
  // SPS 长度 0 / 超过记录
  assert_true(avc_parse_config(avcw_avcc(sps, sps_len=Some(0))) is None)
  assert_true(avc_parse_config(avcw_avcc(sps, sps_len=Some(9999))) is None)
  // 没有 PPS 计数字节（截断在 SPS 之后）
  assert_true(avc_parse_config(full[:full.length() - 7].to_owned()) is None)
  // PPS 长度越界
  let bad_pps = full[:full.length() - 7].to_owned() +
    b"\x01\x00\x09\x68\xEB\xEC"
  assert_true(avc_parse_config(bad_pps) is None)
  // 两个 SPS 事实冲突（第二个宽 80）
  let sps2 = avcw_nal(avcw_sps(w_mbs=4L))
  assert_true(avc_parse_config(avcw_avcc(sps, sps2=Some(sps2))) is None)
  // 两个相同 SPS 照常
  let two = avc_parse_config(avcw_avcc(sps, sps2=Some(sps))).unwrap()
  assert_eq(two.width, 64)
}

///|
/// 头的 profile 写 110（0x6E）的 avcC：扩展字段才会按高档 profile 核。
fn avcw_avcc_hi(
  rec : Bytes,
  ext~ : Bytes = b"",
  pps~ : Bytes = avcw_pps(),
  with_pps~ : Bool = true,
) -> Bytes {
  avcw_avcc(rec, profile=b'\x6E', ext~, pps~, with_pps~)
}

///|
test "avc：高档 profile 的扩展字段——按掩码取值（fd fa fa 00 = 1 / 10 / 10 / 0）、保留位不全 1 → None、与 SPS 冲突 → None、位深 >6 → None、截断 → None、扩展 SPS 计数越界 → None" {
  let hi10 = avcw_nal(avcw_sps(profile=110, bd_luma=10, bd_chroma=10))
  // 一致：chroma 1 / 10 / 10 / 0 条扩展
  assert_true(
    avc_parse_config(avcw_avcc_hi(hi10, ext=b"\xFD\xFA\xFA\x00")) is Some(_),
  )
  // 保留位不全 1（chroma 字节写成裸 0x01）
  assert_true(
    avc_parse_config(avcw_avcc_hi(hi10, ext=b"\x01\xFA\xFA\x00")) is None,
  )
  // 与 SPS 冲突：chroma 2
  assert_true(
    avc_parse_config(avcw_avcc_hi(hi10, ext=b"\xFE\xFA\xFA\x00")) is None,
  )
  // 与 SPS 冲突：位深 8
  assert_true(
    avc_parse_config(avcw_avcc_hi(hi10, ext=b"\xFD\xF8\xF8\x00")) is None,
  )
  // 位深 minus8 > 6
  assert_true(
    avc_parse_config(avcw_avcc_hi(hi10, ext=b"\xFD\xFF\xFA\x00")) is None,
  )
  // 截断：只给了两字节
  assert_true(avc_parse_config(avcw_avcc_hi(hi10, ext=b"\xFD\xFA")) is None)
  // 扩展 SPS 计数 2 但没有内容
  assert_true(
    avc_parse_config(avcw_avcc_hi(hi10, ext=b"\xFD\xFA\xFA\x02")) is None,
  )
  // 扩展 SPS 计数 1 且内容在（NAL 类型 13 = 0x6D；avc2 补类型核，旧用例写的 0xAB 是错类型）
  assert_true(
    avc_parse_config(
      avcw_avcc_hi(hi10, ext=b"\xFD\xFA\xFA\x01\x00\x04\x6D\xCD\xEF\x01"),
    )
    is Some(_),
  )
  assert_true(
    avc_parse_config(
      avcw_avcc_hi(hi10, ext=b"\xFD\xFA\xFA\x01\x00\x04\xAB\xCD\xEF\x01"),
    )
    is None,
  )
  // 高档 profile 不带扩展字节也照常
  assert_true(avc_parse_config(avcw_avcc_hi(hi10)) is Some(_))
  // ---- avc2：numOfSequenceParameterSetsExt 是整字节计数；n_pps=0 不绕过已存在的扩展；NAL 类型核 ----
  // 0x08 但没有内容
  assert_true(
    avc_parse_config(avcw_avcc_hi(hi10, ext=b"\xFD\xFA\xFA\x08")) is None,
  )
  // 0x08 且 8 条完整（每条 4 字节：长度 2 + NAL 类型 13 的 2 字节）
  let entry = b"\x00\x02\x6D\x00"
  assert_true(
    avc_parse_config(
      avcw_avcc_hi(
        hi10,
        ext=b"\xFD\xFA\xFA\x08" +
          entry +
          entry +
          entry +
          entry +
          entry +
          entry +
          entry +
          entry,
      ),
    )
    is Some(_),
  )
  // 8 条只给了 7 条（尾部残缺）
  assert_true(
    avc_parse_config(
      avcw_avcc_hi(
        hi10,
        ext=b"\xFD\xFA\xFA\x08" +
          entry +
          entry +
          entry +
          entry +
          entry +
          entry +
          entry,
      ),
    )
    is None,
  )
  // 最后一条声明 4 字节只给 3 字节
  assert_true(
    avc_parse_config(
      avcw_avcc_hi(
        hi10,
        ext=b"\xFD\xFA\xFA\x02" + entry + b"\x00\x04\x6D\x00\x00",
      ),
    )
    is None,
  )
  // 扩展 NAL 类型错（写成 SPS 的 0x67 / PPS 的 0x68）
  assert_true(
    avc_parse_config(
      avcw_avcc_hi(hi10, ext=b"\xFD\xFA\xFA\x01\x00\x02\x67\x00"),
    )
    is None,
  )
  assert_true(
    avc_parse_config(
      avcw_avcc_hi(hi10, ext=b"\xFD\xFA\xFA\x01\x00\x02\x68\x00"),
    )
    is None,
  )
  // 扩展 NAL 的 forbidden_zero_bit 置 1（0xED = 1110 1101）
  assert_true(
    avc_parse_config(
      avcw_avcc_hi(hi10, ext=b"\xFD\xFA\xFA\x01\x00\x02\xED\x00"),
    )
    is None,
  )
  // PPS 的 NAL 类型错（写成 SPS 0x67）
  assert_true(
    avc_parse_config(
      avcw_avcc_hi(hi10, pps=b"\x67\xEB\xEC\xB2\x2C", ext=b"\xFD\xFA\xFA\x00"),
    )
    is None,
  )
  // 合法旧文件省略扩展（PPS 后没有多余字节）照常
  assert_true(avc_parse_config(avcw_avcc_hi(hi10)) is Some(_))
  // n_pps=0 但记录里仍有扩展字段：一致 → 照常；冲突 → None（不能因为 n_pps=0 跳过）
  let ok0 = avcw_avcc_hi(hi10, with_pps=false, ext=b"\xFD\xFA\xFA\x00")
  assert_eq(ok0[ok0.length() - 5], b'\x00')
  assert_true(avc_parse_config(ok0) is Some(_))
  assert_true(
    avc_parse_config(
      avcw_avcc_hi(hi10, with_pps=false, ext=b"\xFE\xFA\xFA\x00"),
    )
    is None,
  )
  // 非法配置不补轨：轨槽一个不动（None 时 avc_apply 根本不会被调用；这里核默认槽值）
  let t = mkv_track_default()
  t.track_type = 1
  assert_eq((t.width, t.height, t.cp_chroma), (0, 0, -1))
  // 低档 profile（66）后面多出来的字节不按扩展解
  assert_true(
    avc_parse_config(avcw_avcc(avcw_nal(avcw_sps()), ext=b"\x00\x00\x00\x00"))
    is Some(_),
  )
}

///|
test "avc：SPS 本身的非法——NAL 类型 / forbidden 位、chroma_format_idc 4、指数哥伦布前导零超限、宽溢出、裁剪成负" {
  assert_true(avc_parse_sps(b"\x67\x42") is None)
  assert_true(avc_parse_sps(avcw_nal(avcw_sps(), header=b'\x68')) is None)
  assert_true(avc_parse_sps(avcw_nal(avcw_sps(), header=b'\xE7')) is None)
  // chroma_format_idc = 4
  let bad_chroma = b"\x67" +
    avcw_sps_raw(fn(w) {
      avcw_put(w, 100L, 8)
      avcw_put(w, 0xC0L, 8)
      avcw_put(w, 10L, 8)
      avcw_ue(w, 0L)
      avcw_ue(w, 4L)
    })
  assert_true(avc_parse_sps(bad_chroma) is None)
  // 33 个前导零
  let big_ue = b"\x67" +
    avcw_sps_raw(fn(w) {
      avcw_put(w, 66L, 8)
      avcw_put(w, 0xC0L, 8)
      avcw_put(w, 10L, 8)
      for _ in 0..<33 {
        avcw_put(w, 0L, 1)
      }
      avcw_put(w, 1L, 1)
    })
  assert_true(avc_parse_sps(big_ue) is None)
  // 宽溢出（pic_width_in_mbs_minus1 = 70000）
  assert_true(avc_parse_sps(avcw_nal(avcw_sps(w_mbs=70000L))) is None)
  // 裁剪成负
  assert_true(
    avc_parse_sps(
      avcw_nal(avcw_sps(w_mbs=1L, h_map=1L, crop=Some((20L, 20L, 0L, 0L)))),
    )
    is None,
  )
  // 不带 NAL 头的 RBSP 也按 None（长度不足）
  assert_true(avc_parse_sps(b"\x00\x42\xC0") is None)
}

///|
/// 只写头部、由调用方接着写的半成品 SPS 体（测非法字段；不含 NAL 头）。
fn avcw_sps_raw(body : (AvcW) -> Unit) -> Bytes {
  let w = avcw_new()
  body(w)
  avcw_rbsp(w)
}

///|
test "avc：去防竞争字节——00 00 03 00 / 00 00 03 03 还原；真文件 SPS 里的两处 03 确实被去掉；03 后非法 / 截断 → None（avc2）" {
  assert_eq(
    avc_rbsp(b"\x67\x00\x00\x03\x00\x00\x00\x03\x03\x12", 1),
    Some(b"\x00\x00\x00\x00\x00\x03\x12"),
  )
  // avcC 前 8 字节是头（含 SPS 长度），SPS 从 [8] 起 26 字节
  let sp = avc_hex(avc_real_base420)[8:34].to_owned()
  assert_eq(sp.length(), 26)
  // 67 42 c0 0a d9 04 26 c0 5a 81 01 00 a0 00 00 03 00 20 00 00 03 02 81 e2 44 c9：03 在第 15 / 20 字节
  assert_true(sp[15] == b'\x03' && sp[20] == b'\x03')
  let r = avc_rbsp(sp, 1).unwrap()
  assert_eq(r.length(), 23)
  let mut any03 = false
  for b in r {
    if b == b'\x03' {
      any03 = true
    }
  }
  assert_false(any03)
  // 03 后面必须是 00..03：跟 0x12 是非法防竞争序列；03 落在 NAL 末尾是截断 → 都 None
  assert_true(avc_rbsp(b"\x67\x00\x00\x03\x12\x34", 1) is None)
  assert_true(avc_rbsp(b"\x67\x42\x00\x00\x03", 1) is None)
  // 普通 00 00 00 不是防竞争（没有 03），照抄
  assert_eq(avc_rbsp(b"\x67\x00\x00\x00\x00", 1), Some(b"\x00\x00\x00\x00"))
  // 03 只在两个 00 之后才是防竞争：单独的 03 保留
  assert_eq(avc_rbsp(b"\x67\x03\x00\x03", 1), Some(b"\x03\x00\x03"))
  // 整条 SPS：把真字节里第一处 03 后面改成 0x12 → 不采信
  let bad = sp[:16].to_owned() + b"\x12" + sp[17:].to_owned()
  assert_true(avc_parse_sps(bad) is None)
}

///|
test "avc：avc_apply 只补轨里没写的——轨显式值优先、-2 不被 -1 覆盖、None 不被 None 覆盖；frame_only=true 是逐行 → interlaced Some(false)" {
  let info = avc_parse_config(avc_hex(avc_real_high10)).unwrap()
  let t = mkv_track_default()
  t.track_type = 1
  avc_apply(t, info)
  assert_eq((t.width, t.height, t.cp_bit_depth, t.cp_chroma), (64, 64, 10, 1))
  assert_eq(t.full_range, Some(true))
  // 轨没声明 FlagInterlaced、SPS 说只含帧 → 逐行（false），不是 true
  assert_eq(t.interlaced, Some(false))
  // 轨写了的优先：PixelWidth 100、Colour BitsPerChannel 12、原色 9、Range 2（Full）、FlagInterlaced 1（隔行）
  let e = mkv_track_default()
  e.track_type = 1
  e.width = 100
  e.bits_per_channel = 12
  e.primaries = 9
  e.full_range = Some(true)
  e.interlaced = Some(true)
  e.cp_chroma = 3
  avc_apply(e, info)
  assert_eq((e.width, e.bits_per_channel, e.primaries), (100, 12, 9))
  assert_eq(e.cp_chroma, 3)
  assert_eq(e.interlaced, Some(true))
  // 轨的原色是「未定义」(-2) → 不被 SPS 的「没写」(-1) 覆盖
  let u = mkv_track_default()
  u.primaries = -2
  let base = avc_parse_config(avc_hex(avc_real_base420)).unwrap()
  avc_apply(u, base)
  assert_eq(u.primaries, -2)
  assert_eq(u.matrix, 1)
  // SPS 没写 VUI 颜色 → 轨的槽保持 -1
  let n = mkv_track_default()
  let plain = avc_parse_config(avcw_avcc(avcw_nal(avcw_sps()))).unwrap()
  avc_apply(n, plain)
  assert_eq((n.primaries, n.transfer, n.matrix), (-1, -1, -1))
  assert_eq(n.full_range, None)
  // frame_mbs_only=0（MBAFF 可能）→ 隔行不猜
  let m = mkv_track_default()
  let mbaff = avc_parse_config(avcw_avcc(avcw_nal(avcw_sps(frame_only=false)))).unwrap()
  avc_apply(m, mbaff)
  assert_eq(m.interlaced, None)
  assert_eq(m.height, 128)
}

///|
fn avcw_rate(r : Rational?) -> String {
  match r {
    None => "null"
    Some(x) => "\{x.num}/\{x.den}"
  }
}

///|
test "mkv_timing1：SPS VUI timing——两个时钟值齐全、fixed=1、帧编码（frame_mbs_only=1）才给 time_scale / (2 × num_units)；精确有理数；fixed=0 / 场编码 / 0 / 缺一 / 无 VUI → None；chroma_loc 与 poc 都能跳过；多 SPS 冲突 → None" {
  fn sps_of(vui : (AvcW) -> Unit) -> Bytes {
    avcw_nal(avcw_sps(profile=100, vui=Some(vui)))
  }

  // 整数：1 / 20 → 10/1；非整数：1001 / 60000 → 30000/1001（不是 29.97 也不是 30）
  let a = avc_parse_sps(sps_of(avcw_vui_colour(timing_after=true))).unwrap()
  assert_eq(avcw_rate(a.frame_rate), "10/1")
  assert_eq((a.primaries, a.matrix, a.full_range), (1, 1, Some(false)))
  let b = avc_parse_sps(
    sps_of(
      avcw_vui_colour(timing_after=true, num_units=1001L, time_scale=60000L),
    ),
  ).unwrap()
  assert_eq(avcw_rate(b.frame_rate), "30000/1001")
  // 真文件字节：x264 写的 timing 是 fixed_frame_rate_flag=0（变帧率信令）→ None；颜色字段照常
  let real = avc_parse_config(avc_hex(avc_real_base420)).unwrap()
  assert_eq(avcw_rate(real.frame_rate), "null")
  assert_eq(real.matrix, 1)
  // fixed=0 → None
  let v = avc_parse_sps(sps_of(avcw_vui_colour(timing_after=true, fixed=false))).unwrap()
  assert_eq(avcw_rate(v.frame_rate), "null")
  // 帧 / 场自适应编码（frame_mbs_only=0）：时钟是帧率还是场率分不清 → None
  let f = avc_parse_sps(
    avcw_nal(
      avcw_sps(
        profile=100,
        frame_only=false,
        vui=Some(avcw_vui_colour(timing_after=true)),
      ),
    ),
  ).unwrap()
  assert_eq(avcw_rate(f.frame_rate), "null")
  // 单一时钟值（另一个为 0）→ None
  let z1 = avc_parse_sps(
    sps_of(avcw_vui_colour(timing_after=true, num_units=0L, time_scale=20L)),
  ).unwrap()
  assert_eq(avcw_rate(z1.frame_rate), "null")
  let z2 = avc_parse_sps(
    sps_of(avcw_vui_colour(timing_after=true, num_units=1L, time_scale=0L)),
  ).unwrap()
  assert_eq(avcw_rate(z2.frame_rate), "null")
  // 无 timing / 无 VUI → None，其它事实照常
  let n1 = avc_parse_sps(sps_of(avcw_vui_colour())).unwrap()
  assert_eq((avcw_rate(n1.frame_rate), n1.width), ("null", 64))
  let n0 = avc_parse_sps(avcw_nal(avcw_sps(profile=100))).unwrap()
  assert_eq(avcw_rate(n0.frame_rate), "null")
  // chroma_loc 在前、nal HRD + vcl HRD 在后都按 AVC 真实结构写（没有 poc_proportional），timing 仍能读到（解析到 fixed 为止）
  let c = avc_parse_sps(
    sps_of(
      avcw_vui_colour(timing_after=true, chroma_loc=true, hrd=true, vcl=true),
    ),
  ).unwrap()
  assert_eq(avcw_rate(c.frame_rate), "10/1")
  // 手算字节（mkv_timing3；逐位推导见 验证记录/CHECKLIST.md §2）：profile 100 / chroma 1 / 8 位 / 无缩放 / 3×3 / 逐行 / 无裁剪；
  // VUI 从 byte 9 起字节对齐：aspect 1 方形、overscan 无、video_signal（format 5 / limited / 有描述 1-1-1）、chroma_loc 无，
  // timing_present 落在 byte 13 第 8 位 → num_units=1 恰占 raw 14-17（00 00 00 01）、time_scale=20 恰占 raw 18-21（00 00 00 14），
  // 固定位从 raw 22 起：nal_hrd → (HRD) → vcl_hrd → (HRD) → [low_delay] → pic_struct → restriction → stop；avcw_rbsp 在 00 00 后插 03。
  // ① 无 HRD：raw 22 = fixed 1 nal 0 vcl 0 pic 0 restr 0 stop 1 = 0x84 → 24 字节
  assert_eq(
    sps_of(avcw_vui_colour(timing_after=true)),
    avc_hex("6764c00aacb4213602d40404050000030001000003001484"),
  )
  // ② nal HRD：raw 22 = fixed nal cpb brs×4 css1 = 0xe0，23 = css brv csv cbr icrdl1-2 = 0x18，24 = 00，25 = 00，26 = tol4-5 vcl low pic restr stop = 0x02
  //    → 28 字节（末尾 00 00 02 处也插 03）
  assert_eq(
    sps_of(avcw_vui_colour(timing_after=true, hrd=true)),
    avc_hex("6764c00aacb4213602d404040500000300010000030014e01800000302"),
  )
  // ③ vcl HRD：raw 22 = fixed nal0 vcl cpb brs×4 = 0xb0，23 = css brv csv cbr icrdl1 = 0x0c，26 = 0x02 → 28 字节
  assert_eq(
    sps_of(avcw_vui_colour(timing_after=true, vcl=true)),
    avc_hex("6764c00aacb4213602d404040500000300010000030014b00c00000302"),
  )
  // 两个 HRD 都在：raw 26 = tol4-5 vcl cpb brs×4 = 0x30，27 = css brv csv cbr icrdl1 = 0x0c，30 = 0x02 → 32 字节
  assert_eq(
    sps_of(avcw_vui_colour(timing_after=true, hrd=true, vcl=true)),
    avc_hex(
      "6764c00aacb4213602d404040500000300010000030014e0180000300c00000302",
    ),
  )
  // 时序截断（SPS 截到 time_scale 中间）→ 整条 SPS None
  let full = sps_of(avcw_vui_colour(timing_after=true))
  assert_true(avc_parse_sps(full[:full.length() - 6].to_owned()) is None)
  // avcC：两条 SPS 的 timing 不同 → 冲突 None；相同 → 照常
  let s1 = sps_of(avcw_vui_colour(timing_after=true))
  let s2 = sps_of(avcw_vui_colour(timing_after=true, time_scale=60L))
  assert_true(avc_parse_config(avcw_avcc(s1, sps2=Some(s2))) is None)
  assert_true(avc_parse_config(avcw_avcc(s1, sps2=Some(s1))) is Some(_))
  // avc_apply：轨没写 → 补 VUI 值；轨写了且一致（VUI 帧间隔的向下 / 向上整纳秒）→ 保留轨的精确值；冲突 → 清空
  let t = mkv_track_default()
  t.track_type = 1
  avc_apply(t, b)
  assert_eq(avcw_rate(t.frame_rate), "30000/1001")
  assert_false(t.frame_rate_blocked)
  let u = mkv_track_default()
  u.track_type = 1
  u.default_duration_ns = Some(33366667L)
  mkv_apply_default_duration(u)
  assert_eq(avcw_rate(u.frame_rate), "1000000000/33366667")
  avc_apply(u, b)
  assert_eq(avcw_rate(u.frame_rate), "1000000000/33366667")
  let w = mkv_track_default()
  w.track_type = 1
  w.default_duration_ns = Some(40000000L)
  mkv_apply_default_duration(w)
  avc_apply(w, b)
  assert_eq(avcw_rate(w.frame_rate), "null")
  // 轨写了、SPS 没有 timing → 轨值保留
  let k = mkv_track_default()
  k.track_type = 1
  k.default_duration_ns = Some(100000000L)
  mkv_apply_default_duration(k)
  avc_apply(k, n1)
  assert_eq(avcw_rate(k.frame_rate), "10/1")
}

///|
test "mkv_timing2：「没写」和「写了不可信」分开——DD 冲突 / 0 / 截断 / 溢出 / FlagInterlaced=1 时槽锁住，有效 VUI 也不回填；只有没写 DD 且不隔行才补" {
  let v = avc_parse_sps(
    avcw_nal(
      avcw_sps(profile=100, vui=Some(avcw_vui_colour(timing_after=true))),
    ),
  ).unwrap()
  // 没写 DD → 补
  let a = mkv_track_default()
  a.track_type = 1
  mkv_apply_default_duration(a)
  avc_apply(a, v)
  assert_eq(avcw_rate(a.frame_rate), "10/1")
  // 重复冲突（两个 DD 不同）→ 锁
  let b = mkv_track_default()
  b.track_type = 1
  mkv_set_default_duration(b, 100000000L)
  mkv_set_default_duration(b, 40000000L)
  mkv_apply_default_duration(b)
  assert_true(b.frame_rate_blocked)
  avc_apply(b, v)
  assert_eq(avcw_rate(b.frame_rate), "null")
  // 0 / 截断 / 溢出 → 锁；后面的合法值也不补
  let z = mkv_track_default()
  z.track_type = 1
  mkv_bad_default_duration(z)
  mkv_set_default_duration(z, 100000000L)
  mkv_apply_default_duration(z)
  avc_apply(z, v)
  assert_eq((avcw_rate(z.frame_rate), z.frame_rate_blocked), ("null", true))
  // 合法 DD + FlagInterlaced=1 → 不猜、不补
  let i = mkv_track_default()
  i.track_type = 1
  i.interlaced = Some(true)
  mkv_set_default_duration(i, 100000000L)
  mkv_apply_default_duration(i)
  avc_apply(i, v)
  assert_eq((avcw_rate(i.frame_rate), i.frame_rate_blocked), ("null", true))
  // 只有 FlagInterlaced=1、没写 DD → 同样不补（容器说隔行，SPS 时钟说逐行固定）
  let i0 = mkv_track_default()
  i0.track_type = 1
  i0.interlaced = Some(true)
  mkv_apply_default_duration(i0)
  avc_apply(i0, v)
  assert_eq(avcw_rate(i0.frame_rate), "null")
  // 合法 DD 与 VUI 一致 → 保留轨值、不锁
  let ok = mkv_track_default()
  ok.track_type = 1
  mkv_set_default_duration(ok, 100000000L)
  mkv_apply_default_duration(ok)
  avc_apply(ok, v)
  assert_eq((avcw_rate(ok.frame_rate), ok.frame_rate_blocked), ("10/1", false))
}

///|
test "mkv_timing2：avc_rate_consistent 纯整数——帧间隔恰为整数 ns 只接受相等；非整数接受 floor / ceil；恰差 1 整纳秒不接受；极大时钟不溢出" {
  // 1/20 → 帧间隔 100 000 000 ns（整数）
  let r10 = Rational::make(num=20L, den=2L).unwrap()
  assert_true(avc_rate_consistent(100000000L, r10))
  assert_false(avc_rate_consistent(100000001L, r10))
  assert_false(avc_rate_consistent(99999999L, r10))
  // 30000/1001 → 1e9 × 1001 / 30000 = 33366666.666… ns
  let r2997 = Rational::make(num=30000L, den=1001L).unwrap()
  assert_true(avc_rate_consistent(33366666L, r2997))
  assert_true(avc_rate_consistent(33366667L, r2997))
  assert_false(avc_rate_consistent(33366665L, r2997))
  assert_false(avc_rate_consistent(33366668L, r2997))
  // 极大时钟：1/8589934590 → 帧间隔 8 589 934 590 000 000 000 ns（< Int64 上限 9 223 372 036 854 775 807）
  let rex = Rational::make(num=1L, den=8589934590L).unwrap()
  assert_true(avc_rate_consistent(8589934590000000000L, rex))
  assert_false(avc_rate_consistent(8589934590000000001L, rex))
  // 1/2 → 帧间隔 2 000 000 000 ns
  let rh = Rational::make(num=1L, den=2L).unwrap()
  assert_true(avc_rate_consistent(2000000000L, rh))
  assert_false(avc_rate_consistent(2000000001L, rh))
  assert_false(avc_rate_consistent(1999999999L, rh))
  // 非法输入 → 不一致
  assert_false(avc_rate_consistent(0L, rh))
  assert_false(
    avc_rate_consistent(100L, Rational::make(num=0L, den=1L).unwrap()),
  )
}

///|
test "mkv_timing1：avcC 扩展字段的色度位深要和 SPS 的 bit_depth_chroma 核——SPS 色度 10 位、扩展写 8 → None（avc2 只查范围会误补成 Some）；一致 → Some" {
  // 高档 110：亮度 8 / 色度 10
  let mixed = avcw_nal(avcw_sps(profile=110, bd_luma=8, bd_chroma=10))
  assert_true(
    avc_parse_config(avcw_avcc_hi(mixed, ext=b"\xFD\xF8\xFA\x00")) is Some(_),
  )
  assert_true(
    avc_parse_config(avcw_avcc_hi(mixed, ext=b"\xFD\xF8\xF8\x00")) is None,
  )
  // 真字节 high10（亮度 10 / 色度 10，扩展 fa fa）照常
  assert_true(avc_parse_config(avc_hex(avc_real_high10)) is Some(_))
}

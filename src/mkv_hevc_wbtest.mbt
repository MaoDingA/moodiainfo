///|
/// H.265 配置头 + SPS 的白盒测试（hevc1）。位写入器复用 avc_wbtest.mbt 的 AvcW（avcw_put / avcw_ue / avcw_rbsp 会加
/// stop 位与防竞争字节）。手算字节在黑盒 mkv_hevc_test.mbt，这里用 avc_hex 把两边交叉对上。

///|
/// HEVC SPS NAL：2 字节 NAL 头（可指定 forbidden / type / layer / tid+1）+ 按 H.265 7.3.2.2.1 写的 RBSP。
/// 写到 vui_parameters_present_flag 为止（本库只读到 bit_depth_chroma_minus8）；`cut~` 从 RBSP 尾部截掉的字节数。
fn hevcw_sps(
  profile_idc~ : Int64 = 1L,
  level_idc~ : Int64 = 30L,
  max_sub~ : Int64 = 0L,
  sub_profile~ : Bool = false,
  sub_reserved_bad~ : Bool = false,
  chroma~ : Int64 = 1L,
  separate~ : Bool = false,
  width~ : Int64 = 64L,
  height~ : Int64 = 64L,
  crop~ : (Int64, Int64, Int64, Int64)? = None,
  bd_luma~ : Int64 = 0L,
  bd_chroma~ : Int64 = 0L,
  nal_type~ : Int64 = 33L,
  layer~ : Int64 = 0L,
  tid_plus1~ : Int64 = 1L,
  forbidden~ : Bool = false,
  cut~ : Int32 = 0,
) -> Bytes {
  let w = avcw_new()
  avcw_put(w, 0L, 4) // sps_video_parameter_set_id
  avcw_put(w, max_sub, 3)
  avcw_put(w, 1L, 1) // sps_temporal_id_nesting_flag（真样本 x265 是 1；单层时为 0 的搭配约束缺规范原文，解析器不核、造数器不用）
  // profile_tier_level：general 层 96 位
  avcw_put(w, 0L, 2) // general_profile_space
  avcw_put(w, 0L, 1) // general_tier_flag
  avcw_put(w, profile_idc, 5)
  avcw_put(w, 0x40000000L, 32) // general_profile_compatibility_flag[1]
  avcw_put(w, 1L, 1) // progressive_source
  avcw_put(w, 0L, 1) // interlaced_source
  avcw_put(w, 1L, 1) // non_packed_constraint
  avcw_put(w, 1L, 1) // frame_only_constraint
  avcw_put(w, 0L, 32) // 44 位保留
  avcw_put(w, 0L, 12)
  avcw_put(w, level_idc, 8)
  if max_sub > 0L {
    for _ in 0..<max_sub.to_int() {
      avcw_put(w, if sub_profile { 1L } else { 0L }, 1) // sub_layer_profile_present_flag
      avcw_put(w, 1L, 1) // sub_layer_level_present_flag
    }
    for _ in max_sub.to_int()..<8 {
      avcw_put(w, if sub_reserved_bad { 1L } else { 0L }, 2) // reserved_zero_2bits
    }
    for _ in 0..<max_sub.to_int() {
      if sub_profile {
        avcw_put(w, 0L, 32)
        avcw_put(w, 0L, 32)
        avcw_put(w, 0L, 24) // 子层 profile 88 位
      }
      avcw_put(w, 30L, 8) // 子层 level
    }
  }
  avcw_ue(w, 0L) // sps_seq_parameter_set_id
  avcw_ue(w, chroma)
  if chroma == 3L {
    avcw_put(w, if separate { 1L } else { 0L }, 1) // separate_colour_plane_flag
  }
  avcw_ue(w, width)
  avcw_ue(w, height)
  match crop {
    Some((l, r, t, b)) => {
      avcw_put(w, 1L, 1) // conformance_window_flag
      avcw_ue(w, l)
      avcw_ue(w, r)
      avcw_ue(w, t)
      avcw_ue(w, b)
    }
    None => avcw_put(w, 0L, 1)
  }
  avcw_ue(w, bd_luma)
  avcw_ue(w, bd_chroma)
  // 以下本库不读，按合理值写全
  avcw_ue(w, 0L) // log2_max_pic_order_cnt_lsb_minus4
  avcw_put(w, 1L, 1) // sps_sub_layer_ordering_info_present_flag
  for _ in 0..<(max_sub.to_int() + 1) {
    avcw_ue(w, 1L)
    avcw_ue(w, 0L)
    avcw_ue(w, 0L)
  }
  avcw_ue(w, 0L)
  avcw_ue(w, 3L)
  avcw_ue(w, 0L)
  avcw_ue(w, 3L)
  avcw_ue(w, 0L)
  avcw_ue(w, 0L)
  avcw_put(w, 0L, 1) // scaling_list_enabled_flag
  avcw_put(w, 1L, 1) // amp_enabled_flag
  avcw_put(w, 1L, 1) // sample_adaptive_offset_enabled_flag
  avcw_put(w, 0L, 1) // pcm_enabled_flag
  avcw_ue(w, 0L) // num_short_term_ref_pic_sets
  avcw_put(w, 0L, 1) // long_term_ref_pics_present_flag
  avcw_put(w, 1L, 1) // sps_temporal_mvp_enabled_flag
  avcw_put(w, 1L, 1) // strong_intra_smoothing_enabled_flag
  avcw_put(w, 0L, 1) // vui_parameters_present_flag
  avcw_put(w, 0L, 1) // sps_extension_present_flag
  let rbsp = avcw_rbsp(w)
  let body = if cut > 0 { rbsp[:rbsp.length() - cut].to_owned() } else { rbsp }
  let h0 = ((if forbidden { 1L } else { 0L }) << 7) |
    (nal_type << 1) |
    (layer >> 5)
  let h1 = ((layer & 0x1FL) << 3) | tid_plus1
  let head : Array[Byte] = [h0.to_byte(), h1.to_byte()]
  Bytes::from_array(head) + body
}

///|
/// HEVCDecoderConfigurationRecord：23 字节固定头（保留位可按需弄坏）+ SPS 数组 + 可选 PPS 数组 + 可选残字节。
fn hevcw_record(
  sps : Array[Bytes],
  chroma~ : Int64 = 1L,
  bd_luma~ : Int64 = 0L,
  bd_chroma~ : Int64 = 0L,
  profile_idc~ : Int64 = 1L,
  version~ : Int64 = 1L,
  lsm1~ : Int64 = 3L,
  ntl~ : Int64 = 1L,
  pps~ : Bool = true,
  arr_type~ : Int64 = 33L,
  arr_reserved~ : Bool = false,
  reserved_ok~ : Bool = true,
  n_arrays~ : Int64 = -1L,
  tail~ : Bytes = b"",
) -> Bytes {
  let a : Array[Byte] = []
  a.push(version.to_byte())
  a.push(profile_idc.to_byte()) // profile_space 0 / tier 0
  a.push(b'\x40')
  a.push(b'\x00')
  a.push(b'\x00')
  a.push(b'\x00')
  a.push(b'\xB0')
  a.push(b'\x00')
  a.push(b'\x00')
  a.push(b'\x00')
  a.push(b'\x00')
  a.push(b'\x00')
  a.push(b'\x1E')
  a.push(if reserved_ok { b'\xF0' } else { b'\xC0' }) // [13] 高 4 位保留
  a.push(b'\x00')
  a.push(if reserved_ok { b'\xFC' } else { b'\x7C' }) // [15] 高 6 位保留
  a.push((0xFCL | chroma).to_byte())
  a.push((0xF8L | bd_luma).to_byte())
  a.push((0xF8L | bd_chroma).to_byte())
  a.push(b'\x00')
  a.push(b'\x00')
  // [21]：constantFrameRate 00 / numTemporalLayers ntl（位 5..3）/ temporalIdNested 1 / lengthSizeMinusOne；单层 = 0f（真样本同）。
  // 初版写 0x10 | ntl<<3 把 ntl 算成 2，真样本对照后改正（logs/33 首败）
  a.push(((ntl << 3) | 0x04L | lsm1).to_byte())
  let na = if n_arrays < 0L { if pps { 2L } else { 1L } } else { n_arrays }
  a.push(na.to_byte())
  // SPS 数组
  a.push(((if arr_reserved { 0xC0L } else { 0x80L }) | arr_type).to_byte())
  a.push(b'\x00')
  a.push(sps.length().to_byte())
  for s in sps {
    a.push((s.length() >> 8).to_byte())
    a.push((s.length() & 0xFF).to_byte())
    for b in s {
      a.push(b)
    }
  }
  if pps {
    for b in avc_hex("a200010003440180") {
      a.push(b)
    }
  }
  Bytes::from_array(a) + tail
}

///|
fn hevcw_some(info : HevcInfo?) -> HevcInfo raise {
  match info {
    Some(i) => i
    None => fail("应 Some")
  }
}

///|
test "hevc1 白盒：造数器输出与黑盒手算 P1 / P2 逐字节相同（ue(64) / ue(72)+裁剪；r1 = 01 nesting 1）" {
  assert_eq(
    hevcw_sps(),
    avc_hex("420101014000000300b0000003000003001ea0208105eb924dac80"),
  )
  assert_eq(
    hevcw_sps(width=72L, height=72L, crop=Some((2L, 1L, 1L, 0L))),
    avc_hex("420101014000000300b0000003000003001ea0248126d2fae4936b20"),
  )
  // 固定头 [21] = 0f：numTemporalLayers 1 / nested 1 / lengthSizeMinusOne 3（与真样本 x265 记录逐位相同）
  assert_eq(hevcw_record([hevcw_sps()])[21], b'\x0F')
  assert_eq(hevcw_record([hevcw_sps()], ntl=2L)[21], b'\x17')
  assert_eq(hevcw_record([hevcw_sps()]).length(), 63)
}

///|
test "hevc1 白盒：Main / Main10 / 4:2:2 / 4:4:4 / 单色 正例——色度、位深、显示尺寸逐项；位深只来自码流不从 profile 猜" {
  let main = hevcw_some(hevc_parse_config(hevcw_record([hevcw_sps()])))
  assert_eq(
    (main.chroma, main.bit_depth, main.width, main.height),
    (1, 8, 64, 64),
  )
  let main10 = hevcw_some(
    hevc_parse_config(
      hevcw_record(
        [hevcw_sps(profile_idc=2L, bd_luma=2L, bd_chroma=2L)],
        profile_idc=2L,
        bd_luma=2L,
        bd_chroma=2L,
      ),
    ),
  )
  assert_eq((main10.chroma, main10.bit_depth), (1, 10))
  // Main10 写 8 位也照码流报 8（不因为 profile_idc=2 就猜 10）
  let main10_8 = hevcw_some(
    hevc_parse_config(hevcw_record([hevcw_sps(profile_idc=2L)], profile_idc=2L)),
  )
  assert_eq(main10_8.bit_depth, 8)
  // Main 也可以是 10 位（规范允许的写法只核一致性）
  let main_10 = hevcw_some(
    hevc_parse_config(
      hevcw_record(
        [hevcw_sps(bd_luma=2L, bd_chroma=2L)],
        bd_luma=2L,
        bd_chroma=2L,
      ),
    ),
  )
  assert_eq(main_10.bit_depth, 10)
  let c422 = hevcw_some(
    hevc_parse_config(hevcw_record([hevcw_sps(chroma=2L)], chroma=2L)),
  )
  assert_eq(c422.chroma, 2)
  let c444 = hevcw_some(
    hevc_parse_config(hevcw_record([hevcw_sps(chroma=3L)], chroma=3L)),
  )
  assert_eq(c444.chroma, 3)
  let sep = hevcw_some(
    hevc_parse_config(
      hevcw_record([hevcw_sps(chroma=3L, separate=true)], chroma=3L),
    ),
  )
  assert_eq(sep.chroma, 3)
  let mono = hevcw_some(
    hevc_parse_config(hevcw_record([hevcw_sps(chroma=0L)], chroma=0L)),
  )
  assert_eq((mono.chroma, mono.width), (0, 64))
  // 位深 15（minus8 = 7，3 位字段最大）
  let bd15 = hevcw_some(
    hevc_parse_config(
      hevcw_record(
        [hevcw_sps(bd_luma=7L, bd_chroma=7L)],
        bd_luma=7L,
        bd_chroma=7L,
      ),
    ),
  )
  assert_eq(bd15.bit_depth, 15)
}

///|
test "hevc1 白盒：conformance window 裁剪单位——4:2:0 2×2、4:2:2 2×1、4:4:4 / 单色 / 分平面 1×1（72−3=69）；裁到 0 → None" {
  let crop = Some((2L, 1L, 1L, 0L))
  let c420 = hevcw_some(
    hevc_parse_config(hevcw_record([hevcw_sps(width=72L, height=72L, crop~)])),
  )
  assert_eq((c420.width, c420.height), (66, 70))
  let c422 = hevcw_some(
    hevc_parse_config(
      hevcw_record(
        [hevcw_sps(width=72L, height=72L, crop~, chroma=2L)],
        chroma=2L,
      ),
    ),
  )
  assert_eq((c422.width, c422.height), (66, 71))
  let c444 = hevcw_some(
    hevc_parse_config(
      hevcw_record(
        [hevcw_sps(width=72L, height=72L, crop~, chroma=3L)],
        chroma=3L,
      ),
    ),
  )
  assert_eq((c444.width, c444.height), (69, 71))
  let mono = hevcw_some(
    hevc_parse_config(
      hevcw_record(
        [hevcw_sps(width=72L, height=72L, crop~, chroma=0L)],
        chroma=0L,
      ),
    ),
  )
  assert_eq((mono.width, mono.height), (69, 71))
  let sep = hevcw_some(
    hevc_parse_config(
      hevcw_record(
        [hevcw_sps(width=72L, height=72L, crop~, chroma=3L, separate=true)],
        chroma=3L,
      ),
    ),
  )
  assert_eq((sep.width, sep.height), (69, 71))
  // 裁到 0：4:2:0 宽 64、左右各 16（×2 = 64）
  assert_true(
    hevc_parse_config(hevcw_record([hevcw_sps(crop=Some((16L, 16L, 0L, 0L)))]))
    is None,
  )
  // 下 33 × 2 = 66 > 64 → 负
  assert_true(
    hevc_parse_config(hevcw_record([hevcw_sps(crop=Some((0L, 0L, 0L, 33L)))]))
    is None,
  )
  // 裁 0 个单位是合法的
  let zero = hevcw_some(
    hevc_parse_config(hevcw_record([hevcw_sps(crop=Some((0L, 0L, 0L, 0L)))])),
  )
  assert_eq((zero.width, zero.height), (64, 64))
}

///|
test "hevc1 白盒：固定头——版本 / [13] [15] 保留位 / lengthSizeMinusOne；0 / 1 / 3 合法、2 非法" {
  assert_true(
    hevc_parse_config(hevcw_record([hevcw_sps()], version=0L)) is None,
  )
  assert_true(
    hevc_parse_config(hevcw_record([hevcw_sps()], reserved_ok=false)) is None,
  )
  for l in [0L, 1L, 3L] {
    let i = hevcw_some(hevc_parse_config(hevcw_record([hevcw_sps()], lsm1=l)))
    assert_eq(i.width, 64)
  }
  assert_true(hevc_parse_config(hevcw_record([hevcw_sps()], lsm1=2L)) is None)
  // 空记录 / 比固定头短
  assert_true(hevc_parse_config(b"") is None)
  assert_true(
    hevc_parse_config(hevcw_record([hevcw_sps()])[:22].to_owned()) is None,
  )
  // 残字节
  assert_true(
    hevc_parse_config(hevcw_record([hevcw_sps()], tail=b"\x00")) is None,
  )
  // numOfArrays 33 → None；0 → None（没有 SPS）；1 但 SPS 数组 0 条 → None
  assert_true(
    hevc_parse_config(hevcw_record([hevcw_sps()], n_arrays=33L)) is None,
  )
  assert_true(
    hevc_parse_config(hevcw_record([hevcw_sps()], n_arrays=0L)) is None,
  )
  assert_true(
    hevc_parse_config(hevcw_record([], pps=true, n_arrays=1L)) is None,
  )
  // 数组头保留位
  assert_true(
    hevc_parse_config(hevcw_record([hevcw_sps()], arr_reserved=true)) is None,
  )
}

///|
test "hevc1 白盒：NAL 头与数组类型——forbidden / layer / temporal_id_plus1 / 类型与数组不符；多条 SPS 一致与矛盾" {
  assert_true(
    hevc_parse_config(hevcw_record([hevcw_sps(forbidden=true)])) is None,
  )
  assert_true(hevc_parse_config(hevcw_record([hevcw_sps(layer=1L)])) is None)
  assert_true(
    hevc_parse_config(hevcw_record([hevcw_sps(tid_plus1=0L)])) is None,
  )
  // 数组声明 SPS、NAL 却是 PPS（34）
  assert_true(
    hevc_parse_config(hevcw_record([hevcw_sps(nal_type=34L)])) is None,
  )
  // 数组声明 VPS（32）里放 SPS：类型相符但不是 SPS → 没有 SPS → None
  assert_true(
    hevc_parse_config(hevcw_record([hevcw_sps(nal_type=32L)], arr_type=32L))
    is None,
  )
  // 两条一样的 SPS → Some；两条不同 → None
  let two = hevcw_some(
    hevc_parse_config(hevcw_record([hevcw_sps(), hevcw_sps()])),
  )
  assert_eq(two.width, 64)
  assert_true(
    hevc_parse_config(hevcw_record([hevcw_sps(), hevcw_sps(width=128L)]))
    is None,
  )
  // SPS 数组 0 条 → None
  assert_true(
    hevc_parse_config(
      hevcw_record([], pps=false, n_arrays=1L, tail=b"\x00\x00\x00"),
    )
    is None,
  )
}

///|
test "hevc1 白盒：截断与防竞争——RBSP 尾截 4 字节仍 Some、截 5 字节（位深读到一半）→ None；03 后非法 / 03 结尾 → None" {
  assert_true(hevc_parse_config(hevcw_record([hevcw_sps(cut=4)])) is Some(_))
  assert_true(hevc_parse_config(hevcw_record([hevcw_sps(cut=5)])) is None)
  assert_true(hevc_parse_config(hevcw_record([hevcw_sps(cut=6)])) is None)
  assert_true(hevc_parse_config(hevcw_record([hevcw_sps(cut=30)])) is None)
  // NAL 只剩头
  assert_true(hevc_parse_config(hevcw_record([avc_hex("4201")])) is None)
  // 手算 P1 把第一处 03 后的 00 改成 12（非法防竞争）→ None；把尾部截成 00 00 03 结尾 → None
  assert_true(
    hevc_parse_config(
      hevcw_record([
        avc_hex("42010101400000031200b0000003000003001ea0208105eb924dac80"),
      ]),
    )
    is None,
  )
  assert_true(
    hevc_parse_config(hevcw_record([avc_hex("420101014000000300b0000003")]))
    is None,
  )
  // 截在数组头 / 条数 / 长度字段
  let full = hevcw_record([hevcw_sps()])
  assert_true(hevc_parse_config(full[:24].to_owned()) is None)
  assert_true(hevc_parse_config(full[:26].to_owned()) is None)
  assert_true(hevc_parse_config(full[:28].to_owned()) is None)
  assert_true(hevc_parse_config(full[:40].to_owned()) is None)
}

///|
test "hevc1 白盒：配置头与 SPS 矛盾不猜——chroma / 位深 / profile 任一不符 → None" {
  assert_true(hevc_parse_config(hevcw_record([hevcw_sps()], chroma=2L)) is None)
  assert_true(
    hevc_parse_config(hevcw_record([hevcw_sps()], bd_luma=2L, bd_chroma=2L))
    is None,
  )
  assert_true(
    hevc_parse_config(hevcw_record([hevcw_sps()], bd_luma=1L)) is None,
  )
  assert_true(
    hevc_parse_config(hevcw_record([hevcw_sps()], bd_chroma=1L)) is None,
  )
  assert_true(
    hevc_parse_config(hevcw_record([hevcw_sps()], profile_idc=2L)) is None,
  )
  assert_true(
    hevc_parse_config(hevcw_record([hevcw_sps(profile_idc=2L)], profile_idc=1L))
    is None,
  )
  // SPS 自己色度位深 ≠ 亮度位深：照实报亮度位深（配置头两字段也都等于各自）
  let mixed = hevcw_some(
    hevc_parse_config(hevcw_record([hevcw_sps(bd_chroma=2L)], bd_chroma=2L)),
  )
  assert_eq(mixed.bit_depth, 8)
}

///|
test "hevc1 白盒：子层与极值——max_sub_layers 1..6 可跳过、7 非法、子层保留位非 0 → None；配置头 numTemporalLayers 与 SPS 层数不符 → None；尺寸 0 / 超限、位深 9 → None" {
  for ms in [1L, 2L, 3L, 6L] {
    let i = hevcw_some(
      hevc_parse_config(hevcw_record([hevcw_sps(max_sub=ms)], ntl=ms + 1L)),
    )
    assert_eq((i.width, i.height), (64, 64))
    let j = hevcw_some(
      hevc_parse_config(
        hevcw_record([hevcw_sps(max_sub=ms, sub_profile=true)], ntl=ms + 1L),
      ),
    )
    assert_eq(j.width, 64)
    // 层数不符：配置头仍写 1 层
    assert_true(
      hevc_parse_config(hevcw_record([hevcw_sps(max_sub=ms)])) is None,
    )
    // 配置头写 0 层
    assert_true(
      hevc_parse_config(hevcw_record([hevcw_sps(max_sub=ms)], ntl=0L)) is None,
    )
  }
  assert_true(hevc_parse_config(hevcw_record([hevcw_sps(max_sub=7L)])) is None)
  assert_true(
    hevc_parse_config(
      hevcw_record([hevcw_sps(max_sub=1L, sub_reserved_bad=true)], ntl=2L),
    )
    is None,
  )
  // 单层却写 2 层 / 0 层
  assert_true(hevc_parse_config(hevcw_record([hevcw_sps()], ntl=2L)) is None)
  assert_true(hevc_parse_config(hevcw_record([hevcw_sps()], ntl=0L)) is None)
  // SPS NAL 的 nuh_temporal_id_plus1 只许 1
  assert_true(
    hevc_parse_config(hevcw_record([hevcw_sps(tid_plus1=2L)])) is None,
  )
  assert_true(hevc_parse_config(hevcw_record([hevcw_sps(width=0L)])) is None)
  assert_true(hevc_parse_config(hevcw_record([hevcw_sps(height=0L)])) is None)
  assert_true(
    hevc_parse_config(hevcw_record([hevcw_sps(width=1048577L)])) is None,
  )
  assert_eq(
    hevcw_some(
      hevc_parse_config(
        hevcw_record([hevcw_sps(width=1048576L, height=1048576L)]),
      ),
    ).width,
    1048576,
  )
  assert_true(hevc_parse_config(hevcw_record([hevcw_sps(bd_luma=9L)])) is None)
  assert_true(
    hevc_parse_config(
      hevcw_record([hevcw_sps(bd_chroma=9L, bd_luma=9L)], bd_luma=1L),
    )
    is None,
  )
  assert_true(hevc_parse_config(hevcw_record([hevcw_sps(chroma=4L)])) is None)
  // ue 前导零超过上限（31 个 0）：手写位串 31 个 0 再接 1 → None
  assert_true(
    hevc_parse_config(
      hevcw_record([avc_hex("420100000000000000008001ea0208105eb924db880")]),
    )
    is None,
  )
}

///|
test "hevc1 白盒：hevc_apply 只补缺值——轨写了 PixelWidth / BitsPerChannel / 已有色度时不动；帧率 / 隔行 / 色彩不补" {
  let info = hevcw_some(
    hevc_parse_config(
      hevcw_record([
        hevcw_sps(width=72L, height=72L, crop=Some((2L, 1L, 1L, 0L))),
      ]),
    ),
  )
  let t = mkv_track_default()
  hevc_apply(t, info)
  assert_eq((t.width, t.height, t.cp_bit_depth, t.cp_chroma), (66, 70, 8, 1))
  assert_true(t.frame_rate is None)
  assert_eq(t.interlaced, None)
  assert_eq(t.primaries, -1)
  assert_eq(t.full_range, None)
  let u = mkv_track_default()
  u.width = 100
  u.height = 50
  u.bits_per_channel = 10
  u.cp_chroma = 3
  hevc_apply(u, info)
  assert_eq(
    (u.width, u.height, u.cp_bit_depth, u.cp_chroma, u.bits_per_channel),
    (100, 50, -1, 3, 10),
  )
}

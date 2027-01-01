///|
// gxf_tracks1 白盒（私有函数）：包头合法性、帧率代码表、十进制 / Table 10 数值解析、MPEG 辅助串、时间码辅助信息、UMF 小端、音频采样率映射。

///|
test "gxf_header：leader / 类型 / 包长（≥16、4 的倍数）/ 保留 / 尾标全核，任一不符即 None" {
  let h = b"\x00\x00\x00\x00\x01\xbc\x00\x00\x01\x70\x00\x00\x00\x00\xe1\xe2"
  assert_eq(gxf_header(h), Some((0xBC, 368L)))
  assert_eq(
    gxf_header(
      b"\x00\x00\x00\x00\x01\xbf\x00\x00\x00\x0f\x00\x00\x00\x00\xe1\xe2",
    ),
    None,
  )
  assert_eq(
    gxf_header(
      b"\x00\x00\x00\x00\x01\xbf\x00\x00\x00\x13\x00\x00\x00\x00\xe1\xe2",
    ),
    None,
  )
  assert_eq(
    gxf_header(
      b"\x00\x00\x00\x00\x02\xbf\x00\x00\x00\x10\x00\x00\x00\x00\xe1\xe2",
    ),
    None,
  )
  assert_eq(
    gxf_header(
      b"\x00\x00\x00\x00\x01\xbf\x00\x00\x00\x10\x00\x00\x00\x01\xe1\xe2",
    ),
    None,
  )
  assert_eq(
    gxf_header(
      b"\x00\x00\x00\x00\x01\xbf\x00\x00\x00\x10\x00\x00\x00\x00\xe1\xe3",
    ),
    None,
  )
  assert_eq(gxf_header(b"\x00\x00\x00\x00\x01\xfb"), None)
}

///|
test "gxf_frame_rate：Table 6 八个代码的精确有理数；-1 / -2 / 0 / 9 → None" {
  assert_eq(gxf_frame_rate(1), Some({ num: 60L, den: 1L, }))
  assert_eq(gxf_frame_rate(2), Some({ num: 60000L, den: 1001L, }))
  assert_eq(gxf_frame_rate(3), Some({ num: 50L, den: 1L, }))
  assert_eq(gxf_frame_rate(5), Some({ num: 30000L, den: 1001L, }))
  assert_eq(gxf_frame_rate(6), Some({ num: 25L, den: 1L, }))
  assert_eq(gxf_frame_rate(8), Some({ num: 24000L, den: 1001L, }))
  assert_eq(gxf_frame_rate(-1), None)
  assert_eq(gxf_frame_rate(-2), None)
  assert_eq(gxf_frame_rate(0), None)
  assert_eq(gxf_frame_rate(9), None)
}

///|
test "gxf_parse_uint / gxf_parse_decimal：十进制逐位；非数字 / 空 / 指数形式 → None" {
  assert_eq(gxf_parse_uint("36"), Some(36L))
  assert_eq(gxf_parse_uint("4000000"), Some(4000000L))
  assert_eq(gxf_parse_uint(""), None)
  assert_eq(gxf_parse_uint("1e5"), None)
  assert_eq(gxf_parse_decimal("4000000.000000"), Some(4000000.0))
  assert_eq(gxf_parse_decimal("123.5"), Some(123.5))
  assert_eq(gxf_parse_decimal("-2.5"), Some(-2.5))
  assert_eq(gxf_parse_decimal("x"), None)
  assert_eq(gxf_parse_decimal(""), None)
  assert_eq(gxf_parse_decimal("1.5e3"), None)
}

///|
fn gxf_wb_track(
  mt : Int32,
  number~ : Int32 = 0,
  name~ : String? = None,
) -> GxfTrack {
  {
    number,
    media_type: mt,
    name,
    frame_rate_code: None,
    lines_code: None,
    fields_code: None,
    aux_br: None,
    aux_nl16: None,
    aux_cf: None,
    tc_start: None,
    tc_drop: None,
    tc_color: None,
    packets: 0L,
    first_field: -1L,
    last_field: -1L,
    head: None,
    gop: Mpeg2GopScan::new(),
    picture_len: -1L,
    first_valid_sample: -1L,
    last_valid_sample: -1L,
    gaps: 0L,
    order_bad: false,
    step_unknown: false,
    aux_conflict: false,
    aux_wrong: false,
    null_name: false,
  }
}

///|
test "gxf_parse_mpeg_aux：Table 7「标识 值\\n」里取 Br（浮点）/ nl16 / Cf，其它标识不管；Cf 非 1/2 不写" {
  let t = gxf_wb_track(12)
  gxf_parse_mpeg_aux(
    "Ver 1\nBr 4000000.000000\nIpg 1\nnl16 36\nCf 2\nPix 0\n", t,
  )
  assert_eq(t.aux_br, Some(4000000.0))
  assert_eq(t.aux_nl16, Some(36))
  assert_eq(t.aux_cf, Some(2))
  let u = gxf_wb_track(12)
  gxf_parse_mpeg_aux("Br abc\nnl16 -1\nCf 7\n", u)
  assert_eq(u.aux_br, None)
  assert_eq(u.aux_nl16, None)
  assert_eq(u.aux_cf, None)
}

///|
test "gxf_parse_tc_aux：Table 10 帧字节 = 十位×20 + 个位×2（偶数），秒 / 分 / 时 = 十位×10 + 个位的数值（非 BCD）；时字节低 5 位、bit 5 丢帧 / bit 6 彩帧 / bit 7 无效；奇数帧值 / 越界 / 非 8 字节不写" {
  // 26 3B 22 17 → 23:34:59:19（19 帧 = 1×20 + 9×2 = 38；59 / 34 / 23 的数值）
  let t = gxf_wb_track(8)
  gxf_parse_tc_aux(b"\x26\x3B\x22\x17\x00\x00\x00\x00", t)
  assert_eq(t.tc_start, Some("23:34:59:19"))
  assert_eq((t.tc_drop, t.tc_color), (Some(false), Some(false)))
  // 时字节换 57（0101 0111）：低 5 位仍是 23；bit 5 没置 → 不丢帧、bit 6 置 → 彩帧；起始值不变
  let u = gxf_wb_track(8)
  gxf_parse_tc_aux(Bytes::from_array([0x26, 0x3B, 0x22, 0x57, 0, 0, 0, 0]), u)
  assert_eq(u.tc_start, Some("23:34:59:19"))
  assert_eq((u.tc_drop, u.tc_color), (Some(false), Some(true)))
  // 只带丢帧位（37 = 0011 0111）：丢帧 true、彩帧 false、起始值不变
  let u2 = gxf_wb_track(8)
  gxf_parse_tc_aux(Bytes::from_array([0x26, 0x3B, 0x22, 0x37, 0, 0, 0, 0]), u2)
  assert_eq(
    (u2.tc_start, u2.tc_drop, u2.tc_color),
    (Some("23:34:59:19"), Some(true), Some(false)),
  )
  // 两位都带（77 = 0111 0111）：丢帧 + 彩帧，起始值不变
  let u3 = gxf_wb_track(8)
  gxf_parse_tc_aux(Bytes::from_array([0x26, 0x3B, 0x22, 0x77, 0, 0, 0, 0]), u3)
  assert_eq(
    (u3.tc_start, u3.tc_drop, u3.tc_color),
    (Some("23:34:59:19"), Some(true), Some(true)),
  )
  // 时字节 97：bit 7 无效 → 不报起始值
  let v = gxf_wb_track(8)
  gxf_parse_tc_aux(Bytes::from_array([0x26, 0x3B, 0x22, 0x97, 0, 0, 0, 0]), v)
  assert_eq((v.tc_start, v.tc_drop), (None, None))
  // 奇数帧值 07 → 不写
  let o = gxf_wb_track(8)
  gxf_parse_tc_aux(b"\x07\x03\x02\x01\x00\x00\x00\x00", o)
  assert_eq(o.tc_start, None)
  // 帧越界（7A = 122 → 十位 6 > 5）/ 秒 60 / 分 60 → 不写
  let f = gxf_wb_track(8)
  gxf_parse_tc_aux(b"\x7A\x03\x02\x01\x00\x00\x00\x00", f)
  assert_eq(f.tc_start, None)
  let s = gxf_wb_track(8)
  gxf_parse_tc_aux(b"\x26\x3C\x22\x17\x00\x00\x00\x00", s)
  assert_eq(s.tc_start, None)
  let m = gxf_wb_track(8)
  gxf_parse_tc_aux(b"\x26\x3B\x3C\x17\x00\x00\x00\x00", m)
  assert_eq(m.tc_start, None)
  // 非 8 字节 → 不写
  let w = gxf_wb_track(8)
  gxf_parse_tc_aux(b"\x26\x3B\x22\x17\x00\x00\x00", w)
  assert_eq(w.tc_start, None)
}

///|
test "gxf_u16 / gxf_u32 / gxf_i32 大端；gxf_u16_le / gxf_u32_le 小端；gxf_string 保留 / 不保留换行" {
  let b = Bytes::from_array([0x01, 0x70, 0xFF, 0xFF, 0xFF, 0xFE, 0x0A, 0x41])
  assert_eq(gxf_u16(b, 0), 368L)
  assert_eq(gxf_u32(b, 2), 0xFFFFFFFEL)
  assert_eq(gxf_i32(b, 2), -2)
  assert_eq(gxf_u16_le(b, 0), 0x7001L)
  assert_eq(gxf_u32_le(b, 2), 0xFEFFFFFFL)
  assert_eq(gxf_c_string(b[6:8].to_owned()), "?A")
  assert_eq(gxf_aux_string(b[6:8].to_owned()), "\nA")
}

///|
/// 白盒用：一条音频媒体描述（Table 16；轨信息按流序：先是类型内序号、再是类型字母）
fn gxf_wb_umf(num : Char, name : String?, rate : Int64) -> GxfUmfMedia {
  {
    info_a: num,
    info_b: 'A',
    track_type: 2L,
    fields: 100L,
    mark_in: 0L,
    mark_out: 100L,
    name,
    sampling_rate: rate,
    sample_size: 16L,
  }
}

///|
/// 白盒用：装一个布局，取第 target 条轨的采样率
fn gxf_wb_rate(
  tds : Array[(Char, Char, Int64)],
  tracks : Array[GxfTrack],
  medias : Array[GxfUmfMedia],
  target : Int32,
) -> Int64? {
  let layout = gxf_layout_default()
  for d in tds {
    layout.umf_track_descs.push(d)
  }
  for t in tracks {
    layout.tracks.push(t)
  }
  for m in medias {
    layout.umf_medias.push(m)
  }
  gxf_umf_audio_rate(layout, layout.tracks[target.to_int()])
}

///|
// gxf_tracks2：这条白盒原断言的是 G 的「条数相同按序配对」（名都为 None 也给 48000）——规范校核「条数相同不能证明归属」，改成唯一关联口径；
// 旧文本留档（DEVIATION §1）。新口径：Table 15「A0」恰一段 + Table 16 轨信息 A0 恰一条、音频类型、媒体名 = 轨名、采样率在 Int32 内。
test "gxf_umf_audio_rate：只按唯一可证关联（Table 15 段数 + Table 16 轨信息 / 类型 / 媒体名）取；名空 / 不等 / 段数不符 / 采样率 ≤ 0 或 > 2^31−1 留空" {
  let td1 : Array[(Char, Char, Int64)] = [('A', '0', 1L)]
  let a0 = [gxf_wb_track(10, number=1, name=Some("ES.A0"))]
  assert_eq(
    gxf_wb_rate(td1, a0, [gxf_wb_umf('0', Some("ES.A0"), 48000L)], 0),
    Some(48000L),
  )
  // 旧口径的「名都为 None 也按序取」不再成立：没有名就没有归属证据
  assert_eq(
    gxf_wb_rate(
      td1,
      [gxf_wb_track(10, number=1)],
      [gxf_wb_umf('0', None, 48000L)],
      0,
    ),
    None,
  )
  // 两条音轨但 Table 15 只有 A0：第二条留空；名不等留空
  let two = [
    gxf_wb_track(10, number=1, name=Some("ES.A0")),
    gxf_wb_track(10, number=2, name=Some("ES.A1")),
  ]
  let td01 : Array[(Char, Char, Int64)] = [('A', '0', 1L), ('A', '1', 1L)]
  let m_ok = gxf_wb_umf('0', Some("ES.A0"), 48000L)
  assert_eq(
    gxf_wb_rate(td1, two, [m_ok, gxf_wb_umf('1', Some("ES.A1"), 44100L)], 1),
    None,
  )
  assert_eq(
    gxf_wb_rate(td01, two, [gxf_wb_umf('1', Some("ES.A1"), 44100L), m_ok], 1),
    Some(44100L),
    msg="逆序仍按轨标识对上",
  )
  assert_eq(
    gxf_wb_rate(td01, two, [m_ok, gxf_wb_umf('1', Some("ES.X1"), 44100L)], 1),
    None,
  )
  // 段数 2 只给 1 条 → 留空；采样率 0 / 超 Int32 → 留空
  let td02 : Array[(Char, Char, Int64)] = [('A', '0', 1L), ('A', '1', 2L)]
  assert_eq(
    gxf_wb_rate(td02, two, [m_ok, gxf_wb_umf('1', Some("ES.A1"), 44100L)], 1),
    None,
  )
  assert_eq(
    gxf_wb_rate(td01, two, [m_ok, gxf_wb_umf('1', Some("ES.A1"), 0L)], 1),
    None,
  )
  assert_eq(
    gxf_wb_rate(
      td01,
      two,
      [m_ok, gxf_wb_umf('1', Some("ES.A1"), 0x80000000L)],
      1,
    ),
    None,
  )
}

///|
/// 语料样本首个媒体包的 64 字节载荷：MPEG-2 序列头（720×576）+ 序列扩展（0x48 = Main@Main）+ GOP / 图像头
let gxf_wb_seq_head : Bytes = b"\x00\x00\x01\xB3\x2D\x02\x40\x13\xFF\xFF\xE2\x28\x00\x00\x01\xB5\x14\x8A\x00\x01\x00\x00\x00\x00\x01\xB8\x00\x08\x00\x40\x00\x00\x01\x00\x00\x0F\xFF\xF8\x00\x00\x01\xB5\x8F\xFF\xF3\x41\x80\x00\x00\x01\x01\x2B\xF9\xC2\x30\x09\x89\x80\x50\xA0\xD2\x1A\x86\xA4"

///|
test "gxf 视频首包序列头：宽高 / 位深 / 色度 / 逐行 / 档位 / 级别取自序列头；高度与行数代码不同 → 留空；无序列头回退 map（宽 0、场数代码定扫描）" {
  let layout = gxf_layout_default()
  let v = gxf_wb_track(12)
  v.aux_nl16 = Some(36)
  v.aux_cf = Some(1)
  v.fields_code = Some(2)
  v.head = Some(gxf_wb_seq_head)
  layout.tracks.push(v)
  let r = gxf_report(container=Gxf, file_size=1000L, layout)
  match r.tracks[0] {
    Track::Video(t) => {
      assert_eq((t.width, t.height), (720, 576))
      assert_eq(t.bit_depth, Some(8))
      assert_eq(t.chroma_subsampling, Some(Yuv420))
      // 场数代码 2（容器时间线每帧 2 场）不等于隔行：扫描类型以序列头 progressive_sequence 为准
      assert_eq(t.interlaced, Some(false))
      assert_eq((t.profile, t.level), (Some("Main"), Some("Main")))
      // 没有媒体包证据 → 帧数 / 时长不给
      assert_true(t.sampling is None)
      assert_true(t.duration is None)
    }
    _ => fail("应是视频轨")
  }
  // 高度与 map 行数代码（36 × 16 = 576）一致才给；不同 → 留空（两份声明都不压过对方）
  let l2 = gxf_layout_default()
  let v2 = gxf_wb_track(12)
  v2.aux_nl16 = Some(30)
  v2.head = Some(gxf_wb_seq_head)
  l2.tracks.push(v2)
  match gxf_report(container=Gxf, file_size=1000L, l2).tracks[0] {
    Track::Video(t) => {
      assert_eq(t.height, 0)
      assert_eq(t.width, 720)
    }
    _ => fail("应是视频轨")
  }
  // 没有序列头：宽 0、高度取行数代码、色度取 Cf、扫描取场数代码、档位 / 级别 / 位深留空
  let l3 = gxf_layout_default()
  let v3 = gxf_wb_track(12)
  v3.aux_nl16 = Some(36)
  v3.aux_cf = Some(2)
  v3.fields_code = Some(1)
  l3.tracks.push(v3)
  match gxf_report(container=Gxf, file_size=1000L, l3).tracks[0] {
    Track::Video(t) => {
      assert_eq((t.width, t.height), (0, 576))
      assert_eq(t.chroma_subsampling, Some(Yuv422))
      assert_eq(t.interlaced, Some(false))
      assert_true(t.bit_depth is None && t.profile is None && t.level is None)
    }
    _ => fail("应是视频轨")
  }
}

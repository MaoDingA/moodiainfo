///|
// mp4_vc.mbt 白盒：VUI 明确色彩的门（colr 优先 / colr 损坏不借 / 描述选择 / 代码 2 未指定不当明确）。夹具用 avcw_*（白盒）。

///|
fn vcw_b32(n : Int32) -> Bytes {
  Bytes::from_array([
    ((n >> 24) & 0xFF).to_byte(),
    ((n >> 16) & 0xFF).to_byte(),
    ((n >> 8) & 0xFF).to_byte(),
    (n & 0xFF).to_byte(),
  ])
}

///|
fn vcw_zeros(n : Int32) -> Bytes {
  Bytes::makei(n, fn(_) { b'\x00' })
}

///|
/// avcC 盒（8 字节头 + 体），体给白盒 avcw_avcc
fn vcw_avcc_box(body : Bytes) -> Bytes {
  vcw_b32(8 + body.length()) + b"avcC" + body
}

///|
test "iso_parse_entry_vc：VUI 明确写了 video_signal_type（full_range 已知）→ vc_vui、H.273 代码原值；代码 2（未指定）→ 该项 -1；iso_track_colour：colr 优先、colr 损坏不借 VUI、描述选择不适用 → None" {
  let sps = avcw_sps(
    vui=Some(
      avcw_vui_colour(full_range=true, primaries=9, transfer=16, matrix=1),
    ),
  )
  // avcw_sps 给的是 RBSP，要包 NAL 头 + 防竞争字节（avcw_nal）才是 avcC 里的 SPS
  let avcc = avcw_avcc(avcw_nal(sps))
  let children = vcw_avcc_box(avcc)
  // 对照：直接喂给 avc_parse_config 能解析（证明夹具可用）
  assert_true(avc_parse_config(avcc) is Some(_))
  let info = iso_default_mdia()
  // mp4vc2 起：位深 / 色度 / 尺寸 / VUI 都要 stsd 可信（stsd_count_ok 且 !stsd_bad）；白盒直接解析子盒区，先把 stsd 标成可信
  info.stsd_count_ok = true
  iso_parse_entry_vc(children, 0, children.length(), "avc1", info)
  assert_true(info.vc_seen)
  assert_false(info.vc_conflict)
  assert_eq(info.vc_bit_depth, 8)
  assert_eq(info.vc_chroma, 1)
  assert_true(info.vc_vui)
  assert_eq((info.vc_primaries, info.vc_transfer, info.vc_matrix), (9, 16, 1))
  assert_eq(info.vc_full_range, Some(true))
  // 组装：没有 colr 时给 VUI
  let c = iso_track_colour(info, true)
  assert_eq(
    c,
    Some({
      primaries: Some(9),
      transfer: Some(16),
      matrix: Some(1),
      full_range: Some(true),
    }),
  )
  // colr 损坏 → 不借 VUI
  info.colr_bad = true
  assert_eq(iso_track_colour(info, true), None)
  // colr 盒可信 → colr 优先（1/1/1 未写范围）；视频轨 + 计数可信 + 描述指第 1 条
  info.handler = "vide"
  info.colr_bad = false
  info.colr_seen = true
  info.colr_primaries = 1
  info.colr_transfer = 1
  info.colr_matrix = 1
  info.colr_range = -1
  info.stsd_count_ok = true
  info.stsd_count = 1
  info.stsc_table_seen = true
  info.stsc_desc = 1
  assert_eq(
    iso_track_colour(info, true),
    Some({
      primaries: Some(1),
      transfer: Some(1),
      matrix: Some(1),
      full_range: None,
    }),
  )
  // 描述选择不适用（stsc 指第 2 条）→ None
  info.stsc_desc = 2
  assert_eq(iso_track_colour(info, false), None)
  // 代码 2（未指定）不当明确
  let sps2 = avcw_sps(
    vui=Some(
      avcw_vui_colour(full_range=false, primaries=2, transfer=2, matrix=2),
    ),
  )
  let ch2 = vcw_avcc_box(avcw_avcc(avcw_nal(sps2)))
  let i2 = iso_default_mdia()
  i2.stsd_count_ok = true
  iso_parse_entry_vc(ch2, 0, ch2.length(), "avc1", i2)
  assert_true(i2.vc_vui)
  assert_eq((i2.vc_primaries, i2.vc_transfer, i2.vc_matrix), (-1, -1, -1))
  assert_eq(i2.vc_full_range, Some(false))
  assert_eq(
    iso_track_colour(i2, true),
    Some({
      primaries: None,
      transfer: None,
      matrix: None,
      full_range: Some(false),
    }),
  )
  // 没写 video_signal_type（vui None）→ 不算 VUI
  let ch3 = vcw_avcc_box(avcw_avcc(avcw_nal(avcw_sps())))
  let i3 = iso_default_mdia()
  i3.stsd_count_ok = true
  iso_parse_entry_vc(ch3, 0, ch3.length(), "avc1", i3)
  assert_false(i3.vc_vui)
  assert_eq(iso_track_colour(i3, true), None)
  assert_eq(iso_vc_bit_depth(i3, true), Some(8))
}

///|
test "iso_parse_entry_vc：类型不匹配不借；同类两张不同 → vc_conflict（位深 / 色度 / 尺寸都 None）；两张相同 → 照给；头非法 / 越界 / 嵌套 size=0 走停" {
  let avcc = avcw_avcc(avcw_nal(avcw_sps()))
  let one = vcw_avcc_box(avcc)
  let a = iso_default_mdia()
  iso_parse_entry_vc(one, 0, one.length(), "hvc1", a)
  assert_false(a.vc_seen)
  let two_same = one + one
  let b = iso_default_mdia()
  b.stsd_count_ok = true
  iso_parse_entry_vc(two_same, 0, two_same.length(), "avc1", b)
  assert_false(b.vc_conflict)
  assert_eq(iso_vc_bit_depth(b, true), Some(8))
  // 第二张：高档 10 位（字节必不同）
  let other = vcw_avcc_box(
    avcw_avcc(avcw_nal(avcw_sps(profile=100, bd_luma=10, bd_chroma=10))),
  )
  assert_true(other != one)
  let two_diff = one + other
  let c = iso_default_mdia()
  iso_parse_entry_vc(two_diff, 0, two_diff.length(), "avc1", c)
  assert_true(c.vc_conflict)
  assert_eq(iso_vc_bit_depth(c, true), None)
  assert_eq(iso_vc_chroma(c, true), None)
  assert_eq(iso_vc_size(c, true), (0, 0))
  // 嵌套 size=0：头解读为「到末尾」，不按配置盒读；mp4vc2 起同类可辨 → 冲突
  let d = iso_default_mdia()
  let z = b"\x00\x00\x00\x00avcC" + avcc
  iso_parse_entry_vc(z, 0, z.length(), "avc1", d)
  assert_false(d.vc_seen)
  assert_true(d.vc_conflict)
}

///|
test "mp4vc2 同类坏盒粘性冲突：好 avcC 后跟 size<8 / 扩展高位 / 扩展头声明小于 16 / size=0 / 越条目尾（物理剩余量）→ vc_conflict（位深 / 色度 / 尺寸 None）；坏先好后、好-坏-好 都冲突；缺扩展头只在真正的条目尾测（坏 + 好 拼接后 12 字节会被下一盒补成 largesize 低 32 位，不再缺头——单列「拼接变形」案例，证不误报）；错类型与无关子盒不算冲突；avc2 / avc4 不认 avcC" {
  let one = vcw_avcc_box(avcw_avcc(avcw_nal(avcw_sps())))
  // 位置无关的坏头：在任何位置都可辨为坏
  let bads_anywhere : Array[Bytes] = [
    vcw_b32(4) + b"avcC", // size < 8
    vcw_b32(1) + b"avcC" + b"\x80\x00\x00\x00" + vcw_b32(40) + vcw_zeros(8), // 扩展高位
    vcw_b32(1) + b"avcC" + vcw_zeros(4) + vcw_b32(4), // 扩展头声明 4（小于 16）
    b"\x00\x00\x00\x00avcC" + avcw_avcc(avcw_nal(avcw_sps())), // 嵌套 size=0
    vcw_b32(8 + 64 + one.length()) + b"avcC" + one[8:].to_owned(), // 声明越过条目尾（物理剩余量不够）
  ]
  for bad in bads_anywhere {
    // 好后坏
    let a = iso_default_mdia()
    a.stsd_count_ok = true
    let ch = one + bad
    iso_parse_entry_vc(ch, 0, ch.length(), "avc1", a)
    assert_true(a.vc_conflict)
    assert_eq(iso_vc_bit_depth(a, true), None)
    assert_eq(iso_vc_chroma(a, true), None)
    assert_eq(iso_vc_size(a, true), (0, 0))
    // 坏先好后
    let b = iso_default_mdia()
    b.stsd_count_ok = true
    let ch2 = bad + one
    iso_parse_entry_vc(ch2, 0, ch2.length(), "avc1", b)
    assert_true(b.vc_conflict)
    assert_eq(iso_vc_bit_depth(b, true), None)
    // 好-坏-好
    let c = iso_default_mdia()
    c.stsd_count_ok = true
    let ch3 = one + bad + one
    iso_parse_entry_vc(ch3, 0, ch3.length(), "avc1", c)
    assert_true(c.vc_conflict)
    assert_eq(iso_vc_bit_depth(c, true), None)
  }
  // 缺扩展头：只在真正的条目尾（后面没有字节补）才是坏头
  let noext = vcw_b32(1) + b"avcC" + vcw_zeros(4)
  let d1 = iso_default_mdia()
  d1.stsd_count_ok = true
  let ch4 = one + noext
  iso_parse_entry_vc(ch4, 0, ch4.length(), "avc1", d1)
  assert_true(d1.vc_conflict)
  assert_eq(iso_vc_bit_depth(d1, true), None)
  let d2 = iso_default_mdia()
  d2.stsd_count_ok = true
  let ch5 = one + noext + one
  iso_parse_entry_vc(ch5, 0, ch5.length(), "avc1", d2)
  assert_true(d2.vc_conflict)
  // 拼接变形：12 字节「缺扩展头」后面紧跟好盒 → 头被补成 largesize（hi 0、lo = 下一盒 size），不再缺头：
  // 按字节它是一张声明盖住下一盒的同类盒，体是垃圾 → 解析不出（vc_seen 真但无值），后面的好盒被盖住没进遍历；
  // 没有可证的两张不同 → 不算冲突，但位深 / 色度 / 尺寸全 None——不误报
  let morph = iso_default_mdia()
  morph.stsd_count_ok = true
  let ch6 = noext + one
  iso_parse_entry_vc(ch6, 0, ch6.length(), "avc1", morph)
  assert_true(morph.vc_seen)
  assert_false(morph.vc_conflict)
  assert_eq(iso_vc_bit_depth(morph, true), None)
  assert_eq(iso_vc_chroma(morph, true), None)
  assert_eq(iso_vc_size(morph, true), (0, 0))
  // 缺扩展头单独一个（条目尾、没有好盒在先）：已证坏，不报位深
  let d3 = iso_default_mdia()
  d3.stsd_count_ok = true
  iso_parse_entry_vc(noext, 0, noext.length(), "avc1", d3)
  assert_false(d3.vc_seen)
  assert_true(d3.vc_conflict)
  // 错类型：avc1 下的坏 hvcC 不算冲突；hvc1 下的坏 avcC 不算冲突（也没读到）
  let e = iso_default_mdia()
  e.stsd_count_ok = true
  let ch4 = one + (vcw_b32(4) + b"hvcC")
  iso_parse_entry_vc(ch4, 0, ch4.length(), "avc1", e)
  assert_false(e.vc_conflict)
  assert_eq(iso_vc_bit_depth(e, true), Some(8))
  let f = iso_default_mdia()
  f.stsd_count_ok = true
  let ch5 = vcw_b32(4) + b"avcC"
  iso_parse_entry_vc(ch5, 0, ch5.length(), "hvc1", f)
  assert_false(f.vc_conflict)
  assert_false(f.vc_seen)
  // 无关子盒：坏 pasp 只停遍历，不算冲突
  let g = iso_default_mdia()
  g.stsd_count_ok = true
  let ch6 = one + (vcw_b32(4) + b"pasp")
  iso_parse_entry_vc(ch6, 0, ch6.length(), "avc1", g)
  assert_false(g.vc_conflict)
  assert_eq(iso_vc_bit_depth(g, true), Some(8))
  // avc2 / avc4 缺依据不接
  for codec in ["avc2", "avc4"] {
    let h = iso_default_mdia()
    h.stsd_count_ok = true
    iso_parse_entry_vc(one, 0, one.length(), codec, h)
    assert_false(h.vc_seen)
    assert_eq(iso_vc_bit_depth(h, true), None)
  }
  // stsd 不可信（stsd_bad）→ 位深 / 色度 / 尺寸 / VUI 都 None，哪怕配置盒完好
  let i = iso_default_mdia()
  i.stsd_count_ok = true
  iso_parse_entry_vc(one, 0, one.length(), "avc1", i)
  assert_eq(iso_vc_bit_depth(i, true), Some(8))
  i.stsd_bad = true
  assert_eq(iso_vc_bit_depth(i, true), None)
  assert_eq(iso_vc_chroma(i, true), None)
  assert_eq(iso_vc_size(i, true), (0, 0))
  assert_eq(iso_track_colour(i, true), None)
  // 坏 colr 本身不抹去位深：colr_bad 只关颜色
  let j = iso_default_mdia()
  j.stsd_count_ok = true
  iso_parse_entry_vc(one, 0, one.length(), "avc1", j)
  j.colr_bad = true
  assert_eq(iso_vc_bit_depth(j, true), Some(8))
  assert_eq(iso_track_colour(j, true), None)
}

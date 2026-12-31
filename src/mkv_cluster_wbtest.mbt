///|
/// 夹具：单字节。
fn mkc_b(v : Int32) -> Bytes {
  Bytes::makei(1, fn(_) { v.to_byte() })
}

///|
/// 夹具：EBML 元素 = ID（1 字节，含 marker）+ 尺寸（1–2 字节 vint）+ 体。
fn mkc_el(id : Int32, body : Bytes) -> Bytes {
  let n = body.length()
  let size = if n < 127 {
    mkc_b(0x80 | n)
  } else if n < 16383 {
    mkc_b(0x40 | (n >> 8)) + mkc_b(n & 0xFF)
  } else {
    abort("fixture too large")
  }
  mkc_b(id) + size + body
}

///|
/// 夹具：无符号整数元素体（1 字节）。
fn mkc_uint_el(id : Int32, v : Int64) -> Bytes {
  mkc_el(id, mkc_b(v.to_int()))
}

///|
/// 夹具：SimpleBlock = 轨号 vint（1 字节，<127）+ int16 相对时间戳 + 标志 + 帧。
fn mkc_simpleblock(track : Int32, rel : Int32, frame : Bytes) -> Bytes {
  let flags = if rel == 0 { 0x80 } else { 0 }
  mkc_el(
    0xA3,
    mkc_b(0x80 | track) +
    mkc_b((rel >> 8) & 0xFF) +
    mkc_b(rel & 0xFF) +
    mkc_b(flags) +
    frame,
  )
}

///|
/// 夹具：BlockGroup > Block（无标志字节）。
fn mkc_blockgroup_block(track : Int32, rel : Int32, frame : Bytes) -> Bytes {
  mkc_el(
    0xA0,
    mkc_el(
      0xA1,
      mkc_b(0x80 | track) + mkc_b((rel >> 8) & 0xFF) + mkc_b(rel & 0xFF) + frame,
    ),
  )
}

///|
/// 夹具：Cluster 元素头（ID 4 字节 + 8 字节尺寸），体在后面拼接。
fn mkc_header(size : Int64) -> Bytes {
  Bytes::makei(4, fn(i) { (0x1F43B675 >> (8 * (3 - i))).to_byte() }) +
  mkc_b(0x01) +
  Bytes::makei(8, fn(i) { (size >> (8 * (7 - i))).to_byte() })
}

///|
test "mkv_vp9_keyframe_facts：VP9 关键帧无压缩头 → profile / 位深 / 色度（libvpx 位序）" {
  // 首字节 0x82 = 10 | profile 00 | show_existing 0 | KEY_FRAME | show_frame 1 | error_res 0；同步码 0x49 0x83 0x42；
  // 第 4 字节 0x00 = color_space 0（未知）；profile 0 固定 8 位 4:2:0
  assert_eq(
    mkv_vp9_keyframe_facts(b"\x82\x49\x83\x42\x00\x00"),
    Some((0, 8, 1)),
  )
  // 非关键帧（bit 2 = 1）→ 不认
  assert_eq(mkv_vp9_keyframe_facts(b"\x86\x49\x83\x42\x00\x00"), None)
  // show_existing_frame 置位 → 不认
  assert_eq(mkv_vp9_keyframe_facts(b"\x8a\x49\x83\x42\x00\x00"), None)
  // 帧标记不是 10 → 不认
  assert_eq(mkv_vp9_keyframe_facts(b"\xc2\x49\x83\x42\x00\x00"), None)
  // 同步码不对 → 不认
  assert_eq(mkv_vp9_keyframe_facts(b"\x82\x49\x83\x43\x00\x00"), None)
  // 太短 → 不认
  assert_eq(mkv_vp9_keyframe_facts(b"\x82\x49\x83"), None)
  // profile 1（low = 1）：0xA2 = 10 | 1 0 | 0 | 0 | 1 | 0；color_space 0、color_range 0、ssx 0、ssy 0 → 8 位 4:4:4
  assert_eq(
    mkv_vp9_keyframe_facts(b"\xa2\x49\x83\x42\x00\x00"),
    Some((1, 8, 3)),
  )
  // profile 1、ssx 1 ssy 0（bit 36 = 1）→ 4:2:2
  assert_eq(
    mkv_vp9_keyframe_facts(b"\xa2\x49\x83\x42\x08\x00"),
    Some((1, 8, 2)),
  )
  // profile 2（high = 1）：0x92；bit 32 = 0 → 10 位；profile 2 固定 4:2:0
  assert_eq(
    mkv_vp9_keyframe_facts(b"\x92\x49\x83\x42\x00\x00"),
    Some((2, 10, 1)),
  )
  // profile 2：bit 32 = 1 → 12 位
  assert_eq(
    mkv_vp9_keyframe_facts(b"\x92\x49\x83\x42\x80\x00"),
    Some((2, 12, 1)),
  )
  // profile 3（1 1）：0xB2；bit 32 = 0 → 10 位；color_range 0、ssx 0、ssy 0 → 4:4:4
  assert_eq(
    mkv_vp9_keyframe_facts(b"\xb2\x49\x83\x42\x00\x00"),
    Some((3, 10, 3)),
  )
}

///|
test "mkv_payload_add：块计数 / 帧数据字节 / 时间戳间隔 / lacing / 首块副本" {
  let x = mkv_payload_default()
  mkv_payload_add(
    x,
    abs_ns=Some(0L),
    laced=false,
    data=b"\x82\x49\x83\x42\x00\x00\x01",
    keyframe=Some(true),
  )
  mkv_payload_add(
    x,
    abs_ns=Some(100000000L),
    laced=false,
    data=Bytes::makei(10, fn(_) { 0x00 }),
    keyframe=Some(false),
  )
  mkv_payload_add(
    x,
    abs_ns=Some(200000000L),
    laced=true,
    data=Bytes::makei(10, fn(_) { 0x00 }),
    keyframe=Some(false),
  )
  assert_eq(x.count, 3L)
  assert_eq(x.bytes, 27L)
  assert_eq(x.ts_set, [0L, 100000000L, 200000000L])
  assert_true(x.laced)
  assert_false(x.uniform_size)
  assert_eq(x.first_data, Some(b"\x82\x49\x83\x42\x00\x00\x01"))
  assert_eq(x.first_keyframe, Some(true))
  // 时长 = 末 − 首 + 唯一间隔；带 lacing 不影响时间戳口径
  assert_eq(mkv_payload_duration_ns(x, default_ns=None), Some(300000000L))
  assert_eq(mkv_payload_constant(x), Some(true))
  // 间隔不唯一 → 时长只在有可信 DefaultDuration 时给
  let y = mkv_payload_default()
  mkv_payload_add(y, abs_ns=Some(0L), laced=false, data=b"\x00", keyframe=None)
  mkv_payload_add(
    y,
    abs_ns=Some(100000000L),
    laced=false,
    data=b"\x00",
    keyframe=None,
  )
  mkv_payload_add(
    y,
    abs_ns=Some(350000000L),
    laced=false,
    data=b"\x00",
    keyframe=None,
  )
  assert_eq(mkv_payload_intervals(y), Some([100000000L, 250000000L]))
  assert_eq(mkv_payload_duration_ns(y, default_ns=None), None)
  assert_eq(
    mkv_payload_duration_ns(y, default_ns=Some(40000000L)),
    Some(390000000L),
  )
  assert_eq(mkv_payload_constant(y), Some(false))
  // B 帧：块顺序 ≠ 显示顺序，按排序后的时间戳算跨度与间隔
  let b = mkv_payload_default()
  mkv_payload_add(b, abs_ns=Some(0L), laced=false, data=b"\x00", keyframe=None)
  mkv_payload_add(
    b,
    abs_ns=Some(200000000L),
    laced=false,
    data=b"\x00",
    keyframe=None,
  )
  mkv_payload_add(
    b,
    abs_ns=Some(100000000L),
    laced=false,
    data=b"\x00",
    keyframe=None,
  )
  assert_eq(b.ts_set, [0L, 100000000L, 200000000L])
  assert_eq(mkv_payload_duration_ns(b, default_ns=None), Some(300000000L))
  assert_eq(mkv_payload_constant(b), Some(true))
  // 不同时间戳超过上限 → overflow：跨度 / 间隔 / 时长都不给
  let o = mkv_payload_default()
  for i in 0L..<(mkv_max_distinct_deltas.to_int64() + 2L) {
    mkv_payload_add(
      o,
      abs_ns=Some(i * 1000000L),
      laced=false,
      data=b"\x00",
      keyframe=None,
    )
  }
  assert_true(o.ts_overflow)
  assert_eq(mkv_payload_duration_ns(o, default_ns=Some(1000000L)), None)
  assert_eq(mkv_payload_constant(o), None)
}

///|
test "mkv_parse_cluster：Timestamp + SimpleBlock + BlockGroup>Block 逐轨累计；体不完整时一个块都不计并置不完整" {
  // 合成 Cluster：Timestamp 100（ms，scale 1e6）、SimpleBlock track1 rel 0 key、BlockGroup>Block track2 rel 0
  let cluster_body = mkc_uint_el(0xE7, 100L) +
    mkc_simpleblock(1, 0, b"\x10\x11\x12") +
    mkc_blockgroup_block(2, 5, b"\x20\x21")
  let cluster = mkc_header(cluster_body.length().to_int64()) + cluster_body
  let p = mkv_plan_new(1000L)
  p.seg_start = 0L
  p.seg_end = 1000L
  p.have_info = true
  p.have_tracks = true
  let t1 = mkv_track_default()
  t1.number = 1
  t1.track_type = 1
  let t2 = mkv_track_default()
  t2.number = 2
  t2.track_type = 2
  p.tracks.push(t1)
  p.tracks.push(t2)
  let body_at = cluster.length() - cluster_body.length()
  mkv_parse_cluster(cluster, body_at, cluster.length(), p, full=true)
  assert_true(p.payload_complete)
  let x1 = t1.payload.unwrap()
  assert_eq((x1.count, x1.bytes, x1.ts_set), (1L, 3L, [100000000L]))
  assert_eq(x1.first_keyframe, Some(true))
  let x2 = t2.payload.unwrap()
  assert_eq(
    (x2.count, x2.bytes, x2.ts_set, x2.first_keyframe),
    (1L, 2L, [105000000L], None),
  )
  // 体不完整：一个块都不计、置不完整
  let p2 = mkv_plan_new(1000L)
  p2.seg_start = 0L
  p2.seg_end = 1000L
  p2.have_info = true
  p2.have_tracks = true
  let t3 = mkv_track_default()
  t3.number = 1
  t3.track_type = 1
  p2.tracks.push(t3)
  mkv_parse_cluster(cluster, body_at, cluster.length(), p2, full=false)
  assert_false(p2.payload_complete)
  assert_true(t3.payload is None)
}

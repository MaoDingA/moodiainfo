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
  // 不同时间戳超过集合上限：集合标 overflow，但流式事实（min / max / 锚点 gcd / 计数）仍在——
  // 恒定 1 ms 间隔可以精确证明（max − min == g × (count − 1)）→ 时长 / 间隔 / CFR 照给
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
  assert_eq(mkv_payload_duration_ns(o, default_ns=None), Some(66000000L))
  assert_eq(mkv_payload_constant(o), Some(true))
  assert_eq(mkv_payload_intervals(o), None)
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

///|
test "mkv 载荷时间戳流式统计：> 64 个恒定间隔的时间戳 → 时长 / CFR / 末间隔照给（集合 overflow 只影响精确间隔集）；乱序（B 帧）到达不影响；VFR 超上限 → 时长按声明的 DefaultDuration、CFR=false；无声明 → 留空；重复时间戳 → 不唯一；单位间隔 0 / 负值防溢出" {
  // 96 个 20 ms 音频块（真实长度轨的典型）
  let a = mkv_payload_default()
  for i in 0L..<96L {
    mkv_payload_add(
      a,
      abs_ns=Some(i * 20000000L),
      laced=false,
      data=b"\x00",
      keyframe=None,
    )
  }
  assert_true(a.ts_overflow)
  assert_eq(mkv_payload_duration_ns(a, default_ns=None), Some(1920000000L))
  assert_eq(mkv_payload_constant(a), Some(true))
  assert_eq(mkv_payload_interval_ns(a), Some(20000000L))
  // 乱序到达（B 帧：显示顺序 0, 2, 1, 4, 3, …），间隔恒定 40 ms → 仍唯一
  let b = mkv_payload_default()
  for i in 0L..<80L {
    let k = i / 2L * 2L + (if i % 2L == 0L { 0L } else { -1L })
    mkv_payload_add(
      b,
      abs_ns=Some((k + 1L) * 40000000L),
      laced=false,
      data=b"\x00",
      keyframe=None,
    )
  }
  assert_true(b.ts_overflow)
  // k ∈ {−1, 0, 1, …, 78} → 时间戳 0..3160 ms 共 80 个，跨度 3160 + 间隔 40 = 3200 ms
  assert_eq(mkv_payload_duration_ns(b, default_ns=None), Some(3200000000L))
  assert_eq(mkv_payload_interval_ns(b), Some(40000000L))
  // VFR：交替 20 ms / 30 ms 超上限 → 不唯一：有声明 → 时长按声明、CFR=false、间隔 None；无声明 → 时长留空
  let v = mkv_payload_default()
  for i in 0L..<100L {
    let ns = i / 2L * 50000000L + (if i % 2L == 1L { 20000000L } else { 0L })
    mkv_payload_add(
      v,
      abs_ns=Some(ns),
      laced=false,
      data=b"\x00",
      keyframe=None,
    )
  }
  assert_eq(mkv_payload_constant(v), Some(false))
  assert_eq(mkv_payload_interval_ns(v), None)
  // 末块 i = 99：49 × 50 ms + 20 ms = 2470 ms → 跨度 2470 + 声明 25 = 2495 ms
  assert_eq(
    mkv_payload_duration_ns(v, default_ns=Some(25000000L)),
    Some(2495000000L),
  )
  assert_eq(mkv_payload_duration_ns(v, default_ns=None), None)
  // 重复时间戳（两块同一时刻，≤ 上限）：沿用「不同显示时间戳」去重口径 → 唯一 10 ms、时长 340 + 10 = 350 ms
  let d = mkv_payload_default()
  for i in 0L..<70L {
    mkv_payload_add(
      d,
      abs_ns=Some(i / 2L * 10000000L),
      laced=false,
      data=b"\x00",
      keyframe=None,
    )
  }
  assert_eq((d.ts_count, d.ts_overflow), (35L, false))
  assert_eq(mkv_payload_constant(d), Some(true))
  assert_eq(
    mkv_payload_duration_ns(d, default_ns=Some(10000000L)),
    Some(350000000L),
  )
  // 重复时间戳且超过上限：计数按块数 → 证明不成立 → 保守判不唯一、时长退回声明（只会漏判不会误判）
  let d2 = mkv_payload_default()
  for i in 0L..<200L {
    mkv_payload_add(
      d2,
      abs_ns=Some(i / 2L * 10000000L),
      laced=false,
      data=b"\x00",
      keyframe=None,
    )
  }
  assert_true(d2.ts_overflow)
  assert_eq(mkv_payload_constant(d2), Some(false))
  assert_eq(
    mkv_payload_duration_ns(d2, default_ns=Some(10000000L)),
    Some(1000000000L),
  )
  assert_eq(mkv_payload_duration_ns(d2, default_ns=None), None)
  // 不足两个时间戳：只有 min / max，无间隔
  let one = mkv_payload_default()
  mkv_payload_add(
    one,
    abs_ns=Some(5000000L),
    laced=false,
    data=b"\x00",
    keyframe=None,
  )
  assert_eq((one.ts_min, one.ts_max, one.ts_count), (5000000L, 5000000L, 1L))
  assert_eq(mkv_payload_interval_ns(one), None)
  assert_eq(mkv_payload_duration_ns(one, default_ns=Some(1000000L)), None)
  // 极端值不溢出：锚点 0、时间戳接近 Int64 最大 ÷ 2 → 跨度与 gcd 仍按 Int64 算（不回绕成负）
  let e = mkv_payload_default()
  let base = 4000000000000000000L
  mkv_payload_add(
    e,
    abs_ns=Some(base),
    laced=false,
    data=b"\x00",
    keyframe=None,
  )
  mkv_payload_add(
    e,
    abs_ns=Some(base + 1000000000L),
    laced=false,
    data=b"\x00",
    keyframe=None,
  )
  assert_eq(mkv_payload_duration_ns(e, default_ns=None), Some(2000000000L))
}

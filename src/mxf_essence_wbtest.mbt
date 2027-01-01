///|
/// 夹具：KLV = 键 + BER（4 字节）+ 值。
fn mxe_klv(key : Bytes, value : Bytes) -> Bytes {
  key + b"\x83" + mxe_be3(value.length().to_int64()) + value
}

///|
fn mxe_be3(n : Int64) -> Bytes {
  Bytes::makei(3, fn(i) { ((n >> (8 * (2 - i))) & 0xFF).to_byte() })
}

///|
fn mxe_be8(n : Int64) -> Bytes {
  Bytes::makei(8, fn(i) { ((n >> (8 * (7 - i))) & 0xFF).to_byte() })
}

///|
fn mxe_partition(kind : Int32, header_bytes : Int64) -> Bytes {
  // 分区包值：88 字节定长 + 本质容器批（0 项）；HeaderByteCount @32；this/prev @8/@16 = 0
  let v : Array[Byte] = Array::makei(88, fn(_) { 0x00 })
  let hb = mxe_be8(header_bytes)
  for i in 0..<8 {
    v[32 + i] = hb[i]
  }
  let key : Array[Byte] = Array::make(16, 0x00)
  let prefix = b"\x06\x0E\x2B\x34\x02\x05\x01\x01\x0D\x01\x02\x01\x01"
  for i in 0..<12 {
    key[i] = prefix[i]
  }
  key[12] = 0x01
  key[13] = kind.to_byte()
  key[14] = 0x04
  key[15] = 0x00
  mxe_klv(Bytes::from_array(key), Bytes::from_array(v))
}

///|
fn mxe_gc(track : Int32, payload : Bytes) -> Bytes {
  let key : Array[Byte] = Array::make(16, 0x00)
  let prefix = b"\x06\x0E\x2B\x34\x01\x02\x01\x01\x0D\x01\x03\x01"
  for i in 0..<12 {
    key[i] = prefix[i]
  }
  key[12] = 0x15
  key[13] = 0x01
  key[14] = (track >> 8).to_byte()
  key[15] = track.to_byte()
  mxe_klv(Bytes::from_array(key), payload)
}

///|

///|
async fn mxe_scan(data : Bytes, layout : MxfLayout) -> Unit {
  let budget = { left: probe_total_cap, }
  let r = memory_reader(data)
  mxf_essence_scan(r, data.length().to_int64(), b"", layout, budget)
}

///|
fn mxe_count(layout : MxfLayout, tn : Bytes) -> (Int64, Int64, Int32) {
  match mxf_essence_of(layout, Some(tn)) {
    None => (-1L, -1L, -1)
    Some(e) =>
      (
        e.units,
        e.bytes,
        match e.first {
          None => -1
          Some(f) => f.length()
        },
      )
  }
}

///|

///|
async test "mxf_essence：分区包按 HeaderByteCount 跳窗、GC 元素按轨累计元素数 / 载荷字节并留首元素头、其它元素按长度跳过；走到文件尾即完整" {
  let meta = Bytes::makei(300, fn(_) { 0xAB }) // 头分区元数据窗（不读）
  let sys = mxe_klv(
    b"\x06\x0E\x2B\x34\x01\x01\x01\x02\x03\x01\x02\x10\x01\x00\x00\x00",
    Bytes::makei(16, fn(_) { 0x00 }),
  )
  let v1 = mxe_gc(
    0x0500,
    b"\x00\x00\x01\xB3" + Bytes::makei(60, fn(_) { 0x11 }),
  ) // 64 字节载荷
  let a1 = mxe_gc(0x0300, Bytes::makei(8, fn(_) { 0x22 }))
  let v2 = mxe_gc(0x0500, Bytes::makei(100, fn(_) { 0x33 }))
  let file = mxe_partition(0x02, meta.length().to_int64()) +
    meta +
    sys +
    v1 +
    a1 +
    mxe_partition(0x03, 0L) +
    v2 +
    mxe_klv(
      b"\x06\x0E\x2B\x34\x02\x53\x01\x01\x0D\x01\x02\x01\x01\x10\x01\x00",
      Bytes::makei(10, fn(_) { 0x00 }),
    )
  let layout = mxf_layout_default()
  mxe_scan(file, layout)
  assert_true(layout.essence_complete)
  assert_eq(layout.essence.length(), 2)
  // 视频轨 0x0500：两个元素（64 + 100 字节）、首元素头 64 字节且是 MPEG 序列头；音频轨 0x0300：一个元素 8 字节
  assert_eq(mxe_count(layout, b"\x15\x01\x05\x00"), (2L, 164L, 64))
  assert_eq(mxe_count(layout, b"\x15\x01\x03\x00"), (1L, 8L, 8))
  let ev = mxf_essence_of(layout, Some(b"\x15\x01\x05\x00")).unwrap()
  let head = ev.first.unwrap()
  assert_true(head[2] == 0x01 && head[3] == 0xB3)
  assert_eq(mxe_count(layout, b"\x00\x00\x00\x01"), (-1L, -1L, -1))
  assert_eq(layout.capped, false)
  assert_eq(layout.truncated, false)
}

///|
async test "mxf_essence：首元素载荷超 512 只留 512；累计按 KLV 载荷（不含头）；多元素同轨累加" {
  let big = mxe_gc(0x0500, Bytes::makei(1000, fn(_) { 0x44 }))
  let file = mxe_partition(0x02, 0L) + big
  let layout = mxf_layout_default()
  mxe_scan(file, layout)
  assert_true(layout.essence_complete)
  assert_eq(mxe_count(layout, b"\x15\x01\x05\x00"), (1L, 1000L, 512))
  // 两个大元素同轨：元素数 2、载荷 2000、首元素头仍只留 512
  let two = mxe_partition(0x02, 0L) + big + big
  let l2 = mxf_layout_default()
  mxe_scan(two, l2)
  assert_true(l2.essence_complete)
  assert_eq(mxe_count(l2, b"\x15\x01\x05\x00"), (2L, 2000L, 512))
}

///|
async test "mxf_essence：截断 / BER 非法 / 分区 HeaderByteCount 越界 / GC 声明越过文件尾 → 不完整，轨级事实全 None" {
  let good = mxe_partition(0x02, 0L) +
    mxe_gc(0x0500, Bytes::makei(64, fn(_) { 0x11 }))
  // 1) 文件尾截掉 1 字节（GC 值不完整）
  let l1 = mxf_layout_default()
  mxe_scan(good[0:good.length() - 1].to_owned(), l1)
  assert_eq(l1.essence_complete, false)
  assert_eq(l1.essence_stop, "overrun")
  assert_true(mxf_essence_bitrate(l1, Some(b"\x15\x01\x05\x00"), None) is None)
  assert_true(
    mxf_essence_sampling(l1, Some(b"\x15\x01\x05\x00"), 25L, 1L) is None,
  )
  // 2) 分区 HeaderByteCount 超过文件剩余
  let l2 = mxf_layout_default()
  mxe_scan(mxe_partition(0x02, 100000L) + good, l2)
  assert_eq(l2.essence_complete, false)
  assert_eq(l2.essence_stop, "partition_window_overrun")
  // 3) 坏 BER（长度字段首字节 0x80 = 不定长 → 非法）
  let l3 = mxf_layout_default()
  mxe_scan(
    good +
    b"\x06\x0E\x2B\x34\x01\x02\x01\x01\x0D\x01\x03\x01\x15\x01\x05\x00\x80\x00\x00\x00\x00",
    l3,
  )
  assert_eq(l3.essence_complete, false)
  assert_eq(l3.essence_stop, "bad_ber")
  // 停因只记在走查上，不碰材料包可信度用的截断 / 坏 BER 诊断
  assert_eq((l3.truncated, l3.bad_ber, l3.capped), (false, 0, false))
  // 4) 头短读：剩余不足 17 字节
  let l4 = mxf_layout_default()
  mxe_scan(good + Bytes::makei(10, fn(_) { 0x00 }), l4)
  assert_eq(l4.essence_complete, false)
  assert_eq(l4.essence_stop, "short_tail")
}

///|
test "mxf_essence 派生：码率 = 载荷 × 8 ÷ 时长（iso_bitrate_of 口径）；PCM 采样数只在整除时给；MPEG 档位来自首元素序列头" {
  let layout = mxf_layout_default()
  layout.essence_complete = true
  layout.essence.push({
    track_number: b"\x16\x01\x03\x00",
    units: 50L,
    bytes: 384000L,
    first: None,
    gop: Mpeg2GopScan::new(),
  })
  let d = Duration::make(units=50, timescale=25).unwrap()
  assert_eq(
    mxf_essence_bitrate(layout, Some(b"\x16\x01\x03\x00"), Some(d)),
    Some(1536000L),
  )
  assert_eq(mxf_essence_bitrate(layout, Some(b"\x16\x01\x03\x00"), None), None)
  assert_eq(mxf_essence_bitrate(layout, None, Some(d)), None)
  assert_eq(
    mxf_essence_bitrate(layout, Some(b"\x00\x00\x00\x01"), Some(d)),
    None,
  )
  // PCM：48 kHz 立体声 16 位 → 每采样 4 字节 → 96000；非整除（字节 + 1）→ None；位深非 8 的倍数 → None
  assert_eq(
    mxf_essence_pcm_samples(
      layout,
      Some(b"\x16\x01\x03\x00"),
      Some(2),
      Some(16),
    ),
    Some(96000L),
  )
  layout.essence[0].bytes = 384001L
  assert_true(
    mxf_essence_pcm_samples(
      layout,
      Some(b"\x16\x01\x03\x00"),
      Some(2),
      Some(16),
    )
    is None,
  )
  assert_true(
    mxf_essence_pcm_samples(
      layout,
      Some(b"\x16\x01\x03\x00"),
      Some(2),
      Some(12),
    )
    is None,
  )
  // 不完整 → 全 None
  layout.essence_complete = false
  assert_true(
    mxf_essence_bitrate(layout, Some(b"\x16\x01\x03\x00"), Some(d)) is None,
  )
  assert_true(
    mxf_essence_sampling(layout, Some(b"\x16\x01\x03\x00"), 25L, 1L) is None,
  )
  assert_true(
    mxf_essence_mpeg_grade(layout, Some(b"\x16\x01\x03\x00")).0 is None,
  )
  // 采样计时：元素数 = 帧数、间隔 = 1/25
  layout.essence_complete = true
  let s = mxf_essence_sampling(layout, Some(b"\x16\x01\x03\x00"), 25L, 1L).unwrap()
  assert_eq(s.samples, Some(50L))
  assert_eq(s.constant_interval, Some(true))
  assert_eq(
    s.last_interval,
    Some(Duration::make(units=1, timescale=25).unwrap()),
  )
  assert_true(
    mxf_essence_sampling(layout, Some(b"\x16\x01\x03\x00"), 0L, 1L) is None,
  )
  // 轨号解析：全 0 / 非 4 字节 → None
  assert_true(mxf_opt_track_number(Some(b"\x00\x00\x00\x00")) is None)
  assert_true(mxf_opt_track_number(Some(b"\x15\x01\x05")) is None)
  assert_eq(
    mxf_opt_track_number(Some(b"\x15\x01\x05\x00")),
    Some(b"\x15\x01\x05\x00"),
  )
  // 键判定
  assert_true(
    mxf_is_partition_key(
      b"\x06\x0E\x2B\x34\x02\x05\x01\x01\x0D\x01\x02\x01\x01\x04\x04\x00",
    ),
  )
  assert_false(
    mxf_is_partition_key(
      b"\x06\x0E\x2B\x34\x02\x05\x01\x01\x0D\x01\x02\x01\x01\x05\x04\x00",
    ),
  )
  assert_true(
    mxf_is_gc_key(
      b"\x06\x0E\x2B\x34\x01\x02\x01\x01\x0D\x01\x03\x01\x15\x01\x05\x00",
    ),
  )
  assert_false(
    mxf_is_gc_key(
      b"\x06\x0E\x2B\x34\x01\x01\x01\x02\x03\x01\x02\x10\x01\x00\x00\x00",
    ),
  )
}

///|
test "mxf_essence MPEG 档位：首元素 64 字节 MPEG-2 序列头 + 扩展（profile_and_level 0x48）→ Main / Main；非 MPEG 载荷 → None" {
  // 语料样本首个 GC 元素的 64 字节载荷：序列头（320×240）+ 序列扩展（0x48 = Main@Main）+ GOP / 图像头
  let seq = b"\x00\x00\x01\xb3\x14\x00\xf0\x23\xff\xff\xe1\x18\x00\x00\x01\xb5\x14\x8a\x00\x01\x00\x00\x00\x00\x01\xb8\x00\x08\x00\x40\x00\x00\x01\x00\x00\x0f\xff\xf8\x00\x00\x01\xb5\x8f\xff\xf3\x41\x80\x00\x00\x01\x01\x23\xf9\xc2\x30\x06\x84\x20\x18\x06\x13\x40\xaa\x86"
  assert_eq(seq.length(), 64)
  let layout = mxf_layout_default()
  layout.essence_complete = true
  layout.essence.push({
    track_number: b"\x15\x01\x05\x00",
    units: 1L,
    bytes: 64L,
    first: Some(seq),
    gop: Mpeg2GopScan::new(),
  })
  let (profile, level) = mxf_essence_mpeg_grade(
    layout,
    Some(b"\x15\x01\x05\x00"),
  )
  assert_eq((profile, level), (Some("Main"), Some("Main")))
  // 首元素不足 64 字节 / 不是 MPEG 序列头 → None
  layout.essence[0].first = Some(
    b"\x00\x00\x01\xb3\x14\x00\xf0\x23" + Bytes::makei(56, fn(_) { 0x00 }),
  )
  assert_eq(mxf_essence_mpeg_grade(layout, Some(b"\x15\x01\x05\x00")).0, None)
  layout.essence[0].first = Some(Bytes::makei(20, fn(_) { 0x00 }))
  assert_eq(mxf_essence_mpeg_grade(layout, Some(b"\x15\x01\x05\x00")).1, None)
}

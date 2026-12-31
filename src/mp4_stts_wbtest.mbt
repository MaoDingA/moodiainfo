///|
// stts 常见增量的白盒测试（同步）：iso_stts_scan（mp4_timing1 起多回两项：不同 delta 个数 / 末条目 delta；本文件只核前三项）的
// 字段偏移、加权 / 合并 / 并列、坏表分类、条目与内存上限。stts 体：ver/flags 4 字节 + entry_count 4 字节 + 条目 (count, delta) × 8。

///|
/// 老的三元组视图（常见增量, 采样总数, 状态）：下面的断言原样不动，只换入口
fn stw_common(
  data : Bytes,
  bs : Int32,
  be : Int32,
  truncated~ : Bool,
) -> (Int32, Int64, Int32) {
  let (delta, sum, status, _, _) = iso_stts_scan(data, bs, be, truncated~)
  (delta, sum, status)
}

///|
fn stw_u32(n : Int64) -> Bytes {
  Bytes::from_array([
    ((n >> 24) & 0xFFL).to_int().to_byte(),
    ((n >> 16) & 0xFFL).to_int().to_byte(),
    ((n >> 8) & 0xFFL).to_int().to_byte(),
    (n & 0xFFL).to_int().to_byte(),
  ])
}

///|
fn stw_body(
  ver : Int64,
  flags : Int64,
  entries : Array[(Int64, Int64)],
) -> Bytes {
  let mut b = Bytes::from_array([
      (ver & 0xFFL).to_int().to_byte(),
      ((flags >> 16) & 0xFFL).to_int().to_byte(),
      ((flags >> 8) & 0xFFL).to_int().to_byte(),
      (flags & 0xFFL).to_int().to_byte(),
    ]) +
    stw_u32(entries.length().to_int64())
  for e in entries {
    b = b + stw_u32(e.0) + stw_u32(e.1)
  }
  b
}

///|
fn stw_delta(body : Bytes) -> (Int32, Int64, Int32) {
  stw_common(body, 0, body.length(), truncated=false)
}

///|
test "iso_stts_common_delta：偏移与加权——[(1,3000),(240,1001)] → 1001/241；非相邻合并 [(1,999),(14,200),(8,100),(8,100)] → 100/31；并列取较小；count 0 的条目跳过" {
  assert_eq(
    stw_delta(stw_body(0, 0, [(1, 3000), (240, 1001)])),
    (1001, 241L, 0),
  )
  assert_eq(
    stw_delta(stw_body(0, 0, [(1, 999), (14, 200), (8, 100), (8, 100)])),
    (100, 31L, 0),
  )
  assert_eq(stw_delta(stw_body(0, 0, [(10, 200), (10, 100)])), (100, 20L, 0))
  // 条目顺序无关（合并按值不按位置）
  assert_eq(
    stw_delta(stw_body(0, 0, [(8, 100), (14, 200), (8, 100), (1, 999)])),
    (100, 31L, 0),
  )
  // count 0 的条目不计入总数
  assert_eq(stw_delta(stw_body(0, 0, [(0, 7), (5, 100)])), (100, 5L, 0))
}

///|
test "iso_stts_common_delta：坏表——体不足 8、版本 1、标志非 0、条目数与体长不符（多报 / 少报）、count 高位、delta 高位、count>0 而 delta 0 → (0, -1, 1)；空表 → (0, 0, 2)；全 0 条目 → (0, 0, 2)" {
  assert_eq(stw_common(stw_u32(0), 0, 4, truncated=false), (0, -1L, 1))
  assert_eq(stw_delta(stw_body(1, 0, [(1, 100)])), (0, -1L, 1))
  assert_eq(stw_delta(stw_body(0, 1, [(1, 100)])), (0, -1L, 1))
  // 声明 3 条只给 2 条
  assert_eq(
    stw_delta(
      stw_u32(0) +
      stw_u32(3) +
      stw_u32(10) +
      stw_u32(100) +
      stw_u32(5) +
      stw_u32(200),
    ),
    (0, -1L, 1),
  )
  // 声明 1 条却多出 8 字节（下一盒的字节）→ 条目数与体长不符（多报）
  assert_eq(
    stw_delta(
      stw_u32(0) +
      stw_u32(1) +
      stw_u32(10) +
      stw_u32(100) +
      stw_u32(0) +
      stw_u32(0),
    ),
    (0, -1L, 1),
  )
  assert_eq(stw_delta(stw_body(0, 0, [(0x80000001L, 100)])), (0, -1L, 1))
  assert_eq(stw_delta(stw_body(0, 0, [(10, 0x80000001L)])), (0, -1L, 1))
  assert_eq(stw_delta(stw_body(0, 0, [(10, 0)])), (0, -1L, 1))
  assert_eq(stw_delta(stw_body(0, 0, [])), (0, 0L, 2))
  assert_eq(stw_delta(stw_body(0, 0, [(0, 100), (0, 200)])), (0, 0L, 2))
}

///|
test "iso_stts_common_delta：上限——不同 delta 超过 iso_stts_max_distinct（4096）→ 坏；恰好 4096 → 好；条目数超过 iso_stts_max_entries → 坏" {
  // 恰好 4096 个不同 delta，各 1 个采样：众数并列取较小 → 1
  let max : Array[(Int64, Int64)] = []
  let mut i = 1L
  while i <= iso_stts_max_distinct.to_int64() {
    max.push((1L, i))
    i = i + 1
  }
  assert_eq(stw_delta(stw_body(0, 0, max)), (1, 4096L, 0))
  // 4097 个 → 坏
  let over : Array[(Int64, Int64)] = []
  let mut j = 1L
  while j <= iso_stts_max_distinct.to_int64() + 1L {
    over.push((1L, j))
    j = j + 1
  }
  assert_eq(stw_delta(stw_body(0, 0, over)), (0, -1L, 1))
  // 条目数超上限：声明 count = iso_stts_max_entries + 1（体不够也是坏，先于条目检查）
  let head = stw_u32(0) + stw_u32(iso_stts_max_entries + 1L)
  assert_eq(stw_common(head, 0, head.length(), truncated=false), (0, -1L, 1))
  // 大量相同 delta 的条目（不占内存）：100000 条 × (1, 100) → 100/100000
  let many : Array[(Int64, Int64)] = []
  let mut k = 0L
  while k < 100000L {
    many.push((1L, 100L))
    k = k + 1
  }
  assert_eq(stw_delta(stw_body(0, 0, many)), (100, 100000L, 0))
  // be 限在盒体内：be − bs < 需要的体长 → 坏（越界字节不当条目）
  let body = stw_body(0, 0, [(10, 100), (10, 200)])
  assert_eq(
    stw_common(body, 0, body.length() - 1, truncated=false),
    (0, -1L, 1),
  )
  assert_eq(stw_common(body, 0, body.length(), truncated=false), (100, 20L, 0))
  // 声明结尾越过实际盒尾（父 / 窗口裁过）→ 坏，哪怕条目恰好填满
  assert_eq(stw_common(body, 0, body.length(), truncated=true), (0, -1L, 1))
}

///|
test "iso_stts_common_delta（#25）：空表先查长度——count 0 且体恰 8 → 空表；count 0 带 8 字节多余内容 → 坏；count 0 带 1 字节 → 坏；并列较小者在后也取较小；Map 记账与条目顺序无关" {
  assert_eq(stw_delta(stw_u32(0) + stw_u32(0)), (0, 0L, 2))
  assert_eq(
    stw_delta(stw_u32(0) + stw_u32(0) + stw_u32(5) + stw_u32(100)),
    (0, -1L, 1),
  )
  assert_eq(stw_delta(stw_u32(0) + stw_u32(0) + b"\x00"), (0, -1L, 1))
  assert_eq(stw_delta(stw_body(0, 0, [(10, 200), (10, 100)])), (100, 20L, 0))
  assert_eq(stw_delta(stw_body(0, 0, [(10, 100), (10, 200)])), (100, 20L, 0))
  // 大量不同值乱序插入再合并：[(1,50),(1,3),(1,50),(1,7),(1,3)] → 50 与 3 并列取 3
  assert_eq(
    stw_delta(stw_body(0, 0, [(1, 50), (1, 3), (1, 50), (1, 7), (1, 3)])),
    (3, 5L, 0),
  )
}

///|
test "iso_box_header / iso_box_declared_over / iso_stts_same_bytes：size 普通 / 1（largesize）/ 0（到窗口尾）；largesize 0x7FFFFFFFFFFFFFFF、高位置位、头不足 16、声明小于头；同长同内容 true、任一字节不同 false、超上限 false、不复制" {
  let body = stw_body(0, 0, [(1, 100)])
  let normal = stw_u32(body.length().to_int64() + 8L) + b"stts" + body
  assert_eq(
    iso_box_header(normal, 0, length=1000L),
    Some((8L, normal.length().to_int64())),
  )
  assert_eq(
    iso_box_declared_over(normal, 0, length=1000L, actual_end=normal.length()),
    false,
  )
  assert_eq(
    iso_box_declared_over(
      normal,
      0,
      length=1000L,
      actual_end=normal.length() - 1,
    ),
    true,
  )
  // largesize：size 字段 1，64 位长度 = 16 + 体
  let large = stw_u32(1) +
    b"stts" +
    Bytes::from_array([0, 0, 0, 0, 0, 0, 0, (body.length() + 16).to_byte()]) +
    body
  assert_eq(
    iso_box_header(large, 0, length=1000L),
    Some((16L, large.length().to_int64())),
  )
  assert_eq(
    iso_box_declared_over(large, 0, length=1000L, actual_end=large.length()),
    false,
  )
  assert_eq(
    iso_box_declared_over(large, 0, length=1000L, actual_end=large.length() - 1),
    true,
  )
  // size 0 → 声明到窗口尾：实际尾就是窗口尾 → 不越过；被父尾裁了 → 越过
  let zero = stw_u32(0) + b"stts" + body
  assert_eq(iso_box_header(zero, 0, length=1000L), Some((8L, 1000L)))
  assert_eq(
    iso_box_declared_over(zero, 0, length=1000L, actual_end=1000),
    false,
  )
  assert_eq(iso_box_declared_over(zero, 0, length=1000L, actual_end=500), true)
  // largesize = 0x7FFFFFFFFFFFFFFF：hi = 0x7FFFFFFF、lo = 0xFFFFFFFF → 声明 2^63 − 1 不回绕，按越过处理
  let maxsz = stw_u32(1) +
    b"stts" +
    Bytes::from_array([0x7F, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF]) +
    body
  assert_eq(
    iso_box_header(maxsz, 0, length=1000L),
    Some((16L, 9223372036854775807L)),
  )
  assert_eq(
    iso_box_declared_over(maxsz, 0, length=1000L, actual_end=1000),
    true,
  )
  // 高位置位（hi ≥ 2^31）→ 头不认 → 越过（调用方按坏表）
  let hi_bit = stw_u32(1) +
    b"stts" +
    Bytes::from_array([0x80, 0, 0, 0, 0, 0, 0, 0]) +
    body
  assert_eq(iso_box_header(hi_bit, 0, length=1000L), None)
  assert_eq(
    iso_box_declared_over(hi_bit, 0, length=1000L, actual_end=1000),
    true,
  )
  // 头不足 16（窗口只剩 12 字节）→ None → 越过
  assert_eq(iso_box_header(large, 0, length=12L), None)
  assert_eq(iso_box_declared_over(large, 0, length=12L, actual_end=12), true)
  // 声明小于头（size 字段 4）→ None → 越过；恰好等于头（8）→ 不越过
  let tiny = stw_u32(4) + b"stts" + body
  assert_eq(iso_box_header(tiny, 0, length=1000L), None)
  assert_eq(iso_box_declared_over(tiny, 0, length=1000L, actual_end=1000), true)
  let hdr_only = stw_u32(8) + b"stts"
  assert_eq(
    iso_box_declared_over(hdr_only, 0, length=1000L, actual_end=8),
    false,
  )
  // iso_box_span 与 header 同一套解读：声明越过窗口裁到窗口尾
  assert_eq(iso_box_span(normal, 0, length=20L), Some((8L, 20L)))
  assert_eq(iso_box_span(maxsz, 0, length=1000L), Some((16L, 1000L)))
  assert_eq(iso_box_span(hi_bit, 0, length=1000L), None)
  // 同字节比较
  let twice = body + body
  assert_eq(
    iso_stts_same_bytes(twice, 0, body.length(), body.length().to_int64()),
    true,
  )
  let differ = body + body[:body.length() - 1].to_owned() + b"\x01"
  assert_eq(
    iso_stts_same_bytes(differ, 0, body.length(), body.length().to_int64()),
    false,
  )
  assert_eq(iso_stts_same_bytes(twice, 0, 0, iso_stts_compare_cap + 1L), false)
  assert_eq(iso_stts_same_bytes(twice, -1, 0, 1L), false)
}

///|
/// 两张变长 stsz 同计数首项不同（白盒）：门控 first_sample_size 作废 → tmcd_gates_ok 为假；两张相同 → 真。
/// 文件与黑盒同形：ftyp / largesize 空 free / mdat（载荷 90000 @40）/ 既有 tmcd moov（co64 → 40）
test "iso_parse_stbl：两张变长 stsz 同计数首项不同 → first_sample_size 作废、tmcd 门控假；相同 → 门控真" {
  let mdia = fn(szs : Bytes) -> Bytes {
    let stsd = b"\x00\x00\x00\x31stsd" +
      b"\x00\x00\x00\x00" +
      b"\x00\x00\x00\x01" +
      wb_tmcd_entry
    let co64 = b"\x00\x00\x00\x18co64" +
      b"\x00\x00\x00\x00" +
      b"\x00\x00\x00\x01" +
      b"\x00\x00\x00\x00\x00\x00\x00\x28"
    let stsc = b"\x00\x00\x00\x1Cstsc" +
      b"\x00\x00\x00\x00" +
      b"\x00\x00\x00\x01" +
      b"\x00\x00\x00\x01" +
      b"\x00\x00\x00\x01" +
      b"\x00\x00\x00\x01"
    let stbl = b"\x00\x00\x00\x00stbl" + stsd + szs + co64 + stsc
    // 盒长 = 整个盒（头 8 + 体）：首版先后写成减 4 / 减 8，stbl / minf 短了几字节，末尾的 stsz / stsc 被判越界——inspect 抓出
    let stbl_len = stbl.length()
    let stbl_fixed = Bytes::from_array([
        (stbl_len >> 24).to_byte(),
        ((stbl_len >> 16) & 0xFF).to_byte(),
        ((stbl_len >> 8) & 0xFF).to_byte(),
        (stbl_len & 0xFF).to_byte(),
      ]) +
      stbl[4:].to_owned()
    let hdlr = b"\x00\x00\x00\x14hdlr" +
      b"\x00\x00\x00\x00" +
      b"\x00\x00\x00\x00" +
      b"tmcd"
    let minf = b"\x00\x00\x00\x00minf" + stbl_fixed
    let minf_len = minf.length()
    let minf_fixed = Bytes::from_array([
        (minf_len >> 24).to_byte(),
        ((minf_len >> 16) & 0xFF).to_byte(),
        ((minf_len >> 8) & 0xFF).to_byte(),
        (minf_len & 0xFF).to_byte(),
      ]) +
      minf[4:].to_owned()
    let m = hdlr + minf_fixed
    let mdia_len = m.length() + 8
    Bytes::from_array([
      (mdia_len >> 24).to_byte(),
      ((mdia_len >> 16) & 0xFF).to_byte(),
      ((mdia_len >> 8) & 0xFF).to_byte(),
      (mdia_len & 0xFF).to_byte(),
    ]) +
    b"mdia" +
    m
  }
  let vsz = fn(first : Int32) -> Bytes {
    // 变长 stsz：盒长 24 = 头 8 + ver/flags 4 + uniform 0 + count 1 + 表项 4（首版把盒长写成 0x14 = 20，被实现正确判成变长表不完整）
    b"\x00\x00\x00\x18stsz" +
    b"\x00\x00\x00\x00" +
    b"\x00\x00\x00\x00" +
    b"\x00\x00\x00\x01" +
    Bytes::from_array([0, 0, 0, first.to_byte()])
  }
  let two_diff = mdia(vsz(4) + vsz(8))
  let info1 = iso_parse_mdia(two_diff, 8, two_diff.length())
  assert_eq(info1.first_sample_size, 0)
  assert_eq(info1.stsz_bad, true)
  assert_eq(info1.tmcd_gates_ok, false)
  let same = mdia(vsz(4) + vsz(4))
  let info2 = iso_parse_mdia(same, 8, same.length())
  assert_eq(info2.stsz_uniform, 0L)
  assert_eq(info2.stsz_count, 1L)
  assert_eq(info2.stsz_min, 1L)
  assert_eq(info2.stsz_max, 1L)
  assert_eq(info2.stsz_bad, false)
  assert_eq(info2.frame_count, 1)
  assert_eq(info2.tmcd_seen, true)
  assert_eq(info2.tmcd_desc, 1)
  assert_eq(info2.stsc_desc, 1)
  assert_eq(info2.stsc_broken, false)
  assert_eq(info2.chunk0, 40L)
  assert_eq(info2.chunk0_co64, 40L)
  assert_eq(info2.handler, "tmcd")
  assert_eq(info2.first_sample_size, 4)
  assert_eq(info2.stsz_bad, false)
  assert_eq(info2.tmcd_gates_ok, true)
  let one = mdia(vsz(4))
  let info3 = iso_parse_mdia(one, 8, one.length())
  assert_eq(info3.first_sample_size, 4)
  assert_eq(info3.tmcd_gates_ok, true)
  // 同步整文件路径（iso_parse）：黑盒同形的小文件（ftyp / largesize 空 free / mdat 载荷 90000 @40 / tmcd moov）→ 90000
  let ftyp16 = b"\x00\x00\x00\x10ftypisom" + b"\x00\x00\x00\x00"
  let free16 = b"\x00\x00\x00\x01free" + b"\x00\x00\x00\x00\x00\x00\x00\x10"
  let mdat12 = b"\x00\x00\x00\x0Cmdat" + b"\x00\x01\x5F\x90"
  let (_, t_small) = iso_parse(
    wb_tmcd_file(ftyp16 + free16 + mdat12, b"", b"\x00\x00\x00\x28"),
  )
  assert_eq(wb_tc_start(t_small), Some(90000))
  // 不带 ftyp / free 的既有白盒布局同样 90000
  let (_, t_small2) = iso_parse(wb_tmcd_file(mdat12, b"", b"\x00\x00\x00\x08"))
  assert_eq(wb_tc_start(t_small2), Some(90000))
}

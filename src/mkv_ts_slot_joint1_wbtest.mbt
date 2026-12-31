///|
// mkv_ts_slot_joint1 · 白盒（补核 ④）：核 mkv_parse_tags 的真实 tag_elems 计数与 tags_truncated；体尾 1 字节。
// 直接喂 Tags 体（Tag = Targets + BPS SimpleTag；Void = [EC 80] 2 字节）。
// 计数口径（实测）：mkv_parse_tags 对 Tags 体每个**直接子元素** tag_elems+1（R 的 mkv_track_bps_from_tag 不消耗）→ 一个 Tag 算 1。
// 2c 澄清：N = void_n + 2（两个 Tag）；65536 已含第二 Tag → 恰满可见；65537 才扫不到。

///|
fn tj_voids(n : Int32) -> Bytes {
  Bytes::makei(n * 2, fn(i) { if i % 2 == 0 { b'\xEC' } else { b'\x80' } })
}

///|
fn tj_bps_tag(uid : Int64, bps : Bytes) -> Bytes {
  tw_el(
    0x7373,
    tw_el(0x63C0, tw_tuid(uid)) +
    tw_el(0x67C8, tw_el(0x45A3, b"BPS") + tw_el(0x4487, bps)),
  )
}

///|
test "wb 4a：mkv_parse_tags 真实计数——BPS Tag（算 1）+ N Void → tag_elems = 1 + N；恰满 65536 不截断；65537 → 截断" {
  let uid = 11L
  // N = 65534：总 65535 < 65536 → 不截断
  let body_ok = tj_bps_tag(uid, b"1000") + tj_voids(65534)
  let p_ok = mkv_plan_new(200000L)
  mkv_parse_tags(body_ok, 0, body_ok.length(), 0L, p_ok)
  assert_eq(p_ok.tag_elems, 65535, msg=p_ok.tag_elems.to_string())
  assert_false(p_ok.tags_truncated, msg="65535 不应截断")
  assert_eq(p_ok.track_bps.length(), 1)
  assert_eq(p_ok.track_bps[0].1, 1000L)
  // N = 65535：总 65536 恰满 → 循环在 tag_elems == 65536 时停、pos == end → 不截断
  let body_full = tj_bps_tag(uid, b"1000") + tj_voids(65535)
  let p_full = mkv_plan_new(200000L)
  mkv_parse_tags(body_full, 0, body_full.length(), 0L, p_full)
  assert_eq(p_full.tag_elems, 65536, msg=p_full.tag_elems.to_string())
  assert_false(p_full.tags_truncated, msg="恰满 65536 不应截断")
  // N = 65536：总 65537 → 第 65537 个 Void 未扫 → 截断
  let body_over = tj_bps_tag(uid, b"1000") + tj_voids(65536)
  let p_over = mkv_plan_new(200000L)
  mkv_parse_tags(body_over, 0, body_over.length(), 0L, p_over)
  assert_eq(p_over.tag_elems, 65536, msg=p_over.tag_elems.to_string())
  assert_true(p_over.tags_truncated, msg="65537 应截断")
  // 两个 Tag（2c 口径 N = void_n + 2）：void_n = 65534 → 65536 恰满，第二个 Tag 可见
  let body_two = tj_bps_tag(uid, b"1000") +
    tj_voids(65534) +
    tj_bps_tag(uid, b"2000")
  let p_two = mkv_plan_new(200000L)
  mkv_parse_tags(body_two, 0, body_two.length(), 0L, p_two)
  assert_eq(p_two.tag_elems, 65536, msg=p_two.tag_elems.to_string())
  assert_false(p_two.tags_truncated, msg="两 Tag 65536 恰满不应截断")
  assert_eq(p_two.track_bps.length(), 2, msg="第二个 Tag 应可见")
  // void_n = 65535 → 65537，第二个 Tag 未扫 → 截断 + 只有 1 条声明
  let body_two_over = tj_bps_tag(uid, b"1000") +
    tj_voids(65535) +
    tj_bps_tag(uid, b"2000")
  let p_two_over = mkv_plan_new(200000L)
  mkv_parse_tags(body_two_over, 0, body_two_over.length(), 0L, p_two_over)
  assert_eq(p_two_over.tag_elems, 65536, msg=p_two_over.tag_elems.to_string())
  assert_true(p_two_over.tags_truncated, msg="两 Tag 65537 应截断")
  assert_eq(
    p_two_over.track_bps.length(),
    1,
    msg="第二个 Tag 不应被扫到",
  )
  // BPS 在 Void 之后（第 65537 个位置）→ 未扫 → 无声明 + 截断
  let body_late = tj_voids(65536) + tj_bps_tag(uid, b"1000")
  let p_late = mkv_plan_new(200000L)
  mkv_parse_tags(body_late, 0, body_late.length(), 0L, p_late)
  assert_eq(p_late.track_bps.length(), 0, msg="晚 BPS 不应被扫到")
  assert_true(p_late.tags_truncated)
}

///|
test "wb 4b：体尾 1 字节残片（Tags 体末多 1 字节）→ tags_truncated；无残片 → 不截断；残片不计数" {
  let uid = 11L
  let body = tj_bps_tag(uid, b"1000")
  let p_ok = mkv_plan_new(1024L)
  mkv_parse_tags(body, 0, body.length(), 0L, p_ok)
  assert_false(p_ok.tags_truncated, msg="无残片不应截断")
  assert_eq(p_ok.tag_elems, 1)
  // 体尾加 1 字节 0x00（凑不成元素头）
  let body_tail = body + b"\x00"
  let p_tail = mkv_plan_new(1024L)
  mkv_parse_tags(body_tail, 0, body_tail.length(), 0L, p_tail)
  assert_true(p_tail.tags_truncated, msg="尾 1 字节应截断")
  assert_eq(p_tail.tag_elems, 1, msg="残片不计数")
  assert_eq(p_tail.track_bps.length(), 1, msg="BPS 本身已完整扫到")
  assert_eq(p_tail.track_bps[0].1, 1000L)
}

///|
// mkv_chapter_short2 专项补测·白盒（裁定 A 落地后；同包，复用 cs_* / mkf_* / cu_* 助手）。
// 读窗上限前后 1 字节、外段引用起点在窗外、预算截停与 uid_seen 的关系。黑盒件见 mkv_chapter_short2_test。

///|
/// 本段 ChapterSegmentUID：16 字节全 0。
fn cs2_local_uid_w() -> Bytes {
  mkf_el(0x6E67, Bytes::make(16, b'\x00'))
}

///|
test "读窗 ±1（本地章，无引用）：章终点 = cap → B 在窗内登记 [A,B]；章终点 = cap + 1 → B 声明体未收齐且无 UID → 只剩 A（无标题登记也不算）" {
  let b = cs_atom(1000000L, "B")
  let body_in = cs_window_body(b, delta=-b.length().to_int64())
  assert_eq(cs_titles(cs_parse_windowed(body_in)), ["A", "B"])
  let body_out = cs_window_body(b, delta=-b.length().to_int64() + 1L)
  let r = cs_parse_windowed(body_out)
  assert_eq((cs_titles(r), r.chapters.length()), (["A"], 1))
}

///|
test "读窗 +1（外段引用）：引用起点 = cap + 1（整个引用在窗外）→ B 声明体未收齐 → 只剩 A；引用起点 = cap − 1 / cap 由 mkv_chapter_short_wbtest 覆盖" {
  let b = cs_atom(1000000L, "B", tail=cs_ext)
  let before_ref = b.length().to_int64() - cs_ext.length().to_int64()
  let body = cs_window_body(b, delta=-before_ref + 1L)
  let r = cs_parse_windowed(body)
  assert_eq((cs_titles(r), r.chapters.length()), (["A"], 1))
}

///|
test "预算截停：本段 UID 已完整读到、预算在 Display 之前用完 → 仍按既有 external 不登记（uid_seen 不越过预算判定）；预算恰够走完 → 登记" {
  assert_eq(mkv_max_chapter_elems, 65536)
  let a = cu_atom(0L, "A")
  // B：TimeStart、本段 UID、Display（UID 是第 2 个子元素）
  let b = mkf_el(
    0xB6,
    mkf_el(0x91, mkf_uint(1000000L)) + cs2_local_uid_w() + mkf_display("B"),
  )
  let data = cu_file(a + b)
  // 元素计数：A = 原子 1 + 子元素两遍 2×2；B = 原子 1 + 子元素两遍 2×3 → 恰够走完 = 5 + 7 = 12
  let enough = cu_drive_budget(data, pre=12)
  assert_eq(cu_titles(enough), ["A", "B"])
  // 预算在 UID 之后、Display 之前用完：A 5 + B 原子 1 + TimeStart 1 + UID 1 = 8 → 第一遍循环停在 Display 前，体没走完
  let stopped = cu_drive_budget(data, pre=8)
  assert_eq((cu_titles(stopped), stopped.chapters.length()), (["A"], 1))
}

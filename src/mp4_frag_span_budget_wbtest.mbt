///|
// mp4_frag_span_budget_wbtest.mbt — frag_duration4 第④项：预算耗尽下的跨度留空（白盒，直接走 probe_walk + iso_frag_presentation_span）。
// 只在本实现（有 iso_frag_presentation_span）编译；AU 验证副本不含本文件。分包布局的 JSON 对照放在 mp4_frag_span_io_wbtest.mbt（两版可跑）。

///|
/// 预算耗尽：预算取「干净走完实际供出字节」的一半（mdat 体不读，所以不能按文件字节算）→ 顶层走不到确切 EOF → 跨度留空；供出字节 ≤ 预算
async test "fd4 预算耗尽 · budget=干净供出字节÷2 → 留空、served ≤ budget、top_exact_eof 假" {
  let f = fd4_target()
  let size = f.length().to_int64()
  let full = fd4_reader(f)
  let layout0 = iso_layout_default()
  probe_walk(full, size, layout0, { left: 67108864L, })
  let budget = full.served / 2L
  let r = fd4_reader(f)
  let layout = iso_layout_default()
  probe_walk(r, size, layout, { left: budget, })
  let span = iso_frag_presentation_span(layout)
  println(
    "FD4 full_served=\{full.served} budget=\{budget} served=\{r.served} reads=\{r.reads} scan=\{layout.top_scan_complete} exact=\{layout.top_exact_eof} frags=\{layout.frags.length()} span_none=\{span is None}",
  )
  assert_true(budget > 0L)
  assert_true(r.served <= budget)
  assert_eq(layout.top_exact_eof, false)
  assert_true(span is None)
}

///|
/// 预算恰够走完（= 干净供出字节）：跨度照给（预算本身不是门槛，走没走到确切 EOF 才是）
async test "fd4 预算恰够 · budget=干净供出字节 → 跨度照给 25898/12800" {
  let f = fd4_target()
  let size = f.length().to_int64()
  let full = fd4_reader(f)
  let layout0 = iso_layout_default()
  probe_walk(full, size, layout0, { left: 67108864L, })
  let budget = full.served
  let r = fd4_reader(f)
  let layout = iso_layout_default()
  probe_walk(r, size, layout, { left: budget, })
  let span = iso_frag_presentation_span(layout)
  println(
    "FD4 budget=full(\{budget}) served=\{r.served} reads=\{r.reads} exact=\{layout.top_exact_eof}",
  )
  assert_eq(layout.top_exact_eof, true)
  assert_eq(span.unwrap().units, 25898L)
  assert_eq(span.unwrap().timescale, 12800L)
}

///|
// mp4_moov_window_wbtest.mbt — 白盒：moov 读窗上限（probe_moov_cap = 16777216）三档体长的请求 / 实收 / 预算 / 邻盒 / EOF 与跨度退路。
// 在合法 moov 末尾加合法 free 并同步盒长，其后 moof / mdat 同移（data_offset 相对各 moof 起点，相对偏移不变）；只自制内存夹具。
// 体长 16777215 / 16777216 → 窗口读全、!moov_unread、跨度照报 2859/12800；16777217 → 只读上限 16777216、moov_unread、跨度退路留空；
// 三档都保留独立可读字段（traks 2 / trex 2 / frag_times 4）、邻盒位置与确切 EOF 不变；mw4 用公开 probe 再核一遍。
// 复用 probe_budget_wbtest（bw_file / bw_walk / bw_moov / bw_be32 / bw_str / bw_box / bw_zeros / BwReader）。

///|
/// moov 体窗口上限（与 probe.mbt 的 probe_moov_cap 同值；这里只用来锁读数，不改产品）
let mw_cap : Int64 = 16777216L

///|
/// 在 bw_file() 的合法 moov 末尾加合法 free，把 moov 体补到 body_len；其后 moof / mdat 原样后移
fn mw_file(body_len : Int64) -> Bytes raise {
  let f = bw_file()
  let ftyp_len = 20
  let moov_len = bw_moov().length()
  let moov_body = moov_len.to_int64() - 8L
  // free 盒 = 8 字节头 + 填充；要求 body_len ≥ moov_body + 8
  let pad = body_len - moov_body - 8L
  assert_true(pad >= 0L, msg="body_len 至少容得下一个 free 盒头")
  let moov_new = bw_be32((body_len + 8L).to_int()) +
    bw_str("moov") +
    f[ftyp_len + 8:ftyp_len + moov_len].to_owned() +
    bw_box("free", bw_zeros(pad.to_int()))
  assert_eq(
    moov_new.length().to_int64(),
    body_len + 8L,
    msg="新 moov 盒长同步",
  )
  f[0:ftyp_len].to_owned() + moov_new + f[ftyp_len + moov_len:].to_owned()
}

///|
/// 读记录文本：三元组 + 次数 + 实收总量
fn mw_calls(rd : BwReader) -> String {
  let mut out = "calls=" + rd.calls.length().to_string()
  let mut total = 0L
  for c in rd.calls {
    out = out +
      " " +
      c.0.to_string() +
      ":" +
      c.1.to_string() +
      ":" +
      c.2.to_string()
    total = total + c.2.to_int64()
  }
  out + " got_total=" + total.to_string()
}

///|
/// 一档的完整走查：打印读记录；返回 (layout, reader)
async fn mw_walk(body_len : Int64, tag : String) -> (IsoLayout, BwReader) {
  let f = mw_file(body_len)
  let (layout, rd) = bw_walk(f)
  println(
    "ET MW " +
    tag +
    " body_len=" +
    body_len.to_string() +
    " file_len=" +
    f.length().to_string() +
    " " +
    mw_calls(rd) +
    " | moov_unread=" +
    layout.moov_unread.to_string() +
    " exact_eof=" +
    layout.top_exact_eof.to_string() +
    " truncated=" +
    layout.top_truncated.to_string() +
    " traks=" +
    layout.traks.length().to_string() +
    " trex=" +
    layout.trex.length().to_string() +
    " frags=" +
    layout.frag_times.length().to_string() +
    " span=" +
    (match iso_frag_presentation_span(layout) {
      Some(d) => d.units.to_string() + "/" + d.timescale.to_string()
      None => "none"
    }),
  )
  (layout, rd)
}

///|
/// 三档共用：读序骨架（5 个盒头 + moov 体窗口 + 两个 moof 体）、邻盒位置随 moov 长度平移、确切 EOF、独立可读字段
fn mw_skeleton(
  layout : IsoLayout,
  rd : BwReader,
  body_len : Int64,
  window : Int64,
) -> Unit raise {
  let ftyp_len = 20L
  let m1_start = ftyp_len + 8L + body_len
  assert_eq(rd.calls.length(), 8, msg="恰 8 次读；实得 " + mw_calls(rd))
  assert_eq(rd.calls[0], (0L, 16, 16), msg="ftyp 盒头")
  assert_eq(rd.calls[1], (ftyp_len, 16, 16), msg="moov 盒头")
  assert_eq(
    rd.calls[2],
    (ftyp_len + 8L, window.to_int(), window.to_int()),
    msg="moov 体窗口 = min(体长, 上限) 且实收同请求；实得 " +
      mw_calls(rd),
  )
  assert_eq(rd.calls[3], (m1_start, 16, 16), msg="moof1 盒头随 moov 平移")
  assert_true(rd.calls[4].0 == m1_start + 8L, msg="moof1 体起点")
  assert_eq(rd.calls[4].2, rd.calls[4].1, msg="moof1 体读全")
  let m2_start = m1_start + 8L + rd.calls[4].2.to_int64()
  assert_eq(rd.calls[5], (m2_start, 16, 16), msg="moof2 盒头")
  assert_true(rd.calls[6].0 == m2_start + 8L, msg="moof2 体起点")
  assert_eq(rd.calls[6].2, rd.calls[6].1, msg="moof2 体读全")
  let md_start = m2_start + 8L + rd.calls[6].2.to_int64()
  assert_eq(rd.calls[7], (md_start, 16, 16), msg="mdat 盒头")
  assert_true(layout.top_exact_eof && !layout.top_truncated, msg="确切 EOF")
  assert_false(layout.moof_unread, msg="moof 都读全")
  assert_eq(layout.traks.length(), 2, msg="独立可读：traks 2")
  assert_eq(layout.trex.length(), 2, msg="独立可读：trex 2")
  assert_eq(layout.frag_times.length(), 4, msg="独立可读：frag_times 4")
  // 全程读量 = 5×16 + 窗口 + 两个 moof 体；预算默认 64 MiB 远够
  let total = 80L + window + rd.calls[4].2.to_int64() + rd.calls[6].2.to_int64()
  let mut got = 0L
  for c in rd.calls {
    got = got + c.2.to_int64()
  }
  assert_eq(got, total, msg="全程实收 = 各窗口之和")
  assert_true(total <= 67108864L, msg="在默认预算内")
}

///|
async test "mw1）moov 体 16777215（上限内 1 字节）→ 窗口读全、!moov_unread、跨度照报 2859/12800" {
  let (layout, rd) = mw_walk(16777215L, "mw1")
  mw_skeleton(layout, rd, 16777215L, 16777215L)
  assert_false(layout.moov_unread, msg="读全 → 不是没读全")
  assert_eq(
    iso_frag_presentation_span(layout),
    Duration::make(units=2859, timescale=12800),
    msg="跨度照报",
  )
}

///|
async test "mw2）moov 体 16777216（恰等于上限）→ 窗口读全、!moov_unread、跨度照报 2859/12800" {
  let (layout, rd) = mw_walk(16777216L, "mw2")
  mw_skeleton(layout, rd, 16777216L, mw_cap)
  assert_false(layout.moov_unread, msg="恰到上限仍读全")
  assert_eq(
    iso_frag_presentation_span(layout),
    Duration::make(units=2859, timescale=12800),
    msg="跨度照报",
  )
}

///|
async test "mw3）moov 体 16777217（超上限 1 字节）→ 只读上限 16777216、moov_unread、跨度退路留空；独立字段仍可读" {
  let (layout, rd) = mw_walk(16777217L, "mw3")
  mw_skeleton(layout, rd, 16777217L, mw_cap)
  assert_true(
    layout.moov_unread,
    msg="体比读到的多 1 字节 → 没读全",
  )
  assert_eq(
    iso_frag_presentation_span(layout),
    None,
    msg="没读全 → 跨度退路留空",
  )
}

///|
async test "mw4）公开 probe（比内部多前两读 0:16:16、0:20:20，moov 体在索引 4）：体 16777216 → duration 2859/12800、两轨；体 16777217 → 窗口只收上限、duration None、两轨仍在" {
  let f_ok = mw_file(16777216L)
  let rd_ok : BwReader = { data: f_ok, calls: [], }
  let r_ok = probe(rd_ok)
  println(
    "ET MW mw4 ok tracks=" +
    r_ok.tracks.length().to_string() +
    " duration=" +
    r_ok.duration
    .map(fn(d) { d.units.to_string() + "/" + d.timescale.to_string() })
    .unwrap_or("none") +
    " " +
    mw_calls(rd_ok),
  )
  assert_eq(r_ok.tracks.length(), 2, msg="两轨照报")
  assert_eq(
    r_ok.duration,
    Duration::make(units=2859, timescale=12800),
    msg="duration 正常 2859/12800",
  )
  assert_eq(
    rd_ok.calls.length(),
    10,
    msg="公开路径 10 读 = 前两读 + 内部 8 读",
  )
  assert_eq(rd_ok.calls[0], (0L, 16, 16), msg="probe_read_head 首读 16")
  assert_eq(
    rd_ok.calls[1],
    (0L, 20, 20),
    msg="probe_read_head 按 ftyp 盒长读 20",
  )
  assert_eq(
    rd_ok.calls[4],
    (28L, mw_cap.to_int(), mw_cap.to_int()),
    msg="moov 体窗口在索引 4、恰到上限读全",
  )
  let f_over = mw_file(16777217L)
  let rd_over : BwReader = { data: f_over, calls: [], }
  let r_over = probe(rd_over)
  println(
    "ET MW mw4 over tracks=" +
    r_over.tracks.length().to_string() +
    " duration=" +
    r_over.duration
    .map(fn(d) { d.units.to_string() + "/" + d.timescale.to_string() })
    .unwrap_or("none") +
    " " +
    mw_calls(rd_over),
  )
  assert_eq(r_over.tracks.length(), 2, msg="moov 部分可读：两轨仍在")
  assert_eq(r_over.duration, None, msg="moov 没读全 → duration None")
  assert_eq(rd_over.calls.length(), 10, msg="读序次数不变")
  assert_eq(
    rd_over.calls[4],
    (28L, mw_cap.to_int(), mw_cap.to_int()),
    msg="公开路径同样只读上限",
  )
}

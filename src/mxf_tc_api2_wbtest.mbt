///|
// mxf_tc_api2_wbtest（白盒，独立新增）：时间码路径的步数口径——分清「生产路径」（mxf_report 自己的 ⑥）与「人工集合直调」
//（B 的 mxf_tc_budget_wbtest mtb_cost 口径）。
// · 生产路径：没有已证候选（tc_good 空）的文件 → 报告层不走接线、不扫包（零花销）；有候选 → 按既有规则扫
//   （材料包先、包内引用顺序、唯一 / 歧义 / ECD 门、段重核），预算恰满出齐、差一步全空。
// · 人工集合直调：直接调 mxf_tc_public 并传人工 trusted / ECD 集合——无候选时它仍按集合扫包（> 0；B 的 ⑤ 量的就是这个），
//   不是生产花销；二者不可混用。
// · 校验：段内重复扫描（j 循环）与 mp_ums 两扫都已计步；预算在扫描中耗尽 → 原因码「预算」(11)，不放行、不拼凑。
// 夹具：M 的 mtc_opts（默认 2 条时间码轨）；mp_refs / sp_refs 清空 → 序列无组件 → 无候选，音视频不变。

///|
/// 生产路径：只解析未装配 → 可选预算 k → mxf_report（自己 attach）。返回 (报告用步, 轨数, 时间码轨数, capped, tc_good 数)。
fn mt2_report(o : MtcOpts, k : Int64) -> (Int64, Int32, Int32, Bool, Int32) {
  let l = mtc_parse_only(o)
  if k >= 0L {
    l.steps = mxf_max_steps - k
  }
  let s0 = l.steps
  let r = mxf_report(container=Container::Mxf, file_size=0L, layout=l)
  let mut tc = 0
  for t in r.tracks {
    match t {
      Track::Timecode(_) => tc = tc + 1
      _ => ()
    }
  }
  (l.steps - s0, r.tracks.length(), tc, l.capped, l.tc_good.length())
}

///|
/// 人工集合直调（照 B 的 mtb_cost）：解析 + attach + 人工 trusted（全部包）/ ECD（全部源包 UMID）集合 → 直接调接线；返回 (用步, 出轨数)。
fn mt2_manual(o : MtcOpts) -> (Int64, Int32) {
  let layout = mtc_layout(o)
  let trusted : Map[Int64, Array[Bytes]] = Map([])
  let ecds : Map[Int64, Array[Bytes]] = Map([])
  for p in layout.packages {
    ignore(mxf_set_add(trusted, p.um, layout~))
    if p.kind == mxf_kind_sp {
      match p.umid {
        Some(u) => ignore(mxf_set_add(ecds, u, layout~))
        None => ()
      }
    }
  }
  let s = layout.steps
  let out = match
    mxf_tc_public(layout~, trusted_set=trusted, ecd_pkgs=ecds, ecd_filter=true) {
    Some(x) => x.length()
    None => -1
  }
  (layout.steps - s, out)
}

///|
test "api2·生产路径：无候选文件（M 夹具清空 refs）不走接线——2 轨（音视频）、tc_good 0；预算恰满 S 出齐、差一步全空；有候选的默认夹具 4 轨、tc_good 2，用步更多" {
  let notc = mtc_opts()
  notc.mp_refs = []
  notc.sp_refs = []
  let (s0, n0, tc0, c0, g0) = mt2_report(notc, -1L)
  assert_eq((n0, tc0, c0, g0), (2, 0, false, 0), msg="无候选：steps=\{s0}")
  let (_, nf, tcf, cf, _) = mt2_report(notc, s0)
  assert_eq((nf, tcf, cf), (2, 0, false), msg="恰满 k=\{s0}")
  let (_, ne, tce, ce, _) = mt2_report(notc, s0 - 1L)
  assert_eq((ne, tce, ce), (0, 0, true), msg="差一步 k=\{s0 - 1L}")
  let (s1, n1, tc1, c1, g1) = mt2_report(mtc_opts(), -1L)
  assert_eq((n1, tc1, c1, g1), (4, 2, false, 2), msg="有候选：steps=\{s1}")
  // 候选轨的校验 + 接线只在有候选时发生 → 无候选的报告用步更少
  assert_true(s0 < s1, msg="s0=\{s0} s1=\{s1}")
}

///|
test "api2·人工集合直调 vs 生产路径：同一无候选夹具——直调接线仍按人工集合扫包（> 0，B 的 ⑤ 口径），生产报告的 tc_good 为 0；有候选夹具直调出 2" {
  let notc = mtc_opts()
  notc.mp_refs = []
  notc.sp_refs = []
  let (w_manual, out_manual) = mt2_manual(notc)
  assert_true(w_manual > 0L, msg="人工直调用步 \{w_manual}")
  assert_eq(out_manual, 0)
  let (_, _, _, _, g) = mt2_report(notc, -1L)
  assert_eq(g, 0, msg="生产路径：无候选、不扫")
  let (w2, out2) = mt2_manual(mtc_opts())
  assert_eq((out2, w2 > 0L), (2, true))
}

///|
test "api2·校验计步：预算耗尽时 mxf_tc_check 回「预算」(11)，不放行；装配预算差一步 → capped，且放行的轨都在完整装配的放行集里（截断不会多放行）" {
  let l = ofx_layout_parsed()
  mxf_attach(l)
  assert_eq(l.tc_good.length(), 2)
  let t = l.tc_good[0]
  let s = mxf_find_seq(l, l.tracks[t].seq)
  l.steps = mxf_max_steps
  let (ok, reason) = mxf_tc_check(l, t, s, pkg_kind=mxf_kind_mp, mp_tc_count=1)
  assert_eq((ok, reason), (false, mxf_tc_r_budget))
  let probe = ofx_layout_parsed()
  let s0 = probe.steps
  mxf_attach(probe)
  let full = probe.steps - s0
  let cut = ofx_layout_parsed()
  cut.steps = mxf_max_steps - (full - 1L)
  mxf_attach(cut)
  assert_true(cut.capped, msg="full=\{full}")
  for g in cut.tc_good {
    assert_true(probe.tc_good.contains(g), msg="截断放行了未证轨 \{g}")
  }
}

///|
// mxf_tc_budget_wbtest（白盒，mxf_tc_api_proof1）：原 V mxf_wbtest「计步覆盖」用例（V 行 3924）的 2000 步起点对照。
// 背景：A 把两条对照预算 2000 → 4000 超出原需求；规范校核：命中的是 many_pkgs_plain 那条断言，不能推断两条都要加。
// 本件不改旧测试、不抬任何阈值，只量：四组各自在 2000 步预算下的解析后 / 报告后实际步数、触闸、轨数、总时长；
// 再用完整上限量各组真实消耗，并单独量接线（mxf_tc_public）与 V 校验（mxf_tc_validate）自身的消耗。
// 期望按原用例手定（不照实测抄）：同桶两组合成 200²/2 = 20000 次比较 → 触闸 → 空报告；分散两组不触闸 → 照出 2 轨
//（mxft 夹具没有时间码轨，仍 2 轨）。失败原样保留，不修。

///|
/// 一组（解析前就顶预算）：返回 (解析 ok, 解析用步, 报告用步, 解析后 capped, 报告后 capped, 轨数, 时长 units, 时长 timescale)。
fn mtb_run(
  o : MxftOpts,
  budget : Int64,
) -> (Bool, Int64, Int64, Bool, Bool, Int32, Int64, Int64) {
  let l = mxf_layout_default()
  if budget >= 0L {
    l.steps = mxf_max_steps - budget
  }
  let s0 = l.steps
  let parsed = mxft_parse_file(mxft_file(o), l)
  let s1 = l.steps
  let capped_parse = l.capped
  let r = mxf_report(container=Container::Mxf, file_size=0L, layout=l)
  let s2 = l.steps
  let (du, dt) = match r.duration {
    Some(d) => (d.units, d.timescale)
    None => (-1L, -1L)
  }
  (
    parsed,
    s1 - s0,
    s2 - s1,
    capped_parse,
    l.capped,
    r.tracks.length().to_int(),
    du,
    dt,
  )
}

///|
/// 一组（解析不限预算，报告前才顶预算——原用例 ② 的做法）：返回 (包数, 报告用步, 报告后 capped, 轨数, 时长 units, 时长 timescale)。
fn mtb_run_report_budget(
  o : MxftOpts,
  budget : Int64,
) -> (Int32, Int64, Bool, Int32, Int64, Int64) {
  let l = mxf_layout_default()
  let parsed = mxft_parse_file(mxft_file(o), l)
  let pkgs = l.packages.length().to_int()
  if budget >= 0L {
    l.steps = mxf_max_steps - budget
  }
  let s1 = l.steps
  let r = mxf_report(container=Container::Mxf, file_size=0L, layout=l)
  let s2 = l.steps
  let (du, dt) = match r.duration {
    Some(d) => (d.units, d.timescale)
    None => (-1L, -1L)
  }
  ignore(parsed)
  (pkgs, s2 - s1, l.capped, r.tracks.length().to_int(), du, dt)
}

///|
/// 不限预算：解析 / 装配 / V 校验再来一遍 / 接线各自用步，外加包数、轨数。接线用全部包作可信集合、全部源包 UMID 作 ECD 集合。
fn mtb_cost(
  o : MxftOpts,
) -> (Int64, Int64, Int64, Int64, Int64, Int32, Int32, Int32) {
  let layout = mxf_layout_default()
  let s0 = layout.steps
  ignore(mxft_parse_file(mxft_file(o), layout))
  let s1 = layout.steps
  mxf_attach(layout)
  let s2 = layout.steps
  // V 的校验在 attach 里已跑一次；这里单独再跑一次只为量它的用步（结果会追加到 tc_good / tc_bad，本函数不再用这个 layout）
  mxf_tc_validate(layout)
  let s3 = layout.steps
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
  let s4 = layout.steps
  let out = match
    mxf_tc_public(layout~, trusted_set=trusted, ecd_pkgs=ecds, ecd_filter=true) {
    Some(x) => x.length()
    None => -1
  }
  let s5 = layout.steps
  (
    s1 - s0,
    s2 - s1,
    s3 - s2,
    s4 - s3,
    s5 - s4,
    layout.packages.length(),
    layout.tracks.length(),
    out,
  )
}

///|
fn mtb_opts(kind : Int32) -> MxftOpts {
  let o = mxft_opts()
  if kind == 1 {
    o.many_tracks_bucket = 200
  } else if kind == 2 {
    o.many_tracks_plain = 200
  } else if kind == 3 {
    o.many_pkgs_umid16 = 200
  } else {
    o.many_pkgs_plain = 200
  }
  o
}

///|
test "预算对照① many_tracks_bucket = 200（解析期 seen 桶 20000 次比较）：原 2000 步起点 → 解析触闸 → 空报告" {
  let (parsed, ps, rs, cp, cr, n, du, dt) = mtb_run(mtb_opts(1), 2000L)
  println(
    "mtb① bucket200@2000 parsed=\{parsed} parse_steps=\{ps} report_steps=\{rs} capped_parse=\{cp} capped_report=\{cr} tracks=\{n} duration=\{du}/\{dt}",
  )
  assert_eq(
    (cp, cr, n, du, dt),
    (true, true, 0, -1L, -1L),
    msg="parsed=\{parsed} parse_steps=\{ps} report_steps=\{rs} capped_parse=\{cp} capped_report=\{cr} tracks=\{n} duration=\{du}/\{dt}",
  )
}

///|
test "预算对照② many_tracks_plain = 200（对照组，不同桶）：原 2000 步起点 → 不触闸 → 照出 2 轨（夹具无时间码轨）" {
  let (parsed, ps, rs, cp, cr, n, du, dt) = mtb_run(mtb_opts(2), 2000L)
  println(
    "mtb② plain200@2000 parsed=\{parsed} parse_steps=\{ps} report_steps=\{rs} capped_parse=\{cp} capped_report=\{cr} tracks=\{n} duration=\{du}/\{dt}",
  )
  assert_eq(
    (cp, cr, n),
    (false, false, 2),
    msg="parsed=\{parsed} parse_steps=\{ps} report_steps=\{rs} capped_parse=\{cp} capped_report=\{cr} tracks=\{n} duration=\{du}/\{dt}",
  )
  assert_true(du > 0L && dt > 0L, msg="duration=\{du}/\{dt}")
}

///|
test "预算对照③ many_pkgs_umid16 = 200（报告期包 UMID 索引桶 20000 次比较）：解析不限、报告前 2000 步 → 触闸 → 空报告" {
  let (pkgs, rs, cr, n, du, dt) = mtb_run_report_budget(mtb_opts(3), 2000L)
  println(
    "mtb③ umid16_200@2000 pkgs=\{pkgs} report_steps=\{rs} capped_report=\{cr} tracks=\{n} duration=\{du}/\{dt}",
  )
  assert_eq(
    (pkgs, cr, n, du, dt),
    (202, true, 0, -1L, -1L),
    msg="pkgs=\{pkgs} report_steps=\{rs} capped_report=\{cr} tracks=\{n} duration=\{du}/\{dt}",
  )
}

///|
test "预算对照④ many_pkgs_plain = 200（对照组，不同桶）：解析不限、报告前 2000 步 → 不触闸 → 照出 2 轨" {
  let (pkgs, rs, cr, n, du, dt) = mtb_run_report_budget(mtb_opts(4), 2000L)
  println(
    "mtb④ plainpkgs200@2000 pkgs=\{pkgs} report_steps=\{rs} capped_report=\{cr} tracks=\{n} duration=\{du}/\{dt}",
  )
  assert_eq(
    (pkgs, cr, n),
    (202, false, 2),
    msg="pkgs=\{pkgs} report_steps=\{rs} capped_report=\{cr} tracks=\{n} duration=\{du}/\{dt}",
  )
  assert_true(du > 0L && dt > 0L, msg="duration=\{du}/\{dt}")
}

///|
test "真实消耗（不限预算）：四组各自 解析 / 装配 / V 校验 / 建集合 / 接线 的用步，与包数 / 轨数 / 接线出轨数（夹具无时间码 → 0）" {
  // 基线：无附加对象
  let (p0, a0, v0, s0, w0, kp0, kt0, o0) = mtb_cost(mxft_opts())
  let (p1, a1, v1, s1, w1, kp1, kt1, o1) = mtb_cost(mtb_opts(1))
  let (p2, a2, v2, s2, w2, kp2, kt2, o2) = mtb_cost(mtb_opts(2))
  let (p3, a3, v3, s3, w3, kp3, kt3, o3) = mtb_cost(mtb_opts(3))
  let (p4, a4, v4, s4, w4, kp4, kt4, o4) = mtb_cost(mtb_opts(4))
  let report = "base: parse=\{p0} attach=\{a0} validate=\{v0} sets=\{s0} wire=\{w0} pkgs=\{kp0} tracks=\{kt0} out=\{o0} | bucket200: parse=\{p1} attach=\{a1} validate=\{v1} sets=\{s1} wire=\{w1} pkgs=\{kp1} tracks=\{kt1} out=\{o1} | plain200: parse=\{p2} attach=\{a2} validate=\{v2} sets=\{s2} wire=\{w2} pkgs=\{kp2} tracks=\{kt2} out=\{o2} | umid16_200: parse=\{p3} attach=\{a3} validate=\{v3} sets=\{s3} wire=\{w3} pkgs=\{kp3} tracks=\{kt3} out=\{o3} | plainpkgs200: parse=\{p4} attach=\{a4} validate=\{v4} sets=\{s4} wire=\{w4} pkgs=\{kp4} tracks=\{kt4} out=\{o4}"
  println("mtb⑤ " + report)
  // 可证的硬事实（按夹具代码手推，不照实测抄）：接线对无时间码夹具出 0 条；many_tracks_* 加的是 kind 06 Tagged Value 集合
  //（产品不登记为轨、只把 Instance UID 记进 seen）→ 各组轨数都是基线 4；many_pkgs_* 加的是 37h 源包集合 → 包数 2 / 202；
  // 附加对象无人引用 → 接线不遍历它们（wire 只随可信包数 / 包内轨数走）；基线接线用步 > 0（有遍历）
  assert_eq((o0, o1, o2, o3, o4), (0, 0, 0, 0, 0), msg=report)
  assert_eq((kp0, kp1, kp2, kp3, kp4), (2, 2, 2, 202, 202), msg=report)
  assert_eq((kt0, kt1, kt2, kt3, kt4), (4, 4, 4, 4, 4), msg=report)
  assert_true(w0 > 0L, msg=report)
  // 附加的 200 条 kind-06 对象不进可信包的 Tracks 数组 → 接线用步与基线相同（无时间码额外遍历 = 0）
  assert_eq((w1, w2), (w0, w0), msg=report)
}

///|
test "未计步二次扫描的边界（登记用量）：V 校验对 1 段 / 2 段 / 3 段序列的用步只随「有计步的组件」线性增长，段内 for j in 0..<k 重复比较与 mp_ums 两次扫描不计步——用步量不到它们" {
  // 单段：真实头（ofx_layout_parsed 只解析不装配；Fill 在分区包之后，mxft_parse_file 的 meta 偏移不适用）；
  // 双段 / 三段：M 夹具（mtc_opts 在 mxf_tc_multi_wbtest）
  let l1 = ofx_layout_parsed()
  mxf_attach(l1)
  let a1 = l1.steps
  mxf_tc_validate(l1)
  let v1 = l1.steps - a1
  let o2 = mtc_opts()
  let l2 = mxf_layout_default()
  ignore(mxft_parse_file(mtc_file(o2), l2))
  mxf_attach(l2)
  let a2 = l2.steps
  mxf_tc_validate(l2)
  let v2 = l2.steps - a2
  let o3 = mtc_opts()
  o3.sp_refs = [mxft_um(80), mxft_um(81), mxft_um(82)]
  o3.sp_physical = [81, 80]
  o3.sp_seq_dur = 60L
  o3.third = true
  let l3 = mxf_layout_default()
  ignore(mxft_parse_file(mtc_file(o3), l3))
  mxf_attach(l3)
  let a3 = l3.steps
  mxf_tc_validate(l3)
  let v3 = l3.steps - a3
  println("mtb⑥ validate_steps 1seg=\{v1} 2seg=\{v2} 3seg=\{v3}")
  // 真实头 2 条时间码轨各 1 段；M 夹具 2 条轨 1 + 2 段 / 1 + 3 段。用步：每条轨 / 每个组件各一步（有计步），
  // 重复段的 j 比较与包计数扫描不进用步——所以 v2 − v1 / v3 − v2 只反映计步部分；这里只核它们为正且 v3 ≥ v2 ≥ v1（量级登记在 msg）
  assert_true(
    v1 > 0L && v2 >= v1 && v3 >= v2,
    msg="validate_steps 1seg=\{v1} 2seg=\{v2} 3seg=\{v3}（j 循环 / mp_ums 不计步，用步量不到）",
  )
}

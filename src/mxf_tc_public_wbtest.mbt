///|
// mxf_tc_public_wbtest（白盒）：接线层的防御与一致性——不凭 tc_good 放过（伪造 tc_good / 包不可信 / 字段缺失）、
// 包 Instance UID 与布局里的包逐字节同、材料包先源包后、独立新解析对象（M 的 mtc_layout 已 attach，mxf_report 会再 attach：
// 这里每个用例都新建 layout，不在同一对象上二次装配）。

///|
/// 只解析、不装配的新对象（mxf_report 自己 attach；不在已 attach 的对象上再出报告——会二次装配、把归属标成冲突）。
fn mtp_fresh(file : Bytes) -> MxfLayout {
  let l = mxf_layout_default()
  mxf_parse_meta(file[mxft_meta_at():file.length() - 4096].to_owned(), l)
  l
}

///|
fn mtp_kinds(r : Report) -> String {
  let mut kinds = ""
  for t in r.tracks {
    match t {
      Track::Video(_) => kinds = kinds + " video"
      Track::Audio(_) => kinds = kinds + " audio"
      Track::Timecode(_) => kinds = kinds + " timecode"
      _ => kinds = kinds + " other"
    }
  }
  kinds
}

///|
fn mtp_tcs(r : Report) -> Array[TimecodeTrack] {
  let out : Array[TimecodeTrack] = []
  for t in r.tracks {
    match t {
      Track::Timecode(v) => out.push(v)
      _ => ()
    }
  }
  out
}

///|
test "public 白盒·真实头：包 Instance UID = 所属包 3C.0A 的点分大写（材料包 / 源包各一）、材料包先、源包后；段原值同 tcs" {
  // 事实对象：解析 + 装配一次（只用来取包 / 轨的原值）；报告对象：另起一个只解析的（mxf_report 自己 attach）
  let facts = ofx_layout_parsed()
  mxf_attach(facts)
  // 真实头的报告对象：ofx_layout_parsed 本身只解析不装配（Fill 在分区包之后，meta 偏移不是 122）；mxf_report 自己 attach
  let layout = ofx_layout_parsed()
  let r = mxf_report(container=Container::Mxf, file_size=6400L, layout~)
  let tcs = mtp_tcs(r)
  assert_eq(
    tcs.length(),
    2,
    msg="tracks=\{r.tracks.length()} kinds=\{mtp_kinds(r)} tc_good=\{layout.tc_good.length()} tc_bad=\{layout.tc_bad.length()}",
  )
  let m0 = tcs[0].mxf.unwrap()
  let m1 = tcs[1].mxf.unwrap()
  assert_eq((m0.package_role, m1.package_role), ("material", "source"))
  let mp_tc = layout.tcs[ofx_tc_idx(layout, ofx_tc_um(false))]
  let sp_tc = layout.tcs[ofx_tc_idx(layout, ofx_tc_um(true))]
  assert_eq(m0.package_instance_uid, mxf_ul_hex(layout.tracks[mp_tc.track].pkg))
  assert_eq(m1.package_instance_uid, mxf_ul_hex(layout.tracks[sp_tc.track].pkg))
  assert_eq(m0.package_instance_uid, mxf_ul_hex(layout.packages[0].um))
  assert_eq(
    (m0.segments[0].start_frame, m0.segments[0].duration_units),
    (mp_tc.start.unwrap(), mp_tc.duration.unwrap()),
  )
  assert_eq(
    (m1.segments[0].base, m1.segments[0].drop_frame),
    (sp_tc.base.unwrap(), sp_tc.drop.unwrap()),
  )
  // 旧 tmcd 五项全 None、不拿首段冒充
  assert_eq(
    (tcs[0].start_frame, tcs[0].timescale, tcs[1].frame_count, tcs[1].flags),
    (None, None, None, None),
  )
}

///|
test "public 白盒·伪造 tc_good：把视频轨下标塞进 tc_good → 不是时间码轨（序列里没有 14h / 数据定义不是 Timecode）→ 不出" {
  let layout = ofx_layout_parsed()
  mxf_attach(layout)
  // 找视频轨（TrackID 2）
  let mp_t = layout.tcs[ofx_tc_idx(layout, ofx_tc_um(false))].track
  let mp_pkg = layout.tracks[mp_t].pkg
  let mut vid = -1
  for i in 0..<layout.tracks.length() {
    if layout.tracks[i].id == 2 && layout.tracks[i].pkg == mp_pkg {
      vid = i
    }
  }
  assert_true(vid >= 0)
  // 伪造：把视频轨塞进 tc_good 后再出报告（报告会再 attach 一次，tc_good 还会重算——所以改为在 attach 后把 tc_good 换成只含伪造项）
  mxf_attach(layout)
  layout.tc_good.clear()
  layout.tc_good.push(vid)
  layout.tc_bad.clear()
  // 直接调接线函数（跳过 mxf_report 的再次 attach）：已装配的 layout + 真实头两包的可信 / ECD 集合
  let out = mtp_wire(layout)
  assert_eq(out.length(), 0, msg="伪造的轨不出")
  // 对照：同一文件重新装配一次、tc_good 为真两条 → 照出 2
  let again = ofx_layout_parsed()
  mxf_attach(again)
  assert_eq(mtp_wire(again).length(), 2, msg="真两条照出")
}

///|
/// 已装配的真实头 layout + 两包的可信 / ECD 集合 → 直接走接线（不经过 mxf_report 的再次 attach）。
fn mtp_wire(layout : MxfLayout) -> Array[Track] {
  let trusted : Map[Int64, Array[Bytes]] = Map([])
  ignore(mxf_set_add(trusted, layout.packages[0].um, layout~))
  ignore(mxf_set_add(trusted, layout.packages[1].um, layout~))
  let ecds : Map[Int64, Array[Bytes]] = Map([])
  ignore(mxf_set_add(ecds, layout.packages[1].umid.unwrap_or(b""), layout~))
  match
    mxf_tc_public(layout~, trusted_set=trusted, ecd_pkgs=ecds, ecd_filter=true) {
    None => []
    Some(out) => out
  }
}

///|
test "public 白盒·独立解析对象：对同一 layout 先 attach 再 mxf_report 会二次装配（steps 翻倍、不崩）；接线用新对象——M 夹具 fresh layout 的报告与 probe 一致（2 时间码 + 2 音视频）" {
  // 反例说明（不调报告）：M 的 mtc_layout 已 attach，若再在上面 mxf_report 会二次装配——这里只量步数证明 attach 幂等性不成立
  let l1 = mtc_layout(mtc_opts())
  let s1 = l1.steps
  let g1 = l1.tc_good.length()
  let b1 = l1.tc_bad.length()
  mxf_attach(l1)
  assert_true(
    l1.steps > s1 && l1.tc_good.length() == g1 && l1.tc_bad.length() > b1,
    msg="二次装配：tc_bad 叠加 \{l1.tc_bad.length()}（交接已记：别在同一 layout 上混用）",
  )
  let file = mtc_file(mtc_opts())
  let fresh = mxf_layout_default()
  mxf_parse_meta(file[mxft_meta_at():file.length() - 4096].to_owned(), fresh)
  let r2 = mxf_report(
    container=Container::Mxf,
    file_size=file.length().to_int64(),
    layout=fresh,
  )
  let tcs = mtp_tcs(r2)
  assert_eq((r2.tracks.length(), tcs.length()), (4, 2))
  assert_eq(
    (tcs[1].mxf.unwrap().segments.length(), tcs[1].mxf.unwrap().origin),
    (2, Some(0L)),
  )
}

///|
test "public 白盒·材料包多段时源包时间码照出：tc_good 恰 1（源包轨）、报告 3 轨（音视频 + 源包时间码）" {
  let o = mtc_opts()
  o.mp_refs = [mxft_um(70), mxft_um(71)]
  let file = mtc_file(o)
  let facts = mxf_layout_default()
  mxf_parse_meta(file[mxft_meta_at():file.length() - 4096].to_owned(), facts)
  mxf_attach(facts)
  let mut good = ""
  for g in facts.tc_good {
    good = good + " " + g.to_string()
  }
  assert_eq(
    facts.tc_good.length(),
    1,
    msg="tc_good=\{good} tc_bad=\{facts.tc_bad.length()} capped=\{facts.capped} steps=\{facts.steps}",
  )
  let l = mtp_fresh(file)
  let r = mxf_report(container=Container::Mxf, file_size=0L, layout=l)
  assert_true(
    r.tracks.length() == 3 &&
    mtp_kinds(r) == " video audio timecode" &&
    !l.capped,
    msg="tracks=\{r.tracks.length()} kinds=\{mtp_kinds(r)} capped=\{l.capped} steps=\{l.steps}",
  )
}

///|
/// 量一次报告的实际用步（attach + 报告，含接线），返回 (S, 轨数)。
fn mtp_measure(meta : Bytes) -> (Int64, Int32) {
  let l = mxf_layout_default()
  mxf_parse_meta(meta, l)
  let s0 = l.steps
  let r = mxf_report(container=Container::Mxf, file_size=0L, layout=l)
  (l.steps - s0, r.tracks.length().to_int())
}

///|
/// 预算 k：steps 顶到 max − k 再出报告，返回 (轨数, 时间码轨数, capped)。
fn mtp_budget(meta : Bytes, k : Int64) -> (Int32, Int32, Bool) {
  let l = mxf_layout_default()
  mxf_parse_meta(meta, l)
  l.steps = mxf_max_steps - k
  let r = mxf_report(container=Container::Mxf, file_size=0L, layout=l)
  (r.tracks.length().to_int(), mtp_tcs(r).length(), l.capped)
}

///|
test "public 白盒·预算恰满 vs 提前中止：S = 一次完整报告的用步；k = S → 恰满（4 轨、不 capped）；k = S − 1 … S − 40 → 一律空报告（capped），绝不出半截时间码；音视频也不出" {
  let meta = mtc_file(mtc_opts())[mxft_meta_at():mtc_file(mtc_opts()).length() -
  4096].to_owned()
  let (s, n) = mtp_measure(meta)
  assert_eq(n, 4, msg="不限预算：4 轨")
  assert_true(s > 0L && s < mxf_max_steps, msg="S=\{s}")
  let (n_full, tc_full, capped_full) = mtp_budget(meta, s)
  assert_eq((n_full, tc_full, capped_full), (4, 2, false), msg="恰满 k=\{s}")
  let mut k = s - 1L
  while k >= s - 40L && k >= 0L {
    let (n_b, tc_b, capped_b) = mtp_budget(meta, k)
    assert_eq(
      (n_b, tc_b, capped_b),
      (0, 0, true),
      msg="预算 k=\{k} 应空报告",
    )
    k = k - 1L
  }
}

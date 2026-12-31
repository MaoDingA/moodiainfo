///|
// mxf_tc_validate1 白盒：MXF 头内时间码轨「整轨完整性」私有校验（mxf.mbt 私有逻辑 + 本文件；公开接口 / 输出不动）。
// 规范：ST 377-1:2019 3875–3882（材料包 0/1 条时间码轨、恰一个组件 = 连续）、3932–3935（文件源包 0..n 条、每轨 ≥1 组件）、
// 7246 行规则 2（时间码轨的序列只许引用 Timecode Component）、B.8 / B.17（Origin = 0 时轨零点 = 首组件起始；Origin = N > 0 时
// = 首组件起始 + N；Rounded Base = int_part(Edit Rate + 0.5)）、3609–3612；UL 见 mxf_tc_header1 的 11_tc_ul_check.md。
// 真实头（mxf_op1a_file_wbtest 夹具）：两包各一条时间码轨 TrackID 1、Origin 0、EditRate 25/1 → 序列 Data Definition =
// 06.0E.2B.34.04.01.01.01.01.03.02.01.01（Timecode）、Duration 50、一段 14h（start 0 / base 25 / drop 00 / dur 50）。
// 口径：原始引用（layout.tcs / tracks / seqs）与「可供输出的整轨」（layout.tc_tracks）严格分开；校验在所有引用冲突判完后做；
// 坏段不拼出看似完整的轨；缺失 / 歧义 / 重复 / 错类型 / 截断 / 归属冲突 / 预算耗尽都不放行；独立好轨不受影响。
// 证据边界：mxf_tc_header1 原底的 find_clip = −1 只证「不是 SourceClip」；本实现的证明是 layout.tc_tracks 的 complete / reason。
// 测试用独立解析对象（解析 + 一次 attach），不在同一 layout 上再调 mxf_report（它自己会再 attach）。

///|
test "validate 原底缺口（产品未改时也能编译）：材料包多段（3875 行违规输入）在原底没有任何整轨校验——两条组件都归属、bad_order 0、capped false；原底只有事实没有结论" {
  let o = mtc_opts()
  o.mp_refs = [mxft_um(70), mxft_um(71)]
  let layout = mtc_layout(o)
  let m0 = layout.tcs[mtc_tc_idx(layout, 70)]
  let m1 = layout.tcs[mtc_tc_idx(layout, 71)]
  assert_eq(
    (m0.seg_count, m1.seg_count, layout.bad_order, layout.capped),
    (2, 2, 0, false),
  )
}

///|
/// 本地造头器的额外旋钮（M 的 mtc_meta 不带这些）：Primer 去掉 15.02 / 材料包再加一条时间码轨 / 组件 A 的 02.01 写成 Picture / B 的基数。
priv struct MtvKnobs {
  mut drop_1502 : Bool
  mut mp_dup : Bool
  mut a_dd_picture : Bool
  mut b_base : Int32
}

///|
fn mtv_knobs() -> MtvKnobs {
  { drop_1502: false, mp_dup: false, a_dd_picture: false, b_base: 25, }
}

///|
/// 与 M 的 mtc_meta 同构（同 UM 分配、同顺序），只多四个旋钮；复用 mtc_tc / mtc_track / mtc_seq / mtc_clip / mxft_*。
fn mtv_meta(o : MtcOpts, k~ : MtvKnobs) -> Bytes {
  let extras : Array[(Int32, Bytes)] = [
    (0x4B02, mxft_ul("060e2b34010101020702010301030000")),
    (0x1501, mxft_ul("060e2b34010101020702010301050000")),
    (0x1503, mxft_ul("060e2b34010101010404010105000000")),
  ]
  if !k.drop_1502 {
    extras.push((0x1502, mxft_ul("060e2b34010101020404010102060000")))
  }
  let primer = mxft_primer_all(without_track_id=false, extra=extras)
  let preface = mxft_set(0x2F, [
    mxft_item(0x3C0A, mxft_um(1)),
    mxft_item(0x3B03, mxft_um(2)),
  ])
  let cs = mxft_set(0x18, [
    mxft_item(0x3C0A, mxft_um(2)),
    mxft_item(0x1901, mxft_refs([mxft_um(3), mxft_um(4)])),
    mxft_item(0x1902, mxft_refs([mxft_um(5)])),
  ])
  let mp_tracks : Array[Bytes] = [mxft_um(60), mxft_um(6), mxft_um(7)]
  if k.mp_dup {
    mp_tracks.push(mxft_um(64))
  }
  let mp = mxft_set(0x36, [
    mxft_item(0x3C0A, mxft_um(3)),
    mxft_item(0x4401, mxft_umid(10)),
    mxft_item(0x4402, mxft_text("Material")),
    mxft_item(0x4403, mxft_refs(mp_tracks)),
  ])
  let mp_tc_track = mtc_track(60, 1, "TC", 62, origin=o.mp_origin)
  let mp_tc_seq = mtc_seq(62, mtc_dd("tc"), 50L, o.mp_refs)
  let mp_tc = mtc_tc(70, 0L, 25, 0, 50L, dd=mtc_dd("tc"))
  let mp_tc2 = mtc_tc(71, 500L, 25, 0, 10L, dd=mtc_dd("tc"))
  // 第二条材料包时间码轨（负例：3875 行至多一条）：TrackID 4 → 序列 65 → 组件 66（start 100 / 时长 50）
  let mp_tc_track2 = mtc_track(64, 4, "TC2", 65, origin=0L)
  let mp_tc_seq2 = mtc_seq(65, mtc_dd("tc"), 50L, [mxft_um(66)])
  let mp_tc_dup = mtc_tc(66, 100L, 25, 0, 50L, dd=mtc_dd("tc"))
  let mp_v_track = mtc_track(6, 2, "Video", 8, origin=-1L)
  let mp_v_seq = mtc_seq(8, mtc_dd("picture"), 250L, [mxft_um(9)])
  let mp_v_clip = mtc_clip(9, mxft_umid(20), 2)
  let mp_a_track = mtc_track(7, 3, "Audio", 10, origin=-1L)
  let mp_a_seq = mtc_seq(10, mtc_dd("sound"), 480000L, [mxft_um(11)])
  let mp_a_clip = mtc_clip(11, mxft_umid(20), 3)
  let sp = mxft_set(0x37, [
    mxft_item(0x3C0A, mxft_um(4)),
    mxft_item(0x4401, mxft_umid(20)),
    mxft_item(0x4403, mxft_refs([mxft_um(61), mxft_um(12), mxft_um(13)])),
    mxft_item(0x4701, mxft_um(32)),
  ])
  let sp_tc_track = mtc_track(61, 1, "TC", 63, origin=o.sp_origin)
  let sp_tc_seq = mtc_seq(63, o.sp_seq_dd, o.sp_seq_dur, o.sp_refs)
  let sp_tc_sets : Array[Bytes] = []
  for um in o.sp_physical {
    let full = if um == 80 {
      mtc_tc(
        80,
        0L,
        25,
        0,
        30L,
        dd=if k.a_dd_picture { mtc_dd("picture") } else { mtc_dd("tc") },
      )
    } else if um == 81 {
      mtc_tc(81, 750L, k.b_base, 0, 20L, dd=mtc_dd("tc"))
    } else {
      mtc_tc(82, 1400L, 25, 0, 10L, dd=mtc_dd("tc"))
    }
    if um == o.trunc_um {
      sp_tc_sets.push(mtc_tc_trunc(um, dd=mtc_dd("tc")))
    } else {
      sp_tc_sets.push(full)
    }
  }
  let sp_v_track = mtc_track(12, 2, "Video", 14, origin=-1L)
  let sp_v_seq = mtc_seq(14, mtc_dd("picture"), 250L, [mxft_um(15)])
  let sp_v_clip = mtc_clip(15, Bytes::make(32, b'\x00'), 0)
  let sp_a_track = mtc_track(13, 3, "Audio", 16, origin=-1L)
  let sp_a_seq = mtc_seq(16, mtc_dd("sound"), 480000L, [mxft_um(17)])
  let sp_a_clip = mtc_clip(17, Bytes::make(32, b'\x00'), 0)
  let multi = mxft_set(0x44, [
    mxft_item(0x3C0A, mxft_um(32)),
    mxft_item(0x3F01, mxft_refs([mxft_um(30), mxft_um(31)])),
  ])
  let cdci = mxft_set(0x28, [
    mxft_item(0x3C0A, mxft_um(30)),
    mxft_item(0x3006, mxft_be(2, n=4)),
    mxft_item(0x3001, mxft_be(25, n=4) + mxft_be(1, n=4)),
    mxft_item(0x3002, mxft_be(250, n=8)),
    mxft_item(0x3004, mxft_gc_picture_ul()),
    mxft_item(0x3202, mxft_be(1080, n=4)),
    mxft_item(0x3203, mxft_be(1920, n=4)),
    mxft_item(0x3204, mxft_be(1080, n=4)),
    mxft_item(0x3205, mxft_be(1920, n=4)),
    mxft_item(0x3208, mxft_be(1080, n=4)),
    mxft_item(0x3209, mxft_be(1920, n=4)),
    mxft_item(0x320C, Bytes::from_array([0])),
  ])
  let wave = mxft_set(0x48, [
    mxft_item(0x3C0A, mxft_um(31)),
    mxft_item(0x3006, mxft_be(3, n=4)),
    mxft_item(0x3001, mxft_be(48000, n=4) + mxft_be(1, n=4)),
    mxft_item(0x3002, mxft_be(480000, n=8)),
    mxft_item(0x3004, mxft_bwf_ul()),
    mxft_item(0x3D03, mxft_be(48000, n=4) + mxft_be(1, n=4)),
    mxft_item(0x3D07, mxft_be(2, n=4)),
    mxft_item(0x3D01, mxft_be(16, n=4)),
  ])
  let ecd = mxft_set(0x23, [
    mxft_item(0x3C0A, mxft_um(5)),
    mxft_item(0x2701, mxft_umid(20)),
    mxft_item(0x3F07, mxft_be(1, n=4)),
  ])
  let mut meta = primer +
    preface +
    cs +
    mp +
    mp_tc_track +
    mp_v_track +
    mp_a_track +
    mp_tc_seq +
    mp_v_seq +
    mp_a_seq +
    mp_tc
  for r in o.mp_refs {
    if r == mxft_um(71) {
      meta = meta + mp_tc2
    }
  }
  if k.mp_dup {
    meta = meta + mp_tc_track2 + mp_tc_seq2 + mp_tc_dup
  }
  meta = meta +
    mp_v_clip +
    mp_a_clip +
    sp +
    sp_tc_track +
    sp_v_track +
    sp_a_track +
    sp_tc_seq +
    sp_v_seq +
    sp_a_seq
  for s in sp_tc_sets {
    let is_trunc = o.trunc_um != 0 &&
      s == mtc_tc_trunc(o.trunc_um, dd=mtc_dd("tc"))
    if !is_trunc {
      meta = meta + s
    }
  }
  meta = meta + sp_v_clip + sp_a_clip + multi + cdci + wave + ecd
  if o.third {
    meta = meta + mtc_tc(82, 1400L, 25, 0, 10L, dd=mtc_dd("tc"))
  }
  for s in sp_tc_sets {
    if o.trunc_um != 0 && s == mtc_tc_trunc(o.trunc_um, dd=mtc_dd("tc")) {
      meta = meta + s
    }
  }
  meta
}

///|
/// 整文件：分区包 + 头元数据 + 4096 本质占位。
fn mtv_file(o : MtcOpts, k~ : MtvKnobs) -> Bytes {
  let meta = mtv_meta(o, k~)
  mxft_partition(
    header_len=meta.length(),
    essence_ul=mxft_bwf_ul(),
    footer=0x1234L,
    op_not_1a=false,
    batch_count=1,
    pack_len_override=-1L,
  ) +
  meta +
  Bytes::make(4096, 0xFF)
}

///|
/// 独立新解析对象：解析 + 一次 attach（不在同一 layout 上再调 mxf_report）。
fn mtv_layout_file(f : Bytes) -> MxfLayout {
  let layout = mxf_layout_default()
  let (len, hl, ok) = mxf_ber(f, at=16)
  if !ok {
    return layout
  }
  let pstart = 16 + hl
  let pack = f[pstart:(pstart.to_int64() + len).to_int()].to_owned()
  if !mxf_parse_partition(pack, len~, want=len, head_len=hl.to_int64(), layout~) {
    return layout
  }
  let meta_at = ((16 + hl).to_int64() + len).to_int()
  mxf_parse_meta(f[meta_at:f.length() - 4096].to_owned(), layout)
  mxf_attach(layout)
  layout
}

///|
fn mtv_layout(o : MtcOpts, k~ : MtvKnobs) -> MxfLayout {
  mtv_layout_file(mtv_file(o, k~))
}

///|
fn mtv_good(layout : MxfLayout, t : Int32) -> Bool {
  layout.tc_good.contains(t)
}

///|
/// 坏轨的原因码（不在坏表 → -1）。
fn mtv_reason(layout : MxfLayout, t : Int32) -> Int32 {
  let mut found = -1
  for e in layout.tc_bad {
    let (tt, r) = e
    if tt == t {
      found = r
    }
  }
  found
}

///|
test "validate 真实头：材料包轨（TrackID 1、单段、Origin 0）与文件源包轨（同号）都完整可证——两轨都进 tc_good、tc_bad 空；原值一个不改" {
  let layout = ofx_layout_parsed()
  mxf_attach(layout)
  let mp_t = layout.tcs[ofx_tc_idx(layout, ofx_tc_um(false))].track
  let sp_t = layout.tcs[ofx_tc_idx(layout, ofx_tc_um(true))].track
  assert_eq(
    (layout.tc_good.length(), layout.tc_bad.length()),
    (2, 0),
    msg="good=\{layout.tc_good.length()} bad=\{layout.tc_bad.length()}",
  )
  assert_true(mtv_good(layout, mp_t) && mtv_good(layout, sp_t))
  for i in 0..<layout.tcs.length() {
    let tc = layout.tcs[i]
    assert_eq(
      (tc.start, tc.base, tc.drop_raw, tc.drop, tc.duration),
      (Some(0L), Some(25), Some(0), Some(false), Some(50L)),
    )
    assert_eq((tc.seg_index, tc.seg_count, tc.owner_conflict), (0, 1, false))
  }
  assert_eq((layout.bad_order, layout.capped), (0, false))
}

///|
test "validate 双段正例（M 夹具）：材料包单段 + 文件源包双段（物理 B→A、引用 A→B、总长 50）→ 两轨都完整；反序 / 三段 / 非零源包 Origin = 5 也完整（Origin 与 Edit Rate 原样在轨上）" {
  let base = mtc_layout(mtc_opts())
  let mp_t = mtc_track_idx(base, 60)
  let sp_t = mtc_track_idx(base, 61)
  assert_true(
    mtv_good(base, mp_t) && mtv_good(base, sp_t),
    msg="good=\{base.tc_good.length()} bad=\{base.tc_bad.length()}",
  )
  assert_eq(base.tc_bad.length(), 0)
  let rev = mtc_opts()
  rev.sp_refs = [mxft_um(81), mxft_um(80)]
  let lr = mtc_layout(rev)
  assert_true(mtv_good(lr, mtc_track_idx(lr, 61)))
  let three = mtc_opts()
  three.sp_refs = [mxft_um(80), mxft_um(81), mxft_um(82)]
  three.sp_physical = [81, 80]
  three.sp_seq_dur = 60L
  three.third = true
  let lt = mtc_layout(three)
  assert_true(mtv_good(lt, mtc_track_idx(lt, 61)))
  let org = mtc_opts()
  org.sp_origin = 5L
  let lo = mtc_layout(org)
  assert_true(
    mtv_good(lo, mtc_track_idx(lo, 61)),
    msg="源包非零 Origin 合法可证",
  )
  assert_eq(lo.tracks[mtc_track_idx(lo, 61)].origin, Some(5L))
}

///|
test "validate 一段好一段坏：源包 B 截断（未登记）→ 源包轨不放行（原因 = 段引用未解析），材料包轨照常完整；A 的原值仍在、B 不在" {
  let o = mtc_opts()
  o.trunc_um = 81
  let layout = mtc_layout(o)
  let sp_t = mtc_track_idx(layout, 61)
  let mp_t = mtc_track_idx(layout, 60)
  assert_eq(
    (mtv_good(layout, sp_t), mtv_reason(layout, sp_t)),
    (false, mxf_tc_r_ref),
  )
  assert_true(mtv_good(layout, mp_t), msg="独立好轨不受影响")
  assert_eq(mtc_tc_idx(layout, 81), -1)
  let a = layout.tcs[mtc_tc_idx(layout, 80)]
  assert_eq(
    (a.start, a.base, a.drop, a.duration, a.seg_count),
    (Some(0L), Some(25), Some(false), Some(30L), 2),
  )
}

///|
test "validate 混入异类 / 同段重复 / 失引用：源包轨各自不放行（混入 SourceClip 与失引用 = 段引用未解析；同段重复 = 归属冲突），材料包轨都完整，原值全保留" {
  let mixed = mtc_opts()
  mixed.sp_refs = [mxft_um(80), mxft_um(15)]
  let lm = mtc_layout(mixed)
  assert_eq(mtv_reason(lm, mtc_track_idx(lm, 61)), mxf_tc_r_ref)
  assert_true(mtv_good(lm, mtc_track_idx(lm, 60)))
  let dup = mtc_opts()
  dup.sp_refs = [mxft_um(80), mxft_um(80)]
  let ld = mtc_layout(dup)
  assert_eq(mtv_reason(ld, mtc_track_idx(ld, 61)), mxf_tc_r_owner)
  assert_true(
    ld.tcs[mtc_tc_idx(ld, 80)].owner_conflict,
    msg="原始冲突标记保留",
  )
  assert_true(mtv_good(ld, mtc_track_idx(ld, 60)))
  let lost = mtc_opts()
  lost.sp_refs = [mxft_um(80), mxft_um(999)]
  let ll = mtc_layout(lost)
  assert_eq(mtv_reason(ll, mtc_track_idx(ll, 61)), mxf_tc_r_ref)
  assert_true(mtv_good(ll, mtc_track_idx(ll, 60)))
  for l in [lm, ld, ll] {
    let a = l.tcs[mtc_tc_idx(l, 80)]
    assert_eq((a.start, a.duration), (Some(0L), Some(30L)))
    assert_eq(l.bad_order, 0)
  }
}

///|
test "validate 材料包规则（3875 行）：多段 / 非零 Origin = 7 / Origin 未写 → 材料包轨不放行（原因 = 材料包规则），源包轨照常完整；原始事实一个不改" {
  let multi = mtc_opts()
  multi.mp_refs = [mxft_um(70), mxft_um(71)]
  let l1 = mtc_layout(multi)
  assert_eq(mtv_reason(l1, mtc_track_idx(l1, 60)), mxf_tc_r_material)
  assert_true(mtv_good(l1, mtc_track_idx(l1, 61)))
  assert_eq(
    (l1.tcs[mtc_tc_idx(l1, 71)].seg_index, l1.tcs[mtc_tc_idx(l1, 71)].start),
    (1, Some(500L)),
  )
  let org = mtc_opts()
  org.mp_origin = 7L
  let l2 = mtc_layout(org)
  assert_eq(mtv_reason(l2, mtc_track_idx(l2, 60)), mxf_tc_r_material)
  assert_eq(l2.tracks[mtc_track_idx(l2, 60)].origin, Some(7L))
  assert_true(mtv_good(l2, mtc_track_idx(l2, 61)))
  let none = mtc_opts()
  none.mp_origin = -1L
  let l3 = mtc_layout(none)
  assert_eq(
    mtv_reason(l3, mtc_track_idx(l3, 60)),
    mxf_tc_r_material,
    msg="材料包 Origin 缺失不可证",
  )
  assert_eq(l3.tracks[mtc_track_idx(l3, 60)].origin, None)
  assert_true(
    mtv_good(l3, mtc_track_idx(l3, 61)),
    msg="源包 Origin 缺失不碍源包轨（Origin 原样为空）",
  )
}

///|
test "validate 序列 Data Definition：源包时间码序列 02.01 写成 Picture → 源包轨不放行（原因 = 序列数据定义），材料包轨完整；序列原值保留（本单新增存储）" {
  let o = mtc_opts()
  o.sp_seq_dd = mtc_dd("picture")
  let layout = mtc_layout(o)
  let sp_t = mtc_track_idx(layout, 61)
  assert_eq(mtv_reason(layout, sp_t), mxf_tc_r_seq_dd)
  assert_eq(
    layout.seqs[mtc_seq_idx(layout, 63)].data_def,
    Some(mtc_dd("picture")),
  )
  assert_eq(layout.seqs[mtc_seq_idx(layout, 62)].data_def, Some(mtc_dd("tc")))
  assert_true(mtv_good(layout, mtc_track_idx(layout, 60)))
}

///|
test "validate 组件 Data Definition：源包 A 的 02.01 写成 Picture → 源包轨不放行（原因 = 组件数据定义），材料包轨完整" {
  let o = mtc_opts()
  let k = mtv_knobs()
  k.a_dd_picture = true
  let layout = mtv_layout(o, k~)
  assert_eq(mtv_reason(layout, mtc_track_idx(layout, 61)), mxf_tc_r_comp_dd)
  assert_eq(
    layout.tcs[mtc_tc_idx(layout, 80)].data_def,
    Some(mtc_dd("picture")),
  )
  assert_true(mtv_good(layout, mtc_track_idx(layout, 60)))
}

///|
test "validate 失映射：Primer 去掉 15.02 → 所有组件 base = None → 两轨都不放行（原因 = 必要字段缺失）；start / duration 原值保留" {
  let o = mtc_opts()
  let k = mtv_knobs()
  k.drop_1502 = true
  let layout = mtv_layout(o, k~)
  assert_eq(
    (layout.tc_good.length(), layout.tc_bad.length()),
    (0, 2),
    msg="good=\{layout.tc_good.length()} bad=\{layout.tc_bad.length()}",
  )
  assert_eq(mtv_reason(layout, mtc_track_idx(layout, 60)), mxf_tc_r_field)
  assert_eq(mtv_reason(layout, mtc_track_idx(layout, 61)), mxf_tc_r_field)
  let a = layout.tcs[mtc_tc_idx(layout, 80)]
  assert_eq((a.base, a.start, a.duration), (None, Some(0L), Some(30L)))
}

///|
test "validate 单包重复轨（3875 行至多一条）：材料包两条时间码轨（TrackID 1 / 4）→ 两条都不放行（原因 = 材料包规则），源包轨完整；两条原始事实都在" {
  let o = mtc_opts()
  let k = mtv_knobs()
  k.mp_dup = true
  let layout = mtv_layout(o, k~)
  let t1 = mtc_track_idx(layout, 60)
  let t2 = mtc_track_idx(layout, 64)
  assert_eq(
    (mtv_reason(layout, t1), mtv_reason(layout, t2)),
    (mxf_tc_r_material, mxf_tc_r_material),
  )
  assert_true(mtv_good(layout, mtc_track_idx(layout, 61)))
  assert_eq(
    (
      layout.tcs[mtc_tc_idx(layout, 66)].start,
      layout.tcs[mtc_tc_idx(layout, 66)].track >= 0,
    ),
    (Some(100L), true),
  )
}

///|
test "validate 跨包：源包引用材料包的组件 70 → 70 归属冲突，两轨都不放行（原因 = 归属冲突）；不混包" {
  let o = mtc_opts()
  o.sp_refs = [mxft_um(80), mxft_um(70)]
  let layout = mtc_layout(o)
  assert_eq(layout.tc_good.length(), 0, msg="两轨都不放行")
  assert_eq(mtv_reason(layout, mtc_track_idx(layout, 60)), mxf_tc_r_owner)
  assert_eq(mtv_reason(layout, mtc_track_idx(layout, 61)), mxf_tc_r_owner)
  assert_true(layout.tcs[mtc_tc_idx(layout, 70)].owner_conflict)
  assert_eq(
    layout.tcs[mtc_tc_idx(layout, 70)].pkg,
    mxft_um(3),
    msg="70 仍归材料包（首引），源包的引用不抢",
  )
}

///|
test "validate 基数 / 时长和：B 的 Rounded Base 写 30（Edit Rate 25/1 期望 25）→ 源包轨不放行（原因 = 基数不符）；序列 Duration 写 51（和 50）→ 源包轨不放行（原因 = 时长和）；材料包轨都完整" {
  let o1 = mtc_opts()
  let k1 = mtv_knobs()
  k1.b_base = 30
  let l1 = mtv_layout(o1, k=k1)
  assert_eq(mtv_reason(l1, mtc_track_idx(l1, 61)), mxf_tc_r_base)
  assert_eq(l1.tcs[mtc_tc_idx(l1, 81)].base, Some(30), msg="原始基数保留")
  assert_true(mtv_good(l1, mtc_track_idx(l1, 60)))
  let o2 = mtc_opts()
  o2.sp_seq_dur = 51L
  let l2 = mtc_layout(o2)
  assert_eq(mtv_reason(l2, mtc_track_idx(l2, 61)), mxf_tc_r_sum)
  assert_true(mtv_good(l2, mtc_track_idx(l2, 60)))
}

///|
test "validate 预算恰满 vs 中途耗尽：先量 attach 用步 S；steps 顶到 max − S → 恰满（capped false、两轨完整）；max − S + 1 → 最后一步失败（capped true，校验要么已完要么记预算）；再往下必能找到校验被截断的点（capped true、至少一轨记预算、没有任何一轨被放行却未判完）" {
  let base = mtc_layout(mtc_opts())
  let s = base.steps
  let o1 = mtc_opts()
  o1.budget = s
  let full = mtc_layout(o1)
  assert_eq(full.capped, false)
  assert_eq(full.tc_good.length(), 2)
  let o2 = mtc_opts()
  o2.budget = s - 1L
  let almost = mtc_layout(o2)
  assert_eq(almost.capped, true)
  for t in almost.tc_good {
    assert_true(mtv_reason(almost, t) < 0, msg="放行的轨不能同时记坏")
  }
  let mut cut_at = -1L
  let mut k = s - 2L
  while k >= 0L && cut_at < 0L {
    let o3 = mtc_opts()
    o3.budget = k
    let l = mtc_layout(o3)
    let mut budget_bad = 0
    for e in l.tc_bad {
      let (_, r) = e
      if r == mxf_tc_r_budget {
        budget_bad = budget_bad + 1
      }
    }
    if budget_bad > 0 {
      cut_at = k
      assert_eq(l.capped, true)
      for t in l.tc_good {
        assert_true(mtv_reason(l, t) < 0)
      }
      assert_eq(
        l.tc_good.length() + l.tc_bad.length(),
        2,
        msg="每条时间码轨都有结论（完整或预算）",
      )
    }
    k = k - 1L
  }
  assert_true(cut_at >= 0L, msg="总能找到校验被预算截断的点")
}

///|
test "validate 只解析不装配：tc_good / tc_bad 都空（校验是装配期做的），原值照存" {
  let layout = mtc_parse_only(mtc_opts())
  assert_eq((layout.tc_good.length(), layout.tc_bad.length()), (0, 0))
  assert_eq(layout.tcs[mtc_tc_idx(layout, 81)].start, Some(750L))
}

///|
async test "validate 读量与输出：真实头经公开 probe 16 次请求 / 6316 字节（头部 5 / 6185 + 本质容器 KLV 头走查 11 / 131，不读值）/ 2 轨；M 夹具经公开 probe 仍 2 轨（音视频），时间码轨不进报告" {
  let file = ofx_hex(of_pack_fill_hex) +
    ofx_hex(of_meta_hex) +
    ofx_hex(of_body_hex)
  let r : OfxRecReader = { data: file, log: [], }
  let report = probe(r)
  // mxf_tc_api1：+2 条已证时间码轨
  assert_eq(report.tracks.length(), 4)
  let mut sum = 0L
  for entry in r.log {
    let (at, len) = entry
    assert_false(at >= 0x1B00L)
    sum = sum + len.to_int64()
  }
  assert_eq((r.log.length(), sum), (16, 6316L))
  let r2 : OfxRecReader = { data: mtc_file(mtc_opts()), log: [], }
  let report2 = probe(r2)
  let mut kinds = ""
  for t in report2.tracks {
    match t {
      Track::Video(_) => kinds = kinds + " video"
      Track::Audio(_) => kinds = kinds + " audio"
      _ => kinds = kinds + " other"
    }
  }
  // mxf_tc_api1：+2 条已证时间码轨（M 夹具两包各一条，均完整）
  assert_eq((report2.tracks.length(), kinds), (4, " video audio other other"))
}

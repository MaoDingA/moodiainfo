///|
// mxf_tc_multi1 白盒：文件源包「双段时间码」正例与边界（只补测，产品零改动）。
// 规范：ST 377-1:2019 B.17（14h Timecode Component：15.01 Start Position Int64 / 15.02 Rounded Base UInt16 /
// 15.03 Drop Frame Boolean / 02.02 Duration / 02.01 Data Definition）、3875–3882 行（材料包 0/1 条时间码轨、
// **恰一个组件** = 连续）、3932–3935 行（文件源包 0..n 条时间码轨、每轨**一个或多个**组件）、7246 行规则 2
//（时间码轨的序列只许引用 Timecode Component）、3609–3612（B.17 注：Origin = N 时轨零点 = 首组件起始 + N）。
// 全部用 mxf_wbtest 的 mxft_* 构造器在内存里造头（Primer → 元数据 → 归属装配走真实路径，不直接构造结果）。
// 证据边界（如实）：mxf_tc_header1 的原底证据 find_clip = −1 只证明该组件不是 SourceClip，不能证明时间码未被解析；
// 本实现所有结论都以 layout.tcs 的归属 / 原值断言为准。UL 全部按 Annex H 行号手写（经 Primer 映射，不按标签猜）。
// 分配：MP UM 3（UMID 10）/ SP UM 4（UMID 20）；轨 UM 60（MP 时间码，TrackID 1）/ 6 / 7、61（SP 时间码，TrackID 1）/ 12 / 13；
// 序列 62 / 8 / 10、63 / 14 / 16；SourceClip 9 / 11 / 15 / 17；时间码组件：MP 70；SP A = 80（start 0、时长 30）、B = 81（start 750、时长 20）、
// 第三段 82（start 1400、时长 10）；材料包第二段 71（负例）；Multiple 32 / CDCI 30 / Wave 31 / ECD 5 / Preface 1 / CS 2。

///|
/// Data Definition 标签（Annex H）：Timecode / Picture / Sound。
fn mtc_dd(kind : String) -> Bytes {
  if kind == "tc" {
    mxft_ul("060e2b34040101010103020101000000")
  } else if kind == "picture" {
    mxft_ul("060e2b34010101020401010101010000")
  } else {
    mxft_ul("060e2b34010101020401010201010000")
  }
}

///|
/// 一个 Timecode Component（14h，表17 B.17）：3C.0A / 02.01 / 02.02 / 15.01 / 15.02 / 15.03。
fn mtc_tc(
  um : Int32,
  start : Int64,
  base : Int32,
  drop : Int32,
  dur : Int64,
  dd~ : Bytes,
) -> Bytes {
  mxft_set(0x14, [
    mxft_item(0x3C0A, mxft_um(um)),
    mxft_item(0x0201, dd),
    mxft_item(0x0202, mxft_be(dur, n=8)),
    mxft_item(0x1501, mxft_be(start, n=8)),
    mxft_item(0x1502, mxft_be(base.to_int64(), n=2)),
    mxft_item(0x1503, Bytes::from_array([drop.to_byte()])),
  ])
}

///|
/// 截断版（BER 按完整值长声明，值从末尾截 4 字节）。
fn mtc_tc_trunc(um : Int32, dd~ : Bytes) -> Bytes {
  mxft_set_trunc(
    0x14,
    [
      mxft_item(0x3C0A, mxft_um(um)),
      mxft_item(0x0201, dd),
      mxft_item(0x0202, mxft_be(20, n=8)),
      mxft_item(0x1501, mxft_be(750, n=8)),
      mxft_item(0x1502, mxft_be(25, n=2)),
      mxft_item(0x1503, Bytes::from_array([0])),
    ],
    cut=4,
  )
}

///|
/// Timeline Track（3B）：3C.0A / 48.01 TrackID / 48.02 名 / 4B.01 EditRate / [4B.02 Origin] / 48.03 → Sequence。origin < 0 不写。
fn mtc_track(
  um : Int32,
  id : Int32,
  name : String,
  seq : Int32,
  origin~ : Int64,
) -> Bytes {
  let items : Array[Bytes] = [
    mxft_item(0x3C0A, mxft_um(um)),
    mxft_item(0x4801, mxft_be(id.to_int64(), n=4)),
    mxft_item(0x4802, mxft_text(name)),
    mxft_item(0x4B01, mxft_be(25, n=4) + mxft_be(1, n=4)),
  ]
  if origin >= 0L {
    items.push(mxft_item(0x4B02, mxft_be(origin, n=8)))
  }
  items.push(mxft_item(0x4803, mxft_um(seq)))
  mxft_set(0x3B, items)
}

///|
/// Sequence（0F）：3C.0A / 02.01 Data Definition / 02.02 Duration / 10.01 Structural Components（引用顺序 = 数组顺序）。
fn mtc_seq(um : Int32, dd : Bytes, dur : Int64, comps : Array[Bytes]) -> Bytes {
  mxft_set(0x0F, [
    mxft_item(0x3C0A, mxft_um(um)),
    mxft_item(0x0201, dd),
    mxft_item(0x0202, mxft_be(dur, n=8)),
    mxft_item(0x1001, mxft_refs(comps)),
  ])
}

///|
/// SourceClip（11）：3C.0A / 12.01 Start Position / 11.01 SourcePackageID / 11.02 SourceTrackID。
fn mtc_clip(um : Int32, src_pkg : Bytes, src_track : Int32) -> Bytes {
  mxft_set(0x11, [
    mxft_item(0x3C0A, mxft_um(um)),
    mxft_item(0x1201, mxft_be(0, n=8)),
    mxft_item(0x1101, src_pkg),
    mxft_item(0x1102, mxft_be(src_track.to_int64(), n=4)),
  ])
}

///|
/// 夹具开关（全部只影响造出来的头，不影响期望）。
priv struct MtcOpts {
  /// 源包时间码序列 10.01 的引用顺序（默认 [A, B]）
  mut sp_refs : Array[Bytes]
  /// 源包时间码组件的物理顺序（默认 [B, A]，与引用顺序相反）
  mut sp_physical : Array[Int32]
  /// 材料包时间码序列引用（默认 [70]；负例 [70, 71]）
  mut mp_refs : Array[Bytes]
  /// 源包时间码轨 Origin（默认 0 = 显式写 0，与真实文件同；-1 不写 → 产品给 None；5 = B.17 注的正例）
  mut sp_origin : Int64
  /// 材料包时间码轨 Origin（默认 0 显式写；-1 不写；非零 = 违规输入，只当负例）
  mut mp_origin : Int64
  /// 源包时间码序列的 02.01
  mut sp_seq_dd : Bytes
  /// 源包时间码序列时长
  mut sp_seq_dur : Int64
  /// 第三段（UM 82）是否写出
  mut third : Bool
  /// 要截断的源包时间码组件 UM（0 = 不截；截断的集合放到元数据流最后，避免把后面的集合一起带丢）
  mut trunc_um : Int32
  /// 预算：attach 前把 steps 顶到 mxf_max_steps - budget（-1 不动）
  mut budget : Int64
}

///|
fn mtc_opts() -> MtcOpts {
  {
    sp_refs: [mxft_um(80), mxft_um(81)],
    sp_physical: [81, 80],
    mp_refs: [mxft_um(70)],
    sp_origin: 0L,
    mp_origin: 0L,
    sp_seq_dd: mtc_dd("tc"),
    sp_seq_dur: 50L,
    third: false,
    trunc_um: 0,
    budget: -1L,
  }
}

///|
/// 头元数据（含 Primer）：顺序 = Preface → CS → MP 包 / 轨 / 序列 / 组件 → SP 包 / 轨 / 序列 → SP 时间码组件（物理顺序）→ 片段 → 描述符 → ECD
///（截断的时间码组件挪到最末）。Primer 用 mxft_primer_all + 4B.02 / 15.01 / 15.02 / 15.03 四条（Annex H 行 7358 / 7479 / 7485 / 7489）。
fn mtc_meta(o : MtcOpts) -> Bytes {
  let primer = mxft_primer_all(without_track_id=false, extra=[
    (0x4B02, mxft_ul("060e2b34010101020702010301030000")),
    (0x1501, mxft_ul("060e2b34010101020702010301050000")),
    (0x1502, mxft_ul("060e2b34010101020404010102060000")),
    (0x1503, mxft_ul("060e2b34010101010404010105000000")),
  ])
  let preface = mxft_set(0x2F, [
    mxft_item(0x3C0A, mxft_um(1)),
    mxft_item(0x3B03, mxft_um(2)),
  ])
  let cs = mxft_set(0x18, [
    mxft_item(0x3C0A, mxft_um(2)),
    mxft_item(0x1901, mxft_refs([mxft_um(3), mxft_um(4)])),
    mxft_item(0x1902, mxft_refs([mxft_um(5)])),
  ])
  // —— 材料包（36h）：时间码轨 TrackID 1（单段 = 规范 3875 行恰一个组件）——
  let mp = mxft_set(0x36, [
    mxft_item(0x3C0A, mxft_um(3)),
    mxft_item(0x4401, mxft_umid(10)),
    mxft_item(0x4402, mxft_text("Material")),
    mxft_item(0x4403, mxft_refs([mxft_um(60), mxft_um(6), mxft_um(7)])),
  ])
  let mp_tc_track = mtc_track(60, 1, "TC", 62, origin=o.mp_origin)
  let mp_tc_seq = mtc_seq(62, mtc_dd("tc"), 50L, o.mp_refs)
  let mp_tc = mtc_tc(70, 0L, 25, 0, 50L, dd=mtc_dd("tc"))
  let mp_tc2 = mtc_tc(71, 500L, 25, 0, 10L, dd=mtc_dd("tc"))
  let mp_v_track = mtc_track(6, 2, "Video", 8, origin=-1L)
  let mp_v_seq = mtc_seq(8, mtc_dd("picture"), 250L, [mxft_um(9)])
  let mp_v_clip = mtc_clip(9, mxft_umid(20), 2)
  let mp_a_track = mtc_track(7, 3, "Audio", 10, origin=-1L)
  let mp_a_seq = mtc_seq(10, mtc_dd("sound"), 480000L, [mxft_um(11)])
  let mp_a_clip = mtc_clip(11, mxft_umid(20), 3)
  // —— 文件源包（37h）：时间码轨 TrackID 1（与材料包同号，靠包 Instance UID 分）——
  let sp = mxft_set(0x37, [
    mxft_item(0x3C0A, mxft_um(4)),
    mxft_item(0x4401, mxft_umid(20)),
    mxft_item(0x4403, mxft_refs([mxft_um(61), mxft_um(12), mxft_um(13)])),
    mxft_item(0x4701, mxft_um(32)),
  ])
  let sp_tc_track = mtc_track(61, 1, "TC", 63, origin=o.sp_origin)
  let sp_tc_seq = mtc_seq(63, o.sp_seq_dd, o.sp_seq_dur, o.sp_refs)
  // 源包时间码组件：A = start 0 / 时长 30，B = start 750 / 时长 20（非对称，总长 50 = 序列时长），第三段 82 = start 1400 / 时长 10
  let sp_tc_sets : Array[Bytes] = []
  for um in o.sp_physical {
    let full = if um == 80 {
      mtc_tc(80, 0L, 25, 0, 30L, dd=mtc_dd("tc"))
    } else if um == 81 {
      mtc_tc(81, 750L, 25, 0, 20L, dd=mtc_dd("tc"))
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
    // 30.06 Linked Track ID = 3（首跑漏写 → 描述符归不到音频轨 → 报告只出 1 轨，诊断抓出）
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
    // 3F.07 BodySID = 1（0 = 本质在文件外，产品按 2771 行规则不出该包的轨；首跑写成 0 导致报告 0 轨，已纠正）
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
  // 物理顺序：未截断的组件照 sp_physical 排；截断的挪到元数据流最末
  for s in sp_tc_sets {
    let is_trunc = s.length() > 0 &&
      o.trunc_um != 0 &&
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
/// 整文件：分区包（HeaderByteCount = 头元数据实长）+ 头元数据 + 4096 字节本质占位（不该被读）。
fn mtc_file(o : MtcOpts) -> Bytes {
  let meta = mtc_meta(o)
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
/// 走真实解析 + 归属装配（mxf_attach），可选预算预置。
fn mtc_layout(o : MtcOpts) -> MxfLayout {
  let f = mtc_file(o)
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
  if o.budget >= 0L {
    layout.steps = mxf_max_steps - o.budget
  }
  mxf_attach(layout)
  layout
}

///|
/// 只解析不装配（用来单独核解析期事实）。
fn mtc_parse_only(o : MtcOpts) -> MxfLayout {
  let f = mtc_file(o)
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
  layout
}

///|
fn mtc_tc_idx(layout : MxfLayout, um : Int32) -> Int32 {
  let mut found = -1
  for i in 0..<layout.tcs.length() {
    if layout.tcs[i].um == mxft_um(um) {
      found = i
    }
  }
  found
}

///|
fn mtc_track_idx(layout : MxfLayout, um : Int32) -> Int32 {
  let mut found = -1
  for i in 0..<layout.tracks.length() {
    if layout.tracks[i].um == mxft_um(um) {
      found = i
    }
  }
  found
}

///|
fn mtc_seq_idx(layout : MxfLayout, um : Int32) -> Int32 {
  let mut found = -1
  for i in 0..<layout.seqs.length() {
    if layout.seqs[i].um == mxft_um(um) {
      found = i
    }
  }
  found
}

///|
test "tc 双段正例：材料包单段（TrackID 1）+ 文件源包双段（TrackID 同为 1），源包两段起始 0 / 750、时长 30 / 20（非对称、总长 50 = 序列时长），物理顺序 B→A 与引用顺序 A→B 相反——归属按包 Instance UID 分开，seg_index 按引用顺序、原值按手定期望" {
  let o = mtc_opts()
  assert_true(
    o.sp_physical[0] == 81 && o.sp_refs[0] == mxft_um(80),
    msg="夹具：物理 B→A、引用 A→B",
  )
  let layout = mtc_layout(o)
  assert_eq(layout.bad_order, 0)
  assert_eq(layout.capped, false)
  assert_eq(layout.tcs.length(), 3, msg="MP 1 + SP 2")
  // 物理顺序：B（81）在解析序里排在 A（80）前——证明 seg_index 不是物理顺序
  let ia = mtc_tc_idx(layout, 80)
  let ib = mtc_tc_idx(layout, 81)
  let im = mtc_tc_idx(layout, 70)
  assert_true(ia >= 0 && ib >= 0 && im >= 0)
  assert_true(ib < ia, msg="物理顺序 B 在 A 前：ib=\{ib} ia=\{ia}")
  // 源包两段：包 = SP（UM 4）、轨 = SP 时间码轨（TrackID 1、Origin 0、Edit Rate 25/1）、seg_index 0 / 1、seg_count 2、原值按手定
  let sp_tc_track = mtc_track_idx(layout, 61)
  let a = layout.tcs[ia]
  assert_eq((a.pkg, a.track), (mxft_um(4), sp_tc_track))
  assert_eq((a.seg_index, a.seg_count, a.owner_conflict), (0, 2, false))
  assert_eq(
    (a.start, a.base, a.drop_raw, a.drop, a.duration),
    (Some(0L), Some(25), Some(0), Some(false), Some(30L)),
  )
  assert_eq(a.data_def, Some(mtc_dd("tc")))
  let b = layout.tcs[ib]
  assert_eq((b.pkg, b.track), (mxft_um(4), sp_tc_track))
  assert_eq((b.seg_index, b.seg_count, b.owner_conflict), (1, 2, false))
  assert_eq(
    (b.start, b.base, b.drop_raw, b.drop, b.duration),
    (Some(750L), Some(25), Some(0), Some(false), Some(20L)),
  )
  let tr = layout.tracks[sp_tc_track]
  assert_eq(
    (tr.id, tr.edit_num, tr.edit_den, tr.origin),
    (1, 25L, 1L, Some(0L)),
  )
  assert_eq(tr.pkg, mxft_um(4))
  // 材料包单段：包 = MP（UM 3）、自己的轨（TrackID 1）、seg 0/1
  let mp_tc_track = mtc_track_idx(layout, 60)
  let m = layout.tcs[im]
  assert_eq((m.pkg, m.track), (mxft_um(3), mp_tc_track))
  assert_eq((m.seg_index, m.seg_count), (0, 1))
  assert_eq(
    (m.start, m.base, m.drop, m.duration),
    (Some(0L), Some(25), Some(false), Some(50L)),
  )
  assert_eq(layout.tracks[mp_tc_track].id, 1)
  // 总长对齐：序列 Duration 50 = 30 + 20
  let sq = layout.seqs[mtc_seq_idx(layout, 63)]
  assert_eq(sq.duration, Some(50L))
  assert_eq(a.duration.unwrap() + b.duration.unwrap(), sq.duration.unwrap())
  // 音视频不受污染：报告仍 2 轨
  let r = mxf_report(
    container=Container::Mxf,
    file_size=mtc_file(o).length().to_int64(),
    layout~,
  )
  let mut kinds = ""
  for t in r.tracks {
    match t {
      Track::Video(_) => kinds = kinds + " video"
      Track::Audio(_) => kinds = kinds + " audio"
      _ => kinds = kinds + " other"
    }
  }
  let mut dsc = ""
  for i in 0..<layout.descs.length() {
    let d = layout.descs[i]
    let lk = match d.linked {
      Some(x) => x.to_string()
      None => "none"
    }
    dsc = dsc +
      " d" +
      i.to_string() +
      "(kind=" +
      d.kind.to_string() +
      ",linked=" +
      lk +
      ")"
  }
  // mxf_tc_api1：这里 layout 已 attach 过（mtc_layout），mxf_report 再 attach 会二次装配 → 时间码轨不出，仍 2 轨；
  // 时间码轨的公开输出见 mxf_tc_public_test（材料包单段 + 源包双段均完整，用未装配的新对象出 4 轨）
  assert_eq(
    r.tracks.length(),
    2,
    msg="tracks=\{r.tracks.length()} kinds=\{kinds} bad_order=\{layout.bad_order} capped=\{layout.capped} descs=\{dsc}",
  )
}

///|
test "tc 引用换序：源包 10.01 改成 [B, A]（物理顺序不变）→ seg_index 随引用顺序（B = 0、A = 1），原值不变" {
  let o = mtc_opts()
  o.sp_refs = [mxft_um(81), mxft_um(80)]
  let layout = mtc_layout(o)
  let a = layout.tcs[mtc_tc_idx(layout, 80)]
  let b = layout.tcs[mtc_tc_idx(layout, 81)]
  assert_eq((a.seg_index, b.seg_index), (1, 0))
  assert_eq(
    (a.start, a.duration, b.start, b.duration),
    (Some(0L), Some(30L), Some(750L), Some(20L)),
  )
  assert_eq((a.seg_count, b.seg_count), (2, 2))
}

///|
test "tc 三段：源包 [A, B, C]（C = start 1400 / 时长 10，序列时长 60）→ 三条都归源包轨、seg 0/1/2、seg_count 3、总长 60 = 30 + 20 + 10" {
  let o = mtc_opts()
  o.sp_refs = [mxft_um(80), mxft_um(81), mxft_um(82)]
  o.sp_physical = [81, 80]
  o.sp_seq_dur = 60L
  o.third = true
  let layout = mtc_layout(o)
  let a = layout.tcs[mtc_tc_idx(layout, 80)]
  let b = layout.tcs[mtc_tc_idx(layout, 81)]
  let c = layout.tcs[mtc_tc_idx(layout, 82)]
  assert_true(a.track >= 0 && b.track >= 0 && c.track >= 0)
  assert_eq((a.seg_index, b.seg_index, c.seg_index), (0, 1, 2))
  assert_eq((a.seg_count, b.seg_count, c.seg_count), (3, 3, 3))
  assert_eq((c.start, c.duration), (Some(1400L), Some(10L)))
  let sq = layout.seqs[mtc_seq_idx(layout, 63)]
  assert_eq(sq.duration, Some(60L))
  assert_eq(
    a.duration.unwrap() + b.duration.unwrap() + c.duration.unwrap(),
    sq.duration.unwrap(),
  )
}

///|
test "tc 非零源包 Origin：文件源包时间码轨 Origin = 5（B.17 注：轨零点 = 首组件起始 + 5）→ 只存事实：轨 origin = 5，组件原值不变、材料包轨不受影响" {
  let o = mtc_opts()
  o.sp_origin = 5L
  let layout = mtc_layout(o)
  let a = layout.tcs[mtc_tc_idx(layout, 80)]
  let tr = layout.tracks[a.track]
  assert_eq(
    (tr.id, tr.origin, tr.edit_num, tr.edit_den),
    (1, Some(5L), 25L, 1L),
  )
  assert_eq((a.start, a.duration, a.seg_index), (Some(0L), Some(30L), 0))
  let m = layout.tcs[mtc_tc_idx(layout, 70)]
  assert_eq(layout.tracks[m.track].origin, Some(0L))
}

///|
test "tc Origin 未写：4B.02 不写 → 轨 origin = None（产品不按缺省 0 补；两包各自独立）" {
  let o = mtc_opts()
  o.sp_origin = -1L
  o.mp_origin = -1L
  let layout = mtc_layout(o)
  let a = layout.tcs[mtc_tc_idx(layout, 80)]
  let m = layout.tcs[mtc_tc_idx(layout, 70)]
  assert_eq(
    (layout.tracks[a.track].origin, layout.tracks[m.track].origin),
    (None, None),
  )
  // 组件事实不受影响
  assert_eq((a.start, a.duration, m.start), (Some(0L), Some(30L), Some(0L)))
}

///|
test "tc 材料包非零 Origin（违规输入，不当合法正例；B.17 注只描述 N > 0 的算术、3875 行要求材料包时间码轨连续）：材料包时间码轨 Origin = 7 → 产品只存事实（轨 origin = 7），不记违规、组件原值不变 → 接线层必须拒绝或裁定（登记）" {
  let o = mtc_opts()
  o.mp_origin = 7L
  let layout = mtc_layout(o)
  let m = layout.tcs[mtc_tc_idx(layout, 70)]
  assert_eq(
    (layout.tracks[m.track].id, layout.tracks[m.track].origin),
    (1, Some(7L)),
  )
  assert_eq((m.start, m.duration, m.seg_count), (Some(0L), Some(50L), 1))
  assert_eq(layout.bad_order, 0, msg="产品不记违规——只存事实")
  // 源包那条不受影响
  assert_eq(
    layout.tracks[layout.tcs[mtc_tc_idx(layout, 80)].track].origin,
    Some(0L),
  )
}

///|
test "tc 同段重复：源包引用 [A, A] → A 归属一次后第二条引用触发 owner_conflict（归属仍指 A 那条轨、seg_count 2、seg_index 0），B 成孤儿；产品不记 bad_order（事实登记：重复引用不进结构计数）" {
  let o = mtc_opts()
  o.sp_refs = [mxft_um(80), mxft_um(80)]
  let layout = mtc_layout(o)
  let a = layout.tcs[mtc_tc_idx(layout, 80)]
  let b = layout.tcs[mtc_tc_idx(layout, 81)]
  assert_eq(
    (a.owner_conflict, a.track >= 0, a.seg_index, a.seg_count),
    (true, true, 0, 2),
  )
  assert_eq(b.track, -1, msg="B 没被引用 = 孤儿")
  assert_eq(layout.bad_order, 0)
}

///|
test "tc 失引用：源包引用 [A, 不存在的 UM 999] → A 归属、seg_count 2（计数按组件表长含缺失项）、B 孤儿；缺失引用不记 bad_order" {
  let o = mtc_opts()
  o.sp_refs = [mxft_um(80), mxft_um(999)]
  let layout = mtc_layout(o)
  let a = layout.tcs[mtc_tc_idx(layout, 80)]
  assert_eq((a.track >= 0, a.seg_index, a.seg_count), (true, 0, 2))
  assert_eq(layout.tcs[mtc_tc_idx(layout, 81)].track, -1)
  assert_eq(layout.bad_order, 0)
}

///|
test "tc 混入异类：源包引用 [A, 源包视频的 SourceClip(15)] → A 归属、SourceClip 不当时间码（tcs 不增）、seg_count 2；7246 行规则 2 产品不核（只存事实，登记）" {
  let o = mtc_opts()
  o.sp_refs = [mxft_um(80), mxft_um(15)]
  let layout = mtc_layout(o)
  let a = layout.tcs[mtc_tc_idx(layout, 80)]
  assert_eq((a.track >= 0, a.seg_index, a.seg_count), (true, 0, 2))
  // B 仍在元数据里但没被引用 = 孤儿；SourceClip 不是 14h，tcs 不增
  assert_eq(
    layout.tcs.length(),
    3,
    msg="MP 1 + SP A + 孤儿 B；SourceClip 不是 14h",
  )
  assert_eq(layout.tcs[mtc_tc_idx(layout, 81)].track, -1)
  assert_eq(layout.bad_order, 0)
  assert_true(mxf_find_clip(layout, mxft_um(15)) >= 0)
}

///|
test "tc 序列与组件数据定义不符：源包时间码序列 02.01 写成 Picture 标签、组件仍是 Timecode → 产品照常归属（H 只存组件 Data Definition、没存序列的，规则 2 无法核——登记）" {
  let o = mtc_opts()
  o.sp_seq_dd = mtc_dd("picture")
  let layout = mtc_layout(o)
  let a = layout.tcs[mtc_tc_idx(layout, 80)]
  assert_eq(
    (a.track >= 0, a.seg_count, a.data_def),
    (true, 2, Some(mtc_dd("tc"))),
  )
  assert_eq(layout.bad_order, 0)
}

///|
test "tc 截断：源包 B 集合 BER 按完整长声明、值截 4 字节，放到元数据流最末 → B 不登记（tcs 只剩 MP + A）、A 照常归属；解析不崩" {
  let o = mtc_opts()
  o.trunc_um = 81
  let layout = mtc_layout(o)
  assert_eq(layout.tcs.length(), 2, msg="截断的 B 不登记")
  assert_eq(mtc_tc_idx(layout, 81), -1)
  let a = layout.tcs[mtc_tc_idx(layout, 80)]
  assert_eq((a.track >= 0, a.start, a.duration), (true, Some(0L), Some(30L)))
}

///|
test "tc 材料包多段（负例，违规输入：3875 行恰一个组件）：材料包引用 [70, 71] → 产品只存事实：两条都归材料包轨、seg 0 / 1、seg_count 2，不记任何违规 → 公开接线前必须由接线层拒绝或裁定（登记）" {
  let o = mtc_opts()
  o.mp_refs = [mxft_um(70), mxft_um(71)]
  let layout = mtc_layout(o)
  let m0 = layout.tcs[mtc_tc_idx(layout, 70)]
  let m1 = layout.tcs[mtc_tc_idx(layout, 71)]
  assert_eq((m0.seg_index, m0.seg_count, m0.owner_conflict), (0, 2, false))
  assert_eq((m1.seg_index, m1.seg_count, m1.owner_conflict), (1, 2, false))
  assert_eq((m0.pkg, m1.pkg), (mxft_um(3), mxft_um(3)))
  assert_eq((m1.start, m1.duration), (Some(500L), Some(10L)))
  assert_eq(layout.bad_order, 0)
}

///|
test "tc 预算恰满 vs 中途耗尽：先量 attach 实际用步 S；steps 顶到 max − S → 恰满（capped false、三条全归属）；顶到 max − S + 1 → 最后一步失败（capped true）；再往下少一步 → 时间码归属不完整（capped true、至少一条孤儿）" {
  let base = mtc_layout(mtc_opts())
  let s = base.steps
  assert_true(s > 0L && s < mxf_max_steps, msg="attach steps=\{s}")
  // 恰满
  let o1 = mtc_opts()
  o1.budget = s
  let full = mtc_layout(o1)
  assert_eq(full.capped, false, msg="恰满不该 capped")
  assert_eq(full.tcs.length(), 3)
  for i in 0..<full.tcs.length() {
    assert_true(full.tcs[i].track >= 0, msg="tc\{i} 应已归属")
  }
  // 最后一步失败：capped，但时间码循环在 attach 前段，三条应已归属
  let o2 = mtc_opts()
  o2.budget = s - 1L
  let almost = mtc_layout(o2)
  assert_eq(almost.capped, true)
  assert_eq(almost.tcs.length(), 3)
  // 中途耗尽：逐步减少预算，找到时间码归属刚好不完整的点（至少一条孤儿），且该点一定 capped
  let mut orphan_at = -1L
  let mut k = s - 2L
  while k >= 0L && orphan_at < 0L {
    let o3 = mtc_opts()
    o3.budget = k
    let l = mtc_layout(o3)
    let mut orphans = 0
    for i in 0..<l.tcs.length() {
      if l.tcs[i].track < 0 {
        orphans = orphans + 1
      }
    }
    if orphans > 0 {
      orphan_at = k
      assert_eq(l.capped, true, msg="预算 \{k} 有孤儿必 capped")
      assert_true(orphans >= 1, msg="预算 \{k} 孤儿数=\{orphans}")
    }
    k = k - 1L
  }
  assert_true(orphan_at >= 0L, msg="总能找到归属不完整的预算点")
}

///|
test "tc 只解析不装配：tcs 三条都在、归属全空（track −1）、原值照存——证明归属是装配期做的，不是解析期" {
  let layout = mtc_parse_only(mtc_opts())
  assert_eq(layout.tcs.length(), 3)
  for i in 0..<layout.tcs.length() {
    assert_eq(layout.tcs[i].track, -1)
    assert_eq(layout.tcs[i].pkg.length(), 0)
  }
  assert_eq(layout.tcs[mtc_tc_idx(layout, 81)].start, Some(750L))
}

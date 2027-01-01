///|
// mxf_tc_public_test（黑盒）：MXF 头内已证时间码轨经公开 probe 进 Report / JSON / 文本（mxf_tc_api1）。
// 规范与规则同 mxf_tc_validate1（3875–3882 材料包 / 3932–3935 源包 / 7246 规则 2 / B.17）；接线只出 tc_good 且再核
// 可信包 / ECD 关联 / TrackID / 包内同号，旧 tmcd 五字段全 None，不拿首段冒充整轨；材料包在源包前、包内按引用顺序。
// 夹具：真实头 = mxf_op1a_file_test 的 ofb_file；内存头 = 本文件 mta_*（黑盒自带 Primer / 分区包，复用 mxf_test 的 mxft_* 基础件），
// UM 分配同 mxf_tc_multi1（MP 3 / SP 4；轨 60 / 61；序列 62 / 63；组件 MP 70 / SP 80·81·82；材料包第二轨 64 / 65 / 66）。
// 行为首败：原底（未接线）真实头只出 2 轨 → 第一条在原底可编译、必红（logs/10）。

///|
fn mta_dd(kind : String) -> Bytes {
  if kind == "tc" {
    mxft_ul("060e2b34040101010103020101000000")
  } else if kind == "picture" {
    mxft_ul("060e2b34010101020401010101010000")
  } else {
    mxft_ul("060e2b34010101020401010201010000")
  }
}

///|
fn mta_tc(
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
/// 截断（BER 按完整长声明、值末尾截 4 字节）。
fn mta_tc_trunc(um : Int32) -> Bytes {
  let key = Bytes::from_array([
    0x06, 0x0E, 0x2B, 0x34, 0x02, 0x53, 0x01, 0x01, 0x0D, 0x01, 0x01, 0x01, 0x01,
    0x01, 0x14, 0x00,
  ])
  let body = mxft_item(0x3C0A, mxft_um(um)) +
    mxft_item(0x0201, mta_dd("tc")) +
    mxft_item(0x0202, mxft_be(20, n=8)) +
    mxft_item(0x1501, mxft_be(750, n=8)) +
    mxft_item(0x1502, mxft_be(25, n=2)) +
    mxft_item(0x1503, Bytes::from_array([0]))
  key + mxft_ber(body.length()) + body[0:body.length() - 4].to_owned()
}

///|
/// Timeline Track；id < 0 不写 48.01；origin < 0 不写 4B.02。
fn mta_track(
  um : Int32,
  id : Int32,
  name : String,
  seq : Int32,
  origin~ : Int64,
) -> Bytes {
  let items : Array[Bytes] = [mxft_item(0x3C0A, mxft_um(um))]
  if id >= 0 {
    items.push(mxft_item(0x4801, mxft_be(id.to_int64(), n=4)))
  }
  items.push(mxft_item(0x4802, mta_text(name)))
  items.push(mxft_item(0x4B01, mxft_be(25, n=4) + mxft_be(1, n=4)))
  if origin >= 0L {
    items.push(mxft_item(0x4B02, mxft_be(origin, n=8)))
  }
  items.push(mxft_item(0x4803, mxft_um(seq)))
  mxft_set(0x3B, items)
}

///|
fn mta_text(s : String) -> Bytes {
  let out : Array[Byte] = []
  for cp in s {
    let c = cp.to_int()
    out.push(((c >> 8) & 0xFF).to_byte())
    out.push((c & 0xFF).to_byte())
  }
  Bytes::from_array(out)
}

///|
fn mta_seq(um : Int32, dd : Bytes, dur : Int64, comps : Array[Bytes]) -> Bytes {
  mxft_set(0x0F, [
    mxft_item(0x3C0A, mxft_um(um)),
    mxft_item(0x0201, dd),
    mxft_item(0x0202, mxft_be(dur, n=8)),
    mxft_item(0x1001, mxft_refs(comps)),
  ])
}

///|
fn mta_clip(um : Int32, src_pkg : Bytes, src_track : Int32) -> Bytes {
  mxft_set(0x11, [
    mxft_item(0x3C0A, mxft_um(um)),
    mxft_item(0x1201, mxft_be(0, n=8)),
    mxft_item(0x1101, src_pkg),
    mxft_item(0x1102, mxft_be(src_track.to_int64(), n=4)),
  ])
}

///|
/// Primer（黑盒自带；条目抄 mxf_wbtest 的 mxft_primer_all，UL 按 Annex H）。
fn mta_primer(drop_1502~ : Bool) -> Bytes {
  let entries : Array[(Int32, Bytes)] = []
  entries.push((0x3C0A, mxft_ul("060e2b34010101010101150200000000")))
  entries.push((0x3B03, mxft_ul("060e2b34010101020601010402010000")))
  entries.push((0x1901, mxft_ul("060e2b34010101020601010405010000")))
  entries.push((0x1902, mxft_ul("060e2b34010101020601010405020000")))
  entries.push((0x2701, mxft_ul("060e2b34010101020601010601000000")))
  entries.push((0x3F07, mxft_ul("060e2b34010101040103040400000000")))
  entries.push((0x4401, mxft_ul("060e2b34010101010101151000000000")))
  entries.push((0x4402, mxft_ul("060e2b34010101010103030201000000")))
  entries.push((0x4403, mxft_ul("060e2b34010101020601010406050000")))
  entries.push((0x4701, mxft_ul("060e2b34010101020601010402030000")))
  entries.push((0x3F01, mxft_ul("060e2b340101010406010104060b0000")))
  entries.push((0x4801, mxft_ul("060e2b34010101020107010100000000")))
  entries.push((0x4802, mxft_ul("060e2b34010101020107010201000000")))
  entries.push((0x4803, mxft_ul("060e2b34010101020601010402040000")))
  entries.push((0x4B01, mxft_ul("060e2b34010101020530040500000000")))
  entries.push((0x4B02, mxft_ul("060e2b34010101020702010301030000")))
  entries.push((0x0201, mxft_ul("060e2b34010101020407010000000000")))
  entries.push((0x0202, mxft_ul("060e2b34010101020702020101030000")))
  entries.push((0x1001, mxft_ul("060e2b34010101020601010406090000")))
  entries.push((0x1101, mxft_ul("060e2b34010101020601010301000000")))
  entries.push((0x1102, mxft_ul("060e2b34010101020601010302000000")))
  entries.push((0x1201, mxft_ul("060e2b34010101020702010301040000")))
  entries.push((0x1501, mxft_ul("060e2b34010101020702010301050000")))
  if !drop_1502 {
    entries.push((0x1502, mxft_ul("060e2b34010101020404010102060000")))
  }
  entries.push((0x1503, mxft_ul("060e2b34010101010404010105000000")))
  entries.push((0x3006, mxft_ul("060e2b34010101050601010305000000")))
  entries.push((0x3001, mxft_ul("060e2b34010101010406010100000000")))
  entries.push((0x3002, mxft_ul("060e2b34010101010406010200000000")))
  entries.push((0x3004, mxft_ul("060e2b34010101020601010401020000")))
  entries.push((0x3202, mxft_ul("060e2b34010101010401050201000000")))
  entries.push((0x3203, mxft_ul("060e2b34010101010401050202000000")))
  entries.push((0x3204, mxft_ul("060e2b34010101010401050107000000")))
  entries.push((0x3205, mxft_ul("060e2b34010101010401050108000000")))
  entries.push((0x3208, mxft_ul("060e2b3401010101040105010b000000")))
  entries.push((0x3209, mxft_ul("060e2b3401010101040105010c000000")))
  entries.push((0x3D01, mxft_ul("060e2b34010101040402030304000000")))
  entries.push((0x3D03, mxft_ul("060e2b34010101050402030101010000")))
  entries.push((0x3D07, mxft_ul("060e2b34010101050402010104000000")))
  entries.push((0x320C, mxft_ul("060e2b34010101010401030104000000")))
  let key = Bytes::from_array([
    0x06, 0x0E, 0x2B, 0x34, 0x02, 0x05, 0x01, 0x01, 0x0D, 0x01, 0x02, 0x01, 0x01,
    0x05, 0x01, 0x00,
  ])
  let mut body = mxft_be(entries.length().to_int64(), n=4) + mxft_be(18, n=4)
  for e in entries {
    body = body + mxft_be(e.0.to_int64(), n=2) + e.1
  }
  mxft_klv(key, body)
}

///|
/// 分区包（OP1a；HeaderByteCount = 头元数据实长）。
fn mta_partition(header_len~ : Int32) -> Bytes {
  let key = Bytes::from_array([
    0x06, 0x0E, 0x2B, 0x34, 0x02, 0x05, 0x01, 0x01, 0x0D, 0x01, 0x02, 0x01, 0x01,
    0x02, 0x04, 0x00,
  ])
  let value = mxft_be(1, n=2) +
    mxft_be(3, n=2) +
    mxft_be(1, n=4) +
    mxft_be(0, n=8) +
    mxft_be(0, n=8) +
    mxft_be(0x1234, n=8) +
    mxft_be(header_len.to_int64(), n=8) +
    mxft_be(0, n=8) +
    mxft_be(0, n=4) +
    mxft_be(0, n=8) +
    mxft_be(1, n=4) +
    mxft_ul("060e2b34040101010d01020101010900") +
    mxft_be(1, n=4) +
    mxft_be(16, n=4) +
    mxft_ul("060e2b34040101010d01030102060100")
  mxft_klv(key, value)
}

///|
/// 夹具旋钮。
struct MtaOpts {
  mut sp_refs : Array[Bytes]
  mut sp_physical : Array[Int32]
  mut mp_refs : Array[Bytes]
  mut sp_origin : Int64
  mut mp_origin : Int64
  mut sp_seq_dd : Bytes
  mut sp_seq_dur : Int64
  mut third : Bool
  mut trunc_um : Int32
  mut ecd_body : Int32
  mut drop_1502 : Bool
  mut mp_dup : Bool
  mut mp_dup_bad : Bool
  /// 源包第二条不同号时间码轨（UM 67 / TrackID 4 → 序列 68 → 组件 83）；集合物理写在 61 / 63 之前 = 与包引用顺序相反
  mut sp_dup : Bool
  mut sp_track_id : Int32
  mut mp_track_id : Int32
  /// 起始帧覆写（按组件 UM）
  mut starts : Array[(Int32, Int64)]
  /// Drop Frame 原字节覆写（按组件 UM）
  mut drops : Array[(Int32, Int32)]
}

///|
fn mta_opts() -> MtaOpts {
  {
    sp_refs: [mxft_um(80), mxft_um(81)],
    sp_physical: [81, 80],
    mp_refs: [mxft_um(70)],
    sp_origin: 0L,
    mp_origin: 0L,
    sp_seq_dd: mta_dd("tc"),
    sp_seq_dur: 50L,
    third: false,
    trunc_um: 0,
    ecd_body: 1,
    drop_1502: false,
    mp_dup: false,
    mp_dup_bad: false,
    sp_dup: false,
    sp_track_id: 1,
    mp_track_id: 1,
    starts: [],
    drops: [],
  }
}

///|
fn mta_start(o : MtaOpts, um : Int32, default~ : Int64) -> Int64 {
  let mut v = default
  for e in o.starts {
    let (u, s) = e
    if u == um {
      v = s
    }
  }
  v
}

///|
fn mta_drop(o : MtaOpts, um : Int32) -> Int32 {
  let mut v = 0
  for e in o.drops {
    let (u, d) = e
    if u == um {
      v = d
    }
  }
  v
}

///|
/// 源包时间码组件（按 sp_physical 顺序；截断的放元数据流最末）。
fn mta_sp_tc_set(o : MtaOpts, um : Int32) -> Bytes {
  let default = if um == 80 { 0L } else if um == 81 { 750L } else { 1400L }
  let dur = if um == 80 { 30L } else if um == 81 { 20L } else { 10L }
  mta_tc(
    um,
    mta_start(o, um, default~),
    25,
    mta_drop(o, um),
    dur,
    dd=mta_dd("tc"),
  )
}

///|
fn mta_meta(o : MtaOpts) -> Bytes {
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
  if o.mp_dup || o.mp_dup_bad {
    mp_tracks.push(mxft_um(64))
  }
  let mp = mxft_set(0x36, [
    mxft_item(0x3C0A, mxft_um(3)),
    mxft_item(0x4401, mxft_umid(10)),
    mxft_item(0x4402, mta_text("Material")),
    mxft_item(0x4403, mxft_refs(mp_tracks)),
  ])
  let mp_tc_track = mta_track(60, o.mp_track_id, "TC", 62, origin=o.mp_origin)
  let mp_tc_seq = mta_seq(62, mta_dd("tc"), 50L, o.mp_refs)
  let mp_tc = mta_tc(70, 0L, 25, 0, 50L, dd=mta_dd("tc"))
  let mp_tc2 = mta_tc(71, 500L, 25, 0, 10L, dd=mta_dd("tc"))
  // 材料包第二条时间码轨（TrackID 4 → 序列 65）：mp_dup = 完整的组件 66；mp_dup_bad = 组件截断（引用落空）
  let mp_tc_track2 = mta_track(64, 4, "TC2", 65, origin=0L)
  let mp_tc_seq2 = mta_seq(65, mta_dd("tc"), 50L, [mxft_um(66)])
  let mp_v_track = mta_track(6, 2, "Video", 8, origin=-1L)
  let mp_v_seq = mta_seq(8, mta_dd("picture"), 250L, [mxft_um(9)])
  let mp_v_clip = mta_clip(9, mxft_umid(20), 2)
  let mp_a_track = mta_track(7, 3, "Audio", 10, origin=-1L)
  let mp_a_seq = mta_seq(10, mta_dd("sound"), 480000L, [mxft_um(11)])
  let mp_a_clip = mta_clip(11, mxft_umid(20), 3)
  // 源包 Tracks 批（= 包内引用顺序）：sp_dup 时为 [61（TrackID 1）, 67（TrackID 4）, 12, 13]
  let sp_track_list : Array[Bytes] = [mxft_um(61)]
  if o.sp_dup {
    sp_track_list.push(mxft_um(67))
  }
  sp_track_list.push(mxft_um(12))
  sp_track_list.push(mxft_um(13))
  let sp = mxft_set(0x37, [
    mxft_item(0x3C0A, mxft_um(4)),
    mxft_item(0x4401, mxft_umid(20)),
    mxft_item(0x4403, mxft_refs(sp_track_list)),
    mxft_item(0x4701, mxft_um(32)),
  ])
  let sp_tc_track = mta_track(61, o.sp_track_id, "TC", 63, origin=o.sp_origin)
  let sp_tc_seq = mta_seq(63, o.sp_seq_dd, o.sp_seq_dur, o.sp_refs)
  // 源包第二条时间码轨：TrackID 4 → 序列 68 → 组件 83（start 300 / 时长 20；序列时长 20）
  let sp_tc_track2 = mta_track(67, 4, "TC2", 68, origin=0L)
  let sp_tc_seq2 = mta_seq(68, mta_dd("tc"), 20L, [mxft_um(83)])
  let sp_tc_83 = mta_tc(83, 300L, 25, 0, 20L, dd=mta_dd("tc"))
  let sp_tc_sets : Array[Bytes] = []
  for um in o.sp_physical {
    if um == o.trunc_um {
      sp_tc_sets.push(mta_tc_trunc(um))
    } else {
      sp_tc_sets.push(mta_sp_tc_set(o, um))
    }
  }
  let sp_v_track = mta_track(12, 2, "Video", 14, origin=-1L)
  let sp_v_seq = mta_seq(14, mta_dd("picture"), 250L, [mxft_um(15)])
  let sp_v_clip = mta_clip(15, Bytes::make(32, b'\x00'), 0)
  let sp_a_track = mta_track(13, 3, "Audio", 16, origin=-1L)
  let sp_a_seq = mta_seq(16, mta_dd("sound"), 480000L, [mxft_um(17)])
  let sp_a_clip = mta_clip(17, Bytes::make(32, b'\x00'), 0)
  let multi = mxft_set(0x44, [
    mxft_item(0x3C0A, mxft_um(32)),
    mxft_item(0x3F01, mxft_refs([mxft_um(30), mxft_um(31)])),
  ])
  let cdci = mxft_set(0x28, [
    mxft_item(0x3C0A, mxft_um(30)),
    mxft_item(0x3006, mxft_be(2, n=4)),
    mxft_item(0x3001, mxft_be(25, n=4) + mxft_be(1, n=4)),
    mxft_item(0x3002, mxft_be(250, n=8)),
    mxft_item(0x3004, mxft_ul("060e2b34040101010d01030102010100")),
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
    mxft_item(0x3004, mxft_ul("060e2b34040101010d01030102060100")),
    mxft_item(0x3D03, mxft_be(48000, n=4) + mxft_be(1, n=4)),
    mxft_item(0x3D07, mxft_be(2, n=4)),
    mxft_item(0x3D01, mxft_be(16, n=4)),
  ])
  let ecd = mxft_set(0x23, [
    mxft_item(0x3C0A, mxft_um(5)),
    mxft_item(0x2701, mxft_umid(20)),
    mxft_item(0x3F07, mxft_be(o.ecd_body.to_int64(), n=4)),
  ])
  let mut meta = mta_primer(drop_1502=o.drop_1502) +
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
  if o.mp_dup {
    meta = meta +
      mp_tc_track2 +
      mp_tc_seq2 +
      mta_tc(66, 100L, 25, 0, 50L, dd=mta_dd("tc"))
  }
  if o.mp_dup_bad {
    // 第二轨的组件截断：集合放到元数据流最末（放中间会把后面的集合一起带丢）
    meta = meta + mp_tc_track2 + mp_tc_seq2
  }
  meta = meta + mp_v_clip + mp_a_clip
  // sp_dup：第二轨的集合物理写在第一轨之前（与包引用顺序相反）
  if o.sp_dup {
    meta = meta + sp_tc_track2 + sp_tc_seq2 + sp_tc_83
  }
  meta = meta +
    sp +
    sp_tc_track +
    sp_v_track +
    sp_a_track +
    sp_tc_seq +
    sp_v_seq +
    sp_a_seq
  for s in sp_tc_sets {
    let is_trunc = o.trunc_um != 0 && s == mta_tc_trunc(o.trunc_um)
    if !is_trunc {
      meta = meta + s
    }
  }
  meta = meta + sp_v_clip + sp_a_clip + multi + cdci + wave + ecd
  if o.third {
    meta = meta + mta_sp_tc_set(o, 82)
  }
  for s in sp_tc_sets {
    if o.trunc_um != 0 && s == mta_tc_trunc(o.trunc_um) {
      meta = meta + s
    }
  }
  if o.mp_dup_bad {
    meta = meta + mta_tc_trunc(66)
  }
  meta
}

///|
fn mta_file(o : MtaOpts) -> Bytes {
  let meta = mta_meta(o)
  mta_partition(header_len=meta.length()) + meta + Bytes::make(4096, 0xFF)
}

///|
/// 独立新解析对象（每次 probe 内部自己解析 + 装配一次）。
async fn mta_probe(data : Bytes) -> @moodiainfo.Report {
  @moodiainfo.probe(@moodiainfo.memory_reader(data))
}

///|
fn mta_tcs(r : @moodiainfo.Report) -> Array[@moodiainfo.TimecodeTrack] {
  let out : Array[@moodiainfo.TimecodeTrack] = []
  for t in r.tracks {
    match t {
      @moodiainfo.Track::Timecode(v) => out.push(v)
      _ => ()
    }
  }
  out
}

///|
async test "tc 公开首败（原底可编译）：真实头经 probe 应有 4 条轨，其中 2 条时间码（材料包 + 源包，TrackID 都是 1）" {
  let r = ofb_probe(ofb_file())
  let mut tc = 0
  for t in r.tracks {
    match t {
      @moodiainfo.Track::Timecode(_) => tc = tc + 1
      _ => ()
    }
  }
  assert_eq((r.tracks.length(), tc), (4, 2))
}

///|
async test "tc 公开·真实头：音视频之后追加 2 条时间码轨——材料包在前、源包在后；TrackID 都 1、codec mxf_tc、codec_id = 时间码 Data Definition UL、tmcd 五项全 None；mxf：角色 / 包 Instance UID（点分大写、两包不同）/ 25/1 / Origin 0 / 一段 0·25·不丢帧·50；音视频与文件级事实不变" {
  let r = ofb_probe(ofb_file())
  let (vs, as_) = ofb_split(r)
  assert_eq((r.tracks.length(), vs.length(), as_.length()), (4, 1, 1))
  // 音视频在前：轨 0 视频、轨 1 音频、轨 2 / 3 时间码
  match r.tracks[0] {
    @moodiainfo.Track::Video(_) => ()
    _ => fail("轨 0 应是视频")
  }
  match r.tracks[1] {
    @moodiainfo.Track::Audio(_) => ()
    _ => fail("轨 1 应是音频")
  }
  assert_eq((r.file_size, r.container), (6400L, @moodiainfo.Container::Mxf))
  let a = as_[0]
  assert_eq(
    (a.id, a.channels, a.sample_rate, a.bit_depth, a.codec),
    (3, Some(2), Some(48000), Some(16), Some("pcm")),
  )
  let tcs = mta_tcs(r)
  assert_eq(tcs.length(), 2)
  for i in 0..<2 {
    let t = tcs[i]
    assert_eq(
      (
        t.id,
        t.codec,
        t.start_frame,
        t.timescale,
        t.frame_duration,
        t.frame_count,
        t.flags,
      ),
      (1, Some("mxf_tc"), None, None, None, None, None),
    )
    assert_eq(
      t.codec_id,
      Some("06.0E.2B.34.04.01.01.01.01.03.02.01.01.00.00.00"),
    )
    assert_eq(
      (t.duration, t.playback_duration, t.bitrate, t.title),
      (None, None, None, None),
    )
    let m = match t.mxf {
      Some(m) => m
      None => fail("MXF 时间码轨必须有 mxf")
    }
    assert_eq(m.package_role, if i == 0 { "material" } else { "source" })
    // 16 字节点分大写：47 字符、全大写十六进制与点
    assert_eq(m.package_instance_uid.length(), 47)
    assert_true(m.package_instance_uid.to_upper() == m.package_instance_uid)
    assert_eq((m.edit_rate.num, m.edit_rate.den, m.origin), (25L, 1L, Some(0L)))
    assert_eq(m.segments.length(), 1)
    let s = m.segments[0]
    assert_eq(
      (s.start_frame, s.base, s.drop_frame, s.duration_units),
      (0L, 25, false, 50L),
    )
  }
  match tcs[0].mxf {
    Some(m0) =>
      match tcs[1].mxf {
        Some(m1) =>
          assert_true(
            m0.package_instance_uid != m1.package_instance_uid,
            msg="两包 Instance UID 必须不同",
          )
        None => fail("源包轨缺 mxf")
      }
    None => fail("材料包轨缺 mxf")
  }
  // 文件级事实不变：真实头音视频序列时长 50 帧 / Edit Rate 25/1 = 2 s（时间码轨不进 longest）
  match r.duration {
    Some(d) =>
      assert_true(
        d.units == 2L * d.timescale,
        msg="duration \{d.units}/\{d.timescale}",
      )
    None => fail("总时长应存在")
  }
}

///|
async test "tc 公开·JSON：schema 1.1（时间码结构不变，公共键多了 created / modified）；时间码轨 kind timecode 带 mxf 子对象（分数编辑率、段数组）；整数走无损数字字面——起始帧 2^53+1 与 −1 原样" {
  let big = 9007199254740993L
  let o = mta_opts()
  o.starts = [(80, big), (81, -1L)]
  o.drops = [(81, 1)]
  let r = mta_probe(mta_file(o))
  let text = r.to_json_string()
  assert_true(
    text.contains("\"schema_version\": \"1.1\""),
    msg="schema 候选 0.5",
  )
  assert_true(
    text.contains("\"package_role\": \"material\"") &&
    text.contains("\"package_role\": \"source\""),
  )
  assert_true(text.contains("\"codec\": \"mxf_tc\""))
  assert_true(
    text.contains("\"edit_rate\": {") &&
    text.contains("\"num\": 25") &&
    text.contains("\"den\": 1"),
  )
  assert_true(text.contains("\"origin\": 0"))
  assert_true(
    text.contains("\"start_frame\": 9007199254740993"),
    msg="超 2^53 原数字字面",
  )
  assert_true(text.contains("\"start_frame\": -1"))
  assert_true(
    text.contains("\"drop_frame\": true") &&
    text.contains("\"drop_frame\": false"),
  )
  assert_true(
    text.contains("\"duration_units\": 30") &&
    text.contains("\"duration_units\": 20"),
  )
  // 旧 tmcd 五项对 MXF 全 null
  let fields = jsonb_fields(text)
  match fields.get("tracks") {
    Some(@json.Json::Array(tracks)) => {
      assert_eq(tracks.length(), 4)
      for i in [2, 3] {
        guard tracks[i] is @json.Json::Object(o2) else {
          fail("轨应为对象")
        }
        assert_eq(jsonb_int(o2, "kind"), -1.0, msg="kind 不是数字")
        assert_true(o2.get("start_frame") is Some(@json.Json::Null))
        assert_true(o2.get("flags") is Some(@json.Json::Null))
        assert_true(o2.get("mxf") is Some(@json.Json::Object(_)))
      }
    }
    _ => fail("tracks 应是数组")
  }
}

///|
async test "tc 公开·多段：反物理顺序（物理 B→A、引用 A→B）→ 段按引用顺序 A(0·30) B(750·20)；三段 → 三段；源包非零 Origin = 5 原样；源包轨 TrackID 同号不合并" {
  let o = mta_opts()
  o.sp_origin = 5L
  let r = mta_probe(mta_file(o))
  let tcs = mta_tcs(r)
  assert_eq(tcs.length(), 2)
  let sp = tcs[1]
  let m = sp.mxf.unwrap()
  assert_eq((m.origin, m.segments.length()), (Some(5L), 2))
  assert_eq(
    (m.segments[0].start_frame, m.segments[0].duration_units),
    (0L, 30L),
  )
  assert_eq(
    (m.segments[1].start_frame, m.segments[1].duration_units),
    (750L, 20L),
  )
  // 三段
  let o3 = mta_opts()
  o3.sp_refs = [mxft_um(80), mxft_um(81), mxft_um(82)]
  o3.sp_physical = [81, 80]
  o3.sp_seq_dur = 60L
  o3.third = true
  let r3 = mta_probe(mta_file(o3))
  let m3 = mta_tcs(r3)[1].mxf.unwrap()
  assert_eq(m3.segments.length(), 3)
  assert_eq(
    (m3.segments[2].start_frame, m3.segments[2].duration_units),
    (1400L, 10L),
  )
}

///|
async test "tc 公开·半坏 / 全坏：源包 B 截断 → 只出材料包时间码；Primer 去 15.02 → 两轨都坏 → 不出时间码；音视频照常" {
  let o = mta_opts()
  o.trunc_um = 81
  let r = mta_probe(mta_file(o))
  let (vs, as_) = ofb_split(r)
  assert_eq(
    (r.tracks.length(), vs.length(), as_.length(), mta_tcs(r).length()),
    (3, 1, 1, 1),
  )
  assert_eq(mta_tcs(r)[0].mxf.unwrap().package_role, "material")
  let bad = mta_opts()
  bad.drop_1502 = true
  let rb = mta_probe(mta_file(bad))
  let (vb, ab) = ofb_split(rb)
  assert_eq(
    (rb.tracks.length(), vb.length(), ab.length(), mta_tcs(rb).length()),
    (2, 1, 1, 0),
  )
  // 材料包 Origin = 7（违规输入）→ 材料包时间码不出；源包序列 Data Definition 写成 Picture → 源包时间码不出
  let mo = mta_opts()
  mo.mp_origin = 7L
  let rmo = mta_probe(mta_file(mo))
  let tmo = mta_tcs(rmo)
  assert_eq(tmo.length(), 1, msg="tracks=\{rmo.tracks.length()}")
  assert_eq(tmo[0].mxf.unwrap().package_role, "source")
  let sd = mta_opts()
  sd.sp_seq_dd = mta_dd("picture")
  let rsd = mta_probe(mta_file(sd))
  let tsd = mta_tcs(rsd)
  assert_eq(tsd.length(), 1, msg="tracks=\{rsd.tracks.length()}")
  assert_eq(tsd[0].mxf.unwrap().package_role, "material")
}

///|
async test "tc 公开·重复跨包 / 材料包多段 / 材料包两条时间码轨：跨包引用 → 两轨都不出；材料包多段 → 材料包不出、源包照出；材料包第二条完整时间码轨 → 两条都不出、源包照出" {
  let o = mta_opts()
  o.sp_refs = [mxft_um(80), mxft_um(70)]
  let r = mta_probe(mta_file(o))
  assert_eq(mta_tcs(r).length(), 0, msg="跨包重复引用")
  let multi = mta_opts()
  multi.mp_refs = [mxft_um(70), mxft_um(71)]
  let rm = mta_probe(mta_file(multi))
  assert_eq(
    (mta_tcs(rm).length(), mta_tcs(rm)[0].mxf.unwrap().package_role),
    (1, "source"),
  )
  let dup = mta_opts()
  dup.mp_dup = true
  let rd = mta_probe(mta_file(dup))
  assert_eq(
    (mta_tcs(rd).length(), mta_tcs(rd)[0].mxf.unwrap().package_role),
    (1, "source"),
  )
}

///|
async test "tc 公开·材料包第二条序列声明是时间码但组件截断（引用落空）：构成歧义 → 该包时间码一条都不出，独立源包照出" {
  // 原底观察（接线初版，logs/21 之前）：第二条因组件全失不进 tc_good，第一条被照出——无依据：3875 行材料包至多一条，
  // 第二轨序列 02.01 已明示时间码即歧义；按保守裁定改为该包不出、源包照出
  let o = mta_opts()
  o.mp_dup_bad = true
  let r = mta_probe(mta_file(o))
  let (vs, as_) = ofb_split(r)
  let tcs = mta_tcs(r)
  assert_eq(
    (r.tracks.length(), vs.length(), as_.length(), tcs.length()),
    (3, 1, 1, 1),
  )
  assert_eq(tcs[0].mxf.unwrap().package_role, "source")
}

///|
async test "tc 公开·包内引用顺序：源包两条不同号时间码轨（TrackID 1 → 4），集合物理顺序与包引用顺序相反 → 按包引用顺序出（1 先 4 后），tc_good 的解析先后不作数" {
  let o = mta_opts()
  o.sp_dup = true
  let r = mta_probe(mta_file(o))
  let tcs = mta_tcs(r)
  assert_eq(tcs.length(), 3, msg="材料包 1 + 源包 2")
  assert_eq((tcs[0].mxf.unwrap().package_role, tcs[0].id), ("material", 1))
  assert_eq(
    (
      tcs[1].id,
      tcs[1].mxf.unwrap().package_role,
      tcs[1].mxf.unwrap().segments.length(),
    ),
    (1, "source", 2),
  )
  assert_eq((tcs[2].id, tcs[2].mxf.unwrap().package_role), (4, "source"))
  let s2 = tcs[2].mxf.unwrap().segments[0]
  assert_eq((s2.start_frame, s2.duration_units), (300L, 20L))
  // 两源包轨的包 Instance UID 相同（同包）、与材料包不同
  assert_eq(
    tcs[1].mxf.unwrap().package_instance_uid,
    tcs[2].mxf.unwrap().package_instance_uid,
  )
  assert_true(
    tcs[0].mxf.unwrap().package_instance_uid !=
    tcs[1].mxf.unwrap().package_instance_uid,
  )
}

///|
async test "tc 公开·包内同号：材料包时间码轨 TrackID = 2（撞视频轨）→ 材料包时间码不出、视频照出 id 2；源包时间码轨 TrackID = 3（撞音频轨）→ 时间码不出（音频按既有同包同号规则本就不出）；跨包同号（都 1）保留" {
  let o1 = mta_opts()
  o1.mp_track_id = 2
  let r1 = mta_probe(mta_file(o1))
  let (vs1, _) = ofb_split(r1)
  let t1 = mta_tcs(r1)
  assert_eq(
    (r1.tracks.length(), vs1.length(), t1.length()),
    (3, 1, 1),
    msg="撞视频轨号：tracks=\{r1.tracks.length()} video=\{vs1.length()} tc=\{t1.length()}",
  )
  assert_eq(vs1[0].id, 2, msg="视频照出 id 2")
  assert_eq(t1[0].mxf.unwrap().package_role, "source")
  // 源包时间码轨 TrackID = 3（撞音频轨）：源包内两条轨同号 → 既有规则（mxf_wbtest「同包重复轨号 → 描述符歧义不关联」）
  // 本来就不出该音频轨；时间码同样不出；视频（id 2）不受影响。材料包时间码照出。这是既有音视频规则，接线不改变它。
  let o2 = mta_opts()
  o2.sp_track_id = 3
  let r2 = mta_probe(mta_file(o2))
  let (vs2, as2) = ofb_split(r2)
  let t2 = mta_tcs(r2)
  assert_eq(
    (r2.tracks.length(), vs2.length(), as2.length(), t2.length()),
    (2, 1, 0, 1),
    msg="源包撞音频轨号：tracks=\{r2.tracks.length()} video=\{vs2.length()} audio=\{as2.length()} tc=\{t2.length()}",
  )
  assert_eq(t2[0].mxf.unwrap().package_role, "material")
  // 跨包同号：两包的 TrackID 都是 1 → 都保留（真实头 / 默认夹具已证）
  let r3 = mta_probe(mta_file(mta_opts()))
  assert_eq(
    (mta_tcs(r3).length(), mta_tcs(r3)[0].id, mta_tcs(r3)[1].id),
    (2, 1, 1),
  )
}

///|
async test "tc 公开·ECD 外部本质（BodySID 0）：源包时间码不出，材料包时间码照出（可信集合里有）；音视频因外部本质不出" {
  let o = mta_opts()
  o.ecd_body = 0
  let r = mta_probe(mta_file(o))
  let tcs = mta_tcs(r)
  assert_eq(
    (r.tracks.length(), tcs.length(), tcs[0].mxf.unwrap().package_role),
    (1, 1, "material"),
  )
}

///|
async test "tc 公开·TrackID 缺失 / 0：源包时间码轨没写 48.01 或写 0 → 不出（材料包照出）" {
  let miss = mta_opts()
  miss.sp_track_id = -1
  let r1 = mta_probe(mta_file(miss))
  assert_eq(
    (mta_tcs(r1).length(), mta_tcs(r1)[0].mxf.unwrap().package_role),
    (1, "material"),
  )
  let zero = mta_opts()
  zero.sp_track_id = 0
  let r2 = mta_probe(mta_file(zero))
  assert_eq(mta_tcs(r2).length(), 1)
}

///|
async test "tc 公开·没有时间码轨的 MXF（mxf_test 夹具）：轨数不变、没有 timecode" {
  let r = @moodiainfo.probe(@moodiainfo.memory_reader(mxft_file()))
  assert_eq((r.tracks.length(), mta_tcs(r).length()), (2, 0))
}

///|
test "tc 公开·MP4 tmcd 原例：mxf 为 None → JSON 不出现 mxf 键，既有键与值原样" {
  let t : @moodiainfo.TimecodeTrack = {
    id: 5,
    codec: Some("tmcd"),
    codec_id: Some("tmcd"),
    title: None,
    language: None,
    duration: None,
    playback_duration: None,
    bitrate: None,
    start_frame: Some(0),
    timescale: Some(30000L),
    frame_duration: Some(1001),
    frame_count: Some(150),
    flags: Some(0),
    mxf: None,
    created: None,
    modified: None,
  }
  let json = ToJson::to_json(t).stringify(indent=0)
  assert_eq(
    json, "{\"kind\":\"timecode\",\"id\":5,\"codec\":\"tmcd\",\"codec_id\":\"tmcd\",\"title\":null,\"language\":null,\"duration\":null,\"playback_duration\":null,\"bitrate\":null,\"created\":null,\"modified\":null,\"start_frame\":0,\"timescale\":30000,\"frame_duration\":1001,\"frame_count\":150,\"flags\":0}",
  )
}

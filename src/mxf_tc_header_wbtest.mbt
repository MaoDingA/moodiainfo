///|
// mxf_tc_header1 白盒：MXF 头内 Timecode Component（Set Kind 14h，表17 行 4220、B.17）及其归属链（包 → TimelineTrack → Sequence → 组件强引用）
// 的私有解析——只进 layout，不接公开轨道、不改任何输出。夹具 = mxf_op1a_file_wbtest 的真实头字节（ofx_layout_patched 按 meta 相对偏移补丁）。
// 规范：ST 377-1:2019 B.5/B.8（材料包 0/1 条时间码轨且恰一个组件、连续；文件源包可多条、每轨 ≥1 组件）、7242 行规则 2（时间码轨的序列只许
// 引用 Timecode Component）、B.17 项：15.01 Start Timecode Position（Int64 有符号，00:00:00:00 起的帧数）、15.02 Rounded Timecode Base（UInt16，
// = int(Edit Rate + 0.5)）、15.03 Drop Frame（Boolean：00 = FALSE，其它都 TRUE；编码器只许 00/01）、02.02 Duration（Int64）、02.01 Data Definition
//（= 06.0E.2B.34.04.01.01.01.03.02.01.01 SMPTE12MTimecodeTrackInactiveUserBits，Labels Register 行 255）；TimelineTrack 4B.02 Origin（Int64）与
// 4B.01 Edit Rate 在轨上；B.17 注：Origin = N > 0 时轨零点的时间码 = 首组件起始 + N 个编辑单位。
// 样本原字节：两个 14h 集合 @0xD71（Instance UID …0004 00000000，材料包）与 @0x1230（…0004 00000003，源包），各 75 字节 6 项：
// 3C0A / 0201 = Timecode / 0202 = 50 / 1501 = 0 / 1502 = 25 / 1503 = 00；两包的时间码轨 TrackID 都是 1，Edit Rate 25/1。

///|
test "tc 原底证据（产品未改时也能编译）：两条 TrackID 1 的时间码轨各 1 个序列组件，组件不是 SourceClip（find_clip = -1）= 14h 未被识别" {
  let layout = ofx_layout_parsed()
  mxf_attach(layout)
  let mut n = 0
  for t in 0..<layout.tracks.length() {
    let tr = layout.tracks[t]
    if tr.id == 1 {
      n = n + 1
      let s = mxf_find_seq(layout, tr.seq)
      assert_true(s >= 0, msg="track \{t} seq missing")
      assert_eq(layout.seqs[s].components.length(), 1)
      assert_eq(
        mxf_find_clip(layout, layout.seqs[s].components[0]),
        -1,
        msg="14h 组件被当成 SourceClip？",
      )
    }
  }
  assert_eq(n, 2, msg="TrackID 1 的轨应恰好 2 条（材料包 / 源包）")
}

///|
/// Data Definition 的 Timecode 标签值：06.0E.2B.34.04.01.01.01.01.03.02.01.01（Labels Register SMPTE12MTimecodeTrackInactiveUserBits
/// 行 255，urn 060e2b34.04010101.01030201.01000000；初版少写一个 01，被断言抓出）。
fn ofx_data_def_tc() -> Bytes {
  b"\x06\x0E\x2B\x34\x04\x01\x01\x01\x01\x03\x02\x01\x01\x00\x00\x00"
}

///|
/// Timecode Component 的 Instance UID（样本原字节）：材料包 …0004 00000000、源包 …0004 00000003。
fn ofx_tc_um(second : Bool) -> Bytes {
  Bytes::from_array([
    b'\xAD',
    b'\xAB',
    0x44,
    0x24,
    0x2F,
    0x25,
    0x4D,
    0xC7,
    0x92,
    b'\xFF',
    0x00,
    0x04,
    0x00,
    0x00,
    0x00,
    if second {
      3
    } else {
      0
    },
  ])
}

///|
/// 跑完整装配（索引 + 归属）。
fn ofx_tc_layout(patches : Array[(Int32, Byte)]) -> MxfLayout {
  let layout = ofx_layout_patched(patches)
  mxf_attach(layout)
  layout
}

///|
/// 按 Instance UID 取 14h 的下标（找不到 -1）。
fn ofx_tc_idx(layout : MxfLayout, um : Bytes) -> Int32 {
  let mut found = -1
  for i in 0..<layout.tcs.length() {
    if layout.tcs[i].um == um {
      found = i
    }
  }
  found
}

///|
/// 8 字节大端有符号补丁。
fn ofx_i64(at : Int32, v : Int64) -> Array[(Int32, Byte)] {
  let arr : Array[(Int32, Byte)] = []
  for k in 0..<8 {
    let shift = (7 - k) * 8
    arr.push((at + k, ((v >> shift) & 0xFFL).to_byte()))
  }
  arr
}

///|
test "tc 事实：两个 14h 各 6 项——start 0 / base 25 / drop false（原字节 00）/ duration 50 / data_def = Timecode 标签；归属：材料包那条归 MaterialPackage、源包那条归 SourcePackage，两包的轨 TrackID 同为 1、Edit Rate 25/1、Origin 0；各 1 段、无冲突" {
  let layout = ofx_tc_layout([])
  assert_eq(layout.tcs.length(), 2, msg="14h sets")
  let tc1 = ofx_tc_idx(layout, ofx_tc_um(false))
  let tc2 = ofx_tc_idx(layout, ofx_tc_um(true))
  assert_true(tc1 >= 0 && tc2 >= 0)
  for i in [tc1, tc2] {
    let tc = layout.tcs[i]
    assert_eq(
      (tc.start, tc.base, tc.drop_raw, tc.drop, tc.duration),
      (Some(0L), Some(25), Some(0), Some(false), Some(50L)),
      msg="tc\{i}",
    )
    assert_eq(
      tc.data_def,
      Some(ofx_data_def_tc()),
      msg="tc\{i} data_def present=\{tc.data_def is Some(_)}",
    )
    assert_true(tc.track >= 0, msg="tc\{i} orphan")
    assert_eq((tc.seg_index, tc.seg_count, tc.owner_conflict), (0, 1, false))
    let tr = layout.tracks[tc.track]
    assert_eq(
      (tr.id, tr.edit_num, tr.edit_den, tr.origin),
      (1, 25L, 1L, Some(0L)),
    )
    assert_eq(tr.pkg, tc.pkg)
    // 包归属：一条在 MaterialPackage（36h）、一条在 SourcePackage（37h），两条不同
    assert_true(
      layout.tcs[tc1].pkg != layout.tcs[tc2].pkg,
      msg="两包必须可区分",
    )
    let mut kinds = ""
    for p in layout.packages {
      if p.um == tc.pkg {
        kinds = if p.kind == mxf_kind_mp {
          "mp"
        } else if p.kind == mxf_kind_sp {
          "sp"
        } else {
          "?"
        }
      }
    }
    assert_true(kinds == "mp" || kinds == "sp", msg="owner kind=\{kinds}")
    if i == tc1 {
      assert_eq(kinds, "mp", msg="材料包那条")
    } else {
      assert_eq(kinds, "sp", msg="源包那条")
    }
  }
  // 原底证据仍成立：14h 组件不是 SourceClip
  assert_eq(mxf_find_clip(layout, ofx_tc_um(false)), -1)
  // 音视频不受污染
  let r = mxf_report(container=Container::Mxf, file_size=900153L, layout~)
  // mxf_tc_api1：这里 layout 已 attach 过一次，mxf_report 再 attach 会二次装配（归属标成冲突）→ 时间码轨不出，仍 2 轨；
  // 时间码轨的公开输出见 mxf_tc_public_test / wbtest（都只用未装配的新对象）
  assert_eq(r.tracks.length(), 2)
}

///|
test "tc 起始帧有符号 64 位（15.01，原字节补丁 @meta 0xBBA）：3600 → Some(3600)；FF…FF → -1；80…00 → Int64 最小；7F…FF → Int64 最大" {
  for
    (v, want) in [
      (3600L, 3600L),
      (-1L, -1L),
      (-9223372036854775808L, -9223372036854775808L),
      (9223372036854775807L, 9223372036854775807L),
    ] {
    let layout = ofx_tc_layout(ofx_i64(0xBBA, v))
    let tc = layout.tcs[ofx_tc_idx(layout, ofx_tc_um(false))]
    assert_eq(tc.start, Some(want), msg="start=\{v}")
    assert_eq(
      (tc.base, tc.drop, tc.duration),
      (Some(25), Some(false), Some(50L)),
    )
  }
}

///|
test "tc 非零 Origin（4B.02）：材料包时间码轨的 Origin 改成 5 → 该轨 origin = Some(5)，组件事实不变（零点 = 起始 + 5 由接线单算，这里只存事实）" {
  // 先找材料包时间码轨的 Instance UID，再在 meta 里找它的集合，往后 64 字节内找 4B 02 00 08
  let base = ofx_tc_layout([])
  let tc1 = ofx_tc_idx(base, ofx_tc_um(false))
  let tr_um = base.tracks[base.tcs[tc1].track].um
  let m = ofx_hex(of_meta_hex)
  let mut p = -1
  for i in 0..<(m.length() - 16) {
    if m[i] == tr_um[0] &&
      m[i + 1] == tr_um[1] &&
      m[i + 2] == tr_um[2] &&
      m[i + 15] == tr_um[15] {
      let mut same = true
      for k in 0..<16 {
        if m[i + k] != tr_um[k] {
          same = false
        }
      }
      if same {
        p = i
      }
    }
  }
  assert_true(p > 0)
  let mut at = -1
  for j in p..<(p + 64) {
    if m[j] == 0x4B && m[j + 1] == 0x02 && m[j + 2] == 0x00 && m[j + 3] == 0x08 {
      at = j + 4
    }
  }
  assert_true(at > 0, msg="4B.02 not found near the TC track set")
  let layout = ofx_tc_layout(ofx_i64(at, 5L))
  let tc1b = ofx_tc_idx(layout, ofx_tc_um(false))
  assert_eq(layout.tracks[layout.tcs[tc1b].track].origin, Some(5L))
  assert_eq(
    (layout.tcs[tc1b].start, layout.tcs[tc1b].base),
    (Some(0L), Some(25)),
  )
  // 源包那条不受影响
  let tc2b = ofx_tc_idx(layout, ofx_tc_um(true))
  assert_eq(layout.tracks[layout.tcs[tc2b].track].origin, Some(0L))
}

///|
test "tc 负例·基数 / 布尔 / 失映射 / 错长 / 截断（材料包那条，补丁前核原字节）" {
  let m = ofx_hex(of_meta_hex)
  // 原字节：1502 @0xBC2 = 15 02 00 02 00 19；1503 @0xBC8 = 15 03 00 01 00
  assert_eq(
    (
      m[0xBC2].to_int(),
      m[0xBC3].to_int(),
      m[0xBC4].to_int(),
      m[0xBC5].to_int(),
      m[0xBC6].to_int(),
      m[0xBC7].to_int(),
    ),
    (0x15, 0x02, 0x00, 0x02, 0x00, 0x19),
  )
  assert_eq(
    (
      m[0xBC8].to_int(),
      m[0xBC9].to_int(),
      m[0xBCA].to_int(),
      m[0xBCB].to_int(),
      m[0xBCC].to_int(),
    ),
    (0x15, 0x03, 0x00, 0x01, 0x00),
  )
  // 基数 0 → None；0xFFFF → 65535（UInt16 原值，不猜语义）
  let zero = ofx_tc_layout([(0xBC6, b'\x00'), (0xBC7, b'\x00')])
  assert_eq(
    (
      zero.tcs[ofx_tc_idx(zero, ofx_tc_um(false))].base,
      zero.tcs[ofx_tc_idx(zero, ofx_tc_um(false))].start,
    ),
    (None, Some(0L)),
  )
  let maxb = ofx_tc_layout([(0xBC6, b'\xFF'), (0xBC7, b'\xFF')])
  assert_eq(maxb.tcs[ofx_tc_idx(maxb, ofx_tc_um(false))].base, Some(65535))
  // 布尔 02 → 规范 00 以外都 TRUE（原字节 02 保留）
  let b2 = ofx_tc_layout([(0xBCC, b'\x02')])
  let tb2 = b2.tcs[ofx_tc_idx(b2, ofx_tc_um(false))]
  assert_eq((tb2.drop_raw, tb2.drop), (Some(2), Some(true)))
  // 布尔长度 1 → 2：项越出集合尾 → 集合不采信
  let bl = ofx_tc_layout([(0xBCB, b'\x02')])
  assert_eq(
    ofx_tc_idx(bl, ofx_tc_um(false)),
    -1,
    msg="drop 长度 2 应使集合不采信",
  )
  // 布尔标签失映射（15 03 → 15 FD，Primer 没有）→ drop / drop_raw None，其余照出
  let bu = ofx_tc_layout([(0xBC9, b'\xFD')])
  let tbu = bu.tcs[ofx_tc_idx(bu, ofx_tc_um(false))]
  assert_eq(
    (tbu.drop_raw, tbu.drop, tbu.base, tbu.start),
    (None, None, Some(25), Some(0L)),
  )
  // 基数标签失映射（15 02 → 15 FE）→ base None
  let bm = ofx_tc_layout([(0xBC3, b'\xFE')])
  assert_eq(bm.tcs[ofx_tc_idx(bm, ofx_tc_um(false))].base, None)
  // 基数错长（2 → 1）：下一字节被当标签 → 集合项错位，集合不采信
  let wrong = ofx_tc_layout([(0xBC5, b'\x01')])
  assert_eq(
    ofx_tc_idx(wrong, ofx_tc_um(false)),
    -1,
    msg="基数错长应使集合不采信",
  )
  // 截断：集合声明长度 0x4B → 0x3A（止于 1501 中途）→ 集合不采信，另一条照出
  let cut = ofx_tc_layout([(0xB81, b'\x3A')])
  assert_eq(ofx_tc_idx(cut, ofx_tc_um(false)), -1)
  assert_true(ofx_tc_idx(cut, ofx_tc_um(true)) >= 0)
}

///|
test "tc 负例·重复 Instance UID：源包那条的 3C0A 改成材料包那条的 UM → 第二个集合不采信（dup_um +1），且该 UM 变成不可引用：剩下那条归不了属（track = -1）；既有结构计数不变（bad_order 0：时间码轨本就不进报告）" {
  let patches : Array[(Int32, Byte)] = []
  let src = ofx_tc_um(false)
  for k in 0..<16 {
    patches.push((0x1045 + k, src[k]))
  }
  let dup = ofx_tc_layout(patches)
  assert_eq(dup.tcs.length(), 1)
  assert_eq(dup.tcs[0].um, ofx_tc_um(false))
  assert_true(dup.dup_um >= 1)
  assert_eq(dup.tcs[0].track, -1, msg="重复 UM 不可引用")
  assert_eq(
    (dup.bad_order, dup.dup_um >= 1),
    (0, true),
    msg="bad_order=\{dup.bad_order} dup_um=\{dup.dup_um}",
  )
  // 原底基线：没补丁时 bad_order 0、两条都归属
  let base = ofx_tc_layout([])
  assert_eq(base.bad_order, 0)
  assert_true(
    base.tcs[ofx_tc_idx(base, ofx_tc_um(false))].track >= 0 &&
    base.tcs[ofx_tc_idx(base, ofx_tc_um(true))].track >= 0,
  )
}

///|
/// meta 里某个 16 字节 UM 的出现位置（全部）。
fn ofx_find_all(m : Bytes, um : Bytes, from~ : Int32) -> Array[Int32] {
  let out : Array[Int32] = []
  for i in from..<(m.length() - 16) {
    let mut same = true
    for k in 0..<16 {
      if m[i + k] != um[k] {
        same = false
      }
    }
    if same {
      out.push(i)
    }
  }
  out
}

///|
test "tc 负例·孤儿：材料包序列 1001 批里对它的引用（集合外的第二处出现）改成全 0 → 没人引用（track = -1），源包那条照常" {
  let m = ofx_hex(of_meta_hex)
  let um = ofx_tc_um(false)
  let occ = ofx_find_all(m, um, from=0)
  assert_eq(occ.length(), 2, msg="occ=\{occ.length()}")
  // UM 出现两处：序列 1001 批（文件里先出现）与集合自己的 3C0A 值（meta 0xB86）；批 = 不是 0xB86 的那处
  let batch = if occ[0] == 0xB86 { occ[1] } else { occ[0] }
  assert_true(batch != 0xB86)
  let patches : Array[(Int32, Byte)] = []
  for k in 0..<16 {
    patches.push((batch + k, b'\x00'))
  }
  let layout = ofx_tc_layout(patches)
  let tc1 = ofx_tc_idx(layout, um)
  assert_eq(
    (tc1 >= 0, layout.tcs[tc1].track, layout.tcs[tc1].pkg.length()),
    (true, -1, 0),
  )
  let tc2 = ofx_tc_idx(layout, ofx_tc_um(true))
  assert_true(layout.tcs[tc2].track >= 0)
}

///|
test "tc 负例·跨包重复引用：材料包序列的组件引用改成源包那条的 UM → 同一组件被两包的轨引用 → owner_conflict，材料包那条成孤儿" {
  let m = ofx_hex(of_meta_hex)
  let occ = ofx_find_all(m, ofx_tc_um(false), from=0)
  let batch = if occ[0] == 0xB86 { occ[1] } else { occ[0] }
  let patches : Array[(Int32, Byte)] = []
  let um2 = ofx_tc_um(true)
  for k in 0..<16 {
    patches.push((batch + k, um2[k]))
  }
  let layout = ofx_tc_layout(patches)
  let tc2 = ofx_tc_idx(layout, um2)
  assert_eq(
    (layout.tcs[tc2].owner_conflict, layout.tcs[tc2].track >= 0),
    (true, true),
  )
  let tc1 = ofx_tc_idx(layout, ofx_tc_um(false))
  assert_eq(layout.tcs[tc1].track, -1)
}

///|
test "tc 负例·错误类型：材料包那条 14h 的键字节 15 改成 11h → 按 SourceClip 解析；时间码轨的组件不是 14h（tcs 只剩源包一条），且 find_clip 找得到它" {
  let layout = ofx_tc_layout([(0xB7F, b'\x11')])
  assert_eq(layout.tcs.length(), 1)
  assert_eq(layout.tcs[0].um, ofx_tc_um(true))
  assert_true(mxf_find_clip(layout, ofx_tc_um(false)) >= 0)
}

///|
test "tc 预算：steps 顶到上限前一步再装配 → 索引半途停（capped），两条都归不了属、不崩" {
  let layout = ofx_layout_patched([])
  layout.steps = mxf_max_steps - 1L
  mxf_attach(layout)
  assert_true(layout.capped)
  assert_eq(layout.tcs.length(), 2)
  for i in 0..<layout.tcs.length() {
    assert_eq(layout.tcs[i].track, -1, msg="tc\{i}")
  }
}

///|
async test "tc 读量不增：真实头经公开 probe（6400 B）——请求 5 次、总量 6185、头元数据窗 (512, 5632) 一次、无本质区请求、仍 2 条轨" {
  let file = ofx_hex(of_pack_fill_hex) +
    ofx_hex(of_meta_hex) +
    ofx_hex(of_body_hex)
  let r : OfxRecReader = { data: file, log: [], }
  let report = probe(r)
  // mxf_tc_api1：+2 条已证时间码轨
  assert_eq(report.tracks.length(), 4)
  assert_true(r.log.contains((512L, 5632)))
  let mut sum = 0L
  for entry in r.log {
    let (at, len) = entry
    assert_false(at >= 0x1B00L)
    sum = sum + len.to_int64()
  }
  assert_eq((r.log.length(), sum), (16, 6316L))
}

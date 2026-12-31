// mp4_clock3_wbtest.mbt — MP4/MOV 计时·两个漏读风险的内存专项。
// 白盒：复用 mp4_clock_verify_wbtest 的 cv_* 夹具与 mp4_frag_wbtest 的 fw_* 盒构造；走既有预算入口 probe_walk + iso_make_tracks。
// 本文件自带逐次记录的 Reader（C3Trace）：每次 read 记「at:want:give」，每例打印 TRACE 行，改前（首败）/ 改后各跑一遍，逐次比对（验证记录/29a/29b/29c）。
// 口径：
//   待验一：初段 3 样本，moov 尾 mvex/trex 在 16 MiB moov 窗外或被底层短读切掉（trex 没看到 → 轨不像分片轨）；后面确有 moof 但预算只够盒头 / 不够
//          → 不能把初段 3 个当整轨 → 三个采样事实都不出；moov 读全 + 文件里确实没有 moof（走完）→ 初段就是全片，照报。
//   待验二：前片 2 样本，后片同轨 tfhd 可读但 trun 盒体不足 8 字节（或声明越过 traf 边界）被解析略过 → 这条轨的分片集不齐 → 不出；
//          完整零样本 trun 照报；另一条有 trex 的完整视频轨、无关非分片轨不误杀。
//   缺证只收回受影响轨的 sampling 三项；不增加读量、不扫 mdat、不扩大读窗。

///|
/// 逐次记录的稀疏 Reader：只存给定片段，其余字节按 0；short_at 那次读最多给 short_len（底层短读，与预算无关）；每次 read 记 at:want:give
struct C3Trace {
  size : Int64
  pieces : Array[(Int64, Bytes)]
  short_at : Int64
  short_len : Int32
  mut served : Int64
  mut reads : Int32
  log : Array[String]
}

///|
impl Reader for C3Trace with fn length(self : C3Trace) -> Int64 {
  self.size
}

///|
impl Reader for C3Trace with fn read(self : C3Trace, at~ : Int64, len~ : Int32) -> Bytes raise ReaderError {
  let mut n = len.to_int64()
  if at + n > self.size {
    n = self.size - at
  }
  if n < 0L {
    n = 0L
  }
  if at == self.short_at && self.short_len >= 0 && n > self.short_len.to_int64() {
    n = self.short_len.to_int64()
  }
  let pieces = self.pieces
  let base = at
  let out = Bytes::makei(n.to_int(), fn(i) {
    cv_byte_at(pieces, base + i.to_int64())
  })
  self.served += out.length().to_int64()
  self.reads += 1
  self.log.push("\{at}:\{len}:\{out.length()}")
  out
}

///|
fn c3_sparse(size : Int64, pieces : Array[(Int64, Bytes)]) -> C3Trace {
  { size, pieces, short_at: -1L, short_len: -1, served: 0L, reads: 0, log: [], }
}

///|
fn c3_sparse_short(
  size : Int64,
  pieces : Array[(Int64, Bytes)],
  short_at : Int64,
  short_len : Int32,
) -> C3Trace {
  { size, pieces, short_at, short_len, served: 0L, reads: 0, log: [], }
}

///|
/// 逐次读记录：at:want:give 用空格连成一行
fn c3_trace(r : C3Trace) -> String {
  let mut s = ""
  for e in r.log {
    if s.length() > 0 {
      s = s + " "
    }
    s = s + e
  }
  "\{r.reads} 次 / \{r.served} B：\{s}"
}

///|
/// 与 cv_run 同形（既有预算入口），只是 Reader 换成逐次记录的
async fn c3_run(
  r : C3Trace,
  budget~ : Int64 = 67108864L,
) -> (Array[Track], IsoLayout) raise ReaderError {
  let layout = iso_layout_default()
  probe_walk(r, r.size, layout, { left: budget, })
  let tracks = iso_make_tracks(
    layout.traks,
    layout.frags,
    layout.trex,
    layout.mdats,
    scan_complete=layout.top_scan_complete,
  )
  (tracks, layout)
}

///|
/// moov 盒：mvhd(1000) + 各 trak + free(free_len) + mvex(trex)；free_len = 0 时不放 free。moov 体长由调用方按 free_len 调
fn c3_moov(
  traks : Array[Bytes],
  trex : Array[(Int32, Int32)],
  free_len~ : Int64 = 0L,
) -> Bytes {
  let mut tk = b""
  for t in traks {
    tk = tk + t
  }
  let mut tx = b""
  for x in trex {
    tx = tx +
      fw_box(
        b"trex",
        fw_zeros(4) + fw_be32(x.0) + fw_be32(1) + fw_be32(x.1) + fw_zeros(8),
      )
  }
  let mvhd = fw_box(
    b"mvhd",
    fw_zeros(4) +
    fw_zeros(8) +
    fw_be32(1000) +
    fw_be32(0) +
    fw_be32(0x00010000) +
    fw_zeros(8) +
    fw_zeros(36) +
    fw_zeros(24) +
    fw_be32(traks.length()),
  )
  let mvex = fw_box(b"mvex", tx)
  let filler = if free_len > 0L {
    fw_box(b"free", fw_zeros((free_len - 8L).to_int()))
  } else {
    b""
  }
  fw_box(b"moov", mvhd + tk + filler + mvex)
}

///|
/// 只带 mvhd 的 moov 体（用来算 free_len）：mvhd + traks + mvex 的长度
fn c3_moov_fixed_len(
  traks : Array[Bytes],
  trex : Array[(Int32, Int32)],
) -> Int64 {
  c3_moov(traks, trex).length().to_int64() - 8L
}

///|
/// moov 体 = 16777216（probe_moov_cap）+ extra，mvex/trex 在尾部；后面接 moof（traf trun [100,100]）+ mdat。
/// 稀疏片段：头段（ftyp + moov 头 + mvhd + trak）、free 头 8 字节、mvex、moof、mdat；free 中间不存
fn c3_big_moov_file(
  traks : Array[Bytes],
  trex : Array[(Int32, Int32)],
  extra~ : Int64 = 64L,
  with_moof~ : Bool = true,
) -> C3Trace {
  let cap = 16777216L
  let fixed = c3_moov_fixed_len(traks, trex)
  let mvex = fw_box(
    b"mvex",
    fw_box(
      b"trex",
      fw_zeros(4) +
      fw_be32(trex[0].0) +
      fw_be32(1) +
      fw_be32(trex[0].1) +
      fw_zeros(8),
    ),
  )
  let mvhd = fw_box(
    b"mvhd",
    fw_zeros(4) +
    fw_zeros(8) +
    fw_be32(1000) +
    fw_be32(0) +
    fw_be32(0x00010000) +
    fw_zeros(8) +
    fw_zeros(36) +
    fw_zeros(24) +
    fw_be32(traks.length()),
  )
  let mut tk = b""
  for t in traks {
    tk = tk + t
  }
  let free_len = cap + extra - fixed
  // moov 用 16 字节 largesize 头（iso_box_header 认 size=1）：声明长 = 16 + 固定段 + free；与 c3_moov 的 8 字节头不同，偏移按这里算
  let moov_size = 16L + fixed + free_len
  // moov 用 16 字节 largesize 头（iso_box_header 认 size=1）；与 c3_moov 的 8 字节头不同，偏移按这里算
  let moov_hdr = fw_be32(1) + b"moov" + fw_be64(moov_size)
  let ftyp = fw_ftyp()
  let head = ftyp + moov_hdr + mvhd + tk
  let off_free = head.length().to_int64()
  let off_mvex = off_free + free_len
  let pieces : Array[(Int64, Bytes)] = [
    (0L, head),
    // free 盒头按真实跨度声明（32 位 size = free_len；中间零字节不存），mvex 在 off_free + free_len
    (off_free, fw_be32(free_len.to_int()) + b"free"),
    (off_mvex, mvex),
  ]
  let moof = fw_moof(1, cv_traf(1, 0x0, 0, [fw_trun(0x100, 0, [100, 100], [])]))
  let mdat = fw_box(b"mdat", fw_zeros(16))
  let off_moof = off_mvex + mvex.length().to_int64()
  let off_mdat = off_moof +
    (if with_moof { moof.length().to_int64() } else { 0L })
  let size = off_mdat + mdat.length().to_int64()
  let ps = pieces
  if with_moof {
    ps.push((off_moof, moof))
  }
  ps.push((off_mdat, mdat))
  c3_sparse(size, ps)
}

///|
/// 待验一·窗：moov 体 = 窗 + 64，trex 在窗外（没看到）；moof 头读满、体读 0（预算只够盒头）→ 不能把初段 3 当整轨 → None
async test "T1a·trex 在 16 MiB 窗外 + 预算只够 moof 头 → 期望 None（改前 3|true|1000/1000 为首败）" {
  let r = c3_big_moov_file(
    [cv_trak(1, b"vide", 1000, cv_stts([(3, 1000)]), 3)],
    [(1, 100)],
  )
  let budget = 16L + 16L + 16777216L + 16L
  let (tracks, layout) = c3_run(r, budget~)
  let v = cv_str(cv_sampling(tracks, 1))
  println(
    "T1a：trex=\{layout.trex.length()} frags=\{layout.frags.length()} complete=\{layout.top_scan_complete} moof_unread=\{layout.moof_unread} sampling=\{v}",
  )
  println("TRACE T1a: \{c3_trace(r)}")
  assert_eq(layout.trex.length(), 0)
  assert_eq(layout.frags.length(), 0)
  assert_eq(r.served, budget)
  assert_eq(v, "None")
}

///|
/// 待验一·窗：同上但预算连 moof 头都不够 → 遍历没走完 → None
async test "T1b·trex 在窗外 + 预算连 moof 头都不够 → 期望 None" {
  let r = c3_big_moov_file(
    [cv_trak(1, b"vide", 1000, cv_stts([(3, 1000)]), 3)],
    [(1, 100)],
  )
  let budget = 16L + 16L + 16777216L + 7L
  let (tracks, layout) = c3_run(r, budget~)
  let v = cv_str(cv_sampling(tracks, 1))
  println(
    "T1b：trex=\{layout.trex.length()} frags=\{layout.frags.length()} complete=\{layout.top_scan_complete} sampling=\{v}",
  )
  println("TRACE T1b: \{c3_trace(r)}")
  assert_eq(layout.top_scan_complete, false)
  assert_eq(v, "None")
}

///|
/// 待验一·窗恰好足够：moov 体恰 = 窗，trex 在窗内尾 → 轨是分片轨；预算只够 moof 头 → 分片没扫到 → None（既有口径，对照）
async test "T1c·moov 体恰 16 MiB、trex 在窗内 + 预算只够 moof 头 → None（既有口径对照）" {
  let r = c3_big_moov_file(
    [cv_trak(1, b"vide", 1000, cv_stts([(3, 1000)]), 3)],
    [(1, 100)],
    extra=0L,
  )
  let budget = 16L + 16L + 16777216L + 16L
  let (tracks, layout) = c3_run(r, budget~)
  let v = cv_str(cv_sampling(tracks, 1))
  println(
    "T1c：trex=\{layout.trex.length()} frags=\{layout.frags.length()} complete=\{layout.top_scan_complete} sampling=\{v}",
  )
  println("TRACE T1c: \{c3_trace(r)}")
  assert_eq(layout.trex.length(), 1)
  assert_eq(v, "None")
}

///|
/// 待验一·短读：moov 普通大小，体那次读只给到 mvex 之前（trex 没到）；预算只够 moof 头 → None
async test "T1d·moov 体短读切掉 mvex + 预算只够 moof 头 → 期望 None" {
  let trak = cv_trak(1, b"vide", 1000, cv_stts([(3, 1000)]), 3)
  let moov = c3_moov([trak], [(1, 100)])
  let moof = fw_moof(1, cv_traf(1, 0x0, 0, [fw_trun(0x100, 0, [100, 100], [])]))
  let mdat = fw_box(b"mdat", fw_zeros(16))
  let f = fw_ftyp() + moov + moof + mdat
  let moov_body_at = fw_ftyp().length().to_int64() + 8L
  let mvex_len = fw_box(
      b"mvex",
      fw_box(
        b"trex",
        fw_zeros(4) + fw_be32(1) + fw_be32(1) + fw_be32(100) + fw_zeros(8),
      ),
    )
    .length()
    .to_int64()
  let short_len = moov.length().to_int64() - 8L - mvex_len
  let r = c3_sparse_short(
    cv_total([f]),
    cv_pieces([f]),
    moov_body_at,
    short_len.to_int(),
  )
  let budget = 16L + 16L + short_len + 16L
  let (tracks, layout) = c3_run(r, budget~)
  let v = cv_str(cv_sampling(tracks, 1))
  println(
    "T1d：trex=\{layout.trex.length()} frags=\{layout.frags.length()} complete=\{layout.top_scan_complete} sampling=\{v}",
  )
  println("TRACE T1d: \{c3_trace(r)}")
  assert_eq(layout.trex.length(), 0)
  assert_eq(v, "None")
}

///|
/// 待验一·正例：moov 体短读切掉 mvex，但 moof 读全（预算够）、遍历走完 → 这条轨的分片全看到了：初段 3 + 片 2 = 5，间隔变化，末 100（不误杀）
async test "T1e·moov 短读切掉 mvex 但 moof 读全 → 5|false|100/1000（正例不误杀）" {
  let trak = cv_trak(1, b"vide", 1000, cv_stts([(3, 1000)]), 3)
  let moov = c3_moov([trak], [(1, 100)])
  let moof = fw_moof(1, cv_traf(1, 0x0, 0, [fw_trun(0x100, 0, [100, 100], [])]))
  let mdat = fw_box(b"mdat", fw_zeros(16))
  let f = fw_ftyp() + moov + moof + mdat
  let moov_body_at = fw_ftyp().length().to_int64() + 8L
  let mvex_len = fw_box(
      b"mvex",
      fw_box(
        b"trex",
        fw_zeros(4) + fw_be32(1) + fw_be32(1) + fw_be32(100) + fw_zeros(8),
      ),
    )
    .length()
    .to_int64()
  let short_len = moov.length().to_int64() - 8L - mvex_len
  let r = c3_sparse_short(
    cv_total([f]),
    cv_pieces([f]),
    moov_body_at,
    short_len.to_int(),
  )
  let (tracks, layout) = c3_run(r)
  let v = cv_str(cv_sampling(tracks, 1))
  println(
    "T1e：trex=\{layout.trex.length()} frags=\{layout.frags.length()} complete=\{layout.top_scan_complete} sampling=\{v}",
  )
  println("TRACE T1e: \{c3_trace(r)}")
  assert_eq(layout.frags.length(), 1)
  assert_eq(v, "5|false|100/1000")
}

///|
/// 待验一·正例：moov 体超窗（mvex 在窗外）但文件里没有任何 moof、遍历走完 → 初段就是全片 → 3|true|1000/1000（不误杀）
async test "T1f·moov 超窗、无 moof、走完 → 3|true|1000/1000（正例不误杀）" {
  let r = c3_big_moov_file(
    [cv_trak(1, b"vide", 1000, cv_stts([(3, 1000)]), 3)],
    [(1, 100)],
    with_moof=false,
  )
  let (tracks, layout) = c3_run(r)
  let v = cv_str(cv_sampling(tracks, 1))
  println(
    "T1f：trex=\{layout.trex.length()} frags=\{layout.frags.length()} complete=\{layout.top_scan_complete} sampling=\{v}",
  )
  println("TRACE T1f: \{c3_trace(r)}")
  assert_eq(layout.top_scan_complete, true)
  assert_eq(v, "3|true|1000/1000")
}

///|
/// 待验一·正例：普通 moov（读全）+ 无 mvex + 无 moof → 3|true|1000/1000（完整非分片正例）
async test "T1g·普通 moov 读全、无 mvex、无 moof → 3|true|1000/1000" {
  let moov = cv_moov([cv_trak(1, b"vide", 1000, cv_stts([(3, 1000)]), 3)], [])
  let f = fw_ftyp() + moov + fw_box(b"mdat", fw_zeros(16))
  let r = c3_sparse(cv_total([f]), cv_pieces([f]))
  let (tracks, _) = c3_run(r)
  let v = cv_str(cv_sampling(tracks, 1))
  println("T1g：sampling=\{v}")
  println("TRACE T1g: \{c3_trace(r)}")
  assert_eq(v, "3|true|1000/1000")
}

///|
/// 待验二夹具：轨 1 分片（空 stts、trex 默认 100）；moof#1 = trun [100,100]；moof#2 由调用方给 trun2；可加轨 2（trex 50，两片齐）与轨 3（非分片 stts 3）
fn c3_two_moof_file(
  trun2 : Bytes,
  with_track2~ : Bool = false,
  with_track3~ : Bool = false,
) -> C3Trace {
  let traks : Array[Bytes] = [
    cv_trak(1, b"vide", 1000, fw_box(b"stts", fw_zeros(8)), 0),
  ]
  let trex : Array[(Int32, Int32)] = [(1, 100)]
  if with_track2 {
    traks.push(cv_trak(2, b"vide", 1000, fw_box(b"stts", fw_zeros(8)), 0))
    trex.push((2, 50))
  }
  if with_track3 {
    traks.push(cv_trak(3, b"vide", 1000, cv_stts([(3, 1000)]), 3))
  }
  let moov = c3_moov(traks, trex)
  let traf1 = cv_traf(1, 0x0, 0, [fw_trun(0x100, 0, [100, 100], [])])
  let traf2 = cv_traf(1, 0x0, 0, [trun2])
  let m1 = fw_moof(
    1,
    if with_track2 {
      traf1 + cv_traf(2, 0x0, 0, [fw_trun(0x100, 0, [50, 50], [])])
    } else {
      traf1
    },
  )
  let m2 = fw_moof(
    2,
    if with_track2 {
      traf2 + cv_traf(2, 0x0, 0, [fw_trun(0x100, 0, [200, 200], [])])
    } else {
      traf2
    },
  )
  let f = fw_ftyp() + moov + m1 + m2 + fw_box(b"mdat", fw_zeros(16))
  c3_sparse(cv_total([f]), cv_pieces([f]))
}

///|
/// 待验二·trun 盒体 0 字节（size=8）：tfhd 可读、trun 被略过 → 这条轨分片集不齐 → None（改前 2|true|100/1000 为首败）
async test "T2a·后片 trun 体 0 字节 → 期望 None" {
  let trun0 = fw_be32(8) + b"trun"
  let r = c3_two_moof_file(trun0)
  let (tracks, layout) = c3_run(r)
  let v = cv_str(cv_sampling(tracks, 1))
  println(
    "T2a：frags=\{layout.frags.length()} complete=\{layout.top_scan_complete} sampling=\{v}",
  )
  println("TRACE T2a: \{c3_trace(r)}")
  assert_eq(layout.top_scan_complete, true)
  assert_eq(v, "None")
}

///|
/// 待验二·trun 盒体 7 字节（size=15）：同上 → None
async test "T2b·后片 trun 体 7 字节 → 期望 None" {
  let trun7 = fw_be32(15) + b"trun" + fw_zeros(7)
  let r = c3_two_moof_file(trun7)
  let (tracks, layout) = c3_run(r)
  let v = cv_str(cv_sampling(tracks, 1))
  println(
    "T2b：frags=\{layout.frags.length()} complete=\{layout.top_scan_complete} sampling=\{v}",
  )
  println("TRACE T2b: \{c3_trace(r)}")
  assert_eq(v, "None")
}

///|
/// 待验二·trun 声明越过 traf 边界（声明 20、traf 里只剩 12 字节：体只 4 字节）→ 头都读不满 → None
async test "T2c·后片 trun 声明越过 traf 边界、体只 4 字节 → 期望 None" {
  let trun_over = fw_be32(20) + b"trun" + fw_zeros(4)
  let r = c3_two_moof_file(trun_over)
  let (tracks, layout) = c3_run(r)
  let v = cv_str(cv_sampling(tracks, 1))
  println(
    "T2c：frags=\{layout.frags.length()} complete=\{layout.top_scan_complete} sampling=\{v}",
  )
  println("TRACE T2c: \{c3_trace(r)}")
  assert_eq(v, "None")
}

///|
/// 待验二·对照：trun 头齐（声明 2 条）但行越过 traf 边界 → 既有口径「声明多于已解析」→ None（改前改后都过）
async test "T2d·后片 trun 头齐、行越过 traf → None（既有口径对照）" {
  let trun_cut = fw_box(b"trun", fw_be32(0x100) + fw_be32(2))
  let r = c3_two_moof_file(trun_cut)
  let (tracks, _) = c3_run(r)
  let v = cv_str(cv_sampling(tracks, 1))
  println("T2d：sampling=\{v}")
  println("TRACE T2d: \{c3_trace(r)}")
  assert_eq(v, "None")
}

///|
/// 待验二·对照：后片是完整的零样本 trun（count 0，头齐）→ 不是缺证 → 整轨 = 前片 2 → 2|true|100/1000（改前改后都过）
async test "T2e·后片完整零样本 trun → 2|true|100/1000（正例不误杀）" {
  let trun_zero = fw_box(b"trun", fw_be32(0) + fw_be32(0))
  let r = c3_two_moof_file(trun_zero)
  let (tracks, _) = c3_run(r)
  let v = cv_str(cv_sampling(tracks, 1))
  println("T2e：sampling=\{v}")
  println("TRACE T2e: \{c3_trace(r)}")
  assert_eq(v, "2|true|100/1000")
}

///|
/// 待验二·不误杀：轨 1 后片 trun 体 0 字节 → None；轨 2（有 trex、两片齐）4|false|200/1000；轨 3（非分片）3|true|1000/1000
async test "T2f·坏片只收回轨 1：轨 2 完整分片照报 4|false|200/1000，轨 3 照报 3|true|1000/1000" {
  let trun0 = fw_be32(8) + b"trun"
  let r = c3_two_moof_file(trun0, with_track2=true, with_track3=true)
  let (tracks, _) = c3_run(r)
  let v1 = cv_str(cv_sampling(tracks, 1))
  let v2 = cv_str(cv_sampling(tracks, 2))
  let v3 = cv_str(cv_sampling(tracks, 3))
  println("T2f：轨1=\{v1} 轨2=\{v2} 轨3=\{v3}")
  println("TRACE T2f: \{c3_trace(r)}")
  assert_eq(cv_track_count(tracks), 3)
  assert_eq(v1, "None")
  assert_eq(v2, "4|false|200/1000")
  assert_eq(v3, "3|true|1000/1000")
}

///|
/// 读量逐次记录·N7 同形：moof#1 体那次读只给一半（预算够）→ 轨 1 None、轨 2 照报；6 次 / 994 B（与 timing2 N7 同）
async test "T3a·逐次读记录·短读（N7 同形）→ 轨 1 None、轨 2 3|true|1000/1000；reads=6 served=994" {
  let moov = cv_moov(
    [
      cv_trak(1, b"vide", 1000, fw_box(b"stts", fw_zeros(8)), 0),
      cv_trak(2, b"vide", 1000, cv_stts([(3, 1000)]), 3),
    ],
    [(1, 100)],
  )
  let m1 = fw_moof(1, cv_traf(1, 0x0, 0, [fw_trun(0x100, 0, [100, 100], [])]))
  let mdat = fw_box(b"mdat", fw_zeros(16))
  let f = fw_ftyp() + moov + m1 + mdat
  let moof_body_at = (fw_ftyp().length() + moov.length()).to_int64() + 8L
  let r = c3_sparse_short(
    cv_total([f]),
    cv_pieces([f]),
    moof_body_at,
    m1.length() - 8 - 4,
  )
  let (tracks, _) = c3_run(r)
  let v1 = cv_str(cv_sampling(tracks, 1))
  let v2 = cv_str(cv_sampling(tracks, 2))
  println("T3a：轨1=\{v1} 轨2=\{v2}")
  println("TRACE T3a: \{c3_trace(r)}")
  assert_eq(r.reads, 6)
  assert_eq(r.served, 994L)
  assert_eq(v1, "None")
  assert_eq(v2, "3|true|1000/1000")
}

///|
/// 读量逐次记录·N8 同形：预算在第一个 moof 前耗尽 → None；reads=4 served=550（4 次 = ftyp 头 / moov 头 / moov 体 / moof 头只给 7；与 timing2 N8 同 served）
async test "T3b·逐次读记录·预算在首 moof 前耗尽（N8 同形）→ None；reads=4 served=550" {
  let f = cv_frag_file(init_stts=cv_stts([(3, 1000)]), init_stsz=3)
  let r = c3_sparse(cv_total([f]), cv_pieces([f]))
  let moov_len = cv_moov([cv_trak(1, b"vide", 1000, cv_stts([(3, 1000)]), 3)], [
      (1, 100),
    ])
    .length()
    .to_int64()
  let budget = 16L + 16L + (moov_len - 8L) + 7L
  let (tracks, _) = c3_run(r, budget~)
  let v = cv_str(cv_sampling(tracks, 1))
  println("T3b：sampling=\{v}")
  println("TRACE T3b: \{c3_trace(r)}")
  assert_eq(r.reads, 4)
  assert_eq(r.served, 550L)
  assert_eq(v, "None")
}

///|
/// 坏 trun 轨号去重集合（复核意见：避免每个坏片遍历全部轨）：moov 在前，轨 1 在三片里坏两次、轨 2 在第四片坏 →
/// 轨 1 None、轨 2 None、轨 3（非分片）不受影响；读量只随盒数走（同 27/28 口径：不因坏片多读）
async test "T4a·moov 在前：轨 1 两片坏、轨 2 一片坏、轨 3 无关 → 轨 1/2 None，轨 3 3|true|1000/1000" {
  let traks : Array[Bytes] = [
    cv_trak(1, b"vide", 1000, fw_box(b"stts", fw_zeros(8)), 0),
    cv_trak(2, b"vide", 1000, fw_box(b"stts", fw_zeros(8)), 0),
    cv_trak(3, b"vide", 1000, cv_stts([(3, 1000)]), 3),
  ]
  let moov = c3_moov(traks, [(1, 100), (2, 50)])
  let bad = fw_be32(8) + b"trun"
  let m1 = fw_moof(
    1,
    cv_traf(1, 0x0, 0, [fw_trun(0x100, 0, [100, 100], [])]) +
    cv_traf(2, 0x0, 0, [fw_trun(0x100, 0, [50, 50], [])]),
  )
  let m2 = fw_moof(2, cv_traf(1, 0x0, 0, [bad]))
  let m3 = fw_moof(3, cv_traf(1, 0x0, 0, [bad]))
  let m4 = fw_moof(4, cv_traf(2, 0x0, 0, [bad]))
  let f = fw_ftyp() + moov + m1 + m2 + m3 + m4 + fw_box(b"mdat", fw_zeros(16))
  let r = c3_sparse(cv_total([f]), cv_pieces([f]))
  let (tracks, _) = c3_run(r)
  let v1 = cv_str(cv_sampling(tracks, 1))
  let v2 = cv_str(cv_sampling(tracks, 2))
  let v3 = cv_str(cv_sampling(tracks, 3))
  println("T4a：轨1=\{v1} 轨2=\{v2} 轨3=\{v3}")
  println("TRACE T4a: \{c3_trace(r)}")
  assert_eq(cv_track_count(tracks), 3)
  assert_eq(v1, "None")
  assert_eq(v2, "None")
  assert_eq(v3, "3|true|1000/1000")
}

///|
/// 坏 trun 轨号去重集合：分片在 moov 之前（四片先到、moov 最后）→ 坏轨号先攒着，moov 到了一次过盖到各轨；
/// 轨 1 两片坏 → None；轨 2 一片完整 → 2|true|200/1000；轨 3 → 3|true|1000/1000
async test "T4b·moof 在 moov 前：轨 1 两片坏 → None；轨 2 完整 → 2|true|200/1000；轨 3 照报" {
  let traks : Array[Bytes] = [
    cv_trak(1, b"vide", 1000, fw_box(b"stts", fw_zeros(8)), 0),
    cv_trak(2, b"vide", 1000, fw_box(b"stts", fw_zeros(8)), 0),
    cv_trak(3, b"vide", 1000, cv_stts([(3, 1000)]), 3),
  ]
  let moov = c3_moov(traks, [(1, 100), (2, 50)])
  let bad = fw_be32(8) + b"trun"
  let m1 = fw_moof(1, cv_traf(1, 0x0, 0, [fw_trun(0x100, 0, [100, 100], [])]))
  let m2 = fw_moof(2, cv_traf(1, 0x0, 0, [bad]))
  let m3 = fw_moof(3, cv_traf(1, 0x0, 0, [bad]))
  let m4 = fw_moof(4, cv_traf(2, 0x0, 0, [fw_trun(0x100, 0, [200, 200], [])]))
  let f = fw_ftyp() + m1 + m2 + m3 + m4 + moov + fw_box(b"mdat", fw_zeros(16))
  let r = c3_sparse(cv_total([f]), cv_pieces([f]))
  let (tracks, _) = c3_run(r)
  let v1 = cv_str(cv_sampling(tracks, 1))
  let v2 = cv_str(cv_sampling(tracks, 2))
  let v3 = cv_str(cv_sampling(tracks, 3))
  println("T4b：轨1=\{v1} 轨2=\{v2} 轨3=\{v3}")
  println("TRACE T4b: \{c3_trace(r)}")
  assert_eq(cv_track_count(tracks), 3)
  assert_eq(v1, "None")
  assert_eq(v2, "2|true|200/1000")
  assert_eq(v3, "3|true|1000/1000")
}

///|
/// 坏 trun 轨号去重集合：moov 里两条轨同为 id 1（轨号重复），一片好一片坏 → 两条都按 id 盖到 → 都 None（不漏不崩）
async test "T4c·轨号重复：两条 id 1，一片坏 → 两条都 None" {
  let traks : Array[Bytes] = [
    cv_trak(1, b"vide", 1000, fw_box(b"stts", fw_zeros(8)), 0),
    cv_trak(1, b"vide", 1000, fw_box(b"stts", fw_zeros(8)), 0),
  ]
  let moov = c3_moov(traks, [(1, 100)])
  let bad = fw_be32(8) + b"trun"
  let m1 = fw_moof(1, cv_traf(1, 0x0, 0, [fw_trun(0x100, 0, [100, 100], [])]))
  let m2 = fw_moof(2, cv_traf(1, 0x0, 0, [bad]))
  let f = fw_ftyp() + moov + m1 + m2 + fw_box(b"mdat", fw_zeros(16))
  let r = c3_sparse(cv_total([f]), cv_pieces([f]))
  let (tracks, _) = c3_run(r)
  let v1 = cv_str(cv_sampling(tracks, 1))
  let v2 = cv_str(cv_sampling(tracks, 2))
  println("T4c：轨1=\{v1} 轨2=\{v2}")
  println("TRACE T4c: \{c3_trace(r)}")
  assert_eq(cv_track_count(tracks), 2)
  assert_eq(v1, "None")
  assert_eq(v2, "None")
}

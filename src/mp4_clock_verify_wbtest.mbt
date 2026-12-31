///|
// mp4_clock_evidence1 · 验证副本的内存反例（只加测试，不改产品）：白盒直接走 probe_walk + iso_make_tracks（既有预算入口），
// Reader 用自造稀疏读法（只保存给定的几段字节，其余按 0，不分配整文件——1 MiB 以上的 moof 窗口用例靠它）。
// 口径：期望值按「完整对照必须能报、缺证不能报全轨数 / 固定 / 末间隔」写死；产品不符 = 首败，只记录、不改期望求绿。
// 夹具：复用 mp4_frag_wbtest 的 fw_box / fw_be32 / fw_zeros / fw_tfhd / fw_trun / fw_moof / fw_ftyp；moov 由本文件按 stts / stsz / ctts / elst 自建。

///|
/// 稀疏 Reader：pieces 为 (绝对偏移, 字节) 互不重叠的片段，其余位置读 0；served 记实际供出的字节数；
/// short_at / short_len：对落在 short_at 的那次读最多只给 short_len 字节（模拟底层短读，预算与此无关；其它读不受影响）
struct CvSparse {
  size : Int64
  pieces : Array[(Int64, Bytes)]
  short_at : Int64
  short_len : Int32
  mut served : Int64
  mut reads : Int32
}

///|
impl Reader for CvSparse with fn length(self : CvSparse) -> Int64 {
  self.size
}

///|
impl Reader for CvSparse with fn read(
  self : CvSparse,
  at~ : Int64,
  len~ : Int32,
) -> Bytes raise ReaderError {
  let mut n = len.to_int64()
  if at + n > self.size {
    n = self.size - at
  }
  if n < 0L {
    n = 0L
  }
  // 指定位置的一次短读（与预算无关）
  if at == self.short_at && self.short_len >= 0 && n > self.short_len.to_int64() {
    n = self.short_len.to_int64()
  }
  let pieces = self.pieces
  let base = at
  let out = Bytes::makei(n.to_int(), fn(i) {
    cv_byte_at(pieces, base + i.to_int64())
  })
  self.served = self.served + out.length().to_int64()
  self.reads = self.reads + 1
  out
}

///|
/// 稀疏读法的一字节：落在某片段里取片段字节，否则 0
fn cv_byte_at(pieces : Array[(Int64, Bytes)], pos : Int64) -> Byte {
  // 0.to_byte() 会把 `0.` 当浮点字面量起点，要加括号
  let mut b = (0).to_byte()
  for p in pieces {
    let pl = p.1.length().to_int64()
    if pos >= p.0 && pos < p.0 + pl {
      b = p.1[(pos - p.0).to_int()]
    }
  }
  b
}

///|
/// 把若干 (偏移, 字节) 片段落成一个稀疏 Reader；size 显式给（可以远大于片段总和）
fn cv_sparse(size : Int64, pieces : Array[(Int64, Bytes)]) -> CvSparse {
  { size, pieces, short_at: -1L, short_len: -1, served: 0L, reads: 0, }
}

///|
/// 带一次短读的稀疏 Reader：at 为 short_at 的那次读最多 short_len 字节
fn cv_sparse_short(
  size : Int64,
  pieces : Array[(Int64, Bytes)],
  short_at : Int64,
  short_len : Int32,
) -> CvSparse {
  { size, pieces, short_at, short_len, served: 0L, reads: 0, }
}

///|
/// 把顺序拼接的字节按偏移登记成片段（给不需要空洞的文件用）
fn cv_pieces(parts : Array[Bytes]) -> Array[(Int64, Bytes)] {
  let out : Array[(Int64, Bytes)] = []
  let mut off = 0L
  for p in parts {
    out.push((off, p))
    off = off + p.length().to_int64()
  }
  out
}

///|
fn cv_total(parts : Array[Bytes]) -> Int64 {
  let mut n = 0L
  for p in parts {
    n = n + p.length().to_int64()
  }
  n
}

///|
/// stts：ver/flags 0 + n + (count, delta)×n
fn cv_stts(entries : Array[(Int32, Int32)]) -> Bytes {
  let mut body = fw_zeros(4) + fw_be32(entries.length())
  for e in entries {
    body = body + fw_be32(e.0) + fw_be32(e.1)
  }
  fw_box(b"stts", body)
}

///|
/// ctts：ver/flags 0 + n + (count, offset)×n
fn cv_ctts(entries : Array[(Int32, Int32)]) -> Bytes {
  let mut body = fw_zeros(4) + fw_be32(entries.length())
  for e in entries {
    body = body + fw_be32(e.0) + fw_be32(e.1)
  }
  fw_box(b"ctts", body)
}

///|
/// 一条视频 / 音频轨：tkhd、可选 edts/elst（1 条：segment 900、media_time 0、rate 1）、mdia（mdhd 时基、hdlr、minf/stbl：stsd + stsc + stts + stsz + 可选 ctts + stco）
fn cv_trak(
  id : Int32,
  handler : Bytes,
  timescale : Int32,
  stts : Bytes,
  stsz_count : Int32,
  ctts~ : Bytes = b"",
  elst~ : Bool = false,
) -> Bytes {
  let stbl = fw_box(
    b"stbl",
    fw_box(b"stsd", fw_zeros(4) + fw_be32(1) + fw_box(b"avc1", fw_zeros(78))) +
    fw_box(b"stsc", fw_zeros(8)) +
    stts +
    fw_box(b"stsz", fw_zeros(8) + fw_be32(stsz_count)) +
    ctts +
    fw_box(b"stco", fw_zeros(8)),
  )
  let edts = if elst {
    fw_box(
      b"edts",
      fw_box(
        b"elst",
        fw_zeros(4) +
        fw_be32(1) +
        fw_be32(900) +
        fw_be32(0) +
        fw_be32(0x00010000),
      ),
    )
  } else {
    b""
  }
  fw_box(
    b"trak",
    fw_box(
      b"tkhd",
      fw_be32(3) +
      fw_zeros(8) +
      fw_be32(id) +
      fw_zeros(4) +
      fw_zeros(4) +
      fw_zeros(8) +
      fw_zeros(8) +
      fw_zeros(36) +
      fw_zeros(8),
    ) +
    edts +
    fw_box(
      b"mdia",
      fw_box(
        b"mdhd",
        fw_zeros(4) + fw_zeros(8) + fw_be32(timescale) + fw_be32(0) + fw_be32(0),
      ) +
      fw_box(
        b"hdlr",
        fw_zeros(4) + fw_zeros(4) + handler + fw_zeros(12) + b"\x00",
      ) +
      fw_box(b"minf", stbl),
    ),
  )
}

///|
/// moov：mvhd(1000) + 各 trak + mvex(trex：id、desc 1、默认时长)
fn cv_moov(traks : Array[Bytes], trex : Array[(Int32, Int32)]) -> Bytes {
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
  fw_box(
    b"moov",
    fw_box(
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
    ) +
    tk +
    fw_box(b"mvex", tx),
  )
}

///|
/// traf：tfhd（轨 id、可选默认时长）+ 若干 trun
fn cv_traf(
  id : Int32,
  tfhd_flags : Int32,
  tfhd_dur : Int32,
  truns : Array[Bytes],
) -> Bytes {
  let mut body = fw_tfhd(id, tfhd_flags, dur=tfhd_dur)
  for t in truns {
    body = body + t
  }
  fw_box(b"traf", body)
}

///|
/// 走既有预算入口：probe_walk + iso_make_tracks（与 probe 的 Isobmff 分支同形），回 (轨, layout)
async fn cv_run(
  r : CvSparse,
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
/// 按轨 id 取视频 sampling（非视频轨 / 没这条轨 → None）
fn cv_sampling(tracks : Array[Track], id : Int32) -> VideoSampling? {
  for t in tracks {
    match t {
      Video(v) => if v.id == id { return v.sampling }
      _ => ()
    }
  }
  None
}

///|
fn cv_track_count(tracks : Array[Track]) -> Int32 {
  tracks.length()
}

///|
fn cv_opt_i64(v : Int64?) -> String {
  match v {
    Some(x) => x.to_string()
    None => "null"
  }
}

///|
fn cv_opt_bool(v : Bool?) -> String {
  match v {
    Some(true) => "true"
    Some(false) => "false"
    None => "null"
  }
}

///|
fn cv_opt_dur(d : Duration?) -> String {
  match d {
    Some(x) => "\{x.units}/\{x.timescale}"
    None => "null"
  }
}

///|
/// sampling 三元串：samples|constant|last units/timescale（null 原样；整个 None 写 None）
fn cv_str(s : VideoSampling?) -> String {
  match s {
    None => "None"
    Some(x) => {
      let a = cv_opt_i64(x.samples)
      let b = cv_opt_bool(x.constant_interval)
      let c = cv_opt_dur(x.last_interval)
      "\{a}|\{b}|\{c}"
    }
  }
}

///|
/// 分片轨夹具：moov（轨 1 vide、空 stbl、trex 默认 100）+ 两片各一条 trun 显式时长 [100,100] / [200,200]
fn cv_frag_file(
  init_stts~ : Bytes = fw_box(b"stts", fw_zeros(8)),
  init_stsz~ : Int32 = 0,
) -> Bytes {
  let moov = cv_moov([cv_trak(1, b"vide", 1000, init_stts, init_stsz)], [
    (1, 100),
  ])
  let m1 = fw_moof(1, cv_traf(1, 0x0, 0, [fw_trun(0x100, 0, [100, 100], [])]))
  let m2 = fw_moof(2, cv_traf(1, 0x0, 0, [fw_trun(0x100, 0, [200, 200], [])]))
  fw_ftyp() + moov + m1 + m2 + fw_box(b"mdat", fw_zeros(16))
}

///|
/// 完整对照：两片显式时长齐全 → 必须能报：4 个、间隔变化（100,200）、末 200/1000
async test "完整对照·两片显式时长齐全 → 4|false|200/1000" {
  let f = cv_frag_file()
  let (tracks, layout) = cv_run(cv_sparse(cv_total([f]), cv_pieces([f])))
  assert_eq(layout.top_scan_complete, true)
  assert_eq(layout.frags.length(), 2)
  assert_eq(cv_str(cv_sampling(tracks, 1)), "4|false|200/1000")
}

///|
/// 【反例 1】非空初段 stts [(3,1000)] + stsz 3 + mvex，但读预算在第一个 moof 头之前耗尽（走不到 moof）：
/// frag_any=false 与 top_scan_complete=false 同时成立。moof 里有 2 条样本没扫到 → 全轨总数 / 固定 / 末间隔都是缺证，期望 None。
async test "反例1·非空初段+mvex、预算在第一个 moof 前耗尽 → 期望 sampling None（全轨缺证）；记录 frag 数与 scan_complete" {
  let f = cv_frag_file(init_stts=cv_stts([(3, 1000)]), init_stsz=3)
  let r = cv_sparse(cv_total([f]), cv_pieces([f]))
  let ftyp_len = fw_ftyp().length().to_int64()
  let moov_len = cv_moov([cv_trak(1, b"vide", 1000, cv_stts([(3, 1000)]), 3)], [
      (1, 100),
    ])
    .length()
    .to_int64()
  // 读量口径：每盒 16 字节头；moov / moof 再读盒体窗口（盒长 − 8）。ftyp 16 + moov 16 + 体 (moov_len − 8) + 只剩 7 字节（下一个盒头读不满 → 停）
  let budget = 16L + 16L + (moov_len - 8L) + 7L
  let (tracks, layout) = cv_run(r, budget~)
  let v = cv_str(cv_sampling(tracks, 1))
  println(
    "反例1：budget=\{budget} served=\{r.served} frags=\{layout.frags.length()} top_scan_complete=\{layout.top_scan_complete} sampling=\{v}",
  )
  assert_eq(layout.frags.length(), 0)
  assert_eq(layout.top_scan_complete, false)
  // 【勘误·夹具自检】fw_ftyp 实物 = 8（盒头）+ 4（isom）+ 12（零）= 24；初版写 20L 是夹具自检写错，会在产品断言之前先倒——只改自检，不改期望
  assert_eq(ftyp_len, 24L)
  assert_eq(v, "None")
}

///|
/// 【反例 1b-1】预算在 moof 体之前用完（moof 头读满、体读 0 字节），且当前 moof 已是最后一盒：
/// 遍历游标走到文件尾 → 按遍历语义 top_scan_complete=true（实测记录），但 frag_any=false（一条分片没扫到）→ 两标志一真一假同时成立；期望 sampling None
async test "反例1b-1·预算在 moof 体前耗尽、moof 是最后一盒 → top_scan_complete=true 而 frags=0（实测记录）→ 期望 sampling None" {
  let moov = cv_moov([cv_trak(1, b"vide", 1000, cv_stts([(3, 1000)]), 3)], [
    (1, 100),
  ])
  let m1 = fw_moof(1, cv_traf(1, 0x0, 0, [fw_trun(0x100, 0, [100, 100], [])]))
  let f = fw_ftyp() + moov + m1
  let r = cv_sparse(cv_total([f]), cv_pieces([f]))
  // ftyp 16 + moov 16 + 体 (moov_len − 8) + moof 头 16 = 预算归零 → moof 体读 0；moof 是最后一盒 → 游标到尾
  let budget = 16L + 16L + (moov.length().to_int64() - 8L) + 16L
  let (tracks, layout) = cv_run(r, budget~)
  let v = cv_str(cv_sampling(tracks, 1))
  println(
    "反例1b-1：budget=\{budget} served=\{r.served} reads=\{r.reads} frags=\{layout.frags.length()} top_scan_complete=\{layout.top_scan_complete} sampling=\{v}",
  )
  assert_eq(layout.frags.length(), 0)
  assert_eq(layout.top_scan_complete, true)
  assert_eq(v, "None")
}

///|
/// 【反例 1b-2】同上，但 moof 后面还有 mdat：预算归零后下一个盒头读空 → 遍历提前停 → top_scan_complete=false、frag_any=false
async test "反例1b-2·预算在 moof 体前耗尽、后面另有 mdat → top_scan_complete=false、frags=0（实测记录）→ 期望 sampling None" {
  let f = cv_frag_file(init_stts=cv_stts([(3, 1000)]), init_stsz=3)
  let r = cv_sparse(cv_total([f]), cv_pieces([f]))
  let moov_len = cv_moov([cv_trak(1, b"vide", 1000, cv_stts([(3, 1000)]), 3)], [
      (1, 100),
    ])
    .length()
    .to_int64()
  let budget = 16L + 16L + (moov_len - 8L) + 16L
  let (tracks, layout) = cv_run(r, budget~)
  let v = cv_str(cv_sampling(tracks, 1))
  println(
    "反例1b-2：budget=\{budget} served=\{r.served} reads=\{r.reads} frags=\{layout.frags.length()} top_scan_complete=\{layout.top_scan_complete} sampling=\{v}",
  )
  assert_eq(layout.frags.length(), 0)
  assert_eq(layout.top_scan_complete, false)
  assert_eq(v, "None")
}

///|
/// 【对照 7】Reader 真短读但预算充足：moof#1 体那次读只给一半（与预算无关），之后 mdat 盒头照常读到（遍历走完 → top_scan_complete=true）。
/// 这不是预算中止：缺证（第一片 trun 行切半）→ 轨 1 期望 None；无关轨 2（无分片、stts 齐全）仍要报 3|true|1000/1000。
async test "对照7·Reader 短读（预算够、后面仍能读）→ 轨 1 None、无关轨 2 照报 3|true|1000/1000、top_scan_complete=true" {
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
  let r = cv_sparse_short(
    cv_total([f]),
    cv_pieces([f]),
    moof_body_at,
    m1.length() - 8 - 4,
  )
  let (tracks, layout) = cv_run(r)
  let v1 = cv_str(cv_sampling(tracks, 1))
  let v2 = cv_str(cv_sampling(tracks, 2))
  println(
    "对照7：budget=67108864 served=\{r.served} reads=\{r.reads} frags=\{layout.frags.length()} top_scan_complete=\{layout.top_scan_complete} 轨1=\{v1} 轨2=\{v2}",
  )
  assert_eq(layout.top_scan_complete, true)
  assert_eq(cv_track_count(tracks), 2)
  assert_eq(v1, "None")
  assert_eq(v2, "3|true|1000/1000")
}

///|
/// 【反例 2】空 stts（0 条）却 stsz 写 5：矛盾 → 期望 sampling None（零不是事实，是矛盾）
async test "反例2·空 stts 与非零 stsz 冲突 → 期望 sampling None" {
  let moov = cv_moov([cv_trak(1, b"vide", 1000, cv_stts([]), 5)], [])
  let f = fw_ftyp() + moov + fw_box(b"mdat", fw_zeros(16))
  let (tracks, _) = cv_run(cv_sparse(cv_total([f]), cv_pieces([f])))
  let v = cv_str(cv_sampling(tracks, 1))
  println("反例2：sampling=\{v}")
  assert_eq(v, "None")
}

///|
/// 【反例 3】完整 moof 顶层头但体短读（预算把第一片 moof 体切在 trun 行中间）：声明多于可解析 → 期望 None
async test "反例3·moof 头完整、体短读（trun 行切半）→ 期望 sampling None" {
  let f = cv_frag_file()
  let r = cv_sparse(cv_total([f]), cv_pieces([f]))
  let moov = cv_moov(
    [cv_trak(1, b"vide", 1000, fw_box(b"stts", fw_zeros(8)), 0)],
    [(1, 100)],
  )
  let m1 = fw_moof(1, cv_traf(1, 0x0, 0, [fw_trun(0x100, 0, [100, 100], [])]))
  let m1_len = m1.length().to_int64()
  // ftyp 16 + moov 16 + 体 + moof 头 16 + moof 体只给到 trun 两条时长行（8 字节）的前 4 字节（体窗口 = 盒长 − 8）
  let budget = 16L +
    16L +
    (moov.length().to_int64() - 8L) +
    16L +
    (m1_len - 8L - 4L)
  let (tracks, layout) = cv_run(r, budget~)
  let v = cv_str(cv_sampling(tracks, 1))
  println(
    "反例3：budget=\{budget} served=\{r.served} frags=\{layout.frags.length()} complete=\{layout.top_scan_complete} sampling=\{v}",
  )
  assert_eq(layout.frags.length(), 1)
  assert_eq(v, "None")
}

///|
/// 【反例 4】1 MiB moof 窗口之外还有第二条 trun：moof#1 = mfhd + traf#1(tfhd, trun[100,100]) + free(≈1 MiB) + traf#2(tfhd, trun[200,200])；
/// 产品只读 1 MiB 窗口 → 第二条 trun 没扫到。稀疏 Reader 只存三段真实字节，中间 1 MiB 零。期望：全轨数缺证 → None
async test "反例4·moof 超 1 MiB 窗口、窗外还有第二条 trun → 期望 sampling None（窗口外缺证）" {
  let moov = cv_moov(
    [cv_trak(1, b"vide", 1000, fw_box(b"stts", fw_zeros(8)), 0)],
    [(1, 100)],
  )
  let traf1 = cv_traf(1, 0x0, 0, [fw_trun(0x100, 0, [100, 100], [])])
  // free 盒用 largesize 头（size=1 + 64 位长），总长（含 16 字节头）= free_len；中间全是 0，稀疏 Reader 不存
  let free_len = 1048576L + 512L
  let free_hdr = fw_be32(1) + b"free" + fw_be64(free_len)
  let traf2 = cv_traf(1, 0x0, 0, [fw_trun(0x100, 0, [200, 200], [])])
  let mfhd = fw_box(b"mfhd", fw_zeros(4) + fw_be32(1))
  // moof 用 largesize 头（16 字节）；体 = mfhd + traf1 + free + traf2
  let moof_total = 16L +
    mfhd.length().to_int64() +
    traf1.length().to_int64() +
    free_len +
    traf2.length().to_int64()
  let ftyp = fw_ftyp()
  let moov_b = moov
  let moof_hdr = fw_be32(1) + b"moof" + fw_be64(moof_total)
  let mdat = fw_box(b"mdat", fw_zeros(16))
  let off_moov = ftyp.length().to_int64()
  let off_moof = off_moov + moov_b.length().to_int64()
  let off_head = off_moof
  let head_part = moof_hdr + mfhd + traf1
  let off_free = off_head + head_part.length().to_int64()
  let off_traf2 = off_free + free_len
  let off_mdat = off_traf2 + traf2.length().to_int64()
  let size = off_mdat + mdat.length().to_int64()
  let r = cv_sparse(size, [
    (0L, ftyp),
    (off_moov, moov_b),
    (off_head, head_part),
    (off_free, free_hdr),
    (off_traf2, traf2),
    (off_mdat, mdat),
  ])
  let (tracks, layout) = cv_run(r)
  let v = cv_str(cv_sampling(tracks, 1))
  println(
    "反例4：moof 声明 \{moof_total} B（窗口 1048576）、served=\{r.served} frags=\{layout.frags.length()} complete=\{layout.top_scan_complete} sampling=\{v}",
  )
  assert_true(moof_total > 1048576L)
  assert_eq(v, "None")
}

///|
/// 【反例 5】完整第一片后只有下一片的头（8 字节 moof 头就到文件尾）：声明越过文件尾 → 期望 None；无关轨 2（无分片、stts 齐全）仍要能报
async test "反例5·完整第一片后只有下一片头 → 轨 1 None；无关轨 2 仍报 3|true|1000/1000" {
  let moov = cv_moov(
    [
      cv_trak(1, b"vide", 1000, fw_box(b"stts", fw_zeros(8)), 0),
      cv_trak(2, b"vide", 1000, cv_stts([(3, 1000)]), 3),
    ],
    [(1, 100)],
  )
  let m1 = fw_moof(1, cv_traf(1, 0x0, 0, [fw_trun(0x100, 0, [100, 100], [])]))
  let next_head = fw_be32(1000) + b"moof"
  let f = fw_ftyp() + moov + m1 + next_head
  let (tracks, layout) = cv_run(cv_sparse(cv_total([f]), cv_pieces([f])))
  let v1 = cv_str(cv_sampling(tracks, 1))
  let v2 = cv_str(cv_sampling(tracks, 2))
  println(
    "反例5：frags=\{layout.frags.length()} complete=\{layout.top_scan_complete} 轨1=\{v1} 轨2=\{v2}",
  )
  assert_eq(layout.top_scan_complete, false)
  assert_eq(cv_track_count(tracks), 2)
  assert_eq(v1, "None")
  assert_eq(v2, "3|true|1000/1000")
}

///|
/// 【反例 6】完整第一片后下一片子盒截断（traf 里 trun 声明 2 条只给 1 行就到文件尾）：→ 轨 1 None
async test "反例6·下一片子盒截断（trun 声明多于行、文件尾）→ 期望 sampling None" {
  let moov = cv_moov(
    [cv_trak(1, b"vide", 1000, fw_box(b"stts", fw_zeros(8)), 0)],
    [(1, 100)],
  )
  let m1 = fw_moof(1, cv_traf(1, 0x0, 0, [fw_trun(0x100, 0, [100, 100], [])]))
  // 第二片：moof 头 + mfhd + traf 头 + tfhd + trun 头（声明 2）+ 1 行 → 到文件尾（traf / moof 声明都越过尾）
  let trun_cut = fw_box(b"trun", fw_be32(0x100) + fw_be32(2) + fw_be32(100))
  let m2 = fw_box(
    b"moof",
    fw_box(b"mfhd", fw_zeros(4) + fw_be32(2)) +
    fw_box(b"traf", fw_tfhd(1, 0x0) + trun_cut),
  )
  let f = fw_ftyp() + moov + m1 + m2
  let (tracks, layout) = cv_run(cv_sparse(cv_total([f]), cv_pieces([f])))
  let v1 = cv_str(cv_sampling(tracks, 1))
  println(
    "反例6：frags=\{layout.frags.length()} complete=\{layout.top_scan_complete} 轨1=\{v1}",
  )
  assert_eq(v1, "None")
}

///|
/// ctts（50 条重排偏移）与 elst（1 条编辑）都不改解码采样三项：期望 50|true|512/12800
async test "ctts 与编辑表对解码采样值无影响 → 50|true|512/12800" {
  let ctts_entries : Array[(Int32, Int32)] = []
  let mut i = 0
  while i < 50 {
    ctts_entries.push((1, if i == 0 { 1024 } else { 0 }))
    i = i + 1
  }
  let stts = cv_stts([(50, 512)])
  let moov = cv_moov(
    [
      cv_trak(
        1,
        b"vide",
        12800,
        stts,
        50,
        ctts=cv_ctts(ctts_entries),
        elst=true,
      ),
    ],
    [],
  )
  let f = fw_ftyp() + moov + fw_box(b"mdat", fw_zeros(16))
  let (tracks, _) = cv_run(cv_sparse(cv_total([f]), cv_pieces([f])))
  assert_eq(cv_str(cv_sampling(tracks, 1)), "50|true|512/12800")
}

///|
// MP4/MOV QuickTime 章节列表（mp4chap1）白盒：同步分层回归——认定（pick）/ 样本表（samples）/ 时间基（time_base）/ 标题（title）各自独立核。
// 不读 I/O；读样本的异步半边在 probe.mbt，由 mp4_chap_test.mbt 走公开入口核。
// 夹具自带（白盒包看不到黑盒助手）：字节全部手排，不造媒体。

///|
fn cw_box(t : Bytes, body : Bytes) -> Bytes {
  let n = (8 + body.length()).to_int64()
  Bytes::from_array([
    ((n >> 24) & 0xFF).to_byte(),
    ((n >> 16) & 0xFF).to_byte(),
    ((n >> 8) & 0xFF).to_byte(),
    (n & 0xFF).to_byte(),
  ]) +
  t +
  body
}

///|
fn cw_be64(n : Int64) -> Bytes {
  Bytes::from_array([
    ((n >> 56) & 0xFF).to_byte(),
    ((n >> 48) & 0xFF).to_byte(),
    ((n >> 40) & 0xFF).to_byte(),
    ((n >> 32) & 0xFF).to_byte(),
    ((n >> 24) & 0xFF).to_byte(),
    ((n >> 16) & 0xFF).to_byte(),
    ((n >> 8) & 0xFF).to_byte(),
    (n & 0xFF).to_byte(),
  ])
}

///|
fn cw_be32(n : Int32) -> Bytes {
  cw_be64(n.to_int64())[4:].to_owned()
}

///|
fn cw_be16(n : Int32) -> Bytes {
  Bytes::from_array([((n >> 8) & 0xFF).to_byte(), (n & 0xFF).to_byte()])
}

///|
fn cw_zeros(n : Int32) -> Bytes {
  Bytes::makei(n, fn(_) { b'\x00' })
}

///|
fn cw_mat() -> Bytes {
  cw_be32(0x00010000) +
  cw_zeros(8) +
  cw_zeros(4) +
  cw_be32(0x00010000) +
  cw_zeros(4) +
  cw_zeros(8) +
  cw_be32(0x40000000)
}

///|
/// tkhd v0：flags 低 24 位（bit0 = track_enabled）
fn cw_tkhd(id : Int32, flags : Int32) -> Bytes {
  cw_box(
    b"tkhd",
    cw_be32(flags) +
    cw_zeros(4) +
    cw_zeros(4) +
    cw_be32(id) +
    cw_zeros(4) +
    cw_zeros(4) +
    cw_zeros(8) +
    cw_zeros(8) +
    cw_mat() +
    cw_be32(0) +
    cw_be32(0),
  )
}

///|
fn cw_mdhd(ts : Int32) -> Bytes {
  cw_box(
    b"mdhd",
    cw_zeros(4) +
    cw_zeros(4) +
    cw_zeros(4) +
    cw_be32(ts) +
    cw_be32(1000) +
    cw_be16(0x55C4) +
    cw_be16(0),
  )
}

///|
fn cw_hdlr(h : Bytes) -> Bytes {
  cw_box(b"hdlr", cw_zeros(4) + cw_zeros(4) + h + cw_zeros(12) + b"\x00")
}

///|
fn cw_tref(ids : Array[Int32]) -> Bytes {
  let mut body = b""
  for i in ids {
    body = body + cw_be32(i)
  }
  cw_box(b"tref", cw_box(b"chap", body))
}

///|
/// stsd：声明 declared 条、实际写 written 条 text 条目（每条 8 字节保留 + 24 字节描述占位）
fn cw_stsd(declared : Int32, written~ : Int32 = 1) -> Bytes {
  let e = cw_box(b"text", cw_zeros(8) + cw_zeros(24))
  let mut body = cw_zeros(4) + cw_be32(declared)
  let mut i = 0
  while i < written {
    body = body + e
    i = i + 1
  }
  cw_box(b"stsd", body)
}

///|
fn cw_stts(runs : Array[(Int32, Int32)]) -> Bytes {
  let mut body = cw_zeros(4) + cw_be32(runs.length())
  for r in runs {
    let (c, d) = r
    body = body + cw_be32(c) + cw_be32(d)
  }
  cw_box(b"stts", body)
}

///|
fn cw_stsz(sizes : Array[Int32]) -> Bytes {
  let mut body = cw_zeros(4) + cw_be32(0) + cw_be32(sizes.length())
  for s in sizes {
    body = body + cw_be32(s)
  }
  cw_box(b"stsz", body)
}

///|
fn cw_stco(offs : Array[Int32]) -> Bytes {
  let mut body = cw_zeros(4) + cw_be32(offs.length())
  for o in offs {
    body = body + cw_be32(o)
  }
  cw_box(b"stco", body)
}

///|
fn cw_stsc(e : Array[(Int32, Int32, Int32)]) -> Bytes {
  let mut body = cw_zeros(4) + cw_be32(e.length())
  for (a, b, c) in e {
    body = body + cw_be32(a) + cw_be32(b) + cw_be32(c)
  }
  cw_box(b"stsc", body)
}

///|
/// edts/elst v0：每条 (segment_duration, media_time 有符号, rate 1.0)
fn cw_edts(entries : Array[(Int32, Int32)]) -> Bytes {
  let mut body = cw_zeros(4) + cw_be32(entries.length())
  for (seg, media) in entries {
    let mt = if media < 0 {
      cw_be32((media.to_int64() + 0x100000000L).to_int())
    } else {
      cw_be32(media)
    }
    body = body + cw_be32(seg) + mt + cw_be32(0x00010000)
  }
  cw_box(b"edts", cw_box(b"elst", body))
}

///|
/// 一条文本轨（handler / tkhd flags / edts / tref / stbl 自定）
fn cw_text_trak(
  id : Int32,
  flags : Int32,
  handler : Bytes,
  stbl : Bytes,
  edts~ : Bytes = b"",
  tref~ : Bytes = b"",
  ts~ : Int32 = 1000,
) -> Bytes {
  cw_box(
    b"trak",
    cw_tkhd(id, flags) +
    edts +
    tref +
    cw_box(b"mdia", cw_mdhd(ts) + cw_hdlr(handler) + cw_box(b"minf", stbl)),
  )
}

///|
/// 一条已启用视频轨，tref/chap → ids
fn cw_video_trak(id : Int32, ids : Array[Int32], flags~ : Int32 = 1) -> Bytes {
  let v_stbl = cw_box(
    b"stbl",
    cw_box(b"stsd", cw_zeros(4) + cw_be32(1) + cw_box(b"avc1", cw_zeros(78))) +
    cw_stsc([(1, 1, 1)]) +
    cw_stts([(1, 100)]) +
    cw_stsz([10]) +
    cw_stco([1024]),
  )
  cw_box(
    b"trak",
    cw_tkhd(id, flags) +
    cw_tref(ids) +
    cw_box(b"mdia", cw_mdhd(1000) + cw_hdlr(b"vide") + cw_box(b"minf", v_stbl)),
  )
}

///|
fn cw_moov(children : Bytes) -> Bytes {
  cw_box(
    b"moov",
    cw_box(
      b"mvhd",
      cw_zeros(4) +
      cw_zeros(8) +
      cw_be32(1000) +
      cw_be32(1000) +
      cw_be32(0x00010000) +
      cw_be16(0x0100) +
      cw_be16(0) +
      cw_zeros(8) +
      cw_mat() +
      cw_zeros(24) +
      cw_be32(3),
    ) +
    children,
  )
}

///|
/// 解析 moov → 填 movie_timescale（iso_parse_moov_infos 不填，真实链路由 iso_top_box 填）→ 返回 traks
fn cw_traks(moov : Bytes) -> Array[TrakInfo] {
  let (_, traks, _) = iso_parse_moov_infos(moov, 8, moov.length())
  for t in traks {
    t.movie_timescale = 1000
  }
  traks
}

///|
/// 两样本章节 stbl：stts (1,1000)×2、尺寸、块偏移、stsc (1,2,1)
fn cw_chap_stbl(sizes : Array[Int32], offset : Int32) -> Bytes {
  cw_box(
    b"stbl",
    cw_stsd(1) +
    cw_stts([(1, 1000), (1, 1000)]) +
    cw_stsz(sizes) +
    cw_stco([offset]) +
    cw_stsc([(1, 2, 1)]),
  )
}

///|
test "mp4chap1 白盒 L1 认定：已启用 + chap → 文本轨 认定；未启用 / handler 非 text / 引用不存在 / 自引 / 环 → 不认；重复引用同一 id 只认一次；两个列表取 moov 顺序第一个；目标轨 id 不唯一 → 不认（不猜哪条）" {
  let st = cw_chap_stbl([3, 3], 2000)
  let base = fn(c : Bytes) { cw_traks(cw_moov(cw_video_trak(1, [2]) + c)) }
  // 正例
  let t_ok = base(cw_text_trak(2, 0, b"text", st))
  let p = iso_chapter_pick(t_ok)
  assert_eq(p is Some(_), true)
  assert_eq(t_ok[1].info.is_chapter, true)
  // 认定返回的是轨的副本：样本表 / 时间基要能在副本上独立展开（probe 层就是这么用的）
  let pc = p.unwrap()
  assert_eq(iso_chapter_samples(pc) is Some(_), true)
  assert_eq(iso_chapter_time_base(pc) is Some(_), true)
  // 未启用
  let t_dis = cw_traks(
    cw_moov(cw_video_trak(1, [2], flags=0) + cw_text_trak(2, 0, b"text", st)),
  )
  assert_eq(iso_chapter_pick(t_dis) is Some(_), false)
  // handler 非 text
  let t_h = base(cw_text_trak(2, 0, b"subt", st))
  assert_eq(iso_chapter_pick(t_h) is Some(_), false)
  // 引用不存在 / 自引
  assert_eq(
    iso_chapter_pick(
      cw_traks(cw_moov(cw_video_trak(1, [7]) + cw_text_trak(2, 0, b"text", st))),
    )
    is Some(_),
    false,
  )
  assert_eq(
    iso_chapter_pick(
      cw_traks(cw_moov(cw_video_trak(1, [1]) + cw_text_trak(2, 0, b"text", st))),
    )
    is Some(_),
    false,
  )
  // 环：文本轨自己也发 chap
  let t_cyc = base(cw_text_trak(2, 0, b"text", st, tref=cw_tref([1])))
  assert_eq(iso_chapter_pick(t_cyc) is Some(_), false)
  assert_eq(t_cyc[1].info.is_chapter, false)
  // 重复引用同一 id
  let t_dup = cw_traks(
    cw_moov(cw_video_trak(1, [2, 2]) + cw_text_trak(2, 0, b"text", st)),
  )
  let pd = iso_chapter_pick(t_dup)
  assert_eq(pd is Some(_), true)
  assert_eq(t_dup[1].info.is_chapter, true)
  // 两个列表：取第一个（轨 1 → 2），轨 4 不认定
  let t_two = cw_traks(
    cw_moov(
      cw_video_trak(1, [2]) +
      cw_text_trak(2, 0, b"text", st) +
      cw_video_trak(3, [4]) +
      cw_text_trak(4, 0, b"text", st),
    ),
  )
  let pt = iso_chapter_pick(t_two)
  assert_eq(pt is Some(_), true)
  assert_eq((t_two[1].info.is_chapter, t_two[3].info.is_chapter), (true, false))
  // 目标轨 id 不唯一（两条 text 都是 id 2）→ 不认
  let t_amb = cw_traks(
    cw_moov(
      cw_video_trak(1, [2]) +
      cw_text_trak(2, 0, b"text", st) +
      cw_text_trak(2, 0, b"text", st),
    ),
  )
  assert_eq(iso_chapter_pick(t_amb) is Some(_), false)
}

///|
test "mp4chap1 白盒 L2 样本表：stts 条目展开 + 索引偏移；stts 坏 / stsz 数不符 / 索引坏 / stsd 计数不符 / stsc 描述索引非 1 → None；远偏移只是标题读不到，样本表本身仍 Some；轨认定不受样本表影响" {
  let st = cw_chap_stbl([3, 3], 2000)
  let traks = cw_traks(
    cw_moov(cw_video_trak(1, [2]) + cw_text_trak(2, 0, b"text", st)),
  )
  let c = traks[1]
  assert_eq((c.info.stsd_count_ok, c.info.stsd_bad), (true, false))
  let s = iso_chapter_samples(c)
  assert_eq(s is Some(_), true)
  let s = s.unwrap()
  assert_eq(s.length(), 2)
  assert_eq((s[0].offset, s[0].size, s[0].start), (2000L, 3, 0L))
  assert_eq((s[1].offset, s[1].size, s[1].start), (2003L, 3, 1000L))
  // 远偏移：样本表仍可展开（标题由外层按 mdat 载荷判）
  let far = cw_traks(
    cw_moov(
      cw_video_trak(1, [2]) +
      cw_text_trak(2, 0, b"text", cw_chap_stbl([3, 3], 0x7FFFFFF0)),
    ),
  )
  let sf = iso_chapter_samples(far[1])
  assert_eq(sf is Some(_), true)
  assert_eq(sf.unwrap()[0].offset, 2147483632L)
  // stts 坏：条目装不满（声明 2 条只给 1 条 + 2 字节）
  let bad_stts = cw_be32(8 + 8 + 14) +
    b"stts" +
    cw_zeros(4) +
    cw_be32(2) +
    cw_be32(1) +
    cw_be32(1000) +
    cw_be16(0)
  let stbl_bad = cw_box(
    b"stbl",
    cw_stsd(1) +
    bad_stts +
    cw_stsz([3, 3]) +
    cw_stco([2000]) +
    cw_stsc([(1, 2, 1)]),
  )
  let tb = cw_traks(
    cw_moov(cw_video_trak(1, [2]) + cw_text_trak(2, 0, b"text", stbl_bad)),
  )
  assert_eq(iso_chapter_samples(tb[1]) is Some(_), false)
  // 轨仍认定（不因样本表坏丢掉已证轨）
  assert_eq(iso_chapter_pick(tb) is Some(_), true)
  assert_eq(tb[1].info.is_chapter, true)
  // stsz 数不符
  let stbl_sz = cw_box(
    b"stbl",
    cw_stsd(1) +
    cw_stts([(1, 1000), (1, 1000)]) +
    cw_stsz([3]) +
    cw_stco([2000]) +
    cw_stsc([(1, 1, 1)]),
  )
  assert_eq(
    iso_chapter_samples(
      cw_traks(
        cw_moov(cw_video_trak(1, [2]) + cw_text_trak(2, 0, b"text", stbl_sz)),
      )[1],
    )
    is Some(_),
    false,
  )
  // stco 32 位偏移按无符号读：写成 -8 的条目读成 4294967288（不是负数）→ 样本表仍可展开，标题由外层按 mdat 载荷判（不在载荷内 → None）
  let stbl_neg = cw_box(
    b"stbl",
    cw_stsd(1) +
    cw_stts([(1, 1000), (1, 1000)]) +
    cw_stsz([3, 3]) +
    cw_stco([-8]) +
    cw_stsc([(1, 2, 1)]),
  )
  let tn = cw_traks(
    cw_moov(cw_video_trak(1, [2]) + cw_text_trak(2, 0, b"text", stbl_neg)),
  )
  let sn = iso_chapter_samples(tn[1])
  assert_eq(sn is Some(_), true)
  assert_eq(sn.unwrap()[0].offset, 4294967288L)
  // stsd 声明 2 实 1 → stsd_count_ok false → None（盒：size@0、类型@4、ver/flags@8、count@12、首条目 size@16）
  let sd_raw = cw_stsd(2, written=1)
  assert_eq(
    (sd_raw.length(), iso_uint(sd_raw, 12, 4), iso_uint(sd_raw, 16, 4)),
    (56, 2L, 40L),
  )
  let stbl_sd = cw_box(
    b"stbl",
    sd_raw +
    cw_stts([(1, 1000), (1, 1000)]) +
    cw_stsz([3, 3]) +
    cw_stco([2000]) +
    cw_stsc([(1, 2, 1)]),
  )
  // 直接对 stbl 跑解析：stsd 的计数事实
  let info_sd = iso_parse_stbl(stbl_sd, 8, stbl_sd.length(), iso_default_mdia())
  assert_eq(
    (info_sd.stsd_seen, info_sd.stsd_count, info_sd.stsd_count_ok),
    (true, 2, false),
  )
  let tsd = cw_traks(
    cw_moov(cw_video_trak(1, [2]) + cw_text_trak(2, 0, b"text", stbl_sd)),
  )
  assert_eq((tsd[1].info.stsd_seen, tsd[1].info.stsd_count), (true, 2))
  assert_eq(tsd[1].info.stsd_count_ok, false)
  assert_eq(iso_chapter_samples(tsd[1]) is Some(_), false)
  // stsc 描述索引非 1（文本描述只有 1 条）
  let stbl_desc = cw_box(
    b"stbl",
    cw_stsd(1) +
    cw_stts([(1, 1000), (1, 1000)]) +
    cw_stsz([3, 3]) +
    cw_stco([2000]) +
    cw_stsc([(1, 2, 2)]),
  )
  assert_eq(
    iso_chapter_samples(
      cw_traks(
        cw_moov(cw_video_trak(1, [2]) + cw_text_trak(2, 0, b"text", stbl_desc)),
      )[1],
    )
    is Some(_),
    false,
  )
}

///|
test "mp4chap1 白盒 L3 时间基：无 elst 恒等映射；elst 单条 media 0 原样；空编辑 + media 0 整体平移；预滚 media 200 减 200；影片基不整除 / elst 坏 / 样本落在空编辑前 → None；段长 × 时间基溢出 → None" {
  let st = cw_chap_stbl([3, 3], 2000)
  let mk_traks = fn(edts : Bytes) -> Array[TrakInfo] {
    cw_traks(
      cw_moov(cw_video_trak(1, [2]) + cw_text_trak(2, 0, b"text", st, edts~)),
    )
  }
  let (_, m0) = iso_chapter_time_base(mk_traks(b"")[1]).unwrap()
  assert_eq((m0(0L), m0(1000L)), (Some(0L), Some(1000L)))
  // 段长 1000 只盖住 media 0（样本 1000 落在编辑之外）→ 第二个样本映射 None；段长 2000 盖住两个样本 → 原样
  let (_, m1s) = iso_chapter_time_base(mk_traks(cw_edts([(1000, 0)]))[1]).unwrap()
  assert_eq((m1s(0L), m1s(1000L)), (Some(0L), None))
  let (_, m1) = iso_chapter_time_base(mk_traks(cw_edts([(2000, 0)]))[1]).unwrap()
  assert_eq((m1(0L), m1(1000L)), (Some(0L), Some(1000L)))
  let (ts, me) = iso_chapter_time_base(
    mk_traks(cw_edts([(500, -1), (2000, 0)]))[1],
  ).unwrap()
  assert_eq((ts, me(0L), me(1000L)), (1000, Some(500L), Some(1500L)))
  let (_, mp) = iso_chapter_time_base(mk_traks(cw_edts([(1500, 200)]))[1]).unwrap()
  assert_eq((mp(200L), mp(1000L)), (Some(0L), Some(800L)))
  // 不整除：mvhd 时间基 3、媒体基 1000 → 1 段长换算不整除
  let moov3 = cw_box(
    b"moov",
    cw_box(
      b"mvhd",
      cw_zeros(4) +
      cw_zeros(8) +
      cw_be32(3) +
      cw_be32(3) +
      cw_be32(0x00010000) +
      cw_be16(0x0100) +
      cw_be16(0) +
      cw_zeros(8) +
      cw_mat() +
      cw_zeros(24) +
      cw_be32(3),
    ) +
    cw_video_trak(1, [2]) +
    cw_text_trak(2, 0, b"text", st, edts=cw_edts([(1, 0)])),
  )
  let t3 = cw_traks(moov3)
  for t in t3 {
    t.movie_timescale = 3
  }
  assert_eq(iso_chapter_time_base(t3[1]) is Some(_), false)
  // elst 版本坏
  let bad = cw_box(
    b"edts",
    cw_box(
      b"elst",
      cw_be32(0x01000000) +
      cw_be32(1) +
      cw_be32(1000) +
      cw_be32(0) +
      cw_be32(0x00010000),
    ),
  )
  let tb = mk_traks(bad)
  assert_eq(tb[1].elst_present, true)
  assert_eq(tb[1].elst_ok, false)
  assert_eq(iso_chapter_time_base(tb[1]) is Some(_), false)
  // 样本落在空编辑之前：elst [(500,-1),(1500,500)]，样本 0 < 500 → None
  let (_, mg) = iso_chapter_time_base(
    mk_traks(cw_edts([(500, -1), (1500, 500)]))[1],
  ).unwrap()
  assert_eq((mg(0L), mg(500L)), (None, Some(500L)))
  // 溢出：媒体基 1e9、6 条段长 0x7FFFFFFF（每条 seg × mts ≈ 2.1e18；到第 6 条累计 acc ≈ 1.07e10 > Int64 ÷ 1e9 → acc × mts 会回绕）→ None
  // （media_time 各不相同：mp4chap2 起同一 media_time 出现两次算不可靠映射）
  let big_segs : Array[(Int32, Int32)] = [
    (0x7FFFFFFF, 0),
    (0x7FFFFFFF, 1),
    (0x7FFFFFFF, 2),
    (0x7FFFFFFF, 3),
    (0x7FFFFFFF, 4),
    (0x7FFFFFFF, 5),
  ]
  let tst = cw_box(
    b"stbl",
    cw_stsd(1) +
    cw_stts([(1, 1000)]) +
    cw_stsz([3]) +
    cw_stco([2000]) +
    cw_stsc([(1, 1, 1)]),
  )
  let ovf = cw_traks(
    cw_moov(
      cw_video_trak(1, [2]) +
      cw_text_trak(2, 0, b"text", tst, edts=cw_edts(big_segs), ts=1_000_000_000),
    ),
  )
  assert_eq(iso_chapter_time_base(ovf[1]) is Some(_), false)
  // 对照：媒体基 1000、6 条各 100000 tick、media 首尾相接（0 / 100000 / 200000 …）→ 不溢出、不重叠、段起点可整除 → 有映射
  let ok_segs : Array[(Int32, Int32)] = [
    (100000, 0),
    (100000, 100000),
    (100000, 200000),
    (100000, 300000),
    (100000, 400000),
    (100000, 500000),
  ]
  let ok_big = cw_traks(
    cw_moov(
      cw_video_trak(1, [2]) +
      cw_text_trak(2, 0, b"text", tst, edts=cw_edts(ok_segs)),
    ),
  )
  assert_eq(iso_chapter_time_base(ok_big[1]) is Some(_), true)
  // 有效多段：两段首尾相接的编辑（media 0 段 1500、media 1500 段 500）→ 样本 0 / 1000 / 1400 各落在第一段、1500 起落第二段、2000 落在外面
  let multi = cw_edts([(1500, 0), (500, 1500)])
  let tm = cw_traks(
    cw_moov(
      cw_video_trak(1, [2]) +
      cw_text_trak(2, 0, b"text", cw_chap_stbl([3, 3, 3], 2000), edts=multi),
    ),
  )
  let (_, mm) = iso_chapter_time_base(tm[1]).unwrap()
  assert_eq(
    (mm(0L), mm(1000L), mm(1400L), mm(1500L), mm(1999L), mm(2000L)),
    (Some(0L), Some(1000L), Some(1400L), Some(1500L), Some(1999L), None),
  )
  // 两个不同 media 起点但覆盖区间重叠（media 0 段 1500、media 1000 段 500）→ 不选第一条、整个映射不认
  let overl = cw_edts([(1500, 0), (500, 1000)])
  let to = cw_traks(
    cw_moov(cw_video_trak(1, [2]) + cw_text_trak(2, 0, b"text", st, edts=overl)),
  )
  assert_eq(iso_chapter_time_base(to[1]) is Some(_), false)
  // 限量：4096 条首尾相接的小编辑（每条 1 tick）仍可映射、排序 / 扫描一遍即完
  let many : Array[(Int32, Int32)] = []
  let mut mi = 0
  while mi < 4096 {
    many.push((1, mi))
    mi = mi + 1
  }
  let tmany = cw_traks(
    cw_moov(
      cw_video_trak(1, [2]) +
      cw_text_trak(2, 0, b"text", st, edts=cw_edts(many)),
    ),
  )
  let (_, mmany) = iso_chapter_time_base(tmany[1]).unwrap()
  assert_eq(
    (mmany(0L), mmany(4095L), mmany(4096L)),
    (Some(0L), Some(4095L), None),
  )
}

///|
test "mp4chap1 白盒 L4 标题：16 位字节长 + UTF-8 / UTF-16BE BOM；长度不符 / 超上限 / 非法 UTF-8 / 控制字符 / 空样本 → None" {
  assert_eq(iso_chapter_title(cw_be16(5) + b"Intro"), Some("Intro"))
  let u16 = b"\xFE\xFF" + cw_be16(0x7AE0) + cw_be16(0x8282)
  assert_eq(iso_chapter_title(cw_be16(u16.length()) + u16), Some("章节"))
  assert_eq(iso_chapter_title(cw_be16(2) + b"abcde"), None)
  assert_eq(iso_chapter_title(cw_be16(1) + b"\xC3\x28"), None)
  assert_eq(iso_chapter_title(cw_be16(3) + b"a\x01b"), None)
  assert_eq(iso_chapter_title(cw_be16(0)), None)
  assert_eq(iso_chapter_title(b""), None)
  let long = Bytes::makei(iso_chap_max_text + 1, fn(_) { b'a' })
  assert_eq(iso_chapter_title(cw_be16(long.length()) + long), None)
}

///|
test "mp4chap1 白盒 L5 trak 走查边界：tref 声明越过 trak 尾只读到裁短处；tref 内嵌套 size=0 停；tkhd 短体不借邻盒（enabled 保持 false、id 不借）；hdlr 短体不借邻盒（handler 不成 text）" {
  // tref 声明越过 trak 尾：trak 体只到 chap 的 id 前 1 字节 → id 读不全 → 0 条
  let tref_over = cw_be32(8 + 8 + 8) + b"tref" + cw_be32(16) + b"chap" + b"\x00"
  let trak = cw_box(b"trak", cw_tkhd(1, 1) + tref_over)
  let t = iso_parse_trak_info(trak, 8, trak.length())
  assert_eq(t.info.chap_refs.length(), 0)
  // 恰好完整的 tref → 读到 2
  let tref_ok = cw_box(b"tref", cw_box(b"chap", cw_be32(2)))
  let trak2 = cw_box(b"trak", cw_tkhd(1, 1) + tref_ok)
  assert_eq(iso_parse_trak_info(trak2, 8, trak2.length()).info.chap_refs, [2])
  // chap 声明伸到父外（声明 16）但 trak 恰在 4 字节 id 后结束：id 完整在父内 → 读到 2；父尾再少 1 字节 → 读不到
  let tref_decl_over = cw_be32(8 + 16) +
    b"tref" +
    cw_be32(16) +
    b"chap" +
    cw_be32(2)
  let trak2b = cw_box(b"trak", cw_tkhd(1, 1) + tref_decl_over)
  assert_eq(iso_parse_trak_info(trak2b, 8, trak2b.length()).info.chap_refs, [2])
  let tref_decl_over_short = cw_be32(8 + 15) +
    b"tref" +
    cw_be32(16) +
    b"chap" +
    cw_be32(2)
  let trak2c = cw_box(
    b"trak",
    cw_tkhd(1, 1) +
    tref_decl_over_short[0:tref_decl_over_short.length() - 1].to_owned(),
  )
  assert_eq(
    iso_parse_trak_info(trak2c, 8, trak2c.length()).info.chap_refs.length(),
    0,
  )
  // tref 里第一个子盒 size=0 → 停，不把后面的 chap 算进来
  let tref_zero = cw_box(
    b"tref",
    cw_be32(0) + b"chap" + cw_be32(2) + cw_box(b"chap", cw_be32(3)),
  )
  let trak3 = cw_box(b"trak", cw_tkhd(1, 1) + tref_zero)
  assert_eq(
    iso_parse_trak_info(trak3, 8, trak3.length()).info.chap_refs.length(),
    0,
  )
  // tkhd 短体（只给 12 字节）：flags 读得到（0）但 id 读不到（不借 tref 的字节）
  let tkhd_short = cw_box(b"tkhd", cw_zeros(4) + cw_zeros(4) + cw_zeros(4))
  let trak4 = cw_box(b"trak", tkhd_short + tref_ok)
  let t4 = iso_parse_trak_info(trak4, 8, trak4.length())
  assert_eq((t4.id, t4.info.tkhd_enabled), (0, false))
  // tkhd flags=1 但体只到 flags + 7 → id 借不到
  let tkhd_short2 = cw_box(b"tkhd", cw_be32(1) + cw_zeros(7))
  let t5 = iso_parse_trak_info(
    cw_box(b"trak", tkhd_short2 + tref_ok),
    8,
    8 + 15 + 8 + 16,
  )
  assert_eq((t5.id, t5.info.tkhd_enabled), (0, true))
  // hdlr 短体（体 8 字节：handler_type 读不到）→ handler 空，不是 text
  let hdlr_short = cw_box(b"hdlr", cw_zeros(8))
  let mdia = cw_box(b"mdia", cw_mdhd(1000) + hdlr_short)
  let t6 = iso_parse_trak_info(
    cw_box(b"trak", cw_tkhd(2, 0) + mdia),
    8,
    8 + 8 + 8 + 36 + 8 + 16,
  )
  assert_eq(t6.info.handler == "text", false)
}

///|
/// edts/elst v0，每条 (segment_duration, media_time 有符号, media_rate 16.16)；用于核倍率
fn cw_edts_rate(entries : Array[(Int32, Int32, Int32)]) -> Bytes {
  let mut body = cw_zeros(4) + cw_be32(entries.length())
  for (seg, media, rate) in entries {
    let mt = if media < 0 {
      cw_be32((media.to_int64() + 0x100000000L).to_int())
    } else {
      cw_be32(media)
    }
    body = body + cw_be32(seg) + mt + cw_be32(rate)
  }
  cw_box(b"edts", cw_box(b"elst", body))
}

///|
/// edts/elst v1：每条 (segment_duration u64, media_time i64, media_rate 16.16)
fn cw_edts_v1(entries : Array[(Int64, Int64, Int32)]) -> Bytes {
  let mut body = cw_be32(0x01000000) + cw_be32(entries.length())
  for (seg, media, rate) in entries {
    // 有符号 64 位按补码写（cw_be64 的移位再 & 0xFF 对负数也是补码字节）
    body = body + cw_be64(seg) + cw_be64(media) + cw_be32(rate)
  }
  cw_box(b"edts", cw_box(b"elst", body))
}

///|
/// co64（64 位块偏移）
fn cw_co64(offs : Array[Int64]) -> Bytes {
  let mut body = cw_zeros(4) + cw_be32(offs.length())
  for o in offs {
    body = body + cw_be64(o)
  }
  cw_box(b"co64", body)
}

///|
/// 章节轨 stbl：可选 stsd / 偏移表（stco 或 co64）/ stsc
fn cw_chap_stbl_ex(
  sizes : Array[Int32],
  offset_box : Bytes,
  stsc : Array[(Int32, Int32, Int32)],
  stsd~ : Bytes = cw_stsd(1),
) -> Bytes {
  cw_box(
    b"stbl",
    stsd +
    cw_stts([(1, 1000), (1, 1000)]) +
    cw_stsz(sizes) +
    offset_box +
    cw_stsc(stsc),
  )
}

///|
test "mp4chap2 白盒 L6 标题后的附加 atom（规范：文本后可跟一个或多个 atom）：只解前 n 字节、尾巴按样本界整段跳过合法 atom → 标题照给；坏尾（size<8 / 越过样本尾 / size=0 / 剩 1–7 字节）、长度超界 → None；UTF-16 带尾同；无尾对照不变" {
  // 合法尾巴：一个 16 字节的 glyw atom（size 16 + type + 8 字节体）→ 标题 Intro
  let tail = cw_be32(16) + b"glyw" + cw_zeros(8)
  assert_eq(iso_chapter_title(cw_be16(5) + b"Intro" + tail), Some("Intro"))
  // 两个连续 atom
  let tail2 = cw_be32(16) +
    b"glyw" +
    cw_zeros(8) +
    (cw_be32(12) + b"font" + cw_zeros(4))
  assert_eq(iso_chapter_title(cw_be16(5) + b"Intro" + tail2), Some("Intro"))
  // 坏尾：size 4（< 8）
  assert_eq(
    iso_chapter_title(cw_be16(5) + b"Intro" + cw_be32(4) + b"glyw"),
    None,
  )
  // 坏尾：size 越过样本尾（声明 100、只剩 12）
  assert_eq(
    iso_chapter_title(
      cw_be16(5) + b"Intro" + cw_be32(100) + b"glyw" + cw_zeros(4),
    ),
    None,
  )
  // 坏尾：size 0
  assert_eq(
    iso_chapter_title(
      cw_be16(5) + b"Intro" + cw_be32(0) + b"glyw" + cw_zeros(8),
    ),
    None,
  )
  // 坏尾：剩 1 字节 / 7 字节（截断）
  assert_eq(iso_chapter_title(cw_be16(5) + b"Intro" + b"\x00"), None)
  assert_eq(iso_chapter_title(cw_be16(5) + b"Intro" + cw_zeros(7)), None)
  // 长度超界：n 比样本剩余多 1
  assert_eq(iso_chapter_title(cw_be16(6) + b"Intro"), None)
  // UTF-16 带合法尾：BOM FEFF + 两字（章节）+ 尾
  let u16 = b"\xFE\xFF" + cw_be16(0x7AE0) + cw_be16(0x8282)
  assert_eq(
    iso_chapter_title(cw_be16(u16.length()) + u16 + tail),
    Some("章节"),
  )
  // 无尾对照不变
  assert_eq(iso_chapter_title(cw_be16(5) + b"Intro"), Some("Intro"))
}

///|
test "mp4chap2 白盒 L7 认定的 id 唯一按全部轨算：同 id 一条 text 一条 vide（两序）→ 不认；引用 0 号 → 不认；无 tkhd（id 0）的 text 轨不当候选；同号且其中一条自带 chap 引用 → 不认；tkhd 只有 flags 没 id → id 0 不认" {
  let st = cw_chap_stbl([3, 3], 2000)
  // 同 id 2：text（候选）+ vide（非候选）：旧实现只在 text 里数 hits=1 → 认；新按全部轨数 2 → 不认
  let t_a = cw_traks(
    cw_moov(
      cw_video_trak(1, [2]) +
      cw_text_trak(2, 0, b"text", st) +
      cw_video_trak(2, []),
    ),
  )
  assert_eq(iso_chapter_pick(t_a) is Some(_), false)
  assert_eq(t_a[1].info.is_chapter, false)
  let t_b = cw_traks(
    cw_moov(
      cw_video_trak(1, [2]) +
      cw_video_trak(2, []) +
      cw_text_trak(2, 0, b"text", st),
    ),
  )
  assert_eq(iso_chapter_pick(t_b) is Some(_), false)
  // 引用 0 号：没有 id 0 的轨、也不该把「没 tkhd 的 text 轨」当候选
  let t_c = cw_traks(
    cw_moov(
      cw_video_trak(1, [0]) +
      cw_box(
        b"trak",
        cw_box(b"mdia", cw_mdhd(1000) + cw_hdlr(b"text") + cw_box(b"minf", st)),
      ),
    ),
  )
  assert_eq(iso_chapter_pick(t_c) is Some(_), false)
  // 同号且其中一条自带 chap 引用：引用者 1 指向 2，轨 2 有两条（一条带 chap 指回 1）→ 不认
  let t_d = cw_traks(
    cw_moov(
      cw_video_trak(1, [2]) +
      cw_text_trak(2, 0, b"text", st) +
      cw_text_trak(2, 0, b"text", st, tref=cw_tref([1])),
    ),
  )
  assert_eq(iso_chapter_pick(t_d) is Some(_), false)
  // tkhd 只有 flags（体 4 字节）→ id 读不到 = 0 → 引用 2 找不到它
  let tkhd_flags_only = cw_box(b"tkhd", cw_be32(3))
  let t_e = cw_traks(
    cw_moov(
      cw_video_trak(1, [2]) +
      cw_box(
        b"trak",
        tkhd_flags_only +
        cw_box(b"mdia", cw_mdhd(1000) + cw_hdlr(b"text") + cw_box(b"minf", st)),
      ),
    ),
  )
  assert_eq((t_e[1].id, t_e[1].info.tkhd_enabled), (0, true))
  assert_eq(iso_chapter_pick(t_e) is Some(_), false)
}

///|
test "mp4chap2 白盒 L8 认定门槛按实际描述：stsd 首条目不是 text（subt）→ 认定仍是章节轨但样本表 None；stsc 选第 2 条描述（stsd 两条）→ None；co64 偏移 Int64 极大 + 尺寸 → 加法回绕 → None" {
  // 首条目 subt（非文本）
  let stbl_subt = cw_box(
    b"stbl",
    cw_box(b"stsd", cw_zeros(4) + cw_be32(1) + cw_box(b"subt", cw_zeros(32))) +
    cw_stts([(1, 1000), (1, 1000)]) +
    cw_stsz([3, 3]) +
    cw_stco([2000]) +
    cw_stsc([(1, 2, 1)]),
  )
  let t = cw_traks(
    cw_moov(cw_video_trak(1, [2]) + cw_text_trak(2, 0, b"text", stbl_subt)),
  )
  let p = iso_chapter_pick(t)
  assert_eq(p is Some(_), true)
  assert_eq(t[1].info.is_chapter, true)
  assert_eq(iso_chapter_samples(t[1]) is Some(_), false)
  // stsc 选第 2 条、stsd 两条都是 text → 没法证明选中条目完整 → None
  let two_text = cw_box(
    b"stsd",
    cw_zeros(4) +
    cw_be32(2) +
    cw_box(b"text", cw_zeros(32)) +
    cw_box(b"text", cw_zeros(32)),
  )
  let stbl_2 = cw_chap_stbl_ex(
    [3, 3],
    cw_stco([2000]),
    [(1, 2, 2)],
    stsd=two_text,
  )
  let t2 = cw_traks(
    cw_moov(cw_video_trak(1, [2]) + cw_text_trak(2, 0, b"text", stbl_2)),
  )
  assert_eq(iso_chapter_samples(t2[1]) is Some(_), false)
  // 正常对照：1 条 text、stsc 指 1 → Some
  let t3 = cw_traks(
    cw_moov(
      cw_video_trak(1, [2]) +
      cw_text_trak(
        2,
        0,
        b"text",
        cw_chap_stbl_ex([3, 3], cw_stco([2000]), [(1, 2, 1)]),
      ),
    ),
  )
  assert_eq(iso_chapter_samples(t3[1]) is Some(_), true)
  // co64 极大偏移：0x7FFFFFFFFFFFFFFF + 尺寸 3 → 回绕 → None
  let stbl_big = cw_chap_stbl_ex([3, 3], cw_co64([0x7FFFFFFFFFFFFFFFL]), [
    (1, 2, 1),
  ])
  let t4 = cw_traks(
    cw_moov(cw_video_trak(1, [2]) + cw_text_trak(2, 0, b"text", stbl_big)),
  )
  assert_eq(iso_chapter_samples(t4[1]) is Some(_), false)
}

///|
test "mp4chap2 白盒 L9 时间基的速率 / 极值 / 重复 / 短体：media_rate ≠ 1.0 → None；media_time < −1 → None；v1 段长 2^63−1 → None；v1 media_time 极小 → None；重复编辑（同一 media 两次）→ None；elst 声明越过 edts 尾 → 解析记坏；条目数装不下 → 坏；1.0 倍率照给" {
  let st = cw_chap_stbl([3, 3], 2000)
  let mk_traks = fn(edts : Bytes) -> Array[TrakInfo] {
    cw_traks(
      cw_moov(cw_video_trak(1, [2]) + cw_text_trak(2, 0, b"text", st, edts~)),
    )
  }
  // 1.0 倍率（0x00010000）→ 有映射
  assert_eq(
    iso_chapter_time_base(mk_traks(cw_edts_rate([(2000, 0, 0x00010000)]))[1])
    is Some(_),
    true,
  )
  // 非 1 倍率（2.0）→ None
  assert_eq(
    iso_chapter_time_base(mk_traks(cw_edts_rate([(2000, 0, 0x00020000)]))[1])
    is Some(_),
    false,
  )
  // media_time < −1 → None
  assert_eq(
    iso_chapter_time_base(mk_traks(cw_edts_rate([(2000, -2, 0x00010000)]))[1])
    is Some(_),
    false,
  )
  // v1 段长 2^63 − 1（× 时间基必溢出）→ None
  let big = cw_edts_v1([(9223372036854775807L, 0L, 0x00010000)])
  assert_eq(iso_chapter_time_base(mk_traks(big)[1]) is Some(_), false)
  // v1 media_time Int64 极小 → None
  let low = cw_edts_v1([(2000L, -9223372036854775808L, 0x00010000)])
  assert_eq(iso_chapter_time_base(mk_traks(low)[1]) is Some(_), false)
  // 重复编辑：同一 media_time 0 映射到两个段起点 → 不认（不猜）
  let dup = cw_edts_rate([(1000, 0, 0x00010000), (1000, 0, 0x00010000)])
  assert_eq(iso_chapter_time_base(mk_traks(dup)[1]) is Some(_), false)
  // elst 声明越过 edts 尾：edts 只装 elst 头 + 1 条的 12 字节 + 8 字节尾巴，elst 却声明 2 条 → 解析 ok=false
  let elst_over = cw_be32(8 + 8 + 20) +
    b"elst" +
    cw_zeros(4) +
    cw_be32(2) +
    cw_be32(1000) +
    cw_be32(0) +
    cw_be32(0x00010000) +
    cw_be32(1000) +
    cw_be32(0)
  let edts_cut = cw_be32(8 + 8 + 8 + 20) + b"edts" + elst_over
  let trak_e = cw_box(
    b"trak",
    cw_tkhd(2, 0) + edts_cut + cw_box(b"mdia", cw_mdhd(1000) + cw_hdlr(b"text")),
  )
  let te = iso_parse_trak_info(trak_e, 8, trak_e.length())
  assert_eq((te.elst_present, te.elst_ok), (true, false))
  assert_eq(iso_chapter_time_base(te) is Some(_), false)
  // 条目数装不下（声明 3 条只给 1 条）→ 坏
  let elst_short = cw_box(
    b"elst",
    cw_zeros(4) + cw_be32(3) + cw_be32(1000) + cw_be32(0) + cw_be32(0x00010000),
  )
  let ts = mk_traks(cw_box(b"edts", elst_short))
  assert_eq((ts[1].elst_present, ts[1].elst_ok), (true, false))
}

///|
/// 一条有样本索引的轨：块偏移 off、一条样本 size（stsc 1 块 1 样本、stts 1 条）
fn cw_indexed_trak(
  id : Int32,
  handler : Bytes,
  off : Int32,
  size : Int32,
) -> Bytes {
  let stbl = cw_box(
    b"stbl",
    cw_stsd(1) +
    cw_stts([(1, 100)]) +
    cw_stsz([size]) +
    cw_stco([off]) +
    cw_stsc([(1, 1, 1)]),
  )
  cw_box(
    b"trak",
    cw_tkhd(id, 0) +
    cw_box(b"mdia", cw_mdhd(1000) + cw_hdlr(handler) + cw_box(b"minf", stbl)),
  )
}

///|
/// 两条索引轨 → 解析后的 traks（各按自己的盒范围解析，与在 moov 里解析同形）
fn cw_two_indexed(first : Bytes, second : Bytes) -> Array[TrakInfo] {
  let a = iso_parse_trak_info(first, 8, first.length())
  let b = iso_parse_trak_info(second, 8, second.length())
  [a, b]
}

///|
test "mp4frag3 白盒 L12 别轨区间二分漏洞：按起点排序却按终点二分——[600,1000)、[650,660) 与章节 [700,710) 相交却漏拦（两序）；合并后有界算法：间隙（[600,650)、[700,760) 查 [655,665)）不拦、边界恰相邻（[600,700) 查 [700,710)）不拦、部分重叠（[600,710) 查 [700,710)）拦、整段被包（[600,1000) 查 [650,660)）拦；负 / 零长不拦" {
  let a = cw_indexed_trak(1, b"vide", 600, 400)
  let b = cw_indexed_trak(2, b"vide", 650, 10)
  // 两序：排序后都是 [(600,1000),(650,660)]，相交合并成 [(600,1000)]；旧实现按终点二分查 [700,710) 会漏
  let (r1, tr1) = iso_chap_other_ranges(cw_two_indexed(a, b), [], 99)
  let (r2, _) = iso_chap_other_ranges(cw_two_indexed(b, a), [], 99)
  // 原始条数 2 远未到上限 → 截断标志假（标志按合并前条数算，不因合并变少而丢）
  assert_eq(tr1, false)
  assert_eq((r1, r2), ([(600L, 1000L)], [(600L, 1000L)]))
  assert_eq(iso_chap_hits_range(r1, 700L, 10L), true)
  assert_eq(iso_chap_hits_range(r2, 700L, 10L), true)
  // 整段被包在小区间里
  assert_eq(iso_chap_hits_range(r1, 650L, 10L), true)
  // 间隙：[600,650) 与 [700,760) 之间查 [655,665) → 不拦
  let g1 = cw_indexed_trak(1, b"vide", 600, 50)
  let g2 = cw_indexed_trak(2, b"vide", 700, 60)
  let (rg, _) = iso_chap_other_ranges(cw_two_indexed(g1, g2), [], 99)
  assert_eq(rg, [(600L, 650L), (700L, 760L)])
  assert_eq(
    (
      iso_chap_hits_range(rg, 655L, 10L),
      iso_chap_hits_range(rg, 600L, 50L),
      iso_chap_hits_range(rg, 760L, 1L),
    ),
    (false, true, false),
  )
  // 边界恰相邻：[600,700) 查 [700,710) → 不拦；查 [699,2) → 拦（相邻不合并）
  let (adj, _) = iso_chap_other_ranges(
    cw_two_indexed(
      cw_indexed_trak(1, b"vide", 600, 100),
      cw_indexed_trak(2, b"vide", 800, 10),
    ),
    [],
    99,
  )
  assert_eq(adj, [(600L, 700L), (800L, 810L)])
  assert_eq(
    (
      iso_chap_hits_range(adj, 700L, 10L),
      iso_chap_hits_range(adj, 699L, 2L),
      iso_chap_hits_range(adj, 599L, 1L),
      iso_chap_hits_range(adj, 590L, 10L),
    ),
    (false, true, false, false),
  )
  // 部分重叠：[600,710) 查 [700,710) → 拦
  let (po, _) = iso_chap_other_ranges(
    cw_two_indexed(
      cw_indexed_trak(1, b"vide", 600, 110),
      cw_indexed_trak(2, b"vide", 900, 10),
    ),
    [],
    99,
  )
  assert_eq(
    (iso_chap_hits_range(po, 700L, 10L), iso_chap_hits_range(po, 710L, 5L)),
    (true, false),
  )
  // 负 / 零长 / 溢出 → 不拦
  assert_eq(
    (
      iso_chap_hits_range(r1, -1L, 10L),
      iso_chap_hits_range(r1, 700L, 0L),
      iso_chap_hits_range(r1, 9223372036854775807L, 10L),
    ),
    (false, false, false),
  )
  // #34 续：章节起点在别轨区间之前、尾巴伸进去（[695,705) 对 [700,760)）→ 拦；整段在前不碰（[695,700)）→ 不拦；
  // 起点在区间里 → 拦；恰邻 → 不拦；尾巴伸进后一段（[850,910) 对 [900,910)）→ 拦、恰邻它的起点（[850,900)）→ 不拦
  let (lead_r, _) = iso_chap_other_ranges(
    cw_two_indexed(
      cw_indexed_trak(1, b"vide", 700, 60),
      cw_indexed_trak(2, b"vide", 900, 10),
    ),
    [],
    99,
  )
  assert_eq(lead_r, [(700L, 760L), (900L, 910L)])
  assert_eq(
    (
      iso_chap_hits_range(lead_r, 695L, 10L),
      iso_chap_hits_range(lead_r, 695L, 5L),
      iso_chap_hits_range(lead_r, 720L, 10L),
      iso_chap_hits_range(lead_r, 760L, 10L),
      iso_chap_hits_range(lead_r, 850L, 60L),
      iso_chap_hits_range(lead_r, 850L, 50L),
    ),
    (true, false, true, false, true, false),
  )
  // 分片轨（无索引）的已证区间也算：frags 里 id ≠ 99 的区间并入并合并；id == 99（章节自己）的不算
  let f1 : Frag = {
    id: 1,
    count: 1,
    parsed: 1,
    parsed64: 1L,
    count64: 1L,
    deltas: [],
    has_explicit: false,
    durs_mixed: false,
    durs_full: true,
    dur_fallback_parsed: 1L,
    explicit_total: 0L,
    tfhd_default: -1L,
    tfhd_dur_bad: false,
    size_total: 100L,
    sizes_complete: true,
    data_start: 680L,
    ranges: [(680L, 780L)],
    ranges_full: true,
    // 显式时长事实完整（本件无截断 / 不可表示表）；frag_duration3 / 5：Frag 新增四字段（呈现跨度推导专用），本测只补默认值、不改任何断言
    durs_trunc: false,
    explicit_dur_trunc: false,
    tfdt: -1L,
    ct_present: false,
    mfhd: -1L,
    moof_idx: -1L,
    span_bad: false,
  }
  let f2 = { ..f1, id: 99, ranges: [(5000L, 5001L)], }
  let (rf, trf) = iso_chap_other_ranges([], [f1, f2], 99)
  assert_eq((rf, trf), ([(680L, 780L)], false))
  assert_eq(
    (iso_chap_hits_range(rf, 700L, 10L), iso_chap_hits_range(rf, 5000L, 1L)),
    (true, false),
  )
}

///|
/// 上限测试用的分片：一条已证区间列表（其余字段取最小合法值）
fn cw_frag(id : Int32, ranges : Array[(Int64, Int64)]) -> Frag {
  {
    id,
    count: 1,
    parsed: 1,
    parsed64: 1L,
    count64: 1L,
    deltas: [],
    has_explicit: false,
    durs_mixed: false,
    durs_full: true,
    dur_fallback_parsed: 1L,
    explicit_total: 0L,
    tfhd_default: -1L,
    tfhd_dur_bad: false,
    size_total: 100L,
    sizes_complete: true,
    data_start: ranges[0].0,
    ranges,
    ranges_full: true,
    durs_trunc: false,
    explicit_dur_trunc: false,
    // frag_duration3：补默认值，不改断言
    tfdt: -1L,
    ct_present: false,
    mfhd: -1L,
    moof_idx: -1L,
    span_bad: false,
  }
}

///|
test "mp4frag4 白盒 L16 别轨区间上限四态（私有参数 cap，生产默认不变）：cap=2 两条不相交恰满 → 收 2、截断 true（取到上限就证不了后面没有 → 调用方不读标题、起点照报）；三条超一 → 只收 2、true；一条未满 → false；四条两两相交 cap=3 → 收到 3 停、合并成 2、标志仍 true；cap=4 原始 4 恰满 → true、合并 2；不传 cap 四条远小于生产上限 → false" {
  let two = cw_frag(4, [(100L, 110L), (200L, 210L)])
  assert_eq(
    iso_chap_other_ranges([], [two], 2, cap=2L),
    ([(100L, 110L), (200L, 210L)], true),
  )
  let three = cw_frag(4, [(100L, 110L), (200L, 210L), (300L, 310L)])
  assert_eq(
    iso_chap_other_ranges([], [three], 2, cap=2L),
    ([(100L, 110L), (200L, 210L)], true),
  )
  let one = cw_frag(4, [(100L, 110L)])
  assert_eq(
    iso_chap_other_ranges([], [one], 2, cap=2L),
    ([(100L, 110L)], false),
  )
  let four = cw_frag(4, [(100L, 150L), (120L, 160L), (300L, 350L), (320L, 360L)])
  assert_eq(
    iso_chap_other_ranges([], [four], 2, cap=3L),
    ([(100L, 160L), (300L, 350L)], true),
  )
  assert_eq(
    iso_chap_other_ranges([], [four], 2, cap=4L),
    ([(100L, 160L), (300L, 360L)], true),
  )
  assert_eq(
    iso_chap_other_ranges([], [four], 2),
    ([(100L, 160L), (300L, 360L)], false),
  )
}

///|
test "mp4frag4 白盒 L17 章节样本读取判断（同步私有 iso_chap_title_of_read）：读到的不够要的（预算不足 / 短读）→ None；空 → None；多读一字节 → None（不拿多余字节猜）；恰好 → 解出标题" {
  let s = b"\x00\x05Intro"
  assert_eq(iso_chap_title_of_read(s[0:2].to_owned(), s.length()), None)
  assert_eq(iso_chap_title_of_read(b"", s.length()), None)
  assert_eq(iso_chap_title_of_read(s + b"\x00", s.length()), None)
  assert_eq(iso_chap_title_of_read(s, s.length()), Some("Intro"))
}

// mp4_clock2_wbtest.mbt — MP4/MOV 计时·五个缺证误报的修复回归。
// 白盒：复用 mp4_clock_verify_wbtest 的 cv_* 稀疏 Reader / 夹具与 mp4_frag_wbtest 的 fw_* 盒构造；走既有预算入口 probe_walk + iso_make_tracks。
// 口径（按轨传递完整性，不只靠 frag_any / 顶层游标）：
//   · 分片轨 = mvex 里有它的 trex；初段 stts 只是全片的一部分；分片没扫到（遍历没走完）/ 有 moof 盒体没读全（窗口 / 预算 / 短读）→ 三个都不出；
//   · 遍历走完 + 没有不完整 moof + 文件里没有这条轨的分片 → 初段就是全片，照报；轨号重复只影响分片归属，不碰这条；
//   · 空 stts 却 stsz 头声明非零样本数 → 初段矛盾，三个都不出；
//   · 无 trex 的轨（非分片轨）不受分片扫描状态影响。
// 读量：修复不加读——同一夹具的 served / reads 与修复前（验证记录/20_before_reproduce.txt）逐数相同，下面 N8 写死核。

///|
/// 【N1】多视频轨 + 无关轨：轨 1 / 轨 2 都是分片轨（trex），轨 3 非分片（stts 3 条）；
/// 第二个 moof 的体在预算里读 0 字节（头读满）→ 两条分片轨 None，轨 3 照报 3|true|1000/1000；读量与预算相等（不多读一字节）
async test "N1·多视频轨：第二片 moof 体没读 → 分片轨 1/2 None，非分片轨 3 照报；读量 = 预算" {
  let moov = cv_moov(
    [
      cv_trak(1, b"vide", 1000, fw_box(b"stts", fw_zeros(8)), 0),
      cv_trak(2, b"vide", 1000, fw_box(b"stts", fw_zeros(8)), 0),
      cv_trak(3, b"vide", 1000, cv_stts([(3, 1000)]), 3),
    ],
    [(1, 100), (2, 50)],
  )
  let m1 = fw_moof(
    1,
    cv_traf(1, 0x0, 0, [fw_trun(0x100, 0, [100, 100], [])]) +
    cv_traf(2, 0x0, 0, [fw_trun(0x100, 0, [50, 50, 50], [])]),
  )
  let m2 = fw_moof(2, cv_traf(1, 0x0, 0, [fw_trun(0x100, 0, [200, 200], [])]))
  let f = fw_ftyp() + moov + m1 + m2
  let r = cv_sparse(cv_total([f]), cv_pieces([f]))
  // ftyp 16 + moov 16 + 体 + moof#1 16 + 体 + moof#2 头 16 → 预算归零、moof#2 体读 0
  let budget = 16L +
    16L +
    (moov.length().to_int64() - 8L) +
    16L +
    (m1.length().to_int64() - 8L) +
    16L
  let (tracks, layout) = cv_run(r, budget~)
  let v1 = cv_str(cv_sampling(tracks, 1))
  let v2 = cv_str(cv_sampling(tracks, 2))
  let v3 = cv_str(cv_sampling(tracks, 3))
  println(
    "N1：budget=\{budget} served=\{r.served} reads=\{r.reads} frags=\{layout.frags.length()} complete=\{layout.top_scan_complete} 轨1=\{v1} 轨2=\{v2} 轨3=\{v3}",
  )
  assert_eq(r.served, budget)
  assert_eq(layout.frags.length(), 2)
  assert_eq(v1, "None")
  assert_eq(v2, "None")
  assert_eq(v3, "3|true|1000/1000")
}

///|
/// 【N2】无关重复 ID：轨 1 分片轨（trex）一片完整；轨 2 / 轨 2' 同号非分片（stts 3 条）→
/// 轨 1 按「初段 0 + 片 2」报 2|true|100/1000；两条同号轨没有分片可归属，各按自己的 stts 报（不被误杀）
async test "N2·无关重复 ID：分片轨照报 2|true|100/1000，同号非分片轨各报 3|true|1000/1000" {
  let moov = cv_moov(
    [
      cv_trak(1, b"vide", 1000, fw_box(b"stts", fw_zeros(8)), 0),
      cv_trak(2, b"vide", 1000, cv_stts([(3, 1000)]), 3),
      cv_trak(2, b"vide", 1000, cv_stts([(3, 1000)]), 3),
    ],
    [(1, 100)],
  )
  let m1 = fw_moof(1, cv_traf(1, 0x0, 0, [fw_trun(0x100, 0, [100, 100], [])]))
  let f = fw_ftyp() + moov + m1 + fw_box(b"mdat", fw_zeros(16))
  let (tracks, layout) = cv_run(cv_sparse(cv_total([f]), cv_pieces([f])))
  let v1 = cv_str(cv_sampling(tracks, 1))
  let v2 = cv_str(cv_sampling(tracks, 2))
  println(
    "N2：frags=\{layout.frags.length()} complete=\{layout.top_scan_complete} 轨1=\{v1} 同号轨=\{v2}（两条）",
  )
  assert_eq(cv_track_count(tracks), 3)
  assert_eq(layout.top_scan_complete, true)
  assert_eq(v1, "2|true|100/1000")
  assert_eq(v2, "3|true|1000/1000")
}

///|
/// 【N3】混合初段 + 片间变化 + trex / tfhd / trun 优先级：初段 stts [(2,1000)] stsz 2；trex 默认 100；
/// 片 1 trun 显式 [100,100]；片 2 tfhd(bit3) 默认 300 + trun 只带尺寸 3 条（无逐样本时长）→ 按 tfhd 300；片 3 tfhd 300 + trun 显式 [50] → 显式优先；
/// 合计 2+2+3+1 = 8，间隔变化，末 50 → 8|false|50/1000。
//（注：fw_trun 按 durs 的条数写行，不带时长位时也要给 durs 占位才会写尺寸行；首版 durs 为空 → trun 声明 3 条却 0 行 → 既有解析按
// 「声明多于已解析」判该片不齐 → None，那是夹具写错不是产品口径；完全不带逐样本字段（行宽 0）的 trun 既有解析按声明数算齐。）
async test "N3·混合初段与 trex/tfhd/trun 优先级 → 8|false|50/1000" {
  let moov = cv_moov([cv_trak(1, b"vide", 1000, cv_stts([(2, 1000)]), 2)], [
    (1, 100),
  ])
  let m1 = fw_moof(1, cv_traf(1, 0x0, 0, [fw_trun(0x100, 0, [100, 100], [])]))
  let m2 = fw_moof(
    2,
    cv_traf(1, 0x8, 300, [fw_trun(0x200, 0, [0, 0, 0], [0, 0, 0], count=3)]),
  )
  let m3 = fw_moof(3, cv_traf(1, 0x8, 300, [fw_trun(0x300, 0, [50], [0])]))
  let f = fw_ftyp() + moov + m1 + m2 + m3 + fw_box(b"mdat", fw_zeros(16))
  let (tracks, layout) = cv_run(cv_sparse(cv_total([f]), cv_pieces([f])))
  let v = cv_str(cv_sampling(tracks, 1))
  let mut dbg = ""
  for fr in layout.frags {
    dbg = dbg +
      " [id=\{fr.id} count64=\{fr.count64} parsed=\{fr.parsed} durs_full=\{fr.durs_full} tfhd=\{fr.tfhd_default} expl=\{fr.explicit_total}]"
  }
  println(
    "N3：frags=\{layout.frags.length()} complete=\{layout.top_scan_complete} stts_sum=\{layout.traks[0].info.stts_sum} common=\{layout.traks[0].info.common_delta} stts_bad=\{layout.traks[0].info.stts_bad} stsz_bad=\{layout.traks[0].info.stsz_bad} decl=\{layout.traks[0].info.stsz_decl_max}\{dbg} sampling=\{v}",
  )
  assert_eq(layout.top_scan_complete, true)
  assert_eq(v, "8|false|50/1000")
}

///|
/// 窗口边界夹具：moof 用 largesize 头，体 = mfhd + traf + free，体长恰 = body_len；稀疏 Reader 只存三段真实字节，free 中间 1 MiB 零不存
fn c2_big_moof_file(body_len~ : Int64) -> (CvSparse, Int64) {
  let moov = cv_moov(
    [cv_trak(1, b"vide", 1000, fw_box(b"stts", fw_zeros(8)), 0)],
    [(1, 100)],
  )
  let mfhd = fw_box(b"mfhd", fw_zeros(4) + fw_be32(1))
  let traf = cv_traf(1, 0x0, 0, [fw_trun(0x100, 0, [100, 100], [])])
  let free_len = body_len - mfhd.length().to_int64() - traf.length().to_int64()
  let free = fw_box(b"free", fw_zeros((free_len - 8L).to_int()))
  let moof_total = 16L + body_len
  let moof_hdr = fw_be32(1) + b"moof" + fw_be64(moof_total)
  let ftyp = fw_ftyp()
  let head_part = moof_hdr + mfhd + traf
  let off_moov = ftyp.length().to_int64()
  let off_head = off_moov + moov.length().to_int64()
  let off_free = off_head + head_part.length().to_int64()
  let off_mdat = off_head + moof_total
  let mdat = fw_box(b"mdat", fw_zeros(16))
  let size = off_mdat + mdat.length().to_int64()
  (
    cv_sparse(size, [
      (0L, ftyp),
      (off_moov, moov),
      (off_head, head_part),
      (off_free, free[0:8].to_owned()),
      (off_mdat, mdat),
    ]),
    moof_total,
  )
}

///|
/// 【N4a】窗口边界·恰好 1 MiB：moof 体 = 1048576（= probe_moof_cap）→ 体全读 → 分片轨照报 2|true|100/1000
async test "N4a·moof 体恰 1 MiB（窗口内）→ 全读 → 2|true|100/1000" {
  let (r, moof_total) = c2_big_moof_file(body_len=1048576L)
  let (tracks, layout) = cv_run(r)
  let v = cv_str(cv_sampling(tracks, 1))
  println(
    "N4a：moof 声明 \{moof_total} served=\{r.served} frags=\{layout.frags.length()} complete=\{layout.top_scan_complete} sampling=\{v}",
  )
  assert_eq(layout.moof_unread, false)
  assert_eq(v, "2|true|100/1000")
}

///|
/// 【N4b】窗口边界·超 1 字节：moof 体 = 1048577 → 窗外 1 字节没读 → 缺证 None（即使窗外只是 free 的尾巴，解析器不猜）
async test "N4b·moof 体 1 MiB + 1 字节 → 窗外缺证 → None" {
  let (r, moof_total) = c2_big_moof_file(body_len=1048577L)
  let (tracks, layout) = cv_run(r)
  let v = cv_str(cv_sampling(tracks, 1))
  println(
    "N4b：moof 声明 \{moof_total} served=\{r.served} frags=\{layout.frags.length()} complete=\{layout.top_scan_complete} unread=\{layout.moof_unread} sampling=\{v}",
  )
  assert_eq(layout.moof_unread, true)
  assert_eq(v, "None")
}

///|
/// 【N5】后片缺尾：完整第一片后，第二片 moof 头 + mfhd 之后文件就完（traf 整个缺）→ 分片轨 None；无关轨 2 照报
async test "N5·后片只有 moof 头 + mfhd 就到文件尾 → 轨 1 None，轨 2 照报" {
  let moov = cv_moov(
    [
      cv_trak(1, b"vide", 1000, fw_box(b"stts", fw_zeros(8)), 0),
      cv_trak(2, b"vide", 1000, cv_stts([(3, 1000)]), 3),
    ],
    [(1, 100)],
  )
  let m1 = fw_moof(1, cv_traf(1, 0x0, 0, [fw_trun(0x100, 0, [100, 100], [])]))
  // 第二片：按正常盒写 moof(mfhd + traf)，再从 traf 处截掉
  let m2_full = fw_moof(
    2,
    cv_traf(1, 0x0, 0, [fw_trun(0x100, 0, [200, 200], [])]),
  )
  let keep = 8 + 16 // moof 头 8 + mfhd 16
  let m2_cut = m2_full[0:keep].to_owned()
  let f = fw_ftyp() + moov + m1 + m2_cut
  let (tracks, layout) = cv_run(cv_sparse(cv_total([f]), cv_pieces([f])))
  let v1 = cv_str(cv_sampling(tracks, 1))
  let v2 = cv_str(cv_sampling(tracks, 2))
  println(
    "N5：frags=\{layout.frags.length()} complete=\{layout.top_scan_complete} unread=\{layout.moof_unread} 轨1=\{v1} 轨2=\{v2}",
  )
  assert_eq(v1, "None")
  assert_eq(v2, "3|true|1000/1000")
}

///|
/// 【N6】子盒截断（moof 自身完整、traf 完整，trun 声明 3 条只装 2 行，trun 盒长按 2 行算）→ 片不齐 → None；无关轨 2 照报
async test "N6·trun 声明 3 条只给 2 行（盒内截断）→ 轨 1 None，轨 2 照报" {
  let moov = cv_moov(
    [
      cv_trak(1, b"vide", 1000, fw_box(b"stts", fw_zeros(8)), 0),
      cv_trak(2, b"vide", 1000, cv_stts([(3, 1000)]), 3),
    ],
    [(1, 100)],
  )
  // trun：flags 0x100 + count 3 + data_offset 0 + 只写 2 行时长（盒长按实际体算 → 声明多于行）
  let trun_cut = fw_box(
    b"trun",
    fw_be32(0x101) + fw_be32(3) + fw_be32(0) + fw_be32(100) + fw_be32(100),
  )
  let m1 = fw_moof(1, cv_traf(1, 0x0, 0, [trun_cut]))
  let f = fw_ftyp() + moov + m1 + fw_box(b"mdat", fw_zeros(16))
  let (tracks, layout) = cv_run(cv_sparse(cv_total([f]), cv_pieces([f])))
  let v1 = cv_str(cv_sampling(tracks, 1))
  let v2 = cv_str(cv_sampling(tracks, 2))
  println(
    "N6：frags=\{layout.frags.length()} complete=\{layout.top_scan_complete} unread=\{layout.moof_unread} 轨1=\{v1} 轨2=\{v2}",
  )
  assert_eq(layout.top_scan_complete, true)
  assert_eq(v1, "None")
  assert_eq(v2, "3|true|1000/1000")
}

///|
/// 【N7】短读 + 预算充足：moof#1 体那次读只给一半（与预算无关）→ 轨 1 None、无关轨 2 照报（与验证副本对照 7 同形，这里再核 served / reads 与修复前相同）
async test "N7·Reader 短读 → 轨 1 None、轨 2 照报；served=994 reads=6（与修复前同）" {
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
    "N7：served=\{r.served} reads=\{r.reads} complete=\{layout.top_scan_complete} unread=\{layout.moof_unread} 轨1=\{v1} 轨2=\{v2}",
  )
  assert_eq(r.served, 994L)
  assert_eq(r.reads, 6)
  assert_eq(v1, "None")
  assert_eq(v2, "3|true|1000/1000")
}

///|
/// 【N8】读量不增：预算在第一个 moof 前耗尽（验证副本反例 1 同形）→ None；served=550 与修复前逐数同（修复只改判定，不加读）
async test "N8·预算在第一个 moof 前耗尽 → None；served=550（与修复前同）" {
  let f = cv_frag_file(init_stts=cv_stts([(3, 1000)]), init_stsz=3)
  let r = cv_sparse(cv_total([f]), cv_pieces([f]))
  let moov_len = cv_moov([cv_trak(1, b"vide", 1000, cv_stts([(3, 1000)]), 3)], [
      (1, 100),
    ])
    .length()
    .to_int64()
  let budget = 16L + 16L + (moov_len - 8L) + 7L
  let (tracks, layout) = cv_run(r, budget~)
  let v = cv_str(cv_sampling(tracks, 1))
  println(
    "N8：budget=\{budget} served=\{r.served} frags=\{layout.frags.length()} complete=\{layout.top_scan_complete} sampling=\{v}",
  )
  assert_eq(r.served, 550L)
  assert_eq(v, "None")
}

///|
/// 【N9】初段矛盾的反面：空 stts + stsz 0（分片轨合法形态）→ 不当矛盾，分片齐全照报 4|false|200/1000；
/// 空 stts + stsz 头声明 5 却整张表缺失以外的情况（表体不完整）→ 仍按矛盾 None
async test "N9·空 stts + stsz 0 不算矛盾 → 4|false|200/1000；空 stts + stsz 声明 5（表体不完整）→ None" {
  let ok = cv_frag_file(init_stts=fw_box(b"stts", fw_zeros(8)), init_stsz=0)
  let (t_ok, _) = cv_run(cv_sparse(cv_total([ok]), cv_pieces([ok])))
  let v_ok = cv_str(cv_sampling(t_ok, 1))
  // 分片轨但初段 stsz 声明 5（无表体）+ 两片齐全：初段矛盾 → 三个都不出
  let bad = cv_frag_file(init_stts=fw_box(b"stts", fw_zeros(8)), init_stsz=5)
  let (t_bad, _) = cv_run(cv_sparse(cv_total([bad]), cv_pieces([bad])))
  let v_bad = cv_str(cv_sampling(t_bad, 1))
  println("N9：stsz0=\{v_ok} stsz5=\{v_bad}")
  assert_eq(v_ok, "4|false|200/1000")
  assert_eq(v_bad, "None")
}

///|
/// 【N10】分片轨 + 遍历走完 + 无不完整 moof + 文件里没有它的分片（只有 moov + mdat）→ 初段就是全片：3|true|1000/1000（保留可证完整文件）
async test "N10·有 trex 但文件里一片都没有、遍历走完 → 初段即全片 3|true|1000/1000" {
  let moov = cv_moov([cv_trak(1, b"vide", 1000, cv_stts([(3, 1000)]), 3)], [
    (1, 100),
  ])
  let f = fw_ftyp() + moov + fw_box(b"mdat", fw_zeros(16))
  let (tracks, layout) = cv_run(cv_sparse(cv_total([f]), cv_pieces([f])))
  let v = cv_str(cv_sampling(tracks, 1))
  println(
    "N10：frags=\{layout.frags.length()} complete=\{layout.top_scan_complete} sampling=\{v}",
  )
  assert_eq(layout.top_scan_complete, true)
  assert_eq(v, "3|true|1000/1000")
}

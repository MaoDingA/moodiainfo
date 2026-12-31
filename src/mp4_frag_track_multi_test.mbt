///|
// mp4_frag_track_multi_test.mbt — 黑盒（公开 probe）：同一 traf 多 trun 的整轨源 / 播放时长与相关码率，
// 以及父界（traf 盒）短 8 字节时不得借下一音轨盒头作条目。复用 mp4_frag_track_evidence_test 的 zt_* 手排件
// （trak / mvhd / trex / ftyp / box / be32 / zeros / probe_bytes / dur 来自 trex_bitrate_test）。
// 口径：每条 trun 各自核「实际解析条数 = 声明条数」；无逐条时长的 trun 按 tfhd / trex 默认 × 声明条数算
// （stride 0 不逐空条循环）；混用显式与默认按 trun 相加；任一 trun 坏 / 缺时长来源 → 整轨留空；
// moof 结构坏且某轨在其中缺席（盒头被错位吞掉、不可定位）→ 该轨不拿半段当全轨，不靠扫描猜头；
// 可定位的另一轨照旧；完整轨、合法零样本、mdhd / elst、独立容器时长、请求序列与预算不变。

///|
/// 一条 trun 的规格：版本 / flags / 声明条数 / 条目区原始字节
struct EtTrun {
  ver : Int32
  flags : Int32
  count : Int32
  entries : Bytes
  size : Int32
}

///|
fn etr(
  flags : Int32,
  count : Int32,
  entries : Bytes,
  size~ : Int32 = 100,
) -> EtTrun {
  { ver: 0, flags, count, entries, size, }
}

///|
/// 一条 traf 的规格：tfhd（flags / 原始可选字段）+ tfdt + 多条 trun + 盒声明缩短的字节数（父界短）
struct EtTrafM {
  id : Int32
  tfdt : Int64
  tfhd_flags : Int32
  tfhd_fields : Bytes
  truns : Array[EtTrun]
  cut : Int32
}

///|
fn etm(id : Int32, tfdt : Int64, truns : Array[EtTrun]) -> EtTrafM {
  { id, tfdt, tfhd_flags: 0x020000, tfhd_fields: b"", truns, cut: 0, }
}

///|
fn EtTrafM::with_tfhd(
  self : EtTrafM,
  flags~ : Int32,
  fields~ : Bytes,
) -> EtTrafM {
  { ..self, tfhd_flags: flags, tfhd_fields: fields, }
}

///|
fn EtTrafM::with_cut(self : EtTrafM, cut~ : Int32) -> EtTrafM {
  { ..self, cut, }
}

///|
/// n 条 (dur,size)
fn zt_pairs(n : Int32, dur : Int32, size : Int32) -> Bytes {
  let mut b = b""
  let mut i = 0
  while i < n {
    b = b + be32(dur) + be32(size)
    i = i + 1
  }
  b
}

///|
/// 一条 traf 的字节（data_offset 相对 moof 起点；第 j 条 trun 的载荷起点 = 本 traf 载荷起点 + 前面 trun 的载荷）
fn etm_traf(t : EtTrafM, off : Int64) -> Bytes {
  let mut body = zt_tfhd(t.id, t.tfhd_flags, t.tfhd_fields) + zt_tfdt(t.tfdt)
  let mut cursor = 0L
  let mut j = 0
  while j < t.truns.length() {
    let tr = t.truns[j]
    body = body +
      zt_trun(tr.ver, tr.flags, tr.count, (off + cursor).to_int(), tr.entries)
    cursor = cursor + tr.count.to_int64() * tr.size.to_int64()
    j = j + 1
  }
  let whole = box("traf", body)
  if t.cut > 0 {
    be32(whole.length() - t.cut) + whole[4:].to_owned()
  } else {
    whole
  }
}

///|
struct EtFileM {
  bytes : Bytes
  mdat_body : Int64
  moof_starts : Array[Int64]
  traf_tops : Array[Int64]
}

///|
/// moof 规格：序号 + 各 traf + moof 末尾残字节；载荷占位按「声明条数 × 尺寸」给区
fn etm_file(
  moov : Bytes,
  moofs : Array[(Int32, Array[EtTrafM], Bytes)],
) -> EtFileM {
  let n = moofs.length()
  let lens : Array[Int64] = []
  let mut m = 0
  while m < n {
    let (seq, trafs, resid) = moofs[m]
    let mut body = box("mfhd", be32(0) + be32(seq))
    let mut i = 0
    while i < trafs.length() {
      body = body + etm_traf(trafs[i], 0L)
      i = i + 1
    }
    lens.push((body.length() + resid.length() + 8).to_int64())
    m = m + 1
  }
  let moof_starts : Array[Int64] = []
  let mut pos = ftyp().length().to_int64() + moov.length().to_int64()
  m = 0
  while m < n {
    moof_starts.push(pos)
    pos = pos + lens[m]
    m = m + 1
  }
  let mdat_body = pos + 8L
  let mut out = ftyp() + moov
  let mut cursor = 0L
  let traf_tops : Array[Int64] = []
  m = 0
  while m < n {
    let (seq, trafs, resid) = moofs[m]
    let offs : Array[Int64] = []
    let mut top = moof_starts[m] + 8L + 16L
    let mut i = 0
    while i < trafs.length() {
      let off = mdat_body - moof_starts[m] + cursor
      offs.push(off)
      traf_tops.push(top)
      top = top + etm_traf(trafs[i], off).length().to_int64()
      let mut j = 0
      while j < trafs[i].truns.length() {
        cursor = cursor +
          trafs[i].truns[j].count.to_int64() * trafs[i].truns[j].size.to_int64()
        j = j + 1
      }
      i = i + 1
    }
    let mut body = box("mfhd", be32(0) + be32(seq))
    let mut k = 0
    while k < trafs.length() {
      body = body + etm_traf(trafs[k], offs[k])
      k = k + 1
    }
    out = out + box("moof", body + resid)
    m = m + 1
  }
  out = out + box("mdat", zeros(cursor.to_int()))
  { bytes: out, mdat_body, moof_starts, traf_tops, }
}

///|
/// 音频两段（1024×4 → 4096 再 88），尺寸 256
fn etm_audio() -> Array[EtTrafM] {
  [
    etm(2, 0L, [etr(0x301, 4, zt_pairs(4, 1024, 256), size=256)]),
    etm(2, 4096L, [etr(0x301, 1, zt_pairs(1, 88, 256), size=256)]),
  ]
}

///|
/// 视频第 1 段 1835（811+512+512，尺寸 100）
fn etm_v1() -> EtTrafM {
  let mut e = b""
  let mut i = 0
  let durs = [811, 512, 512]
  while i < durs.length() {
    e = e + be32(durs[i]) + be32(100)
    i = i + 1
  }
  etm(1, 0L, [etr(0x301, 3, e)])
}

///|
async test "mt1）混用显式与默认：第 2 段 traf 两条 trun——A 无逐条字段 count 10（tfhd 默认 512）+ B 显式 4×88 → 视频 1835+5120+352 = 7307/12800；A 段无尺寸来源 → 轨码率留空；总码率按最长轨 7307；音频照旧" {
  let v2 = etm(1, 1835L, [
    etr(0x001, 10, b""),
    etr(0x301, 4, zt_pairs(4, 88, 100)),
  ]).with_tfhd(flags=0x020008, fields=be32(512))
  let f = etm_file(zt_moov(), [
    (1, [etm_v1(), etm_audio()[0]], b""),
    (2, [v2, etm_audio()[1]], b""),
  ])
  let r = probe_bytes(f.bytes)
  zt_print("mt1", f_bytes(f), r)
  assert_eq(
    zt_v(r).duration,
    dur(7307, 12800),
    msg="显式 352 + 默认 512×10",
  )
  assert_eq(zt_v(r).playback_duration, dur(7307, 12800))
  assert_eq(
    zt_v(r).bitrate,
    None,
    msg="trun A 的 10 条没有尺寸来源 → 轨码率不猜",
  )
  assert_eq(zt_a(r).duration, dur(4184, 44100))
  assert_eq(
    r.bitrate,
    Some(f.bytes.length().to_int64() * 8L * 12800L / 7307L),
    msg="总码率按最长轨 7307",
  )
}

///|
/// 把 EtFileM 包成 zt_print 能用的 EtFile（只用到 bytes / mdat_body；其余字段本件不读）
fn f_bytes(f : EtFileM) -> EtFile {
  {
    bytes: f.bytes,
    mdat_body: f.mdat_body,
    moof_starts: f.moof_starts,
    data_offsets: [],
    traf_tops: f.traf_tops,
    entry_tops: [],
  }
}

///|
async test "mt2）一张无逐条字段的合法默认表（勘误说明：原题「尾表为空」不准——它不是零样本表，而是 count 10、flags 0x001、没有逐条字段、tfhd 默认 512）：默认 × 声明条数 = 5120 → 视频 6955/12800；容器时长按跨度门槛照实；行为与 main2 原样一致" {
  let v2 = etm(1, 1835L, [etr(0x001, 10, b"")]).with_tfhd(
    flags=0x020008,
    fields=be32(512),
  )
  let f = etm_file(zt_moov(), [
    (1, [etm_v1(), etm_audio()[0]], b""),
    (2, [v2, etm_audio()[1]], b""),
  ])
  let r = probe_bytes(f.bytes)
  zt_print("mt2", f_bytes(f), r)
  assert_eq(
    zt_v(r).duration,
    dur(6955, 12800),
    msg="stride 0 → 默认 × 声明条数，不逐空条循环",
  )
  assert_eq(zt_v(r).playback_duration, dur(6955, 12800))
  assert_eq(zt_v(r).bitrate, None, msg="无尺寸来源 → 轨码率不猜")
  assert_eq(
    r.bitrate,
    Some(f.bytes.length().to_int64() * 8L * 12800L / 6955L),
    msg="总码率按最长轨 6955",
  )
  assert_eq(zt_a(r).duration, dur(4184, 44100))
}

///|
async test "mt3）全显式两 trun：10×512 + 4×256 → 1835+5120+1024 = 7979/12800（对照）" {
  let v2 = etm(1, 1835L, [
    etr(0x301, 10, zt_pairs(10, 512, 100)),
    etr(0x301, 4, zt_pairs(4, 256, 100)),
  ])
  let f = etm_file(zt_moov(), [
    (1, [etm_v1(), etm_audio()[0]], b""),
    (2, [v2, etm_audio()[1]], b""),
  ])
  let r = probe_bytes(f.bytes)
  zt_print("mt3", f_bytes(f), r)
  assert_eq(zt_v(r).duration, dur(7979, 12800))
  assert_eq(zt_a(r).duration, dur(4184, 44100))
}

///|
async test "mt4）前坏后好：第 2 段 trun A 声明 10 只给 4 条、trun B 完整 → 整轨留空（不是首段 + 半截 + B）" {
  let v2 = etm(1, 1835L, [
    etr(0x301, 10, zt_pairs(4, 512, 100)),
    etr(0x301, 2, zt_pairs(2, 512, 100)),
  ])
  let f = etm_file(zt_moov(), [
    (1, [etm_v1(), etm_audio()[0]], b""),
    (2, [v2, etm_audio()[1]], b""),
  ])
  let r = probe_bytes(f.bytes)
  zt_print("mt4", f_bytes(f), r)
  assert_eq(zt_v(r).duration, None, msg="前坏后好 → 留空")
  assert_eq(zt_v(r).playback_duration, None)
  assert_eq(zt_v(r).bitrate, None)
  assert_eq(r.bitrate, None)
  assert_eq(zt_a(r).duration, dur(4184, 44100))
}

///|
async test "mt5）前好后坏：trun A 完整 10×512、trun B 声明 4 只给 3 → 留空" {
  let v2 = etm(1, 1835L, [
    etr(0x301, 10, zt_pairs(10, 512, 100)),
    etr(0x301, 4, zt_pairs(3, 256, 100)),
  ])
  let f = etm_file(zt_moov(), [
    (1, [etm_v1(), etm_audio()[0]], b""),
    (2, [v2, etm_audio()[1]], b""),
  ])
  let r = probe_bytes(f.bytes)
  zt_print("mt5", f_bytes(f), r)
  assert_eq(zt_v(r).duration, None, msg="前好后坏 → 留空")
  assert_eq(r.bitrate, None)
}

///|
async test "mt6）首段坏：第 1 段两 trun（A 声明 3 只给 2、B 1 条）+ 第 2 段完整 → 留空；末段坏 = mt5；双轨互换：轨序音频在前，视频混用 7307 照给、音频截断留空" {
  let v1bad = etm(1, 0L, [
    etr(0x301, 3, zt_pairs(2, 811, 100)),
    etr(0x301, 1, zt_pairs(1, 512, 100)),
  ])
  let v2full = etm(1, 2670L, [etr(0x301, 10, zt_pairs(10, 512, 100))])
  let f = etm_file(zt_moov(), [
    (1, [v1bad, etm_audio()[0]], b""),
    (2, [v2full, etm_audio()[1]], b""),
  ])
  let r = probe_bytes(f.bytes)
  zt_print("mt6-first-bad", f_bytes(f), r)
  assert_eq(zt_v(r).duration, None, msg="首段坏 → 留空")
  // 双轨互换：moov 里音频是第 1 轨；视频（第 2 轨）混用 7307，音频第 2 段截断
  let moov = box(
    "moov",
    mvhd(1000, 0) +
    trak(2, "soun", 44100, 0, b"") +
    trak(1, "vide", 12800, 0, b"") +
    box("mvex", trex(1, 0) + trex(2, 0)),
  )
  let v2 = etm(1, 1835L, [
    etr(0x001, 10, b""),
    etr(0x301, 4, zt_pairs(4, 88, 100)),
  ]).with_tfhd(flags=0x020008, fields=be32(512))
  let a2 = etm(2, 4096L, [etr(0x701, 10, zt_pairs(10, 88, 256), size=256)])
  let f2 = etm_file(moov, [
    (1, [etm_audio()[0], etm_v1()], b""),
    (2, [a2, v2], b""),
  ])
  let r2 = probe_bytes(f2.bytes)
  guard r2.tracks[0] is @moodiainfo.Track::Audio(a0) else {
    fail("第 1 轨应为音频")
  }
  guard r2.tracks[1] is @moodiainfo.Track::Video(v1) else {
    fail("第 2 轨应为视频")
  }
  println(
    "ET mt6-swap container=\{zt_dur(r2.duration)} t1_a_src=\{zt_dur(a0.duration)} t2_v_src=\{zt_dur(v1.duration)} t2_v_play=\{zt_dur(v1.playback_duration)} t2_v_br=\{zt_i64(v1.bitrate)} total_br=\{zt_i64(r2.bitrate)}",
  )
  assert_eq(v1.duration, dur(7307, 12800), msg="混用与轨序无关")
  assert_eq(a0.duration, None, msg="音频截断 → 留空")
  assert_eq(r2.bitrate, None)
}

///|
async test "mt7）父界短 8 字节·可定位：视频第 2 段 traf 盒声明少 8（末条目 (8,0) 的 8 字节被当成一个 8 字节空盒跳过）→ 视频留空（不借音轨盒头作条目）、音频仍 4184/44100、总码率留空" {
  let v2 = etm(1, 1835L, [
    etr(0x301, 10, zt_pairs(9, 512, 100) + be32(8) + be32(0)),
  ]).with_cut(cut=8)
  let f = etm_file(zt_moov(), [
    (1, [etm_v1(), etm_audio()[0]], b""),
    (2, [v2, etm_audio()[1]], b""),
  ])
  let top = f.traf_tops[2].to_int()
  assert_eq(zt_u32(f.bytes, top + 4), 0x74726166, msg="盒类型 traf")
  let actual_traf_len = 8 + 16 + 20 + (8 + 12 + 80)
  assert_eq(
    zt_u32(f.bytes, top),
    actual_traf_len - 8,
    msg="traf 盒声明少 8",
  )
  let leftover = top + actual_traf_len - 8
  assert_eq(
    zt_u32(f.bytes, leftover),
    8,
    msg="被提前读到的 8 字节：size 8",
  )
  let a_top = leftover + 8
  assert_eq(
    zt_u32(f.bytes, a_top + 4),
    0x74726166,
    msg="音频 traf 紧随其后、可定位",
  )
  let r = probe_bytes(f.bytes)
  zt_print("mt7", f_bytes(f), r)
  assert_eq(
    zt_v(r).duration,
    None,
    msg="末条目在父界外 → 不借音轨盒头 → 留空",
  )
  assert_eq(
    zt_a(r).duration,
    dur(4184, 44100),
    msg="可定位的另一轨照旧",
  )
  assert_eq(zt_a(r).bitrate, Some(107931))
  assert_eq(r.bitrate, None)
}

///|
async test "mt8）父界短 8 字节·不可定位：末条目 (512,100) 的 8 字节被当成 size 512 的盒吞掉音轨 traf → 视频留空、音频也不拿 4096 半段当全轨（留空），不靠扫描猜头" {
  let v2 = etm(1, 1835L, [
    etr(0x301, 10, zt_pairs(9, 512, 100) + be32(512) + be32(100)),
  ]).with_cut(cut=8)
  let f = etm_file(zt_moov(), [
    (1, [etm_v1(), etm_audio()[0]], b""),
    (2, [v2, etm_audio()[1]], b""),
  ])
  let top = f.traf_tops[2].to_int()
  let actual_traf_len = 8 + 16 + 20 + (8 + 12 + 80)
  let leftover = top + actual_traf_len - 8
  assert_eq(
    zt_u32(f.bytes, leftover),
    512,
    msg="被提前读到的 8 字节：size 512（吞掉音轨 traf）",
  )
  let r = probe_bytes(f.bytes)
  zt_print("mt8", f_bytes(f), r)
  assert_eq(zt_v(r).duration, None)
  assert_eq(
    zt_a(r).duration,
    None,
    msg="moof 结构坏 + 音频在其中缺席 → 不拿 4096 半段当全轨",
  )
  assert_eq(r.bitrate, None)
}

///|
async test "mt9）残尾 / 物理截短：moof2 末尾 3 字节残尾（两轨都齐）→ 轨级不受影响 6955 / 4184；物理截短（moof2 音频 traf 条目只到一半、mdat 缺）→ 音频留空、视频 6955、总码率留空" {
  let v2 = etm(1, 1835L, [etr(0x301, 10, zt_pairs(10, 512, 100))])
  let f = etm_file(zt_moov(), [
    (1, [etm_v1(), etm_audio()[0]], b""),
    (2, [v2, etm_audio()[1]], b"\x00\x00\x00"),
  ])
  let r = probe_bytes(f.bytes)
  zt_print("mt9-resid", f_bytes(f), r)
  assert_eq(zt_v(r).duration, dur(6955, 12800), msg="残尾不丢 traf")
  assert_eq(zt_a(r).duration, dur(4184, 44100))
  let g = etm_file(zt_moov(), [
    (1, [etm_v1(), etm_audio()[0]], b""),
    (2, [v2, etm_audio()[1]], b""),
  ])
  // 物理截短：从音频 traf 的条目区中间切掉文件尾（含 mdat）
  let a_top = g.traf_tops[3].to_int()
  let cut_at = a_top + 8 + 16 + 20 + 8 + 12 + 4
  let bytes = g.bytes[0:cut_at].to_owned()
  let r2 = probe_bytes(bytes)
  println(
    "ET mt9-cut container=\{zt_dur(r2.duration)} v_src=\{zt_dur(zt_v(r2).duration)} v_play=\{zt_dur(zt_v(r2).playback_duration)} v_br=\{zt_i64(zt_v(r2).bitrate)} a_src=\{zt_dur(zt_a(r2).duration)} a_br=\{zt_i64(zt_a(r2).bitrate)} total_br=\{zt_i64(r2.bitrate)} bytes=\{bytes.length()}",
  )
  assert_eq(zt_v(r2).duration, dur(6955, 12800), msg="视频 traf 完整")
  assert_eq(zt_a(r2).duration, None, msg="音频条目物理截短 → 留空")
  assert_eq(r2.bitrate, None)
}

///|
async test "mt10）请求与预算：混用件 / 尾表为空件 / 父界短 8 件的请求序列同形状（五盒头 + 三体窗口 = 10 次，首请求 0:16）" {
  let v2a = etm(1, 1835L, [
    etr(0x001, 10, b""),
    etr(0x301, 4, zt_pairs(4, 88, 100)),
  ]).with_tfhd(flags=0x020008, fields=be32(512))
  let fa = etm_file(zt_moov(), [
    (1, [etm_v1(), etm_audio()[0]], b""),
    (2, [v2a, etm_audio()[1]], b""),
  ])
  let ra : EtLogReader = { data: fa.bytes, calls: [], }
  let _ = @moodiainfo.probe(ra)
  let v2b = etm(1, 1835L, [etr(0x001, 10, b"")]).with_tfhd(
    flags=0x020008,
    fields=be32(512),
  )
  let fb = etm_file(zt_moov(), [
    (1, [etm_v1(), etm_audio()[0]], b""),
    (2, [v2b, etm_audio()[1]], b""),
  ])
  let rb : EtLogReader = { data: fb.bytes, calls: [], }
  let _ = @moodiainfo.probe(rb)
  let v2c = etm(1, 1835L, [
    etr(0x301, 10, zt_pairs(9, 512, 100) + be32(8) + be32(0)),
  ]).with_cut(cut=8)
  let fc = etm_file(zt_moov(), [
    (1, [etm_v1(), etm_audio()[0]], b""),
    (2, [v2c, etm_audio()[1]], b""),
  ])
  let rc : EtLogReader = { data: fc.bytes, calls: [], }
  let _ = @moodiainfo.probe(rc)
  assert_eq(ra.calls.length(), 10)
  assert_eq(rb.calls.length(), 10)
  assert_eq(rc.calls.length(), 10)
  assert_eq(ra.calls[0], (0L, 16))
  let mut la = "MTREQ mixed"
  let mut lb = "MTREQ stride0"
  let mut lc = "MTREQ cut8"
  let mut k = 0
  while k < 10 {
    la = la + " \{ra.calls[k].0}:\{ra.calls[k].1}"
    lb = lb + " \{rb.calls[k].0}:\{rb.calls[k].1}"
    lc = lc + " \{rc.calls[k].0}:\{rc.calls[k].1}"
    k = k + 1
  }
  println(la)
  println(lb)
  println(lc)
}

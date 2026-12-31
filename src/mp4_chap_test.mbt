///|
// MP4/MOV QuickTime 章节列表（mp4chap1）黑盒：只走公开 probe。依据 Apple QTFF「Chapter lists」「Text sample data」原句
// （mp4chap1/验证记录/06_spec/10_quotes.txt）：章节 = 一条文本轨、每章一个样本、样本显示时间 = 章节起点；
// 由一条「已启用」轨的 tref/chap 引用指到它；样本 = 16 位字节长 + 文本。14 件语料没有章节轨 → 全是手算合成，真样本缺口明列。
// 助手 box / be16 / be32 / zeros / ftyp / mvhd / mdhd / hdlr / identity_matrix / elst / stts_box / stsc_box / stco_box / st2_stsz_raw
// 在 trex_bitrate_test.mbt / mp4_stts_bounds_test.mbt；probe_bytes 同；vr_* 在 probe_bounds_test.mbt。

///|
/// tkhd（v0）：flags 低 24 位（bit0 = track_enabled）
fn ch_tkhd(id : Int32, flags : Int32) -> Bytes {
  box(
    "tkhd",
    be32(flags) +
    zeros(4) +
    zeros(4) +
    be32(id) +
    zeros(4) +
    zeros(4) +
    zeros(8) +
    be16(0) +
    be16(0) +
    be16(0) +
    be16(0) +
    identity_matrix() +
    be32(0) +
    be32(0),
  )
}

///|
/// tref/chap：引用的 track_ID 列表
fn ch_tref(ids : Array[Int32]) -> Bytes {
  let mut body = b""
  for i in ids {
    body = body + be32(i)
  }
  box("tref", box("chap", body))
}

///|
/// 文本样本：16 位字节长 + 文本（UTF-8）
fn ch_sample(text : String) -> Bytes {
  let t = @utf8.encode(text)
  be16(t.length()) + t
}

///|
/// 文本样本：16 位字节长 + UTF-16BE（带 BOM）
fn ch_sample16(text : String) -> Bytes {
  let mut body = b"\xFE\xFF"
  for c in text {
    let cp = c.to_int()
    // 本用例只用 BMP 字符（超出范围的码点这里不处理）
    body = body + be16(cp & 0xFFFF)
  }
  be16(body.length()) + body
}

///|
/// stsd：声明 entries 条、实际只写 1 条 text 样本条目（entries=2 → 声明 2 实 1 的损坏反例）；
/// 条目 = 8 字节保留 + data_ref_index，再 24 字节文本描述占位（解析只核边界）
fn ch_stsd(entries~ : Int32 = 1) -> Bytes {
  let e = box("text", zeros(8) + zeros(24))
  box("stsd", zeros(4) + be32(entries) + e)
}

///|
/// stsz：逐样本尺寸表
fn ch_stsz(sizes : Array[Int32]) -> Bytes {
  let mut extra = b""
  for s in sizes {
    extra = extra + be32(s)
  }
  st2_stsz_raw(0, 0, sizes.length(), extra)
}

///|
/// 章节文本轨的 stbl：stts 条目 (count, delta)、尺寸、块偏移（随 mdat 载荷起点变）、stsc
fn ch_stbl(
  runs : Array[(Int32, Int32)],
  sizes : Array[Int32],
  offsets : (Int32) -> Array[Int32],
  stsc : Array[(Int32, Int32, Int32)],
  payload_at : Int32,
  stsd~ : Bytes = ch_stsd(),
  stts~ : Bytes = b"",
  stsz~ : Bytes = b"",
  stco~ : Bytes = b"",
) -> Bytes {
  let stts_box_real = if stts.length() > 0 {
    stts
  } else {
    stts_box(0, 0, runs)
  }
  let stsz_real = if stsz.length() > 0 { stsz } else { ch_stsz(sizes) }
  let stco_real = if stco.length() > 0 {
    stco
  } else {
    stco_box(offsets(payload_at))
  }
  box("stbl", stsd + stts_box_real + stsz_real + stco_real + stsc_box(stsc))
}

///|
/// 两条轨的文件：视频轨（已启用，tref/chap → 引用）+ 章节文本轨（id、handler、edts 自定）+ mdat 载荷；块偏移按真实 mdat 载荷起点回填
fn ch_file(
  build_chap_stbl : (Int32) -> Bytes,
  payload : Bytes,
  v_tkhd~ : Bytes = ch_tkhd(1, 1),
  v_tref~ : Bytes = ch_tref([2]),
  chap_id~ : Int32 = 2,
  chap_handler~ : Bytes = b"text",
  chap_edts~ : Bytes = b"",
  chap_extra~ : Bytes = b"",
  chap_tref~ : Bytes = b"",
  chap_mdhd~ : Bytes = mdhd(1000, 1000),
  extra_trak~ : Bytes = b"",
  pre_trak~ : Bytes = b"",
  chap_tkhd~ : Bytes = b"",
  v_stco~ : (Int32) -> Bytes = fn(_pa) { st2_stco() },
  v_stsz~ : Bytes = stsz_box(10),
) -> Bytes {
  // 章节轨的 tkhd：默认按 chap_id 生成（chap_id 0 = 「有 tkhd 但 id 0」）；给了 chap_tkhd 就用它（例如只有 flags 的）
  let chap_tkhd_real = if chap_tkhd.length() > 0 {
    chap_tkhd
  } else {
    ch_tkhd(chap_id, 0)
  }
  let build = fn(payload_at : Int32) -> Bytes {
    let v_stbl = box(
      "stbl",
      ch_stsd() +
      st2_stsc() +
      stts_box(0, 0, [(10, 100)]) +
      v_stsz +
      v_stco(payload_at),
    )
    let v_trak = box(
      "trak",
      v_tkhd +
      v_tref +
      box("mdia", mdhd(1000, 1000) + hdlr("vide") + box("minf", v_stbl)),
    )
    let c_trak = box(
      "trak",
      chap_tkhd_real +
      chap_edts +
      chap_tref +
      box(
        "mdia",
        chap_mdhd +
        box("hdlr", zeros(4) + zeros(4) + chap_handler + zeros(12) + b"\x00") +
        box("minf", build_chap_stbl(payload_at)),
      ) +
      chap_extra,
    )
    ftyp() +
    box("moov", mvhd(1000, 1000) + v_trak + pre_trak + c_trak + extra_trak) +
    box("mdat", payload)
  }
  let probe = build(0)
  build(probe.length() - payload.length())
}

///|
/// mdhd v1：ver/flags(1) + ctime 8 + mtime 8 + timescale 4 + duration 8 + lang 2 + 预定义 2 = 36 字节体
fn ch_mdhd_v1(timescale : Int32, duration : Int64) -> Bytes {
  box(
    "mdhd",
    be32(0x01000000) +
    zeros(8) +
    zeros(8) +
    be32(timescale) +
    fg_be64(duration) +
    be16(0x55C4) +
    be16(0),
  )
}

///|
/// edts/elst v0 带倍率：每条 (segment_duration, media_time 有符号, media_rate 16.16)
fn ch_elst_rate(entries : Array[(Int32, Int32, Int32)]) -> Bytes {
  let mut body = zeros(4) + be32(entries.length())
  for (seg, media, rate) in entries {
    let mt = if media < 0 {
      be32((media.to_int64() + 0x100000000L).to_int())
    } else {
      be32(media)
    }
    body = body + be32(seg) + mt + be32(rate)
  }
  box("edts", box("elst", body))
}

///|
/// 文本样本 + 附加 atom 尾（size 16 的 glyw + 可选第二个）
fn ch_sample_tail(text : String, tail : Bytes) -> Bytes {
  ch_sample(text) + tail
}

///|
fn ch_titles(r : @moodiainfo.Report) -> Array[String?] {
  let out : Array[String?] = []
  for c in r.chapters {
    out.push(c.title)
  }
  out
}

///|
fn ch_starts(r : @moodiainfo.Report) -> Array[(Int64, Int64)] {
  let out : Array[(Int64, Int64)] = []
  for c in r.chapters {
    out.push((c.start.units, c.start.timescale))
  }
  out
}

///|
fn ch_ends(r : @moodiainfo.Report) -> Array[Int64?] {
  let out : Array[Int64?] = []
  for c in r.chapters {
    match c.end {
      Some(d) => out.push(Some(d.units))
      None => out.push(None)
    }
  }
  out
}

///|
async test "mp4chap1 基本正例：已启用视频轨 tref/chap → 文本轨（3 样本 Intro / Part 2 / 尾声，stts 0/5000/3000，mdhd 1000）→ 3 章起点 0/5000/8000、终点 = 下一章起点、最后一章 end None；文本轨报成章节轨（不是字幕）；JSON 同核" {
  let s1 = ch_sample("Intro")
  let s2 = ch_sample("Part 2")
  let s3 = ch_sample("尾声")
  let sizes = [s1.length(), s2.length(), s3.length()]
  let stbl = fn(pa : Int32) {
    ch_stbl(
      [(1, 5000), (1, 3000), (1, 1000)],
      sizes,
      fn(p) { [p] },
      [(1, 3, 1)],
      pa,
    )
  }
  let r = probe_bytes(ch_file(stbl, s1 + s2 + s3))
  assert_eq(r.tracks.length(), 2)
  match r.tracks[1] {
    Chapter(_) => ()
    _ => fail("文本轨应报成章节轨，不是字幕")
  }
  assert_eq(r.chapters.length(), 3)
  assert_eq(ch_titles(r), [Some("Intro"), Some("Part 2"), Some("尾声")])
  assert_eq(ch_starts(r), [(0L, 1000L), (5000L, 1000L), (8000L, 1000L)])
  assert_eq(ch_ends(r), [Some(5000L), Some(8000L), None])
  let j = r.to_json_string(indent=0)
  assert_true(
    j.contains("\"kind\": \"chapter\"") || j.contains("\"kind\":\"chapter\""),
  )
  assert_true(j.contains("Intro"))
}

///|
async test "mp4chap1 标题解码与样本位置：UTF-16BE BOM 标题照解；长度字与体不符 → 标题 None 起点照报；控制字符 → None；多块 stco（2 块：2 + 1 样本）偏移各对各的；co64 同；样本落在 mdat 之外（虚拟大偏移）/ 尺寸超上限 / mdat 截断 → 标题 None、起点照报" {
  let a = ch_sample16("章节一")
  let b = ch_sample("two")
  let c = ch_sample("three")
  let sizes = [a.length(), b.length(), c.length()]
  // 多块：块 1 = a + b，块 2 = c
  let stbl = fn(pa : Int32) {
    ch_stbl(
      [(1, 1000), (1, 1000), (1, 1000)],
      sizes,
      fn(p) { [p, p + a.length() + b.length()] },
      [(1, 2, 1), (2, 1, 1)],
      pa,
    )
  }
  let r = probe_bytes(ch_file(stbl, a + b + c))
  assert_eq(ch_titles(r), [Some("章节一"), Some("two"), Some("three")])
  assert_eq(ch_starts(r), [(0L, 1000L), (1000L, 1000L), (2000L, 1000L)])
  // co64
  let stbl64 = fn(pa : Int32) {
    let co64 = box("co64", zeros(4) + be32(1) + be32(0) + be32(pa))
    ch_stbl(
      [(1, 1000), (1, 1000), (1, 1000)],
      sizes,
      fn(p) { [p] },
      [(1, 3, 1)],
      pa,
      stco=co64,
    )
  }
  assert_eq(ch_titles(probe_bytes(ch_file(stbl64, a + b + c))), [
    Some("章节一"),
    Some("two"),
    Some("three"),
  ])
  // 长度字不符（声明 2 实际 5）→ 标题 None；控制字符 → None
  let bad_len = be16(2) + b"abcde"
  let ctrl = ch_sample("a\u{1}b")
  let d = ch_sample("ok")
  let stbl_bad = fn(pa : Int32) {
    ch_stbl(
      [(1, 1000), (1, 1000), (1, 1000)],
      [bad_len.length(), ctrl.length(), d.length()],
      fn(p) { [p] },
      [(1, 3, 1)],
      pa,
    )
  }
  let rb = probe_bytes(ch_file(stbl_bad, bad_len + ctrl + d))
  assert_eq(ch_titles(rb), [None, None, Some("ok")])
  assert_eq(ch_starts(rb), [(0L, 1000L), (1000L, 1000L), (2000L, 1000L)])
  // 虚拟大偏移（块偏移指到 0x7FFFFFF0，不在任何 mdat 载荷内）→ 轨仍认定、章节起点照报、标题 None
  let stbl_far = fn(pa : Int32) {
    ch_stbl([(1, 1000)], [d.length()], fn(_p) { [0x7FFFFFF0] }, [(1, 1, 1)], pa)
  }
  let rf = probe_bytes(ch_file(stbl_far, d))
  assert_eq(rf.tracks.length(), 2)
  match rf.tracks[1] {
    Chapter(_) => ()
    _ => fail("读不到标题时文本轨仍应是章节轨")
  }
  assert_eq((ch_titles(rf), ch_starts(rf)), ([None], [(0L, 1000L)]))
  // 尺寸超上限（stsz 说 5000 但 mdat 只有几个字节）→ 不读、None
  let stbl_big = fn(pa : Int32) {
    ch_stbl([(1, 1000)], [5000], fn(p) { [p] }, [(1, 1, 1)], pa)
  }
  assert_eq(ch_titles(probe_bytes(ch_file(stbl_big, d))), [None])
  // mdat 截断：样本后半被截 → 不在载荷内 → None
  let full = ch_file(stbl, a + b + c)
  let cut = full[0:full.length() - 2].to_owned()
  let rc = probe_bytes(cut)
  assert_eq(ch_titles(rc), [Some("章节一"), Some("two"), None])
}

///|
async test "mp4chap1 编辑表：无 elst → 媒体基原样；elst 单条 media_time 0（段长 = 影片基 1000，mdhd = mvhd = 1000）→ 原样；elst 空编辑 500 + media 0 → 起点整体 +500；media_time 预滚 200 → 起点 −200；影片基 3 与媒体基 1000 不整除 → 整个列表不报；elst 版本坏 → 不报；样本落在空编辑之前（media_time 500，样本在 0）→ 不报" {
  let s1 = ch_sample("a")
  let s2 = ch_sample("b")
  let sizes = [s1.length(), s2.length()]
  let stbl = fn(pa : Int32) {
    ch_stbl([(1, 1000), (1, 1000)], sizes, fn(p) { [p] }, [(1, 2, 1)], pa)
  }
  let no_file = ch_file(stbl, s1 + s2)
  let vr_no = vr_short(no_file, 1_000_000)
  let no = @moodiainfo.probe(vr_no)
  // 夹具自核：mdat 盒起点 = 文件长 − 8 − 载荷长，声明长 = 8 + 载荷长；章节样本的偏移 = mdat 载荷起点
  let mdat_at = no_file.length() - 8 - (s1 + s2).length()
  assert_eq(
    (
      c2_be32(no_file[mdat_at:mdat_at + 4].to_owned()),
      no_file[mdat_at + 4:mdat_at + 8].to_owned(),
    ),
    (8 + (s1 + s2).length(), b"mdat"),
  )
  assert_eq(vr_no.ats.contains(mdat_at.to_int64() + 8L), true)
  assert_eq((s1.length(), s2.length()), (3, 3))
  // 夹具自核：章节 stbl 里 stsz 条目数 2、stco 1 块、stts 2 条（rg_offset 给的是类型字段偏移 = 盒起点 + 4；体紧随其后）
  let sb = stbl(0)
  let sz_at = rg_offset(sb, b"stsz")
  let co_at = rg_offset(sb, b"stco")
  let ts_at = rg_offset(sb, b"stts")
  assert_eq(
    (
      c2_be32(sb[sz_at + 12:sz_at + 16].to_owned()),
      c2_be32(sb[co_at + 8:co_at + 12].to_owned()),
      c2_be32(sb[ts_at + 8:ts_at + 12].to_owned()),
    ),
    (2, 1, 2),
  )
  // 读序列：头 16 ×1、ftyp ×2、moov 头 + 体、mdat 头、两个章节样本各一次 → 共 8 次；样本读恰在 mdat 载荷起点与 +3
  assert_eq(vr_no.ats.length(), 8)
  assert_eq(
    (vr_no.ats[6], vr_no.ats[7]),
    (mdat_at.to_int64() + 8L, mdat_at.to_int64() + 11L),
  )
  assert_eq(no.tracks.length(), 2)
  match no.tracks[1] {
    Chapter(_) => ()
    _ => fail("无 elst：文本轨应是章节轨")
  }
  assert_eq(no.chapters.length(), 2)
  assert_eq(ch_titles(no), [Some("a"), Some("b")])
  assert_eq(ch_starts(no), [(0L, 1000L), (1000L, 1000L)])
  let e0 = probe_bytes(ch_file(stbl, s1 + s2, chap_edts=elst([(2000, 0)])))
  assert_eq(ch_starts(e0), [(0L, 1000L), (1000L, 1000L)])
  // 段长只盖住 media 0（第二个样本落在编辑之外）→ 整个列表不报
  assert_eq(
    probe_bytes(ch_file(stbl, s1 + s2, chap_edts=elst([(1000, 0)]))).chapters.length(),
    0,
  )
  let empty = probe_bytes(
    ch_file(stbl, s1 + s2, chap_edts=elst([(500, -1), (2000, 0)])),
  )
  assert_eq(ch_starts(empty), [(500L, 1000L), (1500L, 1000L)])
  // 预滚 media_time 200：第一个样本（媒体 0）落在编辑之前 → 映射不了 → 整个列表不报（映射层本身见白盒 L3）
  let preroll = probe_bytes(
    ch_file(stbl, s1 + s2, chap_edts=elst([(1500, 200)])),
  )
  assert_eq(preroll.chapters.length(), 0)
  // 不整除：mvhd 时间基 3
  let three = fn(pa : Int32) {
    let v_stbl = box(
      "stbl",
      ch_stsd() +
      st2_stsc() +
      stts_box(0, 0, [(10, 100)]) +
      stsz_box(10) +
      st2_stco(),
    )
    let v_trak = box(
      "trak",
      ch_tkhd(1, 1) +
      ch_tref([2]) +
      box("mdia", mdhd(1000, 1000) + hdlr("vide") + box("minf", v_stbl)),
    )
    let c_trak = box(
      "trak",
      ch_tkhd(2, 0) +
      elst([(1, 0)]) +
      box(
        "mdia",
        mdhd(1000, 1000) +
        box("hdlr", zeros(4) + zeros(4) + b"text" + zeros(12) + b"\x00") +
        box("minf", stbl(pa)),
      ),
    )
    ftyp() + box("moov", mvhd(3, 3) + v_trak + c_trak) + box("mdat", s1 + s2)
  }
  let probe3 = three(0)
  assert_eq(
    probe_bytes(three(probe3.length() - (s1 + s2).length())).chapters.length(),
    0,
  )
  // elst 版本坏
  let badver = box(
    "edts",
    box(
      "elst",
      be32(0x01000000) + be32(1) + be32(1000) + be32(0) + be16(0x0100) + be16(0),
    ),
  )
  assert_eq(
    probe_bytes(ch_file(stbl, s1 + s2, chap_edts=badver)).chapters.length(),
    0,
  )
  // 样本落在空编辑之前：elst [(500, -1), (1500, 500)]：样本 0 / 1000 在媒体时间里落在哪？0 < 500 → 不在任何 media_time ≥ 0 的编辑里 → 不报
  let gap = probe_bytes(
    ch_file(stbl, s1 + s2, chap_edts=elst([(500, -1), (1500, 500)])),
  )
  assert_eq(gap.chapters.length(), 0)
}

///|
async test "mp4chap1 认定门：引用轨未启用 → 不认；被引用轨 handler 不是 text → 不认；引用不存在的 id → 不认；自引 → 不认；环（A 引 B、B 引 A，都是 text）→ 不认；两条已启用轨各带 chap → 取 moov 顺序第一个；同一轨重复引用同一 id → 只认一次；普通字幕轨（没被引用）照旧是字幕、无章节；tref 排在 mdia 之前照认" {
  let s1 = ch_sample("a")
  let stbl = fn(pa : Int32) {
    ch_stbl([(1, 1000)], [s1.length()], fn(p) { [p] }, [(1, 1, 1)], pa)
  }
  assert_eq(
    probe_bytes(ch_file(stbl, s1, v_tkhd=ch_tkhd(1, 0))).chapters.length(),
    0,
  )
  assert_eq(
    probe_bytes(ch_file(stbl, s1, chap_handler=b"subt")).chapters.length(),
    0,
  )
  assert_eq(
    probe_bytes(ch_file(stbl, s1, v_tref=ch_tref([7]))).chapters.length(),
    0,
  )
  assert_eq(
    probe_bytes(ch_file(stbl, s1, v_tref=ch_tref([1]))).chapters.length(),
    0,
  )
  // 环：章节轨自己也有 tref/chap → 指回 1
  let cyc = probe_bytes(ch_file(stbl, s1, chap_tref=ch_tref([1])))
  assert_eq(cyc.chapters.length(), 0)
  match cyc.tracks[1] {
    Subtitle(_) => ()
    _ => fail("环时文本轨仍是普通字幕")
  }
  // 重复引用同一 id → 认一次
  assert_eq(
    probe_bytes(ch_file(stbl, s1, v_tref=ch_tref([2, 2]))).chapters.length(),
    1,
  )
  // 两条已启用轨各带 chap（轨 1 → 2，轨 3 → 4）；moov 顺序第一个（轨 1）的列表生效
  let s_x = ch_sample("first")
  let s_y = ch_sample("second")
  let stbl_x = fn(pa : Int32) {
    ch_stbl([(1, 1000)], [s_x.length()], fn(p) { [p] }, [(1, 1, 1)], pa)
  }
  let stbl_y = fn(pa : Int32) {
    ch_stbl([(1, 1000)], [s_y.length()], fn(p) { [p] }, [(1, 1, 1)], pa)
  }
  let two = fn(pa : Int32) {
    let v_stbl = box(
      "stbl",
      ch_stsd() +
      st2_stsc() +
      stts_box(0, 0, [(10, 100)]) +
      stsz_box(10) +
      st2_stco(),
    )
    let md = fn(h : Bytes) -> Bytes {
      box("hdlr", zeros(4) + zeros(4) + h + zeros(12) + b"\x00")
    }
    let t1 = box(
      "trak",
      ch_tkhd(1, 1) +
      ch_tref([2]) +
      box("mdia", mdhd(1000, 1000) + md(b"vide") + box("minf", v_stbl)),
    )
    let t2 = box(
      "trak",
      ch_tkhd(2, 0) +
      box("mdia", mdhd(1000, 1000) + md(b"text") + box("minf", stbl_x(pa))),
    )
    let t3 = box(
      "trak",
      ch_tkhd(3, 1) +
      ch_tref([4]) +
      box("mdia", mdhd(1000, 1000) + md(b"vide") + box("minf", v_stbl)),
    )
    let t4 = box(
      "trak",
      ch_tkhd(4, 0) +
      box(
        "mdia",
        mdhd(1000, 1000) + md(b"text") + box("minf", stbl_y(pa + s_x.length())),
      ),
    )
    ftyp() +
    box("moov", mvhd(1000, 1000) + t1 + t2 + t3 + t4) +
    box("mdat", s_x + s_y)
  }
  let pt = two(0)
  let r2 = probe_bytes(two(pt.length() - (s_x + s_y).length()))
  assert_eq(ch_titles(r2), [Some("first")])
  // 轨 4 是第二个列表的文本轨：没被选中的列表，它的文本轨仍是字幕
  match r2.tracks[3] {
    Subtitle(_) => ()
    _ => fail("第二个列表的文本轨应仍是字幕")
  }
  // 普通字幕轨（没被引用）→ 字幕、无章节：把 tref 换成 hint 引用
  let plain = probe_bytes(
    ch_file(stbl, s1, v_tref=box("tref", box("hint", be32(2)))),
  )
  assert_eq(plain.chapters.length(), 0)
  match plain.tracks[1] {
    Subtitle(_) => ()
    _ => fail("没被 chap 引用的文本轨应是字幕")
  }
  // tref 排在 mdia 之前（本文件夹具就是 tkhd → tref → mdia）：上面正例已覆盖；再核 tkhd 排在 tref 之后也行
  let reordered = fn(pa : Int32) {
    let v_stbl = box(
      "stbl",
      ch_stsd() +
      st2_stsc() +
      stts_box(0, 0, [(10, 100)]) +
      stsz_box(10) +
      st2_stco(),
    )
    let v_trak = box(
      "trak",
      ch_tref([2]) +
      ch_tkhd(1, 1) +
      box("mdia", mdhd(1000, 1000) + hdlr("vide") + box("minf", v_stbl)),
    )
    let c_trak = box(
      "trak",
      ch_tkhd(2, 0) +
      box(
        "mdia",
        mdhd(1000, 1000) +
        box("hdlr", zeros(4) + zeros(4) + b"text" + zeros(12) + b"\x00") +
        box("minf", stbl(pa)),
      ),
    )
    ftyp() + box("moov", mvhd(1000, 1000) + v_trak + c_trak) + box("mdat", s1)
  }
  let pr = reordered(0)
  assert_eq(ch_titles(probe_bytes(reordered(pr.length() - s1.length()))), [
    Some("a"),
  ])
}

///|
/// 样本表各件可换的章节文件（损坏用例）
fn ch_dmg(
  sizes : Array[Int32],
  payload : Bytes,
  stts~ : Bytes = b"",
  stsz~ : Bytes = b"",
  stco~ : Bytes = b"",
  stsc~ : Array[(Int32, Int32, Int32)] = [(1, 2, 1)],
  stsd~ : Bytes = ch_stsd(),
  runs~ : Array[(Int32, Int32)] = [(1, 1000), (1, 1000)],
) -> Bytes {
  ch_file(
    fn(pa : Int32) {
      ch_stbl(runs, sizes, fn(p) { [p] }, stsc, pa, stts~, stsz~, stco~, stsd~)
    },
    payload,
  )
}

///|
async test "mp4chap1 样本表损坏：stts 版本坏 / 条目装不满 / 截断、stsz 缺、stco 缺、stsc 缺、stsc 指第 2 条描述（条目不存在）→ 都不报；stts 展开数与 stsz 样本数不等 → 不报；stts 条目数超上限 → 不报；stsd 声明 2 实 1 → 不报" {
  let s1 = ch_sample("a")
  let s2 = ch_sample("b")
  let sizes = [s1.length(), s2.length()]
  assert_eq(probe_bytes(ch_dmg(sizes, s1 + s2)).chapters.length(), 2)
  // stts 版本坏
  let bad_ver = box(
    "stts",
    be32(0x01000000) + be32(2) + be32(1) + be32(0) + be32(1) + be32(1000),
  )
  assert_eq(
    probe_bytes(ch_dmg(sizes, s1 + s2, stts=bad_ver)).chapters.length(),
    0,
  )
  // 条目装不满（声明 2 条只给 1 条半）
  let short = be32(8 + 8 + 12) +
    b"stts" +
    zeros(4) +
    be32(2) +
    be32(1) +
    be32(0) +
    be32(1)
  assert_eq(
    probe_bytes(ch_dmg(sizes, s1 + s2, stts=short)).chapters.length(),
    0,
  )
  // 展开 2 与 stsz 声明 1 不等
  assert_eq(
    probe_bytes(ch_dmg(sizes, s1 + s2, stsz=ch_stsz([s1.length()]))).chapters.length(),
    0,
  )
  // stsz 缺（给个 free 盒占位）
  assert_eq(
    probe_bytes(ch_dmg(sizes, s1 + s2, stsz=box("free", zeros(4)))).chapters.length(),
    0,
  )
  // stco 缺
  assert_eq(
    probe_bytes(ch_dmg(sizes, s1 + s2, stco=box("free", zeros(4)))).chapters.length(),
    0,
  )
  // stsc 指第 2 条描述
  assert_eq(
    probe_bytes(ch_dmg(sizes, s1 + s2, stsc=[(1, 2, 2)])).chapters.length(),
    0,
  )
  // stsd 声明 2 实 1
  assert_eq(
    probe_bytes(ch_dmg(sizes, s1 + s2, stsd=ch_stsd(entries=2))).chapters.length(),
    0,
  )
  // stts 条目数超上限：4097 条 (1, 0)
  let many : Array[(Int32, Int32)] = []
  for _ in 0..<4097 {
    many.push((1, 0))
  }
  assert_eq(probe_bytes(ch_dmg(sizes, s1 + s2, runs=many)).chapters.length(), 0)
}

///|
/// 读序列里第一次读到某个偏移的序号（0 起；没读到 -1）
fn ch_read_index(ats : Array[Int64], at : Int64) -> Int32 {
  let mut i = 0
  while i < ats.length() {
    if ats[i] == at {
      return i
    }
    i = i + 1
  }
  -1
}

///|
async test "mp4chap1 短读 / I/O / 读量：每次最多 7 字节 → 无 moov 无章节不崩；I/O 按受控 Reader 的读序号精确打在章节样本那次读上抛出；样本读不到 → 标题 None 起点照报；章节样本只读自己的字节：读量 = 头 + 盒头 + moov + 3 个样本，不扫 mdat 其余" {
  let s1 = ch_sample("Intro")
  let s2 = ch_sample("Part 2")
  let s3 = ch_sample("尾声")
  let sizes = [s1.length(), s2.length(), s3.length()]
  let stbl = fn(pa : Int32) {
    ch_stbl(
      [(1, 5000), (1, 3000), (1, 1000)],
      sizes,
      fn(p) { [p] },
      [(1, 3, 1)],
      pa,
    )
  }
  // mdat 里样本之后再放 1000 字节填充，不应被读
  let data = ch_file(stbl, s1 + s2 + s3 + zeros(1000))
  // 每次 7 字节的短读：moov 读不全 → 无轨无章节，不崩
  assert_eq(@moodiainfo.probe(vr_short(data, 7)).tracks.length(), 0)
  // 先正常跑一遍拿到读序列（ats），再用「第 k 次读抛错」的受控 Reader 精确打在章节样本那一次读上：
  // 第 3 次读是 moov 头（顶层头阶段），这里要的是 mdat 载荷起点那次（第 k 次，k = ats 里首个等于样本偏移的序号 + 1）
  let vr = vr_short(data, 1_000_000)
  let r = @moodiainfo.probe(vr)
  assert_eq(ch_titles(r), [Some("Intro"), Some("Part 2"), Some("尾声")])
  // mdat 盒起点 = 文件长 − 8 − 载荷长；载荷（= 第一个章节样本）在 +8
  let mdat_at = data.length() - 8 - (s1 + s2 + s3 + zeros(1000)).length()
  let first_at = mdat_at.to_int64() + 8L
  let k = ch_read_index(vr.ats, first_at)
  // 读序列：头 16、ftyp（1–2 次）、moov 头 + 体、mdat 头（mdat 盒起点）、然后才是第一个章节样本
  assert_true(k >= 5)
  assert_eq(vr.ats[k - 1], mdat_at.to_int64())
  try @moodiainfo.probe(vr_fail(data, k.to_int() + 1)) catch {
    @moodiainfo.ReaderError::Io(source~) =>
      inspect(source, content="virtual read failure")
    _ => fail("应抛 Io")
  } noraise {
    _ => fail("应抛 ReaderError")
  }
  // 文件截在 mdat 盒头前：载荷一个字节都没有 → 样本不在任何 mdat 载荷内 → 不读、标题 None、起点照报（轨仍认定）
  let vr_none = vr_short(data[0:mdat_at].to_owned(), 1_000_000)
  let r_none = @moodiainfo.probe(vr_none)
  assert_eq(ch_titles(r_none), [None, None, None])
  assert_eq(ch_starts(r_none), [(0L, 1000L), (5000L, 1000L), (8000L, 1000L)])
  // 读量：每次读都 ≤ moov 体长；章节样本读了 3 次各恰一个样本；mdat 里样本后的 1000 字节填充一个字节都没读
  let fl = ftyp().length()
  let moov_len = c2_be32(data[fl:fl + 4].to_owned())
  assert_true(vr.max_len <= moov_len)
  let tail = first_at + (s1 + s2 + s3).length().to_int64()
  for at in vr.ats {
    assert_true(at < tail)
  }
  assert_eq(ch_read_index(vr.ats, first_at + s1.length().to_int64()) >= 0, true)
  assert_eq(
    ch_read_index(vr.ats, first_at + (s1 + s2).length().to_int64()) >= 0,
    true,
  )
  assert_true(
    vr.bytes <=
    16L +
    16L +
    fl.to_int64() +
    16L +
    moov_len.to_int64() +
    16L +
    (s1.length() + s2.length() + s3.length()).to_int64() +
    48L,
  )
  assert_true(vr.bytes <= 67108864L)
}

///|
/// 一条普通字幕 / 相邻轨（handler subt，id 3，空 stbl），用来核「别的轨不变」
fn ch_other_trak(id : Int32, handler : String) -> Bytes {
  let stbl = box(
    "stbl",
    ch_stsd() +
    st2_stsc() +
    stts_box(0, 0, [(10, 100)]) +
    stsz_box(10) +
    st2_stco(),
  )
  box(
    "trak",
    ch_tkhd(id, 0) +
    box("mdia", mdhd(1000, 1000) + hdlr(handler) + box("minf", stbl)),
  )
}

///|
async test "mp4chap2 标题后的附加 atom（公开 probe）：文本后跟合法 atom（一个 / 两个）→ 标题照给、起点不变；坏尾（size<8 / 越过样本尾 / size=0 / 剩 1 字节）→ 标题 None、起点照报；UTF-16 带尾 → 照给；普通字幕相邻轨不变" {
  let s_a = ch_sample_tail("Intro", be32(16) + b"glyw" + zeros(8))
  let s_b = ch_sample_tail(
    "Part 2",
    be32(16) + b"glyw" + zeros(8) + (be32(12) + b"font" + zeros(4)),
  )
  let stbl = fn(pa : Int32) {
    ch_stbl(
      [(1, 1000), (1, 1000)],
      [s_a.length(), s_b.length()],
      fn(p) { [p] },
      [(1, 2, 1)],
      pa,
    )
  }
  let r = probe_bytes(
    ch_file(stbl, s_a + s_b, extra_trak=ch_other_trak(3, "sbtl")),
  )
  assert_eq(ch_titles(r), [Some("Intro"), Some("Part 2")])
  assert_eq(ch_starts(r), [(0L, 1000L), (1000L, 1000L)])
  match r.tracks[2] {
    Subtitle(_) => ()
    _ => fail("相邻普通字幕轨应仍是字幕")
  }
  // 坏尾四种：标题 None、起点照报
  let bad_tails = [
    be32(4) + b"glyw",
    be32(100) + b"glyw" + zeros(4),
    be32(0) + b"glyw" + zeros(8),
    b"\x00",
  ]
  for tail in bad_tails {
    let s_bad = ch_sample_tail("bad", tail)
    let stbl_bad = fn(pa : Int32) {
      ch_stbl(
        [(1, 1000), (1, 1000)],
        [s_bad.length(), s_b.length()],
        fn(p) { [p] },
        [(1, 2, 1)],
        pa,
      )
    }
    let rb = probe_bytes(ch_file(stbl_bad, s_bad + s_b))
    assert_eq(ch_titles(rb), [None, Some("Part 2")])
    assert_eq(ch_starts(rb), [(0L, 1000L), (1000L, 1000L)])
  }
  // UTF-16 带合法尾
  let u16 = ch_sample16("章节") + (be32(16) + b"glyw" + zeros(8))
  let stbl_u = fn(pa : Int32) {
    ch_stbl([(1, 1000)], [u16.length()], fn(p) { [p] }, [(1, 1, 1)], pa)
  }
  assert_eq(ch_titles(probe_bytes(ch_file(stbl_u, u16))), [Some("章节")])
}

///|
async test "mp4chap2 认定的 id 唯一按全部轨（公开 probe）：同 id 一条 text 一条 vide（两序）→ 文本轨仍是字幕、章节 0；同号且其中一条带 chap 引用 → 不认；引用 0 号 / 引用没 tkhd 的 text 轨 → 不认；tkhd 只有 flags 没 id → 不认" {
  let s1 = ch_sample("a")
  let stbl = fn(pa : Int32) {
    ch_stbl([(1, 1000)], [s1.length()], fn(p) { [p] }, [(1, 1, 1)], pa)
  }
  // 同 id 2：text（章节候选）在前、vide 在后
  let same_vide = box(
    "trak",
    ch_tkhd(2, 0) +
    box(
      "mdia",
      mdhd(1000, 1000) +
      hdlr("vide") +
      box(
        "minf",
        box(
          "stbl",
          ch_stsd() +
          st2_stsc() +
          stts_box(0, 0, [(10, 100)]) +
          stsz_box(10) +
          st2_stco(),
        ),
      ),
    ),
  )
  let ra = probe_bytes(ch_file(stbl, s1, extra_trak=same_vide))
  assert_eq(ra.chapters.length(), 0)
  match ra.tracks[1] {
    Subtitle(_) => ()
    _ => fail("同 id 不唯一：text 轨不应是章节轨")
  }
  // vide 在前、text 在后（真交换：vide 轨插在章节轨之前，轨序 = 视频 1 / 视频 3 / 文本 3）
  let vide3 = box(
    "trak",
    ch_tkhd(3, 0) +
    box(
      "mdia",
      mdhd(1000, 1000) +
      hdlr("vide") +
      box(
        "minf",
        box(
          "stbl",
          ch_stsd() +
          st2_stsc() +
          stts_box(0, 0, [(10, 100)]) +
          stsz_box(10) +
          st2_stco(),
        ),
      ),
    ),
  )
  let rb = probe_bytes(
    ch_file(stbl, s1, chap_id=3, v_tref=ch_tref([3]), pre_trak=vide3),
  )
  assert_eq(rb.tracks.length(), 3)
  assert_eq(rb.chapters.length(), 0)
  match rb.tracks[1] {
    Video(_) => ()
    _ => fail("反序：位置 1 应是 vide 轨")
  }
  match rb.tracks[2] {
    Subtitle(_) => ()
    _ => fail("反序：位置 2 的 text 轨不应是章节轨")
  }
  // 引用者只有 flags 没 id（tkhd 体 4 字节、已启用）→ 它的 chap 引用不算
  let flags_only = be32(8 + 4) + b"tkhd" + be32(3)
  let rf = probe_bytes(ch_file(stbl, s1, v_tkhd=flags_only))
  assert_eq(rf.chapters.length(), 0)
  match rf.tracks[1] {
    Subtitle(_) => ()
    _ => fail("引用者 id 0：text 轨不应是章节轨")
  }
  // 目标只有 flags 没 id → id 0 → 引用 2 找不到它
  let rg = probe_bytes(ch_file(stbl, s1, chap_tkhd=flags_only))
  assert_eq(rg.chapters.length(), 0)
  // 同号且其中一条自带 chap 引用（指回 1）→ 不认
  let same_ref = box(
    "trak",
    ch_tkhd(2, 0) +
    ch_tref([1]) +
    box(
      "mdia",
      mdhd(1000, 1000) +
      hdlr("text") +
      box(
        "minf",
        box(
          "stbl",
          ch_stsd() +
          st2_stsc() +
          stts_box(0, 0, [(10, 100)]) +
          stsz_box(10) +
          st2_stco(),
        ),
      ),
    ),
  )
  let rc = probe_bytes(ch_file(stbl, s1, extra_trak=same_ref))
  assert_eq(rc.chapters.length(), 0)
  // 引用 0 号
  assert_eq(
    probe_bytes(ch_file(stbl, s1, v_tref=ch_tref([0]))).chapters.length(),
    0,
  )
  // 有 tkhd 但 id 0 的目标 → 引用 2 找不到它
  let rd = probe_bytes(ch_file(stbl, s1, chap_id=0))
  assert_eq(rd.chapters.length(), 0)
}

///|
async test "mp4chap2 认定门槛按实际描述（公开 probe）：stsd 首条目 subt（非文本）→ 轨仍认定章节轨、章节 0；stsc 选第 2 条（两条 text）→ 0；章节 stco 指到视频样本实现（恶意偏移）→ 标题 None、视频轨输出不变；mdhd v1（timescale@+20）→ 起点按 44100 基；mdhd 短体（timescale 读不到）→ 章节 0、轨仍认定" {
  let s1 = ch_sample("a")
  let s2 = ch_sample("b")
  let sizes = [s1.length(), s2.length()]
  // stsd 首条目 subt
  let stsd_subt = box(
    "stsd",
    zeros(4) + be32(1) + box("subt", zeros(8) + zeros(24)),
  )
  assert_eq(
    probe_bytes(ch_dmg(sizes, s1 + s2, stsd=stsd_subt)).chapters.length(),
    0,
  )
  match probe_bytes(ch_dmg(sizes, s1 + s2, stsd=stsd_subt)).tracks[1] {
    Chapter(_) => ()
    _ =>
      fail(
        "非文本描述：轨仍应是章节轨（认定与样本表分开）",
      )
  }
  // stsc 选第 2 条、stsd 两条 text
  let stsd_two = box(
    "stsd",
    zeros(4) +
    be32(2) +
    box("text", zeros(8) + zeros(24)) +
    box("text", zeros(8) + zeros(24)),
  )
  assert_eq(
    probe_bytes(ch_dmg(sizes, s1 + s2, stsc=[(1, 2, 2)], stsd=stsd_two)).chapters.length(),
    0,
  )
  // 伪装章节：视频样本实在 mdat 里（1000 字节 0xFF，视频 stco 指到载荷起点），章节第 1 块也指到同一处、第 2 块在视频区之后
  // → 第 1 章不读（与别的轨样本实现重叠）、标题 None、起点照报；第 2 章照读；Reader 读序列里没有视频区起点、有第 2 章偏移；视频轨照报（码率 8000）
  let v_bytes = Bytes::makei(1000, fn(_) { b'\xFF' })
  let two_chunks = fn(pa : Int32) {
    ch_stbl(
      [(1, 1000), (1, 1000)],
      [3, 3],
      fn(p) { [p, p + 1000] },
      [(1, 1, 1), (2, 1, 1)],
      pa,
    )
  }
  let fake_file = ch_file(
    two_chunks,
    v_bytes + s1 + s2,
    v_stco=fn(pa) { stco_box([pa]) },
    v_stsz=stsz_box(1),
  )
  let vr_fake = vr_short(fake_file, 1_000_000)
  let r_fake = @moodiainfo.probe(vr_fake)
  let p_at = (fake_file.length() - 1006).to_int64()
  assert_eq(
    (ch_titles(r_fake), ch_starts(r_fake)),
    ([None, Some("a")], [(0L, 1000L), (1000L, 1000L)]),
  )
  assert_eq(ch_read_index(vr_fake.ats, p_at) >= 0, false)
  assert_eq(ch_read_index(vr_fake.ats, p_at + 1000L) >= 0, true)
  let ctrl_file = ch_file(
    two_chunks,
    v_bytes + s1 + s2,
    v_stco=fn(pa) { stco_box([pa]) },
    v_stsz=stsz_box(1),
  )
  let r_ctrl = probe_bytes(ctrl_file)
  let (vf, vc) = (fg_track(r_fake, 0), fg_track(r_ctrl, 0))
  assert_eq(
    (vf.duration, vf.bitrate, vf.frame_rate),
    (vc.duration, vc.bitrate, vc.frame_rate),
  )
  assert_eq((vf.duration, vf.bitrate), (dur(1000, 1000), Some(8000L)))
  // 章节 stco 指到 mdat 之外 → 标题 None、起点照报；视频轨照报
  let r_far = probe_bytes(ch_dmg(sizes, s1 + s2, stco=stco_box([64])))
  assert_eq(ch_titles(r_far), [None, None])
  match r_far.tracks[0] {
    Video(v) => assert_eq(v.duration, dur(1000, 1000))
    _ => fail("视频轨应仍在")
  }
  // mdhd v1：timescale 44100 → 起点单位 / 44100
  let stbl_44 = fn(pa : Int32) {
    ch_stbl([(1, 44100), (1, 44100)], sizes, fn(p) { [p] }, [(1, 2, 1)], pa)
  }
  let r44 = probe_bytes(
    ch_file(stbl_44, s1 + s2, chap_mdhd=ch_mdhd_v1(44100, 88200L)),
  )
  assert_eq(ch_starts(r44), [(0L, 44100L), (44100L, 44100L)])
  // mdhd 短体（体 14 字节：timescale 装不下）→ timescale 0 → 章节 0；轨仍认定
  let stbl = fn(pa : Int32) {
    ch_stbl([(1, 1000), (1, 1000)], sizes, fn(p) { [p] }, [(1, 2, 1)], pa)
  }
  let mdhd_short = be32(8 + 14) + b"mdhd" + zeros(14)
  let rs = probe_bytes(ch_file(stbl, s1 + s2, chap_mdhd=mdhd_short))
  assert_eq(rs.chapters.length(), 0)
  match rs.tracks[1] {
    Chapter(_) => ()
    _ => fail("mdhd 短体：轨仍应是章节轨")
  }
}

///|
async test "mp4chap2 编辑表可靠性（公开 probe）：media_rate 2.0 → 章节 0、轨仍章节轨；media_time −2 → 0；v1 段长 2^63−1 → 0；同一 media_time 两次 → 0；elst 声明越过 edts 尾 → 0；1.0 倍率 + 空编辑 + 预滚 → 起点 / 终点照常、相邻字幕轨不变" {
  let s1 = ch_sample("a")
  let s2 = ch_sample("b")
  let sizes = [s1.length(), s2.length()]
  let stbl = fn(pa : Int32) {
    ch_stbl([(1, 1000), (1, 1000)], sizes, fn(p) { [p] }, [(1, 2, 1)], pa)
  }
  let with_edts = fn(edts : Bytes) -> Bytes {
    let f = ch_file(
      stbl,
      s1 + s2,
      chap_edts=edts,
      extra_trak=ch_other_trak(3, "sbtl"),
    )
    f
  }
  // 2.0 倍率 → 0
  let r2 = probe_bytes(with_edts(ch_elst_rate([(2000, 0, 0x00020000)])))
  assert_eq(r2.chapters.length(), 0)
  match r2.tracks[1] {
    Chapter(_) => ()
    _ => fail("倍率不 1：轨仍应是章节轨")
  }
  // media_time −2 → 0
  assert_eq(
    probe_bytes(with_edts(ch_elst_rate([(2000, -2, 0x00010000)]))).chapters.length(),
    0,
  )
  // 同一 media_time 两次 → 0
  assert_eq(
    probe_bytes(
      with_edts(ch_elst_rate([(1000, 0, 0x00010000), (1000, 0, 0x00010000)])),
    ).chapters.length(),
    0,
  )
  // 两个不同 media 起点但覆盖区间重叠（media 0 段 1500、media 1000 段 500）→ 不选第一条 → 0
  assert_eq(
    probe_bytes(
      with_edts(ch_elst_rate([(1500, 0, 0x00010000), (500, 1000, 0x00010000)])),
    ).chapters.length(),
    0,
  )
  // 有效多段：首尾相接（media 0 段 1500、media 1500 段 500）→ 起点 0 / 1000、终点 1000 / None
  let rmulti = probe_bytes(
    with_edts(ch_elst_rate([(1500, 0, 0x00010000), (500, 1500, 0x00010000)])),
  )
  assert_eq(
    (ch_titles(rmulti), ch_starts(rmulti), ch_ends(rmulti)),
    ([Some("a"), Some("b")], [(0L, 1000L), (1000L, 1000L)], [Some(1000L), None]),
  )
  // elst 声明越过 edts 尾（edts 只装 1 条的 8 字节尾巴、elst 声明 2 条）→ 0
  let elst_over = be32(8 + 8 + 20) +
    b"elst" +
    zeros(4) +
    be32(2) +
    be32(1000) +
    be32(0) +
    be32(0x00010000) +
    be32(1000) +
    be32(0)
  let edts_cut = be32(8 + 8 + 8 + 20) + b"edts" + elst_over
  assert_eq(probe_bytes(with_edts(edts_cut)).chapters.length(), 0)
  // v1 段长 2^63 − 1 → 0
  let elst_v1 = box(
    "elst",
    be32(0x01000000) +
    be32(1) +
    fg_be64(9223372036854775807L) +
    fg_be64(0L) +
    be32(0x00010000),
  )
  assert_eq(probe_bytes(with_edts(box("edts", elst_v1))).chapters.length(), 0)
  // 1.0 倍率：空编辑 500 + media 0 段 2000 → 起点 500 / 1500，终点 1500 / None；相邻字幕轨照旧
  let ok = probe_bytes(
    with_edts(ch_elst_rate([(500, -1, 0x00010000), (2000, 0, 0x00010000)])),
  )
  assert_eq(ch_titles(ok), [Some("a"), Some("b")])
  assert_eq(ch_starts(ok), [(500L, 1000L), (1500L, 1000L)])
  assert_eq(ch_ends(ok), [Some(1500L), None])
  match ok.tracks[2] {
    Subtitle(_) => ()
    _ => fail("相邻字幕轨不变")
  }
}

///|
/// 记录每次读取 [at, at+len) 的读取器（mp4frag3：按完整区间证明章节没碰伪造区）
struct ChSpanReader {
  data : Bytes
  spans : Array[(Int64, Int64)]
}

///|
fn ch_span_reader(data : Bytes) -> ChSpanReader {
  { data, spans: [], }
}

///|
impl @moodiainfo.Reader for ChSpanReader with fn length(self : ChSpanReader) -> Int64 raise @moodiainfo.ReaderError {
  self.data.length().to_int64()
}

///|
impl @moodiainfo.Reader for ChSpanReader with fn read(
  self : ChSpanReader,
  at~ : Int64,
  len~ : Int32,
) -> Bytes raise @moodiainfo.ReaderError {
  self.spans.push((at, len.to_int64()))
  if at < 0L || at >= self.data.length().to_int64() {
    b""
  } else {
    let end = if at + len.to_int64() > self.data.length().to_int64() {
      self.data.length().to_int64()
    } else {
      at + len.to_int64()
    }
    self.data[at.to_int():end.to_int()].to_owned()
  }
}

///|
/// 没有任何一次读取与 [lo, hi) 相交
fn ch_spans_avoid(
  spans : Array[(Int64, Int64)],
  lo : Int64,
  hi : Int64,
) -> Bool {
  for (at, n) in spans {
    if n > 0L && at < hi && at + n > lo {
      return false
    }
  }
  true
}

///|
/// 分片视频轨（id 4，空 stbl + mvex/trex 由调用处拼）：载荷区间来自 moof
fn ch_frag_video_trak() -> Bytes {
  let stbl = box(
    "stbl",
    ch_stsd() +
    st2_stsc() +
    stts_box(0, 0, [(10, 100)]) +
    box("stsz", zeros(12)) +
    box("stco", zeros(8)),
  )
  box(
    "trak",
    ch_tkhd(4, 0) +
    box("mdia", mdhd(1000, 0) + hdlr("vide") + box("minf", stbl)),
  )
}

///|
/// 分片伪装反例文件：moov(mvhd + 引用轨 1 + 分片轨 4 + 章节轨 2 + mvex) + mdat(载荷) + moof(轨 4 的 tfhd 显式 base 指到 payload_at + frag_off)；
/// 返回 (文件, mdat 载荷起点)——moof 在 mdat 之后，载荷起点不能从文件尾倒推
fn ch_frag_disguise_file(
  stbl : (Int32) -> Bytes,
  payload : Bytes,
  frag_off~ : Int32,
) -> (Bytes, Int64) {
  let probe = ftyp() +
    box(
      "moov",
      mvhd(1000, 1000) +
      ch_file_moov_parts(stbl, 0) +
      box("mvex", vc2_trex(4, 1, 100)),
    ) +
    box("mdat", payload)
  let p = (probe.length() - payload.length()).to_int()
  let file = ftyp() +
    box(
      "moov",
      mvhd(1000, 1000) +
      ch_file_moov_parts(stbl, p) +
      box("mvex", vc2_trex(4, 1, 100)),
    ) +
    box("mdat", payload) +
    moof(
      1,
      box(
        "traf",
        fg_tfhd(4, 0x1, base=(p + frag_off).to_int64()) +
        fg_trun(0x201, 0, [], [60]),
      ),
    )
  (file, p.to_int64())
}

///|
/// 分片伪装反例文件（traf 盒由调用处给）：结构同 ch_frag_disguise_file——moov(mvhd + 引用轨 1 + 分片轨 4 + 章节轨 2 + mvex trex(4, 100)) + mdat + moof(轨 4)
/// 返回 (文件, mdat 载荷起点)——moof 在 mdat 之后，载荷起点不能从文件尾倒推
fn ch_frag_custom_file(
  stbl : (Int32) -> Bytes,
  payload : Bytes,
  traf_box : (Int64) -> Bytes,
) -> (Bytes, Int64) {
  let probe = ftyp() +
    box(
      "moov",
      mvhd(1000, 1000) +
      ch_file_moov_parts(stbl, 0) +
      box("mvex", vc2_trex(4, 1, 100)),
    ) +
    box("mdat", payload)
  let p = (probe.length() - payload.length()).to_int()
  let file = ftyp() +
    box(
      "moov",
      mvhd(1000, 1000) +
      ch_file_moov_parts(stbl, p) +
      box("mvex", vc2_trex(4, 1, 100)),
    ) +
    box("mdat", payload) +
    moof(1, traf_box(p.to_int64()))
  (file, p.to_int64())
}

///|
/// 只在某一次读取（at == short_at）少给字节的读取器（mp4frag4：章节样本读取不足 → 标题 None、起点照报）；
/// 其余读取照给；记录每次 [at, len)
struct ChBudgetReader {
  data : Bytes
  spans : Array[(Int64, Int64)]
  short_at : Int64
  short_len : Int32
}

///|
impl @moodiainfo.Reader for ChBudgetReader with fn length(self : ChBudgetReader) -> Int64 raise @moodiainfo.ReaderError {
  self.data.length().to_int64()
}

///|
impl @moodiainfo.Reader for ChBudgetReader with fn read(
  self : ChBudgetReader,
  at~ : Int64,
  len~ : Int32,
) -> Bytes raise @moodiainfo.ReaderError {
  self.spans.push((at, len.to_int64()))
  if at < 0L || at >= self.data.length().to_int64() {
    b""
  } else {
    let want = if at == self.short_at && len > self.short_len {
      self.short_len
    } else {
      len
    }
    let end = if at + want.to_int64() > self.data.length().to_int64() {
      self.data.length().to_int64()
    } else {
      at + want.to_int64()
    }
    self.data[at.to_int():end.to_int()].to_owned()
  }
}

///|
async test "mp4frag4 章节保护用已证首段（公开 probe）：分片轨首段 [p,p+800) 已证、后段声明 3 行只装 2 行（尺寸不可证）→ 旧实现 clear 掉已证范围、伪造标题 Intro（[p+695,p+702)，头窗外、可解）被读；新：范围保留 → 不读、起点照报、分片轨时长缺证 None / 帧率 100 / 码率 None；同文件章 2 [p+850,p+858) 在范围外 → 照读；独立对照（首段缩到 [p,p+600)，与两章都不相交）→ Intro 照读；Reader 每次读取整段不碰伪造区；旁轨逐项同" {
  let s_intro = ch_sample("Intro")
  let s_b = ch_sample("Part 2")
  // 载荷 1000 字节：章 1 样本 [695,702)、章 2 样本 [850,858)
  let payload = zeros(695) +
    s_intro +
    zeros(850 - 695 - s_intro.length()) +
    s_b +
    zeros(1000 - 858)
  let mk = fn(pa : Int32) -> Bytes {
    ch_stbl(
      [(1, 1000), (1, 1000)],
      [s_intro.length(), s_b.length()],
      fn(p) { [p + 695, p + 850] },
      [(1, 1, 1), (2, 1, 1)],
      pa,
    )
  }
  // 分片轨 4：tfhd 显式 base=p、首段 (10,20)/(400,400) → [p,p+800)；后段 bit8 尺寸声明 3 行只装 2 行 → 尺寸不可证
  let t_bad = box("trun", be32(0x200) + be32(3) + be32(200) + be32(200))
  let (file_bad, p) = ch_frag_custom_file(mk, payload, fn(p) {
    box(
      "traf",
      fg_tfhd(4, 0x1, base=p) + fg_trun(0x301, 0, [10, 20], [400, 400]) + t_bad,
    )
  })
  let vr = ch_span_reader(file_bad)
  let r_bad = @moodiainfo.probe(vr)
  assert_eq(ch_titles(r_bad), [None, Some("Part 2")])
  assert_eq(ch_starts(r_bad), [(0L, 1000L), (1000L, 1000L)])
  assert_eq(ch_ends(r_bad), [Some(1000L), None])
  // 伪造区 [p+695, p+702) 在头窗（512）外；Reader 每次读取 [at, at+len) 都不与它相交；章 2 照读
  assert_true(p + 695L > 512L)
  assert_true(ch_spans_avoid(vr.spans, p + 695L, p + 702L))
  assert_eq(ch_spans_avoid(vr.spans, p + 850L, p + 858L), false)
  // 独立对照：首段缩到 [p,p+600)（与两章都不相交；引用轨 1 的样本在 [p+900,p+1900)，章 2 不能放那里）→ Intro 照读
  let (file_ctrl, _) = ch_frag_custom_file(mk, payload, fn(p) {
    box(
      "traf",
      fg_tfhd(4, 0x1, base=p) + fg_trun(0x301, 0, [10, 20], [300, 300]) + t_bad,
    )
  })
  let r_ctrl = probe_bytes(file_ctrl)
  assert_eq(ch_titles(r_ctrl), [Some("Intro"), Some("Part 2")])
  // 旁轨不变：引用轨 1 与分片轨 4 在「伪装」与「对照」两个文件里逐项同；
  // 分片轨：显式 30 + 后段声明 3 只解析 2 → 时长缺证 None、帧率按众数 10 → 100、码率 None
  let (a1, a4, c1, c4) = (
    fg_track(r_bad, 0),
    fg_track(r_bad, 1),
    fg_track(r_ctrl, 0),
    fg_track(r_ctrl, 1),
  )
  assert_eq(
    (a4.duration, a4.frame_rate, a4.bitrate),
    (None, fg_rate(100, 1), None),
  )
  assert_eq(
    (a1.duration, a1.frame_rate, a1.bitrate),
    (c1.duration, c1.frame_rate, c1.bitrate),
  )
  assert_eq(
    (a4.duration, a4.frame_rate, a4.bitrate),
    (c4.duration, c4.frame_rate, c4.bitrate),
  )
}

///|
async test "mp4frag4 章节样本读取不足（公开 probe）：章 1 样本 [p+695,p+702) 那一次读取只给 2 字节（预算不足的等效）→ 标题 None、起点 / 终点照报；章 2 不受影响照读；引用轨与分片轨与正常读取逐项同" {
  let s_intro = ch_sample("Intro")
  let s_b = ch_sample("Part 2")
  let payload = zeros(695) +
    s_intro +
    zeros(850 - 695 - s_intro.length()) +
    s_b +
    zeros(1000 - 858)
  let mk = fn(pa : Int32) -> Bytes {
    ch_stbl(
      [(1, 1000), (1, 1000)],
      [s_intro.length(), s_b.length()],
      fn(p) { [p + 695, p + 850] },
      [(1, 1, 1), (2, 1, 1)],
      pa,
    )
  }
  let traf = fn(p : Int64) -> Bytes {
    box(
      "traf",
      fg_tfhd(4, 0x1, base=p) + fg_trun(0x301, 0, [10, 20], [300, 300]),
    )
  }
  let (file, p) = ch_frag_custom_file(mk, payload, traf)
  let vr = { data: file, spans: [], short_at: p + 695L, short_len: 2, }
  let r = @moodiainfo.probe(vr)
  assert_eq(ch_titles(r), [None, Some("Part 2")])
  assert_eq(ch_starts(r), [(0L, 1000L), (1000L, 1000L)])
  assert_eq(ch_ends(r), [Some(1000L), None])
  // 那一次读取确实发生了、且要的是 7 字节只拿到 2
  assert_eq(vr.spans.contains((p + 695L, 7L)), true)
  let full = probe_bytes(file)
  let (a1, a4, b1, b4) = (
    fg_track(r, 0),
    fg_track(r, 1),
    fg_track(full, 0),
    fg_track(full, 1),
  )
  assert_eq(
    (a1.duration, a1.frame_rate, a1.bitrate),
    (b1.duration, b1.frame_rate, b1.bitrate),
  )
  assert_eq(
    (a4.duration, a4.frame_rate, a4.bitrate),
    (b4.duration, b4.frame_rate, b4.bitrate),
  )
}

///|
/// ch_file 里 moov 的轨部分（引用轨 1 + 章节轨 2），偏移按 payload_at 回填；不含 mvhd / mvex。
/// 引用轨 1 的唯一样本放在载荷末尾之后 [p+900, p+1900)（不与任何章节样本相交，只当旁轨）
fn ch_file_moov_parts(stbl : (Int32) -> Bytes, payload_at : Int32) -> Bytes {
  let v_stbl = box(
    "stbl",
    ch_stsd() +
    st2_stsc() +
    stts_box(0, 0, [(10, 100)]) +
    stsz_box(1) +
    stco_box([payload_at + 900]),
  )
  let v_trak = box(
    "trak",
    ch_tkhd(1, 1) +
    ch_tref([2]) +
    box("mdia", mdhd(1000, 1000) + hdlr("vide") + box("minf", v_stbl)),
  )
  let c_trak = box(
    "trak",
    ch_tkhd(2, 0) +
    box(
      "mdia",
      mdhd(1000, 1000) +
      box("hdlr", zeros(4) + zeros(4) + b"text" + zeros(12) + b"\x00") +
      box("minf", stbl(payload_at)),
    ),
  )
  v_trak + ch_frag_video_trak() + c_trak
}

///|
async test "mp4frag3 章节跨轨保护（公开 probe）：章节 [695,705) 与视频 [700,760) 相交 → 有效标题 Intro 不读、起点照报；恰邻（章节 [760,770) 对视频 [700,760)）→ 照读；分片轨伪装（moof 区间 [700,760) 压着章节）→ 不读；独立对照（分片区间挪到 [800,860)）→ 照读；Reader 每次读取区间都不碰伪造区且伪造区在头窗（512）外；旁轨（引用轨 / 分片轨）时长不变" {
  let s_intro = ch_sample("Intro")
  let s_b = ch_sample("Part 2")
  // 载荷 1000 字节：章 1 样本在 695 起（7 字节 → [695,702)），章 2 样本在 760 起（8 字节 → [760,768)），其余补零
  let payload = zeros(695) +
    s_intro +
    zeros(760 - 695 - s_intro.length()) +
    s_b +
    zeros(1000 - 768)
  // 把两章样本放在伪造区（695 起）与之后（760 起）；章 1 [695,702)、章 2 [760,767)
  let mk = fn(pa : Int32) -> Bytes {
    ch_stbl(
      [(1, 1000), (1, 1000)],
      [s_intro.length(), s_b.length()],
      fn(p) { [p + 695, p + 760] },
      [(1, 1, 1), (2, 1, 1)],
      pa,
    )
  }
  // 普通索引视频轨 [700,760)（stco 700、stsz 统一 60）
  let v60 = fn(pa : Int32) -> Bytes { stco_box([pa + 700]) }
  let file_idx = ch_file(
    mk,
    payload,
    v_stco=v60,
    v_stsz=st2_stsz_raw(0, 60, 1, b""),
  )
  let r_idx = probe_bytes(file_idx)
  // 章 1 与视频 [700,760) 相交 → 标题 None、起点照报；章 2 [760,767) 恰邻（视频终点 760 == 章起点）→ 照读
  assert_eq(ch_titles(r_idx), [None, Some("Part 2")])
  assert_eq(ch_starts(r_idx), [(0L, 1000L), (1000L, 1000L)])
  assert_eq(ch_ends(r_idx), [Some(1000L), None])
  // 对照：视频区间挪到 [800,860)（与两章都不相交）→ 两章都照读
  let file_far = ch_file(
    mk,
    payload,
    v_stco=fn(pa : Int32) { stco_box([pa + 800]) },
    v_stsz=st2_stsz_raw(0, 60, 1, b""),
  )
  assert_eq(ch_titles(probe_bytes(file_far)), [Some("Intro"), Some("Part 2")])
  // 分片伪装：轨 4 的分片区间 [p+700, p+760) 压着章 1 → 不读；独立对照：分片区间挪到 [p+800, p+860) → 照读
  let (file_frag, p) = ch_frag_disguise_file(mk, payload, frag_off=700)
  let vr = ch_span_reader(file_frag)
  let r_frag = @moodiainfo.probe(vr)
  assert_eq(ch_titles(r_frag), [None, Some("Part 2")])
  assert_eq(ch_starts(r_frag), [(0L, 1000L), (1000L, 1000L)])
  // p 是 mdat 载荷起点（由构造器给出；moof 在 mdat 之后，不能从文件尾倒推）
  // 伪造区 [p+695, p+702) 在头窗（512）外；Reader 每次读取 [at, at+len) 都不与它相交；章 2 的 [p+760, p+768) 被读过
  assert_true(p + 695L > 512L)
  assert_true(ch_spans_avoid(vr.spans, p + 695L, p + 702L))
  assert_eq(ch_spans_avoid(vr.spans, p + 760L, p + 767L), false)
  // 旁轨不变：引用轨 1 与分片轨 4 的时长 / 帧率在「伪装」与「对照」两个文件里逐项同
  let (file_ctrl, _) = ch_frag_disguise_file(mk, payload, frag_off=800)
  let r_ctrl = probe_bytes(file_ctrl)
  assert_eq(ch_titles(r_ctrl), [Some("Intro"), Some("Part 2")])
  let (f1, f2, c1, c2) = (
    fg_track(r_frag, 0),
    fg_track(r_frag, 1),
    fg_track(r_ctrl, 0),
    fg_track(r_ctrl, 1),
  )
  assert_eq(
    (f1.duration, f1.frame_rate, f1.bitrate),
    (c1.duration, c1.frame_rate, c1.bitrate),
  )
  assert_eq(
    (f2.duration, f2.frame_rate, f2.bitrate),
    (c2.duration, c2.frame_rate, c2.bitrate),
  )
}

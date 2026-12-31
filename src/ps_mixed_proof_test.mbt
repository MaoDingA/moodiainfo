///|
// ps_mixed_proof_test.mbt — 黑盒（公开 probe）：MPG 混合封装验证的漏证补测（只补证据、不修产品）。
// 判据：①三张 PSM（冲突表 0x1B→E0 / 只列 C00 / 0x81→BD）用独立算法（运行时生成 256 项表、表驱动 MSB-first、初值 0xFFFFFFFF、
// 无终异或——与产品逐位实现是两条路）从节体算出完整字面量含 CRC，锁成固定常量；核独立构造 == 字面量、pmv_psm 生成 == 字面量、尾 4 字节 == 再算的 CRC；
// 坏 CRC 对照只证产品不套用。②同输入逐项查轨数 / ID / 编码 / 宽高 / 注记（公开 PS 报告无包数字段，一律注明；ps_video / ps_audio 的 "pes N" 是证据计数）；
// mv5/mv6 补真正单个 E0 PES 无映射基线、只改晚到 PSM 为相容声明 + 同号 PES；mv7 去表 / 有表对照。③mv8 六件按字段断言并记实际请求与中途 Io；
// mv9 用原 2127 字节件、上限 20：锁 32 起 20 字节 = 整张 PSM 已齐（版本 0）、52 起 20 字节 = MPEG-1 形 pack 头、64 起 = 视频包预读不足 → 零轨 + truncated，
// 纠正此前「PSM 凑不齐」的误判。复用同包 MPEG-1/2 形混合回归（pmv_psm / pmv_m2v_first / pmv_facts / pmv_e0 / pmv_mixed / pmv_tail_base / pmv_mixed_big / pmv_reqs）、
// ps_test（pst_hex / pst_pack / pst_sys / pst_sys_entries_a / pst_pes / pst_reader / pst_tag）、ps_mpg_test（pmg_pack1 / pmg_pes1）、ps_video_test（psv_pes_e0）、
// ts_slot_epoch_test（TseShortReader / TseIoReader）。

///|
/// 独立 CRC-32/MPEG-2：运行时从多项式生成 256 项表（表驱动，MSB-first；初值全 1、无终异或）
fn pp_crc32(data : Bytes) -> Int64 {
  let table : Array[Int64] = []
  for i in 0..<256 {
    let mut c = i.to_int64() << 24
    for _ in 0..<8 {
      c = if (c & 0x80000000L) != 0L {
        ((c << 1) & 0xFFFFFFFFL) ^ 0x04C11DB7L
      } else {
        (c << 1) & 0xFFFFFFFFL
      }
    }
    table.push(c)
  }
  let mut c = 0xFFFFFFFFL
  for b in data {
    let idx = ((c >> 24) & 0xFFL) ^ b.to_int().to_int64()
    c = ((c << 8) & 0xFFFFFFFFL) ^ table[idx.to_int()]
  }
  c
}

///|
fn pp_hex(b : Bytes) -> String {
  let digits = "0123456789abcdef".to_array()
  let mut out = ""
  for x in b {
    out = out +
      digits[(x.to_int() >> 4) & 0xF].to_string() +
      digits[x.to_int() & 0xF].to_string()
  }
  out
}

///|
/// 大端 u32
fn pp_u32(b : Bytes, at : Int32) -> Int64 {
  (b[at].to_int().to_int64() << 24) |
  (b[at + 1].to_int().to_int64() << 16) |
  (b[at + 2].to_int().to_int64() << 8) |
  b[at + 3].to_int().to_int64()
}

///|
/// 独立构造一张 PSM（不经 pmv_psm）：PES 包头 00 00 01 BC + PES_packet_length + 标志 0xE0|version + 0xFF + info_length 0 + es_map_length + 条目 + CRC（独立算法）
fn pp_psm(version : Int32, entries : Array[(Int32, Int32)]) -> Bytes {
  let es_len = 4 * entries.length()
  let len = 10 + es_len
  let mut body = pst_hex("000001BC") +
    Bytes::from_array([
      (len >> 8).to_byte(),
      (len & 0xFF).to_byte(),
      (0xE0 | (version & 0x1F)).to_byte(),
      (0xFF).to_byte(),
      (0).to_byte(),
      (0).to_byte(),
      (es_len >> 8).to_byte(),
      (es_len & 0xFF).to_byte(),
    ])
  for e in entries {
    body = body +
      Bytes::from_array([
        e.0.to_byte(),
        e.1.to_byte(),
        (0).to_byte(),
        (0).to_byte(),
      ])
  }
  let c = pp_crc32(body)
  body +
  Bytes::from_array([
    ((c >> 24) & 0xFF).to_byte(),
    ((c >> 16) & 0xFF).to_byte(),
    ((c >> 8) & 0xFF).to_byte(),
    (c & 0xFF).to_byte(),
  ])
}

///|
/// 翻节末字节（坏 CRC 对照）
fn pp_bad_crc(sec : Bytes) -> Bytes {
  let n = sec.length()
  sec[0:n - 1].to_owned() +
  Bytes::from_array([(sec[n - 1].to_int() ^ 1).to_byte()])
}

///|
/// ps_scan 注记（无则空串）
fn pp_scan(r : @moodiainfo.Report) -> String {
  match pst_tag(r, "ps_scan") {
    Some(s) => s
    None => ""
  }
}

///|
/// 固定字面量（独立算法算出后锁死；20h 第一跑打出、本编辑填入）
let pp_lit_1b_e0 : String = "000001bc000ee0ff000000041be00000f4dcbd45"

///|
let pp_lit_03_c0 : String = "000001bc000ee0ff0000000403c00000c137980c"

///|
let pp_lit_81_bd : String = "000001bc000ee0ff0000000481bd000083008e3b"

///|
/// 一件：M2 形 pack + 系统头 + 给定 PSM + M1 形后段 + B9；返回报告字串与 psm 版本标签
async fn pp_psm_case(psm : Bytes) -> String {
  let f = pst_pack("000103", 0) +
    pst_sys(pst_sys_entries_a()) +
    psm +
    pmv_m1_tail() +
    pst_hex("000001B9")
  let r = @moodiainfo.probe(pst_reader(f))
  pmv_facts(r) +
  " | psm_ver=" +
  (match pst_tag(r, "program_stream_map_version") {
    Some(s) => s
    None => "none"
  })
}

///|
async test "mp1）三张 PSM 的固定字面量：独立构造 == 字面量、pmv_psm 生成 == 字面量、尾 4 字节 == 独立再算的 CRC；坏 CRC 对照产品不套用（psm_ver 不出现）、好表套用（psm_ver=0）" {
  let cases : Array[(String, String, Int32, Array[(Int32, Int32)])] = [
    ("1B_E0", pp_lit_1b_e0, 0, [(0x1B, 0xE0)]),
    ("03_C0", pp_lit_03_c0, 0, [(0x03, 0xC0)]),
    ("81_BD", pp_lit_81_bd, 0, [(0x81, 0xBD)]),
  ]
  // 先把三张表的独立字面量全部打出（锁常量前先看全，断言不遮挡）
  for c in cases {
    println("PP LIT " + c.0 + " " + pp_hex(pp_psm(c.2, c.3)))
  }
  for c in cases {
    let indep = pp_psm(c.2, c.3)
    let via_pmv = pmv_psm(version=c.2, entries=c.3)
    println("PP LIT " + c.0 + " " + pp_hex(indep))
    assert_eq(
      pp_hex(indep),
      c.1,
      msg=c.0 + "：独立构造须等于固定字面量",
    )
    assert_eq(
      pp_hex(via_pmv),
      c.1,
      msg=c.0 + "：pmv_psm 生成须逐字等于固定字面量",
    )
    let n = indep.length()
    assert_eq(
      pp_u32(indep, n - 4),
      pp_crc32(indep[0:n - 4].to_owned()),
      msg=c.0 + "：尾 4 字节须等于独立再算的 CRC",
    )
    assert_eq(
      indep.length(),
      20,
      msg=c.0 + "：一张表 20 字节（6 + 14）",
    )
    // 产品对照：好表套用（psm_ver=0）、坏表不套用（psm_ver 不出现）——只证产品行为，不作证明
    let good = pp_psm_case(indep)
    let bad = pp_psm_case(pp_bad_crc(indep))
    println("PP PSM-CASE " + c.0 + " good: " + good)
    println("PP PSM-CASE " + c.0 + " bad:  " + bad)
    assert_true(good.contains("psm_ver=0"), msg="好表套用；实得 " + good)
    assert_true(
      bad.contains("psm_ver=none"),
      msg="坏 CRC 对照不套用；实得 " + bad,
    )
    assert_true(
      bad.contains("bad_crc 1"),
      msg="坏 CRC 诊断保留；实得 " + bad,
    )
  }
}

///|
/// 逐轨字串：轨数 + 每轨 "id:kind/codec WxH|sr/ch" + 注记；包数：公开 PS 报告无此字段，注明
fn pp_tracks(r : @moodiainfo.Report) -> String {
  let mut out = "tracks " + r.tracks.length().to_string()
  for t in r.tracks {
    match t {
      @moodiainfo.Track::Video(v) =>
        out = out +
          " | " +
          v.id.to_string() +
          ":v/" +
          (match v.codec {
            Some(c) => c
            None => "none"
          }) +
          " " +
          v.width.to_string() +
          "x" +
          v.height.to_string()
      @moodiainfo.Track::Audio(a) =>
        out = out +
          " | " +
          a.id.to_string() +
          ":a/" +
          (match a.codec {
            Some(c) => c
            None => "none"
          }) +
          " " +
          (match a.sample_rate {
            Some(x) => x.to_string()
            None => "none"
          }) +
          "/" +
          (match a.channels {
            Some(x) => x.to_string()
            None => "none"
          })
      _ => out = out + " | other"
    }
  }
  out + " | 包数：公开 PS 报告无此字段"
}

///|
/// 勘误（2026-12-30 复核定）：原第一条断言锁当时实得「h264/0」与同测试后文「不得只凭声明报 h264」自相矛盾；
/// 按正式口径改为：两输入各单 E0、负载确证 MPEG-2 → mpeg2video 320x240、来源实证（stream_id 0xE0, sequence_extension identifier 1）、不得报 h264。
/// 两段输入字节一字不改；轨数断言保留。
async test "mp2）mv1 / mv3 冲突表（0x1B→E0、负载是 MPEG-2 序列头）：逐项记轨数 / ID / 编码 / 宽高 / 注记；勘误：确证 MPEG-2 不得报 h264、尺寸按实证" {
  let r1 = @moodiainfo.probe(pst_reader(pmv_mixed()))
  let r3 = @moodiainfo.probe(
    pst_reader(
      pst_pack("000103", 0) +
      pst_sys(pst_sys_entries_a()) +
      pmv_psm(version=0, entries=[(0x1B, 0xE0)]) +
      psv_pes_e0(pmv_m2v_first(), pts_dts=true) +
      psv_pes_e0(pst_hex("0000010000FF1234")) +
      pst_hex("000001B9"),
    ),
  )
  println("PP MP2 mv1 " + pp_tracks(r1) + " | " + pmv_facts(r1))
  println("PP MP2 mv3 " + pp_tracks(r3) + " | " + pmv_facts(r3))
  assert_eq(r1.tracks.length(), 1, msg="mv1 一轨（0xE0）")
  assert_eq(
    pmv_e0(r1),
    "mpeg2video/320",
    msg="mv1（冲突表 + 确证 MPEG-2）：实证优先 320x240；实得 " +
      pp_tracks(r1),
  )
  // 补锁：高度直接断言 240；fx_track 同锁轨数 / 编码 / 宽高 / 来源
  let mut h1 = 0
  for t in r1.tracks {
    match t {
      @moodiainfo.Track::Video(v) =>
        if v.id == 0xE0 {
          h1 = v.height
          assert_eq(
            v.language,
            None,
            msg="mv1 冲突声明下语言留空（none）",
          )
        }
      _ => ()
    }
  }
  assert_eq(h1, 240, msg="mv1 高度 240；实得 " + h1.to_string())
  assert_eq(
    fx_track(r1, 0xE0),
    "1/mpeg2video 320x240 cid=stream_id 0xE0, sequence_extension identifier 1",
    msg="mv1 轨数 / 编码 / 宽高 / 来源；实得 " + fx_track(r1, 0xE0),
  )
  assert_true(
    !pmv_facts(r1).contains("h264"),
    msg="mv1 不得报 h264；实得 " + pmv_facts(r1),
  )
  assert_eq(r3.tracks.length(), 1)
  assert_eq(
    pmv_e0(r3),
    "mpeg2video/320",
    msg="mv3（冲突表 + 确证 MPEG-2 + 后续 PES）：实证优先；实得 " +
      pp_tracks(r3),
  )
  let mut h3 = 0
  for t in r3.tracks {
    match t {
      @moodiainfo.Track::Video(v) =>
        if v.id == 0xE0 {
          h3 = v.height
          assert_eq(
            v.language,
            None,
            msg="mv3 冲突声明下语言留空（none）",
          )
        }
      _ => ()
    }
  }
  assert_eq(h3, 240, msg="mv3 高度 240；实得 " + h3.to_string())
  assert_eq(
    fx_track(r3, 0xE0),
    "1/mpeg2video 320x240 cid=stream_id 0xE0, sequence_extension identifier 1",
    msg="mv3 轨数 / 编码 / 宽高 / 来源；实得 " + fx_track(r3, 0xE0),
  )
  assert_true(
    !pmv_facts(r3).contains("h264"),
    msg="mv3 不得报 h264；实得 " + pmv_facts(r3),
  )
}

///|
async test "mp3a）真正单个 E0 PES 的无映射基线（一包，替代原 mv2 两包）：M1 形 pack + 一条 PES（序列头 + 扩展）→ mpeg2video/320" {
  let single = pmg_pack1() +
    pmg_pes1("E0", pmv_m2v_first(), ts=3) +
    pst_hex("000001B9")
  let rs = @moodiainfo.probe(pst_reader(single))
  println("PP MP3a single-pes " + pp_tracks(rs) + " | " + pmv_facts(rs))
  assert_eq(
    pmv_e0(rs),
    "mpeg2video/320",
    msg="单个 E0 PES 无映射基线；实得 " + pp_tracks(rs),
  )
  assert_eq(rs.tracks.length(), 1)
}

///|
async test "mp3b）mv6 原件：已证 MPEG-2 轨 → M2 形 pack + 晚到 PSM 0x1B→E0、无 E0 PES → 保留「已证轨被抹」的红（不倒填）" {
  let mv6 = pmg_pack1() +
    pmg_pes1("E0", pmv_m2v_first(), ts=3) +
    pst_pack("000103", 0) +
    pmv_psm(version=0, entries=[(0x1B, 0xE0)]) +
    pst_hex("000001B9")
  let r6 = @moodiainfo.probe(pst_reader(mv6))
  println("PP MP3b mv6-late-1B " + pp_tracks(r6) + " | " + pmv_facts(r6))
  assert_eq(
    pmv_e0(r6),
    "mpeg2video/320",
    msg="晚到映射不得把已证 MPEG-2 轨抹成零；实得 " +
      pp_tracks(r6),
  )
}

///|
async test "mp3c）只改变晚到的 PSM 为声明相容（0x02→E0）+ 其后同号 E0 PES → 原则：已证轨不得被相容声明抹掉（如实记）" {
  let mv6b = pmg_pack1() +
    pmg_pes1("E0", pmv_m2v_first(), ts=3) +
    pst_pack("000103", 0) +
    pmv_psm(version=0, entries=[(0x02, 0xE0)]) +
    psv_pes_e0(pmv_m2v_first(), pts_dts=true) +
    pst_hex("000001B9")
  let r6b = @moodiainfo.probe(pst_reader(mv6b))
  println("PP MP3c mv6-late-02+pes " + pp_tracks(r6b) + " | " + pmv_facts(r6b))
  assert_eq(
    pmv_e0(r6b),
    "mpeg2video/320",
    msg="声明相容（0x02→E0）且其后有同号 E0 PES：已证轨不得被抹；实得 " +
      pp_tracks(r6b),
  )
  assert_eq(r6b.tracks.length(), 1)
}

///|
async test "mp4）mv7：有表（0x81→BD）→ 既有口径 other_type 1、零轨；去表对照 → AC-3 帧链证出 48000/2（负载是真 AC-3；单凭 0x81 不认 AC3 是产品口径，两者如实记、不设红）" {
  let bd_pes = pst_hex("80020001") + psa_frame() + psa_frame()
  let with_table = pst_pack("000103", 0) +
    pst_sys(pst_sys_entries_a()) +
    pmv_psm(version=0, entries=[(0x81, 0xBD)]) +
    pmg_pack1() +
    pmg_pes1("BD", bd_pes, ts=2) +
    pst_hex("000001B9")
  let no_table = pst_pack("000103", 0) +
    pst_sys(pst_sys_entries_a()) +
    pmg_pack1() +
    pmg_pes1("BD", bd_pes, ts=2) +
    pst_hex("000001B9")
  let rt = @moodiainfo.probe(pst_reader(with_table))
  let rn = @moodiainfo.probe(pst_reader(no_table))
  println("PP MP4 with-table " + pp_tracks(rt) + " | " + pmv_facts(rt))
  println("PP MP4 no-table   " + pp_tracks(rn) + " | " + pmv_facts(rn))
  assert_eq(
    rt.tracks.length(),
    0,
    msg="有表 0x81→BD：既有口径不出轨；实得 " + pp_tracks(rt),
  )
  assert_eq(pst_tag(rt, "ps_scan"), Some("other_type 1"))
  assert_eq(pst_tag(rt, "program_stream_map_version"), Some("0"))
  assert_eq(
    rn.tracks.length(),
    1,
    msg="去表对照：帧链出轨；实得 " + pp_tracks(rn),
  )
  assert_eq(rn.tracks.length(), 1)
  let mut sr = ""
  for t in rn.tracks {
    match t {
      @moodiainfo.Track::Audio(a) =>
        sr = (match a.sample_rate {
            Some(x) => x.to_string()
            None => "none"
          }) +
          "/" +
          (match a.channels {
            Some(x) => x.to_string()
            None => "none"
          })
      _ => ()
    }
  }
  assert_eq(
    sr,
    "48000/2",
    msg="去表对照：负载由帧链证明是 AC-3 48k/2",
  )
}

///|
async test "mp5）mv8 六件按字段断言 + 实际请求：eof（2 轨）/ +12 / +13 / +14（0 轨 truncated）/ +12+B9（2 轨）/ B9 后拖尾（2 轨）；中途 Io（非零偏移）原文、轨与读量" {
  let base = pmv_tail_base()
  let hdr = pmg_pack1()
  assert_eq(hdr.length(), 12)
  let cases : Array[(String, Bytes)] = [
    ("eof", base),
    ("tail12", base + hdr),
    ("tail13", base + hdr + b"\x00"),
    ("tail14", base + hdr + b"\x00\x00"),
    ("tail16", base + hdr + pst_hex("000001B9")),
    ("after-b9", base + pst_hex("000001B9") + hdr),
  ]
  let want : Array[Int32] = [2, 0, 0, 0, 2, 2]
  for i in 0..<cases.length() {
    let rd = pst_reader(cases[i].1)
    let r = @moodiainfo.probe(rd)
    let mut reqs = ""
    for e in rd.reqs {
      reqs = reqs + " " + e.0.to_string() + ":" + e.1.to_string()
    }
    println(
      "PP MP5 " +
      cases[i].0 +
      " bytes=" +
      cases[i].1.length().to_string() +
      " " +
      pp_tracks(r) +
      " | " +
      pmv_facts(r) +
      " | reqs=" +
      reqs +
      " reads=" +
      rd.calls.to_string(),
    )
    assert_eq(
      r.tracks.length(),
      want[i],
      msg=cases[i].0 + " 轨数；实得 " + pp_tracks(r),
    )
    if cases[i].0 == "tail12" ||
      cases[i].0 == "tail13" ||
      cases[i].0 == "tail14" {
      assert_true(
        pp_scan(r).contains("truncated"),
        msg=cases[i].0 + " 走包不完整注记；实得 " + pp_scan(r),
      )
    }
    if cases[i].0 == "eof" || cases[i].0 == "tail16" || cases[i].0 == "after-b9" {
      assert_eq(
        pmv_e0(r),
        "mpeg2video/320",
        msg=cases[i].0 + " 已证视频保留",
      )
    }
  }
  // 中途 Io：先用完整读记录拿第一个非零偏移，再从那里失败
  let full : TseShortReader = { data: base, cap: 1000000, calls: 0, log: [], }
  let rf = @moodiainfo.probe(full)
  println("PP MP5 full " + pp_tracks(rf) + " | reqs=" + pmv_reqs(full))
  let mut idx = -1
  for i, e in full.log {
    if idx < 0 && e.0 > 0L {
      idx = i
    }
  }
  assert_true(
    idx >= 0,
    msg="完整读须有非零偏移请求；实得 " + pmv_reqs(full),
  )
  let mid_from = full.log[idx].0
  let rd0 : TseIoReader = { data: base, fail_from: 0L, calls: 0, }
  try {
    ignore(@moodiainfo.probe(rd0))
    fail("expected Io")
  } catch {
    @moodiainfo.ReaderError::Io(source~) =>
      assert_eq(source, "ts_slot_epoch fixture: window io error")
    _ => fail("expected Io")
  }
  assert_eq(rd0.calls, 1, msg="偏移 0 只证嗅探")
  let rd : TseIoReader = { data: base, fail_from: mid_from, calls: 0, }
  try {
    ignore(@moodiainfo.probe(rd))
    fail("expected Io")
  } catch {
    @moodiainfo.ReaderError::Io(source~) =>
      assert_eq(source, "ts_slot_epoch fixture: window io error")
    _ => fail("expected Io")
  }
  assert_eq(
    rd.calls.to_int64(),
    idx.to_int64() + 1L,
    msg="前几读成功、中途读原样抛",
  )
  println(
    "PP MP5 io mid_from=" +
    mid_from.to_string() +
    " idx=" +
    idx.to_string() +
    " calls=" +
    rd.calls.to_string(),
  )
}

///|
async test "mp6）mv9 纠正：原 2127 字节件、上限 20 → 读记录 0:16:16 0:512:20 14:2113:20 32:2095:20 52:2075:20 64:2063:20；32 起 20 字节恰好是整张 PSM（与固定字面量逐字同、版本 0、映射已齐）、52 起 20 字节盖住 MPEG-1 形 pack 头、64 起视频包只拿到 20 字节（预读不足）→ 零轨 + truncated，不是「PSM 凑不齐」" {
  let f = pmv_mixed_big()
  assert_eq(f.length(), 2127)
  // 文件布局：M2 pack 14 字节（0..14）、系统头（14..32）、PSM 20 字节（32..52）、M1 pack 头 12 字节（52..64）、视频包 64 起
  assert_eq(
    pp_hex(f[32:52].to_owned()),
    pp_lit_1b_e0,
    msg="32..52 须与固定字面量逐字同（整张 PSM）",
  )
  assert_eq(f[52].to_int(), 0)
  assert_eq(f[53].to_int(), 0)
  assert_eq(f[54].to_int(), 1)
  assert_eq(f[55].to_int(), 0xBA, msg="52 起 pack 起始码 00 00 01 BA")
  assert_eq(
    f[56].to_int(),
    0x21,
    msg="MPEG-1 形：SCR 首字节高半 0010 + marker 1（12 字节头，无 stuffing）",
  )
  let rs : TseShortReader = { data: f, cap: 20, calls: 0, log: [], }
  let r = @moodiainfo.probe(rs)
  println(
    "PP MP6 lock " +
    pp_tracks(r) +
    " | " +
    pmv_facts(r) +
    " | reqs=" +
    pmv_reqs(rs),
  )
  assert_eq(rs.log[0], (0L, 16, 16))
  assert_eq(rs.log[1], (0L, 512, 20), msg="首窗请求 512 实收 20")
  assert_eq(rs.log[2], (14L, 2113, 20), msg="系统头窗")
  assert_eq(
    rs.log[3],
    (32L, 2095, 20),
    msg="32 起 20 字节 = 整张 PSM（32..52）",
  )
  assert_eq(
    rs.log[4],
    (52L, 2075, 20),
    msg="52 起 20 字节盖住 pack 头（52..64）",
  )
  assert_eq(
    rs.log[5],
    (64L, 2063, 20),
    msg="64 起 = 视频包，只拿到 20 字节",
  )
  assert_eq(
    pst_tag(r, "program_stream_map_version"),
    Some("0"),
    msg="PSM 已齐：版本 0 已套用",
  )
  assert_eq(
    r.tracks.length(),
    0,
    msg="视频包预读不足：零轨；实得 " + pp_tracks(r),
  )
  assert_true(pp_scan(r).contains("truncated"), msg="实得 " + pp_scan(r))
}

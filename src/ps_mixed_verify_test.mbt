///|
// MPEG-2 形与 MPEG-1 形混合封装的验证 — 黑盒（公开 probe，只补实测、不修产品）。
// 主例（人为冲突，不断标准）：前段 MPEG-2 形 pack + 有效当前 PSM 把 0xE0 声明为 H.264（stream_type 0x1B）、前段不放 0xE0 PES；
// 后段 MPEG-1 形 pack、同一 0xE0 的有效 MPEG-2 视频头序列 + 足够 PES、B9。查产品是否仅凭前段映射把 0xE0 报成 h264（仅声明、无实证）。
// 对照：去旧映射 / 后段单独 / 同一 MPEG-2 形包头下负载冲突 / 前段有已证轨 / 反向 MPEG-1→MPEG-2 晚到映射 / 0xBD 私有 AC-3 /
// 已知良好 PSM 字面量（pst_psm_a）。各样例标明：人为冲突还是一致；报告里的轨 ID / 编码 / 尺寸 / 音参 / 包数 / 注记逐项记。
// 对疑似误报设明确断言并保红（不把实得倒填）：同一 stream_id 带有产品自己能证的 MPEG-2 序列头时，编码不得只凭声明报 h264；
// 已证的 MPEG-2 轨不得被后到的仅声明映射抹掉。
// 末尾形态（按 19:1x 判据）：残尾直接接在「未带 B9、最后一个 PES 完整」的基线上：12 字节 MPEG-1 形 pack 头 / 13 = 12 + 00 /
// 14 = 12 + 00 00 / 16 = 12 + B9；B9 之后再拖尾巴的件只作结束码后对照；完整 PES 恰到 EOF 另列。核结构走到的位置、注记、
// 已证视频与回退音频是否保留。短读：用请求记录证明实收 < 请求且已进入 PS 解析，锁住未收到的字节不会出轨；与完整同负载对照、核实际长度；
// Io 分偏移 0（只证嗅探）与真正走包中途。
// 复用 ps_test（pst_hex / pst_pack / pst_sys / pst_sys_entries_a / pst_psm_a / pst_reader / pst_tag）、ps_video_test（psv_seq_hdr /
// psv_seq_ext / psv_pes_e0）、ps_mpg_test（pmg_pack1 / pmg_pes1）、ps_audio_test（psa_frame）、ts_epoch_test（te_section）、
// ts_slot_epoch_test（TseShortReader / TseIoReader）。

///|
/// PSM（PES 包 00 00 01 BC + PES_packet_length + 映射体 + CRC32）：映射体 = 标志字节（current_next 1 / 单扩展 0 / reserved 1 / version）
/// + 0xFF（reserved 7 个 1 + marker）+ program_stream_info_length 0 + element_stream_map_length + 条目（stream_type、stream_id、ES_info_length 0）
fn pmv_psm(version~ : Int32, entries~ : Array[(Int32, Int32)]) -> Bytes {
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
  te_section(body)
}

///|
/// MPEG-2 视频负载：序列头 320×240 + 扩展
fn pmv_m2v_first() -> Bytes {
  psv_seq_hdr(320, 240) + psv_seq_ext()
}

///|
/// 文本：每条轨 "id:kind/codec WxH 或 sr/ch cid=…"，+ ps_scan / PSM 版本 / ps_video / ps_audio 注记
fn pmv_facts(r : @moodiainfo.Report) -> String {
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
          v.height.to_string() +
          " cid=" +
          (match v.codec_id {
            Some(c) => c
            None => "none"
          })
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
          }) +
          " cid=" +
          (match a.codec_id {
            Some(c) => c
            None => "none"
          })
      _ => out = out + " | other"
    }
  }
  out +
  " ps_scan=" +
  (match pst_tag(r, "ps_scan") {
    Some(s) => s
    None => "-"
  }) +
  " psm=" +
  (match pst_tag(r, "program_stream_map_version") {
    Some(s) => s
    None => "none"
  }) +
  " ps_video=" +
  (match pst_tag(r, "ps_video") {
    Some(s) => s
    None => "none"
  }) +
  " ps_audio=" +
  (match pst_tag(r, "ps_audio") {
    Some(s) => s
    None => "none"
  })
}

///|
/// 0xE0 视频轨的 "codec/宽"（无轨 "absent"）
fn pmv_e0(r : @moodiainfo.Report) -> String {
  for t in r.tracks {
    match t {
      @moodiainfo.Track::Video(v) =>
        if v.id == 0xE0 {
          return (match v.codec {
              Some(c) => c
              None => "none"
            }) +
            "/" +
            v.width.to_string()
        }
      _ => ()
    }
  }
  "absent"
}

///|
/// 请求字串："at:len:got …"
fn pmv_reqs(rd : TseShortReader) -> String {
  let mut out = ""
  for e in rd.log {
    out = out +
      " " +
      e.0.to_string() +
      ":" +
      e.1.to_string() +
      ":" +
      e.2.to_string()
  }
  out
}

///|
/// 后段：MPEG-1 形 pack + 0xE0 两条 MPEG-1 形 PES（序列头 + 扩展 / 续包）
fn pmv_m1_tail() -> Bytes {
  pmg_pack1() +
  pmg_pes1("E0", pmv_m2v_first(), ts=3) +
  pmg_pes1("E0", pst_hex("0000010000FF1234"), ts=0)
}

///|
/// 主例件：MPEG-2 形 pack + 系统头 + PSM 声明 0xE0→H.264（前段无 0xE0 PES）+ MPEG-1 形后段 + B9
fn pmv_mixed() -> Bytes {
  pst_pack("000103", 0) +
  pst_sys(pst_sys_entries_a()) +
  pmv_psm(version=0, entries=[(0x1B, 0xE0)]) +
  pmv_m1_tail() +
  pst_hex("000001B9")
}

///|
async test "mv1）主例（人为冲突）：MPEG-2 形 pack + 当前 PSM 声明 0xE0→H.264、前段无 0xE0 PES；后段 MPEG-1 形 pack + 同 0xE0 的 MPEG-2 序列头 + PES + B9 → 不得仅凭前段映射报 h264（保红）" {
  let f = pmv_mixed()
  let r = @moodiainfo.probe(pst_reader(f))
  println("ET MV1 mixed bytes=" + f.length().to_string() + " " + pmv_facts(r))
  assert_eq(r.container, @moodiainfo.Container::MpegPs)
  assert_true(
    !pmv_e0(r).has_prefix("h264"),
    msg="同一 0xE0 带有产品自己能证的 MPEG-2 序列头时，编码不得只凭前段声明报 h264（实得 " +
      pmv_e0(r) +
      "）",
  )
}

///|
async test "mv2）对照·去旧映射 / 后段单独：无 PSM 的混合文件、以及后段单独 → MPEG-2 序列头实证 320x240 mpeg2video" {
  let a = pst_pack("000103", 0) +
    pst_sys(pst_sys_entries_a()) +
    pmv_m1_tail() +
    pst_hex("000001B9")
  let ra = @moodiainfo.probe(pst_reader(a))
  println("ET MV2 no-psm " + pmv_facts(ra))
  assert_eq(pmv_e0(ra), "mpeg2video/320")
  let b = pmv_m1_tail() + pst_hex("000001B9")
  let rb = @moodiainfo.probe(pst_reader(b))
  println("ET MV2 m1-alone " + pmv_facts(rb))
  assert_eq(pmv_e0(rb), "mpeg2video/320")
}

///|
async test "mv3）对照·同一 MPEG-2 形包头下负载冲突：MPEG-2 形 pack + PSM 声明 0xE0→H.264 + MPEG-2 形 0xE0 PES（负载是 MPEG-2 序列头）+ B9 → 不得只凭声明报 h264（保红）" {
  let f = pst_pack("000103", 0) +
    pst_sys(pst_sys_entries_a()) +
    pmv_psm(version=0, entries=[(0x1B, 0xE0)]) +
    psv_pes_e0(pmv_m2v_first(), pts_dts=true) +
    psv_pes_e0(pst_hex("0000010000FF1234")) +
    pst_hex("000001B9")
  let r = @moodiainfo.probe(pst_reader(f))
  println("ET MV3 m2-conflict " + pmv_facts(r))
  assert_true(
    !pmv_e0(r).has_prefix("h264"),
    msg="声明 H.264 而负载是 MPEG-2 序列头：不得把声明当实证报 h264（实得 " +
      pmv_e0(r) +
      "）",
  )
}

///|
/// 勘误（2026-12-30 复核定）：原断言「尺寸留空（仅声明）」只对纯声明成立；本例负载带完整 MPEG-2 序列头 + 扩展，
/// 按正式口径：相容声明（0x02）+ 确证 → 同号单轨 mpeg2video 320x240，保原映射 codec_id（stream_type 0x02）与实际语言
/// （pst_psm_a 无语言描述符 → none）；输入字节一字不改，打印与标签字段（pmv_facts）照旧。
async test "mv4）对照·已知良好 PSM 字面量（pst_psm_a：0x02→0xE0 一致声明）+ MPEG-1 形后段 0xE0 MPEG-2 负载 → 声明与实证一致：mpeg2video，尺寸按实证 320x240（勘误），保原映射与语言" {
  let f = pst_pack("000103", 0) +
    pst_sys(pst_sys_entries_a()) +
    pst_psm_a() +
    pmv_m1_tail() +
    pst_hex("000001B9")
  let r = @moodiainfo.probe(pst_reader(f))
  println("ET MV4 consistent " + pmv_facts(r))
  assert_eq(
    pmv_e0(r),
    "mpeg2video/320",
    msg="一致声明 + 确证：编码按声明、尺寸按实证；实得 " +
      pmv_facts(r),
  )
  assert_eq(r.tracks.length(), 1, msg="同号单轨；实得 " + pmv_facts(r))
  // 补锁：高度直接断言 240；fx_track 同锁轨数 / 编码 / 宽高 / 来源（映射 stream_type 0x02）
  let mut lang = "unset"
  let mut h = 0
  for t in r.tracks {
    match t {
      @moodiainfo.Track::Video(v) =>
        if v.id == 0xE0 {
          lang = match v.language {
            Some(l) => l
            None => "none"
          }
          h = v.height
          assert_eq(
            v.codec_id,
            Some("stream_type 0x02"),
            msg="保原映射 codec_id；实得 " + pmv_facts(r),
          )
        }
      _ => ()
    }
  }
  assert_eq(h, 240, msg="mv4 高度 240；实得 " + h.to_string())
  assert_eq(
    fx_track(r, 0xE0),
    "1/mpeg2video 320x240 cid=stream_type 0x02",
    msg="mv4 轨数 / 编码 / 宽高 / 来源；实得 " + fx_track(r, 0xE0),
  )
  assert_eq(
    lang,
    "none",
    msg="实际语言：pst_psm_a 无语言描述符 → none；实得 " + lang,
  )
}

///|
async test "mv5）前段有已证轨（MPEG-1 形前段：0xE0 MPEG-2 已证 320x240）+ 后段 MPEG-2 形 pack + 晚到 PSM 只声明 0xC0（不映 0xE0，无 0xE0 PES）→ 已证轨不得被无关的晚到声明抹掉（保红）" {
  let f = pmg_pack1() +
    pmg_pes1("E0", pmv_m2v_first(), ts=3) +
    pst_pack("000103", 0) +
    pmv_psm(version=0, entries=[(0x03, 0xC0)]) +
    pst_hex("000001B9")
  let r = @moodiainfo.probe(pst_reader(f))
  println("ET MV5 proven-then-unrelated-psm " + pmv_facts(r))
  assert_eq(
    pmv_e0(r),
    "mpeg2video/320",
    msg="已证的 0xE0 轨不得被不映它的晚到 PSM 抹掉",
  )
}

///|
async test "mv6）反向 MPEG-1→MPEG-2 晚到映射：MPEG-1 形前段 0xE0 MPEG-2 已证；后段 MPEG-2 形 pack + PSM 声明 0xE0→H.264、无 0xE0 PES → 已证轨不得被仅声明的 h264 覆盖（保红）" {
  let f = pmg_pack1() +
    pmg_pes1("E0", pmv_m2v_first(), ts=3) +
    pst_pack("000103", 0) +
    pmv_psm(version=0, entries=[(0x1B, 0xE0)]) +
    pst_hex("000001B9")
  let r = @moodiainfo.probe(pst_reader(f))
  println("ET MV6 late-map-h264 " + pmv_facts(r))
  assert_eq(
    pmv_e0(r),
    "mpeg2video/320",
    msg="已证 MPEG-2 轨不得被晚到的仅声明 h264 覆盖",
  )
}

///|
async test "mv7）0xBD 私有 AC-3（声明 0x81 = 用户私有类型，不断标准）：MPEG-2 形 pack + PSM 声明 0xBD→0x81 + MPEG-1 形 0xBD PES（0x80 子流 + 两帧 AC-3）→ 按既有口径（PS 不套用 TS 私有 81 规则；有 PSM 帧链关闭）不出轨、计 other_type——仅声明、无实证，如实记录，不设红" {
  let f = pst_pack("000103", 0) +
    pst_sys(pst_sys_entries_a()) +
    pmv_psm(version=0, entries=[(0x81, 0xBD)]) +
    pmg_pack1() +
    pmg_pes1("BD", pst_hex("80020001") + psa_frame() + psa_frame(), ts=2) +
    pst_hex("000001B9")
  let r = @moodiainfo.probe(pst_reader(f))
  println("ET MV7 bd-ac3 " + pmv_facts(r))
  assert_eq(
    r.tracks.length(),
    0,
    msg="既有口径：0x81 在 PS 里是用户私有类型，不凭声明出轨",
  )
  assert_eq(pst_tag(r, "ps_scan"), Some("other_type 1"))
}

///|
/// 残尾基线：MPEG-1 形 pack + 系统头 + 0xE0 PES（序列头）+ 0xBD PES（0x80 子流 + 两帧 AC-3）——未带 B9、最后一个 PES 完整
fn pmv_tail_base() -> Bytes {
  pmg_pack1() +
  pst_sys(pst_sys_entries_a()) +
  pmg_pes1("E0", pmv_m2v_first(), ts=3) +
  pmg_pes1("BD", pst_hex("80020001") + psa_frame() + psa_frame(), ts=2)
}

///|
async test "mv8）末尾形态（残尾直接接在未带 B9、最后 PES 完整的基线上）：+12 字节 MPEG-1 形 pack 头 / +13 = 12+00 / +14 = 12+00 00 / +16 = 12+B9；另列完整 PES 恰到 EOF（基线本身）、以及 B9 之后再拖尾巴（结束码后对照）→ 核结构走到的位置（packets / coverage）、注记、已证视频与回退音频是否保留" {
  let base = pmv_tail_base()
  let hdr = pmg_pack1()
  assert_eq(hdr.length(), 12, msg="MPEG-1 形 pack 头 12 字节")
  let cases : Array[(String, Bytes)] = [
    ("eof", base),
    ("tail12", base + hdr),
    ("tail13", base + hdr + b"\x00"),
    ("tail14", base + hdr + b"\x00\x00"),
    ("tail16", base + hdr + pst_hex("000001B9")),
    ("after-b9", base + pst_hex("000001B9") + hdr),
  ]
  // 既有口径（无 PSM 回退 / AC-3 帧链 / 音频时钟）：走包完整（到 B9 或恰在文件边界）才出轨；结束码后还有字节 → 轨照出、音频不给计时；
  // 残尾是一个 pack 头（12 字节）而后面没有包 → 走包不完整（truncated），已证视频 / 回退音频按口径都不出——如实记录，不设红
  let results : Array[String] = []
  for c in cases {
    let r = @moodiainfo.probe(pst_reader(c.1))
    let line = "ET MV8 " +
      c.0 +
      " bytes=" +
      c.1.length().to_string() +
      " " +
      pmv_facts(r)
    println(line)
    results.push(line)
  }
  for line in results {
    if line.has_prefix("ET MV8 eof ") {
      assert_true(
        line.contains("224:v/mpeg2video 320x240"),
        msg="完整 PES 恰到 EOF：已证视频保留\n" + line,
      )
      assert_true(
        line.contains("189:a/ac3 48000/2"),
        msg="完整 PES 恰到 EOF：回退音频保留\n" + line,
      )
    } else if line.has_prefix("ET MV8 after-b9 ") {
      // B9 之后再拖 pack 头：不属于本程序流（end_tail 既有口径）→ 轨照出；注记按实得记录（无 truncated）
      assert_true(
        line.contains("224:v/mpeg2video 320x240"),
        msg="B9 之后的尾巴：轨照出（end_tail 既有口径）\n" + line,
      )
      assert_true(
        line.contains("189:a/ac3 48000/2"),
        msg="B9 之后的尾巴：回退音频轨照出\n" + line,
      )
    } else if line.has_prefix("ET MV8 tail16 ") {
      // 12 字节 pack 头 + B9：头后能读出 14 字节（12 + B9 前两字节）→ MPEG-1 形头被认、随后 B9 → 走包完整 → 轨照出
      assert_true(
        line.contains("224:v/mpeg2video 320x240"),
        msg="12 字节头 + B9：走包完整、已证视频保留\n" + line,
      )
      assert_true(
        line.contains("189:a/ac3 48000/2"),
        msg="12 字节头 + B9：回退音频保留\n" + line,
      )
    } else {
      // tail12 / tail13 / tail14：残尾 pack 头后凑不齐 14 字节读 → 走包不完整（truncated），按口径不出轨
      assert_true(
        line.contains("ps_scan=truncated"),
        msg="残尾 pack 头后无包：走包不完整的既有注记\n" + line,
      )
      assert_true(
        line.contains("tracks 0 "),
        msg="残尾 pack 头后无包：按走包不完整口径不出轨\n" +
          line,
      )
    }
  }
}

///|
/// 大件：主例件在 B9 前垫 2000 字节 0xBE 填充 PES（无头流、按长度跳过）→ 总长 > 1000，让走包读窗超过短读上限
fn pmv_mixed_big() -> Bytes {
  pst_pack("000103", 0) +
  pst_sys(pst_sys_entries_a()) +
  pmv_psm(version=0, entries=[(0x1B, 0xE0)]) +
  pmv_m1_tail() +
  pst_pes("BE", Bytes::make(2000, 0xFF)) +
  pst_hex("000001B9")
}

///|
async test "mv9）短读 / 完整对照 / Io（分开，互不遮挡）：① 真正短读 = 上限 20：请求记录 0:512:20 → 锁实收、进入走包、零轨、truncated（未收到的字节不出轨）；② 完整对照（2127 字节件，填充按长度跳过）：完整读与上限 1000 的请求序列都是 0:16:16、0:512:512、2123:4:4 且输出同（上限 1000 对这件不构成短读，如实记录）；③ Io：偏移 0 只证嗅探（calls 1）；中途 = 结尾码探测窗 2123 → 前两读成功、第三读原样抛（calls 3）" {
  let f = pmv_mixed_big()
  let full : TseShortReader = { data: f, cap: 100000, calls: 0, log: [], }
  let rf = @moodiainfo.probe(full)
  println(
    "ET MV9 full bytes=" +
    f.length().to_string() +
    " reqs=" +
    pmv_reqs(full) +
    " " +
    pmv_facts(rf),
  )
  assert_true(f.length() > 1000, msg="大件须超过短读上限")
  // 按请求记录核短读：返回 (有没有实收<请求, 走包窗读次数（请求 > 16 的读）)
  let short_proof = fn(rd : TseShortReader) -> (Bool, Int32) {
    let mut seen = false
    let mut walk = 0
    for e in rd.log {
      if e.2 < e.1 {
        seen = true
      }
      if e.1 > 16 {
        walk = walk + 1
      }
    }
    (seen, walk)
  }
  // ② 完整对照（未截短）：这件在 B9 前垫的填充 PES 按声明长度跳过、不读载荷，完整读请求 = 0:16:16、0:512:512、2123:4:4；
  //    上限 1000 对它不构成短读（每读实收 = 请求）：锁请求序列与输出都同完整读
  let r1000 : TseShortReader = { data: f, cap: 1000, calls: 0, log: [], }
  let rbig = @moodiainfo.probe(r1000)
  let (big_short, _) = short_proof(r1000)
  println(
    "ET MV9 cap=1000 reqs=" +
    pmv_reqs(r1000) +
    " short=" +
    big_short.to_string() +
    " " +
    pmv_facts(rbig),
  )
  assert_eq(
    pmv_reqs(full),
    " 0:16:16 0:512:512 2123:4:4",
    msg="完整读请求序列（未截短对照）",
  )
  assert_false(
    big_short,
    msg="上限 1000 对这件不构成短读（如实记录）",
  )
  assert_eq(
    pmv_reqs(r1000),
    pmv_reqs(full),
    msg="不短读时请求序列同完整读",
  )
  assert_eq(
    pmv_facts(rbig),
    pmv_facts(rf),
    msg="不短读时与完整读输出同",
  )
  // ① 真正短读：上限 20 → 首窗请求 512 实收 20、走包按 20 字节窗推进（读起点 14 / 32 / 52 / 64 = pack / 系统头 / PSM 的头），
  //    PSM 凑不齐 → truncated、零轨：后面 0xE0 的实证字节没收到就不出轨
  let lock : TseShortReader = { data: f, cap: 20, calls: 0, log: [], }
  let rl = @moodiainfo.probe(lock)
  let (lock_short, lock_walk) = short_proof(lock)
  println(
    "ET MV9 short cap=20 calls=" +
    lock.calls.to_string() +
    " reqs=" +
    pmv_reqs(lock) +
    " short=" +
    lock_short.to_string() +
    " walk=" +
    lock_walk.to_string() +
    " " +
    pmv_facts(rl),
  )
  assert_eq(lock.log[0], (0L, 16, 16), msg="首读嗅探 16 字节")
  assert_eq(
    lock.log[1],
    (0L, 512, 20),
    msg="首窗请求 512 实收 20 = 真正短读",
  )
  assert_true(lock_short, msg="用请求记录证明实收 < 请求")
  assert_true(
    lock_walk >= 2,
    msg="嗅探后已进入 PS 走包（多次窗读）",
  )
  assert_eq(
    rl.tracks.length(),
    0,
    msg="PSM 凑不齐：后面的 0xE0 实证字节没收到，不得出轨",
  )
  assert_eq(pst_tag(rl, "ps_scan"), Some("truncated"))
  // Io 偏移 0：只证嗅探
  let rd0 : TseIoReader = { data: f, fail_from: 0L, calls: 0, }
  try {
    ignore(@moodiainfo.probe(rd0))
    fail("expected Io")
  } catch {
    @moodiainfo.ReaderError::Io(source~) =>
      assert_eq(source, "ts_slot_epoch fixture: window io error")
    _ => fail("expected Io")
  }
  assert_eq(
    rd0.calls,
    1,
    msg="偏移 0 失败 = 嗅探读即抛，只证嗅探",
  )
  // 真正走包中途：从完整读请求记录里取最后一个 > 0 的窗起点，Io 从那里失败 → 前面的读都成功
  let idx = full.log.length() - 1
  let mid_from = full.log[idx].0
  assert_true(
    mid_from > 0L,
    msg="走包中途的窗起点须 > 0（完整读请求记录：" +
      pmv_reqs(full) +
      "）",
  )
  let rd : TseIoReader = { data: f, fail_from: mid_from, calls: 0, }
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
    msg="前面各窗读成功、在中途窗原样抛",
  )
  println(
    "ET MV9 io mid_from=" +
    mid_from.to_string() +
    " calls=" +
    rd.calls.to_string(),
  )
}

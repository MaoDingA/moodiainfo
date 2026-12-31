///|
// HEVC 本质流三项缺口的独立反例（对首版 HEVC 接线验收的续测）——
// ① 同字节不同分包：PES 一次造好，用合法 adaptation_field 精确控制每包有效负载（不往负载里填 FF），拼回逐字同原 PES；连续计数逐包 +1；下一 PES 不带 SPS
//    （正例不能由下一 PES 提供）；覆盖单包 / 第二 SPS 头跨包 / 体跨包 / 结束起始码跨包 × 冲突 / 同值 × 有界 / 无界+下一 PUSI / 无界到 EOF，各自命名。
// ② 4096 窗口：同一份 >4096 的 PES，按「恰在包尾到顶」与「包中到顶」两种分包，结果要一样；4095 / 4096 / 4097 / 更大；冲突在窗内 / 窗外；首个完整 SPS 后跟未闭合 NAL。
// ③ EOF 与中止分开：扫描中止（PSI 已齐只看前缀 / 短读 / 坏同步 / 上限）不算 EOF，半截 PES 不收尾；有界 PES 尚欠字节时下一 PUSI（CC 正常 +1、后包无 SPS）
//    不把上包半截写回；settle 后下一包不再塞进该槽。
// 原则：不扩容、不加读、不改 AVC / AAC / AC-3；缺证留空。向量与助手复用 ts_hevc_test.mbt（th_sps_* / th_nal_fill）、ts_es_test.mbt（tse_*）、ts_test.mbt（tst_* / TstShortReader）、
// ts_ac3reg_test.mbt（tar_*）。原文依据同 ts_hevc1（h222 :3941–3943 / :1096 / :2972–2973）。

///|
/// 一个 188 包：按需要用 adaptation_field 把有效负载精确设成 payload.length()（<184 → afc 11、afl = 183 − n、填充 0xFF 全在 AF 里；=184 → afc 01）
fn tz_packet(
  pid : Int32,
  pusi : Bool,
  cc : Int32,
  payload : Bytes,
) -> Bytes raise {
  let n = payload.length()
  assert_true(n >= 1 && n <= 184, msg="payload \{n}")
  let b1 = (if pusi { 0x40 } else { 0 }) | ((pid >> 8) & 0x1F)
  if n == 184 {
    Bytes::from_array([
      0x47,
      b1.to_byte(),
      (pid & 0xFF).to_byte(),
      (0x10 | (cc & 0x0F)).to_byte(),
    ]) +
    payload
  } else {
    let afl = 183 - n
    // ts_mpa1 复核意见 ②（本实现副本改，S 原件不动）：afl = 0 时适配字段只有长度字节本身，没有 flags、没有填充；
    // 初版 [afl, 0x00] + make(afl − 1) 在 afl = 0 处多放 1 字节、包变 189（切点 183 / 551 重组差 1）
    let af = if afl == 0 {
      Bytes::from_array([0x00])
    } else {
      Bytes::from_array([afl.to_byte(), 0x00]) + Bytes::make(afl - 1, 0xFF)
    }
    Bytes::from_array([
      0x47,
      b1.to_byte(),
      (pid & 0xFF).to_byte(),
      (0x30 | (cc & 0x0F)).to_byte(),
    ]) +
    af +
    payload
  }
}

///|
/// 按 cuts（PES 内偏移，升序）切段，每段再按 ≤184 切包；首包 PUSI；cc 从 cc0 逐包 +1。返回 (包列表, 每包负载字节数)
fn tz_split_at(
  pes : Bytes,
  cuts : Array[Int32],
  cc0~ : Int32 = 0,
  pid~ : Int32 = 0x102,
) -> (Array[Bytes], Array[Int32]) raise {
  let bounds : Array[Int32] = [0]
  for c in cuts {
    assert_true(c > 0 && c < pes.length(), msg="cut \{c}")
    bounds.push(c)
  }
  bounds.push(pes.length())
  let pkts : Array[Bytes] = []
  let sizes : Array[Int32] = []
  let mut cc = cc0
  let mut first = true
  for i in 0..<(bounds.length() - 1) {
    let mut off = bounds[i]
    while off < bounds[i + 1] {
      let take = if bounds[i + 1] - off < 184 {
        bounds[i + 1] - off
      } else {
        184
      }
      pkts.push(tz_packet(pid, first, cc, pes[off:off + take].to_owned()))
      sizes.push(take)
      first = false
      cc = (cc + 1) & 0x0F
      off = off + take
    }
  }
  (pkts, sizes)
}

///|
/// 从包列表拼回 PES（按 afc 跳过 AF），与原 PES 逐字比
fn tz_reassemble(pkts : Array[Bytes]) -> Bytes {
  let mut out = b""
  for p in pkts {
    let afc = (p[3].to_int() >> 4) & 0x3
    let start = if afc == 1 { 4 } else { 5 + p[4].to_int() }
    out = out + p[start:p.length()].to_owned()
  }
  out
}

///|
/// 校验：拼回逐字同、包长都 188、CC 逐包 +1（按 pid）、每包负载 = 记录
fn tz_check_split(
  pes : Bytes,
  pkts : Array[Bytes],
  sizes : Array[Int32],
) -> Unit raise {
  let back = tz_reassemble(pkts)
  assert_eq(back.length(), pes.length())
  assert_true(back == pes, msg="reassembled != pes")
  assert_eq(pkts.length(), sizes.length())
  let mut cc = -1
  let pusi_count = if pkts.length() > 0 { 1 } else { 0 }
  let mut pusi_seen = 0
  for i, p in pkts {
    assert_eq(p.length(), 188)
    assert_eq(p[0].to_int(), 0x47)
    if cc >= 0 {
      assert_eq(p[3].to_int() & 0x0F, cc, msg="cc at pkt \{i}")
    }
    cc = ((p[3].to_int() & 0x0F) + 1) & 0x0F
    if (p[1].to_int() & 0x40) != 0 {
      pusi_seen = pusi_seen + 1
    }
    let afc = (p[3].to_int() >> 4) & 0x3
    let start = if afc == 1 { 4 } else { 5 + p[4].to_int() }
    assert_eq(188 - start, sizes[i], msg="payload size at pkt \{i}")
  }
  assert_eq(pusi_seen, pusi_count)
}

///|
/// 切点核：每个 cut c 处恰是包边界——前一包负载末字节 = pes[c−1]、后一包负载首字节 = pes[c]；并按名字核语义：
/// head_cross → pes[c−1] 是第二 SPS 头第 1 字节 0x42、pes[c] 是第 2 字节 0x01；body_cross → c 落在第二 SPS 体内（48+2 ≤ c < 48+b）；
/// endsc_cross → pes[c−1..c+2] = 00 00 01（第 1 字节在前包、后两字节在后包）
fn tz_check_cuts(
  pes : Bytes,
  pkts : Array[Bytes],
  sizes : Array[Int32],
  cuts : Array[Int32],
  b_len : Int32,
  name : String,
) -> Unit raise {
  let mut acc = 0
  let hit = Array::make(cuts.length(), false)
  for i, p in pkts {
    for k, c in cuts {
      if acc + sizes[i] == c {
        assert_eq(
          p[187].to_int(),
          pes[c - 1].to_int(),
          msg=name + " pkt-end byte",
        )
        let q = pkts[i + 1]
        let afc2 = (q[3].to_int() >> 4) & 0x3
        let s2 = if afc2 == 1 { 4 } else { 5 + q[4].to_int() }
        assert_eq(
          q[s2].to_int(),
          pes[c].to_int(),
          msg=name + " next-pkt first byte",
        )
        hit[k] = true
      }
    }
    acc = acc + sizes[i]
  }
  for k, _c in cuts {
    assert_true(hit[k], msg=name + " cut not on a packet boundary")
  }
  for _k, c in cuts {
    if name == "head_cross" {
      assert_eq(pes[c - 1].to_int(), 0x42, msg=name)
      assert_eq(pes[c].to_int(), 0x01, msg=name)
    } else if name == "body_cross" {
      assert_true(c >= 48 + 2 && c < 48 + b_len, msg=name)
    } else if name == "endsc_cross" {
      assert_eq(
        (pes[c - 1].to_int(), pes[c].to_int(), pes[c + 1].to_int()),
        (0, 0, 1),
        msg=name,
      )
      assert_eq(c, 49 + b_len, msg=name)
    }
  }
}

///|
/// 两条 SPS 的 PES 负载（无填充，两条后面都有清晰边界）：[4B sc][A 27][3B sc][B 27][3B sc][尾 NAL 6] = 67 B；
/// 带 PTS 的 PES 头 14 B → PES 84 B；第二 SPS 头在 PES 偏移 48–49、体 50–77、结束起始码 78–80（SPS 向量实为 27 B = 2 头 + 22 + 3 防竞争，10c/10d 按 25/28 B 算错，改）
fn tz_two(sps_b : Bytes) -> Bytes {
  b"\x00\x00\x00\x01" +
  th_sps_plain64() +
  b"\x00\x00\x01" +
  sps_b +
  b"\x00\x00\x01" +
  th_nal_fill(6)
}

///|
/// 无 SPS 的下一 PES（无界）：[4B sc][填充 NAL 10][4B sc][IDR 哑]
fn tz_next_pes() -> Bytes {
  tse_pes(
    0xE0,
    payload=b"\x00\x00\x00\x01" +
      th_nal_fill(10) +
      b"\x00\x00\x00\x01" +
      Bytes::from_array([0x26, 0x01, 0xAF, 0x06, 0x00, 0x40, 0x00]),
    len=0,
    pts=Some(93600L),
  )
}

///|
/// 四种切法的名字与切点（PES 内偏移；按第二 SPS 的长度 b 推：A 27 B → 第二 SPS 起于 14+4+27+3 = 48，结束起始码起于 48+b）：
///   单包；49 → 第二 SPS 头 2 字节劈成 1/1；60 → 第二 SPS 体跨包；49+b → 结束起始码第 1 字节在前包、00 01 在后包
/// （复核意见 ②：同值 27 B 与冲突 30 B 的结束起始码位置不同，79 对同值切不到起始码——按实际长度推导）
fn tz_variants(b_len : Int32) -> Array[(String, Array[Int32])] {
  [
    ("single", []),
    ("head_cross", [49]),
    ("body_cross", [60]),
    ("endsc_cross", [49 + b_len]),
  ]
}

///|
/// 组文件：空包 → PAT → PMT（0x24 → 0x102）→ 本 PES 的包 →（可选）下一 PES 的包（cc 续）
/// 返回 (文件字节, 诊断用的下一 PES 起始 cc)
fn tz_build(
  pes : Bytes,
  cuts : Array[Int32],
  next~ : Bool,
  cc0~ : Int32 = 0,
  b_len~ : Int32 = -1,
  name~ : String = "",
) -> Bytes raise {
  let (pkts, sizes) = tz_split_at(pes, cuts, cc0~)
  tz_check_split(pes, pkts, sizes)
  if b_len >= 0 {
    tz_check_cuts(pes, pkts, sizes, cuts, b_len, name)
  }
  let head : Array[Bytes] = [
    tst_null_packet(),
    tse_psi(0x0000, 0, tar_pat1()),
    tse_psi(
      0x0100,
      0,
      tar_pmt(program=1, version=0, pcr_pid=0x100, streams=[(0x24, 0x102, b"")]),
    ),
  ]
  let mut out = tse_cat(head) + tse_cat(pkts)
  let next_cc = (cc0 + pkts.length().to_int()) & 0x0F
  if next {
    // 下一 PES：cc 接着 +1（不是固定 cc0），且不带 SPS
    let np = tz_next_pes()
    let (pk2, sz2) = tz_split_at(np, [], cc0=next_cc)
    tz_check_split(np, pk2, sz2)
    out = out + tse_cat(pk2)
  }
  out
}

///|
/// 轨诊断：没有 psi_scan 标签（无截断 / 坏同步 / 预算），包统计里 error / scrambled / dup_conflict / cc_jump 全 0
fn tz_clean(r : @moodiainfo.Report) -> Unit raise {
  for t in r.tags {
    assert_false(t.key == "psi_scan", msg="psi_scan=\{t.value}")
    if t.key == "ts_packet_stats" {
      assert_true(t.value.contains("error 0"), msg=t.value)
      assert_true(t.value.contains("scrambled 0"), msg=t.value)
      assert_true(t.value.contains("dup_conflict 0"), msg=t.value)
      assert_true(t.value.contains("cc_jump 0"), msg=t.value)
      assert_false(t.value.contains("bad_sync"), msg=t.value)
    }
  }
}

///|
async test "ts_hevc2 ① 同字节不同分包 · 冲突（第二 SPS 30 B）：同一份 PES，单包 / 第二 SPS 头跨包（49）/ 体跨包（60）/ 结束起始码跨包（79 = 49+30）× 有界 / 无界+下一 PUSI（cc 续、下一 PES 无 SPS）/ 无界到 EOF → 12 种都留空；拼回逐字同、切点前后字节核、CC 逐包 +1、无错误诊断" {
  let pes_pay = tz_two(th_sps_crop10())
  assert_eq(pes_pay.length(), 4 + 27 + 3 + 30 + 3 + 6)
  for v in tz_variants(30) {
    let (name, cuts) = v
    let bounded = tse_pes(0xE0, payload=pes_pay, len=-1, pts=Some(90000L))
    let rb = @moodiainfo.probe(
      tse_reader(tz_build(bounded, cuts, next=false, b_len=30, name~)),
    )
    assert_eq(tse_video(rb, 0x102).width, 0, msg="conflict bounded " + name)
    tz_clean(rb)
    let unbounded = tse_pes(0xE0, payload=pes_pay, len=0, pts=Some(90000L))
    let rn = @moodiainfo.probe(
      tse_reader(tz_build(unbounded, cuts, next=true, b_len=30, name~)),
    )
    assert_eq(
      tse_video(rn, 0x102).width,
      0,
      msg="conflict unbounded+next " + name,
    )
    tz_clean(rn)
    let re = @moodiainfo.probe(
      tse_reader(tz_build(unbounded, cuts, next=false, b_len=30, name~)),
    )
    assert_eq(
      tse_video(re, 0x102).width,
      0,
      msg="conflict unbounded EOF " + name,
    )
    tz_clean(re)
  }
}

///|
async test "ts_hevc2 ① 同字节不同分包 · 同值（第二 SPS 27 B，结束起始码在 75–77 → 切 76）：同一份 PES，四种切法 × 三种结束 → 12 种都识别 64×64 / 8 位 / 4:2:0；切点前后字节核、无错误诊断" {
  let pes_pay = tz_two(th_sps_plain64())
  assert_eq(pes_pay.length(), 4 + 27 + 3 + 27 + 3 + 6)
  for v in tz_variants(27) {
    let (name, cuts) = v
    let bounded = tse_pes(0xE0, payload=pes_pay, len=-1, pts=Some(90000L))
    let rbp = tse_reader(tz_build(bounded, cuts, next=false, b_len=27, name~))
    let vb = tse_video(@moodiainfo.probe(rbp), 0x102)
    assert_eq(
      (vb.width, vb.height, vb.bit_depth),
      (64, 64, Some(8)),
      msg="same bounded " + name,
    )
    let unbounded = tse_pes(0xE0, payload=pes_pay, len=0, pts=Some(90000L))
    let rnp = tse_reader(tz_build(unbounded, cuts, next=true, b_len=27, name~))
    let rn = @moodiainfo.probe(rnp)
    let vn = tse_video(rn, 0x102)
    assert_eq(
      (vn.width, vn.height, vn.bit_depth, vn.chroma_subsampling),
      (64, 64, Some(8), Some(@moodiainfo.ChromaFormat::Yuv420)),
      msg="same unbounded+next " + name,
    )
    tz_clean(rn)
    let rep = tse_reader(tz_build(unbounded, cuts, next=false, b_len=27, name~))
    let re = @moodiainfo.probe(rep)
    let ve = tse_video(re, 0x102)
    assert_eq(
      (ve.width, ve.height, ve.bit_depth),
      (64, 64, Some(8)),
      msg="same unbounded EOF " + name,
    )
    tz_clean(re)
  }
}

///|
/// 长负载（有界 PES，PTS 头 14 B），按**负载**总长 pay_total 调填充 NAL（缓冲只算负载，4096 上限对的是它）：
///   无 B：[4][A 27][3][fill][3][尾 6] → 基座 43，fill = pay_total − 43
///   B 在前：[4][A 27][3][B 30][3][fill][3][尾 6] → 基座 76，fill = pay_total − 76（crop10 向量 30 B）
///   B 在后（窗外）：[4][A 27][3][fill][3][B 30][3][尾 6] → 基座 76，fill = pay_total − 76
fn tz_long(
  pay_total : Int32,
  with_b~ : Bool = false,
  b_late~ : Bool = false,
) -> Bytes raise {
  let mut p = b"\x00\x00\x00\x01" + th_sps_plain64()
  let base = if with_b { 76 } else { 43 }
  let fill = pay_total - base
  assert_true(fill >= 3, msg="fill \{fill}")
  if with_b && !b_late {
    p = p + b"\x00\x00\x01" + th_sps_crop10()
  }
  p = p + b"\x00\x00\x01" + th_nal_fill(fill)
  if with_b && b_late {
    p = p + b"\x00\x00\x01" + th_sps_crop10()
  }
  p = p + b"\x00\x00\x01" + th_nal_fill(6)
  let pes = tse_pes(0xE0, payload=p, len=-1, pts=Some(90000L))
  assert_eq(pes.length(), pay_total + 14)
  pes
}

///|
/// 到顶分包（按负载总长）：负载 ≥ 4097（缓冲会到 4096 并越过去）才有「到顶」——「恰在包尾到顶」= 在 PES 偏移 14 + 4096 = 4110 处切一刀再按 184 切；
/// 「包中到顶」= 全按 184 切；负载 ≤ 4096 整份都在窗内 → 只有全按 184 一种
fn tz_two_packings(pay_total : Int32) -> Array[(String, Array[Int32])] {
  if pay_total >= 4097 {
    [("edge_at_pkt_end", [4110]), ("edge_mid_pkt", [])]
  } else {
    [("full_184", [])]
  }
}

///|
async test "ts_hevc2 ② 4096 窗口 · 首个完整 SPS 在窗内、无冲突：PES 负载 4095 / 4096（整份在窗内，1 种分包）/ 4097 / 5000（恰在包尾到顶 / 包中到顶两种）→ 6 种都给 64×64 / 8 位（可信前缀不因换包漏掉）" {
  for total in [4095, 4096, 4097, 5000] {
    let pes = tz_long(total.to_int())
    for pk in tz_two_packings(total.to_int()) {
      let (name, cuts) = pk
      let v = tse_video(
        @moodiainfo.probe(tse_reader(tz_build(pes, cuts, next=false))),
        0x102,
      )
      assert_eq(
        (v.width, v.height, v.bit_depth),
        (64, 64, Some(8)),
        msg="total=\{total} " + name,
      )
    }
  }
}

///|
async test "ts_hevc2 ② 4096 窗口 · 冲突在窗内（两条 SPS 都 < 4096）：负载 4095 / 4096（1 种）/ 4097（两种到顶分包）→ 4 种都留空" {
  for total in [4095, 4096, 4097] {
    let pes = tz_long(total.to_int(), with_b=true)
    for pk in tz_two_packings(total.to_int()) {
      let (name, cuts) = pk
      let v = tse_video(
        @moodiainfo.probe(tse_reader(tz_build(pes, cuts, next=false))),
        0x102,
      )
      assert_eq((v.width, v.height), (0, 0), msg="total=\{total} " + name)
    }
  }
}

///|
async test "ts_hevc2 ② 4096 窗口 · 第二条冲突 SPS 在窗外（负载 5000，第二条在填充之后）：两种到顶分包都按窗内第一条给 64×64（窗口外不作保证，口径一致）；窗内首个完整 SPS 后跟未闭合 NAL 同样给" {
  let pes = tz_long(5000, with_b=true, b_late=true)
  for pk in tz_two_packings(5000) {
    let (name, cuts) = pk
    let v = tse_video(
      @moodiainfo.probe(tse_reader(tz_build(pes, cuts, next=false))),
      0x102,
    )
    assert_eq((v.width, v.height, v.bit_depth), (64, 64, Some(8)), msg=name)
  }
}

///|
async test "ts_hevc2 ③ 扫描中止不算 EOF（PSI 已齐只看前缀）：6 包文件 1128 B、Reader 每次最多 600 B → 窗口只到 976、覆盖 940/1128（第 3 个 PES 包没扫到），停因 psi_complete 不是到尾；无界 PES 的 SPS 已完整但 PES 没结束 → 留空（不把不完整输入当 PES 结束）" {
  let pes_pay = b"\x00\x00\x00\x01" +
    th_sps_plain64() +
    b"\x00\x00\x01" +
    th_nal_fill(400)
  let unbounded = tse_pes(0xE0, payload=pes_pay, len=0, pts=Some(90000L))
  let (pkts, _) = tz_split_at(unbounded, [])
  let file = tse_cat(
    [
      tst_null_packet(),
      tse_psi(0x0000, 0, tar_pat1()),
      tse_psi(
        0x0100,
        0,
        tar_pmt(program=1, version=0, pcr_pid=0x100, streams=[
          (0x24, 0x102, b""),
        ]),
      ),
    ] +
    pkts,
  )
  let rd = TstShortReader::{ data: file, max_read: 600, calls: 0, }
  let r = @moodiainfo.probe(rd)
  // 停因在标签里：覆盖只到 940/1128、stop psi_complete（不是 trailing = 没到文件尾）
  let mut all = ""
  for t in r.tags {
    all = all + t.key + "=" + t.value + ";"
  }
  assert_true(
    all.contains("coverage prefix 940/1128 bytes, stop psi_complete"),
    msg=all,
  )
  assert_false(all.contains("stop trailing"), msg=all)
  let v = tse_video(r, 0x102)
  assert_eq((v.width, v.height, v.bit_depth), (0, 0, None))
}

///|
async test "ts_hevc2 ③ 有界 PES 尚欠字节 + 下一 PUSI（cc 正常 +1、后包无 SPS）：声明 434 B 负载只到首包 170 B（尚欠 264 B）→ 上包半截不写回；下一 PES 无 SPS → 留空；无错误诊断" {
  let pay = b"\x00\x00\x00\x01" +
    th_sps_plain64() +
    b"\x00\x00\x01" +
    th_nal_fill(400)
  assert_eq(pay.length(), 4 + 27 + 3 + 400)
  let declared = tse_pes(0xE0, payload=pay, len=-1, pts=Some(90000L))
  // 只取第一个包（PES 头 14 + 170 B 负载），声明长度字段照旧 → 尚欠 264 B
  let (pkts, _) = tz_split_at(declared, [])
  assert_eq(pkts.length(), 3)
  let first = pkts[0]
  let np = tz_next_pes()
  let (pk2, sz2) = tz_split_at(np, [], cc0=1)
  tz_check_split(np, pk2, sz2)
  let file = tse_cat(
    [
      tst_null_packet(),
      tse_psi(0x0000, 0, tar_pat1()),
      tse_psi(
        0x0100,
        0,
        tar_pmt(program=1, version=0, pcr_pid=0x100, streams=[
          (0x24, 0x102, b""),
        ]),
      ),
      first,
    ] +
    pk2,
  )
  let r = @moodiainfo.probe(tse_reader(file))
  tz_clean(r)
  let v = tse_video(r, 0x102)
  assert_eq((v.width, v.height, v.bit_depth), (0, 0, None))
}

///|
async test "ts_hevc2 ③ settle 之后下一包不再塞进该槽：无界 PES（同值两条 SPS）收尾后，下一 PES（cc 续）带冲突 SPS → 仍按已收尾的 64×64，不被改写也不撤回" {
  let pes_pay = tz_two(th_sps_plain64())
  let unbounded = tse_pes(0xE0, payload=pes_pay, len=0, pts=Some(90000L))
  let (pkts, sizes) = tz_split_at(unbounded, [])
  tz_check_split(unbounded, pkts, sizes)
  let conflict_pes = tse_pes(
    0xE0,
    payload=tz_two(th_sps_crop10()),
    len=0,
    pts=Some(93600L),
  )
  let cc1 = pkts.length().to_int() & 0x0F
  let (pk2, sz2) = tz_split_at(conflict_pes, [], cc0=cc1)
  tz_check_split(conflict_pes, pk2, sz2)
  let file = tse_cat(
    [
      tst_null_packet(),
      tse_psi(0x0000, 0, tar_pat1()),
      tse_psi(
        0x0100,
        0,
        tar_pmt(program=1, version=0, pcr_pid=0x100, streams=[
          (0x24, 0x102, b""),
        ]),
      ),
    ] +
    pkts +
    pk2,
  )
  let r = @moodiainfo.probe(tse_reader(file))
  tz_clean(r)
  let v = tse_video(r, 0x102)
  assert_eq((v.width, v.height, v.bit_depth), (64, 64, Some(8)))
}

///|
/// 复核意见 ③：负载 = [4][fill F1][3][A][3][B][3]（末尾的 00 00 01 恰在负载偏移 4093–4095 = 缓冲窗尾）+ [尾 NAL 1000]；
/// 单条时没有 B：[4][fill F1][3][A][3]。有界 PES，PTS 头 14 → 到顶发生在尾 NAL 里（窗外的字节只用来触发到顶，不作保证）
fn tz_window_end(b : Bytes?, tail~ : Int32 = 1000) -> Bytes raise {
  let a = th_sps_plain64()
  let base = 4 + 3 + 27 + 3 + (if b is Some(x) { x.length() + 3 } else { 0 })
  let f1 = 4096 - base
  assert_true(f1 >= 3, msg="f1 \{f1}")
  let mut p = b"\x00\x00\x00\x01" +
    th_nal_fill(f1) +
    b"\x00\x00\x01" +
    a +
    b"\x00\x00\x01"
  if b is Some(x) {
    p = p + x + b"\x00\x00\x01"
  }
  assert_eq(p.length(), 4096, msg="window-end prefix")
  p = p + th_nal_fill(tail)
  let pes = tse_pes(0xE0, payload=p, len=-1, pts=Some(90000L))
  assert_eq(pes.length(), 14 + 4096 + tail)
  pes
}

///|
async test "ts_hevc2 ③ 窗尾起始码（复核意见 ③）：两条同值 SPS、第二条后的 00 00 01 恰在 4096 窗尾——「两条一起到达」（全按 184 切，SPS1/SPS2/窗尾起始码同在一个包里）与「首条单独可见」（在 SPS1 后的起始码之后切一刀）结论相同：都给 64×64 / 8 位；冲突对照两种都留空；单条两种都给" {
  let same = tz_window_end(Some(th_sps_plain64()))
  let sep_same = 14 + 4 + (4096 - (4 + 3 + 27 + 3 + 27 + 3)) + 3 + 27 + 3
  for pk in [("together", []), ("first_alone", [sep_same])] {
    let (name, cuts) = pk
    let v = tse_video(
      @moodiainfo.probe(tse_reader(tz_build(same, cuts, next=false))),
      0x102,
    )
    assert_eq(
      (v.width, v.height, v.bit_depth),
      (64, 64, Some(8)),
      msg="same " + name,
    )
  }
  let conflict = tz_window_end(Some(th_sps_crop10()))
  let sep_conf = 14 + 4 + (4096 - (4 + 3 + 27 + 3 + 30 + 3)) + 3 + 27 + 3
  for pk in [("together", []), ("first_alone", [sep_conf])] {
    let (name, cuts) = pk
    let v = tse_video(
      @moodiainfo.probe(tse_reader(tz_build(conflict, cuts, next=false))),
      0x102,
    )
    assert_eq((v.width, v.height), (0, 0), msg="conflict " + name)
  }
  let single = tz_window_end(None)
  let sep_one = 14 + 4 + (4096 - (4 + 3 + 27 + 3)) + 3 + 27 + 3
  for pk in [("together", []), ("first_alone", [sep_one])] {
    let (name, cuts) = pk
    let v = tse_video(
      @moodiainfo.probe(tse_reader(tz_build(single, cuts, next=false))),
      0x102,
    )
    assert_eq(
      (v.width, v.height, v.bit_depth),
      (64, 64, Some(8)),
      msg="single " + name,
    )
  }
}

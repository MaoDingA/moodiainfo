///|
// ts_shared_retire_test.mbt — 黑盒（公开 probe）：TS 共享 PID 连续撤回。
// 复用 jv_ts_old（与 j3c 另造前缀分开）：旧表 1 / 3 两节目共享 510 且有旧 PES（基线两条 510 均空）→
// A：PMT3 v1 只列 310 cc1 + PES 310 / 510 各 cc1（先采到 510 48000/2，由节目 1 唯一映射）；
// B：不重建前缀追加 PMT1 v1 只列 110 cc1 → 510 立即 absent（全撤）；
// C：PMT1 v2 重列 510 与新 610 cc2 + PES 510 cc2、610 cc0 → 旧 510 参数空、新 610 可读。
// 同一构造助手返回三阶段包数组（9 / 10 / 13），A⊂B⊂C 逐包同字节；每阶段 f188 = tse_cat(pk)（不补）、f192 = tst_m2ts(f188)，
// 件长 = 包数×188 / ×192，B / C 的 188 件前缀与前一阶段逐字节相等；锁邻轨、510 声明数（1 / 0 / 1）、实收（三读 0:16:16 / 0:512:512 / 2×stride 起到尾）；188 / 192 等义。
// 复用同包 TS/PS 合流对照（jv_ts_old / jv_pid_params）、epoch4 复核（ev4_pmts）、多节 PAT 换版用例（epoch3）（tp3_a）、
// epoch5 共享音轨补测（sv_tracks）、ts_slot_epoch_test（TseShortReader）、ts_test（tst_m2ts）、ts_es_test（tse_cat）、
// epoch3 换流补测（tvx_pes）、同包 MPG 混合回归（fx_reads）。

///|
/// 一阶段的三路参数 + 510 声明数（逐轨数 id = 0x510 的音频轨）
fn sr_facts(r : @moodiainfo.Report) -> String {
  let mut n = 0
  for t in r.tracks {
    match t {
      @moodiainfo.Track::Audio(a) => if a.id == 0x510 { n = n + 1 }
      _ => ()
    }
  }
  "110=" +
  tp3_a(r, 0x110) +
  " 310=" +
  tp3_a(r, 0x310) +
  " 510=" +
  jv_pid_params(r, 0x510) +
  " 610=" +
  tp3_a(r, 0x610) +
  " decl510=" +
  n.to_string()
}

///|
/// 三阶段包数组：同一构造、依次追加（A 9 包 → B 10 包 → C 13 包）
fn sr_stages() -> (Array[Bytes], Array[Bytes], Array[Bytes]) {
  let a = jv_ts_old()
  a.push(ev4_pmts(3, 0x300, 1, [0x310], cc=1))
  tvx_pes(a, 0x310, cc=1)
  tvx_pes(a, 0x510, cc=1)
  let b = Array::make(a.length(), b"")
  for i, p in a {
    b[i] = p
  }
  b.push(ev4_pmts(1, 0x100, 1, [0x110], cc=1))
  let c = Array::make(b.length(), b"")
  for i, p in b {
    c[i] = p
  }
  c.push(ev4_pmts(1, 0x100, 2, [0x510, 0x610], cc=2))
  tvx_pes(c, 0x510, cc=2)
  tvx_pes(c, 0x610, cc=0)
  (a, b, c)
}

///|
/// 包数组前 6 包与 jv_ts_old 同字节；包数 = 期望
fn sr_prefix_lock(
  pk : Array[Bytes],
  expect_n : Int32,
  tag : String,
) -> String raise {
  let base = jv_ts_old()
  for i, p in base {
    assert_true(
      pk[i] == p,
      msg=tag + " 前缀第 " + i.to_string() + " 包与 jv_ts_old 同字节",
    )
  }
  if pk.length() == expect_n {
    ""
  } else {
    tag +
    " 包数应 " +
    expect_n.to_string() +
    " 实得 " +
    pk.length().to_string() +
    "；"
  }
}

///|
/// 读序守卫：恰三读 0:16:16 / 0:512:512 / 2×stride 起到尾且实收同请求、实收 = 16 + 512 + (长 − 2×stride)；复用 fx_reads 打印
fn sr_reads(
  rd : TseShortReader,
  flen : Int32,
  stride : Int32,
  tag : String,
) -> Unit raise {
  let third = flen - 2 * stride
  let out = fx_reads(rd)
  println("ET SR " + tag + " len=" + flen.to_string() + " " + out)
  let mut total = 0L
  for e in rd.log {
    total = total + e.2.to_int64()
  }
  assert_eq(rd.log.length(), 3, msg=tag + " 恰三读；实得 " + out)
  assert_eq(rd.log[0], (0L, 16, 16), msg=tag + " 首读；实得 " + out)
  assert_eq(rd.log[1], (0L, 512, 512), msg=tag + " 首窗；实得 " + out)
  assert_eq(
    rd.log[2],
    ((2 * stride).to_int64(), third, third),
    msg=tag + " 第三读到尾；实得 " + out,
  )
  assert_eq(
    total,
    16L + 512L + third.to_int64(),
    msg=tag + " 实收；实得 " + out,
  )
}

///|
async test "sr-A）PMT3 v1 只列 310 + PES 310 / 510 各 cc1 → 510 唯一映射 48000/2、310 none/none、110 保 48000/2、510 声明数 1；9 包 ×188 / ×192" {
  let (a, _, _) = sr_stages()
  let lock = sr_prefix_lock(a, 9, "A")
  let f188 = tse_cat(a.copy())
  let f192 = tst_m2ts(f188)
  let rd188 : TseShortReader = { data: f188, cap: 1000000, calls: 0, log: [], }
  let r188 = @moodiainfo.probe(rd188)
  let rd192 : TseShortReader = { data: f192, cap: 1000000, calls: 0, log: [], }
  let r192 = @moodiainfo.probe(rd192)
  println("ET SR A-188 " + sv_tracks(r188) + " | " + sr_facts(r188))
  println("ET SR A-192 " + sv_tracks(r192) + " | " + sr_facts(r192))
  assert_eq(f188.length(), 9 * 188, msg="A 188 件长")
  assert_eq(f192.length(), 9 * 192, msg="A 192 件长")
  sr_reads(rd188, f188.length(), 188, "A-188")
  sr_reads(rd192, f192.length(), 192, "A-192")
  let expect = "110=48000/2 310=none/none 510=48000/2 610=absent decl510=1"
  let bad = lock +
    (if sr_facts(r188) == expect {
      ""
    } else {
      "A-188 期望 " + expect + " 实得 " + sr_facts(r188) + "；"
    }) +
    (if sr_facts(r192) == expect {
      ""
    } else {
      "A-192 期望 " + expect + " 实得 " + sr_facts(r192) + "；"
    })
  assert_eq(bad, "", msg="阶段 A 失配：" + bad)
}

///|
async test "sr-B）不重建前缀追加 PMT1 v1 只列 110 cc1 → 510 立即 absent、110 / 310 none/none、510 声明数 0；10 包；A ⊂ B 逐包同字节、188 件前缀同字节" {
  let (a, b, _) = sr_stages()
  let lock = sr_prefix_lock(b, 10, "B")
  for i, p in a {
    assert_true(b[i] == p, msg="B 第 " + i.to_string() + " 包 = A 同包")
  }
  let fa188 = tse_cat(a.copy())
  let f188 = tse_cat(b.copy())
  assert_true(
    f188[0:fa188.length()].to_owned() == fa188,
    msg="B 的 188 件前缀 = A 的 188 件",
  )
  let f192 = tst_m2ts(f188)
  assert_eq(f188.length(), 10 * 188, msg="B 188 件长")
  assert_eq(f192.length(), 10 * 192, msg="B 192 件长")
  let rd188 : TseShortReader = { data: f188, cap: 1000000, calls: 0, log: [], }
  let r188 = @moodiainfo.probe(rd188)
  let rd192 : TseShortReader = { data: f192, cap: 1000000, calls: 0, log: [], }
  let r192 = @moodiainfo.probe(rd192)
  println("ET SR B-188 " + sv_tracks(r188) + " | " + sr_facts(r188))
  println("ET SR B-192 " + sv_tracks(r192) + " | " + sr_facts(r192))
  sr_reads(rd188, f188.length(), 188, "B-188")
  sr_reads(rd192, f192.length(), 192, "B-192")
  let expect = "110=none/none 310=none/none 510=absent 610=absent decl510=0"
  let bad = lock +
    (if sr_facts(r188) == expect {
      ""
    } else {
      "B-188 期望 " + expect + " 实得 " + sr_facts(r188) + "；"
    }) +
    (if sr_facts(r192) == expect {
      ""
    } else {
      "B-192 期望 " + expect + " 实得 " + sr_facts(r192) + "；"
    })
  assert_eq(bad, "", msg="阶段 B 失配：" + bad)
}

///|
async test "sr-C）PMT1 v2 重列 510 与新 610 cc2 + PES 510 cc2、610 cc0 → 旧 510 参数空、610 可读 48000/2、110 absent、310 none/none、510 声明数 1；13 包；B ⊂ C 逐包同字节、188 件前缀同字节" {
  let (_, b, c) = sr_stages()
  let lock = sr_prefix_lock(c, 13, "C")
  for i, p in b {
    assert_true(c[i] == p, msg="C 第 " + i.to_string() + " 包 = B 同包")
  }
  let fb188 = tse_cat(b.copy())
  let f188 = tse_cat(c.copy())
  assert_true(
    f188[0:fb188.length()].to_owned() == fb188,
    msg="C 的 188 件前缀 = B 的 188 件",
  )
  let f192 = tst_m2ts(f188)
  assert_eq(f188.length(), 13 * 188, msg="C 188 件长")
  assert_eq(f192.length(), 13 * 192, msg="C 192 件长")
  let rd188 : TseShortReader = { data: f188, cap: 1000000, calls: 0, log: [], }
  let r188 = @moodiainfo.probe(rd188)
  let rd192 : TseShortReader = { data: f192, cap: 1000000, calls: 0, log: [], }
  let r192 = @moodiainfo.probe(rd192)
  println("ET SR C-188 " + sv_tracks(r188) + " | " + sr_facts(r188))
  println("ET SR C-192 " + sv_tracks(r192) + " | " + sr_facts(r192))
  sr_reads(rd188, f188.length(), 188, "C-188")
  sr_reads(rd192, f192.length(), 192, "C-192")
  let expect = "110=absent 310=none/none 510=none/none 610=48000/2 decl510=1"
  let bad = lock +
    (if sr_facts(r188) == expect {
      ""
    } else {
      "C-188 期望 " + expect + " 实得 " + sr_facts(r188) + "；"
    }) +
    (if sr_facts(r192) == expect {
      ""
    } else {
      "C-192 期望 " + expect + " 实得 " + sr_facts(r192) + "；"
    })
  assert_eq(bad, "", msg="阶段 C 失配：" + bad)
}

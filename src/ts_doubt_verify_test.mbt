///|
// ts_doubt_verify_test.mbt — 独立验证副本（不进交付）：用公开入口 probe + 内存用例复现复核提出的 T2 疑点，
// 只记录原始输出（标签全量），不设「期望」、不为绿改任何产品代码；裁定留后续。
// 疑点 A：「有效表 + 仅 1 个非法 ext（或 reserved）的 PCR、无后续有效值」——ts_timing.mbt 出标签处 `if g.pcr_count == 0L { continue }`
//        是否让 pcr_ext_bad / pcr_bad 的异常不可见。
// 疑点 B：「换 PCR_PID 前后异常是否误挂最后一组」——pcr_bad / pcr_ext_bad 是节目级计数，出标签时只挂在最后一组 PID 上。

///|
// 计时 PCR 坏值归属复核：本文件由独立复核副本逐字节复制（a8e97881…），改前在未改版本上复现五败；
// 产品修复后 11/11 过。唯一格式改动：vd_dump 不再声明 raise（函数体不抛，deny-warn 0024 unused_error_type）。
fn vd_dump(name : String, r : @moodiainfo.Report) -> Unit {
  println(
    "---- \{name}：轨 \{r.tracks.length()} 条，标签 \{r.tags.length()} 条",
  )
  for t in r.tags {
    println("  \{t.key} = \{t.value}")
  }
}

///|
/// 仅 1 个 PCR、ext=300（非法）、之后没有任何有效 PCR
async test "疑点A-1：有效 PMT + 仅 1 个 ext=300 的 PCR、无后续有效值 → 记录原始标签" {
  let pk = te_head(
      te_pmt(program=1, version=0, pcr_pid=0x0110, streams=[(0x1B, 0x0101)]),
    ) +
    te_packet(
      0x0110,
      0,
      pusi=false,
      payload=b"",
      af=te_af(flags=0x10, pcr=te_pcr(5000L, ext=300L)),
    ) +
    te_pes(0x0101, 0, 90000L)
  let r = @moodiainfo.probe(te_reader(pk))
  vd_dump("A-1 仅坏 ext", r)
}

///|
/// 仅 1 个 PCR、reserved 非全 1、之后没有任何有效 PCR
async test "疑点A-2：有效 PMT + 仅 1 个 reserved 非全 1 的 PCR、无后续有效值 → 记录原始标签" {
  let pk = te_head(
      te_pmt(program=1, version=0, pcr_pid=0x0110, streams=[(0x1B, 0x0101)]),
    ) +
    te_packet(
      0x0110,
      0,
      pusi=false,
      payload=b"",
      af=te_af(flags=0x10, pcr=Bytes::make(6, 0x00)),
    ) +
    te_pes(0x0101, 0, 90000L)
  let r = @moodiainfo.probe(te_reader(pk))
  vd_dump("A-2 仅坏 reserved", r)
}

///|
/// 对照：同上但随后有 1 个有效 PCR → 异常应可见
async test "疑点A-对照：仅坏 ext 的 PCR 之后再来 1 个有效 PCR → 记录原始标签" {
  let pk = te_head(
      te_pmt(program=1, version=0, pcr_pid=0x0110, streams=[(0x1B, 0x0101)]),
    ) +
    te_packet(
      0x0110,
      0,
      pusi=false,
      payload=b"",
      af=te_af(flags=0x10, pcr=te_pcr(5000L, ext=300L)),
    ) +
    te_pcr_pkt(0x0110, 0, 100L) +
    te_pes(0x0101, 0, 90000L)
  let r = @moodiainfo.probe(te_reader(pk))
  vd_dump("A-对照 坏 ext 后有有效", r)
}

///|
/// 固定失败断言（按既定口径：疑点不能记作通过）。首跑 logs/20 只记录原始输出，看到 A-1 / A-2 无任何 pcr 标签、
/// B-1 坏 ext 挂到新 PID、B-2 新 PID 整条消失、B-3 pcr_bad 挂到新 PID；这里把「异常应可见 / 应挂在发生的那组」写成断言，
/// 现状必须失败——失败即证据，不改产品代码、不改期望。
fn vd_pcr_tags(r : @moodiainfo.Report) -> Array[String] {
  let out : Array[String] = []
  for t in r.tags {
    if t.key.has_prefix("pcr ") {
      out.push(t.key + " = " + t.value)
    }
  }
  out
}

///|
async test "疑点A 固定：仅坏 ext / 仅坏 reserved 的流，pcr_ext_bad / pcr_bad 异常必须在某条标签里可见（现状：不可见 → 失败）" {
  let a1 = @moodiainfo.probe(
    te_reader(
      te_head(
        te_pmt(program=1, version=0, pcr_pid=0x0110, streams=[(0x1B, 0x0101)]),
      ) +
      te_packet(
        0x0110,
        0,
        pusi=false,
        payload=b"",
        af=te_af(flags=0x10, pcr=te_pcr(5000L, ext=300L)),
      ) +
      te_pes(0x0101, 0, 90000L),
    ),
  )
  let seen_ext = vd_pcr_tags(a1).exists(fn(v) { v.contains("pcr_ext_bad") })
  assert_true(
    seen_ext,
    msg="A-1 仅坏 ext：pcr_ext_bad 在任何标签里都不可见（丢诊断）",
  )
}

///|
async test "疑点A-2 固定：仅坏 reserved 的流，pcr_bad 异常必须在某条标签里可见（现状：不可见 → 失败）" {
  let a2 = @moodiainfo.probe(
    te_reader(
      te_head(
        te_pmt(program=1, version=0, pcr_pid=0x0110, streams=[(0x1B, 0x0101)]),
      ) +
      te_packet(
        0x0110,
        0,
        pusi=false,
        payload=b"",
        af=te_af(flags=0x10, pcr=Bytes::make(6, 0x00)),
      ) +
      te_pes(0x0101, 0, 90000L),
    ),
  )
  let seen_bad = vd_pcr_tags(a2).exists(fn(v) { v.contains("pcr_bad") })
  assert_true(
    seen_bad,
    msg="A-2 仅坏 reserved：pcr_bad 在任何标签里都不可见（丢诊断）",
  )
}

///|
async test "疑点B-1 固定：旧 PID 坏 ext → 换 PID 后新 PID 有效：pcr_ext_bad 应挂在 0x110（现状：挂到最后一组 0x111 → 失败）" {
  let pmt1 = te_pmt(program=1, version=0, pcr_pid=0x0110, streams=[
    (0x1B, 0x0101),
  ])
  let pmt2 = te_pmt(program=1, version=1, pcr_pid=0x0111, streams=[
    (0x1B, 0x0101),
  ])
  // B-1：旧 PID 坏 ext → 新 PID 有效：pcr_ext_bad 应在 0x110 那条上
  let b1 = @moodiainfo.probe(
    te_reader(
      te_head(pmt1) +
      te_packet(
        0x0110,
        0,
        pusi=false,
        payload=b"",
        af=te_af(flags=0x10, pcr=te_pcr(5000L, ext=300L)),
      ) +
      te_pcr_pkt(0x0110, 1, 100L) +
      te_psi_packet(0x0100, 1, pmt2) +
      te_pcr_pkt(0x0111, 0, 200L) +
      te_pes(0x0101, 0, 90000L),
    ),
  )
  let on_old = vd_pcr_tags(b1).exists(fn(v) {
    v.has_prefix("pcr 0x110") && v.contains("pcr_ext_bad")
  })
  let on_new = vd_pcr_tags(b1).exists(fn(v) {
    v.has_prefix("pcr 0x111") && v.contains("pcr_ext_bad")
  })
  assert_true(
    on_old && !on_new,
    msg="B-1 旧 PID 的坏 ext 没挂在 0x110（挂到了 \{if on_new { "0x111" } else { "无" }}）",
  )
}

///|
async test "疑点B-2 固定：旧 PID 有效 → 换 PID 后新 PID 仅坏 ext：异常应可见且挂在 0x111（现状：挂到 0x110 或不可见 → 失败）" {
  let pmt1 = te_pmt(program=1, version=0, pcr_pid=0x0110, streams=[
    (0x1B, 0x0101),
  ])
  let pmt2 = te_pmt(program=1, version=1, pcr_pid=0x0111, streams=[
    (0x1B, 0x0101),
  ])
  // B-2：旧 PID 有效 → 新 PID 仅坏 ext：新 PID 的异常应可见且挂在 0x111 上
  let b2 = @moodiainfo.probe(
    te_reader(
      te_head(pmt1) +
      te_pcr_pkt(0x0110, 0, 100L) +
      te_psi_packet(0x0100, 1, pmt2) +
      te_packet(
        0x0111,
        0,
        pusi=false,
        payload=b"",
        af=te_af(flags=0x10, pcr=te_pcr(5000L, ext=300L)),
      ) +
      te_pes(0x0101, 0, 90000L),
    ),
  )
  let new_tag = vd_pcr_tags(b2).exists(fn(v) {
    v.has_prefix("pcr 0x111") && v.contains("pcr_ext_bad")
  })
  let mis = vd_pcr_tags(b2).exists(fn(v) {
    v.has_prefix("pcr 0x110") && v.contains("pcr_ext_bad")
  })
  assert_true(
    new_tag && !mis,
    msg="B-2 新 PID 的坏 ext 没挂在 0x111（\{if mis { "误挂到 0x110" } else { "不可见" }}）",
  )
}

///|
async test "疑点B-3 固定：旧 PID 坏 reserved → 换 PID 后新 PID 有效：pcr_bad 应挂在 0x110（现状：挂到 0x111 或不可见 → 失败）" {
  let pmt1 = te_pmt(program=1, version=0, pcr_pid=0x0110, streams=[
    (0x1B, 0x0101),
  ])
  let pmt2 = te_pmt(program=1, version=1, pcr_pid=0x0111, streams=[
    (0x1B, 0x0101),
  ])
  // B-3：旧 PID 坏 reserved → 新 PID 有效：pcr_bad 应在 0x110 那条上
  let b3 = @moodiainfo.probe(
    te_reader(
      te_head(pmt1) +
      te_packet(
        0x0110,
        0,
        pusi=false,
        payload=b"",
        af=te_af(flags=0x10, pcr=Bytes::make(6, 0x00)),
      ) +
      te_psi_packet(0x0100, 1, pmt2) +
      te_pcr_pkt(0x0111, 0, 200L) +
      te_pes(0x0101, 0, 90000L),
    ),
  )
  let bad_old = vd_pcr_tags(b3).exists(fn(v) {
    v.has_prefix("pcr 0x110") && v.contains("pcr_bad")
  })
  let bad_new = vd_pcr_tags(b3).exists(fn(v) {
    v.has_prefix("pcr 0x111") && v.contains("pcr_bad")
  })
  assert_true(
    bad_old && !bad_new,
    msg="B-3 旧 PID 的 pcr_bad 没挂在 0x110（挂到了 \{if bad_new { "0x111" } else { "无" }}）",
  )
}

///|
async test "疑点B-1：旧 PID 上坏 ext → PMT 换版改 PCR_PID → 新 PID 只有有效 PCR → 记录原始标签" {
  let pmt1 = te_pmt(program=1, version=0, pcr_pid=0x0110, streams=[
    (0x1B, 0x0101),
  ])
  let pmt2 = te_pmt(program=1, version=1, pcr_pid=0x0111, streams=[
    (0x1B, 0x0101),
  ])
  let pk = te_head(pmt1) +
    te_packet(
      0x0110,
      0,
      pusi=false,
      payload=b"",
      af=te_af(flags=0x10, pcr=te_pcr(5000L, ext=300L)),
    ) +
    te_pcr_pkt(0x0110, 1, 100L) +
    te_psi_packet(0x0100, 1, pmt2) +
    te_pcr_pkt(0x0111, 0, 200L) +
    te_pes(0x0101, 0, 90000L)
  let r = @moodiainfo.probe(te_reader(pk))
  vd_dump("B-1 旧 PID 坏 ext + 换 PID", r)
}

///|
/// 疑点 B-2：旧 PID 有效 PCR，PMT 换版后新 PID 只有坏 ext（无有效）→ 坏 ext 挂在哪条标签上、新 PID 有没有标签
async test "疑点B-2：旧 PID 有效 PCR → PMT 换版改 PCR_PID → 新 PID 仅坏 ext → 记录原始标签" {
  let pmt1 = te_pmt(program=1, version=0, pcr_pid=0x0110, streams=[
    (0x1B, 0x0101),
  ])
  let pmt2 = te_pmt(program=1, version=1, pcr_pid=0x0111, streams=[
    (0x1B, 0x0101),
  ])
  let pk = te_head(pmt1) +
    te_pcr_pkt(0x0110, 0, 100L) +
    te_psi_packet(0x0100, 1, pmt2) +
    te_packet(
      0x0111,
      0,
      pusi=false,
      payload=b"",
      af=te_af(flags=0x10, pcr=te_pcr(5000L, ext=300L)),
    ) +
    te_pes(0x0101, 0, 90000L)
  let r = @moodiainfo.probe(te_reader(pk))
  vd_dump("B-2 旧 PID 有效 + 换 PID 仅坏 ext", r)
}

///|
/// 疑点 B-3：旧 PID 上 reserved 坏 PCR，换 PID 后新 PID 有效 → pcr_bad 挂在哪条
async test "疑点B-3：旧 PID 坏 reserved → 换 PCR_PID → 新 PID 有效 → 记录原始标签" {
  let pmt1 = te_pmt(program=1, version=0, pcr_pid=0x0110, streams=[
    (0x1B, 0x0101),
  ])
  let pmt2 = te_pmt(program=1, version=1, pcr_pid=0x0111, streams=[
    (0x1B, 0x0101),
  ])
  let pk = te_head(pmt1) +
    te_packet(
      0x0110,
      0,
      pusi=false,
      payload=b"",
      af=te_af(flags=0x10, pcr=Bytes::make(6, 0x00)),
    ) +
    te_psi_packet(0x0100, 1, pmt2) +
    te_pcr_pkt(0x0111, 0, 200L) +
    te_pes(0x0101, 0, 90000L)
  let r = @moodiainfo.probe(te_reader(pk))
  vd_dump("B-3 旧 PID 坏 reserved + 换 PID", r)
}

/// TS / PSI 结构边界黑盒：18 败转绿之外的新增边界——描述符跨包（注册 / 语言各跨一处包界）、PMT 超 1024 封顶、
/// PSI 碰读窗边界（续包落在下一窗）、PAT 内同号冲突、PID 标签 13 位、afc=0 / 非法适配长度打断本质流收集；读请求区间按 ts_walk 手推。
/// 夹具复用：ts_test.mbt 的 tst_psi_packet / tst_null_packet / tst_hex / tst_section_packets；ts_ac3reg_test.mbt 的 tar_pat1 / tar_pmt / tar_section /
/// tar_reg_ac3 / tar_lang；ts_reg_boundary_test.mbt 的 trb_expect_audio / trb_expect_data / tar_track_brief；ts_es_test.mbt 的 tse_pes / tse_split /
/// tse_cat / tse_video / tse_reader / tse_bytes / tse_annexb / tse_sei / tse_psi / tse_pmt_es；mkv_timing_test.mbt 的 mkt_sps。

///|
/// 把一个 PES 切成包，并在第 k 个包前插入一个给定包（afc 0 / 非法适配长度等）
fn tpf_split_insert(
  pid : Int32,
  pes : Bytes,
  insert_at~ : Int32,
  insert~ : Bytes,
) -> Array[Bytes] {
  let parts = tse_split(pid, pes)
  let out : Array[Bytes] = []
  let mut k = 0
  for p in parts {
    if k == insert_at {
      out.push(insert)
    }
    out.push(p)
    k = k + 1
  }
  out
}

///|
/// afc = 00（保留）的包：带 pusi、cc 与给定值相同（产品 ts_packet 对 afc 0 直接 return，不前进计数）
fn tpf_afc0(pid : Int32, cc : Int32) -> Bytes {
  let b1 = 0x40 | ((pid >> 8) & 0x1F)
  Bytes::from_array([
    0x47,
    b1.to_byte(),
    (pid & 0xFF).to_byte(),
    (0x00 | cc).to_byte(),
  ]) +
  Bytes::make(184, 0x00)
}

///|
/// 非法适配长度（afc 11，afl = 184 > 183）的包
fn tpf_bad_af(pid : Int32, cc : Int32) -> Bytes {
  let b1 = (pid >> 8) & 0x1F
  Bytes::from_array([
    0x47,
    b1.to_byte(),
    (pid & 0xFF).to_byte(),
    (0x30 | cc).to_byte(),
    (184).to_byte(),
  ]) +
  Bytes::make(183, 0x00)
}

///|
/// 跨包描述符的 PMT（节偏移手推）：program_info 163 字节填充 → ES1（0x0F AAC ADTS → 0x200，语言 eng 6 字节）在 175，语言描述符 180–185 跨第 1/2 包界（183）；
/// ES2（0x06 → 0x201，0x52 描述符长 168 + 2 字节头 = 170 字节）在 186；ES3（0x81 → 0x101，AC-3 注册 6 字节）在 361，其注册描述符 366–371 跨第 2/3 包界（367）；
/// 节长 376 → 3 包
fn tpf_pmt_straddle() -> Bytes {
  let pad170 = Bytes::from_array([0x52, 0xA8]) + Bytes::make(168, 0x00)
  tar_pmt(
    program=1,
    version=0,
    pcr_pid=0x100,
    prog_desc=Bytes::make(163, 0xFF),
    streams=[
      (0x0F, 0x200, tar_lang("eng")),
      (0x06, 0x201, pad170),
      (0x81, 0x101, tar_reg_ac3()),
    ],
  )
}

///|
fn tpf_track(r : @moodiainfo.Report, id : Int32) -> @moodiainfo.Track raise {
  for t in r.tracks {
    if tar_track_brief(t).0 == id {
      return t
    }
  }
  fail("没有轨 0x\{id.to_string()}")
}

///|
async test "fix1 描述符跨包：语言描述符跨第 1/2 包界、AC-3 注册描述符跨第 2/3 包界（PMT 3 包）→ 0x101 仍是音频 ac3、0x200 带语言 eng；读请求 3 次（16 @0、512 @0、一窗 @376）" {
  let pmt = tpf_pmt_straddle()
  assert_eq(pmt.length(), 376)
  let f = tst_psi_packet(0x0000, 0, tar_pat1()) +
    tst_section_packets(0x0100, 0, pmt) +
    tst_null_packet()
  let rd = tse_reader(f)
  let r = @moodiainfo.probe(rd)
  assert_eq(r.tracks.length(), 3)
  trb_expect_audio(tpf_track(r, 0x101), 0x101)
  // 0x0F AAC 轨带跨包读到的语言 eng（数据轨不带语言，所以用 0x0F 承载）
  let (id, codec, cid, lang) = tar_track_brief(tpf_track(r, 0x200))
  assert_eq((id, codec), (0x200, Some("aac")))
  assert_eq(lang, Some("eng"))
  ignore(cid)
  trb_expect_data(tpf_track(r, 0x201), 0x201, "stream_type 0x06")
  // PSI 没在头窗（两包 + 半包）收齐 → 读一窗；读请求 3 次
  assert_eq(rd.log.length(), 3)
  assert_eq(rd.log[0], (0L, 16, 16))
  assert_eq(rd.log[1], (0L, 512, 512))
  assert_eq(rd.log[2].0, 376L)
}

///|
async test "fix1 注册单独跨包：AC-3 注册描述符 6 字节跨第 1/2 包界（节偏移 180–185）→ 仍出音频" {
  let pmt = tar_pmt(
    program=1,
    version=0,
    pcr_pid=0x100,
    prog_desc=Bytes::make(163, 0xFF),
    streams=[
      (0x81, 0x101, tar_reg_ac3()),
      (0x06, 0x200, Bytes::from_array([0x52, 0xB4]) + Bytes::make(180, 0x00)),
    ],
  )
  let f = tst_psi_packet(0x0000, 0, tar_pat1()) +
    tst_section_packets(0x0100, 0, pmt) +
    tst_null_packet()
  let r = @moodiainfo.probe(tse_reader(f))
  assert_eq(r.tracks.length(), 2)
  trb_expect_audio(r.tracks[0], 0x101)
}

///|
async test "fix1 PMT 超 1024：program_info 1100 字节 → section_length 1124、整节 1127 > ts_section_cap → 节作废（bad_sections 1）、无轨、PAT 标签照旧、无越界请求" {
  let pmt = tar_pmt(
    program=1,
    version=0,
    pcr_pid=0x100,
    prog_desc=Bytes::make(1100, 0xFF),
    streams=[(0x81, 0x101, tar_reg_ac3())],
  )
  assert_true(pmt.length() > 1024)
  let f = tst_psi_packet(0x0000, 0, tar_pat1()) +
    tst_section_packets(0x0100, 0, pmt) +
    tst_null_packet()
  let rd = tse_reader(f)
  let r = @moodiainfo.probe(rd)
  assert_eq(r.tracks.length(), 0)
  let mut note = ""
  let mut tsid = ""
  for t in r.tags {
    if t.key == "psi_scan" {
      note = t.value
    }
    if t.key == "transport_stream_id" {
      tsid = t.value
    }
  }
  assert_eq(tsid, "4660")
  assert_true(note.contains("bad_sections 1"), msg="psi_scan 实际 \{note}")
  for e in rd.log {
    assert_true(e.0 + e.2.to_int64() <= f.length().to_int64())
  }
}

///|
async test "fix1 PSI 碰读窗：PMT 首包在第 65 包（窗 1 末）、续包在第 66 包（窗 2 首）→ 扫描读第 2 窗收齐才停；读请求 4 次（16 @0、512 @0、376、12408）；轨照常" {
  let pmt = tar_pmt(
    program=1,
    version=0,
    pcr_pid=0x100,
    prog_desc=Bytes::make(163, 0xFF),
    streams=[(0x81, 0x101, tar_reg_ac3())],
  )
  assert_true(pmt.length() > 184 && pmt.length() <= 368)
  // 包 0：PAT；包 1–64：空包；包 65–66：PMT 两包；之后空包补到 80 包
  let pkts : Array[Bytes] = [tst_psi_packet(0x0000, 0, tar_pat1())]
  let nulls = tst_null_packet()
  while pkts.length() < 65 {
    pkts.push(nulls)
  }
  let parts = tse_split(0x0100, b"\x00" + pmt)
  assert_eq(parts.length(), 2)
  for p in parts {
    pkts.push(p)
  }
  while pkts.length() < 80 {
    pkts.push(nulls)
  }
  let f = tse_cat(pkts)
  let rd = tse_reader(f)
  let r = @moodiainfo.probe(rd)
  assert_eq(r.tracks.length(), 1)
  trb_expect_audio(r.tracks[0], 0x101)
  // 头窗 16 + 512（包 0、1）；窗 1：64 包从 376 起（到包 65 末 12407）；PMT 续包在 12408 → 窗 2（到文件尾 2632 字节）
  assert_eq(rd.log.length(), 4)
  assert_eq(rd.log[0], (0L, 16, 16))
  assert_eq(rd.log[1], (0L, 512, 512))
  assert_eq(rd.log[2], (376L, 12032, 12032))
  assert_eq(rd.log[3], (12408L, 2632, 2632))
  assert_eq(tse_bytes(rd), 528L + 12032L + 2632L)
}

///|
async test "fix1 PAT 内同号冲突：两条节目 1（PMT 0x0100 / 0x0200）→ 保留先到的 0x0100、标签只写一个节目；0x0200 上的 PMT 不出轨；不崩、不记 bad_sections（现行口径：同号先到为准，登记待定）" {
  let pat_dup = tar_section(tst_hex("00B0111234C100000001E1000001E200"))
  let pmt1 = tar_pmt(program=1, version=0, pcr_pid=0x100, streams=[
    (0x1B, 0x101, b""),
  ])
  let pmt2 = tar_pmt(program=1, version=0, pcr_pid=0x200, streams=[
    (0x1B, 0x201, b""),
  ])
  let f = tst_psi_packet(0x0000, 0, pat_dup) +
    tst_psi_packet(0x0100, 0, pmt1) +
    tst_psi_packet(0x0200, 0, pmt2) +
    tst_null_packet()
  let r = @moodiainfo.probe(tse_reader(f))
  assert_eq(r.tracks.length(), 1)
  assert_eq(tar_track_brief(r.tracks[0]).0, 0x101)
  let mut prog_tag = ""
  let mut note = ""
  for t in r.tags {
    if t.key == "program 1" {
      prog_tag = t.value
    }
    if t.key == "psi_scan" {
      note = t.value
    }
  }
  assert_eq(prog_tag, "pmt_pid 0x100, pcr_pid 0x100")
  assert_false(note.contains("bad_sections"), msg="psi_scan 实际 \{note}")
}

///|
async test "fix1 PID 标签 13 位：pmt_pid 0x1000 四位大写、PCR 0x1FFF 写「无 PCR」原值；pcr_pid 0x1FFE 大写四位；低值 0x200 保持三位" {
  let pmt = tar_pmt(program=1, version=0, pcr_pid=0x1FFF, streams=[
    (0x1B, 0x101, b""),
  ])
  let pat = tar_section(tst_hex("00B00D1234C100000001F000"))
  let f = tst_psi_packet(0x0000, 0, pat) +
    tst_psi_packet(0x1000, 0, pmt) +
    tst_null_packet()
  let r = @moodiainfo.probe(tse_reader(f))
  let mut prog_tag = ""
  for t in r.tags {
    if t.key == "program 1" {
      prog_tag = t.value
    }
  }
  assert_eq(prog_tag, "pmt_pid 0x1000, pcr_pid 0x1FFF")
  let pmt2 = tar_pmt(program=1, version=0, pcr_pid=0x1FFE, streams=[
    (0x1B, 0x101, b""),
  ])
  let pat2 = tar_section(tst_hex("00B00D1234C100000001E200"))
  let f2 = tst_psi_packet(0x0000, 0, pat2) +
    tst_psi_packet(0x0200, 0, pmt2) +
    tst_null_packet()
  let r2 = @moodiainfo.probe(tse_reader(f2))
  let mut tag2 = ""
  for t in r2.tags {
    if t.key == "program 1" {
      tag2 = t.value
    }
  }
  assert_eq(tag2, "pmt_pid 0x200, pcr_pid 0x1FFE")
}

///|
async test "fix1 本质流收集·afc=0 跳过 / 非法适配长度打断：SPS 跨第 1/2 包；第 2 包前插 afc=0 包（不前进计数）→ 仍取到；插 afl=184 包（产品记 bad_sections、续拼作废）→ 本单收集器同样打断 → 不填" {
  let sps = mkt_sps(num_units=1L, time_scale=20L)
  let video = tse_pes(
    0xE0,
    payload=tse_annexb([tse_sei(160), sps, b"\x68\xCE\x38\x80"]),
    len=0,
  )
  let base : Array[Bytes] = [
    tst_null_packet(),
    tse_psi(0x0000, 0, tar_pat1()),
    tse_psi(0x0100, 0, tse_pmt_es()),
  ]
  let pkA : Array[Bytes] = []
  for p in base {
    pkA.push(p)
  }
  for
    p in tpf_split_insert(0x101, video, insert_at=1, insert=tpf_afc0(0x101, 1)) {
    pkA.push(p)
  }
  let rA = @moodiainfo.probe(tse_reader(tse_cat(pkA)))
  assert_eq((tse_video(rA, 0x101).width, tse_video(rA, 0x101).height), (64, 64))
  let pkB : Array[Bytes] = []
  for p in base {
    pkB.push(p)
  }
  for
    p in tpf_split_insert(
      0x101,
      video,
      insert_at=1,
      insert=tpf_bad_af(0x101, 1),
    ) {
    pkB.push(p)
  }
  let rB = @moodiainfo.probe(tse_reader(tse_cat(pkB)))
  assert_eq((tse_video(rB, 0x101).width, tse_video(rB, 0x101).height), (0, 0))
  let mut note = ""
  for t in rB.tags {
    if t.key == "psi_scan" {
      note = t.value
    }
  }
  assert_true(note.contains("bad_sections 1"), msg="psi_scan 实际 \{note}")
}

///|
/// afc=10（只有适配字段）但长度 182：4 + 1 + 182 = 187 字节，末尾多 1 字节 → 结构不合规（h222 2.4.3.4 / Table 2-6：afc=10 时长度必须 183）；
/// 适配字段 flags = 0（不带 discontinuity / PCR），其余填充
fn tpf_afc10_182(pid : Int32, cc : Int32) -> Bytes {
  let b1 = (pid >> 8) & 0x1F
  Bytes::from_array([
    0x47,
    b1.to_byte(),
    (pid & 0xFF).to_byte(),
    (0x20 | cc).to_byte(),
    (182).to_byte(),
  ]) +
  Bytes::from_array([0x00]) +
  Bytes::make(181, 0xFF) +
  b"\xFF"
}

///|
/// afc=11 长度 183：4 + 1 + 183 = 188，负载 0 字节 → 结构不合规（afc=11 时长度只许 0..182）；适配字段 flags = 0
fn tpf_afc11_183(pid : Int32, cc : Int32) -> Bytes {
  let b1 = (pid >> 8) & 0x1F
  Bytes::from_array([
    0x47,
    b1.to_byte(),
    (pid & 0xFF).to_byte(),
    (0x30 | cc).to_byte(),
    (183).to_byte(),
  ]) +
  Bytes::from_array([0x00]) +
  Bytes::make(182, 0xFF)
}

///|
/// 正常的只有适配字段包（afc=10、长度 183、flags 0、全填充），对照用
fn tpf_afc10_183(pid : Int32, cc : Int32) -> Bytes {
  let b1 = (pid >> 8) & 0x1F
  Bytes::from_array([
    0x47,
    b1.to_byte(),
    (pid & 0xFF).to_byte(),
    (0x20 | cc).to_byte(),
    (183).to_byte(),
  ]) +
  Bytes::from_array([0x00]) +
  Bytes::make(182, 0xFF)
}

///|
/// afc=11、用适配字段把负载缩短到 payload.length()（afl = 183 - payload.length()，≤ 182；flags 0，其余填充）——PSI 续段用
fn tpf_af11_pkt(pid : Int32, pusi : Bool, cc : Int32, payload : Bytes) -> Bytes {
  let b1 = (if pusi { 0x40 } else { 0 }) | ((pid >> 8) & 0x1F)
  let afl = 183 - payload.length()
  Bytes::from_array([
    0x47,
    b1.to_byte(),
    (pid & 0xFF).to_byte(),
    (0x30 | (cc & 0x0F)).to_byte(),
    afl.to_byte(),
  ]) +
  Bytes::from_array([0x00]) +
  Bytes::make(afl - 1, 0xFF) +
  payload
}

///|
fn tpf_video_pkts(insert~ : Bytes) -> Bytes {
  let sps = mkt_sps(num_units=1L, time_scale=20L)
  let video = tse_pes(
    0xE0,
    payload=tse_annexb([tse_sei(160), sps, b"\x68\xCE\x38\x80"]),
    len=0,
  )
  let pk : Array[Bytes] = [
    tst_null_packet(),
    tse_psi(0x0000, 0, tar_pat1()),
    tse_psi(0x0100, 0, tse_pmt_es()),
  ]
  for p in tpf_split_insert(0x101, video, insert_at=1, insert~) {
    pk.push(p)
  }
  tse_cat(pk)
}

///|
async test "fix1 适配字段结构·afc=10 长度必须 183：SPS 跨第 1/2 包，第 2 包前插 afc=10 长 182 → 结构不合规打断 → 不填；正常 afc=10 长 183 对照 → 照常续上" {
  let bad10 = @moodiainfo.probe(
    tse_reader(tpf_video_pkts(insert=tpf_afc10_182(0x101, 1))),
  )
  assert_eq(
    (tse_video(bad10, 0x101).width, tse_video(bad10, 0x101).height),
    (0, 0),
  )
  let ok10 = @moodiainfo.probe(
    tse_reader(tpf_video_pkts(insert=tpf_afc10_183(0x101, 1))),
  )
  assert_eq(
    (tse_video(ok10, 0x101).width, tse_video(ok10, 0x101).height),
    (64, 64),
  )
}

///|
async test "fix1 适配字段结构·afc=11 只许 0..182：SPS 跨第 1/2 包，第 2 包前插 afc=11 长 183（负载 0）→ 结构不合规打断 → 不填" {
  let bad11 = @moodiainfo.probe(
    tse_reader(tpf_video_pkts(insert=tpf_afc11_183(0x101, 1))),
  )
  assert_eq(
    (tse_video(bad11, 0x101).width, tse_video(bad11, 0x101).height),
    (0, 0),
  )
}

///|
/// 第 1 包 + 若干插入包 + 其余视频包（同计数重复用例的文件）
fn tpf_dup_file(
  first : Bytes,
  extra : Array[Bytes],
  parts : Array[Bytes],
) -> Bytes {
  let pk : Array[Bytes] = [
    tst_null_packet(),
    tse_psi(0x0000, 0, tar_pat1()),
    tse_psi(0x0100, 0, tse_pmt_es()),
    first,
  ]
  for e in extra {
    pk.push(e)
  }
  for i in 1..<parts.length() {
    pk.push(parts[i])
  }
  tse_cat(pk)
}

///|
async test "fix1 同计数重复·只容一次、PUSI 不同不算重复：SPS 跨第 1/2 包，第 2 包前原样重复第 1 包一次 → 照给；重复两次 → 第二次是冲突 → 不填；同计数同负载但 PUSI 不同 → 冲突 → 不填" {
  let sps = mkt_sps(num_units=1L, time_scale=20L)
  let video = tse_pes(
    0xE0,
    payload=tse_annexb([tse_sei(160), sps, b"\x68\xCE\x38\x80"]),
    len=0,
  )
  let parts = tse_split(0x101, video)
  assert_true(parts.length() >= 2)
  let first = parts[0]
  let first_nopusi = Bytes::from_array([
      first[0],
      (first[1].to_int() & 0xBF).to_byte(),
      first[2],
      first[3],
    ]) +
    first[4:].to_owned()
  let r1 = @moodiainfo.probe(tse_reader(tpf_dup_file(first, [first], parts)))
  assert_eq((tse_video(r1, 0x101).width, tse_video(r1, 0x101).height), (64, 64))
  let r2 = @moodiainfo.probe(
    tse_reader(tpf_dup_file(first, [first, first], parts)),
  )
  assert_eq((tse_video(r2, 0x101).width, tse_video(r2, 0x101).height), (0, 0))
  let r3 = @moodiainfo.probe(
    tse_reader(tpf_dup_file(first, [first_nopusi], parts)),
  )
  assert_eq((tse_video(r3, 0x101).width, tse_video(r3, 0x101).height), (0, 0))
}

///|
/// 单个 6 字节 AC-3 注册描述符跨两处切点（三个 PMT 包都用合法适配字段缩短负载）：PMT 节 prog_desc 空 → 注册描述符在节偏移 17–22；
/// 包 A（pusi）：pointer + S[0:18]（含注册第 1 字节 05）→ afl 164；包 B：S[18:21]（04 41 43）→ afl 180；包 C：S[21:]（2D 33 + CRC）→ afl 177
fn tpf_pmt_3cut(middle~ : Bool = true) -> Bytes {
  let sec = tar_pmt(program=1, version=0, pcr_pid=0x100, streams=[
    (0x81, 0x101, tar_reg_ac3()),
  ])
  // 节长 27（12 + 5 + 6 + 4），注册描述符在 17–22
  let pkts : Array[Bytes] = [
    tst_psi_packet(0x0000, 0, tar_pat1()),
    tpf_af11_pkt(0x0100, true, 0, b"\x00" + sec[0:18].to_owned()),
  ]
  if middle {
    pkts.push(tpf_af11_pkt(0x0100, false, 1, sec[18:21].to_owned()))
  }
  pkts.push(tpf_af11_pkt(0x0100, false, 2, sec[21:].to_owned()))
  while pkts.length() < 6 {
    pkts.push(tst_null_packet())
  }
  tse_cat(pkts)
}

///|
async test "fix1 注册横跨 3 包：6 字节注册用合法适配字段缩短、跨两处切点 → 仍出音频；PMT 4 包（PAT + 3）→ 头窗只到第 3 包，读一窗 → 读请求 3 次（16、512、376）；抽掉中间包 → 节作废（truncated 续段）、无轨、读请求不变" {
  let f = tpf_pmt_3cut()
  let rd = tse_reader(f)
  let r = @moodiainfo.probe(rd)
  assert_eq(r.tracks.length(), 1)
  trb_expect_audio(r.tracks[0], 0x101)
  assert_eq(rd.log.length(), 3)
  assert_eq(rd.log[0], (0L, 16, 16))
  assert_eq(rd.log[1], (0L, 512, 512))
  assert_eq(rd.log[2].0, 376L)
  // 中间包断流：包 C 成了无起始续段 → PMT 永远不齐
  let f2 = tpf_pmt_3cut(middle=false)
  let rd2 = tse_reader(f2)
  let r2 = @moodiainfo.probe(rd2)
  assert_eq(r2.tracks.length(), 0)
  assert_eq(rd2.log.length(), 3)
  let mut note = ""
  for t in r2.tags {
    if t.key == "psi_scan" {
      note = t.value
    }
  }
  assert_true(note.contains("truncated"), msg="psi_scan 实际 \{note}")
}

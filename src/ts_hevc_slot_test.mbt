///|
// ts_hevc1 槽位（黑盒，公开 probe）：新增 HEVC（kind 3）不得让 AVC / AC-3 / AAC 在 Y 里已可得的结果变差——
// HEVC 最低优先：池满时 AVC / AC-3 先让 HEVC 再让 AAC；AAC 池满只让 HEVC；HEVC 自己从不挤人。ts_es_max_streams = 16、各上限不改。
// 共享字节上限不变量（复核意见 ②，不走测试）：ts_es_total_cap = 16 × ts_es_buf_cap = 65536；单流先在 4096 封顶，当前流还在收时全池最多 15 × 4096 + 4095 = 65535，
// 总量分支在公开路径上到不了——本实现保留 Y 既有双上限原样（初版加的 ts_es_yield_hevc_buf 已去掉，快照 验证记录/20）。
// 助手复用 ts_hevc_test.mbt（th_pes / th_sps_plain64）、ts_adts_test.mbt（tad_avc_pes / tad_ac3_pes / tad_sc / tad_payload）、ts_es_test.mbt（tse_*）、ts_ac3reg_test.mbt（tar_*）。

///|
/// 某 PID 视频轨的 (w, h)；没有轨 (-1, -1)
fn ths_wh(r : @moodiainfo.Report, id : Int32) -> (Int32, Int32) {
  for t in r.tracks {
    match t {
      @moodiainfo.Track::Video(v) =>
        if v.id == id {
          return (v.width, v.height)
        }
      _ => ()
    }
  }
  (-1, -1)
}

///|
/// 包序：空包 → PAT → PMT（streams；PMT 节可能超一个包 → tst_section_packets 切包，30 初版用单包 tse_psi 致 bad_sync 是夹具错）→ 各段 PES
fn ths_build(
  streams : Array[(Int32, Int32, Bytes)],
  segs : Array[(Int32, Bytes)],
) -> Bytes {
  let pmt = tar_pmt(program=1, version=0, pcr_pid=0x100, streams~)
  let pkts : Array[Bytes] = [tst_null_packet(), tse_psi(0x0000, 0, tar_pat1())]
  let tail : Array[Bytes] = []
  for s in segs {
    for p in tse_split(s.0, s.1) {
      tail.push(p)
    }
  }
  tse_cat(pkts) + tst_section_packets(0x0100, 0, pmt) + tse_cat(tail)
}

///|
/// n 条 AAC 的 PMT 条目（PID 0x110 + i）与各条 PES（两帧 80 B，一包）
fn ths_aac(n : Int32) -> (Array[(Int32, Int32, Bytes)], Array[(Int32, Bytes)]) {
  let st : Array[(Int32, Int32, Bytes)] = []
  let segs : Array[(Int32, Bytes)] = []
  for i in 0..<n {
    st.push((0x0F, 0x110 + i, b""))
    segs.push((0x110 + i, tse_pes(0xC0, payload=tad_payload(frame_len=80))))
  }
  (st, segs)
}

///|
async test "ts_hevc1 槽位 (a)：16 条 AAC 已证占满 → HEVC 到 → 没槽留空；16 条 AAC 字段全在（与 Y 同）" {
  let (st, segs) = ths_aac(16)
  let streams = st.copy()
  streams.push((0x24, 0x102, b""))
  let s2 = segs.copy()
  s2.push((0x102, th_pes(th_sps_plain64())))
  let r = @moodiainfo.probe(tse_reader(ths_build(streams, s2)))
  assert_eq(r.tracks.length(), 17)
  assert_eq(ths_wh(r, 0x102), (0, 0))
  let mut got = 0
  for i in 0..<16 {
    if tad_sc(r, 0x110 + i) == "48000/2" {
      got = got + 1
    }
  }
  assert_eq(got, 16)
}

///|
async test "ts_hevc1 槽位 (b)：HEVC 先到已证 + 15 条 AAC 已证 = 16 → AVC 到 → 先让 HEVC 出局（AAC 15 条全在，与 Y 同），AVC 64×64" {
  let (st, segs) = ths_aac(15)
  let streams : Array[(Int32, Int32, Bytes)] = [
    (0x1B, 0x101, b""),
    (0x24, 0x102, b""),
  ]
  for s in st {
    streams.push(s)
  }
  let s2 : Array[(Int32, Bytes)] = [(0x102, th_pes(th_sps_plain64()))]
  for s in segs {
    s2.push(s)
  }
  s2.push((0x101, tad_avc_pes()))
  let r = @moodiainfo.probe(tse_reader(ths_build(streams, s2)))
  assert_eq(ths_wh(r, 0x101), (64, 64))
  assert_eq(ths_wh(r, 0x102), (0, 0))
  let mut got = 0
  for i in 0..<15 {
    if tad_sc(r, 0x110 + i) == "48000/2" {
      got = got + 1
    }
  }
  assert_eq(got, 15)
}

///|
async test "ts_hevc1 槽位 (c)：15 条 AC-3 已证 + HEVC 已证 = 16 → 第 16 条 AC-3 到 → 让 HEVC 出局，16 条 AC-3 全有数（与 Y 同）" {
  let streams : Array[(Int32, Int32, Bytes)] = [(0x24, 0x102, b"")]
  let segs : Array[(Int32, Bytes)] = [(0x102, th_pes(th_sps_plain64()))]
  for i in 0..<15 {
    streams.push((0x81, 0x140 + i, tar_reg_ac3()))
    segs.push((0x140 + i, tad_ac3_pes()))
  }
  streams.push((0x81, 0x120, tar_reg_ac3()))
  let s2 = segs.copy()
  s2.push((0x120, tad_ac3_pes()))
  let r = @moodiainfo.probe(tse_reader(ths_build(streams, s2)))
  assert_eq(tad_sc(r, 0x120), "48000/2")
  for i in 0..<15 {
    assert_eq(tad_sc(r, 0x140 + i), "48000/2")
  }
  assert_eq(ths_wh(r, 0x102), (0, 0))
}

///|
async test "ts_hevc1 槽位 (d)：HEVC 先到已证 → 16 条 AAC 到 → 第 16 条 AAC 让 HEVC 出局，16 条 AAC 全有数（与 Y 同），HEVC 留空" {
  let (st, segs) = ths_aac(16)
  let streams : Array[(Int32, Int32, Bytes)] = [(0x24, 0x102, b"")]
  for s in st {
    streams.push(s)
  }
  let s2 : Array[(Int32, Bytes)] = [(0x102, th_pes(th_sps_plain64()))]
  for s in segs {
    s2.push(s)
  }
  let r = @moodiainfo.probe(tse_reader(ths_build(streams, s2)))
  assert_eq(ths_wh(r, 0x102), (0, 0))
  let mut got = 0
  for i in 0..<16 {
    if tad_sc(r, 0x110 + i) == "48000/2" {
      got = got + 1
    }
  }
  assert_eq(got, 16)
}

///|
async test "ts_hevc1 槽位 (e)：16 条 HEVC 已证占满 → AC-3 到 → 让最早的一条 HEVC（0x110）出局，其余 15 条 HEVC 字段都在；AC-3 有数" {
  let streams : Array[(Int32, Int32, Bytes)] = [(0x81, 0x103, tar_reg_ac3())]
  let segs : Array[(Int32, Bytes)] = []
  for i in 0..<16 {
    streams.push((0x24, 0x110 + i, b""))
    segs.push((0x110 + i, th_pes(th_sps_plain64())))
  }
  let s2 = segs.copy()
  s2.push((0x103, tad_ac3_pes()))
  let r = @moodiainfo.probe(tse_reader(ths_build(streams, s2)))
  assert_eq(tad_sc(r, 0x103), "48000/2")
  assert_eq(ths_wh(r, 0x110), (0, 0))
  for i in 1..<16 {
    assert_eq(ths_wh(r, 0x110 + i), (64, 64))
  }
}

///|
async test "ts_hevc1 槽位 (f)：HEVC 池满时自己不挤人也不被挤出旧轨——16 条 HEVC 已证 + 第 17 条 HEVC → 第 17 条留空，前 16 条都在（上限不改）" {
  let streams : Array[(Int32, Int32, Bytes)] = []
  let segs : Array[(Int32, Bytes)] = []
  for i in 0..<16 {
    streams.push((0x24, 0x110 + i, b""))
    segs.push((0x110 + i, th_pes(th_sps_plain64())))
  }
  streams.push((0x24, 0x102, b""))
  let s2 = segs.copy()
  s2.push((0x102, th_pes(th_sps_crop10())))
  let r = @moodiainfo.probe(tse_reader(ths_build(streams, s2)))
  assert_eq(ths_wh(r, 0x102), (0, 0))
  for i in 0..<16 {
    assert_eq(ths_wh(r, 0x110 + i), (64, 64))
  }
}

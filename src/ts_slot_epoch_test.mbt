///|
// ts_slot_epoch_test.mbt — 黑盒（公开 probe + JSON）：PMT 换版撤回旧 PID 后，失效收集器不得占着 16 个活槽。
// 全部内存合成，不读媒体、不走文件系统；助手复用 ts_es_test（tse_psi / tse_split / tse_cat / tse_pes / tse_reader）、
// ts_ac3reg_test（tar_pat1 / tar_pmt / tar_reg_ac3）、ts_epoch_test（te_pat2）、ts_adts_test（tad_avc_pes / tad_ac3_pes /
// tad_payload / tad_sc）、ts_hevc_test（th_pes / th_sps_plain64）、ts_mpa_test（tmp_pes / tmp_payload / tmp_m1_l3_32k_32k /
// tmp_m2_l3_16k_8k）、ts_mpeg2video_test（tmg_pes / tmg_es）、ts_hevc_slot_test（ths_wh）、ts_test（tst_null_packet / tst_m2ts）。
// 口径：被撤回的 PID（不在任何当前节目里）→ 收集器让出槽位，但该 PID 记入禁采名单——之后再次出现也不靠回收重采；
// 仍在当前节目、只是版本变了的 PID → 收集器作废（旧值撤回）且不重采（同 PID 跨版本不重采）；
// 16 槽、每流 4096、总负载 65536、读取预算与让位优先级全部不变。整文件补空包到恰 64 包（读窗 = 文件尾 → 真 EOF，无界 PES 收尾）。

///|
/// 旧版 16 条：AVC 0x110–0x117（8）、AC-3 0x118–0x11B（4）、AAC 0x11C–0x11F（4）
fn tse_old16() -> (Array[(Int32, Int32, Bytes)], Array[Bytes]) {
  let st : Array[(Int32, Int32, Bytes)] = []
  let pk : Array[Bytes] = []
  let mut i = 0
  while i < 8 {
    st.push((0x1B, 0x110 + i, b""))
    for p in tse_split(0x110 + i, tad_avc_pes()) {
      pk.push(p)
    }
    i = i + 1
  }
  i = 0
  while i < 4 {
    st.push((0x81, 0x118 + i, tar_reg_ac3()))
    for p in tse_split(0x118 + i, tad_ac3_pes()) {
      pk.push(p)
    }
    i = i + 1
  }
  i = 0
  while i < 4 {
    st.push((0x0F, 0x11C + i, b""))
    for
      p in tse_split(
        0x11C + i,
        tse_pes(0xC0, payload=tad_payload(frame_len=80)),
      ) {
      pk.push(p)
    }
    i = i + 1
  }
  (st, pk)
}

///|
/// 新版 7 条：AVC 0x200 / AC-3 0x201 / AAC 0x202 / HEVC 0x203 / MPEG-1 音频 0x204 / MPEG-2 音频 0x205 / MPEG-2 视频 0x206
fn tse_new7() -> (Array[(Int32, Int32, Bytes)], Array[Bytes]) {
  let st : Array[(Int32, Int32, Bytes)] = [
    (0x1B, 0x200, b""),
    (0x81, 0x201, tar_reg_ac3()),
    (0x0F, 0x202, b""),
    (0x24, 0x203, b""),
    (0x03, 0x204, b""),
    (0x04, 0x205, b""),
    (0x02, 0x206, b""),
  ]
  let pk : Array[Bytes] = []
  let pes : Array[Bytes] = [
    tad_avc_pes(),
    tad_ac3_pes(),
    tse_pes(0xC0, payload=tad_payload(frame_len=80)),
    th_pes(th_sps_plain64()),
    tmp_pes(tmp_payload(tmp_m1_l3_32k_32k(), 2)),
    tmp_pes(tmp_payload(tmp_m2_l3_16k_8k(), 2)),
    tmg_pes(tmg_es(720, 576, tail=0)),
  ]
  let mut i = 0
  while i < 7 {
    for p in tse_split(st[i].1, pes[i]) {
      pk.push(p)
    }
    i = i + 1
  }
  (st, pk)
}

///|
/// 拼文件并补空包到恰 64 包（读窗 64 包 = 文件尾 → 真 EOF）
fn tse_pad64(pkts : Array[Bytes]) -> Bytes raise {
  let all = pkts.copy()
  while all.length() < 64 {
    all.push(tst_null_packet())
  }
  assert_eq(all.length(), 64)
  tse_cat(all)
}

///|
/// 某视频 PID 的 "WxH"（没有轨 = "-1x-1"）
fn tse_wh(r : @moodiainfo.Report, pid : Int32) -> String {
  let (w, h) = ths_wh(r, pid)
  "\{w}x\{h}"
}

///|
/// 换轨文件：空包 → PAT → PMT v0（旧）→ 旧 PES → PMT v1（新）→ 新 PES → 补空包到 64 包
fn tse_switch_file(
  old_st : Array[(Int32, Int32, Bytes)],
  old_pk : Array[Bytes],
  new_st : Array[(Int32, Int32, Bytes)],
  new_pk : Array[Bytes],
) -> Bytes raise {
  let all : Array[Bytes] = [
    tst_null_packet(),
    tse_psi(0x0000, 0, tar_pat1()),
    tse_psi(
      0x0100,
      0,
      tar_pmt(program=1, version=0, pcr_pid=0x100, streams=old_st),
    ),
  ]
  for p in old_pk {
    all.push(p)
  }
  all.push(
    tse_psi(
      0x0100,
      1,
      tar_pmt(program=1, version=1, pcr_pid=0x100, streams=new_st),
    ),
  )
  for p in new_pk {
    all.push(p)
  }
  tse_pad64(all)
}

///|
/// 轨的 JSON 文本（逐轨）
fn tse_track_json(r : @moodiainfo.Report, i : Int32) -> String {
  r.tracks[i].to_json().stringify()
}

///|
/// 轨的 PID 序列
fn tse_pids(r : @moodiainfo.Report) -> String {
  let mut out = ""
  for t in r.tracks {
    match t {
      @moodiainfo.Track::Video(v) => out = out + " " + v.id.to_string()
      @moodiainfo.Track::Audio(a) => out = out + " " + a.id.to_string()
      _ => out = out + " ?"
    }
  }
  out
}

///|
/// 某标签值（没有 = ""）
fn tse_tag(r : @moodiainfo.Report, key : String) -> String {
  for t in r.tags {
    if t.key == key {
      return t.value
    }
  }
  ""
}

///|
/// 短读 reader：每次最多给 cap 字节（at 超出数据 → 空）
struct TseShortReader {
  data : Bytes
  cap : Int32
  mut calls : Int32
  log : Array[(Int64, Int32, Int32)]
}

///|
impl @moodiainfo.Reader for TseShortReader with fn length(self : TseShortReader) -> Int64 raise @moodiainfo.ReaderError {
  self.data.length().to_int64()
}

///|
impl @moodiainfo.Reader for TseShortReader with fn read(
  self : TseShortReader,
  at~ : Int64,
  len~ : Int32,
) -> Bytes raise @moodiainfo.ReaderError {
  self.calls = self.calls + 1
  let n = @moodiainfo.readable_count(
    length=self.data.length().to_int64(),
    at~,
    len~,
  )
  let give = if n > self.cap { self.cap } else { n }
  self.log.push((at, len, give))
  self.data[at.to_int():(at + give.to_int64()).to_int()].to_owned()
}

///|
/// Io reader：at ≥ fail_from 抛 Io
struct TseIoReader {
  data : Bytes
  fail_from : Int64
  mut calls : Int32
}

///|
impl @moodiainfo.Reader for TseIoReader with fn length(self : TseIoReader) -> Int64 raise @moodiainfo.ReaderError {
  self.data.length().to_int64()
}

///|
impl @moodiainfo.Reader for TseIoReader with fn read(
  self : TseIoReader,
  at~ : Int64,
  len~ : Int32,
) -> Bytes raise @moodiainfo.ReaderError {
  self.calls = self.calls + 1
  if at >= self.fail_from {
    raise @moodiainfo.ReaderError::Io(
      source="ts_slot_epoch fixture: window io error",
    )
  }
  let n = @moodiainfo.readable_count(
    length=self.data.length().to_int64(),
    at~,
    len~,
  )
  self.data[at.to_int():(at + n.to_int64()).to_int()].to_owned()
}

///|
async test "tsl1）换轨主例：PMT v0 列满 16 条（AVC 8 / AC-3 4 / AAC 4 各带有效 PES）→ v1 撤回全部、换 7 条新 PID 各带有效 PES → 与 v1 直接列 7 轨的文件逐轨 JSON 同字节；AVC 尺寸、AC-3 / AAC 采样率声道、HEVC 尺寸、MPEG-1 / 2 音频参数、MPEG-2 视频尺寸都读到；旧 PID 不再出轨" {
  let (old_st, old_pk) = tse_old16()
  let (new_st, new_pk) = tse_new7()
  let f = tse_switch_file(old_st, old_pk, new_st, new_pk)
  let r = @moodiainfo.probe(tse_reader(f))
  println(
    "TSL1 pids=\{tse_pids(r)} avc=\{tse_wh(r, 0x200)} ac3=\{tad_sc(r, 0x201)} aac=\{tad_sc(r, 0x202)} hevc=\{tse_wh(r, 0x203)} mpa1=\{tad_sc(r, 0x204)} mpa2=\{tad_sc(r, 0x205)} m2v=\{tse_wh(r, 0x206)} bytes=\{f.length()}",
  )
  assert_eq(r.tracks.length(), 7, msg="只出当前 PMT 的 7 条")
  assert_eq(
    tse_pids(r),
    " 512 513 514 515 516 517 518",
    msg="PID 与轨序 = PMT v1 顺序 0x200..0x206",
  )
  assert_true(ths_wh(r, 0x200).0 > 0, msg="AVC 尺寸读到")
  assert_eq(tad_sc(r, 0x201), "48000/2", msg="AC-3 48 kHz / 2 声道")
  assert_eq(tad_sc(r, 0x202), "48000/2", msg="AAC 48 kHz / 2 声道")
  assert_eq(ths_wh(r, 0x203), (64, 64), msg="HEVC 64×64")
  assert_eq(tad_sc(r, 0x204), "32000/2", msg="MPEG-1 音频 32 kHz / 2 声道")
  assert_eq(tad_sc(r, 0x205), "16000/2", msg="MPEG-2 音频 16 kHz / 2 声道")
  assert_eq(ths_wh(r, 0x206), (720, 576), msg="MPEG-2 视频 720×576")
  // 对照：v1 直接列 7 轨（同字节 PMT、同字节 PES）
  let ctl_pkts : Array[Bytes] = [
    tst_null_packet(),
    tse_psi(0x0000, 0, tar_pat1()),
    tse_psi(
      0x0100,
      1,
      tar_pmt(program=1, version=1, pcr_pid=0x100, streams=new_st),
    ),
  ]
  for p in new_pk {
    ctl_pkts.push(p)
  }
  let rc = @moodiainfo.probe(tse_reader(tse_pad64(ctl_pkts)))
  assert_eq(rc.tracks.length(), 7)
  let mut i = 0
  while i < 7 {
    assert_eq(
      tse_track_json(r, i),
      tse_track_json(rc, i),
      msg="轨 \{i} JSON 与直接列轨同字节",
    )
    i = i + 1
  }
}

///|
async test "tsl2）M2TS（192 字节包）同一换轨文件 → 轨与 188 字节版逐轨 JSON 同字节" {
  let (old_st, old_pk) = tse_old16()
  let (new_st, new_pk) = tse_new7()
  let f188 = tse_switch_file(old_st, old_pk, new_st, new_pk)
  let r188 = @moodiainfo.probe(tse_reader(f188))
  let r192 = @moodiainfo.probe(tse_reader(tst_m2ts(f188)))
  println(
    "TSL2 pids192=\{tse_pids(r192)} avc=\{tse_wh(r192, 0x200)} m2v=\{tse_wh(r192, 0x206)}",
  )
  assert_eq(r192.tracks.length(), r188.tracks.length())
  let mut i = 0
  while i < r188.tracks.length() {
    assert_eq(tse_track_json(r192, i), tse_track_json(r188, i))
    i = i + 1
  }
}

///|
async test "tsl3）同 PID 跨版本不重采、旧值撤回：v0 列 0x110 AVC（PES 已证尺寸）→ v1 仍列 0x110 → 再给 PES → 0x110 尺寸留空（旧值撤回、不重采）；对照：v1 直接列 0x110 + 同 PES 有尺寸" {
  let st : Array[(Int32, Int32, Bytes)] = [(0x1B, 0x110, b"")]
  let f = tse_switch_file(
    st,
    tse_split(0x110, tad_avc_pes()),
    st,
    tse_split(0x110, tad_avc_pes()),
  )
  let r = @moodiainfo.probe(tse_reader(f))
  let ctl_pkts : Array[Bytes] = [
    tst_null_packet(),
    tse_psi(0x0000, 0, tar_pat1()),
    tse_psi(0x0100, 1, tar_pmt(program=1, version=1, pcr_pid=0x100, streams=st)),
  ]
  for p in tse_split(0x110, tad_avc_pes()) {
    ctl_pkts.push(p)
  }
  let rc = @moodiainfo.probe(tse_reader(tse_pad64(ctl_pkts)))
  println(
    "TSL3 kept-over-version avc=\{tse_wh(r, 0x110)} direct avc=\{tse_wh(rc, 0x110)}",
  )
  assert_true(ths_wh(rc, 0x110).0 > 0, msg="对照：直接列轨有尺寸")
  assert_eq(r.tracks.length(), 1)
  assert_eq(
    ths_wh(r, 0x110),
    (0, 0),
    msg="同 PID 跨版本：旧值撤回、不重采",
  )
}

///|
async test "tsl4）换出后再出现不得靠回收绕过禁采：v0 列 0x110 AVC（PES）→ v1 撤回、换 7 条新（PES）→ v2 又列回 0x110（PES，且再给 0x200 PES）→ 版本变流表换新：8 条字段都撤回；0x110 不靠回收重采、0x200 同 PID 跨版本不重采；总轨数 8" {
  let (new_st, new_pk) = tse_new7()
  let one : Array[(Int32, Int32, Bytes)] = [(0x1B, 0x110, b"")]
  let all : Array[Bytes] = [tst_null_packet(), tse_psi(0x0000, 0, tar_pat1())]
  all.push(
    tse_psi(
      0x0100,
      0,
      tar_pmt(program=1, version=0, pcr_pid=0x100, streams=one),
    ),
  )
  for p in tse_split(0x110, tad_avc_pes()) {
    all.push(p)
  }
  all.push(
    tse_psi(
      0x0100,
      1,
      tar_pmt(program=1, version=1, pcr_pid=0x100, streams=new_st),
    ),
  )
  for p in new_pk {
    all.push(p)
  }
  let both = new_st.copy()
  both.push((0x1B, 0x110, b""))
  all.push(
    tse_psi(
      0x0100,
      2,
      tar_pmt(program=1, version=2, pcr_pid=0x100, streams=both),
    ),
  )
  for p in tse_split(0x110, tad_avc_pes()) {
    all.push(p)
  }
  for p in tse_split(0x200, tad_avc_pes()) {
    all.push(p)
  }
  let r = @moodiainfo.probe(tse_reader(tse_pad64(all)))
  println(
    "TSL4 pids=\{tse_pids(r)} avc0x110=\{tse_wh(r, 0x110)} new_avc=\{tse_wh(r, 0x200)} m2v=\{tse_wh(r, 0x206)}",
  )
  assert_eq(r.tracks.length(), 8)
  assert_eq(
    tse_pids(r),
    " 512 513 514 515 516 517 518 272",
    msg="v2 顺序：7 新 + 列回的 0x110",
  )
  assert_eq(
    ths_wh(r, 0x110),
    (0, 0),
    msg="换出后再出现：不靠回收重采",
  )
  assert_eq(
    ths_wh(r, 0x200),
    (0, 0),
    msg="版本变 → 流表换新、同 PID 不重采",
  )
  assert_eq(ths_wh(r, 0x206), (0, 0), msg="版本变 → 旧值撤回")
}

///|
async test "tsl5）16 活槽遇第 17 条维持原优先级：v1 列 16 条新 AAC（各带 PES）+ AVC 到 → AVC 按原序让最早一条 AAC 出局、自己读到尺寸；其余 15 条 AAC 48000/2、被让的那条留空" {
  let (old_st, old_pk) = tse_old16()
  let st16 : Array[(Int32, Int32, Bytes)] = []
  let pk16 : Array[Bytes] = []
  let mut i = 0
  while i < 16 {
    st16.push((0x0F, 0x300 + i, b""))
    for
      p in tse_split(
        0x300 + i,
        tse_pes(0xC0, payload=tad_payload(frame_len=80)),
      ) {
      pk16.push(p)
    }
    i = i + 1
  }
  let st17 = st16.copy()
  st17.push((0x1B, 0x310, b""))
  let pk17 = pk16.copy()
  for p in tse_split(0x310, tad_avc_pes()) {
    pk17.push(p)
  }
  let f = tse_switch_file(old_st, old_pk, st17, pk17)
  let r = @moodiainfo.probe(tse_reader(f))
  let mut got = 0
  let mut lost = ""
  i = 0
  while i < 16 {
    if tad_sc(r, 0x300 + i) == "48000/2" {
      got = got + 1
    } else {
      lost = lost + " " + (0x300 + i).to_string()
    }
    i = i + 1
  }
  println("TSL5 aac_ok=\{got} lost=\{lost} avc=\{tse_wh(r, 0x310)}")
  assert_eq(r.tracks.length(), 17)
  assert_true(ths_wh(r, 0x310).0 > 0, msg="第 17 条 AVC 挤进一个槽")
  assert_eq(got, 15, msg="被让位的恰一条")
  assert_eq(lost, " 768", msg="同类取最早一条（0x300）")
}

///|
async test "tsl6）多节目保留活槽：节目 1 v0 列 8 条 AVC、节目 2 列 8 条 AVC（16 活、都已证）→ 节目 1 v1 撤回 8 条换 8 条 AC-3 → 节目 2 的 8 条尺寸保留、节目 1 的 8 条 AC-3 都 48000/2" {
  let st8 : Array[(Int32, Int32, Bytes)] = []
  let pk8 : Array[Bytes] = []
  let mut i = 0
  while i < 8 {
    st8.push((0x1B, 0x110 + i, b""))
    for p in tse_split(0x110 + i, tad_avc_pes()) {
      pk8.push(p)
    }
    i = i + 1
  }
  let st8b : Array[(Int32, Int32, Bytes)] = []
  let pk8b : Array[Bytes] = []
  i = 0
  while i < 8 {
    st8b.push((0x1B, 0x210 + i, b""))
    for p in tse_split(0x210 + i, tad_avc_pes()) {
      pk8b.push(p)
    }
    i = i + 1
  }
  let ac8 : Array[(Int32, Int32, Bytes)] = []
  let pkac : Array[Bytes] = []
  i = 0
  while i < 8 {
    ac8.push((0x81, 0x180 + i, tar_reg_ac3()))
    for p in tse_split(0x180 + i, tad_ac3_pes()) {
      pkac.push(p)
    }
    i = i + 1
  }
  let all : Array[Bytes] = [tst_null_packet(), tse_psi(0x0000, 0, te_pat2())]
  all.push(
    tse_psi(
      0x0100,
      0,
      tar_pmt(program=1, version=0, pcr_pid=0x100, streams=st8),
    ),
  )
  all.push(
    tse_psi(
      0x0200,
      0,
      tar_pmt(program=2, version=0, pcr_pid=0x200, streams=st8b),
    ),
  )
  for p in pk8 {
    all.push(p)
  }
  for p in pk8b {
    all.push(p)
  }
  all.push(
    tse_psi(
      0x0100,
      1,
      tar_pmt(program=1, version=1, pcr_pid=0x100, streams=ac8),
    ),
  )
  for p in pkac {
    all.push(p)
  }
  let r = @moodiainfo.probe(tse_reader(tse_pad64(all)))
  let mut keep = 0
  i = 0
  while i < 8 {
    if ths_wh(r, 0x210 + i).0 > 0 {
      keep = keep + 1
    }
    i = i + 1
  }
  let mut ac = 0
  i = 0
  while i < 8 {
    if tad_sc(r, 0x180 + i) == "48000/2" {
      ac = ac + 1
    }
    i = i + 1
  }
  println(
    "TSL6 prog2_avc_kept=\{keep} prog1_ac3_ok=\{ac} tracks=\{r.tracks.length()}",
  )
  assert_eq(r.tracks.length(), 16)
  assert_eq(keep, 8, msg="节目 2 的活槽不被撤回波及")
  assert_eq(ac, 8, msg="节目 1 的新 AC-3 都读到")
}

///|
async test "tsl7）请求序列 / 短读：整读 reader 请求 = 0:16 → 0:512 → 376:11656（头 16 + 首窗 2 包 + 其余 62 包，换轨不加读）；短读（每次最多 1000 字节）第三窗只得 1000 → PSI 齐后仍继续按窗口读到文件尾（载荷事实要有界扫到尾）、不崩不乱" {
  let (old_st, old_pk) = tse_old16()
  let (new_st, new_pk) = tse_new7()
  let f = tse_switch_file(old_st, old_pk, new_st, new_pk)
  let rd = tse_reader(f)
  let r = @moodiainfo.probe(rd)
  let rs : TseShortReader = { data: f, cap: 1000, calls: 0, log: [], }
  let r2 = @moodiainfo.probe(rs)
  println(
    "TSL7 full_calls=\{rd.log.length()} first=\{rd.log[0].0}:\{rd.log[0].1} short_calls=\{rs.calls} tracks=\{r.tracks.length()}/\{r2.tracks.length()}",
  )
  let mut seq = "TSL7REQ"
  let mut k = 0
  while k < rd.log.length() {
    seq = seq + " \{rd.log[k].0}:\{rd.log[k].1}:\{rd.log[k].2}"
    k = k + 1
  }
  let mut seq2 = "TSL7REQ-SHORT"
  k = 0
  while k < rs.log.length() {
    seq2 = seq2 + " \{rs.log[k].0}:\{rs.log[k].1}:\{rs.log[k].2}"
    k = k + 1
  }
  println(seq)
  println(seq2)
  println(
    "TSL7 psi_scan_full=\{tse_tag(r, "psi_scan")} psi_scan_short=\{tse_tag(r2, "psi_scan")} pids_short=\{tse_pids(r2)}",
  )
  assert_eq(r.tracks.length(), 7, msg="整读：换轨后的 7 条")
  assert_eq(
    rd.log.length(),
    3,
    msg="头 16 + 首窗 512 + 其余 62 包，换轨不加读",
  )
  assert_eq(rd.log[0], (0L, 16, 16))
  assert_eq(rd.log[1], (0L, 512, 512))
  assert_eq(rd.log[2], (376L, 11656, 11656))
  // 短读（每次最多 1000 字节）：PSI 收齐后仍有本质流要统计载荷 → 继续按窗口读到文件尾（每次只拿 1000，按整包前进 940）；
  // 到尾即停（短读不再是中止条件）；轨照出
  assert_eq(rs.log.length(), 15)
  assert_eq(rs.log[2], (376L, 11656, 1000))
  // 64 包 12032 字节：第 15 次读的尾恰是文件尾
  assert_eq(rs.log[14].0 + rs.log[14].2.to_int64(), 12032L)
  // 短读也读到尾 → 与整读同一份结果（换轨后的 7 条）
  assert_eq(r2.tracks.length(), 7, msg="短读读到尾：换轨后的 7 条")
  assert_eq(tse_pids(r2), tse_pids(r))
}

///|
async test "tsl8）Io：第三个读（376 起、其余 62 包）抛 Io → probe 原样抛 ReaderError::Io（不吞、不出半截轨）；前两次读正常" {
  let (old_st, old_pk) = tse_old16()
  let (new_st, new_pk) = tse_new7()
  let f = tse_switch_file(old_st, old_pk, new_st, new_pk)
  let rd : TseIoReader = { data: f, fail_from: 376L, calls: 0, }
  try {
    ignore(@moodiainfo.probe(rd))
    fail("expected Io")
  } catch {
    @moodiainfo.ReaderError::Io(source~) =>
      assert_eq(source, "ts_slot_epoch fixture: window io error")
    _ => fail("expected Io")
  }
  println("TSL8 io_calls=\{rd.calls}")
  assert_eq(rd.calls, 3)
}

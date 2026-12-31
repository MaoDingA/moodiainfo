///|
// MPEG-2 PS 黑盒测试（ps1）：经公开 probe 到 Report / JSON。夹具字节全部手排（ITU-T H.222.0 (10/2014) 正文，行号按
// psspec1/验证记录/spec/h222_201410.txt）：pack 头按 Table 2-39 逐位手写（行 4431–4453：14 字节固定 + 填充；marker 掩码
// 1 起算 byte5/7/9 = 0x04、byte10 = 0x01、byte13 = 0x03；program_mux_rate = byte11<<14 | byte12<<6 | byte13>>2，行 4471–4472）；
// 系统头按 Table 2-40（4487–4519；reserved 7 位全 1，4619–4620）；PSM 按 Table 2-41（4682–4718；map_stream_id 0xBC，4728；
// 长度 ≤ 1018，4730；stream_type 0x05 禁用，4747–4748）；PES 头按 Table 2-21（2737–2787；PTS_DTS_flags '01' 禁用，3040）。
// PSM 的 CRC_32/MPEG-2（Annex A，10723–10737）由 验证记录/tools/ps_crc.mbtx 独立算好写死，不调包内任何常量 / 函数。
// 受控 Reader 记录每次读取；稀疏 Reader 造 2^40 大小文件、空隙只给 1 字节零。

///|
fn pst_hex(hex : String) -> Bytes {
  let out : Array[Byte] = []
  let mut i = 0
  while i + 1 < hex.length() {
    let hi = hex[i].to_int()
    let lo = hex[i + 1].to_int()
    // 大小写十六进制都认（字面量是大写）
    let hv = if hi >= 'a'.to_int() {
      hi - 'a'.to_int() + 10
    } else if hi >= 'A'.to_int() {
      hi - 'A'.to_int() + 10
    } else {
      hi - '0'.to_int()
    }
    let lv = if lo >= 'a'.to_int() {
      lo - 'a'.to_int() + 10
    } else if lo >= 'A'.to_int() {
      lo - 'A'.to_int() + 10
    } else {
      lo - '0'.to_int()
    }
    out.push((hv * 16 + lv).to_byte())
    i = i + 2
  }
  Bytes::from_array(out)
}

///|
/// pack 头（Table 2-39）：SCR 0 / SCR_ext 0；`rate_hex` 是第 11–13 字节（第 13 字节低 2 位 marker '11'）；
/// 第 14 字节 reserved 5 位全 1（2.1.64 行 967–969）+ pack_stuffing_length；填充字节 0xFF（4477）
fn pst_pack(rate_hex : String, stuffing : Int32) -> Bytes {
  pst_hex("000001BA440004000401" + rate_hex) +
  Bytes::from_array([(0xF8 | (stuffing & 0x07)).to_byte()]) +
  Bytes::make(stuffing, 0xFF)
}

///|
/// 系统头（Table 2-40）：rate_bound 64（50 B/s 单位，行 4452–4453 同口径）、第 10 字节 0x04 = audio_bound 1 / fixed 0 / CSPS 0、
/// 第 11 字节 0x21 = audio_lock 0 / video_lock 0 / marker 1 / video_bound 1、第 12 字节 0x7F = packet_rate_restriction 0 / reserved 1111111；条目各 3 字节
fn pst_sys(entries : Bytes) -> Bytes {
  let len = 6 + entries.length()
  pst_hex("000001BB") +
  Bytes::from_array([(len >> 8).to_byte(), (len & 0xFF).to_byte()]) +
  pst_hex("80008104217F") +
  entries
}

///|
/// 系统头条目：音频 0xC0（scale 0、size 32×128 B）+ 视频 0xE0（scale 1、size 40×1024 B）
fn pst_sys_entries_a() -> Bytes {
  pst_hex("C0C020E0E028")
}

///|
/// 系统头条目：只列视频 0xE0（与 a 不同，用于「重复系统头不一致」）
fn pst_sys_entries_b() -> Bytes {
  pst_hex("E0E028")
}

///|
/// PSM v0：0x02 → 0xE0、0x03 → 0xC0（第 7 字节 0xA0 = current_next 1、single_ext 0、reserved 1、version 0；
/// 第 8 字节 0xFF = reserved 7 个 1 + marker 1；2.1.64 保留位全 1）
fn pst_psm_a() -> Bytes {
  pst_hex("000001BC0012A0FF0000000802E0000003C00000588CC3BF")
}

///|
/// PSM v1：0x02 → 0xE0、0x04 → 0xC0（版本切换，0xC0 类型变）
fn pst_psm_b() -> Bytes {
  pst_hex("000001BC0012A1FF0000000802E0000004C0000003F9F315")
}

///|
/// PSM v0 但 0x05 → 0xC0（禁用类型，4747–4748）
fn pst_psm_c() -> Bytes {
  pst_hex("000001BC0012A0FF0000000802E0000005C000009863A763")
}

///|
/// PSM v0：只列视频 0x02 → 0xE0
fn pst_psm_d() -> Bytes {
  pst_hex("000001BC000EA0FF0000000402E000009A443D7B")
}

///|
/// PSM v0：音频条目带 ISO 639 语言描述符（0x0A len 4 = "eng" + audio_type 0，描述符 6 字节 → info_length 6；es_map_length 14；总长 0x18）
fn pst_psm_e() -> Bytes {
  pst_hex("000001BC0018A0FF0000000E02E0000003C000060A04656E670098664E36")
}

///|
/// PSM v0：视频 + 扩展流 0xFD 条目（single_ext 0 → 伪描述符 01 01 80）
fn pst_psm_f() -> Bytes {
  pst_hex("000001BC0015A0FF0000000B02E0000006FD000301018098985BBC")
}

///|
/// PSM v0：视频条目带注册描述符（0x05，AC-3；描述符 6 字节 → info_length 6）
fn pst_psm_g() -> Bytes {
  pst_hex("000001BC0018A0FF0000000E02E00006050441432D3303C00000C9F4ADCD")
}

///|
/// PSM v0 但内容与 a 不同（0x04 → 0xC0）：同版不同内容 = 冲突
fn pst_psm_h() -> Bytes {
  pst_hex("000001BC0012A0FF0000000802E0000004C00000440E3DD4")
}

///|
/// PSM current_next 0（未生效，4733–4735）：不套用到当前 PES
fn pst_psm_not_current() -> Bytes {
  pst_hex("000001BC001220FF0000000802E0000003C00000360B3306")
}

///|
/// PSM 带 program_stream_info 注册描述符（info_length 6 = 05 04 "AC-3"；es_map_length 8；总长 0x18、整包 30 字节）
fn pst_psm_info_desc() -> Bytes {
  pst_hex("000001BC0018A0FF0006050441432D33000802E0000003C00000FFAF9964")
}

///|
/// PES：起始码 + stream_id + 长度 + 体（体 = 头 + 载荷）
fn pst_pes(sid : String, body : Bytes) -> Bytes {
  let len = body.length()
  pst_hex("000001" + sid) +
  Bytes::from_array([(len >> 8).to_byte(), (len & 0xFF).to_byte()]) +
  body
}

///|
/// 视频 PES（0xE0）：只带 PTS（PTS_DTS_flags '10' = 第 2 字节 0x80、PTS 0、marker 全 1），载荷 4 字节含伪同步 00 00 01 B3
fn pst_pes_e0_pts() -> Bytes {
  pst_pes("E0", pst_hex("8080052100010001000001B3"))
}

///|
/// 音频 PES（0xC0）：无时间戳，载荷 6 字节
fn pst_pes_c0() -> Bytes {
  pst_pes("C0", pst_hex("800000FFFFFFFFFFFF"))
}

///|
/// 基本正例：pack（速率 64 → 第 12 字节非零）+ 系统头 + PSM a + PES E0 / C00 + pack + PES E0 / C00 + 终止码 B9
fn pst_file_basic() -> Bytes {
  pst_pack("000103", 0) +
  pst_sys(pst_sys_entries_a()) +
  pst_psm_a() +
  pst_pes_e0_pts() +
  pst_pes_c0() +
  pst_pack("000103", 0) +
  pst_pes_e0_pts() +
  pst_pes_c0() +
  pst_hex("000001B9")
}

///|
/// 基本正例但去掉终止码（文件在最后一个 PES 后截止）
fn pst_file_basic_no_end() -> Bytes {
  pst_pack("000103", 0) +
  pst_sys(pst_sys_entries_a()) +
  pst_psm_a() +
  pst_pes_e0_pts() +
  pst_pes_c0() +
  pst_hex("000001B9")[0:0].to_owned()
}

///|
/// 只有 pack 头候选（14 字节）：不是完整流
fn pst_file_head_only() -> Bytes {
  pst_pack("000103", 0)
}

///|
/// 受控 Reader：记录每次读取的 (at, len) 与实际给出量；fail_from 起抛 I/O 错
struct PstReader {
  data : Bytes
  mut calls : Int32
  mut bytes : Int64
  mut fail_from : Int64
  reqs : Array[(Int64, Int32)]
}

///|
impl @moodiainfo.Reader for PstReader with fn length(self : PstReader) -> Int64 raise @moodiainfo.ReaderError {
  self.data.length().to_int64()
}

///|
impl @moodiainfo.Reader for PstReader with fn read(
  self : PstReader,
  at~ : Int64,
  len~ : Int32,
) -> Bytes raise @moodiainfo.ReaderError {
  if self.fail_from >= 0L && at >= self.fail_from {
    raise @moodiainfo.ReaderError::Io(source="pst fixture: io error")
  }
  self.calls = self.calls + 1
  self.reqs.push((at, len))
  let n = self.data.length().to_int64()
  if at >= n {
    return b""
  }
  let stop = if at + len.to_int64() > n { n } else { at + len.to_int64() }
  self.bytes = self.bytes + (stop - at)
  self.data[at.to_int():stop.to_int()].to_owned()
}

///|
fn pst_reader(data : Bytes) -> PstReader {
  { data, calls: 0, bytes: 0L, fail_from: -1L, reqs: [], }
}

///|
/// 稀疏 Reader：只有 prefix 是真实数据，其后全是空隙（每次只给 1 字节零、不分配）；文件大小 2^40
struct PstSparseReader {
  prefix : Bytes
  mut calls : Int32
  mut gap_bytes : Int64
  mut max_len : Int32
}

///|
impl @moodiainfo.Reader for PstSparseReader with fn length(
  self : PstSparseReader,
) -> Int64 raise @moodiainfo.ReaderError {
  ignore(self)
  1099511627776L
}

///|
impl @moodiainfo.Reader for PstSparseReader with fn read(
  self : PstSparseReader,
  at~ : Int64,
  len~ : Int32,
) -> Bytes raise @moodiainfo.ReaderError {
  self.calls = self.calls + 1
  if len > self.max_len {
    self.max_len = len
  }
  let n = self.prefix.length().to_int64()
  if at >= n {
    self.gap_bytes = self.gap_bytes + 1L
    b"\x00"
  } else {
    let stop = if at + len.to_int64() > n { n } else { at + len.to_int64() }
    self.prefix[at.to_int():stop.to_int()].to_owned()
  }
}

///|
fn pst_sparse(prefix : Bytes) -> PstSparseReader {
  { prefix, calls: 0, gap_bytes: 0L, max_len: 0, }
}

///|
/// 按键取标签值（同名多条取最后一条）
fn pst_tag(r : @moodiainfo.Report, key : String) -> String? {
  let mut out : String? = None
  for t in r.tags {
    if t.key == key {
      out = Some(t.value)
    }
  }
  out
}

///|
/// 轨的 (种类, id, codec, codec_id, language)
fn pst_track_summary(
  t : @moodiainfo.Track,
) -> (String, Int32, String?, String?, String?) raise {
  match t {
    @moodiainfo.Track::Video(v) =>
      ("video", v.id, v.codec, v.codec_id, v.language)
    @moodiainfo.Track::Audio(a) =>
      ("audio", a.id, a.codec, a.codec_id, a.language)
    @moodiainfo.Track::Data(d) =>
      ("data", d.id, d.codec, d.codec_id, d.language)
    _ => fail("unexpected track kind")
  }
}

///|
async test "PS 合法双轨多 pack（速率第 12 字节非零）：容器 MpegPs、视频 0xE0 mpeg2video / 音频 0xC0 mpeg1audio 按 PSM 映射出轨；时长码率 None；标签记系统头与 PSM 版本；无 ps_scan；读取只有头窗两次、不读载荷" {
  let f = pst_file_basic()
  let rd = pst_reader(f)
  let r = @moodiainfo.probe(rd)
  assert_eq(r.container, @moodiainfo.Container::MpegPs)
  assert_eq(r.file_size, f.length().to_int64())
  assert_eq(r.duration, None)
  assert_eq(r.bitrate, None)
  assert_eq(r.tracks.length(), 2)
  assert_eq(
    pst_track_summary(r.tracks[0]),
    ("video", 0xE0, Some("mpeg2video"), Some("stream_type 0x02"), None),
  )
  assert_eq(
    pst_track_summary(r.tracks[1]),
    ("audio", 0xC0, Some("mpeg1audio"), Some("stream_type 0x03"), None),
  )
  assert_eq(r.chapters.length(), 0)
  assert_eq(
    pst_tag(r, "system_header"),
    Some(
      "rate_bound 64, audio_bound 1, video_bound 1, fixed_flag 0, CSPS_flag 0, audio_lock 0, video_lock 0",
    ),
  )
  assert_eq(pst_tag(r, "program_stream_map_version"), Some("0"))
  assert_eq(pst_tag(r, "ps_scan"), None)
  // 文件 140 字节：16 + 140 两次头读，之后再无读取（载荷按长度跳过）
  assert_eq(rd.calls, 2)
  assert_eq(rd.bytes, 16L + f.length().to_int64())
  assert_eq(rd.reqs.length(), 2)
  assert_eq(rd.reqs[0], (0L, 16))
  assert_eq(rd.reqs[1].0, 0L)
}

///|
async test "PS 速率第 11 字节非零正例（第 11–13 字节 40 00 03 → 速率 0x40<<14 = 1048576）且 pack 头填充 2 字节 0xFF：照常出轨；只有视频映射就只出视频" {
  let f = pst_pack("400003", 2) +
    pst_sys(pst_sys_entries_a()) +
    pst_psm_d() +
    pst_pes_e0_pts() +
    pst_hex("000001B9")
  let r = @moodiainfo.probe(pst_reader(f))
  assert_eq(r.container, @moodiainfo.Container::MpegPs)
  assert_eq(r.tracks.length(), 1)
  assert_eq(pst_track_summary(r.tracks[0]).1, 0xE0)
  assert_eq(pst_tag(r, "ps_scan"), None)
}

///|
async test "PS 零速率反例（第 11–13 字节 00 00 03，只有第 10 字节 marker 非零）：4471–4472 禁用 → 不认 pack、不出轨；容器仍按嗅探 MpegPs" {
  let f = pst_pack("000003", 0) +
    pst_sys(pst_sys_entries_a()) +
    pst_psm_a() +
    pst_pes_e0_pts() +
    pst_hex("000001B9")
  let r = @moodiainfo.probe(pst_reader(f))
  assert_eq(r.container, @moodiainfo.Container::MpegPs)
  assert_eq(r.tracks.length(), 0)
  assert_eq(pst_tag(r, "ps_scan"), Some("bad_pack 1"))
}

///|
async test "PS MPEG-1 形 pack 头（第 5 字节高 2 位 '00'）与 marker 反例（第 7 字节 marker 0）：都不认、不出轨；嗅探兼容（容器仍 MpegPs）" {
  let f1 = pst_hex("000001BA210004000401000103F8") +
    pst_psm_a() +
    pst_pes_e0_pts() +
    pst_hex("000001B9")
  let r1 = @moodiainfo.probe(pst_reader(f1))
  assert_eq(r1.container, @moodiainfo.Container::MpegPs)
  assert_eq(r1.tracks.length(), 0)
  assert_eq(pst_tag(r1, "ps_scan"), Some("mpeg1_pack_header"))
  let f2 = pst_hex("000001BA440000000401000103F8") +
    pst_psm_a() +
    pst_pes_e0_pts() +
    pst_hex("000001B9")
  let r2 = @moodiainfo.probe(pst_reader(f2))
  assert_eq(r2.tracks.length(), 0)
  assert_eq(pst_tag(r2, "ps_scan"), Some("bad_pack 1"))
}

///|
async test "PS 填充字节非 0xFF（4477）→ 坏 pack 头不出轨；reserved 5 位非全 1 只记偏差照报" {
  // 第 14 字节 0xFA = reserved 11111 + stuffing 2，但两个填充字节是 00 00（不是 0xFF）
  let f1 = pst_hex("000001BA440004000401000103FA0000") +
    pst_psm_a() +
    pst_pes_e0_pts() +
    pst_hex("000001B9")
  let r1 = @moodiainfo.probe(pst_reader(f1))
  assert_eq(r1.tracks.length(), 0)
  assert_eq(pst_tag(r1, "ps_scan"), Some("bad_pack 1"))
  // 第 14 字节 0x08：reserved 00000 + stuffing 0
  let f2 = pst_hex("000001BA44000400040100010308") +
    pst_sys(pst_sys_entries_a()) +
    pst_psm_a() +
    pst_pes_e0_pts() +
    pst_pes_c0() +
    pst_hex("000001B9")
  let r2 = @moodiainfo.probe(pst_reader(f2))
  assert_eq(r2.tracks.length(), 2)
  assert_eq(pst_tag(r2, "ps_scan"), Some("reserved_not_one 1"))
}

///|
async test "PSM 校验：current_next 0 不套用 / CRC 坏 / 长度超 1018 / 内外长度不一致 → 都不出轨且不计坏 PES；禁用 0x05 只丢该条" {
  let nc = pst_pack("000103", 0) +
    pst_sys(pst_sys_entries_a()) +
    pst_psm_not_current() +
    pst_pes_e0_pts() +
    pst_pes_c0() +
    pst_hex("000001B9")
  let rnc = @moodiainfo.probe(pst_reader(nc))
  assert_eq(rnc.tracks.length(), 0)
  assert_eq(pst_tag(rnc, "ps_scan"), Some("psm_not_current 1, unmapped_pes 2"))
  let bad = pst_psm_a()[0:23].to_owned() + pst_hex("A1")
  let bc = pst_pack("000103", 0) +
    pst_sys(pst_sys_entries_a()) +
    bad +
    pst_pes_e0_pts() +
    pst_hex("000001B9")
  let rbc = @moodiainfo.probe(pst_reader(bc))
  assert_eq(rbc.tracks.length(), 0)
  assert_eq(pst_tag(rbc, "ps_scan"), Some("bad_crc 1, unmapped_pes 1"))
  let too_long = pst_pack("000103", 0) +
    pst_sys(pst_sys_entries_a()) +
    pst_pes("BC", Bytes::make(1023, 0)) +
    pst_pes_e0_pts() +
    pst_hex("000001B9")
  let rtl = @moodiainfo.probe(pst_reader(too_long))
  assert_eq(rtl.tracks.length(), 0)
  assert_eq(pst_tag(rtl, "ps_scan"), Some("bad_psm 1, unmapped_pes 1"))
  let mismatch = pst_pack("000103", 0) +
    pst_sys(pst_sys_entries_a()) +
    pst_hex("000001BC0013A0FF0000000802E0000003C00000" + "00" + "00000000") +
    pst_pes_e0_pts() +
    pst_hex("000001B9")
  let rm = @moodiainfo.probe(pst_reader(mismatch))
  assert_eq(rm.tracks.length(), 0)
  assert_eq(pst_tag(rm, "ps_scan"), Some("bad_psm 1, unmapped_pes 1"))
  let forb = pst_pack("000103", 0) +
    pst_sys(pst_sys_entries_a()) +
    pst_psm_c() +
    pst_pes_e0_pts() +
    pst_pes_c0() +
    pst_hex("000001B9")
  let rf = @moodiainfo.probe(pst_reader(forb))
  assert_eq(rf.tracks.length(), 1)
  assert_eq(pst_track_summary(rf.tracks[0]).1, 0xE0)
  assert_eq(pst_tag(rf, "ps_scan"), Some("forbidden_type 1"))
}

///|
async test "PSM 版本：切换后同一流 ID 类型变 → 该流冲突不报、另一流照报；同版不同内容 → 冲突作废映射、冲突后首次出现的 C00 不套旧表不报" {
  let sw = pst_pack("000103", 0) +
    pst_sys(pst_sys_entries_a()) +
    pst_psm_a() +
    pst_pes_e0_pts() +
    pst_pes_c0() +
    pst_pack("000103", 0) +
    pst_psm_b() +
    pst_pes_c0() +
    pst_hex("000001B9")
  let rsw = @moodiainfo.probe(pst_reader(sw))
  assert_eq(rsw.tracks.length(), 1)
  assert_eq(pst_track_summary(rsw.tracks[0]).1, 0xE0)
  assert_eq(pst_tag(rsw, "program_stream_map_version"), Some("1"))
  assert_eq(pst_tag(rsw, "ps_scan"), Some("psm_switches 1, type_conflict 1"))
  let cf = pst_pack("000103", 0) +
    pst_sys(pst_sys_entries_a()) +
    pst_psm_a() +
    pst_pes_e0_pts() +
    pst_psm_h() +
    pst_pes_c0() +
    pst_hex("000001B9")
  let rcf = @moodiainfo.probe(pst_reader(cf))
  // 原期望（impl_7 前）：2 条轨、C00 按 a 表报 mpeg1audio、ps_scan = psm_conflict 1。
  // 纠正（复核补充 2）：同版两份不同内容无法证明哪份有效，冲突后 PES 不套旧表——只保留冲突前已证的 E0
  assert_eq(rcf.tracks.length(), 1)
  assert_eq(pst_track_summary(rcf.tracks[0]).1, 0xE0)
  assert_eq(pst_tag(rcf, "ps_scan"), Some("psm_conflict 1, unmapped_pes 1"))
}

///|
async test "真实 PES 出轨：映射有但无 PES 不报；PES 有但无映射（0xBD 私有流）不报并计 unmapped；填充 0xBE / private_2 0xBF / 目录 0xFF 按 Table 2-21 例外按长度跳过、不解析不计" {
  let f = pst_pack("000103", 0) +
    pst_sys(pst_sys_entries_a()) +
    pst_psm_a() +
    pst_pes_e0_pts() +
    pst_pes("BD", pst_hex("800000AA")) +
    pst_pes("BE", pst_hex("FFFFFFFF")) +
    pst_pes("BF", pst_hex("11223344")) +
    pst_pes("FF", pst_hex("00000000")) +
    pst_hex("000001B9")
  let r = @moodiainfo.probe(pst_reader(f))
  assert_eq(r.tracks.length(), 1)
  assert_eq(pst_track_summary(r.tracks[0]).1, 0xE0)
  assert_eq(pst_tag(r, "ps_scan"), Some("unmapped_pes 1"))
  assert_false(pst_tag(r, "ps_scan").unwrap_or("").contains("bad_psm"))
}

///|
async test "PES 头校验：PTS_DTS_flags '01' 禁用 / PTS marker 0 / 长度 0 / 声明超文件 → 都停走、已证的视频轨保留、不出伪轨" {
  let base = pst_pack("000103", 0) +
    pst_sys(pst_sys_entries_a()) +
    pst_psm_a() +
    pst_pes_e0_pts()
  let r1 = @moodiainfo.probe(
    pst_reader(
      base +
      pst_pes("C0", pst_hex("8040052100010001000001B3")) +
      pst_hex("000001B9"),
    ),
  )
  assert_eq(r1.tracks.length(), 1)
  assert_eq(pst_tag(r1, "ps_scan"), Some("bad_pes 1"))
  let r2 = @moodiainfo.probe(
    pst_reader(
      base + pst_pes("C0", pst_hex("8020052100010000")) + pst_hex("000001B9"),
    ),
  )
  assert_eq(r2.tracks.length(), 1)
  assert_eq(pst_tag(r2, "ps_scan"), Some("bad_pes 1"))
  let r3 = @moodiainfo.probe(
    pst_reader(base + pst_hex("000001C00000") + pst_hex("000001B9")),
  )
  assert_eq(r3.tracks.length(), 1)
  assert_eq(pst_tag(r3, "ps_scan"), Some("bad_pes 1"))
  let r4 = @moodiainfo.probe(pst_reader(base + pst_hex("000001C0FFFF")))
  assert_eq(r4.tracks.length(), 1)
  assert_eq(pst_tag(r4, "ps_scan"), Some("truncated"))
}

///|
async test "伪同步：PES 载荷里的 00 00 01 BA / 00 00 01 B9 / 00 00 01 E0 都是载荷字节，按长度跳过不重扫；轨照出、无 ps_scan" {
  let f = pst_pack("000103", 0) +
    pst_sys(pst_sys_entries_a()) +
    pst_psm_a() +
    pst_pes(
      "E0",
      pst_hex("800000") +
      pst_hex("000001BA440004000401000103F8000001B9000001E0000C802005210001"),
    ) +
    pst_pes_c0() +
    pst_pack("000103", 0) +
    pst_pes_e0_pts() +
    pst_hex("000001B9")
  let r = @moodiainfo.probe(pst_reader(f))
  assert_eq(r.tracks.length(), 2)
  assert_eq(pst_tag(r, "ps_scan"), None)
}

///|
async test "系统头：首 pack 缺失只记偏差照报；重复系统头内容不同记 sys_mismatch；PSM 带 program_info 描述符也认" {
  let nosys = pst_pack("000103", 0) +
    pst_psm_a() +
    pst_pes_e0_pts() +
    pst_pes_c0() +
    pst_hex("000001B9")
  let r1 = @moodiainfo.probe(pst_reader(nosys))
  assert_eq(r1.tracks.length(), 2)
  assert_eq(pst_tag(r1, "ps_scan"), Some("no_sys_header_in_first_pack"))
  assert_eq(pst_tag(r1, "system_header"), None)
  let mm = pst_pack("000103", 0) +
    pst_sys(pst_sys_entries_a()) +
    pst_psm_info_desc() +
    pst_pes_e0_pts() +
    pst_pes_c0() +
    pst_pack("000103", 0) +
    pst_sys(pst_sys_entries_b()) +
    pst_pes_e0_pts() +
    pst_hex("000001B9")
  let r2 = @moodiainfo.probe(pst_reader(mm))
  assert_eq(r2.tracks.length(), 2)
  assert_eq(pst_tag(r2, "ps_scan"), Some("sys_mismatch 1"))
}

///|
async test "窗口重读：PSM 落在 512 头窗之外（前面用 600 字节填充包隔开）→ 再读一窗、两轨照出；每次读 ≤ 窗上限" {
  let f = pst_pack("000103", 0) +
    pst_sys(pst_sys_entries_a()) +
    pst_pes("BE", Bytes::make(600, 0xFF)) +
    pst_pack("000103", 0) +
    pst_psm_a() +
    pst_pes_e0_pts() +
    pst_pes_c0() +
    pst_hex("000001B9")
  let rd = pst_reader(f)
  let r = @moodiainfo.probe(rd)
  assert_eq(r.tracks.length(), 2)
  assert_eq(pst_tag(r, "ps_scan"), None)
  assert_eq(rd.calls, 3)
  assert_true(rd.reqs[2].0 > 512L)
  assert_true(rd.reqs[2].1 <= 4096)
  assert_true(rd.bytes <= 16L + 512L + 4096L)
}

///|
async test "稀疏大文件：声明超长的填充包后面读不齐 → 截断即停、不越界、不拼伪轨；已证视频轨保留；单次读 ≤ 4096、空隙只碰 1 次" {
  let pre = pst_pack("000103", 0) +
    pst_sys(pst_sys_entries_a()) +
    pst_psm_a() +
    pst_pes_e0_pts() +
    pst_hex("000001BEFFFF")
  let rd = pst_sparse(pre)
  let r = @moodiainfo.probe(rd)
  assert_eq(r.tracks.length(), 1)
  assert_eq(pst_track_summary(r.tracks[0]).1, 0xE0)
  assert_eq(pst_tag(r, "ps_scan"), Some("truncated"))
  assert_true(rd.max_len <= 4096)
  assert_true(rd.gap_bytes <= 2L)
}

///|
async test "语言与注册描述符：PSM 里音频条目 0x0A eng → 轨语言 eng；视频条目 0x05 AC-3 → codec_id 带注册" {
  let r1 = @moodiainfo.probe(
    pst_reader(
      pst_pack("000103", 0) +
      pst_sys(pst_sys_entries_a()) +
      pst_psm_e() +
      pst_pes_e0_pts() +
      pst_pes_c0() +
      pst_hex("000001B9"),
    ),
  )
  assert_eq(r1.tracks.length(), 2)
  assert_eq(pst_track_summary(r1.tracks[1]).4, Some("eng"))
  let r2 = @moodiainfo.probe(
    pst_reader(
      pst_pack("000103", 0) +
      pst_sys(pst_sys_entries_a()) +
      pst_psm_g() +
      pst_pes_e0_pts() +
      pst_pes_c0() +
      pst_hex("000001B9"),
    ),
  )
  assert_eq(
    pst_track_summary(r2.tracks[0]).3,
    Some("stream_type 0x02, registration AC-3"),
  )
}

///|
async test "扩展流 0xFD 条目不支持（宁缺）：不报该流、其余照报；ps_scan 记 ext_unsupported" {
  let f = pst_pack("000103", 0) +
    pst_sys(pst_sys_entries_a()) +
    pst_psm_f() +
    pst_pes_e0_pts() +
    pst_pes("FD", pst_hex("80000055")) +
    pst_hex("000001B9")
  let r = @moodiainfo.probe(pst_reader(f))
  assert_eq(r.tracks.length(), 1)
  assert_eq(pst_track_summary(r.tracks[0]).1, 0xE0)
  assert_eq(pst_tag(r, "ps_scan"), Some("ext_unsupported 1"))
}

///|
async test "只有 pack 头候选不是完整流：容器 MpegPs、零轨、ps_scan 记 truncated；无终止码的完整流照报并记 truncated" {
  let r1 = @moodiainfo.probe(pst_reader(pst_file_head_only()))
  assert_eq(r1.container, @moodiainfo.Container::MpegPs)
  assert_eq(r1.tracks.length(), 0)
  assert_eq(pst_tag(r1, "ps_scan"), Some("truncated"))
  let r2 = @moodiainfo.probe(pst_reader(pst_file_basic_no_end()))
  assert_eq(r2.tracks.length(), 2)
  assert_eq(pst_tag(r2, "ps_scan"), Some("truncated"))
}

///|
async test "I/O 错误原样抛出：头读处失败、头窗之后的读窗处失败都抛 ReaderError::Io，不吞成空报告" {
  let f = pst_file_basic()
  let rd0 = pst_reader(f)
  rd0.fail_from = 0L
  let mut hits0 = 0
  try {
    ignore(@moodiainfo.probe(rd0))
    fail("expected Io")
  } catch {
    @moodiainfo.ReaderError::Io(source~) => {
      assert_eq(source, "pst fixture: io error")
      hits0 = hits0 + 1
    }
    _ => fail("wrong error")
  }
  assert_eq(hits0, 1)
  // 窗口重读的文件：第二次读窗在 512 之后
  let f2 = pst_pack("000103", 0) +
    pst_sys(pst_sys_entries_a()) +
    pst_pes("BE", Bytes::make(600, 0xFF)) +
    pst_pack("000103", 0) +
    pst_psm_a() +
    pst_pes_e0_pts() +
    pst_hex("000001B9")
  let rd1 = pst_reader(f2)
  rd1.fail_from = 600L
  let mut hits1 = 0
  try {
    ignore(@moodiainfo.probe(rd1))
    fail("expected Io")
  } catch {
    @moodiainfo.ReaderError::Io(source~) => {
      assert_eq(source, "pst fixture: io error")
      hits1 = hits1 + 1
    }
    _ => fail("wrong error")
  }
  assert_eq(hits1, 1)
}

///|
async test "PS JSON：kind mpeg_ps / label MPEG-PS / file_size / duration null / bitrate null；两条轨 kind、id、codec、codec_id；无轨级 duration" {
  let f = pst_file_basic()
  let j = @moodiainfo.probe(@moodiainfo.memory_reader(f)).to_json_string(
    indent=0,
  )
  assert_true(j.contains("\"kind\":\"mpeg_ps\",\"label\":\"MPEG-PS\""))
  assert_true(j.contains("\"file_size\":\{f.length()}"))
  assert_true(j.contains("\"duration\":null,\"bitrate\":null"))
  assert_true(
    j.contains(
      "\"kind\":\"video\",\"id\":224,\"codec\":\"mpeg2video\",\"codec_id\":\"stream_type 0x02\"",
    ),
  )
  assert_true(
    j.contains(
      "\"kind\":\"audio\",\"id\":192,\"codec\":\"mpeg1audio\",\"codec_id\":\"stream_type 0x03\"",
    ),
  )
  assert_true(
    j.contains("\"key\":\"program_stream_map_version\",\"value\":\"0\""),
  )
}

///|
/// PSM v0：0x02 → 0xC0、0x03 → 0xE0（流类别不相容：Table 2-22 里 0xC0 是音频 ID、0xE0 是视频 ID）
fn pst_psm_x() -> Bytes {
  pst_hex("000001BC0012A0FF0000000802C0000003E00000ABBDA170")
}

///|
/// PSM v0：0x03 → 0xBD（private_stream_1 不是音频 ID）
fn pst_psm_y() -> Bytes {
  pst_hex("000001BC000EA0FF0000000403BD000025F734DF")
}

///|
/// PSM v0：类型同 a 但音频条目带语言 deu（同版不同内容 → 冲突）
fn pst_psm_lang() -> Bytes {
  pst_hex("000001BC0018A0FF0000000E02E0000003C000060A0464657500F804402C")
}

///|
/// CRC 正确但 program_stream_info 描述符长度越过 info 区（05 04 41：len 4 只剩 1 字节）
fn pst_psm_bad_pi() -> Bytes {
  pst_hex("000001BC0015A0FF0003050441000802E0000003C00000E68AED3C")
}

///|
/// CRC 正确但 ES 内描述符长度越过 info 区（0A 04 65：len 4 只剩 1 字节）
fn pst_psm_bad_es() -> Bytes {
  pst_hex("000001BC0015A0FF0000000B02E0000003C000030A0465D765A23E")
}

///|
/// CRC 正确但 program_stream_info 剩一个残字节（05 00 之后多 00）
fn pst_psm_bad_trail() -> Bytes {
  pst_hex("000001BC0015A0FF0003050000000802E0000003C000008360D0D0")
}

///|
async test "PES 起始前缀坏（补充 1）：合法 E0 包前三字节换成 00 00 02（长度 / 头 / PSM 不变）→ 不出轨、不按第 4 字节错位续找" {
  let bad = pst_hex("000002") + pst_pes_e0_pts()[3:].to_owned()
  let f = pst_pack("000103", 0) +
    pst_sys(pst_sys_entries_a()) +
    pst_psm_a() +
    bad +
    pst_pes_c0() +
    pst_hex("000001B9")
  let r = @moodiainfo.probe(pst_reader(f))
  assert_eq(r.container, @moodiainfo.Container::MpegPs)
  assert_eq(r.tracks.length(), 0)
  assert_eq(pst_tag(r, "ps_scan"), Some("bad_prefix 1"))
}

///|
async test "流类别与 Table 2-34 映射相容（补充 1，Table 2-22）：C00 映视频 / E0 映音频、0xBD 映音频 → 不出伪轨，计 class_mismatch" {
  let fx = pst_pack("000103", 0) +
    pst_sys(pst_sys_entries_a()) +
    pst_psm_x() +
    pst_pes_e0_pts() +
    pst_pes_c0() +
    pst_hex("000001B9")
  let rx = @moodiainfo.probe(pst_reader(fx))
  assert_eq(rx.tracks.length(), 0)
  assert_eq(pst_tag(rx, "ps_scan"), Some("class_mismatch 2"))
  let fy = pst_pack("000103", 0) +
    pst_sys(pst_sys_entries_a()) +
    pst_psm_y() +
    pst_pes("BD", pst_hex("800000AA")) +
    pst_hex("000001B9")
  let ry = @moodiainfo.probe(pst_reader(fy))
  assert_eq(ry.tracks.length(), 0)
  assert_eq(pst_tag(ry, "ps_scan"), Some("class_mismatch 1"))
}

///|
async test "同版冲突后不套旧表（补充 2）：冲突前的 E0 照报（已证无歧义），冲突后首次出现的 C00 不套旧表不报；之后换版 v1 恢复映射" {
  // 原期望（impl_7 前）：C00 按 a 表报 mpeg1audio。纠正依据：同版两份不同内容的表无法证明哪份有效，
  // 冲突后 PES 套旧表是猜——只保留冲突前已证的事实；换版后的新表才恢复（复核补充 2）
  let f = pst_pack("000103", 0) +
    pst_sys(pst_sys_entries_a()) +
    pst_psm_a() +
    pst_pes_e0_pts() +
    pst_psm_h() +
    pst_pes_c0() +
    pst_hex("000001B9")
  let r = @moodiainfo.probe(pst_reader(f))
  assert_eq(r.tracks.length(), 1)
  assert_eq(pst_track_summary(r.tracks[0]).1, 0xE0)
  assert_eq(pst_tag(r, "ps_scan"), Some("psm_conflict 1, unmapped_pes 1"))
  let g = pst_pack("000103", 0) +
    pst_sys(pst_sys_entries_a()) +
    pst_psm_a() +
    pst_pes_e0_pts() +
    pst_psm_h() +
    pst_pes_c0() +
    pst_pack("000103", 0) +
    pst_psm_b() +
    pst_pes_c0() +
    pst_hex("000001B9")
  let rg = @moodiainfo.probe(pst_reader(g))
  assert_eq(rg.tracks.length(), 2)
  assert_eq(
    pst_track_summary(rg.tracks[1]),
    ("audio", 0xC0, Some("mpeg2audio"), Some("stream_type 0x04"), None),
  )
  assert_eq(pst_tag(rg, "ps_scan"), Some("psm_conflict 1, unmapped_pes 1"))
  assert_eq(pst_tag(rg, "program_stream_map_version"), Some("1"))
}

///|
async test "语言 / 注册冲突（补充 2）：同版同类型、音频语言不同 → 冲突、之后的 PES 不套表；同版再次出现仍不套；换版后 C00 类型变不报" {
  let f = pst_pack("000103", 0) +
    pst_sys(pst_sys_entries_a()) +
    pst_psm_a() +
    pst_pes_e0_pts() +
    pst_pes_c0() +
    pst_psm_lang() +
    pst_pes_e0_pts() +
    pst_psm_lang() +
    pst_pes_e0_pts() +
    pst_pack("000103", 0) +
    pst_psm_b() +
    pst_pes_c0() +
    pst_hex("000001B9")
  let r = @moodiainfo.probe(pst_reader(f))
  // E0 / C00 都在冲突前按 a 表证过；冲突后的三次 PES 不套表；v1 后 C00 按 0x04——与冲突前的 0x03 不同 → C00 不报
  assert_eq(r.tracks.length(), 1)
  assert_eq(pst_track_summary(r.tracks[0]).1, 0xE0)
  assert_eq(
    pst_tag(r, "ps_scan"),
    Some("psm_conflict 2, type_conflict 1, unmapped_pes 2"),
  )
}

///|
async test "CRC 正确但描述符内层错长（补充 2）：program_info 越界 / ES 内越界 / 残字节 → 都判坏表不出轨（ts_descriptors 的 break 不算合法）" {
  let mk = fn(psm : Bytes) -> Bytes {
    pst_pack("000103", 0) +
    pst_sys(pst_sys_entries_a()) +
    psm +
    pst_pes_e0_pts() +
    pst_hex("000001B9")
  }
  // 三份分开核：各自独立成文件
  let r1 = @moodiainfo.probe(pst_reader(mk(pst_psm_bad_pi())))
  assert_eq(r1.tracks.length(), 0)
  assert_eq(pst_tag(r1, "ps_scan"), Some("bad_psm 1, unmapped_pes 1"))
  let r2 = @moodiainfo.probe(pst_reader(mk(pst_psm_bad_es())))
  assert_eq(r2.tracks.length(), 0)
  assert_eq(pst_tag(r2, "ps_scan"), Some("bad_psm 1, unmapped_pes 1"))
  let r3 = @moodiainfo.probe(pst_reader(mk(pst_psm_bad_trail())))
  assert_eq(r3.tracks.length(), 0)
  assert_eq(pst_tag(r3, "ps_scan"), Some("bad_psm 1, unmapped_pes 1"))
}

///|
async test "SCR_ext 取模 300（补充 3，2-20）：299 合法照报（第 9 字节 06 / 第 10 字节 57）、300 坏 pack 头不出轨（06 / 59）" {
  let f299 = pst_hex("000001BA440004000657000103F8") +
    pst_sys(pst_sys_entries_a()) +
    pst_psm_a() +
    pst_pes_e0_pts() +
    pst_pes_c0() +
    pst_hex("000001B9")
  let r299 = @moodiainfo.probe(pst_reader(f299))
  assert_eq(r299.tracks.length(), 2)
  assert_eq(pst_tag(r299, "ps_scan"), None)
  let f300 = pst_hex("000001BA440004000659000103F8") +
    pst_sys(pst_sys_entries_a()) +
    pst_psm_a() +
    pst_pes_e0_pts() +
    pst_hex("000001B9")
  let r300 = @moodiainfo.probe(pst_reader(f300))
  assert_eq(r300.tracks.length(), 0)
  assert_eq(pst_tag(r300, "ps_scan"), Some("bad_pack 1"))
}

///|
async test "PES 扩展（补充 3）：声明 P-STD 但头长不足（hdl 6 = PTS 5 + 标志 1）→ 坏头不出轨；pack_header_field_flag 在程序流里 shall be 0（3362–3364）→ 坏头停走、后面的 C00 也不出" {
  let bad = pst_hex("000001E0000A80810621000100011000")
  let f1 = pst_pack("000103", 0) +
    pst_sys(pst_sys_entries_a()) +
    pst_psm_a() +
    bad +
    pst_hex("000001B9")
  let r1 = @moodiainfo.probe(pst_reader(f1))
  assert_eq(r1.tracks.length(), 0)
  assert_eq(pst_tag(r1, "ps_scan"), Some("bad_pes 1"))
  // 扩展标志 0x40 = pack_header_field_flag，pack_field_length 0：长度够但程序流里禁止
  let ext = pst_hex("000001E0000B80810721000100014000" + "00")
  let f2 = pst_pack("000103", 0) +
    pst_sys(pst_sys_entries_a()) +
    pst_psm_a() +
    ext +
    pst_pes_c0() +
    pst_hex("000001B9")
  let r2 = @moodiainfo.probe(pst_reader(f2))
  assert_eq(r2.tracks.length(), 0)
  assert_eq(pst_tag(r2, "ps_scan"), Some("bad_pes 1"))
}

///|
async test "合规头例（补充 3/4，2.7.7–8；内存手排载荷、非完整可播放流）：首包含系统头、各流首个 PES 带 P-STD（扩展字节 0x1E = P-STD 标志 + reserved 111 + '01' scale size，音视频 scale 按 3396–3400）→ 两轨、无 ps_scan；省略 P-STD 的基本例只算容错例" {
  // 原夹具扩展字节 0x10（reserved 三位 000）：按 969 reserved 应全 1，合规例改 0x1E；0x10 的归入下面「只记偏差」用例
  let v = pst_hex("000001E0000C80810821000100011E6014" + "00")
  let a = pst_hex("000001C0000C80810821000100011E4020" + "00")
  let f = pst_pack("000103", 0) +
    pst_sys(pst_sys_entries_a()) +
    pst_psm_a() +
    v +
    a +
    pst_pack("000103", 0) +
    pst_pes_e0_pts() +
    pst_pes_c0() +
    pst_hex("000001B9")
  let r = @moodiainfo.probe(pst_reader(f))
  assert_eq(r.tracks.length(), 2)
  assert_eq(pst_tag(r, "ps_scan"), None)
}

///|
/// 版本回绕用：v1–v31 各一份（音频 0xC0 的类型按版奇偶 0x03 / 0x04 交替，每版都与上一版不同；CRC 由 ps_crc.mbtx --psm-versions 算）
fn pst_psm_v(v : Int32) -> Bytes raise {
  match v {
    1 => pst_hex("000001BC0012A1FF0000000802E0000003C000001F7B0D7E")
    2 => pst_hex("000001BC0012A2FF0000000802E0000004C00000CBE1A056")
    3 => pst_hex("000001BC0012A3FF0000000802E0000003C00000909490FC")
    4 => pst_hex("000001BC0012A4FF0000000802E0000004C000005F101B67")
    5 => pst_hex("000001BC0012A5FF0000000802E0000003C0000004652BCD")
    6 => pst_hex("000001BC0012A6FF0000000802E0000004C00000D0FF86E5")
    7 => pst_hex("000001BC0012A7FF0000000802E0000003C000008B8AB64F")
    8 => pst_hex("000001BC0012A8FF0000000802E0000004C00000723270B2")
    9 => pst_hex("000001BC0012A9FF0000000802E0000003C0000029474018")
    10 => pst_hex("000001BC0012AAFF0000000802E0000004C00000FDDDED30")
    11 => pst_hex("000001BC0012ABFF0000000802E0000003C00000A6A8DD9A")
    12 => pst_hex("000001BC0012ACFF0000000802E0000004C00000692C5601")
    13 => pst_hex("000001BC0012ADFF0000000802E0000003C00000325966AB")
    14 => pst_hex("000001BC0012AEFF0000000802E0000004C00000E6C3CB83")
    15 => pst_hex("000001BC0012AFFF0000000802E0000003C00000BDB6FB29")
    16 => pst_hex("000001BC0012B0FF0000000802E0000004C000002876A718")
    17 => pst_hex("000001BC0012B1FF0000000802E0000003C00000730397B2")
    18 => pst_hex("000001BC0012B2FF0000000802E0000004C00000A7993A9A")
    19 => pst_hex("000001BC0012B3FF0000000802E0000003C00000FCEC0A30")
    20 => pst_hex("000001BC0012B4FF0000000802E0000004C00000336881AB")
    21 => pst_hex("000001BC0012B5FF0000000802E0000003C00000681DB101")
    22 => pst_hex("000001BC0012B6FF0000000802E0000004C00000BC871C29")
    23 => pst_hex("000001BC0012B7FF0000000802E0000003C00000E7F22C83")
    24 => pst_hex("000001BC0012B8FF0000000802E0000004C000001E4AEA7E")
    25 => pst_hex("000001BC0012B9FF0000000802E0000003C00000453FDAD4")
    26 => pst_hex("000001BC0012BAFF0000000802E0000004C0000091A577FC")
    27 => pst_hex("000001BC0012BBFF0000000802E0000003C00000CAD04756")
    28 => pst_hex("000001BC0012BCFF0000000802E0000004C000000554CCCD")
    29 => pst_hex("000001BC0012BDFF0000000802E0000003C000005E21FC67")
    30 => pst_hex("000001BC0012BEFF0000000802E0000004C000008ABB514F")
    31 => pst_hex("000001BC0012BFFF0000000802E0000003C00000D1CE61E5")
    _ => fail("no such version fixture")
  }
}

///|
/// PSM v0：0xC0 两条同类型条目、语言一条 eng 一条 deu（表内描述符矛盾）
fn pst_psm_contra() -> Bytes {
  pst_hex(
    "000001BC001EA0FF0000001403C000060A04656E670003C000060A04646575006479146A",
  )
}

///|
/// PSM v1：类型同 a、音频语言 deu（与 v0 的 eng 冲突）
fn pst_psm_v1_deu() -> Bytes {
  pst_hex("000001BC0018A1FF0000000E02E0000003C000060A0464657500CC06CFFA")
}

///|
async test "版本回绕（补充 4，4736–4740 +1 mod 32）：v0 冲突后重复 v0 仍封锁；v1–v31 各真实变化依次生效；回绕后的新 v0（音频 0x04 ≠ v31 的 0x03）须生效——不能把 v31 旧值当 v0 的事实" {
  let mut f = pst_pack("000103", 0) +
    pst_sys(pst_sys_entries_a()) +
    pst_psm_a() +
    pst_pes_e0_pts() +
    pst_psm_h() +
    pst_psm_h()
  for v in 1..<32 {
    f = f + pst_psm_v(v)
  }
  // 回绕后的新 v0 = pst_psm_h 的字节（v0、音频 0x04）；C00 的 PES 只在这里出现
  f = f + pst_psm_h() + pst_pes_c0() + pst_hex("000001B9")
  let r = @moodiainfo.probe(pst_reader(f))
  assert_eq(r.tracks.length(), 2)
  assert_eq(
    pst_track_summary(r.tracks[1]),
    ("audio", 0xC0, Some("mpeg2audio"), Some("stream_type 0x04"), None),
  )
  assert_eq(pst_tag(r, "program_stream_map_version"), Some("0"))
  assert_eq(pst_tag(r, "ps_scan"), Some("psm_conflict 2, psm_switches 31"))
}

///|
async test "描述符矛盾（补充 4）：表内同 ID 同类型两条语言 eng/deu → 语言留空、轨照报、计 desc_conflict；跨版本 v0 eng → v1 deu 且各有 PES → 语言也留空" {
  let r1 = @moodiainfo.probe(
    pst_reader(
      pst_pack("000103", 0) +
      pst_sys(pst_sys_entries_a()) +
      pst_psm_contra() +
      pst_pes_c0() +
      pst_hex("000001B9"),
    ),
  )
  assert_eq(r1.tracks.length(), 1)
  assert_eq(
    pst_track_summary(r1.tracks[0]),
    ("audio", 0xC0, Some("mpeg1audio"), Some("stream_type 0x03"), None),
  )
  assert_eq(pst_tag(r1, "ps_scan"), Some("desc_conflict 1"))
  let r2 = @moodiainfo.probe(
    pst_reader(
      pst_pack("000103", 0) +
      pst_sys(pst_sys_entries_a()) +
      pst_psm_e() +
      pst_pes_c0() +
      pst_pack("000103", 0) +
      pst_psm_v1_deu() +
      pst_pes_c0() +
      pst_hex("000001B9"),
    ),
  )
  assert_eq(r2.tracks.length(), 1)
  assert_eq(pst_track_summary(r2.tracks[0]).4, None)
  assert_eq(pst_tag(r2, "ps_scan"), Some("psm_switches 1, desc_conflict 1"))
}

///|
async test "ps_map_same 看 dropped（补充 4）：同版两表 entries 相同但 dropped 不同（一份把 0xC0 按 0x05 丢掉、一份不列）→ 冲突、之后的 PES 不套表" {
  let f = pst_pack("000103", 0) +
    pst_sys(pst_sys_entries_a()) +
    pst_psm_c() +
    pst_pes_e0_pts() +
    pst_psm_d() +
    pst_pes_e0_pts() +
    pst_hex("000001B9")
  let r = @moodiainfo.probe(pst_reader(f))
  assert_eq(r.tracks.length(), 1)
  assert_eq(pst_track_summary(r.tracks[0]).1, 0xE0)
  assert_eq(
    pst_tag(r, "ps_scan"),
    Some("psm_conflict 1, forbidden_type 1, unmapped_pes 1"),
  )
}

///|
async test "PES 扩展段细节（补充 4）：扩展字节 reserved 三位非 111（0x10）只记偏差照报；P-STD scale 音频须 0 / 视频须 1（3396–3400）；扩展 2 长度 0、非 0xFD 流带 stream_id_extension 都坏" {
  // 0x10：reserved 000 → reserved_not_one 1，两轨照报
  let r1 = @moodiainfo.probe(
    pst_reader(
      pst_pack("000103", 0) +
      pst_sys(pst_sys_entries_a()) +
      pst_psm_a() +
      pst_hex("000001E0000C8081082100010001106014" + "00") +
      pst_hex("000001C0000C8081082100010001104020" + "00") +
      pst_hex("000001B9"),
    ),
  )
  assert_eq(r1.tracks.length(), 2)
  assert_eq(pst_tag(r1, "ps_scan"), Some("reserved_not_one 2"))
  // 视频 E0 的 P-STD scale 0（0x40）→ 坏头
  let r2 = @moodiainfo.probe(
    pst_reader(
      pst_pack("000103", 0) +
      pst_sys(pst_sys_entries_a()) +
      pst_psm_a() +
      pst_hex("000001E0000C80810821000100011E4014" + "00") +
      pst_hex("000001B9"),
    ),
  )
  assert_eq(r2.tracks.length(), 0)
  assert_eq(pst_tag(r2, "ps_scan"), Some("bad_pes 1"))
  // 音频 C00 的 P-STD scale 1（0x60）→ 坏头
  let r3 = @moodiainfo.probe(
    pst_reader(
      pst_pack("000103", 0) +
      pst_sys(pst_sys_entries_a()) +
      pst_psm_a() +
      pst_hex("000001C0000C80810821000100011E6020" + "00") +
      pst_hex("000001B9"),
    ),
  )
  assert_eq(r3.tracks.length(), 0)
  assert_eq(pst_tag(r3, "ps_scan"), Some("bad_pes 1"))
  // 扩展 2 长度 0（0x80）：没有 flag 字节 → 坏
  let r4 = @moodiainfo.probe(
    pst_reader(
      pst_pack("000103", 0) +
      pst_sys(pst_sys_entries_a()) +
      pst_psm_a() +
      pst_hex("000001E0000C80810721000100010180" + "00") +
      pst_hex("000001B9"),
    ),
  )
  assert_eq(r4.tracks.length(), 0)
  assert_eq(pst_tag(r4, "ps_scan"), Some("bad_pes 1"))
  // 非 0xFD 流带 stream_id_extension（flag 0）：0x82 长度 2、flag 字节 0x00 → 坏
  let r5 = @moodiainfo.probe(
    pst_reader(
      pst_pack("000103", 0) +
      pst_sys(pst_sys_entries_a()) +
      pst_psm_a() +
      pst_hex("000001E0000D808109210001000101820000" + "00") +
      pst_hex("000001B9"),
    ),
  )
  assert_eq(r5.tracks.length(), 0)
  assert_eq(pst_tag(r5, "ps_scan"), Some("bad_pes 1"))
  // 同长、扩展字节 0x0F（reserved 111 + 扩展 2）、flag 字节 0x80（reserved '1'，无扩展）→ 合规、无偏差
  let r6 = @moodiainfo.probe(
    pst_reader(
      pst_pack("000103", 0) +
      pst_sys(pst_sys_entries_a()) +
      pst_psm_a() +
      pst_hex("000001E0000D80810921000100010F828000" + "00") +
      pst_hex("000001B9"),
    ),
  )
  assert_eq(r6.tracks.length(), 1)
  assert_eq(pst_tag(r6, "ps_scan"), None)
}

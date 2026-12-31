///|
// TS 注册描述符结构完整性正式反例 + 十三位 PID 标签正式测试（只加测试，产品零改动）。
// 黑盒经公开 probe + JSON；夹具复用本包 ts_ac3reg_test.mbt（tar_crc32 / tar_section / tar_pmt / tar_reader …）与 ts_test.mbt（tst_psi_packet / tst_m2ts）。
// 验收原则来自 AC-3 注册接线已定的结构完整性要求（ts_descriptors：描述符逐个铺满到界尾、恰一个注册、长度 4、41 43 2D 33）：
//   疑点——循环先 i += 2 再核 i + len ≤ 界，len 越界直接 break，末尾只用 i == run.length() 判完整；「头在、体不在」的尾巴会让 i 恰等于界长。
//   本文件把「完整 AC-3 注册 + 尾巴只有头的描述符（05 04 / 0A 04 / 09 01）」按原则写成期望「数据轨、codec_id 保留原始事实」；
//   对照：无尾巴 / 只剩 1 个头字节 / 体剩 1 / 完整合法语言 / 重复冲突 / 相邻另一 ES 不受影响。PMT 合法、CRC 对、ES_info_length 恰包住可见字节。
// 十三位 PID（ISO/IEC 13818-1 h222_201410.txt 原文：2.4.4.3 :3669 program_map_PID 13 位、:3732 语义；2.4.4.8 :3822 PCR_PID 13、:3831 elementary_PID 13、:3871 / :3961 语义）：
//   标签期望写完整 13 位（沿 ts_hex_digit 的原有大写 A–F 形态，首跑把 0xFFF 写成小写是本单期望错、已改）；低值（< 0x1000）保持原有三位形态；
//   0x1FFF 只作 PCR 的「无 PCR」允许值，不当普通媒体 PID。

///|
/// 取「program N」标签值
fn trb_program_tag(r : @moodiainfo.Report, n : Int32) -> String? {
  let key = "program \{n.to_string()}"
  for t in r.tags {
    if t.key == key {
      return Some(t.value)
    }
  }
  None
}

///|
/// 单节目 PAT：节目 1 → 指定 PMT PID（13 位）
fn trb_pat_to(pmt_pid : Int32) -> Bytes {
  tar_section(
    Bytes::from_array([
      0x00,
      0xB0,
      0x0D,
      0x12,
      0x34,
      0xC1,
      0x00,
      0x00,
      0x00,
      0x01,
      (0xE0 | ((pmt_pid >> 8) & 0x1F)).to_byte(),
      (pmt_pid & 0xFF).to_byte(),
    ]),
  )
}

///|
/// TS 文件：PAT1 + PMT(0x0100, 节目 1, PCR 0x100, 给定 ES) + 两个空包
fn trb_file_ts(es : Array[(Int32, Int32, Bytes)]) -> Bytes {
  tst_psi_packet(0x0000, 0, tar_pat1()) +
  tst_psi_packet(
    0x0100,
    0,
    tar_pmt(program=1, version=0, pcr_pid=0x100, streams=es),
  ) +
  tar_null() +
  tar_null()
}

///|
/// M2TS 文件：同上内容、PMT 在 PID 0x0100、PCR 0x1011、ES PID 用蓝光号段
fn trb_file_m2ts(es : Array[(Int32, Int32, Bytes)]) -> Bytes {
  tst_m2ts(
    tst_psi_packet(0x0000, 0, tar_pat1()) +
    tst_psi_packet(
      0x0100,
      0,
      tar_pmt(
        program=1,
        version=0,
        pcr_pid=0x1011,
        prog_desc=tst_hex("050448444D56"),
        streams=es,
      ),
    ) +
    tar_null() +
    tar_null(),
  )
}

///|
/// 读量与容器：恰头窗 2 次 (0,16)(0,512) 实回 16/512 共 528；PSI 收齐即停
fn trb_expect_head(
  rd : TarReader,
  m2ts : Bool,
  r : @moodiainfo.Report,
) -> Unit raise {
  assert_eq(rd.first_diff, None, msg=rd.first_diff.unwrap_or(""))
  assert_eq(rd.log.length(), 2, msg="读次数")
  assert_eq(rd.bytes, 528L)
  assert_eq(r.container, @moodiainfo.Container::MpegTs(m2ts))
}

///|
/// PID / 轨 ID 的十六进制（给断言消息用；0x257 这种十进制读起来费劲）
fn trb_hex(v : Int32) -> String {
  let sb = StringBuilder()
  sb.write_string("0x")
  let mut shift = 12
  let mut first = true
  while shift >= 0 {
    let d = (v >> shift) & 0x0F
    if d != 0 || !first || shift == 0 {
      sb.write_char(tar_hex_digit_u(d))
      first = false
    }
    shift = shift - 4
  }
  sb.to_string()
}

///|
fn tar_hex_digit_u(d : Int32) -> Char {
  if d < 10 {
    (d + '0'.to_int()).unsafe_to_char()
  } else {
    (d - 10 + 'A'.to_int()).unsafe_to_char()
  }
}

///|
/// 一条 0x81 ES 的轨：期望数据轨（codec null、codec_id 原始事实）
fn trb_expect_data(
  t : @moodiainfo.Track,
  id : Int32,
  cid : String,
) -> Unit raise {
  let d = match t {
    @moodiainfo.Track::Data(d) => d
    _ =>
      fail(
        "ES PID \{trb_hex(id)} 按结构完整性应仍是数据轨，实际 \{tar_kind_name(t)} codec=\{tar_track_brief(t).1.unwrap_or("-")}",
      )
  }
  assert_eq((d.id, d.codec, d.codec_id), (id, None, Some(cid)))
}

///|
/// 音频轨：codec ac3、codec_id 原始事实、无采样率 / 声道 / 时长 / 码率
fn trb_expect_audio(
  t : @moodiainfo.Track,
  id : Int32,
  lang~ : String? = None,
) -> Unit raise {
  let a = match t {
    @moodiainfo.Track::Audio(a) => a
    _ =>
      fail("ES PID \{trb_hex(id)} 应为音频轨，实际 \{tar_kind_name(t)}")
  }
  assert_eq(
    (a.id, a.codec, a.codec_id),
    (id, Some("ac3"), Some("stream_type 0x81, registration AC-3")),
  )
  assert_eq(
    (a.language, a.channels, a.sample_rate, a.bitrate, a.duration),
    (lang, None, None, None, None),
  )
}

///|
async test "trb 边界·TS：完整 AC-3 注册后追加「05 04」零字节体（头在体不在）→ 按结构完整性应仍是数据轨、codec_id 保留原始事实；读量 2 次 528" {
  let f = trb_file_ts([(0x81, 0x101, tar_reg_ac3() + tst_hex("0504"))])
  let rd = tar_reader(f, tar_head_plan())
  let r = @moodiainfo.probe(rd)
  trb_expect_head(rd, false, r)
  assert_eq(r.tracks.length(), 1)
  trb_expect_data(r.tracks[0], 0x101, "stream_type 0x81, registration AC-3")
  assert_false(
    r.to_json_string(indent=0).contains("\"codec\":\"ac3\""),
    msg="JSON 不应出现 ac3",
  )
}

///|
async test "trb 边界·TS：完整 AC-3 注册后追加「0A 04」无体语言头 → 应仍是数据轨；读量 2 次 528" {
  let f = trb_file_ts([(0x81, 0x101, tar_reg_ac3() + tst_hex("0A04"))])
  let rd = tar_reader(f, tar_head_plan())
  let r = @moodiainfo.probe(rd)
  trb_expect_head(rd, false, r)
  assert_eq(r.tracks.length(), 1)
  trb_expect_data(r.tracks[0], 0x101, "stream_type 0x81, registration AC-3")
}

///|
async test "trb 边界·TS：完整 AC-3 注册后追加「09 01」其它 tag 声明 1 字节但无体 → 应仍是数据轨；读量 2 次 528" {
  let f = trb_file_ts([(0x81, 0x101, tar_reg_ac3() + tst_hex("0901"))])
  let rd = tar_reader(f, tar_head_plan())
  let r = @moodiainfo.probe(rd)
  trb_expect_head(rd, false, r)
  assert_eq(r.tracks.length(), 1)
  trb_expect_data(r.tracks[0], 0x101, "stream_type 0x81, registration AC-3")
}

///|
async test "trb 对照·TS：无尾巴 → 音频轨 codec ac3；读量 2 次 528" {
  let f = trb_file_ts([(0x81, 0x101, tar_reg_ac3())])
  let rd = tar_reader(f, tar_head_plan())
  let r = @moodiainfo.probe(rd)
  trb_expect_head(rd, false, r)
  assert_eq(r.tracks.length(), 1)
  trb_expect_audio(r.tracks[0], 0x101)
}

///|
async test "trb 对照·TS：尾巴只剩 1 个头字节（05）→ 数据轨" {
  let f = trb_file_ts([(0x81, 0x101, tar_reg_ac3() + tst_hex("05"))])
  let r = @moodiainfo.probe(@moodiainfo.memory_reader(f))
  assert_eq(r.tracks.length(), 1)
  trb_expect_data(r.tracks[0], 0x101, "stream_type 0x81, registration AC-3")
}

///|
async test "trb 对照·TS：尾巴 05 04 体只剩 1 字节（41）→ 数据轨" {
  let f = trb_file_ts([(0x81, 0x101, tar_reg_ac3() + tst_hex("050441"))])
  let r = @moodiainfo.probe(@moodiainfo.memory_reader(f))
  assert_eq(r.tracks.length(), 1)
  trb_expect_data(r.tracks[0], 0x101, "stream_type 0x81, registration AC-3")
}

///|
async test "trb 对照·TS：AC-3 注册 + 完整合法语言 eng → 音频轨、语言 eng" {
  let f = trb_file_ts([(0x81, 0x101, tar_reg_ac3() + tar_lang("eng"))])
  let r = @moodiainfo.probe(@moodiainfo.memory_reader(f))
  assert_eq(r.tracks.length(), 1)
  trb_expect_audio(r.tracks[0], 0x101, lang=Some("eng"))
}

///|
async test "trb 对照·TS：两个 AC-3 注册（冲突）→ 数据轨" {
  let f = trb_file_ts([(0x81, 0x101, tar_reg_ac3() + tar_reg_ac3())])
  let r = @moodiainfo.probe(@moodiainfo.memory_reader(f))
  assert_eq(r.tracks.length(), 1)
  trb_expect_data(r.tracks[0], 0x101, "stream_type 0x81, registration AC-3")
}

///|
async test "trb 对照·TS 相邻：坏尾巴的 0x101 旁边放完整注册的 0x102 → 0x102 音频轨不受影响、顺序不变" {
  let f = trb_file_ts([
    (0x81, 0x101, tar_reg_ac3() + tst_hex("0504")),
    (0x81, 0x102, tar_reg_ac3()),
  ])
  let r = @moodiainfo.probe(@moodiainfo.memory_reader(f))
  assert_eq(r.tracks.length(), 2)
  let (id0, _, _, _) = tar_track_brief(r.tracks[0])
  let (id1, _, _, _) = tar_track_brief(r.tracks[1])
  assert_eq((id0, id1), (0x101, 0x102))
  trb_expect_audio(r.tracks[1], 0x102)
}

///|
async test "trb 对照·TS 相邻：同一 PMT 里坏尾巴的 0x101 自身仍应是数据轨（不被邻轨的完整注册带成音频）" {
  let f = trb_file_ts([
    (0x81, 0x101, tar_reg_ac3() + tst_hex("0504")),
    (0x81, 0x102, tar_reg_ac3()),
  ])
  let r = @moodiainfo.probe(@moodiainfo.memory_reader(f))
  trb_expect_data(r.tracks[0], 0x101, "stream_type 0x81, registration AC-3")
}

///|
async test "trb 边界·M2TS：完整 AC-3 注册后追加「05 04」零字节体 → 应仍是数据轨；读量 2 次 528；容器 m2ts=true" {
  let f = trb_file_m2ts([
    (0x1B, 0x1011, b""),
    (0x81, 0x1100, tar_reg_ac3() + tst_hex("0504")),
  ])
  let rd = tar_reader(f, tar_head_plan())
  let r = @moodiainfo.probe(rd)
  trb_expect_head(rd, true, r)
  assert_eq(r.tracks.length(), 2)
  let (vid, vcodec, _, _) = tar_track_brief(r.tracks[0])
  assert_eq((vid, vcodec), (0x1011, Some("h264")))
  trb_expect_data(r.tracks[1], 0x1100, "stream_type 0x81, registration AC-3")
}

///|
async test "trb 边界·M2TS：完整 AC-3 注册后追加「0A 04」无体语言头 → 应仍是数据轨" {
  let f = trb_file_m2ts([
    (0x1B, 0x1011, b""),
    (0x81, 0x1100, tar_reg_ac3() + tst_hex("0A04")),
  ])
  let r = @moodiainfo.probe(@moodiainfo.memory_reader(f))
  assert_eq(r.tracks.length(), 2)
  trb_expect_data(r.tracks[1], 0x1100, "stream_type 0x81, registration AC-3")
}

///|
async test "trb 边界·M2TS：完整 AC-3 注册后追加「09 01」无体 → 应仍是数据轨" {
  let f = trb_file_m2ts([
    (0x1B, 0x1011, b""),
    (0x81, 0x1100, tar_reg_ac3() + tst_hex("0901")),
  ])
  let r = @moodiainfo.probe(@moodiainfo.memory_reader(f))
  assert_eq(r.tracks.length(), 2)
  trb_expect_data(r.tracks[1], 0x1100, "stream_type 0x81, registration AC-3")
}

///|
async test "trb 对照·M2TS：无尾巴 → 音频轨 id 0x1100（JSON 4352）" {
  let f = trb_file_m2ts([(0x1B, 0x1011, b""), (0x81, 0x1100, tar_reg_ac3())])
  let r = @moodiainfo.probe(@moodiainfo.memory_reader(f))
  assert_eq(r.tracks.length(), 2)
  trb_expect_audio(r.tracks[1], 0x1100)
  assert_true(r.to_json_string(indent=0).contains("\"id\":4352"))
}

// ───── 十三位 PID：数字轨 ID / 读量（应绿）与标签完整性（正式期望）分开断言 ─────

///|
async test "trb PID·实际 TS 形态（C 样例）：PAT → PMT 0x1000、PCR 0x100、ES AVC 0x100 + 0x81+AC-3 0x101 → 数字轨 ID 0x100 / 0x101、0x101 音频、读量 2 次 528、PSI 路由到 0x1000 的 PMT" {
  let f = tst_psi_packet(0x0000, 0, trb_pat_to(0x1000)) +
    tst_psi_packet(
      0x1000,
      0,
      tar_pmt(program=1, version=0, pcr_pid=0x100, streams=[
        (0x1B, 0x100, b""),
        (0x81, 0x101, tar_reg_ac3()),
      ]),
    ) +
    tar_null() +
    tar_null()
  let rd = tar_reader(f, tar_head_plan())
  let r = @moodiainfo.probe(rd)
  trb_expect_head(rd, false, r)
  assert_eq(r.tracks.length(), 2)
  let (id0, c0, _, _) = tar_track_brief(r.tracks[0])
  assert_eq((id0, c0), (0x100, Some("h264")))
  trb_expect_audio(r.tracks[1], 0x101)
  let j = r.to_json_string(indent=0)
  assert_true(
    j.contains("\"id\":256,") && j.contains("\"id\":257,"),
    msg="JSON 数字轨 ID",
  )
}

///|
async test "trb PID·实际 TS 形态标签：program 1 标签应写完整 13 位「pmt_pid 0x1000, pcr_pid 0x100」（不得丢 bit 12）" {
  let f = tst_psi_packet(0x0000, 0, trb_pat_to(0x1000)) +
    tst_psi_packet(
      0x1000,
      0,
      tar_pmt(program=1, version=0, pcr_pid=0x100, streams=[
        (0x1B, 0x100, b""),
        (0x81, 0x101, tar_reg_ac3()),
      ]),
    ) +
    tar_null()
  let r = @moodiainfo.probe(@moodiainfo.memory_reader(f))
  assert_eq(trb_program_tag(r, 1), Some("pmt_pid 0x1000, pcr_pid 0x100"))
}

///|
async test "trb PID·实际 M2TS 形态（C 样例）：PMT 0x0100、PCR 0x1011、ES AVC 0x1011 + 0x81+AC-3 0x1100 → 数字轨 ID 0x1011 / 0x1100（JSON 4113 / 4352）、0x1100 音频、读量 2 次 528" {
  let f = trb_file_m2ts([(0x1B, 0x1011, b""), (0x81, 0x1100, tar_reg_ac3())])
  let rd = tar_reader(f, tar_head_plan())
  let r = @moodiainfo.probe(rd)
  trb_expect_head(rd, true, r)
  assert_eq(r.tracks.length(), 2)
  trb_expect_audio(r.tracks[1], 0x1100)
  let j = r.to_json_string(indent=0)
  assert_true(
    j.contains("\"id\":4113,") && j.contains("\"id\":4352"),
    msg="JSON 数字轨 ID",
  )
}

///|
async test "trb PID·实际 M2TS 形态标签：应写「pmt_pid 0x100, pcr_pid 0x1011」（PCR 不得丢 bit 12 写成 0x011）" {
  let f = trb_file_m2ts([(0x1B, 0x1011, b""), (0x81, 0x1100, tar_reg_ac3())])
  let r = @moodiainfo.probe(@moodiainfo.memory_reader(f))
  assert_eq(trb_program_tag(r, 1), Some("pmt_pid 0x100, pcr_pid 0x1011"))
}

///|
async test "trb PID·低 12 位相撞：PMT 0x1000 里 AVC 0x0100 与 0x81+AC-3 0x1100 → 数字轨 ID 0x100 / 0x1100 不相撞、0x1100 音频、读量 2 次 528" {
  let f = tst_psi_packet(0x0000, 0, trb_pat_to(0x1000)) +
    tst_psi_packet(
      0x1000,
      0,
      tar_pmt(program=1, version=0, pcr_pid=0x100, streams=[
        (0x1B, 0x0100, b""),
        (0x81, 0x1100, tar_reg_ac3()),
      ]),
    ) +
    tar_null() +
    tar_null()
  let rd = tar_reader(f, tar_head_plan())
  let r = @moodiainfo.probe(rd)
  trb_expect_head(rd, false, r)
  assert_eq(r.tracks.length(), 2)
  let (id0, _, _, _) = tar_track_brief(r.tracks[0])
  let (id1, _, _, _) = tar_track_brief(r.tracks[1])
  assert_eq((id0, id1), (0x100, 0x1100))
  assert_true(id0 != id1)
  trb_expect_audio(r.tracks[1], 0x1100)
}

///|
async test "trb PID·低 12 位相撞标签：program 1 标签应写「pmt_pid 0x1000, pcr_pid 0x100」——0x0100 与 0x1100 的标签不得相撞" {
  let f = tst_psi_packet(0x0000, 0, trb_pat_to(0x1000)) +
    tst_psi_packet(
      0x1000,
      0,
      tar_pmt(program=1, version=0, pcr_pid=0x100, streams=[
        (0x1B, 0x0100, b""),
        (0x81, 0x1100, tar_reg_ac3()),
      ]),
    ) +
    tar_null()
  let r = @moodiainfo.probe(@moodiainfo.memory_reader(f))
  assert_eq(trb_program_tag(r, 1), Some("pmt_pid 0x1000, pcr_pid 0x100"))
}

///|
async test "trb PID·边界 0x0FFF：PAT → PMT 0x0FFF（仍 < 0x1000）→ 路由正确出 1 条音频轨、标签保持三位形态「pmt_pid 0xfff, pcr_pid 0x101」、读量 2 次 528" {
  let f = tst_psi_packet(0x0000, 0, trb_pat_to(0x0FFF)) +
    tst_psi_packet(
      0x0FFF,
      0,
      tar_pmt(program=1, version=0, pcr_pid=0x101, streams=[
        (0x81, 0x101, tar_reg_ac3()),
      ]),
    ) +
    tar_null() +
    tar_null()
  let rd = tar_reader(f, tar_head_plan())
  let r = @moodiainfo.probe(rd)
  trb_expect_head(rd, false, r)
  assert_eq(r.tracks.length(), 1)
  trb_expect_audio(r.tracks[0], 0x101)
  assert_eq(trb_program_tag(r, 1), Some("pmt_pid 0xFFF, pcr_pid 0x101"))
}

///|
async test "trb PID·边界 0x1FFE 作 PMT PID：PAT → PMT 0x1FFE → 路由正确出 1 条音频轨（数字轨 ID 不受影响）、读量 2 次 528" {
  let f = tst_psi_packet(0x0000, 0, trb_pat_to(0x1FFE)) +
    tst_psi_packet(
      0x1FFE,
      0,
      tar_pmt(program=1, version=0, pcr_pid=0x101, streams=[
        (0x81, 0x101, tar_reg_ac3()),
      ]),
    ) +
    tar_null() +
    tar_null()
  let rd = tar_reader(f, tar_head_plan())
  let r = @moodiainfo.probe(rd)
  trb_expect_head(rd, false, r)
  assert_eq(r.tracks.length(), 1)
  trb_expect_audio(r.tracks[0], 0x101)
}

///|
async test "trb PID·边界 0x1FFE 标签：program 1 标签应写「pmt_pid 0x1ffe, pcr_pid 0x101」" {
  let f = tst_psi_packet(0x0000, 0, trb_pat_to(0x1FFE)) +
    tst_psi_packet(
      0x1FFE,
      0,
      tar_pmt(program=1, version=0, pcr_pid=0x101, streams=[
        (0x81, 0x101, tar_reg_ac3()),
      ]),
    ) +
    tar_null()
  let r = @moodiainfo.probe(@moodiainfo.memory_reader(f))
  assert_eq(trb_program_tag(r, 1), Some("pmt_pid 0x1FFE, pcr_pid 0x101"))
}

///|
async test "trb PID·边界 0x1FFE 作 PCR：标签应写「pcr_pid 0x1ffe」；PCR 只是标签，不出轨、不改读量" {
  let f = tst_psi_packet(0x0000, 0, tar_pat1()) +
    tst_psi_packet(
      0x0100,
      0,
      tar_pmt(program=1, version=0, pcr_pid=0x1FFE, streams=[
        (0x81, 0x101, tar_reg_ac3()),
      ]),
    ) +
    tar_null()
  let r = @moodiainfo.probe(@moodiainfo.memory_reader(f))
  assert_eq(r.tracks.length(), 1)
  assert_eq(trb_program_tag(r, 1), Some("pmt_pid 0x100, pcr_pid 0x1FFE"))
}

///|
async test "trb PID·0x1FFF 只作 PCR「无 PCR」允许值：PCR_PID 0x1FFF → 标签应写「pcr_pid 0x1FFF」、不出轨；不当普通媒体 PID" {
  let f = tst_psi_packet(0x0000, 0, tar_pat1()) +
    tst_psi_packet(
      0x0100,
      0,
      tar_pmt(program=1, version=0, pcr_pid=0x1FFF, streams=[
        (0x81, 0x101, tar_reg_ac3()),
      ]),
    ) +
    tar_null()
  let r = @moodiainfo.probe(@moodiainfo.memory_reader(f))
  assert_eq(r.tracks.length(), 1)
  assert_eq(trb_program_tag(r, 1), Some("pmt_pid 0x100, pcr_pid 0x1FFF"))
}

///|
async test "trb PID·低值三位形态：PMT 0x0100、PCR 0x0101 → 标签保持「pmt_pid 0x100, pcr_pid 0x101」（< 0x1000 不补零、形态不变）" {
  let f = tst_psi_packet(0x0000, 0, tar_pat1()) +
    tst_psi_packet(
      0x0100,
      0,
      tar_pmt(program=1, version=0, pcr_pid=0x101, streams=[
        (0x81, 0x101, tar_reg_ac3()),
      ]),
    ) +
    tar_null()
  let r = @moodiainfo.probe(@moodiainfo.memory_reader(f))
  assert_eq(trb_program_tag(r, 1), Some("pmt_pid 0x100, pcr_pid 0x101"))
}

///|
async test "trb 夹具自检：trb_pat_to 三种 PID 的 PAT 整节 CRC 余 0、ES_info_length 恰等于可见字节（section_length = 9 + 13 + 4 = 26）、边界文件 188 / 192 整倍、无 program 0 标签" {
  assert_eq(tar_crc32(trb_pat_to(0x1000)), 0L)
  assert_eq(tar_crc32(trb_pat_to(0x0FFF)), 0L)
  assert_eq(tar_crc32(trb_pat_to(0x1FFE)), 0L)
  let bad_tail = tar_reg_ac3() + tst_hex("0504")
  assert_eq(bad_tail.length(), 8)
  let pmt = tar_pmt(program=1, version=0, pcr_pid=0x100, streams=[
    (0x81, 0x101, bad_tail),
  ])
  // ES 环 5 + 描述符 8 = 13；section_length = 9 + 13 + 4（CRC）= 26 → 低字节 0x1A
  assert_eq(pmt[2].to_int(), 0x1A)
  assert_eq(tar_crc32(pmt), 0L)
  let f = trb_file_ts([(0x81, 0x101, bad_tail)])
  assert_eq(f.length() % 188, 0)
  let m = trb_file_m2ts([(0x1B, 0x1011, b""), (0x81, 0x1100, bad_tail)])
  assert_eq(m.length() % 192, 0)
  assert_eq(
    trb_program_tag(@moodiainfo.probe(@moodiainfo.memory_reader(f)), 0),
    None,
  )
}

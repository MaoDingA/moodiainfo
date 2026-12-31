///|
// TS / M2TS 私有流按 AC-3 注册出音频轨（只改 ts.mbt 描述符识别与轨构造，旧测 / probe / CLI 不动）：黑盒经公开 probe + JSON。
// 规范（ETSI TS 102 366 V1.4.1 附录 A.2，原文版式文件 ts_102366v010401p 行号）：A.2.1（6294–6295）AC-3 的 stream_type shall be 0x81；
// A.2.3（6310–6325）registration_descriptor = tag 0x05、length 0x04、format_identifier 0x41432D33（"AC-3"），放在 TS_programme_map_section 里。
// ISO/IEC 13818-1（h222_201410.txt）2.6.8 registration descriptor（5241–5258）：format_identifier 32 位来自注册机构。
// 本单口径（保守，不是所有私有类型的通则）：只有「同一 ES 的 stream_type == 0x81 且本 ES 描述符界内结构完整、恰有一个注册描述符且为 05 04 41 43 2D 33」
// 才出音频轨 codec "ac3"；codec_id 仍写原始事实「stream_type 0x81, registration AC-3」；语言沿 ES 的 ISO 639 描述符；顺序、数值 PID 不变；
// 声道 / 采样率 / 码率 / 时长一律不从注册名推。0x06 + AC-3、0x81 无注册、仅节目级声明、其它注册、多注册冲突、长度 ≠ 4、描述符截断、节越界、坏 CRC
// 都保持原有保守回退（数据轨 / 节作废）。不扫 PES、不新增读取。
// 输入依据：两件授权 TS 样本的 PMT 实字节——h264_ac3_ts.ts（PID 0x1000）ES 环 `81 E1 01 F0 06 05 04 41 43 2D 33`；
// h264_ac3_m2ts.m2ts（PID 0x0100）ES 环 `81 F1 00 F0 06 05 04 41 43 2D 33`，节目级另有 05 04 "HDMV"。

///|
/// 独立 CRC_32/MPEG-2（0x04C11DB7、初值全 1、msb 先行、不反射；公开检验值 "123456789" → 0x0376E6E7）
fn tar_crc32(data : Bytes) -> Int64 {
  let mut c : Int64 = 0xFFFFFFFFL
  for i in 0..<data.length() {
    c = c ^ (data[i].to_int().to_int64() << 24)
    for _ in 0..<8 {
      c = if (c & 0x80000000L) != 0L {
        ((c << 1) & 0xFFFFFFFFL) ^ 0x04C11DB7L
      } else {
        (c << 1) & 0xFFFFFFFFL
      }
    }
  }
  c & 0xFFFFFFFFL
}

///|
fn tar_section(body : Bytes) -> Bytes {
  let crc = tar_crc32(body)
  body +
  Bytes::from_array([
    ((crc >> 24) & 0xFFL).to_byte(),
    ((crc >> 16) & 0xFFL).to_byte(),
    ((crc >> 8) & 0xFFL).to_byte(),
    (crc & 0xFFL).to_byte(),
  ])
}

///|
/// 1 节目 PAT：tsid 0x1234、v0、节目 1 → PMT PID 0x0100（PSI 收齐即停，读量可精确断言）
fn tar_pat1() -> Bytes {
  tar_section(tst_hex("00B00D1234C100000001E100"))
}

///|
/// AC-3 注册描述符 6 字节：05 04 41 43 2D 33
fn tar_reg_ac3() -> Bytes {
  tst_hex("050441432D33")
}

///|
/// ISO 639 语言描述符：0A 04 + 3 字母 + 00
fn tar_lang(code : String) -> Bytes {
  let c = code.to_array()
  Bytes::from_array([
    0x0A,
    0x04,
    c[0].to_int().to_byte(),
    c[1].to_int().to_byte(),
    c[2].to_int().to_byte(),
    0x00,
  ])
}

///|
/// PMT 节：节目号 / 版本 / PCR_PID / 节目级描述符 / ES 列表 (stream_type, pid, ES 描述符字节)；section_length = 9 + 节目级 + Σ(5 + ES) + 4；CRC 独立追加
fn tar_pmt(
  program~ : Int32,
  version~ : Int32,
  pcr_pid~ : Int32,
  prog_desc~ : Bytes = b"",
  streams~ : Array[(Int32, Int32, Bytes)],
) -> Bytes {
  let mut body_len = 9 + prog_desc.length() + 4
  for s in streams {
    body_len = body_len + 5 + s.2.length()
  }
  let out : Array[Byte] = [
    0x02,
    (0xB0 | ((body_len >> 8) & 0x0F)).to_byte(),
    (body_len & 0xFF).to_byte(),
    ((program >> 8) & 0xFF).to_byte(),
    (program & 0xFF).to_byte(),
    (0xC1 | ((version & 0x1F) << 1)).to_byte(),
    0x00,
    0x00,
    (0xE0 | ((pcr_pid >> 8) & 0x1F)).to_byte(),
    (pcr_pid & 0xFF).to_byte(),
    (0xF0 | ((prog_desc.length() >> 8) & 0x0F)).to_byte(),
    (prog_desc.length() & 0xFF).to_byte(),
  ]
  for b in prog_desc {
    out.push(b)
  }
  for s in streams {
    let (st, pid, desc) = s
    out.push(st.to_byte())
    out.push((0xE0 | ((pid >> 8) & 0x1F)).to_byte())
    out.push((pid & 0xFF).to_byte())
    out.push((0xF0 | ((desc.length() >> 8) & 0x0F)).to_byte())
    out.push((desc.length() & 0xFF).to_byte())
    for b in desc {
      out.push(b)
    }
  }
  tar_section(Bytes::from_array(out))
}

///|
/// 记录型 Reader：每次 (at, len, 实回) 入账并与期望计划逐次比对，只记首个差异
struct TarReader {
  data : Bytes
  plan : Array[(Int64, Int32)]
  log : Array[(Int64, Int32, Int32)]
  mut idx : Int32
  mut first_diff : String?
  mut bytes : Int64
}

///|
impl @moodiainfo.Reader for TarReader with fn length(self : TarReader) -> Int64 raise @moodiainfo.ReaderError {
  self.data.length().to_int64()
}

///|
impl @moodiainfo.Reader for TarReader with fn read(
  self : TarReader,
  at~ : Int64,
  len~ : Int32,
) -> Bytes raise @moodiainfo.ReaderError {
  if self.first_diff is None {
    if self.idx < self.plan.length() {
      let (eat, elen) = self.plan[self.idx]
      if eat != at || elen != len {
        self.first_diff = Some(
          "第 \{self.idx + 1} 次请求实际 (\{at},\{len}) 期望 (\{eat},\{elen})",
        )
      }
    } else {
      self.first_diff = Some(
        "多出第 \{self.idx + 1} 次请求 (\{at},\{len})",
      )
    }
  }
  self.idx = self.idx + 1
  let n = @moodiainfo.readable_count(
    length=self.data.length().to_int64(),
    at~,
    len~,
  )
  self.log.push((at, len, n))
  self.bytes = self.bytes + n.to_int64()
  self.data[at.to_int():(at + n.to_int64()).to_int()].to_owned()
}

///|
fn tar_reader(data : Bytes, plan : Array[(Int64, Int32)]) -> TarReader {
  { data, plan, log: [], idx: 0, first_diff: None, bytes: 0L, }
}

///|
/// 头窗两次读：16 + 512
fn tar_head_plan() -> Array[(Int64, Int32)] {
  [(0L, 16), (0L, 512)]
}

///|
fn tar_null() -> Bytes {
  tst_null_packet()
}

///|
/// 取轨的 (id, codec, codec_id, language)——不分轨种
fn tar_track_brief(
  t : @moodiainfo.Track,
) -> (Int32, String?, String?, String?) raise {
  match t {
    @moodiainfo.Track::Video(v) => (v.id, v.codec, v.codec_id, v.language)
    @moodiainfo.Track::Audio(a) => (a.id, a.codec, a.codec_id, a.language)
    @moodiainfo.Track::Data(d) => (d.id, d.codec, d.codec_id, d.language)
    _ => fail("unexpected track kind")
  }
}

///|
fn tar_is_audio(t : @moodiainfo.Track) -> Bool {
  t is @moodiainfo.Track::Audio(_)
}

///|
fn tar_is_data(t : @moodiainfo.Track) -> Bool {
  t is @moodiainfo.Track::Data(_)
}

///|
/// 轨种名（给断言消息用）
fn tar_kind_name(t : @moodiainfo.Track) -> String {
  match t {
    @moodiainfo.Track::Video(_) => "video"
    @moodiainfo.Track::Audio(_) => "audio"
    @moodiainfo.Track::Data(_) => "data"
    @moodiainfo.Track::Subtitle(_) => "subtitle"
    _ => "other"
  }
}

///|
/// 正例 ES 列表（节目 1、PCR 0x100）：AVC 0x100；0x81+AC-3 0x101；0x81 无注册 0x102；0x06+AC-3 0x103；
/// 0x81+其它注册 "DTS " 0x104；0x81+注册长度 5（AC-3 多一字节）0x105；0x81+两个 AC-3 注册 0x106；0x81+AC-3+语言 eng 0x107
fn tar_streams() -> Array[(Int32, Int32, Bytes)] {
  [
    (0x1B, 0x100, b""),
    (0x81, 0x101, tar_reg_ac3()),
    (0x81, 0x102, b""),
    (0x06, 0x103, tar_reg_ac3()),
    (0x81, 0x104, tst_hex("050444545320")),
    (0x81, 0x105, tst_hex("050541432D3300")),
    (0x81, 0x106, tar_reg_ac3() + tar_reg_ac3()),
    (0x81, 0x107, tar_reg_ac3() + tar_lang("eng")),
  ]
}

///|
/// 逐轨断言：只有 0x101 / 0x107 是音频（codec ac3、codec_id 原始事实、无采样率 / 声道 / 时长 / 码率），其余全数据轨
fn tar_expect_tracks(r : @moodiainfo.Report) -> Unit raise {
  assert_eq(r.tracks.length(), 8, msg="轨数 \{r.tracks.length()}")
  let ids = [0x100, 0x101, 0x102, 0x103, 0x104, 0x105, 0x106, 0x107]
  for i, id in ids {
    let t = r.tracks[i]
    let (tid, tcodec, tcid, _) = tar_track_brief(t)
    assert_eq(tid, id, msg="第 \{i} 条轨 ID")
    if id == 0x100 {
      let v = match t {
        @moodiainfo.Track::Video(v) => v
        _ => fail("0x100 应是视频轨，实际 \{tar_kind_name(t)}")
      }
      assert_eq((v.codec, v.codec_id), (Some("h264"), Some("stream_type 0x1B")))
    } else if id == 0x101 || id == 0x107 {
      let a = match t {
        @moodiainfo.Track::Audio(a) => a
        _ =>
          fail(
            "应判为音频轨（0x\{id.to_string()}），实际 \{tar_kind_name(t)} codec=\{tcodec.unwrap_or("-")} codec_id=\{tcid.unwrap_or("-")}",
          )
      }
      assert_eq(
        (a.codec, a.codec_id),
        (Some("ac3"), Some("stream_type 0x81, registration AC-3")),
      )
      assert_eq(
        (a.language, a.channels, a.sample_rate, a.bit_depth),
        (if id == 0x107 { Some("eng") } else { None }, None, None, None),
      )
      assert_eq(
        (a.duration, a.playback_duration, a.bitrate),
        (None, None, None),
      )
      assert_eq(a.title, None)
    } else {
      let d = match t {
        @moodiainfo.Track::Data(d) => d
        _ =>
          fail(
            "应判为数据轨（0x\{id.to_string()}），实际 \{tar_kind_name(t)} codec=\{tcodec.unwrap_or("-")} codec_id=\{tcid.unwrap_or("-")}",
          )
      }
      assert_eq(d.codec, None)
      let want = match id {
        0x100 => "stream_type 0x1B"
        0x102 => "stream_type 0x81"
        0x103 => "stream_type 0x06, registration AC-3"
        0x104 => "stream_type 0x81, registration DTS "
        0x105 => "stream_type 0x81, registration AC-3"
        _ => "stream_type 0x81, registration AC-3"
      }
      assert_eq(d.codec_id, Some(want), msg="0x\{id.to_string()}")
    }
  }
}

///|
async test "ac3reg 正例·TS 188：0x81+ES 级 05 04 41 43 2D 33 → 音频轨 codec ac3、codec_id 原始事实、无采样率 / 声道 / 时长 / 码率；0x81 无注册 / 0x06+AC-3 / 其它注册 / 长度 5 / 双注册 都仍是数据轨；顺序与数值 PID 不变；读量恰头窗 2 次 528 字节；JSON 同" {
  let f = tst_psi_packet(0x0000, 0, tar_pat1()) +
    tst_psi_packet(
      0x0100,
      0,
      tar_pmt(program=1, version=0, pcr_pid=0x100, streams=tar_streams()),
    ) +
    tar_null() +
    tar_null()
  assert_eq(f.length(), 4 * 188)
  let rd = tar_reader(f, tar_head_plan())
  let r = @moodiainfo.probe(rd)
  assert_eq(rd.first_diff, None, msg=rd.first_diff.unwrap_or(""))
  assert_eq(rd.log.length(), 2)
  assert_eq(rd.bytes, 528L)
  assert_eq(r.container, @moodiainfo.Container::MpegTs(false))
  tar_expect_tracks(r)
  let j = r.to_json_string(indent=0)
  assert_true(
    j.contains(
      "\"codec\":\"ac3\",\"codec_id\":\"stream_type 0x81, registration AC-3\"",
    ),
    msg=j,
  )
  assert_true(
    j.contains("\"id\":257,"),
    msg="JSON 轨 ID 应是数值 257（0x101）",
  )
  assert_true(
    j.contains("\"id\":263,"),
    msg="JSON 轨 ID 应是数值 263（0x107）",
  )
}

///|
async test "ac3reg 正例·M2TS 192：PMT 在 PID 0x0100、PCR 0x1011、ES 0x81 PID 0x1100 + 05 04 41 43 2D 33 → 音频轨 id 4352（数值）、codec ac3；视频 0x1011 → id 4113；容器 m2ts=true；读量头窗 2 次 528 字节" {
  let f = tst_m2ts(
    tst_psi_packet(0x0000, 0, tar_pat1()) +
    tst_psi_packet(
      0x0100,
      0,
      tar_pmt(
        program=1,
        version=0,
        pcr_pid=0x1011,
        prog_desc=tst_hex("050448444D56"),
        streams=[(0x1B, 0x1011, b""), (0x81, 0x1100, tar_reg_ac3())],
      ),
    ) +
    tar_null() +
    tar_null(),
  )
  assert_eq(f.length(), 4 * 192)
  let rd = tar_reader(f, tar_head_plan())
  let r = @moodiainfo.probe(rd)
  assert_eq(rd.first_diff, None, msg=rd.first_diff.unwrap_or(""))
  assert_eq((rd.log.length(), rd.bytes), (2, 528L))
  assert_eq(r.container, @moodiainfo.Container::MpegTs(true))
  assert_eq(r.tracks.length(), 2)
  let (vid, vcodec, _, _) = tar_track_brief(r.tracks[0])
  assert_eq((vid, vcodec), (0x1011, Some("h264")))
  let a = match r.tracks[1] {
    @moodiainfo.Track::Audio(a) => a
    _ => fail("0x1100 应为音频轨")
  }
  assert_eq(
    (a.id, a.codec, a.codec_id),
    (0x1100, Some("ac3"), Some("stream_type 0x81, registration AC-3")),
  )
  assert_eq(
    (a.channels, a.sample_rate, a.bitrate, a.duration),
    (None, None, None, None),
  )
  assert_true(
    r.to_json_string(indent=0).contains("\"id\":4352"),
    msg="JSON 轨 ID 应是数值 4352",
  )
}

///|
async test "ac3reg 保守回退·仅节目级声明：PMT 节目级描述符有 05 04 41 43 2D 33，ES 0x81 自己没有描述符 → 仍是数据轨 codec_id「stream_type 0x81」" {
  let f = tst_psi_packet(0x0000, 0, tar_pat1()) +
    tst_psi_packet(
      0x0100,
      0,
      tar_pmt(program=1, version=0, pcr_pid=0x100, prog_desc=tar_reg_ac3(), streams=[
        (0x81, 0x101, b""),
      ]),
    ) +
    tar_null()
  let r = @moodiainfo.probe(@moodiainfo.memory_reader(f))
  assert_eq(r.tracks.length(), 1)
  assert_true(tar_is_data(r.tracks[0]))
  let (_, codec, cid, _) = tar_track_brief(r.tracks[0])
  assert_eq((codec, cid), (None, Some("stream_type 0x81")))
}

///|
async test "ac3reg 保守回退·ES 描述符截断：ES_info_length 5、注册描述符 05 04 但只剩 3 字节格式标识（41 43 2D）→ 节本身合法，该 ES 仍是数据轨，codec_id 不写注册" {
  let f = tst_psi_packet(0x0000, 0, tar_pat1()) +
    tst_psi_packet(
      0x0100,
      0,
      tar_pmt(program=1, version=0, pcr_pid=0x100, streams=[
        (0x1B, 0x100, b""),
        (0x81, 0x101, tst_hex("050441432D")),
      ]),
    ) +
    tar_null()
  let r = @moodiainfo.probe(@moodiainfo.memory_reader(f))
  assert_eq(r.tracks.length(), 2)
  let (_, codec, cid, _) = tar_track_brief(r.tracks[1])
  assert_eq(
    (tar_is_data(r.tracks[1]), codec, cid),
    (true, None, Some("stream_type 0x81")),
  )
}

///|
async test "ac3reg 保守回退·描述符尾巴多 1 字节（结构不完整）：05 04 41 43 2D 33 后跟 1 个孤立字节（不是完整描述符头）→ 数据轨，codec_id 仍记注册原文" {
  let f = tst_psi_packet(0x0000, 0, tar_pat1()) +
    tst_psi_packet(
      0x0100,
      0,
      tar_pmt(program=1, version=0, pcr_pid=0x100, streams=[
        (0x81, 0x101, tar_reg_ac3() + Bytes::make(1, 0xFF)),
      ]),
    ) +
    tar_null()
  let r = @moodiainfo.probe(@moodiainfo.memory_reader(f))
  assert_eq(r.tracks.length(), 1)
  assert_true(tar_is_data(r.tracks[0]))
  let (_, codec, cid, _) = tar_track_brief(r.tracks[0])
  assert_eq((codec, cid), (None, Some("stream_type 0x81, registration AC-3")))
}

///|
async test "ac3reg 保守回退·ES_info_length 越界整节作废：ES 声明 6 字节描述符但节在此截断 → 零轨（bad_sections），不是音频轨" {
  let good = tar_pmt(program=1, version=0, pcr_pid=0x100, streams=[
    (0x1B, 0x100, b""),
    (0x81, 0x101, tar_reg_ac3()),
  ])
  // 把节尾截掉 10 字节（描述符 6 + CRC 4）再补一个 CRC：ES 环声明越界 → 整节按坏节处理
  let cut = good[0:good.length() - 10].to_owned()
  let bad = tar_section(cut)
  let f = tst_psi_packet(0x0000, 0, tar_pat1()) +
    tst_psi_packet(0x0100, 0, bad) +
    tar_null()
  let r = @moodiainfo.probe(@moodiainfo.memory_reader(f))
  assert_eq(r.tracks.length(), 0)
}

///|
async test "ac3reg 保守回退·坏 CRC：PMT（含 0x81+AC-3）CRC 错 → 整节不认（bad_crc 1）、零轨；版本 0 合法在前、坏 CRC 的版本 1 在后 → 仍是版本 0 的音频轨" {
  let pmt = tar_pmt(program=1, version=0, pcr_pid=0x100, streams=[
    (0x1B, 0x100, b""),
    (0x81, 0x101, tar_reg_ac3()),
  ])
  let corrupted = pmt[0:pmt.length() - 1].to_owned() + Bytes::from_array([0x00])
  let f1 = tst_psi_packet(0x0000, 0, tar_pat1()) +
    tst_psi_packet(0x0100, 0, corrupted) +
    tar_null()
  let r1 = @moodiainfo.probe(@moodiainfo.memory_reader(f1))
  assert_eq(r1.tracks.length(), 0)
  assert_true(
    r1.to_json_string(indent=0).contains("bad_crc 1"),
    msg="应记 bad_crc",
  )
  // 版本 0 合法、版本 1 坏 CRC：用 2 节目 PAT 让遍历继续到第 3 包
  let pmt_v1 = tar_pmt(program=1, version=1, pcr_pid=0x100, streams=[
    (0x1B, 0x100, b""),
    (0x81, 0x101, b""),
  ])
  let v1_bad = pmt_v1[0:pmt_v1.length() - 1].to_owned() +
    Bytes::from_array([0x00])
  let f2 = tst_psi_packet(0x0000, 0, tst_pat()) +
    tst_psi_packet(0x0100, 0, pmt) +
    tst_psi_packet(0x0100, 1, v1_bad) +
    tar_null()
  let r2 = @moodiainfo.probe(@moodiainfo.memory_reader(f2))
  assert_eq(r2.tracks.length(), 2)
  assert_true(tar_is_audio(r2.tracks[1]))
  let (_, codec, cid, _) = tar_track_brief(r2.tracks[1])
  assert_eq(
    (codec, cid),
    (Some("ac3"), Some("stream_type 0x81, registration AC-3")),
  )
}

///|
async test "ac3reg PMT 换版：版本 0（0x81+AC-3）→ 版本 1 同 PID 去掉注册 → 最终数据轨；反过来版本 1 加注册 → 最终音频轨；版本重发同内容忽略" {
  let v0_reg = tar_pmt(program=1, version=0, pcr_pid=0x100, streams=[
    (0x81, 0x101, tar_reg_ac3()),
  ])
  let v1_noreg = tar_pmt(program=1, version=1, pcr_pid=0x100, streams=[
    (0x81, 0x101, b""),
  ])
  let v1_reg = tar_pmt(program=1, version=1, pcr_pid=0x100, streams=[
    (0x81, 0x101, tar_reg_ac3()),
  ])
  let f1 = tst_psi_packet(0x0000, 0, tst_pat()) +
    tst_psi_packet(0x0100, 0, v0_reg) +
    tst_psi_packet(0x0100, 1, v1_noreg) +
    tar_null()
  let r1 = @moodiainfo.probe(@moodiainfo.memory_reader(f1))
  assert_eq(r1.tracks.length(), 1)
  assert_true(tar_is_data(r1.tracks[0]))
  let (_, c1, cid1, _) = tar_track_brief(r1.tracks[0])
  assert_eq((c1, cid1), (None, Some("stream_type 0x81")))
  let v0_noreg = tar_pmt(program=1, version=0, pcr_pid=0x100, streams=[
    (0x81, 0x101, b""),
  ])
  let f2 = tst_psi_packet(0x0000, 0, tst_pat()) +
    tst_psi_packet(0x0100, 0, v0_noreg) +
    tst_psi_packet(0x0100, 1, v1_reg) +
    tar_null()
  let r2 = @moodiainfo.probe(@moodiainfo.memory_reader(f2))
  assert_eq(r2.tracks.length(), 1)
  assert_true(tar_is_audio(r2.tracks[0]))
  let (_, c2, cid2, _) = tar_track_brief(r2.tracks[0])
  assert_eq(
    (c2, cid2),
    (Some("ac3"), Some("stream_type 0x81, registration AC-3")),
  )
  // 同版本重发忽略：v1 注册版重发一次 → 仍一条音频轨
  let f3 = tst_psi_packet(0x0000, 0, tst_pat()) +
    tst_psi_packet(0x0100, 0, v0_noreg) +
    tst_psi_packet(0x0100, 1, v1_reg) +
    tst_psi_packet(0x0100, 2, v1_reg) +
    tar_null()
  let r3 = @moodiainfo.probe(@moodiainfo.memory_reader(f3))
  assert_eq(r3.tracks.length(), 1)
  assert_true(tar_is_audio(r3.tracks[0]))
}

///|
async test "ac3reg 同 PMT 重复 ES PID：0x81+AC-3 的 0x101 出现两次（第二次无注册）→ 只留第一条 → 一条音频轨；相邻 0x81 无注册 / 0x06+AC-3 互不串扰" {
  let f = tst_psi_packet(0x0000, 0, tar_pat1()) +
    tst_psi_packet(
      0x0100,
      0,
      tar_pmt(program=1, version=0, pcr_pid=0x100, streams=[
        (0x81, 0x101, tar_reg_ac3()),
        (0x81, 0x101, b""),
        (0x81, 0x102, b""),
        (0x06, 0x103, tar_reg_ac3()),
      ]),
    ) +
    tar_null()
  let r = @moodiainfo.probe(@moodiainfo.memory_reader(f))
  assert_eq(r.tracks.length(), 3)
  assert_true(tar_is_audio(r.tracks[0]))
  assert_true(tar_is_data(r.tracks[1]))
  assert_true(tar_is_data(r.tracks[2]))
  let (id0, c0, cid0, _) = tar_track_brief(r.tracks[0])
  assert_eq(
    (id0, c0, cid0),
    (0x101, Some("ac3"), Some("stream_type 0x81, registration AC-3")),
  )
  let (_, c1, cid1, _) = tar_track_brief(r.tracks[1])
  assert_eq((c1, cid1), (None, Some("stream_type 0x81")))
  let (_, c2, cid2, _) = tar_track_brief(r.tracks[2])
  assert_eq((c2, cid2), (None, Some("stream_type 0x06, registration AC-3")))
}

///|
async test "ac3reg 夹具自检：独立 CRC 公开检验值、PAT 字面量余 0、PMT 整节余 0；每个包 188 / M2TS 192 打头 0x47（第 5 字节）" {
  assert_eq(tar_crc32(b"123456789"), 0x0376E6E7L)
  assert_eq(tar_crc32(tst_pat()), 0L)
  assert_eq(tar_crc32(tar_pat1()), 0L)
  let pmt = tar_pmt(program=1, version=0, pcr_pid=0x100, streams=tar_streams())
  assert_eq(tar_crc32(pmt), 0L)
  let f = tst_psi_packet(0x0000, 0, tar_pat1()) + tst_psi_packet(0x0100, 0, pmt)
  assert_eq(f.length(), 376)
  assert_eq(f[0].to_int(), 0x47)
  assert_eq(f[188].to_int(), 0x47)
  let m = tst_m2ts(f)
  assert_eq(m.length(), 384)
  assert_eq(m[4].to_int(), 0x47)
  assert_eq(m[196].to_int(), 0x47)
  assert_eq(tar_reg_ac3(), tst_hex("050441432D33"))
}

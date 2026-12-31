///|
// MPEG-TS（M2TS 形态）文本报告与 JSON 的 CLI 用例（ts1；cmd/main 只在 native 构建）。
// 夹具独立于 src/ts_test.mbt：M2TS（每包 4 字节 TP_extra_header + 188）、tsid 0x0001、节目 5 / 6、
// stream_type 0x03 / 0x02 / 0x0F（deu）/ 0x06（注册 Opus）/ 0x05 / 0x0B；PSI 节按 16 进制字面量写死，
// section_length 手算、CRC_32/MPEG-2 由独立的 python 实现算好。不拿 mxf 的 CLI 件、不复用包内常量。

///|
fn tsc_hex(hex : String) -> Bytes {
  let out : Array[Byte] = []
  let mut i = 0
  while i + 1 < hex.length() {
    let hi = hex[i].to_int()
    let lo = hex[i + 1].to_int()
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
/// PSI 包（afc 01、负载起始、pointer_field 0 + 节 + 0xFF 填充）
fn tsc_psi_packet(pid : Int32, section : Bytes) -> Bytes {
  let b1 = 0x40 | ((pid >> 8) & 0x1F)
  let head = Bytes::from_array([
    0x47,
    b1.to_byte(),
    (pid & 0xFF).to_byte(),
    0x10,
  ])
  head + b"\x00" + section + Bytes::make(183 - section.length(), 0xFF)
}

///|
/// 空包（PID 0x1FFF）与一条 PES（PID 0x68，带适配字段）
fn tsc_null_packet() -> Bytes {
  Bytes::from_array([0x47, 0x1F, 0xFF, 0x10]) + Bytes::make(184, 0xFF)
}

///|
fn tsc_pes_packet(pid : Int32) -> Bytes {
  let b1 = 0x40 | ((pid >> 8) & 0x1F)
  Bytes::from_array([0x47, b1.to_byte(), (pid & 0xFF).to_byte(), 0x30]) +
  Bytes::from_array([0x07, 0x50, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00]) +
  b"\x00\x00\x01\xE0\x00\x00\x84\x00\x00" +
  Bytes::make(184 - 8 - 9, 0xFF)
}

///|
/// M2TS 整份文件：PAT、PMT5、PMT6、空包、PES，每包前 4 字节前缀（0x20 00 00 00）
fn tsc_file() -> Bytes {
  let pat = tsc_hex("00B0110001C100000005E0650006E06666D854EB")
  let pmt5 = tsc_hex(
    "02B0220005C10000E067F00003E067F00002E068F0000FE069F0060A046465750112643E20",
  )
  let pmt6 = tsc_hex(
    "02B0220006C10000E06AF00006E06AF00605044F70757305E06BF0000BE06CF0007FDC09AE",
  )
  let packets = tsc_psi_packet(0x0000, pat) +
    tsc_psi_packet(0x0065, pmt5) +
    tsc_psi_packet(0x0066, pmt6) +
    tsc_null_packet() +
    tsc_pes_packet(0x0068)
  let out : Array[Byte] = []
  let mut i = 0
  while i < packets.length() {
    for k in [0x20, 0x00, 0x00, 0x00] {
      out.push(k.to_byte())
    }
    for k in 0..<188 {
      out.push(packets[i + k])
    }
    i = i + 188
  }
  Bytes::from_array(out)
}

///|
async test "M2TS CLI 文本报告（ts1）：容器 M2TS、文件大小；节目 5 三条轨（MPEG-1 音频 0x67 / MPEG-2 视频 0x68 分辨率未知 / AAC 0x69 deu）、节目 6 三条数据轨（Opus 注册 / 0x05 / 0x0B）；时长帧率码率不印；标签 transport_stream_id = 1 与两个节目的 PMT / PCR PID" {
  let f = tsc_file()
  let r = @moodiainfo.probe(@moodiainfo.memory_reader(f))
  let t = text_report("tsc1.m2ts", r)
  assert_true(t.contains("容器：M2TS"))
  assert_true(t.contains("文件大小：\{f.length()} 字节"))
  assert_true(
    t.contains(
      "音频轨 #103  编码：mpeg1audio  编码标识：「stream_type 0x03」",
    ),
  )
  assert_true(
    t.contains(
      "视频轨 #104  编码：mpeg2video  编码标识：「stream_type 0x02」",
    ),
  )
  assert_true(t.contains("分辨率：未知"))
  assert_true(
    t.contains(
      "音频轨 #105  编码：aac  编码标识：「stream_type 0x0F」  语言：deu",
    ),
  )
  assert_true(
    t.contains(
      "数据轨 #106  编码：未知  编码标识：「stream_type 0x06, registration Opus」",
    ),
  )
  assert_true(
    t.contains(
      "数据轨 #107  编码：未知  编码标识：「stream_type 0x05」",
    ),
  )
  assert_true(
    t.contains(
      "数据轨 #108  编码：未知  编码标识：「stream_type 0x0B」",
    ),
  )
  assert_true(t.contains("标签：transport_stream_id = 1"))
  assert_true(t.contains("标签：program 5 = pmt_pid 0x065, pcr_pid 0x067"))
  assert_true(t.contains("标签：program 6 = pmt_pid 0x066, pcr_pid 0x06A"))
  assert_false(t.contains("帧率："))
  assert_false(t.contains("码率："))
  assert_false(t.contains("源时长："))
  assert_false(t.contains("psi_scan"))
}

///|
async test "M2TS CLI JSON（--json 出口 probe_report json=true）：kind mpeg_ts / label M2TS / file_size / duration null；六条轨 kind、id、codec、codec_id、language；三条标签；tracks 恰六条" {
  let f = tsc_file()
  let reader = @moodiainfo.memory_reader(f)
  let r = probe_report(reader, json=true)
  let j = r.to_json_string(indent=0)
  assert_true(j.contains("\"kind\":\"mpeg_ts\",\"label\":\"M2TS\""))
  assert_true(j.contains("\"file_size\":\{f.length()}"))
  assert_true(j.contains("\"duration\":null,\"bitrate\":null"))
  assert_true(
    j.contains(
      "\"kind\":\"audio\",\"id\":103,\"codec\":\"mpeg1audio\",\"codec_id\":\"stream_type 0x03\"",
    ),
  )
  assert_true(
    j.contains(
      "\"kind\":\"video\",\"id\":104,\"codec\":\"mpeg2video\",\"codec_id\":\"stream_type 0x02\"",
    ),
  )
  assert_true(
    j.contains(
      "\"codec\":\"aac\",\"codec_id\":\"stream_type 0x0F\",\"title\":null,\"language\":\"deu\"",
    ),
  )
  assert_true(
    j.contains(
      "\"kind\":\"data\",\"id\":106,\"codec\":null,\"codec_id\":\"stream_type 0x06, registration Opus\"",
    ),
  )
  assert_true(j.contains("\"key\":\"transport_stream_id\",\"value\":\"1\""))
  assert_true(
    j.contains(
      "\"key\":\"program 6\",\"value\":\"pmt_pid 0x066, pcr_pid 0x06A\"",
    ),
  )
  assert_eq(r.tracks.length(), 6)
  // 增量 2 = ts_packet_stats + pes 0x068（夹具里唯一一个绑定 PES 包；PCR_PID 0x06A 上没有 PCR 包）
  assert_eq(r.tags.length(), 5)
  assert_eq(r.tags[3].key, "ts_packet_stats")
  assert_eq(r.tags[4].key, "pes 0x068")
}

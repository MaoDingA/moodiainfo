///|
// MPEG-2 PS 文本报告与 JSON 的 CLI 用例（ps1；cmd/main 只在 native 构建）。
// 夹具独立于 src/ps_test.mbt：pack 头（速率 64、填充 1 字节 0xFF）、系统头（rate_bound 128、音视频各 1 条）、
// PSM v0（0x1B → 0xE0、0x0F → 0xC0 带 ISO 639 deu）、视频 PES 带 PTS+DTS（前缀 '0011' / '0001'）、音频 PES 无时间戳、终止码 B9。
// 结构按 ITU-T H.222.0 (10/2014) Table 2-39 / 2-40 / 2-41 / 2-21 手排；PSM 的 CRC_32/MPEG-2 由 验证记录/tools/ps_crc.mbtx 独立算好。
// 不拿 ts 的 CLI 件、不复用包内常量。

///|
fn psc_hex(hex : String) -> Bytes {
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
/// pack 头 14 字节 + 1 字节填充（0xFF）：SCR 0、速率 64、reserved 11111、stuffing 1
fn psc_pack() -> Bytes {
  psc_hex("000001BA440004000401000103F9FF")
}

///|
/// 系统头：rate_bound 128、audio_bound 1 / fixed 0 / CSPS 0、lock 0 0 / video_bound 1、reserved 1111111；条目音频 0xC0 + 视频 0xE0
fn psc_sys() -> Bytes {
  psc_hex("000001BB000C80010104217FC0C020E0E028")
}

///|
/// PSM v0：0x1B → 0xE0、0x0F → 0xC0（语言描述符 0A 04 "deu" 00）
fn psc_psm() -> Bytes {
  psc_hex("000001BC0018A0FF0000000E1BE000000FC000060A0464657500F9F69651")
}

///|
/// 视频 PES（0xE0）：PTS+DTS（PTS_DTS_flags '11'、PTS 前缀 '0011'、DTS 前缀 '0001'、PTS 0 / DTS 0），载荷 2 字节
fn psc_pes_video() -> Bytes {
  psc_hex("000001E0000F80C00A310001000111000100010000")
}

///|
/// 音频 PES（0xC0）：无时间戳，载荷 6 字节
fn psc_pes_audio() -> Bytes {
  psc_hex("000001C00009800000FFFFFFFFFFFF")
}

///|
/// 整份文件：pack、系统头、PSM、PES × 2、第二个 pack（无系统头）、PES × 2、终止码
fn psc_file() -> Bytes {
  psc_pack() +
  psc_sys() +
  psc_psm() +
  psc_pes_video() +
  psc_pes_audio() +
  psc_pack() +
  psc_pes_video() +
  psc_pes_audio() +
  psc_hex("000001B9")
}

///|
async test "PS CLI 文本报告（ps1）：容器 MPEG-PS、文件大小；视频 #224 h264（stream_type 0x1B）、音频 #192 aac（0x0F）deu；分辨率未知；时长帧率码率不印；标签 system_header 与 PSM 版本" {
  let f = psc_file()
  let r = @moodiainfo.probe(@moodiainfo.memory_reader(f))
  let t = text_report("psc1.mpg", r)
  assert_true(t.contains("容器：MPEG-PS"))
  assert_true(t.contains("文件大小：\{f.length()} 字节"))
  assert_true(
    t.contains(
      "视频轨 #224  编码：h264  编码标识：「stream_type 0x1B」",
    ),
  )
  assert_true(
    t.contains(
      "音频轨 #192  编码：aac  编码标识：「stream_type 0x0F」  语言：deu",
    ),
  )
  assert_true(t.contains("分辨率：未知"))
  assert_true(
    t.contains(
      "标签：system_header = rate_bound 128, audio_bound 1, video_bound 1, fixed_flag 0, CSPS_flag 0, audio_lock 0, video_lock 0",
    ),
  )
  assert_true(t.contains("标签：program_stream_map_version = 0"))
  assert_false(t.contains("帧率："))
  assert_false(t.contains("码率："))
  assert_false(t.contains("源时长："))
  assert_false(t.contains("ps_scan"))
}

///|
async test "PS CLI JSON（probe_report json=true）：kind mpeg_ps / label MPEG-PS / file_size / duration null / bitrate null；两条轨 kind、id、codec、codec_id、language；两条标签；tracks 恰两条" {
  let f = psc_file()
  let reader = @moodiainfo.memory_reader(f)
  let r = probe_report(reader, json=true)
  let j = r.to_json_string(indent=0)
  assert_true(j.contains("\"kind\":\"mpeg_ps\",\"label\":\"MPEG-PS\""))
  assert_true(j.contains("\"file_size\":\{f.length()}"))
  assert_true(j.contains("\"duration\":null,\"bitrate\":null"))
  assert_true(
    j.contains(
      "\"kind\":\"video\",\"id\":224,\"codec\":\"h264\",\"codec_id\":\"stream_type 0x1B\"",
    ),
  )
  assert_true(
    j.contains(
      "\"kind\":\"audio\",\"id\":192,\"codec\":\"aac\",\"codec_id\":\"stream_type 0x0F\",\"title\":null,\"language\":\"deu\"",
    ),
  )
  assert_true(
    j.contains(
      "\"key\":\"system_header\",\"value\":\"rate_bound 128, audio_bound 1, video_bound 1, fixed_flag 0, CSPS_flag 0, audio_lock 0, video_lock 0\"",
    ),
  )
  assert_true(
    j.contains("\"key\":\"program_stream_map_version\",\"value\":\"0\""),
  )
  assert_eq(r.tracks.length(), 2)
  assert_eq(r.tags.length(), 2)
}

///|
// ts_mpeg2video2 · 主例场景 A 的 CLI 文本白盒（复核意见：按包构造、不嵌整段十六进制）：同一字节序列（本实现
// 验证记录/41d_scene_a_hex.txt，由黑盒 ts_mpeg2video_slot2_vec_test.mbt 打印；25 个 188 包 = 4700 B）对 V 副本、M 副本与本实现各跑一次——
// V 与本实现过、M 须败在旧音轨字段。cmd/main 包拿不到 src 测试助手，所以每包只用 tsc_hex 解短的非填充段（TS 头 / PES 头 / 帧头 / 节），
// 帧体与填充用定长 00 / FF 补齐，重复包只换 PID / CC：
//   1 空包；2 PAT；3 PMT（指针 00 后节直接 02B07A…：17 流 = AAC 5 B 条目 ×6、AC-3 11 B 条目 ×4〔带注册描述符 06 05 "AC-3"〕、AVC / HEVC / 0x03 / 0x02 / 0x1B 各 5 B
//   + CRC 860739B6）；4–9 AAC 0x110–0x115（各 PID 首包 CC 0；PES 头 9 B〔长 0x00A3〕+ 两帧：ADTS 头 7 B + 73 零 ×2 = 169 B，FF 填 15）；
//   10–17 AC-3 0x140–0x143（首包满 184：PES 头 9 + 同步帧头 7 + 121 零 + 第二同步帧头 7 + 40 零；续包 CC 1：81 零 + FF）；18–19 AVC 0x101 / 0x103；
//   20–21 HEVC 0x102 / 0x104；22–23 MPEG 音频 0x120（首包满 184：PES 头 14 + FFFB18 + 141 零 + FFFB18 + 23 零；续包 CC 1：118 零 + FF）；
//   24 MPEG-2 视频 0x121；25 AVC 0x130 最后到。文本按轨号分段精确核 0x120 / 0x121 / 0x130。
//（复核补核 8 处：包 3 多一个 00、AAC CC、AC-3 36→40 / 85→81、MPEG 音频 142→141 / 22→23 / 122→118——全部按 41d 逐包 cmp 定位后改正）

///|
/// 一个 188 包：TS 头 + 正文 + FF 填满
fn tm2c_pkt(pid : Int32, pusi : Bool, cc : Int32, body : Bytes) -> Bytes {
  let b1 = (if pusi { 0x40 } else { 0 }) | ((pid >> 8) & 0x1F)
  let head = Bytes::from_array([
    0x47,
    b1.to_byte(),
    (pid & 0xFF).to_byte(),
    (0x10 | (cc & 0x0F)).to_byte(),
  ])
  head + body + Bytes::make(184 - body.length(), 0xFF)
}

///|
/// 场景 A 整文件（4700 B = 25 × 188）
fn tm2c_scene_a() -> Bytes {
  let null = Bytes::from_array([0x47, 0x1F, 0xFF, 0x10]) +
    Bytes::make(184, 0xFF)
  let pat = tm2c_pkt(
    0x0000,
    true,
    0,
    b"\x00" + tsc_hex("00B00D1234C100000001E100D3334B64"),
  )
  // AC-3 条目带注册描述符（06 05 "AC-3"，ES_info_length 0x006 → 11 B）
  let entries = "0FE110F0000FE111F0000FE112F0000FE113F0000FE114F0000FE115F000" +
    "81E140F006050441432D3381E141F006050441432D3381E142F006050441432D3381E143F006050441432D33" +
    "1BE101F0001BE103F00024E102F00024E104F00003E120F00002E121F0001BE130F000"
  let pmt = tm2c_pkt(
    0x0100,
    true,
    0,
    b"\x00" + tsc_hex("02B07A0001C10000E100F000" + entries + "860739B6"),
  )
  let adts_hdr = tsc_hex("FFF14C800A1FFC0")
  let aac_body = tsc_hex("000001C000A3800000") +
    adts_hdr +
    Bytes::make(73, 0x00) +
    adts_hdr +
    Bytes::make(73, 0x00)
  let ac3_hdr = tsc_hex("0B770000004040")
  // 首包满 184：PES 头 9 + 同步帧头 7 + 121 零 + 第二同步帧头 7 + 40 零；续包 81 零 + FF（PES 长 0x0103 = 负载 256 = 128 × 2）
  let ac3_first = tsc_hex("000001BD0103800000") +
    ac3_hdr +
    Bytes::make(121, 0x00) +
    ac3_hdr +
    Bytes::make(40, 0x00)
  let ac3_rest = Bytes::make(81, 0x00)
  let avc_body = tsc_hex(
    "000001E00000808005210005BF21000000010910000000016764C00AACB42134200000002000000290800000000168CE3880000000016588840021",
  )
  let hevc_body = tsc_hex(
    "000001E00000808005210005BF210000000140010C000000000000000001420101014000000300B0000003000003001EA0208105EB924DAC800000014401C00000000000012601AF06004000",
  )
  let mp3_hdr = tsc_hex("FFFB18")
  // 首包满 184：PES 头 14 + FFFB18 + 141 零 + FFFB18 + 23 零；续包 118 零 + FF（PES 长 0x0128 = 负载 288 = 144 × 2）
  let mpa_first = tsc_hex("000001C00128808005210005BF21") +
    mp3_hdr +
    Bytes::make(141, 0x00) +
    mp3_hdr +
    Bytes::make(23, 0x00)
  let mpa_rest = Bytes::make(118, 0x00)
  let m2v_body = tsc_hex(
    "000001E0002D808005210005BF21000001B32D024023FFFFE118000001B5148A00010000000001B80000080000000100000100",
  )
  let out = null + pat + pmt
  let mut s = out
  // 每个 AAC 流的首包 CC 都是 0（不同 PID 各自计数）
  for i in 0..<6 {
    s = s + tm2c_pkt(0x110 + i, true, 0, aac_body)
  }
  for i in 0..<4 {
    s = s + tm2c_pkt(0x140 + i, true, 0, ac3_first)
    s = s + tm2c_pkt(0x140 + i, false, 1, ac3_rest)
  }
  s = s + tm2c_pkt(0x101, true, 0, avc_body)
  s = s + tm2c_pkt(0x103, true, 0, avc_body)
  s = s + tm2c_pkt(0x102, true, 0, hevc_body)
  s = s + tm2c_pkt(0x104, true, 0, hevc_body)
  s = s + tm2c_pkt(0x120, true, 0, mpa_first)
  s = s + tm2c_pkt(0x120, false, 1, mpa_rest)
  s = s + tm2c_pkt(0x121, true, 0, m2v_body)
  s = s + tm2c_pkt(0x130, true, 0, avc_body)
  s
}

///|
/// `t[from..to)` 里有没有 `needle`（按 UTF-16 码元逐个比）
fn tm2c_has(t : String, from : Int32, to : Int32, needle : String) -> Bool {
  let m = needle.length()
  let mut i = from
  let mut found = false
  while i + m <= to && !found {
    let mut same = true
    let mut k = 0
    while k < m && same {
      if t[i + k] != needle[k] {
        same = false
      }
      k = k + 1
    }
    if same {
      found = true
    }
    i = i + 1
  }
  found
}

///|
/// 文本里以 `header` 起的那条轨段 [start, end)：end = 下一条轨头 / 标签段 / 文件头的起点；找不到 → (-1, -1)（按轨号分段精确核）
fn tm2c_block(t : String, header : String) -> (Int32, Int32) {
  let n = t.length()
  let m = header.length()
  let mut start = -1
  if !tm2c_has(t, 0, n, header) {
    return (-1, -1)
  }
  let mut i = 0
  while i + m <= n && start < 0 {
    if tm2c_has(t, i, i + m, header) {
      start = i
    }
    i = i + 1
  }
  let stops : Array[String] = [
    "\n音频轨 #", "\n视频轨 #", "\n字幕轨 #", "\n标签：", "\n文件：",
  ]
  let mut end = n
  for st in stops {
    let sm = st.length()
    let mut j = start + m
    while j + sm <= n {
      if tm2c_has(t, j, j + sm, st) {
        if j < end {
          end = j
        }
        break
      }
      j = j + 1
    }
  }
  (start, end)
}

///|
async test "ts_mpeg2video2 CLI 文本（场景 A 按包构造，4700 B）：0x120 mpeg1audio 段「采样率：32000 Hz」「声道数：2」且紧接 0x121 段；0x121 mpeg2video 段「分辨率：未知」且无音频行；0x130 h264 段「分辨率：64 × 64 像素」；对 V 副本与本实现文本一致、M 副本须败在 0x120 的音频字段" {
  let f = tm2c_scene_a()
  assert_eq(f.length(), 4700)
  let r = @moodiainfo.probe(@moodiainfo.memory_reader(f))
  assert_eq(r.tracks.length(), 17)
  let t = text_report("slot_a.ts", r)
  let (s120, e120) = tm2c_block(t, "音频轨 #288  编码：")
  let (s121, e121) = tm2c_block(t, "视频轨 #289  编码：")
  let (s130, e130) = tm2c_block(t, "视频轨 #304  编码：")
  assert_true(s120 >= 0, msg=t)
  assert_true(tm2c_has(t, s120, e120, "mpeg1audio"), msg=t)
  assert_true(
    tm2c_has(t, s120, e120, "采样率：32000 Hz"),
    msg="0x120 段无 32000：\{t}",
  )
  assert_true(tm2c_has(t, s120, e120, "声道数：2"), msg=t)
  assert_false(tm2c_has(t, s120, e120, "分辨率"), msg=t)
  assert_true(s121 >= 0, msg=t)
  assert_true(tm2c_has(t, s121, e121, "mpeg2video"), msg=t)
  assert_true(
    tm2c_has(t, s121, e121, "分辨率：未知"),
    msg="0x121 段应留空：\{t}",
  )
  assert_false(tm2c_has(t, s121, e121, "采样率"), msg=t)
  assert_false(tm2c_has(t, s121, e121, "帧率"), msg=t)
  assert_true(s130 >= 0, msg=t)
  assert_true(tm2c_has(t, s130, e130, "h264"), msg=t)
  assert_true(tm2c_has(t, s130, e130, "分辨率：64 × 64 像素"), msg=t)
  // 顺序：0x120 段末（停在 "\n视频轨 #" 的换行处）紧接 0x121 段头（轨按 PID 顺序出）
  assert_eq(e120 + 1, s121, msg="0x120 段应紧接 0x121 段")
  assert_true(t.contains("声道数：2\n视频轨 #289  编码："), msg=t)
  let a = tse_audio_track(r, 0x120)
  let ga = match a.codec {
    Some(x) => x
    None => "none"
  }
  assert_eq(
    (ga, a.sample_rate.unwrap(), a.channels.unwrap()),
    ("mpeg1audio", 32000, 2),
  )
  let v = tse_video_track(r, 0x121)
  let gv = match v.codec {
    Some(x) => x
    None => "none"
  }
  assert_eq((gv, v.width, v.height), ("mpeg2video", 0, 0))
  let w = tse_video_track(r, 0x130)
  let gw = match w.codec {
    Some(x) => x
    None => "none"
  }
  assert_eq((gw, w.width, w.height), ("h264", 64, 64))
}

///|
/// 大写十六进制（与黑盒 tm2_nib 同法：字面量分支，不用 Char 码点）
fn tm2c_nib(x : Int32) -> String {
  if x < 10 {
    match x {
      0 => "0"
      1 => "1"
      2 => "2"
      3 => "3"
      4 => "4"
      5 => "5"
      6 => "6"
      7 => "7"
      8 => "8"
      _ => "9"
    }
  } else {
    match x {
      10 => "A"
      11 => "B"
      12 => "C"
      13 => "D"
      14 => "E"
      _ => "F"
    }
  }
}

///|
/// 整文件十六进制打印（与黑盒 SCENE_A_HEX 同格式），供逐包 / 整件比对 验证记录/41d_scene_a_hex.txt
test "ts_mpeg2video2 场景 A 按包构造的整文件十六进制打印（须与黑盒打印逐字同）" {
  let f = tm2c_scene_a()
  let out = StringBuilder()
  for i in 0..<f.length() {
    let x = f[i].to_int()
    out.write_string(tm2c_nib(x >> 4))
    out.write_string(tm2c_nib(x & 0xF))
  }
  println("SCENE_A_LEN \{f.length()}")
  println("SCENE_A_HEX \{out}")
  assert_eq(f.length(), 4700)
}

///|
fn tse_audio_track(
  r : @moodiainfo.Report,
  id : Int32,
) -> @moodiainfo.AudioTrack raise {
  for t in r.tracks {
    match t {
      @moodiainfo.Track::Audio(a) => if a.id == id { return a }
      _ => ()
    }
  }
  fail("没有音频轨 \{id.to_string()}")
}

///|
fn tse_video_track(
  r : @moodiainfo.Report,
  id : Int32,
) -> @moodiainfo.VideoTrack raise {
  for t in r.tracks {
    match t {
      @moodiainfo.Track::Video(v) => if v.id == id { return v }
      _ => ()
    }
  }
  fail("没有视频轨 \{id.to_string()}")
}

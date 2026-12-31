///|
// mp4_aac1 · M4A/MP4 音频轨 esds → AAC-LC 采样率 / 声道数在 CLI 文本报告与 JSON 里（cmd/main 只在 native 构建）。
// 夹具独立于 src 测试：ftyp / mvhd / tkhd / mdhd / hdlr / smhd / dinf / stbl 按 av_sampling_joint_wbtest.mbt 的手排法；
// 音轨 stsd 首条目 mp4a：固定头 28 字节全 0（声道 0 / 采样率 0 = 没写）+ esds：
//   00 00 00 00 | 03 16 [00 01 00 | 04 11 (40 15 | bufferSizeDB 000000 | maxBitrate 00010000 | avgBitrate 00008000 | 05 02 11 90)]
//   ASC 11 90 = audioObjectType 2（AAC LC）/ samplingFrequencyIndex 3（48000）/ channelConfiguration 2 / GASpecificConfig 三标志 0
//   对照 ASC 12 08 = 44100 / 单声道。同一常量对 P 副本与本实现都跑：P 两行都不出、本实现出；文本按轨号分段精确核 #257。

///|
/// esds 盒（含盒头）：version 0 + ES(3) + DecoderConfig(4)[oti 0x40、streamType 0x15] + DecoderSpecificInfo(5)[`asc` 2 字节]
fn mac_esds(asc : Bytes) -> Bytes {
  stc_box(
    b"esds",
    b"\x00\x00\x00\x00" +
    b"\x03\x16\x00\x01\x00" +
    b"\x04\x11\x40\x15\x00\x00\x00\x00\x01\x00\x00\x00\x00\x80\x00" +
    b"\x05\x02" +
    asc,
  )
}

///|
/// 单音轨 M4A：mp4a 条目（固定头全 0：声道 0 / 采样率 0）+ esds
fn mac_file(asc : Bytes) -> Bytes {
  let ftyp = stc_box(b"ftyp", b"isom" + stc_zeros(12))
  let matrix = stc_b32(0x00010000) +
    stc_zeros(12) +
    stc_b32(0x00010000) +
    stc_zeros(12) +
    stc_b32(0x40000000)
  let mvhd = stc_box(
    b"mvhd",
    stc_zeros(4) +
    stc_zeros(8) +
    stc_b32(44100) +
    stc_b32(1000) +
    stc_b32(0x00010000) +
    stc_b16(0x0100) +
    stc_b16(0) +
    stc_zeros(8) +
    matrix +
    stc_zeros(24) +
    stc_b32(2),
  )
  let tkhd = stc_box(
    b"tkhd",
    stc_b32(3) +
    stc_zeros(8) +
    stc_b32(1) +
    stc_zeros(4) +
    stc_b32(1000) +
    stc_zeros(8) +
    stc_zeros(8) +
    matrix +
    stc_b32(0) +
    stc_b32(0),
  )
  let mdhd = stc_box(
    b"mdhd",
    stc_zeros(4) +
    stc_zeros(8) +
    stc_b32(44100) +
    stc_b32(2048) +
    stc_b16(0x55C4) +
    stc_zeros(2),
  )
  let hdlr = stc_box(
    b"hdlr",
    stc_zeros(4) + stc_zeros(4) + b"soun" + stc_zeros(12) + b"\x00",
  )
  // mp4a 固定头 28 字节：保留 6 + data_reference_index 2（=1）+ 版本/修订/厂商 8（0）+ 声道 2（0）+ 采样大小 2（16）+ 预定义/保留 4 + 采样率 4（0）
  let mp4a = stc_box(
    b"mp4a",
    stc_zeros(6) +
    stc_b16(1) +
    stc_zeros(8) +
    stc_b16(0) +
    stc_b16(16) +
    stc_zeros(4) +
    stc_b32(0) +
    mac_esds(asc),
  )
  let stsd = stc_box(b"stsd", stc_zeros(4) + stc_b32(1) + mp4a)
  let stsc = stc_box(
    b"stsc",
    stc_zeros(4) + stc_b32(1) + stc_b32(1) + stc_b32(1) + stc_b32(1),
  )
  let stsz = stc_box(b"stsz", stc_zeros(4) + stc_b32(1000) + stc_b32(1))
  let stco = stc_box(b"stco", stc_zeros(4) + stc_b32(1) + stc_b32(1024))
  let stbl = stc_box(b"stbl", stsd + stsc + stc_stts([(1, 1024)]) + stsz + stco)
  let minf = stc_box(
    b"minf",
    stc_box(b"smhd", stc_zeros(4) + stc_zeros(4)) +
    stc_box(
      b"dinf",
      stc_box(b"dref", stc_zeros(4) + stc_b32(1) + stc_box(b"url ", stc_b32(1))),
    ) +
    stbl,
  )
  let trak = stc_box(b"trak", tkhd + stc_box(b"mdia", mdhd + hdlr + minf))
  ftyp + stc_box(b"moov", mvhd + trak)
}

///|
/// 文本里以 `header` 起的那条轨段 [start, end)（与 ts_mpeg2video_slot2_report_wbtest 同法：按 UTF-16 码元比）
fn mac_block(t : String, header : String) -> (Int32, Int32) {
  let n = t.length()
  let m = header.length()
  let mut start = -1
  let mut i = 0
  while i + m <= n && start < 0 {
    let mut same = true
    let mut k = 0
    while k < m && same {
      if t[i + k] != header[k] {
        same = false
      }
      k = k + 1
    }
    if same {
      start = i
    }
    i = i + 1
  }
  if start < 0 {
    return (-1, -1)
  }
  let stops : Array[String] = [
    "\n音频轨 #", "\n视频轨 #", "\n标签：", "\n文件：",
  ]
  let mut end = n
  for st in stops {
    let sm = st.length()
    let mut j = start + m
    while j + sm <= n {
      let mut same = true
      let mut k = 0
      while k < sm && same {
        if t[j + k] != st[k] {
          same = false
        }
        k = k + 1
      }
      if same {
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
fn mac_has(t : String, from : Int32, to : Int32, needle : String) -> Bool {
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
async test "mp4_aac1 CLI 文本与 JSON：M4A 单音轨、mp4a 固定头 0/0 + esds AAC-LC 48000/2 → 音频轨段「编码：aac」「采样率：48000 Hz」「声道数：2」、无「位深」行；JSON sample_rate 48000 / channels 2；44100/1 的 ASC 同法" {
  let f = mac_file(b"\x11\x90")
  let r = @moodiainfo.probe(@moodiainfo.memory_reader(f))
  assert_eq(r.tracks.length(), 1)
  let t = text_report("aac.m4a", r)
  // 轨号按 tkhd 的 track_id（1）；只搜「音频轨 #」开头，不写死号
  let (s, e) = mac_block(t, "音频轨 #")
  assert_true(s >= 0, msg=t)
  assert_true(mac_has(t, s, e, "编码：aac"), msg=t)
  assert_true(
    mac_has(t, s, e, "采样率：48000 Hz"),
    msg="音频轨段应出 48000：\{t}",
  )
  assert_true(mac_has(t, s, e, "声道数：2"), msg=t)
  assert_false(mac_has(t, s, e, "位深"), msg=t)
  let j = r.to_json_string(indent=0)
  assert_true(
    j.contains("\"sample_rate\":48000") || j.contains("\"sample_rate\": 48000"),
    msg=j,
  )
  assert_true(
    j.contains("\"channels\":2") || j.contains("\"channels\": 2"),
    msg=j,
  )
  let f2 = mac_file(b"\x12\x08")
  let r2 = @moodiainfo.probe(@moodiainfo.memory_reader(f2))
  let t2 = text_report("aac2.m4a", r2)
  let (s2, e2) = mac_block(t2, "音频轨 #")
  assert_true(mac_has(t2, s2, e2, "采样率：44100 Hz"), msg=t2)
  assert_true(mac_has(t2, s2, e2, "声道数：1"), msg=t2)
}

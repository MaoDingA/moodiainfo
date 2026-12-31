///|
// container_recognition2 · 四种裸流（WTV / LXF / DTS / TrueHD）的 CLI 文本报告与 JSON（cmd/main 只在 native 构建）。
// 夹具按各自公开字节依据独立手排（不复用 src/ 包测试的构造器）：
//   WTV：GUID B7D80020-3749-DA11-A64E-0007E95EAD8D + 0x30 处 root_size LE = 32 + 0x38 处 root_sector LE = 1，共 64 字节；
//   LXF：LEITCH\0\0 + version LE 1 + header_size LE 72 + packet_type 0 + stream_id 1，填到 72；
//   DTS：ETSI Table 5-1 位序逐字段 104 位（CPF=0 完整头）补零到 1024；
//   TrueHD：完整字段头 C（mlp_parse.c 0xBA 位序：签名 B7 52 在 major[8..10)、num_substreams 在 major[16] 高 4 位、
//           存储为长除值的大端编码；依据长除手算记录）。
// 文本不断言整行（文本格式可能变），只断容器名、零轨、无时长/码率；JSON 断 kind/label 与 tracks 空。

///|
fn cr2_wtv() -> Bytes {
  let b : FixedArray[Byte] = FixedArray::makei(64, fn(_i) { 0 })
  let guid = b"\xB7\xD8\x00\x20\x37\x49\xDA\x11\xA6\x4E\x00\x07\xE9\x5E\xAD\x8D"
  for i in 0..<16 {
    b[i] = guid[i]
  }
  b[0x30] = 32
  b[0x38] = 1
  Bytes::from_array(b)
}

///|
fn cr2_lxf() -> Bytes {
  let b : FixedArray[Byte] = FixedArray::makei(72, fn(_i) { 0 })
  let id = b"LEITCH\x00\x00"
  for i in 0..<8 {
    b[i] = id[i]
  }
  b[8] = 1 // version LE
  b[12] = 72 // header_size LE
  b[20] = 1 // stream_id LE
  Bytes::from_array(b)
}

///|
fn cr2_dts() -> Bytes {
  // ETSI Table 5-1 位序逐字段写 104 位 = 13 字节（CPF=0 完整头），再补零到 1024
  let bits : Array[Int32] = []
  let put = fn(v : Int32, n : Int32) {
    for k in 0..<n {
      bits.push((v >> (n - 1 - k)) & 1)
    }
  }
  put(0x7FFE8001, 32)
  put(1, 1) // FTYPE
  put(31, 5) // SHORT
  put(0, 1) // CPF
  put(15, 7) // NBLKS
  put(1023, 14) // FSIZE
  put(2, 6) // AMODE
  put(13, 4) // SFREQ
  put(18, 5) // RATE
  put(0, 1 + 1 + 1 + 1 + 1) // FixedBit DYNF TIMEF AUXF HDCD
  put(0, 3 + 1 + 1 + 2 + 1) // EXT_AUDIO_ID EXT_AUDIO ASPF LFF HFLAG
  put(0, 1) // FILTS
  put(6, 4) // VERNUM
  put(0, 2) // CHIST
  put(2, 3) // PCMR
  put(1, 1) // SUMF
  put(0, 1) // SUMS
  put(0, 4) // DIALNORM
  let head : FixedArray[Byte] = FixedArray::makei(13, fn(i) {
    let mut v = 0
    for k in 0..<8 {
      v = (v << 1) | bits[i * 8 + k]
    }
    v.to_byte()
  })
  Bytes::from_array(head) + Bytes::make(1024 - 13, 0)
}

///|
/// TrueHD 完整字段头 C（32 字节）：外层 00 10；sync F8 72 6F BA；major[5]=0F、[6]=80（8 声道）；
/// 签名 B7 52（偏移 12–13）；CBR、peak 0；num_substreams 2（偏移 20 高 4 位）；零折入；存储 B2 46（长除 0xB246）。
fn cr2_thd() -> Bytes {
  let b : FixedArray[Byte] = FixedArray::makei(32, fn(_i) { 0 })
  b[1] = 0x10
  b[4] = 0xF8
  b[5] = 0x72
  b[6] = 0x6F
  b[7] = 0xBA
  b[9] = 0x0F
  b[10] = 0x80
  b[12] = 0xB7
  b[13] = 0x52
  b[20] = 0x20
  b[30] = 0xB2
  b[31] = 0x46
  Bytes::from_array(b)
}

///|
async test "CLI 文本·四格式：容器名各对、零轨、无时长 / 码率 / 帧率；JSON kind/label 各对且 tracks 空" {
  let rw = @moodiainfo.probe(@moodiainfo.memory_reader(cr2_wtv()))
  let tw = text_report("a.wtv", rw)
  assert_true(tw.contains("容器：WTV"), msg=tw)
  assert_false(tw.contains("轨 #"), msg=tw)
  assert_false(tw.contains("时长："), msg=tw)
  assert_false(tw.contains("码率："), msg=tw)
  assert_true(
    rw.to_json_string(indent=0).contains("\"kind\":\"wtv\",\"label\":\"WTV\""),
  )
  assert_true(rw.to_json_string(indent=0).contains("\"tracks\":[]"))
  let rl = @moodiainfo.probe(@moodiainfo.memory_reader(cr2_lxf()))
  let tl = text_report("a.lxf", rl)
  assert_true(tl.contains("容器：LXF"), msg=tl)
  assert_false(tl.contains("轨 #"), msg=tl)
  assert_false(tl.contains("时长："), msg=tl)
  assert_true(
    rl.to_json_string(indent=0).contains("\"kind\":\"lxf\",\"label\":\"LXF\""),
  )
  let rd = @moodiainfo.probe(@moodiainfo.memory_reader(cr2_dts()))
  let td = text_report("a.dts", rd)
  assert_true(td.contains("容器：DTS"), msg=td)
  // cr2_dts：一帧 1024 字节闭合（13 字节头 + 补零）→ 1 条 dts 轨：48 kHz / 2 声道 / 20 位 / 512 采样；时长 512/48000；码率 1024×8×48000/512 = 768000
  assert_true(
    td.contains("音频轨 #1  编码：dts") &&
    td.contains("48000 Hz") &&
    td.contains("2") &&
    td.contains("20 位"),
    msg=td,
  )
  assert_true(td.contains("512/48000") && td.contains("768000"), msg=td)
  assert_true(
    rd.to_json_string(indent=0).contains("\"kind\":\"dts\",\"label\":\"DTS\""),
  )
  let rt = @moodiainfo.probe(@moodiainfo.memory_reader(cr2_thd()))
  let tt = text_report("a.thd", rt)
  assert_true(tt.contains("容器：TrueHD"), msg=tt)
  // cr2_thd：采样率码 B → 44100×8 = 352800；13 位掩码 (0x52&0x1F)<<8 = 0x1200 → 2 声道；无时长
  assert_true(
    tt.contains("音频轨 #1  编码：truehd") &&
    tt.contains("352800 Hz") &&
    tt.contains("声道数：2"),
    msg=tt,
  )
  assert_false(tt.contains("时长："), msg=tt)
  assert_true(
    rt
    .to_json_string(indent=0)
    .contains("\"kind\":\"truehd\",\"label\":\"TrueHD\""),
  )
  assert_true(
    rt
    .to_json_string(indent=0)
    .contains("\"channels\":2,\"sample_rate\":352800"),
  )
}

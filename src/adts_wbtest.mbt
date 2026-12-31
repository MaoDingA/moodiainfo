///|
// AAC ADTS 解析助手的白盒测试：帧头位域、CRC 字段结构（值不校验）、位置表长度、形状判断、报告拼装。

///|
test "adts_is_shape：同步字全 1 且层位 00；层位非 00 是 MPEG 音频" {
  assert_true(adts_is_shape(b"\xFF\xF1\x50"))
  assert_true(adts_is_shape(b"\xFF\xF0\x50"))
  assert_true(adts_is_shape(b"\xFF\xF9\x50"))
  assert_false(adts_is_shape(b"\xFF\xF3\x50"))
  assert_false(adts_is_shape(b"\xFF\xFB\x50"))
  assert_false(adts_is_shape(b"\xFE\xF1\x50"))
  assert_false(adts_is_shape(b"\xFF"))
}

///|
test "adts_parse_header：位域；CRC 字段只核存在不核值；帧长等于头长无数据不认；多块位置表过短不认；保留值；区间不足" {
  // LC 44.1k 立体声 200 字节：b4 = 200 >> 3 = 0x19
  let h = b"\xFF\xF1\x50\x80\x19\x1F\xFC"
  let info = adts_parse_header(h, avail=200L)
  assert_true(info is Some(_))
  let a = info.unwrap()
  assert_eq(a.profile, 1)
  assert_eq(a.sample_rate, 44100L)
  assert_eq(a.channels, Some(2))
  assert_eq(a.frame_len, 200L)
  assert_eq(a.mpeg2, false)
  // 帧长超出区间
  assert_true(adts_parse_header(h, avail=199L) is None)
  // CRC 字段：protection_absent = 0 时头 9 字节；值不校验（任意值都认）
  let hc = b"\xFF\xF0\x50\x80\x19\x1F\xFC\x12\x34"
  assert_true(adts_parse_header(hc, avail=200L) is Some(_))
  assert_true(adts_parse_header(hc, avail=8L) is None) // 区间装不下 9 字节头
  assert_true(adts_parse_header(hc[:7].to_owned(), avail=200L) is None) // 带 CRC 却只给 7 字节
  // 帧长等于头长无数据：不认（无保护 7：b5 0xFF；保护单块 9 = 7 + 头 CRC：b4 1、b5 0x3F）
  assert_true(
    adts_parse_header(b"\xFF\xF1\x50\x80\x00\xFF\xFC", avail=200L) is None,
  )
  assert_true(
    adts_parse_header(b"\xFF\xF0\x50\x80\x01\x3F\xFC\x00\x00", avail=200L)
    is None,
  )
  // 保护单块只有头部 CRC、没有块后 CRC：帧长 10（7 + 2 + 1 数据）就认
  assert_true(
    adts_parse_header(b"\xFF\xF0\x50\x80\x01\x5F\xFC\x00\x00", avail=200L)
    is Some(_),
  )
  // 无保护 4 块：没有位置表、没有 CRC；帧长 10 < 7 + 4 不认，11 认（b4 = 帧长 >> 3，b5 低 3 位 = 帧长 & 7）
  assert_true(
    adts_parse_header(b"\xFF\xF1\x50\x80\x01\x5F\xFF", avail=200L) is None,
  )
  assert_true(
    adts_parse_header(b"\xFF\xF1\x50\x80\x01\x7F\xFF", avail=200L) is Some(_),
  )
  // 保护 4 块：头区 = 7 + 表 6 + 头 CRC 2 = 15，每块 1 数据 + 2 校验 = 12 → 26 不认，27 认；表在 CRC 之前
  // （表 00 03 00 06 00 09 = 大端位置 3 / 6 / 9 相对首块起点，再 2 字节头 CRC）
  assert_true(
    adts_parse_header(
      b"\xFF\xF0\x50\x80\x03\x5F\xFF\x00\x03\x00\x06\x00\x09\x00\x00",
      avail=200L,
    )
    is None,
  )
  assert_true(
    adts_parse_header(
      b"\xFF\xF0\x50\x80\x03\x7F\xFF\x00\x03\x00\x06\x00\x09\x00\x00",
      avail=200L,
    )
    is Some(_),
  )
  // 头 CRC 取极大值 0xFFFF：表在它之前，照样认
  assert_true(
    adts_parse_header(
      b"\xFF\xF0\x50\x80\x03\x7F\xFF\x00\x03\x00\x06\x00\x09\xFF\xFF",
      avail=200L,
    )
    is Some(_),
  )
  // 第一块留不下数据 + 校验（2, 5, 8）/ 相邻间距不够（3, 4, 7）/ 最后一块到尾不够（3, 6, 11）/ 不单调（6, 3, 9）：不认
  for
    table in [
      b"\x00\x02\x00\x05\x00\x08", b"\x00\x03\x00\x04\x00\x07", b"\x00\x03\x00\x06\x00\x0B",
      b"\x00\x06\x00\x03\x00\x09",
    ] {
    let h = b"\xFF\xF0\x50\x80\x03\x7F\xFF" + table + b"\x00\x00"
    assert_true(adts_parse_header(h, avail=200L) is None)
  }
  // 声明头区（15）比帧长（8）大：不认；头区字节不齐（只给 12）：不认
  assert_true(
    adts_parse_header(
      b"\xFF\xF0\x50\x80\x00\x4F\xFF\x00\x03\x00\x06\x00\x09\x00\x00",
      avail=200L,
    )
    is None,
  )
  assert_true(
    adts_parse_header(
      b"\xFF\xF0\x50\x80\x03\x7F\xFF\x03\x00\x06\x00",
      avail=200L,
    )
    is None,
  )
  // 保留值
  assert_true(
    adts_parse_header(b"\xFF\xF1\xD0\x80\x19\x1F\xFC", avail=200L) is None,
  ) // profile 3
  assert_true(
    adts_parse_header(b"\xFF\xF1\x74\x80\x19\x1F\xFC", avail=200L) is None,
  ) // sf 13
  assert_true(
    adts_parse_header(b"\xFF\xF1\x50\x80\x00\x00\xFC", avail=200L) is None,
  ) // 帧长 0
  // 帧长字段 13 位，最大 8191：可表示范围内没有「超限」值，这里核最大值可解析
  let mx = adts_parse_header(b"\xFF\xF1\x50\x9F\xFF\xFF\xFC", avail=9000L)
  assert_true(mx is Some(_))
  assert_eq(mx.unwrap().frame_len, 8191L)
  // 头不足
  assert_true(adts_parse_header(b"\xFF\xF1\x50", avail=200L) is None)
}

///|
test "adts_report：链 ≥ 2 帧才报轨；时长 / 码率只在链给且采样数 > 0 时出；codec / codec_id 口径" {
  let info = adts_parse_header(b"\xFF\xF1\x50\x80\x19\x1F\xFC", avail=200L).unwrap()
  // 两帧链、2048 采样、400 字节：时长 2048/44100，轨码率 = 400 × 8 ÷ 时长，总码率 = 文件 400 × 8 ÷ 时长
  let r = adts_report(
    container=Adts,
    file_size=400L,
    info,
    chain=Some({ frames: 2L, samples: 2048L, bytes: 400L, complete: true, }),
    tags=[],
  )
  assert_eq(r.container.label(), "ADTS")
  assert_eq(r.tracks.length(), 1)
  assert_eq(r.duration, Some({ units: 2048, timescale: 44100, }))
  assert_eq(r.bitrate, Some(400L * 8L * 44100L / 2048L))
  match r.tracks[0] {
    Track::Audio(a) => {
      assert_eq(a.codec, Some("aac"))
      // ADTS 没有原始字符串标识：codec_id 留空，不放翻译的 profile 名
      assert_eq(a.codec_id, None)
      assert_eq(a.duration, Some({ units: 2048, timescale: 44100, }))
      // priming 无信令：播放时长留空
      assert_eq(a.playback_duration, None)
      assert_eq(a.bitrate, Some(400L * 8L * 44100L / 2048L))
    }
    _ => fail("应 audio")
  }
  // 链只有 1 帧：两帧一致的口径不够，不报轨
  let r1 = adts_report(
    container=Adts,
    file_size=200L,
    info,
    chain=Some({ frames: 1L, samples: 1024L, bytes: 200L, complete: true, }),
    tags=[],
  )
  assert_eq(r1.tracks.length(), 0)
  // 没有链：不报轨
  let r2 = adts_report(container=Adts, file_size=400L, info, chain=None, tags=[])
  assert_eq(r2.tracks.length(), 0)
  // 采样数依据未核实（SSR）：有轨、无时长、无码率
  let r3 = adts_report(
    container=Adts,
    file_size=400L,
    info,
    chain=Some({ frames: 2L, samples: 0L, bytes: 400L, complete: true, }),
    tags=[],
  )
  assert_eq(r3.tracks.length(), 1)
  assert_eq(r3.duration, None)
  assert_eq(r3.bitrate, None)
}

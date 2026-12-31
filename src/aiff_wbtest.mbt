///|
// AIFF 解析助手的白盒测试（同步）：80 位扩展采样率、文本块、COMM 体、报告拼装。

///|
fn axw_be32(v : Int64) -> Bytes {
  Bytes::from_array([
    ((v >> 24) & 0xFFL).to_int().to_byte(),
    ((v >> 16) & 0xFFL).to_int().to_byte(),
    ((v >> 8) & 0xFFL).to_int().to_byte(),
    (v & 0xFFL).to_int().to_byte(),
  ])
}

///|
test "aiff_ext_rate：44100 的标准编码 400E AC44 00…；96000 / 8000 / 22050 / 7350；非整数、负、指数 0、尾数 0、隐含位 0 都不给" {
  assert_eq(
    aiff_ext_rate(b"\x40\x0E\xAC\x44\x00\x00\x00\x00\x00\x00", at=0),
    Some(44100L),
  )
  // 96000 = 0x17700（17 位）→ 左移 47 → 顶 17 位 0x17700 = BB 80 …，指数 16446 − 47 = 0x400F
  assert_eq(
    aiff_ext_rate(b"\x40\x0F\xBB\x80\x00\x00\x00\x00\x00\x00", at=0),
    Some(96000L),
  )
  // 8000 = 0x1F40（13 位）→ 左移 51 → FA 00 …，指数 0x400B
  assert_eq(
    aiff_ext_rate(b"\x40\x0B\xFA\x00\x00\x00\x00\x00\x00\x00", at=0),
    Some(8000L),
  )
  // 22050 = 0x5622（15 位）→ 左移 49 → AC 44 00 …，指数 0x400D
  assert_eq(
    aiff_ext_rate(b"\x40\x0D\xAC\x44\x00\x00\x00\x00\x00\x00", at=0),
    Some(22050L),
  )
  // 7350 = 0x1CB6（13 位）→ 左移 51 → E5 B0 00 …，指数 0x400B
  assert_eq(
    aiff_ext_rate(b"\x40\x0B\xE5\xB0\x00\x00\x00\x00\x00\x00", at=0),
    Some(7350L),
  )
  // 非整数：最低位 1
  assert_true(
    aiff_ext_rate(b"\x40\x0E\xAC\x44\x00\x00\x00\x00\x00\x01", at=0) is None,
  )
  // 负数
  assert_true(
    aiff_ext_rate(b"\xC0\x0E\xAC\x44\x00\x00\x00\x00\x00\x00", at=0) is None,
  )
  // 指数 0 / 尾数 0 / 隐含整数位 0
  assert_true(aiff_ext_rate(Bytes::make(10, b'\x00'), at=0) is None)
  assert_true(
    aiff_ext_rate(b"\x40\x0E\x00\x00\x00\x00\x00\x00\x00\x00", at=0) is None,
  )
  assert_true(
    aiff_ext_rate(b"\x40\x4E\x00\x00\x00\x00\x00\x00\x00\x01", at=0) is None,
  )
  // 超出 Int32：2^31
  assert_true(
    aiff_ext_rate(b"\x41\x0E\x80\x00\x00\x00\x00\x00\x00\x00", at=0) is None,
  )
  // 越界
  assert_true(aiff_ext_rate(b"\x40\x0E\xAC\x44", at=0) is None)
}

///|
test "aiff_parse_text：文本块按块长当普通文本、剔尾 NUL，不凭首字节猜 Pascal 长度（「A」+ 65 个 x 保留首字符）" {
  let layout = aiff_layout_default()
  // 「A」+ 65 个 x（66 字节，首字节 65 恰等于剩余长度）：按长度猜会吞掉 A
  let body = b"A" + Bytes::make(65, b'x')
  aiff_parse_text("NAME", body, layout)
  assert_eq(layout.tags[0].value.length(), 66)
  assert_true(layout.tags[0].value.has_prefix("Ax"))
  // 末尾再带 NUL（67 字节）：同样保留首字符、剔尾 NUL
  let l2 = aiff_layout_default()
  aiff_parse_text("AUTH", body + b"\x00", l2)
  assert_eq(l2.tags[0].value.length(), 66)
  assert_true(l2.tags[0].value.has_prefix("Ax"))
  // ffmpeg 真样本形状：UTF-8 + NUL
  let l3 = aiff_layout_default()
  aiff_parse_text("ANNO", @utf8.encode("AIFF 标题") + b"\x00", l3)
  assert_eq(l3.tags[0].value, "AIFF 标题")
  // 带长度前缀的 Pascal 串（唯一依据在 AIFC COMM 压缩名）：当普通文本读，长度字节是控制字符 → '?'，不解释为长度
  let l4 = aiff_layout_default()
  aiff_parse_text("NAME", b"\x03abc", l4)
  assert_eq(l4.tags[0].value, "?abc")
  // 上限
  let l5 = aiff_layout_default()
  aiff_parse_text("NAME", b"abc\x00def", l5)
  assert_eq(l5.tags[0].value, "abc")
}

///|
test "aiff_parse_comm：AIFF 18 字节、AIFC 压缩类型；重复相同不矛盾、不同矛盾" {
  let layout = aiff_layout_default()
  let comm = Bytes::from_array([0, 2]) +
    axw_be32(44100L) +
    Bytes::from_array([0, 16]) +
    b"\x40\x0E\xAC\x44\x00\x00\x00\x00\x00\x00"
  aiff_parse_comm(comm, layout, aifc=false)
  assert_eq(layout.channels, Some(2))
  assert_eq(layout.frames, Some(44100L))
  assert_eq(layout.sample_size, Some(16))
  assert_eq(layout.sample_rate, Some(44100L))
  assert_eq(layout.compression, None)
  aiff_parse_comm(comm, layout, aifc=false)
  assert_false(layout.comm_conflict)
  assert_eq(layout.comm_count, 2)
  let other = Bytes::from_array([0, 2]) +
    axw_be32(22050L) +
    Bytes::from_array([0, 16]) +
    b"\x40\x0E\xAC\x44\x00\x00\x00\x00\x00\x00"
  aiff_parse_comm(other, layout, aifc=false)
  assert_true(layout.comm_conflict)
  let l2 = aiff_layout_default()
  aiff_parse_comm(comm + b"sowt" + b"\x00", l2, aifc=true)
  assert_eq(l2.compression, Some("sowt"))
  // 声道 0 / 位深 0：不采信
  let l3 = aiff_layout_default()
  let bad = Bytes::from_array([0, 0]) +
    axw_be32(1L) +
    Bytes::from_array([0, 0]) +
    Bytes::make(10, b'\x00')
  aiff_parse_comm(bad, l3, aifc=false)
  assert_eq(l3.channels, None)
  assert_eq(l3.comm_count, 1)
}

///|
test "aiff_report：轨与时长 / 码率的口径（SSND 装得下才给 PCM 码率；压缩按数据字节；矛盾留空）" {
  let layout = aiff_layout_default()
  layout.comm_count = 1
  layout.channels = Some(2)
  layout.frames = Some(44100L)
  layout.sample_size = Some(16)
  layout.sample_rate = Some(44100L)
  layout.ssnd_data = Some(176400L)
  let r = aiff_report(container=Aiff, file_size=176460L, layout)
  assert_eq(r.tracks.length(), 1)
  assert_eq(r.duration, Some({ units: 44100, timescale: 44100, }))
  match r.tracks[0] {
    Track::Audio(a) => {
      assert_eq(a.codec, Some("pcm_s16be"))
      assert_eq(a.bitrate, Some(1411200))
    }
    _ => fail("应 audio")
  }
  // SSND 过短：码率留空、时长仍按 COMM
  layout.ssnd_data = Some(1000L)
  let r2 = aiff_report(container=Aiff, file_size=1000L, layout)
  match r2.tracks[0] {
    Track::Audio(a) => {
      assert_eq(a.bitrate, None)
      assert_eq(a.duration, Some({ units: 44100, timescale: 44100, }))
    }
    _ => fail("应 audio")
  }
  // 截断：码率留空
  layout.ssnd_data = Some(176400L)
  layout.truncated = true
  let r3 = aiff_report(container=Aiff, file_size=1000L, layout)
  match r3.tracks[0] {
    Track::Audio(a) => assert_eq(a.bitrate, None)
    _ => fail("应 audio")
  }
  // 压缩类型：codec 留空、codec_id 原样、码率按数据字节
  layout.truncated = false
  layout.compression = Some("ima4")
  layout.ssnd_data = Some(22050L)
  let r4 = aiff_report(container=Aiff, file_size=22050L, layout)
  match r4.tracks[0] {
    Track::Audio(a) => {
      assert_eq(a.codec, None)
      assert_eq(a.codec_id, Some("ima4"))
      assert_eq(a.bit_depth, None)
      assert_eq(a.bitrate, Some(176400))
    }
    _ => fail("应 audio")
  }
}

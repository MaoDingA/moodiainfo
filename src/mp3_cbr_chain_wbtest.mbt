///|
// mp3_cbr_chain_wbtest.mbt — MP3 帧链上限的白盒直调（小上限核「到顶诚实停止」）；生产路径的常量不动。
// 夹具：MPEG1 Layer III 128 kbps 44.1 kHz 帧头 FF FB 90 00（同步 / 版本 / 层 / 码率索引 9 / 采样率索引 0），帧长 417。

///|
/// n 帧 CBR 裸流（每帧 = 4 字节帧头 + 413 个零）
fn mcbw_frames(n : Int32) -> Bytes {
  let mut out = b""
  for _i in 0..<n {
    out = out +
      Bytes::from_array([0xFF, 0xFB, 0x90, 0x00]) +
      Bytes::makei(413, fn(_) { 0x00 })
  }
  out
}

///|
/// MP3 帧链上限（白盒直调，小上限）：10 帧正好收尾的流——帧数上限 10 → 到顶诚实停止、不给链；上限 9 → 第 10 帧前停；
/// 上限 11 → 链成立（10 帧 / 4170 字节 / CBR 128000）；帧头读量上限 36 字节（9 次读）→ 停在第 10 帧前、不给链；
/// 40 字节恰够 10 次读 → 成立。生产路径（mp3_frame_chain）的上限常量不动
async test "MP3 帧链上限反例：帧数到顶 / 帧头读量用尽 → 链不给（不按已数帧数冒充时长）；恰够或略宽 → 成立" {
  let data = mcbw_frames(10)
  let budget : ProbeBudget = { left: 67108864L, }
  let span = data.length().to_int64()
  // 帧数上限 10：数满 10 帧即到顶（frames >= max）→ None
  let r10 = memory_reader(data)
  assert_true(
    mp3_frame_chain_capped(
      r10,
      data,
      0L,
      span,
      budget,
      max_frames=10L,
      max_bytes=4096L,
    )
    is None,
  )
  // 帧数上限 9：第 10 帧前停 → None
  let r9 = memory_reader(data)
  assert_true(
    mp3_frame_chain_capped(
      r9,
      data,
      0L,
      span,
      budget,
      max_frames=9L,
      max_bytes=4096L,
    )
    is None,
  )
  // 帧头读量上限 36 字节：9 次读后剩 0 < 4 → 停在第 10 帧前 → None
  let rb = memory_reader(data)
  assert_true(
    mp3_frame_chain_capped(
      rb,
      data,
      0L,
      span,
      budget,
      max_frames=4096L,
      max_bytes=36L,
    )
    is None,
  )
  // 恰够：10 次 × 4 = 40 字节、上限 11 帧 → 成立
  let rok = memory_reader(data)
  let c = mp3_frame_chain_capped(
    rok,
    data,
    0L,
    span,
    budget,
    max_frames=11L,
    max_bytes=40L,
  )
  match c {
    None => fail("恰够上限应成立")
    Some(x) =>
      assert_eq(
        (x.frames, x.bytes, x.cbr, x.bitrate),
        (10L, 4170L, true, 128000L),
      )
  }
  // 上限 0（完全不许数）→ None；上限 1（不足两帧）→ None
  let r0 = memory_reader(data)
  assert_true(
    mp3_frame_chain_capped(
      r0,
      data,
      0L,
      span,
      budget,
      max_frames=0L,
      max_bytes=4096L,
    )
    is None,
  )
  let r1 = memory_reader(data)
  assert_true(
    mp3_frame_chain_capped(
      r1,
      data,
      0L,
      span,
      budget,
      max_frames=1L,
      max_bytes=4096L,
    )
    is None,
  )
  // 生产路径：同一流走 mp3_frame_chain（默认上限）→ 成立，与上限测试互证
  let rp = memory_reader(data)
  let cp = mp3_frame_chain(rp, data, 0L, span, budget)
  match cp {
    None => fail("生产路径应成立")
    Some(x) => assert_eq((x.frames, x.cbr), (10L, true))
  }
}

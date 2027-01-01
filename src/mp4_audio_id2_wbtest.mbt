///|
// mp4_audio_id2 白盒：直接调 mp4a_parse_esds(…, oti_out=ref)——无效输入（第二份 DecoderConfig / 坏长度 / 尾残字节 / 父级嵌套长度错位 / 重复 DSI）
// 返回 None 时 ref.oti 必须仍是 -1（Y 把第一份 DecoderConfig 的 oti 提前写回、残留污染）；有效非 AAC → ref.oti = 0x6B 且返回 None；
// 有效 AAC → ref.oti = 0x40 且 Some((48000, 2))；不传 oti_out 的旧调用结果不变（mp4_aac_wbtest 的既有断言照旧）。
// 向量复用 mp4_aac_wbtest.mbt 的 esds_body / asc / desc 与 mp4_audio_id2_test.mbt（黑盒助手在另一个包，这里自带最小描述符拼法）。

///|
fn m2w_dc(oti : Int32, subs~ : Bytes = b"", size_fix~ : Int32 = 0) -> Bytes {
  let body = Bytes::from_array([oti.to_byte(), 0x15, 0x00, 0x00, 0x00]) +
    b"\x00\x01\x00\x00" +
    b"\x00\x00\x80\x00" +
    subs
  Bytes::from_array([4, (body.length() + size_fix).to_byte()]) + body
}

///|
fn m2w_esds(children : Bytes, es_size_fix~ : Int32 = 0) -> Bytes {
  let es_body = b"\x00\x01\x00" + children
  b"\x00\x00\x00\x00" +
  Bytes::from_array([3, (es_body.length() + es_size_fix).to_byte()]) +
  es_body
}

///|
fn m2w_ref() -> Mp4aOtiRef {
  { oti: -1, aot: -1, sbr: -1, fl: -1, bitrate_mode: -1, }
}

///|
test "mp4_audio_id2 白盒 · 无效输入不污染 oti_out：第二份 DecoderConfig（0x6B+0x40 / 0x40+0x6B / 0x6B+0x6B）、0xA5 后接破损描述符、尾 1 字节、DC 声明少 1、ES 声明多 1、重复 DSI、DSI 截断、URL_Flag、版本 1 → 返回 None 且 ref.oti 仍 -1" {
  let bad_inputs : Array[Bytes] = [
    m2w_esds(m2w_dc(0x6B) + m2w_dc(0x40, subs=desc(5, asc(2, 3, 2)))),
    m2w_esds(m2w_dc(0x40, subs=desc(5, asc(2, 3, 2))) + m2w_dc(0x6B)),
    m2w_esds(m2w_dc(0x6B) + m2w_dc(0x6B)),
    m2w_esds(m2w_dc(0xA5) + Bytes::from_array([7, 0x40]) + Bytes::make(4, 0)),
    m2w_esds(m2w_dc(0xA5) + b"\x00"),
    m2w_esds(m2w_dc(0x6B, subs=desc(5, asc(2, 3, 2)), size_fix=-1)),
    m2w_esds(m2w_dc(0x6B), es_size_fix=1),
    m2w_esds(m2w_dc(0x6B, subs=desc(5, b"\x11\x90") + desc(5, b"\x12\x08"))),
    m2w_esds(m2w_dc(0x6B, subs=Bytes::from_array([5, 4, 0x11])) + b"\x90\x00"),
    esds_body(asc(2, 3, 2), esflags=0x40),
    esds_body(asc(2, 3, 2), ver=1),
  ]
  for i, b in bad_inputs {
    let oti_ref = m2w_ref()
    let r = mp4a_parse_esds(b, oti_out=Some(oti_ref))
    assert_true(r is None, msg="input \{i} 应返 None")
    assert_eq(
      oti_ref.oti,
      -1,
      msg="input \{i} 不该残留 oti（得 \{oti_ref.oti}）",
    )
  }
}

///|
test "mp4_audio_id2 白盒 · 有效输入才提交 oti_out：0x6B 有 / 无 DSI → None 且 ref.oti = 0x6B；0x69 / 0xA5 同；0x40 + AAC-LC → Some((48000, 2)) 且 ref.oti = 0x40；0x40 + SBR AOT → None 且 ref.oti = 0x40（AAC 不受影响）；不传 oti_out 结果同" {
  let nonAac : Array[Bytes] = [
    m2w_esds(m2w_dc(0x6B, subs=desc(5, asc(2, 3, 2)))),
    m2w_esds(m2w_dc(0x6B)),
    m2w_esds(m2w_dc(0x69)),
    m2w_esds(m2w_dc(0xA5)),
  ]
  for i, b in nonAac {
    let oti_ref = m2w_ref()
    let r = mp4a_parse_esds(b, oti_out=Some(oti_ref))
    assert_true(r is None, msg="non-AAC \{i}")
    assert_eq(oti_ref.oti, [0x6B, 0x6B, 0x69, 0xA5][i], msg="non-AAC \{i}")
  }
  let aacRef = m2w_ref()
  assert_eq(
    mp4a_parse_esds(
      m2w_esds(m2w_dc(0x40, subs=desc(5, asc(2, 3, 2)))),
      oti_out=Some(aacRef),
    ),
    Some((48000, 2)),
  )
  assert_eq(aacRef.oti, 0x40)
  let sbrRef = m2w_ref()
  assert_true(
    mp4a_parse_esds(
      m2w_esds(m2w_dc(0x40, subs=desc(5, asc(5, 3, 2)))),
      oti_out=Some(sbrRef),
    )
    is None,
  )
  assert_eq(sbrRef.oti, 0x40)
  assert_eq(mp4a_parse_esds(esds_body(asc(2, 4, 2))), Some((44100, 2)))
  assert_eq(mp4a_parse_esds(esds_body(asc(2, 3, 2), oti=0x6B)), None)
}

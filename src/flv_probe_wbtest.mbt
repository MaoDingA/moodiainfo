// flv_probe_wbtest.mbt — FLV 起点决策 / 帧 Tag 判定 / AAC 序列头同步扩展 的白盒测试。

///|
test "cp10d）FLV 起点决策与 AAC 序列头：PreviousTagSize0 后须是合法 Tag 头 / 直接合法 Tag 头 → 0 / 其它 −1；帧 Tag 判定（AVC 包类型 1 才算，序列头与结束标记不算）；ASC 尾随 HE-AAC 同步扩展（SBR 不存在）按核心配置读、SBR 存在 / 同步类型不符 → None" {
  let taghead = Bytes::from_array([9, 0, 0, 0, 5, 0, 0, 0, 0, 0, 0, 0])
  let zero4 = Bytes::make(4, b'\x00')
  assert_eq(flv_tag_start(zero4 + taghead), 4L)
  assert_eq(flv_tag_start(taghead), 0L)
  assert_eq(flv_tag_start(zero4 + Bytes::make(11, b'\x00')), -1L)
  assert_eq(flv_tag_start(b"\x01\x02"), -1L)
  // 帧 Tag：flv1 关键帧 / 间隔帧是帧；AVC 序列头（包类型 0）与结束标记（包类型 2）不是帧；AVC NALU（包类型 1）是帧
  assert_true(flv_video_is_frame(b"\x12\x00"))
  assert_true(flv_video_is_frame(b"\x22\x00"))
  assert_false(flv_video_is_frame(b"\x17\x00"))
  assert_false(flv_video_is_frame(b"\x17\x02"))
  assert_true(flv_video_is_frame(b"\x17\x01"))
  // 帧类型 3（信息 Tag）不是帧；VP6（codec 5）的帧类型 1 Tag 是帧
  assert_false(flv_video_is_frame(b"\x35\x00"))
  assert_true(flv_video_is_frame(b"\x15\x00"))
  assert_false(flv_video_is_frame(b""))
  // AAC 帧：sound_format 10 且包类型 1；序列头（包类型 0）不是帧
  assert_true(flv_audio_is_aac_frame(b"\xAF\x01"))
  assert_false(flv_audio_is_aac_frame(b"\xAF\x00"))
  assert_false(flv_audio_is_aac_frame(b"\x2F\x01"))
  // ASC：核心 2 字节 11 88 = AAC LC 48 kHz 单声道；尾随 56 e5 00 = 同步扩展 0x2B7 且 SBR 不存在 → 按核心配置读
  assert_eq(flv_aac_asc(b"\x11\x88"), Some((48000, 1)))
  assert_eq(flv_aac_asc(b"\x11\x88\x56\xe5\x00"), Some((48000, 1)))
  // SBR 存在（同步 0x2B7 后首位 1）→ None；同步类型不是 0x2B7 → None；长度不是 5 → None
  assert_true(flv_aac_asc(b"\x11\x88\x56\xf0\x00") is None)
  assert_true(flv_aac_asc(b"\x11\x88\x00\x00\x00") is None)
  assert_true(flv_aac_asc(b"\x11\x88\x56\xe5") is None)
}

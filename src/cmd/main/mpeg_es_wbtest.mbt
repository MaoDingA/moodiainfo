///|
// mpeg_es_recognition1 · 两种裸视频的 CLI 文本报告与 JSON（cmd/main 只在 native 构建）。
// 夹具字面字节与 src/mpeg_es_test.mbt 同（独立手排，不复用其常量）。文本断容器名、各一条视频轨（序列头 / VOL 在首窗内取事实）、无时长 / 码率。

///|
async test "CLI 文本·MPEG-1/2 Video 与 MPEG-4 Visual：容器名各对、各一条视频轨（720×576 25/1 mpeg1video / 320×240 mpeg4）、无时长 / 码率；JSON kind/label 各对" {
  let m1 : Bytes = b"\x00\x00\x01\xB3\x2D\x02\x40\x13\xFF\xFF\xFB\xFC" +
    b"\x00\x00\x01\x00\x00\x07\xFF\xF8" +
    Bytes::make(64, b'\x00')
  let r1 = @moodiainfo.probe(@moodiainfo.memory_reader(m1))
  let t1 = text_report("a.m1v", r1)
  assert_true(t1.contains("容器：MPEG Video"), msg=t1)
  // 序列头 2D 02 40：720×576；帧率码 3 → 25/1（文本按「25 帧/秒」显示）；18 位码率 FF FF FB → 全 1 = 未指定 → 轨级与容器级码率都不给
  assert_true(
    t1.contains("视频轨 #1  编码：mpeg1video") &&
    t1.contains("25 帧/秒") &&
    t1.contains("720 × 576"),
    msg=t1,
  )
  assert_false(t1.contains("时长："), msg=t1)
  assert_false(t1.contains("码率："), msg=t1)
  assert_true(
    r1
    .to_json_string(indent=0)
    .contains("\"kind\":\"mpeg_video\",\"label\":\"MPEG Video\""),
  )
  assert_true(r1.to_json_string(indent=0).contains("\"codec\":\"mpeg1video\""))
  let m4 : Bytes = b"\x00\x00\x01\xB0\x01" +
    b"\x00\x00\x01\x00" +
    b"\x00\x00\x01\x20\x00\x84\x40\x07\xA8\x50\x20\xF0\x80" +
    b"\x00\x00\x01\xB6\x10\xC0" +
    Bytes::make(16, b'\x00')
  let r4 = @moodiainfo.probe(@moodiainfo.memory_reader(m4))
  let t4 = text_report("a.m4v", r4)
  assert_true(t4.contains("容器：MPEG-4 Visual"), msg=t4)
  assert_true(
    t4.contains("视频轨 #1  编码：mpeg4") && t4.contains("320 × 240"),
    msg=t4,
  )
  assert_false(t4.contains("时长："), msg=t4)
  assert_true(
    r4
    .to_json_string(indent=0)
    .contains("\"kind\":\"mpeg4_visual\",\"label\":\"MPEG-4 Visual\""),
  )
  assert_true(r4.to_json_string(indent=0).contains("\"codec\":\"mpeg4\""))
}

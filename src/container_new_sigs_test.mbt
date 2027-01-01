///|
// 新增的只识别容器：JPEG 2000（JP2 签名盒 / 原始码流）与独立字幕文件（SRT / ASS / WebVTT）。
// 夹具全部为手写的极短文本 / 头字节，不含任何第三方素材；真实样片对照见同批实测记录。

///|
/// JP2 签名盒（12 字节）：length 0x0C + `jP  ` + `0D 0A 87 0A`
fn ns_jp2() -> Bytes {
  b"\x00\x00\x00\x0C\x6A\x50\x20\x20\x0D\x0A\x87\x0A" + Bytes::make(16, 0)
}

///|
/// 原始 JPEG 2000 码流：SOC `FF 4F` + SIZ `FF 51`
fn ns_j2k() -> Bytes {
  b"\xFF\x4F\xFF\x51" + Bytes::make(16, 0)
}

///|
/// 与 captions 子包同判定的三条字幕签名；字节级实现，不反向依赖子包（避免 import 成环）。
fn ns_srt() -> Bytes {
  b"1\n00:00:00,000 --> 00:00:01,500\nline\n"
}

///|
fn ns_ass() -> Bytes {
  b"[Script Info]\nScriptType: v4.00+\n\n[Events]\nFormat: Layer, Start, End, Style, Name, MarginL, MarginR, MarginV, Effect, Text\n"
}

///|
fn ns_webvtt() -> Bytes {
  b"WEBVTT\n\n00:00:00.000 --> 00:00:01.500\nline\n"
}

///|
async test "新识别·JPEG 2000：JP2 签名盒与原始码流都识别为 Jpeg2000（label JPEG 2000、kind jpeg2000），零轨" {
  assert_eq(@moodiainfo.sniff(ns_jp2()), @moodiainfo.Jpeg2000)
  assert_eq(@moodiainfo.sniff(ns_j2k()), @moodiainfo.Jpeg2000)
  assert_eq(@moodiainfo.Container::label(@moodiainfo.Jpeg2000), "JPEG 2000")
  let r = @moodiainfo.probe(@moodiainfo.memory_reader(ns_jp2()))
  assert_eq(r.container, @moodiainfo.Jpeg2000)
  assert_eq(r.tracks.length(), 0)
  assert_eq(r.file_size, ns_jp2().length().to_int64())
  assert_eq(r.to_json_string(indent=0).contains("\"kind\":\"jpeg2000\""), true)
}

///|
test "新识别·JPEG 2000 反例：签名盒后 4 字节不符 / 码流只有 FF 4F 没有 FF 51 / 前 4 字节后是别的 → Unknown" {
  assert_eq(
    @moodiainfo.sniff(b"\x00\x00\x00\x0C\x6A\x50\x20\x20\x00\x00\x00\x00"),
    @moodiainfo.Unknown,
  )
  assert_eq(@moodiainfo.sniff(b"\xFF\x4F\x00\x00"), @moodiainfo.Unknown)
  assert_eq(
    @moodiainfo.sniff(b"\x00\x00\x00\x0C\x6A\x50\x20\x21\x0D\x0A\x87\x0A"),
    @moodiainfo.Unknown,
  )
}

///|
async test "新识别·独立字幕：SRT / ASS / WebVTT 识别为 Subrip / Ass / WebVtt（label 与 kind），零轨，file_size 对" {
  let cases = [
    (ns_srt(), @moodiainfo.Subrip, "SubRip", "subrip"),
    (ns_ass(), @moodiainfo.Ass, "ASS", "ass"),
    (ns_webvtt(), @moodiainfo.WebVtt, "WebVTT", "webvtt"),
  ]
  for c in cases {
    let (data, want, label, kind) = c
    assert_eq(@moodiainfo.sniff(data), want)
    assert_eq(@moodiainfo.Container::label(want), label)
    let r = @moodiainfo.probe(@moodiainfo.memory_reader(data))
    assert_eq(r.container, want)
    assert_eq(r.tracks.length(), 0)
    assert_eq(r.file_size, data.length().to_int64())
    assert_eq(r.to_json_string(indent=0).contains("\"kind\":\"\{kind}\""), true)
  }
}

///|
test "新识别·独立字幕反例：UTF-8 BOM + 前导空白后仍是字幕（认）；只有 `-->` 没有时间轴形态（不认）；大小写无关的 `[script info]`（认）" {
  assert_eq(
    @moodiainfo.sniff(b"\xEF\xBB\xBF  WEBVTT\n\nx\n"),
    @moodiainfo.WebVtt,
  )
  assert_eq(@moodiainfo.sniff(b"plain --> text\n"), @moodiainfo.Unknown)
  assert_eq(@moodiainfo.sniff(b"[script info]\n"), @moodiainfo.Ass)
  assert_eq(@moodiainfo.sniff(b"[Events]\nFormat: Layer\n"), @moodiainfo.Ass)
}

///|
// avi_pcm_samples1 — AVI 音轨「每声道采样数」进文本 / JSON 的白盒：复用 avi_report_wbtest 的 avit_ 夹具，
// 经真实 probe 到 text_report 与 JSON。夹具的音频 strh：dwScale 1、dwRate 48000、dwLength 48000、dwSampleSize 4，
// strf 是 2 声道 16 位 PCM（块对齐 4）→ samples = 48000（声明值，不按 48000 × 2 放大、不扫 movi）。

///|
/// 容量足够的整文件（bounds1）：与 avit_file 同头，movi 带「01wb」块、体 192000 B（48000 × 4，音频是流 1），
/// RIFF 长度按实际字节数；INFO 照旧。空 movi 的 avit_file 自 bounds1 起 samples 留空（见下一条）。
fn avit_file_sized() -> Bytes {
  let video = avit_chunk(b"strh", avit_strh_video()) +
    avit_chunk(b"strf", avit_strf_video())
  let audio = avit_chunk(b"strh", avit_strh_audio()) +
    avit_chunk(b"strf", avit_strf_audio())
  let hdrl = avit_chunk(
    b"LIST",
    b"hdrl" +
    avit_chunk(b"avih", avit_avih()) +
    avit_chunk(b"LIST", b"strl" + video) +
    avit_chunk(b"LIST", b"strl" + audio),
  )
  let movi = avit_chunk(
    b"LIST",
    b"movi" +
    b"01wb" +
    avit_le32(192000L) +
    Bytes::makei(192000, fn(_) { b'\x00' }),
  )
  let info = avit_chunk(b"LIST", b"INFO" + avit_chunk(b"INAM", b"clip\x00"))
  let body = hdrl + movi + info
  b"RIFF" + avit_le32(4L + body.length().to_int64()) + b"AVI " + body
}

///|
async test "AVI 文本 / JSON：音频轨出「每声道采样数：48000」在位深之后；JSON 精确整数" {
  let report = @moodiainfo.probe(@moodiainfo.memory_reader(avit_file_sized()))
  let text = text_report("x.avi", report)
  assert_true(
    text.contains(
      "  采样率：48000 Hz  声道数：2  位深：16 位\n  每声道采样数：48000",
    ),
  )
  assert_false(text.contains("每声道采样数：96000"))
  let j = report.to_json_string(indent=0)
  assert_true(j.contains("\"samples\":48000"))
  assert_false(j.contains("48000.0"))
  // 视频轨没有 samples 键：全文只出现一次
  let mut n = 0
  let mut p = 0
  while p < j.length() {
    let rest : String = j[p:].to_owned()
    let at = match rest.find("\"samples\":") {
      None => -1
      Some(e) => e
    }
    if at < 0 {
      break
    }
    n = n + 1
    p = p + at + 10
  }
  assert_eq(n, 1)
}

///|
/// 空 movi 反例（bounds1）：同一头、movi 载荷 0 B → 48000 × 4 装不下 → 文本不出「每声道采样数」行、JSON `samples` 为 null；
/// 其他行（时长 / 码率 / 采样率 / 声道 / 位深）照旧
async test "AVI 文本 / JSON：空 movi 装不下 48000 × 4 → 不出采样数行、JSON null；其余行不变" {
  let report = @moodiainfo.probe(@moodiainfo.memory_reader(avit_file()))
  let text = text_report("x.avi", report)
  assert_false(text.contains("每声道采样数"))
  assert_true(
    text.contains(
      "  采样率：48000 Hz  声道数：2  位深：16 位\n  源时长：1 秒（48000/48000）  播放时长：1 秒（48000/48000）  码率：1536000 bit/s",
    ),
  )
  let j = report.to_json_string(indent=0)
  assert_true(j.contains("\"samples\":null"))
  assert_false(j.contains("\"samples\":48000"))
}

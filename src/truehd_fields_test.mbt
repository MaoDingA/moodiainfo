///|
// 裸 TrueHD / MLP 的 major sync 字段：按位布局（32 位 sync 之后）
//   TrueHD（stream_type BA）：ratebits(4) skip(4) modifier0(2) modifier1(2) ch_arr_stream1(5) modifier2(2) ch_arr_stream2(13)
//   MLP（stream_type BB）：group1_bits(4) group2_bits(4) ratebits(4) rate2(4) skip(11) ch_arr(5)
// 夹具 = ffmpeg libtruehd 对 44.1 kHz 单声道 sine 的真实 access unit 头 32 字节（校验通过），不含任何第三方素材。

///|
/// 真实 TrueHD access unit 头（44.1 kHz / mono）：`80 33 ff d8 | f8 72 6f ba | 80 f1 60 02 | b7 52 …`
fn tf_thd_head() -> Bytes {
  b"\x80\x33\xFF\xD8\xF8\x72\x6F\xBA\x80\xF1\x60\x02\xB7\x52\x00\x00\x00\x00\x8D\x9A\x10\x14\x00\x00\x00\x00\x00\x00\x00\x00\xEA\xC5"
}

///|
async test "裸 TrueHD：ratebits 在 head[8] 高 4 位（8 → 44100）；声道 = 主呈现 5 位图（head[9] 低 4 位 << 1 | head[10] 最高位 = 2 → C 组 1），与对照工具一致" {
  let data = tf_thd_head()
  assert_eq(@moodiainfo.sniff(data), @moodiainfo.Container::Truehd)
  let r = @moodiainfo.probe(@moodiainfo.memory_reader(data))
  guard r.tracks.length() == 1 && r.tracks[0] is Audio(a) else {
    fail("应恰有一条音频轨：\{r.tracks.length()}")
  }
  assert_eq(a.sample_rate, Some(44100))
  assert_eq(a.channels, Some(1))
  assert_eq(a.codec, Some("truehd"))
}

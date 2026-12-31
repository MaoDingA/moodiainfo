///|
// flv_color_test.mbt — FLV 视频色彩三元组的 -1 哨兵不得进 JSON：AVC 序列头里没有 VUI 色彩描述时
// 对应分量留空；三个分量都缺 → color 为 null（与 colr 盒缺失同口径）。黑盒经公开 probe。
// 夹具：仓库自制 libx264 基线样本的 avcC（无 VUI 色彩描述，见 avc_wbtest 的 avc_real_base420）。

///|
fn flc_avcc_no_color() -> Bytes {
  // 真实样本 flv_h264_aac.flv（ffmpeg libx264 High）的 avcC：01 64 00 0C FF E1 00 1A + SPS(26) + 01 00 04 + PPS，
  // SPS 的 VUI 没写 video_signal_type → 色彩三元组全缺
  tst_hex(
    "0164000CFFE1001A6764000CACD941419F9F011000000300100000030320F142996001000468EF8FCBFDF8F800",
  )
}

///|
/// AVC 视频 Tag（FLV 7.2）：首字节 = 帧类型（高 4 位）| codec id 7（低 4 位），第二字节 = AVC 包类型，
/// 其后 3 字节组合时间（0），再后载荷（序列头： avcC；帧：4 字节 NAL 长度 + NAL）
fn flc_video_tag(
  frame_type : Int32,
  pkt_type : Int32,
  ts : Int64,
  body : Bytes,
) -> Bytes {
  let head : Int32 = (frame_type << 4) | 7
  cp_flv_tag(
    9,
    ts,
    Bytes::from_array([head.to_byte(), pkt_type.to_byte(), 0, 0, 0]) + body,
  )
}

///|
async test "FLV AVC 序列头无 VUI 色彩描述 → color 为 null（不再输出 primaries/transfer/matrix = -1）；JSON 里无 -1 色彩；轨照出（codec h264、宽高来自 SPS）" {
  let seq = flc_video_tag(1, 0, 0L, flc_avcc_no_color())
  // 帧包：AVC 包类型 1 + 组合时间 + 4 字节 NAL 长度 + NAL（不带 NAL 起始码）
  let nal = Bytes::from_array([
    0x00, 0x00, 0x00, 0x05, 0x67, 0x42, 0x00, 0x0A, 0xF8,
  ])
  let f1 = flc_video_tag(1, 1, 0L, nal)
  let f2 = flc_video_tag(2, 1, 40L, nal)
  let f3 = flc_video_tag(2, 1, 80L, nal)
  let f = cp_flv_file_spec(seq + f1 + f2 + f3)
  let r = cp_probe(f)
  assert_eq(r.container, @moodiainfo.Flv)
  assert_eq(r.tracks.length(), 1)
  let v = match r.tracks[0] {
    @moodiainfo.Track::Video(x) => x
    _ => fail("应是视频轨")
  }
  assert_eq(v.codec, Some("h264"))
  // 宽高来自 SPS（非零、宽 > 高）；不猜具体值
  assert_true(
    v.width > 0 && v.height > 0 && v.width > v.height,
    msg="\{v.width}x\{v.height}",
  )
  assert_true(v.color is None, msg="无色彩描述应为 null")
  let j = r.to_json_string(indent=0)
  assert_false(j.contains("\"primaries\":-"), msg=j)
  assert_false(j.contains("\"transfer\":-"), msg=j)
  assert_false(j.contains("\"matrix\":-"), msg=j)
}

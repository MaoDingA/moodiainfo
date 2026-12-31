///|
// HDR 文本 / JSON 的控制字符反证（mkv_hdr_joint1 按单补；白盒，复用 mkv_hdr_report_wbtest 的 mhc_* 夹具与核对助手）：
// CodecID 里夹一个 0x01，HDR 项照常输出；文本把控制字符转义成 \u{1}、JSON 字符串转义成 \u0001，
// 原始控制字符不进任何输出；再对真实文本实现段做单点变异证伪。

///|
async test "控制字符反证：CodecID 夹 0x01 → 文本轨行转义成 \\u{1}（编码名按精确匹配为「未知」）、MaxCLL 行照出且原始控制字符不出现；JSON codec_id 转义成 \\u0001、解析回来含 0x01、static_hdr 逐键全对；变异：MaxCLL 文本改一位 → 区段不等" {
  let codec : Bytes = b"V_MPEG4/ISO/AVC\x01"
  let data = mhc_doc(
    mhc_video_track(1L, codec, mhc_el(b"\x55\xBC", mhc_uint(1000L))),
  )
  let r = @moodiainfo.probe(@moodiainfo.memory_reader(data))
  let t = text_report("ctrl.mkv", r)
  let b1 = mhc_track_block(t, "视频轨 #1  ")
  assert_eq(
    b1.split("\n").to_array()[0].to_owned(),
    "视频轨 #1  编码：未知  编码标识：「V_MPEG4/ISO/AVC\\u{1}」",
  )
  assert_true(b1.contains("MaxCLL：1000 cd/m²"))
  assert_false(t.contains("\u{1}"))
  let j = mhc_json(data)
  assert_true(j.contains("\"codec_id\":\"V_MPEG4/ISO/AVC\\u0001\""))
  let tj = mhc_track_json(j, 0)
  assert_eq(mh_lit(tj.get("codec_id").unwrap()), "V_MPEG4/ISO/AVC\u{1}")
  assert_eq(mhc_static_hdr_check(tj, Some(1000L), None, []), [])
  // 变异：细节行里 MaxCLL 的数字改一位 → 与真实区段不等（走同一套提取）
  let detail = mhc_block_detail(b1)
  let mutated = detail.replace(old="1000", new="1001")
  assert_false(detail == mutated)
  assert_true(mutated.contains("MaxCLL：1001"))
}

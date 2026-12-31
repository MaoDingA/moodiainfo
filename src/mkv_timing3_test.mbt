///|
/// mkv_timing3 黑盒（公开入口 probe）：① 真正非法的 DefaultDuration 声明放在 CodecPrivate 之后（TrackEntry 最末），
/// 必须阻断 VUI 回填，同时用独立字段证明 SPS 确实读到了；同片另一轨不受影响。② AVC VUI 在 fixed 后直接是
/// nal_hrd_parameters_present_flag（没有 poc_proportional_to_timing_flag），有无 HRD 的 SPS 与手算字节逐位相同。
/// 夹具与造数器在 mkv_timing_test.mbt / mkv_test.mbt。

///|
/// 十六进制字符 → 数值（只认 0-9 a-f）。
fn mkt_digit(c : Char) -> Int32 {
  if c >= '0' && c <= '9' {
    c.to_int() - '0'.to_int()
  } else {
    c.to_int() - 'a'.to_int() + 10
  }
}

///|
/// 十六进制文本 → Bytes（偶数长度）。
fn mkt_bytes(hex : String) -> Bytes {
  let cs = hex.to_array()
  let out : Array[Byte] = []
  let mut i = 0
  while i + 1 < cs.length() {
    out.push(((mkt_digit(cs[i]) << 4) | mkt_digit(cs[i + 1])).to_byte())
    i = i + 2
  }
  Bytes::from_array(out)
}

///|
async test "mkv_timing3 反例：有效 fixed=1 逐行 SPS 在 CodecPrivate 里、非法的 DefaultDuration 声明在 TrackEntry 最末 → frame_rate null（阻断回填），位深 / 逐行来自 SPS 证明 SPS 已读到；同片无 DD 轨照补、合法 DD 轨照用" {
  let sps = mkt_avcc(mkt_sps(num_units=1L, time_scale=20L))
  let bad_id_only = b"\x23\xE3\x83" // 完整 ID，后面没尺寸
  let bad_size_none = b"\x23\xE3\x83\x84" // 尺寸声明 4 字节，一个都没来
  let bad_size_half = b"\x23\xE3\x83\x84\x05" // 尺寸截半（4 字节只来 1 字节）
  let bad_value_cut = b"\x23\xE3\x83\x84\x05\xF5\xE1" // 尺寸完整 = 1e8，值只来 3 / 4
  let bad_unknown_1 = b"\x23\xE3\x83\xFF" // 一字节未知尺寸
  let bad_unknown_8 = b"\x23\xE3\x83\x01\xFF\xFF\xFF\xFF\xFF\xFF\xFF" // 8 字节未知尺寸
  let bad_huge = b"\x23\xE3\x83\x01\x80\x00\x00\x00\x00\x00\x00\x00" // 8 字节尺寸最高位置位
  let data = mkt_file(
    mkt_video(1L, cp=sps, extra=bad_id_only) +
    mkt_video(2L, cp=sps, extra=bad_size_none) +
    mkt_video(3L, cp=sps, extra=bad_size_half) +
    mkt_video(4L, cp=sps, extra=bad_value_cut) +
    mkt_video(5L, cp=sps, extra=bad_unknown_1) +
    mkt_video(6L, cp=sps, extra=bad_unknown_8) +
    mkt_video(7L, cp=sps, extra=bad_huge) +
    mkt_video(8L, cp=sps) +
    mkt_video(9L, dd=Some(mkt_dd(100000000L)), cp=sps), // 另一轨：合法 DD 1e8 与 VUI 10/1 一致 → 照用
  )
  let report = @moodiainfo.probe(@moodiainfo.memory_reader(data))
  assert_eq(report.tracks.length(), 9)
  // 七种非法声明：SPS 读到了（位深 8、逐行都来自 SPS），但帧率不许由 VUI 回填
  for i in 0..<7 {
    let v = mkbt_video_of(report, i)
    assert_eq(mkt_rate(v), "null")
    assert_eq(v.bit_depth, Some(8))
    assert_eq(v.interlaced, Some(false))
    assert_eq(v.width, 64)
  }
  // 无 DD 正例：VUI 补 10/1；另一轨合法 DD 与 VUI 一致 → 10/1
  let ok = mkbt_video_of(report, 7)
  assert_eq(
    (mkt_rate(ok), ok.bit_depth, ok.interlaced),
    ("10/1", Some(8), Some(false)),
  )
  assert_eq(mkt_rate(mkbt_video_of(report, 8)), "10/1")
  // JSON：七条视频轨 frame_rate 都是 null，两条正例是 10/1
  let json = report.to_json_string()
  assert_eq(json.contains("\"frame_rate\": null"), true)
  assert_eq(json.contains("\"frame_rate\": {"), true)
  assert_eq(json.contains("\"num\": 10,"), true)
  assert_eq(json.contains("\"num\": 30000"), false)
}

///|
async test "mkv_timing3 反例：FlagInterlaced 重复冲突两顺序（1 后 2 / 2 后 1）都分不清帧还是场 → 不补 VUI、不给值；单个 2（逐行）照补，单个 1（隔行）不补" {
  let sps = mkt_avcc(mkt_sps(num_units=1L, time_scale=20L))
  let report = @moodiainfo.probe(
    @moodiainfo.memory_reader(
      mkt_file(
        mkt_video(1L, interlaced=Some(1L), interlaced2=Some(2L), cp=sps) +
        mkt_video(2L, interlaced=Some(2L), interlaced2=Some(1L), cp=sps) +
        mkt_video(3L, interlaced=Some(2L), cp=sps) +
        mkt_video(4L, interlaced=Some(1L), cp=sps),
      ),
    ),
  )
  assert_eq(report.tracks.length(), 4)
  let a = mkbt_video_of(report, 0)
  let b = mkbt_video_of(report, 1)
  assert_eq((mkt_rate(a), a.interlaced, a.bit_depth), ("null", None, Some(8)))
  assert_eq((mkt_rate(b), b.interlaced, b.bit_depth), ("null", None, Some(8)))
  // 冲突轨里有合法 DD 也不给（分不清帧 / 场时长）
  let dd_report = @moodiainfo.probe(
    @moodiainfo.memory_reader(
      mkt_file(
        mkt_video(
          1L,
          interlaced=Some(1L),
          interlaced2=Some(2L),
          dd=Some(mkt_dd(100000000L)),
          cp=sps,
        ) +
        mkt_video(
          2L,
          interlaced=Some(2L),
          interlaced2=Some(1L),
          dd=Some(mkt_dd(100000000L)),
          cp=sps,
        ),
      ),
    ),
  )
  assert_eq(mkt_rate(mkbt_video_of(dd_report, 0)), "null")
  assert_eq(mkt_rate(mkbt_video_of(dd_report, 1)), "null")
  // 单个 2 = 逐行：VUI 照补；单个 1 = 隔行：不补
  let c = mkbt_video_of(report, 2)
  assert_eq((mkt_rate(c), c.interlaced), ("10/1", Some(false)))
  let d = mkbt_video_of(report, 3)
  assert_eq((mkt_rate(d), d.interlaced), ("null", Some(true)))
  // 冲突后再来第三个有效标志（1→2→1 / 2→1→2）：冲突一直保留到输出——interlaced 仍 None、帧率仍 null，SPS 也不补回；
  // 相同三次（2→2→2）不是冲突；冲突轨里带合法 DD 也不给；同片另一轨正常（mkv_timing3 续单）
  let third = @moodiainfo.probe(
    @moodiainfo.memory_reader(
      mkt_file(
        mkt_video(
          1L,
          interlaced=Some(1L),
          interlaced2=Some(2L),
          interlaced3=Some(1L),
          cp=sps,
        ) +
        mkt_video(
          2L,
          interlaced=Some(2L),
          interlaced2=Some(1L),
          interlaced3=Some(2L),
          cp=sps,
        ) +
        mkt_video(
          3L,
          interlaced=Some(2L),
          interlaced2=Some(2L),
          interlaced3=Some(2L),
          cp=sps,
        ) +
        mkt_video(
          4L,
          interlaced=Some(1L),
          interlaced2=Some(2L),
          interlaced3=Some(1L),
          dd=Some(mkt_dd(100000000L)),
          cp=sps,
        ) +
        mkt_video(5L, cp=sps),
      ),
    ),
  )
  assert_eq(third.tracks.length(), 5)
  let t1 = mkbt_video_of(third, 0)
  let t2 = mkbt_video_of(third, 1)
  let t3 = mkbt_video_of(third, 2)
  let t4 = mkbt_video_of(third, 3)
  let t5 = mkbt_video_of(third, 4)
  assert_eq(
    (mkt_rate(t1), t1.interlaced, t1.bit_depth),
    ("null", None, Some(8)),
  )
  assert_eq(
    (mkt_rate(t2), t2.interlaced, t2.bit_depth),
    ("null", None, Some(8)),
  )
  assert_eq(
    (mkt_rate(t3), t3.interlaced, t3.bit_depth),
    ("10/1", Some(false), Some(8)),
  )
  assert_eq(
    (mkt_rate(t4), t4.interlaced, t4.bit_depth),
    ("null", None, Some(8)),
  )
  assert_eq(
    (mkt_rate(t5), t5.interlaced, t5.bit_depth),
    ("10/1", Some(false), Some(8)),
  )
  assert_eq(third.to_json_string().contains("\"interlaced\": null"), true)
}

///|
async test "mkv_timing3：AVC VUI 在 fixed_frame_rate_flag 后直接是 nal_hrd_parameters_present_flag（没有 poc_proportional_to_timing_flag）；无 HRD 与 nal HRD 两种 SPS 与手算字节逐位相同，HRD 后四个长度字段各 5 位" {
  // 手算（ISO 14496-10 E.1.1 vui_parameters / E.1.2 hrd_parameters；位推导见 验证记录/CHECKLIST.md §2）：
  // 前缀 67 64 c0 0a ac b4 21 34 与 mkv_timing1 起的 SPS 相同；VUI 四个 absent 标志 + timing_present；
  // num_units=1、time_scale=20；fixed=1；之后 nal_hrd → (HRD) → vcl_hrd → (HRD) → [low_delay] → pic_struct → restriction → stop。
  // ① 无 HRD：fixed 后 nal 0 / vcl 0 / pic 0 / restriction 0 / stop 1 → 90 80
  assert_eq(mkt_bytes("6764c00aacb4213420000000200000029080").length(), 18)
  assert_eq(
    mkt_sps(num_units=1L, time_scale=20L),
    mkt_bytes("6764c00aacb4213420000000200000029080"),
  )
  // ② nal HRD：cpb_cnt ue(0)=1、两个 4 位 scale=0、两个 ue(0)=1、cbr 0、四个 5 位长度=0 → 9c 03 00 00 00 40
  assert_eq(
    mkt_sps(num_units=1L, time_scale=20L, hrd=true),
    mkt_bytes("6764c00aacb4213420000000200000029c0300000040"),
  )
  // 生产只读到 fixed 为止：两种 SPS 都给 10/1，位深 8 证明 SPS 整条采信
  let report = @moodiainfo.probe(
    @moodiainfo.memory_reader(
      mkt_file(
        mkt_video(
          1L,
          cp=mkt_avcc(mkt_bytes("6764c00aacb4213420000000200000029080")),
        ) +
        mkt_video(
          2L,
          cp=mkt_avcc(mkt_bytes("6764c00aacb4213420000000200000029c0300000040")),
        ),
      ),
    ),
  )
  for i in 0..<2 {
    let v = mkbt_video_of(report, i)
    assert_eq((mkt_rate(v), v.bit_depth), ("10/1", Some(8)))
  }
}

///|
async test "mkv_timing3：受限 Reader——截短 20 字节不报轨、整条文件与不截短一致；JSON 里 null 不带 num/den" {
  let sps = mkt_avcc(mkt_sps(num_units=1L, time_scale=20L))
  let data = mkt_file(
    mkt_video(1L, cp=sps, extra=b"\x23\xE3\x83\x84\x05") + mkt_video(2L, cp=sps),
  )
  let short = @moodiainfo.probe(vr_short(data, 20))
  assert_eq(short.tracks.length(), 0)
  let full = @moodiainfo.probe(@moodiainfo.memory_reader(data))
  assert_eq(mkt_rate(mkbt_video_of(full, 0)), "null")
  assert_eq(mkt_rate(mkbt_video_of(full, 1)), "10/1")
  assert_eq(full.to_json_string().contains("\"frame_rate\": null"), true)
}

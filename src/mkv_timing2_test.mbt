///|
/// mkv_timing2 黑盒：轨声明不可信时 VUI 不得回填；DD 与 VUI 一致性按精确整数关系；HRD 开启 / 时序截断 / fixed=0 字面量。
/// 复用 mkv_timing_test.mbt 的 mkt_* 夹具（同一黑盒包）。合成单测，不计 MediaInfo 字段覆盖率。

///|
async test "mkv_timing2 反例：有效 fixed=1 逐行 SPS 搭配不可信的轨声明（重复冲突 / 零 / 截断 / 溢出 / FlagInterlaced=1）→ frame_rate null，不能靠 VUI 回填；没写 DD 才补" {
  let sps = mkt_avcc(mkt_sps(num_units=1L, time_scale=20L))
  let tracks = mkt_video(
      1L,
      dd=Some(mkt_dd(100000000L) + mkt_dd(40000000L)),
      cp=sps,
    ) +
    mkt_video(2L, dd=Some(mkt_dd(0L)), cp=sps) +
    mkt_video(3L, cp=sps, extra=b"\x23\xE3\x83\x84\x05") + // 截断的 DD 放 TrackEntry 最末（mkv_timing3）
    mkt_video(4L, dd=Some(mkt_dd(1L, width=9)), cp=sps) +
    mkt_video(5L, dd=Some(mkt_dd(100000000L)), interlaced=Some(1L), cp=sps) +
    mkt_video(6L, interlaced=Some(1L), cp=sps) +
    mkt_video(7L, cp=sps)
  let report = @moodiainfo.probe(@moodiainfo.memory_reader(mkt_file(tracks)))
  assert_eq(report.tracks.length(), 7)
  assert_eq(mkt_rate(mkbt_video_of(report, 0)), "null")
  assert_eq(mkt_rate(mkbt_video_of(report, 1)), "null")
  assert_eq(mkt_rate(mkbt_video_of(report, 2)), "null")
  assert_eq(mkbt_video_of(report, 2).bit_depth, Some(8)) // SPS 读到了，截断的 DD 仍阻断回填（mkv_timing3）
  assert_eq(mkt_rate(mkbt_video_of(report, 3)), "null")
  assert_eq(mkt_rate(mkbt_video_of(report, 4)), "null")
  assert_eq(mkt_rate(mkbt_video_of(report, 5)), "null")
  // 没写 DD：VUI 的 10/1 补上
  assert_eq(mkt_rate(mkbt_video_of(report, 6)), "10/1")
  let json = report.to_json_string()
  assert_true(json.contains("\"num\": 10,"))
  // 非整数 VUI 也一样：冲突 DD + 1001/60000 → null；无 DD → 30000/1001
  let v = mkt_avcc(mkt_sps(num_units=1001L, time_scale=60000L))
  let r2 = @moodiainfo.probe(
    @moodiainfo.memory_reader(
      mkt_file(
        mkt_video(1L, dd=Some(mkt_dd(100000000L) + mkt_dd(40000000L)), cp=v) +
        mkt_video(2L, cp=v),
      ),
    ),
  )
  assert_eq(mkt_rate(mkbt_video_of(r2, 0)), "null")
  assert_eq(mkt_rate(mkbt_video_of(r2, 1)), "30000/1001")
}

///|
async test "mkv_timing2：DD 与 VUI 一致性按精确整数关系——VUI 帧间隔的向下 / 向上整纳秒都接受，恰差 1 整纳秒不接受；0 ns、非整数两邻界、极大时钟都不走浮点" {
  // 1001/60000：帧间隔 = 1e9 × 2002 / 60000 = 33366666.666… ns → 33366666（floor）/ 33366667（ceil）接受；±1 再外拒绝
  let v = mkt_avcc(mkt_sps(num_units=1001L, time_scale=60000L))
  let r = @moodiainfo.probe(
    @moodiainfo.memory_reader(
      mkt_file(
        mkt_video(1L, dd=Some(mkt_dd(33366666L)), cp=v) +
        mkt_video(2L, dd=Some(mkt_dd(33366667L)), cp=v) +
        mkt_video(3L, dd=Some(mkt_dd(33366665L)), cp=v) +
        mkt_video(4L, dd=Some(mkt_dd(33366668L)), cp=v),
      ),
    ),
  )
  assert_eq(mkt_rate(mkbt_video_of(r, 0)), "500000000/16683333")
  assert_eq(mkt_rate(mkbt_video_of(r, 1)), "1000000000/33366667")
  assert_eq(mkt_rate(mkbt_video_of(r, 2)), "null")
  assert_eq(mkt_rate(mkbt_video_of(r, 3)), "null")
  // 1/20：帧间隔恰为整数 100 000 000 ns → 只接受 100000000；差 1 ns（两侧）拒绝；差 0 即一致
  let t = mkt_avcc(mkt_sps(num_units=1L, time_scale=20L))
  let r2 = @moodiainfo.probe(
    @moodiainfo.memory_reader(
      mkt_file(
        mkt_video(1L, dd=Some(mkt_dd(100000000L)), cp=t) +
        mkt_video(2L, dd=Some(mkt_dd(100000001L)), cp=t) +
        mkt_video(3L, dd=Some(mkt_dd(99999999L)), cp=t),
      ),
    ),
  )
  assert_eq(mkt_rate(mkbt_video_of(r2, 0)), "10/1")
  assert_eq(mkt_rate(mkbt_video_of(r2, 1)), "null")
  assert_eq(mkt_rate(mkbt_video_of(r2, 2)), "null")
  // 极大时钟：nut = ts = 2^32−1 → 帧率 1/2，帧间隔恰 2 000 000 000 ns；nut = 2^32−1、ts = 1 → 帧间隔 8 589 934 590 000 000 000 ns（仍在 Int64 内，DD 要写 8 字节）
  let e1 = mkt_avcc(mkt_sps(num_units=4294967295L, time_scale=4294967295L))
  let e2 = mkt_avcc(mkt_sps(num_units=4294967295L, time_scale=1L))
  let r3 = @moodiainfo.probe(
    @moodiainfo.memory_reader(
      mkt_file(
        mkt_video(1L, dd=Some(mkt_dd(2000000000L)), cp=e1) +
        mkt_video(2L, dd=Some(mkt_dd(2000000001L)), cp=e1) +
        mkt_video(3L, cp=e1) +
        mkt_video(4L, dd=Some(mkt_dd(8589934590000000000L, width=8)), cp=e2) +
        mkt_video(5L, dd=Some(mkt_dd(8589934590000000001L, width=8)), cp=e2) +
        mkt_video(6L, cp=e2),
      ),
    ),
  )
  assert_eq(mkt_rate(mkbt_video_of(r3, 0)), "1/2")
  assert_eq(mkt_rate(mkbt_video_of(r3, 1)), "null")
  assert_eq(mkt_rate(mkbt_video_of(r3, 2)), "1/2")
  assert_eq(mkt_rate(mkbt_video_of(r3, 3)), "1/8589934590")
  assert_eq(mkt_rate(mkbt_video_of(r3, 4)), "null")
  assert_eq(mkt_rate(mkbt_video_of(r3, 5)), "1/8589934590")
}

///|
async test "mkv_timing2：VUI 余部按 AVC 真实结构——nal HRD、vcl HRD 开启都能跳过；时序截断整条 SPS 不采信；fixed=0 只是不保证固定（本库不给值，不断定 VFR）" {
  let hrd = mkt_avcc(mkt_sps(num_units=1L, time_scale=20L, hrd=true))
  // mkv_timing3：AVC 的 vui_timing_info 没有 poc_proportional_to_timing_flag（那是 HEVC 的），这轨改成 vcl HRD 开启
  let vcl = mkt_avcc(mkt_sps(num_units=1L, time_scale=20L, vcl=true))
  let full = mkt_sps(num_units=1L, time_scale=20L)
  let cut = mkt_avcc(full[:full.length() - 4].to_owned())
  let vfr = mkt_avcc(mkt_sps(num_units=1L, time_scale=20L, fixed=false))
  let report = @moodiainfo.probe(
    @moodiainfo.memory_reader(
      mkt_file(
        mkt_video(1L, cp=hrd) +
        mkt_video(2L, cp=vcl) +
        mkt_video(3L, cp=cut) +
        mkt_video(4L, dd=Some(mkt_dd(100000000L)), cp=cut) +
        mkt_video(5L, cp=vfr) +
        mkt_video(6L, dd=Some(mkt_dd(40000000L)), cp=vfr),
      ),
    ),
  )
  assert_eq(mkt_rate(mkbt_video_of(report, 0)), "10/1")
  assert_eq(mkt_rate(mkbt_video_of(report, 1)), "10/1")
  // 截断的 SPS 不给任何事实：无 DD → null；有合法 DD → 轨值照用
  assert_eq(mkt_rate(mkbt_video_of(report, 2)), "null")
  assert_eq(mkt_rate(mkbt_video_of(report, 3)), "10/1")
  // fixed=0：VUI 不给；无 DD → null；有合法 DD → 轨值（25/1）照用，不算冲突
  assert_eq(mkt_rate(mkbt_video_of(report, 4)), "null")
  assert_eq(mkt_rate(mkbt_video_of(report, 5)), "25/1")
  // 受限 Reader：短读 20 字节不报轨（既有口径），不限短读时与上面一致
  let data = mkt_file(
    mkt_video(1L, dd=Some(mkt_dd(100000000L) + mkt_dd(40000000L)), cp=hrd) +
    mkt_video(2L, cp=hrd),
  )
  let short = @moodiainfo.probe(vr_short(data, 20))
  assert_eq(short.tracks.length(), 0)
  let full_r = @moodiainfo.probe(vr_short(data, 0))
  assert_eq(mkt_rate(mkbt_video_of(full_r, 0)), "null")
  assert_eq(mkt_rate(mkbt_video_of(full_r, 1)), "10/1")
}

///|
/// mkv_timing3 黑盒（公开入口 probe）：vcl_hrd_parameters_present_flag 在 nal HRD 之后；任一 HRD 存在时
/// low_delay_hrd_flag 只写一次。单独一文件：首败时旧造数器没有 vcl~ 参数（logs/04 / 06 的编译错即佐证），
/// 这两例在造数器修正后才能编译；手算字节见 验证记录/CHECKLIST.md §2。夹具在 mkv_timing_test.mbt。
async test "mkv_timing3：vcl_hrd_parameters_present_flag 在 nal HRD 之后；任一 HRD 存在时 low_delay_hrd_flag 只写一次——vcl HRD 与两个 HRD 都在的 SPS 与手算字节逐位相同" {
  // ③ vcl HRD：nal 0、vcl 1 + 同样的 HRD（32 位：ue 1 + 4 + 4 + 1 + 1 + 1 + 5×4）、low_delay 0 → 96 01 80 00 00 40
  //    （初稿手算把 brs1 / restr 归错字节写成 …80，首败见 logs/14；按 E.1.2 逐位重推：byte 17 = ts30-32 + fixed + nal + vcl + cpb + brs1，
  //    byte 18 = brs2-4 + css×4 + brv，byte 19 = csv + cbr + icrdl×5 + crdl1-2，byte 20 = crdl3-5 + dpbdl×5，byte 21 = tol×5 + low + pic，
  //    byte 22 = restr 0 + stop 1 = 0x40）
  assert_eq(
    mkt_sps(num_units=1L, time_scale=20L, vcl=true),
    mkt_bytes("6764c00aacb421342000000020000002960180000040"),
  )
  // ④ 两个 HRD 都在：nal HRD → vcl 1 + HRD → low_delay 只写一次 → 9c 03 00 00 06 01 80 00 00 40（末位 restr 0 + stop 1 = 0x40；
  //    逐位编号：byte 17 = ts30-32 fixed nal cpb brs1-2，18 = brs3-4 css×4 brv csv，19 = cbr icrdl×5 crdl1-2，20 = crdl3-5 dpbdl×5，
  //    21 = tol×5 vcl cpb brs1，22 = brs2-4 css×4 brv，23 = csv cbr icrdl×5 crdl1，24 = crdl2-5 dpbdl1-4，25 = dpbdl5 tol×5 low pic，26 = restr stop）
  assert_eq(
    mkt_sps(num_units=1L, time_scale=20L, hrd=true, vcl=true),
    mkt_bytes("6764c00aacb4213420000000200000029c030000060180000040"),
  )
  let report = @moodiainfo.probe(
    @moodiainfo.memory_reader(
      mkt_file(
        mkt_video(
          3L,
          cp=mkt_avcc(mkt_bytes("6764c00aacb421342000000020000002960180000040")),
        ) +
        mkt_video(
          4L,
          cp=mkt_avcc(
            mkt_bytes("6764c00aacb4213420000000200000029c030000060180000040"),
          ),
        ),
      ),
    ),
  )
  for i in 0..<2 {
    let v = mkbt_video_of(report, i)
    assert_eq((mkt_rate(v), v.bit_depth), ("10/1", Some(8)))
  }
}

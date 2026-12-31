///|
// ts_hevc2 读量对照：同一 Reader（TseReader）、同一输入，在 H 对照实现副本与本实现各跑一次，逐请求 at / want / got 与总量须逐序逐字同（本单不新增读取）；
// 非 HEVC 轨字段、标签须同；HEVC 字段只在修的四处变（② 包中到顶 ×2、③ 中止 / 欠字节）。打印复用 ts_adts_verify_test.mbt 的 tv_dump。
// 场景：P 单包冲突 / Q 头跨包同值 / R 体跨包冲突 / S 结束起始码跨包同值（各有界、无界+下一 PUSI、无界 EOF 三种）；
// T 4097 包中到顶（无冲突）/ U 4097 包尾到顶 / V 5000 窗外冲突 包中到顶 / W 4097 冲突在窗内 包尾到顶 / X 有界欠字节 + 下一 PUSI
// （扫描中止例走 TstShortReader、tv_dump 只收 TseReader，读量对照不列；其诊断在 ts_hevc2_test.mbt ③）。

///|
fn tzr_input(kind : Int32) -> Bytes raise {
  match kind {
    0 =>
      tz_build(
        tse_pes(0xE0, payload=tz_two(th_sps_crop10()), len=-1, pts=Some(90000L)),
        [],
        next=false,
      )
    1 =>
      tz_build(
        tse_pes(
          0xE0,
          payload=tz_two(th_sps_plain64()),
          len=-1,
          pts=Some(90000L),
        ),
        [49],
        next=false,
      )
    2 =>
      tz_build(
        tse_pes(0xE0, payload=tz_two(th_sps_crop10()), len=0, pts=Some(90000L)),
        [60],
        next=true,
      )
    3 =>
      tz_build(
        tse_pes(0xE0, payload=tz_two(th_sps_plain64()), len=0, pts=Some(90000L)),
        [79],
        next=false,
      )
    4 => tz_build(tz_long(4097), [], next=false)
    5 => tz_build(tz_long(4097), [4110], next=false)
    6 => tz_build(tz_long(5000, with_b=true, b_late=true), [], next=false)
    7 => tz_build(tz_long(4097, with_b=true), [4110], next=false)
    _ => {
      let pay = b"\x00\x00\x00\x01" +
        th_sps_plain64() +
        b"\x00\x00\x01" +
        th_nal_fill(400)
      let (pkts, _) = tz_split_at(
        tse_pes(0xE0, payload=pay, len=-1, pts=Some(90000L)),
        [],
      )
      let (pk2, _) = tz_split_at(tz_next_pes(), [], cc0=1)
      tse_cat(
        [
          tst_null_packet(),
          tse_psi(0x0000, 0, tar_pat1()),
          tse_psi(
            0x0100,
            0,
            tar_pmt(program=1, version=0, pcr_pid=0x100, streams=[
              (0x24, 0x102, b""),
            ]),
          ),
          pkts[0],
        ] +
        pk2,
      )
    }
  }
}

///|
async test "ts_hevc2 读量对照 P–X：同一 Reader 同一输入，逐请求 at / want / got 与总量；非 HEVC 轨字段与标签两边须同" {
  let names : Array[String] = [
    "P_single_conflict_bounded", "Q_head_cross_same_bounded", "R_body_cross_conflict_unb_next",
    "S_endsc_cross_same_unb_eof", "T_4097_mid_pkt", "U_4097_edge_pkt_end", "V_5000_conflict_out_of_window_mid",
    "W_conflict_in_window_4097_edge", "X_bounded_owing_next_pusi",
  ]
  for k in 0..<9 {
    let rd = tse_reader(tzr_input(k.to_int()))
    let r = @moodiainfo.probe(rd)
    tv_dump(names[k], r, rd)
  }
}

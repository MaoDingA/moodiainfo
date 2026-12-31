///|
// ts_hevc1 读量对照：同一 Reader（TseReader）、同一输入，在 Y 原产品（beforeY/）与本实现各跑一次，逐请求 at / want / got 与总量须逐序逐字同
// （HEVC 接入不新增读取）；非 HEVC 轨的全部原有字段、标签须同；HEVC 轨字段只在本实现有数。场景：A 188 正例（含 AVC）；B M2TS 192；C 跨包；
// D TS 加扰反例；E 槽位 (b)（HEVC 先 + 15 AAC + AVC）；F 槽位 (c)（15 AC-3 + HEVC + 第 16 AC-3）。打印复用 ts_adts_verify_test.mbt 的 tv_dump。

///|
fn thr_input(kind : Int32) -> Bytes {
  match kind {
    0 => th_file(th_pmt(), th_pes(th_sps_plain64()))
    1 => tst_m2ts(th_file(th_pmt(with_avc=false), th_pes(th_sps_10_422())))
    2 =>
      th_file(th_pmt(with_avc=false), th_pes(th_sps_crop10(), prefix_fill=150))
    3 =>
      tse_cat(
        [
          tst_null_packet(),
          tse_psi(0x0000, 0, tar_pat1()),
          tse_psi(0x0100, 0, th_pmt(with_avc=false)),
        ] +
        tse_split(
          0x102,
          th_pes(th_sps_crop10(), prefix_fill=150),
          scramble_at=1,
        ),
      )
    4 =>
      ths_build(
        [(0x1B, 0x101, b""), (0x24, 0x102, b"")] + ths_aac(15).0,
        [(0x102, th_pes(th_sps_plain64()))] +
        ths_aac(15).1 +
        [(0x101, tad_avc_pes())],
      )
    _ => {
      let streams0 : Array[(Int32, Int32, Bytes)] = [(0x24, 0x102, b"")]
      let segs0 : Array[(Int32, Bytes)] = [(0x102, th_pes(th_sps_plain64()))]
      let streams = streams0.copy()
      let segs = segs0.copy()
      for i in 0..<15 {
        streams.push((0x81, 0x140 + i, tar_reg_ac3()))
        segs.push((0x140 + i, tad_ac3_pes()))
      }
      streams.push((0x81, 0x120, tar_reg_ac3()))
      segs.push((0x120, tad_ac3_pes()))
      ths_build(streams, segs)
    }
  }
}

///|
async test "ts_hevc1 读量对照 A–F：同一 Reader 同一输入，逐请求 at / want / got 与总量；非 HEVC 轨字段两边须同，HEVC 字段只在本实现有数" {
  let names : Array[String] = [
    "A_188_with_avc", "B_m2ts_192", "C_cross_packet", "D_scrambled", "E_slot_hevc_first_15aac_avc",
    "F_slot_15ac3_hevc_last_ac3",
  ]
  for k in 0..<6 {
    let rd = tse_reader(thr_input(k.to_int()))
    let r = @moodiainfo.probe(rd)
    tv_dump(names[k], r, rd)
  }
}

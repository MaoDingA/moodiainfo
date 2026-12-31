///|
// ts_avc_color1 读量对照：同一 Reader（TseReader）、同一输入，在 A 对照实现副本与本实现各跑一次，逐请求 at / want / got 与总量须逐序逐字同（本单不新增读取）；
// TRK 行（旧字段：尺寸 / 位深 / 色度 / 逐行 / 帧率 / 时长 / 音频字段）与标签两边须同；JSON 只归一 AVC 轨的 color 四键（primaries / transfer / matrix /
// full_range）后两边须同。场景：A BT.709 有限；B BT.2020 PQ 全；C 只有范围；D 无色彩描述（mkt_sps timing-only）；E M2TS 192；F 混排 HEVC + AAC + MPEG；
// G PMT 换版撤回；H VUI 截断；I 同一 PES 在 60 处切一刀（AF 分包）。

///|
fn tvr_input(kind : Int32) -> Bytes raise {
  match kind {
    0 => tvc_file(tvc_bt709_limited())
    1 => tvc_file(tvc_bt2020_pq_full())
    2 => tvc_file(tvc_range_only_limited())
    3 => tvc_file(mkt_sps(num_units=1L, time_scale=20L))
    4 => tvc_file(tvc_bt709_limited(), m2ts=true)
    5 =>
      tvc_file(
        tvc_bt709_limited(),
        with_hevc=true,
        with_aac=true,
        with_mpa=true,
      )
    6 => {
      let file = tvc_file(tvc_bt709_limited())
      file +
      tse_psi(
        0x0100,
        1,
        tar_pmt(program=1, version=1, pcr_pid=0x100, streams=[
          (0x24, 0x101, b""),
        ]),
      )
    }
    7 => tvc_file(tvc_cut(3))
    _ => {
      let pes = tse_pes(
        0xE0,
        payload=tse_annexb([
          tse_sei(120),
          b"\x09\x10",
          tvc_bt709_limited(),
          b"\x68\xCE\x38\x80",
          b"\x65\x88\x84\x00\x21",
        ]),
        len=0,
        pts=Some(90000L),
      )
      let (pkts, _) = tz_split_at(pes, [60], cc0=3, pid=0x101)
      let head : Array[Bytes] = [
        tst_null_packet(),
        tse_psi(0x0000, 0, tar_pat1()),
        tse_psi(0x0100, 0, tse_pmt_es()),
      ]
      tse_cat(head) + tse_cat(pkts)
    }
  }
}

///|
async test "ts_avc_color1 读量对照 A–I：同一 Reader 同一输入，逐请求 at / want / got 与总量；TRK 行与标签两边须同" {
  let names : Array[String] = [
    "A_bt709_limited", "B_bt2020_pq_full", "C_range_only", "D_no_colour_desc", "E_m2ts_192",
    "F_mixed_hevc_aac_mpa", "G_pmt_version_revoke", "H_vui_cut", "I_af_cut_60",
  ]
  for k in 0..<9 {
    let rd = tse_reader(tvr_input(k.to_int()))
    let r = @moodiainfo.probe(rd)
    tv_dump(names[k], r, rd)
  }
}

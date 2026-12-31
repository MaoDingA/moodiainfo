///|
// ts_mpeg2video2 读量对照：同一 Reader（TseReader）、同一输入，在 V 对照实现副本与本实现各跑一次——V 不收 0x02，所以 16 槽里只有 15 条收集器、第 17 条旧类
// 到时不需让位；本实现收 0x02 后第 17 条旧类让 0x02 出局。两边逐请求 at / want / got 与总量、标签、全部轨的 TRK / TRKX 行须逐字同（0x02 轨两边都是
// mpeg2video 0 0；MPEG 音频与 14 旧两边都有数）。场景：A–D 主例四种最后到（AVC / AC-3 / AAC / HEVC）；E 0x04 MPEG-2 音频；F 0x02 先到；
// G / H 0x02 state 0 / 2；I M2TS 192；J 对照（无 0x02）；K M 槽位 (a) 补核。

///|
fn tm2_input(kind : Int32) -> Bytes raise {
  match kind {
    0 => tm2_scene(4, 1, 0)
    1 => tm2_scene(4, 1, 1)
    2 => tm2_scene(4, 1, 2)
    3 => tm2_scene(4, 1, 3)
    4 => tm2_scene(5, 1, 0)
    5 => tm2_scene(4, 1, 0, m2v_first=true)
    6 => tm2_scene(4, 0, 0)
    7 => tm2_scene(4, 2, 0)
    8 => tm2_scene(4, 1, 0, m2ts=true)
    _ => tm2_control_file()
  }
}

///|
async test "ts_mpeg2video2 读量对照 A–J：同一 Reader 同一输入，逐请求 / 标签 / 全部轨 TRK + TRKX；对 V 原产品须逐字同" {
  let names : Array[String] = [
    "A_late_avc", "B_late_ac3", "C_late_aac", "D_late_hevc", "E_mpa_mpeg2_0x04",
    "F_m2v_first", "G_m2v_state0", "H_m2v_state2", "I_m2ts_192", "J_control_no_m2v",
  ]
  for k in 0..<10 {
    let rd = tse_reader(tm2_input(k.to_int()))
    let r = @moodiainfo.probe(rd)
    tv_dump(names[k], r, rd)
    for t in r.tracks {
      println(tmg_extra_line(t))
    }
  }
}

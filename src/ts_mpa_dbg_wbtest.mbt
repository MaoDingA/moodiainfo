///|
// ts_mpa1 白盒扫掠（文件名 dbg 是初版排查时起的，按「不删不移」保留；内容已改为正式回归）：
// 两帧有界 PES（848 B）在 PES 偏移 14..847 每 1 字节处切一刀（AF 分包）后喂包 → 槽位一律 state 1、字段写回、buf 0。
// 助手在 ts_mpa_wbtest.mbt（tmw_packet / tmw_split / tmw_pes / tmw_frame / tmw_slot）。

///|
test "ts_mpa1 白盒扫掠：两帧有界 PES 在 14..847 每个偏移切一刀 → 全部 state 1 且字段写回" {
  let pes = tmw_pes(tmw_frame() + tmw_frame())
  let psi = tvw_psi3([(0x03, 0x110, b"")])
  let cc0 = psi.length().to_int()
  let mut bad = ""
  for c in 14..<pes.length() {
    let all = tvw_psi3([(0x03, 0x110, b"")])
    for p in tmw_split(pes, [c], cc0) {
      all.push(p)
    }
    let layout = tvw_feed(all)
    let s = tmw_slot(layout, 0x110)
    if !(s.contains("state=1") && s.contains("es=true")) {
      bad = bad + c.to_string() + ":" + s + " "
    }
  }
  assert_eq(bad, "")
}

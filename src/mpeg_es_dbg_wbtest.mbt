///|
// mpeg_es_recognition1 · 白盒：VOL / VOP 读取边界与 512 首窗精测（字面夹具副本；读量测试在黑盒）
test "白盒·VOL / VOP 边界：VOL 头在下个起始码前必须完整；VOP 头同理；截断一字节拒；512 窗口精测（VOP 末字节恰在 511 认 / 512 拒）" {
  let vol : Bytes = b"\x00\x00\x01\x20\x00\x84\x40\x07\xA8\x50\x20\xF0\x80"
  let vop : Bytes = b"\x00\x00\x01\xB6\x10\xC0"
  // 完整 VOL：一次有界解析返回 tib = 5；VOP 用该 tib 合法
  let v = vol + vop + Bytes::make(16, b'\x00')
  assert_eq(mpeg4_vol_parse(v, at=0, n=v.length()), 5)
  assert_true(mpeg4_vop_ok(v, at=vol.length(), n=v.length(), tib=5))
  // VOL 截断一字节（末 marker 缺）→ 拒
  let cut = vol[0:vol.length() - 1].to_owned() + vop
  assert_eq(mpeg4_vol_parse(cut, at=0, n=cut.length()), -1)
  // VOL 后紧跟另一个起始码（VOL 只剩 4 字节）→ 拒
  let bare : Bytes = b"\x00\x00\x01\x20\x00\x00\x01\xB6\x10\xC0"
  assert_eq(mpeg4_vol_parse(bare, at=0, n=bare.length()), -1)
  // VOP 截断：只剩起始码 + 1 字节（需 11 位 = 2 字节）→ 拒
  let vcut = vol + b"\x00\x00\x01\xB6\x10"
  assert_false(mpeg4_vop_ok(vcut, at=vol.length(), n=vcut.length(), tib=5))
  // 512 窗口精测：同一合法前缀（VOS + VO + VOL = 22 字节）+ 零填充 + VOP（6 字节）。
  // VOP 末字节偏移 = 22 + pad + 5；末字节恰在 511 → pad = 484；恰在 512 → pad = 485。输入实际含该字节（后再补 16）。
  let prefix = b"\x00\x00\x01\xB0\x01" + b"\x00\x00\x01\x00" + vol
  assert_eq(prefix.length(), 22)
  let in511 = prefix +
    Bytes::make(484, b'\x00') +
    vop +
    Bytes::make(16, b'\x00')
  assert_eq(22 + 484 + 5, 511)
  assert_true(mpeg4_visual_header_ok(in511))
  let at512 = prefix +
    Bytes::make(485, b'\x00') +
    vop +
    Bytes::make(16, b'\x00')
  assert_eq(22 + 485 + 5, 512)
  assert_false(mpeg4_visual_header_ok(at512))
  // 前缀整体在 512 外：首字节不是 B0/B5/00–2F（是 00 但 start_code_at 读 00 00 00 00 → −1）→ 前置判定拒
  let far = Bytes::make(512, b'\x00') + prefix + vop
  assert_false(mpeg4_visual_header_ok(far))
}

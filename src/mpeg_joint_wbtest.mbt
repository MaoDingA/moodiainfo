///|
// mpeg_mdta_ps_joint1 · 合流白盒：MPEG 两裸流短读（同包裸名；读量在黑盒 mpeg_joint_test.mbt，文本 + JSON 在 cmd/main 的 mpeg_es_wbtest）

///|
let mjw_m1 : Bytes = b"\x00\x00\x01\xB3\x2D\x02\x40\x13\xFF\xFF\xEE\xF0\x00\x00\x01\x00\x00\x07\xFF\xF8"

///|
let mjw_m4 : Bytes = b"\x00\x00\x01\xB0\x01\x00\x00\x01\x00\x00\x00\x01\x20\x00\x84\x40\x07\xA8\x50\x20\xF0\x80\x00\x00\x01\xB6\x10\xC0"

///|
test "短读·MPEG 两裸流：序列头 / VOL 缺一字节 → Unknown；恰够 → 认；图像/VOP 缺 → Unknown" {
  // MPEG-1 序列头缺末字节（11 字节）→ 拒
  assert_eq(sniff(mjw_m1[0:11].to_owned()), Container::Unknown)
  // 序列头完整（12）但无图像 → 拒
  assert_eq(sniff(mjw_m1[0:12].to_owned()), Container::Unknown)
  // 序列头 + 图像起始码（16）→ 认（图像起始码即可，图像头不读）
  assert_eq(sniff(mjw_m1[0:16].to_owned()), Container::Mpeg12Video)
  // MPEG-4 VOS + VO + VOL 缺末字节（21）→ 拒
  assert_eq(sniff(mjw_m4[0:21].to_owned()), Container::Unknown)
  // VOL 完整无 VOP（22）→ 拒
  assert_eq(sniff(mjw_m4[0:22].to_owned()), Container::Unknown)
  // VOP 只 4 字节起始码（26）→ 拒
  assert_eq(sniff(mjw_m4[0:26].to_owned()), Container::Unknown)
  // VOP 5 字节（27，需 11 位 = 2 字节头）→ 拒
  assert_eq(sniff(mjw_m4[0:27].to_owned()), Container::Unknown)
  // 恰够（28 = VOS 5 + VO 4 + VOL 13 + VOP 6）→ 认
  assert_eq(mjw_m4.length(), 28)
  assert_eq(sniff(mjw_m4), Container::Mpeg4Visual)
}

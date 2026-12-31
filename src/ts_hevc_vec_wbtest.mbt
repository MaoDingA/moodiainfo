///|
// ts_hevc1 黑盒向量生成（一次性、只在本实现跑）：用既有白盒造数器 hevcw_sps（mkv_hevc_wbtest.mbt）产出本单黑盒测试要嵌的 SPS 十六进制，
// 这里只打印；黑盒测试里嵌常量并注明出处。参数：显示尺寸 / 裁剪 / 位深 / 色度 / NAL 头变体 / 截断。

///|
/// Bytes → 十六进制（复用 wav_hex，切一片 BytesView）
fn vec_hex(b : Bytes) -> String {
  wav_hex(b[0:b.length()])
}

///|
test "ts_hevc1 向量打印：hevcw_sps 各参数的 SPS NAL 十六进制" {
  let good10_422 = hevcw_sps(
    width=128L,
    height=72L,
    chroma=2L,
    bd_luma=2L,
    bd_chroma=2L,
  )
  println("VEC good10_422_128x72 \{vec_hex(good10_422)}")
  let mono16 = hevcw_sps(
    width=96L,
    height=48L,
    chroma=0L,
    bd_luma=8L,
    bd_chroma=8L,
  )
  println("VEC mono16_96x48 \{vec_hex(mono16)}")
  let crop10 = hevcw_sps(
    width=1920L,
    height=1088L,
    chroma=1L,
    bd_luma=2L,
    bd_chroma=2L,
    crop=Some((0L, 0L, 0L, 8L)),
  )
  println("VEC crop10_1920x1088_bottom8 \{vec_hex(crop10)}")
  let bad_forbidden = hevcw_sps(forbidden=true)
  println("VEC bad_forbidden \{vec_hex(bad_forbidden)}")
  let bad_layer = hevcw_sps(layer=1L)
  println("VEC bad_layer1 \{vec_hex(bad_layer)}")
  let bad_tid0 = hevcw_sps(tid_plus1=0L)
  println("VEC bad_tid0 \{vec_hex(bad_tid0)}")
  let bad_tid2 = hevcw_sps(tid_plus1=2L)
  println("VEC bad_tid2 \{vec_hex(bad_tid2)}")
  let bad_type32 = hevcw_sps(nal_type=32L)
  println("VEC bad_type32 \{vec_hex(bad_type32)}")
  let cut2 = hevcw_sps(cut=2)
  println("VEC cut2 \{vec_hex(cut2)}")
  let cut8 = hevcw_sps(cut=8)
  println("VEC cut8 \{vec_hex(cut8)}")
  let cut6 = hevcw_sps(cut=6)
  println("VEC cut6 \{vec_hex(cut6)}")
  let plain64 = hevcw_sps()
  println("VEC plain64 \{vec_hex(plain64)}")
}

///|
// ts_mpeg2video2 · 主例场景 A（14 旧 + 0x03 MPEG 音频 + 0x02，AVC 最后到，188 TS）的整文件十六进制打印（一次性、只在本实现跑）：
// cmd/main 的文本白盒要嵌这份常量（cmd/main 包拿不到 src 测试助手）。同一常量对 V 副本与本实现都跑，文本行须一致。

///|
/// 大写十六进制（黑盒拿不到产品内部的 wav_hex，本地写一个只用于打印；Char.to_string 在这里打出的是码点十进制，所以用字面量分支）
fn tm2_nib(x : Int32) -> String {
  if x < 10 {
    match x {
      0 => "0"
      1 => "1"
      2 => "2"
      3 => "3"
      4 => "4"
      5 => "5"
      6 => "6"
      7 => "7"
      8 => "8"
      _ => "9"
    }
  } else {
    match x {
      10 => "A"
      11 => "B"
      12 => "C"
      13 => "D"
      14 => "E"
      _ => "F"
    }
  }
}

///|
fn tm2_hex(b : Bytes) -> String {
  let mut out = ""
  for i in 0..<b.length() {
    let x = b[i].to_int()
    out = out + tm2_nib(x >> 4) + tm2_nib(x & 0xF)
  }
  out
}

///|
test "ts_mpeg2video2 场景 A 整文件十六进制打印（供 cmd/main 文本白盒嵌入）" {
  let f = tm2_scene(4, 1, 0)
  println("SCENE_A_LEN \{f.length()}")
  println("SCENE_A_HEX \{tm2_hex(f)}")
  assert_eq(f.length() % 188, 0)
}

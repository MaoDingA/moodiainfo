///|
// mkv_track_bps3 · 适配层：B 原测 mkv_track_bps_wbtest.mbt（按令从 B 精确恢复、SHA 2d29c0fb…）调用 String 版 mkv_bps_parse；
// mkv_track_bps2 起产品路径改走字节版 mkv_bps_parse_bytes（不消耗文本预算）。本文件在**新增白盒**里补一个同名 String 入口：
// @utf8.encode（根 moon.pkg 已 import，aiff_wbtest.mbt:79 范本）转真实 UTF-8 后只调产品字节版——B 原件 18 条输入 / 期望一字不动。
// 非 ASCII（含全角数字）按 UTF-8 原字节送入，字节版对 ≥ 0x80 一律拒。

///|
fn mkv_bps_parse(s : String) -> Int64? {
  let utf8 : Bytes = @utf8.encode(s)
  if utf8.length() == 0 {
    return None
  }
  mkv_bps_parse_bytes(utf8, 0, utf8.length())
}

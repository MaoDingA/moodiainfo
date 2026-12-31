///|
/// 解析 MP4 / MOV `tx3g` / `mov_text` 的单个样本载荷：
///
/// ```
/// +0  u16 大端  文本字节长度 n
/// +2  n 字节    文本（UTF-8；带 UTF-16 BOM 时按 UTF-16）
/// +2+n …       修饰盒（styl / hlit / hclr / box / twrt …），本函数只跳过不解析
/// ```
///
/// `index` 为 0，`start_ms` / `end_ms` 由调用方按样本时间给（`end = start + duration`）；
/// 载荷不足 2 字节、声明长度为 0、或声明长度超出载荷（损坏）→ `None`。
pub fn parse_tx3g_sample(
  payload : Bytes,
  start_ms : Int64,
  duration_ms : Int64,
) -> CaptionCue? {
  let n = payload.length()
  if n < 2 {
    return None
  }
  let text_len = (payload[0].to_int() << 8) | payload[1].to_int()
  if text_len == 0 {
    return None
  }
  if 2 + text_len > n {
    return None
  }
  let text = cap_decode_bytes(payload[2:2 + text_len].to_owned())
  Some({
    index: 0,
    start_ms,
    end_ms: start_ms + duration_ms,
    speaker: None,
    style: None,
    region: None,
    raw_text: text,
    plain_text: text,
  })
}

///|
/// 多个 `tx3g` 样本聚合成一份文档：每项是（样本载荷, 开始毫秒, 时长毫秒），解析不了的样本跳过，
/// `index` 从 1 起按出现顺序，`format` 为 `"tx3g"`。
pub fn tx3g_document(samples : Array[(Bytes, Int64, Int64)]) -> CaptionDocument {
  let b = CapBuilder::new()
  let mut index = 0
  for sample in samples {
    match parse_tx3g_sample(sample.0, sample.1, sample.2) {
      None => ()
      Some(cue) => {
        index += 1
        b.cues.push({ ..cue, index, })
      }
    }
  }
  b.to_doc("tx3g")
}

///|
/// 读大端 u32。
fn cap_be32(payload : Bytes, at : Int32) -> Int64 {
  (payload[at].to_int64() << 24) |
  (payload[at + 1].to_int64() << 16) |
  (payload[at + 2].to_int64() << 8) |
  payload[at + 3].to_int64()
}

///|
/// 列出 `tx3g` 样本文本之后跟着的修饰盒类型名（`styl` / `hlit` / `hclr` / `box` / `twrt` / `warp`），
/// 按出现顺序；盒头越界或长度 < 8 就停。纯事实枚举，供核查用。
pub fn tx3g_sample_boxes(payload : Bytes) -> Array[String] {
  let out : Array[String] = []
  let n = payload.length()
  if n < 2 {
    return out
  }
  let text_len = (payload[0].to_int() << 8) | payload[1].to_int()
  let mut pos = 2 + text_len
  while pos + 8 <= n {
    let size = cap_be32(payload, pos)
    if size < 8 || pos.to_int64() + size > n.to_int64() {
      break
    }
    let name = StringBuilder()
    for k in (pos + 4)..<(pos + 8) {
      name.write_char(payload[k].to_char())
    }
    out.push(name.to_string())
    pos += size.to_int()
  }
  out
}

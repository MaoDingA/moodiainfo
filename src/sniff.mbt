///|
/// ISO 基础媒体文件里，除了 `ftyp` 还可以排在文件开头的盒类型。
let bare_isobmff_types : ReadOnlyArray[String] = [
  "moov", "mdat", "free", "skip", "wide", "pnot", "styp", "moof", "sidx",
]

///|
/// 按文件开头的字节判断容器类型。
///
/// `data` 是文件开头的一段。传 64 KiB 时结果最可靠，只有前几个字节也能判定多数容器。
/// 数据不够或认不出时返回 Unknown，不会越界。
///
/// ```mbt check
/// test {
///   let head = b".snd\x00\x00\x00\x18\xFF\xFF\xFF\xFF\x00\x00\x00\x03\x00\x00\xAC\x44\x00\x00\x00\x02"
///   assert_eq(@moodiainfo.sniff(head), @moodiainfo.Au)
/// }
/// ```
pub fn sniff(data : BytesView) -> Container {
  if has_bytes(data, at=0, b"RIFF") ||
    has_bytes(data, at=0, b"RF64") ||
    has_bytes(data, at=0, b"RIFX") {
    return Riff(ascii(data, at=8, len=4))
  }
  if has_bytes(data, at=4, b"ftyp") {
    // 不足 16 字节的截断 ftyp 读不出品牌：不兜底成 QuickTime，留未知
    if data.length() < 16 {
      return Unknown
    }
    return Isobmff(ftyp_brands(data))
  }
  if bare_isobmff_types.contains(ascii(data, at=4, len=4)) {
    return Isobmff([])
  }
  if has_bytes(data, at=0, b"\x1A\x45\xDF\xA3") {
    return Matroska(ebml_doctype(data))
  }
  if has_bytes(data, at=0, b"OggS") {
    return Ogg
  }
  if has_bytes(data, at=0, b"fLaC") {
    return Flac
  }
  if has_bytes(data, at=0, b"ID3") {
    return MpegAudio
  }
  let second = byte_at(data, at=1)
  if byte_at(data, at=0) == 0xFF && (second & 0xE0) == 0xE0 {
    // 同步字后面 layer 位是 00 的是 AAC 的 ADTS 流，其余是 MPEG 音频帧
    if (second & 0x06) == 0 {
      return Adts
    }
    return MpegAudio
  }
  if has_bytes(data, at=0, b"\x00\x00\x01\xBA") {
    return MpegPs
  }
  if sync_bytes(data, at=0, step=188) {
    return MpegTs(false)
  }
  if sync_bytes(data, at=4, step=192) {
    return MpegTs(true)
  }
  if has_bytes(
      data,
      at=0,
      b"\x06\x0E\x2B\x34\x02\x05\x01\x01\x0D\x01\x02\x01\x01",
    ) {
    return Mxf
  }
  if has_bytes(
      data,
      at=0,
      b"\x30\x26\xB2\x75\x8E\x66\xCF\x11\xA6\xD9\x00\xAA\x00\x62\xCE\x6C",
    ) {
    return Asf
  }
  if has_bytes(data, at=0, b"FORM") &&
    (has_bytes(data, at=8, b"AIFF") || has_bytes(data, at=8, b"AIFC")) {
    return Aiff
  }
  if has_bytes(data, at=0, b"caff") {
    return Caff
  }
  if has_bytes(data, at=0, b".snd") && au_header_ok(data) {
    return Au
  }
  if has_bytes(data, at=0, b".RMF") {
    return RealMedia
  }
  if has_bytes(data, at=0, b"FLV") {
    return Flv
  }
  if has_bytes(data, at=0, b"DKIF") {
    return Ivf
  }
  let magic = ascii(data, at=0, len=4)
  if magic == "SDPX" || magic == "SDPC" || magic == "XPDS" || magic == "CPDS" {
    return Dpx
  }
  Unknown
}

///|
/// `data` 从 `at` 起是否以 `pattern` 开头。数据不够时返回 false。
fn has_bytes(data : BytesView, at~ : Int32, pattern : BytesView) -> Bool {
  let end = at + pattern.length()
  data.length() >= end && data.exact_view(start=at, end~).has_prefix(pattern)
}

///|
/// 读 `data` 的第 `at` 个字节。越界时返回 -1。
fn byte_at(data : BytesView, at~ : Int32) -> Int32 {
  match data.get(at) {
    Some(byte) => byte.to_int()
    None => -1
  }
}

///|
/// 取 `data` 从 `at` 起的 `len` 个字节，当作 ASCII 文本返回。
/// 不可打印的字节和越界的部分都换成 "?"。
fn ascii(data : BytesView, at~ : Int32, len~ : Int32) -> String {
  let mut out = ""
  for i = at; i < at + len; i = i + 1 {
    match data.get(i) {
      Some(byte) =>
        if byte.to_int() >= 0x20 && byte.to_int() <= 0x7E {
          out = out + byte.to_char().to_string()
        } else {
          out = out + "?"
        }
      None => out = out + "?"
    }
  }
  out
}

///|
/// 读大端的 32 位无符号整数。只在前 4 个字节都存在时调用。
fn u32_be(data : BytesView, at~ : Int32) -> Int32 {
  (byte_at(data, at~) << 24) |
  (byte_at(data, at=at + 1) << 16) |
  (byte_at(data, at=at + 2) << 8) |
  byte_at(data, at=at + 3)
}

///|
// AU 固定头在魔数后有五个大端字段。只检查已知编码和正的 31 位参数。
// 数据偏移可以超出探测窗口，数据长度也可以未知（0xFFFFFFFF）。
fn au_header_ok(data : BytesView) -> Bool {
  if data.length() < 24 {
    return false
  }
  let encoding = u32_be(data, at=12)
  u32_be(data, at=4) >= 24 &&
  ((encoding >= 1 && encoding <= 7) || (encoding >= 23 && encoding <= 27)) &&
  u32_be(data, at=16) > 0 &&
  u32_be(data, at=20) > 0
}

///|
/// 读 `ftyp` 盒里的品牌：第一个是主品牌，后面是兼容品牌。
///
/// 盒的长度按文件里写的算，但最多读到 `data` 的末尾。
/// 长度不合理（小于 16 字节）时也读到 `data` 的末尾。
fn ftyp_brands(data : BytesView) -> Array[String] {
  if data.length() < 16 {
    return []
  }
  let declared = u32_be(data, at=0)
  let end = if declared < 16 || declared > data.length() {
    data.length()
  } else {
    declared
  }
  let brands = [ascii(data, at=8, len=4)]
  for at = 16; at + 4 <= end; at = at + 4 {
    brands.push(ascii(data, at~, len=4))
  }
  brands
}

///|
/// 0x47 是否每隔 `step` 字节出现一次：从 `at` 开始，最多看三处。
/// 数据不足三处时，至少两处对得上才算。
fn sync_bytes(data : BytesView, at~ : Int32, step~ : Int32) -> Bool {
  let mut found = 0
  for i = at; i < data.length() && found < 3; i = i + step {
    if byte_at(data, at=i) != 0x47 {
      return false
    }
    found = found + 1
  }
  found >= 2
}

///|
/// 读 EBML 头里的 DocType，正常是 "matroska" 或 "webm"。读不到时返回空字符串。
///
/// 魔数后面是 EBML 头元素的长度，再后面是一串小元素。
/// 这里逐个读「ID + 长度」，直到遇到 DocType（ID 是 0x4282）。
fn ebml_doctype(data : BytesView) -> String {
  guard ebml_vint(data, at=4, keep_marker=false) is Some((_, size_width)) else {
    return ""
  }
  let mut at = 4 + size_width
  for _ in 0..<16 {
    guard ebml_vint(data, at~, keep_marker=true) is Some((id, id_width)) else {
      return ""
    }
    guard ebml_vint(data, at=at + id_width, keep_marker=false)
      is Some((size, size_width)) else {
      return ""
    }
    if id == 0x4282 {
      return ascii(data, at=at + id_width + size_width, len=size)
    }
    at = at + id_width + size_width + size
  }
  ""
}

///|
/// 读一个 EBML 变长整数，返回 (数值, 占用的字节数)。数据不够时返回 None。
///
/// ID 要保留开头的标记位，长度要去掉标记位。
fn ebml_vint(
  data : BytesView,
  at~ : Int32,
  keep_marker~ : Bool,
) -> (Int32, Int32)? {
  let first = byte_at(data, at~)
  if first < 0 {
    return None
  }
  let mut width = 1
  let mut mask = 0x80
  while width <= 8 && (first & mask) == 0 {
    width = width + 1
    mask = mask >> 1
  }
  if width > 8 || at + width > data.length() {
    return None
  }
  let mut value = if keep_marker { first } else { first & (mask - 1) }
  for i = at + 1; i < at + width; i = i + 1 {
    value = (value << 8) | byte_at(data, at=i)
  }
  Some((value, width))
}

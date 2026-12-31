// id3.mbt — ID3v2.3 / v2.4 文本帧与 ID3v1 尾标的解析（同步纯函数，不读文件）。
//
// 输入是 probe 层按需读来的字节（标签头 10 字节、每个帧头 10 字节、文本帧有界的体），输出是 Id3Layout
// （音频起点 + 标签数组）。只解析常用文本帧：T***（含 TXXX）、COMM / USLT；封面（APIC）、附件、
// 压缩 / 加密 / 分组帧、未知帧只按声明尺寸跳过、不读体、不加载外链。键保留帧 ID 原文（如 TIT2、TPE1），
// 顺序按文件；v2.4 多值拆成同键多条；TXXX 的键写成 `TXXX:<描述>`。任何文本只当文本：控制字符 / 双向符
// 换 "?"、去尾空白、截到 id3_text_cap 字符，不往终端送控制符。
// 反同步：v2.3 全局标志由遍历层把整个标签体解回后再交给 id3_parse_frames_buffer；v2.4 帧级标志由遍历层
// 对该帧体解回。v2.4 数据长度指示（帧级标志 bit0）的 4 字节在解析文本前跳过。标签头 10 字节、扩展头、
// footer 10 字节都不当帧解析。UTF-16 的端序由帧里第一个 BOM 决定，描述和后面的值共用。所有偏移 / 长度
// 先核范围再切，不抛错、不 panic。

///|
/// 单个标签最多解析的帧数（含跳过的）：超出部分不读。
let id3_max_frames : Int32 = 1024

///|
/// 单个文本帧读量上限：超出部分不读。
let id3_frame_body_cap : Int32 = 16384

///|
/// 全局反同步标签整体读入的上限：超出部分的帧不解析。
let id3_tag_body_cap : Int32 = 262144

///|
/// 单个文件最多收集的标签数（v2 帧 + v1 字段）。
let id3_max_tags : Int32 = 256

///|
/// 单个标签值的字符数上限。
let id3_text_cap : Int32 = 4096

///|
/// TXXX 描述（进键）的字符数上限。
let id3_key_cap : Int32 = 64

///|
/// 一个文本帧最多拆出的值数。
let id3_max_values : Int32 = 16

///|
/// ID3v2 遍历收集的事实（私有结构，不进报告接口）。
priv struct Id3Layout {
  /// 音频起点：没有 v2 标签是 0；有标签按尺寸跳过后的位置；标签头坏 / 尺寸超出文件是 -1。
  mut audio_start : Int64
  /// 标签，按文件顺序（v2 帧在前，v1 字段在后）。
  tags : Array[Tag]
}

///|
fn id3_layout_default() -> Id3Layout {
  { audio_start: 0L, tags: [], }
}

///|
/// 10 字节 ID3v2 头：返回 (主版本, flags, 标签体尺寸)。不是 "ID3"、主版本不在 2..4、
/// syncsafe 尺寸里有字节 > 0x7F 都返回 None。
fn id3_parse_header(head : Bytes) -> (Int32, Int32, Int64)? {
  if head.length() < 10 || !wav_bytes_eq(head, at=0, pattern=b"ID3") {
    return None
  }
  let major = iso_byte(head, 3)
  if major < 2 || major > 4 {
    return None
  }
  let size = match id3_syncsafe(head, at=6) {
    Some(v) => v
    None => return None
  }
  Some((major, iso_byte(head, 5), size))
}

///|
/// syncsafe 32 位：每个字节 ≤ 0x7F，否则 None。
fn id3_syncsafe(data : Bytes, at~ : Int32) -> Int64? {
  if at < 0 || at + 4 > data.length() {
    return None
  }
  let mut v = 0L
  for i in 0..<4 {
    let b = iso_byte(data, at + i)
    if b > 0x7F {
      return None
    }
    v = v * 128L + b.to_int64()
  }
  Some(v)
}

///|
/// 解反同步：`FF 00` → `FF`。
fn id3_de_unsync(data : Bytes) -> Bytes {
  let out : Array[Byte] = []
  let mut i = 0
  while i < data.length() {
    let b = data[i]
    out.push(b)
    if b == b'\xFF' && i + 1 < data.length() && data[i + 1] == b'\x00' {
      i = i + 2
    } else {
      i = i + 1
    }
  }
  Bytes::from_array(out)
}

///|
/// 帧头 10 字节：返回 (ID, 体尺寸, 第二个 flags 字节)。ID 必须是 4 个 A-Z / 0-9，尺寸 v2.3 普通大端、
/// v2.4 syncsafe；不合法返回 None。
fn id3_parse_frame_header(
  hdr : Bytes,
  major~ : Int32,
) -> (Bytes, Int64, Int32)? {
  if hdr.length() < 10 {
    return None
  }
  for i in 0..<4 {
    let c = iso_byte(hdr, i)
    let ok = (c >= 0x41 && c <= 0x5A) || (c >= 0x30 && c <= 0x39)
    if !ok {
      return None
    }
  }
  let size = if major == 3 {
    iso_uint(hdr, 4, 4)
  } else {
    id3_syncsafe(hdr, at=4).unwrap_or(-1L)
  }
  if size < 0L {
    return None
  }
  Some((hdr[:4].to_owned(), size, iso_byte(hdr, 9)))
}

///|
/// 要整帧跳过、不读体：压缩、加密、分组（v2.3 与 v2.4 的位不同）。
fn id3_frame_skip(flags2 : Int32, major~ : Int32) -> Bool {
  if major == 3 {
    (flags2 & 0x80) != 0 || (flags2 & 0x40) != 0
  } else {
    (flags2 & 0x08) != 0 || (flags2 & 0x04) != 0 || (flags2 & 0x40) != 0
  }
}

///|
/// 帧体是否带反同步（只有 v2.4 有帧级标志）。
fn id3_frame_unsynced(flags2 : Int32, major~ : Int32) -> Bool {
  major == 4 && (flags2 & 0x02) != 0
}

///|
/// 帧体首是否带 4 字节数据长度指示（v2.4 帧级标志 bit0）：解析文本前要跳过它。
fn id3_frame_has_dli(flags2 : Int32, major~ : Int32) -> Bool {
  major == 4 && (flags2 & 0x01) != 0
}

///|
/// 去掉 v2.4 数据长度指示的 4 字节；体不足 4 字节返回空。
fn id3_strip_dli(body : Bytes) -> Bytes {
  if body.length() < 4 {
    b""
  } else {
    body[4:].to_owned()
  }
}

///|
/// 文本帧：T 开头的 4 字节 ID（含 TXXX）；COMM / USLT 另算。
fn id3_is_text(id : Bytes) -> Bool {
  id.length() == 4 && id[0] == b'T'
}

///|
fn id3_is_comment(id : Bytes) -> Bool {
  wav_bytes_eq(id, at=0, pattern=b"COMM") ||
  wav_bytes_eq(id, at=0, pattern=b"USLT")
}

///|
/// 收一条标签：空值不收，总数超上限不收。
fn id3_push_tag(tags : Array[Tag], key~ : String, value~ : String) -> Unit {
  if value != "" && tags.length() < id3_max_tags {
    tags.push({ key, value, })
  }
}

///|
/// 终端安全：控制字符 / DEL / C01 / 双向控制符换 "?"（与 WAV 文本同口径，保留 TAB / LF / CR），
/// 截到 `max` 个字符，去尾空白。
fn id3_clean(s : String, max~ : Int32 = id3_text_cap) -> String {
  let out = StringBuilder()
  let mut count = 0
  for c in s {
    if count < max {
      let cp = c.to_int()
      let keep = cp == 9 ||
        cp == 10 ||
        cp == 13 ||
        (
          cp >= 0x20 &&
          cp != 0x7F &&
          !(cp >= 0x80 && cp <= 0x9F) &&
          cp != 0x061C &&
          !(cp >= 0x200E && cp <= 0x200F) &&
          !(cp >= 0x2028 && cp <= 0x202E) &&
          !(cp >= 0x2066 && cp <= 0x2069)
        )
      if keep {
        out.write_char(c)
      } else {
        out <+ "?"
      }
      count = count + 1
    }
  }
  out.to_string().trim_end().to_owned()
}

///|
/// 字符集步长：UTF-16 为 2，其余 1。
fn id3_step(enc~ : Int32) -> Int32 {
  if enc == 1 || enc == 2 {
    2
  } else {
    1
  }
}

///|
/// 一段文本的起点和端序：字符集 1 带 BOM（FF FE 小端 / FE FF 大端，起点跳过 BOM；没 BOM 按小端），
/// 字符集 2 大端无 BOM，其余按单字节。
fn id3_text_start(body : Bytes, at~ : Int32, enc~ : Int32) -> (Int32, Bool) {
  if enc == 1 &&
    at + 1 < body.length() &&
    body[at] == b'\xFF' &&
    body[at + 1] == b'\xFE' {
    (at + 2, false)
  } else if enc == 1 &&
    at + 1 < body.length() &&
    body[at] == b'\xFE' &&
    body[at + 1] == b'\xFF' {
    (at + 2, true)
  } else {
    (at, enc == 2)
  }
}

///|
/// 终止符之后的位置（按字符集步长对齐，从 `at` 起找 0 / 0000）；没找到返回 `stop`。
fn id3_after_term(
  body : Bytes,
  at~ : Int32,
  enc~ : Int32,
  stop~ : Int32,
) -> Int32 {
  let step = id3_step(enc~)
  let mut i = at
  while i + step <= stop && i + step <= body.length() {
    let zero = if step == 2 {
      body[i] == b'\x00' && body[i + 1] == b'\x00'
    } else {
      body[i] == b'\x00'
    }
    if zero {
      return i + step
    }
    i = i + step
  }
  stop
}

///|
/// 码点转字符：非法码点换 U+FFFD。
fn id3_char(cp : Int32) -> Char {
  match cp.to_char() {
    Some(c) => c
    None => '\u{FFFD}'
  }
}

///|
/// ISO-8859-1 一段：到 0x00 或 `stop` 为止。
fn id3_latin1(data : Bytes, at~ : Int32, stop~ : Int32) -> String {
  let out = StringBuilder()
  let mut i = at
  let mut count = 0
  while i < stop && i < data.length() && count < id3_text_cap {
    let b = data[i]
    if b == b'\x00' {
      break
    }
    let cp = b.to_int()
    let keep = cp == 9 ||
      cp == 10 ||
      cp == 13 ||
      (cp >= 0x20 && cp != 0x7F && !(cp >= 0x80 && cp <= 0x9F))
    if keep {
      out.write_char(id3_char(cp))
    } else {
      out <+ "?"
    }
    i = i + 1
    count = count + 1
  }
  out.to_string().trim_end().to_owned()
}

///|
/// UTF-16 一段：到 0000 终止符或 `stop` 为止；代理对合成码点，孤代理换 U+FFFD；控制符换 "?"。
fn id3_utf16(data : Bytes, at~ : Int32, stop~ : Int32, be~ : Bool) -> String {
  let out = StringBuilder()
  let mut i = at
  let mut count = 0
  while i + 1 < stop && i + 1 < data.length() && count < id3_text_cap {
    let hi = if be { data[i] } else { data[i + 1] }
    let lo = if be { data[i + 1] } else { data[i] }
    let u = hi.to_int() * 256 + lo.to_int()
    if u == 0 {
      break
    }
    let mut cp = u
    if u >= 0xD800 && u <= 0xDBFF && i + 3 < stop && i + 3 < data.length() {
      let hi2 = if be { data[i + 2] } else { data[i + 3] }
      let lo2 = if be { data[i + 3] } else { data[i + 2] }
      let low = hi2.to_int() * 256 + lo2.to_int()
      if low >= 0xDC00 && low <= 0xDFFF {
        cp = 0x10000 + ((u - 0xD800) << 10) + (low - 0xDC00)
        i = i + 2
      }
    }
    if cp >= 0xD800 && cp <= 0xDFFF {
      cp = 0xFFFD
    }
    let keep = cp == 9 ||
      cp == 10 ||
      cp == 13 ||
      (cp >= 0x20 && cp != 0x7F && !(cp >= 0x80 && cp <= 0x9F))
    if keep {
      out.write_char(id3_char(cp))
    } else {
      out <+ "?"
    }
    i = i + 2
    count = count + 1
  }
  out.to_string().trim_end().to_owned()
}

///|
/// 一段文本（UTF-8 字符集按有损解码后取到终止符为止）
fn id3_text_segment(
  body : Bytes,
  at~ : Int32,
  stop~ : Int32,
  enc~ : Int32,
  be~ : Bool,
) -> String {
  if enc == 0 {
    id3_latin1(body, at~, stop~)
  } else if enc == 1 || enc == 2 {
    id3_utf16(body, at~, stop~, be~)
  } else {
    let decoded = @utf8.decode_lossy(body[at:stop], ignore_bom=true)
    let mut first = ""
    for part in decoded.split("\u{0}") {
      first = part.to_owned()
      break
    }
    id3_clean(first)
  }
}

///|
/// 文本帧体里的值列表（从 `at` 起）：v2.4（`multi`）按终止符拆多值，否则只取第一段；最多 id3_max_values 个。
fn id3_values(
  body : Bytes,
  at~ : Int32,
  enc~ : Int32,
  multi~ : Bool,
  be~ : Bool,
) -> Array[String] {
  let out : Array[String] = []
  let stop = body.length()
  let step = id3_step(enc~)
  let mut pos = at
  let mut more = true
  while more && pos < stop && out.length() < id3_max_values {
    let s = id3_text_segment(body, at=pos, stop~, enc~, be~)
    if s != "" {
      out.push(s)
    }
    // 推进：先找本段的终止符（文本段可能因截断上限先停），以终止符为准
    let after = id3_after_term(body, at=pos, enc~, stop~)
    more = multi && after < stop && after > pos
    pos = if after > pos { after } else { stop }
    if step == 2 && pos < stop && pos + 1 >= stop {
      more = false
    }
  }
  out
}

///|
/// 解析一个文本帧体（已解反同步）：T*** 直接取值；TXXX 先取描述再取值（键 `TXXX:<描述>`）；
/// COMM / USLT 跳过 3 字节语言码和描述后取值（键 = 帧 ID）。字符集字节 > 3 不认。
fn id3_parse_frame(
  id : Bytes,
  body : Bytes,
  major~ : Int32,
  tags : Array[Tag],
) -> Unit {
  if body.length() < 2 {
    return
  }
  let enc = body[0].to_int()
  if enc > 3 {
    return
  }
  let multi = major == 4
  let text_at = if id3_is_comment(id) { 4 } else { 1 }
  if body.length() <= text_at {
    return
  }
  let (start, be) = id3_text_start(body, at=text_at, enc~)
  if wav_bytes_eq(id, at=0, pattern=b"TXXX") || id3_is_comment(id) {
    // 描述段：到终止符为止，端序由帧首 BOM 决定
    let after = id3_after_term(body, at=start, enc~, stop=body.length())
    let desc = id3_text_segment(body, at=start, stop=after, enc~, be~)
    let key = if wav_bytes_eq(id, at=0, pattern=b"TXXX") {
      "TXXX:" + id3_clean(desc, max=id3_key_cap)
    } else {
      id3_ascii4(id)
    }
    for v in id3_values(body, at=after, enc~, multi~, be~) {
      id3_push_tag(tags, key~, value=v)
    }
    return
  }
  if id3_is_text(id) {
    for v in id3_values(body, at=start, enc~, multi~, be~) {
      id3_push_tag(tags, key=id3_ascii4(id), value=v)
    }
  }
}

///|
fn id3_ascii4(id : Bytes) -> String {
  let out = StringBuilder()
  for i in 0..<id.length() {
    out.write_char(id3_char(id[i].to_int()))
  }
  out.to_string()
}

///|
/// 在已解反同步的整段标签体里顺序解析帧（全局反同步的标签用）：帧头尺寸不可信就停。
fn id3_parse_frames_buffer(
  buf : Bytes,
  major~ : Int32,
  tags : Array[Tag],
) -> Unit {
  let mut pos = 0
  let mut frames = 0
  while pos + 10 <= buf.length() && frames < id3_max_frames {
    let hdr = buf[pos:pos + 10].to_owned()
    guard id3_parse_frame_header(hdr, major~) is Some((id, sz, f2)) else {
      return
    }
    if sz < 0L || sz > (buf.length() - pos - 10).to_int64() {
      return
    }
    frames = frames + 1
    if !id3_frame_skip(f2, major~) && (id3_is_text(id) || id3_is_comment(id)) {
      let end = pos + 10 + sz.to_int()
      let mut body = buf[pos + 10:end].to_owned()
      if id3_frame_unsynced(f2, major~) {
        body = id3_de_unsync(body)
      }
      if id3_frame_has_dli(f2, major~) {
        body = id3_strip_dli(body)
      }
      id3_parse_frame(id, body, major~, tags)
    }
    pos = pos + 10 + sz.to_int()
  }
}

///|
/// ID3v1 尾标 128 字节："TAG" + 标题 / 艺术家 / 专辑各 30 + 年份 4 + 注释 28/30 + [0 + 曲目号] + 流派 1。
/// 键写成 `ID3v1.<字段>`；空字段不收；曲目号只在 v1.1 布局（第 125 字节为 0）时收；流派 255 不收。
/// 返回是否确有尾标（调用方用来算音频区间）。
fn id3_parse_v1(data : Bytes, tags : Array[Tag]) -> Bool {
  if data.length() < 128 || !wav_bytes_eq(data, at=0, pattern=b"TAG") {
    return false
  }
  let title = id3_latin1(data, at=3, stop=33)
  let artist = id3_latin1(data, at=33, stop=63)
  let album = id3_latin1(data, at=63, stop=93)
  let year = id3_latin1(data, at=93, stop=97)
  let comment_stop = if data[125] == b'\x00' { 125 } else { 127 }
  let comment = id3_latin1(data, at=97, stop=comment_stop)
  id3_push_tag(tags, key="ID3v1.TITLE", value=title)
  id3_push_tag(tags, key="ID3v1.ARTIST", value=artist)
  id3_push_tag(tags, key="ID3v1.ALBUM", value=album)
  id3_push_tag(tags, key="ID3v1.YEAR", value=year)
  id3_push_tag(tags, key="ID3v1.COMMENT", value=comment)
  if data[125] == b'\x00' && data[126] != b'\x00' {
    id3_push_tag(tags, key="ID3v1.TRACK", value=data[126].to_int().to_string())
  }
  let genre = data[127].to_int()
  if genre != 255 {
    id3_push_tag(tags, key="ID3v1.GENRE", value=genre.to_string())
  }
  true
}

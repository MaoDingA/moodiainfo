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
/// # Example
///
/// Y4M（YUV4MPEG2）：头行按 mjpegtools yuv4mpeg(5) 的文法核（W / H 必填），头行后是 FRAME 行或文件末；
/// 只是同前缀的文本不认。
/// ```mbt check
/// test {
///   let y4m = @moodiainfo.sniff(
///     b"YUV4MPEG2 W176 H144 F25:1 Ip A1:1 C420jpeg\nFRAME\n",
///   )
///   assert_eq(y4m, @moodiainfo.Y4m)
///   assert_eq(y4m.label(), "Y4M")
///   assert_eq(y4m.to_json().stringify(), "{\"kind\":\"y4m\",\"label\":\"Y4M\"}")
///   assert_eq(
///     @moodiainfo.sniff(b"YUV4MPEG2 is a stream format\nFRAME\n"),
///     @moodiainfo.Unknown,
///   )
/// }
/// ```
pub fn sniff(data : BytesView) -> Container {
  if has_bytes(data, at=0, b"RIFF") ||
    has_bytes(data, at=0, b"RF64") ||
    has_bytes(data, at=0, b"RIFX") {
    return Riff(ascii(data, at=8, len=4))
  }
  if has_bytes(data, at=4, b"ftyp") {
    // iso_brand_joint1：品牌读不出（头不全 / 非法声明 / 体不足）→ 不兜底成 QuickTime，留未知
    match ftyp_brands(data) {
      Some(brands) => return Isobmff(brands)
      None => return Unknown
    }
  }
  if bare_isobmff_types.contains(ascii(data, at=4, len=4)) {
    return Isobmff([])
  }
  if has_bytes(data, at=0, b"\x1A\x45\xDF\xA3") {
    return Matroska(ebml_doctype(data))
  }
  // JPEG 2000：JP2 的 12 字节签名盒，或原始码流的 SOC + SIZ
  if has_bytes(data, at=0, b"\x00\x00\x00\x0C") &&
    has_bytes(data, at=4, b"\x6A\x50\x20\x20\x0D\x0A\x87\x0A") {
    return Jpeg2000
  }
  if has_bytes(data, at=0, b"\xFF\x4F\xFF\x51") {
    return Jpeg2000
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
  // au_recognition1：Sun/NeXT AU——只看头 24 字节做结构校验（不按 header_size 声明分配、不把头窗当文件长）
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
  // GXF：SMPTE ST 360 包头——流必须以 map 包开头（§5.1），16 字节包头 + map 包 preamble 全核（gxf_header_ok）
  if gxf_header_ok(data) {
    return Gxf
  }
  // Y4M：YUV4MPEG2 头行按 mjpegtools yuv4mpeg(5) 的文法核（W/H 必填、字段不含空白、头行后是 FRAME 行或文件末）；
  // 同一次扫描产出流头事实表（y4m_header_parse），识别只看它是否为 Some
  if y4m_header_parse(data) is Some(_) {
    return Y4m
  }
  let magic = ascii(data, at=0, len=4)
  if magic == "SDPX" || magic == "SDPC" || magic == "XPDS" || magic == "CPDS" {
    return Dpx
  }
  // AC-3 / E-AC-3 裸流：同步字 0x0B77 + 帧头结构合法（见 ac3.mbt）
  match ac3_sniff(data) {
    Some(c) => return c
    None => ()
  }
  // 以下四种（container_recognition1）放最低优先级：WTV 的 GUID 首字节 B7、LXF 的 "LEITCH"、DTS 的 7F FF 80 01 都不与上面任何
  // 魔数撞；TrueHD access unit 首字节是 length 高 4 位（通常 00），与 MPEG-PS 的 00 00 01 BA / TS 的 47 / RIFF 等都不撞——
  // 上面所有判定都过了才到这里，相邻格式已先被各自的魔数接走
  if wtv_header_ok(data) {
    return Wtv
  }
  if lxf_header_ok(data) {
    return Lxf
  }
  if dts_header_ok(data) {
    return Dts
  }
  if truehd_header_ok(data) {
    return Truehd
  }
  // mpeg_es_recognition1：MPEG-1/2 Video 与 MPEG-4 Visual 裸流放最低优先级（PS / TS 已在前面返回）。
  // 先 MPEG-4 再 MPEG-1/2：两者起始码空间不重叠（MPEG-1/2 以 B3 起；MPEG-4 以 B0 / B5 / 0x0x / 0x2x 起），顺序不影响结果。
  if mpeg4_visual_header_ok(data) {
    return Mpeg4Visual
  }
  if mpeg12_video_header_ok(data) {
    return Mpeg12Video
  }
  // disc_recognition1：BDMV 入口文件 / DVD-Video IFO 单文件识别——放最低优先级。
  // BDMV 头是 4 字节 ASCII（INDX/MOBJ/MPLS/HDMV）+ ASCII 版本，与所有魔数不撞；IFO 是 `DVDVIDEO-`。
  if bdmv_entry_ok(data) {
    return Bdmv
  }
  if dvd_ifo_ok(data) {
    return DvdVideo
  }
  // 独立字幕文件（纯文本，与上面的魔数都不撞）：判定与 captions 子包的 parse_captions_auto 一致，
  // 这里按字节实现（根包不能反向依赖子包）
  match text_subtitle_kind(data) {
    Some(c) => return c
    None => ()
  }
  Unknown
}

///|
/// 独立字幕文件的签名：去 UTF-8 BOM（EF BB BF）与前导 ASCII 空白后——`WEBVTT` → WebVtt；
/// `[Script Info]` / `[Events]`（大小写无关）→ Ass；首个含 `-->` 的行在 `-->` 前呈 `数字:数字:数字` 的时间轴形态 → Subrip。
/// 只看前 4 KiB。
fn text_subtitle_kind(data : BytesView) -> Container? {
  let limit = if data.length() < 4096 { data.length() } else { 4096 }
  let mut i = 0
  if has_bytes(data, at=0, b"\xEF\xBB\xBF") {
    i = 3
  }
  // 跳过前导空白（空格 / 制表 / CR / LF）
  while i < limit {
    let b = byte_at(data, at=i)
    if b == 0x20 || b == 0x09 || b == 0x0A || b == 0x0D {
      i += 1
    } else {
      break
    }
  }
  let startswith = fn(pattern : BytesView) -> Bool {
    has_bytes(data, pattern, at=i)
  }
  let startswith_ci = fn(pattern : BytesView) -> Bool {
    let mut k = 0
    let mut ok = true
    while k < pattern.length() {
      let want = pattern[k].to_int()
      let got = byte_at(data, at=i + k)
      let lower = if got >= 0x41 && got <= 0x5A { got + 0x20 } else { got }
      if lower != want {
        ok = false
        break
      }
      k += 1
    }
    ok
  }
  if startswith(b"WEBVTT") {
    return Some(WebVtt)
  }
  if startswith_ci(b"[script info]") || startswith_ci(b"[events]") {
    return Some(Ass)
  }
  // SRT：找首个 `-->`，其所在行在它之前须有 `d:d:d` 形态（至少两个冒号，冒号两侧是数字）
  let mut j = i
  let mut line_start = i
  let mut colons = 0
  let mut digits_ok = true
  while j + 2 < limit {
    let b = byte_at(data, at=j)
    if b == 0x0A {
      line_start = j + 1
      colons = 0
      digits_ok = true
      j += 1
      continue
    }
    if b == 0x2D &&
      byte_at(data, at=j + 1) == 0x2D &&
      byte_at(data, at=j + 2) == 0x3E {
      // `-->`：看本行到此是否有 ≥ 2 个冒号且其间只有数字 / 冒号 / 逗号 / 句点 / 空白
      let mut digits = 0
      let mut m = line_start
      while m < j {
        let c = byte_at(data, at=m)
        if c >= 0x30 && c <= 0x39 {
          digits += 1
        } else if c != 0x3A && c != 0x2C && c != 0x2E && c != 0x20 {
          digits_ok = false
          break
        }
        m += 1
      }
      if colons >= 2 && digits_ok && digits >= 6 {
        return Some(Subrip)
      }
      return None
    }
    if b == 0x3A {
      colons += 1
    }
    j += 1
  }
  None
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
/// GXF（SMPTE ST 360:2009，pub.smpte.org 公开正文）首包是否有据：流必须以 map 包开头（§5.1）。
/// 包头（§5.1 / §6 Table 2）：leader 00 00 00 00 01、类型 BC（§5.1 流以 map 包开头）、32 位大端包长（含 16 字节头）、
/// 4 字节保留 00、尾 E1 E2；包长为 4 的倍数（§5.1）。map 载荷（§7.1.2）= preamble 2（§7.1.2.1 Table 3：字节 0 高 3 位为 1、
/// 低 5 位是流格式版本——本标准只描述版本 0，其它版本照认；字节 1 = 0xFF）+ 材料数据段（16 位大端长度、不含自身，§7.1.2.2）
/// + 轨描述段（同，§7.1.3）→ 必要内容 16 + 2 + 2 + 2 = 22，对齐后声明最少 24；20 字节即便两段都空也容不下两个必填长度。
/// 「The size of all payload components shall be less than or equal to the map packet payload length」→ 两段都按声明边界核：
/// 轨段长度字段须在包内（22 + 材料段长 ≤ 包长），两段合计须在包内（22 + 材料段长 + 轨段长 ≤ 包长）——越段在先，后面摆什么头都不认。
/// 可见范围分开判：两个必填长度未齐（< 22 字节）不认——18 字节只见 preamble 不算证据（读窗短与文件截断在这里分不开，不猜）；
/// 材料段把轨段长度推出可见范围 → 两长度未齐，不认（不是判坏）；两长度齐、分量在包内、只是包尾（轨数据 / 填充 / 下一包）
/// 超出读窗 → 不是已证坏文件，照认（包长极大但为 4 的倍数同理）。
/// 下一包的 leader + 类型（6 字节）都落在读窗内才核：类型须是 Table 2 的值——BC / BF / FB / FC / FD 认；保留 FA / FE / FF
///「Receivers shall ignore packets with these packet types」→ 照认；未定义类型不认；不足 6 字节不核，7..15 字节行为同 6（只核 leader + 类型）；
/// 完整 16 字节包头可见时再核包长（含头、≥ 16 且为 4 的倍数）、保留 00、尾 E1 E2——损坏的包头不是完整有效的包。
/// 不解析材料段 / 轨描述段内容 / UMF / 媒体包，不出轨。sniff 只认前缀：完整流必须含 UMF（§5.1），map + EOS 不是完整流——
/// 文件长可知时的判定（尾包截断 / 读窗与文件长）属 probe 接线，本函数不越权。
fn gxf_header_ok(data : BytesView) -> Bool {
  let n = data.length()
  // 两个必填 16 位长度未齐（头 16 + preamble 2 + 2 + 2 = 22）→ 不认
  if n < 22 {
    return false
  }
  if !has_bytes(data, at=0, b"\x00\x00\x00\x00\x01") {
    return false
  }
  if byte_at(data, at=5) != 0xBC {
    return false
  }
  let len = u32_be(data, at=6).to_int64() & 0xFFFFFFFFL
  if len < 22L || len % 4L != 0L {
    return false
  }
  if !has_bytes(data, at=10, b"\x00\x00\x00\x00") {
    return false
  }
  if !has_bytes(data, at=14, b"\xE1\xE2") {
    return false
  }
  if (byte_at(data, at=16) & 0xE0) != 0xE0 {
    return false
  }
  if byte_at(data, at=17) != 0xFF {
    return false
  }
  // 材料数据段长度（§7.1.2.2）：16 位大端、不含自身 → 段占 2 + m；轨段长度字段在 20 + m
  let m = (byte_at(data, at=18).to_int64() << 8) |
    byte_at(data, at=19).to_int64()
  // 轨段长度字段须在声明包内（分量不得越过包长）
  if 22L + m > len {
    return false
  }
  let t_at = 20L + m
  // 材料段把轨段长度推出可见范围 → 两长度未齐，不认
  if t_at + 2L > n.to_int64() {
    return false
  }
  let ti = t_at.to_int()
  let t = (byte_at(data, at=ti).to_int64() << 8) |
    byte_at(data, at=ti + 1).to_int64()
  // 轨描述段（§7.1.3）：段占 2 + t，两段合计须在声明包内
  if 22L + m + t > len {
    return false
  }
  // 下一包：leader + 类型 6 字节都在读窗内才核；保留类型按 §6 忽略
  if len + 6L <= n.to_int64() {
    let at = len.to_int()
    if !has_bytes(data, at~, b"\x00\x00\x00\x00\x01") {
      return false
    }
    match byte_at(data, at=at + 5) {
      0xBC | 0xBF | 0xFB | 0xFC | 0xFD | 0xFA | 0xFE | 0xFF => ()
      _ => return false
    }
    // 完整 16 字节包头可见（裁定口径）：再核包长（含头、≥ 16 且为 4 的倍数）、保留 00、尾 E1 E2——
    // 损坏的包头不是完整有效的包；7..15 字节可见时只核 leader + 类型，行为同 6
    if len + 16L <= n.to_int64() {
      let nl = u32_be(data, at=at + 6).to_int64() & 0xFFFFFFFFL
      if nl < 16L || nl % 4L != 0L {
        return false
      }
      if !has_bytes(data, at=at + 10, b"\x00\x00\x00\x00") {
        return false
      }
      if !has_bytes(data, at=at + 14, b"\xE1\xE2") {
        return false
      }
    }
    true
  } else {
    true
  }
}

///|
/// Y4M 流头事实表的内部标签码（私有；表是 Array，不新增公开类型；供 probe 接线时在本包内按标签取值）。
/// 完整性位 '!'：1 同标签重复（X 扩展可多项，不计）、2 比值不可用（不是 数字:数字 / 分母 0）、4 数值封顶（识别同口径的溢出）、
/// 8 未知 I 模式、16 未知 C 值。
let y4m_f_bad : Int32 = 0x21

///|
let y4m_f_w : Int32 = 0x57 // W：宽（像素）

///|
let y4m_f_h : Int32 = 0x48 // H：高（像素）

///|
let y4m_f_fn : Int32 = 0x46 // F：帧率分子（精确有理数，不约分）

///|
let y4m_f_fd : Int32 = 0x66 // f：帧率分母

///|
let y4m_f_an : Int32 = 0x41 // A：采样宽高比分子

///|
let y4m_f_ad : Int32 = 0x61 // a：采样宽高比分母

///|
let y4m_f_i : Int32 = 0x49 // I：0 Ip 逐行 / 1 It 顶场先 / 2 Ib 底场先 / 3 Im 混合 / -1 未知（值 = tag 后单字符，大小写敏感）

///|
let y4m_f_c : Int32 = 0x43 // C：0 420jpeg / 1 420mpeg2 / 2 420paldv / 3 411 / 4 422 / 5 444 / 6 mono / -1 未知

///|
let y4m_f_raw : Int32 = 0x72 // r：原值跨度 (start << 16) | len——C / X 字段各一项，按出现顺序（X 不解释）

///|
let y4m_f_len : Int32 = 0x4C // L：流头行长度（含 \n）

///|
let y4m_f_after : Int32 = 0x5A // Z：流头之后——0 文件末（空流）/ 1 完整 FRAME 行（第 6 字节可见且为空格或 \n）/ 2 只见 FRAME 前缀

///|
/// Y4M 流头解析：与识别同一次扫描（原 y4m_header_ok 的规则一字不变），多收集一张事实表。
/// 规则：`YUV4MPEG2` 后紧跟空格或 `\n`；到 `\n` 止最多看 256 字节（含结尾 `\n` 的头行 255 / 256 字节认、257 不认——256 是本库
/// 的识别窗、不是规范限制）；字段 = 单字符标签 + 不含空白的可见 ASCII，字段之间恰一个空格、`\n` 前不能是空格；W / H 必填且是
/// > 0 的十进制；头行之后要么文件末（空流），要么可见部分是 `FRAME` 的前缀、看得到第 6 字节时须为空格或 `\n`。
/// 返回 None = 不识别（同前缀文本 / 截断头行 / 超长头行 / 空字段 / W·H 缺或 0 / 头行后不是 FRAME）。
/// 返回 Some(facts) = 容器识别；字段可用性与识别分开：F / A 不是「数字:数字」或分母 0、I / C 值不认识、同标签重复、数值封顶
/// → 仍识别，只置 '!' 位。表尾固定三项：L 流头长、Z 之后状态、'!' 完整性位。本单不报帧数 / 时长 / 码率，不读像素；
/// yuv4mpeg(5) 没有 C 位深标签，不产位深；X 扩展只留原值跨度。
fn y4m_header_parse(data : BytesView) -> Array[(Int32, Int64)]? {
  let n = data.length()
  if n < 10 || !has_bytes(data, at=0, b"YUV4MPEG2") {
    return None
  }
  let tenth = byte_at(data, at=9)
  if tenth != 0x20 && tenth != 0x0A {
    return None
  }
  let limit = if n < 256 { n } else { 256 }
  let facts : Array[(Int32, Int64)] = []
  let seen : Array[Int32] = []
  let mut bad = 0L
  let mut end = -1
  let mut field_start = if tenth == 0x20 { 10 } else { -1 }
  let mut has_w = false
  let mut has_h = false
  // 从第 10 字节（0 起）扫到头行结束
  for i = 10; i < limit; i = i + 1 {
    let c = byte_at(data, at=i)
    if c == 0x0A {
      end = i
      break
    }
    if c == 0x20 {
      // 字段分隔：前一个必须是字段内容（不能是空格 / 刚开头），下一个起是新字段
      if field_start < 0 || field_start == i {
        return None
      }
      if !y4m_field_ok(data, field_start, i) {
        return None
      }
      bad = bad | y4m_field_fact(data, field_start, i, facts, seen)
      if byte_at(data, at=field_start) == b'W'.to_int() {
        has_w = true
      }
      if byte_at(data, at=field_start) == b'H'.to_int() {
        has_h = true
      }
      field_start = i + 1
      continue
    }
    if c < 0x21 || c > 0x7E {
      return None
    }
  }
  if end < 0 {
    return None
  }
  // 头行最后一个字段到 \n
  if field_start >= 0 {
    if field_start == end {
      return None
    }
    if !y4m_field_ok(data, field_start, end) {
      return None
    }
    bad = bad | y4m_field_fact(data, field_start, end, facts, seen)
    if byte_at(data, at=field_start) == b'W'.to_int() {
      has_w = true
    }
    if byte_at(data, at=field_start) == b'H'.to_int() {
      has_h = true
    }
  }
  if !has_w || !has_h {
    return None
  }
  // 头行之后：文件末（空流）或 FRAME 行
  let rest = n - (end + 1)
  let mut after = 0
  if rest > 0 {
    let magic = b"FRAME"
    let check = if rest < 5 { rest } else { 5 }
    for k in 0..<check {
      if byte_at(data, at=end + 1 + k) != magic[k].to_int() {
        return None
      }
    }
    if rest >= 6 {
      let following = byte_at(data, at=end + 6)
      if following != 0x20 && following != 0x0A {
        return None
      }
      after = 1
    } else {
      after = 2
    }
  }
  facts.push((y4m_f_len, (end + 1).to_int64()))
  facts.push((y4m_f_after, after.to_int64()))
  facts.push((y4m_f_bad, bad))
  Some(facts)
}

///|
/// 一个字段 [start, stop) 的事实：按标签解析并把结果追加到表；返回该字段的完整性位（0 或位或）。
/// 重复标签：位 1，两条都进表（按出现顺序，接线单决定取舍）。
fn y4m_field_fact(
  data : BytesView,
  start : Int32,
  stop : Int32,
  facts : Array[(Int32, Int64)],
  seen : Array[Int32],
) -> Int64 {
  let tag = byte_at(data, at=start)
  let mut bits = 0L
  // X 扩展按规范可多项：不计重复；其它标签重复 → 位 1
  if tag != b'X'.to_int() {
    if seen.contains(tag) {
      bits = bits | 1L
    }
    seen.push(tag)
  }
  if tag == b'W'.to_int() || tag == b'H'.to_int() {
    let (value, overflow) = y4m_dec(data, start + 1, stop)
    if overflow {
      bits = bits | 4L
    }
    facts.push((if tag == b'W'.to_int() { y4m_f_w } else { y4m_f_h }, value))
    return bits
  }
  if tag == b'F'.to_int() || tag == b'A'.to_int() {
    // 「数字:数字」：恰一个冒号、两段都是十进制；分母 0 → 不可用（位 2）；-1 = 该段不是数字
    let mut colon = -1
    let mut two = false
    for i = start + 1; i < stop; i = i + 1 {
      if byte_at(data, at=i) == b':'.to_int() {
        if colon < 0 {
          colon = i
        } else {
          two = true
        }
      }
    }
    let (num, num_of) = if colon > start + 1 {
      y4m_dec(data, start + 1, colon)
    } else {
      (-1L, false)
    }
    let (den, den_of) = if colon >= 0 && colon + 1 < stop {
      y4m_dec(data, colon + 1, stop)
    } else {
      (-1L, false)
    }
    if two || colon < 0 || num < 0L || den < 0L || den == 0L {
      bits = bits | 2L
    }
    if num_of || den_of {
      bits = bits | 4L
    }
    if tag == b'F'.to_int() {
      facts.push((y4m_f_fn, num))
      facts.push((y4m_f_fd, den))
    } else {
      facts.push((y4m_f_an, num))
      facts.push((y4m_f_ad, den))
    }
    return bits
  }
  if tag == b'I'.to_int() {
    // 值是单字符：Ip / It / Ib / Im 的 p / t / b / m（大小写敏感）
    let code = if y4m_lit(data, start + 1, stop, b"p") {
      0
    } else if y4m_lit(data, start + 1, stop, b"t") {
      1
    } else if y4m_lit(data, start + 1, stop, b"b") {
      2
    } else if y4m_lit(data, start + 1, stop, b"m") {
      3
    } else {
      -1
    }
    if code < 0 {
      bits = bits | 8L
    }
    facts.push((y4m_f_i, code.to_int64()))
    return bits
  }
  if tag == b'C'.to_int() {
    let code = if y4m_lit(data, start + 1, stop, b"420jpeg") {
      0
    } else if y4m_lit(data, start + 1, stop, b"420mpeg2") {
      1
    } else if y4m_lit(data, start + 1, stop, b"420paldv") {
      2
    } else if y4m_lit(data, start + 1, stop, b"411") {
      3
    } else if y4m_lit(data, start + 1, stop, b"422") {
      4
    } else if y4m_lit(data, start + 1, stop, b"444") {
      5
    } else if y4m_lit(data, start + 1, stop, b"mono") {
      6
    } else {
      -1
    }
    if code < 0 {
      bits = bits | 16L
    }
    facts.push((y4m_f_c, code.to_int64()))
    facts.push((y4m_f_raw, y4m_span(start + 1, stop)))
    return bits
  }
  if tag == b'X'.to_int() {
    facts.push((y4m_f_raw, y4m_span(start + 1, stop)))
  }
  bits
}

///|
/// 十进制 [start, stop)：全为数字才解析（前导零允许）；到 10^9 封顶（与识别同一口径），再多的数字丢掉并标溢出。
/// 空或含非数字 → (-1, false)。
fn y4m_dec(data : BytesView, start : Int32, stop : Int32) -> (Int64, Bool) {
  if stop <= start {
    return (-1L, false)
  }
  let mut value = 0L
  let mut overflow = false
  for i = start; i < stop; i = i + 1 {
    let c = byte_at(data, at=i)
    if c < b'0'.to_int() || c > b'9'.to_int() {
      return (-1L, false)
    }
    if value < 1000000000L {
      value = value * 10L + (c - b'0'.to_int()).to_int64()
    } else {
      overflow = true
    }
  }
  (value, overflow)
}

///|
/// [start, stop) 恰等于字面量。
fn y4m_lit(data : BytesView, start : Int32, stop : Int32, lit : Bytes) -> Bool {
  stop - start == lit.length() && has_bytes(data, at=start, lit)
}

///|
/// 原值跨度：(start << 16) | len（窗口 ≤ 256，start 和 len 都远小于 65536）。
fn y4m_span(start : Int32, stop : Int32) -> Int64 {
  (start.to_int64() << 16) | (stop - start).to_int64()
}

///|
/// Y4M 一个字段 [start, stop)：标签是首字符；W / H 的值必须是 > 0 的十进制（前导零允许）；其余标签只要求非空、可见 ASCII。
fn y4m_field_ok(data : BytesView, start : Int32, stop : Int32) -> Bool {
  if stop <= start + 1 {
    return false
  }
  let tag = byte_at(data, at=start)
  if tag == b'W'.to_int() || tag == b'H'.to_int() {
    let mut value = 0L
    for i = start + 1; i < stop; i = i + 1 {
      let c = byte_at(data, at=i)
      if c < b'0'.to_int() || c > b'9'.to_int() {
        return false
      }
      if value < 1000000000L {
        value = value * 10L + (c - b'0'.to_int()).to_int64()
      }
    }
    return value > 0L
  }
  true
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
/// 读 `data` 从 `at` 起的 4 字节小端无符号数（0..0xFFFFFFFF，用 Int64 装，不溢出）。调用方先核长度。
fn u32_le64(data : BytesView, at~ : Int32) -> Int64 {
  byte_at(data, at~).to_int64() |
  (byte_at(data, at=at + 1).to_int64() << 8) |
  (byte_at(data, at=at + 2).to_int64() << 16) |
  (byte_at(data, at=at + 3).to_int64() << 24)
}

///|
/// WTV 文件头（容器识别补全；字节依据见规范与官方解码器源码）：
/// 16 字节 GUID `B7D80020-3749-DA11-A64E-0007E95EAD8D` + 0x30 处 root_size u32 LE ∈ [1, 4096]。
/// ffmpeg wtvdec.c read_header L964–976：`root_size > sizeof(root)`（4096）→ AVERROR_INVALIDDATA；root_size = 0 →
/// `avio_read(root, 0)` 得 0 → `wtvfile_open(root, 0, …)` 失败「timeline data missing」——GUID 后全零不是合法文件。
/// 读窗不足 0x34 字节 → 不认（短读与坏文件分不开，不猜）；root_sector（0x38）不核（识别不依赖）。
fn wtv_header_ok(data : BytesView) -> Bool {
  if data.length() < 0x34 {
    return false
  }
  if !has_bytes(
      data,
      at=0,
      b"\xB7\xD8\x00\x20\x37\x49\xDA\x11\xA6\x4E\x00\x07\xE9\x5E\xAD\x8D",
    ) {
    return false
  }
  let root_size = u32_le64(data, at=0x30)
  root_size >= 1L && root_size <= 4096L
}

///|
/// LXF 包头（容器识别补全；ffmpeg lxfdec.c L113–151 `get_packet_header`）：
/// ident `LEITCH\0\0` 8 字节 + Version u32 LE + HeaderSize u32 LE。Version 有效 0 / 1（L133–134：version > 1 → request_sample）；
/// HeaderSize 下限 version 0 → 60、version 1 → 72，上限 256，且 4 对齐（L136–141「Invalid header size」）。
/// L143–147：随后要读满 `header_size - 16` 字节的剩余包头，短读 → EOF → 拒——所以**声明的 header_size 必须整个落在读窗内**，
/// 只读到 16 字节不算（不要求读完载荷，只要求包头本身齐全）。不核 checksum 与 packet_type（识别不依赖）。
fn lxf_header_ok(data : BytesView) -> Bool {
  let n = data.length()
  if n < 16 {
    return false
  }
  if !has_bytes(data, at=0, b"LEITCH\x00\x00") {
    return false
  }
  let version = u32_le64(data, at=8)
  let header_size = u32_le64(data, at=12)
  if version > 1L {
    return false
  }
  let lower = if version == 0L { 60L } else { 72L }
  if header_size < lower || header_size > 256L || header_size % 4L != 0L {
    return false
  }
  // 包头须整个在读窗内（ffmpeg 读不满即 EOF）
  header_size <= n.to_int64()
}

///|
/// 读大端位域：`data` 从 `bit` 起的 `n` 位（MSB first）。调用方先核 `data` 够长。
fn bits_be(data : BytesView, bit~ : Int32, n~ : Int32) -> Int32 {
  let mut v = 0
  for k in 0..<n {
    let at = bit + k
    let b = (byte_at(data, at=at / 8) >> (7 - at % 8)) & 1
    v = (v << 1) | b
  }
  v
}

///|
/// DTS 核心帧头（容器识别补全澄清；ETSI TS 102 114 V1.6.1 §5.3 / §5.4.2 Table 5-1 / Table 5-5；
/// 第二来源 ffmpeg libavcodec/dca.c L88–140 `ff_dca_parse_core_frame_header` 位序逐字段相同）：
/// SYNC 32 位 = 0x7FFE8001；§5.3 扩展同步字——FTYPE+SHORT 6 位：正常帧 FTYPE=1 且 SHORT=31，termination 帧 FTYPE=0 且 SHORT ≤ 30，
/// 其它组合不认；NBLKS 7 位有效 5–127；FSIZE 14 位有效 95–16383；SFREQ 4 位 Table 5-5 中 0/4/5/9/10/14/15 为 Invalid → 不认。
/// AMODE 0–15 已定义、16–63 用户定义，都认（规范明文可后定义）。
/// 位宽按 Table 5-1 逐字段相加：SYNC 32 + FTYPE 1 + SHORT 5 + CPF 1 + NBLKS 7 + FSIZE 14 + AMODE 6 + SFREQ 4 + RATE 5 +
/// FixedBit 1 + DYNF 1 + TIMEF 1 + AUXF 1 + HDCD 1 + EXT_AUDIO_ID 3 + EXT_AUDIO 1 + ASPF 1 + LFF 2 + HFLAG 1 = 88 位；
/// 之后 [CPF=1 时 HCRC 16 位] + FILTS 1 + VERNUM 4 + CHIST 2 + PCMR 3 + SUMF 1 + SUMS 1 + DIALNORM/UNSPEC 4 = 16 位。
/// **完整核心帧头**：CPF=0 → 104 位 = 13 字节；CPF=1 → 120 位 = 15 字节。识别要求完整帧头在窗口内（前面的字段够读不算）：
/// CPF=0 不足 13 字节 → 不认；CPF=1 不足 15 字节 → 不认。HCRC 的值本身不校验（只要求位置可见）；不读载荷、不推出轨。
fn dts_header_ok(data : BytesView) -> Bool {
  let n = data.length()
  if n < 13 {
    return false
  }
  if bits_be(data, bit=0, n=32) != 0x7FFE8001 {
    return false
  }
  let ftype = bits_be(data, bit=32, n=1)
  let short = bits_be(data, bit=33, n=5)
  let normal = ftype == 1 && short == 31
  let termination = ftype == 0 && short <= 30
  if !normal && !termination {
    return false
  }
  let cpf = bits_be(data, bit=38, n=1)
  // 完整帧头：CPF=1 时含 16 位 HCRC，须 15 字节；CPF=0 须 13 字节（前面 13 已核）
  if cpf == 1 && n < 15 {
    return false
  }
  let nblks = bits_be(data, bit=39, n=7)
  if nblks < 5 {
    return false
  }
  let fsize = bits_be(data, bit=46, n=14)
  if fsize < 95 {
    return false
  }
  let sfreq = bits_be(data, bit=66, n=4)
  // Table 5-5 Invalid 码
  if sfreq == 0 ||
    sfreq == 4 ||
    sfreq == 5 ||
    sfreq == 9 ||
    sfreq == 10 ||
    sfreq == 14 ||
    sfreq == 15 {
    return false
  }
  true
}

///|
/// TrueHD major sync 的 16 位校验和——**标准 16 位 MSB-first CRC（长除），多项式 0x002D，初值 0**（容器识别补全）。
/// 独立路径（验证记录/10_longdiv.log）：长除对 ffmpeg 公开自测输入（libavutil/tests/crc.c L39–40，buf[i] = i + i*i，1999 字节）
/// poly 0x8005 得 0x1FBB——这是标准 CRC 值；ffmpeg `av_crc` 真实返回的是它的 bswap16（FATE 预期输出 0xBB1F，13b），
/// tests/crc.c 源码里第三列 0x1FBB 是未被打印的常量。两例 major 长除得 0x28F5 / 0x88D1。
/// 线上字节：编码端 AV_WL16 小端写 av_crc 原始值（mlpenc.c L748）→ 线上 = 长除值的**大端编码**（无折入存 `28 F5`），
/// 调用方按 BE 读比（见 truehd_header_ok）。cr1 的「32 位构造 + 末端 bswap16」结果对，但两实现同交换逻辑不能互证；本版直接长除。
/// `data` 从 `start` 起算 `len` 字节（只算 major sync 本体，不含外层 access unit 头）。
fn truehd_crc16(data : BytesView, start~ : Int32, len~ : Int32) -> Int32 {
  let mut crc = 0
  for i in 0..<len {
    // Byte 先转 Int 再移位（Byte << 8 在 8 位内截断恒为 0）
    crc = (crc ^ (byte_at(data, at=start + i).to_int() << 8)) & 0xFFFF
    for _k in 0..<8 {
      if (crc & 0x8000) != 0 {
        crc = ((crc << 1) ^ 0x002D) & 0xFFFF
      } else {
        crc = (crc << 1) & 0xFFFF
      }
    }
  }
  crc
}

///|
/// TrueHD access unit（容器识别补全；字节依据：ffmpeg mlpdec.c read_access_unit L1199–1209、
/// mlp_parse.c mlp_get_major_sync_size L61–73 + ff_mlp_read_major_sync L99–100；Dolby 不公开比特流规范，按令标「交叉核开源事实」）：
/// ① 外层头：偏移 0–1 为 BE16 length，低 12 位 × 2 = 总字节，须 ≥ 4 + 28（装得下无扩展的 major sync）；高 4 位被 `& 0xFFF` 掩掉，
///    ffmpeg 只以 `& 0xFFF` 取低 12 位、不读高 4 位；本单同样不读、不据此推断其语义。**偏移 2–3 不属于 length**——ffmpeg `init_get_bits(&gb, buf + 4, …)` 从偏移 4 起才是 major sync，
///    这两字节是 access unit 头的其余部分，识别不读；只改这两字节不影响 major 校验（测试覆盖）。
/// ② 偏移 4 起 major sync：24 位 0xF8726F + stream_type 0xBA（TrueHD；0xBB 是 MLP，本单不认）；
/// ③ 真实头长 N：major[25] bit0 = 0 → N = 28；= 1 → 扩展数 = major[26] >> 4，N = 28 + 2 + 扩展数×2。
///    N 须同时装得进读窗与 length，否则缺证不强认；
/// ④ 校验（按 N 全程动态，不只长度检查）：crc16(major[0..N−4)) ^ RL16(major[N−4..N−2]) == RL16(major[N−2..N))，
///    crc16 为标准 16 位 MSB-first / 0x002D / 初值 0（见 truehd_crc16）。与长除值比较时，折入和存储都按大端读。
/// 读窗不足 32 字节 → 不认。不读子流、不推出轨。
fn truehd_header_ok(data : BytesView) -> Bool {
  let n = data.length()
  if n < 32 {
    return false
  }
  let len_words = ((byte_at(data, at=0) & 0x0F) << 8) | byte_at(data, at=1)
  let length = len_words * 2
  if length < 32 {
    return false
  }
  let s = 4
  if byte_at(data, at=s) != 0xF8 ||
    byte_at(data, at=s + 1) != 0x72 ||
    byte_at(data, at=s + 2) != 0x6F ||
    byte_at(data, at=s + 3) != 0xBA {
    return false
  }
  // 真实头长 N：扩展声明只在 major[25] bit0；扩展数在 major[26] 高 4 位
  let has_ext = (byte_at(data, at=s + 25) & 1) == 1
  let major_len = if has_ext {
    28 + 2 + (byte_at(data, at=s + 26) >> 4) * 2
  } else {
    28
  }
  if s + major_len > n || s + major_len > length {
    return false
  }
  // 字节序推导（验证记录/10、11、12、13b、14d）：
  // · ffmpeg `av_crc` 真实返回值 = 长除标准值的 bswap16——FATE 实际预期输出 tests/ref/fate/crc「crc 00008005 = BB1F」
  //   （13b）；tests/crc.c 源码第三列的 0x1FBB 是未被打印/断言的常量，不能当输出。
  // · mlp.c L93–94：`crc = av_crc(buf, N−4); crc ^= AV_RL16(buf + N−4)`；mlp_parse.c L100 与 `AV_RL16(buf + N−2)` 比。
  // · 编码端 mlpenc.c L748：`AV_WL16(buf+26, ff_mlp_checksum16(buf, 26))` 小端写。
  // · 推论：无折入时 RL16(stored) = av_crc 原始值 = bswap(长除值)，经 AV_WL16 小端写出后线上字节 = 长除值的大端编码
  //   （NOEXT `28 F5` / EXT1 见测试）。两边同时 bswap16 得等价式：长除值 ^ BE16(fold) == BE16(stored)——本实现采用此式。
  let raw = truehd_crc16(data, start=s, len=major_len - 4)
  let fold = (byte_at(data, at=s + major_len - 4).to_int() << 8) |
    byte_at(data, at=s + major_len - 3).to_int()
  let stored = (byte_at(data, at=s + major_len - 2).to_int() << 8) |
    byte_at(data, at=s + major_len - 1).to_int()
  (raw ^ fold) == stored
}

///|
/// 读 `ftyp` 盒里的品牌：第一个是主品牌，后面是兼容品牌。
///
/// iso_brand_joint1：头直接复用 `mp4.mbt` 的 `iso_box_header`（同一套语义：32 位头 8 字节、size=0 到尾、
/// size=1 的 64 位扩展头 16 字节且 hi ≥ 2^31 / 声明 < 头长即坏盒、2–15 非法；失败返 None）——
/// 只拷视图前 16 字节给它（`length` 给视图实际长度），不整段拷 `data`。
/// minor_version 是主品牌后的 4 字节（体首 4 字节），不是品牌；只认声明范围内、可见范围内完整的 4 字节兼容品牌。
/// 返 None（→ Unknown）：头读不出 / 坏盒、声明或可见范围不足最小体（8 头需 ≥16、16 头需 ≥24：主品牌 + minor 都要全）
/// ——不给空品牌（`isobmff_label` 空数组会误作 QuickTime）。正常短窗（声明 > 数据）仍认已见品牌。
fn ftyp_brands(data : BytesView) -> Array[String]? {
  let len = data.length()
  let head_n = if len < 16 { len } else { 16 }
  let head = Bytes::makei(head_n, fn(i) { byte_at(data, at=i).to_byte() })
  guard iso_box_header(head, 0, length=len.to_int64())
    is Some((header, declared)) else {
    return None
  }
  // 最小体：主品牌 4 + minor_version 4
  let min_total = header + 8L
  if declared < min_total || len.to_int64() < min_total {
    return None
  }
  let end = if declared > len.to_int64() { len.to_int64() } else { declared }
  let brands = [ascii(data, at=header.to_int(), len=4)]
  let body = header + 8L // 跳过 minor_version（主品牌后 4 字节）
  let mut at = body
  while at + 4L <= end {
    brands.push(ascii(data, at=at.to_int(), len=4))
    at = at + 4L
  }
  Some(brands)
}

///|
/// Sun/NeXT AU 头结构校验（au_recognition1）。字节依据（只读交叉，不摘抄实现）：
/// Python3.9 `sunau.py` 开头格式说明——魔数 `.snd`（0x2E736E64）后五个**大端 u32**：header size、data size、encoding、
/// sample rate、channels；info 字段（ASCII + NUL 填充）延伸到 header size；`AUDIO_UNKNOWN_SIZE = 0xFFFFFFFF` 表示数据长度未知；
/// encoding 已知值 1–7（mulaw / lin8 / lin16 / lin24 / lin32 / float / double）与 23–27（G721 / G722 / G723-3 / G723-5 / alaw）。
/// `sndhdr.py` `test_au` 只判 `.snd` 前缀 + 大端读 header/data/encoding；它另列的小端变体（`\0ds.` / `dns.`）**本单不取**（未核边界）。
///
/// 校验（只看头 24 字节；调用方已核 `.snd`）：
///   · 头 24 字节必须完整可见（不足 → false，不认截断头）；
///   · header_size ≥ 24 且 < 2^31（下界 = 五字段本身；高位 / 0 → false）——**不按声明分配内存、不把头窗长度当文件长**；
///   · encoding ∈ 已知集（见上；其它 → false）；
///   · sample_rate ∈ [1, 2^31)（0 / 高位 → false）——**不设常见采样率白名单**；
///   · channels ∈ [1, 2^31)（0 / 高位 → false）——**不只接受单双声道**；
///   · data_size 任何值都不影响识别（0xFFFFFFFF 哨兵合法；与文件长的关系不在识别层核）。
/// 不读 info 字段内容、不解析数据。
fn au_header_ok(data : BytesView) -> Bool {
  if data.length() < 24 {
    return false
  }
  let header_size = u32_be(data, at=4).to_int64() & 0xFFFFFFFFL
  let encoding = u32_be(data, at=12).to_int64() & 0xFFFFFFFFL
  let rate = u32_be(data, at=16).to_int64() & 0xFFFFFFFFL
  let chans = u32_be(data, at=20).to_int64() & 0xFFFFFFFFL
  let hi : Int64 = 2147483648L
  if header_size < 24L || header_size >= hi {
    return false
  }
  let enc_ok = encoding == 1L ||
    encoding == 2L ||
    encoding == 3L ||
    encoding == 4L ||
    encoding == 5L ||
    encoding == 6L ||
    encoding == 7L ||
    encoding == 23L ||
    encoding == 24L ||
    encoding == 25L ||
    encoding == 26L ||
    encoding == 27L
  if !enc_ok {
    return false
  }
  if rate < 1L || rate >= hi {
    return false
  }
  if chans < 1L || chans >= hi {
    return false
  }
  true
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

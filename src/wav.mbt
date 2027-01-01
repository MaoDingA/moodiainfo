// wav.mbt — RIFF WAVE（WAV / BWF）元数据解析。
//
// 纯同步函数：输入是 probe 层按需读来的 chunk 头和有界 chunk 体，输出是 WavLayout（私有），
// 最后由 wav_report 拼成公开的 Report。只读 fmt / fact / ds64 / LIST(INFO) / bext / iXML
// 这些小 chunk，data 只记区间、不读载荷；所有读取都以窗口长度为界，越界、坏尺寸、
// 未知 chunk 一律按缺值处理（None / 空串 / 跳过），不抛错、不 panic。
// RIFX 的大端整数、RF64 的 ds64 64 位长度都按根头的种类处理；WAVE_FORMAT_EXTENSIBLE
// 按子格式 GUID 认编码、按 wValidBitsPerSample 报有效位深。

///|
/// `fmt ` chunk 的读量上限：正常 16 / 18 / 40 字节，超出部分不读。
let wav_fmt_cap : Int32 = 4096

///|
/// `fact` chunk 的读量上限（正常 4 字节）。
let wav_fact_cap : Int32 = 64

///|
/// `ds64` chunk 的读量上限（头 28 字节加表）。
let wav_ds64_cap : Int32 = 65536

///|
/// `LIST` / `bext` / `iXML` 这些文本类 chunk 的单块读量上限：超出部分不读。
let wav_text_chunk_cap : Int32 = 65536

///|
/// 单个文件最多遍历的 chunk 数：超出部分不读、不解析。
let wav_max_chunks : Int32 = 4096

///|
/// 单个文件最多收集的标签数：超出部分不收。
let wav_max_tags : Int32 = 256

///|
/// 单个标签值的字符数上限：超出部分不收。
let wav_tag_value_cap : Int32 = 4096

///|
/// KSDATAFORMAT 标准 SubFormat GUID（PCM 是 `00000001-0000-0010-8000-00aa00389b71`，
/// IEEE float 把首段换成 `00000003`）去掉前 2 字节子格式 tag 后的 14 字节。
let wav_ks_guid_tail : Bytes = b"\x00\x00\x00\x00\x10\x00\x80\x00\x00\xAA\x00\x38\x9B\x71"

///|
/// 从 `fmt ` chunk 读到的格式事实（私有结构，不进报告接口）。
priv struct WavFmt {
  /// wFormatTag，0..65535。
  tag : Int32
  /// nChannels。
  channels : Int32
  /// nSamplesPerSec，按 u32 读成 Int64。
  sample_rate : Int64
  /// nAvgBytesPerSec（偏移 8），按 u32 读成 Int64；WAV / BWF 自己的轨码率按实际载荷算，这个值只给按声明码率报的容器（ASF）用。
  byte_rate : Int64
  /// nBlockAlign。
  block_align : Int32
  /// wBitsPerSample。
  bits : Int32
  /// WAVE_FORMAT_EXTENSIBLE 的 wValidBitsPerSample（0 当作没给）。
  valid_bits : Int32?
  /// WAVE_FORMAT_EXTENSIBLE 的 SubFormat GUID 规范文本；不是 extensible 或读不全是 None。
  guid : String?
  /// SubFormat 是 KSDATAFORMAT 标准 GUID 时的子格式 tag；否则 None。
  sub_tag : Int32?
}

///|
/// 遍历一个 WAV 的 chunk 时收集到的事实（私有结构，不进报告接口）。
priv struct WavLayout {
  /// RIFX：多字节整数大端。
  mut big_endian : Bool
  /// RF64：data / fact 里的 0xFFFFFFFF 要到 ds64 里取 64 位值。
  mut rf64 : Bool
  /// 第一个合法的 `fmt `；没读到就是 None。
  mut fmt : WavFmt?
  /// fact（或 RF64 的 ds64）给的样本数；没给或不可信就是 None。
  mut fact_samples : Int64?
  /// ds64 给的 64 位 data 长度（RF64）。
  mut ds64_data_size : Int64?
  /// 第一个 data chunk 的载荷起点；没见 data 就是 -1。
  mut data_start : Int64
  /// data 载荷实际能到的结尾（声明长度超出文件就截到文件尾）。
  mut data_end : Int64
  /// data 声明长度是否完整落在文件里。
  mut data_complete : Bool
  /// 标签，按文件里的顺序。
  tags : Array[Tag]
  /// 已遍历的 chunk 数。
  mut chunks : Int32
}

///|
fn wav_layout_default() -> WavLayout {
  {
    big_endian: false,
    rf64: false,
    fmt: None,
    fact_samples: None,
    ds64_data_size: None,
    data_start: -1L,
    data_end: 0L,
    data_complete: false,
    tags: [],
    chunks: 0,
  }
}

// ---------- 字节原语（按 RIFF 根的字节序） ----------

///|
/// 读 `at` 起的 2 字节无符号整数；越界返回 -1。
fn wav_u16(data : Bytes, at~ : Int32, be~ : Bool) -> Int32 {
  if at < 0 || at + 2 > data.length() {
    return -1
  }
  let a = iso_byte(data, at)
  let b = iso_byte(data, at + 1)
  if be {
    a * 256 + b
  } else {
    b * 256 + a
  }
}

///|
/// 读 `at` 起的 4 字节无符号整数，按 Int64 返回；越界返回 -1。
fn wav_u32(data : Bytes, at~ : Int32, be~ : Bool) -> Int64 {
  if at < 0 || at + 4 > data.length() {
    return -1L
  }
  let mut v = 0L
  for i in 0..<4 {
    let b = iso_byte(data, at + (if be { i } else { 3 - i })).to_int64()
    v = v * 256L + b
  }
  v
}

///|
/// 读 `at` 起的 8 字节无符号整数；越界或最高字节置位（Int64 放不下）返回 -1。
fn wav_u64(data : Bytes, at~ : Int32, be~ : Bool) -> Int64 {
  let top = if be { at } else { at + 7 }
  if at < 0 || at + 8 > data.length() || iso_byte(data, top) >= 0x80 {
    return -1L
  }
  let mut v = 0L
  for i in 0..<8 {
    let b = iso_byte(data, at + (if be { i } else { 7 - i })).to_int64()
    v = v * 256L + b
  }
  v
}

///|
/// `data` 从 `at` 起是否恰好是 `pattern`：数据不够返回 false。
fn wav_bytes_eq(data : Bytes, at~ : Int32, pattern~ : Bytes) -> Bool {
  if at < 0 || at + pattern.length() > data.length() {
    return false
  }
  let mut eq = true
  for i in 0..<pattern.length() {
    match (data.get(at + i), pattern.get(i)) {
      (Some(a), Some(b)) => if a != b { eq = false }
      _ => eq = false
    }
  }
  eq
}

///|
/// 非负整数的小写十六进制文本，不足 `width` 位前面补 0。
fn wav_hex_pad(v : Int64, width~ : Int32) -> String {
  let s = v.to_string(radix=16)
  if s.length() >= width {
    s
  } else {
    "0".repeat(width - s.length()) + s
  }
}

///|
/// 整段字节的十六进制文本，每字节两位小写。
fn wav_hex(bytes : BytesView) -> String {
  let out = StringBuilder()
  for i in 0..<bytes.length() {
    match bytes.get(i) {
      Some(b) => out.write_string(wav_hex_pad(b.to_int64(), width=2))
      None => ()
    }
  }
  out.to_string()
}

///|
/// 整段字节是否全是 0。
fn wav_all_zero(bytes : BytesView) -> Bool {
  let mut zero = true
  for i in 0..<bytes.length() {
    match bytes.get(i) {
      Some(b) => if b != b'\x00' { zero = false }
      None => zero = false
    }
  }
  zero
}

// ---------- 根头与 chunk 头 ----------

///|
/// 从文件头读 RIFF 根：返回 (大端, RF64, 窗体是不是 WAVE)。
/// 头不足 12 字节或不是 RIFF 族都按「不是 WAVE」处理，不报假值。
fn riff_root(head : Bytes) -> (Bool, Bool, Bool) {
  if head.length() < 12 {
    return (false, false, false)
  }
  let kind = iso_fourcc(head, 0)
  let be = kind == "RIFX"
  let rf64 = kind == "RF64"
  let is_riff = kind == "RIFF" || be || rf64
  (be, rf64, is_riff && iso_fourcc(head, 8) == "WAVE")
}

///|
/// 遍历范围的结尾：RIFF 根的 size 字段从偏移 8 数起，可信（≥ 4、不是 RF64 的 0xFFFFFFFF、
/// 且不超出文件）就用 8 + size，后面多出来的数据不当 chunk；否则到文件尾。
fn riff_limit(head : Bytes, size~ : Int64, be~ : Bool) -> Int64 {
  let declared = wav_u32(head, at=4, be~)
  let end = 8L + declared
  if declared >= 4L && declared != 0xFFFFFFFFL && end <= size {
    end
  } else {
    size
  }
}

///|
/// chunk 头：返回 (id, 声明长度)。头不足 8 字节返回 None。
fn wav_chunk_header(hdr : Bytes, be~ : Bool) -> (String, Int64)? {
  if hdr.length() < 8 {
    return None
  }
  Some((iso_fourcc(hdr, 0), wav_u32(hdr, at=4, be~)))
}

///|
/// 要读体的 chunk 及其读量上限；data 和不认的 chunk 不读（0）。
fn wav_body_cap(id : String) -> Int32 {
  match id {
    "fmt " => wav_fmt_cap
    "fact" => wav_fact_cap
    "ds64" => wav_ds64_cap
    "LIST" | "bext" | "iXML" => wav_text_chunk_cap
    _ => 0
  }
}

// ---------- fmt ----------

///|
/// 16 字节 GUID 的规范文本（8-4-4-4-12，小写）。前三个字段按 GUID 自己的字节布局以小端读，
/// 不随 RIFX 变。不足 16 字节返回 None。
fn wav_guid_text(data : Bytes, at~ : Int32) -> String? {
  if at < 0 || at + 16 > data.length() {
    return None
  }
  let d1 = wav_u32(data, at~, be=false)
  let d2 = wav_u16(data, at=at + 4, be=false)
  let d3 = wav_u16(data, at=at + 6, be=false)
  let mut out = wav_hex_pad(d1, width=8) +
    "-" +
    wav_hex_pad(d2.to_int64(), width=4) +
    "-" +
    wav_hex_pad(d3.to_int64(), width=4) +
    "-"
  for i in 8..<10 {
    out = out + wav_hex_pad(iso_byte(data, at + i).to_int64(), width=2)
  }
  out = out + "-"
  for i in 10..<16 {
    out = out + wav_hex_pad(iso_byte(data, at + i).to_int64(), width=2)
  }
  Some(out)
}

///|
/// `fmt ` chunk（WAVEFORMATEX，extensible 再带 22 字节扩展）：返回格式事实。
/// 不足 16 字节不认；extensible 的 cbSize 不足 22 时扩展部分当作没给。
fn wav_parse_fmt(body : Bytes, be~ : Bool) -> WavFmt? {
  if body.length() < 16 {
    return None
  }
  let tag = wav_u16(body, at=0, be~)
  let channels = wav_u16(body, at=2, be~)
  let rate = wav_u32(body, at=4, be~)
  // 偏移 8 的 nAvgBytesPerSec：WAV 自己不按它报码率（按实际 data 载荷算），ASF 的音频轨按它报声明码率
  let byte_rate = wav_u32(body, at=8, be~)
  let align = wav_u16(body, at=12, be~)
  let bits = wav_u16(body, at=14, be~)
  if tag < 0 ||
    channels < 0 ||
    rate < 0L ||
    byte_rate < 0L ||
    align < 0 ||
    bits < 0 {
    return None
  }
  let mut valid : Int32? = None
  let mut guid : String? = None
  let mut sub : Int32? = None
  if tag == 0xFFFE && body.length() >= 40 && wav_u16(body, at=16, be~) >= 22 {
    let v = wav_u16(body, at=18, be~)
    if v > 0 {
      valid = Some(v)
    }
    guid = wav_guid_text(body, at=24)
    // 子格式 tag 是 GUID 的前 2 字节（小端）；只有后面的 14 字节是 KSDATAFORMAT 标准尾部才算认得
    if wav_bytes_eq(body, at=26, pattern=wav_ks_guid_tail) {
      let s = wav_u16(body, at=24, be=false)
      if s >= 0 {
        sub = Some(s)
      }
    }
  }
  Some({
    tag,
    channels,
    sample_rate: rate,
    byte_rate,
    block_align: align,
    bits,
    valid_bits: valid,
    guid,
    sub_tag: sub,
  })
}

///|
/// 生效的格式 tag：extensible 且子格式是标准 GUID 时取子格式；extensible 认不出子格式就是 -1。
fn wav_effective_tag(fmt : WavFmt) -> Int32 {
  if fmt.tag == 0xFFFE {
    fmt.sub_tag.unwrap_or(-1)
  } else {
    fmt.tag
  }
}

///|
/// 是不是 PCM / IEEE float：这类格式的样本数能从 data 长度 ÷ 帧长证出来。
fn wav_is_uncompressed(fmt : WavFmt) -> Bool {
  let t = wav_effective_tag(fmt)
  t == 1 || t == 3
}

///|
/// 自家编码名：PCM / IEEE float 按位深和端序拼（`pcm_s16le`、`pcm_f32le`；8 位 PCM 两个端序都是无符号，
/// 叫 `pcm_u8`），A-law / µ-law、ADPCM、MP2 / MP3、AAC 用常见名；认不出就是 None。
fn wav_codec(fmt : WavFmt, be~ : Bool) -> String? {
  let end = if be { "be" } else { "le" }
  let bits = fmt.bits
  match wav_effective_tag(fmt) {
    1 =>
      if bits == 8 {
        Some("pcm_u8")
      } else if bits > 0 {
        Some("pcm_s\{bits}\{end}")
      } else {
        None
      }
    3 => if bits > 0 { Some("pcm_f\{bits}\{end}") } else { None }
    6 => Some("pcm_alaw")
    7 => Some("pcm_mulaw")
    2 => Some("adpcm_ms")
    0x11 => Some("adpcm_ima_wav")
    0x50 => Some("mp2")
    0x55 => Some("mp3")
    0xFF => Some("aac")
    _ => None
  }
}

///|
/// 容器里的原始标识：普通格式是 4 位十六进制的 wFormatTag（如 `0001`），
/// extensible 是 SubFormat GUID 文本，GUID 读不全时是 `fffe`。
fn wav_codec_id(fmt : WavFmt) -> String {
  if fmt.tag == 0xFFFE {
    fmt.guid.unwrap_or("fffe")
  } else {
    wav_hex_pad(fmt.tag.to_int64(), width=4)
  }
}

///|
/// 位深：extensible 给了有效位深且不超过容器位深就用有效位深（20 有效位存在 24 位容器里报 20），
/// 否则是容器位深；0 当作没给。
fn wav_bit_depth(fmt : WavFmt) -> Int32? {
  let v = fmt.valid_bits.unwrap_or(0)
  if v > 0 && v <= fmt.bits {
    Some(v)
  } else if fmt.bits > 0 {
    Some(fmt.bits)
  } else {
    None
  }
}

// ---------- 文本与标签 ----------

///|
/// 文本类字段的值：截到第一个 NUL，按 UTF-8 宽松解码（坏字节换成 U+FFFD），
/// 控制字符只保留制表、换行、回车，其余 C00 / C01 / DEL 和双向控制字符换成 "?"，
/// 去掉尾部空白，最多 `max` 个字符。
fn wav_text(bytes : BytesView, max~ : Int32) -> String {
  let mut n = 0
  while n < bytes.length() {
    match bytes.get(n) {
      Some(b'\x00') => break
      _ => n = n + 1
    }
  }
  let decoded = @utf8.decode_lossy(bytes[:n], ignore_bom=true)
  let out = StringBuilder()
  let mut count = 0
  for c in decoded {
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
/// 收一条标签：空值不收，总数超上限不收。
fn wav_push_tag(layout : WavLayout, key~ : String, value~ : String) -> Unit {
  if value != "" && layout.tags.length() < wav_max_tags {
    layout.tags.push({ key, value, })
  }
}

///|
/// LIST/INFO：体前 4 字节是 `INFO`，后面是一串 id(4) + size(4) + 文本 + 奇数填充的小块；
/// 只收一层，不递归。小块长度超出已读的体就截到已读部分；小块数受标签总数上限约束。
fn wav_parse_info(layout : WavLayout, body : Bytes) -> Unit {
  let be = layout.big_endian
  let mut pos = 4
  while pos + 8 <= body.length() && layout.tags.length() < wav_max_tags {
    let id = iso_fourcc(body, pos)
    let size = wav_u32(body, at=pos + 4, be~)
    if size < 0L {
      return
    }
    let start = pos + 8
    let end64 = start.to_int64() + size
    let end = if end64 > body.length().to_int64() {
      body.length()
    } else {
      end64.to_int()
    }
    let value = wav_text(body[start:end], max=wav_tag_value_cap)
    wav_push_tag(layout, key=id, value~)
    let next = end64 + (if size % 2L == 1L { 1L } else { 0L })
    if next > body.length().to_int64() {
      return
    }
    pos = next.to_int()
  }
}

///|
/// bext（EBU 广播扩展）：固定部分 602 字节，之后是 CodingHistory。只读文本字段、
/// 时间参考、版本和 UMID；响度字段不读。空字段不收，UMID 全 0 不收。
fn wav_parse_bext(layout : WavLayout, body : Bytes) -> Unit {
  if body.length() < 602 {
    return
  }
  let be = layout.big_endian
  wav_push_tag(
    layout,
    key="bext.Description",
    value=wav_text(body[0:256], max=wav_tag_value_cap),
  )
  wav_push_tag(
    layout,
    key="bext.Originator",
    value=wav_text(body[256:288], max=wav_tag_value_cap),
  )
  wav_push_tag(
    layout,
    key="bext.OriginatorReference",
    value=wav_text(body[288:320], max=wav_tag_value_cap),
  )
  wav_push_tag(
    layout,
    key="bext.OriginationDate",
    value=wav_text(body[320:330], max=wav_tag_value_cap),
  )
  wav_push_tag(
    layout,
    key="bext.OriginationTime",
    value=wav_text(body[330:338], max=wav_tag_value_cap),
  )
  let low = wav_u32(body, at=338, be~)
  let high = wav_u32(body, at=342, be~)
  if low >= 0L && high >= 0L {
    // 64 位时间参考按无符号拼（高 32 位 ≥ 2^31 时有符号乘法会溢出）
    let reference = (high.reinterpret_as_uint64() << 32) |
      low.reinterpret_as_uint64()
    wav_push_tag(layout, key="bext.TimeReference", value=reference.to_string())
  }
  let version = wav_u16(body, at=346, be~)
  if version >= 0 {
    wav_push_tag(layout, key="bext.Version", value=version.to_string())
  }
  if !wav_all_zero(body[348:412]) {
    wav_push_tag(layout, key="bext.UMID", value=wav_hex(body[348:412]))
  }
  if body.length() > 602 {
    wav_push_tag(
      layout,
      key="bext.CodingHistory",
      value=wav_text(body[602:], max=wav_tag_value_cap),
    )
  }
}

// ---------- chunk 分发 ----------

///|
/// 把一个 chunk 交给布局：`declared` 是头里的长度，`body` 是已读的体（data 不读，没读就是 None）。
/// 第一个合法的 fmt 生效；第一个 data 生效（RF64 的 data 若写 0xFFFFFFFF 换成 ds64 的值，
/// 声明长度超出文件就截到文件尾并记为不完整）；LIST 只认 INFO。
fn wav_feed(
  layout : WavLayout,
  id : String,
  body_start~ : Int64,
  declared~ : Int64,
  file_size~ : Int64,
  body : Bytes?,
) -> Unit {
  match id {
    "fmt " =>
      match (layout.fmt, body) {
        (None, Some(b)) =>
          match wav_parse_fmt(b, be=layout.big_endian) {
            Some(f) => layout.fmt = Some(f)
            None => ()
          }
        _ => ()
      }
    "fact" =>
      match body {
        Some(b) => {
          let n = wav_u32(b, at=0, be=layout.big_endian)
          // RF64 的 fact 写 0xFFFFFFFF，真实样本数在 ds64 里
          if n > 0L && !(layout.rf64 && n == 0xFFFFFFFFL) {
            layout.fact_samples = Some(n)
          }
        }
        None => ()
      }
    "ds64" =>
      if layout.rf64 {
        match body {
          Some(b) => {
            let data_size = wav_u64(b, at=8, be=layout.big_endian)
            if data_size > 0L {
              layout.ds64_data_size = Some(data_size)
            }
            let samples = wav_u64(b, at=16, be=layout.big_endian)
            if samples > 0L {
              layout.fact_samples = Some(samples)
            }
          }
          None => ()
        }
      }
    "data" =>
      if layout.data_start < 0L {
        let effective = if layout.rf64 && declared == 0xFFFFFFFFL {
          layout.ds64_data_size.unwrap_or(declared)
        } else {
          declared
        }
        let avail = file_size - body_start
        layout.data_start = body_start
        layout.data_end = if effective > avail {
          file_size
        } else {
          body_start + effective
        }
        layout.data_complete = effective <= avail
      }
    "LIST" =>
      match body {
        Some(b) =>
          if b.length() >= 4 && iso_fourcc(b, 0) == "INFO" {
            wav_parse_info(layout, b)
          }
        None => ()
      }
    "bext" =>
      match body {
        Some(b) => wav_parse_bext(layout, b)
        None => ()
      }
    "iXML" =>
      match body {
        Some(b) =>
          wav_push_tag(
            layout,
            key="iXML",
            value=wav_text(b[:], max=wav_tag_value_cap),
          )
        None => ()
      }
    _ => ()
  }
}

// ---------- 事实与报告 ----------

///|
/// 可证的样本数（每声道）：PCM / IEEE float 且 data 完整落在文件里时取 data 载荷 ÷ nBlockAlign
/// （多出来的半个帧不算）；否则用 fact / ds64 给的样本数（压缩格式只能靠它）。都没有就是 None。
/// 两者都有且不一致时以 data 为准——data 是实际存在的载荷。
fn wav_samples(layout : WavLayout) -> Int64? {
  let mut from_data : Int64? = None
  match layout.fmt {
    Some(f) =>
      if wav_is_uncompressed(f) &&
        layout.data_complete &&
        layout.data_start >= 0L &&
        f.block_align > 0 {
        let bytes = layout.data_end - layout.data_start
        if bytes >= 0L {
          from_data = Some(bytes / f.block_align.to_int64())
        }
      }
    None => ()
  }
  match from_data {
    Some(n) => Some(n)
    None => layout.fact_samples
  }
}

///|
/// 拼报告：一个 WAV 一条音频轨（#1）。时长是样本数 ÷ 采样率——WAV 的 Duration 单位就是采样数；
/// 没有编辑表，播放时长等于源时长；轨码率是 data 载荷 × 8 ÷ 时长（data 完整才算）；
/// 总码率沿用 ISO 的口径（整个文件 × 8 ÷ 时长）。没读到 fmt 就没有轨，标签照收。
fn wav_report(
  container~ : Container,
  file_size~ : Int64,
  layout : WavLayout,
) -> Report {
  let tracks : Array[Track] = []
  let mut duration : Duration? = None
  match layout.fmt {
    Some(fmt) => {
      let sample_rate : Int32? = if fmt.sample_rate > 0L &&
        fmt.sample_rate <= 2147483647L {
        Some(fmt.sample_rate.to_int())
      } else {
        None
      }
      // 源采样数只算一次（wav_samples：非压缩且 data 完整按 data 字节 ÷ 块对齐、整帧向下取整；否则 fact 声明）：
      // 时长沿用 B3 口径（含 0），每声道采样数按定义不填零（n > 0 才给）；两者都不乘声道
      let source_samples : Int64? = wav_samples(layout)
      match (source_samples, sample_rate) {
        (Some(n), Some(rate)) =>
          duration = Duration::make(units=n, timescale=rate.to_int64())
        _ => ()
      }
      let samples = match (source_samples, sample_rate) {
        (Some(n), Some(_)) if n > 0L => Some(n)
        _ => None
      }
      let data_bytes : Int64? = if layout.data_complete &&
        layout.data_start >= 0L {
        Some(layout.data_end - layout.data_start)
      } else {
        None
      }
      let bitrate = match data_bytes {
        Some(b) => iso_bitrate_of(b, duration)
        None => None
      }
      tracks.push(
        Track::Audio({
          id: 1,
          codec: wav_codec(fmt, be=layout.big_endian),
          codec_id: Some(wav_codec_id(fmt)),
          title: None,
          language: None,
          duration,
          playback_duration: duration,
          bitrate,
          channels: if fmt.channels > 0 {
            Some(fmt.channels)
          } else {
            None
          },
          sample_rate,
          bit_depth: wav_bit_depth(fmt),
          samples,
          created: None,
          modified: None,
          ac3_acmod: None,
          ac3_lfeon: None,
          ac3_bsid: None,
          mp3_version: None,
          mp3_layer: None,
          aac_profile: None,
          samples_per_frame: None,
          block_align: if fmt.block_align > 0 {
            Some(fmt.block_align)
          } else {
            None
          },
          default: None,
          alternate_group: None,
          // 1.3：每声道采样数 × 块对齐（fmt 的 block_align > 0 且有采样数时）
          stream_size: match
            (
              samples,
              if fmt.block_align > 0 {
                Some(fmt.block_align.to_int64())
              } else {
                None
              },
            ) {
            (Some(n), Some(ba)) => Some(n * ba)
            _ => None
          },
          // 1.3：PCM 块对齐恒定 → 恒定码率（采样数有值时）
          bitrate_mode: if samples is Some(_) && fmt.block_align > 0 {
            Some("cbr")
          } else {
            None
          },
          aac_object_type: None,
          sbr: None,
          encoder: None,
          ac3_service_kind: None,
          mxf_wrapping: None,
          first_packet_order: None,
        }),
      )
    }
    None => ()
  }
  Report::{
    container,
    file_size,
    duration,
    bitrate: iso_total_bitrate(file_size, duration, tracks),
    tags: layout.tags,
    tracks,
    chapters: [],
    profile: None,
    is_streamable: None,
    created: None,
    modified: None,
    header_size: None,
    data_size: None,
    footer_size: None,
    stream_size: None,
    container_version: None,
    bitrate_mode: None,
  }
}

///|
/// mkv_wbtest 的夹具：手写 EBML 编码器和「遍历计划」的同步驱动。只给白盒测试用。
/// 编码器只造合法 / 刻意非法的元素，不依赖任何样本文件。

///|
/// 编码尺寸（去标记位，最短 1..8 字节）。`n` 非负且 < 2^56。

///|
/// EBML 尺寸 vint：最短编码但避开全 1「未知尺寸」——w 字节能编的最大合法值是 2^(7w) − 2，
/// 刚好全 1 的 127 / 16383 / 2097151 / … 必须升一档（hevc2 修；旧版 1 字节到 127、2 字节到 16383 都会生成未知值）。
/// 显式未知用 mkf_size_unknown、刻意定宽用 mkf_size_padded。
fn mkf_size(n : Int64) -> Bytes {
  let mut w : Int32 = 1
  let mut all_ones = 127L
  while n >= all_ones && w < 8 {
    w = w + 1
    all_ones = all_ones * 128L + 127L
  }
  let arr : Array[Byte] = Array::make(w, b'\x00')
  let marker = 0x80 >> (w - 1)
  arr[0] = (marker | ((n >> (8 * (w - 1))) & 0x7F).to_int()).to_byte()
  for i = 1; i < w; i = i + 1 {
    arr[i] = ((n >> (8 * (w - 1 - i))) & 0xFF).to_int().to_byte()
  }
  Bytes::from_array(arr)
}

///|
/// 定宽尺寸（`w` 字节，允许前导零补齐）：测非最短编码。
fn mkf_size_padded(n : Int64, w : Int32) -> Bytes {
  let arr : Array[Byte] = Array::make(w, b'\x00')
  let marker = 0x80 >> (w - 1)
  arr[0] = (marker | ((n >> (8 * (w - 1))).to_int() & (marker - 1))).to_byte()
  for i = 1; i < w; i = i + 1 {
    arr[i] = ((n >> (8 * (w - 1 - i))) & 0xFF).to_int().to_byte()
  }
  Bytes::from_array(arr)
}

///|
/// 未知尺寸（值位全 1）：1 字节 0xFF，2 字节 7F FF，8 字节 01 FF FF FF FF FF FF FF。
fn mkf_size_unknown(w : Int32) -> Bytes {
  let arr : Array[Byte] = Array::make(w, b'\xFF')
  let marker = 0x80 >> (w - 1)
  arr[0] = (marker + (marker - 1)).to_byte()
  Bytes::from_array(arr)
}

///|
/// 编码元素 ID（含标记位）：按原始 ID 的字节宽度分档——[0x80,0xFF] 1 字节、[0x4000,0xFFFF] 2 字节、
/// [0x200000,0xFFFFFF] 3 字节、其余 4 字节。`id` 必须落在标记位合法的值域里。
fn mkf_id(id : Int32) -> Bytes {
  let w = if id < 0x100 {
    1
  } else if id < 0x10000 {
    2
  } else if id < 0x1000000 {
    3
  } else {
    4
  }
  let arr : Array[Byte] = Array::make(w, b'\x00')
  for i = 0; i < w; i = i + 1 {
    arr[i] = ((id >> (8 * (w - 1 - i))) & 0xFF).to_byte()
  }
  Bytes::from_array(arr)
}

///|
/// 元素 = ID + 尺寸 + 体。
fn mkf_el(id : Int32, body : Bytes) -> Bytes {
  mkf_id(id) + mkf_size(body.length().to_int64()) + body
}

///|
/// 未知尺寸的元素 = ID + 未知尺寸 + 体。
fn mkf_el_unknown(id : Int32, body : Bytes) -> Bytes {
  mkf_id(id) + mkf_size_unknown(8) + body
}

///|
/// 无符号整数（最短 1..8 字节大端）。
fn mkf_uint(n : Int64) -> Bytes {
  let mut w = 1
  let mut limit = 256L
  while n >= limit && w < 8 {
    w = w + 1
    limit = limit * 256L
  }
  let arr : Array[Byte] = Array::make(w, b'\x00')
  for i = 0; i < w; i = i + 1 {
    arr[i] = ((n >> (8 * (w - 1 - i))) & 0xFF).to_int().to_byte()
  }
  Bytes::from_array(arr)
}

///|
fn mkf_f64(x : Double) -> Bytes {
  let bits = x.reinterpret_as_int64()
  let arr : Array[Byte] = Array::make(8, b'\x00')
  for i = 0; i < 8; i = i + 1 {
    arr[i] = ((bits >> (8 * (7 - i))) & 0xFFL).to_int().to_byte()
  }
  Bytes::from_array(arr)
}

///|
fn mkf_f32(x : Float) -> Bytes {
  let bits = x.reinterpret_as_int()
  let arr : Array[Byte] = Array::make(4, b'\x00')
  for i = 0; i < 4; i = i + 1 {
    arr[i] = ((bits >> (8 * (3 - i))) & 0xFF).to_byte()
  }
  Bytes::from_array(arr)
}

///|
/// 字符串按 UTF-8 编码。
fn mkf_s(s : String) -> Bytes {
  let arr : Array[Byte] = []
  for c in s {
    let cp = c.to_int()
    if cp < 0x80 {
      arr.push(cp.to_byte())
    } else if cp < 0x800 {
      arr.push((0xC0 | (cp >> 6)).to_byte())
      arr.push((0x80 | (cp & 0x3F)).to_byte())
    } else if cp < 0x10000 {
      arr.push((0xE0 | (cp >> 12)).to_byte())
      arr.push((0x80 | ((cp >> 6) & 0x3F)).to_byte())
      arr.push((0x80 | (cp & 0x3F)).to_byte())
    } else {
      arr.push((0xF0 | (cp >> 18)).to_byte())
      arr.push((0x80 | ((cp >> 12) & 0x3F)).to_byte())
      arr.push((0x80 | ((cp >> 6) & 0x3F)).to_byte())
      arr.push((0x80 | (cp & 0x3F)).to_byte())
    }
  }
  Bytes::from_array(arr)
}

// ---------- 文件部件 ----------

///|
/// EBML 头：EBMLReadVersion 1、EBMLMaxIDLength 4、EBMLMaxSizeLength 8、DocType、版本号。
fn mkf_ebml(doc : String) -> Bytes {
  mkf_el(
    0x1A45DFA3,
    mkf_el(0x4286, mkf_uint(1)) +
    mkf_el(0x42F7, mkf_uint(1)) +
    mkf_el(0x42F2, mkf_uint(4)) +
    mkf_el(0x42F3, mkf_uint(8)) +
    mkf_el(0x4282, mkf_s(doc)) +
    mkf_el(0x4287, mkf_uint(4)) +
    mkf_el(0x4285, mkf_uint(2)),
  )
}

///|
/// 已知尺寸的 Segment。
fn mkf_segment(body : Bytes) -> Bytes {
  mkf_el(0x18538067, body)
}

///|
/// Info：TimestampScale、Duration（8 字节浮点）可选，后面可接任意额外元素。
fn mkf_info(
  scale~ : Int64?,
  duration~ : Double?,
  extra~ : Bytes = b"",
) -> Bytes {
  let mut body = b""
  match scale {
    Some(v) => body = body + mkf_el(0x2AD7B1, mkf_uint(v))
    None => ()
  }
  match duration {
    Some(d) => body = body + mkf_el(0x4489, mkf_f64(d))
    None => ()
  }
  mkf_el(0x1549A966, body + extra)
}

///|
fn mkf_tracks(entries : Bytes) -> Bytes {
  mkf_el(0x1654AE6B, entries)
}

///|
fn mkf_track(children : Bytes) -> Bytes {
  mkf_el(0xAE, children)
}

///|
fn mkf_video(
  width~ : Int64?,
  height~ : Int64?,
  interlaced~ : Int64? = None,
  colour~ : Bytes = b"",
) -> Bytes {
  let mut body = b""
  match interlaced {
    Some(v) => body = body + mkf_el(0x9A, mkf_uint(v))
    None => ()
  }
  match width {
    Some(w) => body = body + mkf_el(0xB0, mkf_uint(w))
    None => ()
  }
  match height {
    Some(h) => body = body + mkf_el(0xBA, mkf_uint(h))
    None => ()
  }
  mkf_el(0xE0, body + colour)
}

///|
/// Video > Colour：矩阵 / 传递 / 原色（H.273 整数代码）、范围（0 有限 1 全 2 未定义）、每通道位数，
/// 只写给出的项（顺序固定）；`raw` 可直接追加原始元素体（测截断、非法长度和顺序变化）。
/// 返回 Colour 元素（放进 Video 体）；BitsPerChannel（55B2）是 Colour 的子元素，也在这里面（规范路径）。
fn mkf_colour(
  matrix~ : Int64?,
  transfer~ : Int64?,
  primaries~ : Int64?,
  range~ : Int64?,
  bits~ : Int64?,
  raw~ : Bytes = b"",
) -> Bytes {
  let mut body = b""
  match matrix {
    Some(v) => body = body + mkf_el(0x55B1, mkf_uint(v))
    None => ()
  }
  match transfer {
    Some(v) => body = body + mkf_el(0x55BA, mkf_uint(v))
    None => ()
  }
  match primaries {
    Some(v) => body = body + mkf_el(0x55BB, mkf_uint(v))
    None => ()
  }
  match range {
    Some(v) => body = body + mkf_el(0x55B9, mkf_uint(v))
    None => ()
  }
  match bits {
    Some(v) => body = body + mkf_el(0x55B2, mkf_uint(v))
    None => ()
  }
  mkf_el(0x55B0, body + raw)
}

// ---------- 第三批：Title / Tags / Chapters ----------

///|
/// Info > Title。
fn mkf_title(text : String) -> Bytes {
  mkf_el(0x7BA9, mkf_s(text))
}

///|
/// Tags（段级）：若干 Tag 拼好的体。
fn mkf_tags(tags : Bytes) -> Bytes {
  mkf_el(0x1254C367, tags)
}

///|
/// Targets：给出的 UID 才写（每个一元素）；`raw` 直接追加原始体（测空体 / 超长 / TargetType 字符串）。
fn mkf_targets(
  track_uid~ : Int64? = None,
  edition_uid~ : Int64? = None,
  chapter_uid~ : Int64? = None,
  attachment_uid~ : Int64? = None,
  raw~ : Bytes = b"",
) -> Bytes {
  let mut body = b""
  match track_uid {
    Some(v) => body = body + mkf_el(0x63C5, mkf_uint(v))
    None => ()
  }
  match edition_uid {
    Some(v) => body = body + mkf_el(0x63C9, mkf_uint(v))
    None => ()
  }
  match chapter_uid {
    Some(v) => body = body + mkf_el(0x63C4, mkf_uint(v))
    None => ()
  }
  match attachment_uid {
    Some(v) => body = body + mkf_el(0x63C6, mkf_uint(v))
    None => ()
  }
  mkf_el(0x63C0, body + raw)
}

///|
/// 一个 Tag：`targets` 为 None 就不写 Targets；`simple` 是若干 SimpleTag 拼好的体；`raw` 追加原始体。
fn mkf_tag(
  targets~ : Bytes? = None,
  simple~ : Bytes = b"",
  raw~ : Bytes = b"",
) -> Bytes {
  let mut body = b""
  match targets {
    Some(t) => body = body + t
    None => ()
  }
  mkf_el(0x7373, body + simple + raw)
}

///|
/// 一个 SimpleTag：`string` 是 TagString，`binary` 是 TagBinary，`children` 是嵌套子 SimpleTag，
/// `raw` 追加原始体，`omit_name` 不写 TagName。
fn mkf_simple_tag(
  name : String,
  string~ : String? = None,
  binary~ : Bytes? = None,
  children~ : Bytes = b"",
  raw~ : Bytes = b"",
  omit_name~ : Bool = false,
) -> Bytes {
  let mut body = b""
  if !omit_name {
    body = body + mkf_el(0x45A3, mkf_s(name))
  }
  match string {
    Some(s) => body = body + mkf_el(0x4487, mkf_s(s))
    None => ()
  }
  match binary {
    Some(b) => body = body + mkf_el(0x4485, b)
    None => ()
  }
  mkf_el(0x67C8, body + children + raw)
}

///|
/// Chapters（段级）：若干 EditionEntry 拼好的体。
fn mkf_chapters(editions : Bytes) -> Bytes {
  mkf_el(0x1043A770, editions)
}

///|
/// 一个 EditionEntry：`default` 写 EditionFlagDefault=1，`ordered` 写 EditionFlagOrdered=1。
fn mkf_edition(
  atoms : Bytes,
  default~ : Bool = false,
  ordered~ : Bool = false,
) -> Bytes {
  let mut body = b""
  if default {
    body = body + mkf_el(0x45DB, mkf_uint(1L))
  }
  if ordered {
    body = body + mkf_el(0x45DD, mkf_uint(1L))
  }
  mkf_el(0x45B9, body + atoms)
}

///|
/// ChapterDisplay：ChapString + 可选 ChapLanguage（ASCII）。
fn mkf_display(text : String, lang~ : String? = None) -> Bytes {
  let mut body = mkf_el(0x85, mkf_s(text))
  match lang {
    Some(l) => body = body + mkf_el(0x437C, mkf_s(l))
    None => ()
  }
  mkf_el(0x80, body)
}

///|
/// 一个 ChapterAtom：`start_ns` 是 ChapterTimeStart（纳秒）；`end_ns` 终点；`displays` 若干 ChapterDisplay；
/// `children` 嵌套子 Atom；`raw` 追加原始体；`start_raw` 直接给 ChapterTimeStart 的原始体（测溢出 / 空体）；
/// `omit_start` 不写起点。
fn mkf_atom(
  start_ns : Int64,
  end_ns~ : Int64? = None,
  displays~ : Bytes = b"",
  children~ : Bytes = b"",
  raw~ : Bytes = b"",
  start_raw~ : Bytes? = None,
  omit_start~ : Bool = false,
) -> Bytes {
  let mut body = b""
  if !omit_start {
    match start_raw {
      Some(r) => body = body + mkf_el(0x91, r)
      None => body = body + mkf_el(0x91, mkf_uint(start_ns))
    }
  }
  match end_ns {
    Some(e) => body = body + mkf_el(0x92, mkf_uint(e))
    None => ()
  }
  mkf_el(0xB6, body + displays + children + raw)
}

///|
/// Audio：采样率 8 字节浮点、声道、位深，可带 OutputSamplingFrequency。
fn mkf_audio(
  sampling~ : Double?,
  channels~ : Int64?,
  bit_depth~ : Int64?,
  output~ : Double? = None,
  extra~ : Bytes = b"",
) -> Bytes {
  let mut body = extra
  match sampling {
    Some(f) => body = body + mkf_el(0xB5, mkf_f64(f))
    None => ()
  }
  match output {
    Some(f) => body = body + mkf_el(0x78B5, mkf_f64(f))
    None => ()
  }
  match channels {
    Some(c) => body = body + mkf_el(0x9F, mkf_uint(c))
    None => ()
  }
  match bit_depth {
    Some(b) => body = body + mkf_el(0x6264, mkf_uint(b))
    None => ()
  }
  mkf_el(0xE1, body)
}

///|
/// 定宽大端整数（`w` 字节，允许前导零）。
fn mkf_be(n : Int64, w : Int32) -> Bytes {
  let arr : Array[Byte] = Array::make(w, b'\x00')
  for i = 0; i < w; i = i + 1 {
    arr[i] = ((n >> (8 * (w - 1 - i))) & 0xFF).to_int().to_byte()
  }
  Bytes::from_array(arr)
}

///|
/// Seek 条目：SeekPosition 定宽 `w` 字节（默认 2），条目长度与位置数值无关，方便算布局；
/// 顺带测 SeekPosition 带前导零时照样读得出。
fn mkf_seek(id : Int32, pos : Int64, w~ : Int32 = 2) -> Bytes {
  mkf_el(
    0x4DBB,
    mkf_el(0x53AB, mkf_id(id)) +
    mkf_id(0x53AC) +
    mkf_size(w.to_int64()) +
    mkf_be(pos, w),
  )
}

///|
fn mkf_seekhead(seeks : Bytes) -> Bytes {
  mkf_el(0x114D9B74, seeks)
}

// ---------- 同步驱动 ----------

///|
/// 计划的同步驱动记录：每次读取的 (at, want)、累计读到的字节、单次最大请求长度。
struct MkRun {
  reads : Array[(Int64, Int32)]
  mut bytes : Int64
  mut max_len : Int32
  /// 严格替身记下的越界请求（负起点 / 负长度 / 起点加长度超过文件长）；正常应为空数组。
  oob : Array[(Int64, Int32)]
}

///|
/// 按计划从程序化字节源喂字节，模仿 probe_read_window：预算用尽或 want 非正给空，
/// 读量取 min(want, 剩余预算)，到文件尾短读；记录每次读取。`budget` 是总读量预算。
fn mkf_run(
  length : Int64,
  byte_at~ : (Int64) -> Byte,
  budget~ : Int64,
  container~ : Container = Matroska("matroska"),
) -> (Report, MkRun) {
  let plan = mkv_plan_new(length)
  let run : MkRun = { reads: [], bytes: 0L, max_len: 0, oob: [], }
  let mut left = budget
  let mut more = true
  while more {
    match mkv_next_read(plan) {
      None => more = false
      Some((at, want)) => {
        run.reads.push((at, want))
        // 严格替身：任何请求都不得越出文件范围——负起点、负长度、起点加长度超过文件长都记下来
        if at < 0L || want < 0 || at + want.to_int64() > length {
          run.oob.push((at, want))
        }
        if want > run.max_len {
          run.max_len = want
        }
        let got = if left <= 0L || want <= 0 || at < 0L || at > length {
          b""
        } else {
          let n = if left < want.to_int64() { left.to_int() } else { want }
          let avail = length - at
          let n2 = if n.to_int64() > avail { avail.to_int() } else { n }
          if n2 <= 0 {
            b""
          } else {
            Bytes::makei(n2, fn(i) { byte_at(at + i.to_int64()) })
          }
        }
        left = left - got.length().to_int64()
        run.bytes = run.bytes + got.length().to_int64()
        mkv_feed(plan, got)
      }
    }
  }
  (mkv_report(plan, container, length), run)
}

///|
/// 以一段内存内容为底的驱动。
fn mkf_run_bytes(
  data : Bytes,
  budget~ : Int64 = 67108864L,
  container~ : Container = Matroska("matroska"),
) -> (Report, MkRun) {
  mkf_run(
    data.length().to_int64(),
    byte_at=fn(p) { data[p.to_int()] },
    budget~,
    container~,
  )
}

///|
/// 稀疏内容的字节源：`chunks` 之外全 0。造 > 4 GiB 的虚拟文件用，不整块分配。
fn mkf_sparse_byte_at(chunks : Array[(Int64, Bytes)]) -> (Int64) -> Byte {
  fn(p) {
    for (off, b) in chunks {
      let i = p - off
      if i >= 0L && i < b.length().to_int64() {
        return b[i.to_int()]
      }
    }
    b'\x00'
  }
}

///|
/// 取报告里第 `n` 条视频轨（0 起）；没有就 fail。
fn mkf_video_of(report : Report, n : Int32) -> VideoTrack {
  let mut seen = 0
  for t in report.tracks {
    match t {
      Track::Video(v) => if seen == n { return v } else { seen = seen + 1 }
      _ => ()
    }
  }
  abort("没有第 \{n} 条视频轨")
}

///|
fn mkf_audio_of(report : Report, n : Int32) -> AudioTrack {
  let mut seen = 0
  for t in report.tracks {
    match t {
      Track::Audio(a) => if seen == n { return a } else { seen = seen + 1 }
      _ => ()
    }
  }
  abort("没有第 \{n} 条音频轨")
}

///|
fn mkf_ns(ns : Int64) -> Duration {
  { units: ns, timescale: 1000000000L, }
}

///|
/// hevc2：`mkf_size` 不得生成全 1 未知尺寸——旧版 1 字节到 127（ff）/ 2 字节到 16383（7f ff）/ 3 字节到 2097151（7f ff ff）都是未知值；
/// 这三个值要升一档。显式未知（mkf_size_unknown）与刻意定宽（mkf_size_padded）的助手照旧保留。首败 hevc2/logs/03。
test "hevc2 mkf_size：0 80；126 fe；127 40 7f；16382 7f fe；16383 20 3f ff；2097150 3f ff fe；2097151 10 1f ff ff；mkf_el 透传" {
  assert_eq(mkf_size(0L), b"\x80")
  assert_eq(mkf_size(126L), b"\xFE")
  assert_eq(mkf_size(127L), b"\x40\x7F")
  assert_eq(mkf_size(16382L), b"\x7F\xFE")
  assert_eq(mkf_size(16383L), b"\x20\x3F\xFF")
  assert_eq(mkf_size(16384L), b"\x20\x40\x00")
  assert_eq(mkf_size(2097150L), b"\x3F\xFF\xFE")
  assert_eq(mkf_size(2097151L), b"\x10\x1F\xFF\xFF")
  assert_eq(mkf_size(2097152L), b"\x10\x20\x00\x00")
  assert_eq(
    mkf_el(0x63A2, Bytes::makei(127, fn(_i) { b'\x00' }))[:4].to_owned(),
    b"\x63\xA2\x40\x7F",
  )
  assert_eq(mkf_el(0x63A2, b"")[:3].to_owned(), b"\x63\xA2\x80")
  assert_eq(mkf_size_unknown(2), b"\x7F\xFF")
  assert_eq(mkf_size_padded(126L, 3), b"\x20\x00\x7E")
}

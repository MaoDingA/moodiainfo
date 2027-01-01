///|
// gxf.mbt — GXF（SMPTE ST 360:2009，pub.smpte.org 公开正文 st0360-2009_stable2016.txt）从容器到轨道：
// 按包头的声明长度逐包走（§6 Table 2：leader 00 00 00 00 01 / 类型 / 32 位大端包长含 16 字节头 / 保留 00 / 尾 E1 E2，包长为 4 的倍数），
// 只读包头 + map 整包（§7.1，≤ gxf_map_cap）+ UMF 整包（§7.3，≤ gxf_umf_cap）+ 每个媒体包的 16 字节 preamble（§7.4.2.1 Table 18）；
// 媒体载荷一个字节都不读，不扫同步字猜轨。轨只从 map 的轨描述段（§7.1.3）出；媒体包只用来数包 / 记场号 / 记首包的 MPEG 图长与音频有效样本，
// 以及核对轨号是否在 map 里。UMF（§7.3.2 Table 13 / 16）只取每段媒体描述里的轨类型 / 采样率 / 样本大小，按「同类型第几条」对应到 map 轨；
// 对应不唯一（数量或类型对不上）就不写、记标签。首末场来自材料段标签（Table 4：0x41 含 / 0x42 不含）。
// 条文行号：包长 4 的倍数 522；包头 704–720；材料段 780–864；轨描述 923–1090；UMF 1372–1500 / 1622–1700；媒体包 1901–2060；PCM LSB first 2160–2175。
// 时长：视频轨按最后一个媒体包的场号（帧编码用偶数场号）换成帧数除以帧率标签（Table 6 0x50）；容器时长按材料段首末场与视频帧率 / 隔行。
// 不读：UMF 用户数据、FLT、媒体载荷、MPEG 序列头（宽 720 这类只在载荷里，本单留空）；时间码轨没有起始值就留空。

///|
/// 包头 16 字节
let gxf_head_len : Int32 = 16

///|
/// 媒体包 preamble 16 字节（§7.4.2.1）
let gxf_preamble_len : Int32 = 16

///|
/// 视频轨首个媒体包载荷头的读取上限（MPEG-1/2 序列头 + 扩展 + 量化矩阵 < 400 字节）。
let gxf_media_head_cap : Int32 = 512

///|
/// map 整包最多读这么多（map 含材料名与轨描述，正常几百字节）
let gxf_map_cap : Int32 = 65536

///|
/// UMF 整包最多读这么多（§7.3.2 单包载荷 ≤ 32768 + preamble 5 + 包头 16）
let gxf_umf_cap : Int32 = 40000

///|
/// 走包总量上限：读次数 / 读字节数 / 包数
let gxf_max_reads : Int32 = 4096

///|
let gxf_max_bytes : Int64 = 4194304L

///|
let gxf_packet_cap : Int64 = 100000L

///|
/// §7.4.2.1.2：一个片段 1–48 条轨
let gxf_max_tracks : Int32 = 48

///|
/// 一条轨在 map 轨描述段里的记录（§7.1.3）
priv struct GxfTrack {
  number : Int32
  /// Table 5 媒体类型号（已去掉 0x80）
  media_type : Int32
  /// 0x4C 媒体文件名
  mut name : String?
  /// 0x50 帧率代码（INT32；-1 不适用 / -2 不可用）
  mut frame_rate_code : Int32?
  /// 0x51 每帧行数代码
  mut lines_code : Int32?
  /// 0x52 每帧场数代码
  mut fields_code : Int32?
  /// 0x4F MPEG 视频辅助串里的 Br（bit/s）、nl16（编码行数 / 16）、Cf（1 = 4:2:0、2 = 4:2:2）
  mut aux_br : Double?
  mut aux_nl16 : Int32?
  mut aux_cf : Int32?
  /// 0x4D 时间码轨的 8 字节辅助信息（Table 10）解出的起始时间码「HH:MM:SS:FF」与丢帧标志
  mut tc_start : String?
  mut tc_drop : Bool?
  /// 时字节 bit 6 彩帧标志
  mut tc_color : Bool?
  /// 媒体包计数与首 / 末场号（-1 = 无包）
  mut packets : Int64
  mut first_field : Int64
  mut last_field : Int64
  /// 视频轨首个媒体包的载荷头副本（≤ gxf_media_head_cap；MPEG 序列头 + 扩展用）
  mut head : Bytes?
  /// 1.6：MPEG-2 视频的图像头 GOP 扫描（首包头整段喂，之后每个媒体包只读 64 字节载荷头喂——I 帧包以序列头起头，
  /// 图像头在 +30；收口 / 坏即停；喂 = 拷出 → 推进 → 写回）
  mut gop : Mpeg2GopScan
  /// 首个媒体包的场信息：MPEG 视频取字节 1–3 = 图长；音频取首 / 末有效样本号（§7.4.2.1.4）
  mut picture_len : Int64
  mut first_valid_sample : Int64
  mut last_valid_sample : Int64
  /// 视频轨场号连续性：相邻包场号应按「每帧行数代码」步进（2 = 隔行 → 步 2；1 = 逐行 → 步 1）；漏场计 gaps、倒退计 order_bad、代码未知记 step_unknown
  mut gaps : Int64
  mut order_bad : Bool
  mut step_unknown : Bool
  /// 辅助信息：同现两种（冲突）/ 类型不符的辅助标签出现（不采用）/ 空名轨（辅助信息与版本一律忽略）
  mut aux_conflict : Bool
  mut aux_wrong : Bool
  mut null_name : Bool
}

///|
/// UMF 媒体描述（Table 16）里用到的字段
priv struct GxfUmfMedia {
  /// 轨信息两个字符，按流里的字节序（Table 15：UINT16「A0 encoded as 0x4130」是小端，内存里就是 30 41）：
  /// info_a = 类型内序号（0–9、A–V），info_b = 类型字母（A 音频 / M MPEG-2 SD / T 时间码 …）；gxf_tracks2 起，G 把两者读反了
  info_a : Char
  info_b : Char
  /// 轨类型（Table 16：1 Motion JPEG、2 音频、3 时间码、4 MPEG-2 SD、5 DV25、6 DV50、7 MPEG-2 HD、9 MPEG-1）
  track_type : Int64
  fields : Int64
  mark_in : Int64
  mark_out : Int64
  name : String?
  sampling_rate : Int64
  sample_size : Int64
}

///|
priv struct GxfLayout {
  mut reads : Int32
  mut bytes : Int64
  /// 包计数
  mut packets : Int64
  mut map_count : Int64
  mut umf_count : Int64
  mut flt_count : Int64
  mut media_count : Int64
  mut reserved_count : Int64
  mut eos_seen : Bool
  mut first_is_map : Bool
  /// 诊断
  mut truncated : Bool
  mut capped : Bool
  mut budget_out : Bool
  mut bad_header : Bool
  mut bad_header_at : Int64
  mut map_bad : Bool
  mut map_capped : Bool
  mut umf_capped : Bool
  mut track_dup : Bool
  mut track_over_48 : Bool
  mut media_unknown_track : Int64
  /// 值长为 0 的轨描述条目（证不出有效轨，拒）
  mut track_empty : Int64
  /// gxf_tracks2：map preamble 版本（低 5 位；-1 = 没读到 map）；多个 map 之间首场变 / 末场倒退 → map_conflict；
  /// 轨描述同号异值 → track_conflict、同值 → map_repeat；媒体包声明长 < 16 + 16 → bad_media_at（不取前缀）；EOS 声明长 ≠ 16 → eos_bad
  mut map_version : Int64
  mut map_conflict : Bool
  mut track_conflict : Bool
  mut map_repeat : Int64
  mut bad_media_at : Int64
  mut eos_bad : Bool
  /// UMF：Table 12 标志 > 3 → umf_bad_flag；分包（0 / 1 / 2）→ umf_split；Table 13 总长 / 偏移 / 段长 / 条数对不上 → umf_bad_layout；
  /// Table 15 同一轨信息两条 → umf_dup_track_info
  mut umf_split : Bool
  mut umf_bad_flag : Bool
  mut umf_bad_layout : Bool
  mut umf_dup_track_info : Bool
  umf_track_descs : Array[(Char, Char, Int64)]
  /// map
  tracks : Array[GxfTrack]
  mut material_name : String?
  mut material_first : Int64
  mut material_last : Int64
  mut material_mark_in : Int64
  mut material_mark_out : Int64
  /// UMF 载荷描述（-1 = 没读到）
  mut umf_version : Int64
  mut umf_tracks : Int64
  mut umf_segments : Int64
  umf_medias : Array[GxfUmfMedia]
}

///|
fn gxf_layout_default() -> GxfLayout {
  {
    reads: 0,
    bytes: 0L,
    packets: 0L,
    map_count: 0L,
    umf_count: 0L,
    flt_count: 0L,
    media_count: 0L,
    reserved_count: 0L,
    eos_seen: false,
    first_is_map: false,
    truncated: false,
    capped: false,
    budget_out: false,
    bad_header: false,
    bad_header_at: -1L,
    map_bad: false,
    map_capped: false,
    umf_capped: false,
    track_dup: false,
    track_over_48: false,
    media_unknown_track: 0L,
    track_empty: 0L,
    map_version: -1L,
    map_conflict: false,
    track_conflict: false,
    map_repeat: 0L,
    bad_media_at: -1L,
    eos_bad: false,
    umf_split: false,
    umf_bad_flag: false,
    umf_bad_layout: false,
    umf_dup_track_info: false,
    umf_track_descs: [],
    tracks: [],
    material_name: None,
    material_first: -1L,
    material_last: -1L,
    material_mark_in: -1L,
    material_mark_out: -1L,
    umf_version: -1L,
    umf_tracks: -1L,
    umf_segments: -1L,
    umf_medias: [],
  }
}

///|
fn gxf_u16(b : BytesView, at : Int32) -> Int64 {
  (b[at].to_int64() << 8) | b[at + 1].to_int64()
}

///|
fn gxf_u32(b : BytesView, at : Int32) -> Int64 {
  (b[at].to_int64() << 24) |
  (b[at + 1].to_int64() << 16) |
  (b[at + 2].to_int64() << 8) |
  b[at + 3].to_int64()
}

///|
/// INT32 大端有符号（标签 0x50–0x52）
fn gxf_i32(b : BytesView, at : Int32) -> Int32 {
  (b[at].to_int() << 24) |
  (b[at + 1].to_int() << 16) |
  (b[at + 2].to_int() << 8) |
  b[at + 3].to_int()
}

///|
/// UMF 全部小端（Table 13 / 15 / 16）
fn gxf_u32_le(b : BytesView, at : Int32) -> Int64 {
  b[at].to_int64() |
  (b[at + 1].to_int64() << 8) |
  (b[at + 2].to_int64() << 16) |
  (b[at + 3].to_int64() << 24)
}

///|
fn gxf_u16_le(b : BytesView, at : Int32) -> Int64 {
  b[at].to_int64() | (b[at + 1].to_int64() << 8)
}

///|
/// 在 `pos` 起精确读 `need` 字节：不拼窗、不预读；声明超文件记 truncated；触上限记 capped；
/// 预算尽记 budget_out；读空而预算未尽记 truncated；短读原样返回（不拼接）。
async fn gxf_read(
  r : &Reader,
  size : Int64,
  pos : Int64,
  need : Int32,
  layout : GxfLayout,
  budget : ProbeBudget,
) -> Bytes raise ReaderError {
  if pos < 0L || pos > size || need <= 0 {
    return b""
  }
  let need64 = need.to_int64()
  if pos + need64 > size {
    layout.truncated = true
    return b""
  }
  if layout.reads >= gxf_max_reads || layout.bytes >= gxf_max_bytes {
    layout.capped = true
    return b""
  }
  if need64 > gxf_max_bytes - layout.bytes {
    layout.capped = true
    return b""
  }
  let got = probe_read_window(r, pos, need, budget)
  layout.reads = layout.reads + 1
  layout.bytes = layout.bytes + got.length().to_int64()
  if got.length() < need {
    if budget.left > 0L {
      layout.truncated = true
    } else {
      layout.budget_out = true
    }
    return b""
  }
  got
}

///|
/// 包头（§6 Table 2）：leader 5 / 类型 1 / 包长 4（含头、≥ 16 且为 4 的倍数）/ 保留 4 / 尾 2；返回 (类型, 包长)，不合法返回 None
fn gxf_header(h : BytesView) -> (Int32, Int64)? {
  if h.length() < gxf_head_len {
    return None
  }
  for k in 0..<5 {
    if h[k] != (if k == 4 { 0x01 } else { 0x00 }) {
      return None
    }
  }
  let len = gxf_u32(h, 6)
  if len < 16L || len % 4L != 0L {
    return None
  }
  for k in 10..<14 {
    if h[k] != 0x00 {
      return None
    }
  }
  if h[14] != 0xE1 || h[15] != 0xE2 {
    return None
  }
  Some((h[5].to_int(), len))
}

///|
/// Table 5 媒体类型 → 分类
fn gxf_is_video(mt : Int32) -> Bool {
  match mt {
    3 | 4 | 11 | 12 | 13 | 14 | 15 | 16 | 20 | 22 | 23 => true
    _ => false
  }
}

///|
fn gxf_is_audio(mt : Int32) -> Bool {
  mt == 9 || mt == 10 || mt == 17 || mt == 18
}

///|
fn gxf_is_timecode(mt : Int32) -> Bool {
  mt == 7 || mt == 8 || mt == 24
}

///|
/// Table 5：媒体类型 → 编码名（只写规范点名的）
fn gxf_codec(mt : Int32) -> String? {
  match mt {
    3 | 4 => Some("mjpeg")
    11 | 12 | 20 => Some("mpeg2video")
    22 | 23 => Some("mpeg1video")
    13 | 14 | 15 | 16 => Some("dvvideo")
    9 => Some("pcm_s24le")
    10 => Some("pcm_s16le")
    17 => Some("ac3")
    18 => Some("non_pcm")
    _ => None
  }
}

///|
/// Table 6 0x50 帧率代码 → 精确有理数
fn gxf_frame_rate(code : Int32) -> Rational? {
  match code {
    1 => Rational::make(num=60L, den=1L)
    2 => Rational::make(num=60000L, den=1001L)
    3 => Rational::make(num=50L, den=1L)
    4 => Rational::make(num=30L, den=1L)
    5 => Rational::make(num=30000L, den=1001L)
    6 => Rational::make(num=25L, den=1L)
    7 => Rational::make(num=24L, den=1L)
    8 => Rational::make(num=24000L, den=1001L)
    _ => None
  }
}

///|
/// Rational 的分子 / 分母
fn gxf_ratio_parts(fr : Rational) -> (Int64, Int64) {
  (fr.num, fr.den)
}

///|
/// 十进制整数串（不带符号 / 指数）→ Int64；越界或非数字返回 None（本包不引 strconv，自己数）
fn gxf_parse_uint(s : String) -> Int64? {
  if s.length() == 0 || s.length() > 18 {
    return None
  }
  let mut v = 0L
  for c in s {
    let d = c.to_int() - 0x30
    if d < 0 || d > 9 {
      return None
    }
    v = v * 10L + d.to_int64()
  }
  Some(v)
}

///|
/// 十进制小数串「整数部分[.小数部分]」→ Double（Table 7 的 Br 由源按 64 位浮点写出；这里按十进制逐位累加，不接指数形式）
fn gxf_parse_decimal(s : String) -> Double? {
  if s.length() == 0 {
    return None
  }
  let (neg, body) = if s.has_prefix("-") {
    (true, s[1:].to_owned())
  } else {
    (false, s)
  }
  let dot = body.find(".")
  let (ip, fp) = match dot {
    Some(i) => (body[0:i].to_owned(), body[i + 1:].to_owned())
    None => (body, "")
  }
  guard gxf_parse_uint(ip) is Some(whole) else { return None }
  let mut frac = 0.0
  let mut scale = 0.1
  for c in fp {
    let d = c.to_int() - 0x30
    if d < 0 || d > 9 {
      return None
    }
    frac = frac + d.to_double() * scale
    scale = scale / 10.0
  }
  let v = whole.to_double() + frac
  Some(if neg { -v } else { v })
}

///|
/// 0x4F MPEG 视频辅助串（Table 7：「标识 空格 值 换行」，Br 是 64 位浮点）里取 Br / nl16 / Cf
fn gxf_parse_mpeg_aux(s : String, t : GxfTrack) -> Unit {
  for line in s.split("\n").to_array() {
    let l = line.to_owned()
    let sp = l.find(" ")
    guard sp is Some(i) else { continue }
    let key = l[0:i].to_owned()
    let val = l[i + 1:].trim().to_owned()
    if key == "Br" {
      match gxf_parse_decimal(val) {
        Some(d) => if d.is_finite() { t.aux_br = Some(d) }
        None => ()
      }
    } else if key == "nl16" {
      match gxf_parse_uint(val) {
        Some(n) => if n >= 0L && n <= 100000L { t.aux_nl16 = Some(n.to_int()) }
        None => ()
      }
    } else if key == "Cf" {
      match gxf_parse_uint(val) {
        Some(1L) => t.aux_cf = Some(1)
        Some(2L) => t.aux_cf = Some(2)
        _ => ()
      }
    }
  }
}

///|
/// Table 10 时间码轨的 8 字节辅助信息 → 起始时间码「HH:MM:SS:FF」与丢帧 / 彩帧标志。
/// 帧字节 = 十位 × 20 + 个位 × 2（必为偶数；帧号 = 值 / 2）；秒 / 分 / 时字节 = 十位 × 10 + 个位的**数值**（不是 BCD 半字节；
/// 首版按半字节解是误断，见 DEVIATION）；时字节只取低 5 位，bit 5 丢帧 / bit 6 彩帧 / bit 7 无效。
/// 非 8 字节、奇数帧值、帧 > 59、秒 / 分 > 59、时字节 bit 7 → 不写起始值。
fn gxf_parse_tc_aux(v : BytesView, t : GxfTrack) -> Unit {
  if v.length() < 8 {
    return
  }
  let fv = v[0].to_int()
  let seconds = v[1].to_int()
  let minutes = v[2].to_int()
  let hb = v[3].to_int()
  if (fv & 1) != 0 || fv / 20 > 5 || fv % 20 / 2 > 9 {
    return
  }
  if seconds > 59 || minutes > 59 {
    return
  }
  if (hb & 0x80) != 0 {
    return
  }
  let frames = fv / 2
  let hours = hb & 0x1F
  t.tc_drop = Some((hb & 0x20) != 0)
  t.tc_color = Some((hb & 0x40) != 0)
  t.tc_start = Some(
    (if hours < 10 { "0" } else { "" }) +
    hours.to_string() +
    ":" +
    (if minutes < 10 { "0" } else { "" }) +
    minutes.to_string() +
    ":" +
    (if seconds < 10 { "0" } else { "" }) +
    seconds.to_string() +
    ":" +
    (if frames < 10 { "0" } else { "" }) +
    frames.to_string(),
  )
}

///|
/// 材料段 / 轨描述段共用的「标签 1 + 长度 1 + 值」格式（§7.1.2.3）：逐条回调；越出段尾即停
fn gxf_each_tag(
  b : BytesView,
  start : Int32,
  stop : Int32,
  f : (Int32, BytesView) -> Unit,
) -> Bool {
  let mut at = start
  let mut ok = true
  while at < stop {
    if at + 2 > stop {
      ok = false
      break
    }
    let tag = b[at].to_int()
    let len = b[at + 1].to_int()
    let vs = at + 2
    if vs + len > stop {
      ok = false
      break
    }
    f(tag, b[vs:vs + len])
    at = vs + len
  }
  ok
}

///|
/// 材料段（Table 4）：0x40 名、0x41 首场（含）、0x42 末场（不含）、0x43 / 0x44 标记点
fn gxf_parse_material(
  b : BytesView,
  start : Int32,
  stop : Int32,
  layout : GxfLayout,
) -> Unit {
  let ok = gxf_each_tag(b, start, stop, fn(tag, v) {
    match tag {
      0x40 => layout.material_name = Some(gxf_c_string(v))
      // gxf_tracks2：多个 map 时首场不得变（§7.1.2「Subsequent map packets shall have an updated last field value」只说末场会更新），
      // 末场倒退也是冲突；取最终值但记 map_conflict（时长不按冲突描述给）
      0x41 =>
        if v.length() == 4 {
          let nv = gxf_u32(v, 0)
          if layout.material_first >= 0L && nv != layout.material_first {
            layout.map_conflict = true
          }
          layout.material_first = nv
        }
      0x42 =>
        if v.length() == 4 {
          let nv = gxf_u32(v, 0)
          if layout.material_last >= 0L && nv < layout.material_last {
            layout.map_conflict = true
          }
          layout.material_last = nv
        }
      0x43 => if v.length() == 4 { layout.material_mark_in = gxf_u32(v, 0) }
      0x44 => if v.length() == 4 { layout.material_mark_out = gxf_u32(v, 0) }
      _ => ()
    }
  })
  if !ok {
    layout.map_bad = true
  }
}

///|
/// NUL 结尾串（值长度含 NUL）；没有 NUL 就取整段；不可打印字节写「?」（名用）
fn gxf_c_string(v : BytesView) -> String {
  gxf_string(v, keep_newline=false)
}

///|
/// 同上，但保留换行（0x4F MPEG 辅助串按「标识 值\n」分行，Table 7）
fn gxf_aux_string(v : BytesView) -> String {
  gxf_string(v, keep_newline=true)
}

///|
fn gxf_string(v : BytesView, keep_newline~ : Bool) -> String {
  let sb = StringBuilder()
  for k in 0..<v.length() {
    let c = v[k].to_int()
    if c == 0 {
      break
    }
    if (c >= 0x20 && c < 0x7F) || (keep_newline && c == 0x0A) {
      sb.write_char(c.unsafe_to_char())
    } else {
      sb.write_char('?')
    }
  }
  sb.to_string()
}

///|
/// 轨描述段（§7.1.3）：媒体类型 + 0x80、轨号 + 0xC0、16 位值长；值里是标签。轨号重复只留第一条（记 track_dup）；超 48 条停（记 track_over_48）
fn gxf_parse_tracks(
  b : BytesView,
  start : Int32,
  stop : Int32,
  layout : GxfLayout,
) -> Unit {
  let mut at = start
  while at < stop {
    if at + 4 > stop {
      layout.map_bad = true
      break
    }
    let mt_byte = b[at].to_int()
    let id_byte = b[at + 1].to_int()
    if (mt_byte & 0x80) == 0 || (id_byte & 0xC0) != 0xC0 {
      layout.map_bad = true
      break
    }
    let mt = mt_byte & 0x7F
    let number = id_byte & 0x3F
    let vl = gxf_u16(b, at + 2).to_int()
    let vs = at + 4
    if vs + vl > stop {
      layout.map_bad = true
      break
    }
    if layout.tracks.length() >= gxf_max_tracks {
      layout.track_over_48 = true
      break
    }
    if vl == 0 {
      // 值长为 0：没有 0x4C、没有任何事实——「There shall be one entry ... for each track」说条目数对应轨数，
      // 但空名条款（1055–1058）说的是 0x4C 首字节 00，不是没有 0x4C；证不出有效轨，拒（计 empty_track）。
      // gxf_tracks1 首版把它当轨、又把旧 gxf_test:68 改成 1 轨是误断，见 DEVIATION
      layout.track_empty = layout.track_empty + 1L
      at = vs + vl
      continue
    }
    let t : GxfTrack = {
      number,
      media_type: mt,
      name: None,
      frame_rate_code: None,
      lines_code: None,
      fields_code: None,
      aux_br: None,
      aux_nl16: None,
      aux_cf: None,
      tc_start: None,
      tc_drop: None,
      tc_color: None,
      packets: 0L,
      gop: Mpeg2GopScan::new(),
      first_field: -1L,
      last_field: -1L,
      head: None,
      picture_len: -1L,
      first_valid_sample: -1L,
      last_valid_sample: -1L,
      gaps: 0L,
      order_bad: false,
      step_unknown: false,
      aux_conflict: false,
      aux_wrong: false,
      null_name: false,
    }
    // 先按出现顺序收齐（0x4C 可能出现在 0x4D / 0x4F 之后），再按条款决定采用哪些
    let names : Array[BytesView] = []
    let aux_d : Array[BytesView] = []
    let aux_o : Array[BytesView] = []
    let ok = gxf_each_tag(b, vs, vs + vl, fn(tag, v) {
      match tag {
        0x4C => names.push(v)
        0x4D => aux_d.push(v)
        0x4F => aux_o.push(v)
        0x50 => if v.length() == 4 { t.frame_rate_code = Some(gxf_i32(v, 0)) }
        0x51 => if v.length() == 4 { t.lines_code = Some(gxf_i32(v, 0)) }
        0x52 => if v.length() == 4 { t.fields_code = Some(gxf_i32(v, 0)) }
        _ => ()
      }
    })
    if !ok {
      layout.map_bad = true
    }
    // 空名（1055–1058）：0x4C 值首字节 00；这样的轨辅助信息与文件系统版本「shall be ignored by a receiver」，不论先后
    if names.length() > 0 && names[0].length() > 0 && names[0][0] == 0 {
      t.null_name = true
    } else if names.length() > 0 {
      t.name = Some(gxf_c_string(names[0]))
    }
    // 辅助信息类型（1060–1072）：MPEG 视频（11 / 12 / 20 / 22 / 23）只认 0x4F；其它类型只认 0x4D；同现记冲突，错类型不采用
    if !t.null_name {
      let mpeg_video = mt == 11 || mt == 12 || mt == 20 || mt == 22 || mt == 23
      // 「Only one form of auxiliary information ... shall be valid for any one track」：两种同现记冲突；
      // 只出现类型不符的那种记 aux_wrong（不采用）
      if aux_d.length() > 0 && aux_o.length() > 0 {
        t.aux_conflict = true
      } else if mpeg_video && aux_d.length() > 0 {
        t.aux_wrong = true
      } else if !mpeg_video && aux_o.length() > 0 {
        t.aux_wrong = true
      }
      if mpeg_video {
        if aux_o.length() > 0 {
          gxf_parse_mpeg_aux(gxf_aux_string(aux_o[0]), t)
        }
      } else if aux_d.length() > 0 && gxf_is_timecode(mt) {
        gxf_parse_tc_aux(aux_d[0], t)
      }
    }
    gxf_merge_track(t, layout)
    at = vs + vl
  }
}

///|
/// gxf_tracks2：把一个 map 里新解出的轨并进布局——首个 map 里同号 = track_dup（只留首条，G 口径不变）；
/// 后续 map 同号：描述全同 = map_repeat（只是重述），有异 = track_conflict（首条保留，时长不按冲突描述给）；新号追加
fn gxf_merge_track(t : GxfTrack, layout : GxfLayout) -> Unit {
  let mut existing : GxfTrack? = None
  for e in layout.tracks {
    if e.number == t.number {
      existing = Some(e)
    }
  }
  match existing {
    None => layout.tracks.push(t)
    Some(e) =>
      if layout.map_count <= 1L {
        layout.track_dup = true
      } else if gxf_track_desc_same(e, t) {
        layout.map_repeat = layout.map_repeat + 1L
      } else {
        layout.track_conflict = true
      }
  }
}

///|
/// 两条轨的描述字段（不含媒体包统计）是否全同
fn gxf_track_desc_same(a : GxfTrack, b : GxfTrack) -> Bool {
  a.media_type == b.media_type &&
  a.name == b.name &&
  a.frame_rate_code == b.frame_rate_code &&
  a.lines_code == b.lines_code &&
  a.fields_code == b.fields_code &&
  a.aux_br == b.aux_br &&
  a.aux_nl16 == b.aux_nl16 &&
  a.aux_cf == b.aux_cf &&
  a.tc_start == b.tc_start &&
  a.tc_drop == b.tc_drop &&
  a.tc_color == b.tc_color &&
  a.null_name == b.null_name
}

///|
/// map 整包（§7.1）：preamble（Table 3）、材料段长（16 位，不含自身）、轨描述段长；两段都按声明边界核（与 sniff 同口径）
fn gxf_parse_map(pkt : BytesView, layout : GxfLayout) -> Unit {
  if pkt.length() < 22 {
    layout.map_bad = true
    return
  }
  // gxf_tracks2：preamble（Table 3）每个 map 都核（sniff 只核过首个）：高 3 位为 1、字节 1 = FF；
  // 低 5 位是版本——本标准只描述 0，其它版本照认（sniff 同口径）但字段含义未证，记 map_version（时长不按未证字段给）
  let p0 = pkt[16].to_int()
  if (p0 & 0xE0) != 0xE0 || pkt[17] != 0xFF {
    layout.map_bad = true
    return
  }
  let ver = (p0 & 0x1F).to_int64()
  if layout.map_version < 0L {
    layout.map_version = ver
  } else if layout.map_version != ver {
    layout.map_conflict = true
  }
  let m = gxf_u16(pkt, 18).to_int()
  let t_at = 20 + m
  if t_at + 2 > pkt.length() {
    layout.map_bad = true
    return
  }
  let t_len = gxf_u16(pkt, t_at).to_int()
  if 22 + m + t_len > pkt.length() {
    layout.map_bad = true
    return
  }
  gxf_parse_material(pkt, 20, t_at, layout)
  gxf_parse_tracks(pkt, t_at + 2, t_at + 2 + t_len, layout)
}

///|
/// UMF 整包（§7.3.2）：preamble（Table 12：首末包标志 1 + 载荷长 4，大端）→ 载荷描述（Table 13，小端）→ 媒体描述（Table 16，小端，条目自带长度）。
/// 版本非 3 不用其媒体描述（记 umf_version）；gxf_tracks2 起偏移 / 总长 / 段长 / 条数对不上记 umf_bad_layout（不写媒体描述）、分包记 umf_split、
/// 标志 > 3 记 umf_bad_flag；另解 Table 15 轨描述（轨信息 + 段数）给采样率的唯一关联用。
fn gxf_parse_umf(pkt : BytesView, layout : GxfLayout) -> Unit {
  if pkt.length() < 21 {
    layout.umf_bad_layout = true
    return
  }
  // gxf_tracks2：Table 12 首末包标志 0 中间 / 1 首 / 2 末 / 3 唯一；> 3 无效。分包载荷（0 / 1 / 2）不拼、不解媒体描述，只记 umf_split
  let flag = pkt[16].to_int64()
  if flag > 3L {
    layout.umf_bad_flag = true
    return
  }
  if flag != 3L {
    layout.umf_split = true
    return
  }
  let payload_len = gxf_u32(pkt, 17)
  if 21L + payload_len > pkt.length().to_int64() || payload_len < 48L {
    layout.umf_bad_layout = true
    return
  }
  let total = gxf_u32_le(pkt, 21)
  let version = gxf_u32_le(pkt, 25)
  let ntracks = gxf_u32_le(pkt, 29)
  let td_off = gxf_u32_le(pkt, 33)
  let td_size = gxf_u32_le(pkt, 37)
  let nseg = gxf_u32_le(pkt, 41)
  let md_off = gxf_u32_le(pkt, 45)
  let md_size = gxf_u32_le(pkt, 49)
  layout.umf_version = version
  layout.umf_tracks = ntracks
  layout.umf_segments = nseg
  if version != 3L {
    return
  }
  // Table 13：总长 = 载荷长；轨描述 / 媒体描述两段都在载荷内；轨描述每条 4 字节、条数 = 轨数
  if total != payload_len ||
    td_off + td_size > payload_len ||
    md_off + md_size > payload_len ||
    td_size % 4L != 0L ||
    td_size / 4L != ntracks {
    layout.umf_bad_layout = true
    return
  }
  // Table 15 轨描述：轨信息（UINT16 小端：内存里先是类型内序号、再是类型字母）+ 本轨段数；同一轨信息出现两次 → 归属不唯一，记 umf_dup_track_info；
  // 元组按（类型字母, 类型内序号, 段数）存
  let td_at = 21 + td_off.to_int()
  let td_stop = td_at + td_size.to_int()
  let mut q = td_at
  while q + 4 <= td_stop {
    let num = pkt[q].to_char()
    let kind = pkt[q + 1].to_char()
    let segs = gxf_u16_le(pkt, q + 2)
    if layout.umf_track_descs.exists(fn(d) { d.0 == kind && d.1 == num }) {
      layout.umf_dup_track_info = true
    }
    layout.umf_track_descs.push((kind, num, segs))
    q = q + 4
  }
  // Table 16 媒体描述：条数须恰 = 声明的段数，每条自带长度须在段内（截断 / 多出都算布局坏）
  let mut at = 21 + md_off.to_int()
  let stop = 21 + (md_off + md_size).to_int()
  let mut n = 0L
  while n < nseg {
    if at + 2 > stop {
      layout.umf_bad_layout = true
      return
    }
    let len = gxf_u16_le(pkt, at).to_int()
    if len < 128 || at + len > stop {
      layout.umf_bad_layout = true
      return
    }
    let base = at + 2
    let info_a = pkt[base].to_char()
    let info_b = pkt[base + 1].to_char()
    // 条目内偏移（Table 16）：长 0 / 轨信息 2 / 序号 4 / 保留 6 / 场数 8 / 保留 12 / mark in 16 / mark out 20 / 名 24 / 类型 112 / 采样率 116 / 样本大小 120
    let fields = gxf_u32_le(pkt, base + 6)
    let mark_in = gxf_u32_le(pkt, base + 14)
    let mark_out = gxf_u32_le(pkt, base + 18)
    let name = gxf_c_string(pkt[base + 22:base + 110])
    let track_type = gxf_u32_le(pkt, base + 110)
    let rate = gxf_u32_le(pkt, base + 114)
    let sample_size = gxf_u32_le(pkt, base + 118)
    layout.umf_medias.push({
      info_a,
      info_b,
      track_type,
      fields,
      mark_in,
      mark_out,
      name: Some(name),
      sampling_rate: rate,
      sample_size,
    })
    at = at + len
    n = n + 1L
  }
}

///|
/// 媒体包 preamble（Table 18）：类型 / 轨号 / 场号（32 位）/ 场信息 4 / 时间线场号（32 位）/ flags / 保留
fn gxf_observe_media(p : BytesView, layout : GxfLayout) -> Unit {
  if p.length() < gxf_preamble_len {
    return
  }
  let mt = p[0].to_int()
  let number = p[1].to_int()
  let field = gxf_u32(p, 2)
  let mut found : GxfTrack? = None
  for t in layout.tracks {
    if t.number == number {
      found = Some(t)
    }
  }
  match found {
    None => layout.media_unknown_track = layout.media_unknown_track + 1L
    Some(t) => {
      if t.media_type != mt {
        layout.media_unknown_track = layout.media_unknown_track + 1L
        return
      }
      t.packets = t.packets + 1L
      // 连续性先按上一包的末场号判，再更新首 / 末场号（§7.4.2.1.3：帧编码用偶数场号 / 逐行每帧 1 场）
      if gxf_is_video(t.media_type) && t.packets > 1L {
        let step = match t.fields_code {
          Some(2) => 2L
          Some(1) => 1L
          _ => -1L
        }
        if step < 0L {
          t.step_unknown = true
        } else if field != t.last_field + step {
          t.gaps = t.gaps + 1L
        }
        if field <= t.last_field {
          t.order_bad = true
        }
      }
      if t.first_field < 0L || field < t.first_field {
        t.first_field = field
      }
      if field > t.last_field {
        t.last_field = field
      }
      if t.packets == 1L {
        if gxf_is_video(t.media_type) {
          t.picture_len = (p[7].to_int64() << 16) |
            (p[8].to_int64() << 8) |
            p[9].to_int64()
        } else if gxf_is_audio(t.media_type) {
          t.first_valid_sample = (p[6].to_int64() << 8) | p[7].to_int64()
          t.last_valid_sample = (p[8].to_int64() << 8) | p[9].to_int64()
        }
      }
    }
  }
}

///|
/// 逐包走：只读包头；map / UMF 整包各一次；媒体包只读 preamble；FLT / 保留类型按声明长度跳；EOS 后停。
async fn gxf_walk(
  r : &Reader,
  size : Int64,
  head : Bytes,
  layout : GxfLayout,
  budget : ProbeBudget,
) -> Unit raise ReaderError {
  // 头窗里已有的包头直接切出来用，不读
  let head_len = head.length().to_int64()
  let mut pos = 0L
  let mut first = true
  while pos + 16L <= size {
    if layout.packets >= gxf_packet_cap {
      layout.capped = true
      break
    }
    let h : Bytes = if pos + 16L <= head_len {
      head[pos.to_int():(pos + 16L).to_int()].to_owned()
    } else {
      gxf_read(r, size, pos, gxf_head_len, layout, budget)
    }
    if h.length() < gxf_head_len {
      break
    }
    guard gxf_header(h) is Some((ptype, len)) else {
      layout.bad_header = true
      layout.bad_header_at = pos
      break
    }
    if pos + len > size {
      // 声明超文件：尾截断，不按声明读
      layout.truncated = true
      break
    }
    if first {
      layout.first_is_map = ptype == 0xBC
      first = false
    }
    layout.packets = layout.packets + 1L
    if ptype == 0xBC {
      layout.map_count = layout.map_count + 1L
      let want = if len > gxf_map_cap.to_int64() {
        gxf_map_cap
      } else {
        len.to_int()
      }
      if len > gxf_map_cap.to_int64() {
        layout.map_capped = true
      }
      let pkt = if pos + want.to_int64() <= head_len {
        head[pos.to_int():(pos + want.to_int64()).to_int()].to_owned()
      } else {
        gxf_read(r, size, pos, want, layout, budget)
      }
      if pkt.length() >= 22 {
        gxf_parse_map(pkt, layout)
      } else {
        layout.map_bad = true
      }
    } else if ptype == 0xFD {
      layout.umf_count = layout.umf_count + 1L
      let want = if len > gxf_umf_cap.to_int64() {
        gxf_umf_cap
      } else {
        len.to_int()
      }
      if len > gxf_umf_cap.to_int64() {
        layout.umf_capped = true
      }
      let pkt = if pos + want.to_int64() <= head_len {
        head[pos.to_int():(pos + want.to_int64()).to_int()].to_owned()
      } else {
        gxf_read(r, size, pos, want, layout, budget)
      }
      gxf_parse_umf(pkt, layout)
    } else if ptype == 0xBF {
      // gxf_tracks2：§7.4.2.1「The media preamble shall always be 16 bytes in length」——声明长 < 16 + 16 的媒体包
      // 根本装不下前缀，不取（旧实现在头窗内会切到下一包的头当本包前缀，窗外会读到下一包）；记 bad_media@pos 并停，流按不完整算
      if len < 32L {
        layout.bad_media_at = pos
        break
      }
      layout.media_count = layout.media_count + 1L
      let p : Bytes = if pos + 32L <= head_len {
        head[pos.to_int():(pos + 32L).to_int()].to_owned()
      } else {
        gxf_read(r, size, pos + 16L, gxf_preamble_len, layout, budget)
      }
      gxf_observe_media(if p.length() >= 32 { p[16:] } else { p }, layout)
      // 视频轨的首个媒体包：载荷头（preamble 之后）读一份有界副本，给 MPEG 序列头（宽高 / 档位 / 级别 / 位深 / 逐行）
      //（头窗内 p = 包头 + preamble，窗外 p = 仅 preamble）
      let pre_at : Int64 = if p.length() >= 32 { 16L } else { 0L }
      if p.length().to_int64() >= pre_at + 16L && len > 32L {
        let number = p[pre_at.to_int() + 1].to_int()
        for t in layout.tracks {
          if t.number == number &&
            gxf_is_video(t.media_type) &&
            t.packets == 1L &&
            t.head is None {
            let avail = len - 32L
            let want : Int64 = if avail < gxf_media_head_cap.to_int64() {
              avail
            } else {
              gxf_media_head_cap.to_int64()
            }
            t.head = Some(
              gxf_read(
                r,
                size,
                pos + 32L,
                probe_clamp(gxf_media_head_cap, want),
                layout,
                budget,
              ),
            )
            // 1.6：MPEG-1/2 视频轨（§7.4：一个媒体包一幅图像 / 一场）首包头整段喂给 GOP 扫描
            match t.head {
              Some(h) =>
                if mpeg2_video_head(Some(h)) {
                  let g = t.gop
                  g.feed(h)
                  t.gop = g
                }
              None => ()
            }
          } else if t.gop.active() &&
            mpeg2_video_head(t.head) &&
            len >= 38L &&
            t.gop.fed < mpeg2_gop_max_bytes {
            // 之后每个媒体包只读 preamble 后的 64 字节（I 帧包以序列头起头，图像头在 +30），不足 6 字节按截断停扫
            let h6 = gxf_read(
              r,
              size,
              pos + 32L,
              probe_clamp(mpeg2_gop_head_window, len - 32L),
              layout,
              budget,
            )
            let g = t.gop
            if h6.length() < 6 {
              g.bad = true
              g.done = true
            } else {
              g.feed(h6)
            }
            t.gop = g
          }
        }
      }
    } else if ptype == 0xFC {
      layout.flt_count = layout.flt_count + 1L
    } else if ptype == 0xFB {
      // §7.5「The end-of-stream (EOS) packet consists of a header only」：声明长须恰 16，带载荷的 EOS 记 eos_bad（不完整）
      layout.eos_seen = true
      if len != 16L {
        layout.eos_bad = true
      }
      break
    } else {
      // 保留类型 FA / FE / FF 与未定义：按声明长度跳过，不计轨
      layout.reserved_count = layout.reserved_count + 1L
    }
    pos = pos + len
  }
}

///|
/// UMF 媒体描述 ↔ map 轨（gxf_tracks2 重写，G 按「同类型第几条」配对——条数相同证明不了归属）：
/// 只按能证明的唯一关联赋值——map 音轨在音频轨里排第 k → Table 15 轨信息「A」+ 类型内序号（0–9、A–V）恰一条、段数 s →
/// Table 16 里轨信息相同的媒体描述恰 s 条、全是音频类型（2）、媒体名全等于该轨 0x4C 名（名空 / 不等 = 没有归属证据）且采样率一致、
/// 采样率 > 0 且 ≤ 2^31 − 1（窄化）；任一环对不上就留空，不猜。UMF 坏布局 / 分包 / 无效标志 / Table 15 重复也留空。
fn gxf_umf_audio_rate(layout : GxfLayout, track : GxfTrack) -> Int64? {
  match gxf_umf_audio_media(layout, track) {
    None => None
    Some(m) => Some(m.sampling_rate)
  }
}

///|
/// 同一匹配规则下的那条 UMF 媒体描述（恰一条才给；多段 → None）。
fn gxf_umf_audio_media(layout : GxfLayout, track : GxfTrack) -> GxfUmfMedia? {
  // 轨描述本身在多个 map 之间冲突（改名 / 改类型）时，名这一环的证据也不可信了
  if layout.umf_bad_flag ||
    layout.umf_bad_layout ||
    layout.umf_dup_track_info ||
    layout.umf_split ||
    layout.track_conflict {
    return None
  }
  guard track.name is Some(tname) else { return None }
  if tname.length() == 0 {
    return None
  }
  let audios = layout.tracks.filter(fn(t) { gxf_is_audio(t.media_type) })
  let mut idx = -1
  for i in 0..<audios.length() {
    if audios[i].number == track.number {
      idx = i
    }
  }
  if idx < 0 || idx >= 32 {
    return None
  }
  let lc = gxf_umf_logical_char(idx)
  let descs : Array[Int64] = []
  for d in layout.umf_track_descs {
    if d.0 == 'A' && d.1 == lc {
      descs.push(d.2)
    }
  }
  if descs.length() != 1 {
    return None
  }
  let medias : Array[GxfUmfMedia] = []
  for m in layout.umf_medias {
    if m.info_b == 'A' && m.info_a == lc {
      medias.push(m)
    }
  }
  if medias.length() == 0 || medias.length().to_int64() != descs[0] {
    return None
  }
  // 多段媒体的 mark in/out 之间的关系证不出（段间是否连着），只在恰一段时给
  if medias.length() != 1 {
    return None
  }
  for m in medias {
    let same_name = match m.name {
      Some(n) => n == tname
      None => false
    }
    if m.track_type != 2L ||
      !same_name ||
      m.sampling_rate != medias[0].sampling_rate {
      return None
    }
  }
  let rate = medias[0].sampling_rate
  if rate <= 0L || rate > 0x7FFFFFFFL {
    return None
  }
  Some(medias[0])
}

///|
/// Table 15 轨类型内序号的字符：0–9 → '0'..'9'，10–31 → 'A'..'V'（与 Table 5 的轨号写法同一套字母表）
fn gxf_umf_logical_char(idx : Int32) -> Char {
  "0123456789ABCDEFGHIJKLMNOPQRSTUV"[idx].to_char().unwrap()
}

///|
fn gxf_scan_tag(layout : GxfLayout) -> String {
  let parts : Array[String] = []
  parts.push(
    "map " +
    layout.map_count.to_string() +
    ", flt " +
    layout.flt_count.to_string() +
    ", umf " +
    layout.umf_count.to_string() +
    ", media " +
    layout.media_count.to_string() +
    ", reserved " +
    layout.reserved_count.to_string() +
    ", eos " +
    (if layout.eos_seen { "1" } else { "0" }) +
    ", packets " +
    layout.packets.to_string(),
  )
  if !layout.first_is_map {
    parts.push("first_not_map")
  }
  if layout.bad_header {
    parts.push("bad_header@" + layout.bad_header_at.to_string())
  }
  if layout.truncated {
    parts.push("truncated")
  }
  if layout.capped {
    parts.push("capped")
  }
  if layout.budget_out {
    parts.push("budget_out")
  }
  if layout.map_bad {
    parts.push("map_bad")
  }
  if layout.map_capped {
    parts.push("map_capped")
  }
  if layout.umf_capped {
    parts.push("umf_capped")
  }
  if layout.track_dup {
    parts.push("track_dup")
  }
  if layout.track_over_48 {
    parts.push("track_over_48")
  }
  if layout.media_unknown_track > 0L {
    parts.push("media_unknown_track " + layout.media_unknown_track.to_string())
  }
  if layout.track_empty > 0L {
    parts.push("empty_track " + layout.track_empty.to_string())
  }
  // gxf_tracks2 诊断
  if layout.map_version > 0L {
    parts.push("map_version " + layout.map_version.to_string())
  }
  if layout.map_conflict {
    parts.push("map_conflict")
  }
  if layout.track_conflict {
    parts.push("track_conflict")
  }
  if layout.map_repeat > 0L {
    parts.push("map_repeat " + layout.map_repeat.to_string())
  }
  if layout.bad_media_at >= 0L {
    parts.push("bad_media@" + layout.bad_media_at.to_string())
  }
  if layout.eos_bad {
    parts.push("eos_bad")
  }
  if layout.umf_split {
    parts.push("umf_split")
  }
  if layout.umf_bad_flag {
    parts.push("umf_bad_flag")
  }
  if layout.umf_bad_layout {
    parts.push("umf_bad_layout")
  }
  if layout.umf_dup_track_info {
    parts.push("umf_dup_track_info")
  }
  parts.join(", ")
}

///|
/// 流是否完整走到 EOS 且没有任何中止 / 坏包：截断（声明超文件 / 短读）、坏包头、读量上限、预算尽、map 坏都算不完整
fn gxf_complete(layout : GxfLayout) -> Bool {
  // gxf_tracks2：另加——首包是 map、map 版本 0（其它版本字段含义未证）、无 map / 轨描述冲突、无声明长不足的媒体包、EOS 无载荷、
  // 轨描述不超上限、没有 map 未描述 / 类型不符的媒体（有 = 流里有描述之外的媒体，覆盖再齐也不是对整条材料的完整描述）
  layout.eos_seen &&
  !layout.truncated &&
  !layout.capped &&
  !layout.budget_out &&
  !layout.bad_header &&
  !layout.map_bad &&
  layout.first_is_map &&
  layout.map_version == 0L &&
  !layout.map_conflict &&
  !layout.track_conflict &&
  !layout.track_over_48 &&
  layout.bad_media_at < 0L &&
  !layout.eos_bad &&
  layout.media_unknown_track == 0L
}

///|
/// 每帧场数（Table 6 0x52：1 逐行 = 1 场、2 隔行 = 2 场）；未知 -1
fn gxf_fields_per_frame(t : GxfTrack) -> Int64 {
  match t.fields_code {
    Some(1) => 1L
    Some(2) => 2L
    _ => -1L
  }
}

///|
/// 视频轨时长只在可证时给（§7.4.2.1.3 帧编码用偶数场号；§7.1.2.3 Table 4 末场不含）：
/// 流完整（EOS、无截断 / 坏包 / 上限 / map 坏）、帧率与每帧场数已知、媒体包从材料首场起、相邻包场号连续无漏无倒退、
/// 末场 + 每帧场数 恰等于材料末场——否则把已读前缀当时长就是猜，留空。
fn gxf_video_duration(t : GxfTrack, layout : GxfLayout) -> Duration? {
  let frames = match gxf_video_frames(t, layout) {
    None => return None
    Some(v) => v
  }
  guard t.frame_rate_code is Some(code) else { return None }
  guard gxf_frame_rate(code) is Some(fr) else { return None }
  let (num, den) = gxf_ratio_parts(fr)
  if num <= 0L || den <= 0L {
    return None
  }
  if frames > 9223372036854775807L / den {
    return None
  }
  Duration::make(units=frames * den, timescale=num)
}

///|
/// 音频轨源时长：恰一段 UMF 媒体描述、mark out > mark in、容器时长成立（场钟已证）时，按材料场钟换算 mark in → mark out。
fn gxf_audio_duration(layout : GxfLayout, t : GxfTrack) -> Duration? {
  let m = match gxf_umf_audio_media(layout, t) {
    None => return None
    Some(v) => v
  }
  if m.mark_out <= m.mark_in ||
    layout.material_first < 0L ||
    layout.material_last <= layout.material_first {
    return None
  }
  let videos = layout.tracks.filter(fn(x) { gxf_is_video(x.media_type) })
  if videos.length() != 1 {
    return None
  }
  let v = videos[0]
  if gxf_video_duration(v, layout) is None {
    return None
  }
  let per = gxf_fields_per_frame(v)
  guard per > 0L else { return None }
  guard v.frame_rate_code is Some(code) else { return None }
  guard gxf_frame_rate(code) is Some(fr) else { return None }
  let (num, den) = gxf_ratio_parts(fr)
  if num <= 0L || den <= 0L {
    return None
  }
  let fields = m.mark_out - m.mark_in
  // 单位场数 × den、时基 num × per：先比后乘
  if fields > 9223372036854775807L / den || num > 9223372036854775807L / per {
    return None
  }
  Duration::make(units=fields * den, timescale=num * per)
}

///|
/// 视频轨的帧数（与源时长同一证据）：扫完整、恰一条视频轨、媒体包场号连续且首末场与材料对上、每帧场数已知，
/// 帧数 =（末场 − 首场）÷ 每帧场数 + 1；任一不满足 → None。
fn gxf_video_frames(t : GxfTrack, layout : GxfLayout) -> Int64? {
  if !gxf_complete(layout) {
    return None
  }
  // 多视频时钟：哪一条的场号是材料时间线证不出，每条都不给
  let videos = layout.tracks.filter(fn(x) { gxf_is_video(x.media_type) })
  if videos.length() != 1 {
    return None
  }
  if t.packets == 0L || t.gaps > 0L || t.order_bad || t.step_unknown {
    return None
  }
  // 帧率代码必须有效（场号连续性按它证）
  guard t.frame_rate_code is Some(code) else { return None }
  guard gxf_frame_rate(code) is Some(_) else { return None }
  let per = gxf_fields_per_frame(t)
  if per < 0L {
    return None
  }
  if layout.material_first < 0L || t.first_field != layout.material_first {
    return None
  }
  if t.last_field % per != 0L || t.last_field + per != layout.material_last {
    return None
  }
  // 帧数按材料首场起算（首场已核等于材料首场）
  Some((t.last_field - t.first_field) / per + 1L)
}

///|
/// 每条轨的媒体包证据（包数 / 首末场号 / 首包的图长或有效样本 / 行数代码），进标签
fn gxf_track_tag(t : GxfTrack) -> Tag {
  let parts : Array[String] = []
  parts.push("media_type " + t.media_type.to_string())
  parts.push("packets " + t.packets.to_string())
  if t.first_field >= 0L {
    parts.push("first_field " + t.first_field.to_string())
    parts.push("last_field " + t.last_field.to_string())
  }
  if gxf_is_video(t.media_type) {
    parts.push(
      "lines_code " +
      (match t.lines_code {
        Some(c) => c.to_string()
        None => "-"
      }),
    )
    if t.picture_len >= 0L {
      parts.push("picture_len " + t.picture_len.to_string())
    }
  }
  if gxf_is_audio(t.media_type) && t.first_valid_sample >= 0L {
    parts.push(
      "valid_samples " +
      t.first_valid_sample.to_string() +
      ".." +
      t.last_valid_sample.to_string(),
    )
  }
  if t.null_name {
    parts.push("null_name")
  }
  if t.aux_conflict {
    parts.push("aux_conflict")
  }
  if t.aux_wrong {
    parts.push("aux_wrong_type")
  }
  if t.gaps > 0L {
    parts.push("gaps " + t.gaps.to_string())
  }
  if t.order_bad {
    parts.push("order_bad")
  }
  if t.step_unknown {
    parts.push("step_unknown")
  }
  { key: "track_" + t.number.to_string(), value: parts.join(", "), }
}

///|
fn gxf_report(
  container~ : Container,
  file_size~ : Int64,
  layout : GxfLayout,
) -> Report {
  let tracks : Array[Track] = []
  let tags : Array[Tag] = []
  for t in layout.tracks {
    let codec_id = "media_type " + t.media_type.to_string()
    tags.push(gxf_track_tag(t))
    if gxf_is_video(t.media_type) {
      let fr = match t.frame_rate_code {
        Some(c) => gxf_frame_rate(c)
        None => None
      }
      let height = match t.aux_nl16 {
        Some(n) => n * 16
        None => 0
      }
      let chroma = match t.aux_cf {
        Some(1) => Some(Yuv420)
        Some(2) => Some(Yuv422)
        _ => None
      }
      let bitrate = match t.aux_br {
        Some(d) =>
          if d > 0.0 && d.is_finite() {
            Some(d.to_int64())
          } else {
            None
          }
        None => None
      }
      // 首个媒体包载荷头的 MPEG-1/2 序列头 + 扩展（mpeg_video_probe.mbt 的 m12_facts）：宽高 / 位深 / 色度 / 逐行 / 档位 / 级别。
      // 高度与 map 辅助信息的行数代码同现且不同 → 留空；色度 / 扫描类型以序列头为准（场数代码是容器时间线的每帧场数，
      // PAL 50 场 / 秒不等于隔行扫描），没有序列头才回退到 map
      let seq = match t.head {
        Some(h) => m12_facts(h)
        None => None
      }
      let seq_width = match seq {
        Some(v) if v.width > 0 => Some(v.width)
        _ => None
      }
      let seq_height = match seq {
        Some(v) if v.height > 0 => Some(v.height)
        _ => None
      }
      let width : Int32 = match seq_width {
        Some(w) => w
        None => 0
      }
      let height2 : Int32 = match (seq_height, height) {
        (Some(sh), ah) if ah > 0 && ah != sh => 0
        (Some(sh), _) => sh
        (None, ah) => ah
      }
      let chroma2 = match seq {
        Some(v) if v.chroma_subsampling is Some(_) => v.chroma_subsampling
        _ => chroma
      }
      let map_interlaced : Bool? = match t.fields_code {
        Some(1) => Some(false)
        Some(2) => Some(true)
        _ => None
      }
      let interlaced = match seq {
        Some(v) if v.interlaced is Some(_) => v.interlaced
        _ => map_interlaced
      }
      // 采样计时：媒体包覆盖证出的帧数（与源时长同一证据，gxf_video_frames）；一元素一帧、间隔 = 帧率分之一
      let sampling = match (gxf_video_frames(t, layout), fr) {
        (Some(frames), Some(f)) if frames > 0L =>
          match Duration::make(units=f.den, timescale=f.num) {
            None => None
            Some(last) =>
              Some({
                samples: Some(frames),
                constant_interval: Some(true),
                last_interval: Some(last),
              })
          }
        _ => None
      }
      tracks.push(
        Track::Video({
          id: t.number,
          codec: gxf_codec(t.media_type),
          codec_id: Some(codec_id),
          title: t.name,
          language: None,
          duration: gxf_video_duration(t, layout),
          playback_duration: None,
          bitrate,
          width,
          height: height2,
          frame_rate: fr,
          bit_depth: match seq {
            Some(v) =>
              match v.bit_depth {
                Some(d) if d > 0 => Some(d.to_int())
                _ => None
              }
            None => None
          },
          chroma_subsampling: chroma2,
          color: None,
          static_hdr: None,
          rotation: None,
          interlaced,
          // mp4_timing1：0.5 起视频轨多一个可选键；GXF 没有采样表 → None
          sampling,
          profile: match seq {
            Some(v) => v.profile
            None => None
          },
          level: match seq {
            Some(v) => v.level
            None => None
          },
          tier: None,
          created: None,
          modified: None,
          ref_frames: None,
          matrix_default: match seq {
            Some(v) => v.matrix_default
            None => None
          },
          // 1.4：首个 GOP 头（同一 m12_facts 解析）
          mpeg2_gop_timecode: match seq {
            Some(v) => v.mpeg2_gop_timecode
            None => None
          },
          mpeg2_first_gop_closed: match seq {
            Some(v) => v.mpeg2_first_gop_closed
            None => None
          },
          // 1.5：VBV 缓冲区大小（同一 m12_facts 解析）
          vbv_buffer_size: match seq {
            Some(v) => v.vbv_buffer_size
            None => None
          },
          // 1.6：图像头 GOP 长度与 B 帧标志（逐媒体包 6 字节头扫描；没收口 / 坏 → None）
          mpeg2_gop_length: t.gop.length(),
          mpeg2_b_frames: t.gop.b_frames(),
          alternate_group: None,
          stream_size: None,
          default: None,
          cabac: None,
          forced: None,
          bitrate_mode: None,
          stored_width: None,
          stored_height: None,
          mxf_wrapping: None,
          first_packet_order: None,
        }),
      )
    } else if gxf_is_audio(t.media_type) {
      let bit_depth : Int32? = match t.media_type {
        9 => Some(24)
        10 => Some(16)
        17 => Some(16)
        18 => Some(24)
        _ => None
      }
      let channels : Int32? = match t.media_type {
        9 | 10 => Some(1)
        _ => None
      }
      let rate = gxf_umf_audio_rate(layout, t)
      // 源时长：UMF 媒体描述的 mark in/out 是材料时间线的场数，按已证实的场钟（容器时长成立 = 恰一条视频轨且媒体包覆盖
      // 与材料对上）换算；恰一段媒体才给。PCM 码率 = 采样率 × 声道 × 位深（声明常量；先比后乘）
      let audio_duration = gxf_audio_duration(layout, t)
      let pcm_bitrate : Int64? = match (rate, channels, bit_depth) {
        (Some(rt), Some(ch), Some(bd)) if rt > 0L && ch > 0 && bd > 0 =>
          if rt <= 9223372036854775807L / (ch.to_int64() * bd.to_int64()) {
            Some(rt * ch.to_int64() * bd.to_int64())
          } else {
            None
          }
        _ => None
      }
      tracks.push(
        Track::Audio({
          id: t.number,
          codec: gxf_codec(t.media_type),
          codec_id: Some(codec_id),
          title: t.name,
          language: None,
          duration: audio_duration,
          playback_duration: None,
          bitrate: pcm_bitrate,
          channels,
          sample_rate: match rate {
            Some(v) => Some(v.to_int())
            None => None
          },
          bit_depth,
          // 每声道源采样数：GXF 不给（不推）
          samples: None,
          created: None,
          modified: None,
          ac3_acmod: None,
          ac3_lfeon: None,
          ac3_bsid: None,
          mp3_version: None,
          mp3_layer: None,
          aac_profile: None,
          samples_per_frame: None,
          block_align: None,
          default: None,
          alternate_group: None,
          stream_size: None,
          aac_object_type: None,
          sbr: None,
          bitrate_mode: None,
          encoder: None,
          ac3_service_kind: None,
          mxf_wrapping: None,
          first_packet_order: None,
        }),
      )
    } else if gxf_is_timecode(t.media_type) {
      // 1.4（值变化）：GXF 的时间码轨本就是时间码 Data Definition（media_type 8 等），此前归到 data 轨是分类错误；
      // 现按 timecode 轨报（kind 枚举值早已存在）。旧 Data 轨的 handler 串 "GXF time code track" 不再输出
      //（TimecodeTrack 没有 handler 字段；起始时间码 / 丢帧 / 包数仍走 timecode_N_* 标签，见下）
      tracks.push(
        Track::Timecode({
          id: t.number,
          codec: Some("timecode"),
          codec_id: Some(codec_id),
          title: t.name,
          language: None,
          duration: None,
          playback_duration: None,
          bitrate: None,
          start_frame: None,
          timescale: None,
          frame_duration: None,
          frame_count: None,
          flags: None,
          mxf: None,
          created: None,
          modified: None,
        }),
      )
      if t.tc_start is Some(tc) {
        tags.push({
          key: "timecode_" + t.number.to_string() + "_start",
          value: tc +
          (if t.tc_drop == Some(true) { " (drop frame)" } else { "" }) +
          (if t.tc_color == Some(true) { " (color frame)" } else { "" }),
        })
      }
      if t.packets == 0L {
        tags.push({
          key: "timecode_" + t.number.to_string() + "_packets",
          value: "0",
        })
      }
    } else {
      // Table 5 保留（19 / 21）与未定义：接收器应忽略，不出轨，记一笔
      tags.push({
        key: "reserved_track_" + t.number.to_string(),
        value: "media_type " + t.media_type.to_string(),
      })
    }
  }
  // 容器时长 = 材料段首场（含）/ 末场（不含）换算，只在恰有一条视频轨、且该轨的媒体包覆盖被证（gxf_video_duration 有值）时给；
  // 多视频时钟、无视频轨、覆盖对不上一律留空，不按第一条视频猜
  let mut duration : Duration? = None
  if layout.material_first >= 0L && layout.material_last > layout.material_first {
    let videos = layout.tracks.filter(fn(t) { gxf_is_video(t.media_type) })
    if videos.length() == 1 {
      let v = videos[0]
      let per = gxf_fields_per_frame(v)
      let fr_opt = match v.frame_rate_code {
        Some(c) => gxf_frame_rate(c)
        None => None
      }
      match fr_opt {
        Some(fr) =>
          if gxf_video_duration(v, layout) is Some(_) && per > 0L {
            let (num, den) = gxf_ratio_parts(fr)
            let fields = layout.material_last - layout.material_first
            duration = Duration::make(units=fields * den, timescale=num * per)
          }
        None => ()
      }
    }
  }
  if layout.material_first >= 0L || layout.material_last >= 0L {
    let name_part = match layout.material_name {
      Some(n) => ", name " + n
      None => ""
    }
    tags.push({
      key: "material",
      value: "first_field " +
      layout.material_first.to_string() +
      ", last_field " +
      layout.material_last.to_string() +
      ", mark_in " +
      layout.material_mark_in.to_string() +
      ", mark_out " +
      layout.material_mark_out.to_string() +
      name_part,
    })
  }
  if layout.umf_version >= 0L {
    tags.push({
      key: "umf",
      value: "version " +
      layout.umf_version.to_string() +
      ", tracks " +
      layout.umf_tracks.to_string() +
      ", segments " +
      layout.umf_segments.to_string(),
    })
    // 每条媒体描述（Table 16）原值进标签；轨信息两个字符按 Table 15
    for i in 0..<layout.umf_medias.length() {
      let m = layout.umf_medias[i]
      let name_part = match m.name {
        Some(n) => ", name " + n
        None => ""
      }
      tags.push({
        key: "umf_media_" + i.to_string(),
        value: "track " +
        m.info_a.to_string() +
        m.info_b.to_string() +
        ", type " +
        m.track_type.to_string() +
        ", rate " +
        m.sampling_rate.to_string() +
        ", size " +
        m.sample_size.to_string() +
        ", fields " +
        m.fields.to_string() +
        ", mark " +
        m.mark_in.to_string() +
        ".." +
        m.mark_out.to_string() +
        name_part,
      })
    }
  }
  tags.push({ key: "packet_scan", value: gxf_scan_tag(layout), })
  Report::{
    container,
    file_size,
    duration,
    // 总码率沿用 ISO / WAV 的口径：整个文件 × 8 ÷ 容器时长（时长已证才有）
    bitrate: iso_total_bitrate(file_size, duration, tracks),
    tags,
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

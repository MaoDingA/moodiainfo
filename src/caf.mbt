// caf.mbt — CAF（Core Audio Format）的 desc / data / pakt / info 块解析（同步纯函数）。
//
// 只读元数据不解码：probe 层读 8 字节文件头（caff、版本、标志），按块走：每块 12 字节块头（ID 4 + 64 位有符号
// 大端尺寸），desc 读 32 字节、pakt 读有界的体（≤ caf_pakt_cap）、info 读有界的体（≤ caf_text_cap），data 只读
// 4 字节编辑计数、载荷一字节不读，其余块按尺寸跳过；尺寸 −1 = 到文件尾（只允许最后一块），< −1 停。
// desc：f64 采样率（只认正整数且在 Int32 内）、格式 ID、格式标志（lpcm 按 CAF 专用声明只有位 0 浮点、位 1 小端，其它位不解释）、
// 每包字节数 / 帧数、声道、位深。
// 帧数：返回（帧数, 矛盾）。PCM（lpcm 且每包 1 帧）总帧 = data 字节 ÷ 每包字节数——先核每包字节数 = 声道 × 位深 ÷ 8、
// 数据字节无余数，data 被截断时不算；PCM 每包帧数 ≠ 1 或步长无效时 data 核不了，有 pakt 也不认。有 pakt 时核
// 包数 × 每包帧数 = 有效 + priming + remainder（乘、加先核溢出）、PCM 的包数 = 总帧；定长压缩包核 包数 × 每包字节数 =
// data 字节；变包长（每包字节数 0）核包表装得下包数、各包长度之和 = data 字节（读量上限内读不全时核已知下界 ≤ data；
// 重复 pakt 都没读全而前缀相同 → 证明不了一致，不报精确值）；
// data 见过但数据字节拿不到（短读）又有 pakt、截断的 data 又有 pakt → 矛盾。任一矛盾 → 轨和容器的时长 / 码率都留空，
// 不靠另一边补值。合法填充：PCM 时长按有效帧（总帧 − priming − remainder），没有 pakt 按总帧；压缩按有效帧。
// 时长 = 帧数 ÷ 采样率；lpcm 码率按标称（声道 × 位深 × 采样率），其它 = data 字节 × 8 ÷ 时长；截断 / 重复 data 留空；
// 没有 data 块不报总码率。
// 编码名：lpcm 只按本机 SDK CAF 专用声明（CAFFile.h:81-87：位 0 浮点、位 1 小端），其它位不解释；8 位符号无依据留空。
// info：4 字节条目计数后交替的 NUL 结尾键 / 值字符串，按 UTF-8 宽松解码收成标签。

///|
/// 一个文件里最多走多少块。
let caf_max_chunks : Int32 = 1024

///|
/// 单个 info 块最多读多少字节。
let caf_text_cap : Int32 = 4096

///|
/// 最多收多少条标签。
let caf_max_tags : Int32 = 256

///|
/// pakt 体最多读多少字节（固定头 24 字节 + 包描述表的开头，表本身不用）。
let caf_pakt_cap : Int32 = 64

///|
/// CAF 遍历收集的事实（私有结构，不进报告接口）。
priv struct CafLayout {
  /// 1.3：文件头 caff 之后的 16 位版本（caf_walk 核过 == 1 才走块；报告 container_version）；没核到 → None
  mut header_version : Int64?
  /// 整数采样率 Hz；非整数、非正、超范围为 None。
  mut sample_rate : Int64?
  /// 格式 ID（4 字符，如 lpcm / aac 空格）。
  mut format_id : String?
  mut format_flags : Int64?
  /// bytes_per_packet。
  mut bytes_per_packet : Int64?
  /// frames_per_packet。
  mut frames_per_packet : Int64?
  mut channels : Int64?
  /// bits_per_channel。
  mut bits : Int64?
  mut desc_count : Int32
  mut desc_conflict : Bool
  /// data 块里的数据字节数（尺寸 − 4；尺寸 −1 时 = 文件尾 − 数据起点）；没见到 data 为 None。
  mut data_count : Int32
  mut data_bytes : Int64?
  /// pakt 给的包数 / 有效帧数 / priming / remainder（固定头 24 字节：8 + 8 + 4 + 4）。
  mut pakt_count : Int32
  mut packets : Int64?
  mut valid_frames : Int64?
  mut priming : Int64?
  mut remainder : Int64?
  /// 变包长（每包字节数 0）时 pakt 包表各包长度之和；没读完（读量上限）或定长时为 None。
  mut table_sum : Int64?
  /// 读到读量上限为止的前缀和（表和未知时用来核「前缀已超过 data」）。
  mut table_partial : Int64
  /// pakt 包表在文件里装不下 packets 个最短条目（变长格式下才算矛盾，定长格式不看表）。
  mut table_short : Bool
  /// 包表读到读量上限（64）还没读完：和未知、不算坏（预算截断，区别于文件本身的截断）。
  mut table_cut : Bool
  /// pakt 包表坏了：变长值在体尾被截断 / 溢出。
  mut table_bad : Bool
  /// 读到的包表前缀字节（变长格式才有；定长格式不读表）；重复 pakt 时比有证据的部分。
  mut table_bytes : Bytes
  /// 重复 pakt 同头、可读前缀相同但都没读全：证明不了一致 → 不报精确值。
  mut pakt_unproven : Bool
  /// pakt 块见过但体没读够（Reader 实回短于请求，区别于请求本身到读量上限）：不采信。
  mut pakt_short : Bool
  /// data 块见过但数据字节拿不到：声明不足 4 字节，或声明够而 Reader 短读（区别于完全没 data 块）。
  mut data_short : Bool
  /// 重复的 data / pakt、或 desc 与 PCM 步长矛盾等"事实互相打架"。
  mut data_conflict : Bool
  /// 某块越出文件 / 尺寸非法。
  mut truncated : Bool
  tags : Array[Tag]
}

///|
fn caf_layout_default() -> CafLayout {
  {
    header_version: None,
    sample_rate: None,
    format_id: None,
    format_flags: None,
    bytes_per_packet: None,
    frames_per_packet: None,
    channels: None,
    bits: None,
    desc_count: 0,
    desc_conflict: false,
    data_count: 0,
    data_bytes: None,
    pakt_count: 0,
    packets: None,
    valid_frames: None,
    priming: None,
    remainder: None,
    table_sum: None,
    table_partial: 0L,
    table_short: false,
    table_cut: false,
    table_bad: false,
    table_bytes: b"",
    pakt_unproven: false,
    pakt_short: false,
    data_short: false,
    data_conflict: false,
    truncated: false,
    tags: [],
  }
}

///|
fn caf_be16(b : Bytes, at~ : Int32) -> Int64 {
  (b[at].to_int64() << 8) | b[at + 1].to_int64()
}

///|
fn caf_be32(b : Bytes, at~ : Int32) -> Int64 {
  (b[at].to_int64() << 24) |
  (b[at + 1].to_int64() << 16) |
  (b[at + 2].to_int64() << 8) |
  b[at + 3].to_int64()
}

///|
/// 64 位大端有符号整数（块尺寸）：高 32 位左移 32 位后与低 32 位按位或，负数（−1 = 到文件尾）按补码落下来。
fn caf_be64(b : Bytes, at~ : Int32) -> Int64 {
  (caf_be32(b, at~) << 32) | caf_be32(b, at=at + 4)
}

///|
fn caf_is4(b : Bytes, at~ : Int32, s~ : Bytes) -> Bool {
  b.length() >= at + 4 &&
  b[at] == s[0] &&
  b[at + 1] == s[1] &&
  b[at + 2] == s[2] &&
  b[at + 3] == s[3]
}

///|
/// desc 里的 f64 采样率（大端位模式）→ 整数 Hz：非有限、非正、非整数、超 Int32 都不给。
fn caf_rate(b : Bytes, at~ : Int32) -> Int64? {
  let d = caf_be64(b, at~).reinterpret_as_uint64().reinterpret_as_double()
  if !(d > 0.0 && d.is_finite()) {
    return None
  }
  let i = d.to_int64()
  if i.to_double() != d || i <= 0L || i > 0x7FFFFFFFL {
    None
  } else {
    Some(i)
  }
}

///|
/// desc 体（32 字节）：采样率 f64、格式 ID、格式标志、每包字节、每包帧数、声道、位深。
/// 第二个 desc 与第一个不同 → 矛盾。
fn caf_parse_desc(body : Bytes, layout : CafLayout) -> Unit {
  if body.length() < 32 {
    return
  }
  let rate = caf_rate(body, at=0)
  let id = iso_fourcc(body, 8)
  let flags = caf_be32(body, at=12)
  let bpp = caf_be32(body, at=16)
  let fpp = caf_be32(body, at=20)
  let ch = caf_be32(body, at=24)
  let bits = caf_be32(body, at=28)
  if layout.desc_count == 0 {
    layout.sample_rate = rate
    layout.format_id = Some(id)
    layout.format_flags = Some(flags)
    layout.bytes_per_packet = Some(bpp)
    layout.frames_per_packet = Some(fpp)
    layout.channels = Some(ch)
    layout.bits = Some(bits)
  } else if layout.sample_rate != rate ||
    layout.format_id != Some(id) ||
    layout.format_flags != Some(flags) ||
    layout.bytes_per_packet != Some(bpp) ||
    layout.frames_per_packet != Some(fpp) ||
    layout.channels != Some(ch) ||
    layout.bits != Some(bits) {
    layout.desc_conflict = true
  }
  layout.desc_count = layout.desc_count + 1
}

///|
/// Int64 最大值（core 没有现成常量）；乘法 / 加法先核会不会超过它。
let caf_int64_max : Int64 = 0x7FFFFFFFFFFFFFFFL

///|
/// 变长整数（CAF 包表每包长度：每字节 7 位，高位 1 表示后面还有）：从 `body[at]` 起读到 `limit`，
/// 返回 Ok（值、消耗字节数）；Err((1, 下界)) = 读到 `limit` 还没结束（是预算截断还是文件体尾截断由调用方按 limit 来源判；
/// 下界 = 已读位再左移 7 位，即这个值至少有多大）；Err((2, _)) = 超过 9 字节或溢出 Int64（坏值）。
fn caf_varint(
  body : Bytes,
  at~ : Int32,
  limit~ : Int32,
) -> Result[(Int64, Int32), (Int32, Int64)] {
  let mut v = 0L
  let mut i = at
  while i < limit {
    let b = body[i].to_int64()
    // 溢出先核：v 已占的高位再加 7 位不能超过 Int64
    if v > 0x00FFFFFFFFFFFFFFL {
      return Err((2, 0L))
    }
    v = (v << 7) | (b & 0x7FL)
    i = i + 1
    if (b & 0x80L) == 0L {
      return Ok((v, i - at))
    }
    if i - at > 9 {
      return Err((2, 0L))
    }
  }
  // 没读完：后面至少还有 1 字节（低 7 位 ≥ 0）→ 下界 = v << 7（v ≤ 2^56，不溢出）
  Err((1, v << 7))
}

///|
/// pakt 固定头 24 字节：numberPackets（大端有符号 8）、numberValidFrames（大端有符号 8）、primingFrames（4）、
/// remainderFrames（4），之后是包描述表。负的包数 / 有效帧数、最高位置位（按有符号读是负）的 priming / remainder、
/// 截断到不足 24 字节都不采信；包数是完整 64 位，不截成 32 位。重复 pakt 内容不同 → 矛盾。
/// 包表：定长格式（desc 已读且每包字节数 > 0）不按变长解释、不读表；变长格式（每包字节数 0）读 `packets` 个变长整数
/// 求和——体长（文件里声明的）装不下 `packets` 个最短条目（每条至少 1 字节；没读完的值至少还要 1 字节）→ 表短
///（变长格式下矛盾）；变长值在体尾被截断 → 表坏；只读到读量上限（64，表本身在文件里是完整的）→ 预算截断，和未知、
/// 已知下界（读完的和 + 没读完那个值的下界）留着核「下界已超过 data」。Reader 实回短于请求（请求本身没到上限）→ 整个
/// pakt 不采信。重复 pakt：头不同 / 表短 / 表坏标志不同 / 都读全了和不同 / 可读前缀字节不同 → 矛盾；都没读全而前缀相同
/// → 证明不了一致（pakt_unproven，不报精确值）。真样本 caf_alac.caf（ffmpeg 9.0.2）：
/// 11 包 / 44100 有效 / 0 / 956，表 = 10 × 0x20 + 0x24 = 356。
fn caf_parse_pakt(
  body : Bytes,
  layout : CafLayout,
  body_len~ : Int64,
  requested~ : Int32 = -1,
) -> Unit {
  // requested = 调用方请求的字节数（min(读量上限, 块体长)）；白盒直接给整段体时不传 → 视为请求了整段
  let requested = if requested < 0 { body.length() } else { requested }
  // Reader 实回短于请求（请求本身没到读量上限却没读够）：不是预算截断，整个 pakt 不采信
  if body.length() < requested {
    layout.pakt_short = true
    layout.pakt_count = layout.pakt_count + 1
    return
  }
  if body.length() < 24 {
    return
  }
  let packets = caf_be64(body, at=0)
  let valid = caf_be64(body, at=8)
  let priming = caf_be32(body, at=16)
  let remainder = caf_be32(body, at=20)
  if packets < 0L || valid < 0L {
    return
  }
  if priming >= 0x80000000L || remainder >= 0x80000000L {
    return
  }
  // 包表：文件里表有多少字节、够不够 packets 个最短条目（每条至少 1 字节）、读到的各包长度之和。
  // 定长格式（desc 已读且每包字节数 > 0）不按变长解释、不读表；变长格式由 caf_frames 用这些事实核。
  let avail = body_len - 24L
  let readable = body.length().to_int64() - 24L
  let mut table_sum : Int64? = None
  let mut table_partial = 0L
  let mut table_short = false
  let mut table_cut = false
  let mut table_bad = false
  let cbr_known = match layout.bytes_per_packet {
    Some(bpp) => bpp > 0L
    None => false
  }
  // 读到的表前缀字节（定长格式不读表；变长格式取实际读到的、不超过文件里声明的那一段）
  let table_bytes = if cbr_known {
    b""
  } else if readable <= avail {
    body[24:].to_owned()
  } else {
    body[24:(24L + avail).to_int()].to_owned()
  }
  if cbr_known {
    ()
  } else if avail < packets {
    table_short = true
  } else if packets > 0L {
    let limit = if readable < avail { readable } else { avail }
    let mut at = 24
    let mut sum = 0L
    let mut done = 0L
    while done < packets {
      match caf_varint(body, at~, limit=(24L + limit).to_int()) {
        Ok((v, used)) =>
          if sum > caf_int64_max - v {
            table_bad = true
            done = packets
          } else {
            sum = sum + v
            at = at + used
            done = done + 1
          }
        Err((1, lower)) => {
          // 读到 limit：limit 是读量上限（文件里表还有）→ 预算截断、和未知；limit 是文件体尾 → 表坏
          if readable < avail {
            table_cut = true
          } else {
            table_bad = true
          }
          // 没读完的那个值至少还要 1 字节，剩下的包每包至少 1 字节：文件里的表装不下 → 表短
          let min_needed = 24L + limit - 24L + (packets - done)
          if min_needed > avail {
            table_short = true
          }
          // 已知下界：读完的和 + 这个值的下界
          if sum <= caf_int64_max - lower {
            sum = sum + lower
          } else {
            sum = caf_int64_max
          }
          done = packets
        }
        Err(_) => {
          table_bad = true
          done = packets
        }
      }
    }
    table_partial = sum
    if !table_bad && !table_cut {
      table_sum = Some(sum)
    }
  } else {
    table_sum = Some(0L)
  }
  if layout.pakt_count == 0 {
    layout.packets = Some(packets)
    layout.valid_frames = Some(valid)
    layout.priming = Some(priming)
    layout.remainder = Some(remainder)
    layout.table_sum = table_sum
    layout.table_partial = table_partial
    layout.table_short = table_short
    layout.table_cut = table_cut
    layout.table_bad = table_bad
    layout.table_bytes = table_bytes
  } else if layout.packets != Some(packets) ||
    layout.valid_frames != Some(valid) ||
    layout.priming != Some(priming) ||
    layout.remainder != Some(remainder) ||
    // 同头不同表：表短 / 表坏标志不同，或两张表都读全了和不同，或可读前缀字节不同；
    // 两张都没读全而前缀相同 → 证明不了一致（pakt_unproven，不报精确值）
    layout.table_short != table_short ||
    layout.table_bad != table_bad ||
    (match (layout.table_sum, table_sum) {
      (Some(a), Some(b)) => a != b
      _ => false
    }) {
    layout.data_conflict = true
  } else if !caf_table_prefix_same(layout.table_bytes, table_bytes) {
    layout.data_conflict = true
  } else if table_cut && table_bytes.length() > 0 {
    layout.pakt_unproven = true
  }
  layout.pakt_count = layout.pakt_count + 1
}

///|
/// 两张表有证据的部分是否相同：比公共前缀（两张都没读全时只有前缀有证据）；有一张读全而另一张没读全也算相同前缀。
fn caf_table_prefix_same(a : Bytes, b : Bytes) -> Bool {
  let n = if a.length() < b.length() { a.length() } else { b.length() }
  let mut i = 0
  while i < n {
    if a[i] != b[i] {
      return false
    }
    i = i + 1
  }
  true
}

///|
/// info：4 字节条目计数，然后交替的 NUL 结尾字符串（键、值、键、值…），UTF-8 宽松解码；最后一个落单的串不收。
fn caf_parse_info(body : Bytes, layout : CafLayout) -> Unit {
  if body.length() < 4 {
    return
  }
  let mut pos = 4
  let mut key : String? = None
  while pos < body.length() && layout.tags.length() < caf_max_tags {
    let mut end = pos
    while end < body.length() && body[end] != b'\x00' {
      end = end + 1
    }
    let text = wav_text(body[pos:end].to_owned(), max=4096)
    match key {
      None => key = Some(text)
      Some(k) => {
        layout.tags.push({ key: k, value: text, })
        key = None
      }
    }
    pos = end + 1
  }
}

///|
/// 帧数：返回（帧数, 矛盾）。矛盾 = 事实互相打架，轨和容器的时长 / 码率都得留空、不能靠另一边补值：
///   - PCM（lpcm、每包 1 帧）：每包字节数 ≠ 声道 × 位深 ÷ 8（位深是 8 的倍数、声道 ≥ 1 时）→ 矛盾；
///     数据字节除每包字节数有余数 → 矛盾；data 被截断 → 不算（有时长依据也不给）。
///   - pakt：有 desc 每包帧数时核 包数 × 每包帧数 = 有效 + priming + remainder，乘法先核溢出（包数 > Int64 最大 ÷ 每包帧数
///     → 矛盾），不等 → 矛盾；PCM 有 pakt 时 包数 还得等于 data ÷ 每包字节数（总帧），不等 → 矛盾。
///   - 变包长（每包字节数 0）且包表读全：各包长度之和 ≠ data 字节 → 矛盾；包表本身坏了 → 矛盾。
///   - data 被截断又有 pakt → 矛盾；重复 data / pakt 内容不同 / desc 互相矛盾 → 矛盾。
/// 合法填充：PCM 时长按 pakt 的有效帧（总帧 = 包数 = data ÷ 每包字节数，有效 = 总 − priming − remainder），没有 pakt 按总帧；
/// 压缩按有效帧。没有 data 只有 pakt：时长按有效帧、码率留空。都没有 → （None, false）缺证。
fn caf_frames(layout : CafLayout) -> (Int64?, Bool) {
  let is_pcm = layout.format_id == Some("lpcm")
  // 变长格式才解释包表；定长格式的表不按变长解释
  let vbr = layout.bytes_per_packet == Some(0L)
  if layout.data_conflict ||
    layout.desc_conflict ||
    (vbr && layout.table_bad) ||
    layout.pakt_unproven {
    return (None, true)
  }
  // pakt 块见过但体没读够（Reader 短读）：没有可用的 pakt 事实，缺证
  if layout.pakt_short {
    return (None, false)
  }
  // data 见过但数据字节拿不到（短读 / 声明不足）又有 pakt → 矛盾；截断的 data 又有 pakt → 矛盾
  if layout.data_short && layout.packets is Some(_) {
    return (None, true)
  }
  if layout.truncated &&
    layout.data_bytes is Some(_) &&
    layout.packets is Some(_) {
    return (None, true)
  }
  // pakt 自洽：包数 × 每包帧数 = 有效 + priming + remainder（desc 有每包帧数时才核；乘、加都先核溢出）
  match (layout.packets, layout.valid_frames, layout.frames_per_packet) {
    (Some(p), Some(v), Some(fpp)) =>
      if fpp <= 0L {
        return (None, true)
      } else if p > caf_int64_max / fpp {
        return (None, true)
      } else {
        let total = p * fpp
        let fill = layout.priming.unwrap_or(0L) + layout.remainder.unwrap_or(0L)
        if v > caf_int64_max - fill {
          return (None, true)
        } else if v + fill != total {
          return (None, true)
        }
      }
    (Some(_), Some(_), None) => ()
    (None, None, _) => ()
    _ => return (None, true)
  }
  // PCM 按数据字节算总帧（每包 1 帧）；fpp ≠ 1 或步长无效时 data 核不了，有 pakt 也不许绕过
  let mut pcm_total : Int64? = None
  match (layout.data_bytes, layout.bytes_per_packet, layout.frames_per_packet) {
    (Some(bytes), Some(bpp), Some(fpp)) if is_pcm && fpp == 1L =>
      if bpp <= 0L || bytes < 0L {
        return (None, true)
      } else if !layout.truncated {
        let stride_ok = match (layout.channels, layout.bits) {
          (Some(ch), Some(bits)) =>
            if ch >= 1L && bits >= 8L && bits % 8L == 0L {
              bpp == ch * (bits / 8L)
            } else {
              true
            }
          _ => true
        }
        if !stride_ok || bytes % bpp != 0L {
          return (None, true)
        }
        pcm_total = Some(bytes / bpp)
      }
    (Some(_), _, Some(fpp)) if is_pcm && fpp != 1L && layout.packets is Some(_) =>
      return (None, true)
    _ => ()
  }
  // PCM 有 pakt：包数 = 总帧
  match (pcm_total, layout.packets) {
    (Some(t), Some(p)) => if p != t { return (None, true) }
    _ => ()
  }
  // 定长压缩包：包数 × 每包字节数 要等于 data 字节（先核乘法溢出；PCM 每包 1 帧已按总帧核过）
  match
    (
      layout.packets,
      layout.bytes_per_packet,
      layout.data_bytes,
      pcm_total,
      layout.frames_per_packet,
    ) {
    (Some(p), Some(bpp), Some(d), None, _) if bpp > 0L =>
      if p > caf_int64_max / bpp {
        return (None, true)
      } else if p * bpp != d {
        return (None, true)
      }
    _ => ()
  }
  // 变包长：表必须装得下 packets 个最短条目；读全了核 各包长度之和 = data；没读全核 前缀和 ≤ data
  if vbr {
    if layout.table_short {
      return (None, true)
    }
    match (layout.table_sum, layout.table_partial, layout.data_bytes) {
      (Some(s), _, Some(d)) => if s != d { return (None, true) }
      (None, partial, Some(d)) =>
        if layout.table_cut && partial > d {
          return (None, true)
        }
      _ => ()
    }
  }
  let frames = match (pcm_total, layout.valid_frames) {
    (Some(t), Some(v)) => if v <= t { Some(v) } else { None }
    (Some(t), None) => Some(t)
    (None, Some(v)) => Some(v)
    (None, None) => None
  }
  (frames, false)
}

///|
/// 编码名 / 原始标识：lpcm 只按本机 SDK 里 CAF 专用的声明（AudioToolbox/CAFFile.h:81-87 的 CAFFormatFlags：
/// 位 0 = IsFloat、位 1 = IsLittleEndian，没有别的）——其它位不解释、不猜（不套用通用 ASBD 的 signed / packed 位）。
/// 8 位整数的符号在 CAF 专用声明里没有依据（AudioConverter.h:542 的通用清单 8 位分 signed / unsigned）→ 编码留空；
/// 16 / 24 / 32 位整数按有符号（通用清单里无符号只有 8 位）；浮点只认 32 / 64；其它位深留空。
/// aac / alac / ulaw / alaw 出常用名；其它 codec 留空。codec_id 放 4 字符原样。
fn caf_codec(layout : CafLayout) -> (String?, String?) {
  let id = layout.format_id.unwrap_or("")
  let flags = layout.format_flags.unwrap_or(0L)
  let bits = layout.bits.unwrap_or(0L)
  let is_float = (flags & 1L) != 0L
  let is_le = (flags & 2L) != 0L
  let suffix = if is_le { "le" } else { "be" }
  let name = if id == "lpcm" {
    if is_float {
      match bits {
        32 => Some("pcm_f32\{suffix}")
        64 => Some("pcm_f64\{suffix}")
        _ => None
      }
    } else if bits == 8L {
      None
    } else {
      match bits {
        16 => Some("pcm_s16\{suffix}")
        24 => Some("pcm_s24\{suffix}")
        32 => Some("pcm_s32\{suffix}")
        _ => None
      }
    }
  } else if id == "aac " {
    Some("aac")
  } else if id == "alac" {
    Some("alac")
  } else if id == "ulaw" {
    Some("pcm_mulaw")
  } else if id == "alaw" {
    Some("pcm_alaw")
  } else {
    None
  }
  (name, if id == "" { None } else { Some(id) })
}

///|
/// 拼报告：一条音频轨只在 desc 有效（声道 ≥ 1、采样率已知）时报；源时长 = 帧数 ÷ 采样率（矛盾 / 缺证留空），
/// 码率 = data 字节 × 8 ÷ 时长（截断留空）；总码率沿用 ISO / WAV 口径。
fn caf_report(
  container~ : Container,
  file_size~ : Int64,
  layout : CafLayout,
) -> Report {
  let tracks : Array[Track] = []
  let mut duration : Duration? = None
  let mut track_bitrate : Int64? = None
  let (frames, conflict) = caf_frames(layout)
  // 每声道源采样数：与源时长同源——变长格式按 pakt 有效帧、lpcm 按 data ÷ 每包字节；冲突 / 短读 / 截断留空
  let mut samples : Int64? = None
  match (frames, layout.sample_rate) {
    (Some(f), Some(rate)) =>
      if f >= 0L && rate > 0L && !conflict {
        if f > 0L {
          samples = Some(f)
        }
        duration = Duration::make(units=f, timescale=rate)
        match layout.data_bytes {
          Some(bytes) =>
            if bytes >= 0L && !layout.truncated {
              // lpcm 按标称码率（声道 × 位深 × 采样率，位深 / 声道已知时）；填充帧不让码率虚高；其它按数据字节 ÷ 时长
              let nominal = match
                (layout.format_id, layout.channels, layout.bits) {
                (Some("lpcm"), Some(ch), Some(bits)) =>
                  if ch >= 1L && bits >= 1L && bits <= 64L {
                    Some(ch * bits * rate)
                  } else {
                    None
                  }
                _ => None
              }
              track_bitrate = match nominal {
                Some(n) => Some(n)
                None => iso_bitrate_of(bytes, duration)
              }
            }
          None => ()
        }
      }
    _ => ()
  }
  match layout.channels {
    Some(ch) =>
      if ch >= 1L && ch <= 255L && layout.desc_count > 0 {
        let (codec, codec_id) = caf_codec(layout)
        let bits = layout.bits.unwrap_or(0L)
        tracks.push(
          Track::Audio({
            id: 1,
            codec,
            codec_id,
            title: None,
            language: None,
            duration,
            playback_duration: duration,
            bitrate: track_bitrate,
            channels: Some(ch.to_int()),
            sample_rate: layout.sample_rate.map(fn(r) { r.to_int() }),
            bit_depth: if bits >= 1L && bits <= 64L {
              Some(bits.to_int())
            } else {
              None
            },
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
      }
    None => ()
  }
  Report::{
    container,
    file_size,
    duration,
    // 没有 data 块：只有头的文件不是完整音频，不报总码率
    bitrate: if layout.data_count == 0 {
      None
    } else {
      iso_total_bitrate(file_size, duration, tracks)
    },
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

    // 1.3：文件头版本（caf_walk 已核 == 1 才走到这里）；头没读到 → None
    container_version: match layout.header_version {
      Some(v) => Some(v.to_string())
      None => None
    },
    bitrate_mode: None,
  }
}

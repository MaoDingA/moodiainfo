///|
/// MPEG-TS / M2TS 第一段：只读 PSI（PAT → PMT），按包边界跳过本质，不解码、不读 PES 计时。
/// 标准口径：ISO/IEC 13818-1 / ITU-T H.222.0——2.4.3.3 传输包（同步 0x47、传输错误、负载起始、PID、加扰、适配字段控制、
/// 连续计数）、2.4.3.4 适配字段（discontinuity_indicator、填充）、2.4.4.3 pointer_field、2.4.4 PSI 节（table_id /
/// section_syntax_indicator / section_length / CRC_32、sub_table 的 section_number / last_section_number）、
/// PAT 2.4.4.3、PMT 2.4.4.8、注册描述符 2.6.8（0x05）、ISO 639 语言描述符 2.6.18（0x0A）、stream_type 表 Table 2-34。
/// **无本地原文**（当时本机只有 ST 336）：以上条号按记忆口径，一律标「未核原文」，待对原文。
/// 口径：只认 PAT 列出的节目 → 该节目 PMT 里的基本流出轨；非节目数据（NIT / SDT / EIT、ECM / EMM、PES 本质、空包）不冒充媒体；
/// 时长 / 码率 / 帧率本段不报（PES 计时与包统计下一段）；坏节 / 截断只隔离出事的那一节，已证的轨保留；不碰 PS / VOB。
/// AC-3 注册增量：私有流 0x81 只有在本 ES 描述符结构完整、恰有一个 05 04 41 43 2D 33 注册时才出音频轨 codec "ac3"
/// （ETSI TS 102 366 V1.4.1 A.2.1 / A.2.3，原文版式文件 ts_102366v010401p 6294–6325 行）；
/// 其余私有流仍按原口径走数据轨，详见 ts_descriptors / ts_track。
/// 时间戳增量（私有 ts_timing.mbt）：按包统计 + PES / PCR 时间戳，与 PSI 同一遍、复用已读整包（不二扫、不加读）；
/// 时间戳按可证的段记（时基中断点 / 映射变更为界，规范原文 h222_201410.txt 2196–2216、2206–2209、3861–3868），跨段不相减、不计回绕；
/// 标签 ts_packet_stats / pcr <pid> / pes <pid> 接在既有 PSI 标签之后，既有键值与轨不变。

///|
/// 传输包 188 字节；M2TS 每包前 4 字节 TP_extra_header（sniff 按 4 偏移、192 步长识别）
let ts_packet_len : Int32 = 188

///|
let ts_m2ts_prefix : Int32 = 4

///|
/// PAT 固定在 PID 0；PID 0x1FFF 是空包
let ts_pid_pat : Int32 = 0x0000

///|
let ts_pid_null : Int32 = 0x1FFF

///|
/// 上限：总读取字节 / 读请求次数 / 包数 / 每次读窗的包数 / 节目数 / 单节目基本流数
let ts_max_bytes : Int64 = 4194304L

///|
let ts_max_reads : Int32 = 4096

///|
let ts_max_packets : Int64 = 32768L

///|
/// PSI 收齐后继续扫到文件尾（给每条基本流累计帧数据字节 / PTS 跨度）的文件大小上限：超过的文件按原策略
/// 在 PSI 收齐处停（载荷事实不完整 → 不报），不为了时长 / 码率盲扫大文件。
let ts_payload_max_bytes : Int64 = 67108864L

///|
let ts_window_packets : Int32 = 64

///|
let ts_max_programs : Int32 = 128

///|
let ts_max_streams : Int32 = 64

///|
/// PSI 节 section_length ≤ 1021（2.4.4.3，未核原文）：整节按 3 + 1021 封顶，超出的节丢到下一个负载起始，不按声明大小分配
let ts_section_cap : Int32 = 1024

///|
let ts_table_pat : Int32 = 0x00

///|
let ts_table_pmt : Int32 = 0x02

///|
let ts_desc_registration : Int32 = 0x05

///|
let ts_desc_language : Int32 = 0x0A

///|
/// PMT 里的一条基本流（只记可证事实）；ac3 = 本 ES 的 stream_type 0x81 且描述符界内恰有一个 05 04 41 43 2D 33 注册；
/// eac3 = 本 ES 的 stream_type 0x87 且描述符界内恰有一个 05 04 45 41 43 33（"EAC3"）注册（ffmpeg / ATSC A/52 Annex G 的 E-AC-3 写法）
priv struct TsStream {
  pid : Int32
  stream_type : Int32
  registration : String?
  language : String?
  ac3 : Bool
  eac3 : Bool
  /// 从已读整包里的首个可信 PES 取到的本质流头（SPS / AC-3 两帧头互证）；没取到 None
  mut es : TsEsFacts?
}

///|
/// PAT 列出的一个节目；version < 0 表示 PMT 还没读到
priv struct TsProgram {
  number : Int32
  pmt_pid : Int32
  mut pcr_pid : Int32
  mut version : Int32
  mut streams : Array[TsStream]
}

///|
/// PAT 还没到时先攒着的 PMT；换版期间暂存的新表 PMT 记下当时 PAT 版本 pend_ver（只在本轮换表内有效，
/// 被后续版打断就作废；-1 = PAT 还没到时攒的，任何一版都能接回）
priv struct TsPmt {
  number : Int32
  pmt_pid : Int32
  version : Int32
  pcr_pid : Int32
  streams : Array[TsStream]
  pend_ver : Int32
}

///|
/// 某个 PID 上正在拼的节（只拼 PAT / PMT）；drop = 这个节作废，丢到下一个负载起始
priv struct TsSectionBuf {
  pid : Int32
  mut bytes : Array[Byte]
  mut drop : Bool
  /// 这个 PID 最近一个被接受的带负载包的负载：同计数再来要比内容（相同 = 原样重复，不同 = 流已断）
  mut last_pay : Bytes
}

///|
priv struct TsLayout {
  m2ts : Bool
  /// 文件尾 / 短读 / 失步：PSI 还没收齐
  mut truncated : Bool
  /// 触上限（字节 / 读次数 / 包数 / 节目 / 流）
  mut capped : Bool
  /// 预算用尽（读窗返回空而文件没到尾）
  mut budget_out : Bool
  /// 扫描真走到文件尾（最后一个整包之后没有更多字节：到尾 / 尾字节 / PSI 已齐但窗尾就是文件尾）；
  /// PSI 已齐只看前缀、短读、坏同步、触上限都算中止，不是 EOF——无界 PES 只在真 EOF 才收尾
  mut eof_seen : Bool
  mut packets : Int64
  mut reads : Int32
  mut bytes : Int64
  /// 同步字节对不上（失步即停）
  mut bad_sync : Int64
  /// CRC 不过的节
  mut bad_crc : Int64
  /// 长度 / 边界 / 语法 / 节号不合规的节与包
  mut bad_sections : Int64
  mut tsid : Int32
  mut pat_version : Int32
  /// 本版 PAT 的 last_section_number；收齐 = 0..last 每节都见过
  mut pat_last : Int32
  mut pat_sections : Array[Int32]
  /// 换版期间新表各节先攒在这里（旧表 layout.programs 保持生效、不中断采集中），本版各节到齐才整体切换；
  /// pat_switching = 正在换版。多节 PAT 换版时未到节里的节目不会暂时消失被 sweep 当撤回；节目号从旧表消失的才在全表上记撤回
  mut pat_fresh : Array[TsProgram]
  mut pat_switching : Bool
  /// 正在换版的那张表的 tsid（各节到齐才写进 layout.tsid——换版期间旧表生效，报告里的 tsid 不得先变成新流的）
  mut pat_fresh_tsid : Int32
  /// 最近一张完整 PAT 的 tsid（初始表或切换完成时记）；换版携带资格对它判，-1 = 还没有完整表
  mut pat_done_tsid : Int32
  /// 本次换版是否允许携带旧 PMT 状态（换版首节的 tsid 与旧表相同才允许；换 tsid 后各节都不许——首节改写 layout.tsid 后第二节不能据此继承）
  mut pat_carry_ok : Bool
  /// 切换后「同节目号同 PMT PID 但新 PMT 还没到」的节目，其旧表基本 PID 暂不按撤回记禁采（节目号, 基本 PID）；
  /// 只在首张表未齐就被同流新版打断时登记（pat_keep_ok），该节目新 PMT 一到或下次换版就解除——
  /// 真撤回（节目号消失 / 换 PID）、跨流、被打断的仍按全表记撤回
  mut keep_pairs : Array[(Int32, Int32)]
  /// 再遇换表时先寄存上一轮的保护对，到齐时续列的重新登记、不续列的（节目消失 / 换 PMT PID）按真撤回记禁采
  mut keep_prev : Array[(Int32, Int32)]
  mut pat_keep_ok : Bool
  mut programs : Array[TsProgram]
  mut pending : Array[TsPmt]
  /// 本质流头的收集器（只在 PMT 到达后、按 PID 懒建；不进 PSI 的任何计数）
  es : Array[TsEs]
  /// 被当前映射撤回过的基本 PID 状态（禁采）——之后它再被列回也不重建收集器，免得靠回收绕过
  /// 「同 PID 不重采」。与活槽寿命分开：收集器让位出槽 / 撤回都不影响这里的记录（撤回按映射变化本身记）。
  /// epoch2：按 13 位 PID 的固定位图记（8192 位 = 1024 字节，不随撤回数增长、不是有界名单），仍只在 PID 已不在任何当前节目里时记；
  /// 仍在当前节目里的 PID（版本 / 类型变了，或另一节目仍列着）不进这里（收集器留池作废）
  es_retired : Array[Byte]
  /// 记过撤回的不同 PID 个数：只给 capped 提示用（≥ ts_es_retired_cap 后再有新的才标，不阻断记录）
  mut es_retired_n : Int32
  /// 按包统计 + PES / PCR 时间戳（ts_timing.mbt；与 PSI 同一遍、复用已读整包，不加读）
  timing : TsTiming
}

///|
fn ts_layout_default(m2ts~ : Bool) -> TsLayout {
  {
    m2ts,
    truncated: false,
    capped: false,
    budget_out: false,
    eof_seen: false,
    packets: 0L,
    reads: 0,
    bytes: 0L,
    bad_sync: 0L,
    bad_crc: 0L,
    bad_sections: 0L,
    tsid: -1,
    pat_version: -1,
    pat_last: -1,
    pat_sections: [],
    pat_fresh: [],
    pat_switching: false,
    pat_fresh_tsid: -1,
    pat_done_tsid: -1,
    pat_carry_ok: false,
    keep_pairs: [],
    keep_prev: [],
    pat_keep_ok: false,
    programs: [],
    pending: [],
    es: [],
    es_retired: Array::make(1024, (0).to_byte()),
    es_retired_n: 0,
    timing: ts_timing_default(),
  }
}

///|
/// CRC_32/MPEG-2（多项式 0x04C11DB7、初值全 1、不反射、结果不取反；Int64 里算，高 32 位截掉）：对整节算得 0 即通过
fn ts_crc32(data : BytesView) -> Int64 {
  let mut c : Int64 = 0xFFFFFFFFL
  for i in 0..<data.length() {
    c = c ^ (data[i].to_int().to_int64() << 24)
    for _ in 0..<8 {
      c = if (c & 0x80000000L) != 0L {
        ((c << 1) & 0xFFFFFFFFL) ^ 0x04C11DB7L
      } else {
        (c << 1) & 0xFFFFFFFFL
      }
    }
  }
  c & 0xFFFFFFFFL
}

///|
/// 两个十六进制位（大写）
fn ts_hex2(n : Int32) -> String {
  let sb = StringBuilder()
  sb.write_char(ts_hex_digit((n >> 4) & 0x0F))
  sb.write_char(ts_hex_digit(n & 0x0F))
  sb.to_string()
}

///|
/// 0–15 → '0'–'9' / 'A'–'F'（沿 mxf_hex_digit 写法）
fn ts_hex_digit(v : Int32) -> Char {
  if v < 10 {
    (v + 48).unsafe_to_char()
  } else {
    (v - 10 + 65).unsafe_to_char()
  }
}

///|
/// PID 标签：完整 13 位、大写、至少三位（0x100 / 0x1011 / 0x1FFE；bit 12 不丢）
fn ts_hex_pid(pid : Int32) -> String {
  let sb = StringBuilder()
  sb.write_char('0')
  sb.write_char('x')
  let p = pid & 0x1FFF
  let shifts : Array[Int32] = if p >= 0x1000 {
    [12, 8, 4, 0]
  } else {
    [8, 4, 0]
  }
  for shift in shifts {
    sb.write_char(ts_hex_digit((p >> shift) & 0x0F))
  }
  sb.to_string()
}

///|
/// stream_type 的类别：0 视频 / 1 音频 / 2 数据或未知（Table 2-34，未核原文；只列无歧义的常用项）
fn ts_kind(stream_type : Int32) -> Int32 {
  if stream_type == 0x01 ||
    stream_type == 0x02 ||
    stream_type == 0x10 ||
    stream_type == 0x1B ||
    stream_type == 0x24 {
    0
  } else if stream_type == 0x03 ||
    stream_type == 0x04 ||
    stream_type == 0x0F ||
    stream_type == 0x11 {
    1
  } else {
    2
  }
}

///|
/// 可靠编码名（小写短标，沿项目惯例 h264 / hevc / aac / mp3）；未知返回 None，不猜
fn ts_codec(stream_type : Int32) -> String? {
  match stream_type {
    0x01 => Some("mpeg1video")
    0x02 => Some("mpeg2video")
    // 编码名与本库其它容器一致：MPEG-4 Visual 是 mpeg4、MPEG-1 / 2 Audio 是 mp1 / mp2（Layer 3 由帧头判为 mp3）
    0x10 => Some("mpeg4")
    0x1B => Some("h264")
    0x24 => Some("hevc")
    0x03 => Some("mp1")
    0x04 => Some("mp2")
    0x0F => Some("aac")
    0x11 => Some("aac")
    _ => None
  }
}

///|
/// 描述符界内只取两类：注册描述符（0x05，≥ 4 字节取 4 个可打印字符）、ISO 639 语言（0x0A，≥ 4 字节取 3 个字母，小写）。
/// 长度越界的描述符停在那儿，前面的照用（读到 2 字节头后体越界 → 显式记「不完整」，不再靠位置恰到界尾误判完整）。
/// 第三项：这段描述符「结构完整且恰有一个 AC-3 注册」——描述符逐个铺满到界尾（没有越界 / 没有孤立尾巴字节）、
/// 注册描述符恰好一个、长度恰为 4、四字节是 41 43 2D 33（ETSI TS 102 366 A.2.3）。多注册、长度 ≠ 4、其它格式标识、截断（含头在体不在的坏尾）都为 false；
/// 这只是给 stream_type 0x81 判 AC-3 用的双重依据之一，不是所有私有类型的通则（节目级描述符不走这里）。
/// 第四项：同一口径下恰有一个 45 41 43 33（"EAC3"）注册——给 stream_type 0x87 判 E-AC-3 用。
fn ts_descriptors(run : BytesView) -> (String?, String?, Bool, Bool) {
  let mut registration : String? = None
  let mut language : String? = None
  let mut reg_count = 0
  let mut ac3_single = false
  let mut eac3_single = false
  let mut i = 0
  let mut overflow = false
  while i + 2 <= run.length() {
    let tag = run[i].to_int()
    let len = run[i + 1].to_int()
    i = i + 2
    if i + len > run.length() {
      // 头在体不在：这条不完整，整段不算铺满；前面已证的注册 / 语言原文照留
      overflow = true
      break
    }
    let val = run[i:i + len]
    if tag == ts_desc_registration {
      reg_count = reg_count + 1
      if len >= 4 {
        let mut printable = true
        let sb = StringBuilder()
        for k in 0..<4 {
          let c = val[k].to_int()
          if c < 0x20 || c > 0x7E {
            printable = false
          } else {
            sb.write_char(c.unsafe_to_char())
          }
        }
        if printable && registration is None {
          registration = Some(sb.to_string())
        }
        if len == 4 &&
          val[0].to_int() == 0x41 &&
          val[1].to_int() == 0x43 &&
          val[2].to_int() == 0x2D &&
          val[3].to_int() == 0x33 {
          ac3_single = true
        }
        if len == 4 &&
          val[0].to_int() == 0x45 &&
          val[1].to_int() == 0x41 &&
          val[2].to_int() == 0x43 &&
          val[3].to_int() == 0x33 {
          eac3_single = true
        }
      }
    } else if tag == ts_desc_language && len >= 4 && language is None {
      let sb = StringBuilder()
      let mut ok = true
      for k in 0..<3 {
        let c = val[k].to_int()
        let lower = if c >= 'A'.to_int() && c <= 'Z'.to_int() {
          c + 32
        } else {
          c
        }
        if lower < 'a'.to_int() || lower > 'z'.to_int() {
          ok = false
        } else {
          sb.write_char(lower.unsafe_to_char())
        }
      }
      if ok {
        language = Some(sb.to_string())
      }
    }
    i = i + len
  }
  let complete = !overflow && i == run.length()
  (
    registration,
    language,
    complete && reg_count == 1 && ac3_single,
    complete && reg_count == 1 && eac3_single,
  )
}

///|
fn ts_program_index(layout : TsLayout, number : Int32) -> Int32 {
  for i, p in layout.programs {
    if p.number == number {
      return i.to_int()
    }
  }
  -1
}

///|
/// 这个 PID 是不是 PAT 列出的某个节目的 PMT PID
fn ts_pmt_program_index(layout : TsLayout, pid : Int32) -> Int32 {
  if pid == ts_pid_pat {
    return -1
  }
  for i, p in layout.programs {
    if p.pmt_pid == pid {
      return i.to_int()
    }
  }
  -1
}

///|
/// PSI 收齐后还要不要继续扫载荷：至少一条绑定的基本流是视频 / 音频（ts_kind 的 0 / 1；数据流不算），
/// 且文件不超过 ts_payload_max_bytes。
fn ts_payload_wanted(layout : TsLayout, size : Int64) -> Bool {
  if size > ts_payload_max_bytes || size <= 0L {
    return false
  }
  for s in layout.timing.pids {
    if s.bound && ts_kind(s.stream_type) != 2 {
      return true
    }
  }
  // PMT 已判的 E-AC-3（0x87 + 注册 EAC3）：它的包通常在 PMT 之后、头窗里还没见到，时序表没它的条目 → 按节目流表判
  for p in layout.programs {
    for s in p.streams {
      if s.stream_type == 0x87 && s.eac3 {
        return true
      }
    }
  }
  false
}

///|
/// PSI 是否收齐：本版 PAT 的 0..last_section_number 每节都见过，且每个节目都拿到了 PMT
fn ts_complete(layout : TsLayout) -> Bool {
  if layout.pat_version < 0 || layout.pat_last < 0 {
    return false
  }
  if layout.pat_sections.length() != layout.pat_last.to_int() + 1 {
    return false
  }
  for p in layout.programs {
    if p.version < 0 {
      return false
    }
  }
  true
}

///|
/// 扫描没走干净时的说明（给报告的 psi_scan 标签）：截断 / 触上限 / 预算尽 / 失步 / 坏 CRC / 坏节各带计数
fn ts_scan_note(layout : TsLayout) -> String? {
  let parts : Array[String] = []
  if layout.truncated {
    parts.push("truncated")
  }
  if layout.capped {
    parts.push("capped")
  }
  if layout.budget_out {
    parts.push("budget_out")
  }
  if layout.bad_sync > 0L {
    parts.push("bad_sync " + layout.bad_sync.to_string())
  }
  if layout.bad_crc > 0L {
    parts.push("bad_crc " + layout.bad_crc.to_string())
  }
  if layout.bad_sections > 0L {
    parts.push("bad_sections " + layout.bad_sections.to_string())
  }
  if parts.is_empty() {
    None
  } else {
    let mut out = parts[0]
    for i in 1..<parts.length() {
      out = out + ", " + parts[i]
    }
    Some(out)
  }
}

///|
fn ts_buf_index(bufs : Array[TsSectionBuf], pid : Int32) -> Int32 {
  for i, b in bufs {
    if b.pid == pid {
      return i.to_int()
    }
  }
  -1
}

///|
/// 负载起始：这个 PID 的旧节作废、开一个空的活动节；返回下标（缓存满了返回 -1 并标 capped）
fn ts_buf_reset(
  bufs : Array[TsSectionBuf],
  pid : Int32,
  layout : TsLayout,
) -> Int32 {
  let i = ts_buf_index(bufs, pid)
  if i >= 0 {
    bufs[i].bytes = []
    bufs[i].drop = false
    return i
  }
  if bufs.length() >= ts_max_programs + 1 {
    layout.capped = true
    return -1
  }
  bufs.push({ pid, bytes: [], drop: false, last_pay: b"", })
  (bufs.length() - 1).to_int()
}

///|
/// 这个 PID 的当前节作废（超上限 / 坏节 / 丢包 / 适配字段中断），丢到下一个负载起始
fn ts_buf_drop(bufs : Array[TsSectionBuf], pid : Int32) -> Unit {
  let i = ts_buf_index(bufs, pid)
  if i >= 0 {
    bufs[i].bytes = []
    bufs[i].drop = true
  }
}

///|
/// 续拼（续包 / pointer 尾部）：只补足原有的残节——有缓存槽不等于有未完节，
/// 上一节已完整（或刚起始还没字节）之后再来无 PUSI 的整节、或 pointer 之前的伪节，都不当新节
fn ts_buf_append(
  bufs : Array[TsSectionBuf],
  pid : Int32,
  bytes : BytesView,
  layout : TsLayout,
) -> Unit {
  let i = ts_buf_index(bufs, pid)
  if i < 0 {
    return
  }
  let buf = bufs[i]
  if buf.drop || buf.bytes.length() == 0 {
    return
  }
  ts_buf_feed(buf, bytes, layout)
}

///|
/// 往活动节里喂字节：先凑 3 字节头算出整节长，只按需要量取；拼够立即处理，余下字节当同包多节 / 填充继续。
/// 整节长超 ts_section_cap 才作废——包尾的 0xFF 填充不会被算进节里
fn ts_buf_feed(
  buf : TsSectionBuf,
  bytes : BytesView,
  layout : TsLayout,
) -> Unit {
  if buf.drop {
    return
  }
  let mut k = 0
  while k < bytes.length() {
    if buf.bytes.length() == 0 && bytes[k].to_int() == 0xFF {
      // 整节之后到包尾的填充（table_id 0xFF 规范留作不用）：不是下一个节
      return
    }
    let mut need : Int32 = 3 - buf.bytes.length()
    let mut total : Int32 = 0
    if buf.bytes.length() >= 3 {
      let sl = ((buf.bytes[1].to_int() & 0x0F) << 8) | buf.bytes[2].to_int()
      total = 3 + sl
      if total > ts_section_cap {
        layout.bad_sections = layout.bad_sections + 1L
        buf.drop = true
        buf.bytes = []
        return
      }
      need = total - buf.bytes.length()
    }
    let avail = bytes.length() - k
    let take = if need < avail { need } else { avail }
    for _ in 0..<take {
      buf.bytes.push(bytes[k])
      k = k + 1
    }
    if total > 0 && buf.bytes.length() == total {
      let sec = Bytes::from_array(buf.bytes)
      buf.bytes = []
      ts_handle_section(buf.pid, sec, layout)
      if buf.drop {
        return
      }
    }
  }
}

///|
/// 一段字节流里连续的若干节（同包多节）：开一个活动节再喂
fn ts_sections_run(
  bufs : Array[TsSectionBuf],
  pid : Int32,
  run : BytesView,
  layout : TsLayout,
) -> Unit {
  let i = ts_buf_reset(bufs, pid, layout)
  if i < 0 {
    return
  }
  ts_buf_feed(bufs[i], run, layout)
}

///|
/// 一个整节：只认语法节（section_syntax_indicator = 1）、CRC 过、table_id 与 PID 对得上（PAT 在 PID 0、PMT 在 PAT 指的 PID）
fn ts_handle_section(pid : Int32, sec : Bytes, layout : TsLayout) -> Unit {
  if sec.length() < 12 {
    layout.bad_sections = layout.bad_sections + 1L
    return
  }
  let table_id = sec[0].to_int()
  let syntax = (sec[1].to_int() & 0x80) != 0
  if !syntax {
    layout.bad_sections = layout.bad_sections + 1L
    return
  }
  if ts_crc32(sec) != 0L {
    layout.bad_crc = layout.bad_crc + 1L
    return
  }
  let version = (sec[5].to_int() >> 1) & 0x1F
  let current = (sec[5].to_int() & 0x01) != 0
  if table_id == ts_table_pat && pid == ts_pid_pat {
    ts_handle_pat(sec, version, current, layout)
  } else if table_id == ts_table_pmt &&
    // 换版期间暂存表里节目指着的 PMT PID 也收（进 pending，切换时接回）；
    // 换版期间任何 PID 上的当前 PMT 都收进暂存（有界 ts_max_programs；跨流的不写旧表、节间先到的新节目 PMT 不丢）
    (
      ts_pmt_program_index(layout, pid) >= 0 ||
      layout.pat_version < 0 ||
      layout.pat_switching
    ) {
    // PMT：PAT 已到要在它指的 PID 上；PAT 还没到先攒着（PMT 排在 PAT 前面的流）
    ts_handle_pmt(pid, sec, version, current, layout)
  } else if table_id == ts_table_pmt {
    // PAT 列表之外 PID 上的 PMT：不是给我们的（别的版本 / 别的流），忽略、不算坏
    return
  } else {
    layout.bad_sections = layout.bad_sections + 1L
  }
}

///|
/// PAT（2.4.4.3）：current_next 为 0 是下一版、不应用；节号 > last_section_number 是坏节；同版不同 tsid / 不同 last 不合并；
/// 节目循环必须 4 字节一条、尾巴不足 4 字节整节作废；同版同号重复（内容不同也算）保留先到；
/// 版本变了重列节目——同 tsid 时同号同 PID 的节目带着已读的 PMT 状态，换 tsid 一律清空；program_number 0 是网络 PID
fn ts_handle_pat(
  sec : Bytes,
  version : Int32,
  current : Bool,
  layout : TsLayout,
) -> Unit {
  if !current {
    return
  }
  let tsid = (sec[3].to_int() << 8) | sec[4].to_int()
  let section_number = sec[6].to_int()
  let last = sec[7].to_int()
  if section_number > last {
    layout.bad_sections = layout.bad_sections + 1L
    return
  }
  if layout.pat_version >= 0 && version == layout.pat_version {
    // 正在换版时同版各节对「正在换的那张表」的 tsid 判（layout.tsid 还是生效旧表的），否则对生效表的 tsid 判
    let ref_tsid = if layout.pat_switching {
      layout.pat_fresh_tsid
    } else {
      layout.tsid
    }
    if tsid != ref_tsid || last != layout.pat_last {
      // 同一版的另一张表：不合并
      layout.bad_sections = layout.bad_sections + 1L
      return
    }
    for s in layout.pat_sections {
      if s == section_number {
        // 同版同号重发（内容不同也一样）：保留先到
        return
      }
    }
  }
  let end = sec.length() - 4
  if (end - 8) % 4 != 0 {
    layout.bad_sections = layout.bad_sections + 1L
    return
  }
  let mut prev : Array[TsProgram] = []
  // 换版（新版本首节）时旧表 layout.programs 保持生效，新表各节先攒在 pat_fresh，本版各节到齐才整体切换——
  // 多节 PAT 换版时未到节里的节目不会暂时「消失」被每包的 ts_es_sweep 当撤回记进禁采位图；同号同 PMT PID 的节目切换时带走旧 PMT 状态；
  // 节目号从旧表消失的才在全表上记撤回（epoch2 的 gone 口径）；换 tsid 不捡旧 PMT；后续版打断 = 从最近的完整表重新开始，不拼接残表
  let switching = if layout.pat_version >= 0 && version != layout.pat_version {
    layout.pat_switching = true
    layout.pat_fresh = []
    layout.pat_sections = []
    // 正在换的这张表的 tsid 各节到齐才写进 layout.tsid；上一轮换表攒的 PMT 作废（只留 PAT 还没到时攒的）
    layout.pat_fresh_tsid = tsid
    let kept_pend : Array[TsPmt] = []
    for pm in layout.pending {
      if pm.pend_ver < 0 {
        kept_pend.push(pm)
      }
    }
    layout.pending = kept_pend
    // 上一轮的保护对先寄存，到齐时续列的重新登记、不续列的按真撤回记禁采（从未建槽的 PID 也要在这一步补记）
    // 换版期间旧表仍生效，保护对不能提前清空（否则节间任何非空包的 sweep 就把受保护的 PID 记禁采）、也不能被下一残表覆盖——
    // 寄存后原样留着，到齐时再按新表重登记
    layout.keep_prev = layout.keep_pairs
    // 续列保护只给同一条流（新表 tsid 与最近完整表相同；还没有完整表时与生效表相同）——旧表里同号同 PMT PID 的节目
    // 没能携带 PMT 状态（首表未齐 / 上一轮也没等到 PMT）时，其旧基本 PID 不按撤回记；跨流换版一律不保护；真撤回 / 换 PID 照旧记
    let same_stream = if layout.pat_done_tsid >= 0 {
      tsid == layout.pat_done_tsid
    } else {
      tsid == layout.tsid
    }
    layout.pat_keep_ok = same_stream
    // 携带资格只在换版首节判一次，且对「最近一张完整表」的 tsid 判（不是对已被前一版残表改写的 layout.tsid）：
    // 同 tsid 才带旧 PMT 状态；换 tsid 不捡旧轨（后续节 / 同新 tsid 的再下一版都不得重新取得资格）
    layout.pat_carry_ok = tsid == layout.pat_done_tsid
    if !layout.pat_carry_ok {
      layout.pending = []
    }
    true
  } else {
    layout.pat_switching
  }
  if switching && layout.pat_carry_ok {
    // 携带候选 = 当前生效的完整表（换版期间它一直是 layout.programs）
    prev = layout.programs
  }
  layout.pat_version = version
  layout.pat_last = last
  layout.pat_sections.push(section_number)
  if !switching {
    // 初始表直接生效，tsid 随节写入；换版期间 layout.tsid 保持旧表的，到齐才换（报告里的身份不先变）
    layout.tsid = tsid
  }
  let mut i = 8
  while i + 4 <= end {
    let number = (sec[i].to_int() << 8) | sec[i + 1].to_int()
    let pmt_pid = ((sec[i + 2].to_int() & 0x1F) << 8) | sec[i + 3].to_int()
    i = i + 4
    if number == 0 {
      continue
    }
    let existing = if switching {
      ts_pat_fresh_index(layout, number)
    } else {
      ts_program_index(layout, number)
    }
    if existing >= 0 {
      // 同一版里同一节目号指了两个 PID：冲突，保留先到的
      continue
    }
    let count = if switching {
      layout.pat_fresh.length()
    } else {
      layout.programs.length()
    }
    if count >= ts_max_programs {
      layout.capped = true
      return
    }
    // 同 tsid 更版：同号同 PID 的节目带着旧 PMT 状态
    let mut carried_version = -1
    let mut carried_pcr = -1
    let carried_streams : Array[TsStream] = []
    for op in prev {
      if op.number == number && op.pmt_pid == pmt_pid && op.version >= 0 {
        carried_version = op.version
        carried_pcr = op.pcr_pid
        for s in op.streams {
          carried_streams.push(s)
        }
      }
    }
    let prog : TsProgram = {
      number,
      pmt_pid,
      pcr_pid: carried_pcr,
      version: carried_version,
      streams: carried_streams,
    }
    if switching {
      layout.pat_fresh.push(prog)
    } else {
      layout.programs.push(prog)
      if carried_version < 0 {
        ts_attach_pending(layout, number)
      }
    }
  }
  if layout.pat_sections.length() == layout.pat_last.to_int() + 1 {
    if switching {
      layout.tsid = layout.pat_fresh_tsid
    }
    // 本版各节到齐：layout.programs 现在是一张完整表，记下它的 tsid（下次换版的携带资格对它判）
    layout.pat_done_tsid = layout.tsid
    if switching {
      // 本版各节到齐：整体切换到新表，再按全表记撤回（ts_es_retire_withdrawn 查的是切换后的 layout.programs，
      // 另一节目仍列着相同 PID 的不记），新表里没有 PMT 状态的节目接回换版期间攒下的 PMT
      let old = layout.programs
      // 节间到达的有效 PMT 换版更新的是旧表里的节目（换版期间旧表生效）：切换时按旧表同号同 PMT PID 的最新状态刷新，
      // 不拿首节处理时就拷下的旧流覆盖（节间 PMT 换版须在全表切换时看最新状态）
      // 首节处理时还没有 PMT 状态的节目，节间拿到 PMT 的同样要带走最新状态（只对允许携带的同流换版；跨流不捡旧表）
      if layout.pat_carry_ok {
        for fp in layout.pat_fresh {
          for op in old {
            if op.number == fp.number &&
              op.pmt_pid == fp.pmt_pid &&
              op.version >= 0 {
              fp.version = op.version
              fp.pcr_pid = op.pcr_pid
              fp.streams = op.streams
            }
          }
        }
      }
      layout.programs = layout.pat_fresh
      layout.pat_fresh = []
      layout.pat_switching = false
      // 换版期间保护对一直留着（见换版首节），到这里按新表重登记前先清空
      layout.keep_pairs = []
      // 续列保护（只在首表未齐被同流新版打断时）——新表里同节目号同 PMT PID 但 PMT 还没到的节目，其旧表基本 PID
      // 不按「映射消失」记禁采；节目号消失 / 换了 PMT PID 的是真撤回，跨流换版不保护，照旧记
      for fp in layout.programs {
        if fp.version < 0 && layout.pat_keep_ok {
          for op in old {
            if op.number == fp.number && op.pmt_pid == fp.pmt_pid {
              for s in op.streams {
                ts_keep_add(layout, fp.number, s.pid)
              }
            }
          }
        }
      }
      // 上一轮寄存的保护对——新表仍同号同 PMT PID 续列且 PMT 未到的重新登记；节目消失 / 换 PMT PID / 跨流 / 不再符合保护条件的
      // 按真撤回记禁采（含从未建槽的 PID；另一节目仍列同 PID 的不记）
      // 分两遍——先把全部续列的保护对重登记，再只对「未获任何保护且无映射」的 PID 记撤回：
      // 同一基本 PID 被多个节目列着时，其中一个节目不续列不得把另一节目仍续列的相同 PID 记禁采（先处理 / 后处理不续列项都一样）
      let dropped_prev : Array[Int32] = []
      for k in layout.keep_prev {
        let mut continued = false
        if layout.pat_keep_ok {
          for fp in layout.programs {
            if fp.version < 0 && fp.number == k.0 {
              for op in old {
                if op.number == k.0 && op.pmt_pid == fp.pmt_pid {
                  continued = true
                }
              }
            }
          }
        }
        if continued {
          ts_keep_add(layout, k.0, k.1)
        } else {
          dropped_prev.push(k.1)
        }
      }
      for pid in dropped_prev {
        if ts_es_mapped_count(layout, pid) == 0 && !ts_keep_has(layout, pid) {
          ts_es_retire(layout, pid)
        }
      }
      layout.keep_prev = []
      // 节目号还在但换了 PMT PID 的，旧 PMT PID 下那套流也是真撤回（含从未送 PES 的）——按（节目号, PMT PID）判「仍在」，
      // 另一节目仍列着相同 PID 的由 ts_es_retire_withdrawn 按映射判不记
      for op in old {
        let mut still = false
        for p in layout.programs {
          if p.number == op.number && p.pmt_pid == op.pmt_pid {
            still = true
          }
        }
        if !still {
          ts_es_retire_withdrawn(layout, op.streams)
        }
      }
      for p in layout.programs {
        if p.version < 0 {
          ts_attach_pending(layout, p.number)
        }
      }
    }
  }
}

///|
/// 换版期间暂存表里有没有这个节目号（同版冲突判定用）
fn ts_pat_fresh_index(layout : TsLayout, number : Int32) -> Int32 {
  for i, p in layout.pat_fresh {
    if p.number == number {
      return i.to_int()
    }
  }
  -1
}

///|
/// 这个基本 PID 是否属于「同号同 PMT PID 续列、新 PMT 未到」的节目（暂不记撤回）
fn ts_keep_has(layout : TsLayout, pid : Int32) -> Bool {
  for k in layout.keep_pairs {
    if k.1 == pid {
      return true
    }
  }
  false
}

///|
/// 登记一个续列节目的旧基本 PID（按（节目号, PID）去重——同一 PID 可被多个节目同时续列保护；
/// 条目数 ≤ 旧表节目数 × 旧表流数，都在既有上限内，不另设上限、不动 capped）
fn ts_keep_add(layout : TsLayout, number : Int32, pid : Int32) -> Unit {
  for k in layout.keep_pairs {
    if k.0 == number && k.1 == pid {
      return
    }
  }
  layout.keep_pairs.push((number, pid))
}

///|
/// 某节目号的新 PMT 已到 → 解除其旧 PID 的保护：仍被新 PMT 列着的旧 PID 把作废的收集器从池里拿掉（它没被记禁采，
/// 下一条 PES 到达时按新表的节目号 / 版本 / 类型重建一个全新的——不跨版拼包、不沿用旧事实）；新 PMT 明确不再列的（含从未建槽的）按真撤回记禁采
/// （另一节目仍列同 PID 的不记）
fn ts_keep_drop(
  layout : TsLayout,
  number : Int32,
  streams : Array[TsStream],
) -> Unit {
  let kept : Array[(Int32, Int32)] = []
  for k in layout.keep_pairs {
    if k.0 != number {
      kept.push(k)
    } else {
      let mut listed = false
      for s in streams {
        if s.pid == k.1 {
          listed = true
        }
      }
      if listed {
        // 不论槽是 state 2（已被 sweep 作废）还是 state 1（接回瞬间旧表仍生效、还没被扫到），都拿出池——
        // 受保护节目的新 PMT 到了就不能沿用旧事实或旧收集器，下一条 PES 重建
        let i = ts_es_index(layout, k.1)
        let (pi, _) = ts_es_locate(layout, k.1)
        if i >= 0 && pi >= 0 {
          let pool : Array[TsEs] = []
          for j, e in layout.es {
            if j.to_int() != i {
              pool.push(e)
            }
          }
          layout.es.clear()
          for e in pool {
            layout.es.push(e)
          }
        }
      } else if ts_es_mapped_count(layout, k.1) == 0 &&
        !ts_keep_has_other(layout, k.1, number) {
        ts_es_retire(layout, k.1)
      }
    }
  }
  layout.keep_pairs = kept
}

///|
/// 别的节目（number 以外）是否仍把这个 PID 列在受保护的旧流里——列着就不能按撤回记
fn ts_keep_has_other(layout : TsLayout, pid : Int32, number : Int32) -> Bool {
  for k in layout.keep_pairs {
    if k.0 != number && k.1 == pid {
      return true
    }
  }
  false
}

///|
/// 把 PAT 之前就到了的 PMT 接回节目：同号同 PID 的候选取最近到的一条（不是版本最高的——后到的才是现行表），
/// 接回后把这个节目号 + PID 的候选全部清掉，之后换 tsid / 更版不会再捡到旧轨
fn ts_attach_pending(layout : TsLayout, number : Int32) -> Unit {
  let idx = ts_program_index(layout, number)
  if idx < 0 {
    return
  }
  let prog = layout.programs[idx]
  let mut best : Int32 = -1
  for i, pm in layout.pending {
    // 按节目号 + PMT PID 双匹配，且换版期间攒的只在本轮换表（同 PAT 版本）内有效，被后续版打断的作废
    if pm.number == number &&
      pm.pmt_pid == prog.pmt_pid &&
      (pm.pend_ver < 0 || pm.pend_ver == layout.pat_version) {
      best = i.to_int()
    }
  }
  if best >= 0 {
    let pm = layout.pending[best]
    prog.version = pm.version
    prog.pcr_pid = pm.pcr_pid
    prog.streams = pm.streams
    let kept : Array[TsPmt] = []
    for pm2 in layout.pending {
      if !(pm2.number == number && pm2.pmt_pid == prog.pmt_pid) {
        kept.push(pm2)
      }
    }
    layout.pending = kept
    ts_keep_drop(layout, number, pm.streams)
  }
}

///|
/// PMT（2.4.4.8）：节目号要与 PAT 一致、PID 要是 PAT 给的；current_next 为 0 不应用；同版本重发忽略；
/// program_info_length / ES_info_length 都先核界再读，越界整节作废、不动旧版
fn ts_handle_pmt(
  pid : Int32,
  sec : Bytes,
  version : Int32,
  current : Bool,
  layout : TsLayout,
) -> Unit {
  let number = (sec[3].to_int() << 8) | sec[4].to_int()
  let idx = ts_pmt_program_index(layout, pid)
  // 换版期间到达的 PMT 一律只暂存给新表（pend_ver 记当时的 PAT 版本）——旧表里没有这个 PID 的（节间先到的新节目 /
  // 同号换 PID）、以及跨流换版（不允许携带）时旧表里有同 PID 的，都不直接写旧表：跨流的节间新 PMT 不污染旧表的轨；
  // 同流换版（允许携带）且旧表有这个 PID 的仍直接更新旧表节目（epoch3 口径：节间 PES 照采、切换时带走最新状态）
  let stage = layout.pat_switching &&
    (idx < 0 || !layout.pat_carry_ok || layout.programs[idx].number != number)
  // 节目号与生效表不符 = 错号（坏节）；换版期间暂存的除外——跨流的新流可能给同一 PMT PID 换了节目号，同流的新表也可能把同一 PMT PID
  // 改列给别的节目号（只暂存给新表、不污染旧表、到齐按新表（节目号 + PID）双匹配）；非换版期间的错号诊断不变
  if idx >= 0 && !stage && layout.programs[idx].number != number {
    layout.bad_sections = layout.bad_sections + 1L
    return
  }
  if !current {
    return
  }
  if idx >= 0 && !stage && layout.programs[idx].version == version {
    return
  }
  let end = sec.length() - 4
  let pcr_pid = ((sec[8].to_int() & 0x1F) << 8) | sec[9].to_int()
  let pil = ((sec[10].to_int() & 0x0F) << 8) | sec[11].to_int()
  let mut i = 12
  if i + pil > end {
    layout.bad_sections = layout.bad_sections + 1L
    return
  }
  i = i + pil
  let streams : Array[TsStream] = []
  while i + 5 <= end {
    let stream_type = sec[i].to_int()
    let epid = ((sec[i + 1].to_int() & 0x1F) << 8) | sec[i + 2].to_int()
    let eil = ((sec[i + 3].to_int() & 0x0F) << 8) | sec[i + 4].to_int()
    i = i + 5
    if i + eil > end {
      layout.bad_sections = layout.bad_sections + 1L
      return
    }
    let (registration, language, ac3, eac3) = ts_descriptors(sec[i:i + eil])
    i = i + eil
    let mut dup = false
    for s in streams {
      if s.pid == epid {
        dup = true
      }
    }
    if dup {
      // 同一 PMT 里同一基本 PID 两次：只留第一条
      continue
    }
    if streams.length() >= ts_max_streams {
      layout.capped = true
      break
    }
    streams.push({
      pid: epid,
      stream_type,
      registration,
      language,
      ac3,
      eac3,
      es: None,
    })
  }
  if i != end {
    layout.bad_sections = layout.bad_sections + 1L
    return
  }
  if idx >= 0 && !stage {
    let prog = layout.programs[idx]
    let old = prog.streams
    prog.version = version
    prog.pcr_pid = pcr_pid
    prog.streams = streams
    // 这个节目有了新 PMT → 其续列保护解除（新 PMT 不再列的按真撤回记禁采），之后按映射变化照常记撤回
    ts_keep_drop(layout, number, streams)
    // 换版后旧表里有、现在已不在任何当前节目里的基本 PID 记入禁采（按映射变化记，不看收集器在不在池里）
    ts_es_retire_withdrawn(layout, old)
  } else {
    // PAT 还没到 / 换版期间：先攒着（有界），PAT 列出同号同 PID 的节目时接回；换版期间攒的只在本轮换表内有效（pend_ver）；
    // 换版期间同（节目号, PID, 轮次）重发只替换不叠加（重发不耗尽暂存）；PAT 前攒的仍按原样逐条留（接回取最近到的一条，旧白盒口径不变）
    let pv : Int32 = if layout.pat_switching { layout.pat_version } else { -1 }
    let mut hit = -1
    if pv >= 0 {
      for i, pm in layout.pending {
        if pm.number == number && pm.pmt_pid == pid && pm.pend_ver == pv {
          hit = i.to_int()
        }
      }
    }
    if hit >= 0 {
      layout.pending[hit] = {
        number,
        pmt_pid: pid,
        version,
        pcr_pid,
        streams,
        pend_ver: pv,
      }
    } else if layout.pending.length() < ts_max_programs {
      layout.pending.push({
        number,
        pmt_pid: pid,
        version,
        pcr_pid,
        streams,
        pend_ver: pv,
      })
    } else {
      layout.capped = true
    }
  }
}

///|
/// 一个传输包（188 字节）：按包头分流；只有 PAT / PMT（含 PAT 还没到时的 PMT）才拼节。
/// 连续计数（2.4.3.3，未核原文）：同 PID 带负载的包应 +1（模 16）；原样重复（同计数）→ 整包丢掉不再拼；
/// 其余跳变 → 续拼的节作废（丢包隔离），负载起始的包照常开新节；只有适配字段的包不计数，
/// 但 discontinuity_indicator 置位（不论有无负载）→ 续拼的节作废
fn ts_packet(
  pkt : BytesView,
  layout : TsLayout,
  bufs : Array[TsSectionBuf],
  cc_last : Array[Int32],
) -> Unit {
  let b1 = pkt[1].to_int()
  let pid = ((b1 & 0x1F) << 8) | pkt[2].to_int()
  if pid == ts_pid_null {
    return
  }
  // 本质流头只从这个已读整包里取（PMT 到达后按 PID 懒建；不加读、不动下面的 PSI 流程与计数）
  ts_es_packet(pkt, layout)
  let pusi = (b1 & 0x40) != 0
  let b3 = pkt[3].to_int()
  if (b1 & 0x80) != 0 {
    // transport_error_indicator：这包至少有一位错，不可用；带负载时计数已被消耗、续拼的节作废
    let afc0 = (b3 >> 4) & 0x03
    if afc0 == 1 || afc0 == 3 {
      ts_buf_drop(bufs, pid)
      cc_last[pid] = b3 & 0x0F
    }
    return
  }
  let tsc = (b3 >> 6) & 0x03
  let afc = (b3 >> 4) & 0x03
  let cc = b3 & 0x0F
  if tsc != 0 {
    // 加扰的 PSI 读不了（计数已被消耗）
    return
  }
  if afc == 0 {
    return
  }
  let mut pay_start = 4
  let mut discontinuous = false
  if afc == 2 || afc == 3 {
    let afl = pkt[4].to_int()
    // h222 2.4.3.5（2181–2184）：afc=10 时 adaptation_field_length 必须恰 183；afc=11 时 0..182。
    // 与 ts_es.mbt / ts_timing.mbt 同一口径（勘误：初版只拒 >183，afc=10 长 182 / afc=11 长 183 会静默放过）
    if (afc == 2 && afl != 183) || (afc == 3 && afl > 182) {
      // 适配字段长度非法：流不可信，不读标志、续拼的节作废；带负载的包计数已被消耗
      layout.bad_sections = layout.bad_sections + 1L
      ts_buf_drop(bufs, pid)
      if afc == 3 {
        cc_last[pid] = cc
      }
      return
    }
    if afl > 0 && (pkt[5].to_int() & 0x80) != 0 {
      discontinuous = true
      // discontinuity 置位（有无负载都一样）：旧片段不能沿用
      ts_buf_drop(bufs, pid)
    }
    if afc == 2 {
      // 只有适配字段：连续计数不前进
      if discontinuous {
        cc_last[pid] = -1
      }
      return
    }
    pay_start = 5 + afl
    if afl == 183 {
      // 适配字段占满：没有负载，不计数
      return
    }
  }
  let pay = pkt[pay_start:ts_packet_len]
  let mut interested = pid == ts_pid_pat ||
    ts_pmt_program_index(layout, pid) >= 0
  if !interested && ts_buf_index(bufs, pid) >= 0 {
    // 有活动节（PAT 还没到时先拼着的 PMT）：续包照接
    interested = true
  }
  if !interested && pusi && pay.length() >= 2 && pay[1].to_int() == ts_table_pmt {
    // PAT 还没到：先按 PMT 拼着，PAT 到了再接回
    interested = true
  }
  if !interested {
    return
  }
  // 连续计数只对感兴趣的 PID 跟
  let last = cc_last[pid]
  if discontinuous {
    cc_last[pid] = cc
  } else if last >= 0 {
    if cc == last {
      // 同计数：负载与上一包相同 = 原样重复，丢掉不断链；不同 = 流已断——旧片段作废，
      // 负载起始的包当独立新起点，续包的负载丢弃
      let bi = ts_buf_index(bufs, pid)
      let same = if bi >= 0 {
        bufs[bi].last_pay == pay.to_owned()
      } else {
        true
      }
      if same {
        return
      }
      ts_buf_drop(bufs, pid)
      cc_last[pid] = cc
      if !pusi {
        return
      }
    } else if cc != ((last + 1) & 0x0F) {
      // 丢了包：续拼的节作废；这包要是续拼也丢
      ts_buf_drop(bufs, pid)
      cc_last[pid] = cc
      if !pusi {
        return
      }
    } else {
      cc_last[pid] = cc
    }
  } else {
    cc_last[pid] = cc
  }
  if pusi {
    let pointer = pay[0].to_int()
    if pointer > pay.length() - 1 {
      layout.bad_sections = layout.bad_sections + 1L
      ts_buf_drop(bufs, pid)
      return
    }
    if pointer > 0 {
      // pointer 之前的尾巴只接到已有的活动节上
      ts_buf_append(bufs, pid, pay[1:1 + pointer], layout)
    }
    ts_sections_run(bufs, pid, pay[1 + pointer:], layout)
  } else {
    ts_buf_append(bufs, pid, pay, layout)
  }
  // 刚开的节也要记负载（下一次同计数要比）
  let bj = ts_buf_index(bufs, pid)
  if bj >= 0 {
    bufs[bj].last_pay = pay.to_owned()
  }
}

///|
/// 读窗返回后的决策（同步，供白盒测）：文件没到尾却拿到 0 字节 → 预算还有 = 短读，记截断；预算已尽 = 预算耗尽；
/// 不到一个包 = 到文件尾只剩半包，记截断。返回 false = 停
fn ts_window_got(
  got_len : Int32,
  budget_left : Int64,
  step~ : Int32,
  layout : TsLayout,
) -> Bool {
  if got_len == 0 {
    if budget_left > 0L {
      layout.truncated = true
    } else {
      layout.budget_out = true
    }
    return false
  }
  if got_len < step {
    layout.truncated = true
    return false
  }
  true
}

///|
/// 走包：先用 probe 读过的头窗里的整包，再按窗（64 包一窗）读；收齐 PSI（本版 PAT 各节 + 各节目 PMT）就停，
/// 否则到文件尾 / 上限 / 失步停。下一次读永远从最后一个整包的边界起（半包留着重读，不按读窗长度推进）。
/// 不按声明大小分配、不无限扫：字节 / 读次数 / 包数 / 节目 / 流都封顶。
async fn ts_walk(
  r : &Reader,
  size : Int64,
  head : Bytes,
  layout : TsLayout,
  budget : ProbeBudget,
) -> Unit raise ReaderError {
  let step : Int32 = if layout.m2ts {
    ts_packet_len + ts_m2ts_prefix
  } else {
    ts_packet_len
  }
  let step64 = step.to_int64()
  let off : Int32 = if layout.m2ts { ts_m2ts_prefix } else { 0 }
  let cc_last : Array[Int32] = Array::make(8192, -1)
  let bufs : Array[TsSectionBuf] = []
  let mut win : Bytes = head
  let mut win_at : Int64 = 0L
  let mut wi : Int32 = 0
  let mut running = true
  while running {
    if wi.to_int64() + step64 > win.length().to_int64() {
      if ts_complete(layout) &&
        ts_payload_wanted(layout, size) &&
        win_at + win.length().to_int64() < size &&
        !layout.capped {
        // PSI 收齐但还有载荷事实要统计（基本流的帧数据字节 / PTS 跨度）且文件在 ts_payload_max_bytes 内：
        // 继续按窗口走到文件尾（仍是单遍、不回头）；预算 / 上限先到就按原口径记 capped / budget_out
        layout.timing.payload_scan = true
      } else if ts_complete(layout) {
        // PSI 收齐按原读取策略不再读——按包统计只覆盖到此（单遍：不另走一遍、不回头）。
        // 窗尾就是文件尾且剩下不足一个包时，整包其实已全覆盖：停因记尾字节（覆盖完整），不记前缀
        let left = win.length().to_int64() - wi.to_int64()
        // 窗尾就是文件尾 → 真走到 EOF（不管剩不剩尾字节）；窗尾还没到文件尾 = 只看前缀的中止
        if win_at + win.length().to_int64() == size {
          layout.eof_seen = true
        }
        if left > 0L &&
          left < step64 &&
          win_at + win.length().to_int64() == size {
          layout.timing.stop = "trailing"
          layout.timing.trailing_bytes = left
        } else if (
            layout.timing.payload_scan || ts_payload_wanted(layout, size)
          ) &&
          win_at + win.length().to_int64() == size {
          // 载荷扫描走到文件尾、窗口正好是整包：覆盖完整。短文件（载荷全部落在头窗后的第一个窗口里）在窗口末尾才收齐 PSI、
          // payload_scan 没机会置位，但这一遍同样走到了文件尾：载荷事实要统计的流同样记 trailing（覆盖完整）
          layout.timing.stop = "trailing"
          layout.timing.trailing_bytes = 0L
        } else {
          layout.timing.stop = "psi_complete"
        }
        running = false
        break
      }
      let pos = win_at + wi.to_int64()
      if pos >= size {
        layout.truncated = true
        layout.eof_seen = true
        running = false
        break
      }
      if layout.reads >= ts_max_reads ||
        layout.bytes >= ts_max_bytes ||
        layout.packets >= ts_max_packets {
        layout.capped = true
        layout.timing.stop = "capped"
        running = false
        break
      }
      let mut want : Int64 = (step * ts_window_packets).to_int64()
      if want > size - pos {
        want = size - pos
      }
      if want > ts_max_bytes - layout.bytes {
        want = ts_max_bytes - layout.bytes
      }
      let got = probe_read_window(r, pos, want.to_int(), budget)
      layout.reads = layout.reads + 1
      layout.timing.reads = layout.timing.reads + 1
      layout.bytes = layout.bytes + got.length().to_int64()
      // 文件没到尾却读空：预算还有 = 短读记截断，预算已尽才记预算耗尽；不到一个包 = 文件尾只剩半包
      if !ts_window_got(got.length(), budget.left, step~, layout) {
        // 统计侧停因（与 ts_window_got 的口径一一对应：预算耗尽 / 短读 / 正好到文件尾的半包尾巴）
        let gl = got.length()
        if gl == 0 {
          layout.timing.stop = if budget.left <= 0L {
            "budget_out"
          } else {
            "short_read"
          }
        } else if pos + gl.to_int64() == size {
          layout.timing.stop = "trailing"
          layout.timing.trailing_bytes = gl.to_int64()
          // 这次读正好读到文件尾（尾巴不足一个包）→ 真 EOF
          layout.eof_seen = true
        } else {
          layout.timing.stop = "short_read"
        }
        running = false
        break
      }
      win = got
      win_at = pos
      wi = 0
    }
    let base = wi + off
    let pkt = win[base:base + ts_packet_len]
    if pkt[0].to_int() != 0x47 {
      layout.bad_sync = layout.bad_sync + 1L
      layout.timing.bad_sync = layout.timing.bad_sync + 1L
      layout.timing.stop = "bad_sync"
      layout.truncated = true
      running = false
      break
    }
    // 按包统计与 PES / PCR 时间戳在同一遍里算（先于 PSI 处理：绑定状态 = 到此为止的 PAT/PMT，不倒算）
    ts_timing_packet(pkt, layout)
    ts_packet(pkt, layout, bufs, cc_last)
    layout.packets = layout.packets + 1L
    layout.timing.packets = layout.timing.packets + 1L
    layout.timing.bytes_seen = win_at + (wi + step).to_int64()
    wi = wi + step
  }
  ts_timing_finish(layout, size)
}

///|
/// 一条基本流 → 轨：轨 ID = 基本 PID；视频 / 音频只报可证的编码名与 stream_type 原值；
/// 其余 stream_type 一律数据轨（原始事实留在 codec_id），不冒充媒体；时长 / 码率 / 帧率不报。
/// 唯一例外：stream_type 0x81 且本 ES 描述符结构完整、恰有一个 05 04 41 43 2D 33 注册 → 音频轨 codec "ac3"
/// （ETSI TS 102 366 A.2.1 / A.2.3），codec_id 仍写原始事实、语言沿 ES 描述符；声道 / 采样率 / 码率 / 时长不从注册名推。
/// 0x06 + AC-3、0x81 无注册 / 仅节目级 / 其它注册 / 多注册 / 长度 ≠ 4 / 截断 都仍是数据轨。

///|
/// AC-3 整条帧链的每声道采样数：只在「扫到文件尾、链未断、至少一帧、最后一帧完整（残留空、当前帧无剩余）」时给；
/// 帧数 × 每帧采样数（首帧头 blocks × 256 = 1536）。
fn ts_ac3_chain_samples(
  layout : TsLayout,
  pid : Int32,
  facts : TsEsFacts,
  eac3~ : Bool,
) -> Int64? {
  if layout.capped || layout.timing.stop != "trailing" {
    return None
  }
  let st = match ts_payload_timing(layout, pid) {
    None => return None
    Some(v) => v
  }
  if st.ac3_broken ||
    st.ac3_frames <= 0L ||
    st.ac3_left != 0L ||
    st.ac3_carry.length() != 0 {
    return None
  }
  if eac3 {
    // E-AC-3：每帧块数按 numblkscod 逐帧累计（ts_ac3_feed），帧长逐帧可变、无固定每帧采样数
    return if st.ac3_samples > 0L { Some(st.ac3_samples) } else { None }
  }
  let per = match facts.ac3_samples_per_frame {
    None => return None
    Some(v) => v
  }
  if per <= 0L || facts.ac3_frame_len is None {
    return None
  }
  // 帧数 × 每帧采样数：先比后乘
  if st.ac3_frames > 9223372036854775807L / per {
    return None
  }
  Some(st.ac3_frames * per)
}

///|
/// AC-3 / E-AC-3 帧链时长（采样数 ÷ 采样率）
fn ts_ac3_chain_duration(
  layout : TsLayout,
  pid : Int32,
  facts : TsEsFacts,
  eac3~ : Bool,
) -> Duration? {
  let n = match ts_ac3_chain_samples(layout, pid, facts, eac3~) {
    None => return None
    Some(v) => v
  }
  match facts.sample_rate {
    Some(rate) if rate > 0 => Duration::make(units=n, timescale=rate.to_int64())
    _ => None
  }
}

///|
/// 这条基本流的时序统计（私有）。
fn ts_payload_timing(layout : TsLayout, pid : Int32) -> TsPidTiming? {
  for st in layout.timing.pids {
    if st.pid == pid && st.bound {
      return Some(st)
    }
  }
  None
}

///|
/// 私有：一条基本流的 PTS 链事实（最小 / 最大显示时间戳、不同值个数、唯一间隔 tick），已通过完美格点证明
priv struct TsPtsChain {
  first : Int64
  last : Int64
  interval : Int64
}

///|
/// 这条基本流的 PTS 链（扫到文件尾、非 capped、唯一绑定）：单段直接按 ts_pts_cadence 证明；多段只在
/// (1) 第 2 段起全是 time_base 分段（首个 PCR 带 discontinuity 标志的复用器会这样切；remap 等其它原因不合并）、
/// (2) 各段都没有回绕、(3) 合并后仍是完美格点时成立——合并后的 gcd = gcd(各段 gcd, 相邻两段锚点之差)
///（两段值交错 / B 帧乱序都不影响：两集合两两之差的 gcd 等于 gcd(内部 gcd₁, 内部 gcd₂, 锚点差)），
/// 再核 总跨度 == g × (总个数 − 1)；任一步不成立 → None
fn ts_pts_chain(layout : TsLayout, pid : Int32) -> TsPtsChain? {
  if layout.capped || layout.timing.stop != "trailing" {
    return None
  }
  for st in layout.timing.pids {
    if st.pid == pid && st.bound {
      if st.segs.length() == 0 {
        return None
      }
      if st.segs.length() == 1 {
        // 单段：直接按段内格点证明
        let seg = st.segs[0]
        let g1 = match ts_pts_cadence(seg) {
          None => return None
          Some(v) => v
        }
        return Some({ first: seg.pts_min, last: seg.pts_max, interval: g1, })
      }
      let mut first = st.segs[0].pts_min
      let mut last = st.segs[0].pts_max
      let mut count = 0L
      let mut g = 0L
      let mut prev_anchor = 0L
      for i, seg in st.segs {
        if i > 0 && seg.why != "time_base" {
          return None
        }
        if seg.wraps != 0L || seg.pts_count <= 0L {
          return None
        }
        if i == 0 {
          first = seg.pts_min
        }
        last = seg.pts_max
        if count > 9223372036854775807L - seg.pts_count {
          return None
        }
        count = count + seg.pts_count
        g = if g == 0L { seg.pts_gcd } else { ts_int64_gcd(g, seg.pts_gcd) }
        if i > 0 {
          let d = if seg.pts_anchor >= prev_anchor {
            seg.pts_anchor - prev_anchor
          } else {
            prev_anchor - seg.pts_anchor
          }
          g = if g == 0L { d } else { ts_int64_gcd(g, d) }
        }
        prev_anchor = seg.pts_anchor
      }
      if g <= 0L || count < 2L {
        return None
      }
      if count - 1L > 9223372036854775807L / g {
        return None
      }
      if last - first != g * (count - 1L) {
        return None
      }
      return Some({ first, last, interval: g, })
    }
  }
  None
}

///|
/// 这条基本流闭合 PES 的帧数据字节（与段同条件）。
fn ts_payload_bytes_of(layout : TsLayout, pid : Int32) -> Int64? {
  if layout.capped || layout.timing.stop != "trailing" {
    return None
  }
  for st in layout.timing.pids {
    if st.pid == pid && st.bound && st.payload_units > 0L {
      return Some(st.payload_bytes)
    }
  }
  None
}

///|
/// 视频轨时长：PTS 跨度 + 唯一间隔（ISO/IEC 13818-1 90 kHz 时基）；链见 ts_pts_chain（time_base 分段可合并、不受 65 值上限影响）；
/// 不足两个 / 间隔不唯一 → None。先比后加不回绕
fn ts_payload_duration(layout : TsLayout, pid : Int32) -> Duration? {
  let c = match ts_pts_chain(layout, pid) {
    None => return None
    Some(v) => v
  }
  if c.interval <= 0L || c.last - c.first > 9223372036854775807L - c.interval {
    return None
  }
  Duration::make(units=c.last - c.first + c.interval, timescale=90000L)
}

///|
/// 视频 PES 的呈现时间戳节奏（帧 / 秒 = 90000 ÷ 唯一间隔）：与 SPS VUI 的 timing_info 无关的容器层事实
fn ts_payload_frame_rate(layout : TsLayout, pid : Int32) -> Rational? {
  let c = match ts_pts_chain(layout, pid) {
    None => return None
    Some(v) => v
  }
  if c.interval <= 0L {
    return None
  }
  Rational::make(num=90000L, den=c.interval)
}

///|
/// 视频轨码率：闭合 PES 帧数据字节 × 8 ÷ 时长。
fn ts_payload_bitrate(layout : TsLayout, pid : Int32) -> Int64? {
  let bytes = match ts_payload_bytes_of(layout, pid) {
    None => return None
    Some(v) => v
  }
  iso_bitrate_of(bytes, ts_payload_duration(layout, pid))
}

///|
/// 一条基本流 → 轨（原注释：轨 ID = 基本 PID；时长 / 码率只在扫到文件尾且 PTS 单段时给）。
fn ts_track(s : TsStream, layout : TsLayout) -> Track {
  let codec_id = match s.registration {
    Some(reg) =>
      Some("stream_type 0x" + ts_hex2(s.stream_type) + ", registration " + reg)
    None => Some("stream_type 0x" + ts_hex2(s.stream_type))
  }
  let ac3 = s.stream_type == 0x81 && s.ac3
  let eac3 = s.stream_type == 0x87 && s.eac3
  let kind = if ac3 || eac3 { 1 } else { ts_kind(s.stream_type) }
  match kind {
    0 =>
      Track::Video({
        id: s.pid,
        codec: ts_codec(s.stream_type),
        codec_id,
        title: None,
        language: None,
        // 载荷事实（ts_payload）：扫到文件尾且单段时，时长 = 排序后 PTS 跨度 + 唯一间隔（90 kHz）；
        // 码率 = 闭合 PES 的帧数据字节 × 8 ÷ 时长；任一证据缺 → None
        duration: ts_payload_duration(layout, s.pid),
        playback_duration: None,
        bitrate: ts_payload_bitrate(layout, s.pid),
        // 只给 SPS 可证的（见 ts_es.mbt）；没取到与接线前逐字相同
        width: match s.es {
          Some(e) => e.width
          None => 0
        },
        height: match s.es {
          Some(e) => e.height
          None => 0
        },
        // 1.7：SPS 编码尺寸（只在 ≠ 显示尺寸时给）
        stored_width: match s.es {
          Some(e) => e.stored_width
          None => None
        },
        stored_height: match s.es {
          Some(e) => e.stored_height
          None => None
        },
        // 帧率：SPS VUI timing_info 优先（精确声明），没有就取 PES 呈现时间戳节奏（ts_payload_frame_rate）
        frame_rate: match s.es {
          Some(e) =>
            match e.frame_rate {
              Some(v) => Some(v)
              None => ts_payload_frame_rate(layout, s.pid)
            }
          None => ts_payload_frame_rate(layout, s.pid)
        },
        bit_depth: match s.es {
          Some(e) => if e.bit_depth >= 0 { Some(e.bit_depth) } else { None }
          None => None
        },
        chroma_subsampling: match s.es {
          Some(e) => ts_es_chroma(e.chroma)
          None => None
        },
        // AVC 首个可信 SPS 的 VUI 色彩（原色 / 传递 / 矩阵 / 范围）随本质流一起写回、一起撤回；HEVC 只在 VUI 写了 video_signal_type 时有
        color: match s.es {
          Some(e) => e.color
          None => None
        },
        // 编码档位：与尺寸绑同一条 SPS（AVC 按 profile_idc / constraint 标志 / level_idc，HEVC 按 general_* 三个字段）
        profile: match s.es {
          Some(e) => e.profile
          None => None
        },
        level: match s.es {
          Some(e) => e.level
          None => None
        },
        tier: match s.es {
          Some(e) => e.tier
          None => None
        },
        // 静态 HDR：TS / M2TS 本段不读 SEI 与描述符里的母版信息，留 None 不推断
        static_hdr: None,
        rotation: None,
        interlaced: match s.es {
          Some(e) => e.progressive
          None => None
        },
        // mp4_timing1：0.5 起视频轨多一个可选键；TS 的计时事实走 ts_timing 标签，不进这个对象 → None
        sampling: None,
        created: None,
        modified: None,
        ref_frames: match s.es {
          Some(e) => e.ref_frames
          None => None
        },
        // 1.3：PPS 的 entropy_coding_mode_flag（SPS 之后同一缓冲里的首条 PPS）
        cabac: match s.es {
          Some(e) => e.cabac
          None => None
        },
        matrix_default: match s.es {
          Some(e) => e.matrix_default
          None => None
        },
        alternate_group: None,
        stream_size: None,
        default: None,
        forced: None,
        bitrate_mode: None,
        mpeg2_gop_timecode: None,
        mpeg2_first_gop_closed: None,
        vbv_buffer_size: None,
        mpeg2_gop_length: None,
        mpeg2_b_frames: None,
        mxf_wrapping: None,
        first_packet_order: None,
      })
    1 =>
      Track::Audio({
        id: s.pid,
        codec: if ac3 {
          Some("ac3")
        } else if eac3 {
          Some("eac3")
        } else {
          ts_codec(s.stream_type)
        },
        codec_id,
        title: None,
        language: s.language,
        // 源时长：AC-3 / E-AC-3 整条帧链的采样数 ÷ 采样率（PID 载荷当连续流数同步帧，链断 / 末帧不全不给）
        duration: match s.es {
          Some(e) =>
            match
              (ts_ac3_chain_samples(layout, s.pid, e, eac3~), e.sample_rate) {
              (Some(n), Some(rate)) if rate > 0 && n > 0L =>
                Duration::make(units=n, timescale=rate.to_int64())
              _ => None
            }
          None => None
        },
        playback_duration: None,
        // AC-3 声明码率：两帧互证后的首帧头 → 帧长 × 8 × 采样率 ÷ 1536（ETSI TS 102 366 表 4.13）；
        // E-AC-3 帧长逐帧可变、无声明码率 → 闭合 PES 的帧数据字节 × 8 ÷ 时长（与视频轨同一实测口径）；其它不给
        bitrate: match s.es {
          Some(e) =>
            if eac3 {
              match ts_payload_bytes_of(layout, s.pid) {
                None => None
                Some(bytes) =>
                  match ts_ac3_chain_duration(layout, s.pid, e, eac3~) {
                    None => None
                    Some(d) => iso_bitrate_of(bytes, Some(d))
                  }
              }
            } else {
              e.ac3_bitrate
            }
          None => None
        },
        // AC-3 两帧头互证后才给；没取到与接线前逐字相同
        channels: match s.es {
          Some(e) => e.channels
          None => None
        },
        sample_rate: match s.es {
          Some(e) => e.sample_rate
          None => None
        },
        bit_depth: None,
        // 每声道源采样数：AC-3 整条帧链数帧（帧数 × 1536；见 ts_ac3_chain_samples）；其它不给
        samples: match s.es {
          Some(e) => ts_ac3_chain_samples(layout, s.pid, e, eac3~)
          None => None
        },
        created: None,
        modified: None,
        ac3_acmod: match s.es {
          Some(e) => e.ac3_acmod
          None => None
        },
        // 1.5：AC-3 同步帧头 bsmod 的服务类型
        ac3_service_kind: match s.es {
          Some(e) => e.ac3_service_kind
          None => None
        },
        ac3_lfeon: match s.es {
          Some(e) => e.ac3_lfeon
          None => None
        },
        ac3_bsid: match s.es {
          Some(e) => e.ac3_bsid
          None => None
        },
        mp3_version: match s.es {
          Some(e) => e.mp3_version
          None => None
        },
        mp3_layer: match s.es {
          Some(e) => e.mp3_layer
          None => None
        },
        aac_profile: match s.es {
          Some(e) => e.aac_profile
          None => None
        },
        samples_per_frame: match s.es {
          Some(e) => e.samples_per_frame
          None => None
        },
        block_align: None,
        default: None,
        alternate_group: None,
        // 1.3：AC-3 的闭合 PES 帧数据字节（ts_payload_bytes_of，与 E-AC-3 码率同一来源）；其它音频不给
        stream_size: if ac3 {
          ts_payload_bytes_of(layout, s.pid)
        } else {
          None
        },
        aac_object_type: None,
        sbr: None,
        // 1.3：AC-3 同步帧链闭合 → 恒定码率；E-AC-3 帧长逐帧可变、MPEG 音频 / ADTS 不判
        bitrate_mode: if ac3 && !eac3 {
          Some("cbr")
        } else {
          None
        },
        encoder: None,
        mxf_wrapping: None,
        first_packet_order: None,
      })
    _ =>
      Track::Data({
        id: s.pid,
        codec: None,
        codec_id,
        title: None,
        language: None,
        duration: None,
        playback_duration: None,
        bitrate: None,
        handler: None,
        created: None,
        modified: None,
      })
  }
}

///|
/// 报告：只出 PMT 已到的节目的基本流（PAT 顺序、PMT 里的顺序）；标签记 transport_stream_id、每个节目的 PMT / PCR PID，
/// 扫描没走干净时记一条 psi_scan（截断 / 触上限 / 预算尽 / 失步 / 坏 CRC / 坏节）
fn ts_report(
  container~ : Container,
  file_size~ : Int64,
  layout : TsLayout,
) -> Report {
  // 文件尾——只在扫描真走到 EOF（eof_seen：PSI 已齐只看前缀 / 短读 / 坏同步 / 上限都算中止）时，无界视频 PES 没有
  // 「下一 PUSI」的到此结束，HEVC 把暂存的 SPS 事实收尾（有界 PES 没收齐不写）；然后仍按最终映射复核（PMT 新版本 / 变歧义若在最后一个包里到达，也要撤回）
  ts_es_eof(layout)
  ts_es_sweep(layout)
  let tracks : Array[Track] = []
  let tags : Array[Tag] = []
  if layout.tsid >= 0 {
    tags.push({ key: "transport_stream_id", value: layout.tsid.to_string(), })
  }
  for p in layout.programs {
    if p.version < 0 {
      continue
    }
    tags.push({
      key: "program " + p.number.to_string(),
      value: "pmt_pid " +
      ts_hex_pid(p.pmt_pid) +
      ", pcr_pid " +
      ts_hex_pid(p.pcr_pid),
    })
    for s in p.streams {
      tracks.push(ts_track(s, layout))
    }
  }
  match ts_scan_note(layout) {
    Some(note) => tags.push({ key: "psi_scan", value: note, })
    None => ()
  }
  // 第二段的标签（ts_packet_stats / pes <pid> / pcr <pid>）接在既有 PSI 标签之后，不改既有键值
  for tag in ts_timing_tags(layout, file_size~) {
    tags.push(tag)
  }
  {
    container,
    file_size,
    duration: None,
    bitrate: None,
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

///|
// MPEG-2 PS 的程序流映射（PSM，stream_id 0xBC）解析与映射（ps1）。
// 标准口径：ITU-T H.222.0 (10/2014) = ISO/IEC 13818-1:2015(E)，psspec1/验证记录/spec/h222_201410.txt 行号——
// 2.5.4 载于 stream_id 0xBC（4669–4672）、Table 2-41 语法（4682–4718）、2.5.4.2 语义（4724–4768：map_stream_id shall be 0xBC 4728、
// program_stream_map_length ≤ 1018 4730、current_next_indicator 4733–4735、version 5 位 +1 mod 32 4736–4740、
// elementary_stream_map_length 含 stream_type / es_id / es_info_length 4744–4746、stream_type 0x05 禁用 4747–4748、
// 0xFD 扩展流 4751–4766、CRC_32 整表含前缀余数 0 4767–4768 + Annex A 10723–10737）、Table 2-34（3883–3950）、
// 保留位全 1（2.1.64 行 967–969）。描述符只取注册 0x05 与 ISO 639 语言 0x0A（沿 ts.mbt 的 ts_descriptors）。
// 不猜：禁用类型 / 扩展流条目记进 dropped（其 PES 不算未映射也不出轨）；解析器是同步纯函数，计数由遍历层累加。

///|
/// PSM 里一条可报的基本流映射
priv struct PsEntry {
  stream_id : Int32
  stream_type : Int32
  /// 表内 / 跨版本证据矛盾时留空（不能任取首个）
  mut language : String?
  mut registration : String?
}

///|
/// 一版生效的程序流映射
priv struct PsMap {
  version : Int32
  entries : Array[PsEntry]
  /// PSM 列出但不报的流 ID（禁用类型 / 扩展流 / 表内冲突）：其 PES 不算未映射
  dropped : Array[Int32]
}

///|
/// PSM 解析结果：status 0 可套用 / 1 current_next 0 未生效 / 2 结构不合规 / 3 CRC 不过；其余是随表计数
priv struct PsPsmParsed {
  status : Int32
  map : PsMap
  /// 保留位不全为 1 的字节数（非致命，只记偏差）
  reserved_off : Int32
  /// stream_type 0x00 / 0x05 的条目数
  forbidden : Int32
  /// 0xFD 扩展流条目数
  ext : Int32
  /// 表内同一流 ID 映射到不同类型的个数
  inner_conflict : Int32
  /// 表内同一流 ID 同类型但语言 / 注册相互矛盾的个数（该字段留空）
  desc_conflict : Int32
}

///|
let ps_psm_ok : Int32 = 0

///|
let ps_psm_not_current : Int32 = 1

///|
let ps_psm_bad : Int32 = 2

///|
let ps_psm_bad_crc : Int32 = 3

///|
/// 大端 16 位
fn ps_u16(b : BytesView, at : Int32) -> Int32 {
  (b[at].to_int() << 8) | b[at + 1].to_int()
}

///|
/// 大端 32 位
fn ps_u32(b : BytesView, at : Int32) -> Int64 {
  (b[at].to_int().to_int64() << 24) |
  (b[at + 1].to_int().to_int64() << 16) |
  (b[at + 2].to_int().to_int64() << 8) |
  b[at + 3].to_int().to_int64()
}

///|
/// 条目内容相同（流 ID、类型、语言、注册都同）
fn ps_entry_same(a : PsEntry, b : PsEntry) -> Bool {
  a.stream_id == b.stream_id &&
  a.stream_type == b.stream_type &&
  a.language == b.language &&
  a.registration == b.registration
}

///|
/// 两版映射是否相同：条目数与逐条相同、且「列出但不报」的流 ID 集合也相同（dropped 不同 = 有效映射不同）
fn ps_map_same(a : PsMap, b : PsMap) -> Bool {
  if a.entries.length() != b.entries.length() ||
    a.dropped.length() != b.dropped.length() {
    return false
  }
  for i, e in a.entries {
    if !ps_entry_same(e, b.entries[i]) {
      return false
    }
  }
  // dropped 按插入顺序存；逐条比（同一表内不会重复 push 同一 ID）
  for i, d in a.dropped {
    if d != b.dropped[i] {
      return false
    }
  }
  true
}

///|
/// 在映射里找流 ID：返回条目下标，没有 -1
fn ps_map_index(map : PsMap, stream_id : Int32) -> Int32 {
  for i, e in map.entries {
    if e.stream_id == stream_id {
      return i.to_int()
    }
  }
  -1
}

///|
/// 流 ID 是否在「列出但不报」的名单里
fn ps_map_dropped(map : PsMap, stream_id : Int32) -> Bool {
  for d in map.dropped {
    if d == stream_id {
      return true
    }
  }
  false
}

///|
/// 解析整份 PSM（`pkt` = 24 位前缀 + 0xBC + 长度 + 体 + CRC_32，恰 6 + length 字节）：
/// ① 起始码与 map_stream_id 0xBC；② 长度 6..1018（4730）；③ 体 = 2 字节标志 + 2 info_length + 描述符 + 2 es_map_length + 条目 + 4 CRC
///    内外一致；④ 条目按 4 + info_length 分段、总长恰等于 es_map_length；⑤ 保留位（第 7 字节 bit5、第 8 字节高 7 位）全 1 只记偏差，
///    marker（第 8 字节 bit0）必须 1；⑥ 整表 CRC 余数 0（Annex A）；⑦ current_next 1 才生效；⑧ 条目：0x00 / 0x05 禁用、0xFD 扩展流不支持
///    → 进 dropped；其余按 Table 2-34 原值记。任何结构不对返回 status 2（不出轨、不猜）
fn ps_psm_parse(pkt : Bytes) -> PsPsmParsed {
  let empty : PsPsmParsed = {
    status: ps_psm_bad,
    map: { version: -1, entries: [], dropped: [], },
    reserved_off: 0,
    forbidden: 0,
    ext: 0,
    inner_conflict: 0,
    desc_conflict: 0,
  }
  if pkt.length() < 6 + 2 + 2 + 2 + 4 {
    return empty
  }
  if ps_u32(pkt, 0) != 0x000001BCL {
    return empty
  }
  let len = ps_u16(pkt, 4)
  // 长度字段 = 其后字节数；上限 1018（2.5.4.2）
  if len < 10 || len > 1018 || pkt.length() != 6 + len {
    return empty
  }
  let current_next = (pkt[6].to_int() >> 7) & 1
  let single_ext = (pkt[6].to_int() >> 6) & 1
  let version = pkt[6].to_int() & 0x1F
  let mut reserved_off = if (pkt[6].to_int() & 0x20) == 0 { 1 } else { 0 }
  // 第 8 字节：reserved 7 位（全 1）+ marker（必须 1）
  if (pkt[7].to_int() & 0x01) != 0x01 {
    return empty
  }
  if (pkt[7].to_int() & 0xFE) != 0xFE {
    reserved_off = reserved_off + 1
  }
  let info_len = ps_u16(pkt, 8)
  // es_map_length 字段本身必须落在表内（越界就不读）
  if 12 + info_len + 2 > pkt.length() {
    return { ..empty, reserved_off, }
  }
  // program_stream_info 的描述符序列须恰好填满（tag/len 逐对、无残字节）；只核结构不解析
  if info_len > 0 && !ps_descriptors_ok(pkt[10:10 + info_len]) {
    return { ..empty, reserved_off, }
  }
  let es_len = ps_u16(pkt, 10 + info_len)
  // 体：2（标志）+ 2 + info_len + 2 + es_len + 4（CRC）必须等于 len
  if 2 + 2 + info_len + 2 + es_len + 4 != len {
    return { ..empty, reserved_off, }
  }
  let es_start = 12 + info_len
  let es_end = es_start + es_len
  let entries : Array[PsEntry] = []
  let dropped : Array[Int32] = []
  let mut forbidden = 0
  let mut ext = 0
  let mut inner_conflict = 0
  let mut desc_conflict = 0
  let mut i = es_start
  while i < es_end {
    // stream_type 8 + elementary_stream_id 8 + elementary_stream_info_length 16
    if i + 4 > es_end {
      return { ..empty, reserved_off, }
    }
    let stream_type = pkt[i].to_int()
    let stream_id = pkt[i + 1].to_int()
    let info = ps_u16(pkt, i + 2)
    i = i + 4
    if i + info > es_end {
      return { ..empty, reserved_off, }
    }
    // ES 内描述符序列同样须恰好填满（ts_descriptors 碰越界只 break，不代表合法）
    if info > 0 && !ps_descriptors_ok(pkt[i:i + info]) {
      return { ..empty, reserved_off, }
    }
    // ts_descriptors 返回四元（后两项 = TS 的 0x81 AC-3 / 0x87 EAC-3 注册证据，只给 TS 轨构造用）；
    // PS 不套用 TS 私有流规则：这里只取注册 / 语言，后两项丢弃；PS 合法性仍由上面的 ps_descriptors_ok 先验把关
    let (registration, language, _, _) = if info > 0 {
      ts_descriptors(pkt[i:i + info])
    } else {
      (None, None, false, false)
    }
    if stream_id == 0xFD {
      // 扩展流：single_ext 1 时类型在 PES 扩展里、0 时靠伪描述符（4731–4766）——都不支持，宁缺
      ext = ext + 1
      dropped.push(stream_id)
    } else if stream_type == 0x00 || stream_type == 0x05 {
      // 0x05 在 PSM 里禁用（4747–4748）；0x00 是 Table 2-34 的 Reserved
      forbidden = forbidden + 1
      dropped.push(stream_id)
    } else {
      let at = ps_map_index({ version, entries, dropped, }, stream_id)
      if at < 0 {
        entries.push({ stream_id, stream_type, language, registration, })
      } else if entries[at].stream_type != stream_type {
        // 表内同一流 ID 两种类型：不猜，摘掉已有条目、整条不报
        inner_conflict = inner_conflict + 1
        ignore(entries.remove(at))
        dropped.push(stream_id)
      } else if entries[at].language != language ||
        entries[at].registration != registration {
        // 表内同 ID 同类型但语言 / 注册相互矛盾：该字段留空（不能任取首个），轨照报
        desc_conflict = desc_conflict + 1
        if entries[at].language != language {
          entries[at].language = None
        }
        if entries[at].registration != registration {
          entries[at].registration = None
        }
      }
      ignore(single_ext)
    }
    i = i + info
  }
  if i != es_end {
    return { ..empty, reserved_off, }
  }
  // 结构全对之后再核整表 CRC_32（前缀到 CRC_32 末，Annex A；算法沿 ts.mbt 的 ts_crc32，同一多项式与初值），余数必须 0
  if ts_crc32(pkt[:]) != 0L {
    return { ..empty, status: ps_psm_bad_crc, reserved_off, }
  }
  if current_next != 1 {
    return {
      status: ps_psm_not_current,
      map: { version, entries, dropped, },
      reserved_off,
      forbidden,
      ext,
      inner_conflict,
      desc_conflict,
    }
  }
  {
    status: ps_psm_ok,
    map: { version, entries, dropped, },
    reserved_off,
    forbidden,
    ext,
    inner_conflict,
    desc_conflict,
  }
}

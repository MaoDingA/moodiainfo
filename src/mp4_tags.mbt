// mp4_tags.mbt — moov 全局文本标签 → Report.tags（只读元数据，同步纯函数）。
//
// 三种有据布局，都只认 moov 顶层（trak 内的 udta / meta 不算影片标签）：
//   A. iTunes 风格：moov[/udta]/meta（FullBox，4 字节 ver/flags）/hdlr(handler_type = mdir)/ilst/<键>/data
//      data 体：type(4) + locale(4) + 载荷；type 1 = UTF-8、2 = 带BOM 的 UTF-16（BOM 定字节序）；其余（0 二进制 / 13 JPEG / 14 PNG / 21 整数…）跳过。
//      hdlr 的 handler_type 是 mdta → 按布局 C 解；其它 handler_type → 整个 meta 不解。
//   B. QuickTime 传统：moov/udta/<©xxx>：体 = 16 位字节长 + 16 位语言 + 文本（BOM FEFF → UTF-16BE、FFFE → UTF-16LE，否则 UTF-8）。
//      字节长与体剩余不一致 → 不解（不猜）。
//   C. QuickTime mdta（Apple「QuickTime File Format」Metadata atoms and types，developer.apple.com/documentation/quicktime-file-format）：
//      moov/meta/hdlr(handler_type = mdta)/keys/ilst/<条目>/data。meta 的盒形两种都认（见 iso_parse_meta）：Apple 图里 meta 是普通盒
//      （Size/Type 后直接 hdlr，无 ver/flags）；ISO 14496-12 的 meta 是 FullBox（4 字节 ver/flags 后子盒；ffmpeg / iTunes 的 mdir 真文件即此形——
//      只证明 mdir 布局的 FullBox 形与 udta 位置，不证明 mdta 布局；mdta 的 FullBox / udta 归属仍待实样证据）。
//      keys（FullBox，版本必须 0）：entry_count(4) 后逐条 key_size(4，含自身 8 字节) key_namespace(4) key_value[key_size−8]；索引 1 起、0 保留。
//      ilst 条目的盒类型 = keys 的索引（4 字节大端）；'mdta' 命名空间且名字是合格 UTF-8 文本的条目才有名，其它命名空间 / 不合格名字 → 占位（索引照占、不报）。
//      按 Apple 图核顺序：hdlr 是 meta 首子盒，keys 在 ilst 前，keys / ilst 各恰一个，keys 声明条数 = 实际条数；不满足 → 整个 meta 不解（不猜）。
//      键 = keys 里的原名（如 com.apple.quicktime.title），不翻译、不映射；值按 data 的 type 走与 A 相同的解码与限额。
// 键按原始 4 字节：可打印 ASCII 原样，0xA9 记成 ©（U+00A9），其它不可打印 → 整条跳过；重复键按出现顺序各记一条。
// 解码严格：UTF-8 用 @utf8.decode（非法序列整条丢）、UTF-16 孤代理 / 非 BOM 字节序不定整条丢；含控制字符（除 \\t \\n \\r）或解完为空的值不报。
// 限额：单值原始载荷 ≤ iso_tags_max_value 字节（超了整条不报）、总条数 ≤ iso_tags_max_count；每个盒都用 iso_box_header 并以父尾为界。

///|
/// 单条标签原始载荷上限（字节）；超了整条不报（不截半截值当事实）
let iso_tags_max_value : Int32 = 4096

///|
/// 影片级标签总条数上限
let iso_tags_max_count : Int32 = 128

///|
/// mdta keys 表最多存下的键数（防巨量声明分配：超出的条目只核长度不存，索引超出即不认）
let iso_keys_max_count : Int32 = 1024

///|
/// mdta 键名字节上限（超了该键占位：索引照占、不报）
let iso_keys_max_name : Int32 = 256

///|
/// 4 字节盒类型 → 原始键：可打印 ASCII 原样、0xA9 → ©；其它不可打印 → None（整条跳过）
fn iso_tag_key(data : Bytes, at : Int32) -> String? {
  let mut out = ""
  let mut i = 0
  while i < 4 {
    let b = data[at + i].to_int()
    if b >= 0x20 && b <= 0x7E {
      out = out + id3_char(b).to_string()
    } else if b == 0xA9 {
      out = out + "\u{00A9}"
    } else {
      return None
    }
    i = i + 1
  }
  Some(out)
}

///|
/// 解码后的文本能不能报：非空且不含控制字符（\\t \\n \\r 除外）与 C01 控制区
fn iso_tag_text_ok(s : String) -> Bool {
  if s.length() == 0 {
    return false
  }
  for c in s {
    let cp = c.to_int()
    let keep = cp == 9 ||
      cp == 10 ||
      cp == 13 ||
      (cp >= 0x20 && cp != 0x7F && !(cp >= 0x80 && cp <= 0x9F))
    if !keep {
      return false
    }
  }
  true
}

///|
/// UTF-16 一段（严格）：代理对合成；孤代理、非法码点、空段 → None。字节序由调用处按 BOM 定。
fn iso_tag_utf16(
  data : Bytes,
  at~ : Int32,
  stop~ : Int32,
  be~ : Bool,
) -> String? {
  let out = StringBuilder()
  let mut i = at
  while i + 1 < stop {
    let hi = if be { data[i] } else { data[i + 1] }
    let lo = if be { data[i + 1] } else { data[i] }
    let u = hi.to_int() * 256 + lo.to_int()
    let mut cp = u
    if u >= 0xD800 && u <= 0xDBFF {
      // 高代理必须紧跟低代理
      if i + 3 >= stop {
        return None
      }
      let hi2 = if be { data[i + 2] } else { data[i + 3] }
      let lo2 = if be { data[i + 3] } else { data[i + 2] }
      let low = hi2.to_int() * 256 + lo2.to_int()
      if low < 0xDC00 || low > 0xDFFF {
        return None
      }
      cp = 0x10000 + ((u - 0xD800) << 10) + (low - 0xDC00)
      i = i + 2
    } else if u >= 0xDC00 && u <= 0xDFFF {
      return None
    }
    match cp.to_char() {
      Some(c) => out.write_char(c)
      None => return None
    }
    i = i + 2
  }
  let s = out.to_string()
  if s.length() == 0 {
    None
  } else {
    Some(s)
  }
}

///|
/// UTF-8 一段（严格）：非法序列 → None（标准库 decode 对 BOM 默认剥掉）
fn iso_tag_utf8(view : BytesView) -> String? {
  try {
    let s = @utf8.decode(view)
    if s.length() == 0 {
      None
    } else {
      Some(s)
    }
  } catch {
    _ => None
  }
}

///|
/// 载荷按 BOM 定编码并严格解码：FEFF → UTF-16BE、FFFE → UTF-16LE、EFBBBF → UTF-8（标准库剥 BOM）、无 BOM → UTF-8
fn iso_tag_decode(
  data : Bytes,
  at~ : Int32,
  stop~ : Int32,
  utf16~ : Bool,
) -> String? {
  if stop - at < 1 {
    return None
  }
  if utf16 {
    // type 2：规范是带 BOM 的 UTF-16，没有 BOM 字节序不定 → 不解
    if stop - at >= 2 {
      let b0 = data[at].to_int()
      let b1 = data[at + 1].to_int()
      if b0 == 0xFE && b1 == 0xFF {
        return iso_tag_utf16(data, at=at + 2, stop~, be=true)
      }
      if b0 == 0xFF && b1 == 0xFE {
        return iso_tag_utf16(data, at=at + 2, stop~, be=false)
      }
    }
    return None
  }
  if stop - at >= 2 {
    let b0 = data[at].to_int()
    let b1 = data[at + 1].to_int()
    if b0 == 0xFE && b1 == 0xFF {
      return iso_tag_utf16(data, at=at + 2, stop~, be=true)
    }
    if b0 == 0xFF && b1 == 0xFE {
      return iso_tag_utf16(data, at=at + 2, stop~, be=false)
    }
  }
  iso_tag_utf8(data[at:stop])
}

///|
/// 记一条：解得出、文本合格、未超总条数才 push
fn iso_tag_push(
  out : Array[Tag],
  data : Bytes,
  at~ : Int32,
  stop~ : Int32,
  utf16~ : Bool,
  key~ : String,
) -> Unit {
  if out.length() >= iso_tags_max_count {
    return
  }
  if stop <= at || stop - at > iso_tags_max_value {
    return
  }
  match iso_tag_decode(data, at~, stop~, utf16~) {
    Some(s) => if iso_tag_text_ok(s) { out.push({ key, value: s, }) }
    None => ()
  }
}

///|
/// 以 [start, end) 走子盒，逐个回调 (体起点, 体终点, 类型起点)；头读不出、**原始 size 字段为 0**（iso_box_header 会把它展开到剩余长度，
/// 这里按原始值判）、声明越过 end 都停
fn iso_tag_walk(
  data : Bytes,
  start : Int32,
  end : Int32,
  visit : (Int32, Int32, Int32) -> Bool,
) -> Unit {
  let end64 = end.to_int64()
  let mut cp = start
  while cp + 8 <= end {
    let mut stop = false
    match iso_box_header(data, cp, length=end64) {
      None => stop = true
      Some((hdr, sz)) =>
        if iso_uint(data, cp, 4) == 0L ||
          sz > end64 - cp.to_int64() ||
          cp.to_int64() + hdr > end64 {
          stop = true
        } else {
          let cend = cp.to_int64() + sz
          stop = !visit(cp + hdr.to_int(), cend.to_int(), cp + 4)
          cp = cend.to_int()
        }
    }
    if stop {
      return
    }
  }
}

///|
/// 一个 ilst 条目里的 data 盒逐个记（多个 data / 重复键按顺序各一条；非文本 data 跳过）；mdir 与 mdta 共用
fn iso_parse_item_datas(
  data : Bytes,
  bs : Int32,
  be : Int32,
  key~ : String,
  out : Array[Tag],
) -> Unit {
  iso_tag_walk(data, bs, be, fn(dbs, dbe, dtat) {
    if iso_fourcc(data, dtat) == "data" && dbe - dbs >= 8 {
      let dtype = iso_uint(data, dbs, 4).to_int()
      if dtype == 1 {
        iso_tag_push(out, data, at=dbs + 8, stop=dbe, utf16=false, key~)
      } else if dtype == 2 {
        iso_tag_push(out, data, at=dbs + 8, stop=dbe, utf16=true, key~)
      }
    }
    out.length() < iso_tags_max_count
  })
}

///|
/// ilst（mdir）：每个子盒的键 = 原始 4 字节
fn iso_parse_ilst(
  data : Bytes,
  start : Int32,
  end : Int32,
  out : Array[Tag],
) -> Unit {
  iso_tag_walk(data, start, end, fn(bs, be, tat) {
    match iso_tag_key(data, tat) {
      None => true
      Some(k) => {
        iso_parse_item_datas(data, bs, be, key=k, out)
        out.length() < iso_tags_max_count
      }
    }
  })
}

///|
/// mdta 键名：'mdta' 命名空间、长度 1..=iso_keys_max_name、严格 UTF-8、非空且不含控制字符 → Some(名)；否则 None（占位）
fn iso_key_name(view : BytesView, len~ : Int32) -> String? {
  if len < 1 || len > iso_keys_max_name {
    return None
  }
  match iso_tag_utf8(view) {
    Some(s) => if iso_tag_text_ok(s) { Some(s) } else { None }
    None => None
  }
}

///|
/// mdta 的 keys 表（Apple：FullBox 版本 0；entry_count 后逐条 key_size / key_namespace / key_value[key_size−8]，索引 1 起、0 保留）。
/// 按盒尾线性扫，不按声明条数分配；每条长度损坏（< 8 / 越过盒尾）→ 停；结束时游标须恰在盒尾（尾随残片不当完整表），
/// 且声明条数 = 实际走过条数；任一不满足 → false（整个 meta 不解）。
/// 存表：'mdta' 且名字合格 → Some(名)；其它命名空间 / 名字不合格 → None（索引照占）；超出 iso_keys_max_count 的条目只核长度不存。
fn iso_parse_keys(
  data : Bytes,
  start : Int32,
  end : Int32,
  table : Array[String?],
) -> Bool {
  if end - start < 8 || iso_byte(data, start) != 0 {
    return false
  }
  let declared = iso_uint(data, start + 4, 4)
  let end64 = end.to_int64()
  let mut pos = start + 8
  let mut total = 0
  let mut broken = false
  while !broken && pos + 8 <= end {
    let size64 = iso_uint(data, pos, 4)
    if size64 < 8 || pos.to_int64() + size64 > end64 {
      broken = true
    } else {
      let len = (size64 - 8).to_int()
      if table.length() < iso_keys_max_count {
        let name = if iso_fourcc(data, pos + 4) == "mdta" {
          iso_key_name(data[pos + 8:pos + 8 + len], len~)
        } else {
          None
        }
        table.push(name)
      }
      total = total + 1
      pos = pos + size64.to_int()
    }
  }
  // 游标恰在盒尾（无尾随残片）、无坏条、声明条数 = 实际条数
  !broken && pos.to_int64() == end64 && declared == total.to_int64()
}

///|
/// ilst（mdta）：条目盒类型 = keys 的 1 起索引（0 保留）；索引在表内且该条有名 → 条目里的 data 按原规则记（键 = 名）；其余条目跳过
fn iso_parse_ilst_mdta(
  data : Bytes,
  start : Int32,
  end : Int32,
  table : Array[String?],
  out : Array[Tag],
) -> Unit {
  let n = table.length().to_int64()
  iso_tag_walk(data, start, end, fn(bs, be, tat) {
    let idx = iso_uint(data, tat, 4)
    if idx >= 1 && idx <= n {
      match table[idx.to_int() - 1] {
        Some(k) => iso_parse_item_datas(data, bs, be, key=k, out)
        None => ()
      }
    }
    out.length() < iso_tags_max_count
  })
}

///|
/// meta：盒形先判（见函数体首），再走子盒。hdlr 也是 FullBox（版本必须 0，体 ≥ 12：ver/flags 4 + pre_defined 4 + handler_type 4 在体 +8）；
/// 没有 hdlr / hdlr 短头 / hdlr 不是恰一个 / 两个 hdlr 类型不同（不管先后）→ 不解（缺失与损坏都不猜）。
/// handler_type = mdir → 只认 FullBox 形，ilst 交给 iso_parse_ilst（原行为不变：取最后一个 ilst，keys 不看、顺序与遍历是否走完都不核）；
/// handler_type = mdta → 按 Apple 图核：遍历走到 meta 尾（中途坏盒 / 截断的重复 keys 或 hdlr 都不当唯一表）、hdlr 是首子盒、
/// keys 在 ilst 前、keys / ilst 各恰一个、keys 表自洽（iso_parse_keys）→ ilst 按索引关联；不满足 → 不解。
fn iso_parse_meta(
  data : Bytes,
  start : Int32,
  end : Int32,
  out : Array[Tag],
) -> Unit {
  // 盒形判定（不猜偏移、不给非法版本回退）：
  //   ① Apple QTFF 图：meta 是普通盒，Size/Type 后直接 hdlr —— 体首是一个头完好、声明不越过 meta 尾、类型 hdlr 的子盒 → 子盒从 start 起；
  //   ② ISO 14496-12 / MP4RA 登记（meta = Metadata container, ISO）：meta 是 FullBox —— 体首字节是版本且为 0 → 子盒从 start+4 起
  //      （flags 不核，与原 mdir 行为同；既有 ffmpeg / iTunes 的 mdir 真文件即此形，mp4tags1——只证明 mdir 的 FullBox 形 / udta 位置，不证明 mdta 布局）；
  //   都不是 → 不解。① 要求 +4 处恰是 'hdlr'：FullBox 形下 +4 是首子盒的 size 字段，合法子盒不会是 'hdlr'；版本非 0 的 FullBox 进不了 ②，也凑不出 ①。
  let end64 = end.to_int64()
  let plain = match iso_box_header(data, start, length=end64) {
    None => false
    Some((_, sz)) =>
      sz >= 8L &&
      start.to_int64() + sz <= end64 &&
      iso_fourcc(data, start + 4) == "hdlr"
  }
  let kids = if plain {
    start
  } else if end - start >= 4 && iso_byte(data, start) == 0 {
    start + 4
  } else {
    return
  }
  let mut handler = ""
  let mut hdlr_seen = 0
  let mut hdlr_bad = false
  let mut ilst_at = -1
  let mut ilst_end = -1
  let mut ilst_seen = 0
  let mut keys_at = -1
  let mut keys_end = -1
  let mut keys_seen = 0
  let mut last_end = kids
  iso_tag_walk(data, kids, end, fn(bs, be, tat) {
    let t = iso_fourcc(data, tat)
    if t == "hdlr" {
      hdlr_seen = hdlr_seen + 1
      if be - bs < 12 || iso_byte(data, bs) != 0 {
        hdlr_bad = true
      } else {
        let h = iso_fourcc(data, bs + 8)
        if handler != "" && handler != h {
          hdlr_bad = true
        }
        handler = h
      }
    } else if t == "ilst" {
      ilst_at = bs
      ilst_end = be
      ilst_seen = ilst_seen + 1
    } else if t == "keys" {
      keys_at = bs
      keys_end = be
      keys_seen = keys_seen + 1
    }
    last_end = be
    true
  })
  if hdlr_bad || hdlr_seen != 1 {
    return
  }
  if handler == "mdir" {
    // mdir 只认 FullBox 形（原行为；普通盒形 + mdir 无依据，照旧不解）
    if plain || ilst_at < 0 {
      return
    }
    iso_parse_ilst(data, ilst_at, ilst_end, out)
    return
  }
  if handler == "mdta" {
    // 遍历没走到 meta 尾：中途有坏盒（如截断的重复 keys / hdlr）或尾随残片 → 不当唯一表
    if last_end != end {
      return
    }
    let hdlr_first = kids + 8 <= end && iso_fourcc(data, kids + 4) == "hdlr"
    if !hdlr_first || keys_seen != 1 || ilst_seen != 1 || keys_at > ilst_at {
      return
    }
    let table : Array[String?] = []
    if !iso_parse_keys(data, keys_at, keys_end, table) {
      return
    }
    iso_parse_ilst_mdta(data, ilst_at, ilst_end, table, out)
  }
}

///|
/// QuickTime 传统 udta 文本盒：体 = 16 位字节长 + 16 位语言 + 文本；字节长与体剩余不一致 → 不解
fn iso_parse_qt_text(
  data : Bytes,
  start : Int32,
  end : Int32,
  tat : Int32,
  out : Array[Tag],
) -> Unit {
  let key = iso_tag_key(data, tat)
  if key is None || end - start < 2 {
    return
  }
  let len = iso_uint(data, start, 2).to_int()
  let text_at = start + 4
  let avail = end - text_at
  if len < 1 || len != avail {
    return
  }
  iso_tag_push(
    out,
    data,
    at=text_at,
    stop=text_at + len,
    utf16=false,
    key=key.unwrap(),
  )
}

///|
/// moov 顶层 → 影片标签：直接子盒 udta（QuickTime 文本 + 内层 meta）与 meta（iTunes）；trak 等不下钻
fn iso_parse_moov_tags(
  data : Bytes,
  start : Int32,
  end : Int32,
  out : Array[Tag],
) -> Unit {
  iso_tag_walk(data, start, end, fn(bs, be, tat) {
    let t = iso_fourcc(data, tat)
    if t == "meta" {
      iso_parse_meta(data, bs, be, out)
    } else if t == "udta" {
      iso_tag_walk(data, bs, be, fn(ubs, ube, utat) {
        let ut = iso_fourcc(data, utat)
        if ut == "meta" {
          iso_parse_meta(data, ubs, ube, out)
        } else if data[utat].to_int() == 0xA9 {
          // © 开头的传统文本盒（iso_fourcc 把 0xA9 记成 ?，这里按原字节判）
          iso_parse_qt_text(data, ubs, ube, utat, out)
        }
        out.length() < iso_tags_max_count
      })
    }
    out.length() < iso_tags_max_count
  })
}

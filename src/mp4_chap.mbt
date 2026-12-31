// mp4_chap.mbt — QuickTime 章节列表（tref/chap → 文本章节轨）→ Report.chapters（同步部分；读样本由 probe.mbt 的异步层做）。
//
// 依据：Apple「QuickTime File Format」的 Chapter lists 与 Text sample data 两页（原句摘录见 mp4chap1/验证记录/06_spec/10_quotes.txt）。
// 按规范的意思（不照录）：章节列表就是一条文本轨、每章一个样本，样本的显示时间就是章节起点；要有一条「已启用」轨用 chap 轨引用指向它，
// 多个章节列表时取找到的第一个；样本体是 16 位字节长 + 文本，文本之后可以再跟若干个附加 atom（绘制 / 检索用）。
// 规范没说最后一章何时结束 → 这里不猜，end 只取下一章的起点。
// 认定规则（本实现）：只认「已启用且 id > 0」的轨发出的 chap 引用，引用的 track_ID 要 > 0 且在 moov 的全部轨里恰好一条（按 id 数、不分 handler——
// 同号一条 text 一条别的也算不唯一）；被引用轨必须 handler = text、自己不再发 chap 引用（环 / 自引不算）；普通字幕轨（没被引用的 text 轨）不混入。
// 样本表：起点由 stts 条目展开（条目 ≤ iso_chap_max_entries、表可信、stsd 结构与计数可信、stsc 选中的是第 1 条描述且首条目类型是 text——
// 选到第 2 条以上没法证明那条的类型，不猜；偏移 + 尺寸的加法先核剩余），时间基用章节轨 mdhd 的 timescale；有编辑表时只做能精确换算的映射
// （倍率必须正好 1.0、media_time 只许 ≥ 0 或 −1〔空编辑〕、各编辑按 media 起点排好后不得重复、不得重叠；乘加前先核剩余免得 Int64 回绕；
// 不满足任一条 → 整个章节列表不报、轨仍认定）。
// 读样本：每章样本若与别的轨的样本实现重叠（按各自索引算的区间），不读——伪装成章节、实为音视频载荷的字节不当标题。
// 文本编码按 mp4_tags.mbt 同一口径（BOM FEFF → UTF-16BE、FFFE → UTF-16LE，否则 UTF-8 严格）；这是本项目的约定，不是那两页的说法。

///|
/// 章节条目上限（stts 条目数与展开后的章节数都用它）
let iso_chap_max_entries : Int32 = 4096

///|
/// 单条章节文本的样本字节上限；超过的不读文本（起点照报、标题留空）
let iso_chap_max_text : Int32 = 4096

///|
/// 一条轨的 chap 引用条数上限
let iso_chap_max_refs : Int32 = 64

///|
/// 别的轨的样本实现间总数上限（核「章节样本不落在别的轨的载荷里」用；超出就不展开、按不重叠处理，只记 cap 命中）
let iso_chap_other_ranges_cap : Int64 = 1_000_000L

///|
/// 认定章节文本轨：按 moov 顺序找第一条「已启用、id > 0 且带 chap 引用」的轨，取它第一个能解析的引用——引用的 id > 0、在全部轨里恰好一条、
/// 那一条 handler = text、自己没有 chap 引用、不是引用者自己；认定后给它打 is_chapter。id → 条数 / 首下标只建一次（不随引用逐条重扫全部轨）。
/// 返回被引用轨（找不到 None）。
fn iso_chapter_pick(traks : Array[TrakInfo]) -> TrakInfo? {
  // id → (出现次数, 首下标)：全部轨、不分 handler；id 0 不算
  let times : Map[Int32, Int32] = Map([])
  let first : Map[Int32, Int32] = Map([])
  let mut i = 0
  while i < traks.length() {
    let id = traks[i].id
    if id > 0 {
      match times.get(id) {
        None => {
          times.set(id, 1)
          first.set(id, i)
        }
        Some(n) => times.set(id, n + 1)
      }
    }
    i = i + 1
  }
  let mut found : TrakInfo? = None
  for t in traks {
    if found is Some(_) {
      break
    }
    // 引用者自己也要有合法 id（只有 flags 没 id 的 tkhd → id 0 → 它的引用不算）
    if t.id <= 0 || !t.info.tkhd_enabled || t.info.chap_refs.length() == 0 {
      continue
    }
    for rid in t.info.chap_refs {
      if found is Some(_) {
        break
      }
      // 引用 0 号 / 没这个 id / 同号多条 → 目标不唯一，不猜
      if rid <= 0 {
        continue
      }
      let n = match times.get(rid) {
        None => -1
        Some(v) => v
      }
      if n != 1 {
        continue
      }
      // 唯一：直接按下标取，不重扫
      match first.get(rid) {
        None => ()
        Some(idx) => {
          let c = traks[idx]
          if c.info.handler == "text" &&
            c.info.chap_refs.length() == 0 &&
            c.id != t.id {
            c.info.is_chapter = true
            found = Some(c)
          }
        }
      }
    }
  }
  found
}

///|
/// 一个章节样本：文件偏移、字节数、媒体时间基上的起点
priv struct IsoChapSample {
  offset : Int64
  size : Int32
  start : Int64
}

///|
/// 展开章节轨的样本表：(offset, size, start)。要求 stts 条目已记且可信、stsd 结构与条目计数可信、首条目类型是 text、stsc 选的是第 1 条描述、
/// 索引可信、样本数与 stts 展开数一致；样本数 ≤ iso_chap_max_entries；偏移 = 块起点 + 块内前面样本的尺寸和（加前先核剩余）。
/// 任一条不满足 → None（不猜；轨本身已认定，不受影响）。
fn iso_chapter_samples(t : TrakInfo) -> Array[IsoChapSample]? {
  let info = t.info
  if !info.stts_runs_ok ||
    info.stts_bad ||
    info.stts_seen == false ||
    info.stsd_bad ||
    !info.stsd_count_ok ||
    info.codec_id != "text" {
    return None
  }
  guard info.index is Some(idx) else { return None }
  if !idx.ok || idx.sample_count > iso_chap_max_entries.to_int64() {
    return None
  }
  // stsc 只能选第 1 条描述（首条目已核是 text）；选第 2 条以上没法证明那条的类型
  if idx.desc_max != 1 {
    return None
  }
  // 起点：按 stts 条目展开
  let starts : Array[Int64] = []
  let mut tcur = 0L
  for (cnt, delta) in info.stts_runs {
    if cnt < 0L || delta < 0L || cnt > iso_chap_max_entries.to_int64() {
      return None
    }
    let mut k = 0L
    while k < cnt {
      if starts.length() >= iso_chap_max_entries {
        return None
      }
      starts.push(tcur)
      if tcur > 9223372036854775807L - delta {
        return None
      }
      tcur = tcur + delta
      k = k + 1
    }
  }
  if starts.length().to_int64() != idx.sample_count ||
    idx.sizes.length().to_int64() != idx.sample_count {
    return None
  }
  // 偏移：逐块累计（先核剩余再加）
  let out : Array[IsoChapSample] = []
  let mut si = 0
  let mut ci = 0
  while ci < idx.chunks.length() {
    let per = idx.per_chunk[ci]
    if per < 0 || si + per > starts.length() {
      return None
    }
    let base = idx.chunks[ci]
    let mut off = base
    let mut k = 0
    while k < per {
      let sz = idx.sizes[si]
      if off < 0L || sz < 0 {
        return None
      }
      out.push({ offset: off, size: sz, start: starts[si], })
      if off > 9223372036854775807L - sz.to_int64() {
        return None
      }
      off = off + sz.to_int64()
      si = si + 1
      k = k + 1
    }
    ci = ci + 1
  }
  if si != starts.length() {
    return None
  }
  Some(out)
}

///|
/// 媒体时间 → 报告时间基的精确映射：返回 (timescale, 映射函数)。没有编辑表：timescale = mdhd 的，t 不变；
/// 有编辑表：倍率全部正好 1.0、media_time 只许 ≥ 0（或 −1 = 空编辑）、非空编辑按 media 起点排好后不得重复也不得重叠（前一段 media + 段长 > 后一段 media 即重叠），
/// 逐编辑累计段起点（影片时间基）；样本时间 t 必须落在某条编辑里，起点 = 段起点换到媒体基（seg × media_ts ÷ movie_ts 必须整除；乘之前先核剩余）
/// + (t − media_time)（减法先核大小、加法先核剩余）；空编辑只推段起点；
/// 编辑表坏 / 影片时间基无效 / 不整除 / 溢出 / t 落不进任何编辑 → None（整个章节列表不报）。
fn iso_chapter_time_base(t : TrakInfo) -> (Int32, (Int64) -> Int64?)? {
  let mts = t.info.timescale.to_int64()
  if mts <= 0L {
    return None
  }
  if !t.elst_present {
    return Some((mts.to_int(), fn(x : Int64) -> Int64? { Some(x) }))
  }
  if !t.elst_ok || t.movie_timescale <= 0 || t.elst.length() == 0 {
    return None
  }
  let movts = t.movie_timescale.to_int64()
  let int64_max = 9223372036854775807L
  // 每条非空编辑：(media_time, 媒体基段起点, 媒体基段长)；先按 movie 顺序累计段起点，再按 media 排序核重复 / 重叠
  let segs : Array[(Int64, Int64, Int64)] = []
  let mut acc = 0L
  for (seg, media, rate) in t.elst {
    // 倍率必须正好 1.0（0x00010000）；media_time 只许 ≥ 0 或 −1
    if rate != 0x00010000 || media < -1L {
      return None
    }
    if seg < 0L || seg > int64_max / mts {
      return None
    }
    let seg_m = seg * mts
    if seg_m % movts != 0L {
      return None
    }
    if acc > int64_max - seg || acc > int64_max / mts {
      return None
    }
    let acc_m = acc * mts
    if acc_m % movts != 0L {
      return None
    }
    if media >= 0L {
      segs.push((media, acc_m / movts, seg_m / movts))
    }
    acc = acc + seg
  }
  // 按 media 起点排序后一遍扫：重复（相邻 media 相等）或重叠（前一段还没结束就开下一段）都不认（元组默认字典序 = 先 media）
  let order : Array[(Int64, Int64, Int64)] = Array::makei(segs.length(), fn(i) {
    segs[i]
  })
  order.sort()
  let mut j = 1
  while j < order.length() {
    let (m0, _, len0) = order[j - 1]
    let (m1, _, _) = order[j]
    // 重复：m1 == m0；重叠：m1 − m0 < len0（减法不回绕：m1 ≥ m0）
    if m1 == m0 || m1 - m0 < len0 {
      return None
    }
    j = j + 1
  }
  let map = fn(x : Int64) -> Int64? {
    // 已按 media 排序：二分找最后一条 media ≤ x 的编辑，再核是否落在段内
    let mut lo = 0
    let mut hi = order.length()
    while lo < hi {
      let mid = (lo + hi) / 2
      if order[mid].0 <= x {
        lo = mid + 1
      } else {
        hi = mid
      }
    }
    if lo == 0 {
      return None
    }
    let (media, seg_start, seg_len) = order[lo - 1]
    // 先核大小再减：x − media 不会回绕；段长比较用减法，不做 media + seg_len
    if x >= media && x - media < seg_len {
      let d = x - media
      // 加法先核剩余
      if seg_start > int64_max - d {
        return None
      }
      Some(seg_start + d)
    } else {
      None
    }
  }
  Some((mts.to_int(), map))
}

///|
/// 别的轨（除 chapter_id 外）的样本实现间 [start, start+size)：普通轨按各自索引算（只用完整的块 / 每块样本数 / 尺寸，不读文件），
/// 分片轨按已证的 trun 载荷区间（mp4frag3：补上分片轨——它们没有索引，只有 moof 里的区间）。
/// 收完按起点排序并把相交的合并（mp4frag3：排序后按起点二分才对；此前按终点二分，[600,1000)、[650,660) 查 [700,710) 会漏）。
/// 条数超过 iso_chap_other_ranges_cap 就只收到上限；返回 (合并后的区间, 是否截断)——截断标志按合并前的原始条数算
/// （mp4frag3：合并会让条数变少，标志不能跟着丢；调用方按「核不完」处理）。
/// cap 是私有上限参数（mp4frag4：测试传小值走同一生产路径；生产调用不传、用 iso_chap_other_ranges_cap）。
fn iso_chap_other_ranges(
  traks : Array[TrakInfo],
  frags : Array[Frag],
  chapter_id : Int32,
  cap~ : Int64 = iso_chap_other_ranges_cap,
) -> (Array[(Int64, Int64)], Bool) {
  let out : Array[(Int64, Int64)] = []
  let int64_max = 9223372036854775807L
  for t in traks {
    if t.id == chapter_id {
      continue
    }
    guard t.info.index is Some(idx) else { continue }
    if !idx.ok {
      continue
    }
    let mut si = 0
    let mut ci = 0
    while ci < idx.chunks.length() && out.length().to_int64() < cap {
      let per = idx.per_chunk[ci]
      if per < 0 || si + per > idx.sizes.length() {
        break
      }
      let mut off = idx.chunks[ci]
      let mut k = 0
      while k < per && out.length().to_int64() < cap {
        let sz = idx.sizes[si].to_int64()
        if off < 0L || sz < 0L || off > int64_max - sz {
          break
        }
        out.push((off, off + sz))
        off = off + sz
        si = si + 1
        k = k + 1
      }
      ci = ci + 1
    }
  }
  for f in frags {
    if f.id == chapter_id {
      continue
    }
    for (s, e) in f.ranges {
      if out.length().to_int64() >= cap {
        break
      }
      out.push((s, e))
    }
  }
  // 截断标志按合并前的原始条数算（合并后条数会变少，标志不能丢）
  let truncated = out.length().to_int64() >= cap
  out.sort()
  // 合并相交（不含恰好相邻）：合并后区间两两不相交、起点 / 终点都单调
  let merged : Array[(Int64, Int64)] = []
  for (s, e) in out {
    if merged.length() > 0 {
      let (ps, pe) = merged[merged.length() - 1]
      if s < pe {
        // 相交（含被包）：取更远的终点
        merged[merged.length() - 1] = (ps, if e > pe { e } else { pe })
        continue
      }
    }
    merged.push((s, e))
  }
  (merged, truncated)
}

///|
/// 区间 [off, off+size) 是否与「已合并、两两不相交、起点与终点都单调」的区间表相交：
/// 二分找第一条终点 > off 的区间（终点单调所以可二分），再核它的起点 < off+size；恰好相邻（终点 == off）不算相交。off+size 先核剩余。
/// （mp4frag3 两处纠正：旧版按终点二分却喂的是未合并、只按起点排序的表，终点不单调 → [600,1000)、[650,660) 查 [700,710) 漏；
/// 第一版重写按「最后一条起点 ≤ off」找，章节起点在别轨区间之前（[695,705) 对 [700,760)）会漏。）
fn iso_chap_hits_range(
  ranges : Array[(Int64, Int64)],
  off : Int64,
  size : Int64,
) -> Bool {
  if off < 0L || size <= 0L || off > 9223372036854775807L - size {
    return false
  }
  let end = off + size
  // 二分：第一条 end > off
  let mut lo = 0
  let mut hi = ranges.length()
  while lo < hi {
    let mid = (lo + hi) / 2
    if ranges[mid].1 <= off {
      lo = mid + 1
    } else {
      hi = mid
    }
  }
  if lo < ranges.length() {
    let (s, _) = ranges[lo]
    return s < end
  }
  false
}

///|
/// 按样本声明的字节数核读到的内容（mp4frag4：把「读够没」从异步读路径里拆出来，同步可测）：
/// 读到的长度不等于要的（预算不足 / 短读 / 多读）→ None（不拿残缺或多余的字节猜标题）；够 → 解标题
fn iso_chap_title_of_read(sample : Bytes, want : Int32) -> String? {
  if sample.length() == want {
    iso_chapter_title(sample)
  } else {
    None
  }
}

///|
/// 章节样本 → 标题：16 位字节长 + 文本；文本之后可以跟若干附加 atom，每个 size ≥ 8 且恰好填满样本尾（坏尾 / 零长 / 截断 / 剩 1–7 字节都算坏）；
/// 长度超界 / 超 iso_chap_max_text / 解不出 / 含控制字符 / 空 → None（起点照报）
fn iso_chapter_title(sample : Bytes) -> String? {
  if sample.length() < 2 {
    return None
  }
  let n = iso_uint(sample, 0, 2).to_int()
  if n < 1 || n > iso_chap_max_text || 2 + n > sample.length() {
    return None
  }
  // 尾巴：按 atom 走到样本尾
  let end = sample.length()
  let mut pos = 2 + n
  while pos < end {
    if pos + 8 > end {
      return None
    }
    let sz = iso_uint(sample, pos, 4)
    if sz < 8L || sz > (end - pos).to_int64() {
      return None
    }
    pos = pos + sz.to_int()
  }
  match iso_tag_decode(sample, at=2, stop=2 + n, utf16=false) {
    Some(s) => if iso_tag_text_ok(s) { Some(s) } else { None }
    None => None
  }
}

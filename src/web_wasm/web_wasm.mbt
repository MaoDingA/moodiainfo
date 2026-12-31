///|
// web_wasm.mbt — 浏览器端 MoonBit 桥接核心（全目标可测；wasm 导出层在 web_wasm_ffi.wasm.mbt）。
// 宿主不把整部文件读进内存：浏览器按需把文件的一个个区间（页）推进 wasm 的页缓存，
// Reader 只从页缓存取字节；遇到没有的区间就记下「需要 [offset, len)」并让探测失败，
// 宿主补页后再试，直到不再缺页。所有跨边界缓冲区都是 wasm 侧分配、宿主按下标取地址直写。
// 只产出事实：探测报告 / 规范比对 / 两文件对比 / 目录盘点，不建议、不评分、不下结论。

///|
/// 结果信封的版本
pub let web_schema_version : String = "0.1"

///|
/// 页大小：缺页时按这个粒度向上取整向宿主要数据
pub let web_page_size : Int64 = 262144L

///|
/// 槽位数上限（单文件探测用 0 / 1；盘点可到 15）
pub let web_slot_count : Int32 = 16

///|
/// 一次探测里最多允许的缺页次数（防死循环）
pub let web_max_missing : Int32 = 64

///|
/// 缺页状态码：探测完成
pub let web_ok : Int32 = 0

///|
/// 缺页状态码：需要宿主补页后再调一次
pub let web_need_more : Int32 = 1

///|
/// 缺页状态码：槽位还没有探测结果（先 probe）
pub let web_no_report : Int32 = 2

///|
/// 缺页状态码：参数非法（槽位 / 缓冲区下标越界）
pub let web_bad_arg : Int32 = 3

///|
/// 缺页状态码：规范 JSON 非法
pub let web_bad_spec : Int32 = 4

///|
/// 一页：文件里从 `at` 开始的 `data`
pub(all) struct WebPage {
  at : Int64
  data : Bytes
}

///|
/// 一个文件槽位：名字、大小、页缓存、探测结果、读取计数
pub(all) struct WebSlot {
  handle : Int32
  name : String
  size : Int64
  pages : Array[WebPage]
  mut report : @moodiainfo.Report?
  mut bytes_read : Int64
  mut missing : Int32
  mut need_at : Int64
  mut need_len : Int64
}

///|
/// 全局状态：缓冲区表、槽位表、最近结果、盘点列表
priv struct WebState {
  bufs : Array[Bytes]
  slots : Array[Ref[WebSlot]?]
  mut result : Bytes
  inventory : Array[@moodiainfo.Report]
  inventory_names : Array[String]
}

///|
let g_web : Ref[WebState] = {
  let slots : Array[Ref[WebSlot]?] = []
  for _ in 0..<web_slot_count {
    slots.push(None)
  }
  Ref({ bufs: [], slots, result: b"", inventory: [], inventory_names: [], })
}

// ---------- 缓冲区 ----------

///|
/// 分配 `len` 字节的输入缓冲区，返回下标（宿主按下标取地址直写；`len` ≤ 0 或 > 64 MiB 返回 −1）
pub fn ww_alloc(len : Int32) -> Int32 {
  if len <= 0 || len > 67108864 {
    return -1
  }
  g_web.val.bufs.push(Bytes::make(len, b'\x00'))
  (g_web.val.bufs.length() - 1).to_int()
}

///|
/// 缓冲区长度（下标越界返回 −1）
pub fn ww_buf_len(idx : Int32) -> Int32 {
  if idx < 0 || idx >= g_web.val.bufs.length() {
    return -1
  }
  g_web.val.bufs[idx].length().to_int()
}

///|
/// 释放缓冲区（内容清空，下标保留；越界返回 3）
pub fn ww_free(idx : Int32) -> Int32 {
  if idx < 0 || idx >= g_web.val.bufs.length() {
    return web_bad_arg
  }
  g_web.val.bufs[idx] = b""
  web_ok
}

///|
/// 取缓冲区内容（测试用；越界返回空）
pub fn ww_buf(idx : Int32) -> Bytes {
  if idx < 0 || idx >= g_web.val.bufs.length() {
    return b""
  }
  g_web.val.bufs[idx]
}

///|
/// 用给定字节替换缓冲区内容（同包测试与内部用；wasm 宿主走地址直写不经这里；越界返回 3）
pub fn ww_fill(idx : Int32, data : Bytes) -> Int32 {
  if idx < 0 || idx >= g_web.val.bufs.length() {
    return web_bad_arg
  }
  g_web.val.bufs[idx] = data
  web_ok
}

///|
/// 取槽位快照（测试用：名字 / 大小 / 页数 / 读取计数 / 缺页需求）
pub fn ww_slot_info(
  handle : Int32,
) -> (String, Int64, Int32, Int64, Int64, Int64)? {
  match ww_slot(handle) {
    None => None
    Some(slot) =>
      Some(
        (
          slot.val.name,
          slot.val.size,
          slot.val.pages.length(),
          slot.val.bytes_read,
          slot.val.need_at,
          slot.val.need_len,
        ),
      )
  }
}

///|
/// 把文本放进新缓冲区，返回下标（测试与结果用）
pub fn ww_alloc_text(text : String) -> Int32 {
  g_web.val.bufs.push(@utf8.encode(text))
  (g_web.val.bufs.length() - 1).to_int()
}

///|
/// 最近一次结果（JSON 文本）所在的缓冲区下标；还没有结果返回 −1
pub fn ww_result() -> Int32 {
  if g_web.val.result.length() == 0 {
    return -1
  }
  g_web.val.bufs.push(g_web.val.result)
  let idx = (g_web.val.bufs.length() - 1).to_int()
  g_web.val.result = b""
  idx
}

///|
/// 把文本设为最近结果
fn ww_set_result(text : String) -> Unit {
  g_web.val.result = @utf8.encode(text)
}

///|
/// 错误信封（单行中文；事实，不带建议）
fn ww_error(code : Int32, message : String) -> Int32 {
  let m : Map[String, @json.Json] = Map([])
  m["schema_version"] = @json.Json::string(web_schema_version)
  m["ok"] = @json.Json::boolean(false)
  m["code"] = @json.Json::number(code.to_double())
  m["error"] = @json.Json::string(message)
  ww_set_result(@json.Json::object(m).stringify())
  code
}

// ---------- 槽位 ----------

///|
/// 打开槽位：登记文件名（缓冲区里的 UTF-8）与大小；清空页缓存与旧结果
pub fn ww_open(handle : Int32, size : Int64, name_idx : Int32) -> Int32 {
  if handle < 0 || handle >= web_slot_count {
    return ww_error(web_bad_arg, "槽位下标越界")
  }
  if size < 0L {
    return ww_error(web_bad_arg, "文件大小不能为负")
  }
  if name_idx < 0 || name_idx >= g_web.val.bufs.length() {
    return ww_error(web_bad_arg, "文件名缓冲区下标越界")
  }
  let name = @utf8.decode_lossy(g_web.val.bufs[name_idx])
  g_web.val.slots[handle] = Some(
    Ref({
      handle,
      name,
      size,
      pages: [],
      report: None,
      bytes_read: 0L,
      missing: 0,
      need_at: 0L,
      need_len: 0L,
    }),
  )
  web_ok
}

///|
/// 关闭槽位（释放页缓存与结果）
pub fn ww_close(handle : Int32) -> Int32 {
  if handle < 0 || handle >= web_slot_count {
    return web_bad_arg
  }
  g_web.val.slots[handle] = None
  web_ok
}

///|
/// 取槽位（内部）
fn ww_slot(handle : Int32) -> Ref[WebSlot]? {
  if handle < 0 || handle >= web_slot_count {
    return None
  }
  g_web.val.slots[handle]
}

///|
/// 把缓冲区 `idx` 的全部字节作为「从 `offset` 开始的一页」推进槽位页缓存（拷贝，宿主随后可释放）
pub fn ww_push_page(handle : Int32, offset : Int64, idx : Int32) -> Int32 {
  let slot = match ww_slot(handle) {
    None => return ww_error(web_bad_arg, "槽位未打开")
    Some(s) => s
  }
  if idx < 0 || idx >= g_web.val.bufs.length() {
    return ww_error(web_bad_arg, "页缓冲区下标越界")
  }
  let data = g_web.val.bufs[idx]
  if offset < 0L || offset >= slot.val.size || data.length() == 0 {
    return ww_error(web_bad_arg, "页区间不在文件内")
  }
  let keep = if offset + data.length().to_int64() > slot.val.size {
    (slot.val.size - offset).to_int()
  } else {
    data.length()
  }
  slot.val.pages.push({ at: offset, data: data[0:keep].to_owned(), })
  web_ok
}

///|
/// 清空槽位页缓存（换文件或重新开始时）
pub fn ww_clear_pages(handle : Int32) -> Int32 {
  match ww_slot(handle) {
    None => web_bad_arg
    Some(slot) => {
      slot.val.pages.clear()
      web_ok
    }
  }
}

///|
/// 槽位页数
pub fn ww_page_count(handle : Int32) -> Int32 {
  match ww_slot(handle) {
    None => -1
    Some(slot) => slot.val.pages.length().to_int()
  }
}

///|
/// 槽位文件大小（未打开返回 −1）
pub fn ww_size(handle : Int32) -> Int64 {
  match ww_slot(handle) {
    None => -1L
    Some(slot) => slot.val.size
  }
}

///|
/// 页缓存总字节数（= 宿主为这个文件实际读进来的字节，按页累加；未打开返回 −1）
pub fn ww_bytes_cached(handle : Int32) -> Int64 {
  match ww_slot(handle) {
    None => -1L
    Some(slot) => {
      let mut total = 0L
      for page in slot.val.pages {
        total += page.data.length().to_int64()
      }
      total
    }
  }
}

///|
/// 探测实际从页缓存取走的字节数（按读取次数累加，同一区间重复读也计；未打开返回 −1）
pub fn ww_bytes_read(handle : Int32) -> Int64 {
  match ww_slot(handle) {
    None => -1L
    Some(slot) => slot.val.bytes_read
  }
}

///|
/// 最近一次缺页：宿主应补读的起点
pub fn ww_need_at(handle : Int32) -> Int64 {
  match ww_slot(handle) {
    None => -1L
    Some(slot) => slot.val.need_at
  }
}

///|
/// 最近一次缺页：宿主应补读的长度
pub fn ww_need_len(handle : Int32) -> Int64 {
  match ww_slot(handle) {
    None => -1L
    Some(slot) => slot.val.need_len
  }
}

///|
/// 槽位探测结果（测试用；未探测为 None）
pub fn ww_report(handle : Int32) -> @moodiainfo.Report? {
  match ww_slot(handle) {
    None => None
    Some(slot) => slot.val.report
  }
}

///|
/// 取槽位的页缓存读取器（测试用；未打开为 None）
pub fn ww_reader(handle : Int32) -> WebReader? {
  match ww_slot(handle) {
    None => None
    Some(slot) => Some(WebReader::{ slot, })
  }
}

// ---------- Reader ----------

///|
/// 页缓存读取器：实现 `@moodiainfo.Reader`，只从槽位页缓存取字节，缺页记需求并抛 I/O 错误
pub(all) struct WebReader {
  slot : Ref[WebSlot]
}

///|
/// 把缺页需求按页对齐写入槽位（至少一页；要读的窗口更大就覆盖整个窗口）
fn ww_mark_missing(slot : Ref[WebSlot], at : Int64, n : Int32) -> Unit {
  let page_start = at / web_page_size * web_page_size
  let want_end = at + n.to_int64()
  let aligned_end = (want_end + web_page_size - 1L) /
    web_page_size *
    web_page_size
  let end = if aligned_end > slot.val.size {
    slot.val.size
  } else {
    aligned_end
  }
  slot.val.need_at = page_start
  slot.val.need_len = end - page_start
  slot.val.missing += 1
}

///|
impl @moodiainfo.Reader for WebReader with fn length(self : WebReader) -> Int64 {
  self.slot.val.size
}

///|
impl @moodiainfo.Reader for WebReader with fn read(
  self : WebReader,
  at~ : Int64,
  len~ : Int32,
) -> Bytes raise @moodiainfo.ReaderError {
  let n = @moodiainfo.readable_count(length=self.slot.val.size, at~, len~)
  if n == 0 {
    return b""
  }
  let end = at + n.to_int64()
  // 窗口可跨多个首尾相接的页：从 at 起逐页拼接，直到覆盖到 end；中间断一页就记缺页
  let mut cursor = at
  let mut acc : Bytes = b""
  while cursor < end {
    let mut hit : WebPage? = None
    for page in self.slot.val.pages {
      let page_end = page.at + page.data.length().to_int64()
      if page.at <= cursor && cursor < page_end {
        hit = Some(page)
        break
      }
    }
    let page = match hit {
      None => {
        ww_mark_missing(self.slot, cursor, (end - cursor).to_int())
        raise @moodiainfo.ReaderError::Io(source="page missing")
      }
      Some(p) => p
    }
    let page_end = page.at + page.data.length().to_int64()
    let take = (if page_end < end { page_end } else { end }) - cursor
    let from = (cursor - page.at).to_int()
    acc = acc + page.data[from:from + take.to_int()].to_owned()
    cursor += take
  }
  self.slot.val.bytes_read += n.to_int64()
  acc
}

///|
pub extend WebReader with @moodiainfo.Reader::{length, read, read_exactly}

// ---------- 探测 ----------

///|
/// 探测槽位文件：0 = 完成（结果为报告 JSON）；1 = 缺页，宿主按 `ww_need_at` / `ww_need_len` 补页后再调；
/// 3 = 槽位未打开；5 = 缺页次数超限；6 = 探测中途读取失败
pub async fn ww_probe(handle : Int32) -> Int32 {
  let slot = match ww_slot(handle) {
    None => return ww_error(web_bad_arg, "槽位未打开")
    Some(s) => s
  }
  slot.val.missing = 0
  let reader = WebReader::{ slot, }
  // 探测中途缺页会抛 I/O 错误（async 函数默认可抛）：接住，按「缺页」处理，绝不产出半截报告
  let report = Some(@moodiainfo.probe(reader)) catch { _ => None }
  if slot.val.missing > 0 {
    if slot.val.missing > web_max_missing {
      return ww_error(5, "缺页次数超过上限")
    }
    slot.val.report = None
    return web_need_more
  }
  let report = match report {
    None => return ww_error(6, "探测中途读取失败")
    Some(r) => r
  }
  slot.val.report = Some(report)
  ww_set_result(report.to_json_string())
  web_ok
}

// 探测的同步入口按后端分文件：web_wasm_sync.{wasm,js,native}.mbt（wasm-gc 没有 run_async_main，不提供）

// ---------- 规范核对 ----------

///|
/// 用规范 JSON（缓冲区 `spec_idx`）核对槽位报告：0 = 完成（结果为比对 JSON）；2 = 槽位未探测；
/// 4 = 规范 JSON 非法
pub fn ww_spec_check(handle : Int32, spec_idx : Int32) -> Int32 {
  let slot = match ww_slot(handle) {
    None => return ww_error(web_bad_arg, "槽位未打开")
    Some(s) => s
  }
  let report = match slot.val.report {
    None =>
      return ww_error(web_no_report, "槽位还没有探测结果，先探测")
    Some(r) => r
  }
  if spec_idx < 0 || spec_idx >= g_web.val.bufs.length() {
    return ww_error(web_bad_arg, "规范缓冲区下标越界")
  }
  let spec = match
    @spec.parse_spec(@utf8.decode_lossy(g_web.val.bufs[spec_idx])) {
    Err(e) => return ww_error(web_bad_spec, e)
    Ok(s) => s
  }
  let result = @spec.check_report(spec, report, path=slot.val.name)
  ww_set_result(result.to_json_string())
  web_ok
}

// ---------- 两文件对比 ----------

///|
/// 对比两个槽位的报告：0 = 完成（结果为差异 JSON）；2 = 任一槽位未探测
pub fn ww_compare(a : Int32, b : Int32) -> Int32 {
  let left = match ww_slot(a) {
    None => return ww_error(web_bad_arg, "左槽位未打开")
    Some(s) => s
  }
  let right = match ww_slot(b) {
    None => return ww_error(web_bad_arg, "右槽位未打开")
    Some(s) => s
  }
  let lr = match left.val.report {
    None =>
      return ww_error(
        web_no_report, "左槽位还没有探测结果，先探测",
      )
    Some(r) => r
  }
  let rr = match right.val.report {
    None =>
      return ww_error(
        web_no_report, "右槽位还没有探测结果，先探测",
      )
    Some(r) => r
  }
  let diff = @spec.compare_reports(left.val.name, lr, right.val.name, rr)
  ww_set_result(diff.to_json_string())
  web_ok
}

// ---------- 目录盘点 ----------

///|
/// 把槽位报告加入盘点列表（0；未探测 2）
pub fn ww_inv_add(handle : Int32) -> Int32 {
  let slot = match ww_slot(handle) {
    None => return ww_error(web_bad_arg, "槽位未打开")
    Some(s) => s
  }
  let report = match slot.val.report {
    None =>
      return ww_error(web_no_report, "槽位还没有探测结果，先探测")
    Some(r) => r
  }
  g_web.val.inventory.push(report)
  g_web.val.inventory_names.push(slot.val.name)
  web_ok
}

///|
/// 清空盘点列表
pub fn ww_inv_clear() -> Int32 {
  g_web.val.inventory.clear()
  g_web.val.inventory_names.clear()
  web_ok
}

///|
/// 盘点列表长度
pub fn ww_inv_count() -> Int32 {
  g_web.val.inventory.length().to_int()
}

///|
/// 首条视频轨 / 音频轨的事实（盘点明细用）
fn ww_track_summary(
  report : @moodiainfo.Report,
) -> (Map[String, @json.Json], Map[String, @json.Json]) {
  let video : Map[String, @json.Json] = Map([])
  let audio : Map[String, @json.Json] = Map([])
  for t in report.tracks {
    match t {
      @moodiainfo.Video(v) =>
        if video.length() == 0 {
          video["codec"] = ww_opt_json(v.codec)
          video["codec_id"] = ww_opt_json(v.codec_id)
          video["width"] = @json.Json::number(v.width.to_double())
          video["height"] = @json.Json::number(v.height.to_double())
          video["frame_rate"] = match v.frame_rate {
            Some(r) => @json.Json::string("\{r.num}/\{r.den}")
            None => @json.Json::null()
          }
          video["bit_depth"] = ww_opt_json_i32(v.bit_depth)
          video["rotation"] = ww_opt_json_i32(v.rotation)
          video["interlaced"] = ww_opt_json_bool(v.interlaced)
        }
      @moodiainfo.Audio(a) =>
        if audio.length() == 0 {
          audio["codec"] = ww_opt_json(a.codec)
          audio["codec_id"] = ww_opt_json(a.codec_id)
          audio["channels"] = ww_opt_json_i32(a.channels)
          audio["sample_rate"] = ww_opt_json_i32(a.sample_rate)
          audio["bit_depth"] = ww_opt_json_i32(a.bit_depth)
        }
      _ => ()
    }
  }
  (video, audio)
}

///|
fn ww_opt_json(v : String?) -> @json.Json {
  match v {
    Some(s) => @json.Json::string(s)
    None => @json.Json::null()
  }
}

///|
fn ww_opt_json_i32(v : Int32?) -> @json.Json {
  match v {
    Some(n) => @json.Json::number(n.to_double())
    None => @json.Json::null()
  }
}

///|
fn ww_opt_json_bool(v : Bool?) -> @json.Json {
  match v {
    Some(b) => @json.Json::boolean(b)
    None => @json.Json::null()
  }
}

///|
fn ww_bump(m : Map[String, Int32], key : String) -> Unit {
  m[key] = m.get(key).unwrap_or(0) + 1
}

///|
fn ww_count_json(m : Map[String, Int32]) -> @json.Json {
  let out : Map[String, @json.Json] = Map([])
  let keys : Array[String] = []
  for k, _ in m.iter2() {
    keys.push(k)
  }
  keys.sort()
  for k in keys {
    out[k] = @json.Json::number(m[k].to_double())
  }
  @json.Json::object(out)
}

///|
/// 盘点报表 JSON：扫描数 / 已识别 / 未知格式 / 总字节 / 按容器与编码计数 / 逐文件事实（0）
pub fn ww_inv_json() -> Int32 {
  let m : Map[String, @json.Json] = Map([])
  m["schema_version"] = @json.Json::string(web_schema_version)
  m["report_kind"] = @json.Json::string("inventory")
  let total = g_web.val.inventory.length()
  let mut recognized = 0
  let mut unknown = 0
  let mut bytes = 0L
  let containers : Map[String, Int32] = Map([])
  let video_codecs : Map[String, Int32] = Map([])
  let audio_codecs : Map[String, Int32] = Map([])
  for report in g_web.val.inventory {
    bytes += report.file_size
    if report.container is @moodiainfo.Unknown {
      unknown += 1
    } else {
      recognized += 1
      ww_bump(containers, @spec.container_kind(report.container))
    }
    for t in report.tracks {
      match t {
        @moodiainfo.Video(v) =>
          match v.codec {
            Some(c) => ww_bump(video_codecs, c)
            None => ()
          }
        @moodiainfo.Audio(a) =>
          match a.codec {
            Some(c) => ww_bump(audio_codecs, c)
            None => ()
          }
        _ => ()
      }
    }
  }
  m["files_total"] = @json.Json::number(total.to_double())
  m["files_recognized"] = @json.Json::number(recognized.to_double())
  m["files_unknown"] = @json.Json::number(unknown.to_double())
  m["total_bytes"] = @json.Json::number(
    bytes.to_double(),
    repr=bytes.to_string(),
  )
  m["container_counts"] = ww_count_json(containers)
  m["video_codecs"] = ww_count_json(video_codecs)
  m["audio_codecs"] = ww_count_json(audio_codecs)
  let files : Array[@json.Json] = []
  for i, report in g_web.val.inventory {
    let f : Map[String, @json.Json] = Map([])
    f["path"] = @json.Json::string(g_web.val.inventory_names[i])
    f["container"] = @json.Json::string(@spec.container_kind(report.container))
    f["file_size"] = @json.Json::number(
      report.file_size.to_double(),
      repr=report.file_size.to_string(),
    )
    f["duration"] = match report.duration {
      Some(d) => ToJson::to_json(d)
      None => @json.Json::null()
    }
    f["track_counts"] = @json.Json::object({
      "video": @json.Json::number(
        report.tracks
        .filter(fn(t) { t is @moodiainfo.Video(_) })
        .length()
        .to_double(),
      ),
      "audio": @json.Json::number(
        report.tracks
        .filter(fn(t) { t is @moodiainfo.Audio(_) })
        .length()
        .to_double(),
      ),
      "subtitle": @json.Json::number(
        report.tracks
        .filter(fn(t) { t is @moodiainfo.Subtitle(_) })
        .length()
        .to_double(),
      ),
      "timecode": @json.Json::number(
        report.tracks
        .filter(fn(t) { t is @moodiainfo.Timecode(_) })
        .length()
        .to_double(),
      ),
      "chapter": @json.Json::number(
        report.tracks
        .filter(fn(t) { t is @moodiainfo.Chapter(_) })
        .length()
        .to_double(),
      ),
      "data": @json.Json::number(
        report.tracks
        .filter(fn(t) { t is @moodiainfo.Data(_) })
        .length()
        .to_double(),
      ),
    })
    let (video, audio) = ww_track_summary(report)
    f["video"] = if video.length() == 0 {
      @json.Json::null()
    } else {
      @json.Json::object(video)
    }
    f["audio"] = if audio.length() == 0 {
      @json.Json::null()
    } else {
      @json.Json::object(audio)
    }
    files.push(@json.Json::object(f))
  }
  m["files"] = @json.Json::array(files)
  ww_set_result(@json.Json::object(m).stringify(indent=2))
  web_ok
}

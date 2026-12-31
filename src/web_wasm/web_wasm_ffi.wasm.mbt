///|
// web_wasm_ffi.wasm.mbt — 只在 wasm 目标编译的导出层：把核心函数按固定名字导出给浏览器宿主。
// 跨边界只传 i32 下标 / i64 偏移：缓冲区由 wasm 侧分配，宿主用 `web_buf_ptr` 取线性内存地址后直接读写；
// `Bytes` 对象的地址就是其字节起点（与 WASI 缓冲区同一约定），内联 wasm 只做「取对象地址」。

///|
/// 取 `Bytes` 的线性内存地址
#borrow(buf)
extern "wasm" fn ww_bytes_addr(buf : Bytes) -> Int32 =
  #| (func (param i32) (result i32) (local.get 0))

///|
#export_name("web_version")
pub fn web_version() -> Int32 {
  ww_alloc_text(web_schema_version)
}

///|
#export_name("web_alloc")
pub fn web_alloc(len : Int32) -> Int32 {
  ww_alloc(len)
}

///|
#export_name("web_buf_len")
pub fn web_buf_len(idx : Int32) -> Int32 {
  ww_buf_len(idx)
}

///|
/// 缓冲区在线性内存里的地址（宿主按 `web_buf_len` 的长度直写；越界返回 −1）
#export_name("web_buf_ptr")
pub fn web_buf_ptr(idx : Int32) -> Int32 {
  if idx < 0 || idx >= g_web.val.bufs.length() {
    return -1
  }
  ww_bytes_addr(g_web.val.bufs[idx])
}

///|
#export_name("web_free")
pub fn web_free(idx : Int32) -> Int32 {
  ww_free(idx)
}

///|
#export_name("web_open")
pub fn web_open(handle : Int32, size : Int64, name_idx : Int32) -> Int32 {
  ww_open(handle, size, name_idx)
}

///|
#export_name("web_close")
pub fn web_close(handle : Int32) -> Int32 {
  ww_close(handle)
}

///|
#export_name("web_push_page")
pub fn web_push_page(handle : Int32, offset : Int64, idx : Int32) -> Int32 {
  ww_push_page(handle, offset, idx)
}

///|
#export_name("web_clear_pages")
pub fn web_clear_pages(handle : Int32) -> Int32 {
  ww_clear_pages(handle)
}

///|
#export_name("web_page_count")
pub fn web_page_count(handle : Int32) -> Int32 {
  ww_page_count(handle)
}

///|
#export_name("web_size")
pub fn web_size(handle : Int32) -> Int64 {
  ww_size(handle)
}

///|
#export_name("web_bytes_read")
pub fn web_bytes_read(handle : Int32) -> Int64 {
  ww_bytes_read(handle)
}

///|
/// 宿主为该文件实际读进来的字节（页缓存总量；前端用它和 `web_size` 做读取比例）
#export_name("web_bytes_cached")
pub fn web_bytes_cached(handle : Int32) -> Int64 {
  ww_bytes_cached(handle)
}

///|
#export_name("web_need_at")
pub fn web_need_at(handle : Int32) -> Int64 {
  ww_need_at(handle)
}

///|
#export_name("web_need_len")
pub fn web_need_len(handle : Int32) -> Int64 {
  ww_need_len(handle)
}

///|
#export_name("web_result")
pub fn web_result() -> Int32 {
  ww_result()
}

///|
/// 探测槽位文件（同步返回：0 完成 / 1 缺页 / 3 未打开 / 5 超限 / 6 读取失败）
#export_name("web_probe")
pub fn web_probe(handle : Int32) -> Int32 {
  ww_probe_sync(handle)
}

///|
#export_name("web_spec_check")
pub fn web_spec_check(handle : Int32, spec_idx : Int32) -> Int32 {
  ww_spec_check(handle, spec_idx)
}

///|
#export_name("web_compare")
pub fn web_compare(a : Int32, b : Int32) -> Int32 {
  ww_compare(a, b)
}

///|
#export_name("web_inv_add")
pub fn web_inv_add(handle : Int32) -> Int32 {
  ww_inv_add(handle)
}

///|
#export_name("web_inv_clear")
pub fn web_inv_clear() -> Int32 {
  ww_inv_clear()
}

///|
#export_name("web_inv_count")
pub fn web_inv_count() -> Int32 {
  ww_inv_count()
}

///|
#export_name("web_inv_json")
pub fn web_inv_json() -> Int32 {
  ww_inv_json()
}

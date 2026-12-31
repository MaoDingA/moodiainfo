///|
// 探测的同步入口（wasm 后端）：宿主的 wasm 导出是同步函数，这里在 MoonBit 自带的事件循环里跑完 `ww_probe`
// 再返回；页缓存读取不会真正阻塞，所以一次调用即完成、不需要宿主回调。状态码同 `ww_probe`。
pub fn ww_probe_sync(handle : Int32) -> Int32 {
  let cell : Ref[Int32] = Ref(-1)
  @async.run_async_main(() => cell.val = ww_probe(handle))
  cell.val
}

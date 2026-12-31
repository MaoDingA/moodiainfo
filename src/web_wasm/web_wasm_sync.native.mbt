///|
// 探测的同步入口（native 后端）：与 wasm 版同一写法，在 MoonBit 自带的事件循环里跑完 `ww_probe` 再返回。
pub fn ww_probe_sync(handle : Int32) -> Int32 {
  let cell : Ref[Int32] = Ref(-1)
  @async.run_async_main(() => cell.val = ww_probe(handle))
  cell.val
}

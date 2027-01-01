# web_wasm：浏览器端桥接核心（页缓存 + wasm 导出层）

让网页在**不上传文件**的前提下读本地媒体文件的元数据：浏览器用 `File.slice` 把文件的一个个区间（页）按需推进 wasm 的页缓存，
MoonBit 侧的 `WebReader` 只从页缓存取字节；遇到没有的区间就记下「需要 [offset, len)」并让探测失败，宿主补页后再试，直到不再缺页。
只产出事实：探测报告 / 规范核对 / 两文件对比 / 目录盘点，不建议、不评分、不下结论。

本包分两层：`web_wasm.mbt` 是桥接核心（全目标可测），`web_wasm_ffi.wasm.mbt` 是只在 wasm 目标编译的导出层（按固定名字导出给浏览器宿主，
内联 WAT 只做「取 `Bytes` 对象地址」）。`pkgtype` 为 `foreign_library`，线性内存以 `memory` 导出给宿主直写缓冲区。

## 构建与本地预览（在仓库根目录）

```bash
bash web/build_wasm.sh && node web/serve.mjs      # → http://127.0.0.1:8787/web/
```

`build_wasm.sh`：`moon build --target wasm --release --output-wat src/web_wasm` → `web/dist/web_wasm.wasm`，并从 `.wat` 抽出宿主导入表
`web/dist/wasm_imports.json`（MoonBit 侧需要的宿主函数）。`web/dist/` 是构建产物，不入库。

端到端验证（Node，零依赖）：

```bash
node web/verify_wasm.mjs web/dist/web_wasm.wasm web/dist/wasm_imports.json tests/corpus/samples specs <ref_dir>
```

加载真实 wasm，用「按需区间读取」宿主驱动 14 份样片探测、5 份规范核对、两文件对比、盘点，并与命令行在同一批样片上的输出逐项比对。

## 导出给宿主的接口（`web_*`，wasm 导出层；完整清单见 `pkg.generated.mbti`）

| 导出 | 说明 |
|---|---|
| `web_open(name, size, spec_json) -> handle` / `web_close(handle)` | 打开 / 关闭一个文件槽位（`name` 是 wasm 侧字符串下标）；`web_slot_count = 16` |
| `web_push_page(handle, at, data) -> Int32` | 把 `[at, at + len)` 一页推进页缓存；`web_page_size = 262144`（缺页时按此粒度向上取整向宿主要数据） |
| `web_probe(handle) -> Int32` | 探测；返回下标：`web_ok = 0` 成功，`web_need_more = 1` 缺页，`web_no_report = 2`，`web_bad_arg = 3`，`web_bad_spec = 4` |
| `web_need_at(handle) -> Int64` / `web_need_len(handle) -> Int64` | 缺页区间；`web_max_missing = 64` |
| `web_result() -> Int32` / `web_size() -> Int64` / `web_buf_ptr(buf) / web_buf_len(buf)` | 取结果信封（`web_schema_version = "0.1"`）与其缓冲区在线性内存中的地址 / 长度，宿主按地址直读 |
| `web_spec_check(spec_json, handle)` / `web_compare(a, b)` / `web_inv_add` / `web_inv_clear` / `web_inv_count` / `web_inv_json` | 规范核对 / 两文件对比 / 目录盘点 |
| `web_page_count` / `web_bytes_read` / `web_bytes_cached` / `web_clear_pages` / `web_free` / `web_alloc` / `web_version` | 页缓存与缓冲区管理、事实统计 |

## 核心层（`ww_*`，全目标可测）

`ww_open` / `ww_push_page` / `ww_probe`（async）/ `ww_probe_sync`（native / wasm / js）/ `ww_reader(handle) -> WebReader?`（实现 `@moodiainfo.Reader`）/
`ww_report` / `ww_need_at` / `ww_need_len` / `ww_slot_info` / `ww_alloc` / `ww_alloc_text` / `ww_buf` / `ww_fill` / `ww_free`；
`WebSlot` 记每个文件的页、报告、`bytes_read` / `missing` / `need_at` / `need_len`。

## 边界（如实）

页数不设上限、不淘汰：宿主推进的页全部保留在槽位里，换文件或重探前用 `web_clear_pages` 清空；槽数固定 `web_slot_count = 16`（缺页次数另受 `web_max_missing = 64` 约束）；不渲染媒体、不解码；wasm-gc 没有同步探测入口
（`ww_probe_sync` 只在 native / wasm / js 编译）。本文件不写性能数字——端到端只保证「请求稀疏、结果与命令行一致」（见 `verify_wasm.mjs`）。

## 依赖与测试

依赖根包、`spec`、`core/json`、`core/encoding/utf8`；native / wasm / js 另引 `core/async`。`web_wasm_test.mbt` 1 条 async 端到端
（缓冲区 / 槽位 / 页缓存读取 / 探测 / 规范核对 / 两文件对比 / 盘点按序）。页面与脚本在仓库 `web/`（`index.html` / `app.js` / `serve.mjs` /
`verify_wasm.mjs` / `build_wasm.sh` / `gen_imports.mjs`）。

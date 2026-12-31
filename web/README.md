# moodiainfo 预检台（浏览器拖拽预检）

纯前端：MoonBit 编译成 wasm，在浏览器里按需读本地媒体文件的元数据（`File.slice` 分页推进 wasm 页缓存，只读头尾元数据区），规范核对、两文件对比、多文件盘点也全在 wasm 里算；文件不上传，零后端。

## 构建与预览（在仓库根目录）

```bash
bash web/build_wasm.sh && node web/serve.mjs      # → http://127.0.0.1:8787/web/
```

`build_wasm.sh`：`moon build --target wasm --release --output-wat src/web_wasm` → `web/dist/web_wasm.wasm`，并从 `.wat` 抽出宿主导入表 `web/dist/wasm_imports.json`（MoonBit 自带 async 运行时在 wasm 上要求这些导入才能实例化；探测在页缓存上同步完成、不等外部事件，宿主只需按表给零值桩。工具链升级后重新构建即重新生成）。`web/dist/` 是本地构建产物，不入库（`.gitignore` 已忽略），拉取仓库后先跑上面的构建命令再预览。`serve.mjs` 是零依赖只读静态服务器（只服务仓库根，网页同源 `fetch ../specs/*.json`，取不到就用 `app.js` 内联的 5 份兜底）。

## 端到端验证（Node，零依赖）

```bash
node web/verify_wasm.mjs web/dist/web_wasm.wasm web/dist/wasm_imports.json tests/corpus/samples specs <ref_dir>
```

加载真实 `web_wasm.wasm`，用「按需区间读取」宿主驱动 MoonBit 对 14 份样片探测、5 份规范核对、两文件对比、盘点，并与命令行工具在同一批样片上的输出逐项比对（`<ref_dir>` 里是命令行事先产出的参考 JSON：`<name>.report.json`、`<name>.<spec>.check.json`、`compare.<a>.<b>.json`）。全部一致退出 0。

## 目录

- `src/web_wasm/`：MoonBit 桥接核心（全目标可测，`web_wasm_test.mbt`）+ wasm 导出层（`web_wasm_ffi.wasm.mbt`，用一行内联 WAT 辅助函数取 `Bytes` 地址，无外部依赖）
- `web/index.html`、`web/styles.css`、`web/app.js`：页面（技术参数 / 规范核对 / 比对·盘点）；CSV 导出只供程序读取，人工查阅请用 TXT
- `web/build_wasm.sh`、`web/gen_imports.mjs`、`web/serve.mjs`、`web/verify_wasm.mjs`：构建、导入表、预览服务器、验证

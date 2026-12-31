#!/usr/bin/env bash
# 构建浏览器用的 web_wasm.wasm（release）并生成宿主导入表，拷到 web/dist/。
# 用法（在 moon.mod 所在目录）：bash web/build_wasm.sh
# 之后本地预览：node web/serve.mjs  →  http://127.0.0.1:8787/
set -euo pipefail
cd "$(dirname "$0")/.."
WAT_DIR="_build/wasm/release/build/web_wasm"
mkdir -p web/dist
moon build --target wasm --release --output-wat src/web_wasm
cp "$WAT_DIR/web_wasm.wasm" web/dist/web_wasm.wasm
node web/gen_imports.mjs "$WAT_DIR/web_wasm.wat" web/dist/wasm_imports.json
shasum -a 256 web/dist/web_wasm.wasm web/dist/wasm_imports.json
echo "构建完成：web/dist/web_wasm.wasm + web/dist/wasm_imports.json"

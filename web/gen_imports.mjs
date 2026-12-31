// 从 moon 构建产物的 .wat 里抽出全部宿主导入的签名，写成 wasm_imports.json：
// 浏览器 / Node 宿主按这张表生成「什么也不做」的桩函数（MoonBit 自带 async 运行时在 wasm 上需要这些导入才能实例化；
// 本工具的探测在页缓存上同步完成、不真正等待外部事件，所以桩只需返回零值）。
// 用法：node web/gen_imports.mjs <web_wasm.wat> <wasm_imports.json>
import { readFileSync, writeFileSync } from "node:fs";

const [, , watPath, outPath] = process.argv;
if (!watPath || !outPath) {
  console.error("用法：node web/gen_imports.mjs <web_wasm.wat> <wasm_imports.json>");
  process.exit(2);
}
const wat = readFileSync(watPath, "utf8");
const types = new Map();
for (const m of wat.matchAll(/^\s*\(type \(;(\d+);\) \(func(.*)\)\)\s*$/gm)) {
  types.set(Number(m[1]), m[2]);
}
function parseSig(t) {
  const param = [];
  const result = [];
  const pm = t.match(/\(param([^)]*)\)/);
  if (pm && pm[1].trim()) param.push(...pm[1].trim().split(/\s+/));
  const rm = t.match(/\(result([^)]*)\)/);
  if (rm && rm[1].trim()) result.push(...rm[1].trim().split(/\s+/));
  return { param, result };
}
const imports = [];
for (const m of wat.matchAll(/\(import "([^"]+)" "([^"]+)" \(func \(;\d+;\) \(type (\d+)\)\)/g)) {
  const sig = parseSig(types.get(Number(m[3])) ?? "");
  imports.push({ module: m[1], name: m[2], param: sig.param, result: sig.result });
}
imports.sort((a, b) => `${a.module}/${a.name}`.localeCompare(`${b.module}/${b.name}`));
writeFileSync(outPath, JSON.stringify({ note: "由 web/gen_imports.mjs 从 .wat 生成；工具链升级后重新构建即重新生成", count: imports.length, imports }, null, 2) + "\n");
console.log(`wasm_imports.json: ${imports.length} 个宿主导入 → ${outPath}`);

// 端到端验证（Node，零依赖）：加载真实构建出的 web_wasm.wasm，用「按需区间读取」宿主驱动 MoonBit 探测、
// 规范核对、两文件对比、盘点，并与命令行工具在同一批样片上的输出逐项比对。
//
//   node web/verify_wasm.mjs <web_wasm.wasm> <wasm_imports.json> <samples_dir> <specs_dir> <ref_dir>
//
// ref_dir 里是命令行工具事先产出的参考 JSON：<name>.report.json（--Output=JSON）、
// <name>.<spec>.check.json（--spec … --Output=JSON，取 results[0]）、compare.<a>.<b>.json（--compare … --Output=JSON）。
// 文件内容只按需读区间（fs.readSync 定位读取），实际读取字节数逐次累计并写进摘要；全程不上传、不联网。
// 退出码：全部核对一致 → 0；任何一项不一致或探测失败 → 1。
import { openSync, readSync, closeSync, readFileSync, readdirSync, statSync } from "node:fs";
import { join } from "node:path";

const [, , wasmPath, importsPath, samplesDir, specsDir, refDir] = process.argv;
if (!wasmPath || !importsPath || !samplesDir || !specsDir || !refDir) {
  console.error("用法：node web/verify_wasm.mjs <web_wasm.wasm> <wasm_imports.json> <samples_dir> <specs_dir> <ref_dir>");
  process.exit(2);
}

// ---------- 宿主：按导入表生成零值桩（探测在页缓存上同步完成，不等待外部事件） ----------
const importTable = JSON.parse(readFileSync(importsPath, "utf8"));
const imports = {};
for (const { module, name, param, result } of importTable.imports) {
  imports[module] ??= {};
  imports[module][name] = function (...args) {
    importTable.calls ??= {};
    const key = `${module}/${name}`;
    importTable.calls[key] = (importTable.calls[key] ?? 0) + 1;
    if (result.length === 0) return;
    if (result[0] === "i64") return 0n;
    if (result[0] === "f32" || result[0] === "f64") return 0;
    return 0;
  };
}
const mod = await WebAssembly.compile(readFileSync(wasmPath));
const got = await WebAssembly.instantiate(mod, imports);
const e = (got.instance ?? got).exports;
const mem = e.memory;
const dec = new TextDecoder();
const enc = new TextEncoder();
const view = () => new Uint8Array(mem.buffer);
const PAGE_CAP = 4 * 1024 * 1024; // 单次补页上限（wasm 侧按 256 KiB 页对齐要数据，正常远小于此）

function bufText(idx) {
  const len = e.web_buf_len(idx);
  const ptr = e.web_buf_ptr(idx);
  return dec.decode(view().subarray(ptr, ptr + len));
}
function pushBytes(handle, offset, u8) {
  const idx = e.web_alloc(u8.length);
  view().set(u8, e.web_buf_ptr(idx));
  const rc = e.web_push_page(handle, offset, idx);
  e.web_free(idx);
  if (rc !== 0) throw new Error(`web_push_page rc=${rc} ${bufText(e.web_result())}`);
}
function openSlot(handle, name, size) {
  const idx = e.web_alloc(enc.encode(name).length);
  view().set(enc.encode(name), e.web_buf_ptr(idx));
  const rc = e.web_open(handle, size, idx);
  e.web_free(idx);
  if (rc !== 0) throw new Error(`web_open rc=${rc} ${bufText(e.web_result())}`);
}

// ---------- 按需区间读取：只读 wasm 要的区间，逐次累计 ----------
function probeFile(handle, path, name) {
  const size = statSync(path).size;
  const fd = openSync(path, "r");
  const ranges = [];
  let readBytes = 0;
  let rounds = 0;
  try {
    openSlot(handle, name, BigInt(size));
    for (;;) {
      rounds += 1;
      const rc = e.web_probe(handle);
      if (rc === 0) break;
      if (rc !== 1) throw new Error(`web_probe rc=${rc} ${bufText(e.web_result())}`);
      const at = Number(e.web_need_at(handle));
      const len = Math.min(Number(e.web_need_len(handle)), PAGE_CAP);
      if (len <= 0) throw new Error("need_len 非正");
      const u8 = new Uint8Array(len);
      const gotBytes = readSync(fd, u8, 0, len, at);
      readBytes += gotBytes;
      ranges.push([at, gotBytes]);
      pushBytes(handle, BigInt(at), u8.subarray(0, gotBytes));
      if (rounds > 64) throw new Error("补页轮次超过 64");
    }
  } finally {
    closeSync(fd);
  }
  const resultIdx = e.web_result();
  const json = bufText(resultIdx);
  e.web_free(resultIdx);
  return { json, rounds, readBytes, size, ranges, cached: Number(e.web_bytes_cached(handle)), wasmRead: Number(e.web_bytes_read(handle)) };
}

function specCheck(handle, specText) {
  const idx = e.web_alloc(enc.encode(specText).length);
  view().set(enc.encode(specText), e.web_buf_ptr(idx));
  const rc = e.web_spec_check(handle, idx);
  e.web_free(idx);
  const resultIdx = e.web_result();
  const json = bufText(resultIdx);
  e.web_free(resultIdx);
  return { rc, json };
}

function compare(a, b) {
  const rc = e.web_compare(a, b);
  const resultIdx = e.web_result();
  const json = bufText(resultIdx);
  e.web_free(resultIdx);
  return { rc, json };
}

function canon(text) {
  return JSON.stringify(JSON.parse(text));
}

// ---------- 跑 ----------
const names = readdirSync(samplesDir).filter((n) => /\.(mp4|mov|m4a)$/.test(n)).sort();
const specNames = readdirSync(specsDir).filter((n) => n.endsWith(".json")).sort();
const summary = { wasm: wasmPath, imports: importTable.imports.length, probe: [], spec: [], compare: [], inventory: null, failures: [] };
const slotOf = new Map();
let nextSlot = 0;

for (const name of names) {
  const slot = nextSlot++;
  slotOf.set(name, slot);
  const r = probeFile(slot, join(samplesDir, name), `${samplesDir}/${name}`);
  const report = JSON.parse(r.json);
  const refPath = join(refDir, `${name}.report.json`);
  const ref = canon(readFileSync(refPath, "utf8"));
  const same = canon(r.json) === ref;
  summary.probe.push({
    name,
    size: r.size,
    readBytes: r.readBytes,
    ratio: r.size === 0 ? 0 : Number((r.readBytes / r.size).toFixed(4)),
    rounds: r.rounds,
    ranges: r.ranges,
    container: report.container?.kind,
    schemaVersion: report.schema_version,
    sameAsCli: same,
  });
  if (!same) summary.failures.push(`报告与命令行不一致：${name}`);
  if (report.schema_version !== "1.0") summary.failures.push(`schema_version 不是 1.0：${name}`);
  if (r.readBytes > r.size) summary.failures.push(`读取字节数超过文件大小：${name}`);
}

for (const specName of specNames) {
  const target = specName.startsWith("audio_bwf") ? "audio_m4a.m4a" : specName.startsWith("uhd_hdr10") ? "hevc_mp4.mp4" : specName.startsWith("broadcast") ? "timecode_mov_qt.mov" : specName.startsWith("web_streaming") ? "h264_aac_mp4_faststart.mp4" : "prores_mov_qt.mov";
  const slot = slotOf.get(target);
  const specText = readFileSync(join(specsDir, specName), "utf8");
  const r = specCheck(slot, specText);
  const refPath = join(refDir, `${target}.${specName}.check.json`);
  const refResults = JSON.parse(readFileSync(refPath, "utf8")).results;
  const same = canon(r.json) === canon(JSON.stringify(refResults[0]));
  const parsed = JSON.parse(r.json);
  summary.spec.push({ spec: specName, target, rc: r.rc, passed: parsed.passed, failedCount: parsed.failed_count, sameAsCli: same });
  if (r.rc !== 0) summary.failures.push(`规范核对 rc=${r.rc}：${specName}`);
  if (!same) summary.failures.push(`规范核对与命令行不一致：${specName} × ${target}`);
}

const pairs = [["h264_aac_mp4_faststart.mp4", "h264_aac_mp4_tail_moov.mp4"], ["prores_mov_qt.mov", "hevc_mp4.mp4"]];
for (const [a, b] of pairs) {
  const r = compare(slotOf.get(a), slotOf.get(b));
  const refPath = join(refDir, `compare.${a}.${b}.json`);
  const same = canon(r.json) === canon(readFileSync(refPath, "utf8"));
  const parsed = JSON.parse(r.json);
  summary.compare.push({ a, b, rc: r.rc, identical: parsed.identical, equalCount: parsed.equal_count, diffCount: parsed.diff_count, sameAsCli: same });
  if (r.rc !== 0) summary.failures.push(`两文件对比 rc=${r.rc}：${a} × ${b}`);
  if (!same) summary.failures.push(`两文件对比与命令行不一致：${a} × ${b}`);
}

e.web_inv_clear();
for (const name of names) {
  const rc = e.web_inv_add(slotOf.get(name));
  if (rc !== 0 && rc !== 2) summary.failures.push(`盘点加入 rc=${rc}：${name}`);
}
const invRc = e.web_inv_json();
const invIdx = e.web_result();
const invJson = bufText(invIdx);
e.web_free(invIdx);
const inv = JSON.parse(invJson);
summary.inventory = { rc: invRc, filesTotal: inv.files_total, recognized: inv.files_recognized, unknown: inv.files_unknown, totalBytes: inv.total_bytes, containers: inv.container_counts, videoCodecs: inv.video_codecs, audioCodecs: inv.audio_codecs };
if (invRc !== 0) summary.failures.push(`盘点 rc=${invRc}`);
if (inv.files_total !== names.length) summary.failures.push(`盘点文件数 ${inv.files_total} ≠ ${names.length}`);

summary.importCalls = Object.entries(importTable.calls ?? {}).sort((x, y) => y[1] - x[1]);
summary.ok = summary.failures.length === 0;
console.log(JSON.stringify(summary, null, 2));
process.exit(summary.ok ? 0 : 1);

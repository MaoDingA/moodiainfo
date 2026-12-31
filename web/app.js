// moodiainfo 预检台 — 纯前端：MoonBit wasm 在浏览器里按需读元数据（File.slice 分页推进 wasm 页缓存），零上传。
// 三个视图：技术参数 / 规范核对 / 比对·盘点。只展示事实（PASS / FAIL / DIFF），不建议、不评分。
const SPEC_NAMES = ["post_prores_422hq_hd", "uhd_hdr10_hevc_master", "broadcast_mxf_op1a_hd", "web_streaming_mp4_h264_aac", "audio_bwf_48k24b"];
// 同源 ../specs/*.json 取不到时的兜底（与 specs/ 目录同步；改规范请改 specs/ 再同步这里）
const SPEC_FALLBACK = {
  post_prores_422hq_hd: { spec_schema_version: "0.1", id: "post_prores_422hq_hd", name: "影视后期高清母版交付（ProRes 422 HQ）", spec_version: "1.0.0", description: "剪辑/调色/混录间流转的高清母版：QuickTime 容器，ProRes 422 HQ 1920x1080 10-bit 4:2:2 逐行，帧率 23.976 / 24 / 25；音频 PCM 48 kHz 24-bit。", container: { kinds: ["isobmff"] }, track_counts: { video: { min: 1, max: 1 }, audio: { min: 1 } }, video: { codecs: ["prores"], codec_ids: ["apch"], width: { min: 1920, max: 1920 }, height: { min: 1080, max: 1080 }, bit_depths: [10], chroma_subsamplings: ["4:2:2"], interlaced: false, frame_rates: ["24000/1001", "24/1", "25/1"] }, audio: { codecs: ["pcm_s24le"], sample_rates: [48000], bit_depths: [24] } },
  uhd_hdr10_hevc_master: { spec_schema_version: "0.1", id: "uhd_hdr10_hevc_master", name: "4K UHD HDR10 母版交付（HEVC 10-bit）", spec_version: "1.0.0", description: "UHD HDR10 母版：MP4 或 Matroska 容器，HEVC Main10 3840x2160 逐行，BT.2020 原色 / PQ 传递 / BT.2020nc 矩阵，窄色域范围，须带静态 HDR 元数据。", container: { kinds: ["isobmff", "matroska"] }, track_counts: { video: { min: 1, max: 1 } }, video: { codecs: ["hevc"], width: { min: 3840, max: 3840 }, height: { min: 2160, max: 2160 }, bit_depths: [10], chroma_subsamplings: ["4:2:0"], interlaced: false, color_primaries: [9], color_transfers: [16], color_matrices: [9], color_full_range: false, static_hdr_required: true } },
  broadcast_mxf_op1a_hd: { spec_schema_version: "0.1", id: "broadcast_mxf_op1a_hd", name: "广电高清播出交付（MXF OP1a）", spec_version: "1.0.0", description: "电视台高清播出带：MXF OP1a 单文件，1920x1080，帧率 25 / 29.97 / 50 / 59.94，音频 PCM 48 kHz 24-bit，至少一条时间码轨且 MXF 编辑速率与视频同族。", container: { kinds: ["mxf"] }, track_counts: { video: { min: 1, max: 1 }, audio: { min: 1 }, timecode: { min: 1 } }, video: { width: { min: 1920, max: 1920 }, height: { min: 1080, max: 1080 }, frame_rates: ["25/1", "30000/1001", "50/1", "60000/1001"] }, audio: { codecs: ["pcm_s24le"], sample_rates: [48000], bit_depths: [24] }, timecode: { mxf_edit_rates: ["25/1", "30000/1001", "50/1", "60000/1001"] } },
  web_streaming_mp4_h264_aac: { spec_schema_version: "0.1", id: "web_streaming_mp4_h264_aac", name: "网络流媒体标准交付（MP4 H.264 + AAC）", spec_version: "1.0.0", description: "点播 / Web 通用播放：MP4 容器，恰 1 条 H.264 8-bit 4:2:0 逐行视频轨，恰 1 条 AAC 音轨（44.1 / 48 kHz，单声道或立体声）。", container: { kinds: ["isobmff"] }, track_counts: { video: { min: 1, max: 1 }, audio: { min: 1, max: 1 } }, video: { codecs: ["h264"], bit_depths: [8], chroma_subsamplings: ["4:2:0"], interlaced: false }, audio: { codecs: ["aac"], sample_rates: [44100, 48000], channels: [1, 2] } },
  audio_bwf_48k24b: { spec_schema_version: "0.1", id: "audio_bwf_48k24b", name: "影视与广播声音母版交付（BWF 48 kHz 24-bit）", spec_version: "1.0.0", description: "声音母版 / 对白 / 混录交付：WAVE（BWF）容器，无视频轨，至少 1 条 48 kHz 24-bit PCM 音轨。", container: { kinds: ["riff"], riff_form_types: ["WAVE"] }, track_counts: { video: { max: 0 }, audio: { min: 1 } }, audio: { codecs: ["pcm_s24le"], sample_rates: [48000], bit_depths: [24] } },
};
const PAGE_CAP = 4 * 1024 * 1024;
const KIND_ZH = { video: "视频", audio: "音频", subtitle: "字幕", data: "数据", timecode: "时间码", chapter: "章节" };

const $ = (id) => document.getElementById(id);
const enc = new TextEncoder();
const dec = new TextDecoder();

let e = null; // wasm exports
let mem = null;
let nextSlot = 0;
const entries = []; // { slot, file, name, size, report, json, ranges, readBytes, rounds, error }
let current = -1; // entries 下标
let compareWith = -1;
let customSpec = null; // { name, text }
let currentSpec = SPEC_NAMES[3];
let lastCheck = null;
let lastDiff = null;
let lastInventory = null;

const view = () => new Uint8Array(mem.buffer);
const fmtBytes = (n) => (n >= 1024 * 1024 * 1024 ? `${(n / 1024 / 1024 / 1024).toFixed(2)} GB` : n >= 1024 * 1024 ? `${(n / 1024 / 1024).toFixed(2)} MB` : n >= 1024 ? `${(n / 1024).toFixed(1)} KB` : `${n} B`);
const fmtSec = (d) => (d ? `${(d.units / d.timescale).toFixed(3)} s` : "");
const fmtRate = (r) => (r ? `${r.num}/${r.den}` : "");
const fmtBitrate = (b) => (b == null ? "" : b >= 1e6 ? `${(b / 1e6).toFixed(2)} Mb/s` : `${(b / 1e3).toFixed(0)} kb/s`);
const esc = (s) => String(s ?? "").replace(/[&<>"']/g, (c) => ({ "&": "&amp;", "<": "&lt;", ">": "&gt;", '"': "&quot;", "'": "&#39;" })[c]);
const gcd = (a, b) => (b ? gcd(b, a % b) : a);

function setStatus(t) { $("status").textContent = t; }

// ---------- wasm 装载 ----------
async function loadWasm() {
  setStatus("加载 wasm");
  const [wasmBytes, importTable] = await Promise.all([fetch("dist/web_wasm.wasm").then((r) => r.arrayBuffer()), fetch("dist/wasm_imports.json").then((r) => r.json())]);
  const imports = {};
  for (const { module, name, result } of importTable.imports) {
    imports[module] ??= {};
    imports[module][name] = () => (result.length === 0 ? undefined : result[0] === "i64" ? 0n : 0);
  }
  const mod = await WebAssembly.compile(wasmBytes);
  const got = await WebAssembly.instantiate(mod, imports);
  e = (got.instance ?? got).exports;
  mem = e.memory;
  const vIdx = e.web_version();
  const v = bufText(vIdx);
  e.web_free(vIdx);
  setStatus(`wasm ${v} 就绪 · 导入桩 ${importTable.imports.length}`);
}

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
  if (rc !== 0) throw new Error(`web_push_page rc=${rc} ${resultText()}`);
}
function resultText() {
  const idx = e.web_result();
  if (idx < 0) return "";
  const t = bufText(idx);
  e.web_free(idx);
  return t;
}
function resultJson() {
  const idx = e.web_result();
  if (idx < 0) throw new Error("没有结果缓冲区");
  const t = bufText(idx);
  e.web_free(idx);
  return JSON.parse(t);
}

// ---------- 探测：File.slice 按需读 ----------
async function probeFile(entry) {
  const nameBytes = enc.encode(entry.name);
  const nIdx = e.web_alloc(nameBytes.length);
  view().set(nameBytes, e.web_buf_ptr(nIdx));
  const openRc = e.web_open(entry.slot, BigInt(entry.size), nIdx);
  e.web_free(nIdx);
  if (openRc !== 0) throw new Error(resultText());
  for (;;) {
    entry.rounds += 1;
    const rc = e.web_probe(entry.slot);
    if (rc === 0) break;
    if (rc !== 1) throw new Error(resultText());
    const at = Number(e.web_need_at(entry.slot));
    const len = Math.min(Number(e.web_need_len(entry.slot)), PAGE_CAP);
    if (len <= 0) throw new Error("wasm 要的区间长度非正");
    const blob = entry.file.slice(at, at + len);
    const u8 = new Uint8Array(await blob.arrayBuffer());
    entry.readBytes += u8.length;
    entry.ranges.push([at, u8.length]);
    pushBytes(entry.slot, BigInt(at), u8);
    setStatus(`${entry.name}：已读 ${fmtBytes(entry.readBytes)} / ${fmtBytes(entry.size)}（第 ${entry.rounds} 轮）`);
    if (entry.rounds > 64) throw new Error("补页超过 64 轮");
  }
  entry.json = resultText();
  entry.report = JSON.parse(entry.json);
  entry.cached = Number(e.web_bytes_cached(entry.slot));
}

async function handleFiles(list) {
  if (!e) return;
  const media = [];
  for (const f of list) {
    if (/\.json$/i.test(f.name)) {
      customSpec = { name: f.name, text: await f.text() };
      continue;
    }
    media.push(f);
  }
  for (const f of media) {
    const entry = { slot: nextSlot++, file: f, name: f.name, size: f.size, report: null, json: "", ranges: [], readBytes: 0, rounds: 0, cached: 0, error: "" };
    entries.push(entry);
    if (current < 0) current = entries.length - 1;
    renderFiles();
    try {
      await probeFile(entry);
    } catch (err) {
      entry.error = String(err?.message ?? err);
    }
    renderFiles();
    renderAll();
  }
  if (customSpec) {
    currentSpec = "custom";
    renderSpecPick();
    if (current >= 0) await runSpecCheck();
    showView("spec");
  }
  setStatus(`wasm 就绪 · ${entries.length} 个文件 · 共读 ${fmtBytes(entries.reduce((s, x) => s + x.readBytes, 0))}`);
  if (media.length) showView(current >= 0 ? "facts" : "facts");
}

// ---------- 视图切换 ----------
function showView(name) {
  for (const b of document.querySelectorAll("#views button")) b.classList.toggle("on", b.dataset.view === name);
  for (const v of document.querySelectorAll(".view")) v.hidden = v.id !== `view-${name}`;
  if (name === "diff") runDiff();
  if (name === "spec") ensureSpecCheck();
  renderAll();
}

// 当前文件或规范变了就重跑一次核对（结果记着当时的槽位与规范）
function ensureSpecCheck() {
  const x = entries[current];
  if (!x?.report) return;
  if (lastCheck && lastCheck.slot === x.slot && lastCheck.spec === currentSpec) return;
  runSpecCheck();
}

function renderAll() {
  renderFiles();
  renderFacts();
  renderSpec();
  renderDiff();
}

// ---------- 文件表 ----------
function renderFiles() {
  $("drop").hidden = entries.length > 0;
  $("files").hidden = entries.length === 0;
  const rows = entries.map((x, i) => {
    const c = x.report?.container?.kind ?? (x.error ? "读取失败" : "探测中");
    const ratio = x.size ? ((x.readBytes / x.size) * 100).toFixed(x.readBytes / x.size < 0.1 ? 2 : 1) : "0";
    const label = i === current ? "A" : i === compareWith ? "B" : "";
    return `<tr class="${i === current || i === compareWith ? "on" : ""}">
      <td>${esc(x.name)} <span class="mono" style="color:var(--dim)">${label}</span></td>
      <td class="mono">${esc(c)}</td>
      <td class="num">${fmtBytes(x.size)}</td>
      <td class="num">${fmtBytes(x.readBytes)}</td>
      <td class="num">${ratio}%</td>
      <td><button type="button" data-act="select" data-i="${i}">参数</button><button type="button" data-act="compare" data-i="${i}">比对</button></td>
    </tr>`;
  });
  $("fileRows").innerHTML = rows.join("");
  for (const b of $("fileRows").querySelectorAll("button")) {
    b.addEventListener("click", () => {
      const i = Number(b.dataset.i);
      if (b.dataset.act === "select") { current = i; showView("facts"); }
      else {
        compareWith = i;
        if (current === i) current = entries.findIndex((y, j) => j !== i && y.report);
        showView("diff");
      }
      renderAll();
    });
  }
}

// ---------- ① 技术参数 ----------
function firstTrack(report, kind) { return report?.tracks?.find((t) => t.kind === kind) ?? null; }
function allTracks(report, kind) { return (report?.tracks ?? []).filter((t) => t.kind === kind); }

function renderFacts() {
  const x = entries[current];
  if (!x || !x.report) {
    $("factsKv").innerHTML = x?.error ? `<div class="err">${esc(x.error)}</div>` : "";
    $("frame").innerHTML = ""; $("tracks").innerHTML = ""; $("factRows").innerHTML = ""; $("rangebar").innerHTML = ""; $("readStat").textContent = ""; $("rawJson").textContent = "";
    $("factsTitle").textContent = x ? x.name : "技术参数";
    return;
  }
  const r = x.report;
  const v = firstTrack(r, "video");
  $("factsTitle").textContent = x.name;
  const kv = [
    ["容器", `${r.container?.kind ?? ""}${r.container?.label ? " · " + r.container.label : ""}${r.container?.form_type ? " · " + r.container.form_type : ""}`],
    ["大小", `${r.file_size} B`], ["时长", fmtSec(r.duration) + (r.duration ? `（${r.duration.units}/${r.duration.timescale}）` : "")],
    ["码率", r.bitrate == null ? "（缺证）" : `${r.bitrate} b/s`],
    ["轨", `${r.tracks.length} 条`], ["标签", `${r.tags.length} 项`], ["章节", `${r.chapters.length} 个`],
    ["已读", `${fmtBytes(x.cached)} / ${fmtBytes(x.size)}（${x.size ? ((x.cached / x.size) * 100).toFixed(x.cached / x.size < 0.1 ? 2 : 1) : 0}%，${x.rounds} 轮）`],
  ];
  $("factsKv").innerHTML = kv.map(([k, val]) => `<dt>${k}</dt><dd>${esc(val)}</dd>`).join("");
  $("frame").innerHTML = frameHtml(v);
  $("readStat").textContent = `${fmtBytes(x.cached)} / ${fmtBytes(x.size)} · ${x.ranges.length} 次区间读取`;
  $("rangebar").innerHTML = x.size
    ? x.ranges.map(([at, len]) => `<i style="left:${(at / x.size) * 100}%;width:${Math.max((len / x.size) * 100, 0.4)}%"></i>`).join("")
    : "";
  const maxSec = Math.max(1, ...r.tracks.map((t) => (t.duration ? t.duration.units / t.duration.timescale : 0)));
  const maxRate = Math.max(1, ...r.tracks.map((t) => t.bitrate ?? 0));
  $("tracks").innerHTML = r.tracks.length
    ? r.tracks.map((t) => {
      const sec = t.duration ? t.duration.units / t.duration.timescale : 0;
      const h = 6 + Math.round(12 * ((t.bitrate ?? 0) / maxRate));
      const codec = [t.codec, t.width ? `${t.width}×${t.height}` : "", t.frame_rate ? fmtRate(t.frame_rate) : "", t.sample_rate ? `${t.sample_rate} Hz` : "", t.channels ? `${t.channels} ch` : ""].filter(Boolean).join(" · ");
      return `<div class="track ${t.kind}"><span class="kind">${KIND_ZH[t.kind] ?? t.kind} #${t.id}</span><span class="codec">${esc(codec)}</span>
        <div class="bar" style="height:${h}px"><i style="width:${(sec / maxSec) * 100}%"></i></div><span class="rate">${t.bitrate ? fmtBitrate(t.bitrate) : ""}</span></div>`;
    }).join("")
    : `<div class="mono" style="color:var(--dim)">无轨道</div>`;
  const rows = [];
  const push = (a, b, c) => rows.push(`<tr><td>${esc(a)}</td><td>${esc(b)}</td><td>${esc(c)}</td></tr>`);
  push("容器", "kind", r.container?.kind ?? "null");
  if (r.container?.label) push("容器", "label", r.container.label);
  if (r.container?.form_type) push("容器", "form_type", r.container.form_type);
  if (r.container?.doctype) push("容器", "doctype", r.container.doctype);
  if (r.container?.brands) push("容器", "brands", r.container.brands.join(" "));
  if (r.container?.m2ts != null) push("容器", "m2ts", String(r.container.m2ts));
  push("文件", "file_size", `${r.file_size}`);
  push("文件", "duration", r.duration ? `${r.duration.units}/${r.duration.timescale}` : "null");
  push("文件", "bitrate", r.bitrate == null ? "null" : `${r.bitrate}`);
  for (const t of r.tracks) {
    const k = `${KIND_ZH[t.kind] ?? t.kind}[${t.id}]`;
    for (const [f, val] of Object.entries(t)) {
      if (f === "kind") continue;
      push(k, f, val == null ? "null" : typeof val === "object" ? (val.units != null ? `${val.units}/${val.timescale}` : val.num != null ? `${val.num}/${val.den}` : JSON.stringify(val)) : String(val));
    }
  }
  r.tags.forEach((t, i) => push(`标签[${i + 1}]`, t.key, t.value));
  r.chapters.forEach((c, i) => push(`章节[${i + 1}]`, c.title ?? "（无题）", `${fmtSec(c.start)}${c.end ? " – " + fmtSec(c.end) : ""}`));
  $("factRows").innerHTML = rows.join("");
  $("rawJson").textContent = x.json;
}

function frameHtml(v) {
  if (!v || !v.width || !v.height) return `<figcaption class="mono" style="color:var(--dim)">无视频轨</figcaption>`;
  const rot = v.rotation === 90 || v.rotation === 270 || v.rotation === -90 || v.rotation === -270;
  const w = rot ? v.height : v.width;
  const h = rot ? v.width : v.height;
  const maxW = 240, maxH = 150;
  const s = Math.min(maxW / w, maxH / h);
  const g = gcd(w, h);
  const ratio = w / h;
  const ratioText = Number.isInteger(ratio) ? `${ratio}:1` : `${w / g}:${h / g}`;
  return `<div class="frame-box-wrap"><div class="frame-box" style="width:${Math.max(6, Math.round(w * s))}px;height:${Math.max(4, Math.round(h * s))}px"></div></div>
    <figcaption>${w} × ${h} · ${ratioText}${rot ? ` · 旋转 ${v.rotation}°` : ""}${v.frame_rate ? ` · ${fmtRate(v.frame_rate)} fps` : ""}</figcaption>`;
}

// ---------- ② 规范核对 ----------
function renderSpecPick() {
  const html = SPEC_NAMES.map((n) => `<button type="button" data-spec="${n}" class="${currentSpec === n ? "on" : ""}">${n}</button>`);
  html.push(`<button type="button" data-spec="custom" class="custom ${currentSpec === "custom" ? "on" : ""}">${customSpec ? esc(customSpec.name) : "自定义规范（拖入 JSON）"}</button>`);
  $("specPick").innerHTML = html.join("");
  for (const b of $("specPick").querySelectorAll("button")) {
    b.addEventListener("click", async () => {
      const name = b.dataset.spec;
      if (name === "custom" && !customSpec) { setStatus("把规范 JSON 拖到页面上"); return; }
      currentSpec = name;
      renderSpecPick();
      await runSpecCheck();
    });
  }
}

async function loadSpecText(name) {
  if (name === "custom") return customSpec.text;
  try {
    const r = await fetch(`../specs/${name}.json`);
    if (r.ok) return await r.text();
  } catch {}
  return JSON.stringify(SPEC_FALLBACK[name]);
}

async function runSpecCheck() {
  const x = entries[current];
  lastCheck = null;
  if (!x || !x.report) { renderSpec(); return; }
  const text = await loadSpecText(currentSpec);
  const b = enc.encode(text);
  const idx = e.web_alloc(b.length);
  view().set(b, e.web_buf_ptr(idx));
  const rc = e.web_spec_check(x.slot, idx);
  e.web_free(idx);
  lastCheck = { rc, json: resultText(), parsed: null, slot: x.slot, spec: currentSpec };
  try { lastCheck.parsed = JSON.parse(lastCheck.json); } catch {}
  renderSpec();
}

function renderSpec() {
  if (!lastCheck) { $("specSummary").innerHTML = `<span>先选一份规范</span>`; $("checkRows").innerHTML = ""; return; }
  const p = lastCheck.parsed;
  if (lastCheck.rc !== 0 || !p?.checks) {
    $("specSummary").innerHTML = `<span>规范核对未执行</span><span class="mono">rc ${lastCheck.rc}</span>`;
    $("checkRows").innerHTML = `<tr><td colspan="4" class="err">${esc(lastCheck.json)}</td></tr>`;
    return;
  }
  $("specSummary").innerHTML = [
    `<span>规范<b>${esc(p.spec_id)} ${esc(p.spec_version ?? "")}</b></span>`,
    `<span>文件<b>${esc(p.path ?? "")}</b></span>`,
    `<span>通过<b>${p.passed_count}</b></span><span>未通过<b>${p.failed_count}</b></span>`,
    `<span class="tag ${p.passed ? "pass" : "fail"}">${p.passed ? "PASS" : "FAIL"}</span>`,
  ].join("");
  $("checkRows").innerHTML = p.checks.map((c) => `<tr class="${c.passed ? "pass" : "fail"}">
    <td><span class="tag ${c.passed ? "pass" : "fail"}">${c.passed ? "PASS" : "FAIL"}</span></td>
    <td>${esc(c.target)}.${esc(c.field)}</td><td>${esc(c.expected)}</td><td>${esc(c.actual ?? "null")}</td></tr>`).join("");
}

// ---------- ③ 比对 / 盘点 ----------
async function runDiff() {
  const a = entries[current], b = entries[compareWith];
  lastDiff = null;
  if (a?.report && b?.report && current !== compareWith) {
    const rc = e.web_compare(a.slot, b.slot);
    lastDiff = { rc, json: resultText(), parsed: null };
    try { lastDiff.parsed = JSON.parse(lastDiff.json); } catch {}
  }
  e.web_inv_clear();
  let added = 0;
  for (const x of entries) if (x.report && e.web_inv_add(x.slot) === 0) added++;
  lastInventory = null;
  if (added) {
    const rc = e.web_inv_json();
    if (rc === 0) lastInventory = JSON.parse(resultText());
  }
  renderDiff();
}

function renderDiff() {
  const a = entries[current], b = entries[compareWith];
  const slotHtml = (x, tag) => x ? `<b>${esc(x.name)}</b><span class="mono">${fmtBytes(x.size)} · ${esc(x.report?.container?.kind ?? x.error ?? "未探测")} · 已读 ${fmtBytes(x.cached)}</span>` : `<b>${tag}</b><span class="mono">在文件表点「比对」指定</span>`;
  $("slotA").className = `slot a ${a ? "" : "empty"}`;
  $("slotB").className = `slot b ${b ? "" : "empty"}`;
  $("slotA").innerHTML = slotHtml(a, "A");
  $("slotB").innerHTML = slotHtml(b, "B");
  if (!lastDiff?.parsed?.entries) {
    $("diffRows").innerHTML = current === compareWith && b ? `<tr><td colspan="4" class="mono" style="color:var(--dim)">A 与 B 是同一文件；点另一行的「比对」</td></tr>` : "";
  } else {
    const p = lastDiff.parsed;
    $("diffRows").innerHTML = p.entries.map((en) => `<tr class="${en.identical ? "same" : "diff"}">
      <td><span class="tag ${en.identical ? "same" : "diff"}">${en.identical ? "SAME" : "DIFF"}</span></td>
      <td>${esc(en.path)}</td><td>${esc(en.left ?? "null")}</td><td>${esc(en.right ?? "null")}</td></tr>`).join("");
  }
  const inv = lastInventory;
  if (!inv) { $("invStat").textContent = ""; $("invCounts").innerHTML = ""; $("invRows").innerHTML = ""; return; }
  $("invStat").textContent = `${inv.files_total} 个文件`;
  const counts = (m) => Object.entries(m).map(([k, v]) => `${k} ${v}`).join(" · ") || "0";
  $("invCounts").innerHTML = [
    `<span>已识别<b>${inv.files_recognized}</b></span>`, `<span>未知格式<b>${inv.files_unknown}</b></span>`, `<span>总字节<b>${inv.total_bytes}</b></span>`,
    `<span>容器<b>${esc(counts(inv.container_counts))}</b></span>`, `<span>视频编码<b>${esc(counts(inv.video_codecs))}</b></span>`, `<span>音频编码<b>${esc(counts(inv.audio_codecs))}</b></span>`,
  ].join("");
  $("invRows").innerHTML = inv.files.map((f) => `<tr><td title="${esc(f.path)}">${esc(f.path.split("/").pop())}</td><td>${esc(f.container)}</td><td>${f.file_size}</td><td>${f.duration ? `${f.duration.units}/${f.duration.timescale}` : "null"}</td>
    <td>${esc(f.video?.codec ?? "null")}</td><td>${f.video ? `${f.video.width}×${f.video.height}` : "null"}</td><td>${f.video?.frame_rate ?? "null"}</td>
    <td>${esc(f.audio?.codec ?? "null")}</td><td>${f.audio?.sample_rate ?? "null"}</td></tr>`).join("");
}

// ---------- 导出 ----------
function download(name, text, type) {
  const a = document.createElement("a");
  a.href = URL.createObjectURL(new Blob([text], { type }));
  a.download = name;
  a.click();
  setTimeout(() => URL.revokeObjectURL(a.href), 1000);
}
const csvCell = (s) => `"${String(s ?? "").replace(/"/g, '""')}"`;
function factRows(x) {
  const r = x.report, rows = [["容器", "kind", r.container?.kind ?? "null"]];
  if (r.container?.label) rows.push(["容器", "label", r.container.label]);
  if (r.container?.form_type) rows.push(["容器", "form_type", r.container.form_type]);
  if (r.container?.doctype) rows.push(["容器", "doctype", r.container.doctype]);
  rows.push(["文件", "file_size", String(r.file_size)], ["文件", "duration", r.duration ? `${r.duration.units}/${r.duration.timescale}` : "null"], ["文件", "bitrate", r.bitrate == null ? "null" : String(r.bitrate)]);
  for (const t of r.tracks) for (const [f, val] of Object.entries(t)) if (f !== "kind") rows.push([`${t.kind}[${t.id}]`, f, val == null ? "null" : typeof val === "object" ? (val.units != null ? `${val.units}/${val.timescale}` : val.num != null ? `${val.num}/${val.den}` : JSON.stringify(val)) : String(val)]);
  r.tags.forEach((t, i) => rows.push([`tag[${i + 1}]`, t.key, t.value]));
  r.chapters.forEach((c, i) => rows.push([`chapter[${i + 1}]`, c.title ?? "", fmtSec(c.start)]));
  return rows;
}
function doExport(kind) {
  const x = entries[current];
  if (kind === "json" && x?.json) download(`${x.name}.report.json`, x.json, "application/json");
  if (kind === "csv" && x?.report) download(`${x.name}.facts.csv`, "section,track,field,value\n" + factRows(x).map((r) => r.map(csvCell).join(",")).join("\n") + "\n", "text/csv");
  if (kind === "txt" && x?.report) download(`${x.name}.facts.txt`, factRows(x).map(([a, b, c]) => `${a}\t${b}\t${c}`).join("\n") + "\n", "text/plain");
  if (kind === "spec-json" && lastCheck) download(`${x?.name ?? "report"}.${currentSpec}.check.json`, lastCheck.json, "application/json");
  if (kind === "spec-csv" && lastCheck?.parsed?.checks) download(`${x?.name ?? "report"}.${currentSpec}.check.csv`, "result,target,field,expected,actual\n" + lastCheck.parsed.checks.map((c) => [c.passed ? "PASS" : "FAIL", c.target, c.field, c.expected, c.actual ?? "null"].map(csvCell).join(",")).join("\n") + "\n", "text/csv");
  if (kind === "diff-json" && lastDiff) download(`compare.${entries[current]?.name}.${entries[compareWith]?.name}.json`, lastDiff.json, "application/json");
  if (kind === "inv-csv" && lastInventory) download("inventory.csv", "path,container,file_size,duration_num,duration_den,video_codec,width,height,frame_rate,audio_codec,sample_rate\n" + lastInventory.files.map((f) => [f.path, f.container, f.file_size, f.duration?.units ?? "", f.duration?.timescale ?? "", f.video?.codec ?? "", f.video?.width ?? "", f.video?.height ?? "", f.video?.frame_rate ?? "", f.audio?.codec ?? "", f.audio?.sample_rate ?? ""].map(csvCell).join(",")).join("\n") + "\n", "text/csv");
  if (kind === "inv-json" && lastInventory) download("inventory.json", JSON.stringify(lastInventory, null, 2) + "\n", "application/json");
}

// ---------- 事件 ----------
function bind() {
  const drop = $("drop");
  document.addEventListener("dragover", (ev) => { ev.preventDefault(); drop.classList.add("over"); });
  document.addEventListener("dragleave", () => drop.classList.remove("over"));
  document.addEventListener("drop", (ev) => {
    ev.preventDefault();
    drop.classList.remove("over");
    if (ev.dataTransfer?.files?.length) handleFiles([...ev.dataTransfer.files]);
  });
  drop.addEventListener("click", () => $("pick").click());
  $("pick").addEventListener("change", (ev) => { if (ev.target.files?.length) handleFiles([...ev.target.files]); ev.target.value = ""; });
  for (const b of document.querySelectorAll("#views button")) b.addEventListener("click", () => { if (b.dataset.view === "diff") runDiff(); showView(b.dataset.view); });
  for (const b of document.querySelectorAll("[data-export]")) b.addEventListener("click", () => doExport(b.dataset.export));
}

(async () => {
  bind();
  renderSpecPick();
  try {
    await loadWasm();
  } catch (err) {
    setStatus(`wasm 加载失败：${String(err?.message ?? err)}（先在仓库根目录运行 bash web/build_wasm.sh）`);
  }
})();

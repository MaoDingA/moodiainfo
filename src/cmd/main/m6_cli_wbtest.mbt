///|
// m6_cli_wbtest.mbt — 规范检查 / 两文件对比 / 目录盘点 CLI 的端到端白盒测试（native，走同一分发入口 dn_main_dispatch）。
// ①选项解析正反例（纯函数）；②--spec：单文件 PASS rc 0 / FAIL rc 1 / 坏规范 rc 2 / 规范文件不存在 rc 1 / --spec --batch 目录 /
//   五种 --Output + --Full + --Language=en；③--compare：同文件 rc 0 / 异文件 rc 1 / 参数个数错 rc 2 / 五种输出；
// ④--batch：嵌套子目录稳定排序盘点（隐藏项跳过、未知格式计数）/ 空目录 / 五种输出 / 目录不存在 rc 1；⑤无本组选项 → 旧分发零变化。
// 临时件只在本包 _build/m6_cli_test_<tag>_<ts>/，创建即登记 + defer 逐件清理（复用 dn2 工装）。

///|
/// 44.1 kHz 版 WAV 夹具（与 m5_wav 只差采样率 / 字节率）
fn m6_wav_44k() -> Bytes {
  let fmt = b"fmt " +
    b"\x10\x00\x00\x00" +
    b"\x01\x00" +
    b"\x02\x00" +
    b"\x44\xAC\x00\x00" +
    b"\x00\xB1\x02\x00" +
    b"\x04\x00" +
    b"\x10\x00"
  let data = b"data" + b"\x40\x06\x00\x00" + Bytes::make(1600, b'\x00')
  let body = b"WAVE" + fmt + data
  b"RIFF" + b"\x64\x06\x00\x00" + body
}

///|
/// BWF 48 kHz 24-bit 规范（本夹具是 16-bit，故意让 bit_depths 不写）
fn m6_spec_bwf_ok() -> String {
  "{\"spec_schema_version\":\"0.1\",\"id\":\"t_bwf\",\"name\":\"BWF\",\"spec_version\":\"1.0.0\"," +
  "\"container\":{\"kinds\":[\"riff\"],\"riff_form_types\":[\"WAVE\"]}," +
  "\"track_counts\":{\"video\":{\"max\":0},\"audio\":{\"min\":1,\"max\":1}}," +
  "\"audio\":{\"codecs\":[\"pcm_s16le\"],\"sample_rates\":[48000]}}"
}

///|
async fn m6_setup(t : D2Temp, tag : String) -> String {
  let root = d2_root(t, "m6_" + tag)
  d2_write(t, root + "/a.wav", m5_wav())
  root
}

///|
/// 写规范 JSON 文本（UTF-8 文本写盘；String::to_bytes 是 UTF-16，不能用）
async fn m6_write_spec(
  t : D2Temp,
  root : String,
  name : String,
  text : String,
) -> String {
  let p = root + "/" + name
  @fs.write_text(p, text, create_mode=@fs.CreateMode::CreateNew)
  t.files.push(p)
  p
}

// ---------- ① 纯函数 ----------

///|
test "m6-1）选项解析：无本组选项 → None；--spec=X / --spec X；--compare 恰 2 件；--batch 恰 1 目录；--spec --batch；反例 Err" {
  assert_eq(m6_parse([]).unwrap() is None, true)
  assert_eq(m6_parse(["a.mov"]).unwrap() is None, true)
  assert_eq(m6_parse(["--Full", "a.mov"]).unwrap() is None, true)
  let s1 = m6_parse(["--spec=specs/x.json", "a.mov"]).unwrap().unwrap()
  assert_eq(s1.mode, "spec")
  assert_eq(s1.spec_path, Some("specs/x.json"))
  assert_eq(s1.shared.rest, ["a.mov"])
  let s2 = m6_parse([
      "--spec", "specs/x.json", "--Output=JSON", "--Language=en", "--Full", "--ParseSpeed=0.5",
      "a.mov", "b.mov",
    ])
    .unwrap()
    .unwrap()
  assert_eq(s2.mode, "spec")
  assert_eq(s2.spec_path, Some("specs/x.json"))
  assert_eq(s2.shared.rest, ["a.mov", "b.mov"])
  assert_eq(s2.shared.output, "JSON")
  assert_eq(s2.shared.language, "en")
  assert_eq(s2.shared.full, true)
  let c = m6_parse(["--compare", "a.mov", "b.mov"]).unwrap().unwrap()
  assert_eq(c.mode, "compare")
  let b = m6_parse(["--batch", "dir"]).unwrap().unwrap()
  assert_eq(b.mode, "batch")
  let sb = m6_parse(["--spec=x.json", "--batch", "dir"]).unwrap().unwrap()
  assert_eq(sb.mode, "spec_batch")
  assert_eq(sb.shared.rest, ["dir"])
  // 反例
  let bad : Array[Array[String]] = [
    ["--spec"],
    ["--spec", "x.json"],
    ["--compare", "a"],
    ["--compare", "a", "b", "c"],
    ["--compare"],
    ["--batch"],
    ["--batch", "a", "b"],
    ["--spec=x.json", "--batch", "a", "b"],
    ["--spec=x.json", "--compare", "a", "b"],
    ["--compare", "--batch", "a"],
    ["--spec=x.json", "--spec=y.json", "a"],
    ["--compare", "--compare", "a", "b"],
    ["--spec=x.json", "--Inform=General;%path%", "a"],
    ["--compare", "--Inform", "a", "b"],
    ["--Output=Bogus", "--spec=x.json", "a"],
  ]
  for args in bad {
    match m6_parse(args) {
      Ok(_) => assert_true(false, msg="应 Err：\{args.join(" ")}")
      Err(e) => {
        assert_false(e.contains("\n"))
        assert_true(e.length() > 0)
      }
    }
  }
  // `--` 之后一律当路径
  let dash = m6_parse(["--spec=x.json", "--", "--compare"]).unwrap().unwrap()
  assert_eq(dash.mode, "spec")
  assert_eq(dash.shared.rest, ["--compare"])
}

// ---------- ② --spec ----------

///|
async test "m6-2）--spec：单文件 PASS rc 0 / FAIL rc 1 / 坏规范 rc 2 / 规范不存在 rc 1 / 空目标 rc 2 / --Inform rc 2" {
  let t = d2_reg()
  defer d2_clean(t)
  let root = m6_setup(t, "spec")
  let ok = m6_write_spec(t, root, "ok.json", m6_spec_bwf_ok())
  let bad = m6_write_spec(
    t, root, "bad.json", "{\"spec_schema_version\":\"0.1\",\"id\":\"t\",\"name\":\"T\",\"spec_version\":\"1.0.0\",\"audio\":{\"sample_rates\":[44100]}}",
  )
  let broken = m6_write_spec(t, root, "broken.json", "{")
  let unknown = m6_write_spec(
    t, root, "unknown.json", "{\"spec_schema_version\":\"0.1\",\"id\":\"t\",\"name\":\"T\",\"spec_version\":\"1.0.0\",\"typo\":1}",
  )
  let s = d2_sinks()
  let rc = d2_run(s, ["--spec", ok, root + "/a.wav"])
  assert_eq(rc, 0, msg=s.err.join("\n"))
  assert_true(s.out.join("\n").contains("通过: true"), msg=s.out.join("\n"))
  assert_eq(s.err.length(), 0)
  // FAIL rc 1：默认只列未通过项，含 expected vs actual
  let f = d2_sinks()
  let rc2 = d2_run(f, ["--spec=" + bad, root + "/a.wav"])
  assert_eq(rc2, 1)
  let text = f.out.join("\n")
  assert_true(text.contains("通过: false"), msg=text)
  assert_true(text.contains("FAILED: expected=44100; actual=48000"))
  // 坏 JSON / 未知键 → rc 2，err 单行
  let b = d2_sinks()
  assert_eq(d2_run(b, ["--spec", broken, root + "/a.wav"]), 2)
  assert_eq(b.err.length(), 1)
  assert_true(b.err[0].contains("规范 JSON"))
  let u = d2_sinks()
  assert_eq(d2_run(u, ["--spec", unknown, root + "/a.wav"]), 2)
  assert_true(u.err[0].contains("未知键"))
  // 规范文件不存在 → rc 1；目标文件不存在 → rc 1
  let n = d2_sinks()
  assert_eq(d2_run(n, ["--spec", root + "/nope.json", root + "/a.wav"]), 1)
  let m = d2_sinks()
  assert_eq(d2_run(m, ["--spec", ok, root + "/nope.wav"]), 1)
  assert_eq(m.err.length(), 1)
  // 空目标 → 2；--Inform → 2
  let e = d2_sinks()
  assert_eq(d2_run(e, ["--spec", ok]), 2)
  assert_eq(
    d2_run(d2_sinks(), [
      "--spec",
      ok,
      "--Inform=General;%path%",
      root + "/a.wav",
    ]),
    2,
  )
}

///|
async test "m6-3）--spec 五种 --Output + --Full + --Language=en；--ParseSpeed 组合；--spec --batch 目录检查（含子目录）rc 0 / 1" {
  let t = d2_reg()
  defer d2_clean(t)
  let root = m6_setup(t, "specout")
  let ok = m6_write_spec(t, root, "ok.json", m6_spec_bwf_ok())
  // JSON：单文件 → BatchSpecResult（file_count 1、passed true、checks 数组）
  let j = d2_sinks()
  assert_eq(d2_run(j, ["--spec", ok, "--Output=JSON", root + "/a.wav"]), 0)
  let jt = j.out.join("\n")
  assert_true(jt.contains("\"schema_version\": \"1.1\""))
  assert_true(jt.contains("\"spec_id\": \"t_bwf\""))
  assert_true(jt.contains("\"file_count\": 1"))
  assert_true(jt.contains("\"passed\": true"))
  assert_true(jt.contains("\"rule_id\": \"audio.sample_rates\""))
  // CSV：表头 + 行；--Full 列出通过项（默认不列）
  let c = d2_sinks()
  assert_eq(d2_run(c, ["--spec=" + ok, "--Output=CSV", root + "/a.wav"]), 0)
  let ct = c.out.join("\n")
  assert_true(ct.contains("\"section\",\"index\"") || ct.contains("section"))
  assert_true(ct.contains("spec_id"))
  assert_false(ct.contains("passed: expected=48000"))
  let cf = d2_sinks()
  assert_eq(
    d2_run(cf, ["--spec=" + ok, "--Output=CSV", "--Full", root + "/a.wav"]),
    0,
  )
  assert_true(
    cf.out.join("\n").contains("passed: expected=48000; actual=48000"),
  )
  // HTML / XML / Text（en）
  let h = d2_sinks()
  assert_eq(d2_run(h, ["--spec=" + ok, "--Output=HTML", root + "/a.wav"]), 0)
  assert_true(h.out.join("\n").contains("data-schema-version"))
  let x = d2_sinks()
  assert_eq(d2_run(x, ["--spec=" + ok, "--Output=XML", root + "/a.wav"]), 0)
  assert_true(x.out.join("\n").contains("<?xml"))
  let en = d2_sinks()
  assert_eq(
    d2_run(en, [
      "--spec=" + ok,
      "--Language=en",
      "--ParseSpeed=0.5",
      root + "/a.wav",
    ]),
    0,
  )
  let et = en.out.join("\n")
  assert_true(et.contains("Spec check"))
  assert_true(et.contains("Passed: true"))
  assert_false(et.contains("规范检查"))
  // --spec --batch 目录：子目录里的文件也检查；目录里混着规范 JSON（非媒体）→ 读失败计 1 → rc 1
  d2_mkdir(t, root + "/sub")
  d2_write(t, root + "/sub/b.wav", m6_wav_44k())
  let ok_dir = d2_sinks()
  assert_eq(d2_run(ok_dir, ["--spec", ok, "--batch", root + "/"]), 1)
  // 换纯媒体目录：两件都过 → rc 0
  let media = d2_root(t, "m6_media")
  d2_write(t, media + "/a.wav", m5_wav())
  d2_write(t, media + "/c.wav", m5_wav())
  assert_eq(d2_run(d2_sinks(), ["--spec", ok, "--batch", media]), 0)
  d2_write(t, media + "/b44.wav", m6_wav_44k())
  let mix = d2_sinks()
  assert_eq(d2_run(mix, ["--spec", ok, "--batch", media]), 1)
  let mt = mix.out.join("\n")
  assert_true(mt.contains("通过: false"), msg=mt)
  assert_true(mt.contains("44100"))
  assert_true(mt.contains("检查文件数: 3"))
}

// ---------- ③ --compare ----------

///|
async test "m6-4）--compare：同文件 rc 0 / 异文件 rc 1 / 参数个数错 rc 2 / 五种 --Output + --Full + en" {
  let t = d2_reg()
  defer d2_clean(t)
  let root = m6_setup(t, "cmp")
  let a = root + "/a.wav"
  let same = d2_sinks()
  assert_eq(d2_run(same, ["--compare", a, a]), 0)
  let st = same.out.join("\n")
  assert_true(st.contains("完全一致: true"))
  assert_true(st.contains("相同项数: "))
  // 异文件：默认只列差异项；--Full 列全部
  d2_write(t, root + "/b.wav", m6_wav_44k())
  let diff = d2_sinks()
  assert_eq(d2_run(diff, ["--compare", a, root + "/b.wav"]), 1)
  let dt = diff.out.join("\n")
  assert_true(dt.contains("完全一致: false"))
  assert_true(dt.contains("DIFF: left=48000; right=44100"))
  assert_true(dt.contains("差异项数: "))
  assert_false(dt.contains("identical: riff"))
  let full = d2_sinks()
  assert_eq(d2_run(full, ["--compare", a, root + "/b.wav", "--Full"]), 1)
  assert_true(full.out.join("\n").contains("identical: riff"))
  // 参数个数错 → 2
  assert_eq(d2_run(d2_sinks(), ["--compare", a]), 2)
  assert_eq(d2_run(d2_sinks(), ["--compare", a, a, a]), 2)
  assert_eq(d2_run(d2_sinks(), ["--compare"]), 2)
  // 文件不存在 → 1
  assert_eq(d2_run(d2_sinks(), ["--compare", a, root + "/nope.wav"]), 1)
  // 五种输出
  let j = d2_sinks()
  assert_eq(d2_run(j, ["--compare", a, root + "/b.wav", "--Output=JSON"]), 1)
  let jt = j.out.join("\n")
  assert_true(jt.contains("\"identical\": false"))
  assert_true(jt.contains("\"left_path\": \"" + a + "\""))
  assert_true(jt.contains("\"path\": \"audio[0].sample_rate\""))
  let c = d2_sinks()
  assert_eq(d2_run(c, ["--compare", a, a, "--Output=CSV"]), 0)
  assert_true(c.out.join("\n").contains("left_path"))
  let h = d2_sinks()
  assert_eq(d2_run(h, ["--compare", a, a, "--Output=HTML", "--Language=en"]), 0)
  assert_true(h.out.join("\n").contains("data-schema-version"))
  let x = d2_sinks()
  assert_eq(d2_run(x, ["--compare", a, a, "--Output=XML"]), 0)
  assert_true(x.out.join("\n").contains("<?xml"))
  let en = d2_sinks()
  assert_eq(
    d2_run(en, ["--compare", a, a, "--Language=en", "--ParseSpeed=1"]),
    0,
  )
  assert_true(en.out.join("\n").contains("Identical: true"))
}

// ---------- ④ --batch ----------

///|
async test "m6-5）--batch：嵌套子目录稳定排序盘点（隐藏项跳过、未知格式计数、读错计数）/ 空目录 / 五种输出 / 目录不存在 rc 1 / 参数错 rc 2" {
  let t = d2_reg()
  defer d2_clean(t)
  let root = m6_setup(t, "inv")
  d2_mkdir(t, root + "/z.txt.d")
  d2_mkdir(t, root + "/a_sub")
  d2_write(t, root + "/a_sub/x.wav", m6_wav_44k())
  d2_write(t, root + "/z.txt.d/plain.txt", b"hello")
  d2_write(t, root + "/.hidden.wav", m5_wav())
  d2_write(t, root + "/empty.bin", b"")
  let s = d2_sinks()
  let rc = d2_run(s, ["--batch", root])
  assert_eq(rc, 0, msg=s.err.join("\n"))
  let text = s.out.join("\n")
  assert_true(text.contains("扫描文件数: 4"), msg=text)
  assert_true(text.contains("已识别文件数: 2"), msg=text)
  // 纯文本与 0 字节文件都读得出报告但容器为 unknown → 计入未知格式（读错须是真的读不出，这里为 0）
  assert_true(text.contains("未知格式文件数: 2"))
  assert_true(text.contains("读取失败数: 0"))
  assert_true(text.contains("riff: 2"))
  assert_true(text.contains("pcm_s16le: 2"))
  assert_true(text.contains("48000"))
  assert_true(text.contains("44100"))
  // 稳定字典序：a.wav 在 a_sub/x.wav 之前，z.txt.d/plain.txt 在最后
  let ia = text.find("a.wav").unwrap()
  let ix = text.find("a_sub/x.wav").unwrap()
  let iz = text.find("plain.txt").unwrap()
  assert_true(ia < ix && ix < iz, msg=text)
  assert_false(text.contains(".hidden.wav"))
  // 空目录：0 文件 rc 0
  let empty = d2_root(t, "m6_empty")
  let e = d2_sinks()
  assert_eq(d2_run(e, ["--batch", empty]), 0)
  assert_true(e.out.join("\n").contains("扫描文件数: 0"))
  // 目录不存在 → 1；参数错 → 2
  assert_eq(d2_run(d2_sinks(), ["--batch", root + "/nope"]), 1)
  assert_eq(d2_run(d2_sinks(), ["--batch"]), 2)
  assert_eq(d2_run(d2_sinks(), ["--batch", root, root]), 2)
  // 五种输出
  let j = d2_sinks()
  assert_eq(d2_run(j, ["--batch", root, "--Output=JSON"]), 0)
  let jt = j.out.join("\n")
  assert_true(jt.contains("\"report_kind\": \"inventory\""))
  assert_true(jt.contains("\"files_total\": 4"))
  assert_true(jt.contains("\"files_unknown\": 2"))
  assert_true(jt.contains("\"read_error_count\": 0"))
  assert_true(jt.contains("\"total_bytes\": "))
  assert_true(jt.contains("\"container_counts\""))
  assert_true(jt.contains("\"sample_rate\": 44100"))
  let c = d2_sinks()
  assert_eq(d2_run(c, ["--batch", root, "--Output=CSV"]), 0)
  assert_true(c.out.join("\n").contains("files_total"))
  let h = d2_sinks()
  assert_eq(d2_run(h, ["--batch", root, "--Output=HTML", "--Language=en"]), 0)
  assert_true(h.out.join("\n").contains("data-schema-version"))
  let x = d2_sinks()
  assert_eq(d2_run(x, ["--batch", root, "--Output=XML"]), 0)
  assert_true(x.out.join("\n").contains("<?xml"))
}

// ---------- ⑤ 旧分发零变化 ----------

///|
async test "m6-6）无本组选项：[] / [--json] / [--Full 文件] / [--disc 目录] 都不进本组入口（m6_parse → None）" {
  let t = d2_reg()
  defer d2_clean(t)
  let root = m6_setup(t, "legacy")
  assert_eq(m6_parse(["--json", root + "/a.wav"]).unwrap() is None, true)
  assert_eq(m6_parse(["--disc", root]).unwrap() is None, true)
  let s = d2_sinks()
  assert_eq(d2_run(s, ["--json", root + "/a.wav"]), 0)
  assert_true(s.out.join("\n").contains("\"schema_version\""))
  // 旧文本路径对同一文件 rc 0 且无 err
  let p = d2_sinks()
  assert_eq(d2_run(p, [root + "/a.wav"]), 0)
  assert_eq(p.err.length(), 0)
}

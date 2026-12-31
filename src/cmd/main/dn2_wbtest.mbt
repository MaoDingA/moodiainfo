///|
// disc_native2 · 复核校核反例（先在 DN1 旧扫描逻辑上跑出失败，再修）：
//   ① 参数分发抽成私有 fn `dn_main_dispatch`，同一入口测两种合法形式 / 缺目录 / 多参 / 旧单独 --json 仍 1 / 普通文件行为按 D；
//   ② dir.next / file.kind / file.size 抛错 → 单行错误 + 退出码 1；read_into 循环读够 want，非零期望遇提前零按 I/O 失败；
//   ③ 子目录单独有界：根 64/65 保留；VIDEO_TS 超过 64 个无关文件仍认；只认固定入口；大小写重名走纯语法（合成名字数组测真实去歧义入口）；
//   ④ size 经 Double 舍入 → repr；schema_version 用根包常量；
//   ⑤ Windows 反斜杠 / 盘符 → 纯语法测试（拒绝路径不喂真实文件系统）。
// 临时件只在本实现 _build/disc_native2_test_<ts>_<tag>/，创建成功立刻登记 + defer 清理（逐件、非递归、递减 i -= 1）。

///|
/// 待清理登记（创建成功立刻 push；defer 时逐件删、非递归）
struct D2Temp {
  files : Array[String]
  dirs : Array[String]
}

///|
fn d2_reg() -> D2Temp {
  { files: [], dirs: [], }
}

///|
async fn d2_mkdir(t : D2Temp, dir : String) -> Unit {
  @fs.mkdir(dir, recursive=false, allow_existing=false)
  t.dirs.push(dir)
}

///|
async fn d2_write(t : D2Temp, path : String, content : Bytes) -> Unit {
  @fs.write_binary(path, content, create_mode=@fs.CreateMode::CreateNew)
  t.files.push(path)
}

///|
/// 精确清理：文件先、目录后（倒序）；逐件 remove（nocancel），不递归。递减用 `i -= 1`。
async fn d2_clean(t : D2Temp) -> Unit nocancel {
  for f in t.files {
    @fs.remove(f, recursive=false, allow_missing=true)
  }
  let mut i = t.dirs.length() - 1
  while i >= 0 {
    @fs.remove(t.dirs[i], recursive=false, allow_missing=true)
    i -= 1
  }
}

///|
async fn d2_root(t : D2Temp, tag : String) -> String {
  let dir = "_build/disc_native2_test_" + tag + "_" + @async.now().to_string()
  d2_mkdir(t, dir)
  dir
}

///|
fn d2_indx() -> Bytes {
  let b : FixedArray[Byte] = FixedArray::makei(90, fn(_i) { b'\x00' })
  b[0] = b'I'
  b[1] = b'N'
  b[2] = b'D'
  b[3] = b'X'
  b[4] = b'0'
  b[5] = b'1'
  b[11] = 78
  b[43] = 34
  b[81] = 8
  b[82] = 0x40
  Bytes::from_array(b)
}

///|
fn d2_vmg() -> Bytes {
  let b : FixedArray[Byte] = FixedArray::makei(2048, fn(_i) { b'\x00' })
  let id = b"DVDVIDEO-VMG"
  for i in 0..<12 {
    b[i] = id[i]
  }
  b[15] = 12
  b[31] = 12
  b[33] = 1
  b[199] = 1
  Bytes::from_array(b) + Bytes::make(12 * 2048, b'\x00')
}

///|
/// 捕获 sink：out / err 分开
struct D2Sinks {
  out : Array[String]
  err : Array[String]
}

///|
fn d2_sinks() -> D2Sinks {
  { out: [], err: [], }
}

///|
async fn d2_run(s : D2Sinks, args : Array[String]) -> Int32 {
  dn_main_dispatch(args, fn(x) { let _ = s.out.push(x) }, fn(x) {
    let _ = s.err.push(x)
  })
}

///|
async test "分发①·同一入口：两种合法形式认；缺目录 / 多参 → 2；旧单独 --json → 1；普通文件按 D（--json 多件只读第一件、-- 开头文件名可读、不存在 → 1）" {
  let t = d2_reg()
  let root = d2_root(t, "dispatch")
  defer d2_clean(t)
  d2_mkdir(t, root + "/BDMV")
  d2_write(t, root + "/BDMV/index.bdmv", d2_indx())
  d2_write(t, root + "/plain.txt", b"hello")
  d2_write(t, root + "/--dashname", b"hello")
  let s = d2_sinks()
  assert_eq(d2_run(s, ["--disc", root]), 0)
  assert_true(s.out[s.out.length() - 1].contains("Blu-ray"))
  assert_eq(d2_run(s, ["--json", "--disc", root]), 0)
  assert_true(s.out[s.out.length() - 1].contains("\"kind\":\"bdmv\""))
  assert_eq(d2_run(s, ["--disc"]), 2)
  assert_eq(d2_run(s, ["--json", "--disc"]), 2)
  assert_eq(d2_run(s, ["--disc", root, root]), 2)
  assert_eq(d2_run(s, ["--json", "--disc", root, "x"]), 2)
  assert_eq(d2_run(s, ["--json"]), 1)
  // 普通文件按 D：`--json 文件 额外` 只读第一件 → 0
  assert_eq(d2_run(s, ["--json", root + "/plain.txt", root + "/nope.bin"]), 0)
  assert_true(s.out[s.out.length() - 1].contains("\"kind\""))
  // `--` 开头的文件名可读（D 旧行为，不当参数拒）
  assert_eq(d2_run(s, [root + "/--dashname"]), 0)
  // 不存在 → 1
  assert_eq(d2_run(s, [root + "/nope.bin"]), 1)
  assert_eq(s.err[s.err.length() - 1].contains("nope.bin"), true)
  // 无参 → 0 打用法
  assert_eq(d2_run(s, []), 0)
  assert_true(s.out[s.out.length() - 1].contains("用法"))
}

///|
async test "分发②·I/O 错误单行 + 退出码 1：入口一开始就是目录（非并发替换；核类型 → NotRegular）→ 1；stderr 单行。权限例未跑（macOS 非 root 难稳定复现）" {
  let t = d2_reg()
  let root = d2_root(t, "ioerr")
  defer d2_clean(t)
  // 稳定错误：BDMV/index.bdmv 是目录（kind=Directory → NotRegular → 1）
  d2_mkdir(t, root + "/BDMV")
  d2_mkdir(t, root + "/BDMV/index.bdmv")
  let s = d2_sinks()
  assert_eq(d2_run(s, ["--disc", root]), 1)
  let msg = s.err[s.err.length() - 1]
  assert_false(msg.contains("\n"), msg~)
  assert_true(msg.contains("不是普通文件"), msg~)
  assert_eq(d2_run(s, ["--json", "--disc", root]), 1)
  assert_false(s.err[s.err.length() - 1].contains("\n"))
}

///|
async test "分发③·子目录单独上限：VIDEO_TS 70 个无关文件仍认 DVD；BDMV 70 杂物仍认 Blu-ray；根 64 认 / 65 拒（保留）" {
  let t = d2_reg()
  let root = d2_root(t, "sublimit")
  defer d2_clean(t)
  d2_mkdir(t, root + "/VIDEO_TS")
  d2_write(t, root + "/VIDEO_TS/VIDEO_TS.IFO", d2_vmg())
  for i in 0..<70 {
    d2_write(t, root + "/VIDEO_TS/VTS_01_\{i}.VOB", b"\x00")
  }
  let s = d2_sinks()
  assert_eq(d2_run(s, ["--disc", root]), 0)
  assert_true(
    s.out[s.out.length() - 1].contains("DVD-Video"),
    msg=s.out[s.out.length() - 1],
  )
  let t2 = d2_reg()
  let root2 = d2_root(t2, "sublimit2")
  defer d2_clean(t2)
  d2_mkdir(t2, root2 + "/BDMV")
  d2_write(t2, root2 + "/BDMV/index.bdmv", d2_indx())
  for i in 0..<70 {
    d2_write(t2, root2 + "/BDMV/junk_\{i}.bin", b"\x00")
  }
  assert_eq(d2_run(s, ["--disc", root2]), 0)
  assert_true(s.out[s.out.length() - 1].contains("Blu-ray"))
  let t3 = d2_reg()
  let root3 = d2_root(t3, "rootlimit")
  defer d2_clean(t3)
  d2_mkdir(t3, root3 + "/BDMV")
  d2_write(t3, root3 + "/BDMV/index.bdmv", d2_indx())
  for i in 0..<63 {
    d2_write(t3, root3 + "/j_\{i}", b"\x00")
  }
  assert_eq(d2_run(s, ["--disc", root3]), 0)
  d2_write(t3, root3 + "/j_extra", b"\x00")
  assert_eq(d2_run(s, ["--disc", root3]), 1)
  assert_true(s.err[s.err.length() - 1].contains("条目超过上限"))
}

///|
async test "分发④·去歧义纯语法：入口名大小写重名（index.bdmv × INDEX.BDMV）→ Ambiguous；单一名（任意大小写）→ 采信；非入口名忽略" {
  // 直接测去歧义入口（合成名字数组，不依赖大小写不敏感盘能否建两份）
  let dup = dn_pick_entry(["index.bdmv", "INDEX.BDMV", "x.mpls"], is_bdmv=true)
  assert_true(dup is Err(_))
  assert_true(
    dup.unwrap_err().message().contains("歧义"),
    msg=dup.unwrap_err().message(),
  )
  let one = dn_pick_entry(["MovieObject.bdmv", "junk"], is_bdmv=true)
  assert_true(one is Ok(_))
  assert_eq(one.unwrap().length(), 1)
  let none = dn_pick_entry(["a.mpls", "b.clpi"], is_bdmv=true)
  assert_true(none is Ok(_))
  assert_eq(none.unwrap().length(), 0)
  let vts = dn_pick_entry(["VIDEO_TS.IFO", "VTS_01_0.IFO"], is_bdmv=false)
  assert_eq(vts.unwrap().length(), 1)
  let vts_dup = dn_pick_entry(["VIDEO_TS.IFO", "video_ts.ifo"], is_bdmv=false)
  assert_true(vts_dup is Err(_))
}

///|
async test "分发⑤·双目录仅一有效：BDMV 有效 + VIDEO_TS 只有坏 IFO → Blu-ray；BDMV 坏 + VIDEO_TS 有效 → DVD-Video" {
  let t = d2_reg()
  let root = d2_root(t, "oneside")
  defer d2_clean(t)
  d2_mkdir(t, root + "/BDMV")
  d2_write(t, root + "/BDMV/index.bdmv", d2_indx())
  d2_mkdir(t, root + "/VIDEO_TS")
  d2_write(
    t,
    root + "/VIDEO_TS/VIDEO_TS.IFO",
    b"DVDVIDEO-XXX" + Bytes::make(2036, b'\x00'),
  )
  let s = d2_sinks()
  assert_eq(d2_run(s, ["--disc", root]), 0)
  assert_true(
    s.out[s.out.length() - 1].contains("Blu-ray"),
    msg=s.out[s.out.length() - 1],
  )
  let t2 = d2_reg()
  let root2 = d2_root(t2, "oneside2")
  defer d2_clean(t2)
  d2_mkdir(t2, root2 + "/BDMV")
  d2_write(
    t2,
    root2 + "/BDMV/index.bdmv",
    b"INDY01\x00\x00" + Bytes::make(32, b'\x00'),
  )
  d2_mkdir(t2, root2 + "/VIDEO_TS")
  d2_write(t2, root2 + "/VIDEO_TS/VIDEO_TS.IFO", d2_vmg())
  assert_eq(d2_run(s, ["--disc", root2]), 0)
  assert_true(s.out[s.out.length() - 1].contains("DVD-Video"))
}

///|
async test "分发⑥·Int64 原样：合成 DiscScan size = 2^53+1 → JSON 文本含 \"size\":9007199254740993；schema_version = 根包常量" {
  let cands : Array[@moodiainfo.DiscCandidate] = [
    {
      path: "BDMV/index.bdmv",
      head: b"INDX",
      size: 9007199254740993L,
      is_link: false,
    },
  ]
  let scan : DiscScan = { cands, dirs_seen: 1, }
  let j = disc_json("/x", Bdmv, scan)
  assert_true(j.contains("\"size\":9007199254740993"), msg=j)
  assert_false(j.contains("9007199254740992"), msg=j)
  assert_true(
    j.contains("\"schema_version\":\"\{@moodiainfo.schema_version}\""),
    msg=j,
  )
}

///|
async test "分发⑦·Windows 路径纯语法：反斜杠 / 盘符 → 拒（不走真实文件系统）" {
  let s = d2_sinks()
  assert_eq(d2_run(s, ["--disc", "C:\\x\\BDMV"]), 1)
  assert_true(
    s.err[s.err.length() - 1].contains("反斜杠") ||
    s.err[s.err.length() - 1].contains("盘符"),
    msg=s.err[s.err.length() - 1],
  )
  assert_eq(d2_run(s, ["--disc", "C:/x/BDMV"]), 1)
  assert_true(
    s.err[s.err.length() - 1].contains("盘符"),
    msg=s.err[s.err.length() - 1],
  )
  assert_eq(d2_run(s, ["--disc", "a\\b"]), 1)
  assert_true(s.err[s.err.length() - 1].contains("反斜杠"))
  assert_eq(d2_run(s, ["--disc", "\\\\server\\share"]), 1)
}

///|
async test "分发⑧·清理登记：只测登记计数（出错清理见 dj_wbtest ③）" {
  let t = d2_reg()
  let root = d2_root(t, "cleanup")
  defer d2_clean(t)
  d2_mkdir(t, root + "/BDMV")
  d2_write(t, root + "/BDMV/index.bdmv", d2_indx())
  assert_eq(t.files.length(), 1)
  assert_eq(t.dirs.length(), 2)
  let s = d2_sinks()
  assert_eq(d2_run(s, ["--disc", root]), 0)
}

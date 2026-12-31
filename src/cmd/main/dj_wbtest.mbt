///|
// disc_ts_joint1 · 校核专项（目录纠偏）：
//   ① dn_read_full 注入测：分次读满 / 提前零 → 失败 / 抛错 → 失败（不拿正常文件冒充）；
//   ② TooManyEntries 文案：子目录 256 认 / 257 拒，盘根与直传两入口都核唯一正确数字（256），未超限认、超限不输出盘信息；根 64/65 保留；
//   ③ dn2_wbtest:136 / :287 更正名称（非并发替换、只测登记）+ 补「登记后模拟错误 → 外层断言自己路径已不存在」（用 @fs.kind 核，不用 glob）；
//   ④ 逃出异常 catch：无稳定注入点（dir.next / size 在 regular 目录上不抛），代码审 + 披露不测。
// 临时件只在本实现 _build/disc_ts_joint1_test_<ts>_<tag>/，创建成功立刻登记，defer 精确非递归清理。

///|
struct TJTemp {
  files : Array[String]
  dirs : Array[String]
}

///|
fn tj_reg() -> TJTemp {
  { files: [], dirs: [], }
}

///|
async fn tj_mkdir(t : TJTemp, dir : String) -> Unit {
  @fs.mkdir(dir, recursive=false, allow_existing=false)
  t.dirs.push(dir)
}

///|
async fn tj_write(t : TJTemp, path : String, content : Bytes) -> Unit {
  @fs.write_binary(path, content, create_mode=@fs.CreateMode::CreateNew)
  t.files.push(path)
}

///|
async fn tj_clean(t : TJTemp) -> Unit nocancel {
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
async fn tj_root(t : TJTemp, tag : String) -> String {
  let dir = "_build/disc_ts_mpa_joint1_test_" +
    tag +
    "_" +
    @async.now().to_string()
  tj_mkdir(t, dir)
  dir
}

///|
fn tj_indx() -> Bytes {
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
fn tj_vmg() -> Bytes {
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
struct TJSinks {
  out : Array[String]
  err : Array[String]
}

///|
fn tj_sinks() -> TJSinks {
  { out: [], err: [], }
}

///|
async fn tj_run(s : TJSinks, args : Array[String]) -> Int32 {
  dn_main_dispatch(args, fn(x) { let _ = s.out.push(x) }, fn(x) {
    let _ = s.err.push(x)
  })
}

///|
async test "①·dn_read_full 注入：分次读满（每次 3 字节读 10）→ 10 且内容对；提前零 → Err 含 g/w；抛错 → Err 含文案；want 0 → 0" {
  let buf : FixedArray[Byte] = FixedArray::make(10, b'\x00')
  // 分次读满：假 reader 每次写 3 字节递增
  let mut calls = 0
  let full = dn_read_full(buf, view => {
    calls = calls + 1
    let n = if view.length() > 3 { 3 } else { view.length() }
    for i in 0..<n {
      view[i] = (calls * 10 + i).to_byte()
    }
    n
  })
  assert_eq(full.unwrap(), 10)
  assert_eq(calls, 4)
  // 第 c 次写 (c*10 + i)：第 1 次 10,11,12；第 2 次 20,21,22；第 3 次 30,31,32；第 4 次只剩 1 字节 → 40
  assert_eq(buf[0], 10)
  assert_eq(buf[9], 40)
  // 提前零：第 2 次返回 0
  let buf2 : FixedArray[Byte] = FixedArray::make(6, b'\x00')
  let mut c2 = 0
  let eof = dn_read_full(buf2, _view => {
    c2 = c2 + 1
    if c2 == 1 {
      4
    } else {
      0
    }
  })
  assert_true(eof is Err(_))
  assert_true(
    eof.unwrap_err().contains("读到 4/6 提前 EOF"),
    msg=eof.unwrap_err(),
  )
  // 抛错
  let buf3 : FixedArray[Byte] = FixedArray::make(4, b'\x00')
  let raised = dn_read_full(buf3, _view => raise @io.ReaderError::UnexpectedEof)
  assert_true(raised is Err(_))
  assert_true(raised.unwrap_err().contains("EOF"), msg=raised.unwrap_err())
  // want 0
  let buf0 : FixedArray[Byte] = FixedArray::make(0, b'\x00')
  assert_eq(dn_read_full(buf0, _view => 0).unwrap(), 0)
}

///|
/// 精确取错误文案里的上限：按「（上限 」切分取最后一段，再按「）」切取首段；找不到 → ""。
/// 不用 find 的索引（字节 / 码元口径不依赖），只用 split（纯函数）。
fn tj_limit_of(msg : String) -> String {
  let parts = msg.split("（上限 ").collect()
  if parts.length() < 2 {
    return ""
  }
  let last = parts[parts.length() - 1].to_owned()
  let tail = last.split("）").collect()
  if tail.length() < 1 {
    return ""
  }
  tail[0].to_owned()
}

///|
async test "②·TooManyEntries 数字：专用路径名同时含 64 与 256（证实旧 contains 断言误拒）→ 精确取「（上限 N）」：VIDEO_TS 256 认 / 257 拒且 N=256；恰 256 含有效 IFO 两入口（根 / 直传）都识别；257 两入口都拒且不输出盘信息；根 64 认 / 65 拒 N=64" {
  let t = tj_reg()
  // 路径名刻意同时含 64 和 256：旧断言 contains("64")/contains("256") 会被时间戳 / 路径误触发
  let root = tj_root(t, "x64x256x")
  defer tj_clean(t)
  tj_mkdir(t, root + "/VIDEO_TS")
  let s = tj_sinks()
  // ---- 先证实旧断言误拒：对一个 257 拒的真实文案，contains("64") 为真（路径含 64）----
  for i in 0..<257 {
    tj_write(t, root + "/VIDEO_TS/j_\{i}", b"\x00")
  }
  assert_eq(tj_run(s, ["--disc", root]), 1)
  let msg257 = s.err[s.err.length() - 1]
  assert_true(root.contains("64") && root.contains("256"), msg=root)
  assert_true(msg257.contains(root), msg=msg257)
  // 旧断言在这条真文案上会误拒：文案含路径 → 含 "64"
  assert_true(msg257.contains("64"), msg=msg257)
  // 精确匹配：上限只在「（上限 N）」处
  assert_eq(tj_limit_of(msg257), "256")
  assert_false(msg257.contains("上限 64"), msg=msg257)
  // 回到恰 256：删掉最后一件
  @fs.remove(root + "/VIDEO_TS/j_256", recursive=false, allow_missing=false)
  // ---- 恰 256 含有效入口（255 杂物 + VIDEO_TS.IFO = 256）→ 两入口都识别 ----
  @fs.remove(root + "/VIDEO_TS/j_255", recursive=false, allow_missing=false)
  tj_write(t, root + "/VIDEO_TS/VIDEO_TS.IFO", tj_vmg())
  // 现在 VIDEO_TS 内：j_0..j_254（255）+ VIDEO_TS.IFO（1）= 256
  assert_eq(tj_run(s, ["--disc", root]), 0)
  assert_true(
    s.out[s.out.length() - 1].contains("盘格式：DVD-Video"),
    msg=s.out[s.out.length() - 1],
  )
  // 直传 VIDEO_TS：256 也认
  assert_eq(tj_run(s, ["--disc", root + "/VIDEO_TS"]), 0)
  assert_true(s.out[s.out.length() - 1].contains("盘格式：DVD-Video"))
  // ---- 第 257 件（杂物）→ 两入口都拒，且 out 不增 ----
  let out_before2 = s.out.length()
  tj_write(t, root + "/VIDEO_TS/j_extra", b"\x00")
  assert_eq(tj_run(s, ["--disc", root]), 1)
  let m1 = s.err[s.err.length() - 1]
  assert_eq(tj_limit_of(m1), "256", msg=m1)
  assert_false(m1.contains("上限 64"), msg=m1)
  assert_eq(tj_run(s, ["--disc", root + "/VIDEO_TS"]), 1)
  let m2 = s.err[s.err.length() - 1]
  assert_eq(tj_limit_of(m2), "256", msg=m2)
  assert_eq(s.out.length(), out_before2)
  // ---- 根 64 认 / 65 拒（保留旧样例）；路径名含 256 不干扰 ----
  let t2 = tj_reg()
  let root2 = tj_root(t2, "y256y64y")
  defer tj_clean(t2)
  tj_mkdir(t2, root2 + "/BDMV")
  for i in 0..<63 {
    tj_write(t2, root2 + "/j_\{i}", b"\x00")
  }
  // 根内：BDMV（1）+ 63 = 64 → 认（Unknown）
  assert_eq(tj_run(s, ["--disc", root2]), 0)
  tj_write(t2, root2 + "/j_extra", b"\x00")
  assert_eq(tj_run(s, ["--disc", root2]), 1)
  let m3 = s.err[s.err.length() - 1]
  assert_eq(tj_limit_of(m3), "64", msg=m3)
  assert_false(m3.contains("上限 256"), msg=m3)
  assert_true(root2.contains("256"), msg=root2)
  // 空目录样例保留
  let t3 = tj_reg()
  let root3 = tj_root(t3, "empty64")
  defer tj_clean(t3)
  assert_eq(tj_run(s, ["--disc", root3]), 0)
  assert_true(s.out[s.out.length() - 1].contains("盘格式：Unknown"))
}

///|
/// 内层：登记 + 建件 + 让预期错误传出（不 catch）；defer 清理在内层 fn 里，错误传出时触发。
async fn tj_inner_build_then_fail(t : TJTemp, root : String) -> Unit {
  defer tj_clean(t)
  tj_mkdir(t, root + "/BDMV")
  tj_write(t, root + "/BDMV/index.bdmv", tj_indx())
  // 预期错误：mkdir 撞名 → raise @os_error（传出，不在此 catch）
  @fs.mkdir(root + "/BDMV", recursive=false, allow_existing=false)
}

///|
async test "③·内层登记 + defer + 让错误传出：外层只在捕获指定错误 @os_error.OsError(AlreadyExists, ..) 后，用 @fs.exists 核自有路径确实消失；非指定错误原样 raise 不当通过" {
  let t = tj_reg()
  let root = tj_root(t, "errdefer64")
  let paths = [root + "/BDMV/index.bdmv", root + "/BDMV", root]
  // 外层捕获：只认 AlreadyExists（按错误种类，不依赖英文文案）；其它错误原样 raise（不当成通过）
  let caught_is_already_exists : Bool = try {
    tj_inner_build_then_fail(t, root)
    false
  } catch {
    @os_error.OsError(AlreadyExists, ..) => true
    other => raise other
  }
  assert_eq(caught_is_already_exists, true)
  // 外层核：@fs.exists 只对 NotFound 返 false，其它错误（含权限）会抛——抛出即测试失败，不会被当成「不存在」
  for p in paths {
    let exists = @fs.exists(p)
    assert_false(exists, msg=p)
  }
  // 登记表此时应由内层 defer 清空（files 1、dirs 2 已删）；再清一次幂等不报错
  tj_clean(t)
}

///|
async test "④·dn2_wbtest:136 更正：入口是目录（一开始就是，非并发替换）→ NotRegular 单行 + 1" {
  let t = tj_reg()
  let root = tj_root(t, "isdir")
  defer tj_clean(t)
  tj_mkdir(t, root + "/BDMV")
  tj_mkdir(t, root + "/BDMV/index.bdmv")
  let s = tj_sinks()
  assert_eq(tj_run(s, ["--disc", root]), 1)
  let msg = s.err[s.err.length() - 1]
  assert_false(msg.contains("\n"))
  assert_true(msg.contains("不是普通文件"), msg~)
}

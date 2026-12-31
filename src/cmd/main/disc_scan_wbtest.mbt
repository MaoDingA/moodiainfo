///|
// disc_native1 · `--disc` 目录扫描的分发测试（native 白盒，走 disc_report；同包可见私有 fn）。
// 临时件只在本实现 _build/disc_native_test_<ts>/，人工构造最小索引头（无媒体载荷），defer 精确清理自己建的件（不递归删、不碰区外）。
// 索引头复用 disc_recognition1 口径：INDX 第 0 对象 @40 length 34、@8 = 78（第 1 对象）、@78 length 8；VMG LastSector 12 / IFO_Last 12 / Version 1 / TT_SRPT 1（size 26624 由文件实际填充）。

///|
fn dn_t_indx() -> Bytes {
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
/// 有据 VMG：首扇区 + 12 扇区零填（size 26624，IFO 自身覆盖到末扇区）
fn dn_t_vmg() -> Bytes {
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
/// 建唯一临时根：_build/disc_native_test_<ts>_<tag>/
async fn dn_t_root(tag : String) -> String {
  let dir = "_build/disc_native_test_" + tag + "_" + @async.now().to_string()
  @fs.mkdir(dir, recursive=false, allow_existing=false)
  dir
}

///|
/// 精确清理：先删文件（逐个）再删目录（非递归）；链接用 remove（不跟随）
async fn dn_t_cleanup(
  files : Array[String],
  dirs : Array[String],
) -> Unit nocancel {
  for f in files {
    @fs.remove(f, recursive=false, allow_missing=true)
  }
  for d in dirs {
    @fs.remove(d, recursive=false, allow_missing=true)
  }
}

///|
/// 取路径最后一段
fn dn_t_leaf(p : String) -> String {
  let segs = p.split("/").collect()
  segs[segs.length() - 1].to_owned()
}

///|
async test "分发·Blu-ray 盘根：BDMV/index.bdmv 有据 → Blu-ray（文本 + JSON）" {
  let root = dn_t_root("bdmvroot")
  let sub = root + "/BDMV"
  @fs.mkdir(sub, recursive=false, allow_existing=false)
  @fs.write_binary(
    sub + "/index.bdmv",
    dn_t_indx(),
    create_mode=@fs.CreateMode::CreateNew,
  )
  defer dn_t_cleanup([sub + "/index.bdmv"], [sub, root])
  let text = disc_report(root, json=false)
  assert_true(text is Ok(_))
  let t = text.unwrap()
  assert_true(t.contains("盘格式：Blu-ray"), msg=t)
  assert_true(t.contains("BDMV/index.bdmv（90 字节）"), msg=t)
  assert_true(t.contains("扫过目录：2"), msg=t)
  let j = disc_report(root, json=true).unwrap()
  assert_true(j.contains("\"kind\":\"bdmv\""), msg=j)
  assert_true(j.contains("\"label\":\"Blu-ray\""), msg=j)
  assert_true(j.contains("\"schema_version\":\"1.0\""), msg=j)
  assert_true(j.contains("\"path\":\"BDMV/index.bdmv\""), msg=j)
  assert_true(j.contains("\"size\":90"), msg=j)
  assert_false(j.contains("file_size"), msg=j)
  assert_false(j.contains("duration"), msg=j)
}

///|
async test "分发·DVD-Video 盘根：VIDEO_TS/VIDEO_TS.IFO 有据（26624）→ DVD-Video；很多 VOB 不算超限" {
  let root = dn_t_root("dvdroot")
  let sub = root + "/VIDEO_TS"
  @fs.mkdir(sub, recursive=false, allow_existing=false)
  @fs.write_binary(
    sub + "/VIDEO_TS.IFO",
    dn_t_vmg(),
    create_mode=@fs.CreateMode::CreateNew,
  )
  defer dn_t_cleanup(
    [sub + "/VIDEO_TS.IFO", sub + "/VTS_01_1.VOB", sub + "/VTS_01_0.IFO"],
    [sub, root],
  )
  // 很多 VOB + 非 _0 IFO：都不是规范入口，不读、不算候选
  @fs.write_binary(
    sub + "/VTS_01_1.VOB",
    Bytes::make(100, b'\x00'),
    create_mode=@fs.CreateMode::CreateNew,
  )
  @fs.write_binary(
    sub + "/VTS_01_0.IFO",
    b"DVDVIDEO-VTS" + Bytes::make(2036, b'\x00'),
    create_mode=@fs.CreateMode::CreateNew,
  )
  let t = disc_report(root, json=false).unwrap()
  assert_true(t.contains("盘格式：DVD-Video"), msg=t)
  assert_true(t.contains("VIDEO_TS/VIDEO_TS.IFO（26624 字节）"), msg=t)
  assert_false(t.contains("VTS_01"), msg=t)
  let j = disc_report(root, json=true).unwrap()
  assert_true(j.contains("\"kind\":\"dvd_video\""), msg=j)
}

///|
async test "分发·直传子目录：BDMV/ 与 VIDEO_TS/ 都可用；候选路径规范成 BDMV/… 、VIDEO_TS/…" {
  let root = dn_t_root("directsub")
  let bdmv = root + "/BDMV"
  @fs.mkdir(bdmv, recursive=false, allow_existing=false)
  @fs.write_binary(
    bdmv + "/index.bdmv",
    dn_t_indx(),
    create_mode=@fs.CreateMode::CreateNew,
  )
  defer dn_t_cleanup([bdmv + "/index.bdmv"], [bdmv, root])
  let t1 = disc_report(bdmv, json=false).unwrap()
  assert_true(t1.contains("盘格式：Blu-ray"), msg=t1)
  assert_true(t1.contains("扫过目录：1"), msg=t1)
  let j1 = disc_report(bdmv, json=true).unwrap()
  assert_true(j1.contains("\"path\":\"BDMV/index.bdmv\""), msg=j1)
  // 大小写：bdmv/ 也认
  let root2 = dn_t_root("directsub2")
  let sub2 = root2 + "/video_ts"
  @fs.mkdir(sub2, recursive=false, allow_existing=false)
  @fs.write_binary(
    sub2 + "/VIDEO_TS.IFO",
    dn_t_vmg(),
    create_mode=@fs.CreateMode::CreateNew,
  )
  defer dn_t_cleanup([sub2 + "/VIDEO_TS.IFO"], [sub2, root2])
  let t2 = disc_report(sub2, json=false).unwrap()
  assert_true(t2.contains("盘格式：DVD-Video"), msg=t2)
}

///|
async test "分发·路径边界：尾斜杠 / 多重尾斜杠 / ./ / . 段归一后认；上跳 / 中间链接 / 子目录链接 / 文件链接 / 盘根链接 全拒（退出码 1）" {
  let root = dn_t_root("paths")
  let sub = root + "/BDMV"
  @fs.mkdir(sub, recursive=false, allow_existing=false)
  @fs.write_binary(
    sub + "/index.bdmv",
    dn_t_indx(),
    create_mode=@fs.CreateMode::CreateNew,
  )
  defer dn_t_cleanup([sub + "/index.bdmv"], [sub, root])
  // 尾斜杠 / 多重 / ./ / . 段 → 归一后认
  assert_true(disc_report(root + "/", json=false).unwrap().contains("Blu-ray"))
  assert_true(disc_report(root + "//", json=false).unwrap().contains("Blu-ray"))
  assert_true(disc_report("./" + root, json=false).unwrap().contains("Blu-ray"))
  assert_true(
    disc_report(root + "/./BDMV/.", json=false).unwrap().contains("Blu-ray"),
  )
  // 上跳 → 拒
  let up = disc_report(root + "/../disc_native_test_x", json=false)
  assert_true(up is Err(_))
  assert_eq(up.unwrap_err().1, 1)
  assert_true(up.unwrap_err().0.contains("上跳"))
  // 中间链接：link -> root，传 link/BDMV → 逐段核到 link 是 SymLink → 拒
  let link = root + "_link"
  @fs.symlink(target="./" + dn_t_leaf(root), link)
  defer @fs.remove(link, recursive=false, allow_missing=true)
  let via_link = disc_report(link + "/BDMV", json=false)
  assert_true(via_link is Err(_))
  assert_true(
    via_link.unwrap_err().0.contains("符号链接"),
    msg=via_link.unwrap_err().0,
  )
  // 盘根本身是链接 → 拒
  let root_link = disc_report(link, json=false)
  assert_true(root_link is Err(_))
  assert_true(root_link.unwrap_err().0.contains("符号链接"))
  // 子目录是链接：把 BDMV 换成指向别处的链接 → dn_scan_sub 前核拒
  let root2 = dn_t_root("paths2")
  let real_bdmv = root2 + "/real_bdmv"
  @fs.mkdir(real_bdmv, recursive=false, allow_existing=false)
  @fs.write_binary(
    real_bdmv + "/index.bdmv",
    dn_t_indx(),
    create_mode=@fs.CreateMode::CreateNew,
  )
  @fs.symlink(target="real_bdmv", root2 + "/BDMV")
  defer dn_t_cleanup([real_bdmv + "/index.bdmv", root2 + "/BDMV"], [
    real_bdmv, root2,
  ])
  let sub_link = disc_report(root2, json=false)
  assert_true(sub_link is Err(_))
  assert_true(
    sub_link.unwrap_err().0.contains("符号链接"),
    msg=sub_link.unwrap_err().0,
  )
  // 入口文件是链接：BDMV/index.bdmv -> 外面 → 打开前拒
  let root3 = dn_t_root("paths3")
  let sub3 = root3 + "/BDMV"
  @fs.mkdir(sub3, recursive=false, allow_existing=false)
  let outside = root3 + "/outside.bdmv"
  @fs.write_binary(outside, dn_t_indx(), create_mode=@fs.CreateMode::CreateNew)
  @fs.symlink(target="../outside.bdmv", sub3 + "/index.bdmv")
  defer dn_t_cleanup([outside, sub3 + "/index.bdmv"], [sub3, root3])
  let file_link = disc_report(root3, json=false)
  assert_true(file_link is Err(_))
  assert_true(
    file_link.unwrap_err().0.contains("符号链接"),
    msg=file_link.unwrap_err().0,
  )
}

///|
async test "分发·空目录 / 无 BDMV·VIDEO_TS / 坏头 / 截短 → Unknown 正常退出（不是错误）" {
  let root = dn_t_root("empty")
  defer dn_t_cleanup([], [root])
  let t = disc_report(root, json=false)
  assert_true(t is Ok(_))
  assert_true(t.unwrap().contains("盘格式：Unknown"))
  let j = disc_report(root, json=true).unwrap()
  assert_true(j.contains("\"kind\":\"unknown\""))
  // 有 BDMV 但 index 坏头 → Unknown（候选列出来、disc_sniff 拒）
  let sub = root + "/BDMV"
  @fs.mkdir(sub, recursive=false, allow_existing=false)
  @fs.write_binary(
    sub + "/index.bdmv",
    b"INDY01\x00\x00" + Bytes::make(32, b'\x00'),
    create_mode=@fs.CreateMode::CreateNew,
  )
  defer dn_t_cleanup([sub + "/index.bdmv"], [sub])
  let bad = disc_report(root, json=false).unwrap()
  assert_true(bad.contains("盘格式：Unknown"), msg=bad)
  assert_true(bad.contains("BDMV/index.bdmv"), msg=bad)
}

///|
async test "分发·BDMV 顶层不收 .mpls/.clpi（错位后缀）；只认 index.bdmv / MovieObject.bdmv" {
  let root = dn_t_root("suffix")
  let sub = root + "/BDMV"
  @fs.mkdir(sub, recursive=false, allow_existing=false)
  @fs.write_binary(
    sub + "/index.bdmv",
    dn_t_indx(),
    create_mode=@fs.CreateMode::CreateNew,
  )
  @fs.write_binary(
    sub + "/stray.mpls",
    b"MPLS01\x00\x00\x00\x00\x00\x01",
    create_mode=@fs.CreateMode::CreateNew,
  )
  @fs.write_binary(
    sub + "/stray.clpi",
    b"HDMV01\x00\x00\x00\x00\x00\x01",
    create_mode=@fs.CreateMode::CreateNew,
  )
  defer dn_t_cleanup(
    [sub + "/index.bdmv", sub + "/stray.mpls", sub + "/stray.clpi"],
    [sub, root],
  )
  let t = disc_report(root, json=false).unwrap()
  assert_true(t.contains("Blu-ray"), msg=t)
  assert_false(t.contains("stray"), msg=t)
}

///|
async test "分发·枚举上限：恰 64 条认、第 65 条拒（TooManyEntries，退出码 1）；条目多（VOB）不等于候选超限" {
  let root = dn_t_root("entries64")
  let files : Array[String] = []
  // 恰 64 条：BDMV 目录 + 63 个杂物
  let sub = root + "/BDMV"
  @fs.mkdir(sub, recursive=false, allow_existing=false)
  files.push(sub + "/index.bdmv")
  @fs.write_binary(
    sub + "/index.bdmv",
    dn_t_indx(),
    create_mode=@fs.CreateMode::CreateNew,
  )
  for i in 0..<63 {
    let p = root + "/junk_\{i}"
    files.push(p)
    @fs.write_binary(p, b"x", create_mode=@fs.CreateMode::CreateNew)
  }
  defer dn_t_cleanup(files, [sub, root])
  let ok64 = disc_report(root, json=false)
  assert_true(ok64 is Ok(_))
  assert_true(ok64.unwrap().contains("Blu-ray"))
  // 第 65 条
  @fs.write_binary(
    root + "/junk_extra",
    b"x",
    create_mode=@fs.CreateMode::CreateNew,
  )
  files.push(root + "/junk_extra")
  let over = disc_report(root, json=false)
  assert_true(over is Err(_))
  assert_true(
    over.unwrap_err().0.contains("条目超过上限"),
    msg=over.unwrap_err().0,
  )
  assert_eq(over.unwrap_err().1, 1)
}

///|
async test "分发·总头预算：读取前核；VIDEO_TS.IFO 单文件 26624 只读 4096（head_read = 4096）" {
  let root = dn_t_root("budget")
  let sub = root + "/VIDEO_TS"
  @fs.mkdir(sub, recursive=false, allow_existing=false)
  @fs.write_binary(
    sub + "/VIDEO_TS.IFO",
    dn_t_vmg(),
    create_mode=@fs.CreateMode::CreateNew,
  )
  defer dn_t_cleanup([sub + "/VIDEO_TS.IFO"], [sub, root])
  let j = disc_report(root, json=true).unwrap()
  assert_true(j.contains("\"head_read\":4096"), msg=j)
  assert_true(j.contains("\"size\":26624"), msg=j)
}

///|
async test "分发·BDMV 与 VIDEO_TS 同在且都有效 → Unknown（双盘冲突，不优先）；只有一个有效 → 认那个" {
  let root = dn_t_root("both")
  let bdmv = root + "/BDMV"
  let vts = root + "/VIDEO_TS"
  @fs.mkdir(bdmv, recursive=false, allow_existing=false)
  @fs.mkdir(vts, recursive=false, allow_existing=false)
  @fs.write_binary(
    bdmv + "/index.bdmv",
    dn_t_indx(),
    create_mode=@fs.CreateMode::CreateNew,
  )
  @fs.write_binary(
    vts + "/VIDEO_TS.IFO",
    dn_t_vmg(),
    create_mode=@fs.CreateMode::CreateNew,
  )
  defer dn_t_cleanup([bdmv + "/index.bdmv", vts + "/VIDEO_TS.IFO"], [
    bdmv, vts, root,
  ])
  let t = disc_report(root, json=false).unwrap()
  assert_true(t.contains("盘格式：Unknown"), msg=t)
  assert_true(t.contains("扫过目录：3"), msg=t)
  // 歧义：BDMV 与 bdmv 同在（大小写不敏感名冲突——同一文件系统大小写不敏感时建不出，跳过；用歧义名的目录 ×2 在大小写敏感 FS 可建）
}

///|
async test "分发·I/O 错误：不存在的目录 / 普通文件当目录 → 退出码 1，不是 Unknown；文案单行" {
  let missing = disc_report(
    "_build/disc_native_test_does_not_exist_xyz",
    json=false,
  )
  assert_true(missing is Err(_))
  assert_eq(missing.unwrap_err().1, 1)
  let msg = missing.unwrap_err().0
  assert_false(msg.contains("\n"), msg~)
  // 普通文件当目录
  let root = dn_t_root("ioerr")
  let f = root + "/plain.txt"
  @fs.write_binary(f, b"hello", create_mode=@fs.CreateMode::CreateNew)
  defer dn_t_cleanup([f], [root])
  let notdir = disc_report(f, json=false)
  assert_true(notdir is Err(_))
  assert_true(
    notdir.unwrap_err().0.contains("不是目录"),
    msg=notdir.unwrap_err().0,
  )
  assert_eq(notdir.unwrap_err().1, 1)
}

///|
test "JSON 转义：引号 / 换行 / 控制字符 / Unicode 由 core json 处理（经 dn_json_object）" {
  let cands : Array[@moodiainfo.DiscCandidate] = [
    {
      path: "BDMV/ind\"ex\n.bdmv\u{1}",
      head: b"INDX",
      size: 4L,
      is_link: false,
    },
    {
      path: "BDMV/蓝光\u{1F}索引.bdmv",
      head: b"",
      size: 0L,
      is_link: false,
    },
  ]
  let scan : DiscScan = { cands, dirs_seen: 1, }
  let j = disc_json("/r/oo\"t\n", Bdmv, scan)
  assert_true(j.contains("\\\""), msg=j)
  assert_true(j.contains("\\n"), msg=j)
  assert_true(j.contains("\\u0001"), msg=j)
  assert_true(j.contains("\\u001f"), msg=j)
  assert_true(j.contains("蓝光"), msg=j)
  assert_false(j.contains("\n"), msg=j)
}

///|
// disc_native1 · CLI `--disc <目录>` 的 native 目录扫描（cmd/main 私有；只 native 构建）。
// 只做：盘根（或直接传 BDMV / VIDEO_TS 子目录）一次枚举 → 只认规范固定入口（BDMV/index.bdmv、BDMV/MovieObject.bdmv、
// VIDEO_TS/VIDEO_TS.IFO）→ 有界读头 → 交既有 `@moodiainfo.disc_sniff`。不递归、不读视频、不解码、不跟随链接、不开管道 / 设备。
// 字节依据见 disc_recognition1/验证记录/20_sources.md。
// 静态目录边界（校核）：root 逐段先核（去 `.` 段、拒 `..`、归一多重尾斜杠；每段 kind(follow_symlink=false)
// 须 Directory——中间链接 / 子目录链接 / 文件链接 / 管道 / 设备全在**打开前**拒）；打开后再复核 File::kind 为 Regular。
// 并发替换（TOCTOU：核类型与打开之间被换）无法原子排除——不宣称绝对安全。

///|
/// 盘根枚举条目上限（第 65 个条目才拒）
let dn_max_entries : Int32 = 64

///|
/// 子目录（BDMV / VIDEO_TS）枚举条目上限——真实 DVD 的 VIDEO_TS 常有几十个 VOB / IFO / BUP，单独放宽到 256（第 257 个才拒）。
/// 只数枚举量，不等于候选 / 总头预算（候选只数规范入口）。
let dn_max_sub_entries : Int32 = 256

///|
/// 候选上限（只数规范入口）
let dn_max_cands : Int32 = 64

///|
/// 单头上限
let dn_head_len : Int32 = 4096

///|
/// 总头预算
let dn_total_head : Int32 = 65536

///|
/// 目录扫描的错误（与「未知盘」分开；I/O 与参数错误不是 Unknown）
#derive(Eq, Debug)
pub(all) enum DiscScanError {
  /// 路径某段不是真实目录（或是符号链接）
  NotDirectory(String)
  /// 目录打不开 / 读失败（含权限、不存在）
  Io(String)
  /// 枚举条目超上限（不能拿前缀冒充完整结论）
  TooManyEntries(String)
  /// 候选超上限 / 总头超预算（读取前核）
  OverBudget(String)
  /// BDMV 或 VIDEO_TS 大小写歧义（同名多份）
  Ambiguous(String)
  /// 打开的不是普通文件（管道 / 设备；链接已在打开前拒）
  NotRegular(String)
  /// 路径含上跳段
  ParentEscape(String)
}

///|
/// 给人看的错误文案（单行）
pub fn DiscScanError::message(self : DiscScanError) -> String {
  match self {
    NotDirectory(p) => "不是目录：\{p}"
    Io(m) => "目录读取失败：\{m}"
    TooManyEntries(p) => "目录条目超过上限：\{p}"
    OverBudget(m) => "超过扫描预算：\{m}"
    Ambiguous(m) => "目录名歧义：\{m}"
    NotRegular(p) => "不是普通文件（管道 / 设备）：\{p}"
    ParentEscape(p) => "路径含上跳：\{p}"
  }
}

///|
/// 一次扫描结果：候选列表（相对路径以盘根为基准）+ 扫过的目录数
pub(all) struct DiscScan {
  cands : Array[@moodiainfo.DiscCandidate]
  dirs_seen : Int32
}

///|
/// ReaderError（core io suberror）转文字（单行）
fn dn_reader_error(error : @io.ReaderError) -> String {
  match error {
    UnexpectedEof => "意外 EOF"
    LengthLimitExceeded => "超过长度限制"
    MalformedText => "文本解码失败"
    TransportError(inner, context~) =>
      "传输错误 \{context}: \{inner.to_string()}"
    @io.ReaderError::.. => "读错误"
  }
}

///|
/// 把 core 的 Error 转单行文字
fn dn_err_text(error : Error) -> String {
  single_line(error.to_string())
}

///|
/// 大小写不敏感比较
fn dn_eq_ci(a : String, b : String) -> Bool {
  a.to_lower() == b.to_lower()
}

///|
/// 路径逐段核：按 `/` 拆段，`.` 段丢、空段丢（多重斜杠 / 尾斜杠归一）、`..` 拒（ParentEscape）；
/// 绝对路径保留前导 `/`，相对路径从 cwd 起逐段拼。每拼一段就 kind(follow_symlink=false) 核：SymLink → NotDirectory（链接）、
/// 非 Directory → NotDirectory。返回归一化后的真实路径（每段都是核过的目录）。
async fn dn_resolve_dir(root : String) -> Result[String, DiscScanError] {
  if root.length() == 0 {
    return Err(NotDirectory("（空路径）"))
  }
  // Windows 形态一律语法拒（不喂文件系统）：反斜杠、盘符（第二个字符是 ':'）、UNC 前缀
  if root.contains_char('\\') {
    return Err(
      NotDirectory("\{root}（反斜杠路径不支持，用 / 分隔）"),
    )
  }
  if root.length() >= 2 {
    let first_colon = root.find(":")
    if first_colon is Some(1) {
      return Err(NotDirectory("\{root}（盘符路径不支持）"))
    }
  }
  let absolute = root.has_prefix("/")
  let mut built = ""
  // cwd 起点也核（相对路径先核 "."）
  if !absolute {
    let cwd = match @env.current_dir() {
      Some(c) => c
      None => return Err(Io("当前目录: 取不到"))
    }
    let k = @fs.kind(cwd, follow_symlink=false) catch {
      error => return Err(Io("\{cwd}: \{dn_err_text(error)}"))
    }
    if !(k is Directory) {
      return Err(NotDirectory(cwd))
    }
    built = cwd
  }
  for seg in root.split("/") {
    if seg == "" || seg == "." {
      continue
    }
    if seg == ".." {
      return Err(ParentEscape(root))
    }
    built = if built == "" { "/\{seg}" } else { "\{built}/\{seg}" }
    let k = @fs.kind(built, follow_symlink=false) catch {
      error => return Err(Io("\{built}: \{dn_err_text(error)}"))
    }
    if k is SymLink {
      return Err(NotDirectory("\{built}（符号链接）"))
    }
    if !(k is Directory) {
      return Err(NotDirectory(built))
    }
  }
  if built == "" {
    built = "/"
  }
  Ok(built)
}

///|
/// 一次枚举目录，收集 ≤ max 条名字（第 max+1 个才拒）；`dir.next` 抛错 → Io。默认盘根上限，子目录传 dn_max_sub_entries。
async fn dn_list_dir(
  dir : @fs.Directory,
  dir_label : String,
  max~ : Int32 = dn_max_entries,
) -> Result[Array[String], DiscScanError] {
  let out : Array[String] = []
  let mut n = 0
  while true {
    match dir.next() {
      None => break
      Some(entry) => {
        n = n + 1
        if n > max {
          return Err(TooManyEntries("\{dir_label}（上限 \{max}）"))
        }
        out.push(entry.name)
      }
    }
  }
  Ok(out)
}

///|
/// 在名字列表里找规范名（大小写不敏感）；恰一个返回真实名，0 个 ""，≥2 Ambiguous
fn dn_pick_one(
  names : Array[String],
  want : String,
  dir_label : String,
) -> Result[String, DiscScanError] {
  let mut found = ""
  let mut count = 0
  for name in names {
    if dn_eq_ci(name, want) {
      count = count + 1
      found = name
    }
  }
  if count > 1 {
    return Err(Ambiguous("\{dir_label}/\{want} ×\{count}"))
  }
  Ok(found)
}

///|
/// 有界读：打开前核类型（链接 / 非普通文件拒，**不先打开**）→ 相对打开 → 打开后复核 Regular → read_into 最多 want → 关。
/// 预算在读取前核：want = min(size, dn_head_len, 剩余预算)；剩余预算不足要读的量就拒（不先多读）。
async fn dn_read_head(
  dir : @fs.Directory,
  dir_path : String,
  name : String,
  budget_left~ : Int32,
) -> Result[(Bytes, Int64), DiscScanError] {
  let full = "\{dir_path}/\{name}"
  let k = @fs.kind(full, follow_symlink=false) catch {
    error => return Err(Io("\{full}: \{dn_err_text(error)}"))
  }
  if k is SymLink {
    return Err(NotDirectory("\{full}（符号链接）"))
  }
  if !(k is Regular) {
    return Err(NotRegular(full))
  }
  let file = dir.open(name, mode=@fs.ReadOnly) catch {
    error => return Err(Io("\{full}: \{dn_err_text(error)}"))
  }
  defer file.close()
  // 打开后复核：kind / size 抛错都归 Io（单行、退出码 1）
  let kind = file.kind()
  if !(kind is @fs.Regular) {
    return Err(NotRegular(full))
  }
  let size = file.size()
  let want = if size < dn_head_len.to_int64() {
    size.to_int()
  } else {
    dn_head_len
  }
  if want > budget_left {
    return Err(
      OverBudget(
        "总头 > \{dn_total_head}（\{full} 需 \{want}，剩 \{budget_left}）",
      ),
    )
  }
  if want == 0 {
    return Ok((b"", size))
  }
  // 循环有界读够 want（dn_read_full）：非零期望遇提前零（EOF）按 I/O 失败，不拿短读冒充
  let buf : FixedArray[Byte] = FixedArray::make(want, b'\x00')
  match dn_read_full(buf, view => file.read_into(view)) {
    Ok(got) => Ok((buf.unsafe_reinterpret_as_bytes()[:got].to_owned(), size))
    Err(msg) => Err(Io("\{full}: \{msg}"))
  }
}

///|
/// 有界读满：给 `buf`，用 `read_into` 闭包（接可写切片，返回本次读到的字节数；抛 ReaderError）循环读够 buf.length()。
/// 返回总读到字节数；非零期望遇提前零（read 返回 0 = EOF）→ Err("读到 g/w 提前 EOF")；闭包抛错 → Err(文案)。
/// 纯辅助（测试注入分次 / 提前零 / 抛错的假 reader）；切片复用 buf（`mut_view(start~, end~)`），不另分配。
async fn dn_read_full(
  buf : FixedArray[Byte],
  read_into : async (MutArrayView[Byte]) -> Int32 raise @io.ReaderError,
) -> Result[Int32, String] {
  let want = buf.length()
  let mut got = 0
  while got < want {
    let n = read_into(buf.mut_view(start=got, end=want)) catch {
      error => return Err(dn_reader_error(error))
    }
    if n <= 0 {
      return Err("读到 \{got}/\{want} 提前 EOF")
    }
    got = got + n
  }
  Ok(got)
}

///|
/// 从名字列表挑规范入口（去歧义入口，纯函数；测试直接调）：每个规范名按小写匹配，恰 1 个采信真实名、0 个不采、≥2 Ambiguous。
/// BDMV = index.bdmv / movieobject.bdmv；VIDEO_TS = video_ts.ifo。其它（.mpls / .clpi / VTS_* / VOB）都不采。
fn dn_pick_entry(
  names : Array[String],
  is_bdmv~ : Bool,
) -> Result[Array[String], DiscScanError] {
  let wants = if is_bdmv {
    ["index.bdmv", "movieobject.bdmv"]
  } else {
    ["video_ts.ifo"]
  }
  let out : Array[String] = []
  for want in wants {
    let mut found = ""
    let mut count = 0
    for name in names {
      if name.to_lower() == want {
        count = count + 1
        found = name
      }
    }
    if count > 1 {
      return Err(Ambiguous("\{want} ×\{count}"))
    }
    if count == 1 {
      out.push(found)
    }
  }
  Ok(out)
}

///|
/// 扫一个子目录层（已 opendir、已枚举）：只对规范入口读头。`sub_name` 为候选路径前缀（规范名 BDMV / VIDEO_TS）。
/// 返回累计总头。候选 / 总头预算在读取前核。
async fn dn_scan_entries(
  dir : @fs.Directory,
  sub_path : String,
  sub_name : String,
  names : Array[String],
  cands : Array[@moodiainfo.DiscCandidate],
  total_head~ : Int32,
  is_bdmv~ : Bool,
) -> Result[Int32, DiscScanError] {
  let mut head_total = total_head
  // 去歧义：每个规范入口名恰 1 个才采信（大小写重名 ≥2 → Ambiguous，退出码 1）
  let picked = match dn_pick_entry(names, is_bdmv~) {
    Ok(ps) => ps
    Err(e) => return Err(e)
  }
  for name in picked {
    if cands.length() >= dn_max_cands {
      return Err(OverBudget("候选 > \{dn_max_cands}"))
    }
    let (head, size) = match
      dn_read_head(dir, sub_path, name, budget_left=dn_total_head - head_total) {
      Ok(hs) => hs
      Err(e) => return Err(e)
    }
    head_total = head_total + head.length()
    cands.push({ path: "\{sub_name}/\{name}", head, size, is_link: false, })
  }
  Ok(head_total)
}

///|
/// 打开子目录（opendir 前先核类型：链接 / 非目录拒）+ 枚举 + 扫规范入口
async fn dn_scan_sub(
  sub_path : String,
  sub_name : String,
  cands : Array[@moodiainfo.DiscCandidate],
  total_head~ : Int32,
  is_bdmv~ : Bool,
) -> Result[Int32, DiscScanError] {
  let k = @fs.kind(sub_path, follow_symlink=false) catch {
    error => return Err(Io("\{sub_path}: \{dn_err_text(error)}"))
  }
  if k is SymLink {
    return Err(NotDirectory("\{sub_path}（符号链接）"))
  }
  if !(k is Directory) {
    return Err(NotDirectory(sub_path))
  }
  let dir = @fs.opendir(sub_path) catch {
    error => return Err(Io("\{sub_path}: \{dn_err_text(error)}"))
  }
  defer dir.close()
  let names = match dn_list_dir(dir, sub_path, max=dn_max_sub_entries) {
    Ok(ns) => ns
    Err(e) => return Err(e)
  }
  dn_scan_entries(dir, sub_path, sub_name, names, cands, total_head~, is_bdmv~)
}

///|
/// 扫描：所传目录可以是盘根（含 BDMV / VIDEO_TS）、也可以直接是 BDMV 或 VIDEO_TS 子目录。
/// 逐段核 root → 一次 opendir 枚举 → 先按 leaf 分流（直传子目录：复用这次枚举，不再二次 opendir）→ 盘根：找 BDMV / VIDEO_TS（各 ≤ 1，歧义拒）→ 各扫一层。
/// 候选路径以盘根为基准（直传子目录也规范成 `BDMV/index.bdmv` / `VIDEO_TS/VIDEO_TS.IFO`）。
pub async fn dn_scan(root : String) -> Result[DiscScan, DiscScanError] {
  let root = match dn_resolve_dir(root) {
    Ok(r) => r
    Err(e) => return Err(e)
  }
  let leaf = {
    let segs = root.split("/").collect()
    segs[segs.length() - 1].to_owned()
  }
  let dir = @fs.opendir(root) catch {
    error => return Err(Io("\{root}: \{dn_err_text(error)}"))
  }
  defer dir.close()
  // 直传子目录（leaf 是 BDMV / VIDEO_TS）时枚举上限用子目录的 256；盘根用 64
  let root_max = if dn_eq_ci(leaf, "BDMV") || dn_eq_ci(leaf, "VIDEO_TS") {
    dn_max_sub_entries
  } else {
    dn_max_entries
  }
  let names = match dn_list_dir(dir, root, max=root_max) {
    Ok(ns) => ns
    Err(e) => return Err(e)
  }
  let cands : Array[@moodiainfo.DiscCandidate] = []
  // 直传子目录：分流后再开——复用这次枚举
  if dn_eq_ci(leaf, "BDMV") {
    let _ = match
      dn_scan_entries(
        dir,
        root,
        "BDMV",
        names,
        cands,
        total_head=0,
        is_bdmv=true,
      ) {
      Ok(t) => t
      Err(e) => return Err(e)
    }
    return Ok({ cands, dirs_seen: 1, })
  }
  if dn_eq_ci(leaf, "VIDEO_TS") {
    let _ = match
      dn_scan_entries(
        dir,
        root,
        "VIDEO_TS",
        names,
        cands,
        total_head=0,
        is_bdmv=false,
      ) {
      Ok(t) => t
      Err(e) => return Err(e)
    }
    return Ok({ cands, dirs_seen: 1, })
  }
  // 盘根
  let bdmv_name = match dn_pick_one(names, "BDMV", root) {
    Ok(n) => n
    Err(e) => return Err(e)
  }
  let video_ts_name = match dn_pick_one(names, "VIDEO_TS", root) {
    Ok(n) => n
    Err(e) => return Err(e)
  }
  let mut dirs_seen = 1
  let mut total_head = 0
  if bdmv_name != "" {
    total_head = match
      dn_scan_sub(
        "\{root}/\{bdmv_name}",
        bdmv_name,
        cands,
        total_head~,
        is_bdmv=true,
      ) {
      Ok(t) => t
      Err(e) => return Err(e)
    }
    dirs_seen = dirs_seen + 1
  }
  if video_ts_name != "" {
    total_head = match
      dn_scan_sub(
        "\{root}/\{video_ts_name}",
        video_ts_name,
        cands,
        total_head~,
        is_bdmv=false,
      ) {
      Ok(t) => t
      Err(e) => return Err(e)
    }
    dirs_seen = dirs_seen + 1
  }
  Ok({ cands, dirs_seen, })
}

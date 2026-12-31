///|
// MPEG-2 PS 读取边界补测（ps1_verify）白盒：直接调 ps_ensure / ps_walk，预置 layout 状态隔离各条上限，
// 受控预算（0 / 1 / 差 1 / 恰足）区分「Reader 实际请求」与 layout.reads（预算 0 时 probe_read_window 直接回空、Reader 不会被调用），
// 系统头总长 4096 前后 / 超窗完整 / 超窗且声明超文件 / 末尾截断 / 体内伪同步。预置状态都是白盒人为设定，不代表公开路径可达。
// Reader 与黑盒同款按需合成（本文件独立一份，白盒与黑盒不共享私有件）。

///|
fn wl_hex(hex : String) -> Bytes {
  let out : Array[Byte] = []
  let mut i = 0
  while i + 1 < hex.length() {
    let hi = hex[i].to_int()
    let lo = hex[i + 1].to_int()
    let hv = if hi >= 'a'.to_int() {
      hi - 'a'.to_int() + 10
    } else if hi >= 'A'.to_int() {
      hi - 'A'.to_int() + 10
    } else {
      hi - '0'.to_int()
    }
    let lv = if lo >= 'a'.to_int() {
      lo - 'a'.to_int() + 10
    } else if lo >= 'A'.to_int() {
      lo - 'A'.to_int() + 10
    } else {
      lo - '0'.to_int()
    }
    out.push((hv * 16 + lv).to_byte())
    i = i + 2
  }
  Bytes::from_array(out)
}

///|
fn wl_pack() -> Bytes {
  wl_hex("000001BA440004000401000103F8")
}

///|
fn wl_sys() -> Bytes {
  wl_hex("000001BB000C80008104217FC0C020E0E028")
}

///|
fn wl_psm() -> Bytes {
  wl_hex("000001BC0012A0FF0000000802E0000003C00000588CC3BF")
}

///|
fn wl_pes_e0() -> Bytes {
  wl_hex("000001E0000C8080052100010001000001B3")
}

///|
fn wl_pes_c0() -> Bytes {
  wl_hex("000001C00009800000FFFFFFFFFFFF")
}

///|
fn wl_b9() -> Bytes {
  wl_hex("000001B9")
}

///|
fn wl_padding(len : Int32) -> Bytes {
  Bytes::from_array([
    0x00,
    0x00,
    0x01,
    0xBE,
    ((len >> 8) & 0xFF).to_byte(),
    (len & 0xFF).to_byte(),
  ]) +
  Bytes::make(len, 0xFF)
}

///|
/// 基本文件：pack + 系统头 + PSM + E0 + C00 + B9 = 93 字节
fn wl_basic() -> Bytes {
  wl_pack() + wl_sys() + wl_psm() + wl_pes_e0() + wl_pes_c0() + wl_b9()
}

///|
/// B9 推到 136 的文件（预算差 1 用）：… + 填充包 47 字节 + B9 = 140
fn wl_basic_pad() -> Bytes {
  wl_pack() +
  wl_sys() +
  wl_psm() +
  wl_pes_e0() +
  wl_pes_c0() +
  wl_padding(41) +
  wl_b9()
}

///|
/// 大系统头：header_length = hl，条目交替音频 / 视频 3 字节条目，末尾补 0x00 到恰好 hl − 6 字节
fn wl_sys_big(hl : Int32, body : Bytes) -> Bytes {
  let head = wl_hex("000001BB") +
    Bytes::from_array([((hl >> 8) & 0xFF).to_byte(), (hl & 0xFF).to_byte()]) +
    wl_hex("80008104217F")
  head + body
}

///|
/// 条目体：n 条交替「音频 0xC0 / 视频 0xE0」3 字节条目，再补 pad 个 0x00
fn wl_sys_entries(n : Int32, pad~ : Int32 = 0) -> Bytes {
  let out : Array[Byte] = []
  for i in 0..<n {
    let e = if i % 2 == 0 { [0xC0, 0xC0, 0x20] } else { [0xE0, 0xE0, 0x28] }
    for b in e {
      out.push(b.to_byte())
    }
  }
  for _ in 0..<pad {
    out.push(0x00)
  }
  Bytes::from_array(out)
}

///|
struct WlReader {
  data : Bytes
  mut calls : Int32
  mut req : Int64
  mut got : Int64
  mut max_end : Int64
  ats : Array[Int64]
}

///|
fn wl_mem(data : Bytes) -> WlReader {
  { data, calls: 0, req: 0L, got: 0L, max_end: 0L, ats: [], }
}

///|
impl Reader for WlReader with fn length(self : WlReader) -> Int64 raise ReaderError {
  self.data.length().to_int64()
}

///|
impl Reader for WlReader with fn read(
  self : WlReader,
  at~ : Int64,
  len~ : Int32,
) -> Bytes raise ReaderError {
  self.calls = self.calls + 1
  self.req = self.req + len.to_int64()
  self.ats.push(at)
  let n = readable_count(length=self.data.length().to_int64(), at~, len~)
  self.got = self.got + n.to_int64()
  if at + n.to_int64() > self.max_end {
    self.max_end = at + n.to_int64()
  }
  self.data[at.to_int():(at + n.to_int64()).to_int()].to_owned()
}

///|
fn wl_budget(n : Int64) -> ProbeBudget {
  { left: n, }
}

///|
async test "wl ps_ensure：窗内命中不发请求；跨窗从 pos 新读一窗（窗按 pos 对齐、含已读过的 4 字节）、切片逐字节 = 原字节（不拼接）；pos + need 超文件 → truncated 且不请求" {
  let file = wl_basic()
  let rd = wl_mem(file)
  let layout = ps_layout_default()
  let win : PsWin = { data: file[0:50].to_owned(), at: 0L, }
  let budget = wl_budget(1000000L)
  let a = ps_ensure(rd, 93L, 20L, 10, win, layout, budget)
  assert_eq(rd.calls, 0)
  assert_true(ps_bytes_same(a, file[20:30]))
  // 46 + 8 = 54 > 50 → 从 46 新读：want = min(4096, 93 − 46) = 47，再切 8
  let b = ps_ensure(rd, 93L, 46L, 8, win, layout, budget)
  assert_eq(rd.calls, 1)
  assert_eq((rd.ats[0], rd.req, rd.got, rd.max_end), (46L, 47L, 47L, 93L))
  assert_true(ps_bytes_same(b, file[46:54]))
  let c = ps_ensure(rd, 93L, 91L, 4, win, layout, budget)
  assert_eq(c.length(), 0)
  assert_eq(rd.calls, 1)
  assert_true(layout.truncated)
  assert_false(layout.capped)
}

///|
async test "wl 受控预算（head 空、ps_walk）：0 → Reader 不被调用但 layout.reads = 1、budget_out；1 → 调用 1 次实回 1；差 1（139）→ 第二次读窗被预算拦、B9 不读；恰足（140）→ 一次读完整文件、两轨、无标志" {
  let file = wl_basic_pad()
  assert_eq(file.length(), 140)
  let rd0 = wl_mem(file)
  let l0 = ps_layout_default()
  ps_walk(rd0, 140L, b"", l0, wl_budget(0L))
  assert_eq((rd0.calls, l0.reads), (0, 1))
  assert_true(l0.budget_out)
  assert_false(l0.truncated)
  assert_eq(l0.streams.length(), 0)
  let rd1 = wl_mem(file)
  let l1 = ps_layout_default()
  ps_walk(rd1, 140L, b"", l1, wl_budget(1L))
  assert_eq((rd1.calls, rd1.req, rd1.got, l1.reads), (1, 1L, 1L, 1))
  assert_true(l1.budget_out)
  let rd139 = wl_mem(file)
  let l139 = ps_layout_default()
  ps_walk(rd139, 140L, b"", l139, wl_budget(139L))
  // 第一次读 139（窗 [0,139)），B9 在 136 要 4 字节 → 第二次读窗被预算回空（Reader 不被调用）
  assert_eq((rd139.calls, rd139.got, l139.reads), (1, 139L, 2))
  assert_true(l139.budget_out)
  assert_false(l139.capped)
  assert_eq(l139.streams.length(), 2)
  let rd140 = wl_mem(file)
  let l140 = ps_layout_default()
  ps_walk(rd140, 140L, b"", l140, wl_budget(140L))
  assert_eq((rd140.calls, rd140.got, l140.reads), (1, 140L, 1))
  assert_false(l140.budget_out || l140.truncated || l140.capped)
  assert_eq(l140.streams.length(), 2)
}

///|
async test "wl 上限预置隔离（预置状态，非公开路径）：读次 4095→恰满 4096 完成 / 4096→capped 零请求；字节 max−140→恰满接 B9 / max−139→差 1 被拦 / max→零请求；PES 65534→65535 完成 / 65535→恰满判 capped；pack 16383→恰满判 capped / 16382→完成" {
  let file = wl_basic()
  let size = 93L
  let rdA = wl_mem(file)
  let lA = ps_layout_default()
  lA.reads = ps_max_reads - 1
  ps_walk(rdA, size, b"", lA, wl_budget(1000000L))
  assert_eq((rdA.calls, lA.reads, lA.capped), (1, ps_max_reads, false))
  assert_eq(lA.streams.length(), 2)
  let rdB = wl_mem(file)
  let lB = ps_layout_default()
  lB.reads = ps_max_reads
  ps_walk(rdB, size, b"", lB, wl_budget(1000000L))
  assert_eq((rdB.calls, lB.capped), (0, true))
  let file2 = wl_basic_pad()
  let rdC = wl_mem(file2)
  let lC = ps_layout_default()
  lC.bytes = ps_max_bytes - 140L
  ps_walk(rdC, 140L, b"", lC, wl_budget(1000000L))
  assert_eq((rdC.calls, lC.bytes, lC.capped), (1, ps_max_bytes, false))
  assert_eq(lC.streams.length(), 2)
  let rdD = wl_mem(file2)
  let lD = ps_layout_default()
  lD.bytes = ps_max_bytes - 139L
  ps_walk(rdD, 140L, b"", lD, wl_budget(1000000L))
  assert_eq((rdD.calls, rdD.got, lD.capped), (1, 139L, true))
  assert_true(rdD.max_end < 140L)
  let rdE = wl_mem(file2)
  let lE = ps_layout_default()
  lE.bytes = ps_max_bytes
  ps_walk(rdE, 140L, b"", lE, wl_budget(1000000L))
  assert_eq((rdE.calls, lE.capped), (0, true))
  // pack + 1 字节填充包 + B9
  let file3 = wl_pack() + wl_padding(1) + wl_b9()
  let rdF = wl_mem(file3)
  let lF = ps_layout_default()
  lF.packets = ps_max_packets - 2L
  ps_walk(rdF, file3.length().to_int64(), b"", lF, wl_budget(1000000L))
  assert_eq((lF.packets, lF.capped), (ps_max_packets - 1L, false))
  let rdG = wl_mem(file3)
  let lG = ps_layout_default()
  lG.packets = ps_max_packets - 1L
  ps_walk(rdG, file3.length().to_int64(), b"", lG, wl_budget(1000000L))
  // 恰满 65536 后 B9 前的内层判 → capped、B9 不读
  assert_eq(
    (lG.packets, lG.capped, lG.truncated),
    (ps_max_packets, true, false),
  )
  let rdH = wl_mem(file3)
  let lH = ps_layout_default()
  lH.packs = ps_max_packs - 1L
  ps_walk(rdH, file3.length().to_int64(), b"", lH, wl_budget(1000000L))
  // 恰满 16384 后循环顶判 → capped、B9 不读
  assert_eq((lH.packs, lH.capped), (ps_max_packs, true))
  let rdI = wl_mem(file3)
  let lI = ps_layout_default()
  lI.packs = ps_max_packs - 2L
  ps_walk(rdI, file3.length().to_int64(), b"", lI, wl_budget(1000000L))
  assert_eq((lI.packs, lI.capped), (ps_max_packs - 1L, false))
}

///|
async test "wl 系统头 4096 前后（ps_walk）：总长 4095（hl 4089、1361 条）完整读出 sys_count 1；总长 4096（hl 4090 多 1 字节）读出但条目填不满 → bad_sys；总长 4098（hl 4092）> ps_sys_cap → 只按声明跳过、capped、PSM 照解析；两轨都在" {
  let file_a = wl_pack() +
    wl_sys_big(4089, wl_sys_entries(1361)) +
    wl_psm() +
    wl_pes_e0() +
    wl_pes_c0() +
    wl_b9()
  let rdA = wl_mem(file_a)
  let lA = ps_layout_default()
  ps_walk(rdA, file_a.length().to_int64(), b"", lA, wl_budget(1000000L))
  assert_eq((lA.sys_count, lA.bad_sys, lA.capped), (1L, 0L, false))
  assert_eq(lA.sys.rate_bound, 64)
  assert_eq(lA.streams.length(), 2)
  let file_b = wl_pack() +
    wl_sys_big(4090, wl_sys_entries(1361, pad=1)) +
    wl_psm() +
    wl_pes_e0() +
    wl_pes_c0() +
    wl_b9()
  let rdB = wl_mem(file_b)
  let lB = ps_layout_default()
  ps_walk(rdB, file_b.length().to_int64(), b"", lB, wl_budget(1000000L))
  assert_eq(
    (lB.sys_count, lB.bad_sys, lB.capped, lB.truncated),
    (0L, 1L, false, false),
  )
  assert_eq(lB.streams.length(), 2)
  let file_c = wl_pack() +
    wl_sys_big(4092, wl_sys_entries(1361, pad=3)) +
    wl_psm() +
    wl_pes_e0() +
    wl_pes_c0() +
    wl_b9()
  let rdC = wl_mem(file_c)
  let lC = ps_layout_default()
  ps_walk(rdC, file_c.length().to_int64(), b"", lC, wl_budget(1000000L))
  assert_eq((lC.sys_count, lC.capped, lC.truncated), (0L, true, false))
  assert_eq(lC.streams.length(), 2)
  // 体没被按结构读：只请求了 6 字节头所在的窗（窗读连带读到体字节 = 物理请求，不是「载荷零读取」）
  assert_eq(rdC.calls, 2)
}

///|
async test "【产品缺陷·正式红例·不改产品】wl 系统头超窗且声明超文件：hl 60000（0xEA60）→ 按声明跳过后 pos 越文件 → 应记 truncated，但 ps_ensure 的 pos > size 守卫直接回空不记标志（实际 ps_scan 只有 capped）；无越界请求、零轨" {
  let file_d = wl_pack() + wl_hex("000001BBEA6080008104217F") + wl_psm()
  let rdD = wl_mem(file_d)
  let lD = ps_layout_default()
  ps_walk(rdD, file_d.length().to_int64(), b"", lD, wl_budget(1000000L))
  assert_eq((lD.sys_count, lD.capped, lD.truncated), (0L, true, true))
  assert_eq(lD.streams.length(), 0)
  assert_true(rdD.max_end <= file_d.length().to_int64())
  assert_eq(rdD.calls, 1)
}

///|
async test "wl 系统头末尾截断 / 体内伪同步 / 0xB9 条目：hl 100 只给 20 字节体 → truncated 不 capped、无越界请求；hl 4092 体内 00 00 01 B9 → 只按声明跳过、真 B9 正常收尾、两轨在；0xB9（全部视频流）条目合法 sys_count 1" {
  let file_e = wl_pack() +
    wl_hex("000001BB006480008104217F") +
    Bytes::make(20, 0)
  let rdE = wl_mem(file_e)
  let lE = ps_layout_default()
  ps_walk(rdE, file_e.length().to_int64(), b"", lE, wl_budget(1000000L))
  assert_eq(
    (lE.sys_count, lE.bad_sys, lE.capped, lE.truncated),
    (0L, 0L, false, true),
  )
  assert_true(rdE.max_end <= file_e.length().to_int64())
  // 体内伪同步：4092 长度的体里第 100 字节起是 00 00 01 B9
  let body = Bytes::make(100, 0) +
    wl_b9() +
    wl_sys_entries(1000, pad=4092 - 6 - 104 - 3000)
  let file_f = wl_pack() +
    wl_sys_big(4092, body) +
    wl_psm() +
    wl_pes_e0() +
    wl_pes_c0() +
    wl_b9()
  let rdF = wl_mem(file_f)
  let lF = ps_layout_default()
  ps_walk(rdF, file_f.length().to_int64(), b"", lF, wl_budget(1000000L))
  assert_eq((lF.sys_count, lF.capped, lF.truncated), (0L, true, false))
  assert_eq(lF.streams.length(), 2)
  // 0xB9 条目（全部视频流）合法：hl 15
  let file_g = wl_pack() +
    wl_sys_big(15, wl_hex("B9C020C0C020E0E028")) +
    wl_psm() +
    wl_pes_e0() +
    wl_pes_c0() +
    wl_b9()
  let rdG = wl_mem(file_g)
  let lG = ps_layout_default()
  ps_walk(rdG, file_g.length().to_int64(), b"", lG, wl_budget(1000000L))
  assert_eq((lG.sys_count, lG.bad_sys), (1L, 0L))
}

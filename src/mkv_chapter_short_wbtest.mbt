// mkv_chapter_short1 白盒（只补测、产品不动）：①复现 U（mkv_chapter_uuid1）wbtest:151–165 的 mkf 同构夹具，
// 用「文件尾 − 引用编码长度」独立算引用起点 = 1115，核 U 的 uid_at = 1116（多 1）；②读窗 16 MiB 恰切在引用起点 /
// 引用首字节 / 引用之后 / 嵌套子章跨界 + 完整对照，核请求量 = cap、不放宽读界。
// 口径同黑盒：章节声明体未收齐且可能还有外段引用 → 不算本段（含子章）；此前完整同级章保留。红例不改成现行为。

///|
fn cs_atom(start : Int64, title : String, tail~ : Bytes = b"") -> Bytes {
  mkf_el(0xB6, mkf_el(0x91, mkf_uint(start)) + mkf_display(title) + tail)
}

///|
fn cs_titles(r : Report) -> Array[String] {
  let out : Array[String] = []
  for c in r.chapters {
    guard c.title is Some(t) else { continue }
    out.push(t)
  }
  out
}

///|
test "short 事实（mkf 同构夹具）：U wbtest:151–165 的 file2 长 1134；引用起点 = 1134 − 19 = 1115；该处 6E 67 90；U 的 uid_at 式 = 1116（多 1，B 头 2 字节按 3 算）" {
  let vd = mkf_el(0xEC, Bytes::make(1024, b'\x00'))
  let info = mkf_info(scale=Some(1000000L), duration=None)
  let ext = mkf_el(0x6E67, Bytes::make(16, b'\x22'))
  let a = cs_atom(0L, "A")
  let b = cs_atom(1000000L, "B", tail=ext)
  let file2 = mkf_file(vd + info + mkf_el(0x1043A770, mkf_el(0x45B9, a + b)))
  assert_eq(file2.length(), 1134)
  let ext_start = file2.length().to_int64() - ext.length().to_int64()
  assert_eq(ext_start, 1115L)
  assert_eq(
    (
      file2[ext_start.to_int()].to_int(),
      file2[ext_start.to_int() + 1].to_int(),
      file2[ext_start.to_int() + 2].to_int(),
    ),
    (0x6E, 0x67, 0x90),
  )
  assert_eq(file2[file2.length() - 16:].to_owned(), Bytes::make(16, b'\x22'))
  // U 的 uid_at 式（按 3 算 B 头）：体起点 + EditionEntry 头 3 + A + 3 + TimeStart + Display
  let ebml = mkf_ebml("matroska").length().to_int64()
  let segbody = vd.length().to_int64() +
    info.length().to_int64() +
    3L +
    a.length().to_int64() +
    b.length().to_int64() +
    5L
  let body_at = ebml +
    4L +
    mkf_size(segbody).length().to_int64() +
    vd.length().to_int64() +
    info.length().to_int64() +
    5L
  let uid_at = body_at +
    3L +
    a.length().to_int64() +
    3L +
    mkf_el(0x91, mkf_uint(1000000L)).length().to_int64() +
    mkf_display("B").length().to_int64()
  assert_eq(uid_at, 1116L)
  assert_eq(uid_at - ext_start, 1L)
}

///|
/// 读窗用夹具：Chapters 体（= EditionEntry 元素）= 填充 + 前置章 A + 目标章；填充长度让目标元素起点 = cap + delta。
fn cs_window_body(target : Bytes, delta~ : Int64) -> Bytes {
  let cap = mkv_chapters_cap.to_int64()
  let a = cs_atom(0L, "A")
  let edition_head = 6L
  // 目标元素在体里的起点 = edition_head + filler_total + a.len
  let filler_total = cap + delta - edition_head - a.length().to_int64()
  let filler = mkf_el(
    0x1254C367,
    Bytes::make((filler_total - 8L).to_int(), b'\x00'),
  )
  mkf_el(0x45B9, filler + a + target)
}

///|
/// 只给前 cap 字节（= 计划的读窗语义），解析并出报告。
fn cs_parse_windowed(body : Bytes) -> Report {
  let p = mkv_plan_new(body.length().to_int64())
  p.info_pos = 0L
  mkv_parse_chapters(body, 0, mkv_chapters_cap, p)
  mkv_report(p, Matroska("matroska"), 1000L)
}

///|
let cs_ext : Bytes = mkf_el(0x6E67, Bytes::make(16, b'\x22'))

///|
test "short 红例·读窗 16 MiB 恰切在引用起点（B 在窗内、引用元素起点 = cap）：口径要求 B 不算本段 → 期望 [A]；当前产品登记了 B" {
  let b = cs_atom(1000000L, "B", tail=cs_ext)
  // B 里引用之前的字节数 = B 长 − 引用长；让引用起点 = cap
  let before_ref = b.length().to_int64() - cs_ext.length().to_int64()
  let body = cs_window_body(b, delta=-before_ref)
  assert_true(body.length().to_int64() > mkv_chapters_cap.to_int64())
  let r = cs_parse_windowed(body)
  assert_eq(cs_titles(r), ["A"])
}

///|
test "short 红例·读窗 16 MiB 恰切在引用首字节之后（引用起点 = cap − 1，窗内只收到 6E）：口径要求 B 不算本段 → 期望 [A]；当前产品登记了 B" {
  let b = cs_atom(1000000L, "B", tail=cs_ext)
  let before_ref = b.length().to_int64() - cs_ext.length().to_int64()
  // 引用起点 = B 起点 + before_ref = cap − 1 → delta = −before_ref − 1（初版符号写反，切到的是 Display 尾、假绿）
  let body = cs_window_body(b, delta=-before_ref - 1L)
  let r = cs_parse_windowed(body)
  // 按登记数判（排除「Display 被切、B 无标题登记」的假绿）：Display 终点 = 引用起点 = cap − 1，Display 完整在窗内
  assert_eq((cs_titles(r), r.chapters.length()), (["A"], 1))
}

///|
test "short 绿例·读窗 16 MiB 切在完整引用之后（引用终点 = cap，整个引用都在窗内）：外段 → 不登记，chapters 只剩 A" {
  let b = cs_atom(1000000L, "B", tail=cs_ext)
  let before_ref = b.length().to_int64() - cs_ext.length().to_int64()
  // 引用终点 = B 起点 + before_ref + 19 = cap → delta = −before_ref − 19（初版写 0 把 B 整个放到窗外、假绿）
  let body = cs_window_body(b, delta=-before_ref - cs_ext.length().to_int64())
  let r = cs_parse_windowed(body)
  assert_eq((cs_titles(r), r.chapters.length()), (["A"], 1))
}

///|
test "short 红例·读窗 16 MiB 嵌套：父章（无引用）里的完整子章被窗尾切成两半、父章声明体也没收齐 → 口径要求父子都不算本段 → 期望 [A]；当前产品父子都登记" {
  let child = cs_atom(2000000L, "CHILD")
  let parent_body = mkf_el(0x91, mkf_uint(1000000L)) +
    mkf_display("PARENT") +
    child
  let parent_head = mkf_id(0xB6).length().to_int64() +
    mkf_size(parent_body.length().to_int64()).length().to_int64()
  let parent = mkf_id(0xB6) +
    mkf_size(parent_body.length().to_int64()) +
    parent_body
  // 子章在父章体内的偏移 = 父头 + TimeStart(6) + Display(7)；让子章起点 = cap − 子章长的一半（跨过窗尾，父头与起点在窗内）
  let child_off = parent_head + 6L + mkf_display("PARENT").length().to_int64()
  let delta = -(child.length().to_int64() / 2L) - child_off
  let body = cs_window_body(parent, delta~)
  let r = cs_parse_windowed(body)
  let t = cs_titles(r)
  // 按登记数判（无标题的登记也算本段）：口径要求只剩 A
  assert_eq(
    (t.contains("PARENT"), t.contains("CHILD"), r.chapters.length()),
    (false, false, 1),
  )
}

///|
test "short 绿例·读窗 16 MiB 完整对照：目标章终点 = cap − 1（全在窗内）→ 外段引用读到、不登记 → [A]；本地章同位置 → [A,B]" {
  let b = cs_atom(1000000L, "B", tail=cs_ext)
  let body = cs_window_body(b, delta=-1L - b.length().to_int64())
  assert_eq(cs_titles(cs_parse_windowed(body)), ["A"])
  let b_local = cs_atom(1000000L, "B")
  let body2 = cs_window_body(b_local, delta=-1L - b_local.length().to_int64())
  assert_eq(cs_titles(cs_parse_windowed(body2)), ["A", "B"])
}

///|
/// 驱动计划到结束（内存读），返回 (报告, 请求日志)。
fn cs_drive(data : Bytes) -> (Report, Array[(Int64, Int32)]) {
  let plan = mkv_plan_new(data.length().to_int64())
  let log : Array[(Int64, Int32)] = []
  let mut more = true
  while more {
    match mkv_next_read(plan) {
      None => more = false
      Some((at, want)) => {
        log.push((at, want))
        let n = data.length().to_int64()
        let to = if at + want.to_int64() > n { n } else { at + want.to_int64() }
        let got = if at >= to {
          b""
        } else {
          data[at.to_int():to.to_int()].to_owned()
        }
        mkv_feed(plan, got)
      }
    }
  }
  (mkv_report(plan, Matroska("matroska"), 1000L), log)
}

///|
test "short 事实·读窗：计划对超过 16 MiB 的 Chapters 体只请求一次、请求量 = cap（不放宽读界）" {
  let b = cs_atom(1000000L, "B", tail=cs_ext)
  let body = cs_window_body(b, delta=0L)
  let info = mkf_info(scale=Some(1000000L), duration=None)
  let file = mkf_file(info + mkf_el(0x1043A770, body))
  let (_, log) = cs_drive(file)
  let ebml = mkf_ebml("matroska").length().to_int64()
  // Chapters 元素 = ID 4 + 尺寸 vint + 体（body）；Segment 体 = Info 元素 + Chapters 元素
  let ch_head = 4L + mkf_size(body.length().to_int64()).length().to_int64()
  let segbody = info.length().to_int64() + ch_head + body.length().to_int64()
  let body_at = ebml +
    4L +
    mkf_size(segbody).length().to_int64() +
    info.length().to_int64() +
    ch_head
  let mut hits = 0
  for (at, want) in log {
    if at == body_at {
      hits = hits + 1
      assert_eq(want, mkv_chapters_cap)
    }
  }
  assert_eq(hits, 1)
}

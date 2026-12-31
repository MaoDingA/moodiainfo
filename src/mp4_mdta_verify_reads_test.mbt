///|
// mdta_ps_verify1 读量对照：同一 Reader、同一内存输入，在 J 原产品（beforeJ/）与 U（本实现）各跑一次，逐请求打印 at / len / got 与总量
// （READS / TOTAL 行须逐序逐字同）；TAGS 行（标签结果）允许不同（J 无 mdta → 0 条；U 按表解；mdir 场景两边同；短读场景两边同）。
// 记录 Reader 自带（J 没有 PskLogReader）。场景：A Apple 普通盒；B FullBox 形；C udta 内 FullBox；D 损坏多表；E 旧 mdir；
// F 短读 100 字节（推导：trak 读不完 → 两边都 0 轨）；G 恰在第一张 meta 尾切；H 少一字节（两边都 1 轨 0 条——不借邻表）。

///|
/// 记录型 Reader：真实内存输入 + 可选短读上限；每次读都记 at / len / got
struct MvrLogReader {
  data : Bytes
  /// 短读上限（0 = 不限）
  cap : Int32
  mut calls : Int32
  mut req : Int64
  mut got : Int64
  log : Array[String]
}

///|
impl @moodiainfo.Reader for MvrLogReader with fn length(self : MvrLogReader) -> Int64 raise @moodiainfo.ReaderError {
  self.data.length().to_int64()
}

///|
impl @moodiainfo.Reader for MvrLogReader with fn read(
  self : MvrLogReader,
  at~ : Int64,
  len~ : Int32,
) -> Bytes raise @moodiainfo.ReaderError {
  self.calls = self.calls + 1
  self.req = self.req + len.to_int64()
  let n = self.data.length().to_int64()
  let got = if at >= n {
    b""
  } else {
    let want = if self.cap > 0 && len > self.cap { self.cap } else { len }
    let stop = if at + want.to_int64() > n { n } else { at + want.to_int64() }
    self.data[at.to_int():stop.to_int()].to_owned()
  }
  self.got = self.got + got.length().to_int64()
  self.log.push("READS at=\{at} len=\{len} got=\{got.length()}")
  got
}

///|
fn mvr_reader(data : Bytes, cap~ : Int32 = 0) -> MvrLogReader {
  { data, cap, calls: 0, req: 0L, got: 0L, log: [], }
}

///|
fn mvr_dump(name : String, r : @moodiainfo.Report, rd : MvrLogReader) -> Unit {
  println("SCN \{name}")
  for l in rd.log {
    println(l)
  }
  println("TOTAL calls=\{rd.calls} req=\{rd.req} got=\{rd.got}")
  println("TAGS count=\{r.tags.length()}")
  for t in r.tags {
    println("TAGS \{t.key}=\{t.value}")
  }
  println("TRACKS \{r.tracks.length()}")
}

///|
/// A–E 共用的输入件
fn mvr_input(kind : Int32) -> Bytes {
  let metaA = mv_metaA(
    mv_keys1(b"com.apple.quicktime.title"),
    md_item(1, tg_data(1, b"A")),
  )
  let metaBad = mv_metaA(
    mv_keys_bad(b"com.apple.quicktime.title"),
    md_item(1, tg_data(1, b"bad")),
  )
  let udtaB = box(
    "udta",
    md_meta_full(
      md_hdlr() +
      mv_keys1(b"com.apple.quicktime.description") +
      md_ilst(md_item(1, tg_data(1, b"B"))),
    ),
  )
  let mdir = box(
    "udta",
    box(
      "meta",
      be32(0) +
      tg_hdlr(b"mdir") +
      box("ilst", tg_item(b"\xA9nam", tg_data(1, b"nm"))),
    ),
  )
  match kind {
    0 => tg_file(metaA)
    1 =>
      tg_file(
        md_meta_full(
          md_hdlr() +
          mv_keys1(b"com.apple.quicktime.title") +
          md_ilst(md_item(1, tg_data(1, b"full"))),
        ),
      )
    2 => tg_file(udtaB)
    3 => tg_file(metaBad + udtaB)
    4 => tg_file(mdir)
    _ => tg_file(metaA)
  }
}

///|
async test "mp4mdta_verify 读量对照 A–E（不限短读）：Apple 普通盒 / FullBox / udta 内 FullBox / 损坏多表 / 旧 mdir" {
  let names : Array[String] = [
    "A_apple_plain", "B_fullbox", "C_udta_fullbox", "D_damaged_two_tables", "E_old_mdir",
  ]
  for k in 0..<5 {
    let rd = mvr_reader(mvr_input(k.to_int()))
    let r = @moodiainfo.probe(rd)
    mvr_dump(names[k], r, rd)
  }
}

///|
/// 短读三切点（同一文件 mvr_short_file；切点由盒长推导）：F 100 字节；G 恰在第一张 meta 尾切；H 少一字节
async test "mp4mdta_verify 读量对照 F / G / H：短读 100 字节 / 恰在第一张 meta 尾 / 少一字节" {
  let (data, mv_len, tr_len, m1_len) = mvr_short_file()
  let cap1 = mv_len + tr_len + m1_len
  let rdf = mvr_reader(data, cap=100)
  let rf = @moodiainfo.probe(rdf)
  mvr_dump("F_short_read_cap100", rf, rdf)
  let rdg = mvr_reader(data, cap=cap1)
  let rg = @moodiainfo.probe(rdg)
  mvr_dump("G_cut_at_first_meta_end", rg, rdg)
  let rdh = mvr_reader(data, cap=cap1 - 1)
  let rh = @moodiainfo.probe(rdh)
  mvr_dump("H_cut_one_byte_less", rh, rdh)
}

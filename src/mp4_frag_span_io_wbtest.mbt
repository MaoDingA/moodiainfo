///|
// mp4_frag_span_io_wbtest.mbt — 分片呈现跨度（续测）第④项：真短读 / 预算耗尽 / Io / 逐次 at-want-got / 两版不变量。
// 白盒：自带记录型 Reader（每笔 read 记 at/want/got；可指定一笔短读或抛 Io），走公开 probe / probe_walk。
// 本文件只用两版（AU 底座与本实现）都有的接口与 fw_/cv_ 白盒助手，便于同一文件在 AU 验证副本上跑出同输入的读请求日志与 JSON 作对照。
// 不把 Io 包成成功：Io 必须以 ReaderError::Io 原样抛出并中止（try 捕获后核 source 原文），不得产出 Report。

///|
/// 记录型 Reader：data 全文；log 每笔 "at|want|got"；fail_at ≥ 0 → 该笔 read 抛 Io（source=io_source）；
/// short_at/short_len → 该笔最多给 short_len 字节（length 不变）
struct Fd4Reader {
  data : Bytes
  log : Array[String]
  mut served : Int64
  mut reads : Int32
  mut fail_at : Int64
  mut io_source : String
  mut short_at : Int64
  mut short_len : Int32
}

///|
fn fd4_reader(data : Bytes) -> Fd4Reader {
  {
    data,
    log: [],
    served: 0L,
    reads: 0,
    fail_at: -1L,
    io_source: "",
    short_at: -1L,
    short_len: -1,
  }
}

///|
impl Reader for Fd4Reader with fn length(self : Fd4Reader) -> Int64 {
  self.data.length().to_int64()
}

///|
impl Reader for Fd4Reader with fn read(
  self : Fd4Reader,
  at~ : Int64,
  len~ : Int32,
) -> Bytes raise ReaderError {
  self.reads = self.reads + 1
  if self.fail_at >= 0L && at == self.fail_at {
    self.log.push("\{at}|\{len}|IO")
    raise ReaderError::Io(source=self.io_source)
  }
  let size = self.data.length().to_int64()
  let mut n = len.to_int64()
  if at + n > size {
    n = size - at
  }
  if n < 0L {
    n = 0L
  }
  if at == self.short_at && self.short_len >= 0 && n > self.short_len.to_int64() {
    n = self.short_len.to_int64()
  }
  let out = self.data[at.to_int():(at + n).to_int()].to_owned()
  self.served = self.served + out.length().to_int64()
  self.log.push("\{at}|\{len}|\{out.length()}")
  out
}

///|
/// tfdt v0
fn fd4_tfdt(v : Int32) -> Bytes {
  fw_box(b"tfdt", fw_zeros(4) + fw_be32(v))
}

///|
/// tfhd：default-base-is-moof；default_dur ≥ 0 时置 bit3 并写字段
fn fd4_tfhd(tid : Int32, default_dur~ : Int32 = -1) -> Bytes {
  if default_dur >= 0 {
    fw_box(b"tfhd", fw_be32(0x20008) + fw_be32(tid) + fw_be32(default_dur))
  } else {
    fw_box(b"tfhd", fw_be32(0x20000) + fw_be32(tid))
  }
}

///|
/// trun 0x301：data_offset + 逐样本时长 + 尺寸
fn fd4_trun_ds(off : Int32, durs : Array[Int32]) -> Bytes {
  let mut rows = b""
  for d in durs {
    rows = rows + fw_be32(d) + fw_be32(1000)
  }
  fw_box(b"trun", fw_be32(0x301) + fw_be32(durs.length()) + fw_be32(off) + rows)
}

///|
/// trun 0x201：data_offset + 尺寸（无时长，回退 tfhd 默认）
fn fd4_trun_nodur(n : Int32, off : Int32) -> Bytes {
  let mut rows = b""
  let mut i = 0
  while i < n {
    rows = rows + fw_be32(1000)
    i = i + 1
  }
  fw_box(b"trun", fw_be32(0x201) + fw_be32(n) + fw_be32(off) + rows)
}

///|
fn fd4_traf(tfhd : Bytes, tfdt : Bytes, trun : Bytes) -> Bytes {
  fw_box(b"traf", tfhd + tfdt + trun)
}

///|
/// 目标形两轨 moov：vide 12800 / soun 44100，空 stts，trex 默认 0
fn fd4_moov() -> Bytes {
  cv_moov(
    [
      cv_trak(1, b"vide", 12800, fw_box(b"stts", fw_zeros(8)), 0),
      cv_trak(2, b"soun", 44100, fw_box(b"stts", fw_zeros(8)), 0),
    ],
    [(1, 0), (2, 0)],
  )
}

///|
/// 两轨目标文件（frag 布局：moof#1 两轨首段、moof#2 两轨次段；音轨载荷 +100000 与视频分开）。
/// moof 体长与 data_offset 无关（固定 4 字节），先量再定 off
fn fd4_target() -> Bytes {
  let m1 = fn(off : Int32) -> Bytes {
    fw_moof(
      1,
      fd4_traf(
        fd4_tfhd(1, default_dur=810),
        fd4_tfdt(0),
        fd4_trun_ds(off, [13098]),
      ) +
      fd4_traf(
        fd4_tfhd(2, default_dur=1024),
        fd4_tfdt(0),
        fd4_trun_nodur(45, off + 100000),
      ),
    )
  }
  let m2 = fn(off : Int32) -> Bytes {
    fw_moof(
      2,
      fd4_traf(
        fd4_tfhd(1, default_dur=512),
        fd4_tfdt(13098),
        fd4_trun_nodur(25, off),
      ) +
      fd4_traf(
        fd4_tfhd(2, default_dur=1024),
        fd4_tfdt(46080),
        fd4_trun_ds(off + 100000, [43144]),
      ),
    )
  }
  let off1 = m1(0).length() + 8 + 16
  let off2 = m2(0).length() + 8 + 16
  fw_ftyp() +
  fd4_moov() +
  m1(off1) +
  fw_box(b"mdat", fw_zeros(200000)) +
  m2(off2) +
  fw_box(b"mdat", fw_zeros(200000))
}

///|
/// 两个 moof 在文件里的绝对起点（ftyp + moov 之后 / 再加 m1 + mdat）：(moof#1 盒起点, moof#1 体起点, moof#2 盒起点, moof#2 体起点)
fn fd4_moof_starts() -> (Int64, Int64, Int64, Int64) {
  // 先按 off=0 量长度（moof 体长与 off 无关）
  let m1 = fw_moof(
    1,
    fd4_traf(fd4_tfhd(1, default_dur=810), fd4_tfdt(0), fd4_trun_ds(0, [13098])) +
    fd4_traf(fd4_tfhd(2, default_dur=1024), fd4_tfdt(0), fd4_trun_nodur(45, 0)),
  )
  let s1 = (fw_ftyp().length() + fd4_moov().length()).to_int64()
  let s2 = s1 + m1.length().to_int64() + 8L + 200000L
  (s1, s1 + 8L, s2, s2 + 8L)
}

///|
fn fd4_dur(r : Report) -> String {
  match r.duration {
    Some(d) => "\{d.units}/\{d.timescale}"
    None => "none"
  }
}

///|
/// 干净输入：正常同包（frag）报 25898/12800；打印逐次 at|want|got 与 JSON（AU 副本同输入跑同文件 → 日志 / JSON 对照）
async test "fd4 干净输入 · 报 25898/12800；逐次 at|want|got 与 JSON 落日志供两版对照" {
  let f = fd4_target()
  let r = fd4_reader(f)
  let rep = probe(r)
  // 日志先落（AU 验证副本上跑同文件时，断言会红但日志 / JSON 已出，供两版对照）
  println("FD4 reads=\{r.reads} served=\{r.served} dur=\{fd4_dur(rep)}")
  for l in r.log {
    println("FD4 at|want|got \{l}")
  }
  println("FD4 JSON \{rep.to_json_string(indent=0)}")
  assert_eq(fd4_dur(rep), "25898/12800")
  assert_eq(rep.tracks.length(), 2)
}

///|
/// 分包布局（sep_moof：四个 moof 各一轨）同输入：读请求日志与 JSON 落日志供两版对照；本实现断言 25898/12800
async test "fd4 分包布局 · 25898/12800；逐次 at|want|got 与 JSON 落日志供两版对照" {
  let specs : Array[(Int32, (Int32) -> Bytes)] = [
    (
      1,
      fn(off) {
        fd4_traf(
          fd4_tfhd(1, default_dur=810),
          fd4_tfdt(0),
          fd4_trun_ds(off, [13098]),
        )
      },
    ),
    (
      2,
      fn(off) {
        fd4_traf(
          fd4_tfhd(2, default_dur=1024),
          fd4_tfdt(0),
          fd4_trun_nodur(45, off),
        )
      },
    ),
    (
      3,
      fn(off) {
        fd4_traf(
          fd4_tfhd(1, default_dur=512),
          fd4_tfdt(13098),
          fd4_trun_nodur(25, off),
        )
      },
    ),
    (
      4,
      fn(off) {
        fd4_traf(
          fd4_tfhd(2, default_dur=1024),
          fd4_tfdt(46080),
          fd4_trun_ds(off, [43144]),
        )
      },
    ),
  ]
  let mut out = fw_ftyp() + fd4_moov()
  for (seq, build) in specs {
    // 载荷以 moof 起点为基准（default-base-is-moof）：off = moof 总长 + mdat 头 8 + 16
    let off = fw_moof(seq, build(0)).length() + 8 + 16
    out = out + fw_moof(seq, build(off)) + fw_box(b"mdat", fw_zeros(200000))
  }
  let r = fd4_reader(out)
  let rep = probe(r)
  println("FD4SEP reads=\{r.reads} served=\{r.served} dur=\{fd4_dur(rep)}")
  for l in r.log {
    println("FD4SEP at|want|got \{l}")
  }
  println("FD4SEP JSON \{rep.to_json_string(indent=0)}")
  assert_eq(fd4_dur(rep), "25898/12800")
  assert_eq(rep.tracks.length(), 2)
}

///|
/// 真短读（length 不变）：moof#1 盒头那笔只给 4 / moof#1 体只给一半 / moof#2（末段）体只给一半 → 跨度留空；轨照报 2 条；日志落盘
async test "fd4 真短读 · 盒头 4 字节 / 首段体一半 / 末段体一半 → 留空（length 不变、轨照报）" {
  let f = fd4_target()
  let (s1, b1, _s2, b2) = fd4_moof_starts()
  let cases : Array[(String, Int64, Int32)] = [
    ("hdr4", s1, 4),
    ("body-half-1", b1, 60),
    ("body-half-last", b2, 60),
  ]
  for (name, at, n) in cases {
    let r = fd4_reader(f)
    r.short_at = at
    r.short_len = n
    let rep = probe(r)
    println("FD4 short \{name} at=\{at} n=\{n} reads=\{r.reads}")
    for l in r.log {
      println("FD4 short \{name} at|want|got \{l}")
    }
    assert_eq(fd4_dur(rep), "none", msg=name)
    assert_eq(rep.tracks.length(), 2, msg=name)
  }
}

///|
/// Io：moof#1 体那笔 read 抛 Io → probe 以 ReaderError::Io 原样中止（source 原文一致），不产出 Report、不包成成功
async test "fd4 Io · moof 体那笔抛 Io → 原样中止（source 原文），无 Report" {
  let f = fd4_target()
  let (_s1, b1, _s2, _b2) = fd4_moof_starts()
  let r = fd4_reader(f)
  r.fail_at = b1
  r.io_source = "fd4 fixture: io error"
  let mut got = ""
  try {
    let rep = probe(r)
    got = "REPORT \{fd4_dur(rep)}"
  } catch {
    ReaderError::Io(source~) => got = "IO \{source}"
    e => got = "OTHER \{e}"
  }
  println("FD4 io reads=\{r.reads} got=\{got}")
  for l in r.log {
    println("FD4 io at|want|got \{l}")
  }
  assert_eq(got, "IO fd4 fixture: io error")
}

///|
/// Io 在盒头那笔：同样原样中止
async test "fd4 Io · moof 盒头那笔抛 Io → 原样中止" {
  let f = fd4_target()
  let (s1, _b1, _s2, _b2) = fd4_moof_starts()
  let r = fd4_reader(f)
  r.fail_at = s1
  r.io_source = "fd4 fixture: hdr io"
  let mut got = ""
  try {
    let rep = probe(r)
    got = "REPORT \{fd4_dur(rep)}"
  } catch {
    ReaderError::Io(source~) => got = "IO \{source}"
    e => got = "OTHER \{e}"
  }
  assert_eq(got, "IO fd4 fixture: hdr io")
}

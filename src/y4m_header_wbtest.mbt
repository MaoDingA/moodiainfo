///|
// y4m_header_wbtest（白盒）：Y4M 流头事实表（y4m_header_parse）——与识别同一次扫描；识别范围不变（黑盒 y4m_header_test 证公开行为同）。
// 口径来源：recognition1 §0.1 对 yuv4mpeg(5) 的归纳（手册页正文本地未存、本单禁联网）：流头标签 W/H 必填整数 > 0；F/A 是
// 「分子:分母」；I 是 Ip / It / Ib / Im；C 有默认值（420jpeg 等 7 种）；X 可选扩展。本单不填任何默认值（没依据）：字段缺就不出事实。
// 真实流头（样本原字节，验证记录/31）：YUV4MPEG2 W320 H240 F25:1 Ip A1:1 C420jpeg XYSCSS=420JPEG\nFRAME\n（64 B）。
// MediaInfo 26.12（C/work/mi）：320×240、25/1——只作对照，不作证据来源。

///|
/// 表里某标签的第一项（没有 → -999）。
fn y4mw_get(facts : Array[(Int32, Int64)], tag : Int32) -> Int64 {
  let mut found = -999L
  for f in facts {
    let (t, v) = f
    if t == tag && found == -999L {
      found = v
    }
  }
  found
}

///|
/// 表里某标签的出现次数。
fn y4mw_count(facts : Array[(Int32, Int64)], tag : Int32) -> Int32 {
  let mut n = 0
  for f in facts {
    let (t, _) = f
    if t == tag {
      n = n + 1
    }
  }
  n
}

///|
/// 原值跨度 → 切出原字节。
fn y4mw_raw(data : Bytes, span : Int64) -> Bytes {
  let start = (span >> 16).to_int()
  let len = (span & 0xFFFFL).to_int()
  data[start:start + len].to_owned()
}

///|
fn y4mw_parse(bytes : Bytes) -> Array[(Int32, Int64)]? {
  y4m_header_parse(bytes)
}

///|
/// 事实表 dump（只给失败消息用）。
fn y4mw_show(facts : Array[(Int32, Int64)]) -> String {
  let mut out = ""
  for f in facts {
    let (t, v) = f
    out = out + "(" + t.to_string() + "," + v.to_string() + ")"
  }
  out
}

///|
test "y4m 流头·真实样本原字节：W320 H240 F25/1 A1/1 Ip C420jpeg X 原值；流头 58 B、后接完整 FRAME 行；无完整性位（对照 MI 320×240 / 25/1）" {
  let data = b"YUV4MPEG2 W320 H240 F25:1 Ip A1:1 C420jpeg XYSCSS=420JPEG\nFRAME\n"
  assert_eq(data.length(), 64, msg="流头 58 + 帧行 6")
  let facts = y4mw_parse(data).unwrap()
  assert_eq((y4mw_get(facts, y4m_f_w), y4mw_get(facts, y4m_f_h)), (320L, 240L))
  assert_eq((y4mw_get(facts, y4m_f_fn), y4mw_get(facts, y4m_f_fd)), (25L, 1L))
  assert_eq((y4mw_get(facts, y4m_f_an), y4mw_get(facts, y4m_f_ad)), (1L, 1L))
  assert_eq(
    (y4mw_get(facts, y4m_f_i), y4mw_get(facts, y4m_f_c)),
    (0L, 0L),
    msg=y4mw_show(facts),
  )
  // 原值跨度按出现顺序：C 的「420jpeg」、X 的「YSCSS=420JPEG」
  assert_eq(y4mw_count(facts, y4m_f_raw), 2)
  let raws : Array[Int64] = []
  for f in facts {
    let (t, v) = f
    if t == y4m_f_raw {
      raws.push(v)
    }
  }
  assert_eq(y4mw_raw(data, raws[0]), b"420jpeg")
  assert_eq(y4mw_raw(data, raws[1]), b"YSCSS=420JPEG")
  assert_eq(
    (
      y4mw_get(facts, y4m_f_len),
      y4mw_get(facts, y4m_f_after),
      y4mw_get(facts, y4m_f_bad),
    ),
    (58L, 1L, 0L),
  )
  // 事实顺序 = 出现顺序（W H F f I A a C r r L Z !）
  let order = facts.map(fn(f) { f.0 })
  assert_eq(order, [
    y4m_f_w, y4m_f_h, y4m_f_fn, y4m_f_fd, y4m_f_i, y4m_f_an, y4m_f_ad, y4m_f_c, y4m_f_raw,
    y4m_f_raw, y4m_f_len, y4m_f_after, y4m_f_bad,
  ])
}

///|
test "y4m 流头·识别窗边界 255 / 256 / 257：含 \n 的流头 255 与 256 字节认（L = 255 / 256）、257 不认" {
  // 「YUV4MPEG2」是 9 字节，base 共 21 字节；流头行（含 \n）= 21 + N + 1
  let base = b"YUV4MPEG2 W176 H144 X"
  assert_eq(base.length(), 21)
  let f255 = y4mw_parse(base + Bytes::make(233, b'a') + b"\nFRAME\n").unwrap()
  assert_eq(
    (y4mw_get(f255, y4m_f_len), y4mw_get(f255, y4m_f_after)),
    (255L, 1L),
    msg=y4mw_show(f255),
  )
  let f256 = y4mw_parse(base + Bytes::make(234, b'a') + b"\nFRAME\n").unwrap()
  assert_eq(
    (y4mw_get(f256, y4m_f_len), y4mw_get(f256, y4m_f_after)),
    (256L, 1L),
  )
  assert_eq(
    y4mw_parse(base + Bytes::make(235, b'a') + b"\nFRAME\n"),
    None,
    msg="257 字节流头在 256 窗口内看不到 \n",
  )
  // 256 窗口恰好到 \n 为止（没有 FRAME）：空流也认
  let only = y4mw_parse(base + Bytes::make(234, b'a') + b"\n").unwrap()
  assert_eq(y4mw_get(only, y4m_f_after), 0L)
}

///|
test "y4m 流头·字段乱序 / 前导零 / 未知标签：顺序无关、W0176 → 176、Zfoo 不进表不置位；I 四种模式、C 七种取值逐项核" {
  let sh = y4mw_parse(b"YUV4MPEG2 F25:1 H0144 W0176 Zfoo\nFRAME\n").unwrap()
  assert_eq(
    (y4mw_get(sh, y4m_f_w), y4mw_get(sh, y4m_f_h), y4mw_get(sh, y4m_f_bad)),
    (176L, 144L, 0L),
  )
  assert_eq(y4mw_count(sh, y4m_f_after), 1, msg="after 项仍在")
  assert_eq(sh.length(), 7, msg="F f W H + L Z ! = 7 项，Zfoo 不进表")
  // I：Ip 0 / It 1 / Ib 2 / Im 3
  assert_eq(
    y4mw_get(y4mw_parse(b"YUV4MPEG2 W2 H2 Ip\nFRAME\n").unwrap(), y4m_f_i),
    0L,
  )
  assert_eq(
    y4mw_get(y4mw_parse(b"YUV4MPEG2 W2 H2 It\nFRAME\n").unwrap(), y4m_f_i),
    1L,
  )
  assert_eq(
    y4mw_get(y4mw_parse(b"YUV4MPEG2 W2 H2 Ib\nFRAME\n").unwrap(), y4m_f_i),
    2L,
  )
  assert_eq(
    y4mw_get(y4mw_parse(b"YUV4MPEG2 W2 H2 Im\nFRAME\n").unwrap(), y4m_f_i),
    3L,
  )
  // C：420jpeg 0 / 420mpeg2 1 / 420paldv 2 / 411 3 / 422 4 / 444 5 / mono 6
  assert_eq(
    y4mw_get(y4mw_parse(b"YUV4MPEG2 W2 H2 C420jpeg\nFRAME\n").unwrap(), y4m_f_c),
    0L,
  )
  assert_eq(
    y4mw_get(
      y4mw_parse(b"YUV4MPEG2 W2 H2 C420mpeg2\nFRAME\n").unwrap(),
      y4m_f_c,
    ),
    1L,
  )
  assert_eq(
    y4mw_get(
      y4mw_parse(b"YUV4MPEG2 W2 H2 C420paldv\nFRAME\n").unwrap(),
      y4m_f_c,
    ),
    2L,
  )
  assert_eq(
    y4mw_get(y4mw_parse(b"YUV4MPEG2 W2 H2 C411\nFRAME\n").unwrap(), y4m_f_c),
    3L,
  )
  assert_eq(
    y4mw_get(y4mw_parse(b"YUV4MPEG2 W2 H2 C422\nFRAME\n").unwrap(), y4m_f_c),
    4L,
  )
  assert_eq(
    y4mw_get(y4mw_parse(b"YUV4MPEG2 W2 H2 C444\nFRAME\n").unwrap(), y4m_f_c),
    5L,
  )
  assert_eq(
    y4mw_get(y4mw_parse(b"YUV4MPEG2 W2 H2 Cmono\nFRAME\n").unwrap(), y4m_f_c),
    6L,
  )
  // 大小写敏感：C420JPEG / IP 不是已知值（样本的 XYSCSS=420JPEG 是 X 扩展、不影响 C）
  assert_eq(
    y4mw_get(y4mw_parse(b"YUV4MPEG2 W2 H2 C420JPEG\nFRAME\n").unwrap(), y4m_f_c),
    -1L,
  )
  assert_eq(
    y4mw_get(y4mw_parse(b"YUV4MPEG2 W2 H2 IP\nFRAME\n").unwrap(), y4m_f_i),
    -1L,
  )
}

///|
test "y4m 流头·同标签重复 / 0:0 / 非法分母 / 溢出：仍识别，只置位——重复 W 两条都进表（位 1）；F0:0 → 分母 0（位 2）；F25:x → 分母 -1（位 2）；A25 无冒号（位 2）；W 十二位封顶（位 4）" {
  let dup = y4mw_parse(b"YUV4MPEG2 W176 W200 H144\nFRAME\n").unwrap()
  assert_eq(
    (y4mw_count(dup, y4m_f_w), y4mw_get(dup, y4m_f_w), y4mw_get(dup, y4m_f_bad)),
    (2, 176L, 1L),
  )
  let zero = y4mw_parse(b"YUV4MPEG2 W2 H2 F0:0\nFRAME\n").unwrap()
  assert_eq(
    (
      y4mw_get(zero, y4m_f_fn),
      y4mw_get(zero, y4m_f_fd),
      y4mw_get(zero, y4m_f_bad),
    ),
    (0L, 0L, 2L),
  )
  let noden = y4mw_parse(b"YUV4MPEG2 W2 H2 F25:x\nFRAME\n").unwrap()
  assert_eq(
    (
      y4mw_get(noden, y4m_f_fn),
      y4mw_get(noden, y4m_f_fd),
      y4mw_get(noden, y4m_f_bad),
    ),
    (25L, -1L, 2L),
    msg=y4mw_show(noden),
  )
  // A25 没有冒号：不是「数字:数字」→ 分子分母都 -1（设计：整段不可用），位 2
  let nocolon = y4mw_parse(b"YUV4MPEG2 W2 H2 A25\nFRAME\n").unwrap()
  assert_eq(
    (
      y4mw_get(nocolon, y4m_f_an),
      y4mw_get(nocolon, y4m_f_ad),
      y4mw_get(nocolon, y4m_f_bad),
    ),
    (-1L, -1L, 2L),
    msg=y4mw_show(nocolon),
  )
  let big = y4mw_parse(b"YUV4MPEG2 W999999999999 H2\nFRAME\n").unwrap()
  assert_eq(
    (y4mw_get(big, y4m_f_w), y4mw_get(big, y4m_f_bad)),
    (9999999999L, 4L),
    msg="识别同口径：到 10^9 封顶、多出的数字丢掉",
  )
  let bigf = y4mw_parse(b"YUV4MPEG2 W2 H2 F99999999999:1\nFRAME\n").unwrap()
  assert_eq(
    (y4mw_get(bigf, y4m_f_fn), y4mw_get(bigf, y4m_f_bad)),
    (9999999999L, 4L),
  )
  // 不约分：F50:2 原样
  let nr = y4mw_parse(b"YUV4MPEG2 W2 H2 F50:2\nFRAME\n").unwrap()
  assert_eq((y4mw_get(nr, y4m_f_fn), y4mw_get(nr, y4m_f_fd)), (50L, 2L))
}

///|
test "y4m 流头·未知 I / C 值、X 多项：仍识别只置位（8 / 16）；C 原值保留；两个 X 各一项按序" {
  let ui = y4mw_parse(b"YUV4MPEG2 W2 H2 Iq\nFRAME\n").unwrap()
  assert_eq((y4mw_get(ui, y4m_f_i), y4mw_get(ui, y4m_f_bad)), (-1L, 8L))
  let data = b"YUV4MPEG2 W2 H2 C422foo XA=1 XB=2\nFRAME\n"
  let uc = y4mw_parse(data).unwrap()
  assert_eq((y4mw_get(uc, y4m_f_c), y4mw_get(uc, y4m_f_bad)), (-1L, 16L))
  assert_eq(y4mw_count(uc, y4m_f_raw), 3)
  let raws : Array[Int64] = []
  for f in uc {
    let (t, v) = f
    if t == y4m_f_raw {
      raws.push(v)
    }
  }
  assert_eq(y4mw_raw(data, raws[0]), b"422foo")
  assert_eq(y4mw_raw(data, raws[1]), b"A=1")
  assert_eq(y4mw_raw(data, raws[2]), b"B=2")
}

///|
test "y4m 流头·不识别（容器与字段分开）：同前缀文本 / 截断无 \n / 空字段 / 双空格 / W·H 缺或 0 或非数字 / 非 ASCII / 头行后非 FRAME / FRAME 第 6 字节非法" {
  assert_eq(y4mw_parse(b"YUV4MPEG2 is a stream format\nFRAME\n"), None)
  assert_eq(y4mw_parse(b"YUV4MPEG2 W176 H144"), None)
  assert_eq(y4mw_parse(b"YUV4MPEG2 W176 H144 \nFRAME\n"), None)
  assert_eq(y4mw_parse(b"YUV4MPEG2  W176 H144\nFRAME\n"), None)
  assert_eq(y4mw_parse(b"YUV4MPEG2 H144\nFRAME\n"), None)
  assert_eq(y4mw_parse(b"YUV4MPEG2 W0 H144\nFRAME\n"), None)
  assert_eq(y4mw_parse(b"YUV4MPEG2 W1x H144\nFRAME\n"), None)
  assert_eq(y4mw_parse(b"YUV4MPEG2 W176 H144 X\x7F\nFRAME\n"), None)
  assert_eq(y4mw_parse(b"YUV4MPEG2 W176 H144\t\nFRAME\n"), None)
  assert_eq(y4mw_parse(b"YUV4MPEG2 W176 H144\nFRAMEx\n"), None)
  assert_eq(y4mw_parse(b"YUV4MPEG2 W176 H144\nFR1ME\n"), None)
}

///|
test "y4m 流头·流头之后的三态与首帧变长标签：空流 0；只见 FRAME 前缀 2（FRAM / FRAME 无第 6 字节）；完整 FRAME 行 1（FRAME\n / FRAME Ix200\n）；帧标签不作固定步长、不解析" {
  assert_eq(
    y4mw_get(y4mw_parse(b"YUV4MPEG2 W176 H144\n").unwrap(), y4m_f_after),
    0L,
  )
  assert_eq(
    y4mw_get(y4mw_parse(b"YUV4MPEG2 W176 H144\nFRAM").unwrap(), y4m_f_after),
    2L,
  )
  assert_eq(
    y4mw_get(y4mw_parse(b"YUV4MPEG2 W176 H144\nFRAME").unwrap(), y4m_f_after),
    2L,
  )
  assert_eq(
    y4mw_get(y4mw_parse(b"YUV4MPEG2 W176 H144\nFRAME\n").unwrap(), y4m_f_after),
    1L,
  )
  assert_eq(
    y4mw_get(
      y4mw_parse(b"YUV4MPEG2 W176 H144\nFRAME Ix200\n").unwrap(),
      y4m_f_after,
    ),
    1L,
  )
  // 只有魔数 + 空格 + \n（W/H 缺）→ 不识别；只有魔数 → 不识别
  assert_eq(y4mw_parse(b"YUV4MPEG2 \nFRAME\n"), None)
  assert_eq(y4mw_parse(b"YUV4MPEG2"), None)
}

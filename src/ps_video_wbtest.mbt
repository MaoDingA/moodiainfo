///|
// ps_video1 白盒：ps_video_parse 按结构解析（样本字节 14 00 F0 23 FF FF E1 18 / 14 8A 00 01 00 00）、
// ps_walk 的 ended_clean（终止码 / 恰在文件边界）与 ps_video_ready 门（预算 / 截断 / PSM / MPEG-1 都不生效）。
// 夹具：wl_pack / wl_sys / wl_b9 / wl_budget 来自 ps_limits_wbtest。

///|
/// 样本的序列头 + 扩展（vob_headers1 / h262_spec1 绝对 55..76）
fn wlv_seq() -> Bytes {
  wl_hex("000001B31400F023FFFFE118") + wl_hex("000001B5148A00010000")
}

///|
/// 0xE0 PES（无时间戳）
fn wlv_pes_e0(payload : Bytes) -> Bytes {
  let body = wl_hex("800000") + payload
  wl_hex("000001E0") +
  Bytes::from_array([
    (body.length() >> 8).to_byte(),
    (body.length() & 0xFF).to_byte(),
  ]) +
  body
}

///|
/// 无 PSM 文件：pack + 系统头 + 0xE0（序列头 + 扩展）+ 填充；`end` = 带终止码
fn wlv_file(end~ : Bool = false) -> Bytes {
  let f = wl_pack() +
    wl_sys() +
    wlv_pes_e0(wlv_seq() + wl_hex("000001B800080040")) +
    wl_padding(10)
  if end {
    f + wl_b9()
  } else {
    f
  }
}

///|
test "wlv ps_video_parse：样本字节 → 320×240；h_ext / v_ext 拼入高位；12 字节以下 = 需要更多；22 字节以下（无扩展）= 需要更多" {
  let ok = ps_video_parse(wlv_seq())
  assert_eq((ok.status, ok.width, ok.height), (1, 320, 240))
  // h_ext 1 → 4096 + 320（扩展正文第 2 字节 bit 7 = h_ext 低位）
  let big = wl_hex("000001B31400F023FFFFE118") +
    wl_hex("000001B5") +
    Bytes::from_array([
      (0x10 | 0x4).to_byte(),
      (0x80 | 0x08 | 0x02).to_byte(),
      (0x80).to_byte(),
      (0x01).to_byte(),
      (0x00).to_byte(),
      (0x00).to_byte(),
    ])
  let p = ps_video_parse(big)
  assert_eq((p.status, p.width, p.height), (1, 320 + 4096, 240))
  assert_eq(ps_video_parse(wlv_seq()[0:11].to_owned()).status, 0)
  assert_eq(ps_video_parse(wl_hex("000001B31400F023FFFFE118")).status, 0)
}

///|
test "wlv ps_video_parse 拒绝：起始码不对 / 序列头 marker 0 / 扩展 marker 0 / identifier 非 0001 / 宽 0 / 高 0；各给原因" {
  let bad_start = wl_hex("000001B01400F023FFFFE118") +
    wl_hex("000001B5148A00010000")
  assert_eq(ps_video_parse(bad_start).reason, "no_sequence_header")
  let bad_m1 = wl_hex("000001B31400F023FFFFC118") +
    wl_hex("000001B5148A00010000")
  assert_eq(ps_video_parse(bad_m1).reason, "sequence_header_marker")
  let bad_m2 = wl_hex("000001B31400F023FFFFE118") +
    wl_hex("000001B5148A00000000")
  assert_eq(ps_video_parse(bad_m2).reason, "sequence_extension_marker")
  let bad_id = wl_hex("000001B31400F023FFFFE118") +
    wl_hex("000001B5088A00010000")
  assert_eq(ps_video_parse(bad_id).reason, "no_sequence_extension")
  let zero_w = wl_hex("000001B30000F023FFFFE118") +
    wl_hex("000001B5148A00010000")
  assert_eq(ps_video_parse(zero_w).reason, "zero_size")
  let zero_h = wl_hex("000001B314000023FFFFE118") +
    wl_hex("000001B5148A00010000")
  assert_eq(ps_video_parse(zero_h).reason, "zero_size")
}

///|
/// 白盒自己的按位写器（与黑盒的 psv_bits 各写各的，只按语法顺序逐位写）：MSB 先行
struct WlvBits {
  out : Array[Byte]
  mut acc : Int32
  mut n : Int32
}

///|
fn wlv_put(b : WlvBits, value : Int32, width~ : Int32) -> Unit {
  let mut i = width - 1
  while i >= 0 {
    b.acc = (b.acc << 1) | ((value >> i) & 1)
    b.n = b.n + 1
    if b.n == 8 {
      b.out.push(b.acc.to_byte())
      b.acc = 0
      b.n = 0
    }
    i = i - 1
  }
}

///|
/// 逐位写 sequence_header（两种矩阵可选，矩阵数据全 fill）→ 补到字节；返回 (字节, 写的位数)
fn wlv_seq_bits(
  intra~ : Bool,
  non~ : Bool,
  fill~ : Int32 = 0x11,
) -> (Bytes, Int32) {
  let b : WlvBits = { out: [], acc: 0, n: 0, }
  wlv_put(b, 0x000001B3, width=32)
  wlv_put(b, 320, width=12)
  wlv_put(b, 240, width=12)
  wlv_put(b, 2, width=4)
  wlv_put(b, 3, width=4)
  wlv_put(b, 0x3FFFF, width=18)
  wlv_put(b, 1, width=1)
  wlv_put(b, 35, width=10)
  wlv_put(b, 0, width=1)
  wlv_put(b, if intra { 1 } else { 0 }, width=1)
  if intra {
    for _ in 0..<64 {
      wlv_put(b, fill, width=8)
    }
  }
  wlv_put(b, if non { 1 } else { 0 }, width=1)
  if non {
    for _ in 0..<64 {
      wlv_put(b, fill + 1, width=8)
    }
  }
  let bits = b.out.length() * 8 + b.n
  while b.n != 0 {
    wlv_put(b, 0, width=1)
  }
  (Bytes::from_array(b.out), bits)
}

///|
test "wlv ps_video_parse 矩阵位布局（独立按位写器）：仅首 = 94+1+512+1 = 608 位 → 76 字节、扩展 b[76]；两矩阵 = 1120 位 → 140 字节、扩展 b[140]；仅第二 → 76 字节、扩展 b[76]；矩阵内伪起始码不读；截在 b[75] 之前 = 需要更多" {
  let (only_intra, n1) = wlv_seq_bits(intra=true, non=false)
  assert_eq((only_intra.length(), n1), (76, 608))
  // b[11] bit 0 是矩阵首字节的最高位（fill 0x11 → 0），b[75] 最低位是 load_non_intra（0）；b[75] 其余 7 位是矩阵末字节的高 7 位
  assert_eq(only_intra[11].to_int(), 0x1A)
  assert_eq(only_intra[75].to_int(), 0x11 << 1)
  let (both, n2) = wlv_seq_bits(intra=true, non=true)
  assert_eq((both.length(), n2), (140, 1120))
  assert_eq(both[75].to_int(), (0x11 << 1) | 1)
  let (only_non, n3) = wlv_seq_bits(intra=false, non=true)
  assert_eq((only_non.length(), n3), (76, 608))
  assert_eq(only_non[11].to_int(), 0x19)
  let ext = wl_hex("000001B5148A00010000")
  let p1 = ps_video_parse(only_intra + ext)
  assert_eq((p1.status, p1.width, p1.height), (1, 320, 240))
  let p2 = ps_video_parse(both + ext)
  assert_eq((p2.status, p2.width, p2.height), (1, 320, 240))
  let p3 = ps_video_parse(only_non + ext)
  assert_eq((p3.status, p3.width, p3.height), (1, 320, 240))
  // 位置钉住：仅首矩阵后放图像头 → no_sequence_extension；两矩阵后 140 字节处必须是扩展
  let pic = wl_hex("00000100000FFFF80000")
  assert_eq(ps_video_parse(only_intra + pic).reason, "no_sequence_extension")
  assert_eq(ps_video_parse(both + pic).reason, "no_sequence_extension")
  // 矩阵内放伪起始码：把矩阵区域 b[20..24) 改成 00 00 01 B5（仍在矩阵位范围内，不改位位置）→ 不读，扩展仍从 b[76] 取
  let fake = only_intra[0:20].to_owned() +
    wl_hex("000001B5") +
    only_intra[24:].to_owned()
  assert_eq(fake.length(), only_intra.length())
  let p4 = ps_video_parse(fake + ext)
  assert_eq((p4.status, p4.width, p4.height), (1, 320, 240))
  // 截在 b[75] 之前（74 字节 < 76）→ 需要更多；恰好 75 字节也不够
  assert_eq(ps_video_parse(only_intra[0:74].to_owned()).status, 0)
  assert_eq(ps_video_parse(only_intra[0:75].to_owned()).status, 0)
}

///|
async test "wlv ps_walk 门：无终止码恰在文件边界结束 → ended_clean（truncated 仍按原口径记）、出轨 320×240；带终止码 → ended_clean、不 truncated；预算差 1 → budget_out、ended_clean 假、不出轨；截 10 字节 → truncated、不出轨；MPEG-1 形 → 不出轨" {
  let f = wlv_file()
  let l0 = ps_layout_default()
  ps_walk(wl_mem(f), f.length().to_int64(), b"", l0, wl_budget(100000L))
  assert_true(
    l0.ended_clean,
    msg="truncated=\{l0.truncated} capped=\{l0.capped} budget_out=\{l0.budget_out} mpeg1=\{l0.mpeg1} bad_pack=\{l0.bad_pack} bad_pes=\{l0.bad_pes} bad_prefix=\{l0.bad_prefix} packets=\{l0.packets} reads=\{l0.reads} video=\{l0.video.state}/\{l0.video.pes}",
  )
  assert_true(l0.truncated)
  assert_true(ps_video_ready(l0))
  assert_eq(
    ps_report(container=MpegPs, file_size=f.length().to_int64(), l0).tracks.length(),
    1,
  )
  let fe = wlv_file(end=true)
  let l1 = ps_layout_default()
  ps_walk(wl_mem(fe), fe.length().to_int64(), b"", l1, wl_budget(100000L))
  assert_true(l1.ended_clean)
  assert_false(l1.truncated)
  assert_true(ps_video_ready(l1))
  // 预算恰好覆盖到 0xE0 包结束（填充包读不到）：已得尺寸但 budget_out → 不出轨
  let head = wl_pack() +
    wl_sys() +
    wlv_pes_e0(wlv_seq() + wl_hex("000001B800080040"))
  let fb = head + wl_padding(10)
  let l2 = ps_layout_default()
  ps_walk(
    wl_mem(fb),
    fb.length().to_int64(),
    b"",
    l2,
    wl_budget(head.length().to_int64()),
  )
  assert_true(l2.budget_out)
  assert_false(l2.ended_clean)
  assert_false(ps_video_ready(l2))
  assert_eq(l2.video.state, 1)
  let cut = f[0:f.length() - 10].to_owned()
  let l3 = ps_layout_default()
  ps_walk(wl_mem(cut), cut.length().to_int64(), b"", l3, wl_budget(100000L))
  assert_true(l3.truncated)
  assert_false(l3.ended_clean)
  assert_false(ps_video_ready(l3))
}

///|
async test "wlv ps_video_ready：见过 PSM（psm_seen）或 capped → 不生效；多视频流 ID → ambiguous" {
  let l = ps_layout_default()
  l.video.state = 1
  l.video.width = 320
  l.video.height = 240
  l.ended_clean = true
  assert_true(ps_video_ready(l))
  l.psm_seen = true
  assert_false(ps_video_ready(l))
  l.psm_seen = false
  l.capped = true
  assert_false(ps_video_ready(l))
  l.capped = false
  l.bad_pes = 1L
  assert_false(ps_video_ready(l))
  // 两条视频流
  let f = wl_pack() +
    wl_sys() +
    wlv_pes_e0(wlv_seq()) +
    wl_hex("000001E1000A800000" + "00000100000FFFF8") +
    wl_padding(5)
  let l2 = ps_layout_default()
  ps_walk(wl_mem(f), f.length().to_int64(), b"", l2, wl_budget(100000L))
  assert_eq((l2.video.state, l2.video.others), (2, 1L))
  assert_eq(l2.video.reject, Some("ambiguous_video_streams"))
  assert_false(ps_video_ready(l2))
}

///|
async test "wlv 读量：序列头在首包就齐 → 不额外发读请求（video.extra_reads 0）；读请求数与无序列头文件相同" {
  let f = wlv_file()
  let rd = wl_mem(f)
  let l = ps_layout_default()
  ps_walk(rd, f.length().to_int64(), b"", l, wl_budget(100000L))
  assert_eq((l.video.state, l.video.extra_reads, l.video.pes), (1, 0, 1L))
  let f2 = wl_pack() +
    wl_sys() +
    wlv_pes_e0(wl_hex("00000100000FFFF800000000")) +
    wl_padding(10)
  let rd2 = wl_mem(f2)
  let l2 = ps_layout_default()
  ps_walk(rd2, f2.length().to_int64(), b"", l2, wl_budget(100000L))
  assert_eq(l.reads, l2.reads)
  assert_eq(l2.video.reject, Some("no_sequence_header"))
}

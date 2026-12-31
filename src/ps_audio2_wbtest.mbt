///|
// ps_audio2 白盒：取证读量的三道上限（本地 ps_audio_cap、走包 + 取证合计的 ps_max_reads / ps_max_bytes、ProbeBudget）各自「恰够 / 差 1 / 已满」，
// 以及短读 / 越界 / 本地上限的拒绝原因；layout 的 reads / bytes / capped / budget_out 不被触碰。夹具沿用 ps_audio_wbtest 的 wla_*。

///|
/// 两个单帧 0xBD 包所在的文件与它们的记录（pos / len），走包完整标志由测试直接置位（verify 前提）
fn w2_two_packets() -> (Bytes, Int64, Int64, Int32) {
  let head = wl_pack() + wl_sys() + wla_pes_video()
  let a1 = wla_pes_bd(wla_frame(), 1, 1)
  let a2 = wla_pes_bd(wla_frame(), 1, 1)
  let f = head + a1 + a2 + wl_padding(10)
  (
    f,
    head.length().to_int64(),
    (head.length() + a1.length()).to_int64(),
    a1.length() - 6,
  )
}

///|
/// 造一个「走包完整、记了两包」的 layout，并设定走包已用的 reads / bytes
fn w2_layout(
  pos1 : Int64,
  pos2 : Int64,
  len : Int32,
  used_reads~ : Int32 = 7,
  used_bytes~ : Int64 = 4096L,
) -> PsLayout {
  let l = ps_layout_default()
  ps_audio_note(l, pos1, len, 0, 0)
  ps_audio_note(l, pos2, len, 0, 0)
  l.ended_clean = true
  l.reads = used_reads
  l.bytes = used_bytes
  l
}

///|
async test "wl ps_audio2 ps_max_reads 恰够 / 差 1 / 已满：取证 4 读（2 前缀 + 2 帧头）——恰够 → 已证 4 读；差 1 → 第 4 读不发、rejected ps_reads（3 读，pes 2）；已满 → 第 1 读不发、rejected ps_reads（0 读，pes 1）；layout.reads 不变、无 capped / budget_out" {
  let (f, pos1, pos2, len) = w2_two_packets()
  let size = f.length().to_int64()
  // 恰够
  let l1 = w2_layout(pos1, pos2, len, used_reads=ps_max_reads - 4)
  ps_audio_verify(wl_mem(f), size, l1, wl_budget(1000000L))
  assert_eq((l1.audio.state, l1.audio.reads, l1.audio.frames), (1, 4, 2L))
  assert_eq(l1.reads, ps_max_reads - 4)
  assert_false(l1.capped || l1.budget_out)
  // 差 1
  let l2 = w2_layout(pos1, pos2, len, used_reads=ps_max_reads - 3)
  ps_audio_verify(wl_mem(f), size, l2, wl_budget(1000000L))
  assert_eq(
    (l2.audio.state, l2.audio.reject, l2.audio.at, l2.audio.reads),
    (2, Some("ps_reads"), 2L, 3),
  )
  assert_eq(l2.reads, ps_max_reads - 3)
  assert_false(l2.capped || l2.budget_out)
  assert_false(ps_audio_ready(l2))
  // 已满
  let l3 = w2_layout(pos1, pos2, len, used_reads=ps_max_reads)
  ps_audio_verify(wl_mem(f), size, l3, wl_budget(1000000L))
  assert_eq(
    (l3.audio.state, l3.audio.reject, l3.audio.at, l3.audio.reads),
    (2, Some("ps_reads"), 1L, 0),
  )
  assert_eq(l3.reads, ps_max_reads)
}

///|
async test "wl ps_audio2 ps_max_bytes 恰够 / 差 1 / 已满：取证 24 字节（2 × 4 + 2 × 8）——恰够 → 已证；差 1 字节 → 第 4 读不发、rejected ps_bytes（3 读 16 字节，pes 2）；已满 → rejected ps_bytes（0 读）；layout.bytes 不变" {
  let (f, pos1, pos2, len) = w2_two_packets()
  let size = f.length().to_int64()
  let l1 = w2_layout(pos1, pos2, len, used_bytes=ps_max_bytes - 24L)
  ps_audio_verify(wl_mem(f), size, l1, wl_budget(1000000L))
  assert_eq((l1.audio.state, l1.audio.read_bytes), (1, 24L))
  assert_eq(l1.bytes, ps_max_bytes - 24L)
  let l2 = w2_layout(pos1, pos2, len, used_bytes=ps_max_bytes - 23L)
  ps_audio_verify(wl_mem(f), size, l2, wl_budget(1000000L))
  assert_eq(
    (
      l2.audio.state,
      l2.audio.reject,
      l2.audio.at,
      l2.audio.reads,
      l2.audio.read_bytes,
    ),
    (2, Some("ps_bytes"), 2L, 3, 16L),
  )
  assert_eq(l2.bytes, ps_max_bytes - 23L)
  let l3 = w2_layout(pos1, pos2, len, used_bytes=ps_max_bytes)
  ps_audio_verify(wl_mem(f), size, l3, wl_budget(1000000L))
  assert_eq(
    (l3.audio.state, l3.audio.reject, l3.audio.at, l3.audio.reads),
    (2, Some("ps_bytes"), 1L, 0),
  )
}

///|
/// 「短读」Reader：声明长度比数据多（size 由测试给），读超出数据的部分只回能给的、不抛
struct W2Short {
  data : Bytes
}

///|
impl Reader for W2Short with fn length(self : W2Short) -> Int64 raise ReaderError {
  self.data.length().to_int64() + 100L
}

///|
impl Reader for W2Short with fn read(self : W2Short, at~ : Int64, len~ : Int32) -> Bytes raise ReaderError {
  let total = self.data.length().to_int64()
  if at >= total {
    return b""
  }
  let end = if at + len.to_int64() > total {
    total
  } else {
    at + len.to_int64()
  }
  self.data[at.to_int():end.to_int()].to_owned()
}

///|
async test "wl ps_audio2 短读 / 越界 / 本地上限：记录位置在声明 size 内但 Reader 没数据 → rejected incomplete（1 读 0 字节）；位置越 size → out_of_range（0 读）；本地上限已满 → audio_cap（0 读）" {
  let f = wla_file(0)
  let data_len = f.length().to_int64()
  // 短读：包记录在数据末尾前 2 字节，前缀落在数据之外 → 读发出去但回空
  let l1 = ps_layout_default()
  ps_audio_note(l1, data_len - 2L, 20, 0, 0)
  l1.ended_clean = true
  ps_audio_verify(
    W2Short::{ data: f, },
    data_len + 100L,
    l1,
    wl_budget(1000000L),
  )
  assert_eq(
    (
      l1.audio.state,
      l1.audio.reject,
      l1.audio.at,
      l1.audio.reads,
      l1.audio.read_bytes,
    ),
    (2, Some("incomplete"), 1L, 1, 0L),
  )
  // 越界：size = 数据长度 → 前缀位置越 size，读不发
  let l2 = ps_layout_default()
  ps_audio_note(l2, data_len - 2L, 20, 0, 0)
  l2.ended_clean = true
  ps_audio_verify(wl_mem(f), data_len, l2, wl_budget(1000000L))
  assert_eq(
    (l2.audio.state, l2.audio.reject, l2.audio.reads),
    (2, Some("out_of_range"), 0),
  )
  // 本地上限：读字节已到 ps_audio_cap
  let (f3, pos1, pos2, len) = w2_two_packets()
  let l3 = w2_layout(pos1, pos2, len)
  l3.audio.read_bytes = ps_audio_cap
  ps_audio_verify(wl_mem(f3), f3.length().to_int64(), l3, wl_budget(1000000L))
  assert_eq(
    (l3.audio.state, l3.audio.reject, l3.audio.reads),
    (2, Some("audio_cap"), 0),
  )
}

///|
async test "wl ps_audio2 半截帧头起始包：帧头跨 3 包（3 + 1 + 4），补齐时坏同步 → bad_frame at 1（起始包）、at 1；前缀错在续包 → 本包 pes 2" {
  // 用黑盒同款尺寸手排：音频 771 / 1 / 764（帧 0 整 + 帧 1 头 3 字节 | 1 字节 | 4 字节 + 帧 1 体 760）
  let frame = wla_frame()
  let f3 = frame + frame
  let a0 = f3[0:771].to_owned()
  let a1 = f3[771:772].to_owned()
  let a2 = f3[772:1536].to_owned()
  let p0 = Bytes::from_array([(0x80).to_byte(), 2, 0x00, 0x01])
  let p1 = Bytes::from_array([(0x80).to_byte(), 0, 0x00, 0x02])
  let p2 = Bytes::from_array([(0x80).to_byte(), 0, 0x02, 0xFD])
  let head = wl_pack() + wl_sys() + wla_pes_video()
  let packets = wla_pes_bd_prefix(p0, a0) +
    wla_pes_bd_prefix(p1, a1) +
    wla_pes_bd_prefix(p2, a2) +
    wl_padding(10)
  let f = head + packets
  let rd = wl_mem(f)
  let l = ps_layout_default()
  ps_walk(rd, f.length().to_int64(), b"", l, wl_budget(1000000L))
  assert_eq((l.audio.state, l.audio.frames, l.audio.reads), (1, 2L, 7))
  // 坏同步：帧 1 头首字节在包 0 的最后 3 字节里（流偏移 768）→ 改坏
  let bad0 = a0[0:768].to_owned() + b"\x0C" + a0[769:].to_owned()
  let fbad = head +
    wla_pes_bd_prefix(p0, bad0) +
    wla_pes_bd_prefix(p1, a1) +
    wla_pes_bd_prefix(p2, a2) +
    wl_padding(10)
  let lb = ps_layout_default()
  ps_walk(wl_mem(fbad), fbad.length().to_int64(), b"", lb, wl_budget(1000000L))
  assert_eq(
    (lb.audio.state, lb.audio.reject, lb.audio.at, lb.audio.pend_at),
    (2, Some("bad_frame"), 1L, 1L),
  )
  // 续包（包 1）前缀错 → 本包
  let p1bad = Bytes::from_array([(0x80).to_byte(), 0, 0x00, 0x03])
  let fpfx = head +
    wla_pes_bd_prefix(p0, a0) +
    wla_pes_bd_prefix(p1bad, a1) +
    wla_pes_bd_prefix(p2, a2) +
    wl_padding(10)
  let lp = ps_layout_default()
  ps_walk(wl_mem(fpfx), fpfx.length().to_int64(), b"", lp, wl_budget(1000000L))
  assert_eq(
    (lp.audio.state, lp.audio.reject, lp.audio.at),
    (2, Some("prefix_offset"), 2L),
  )
}

///|
/// 0xBD PES（无时间戳头 80 00 00 + 给定前缀 + 音频数据）
fn wla_pes_bd_prefix(prefix : Bytes, chunk : Bytes) -> Bytes {
  let body = wl_hex("800000") + prefix + chunk
  wl_hex("000001BD") +
  Bytes::from_array([
    (body.length() >> 8).to_byte(),
    (body.length() & 0xFF).to_byte(),
  ]) +
  body
}

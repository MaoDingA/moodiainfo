///|
// ps_audio1 白盒：两段式的预算与边界——取证读不经 ps_ensure、不碰全局标志；预算恰够走包时只放弃音轨；短读 / 越界 / 上限各自拒绝。
// 夹具：wl_pack / wl_sys / wl_mem / wl_budget 来自 ps_limits_wbtest。

///|
/// 一帧 AC-3（768 B）+ 「1 帧」前缀的 0xBD PES（无时间戳头）
fn wla_pes_bd(frame : Bytes, fc : Int32, off : Int32) -> Bytes {
  let body = wl_hex("800000") +
    Bytes::from_array([
      (0x80).to_byte(),
      fc.to_byte(),
      (off >> 8).to_byte(),
      (off & 0xFF).to_byte(),
    ]) +
    frame
  wl_hex("000001BD") +
  Bytes::from_array([
    (body.length() >> 8).to_byte(),
    (body.length() & 0xFF).to_byte(),
  ]) +
  body
}

///|
/// 视频 PES（序列头 + 扩展，PTS+DTS 头 10 字节）
fn wla_pes_video() -> Bytes {
  let body = wl_hex("80C00A31000100011100010001") +
    wl_hex("000001B31400F023FFFFE118") +
    wl_hex("000001B5148A00010000") +
    wl_hex("000001B800080040")
  wl_hex("000001E0") +
  Bytes::from_array([
    (body.length() >> 8).to_byte(),
    (body.length() & 0xFF).to_byte(),
  ]) +
  body
}

///|
/// 一帧
fn wla_frame() -> Bytes {
  wl_hex("0B77FB79144043E1") + Bytes::make(760, 0x00)
}

///|
/// 文件：pack + 系统头 + 视频 + N 个单帧音频包 + 填充 10；无终止码
fn wla_file(n_audio : Int32) -> Bytes {
  let mut f = wl_pack() + wl_sys() + wla_pes_video()
  for _ in 0..<n_audio {
    f = f + wla_pes_bd(wla_frame(), 1, 1)
  }
  f + wl_padding(10)
}

///|
async test "wl ps_audio 预算恰够走包：走包窗读用完后预算为 0 → 取证一个字节都读不到 → rejected audio_budget；视频照出、无 budget_out / capped / truncated、layout.reads 只含走包读" {
  // 两个单帧音频包（2 帧才够「多帧连续」）
  let f = wla_file(2)
  // 先用大预算量出走包实际读量
  let probe_l = ps_layout_default()
  ps_walk(wl_mem(f), f.length().to_int64(), b"", probe_l, wl_budget(1000000L))
  let walk_bytes = probe_l.bytes
  assert_true(probe_l.ended_clean)
  assert_eq(probe_l.audio.state, 1)
  let rd = wl_mem(f)
  let l = ps_layout_default()
  ps_walk(rd, f.length().to_int64(), b"", l, wl_budget(walk_bytes))
  assert_eq(
    l.reads,
    probe_l.reads,
    msg="走包读次数应与大预算时相同",
  )
  assert_true(l.ended_clean)
  // truncated 是「无终止码」的原口径（大预算那次也记），不是音频取证造成的；budget_out / capped 都不许出现
  assert_false(l.budget_out || l.capped)
  assert_eq(l.truncated, probe_l.truncated)
  assert_true(ps_video_ready(l))
  assert_eq(l.video.width, 320)
  assert_false(ps_audio_ready(l))
  assert_eq(
    (l.audio.state, l.audio.reject, l.audio.at),
    (2, Some("audio_budget"), 1L),
  )
  assert_eq((l.audio.reads, l.audio.read_bytes), (0, 0L))
  let r = ps_report(container=MpegPs, file_size=f.length().to_int64(), l)
  assert_eq(r.tracks.length(), 1)
}

///|
async test "wl ps_audio 短读：记录的位置在声明 size 内但 Reader 没有那么多字节 → rejected incomplete（只放弃音轨）；越界读回空" {
  let f = wla_file(1)
  let rd = wl_mem(f)
  let l = ps_layout_default()
  // size 比真实数据多 100：走包本身仍在真实数据内完成（最后的填充包之后 ps_ensure 读 4 字节回短 → ended_clean 的 pos == size 不成立）
  ps_walk(rd, f.length().to_int64() + 100L, b"", l, wl_budget(1000000L))
  // 这种情形走包不完整 → walk_incomplete；再单独验「位置越界 / 超本地上限回空」
  assert_false(ps_audio_ready(l))
  assert_eq(l.audio.reject, Some("walk_incomplete"))
  let l2 = ps_layout_default()
  ps_audio_note(l2, 0L, 20, 0, 0)
  let a = l2.audio
  ps_audio_verify(wl_mem(f), 8L, l2, wl_budget(1000L))
  // ended_clean 为假 → walk_incomplete（verify 先核走包完整）
  assert_eq(a.reject, Some("walk_incomplete"))
  // 直接核 ps_audio_read 的两个回空条件
  let l3 = ps_layout_default()
  let a3 = l3.audio
  let out1 = ps_audio_read(wl_mem(f), 4L, 0L, 8, wl_budget(1000L), a3)
  assert_eq((out1.length(), a3.reads), (0, 0))
  a3.read_bytes = ps_audio_cap
  let out2 = ps_audio_read(
    wl_mem(f),
    f.length().to_int64(),
    0L,
    8,
    wl_budget(1000L),
    a3,
  )
  assert_eq((out2.length(), a3.reads), (0, 0))
}

///|
async test "wl ps_audio_note 上限：第 ps_audio_pes_max + 1 个包 → audio_budget at pes 4097，记录表长度恰为上限；估算字节超 ps_audio_cap → audio_budget" {
  let l = ps_layout_default()
  let n = ps_audio_pes_max.to_int()
  for i in 0..<n {
    ps_audio_note(l, i.to_int64(), 20, 0, 0)
  }
  assert_eq(l.audio.state, 0)
  assert_eq(l.audio.pkts.length(), n)
  ps_audio_note(l, 100000L, 20, 0, 0)
  assert_eq(
    (l.audio.state, l.audio.reject, l.audio.at),
    (2, Some("audio_budget"), ps_audio_pes_max + 1L),
  )
  assert_eq(l.audio.pkts.length(), n)
  let l2 = ps_layout_default()
  // 每包音频 2996 字节（负载 3003）：第 350 包后估算字节 1048600 > 1 MiB → 第 350 包拒
  let m = 360
  for i in 0..<m {
    ps_audio_note(l2, i.to_int64() * 4000L, 3003, 0, 0)
  }
  assert_eq(
    (l2.audio.state, l2.audio.reject, l2.audio.at),
    (2, Some("audio_budget"), 350L),
  )
  assert_true(l2.audio.bytes <= ps_audio_cap)
  assert_eq(l2.audio.pkts.length(), 349)
}

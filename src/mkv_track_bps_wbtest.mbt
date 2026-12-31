///|
// mkv_track_bps1 白盒（纯函数层）：mkv_track_bps_targets / mkv_bps_parse / mkv_uid64。
// 白盒看不到黑盒夹具（4021），端到端装配由黑盒 mkv_track_bps_test 覆盖；这里只测三个纯函数。
// 自建最小编码器 tw_*（只用于拼 Targets 体给 mkv_track_bps_targets）。

///|
fn tw_u(v : Int64) -> Bytes {
  let mut shift = 56
  let mut width = 8
  while shift > 0 && v >> shift == 0L {
    shift = shift - 8
    width = width - 1
  }
  Bytes::makei(width, fn(k) { ((v >> (8 * (width - 1 - k))) & 0xFFL).to_byte() })
}

///|
/// 只支持 1–2 字节 ID（0x63C5 / 0x68CA / 0x63C4 都在 2 字节区），体长 < 127（size 1 字节带 marker 0x80）。
fn tw_el(id : Int32, body : Bytes) -> Bytes {
  let hi = (id >> 8).to_byte()
  let lo = (id & 0xFF).to_byte()
  Bytes::from_array([hi, lo, (0x80 | body.length()).to_byte()]) + body
}

///|
fn tw_tuid(uid : Int64) -> Bytes {
  tw_el(0x63C5, tw_u(uid))
}

///|
test "wb：mkv_track_bps_targets（恰一个非零 UID + 省略/50/30 → Some；全轨/双 UID/60/章节 → None）" {
  let uid = 0x1122334455667788L
  let tgt = tw_tuid(uid) + tw_el(0x68CA, tw_u(30L))
  assert_eq(mkv_track_bps_targets(tgt, 0, tgt.length()), Some(uid))
  let tgt_omit = tw_tuid(uid)
  assert_eq(mkv_track_bps_targets(tgt_omit, 0, tgt_omit.length()), Some(uid))
  let tgt50 = tw_tuid(uid) + tw_el(0x68CA, tw_u(50L))
  assert_eq(mkv_track_bps_targets(tgt50, 0, tgt50.length()), Some(uid))
  let tgt0 = tw_tuid(0L)
  assert_eq(mkv_track_bps_targets(tgt0, 0, tgt0.length()), None)
  let tgt2 = tw_tuid(uid) + tw_tuid(uid + 1L)
  assert_eq(mkv_track_bps_targets(tgt2, 0, tgt2.length()), None)
  let tgt60 = tw_tuid(uid) + tw_el(0x68CA, tw_u(60L))
  assert_eq(mkv_track_bps_targets(tgt60, 0, tgt60.length()), None)
  let tgt_ch = tw_tuid(uid) + tw_el(0x63C4, tw_u(7L))
  assert_eq(mkv_track_bps_targets(tgt_ch, 0, tgt_ch.length()), None)
  let big = -1671184679041055998L
  let tgt_big = tw_tuid(big)
  assert_eq(mkv_track_bps_targets(tgt_big, 0, tgt_big.length()), Some(big))
  // 其它 UID 显式 0 不阻
  let tgt_z = tw_tuid(uid) + tw_el(0x63C4, tw_u(0L))
  assert_eq(mkv_track_bps_targets(tgt_z, 0, tgt_z.length()), Some(uid))
}

///|
test "wb：mkv_bps_parse 正十进制（可一个 .，小数非 0 不填，溢出不填）" {
  assert_eq(mkv_bps_parse("1000"), Some(1000L))
  assert_eq(mkv_bps_parse("9007199254740993"), Some(9007199254740993L))
  assert_eq(mkv_bps_parse("24000000.000"), Some(24000000L))
  assert_eq(mkv_bps_parse("24000000.5"), None)
  assert_eq(mkv_bps_parse("0"), None)
  assert_eq(mkv_bps_parse("9223372036854775808"), None)
  assert_eq(mkv_bps_parse("9223372036854775807"), Some(9223372036854775807L))
  assert_eq(mkv_bps_parse("0007"), Some(7L))
  assert_eq(mkv_bps_parse("1,234"), None)
  assert_eq(mkv_bps_parse("1e3"), None)
  assert_eq(mkv_bps_parse("5."), None)
  assert_eq(mkv_bps_parse(".5"), None)
  assert_eq(mkv_bps_parse(""), None)
  assert_eq(mkv_bps_parse("-5"), None)
  assert_eq(mkv_bps_parse("+7"), None)
  assert_eq(mkv_bps_parse(" 123"), None)
  assert_eq(mkv_bps_parse("1.2.3"), None)
  assert_eq(mkv_bps_parse("0x10"), None)
}

///|
test "wb：mkv_uid64 全宽按位存（≥ 2^63 不过 mkv_uint）" {
  let b8 = Bytes::from_array([0xE8, 0x77, 0x66, 0x55, 0x44, 0x33, 0x22, 0x11])
  assert_eq(mkv_uint(b8, 0, 8), None)
  // UInt64 16750969855430304273 = 0xE877665544332211 → Int64 位存 −1695774218279247343
  assert_eq(mkv_uid64(b8, 0, 8), Some(-1695774218279247343L))
  let b4 = Bytes::from_array([0x00, 0x00, 0x30, 0x39])
  assert_eq(mkv_uid64(b4, 0, 4), Some(12345L))
  assert_eq(mkv_uid64(b4, 0, 0), None)
  assert_eq(mkv_uid64(b4, 0, 9), None)
  let b1 = Bytes::from_array([0x01])
  assert_eq(mkv_uid64(b1, 0, 1), Some(1L))
}

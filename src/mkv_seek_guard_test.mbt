///|
// SeekHead 索引边界（mkv_seek_guard1）：黑盒，只用公开 probe + JSON + 公开字段；编码器复用 a_* 与 at_track。
// 依据 RFC 9559（只读）：§5.1.1 SeekHead 0x114D9B74（maxOccurs 2）；§5.1.1.1 Seek 0x4DBB；§5.1.1.1.1 SeekID 0x53AB
// binary **length: 4**、minOccurs 1/1；§5.1.1.1.2 SeekPosition 0x53AC uinteger 1/1 = §16 Segment Position（相对段数据起点）。
// 口径：SeekID 只认完整且恰好 4 字节（短体不借相邻元素字节、超长前缀不采信）；SeekPosition 只认完整；两项都有效才记。
// 坏条目不得触发目标读取、不伪造标题 / 轨道；完整条目可命中。
// 文件布局：SeekHead → 未知尺寸 Cluster（线性走读在它这里保守停止）→ Info(Title REAL) → Tracks：后面的元素只能靠 SeekHead 到达。

///|
let sk_info_id : Bytes = b"\x15\x49\xA9\x66"

///|
let sk_tracks_id : Bytes = b"\x16\x54\xAE\x6B"

///|
/// 未知尺寸的 Cluster（ID 4 + 尺寸全 1 的 8 字节）。
let sk_cluster_unknown : Bytes = b"\x1F\x43\xB6\x75\x01\xFF\xFF\xFF\xFF\xFF\xFF\xFF"

///|
fn sk_seekhead(entries : Bytes) -> Bytes {
  a_el(0x114D9B74, entries)
}

///|
/// 一条完整 Seek：SeekID 体 + SeekPosition（Int64 → 最短 vint）。
fn sk_seek(id_body : Bytes, pos : Int64) -> Bytes {
  a_el(0x4DBB, a_el(0x53AB, id_body) + a_el(0x53AC, a_u(pos)))
}

///|
/// 截断 / 超界的子元素：ID + 声明尺寸 + 现有体（调用方保证 declared ≠ 体长）。
fn sk_raw(id : Int32, declared~ : Int64, body : Bytes) -> Bytes {
  a_id(id) + a_size(declared) + body
}

///|
fn sk_info() -> Bytes {
  a_info(a_el(0x7BA9, b"REAL") + a_el(0x2AD7B1, a_u(1000000L)))
}

///|
fn sk_tracks() -> Bytes {
  a_el(0x1654AE6B, at_track(1L, b"A_AC3", b""))
}

///|
async fn sk_probe(seekhead_entries : Bytes) -> @moodiainfo.Report {
  let file = a_file(
    sk_seekhead(seekhead_entries) + sk_cluster_unknown + sk_info() + sk_tracks(),
  )
  @moodiainfo.probe(@moodiainfo.memory_reader(file))
}

///|
/// (标题是否 REAL、轨数)。
fn sk_hit(r : @moodiainfo.Report) -> (Bool, Int32) {
  let mut title = false
  for t in r.tags {
    if t.key == "Title" && t.value == "REAL" {
      title = true
    }
  }
  (title, r.tracks.length())
}

///|
/// 两遍回填：先用占位位置（0，1 字节）量出 SeekHead 总长，得到 Info / Tracks 的 Segment Position，再重建条目。
/// 位置 < 128 时 vint 仍是 1 字节，总长不变。返回 (entries, info_pos, tracks_pos)。
fn sk_build(build : (Int64, Int64) -> Bytes) -> (Bytes, Int64, Int64) {
  let probe = build(0L, 0L)
  let info_pos = sk_seekhead(probe).length().to_int64() + 12L
  let tracks_pos = info_pos + sk_info().length().to_int64()
  (build(info_pos, tracks_pos), info_pos, tracks_pos)
}

///|
async test "seek 完整条目可命中：Seek(Info ID, Info 位置) → 标题 REAL、1 轨；没有条目 → 线性被未知尺寸 Cluster 堵住：无标题、无轨" {
  let (entries, _, _) = sk_build(fn(ip, _) { sk_seek(sk_info_id, ip) })
  let r = sk_probe(entries)
  assert_eq(sk_hit(r), (true, 1))
  let j = r.to_json_string(indent=0)
  assert_eq(j.contains("\"key\":\"Title\",\"value\":\"REAL\""), true, msg=j)
  let none = sk_probe(b"")
  assert_eq(sk_hit(none), (false, 0))
}

///|
async test "seek SeekID 短体借邻字节：Seek = [SeekPosition][SeekID 声明 4 只写 15 49 A9]（在 Seek 末尾），Seek 后面紧跟 ID 为 0x66 的填充元素 → 原底借 0x66 拼成 Info ID 命中；修复后不采信：无标题、无轨" {
  // 初版把截断 SeekID 放在 SeekPosition 前面：那样借到的是 Seek 内下一个兄弟的 ID 字节 0x53（拼成 0x1549A953，不是 Info），
  // 原底也不命中——证明不了借邻字节。改成放 Seek 末尾，借到的才是 Seek 外的 0x66。
  let (entries, _, _) = sk_build(fn(ip, _) {
    a_el(
      0x4DBB,
      a_el(0x53AC, a_u(ip)) + sk_raw(0x53AB, declared=4L, b"\x15\x49\xA9"),
    ) +
    b"\x66\x81\x00"
  })
  let r = sk_probe(entries)
  assert_eq(sk_hit(r), (false, 0))
}

///|
async test "seek SeekID 声明超界（Seek 末尾只剩 15 49 A9，无邻字节可借）→ 不采信：无标题、无轨" {
  let (entries, _, _) = sk_build(fn(ip, _) {
    a_el(
      0x4DBB,
      a_el(0x53AC, a_u(ip)) + sk_raw(0x53AB, declared=4L, b"\x15\x49\xA9"),
    )
  })
  let r = sk_probe(entries)
  assert_eq(sk_hit(r), (false, 0))
}

///|
async test "seek SeekID 超长合法前缀：体 8 字节（Info ID + 4 个 00）→ 规范 length 4，不采信：无标题、无轨" {
  let (entries, _, _) = sk_build(fn(ip, _) {
    sk_seek(sk_info_id + b"\x00\x00\x00\x00", ip)
  })
  let r = sk_probe(entries)
  assert_eq(sk_hit(r), (false, 0))
}

///|
async test "seek SeekPosition 残数指向真实区域：SeekID 完整、SeekPosition 声明 2 只写 Info 位置的低字节（位置 < 128）→ 原底当偏移命中；修复后不采信" {
  let (_, ip, _) = sk_build(fn(_, _) {
    a_el(
      0x4DBB,
      a_el(0x53AB, sk_info_id) + sk_raw(0x53AC, declared=2L, b"\x00"),
    )
  })
  assert_true(ip < 128L)
  // 用回填后的真实位置重造一次（占位时量的是同样长度）
  let entries2 = a_el(
    0x4DBB,
    a_el(0x53AB, sk_info_id) + sk_raw(0x53AC, declared=2L, a_u(ip)),
  )
  let r = sk_probe(entries2)
  assert_eq(sk_hit(r), (false, 0))
}

///|
async test "seek Seek 元素声明超父界但两项已满 → 照记：命中（初版量位置时只量了子字段没包 Seek，少 3 字节——夹具错）" {
  let (normal, _, _) = sk_build(fn(ip, _) {
    a_el(0x4DBB, a_el(0x53AB, sk_info_id) + a_el(0x53AC, a_u(ip)))
  })
  // Seek 元素：2 字节 ID + 1 字节尺寸；把尺寸字节（下标 2）+5，总长不变、位置不变（初版改了下标 1，把 ID 改坏了）
  let entries = Bytes::makei(normal.length(), fn(i) {
    if i == 2 {
      (normal[2].to_int() + 5).to_byte()
    } else {
      normal[i]
    }
  })
  let r = sk_probe(entries)
  assert_eq(sk_hit(r), (true, 1))
}

///|
async test "seek 相邻合法：坏条目（SeekID 超长）在前、完整条目在后 → 完整的照命中" {
  let (entries, _, _) = sk_build(fn(ip, _) {
    sk_seek(sk_info_id + b"\x00\x00\x00\x00", 0L) + sk_seek(sk_info_id, ip)
  })
  let r = sk_probe(entries)
  assert_eq(sk_hit(r), (true, 1))
}

///|
async test "seek 零偏移与大偏移：位置 0（指向 SeekHead 自己）与位置越出段尾（既有不跟）→ 都不伪造标题 / 轨道" {
  let r0 = sk_probe(sk_seek(sk_info_id, 0L))
  assert_eq(sk_hit(r0), (false, 0))
  let r1 = sk_probe(sk_seek(sk_info_id, 1000000L))
  assert_eq(sk_hit(r1), (false, 0))
}

///|
async test "seek 链式与重复：Seek(Info) + Seek(Tracks) → 标题 REAL、1 轨；同一目标两条 → 只命中一次（既有 visited 去重）" {
  let (entries, _, _) = sk_build(fn(ip, tp) {
    sk_seek(sk_info_id, ip) + sk_seek(sk_tracks_id, tp)
  })
  let r = sk_probe(entries)
  assert_eq(sk_hit(r), (true, 1))
  let (dup, _, _) = sk_build(fn(ip, _) {
    sk_seek(sk_info_id, ip) + sk_seek(sk_info_id, ip)
  })
  let rd = sk_probe(dup)
  assert_eq(sk_hit(rd), (true, 1))
}

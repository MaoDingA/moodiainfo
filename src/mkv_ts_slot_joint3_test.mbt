///|
// mkv_ts_slot_joint3 · 复核：K 的两处修复叠加仍有缺口——mkv_bps_discernible 遇空名 / TITLE 即返 false，跳过后续完整 BPS，
// 而正常路径（mkv_bps_simple）能识别任一完整 BPS。处置：外层不完整时直接复用 mkv_bps_simple，凡识别 BPS 都只否决不取值；
// 删 mkv_bps_discernible。
// 新增组合：完整父 Tag 有唯一 UID；坏 SimpleTag 外层长度多 1（必是父 Tag 末项），内部「空名+BPS」「TITLE+BPS」各两序；
// 旁边同 UID 另有正常 BPS 1000 → 均空。单独截断 TITLE / 空名+TITLE 不否决；Vorbis 已有值保持。
// 好坏物理两序：用两个各自完整的同 UID Tag；坏 SimpleTag 必须是自己父 Tag 的末项（否则越尾吃掉下一元素首字节——joint2 1b r5 即此错位，留作反例）。
// 夹具：ts_* / a_* / mkbt_* / td_* / tb_* / tj_* / tk_* 黑盒可见。

///|
async fn tl_probe(children : Bytes) -> @moodiainfo.Report {
  @moodiainfo.probe(@moodiainfo.memory_reader(ts_file(children)))
}

///|
fn tl_json(r : @moodiainfo.Report, i : Int32) -> String {
  r.tracks[i].to_json().stringify()
}

///|
/// 坏 SimpleTag（外层 0x67C8 声明长度 = 内部实际 + 1）——必须放在父 Tag 末项
fn tl_bad_outer(inner : Bytes) -> Bytes {
  Bytes::from_array([0x67, 0xC8, (0x80 | (inner.length() + 1)).to_byte()]) +
  inner
}

///|
/// 构造一个「父 Tag 末项是坏 SimpleTag」的 Tag 元素：Targets(uid) + prefix（合法 SimpleTag 串）+ 坏 SimpleTag
fn tl_tag_with_bad_tail(
  uid : Int64,
  prefix : Bytes,
  bad_inner : Bytes,
) -> Bytes {
  a_el(0x7373, a_el(0x63C0, ts_tuid(uid)) + prefix + tl_bad_outer(bad_inner))
}

///|
/// 读一个元素头（ID 1–2 字节、size 1 字节）：返 (id, body_start, body_end(夹到父末), ok)
fn tl_probe_head(data : Bytes, pos : Int32) -> (Int32, Int32, Int32, Bool)? {
  if pos + 2 > data.length() {
    return None
  }
  let b0 = data[pos].to_int()
  let one_byte = (b0 & 0x80) != 0
  let two_byte = (b0 & 0x40) != 0
  if !one_byte && !two_byte {
    return None
  }
  let (id, idw) = if one_byte {
    (b0 & 0x7F, 1)
  } else {
    if pos + 3 > data.length() {
      return None
    }
    (((b0 & 0x3F) << 8) | data[pos + 1].to_int(), 2)
  }
  let sz = data[pos + idw].to_int()
  let sz_ok = (sz & 0x80) != 0
  if !sz_ok {
    return None
  }
  let n = sz & 0x7F
  let bs = pos + idw + 1
  let declared_end = bs + n
  let be = if declared_end > data.length() {
    data.length()
  } else {
    declared_end
  }
  Some((id, bs, be, declared_end <= data.length()))
}

///|
/// 从字节反核：父 Tag 外层完整（长度声明 == 实际）；坏 SimpleTag 是最后一个直接子元素且其声明长度比实际多 1
fn tl_verify_structure(tag : Bytes) -> Bool {
  if tag.length() < 3 {
    return false
  }
  if tag[0].to_int() != 0x73 || tag[1].to_int() != 0x73 {
    return false
  }
  let size_vint = tag[2].to_int()
  let has_marker = (size_vint & 0x80) != 0
  if !has_marker {
    return false // 只支持 1 字节 size（本测试体都 < 128）
  }
  let body_len = size_vint & 0x7F
  if tag.length() != 3 + body_len {
    return false // 父外层完整
  }
  // 扫直接子元素到最后一个
  let mut pos = 3
  let mut last_bs = -1
  let mut last_ok = true
  let end = tag.length()
  while pos + 2 <= end {
    guard tl_probe_head(tag, pos) is Some((_id, bs, be, ok)) else {
      return false
    }
    last_bs = bs
    last_ok = ok
    pos = be
  }
  if pos != end {
    return false
  }
  // 最后一个是 SimpleTag 且 ok=false（越尾）：ID 2 字节 67 C08 在 bs-3..bs-2，size 在 bs-1
  let id1 = if last_bs >= 3 { tag[last_bs - 3].to_int() } else { -1 }
  let id2 = if last_bs >= 3 { tag[last_bs - 2].to_int() } else { -1 }
  last_bs >= 3 && id1 == 0x67 && id2 == 0xC8 && !last_ok
}

///|
async test "1）坏 SimpleTag 外层 +1（父 Tag 末项）：内部「空名+BPS」「TITLE+BPS」各两序 → 同 UID 另一正常 BPS 1000 → 均空；结构反核父外层完整 + 末项越尾" {
  let v = 11L
  let a = 22L
  let tracks = a_el(
    0x1654AE6B,
    ts_track(1L, v, 1L, b"V_VP9") + ts_track(2L, a, 2L, b"A_OPUS"),
  )
  let good_tag = ts_tag_el(
    targets=ts_tuid(v),
    simples=ts_simple(b"BPS", b"1000"),
  )
  // 坏 SimpleTag 内部四种
  let in_empty_bps = a_el(0x45A3, b"") +
    a_el(0x45A3, b"BPS") +
    a_el(0x4487, b"2000")
  let in_bps_empty = a_el(0x45A3, b"BPS") +
    a_el(0x45A3, b"") +
    a_el(0x4487, b"2000")
  let in_title_bps = a_el(0x45A3, b"TITLE") +
    a_el(0x45A3, b"BPS") +
    a_el(0x4487, b"2000")
  let in_bps_title = a_el(0x45A3, b"BPS") +
    a_el(0x45A3, b"TITLE") +
    a_el(0x4487, b"2000")
  let inners = [in_empty_bps, in_bps_empty, in_title_bps, in_bps_title]
  let names = ["空名+BPS", "BPS+空名", "TITLE+BPS", "BPS+TITLE"]
  for ci in 0..<inners.length() {
    let bad_tag = tl_tag_with_bad_tail(v, b"", inners[ci])
    // 结构反核：父外层完整、末项是越尾 SimpleTag
    assert_true(
      tl_verify_structure(bad_tag),
      msg="\{names[ci]}: 坏 Tag 结构不符",
    )
    // 好在前 / 坏在后
    let r1 = tl_probe(tracks + a_el(0x1254C367, good_tag + bad_tag))
    assert_true(
      tl_json(r1, 0).contains("\"bitrate\":null"),
      msg="\{names[ci]} 好前坏后: \{tl_json(r1, 0)}",
    )
    // 坏在前 / 好在后
    let r2 = tl_probe(tracks + a_el(0x1254C367, bad_tag + good_tag))
    assert_true(
      tl_json(r2, 0).contains("\"bitrate\":null"),
      msg="\{names[ci]} 坏前好后: \{tl_json(r2, 0)}",
    )
    // 只有坏
    let r3 = tl_probe(tracks + a_el(0x1254C367, bad_tag))
    assert_true(
      tl_json(r3, 0).contains("\"bitrate\":null"),
      msg="\{names[ci]} 仅坏: \{tl_json(r3, 0)}",
    )
  }
  // 坏 SimpleTag 与同一父 Tag 内的正常 BPS 并存（坏仍是末项）
  let bad_tag2 = tl_tag_with_bad_tail(
    v,
    ts_simple(b"BPS", b"1000"),
    in_empty_bps,
  )
  assert_true(tl_verify_structure(bad_tag2))
  let r4 = tl_probe(tracks + a_el(0x1254C367, bad_tag2))
  assert_true(
    tl_json(r4, 0).contains("\"bitrate\":null"),
    msg="同父好坏并存: \{tl_json(r4, 0)}",
  )
}

///|
async test "2）单独截断 TITLE / 空名+TITLE 不否决；Vorbis 已有值保持；独立合法不变" {
  let v = 11L
  let a = 22L
  let tracks = a_el(
    0x1654AE6B,
    ts_track(1L, v, 1L, b"V_VP9") + ts_track(2L, a, 2L, b"A_OPUS"),
  )
  let good_tag = ts_tag_el(
    targets=ts_tuid(v),
    simples=ts_simple(b"BPS", b"1000"),
  )
  // 截断 TITLE（无 BPS）→ 不否决
  let in_title = a_el(0x45A3, b"TITLE") + a_el(0x4487, b"x")
  let bad_title = tl_tag_with_bad_tail(v, b"", in_title)
  assert_true(tl_verify_structure(bad_title))
  let r1 = tl_probe(tracks + a_el(0x1254C367, good_tag + bad_title))
  assert_true(
    tl_json(r1, 0).contains("\"bitrate\":1000"),
    msg="截断 TITLE 不否决: \{tl_json(r1, 0)}",
  )
  // 空名 + TITLE（无 BPS）→ 不否决
  let in_empty_title = a_el(0x45A3, b"") +
    a_el(0x45A3, b"TITLE") +
    a_el(0x4487, b"x")
  let bad_empty_title = tl_tag_with_bad_tail(v, b"", in_empty_title)
  assert_true(tl_verify_structure(bad_empty_title))
  let r2 = tl_probe(tracks + a_el(0x1254C367, good_tag + bad_empty_title))
  assert_true(
    tl_json(r2, 0).contains("\"bitrate\":1000"),
    msg="空名+TITLE 不否决: \{tl_json(r2, 0)}",
  )
  // Vorbis
  let rv = tl_probe(
    a_el(
      0x1654AE6B,
      tb_vorbis_track(1L, v, 128000L) + ts_track(2L, a, 2L, b"A_OPUS"),
    ) +
    a_el(0x1254C367, good_tag),
  )
  assert_true(
    tl_json(rv, 0).contains("\"bitrate\":128000"),
    msg="Vorbis: \{tl_json(rv, 0)}",
  )
  // 独立合法
  let ri = tl_probe(
    tracks +
    a_el(
      0x1254C367,
      ts_tag_el(
        targets=ts_tuid(v),
        simples=ts_simple(b"BPS", b"1000") + ts_simple(b"TITLE", b"x"),
      ),
    ),
  )
  assert_true(
    tl_json(ri, 0).contains("\"bitrate\":1000"),
    msg="独立合法: \{tl_json(ri, 0)}",
  )
}

///|
async test "3）错位反例：坏 SimpleTag 不是父 Tag 末项（越尾吃掉下一元素首字节）→ 结构核不应通过；实际行为按结构（下一元素被吞）" {
  let v = 11L
  let a = 22L
  let tracks = a_el(
    0x1654AE6B,
    ts_track(1L, v, 1L, b"V_VP9") + ts_track(2L, a, 2L, b"A_OPUS"),
  )
  let good = ts_simple(b"BPS", b"1000")
  // 坏 SimpleTag（外层 +1）后面紧跟好 SimpleTag → 坏的 be 夹到父末，好吃掉首字节
  let in_bps = a_el(0x45A3, b"BPS") + a_el(0x4487, b"2000")
  let misplaced = a_el(
    0x7373,
    a_el(0x63C0, ts_tuid(v)) + tl_bad_outer(in_bps) + good,
  )
  // 结构反核：末项**不是**越尾 SimpleTag（好 SimpleTag 被吞成了坏 SimpleTag 体的尾巴）→ 不通过
  assert_false(
    tl_verify_structure(misplaced),
    msg="错位结构不应通过末项越尾核",
  )
  // 实际行为：坏 SimpleTag 内 BPS 名完整 → 否决 → null（不把被吞的好值当合法）
  let r = tl_probe(tracks + a_el(0x1254C367, misplaced))
  assert_true(
    tl_json(r, 0).contains("\"bitrate\":null"),
    msg="错位: \{tl_json(r, 0)}",
  )
}

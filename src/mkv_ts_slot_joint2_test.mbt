///|
// mkv_ts_slot_joint2 · 校核两条：
// ① mkv_bps_simple 对**首个 TagName 空体**直接 return None（跳过后面完整 BPS 名），反序却否决——不对称。
//    口径（03:38）：空体 TagName **计一次出现**、继续扫；后续完整 BPS 名 → 重复名 → 否决。两序都空。
//    空名 + 无关 TITLE（无 BPS）不否决；已读到完整 BPS 名但 SimpleTag 外层截断（:2092 的 && ok 让它不进 mkv_bps_simple）
//    → 按可辨 BPS 否决，先到的同 UID 好值不单独获信。保原读量 / 预算 / Vorbis / 独立合法标签。
// ② 第 3 测加强：三组各查 at/want/got 都不碰 Cluster 载荷；按真实头宽证两段完整头、体（含末字节）由返回区间覆盖，允许多次短读拼齐；
//    偏移从实际字节反推（不复制 tracks）；反核反序索引有效；加「仅返头」「缺末字节」反例。
// 夹具：ts_* / a_* / mkbt_* / td_* / tb_* / tj_*（joint1）黑盒可见。

///|
async fn tk_probe(children : Bytes) -> @moodiainfo.Report {
  @moodiainfo.probe(@moodiainfo.memory_reader(ts_file(children)))
}

///|
fn tk_json(r : @moodiainfo.Report, i : Int32) -> String {
  r.tracks[i].to_json().stringify()
}

///|
async test "1a）首个 TagName 空体 + 完整 BPS 名（两序）→ 空体计一次、完整 BPS 为重复 → 否决 → 同轨另一正常 BPS 也空；空名 + TITLE（无 BPS）不否决" {
  let v = 11L
  let a = 22L
  let tracks = a_el(
    0x1654AE6B,
    ts_track(1L, v, 1L, b"V_VP9") + ts_track(2L, a, 2L, b"A_OPUS"),
  )
  // 空名在前 + BPS 名 + 有效串
  let bad1 = a_el(
    0x67C8,
    a_el(0x45A3, b"") + a_el(0x45A3, b"BPS") + a_el(0x4487, b"1000"),
  )
  // BPS 名在前 + 空名 + 有效串
  let bad2 = a_el(
    0x67C8,
    a_el(0x45A3, b"BPS") + a_el(0x45A3, b"") + a_el(0x4487, b"1000"),
  )
  let mk : async (Bytes) -> @moodiainfo.Report = async fn(bad) {
    tk_probe(
      tracks +
      a_el(
        0x1254C367,
        ts_tag_el(targets=ts_tuid(v), simples=bad + ts_simple(b"BPS", b"1000")),
      ),
    )
  }
  let r1 = mk(bad1)
  assert_true(
    tk_json(r1, 0).contains("\"bitrate\":null"),
    msg="空名+BPS: \{tk_json(r1, 0)}",
  )
  let r2 = mk(bad2)
  assert_true(
    tk_json(r2, 0).contains("\"bitrate\":null"),
    msg="BPS+空名: \{tk_json(r2, 0)}",
  )
  // 空名 + 无关 TITLE（无任何 BPS 名）→ 与 BPS 无关 → 同轨正常 BPS 照填
  let r3 = tk_probe(
    tracks +
    a_el(
      0x1254C367,
      ts_tag_el(
        targets=ts_tuid(v),
        simples=a_el(
            0x67C8,
            a_el(0x45A3, b"") + a_el(0x45A3, b"TITLE") + a_el(0x4487, b"x"),
          ) +
          ts_simple(b"BPS", b"1000"),
      ),
    ),
  )
  assert_true(
    tk_json(r3, 0).contains("\"bitrate\":1000"),
    msg="空名+TITLE 不否决: \{tk_json(r3, 0)}",
  )
  // 只有空名 + TITLE、无 BPS → null（对照）
  let r4 = tk_probe(
    tracks +
    a_el(
      0x1254C367,
      ts_tag_el(
        targets=ts_tuid(v),
        simples=a_el(
          0x67C8,
          a_el(0x45A3, b"") + a_el(0x45A3, b"TITLE") + a_el(0x4487, b"x"),
        ),
      ),
    ),
  )
  assert_true(
    tk_json(r4, 0).contains("\"bitrate\":null"),
    msg="仅空名+TITLE: \{tk_json(r4, 0)}",
  )
}

///|
async test "1b）已读到完整 BPS 名但 SimpleTag 外层截断（mkv_child ok=false，:2092 不进 mkv_bps_simple）→ 按可辨 BPS 否决 → 先到好值不单独获信 → 空；恰好 → 两值冲突空；单独恰好 → 填" {
  let v = 11L
  let a = 22L
  let tracks = a_el(
    0x1654AE6B,
    ts_track(1L, v, 1L, b"V_VP9") + ts_track(2L, a, 2L, b"A_OPUS"),
  )
  // 坏 SimpleTag：外层 0x67C8 声明长度比实际多 1（mkv_child 把 be 夹到父末 → ok=false）
  let inner = a_el(0x45A3, b"BPS") + a_el(0x4487, b"2000")
  let n = inner.length()
  let bad_outer = Bytes::from_array([0x67, 0xC8, (0x80 | (n + 1)).to_byte()]) +
    inner
  let r1 = tk_probe(
    tracks +
    a_el(
      0x1254C367,
      ts_tag_el(
        targets=ts_tuid(v),
        simples=ts_simple(b"BPS", b"1000") + bad_outer,
      ),
    ),
  )
  assert_true(
    tk_json(r1, 0).contains("\"bitrate\":null"),
    msg="越尾 +1 + 先到 1000: \{tk_json(r1, 0)}",
  )
  // 恰好：两条声明 1000/2000 → 冲突空
  let ok_outer = Bytes::from_array([0x67, 0xC8, (0x80 | n).to_byte()]) + inner
  let r2 = tk_probe(
    tracks +
    a_el(
      0x1254C367,
      ts_tag_el(
        targets=ts_tuid(v),
        simples=ts_simple(b"BPS", b"1000") + ok_outer,
      ),
    ),
  )
  assert_true(
    tk_json(r2, 0).contains("\"bitrate\":null"),
    msg="恰好 + 先到 1000: \{tk_json(r2, 0)}",
  )
  // 只有坏 Outer → 空
  let r3 = tk_probe(
    tracks + a_el(0x1254C367, ts_tag_el(targets=ts_tuid(v), simples=bad_outer)),
  )
  assert_true(
    tk_json(r3, 0).contains("\"bitrate\":null"),
    msg="仅坏: \{tk_json(r3, 0)}",
  )
  // 只有恰好 Outer 单独 → 填 2000
  let r4 = tk_probe(
    tracks + a_el(0x1254C367, ts_tag_el(targets=ts_tuid(v), simples=ok_outer)),
  )
  assert_true(
    tk_json(r4, 0).contains("\"bitrate\":2000"),
    msg="恰好单独: \{tk_json(r4, 0)}",
  )
  // 坏 Outer 在前 + 好值在后 → 也空（顺序无关）
  let r5 = tk_probe(
    tracks +
    a_el(
      0x1254C367,
      ts_tag_el(
        targets=ts_tuid(v),
        simples=bad_outer + ts_simple(b"BPS", b"1000"),
      ),
    ),
  )
  assert_true(
    tk_json(r5, 0).contains("\"bitrate\":null"),
    msg="坏在前: \{tk_json(r5, 0)}",
  )
  // 坏 Outer 但内容不是 BPS（TITLE）→ 不否决
  let inner_title = a_el(0x45A3, b"TITLE") + a_el(0x4487, b"x")
  let bad_title = Bytes::from_array([
      0x67,
      0xC8,
      (0x80 | (inner_title.length() + 1)).to_byte(),
    ]) +
    inner_title
  let r6 = tk_probe(
    tracks +
    a_el(
      0x1254C367,
      ts_tag_el(
        targets=ts_tuid(v),
        simples=ts_simple(b"BPS", b"1000") + bad_title,
      ),
    ),
  )
  assert_true(
    tk_json(r6, 0).contains("\"bitrate\":1000"),
    msg="坏 TITLE 不否决: \{tk_json(r6, 0)}",
  )
  // 保 Vorbis / 独立合法
  let rv = tk_probe(
    a_el(
      0x1654AE6B,
      tb_vorbis_track(1L, v, 128000L) + ts_track(2L, a, 2L, b"A_OPUS"),
    ) +
    a_el(
      0x1254C367,
      ts_tag_el(targets=ts_tuid(v), simples=ts_simple(b"BPS", b"999000")),
    ),
  )
  assert_true(
    tk_json(rv, 0).contains("\"bitrate\":128000"),
    msg="Vorbis: \{tk_json(rv, 0)}",
  )
  let ri = tk_probe(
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
    tk_json(ri, 0).contains("\"bitrate\":1000"),
    msg="独立合法: \{tk_json(ri, 0)}",
  )
}

///|
/// 区间 [lo, hi) 每个字节都被某请求的返回区间覆盖（允许多次短读拼齐）
fn tk_range_covered(
  log : Array[(Int64, Int32, Int32)],
  lo : Int64,
  hi : Int64,
) -> Bool {
  let ivs : Array[(Int64, Int64)] = []
  for i in 0..<log.length() {
    let at = log[i].0
    let got = log[i].2.to_int64()
    if got > 0 {
      ivs.push((at, at + got))
    }
  }
  for i in 1..<ivs.length() {
    let cur = ivs[i]
    let mut j = i - 1
    while j >= 0 && ivs[j].0 > cur.0 {
      ivs[j + 1] = ivs[j]
      j = j - 1
    }
    ivs[j + 1] = cur
  }
  let mut reach = lo
  for i in 0..<ivs.length() {
    let (s, e) = ivs[i]
    if s > reach {
      break
    }
    if e > reach {
      reach = e
    }
    if reach >= hi {
      return true
    }
  }
  reach >= hi
}

///|
/// 读 vint 字节宽（按首字节 marker）
fn tk_vint_w(data : Bytes, at : Int64) -> Int64 {
  let first = data[at.to_int()].to_int()
  let mut w = 1
  let mut mask = 0x80
  while w < 9 && (first & mask) == 0 {
    w = w + 1
    mask = mask >> 1
  }
  w.to_int64()
}

///|
/// 读 vint 体长（去 marker）
fn tk_vint_val(data : Bytes, at : Int64) -> Int64 {
  let first = data[at.to_int()].to_int()
  let w = tk_vint_w(data, at)
  let mut mask = 0x80
  let mut i = 1L
  while i < w {
    mask = mask >> 1
    i = i + 1
  }
  let mut v = (first & (mask - 1)).to_int64()
  let mut k = 1L
  while k < w {
    v = (v << 8) | data[(at + k).to_int()].to_int64()
    k = k + 1
  }
  v
}

///|
async test "2）第 3 测加强：三组各查 at/want/got 都不碰 Cluster 载荷；按真实头宽证两段完整头 + 体（含末字节）由返回区间覆盖；从字节反核反序索引；仅返头 / 缺末字节反例" {
  let v = 11L
  let a = 22L
  let payload = 100000
  let d1 = tj_seek_file(v, a, b"1000", b"2000", payload)
  let rd1 = tse_reader(d1)
  let r1 = @moodiainfo.probe(rd1)
  assert_true(
    tk_json(r1, 0).contains("\"bitrate\":null"),
    msg="1000/2000: \{tk_json(r1, 0)}",
  )
  let d2 = tj_seek_file(v, a, b"2000", b"1000", payload)
  let rd2 = tse_reader(d2)
  let r2 = @moodiainfo.probe(rd2)
  assert_true(
    tk_json(r2, 0).contains("\"bitrate\":null"),
    msg="2000/1000: \{tk_json(r2, 0)}",
  )
  let d3 = tj_seek_file(v, a, b"1000", b"1000", payload)
  let rd3 = tse_reader(d3)
  let r3 = @moodiainfo.probe(rd3)
  assert_true(
    tk_json(r3, 0).contains("\"bitrate\":1000"),
    msg="1000/1000: \{tk_json(r3, 0)}",
  )
  // ---- 偏移：从实际字节反推 ----
  let ebml_len = mkbt_ebml(b"matroska").length().to_int64()
  assert_eq(d1[ebml_len.to_int()], 0x18)
  let seg_w = tk_vint_w(d1, ebml_len + 4L)
  let seg_start = ebml_len + 4L + seg_w
  // SeekHead
  assert_eq(d1[seg_start.to_int()], 0x11)
  let sh_body = tk_vint_val(d1, seg_start + 4L)
  let sh_w = tk_vint_w(d1, seg_start + 4L)
  let after_sh = seg_start + 4L + sh_w + sh_body
  // 两条 SeekPosition（53 AC 88 + 8 字节）
  let mut pos0 : Int64 = -1L
  let mut pos1 : Int64 = -1L
  let mut found = 0
  let mut p = seg_start + 4L + sh_w
  while p + 11L <= after_sh && found < 2 {
    if d1[p.to_int()] == 0x53 &&
      d1[(p + 1L).to_int()] == 0xAC &&
      d1[(p + 2L).to_int()] == 0x88 {
      let mut val = 0L
      for k in 0..<8 {
        val = (val << 8) | d1[(p + 3L + k.to_int64()).to_int()].to_int64()
      }
      if found == 0 {
        pos0 = val
      } else {
        pos1 = val
      }
      found = found + 1
    }
    p = p + 1L
  }
  assert_eq(found, 2, msg="SeekHead 应有两条 SeekPosition")
  // Void 填充
  assert_eq(d1[after_sh.to_int()], 0xEC)
  let pad_body = tk_vint_val(d1, after_sh + 1L)
  let after_pad = after_sh + 1L + tk_vint_w(d1, after_sh + 1L) + pad_body
  // Info
  assert_eq(d1[after_pad.to_int()], 0x15)
  let info_body = tk_vint_val(d1, after_pad + 4L)
  let after_info = after_pad + 4L + tk_vint_w(d1, after_pad + 4L) + info_body
  // Tracks
  assert_eq(d1[after_info.to_int()], 0x16)
  let tracks_body = tk_vint_val(d1, after_info + 4L)
  let after_tracks = after_info +
    4L +
    tk_vint_w(d1, after_info + 4L) +
    tracks_body
  // Cluster：ID 4 + size 8 字节未知（01 FF…）
  let cl_at = after_tracks
  assert_eq(d1[cl_at.to_int()], 0x1F)
  assert_eq(d1[(cl_at + 4L).to_int()], 0x01)
  let cl_body = cl_at + 12L
  let cl_end = cl_body + payload.to_int64()
  // 两段 Tags 紧随 Cluster
  let t1 = cl_end
  assert_eq(d1[t1.to_int()], 0x12)
  let tags1_w = tk_vint_w(d1, t1 + 4L)
  let tags1_len = 4L + tags1_w + tk_vint_val(d1, t1 + 4L)
  let t2 = t1 + tags1_len
  assert_eq(d1[t2.to_int()], 0x12)
  let tags2_w = tk_vint_w(d1, t2 + 4L)
  let tags2_len = 4L + tags2_w + tk_vint_val(d1, t2 + 4L)
  // ---- 反核反序索引：第一条 Seek 指向 tags2（物理更后），第二条指向 tags1 ----
  assert_eq(
    pos0,
    t2 - seg_start,
    msg="反序：第一条 Seek 应指 tags2 相对 \{t2 - seg_start}，实 \{pos0}",
  )
  assert_eq(
    pos1,
    t1 - seg_start,
    msg="反序：第二条 Seek 应指 tags1 相对 \{t1 - seg_start}，实 \{pos1}",
  )
  // ---- 三组各查 ----
  let logs = [rd1.log, rd2.log, rd3.log]
  for gi in 0..<3 {
    let lg = logs[gi]
    // 初始探测窗（首请求 got）必须不覆盖载荷
    let first_got = lg[0].2.to_int64()
    assert_true(
      cl_body >= first_got,
      msg="g\{gi} 载荷起点 \{cl_body} 应 ≥ 初始窗 \{first_got}",
    )
    for i in 0..<lg.length() {
      let at = lg[i].0
      let want = lg[i].1.to_int64()
      let got = lg[i].2.to_int64()
      assert_false(
        at >= cl_body && at < cl_end,
        msg="g\{gi} req\{i} at=\{at} 在载荷区",
      )
      assert_false(
        at < cl_end && at + want > cl_body,
        msg="g\{gi} req\{i} want 窗 [\{at},\{at + want}) 碰载荷",
      )
      assert_false(
        at < cl_end && at + got > cl_body,
        msg="g\{gi} req\{i} got 窗 [\{at},\{at + got}) 碰载荷",
      )
    }
    // 按真实头宽证两段完整头 + 体（含末字节）由返回区间覆盖
    let tags1_hdr_end = t1 + 4L + tags1_w
    let tags2_hdr_end = t2 + 4L + tags2_w
    assert_true(
      tk_range_covered(lg, t1, tags1_hdr_end),
      msg="g\{gi} tags1 头 [\{t1},\{tags1_hdr_end}) 未全覆盖",
    )
    assert_true(
      tk_range_covered(lg, tags1_hdr_end, t1 + tags1_len),
      msg="g\{gi} tags1 体 [\{tags1_hdr_end},\{t1 + tags1_len}) 未全覆盖（含末字节）",
    )
    assert_true(
      tk_range_covered(lg, t2, tags2_hdr_end),
      msg="g\{gi} tags2 头 [\{t2},\{tags2_hdr_end}) 未全覆盖",
    )
    assert_true(
      tk_range_covered(lg, tags2_hdr_end, t2 + tags2_len),
      msg="g\{gi} tags2 体 [\{tags2_hdr_end},\{t2 + tags2_len}) 未全覆盖（含末字节）",
    )
  }
  // ---- 反例证明断言有效 ----
  // 仅返头
  let head_only : Array[(Int64, Int32, Int32)] = []
  head_only.push((t1, (4L + tags1_w).to_int(), (4L + tags1_w).to_int()))
  assert_false(
    tk_range_covered(head_only, t1, t1 + tags1_len),
    msg="仅返头不应算全覆盖",
  )
  // 缺末字节
  let miss_last : Array[(Int64, Int32, Int32)] = []
  miss_last.push((t1, tags1_len.to_int(), (tags1_len - 1L).to_int()))
  assert_false(
    tk_range_covered(miss_last, t1, t1 + tags1_len),
    msg="缺末字节不应算全覆盖",
  )
  // 正例：完整覆盖
  let full : Array[(Int64, Int32, Int32)] = []
  full.push((t1, tags1_len.to_int(), tags1_len.to_int()))
  assert_true(tk_range_covered(full, t1, t1 + tags1_len))
  // 正例：多次短读拼齐
  let pieces : Array[(Int64, Int32, Int32)] = []
  pieces.push((t1, 3, 3))
  pieces.push((t1 + 3L, 5, 5))
  pieces.push((t1 + 8L, (tags1_len - 8L).to_int(), (tags1_len - 8L).to_int()))
  assert_true(
    tk_range_covered(pieces, t1, t1 + tags1_len),
    msg="短读拼齐应算全覆盖",
  )
}

///|
// mkv_ts_slot_joint1 · R（mkv_track_bps3）复核遗漏四条（补核）。先在未改 R 产品副本跑首败。
// 1）targets_find :2143 忽略完整位：完整 Tag 内先完整 BPS SimpleTag、再唯一 Targets（完整非零 TagTrackUID），Targets 长度声明比实际多 1 字节 → 留空；恰好 → 填；少 1 字节（体尾残片）→ 留空。
// 2）mkv_bps_simple :2190 name_is_bps 被后名覆盖：一个坏 SimpleTag 内 TagName=BPS + 第二个 TagName=TITLE（两序）→ 该 SimpleTag 不可提取 → 同轨另一正常 BPS 也留空；
//    两个独立合法 SimpleTag（各自恰一个 TagName）不算重复 → 填。保旧 Vorbis。
// 3）真 SeekHead 反序指向两段 Tags：1000/2000 冲突正反序空、同值填；Cluster 载荷放初始探测窗外（顶层 Void 填充），按 at/want/got 完整区间核不相交；两处头和体确实读到。
// 4）2c 计数：N = void_n + 2（65536 已含第二 Tag、65537 才扫不到）；白盒核真实 tag_elems 与 tags_truncated；体尾 1 字节。
// 夹具：ts_* / a_*（mkv_track_stats_test）、mkbt_*（mkv_test）、td_*/tb_*（bps3/bps1 测试）均黑盒可见。

///|
async fn tj_probe(children : Bytes) -> @moodiainfo.Report {
  @moodiainfo.probe(@moodiainfo.memory_reader(ts_file(children)))
}

///|
fn tj_json(r : @moodiainfo.Report, i : Int32) -> String {
  r.tracks[i].to_json().stringify()
}

///|
async test "1）targets_find 完整位：Targets 长度声明 +1 字节 → 留空；恰好 → 填；−1 字节（体尾残片）→ 留空" {
  let v = 11L
  let a = 22L
  let tracks = a_el(
    0x1654AE6B,
    ts_track(1L, v, 1L, b"V_VP9") + ts_track(2L, a, 2L, b"A_OPUS"),
  )
  // Tag 体 = SimpleTag(BPS 1000) + Targets(TagTrackUID v)，Targets 声明长度比实际多 1
  let targets_body = ts_tuid(v)
  let n = targets_body.length()
  let targets_plus1 = Bytes::from_array([0x63, 0xC0, (0x80 | (n + 1)).to_byte()]) +
    targets_body
  let tag_plus1 = a_el(0x7373, ts_simple(b"BPS", b"1000") + targets_plus1)
  let r1 = tj_probe(tracks + a_el(0x1254C367, tag_plus1))
  assert_true(
    tj_json(r1, 0).contains("\"bitrate\":null"),
    msg="+1: \{tj_json(r1, 0)}",
  )
  // 恰好 → 填
  let tag_ok = a_el(
    0x7373,
    ts_simple(b"BPS", b"1000") + a_el(0x63C0, targets_body),
  )
  let r2 = tj_probe(tracks + a_el(0x1254C367, tag_ok))
  assert_true(
    tj_json(r2, 0).contains("\"bitrate\":1000"),
    msg="恰好: \{tj_json(r2, 0)}",
  )
  // 声明 −1：Targets 体尾多 1 字节残片 → 留空
  let targets_minus1 = Bytes::from_array([
      0x63,
      0xC0,
      (0x80 | (n - 1)).to_byte(),
    ]) +
    targets_body
  let tag_minus1 = a_el(0x7373, ts_simple(b"BPS", b"1000") + targets_minus1)
  let r3 = tj_probe(tracks + a_el(0x1254C367, tag_minus1))
  assert_true(
    tj_json(r3, 0).contains("\"bitrate\":null"),
    msg="-1: \{tj_json(r3, 0)}",
  )
}

///|
async test "2）name_is_bps 覆盖：同 SimpleTag 内 BPS+TITLE / TITLE+BPS 两序 → 留空（同轨另有正常 BPS 也留空）；两个独立合法 SimpleTag → 填；保旧 Vorbis" {
  let v = 11L
  let a = 22L
  let tracks = a_el(
    0x1654AE6B,
    ts_track(1L, v, 1L, b"V_VP9") + ts_track(2L, a, 2L, b"A_OPUS"),
  )
  // 一个 SimpleTag：TagName=BPS + TagName=TITLE + TagString=1000（BPS 在前）
  let bad1 = a_el(
    0x67C8,
    a_el(0x45A3, b"BPS") + a_el(0x45A3, b"TITLE") + a_el(0x4487, b"1000"),
  )
  // 反序：TITLE 在前
  let bad2 = a_el(
    0x67C8,
    a_el(0x45A3, b"TITLE") + a_el(0x45A3, b"BPS") + a_el(0x4487, b"1000"),
  )
  let mk : async (Bytes) -> @moodiainfo.Report = async fn(bad) {
    tj_probe(
      tracks +
      a_el(
        0x1254C367,
        ts_tag_el(targets=ts_tuid(v), simples=bad + ts_simple(b"BPS", b"1000")),
      ),
    )
  }
  let r1 = mk(bad1)
  assert_true(
    tj_json(r1, 0).contains("\"bitrate\":null"),
    msg="BPS+TITLE: \{tj_json(r1, 0)}",
  )
  let r2 = mk(bad2)
  assert_true(
    tj_json(r2, 0).contains("\"bitrate\":null"),
    msg="TITLE+BPS: \{tj_json(r2, 0)}",
  )
  // 两个独立合法 SimpleTag：BPS=1000 + TITLE=x（各一个 TagName）→ 不是重复 → 填
  let r3 = tj_probe(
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
    tj_json(r3, 0).contains("\"bitrate\":1000"),
    msg="独立合法: \{tj_json(r3, 0)}",
  )
  // 保旧 Vorbis：识别头 nominal 128000 + 同轨 BPS 999000 → 仍 128000
  let rv = tj_probe(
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
    tj_json(rv, 0).contains("\"bitrate\":128000"),
    msg="Vorbis: \{tj_json(rv, 0)}",
  )
}

///|
/// 一个 Tags 元素：Targets(TagTrackUID v) + BPS SimpleTag
fn tj_tags_el(v : Int64, bps : Bytes) -> Bytes {
  mkbt_el(
    b"\x12\x54\xC3\x67",
    mkbt_el(
      b"\x73\x73",
      mkbt_el(b"\x63\xC0", mkbt_el(b"\x63\xC5", a_u(v))) +
      mkbt_el(
        b"\x67\xC8",
        mkbt_el(b"\x45\xA3", b"BPS") + mkbt_el(b"\x44\x87", bps),
      ),
    ),
  )
}

///|
/// 顶层 Void 填充（把 Cluster 推出初始 512 探测窗）：ID 0xEC + 800 字节
fn tj_pad() -> Bytes {
  mkbt_el(b"\xEC", Bytes::make(800, b'\x00'))
}

///|
/// 真 SeekHead 文件：SeekHead（索引反序：先 tags2 再 tags1）+ Void 填充 + Info + Tracks + 大 Cluster（未知尺寸 8 字节长度）+ Tags(first) + Tags(second)
fn tj_seek_file(
  v : Int64,
  a : Int64,
  first : Bytes,
  second : Bytes,
  payload : Int32,
) -> Bytes {
  let info = mkbt_el(
    b"\x15\x49\xA9\x66",
    mkbt_el(b"\x2A\xD7\xB1", b"\x0F\x42\x40"),
  )
  let tracks = mkbt_el(
    b"\x16\x54\xAE\x6B",
    mkbt_el(
      b"\xAE",
      mkbt_el(b"\xD7", b"\x01") +
      mkbt_el(b"\x73\xC5", a_u(v)) +
      mkbt_el(b"\x83", b"\x01") +
      mkbt_el(b"\x86", b"V_VP9"),
    ) +
    mkbt_el(
      b"\xAE",
      mkbt_el(b"\xD7", b"\x02") +
      mkbt_el(b"\x73\xC5", a_u(a)) +
      mkbt_el(b"\x83", b"\x02") +
      mkbt_el(b"\x86", b"A_OPUS"),
    ),
  )
  let pad = tj_pad()
  let cluster = td_cluster_unknown(Bytes::makei(payload, fn(_) { b'\xAB' }))
  let tags1 = tj_tags_el(v, first)
  let tags2 = tj_tags_el(v, second)
  let seek_id = b"\x11\x4D\x9B\x74"
  let seek_body_len = (mkbt_seek(b"\x12\x54\xC3\x67", 0L, 8) +
  mkbt_seek(b"\x12\x54\xC3\x67", 0L, 8)).length()
  let sh_len = seek_id.length() +
    mkbt_size(seek_body_len.to_int64()).length() +
    seek_body_len
  let tags1_at = sh_len.to_int64() +
    pad.length().to_int64() +
    info.length().to_int64() +
    tracks.length().to_int64() +
    cluster.length().to_int64()
  let tags2_at = tags1_at + tags1.length().to_int64()
  let seekhead = mkbt_el(
    seek_id,
    mkbt_seek(b"\x12\x54\xC3\x67", tags2_at, 8) +
    mkbt_seek(b"\x12\x54\xC3\x67", tags1_at, 8),
  )
  let ebml = mkbt_ebml(b"matroska")
  let seg_body = seekhead + pad + info + tracks + cluster + tags1 + tags2
  ebml + mkbt_el(b"\x18\x53\x80\x67", seg_body)
}

///|
/// 从构造参数反推关键绝对偏移：(cluster_body_at, payload_len, tags1_abs, tags2_abs)
fn tj_seek_offsets(
  v : Int64,
  a : Int64,
  first : Bytes,
  second : Bytes,
  payload : Int32,
) -> (Int64, Int64, Int64, Int64) {
  let ebml_len = mkbt_ebml(b"matroska").length().to_int64()
  let seek_body_len = (mkbt_seek(b"\x12\x54\xC3\x67", 0L, 8) +
  mkbt_seek(b"\x12\x54\xC3\x67", 0L, 8)).length()
  let seek_id = b"\x11\x4D\x9B\x74"
  let sh_len = seek_id.length().to_int64() +
    mkbt_size(seek_body_len.to_int64()).length().to_int64() +
    seek_body_len.to_int64()
  let info = mkbt_el(
    b"\x15\x49\xA9\x66",
    mkbt_el(b"\x2A\xD7\xB1", b"\x0F\x42\x40"),
  )
  let tracks = mkbt_el(
    b"\x16\x54\xAE\x6B",
    mkbt_el(
      b"\xAE",
      mkbt_el(b"\xD7", b"\x01") +
      mkbt_el(b"\x73\xC5", a_u(v)) +
      mkbt_el(b"\x83", b"\x01") +
      mkbt_el(b"\x86", b"V_VP9"),
    ) +
    mkbt_el(
      b"\xAE",
      mkbt_el(b"\xD7", b"\x02") +
      mkbt_el(b"\x73\xC5", a_u(a)) +
      mkbt_el(b"\x83", b"\x02") +
      mkbt_el(b"\x86", b"A_OPUS"),
    ),
  )
  let pad = tj_pad()
  let cluster = td_cluster_unknown(Bytes::makei(payload, fn(_) { b'\xAB' }))
  let seg_body_len = sh_len +
    pad.length().to_int64() +
    info.length().to_int64() +
    tracks.length().to_int64() +
    cluster.length().to_int64() +
    tj_tags_el(v, first).length().to_int64() +
    tj_tags_el(v, second).length().to_int64()
  let seg_size_w = mkbt_size(seg_body_len).length().to_int64()
  let seg_start = ebml_len + 4L + seg_size_w
  let cl_at = seg_start +
    sh_len +
    pad.length().to_int64() +
    info.length().to_int64() +
    tracks.length().to_int64()
  let t1 = cl_at + cluster.length().to_int64()
  (
    cl_at + 12L,
    payload.to_int64(),
    t1,
    t1 + tj_tags_el(v, first).length().to_int64(),
  )
}

///|
async test "3）真 SeekHead 反序两段 Tags：1000/2000 冲突 → 空（物理正序 / 反序）；1000/1000 → 填；Cluster 载荷在初始探测窗外、与所有请求区间不相交；两段 Tags 头和体都读到" {
  let v = 11L
  let a = 22L
  let payload = 100000
  // 物理正序：tags1=1000, tags2=2000；SeekHead 索引反序（先 tags2）
  let d1 = tj_seek_file(v, a, b"1000", b"2000", payload)
  let rd1 = tse_reader(d1)
  let r1 = @moodiainfo.probe(rd1)
  assert_true(
    tj_json(r1, 0).contains("\"bitrate\":null"),
    msg="1000/2000: \{tj_json(r1, 0)}",
  )
  // 物理反序：tags1=2000, tags2=1000
  let d2 = tj_seek_file(v, a, b"2000", b"1000", payload)
  let rd2 = tse_reader(d2)
  let r2 = @moodiainfo.probe(rd2)
  assert_true(
    tj_json(r2, 0).contains("\"bitrate\":null"),
    msg="2000/1000: \{tj_json(r2, 0)}",
  )
  // 同值 → 填
  let d3 = tj_seek_file(v, a, b"1000", b"1000", payload)
  let rd3 = tse_reader(d3)
  let r3 = @moodiainfo.probe(rd3)
  assert_true(
    tj_json(r3, 0).contains("\"bitrate\":1000"),
    msg="1000/1000: \{tj_json(r3, 0)}",
  )
  // 用 d1 核区间：Cluster 载荷区 [cl_body, cl_body+plen) 与所有请求 [at, at+got) 不相交
  let (cl_body, plen, t1, t2) = tj_seek_offsets(v, a, b"1000", b"2000", payload)
  let cl_end = cl_body + plen
  // 载荷起点必须在初始探测窗（首请求 got）之外
  let first_got = rd1.log[0].2.to_int64()
  assert_true(
    cl_body >= first_got,
    msg="载荷起点 \{cl_body} 应 ≥ 初始窗 \{first_got}",
  )
  for i in 0..<rd1.log.length() {
    let at = rd1.log[i].0
    let got = rd1.log[i].2.to_int64()
    let req_end = at + got
    assert_false(
      at < cl_end && req_end > cl_body,
      msg="req \{i} [\{at},\{req_end}) 与 Cluster 载荷 [\{cl_body},\{cl_end}) 相交",
    )
  }
  // 两段 Tags：元素头（4 字节 ID 起点）和**体起点**（ID 4 + size vint 宽——mkv_ts_slot_joint3 勘误：joint1 初版把 +4 当体起点，
  // 实际 +4 是 size 字节；size 宽从字节读）都被某请求覆盖；完整头 + 体（含末字节）的全覆盖断言在 mkv_ts_slot_joint2_test 第 2 测。
  let t1_body = t1 + 4L + tk_vint_w(d1, t1 + 4L)
  let t2_body = t2 + 4L + tk_vint_w(d1, t2 + 4L)
  let mut h1 = false
  let mut b1 = false
  let mut h2 = false
  let mut b2 = false
  for i in 0..<rd1.log.length() {
    let at = rd1.log[i].0
    let got = rd1.log[i].2.to_int64()
    if at <= t1 && t1 < at + got {
      h1 = true
    }
    if at <= t1_body && t1_body < at + got {
      b1 = true
    }
    if at <= t2 && t2 < at + got {
      h2 = true
    }
    if at <= t2_body && t2_body < at + got {
      b2 = true
    }
  }
  assert_true(h1, msg="tags1 头未读 t1=\{t1}")
  assert_true(b1, msg="tags1 体未读 body=\{t1_body}")
  assert_true(h2, msg="tags2 头未读 t2=\{t2}")
  assert_true(b2, msg="tags2 体未读 body=\{t2_body}")
}

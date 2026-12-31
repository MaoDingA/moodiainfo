///|
/// mkv.mbt 遍历计划的白盒测试：SeekHead 定位、顶层元素、未知元素、截断、恶意尺寸、读量预算、
/// >4 GiB 跳读、各上限。驱动 `mkf_run` 记录每次读取的 (at, want)，断言的是真实读取范围。
/// 这些是合成单测，不计入 MediaInfo 字段覆盖率。

///|
test "SeekHead：Info / Tracks 在未知尺寸 Cluster 之后，按定位读到，载荷不读" {
  let info = mkf_info(scale=Some(1000000L), duration=Some(1.0))
  let tracks = mkf_tracks(mkf_vtrack(1L, width=Some(640L), height=Some(360L)))
  // 条目位置定宽 2 字节，长度与数值无关：先量长度再算偏移
  let sh_len = mkf_seekhead(mkf_seek(0x1549A966, 0L) + mkf_seek(0x1654AE6B, 0L))
    .length()
    .to_int64()
  let cluster = mkf_el_unknown(0x1F43B675, Bytes::makei(200, fn(_) { b'\xAB' }))
  let pos_info = sh_len + cluster.length().to_int64()
  let pos_tracks = pos_info + info.length().to_int64()
  assert_true(pos_tracks < 16384L)
  let seg_body = mkf_seekhead(
      mkf_seek(0x1549A966, pos_info) + mkf_seek(0x1654AE6B, pos_tracks),
    ) +
    cluster +
    info +
    tracks
  let file = mkf_ebml("webm") + mkf_segment(seg_body)
  let (r, run) = mkf_run_bytes(file, container=Matroska("webm"))
  assert_eq(r.container, Matroska("webm"))
  assert_eq(r.duration, Some(mkf_ns(1000000L)))
  assert_eq(r.tracks.length(), 1)
  assert_eq(mkf_video_of(r, 0).width, 640)
  let seg_start = mkf_ebml("webm").length().to_int64() +
    mkf_id(0x18538067).length().to_int64() +
    mkf_size(seg_body.length().to_int64()).length().to_int64()
  // 读到了 Info 和 Tracks 的元素头，位置正是 Seek 条目说的
  assert_true(run.reads.contains((seg_start + pos_info, 2)))
  assert_true(run.reads.contains((seg_start + pos_tracks, 2)))
  // 没有任何读取落在伪载荷里：Cluster 头 12 字节是分段精确读的，头外一个字节都不读
  let payload_from = seg_start + sh_len + 12L
  let payload_to = seg_start + pos_info
  for (at, _) in run.reads {
    assert_false(at >= payload_from && at < payload_to)
  }
  assert_true(run.bytes < 1024L)
  assert_true(run.reads.length() <= 24)
}

///|
/// 造「SeekHead 链」文件：段首 SeekHead 指向链头（在未知尺寸 Cluster 之后），链上每条指向下一条，
/// 最后一条指向 Info（在链尾之后）。`n` 是链上 SeekHead 的条数。
fn mkf_chain(n : Int32) -> Bytes {
  let unit = mkf_seekhead(mkf_seek(0x114D9B74, 0L))
  let cluster = mkf_el_unknown(0x1F43B675, Bytes::makei(64, fn(_) { b'\x00' }))
  let info = mkf_info(scale=Some(1000000L), duration=Some(7.0))
  let a_len = unit.length().to_int64()
  let a1 = a_len + cluster.length().to_int64()
  let info_at = a1 + a_len * n.to_int64()
  let head = mkf_seekhead(mkf_seek(0x114D9B74, a1))
  let mut body = head + cluster
  for i = 0; i < n; i = i + 1 {
    let at = a1 + a_len * i.to_int64()
    let next : Bytes = if i == n - 1 {
      mkf_seek(0x1549A966, info_at)
    } else {
      mkf_seek(0x114D9B74, at + a_len)
    }
    body = body + mkf_seekhead(next)
  }
  mkf_file(body + info)
}

///|
test "SeekHead：指向自己、成环、指向 Cues、越界、ID 不符的定位不跟；链式定位能读到" {
  let info = mkf_info(scale=Some(1000000L), duration=Some(2.0))
  let tracks = mkf_tracks(mkf_vtrack(1L, width=None, height=None))
  let cluster = mkf_el_unknown(0x1F43B675, Bytes::makei(64, fn(_) { b'\x00' }))
  // A 4 条、B 3 条：位置定宽 2 字节，长度与数值无关，先用占位量出来
  let a_len = mkf_seekhead(
      mkf_seek(0x114D9B74, 0L) +
      mkf_seek(0x114D9B74, 0L) +
      mkf_seek(0x1C53BB6B, 0L) +
      mkf_seek(0x1549A966, 0L),
    )
    .length()
    .to_int64()
  let b_len = mkf_seekhead(
      mkf_seek(0x114D9B74, 0L) +
      mkf_seek(0x1549A966, 0L) +
      mkf_seek(0x1654AE6B, 0L),
    )
    .length()
    .to_int64()
  // 段首 A：指向自己、指向 B、指向 Cues、指向越界 99999；未知 Cluster；
  // B：指回 A、指向 Info、指向 Tracks；Info；Tracks
  let b_at = a_len + cluster.length().to_int64()
  let info_at = b_at + b_len
  let tracks_at = info_at + info.length().to_int64()
  let a = mkf_seekhead(
    mkf_seek(0x114D9B74, 0L) +
    mkf_seek(0x114D9B74, b_at) +
    mkf_seek(0x1C53BB6B, 0L) +
    mkf_seek(0x1549A966, 99999L),
  )
  let b = mkf_seekhead(
    mkf_seek(0x114D9B74, 0L) +
    mkf_seek(0x1549A966, info_at) +
    mkf_seek(0x1654AE6B, tracks_at),
  )
  let file = mkf_file(a + cluster + b + info + tracks)
  let (r, run) = mkf_run_bytes(file)
  assert_eq(r.duration, Some(mkf_ns(2000000L)))
  assert_eq(r.tracks.length(), 1)
  // 跟了 B、Info、Tracks 三步；读取次数有界
  assert_true(run.reads.length() < 24)
  assert_true(run.bytes < 1024L)
  for (at, _) in run.reads {
    assert_true(at < file.length().to_int64())
  }
  // 纯成环（没有 Info）：停得下来
  let a2 = mkf_seekhead(mkf_seek(0x114D9B74, 0L) + mkf_seek(0x114D9B74, b_at))
  let b2 = mkf_seekhead(mkf_seek(0x114D9B74, 0L))
  let (r2, run2) = mkf_run_bytes(mkf_file(a2 + cluster + b2))
  assert_true(r2.duration is None)
  assert_true(run2.reads.length() < 16)
  // 只指向 Cues：不跟，Info（没有条目指向它）读不到
  let a3 = mkf_seekhead(mkf_seek(0x1C53BB6B, b_at))
  let (r3, run3) = mkf_run_bytes(mkf_file(a3 + cluster + info))
  assert_true(r3.duration is None)
  assert_true(run3.reads.length() < 12)
  // 指向的位置上元素 ID 对不上（说是 Info，其实是 Tracks）：不读体
  let a4 = mkf_seekhead(mkf_seek(0x1549A966, b_at))
  let (r4, run4) = mkf_run_bytes(mkf_file(a4 + cluster + tracks))
  assert_eq(r4.tracks.length(), 0)
  assert_true(r4.duration is None)
  assert_true(run4.reads.length() < 12)
  // 条目位置恰好等于段长：越界，不跟
  let seg_len = (cluster + info).length().to_int64() + a_len
  let a5 = mkf_seekhead(mkf_seek(0x1549A966, seg_len))
  let (r5, run5) = mkf_run_bytes(mkf_file(a5 + cluster + info))
  assert_true(r5.duration is None)
  assert_true(run5.reads.length() < 12)
}

///|
test "SeekHead：链式定位最多跟 16 步" {
  // 15 条链 + Info = 16 步：读得到
  let (r15, run15) = mkf_run_bytes(mkf_chain(15))
  assert_eq(r15.duration, Some(mkf_ns(7000000L)))
  assert_true(run15.reads.length() < 64)
  // 16 条链 + Info = 17 步：超上限，Info 读不到，但停得下来
  let (r16, run16) = mkf_run_bytes(mkf_chain(16))
  assert_true(r16.duration is None)
  assert_true(run16.reads.length() < 64)
}

///|
test "SeekHead：条目超过 256 条上限只记前 256 条" {
  let cluster = mkf_el_unknown(0x1F43B675, Bytes::makei(64, fn(_) { b'\x00' }))
  let info = mkf_info(scale=Some(1000000L), duration=Some(1.0))
  let filler = mkf_seek(0x1C53BB6B, 0L)
  let mut seeks = b""
  for _ in 0..<299 {
    seeks = seeks + filler
  }
  // 头长按真实条目数量出来（体 4.2 KB，尺寸占 2 字节）；条目位置定宽 2 字节，长度与数值无关
  let head_len = mkf_seekhead(mkf_seek(0x1549A966, 0L) + seeks)
    .length()
    .to_int64() -
    seeks.length().to_int64() -
    mkf_seek(0x1549A966, 0L).length().to_int64()
  // Info 在 300 条 Seek 条目（299 条填充 + 它自己那条）和 Cluster 之后；两种排法总长一样
  let info_at = head_len +
    seeks.length().to_int64() +
    mkf_seek(0x1549A966, 0L).length().to_int64() +
    cluster.length().to_int64()
  assert_true(info_at < 16384L)
  // 第 300 条才是 Info：超出上限，没记上
  let (r1, run1) = mkf_run_bytes(
    mkf_file(
      mkf_seekhead(seeks + mkf_seek(0x1549A966, info_at)) + cluster + info,
    ),
  )
  assert_true(r1.duration is None)
  assert_true(run1.reads.length() < 24)
  // Info 条目排在第一：读得到
  let (r2, _) = mkf_run_bytes(
    mkf_file(
      mkf_seekhead(mkf_seek(0x1549A966, info_at) + seeks) + cluster + info,
    ),
  )
  assert_eq(r2.duration, Some(mkf_ns(1000000L)))
}

// ---------- 顶层与未知元素 ----------

///|
test "顶层：Void、CRC-32 夹在 EBML 头和 Segment 之间照常；顶层认不出、EBML 头尺寸未知、空段就停" {
  let info = mkf_info(scale=Some(1000000L), duration=Some(1.0))
  let ok = mkf_ebml("matroska") +
    mkf_el(0xEC, Bytes::makei(100, fn(_) { b'\x00' })) +
    mkf_el(0xBF, b"\x00\x00\x00\x00") +
    mkf_segment(info)
  let (r0, _) = mkf_run_bytes(ok)
  assert_eq(r0.duration, Some(mkf_ns(1000000L)))
  // EBML 头尺寸未知：头分段读 3 次（2、3、7 字节凑齐 12 字节头）就停
  let bad = mkf_id(0x1A45DFA3) + mkf_size_unknown(8) + mkf_segment(info)
  let (r1, run1) = mkf_run_bytes(bad)
  assert_true(r1.duration is None)
  assert_eq(run1.reads, [(0L, 2), (2L, 3), (5L, 7)])
  // 顶层认不出的元素（2 字节 ID + 1 字节尺寸）：头分 2 次读完就停
  let (r2, run2) = mkf_run_bytes(mkf_el(0x6D7A, b"\x00") + mkf_segment(info))
  assert_true(r2.duration is None)
  assert_eq(run2.reads, [(0L, 2), (2L, 1)])
  // 空段：停在段头
  let (r3, run3) = mkf_run_bytes(mkf_ebml("matroska") + mkf_segment(b""))
  assert_true(r3.duration is None)
  assert_eq(r3.tracks.length(), 0)
  // 空段：EBML 头 2 次 + Segment 头 2 次（ID 4 + 尺寸 1 = 5 字节）就停
  assert_eq(run3.reads.length(), 4)
  // 顶层 Void 太多：超过上限就停
  let mut voids = b""
  for _ in 0..<10 {
    voids = voids + mkf_el(0xEC, b"\x00")
  }
  let (r4, run4) = mkf_run_bytes(
    mkf_ebml("matroska") + voids + mkf_segment(info),
  )
  assert_true(r4.duration is None)
  assert_true(run4.reads.length() <= mkv_max_top.to_int() + 2)
}

///|
test "段内：认不出的元素按尺寸跳过；Segment 尺寸未知时延伸到文件尾；未知尺寸的 Cluster 后面不再走" {
  let info = mkf_info(scale=Some(1000000L), duration=Some(4.0))
  let tracks = mkf_tracks(mkf_atrack(1L))
  let junk = mkf_el(0x6D7A, b"\x01\x02\x03\x04\x05") +
    mkf_el(0x5050, mkf_el(0x7B1F, b"")) +
    mkf_el(0xBF, b"\x01\x02\x03\x04")
  let ebml = mkf_ebml("matroska")
  let seg = mkf_el_unknown(0x18538067, info + junk + tracks)
  let file = ebml + seg
  let (r, run) = mkf_run_bytes(file)
  assert_eq(r.duration, Some(mkf_ns(4000000L)))
  assert_eq(r.tracks.length(), 1)
  // junk 的体没人读：没有任何读取起点落在 junk 体内（元素头窗口连带读到的不算）
  let junk_at = ebml.length().to_int64() + 12L + info.length().to_int64()
  // junk 是三个元素（8 + 6 + 6 字节）：只允许在各自元素头处分段读（2 字节 ID 的元素头分两次：0 和 +2），
  // 体不读
  for (at, _) in run.reads {
    if at >= junk_at && at < junk_at + 20L {
      assert_true(
        at == junk_at ||
        at == junk_at + 2L ||
        at == junk_at + 8L ||
        at == junk_at + 10L ||
        at == junk_at + 14L,
      )
    }
  }
  // Info 之后是未知尺寸的 Cluster，Tracks 在它后面：线性走停、又没有 SeekHead，Tracks 读不到
  let seg2 = mkf_segment(info + mkf_el_unknown(0x1F43B675, junk) + tracks)
  let (r2, run2) = mkf_run_bytes(ebml + seg2)
  assert_eq(r2.duration, Some(mkf_ns(4000000L)))
  assert_eq(r2.tracks.length(), 0)
  let cluster_at = ebml.length().to_int64() + 8L + info.length().to_int64()
  for (at, _) in run2.reads {
    assert_true(at < cluster_at + 16L)
  }
}

///|
test "恶意尺寸：Info / Tracks 声明 2^55，只读到段尾（文件尾），读量不超上限" {
  let info = mkf_id(0x1549A966) +
    b"\x01\x80\x00\x00\x00\x00\x00\x00" +
    mkf_el(0x2AD7B1, mkf_uint(1000000L)) +
    mkf_el(0x4489, mkf_f64(6.0))
  let file = mkf_file(info)
  let (r, run) = mkf_run_bytes(file)
  assert_eq(r.duration, Some(mkf_ns(6000000L)))
  // 读量按 min(声明, 剩余, 上限)：文件只有一百来字节
  assert_true(run.bytes < 512L)
  assert_true(run.max_len <= 512)
  // Tracks 声明 2^55：体读到文件尾；里面那个 TrackEntry 自身完整，照报
  let tracks = mkf_id(0x1654AE6B) +
    b"\x01\x80\x00\x00\x00\x00\x00\x00" +
    mkf_track(mkf_el(0xD7, mkf_uint(1L)) + mkf_el(0x83, mkf_uint(1)))
  let (r2, run2) = mkf_run_bytes(mkf_file(tracks))
  assert_eq(r2.tracks.length(), 1)
  assert_true(run2.bytes < 512L)
  // TrackEntry 自己声明 2^55：不完整，不报
  let t_bad = mkf_id(0xAE) +
    b"\x01\x80\x00\x00\x00\x00\x00\x00" +
    mkf_el(0xD7, mkf_uint(1L)) +
    mkf_el(0x83, mkf_uint(1))
  let t_ok = mkf_vtrack(2L, width=None, height=None)
  let (r3, _) = mkf_run_bytes(mkf_file(mkf_tracks(t_bad + t_ok)))
  // 坏条目之后的内容当它不完整：整段 Tracks 里只有后面的好条目？——不：坏条目吞掉后面所有字节
  assert_eq(r3.tracks.length(), 0)
}

// ---------- 截断、预算 ----------

///|
test "截断：任意位置切断都不崩、不越界，只报完整读到的" {
  let file = mkf_file(
    mkf_info(scale=Some(1000000L), duration=Some(3.0)) +
    mkf_tracks(
      mkf_vtrack(1L, width=Some(64L), height=Some(48L)) + mkf_atrack(2L),
    ),
  )
  for cut = 0; cut <= file.length(); cut = cut + 1 {
    let prefix = file[0:cut].to_owned()
    let (r, run) = mkf_run_bytes(prefix)
    assert_eq(r.file_size, cut.to_int64())
    assert_eq(r.container, Matroska("matroska"))
    // 每次读取都落在文件范围内（小文件里头窗口和体会重叠，总读量可以超过文件长）
    for (at, _) in run.reads {
      assert_true(at >= 0L && at <= cut.to_int64())
    }
    assert_true(run.reads.length() < 32)
    assert_eq(run.oob, [])
    assert_true(r.tracks.length() <= 2)
  }
  let (full, _) = mkf_run_bytes(file)
  assert_eq(full.duration, Some(mkf_ns(3000000L)))
  assert_eq(full.tracks.length(), 2)
}

///|
test "读量预算：用尽后读取返回空、按截断处理，总读量不超预算" {
  let file = mkf_file(
    mkf_info(scale=Some(1000000L), duration=Some(3.0)) +
    mkf_tracks(mkf_vtrack(1L, width=Some(64L), height=Some(48L))),
  )
  let (r0, run0) = mkf_run_bytes(file, budget=0L)
  assert_eq(run0.bytes, 0L)
  assert_eq(r0.container, Matroska("matroska"))
  assert_eq(r0.file_size, file.length().to_int64())
  assert_true(r0.duration is None)
  assert_eq(r0.tracks.length(), 0)
  // 只够读 EBML 头（16）和 Segment 头（8）：进段后第一次读元素头就没预算了
  let (r1, run1) = mkf_run_bytes(file, budget=24L)
  assert_eq(run1.bytes, 24L)
  assert_true(r1.duration is None)
  assert_eq(r1.tracks.length(), 0)
  // 预算充足：都在；总读量有界（远小于预算，头窗口与体重叠所以不拿文件长比）
  let (r2, run2) = mkf_run_bytes(file)
  assert_eq(r2.duration, Some(mkf_ns(3000000L)))
  assert_eq(r2.tracks.length(), 1)
  assert_true(run2.bytes < 1024L)
}

// ---------- 大文件 ----------

///|
test "大文件跳读：>4 GiB 虚拟文件，SeekHead 定位 Info / Tracks，4 GiB 的载荷一个字节不读" {
  let gib4 = 4294967296L
  let ebml = mkf_ebml("matroska")
  let info = mkf_info(scale=Some(1000000L), duration=Some(6000.0))
  let tracks = mkf_tracks(
    mkf_vtrack(1L, width=Some(3840L), height=Some(2160L)) + mkf_atrack(2L),
  )
  let info_rel = gib4 + 1000L
  let tracks_rel = info_rel + info.length().to_int64()
  let seg_len = tracks_rel + tracks.length().to_int64()
  // Segment 尺寸定宽 8 字节，头长固定 12
  let seg_hdr = mkf_id(0x18538067) + mkf_size_padded(seg_len, 8)
  let seg_start = ebml.length().to_int64() + 12L
  let seekhead = mkf_seekhead(
    mkf_seek(0x1549A966, info_rel, w=8) + mkf_seek(0x1654AE6B, tracks_rel, w=8),
  )
  let sh_len = seekhead.length().to_int64()
  let cluster = mkf_el_unknown(0x1F43B675, Bytes::makei(16, fn(_) { b'\x00' }))
  assert_true(sh_len + cluster.length().to_int64() < info_rel)
  let total = seg_start + seg_len
  let chunks : Array[(Int64, Bytes)] = [
    (0L, ebml),
    (ebml.length().to_int64(), seg_hdr),
    (seg_start, seekhead),
    (seg_start + sh_len, cluster),
    (seg_start + info_rel, info),
    (seg_start + tracks_rel, tracks),
  ]
  let (r, run) = mkf_run(
    total,
    byte_at=mkf_sparse_byte_at(chunks),
    budget=67108864L,
  )
  assert_eq(r.file_size, total)
  assert_eq(r.duration, Some(mkf_ns(6000000000L)))
  assert_eq(r.tracks.length(), 2)
  assert_eq(mkf_video_of(r, 0).width, 3840)
  assert_eq(mkf_audio_of(r, 0).sample_rate, Some(48000))
  // 码率：文件字节 × 8 ÷ 6 s（6000 tick × 1 ms；时长约分后分母是 1，不触发 1e9 timescale 的溢出误判）
  assert_eq(r.bitrate, Some(total * 8L / 6L))
  // 读取只碰：EBML 头、Segment 头、SeekHead、Cluster 头、Info、Tracks；没有读取落在 4 GiB 的空洞里
  for (at, _) in run.reads {
    let rel = at - seg_start
    assert_true(
      rel < sh_len + 32L ||
      (rel >= info_rel && rel < tracks_rel + tracks.length().to_int64()),
    )
  }
  assert_true(run.reads.length() <= 24)
  assert_eq(run.oob, [])
  assert_true(run.bytes < 4096L)
}

///|
test "大文件跳读：已知尺寸的大 Cluster 按声明跳过，游标直接落到后面的 Info" {
  let gib4 = 4294967296L
  let ebml = mkf_ebml("matroska")
  let info = mkf_info(scale=Some(1000000L), duration=Some(6000.0))
  let tracks = mkf_tracks(mkf_atrack(1L))
  let info_rel = gib4 + 1000L
  let tracks_rel = info_rel + info.length().to_int64()
  let seg_len = tracks_rel + tracks.length().to_int64()
  let seg_hdr = mkf_id(0x18538067) + mkf_size_padded(seg_len, 8)
  let seg_start = ebml.length().to_int64() + 12L
  // Cluster 头 12 字节（ID 4 + 定宽 8 字节尺寸），体就是空洞，正好到 Info
  let cluster_hdr = mkf_id(0x1F43B675) + mkf_size_padded(info_rel - 12L, 8)
  assert_eq(cluster_hdr.length(), 12)
  let total = seg_start + seg_len
  let chunks : Array[(Int64, Bytes)] = [
    (0L, ebml),
    (ebml.length().to_int64(), seg_hdr),
    (seg_start, cluster_hdr),
    (seg_start + info_rel, info),
    (seg_start + tracks_rel, tracks),
  ]
  let (r, run) = mkf_run(
    total,
    byte_at=mkf_sparse_byte_at(chunks),
    budget=67108864L,
  )
  assert_eq(r.duration, Some(mkf_ns(6000000000L)))
  assert_eq(r.tracks.length(), 1)
  // 读 14 次（头分段读）：EBML 头 2 + Segment 头 3 + Cluster 头 3 + Info 头 3 + Info 体 1 + Tracks 头 2 + Tracks 体 1
  assert_eq(run.reads.length(), 14)
  assert_eq(run.oob, [])
  assert_true(run.reads.contains((seg_start, 2)))
  assert_true(run.reads.contains((seg_start + info_rel, 2)))
  for (at, _) in run.reads {
    let rel = at - seg_start
    assert_true(rel < 16L || rel >= info_rel)
  }
  assert_true(run.bytes < 4096L)
}

// ---------- 上限 ----------

///|
test "上限：Info 前堆 5000 个 Void，线性走到 4096 个就停；有 SeekHead 指向 Info 就读得到" {
  let one = mkf_el(0xEC, b"\x00\x00\x00\x00\x00\x00")
  assert_eq(one.length(), 8)
  let arr : Array[Byte] = []
  for _ in 0..<5000 {
    for j = 0; j < one.length(); j = j + 1 {
      arr.push(one[j])
    }
  }
  let voids = Bytes::from_array(arr)
  let info = mkf_info(scale=Some(1000000L), duration=Some(1.0))
  let (r1, run1) = mkf_run_bytes(mkf_file(voids + info))
  assert_true(r1.duration is None)
  assert_true(run1.reads.length() <= mkv_max_elements.to_int() + 8)
  assert_true(run1.bytes <= 4096L * 16L + 1024L)
  // 段首 SeekHead 指向 Info（位置 4 字节定宽）：线性走到上限后按定位读到
  let sh_len = mkf_seekhead(mkf_seek(0x1549A966, 0L, w=4)).length().to_int64()
  let sh = mkf_seekhead(mkf_seek(0x1549A966, sh_len + 40000L, w=4))
  let (r2, run2) = mkf_run_bytes(mkf_file(sh + voids + info))
  assert_eq(r2.duration, Some(mkf_ns(1000000L)))
  assert_true(run2.reads.length() <= mkv_max_elements.to_int() + 20)
}

///|
test "上限：TrackEntry 超过 1024 条只解析前 1024 条" {
  let arr : Array[Byte] = []
  for i = 1; i <= 1500; i = i + 1 {
    let t = mkf_vtrack(i.to_int64(), width=None, height=None)
    for j = 0; j < t.length(); j = j + 1 {
      arr.push(t[j])
    }
  }
  let (r, _) = mkf_run_bytes(mkf_file(mkf_tracks(Bytes::from_array(arr))))
  assert_eq(r.tracks.length(), 1024)
  assert_eq(mkf_video_of(r, 1023).id, 1024)
}

///|
test "Tracks 体超读量上限：只报完整读到的轨，读量不超过上限" {
  let t1 = mkf_vtrack(1L, width=Some(100L), height=Some(100L))
  let t2 = mkf_track(
    mkf_el(0xD7, mkf_uint(2L)) +
    mkf_el(0x83, mkf_uint(2)) +
    mkf_el(0x63A2, Bytes::makei(4700000, fn(_) { b'\x00' })),
  )
  let file = mkf_file(mkf_tracks(t1 + t2))
  let (r, run) = mkf_run_bytes(file)
  assert_eq(r.tracks.length(), 1)
  assert_eq(mkf_video_of(r, 0).id, 1)
  assert_eq(run.max_len, 4194304)
}

// ---------- 第二批：元素头请求夹住、段尾、相邻段、极限虚拟文件 ----------

///|
test "元素头请求按剩余量夹住：文件尾剩几字节只请求几字节，剩 0 不请求；任意截断点都零越界请求" {
  // EBML + Segment(Info + Void)，在每一个位置截断
  let info = mkf_info(scale=Some(1000000L), duration=Some(1.0))
  let full = mkf_file(info + mkf_el(0xEC, b"\x00\x01"))
  let len = full.length().to_int64()
  for cut = 0; cut <= full.length(); cut = cut + 1 {
    let (r, run) = mkf_run_bytes(full[0:cut].to_owned())
    assert_eq(r.file_size, cut.to_int64())
    assert_eq(run.oob, [])
    for (at, want) in run.reads {
      // 不越出文件、不在文件尾再请求、不请求 0 字节、头请求最多 16（体请求另有上限）
      assert_true(at + want.to_int64() <= cut.to_int64())
      assert_true(at < cut.to_int64())
      assert_true(want > 0)
      assert_true(want <= 16 || want <= 4194304)
    }
    assert_true(run.reads.length() < 32)
  }
  // 完整文件：最后一次请求是 Void 的 2 字节头（1 字节 ID + 1 字节尺寸一次读够），头外字节不读、不在文件尾再请求
  let (r, run) = mkf_run_bytes(full)
  assert_eq(r.duration, Some(mkf_ns(1000000L)))
  assert_eq(run.oob, [])
  let last = run.reads[run.reads.length() - 1]
  assert_eq(last, (len - 4L, 2))
  assert_eq(last.1, 2)
  for (at, _) in run.reads {
    assert_true(at < len)
  }
  // 文件在 Info 头中间截断（只剩 ID 的 2 字节）：只请求这 2 字节
  let seg_start = mkf_ebml("matroska").length().to_int64() +
    4L +
    mkf_size(info.length().to_int64()).length().to_int64()
  let cut2 = (seg_start + 2L).to_int()
  let (_, run2) = mkf_run_bytes(full[0:cut2].to_owned())
  assert_eq(run2.oob, [])
  assert_eq(run2.reads[run2.reads.length() - 1], (seg_start, 2))
}

///|
test "已知段尾：走到段尾不再发请求；段尾外的尾部垃圾一个字节不读" {
  let info = mkf_info(scale=Some(1000000L), duration=Some(2.0))
  let tracks = mkf_tracks(mkf_atrack(1L))
  let seg = mkf_segment(info + tracks)
  let seg_end = mkf_ebml("matroska").length().to_int64() +
    seg.length().to_int64()
  let file = mkf_ebml("matroska") + seg + Bytes::makei(300, fn(_) { b'\xEE' })
  let (r, run) = mkf_run_bytes(file)
  assert_eq(r.duration, Some(mkf_ns(2000000L)))
  assert_eq(r.tracks.length(), 1)
  assert_eq(run.oob, [])
  for (at, want) in run.reads {
    assert_true(at + want.to_int64() <= seg_end)
    assert_false(at == seg_end)
  }
}

///|
test "走到段尾仍处理段内合法 SeekHead：Cluster 声明盖住了 Tracks，线性走跳过后按定位读到" {
  let tracks = mkf_tracks(mkf_atrack(1L))
  // 布局：SeekHead(→Tracks at T) | Cluster 头 | Tracks | （Cluster 声明的体一直盖到段尾）
  let cluster_hdr_len = 4L + mkf_size(0L).length().to_int64()
  let placeholder = mkf_seekhead(mkf_seek(0x1654AE6B, 0L))
  let t_pos = placeholder.length().to_int64() + cluster_hdr_len
  let seekhead = mkf_seekhead(mkf_seek(0x1654AE6B, t_pos))
  assert_eq(seekhead.length().to_int64(), placeholder.length().to_int64())
  let seg_body_len = seekhead.length().to_int64() +
    cluster_hdr_len +
    tracks.length().to_int64()
  let cluster_size = seg_body_len -
    seekhead.length().to_int64() -
    cluster_hdr_len
  let cluster = mkf_id(0x1F43B675) + mkf_size(cluster_size)
  let seg_body = seekhead + cluster + tracks
  assert_eq(seg_body.length().to_int64(), seg_body_len)
  let file = mkf_file(seg_body)
  let seg_start = mkf_ebml("matroska").length().to_int64() +
    4L +
    mkf_size(seg_body_len).length().to_int64()
  let seg_end = seg_start + seg_body_len
  let (r, run) = mkf_run_bytes(file)
  assert_eq(r.tracks.length(), 1)
  assert_eq(mkf_audio_of(r, 0).id, 1)
  assert_eq(run.oob, [])
  // SeekHead → Cluster 头（跳到段尾）→ 段尾不再请求 → 按 SeekHead 跳回 Tracks
  assert_true(run.reads.contains((seg_start + t_pos, 2)))
  for (at, _) in run.reads {
    assert_false(at == seg_end)
  }
  assert_true(run.reads.length() <= 20)
}

///|
test "相邻段：第一个 Segment 结束后不再读第二个 Segment" {
  let seg1 = mkf_file(mkf_info(scale=Some(1000000L), duration=Some(3.0)))
  let seg1_end = seg1.length().to_int64()
  let file = seg1 + mkf_segment(mkf_tracks(mkf_atrack(1L)))
  let (r, run) = mkf_run_bytes(file)
  assert_eq(r.duration, Some(mkf_ns(3000000L)))
  assert_eq(r.tracks.length(), 0)
  assert_eq(run.oob, [])
  for (at, want) in run.reads {
    assert_true(at + want.to_int64() <= seg1_end)
  }
}

///|
test "接近 Int64 极限的虚拟文件：未知尺寸与 2^55 已知尺寸的 Segment 都不回绕，读量有界" {
  let i64max = 9223372036854775807L
  let ebml = mkf_ebml("matroska")
  let seg_start = ebml.length().to_int64() + 4L + 8L
  let tracks = mkf_tracks(mkf_atrack(1L))
  let tracks_rel = 1000L
  let info = mkf_info(scale=Some(1000000L), duration=Some(5.0))
  let info_rel = 2000L
  let seekhead = mkf_seekhead(
    mkf_seek(0x1654AE6B, tracks_rel, w=8) + mkf_seek(0x1549A966, info_rel, w=8),
  )
  let sh_len = seekhead.length().to_int64()
  // 先放一个未知尺寸的 Cluster，逼线性走在段尾转 SeekHead
  let cluster = mkf_el_unknown(0x1F43B675, Bytes::makei(16, fn(_) { b'\x00' }))
  assert_true(sh_len + cluster.length().to_int64() < tracks_rel)
  // 未知尺寸 Segment：段尾就是文件尾（Int64 最大值）
  let seg_hdr_unknown = mkf_id(0x18538067) + mkf_size_unknown(8)
  let chunks : Array[(Int64, Bytes)] = [
    (0L, ebml),
    (ebml.length().to_int64(), seg_hdr_unknown),
    (seg_start, seekhead),
    (seg_start + sh_len, cluster),
    (seg_start + tracks_rel, tracks),
    (seg_start + info_rel, info),
  ]
  let (r1, run1) = mkf_run(
    i64max,
    byte_at=mkf_sparse_byte_at(chunks),
    budget=67108864L,
  )
  assert_eq(r1.file_size, i64max)
  assert_eq(r1.duration, Some(mkf_ns(5000000L)))
  assert_eq(r1.tracks.length(), 1)
  assert_eq(run1.oob, [])
  assert_true(run1.bytes < 2048L)
  // 单次请求：头 ≤ 16，体 ≤ Tracks / Info 的体长（几十字节）
  assert_true(run1.max_len <= 64)
  // 已知尺寸 2^55 的 Segment：段尾远在文件内，同样不回绕
  let seg_hdr_big = mkf_id(0x18538067) + mkf_size_padded(36028797018963968L, 8)
  let chunks2 : Array[(Int64, Bytes)] = [
    (0L, ebml),
    (ebml.length().to_int64(), seg_hdr_big),
    (seg_start, seekhead),
    (seg_start + sh_len, cluster),
    (seg_start + tracks_rel, tracks),
    (seg_start + info_rel, info),
  ]
  let (r2, run2) = mkf_run(
    i64max,
    byte_at=mkf_sparse_byte_at(chunks2),
    budget=67108864L,
  )
  assert_eq(r2.duration, Some(mkf_ns(5000000L)))
  assert_eq(r2.tracks.length(), 1)
  assert_eq(run2.oob, [])
  assert_true(run2.bytes < 2048L)
}

// ---------- 第三批：尾部 Tags / Chapters、精确头读、去重、截断、大文件 ----------

///|
fn mkf_tag_keys(r : Report) -> Array[String] {
  let out : Array[String] = []
  for t in r.tags {
    out.push(t.key)
  }
  out
}

///|
/// 文件里 [from, to) 区间内起头的读取次数。
fn mkf_reads_in(run : MkRun, from : Int64, to : Int64) -> Int32 {
  let mut n = 0
  for (at, _) in run.reads {
    if at >= from && at < to {
      n = n + 1
    }
  }
  n
}

///|
test "尾部 Tags / Chapters：Info、Tracks 之后遇 Cluster 先按 SeekHead 跳到段尾读，再回到 Cluster 起点把体一次读完；头分段精确读" {
  let info = mkf_info(
    scale=Some(1000000L),
    duration=Some(2.0),
    extra=mkf_title("T"),
  )
  let tracks = mkf_tracks(mkf_atrack(1L))
  let payload_len = 1000
  let cluster = mkf_el(0x1F43B675, Bytes::makei(payload_len, fn(_) { b'\xAB' }))
  let cluster_hdr_len = 4L +
    mkf_size(payload_len.to_int64()).length().to_int64()
  let tags = mkf_tags(mkf_tag(simple=mkf_simple_tag("K", string=Some("v"))))
  let chapters = mkf_chapters(
    mkf_edition(mkf_atom(0L, end_ns=Some(1000000L), displays=mkf_display("c1"))),
  )
  let sh_len = mkf_seekhead(
      mkf_seek(0x1254C367, 0L, w=2) + mkf_seek(0x1043A770, 0L, w=2),
    )
    .length()
    .to_int64()
  let tags_at = sh_len +
    info.length().to_int64() +
    tracks.length().to_int64() +
    cluster.length().to_int64()
  let chapters_at = tags_at + tags.length().to_int64()
  let seekhead = mkf_seekhead(
    mkf_seek(0x1254C367, tags_at, w=2) + mkf_seek(0x1043A770, chapters_at, w=2),
  )
  assert_eq(seekhead.length().to_int64(), sh_len)
  let seg_body = seekhead + info + tracks + cluster + tags + chapters
  let file = mkf_ebml("matroska") + mkf_segment(seg_body)
  let seg_start = mkf_ebml("matroska").length().to_int64() +
    4L +
    mkf_size(seg_body.length().to_int64()).length().to_int64()
  let (r, run) = mkf_run_bytes(file)
  assert_eq(r.tags.length(), 2)
  assert_eq(mkf_tag_keys(r), ["Title", "K"])
  assert_eq(r.chapters.length(), 1)
  assert_eq(r.chapters[0].title, Some("c1"))
  assert_eq(run.oob, [])
  // Cluster 头：ID 4 + 尺寸 2 = 6 字节，恰好 2 → 3 → 1 三次读（跳读前后各一轮）；体 [头后, 体尾) 恰一次整段读完
  let cluster_at = seg_start +
    sh_len +
    info.length().to_int64() +
    tracks.length().to_int64()
  assert_eq(mkf_reads_in(run, cluster_at, cluster_at + 2L), 2)
  assert_eq(mkf_reads_in(run, cluster_at + 2L, cluster_at + 5L), 2)
  assert_eq(mkf_reads_in(run, cluster_at + 5L, cluster_at + 6L), 2)
  let mut body_reads = 0
  for (at, want) in run.reads {
    if at >= cluster_at && at < cluster_at + cluster.length().to_int64() {
      if at < cluster_at + cluster_hdr_len {
        assert_true(at + want.to_int64() <= cluster_at + cluster_hdr_len)
      } else {
        body_reads = body_reads + 1
        assert_eq(at, cluster_at + cluster_hdr_len)
        assert_eq(want, payload_len)
      }
    }
  }
  assert_eq(body_reads, 1)
  // Tags / Chapters 各按定位读一次（头两段）；mkv4 起跳读完回到被打断处（Cluster 尾＝Tags 位置）接着线性走，
  // 已访问的 Tags / Chapters 各再读一次元素头就按 visited 跳过：各 2 + 2 = 4 次小读，体不重读
  assert_eq(mkf_reads_in(run, seg_start + tags_at, seg_start + tags_at + 5L), 4)
  assert_eq(
    mkf_reads_in(run, seg_start + chapters_at, seg_start + chapters_at + 5L),
    4,
  )
  assert_true(run.reads.length() <= 36)
}

///|
test "没有 SeekHead：尾部 Tags 在 1000 / 1100 个小 Cluster 之后线性找得到（小 Cluster 体各一次有界读，不计连续跳上限；累计字节上限兜底）" {
  let info = mkf_info(scale=Some(1000000L), duration=Some(2.0))
  let tracks = mkf_tracks(mkf_atrack(1L))
  let tags = mkf_tags(mkf_tag(simple=mkf_simple_tag("K", string=Some("v"))))
  let small_cluster = mkf_el(0x1F43B675, b"\x00")
  let mut cl1000 = b""
  for _ in 0..<1000 {
    cl1000 = cl1000 + small_cluster
  }
  let (r1, run1) = mkf_run_bytes(mkf_file(info + tracks + cl1000 + tags))
  assert_eq(mkf_tag_keys(r1), ["K"])
  assert_eq(run1.oob, [])
  // 每个 Cluster 头 2 次小读（ID 4 + 尺寸 1）+ 体 1 次（1 字节）
  assert_true(run1.reads.length() <= 3100)
  assert_true(run1.bytes < 32768L)
  let mut cl1100 = b""
  for _ in 0..<1100 {
    cl1100 = cl1100 + small_cluster
  }
  let (r2, run2) = mkf_run_bytes(mkf_file(info + tracks + cl1100 + tags))
  // 1100 个 1 字节体共 1100 字节，远在累计上限内：全部读完，Tags 照样找得到
  assert_eq(mkf_tag_keys(r2), ["K"])
  assert_eq(run2.oob, [])
  assert_true(run2.reads.length() <= 3400)
}

///|
test "去重：SeekHead 指向的 Tags 线性走已经读过，就不再按定位重读" {
  let info = mkf_info(scale=Some(1000000L), duration=Some(2.0))
  let tracks = mkf_tracks(mkf_atrack(1L))
  let tags = mkf_tags(mkf_tag(simple=mkf_simple_tag("K", string=Some("v"))))
  let cluster = mkf_el(0x1F43B675, b"\x00\x00")
  let sh_len = mkf_seekhead(mkf_seek(0x1254C367, 0L, w=2)).length().to_int64()
  let tags_at = sh_len + info.length().to_int64() + tracks.length().to_int64()
  let seekhead = mkf_seekhead(mkf_seek(0x1254C367, tags_at, w=2))
  let seg_body = seekhead + info + tracks + tags + cluster
  let seg_start = mkf_ebml("matroska").length().to_int64() +
    4L +
    mkf_size(seg_body.length().to_int64()).length().to_int64()
  let (r, run) = mkf_run_bytes(mkf_ebml("matroska") + mkf_segment(seg_body))
  assert_eq(mkf_tag_keys(r), ["K"])
  // Tags 头两段 + 体一次，总共只在 Tags 位置读了 3 次
  assert_eq(
    mkf_reads_in(
      run,
      seg_start + tags_at,
      seg_start + tags_at + tags.length().to_int64(),
    ),
    3,
  )
  assert_eq(run.oob, [])
}

///|
test "未知尺寸的 Tags 不读体；Tags 声明 2^55 只读到段尾且不超上限" {
  let info = mkf_info(scale=Some(1000000L), duration=Some(2.0))
  let tracks = mkf_tracks(mkf_atrack(1L))
  // 未知尺寸 Tags：头读得出但体不读，没有 SeekHead 就停
  let tags_unknown = mkf_id(0x1254C367) +
    mkf_size_unknown(2) +
    mkf_tag(simple=mkf_simple_tag("K", string=Some("v")))
  let seg_body1 = info + tracks + tags_unknown
  let seg_hdr1_len = 4L +
    mkf_size(seg_body1.length().to_int64()).length().to_int64()
  let (r1, run1) = mkf_run_bytes(mkf_ebml("matroska") + mkf_segment(seg_body1))
  assert_eq(r1.tags.length(), 0)
  assert_eq(run1.oob, [])
  let tags_at = mkf_ebml("matroska").length().to_int64() +
    seg_hdr1_len +
    info.length().to_int64() +
    tracks.length().to_int64()
  // 读了 Tags 的头（ID 4 + 未知尺寸 8 = 12 字节，分 2 / 3 / 7 三次），没读体
  assert_eq(mkf_reads_in(run1, tags_at, tags_at + 12L), 3)
  assert_eq(mkf_reads_in(run1, tags_at + 12L, tags_at + 52L), 0)
  // 声明 2^55 的 Tags：体读到段尾，里面的内容照收，单次读量不超过 Tags 上限
  let inner = mkf_tag(simple=mkf_simple_tag("A", string=Some("1"))) +
    mkf_tag(simple=mkf_simple_tag("B", string=Some("2")))
  let tags_big = mkf_id(0x1254C367) +
    mkf_size_padded(36028797018963968L, 8) +
    inner
  let (r2, run2) = mkf_run_bytes(
    mkf_ebml("matroska") + mkf_segment(info + tracks + tags_big),
  )
  assert_eq(mkf_tag_keys(r2), ["A", "B"])
  assert_eq(run2.oob, [])
  assert_true(run2.max_len <= mkv_tags_cap)
}

///|
test "Tags / Chapters 在任意位置截断：零越界、不崩、收进来的一定是完整的前缀" {
  let info = mkf_info(
    scale=Some(1000000L),
    duration=Some(2.0),
    extra=mkf_title("T"),
  )
  let tags = mkf_tags(
    mkf_tag(
      simple=mkf_simple_tag("K1", string=Some("v1")) +
        mkf_simple_tag("K2", string=Some("v2")),
    ),
  )
  let chapters = mkf_chapters(
    mkf_edition(
      mkf_atom(0L, end_ns=Some(1000000L), displays=mkf_display("c1")) +
      mkf_atom(2000000000L, displays=mkf_display("c2")),
    ),
  )
  let file = mkf_file(info + tags + chapters)
  let (full, _) = mkf_run_bytes(file)
  assert_eq(mkf_tag_keys(full), ["Title", "K1", "K2"])
  assert_eq(full.chapters.length(), 2)
  for cut = 0; cut <= file.length(); cut = cut + 1 {
    let (r, run) = mkf_run_bytes(file[0:cut].to_owned())
    assert_eq(run.oob, [])
    assert_true(run.reads.length() < 48)
    assert_true(r.tags.length() <= 3)
    assert_true(r.chapters.length() <= 2)
    for i, t in r.tags {
      assert_eq(t.key, full.tags[i].key)
      assert_eq(t.value, full.tags[i].value)
    }
    for i, c in r.chapters {
      // 起点是完整事实就报；标题若被截断按缺值 None，否则与完整文件一致
      assert_eq(c.start.units, full.chapters[i].start.units)
      assert_true(c.title is None || c.title == full.chapters[i].title)
    }
  }
}

///|
test ">4 GiB 虚拟文件：Tags / Chapters 在段尾按 SeekHead 定位读到，4 GiB 空洞一个字节不读" {
  let gib4 = 4294967296L
  let ebml = mkf_ebml("matroska")
  let info = mkf_info(
    scale=Some(1000000L),
    duration=Some(6.0),
    extra=mkf_title("big"),
  )
  let tracks = mkf_tracks(mkf_atrack(1L))
  let tags = mkf_tags(mkf_tag(simple=mkf_simple_tag("K", string=Some("v"))))
  let chapters = mkf_chapters(
    mkf_edition(mkf_atom(0L, displays=mkf_display("c1"))),
  )
  let tags_rel = gib4 + 1000L
  let chapters_rel = tags_rel + tags.length().to_int64()
  let seg_len = chapters_rel + chapters.length().to_int64()
  let seg_start = ebml.length().to_int64() + 4L + 8L
  // SeekHead 四条（位置 8 字节定宽，长度与数值无关）：先量长度，再算 Info / Tracks 的偏移
  let sh_len = mkf_seekhead(
      mkf_seek(0x1549A966, 0L, w=8) +
      mkf_seek(0x1654AE6B, 0L, w=8) +
      mkf_seek(0x1254C367, 0L, w=8) +
      mkf_seek(0x1043A770, 0L, w=8),
    )
    .length()
    .to_int64()
  let cluster_hdr_len = 4L + 1L + 7L
  let info_rel = sh_len + cluster_hdr_len + 10L
  let tracks_rel = info_rel + info.length().to_int64()
  let seekhead = mkf_seekhead(
    mkf_seek(0x1549A966, info_rel, w=8) +
    mkf_seek(0x1654AE6B, tracks_rel, w=8) +
    mkf_seek(0x1254C367, tags_rel, w=8) +
    mkf_seek(0x1043A770, chapters_rel, w=8),
  )
  assert_eq(seekhead.length().to_int64(), sh_len)
  let cluster_hdr = mkf_id(0x1F43B675) +
    b"\x01" +
    mkf_be(info_rel - sh_len - cluster_hdr_len, 7)
  let seg_hdr = mkf_id(0x18538067) + b"\x01" + mkf_be(seg_len, 7)
  let total = seg_start + seg_len
  let chunks : Array[(Int64, Bytes)] = [
    (0L, ebml),
    (ebml.length().to_int64(), seg_hdr),
    (seg_start, seekhead),
    (seg_start + sh_len, cluster_hdr),
    (seg_start + info_rel, info),
    (seg_start + tracks_rel, tracks),
    (seg_start + tags_rel, tags),
    (seg_start + chapters_rel, chapters),
  ]
  let (r, run) = mkf_run(
    total,
    byte_at=mkf_sparse_byte_at(chunks),
    budget=67108864L,
  )
  assert_eq(r.file_size, total)
  assert_eq(mkf_tag_keys(r), ["Title", "K"])
  assert_eq(r.chapters.length(), 1)
  assert_eq(run.oob, [])
  // 没有读取落进 (Tracks 尾 + 2 字节探头, Tags 头) 之间的空洞
  for (at, want) in run.reads {
    let rel = at - seg_start
    assert_true(
      rel < tracks_rel + tracks.length().to_int64() + 2L ||
      (rel >= tags_rel && rel < chapters_rel + chapters.length().to_int64()),
    )
    assert_true(at + want.to_int64() <= total)
  }
  assert_true(run.bytes < 4096L)
}

///|
test "元素头分段读的形状：先 2 字节，再补到 ID 长度 + 尺寸首字节，再补齐尺寸；非法首字节直接停" {
  assert_eq(mkv_header_next(b""), 2)
  assert_eq(mkv_header_next(b"\xEC"), 1)
  assert_eq(mkv_header_next(b"\xEC\x82"), 0)
  assert_eq(mkv_header_next(b"\x6D"), 2)
  assert_eq(mkv_header_next(b"\x6D\x7A"), 1)
  assert_eq(mkv_header_next(b"\x6D\x7A\x81"), 0)
  assert_eq(mkv_header_next(b"\x1F\x43"), 3)
  assert_eq(mkv_header_next(b"\x1F\x43\xB6\x75"), 1)
  assert_eq(mkv_header_next(b"\x1F\x43\xB6\x75\x81"), 0)
  assert_eq(mkv_header_next(b"\x18\x53\x80\x67"), 1)
  assert_eq(mkv_header_next(b"\x18\x53\x80\x67\x01"), 7)
  assert_eq(
    mkv_header_next(b"\x18\x53\x80\x67\x01\x00\x00\x00\x00\x00\x00\x00"),
    0,
  )
  assert_eq(mkv_header_next(b"\x00"), 0)
  assert_eq(mkv_header_next(b"\x1A\x45\xDF\xA3\x00"), 0)
  assert_eq(mkv_vint_len(0x80), 1)
  assert_eq(mkv_vint_len(0x40), 2)
  assert_eq(mkv_vint_len(0x20), 3)
  assert_eq(mkv_vint_len(0x10), 4)
  assert_eq(mkv_vint_len(0x08), 5)
  assert_eq(mkv_vint_len(0x04), 6)
  assert_eq(mkv_vint_len(0x02), 7)
  assert_eq(mkv_vint_len(0x01), 8)
  assert_eq(mkv_vint_len(0x00), 0)
}

// ---------- fix1：排序 / 文件顺序 / 四类齐后继续 / 键预算 / 残字节归属 ----------

///|
test "fix1：Tags 在 Info 之前按文件顺序排；章节按开始时间排、同起点稳定；四类齐后的第二个 Tags 也收" {
  let tags1 = mkf_tags(mkf_tag(simple=mkf_simple_tag("K1", string=Some("v"))))
  let info = mkf_info(
    scale=Some(1000000L),
    duration=Some(2.0),
    extra=mkf_title("T"),
  )
  let tracks = mkf_tracks(mkf_atrack(1L))
  let chapters = mkf_chapters(
    mkf_edition(
      mkf_atom(3000000000L, displays=mkf_display("c3")) +
      mkf_atom(1000000000L, displays=mkf_display("c1")) +
      mkf_atom(1000000000L, displays=mkf_display("c1b")) +
      mkf_atom(
        2000000000L,
        displays=mkf_display("c2"),
        children=mkf_atom(1500000000L, displays=mkf_display("c2a")),
      ),
    ),
  )
  let tags2 = mkf_tags(mkf_tag(simple=mkf_simple_tag("K2", string=Some("v"))))
  let cluster = mkf_el(0x1F43B675, Bytes::makei(50, fn(_) { b'\xAB' }))
  let (r, run) = mkf_run_bytes(
    mkf_file(tags1 + info + tracks + chapters + cluster + tags2),
  )
  assert_eq(mkf_tag_keys(r), ["K1", "Title", "K2"])
  let titles = (fn() -> Array[String?] {
    let out : Array[String?] = []
    for c in r.chapters {
      out.push(c.title)
    }
    out
  })()
  assert_eq(titles, [
    Some("c1"),
    Some("c1b"),
    Some("c2a"),
    Some("c2"),
    Some("c3"),
  ])
  assert_eq(r.chapters[0].start.units, 1000000000L)
  assert_eq(r.chapters[2].start.units, 1500000000L)
  assert_eq(run.oob, [])
  // 有 SeekHead 只指向 Tags#1 与 Chapters（都在段尾）：跳读完接着线性走，Tags#2 也收到；逆序 + 重复条目不重不漏
  let sh_len = mkf_seekhead(
      mkf_seek(0x1254C367, 0L, w=4) + mkf_seek(0x1043A770, 0L, w=4),
    )
    .length()
    .to_int64()
  let tags1_at = sh_len +
    info.length().to_int64() +
    tracks.length().to_int64() +
    cluster.length().to_int64()
  let chapters_at = tags1_at + tags2.length().to_int64()
  let seekhead = mkf_seekhead(
    mkf_seek(0x1254C367, tags1_at, w=4) + mkf_seek(0x1043A770, chapters_at, w=4),
  )
  assert_eq(seekhead.length().to_int64(), sh_len)
  let (r2, run2) = mkf_run_bytes(
    mkf_file(seekhead + info + tracks + cluster + tags2 + chapters + tags1),
  )
  assert_eq(mkf_tag_keys(r2), ["Title", "K2", "K1"])
  assert_eq(r2.chapters.length(), 5)
  assert_eq(run2.oob, [])
  assert_true(run2.reads.length() <= 40)
}

///|
test "fix1：长父名 × 多子项——键的祖先字节 + 分隔符先核预算再拼，最终键值总量不超 4 MiB，预算不为负" {
  let long_name = mkf_rep_str(60000, 'P')
  let mut leaf = b""
  for i = 1; i <= 300; i = i + 1 {
    leaf = leaf + mkf_simple_tag("c" + i.to_string(), string=Some("v"))
  }
  let mut chain = mkf_simple_tag(long_name, string=Some("pv"), children=leaf)
  for _ in 0..<3 {
    chain = mkf_simple_tag(long_name, string=Some("pv"), children=chain)
  }
  let tags = mkf_tags(mkf_tag(simple=chain))
  let (r, _) = mkf_run_bytes(
    mkf_file(
      mkf_info(scale=Some(1000000L), duration=Some(1.0)) +
      mkf_tracks(mkf_atrack(1L)) +
      tags,
    ),
  )
  let mut total = 0
  for t in r.tags {
    total = total + t.key.length() + t.value.length()
  }
  assert_true(total <= mkv_max_text_total.to_int())
  // 4 层 60000 字节的名字本身就吃掉 24 万预算，祖先开销按字节数计：子项键各 ≈24 万，放得进十几条就到顶
  assert_true(r.tags.length() >= 10 && r.tags.length() < 40)
  assert_eq(r.tags[0].key, long_name)
  // 前 4 条是链上 4 层父项（键逐层加长），第 5 条起是叶子子项：键 = 4 层父名 + 分隔符 + 子名
  assert_eq(r.tags[3].key.length(), 4 * 60000 + 3)
  assert_true(
    r.tags[4].key.has_prefix(
      long_name + "/" + long_name + "/" + long_name + "/" + long_name + "/c",
    ),
  )
  assert_eq(r.tags[4].key.length(), 4 * 60000 + 4 + 2)
}

///|
test "fix1：归属必须可证实——Tag 体尾残字节、Targets 截断 / 空体 / 非法 UID 都不收；完整的文件级照收" {
  let good = mkf_tag(simple=mkf_simple_tag("GOOD", string=Some("v")))
  let dangling = mkf_tag(
    simple=mkf_simple_tag("DANGLING", string=Some("v")) + b"\x63",
  )
  let targets_cut = mkf_tag(
    simple=mkf_simple_tag("TCUT", string=Some("v")),
    targets=Some(mkf_id(0x63C0) + mkf_size(20L) + mkf_id(0x63C5) + b"\x81"),
  )
  let targets_empty_uid = mkf_tag(
    simple=mkf_simple_tag("TEMP", string=Some("v")),
    targets=Some(mkf_targets(raw=mkf_el(0x63C5, b""))),
  )
  let targets_tail = mkf_tag(
    simple=mkf_simple_tag("TTAIL", string=Some("v")),
    targets=Some(mkf_targets() + b"\x63"),
  )
  let half_value = mkf_tag(
    targets=Some(mkf_targets(track_uid=Some(0L))),
    // 只有半截的 TagString（声明 8 字节只给 3 字节）：没有值，不收
    simple=mkf_simple_tag("HALF", raw=mkf_id(0x4487) + mkf_size(8L) + b"abc"),
  )
  let (r, _) = mkf_run_bytes(
    mkf_file(
      mkf_info(scale=Some(1000000L), duration=Some(1.0)) +
      mkf_tracks(mkf_atrack(1L)) +
      mkf_tags(
        good +
        dangling +
        targets_cut +
        targets_empty_uid +
        targets_tail +
        half_value,
      ),
    ),
  )
  assert_eq(mkf_tag_keys(r), ["GOOD"])
}

///|
test "mkv6：Video > Colour > BitsPerChannel 是规范路径——写在 Colour 下读得到；直接挂 Video 下（mkv5 误挪的位置）不读；0 不认" {
  let (r, _) = mkf_run_bytes(
    mkf_file(
      mkf_info(scale=Some(1000000L), duration=Some(1.0)) +
      mkf_tracks(
        mkf_track(
          mkf_el(0xD7, mkf_uint(1L)) +
          mkf_el(0x83, mkf_uint(1)) +
          mkf_el(0x86, b"V_AV1") +
          mkf_el(0xE0, mkf_el(0x55B2, mkf_uint(12L))),
        ) +
        mkf_track(
          mkf_el(0xD7, mkf_uint(2L)) +
          mkf_el(0x83, mkf_uint(1)) +
          mkf_el(0x86, b"V_AV1") +
          mkf_el(0xE0, mkf_el(0x55B0, mkf_el(0x55B2, mkf_uint(12L)))),
        ) +
        mkf_track(
          mkf_el(0xD7, mkf_uint(3L)) +
          mkf_el(0x83, mkf_uint(1)) +
          mkf_el(0x86, b"V_AV1") +
          mkf_el(0xE0, mkf_el(0x55B2, mkf_uint(0L))),
        ),
      ),
    ),
  )
  assert_eq(r.tracks.length(), 3)
  // 轨 1 直接挂 Video 下 → 不读；轨 2 在 Colour 下 → 12；轨 3 值 0 → 不认
  assert_true(mkf_video_of(r, 0).bit_depth is None)
  assert_eq(mkf_video_of(r, 1).bit_depth, Some(12))
  assert_true(mkf_video_of(r, 2).bit_depth is None)
}

///|
test "mkv6：ffmpeg 9.0.2 原生实验 vorbis 编码器真文件的 CodecPrivate 字面量（W/mkv6/samples/vorbis.webm 0x166–0x1AF）——Xiph 三包 → 2 声道 / 44100 / 标称码率 0 → 空" {
  // 02 | lace 1e(30) 10(16) | 01 vorbis … bb 01 | 03 vorbis … 01 | 05 vorbis …（setup 在真文件里共 3247 字节，这里只放前 25）
  let cp = b"\x02\x1e\x10\x01vorbis\x00\x00\x00\x00\x02\x44\xac\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\xbb\x01" +
    b"\x03vorbis\x00\x00\x00\x00\x00\x00\x00\x00\x01" +
    b"\x05vorbis\x1c\x42\x43\x56\x02\x00\x10\x00\x00\x84\x74\x9a\x59\xaa\x01\x22\xcc\x40"
  assert_eq(cp.length(), 74)
  match mkv_vorbis_ident(cp) {
    Some((ch, rate, nom)) => {
      assert_eq(ch, 2)
      assert_eq(rate, 44100L)
      assert_eq(nom, 0L)
    }
    None => fail("真文件的 Xiph 三包应能解出识别头")
  }
  // 轨里不写 Audio 元素：声道 / 采样率只能来自识别头；标称码率 0 → None
  let (r, _) = mkf_run_bytes(
    mkf_file(
      mkf_info(scale=Some(1000000L), duration=Some(1.0)) +
      mkf_tracks(
        mkf_track(
          mkf_el(0xD7, mkf_uint(1L)) +
          mkf_el(0x83, mkf_uint(2)) +
          mkf_el(0x86, b"A_VORBIS") +
          mkf_el(0x63A2, cp),
        ),
      ),
    ),
  )
  let a = mkf_audio_of(r, 0)
  assert_eq(a.channels, Some(2))
  assert_eq(a.sample_rate, Some(44100))
  assert_true(a.bitrate is None)
}

// ---------- mkv4 next：部分 SeekHead 不漏未索引 Tags / 外部章节 / UTF-8 实际字节预算 / CodecPrivate ----------

///|
/// 小端 32 位（OpusHead / Vorbis 识别头用）。
fn mkf_le32(v : Int64) -> Bytes {
  Bytes::makei(4, fn(i) { ((v >> (8 * i)) & 0xFFL).to_int().to_byte() })
}

///|
/// Matroska 的 Vorbis CodecPrivate 封装：0x02 + 识别头长（30 → 1e）+ 注释头长（300 → ff 2d）+ 01/03/05 三个头。
fn mkf_xiph(ident : Bytes) -> Bytes {
  b"\x02\x1e\xff\x2d" +
  ident +
  b"\x03vorbis" +
  Bytes::makei(293, fn(_) { b'\x00' }) +
  b"\x05" +
  Bytes::makei(20, fn(_) { b'\x5a' })
}

///|
test "mkv4：SeekHead 只索引段尾的 Tags#2 时，Cluster 与 Tags#2 之间没进索引的 Tags#1 也要读到（回到被打断处接着走）" {
  let info = mkf_info(scale=Some(1000000L), duration=Some(2.0))
  let tracks = mkf_tracks(mkf_atrack(1L))
  let cluster = mkf_el(0x1F43B675, Bytes::makei(300, fn(_) { b'\xAB' }))
  let tags1 = mkf_tags(
    mkf_tag(simple=mkf_simple_tag("UNINDEXED", string=Some("1"))),
  )
  let tags2 = mkf_tags(
    mkf_tag(simple=mkf_simple_tag("INDEXED", string=Some("2"))),
  )
  let chapters = mkf_chapters(
    mkf_edition(mkf_atom(0L, displays=mkf_display("c"))),
  )
  let sh_len = mkf_seekhead(
      mkf_seek(0x1254C367, 0L, w=4) + mkf_seek(0x1043A770, 0L, w=4),
    )
    .length()
    .to_int64()
  let body_wo = info + tracks + cluster + tags1 + tags2 + chapters
  let tags2_at = sh_len +
    info.length().to_int64() +
    tracks.length().to_int64() +
    cluster.length().to_int64() +
    tags1.length().to_int64()
  let chapters_at = tags2_at + tags2.length().to_int64()
  let seekhead = mkf_seekhead(
    mkf_seek(0x1254C367, tags2_at, w=4) + mkf_seek(0x1043A770, chapters_at, w=4),
  )
  assert_eq(seekhead.length().to_int64(), sh_len)
  let seg_body = seekhead + body_wo
  let seg_start = mkf_ebml("matroska").length().to_int64() +
    4L +
    mkf_size(seg_body.length().to_int64()).length().to_int64()
  let (r, run) = mkf_run_bytes(mkf_ebml("matroska") + mkf_segment(seg_body))
  assert_eq(mkf_tag_keys(r), ["UNINDEXED", "INDEXED"])
  assert_eq(r.chapters.length(), 1)
  assert_eq(run.oob, [])
  // 顺序：Cluster 头 → 跳到 Tags#2（头 + 体）→ 跳到 Chapters → 回到 Cluster 尾 → Tags#1（头 + 体）→ 段尾
  let tags1_at = seg_start +
    sh_len +
    info.length().to_int64() +
    tracks.length().to_int64() +
    cluster.length().to_int64()
  let tags2_abs = seg_start + tags2_at
  let ch_abs = seg_start + chapters_at
  let cend = seg_start +
    sh_len +
    info.length().to_int64() +
    tracks.length().to_int64() +
    cluster.length().to_int64()
  let idx = fn(at : Int64) -> Int32 {
    let mut k = -1
    for i, (a, _) in run.reads {
      if a == at && k < 0 {
        k = i
      }
    }
    k
  }
  assert_true(
    idx(tags2_abs) > 0 &&
    idx(ch_abs) > idx(tags2_abs) &&
    idx(cend) > idx(ch_abs),
  )
  // Tags#1 紧跟 Cluster，所以「回到打断处」那一次读就是 Tags#1 的元素头：排在 Chapters 之后
  assert_eq(tags1_at, cend)
  assert_true(idx(tags1_at) > idx(ch_abs))
  // Tags#2 的体只读一次：跳读时头 2 + 体 1，回到打断处再走时重读头 2 就按 visited 跳过（共 5 次小读）；读量有界
  assert_true(
    mkf_reads_in(run, tags2_abs, tags2_abs + tags2.length().to_int64()) == 5,
  )
  assert_true(run.reads.length() <= 48)
  // 条目逆序且重复（4 条比 2 条长，偏移按 4 条的长度重算）：不重不漏
  let sh_len4 = mkf_seekhead(
      mkf_seek(0x1043A770, 0L, w=4) +
      mkf_seek(0x1254C367, 0L, w=4) +
      mkf_seek(0x1043A770, 0L, w=4) +
      mkf_seek(0x1254C367, 0L, w=4),
    )
    .length()
    .to_int64()
  let tags2_at4 = sh_len4 +
    info.length().to_int64() +
    tracks.length().to_int64() +
    cluster.length().to_int64() +
    tags1.length().to_int64()
  let chapters_at4 = tags2_at4 + tags2.length().to_int64()
  let seekhead_rev = mkf_seekhead(
    mkf_seek(0x1043A770, chapters_at4, w=4) +
    mkf_seek(0x1254C367, tags2_at4, w=4) +
    mkf_seek(0x1043A770, chapters_at4, w=4) +
    mkf_seek(0x1254C367, tags2_at4, w=4),
  )
  let (r2, run2) = mkf_run_bytes(
    mkf_ebml("matroska") + mkf_segment(seekhead_rev + body_wo),
  )
  assert_eq(mkf_tag_keys(r2), ["UNINDEXED", "INDEXED"])
  assert_eq(r2.chapters.length(), 1)
  assert_eq(run2.oob, [])
  let seg_start4 = mkf_ebml("matroska").length().to_int64() +
    4L +
    mkf_size((seekhead_rev + body_wo).length().to_int64()).length().to_int64()
  let tags2_abs4 = seg_start4 + tags2_at4
  assert_eq(
    mkf_reads_in(run2, tags2_abs4, tags2_abs4 + tags2.length().to_int64()),
    5,
  )
  // 条目全指错位置（ID 不符）：跟完也要回到被打断处接着走，Tags#1 / Tags#2 线性都能读到
  let seekhead_bad = mkf_seekhead(
    mkf_seek(0x1043A770, 5L, w=4) + mkf_seek(0x1254C367, 9L, w=4),
  )
  let (r3, run3) = mkf_run_bytes(
    mkf_ebml("matroska") + mkf_segment(seekhead_bad + body_wo),
  )
  assert_eq(mkf_tag_keys(r3), ["UNINDEXED", "INDEXED"])
  assert_eq(r3.chapters.length(), 1)
  assert_eq(run3.oob, [])
  assert_true(run3.reads.length() <= 48)
}

///|
test "mkv4：外部章节引用（ChapterSegmentUID 非 0 / 被截断）连同子章都不登记；UID=0 的父章及其子章照常；有序版本按开始时间排" {
  let ext = mkf_atom(
    5000000000L,
    displays=mkf_display("ext"),
    raw=mkf_el(0x6E67, mkf_uint(777L)) +
      mkf_atom(6000000000L, displays=mkf_display("ext-child")),
  )
  let ext_cut = mkf_atom(
    8000000000L,
    displays=mkf_display("ext-cut"),
    raw=mkf_el(0x6E67, b"\x01"),
  )
  let own = mkf_atom(
    1000000000L,
    displays=mkf_display("own"),
    raw=mkf_el(0x6E67, Bytes::makei(16, fn(_) { b'\x00' })) +
      mkf_atom(1500000000L, displays=mkf_display("own-child")) +
      mkf_atom(
        9000000000L,
        displays=mkf_display("own-grandchild"),
        children=mkf_atom(9500000000L, displays=mkf_display("deep")),
      ),
  )
  let (r, _) = mkf_run_bytes(
    mkf_file(
      mkf_info(scale=Some(1000000L), duration=Some(1.0)) +
      mkf_tracks(mkf_atrack(1L)) +
      mkf_chapters(
        mkf_edition(
          ext +
          mkf_atom(3000000000L, displays=mkf_display("mid")) +
          ext_cut +
          own,
          ordered=true,
        ),
      ),
    ),
  )
  let titles = (fn() -> Array[String?] {
    let out : Array[String?] = []
    for c in r.chapters {
      out.push(c.title)
    }
    out
  })()
  assert_eq(titles, [
    Some("own"),
    Some("own-child"),
    Some("mid"),
    Some("own-grandchild"),
    Some("deep"),
  ])
  assert_eq(r.chapters.length(), 5)
  assert_eq(r.chapters[0].start.units, 1000000000L)
  assert_eq(r.chapters[2].start.units, 3000000000L)
  assert_eq(r.chapters[4].start.units, 9500000000L)
}

///|
test "mkv4：非法 UTF-8 替换后的实际字节计入预算；放不进预算的整条不报（不报半截）；单串超 64 KiB 不报" {
  // 每个值 20000 个孤立续字节 → 解码成 20000 个 U+FFFD = 60000 字节；80 条 ≈ 4.6 MiB > 4 MiB 预算
  let bad = mkf_rep_bytes(20000, '\u{80}')
  let mut simple = b""
  for i = 1; i <= 80; i = i + 1 {
    simple = simple +
      mkf_simple_tag(
        "K" + i.to_string(),
        raw=mkf_id(0x4487) + mkf_size(20000L) + bad,
      )
  }
  // 单串超上限的也不报
  simple = simple + mkf_simple_tag("HUGE", string=Some(mkf_rep_str(70000, 'x')))
  let (r, _) = mkf_run_bytes(
    mkf_file(
      mkf_info(scale=Some(1000000L), duration=Some(1.0)) +
      mkf_tracks(mkf_atrack(1L)) +
      mkf_tags(mkf_tag(simple~)),
    ),
  )
  let mut total = 0
  for t in r.tags {
    // 每个值都是完整的 60000 字节（20000 个 U+FFFD），没有半截
    assert_eq(t.value.length(), 20000)
    total = total + t.key.length() + 60000
  }
  assert_true(total <= mkv_max_text_total.to_int())
  assert_eq(r.tags.length(), (mkv_max_text_total - 1) / 60002)
  assert_false(mkf_tag_keys(r).contains("HUGE"))
}

///|
test "mkv4：CodecPrivate 只在 CodecID 对得上时解释：Opus 原始输入率不当播放率，坏 magic / 版本 / 截断不采信；AV1 位序按规范" {
  let opus_head = b"OpusHead\x01\x02\x38\x01" +
    mkf_le32(16000L) +
    b"\x00\x00\x00"
  let t_opus = mkf_track(
    mkf_el(0xD7, mkf_uint(1L)) +
    mkf_el(0x83, mkf_uint(2)) +
    mkf_el(0x86, b"A_OPUS") +
    mkf_el(0x63A2, opus_head) +
    mkf_el(0xE1, mkf_el(0xB5, mkf_f64(48000.0))),
  )
  // CodecID 排在 CodecPrivate 之后也要能解释（识别头字段都是小端）；Matroska 封装是 Xiph 三包
  // （0x02 + 1e + ff 2d + 识别头 + 300 字节注释头 + 设置头）
  let vorbis = mkf_xiph(
    b"\x01vorbis" +
    mkf_le32(0L) +
    b"\x06" +
    mkf_le32(44100L) +
    mkf_le32(0L) +
    mkf_le32(192000L) +
    mkf_le32(0L) +
    b"\xB8\x01",
  )
  let t_vorbis = mkf_track(
    mkf_el(0xD7, mkf_uint(2L)) +
    mkf_el(0x83, mkf_uint(2)) +
    mkf_el(0x63A2, vorbis) +
    mkf_el(0x86, b"A_VORBIS"),
  )
  // V_AV1：tier 位为 1 不能被当成 high_bitdepth；profile 0 的 4:2:0（ss_x=1 ss_y=1）10 位 → 采信。
  // av1_1 起按规范：seq_tier[0] 只在 seq_level_idx > 7 时读，isobmff 2.3.4 要求 av1C 的 seq_tier_0 SHALL 等于它
  // → 正例改 level 8（byte1 0x08）；旧输入 81 00 CC 00（level 0 + tier 1）自相矛盾 → 留作反例，见下一个用例
  let av1 = mkf_be(0x81, 1) +
    mkf_be(0x08, 1) +
    mkf_be(0xCC, 1) +
    mkf_be(0x00, 1)
  let t_av1 = mkf_track(
    mkf_el(0xD7, mkf_uint(3L)) +
    mkf_el(0x83, mkf_uint(1)) +
    mkf_el(0x86, b"V_AV1") +
    mkf_el(0x63A2, av1),
  )
  // 截断的 AV1（3 字节）：不采信
  let t_av1_cut = mkf_track(
    mkf_el(0xD7, mkf_uint(4L)) +
    mkf_el(0x83, mkf_uint(1)) +
    mkf_el(0x86, b"V_AV1") +
    mkf_el(0x63A2, av1[:3].to_owned()),
  )
  // 伪 CodecPrivate 给非对应编码：不解释
  let t_other = mkf_track(
    mkf_el(0xD7, mkf_uint(5L)) +
    mkf_el(0x83, mkf_uint(2)) +
    mkf_el(0x86, b"A_AAC") +
    mkf_el(0x63A2, opus_head),
  )
  let (r, _) = mkf_run_bytes(
    mkf_file(
      mkf_info(scale=Some(1000000L), duration=Some(1.0)) +
      mkf_tracks(t_opus + t_vorbis + t_av1 + t_av1_cut + t_other),
    ),
  )
  assert_eq(r.tracks.length(), 5)
  let a1 = mkf_audio_of(r, 0)
  assert_eq(a1.channels, Some(2))
  assert_eq(a1.sample_rate, Some(48000))
  let a2 = mkf_audio_of(r, 1)
  assert_eq(a2.channels, Some(6))
  assert_eq(a2.sample_rate, Some(44100))
  assert_eq(a2.bitrate, Some(192000L))
  let v3 = mkf_video_of(r, 0)
  assert_eq(v3.bit_depth, Some(10))
  assert_eq(v3.chroma_subsampling, Some(ChromaFormat::Yuv420))
  let v4 = mkf_video_of(r, 1)
  assert_true(v4.bit_depth is None)
  assert_true(v4.chroma_subsampling is None)
  let a5 = mkf_audio_of(r, 2)
  assert_eq(a5.channels, Some(1))
}

///|
/// av1_1 定点：av1C 的 seq_tier_0 SHALL 等于序列头的 seq_tier[0]，而序列头只在 seq_level_idx > 7 时读 seq_tier（否则为 0）——
/// ① 旧夹具 81 00 CC 00（level 0 + tier 1）自相矛盾 → 位深 / 色度都不采信；
/// ② 对照 81 08 8C 00（level 8、tier 1、high_bitdepth 0）→ 8 位 4:2:0：tier 位为 1 没被当成 high_bitdepth。
/// 夹具复用 mkf_track / mkf_el / mkf_be，走同一套 mkf_run_bytes → mkv 解析层。
test "av1_1：av1C tier/level 一致性——level 0 配 tier 1 不采信；level 8 tier 1 且 high_bitdepth 0 → 8 位 4:2:0" {
  let av1_conflict = mkf_be(0x81, 1) +
    mkf_be(0x00, 1) +
    mkf_be(0xCC, 1) +
    mkf_be(0x00, 1)
  let t_conflict = mkf_track(
    mkf_el(0xD7, mkf_uint(1L)) +
    mkf_el(0x83, mkf_uint(1)) +
    mkf_el(0x86, b"V_AV1") +
    mkf_el(0x63A2, av1_conflict),
  )
  let av1_tier_only = mkf_be(0x81, 1) +
    mkf_be(0x08, 1) +
    mkf_be(0x8C, 1) +
    mkf_be(0x00, 1)
  let t_tier_only = mkf_track(
    mkf_el(0xD7, mkf_uint(2L)) +
    mkf_el(0x83, mkf_uint(1)) +
    mkf_el(0x86, b"V_AV1") +
    mkf_el(0x63A2, av1_tier_only),
  )
  let (r, _) = mkf_run_bytes(
    mkf_file(
      mkf_info(scale=Some(1000000L), duration=Some(1.0)) +
      mkf_tracks(t_conflict + t_tier_only),
    ),
  )
  assert_eq(r.tracks.length(), 2)
  let v1 = mkf_video_of(r, 0)
  assert_true(v1.bit_depth is None)
  assert_true(v1.chroma_subsampling is None)
  let v2 = mkf_video_of(r, 1)
  assert_eq(v2.bit_depth, Some(8))
  assert_eq(v2.chroma_subsampling, Some(ChromaFormat::Yuv420))
}

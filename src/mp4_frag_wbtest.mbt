///|
// MP4 分片白盒：同步路径直接走 iso_top_box（box_start = 顶层真实 pos），核 layout.frags 的逐段归属。
// 夹具自带（白盒包看不到黑盒助手），字节手排，不造媒体。

///|
fn fw_be32(n : Int32) -> Bytes {
  Bytes::from_array([
    ((n >> 24) & 0xFF).to_byte(),
    ((n >> 16) & 0xFF).to_byte(),
    ((n >> 8) & 0xFF).to_byte(),
    (n & 0xFF).to_byte(),
  ])
}

///|
fn fw_be64(n : Int64) -> Bytes {
  Bytes::from_array([
    ((n >> 56) & 0xFF).to_byte(),
    ((n >> 48) & 0xFF).to_byte(),
    ((n >> 40) & 0xFF).to_byte(),
    ((n >> 32) & 0xFF).to_byte(),
    ((n >> 24) & 0xFF).to_byte(),
    ((n >> 16) & 0xFF).to_byte(),
    ((n >> 8) & 0xFF).to_byte(),
    (n & 0xFF).to_byte(),
  ])
}

///|
fn fw_box(t : Bytes, body : Bytes) -> Bytes {
  fw_be32(8 + body.length()) + t + body
}

///|
fn fw_zeros(n : Int32) -> Bytes {
  Bytes::makei(n, fn(_) { b'\x00' })
}

///|
/// tfhd：flags 低 24 位；按位序写 base_data_offset / 描述索引 / 默认时长 / 默认尺寸
fn fw_tfhd(
  id : Int32,
  flags : Int32,
  base~ : Int64 = 0L,
  desc~ : Int32 = 0,
  dur~ : Int32 = 0,
  size~ : Int32 = 0,
) -> Bytes {
  let mut body = fw_be32(flags) + fw_be32(id)
  if (flags & 0x1) != 0 {
    body = body + fw_be64(base)
  }
  if (flags & 0x2) != 0 {
    body = body + fw_be32(desc)
  }
  if (flags & 0x8) != 0 {
    body = body + fw_be32(dur)
  }
  if (flags & 0x10) != 0 {
    body = body + fw_be32(size)
  }
  fw_box(b"tfhd", body)
}

///|
/// trun：flags bit0 data_offset、bit8 时长、bit9 尺寸；条目按需给
fn fw_trun(
  flags : Int32,
  data_offset : Int32,
  durs : Array[Int32],
  sizes : Array[Int32],
  count~ : Int32 = -1,
) -> Bytes {
  let n = if count < 0 { durs.length() } else { count }
  let mut body = fw_be32(flags) + fw_be32(n)
  if (flags & 0x1) != 0 {
    body = body + fw_be32(data_offset)
  }
  let mut rows = b""
  let mut i = 0
  while i < durs.length() {
    if (flags & 0x100) != 0 {
      rows = rows + fw_be32(durs[i])
    }
    if (flags & 0x200) != 0 {
      rows = rows + fw_be32(if i < sizes.length() { sizes[i] } else { 0 })
    }
    i = i + 1
  }
  fw_box(b"trun", body + rows)
}

///|
fn fw_moof(seq : Int32, trafs : Bytes, big~ : Bool = false) -> Bytes {
  let body = fw_box(b"mfhd", fw_zeros(4) + fw_be32(seq)) + trafs
  if big {
    fw_be32(1) + b"moof" + fw_be64(16L + body.length().to_int64()) + body
  } else {
    fw_box(b"moof", body)
  }
}

///|
fn fw_ftyp() -> Bytes {
  fw_box(b"ftyp", b"isom" + fw_zeros(12))
}

///|
fn fw_moov_track(ids : Array[Int32], trex_default : Int32) -> Bytes {
  let mut traks = b""
  let mut trexs = b""
  for id in ids {
    let stbl = fw_box(
      b"stbl",
      fw_box(b"stsd", fw_zeros(4) + fw_be32(1) + fw_box(b"avc1", fw_zeros(78))) +
      fw_box(b"stsc", fw_zeros(8)) +
      fw_box(b"stts", fw_zeros(8)) +
      fw_box(b"stsz", fw_zeros(12)) +
      fw_box(b"stco", fw_zeros(8)),
    )
    traks = traks +
      fw_box(
        b"trak",
        fw_box(
          b"tkhd",
          fw_be32(3) +
          fw_zeros(8) +
          fw_be32(id) +
          fw_zeros(4) +
          fw_zeros(4) +
          fw_zeros(8) +
          fw_zeros(8) +
          fw_zeros(36) +
          fw_zeros(8),
        ) +
        fw_box(
          b"mdia",
          fw_box(
            b"mdhd",
            fw_zeros(4) + fw_zeros(8) + fw_be32(1000) + fw_be32(0) + fw_be32(0),
          ) +
          fw_box(
            b"hdlr",
            fw_zeros(4) + fw_zeros(4) + b"vide" + fw_zeros(12) + b"\x00",
          ) +
          fw_box(b"minf", stbl),
        ),
      )
    trexs = trexs +
      fw_box(
        b"trex",
        fw_zeros(4) +
        fw_be32(id) +
        fw_be32(1) +
        fw_be32(trex_default) +
        fw_zeros(8),
      )
  }
  fw_box(
    b"moov",
    fw_box(
      b"mvhd",
      fw_zeros(4) +
      fw_zeros(8) +
      fw_be32(1000) +
      fw_be32(0) +
      fw_be32(0x00010000) +
      fw_zeros(8) +
      fw_zeros(36) +
      fw_zeros(24) +
      fw_be32(ids.length()),
    ) +
    traks +
    fw_box(b"mvex", trexs),
  )
}

///|
/// 同步路径：与 mp4_wbtest 的 iso_parse 同形，但返回 layout（看 frags / mdats）
fn fw_layout(data : Bytes) -> IsoLayout {
  let layout = iso_layout_default()
  let n = data.length().to_int64()
  let mut pos : Int64 = 0
  while pos + 8 <= n {
    match iso_box_span(data, pos.to_int(), length=n) {
      None => break
      Some((bs, be)) => {
        let typ = iso_fourcc(data, pos.to_int() + 4)
        let body : Bytes? = if typ == "moov" || typ == "moof" {
          Some(data[bs.to_int():be.to_int()].to_owned())
        } else {
          None
        }
        iso_top_box(layout, typ, bs, be, body, box_start=pos)
        pos = be
      }
    }
  }
  layout
}

///|
test "mp4frag1 白盒 L1 moof 起点：8 字节头与 16 字节 largesize 头都用顶层真实 pos——default-base-is-moof 的首样本偏移 = moof 起点 + data_offset；显式 base_data_offset 优先；带符号 data_offset；基准不明 → -1" {
  let ten = [100, 100, 100, 100, 100, 100, 100, 100, 100, 100]
  let sizes = [50, 50, 50, 50, 50, 50, 50, 50, 50, 50]
  let mk = fn(big : Bool, tf : Bytes) -> Bytes {
    let moov = fw_moov_track([1], 100)
    let m = fw_moof(
      1,
      fw_box(b"traf", tf + fw_trun(0x301, 0, ten, sizes)),
      big~,
    )
    let data_off = m.length() + 8
    fw_ftyp() +
    moov +
    fw_moof(1, fw_box(b"traf", tf + fw_trun(0x301, data_off, ten, sizes)), big~) +
    fw_box(b"mdat", fw_zeros(500))
  }
  // 普通 moof：default-base-is-moof → 首样本 = moof 起点 + data_offset = mdat 载荷起点（mdat 盒起点 + 8）
  let d1 = mk(false, fw_tfhd(1, 0x020000))
  let l1 = fw_layout(d1)
  assert_eq(l1.frags.length(), 1)
  assert_eq(l1.frags[0].data_start, (d1.length() - 500).to_int64())
  assert_eq(l1.frags[0].size_total, 500L)
  assert_eq(l1.frags[0].sizes_complete, true)
  assert_eq(iso_frag_payload(l1.frags, 1, l1.mdats), Some(500L))
  // largesize 头的 moof：起点仍是真实 pos（旧实现按 bs − 8 会差 8）
  let d2 = mk(true, fw_tfhd(1, 0x020000))
  let l2 = fw_layout(d2)
  assert_eq(l2.frags.length(), 1)
  assert_eq(l2.frags[0].data_start, (d2.length() - 500).to_int64())
  assert_eq(iso_frag_payload(l2.frags, 1, l2.mdats), Some(500L))
  // 显式 base_data_offset 优先于 default-base-is-moof：base 指向 mdat 载荷起点，data_offset = 0
  let moov = fw_moov_track([1], 100)
  let m3_len = fw_moof(
    1,
    fw_box(
      b"traf",
      fw_tfhd(1, 0x020001, base=0L) + fw_trun(0x301, 0, ten, sizes),
    ),
  ).length()
  let payload3 = (fw_ftyp().length() + moov.length() + m3_len + 8).to_int64()
  let d3 = fw_ftyp() +
    moov +
    fw_moof(
      1,
      fw_box(
        b"traf",
        fw_tfhd(1, 0x020001, base=payload3) + fw_trun(0x301, 0, ten, sizes),
      ),
    ) +
    fw_box(b"mdat", fw_zeros(500))
  let l3 = fw_layout(d3)
  assert_eq(l3.frags[0].data_start, payload3)
  assert_eq(iso_frag_payload(l3.frags, 1, l3.mdats), Some(500L))
  // 带符号 data_offset：base 指到载荷起点 + 100，data_offset = −100 → 回到载荷起点
  let m4_len = fw_moof(
    1,
    fw_box(
      b"traf",
      fw_tfhd(1, 0x000001, base=0L) + fw_trun(0x301, 0, ten, sizes),
    ),
  ).length()
  let payload4 = (fw_ftyp().length() + moov.length() + m4_len + 8).to_int64()
  let d4 = fw_ftyp() +
    moov +
    fw_moof(
      1,
      fw_box(
        b"traf",
        fw_tfhd(1, 0x000001, base=payload4 + 100L) +
        fw_trun(0x301, -100, ten, sizes),
      ),
    ) +
    fw_box(b"mdat", fw_zeros(500))
  let l4 = fw_layout(d4)
  assert_eq(l4.frags[0].data_start, payload4)
  assert_eq(iso_frag_payload(l4.frags, 1, l4.mdats), Some(500L))
  // 恰到 mdat 载荷尾：base = 载荷起点 + 500 − 500（整段）；越界 1 字节：base = 载荷起点 + 1 → 载荷区间越出 mdat 尾 1 字节 → None
  let d4b = fw_ftyp() +
    moov +
    fw_moof(
      1,
      fw_box(
        b"traf",
        fw_tfhd(1, 0x000001, base=payload4 + 1L) + fw_trun(0x301, 0, ten, sizes),
      ),
    ) +
    fw_box(b"mdat", fw_zeros(500))
  let l4b = fw_layout(d4b)
  assert_eq(l4b.frags[0].data_start, payload4 + 1L)
  assert_eq(iso_frag_payload(l4b.frags, 1, l4b.mdats), None)
  // 虚拟大偏移：base = 2^62（远超文件）→ data_start 记得下但不落在任何 mdat → 载荷 None；base 取 Int64 极大值加正偏移 → 先核不加 → -1
  let d4c = fw_ftyp() +
    moov +
    fw_moof(
      1,
      fw_box(
        b"traf",
        fw_tfhd(1, 0x000001, base=4611686018427387904L) +
        fw_trun(0x301, 0, ten, sizes),
      ),
    ) +
    fw_box(b"mdat", fw_zeros(500))
  let l4c = fw_layout(d4c)
  assert_eq(l4c.frags[0].data_start, 4611686018427387904L)
  assert_eq(iso_frag_payload(l4c.frags, 1, l4c.mdats), None)
  let d4d = fw_ftyp() +
    moov +
    fw_moof(
      1,
      fw_box(
        b"traf",
        fw_tfhd(1, 0x000001, base=9223372036854775807L) +
        fw_trun(0x301, 8, ten, sizes),
      ),
    ) +
    fw_box(b"mdat", fw_zeros(500))
  let l4d = fw_layout(d4d)
  assert_eq(l4d.frags[0].data_start, -1L)
  // 基准不明（没有 base、也没置 default-base-is-moof）→ 算不出
  let d5 = fw_ftyp() +
    moov +
    fw_moof(1, fw_box(b"traf", fw_tfhd(1, 0) + fw_trun(0x301, 8, ten, sizes))) +
    fw_box(b"mdat", fw_zeros(500))
  assert_eq(fw_layout(d5).frags[0].data_start, -1L)
}

///|
/// 两轨文件：moov(轨 1、2) + 一个 moof（traf 里 pre + a + trun + b + trun）+ mdat
fn fw_two_traf(a : Bytes, b : Bytes, pre~ : Bytes = b"") -> Bytes {
  let tr = fw_trun(0x0, 0, [], [], count=3)
  fw_ftyp() +
  fw_moov_track([1, 2], 5) +
  fw_moof(1, fw_box(b"traf", pre + a + tr + b + tr)) +
  fw_box(b"mdat", fw_zeros(2000))
}

///|
test "mp4frag1 白盒 L2 段归属：同 traf 两个 tfhd（轨 1 带默认时长 / 尺寸 / 基址，轨 2 什么都不带）→ 轨 2 的分片不继承轨 1 的任何默认值；顺序对调同；tfhd 之前的 trun 归不了轨；显式零 / 字段截断 / 无默认与 trex 回退对照" {
  let tr = fw_trun(0x0, 0, [], [], count=3)
  // 轨 1：默认时长 7、默认尺寸 300、显式 base；轨 2：只有 track_id
  let tf1 = fw_tfhd(1, 0x020019, base=4096L, dur=7, size=300)
  let tf2 = fw_tfhd(2, 0x000000)
  let moov = fw_moov_track([1, 2], 5)
  let l = fw_layout(fw_two_traf(tf1, tf2))
  assert_eq(l.frags.length(), 2)
  // 轨 1 的段：3 条、默认时长 7、尺寸 300×3、data_start -1（trun 不带 data_offset）
  assert_eq(
    (
      l.frags[0].id,
      l.frags[0].count,
      l.frags[0].tfhd_default,
      l.frags[0].size_total,
      l.frags[0].sizes_complete,
    ),
    (1, 3, 7L, 900L, true),
  )
  // 轨 2 的段：不带任何默认 → tfhd_default -1、尺寸算不出（sizes_complete 假）、size_total 0
  assert_eq(
    (
      l.frags[1].id,
      l.frags[1].count,
      l.frags[1].tfhd_default,
      l.frags[1].size_total,
      l.frags[1].sizes_complete,
    ),
    (2, 3, -1L, 0L, false),
  )
  // 轨 2 时长：无 tfhd 默认 → 按 trex 回退（5 × 3）；轨 1 按 tfhd 7 × 3
  assert_eq(iso_frag_total(l.frags, 1, 5), 21L)
  assert_eq(iso_frag_total(l.frags, 2, 5), 15L)
  // 顺序对调：轨 2 在前也不借后面的轨 1
  let lr = fw_layout(fw_two_traf(tf2, tf1))
  assert_eq(
    (lr.frags[0].id, lr.frags[0].tfhd_default, lr.frags[0].sizes_complete),
    (2, -1L, false),
  )
  assert_eq(
    (lr.frags[1].id, lr.frags[1].tfhd_default, lr.frags[1].sizes_complete),
    (1, 7L, true),
  )
  // tfhd 之前的 trun：归不了轨（不借后面的头）；轨 1 的段只含自己后面的 trun
  let lp = fw_layout(
    fw_two_traf(tf1, tf2, pre=fw_trun(0x0, 0, [], [], count=9)),
  )
  assert_eq(lp.frags.length(), 2)
  assert_eq((lp.frags[0].id, lp.frags[0].count), (1, 3))
  // 显式零：tfhd 默认时长显式 0 → 时长就是 0（不往 trex 找）
  let lz = fw_layout(
    fw_ftyp() +
    moov +
    fw_moof(1, fw_box(b"traf", fw_tfhd(1, 0x8, dur=0) + tr)) +
    fw_box(b"mdat", fw_zeros(100)),
  )
  assert_eq(
    (
      lz.frags[0].tfhd_default,
      lz.frags[0].tfhd_dur_bad,
      iso_frag_total(lz.frags, 1, 5),
    ),
    (0L, false, 0L),
  )
  // 字段截断：tfhd 置了 bit3（默认时长）却只装到 track_id → 默认时长没给（-1）→ 按 trex 回退
  let tf_cut = fw_be32(16) + b"tfhd" + fw_be32(0x8) + fw_be32(1)
  let lc = fw_layout(
    fw_ftyp() +
    moov +
    fw_moof(1, fw_box(b"traf", tf_cut + tr)) +
    fw_box(b"mdat", fw_zeros(100)),
  )
  // mp4frag4（#35 纠错）：bit3 置位却截断 → 记坏、值未知：不回退 trex（不再是 15）、不借邻盒字节
  assert_eq(
    (
      lc.frags[0].tfhd_default,
      lc.frags[0].tfhd_dur_bad,
      iso_frag_total(lc.frags, 1, 5),
      iso_frag_durations_complete(lc.frags, 1, 5),
    ),
    (-1L, true, 0L, false),
  )
}

///|
test "mp4frag1 白盒 L3 段内多 trun：全部显式 → 时长 = 各 trun 和、count = 各声明和、parsed = 各解析和；全部回退 → 默认 × 解析和；混着 → durs_mixed、时长 0（算不清）；尺寸每个 trun 各自可证才完整；段内只有第一个带 data_offset 的 trun 定首样本偏移" {
  let moov = fw_moov_track([1], 5)
  let tf = fw_tfhd(1, 0x020000)
  // 两个显式 trun：2 条（10, 20）+ 3 条（30, 40, 50）；尺寸 100 / 200
  let t1 = fw_trun(0x301, 8, [10, 20], [100, 100])
  let t2 = fw_trun(0x300, 0, [30, 40, 50], [200, 200, 200])
  let l = fw_layout(
    fw_ftyp() +
    moov +
    fw_moof(1, fw_box(b"traf", tf + t1 + t2)) +
    fw_box(b"mdat", fw_zeros(1000)),
  )
  assert_eq(l.frags.length(), 1)
  let f = l.frags[0]
  assert_eq(
    (f.count, f.parsed, f.has_explicit, f.durs_mixed, f.explicit_total),
    (5, 5, true, false, 150L),
  )
  assert_eq((f.size_total, f.sizes_complete), (800L, true))
  assert_eq(f.data_start, (fw_ftyp().length() + moov.length() + 8).to_int64())
  assert_eq(f.deltas.length(), 5)
  // 全部回退：tfhd 默认 7 × 解析 5
  let tf7 = fw_tfhd(1, 0x020008, dur=7)
  let r1 = fw_trun(0x0, 0, [], [], count=2)
  let r2 = fw_trun(0x0, 0, [], [], count=3)
  let l2 = fw_layout(
    fw_ftyp() +
    moov +
    fw_moof(1, fw_box(b"traf", tf7 + r1 + r2)) +
    fw_box(b"mdat", fw_zeros(1000)),
  )
  assert_eq(
    (
      l2.frags[0].count,
      l2.frags[0].has_explicit,
      l2.frags[0].durs_mixed,
      iso_frag_total(l2.frags, 1, 5),
    ),
    (5, false, false, 35L),
  )
  // 混着：一个显式 + 一个回退 → 算不清 → 0 → 时长不齐 → 不报时长 / 码率
  let lm = fw_layout(
    fw_ftyp() +
    moov +
    fw_moof(1, fw_box(b"traf", tf7 + t1 + r2)) +
    fw_box(b"mdat", fw_zeros(1000)),
  )
  // mp4frag3 校正（#34）：混着不再一律 0——显式 10+20 = 30 按显式和、回退两条按 tfhd 默认 7 × 3 = 21，各来源可证 → 51、齐全
  assert_eq(
    (
      lm.frags[0].durs_mixed,
      lm.frags[0].has_explicit,
      iso_frag_total(lm.frags, 1, 5),
    ),
    (true, true, 51L),
  )
  assert_eq(iso_frag_durations_complete(lm.frags, 1, 5), true)
  // 尺寸：第二个 trun 不带尺寸又没有 tfhd 默认尺寸 → 不完整（size_total 不猜）
  let ln = fw_layout(
    fw_ftyp() +
    moov +
    fw_moof(1, fw_box(b"traf", tf + t1 + r2)) +
    fw_box(b"mdat", fw_zeros(1000)),
  )
  assert_eq(
    (ln.frags[0].sizes_complete, iso_frag_payload(ln.frags, 1, ln.mdats)),
    (false, None),
  )
  // 第二个 trun 带 data_offset 指向别处：不改变首样本偏移
  let t2_off = fw_trun(0x301, 100, [30, 40, 50], [200, 200, 200])
  let lo = fw_layout(
    fw_ftyp() +
    moov +
    fw_moof(1, fw_box(b"traf", tf + t1 + t2_off)) +
    fw_box(b"mdat", fw_zeros(1000)),
  )
  assert_eq(
    lo.frags[0].data_start,
    (fw_ftyp().length() + moov.length() + 8).to_int64(),
  )
}

///|
test "mp4frag1 白盒 L4 descs 批量：同一 moof 多处 / 多个 moof 指同一轨非 1 → 只标一次；只标对应轨；moov 之前攒的到 moov 再落；空表不扫" {
  let moov = fw_moov_track([1, 2], 1)
  let tf_bad = fw_tfhd(1, 0x2, desc=2)
  let tf_bad2 = fw_tfhd(2, 0x2, desc=3)
  let tr = fw_trun(0x0, 0, [], [], count=1)
  let l = fw_layout(
    fw_ftyp() +
    moov +
    fw_moof(
      1,
      fw_box(b"traf", tf_bad + tr) +
      fw_box(b"traf", tf_bad + tr) +
      fw_box(b"traf", tf_bad2 + tr),
    ) +
    fw_box(b"mdat", fw_zeros(10)),
  )
  assert_eq(l.frags.length(), 3)
  assert_eq(
    (l.traks[0].info.frag_tfhd_bad, l.traks[1].info.frag_tfhd_bad),
    (true, true),
  )
  assert_eq((l.traks[0].info.trex_desc, l.traks[1].info.trex_desc), (1, 1))
  // 没有非 1 的 → 不标
  let lg = fw_layout(
    fw_ftyp() +
    moov +
    fw_moof(1, fw_box(b"traf", fw_tfhd(1, 0x2, desc=1) + tr)) +
    fw_box(b"mdat", fw_zeros(10)),
  )
  assert_eq(lg.traks[0].info.frag_tfhd_bad, false)
  // moof 在 moov 前：先攒着，moov 到了再落
  let lb = fw_layout(
    fw_ftyp() +
    fw_moof(1, fw_box(b"traf", tf_bad + tr)) +
    moov +
    fw_box(b"mdat", fw_zeros(10)),
  )
  assert_eq(
    (lb.traks[0].info.frag_tfhd_bad, lb.traks[1].info.frag_tfhd_bad),
    (true, false),
  )
  assert_eq(lb.frag_descs.length(), 0)
}

///|
/// 两轨文件（mdhd 时长 0）：traf 里自定字节 + mdat（payload）
fn fw_two_track_custom(
  traf : Bytes,
  payload~ : Bytes = fw_zeros(2000),
) -> Bytes {
  fw_ftyp() +
  fw_moov_track([1, 2], 5) +
  fw_moof(1, traf) +
  fw_box(b"mdat", payload)
}

///|
/// 坏 tfhd：体只有 4 字节（track_id 都装不下）
fn fw_tfhd_bad(id : Int32) -> Bytes {
  fw_be32(12) + b"tfhd" + fw_be32(id)
}

///|
/// tfhd 置了 bit0（显式 base）但盒只装到 track_id（base 字段被截）；big=true 时声明体够、字段却只给 4 字节（高位非法：值 ≥ 2^63）
fn fw_tfhd_base_cut(id : Int32, flags : Int32, cut~ : Int32 = 0) -> Bytes {
  let body = fw_be32(flags) + fw_be32(id)
  if cut > 0 {
    fw_be32(cut) + b"tfhd" + body[0:cut - 8].to_owned()
  } else {
    fw_box(b"tfhd", body)
  }
}

///|
/// trun 置了 bit0（data_offset）却只装到 count（可选头被截），行宽 0、声明 count 条
fn fw_trun_head_cut(
  flags : Int32,
  count : Int32,
  body_len~ : Int32 = 8,
) -> Bytes {
  let body = fw_be32(flags) + fw_be32(count)
  fw_be32(8 + body_len) + b"trun" + body[0:body_len].to_owned()
}

///|
test "mp4frag2 白盒 L5 段间 deltas 不串：同 traf 两轨各带显式间隔（轨 1：100、轨 2：40）→ 各自 deltas / 帧率独立；顺序对调同；后段空（只有 tfhd 没 trun）→ 前段 deltas 不被清" {
  let tr100 = fw_trun(0x100, 0, [100, 100, 100], [])
  let tr40 = fw_trun(0x100, 0, [40, 40], [])
  let l = fw_layout(
    fw_two_track_custom(
      fw_box(b"traf", fw_tfhd(1, 0) + tr100 + fw_tfhd(2, 0) + tr40),
    ),
  )
  assert_eq(l.frags.length(), 2)
  assert_eq(
    (l.frags[0].id, l.frags[0].deltas, l.frags[0].explicit_total),
    (1, [100, 100, 100], 300L),
  )
  assert_eq(
    (l.frags[1].id, l.frags[1].deltas, l.frags[1].explicit_total),
    (2, [40, 40], 80L),
  )
  // 顺序对调
  let lr = fw_layout(
    fw_two_track_custom(
      fw_box(b"traf", fw_tfhd(2, 0) + tr40 + fw_tfhd(1, 0) + tr100),
    ),
  )
  assert_eq((lr.frags[0].id, lr.frags[0].deltas), (2, [40, 40]))
  assert_eq((lr.frags[1].id, lr.frags[1].deltas), (1, [100, 100, 100]))
  // 后段只有 tfhd：前段 deltas 原样
  let le = fw_layout(
    fw_two_track_custom(fw_box(b"traf", fw_tfhd(1, 0) + tr100 + fw_tfhd(2, 0))),
  )
  assert_eq(le.frags.length(), 1)
  assert_eq((le.frags[0].id, le.frags[0].deltas), (1, [100, 100, 100]))
}

///|
test "mp4frag2 白盒 L6 坏 tfhd 切断前段：tfhd 体不足 8 字节 → 前段在此收口，其后的 trun 归不了轨（不借前轨）；tfhd 本体在父外 → 同" {
  let trA = fw_trun(0x100, 0, [10, 10], [])
  let trB = fw_trun(0x100, 0, [40, 40, 40], [])
  let l = fw_layout(
    fw_two_track_custom(
      fw_box(b"traf", fw_tfhd(1, 0) + trA + fw_tfhd_bad(2) + trB),
    ),
  )
  assert_eq(l.frags.length(), 1)
  assert_eq(
    (l.frags[0].id, l.frags[0].count, l.frags[0].deltas),
    (1, 2, [10, 10]),
  )
  // 坏 tfhd 在最前：后面的 trun 全归不了轨
  let l0 = fw_layout(
    fw_two_track_custom(fw_box(b"traf", fw_tfhd_bad(1) + trA + trB)),
  )
  assert_eq(l0.frags.length(), 0)
}

///|
test "mp4frag2 白盒 L7 显式 base 非法 / 截断不回退 moof：bit0 + bit17 都置、base 字段被截 → data_start −1；base 值高位置位（≥ 2^63）→ −1；显式 base 合法 → 用它（moof 回退不参与）" {
  let ten = [100, 100, 100, 100, 100, 100, 100, 100, 100, 100]
  let sizes = [50, 50, 50, 50, 50, 50, 50, 50, 50, 50]
  // 字段被截：tfhd 声明 16（头 8 + verflags 4 + id 4），bit0 / bit17 都置
  let tf_cut = fw_tfhd_base_cut(1, 0x020001, cut=16)
  let m = fw_moof(1, fw_box(b"traf", tf_cut + fw_trun(0x301, 16, ten, sizes)))
  let d = fw_ftyp() +
    fw_moov_track([1], 100) +
    m +
    fw_box(b"mdat", fw_zeros(500))
  assert_eq(fw_layout(d).frags[0].data_start, -1L)
  // 高位非法：base = 2^63（u64 读成负）
  let tf_hi = fw_tfhd(1, 0x020001, base=0x8000000000000000L)
  let m2 = fw_moof(1, fw_box(b"traf", tf_hi + fw_trun(0x301, 16, ten, sizes)))
  let d2 = fw_ftyp() +
    fw_moov_track([1], 100) +
    m2 +
    fw_box(b"mdat", fw_zeros(500))
  assert_eq(fw_layout(d2).frags[0].data_start, -1L)
  // 合法显式 base（bit17 也置）：用显式值
  let tf_ok = fw_tfhd(1, 0x020001, base=0L)
  let m3 = fw_moof(1, fw_box(b"traf", tf_ok + fw_trun(0x301, 0, ten, sizes)))
  let payload3 = (fw_ftyp().length() +
  fw_moov_track([1], 100).length() +
  m3.length() +
  8).to_int64()
  let m3b = fw_moof(
    1,
    fw_box(
      b"traf",
      fw_tfhd(1, 0x020001, base=payload3) + fw_trun(0x301, 0, ten, sizes),
    ),
  )
  let d3 = fw_ftyp() +
    fw_moov_track([1], 100) +
    m3b +
    fw_box(b"mdat", fw_zeros(500))
  assert_eq(fw_layout(d3).frags[0].data_start, payload3)
}

///|
test "mp4frag2 白盒 L8 trun 可选头截断不算空行已解析：置了 data_offset 却只装到 count、行宽 0、声明 3 条 → parsed 0、尺寸 / 时长都算不出（不按 3 条回退默认）" {
  let tf7 = fw_tfhd(1, 0x020008, dur=7)
  let tr_cut = fw_trun_head_cut(0x1, 3)
  let l = fw_layout(fw_two_track_custom(fw_box(b"traf", tf7 + tr_cut)))
  assert_eq(l.frags.length(), 1)
  let f = l.frags[0]
  assert_eq((f.count, f.parsed), (3, 0))
  assert_eq(
    (iso_frag_total(l.frags, 1, 5), iso_frag_durations_complete(l.frags, 1, 5)),
    (0L, false),
  )
  assert_eq(iso_frag_payload(l.frags, 1, l.mdats), None)
  // 对照：头完整、行宽 0、声明 3 条 → parsed 3、默认 × 3
  let tr_ok = fw_trun(0x0, 0, [], [], count=3)
  let l2 = fw_layout(fw_two_track_custom(fw_box(b"traf", tf7 + tr_ok)))
  assert_eq((l2.frags[0].parsed, iso_frag_total(l2.frags, 1, 5)), (3, 21L))
}

///|
/// tfhd 带显式描述索引 bit1（desc）；用于核 mp4vc3 截断 trun 的分层事实
fn fw_tfhd_desc(id : Int32, desc : Int32) -> Bytes {
  fw_box(b"tfhd", fw_be32(0x2) + fw_be32(id) + fw_be32(desc))
}

///|
test "mp4frag2 白盒 L11 截断 trun 的分层事实：traf 只包到 trun 头 8（声明 3 条、行宽 4）→ parsed 0、deltas 空、durs_full 假 → 时长算不出（0）；帧率只能靠 trex 兜底（10 → 100）" {
  let tf = fw_tfhd_desc(1, 1)
  let trun_decl = fw_be32(8 + 4 + 12) +
    b"trun" +
    fw_be32(0x100) +
    fw_be32(3) +
    fw_be32(10) +
    fw_be32(20) +
    fw_be32(30)
  // tfhd = 盒头 8 + verflags 4 + id 4 + desc 4 = 20；trun 只留盒头 8 + verflags 4 + count 4 = 16
  let traf = fw_be32(8 + 20 + 16) + b"traf" + tf + trun_decl[0:16].to_owned()
  let l = fw_layout(
    fw_ftyp() +
    fw_moov_track([1], 10) +
    fw_moof(1, traf) +
    fw_box(b"mdat", fw_zeros(100)),
  )
  assert_eq(l.frags.length(), 1)
  let f = l.frags[0]
  assert_eq(
    (f.count, f.parsed, f.deltas.length(), f.durs_full, f.has_explicit),
    (3, 0, 0, false, false),
  )
  assert_eq(
    (
      iso_frag_total(l.frags, 1, 10),
      iso_frag_delta(l.frags, 1),
      iso_frag_default(l.frags, 1, 10),
    ),
    (0L, 0, 10),
  )
}

///|
/// L9 夹具：两 trun 各带 data_offset（second_off < 0 表示第二 trun 不带 data_offset、接着首段末尾）；
/// 首 trun (10,20)/(100,100) 偏移 first_off、第二 trun (30,40,50)/(200,200,200) 偏移 second_off；tfhd 显式 base 指向 mdat 载荷起点
fn fw_l9(
  first_off : Int64,
  second_off : Int64,
  payload~ : Bytes = fw_zeros(2000),
) -> IsoLayout {
  let second = if second_off < 0L {
    fw_trun(0x300, 0, [30, 40, 50], [200, 200, 200])
  } else {
    fw_trun(0x301, second_off.to_int(), [30, 40, 50], [200, 200, 200])
  }
  let t1 = fw_trun(0x301, first_off.to_int(), [10, 20], [100, 100])
  let probe = fw_two_track_custom(
    fw_box(b"traf", fw_tfhd(1, 0x000001, base=0L) + t1 + second),
    payload~,
  )
  let p = (probe.length() - payload.length()).to_int64()
  fw_layout(
    fw_two_track_custom(
      fw_box(b"traf", fw_tfhd(1, 0x000001, base=p) + t1 + second),
      payload~,
    ),
  )
}

///|
test "mp4frag2 白盒 L9 逐 trun 载荷证明：两 trun 各带 data_offset——首段起点 + 总尺寸在 mdat 内、第二段实在 mdat 外 / 与首段重叠 → 载荷 None；合法不连续（间隙）→ 按实际字节求和；第二段不带 data_offset → 接着首段末尾；逆序（第二段在首段之前、不重叠）→ 两段都合法 → 求和；跨两个 mdat 合法 → 求和" {
  // 合法不连续：第二段显式偏移 1000（在首段 [0,200) 之后留 800 间隙）→ 800 字节
  let lg = fw_l9(0L, 1000L)
  assert_eq(
    (lg.frags[0].sizes_complete, iso_frag_payload(lg.frags, 1, lg.mdats)),
    (true, Some(800L)),
  )
  // 第二段实在 mdat 外（mdat 2000）：[1900,2500) 越过尾；首段 [0,200) 与「首段起点 + 总尺寸 800」都在内 → 旧口径会报 800，新口径逐段核 → None
  let lo = fw_l9(0L, 1900L)
  assert_eq(
    (
      lo.frags[0].sizes_complete,
      iso_frag_payload(lo.frags, 1, lo.mdats) is None,
    ),
    (true, true),
  )
  // 与首段重叠：第二段偏移 100 → [100,700) 压着 [0,200) → None
  let lov = fw_l9(0L, 100L)
  assert_eq(iso_frag_payload(lov.frags, 1, lov.mdats), None)
  // 逆序：首段偏移 600 [600,800)、第二段偏移 0 [0,600) → 不重叠、都在 mdat 内 → 求和；首段起点仍是 600
  let lrev = fw_l9(600L, 0L)
  let p_rev = lrev.mdats[0].0
  assert_eq(
    (lrev.frags[0].data_start, iso_frag_payload(lrev.frags, 1, lrev.mdats)),
    (p_rev + 600L, Some(800L)),
  )
  // 第二段不带 data_offset：接着首段末尾 [200,800) → 合法 → 800
  let lc = fw_l9(0L, -1L)
  assert_eq(iso_frag_payload(lc.frags, 1, lc.mdats), Some(800L))
  // 跨 mdat：文件里两个 mdat，两段都落在第二个 mdat 的载荷里 → 两个 mdat 都收、合法 → 求和
  let t1 = fw_trun(0x301, 0, [10, 20], [100, 100])
  let t2 = fw_trun(0x301, 1000, [30, 40, 50], [200, 200, 200])
  let probe = fw_ftyp() +
    fw_moov_track([1], 5) +
    fw_box(b"mdat", fw_zeros(500)) +
    fw_moof(1, fw_box(b"traf", fw_tfhd(1, 0x000001, base=0L) + t1 + t2)) +
    fw_box(b"mdat", fw_zeros(2000))
  let p2 = (probe.length() - 2000).to_int64()
  let lm = fw_layout(
    fw_ftyp() +
    fw_moov_track([1], 5) +
    fw_box(b"mdat", fw_zeros(500)) +
    fw_moof(1, fw_box(b"traf", fw_tfhd(1, 0x000001, base=p2) + t1 + t2)) +
    fw_box(b"mdat", fw_zeros(2000)),
  )
  assert_eq(
    (lm.mdats.length(), iso_frag_payload(lm.frags, 1, lm.mdats)),
    (2, Some(800L)),
  )
}

///|
test "mp4frag2 白盒 L10（mp4frag3 校正：去掉两处假通过——size 未置 bit4 根本没写、两段 0x7FFFFFFF² 本就未溢出、count=-1 实写 0；真溢出 / 真 0xFFFFFFFF 见 mp4frag3 L10）：行宽 0 巨计数（0x7FFFFFFF）两段 → Int32 视图饱和在最大值、时长按默认 × 两段（Int64）" {
  let tf100 = fw_tfhd(1, 0x020008, dur=100, size=0x7FFFFFFF)
  let huge = fw_trun(0x0, 0, [], [], count=0x7FFFFFFF)
  let l = fw_layout(fw_two_track_custom(fw_box(b"traf", tf100 + huge + huge)))
  assert_eq(l.frags.length(), 1)
  let f = l.frags[0]
  assert_eq((f.count, f.parsed), (2147483647, 2147483647))
  assert_eq(iso_frag_total(l.frags, 1, 5), 100L * 2L * 2147483647L)
  // 这条 tfhd 的 0x020008 没置 bit4：默认尺寸没写进文件 → 尺寸算不出（不是因为溢出）
  assert_eq((iso_uint(tf100, 8, 4) & 0x10L, f.sizes_complete), (0L, false))
}

///|
/// trun 原始 count 位型（Int32 的 4 字节补码）：-1 → FF FF FF FF（0xFFFFFFFF）、Int32 最小 → 80 00 00 00；行宽 0、不带条目
fn fw_trun_raw(flags : Int32, count_bits : Int32) -> Bytes {
  fw_be32(8 + 8) + b"trun" + fw_be32(flags) + fw_be32(count_bits)
}

///|
/// tfhd：bit3 默认时长 + bit4 默认尺寸（0x18）+ bit17 default-base-is-moof（0x020000）→ 0x020018
fn fw_tfhd_dur_size(id : Int32, dur : Int32, size : Int32) -> Bytes {
  fw_box(
    b"tfhd",
    fw_be32(0x020018) + fw_be32(id) + fw_be32(dur) + fw_be32(size),
  )
}

///|
test "mp4frag3 白盒 L10 重做：真写默认尺寸（flags 0x020018，字节独立断言）；两段 0x7FFFFFFF 条 × 0x7FFFFFFF 尺寸 = 9223372028264841218 未溢出 → 尺寸完整；三段 = 13835053042397261827 真溢出 → 不完整、载荷 None；count 真写 FF FF FF FF / 80 00 00 00（字节断言）→ 保留 Int64 原值、不按 0、Int32 视图饱和但不冒充；零行宽巨计数不按数量分配（deltas / ranges 只按实际行 / 段）" {
  let big = 0x7FFFFFFF
  let sq = 4611686014132420609L
  // 字节独立断言：tfhd 体 ver/flags = 0x020018、bit4 置位；trun count 四字节
  let tf = fw_tfhd_dur_size(1, 100, big)
  assert_eq(
    (iso_uint(tf, 8, 4), iso_uint(tf, 16, 4), iso_uint(tf, 20, 4)),
    (0x020018L, 100L, 2147483647L),
  )
  let r_ff = fw_trun_raw(0x0, -1)
  // trun 盒：size@0、类型@4、ver/flags@8、count@12（四字节）
  assert_eq(
    (r_ff[12], r_ff[13], r_ff[14], r_ff[15]),
    (b'\xFF', b'\xFF', b'\xFF', b'\xFF'),
  )
  let r_80 = fw_trun_raw(0x0, -2147483648)
  assert_eq(
    (r_80[12], r_80[13], r_80[14], r_80[15]),
    (b'\x80', b'\x00', b'\x00', b'\x00'),
  )
  let one = fw_trun(0x0, 0, [], [], count=big)
  // 两段未溢出：size_total = 2 × (2^31−1)^2 = 9223372028264841218 < Int64 最大值 → 完整
  let l2 = fw_layout(fw_two_track_custom(fw_box(b"traf", tf + one + one)))
  assert_eq(l2.frags.length(), 1)
  assert_eq(
    (l2.frags[0].sizes_complete, l2.frags[0].size_total),
    (true, 2L * sq),
  )
  assert_eq(l2.frags[0].size_total, 9223372028264841218L)
  // 三段真溢出（3 × sq > Int64 最大）→ 不完整、载荷 None
  let l3 = fw_layout(fw_two_track_custom(fw_box(b"traf", tf + one + one + one)))
  assert_eq(
    (
      l3.frags[0].sizes_complete,
      iso_frag_payload(l3.frags, 1, l3.mdats) is None,
    ),
    (false, true),
  )
  // count = 0xFFFFFFFF：Int64 原值 4294967295、不按 0；Int32 视图饱和在 2147483647；时长 100 × 4294967295 可证
  let lff = fw_layout(fw_two_track_custom(fw_box(b"traf", tf + r_ff)))
  assert_eq(lff.frags.length(), 1)
  assert_eq(
    (lff.frags[0].count, lff.frags[0].parsed64, iso_frag_total(lff.frags, 1, 5)),
    (2147483647, 4294967295L, 429496729500L),
  )
  // count = 0x80000000：Int64 原值 2147483648
  let l80 = fw_layout(fw_two_track_custom(fw_box(b"traf", tf + r_80)))
  assert_eq(
    (l80.frags[0].count, l80.frags[0].parsed64, iso_frag_total(l80.frags, 1, 5)),
    (2147483647, 2147483648L, 214748364800L),
  )
  // 零行宽巨计数不按数量分配：deltas 只按实际行（0）、ranges 只按 trun 段数（1 段），不按 42.9 亿条分配；
  // 这段的默认尺寸 × 42.9 亿条 ≈ 9.2e18，区间远超 mdat → 载荷 None（尺寸可证、位置不可证）
  assert_eq(
    (lff.frags[0].deltas.length(), lff.frags[0].ranges.length()),
    (0, 1),
  )
  assert_eq(iso_frag_payload(lff.frags, 1, lff.mdats) is None, true)
}

///|
test "mp4frag3 白盒 L12 时长乘加 / 跨片累加溢出：tfhd 默认 0x7FFFFFFF × 五段 0x7FFFFFFF 条（真值 23058430070662103045，无保护回绕为正 4611685996952551429）→ 0（不报伪时长）；两段未溢出照给；五个 moof 各一段同样拦；混合时长不再一律 0：显式 10+20 与两条默认 40 = 110（双序）、trex 兜底 110、显式零 30、缺回退来源 0" {
  let big = 0x7FFFFFFF
  let tf_d = fw_tfhd(1, 0x020008, dur=big)
  let one = fw_trun(0x0, 0, [], [], count=big)
  // 两段：0x7FFFFFFF × (2 × 0x7FFFFFFF) = 9223372028264841218 未溢出
  let l2 = fw_layout(fw_two_track_custom(fw_box(b"traf", tf_d + one + one)))
  assert_eq(iso_frag_total(l2.frags, 1, 5), 9223372028264841218L)
  // 五段：真值 23058430070662103045 > Int64 最大 → 0（旧实现回绕为正 4611685996952551429）
  let l5 = fw_layout(
    fw_two_track_custom(fw_box(b"traf", tf_d + one + one + one + one + one)),
  )
  assert_eq(iso_frag_total(l5.frags, 1, 5), 0L)
  assert_eq(iso_frag_durations_complete(l5.frags, 1, 5), false)
  // 五个 moof 各一段（跨片累加）：每片 0x7FFFFFFF × 0x7FFFFFFF 未溢出，累加溢出 → 0
  let m1 = fw_moof(1, fw_box(b"traf", tf_d + one))
  let l5m = fw_layout(
    fw_ftyp() +
    fw_moov_track([1], 5) +
    m1 +
    m1 +
    m1 +
    m1 +
    m1 +
    fw_box(b"mdat", fw_zeros(100)),
  )
  assert_eq((l5m.frags.length(), iso_frag_total(l5m.frags, 1, 5)), (5, 0L))
  // 混合时长：显式 [10,20] + 回退两条 × tfhd 默认 40 → 30 + 80 = 110
  let t_exp = fw_trun(0x100, 0, [10, 20], [])
  let t_def = fw_trun(0x0, 0, [], [], count=2)
  let tf40 = fw_tfhd(1, 0x8, dur=40)
  let lm = fw_layout(fw_two_track_custom(fw_box(b"traf", tf40 + t_exp + t_def)))
  assert_eq(
    (
      lm.frags[0].durs_mixed,
      lm.frags[0].has_explicit,
      iso_frag_total(lm.frags, 1, 5),
    ),
    (true, true, 110L),
  )
  // 双序：回退在前
  let lm2 = fw_layout(
    fw_two_track_custom(fw_box(b"traf", tf40 + t_def + t_exp)),
  )
  assert_eq(iso_frag_total(lm2.frags, 1, 5), 110L)
  // trex 兜底：tfhd 不带默认、trex 40 → 110
  let l3 = fw_layout(
    fw_ftyp() +
    fw_moov_track([1], 40) +
    fw_moof(1, fw_box(b"traf", fw_tfhd(1, 0x0) + t_exp + t_def)) +
    fw_box(b"mdat", fw_zeros(100)),
  )
  assert_eq(iso_frag_total(l3.frags, 1, 40), 110L)
  // 显式零：tfhd 默认显式 0 + 显式 [10,20] → 30 + 0 = 30
  let lz = fw_layout(
    fw_two_track_custom(fw_box(b"traf", fw_tfhd(1, 0x8, dur=0) + t_exp + t_def)),
  )
  assert_eq(iso_frag_total(lz.frags, 1, 40), 30L)
  // 缺回退来源：tfhd 无默认、trex 0 → 回退那两条算不出 → 0 → 不齐
  let ln = fw_layout(
    fw_two_track_custom(fw_box(b"traf", fw_tfhd(1, 0x0) + t_exp + t_def)),
  )
  assert_eq(
    (
      iso_frag_total(ln.frags, 1, 0),
      iso_frag_durations_complete(ln.frags, 1, 0),
    ),
    (0L, false),
  )
}

///|
test "mp4frag3 白盒 L13 首 trun 无 data_offset + tfhd 显式合法 base：首段按基址起（不要求 data_offset）、后段显式偏移不替首段；data_offset 为负回到 base 之前 → 不在 mdat → None" {
  let t_sized = fw_trun(0x200, 0, [10, 20], [100, 100])
  let t2 = fw_trun(0x301, 1000, [30, 40, 50], [200, 200, 200])
  let probe = fw_two_track_custom(
    fw_box(b"traf", fw_tfhd(1, 0x000001, base=0L) + t_sized + t2),
  )
  let p = (probe.length() - 2000).to_int64()
  let l = fw_layout(
    fw_two_track_custom(
      fw_box(b"traf", fw_tfhd(1, 0x000001, base=p) + t_sized + t2),
    ),
  )
  assert_eq((l.frags[0].data_start, l.frags[0].ranges.length()), (p, 2))
  assert_eq(iso_frag_payload(l.frags, 1, l.mdats), Some(800L))
  // 后段 data_offset 负到 base 之前：首段仍在 base，后段 [p−600, p) 在 mdat 外 → None
  let t2neg = fw_trun(0x301, -600, [30, 40, 50], [200, 200, 200])
  let lneg = fw_layout(
    fw_two_track_custom(
      fw_box(b"traf", fw_tfhd(1, 0x000001, base=p) + t_sized + t2neg),
    ),
  )
  assert_eq(
    (
      lneg.frags[0].data_start,
      iso_frag_payload(lneg.frags, 1, lneg.mdats) is None,
    ),
    (p, true),
  )
}

///|
/// trun 声明 count 条、只装 rows 字节条目（父内截断：声明多于装得下 → 已解析 < 声明、尺寸不完整）
fn fw_trun_cut(flags : Int32, count : Int32, rows : Bytes) -> Bytes {
  fw_box(b"trun", fw_be32(flags) + fw_be32(count) + rows)
}

///|
test "mp4frag4 白盒 L14 坏段不清已证范围、断链后不从基址重启：首段 [p,p+200) 已证、后段声明 3 行只装 2 行（尺寸不可证）→ 范围保留（章节保护靠它）、载荷 None、首段起点 p、时长缺证 0；第二段 data_offset 负到 base 之前 → 起点算不出，第三段无偏移不得从基址重启（旧：cur=-1 后又取 base → 错报 (p,p+300)），第四段显式偏移重定位 (p+1000,p+1600)" {
  let t1 = fw_trun(0x301, 0, [10, 20], [100, 100])
  let t_bad = fw_trun_cut(0x200, 3, fw_be32(200) + fw_be32(200))
  let probe = fw_two_track_custom(
    fw_box(b"traf", fw_tfhd(1, 0x000001, base=0L) + t1 + t_bad),
  )
  let p = (probe.length() - 2000).to_int64()
  let l = fw_layout(
    fw_two_track_custom(
      fw_box(b"traf", fw_tfhd(1, 0x000001, base=p) + t1 + t_bad),
    ),
  )
  let f = l.frags[0]
  assert_eq(f.ranges, [(p, p + 200L)])
  // 全轨证明另记：有坏段 → ranges_full 假（范围本身保留）
  assert_eq((f.ranges_full, f.tfhd_dur_bad), (false, false))
  assert_eq(
    (f.sizes_complete, iso_frag_payload(l.frags, 1, l.mdats) is None),
    (false, true),
  )
  assert_eq((f.data_start, iso_frag_total(l.frags, 1, 5)), (p, 0L))
  // 断链 → 无偏移段不重启 → 显式偏移重定位
  let t_neg = fw_trun(0x301, -5000, [30], [200])
  let t_small = fw_trun(0x200, 0, [], [150, 150])
  let t_off = fw_trun(0x301, 1000, [40, 50, 60], [200, 200, 200])
  let probe2 = fw_two_track_custom(
    fw_box(
      b"traf",
      fw_tfhd(1, 0x000001, base=0L) + t1 + t_neg + t_small + t_off,
    ),
  )
  let p2 = (probe2.length() - 2000).to_int64()
  let l2 = fw_layout(
    fw_two_track_custom(
      fw_box(
        b"traf",
        fw_tfhd(1, 0x000001, base=p2) + t1 + t_neg + t_small + t_off,
      ),
    ),
  )
  assert_eq(l2.frags[0].ranges, [(p2, p2 + 200L), (p2 + 1000L, p2 + 1600L)])
  assert_eq(l2.frags[0].ranges_full, false)
  // 对照：每段都定位成功 → ranges_full 真、首段起点 p
  let l3 = fw_layout(
    fw_two_track_custom(
      fw_box(b"traf", fw_tfhd(1, 0x000001, base=p2) + t1 + t_off),
    ),
  )
  assert_eq(
    (
      l3.frags[0].ranges_full,
      l3.frags[0].data_start,
      l3.frags[0].ranges.length(),
    ),
    (true, p2, 2),
  )
  assert_eq(
    (l2.frags[0].data_start, iso_frag_payload(l2.frags, 1, l2.mdats) is None),
    (p2, true),
  )
}

///|
/// L15 夹具：给定 tfhd 字节 + 两条无时长行宽 0 的 trun；trex 自定
fn fw_l15_tf(tf : Bytes, trex~ : Int32 = 100) -> IsoLayout {
  let two = fw_trun(0x0, 0, [], [], count=2)
  fw_layout(
    fw_ftyp() +
    fw_moov_track([1], trex) +
    fw_moof(1, fw_box(b"traf", tf + two)) +
    fw_box(b"mdat", fw_zeros(100)),
  )
}

///|
/// bit3 置位、默认时长字段只装 short 字节（0–3）的 tfhd：flags + track_id 照写，盒长按实际（16 + short）
fn fw_tfhd_dur_short(short : Int32) -> Bytes {
  let full = fw_be32(100000)
  fw_box(b"tfhd", fw_be32(0x8) + fw_be32(1) + full[0:short].to_owned())
}

///|
test "mp4frag4 白盒 L15 tfhd 默认时长（#35 纠错版）：只有 bit3 未置才允许回退 trex（100 × 2 = 200）；bit3 置位但字段 0–3 字节 → 保留未知（总 0、不齐），不从邻盒借字节、不报 200；显式零 → 0；0x80000000 × 2 = 4294967296；0xFFFFFFFF × 2 = 8589934590；合法 40 → 80；0xFFFFFFFF × 0xFFFFFFFF 条 → 乘法溢出 → 0（不齐）；相邻轨按自己的来源（轨 2 只有 trex 5 → 10）" {
  // 明确缺省：bit3 未置 → 回退 trex
  assert_eq(iso_frag_total(fw_l15_tf(fw_tfhd(1, 0x0)).frags, 1, 100), 200L)
  // 损坏：bit3 置位、字段 0 / 1 / 2 / 3 字节 → 未知（不是 200）
  for short in 0..<=3 {
    let tf = fw_tfhd_dur_short(short)
    // 另核字节：盒长按实际、fourcc 0x74666864、flags bit3、track_id 1；盒里没有可借的字节
    assert_eq(
      (
        iso_uint(tf, 0, 4),
        iso_uint(tf, 4, 4),
        iso_uint(tf, 8, 4),
        iso_uint(tf, 12, 4),
      ),
      (16L + short.to_int64(), 0x74666864L, 8L, 1L),
    )
    assert_eq(tf.length(), 16 + short)
    let l = fw_l15_tf(tf)
    assert_eq(
      (
        iso_frag_total(l.frags, 1, 100),
        iso_frag_durations_complete(l.frags, 1, 100),
      ),
      (0L, false),
    )
  }
  // 显式零 → 0（零不回退）
  assert_eq(iso_frag_total(fw_l15_tf(fw_tfhd(1, 0x8, dur=0)).frags, 1, 100), 0L)
  // 高位与合法值：u32 原值（Int64），不按 Int32 位型当负数
  assert_eq(
    iso_frag_total(fw_l15_tf(fw_tfhd(1, 0x8, dur=-2147483648)).frags, 1, 100),
    4294967296L,
  )
  assert_eq(
    iso_frag_total(fw_l15_tf(fw_tfhd(1, 0x8, dur=-1)).frags, 1, 100),
    8589934590L,
  )
  assert_eq(
    iso_frag_total(fw_l15_tf(fw_tfhd(1, 0x8, dur=40)).frags, 1, 100),
    80L,
  )
  // 乘法溢出：默认 0xFFFFFFFF × 已解析 0xFFFFFFFF 条（行宽 0）= 1.8e19 > Int64 最大 → 0 → 不齐
  let l_ovf = fw_layout(
    fw_ftyp() +
    fw_moov_track([1], 100) +
    fw_moof(1, fw_box(b"traf", fw_tfhd(1, 0x8, dur=-1) + fw_trun_raw(0x0, -1))) +
    fw_box(b"mdat", fw_zeros(100)),
  )
  assert_eq(
    (
      iso_frag_total(l_ovf.frags, 1, 100),
      iso_frag_durations_complete(l_ovf.frags, 1, 100),
    ),
    (0L, false),
  )
  // 相邻轨：轨 1 默认 0x80000000、轨 2 只有 trex 5 → 各按各的
  let two = fw_trun(0x0, 0, [], [], count=2)
  let l2 = fw_layout(
    fw_two_track_custom(
      fw_box(
        b"traf",
        fw_tfhd(1, 0x8, dur=-2147483648) + two + fw_tfhd(2, 0x0) + two,
      ),
    ),
  )
  assert_eq(
    (iso_frag_total(l2.frags, 1, 5), iso_frag_total(l2.frags, 2, 5)),
    (4294967296L, 10L),
  )
}

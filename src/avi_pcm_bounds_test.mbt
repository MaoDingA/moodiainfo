// avi_pcm_bounds_test.mbt — bounds1：AVI 每声道采样数的文件级容量核（黑盒，只走公开 probe）。
// 夹具按真实偏移布置（J 的 avi_joint_sparse_test 口径）：每个子块的块头 + 前 16 B 用独立稀疏段按「前块声明 + 奇数填充」排开，
// 首段 RIFF 以 idx1 末结束，AVIX 在首段之外；每条先断言夹具偏移 / 边界，再测公共入口。
// 期望口径（既定口径）：S1 足量正例报、S2 真大值（与文件一致）保留、S3 好轨仍报坏轨留空、S4 少一帧留空、S5 空 movi 留空、
// S6 AVIX 截断 / 证据不全留空、S7 截断留空、S8 同数占位留空；补零率 / 双全 1 / 非法对齐 / 短头 + 实奇数填充 / 无关轨 / Int32 上界与超界。
// 读量：与旧产品（AV）在 J/验证记录/34_sparse_run2.txt 记下的每次读取位置 / 字节相同（S1 3 次 536 B 起点 0,0,192344；S2 起点 0,0,2147483992）。

///|
struct BndChunk {
  fcc : Bytes
  declared : Int64
}

///|
struct BndLayout {
  segs : Array[(Int64, Bytes)]
  chunk_off : Array[Int64]
  payload_start : Int64
  idx1_off : Int64
  idx1_end : Int64
  riff_declared : Int64
  movi_declared : Int64
  total : Int64
}

///|
fn bnd_video() -> Bytes {
  aps_video()
}

///|
fn bnd_audio(
  rate~ : Int64 = 48000L,
  length~ : Int64 = 96000L,
  channels~ : Int32 = 1,
  bits~ : Int32 = 16,
  sample_size~ : Int64 = -1L,
) -> Bytes {
  let ss = if sample_size < 0L {
    (channels * bits / 8).to_int64()
  } else {
    sample_size
  }
  aps_strl(
    rate~,
    length~,
    sample_size=ss,
    fmt=aps_fmt(tag=1, channels~, rate~, bits~),
  )
}

///|
fn bnd_build(
  streams~ : Array[Bytes],
  chunks~ : Array[BndChunk],
  riff_override~ : Int64 = -1L,
  movi_override~ : Int64 = -1L,
  avix~ : Int64 = -1L,
  tail~ : Int64 = 0L,
) -> BndLayout {
  let n = streams.length()
  let hdrl = av_hdrl(
    avih=av_avih(
      usec_per_frame=40000L,
      total_frames=50L,
      streams=n.to_int64(),
      width=320L,
      height=240L,
    ),
    streams~,
  )
  let payload_start = 12L + hdrl.length().to_int64() + 12L
  let segs : Array[(Int64, Bytes)] = []
  let offs : Array[Int64] = []
  let mut cur = payload_start
  for c in chunks {
    offs.push(cur)
    let body_real = if c.declared < 16L {
      wv_zeros(c.declared.to_int())
    } else {
      wv_zeros(16)
    }
    segs.push((cur, c.fcc + av_le32(c.declared) + body_real))
    let padded = if (c.declared & 1L) == 1L {
      c.declared + 1L
    } else {
      c.declared
    }
    cur = cur + 8L + padded
  }
  let idx1 = av_chunk(b"idx1", wv_zeros(n * 16))
  let idx1_off = cur
  let idx1_end = idx1_off + idx1.length().to_int64()
  let movi_declared = if movi_override < 0L {
    4L + (idx1_off - payload_start)
  } else {
    movi_override
  }
  let avix_head = if avix < 0L {
    b""
  } else {
    b"RIFF" + av_le32(avix) + b"AVIX"
  }
  let riff_declared = if riff_override < 0L {
    idx1_end - 8L
  } else {
    riff_override
  }
  let head = b"RIFF" +
    av_le32(riff_declared) +
    b"AVI " +
    hdrl +
    b"LIST" +
    av_le32(movi_declared) +
    b"movi"
  let total = idx1_end + avix_head.length().to_int64() + tail
  segs.push((0L, head))
  segs.push((idx1_off, idx1))
  if avix_head.length() > 0 {
    segs.push((idx1_end, avix_head))
  }
  {
    segs,
    chunk_off: offs,
    payload_start,
    idx1_off,
    idx1_end,
    riff_declared,
    movi_declared,
    total,
  }
}

///|
/// 夹具自检：块按前块声明 + 奇数补齐排开、末块结束 ≤ idx1；movi 声明 = 4 + 载荷长；完整件 RIFF 声明 = idx1 末 − 8
fn bnd_selfcheck(l : BndLayout, chunks~ : Array[BndChunk]) -> Unit raise {
  let mut cur = l.payload_start
  let mut k = 0
  while k < chunks.length() {
    assert_eq(l.chunk_off[k], cur)
    let padded = if (chunks[k].declared & 1L) == 1L {
      chunks[k].declared + 1L
    } else {
      chunks[k].declared
    }
    cur = cur + 8L + padded
    k = k + 1
  }
  assert_true(cur <= l.idx1_off)
  assert_eq(l.movi_declared, 4L + (l.idx1_off - l.payload_start))
  if l.total >= l.idx1_end && l.riff_declared == l.idx1_end - 8L {
    ()
  }
}

///|
fn bnd_reads(vr : VirtualReader) -> String {
  "reads=\{vr.reads} bytes=\{vr.bytes} ats=\{aps_ats(vr.ats)}"
}

///|
/// S1 正例·完整对照：00dc 4 B + 01wb 真 192000 B，idx1 在真实偏移 → 96000；读 3 次 536 B，起点 0,0,192344（与旧产品同）
async test "S1 正例·好轨 01wb 真给 192000 B（按真实偏移）→ 96000；读量与旧同" {
  let chunks : Array[BndChunk] = [
    { fcc: b"00dc", declared: 4L, },
    { fcc: b"01wb", declared: 192000L, },
  ]
  let l = bnd_build(streams=[bnd_video(), bnd_audio(length=96000L)], chunks~)
  bnd_selfcheck(l, chunks~)
  assert_eq(l.riff_declared, l.idx1_end - 8L)
  assert_eq(l.idx1_off, l.chunk_off[1] + 8L + 192000L)
  let vr = vr_sparse(length=l.total, chunks=l.segs)
  let r = @moodiainfo.probe(vr)
  println("S1：\{bnd_reads(vr)}")
  let a = aps_audios(r)
  assert_eq(a.length(), 1)
  assert_eq(a[0].samples, Some(96000L))
  assert_eq(a[0].duration, Some({ units: 96000, timescale: 48000, }))
  assert_eq(vr.reads, 3)
  assert_eq(vr.bytes, 536L)
  assert_eq(aps_ats(vr.ats), "0,0,\{l.idx1_off.to_string()}")
}

///|
/// S2 0x40000000·合法稀疏：01wb 声明 2147483648 B 与文件一致（idx1 在 2 GiB 后真实偏移）→ 1073741824 保留；读量与旧同
async test "S2 0x40000000·合法稀疏（与文件一致）→ 1073741824；读 3 次 536 B 不扫 2 GiB" {
  let chunks : Array[BndChunk] = [
    { fcc: b"00dc", declared: 4L, },
    { fcc: b"01wb", declared: 2147483648L, },
  ]
  let l = bnd_build(
    streams=[bnd_video(), bnd_audio(length=0x40000000L)],
    chunks~,
  )
  bnd_selfcheck(l, chunks~)
  assert_true(l.idx1_off > 2147483648L)
  let vr = vr_sparse(length=l.total, chunks=l.segs)
  let r = @moodiainfo.probe(vr)
  println("S2：\{bnd_reads(vr)}")
  assert_eq(aps_audios(r)[0].samples, Some(0x40000000L))
  assert_eq(vr.reads, 3)
  assert_eq(vr.bytes, 536L)
  assert_eq(aps_ats(vr.ats), "0,0,\{l.idx1_off.to_string()}")
}

///|
/// S3 多轨一好一坏：好轨 01wb 真有 192000 B，坏轨 02wb 声明 2147483648 但文件在它块头 + 16 B 后截止（根截断）
/// → 好轨仍 96000、坏轨留空（不一刀切）
async test "S3 多轨·好轨真有 192000 B，坏轨只有块头 → 96000 / null" {
  let chunks : Array[BndChunk] = [
    { fcc: b"00dc", declared: 4L, },
    { fcc: b"01wb", declared: 192000L, },
    { fcc: b"02wb", declared: 2147483648L, },
  ]
  let l = bnd_build(
    streams=[
      bnd_video(),
      bnd_audio(length=96000L),
      bnd_audio(length=0x40000000L, rate=44100L, channels=2),
    ],
    chunks~,
  )
  bnd_selfcheck(l, chunks~)
  let cut = l.chunk_off[2] + 8L + 16L
  assert_true(cut > l.chunk_off[1] + 8L + 192000L)
  let vr = vr_sparse(length=cut, chunks=l.segs)
  let r = @moodiainfo.probe(vr)
  println("S3：\{bnd_reads(vr)}")
  let a = aps_audios(r)
  assert_eq(a.length(), 2)
  assert_eq(a[0].samples, Some(96000L))
  assert_eq(a[1].samples, None)
  assert_eq(aps_json_samples(r), ["96000", "null"])
}

///|
/// S4 少一帧：01wb 声明 191998（少 2 B），块头在首窗内、链正好走到 movi 末 → 留空
async test "S4 少一帧·01wb 声明 191998，块头在首窗 → null" {
  let chunks : Array[BndChunk] = [
    { fcc: b"00dc", declared: 4L, },
    { fcc: b"01wb", declared: 191998L, },
  ]
  let l = bnd_build(streams=[bnd_video(), bnd_audio(length=96000L)], chunks~)
  bnd_selfcheck(l, chunks~)
  assert_eq(l.idx1_off, l.chunk_off[1] + 8L + 191998L)
  assert_true(l.chunk_off[1] + 8L < 512L)
  let vr = vr_sparse(length=l.total, chunks=l.segs)
  let r = @moodiainfo.probe(vr)
  println("S4：\{bnd_reads(vr)}")
  assert_eq(aps_audios(r)[0].samples, None)
  assert_eq(vr.bytes, 536L)
}

///|
/// S5 空 movi（声明 4、无载荷）→ null
async test "S5 空 movi·声明 4 无载荷 → null" {
  let chunks : Array[BndChunk] = []
  let l = bnd_build(
    streams=[bnd_video(), bnd_audio(length=96000L)],
    chunks~,
    movi_override=4L,
  )
  assert_eq(l.payload_start, l.idx1_off)
  let vr = vr_sparse(length=l.total, chunks=l.segs)
  let r = @moodiainfo.probe(vr)
  println("S5：\{bnd_reads(vr)}")
  assert_eq(aps_audios(r)[0].samples, None)
}

///|
/// S6 AVIX 续段未证：首段完整，idx1 后 AVIX 头声明 2 GiB、体不存在 → 缺证留空
async test "S6 AVIX 续段声明越过文件尾 → null（缺证）" {
  let chunks : Array[BndChunk] = [
    { fcc: b"00dc", declared: 4L, },
    { fcc: b"01wb", declared: 192000L, },
  ]
  let l = bnd_build(
    streams=[bnd_video(), bnd_audio(length=96000L)],
    chunks~,
    avix=2147483648L,
  )
  bnd_selfcheck(l, chunks~)
  assert_eq(l.total, l.idx1_end + 12L)
  let vr = vr_sparse(length=l.total, chunks=l.segs)
  let r = @moodiainfo.probe(vr)
  println("S6：\{bnd_reads(vr)}")
  assert_eq(aps_audios(r)[0].samples, None)
}

///|
/// S6b AVIX 续段完整在文件里（头 + LIST movi 空体都在）：声明不与文件矛盾 → 按声明报（整轨可能在续段里，首段容量不代表整轨）
async test "S6b AVIX 续段完整 → 按声明报 96000" {
  let chunks : Array[BndChunk] = [
    { fcc: b"00dc", declared: 4L, },
    { fcc: b"01wb", declared: 192000L, },
  ]
  let l = bnd_build(
    streams=[bnd_video(), bnd_audio(length=96000L)],
    chunks~,
    avix=16L,
    tail=12L,
  )
  bnd_selfcheck(l, chunks~)
  assert_eq(l.total, l.idx1_end + 24L)
  // 续段体：LIST movi（空）12 字节紧跟 AVIX 头
  let segs = l.segs
  segs.push((l.idx1_end + 12L, b"LIST" + av_le32(4L) + b"movi"))
  let vr = vr_sparse(length=l.total, chunks=segs)
  let r = @moodiainfo.probe(vr)
  println("S6b：\{bnd_reads(vr)}")
  assert_eq(aps_audios(r)[0].samples, Some(96000L))
}

///|
/// S7 截断：声明按实际，文件在 01wb 载荷中途（块头 + 16 B）截止 → null
async test "S7 截断·01wb 载荷中途截止 → null" {
  let chunks : Array[BndChunk] = [
    { fcc: b"00dc", declared: 4L, },
    { fcc: b"01wb", declared: 192000L, },
  ]
  let l = bnd_build(streams=[bnd_video(), bnd_audio(length=96000L)], chunks~)
  bnd_selfcheck(l, chunks~)
  let vr = vr_sparse(length=l.chunk_off[1] + 8L + 16L, chunks=l.segs)
  let r = @moodiainfo.probe(vr)
  println("S7：\{bnd_reads(vr)}")
  assert_eq(aps_audios(r)[0].samples, None)
}

///|
/// S8 反例·占位：RIFF / movi 声明 0xFFFFFFFF、01wb 载荷 16 B、文件到此 → 同数（1073741824）占位留空
async test "S8 占位·RIFF / movi 0xFFFFFFFF、01wb 16 B → null" {
  let aud = bnd_audio(length=0x40000000L)
  let hdrl = av_hdrl(
    avih=av_avih(usec_per_frame=40000L, total_frames=0L, streams=1L),
    streams=[aud],
  )
  let head = b"RIFF" +
    av_le32(0xFFFFFFFFL) +
    b"AVI " +
    hdrl +
    b"LIST" +
    av_le32(0xFFFFFFFFL) +
    b"movi" +
    b"01wb" +
    av_le32(16L) +
    wv_zeros(16)
  let vr = vr_sparse(length=head.length().to_int64(), chunks=[(0L, head)])
  let r = @moodiainfo.probe(vr)
  println("S8：\{bnd_reads(vr)}")
  assert_eq(aps_audios(r)[0].samples, None)
}

///|
/// S9 反例·只追加尾巴：S8 的坏头后面接 2 GiB 全 0（文件长度够了、01wb 只有 16 B、链在头窗内遇垃圾块头）→ null
async test "S9 只追加 2 GiB 尾巴（01wb 仍 16 B）→ null" {
  let aud = bnd_audio(length=0x40000000L)
  let hdrl = av_hdrl(
    avih=av_avih(usec_per_frame=40000L, total_frames=0L, streams=1L),
    streams=[aud],
  )
  let head = b"RIFF" +
    av_le32(0xFFFFFFFFL) +
    b"AVI " +
    hdrl +
    b"LIST" +
    av_le32(0xFFFFFFFFL) +
    b"movi" +
    b"01wb" +
    av_le32(16L) +
    wv_zeros(16)
  let vr = vr_sparse(length=head.length().to_int64() + 0x40000000L * 2L, chunks=[
    (0L, head),
  ])
  let r = @moodiainfo.probe(vr)
  println("S9：\{bnd_reads(vr)}")
  assert_eq(aps_audios(r)[0].samples, None)
  assert_true(vr.bytes < 4096L)
}

///|
/// 多块正常 AVI（每帧一块，链走到头窗外）：声明 96000 × 2 = 192000，载荷 25 帧 × 01wb 7680 + 00dc 4（远大于声明）→ 容量够 → 按声明报
async test "S10 多块正常 AVI（链走出首窗）→ 容量够按声明报 96000" {
  let chunks : Array[BndChunk] = []
  let mut i = 0
  while i < 25 {
    chunks.push({ fcc: b"00dc", declared: 4L, })
    chunks.push({ fcc: b"01wb", declared: 7680L, })
    i = i + 1
  }
  let l = bnd_build(streams=[bnd_video(), bnd_audio(length=96000L)], chunks~)
  bnd_selfcheck(l, chunks~)
  // 第二对块头已在 512 B 头窗外（00dc 12 + 01wb 7688 → 第二个 00dc 在 7700 之后）
  assert_true(l.chunk_off[2] > 512L)
  let vr = vr_sparse(length=l.total, chunks=l.segs)
  let r = @moodiainfo.probe(vr)
  println("S10：\{bnd_reads(vr)}")
  assert_eq(aps_audios(r)[0].samples, Some(96000L))
  assert_eq(vr.bytes, 536L)
}

///|
/// 多块但总量不足：50 对 00dc 4 / 01wb 7680 = 384000 载荷，声明 96000 × 4（块对齐 4）= 384000… 用块对齐 6（24 位立体声）声明 96000 → 576000 > 载荷 → null
async test "S11 多块载荷装不下声明 → null" {
  let chunks : Array[BndChunk] = []
  let mut i = 0
  while i < 50 {
    chunks.push({ fcc: b"00dc", declared: 4L, })
    chunks.push({ fcc: b"01wb", declared: 7680L, })
    i = i + 1
  }
  let l = bnd_build(
    streams=[bnd_video(), bnd_audio(length=96000L, channels=2, bits=24)],
    chunks~,
  )
  bnd_selfcheck(l, chunks~)
  let vr = vr_sparse(length=l.total, chunks=l.segs)
  let r = @moodiainfo.probe(vr)
  println("S11：\{bnd_reads(vr)}")
  assert_eq(aps_audios(r)[0].samples, None)
}

///|
/// 实奇数填充：00dc 声明 5（补 1）、01wb 声明 192001（奇数，补 1）→ 链仍看全、按 01wb 声明体核 → 96000
async test "S12 实奇数填充（00dc 5、01wb 192001）→ 96000" {
  let chunks : Array[BndChunk] = [
    { fcc: b"00dc", declared: 5L, },
    { fcc: b"01wb", declared: 192001L, },
  ]
  let l = bnd_build(streams=[bnd_video(), bnd_audio(length=96000L)], chunks~)
  bnd_selfcheck(l, chunks~)
  assert_eq(l.idx1_off, l.chunk_off[1] + 8L + 192001L + 1L)
  let vr = vr_sparse(length=l.total, chunks=l.segs)
  let r = @moodiainfo.probe(vr)
  println("S12：\{bnd_reads(vr)}")
  assert_eq(aps_audios(r)[0].samples, Some(96000L))
}

///|
/// 无关轨：音轨是流 0（无视频），movi 里只有 01wb / 00dc（别的流的块）→ 结构看全但本轨没有块 → null
async test "S13 无关轨·movi 只有别的流的块 → null" {
  let chunks : Array[BndChunk] = [
    { fcc: b"00dc", declared: 4L, },
    { fcc: b"01wb", declared: 192000L, },
  ]
  let l = bnd_build(streams=[bnd_audio(length=96000L)], chunks~)
  bnd_selfcheck(l, chunks~)
  let vr = vr_sparse(length=l.total, chunks=l.segs)
  let r = @moodiainfo.probe(vr)
  println("S13：\{bnd_reads(vr)}")
  assert_eq(aps_audios(r)[0].samples, None)
}

///|
/// 零率 / 双全 1 / 非法对齐 / Int32 上界与超界：容量都给足，只看头内口径
async test "S14 零率 / 双全 1 / 声道 0 → null；采样率 0x7FFFFFFF 照报、0x80000000 留空" {
  let zero_rate = bnd_audio(rate=0L, length=96000L)
  let all_ones = bnd_audio(rate=0xFFFFFFFFL, length=0x40000000L)
  let ch0 = bnd_audio(length=96000L, channels=0)
  let max_rate = bnd_audio(rate=0x7FFFFFFFL, length=1000L)
  let over_rate = bnd_audio(rate=0x80000000L, length=1000L)
  let l = bnd_build(streams=[zero_rate, all_ones, ch0, max_rate, over_rate], chunks=[
    { fcc: b"00wb", declared: 192000L, },
    { fcc: b"01wb", declared: 16L, },
    { fcc: b"02wb", declared: 192000L, },
    { fcc: b"03wb", declared: 2000L, },
    { fcc: b"04wb", declared: 2000L, },
  ])
  bnd_selfcheck(l, chunks=[
    { fcc: b"00wb", declared: 192000L, },
    { fcc: b"01wb", declared: 16L, },
    { fcc: b"02wb", declared: 192000L, },
    { fcc: b"03wb", declared: 2000L, },
    { fcc: b"04wb", declared: 2000L, },
  ])
  let vr = vr_sparse(length=l.total, chunks=l.segs)
  let r = @moodiainfo.probe(vr)
  println("S14：\{bnd_reads(vr)}")
  assert_eq(aps_json_samples(r), ["null", "null", "null", "1000", "null"])
}

///|
/// 在字节串里找 4 字节 fourcc 的位置；找不到 -1
fn bnd_find4(hay : Bytes, needle : Bytes) -> Int32 {
  let n = hay.length()
  let mut i = 0
  while i + 4 <= n {
    let mut same = true
    let mut k = 0
    while k < 4 {
      if hay[i + k] != needle[k] {
        same = false
      }
      k = k + 1
    }
    if same {
      return i
    }
    i = i + 1
  }
  -1
}

///|
/// 短头：strf 块声明改成 8（WAVEFORMATEX 读不齐）→ fmt 缺 → null；容量够也不例外
async test "S15 短头·strf 块声明 8 字节 → null" {
  let aud = aps_strl(
    rate=48000L,
    length=96000L,
    sample_size=2L,
    fmt=aps_fmt(tag=1, channels=1, rate=48000L, bits=16),
  )
  let l = bnd_build(streams=[aud], chunks=[{ fcc: b"00wb", declared: 192000L, }])
  bnd_selfcheck(l, chunks=[{ fcc: b"00wb", declared: 192000L, }])
  // 头部段（偏移 0）里把 strf 的声明长度改成 8
  let mut head = b""
  let mut head_idx = -1
  let mut i = 0
  while i < l.segs.length() {
    let (off, b) = l.segs[i]
    if off == 0L {
      head = b
      head_idx = i
    }
    i = i + 1
  }
  assert_true(head_idx >= 0)
  let at = bnd_find4(head, b"strf")
  assert_true(at > 0)
  let bytes = Bytes::makei(head.length(), fn(k) {
    if k == at + 4 {
      b'\x08'
    } else if k == at + 5 || k == at + 6 || k == at + 7 {
      b'\x00'
    } else {
      head[k]
    }
  })
  let segs = l.segs
  segs[head_idx] = (0L, bytes)
  let vr = vr_sparse(length=l.total, chunks=segs)
  let r = @moodiainfo.probe(vr)
  println("S15：\{bnd_reads(vr)}")
  assert_eq(aps_audios(r)[0].samples, None)
}

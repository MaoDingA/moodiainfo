///|
// mp4_frag_span_report_wbtest.mbt — frag_duration4 第④项：cmd/main 完整文本与 JSON（分片呈现跨度 25898/12800 出现在「容器时长」行与 JSON duration）。
// 自带最小手排件（复用 stc_box / stc_b32 / stc_b16 / stc_zeros），目标形与 src 侧 fd4_target 同构：vide 12800 + soun 44100，frag 布局。

///|
fn fd4c_tfdt(v : Int64) -> Bytes {
  stc_box(b"tfdt", stc_zeros(4) + stc_b32(v))
}

///|
fn fd4c_tfhd(tid : Int64, default_dur~ : Int64 = -1L) -> Bytes {
  if default_dur >= 0L {
    stc_box(b"tfhd", stc_b32(0x20008) + stc_b32(tid) + stc_b32(default_dur))
  } else {
    stc_box(b"tfhd", stc_b32(0x20000) + stc_b32(tid))
  }
}

///|
fn fd4c_trun_ds(off : Int64, durs : Array[Int64]) -> Bytes {
  let mut rows = b""
  for d in durs {
    rows = rows + stc_b32(d) + stc_b32(1000)
  }
  stc_box(
    b"trun",
    stc_b32(0x301) + stc_b32(durs.length().to_int64()) + stc_b32(off) + rows,
  )
}

///|
fn fd4c_trun_nodur(n : Int64, off : Int64) -> Bytes {
  let mut rows = b""
  let mut i = 0L
  while i < n {
    rows = rows + stc_b32(1000)
    i = i + 1L
  }
  stc_box(b"trun", stc_b32(0x201) + stc_b32(n) + stc_b32(off) + rows)
}

///|
fn fd4c_trak(
  id : Int64,
  handler : Bytes,
  timescale : Int64,
  entry : Bytes,
) -> Bytes {
  let tkhd = stc_box(
    b"tkhd",
    stc_zeros(4) + stc_zeros(8) + stc_b32(id) + stc_zeros(76),
  )
  let mdhd = stc_box(
    b"mdhd",
    stc_zeros(4) +
    stc_zeros(8) +
    stc_b32(timescale) +
    stc_b32(0) +
    stc_b16(0x55C4) +
    stc_zeros(2),
  )
  let hdlr = stc_box(
    b"hdlr",
    stc_zeros(4) + stc_zeros(4) + handler + stc_zeros(12),
  )
  let stbl = stc_box(
    b"stbl",
    stc_box(b"stsd", stc_zeros(4) + stc_b32(1) + entry) +
    stc_box(b"stsc", stc_zeros(8)) +
    stc_box(b"stts", stc_zeros(8)) +
    stc_box(b"stsz", stc_zeros(12)) +
    stc_box(b"stco", stc_zeros(8)),
  )
  stc_box(
    b"trak",
    tkhd + stc_box(b"mdia", mdhd + hdlr + stc_box(b"minf", stbl)),
  )
}

///|
fn fd4c_trex(tid : Int64) -> Bytes {
  stc_box(
    b"trex",
    stc_zeros(4) +
    stc_b32(tid) +
    stc_b32(1) +
    stc_b32(0) +
    stc_b32(0) +
    stc_b32(0),
  )
}

///|
fn fd4c_moov() -> Bytes {
  let matrix = stc_b32(0x00010000) +
    stc_zeros(12) +
    stc_b32(0x00010000) +
    stc_zeros(12) +
    stc_b32(0x40000000)
  let mvhd = stc_box(
    b"mvhd",
    stc_zeros(4) +
    stc_zeros(8) +
    stc_b32(1000) +
    stc_b32(0) +
    stc_b32(0x00010000) +
    stc_b16(0x0100) +
    stc_zeros(10) +
    matrix +
    stc_zeros(24) +
    stc_b32(2),
  )
  let vide = stc_box(
    b"avc1",
    stc_zeros(24) + stc_b16(320) + stc_b16(240) + stc_zeros(50),
  )
  let soun = stc_box(
    b"mp4a",
    stc_zeros(8) +
    stc_b16(0) +
    stc_zeros(6) +
    stc_b16(2) +
    stc_b16(16) +
    stc_zeros(4) +
    stc_b32(48000 << 16),
  )
  stc_box(
    b"moov",
    mvhd +
    fd4c_trak(1, b"vide", 12800, vide) +
    fd4c_trak(2, b"soun", 44100, soun) +
    stc_box(b"mvex", fd4c_trex(1) + fd4c_trex(2)),
  )
}

///|
fn fd4c_moof(seq : Int64, trafs : Bytes) -> Bytes {
  stc_box(b"moof", stc_box(b"mfhd", stc_zeros(4) + stc_b32(seq)) + trafs)
}

///|
fn fd4c_target() -> Bytes {
  let m1 = fn(off : Int64) -> Bytes {
    fd4c_moof(
      1,
      stc_box(
        b"traf",
        fd4c_tfhd(1, default_dur=810) +
        fd4c_tfdt(0) +
        fd4c_trun_ds(off, [13098]),
      ) +
      stc_box(
        b"traf",
        fd4c_tfhd(2, default_dur=1024) +
        fd4c_tfdt(0) +
        fd4c_trun_nodur(45, off + 100000),
      ),
    )
  }
  let m2 = fn(off : Int64) -> Bytes {
    fd4c_moof(
      2,
      stc_box(
        b"traf",
        fd4c_tfhd(1, default_dur=512) +
        fd4c_tfdt(13098) +
        fd4c_trun_nodur(25, off),
      ) +
      stc_box(
        b"traf",
        fd4c_tfhd(2, default_dur=1024) +
        fd4c_tfdt(46080) +
        fd4c_trun_ds(off + 100000, [43144]),
      ),
    )
  }
  let off1 = m1(0).length().to_int64() + 8L + 16L
  let off2 = m2(0).length().to_int64() + 8L + 16L
  stc_box(b"ftyp", b"isom" + stc_zeros(12)) +
  fd4c_moov() +
  m1(off1) +
  stc_box(b"mdat", stc_zeros(200000)) +
  m2(off2) +
  stc_box(b"mdat", stc_zeros(200000))
}

///|
async test "fd4 cmd/main 完整文本与 JSON · 分片呈现跨度 25898/12800 出现在容器时长行与 duration；两轨 / 码率 / 章节行照出" {
  let r = @moodiainfo.probe(@moodiainfo.memory_reader(fd4c_target()))
  let t = text_report("frag.mp4", r)
  let j = r.to_json_string(indent=0)
  println("FD4C TEXT<<<\n\{t}\n>>>FD4C TEXT")
  println("FD4C JSON<<<\n\{j}\n>>>FD4C JSON")
  // 容器时长行：文本口径「容器时长：…」，值按 25898/12800 秒
  assert_true(t.contains("容器时长："), msg=t)
  assert_true(
    j.contains("\"duration\":{\"units\":25898,\"timescale\":12800}"),
    msg=j,
  )
  // 两条轨、章节为空、码率有值（旧口径：mvhd 空时按最长轨）
  assert_eq(r.tracks.length(), 2)
  assert_eq(r.chapters.length(), 0)
  assert_true(r.bitrate is Some(_))
  assert_true(t.contains("码率"), msg=t)
}

///|
/// 无 tfdt 的同形文件：容器时长行不出（跨度留空），其余行照出
async test "fd4 cmd/main 无 tfdt → 文本无「容器时长」行、JSON duration null" {
  let m = fn(off : Int64) -> Bytes {
    fd4c_moof(1, stc_box(b"traf", fd4c_tfhd(1) + fd4c_trun_ds(off, [13098])))
  }
  let off = m(0).length().to_int64() + 8L + 16L
  let f = stc_box(b"ftyp", b"isom" + stc_zeros(12)) +
    fd4c_moov() +
    m(off) +
    stc_box(b"mdat", stc_zeros(200000))
  let r = @moodiainfo.probe(@moodiainfo.memory_reader(f))
  let t = text_report("nofdt.mp4", r)
  let j = r.to_json_string(indent=0)
  println("FD4C NOTFDT TEXT<<<\n\{t}\n>>>FD4C NOTFDT TEXT")
  assert_false(t.contains("容器时长："), msg=t)
  assert_true(j.contains("\"duration\":null"), msg=j)
  assert_eq(r.tracks.length(), 2)
}

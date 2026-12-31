///|
// MP4 QuickTime 章节列表的文本报告与 JSON（mp4chap1；cmd/main 只在 native 构建）。合成文件：已启用视频轨 tref/chap → 文本章节轨
// （3 个样本 Intro / Part 2 / 尾声，stts 5000 / 3000 / 1000，mdhd 1000）。助手 stc_* 在 mp4_stts_report_wbtest.mbt / mp4_colr_report_wbtest.mbt。

///|
/// 文本样本：16 位字节长 + UTF-8 文本
fn stc_ch_sample(text : Bytes) -> Bytes {
  stc_b16(text.length().to_int64()) + text
}

///|
/// tkhd v0（flags 低 24 位；bit0 = 启用）
fn stc_ch_tkhd(id : Int64, flags : Int64) -> Bytes {
  stc_box(
    b"tkhd",
    stc_b32(flags) +
    stc_zeros(4) +
    stc_zeros(4) +
    stc_b32(id) +
    stc_zeros(4) +
    stc_zeros(4) +
    stc_zeros(8) +
    stc_zeros(8) +
    stc_b32(0x00010000) +
    stc_zeros(8) +
    stc_zeros(4) +
    stc_b32(0x00010000) +
    stc_zeros(4) +
    stc_zeros(8) +
    stc_b32(0x40000000) +
    stc_zeros(8),
  )
}

///|
/// tref/chap → ids
fn stc_ch_tref(ids : Array[Int64]) -> Bytes {
  let mut body = b""
  for i in ids {
    body = body + stc_b32(i)
  }
  stc_box(b"tref", stc_box(b"chap", body))
}

///|
/// 章节文本轨的 stbl：stsd 1 条 text、stts、stsz、stco（块偏移随 mdat 载荷起点回填）、stsc
fn stc_ch_stbl(
  sizes : Array[Int64],
  deltas : Array[Int64],
  payload_at : Int64,
) -> Bytes {
  let entry = stc_box(b"text", stc_zeros(8) + stc_zeros(24))
  let stsd = stc_box(b"stsd", stc_zeros(4) + stc_b32(1) + entry)
  let mut stts = stc_zeros(4) + stc_b32(deltas.length().to_int64())
  for d in deltas {
    stts = stts + stc_b32(1) + stc_b32(d)
  }
  let mut stsz = stc_zeros(4) + stc_b32(0) + stc_b32(sizes.length().to_int64())
  for s in sizes {
    stsz = stsz + stc_b32(s)
  }
  let stco = stc_box(b"stco", stc_zeros(4) + stc_b32(1) + stc_b32(payload_at))
  let stsc = stc_box(
    b"stsc",
    stc_zeros(4) +
    stc_b32(1) +
    stc_b32(1) +
    stc_b32(sizes.length().to_int64()) +
    stc_b32(1),
  )
  stc_box(
    b"stbl",
    stsd + stc_box(b"stts", stts) + stc_box(b"stsz", stsz) + stco + stsc,
  )
}

///|
/// 视频轨（已启用，tref/chap → 2）
fn stc_ch_video_trak() -> Bytes {
  let entry = stc_box(b"avc1", stc_vhead(1920L, 1080L))
  let stsd = stc_box(b"stsd", stc_zeros(4) + stc_b32(1) + entry)
  let stsc = stc_box(
    b"stsc",
    stc_zeros(4) + stc_b32(1) + stc_b32(1) + stc_b32(50) + stc_b32(1),
  )
  let stco = stc_box(b"stco", stc_zeros(4) + stc_b32(1) + stc_b32(0))
  let stbl = stc_box(b"stbl", stsd + stsc + stco)
  let mdia = stc_box(
    b"mdia",
    stc_box(
      b"mdhd",
      stc_zeros(4) +
      stc_zeros(8) +
      stc_b32(1000) +
      stc_b32(1000) +
      stc_b16v(0x55C4) +
      stc_zeros(2),
    ) +
    stc_box(
      b"hdlr",
      stc_zeros(4) + stc_zeros(4) + b"vide" + stc_zeros(12) + b"\x00",
    ) +
    stc_box(b"minf", stbl),
  )
  stc_box(b"trak", stc_ch_tkhd(1L, 1L) + stc_ch_tref([2L]) + mdia)
}

///|
/// 章节文本轨（未启用、无 edts）
fn stc_ch_text_trak(stbl : Bytes) -> Bytes {
  let mdia = stc_box(
    b"mdia",
    stc_box(
      b"mdhd",
      stc_zeros(4) +
      stc_zeros(8) +
      stc_b32(1000) +
      stc_b32(9000) +
      stc_b16v(0x55C4) +
      stc_zeros(2),
    ) +
    stc_box(
      b"hdlr",
      stc_zeros(4) + stc_zeros(4) + b"text" + stc_zeros(12) + b"\x00",
    ) +
    stc_box(b"minf", stbl),
  )
  stc_box(b"trak", stc_ch_tkhd(2L, 0L) + mdia)
}

///|
/// 三章文件：块偏移按真实 mdat 载荷起点回填（两遍）
fn stc_ch_file() -> Bytes {
  let s1 = stc_ch_sample(b"Intro")
  let s2 = stc_ch_sample(b"Part 2")
  let s3 = stc_ch_sample(b"\xE5\xB0\xBE\xE5\xA3\xB0")
  let payload = s1 + s2 + s3
  let build = fn(pa : Int64) -> Bytes {
    let mvhd = stc_box(
      b"mvhd",
      stc_zeros(4) +
      stc_zeros(8) +
      stc_b32(1000) +
      stc_b32(9000) +
      stc_b32(0x00010000) +
      stc_b16(0x0100) +
      stc_b16(0) +
      stc_zeros(8) +
      stc_zeros(36) +
      stc_zeros(24) +
      stc_b32(3),
    )
    stc_box(b"ftyp", b"isom" + stc_zeros(12)) +
    stc_box(
      b"moov",
      mvhd +
      stc_ch_video_trak() +
      stc_ch_text_trak(
        stc_ch_stbl(
          [
            s1.length().to_int64(),
            s2.length().to_int64(),
            s3.length().to_int64(),
          ],
          [5000L, 3000L, 1000L],
          pa,
        ),
      ),
    ) +
    stc_box(b"mdat", payload)
  }
  let probe = build(0L)
  build((probe.length() - payload.length()).to_int64())
}

///|
async test "MP4 章节文本报告与 JSON（mp4chap1）：文本轨报成「章节轨」；三行「章节 n  开始：x/1000 s」，前两行带「结束」、最后一行无结束；JSON chapters 带 title / start / end（最后 end null）" {
  let r = @moodiainfo.probe(@moodiainfo.memory_reader(stc_ch_file()))
  let t = text_report("c1.mov", r)
  assert_true(t.contains("章节轨 #2"))
  assert_eq(r.chapters.length(), 3)
  assert_eq(
    (r.chapters[0].title, r.chapters[1].title, r.chapters[2].title),
    (Some("Intro"), Some("Part 2"), Some("尾声")),
  )
  assert_true(
    t.contains(
      "章节 1  开始：" +
      duration_text(r.chapters[0].start) +
      "  结束：" +
      duration_text(r.chapters[0].end.unwrap()) +
      "  标题：Intro",
    ),
  )
  assert_true(
    t.contains(
      "章节 2  开始：" +
      duration_text(r.chapters[1].start) +
      "  结束：" +
      duration_text(r.chapters[1].end.unwrap()) +
      "  标题：Part 2",
    ),
  )
  assert_true(
    t.contains(
      "章节 3  开始：" +
      duration_text(r.chapters[2].start) +
      "  标题：尾声",
    ),
  )
  assert_false(t.contains("章节 4"))
  match r.chapters[2].end {
    None => ()
    Some(_) => fail("最后一章不应有结束时间")
  }
  let j = r.to_json_string(indent=0)
  assert_true(
    j.contains("\"kind\": \"chapter\"") || j.contains("\"kind\":\"chapter\""),
  )
  assert_true(
    j.contains("\"title\": \"Intro\"") || j.contains("\"title\":\"Intro\""),
  )
  assert_true(j.contains("\"units\": 8000") || j.contains("\"units\":8000"))
  assert_true(j.contains("\"end\": null") || j.contains("\"end\":null"))
}

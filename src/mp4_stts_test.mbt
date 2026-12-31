///|
// MP4/MOV stts（decoding time-to-sample）常见增量的黑盒测试：合成 moov 走公开 probe 入口。
// 口径（report.mbt:98）：帧率 = 时间基 / 常见增量；变帧率文件这里是常见值。常见增量 = 整张表按 sample_count 加权的众数
//（并列取较小值，同 iso_frag_delta），非相邻同值合并；首条目异常时不能拿首条目当常见值。坏表（版本 / 标志 / 条目数与盒长不符 /
// 零 delta / UInt32 高位 / 重复矛盾 / 与 stsz 样本总数不符）不伪报，退回既有分片 / 默认口径。助手 box / be32 / zeros / mvhd /
// tkhd / mdhd / hdlr / trak_stbl / ftyp / probe_bytes / dur / tfhd / trun / moof / trex 在 trex_bitrate_test.mbt。

///|
/// stts full box：ver 1 字节、flags 3 字节、entry_count、每条 (sample_count, sample_delta)
fn stts_box(
  ver : Int32,
  flags : Int32,
  entries : Array[(Int32, Int32)],
) -> Bytes {
  let mut body = Bytes::from_array([ver.to_byte()]) +
    Bytes::from_array([
      ((flags >> 16) & 0xFF).to_byte(),
      ((flags >> 8) & 0xFF).to_byte(),
      (flags & 0xFF).to_byte(),
    ]) +
    be32(entries.length())
  for e in entries {
    body = body + be32(e.0) + be32(e.1)
  }
  box("stts", body)
}

///|
/// stts 原始体（自定字节数，用于截断 / 伪造计数）：header + body
fn stts_raw(header : Bytes, body : Bytes) -> Bytes {
  box("stts", header + body)
}

///|
/// stsz：统一尺寸 1000、样本数 count
fn stsz_box(count : Int32) -> Bytes {
  box("stsz", zeros(4) + be32(1000) + be32(count))
}

///|
/// minf/stbl：stsd(avc1) + stsc + stts / stsz（可换序）+ stco
fn minf_stbl(stts : Bytes, stsz : Bytes, stts_first : Bool) -> Bytes {
  let stsd = box("stsd", zeros(4) + be32(1) + box("avc1", zeros(16)))
  let stsc = box("stsc", zeros(4) + be32(1) + be32(1) + be32(1) + be32(1))
  let stco = box("stco", zeros(4) + be32(1) + be32(1024))
  let tables = if stts_first { stts + stsz } else { stsz + stts }
  box("minf", box("stbl", stsd + stsc + tables + stco))
}

///|
/// 视频轨（时间基、stts、stsz 样本数、盒序）
fn stts_trak(
  id : Int32,
  timescale : Int32,
  stts : Bytes,
  count : Int32,
  stts_first : Bool,
) -> Bytes {
  trak_stbl(
    id,
    "vide",
    timescale,
    1000,
    minf_stbl(stts, stsz_box(count), stts_first),
  )
}

///|
/// 文件：ftyp + moov(mvhd + traks)
fn stts_file(traks : Bytes) -> Bytes {
  ftyp() + box("moov", mvhd(1000, 1000) + traks)
}

///|
fn stts_vrate(
  report : @moodiainfo.Report,
  idx : Int32,
) -> @moodiainfo.Rational? raise {
  match report.tracks[idx.to_int()] {
    Video(v) => v.frame_rate
    _ => fail("应视频轨")
  }
}

///|
async test "stts 独立字面量：时间基 30000，条目 [(1, 3000), (240, 1001)]——首条目是异常关键帧间隔，常见增量必须按采样数加权取 1001 → 帧率 30000/1001；stsz 样本数 241 = 表和 241" {
  // stts 体（full box 8 字节头：ver/flags 4 + entry_count 4）：00 000000 | 00000002 | 00000001 00000BB8 | 000000F0 000003E9；
  // 体长 8 + 16 = 24，盒长 8 + 24 = 32（首跑把盒长写成 24，断言抓出）
  let stts = stts_raw(
    b"\x00\x00\x00\x00" + b"\x00\x00\x00\x02",
    b"\x00\x00\x00\x01" +
    b"\x00\x00\x0B\xB8" +
    b"\x00\x00\x00\xF0" +
    b"\x00\x00\x03\xE9",
  )
  assert_eq(stts.length(), 32)
  let file = stts_file(stts_trak(1, 30000, stts, 241, true))
  let report = probe_bytes(file)
  assert_eq(report.tracks.length(), 1)
  assert_eq(stts_vrate(report, 0), Some({ num: 30000, den: 1001, }))
}

///|
async test "stts 加权与非相邻合并：[(1,999),(8,100),(14,200),(8,100)]（两条 100 不相邻）→ 100 合并后 16 个采样 > 200 的 14 → 常见增量 100（只看单条会错选 200，只看首条会错选 999）；换序同；并列 [(10,200),(10,100)] 较小者在后 → 取较小 100" {
  let merged = stts_box(0, 0, [(1, 999), (8, 100), (14, 200), (8, 100)])
  let file = stts_file(stts_trak(1, 600, merged, 31, true))
  assert_eq(stts_vrate(probe_bytes(file), 0), Some({ num: 6, den: 1, }))
  // 换序：[(8,100),(1,999),(8,100),(14,200)] 同结论
  let swapped = stts_box(0, 0, [(8, 100), (1, 999), (8, 100), (14, 200)])
  let file1 = stts_file(stts_trak(1, 600, swapped, 31, false))
  assert_eq(stts_vrate(probe_bytes(file1), 0), Some({ num: 6, den: 1, }))
  // 并列：较小者（100）在后也要取它
  let tie = stts_box(0, 0, [(10, 200), (10, 100)])
  let file2 = stts_file(stts_trak(1, 600, tie, 20, false))
  assert_eq(stts_vrate(probe_bytes(file2), 0), Some({ num: 6, den: 1, }))
}

///|
async test "stts 与 stsz 样本总数不符 → 不伪报（两种盒序都留空，无分片时帧率 None）；相符才给；多轨各自一张表；分数帧率 30000/1001 与 48000/512 = 375/4" {
  let t = stts_box(0, 0, [(14, 200), (8, 100)])
  // 表和 22 ≠ stsz 23：stts 在前 / 后都留空
  assert_eq(
    stts_vrate(probe_bytes(stts_file(stts_trak(1, 600, t, 23, true))), 0),
    None,
  )
  assert_eq(
    stts_vrate(probe_bytes(stts_file(stts_trak(1, 600, t, 23, false))), 0),
    None,
  )
  // 相符：22 = 22
  assert_eq(
    stts_vrate(probe_bytes(stts_file(stts_trak(1, 600, t, 22, false))), 0),
    Some({ num: 3, den: 1, }),
  )
  // 多轨：轨 1 30000/1001（240+1 = 241），轨 2 48000/512（10 = 10 → 375/4）
  let trak1 = stts_trak(
    1,
    30000,
    stts_box(0, 0, [(240, 1001), (1, 3000)]),
    241,
    true,
  )
  let trak2 = stts_trak(2, 48000, stts_box(0, 0, [(10, 512)]), 10, false)
  let report = probe_bytes(stts_file(trak1 + trak2))
  assert_eq(report.tracks.length(), 2)
  assert_eq(stts_vrate(report, 0), Some({ num: 30000, den: 1001, }))
  assert_eq(stts_vrate(report, 1), Some({ num: 375, den: 4, }))
}

///|
async test "stts 坏表不伪报：版本 1、标志非 0、条目数与盒长不符（截断）、count>0 而 delta 0、UInt32 高位、两个 stts 不同 → 帧率 None；两个 stts 相同 → 照给；空表（0 条）无分片 → None" {
  let good = stts_box(0, 0, [(10, 100)])
  let bads = [
    stts_box(1, 0, [(10, 100)]), // 版本 1
    stts_box(0, 1, [(10, 100)]), // 标志非 0
    stts_raw(
      b"\x00\x00\x00\x00" + b"\x00\x00\x00\x03",
      be32(10) + be32(100) + be32(5) + be32(200),
    ), // 声明 3 条只给 2 条
    stts_box(0, 0, [(10, 0)]), // delta 0
    stts_box(0, 0, [(0x80000001, 100)]), // count 高位
    stts_box(0, 0, [(10, 0x80000001)]), // delta 高位
  ]
  for bad in bads {
    let r = probe_bytes(stts_file(stts_trak(1, 1000, bad, 10, true)))
    assert_eq(stts_vrate(r, 0), None)
    assert_eq(r.tracks.length(), 1)
  }
  // 两个 stts 不同 → 矛盾；相同 → 照给
  let stsd = box("stsd", zeros(4) + be32(1) + box("avc1", zeros(16)))
  let stsc = box("stsc", zeros(4) + be32(1) + be32(1) + be32(1) + be32(1))
  let stco = box("stco", zeros(4) + be32(1) + be32(1024))
  let two_bad = box(
    "minf",
    box(
      "stbl",
      stsd + stsc + good + stsz_box(10) + stts_box(0, 0, [(10, 200)]) + stco,
    ),
  )
  assert_eq(
    stts_vrate(
      probe_bytes(stts_file(trak_stbl(1, "vide", 1000, 1000, two_bad))),
      0,
    ),
    None,
  )
  let two_same = box(
    "minf",
    box("stbl", stsd + stsc + good + stsz_box(10) + good + stco),
  )
  assert_eq(
    stts_vrate(
      probe_bytes(stts_file(trak_stbl(1, "vide", 1000, 1000, two_same))),
      0,
    ),
    Some({ num: 10, den: 1, }),
  )
  // 空表、无分片 → None
  let empty = stts_box(0, 0, [])
  assert_eq(
    stts_vrate(probe_bytes(stts_file(stts_trak(1, 1000, empty, 10, true))), 0),
    None,
  )
}

///|
async test "stts 空表 + 分片：trun 显式时长 / trex 默认的既有回退不回归（轨内 stbl 带 0 条 stts 与 stsz 样本数 10——#25 更正：之前标题写「stsz 0」，实写 10；真正 stsz=0 的分片正例另见 mp4_stts_bounds_test）" {
  // 轨：minf(stbl: stsd + stsc + 空 stts + stsz 10 + stco)，mvex/trex 默认 100
  let empty = stts_box(0, 0, [])
  let trak = trak_stbl(1, "vide", 1000, 0, minf_stbl(empty, stsz_box(10), true))
  let moov = box("moov", mvhd(1000, 0) + trak + box("mvex", trex(1, 100)))
  // moof：trun 10 条无时长 → trex 默认 100 → 帧率 10/1
  let data = ftyp() +
    moov +
    moof(
      1,
      box(
        "traf",
        tfhd(1, 0x020000, 0) + trun(0x600, [0, 0, 0, 0, 0, 0, 0, 0, 0, 0], 500),
      ),
    )
  let report = probe_bytes(data)
  assert_eq(stts_vrate(report, 0), Some({ num: 10, den: 1, }))
  // moof：trun 10 条显式时长 250 → 帧率 4/1
  let data2 = ftyp() +
    moov +
    moof(
      1,
      box(
        "traf",
        tfhd(1, 0x020000, 0) +
        trun_ds(0, [250, 250, 250, 250, 250, 250, 250, 250, 250, 250], 500),
      ),
    )
  assert_eq(stts_vrate(probe_bytes(data2), 0), Some({ num: 4, den: 1, }))
}

///|
async test "stts 受限 Reader：moov 落到头窗口外经 Reader 读（ftyp 后垫 600 字节 free）；moov 窗口实际短读 → stts 读不齐 → 帧率 None；I/O 透传" {
  let good = stts_box(0, 0, [(1, 3000), (240, 1001)])
  // stts 放在 stbl 最后：短读切掉它的后一半（8 字节）时条目数与盒长不符 → 坏表 → 帧率 None
  let stsd = box("stsd", zeros(4) + be32(1) + box("avc1", zeros(16)))
  let stsc = box("stsc", zeros(4) + be32(1) + be32(1) + be32(1) + be32(1))
  let stco = box("stco", zeros(4) + be32(1) + be32(1024))
  let minf = box("minf", box("stbl", stsd + stsc + stsz_box(241) + stco + good))
  let moov = box(
    "moov",
    mvhd(1000, 1000) + trak_stbl(1, "vide", 30000, 1000, minf),
  )
  let free = box("free", zeros(600))
  let file = ftyp() + free + moov
  let moov_at = (ftyp().length() + free.length()).to_int64()
  assert_true(moov_at > 512L)
  // 足读：经 Reader 读整窗 → 帧率 30000/1001（顶层盒头 16 字节从 head 之后读；moov 体从 moov_at + 8 读、长 = 盒长 − 8）
  let full = avr_new(length=file.length().to_int64(), chunks=[(0L, file)])
  assert_eq(
    stts_vrate(@moodiainfo.probe(full), 0),
    Some({ num: 30000, den: 1001, }),
  )
  assert_eq(avr_exact_reads(full, moov_at + 8L, moov.length() - 8), 1)
  // 短读：moov 体少回 8 字节 → stts 条目装不下 → 坏表 → 帧率 None（轨仍在）
  let rs = avr_new(length=file.length().to_int64(), chunks=[(0L, file)])
  rs.short_at = moov_at + 8L
  rs.short_cap = moov.length() - 16
  let report = @moodiainfo.probe(rs)
  assert_eq(report.tracks.length(), 1)
  assert_eq(stts_vrate(report, 0), None)
  // I/O 透传
  let rf = avr_new(length=file.length().to_int64(), chunks=[(0L, file)])
  rf.fail_at = moov_at
  try @moodiainfo.probe(rf) catch {
    @moodiainfo.ReaderError::Io(source~) =>
      inspect(source, content="virtual read failure")
    _ => fail("应抛 Io")
  } noraise {
    _ => fail("应抛 ReaderError")
  }
}

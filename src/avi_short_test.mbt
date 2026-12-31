///|
// AVI 黑盒测试（四，#24）：续段头实际短读 ≠「证明无续段」——同一文件足读 / 回 0 / 5 / 11 / I/O 四种读法必须不比足读给出更多确定值；
// 完整非续段尾巴 / 无尾巴 / 可信声明 / 证据不足分别对待；首段声明奇数按偶数对齐再找下一 RIFF；首段根长 0..3 不把整个文件当父块；
// 混合字节序用总码率与第二个头位置证明长度解释正确。助手 av_* 在 avi_test.mbt，avr_* 在 avi_reader_test.mbt。

///|
/// 窗外续段头的文件：JUNK 600 把 hdrl / movi / AVIX 头都推到头窗口之外；hdrl 可带 / 不带 dmlh。
/// 偏移手算：根 12 + JUNK 块 608 + hdrl 块 + movi 块 12 = AVIX 头 at；AVIX 块 24 → 文件 at + 24
fn av4_file(hdrl~ : Bytes) -> (Bytes, Int64) raise {
  let junk = av_chunk(b"JUNK", wv_zeros(600))
  let body = junk + hdrl + av_movi()
  let avix = b"RIFF" + av_le32(16L) + b"AVIX" + b"LIST" + av_le32(4L) + b"movi"
  let file = b"RIFF" +
    av_le32(body.length().to_int64() + 4L) +
    b"AVI " +
    body +
    avix
  let at = 8L + body.length().to_int64() + 4L
  assert_true(at > 512L)
  assert_eq(file.length().to_int64(), at + 24L)
  (file, at)
}

///|
fn av4_hdrl(dmlh : Int64?) -> Bytes {
  let video = av_chunk(
      b"strh",
      av_strh(fcc_type=b"vids", handler=b"H264", scale=1L, rate=25L, length=50L),
    ) +
    av_chunk(
      b"strf",
      av_strf_v(width=320L, height=240L, bitcount=24, compression=b"H264"),
    )
  match dmlh {
    Some(t) =>
      av_hdrl(
        avih=av_avih(usec_per_frame=40000L, total_frames=50L, streams=1L),
        streams=[video],
        dmlh_total=t,
      )
    None =>
      av_hdrl(
        avih=av_avih(usec_per_frame=40000L, total_frames=50L, streams=1L),
        streams=[video],
      )
  }
}

///|
async test "AVI 续段头实际短读 ≠ 证明无续段：同一文件（有 AVIX、无 dmlh）足读 → 缺证留空；回 11 / 5 / 0 → 同样留空，不能比足读更确定；I/O → 透传；记录里是 (at, 请求 12, 实回)" {
  let (file, at) = av4_file(hdrl=av4_hdrl(None))
  // 足读：续段在、没 dmlh → 缺证（时长 / 总码率留空）；轨事实保留
  let full = avr_new(length=file.length().to_int64(), chunks=[(0L, file)])
  let r0 = @moodiainfo.probe(full)
  assert_eq(r0.duration, None)
  assert_eq(r0.bitrate, None)
  assert_eq(av_kinds(r0), "V")
  assert_eq(avr_exact_reads(full, at, 12), 1)
  // 回 11 / 5 / 0：请求 12、实回不足 → 证据不足，结论不得比足读更确定（仍留空），轨事实保留
  for cap in [11, 5, 0] {
    let rs = avr_new(length=file.length().to_int64(), chunks=[(0L, file)])
    rs.short_at = at
    rs.short_cap = cap
    let r = @moodiainfo.probe(rs)
    assert_eq(r.duration, None)
    assert_eq(r.bitrate, None)
    assert_eq(av_kinds(r), "V")
    let mut seen = false
    for e in rs.log {
      if e.at == at {
        seen = true
        assert_eq(e.want, 12)
        assert_eq(e.got, cap)
      }
    }
    assert_true(seen)
  }
  // I/O：对续段头那一次读取抛 → 原样透传（不被当成「无续段」吞掉）
  let rf = avr_new(length=file.length().to_int64(), chunks=[(0L, file)])
  rf.fail_at = at
  try @moodiainfo.probe(rf) catch {
    @moodiainfo.ReaderError::Io(source~) =>
      inspect(source, content="virtual read failure")
    _ => fail("应抛 Io")
  } noraise {
    _ => fail("应抛 ReaderError")
  }
}

///|
async test "AVI 四种尾巴分别对待：完整非续段尾巴（RIFF WAVE）→ 已证无续段，按 avih 报时长与总码率；无尾巴 → 同；可信声明（完整 AVIX + dmlh 100）→ 按 dmlh；证据不足（续段头短读）→ 留空。四种轨事实都保留" {
  let hdrl = av4_hdrl(None)
  let body = hdrl + av_movi()
  let first = b"RIFF" + av_le32(body.length().to_int64() + 4L) + b"AVI " + body
  let size = first.length().to_int64()
  // 无尾巴：文件止于首段 → avih 50 帧，总码率按文件字节
  let none = @moodiainfo.probe(@moodiainfo.memory_reader(first))
  assert_eq(none.duration, Some({ units: 2000000, timescale: 1000000, }))
  assert_eq(none.bitrate, Some(size * 8L / 2L))
  assert_eq(av_kinds(none), "V")
  // 完整非续段尾巴：RIFF WAVE 12 字节头读全 → 已证无续段 → 同上（时长按 avih；总码率按含尾巴的文件字节）
  let wave = first + b"RIFF" + av_le32(4L) + b"WAVE"
  let wt = @moodiainfo.probe(@moodiainfo.memory_reader(wave))
  assert_eq(wt.duration, Some({ units: 2000000, timescale: 1000000, }))
  assert_eq(wt.bitrate, Some(wave.length().to_int64() * 8L / 2L))
  assert_eq(av_kinds(wt), "V")
  // 可信声明：完整 AVIX + dmlh 100 → 4 秒
  let (file, _) = av4_file(hdrl=av4_hdrl(Some(100L)))
  let trusted = @moodiainfo.probe(@moodiainfo.memory_reader(file))
  assert_eq(trusted.duration, Some({ units: 4000000, timescale: 1000000, }))
  assert_eq(trusted.bitrate, Some(file.length().to_int64() * 8L / 4L))
  // 证据不足：同一文件续段头短读 → 留空（有 dmlh 时仍按 dmlh 等于 / 多于 avih 的既有口径，不比足读更确定）
  let (file2, at) = av4_file(hdrl=av4_hdrl(Some(100L)))
  let rs = avr_new(length=file2.length().to_int64(), chunks=[(0L, file2)])
  rs.short_at = at
  rs.short_cap = 5
  let unsure = @moodiainfo.probe(rs)
  // dmlh 100 > avih 50 而续段未证 → 声明的总数不在文件里（矛盾）→ 留空，与足读读出 AVIX 时不同但更保守，不比足读更确定
  assert_eq(unsure.duration, None)
  assert_eq(unsure.bitrate, None)
  assert_eq(av_kinds(unsure), "V")
}

///|
async test "AVI 首段声明奇数：RIFF 长度字段为奇数（体多 1 字节）→ 下一 RIFF 在 8 + 长度 + 1（偶数对齐），AVIX 放在对齐位置才被认；只在非对齐位置有 → 矛盾留空" {
  let hdrl = av4_hdrl(Some(100L))
  let body = hdrl + av_movi() + b"\x00" // 多 1 字节让声明为奇数
  let declared = body.length().to_int64() + 4L
  assert_eq(declared % 2L, 1L)
  let first = b"RIFF" + av_le32(declared) + b"AVI " + body
  let aligned = 8L + declared + 1L
  assert_eq(first.length().to_int64(), aligned - 1L)
  let avix = b"RIFF" + av_le32(16L) + b"AVIX" + b"LIST" + av_le32(4L) + b"movi"
  // 对齐位置（首段末尾补 1 字节填充后）放 AVIX → 认
  let ok_file = first + b"\x00" + avix
  assert_eq(ok_file.length().to_int64(), aligned + 24L)
  let ok = @moodiainfo.probe(@moodiainfo.memory_reader(ok_file))
  assert_eq(ok.duration, Some({ units: 4000000, timescale: 1000000, }))
  assert_eq(ok.bitrate, Some(ok_file.length().to_int64() * 8L / 4L))
  // 非对齐位置（8 + 长度，即填充字节处）放 AVIX、对齐处是 0 → 对齐处读到 0 不是 RIFF → 无续段 → 矛盾留空
  let bad_file = first + avix
  let bad = @moodiainfo.probe(@moodiainfo.memory_reader(bad_file))
  assert_eq(bad.duration, None)
  assert_eq(bad.bitrate, None)
  assert_eq(av_kinds(bad), "V")
}

///|
async test "AVI 首段根长 0..3：RIFF 长度字段 0 / 1 / 2 / 3 不是合法根 → 不把整个文件当父块去读 hdrl（无假轨）、时长留空、也不扫续段" {
  let hdrl = av4_hdrl(Some(100L))
  for n in [0L, 1L, 2L, 3L] {
    let file = b"RIFF" + av_le32(n) + b"AVI " + hdrl + av_movi()
    let r = avr_new(length=file.length().to_int64(), chunks=[(0L, file)])
    let report = @moodiainfo.probe(r)
    assert_eq(report.container.label(), "AVI")
    assert_eq(report.tracks.length(), 0)
    assert_eq(report.duration, None)
    assert_eq(report.bitrate, None)
    // 头窗口（16 + 512）之外不再按块读取：整个文件不足 512 之外的内容也没读
    assert_eq(r.log.length(), 2)
  }
  // 对照：长度字段合法（恰等于体）→ 照常 1 轨
  let body = hdrl + av_movi()
  let ok = b"RIFF" + av_le32(body.length().to_int64() + 4L) + b"AVI " + body
  assert_eq(@moodiainfo.probe(@moodiainfo.memory_reader(ok)).tracks.length(), 1)
}

///|
async test "AVI 混合字节序的长度解释要用总码率和第二个头位置证明：小端根 + RIFX（大端 16）续段若按小端读成 2^28 会判截断、总码率留空；读对则按整片且第二个（小端）AVIX 头在 +24 恰读一次；大端根（RIFX）+ 小端 RIFF 续段同理" {
  // 小端根 + RIFX AVIX（大端长度 16）+ 小端 RIFF AVIX（长 16）；前面垫 600 字节 JUNK 让续段头落到头窗口之外才会真经 Reader
  let junk = av_chunk(b"JUNK", wv_zeros(600))
  let body = junk + av4_hdrl(Some(100L)) + av_movi()
  let a = 8L + body.length().to_int64() + 4L
  let avix_be = b"RIFX" +
    cx_be32(16L) +
    b"AVIX" +
    b"LIST" +
    cx_be32(4L) +
    b"movi"
  let avix_le = b"RIFF" +
    av_le32(16L) +
    b"AVIX" +
    b"LIST" +
    av_le32(4L) +
    b"movi"
  let file = b"RIFF" +
    av_le32(body.length().to_int64() + 4L) +
    b"AVI " +
    body +
    avix_be +
    avix_le
  assert_true(a > 512L)
  let r = avr_new(length=file.length().to_int64(), chunks=[(0L, file)])
  let report = @moodiainfo.probe(r)
  assert_eq(report.duration, Some({ units: 4000000, timescale: 1000000, }))
  // 大端 16 若读成小端 = 0x10000000 → 续段越出文件 → 截断 → 总码率留空；读对 → 按整片
  assert_eq(report.bitrate, Some(file.length().to_int64() * 8L / 4L))
  // 第一个续段头在 a、第二个在 a + 24（8 + 16）恰读一次 12 字节（解释错则永远读不到第二个头）
  assert_eq(avr_exact_reads(r, a, 12), 1)
  assert_eq(avr_exact_reads(r, a + 24L, 12), 1)
  assert_eq(avr_bytes(r) <= 1024L, true)
  // 大端根（RIFX：JUNK / hdrl / avih / strh / strf 全大端）+ 小端 RIFF AVIX（长 16）
  let be_junk = wv_chunk(b"JUNK", wv_zeros(600), be=true)
  let be_avih = cx_be32(40000L) +
    cx_be32(0L) +
    cx_be32(0L) +
    cx_be32(0L) +
    cx_be32(50L) +
    cx_be32(0L) +
    cx_be32(1L) +
    cx_be32(0L) +
    cx_be32(320L) +
    cx_be32(240L) +
    wv_zeros(16)
  let be_strh = b"vids" +
    b"H264" +
    cx_be32(0L) +
    b"\x00\x00" +
    b"\x00\x00" +
    cx_be32(0L) +
    cx_be32(1L) +
    cx_be32(25L) +
    cx_be32(0L) +
    cx_be32(50L) +
    wv_zeros(20)
  let be_strf = cx_be32(40L) +
    cx_be32(320L) +
    cx_be32(240L) +
    b"\x00\x01" +
    b"\x00\x18" +
    b"H264" +
    wv_zeros(20)
  let be_strl = wv_chunk(
    b"LIST",
    b"strl" +
    wv_chunk(b"strh", be_strh, be=true) +
    wv_chunk(b"strf", be_strf, be=true),
    be=true,
  )
  let be_dmlh = wv_chunk(
    b"LIST",
    b"odml" + wv_chunk(b"dmlh", cx_be32(100L) + cx_be32(0L), be=true),
    be=true,
  )
  let be_hdrl = wv_chunk(
    b"LIST",
    b"hdrl" + wv_chunk(b"avih", be_avih, be=true) + be_strl + be_dmlh,
    be=true,
  )
  let be_movi = wv_chunk(b"LIST", b"movi", be=true)
  let be_body = be_junk + be_hdrl + be_movi
  let be_file = b"RIFX" +
    cx_be32(be_body.length().to_int64() + 4L) +
    b"AVI " +
    be_body +
    avix_le +
    avix_le
  let a2 = 8L + be_body.length().to_int64() + 4L
  assert_true(a2 > 512L)
  let r2 = avr_new(length=be_file.length().to_int64(), chunks=[(0L, be_file)])
  let report2 = @moodiainfo.probe(r2)
  assert_eq(report2.duration, Some({ units: 4000000, timescale: 1000000, }))
  // 小端 16 若读成大端 = 0x10000000 → 截断 → 总码率留空；读对 → 按整片
  assert_eq(report2.bitrate, Some(be_file.length().to_int64() * 8L / 4L))
  assert_eq(avr_exact_reads(r2, a2, 12), 1)
  assert_eq(avr_exact_reads(r2, a2 + 24L, 12), 1)
}

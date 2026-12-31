///|
// AVI 的黑盒测试（二）：ODML 多段（AVIX）、总数口径（矛盾 vs 缺证）、层级严格与边界、第二个手算独立字面量。
// 预期值按 AVI / ODML 原始字段与偏移手算，不从实现反推；助手（av_chunk / av_riff / av_avih / av_strh …）在 avi_test.mbt。

///|
/// ODML 多段：RIFF AVI 首段（avih 50 帧、dmlh 总 100）+ 两个 RIFF AVIX 续段；第二个 AVIX 头落在 8589934584（> 4 GiB），
/// 必须有且只有一次 12 字节头读取；续段 movi 1 GiB 不扫、不引入伪轨；总时长按 dmlh、总码率按整片。
async test "AVI ODML 多段（AVIX ×2，第二个头 > 4 GiB）：按 dmlh 报总时长、续段只读 12 字节头、禁读区间与上限" {
  let video = av_chunk(
      b"strh",
      av_strh(fcc_type=b"vids", handler=b"H264", scale=1L, rate=25L, length=50L),
    ) +
    av_chunk(
      b"strf",
      av_strf_v(width=320L, height=240L, bitcount=24, compression=b"H264"),
    )
  let hdrl = av_hdrl(
    avih=av_avih(usec_per_frame=40000L, total_frames=50L, streams=1L),
    streams=[video],
    dmlh_total=100L,
  )
  // 首段 RIFF：长度 0xFFFFFFF8（4294967288），JUNK 体填满；首段止于 A1 = 8 + 4294967288 = 4294967296
  // 前缀截到 JUNK 头结束（#23 纠正：avi2 把 LIST movi 紧拼在 JUNK 头后，按声明它落在 JUNK 载荷里，是空证明）；
  // 首段末的 12 字节 LIST movi 按绝对偏移放在 a1 − 12
  let (first, a1) = avr_first_segment(hdrl~, riff_size=0xFFFFFFF8L)
  let movi_tail = b"LIST" + av_le32(4L) + b"movi"
  // AVIX #1 @A1：长度 0xFFFFFFF0（4294967280）；体 = "AVIX" 4 + LIST movi（声明 = 长度 − 12，正好填到段尾）；
  // 止于 A2 = A1 + 8 + 4294967280 = 8589934584
  let avix1_size = 0xFFFFFFF0L
  let avix1 = b"RIFF" +
    av_le32(avix1_size) +
    b"AVIX" +
    b"LIST" +
    av_le32(avix1_size - 12L) +
    b"movi"
  let a2 = a1 + 8L + avix1_size
  assert_eq(a2, 8589934584L)
  // AVIX #2 @A2（> 4 GiB）：体 = "AVIX" 4 + LIST movi 12 = 16，RIFF 长 16、块 24；文件止于 A2 + 24
  let avix2 = b"RIFF" + av_le32(16L) + b"AVIX" + b"LIST" + av_le32(4L) + b"movi"
  assert_eq(avix2.length(), 24)
  let total = a2 + 24L
  let vr = avr_new(length=total, chunks=[
    (0L, first),
    (a1 - 12L, movi_tail),
    (a1, avix1),
    (a2, avix2),
  ])
  let report = @moodiainfo.probe(vr)
  assert_eq(report.tracks.length(), 1)
  assert_eq(report.duration, Some({ units: 4000000, timescale: 1000000, }))
  // 总码率 = 整片字节 × 8 ÷ 4 秒（不是首段 2 秒）
  assert_eq(report.bitrate, Some(total * 8L / 4L))
  // 头窗口后每次读取都在允许区间内、实回 = 请求（JUNK / movi 载荷禁读）
  let allowed = avr_allowed(prefix_len=first.length().to_int64(), a1~, a2~)
  assert_eq(avr_violations(vr, skip=2, allowed~).length(), 0)
  // 读取分列：头窗口两次读 @0（16 嗅探 + 512）；首段末 LIST 头 @a1 − 12、种类 @a1 − 4；两个续段头各恰一次 12 字节；A2（> 4 GiB）
  assert_eq(vr.log[0].at, 0L)
  assert_eq(vr.log[0].want, 16)
  assert_eq(vr.log[1].at, 0L)
  assert_eq(vr.log[1].want, 512)
  assert_eq(avr_exact_reads(vr, a1 - 12L, 8), 1)
  assert_eq(avr_exact_reads(vr, a1 - 4L, 4), 1)
  assert_eq(avr_exact_reads(vr, a1, 12), 1)
  assert_eq(avr_exact_reads(vr, a2, 12), 1)
  assert_true(avr_bytes(vr) <= 1024L)
}

///|
/// ODML 口径分列：有续段没 dmlh → 总数缺证（容器时长 / 总码率留空，不退到轨值）；dmlh 少于 avih → 矛盾留空；
/// dmlh 多于 avih 但文件里没有续段 → 声明的总数不在文件里，留空；续段声明超出文件 → 头读过、声明照报；
/// 伪造尾部（RIFF WAVE / 垃圾 / 半截 RIFF）→ 不算续段、不引入伪轨。
async test "AVI ODML 口径：缺 dmlh / dmlh 矛盾 / 无续段 / 续段截断 / 伪造尾部——矛盾与缺证分开，首段时长不顶总时长，总码率不退到轨值" {
  let video = av_chunk(
      b"strh",
      av_strh(fcc_type=b"vids", handler=b"H264", scale=1L, rate=25L, length=50L),
    ) +
    av_chunk(
      b"strf",
      av_strf_v(width=320L, height=240L, bitcount=24, compression=b"H264"),
    )
  let hdrl_no_dmlh = av_hdrl(
    avih=av_avih(usec_per_frame=40000L, total_frames=50L, streams=1L),
    streams=[video],
  )
  let hdrl_dmlh = fn(total : Int64) -> Bytes {
    av_hdrl(
      avih=av_avih(usec_per_frame=40000L, total_frames=50L, streams=1L),
      streams=[video],
      dmlh_total=total,
    )
  }
  let avix = b"RIFF" + av_le32(20L) + b"AVIX" + b"LIST" + av_le32(4L) + b"movi"
  let with_tail = fn(hdrl : Bytes, tail : Bytes) -> Bytes {
    let b = hdrl + av_movi()
    b"RIFF" + av_le32(b.length().to_int64() + 4L) + b"AVI " + b + tail
  }
  // 有续段、没 dmlh：总数缺证 → 容器时长与总码率留空（轨事实照报、不退到轨时长算码率）
  let report = @moodiainfo.probe(
    @moodiainfo.memory_reader(with_tail(hdrl_no_dmlh, avix)),
  )
  assert_eq(report.tracks.length(), 1)
  assert_eq(av_vtrack(report).duration, Some({ units: 50, timescale: 25, }))
  assert_eq(report.duration, None)
  assert_eq(report.bitrate, None)
  // dmlh 30 < avih 50 且有续段：矛盾 → 留空
  let report = @moodiainfo.probe(
    @moodiainfo.memory_reader(with_tail(hdrl_dmlh(30L), avix)),
  )
  assert_eq(report.duration, None)
  assert_eq(report.bitrate, None)
  // dmlh 100 > avih 50 但没有续段（文件在首段就结束）：声明的总数不在文件里 → 留空
  let report = @moodiainfo.probe(
    @moodiainfo.memory_reader(av_riff(hdrl_dmlh(100L) + av_movi())),
  )
  assert_eq(report.duration, None)
  assert_eq(report.bitrate, None)
  // dmlh 100 = avih 100：单段自洽 → 按声明报
  let report = @moodiainfo.probe(
    @moodiainfo.memory_reader(
      av_riff(
        av_hdrl(
          avih=av_avih(usec_per_frame=40000L, total_frames=100L, streams=1L),
          streams=[video],
          dmlh_total=100L,
        ) +
        av_movi(),
      ),
    ),
  )
  assert_eq(report.duration, Some({ units: 4000000, timescale: 1000000, }))
  // 续段声明超出文件（RIFF AVIX 说 1 MiB、实际只到文件尾）：头读过、按声明报总数、不扫载荷
  let file = with_tail(
    hdrl_dmlh(100L),
    b"RIFF" + av_le32(1048576L) + b"AVIX" + b"LIST" + av_le32(4L) + b"movi",
  )
  let report = @moodiainfo.probe(@moodiainfo.memory_reader(file))
  assert_eq(report.duration, Some({ units: 4000000, timescale: 1000000, }))
  // 物理截断：文件大小不是整片大小 → 总码率留空
  assert_eq(report.bitrate, None)
  assert_eq(report.tracks.length(), 1)
  // 伪造尾部：RIFF WAVE / JUNK 垃圾 / "RIFF" 半截 → 都不算续段；dmlh == avih 时照报，dmlh > avih 时留空；轨数不变
  for
    tail in [
      b"RIFF" + av_le32(4L) + b"WAVE",
      b"JUNK" + av_le32(8L) + wv_zeros(8),
      b"RIFF" + av_le32(4L),
    ] {
    let ok = @moodiainfo.probe(
      @moodiainfo.memory_reader(with_tail(hdrl_dmlh(50L), tail)),
    )
    assert_eq(ok.tracks.length(), 1)
    assert_eq(ok.duration, Some({ units: 2000000, timescale: 1000000, }))
    let bad = @moodiainfo.probe(
      @moodiainfo.memory_reader(with_tail(hdrl_dmlh(100L), tail)),
    )
    assert_eq(bad.tracks.length(), 1)
    assert_eq(bad.duration, None)
    assert_eq(bad.bitrate, None)
  }
}

///|
/// 层级严格：顶级伪 strl、INFO 里嵌 hdrl、strl 里嵌 strl 都不能注入或污染真轨；strf 早于 strh 照读；avih 在 strl 之后照读；
/// 奇数填充不算进子范围（strn 只拿到自己那 1 字节，不把下一块的首字节 'L' 吃进名字）；avih 声明 56 父余 40 → 不当完整；
/// LIST 长度 0..3 不读下一块
async test "AVI 层级与边界：伪 strl / INFO 内嵌 hdrl / 嵌套 strl 不注入；strf 先于 strh；avih 后置；奇数填充；avih 父余 40；LIST 长 3" {
  let strh = av_chunk(
    b"strh",
    av_strh(fcc_type=b"vids", handler=b"H264", scale=1L, rate=25L, length=50L),
  )
  let strf = av_chunk(
    b"strf",
    av_strf_v(width=320L, height=240L, bitcount=24, compression=b"H264"),
  )
  let avih = av_chunk(
    b"avih",
    av_avih(usec_per_frame=40000L, total_frames=50L, streams=1L),
  )
  let real = av_list(b"strl", strh + strf)
  // 顶级伪 strl（在 hdrl 之外）+ INFO 里嵌 hdrl（avih 999 帧 + 另一条音频 strl）+ 真 strl 里再嵌 strl（另一条 strh 100 帧）
  let fake_top = av_list(
    b"strl",
    av_chunk(
      b"strh",
      av_strh(
        fcc_type=b"auds",
        handler=b"\x00\x00\x00\x00",
        scale=1L,
        rate=48000L,
        length=96000L,
        sample_size=2L,
      ),
    ) +
    av_chunk(b"strf", wv_fmt(tag=1, channels=2, rate=48000L, bits=16)),
  )
  let nested_hdrl = av_list(
    b"INFO",
    av_list(
      b"hdrl",
      av_chunk(
        b"avih",
        av_avih(usec_per_frame=40000L, total_frames=999L, streams=1L),
      ) +
      fake_top,
    ) +
    av_chunk(b"INAM", b"t\x00"),
  )
  let nested_strl = av_list(
    b"strl",
    strh +
    strf +
    av_list(
      b"strl",
      av_chunk(
        b"strh",
        av_strh(
          fcc_type=b"vids",
          handler=b"XVID",
          scale=1L,
          rate=25L,
          length=100L,
        ),
      ),
    ),
  )
  let hdrl = av_list(b"hdrl", avih + nested_strl)
  let file = av_riff(fake_top + hdrl + nested_hdrl + av_movi())
  let report = @moodiainfo.probe(@moodiainfo.memory_reader(file))
  assert_eq(av_kinds(report), "V")
  assert_eq(report.duration, Some({ units: 2000000, timescale: 1000000, }))
  let v = av_vtrack(report)
  assert_eq(v.duration, Some({ units: 50, timescale: 25, }))
  assert_eq(v.codec_id, Some("H264"))
  assert_eq(wv_tags(report), [("INAM", "t")])
  // strf 早于 strh：尺寸与压缩标识照读
  let swapped = av_riff(
    av_list(b"hdrl", avih + av_list(b"strl", strf + strh)) + av_movi(),
  )
  let v = av_vtrack(@moodiainfo.probe(@moodiainfo.memory_reader(swapped)))
  assert_eq(v.width, 320)
  assert_eq(v.height, 240)
  assert_eq(v.codec, Some("h264"))
  // avih 在 strl 之后：照读
  let late_avih = av_riff(av_list(b"hdrl", real + avih) + av_movi())
  assert_eq(
    @moodiainfo.probe(@moodiainfo.memory_reader(late_avih)).duration,
    Some({ units: 2000000, timescale: 1000000, }),
  )
  // 奇数填充不算进子范围：strl 声明 77 = "strl" 4 + strh 块 64 + strn 头 8 + 1 字节 "v"；strn 声明 5；
  // 第 77 字节是填充位（放可见的 'P'），strl 之后是 hdrl 的末尾（hdrl 体 = 4 + 64 + 8 + 77 + 1 = 154），
  // 根级的下一块是 LIST INFO（体 "INFO" 4 + ICMT 块 10 = 14）；strn 只能拿到自己那 1 字节 "v"，不能把填充位的 'P' 吃进名字
  let strl_odd = b"LIST" +
    av_le32(77L) +
    b"strl" +
    strh +
    b"strn" +
    av_le32(5L) +
    b"v" +
    b"P"
  let file2 = av_riff(
    av_list(b"hdrl", avih + strl_odd) +
    av_list(b"INFO", av_chunk(b"ICMT", b"x")) +
    av_movi(),
  )
  let report2 = @moodiainfo.probe(@moodiainfo.memory_reader(file2))
  let v = av_vtrack(report2)
  assert_eq(v.title, Some("v"))
  assert_eq(wv_tags(report2), [("ICMT", "x")])
  // avih 声明 56、父 hdrl 只剩 40：不能缩短 want 当完整 → 容器时长留空（strl 在父之外，不报轨）
  let hdrl_short = b"LIST" +
    av_le32(52L) +
    b"hdrl" +
    b"avih" +
    av_le32(56L) +
    av_avih(usec_per_frame=40000L, total_frames=50L, streams=1L)[:40].to_owned()
  let report3 = @moodiainfo.probe(
    @moodiainfo.memory_reader(av_riff(hdrl_short + real + av_movi())),
  )
  assert_eq(report3.duration, None)
  assert_eq(report3.tracks.length(), 0)
  // LIST 长度 3（只有 "hdl"）：不进、不读下一块的首字节当种类
  let hdrl3 = b"LIST" + av_le32(3L) + b"hdl" + b"I"
  let report4 = @moodiainfo.probe(
    @moodiainfo.memory_reader(
      av_riff(hdrl3 + b"ST" + av_le32(4L) + b"hdrl" + av_movi()),
    ),
  )
  assert_eq(report4.duration, None)
  assert_eq(report4.tracks.length(), 0)
}

///|
/// 第二个独立字面量（手算）：strf 先于 strh、负高度 −240（自上而下）、fccHandler 全 0 → codec_id 退到 biCompression "XVID"；
/// avih 每帧 33367 μs 是 30000/1001 的舍入值，轨帧率必须精确 30000/1001、源时长按 dwRate 算（300 × 1001 / 30000），不按 μs；
/// 音频 2 秒、视频 10 秒不等长不是损坏。
async test "AVI 独立字面量 2：strf 先于 strh、负高度、handler 全 0 退 biCompression、舍入 μs 与精确轨率分列、多轨时长不等长不算损坏" {
  // 偏移手算：根 12；hdrl LIST 头 @12、体 @20（"hdrl"）；avih 头 @24、体 @32（56）→ 88；
  // 视频 strl LIST 头 @88、体 @96（"strl"）；strf 头 @100、体 @108（40）→ 148；strh 头 @148、体 @156（56）→ 212
  //（视频 strl 体 = 4 + 48 + 64 = 116 = 0x74 → 块 124）；音频 strl LIST 头 @212、体 @220（"strl"）；strh 头 @224、体 @232（56）→ 288；
  // strf 头 @288、体 @296（16）→ 312（音频 strl 体 = 4 + 64 + 24 = 92 = 0x5C → 块 100）；hdrl 止 @20 + 4 + 64 + 124 + 100 = 312
  //（hdrl 体 292 = 0x12C → 块 300）；movi LIST 头 @312、体 @320（"movi"）→ 324（块 12）；RIFF 长度字段 = 4 + 292 + 12 = 308 = 0x134；文件 324
  //（首版手算把 RIFF 长度写成 312、音频 strl 的 LIST 长度写成块总长 100、每帧 μs 写成 0x8237 = 33335、音频 dwLength 写成 0x3E80 = 16000，
  // 首跑逐条抓出，改正：96000 = 0x17700）
  let strf_v = b"\x28\x00\x00\x00" +
    b"\x80\x02\x00\x00" +
    b"\x10\xFF\xFF\xFF" +
    b"\x01\x00" +
    b"\x18\x00" +
    b"XVID" +
    wv_zeros(20)
  let strh_v = b"vids" +
    b"\x00\x00\x00\x00" +
    b"\x00\x00\x00\x00" +
    b"\x00\x00" +
    b"\x00\x00" +
    b"\x00\x00\x00\x00" +
    b"\xE9\x03\x00\x00" +
    b"\x30\x75\x00\x00" +
    b"\x00\x00\x00\x00" +
    b"\x2C\x01\x00\x00" +
    wv_zeros(20)
  let strh_a = b"auds" +
    b"\x00\x00\x00\x00" +
    b"\x00\x00\x00\x00" +
    b"\x00\x00" +
    b"\x00\x00" +
    b"\x00\x00\x00\x00" +
    b"\x01\x00\x00\x00" +
    b"\x80\xBB\x00\x00" +
    b"\x00\x00\x00\x00" +
    b"\x00\x77\x01\x00" +
    wv_zeros(20)
  let strf_a = b"\x01\x00" +
    b"\x02\x00" +
    b"\x80\xBB\x00\x00" +
    b"\x00\x77\x01\x00" +
    b"\x04\x00" +
    b"\x10\x00"
  let file = b"RIFF" +
    b"\x34\x01\x00\x00" +
    b"AVI " +
    b"LIST" +
    b"\x2C\x01\x00\x00" +
    b"hdrl" +
    b"avih" +
    b"\x38\x00\x00\x00" +
    b"\x57\x82\x00\x00" +
    b"\x00\x00\x00\x00" +
    b"\x00\x00\x00\x00" +
    b"\x00\x00\x00\x00" +
    b"\x2C\x01\x00\x00" +
    b"\x00\x00\x00\x00" +
    b"\x02\x00\x00\x00" +
    b"\x00\x00\x00\x00" +
    b"\x80\x02\x00\x00" +
    b"\xF0\x00\x00\x00" +
    wv_zeros(16) +
    b"LIST" +
    b"\x74\x00\x00\x00" +
    b"strl" +
    b"strf" +
    b"\x28\x00\x00\x00" +
    strf_v +
    b"strh" +
    b"\x38\x00\x00\x00" +
    strh_v +
    b"LIST" +
    b"\x5C\x00\x00\x00" +
    b"strl" +
    b"strh" +
    b"\x38\x00\x00\x00" +
    strh_a +
    b"strf" +
    b"\x10\x00\x00\x00" +
    strf_a +
    b"LIST" +
    b"\x08\x00\x00\x00" +
    b"movi"
  assert_eq(file.length(), 324)
  assert_eq(file[108:112].to_owned(), b"\x28\x00\x00\x00")
  assert_eq(file[156:160].to_owned(), b"vids")
  assert_eq(file[232:236].to_owned(), b"auds")
  let report = @moodiainfo.probe(@moodiainfo.memory_reader(file))
  assert_eq(av_kinds(report), "VA")
  let v = av_vtrack(report)
  assert_eq(v.width, 640)
  assert_eq(v.height, 240)
  assert_eq(v.codec_id, Some("XVID"))
  assert_eq(v.codec, Some("mpeg4"))
  // 轨率精确 30000/1001；源时长 300 × 1001 / 30000，不是 300 × 33367 μs
  assert_eq(v.frame_rate, Some({ num: 30000, den: 1001, }))
  assert_eq(v.duration, Some({ units: 300300, timescale: 30000, }))
  // 容器时长按 avih 的舍入 μs：300 × 33367 = 10010100 / 1000000（与轨时长 10010100/1000000 相同量级、口径不同）
  assert_eq(report.duration, Some({ units: 10010100, timescale: 1000000, }))
  // 音频 2 秒、视频约 10 秒：不等长不是损坏，各报各的
  match report.tracks[1] {
    Audio(a) => {
      assert_eq(a.duration, Some({ units: 96000, timescale: 48000, }))
      assert_eq(a.sample_rate, Some(48000))
      assert_eq(a.channels, Some(2))
    }
    _ => fail("应音频")
  }
}

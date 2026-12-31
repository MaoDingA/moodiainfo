///|
/// MKV/WebM V_AV1 经公开 `probe` 的黑盒测试（av1_1）。
/// 真样本 17 字节 CodecPrivate 字面量来自 验证记录/25（av1_8bit / av1_10bit / av1_pc；tv 与 8bit 逐字节同）。
/// 只取 17 字节——`63 A2 91` 去 vint 标志位 = 17，之后是段级 Tags ID `12 54 C03 67`（验证记录/26）。
/// 手算字面量：色彩描述 / sRGB 特例 / reduced 单色三条按规范 5.5.1 逐位手排。合成单测，不计覆盖率。

///|
fn mkbt_av1_track(
  n : Int64,
  cp : Bytes,
  extra_video~ : Bytes = b"",
  tail~ : Bytes = b"",
) -> Bytes {
  mkbt_track(
    n,
    1L,
    b"V_AV1",
    mkbt_el(
      b"\xE0",
      mkbt_el(b"\xB0", mkbt_uint(64L)) +
      mkbt_el(b"\xBA", mkbt_uint(64L)) +
      extra_video,
    ) +
    mkbt_codec_private(cp) +
    tail,
  )
}

///|
fn av1_range(c : @moodiainfo.ColorInfo?) -> Bool? {
  match c {
    Some(k) => k.full_range
    None => None
  }
}

///|
fn av1_key(c : @moodiainfo.ColorInfo?) -> @moodiainfo.ColorInfo raise {
  match c {
    Some(k) => k
    None => fail("应有色彩信息")
  }
}

///|
async test "av1_1 真记录 17 字节：av1_8bit / av1_10bit / av1_pc → 8 / 10 / 8 位、4:2:0、full_range false / false / true；真文件没有色彩描述 → primaries 空" {
  let r8 = mkt_bytes("81000c000a0b02000005157ffc02f80040")
  let r10 = mkt_bytes("81004c000a0b02000005157ffc02f84040")
  let rpc = mkt_bytes("81000c000a0b02000005157ffc02f80840")
  let report = @moodiainfo.probe(
    @moodiainfo.memory_reader(
      mkbt_min_file(
        mkbt_av1_track(1L, r8) +
        mkbt_av1_track(2L, r10) +
        mkbt_av1_track(3L, rpc),
      ),
    ),
  )
  assert_eq(report.tracks.length(), 3)
  let v1 = mkbt_video_of(report, 0)
  assert_eq((v1.width, v1.height, v1.bit_depth), (64, 64, Some(8)))
  assert_eq(v1.chroma_subsampling, Some(@moodiainfo.ChromaFormat::Yuv420))
  assert_eq(av1_range(v1.color), Some(false))
  assert_eq(av1_key(v1.color).primaries, None)
  let v2 = mkbt_video_of(report, 1)
  assert_eq((v2.bit_depth, av1_range(v2.color)), (Some(10), Some(false)))
  let v3 = mkbt_video_of(report, 2)
  assert_eq((v3.bit_depth, av1_range(v3.color)), (Some(8), Some(true)))
  let json = report.to_json_string()
  assert_eq(json.contains("\"codec\": \"av1\""), true)
  assert_eq(json.contains("\"bit_depth\": 10"), true)
  assert_eq(json.contains("\"full_range\": true"), true)
}

///|
async test "av1_1 手算字面量经 probe：色彩描述 → primaries/transfer/matrix 1/1/1、range 0；sRGB 特例 profile 0 → 不合规留空（av1_2 ②）；reduced 单色；容器 Colour 优先" {
  let col = mkt_bytes("81000e000a0e02000005157ffc02f81010101440")
  let srgb = mkt_bytes("810000000a0d02000005157ffc02f81010d002")
  let mono = mkt_bytes("81001c000a0618157ffc0440")
  // 容器显式：Colour > primaries 9 / transfer 9 / matrix 9 / Range 1（limited）→ 序列头的 1/1/1/full 不覆盖
  let explicit = mkbt_el(
    b"\x55\xB0",
    mkbt_el(b"\x55\xBB", mkbt_uint(9L)) +
    mkbt_el(b"\x55\xBA", mkbt_uint(9L)) +
    mkbt_el(b"\x55\xB1", mkbt_uint(9L)) +
    mkbt_el(b"\x55\xB9", mkbt_uint(1L)),
  )
  let report = @moodiainfo.probe(
    @moodiainfo.memory_reader(
      mkbt_min_file(
        mkbt_av1_track(1L, col) +
        mkbt_av1_track(2L, srgb) +
        mkbt_av1_track(3L, mono) +
        mkbt_av1_track(4L, col, extra_video=explicit),
      ),
    ),
  )
  assert_eq(report.tracks.length(), 4)
  let k1 = av1_key(mkbt_video_of(report, 0).color)
  assert_eq(
    (k1.primaries, k1.transfer, k1.matrix, k1.full_range),
    (Some(1), Some(1), Some(1), Some(false)),
  )
  // av1_2 ②：profile 0 + sRGB（强制 4:4:4）与 seq_profile 表不符 → 整条不采信（旧版当正例，sRGB 合法正例见 av1_2 ② 用例）
  let v2 = mkbt_video_of(report, 1)
  assert_eq((v2.bit_depth, v2.chroma_subsampling, v2.color), (None, None, None))
  let v3 = mkbt_video_of(report, 2)
  assert_eq(
    (v3.chroma_subsampling, v3.bit_depth),
    (Some(@moodiainfo.ChromaFormat::Monochrome), Some(8)),
  )
  let k4 = av1_key(mkbt_video_of(report, 3).color)
  assert_eq(
    (k4.primaries, k4.transfer, k4.matrix, k4.full_range),
    (Some(9), Some(9), Some(9), Some(false)),
  )
}

///|
async test "av1_1 哨兵：CodecPrivate 17 字节之后在 TrackEntry 里挂 Name、段级挂 Tags（12 54 C03 67 + 真文件同款头几字节）→ 解码与裸 17 字节逐字段同" {
  let r8 = mkt_bytes("81000c000a0b02000005157ffc02f80040")
  let bare = @moodiainfo.probe(
    @moodiainfo.memory_reader(mkbt_min_file(mkbt_av1_track(1L, r8))),
  )
  let tags = mkbt_el(
    b"\x12\x54\xC3\x67",
    mkt_bytes("fd73739f63c08067c89945a387"),
  )
  let sentineled = @moodiainfo.probe(
    @moodiainfo.memory_reader(
      mkbt_min_file(
        mkbt_av1_track(1L, r8, tail=mkbt_el(b"\x73\xC8", b"x")) + tags,
      ),
    ),
  )
  let a = mkbt_video_of(bare, 0)
  let b = mkbt_video_of(sentineled, 0)
  assert_eq(
    (a.bit_depth, a.chroma_subsampling),
    (b.bit_depth, b.chroma_subsampling),
  )
  assert_eq(
    (av1_range(a.color), av1_range(b.color)),
    (Some(false), Some(false)),
  )
}

///|
async test "av1_1 反例：重复序列头 / 不在首位 / has_size=0 → 位深与色度全空；序列头截断（含旧夹具 0A 0B 00 00）→ 固定头照报、色彩不取；多轨隔离；短读 / I/O" {
  let r8 = mkt_bytes("81000c000a0b02000005157ffc02f80040")
  let head = mkt_bytes("81000c00")
  let seq = r8[4:].to_owned()
  // 旧夹具 mkv_test:1297 那种尾部 0A 0B 00 00：obu_size 11 但只剩 2 字节 → 序列头截断 → 保留固定头（10 位 4:2:0）、色彩不取
  let cut = mkt_bytes("81004c00") + mkt_bytes("0a0b0000")
  let report = @moodiainfo.probe(
    @moodiainfo.memory_reader(
      mkbt_min_file(
        mkbt_av1_track(1L, head + seq + seq) +
        mkbt_av1_track(2L, head + mkt_bytes("1200") + seq) +
        mkbt_av1_track(3L, head + mkt_bytes("080b") + seq[2:].to_owned()) +
        mkbt_av1_track(4L, cut) +
        mkbt_av1_track(5L, r8) +
        mkbt_av1_track(6L, mkt_bytes("81004c00") + mkt_bytes("0a0b02")),
      ),
    ),
  )
  assert_eq(report.tracks.length(), 6)
  for i in [0, 1, 2] {
    let v = mkbt_video_of(report, i)
    assert_eq((v.bit_depth, v.chroma_subsampling, v.color), (None, None, None))
  }
  let v4 = mkbt_video_of(report, 3)
  assert_eq(
    (v4.bit_depth, v4.chroma_subsampling),
    (Some(10), Some(@moodiainfo.ChromaFormat::Yuv420)),
  )
  assert_eq(v4.color, None)
  let v5 = mkbt_video_of(report, 4)
  assert_eq((v5.bit_depth, av1_range(v5.color)), (Some(8), Some(false)))
  let v6 = mkbt_video_of(report, 5)
  assert_eq((v6.bit_depth, v6.color), (Some(10), None))
  // 短读 20 字节不报轨；I/O 第 3 次读取抛出
  let data = mkbt_min_file(mkbt_av1_track(1L, r8))
  assert_eq(@moodiainfo.probe(vr_short(data, 20)).tracks.length(), 0)
  let vr = vr_fail(data, 3)
  try @moodiainfo.probe(vr) catch {
    @moodiainfo.ReaderError::Io(source~) =>
      inspect(source, content="virtual read failure")
    _ => fail("应抛 Io")
  } noraise {
    _ => fail("应抛 ReaderError")
  }
}

///|
async test "av1_1 旧 profile 回归：profile 2 high=0 → 8 位 4:2:2；profile 2 12 位 420 / 444；profile 2 单色 8 位（规范支持）；保留 profile 7 仍空" {
  let report = @moodiainfo.probe(
    @moodiainfo.memory_reader(
      mkbt_min_file(
        mkbt_av1_track(1L, mkt_bytes("81400800")) +
        mkbt_av1_track(2L, mkt_bytes("81406c00")) +
        mkbt_av1_track(3L, mkt_bytes("81406000")) +
        mkbt_av1_track(4L, mkt_bytes("81401c00")) +
        mkbt_av1_track(5L, mkt_bytes("81e00c00")),
      ),
    ),
  )
  let v1 = mkbt_video_of(report, 0)
  assert_eq(
    (v1.bit_depth, v1.chroma_subsampling),
    (Some(8), Some(@moodiainfo.ChromaFormat::Yuv422)),
  )
  let v2 = mkbt_video_of(report, 1)
  assert_eq(
    (v2.bit_depth, v2.chroma_subsampling),
    (Some(12), Some(@moodiainfo.ChromaFormat::Yuv420)),
  )
  let v3 = mkbt_video_of(report, 2)
  assert_eq(
    (v3.bit_depth, v3.chroma_subsampling),
    (Some(12), Some(@moodiainfo.ChromaFormat::Yuv444)),
  )
  let v4 = mkbt_video_of(report, 3)
  assert_eq(
    (v4.bit_depth, v4.chroma_subsampling),
    (Some(8), Some(@moodiainfo.ChromaFormat::Monochrome)),
  )
  let v5 = mkbt_video_of(report, 4)
  assert_eq((v5.bit_depth, v5.chroma_subsampling), (None, None))
}

///|
/// av1_2 ①：以真 17 字节为基准（av1_8bit `81000c00` + `0a0b` + 11 字节序列头，头里位深 8），只把固定头改成
/// `81004c00`（位深 10）制造「配置记录 vs 序列头」冲突，后面接各种截断 / 非法 OBU——冲突已证，不能被后面的截断掩盖
///（旧实现：后面 OBU 一截断就返回 Truncated → 退回固定头单独合法 → 报出 10 位，冲突被吞）。
/// 只有序列头本身不全（真正未能判定）才保留固定头位深 / 色度、不取色彩；固定头与头一致时后面截断不影响已证的头。
/// 另核 leb128 尺寸先按 Int64 与剩余量比再转换（2^32−1 不回绕成负数）。
async test "av1_2 ①：固定头与序列头冲突后接截断 / 非法 OBU → 冲突不恢复；真截断才保留固定头；Int64 先比再转" {
  let seq = mkt_bytes("0a0b02000005157ffc02f80040")
  let report = @moodiainfo.probe(
    @moodiainfo.memory_reader(
      mkbt_min_file(
        mkbt_av1_track(1L, mkt_bytes("81004c00") + seq) +
        mkbt_av1_track(2L, mkt_bytes("81004c00") + seq + mkt_bytes("2a")) +
        mkbt_av1_track(3L, mkt_bytes("81004c00") + seq + mkt_bytes("2a04")) +
        mkbt_av1_track(4L, mkt_bytes("81004c00") + seq + mkt_bytes("0a")) +
        mkbt_av1_track(5L, mkt_bytes("81004c00") + seq + mkt_bytes("0a0b00")) +
        mkbt_av1_track(
          6L,
          mkt_bytes("81004c00") + mkt_bytes("1200") + mkt_bytes("0a0b00"),
        ) +
        mkbt_av1_track(7L, mkt_bytes("81004c00") + seq + mkt_bytes("0c0b")) +
        mkbt_av1_track(8L, mkt_bytes("81004c00") + mkt_bytes("0a0b0200")) +
        // 2^32−1 的 5 字节 leb128（0a ff ff ff ff 0f），无体（首版多写一个 ff → 6 字节超 2^32−1 → 冲突，logs/11 首败）
        mkbt_av1_track(9L, mkt_bytes("81004c00") + mkt_bytes("0affffffff0f")) +
        mkbt_av1_track(10L, mkt_bytes("81000c00") + seq + mkt_bytes("2a")) +
        mkbt_av1_track(11L, mkt_bytes("81000c00") + seq + mkt_bytes("2a04")) +
        mkbt_av1_track(
          12L,
          mkt_bytes("81000c00") + mkt_bytes("1200") + mkt_bytes("0a0b0200"),
        ) +
        mkbt_av1_track(13L, mkt_bytes("81000c00") + seq + mkt_bytes("2a020100")),
      ),
    ),
  )
  assert_eq(report.tracks.length(), 13)
  // 1–7：冲突已证 → 整条不采信（位深 / 色度 / 色彩全空）
  for i in [0, 1, 2, 3, 4, 5, 6] {
    let v = mkbt_video_of(report, i)
    assert_eq((v.bit_depth, v.chroma_subsampling, v.color), (None, None, None))
  }
  // 8–9：序列头本身不全 → 保留固定头（10 位 4:2:0），不取色彩
  for i in [7, 8] {
    let v = mkbt_video_of(report, i)
    assert_eq(
      (v.bit_depth, v.chroma_subsampling, v.color),
      (Some(10), Some(@moodiainfo.ChromaFormat::Yuv420), None),
    )
  }
  // 10–11：固定头与头一致，后面 OBU 截断不影响已证的头 → 位深 8 + 头里的 color_range
  for i in [9, 10] {
    let v = mkbt_video_of(report, i)
    assert_eq(
      (v.bit_depth, v.chroma_subsampling, av1_range(v.color)),
      (Some(8), Some(@moodiainfo.ChromaFormat::Yuv420), Some(false)),
    )
  }
  // 12：序列头不在首位（TD 之后）→ 冲突（旧版当截断退回固定头）
  let v12 = mkbt_video_of(report, 11)
  assert_eq(
    (v12.bit_depth, v12.chroma_subsampling, v12.color),
    (None, None, None),
  )
  // 13：头完整 + 合法 Metadata（size 2，体 01 00）→ 一切照头
  let v13 = mkbt_video_of(report, 12)
  assert_eq(
    (v13.bit_depth, v13.chroma_subsampling, av1_range(v13.color)),
    (Some(8), Some(@moodiainfo.ChromaFormat::Yuv420), Some(false)),
  )
}

///|
/// av1_2 ②：按规范原文（验证记录/17 行 5029–5037 seq_profile 表、5230 identity 约束；21 行 43 采样位置）核 sRGB 特例与采样位置。
/// sRGB（BT.709 / sRGB / identity）在 color_config 里强制 4:4:4——profile 0 只许 4:2:0、profile 2 的 8/10 位只许 4:2:2，
/// 所以合法正例是 profile 1（或 profile 2 的 12 位）；旧夹具 profile 0 + 444 绕过了固定头单独合法性，留作反例。
/// identity 矩阵 + 任何子采样不合规；非 4:2:0 时 av1C 的 chroma_sample_position SHALL 为 0（序列头不读它）。
/// 字面量全部手排（位序见 验证记录/17 的 color_config），不用造数器。
async test "av1_2 ②：sRGB 正例 profile 1 / profile 2 12 位；profile 0 + 444 与 profile 2 10 位 + 444 为反例；identity + 420 反例；非 420 pos≠0 反例" {
  // 手排：profile 1 无 mono 位 → byte9 = rest0 high0 desc1 + primaries 高 5 位(00000) = 0x20；三件 01/0d/00 跨字节 = 21 a0；尾 sep0 film0 trailing1 = 0x04
  let srgb_p1 = mkt_bytes("0a0d") + mkt_bytes("22000005157ffc02f82021a004")
  // 手排：profile 2 + high 1 + twelve 0（有 mono 位）：byte9 = rest0 high1 twelve0 mono0 desc1 + primaries 高 3 位(000) = 0x48；
  //        余下 21 位 001 00001101 00000000 → 08 68；尾 sep0 film0 trailing1 = 0x01
  let srgb_p2_10 = mkt_bytes("0a0d") + mkt_bytes("42000005157ffc02f848086801")
  // 手排：profile 2 + high 1 + twelve 1：byte9 = 0110 1 000 = 0x68，其余同上
  let srgb_p2_12 = mkt_bytes("0a0d") + mkt_bytes("42000005157ffc02f868086801")
  // 旧夹具：profile 0（有 mono 位）byte9 = rest0 high0 mono0 desc1 + primaries 高 4 位(0000) = 0x10；三件跨字节 10 d0；尾 02
  let srgb_p0_old = mkt_bytes("0a0d") + mkt_bytes("02000005157ffc02f81010d002")
  // identity + 420：三件 02/02/00 → byte9 0x10、byte10 = 0010 0000 = 0x20、byte11 = 0010 0000 = 0x20；range0 csp00 sep0 → byte12 0x00；film0 trailing1 → 0x40
  let ident_420 = mkt_bytes("0a0e") + mkt_bytes("02000005157ffc02f81020200040")
  // 对照：三件 02/02/09（BT.2020 非恒定）：byte12 = matrix 余 4 位(1001) + range0 csp00 sep0 = 0x90（首版写成 0x50 = 5，logs/13）
  let bt2020_420 = mkt_bytes("0a0e") + mkt_bytes("02000005157ffc02f81020209040")
  // profile 1 无色彩描述：rest0 high0 desc0 range0（profile 1 不读 ss / csp）sep0 film0 trailing1 pad0 → byte9 = 0x02，共 10 字节
  let p1_plain = mkt_bytes("0a0a") + mkt_bytes("22000005157ffc02f802")
  let report = @moodiainfo.probe(
    @moodiainfo.memory_reader(
      mkbt_min_file(
        mkbt_av1_track(1L, mkt_bytes("81200000") + srgb_p1) +
        mkbt_av1_track(2L, mkt_bytes("81406000") + srgb_p2_12) +
        mkbt_av1_track(3L, mkt_bytes("81000000") + srgb_p0_old) +
        mkbt_av1_track(4L, mkt_bytes("81404000") + srgb_p2_10) +
        mkbt_av1_track(5L, mkt_bytes("81000000") + srgb_p0_old) +
        mkbt_av1_track(6L, mkt_bytes("81000c00") + ident_420) +
        mkbt_av1_track(7L, mkt_bytes("81000c00") + bt2020_420) +
        mkbt_av1_track(8L, mkt_bytes("81204200")) +
        mkbt_av1_track(9L, mkt_bytes("81406200")) +
        mkbt_av1_track(10L, mkt_bytes("81204200") + p1_plain) +
        mkbt_av1_track(11L, mkt_bytes("81200000") + p1_plain) +
        mkbt_av1_track(12L, mkt_bytes("81000d00")) +
        mkbt_av1_track(13L, mkt_bytes("81000e00")),
      ),
    ),
  )
  assert_eq(report.tracks.length(), 13)
  // 1–2：sRGB 合法正例 → 4:4:4、1/13/0、full
  let v1 = mkbt_video_of(report, 0)
  let k1 = av1_key(v1.color)
  assert_eq(
    (
      v1.bit_depth,
      v1.chroma_subsampling,
      k1.primaries,
      k1.transfer,
      k1.matrix,
      k1.full_range,
    ),
    (
      Some(8),
      Some(@moodiainfo.ChromaFormat::Yuv444),
      Some(1),
      Some(13),
      Some(0),
      Some(true),
    ),
  )
  let v2 = mkbt_video_of(report, 1)
  let k2 = av1_key(v2.color)
  assert_eq(
    (v2.bit_depth, v2.chroma_subsampling, k2.matrix, k2.full_range),
    (Some(12), Some(@moodiainfo.ChromaFormat::Yuv444), Some(0), Some(true)),
  )
  // 3–5：profile 0 + 444（有序列头 / 固定头单独）、profile 2 10 位 + 444 → 不合规
  for i in [2, 3, 4] {
    let v = mkbt_video_of(report, i)
    assert_eq((v.bit_depth, v.chroma_subsampling, v.color), (None, None, None))
  }
  // 6：identity + 420 → 不合规
  let v6 = mkbt_video_of(report, 5)
  assert_eq((v6.bit_depth, v6.chroma_subsampling, v6.color), (None, None, None))
  // 7：identity 换成 BT.2020 非恒定 → 照报（primaries/transfer 2 = 规范「未指定」，原值照报）
  let v7 = mkbt_video_of(report, 6)
  let k7 = av1_key(v7.color)
  assert_eq(
    (
      v7.bit_depth,
      v7.chroma_subsampling,
      k7.primaries,
      k7.transfer,
      k7.matrix,
      k7.full_range,
    ),
    (
      Some(8),
      Some(@moodiainfo.ChromaFormat::Yuv420),
      Some(2),
      Some(2),
      Some(9),
      Some(false),
    ),
  )
  // 8–10：非 4:2:0 时 av1C pos≠0（固定头单独 / 有序列头）→ 不采信
  for i in [7, 8, 9] {
    let v = mkbt_video_of(report, i)
    assert_eq((v.bit_depth, v.chroma_subsampling), (None, None))
  }
  // 11：profile 1 pos 0 → 4:4:4 8 位
  let v11 = mkbt_video_of(report, 10)
  assert_eq(
    (v11.bit_depth, v11.chroma_subsampling, av1_range(v11.color)),
    (Some(8), Some(@moodiainfo.ChromaFormat::Yuv444), Some(false)),
  )
  // 12–13：4:2:0 时 pos 1 / 2 合法（CSP_VERTICAL / CSP_COLOCATED）
  let v12 = mkbt_video_of(report, 11)
  assert_eq(
    (v12.bit_depth, v12.chroma_subsampling),
    (Some(8), Some(@moodiainfo.ChromaFormat::Yuv420)),
  )
  let v13 = mkbt_video_of(report, 12)
  assert_eq(
    (v13.bit_depth, v13.chroma_subsampling),
    (Some(8), Some(@moodiainfo.ChromaFormat::Yuv420)),
  )
}

///|
/// av1_2 ③：序列头按 obu_size 边界核 trailing bits（规范 open_bitstream_unit：payload 之后 trailing_bits(obu_size*8 − payloadBits)，
/// nbBits > 0、首 bit 1、其后全 0；验证记录/17 行 1282–1289、5014–5016）。以真 av1_8bit 的 11 字节序列头为基准（末字节 0x40 =
/// film 0 / trailing 1 / 补零）：末位翻转、补非零 → 整条不采信，不输出伪序列色彩；补零（obu_size 同步 +1）规范允许 → 照报。
async test "av1_2 ③：trailing bits 按 obu_size 核——缺 1 / 后续非 0 不采信；补零合法；真头照报" {
  let body = mkt_bytes("02000005157ffc02f800") // 真 av1_8bit 序列头前 10 字节
  let report = @moodiainfo.probe(
    @moodiainfo.memory_reader(
      mkbt_min_file(
        mkbt_av1_track(
          1L,
          mkt_bytes("81000c00") + mkt_bytes("0a0b") + body + mkt_bytes("40"),
        ) + // 真头（对照）
        mkbt_av1_track(
          2L,
          mkt_bytes("81000c00") + mkt_bytes("0a0b") + body + mkt_bytes("00"),
        ) + // 缺 trailing 1
        mkbt_av1_track(
          3L,
          mkt_bytes("81000c00") + mkt_bytes("0a0b") + body + mkt_bytes("41"),
        ) + // trailing 1 后再置 1
        mkbt_av1_track(
          4L,
          mkt_bytes("81000c00") + mkt_bytes("0a0b") + body + mkt_bytes("60"),
        ) + // 0x60 = 无 1 却有后续 1
        mkbt_av1_track(
          5L,
          mkt_bytes("81000c00") + mkt_bytes("0a0b") + body + mkt_bytes("c0"),
        ) + // 0xc0 = film 1 + trailing 1（合法）
        mkbt_av1_track(
          6L,
          mkt_bytes("81000c00") + mkt_bytes("0a0c") + body + mkt_bytes("4000"),
        ) + // 补一个零字节
        mkbt_av1_track(
          7L,
          mkt_bytes("81000c00") + mkt_bytes("0a0c") + body + mkt_bytes("4001"),
        ) + // 补非零
        mkbt_av1_track(
          8L,
          mkt_bytes("81000c00") + mkt_bytes("0a0c") + body + mkt_bytes("4080"),
        ) + // 补非零
        mkbt_av1_track(
          9L,
          mkt_bytes("81000c00") +
          mkt_bytes("0a0c") +
          body +
          mkt_bytes("4000") +
          mkt_bytes("2a00"),
        ), // 补零 + 合法 Metadata（size 0）
      ),
    ),
  )
  assert_eq(report.tracks.length(), 9)
  for i in [0, 4, 5, 8] {
    let v = mkbt_video_of(report, i)
    assert_eq(
      (v.bit_depth, v.chroma_subsampling, av1_range(v.color)),
      (Some(8), Some(@moodiainfo.ChromaFormat::Yuv420), Some(false)),
    )
  }
  for i in [1, 2, 3, 6, 7] {
    let v = mkbt_video_of(report, i)
    assert_eq((v.bit_depth, v.chroma_subsampling, v.color), (None, None, None))
  }
}

///|
/// av1_3 ①：单色分支把子采样置 (1,1)，同样受「matrix_coefficients == MC_IDENTITY 时子采样必须为 (0,0)」约束
///（规范 5.5.1 color_config 单色分支 + 语义「MC_IDENTITY」）。手排 reduced 单色头（av1_1 的 `18 15 7f fc 04 40`）打开色彩描述：
/// byte4 06 = edge0 / superres0 / cdef0 / restoration0 / high0 / mono1 / desc1 / primaries 首位 0；三件 01/0d/00 跨字节 02 1a 00；
/// range 0 → byte7 00；film0 / trailing1 → 0x40。matrix 换 1（BT.709）：matrix bit0 落 byte6 末位（0）、其余 7 位 000 0001 → byte7 = 0x02
///（首版把 1 放到 bit 56 → matrix 读成 64，logs/11）。
async test "av1_3 ①：单色 + 显式 identity 不采信；单色 + 非 identity 照报；profile 1 / profile 2 12 位 sRGB 仍合法" {
  let report = @moodiainfo.probe(
    @moodiainfo.memory_reader(
      mkbt_min_file(
        mkbt_av1_track(
          1L,
          mkt_bytes("81001c00") +
          mkt_bytes("0a09") +
          mkt_bytes("18157ffc06021a0040"),
        ) +
        mkbt_av1_track(
          2L,
          mkt_bytes("81001c00") +
          mkt_bytes("0a09") +
          mkt_bytes("18157ffc06021a0240"),
        ) +
        mkbt_av1_track(
          3L,
          mkt_bytes("81001c00") + mkt_bytes("0a06") + mkt_bytes("18157ffc0440"),
        ) +
        mkbt_av1_track(
          4L,
          mkt_bytes("81200000") +
          mkt_bytes("0a0d") +
          mkt_bytes("22000005157ffc02f82021a004"),
        ) +
        mkbt_av1_track(
          5L,
          mkt_bytes("81406000") +
          mkt_bytes("0a0d") +
          mkt_bytes("42000005157ffc02f868086801"),
        ),
      ),
    ),
  )
  assert_eq(report.tracks.length(), 5)
  // 1：单色 + identity → 不合规 → 全空
  let v1 = mkbt_video_of(report, 0)
  assert_eq((v1.bit_depth, v1.chroma_subsampling, v1.color), (None, None, None))
  // 2：单色 + BT.709 ×3（matrix 1）→ 单色 8 位 + 色彩描述照报
  let v2 = mkbt_video_of(report, 1)
  let k2 = av1_key(v2.color)
  assert_eq(
    (
      v2.bit_depth,
      v2.chroma_subsampling,
      k2.primaries,
      k2.transfer,
      k2.matrix,
      k2.full_range,
    ),
    (
      Some(8),
      Some(@moodiainfo.ChromaFormat::Monochrome),
      Some(1),
      Some(13),
      Some(1),
      Some(false),
    ),
  )
  // 3：无描述的 reduced 单色（av1_1 旧夹具改正后）→ 照报
  let v3 = mkbt_video_of(report, 2)
  assert_eq(
    (v3.bit_depth, v3.chroma_subsampling),
    (Some(8), Some(@moodiainfo.ChromaFormat::Monochrome)),
  )
  // 4–5：profile 1 / profile 2 12 位 sRGB 仍合法
  let v4 = mkbt_video_of(report, 3)
  let k4 = av1_key(v4.color)
  assert_eq(
    (v4.bit_depth, v4.chroma_subsampling, k4.matrix, k4.full_range),
    (Some(8), Some(@moodiainfo.ChromaFormat::Yuv444), Some(0), Some(true)),
  )
  let v5 = mkbt_video_of(report, 4)
  let k5 = av1_key(v5.color)
  assert_eq(
    (v5.bit_depth, v5.chroma_subsampling, k5.matrix, k5.full_range),
    (Some(12), Some(@moodiainfo.ChromaFormat::Yuv444), Some(0), Some(true)),
  )
}

///|
/// av1_3 ②：`obu_has_size_field` SHALL 为 1（isobmff 2.3.4，验证记录/21 行 65）——这条只凭头字节就能判，必须在读扩展头之前判；
/// 旧版先读扩展头，`2C`（Metadata 带 extension、无 size）单字节被当截断 → 退回固定头单独合法 / 已证头被「恢复」。
/// `2E`（带 extension、有 size）缺扩展字节或缺长度才是真截断：没有头 → 固定头单独；头已读出 → 仍按头交叉核。
async test "av1_3 ②：has_size=0 先于扩展头判定——2C / 2C 00 整条不采信；2E / 2E 00 真截断（无头保留固定头、有头照头）" {
  let seq = mkt_bytes("0a0b02000005157ffc02f80040")
  let report = @moodiainfo.probe(
    @moodiainfo.memory_reader(
      mkbt_min_file(
        mkbt_av1_track(1L, mkt_bytes("81000c00") + mkt_bytes("2c")) +
        mkbt_av1_track(2L, mkt_bytes("81000c00") + mkt_bytes("2c00")) +
        mkbt_av1_track(3L, mkt_bytes("81000c00") + mkt_bytes("2e")) +
        mkbt_av1_track(4L, mkt_bytes("81000c00") + mkt_bytes("2e00")) +
        mkbt_av1_track(5L, mkt_bytes("81000c00") + seq + mkt_bytes("2c")) +
        mkbt_av1_track(6L, mkt_bytes("81000c00") + seq + mkt_bytes("2c00")) +
        mkbt_av1_track(7L, mkt_bytes("81000c00") + seq + mkt_bytes("2e")) +
        mkbt_av1_track(8L, mkt_bytes("81000c00") + seq + mkt_bytes("2e00")) +
        mkbt_av1_track(9L, mkt_bytes("81000c00") + seq + mkt_bytes("2e0000")) +
        mkbt_av1_track(10L, mkt_bytes("81004c00") + seq + mkt_bytes("2c")),
      ),
    ),
  )
  assert_eq(report.tracks.length(), 10)
  // 1–2：无 size 的 Metadata → 冲突（旧版当截断报 8 位）
  for i in [0, 1] {
    let v = mkbt_video_of(report, i)
    assert_eq((v.bit_depth, v.chroma_subsampling, v.color), (None, None, None))
  }
  // 3–4：2E 缺扩展字节 / 缺长度 → 真截断，没有头 → 固定头单独合法（8 位 420），不取色彩
  for i in [2, 3] {
    let v = mkbt_video_of(report, i)
    assert_eq(
      (v.bit_depth, v.chroma_subsampling, v.color),
      (Some(8), Some(@moodiainfo.ChromaFormat::Yuv420), None),
    )
  }
  // 5–6：已证头 + 2C → 冲突不恢复（旧版 Found → 照头报 8 位 + 色彩）
  for i in [4, 5] {
    let v = mkbt_video_of(report, i)
    assert_eq((v.bit_depth, v.chroma_subsampling, v.color), (None, None, None))
  }
  // 7–9：已证头 + 2E 真截断 / 合法 Metadata（ext 头 00、size 0）→ 仍按头
  for i in [6, 7, 8] {
    let v = mkbt_video_of(report, i)
    assert_eq(
      (v.bit_depth, v.chroma_subsampling, av1_range(v.color)),
      (Some(8), Some(@moodiainfo.ChromaFormat::Yuv420), Some(false)),
    )
  }
  // 10：固定头位深 10 与头 8 冲突 + 2C → 仍空（冲突与冲突，不恢复）
  let v10 = mkbt_video_of(report, 9)
  assert_eq(
    (v10.bit_depth, v10.chroma_subsampling, v10.color),
    (None, None, None),
  )
}

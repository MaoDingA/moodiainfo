///|
// CAF 解析助手的白盒测试（同步）：f64 采样率、desc 体、pakt、info、帧数口径、报告拼装。

///|
fn cwx_be32(v : Int64) -> Bytes {
  Bytes::from_array([
    ((v >> 24) & 0xFFL).to_int().to_byte(),
    ((v >> 16) & 0xFFL).to_int().to_byte(),
    ((v >> 8) & 0xFFL).to_int().to_byte(),
    (v & 0xFFL).to_int().to_byte(),
  ])
}

///|
fn cwx_be64(v : Int64) -> Bytes {
  cwx_be32(v >> 32) + cwx_be32(v & 0xFFFFFFFFL)
}

///|
fn cwx_f64(d : Double) -> Bytes {
  let v = d.reinterpret_as_int64()
  cwx_be32(v >> 32) + cwx_be32(v & 0xFFFFFFFFL)
}

///|
fn cwx_desc(
  rate : Double,
  fmt : Bytes,
  flags : Int64,
  bpp : Int64,
  fpp : Int64,
  ch : Int64,
  bits : Int64,
) -> Bytes {
  cwx_f64(rate) +
  fmt +
  cwx_be32(flags) +
  cwx_be32(bpp) +
  cwx_be32(fpp) +
  cwx_be32(ch) +
  cwx_be32(bits)
}

///|
test "caf_rate：44100.0 / 48000 / 8000 认；44100.5、0、负数、非有限不给" {
  assert_eq(caf_rate(cwx_f64(44100.0), at=0), Some(44100L))
  assert_eq(caf_rate(cwx_f64(48000.0), at=0), Some(48000L))
  assert_eq(caf_rate(cwx_f64(8000.0), at=0), Some(8000L))
  assert_true(caf_rate(cwx_f64(44100.5), at=0) is None)
  assert_true(caf_rate(cwx_f64(0.0), at=0) is None)
  assert_true(caf_rate(cwx_f64(-1.0), at=0) is None)
  assert_true(caf_rate(cwx_f64(2147483648.0), at=0) is None)
  // NaN / +inf 的位模式
  assert_true(caf_rate(b"\x7F\xF8\x00\x00\x00\x00\x00\x00", at=0) is None)
  assert_true(caf_rate(b"\x7F\xF0\x00\x00\x00\x00\x00\x00", at=0) is None)
}

///|
test "caf_parse_desc / caf_parse_pakt：位域；重复相同不矛盾、不同矛盾；pakt 有效帧数（规范布局 / ffmpeg 布局）" {
  let layout = caf_layout_default()
  caf_parse_desc(cwx_desc(44100.0, b"lpcm", 4L, 4L, 1L, 2L, 16L), layout)
  assert_eq(layout.sample_rate, Some(44100L))
  assert_eq(layout.format_id, Some("lpcm"))
  assert_eq(layout.format_flags, Some(4L))
  assert_eq(layout.bytes_per_packet, Some(4L))
  assert_eq(layout.frames_per_packet, Some(1L))
  assert_eq(layout.channels, Some(2L))
  assert_eq(layout.bits, Some(16L))
  caf_parse_desc(cwx_desc(44100.0, b"lpcm", 4L, 4L, 1L, 2L, 16L), layout)
  assert_false(layout.desc_conflict)
  caf_parse_desc(cwx_desc(48000.0, b"lpcm", 4L, 4L, 1L, 2L, 16L), layout)
  assert_true(layout.desc_conflict)
  // 固定头 24 字节：包数 8（有符号）、有效帧数 8、priming 4、remainder 4
  let pakt = cwx_be64(2L) + cwx_be64(2048L) + cwx_be32(0L) + cwx_be32(0L)
  caf_parse_pakt(pakt, layout, body_len=24L)
  assert_eq(layout.packets, Some(2L))
  assert_eq(layout.valid_frames, Some(2048L))
  assert_eq(layout.priming, Some(0L))
  assert_eq(layout.remainder, Some(0L))
  // 定长 desc（每包 4 字节）已读：表不按变长解释、不读——不算短、不算坏，和未知
  assert_false(layout.table_short)
  assert_false(layout.table_cut)
  assert_eq(layout.table_sum, None)
  assert_false(layout.table_bad)
  assert_eq(layout.pakt_count, 1)
  // 真样本形状（ffmpeg 9.0.2 的 caf_alac.caf）：11 包 / 44100 有效 / 0 / 956 + 包表 10 × 0x20 + 0x24 = 356
  let ff_body = cwx_be64(11L) +
    cwx_be64(44100L) +
    cwx_be32(0L) +
    cwx_be32(956L) +
    Bytes::make(10, b'\x20') +
    b"\x24"
  let ff = caf_layout_default()
  caf_parse_pakt(ff_body, ff, body_len=ff_body.length().to_int64())
  assert_eq(ff.packets, Some(11L))
  assert_eq(ff.valid_frames, Some(44100L))
  assert_eq(ff.remainder, Some(956L))
  assert_eq(ff.table_sum, Some(356L))
  // 截断的 pakt（只给 20 字节 = 旧伪头长度）：不改
  caf_parse_pakt(pakt[:20].to_owned(), layout, body_len=20L)
  assert_eq(layout.valid_frames, Some(2048L))
  assert_eq(layout.pakt_count, 1)
  // 负包数 / 负有效帧数 / priming、remainder 最高位（有符号负）：都不采信
  let bad = caf_layout_default()
  caf_parse_pakt(
    cwx_be64(-1L) + cwx_be64(100L) + cwx_be32(0L) + cwx_be32(0L),
    bad,
    body_len=24L,
  )
  assert_eq(bad.packets, None)
  caf_parse_pakt(
    cwx_be64(5L) + cwx_be64(-1L) + cwx_be32(0L) + cwx_be32(0L),
    bad,
    body_len=24L,
  )
  assert_eq(bad.packets, None)
  caf_parse_pakt(
    cwx_be64(5L) + cwx_be64(100L) + cwx_be32(0x80000000L) + cwx_be32(0L),
    bad,
    body_len=24L,
  )
  assert_eq(bad.packets, None)
  caf_parse_pakt(
    cwx_be64(5L) + cwx_be64(100L) + cwx_be32(0L) + cwx_be32(0x80000000L),
    bad,
    body_len=24L,
  )
  assert_eq(bad.packets, None)
  // 64 位包数 2^32 + 3：不截成 32 位，采信（自洽与否由 caf_frames 核）
  let wide = caf_layout_default()
  caf_parse_pakt(
    cwx_be64(0x100000003L) + cwx_be64(100L) + cwx_be32(0L) + cwx_be32(0L),
    wide,
    body_len=0x100000003L + 24L,
  )
  assert_eq(wide.packets, Some(0x100000003L))
  // 表短：体装不下 packets 个最短条目（11 包、0 字节表）——变长格式下算矛盾
  let short_table = caf_layout_default()
  caf_parse_pakt(ff_body[:24].to_owned(), short_table, body_len=24L)
  assert_eq(short_table.packets, Some(11L))
  assert_true(short_table.table_short)
  assert_false(short_table.table_bad)
  // 表坏：变长值在体尾截断（末字节 0x80 后无后续）
  let cut = caf_layout_default()
  let cut_body = cwx_be64(11L) +
    cwx_be64(44100L) +
    cwx_be32(0L) +
    cwx_be32(956L) +
    Bytes::make(10, b'\x20') +
    b"\x80"
  caf_parse_pakt(cut_body, cut, body_len=cut_body.length().to_int64())
  assert_true(cut.table_bad)
  assert_eq(cut.table_sum, None)
  // 读量上限：100 包、表 100 字节、只读到 64 → 和未知、不算坏
  let cap = caf_layout_default()
  let cap_body = cwx_be64(100L) +
    cwx_be64(100L) +
    cwx_be32(0L) +
    cwx_be32(0L) +
    Bytes::make(100, b'\x01')
  caf_parse_pakt(
    cap_body[:64].to_owned(),
    cap,
    body_len=cap_body.length().to_int64(),
  )
  assert_eq(cap.packets, Some(100L))
  assert_false(cap.table_bad)
  assert_true(cap.table_cut)
  assert_eq(cap.table_partial, 40L)
  assert_eq(cap.table_sum, None)
  // 读量上限切在多字节变长值中间（39 个 0x01 + 0x81 0x00，第 64 字节是 0x81）：这只表示 40 包，预算截断不是表坏；
  // 已知下界 = 39 + 128 = 167（table_partial 存下界）
  let cross = caf_layout_default()
  let cross_body = cwx_be64(40L) +
    cwx_be64(40L) +
    cwx_be32(0L) +
    cwx_be32(0L) +
    Bytes::make(39, b'\x01') +
    b"\x81\x00"
  caf_parse_pakt(
    cross_body[:64].to_owned(),
    cross,
    body_len=cross_body.length().to_int64(),
  )
  assert_true(cross.table_cut)
  assert_false(cross.table_bad)
  assert_false(cross.table_short)
  assert_eq(cross.table_partial, 167L)
  assert_eq(cross.table_bytes.length(), 40)
  // 同一张表却说 41 包（41 字节表）：没读完的值至少还要 1 字节、第 41 包至少 1 字节 → 42 > 41 → 表短
  let cross41 = caf_layout_default()
  let cross41_body = cwx_be64(41L) +
    cwx_be64(41L) +
    cwx_be32(0L) +
    cwx_be32(0L) +
    Bytes::make(39, b'\x01') +
    b"\x81\x00"
  caf_parse_pakt(
    cross41_body[:64].to_owned(),
    cross41,
    body_len=cross41_body.length().to_int64(),
  )
  assert_true(cross41.table_cut)
  assert_true(cross41.table_short)
  assert_eq(cross41.table_partial, 167L)
  // Reader 实回短于请求（请求 35、实回 30）：不是预算截断，整个 pakt 不采信
  let shortread = caf_layout_default()
  caf_parse_pakt(
    cross_body[:54].to_owned(),
    shortread,
    body_len=cross_body.length().to_int64(),
    requested=59,
  )
  assert_true(shortread.pakt_short)
  assert_eq(shortread.packets, None)
  // 请求本身到上限（请求 64、实回 64）：按预算截断处理
  let capreq = caf_layout_default()
  caf_parse_pakt(
    cross_body[:64].to_owned(),
    capreq,
    body_len=cross_body.length().to_int64(),
    requested=64,
  )
  assert_false(capreq.pakt_short)
  assert_true(capreq.table_cut)
  // 文件体尾真截断（声明 40 包、表 39 × 0x01 + 0x80）：表坏
  let cuttail = caf_layout_default()
  let cuttail_body = cwx_be64(40L) +
    cwx_be64(40L) +
    cwx_be32(0L) +
    cwx_be32(0L) +
    Bytes::make(39, b'\x01') +
    b"\x80"
  caf_parse_pakt(
    cuttail_body,
    cuttail,
    body_len=cuttail_body.length().to_int64(),
  )
  assert_true(cuttail.table_bad)
  assert_false(cuttail.table_cut)
  assert_true(cuttail.table_short)
  // 重复 pakt 同头不同表 → 矛盾；同头同表 → 不矛盾（第二张：10 × 32 + 300 = 620）
  let dup = caf_layout_default()
  let h11 = cwx_be64(11L) + cwx_be64(44100L) + cwx_be32(0L) + cwx_be32(956L)
  caf_parse_pakt(h11 + Bytes::make(10, b'\x20') + b"\x24", dup, body_len=35L)
  assert_false(dup.data_conflict)
  caf_parse_pakt(
    h11 + Bytes::make(10, b'\x20') + b"\x82\x2c",
    dup,
    body_len=37L,
  )
  assert_true(dup.data_conflict)
  // 同头、同和、不同表：[1, 3] 与 [2, 2] → 前缀字节不同 → 矛盾；完全相同 → 不矛盾
  let same_sum = caf_layout_default()
  let h2 = cwx_be64(2L) + cwx_be64(2L) + cwx_be32(0L) + cwx_be32(0L)
  caf_parse_pakt(h2 + b"\x01\x03", same_sum, body_len=26L)
  assert_false(same_sum.data_conflict)
  caf_parse_pakt(h2 + b"\x02\x02", same_sum, body_len=26L)
  assert_true(same_sum.data_conflict)
  let identical = caf_layout_default()
  caf_parse_pakt(h2 + b"\x01\x03", identical, body_len=26L)
  caf_parse_pakt(h2 + b"\x01\x03", identical, body_len=26L)
  assert_false(identical.data_conflict)
  assert_false(identical.pakt_unproven)
  // 超限两张表：可读前缀不同 → 矛盾；前缀相同但都没读全 → 证明不了一致
  let h100 = cwx_be64(100L) + cwx_be64(100L) + cwx_be32(0L) + cwx_be32(0L)
  let bigdiff = caf_layout_default()
  caf_parse_pakt(
    (h100 + Bytes::make(100, b'\x01'))[:64].to_owned(),
    bigdiff,
    body_len=124L,
    requested=64,
  )
  caf_parse_pakt(
    (h100 + b"\x02" + Bytes::make(99, b'\x01'))[:64].to_owned(),
    bigdiff,
    body_len=124L,
    requested=64,
  )
  assert_true(bigdiff.data_conflict)
  assert_false(bigdiff.pakt_unproven)
  let bigsame = caf_layout_default()
  caf_parse_pakt(
    (h100 + Bytes::make(100, b'\x01'))[:64].to_owned(),
    bigsame,
    body_len=124L,
    requested=64,
  )
  caf_parse_pakt(
    (h100 + Bytes::make(100, b'\x01'))[:64].to_owned(),
    bigsame,
    body_len=124L,
    requested=64,
  )
  assert_false(bigsame.data_conflict)
  assert_true(bigsame.pakt_unproven)
  assert_eq(caf_frames(bigsame), (None, true))
  // 多字节变长值：0x81 0x00 = 128、0x7f = 127
  let v2 = caf_layout_default()
  let v2_body = cwx_be64(2L) +
    cwx_be64(100L) +
    cwx_be32(0L) +
    cwx_be32(0L) +
    b"\x81\x00" +
    b"\x7f"
  caf_parse_pakt(v2_body, v2, body_len=v2_body.length().to_int64())
  assert_eq(v2.table_sum, Some(128L + 127L))
  // 重复 pakt 内容不同：矛盾
  caf_parse_pakt(
    cwx_be64(3L) + cwx_be64(2048L) + cwx_be32(0L) + cwx_be32(0L),
    layout,
    body_len=24L,
  )
  assert_true(layout.data_conflict)
}

///|
test "caf_parse_info：4 字节条目计数后交替 NUL 结尾键值；落单不收；上限 256；不足 4 字节不收" {
  let layout = caf_layout_default()
  caf_parse_info(cwx_be32(2L) + b"k1\x00v1\x00k2\x00v2\x00lonely", layout)
  assert_eq(layout.tags.length(), 2)
  assert_eq(layout.tags[0].key, "k1")
  assert_eq(layout.tags[1].value, "v2")
  let big = caf_layout_default()
  let mut body = cwx_be32(300L)
  let mut i = 0
  while i < 300 {
    body = body + b"k\x00v\x00"
    i = i + 1
  }
  caf_parse_info(body, big)
  assert_eq(big.tags.length(), 256)
  let none = caf_layout_default()
  caf_parse_info(b"k\x00", none)
  assert_eq(none.tags.length(), 0)
}

///|
test "caf_codec：lpcm 只按 CAF 专用声明（位 0 浮点 / 位 1 小端），位 2 等其它位不解释；8 位留空；aac / alac / ulaw / alaw / 未知" {
  let l = caf_layout_default()
  caf_parse_desc(cwx_desc(44100.0, b"lpcm", 2L, 4L, 1L, 2L, 16L), l)
  assert_eq(caf_codec(l), (Some("pcm_s16le"), Some("lpcm")))
  // 位 1 未置 → 大端（位 2 等其它位不解释，16 位的名字不变）
  l.format_flags = Some(0L)
  assert_eq(caf_codec(l), (Some("pcm_s16be"), Some("lpcm")))
  l.format_flags = Some(4L)
  assert_eq(caf_codec(l), (Some("pcm_s16be"), Some("lpcm")))
  l.format_flags = Some(0x100L)
  assert_eq(caf_codec(l), (Some("pcm_s16be"), Some("lpcm")))
  // 位 0 浮点 + 位 1 小端 + 64 位 → pcm_f64le；不带位 1 → pcm_f64be；浮点 + 位 2 仍是浮点
  l.format_flags = Some(3L)
  l.bits = Some(64L)
  assert_eq(caf_codec(l), (Some("pcm_f64le"), Some("lpcm")))
  l.format_flags = Some(1L)
  assert_eq(caf_codec(l), (Some("pcm_f64be"), Some("lpcm")))
  l.format_flags = Some(5L)
  assert_eq(caf_codec(l), (Some("pcm_f64be"), Some("lpcm")))
  // 8 位：无 CAF 专用符号依据 → 留空（位 2 也不套用）
  l.format_flags = Some(0L)
  l.bits = Some(8L)
  assert_eq(caf_codec(l), (None, Some("lpcm")))
  l.format_flags = Some(4L)
  assert_eq(caf_codec(l), (None, Some("lpcm")))
  // 压缩格式
  let a = caf_layout_default()
  caf_parse_desc(cwx_desc(44100.0, b"aac ", 0L, 0L, 1024L, 2L, 0L), a)
  assert_eq(caf_codec(a), (Some("aac"), Some("aac ")))
  caf_parse_desc(
    cwx_desc(44100.0, b"alac", 0L, 0L, 4096L, 2L, 0L),
    caf_layout_default(),
  )
  let al = caf_layout_default()
  caf_parse_desc(cwx_desc(44100.0, b"alac", 0L, 0L, 4096L, 2L, 0L), al)
  assert_eq(caf_codec(al), (Some("alac"), Some("alac")))
  let un = caf_layout_default()
  caf_parse_desc(cwx_desc(44100.0, b"xyz ", 0L, 0L, 1024L, 2L, 0L), un)
  assert_eq(caf_codec(un), (None, Some("xyz ")))
}

///|
test "caf_frames：PCM 按 data ÷ 每包字节；压缩按 pakt；矛盾返回（None, true）、缺证返回（None, false）" {
  let layout = caf_layout_default()
  caf_parse_desc(cwx_desc(44100.0, b"lpcm", 4L, 4L, 1L, 2L, 16L), layout)
  layout.data_bytes = Some(400L)
  assert_eq(caf_frames(layout), (Some(100L), false))
  // 截断：PCM 不算、不算矛盾
  layout.truncated = true
  assert_eq(caf_frames(layout), (None, false))
  layout.truncated = false
  // pakt 一致（包数 = 总帧 100、有效 100）/ 填充（有效 90 + priming 5 + remainder 5）/ 矛盾（有效 200）
  layout.packets = Some(100L)
  layout.valid_frames = Some(100L)
  assert_eq(caf_frames(layout), (Some(100L), false))
  layout.valid_frames = Some(90L)
  layout.priming = Some(5L)
  layout.remainder = Some(5L)
  assert_eq(caf_frames(layout), (Some(90L), false))
  layout.valid_frames = Some(200L)
  layout.priming = Some(0L)
  layout.remainder = Some(0L)
  assert_eq(caf_frames(layout), (None, true))
  layout.valid_frames = Some(100L)
  layout.packets = Some(101L)
  assert_eq(caf_frames(layout), (None, true))
  layout.packets = Some(100L)
  // PCM 步长矛盾（每包 3 字节 ≠ 2 声道 × 16 位 ÷ 8）：pakt 不能绕过
  layout.bytes_per_packet = Some(3L)
  layout.data_bytes = Some(300L)
  layout.packets = Some(100L)
  assert_eq(caf_frames(layout), (None, true))
  layout.bytes_per_packet = Some(4L)
  // 余数：401 字节
  layout.data_bytes = Some(401L)
  assert_eq(caf_frames(layout), (None, true))
  layout.data_bytes = Some(400L)
  // 截断 + pakt：矛盾
  layout.truncated = true
  assert_eq(caf_frames(layout), (None, true))
  layout.truncated = false
  // 乘法溢出：包数 Int64 最大 × 每包帧数 2 → 矛盾
  layout.packets = Some(0x7FFFFFFFFFFFFFFFL)
  layout.valid_frames = Some(1L)
  assert_eq(caf_frames(layout), (None, true))
  // 压缩：只看 pakt（包数 × 每包帧数 = 有效 + 填充）
  let aac = caf_layout_default()
  caf_parse_desc(cwx_desc(44100.0, b"aac ", 0L, 0L, 1024L, 2L, 0L), aac)
  aac.data_bytes = Some(500L)
  assert_eq(caf_frames(aac), (None, false))
  aac.packets = Some(2L)
  aac.valid_frames = Some(2048L)
  assert_eq(caf_frames(aac), (Some(2048L), false))
  // 变包长：包表和 ≠ data 字节 → 矛盾
  aac.table_sum = Some(501L)
  assert_eq(caf_frames(aac), (None, true))
  aac.table_sum = Some(500L)
  assert_eq(caf_frames(aac), (Some(2048L), false))
  // 表坏：矛盾（变长格式才算）
  aac.table_bad = true
  assert_eq(caf_frames(aac), (None, true))
  aac.table_bad = false
  // 定长格式：表坏 / 表短都不解释，不矛盾
  let cbr = caf_layout_default()
  caf_parse_desc(cwx_desc(44100.0, b"alac", 0L, 4L, 1L, 2L, 0L), cbr)
  cbr.data_bytes = Some(48L)
  cbr.packets = Some(12L)
  cbr.valid_frames = Some(12L)
  cbr.table_bad = true
  cbr.table_short = true
  assert_eq(caf_frames(cbr), (Some(12L), false))
  // 定长压缩包：包数 × 每包字节 ≠ data → 矛盾（13 包 × 4 = 52 ≠ 48；乘法溢出也是矛盾）
  cbr.table_bad = false
  cbr.table_short = false
  cbr.packets = Some(13L)
  cbr.valid_frames = Some(13L)
  assert_eq(caf_frames(cbr), (None, true))
  cbr.packets = Some(0x7FFFFFFFFFFFFFFFL)
  cbr.valid_frames = Some(0x7FFFFFFFFFFFFFFFL)
  assert_eq(caf_frames(cbr), (None, true))
  cbr.packets = Some(12L)
  cbr.valid_frames = Some(12L)
  assert_eq(caf_frames(cbr), (Some(12L), false))
  // 加法溢出：有效帧 Int64 最大 − 5 + priming 2^31 − 1 + remainder 2^31 − 1 → 矛盾
  let add = caf_layout_default()
  caf_parse_desc(cwx_desc(44100.0, b"alac", 0L, 4L, 1L, 2L, 0L), add)
  add.data_bytes = Some(356L)
  add.packets = Some(0x7FFFFFFFFFFFFFFAL)
  add.valid_frames = Some(0x7FFFFFFFFFFFFFFAL - 5L)
  add.priming = Some(0x7FFFFFFFL)
  add.remainder = Some(0x7FFFFFFFL)
  assert_eq(caf_frames(add), (None, true))
  // data 短读（声明够但没读到 4 字节）+ 自洽 pakt → 矛盾；没有 pakt → 缺证
  let short = caf_layout_default()
  caf_parse_desc(cwx_desc(44100.0, b"alac", 0L, 4L, 1L, 2L, 0L), short)
  short.data_short = true
  short.data_count = 1
  short.packets = Some(12L)
  short.valid_frames = Some(12L)
  assert_eq(caf_frames(short), (None, true))
  short.packets = None
  short.valid_frames = None
  assert_eq(caf_frames(short), (None, false))
  // PCM fpp = 2：data 核不了，自洽 pakt 也矛盾；PCM 步长 bpp 0 + pakt → 矛盾
  let pcm2 = caf_layout_default()
  caf_parse_desc(cwx_desc(44100.0, b"lpcm", 2L, 8L, 2L, 2L, 16L), pcm2)
  pcm2.data_bytes = Some(400L)
  pcm2.packets = Some(50L)
  pcm2.valid_frames = Some(100L)
  assert_eq(caf_frames(pcm2), (None, true))
  pcm2.packets = None
  pcm2.valid_frames = None
  assert_eq(caf_frames(pcm2), (None, false))
  let pcm0 = caf_layout_default()
  caf_parse_desc(cwx_desc(44100.0, b"lpcm", 2L, 0L, 1L, 2L, 16L), pcm0)
  pcm0.data_bytes = Some(400L)
  pcm0.packets = Some(100L)
  pcm0.valid_frames = Some(100L)
  assert_eq(caf_frames(pcm0), (None, true))
  // 变包长：预算截断后前缀和已超过 data → 矛盾；前缀和 ≤ data → 按有效帧给
  let cut = caf_layout_default()
  caf_parse_desc(cwx_desc(44100.0, b"alac", 0L, 0L, 1L, 2L, 0L), cut)
  cut.data_bytes = Some(50L)
  cut.packets = Some(100L)
  cut.valid_frames = Some(100L)
  cut.table_cut = true
  cut.table_partial = 400L
  assert_eq(caf_frames(cut), (None, true))
  cut.table_partial = 50L
  assert_eq(caf_frames(cut), (Some(100L), false))
}

///|
test "caf_report：轨与时长 / 码率口径（PCM / 压缩 / 截断 / 矛盾）" {
  let layout = caf_layout_default()
  caf_parse_desc(cwx_desc(44100.0, b"lpcm", 2L, 4L, 1L, 2L, 16L), layout)
  layout.data_bytes = Some(400L)
  let r = caf_report(container=Caff, file_size=500L, layout)
  assert_eq(r.duration, Some({ units: 100, timescale: 44100, }))
  match r.tracks[0] {
    Track::Audio(a) => {
      assert_eq(a.codec, Some("pcm_s16le"))
      assert_eq(a.codec_id, Some("lpcm"))
      assert_eq(a.bitrate, Some(1411200))
      assert_eq(a.bit_depth, Some(16))
    }
    _ => fail("应 audio")
  }
  // 截断：时长 / 码率留空（PCM 帧数来自 data）
  layout.truncated = true
  let r2 = caf_report(container=Caff, file_size=500L, layout)
  match r2.tracks[0] {
    Track::Audio(a) => {
      assert_eq(a.duration, None)
      assert_eq(a.bitrate, None)
    }
    _ => fail("应 audio")
  }
  // 压缩：pakt 给帧数、码率按 data 字节
  let aac = caf_layout_default()
  caf_parse_desc(cwx_desc(44100.0, b"aac ", 0L, 0L, 1024L, 2L, 0L), aac)
  aac.data_bytes = Some(500L)
  aac.packets = Some(2L)
  aac.valid_frames = Some(2048L)
  let r3 = caf_report(container=Caff, file_size=500L, aac)
  match r3.tracks[0] {
    Track::Audio(a) => {
      assert_eq(a.codec, Some("aac"))
      assert_eq(a.codec_id, Some("aac "))
      assert_eq(a.duration, Some({ units: 2048, timescale: 44100, }))
      assert_eq(a.bitrate, Some(86132))
      assert_eq(a.bit_depth, None)
    }
    _ => fail("应 audio")
  }
}

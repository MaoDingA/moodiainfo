///|
// mp4_moof_base_test.mbt — 黑盒（公开 probe）：moof 盒起点与 default-base-is-moof 的载荷基准。
// tfhd 置 default-base-is-moof（bit17）时，trun data_offset 相对 moof 盒起点；盒起点 = 盒体起点 − 盒头长
// （32 位头 8 字节；size=1 的 64 位扩展头 16 字节）。分片轨码率要靠首样本绝对偏移把载荷核进 mdat 体内：
// 起点差 8 字节时，载荷恰好顶到 mdat 末尾的文件会被判出界 → 码率丢失。复用 trex_bitrate_test 的手排件与 probe_bytes。

///|
/// 64 位大端：高 4 字节 + 低 4 字节
fn mb_be64(v : Int64) -> Bytes {
  let hi = v / 4294967296L
  let lo = v % 4294967296L
  be32(hi.to_int()) + be32(lo.to_int())
}

///|
/// tfhd 带 base_data_offset（bit0，8 字节绝对基准）
fn mb_tfhd_base(track_id : Int32, base : Int64) -> Bytes {
  box("tfhd", be32(1) + be32(track_id) + mb_be64(base))
}

///|
/// 字节自核用：`typ`（4 字节盒类型）在 `data` 里首次出现的下标，找不到 −1
fn mb_find(data : Bytes, typ : Bytes) -> Int32 {
  let n = data.length()
  let mut i = 0
  let mut found = -1
  while i + 4 <= n && found < 0 {
    if data[i:i + 4] == typ {
      found = i
    }
    i = i + 1
  }
  found
}

///|
/// 字节自核用：从 `at` 起读 8 字节大端无符号
fn mb_u64_at(data : Bytes, at : Int32) -> Int64 {
  let mut v = 0L
  for k in 0..<8 {
    v = v * 256L + data[at + k].to_int64()
  }
  v
}

///|
/// trun 带 data_offset（bit0）+ 逐样本尺寸（bit9）：n 条
fn mb_trun_off(off : Int32, sizes : Array[Int32]) -> Bytes {
  let mut rows = b""
  for s in sizes {
    rows = rows + be32(s)
  }
  box("trun", be32(0x201) + be32(sizes.length()) + be32(off) + rows)
}

///|
/// moof 的 64 位扩展头：size 字段 = 1，后 8 字节 largesize（高 4 字节 + 低 4 字节大端）。
/// 默认写真实总长；declared ≥ 0 时按声明写，hi ≥ 0 时高 4 字节按 hi 写（截断 / 溢出用例）
fn mb_moof64(
  seq : Int32,
  trafs : Bytes,
  declared~ : Int64 = -1L,
  hi~ : Int64 = -1L,
) -> Bytes {
  let body = box("mfhd", zeros(4) + be32(seq)) + trafs
  let total = if declared >= 0L {
    declared
  } else {
    16L + body.length().to_int64()
  }
  let hi_v = if hi >= 0L { hi } else { total / 4294967296L }
  let lo_v = total % 4294967296L
  be32(1) + b"moof" + be32(hi_v.to_int()) + be32(lo_v.to_int()) + body
}

///|
/// moov：mvhd ts 1000 dur 0；轨 1 vide ts 1000；trex 默认时长 1000（= 每样本 1 秒）
fn mb_moov() -> Bytes {
  box(
    "moov",
    mvhd(1000, 0) + trak(1, "vide", 1000, 0, b"") + box("mvex", trex(1, 1000)),
  )
}

///|
/// 单轨分片文件：ftyp + moov + moof（头 8 / 16 字节由 moof64 选）+ mdat（体 = payload + extra 字节）
/// 两条样本各 500 字节，data_offset 相对 moof 起点 = moof 总长 + 8（mdat 头）+ shift
fn mb_file(
  moof64~ : Bool,
  shift~ : Int32 = 0,
  payload~ : Int32 = 1000,
  extra~ : Int32 = 0,
) -> Bytes {
  let trafs = box("traf", tfhd(1, 0x020000, 0) + mb_trun_off(0, [500, 500]))
  let draft = if moof64 { mb_moof64(1, trafs) } else { moof(1, trafs) }
  let off = draft.length() + 8 + shift
  let trafs2 = box("traf", tfhd(1, 0x020000, 0) + mb_trun_off(off, [500, 500]))
  let m = if moof64 { mb_moof64(1, trafs2) } else { moof(1, trafs2) }
  ftyp() + mb_moov() + m + box("mdat", zeros(payload + extra))
}

///|
/// 单轨分片文件（tfhd 显式 base_data_offset）：基准 = mdat 体绝对起点 + base_shift，data_offset = off
fn mb_file_base(moof64 : Bool, base_shift : Int32, off : Int32) -> Bytes {
  let trafs0 = box("traf", mb_tfhd_base(1, 0) + mb_trun_off(0, [500, 500]))
  let m0 = if moof64 { mb_moof64(1, trafs0) } else { moof(1, trafs0) }
  let head = ftyp() + mb_moov()
  let mdat_body_at = head.length() + m0.length() + 8
  let base = mdat_body_at.to_int64() + base_shift.to_int64()
  let trafs = box("traf", mb_tfhd_base(1, base) + mb_trun_off(off, [500, 500]))
  let m = if moof64 { mb_moof64(1, trafs) } else { moof(1, trafs) }
  head + m + box("mdat", zeros(1000))
}

///|
/// 单轨分片文件（tfhd 显式 base_data_offset = 8，data_offset = −16 → 起点在文件前）。
/// tfhd / trun 的字段宽度固定，moof 总长不随值变，不需要先量一遍。
fn mb_file_neg(moof64 : Bool) -> Bytes {
  let trafs = box("traf", mb_tfhd_base(1, 8L) + mb_trun_off(-16, [500, 500]))
  let m = if moof64 { mb_moof64(1, trafs) } else { moof(1, trafs) }
  ftyp() + mb_moov() + m + box("mdat", zeros(1000))
}

///|
/// 字节自核：文件里 tfhd 的 base_data_offset（盒类型后 4+4 字节处起 8 字节）与 trun 的 data_offset（盒类型后 4+4 字节处起 4 字节，有符号）
fn mb_check_offsets(
  f : Bytes,
  want_base : Int64,
  want_off : Int32,
) -> Unit raise {
  let t = mb_find(f, b"tfhd")
  assert_true(t >= 0, msg="找不到 tfhd")
  assert_eq(
    mb_u64_at(f, t + 12),
    want_base,
    msg="tfhd base_data_offset 实写字节",
  )
  let r = mb_find(f, b"trun")
  assert_true(r >= 0, msg="找不到 trun")
  assert_eq(
    f[r + 12:r + 16].to_owned(),
    be32(want_off),
    msg="trun data_offset 实写字节",
  )
}

///|
fn mb_video_bitrate(r : @moodiainfo.Report) -> Int64? {
  match r.tracks[0] {
    @moodiainfo.Track::Video(v) => v.bitrate
    _ => None
  }
}

///|
fn mb_video_duration(r : @moodiainfo.Report) -> @moodiainfo.Duration? {
  match r.tracks[0] {
    @moodiainfo.Track::Video(v) => v.duration
    _ => None
  }
}

///|
struct MbReader {
  data : Bytes
  log : Array[(Int64, Int32, Int32)]
}

///|
impl @moodiainfo.Reader for MbReader with fn length(self : MbReader) -> Int64 raise @moodiainfo.ReaderError {
  self.data.length().to_int64()
}

///|
impl @moodiainfo.Reader for MbReader with fn read(
  self : MbReader,
  at~ : Int64,
  len~ : Int32,
) -> Bytes raise @moodiainfo.ReaderError {
  let n = self.data.length().to_int64()
  let give = if at >= n {
    0
  } else if at + len.to_int64() > n {
    (n - at).to_int()
  } else {
    len
  }
  self.log.push((at, len, give))
  if give == 0 {
    return b""
  }
  Bytes::makei(give, fn(i) { self.data[(at + i.to_int64()).to_int()] })
}

///|
async test "mb1）8 字节头 · default-base-is-moof · 载荷恰到 mdat 末尾 → 码率 4000 bit/s（2 样本 ×500 B / 2 s）、时长 2 s、轨 1" {
  let r = probe_bytes(mb_file(moof64=false))
  assert_eq(r.tracks.length(), 1)
  assert_eq(mb_video_duration(r), dur(2000, 1000))
  assert_eq(mb_video_bitrate(r), Some(4000L))
  assert_eq(r.duration, None)
}

///|
async test "mb2）16 字节扩展头（size=1 + largesize）· 同布局、载荷恰到 mdat 末尾 → 码率必须与 8 字节头相同 4000，时长 / 轨数不变" {
  let r32 = probe_bytes(mb_file(moof64=false))
  let r64 = probe_bytes(mb_file(moof64=true))
  assert_eq(r64.tracks.length(), 1)
  assert_eq(mb_video_duration(r64), dur(2000, 1000))
  assert_eq(mb_video_duration(r64), mb_video_duration(r32))
  assert_eq(
    mb_video_bitrate(r64),
    Some(4000L),
    msg="16 字节头的 default-base-is-moof 起点应与 8 字节头同",
  )
  assert_eq(mb_video_bitrate(r64), mb_video_bitrate(r32))
}

///|
async test "mb3）16 字节头但 mdat 多 8 字节：起点偏 8 仍在 mdat 体内 → 码率照算 4000（两种头同）" {
  let r = probe_bytes(mb_file(moof64=true, extra=8))
  assert_eq(mb_video_bitrate(r), Some(4000L))
  let r32 = probe_bytes(mb_file(moof64=false, extra=8))
  assert_eq(mb_video_bitrate(r32), Some(4000L))
}

///|
async test "mb4）边界：起点早 1 / 末尾越 1 → 两种头都 None；越 1 但 mdat 多 1 字节 → 又落回体内 4000（两种头）" {
  assert_eq(
    mb_video_bitrate(probe_bytes(mb_file(moof64=false, shift=-1))),
    None,
  )
  assert_eq(mb_video_bitrate(probe_bytes(mb_file(moof64=true, shift=-1))), None)
  assert_eq(mb_video_bitrate(probe_bytes(mb_file(moof64=false, shift=1))), None)
  assert_eq(mb_video_bitrate(probe_bytes(mb_file(moof64=true, shift=1))), None)
  // 对照：末尾越 1 但 mdat 多 1 字节 → 又完整落回体内
  assert_eq(
    mb_video_bitrate(probe_bytes(mb_file(moof64=true, shift=1, extra=1))),
    Some(4000L),
  )
  assert_eq(
    mb_video_bitrate(probe_bytes(mb_file(moof64=false, shift=1, extra=1))),
    Some(4000L),
  )
}

///|
async test "mb4b）漏拦区分：起点压进 mdat 头 1 字节、尾不超、mdat 多 8——8 字节头判出界 None；16 字节头若仍按「盒体 − 8」算起点，这段载荷会整个落回体内被误报 4000 → 必须 None" {
  assert_eq(
    mb_video_bitrate(probe_bytes(mb_file(moof64=false, shift=-1, extra=8))),
    None,
  )
  assert_eq(
    mb_video_bitrate(probe_bytes(mb_file(moof64=true, shift=-1, extra=8))),
    None,
    msg="16 字节头：起点压进 mdat 头 1 字节、尾不超，不得因偏 8 漏拦成 4000",
  )
}

///|
async test "mb5）tfhd 显式 base_data_offset（基准相对 mdat 体起点 0 / 前移 1 / 后移 1，data_offset 0 / +1 / −1）→ 起点都恰到体起点、尾恰到末尾 → 4000；data_offset −1 压入 mdat 头但尾不超 → None；+1 尾超界 → None；基准 = 体起点、offset −16（mdat 前 16 字节）→ None；基准 8、offset −16 起点在文件前 → 轨与时长照出、码率 None；基准 / 偏移字段按大端字节自核；两种头同" {
  for m64 in [false, true] {
    // 基准 = 体起点，offset 0
    assert_eq(
      mb_video_bitrate(probe_bytes(mb_file_base(m64, 0, 0))),
      Some(4000L),
      msg="基准=体起点 off=0 m64=\{m64}",
    )
    // 基准前移 1、data_offset +1 → 起点 = 体起点
    assert_eq(
      mb_video_bitrate(probe_bytes(mb_file_base(m64, -1, 1))),
      Some(4000L),
      msg="基准前移 1 off=+1 m64=\{m64}",
    )
    // 基准后移 1、data_offset −1 → 起点 = 体起点
    assert_eq(
      mb_video_bitrate(probe_bytes(mb_file_base(m64, 1, -1))),
      Some(4000L),
      msg="基准后移 1 off=−1 m64=\{m64}",
    )
    // 基准 = 体起点，offset −1：起点压入 mdat 头 1 字节、尾不超 → 载荷不在体内 → None
    assert_eq(
      mb_video_bitrate(probe_bytes(mb_file_base(m64, 0, -1))),
      None,
      msg="压入头 off=−1 m64=\{m64}",
    )
    // 基准 = 体起点，offset +1：尾超界 1 → None
    assert_eq(
      mb_video_bitrate(probe_bytes(mb_file_base(m64, 0, 1))),
      None,
      msg="尾超界 off=+1 m64=\{m64}",
    )
    // 基准 = 体起点，offset −16：起点在 mdat 前 16 字节（moof 尾 / mdat 头一带）→ 不在 mdat 体内 → None
    let f16 = mb_file_base(m64, 0, -16)
    mb_check_offsets(f16, (f16.length() - 1000).to_int64(), -16)
    assert_eq(
      mb_video_bitrate(probe_bytes(f16)),
      None,
      msg="mdat 前 16 字节 off=−16 m64=\{m64}",
    )
    // 基准 8、offset −16：起点 = −8 < 0（负到文件前）→ 轨与时长照出、只有码率 None
    let fneg = mb_file_neg(m64)
    mb_check_offsets(fneg, 8L, -16)
    let rneg = probe_bytes(fneg)
    assert_eq(rneg.tracks.length(), 1, msg="负起点 轨数 m64=\{m64}")
    assert_eq(
      mb_video_duration(rneg),
      dur(2000, 1000),
      msg="负起点 轨时长 m64=\{m64}",
    )
    assert_eq(mb_video_bitrate(rneg), None, msg="起点 <0 m64=\{m64}")
  }
}

///|
async test "mb6）截断与溢出（含扩展头字节自核）：largesize 高 4 字节按 2^31 写出实为 80 00 00 00；声明 4096 大于文件 → 码率 None、轨仍在；高 32 位 ≥ 2^31 → 坏盒不解析 → 轨时长 / 码率 / 容器时长 None；都不崩" {
  // 字节自核：be32 的有符号输入 2147483648L.to_int() = −2147483648 → 80 00 00 00；低 4 字节 4096 → 00 00 10 00
  let trafs = box("traf", tfhd(1, 0x020000, 0) + mb_trun_off(0, [500, 500]))
  let hdr_hi = mb_moof64(1, trafs, declared=4096L, hi=2147483648L)
  assert_eq(hdr_hi[0:4].to_owned(), b"\x00\x00\x00\x01")
  assert_eq(hdr_hi[4:8].to_owned(), b"moof")
  assert_eq(hdr_hi[8:12].to_owned(), b"\x80\x00\x00\x00")
  assert_eq(hdr_hi[12:16].to_owned(), b"\x00\x00\x10\x00")
  // 真实总长版：高 4 字节 0，低 4 字节 = 16 + 体长
  let trafs2 = box("traf", tfhd(1, 0x020000, 0) + mb_trun_off(0, [500, 500]))
  let hdr_ok = mb_moof64(1, trafs2)
  assert_eq(hdr_ok[8:12].to_owned(), b"\x00\x00\x00\x00")
  assert_eq(hdr_ok[12:16].to_owned(), be32(hdr_ok.length()))
  // 声明 4096：超出文件；body 按实际裁切读，trun 完整但 mdat 不在 → 载荷不在任何 mdat → None
  let draft = mb_moof64(1, trafs)
  let off = draft.length() + 8
  let trafs3 = box("traf", tfhd(1, 0x020000, 0) + mb_trun_off(off, [500, 500]))
  let big = ftyp() +
    mb_moov() +
    mb_moof64(1, trafs3, declared=4096L) +
    box("mdat", zeros(1000))
  let r_big = probe_bytes(big)
  assert_eq(mb_video_bitrate(r_big), None)
  assert_eq(r_big.tracks.length(), 1)
  // 高位 ≥ 2^31：iso_box_span 判坏盒 → 顶层遍历在此停 → 只有 moov
  let bad = ftyp() +
    mb_moov() +
    mb_moof64(1, trafs3, declared=4096L, hi=2147483648L) +
    box("mdat", zeros(1000))
  let r_bad = probe_bytes(bad)
  assert_eq(r_bad.tracks.length(), 1)
  assert_eq(mb_video_duration(r_bad), None)
  assert_eq(mb_video_bitrate(r_bad), None)
  assert_eq(r_bad.duration, None)
}

///|
async test "mb7）读量：16 字节头与 8 字节头同布局的读请求次数相同、首请求都是 (0,16)——修盒起点不得多读" {
  let f32 = mb_file(moof64=false)
  let f64 = mb_file(moof64=true)
  let l32 : Array[(Int64, Int32, Int32)] = []
  let l64 : Array[(Int64, Int32, Int32)] = []
  let r32_reader : MbReader = { data: f32, log: l32, }
  let r64_reader : MbReader = { data: f64, log: l64, }
  let r32 = @moodiainfo.probe(r32_reader)
  let r64 = @moodiainfo.probe(r64_reader)
  assert_eq(r32.tracks.length(), 1)
  assert_eq(r64.tracks.length(), 1)
  assert_eq(
    l32.length(),
    l64.length(),
    msg="读请求次数 8 字节头 \{l32.length()} vs 16 字节头 \{l64.length()}",
  )
  assert_eq(l32[0].0, 0L)
  assert_eq(l32[0].1, 16)
  assert_eq(l64[0].0, 0L)
  assert_eq(l64[0].1, 16)
}

///|
// 分片默认时长来源 / 码率 / 播放时间线 的行为测试（黑盒，放仓库根目录）。全部合成字节、无媒体。
// 覆盖：trun 显式时长 > tfhd 默认（显式零优先）> 同轨 trex 默认，不跨轨、缺证不猜；
// 总平均码率与轨平均码率（完整索引、分片）及守卫（截断、偏移落盒头、重复引用、索引不齐、时长未知）；
// elst v0/v1 的播放时长（预滚、空编辑、多段、不同时间基、条目装不下、负段长、无影片时间基）。

///|
fn str_bytes(s : String) -> Bytes {
  let a : Array[Byte] = []
  for c in s {
    a.push(c.to_int().to_byte())
  }
  Bytes::from_array(a)
}

///|
fn be32(n : Int32) -> Bytes {
  let a : Array[Byte] = [
    ((n >> 24) & 0xFF).to_byte(),
    ((n >> 16) & 0xFF).to_byte(),
    ((n >> 8) & 0xFF).to_byte(),
    (n & 0xFF).to_byte(),
  ]
  Bytes::from_array(a)
}

///|
fn be16(n : Int32) -> Bytes {
  Bytes::from_array([((n >> 8) & 0xFF).to_byte(), (n & 0xFF).to_byte()])
}

///|
fn box(typ : String, body : Bytes) -> Bytes {
  be32(8 + body.length()) + str_bytes(typ) + body
}

///|
fn zeros(n : Int32) -> Bytes {
  let a : Array[Byte] = Array::make(n, b'\x00')
  Bytes::from_array(a)
}

///|
fn identity_matrix() -> Bytes {
  be32(0x00010000) +
  be32(0) +
  be32(0) +
  be32(0) +
  be32(0) +
  be32(0x00010000) +
  be32(0) +
  be32(0) +
  be32(0) +
  be32(0x40000000)
}

///|
fn mvhd(timescale : Int32, duration : Int32) -> Bytes {
  box(
    "mvhd",
    zeros(4) +
    zeros(4) +
    zeros(4) +
    be32(timescale) +
    be32(duration) +
    be32(0x00010000) +
    be16(0x0100) +
    be16(0) +
    zeros(8) +
    identity_matrix() +
    zeros(24) +
    be32(3),
  )
}

///|
fn tkhd(id : Int32) -> Bytes {
  box(
    "tkhd",
    zeros(4) +
    zeros(4) +
    zeros(4) +
    be32(id) +
    zeros(4) +
    zeros(4) +
    zeros(8) +
    be16(0) +
    be16(0) +
    be16(0) +
    be16(0) +
    identity_matrix() +
    be32(0) +
    be32(0),
  )
}

///|
fn mdhd(timescale : Int32, duration : Int32) -> Bytes {
  box(
    "mdhd",
    zeros(4) +
    zeros(4) +
    zeros(4) +
    be32(timescale) +
    be32(duration) +
    be16(0x55C4) +
    be16(0),
  )
}

///|
fn hdlr(handler : String) -> Bytes {
  box(
    "hdlr",
    zeros(4) +
    zeros(4) +
    str_bytes(handler) +
    zeros(12) +
    Bytes::from_array([b'\x00']),
  )
}

///|
/// trak → tkhd + mdia(mdhd + hdlr) + extra（extra 是 mdia 的兄弟，如 edts；stbl 不能放这）
fn trak(
  id : Int32,
  handler : String,
  timescale : Int32,
  duration : Int32,
  extra : Bytes,
) -> Bytes {
  box(
    "trak",
    tkhd(id) + box("mdia", mdhd(timescale, duration) + hdlr(handler)) + extra,
  )
}

///|
/// 可选 edts/elst（v0，mvhd 时间基）：每条 (segment_duration, media_time(有符号), rate)
fn elst(entries : Array[(Int32, Int32)]) -> Bytes {
  let body = zeros(4) + be32(entries.length())
  let mut rows : Bytes = b""
  for e in entries {
    let (seg, media_time) = e
    let mt = if media_time < 0 {
      be32((media_time.to_int64() + 0x100000000L).to_int())
    } else {
      be32(media_time)
    }
    rows = rows + be32(seg) + mt + be32(0x00010000)
  }
  box("edts", box("elst", body + rows))
}

///|
/// edts/elst v1（64 位 segment_duration / media_time）；`declared_count` 可大于实际条目数（截断反例）
fn elst_v1(entries : Array[(Int64, Int64)], declared_count : Int32) -> Bytes {
  fn be64(n : Int64) -> Bytes {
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
  let body = Bytes::from_array([b'\x01', b'\x00', b'\x00', b'\x00']) +
    be32(declared_count)
  let mut rows : Bytes = b""
  for e in entries {
    let (seg, media_time) = e
    rows = rows + be64(seg) + be64(media_time) + be32(0x00010000)
  }
  box("edts", box("elst", body + rows))
}

///|
fn trex(track_id : Int32, default_sample_duration : Int32) -> Bytes {
  box(
    "trex",
    zeros(4) +
    be32(track_id) +
    be32(1) +
    be32(default_sample_duration) +
    be32(0) +
    be32(0),
  )
}

///|
/// tfhd：flags 低 24 位；bit3 带默认时长。不带 base_data_offset / sample_description_index（与产品读法一致）。
fn tfhd(
  track_id : Int32,
  flags : Int32,
  default_sample_duration : Int32,
) -> Bytes {
  let mut body = be32(flags)
  body = body + be32(track_id)
  if (flags & 0x8) != 0 {
    body = body + be32(default_sample_duration)
  }
  box("tfhd", body)
}

///|
/// trun：每条按 flags 给 duration/size；flags 0x100 时长、0x200 尺寸、0x400 标志
fn trun(flags : Int32, durations : Array[Int32], size : Int32) -> Bytes {
  let mut body = be32(flags)
  body = body + be32(durations.length())
  let mut rows : Bytes = b""
  for d in durations {
    if (flags & 0x100) != 0 {
      rows = rows + be32(d)
    }
    if (flags & 0x200) != 0 {
      rows = rows + be32(size)
    }
    if (flags & 0x400) != 0 {
      rows = rows + be32(0)
    }
  }
  box("trun", body + rows)
}

///|
/// trun 带 data_offset（bit0）：duration、size 都逐条给
fn trun_ds(
  data_offset : Int32,
  durations : Array[Int32],
  size : Int32,
) -> Bytes {
  let flags = 0x000301
  let body = be32(flags) + be32(durations.length()) + be32(data_offset)
  let mut rows : Bytes = b""
  for d in durations {
    rows = rows + be32(d) + be32(size)
  }
  box("trun", body + rows)
}

///|
fn moof(seq : Int32, trafs : Bytes) -> Bytes {
  box("moof", box("mfhd", zeros(4) + be32(seq)) + trafs)
}

///|
fn ftyp() -> Bytes {
  box("ftyp", str_bytes("isom") + be32(0) + str_bytes("isomiso2avc1mp41"))
}

///|
async fn probe_bytes(data : Bytes) -> @moodiainfo.Report {
  @moodiainfo.probe(@moodiainfo.MemoryReader::from_bytes(data))
}

///|
fn dur(units : Int64, timescale : Int64) -> @moodiainfo.Duration? {
  @moodiainfo.Duration::make(units~, timescale~)
}

///|
// ---- 分片默认时长的来源优先级与缺证不猜 ----

///|
async test "trun 无时长、tfhd 无默认时取同轨 trex 的 default_sample_duration" {
  // moov：mvhd ts=1000 dur=0；trak 1 vide ts=1000 dur=0；mvex/trex track 1 默认时长 100
  let moov = box(
    "moov",
    mvhd(1000, 0) + trak(1, "vide", 1000, 0, b"") + box("mvex", trex(1, 100)),
  )
  // moof：tfhd 只有 default-base-is-moof（0x020000）；trun 10 条，只记尺寸+标志（0x600），无时长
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
  // 期望：10 条 × 100 / 1000 = 1.000 s（来源 trex default_sample_duration）
  assert_eq(report.duration, None)
  assert_eq(report.tracks.length(), 1)
  match report.tracks[0] {
    @moodiainfo.Track::Video(v) => {
      assert_eq(v.duration, dur(1000, 1000))
      assert_eq(
        v.frame_rate,
        Some(@moodiainfo.Rational::make(num=10, den=1).unwrap()),
      )
    }
    _ => fail("应为视频轨")
  }
}

///|
async test "两条轨各自不同的 trex 默认时长逐轨取用" {
  let moov = box(
    "moov",
    mvhd(1000, 0) +
    trak(1, "vide", 1000, 0, b"") +
    trak(2, "soun", 8000, 0, b"") +
    box("mvex", trex(1, 100) + trex(2, 800)),
  )
  let trafs = box(
      "traf",
      tfhd(1, 0x020000, 0) + trun(0x600, [0, 0, 0, 0, 0, 0, 0, 0, 0, 0], 500),
    ) +
    box(
      "traf",
      tfhd(2, 0x020000, 0) + trun(0x600, [0, 0, 0, 0, 0, 0, 0, 0, 0, 0], 200),
    )
  let report = probe_bytes(ftyp() + moov + moof(1, trafs))
  assert_eq(report.tracks.length(), 2)
  match report.tracks[0] {
    @moodiainfo.Track::Video(v) => assert_eq(v.duration, dur(1000, 1000))
    _ => fail("轨 1 应为视频")
  }
  match report.tracks[1] {
    @moodiainfo.Track::Audio(a) => assert_eq(a.duration, dur(8000, 8000))
    _ => fail("轨 2 应为音频")
  }
}

///|
async test "trun 显式时长优先于 tfhd / trex 默认" {
  let moov = box(
    "moov",
    mvhd(1000, 0) + trak(1, "vide", 1000, 0, b"") + box("mvex", trex(1, 100)),
  )
  // tfhd 默认 100、trex 默认 100，trun 显式每条 50 × 10 → 500/1000
  let data = ftyp() +
    moov +
    moof(
      1,
      box(
        "traf",
        tfhd(1, 0x020008, 100) +
        trun(0x700, [50, 50, 50, 50, 50, 50, 50, 50, 50, 50], 500),
      ),
    )
  let report = probe_bytes(data)
  match report.tracks[0] {
    @moodiainfo.Track::Video(v) => assert_eq(v.duration, dur(500, 1000))
    _ => fail("应为视频轨")
  }
}

///|
async test "哪里都没有时长就不猜（trex/tfhd 默认 0、trun 无时长）" {
  let moov = box(
    "moov",
    mvhd(1000, 0) + trak(1, "vide", 1000, 0, b"") + box("mvex", trex(1, 0)),
  )
  let data = ftyp() +
    moov +
    moof(
      1,
      box("traf", tfhd(1, 0x020000, 0) + trun(0x600, [0, 0, 0, 0, 0], 500)),
    )
  let report = probe_bytes(data)
  assert_eq(report.duration, None)
  match report.tracks[0] {
    @moodiainfo.Track::Video(v) => {
      assert_eq(v.duration, None)
      assert_eq(v.frame_rate, None)
    }
    _ => fail("应为视频轨")
  }
}

///|
async test "Track.duration 取 mdhd 源时长，忽略 edts/elst" {
  // 音轨 mdhd 89224/44100（源时长，含编码器 1024 采样预滚）；elst 编辑段 88200（mvhd 时间基 44100）、media_time 1024
  let moov = box(
    "moov",
    mvhd(44100, 88200) + trak(2, "soun", 44100, 89224, elst([(88200, 1024)])),
  )
  let report = probe_bytes(ftyp() + moov)
  assert_eq(report.duration, dur(88200, 44100))
  match report.tracks[0] {
    @moodiainfo.Track::Audio(a) => assert_eq(a.duration, dur(89224, 44100))
    _ => fail("应为音频轨")
  }
}

///|
// ---- 显式零与缺省分开、不跨轨 ----

///|
async test "tfhd 显式默认时长 0 时不再往 trex 找（显式零 ≠ 缺省）" {
  let moov = box(
    "moov",
    mvhd(1000, 0) + trak(1, "vide", 1000, 0, b"") + box("mvex", trex(1, 100)),
  )
  let data = ftyp() +
    moov +
    moof(
      1,
      box("traf", tfhd(1, 0x020008, 0) + trun(0x600, [0, 0, 0, 0, 0], 500)),
    )
  let report = probe_bytes(data)
  match report.tracks[0] {
    @moodiainfo.Track::Video(v) => {
      assert_eq(v.duration, None)
      assert_eq(v.frame_rate, None)
    }
    _ => fail("应为视频轨")
  }
}

///|
async test "trex 只给轨 2 时轨 1 的分片不借轨 2 的默认时长" {
  let moov = box(
    "moov",
    mvhd(1000, 0) +
    trak(1, "vide", 1000, 0, b"") +
    trak(2, "soun", 8000, 0, b"") +
    box("mvex", trex(2, 800)),
  )
  let trafs = box(
      "traf",
      tfhd(1, 0x020000, 0) + trun(0x600, [0, 0, 0, 0, 0], 500),
    ) +
    box("traf", tfhd(2, 0x020000, 0) + trun(0x600, [0, 0, 0, 0, 0], 200))
  let report = probe_bytes(ftyp() + moov + moof(1, trafs))
  match report.tracks[0] {
    @moodiainfo.Track::Video(v) => assert_eq(v.duration, None)
    _ => fail("轨 1 应为视频")
  }
  match report.tracks[1] {
    @moodiainfo.Track::Audio(a) => assert_eq(a.duration, dur(4000, 8000))
    _ => fail("轨 2 应为音频")
  }
}

///|
// ---- 码率：总平均、轨平均与守卫 ----

///|
fn stbl_full(
  stsc : Bytes,
  stco : Bytes,
  count : Int32,
  uniform : Int32,
) -> Bytes {
  let stsd = box("stsd", zeros(4) + be32(1) + box("avc1", zeros(16)))
  let stsz = box("stsz", zeros(4) + be32(uniform) + be32(count))
  box("minf", box("stbl", stsd + stsc + stsz + stco))
}

///|
/// stsc 条目：(first_chunk, samples_per_chunk, sample_description_index)
fn stsc_box(entries : Array[(Int32, Int32, Int32)]) -> Bytes {
  let mut body = zeros(4) + be32(entries.length())
  for e in entries {
    let (a, b, c) = e
    body = body + be32(a) + be32(b) + be32(c)
  }
  box("stsc", body)
}

///|
fn stco_box(offsets : Array[Int32]) -> Bytes {
  let mut body = zeros(4) + be32(offsets.length())
  for o in offsets {
    body = body + be32(o)
  }
  box("stco", body)
}

///|
/// 标准层级：trak → tkhd + mdia(mdhd + hdlr + minf(stbl…))；extra（minf）必须挂在 mdia 里
fn trak_stbl(
  id : Int32,
  handler : String,
  timescale : Int32,
  duration : Int32,
  extra : Bytes,
) -> Bytes {
  box(
    "trak",
    tkhd(id) + box("mdia", mdhd(timescale, duration) + hdlr(handler) + extra),
  )
}

///|
/// 组装：先量 moov 长度，再把 stco 指到真正的 mdat 载荷起点（mdat 盒头 8 字节之后）
fn build(
  stsc : Array[(Int32, Int32, Int32)],
  chunks : Int32,
  count : Int32,
  payload : Int32,
  chunk0_shift : Int32,
) -> Bytes {
  let ftyp_box = ftyp()
  let moov_len = fn(chunk0 : Int32) -> Bytes {
    box(
      "moov",
      mvhd(1000, 2000) +
      trak_stbl(
        1,
        "vide",
        1000,
        2000,
        stbl_full(
          stsc_box(stsc),
          stco_box(Array::make(chunks, chunk0)),
          count,
          1000,
        ),
      ),
    )
  }
  let probe = moov_len(0)
  let payload_at = ftyp_box.length() + probe.length() + 8
  let data = ftyp_box +
    moov_len(payload_at + chunk0_shift) +
    box("mdat", zeros(payload))
  data
}

///|
fn video_of(report : @moodiainfo.Report) -> @moodiainfo.VideoTrack raise {
  guard report.tracks.length() == 1 else { fail("应为 1 条视频轨") }
  match report.tracks[0] {
    @moodiainfo.Track::Video(v) => v
    _ => fail("应为视频轨")
  }
}

///|
async test "总平均码率 = 文件字节 × 8 ÷ 有效秒（完整索引）" {
  let data = build([(1, 50, 1)], 1, 50, 50000, 0)
  let report = probe_bytes(data)
  // 夹具自检：索引完整、时长 2 s
  assert_eq(report.file_size, data.length().to_int64())
  assert_eq(report.duration, dur(2000, 1000))
  assert_eq(video_of(report).duration, dur(2000, 1000))
  let file_bits = data.length().to_int64() * 8L
  assert_eq(report.bitrate, Some(file_bits * 1000L / 2000L))
}

///|
async test "轨平均码率 = 载荷 50000 B × 8 ÷ 有效秒 2 s（stsc/stco/stsz/stsd 四件匹配）" {
  let data = build([(1, 50, 1)], 1, 50, 50000, 0)
  let v = video_of(probe_bytes(data))
  assert_eq(v.bitrate, Some(50000L * 8L * 1000L / 2000L))
}

///|
async test "守卫：只短 1 字节的文件——若报码率，隐含字节不能超过实际文件/载荷" {
  let data = build([(1, 50, 1)], 1, 50, 50000, 0)
  let cut = data[0:data.length() - 1].to_owned()
  let report = probe_bytes(cut)
  assert_eq(report.file_size, cut.length().to_int64())
  match report.bitrate {
    Some(b) => assert_eq(b * 2000L, cut.length().to_int64() * 8L * 1000L) // 隐含字节 = 实际文件字节
    None => ()
  }
  match video_of(report).bitrate {
    Some(b) => assert_true(b * 2000L <= 49999L * 8L * 1000L) // 隐含载荷 ≤ 实际 49999 B
    None => ()
  }
}

///|
async test "守卫：stco 偏移落到 mdat 盒头——不许把盒头字节当载荷报码率" {
  let data = build([(1, 50, 1)], 1, 50, 50000, -8) // chunk0 = 盒头起点
  let v = video_of(probe_bytes(data))
  assert_eq(v.bitrate, None)
}

///|
async test "守卫：两块指向同一偏移（同一载荷被重复引用）——隐含载荷不能翻倍" {
  // stsc 两块各 25 样本、stco 两块同一偏移；mdat 只放 25000 B（一份）
  let data = build([(1, 25, 1), (2, 25, 1)], 2, 50, 25000, 0)
  let v = video_of(probe_bytes(data))
  match v.bitrate {
    Some(b) => assert_true(b * 2000L <= 25000L * 8L * 1000L) // 隐含载荷 ≤ 实际一份 25000 B
    None => ()
  }
}

///|
// ---- 码率守卫补充 ----

///|
async test "stsc 样本合计 ≠ stsz 样本数（索引对不上）→ 轨码率 None，总码率照算" {
  // stsc 说每块 40 样本（1 块共 40），stsz 说 50 个
  let data = build([(1, 40, 1)], 1, 50, 50000, 0)
  let report = probe_bytes(data)
  assert_eq(video_of(report).bitrate, None)
  assert_eq(report.bitrate, Some(data.length().to_int64() * 8L * 1000L / 2000L))
}

///|
async test "缺 stsc（只有 stsz + stco）→ 索引不完整，轨码率 None" {
  let ftyp_box = ftyp()
  let moov_len = fn(chunk0 : Int32) -> Bytes {
    let stsd = box("stsd", zeros(4) + be32(1) + box("avc1", zeros(16)))
    let stsz = box("stsz", zeros(4) + be32(1000) + be32(50))
    let stco = stco_box([chunk0])
    box(
      "moov",
      mvhd(1000, 2000) +
      trak_stbl(
        1,
        "vide",
        1000,
        2000,
        box("minf", box("stbl", stsd + stsz + stco)),
      ),
    )
  }
  let payload_at = ftyp_box.length() + moov_len(0).length() + 8
  let data = ftyp_box + moov_len(payload_at) + box("mdat", zeros(50000))
  let report = probe_bytes(data)
  assert_eq(video_of(report).duration, dur(2000, 1000))
  assert_eq(video_of(report).bitrate, None)
}

///|
async test "分片轨码率 = trun 尺寸之和 × 8 ÷ 分片时长；data_offset 以 moof 起点为基准" {
  // 10 条样本 × 50 B = 500 B；每条 100 tick / 1000 = 1 s；载荷紧跟 moof 之后
  let moov = box(
    "moov",
    mvhd(1000, 0) + trak(1, "vide", 1000, 0, b"") + box("mvex", trex(1, 100)),
  )
  let ten = [100, 100, 100, 100, 100, 100, 100, 100, 100, 100]
  let moof_len = fn(off : Int32) -> Bytes {
    moof(1, box("traf", tfhd(1, 0x020000, 0) + trun_ds(off, ten, 50)))
  }
  // data_offset 以 moof 盒起点为基准，指到 mdat 载荷（moof 长度 + mdat 盒头 8 字节之后）
  let data_off = moof_len(0).length() + 8
  let data = ftyp() + moov + moof_len(data_off) + box("mdat", zeros(500))
  let report = probe_bytes(data)
  let v = video_of(report)
  assert_eq(v.duration, dur(1000, 1000))
  assert_eq(v.bitrate, Some(500L * 8L * 1000L / 1000L))
  // 容器时长为空：有效总秒数取最长轨 1 s → 总码率 = 文件字节 × 8
  assert_eq(report.bitrate, Some(data.length().to_int64() * 8L))
}

///|
async test "分片 data_offset 指到 moof 盒头（偏移 −8）→ 载荷不在 mdat 里，轨码率 None" {
  let moov = box(
    "moov",
    mvhd(1000, 0) + trak(1, "vide", 1000, 0, b"") + box("mvex", trex(1, 100)),
  )
  let ten = [100, 100, 100, 100, 100, 100, 100, 100, 100, 100]
  let moof_len = fn(off : Int32) -> Bytes {
    moof(1, box("traf", tfhd(1, 0x020000, 0) + trun_ds(off, ten, 50)))
  }
  // 偏移落回 moof 盒头（载荷应在 moof 长度 + 8 处）
  let data_off = moof_len(0).length() + 8
  let data = ftyp() + moov + moof_len(data_off - 16) + box("mdat", zeros(500))
  let v = video_of(probe_bytes(data))
  assert_eq(v.duration, dur(1000, 1000))
  assert_eq(v.bitrate, None)
}

///|
async test "某轨时长未知时分片文件不报总码率（有效总秒数凑不齐）" {
  // 轨 1 有时长、轨 2 哪里都没有时长
  let moov = box(
    "moov",
    mvhd(1000, 0) +
    trak(1, "vide", 1000, 0, b"") +
    trak(2, "soun", 8000, 0, b"") +
    box("mvex", trex(1, 100)),
  )
  let trafs = box("traf", tfhd(1, 0x020000, 0) + trun(0x600, [0, 0, 0], 500)) +
    box("traf", tfhd(2, 0x020000, 0) + trun(0x600, [0, 0, 0], 200))
  let report = probe_bytes(ftyp() + moov + moof(1, trafs))
  assert_eq(report.bitrate, None)
}

///|
// ---- 播放时长 playback_duration ----

///|
fn audio_of(report : @moodiainfo.Report) -> @moodiainfo.AudioTrack raise {
  guard report.tracks.length() == 1 else { fail("应为 1 条音频轨") }
  match report.tracks[0] {
    @moodiainfo.Track::Audio(a) => a
    _ => fail("应为音频轨")
  }
}

///|
async test "无编辑表时 playback_duration 等于源时长" {
  let moov = box(
    "moov",
    mvhd(44100, 88200) + trak(2, "soun", 44100, 89224, b""),
  )
  let a = audio_of(probe_bytes(ftyp() + moov))
  assert_eq(a.duration, dur(89224, 44100))
  assert_eq(a.playback_duration, dur(89224, 44100))
}

///|
async test "elst v0 预滚（media_time 1024）→ 播放时长 88200/44100，源时长不变、不二次扣减" {
  let moov = box(
    "moov",
    mvhd(44100, 88200) + trak(2, "soun", 44100, 89224, elst([(88200, 1024)])),
  )
  let a = audio_of(probe_bytes(ftyp() + moov))
  assert_eq(a.duration, dur(89224, 44100))
  assert_eq(a.playback_duration, dur(88200, 44100))
}

///|
async test "空编辑（media_time −1）也是时间线上的一段：4410 + 83790 = 88200" {
  let moov = box(
    "moov",
    mvhd(44100, 88200) +
    trak(2, "soun", 44100, 89224, elst([(4410, -1), (83790, 0)])),
  )
  let a = audio_of(probe_bytes(ftyp() + moov))
  assert_eq(a.playback_duration, dur(88200, 44100))
}

///|
async test "影片时间基与媒体时间基不同时 segment_duration 按 mvhd 时间基" {
  // mvhd 1000；mdhd 44100 dur 89224；elst 段 2000 tick（2 s）
  let moov = box(
    "moov",
    mvhd(1000, 2000) + trak(2, "soun", 44100, 89224, elst([(2000, 1024)])),
  )
  let a = audio_of(probe_bytes(ftyp() + moov))
  assert_eq(a.duration, dur(89224, 44100))
  assert_eq(a.playback_duration, dur(2000, 1000))
}

///|
async test "elst 条目数装不下（声明 2 条只有 1 条）→ 播放时长 None，源时长照旧" {
  let moov = box(
    "moov",
    mvhd(44100, 88200) +
    trak(2, "soun", 44100, 89224, elst_v1([(88200L, 1024L)], 2)),
  )
  let a = audio_of(probe_bytes(ftyp() + moov))
  assert_eq(a.duration, dur(89224, 44100))
  assert_eq(a.playback_duration, None)
}

///|
async test "elst v1 → 播放时长按 64 位段长求和" {
  let moov = box(
    "moov",
    mvhd(44100, 88200) +
    trak(2, "soun", 44100, 89224, elst_v1([(44100L, 1024L), (44100L, -1L)], 2)),
  )
  let a = audio_of(probe_bytes(ftyp() + moov))
  assert_eq(a.playback_duration, dur(88200, 44100))
}

///|
async test "elst v1 段长为负（64 位溢出）→ 播放时长 None" {
  let moov = box(
    "moov",
    mvhd(44100, 88200) + trak(2, "soun", 44100, 89224, elst_v1([(-1L, 0L)], 1)),
  )
  let a = audio_of(probe_bytes(ftyp() + moov))
  assert_eq(a.playback_duration, None)
}

///|
async test "没有 mvhd（影片时间基无效）时带 elst → 播放时长 None" {
  let moov = box("moov", trak(2, "soun", 44100, 89224, elst([(88200, 1024)])))
  let a = audio_of(probe_bytes(ftyp() + moov))
  assert_eq(a.duration, dur(89224, 44100))
  assert_eq(a.playback_duration, None)
}

///|
async test "源时长未知且无编辑表 → 播放时长 None；六类轨同一口径（字幕轨）" {
  // 字幕轨：mdhd 时长 0、无分片、无 elst
  let moov = box("moov", mvhd(1000, 500) + trak(3, "text", 1000, 0, b""))
  let report = probe_bytes(ftyp() + moov)
  match report.tracks[0] {
    @moodiainfo.Track::Subtitle(s) => {
      assert_eq(s.duration, None)
      assert_eq(s.playback_duration, None)
      assert_eq(s.bitrate, None)
    }
    _ => fail("应为字幕轨")
  }
}

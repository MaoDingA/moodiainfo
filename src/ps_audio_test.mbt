///|
// PS 无 PSM 的 0xBD 子流 AC-3 音轨：H.222.0 不定义 0xBD 负载里子流号之后那 3 字节的语义（:3473），
// 所以「子流号 + 3 字节前缀」只当候选布局，逐包用 AC-3 帧链自洽来验证：走包只记位置、走包后按记录只读前缀与帧头、同一子流顺序拼接、
// 按帧长跳不搜同步字、每个帧头用既有 ac3_parse_ac3_head 核同步与参数稳定、续包 / 首跳（前缀 offset 字段）/ 本包起帧数（前缀 byte1）/
// 尾部恰好吃尽全部自洽；音频取证不经 ps_ensure、不碰全局标志，证据不够只放弃音轨。
// 证据基准：VOB 头取证记录的 25 包（负载 2016 + 2019×21 + 2001×2 + 67）63 帧 48384 字节、offset 序列 25 项原值（byte1 串文档抄录只有 24 项）。
// 本文件夹具按帧链独立推算前缀字段，并钉住与样本审计的 offset 序列逐字节同。

///|
/// 样本帧头（ETSI TS 102 366 4.4.1）：sync 0B77 / crc1 FB79 / fscod 0（48 kHz）/ frmsizecod 20（384 word = 768 B）/ bsid 8 / bsmod 0 / acmod 2（2/0）/ lfeon 0
fn psa_frame() -> Bytes {
  pst_hex("0B77FB79144043E1") + Bytes::make(760, 0x00)
}

///|
/// 25 包音频字节数（= 负载 − 4）：2012 + 2015×21 + 1997×2 + 63 = 48384；两个 1997（负载 2001）在第 5、21 位——
/// 由 vob_headers1 §3 的逐包余数序列（581 102 391 680 219 …）按「包起点 mod 768 = 768 − 余数」反推定位，不是文档里按 multiset 写的顺序
fn psa_sizes() -> Array[Int32] {
  let s : Array[Int32] = [2012, 2015, 2015, 2015, 2015, 1997]
  for _ in 0..<15 {
    s.push(2015)
  }
  s.push(1997)
  s.push(2015)
  s.push(2015)
  s.push(63)
  s
}

///|
/// 按帧链推算的每包前缀：[子流号 0x80, 本包起帧数, offset 高, offset 低]；offset = 首个新帧在负载内的偏移 − 3（无新帧 = 负载长 − 3）
/// 返回 (前缀四字节, 本包音频数据)
fn psa_packets_sized(
  frame : Bytes,
  sizes : Array[Int32],
  nframes : Int32,
) -> Array[(Bytes, Bytes)] raise {
  let total = sizes.length()
  let fl = frame.length()
  let stream : Array[Byte] = []
  for _ in 0..<nframes {
    for x in frame {
      stream.push(x)
    }
  }
  let sum : Array[Int32] = [0]
  for s in sizes {
    sum[0] = sum[0] + s
  }
  assert_eq(sum[0], nframes * fl)
  assert_eq(stream.length(), nframes * fl)
  let out : Array[(Bytes, Bytes)] = []
  let mut pos = 0
  for i in 0..<total {
    let n = sizes[i]
    let c : Array[Byte] = []
    for j in 0..<n {
      c.push(stream[pos + j])
    }
    let chunk = Bytes::from_array(c)
    let mut first_rel = -1
    let mut fc = 0
    let mut k = 0
    while k < nframes {
      let at = k * fl
      if at >= pos && at < pos + n {
        if first_rel < 0 {
          first_rel = at - pos
        }
        fc = fc + 1
      }
      k = k + 1
    }
    let payload_len = n + 4
    let off = if first_rel < 0 { payload_len - 3 } else { first_rel + 1 }
    let prefix = Bytes::from_array([
      (0x80).to_byte(),
      fc.to_byte(),
      (off >> 8).to_byte(),
      (off & 0xFF).to_byte(),
    ])
    out.push((prefix, chunk))
    pos = pos + n
  }
  assert_eq(pos, nframes * fl)
  out
}

///|
/// 样本形态：25 包 63 帧
fn psa_packets(frame : Bytes) -> Array[(Bytes, Bytes)] raise {
  psa_packets_sized(frame, psa_sizes(), 63)
}

///|
/// 0xBD PES（无时间戳头 80 00 00 + 前缀 + 音频数据）；`hdr6` 可换固定字节做加扰
fn psa_pes_bd(hdr6 : Int32, prefix : Bytes, chunk : Bytes) -> Bytes {
  let body = Bytes::from_array([hdr6.to_byte(), 0x00, 0x00]) + prefix + chunk
  pst_hex("000001BD") +
  Bytes::from_array([
    (body.length() >> 8).to_byte(),
    (body.length() & 0xFF).to_byte(),
  ]) +
  body
}

///|
/// 无 PSM 文件：pack + 系统头 + 视频 PES（序列头 + 扩展）+ 25 个音频 PES + 填充；无终止码（恰在文件边界结束）
fn psa_file(audio : Array[Bytes]) -> Bytes {
  let mut f = pst_pack("000103", 0) +
    pst_sys(pst_sys_entries_a()) +
    psv_pes_e0(psv_seq_hdr(320, 240) + psv_seq_ext())
  for p in audio {
    f = f + p
  }
  f + psv_pes_be(10)
}

///|
/// 25 个正常音频 PES
fn psa_audio_ok(frame~ : Bytes = psa_frame()) -> Array[Bytes] raise {
  let out : Array[Bytes] = []
  for t in psa_packets(frame) {
    let (prefix, chunk) = t
    out.push(psa_pes_bd(0x80, prefix, chunk))
  }
  out
}

///|
/// 取视频轨（不核轨数——音频出现后是两条）
fn psa_video(r : @moodiainfo.Report) -> @moodiainfo.VideoTrack raise {
  let mut found : @moodiainfo.VideoTrack? = None
  for t in r.tracks {
    match t {
      @moodiainfo.Track::Video(v) => found = Some(v)
      _ => ()
    }
  }
  match found {
    Some(v) => v
    None => fail("no video track")
  }
}

///|
fn psa_audio_track(r : @moodiainfo.Report) -> @moodiainfo.AudioTrack raise {
  let mut found : @moodiainfo.AudioTrack? = None
  for t in r.tracks {
    match t {
      @moodiainfo.Track::Audio(a) => found = Some(a)
      _ => ()
    }
  }
  match found {
    Some(a) => a
    None =>
      fail(
        "no audio track; tracks=" +
        r.tracks.length().to_string() +
        " ps_scan=" +
        (match pst_tag(r, "ps_scan") {
          Some(s) => s
          None => "<none>"
        }) +
        " ps_audio=" +
        (match pst_tag(r, "ps_audio") {
          Some(s) => s
          None => "<none>"
        }) +
        " ps_video=" +
        (match pst_tag(r, "ps_video") {
          Some(s) => s
          None => "<none>"
        }),
      )
  }
}

///|
/// 把 25 包里第 `idx` 包的前缀 offset 字段 +1（其它原样）
fn psa_mutate_offset(idx : Int32) -> Array[Bytes] raise {
  let out : Array[Bytes] = []
  for i, t in psa_packets(psa_frame()) {
    let (prefix, chunk) = t
    if i == idx {
      let p1 = Bytes::from_array([
        prefix[0],
        prefix[1],
        prefix[2],
        (prefix[3].to_int() + 1).to_byte(),
      ])
      out.push(psa_pes_bd(0x80, p1, chunk))
    } else {
      out.push(psa_pes_bd(0x80, prefix, chunk))
    }
  }
  out
}

///|
async test "ps_audio 反例·首包坏 / 中段坏 / 末包坏（offset 字段各 +1）：拒绝位置记首拒包号 pes 1 / pes 13 / pes 25（不是结算时的总包数）；视频仍在；之后各包只计数" {
  let r0 = @moodiainfo.probe(pst_reader(psa_file(psa_mutate_offset(0))))
  assert_eq(r0.tracks.length(), 1)
  // 读量按「前缀 4 字节 / 帧头 8 字节」计，且走完当包的帧头才比前缀：首包坏 → 1 前缀 + 3 帧头 = 4 读 28 字节；
  // 中段（第 13 包）坏 → 前 12 包（12 前缀 + 32 帧头）+ 第 13 包（1 前缀 + 3 帧头）= 13 前缀 35 帧头 = 48 读 332 字节；
  // 末包坏 → 前 24 包（24 前缀 + 63 帧头）+ 第 25 包前缀 = 88 读 604 字节
  assert_eq(
    pst_tag(r0, "ps_audio"),
    Some("rejected prefix_offset at pes 1, pes 25, reads 4, read_bytes 28"),
  )
  let r12 = @moodiainfo.probe(pst_reader(psa_file(psa_mutate_offset(12))))
  assert_eq(r12.tracks.length(), 1)
  assert_eq(
    pst_tag(r12, "ps_audio"),
    Some("rejected prefix_offset at pes 13, pes 25, reads 48, read_bytes 332"),
  )
  let r24 = @moodiainfo.probe(pst_reader(psa_file(psa_mutate_offset(24))))
  assert_eq(r24.tracks.length(), 1)
  assert_eq(
    pst_tag(r24, "ps_audio"),
    Some("rejected prefix_offset at pes 25, pes 25, reads 88, read_bytes 604"),
  )
  assert_eq(
    (psa_video(r0).width, psa_video(r12).width, psa_video(r24).width),
    (320, 320, 320),
  )
}

///|
/// 大于读窗（4096）的合法 0xBD 包：包 A 负载 5000（音频 4996 = 6 帧整 + 第 7 帧前 388 字节，fc 7、offset 1），包 B 续 380 字节收口（fc 0、offset 381）。
/// 取证只读必要前缀与帧头，不得给全局置 capped / truncated，不得丢已证视频
async test "ps_audio 反例·0xBD 负载 5000 B 大于读窗 + 跨包收口：视频不丢、ps_scan 无 capped / 无新 truncated；音频若能只凭前缀 + 帧头核齐则出轨，否则 rejected 但不碰全局标志" {
  let frame = psa_frame()
  let stream = frame + frame + frame + frame + frame + frame + frame
  let chunkA = stream[0:4996].to_owned()
  let chunkB = stream[4996:5376].to_owned()
  assert_eq((chunkA.length(), chunkB.length()), (4996, 380))
  let pA = Bytes::from_array([(0x80).to_byte(), 7, 0x00, 0x01])
  let pB = Bytes::from_array([
    (0x80).to_byte(),
    0,
    (0x01).to_byte(),
    (0x7D).to_byte(),
  ])
  let big : Array[Bytes] = [
    psa_pes_bd(0x80, pA, chunkA),
    psa_pes_bd(0x80, pB, chunkB),
  ]
  let f_big = psa_file(big)
  let r = @moodiainfo.probe(pst_reader(f_big))
  assert_eq(r.tracks.length(), 2)
  assert_eq((psa_video(r).width, psa_video(r).height), (320, 240))
  let a = psa_audio_track(r)
  assert_eq((a.sample_rate, a.channels), (Some(48000), Some(2)))
  // 5000 B 包只读了 2 个前缀 + 7 个帧头 = 9 读 64 字节；帧体（5376 − 56）一个字节没读
  assert_eq(
    pst_tag(r, "ps_audio"),
    Some(
      "ac3 frames 7, bytes 5376, substream 0x80, pes 2, reads 9, read_bytes 64",
    ),
  )
  let scan = pst_tag(r, "ps_scan").unwrap()
  assert_false(scan.contains("capped"))
  assert_eq(scan, "truncated, unmapped_pes 3")
  // 对照：同形文件去掉两个音频包 → 走包的 ps_scan 除 unmapped 计数外相同、视频同
  let ctl = pst_pack("000103", 0) +
    pst_sys(pst_sys_entries_a()) +
    psv_pes_e0(psv_seq_hdr(320, 240) + psv_seq_ext()) +
    psv_pes_be(10)
  let rc = @moodiainfo.probe(pst_reader(ctl))
  assert_eq(pst_tag(rc, "ps_scan"), Some("truncated, unmapped_pes 1"))
  assert_eq(psa_video(rc).width, 320)
}

///|
/// 两位小写十六进制
fn psa_hex2(v : Int32) -> String {
  let hi = v >> 4
  let lo = v & 0x0F
  let d = fn(x : Int32) -> String {
    if x < 10 {
      (x + 48).unsafe_to_char().to_string()
    } else {
      (x + 87).unsafe_to_char().to_string()
    }
  }
  d(hi) + d(lo)
}

///|
/// byte1 序列按帧链算得 25 项（和 = 63 帧）；vob_headers1 §3 抄录的 byte1 串只有 24 项（漏一个 03，文档抄录瑕疵，其「25/25 包」与 63 帧的结论不受影响），
/// offset 序列 25 项与文档逐个同
async test "ps_audio 夹具自证：按帧链推算的 25 包前缀 byte1（25 项和 63）/ offset 与 vob_headers1 §3 记录的样本序列逐字节同（0x0001 0x0125 … 0x0040）" {
  let pk = psa_packets(psa_frame())
  assert_eq(pk.length(), 25)
  let fc_want = "03 03 02 03 03 02 03 02 03 03 02 03 03 02 03 02 03 03 02 03 03 02 03 02 00"
  let off_want = "0001 0125 0246 0067 0188 02a9 00dc 01fd 001e 013f 0260 0081 01a2 02c3 00e4 0205 0026 0147 0268 0089 01aa 02cb 00fe 021f 0040"
  let mut fc_got = ""
  let mut off_got = ""
  let mut total = 0
  for i, t in pk {
    let (prefix, chunk) = t
    if i > 0 {
      fc_got = fc_got + " "
      off_got = off_got + " "
    }
    fc_got = fc_got +
      (if prefix[1].to_int() < 10 { "0" } else { "" }) +
      prefix[1].to_int().to_string()
    off_got = off_got +
      psa_hex2(prefix[2].to_int()) +
      psa_hex2(prefix[3].to_int())
    assert_eq(prefix[0].to_int(), 0x80)
    total = total + chunk.length()
  }
  assert_eq(total, 48384)
  assert_eq(fc_got, fc_want)
  assert_eq(off_got, off_want)
}

///|
async test "ps_audio 正例·VOB 形态（无 PSM、未加扰、25 包 63 帧 48384 字节）：视频轨照旧 + 一条音频轨 id 0xBD / ac3 / 48000 Hz / 2 声道；ps_audio_clock1：每声道采样数 96768（63 × 1536）与源时长 96768/48000（帧链完整闭合、终止码后无字节）；码率 / 位深 / 语言 / 标题仍空；ps_audio 记帧数与字节数、子流原值；不报码率 / 帧率" {
  let f = psa_file(psa_audio_ok())
  let r = @moodiainfo.probe(pst_reader(f))
  assert_eq(r.tracks.length(), 2)
  assert_eq((psa_video(r).width, psa_video(r).height), (320, 240))
  let a = psa_audio_track(r)
  assert_eq((a.id, a.codec), (0xBD, Some("ac3")))
  assert_eq((a.sample_rate, a.channels), (Some(48000), Some(2)))
  // 声明码率 = 首帧头帧长 × 8 × 48000 ÷ 1536 = 192000（ETSI TS 102 366 表 4.13）
  assert_eq(
    (a.bitrate, a.bit_depth, a.language, a.title),
    (Some(192000L), None, None, None),
  )
  assert_eq(a.samples, Some(96768L))
  guard a.duration is Some(d) else {
    fail("ps_audio_clock1：应给源时长 96768/48000")
  }
  assert_eq((d.units, d.timescale), (96768L, 48000L))
  assert_eq(a.playback_duration, None)
  assert_true(a.codec_id is Some(_))
  let tag = pst_tag(r, "ps_audio").unwrap()
  // 取证只读「25 个前缀 × 4 + 63 个帧头 × 8」= 88 次读 604 字节（本夹具无半截帧头）；帧体一个字节不读
  assert_eq(
    tag, "ac3 frames 63, bytes 48384, substream 0x80, pes 25, reads 88, read_bytes 604",
  )
  assert_eq(
    pst_tag(r, "ps_video"),
    Some("sequence_header 320x240, sequence_extension 1, pes 1"),
  )
  // 读量：没有音频包的 100 字节文件走包 2 次读；本文件（≈50 KB）走包 11 窗 + 取证 88 次 = 99 次；取证只多出前缀与帧头
  let no_audio = pst_pack("000103", 0) +
    pst_sys(pst_sys_entries_a()) +
    psv_pes_e0(psv_seq_hdr(320, 240) + psv_seq_ext()) +
    psv_pes_be(10)
  let rd0 = pst_reader(no_audio)
  ignore(@moodiainfo.probe(rd0))
  let rd1 = pst_reader(f)
  let r1 = @moodiainfo.probe(rd1)
  assert_eq(r1.tracks.length(), 2)
  assert_eq((rd0.calls, rd1.calls), (2, 99))
  assert_true(rd1.bytes < 65536L)
}

///|
async test "ps_audio 反例·前缀字段不自洽：某包 offset 字段 +1（首跳错位）→ rejected prefix_offset；某包 byte1 多 1（计数不符）→ rejected prefix_count；视频仍在" {
  let ok = psa_audio_ok()
  let pk = psa_packets(psa_frame())
  // 第 3 包 offset +1
  let bad1 : Array[Bytes] = []
  let bad2 : Array[Bytes] = []
  for i, t in pk {
    let (prefix, chunk) = t
    if i == 2 {
      let p1 = Bytes::from_array([
        prefix[0],
        prefix[1],
        prefix[2],
        (prefix[3].to_int() + 1).to_byte(),
      ])
      bad1.push(psa_pes_bd(0x80, p1, chunk))
      let p2 = Bytes::from_array([
        prefix[0],
        (prefix[1].to_int() + 1).to_byte(),
        prefix[2],
        prefix[3],
      ])
      bad2.push(psa_pes_bd(0x80, p2, chunk))
    } else {
      bad1.push(ok[i])
      bad2.push(ok[i])
    }
  }
  ignore(ok)
  let r1 = @moodiainfo.probe(pst_reader(psa_file(bad1)))
  assert_eq(r1.tracks.length(), 1)
  // 第 3 包 offset +1：前 2 包（2 前缀 + 6 帧头）+ 第 3 包（1 前缀 + 2 帧头）= 3 前缀 8 帧头 = 11 读 76 字节；byte1 多 1：读完当包帧头才比计数 → 同 11 读 76 字节
  assert_eq(
    pst_tag(r1, "ps_audio"),
    Some("rejected prefix_offset at pes 3, pes 25, reads 11, read_bytes 76"),
  )
  let r2 = @moodiainfo.probe(pst_reader(psa_file(bad2)))
  assert_eq(r2.tracks.length(), 1)
  assert_eq(
    pst_tag(r2, "ps_audio"),
    Some("rejected prefix_count at pes 3, pes 25, reads 11, read_bytes 76"),
  )
  assert_eq((psa_video(r1).width, psa_video(r2).width), (320, 320))
}

///|
/// 把 25 包里第 `idx` 包的音频数据在 `off` 处改成 `bytes`（前缀不动，声明长度不变）
fn psa_mutate_data(
  idx : Int32,
  off : Int32,
  bytes : Bytes,
) -> Array[Bytes] raise {
  let out : Array[Bytes] = []
  for i, t in psa_packets(psa_frame()) {
    let (prefix, chunk) = t
    if i == idx {
      let c = chunk[0:off].to_owned() +
        bytes +
        chunk[off + bytes.length():].to_owned()
      assert_eq(c.length(), chunk.length())
      out.push(psa_pes_bd(0x80, prefix, c))
    } else {
      out.push(psa_pes_bd(0x80, prefix, chunk))
    }
  }
  out
}

///|
/// 帧起点 k（0 起）在 25 包里的 (包下标, 包内音频偏移)
fn psa_frame_at(k : Int32) -> (Int32, Int32) {
  let at = k * 768
  let sizes = psa_sizes()
  let mut start = 0
  for i, s in sizes {
    if at < start + s {
      return (i, at - start)
    }
    start = start + s
  }
  (-1, -1)
}

///|
async test "ps_audio 反例·中段坏帧头（帧 10 起点首字节改 0x0C）/ 参数变（帧 20 的 fscod 改 44.1 kHz）→ rejected bad_frame / params_changed，位置 = 该帧所在包；视频仍在；帧体内伪同步（帧 5 体内放 0B77FB79144043E1）不读不生效，照常出轨" {
  let (p10, o10) = psa_frame_at(10)
  let (p20, o20) = psa_frame_at(20)
  assert_eq((p10, o10), (3, 1638))
  assert_eq((p20, o20), (7, 1276))
  let bad = @moodiainfo.probe(
    pst_reader(psa_file(psa_mutate_data(p10, o10, b"\x0C"))),
  )
  assert_eq(bad.tracks.length(), 1)
  // 帧 10 的坏帧头也读进来才判坏：4 前缀 + 11 帧头（含坏的那个）= 15 读 104 字节
  assert_eq(
    pst_tag(bad, "ps_audio"),
    Some("rejected bad_frame at pes 4, pes 25, reads 15, read_bytes 104"),
  )
  let chg = @moodiainfo.probe(
    pst_reader(psa_file(psa_mutate_data(p20, o20, pst_hex("0B77FB79544043E1")))),
  )
  assert_eq(chg.tracks.length(), 1)
  // 帧 20 所在包（第 8 包）的前两个帧头读完才判参数变：8 前缀 + 21 帧头 = 29 读 200 字节
  assert_eq(
    pst_tag(chg, "ps_audio"),
    Some("rejected params_changed at pes 8, pes 25, reads 29, read_bytes 200"),
  )
  let (p5, o5) = psa_frame_at(5)
  let fake = @moodiainfo.probe(
    pst_reader(
      psa_file(psa_mutate_data(p5, o5 + 100, pst_hex("0B77FB79144043E1"))),
    ),
  )
  assert_eq(fake.tracks.length(), 2)
  assert_eq(
    pst_tag(fake, "ps_audio"),
    Some(
      "ac3 frames 63, bytes 48384, substream 0x80, pes 25, reads 88, read_bytes 604",
    ),
  )
  assert_eq(
    (psa_video(bad).width, psa_video(chg).width, psa_video(fake).width),
    (320, 320, 320),
  )
}

///|
async test "ps_audio 反例·混入其他子流（第 11 包子流号 0x81）→ other_substream at pes 11；加扰：首包 0x90 / 第 6 包 0x90 → scrambled（走包时拒，零读）；视频都在" {
  let pk = psa_packets(psa_frame())
  let other : Array[Bytes] = []
  let scr1 : Array[Bytes] = []
  let scr6 : Array[Bytes] = []
  for i, t in pk {
    let (prefix, chunk) = t
    if i == 10 {
      other.push(
        psa_pes_bd(
          0x80,
          Bytes::from_array([0x81, prefix[1], prefix[2], prefix[3]]),
          chunk,
        ),
      )
    } else {
      other.push(psa_pes_bd(0x80, prefix, chunk))
    }
    scr1.push(psa_pes_bd(if i == 0 { 0x90 } else { 0x80 }, prefix, chunk))
    scr6.push(psa_pes_bd(if i == 5 { 0x90 } else { 0x80 }, prefix, chunk))
  }
  let r1 = @moodiainfo.probe(pst_reader(psa_file(other)))
  assert_eq(r1.tracks.length(), 1)
  assert_eq(
    pst_tag(r1, "ps_audio"),
    Some("rejected other_substream at pes 11, pes 25, reads 38, read_bytes 260"),
  )
  let r2 = @moodiainfo.probe(pst_reader(psa_file(scr1)))
  assert_eq(r2.tracks.length(), 1)
  assert_eq(
    pst_tag(r2, "ps_audio"),
    Some("rejected scrambled at pes 1, pes 25, reads 0, read_bytes 0"),
  )
  let r3 = @moodiainfo.probe(pst_reader(psa_file(scr6)))
  assert_eq(r3.tracks.length(), 1)
  assert_eq(
    pst_tag(r3, "ps_audio"),
    Some("rejected scrambled at pes 6, pes 25, reads 0, read_bytes 0"),
  )
  assert_eq(
    (psa_video(r1).width, psa_video(r2).width, psa_video(r3).width),
    (320, 320, 320),
  )
}

///|
async test "ps_audio 反例·尾部不齐（末包少 1 字节、前缀按 62 字节重算 fc 0 / offset 63）→ tail_mismatch at pes 25，视频仍在（走包本身完整）；帧头跨包（第 1 帧头 3 字节在第 1 包、5 字节在第 2 包）→ 正常出轨 3 帧 2304 字节；只有 1 帧 → too_few_frames" {
  let pk = psa_packets(psa_frame())
  let short : Array[Bytes] = []
  for i, t in pk {
    let (prefix, chunk) = t
    if i == 24 {
      let c = chunk[0:62].to_owned()
      let p = Bytes::from_array([(0x80).to_byte(), 0, 0x00, (63).to_byte()])
      short.push(psa_pes_bd(0x80, p, c))
    } else {
      short.push(psa_pes_bd(0x80, prefix, chunk))
    }
  }
  let r = @moodiainfo.probe(pst_reader(psa_file(short)))
  assert_eq(r.tracks.length(), 1)
  assert_eq(
    pst_tag(r, "ps_audio"),
    Some("rejected tail_mismatch at pes 25, pes 25, reads 88, read_bytes 604"),
  )
  // 帧头跨包：音频 771 + 765 + 768 = 2304 = 3 帧
  let sizes3 : Array[Int32] = [771, 765, 768]
  let pk3 = psa_packets_sized(psa_frame(), sizes3, 3)
  let three : Array[Bytes] = []
  for t in pk3 {
    let (prefix, chunk) = t
    three.push(psa_pes_bd(0x80, prefix, chunk))
  }
  let r3 = @moodiainfo.probe(pst_reader(psa_file(three)))
  assert_eq(r3.tracks.length(), 2)
  assert_eq(
    pst_tag(r3, "ps_audio"),
    // 3 前缀 + 整帧头 2 个 + 半截帧头两段（3 + 5 字节）= 7 读 36 字节
    Some(
      "ac3 frames 3, bytes 2304, substream 0x80, pes 3, reads 7, read_bytes 36",
    ),
  )
  // 只有 1 帧
  let one : Array[Bytes] = [
    psa_pes_bd(
      0x80,
      Bytes::from_array([(0x80).to_byte(), 1, 0x00, 0x01]),
      psa_frame(),
    ),
  ]
  let r1 = @moodiainfo.probe(pst_reader(psa_file(one)))
  assert_eq(r1.tracks.length(), 1)
  assert_eq(
    pst_tag(r1, "ps_audio"),
    Some("rejected too_few_frames at pes 1, pes 1, reads 2, read_bytes 12"),
  )
}

///|
async test "ps_audio 映射优先：有 PSM（0xE0 / 0xC0 映射）→ 两条映射轨、ps_audio 标签不出；PSM 迟到（在音频包之后）→ 同样只按映射出、0xBD 不验证" {
  let early = pst_pack("000103", 0) +
    pst_sys(pst_sys_entries_a()) +
    pst_psm_a() +
    psa_pes_bd(
      0x80,
      Bytes::from_array([(0x80).to_byte(), 1, 0x00, 0x01]),
      psa_frame(),
    ) +
    psv_pes_e0(pst_hex("00000100000FFFF8")) +
    pst_pes_c0() +
    pst_hex("000001B9")
  let r1 = @moodiainfo.probe(pst_reader(early))
  assert_eq(r1.tracks.length(), 2)
  assert_eq(pst_tag(r1, "ps_audio"), None)
  let late = pst_pack("000103", 0) +
    pst_sys(pst_sys_entries_a()) +
    psa_pes_bd(
      0x80,
      Bytes::from_array([(0x80).to_byte(), 1, 0x00, 0x01]),
      psa_frame(),
    ) +
    pst_psm_a() +
    psv_pes_e0(pst_hex("00000100000FFFF8")) +
    pst_pes_c0() +
    pst_hex("000001B9")
  let r2 = @moodiainfo.probe(pst_reader(late))
  assert_eq(r2.tracks.length(), 2)
  assert_eq(pst_tag(r2, "ps_audio"), None)
  assert_eq(pst_tag(r2, "ps_video"), None)
}

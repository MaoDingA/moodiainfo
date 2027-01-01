///|
// gxf_tracks1 黑盒（公开 probe + JSON）：合成 GXF（按 ST 360 条文手排，依据逐条写在夹具旁）验证从容器到轨道的读取与边界。
// 覆盖：三轨（MPEG-2 625 / PCM 16 / 时间码 625）参数与标签；视频时长按场号 / 帧率；容器时长按材料段首末场；
// 尾截断（声明超文件）；极大声明与字段越界（map_bad）；UMF 版本非 3；保留媒体类型不出轨；媒体包错轨 / 类型不符；轨号重复只留首条；
// 多个媒体包计数；短读 / I/O 错误 / 预算；请求实回与上限（计数的 Reader）。

///|
/// 包头（§6 Table 2）：leader 5 / 类型 / 32 位大端包长（含头）/ 保留 00 ×4 / 尾 E1 E2
fn gt_hdr(ptype : Int32, len : Int32) -> Bytes {
  let l = len
  Bytes::from_array([
    0x00,
    0x00,
    0x00,
    0x00,
    0x01,
    ptype.to_byte(),
    ((l >> 24) & 0xFF).to_byte(),
    ((l >> 16) & 0xFF).to_byte(),
    ((l >> 8) & 0xFF).to_byte(),
    (l & 0xFF).to_byte(),
    0x00,
    0x00,
    0x00,
    0x00,
    0xE1,
    0xE2,
  ])
}

///|
/// 包 = 头 + 载荷，载荷补 0 到 4 的倍数（§5.1 包长为 4 的倍数）
fn gt_pkt(ptype : Int32, payload : Bytes) -> Bytes {
  let mut body = payload
  while (16 + body.length()) % 4 != 0 {
    body = body + b"\x00"
  }
  gt_hdr(ptype, 16 + body.length()) + body
}

///|
fn gt_u32(v : Int32) -> Bytes {
  Bytes::from_array([
    ((v >> 24) & 0xFF).to_byte(),
    ((v >> 16) & 0xFF).to_byte(),
    ((v >> 8) & 0xFF).to_byte(),
    (v & 0xFF).to_byte(),
  ])
}

///|
/// INT32 负数（0x50–0x52 的 -1 / -2）：按 32 位补码拆字节
fn gt_i32(v : Int32) -> Bytes {
  let w = v.to_int64() & 0xFFFFFFFFL
  Bytes::from_array([
    ((w >> 24) & 0xFF).to_byte(),
    ((w >> 16) & 0xFF).to_byte(),
    ((w >> 8) & 0xFF).to_byte(),
    (w & 0xFF).to_byte(),
  ])
}

///|
fn gt_u16(v : Int32) -> Bytes {
  Bytes::from_array([((v >> 8) & 0xFF).to_byte(), (v & 0xFF).to_byte()])
}

///|
/// 多段 Bytes 拼接
fn gt_join(parts : Array[Bytes]) -> Bytes {
  let mut out = b""
  for p in parts {
    out = out + p
  }
  out
}

///|
/// 标签 = tag 1 + 长度 1 + 值（§7.1.2.3）
fn gt_tag(tag : Int32, val : Bytes) -> Bytes {
  Bytes::from_array([tag.to_byte(), val.length().to_byte()]) + val
}

///|
/// NUL 结尾串（值长度含 NUL）：只含 ASCII
fn gt_str(s : String) -> Bytes {
  Bytes::makei(s.length() + 1, fn(i) {
    if i == s.length() {
      0
    } else {
      s[i].to_int().to_byte()
    }
  })
}

///|
/// 按位置改字节（Bytes 不支持按下标赋值）
fn gt_patch(b : Bytes, edits : Array[(Int32, Int32)]) -> Bytes {
  Bytes::makei(b.length(), fn(i) {
    let mut v = b[i].to_int()
    for e in edits {
      if e.0 == i {
        v = e.1
      }
    }
    v.to_byte()
  })
}

///|
/// 轨描述条目：媒体类型 + 0x80、轨号 + 0xC0、16 位值长（§7.1.3）
fn gt_track(mt : Int32, number : Int32, val : Bytes) -> Bytes {
  Bytes::from_array([
    (0x80 | mt).to_byte(),
    (0xC0 | number).to_byte(),
    ((val.length() >> 8) & 0xFF).to_byte(),
    (val.length() & 0xFF).to_byte(),
  ]) +
  val
}

///|
/// map 载荷（§7.1.2）：preamble E0 FF（Table 3：版本 0）+ 材料段长（不含自身）+ 材料段 + 轨描述段长 + 轨描述段
fn gt_map(material : Bytes, tracks : Array[Bytes]) -> Bytes {
  let td = gt_join(tracks)
  b"\xE0\xFF" + gt_u16(material.length()) + material + gt_u16(td.length()) + td
}

///|
/// UMF 小端 UINT32
fn gt_le(v : Int32) -> Bytes {
  Bytes::from_array([
    (v & 0xFF).to_byte(),
    ((v >> 8) & 0xFF).to_byte(),
    ((v >> 16) & 0xFF).to_byte(),
    ((v >> 24) & 0xFF).to_byte(),
  ])
}

///|
/// UMF 媒体描述一条（Table 16）：160 字节 = 2 长 + 2 轨信息 + 2 序号 + 2 保留 + 4 场数 + 4 保留 + 4 mark in + 4 mark out + 88 名 + 4 类型 + 4 采样率 + 4 样本大小 + 4 保留 + 32 规格
fn gt_umf_media(
  kind : Char,
  num : Char,
  track_type : Int32,
  rate : Int32,
  size : Int32,
  name : String,
) -> Bytes {
  let name_bytes = gt_str(name)
  let n = Bytes::makei(88, fn(i) {
    if i + 1 < name_bytes.length() {
      name_bytes[i]
    } else {
      0
    }
  })
  let le16 = fn(v : Int32) { gt_le(v)[0:2].to_owned() }
  // gxf_tracks2 勘误：轨信息按规范 Table 15「A0 encoded as 0x4130」是 UINT16 小端 → 流里先是类型内序号、再是类型字母（实样 30 41）；
  // G 夹具写成了字母在前（41 30），按实样改正
  le16(160) +
  Bytes::from_array([num.to_int().to_byte(), kind.to_int().to_byte()]) +
  le16(0) +
  le16(0) +
  gt_le(100) +
  gt_le(0) +
  gt_le(0) +
  gt_le(100) +
  n +
  gt_le(track_type) +
  gt_le(rate) +
  gt_le(size) +
  gt_le(0) +
  gt_le(0) +
  gt_le(0) +
  gt_le(0) +
  gt_le(0) +
  gt_le(0) +
  gt_le(0) +
  gt_le(0) +
  gt_le(0)
}

///|
/// UMF 载荷（§7.3.2）：preamble（Table 12：首末包标志 3 + 32 位大端载荷长）+ 载荷描述（Table 13，小端）+ 轨描述（Table 15）+ 媒体描述
fn gt_umf(
  version : Int32,
  tracks : Array[(Char, Char)],
  medias : Array[Bytes],
) -> Bytes {
  let mut td_full = b""
  // gxf_tracks2 勘误：同 gt_umf_media，轨信息流序是「类型内序号、类型字母」
  for t in tracks {
    td_full = td_full +
      Bytes::from_array([t.1.to_int().to_byte(), t.0.to_int().to_byte()]) +
      gt_le(1)[0:2].to_owned()
  }
  let md = gt_join(medias)
  let ud_off = 48 + td_full.length() + md.length()
  let desc = gt_le(48 + td_full.length() + md.length()) +
    gt_le(version) +
    gt_le(tracks.length()) +
    gt_le(48) +
    gt_le(td_full.length()) +
    gt_le(medias.length()) +
    gt_le(48 + td_full.length()) +
    gt_le(md.length()) +
    gt_le(ud_off) +
    gt_le(0) +
    gt_le(0) +
    gt_le(0)
  let payload = desc + td_full + md
  b"\x03" + gt_u32(payload.length()) + payload
}

///|
/// 媒体包（§7.4.2.1 Table 18）：类型 / 轨号 / 32 位场号 / 场信息 4 / 32 位时间线场号 / flags / 保留 + 少量占位载荷
fn gt_media(
  mt : Int32,
  number : Int32,
  field : Int32,
  info : Bytes,
  payload : Int32,
) -> Bytes raise {
  if info.length() != 4 {
    fail("info 须 4 字节")
  }
  let mut body = Bytes::from_array([mt.to_byte(), number.to_byte()]) +
    gt_u32(field) +
    info +
    gt_u32(field) +
    b"\x01\x00"
  let mut k = 0
  while k < payload {
    body = body + b"\x00"
    k = k + 1
  }
  gt_pkt(0xBF, body)
}

///|
/// 三轨合成样（依据：Table 5 类型 12 / 10 / 8；Table 6 标签 0x4C 名、0x4F MPEG 串、0x50 帧率 6 = 25 fps、0x51 行数 2 = 625、0x52 场数 2 = 隔行；
/// Table 10 时间码辅助 8 字节；Table 4 材料 0x41 首场 / 0x42 末场 / 0x43 / 0x44；Table 13/15/16 UMF）
fn gt_sample() -> Bytes raise {
  let material = gt_tag(0x40, gt_str("clip.gxf")) +
    gt_tag(0x41, gt_u32(0)) +
    // 末场（不含）= 6：三帧 × 隔行 2 场，与媒体包覆盖一致（时长只在覆盖被证时给）
    gt_tag(0x42, gt_u32(6)) +
    gt_tag(0x43, gt_u32(0)) +
    gt_tag(0x44, gt_u32(6))
  let video = gt_track(
    12,
    0,
    gt_tag(0x4C, gt_str("ES.M0")) +
    gt_tag(
      0x4F,
      gt_str("Ver 1\nBr 4000000.000000\nIpg 1\nnl16 36\nCf 1\nPix 0\n"),
    ) +
    gt_tag(0x4E, gt_u32(0)) +
    gt_tag(0x50, gt_i32(6)) +
    gt_tag(0x51, gt_i32(2)) +
    gt_tag(0x52, gt_i32(2)),
  )
  let audio = gt_track(
    10,
    1,
    gt_tag(0x4C, gt_str("ES.A0")) +
    gt_tag(0x4D, b"\x00\x00\x00\x00\x00\x00\x00\x00") +
    gt_tag(0x50, gt_i32(-2)) +
    gt_tag(0x51, gt_i32(-2)) +
    gt_tag(0x52, gt_i32(-2)),
  )
  // Table 10：帧字节 = 十位×20 + 个位×2（19 帧 = 38 = 0x26）、秒 / 分 / 时 = 十位×10 + 个位的数值（59 / 34 / 23 = 3B / 22 / 17）
  let tc = gt_track(
    8,
    2,
    gt_tag(0x4C, gt_str("ES.T0")) +
    gt_tag(0x4D, Bytes::from_array([0x26, 0x3B, 0x22, 0x17, 0, 0, 0, 0])) +
    gt_tag(0x50, gt_i32(6)) +
    gt_tag(0x51, gt_i32(2)) +
    gt_tag(0x52, gt_i32(2)),
  )
  let map = gt_pkt(0xBC, gt_map(material, [video, audio, tc]))
  let umf = gt_pkt(
    0xFD,
    gt_umf(3, [('M', '0'), ('A', '0'), ('T', '0')], [
      gt_umf_media('M', '0', 4, 50, 4000000, "ES.M0"),
      gt_umf_media('A', '0', 2, 48000, 16, "ES.A0"),
      gt_umf_media('T', '0', 3, 50, 8, "ES.T0"),
    ]),
  )
  // 视频帧编码：偶数场号 0 / 2 / 4；MPEG 场信息字节 1–3 = 图长 16；音频两包（32768 样本有效：0..32768 = 0x8000）
  let m = gt_media(12, 0, 0, b"\x0e\x00\x00\x10", 0) +
    gt_media(12, 0, 2, b"\x0e\x00\x00\x10", 0) +
    gt_media(12, 0, 4, b"\x0e\x00\x00\x10", 0) +
    gt_media(10, 1, 0, b"\x00\x00\x80\x00", 0) +
    gt_media(10, 1, 35, b"\x00\x00\x80\x00", 0)
  let reserved = gt_pkt(0xFA, b"")
  let eos = gt_pkt(0xFB, b"")
  map + umf + m + reserved + eos
}

///|
async fn gt_probe(data : Bytes) -> @moodiainfo.Report {
  @moodiainfo.probe(@moodiainfo.memory_reader(data))
}

///|
fn gt_tags(r : @moodiainfo.Report) -> Array[String] {
  let out : Array[String] = []
  for t in r.tags {
    out.push(t.key + "=" + t.value)
  }
  out
}

///|
fn gt_tag_value(r : @moodiainfo.Report, key : String) -> String raise {
  for t in r.tags {
    if t.key == key {
      return t.value
    }
  }
  fail("无标签 " + key)
}

///|
fn gt_video(r : @moodiainfo.Report, i : Int32) -> @moodiainfo.VideoTrack raise {
  guard r.tracks[i] is @moodiainfo.Track::Video(v) else {
    fail("轨 \{i} 不是视频")
  }
  v
}

///|
fn gt_audio(r : @moodiainfo.Report, i : Int32) -> @moodiainfo.AudioTrack raise {
  guard r.tracks[i] is @moodiainfo.Track::Audio(a) else {
    fail("轨 \{i} 不是音频")
  }
  a
}

///|
async test "GXF 三轨：视频 0 MPEG-2 625（25 fps 隔行、nl16 36 → 576 行、Br 4 Mbps、3 帧 = 3/25 s）、音频 1 PCM 16（单声道 48 kHz 16 位）、时间码 2 起始 01:02:03:04；容器时长 100 场 = 2 s" {
  let r = gt_probe(gt_sample())
  assert_eq(r.container, Gxf)
  assert_eq(r.tracks.length(), 3)
  let v = gt_video(r, 0)
  assert_eq(v.id, 0)
  assert_eq(v.codec, Some("mpeg2video"))
  assert_eq(v.codec_id, Some("media_type 12"))
  assert_eq(v.title, Some("ES.M0"))
  assert_eq(v.width, 0)
  assert_eq(v.height, 576)
  assert_eq(v.frame_rate, Some({ num: 25L, den: 1L, }))
  assert_eq(v.interlaced, Some(true))
  assert_eq(v.chroma_subsampling, Some(Yuv420))
  assert_eq(v.bitrate, Some(4000000L))
  guard v.duration is Some(d) else { fail("视频无时长") }
  assert_eq(d.seconds(), Some({ num: 3L, den: 25L, }))
  assert_eq(v.static_hdr, None)
  let a = gt_audio(r, 1)
  assert_eq(a.id, 1)
  assert_eq(a.codec, Some("pcm_s16le"))
  assert_eq(a.channels, Some(1))
  assert_eq(a.sample_rate, Some(48000))
  assert_eq(a.bit_depth, Some(16))
  // 源时长 = UMF 媒体描述 mark in→out（100 场）按材料场钟（50 场 / 秒）换算；PCM 码率 = 48000 × 1 × 16
  assert_eq(a.duration, Some({ units: 100, timescale: 50, }))
  assert_eq(a.bitrate, Some(768000L))
  // 1.4：GXF 时间码轨按 timecode 报（此前误归 data）
  guard r.tracks[2] is @moodiainfo.Track::Timecode(tc) else {
    fail("轨 2 不是 timecode")
  }
  assert_eq(tc.start_frame, None)
  assert_eq(tc.timescale, None)
  // JSON 的 kind 值随之为 timecode（此前是 data）；不再有 handler 键
  let tj = r.to_json_string(indent=0)
  assert_true(tj.contains("\"kind\":\"timecode\""), msg=tj)
  assert_false(tj.contains("GXF time code track"), msg=tj)
  assert_eq(tc.id, 2)
  assert_eq(tc.codec, Some("timecode"))
  assert_eq(tc.codec_id, Some("media_type 8"))
  guard r.duration is Some(d) else { fail("无容器时长") }
  assert_eq(d.seconds(), Some({ num: 3L, den: 25L, }))
  let tags = gt_tags(r)
  assert_true(
    tags.contains(
      "track_0=media_type 12, packets 3, first_field 0, last_field 4, lines_code 2, picture_len 16",
    ),
    msg=tags.join(";"),
  )
  assert_true(
    tags.contains(
      "track_1=media_type 10, packets 2, first_field 0, last_field 35, valid_samples 0..32768",
    ),
    msg=tags.join(";"),
  )
  assert_true(
    tags.contains("track_2=media_type 8, packets 0"),
    msg=tags.join(";"),
  )
  assert_true(tags.contains("timecode_2_start=23:34:59:19"), msg=tags.join(";"))
  assert_true(tags.contains("timecode_2_packets=0"), msg=tags.join(";"))
  assert_true(
    tags.contains(
      "material=first_field 0, last_field 6, mark_in 0, mark_out 6, name clip.gxf",
    ),
    msg=tags.join(";"),
  )
  assert_true(
    tags.contains("umf=version 3, tracks 3, segments 3"),
    msg=tags.join(";"),
  )
  assert_eq(
    gt_tag_value(r, "packet_scan"),
    "map 1, flt 0, umf 1, media 5, reserved 1, eos 1, packets 9",
  )
  let j = r.to_json_string()
  assert_true(j.contains("\"schema_version\": \"1.6\""), msg=j)
  assert_true(j.contains("\"kind\": \"gxf\""), msg=j)
  assert_true(j.contains("\"codec\": \"pcm_s16le\""), msg=j)
}

///|
async test "GXF 尾截断：map 声明超文件 → 不读、不出轨、packet_scan 含 truncated；EOS 不算见到" {
  let whole = gt_sample()
  // 只把 map 包头里的包长改成 0x10000（声明超文件；map 前缀内容完整，sniff 仍认 GXF）
  let map_total = (whole[6].to_int() << 24) |
    (whole[7].to_int() << 16) |
    (whole[8].to_int() << 8) |
    whole[9].to_int()
  let cut = gt_patch(whole[0:map_total].to_owned(), [
      (6, 0x00),
      (7, 0x01),
      (8, 0x00),
      (9, 0x00),
    ]) +
    gt_pkt(0xFB, b"")
  let r = gt_probe(cut)
  assert_eq(r.container, Gxf)
  assert_eq(r.tracks.length(), 0)
  let scan = gt_tag_value(r, "packet_scan")
  assert_true(scan.contains("truncated"), msg=scan)
  assert_true(scan.contains("eos 0"), msg=scan)
}

///|
async test "GXF 字段越界与坏包：首条轨值长越出段 → map_bad 0 轨；第二条越界 → 首条保留；后续包长非 4 的倍数 → bad_header@偏移、map 轨保留" {
  // 1) 第一条轨的值长越出段：整段坏，0 轨（sniff 只核两段的声明边界，不核条目，所以仍认 GXF）
  let whole = gt_sample()
  let map_total = (whole[6].to_int() << 24) |
    (whole[7].to_int() << 16) |
    (whole[8].to_int() << 8) |
    whole[9].to_int()
  let mat_len = (whole[18].to_int() << 8) | whole[19].to_int()
  let t_at = 22 + mat_len
  let bad1 = gt_patch(whole[0:map_total].to_owned(), [
    (t_at + 2, 0xFF),
    (t_at + 3, 0xFF),
  ])
  let r1 = gt_probe(bad1 + gt_pkt(0xFB, b""))
  assert_eq(r1.tracks.length(), 0)
  assert_true(gt_tag_value(r1, "packet_scan").contains("map_bad"))
  // 2) 第二条轨的值长越出段：首条视频轨保留，后面的不写（t_at 是条目起点；首条值长在 t_at + 2..3，第二条起于 t_at + 4 + 值长）
  let vl1 = (whole[t_at + 2].to_int() << 8) | whole[t_at + 3].to_int()
  let second = t_at + 4 + vl1
  let bad2 = gt_patch(whole[0:map_total].to_owned(), [
    (second + 2, 0xF0),
    (second + 3, 0x00),
  ])
  let r2 = gt_probe(bad2 + gt_pkt(0xFB, b""))
  assert_eq(r2.tracks.length(), 1)
  assert_eq(gt_video(r2, 0).id, 0)
  assert_true(gt_tag_value(r2, "packet_scan").contains("map_bad"))
  // 3) map 后先放一个合法的保留类型包（sniff 只核 map 后第一包的头，FA 照认），再来一个包长 0x13 的媒体包 → bad_header@偏移；map 的 3 条轨保留
  let media = gt_patch(gt_media(12, 0, 0, b"\x0e\x00\x00\x10", 0), [(9, 0x13)])
  let keep = gt_pkt(0xFA, b"")
  let bad_at = map_total + keep.length()
  let r3 = gt_probe(
    whole[0:map_total].to_owned() + keep + media + gt_pkt(0xFB, b""),
  )
  assert_eq(r3.tracks.length(), 3)
  assert_true(
    gt_tag_value(r3, "packet_scan").contains("bad_header@" + bad_at.to_string()),
    msg=gt_tag_value(r3, "packet_scan"),
  )
  assert_true(gt_tag_value(r3, "packet_scan").contains("eos 0"))
}

///|
async test "GXF UMF 版本非 3：记版本、不取其媒体描述 → 音频采样率留空；轨仍从 map 出" {
  let whole = gt_sample()
  let map_total = (whole[6].to_int() << 24) |
    (whole[7].to_int() << 16) |
    (whole[8].to_int() << 8) |
    whole[9].to_int()
  let umf_at = map_total
  let umf_len = (whole[umf_at + 6].to_int() << 24) |
    (whole[umf_at + 7].to_int() << 16) |
    (whole[umf_at + 8].to_int() << 8) |
    whole[umf_at + 9].to_int()
  let umf = gt_patch(whole[umf_at:umf_at + umf_len].to_owned(), [(25, 0x04)])
  let r = gt_probe(
    whole[0:umf_at].to_owned() + umf + whole[umf_at + umf_len:].to_owned(),
  )
  assert_eq(r.tracks.length(), 3)
  assert_eq(gt_audio(r, 1).sample_rate, None)
  assert_true(
    gt_tags(r).contains("umf=version 4, tracks 3, segments 3"),
    msg=gt_tags(r).join(";"),
  )
}

///|
async test "GXF 保留媒体类型不出轨（19 记 reserved_track）、媒体包错轨 / 类型不符记 media_unknown_track" {
  // 逐行（0x52 = 1）一帧：末场 1 与媒体包场号 0 + 1 对上；但流里有杂包（见下），时长留空
  let material = gt_tag(0x41, gt_u32(0)) + gt_tag(0x42, gt_u32(1))
  let video = gt_track(12, 0, gt_tag(0x50, gt_i32(6)) + gt_tag(0x52, gt_i32(1)))
  let reserved_track = gt_track(19, 1, gt_tag(0x4C, gt_str("RS")))
  let map = gt_pkt(0xBC, gt_map(material, [video, reserved_track]))
  let m = gt_media(12, 0, 0, b"\x0e\x00\x00\x10", 0) +
    gt_media(12, 7, 2, b"\x0e\x00\x00\x10", 0) +
    gt_media(10, 0, 4, b"\x00\x00\x80\x00", 0)
  let r = gt_probe(map + m + gt_pkt(0xFB, b""))
  assert_eq(r.tracks.length(), 1)
  assert_eq(gt_video(r, 0).interlaced, Some(false))
  // gxf_tracks2：这条流里有两个 map 未描述 / 类型不符的媒体包（下面的 media_unknown_track 2）——覆盖再齐也不是整条材料的完整描述，
  // 时长按原需求留空；旧断言「guard … fail("无时长") / 1/25 s」是 G 口径，按原需求改（DEVIATION §1）；无杂包的 1/25 s 正例在 gxf_tracks2_test
  assert_eq((gt_video(r, 0).duration, r.duration), (None, None))
  let tags = gt_tags(r)
  assert_true(
    tags.contains("reserved_track_1=media_type 19"),
    msg=tags.join(";"),
  )
  assert_true(
    tags.contains(
      "track_0=media_type 12, packets 1, first_field 0, last_field 0, lines_code -, picture_len 16",
    ),
    msg=tags.join(";"),
  )
  assert_true(
    gt_tag_value(r, "packet_scan").contains("media_unknown_track 2"),
    msg=gt_tags(r).join(";"),
  )
}

///|
async test "GXF 轨号重复只留首条（track_dup）；没有视频轨时容器时长留空" {
  let material = gt_tag(0x41, gt_u32(0)) + gt_tag(0x42, gt_u32(50))
  let a1 = gt_track(10, 0, gt_tag(0x4C, gt_str("first")))
  let a2 = gt_track(10, 0, gt_tag(0x4C, gt_str("second")))
  let map = gt_pkt(0xBC, gt_map(material, [a1, a2]))
  let r = gt_probe(map + gt_pkt(0xFB, b""))
  assert_eq(r.tracks.length(), 1)
  assert_eq(gt_audio(r, 0).title, Some("first"))
  assert_true(gt_tag_value(r, "packet_scan").contains("track_dup"))
  assert_eq(r.duration, None)
}

///|
/// 计数的 Reader：记录每次请求与实回；可设定从某处起短读 / I/O 错误
struct GtCounting {
  data : Bytes
  mut calls : Int32
  mut requested : Int64
  mut served : Int64
  /// 超过 32 字节的请求次数（只允许头窗那一次）
  mut over32 : Int32
  short_from : Int64
  fail_from : Int64
}

///|
fn GtCounting::serve(self : GtCounting, at : Int64, len : Int32) -> Bytes {
  let end = at + len.to_int64()
  let clipped = if end > self.data.length().to_int64() {
    self.data.length().to_int64()
  } else {
    end
  }
  let mut n = clipped - at
  if self.short_from >= 0L && at >= self.short_from {
    n = n / 2L
  }
  if n < 0L {
    n = 0L
  }
  self.calls = self.calls + 1
  if len > 32 {
    self.over32 = self.over32 + 1
  }
  self.requested = self.requested + len.to_int64()
  self.served = self.served + n
  self.data[at.to_int():(at + n).to_int()].to_owned()
}

///|
impl @moodiainfo.Reader for GtCounting with fn length(self : GtCounting) -> Int64 raise @moodiainfo.ReaderError {
  self.data.length().to_int64()
}

///|
impl @moodiainfo.Reader for GtCounting with fn read(
  self : GtCounting,
  at~ : Int64,
  len~ : Int32,
) -> Bytes raise @moodiainfo.ReaderError {
  if self.fail_from >= 0L && at >= self.fail_from {
    raise @moodiainfo.ReaderError::Io(source="gt fixture: io error")
  }
  self.serve(at, len)
}

///|
async test "GXF 请求实回与上限：头窗外只按 16 字节包头 / 16 字节 preamble / map 与 UMF 整包各一次读，总读量 ≤ 头窗 + 32×包数 + map + UMF" {
  // 把三轨样扩成 64 帧视频 + 媒体包，使包头读超出 512 字节头窗
  let whole = gt_sample()
  let map_total = (whole[6].to_int() << 24) |
    (whole[7].to_int() << 16) |
    (whole[8].to_int() << 8) |
    whole[9].to_int()
  let umf_at = map_total
  let umf_len = (whole[umf_at + 6].to_int() << 24) |
    (whole[umf_at + 7].to_int() << 16) |
    (whole[umf_at + 8].to_int() << 8) |
    whole[umf_at + 9].to_int()
  let mut extra = b""
  let mut k = 0
  while k < 64 {
    extra = extra + gt_media(12, 0, 6 + 2 * k, b"\x0e\x00\x00\x10", 0)
    k = k + 1
  }
  let big = whole[0:umf_at + umf_len].to_owned() + extra + gt_pkt(0xFB, b"")
  let rd = GtCounting::{
    data: big,
    calls: 0,
    requested: 0L,
    served: 0L,
    over32: 0,
    short_from: -1L,
    fail_from: -1L,
  }
  let r = @moodiainfo.probe(rd)
  let packets = 2 + 64 + 1
  assert_eq(r.tracks.length(), 3)
  // 64 帧媒体包远超材料末场 6：覆盖对不上 → 时长留空（不把已读前缀当时长）
  assert_eq(gt_video(r, 0).duration, None)
  assert_eq(r.duration, None)
  // probe 先读 16 + 头窗 512；UMF 整包（564）超出头窗另读一次；之后每个包只读 16 字节包头，媒体包再读 16 字节 preamble（每包 ≤ 32）
  let bound = 16L + 512L + umf_len.to_int64() + 32L * packets.to_int64()
  assert_true(rd.requested <= bound, msg="requested \{rd.requested} > \{bound}")
  assert_eq(rd.served, rd.requested)
  assert_eq(
    rd.over32,
    2,
    msg="超过 32 字节的请求 \{rd.over32} 次（应恰 2：头窗 + UMF）",
  )
}

///|
async test "GXF 短读与 I/O 错误：头窗外短读 → truncated、轨保留已证部分；I/O 错误原样透传" {
  let whole = gt_sample()
  let map_total = (whole[6].to_int() << 24) |
    (whole[7].to_int() << 16) |
    (whole[8].to_int() << 8) |
    whole[9].to_int()
  let umf_at = map_total
  let umf_len = (whole[umf_at + 6].to_int() << 24) |
    (whole[umf_at + 7].to_int() << 16) |
    (whole[umf_at + 8].to_int() << 8) |
    whole[umf_at + 9].to_int()
  let mut extra = b""
  let mut k = 0
  while k < 40 {
    extra = extra + gt_media(12, 0, 6 + 2 * k, b"\x0e\x00\x00\x10", 0)
    k = k + 1
  }
  let big = whole[0:umf_at + umf_len].to_owned() + extra + gt_pkt(0xFB, b"")
  let rd = GtCounting::{
    data: big,
    calls: 0,
    requested: 0L,
    served: 0L,
    over32: 0,
    short_from: 600L,
    fail_from: -1L,
  }
  let r = @moodiainfo.probe(rd)
  assert_eq(r.tracks.length(), 3)
  assert_true(
    gt_tag_value(r, "packet_scan").contains("truncated"),
    msg=gt_tags(r).join(";"),
  )
  let bad = GtCounting::{
    data: big,
    calls: 0,
    requested: 0L,
    served: 0L,
    over32: 0,
    short_from: -1L,
    fail_from: 600L,
  }
  let mut threw = false
  try {
    let _ = @moodiainfo.probe(bad)
  } catch {
    _ => threw = true
  }
  assert_true(threw)
}

///|
/// 一条视频轨（MPEG-2 625，0x50 = 6、0x52 = 2）+ 指定材料首末场 + 指定场号的媒体包，可选去掉 EOS
fn gt_video_clip(
  first : Int32,
  last : Int32,
  fields : Array[Int32],
  eos : Bool,
) -> Bytes raise {
  let material = gt_tag(0x41, gt_u32(first)) + gt_tag(0x42, gt_u32(last))
  let video = gt_track(12, 0, gt_tag(0x50, gt_i32(6)) + gt_tag(0x52, gt_i32(2)))
  let map = gt_pkt(0xBC, gt_map(material, [video]))
  let mut m = b""
  for f in fields {
    m = m + gt_media(12, 0, f, b"\x0e\x00\x00\x10", 0)
  }
  map + m + (if eos { gt_pkt(0xFB, b"") } else { b"" })
}

///|
async test "GXF 时长只在可证时给：覆盖对上（首场 0 末场 6 = 3 帧 / 首场 10 末场 16 = 3 帧）→ 3/25 s；稀疏、漏场、倒退、无 EOS、未知每帧场数、多视频轨、截断、上限 → 轨与容器时长都留空" {
  // 对上：3 帧
  let ok1 = gt_probe(gt_video_clip(0, 6, [0, 2, 4], true))
  assert_eq(
    gt_video(ok1, 0).duration.unwrap().seconds(),
    Some({ num: 3L, den: 25L, }),
  )
  assert_eq(ok1.duration.unwrap().seconds(), Some({ num: 3L, den: 25L, }))
  // 对上：首场非零
  let ok2 = gt_probe(gt_video_clip(10, 16, [10, 12, 14], true))
  assert_eq(
    gt_video(ok2, 0).duration.unwrap().seconds(),
    Some({ num: 3L, den: 25L, }),
  )
  assert_eq(ok2.duration.unwrap().seconds(), Some({ num: 3L, den: 25L, }))
  // 稀疏：材料末场 100，只给了 3 帧
  let sparse = gt_probe(gt_video_clip(0, 100, [0, 2, 4], true))
  assert_eq((gt_video(sparse, 0).duration, sparse.duration), (None, None))
  // 漏场：0 / 2 / 6（缺 4）
  let gap = gt_probe(gt_video_clip(0, 8, [0, 2, 6], true))
  assert_eq((gt_video(gap, 0).duration, gap.duration), (None, None))
  assert_true(
    gt_tags(gap).exists(fn(t) { t.contains("gaps 1") }),
    msg=gt_tags(gap).join(";"),
  )
  // 倒退：0 / 4 / 2
  let back = gt_probe(gt_video_clip(0, 6, [0, 4, 2], true))
  assert_eq((gt_video(back, 0).duration, back.duration), (None, None))
  assert_true(
    gt_tags(back).exists(fn(t) { t.contains("order_bad") }),
    msg=gt_tags(back).join(";"),
  )
  // 首场对不上：材料首场 2，媒体从 0 起
  let mis = gt_probe(gt_video_clip(2, 8, [0, 2, 4], true))
  assert_eq((gt_video(mis, 0).duration, mis.duration), (None, None))
  // 无 EOS：已读前缀不是完整时长
  let noeos = gt_probe(gt_video_clip(0, 6, [0, 2, 4], false))
  assert_eq((gt_video(noeos, 0).duration, noeos.duration), (None, None))
  // 未知每帧场数（没有 0x52）
  let material = gt_tag(0x41, gt_u32(0)) + gt_tag(0x42, gt_u32(6))
  let video = gt_track(12, 0, gt_tag(0x50, gt_i32(6)))
  let unk = gt_probe(
    gt_pkt(0xBC, gt_map(material, [video])) +
    gt_media(12, 0, 0, b"\x0e\x00\x00\x10", 0) +
    gt_media(12, 0, 2, b"\x0e\x00\x00\x10", 0) +
    gt_media(12, 0, 4, b"\x0e\x00\x00\x10", 0) +
    gt_pkt(0xFB, b""),
  )
  assert_eq((gt_video(unk, 0).duration, unk.duration), (None, None))
  assert_true(
    gt_tags(unk).exists(fn(t) { t.contains("step_unknown") }),
    msg=gt_tags(unk).join(";"),
  )
  // 多视频时钟：两条视频轨各自覆盖对上也不给（不按第一条猜）
  let two = gt_probe(
    gt_pkt(
      0xBC,
      gt_map(material, [
        gt_track(12, 0, gt_tag(0x50, gt_i32(6)) + gt_tag(0x52, gt_i32(2))),
        gt_track(12, 1, gt_tag(0x50, gt_i32(6)) + gt_tag(0x52, gt_i32(2))),
      ]),
    ) +
    gt_media(12, 0, 0, b"\x0e\x00\x00\x10", 0) +
    gt_media(12, 0, 2, b"\x0e\x00\x00\x10", 0) +
    gt_media(12, 0, 4, b"\x0e\x00\x00\x10", 0) +
    gt_pkt(0xFB, b""),
  )
  assert_eq(two.tracks.length(), 2)
  assert_eq(
    (gt_video(two, 0).duration, gt_video(two, 1).duration, two.duration),
    (None, None, None),
  )
  // 截断：map 声明超文件 → 不完整 → 无时长
  let whole = gt_video_clip(0, 6, [0, 2, 4], true)
  let cut = gt_patch(whole[0:60].to_owned(), [(7, 0x01)]) + gt_pkt(0xFB, b"")
  let tr = gt_probe(cut)
  assert_eq((tr.tracks.length(), tr.duration), (0, None))
}

///|
async test "GXF 轨描述有效性三例：零长描述 → 拒（empty_track 1、零轨）；显式空名（0x4C 首字节 00，0x4D / 0x4F 先后两种顺序）→ 轨保留、名空、辅助与版本一律不采用；缺名但有 0x50 → 帧率可证、名空" {
  // 1) 零长描述：证不出有效轨
  let material = gt_tag(0x41, gt_u32(0)) + gt_tag(0x42, gt_u32(6))
  let zero = gt_probe(
    gt_pkt(0xBC, gt_map(material, [gt_track(12, 0, b"")])) + gt_pkt(0xFB, b""),
  )
  assert_eq(zero.tracks.length(), 0)
  assert_eq(
    gt_tag_value(zero, "packet_scan"),
    "map 1, flt 0, umf 0, media 0, reserved 0, eos 1, packets 2, empty_track 1",
  )
  // 2a) 空名在前，0x4F（Br）在后：不采用
  let null_first = gt_probe(
    gt_pkt(
      0xBC,
      gt_map(material, [
        gt_track(
          12,
          0,
          gt_tag(0x4C, b"\x00") +
          gt_tag(0x4F, gt_str("Br 4000000.000000\nnl16 36\nCf 1\n")) +
          gt_tag(0x50, gt_i32(6)),
        ),
      ]),
    ) +
    gt_pkt(0xFB, b""),
  )
  assert_eq(null_first.tracks.length(), 1)
  let v1 = gt_video(null_first, 0)
  assert_eq(
    (v1.title, v1.bitrate, v1.height, v1.chroma_subsampling, v1.frame_rate),
    (None, None, 0, None, Some({ num: 25L, den: 1L, })),
  )
  assert_true(
    gt_tags(null_first).exists(fn(t) { t.contains("null_name") }),
    msg=gt_tags(null_first).join(";"),
  )
  // 2b) 0x4D（时间码辅助）在前，空名在后：同样不采用
  let null_last = gt_probe(
    gt_pkt(
      0xBC,
      gt_map(material, [
        gt_track(
          8,
          2,
          gt_tag(0x4D, Bytes::from_array([0x26, 0x3B, 0x22, 0x17, 0, 0, 0, 0])) +
          gt_tag(0x4C, b"\x00"),
        ),
      ]),
    ) +
    gt_pkt(0xFB, b""),
  )
  assert_eq(null_last.tracks.length(), 1)
  // 1.4：GXF 时间码轨按 timecode 报（此前误归 data）
  guard null_last.tracks[0] is @moodiainfo.Track::Timecode(d) else {
    fail("应为 timecode")
  }
  assert_eq(d.title, None)
  assert_false(
    gt_tags(null_last).exists(fn(t) { t.has_prefix("timecode_2_start") }),
    msg=gt_tags(null_last).join(";"),
  )
  // 3) 缺名但有 0x50：帧率可证，名空
  let no_name = gt_probe(
    gt_pkt(0xBC, gt_map(material, [gt_track(12, 0, gt_tag(0x50, gt_i32(6)))])) +
    gt_pkt(0xFB, b""),
  )
  assert_eq(no_name.tracks.length(), 1)
  assert_eq(
    (gt_video(no_name, 0).title, gt_video(no_name, 0).frame_rate),
    (None, Some({ num: 25L, den: 1L, })),
  )
}

///|
async test "GXF 辅助信息类型（1060–1072）：MPEG 视频只认 0x4F、其它只认 0x4D；错类型不采用并记 aux_wrong_type；两种同现记 aux_conflict（仍采用类型相符的那种）" {
  let material = gt_tag(0x41, gt_u32(0)) + gt_tag(0x42, gt_u32(6))
  // MPEG 视频带 0x4D（时间码样的 8 字节）：不采用
  let wrong = gt_probe(
    gt_pkt(
      0xBC,
      gt_map(material, [
        gt_track(
          12,
          0,
          gt_tag(0x4C, gt_str("ES.M0")) +
          gt_tag(0x4D, Bytes::from_array([0x26, 0x3B, 0x22, 0x17, 0, 0, 0, 0])),
        ),
      ]),
    ) +
    gt_pkt(0xFB, b""),
  )
  assert_eq(wrong.tracks.length(), 1)
  assert_eq(
    gt_tags(wrong).exists(fn(t) { t.contains("aux_wrong_type") }),
    true,
    msg=gt_tags(wrong).join(";"),
  )
  assert_false(
    gt_tags(wrong).exists(fn(t) { t.has_prefix("timecode_") }),
    msg=gt_tags(wrong).join(";"),
  )
  // 音频带 0x4F：不采用
  let awrong = gt_probe(
    gt_pkt(
      0xBC,
      gt_map(material, [
        gt_track(
          10,
          1,
          gt_tag(0x4C, gt_str("ES.A0")) + gt_tag(0x4F, gt_str("Br 5\n")),
        ),
      ]),
    ) +
    gt_pkt(0xFB, b""),
  )
  assert_true(
    gt_tags(awrong).exists(fn(t) { t.contains("aux_wrong_type") }),
    msg=gt_tags(awrong).join(";"),
  )
  // 视频两种同现：记冲突，0x4F 的 Br 仍采用
  let both = gt_probe(
    gt_pkt(
      0xBC,
      gt_map(material, [
        gt_track(
          12,
          0,
          gt_tag(0x4C, gt_str("ES.M0")) +
          gt_tag(0x4D, b"\x00\x00\x00\x00\x00\x00\x00\x00") +
          gt_tag(0x4F, gt_str("Br 4000000.000000\n")),
        ),
      ]),
    ) +
    gt_pkt(0xFB, b""),
  )
  assert_eq(gt_video(both, 0).bitrate, Some(4000000L))
  assert_true(
    gt_tags(both).exists(fn(t) { t.contains("aux_conflict") }),
    msg=gt_tags(both).join(";"),
  )
  assert_false(
    gt_tags(both).exists(fn(t) { t.contains("aux_wrong_type") }),
    msg=gt_tags(both).join(";"),
  )
}

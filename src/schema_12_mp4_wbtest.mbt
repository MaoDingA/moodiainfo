///|
// schema_12_mp4_wbtest.mbt — schema 1.2 的 ISO BMFF 容器层事实（白盒）：tkhd flags → default、alternate_group、
// 轨载荷字节 → stream_size、esds 的 OTI+AOT → codec_id `mp4a-40-N`、容器级四个尺寸；覆盖 Some 真实值、
// 缺证省略键（不写 null）与边界（flags 只有 enabled、alternate_group 0、非 AAC 条目、截断文件、分片文件）。
// 夹具：自建最小 ISO 文件（ftyp + moov(mvhd + trak…) + mdat [+ free]），样本表真实可解（stsc / stts / stsz / stco）。

///|
/// 一条 ISO 轨：tkhd（ver 0；flags 原值、alternate_group 原值）+ mdia（mdhd / hdlr / minf(stbl)）。
/// stbl：stsd 恰一条目、stsc 恰一输入（一块、sample_count 个样本、描述 1）、stts 由调用方给、stsz 统一尺寸、stco 恰一块偏移。
fn r12_trak(
  id : Int32,
  flags~ : Int32,
  alt_group~ : Int32,
  handler~ : Bytes,
  timescale~ : Int32,
  duration~ : Int32,
  entry~ : Bytes,
  stts~ : Bytes,
  sample_size~ : Int32,
  sample_count~ : Int32,
  chunk_offset~ : Int32,
) -> Bytes {
  let stbl = fw_box(
    b"stbl",
    fw_box(b"stsd", fw_zeros(4) + fw_be32(1) + entry) +
    fw_box(
      b"stsc",
      fw_zeros(4) + fw_be32(1) + fw_be32(1) + fw_be32(sample_count) + fw_be32(1),
    ) +
    stts +
    fw_box(b"stsz", fw_zeros(4) + fw_be32(sample_size) + fw_be32(sample_count)) +
    fw_box(b"stco", fw_zeros(4) + fw_be32(1) + fw_be32(chunk_offset)),
  )
  // tkhd v0 体 84 字节：ver/flags 4、creation 4、modification 4、track_ID 4、reserved 4、duration 4、
  // reserved[2] 8、layer 2、alternate_group 2、volume 2（1.0 = 0x0100）、reserved 2、matrix 36、width / height 8
  fw_box(
    b"trak",
    fw_box(
      b"tkhd",
      fw_be32(flags) +
      fw_zeros(8) +
      fw_be32(id) +
      fw_zeros(4) +
      fw_be32(2000) +
      fw_zeros(8) +
      fw_zeros(2) +
      fw_be32((alt_group << 16) | 0x0100) +
      fw_zeros(2) +
      fw_zeros(36) +
      fw_zeros(8),
    ) +
    fw_box(
      b"mdia",
      fw_box(
        b"mdhd",
        fw_zeros(4) +
        fw_zeros(8) +
        fw_be32(timescale) +
        fw_be32(duration) +
        fw_be32(0),
      ) +
      fw_box(
        b"hdlr",
        fw_zeros(4) + fw_zeros(4) + handler + fw_zeros(12) + b"\x00",
      ) +
      fw_box(b"minf", stbl),
    ),
  )
}

///|
/// moov：mvhd（v0，时基 1000、时长 2000）+ 各 trak；不带 mvex（非分片）
fn r12_moov(traks : Array[Bytes]) -> Bytes {
  fw_box(
    b"moov",
    fw_box(
      b"mvhd",
      fw_be32(0) + fw_zeros(8) + fw_be32(1000) + fw_be32(2000) + fw_zeros(80),
    ) +
    traks.fold(init=b"", (acc, t) => acc + t),
  )
}

///|
/// 最小非分片 ISO 文件：ftyp + moov（视频轨 id 1 flags 3 / 组 1，音频轨 id 2 flags 1 / 组 0）+ mdat（视频 2 × 16、音频 2 × 4）
/// + 可选尾部 free 盒（16 字节，制造 footer）。音频条目为 mp4a + esds（AAC-LC：oti 0x40、AOT 2）。
fn r12_file(
  video_flags~ : Int32 = 3,
  video_group~ : Int32 = 1,
  audio_flags~ : Int32 = 1,
  audio_group~ : Int32 = 0,
  audio_entry~ : Bytes = fw_box(
    b"mp4a",
    fw_zeros(28) + fw_box(b"esds", esds_body(asc(2, 4, 2))),
  ),
  trailer~ : Bytes = fw_box(b"free", fw_zeros(8)),
) -> Bytes {
  let v_trak = r12_trak(
    1,
    flags=video_flags,
    alt_group=video_group,
    handler=b"vide",
    timescale=1000,
    duration=2000,
    entry=fw_box(b"avc1", fw_zeros(78)),
    stts=cv_stts([(2, 1000)]),
    sample_size=16,
    sample_count=2,
    chunk_offset=0,
  )
  let a_trak = r12_trak(
    2,
    flags=audio_flags,
    alt_group=audio_group,
    handler=b"soun",
    timescale=44100,
    duration=2048,
    entry=audio_entry,
    stts=cv_stts([(2, 1024)]),
    sample_size=4,
    sample_count=2,
    chunk_offset=0,
  )
  let moov_len = r12_moov([v_trak, a_trak]).length()
  let ftyp_len = fw_ftyp().length()
  let v_off = ftyp_len + moov_len + 8
  let a_off = v_off + 32
  let v2 = r12_trak(
    1,
    flags=video_flags,
    alt_group=video_group,
    handler=b"vide",
    timescale=1000,
    duration=2000,
    entry=fw_box(b"avc1", fw_zeros(78)),
    stts=cv_stts([(2, 1000)]),
    sample_size=16,
    sample_count=2,
    chunk_offset=v_off,
  )
  let a2 = r12_trak(
    2,
    flags=audio_flags,
    alt_group=audio_group,
    handler=b"soun",
    timescale=44100,
    duration=2048,
    entry=audio_entry,
    stts=cv_stts([(2, 1024)]),
    sample_size=4,
    sample_count=2,
    chunk_offset=a_off,
  )
  fw_ftyp() +
  r12_moov([v2, a2]) +
  fw_box(b"mdat", fw_zeros(32) + fw_zeros(8)) +
  trailer
}

///|
async fn r12_probe(data : Bytes) -> Report {
  probe(memory_reader(data))
}

///|
/// A1 + A2：tkhd flags（enabled ∧ in_movie）→ default；alternate_group 非 0 才给；JSON 键序在 matrix_default 之后、缺证省略键
async test "1.2 tkhd：flags 3 → default true / 组 1 → alternate_group 1；flags 1 → default false / 组 0 → 省略键" {
  let r = r12_probe(r12_file())
  guard r.tracks[0] is Video(v) else { fail("轨 1 应为视频") }
  guard r.tracks[1] is Audio(a) else { fail("轨 2 应为音频") }
  assert_eq(v.default, Some(true))
  assert_eq(v.alternate_group, Some(1))
  assert_eq(a.default, Some(false))
  assert_eq(a.alternate_group, None)
  let j = r.to_json_string(indent=0)
  assert_true(
    j.contains("\"tier\":null,\"default\":true,\"alternate_group\":1,"),
    msg=j,
  )
  assert_true(j.contains("\"default\":false,\"stream_size\":"), msg=j)
  assert_false(j.contains("\"alternate_group\":0"), msg=j)
  // 边界：flags 0（未启用）→ default false；组仍按原值给
  let r0 = r12_probe(r12_file(video_flags=0, video_group=7))
  guard r0.tracks[0] is Video(v0) else { fail("") }
  assert_eq(v0.default, Some(false))
  assert_eq(v0.alternate_group, Some(7))
}

///|
/// A4：轨载荷字节 = stbl 索引算出的完整样本载荷；与码率同一来源（码率 = 字节 × 8 ÷ 源时长）
async test "1.2 stream_size：视频 2 × 16 = 32、音频 2 × 4 = 8；码率数值不变" {
  let r = r12_probe(r12_file())
  guard r.tracks[0] is Video(v) else { fail("") }
  guard r.tracks[1] is Audio(a) else { fail("") }
  assert_eq(v.stream_size, Some(32L))
  assert_eq(a.stream_size, Some(8L))
  // 码率口径不变（字节 × 8 ÷ 源时长）：视频 32 × 8 ÷ 2 s = 128 bit/s；音频 8 × 8 ÷ (2048 / 44100) s = 1378 bit/s
  assert_eq(v.bitrate, Some(128L))
  assert_eq(a.bitrate, Some(1378L))
  // 截断文件（无尾部 free，切掉 mdat 载荷最后一字节）：音频轨最后一个样本落不到文件内 → 载荷字节缺证（码率同样缺证），不借半截；
  // 视频轨的两个样本仍在载荷内 → 照给（32 / 128）
  let f = r12_file(trailer=b"")
  let cut = f[0:f.length() - 1].to_owned()
  let rc = r12_probe(cut)
  guard rc.tracks[0] is Video(vc) else { fail("") }
  guard rc.tracks[1] is Audio(ac) else { fail("") }
  assert_eq(vc.stream_size, Some(32L))
  assert_eq(vc.bitrate, Some(128L))
  assert_eq(ac.stream_size, None)
  assert_eq(ac.bitrate, None)
}

///|
/// A6：mp4a 条目的 esds 可信且 oti 0x40、AOT 2 → codec_id `mp4a-40-2`；非 AAC 条目（sowt）保持原值
async test "1.2 codec_id：mp4a + esds(oti 0x40, AOT 2) → mp4a-40-2；sowt 条目仍为 sowt" {
  let r = r12_probe(r12_file())
  guard r.tracks[1] is Audio(a) else { fail("") }
  assert_eq(a.codec_id, Some("mp4a-40-2"))
  assert_eq(a.sample_rate, Some(44100))
  assert_eq(a.channels, Some(2))
  let r2 = r12_probe(
    r12_file(
      audio_entry=fw_box(
        b"sowt",
        fw_zeros(28) + fw_box(b"esds", esds_body(asc(2, 4, 2), oti=0x6B)),
      ),
    ),
  )
  guard r2.tracks[1] is Audio(a2) else { fail("") }
  assert_eq(a2.codec_id, Some("sowt"))
}

///|
/// A5：header = 首 mdat 盒起点；data = 唯一 mdat 整盒（含 8 字节头）；footer = 末 mdat 载荷之后（这里 16 字节 free）；
/// stream_size = 文件大小 − 全部 mdat 载荷；顶层四个键在 chapters 之后、缺证省略键
async test "1.2 容器级四尺寸：非分片 + 尾部 free → 四个都有值；截断 → 四个省略键" {
  let f = r12_file()
  let r = r12_probe(f)
  let moov_len = r12_moov([
    r12_trak(
      1,
      flags=3,
      alt_group=1,
      handler=b"vide",
      timescale=1000,
      duration=2000,
      entry=fw_box(b"avc1", fw_zeros(78)),
      stts=cv_stts([(2, 1000)]),
      sample_size=16,
      sample_count=2,
      chunk_offset=0,
    ),
    r12_trak(
      2,
      flags=1,
      alt_group=0,
      handler=b"soun",
      timescale=44100,
      duration=2048,
      entry=fw_box(
        b"mp4a",
        fw_zeros(28) + fw_box(b"esds", esds_body(asc(2, 4, 2))),
      ),
      stts=cv_stts([(2, 1024)]),
      sample_size=4,
      sample_count=2,
      chunk_offset=0,
    ),
  ]).length()
  let header = (fw_ftyp().length() + moov_len).to_int64()
  assert_eq(r.header_size, Some(header))
  assert_eq(r.data_size, Some(48L))
  assert_eq(r.footer_size, Some(16L))
  assert_eq(r.stream_size, Some(f.length().to_int64() - 40L))
  let j = r.to_json_string(indent=0)
  assert_true(
    j.contains(
      "\"chapters\":[],\"header_size\":\{header},\"data_size\":48,\"footer_size\":16,\"stream_size\":",
    ),
    msg=j,
  )
  // 无尾部 free：footer 0 照给（是事实）
  let r_no = r12_probe(r12_file(trailer=b""))
  assert_eq(r_no.footer_size, Some(0L))
  // 截断一字节：顶层走查不恰好到尾 → 四个省略键
  let cut = f[0:f.length() - 1].to_owned()
  let rc = r12_probe(cut)
  assert_eq(rc.header_size, None)
  assert_eq(rc.data_size, None)
  assert_eq(rc.footer_size, None)
  assert_eq(rc.stream_size, None)
  let jc = rc.to_json_string(indent=0)
  assert_false(jc.contains("header_size"), msg=jc)
  assert_false(jc.contains("data_size"), msg=jc)
  assert_false(jc.contains("footer_size"), msg=jc)
  // 顶层 stream_size 紧跟 chapters；轨级的 stream_size 键照常按各自事实给
  assert_false(jc.contains("\"chapters\":[],\"stream_size\""), msg=jc)
  // 1.3：四个尺寸省略键之后只剩容器级 bitrate_mode（本夹具视频 stsz 齐次 cbr、音频 esds 声明 vbr → vbr）
  assert_true(jc.contains("\"chapters\":[],\"bitrate_mode\":\"vbr\"}"), msg=jc)
  assert_true(jc.has_prefix("{\"schema_version\":\"1.7\","), msg=jc)
}

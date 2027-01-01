///|
// av_sampling_joint1（两线集成）：音频 samples（audio_samples1）与视频 sampling（mp4_timing1）
// 同版 0.5 共存的黑盒：公开 probe 入口、同一内存 MP4 文件同时带视频轨（stts 可证）与音频轨（soun），走 text_report 与 JSON。
// 核：① 视频轨 sampling 有值、音频轨 samples 缺省 null（MP4 不证采样计数，mdhd 时基 ≠ 采样）；② JSON 两键同存、互不覆盖；
// ③ 文本「采样计时」行出、「每声道采样数」不出；④ 缺省 null 的两类键 JSON 都写 null。夹具手排字节，不碰文件系统、不跑 CLI。

///|
/// 双轨文件：视频轨（时间基 timescale、stts [(1, 3000), (240, 1001)]、stsz 241）+ 音频轨（soun、时间基 44100、stts [(1, 1024)]、stsz 1）。
/// 盒体按 stc_file 的手排法；音轨 stsd 用 mp4a 条目（保留 28 字节，不带 esds——本测只核键同存，不核编码）。
fn asj_av_file() -> Bytes {
  let ftyp = stc_box(b"ftyp", b"isom" + stc_zeros(12))
  let matrix = stc_b32(0x00010000) +
    stc_zeros(12) +
    stc_b32(0x00010000) +
    stc_zeros(12) +
    stc_b32(0x40000000)
  let mvhd = stc_box(
    b"mvhd",
    stc_zeros(4) +
    stc_zeros(8) +
    stc_b32(30000) +
    stc_b32(1000) +
    stc_b32(0x00010000) +
    stc_b16(0x0100) +
    stc_b16(0) +
    stc_zeros(8) +
    matrix +
    stc_zeros(24) +
    stc_b32(2),
  )
  // ---- 视频轨 #1 ----
  let tkhd_v = stc_box(
    b"tkhd",
    stc_b32(3) +
    stc_zeros(8) +
    stc_b32(1) +
    stc_zeros(4) +
    stc_b32(1000) +
    stc_zeros(8) +
    stc_zeros(8) +
    matrix +
    stc_b32(0) +
    stc_b32(0),
  )
  let mdhd_v = stc_box(
    b"mdhd",
    stc_zeros(4) +
    stc_zeros(8) +
    stc_b32(30000) +
    stc_b32(1000) +
    stc_b16(0x55C4) +
    stc_zeros(2),
  )
  let hdlr_v = stc_box(
    b"hdlr",
    stc_zeros(4) + stc_zeros(4) + b"vide" + stc_zeros(12) + b"\x00",
  )
  let avcC = stc_box(
    b"avcC", b"\x01\x42\x00\x1e\xff\xe1\x00\x18\x67\x42\x00\x1e\x9a\x74\x05\x02\x2b\x11\x00\x00\x03\x00\x01\x00\x00\x03\x00\x32\x0f\x16\x2d\x96",
  )
  let avc1 = stc_box(
    b"avc1",
    stc_zeros(24) +
    stc_b16(1920) +
    stc_b16(1080) +
    stc_b32(0x00480000) +
    stc_b32(0x00480000) +
    stc_zeros(4) +
    stc_b16(1) +
    stc_zeros(32) +
    stc_b16(24) +
    stc_b16(65535) +
    avcC,
  )
  let stsd_v = stc_box(b"stsd", stc_zeros(4) + stc_b32(1) + avc1)
  let stsc = stc_box(
    b"stsc",
    stc_zeros(4) + stc_b32(1) + stc_b32(1) + stc_b32(1) + stc_b32(1),
  )
  let stsz_v = stc_box(b"stsz", stc_zeros(4) + stc_b32(1000) + stc_b32(241))
  let stco = stc_box(b"stco", stc_zeros(4) + stc_b32(1) + stc_b32(1024))
  let stbl_v = stc_box(
    b"stbl",
    stsd_v + stsc + stc_stts([(1, 3000), (240, 1001)]) + stsz_v + stco,
  )
  let minf_v = stc_box(
    b"minf",
    stc_box(b"vmhd", stc_zeros(4) + stc_zeros(8)) +
    stc_box(
      b"dinf",
      stc_box(b"dref", stc_zeros(4) + stc_b32(1) + stc_box(b"url ", stc_b32(1))),
    ) +
    stbl_v,
  )
  let trak_v = stc_box(
    b"trak",
    tkhd_v + stc_box(b"mdia", mdhd_v + hdlr_v + minf_v),
  )
  // ---- 音频轨 #2 ----
  let tkhd_a = stc_box(
    b"tkhd",
    stc_b32(3) +
    stc_zeros(8) +
    stc_b32(2) +
    stc_zeros(4) +
    stc_b32(1000) +
    stc_zeros(8) +
    stc_zeros(8) +
    matrix +
    stc_b32(0) +
    stc_b32(0),
  )
  let mdhd_a = stc_box(
    b"mdhd",
    stc_zeros(4) +
    stc_zeros(8) +
    stc_b32(44100) +
    stc_b32(2048) +
    stc_b16(0x55C4) +
    stc_zeros(2),
  )
  let hdlr_a = stc_box(
    b"hdlr",
    stc_zeros(4) + stc_zeros(4) + b"soun" + stc_zeros(12) + b"\x00",
  )
  // mp4a 条目固定 28 字节：保留 6 + data_reference_index 2 + 预定义 8（@8–15）+ 声道数 2（@16）+ 采样大小 2（@18）+ 预定义 2（@20）
  // + 采样率 4（@24，16.16 定点：mp4.mbt 读 @+24 的 4 字节 ÷ 65536）
  let mp4a = stc_box(
    b"mp4a",
    stc_zeros(16) +
    stc_b16(2) +
    stc_b16(16) +
    stc_zeros(2) +
    stc_zeros(2) +
    stc_b32(44100 << 16),
  )
  let stsd_a = stc_box(b"stsd", stc_zeros(4) + stc_b32(1) + mp4a)
  let stsz_a = stc_box(b"stsz", stc_zeros(4) + stc_b32(1000) + stc_b32(1))
  let stbl_a = stc_box(
    b"stbl",
    stsd_a + stsc + stc_stts([(1, 1024)]) + stsz_a + stco,
  )
  let minf_a = stc_box(
    b"minf",
    stc_box(b"smhd", stc_zeros(4) + stc_zeros(4)) +
    stc_box(
      b"dinf",
      stc_box(b"dref", stc_zeros(4) + stc_b32(1) + stc_box(b"url ", stc_b32(1))),
    ) +
    stbl_a,
  )
  let trak_a = stc_box(
    b"trak",
    tkhd_a + stc_box(b"mdia", mdhd_a + hdlr_a + minf_a),
  )
  ftyp + stc_box(b"moov", mvhd + trak_v + trak_a)
}

///|
/// 同一文件带视频 + 音频：视频轨 sampling 有值（241 / 变化 / 1001/30000）；音频轨 samples 缺省 null；两轨其它字段不变
async test "合流·同文件双轨：视频 sampling 241|false|1001/30000，音频 samples None，各出一条轨" {
  let report = @moodiainfo.probe(@moodiainfo.memory_reader(asj_av_file()))
  assert_eq(report.container.label(), "MP4")
  assert_eq(report.tracks.length(), 2)
  match report.tracks[0] {
    Video(v) => {
      assert_eq(v.id, 1)
      assert_eq(v.frame_rate, Some({ num: 30000, den: 1001, }))
      let sp = v.sampling.unwrap()
      assert_eq(sp.samples, Some(241L))
      assert_eq(sp.constant_interval, Some(false))
      assert_eq(
        sp.last_interval,
        @moodiainfo.Duration::make(units=1001L, timescale=30000L),
      )
    }
    _ => fail("轨 0 应视频")
  }
  match report.tracks[1] {
    Audio(a) => {
      assert_eq(a.id, 2)
      assert_eq(a.sample_rate, Some(44100))
      // MP4 音轨不证每声道采样数：mdhd 时基不是采样计数，不由时长 × 采样率推
      assert_true(a.samples is None)
    }
    _ => fail("轨 1 应音频")
  }
}

///|
/// JSON：两键同存、互不覆盖——视频对象末尾 "sampling":{…}、音频对象末尾 "samples":null；0.5 两项新增都在
async test "合流·JSON 两键同存：\"sampling\":{\"samples\":241,\"constant_interval\":false,\"last_interval\":{…}} 与 \"samples\":null 各归各轨" {
  let report = @moodiainfo.probe(@moodiainfo.memory_reader(asj_av_file()))
  let json = report.to_json_string(indent=0)
  assert_true(json.contains("\"schema_version\":\"1.2\""), msg=json)
  // 视频对象：sampling 是末键，三项齐全（rotation 后面还有 interlaced，所以只核 sampling 子串精确）
  assert_true(
    json.contains(
      "\"sampling\":{\"samples\":241,\"constant_interval\":false,\"last_interval\":{\"units\":1001,\"timescale\":30000}}",
    ),
    msg=json,
  )
  // 音频对象：samples 是末键，缺省 null
  assert_true(
    json.contains(
      "\"sample_rate\":44100,\"bit_depth\":null,\"samples\":null,\"default\":",
    ),
    msg=json,
  )
  // 视频对象里没有 samples、音频对象里没有 sampling（互不覆盖）
  let v_end = json.find("\"sampling\"").unwrap()
  let v_obj = json[0:v_end.to_int()].to_owned()
  assert_false(v_obj.contains("\"samples\""), msg=v_obj)
  let a_start = json.find("\"kind\":\"audio\"").unwrap().to_int()
  let a_obj = json[a_start:].to_owned()
  assert_false(a_obj.contains("\"sampling\""), msg=a_obj)
}

///|
/// 文本：视频轨出「采样计时：解码样本 241 个，解码间隔变化，末解码采样间隔 1001/30000」；音频轨不出「每声道采样数」（MP4 不证）；
/// 既有行（帧率 / 采样率）不变；两行互不覆盖（各在各自轨段）
async test "合流·文本：视频轨出「采样计时」行、音频轨不出「每声道采样数」行，既有帧率 / 采样率行不变" {
  let report = @moodiainfo.probe(@moodiainfo.memory_reader(asj_av_file()))
  let text = text_report("joint.mp4", report)
  assert_true(text.contains("视频轨 #1"), msg=text)
  assert_true(text.contains("音频轨 #2"), msg=text)
  assert_true(
    text.contains("帧率：约 29.97 帧/秒（30000/1001 帧/秒）"),
    msg=text,
  )
  assert_true(
    text.contains(
      "采样计时：解码样本 241 个，解码间隔变化，末解码采样间隔 约 0.033 秒（1001/30000 秒）",
    ),
    msg=text,
  )
  assert_true(text.contains("采样率：44100 Hz"), msg=text)
  assert_false(text.contains("每声道采样数"), msg=text)
  // 「采样计时」在「音频轨 #2」之前（视频段内）、「每声道采样数」整篇不出
  let sp_at = text.find("采样计时").unwrap().to_int()
  let a_at = text.find("音频轨 #2").unwrap().to_int()
  assert_true(sp_at < a_at, msg="采样计时应在音频轨段之前")
}

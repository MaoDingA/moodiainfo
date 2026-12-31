///|
/// MKV/WebM 视频帧率经公开 `probe` 的黑盒测试（mkv_timing1）。
/// 证据只有两处：TrackEntry > DefaultDuration（0x23E383，纳秒，不随 TimestampScale 缩放）和 H.264 SPS VUI timing；
/// 报告的是轨 / 编码层声明的默认帧间隔，不是测量值，不证明 CFR 或总帧数。合成单测，不计 MediaInfo 字段覆盖率。

///|
/// 视频轨：可选 FlagInterlaced（`interlaced2~` / `interlaced3~` 再写第二个、第三个，测重复冲突两顺序与冲突后再来一个）、
/// 可选 DefaultDuration（纳秒，TrackEntry 直接子元素）、
/// 可选 CodecPrivate、`extra~` 原样接在 TrackEntry 最末（mkv_timing3：把非法的 DD 声明放在 CodecPrivate 之后，证明 SPS 已读到）。
fn mkt_video(
  n : Int64,
  dd~ : Bytes? = None,
  interlaced~ : Int64? = None,
  interlaced2~ : Int64? = None,
  interlaced3~ : Int64? = None,
  cp~ : Bytes = b"",
  extra~ : Bytes = b"",
) -> Bytes {
  let mut video = mkbt_el(b"\xB0", mkbt_uint(64)) +
    mkbt_el(b"\xBA", mkbt_uint(64))
  match interlaced {
    Some(v) => video = video + mkbt_el(b"\x9A", mkbt_uint(v)) // FlagInterlaced 是 Video 的子元素
    None => ()
  }
  match interlaced2 {
    Some(v) => video = video + mkbt_el(b"\x9A", mkbt_uint(v)) // 第二个 FlagInterlaced（值不同 → 重复冲突）
    None => ()
  }
  match interlaced3 {
    Some(v) => video = video + mkbt_el(b"\x9A", mkbt_uint(v)) // 第三个（冲突后再来一个也不许补回，mkv_timing3）
    None => ()
  }
  // DefaultDuration 是 TrackEntry 的直接子元素（不在 Video 里）
  match dd {
    Some(d) => video = mkbt_el(b"\xE0", video) + d
    None => video = mkbt_el(b"\xE0", video)
  }
  mkbt_track(n, 1L, b"V_MPEG4/ISO/AVC", video + mkbt_codec_private(cp) + extra)
}

///|
/// DefaultDuration 元素：纳秒值按大端定宽写。
fn mkt_dd(ns : Int64, width~ : Int32 = 4) -> Bytes {
  mkbt_el(b"\x23\xE3\x83", mkbt_be(ns, width))
}

///|
fn mkt_file(tracks : Bytes, scale~ : Int64? = None) -> Bytes {
  let info_extra = match scale {
    Some(s) => mkbt_el(b"\x2A\xD7\xB1", mkbt_uint(s))
    None => b""
  }
  mkbt_min_file(tracks, info_extra~)
}

///|
fn mkt_rate(v : @moodiainfo.VideoTrack) -> String {
  match v.frame_rate {
    None => "null"
    Some(r) => "\{r.num}/\{r.den}"
  }
}

///|
async test "mkv_timing1 反例：TrackEntry > DefaultDuration = 100 000 000 ns（六件真样本的字节 23 e3 83 84 05 f5 e1 00）→ frame_rate 10/1；现在公开入口是 null" {
  let tracks = mkt_video(1L, dd=Some(mkt_dd(100000000L)))
  let report = @moodiainfo.probe(@moodiainfo.memory_reader(mkt_file(tracks)))
  let v = mkbt_video_of(report, 0)
  assert_eq(mkt_rate(v), "10/1")
  let json = report.to_json_string()
  // 多行美化输出：frame_rate 是对象 {num, den}
  assert_true(json.contains("\"frame_rate\": {"))
  assert_true(json.contains("\"num\": 10,"))
  assert_true(json.contains("\"den\": 1"))
  assert_false(json.contains("\"frame_rate\": null"))
}

///|
async test "mkv_timing1：精确有理数，不把舍入纳秒吸到整数或常见分数——29.97 的 DD 33 366 667 → 1000000000/33366667，不是 30000/1001；12 fps 的 83 333 333 同理" {
  let tracks = mkt_video(1L, dd=Some(mkt_dd(33366667L))) +
    mkt_video(2L, dd=Some(mkt_dd(83333333L))) +
    mkt_video(3L, dd=Some(mkt_dd(4166667L))) +
    mkt_video(4L, dd=Some(mkt_dd(40000000L)))
  let report = @moodiainfo.probe(@moodiainfo.memory_reader(mkt_file(tracks)))
  assert_eq(mkt_rate(mkbt_video_of(report, 0)), "1000000000/33366667")
  assert_eq(mkt_rate(mkbt_video_of(report, 1)), "1000000000/83333333")
  assert_eq(mkt_rate(mkbt_video_of(report, 2)), "1000000000/4166667")
  assert_eq(mkt_rate(mkbt_video_of(report, 3)), "25/1")
}

///|
async test "mkv_timing1：无证 / 矛盾 / 语义不适用 → null：没写、0、空体、截断、9 字节、重复冲突、0 后再写、FlagInterlaced=1（场 / 帧不分）；重复相同 / FlagInterlaced 0 或 2 / Int64 上限 → 有值" {
  // 截断的 DD（23 E3 83 84 05：尺寸截半）放在 CodecPrivate 之后、TrackEntry 最末：SPS 确实读到（位深 8），帧率却不许回填（mkv_timing3）
  let cut = mkt_video(
    1L,
    cp=mkt_avcc(mkt_sps(num_units=1L, time_scale=20L)),
    extra=b"\x23\xE3\x83\x84\x05",
  )
  let tracks = mkt_video(1L) +
    mkt_video(2L, dd=Some(mkt_dd(0L))) +
    mkt_video(3L, dd=Some(b"\x23\xE3\x83\x80")) +
    cut +
    mkt_video(5L, dd=Some(mkt_dd(1L, width=9))) +
    mkt_video(6L, dd=Some(mkt_dd(100000000L) + mkt_dd(40000000L))) +
    mkt_video(7L, dd=Some(mkt_dd(0L) + mkt_dd(100000000L))) +
    mkt_video(8L, dd=Some(mkt_dd(100000000L)), interlaced=Some(1L)) +
    mkt_video(9L, dd=Some(mkt_dd(100000000L) + mkt_dd(100000000L))) +
    mkt_video(10L, dd=Some(mkt_dd(100000000L)), interlaced=Some(2L)) +
    mkt_video(11L, dd=Some(mkt_dd(100000000L)), interlaced=Some(0L)) +
    mkt_video(12L, dd=Some(mkt_dd(0x7FFFFFFFFFFFFFFFL, width=8)))
  let report = @moodiainfo.probe(@moodiainfo.memory_reader(mkt_file(tracks)))
  assert_eq(report.tracks.length(), 12)
  assert_eq(mkt_rate(mkbt_video_of(report, 0)), "null")
  assert_eq(mkt_rate(mkbt_video_of(report, 1)), "null")
  assert_eq(mkt_rate(mkbt_video_of(report, 2)), "null")
  assert_eq(mkt_rate(mkbt_video_of(report, 3)), "null")
  assert_eq(mkbt_video_of(report, 3).bit_depth, Some(8)) // SPS 读到了，截断的 DD 仍阻断回填（mkv_timing3）
  assert_eq(mkt_rate(mkbt_video_of(report, 4)), "null")
  assert_eq(mkt_rate(mkbt_video_of(report, 5)), "null")
  assert_eq(mkt_rate(mkbt_video_of(report, 6)), "null")
  assert_eq(mkt_rate(mkbt_video_of(report, 7)), "null")
  assert_eq(mkt_rate(mkbt_video_of(report, 8)), "10/1")
  assert_eq(mkt_rate(mkbt_video_of(report, 9)), "10/1")
  assert_eq(mkt_rate(mkbt_video_of(report, 10)), "10/1")
  assert_eq(
    mkt_rate(mkbt_video_of(report, 11)),
    "1000000000/9223372036854775807",
  )
  // 0x7FFFFFFFFFFFFFFF 的 8 字节大端
  assert_eq(
    mkt_dd(0x7FFFFFFFFFFFFFFFL, width=8),
    b"\x23\xE3\x83\x88\x7F\xFF\xFF\xFF\xFF\xFF\xFF\xFF",
  )
}

///|
async test "mkv_timing1：DefaultDuration 是纳秒，不随 TimestampScale 缩放；音频轨的 DefaultDuration（真 Vorbis 文件 86 400 28 ns）不当视频帧时长；多轨隔离" {
  let a_dd = mkbt_track(
    1L,
    2L,
    b"A_VORBIS",
    mkbt_el(b"\x23\xE3\x83", mkbt_be(8640028L, 3)) +
    mkbt_el(b"\xE1", mkbt_el(b"\xB5", mkbt_f64(44100.0))),
  )
  let v1 = mkt_video(2L, dd=Some(mkt_dd(100000000L)))
  let v2 = mkt_video(3L, dd=Some(mkt_dd(40000000L)))
  let r1 = @moodiainfo.probe(
    @moodiainfo.memory_reader(mkt_file(a_dd + v1 + v2, scale=Some(1000000L))),
  )
  let r2 = @moodiainfo.probe(
    @moodiainfo.memory_reader(mkt_file(a_dd + v1 + v2, scale=Some(500000L))),
  )
  let r3 = @moodiainfo.probe(
    @moodiainfo.memory_reader(mkt_file(a_dd + v1 + v2, scale=Some(1000000000L))),
  )
  for r in [r1, r2, r3] {
    assert_eq(r.tracks.length(), 3)
    assert_eq(mkt_rate(mkbt_video_of(r, 0)), "10/1")
    assert_eq(mkt_rate(mkbt_video_of(r, 1)), "25/1")
    match r.tracks[0] {
      @moodiainfo.Track::Audio(a) => assert_eq(a.sample_rate, Some(44100))
      _ => fail("第 1 条应是音频轨")
    }
  }
}

///|
async test "mkv_timing1：H.264 SPS VUI timing 只在 fixed_frame_rate_flag=1 且 frame_mbs_only_flag=1 且两个时钟值都 > 0 时给帧率 = time_scale / (2 × num_units_in_tick)；轨没写 DefaultDuration 才用；与轨值冲突 → null；在 1 ns 舍入内一致 → 保留轨的精确值" {
  // 高档 SPS 由本文件末尾的 mkt_sps 位写入器按规范顺序生成（不是固定十六进制）：
  // ① 1 / 20 → 10/1（无 DD）  ② 1001 / 60000 → 30000/1001（无 DD）
  // ③ fixed=0 → null（只是不保证固定，不断定 VFR）  ④ 1 / 20 但 DD=40000000（25）→ null  ⑤ DD=33366667 + 1001/60000 → 1000000000/33366667
  let sps_10 = mkt_sps(num_units=1L, time_scale=20L)
  let sps_2997 = mkt_sps(num_units=1001L, time_scale=60000L)
  let sps_vfr = mkt_sps(num_units=1L, time_scale=20L, fixed=false)
  let tracks = mkt_video(1L, cp=mkt_avcc(sps_10)) +
    mkt_video(2L, cp=mkt_avcc(sps_2997)) +
    mkt_video(3L, cp=mkt_avcc(sps_vfr)) +
    mkt_video(4L, dd=Some(mkt_dd(40000000L)), cp=mkt_avcc(sps_10)) +
    mkt_video(5L, dd=Some(mkt_dd(33366667L)), cp=mkt_avcc(sps_2997))
  let report = @moodiainfo.probe(@moodiainfo.memory_reader(mkt_file(tracks)))
  assert_eq(mkt_rate(mkbt_video_of(report, 0)), "10/1")
  assert_eq(mkt_rate(mkbt_video_of(report, 1)), "30000/1001")
  assert_eq(mkt_rate(mkbt_video_of(report, 2)), "null")
  assert_eq(mkt_rate(mkbt_video_of(report, 3)), "null")
  assert_eq(mkt_rate(mkbt_video_of(report, 4)), "1000000000/33366667")
}

///|
async test "mkv_timing1：>4 GiB 虚拟 MKV，Tracks 带 DefaultDuration 放在空洞后按 SeekHead 定位读 → 10/1，读量有界；短读替身按既有口径不补读" {
  let gib4 = 4294967296L
  let info = mkbt_el(mkbt_info_id, mkbt_el(b"\x44\x89", mkbt_f64(6000.0)))
  let tracks = mkbt_el(
    mkbt_tracks_id,
    mkt_video(1L, dd=Some(mkt_dd(100000000L))),
  )
  let info_rel = gib4 + 1000L
  let tracks_rel = info_rel + info.length().to_int64()
  let seg_len = tracks_rel + tracks.length().to_int64() + 2000L
  let ebml = mkbt_ebml(b"matroska")
  let seg_start = ebml.length().to_int64() + 4L + 8L
  let sh_len = mkbt_el(
    b"\x11\x4D\x9B\x74",
    mkbt_seek(mkbt_info_id, 0L, 8) + mkbt_seek(mkbt_tracks_id, 0L, 8),
  ).length()
  let seekhead = mkbt_el(
    b"\x11\x4D\x9B\x74",
    mkbt_seek(mkbt_info_id, info_rel, 8) +
    mkbt_seek(mkbt_tracks_id, tracks_rel, 8),
  )
  let cluster_hdr = b"\x1F\x43\xB6\x75" +
    mkbt_be(info_rel - sh_len.to_int64() - 12L, 7)
  let seg_hdr = b"\x18\x53\x80\x67" + b"\x01" + mkbt_be(seg_len, 7)
  let total = seg_start + seg_len
  let vr = vr_sparse(length=total, chunks=[
    (0L, ebml),
    (ebml.length().to_int64(), seg_hdr),
    (seg_start, seekhead),
    (seg_start + sh_len.to_int64(), cluster_hdr),
    (seg_start + info_rel, info),
    (seg_start + tracks_rel, tracks),
  ])
  let report = @moodiainfo.probe(vr)
  assert_eq(mkt_rate(mkbt_video_of(report, 0)), "10/1")
  assert_true(vr.bytes < tracks.length().to_int64() + 2048L)
  assert_true(vr.reads < 64)
  let data = mkt_file(mkt_video(1L, dd=Some(mkt_dd(100000000L))))
  let short = @moodiainfo.probe(vr_short(data, 20))
  assert_eq(short.tracks.length(), 0)
  let full = @moodiainfo.probe(vr_short(data, 0))
  assert_eq(mkt_rate(mkbt_video_of(full, 0)), "10/1")
}

///|
/// 高档 SPS（profile 100）带 VUI timing 的 avcC，由下面的位写入器按 ISO 14496-10 顺序生成（不是固定字节）：
/// profile / 兼容 / 级别 / ue(0) / chroma ue(1) / 8 位 / 无缩放列表 / 64×64 / 逐行 / 无裁剪 /
/// VUI：aspect 无、overscan 无、video_signal 无、chroma_loc 无、timing_info（num_units 32 位、time_scale 32 位、fixed）；
/// fixed 后**直接**是 nal_hrd_parameters_present_flag（AVC 没有 poc_proportional_to_timing_flag，那是 HEVC 的），
/// 有则最小 hrd_parameters（E.1.2：cpb_cnt_minus1 ue(0)、bit_rate_scale u(4)、cpb_size_scale u(4)、bit_rate_value_minus1 ue(0)、
/// cpb_size_value_minus1 ue(0)、cbr_flag 0、initial_cpb_removal_delay_length_minus1 u(5)、cpb_removal_delay_length_minus1 u(5)、
/// dpb_output_delay_length_minus1 u(5)、time_offset_length u(5)）；再 vcl_hrd_parameters_present_flag（有则同样 hrd）；
/// 任一 HRD 存在才写 low_delay_hrd_flag（只一次）；再 pic_struct_present_flag、bitstream_restriction_flag（mkv_timing3 改正，
/// 手算字节见 mkv_timing3_test.mbt / avc_wbtest.mbt）。
fn mkt_sps(
  num_units~ : Int64,
  time_scale~ : Int64,
  fixed~ : Bool = true,
  frame_only~ : Bool = true,
  hrd~ : Bool = false,
  vcl~ : Bool = false,
) -> Bytes {
  let w = mkt_bits()
  mkt_put(w, 0x67L, 8)
  mkt_put(w, 100L, 8)
  mkt_put(w, 0xC0L, 8)
  mkt_put(w, 10L, 8)
  mkt_ue(w, 0L)
  mkt_ue(w, 1L) // chroma_format_idc
  mkt_ue(w, 0L) // bit_depth_luma_minus8
  mkt_ue(w, 0L) // bit_depth_chroma_minus8
  mkt_put(w, 0L, 1) // qpprime
  mkt_put(w, 0L, 1) // scaling matrix present
  mkt_ue(w, 0L) // log2_max_frame_num_minus4
  mkt_ue(w, 2L) // pic_order_cnt_type
  mkt_ue(w, 1L) // max_num_ref_frames
  mkt_put(w, 0L, 1) // gaps
  mkt_ue(w, 3L) // width mbs
  mkt_ue(w, 3L) // height map units
  mkt_put(w, if frame_only { 1L } else { 0L }, 1)
  if !frame_only {
    mkt_put(w, 0L, 1) // mb_adaptive_frame_field_flag
  }
  mkt_put(w, 1L, 1) // direct_8x8
  mkt_put(w, 0L, 1) // cropping
  mkt_put(w, 1L, 1) // vui present
  mkt_put(w, 0L, 1) // aspect
  mkt_put(w, 0L, 1) // overscan
  mkt_put(w, 0L, 1) // video_signal_type
  mkt_put(w, 0L, 1) // chroma_loc
  mkt_put(w, 1L, 1) // timing present
  mkt_put(w, num_units, 32)
  mkt_put(w, time_scale, 32)
  mkt_put(w, if fixed { 1L } else { 0L }, 1)
  // AVC：fixed 后直接 nal_hrd_parameters_present_flag（没有 poc_proportional_to_timing_flag）
  mkt_put(w, if hrd { 1L } else { 0L }, 1) // nal_hrd_parameters_present_flag
  if hrd {
    mkt_hrd(w)
  }
  mkt_put(w, if vcl { 1L } else { 0L }, 1) // vcl_hrd_parameters_present_flag
  if vcl {
    mkt_hrd(w)
  }
  if hrd || vcl {
    mkt_put(w, 0L, 1) // low_delay_hrd_flag：任一 HRD 存在才写、只写一次
  }
  mkt_put(w, 0L, 1) // pic_struct_present_flag
  mkt_put(w, 0L, 1) // bitstream_restriction_flag
  mkt_rbsp(w)
}

///|
/// 最小 hrd_parameters（ISO 14496-10 E.1.2）：cpb_cnt_minus1 ue(0)、bit_rate_scale u(4)、cpb_size_scale u(4)、
/// cpb[0] 的 bit_rate_value_minus1 ue(0) / cpb_size_value_minus1 ue(0) / cbr_flag 0、
/// 四个长度字段各 **u(5)**（mkv_timing2 写成了 4 位）。
fn mkt_hrd(w : MktW) -> Unit {
  mkt_ue(w, 0L) // cpb_cnt_minus1
  mkt_put(w, 0L, 4) // bit_rate_scale
  mkt_put(w, 0L, 4) // cpb_size_scale
  mkt_ue(w, 0L) // bit_rate_value_minus1[0]
  mkt_ue(w, 0L) // cpb_size_value_minus1[0]
  mkt_put(w, 0L, 1) // cbr_flag[0]
  mkt_put(w, 0L, 5) // initial_cpb_removal_delay_length_minus1
  mkt_put(w, 0L, 5) // cpb_removal_delay_length_minus1
  mkt_put(w, 0L, 5) // dpb_output_delay_length_minus1
  mkt_put(w, 0L, 5) // time_offset_length
}

///|
priv struct MktW {
  bytes : Array[Byte]
  mut nbits : Int32
}

///|
fn mkt_bits() -> MktW {
  { bytes: [], nbits: 0, }
}

///|
fn mkt_put(w : MktW, v : Int64, n : Int32) -> Unit {
  for i = n - 1; i >= 0; i = i - 1 {
    let bit = ((v >> i) & 1L).to_byte()
    if w.nbits == 0 {
      w.bytes.push(bit << 7)
      w.nbits = 1
    } else {
      let last = w.bytes.length() - 1
      w.bytes[last] = w.bytes[last] | (bit << (7 - w.nbits))
      w.nbits = w.nbits + 1
      if w.nbits == 8 {
        w.nbits = 0
      }
    }
  }
}

///|
fn mkt_ue(w : MktW, v : Int64) -> Unit {
  let k = v + 1L
  let mut z = 0
  let mut kk = k
  while kk > 1L {
    kk = kk >> 1
    z = z + 1
  }
  for _ in 0..<z {
    mkt_put(w, 0L, 1)
  }
  mkt_put(w, k, z + 1)
}

///|
fn mkt_rbsp(w : MktW) -> Bytes {
  mkt_put(w, 1L, 1)
  while w.nbits != 0 {
    mkt_put(w, 0L, 1)
  }
  Bytes::from_array(w.bytes)
}

///|
fn mkt_avcc(sps : Bytes) -> Bytes {
  let l = sps.length()
  b"\x01\x42\xC0\x0A\xFF\xE1" +
  Bytes::makei(1, fn(_) { (l >> 8).to_byte() }) +
  Bytes::makei(1, fn(_) { (l & 0xFF).to_byte() }) +
  sps +
  b"\x01\x00\x05\x68\xEB\xEC\xB2\x2C"
}

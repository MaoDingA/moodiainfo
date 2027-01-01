///|
// codecs_test.mbt — 黑盒测试（纯同步，四目标含 wasm-gc 全跑）。真实 / 合成快照 + 反例；每个断言的字段值都与逐字节核对表一致。

///|
/// 十六进制文本 → Bytes（快照用）
fn cdx_hex(s : String) -> Bytes {
  let out : Array[Byte] = []
  let mut i = 0
  while i + 1 < s.length() {
    let hi = cdx_nib(s[i].to_int())
    let lo = cdx_nib(s[i + 1].to_int())
    out.push(((hi << 4) | lo).to_byte())
    i += 2
  }
  Bytes::from_array(out)
}

///|
fn cdx_nib(c : Int32) -> Int32 {
  if c >= 0x30 && c <= 0x39 {
    c - 0x30
  } else if c >= 0x61 && c <= 0x66 {
    c - 0x61 + 10
  } else {
    c - 0x41 + 10
  }
}

///|
fn cdx_fact(r : @codecs.CodecReport, key : String) -> String? {
  for f in r.facts {
    if f.key == key {
      return Some(f.value)
    }
  }
  None
}

///|
fn cdx_field(it : @codecs.CodecItem, key : String) -> String? {
  for f in it.fields {
    if f.key == key {
      return Some(f.value)
    }
  }
  None
}

///|
fn cdx_lim(
  items~ : Int32 = 65536,
  lines~ : Int32 = 4096,
) -> @codecs.CodecLimits {
  { max_items: items, max_bytes: 0L, max_line: lines, }
}

// ======== WavPack ========

///|
test "wavpack: real stereo snapshot — block chain fields, flags bits, rate index 9 = 44100, INITIAL/FINAL; mono snapshot rate 48000" {
  let r = @codecs.parse_codec(cdx_snap_wv2, limits=cdx_lim())
  assert_eq(r.kind, "wavpack")
  assert_eq(r.items.length(), 2)
  assert_eq(r.stop_reason, None)
  let b0 = r.items[0]
  assert_eq(b0.kind, "block")
  assert_eq(b0.offset, 0L)
  assert_eq(b0.size, 1132L)
  assert_eq(cdx_field(b0, "ck_size"), Some("1124"))
  assert_eq(cdx_field(b0, "version"), Some("0x410"))
  assert_eq(cdx_field(b0, "total_samples"), Some("44100"))
  assert_eq(cdx_field(b0, "block_index"), Some("0"))
  assert_eq(cdx_field(b0, "block_samples"), Some("1024"))
  assert_eq(cdx_field(b0, "flags"), Some("0x04BC1831"))
  assert_eq(cdx_field(b0, "bytes_per_sample"), Some("16"))
  assert_eq(cdx_field(b0, "mono"), Some("false"))
  assert_eq(cdx_field(b0, "hybrid"), Some("false"))
  assert_eq(cdx_field(b0, "joint_stereo"), Some("true"))
  assert_eq(cdx_field(b0, "float"), Some("false"))
  assert_eq(cdx_field(b0, "dsd"), Some("false"))
  assert_eq(cdx_field(b0, "initial_block"), Some("true"))
  assert_eq(cdx_field(b0, "final_block"), Some("true"))
  assert_eq(cdx_field(b0, "sample_rate_index"), Some("9"))
  assert_eq(cdx_field(b0, "sample_rate"), Some("44100"))
  let b1 = r.items[1]
  assert_eq(b1.offset, 1132L)
  assert_eq(cdx_field(b1, "block_index"), Some("1024"))
  assert_eq(cdx_field(b1, "flags"), Some("0x04BC1821"))
  // 真实文件每块都是单帧块：INITIAL | FINAL 都置位；第二块 joint_stereo 不置位
  assert_eq(cdx_field(b1, "initial_block"), Some("true"))
  assert_eq(cdx_field(b1, "final_block"), Some("true"))
  assert_eq(cdx_field(b1, "joint_stereo"), Some("false"))
  assert_eq(cdx_fact(r, "blocks"), Some("2"))
  assert_eq(cdx_fact(r, "total_samples"), Some("44100"))
  assert_eq(cdx_fact(r, "sample_rate"), Some("44100"))
  assert_eq(cdx_fact(r, "duration_seconds"), Some("1.000000000"))
  assert_eq(cdx_fact(r, "trailing_bytes"), None)
  // 单声道 48 kHz 真实块
  let m = @codecs.parse_codec(cdx_snap_wv_mono, limits=cdx_lim())
  assert_eq(cdx_field(m.items[0], "flags"), Some("0x053C1805"))
  assert_eq(cdx_field(m.items[0], "mono"), Some("true"))
  assert_eq(cdx_field(m.items[0], "sample_rate"), Some("48000"))
  assert_eq(cdx_field(m.items[0], "int32"), Some("false"))
  assert_eq(cdx_fact(m, "sample_rate"), Some("48000"))
  assert_eq(cdx_fact(m, "total_samples"), Some("48000"))
  // JSON 良构、键序、幂等
  let js = @codecs.codec_to_json_string(r, indent=0)
  guard @json.parse(js) is Object(obj) else { fail("应为 JSON 对象") }
  assert_eq(obj.get("kind"), Some(@json.Json::string("wavpack")))
  assert_eq(obj.get("stop_reason"), Some(@json.Json::null()))
  assert_true(js.contains("\"schema_version\":\"1.0\""))
  assert_eq(obj.get("stop_reason"), Some(@json.Json::null()))
  assert_eq(@codecs.codec_to_json_string(r, indent=0), js)
}

///|
test "wavpack: truncated block → truncated_input keeping parsed blocks; bad magic / version out of range / ckSize overflow → invalid; max_items" {
  // 截掉第二块一半：第一块保留，truncated_input
  let cut = cdx_snap_wv2[0:1700].to_owned()
  let rc = @codecs.parse_codec(cut, limits=cdx_lim())
  assert_eq(rc.items.length(), 2)
  assert_true(rc.items[1].truncated)
  assert_eq(rc.stop_reason, Some("truncated_input"))
  // 不足 32 字节
  assert_eq(
    @codecs.parse_codec(cdx_snap_wv2[0:20].to_owned(), limits=cdx_lim()).stop_reason,
    Some("truncated_input"),
  )
  // 第二块魔数坏：第一块后 invalid
  let bad = cdx_snap_wv2.to_array()
  bad[1132] = 0x78
  let rb = @codecs.parse_codec(Bytes::from_array(bad), limits=cdx_lim())
  assert_eq(rb.items.length(), 1)
  assert_eq(rb.stop_reason, Some("invalid"))
  // version 0x411（> 0x410）：块列出后 invalid（不猜）
  let ver = cdx_snap_wv2.to_array()
  ver[8] = 0x11
  ver[9] = 0x04
  let rv = @codecs.parse_codec(Bytes::from_array(ver), limits=cdx_lim())
  assert_eq(rv.items.length(), 1)
  assert_eq(cdx_field(rv.items[0], "version"), Some("0x411"))
  assert_eq(rv.stop_reason, Some("invalid"))
  // ckSize 极大（u32 最大）：声明合法但超出输入 → truncated_input（不是 invalid）
  let big = cdx_snap_wv2.to_array()
  for i in 0..<4 {
    big[4 + i] = 0xFF
  }
  assert_eq(
    @codecs.parse_codec(Bytes::from_array(big), limits=cdx_lim()).stop_reason,
    Some("truncated_input"),
  )
  // ckSize + 8 < 32 → invalid
  let small = cdx_snap_wv2.to_array()
  small[4] = 0x17
  for i in 1..<4 {
    small[4 + i] = 0x00
  }
  assert_eq(
    @codecs.parse_codec(Bytes::from_array(small), limits=cdx_lim()).stop_reason,
    Some("invalid"),
  )
  // total_samples 0xFFFFFFFF → unknown
  let unk = cdx_snap_wv2.to_array()
  for i in 0..<4 {
    unk[12 + i] = 0xFF
  }
  let ru = @codecs.parse_codec(Bytes::from_array(unk), limits=cdx_lim())
  assert_eq(cdx_fact(ru, "total_samples"), Some("unknown"))
  assert_eq(cdx_fact(ru, "duration_seconds_known"), Some("false"))
  // 块链后有 APEv2 页脚（文件末 32 字节 APETAGEX）：尾随只记范围（标签体由标签子包读）
  let footer = b"APETAGEX" + Bytes::make(24, 0)
  let tail = cdx_snap_wv2[0:2216].to_owned() + footer
  let rt = @codecs.parse_codec(tail, limits=cdx_lim())
  assert_eq(cdx_fact(rt, "trailing_bytes"), Some("32"))
  assert_eq(cdx_fact(rt, "trailing_offset"), Some("2216"))
  assert_eq(rt.stop_reason, None)
  // 块链后是既非标签也非 wvpk 的字节 → invalid
  let junk = cdx_snap_wv2[0:2216].to_owned() + Bytes::make(32, 0x5A)
  let rj = @codecs.parse_codec(junk, limits=cdx_lim())
  assert_eq(rj.items.length(), 2)
  assert_eq(rj.stop_reason, Some("invalid"))
  // max_items
  assert_eq(
    @codecs.parse_codec(cdx_snap_wv2, limits=cdx_lim(items=1)).stop_reason,
    Some("max_items"),
  )
  // DSD 块：合成 flags bit31 + rate idx 8（32000 → ×4 = 128000）
  let dsd = cdx_snap_wv2.to_array()
  dsd[24] = 0x31
  dsd[25] = 0x18
  dsd[26] = 0xBC
  dsd[27] = 0x84
  let rd = @codecs.parse_codec(Bytes::from_array(dsd), limits=cdx_lim())
  assert_eq(cdx_field(rd.items[0], "dsd"), Some("true"))
  assert_eq(cdx_field(rd.items[0], "sample_rate_index"), Some("9"))
  assert_eq(cdx_field(rd.items[0], "sample_rate"), Some("176400"))
  assert_eq(cdx_field(rd.items[0], "bytes_per_sample"), Some("1"))
  assert_eq(cdx_fact(rd, "sample_rate"), Some("176400"))
  // 识别：非 wvpk
  assert_eq(@codecs.detect_codec(b"wvpj\x00\x00"), "unknown")
}

// ======== Monkey's Audio ========

///|
test "ape: snapshot (3990, Normal, 44100 Hz, 2ch, 16-bit, 1 frame) — descriptor fields, header, seek entry; old header; version range" {
  let r = @codecs.parse_codec(cdx_snap_ape, limits=cdx_lim())
  assert_eq(r.kind, "ape")
  assert_eq(r.stop_reason, None)
  assert_eq(cdx_fact(r, "version"), Some("3990"))
  assert_eq(cdx_fact(r, "version_text"), Some("3.99"))
  assert_eq(cdx_fact(r, "descriptor_length"), Some("52"))
  assert_eq(cdx_fact(r, "header_length"), Some("24"))
  assert_eq(cdx_fact(r, "seektable_length"), Some("4"))
  assert_eq(cdx_fact(r, "audio_data_length"), Some("100"))
  assert_eq(cdx_fact(r, "compression_type"), Some("2000"))
  assert_eq(cdx_fact(r, "compression_level"), Some("Normal"))
  assert_eq(cdx_fact(r, "blocks_per_frame"), Some("740"))
  assert_eq(cdx_fact(r, "total_frames"), Some("1"))
  assert_eq(cdx_fact(r, "final_frame_blocks"), Some("0"))
  assert_eq(cdx_fact(r, "bits_per_sample"), Some("16"))
  assert_eq(cdx_fact(r, "channels"), Some("2"))
  assert_eq(cdx_fact(r, "sample_rate"), Some("44100"))
  assert_eq(cdx_fact(r, "seektable_entries"), Some("1"))
  assert_eq(cdx_fact(r, "seektable_matches_frames"), Some("true"))
  assert_eq(r.items.length(), 1)
  assert_eq(r.items[0].offset, 76L)
  assert_eq(cdx_field(r.items[0], "offset"), Some("0"))
  assert_eq(cdx_fact(r, "audio_offset"), Some("80"))
  assert_eq(cdx_fact(r, "md5"), Some("00000000000000000000000000000000"))
  guard @json.parse(@codecs.codec_to_json_string(r, indent=0)) is Object(_) else {
    fail("应为 JSON 对象")
  }
  // 旧版头（3880）：compressiontype / formatflags / channels / samplerate / wavheaderlength / wavtaillength / totalframes / finalframeblocks；bps 由 flags 决定
  let old = b"MAC " +
    Bytes::from_array([0x28, 0x0F]) +
    Bytes::from_array([0xD0, 0x07]) + // compressiontype 2000
    Bytes::from_array([0x00, 0x00]) + // formatflags 0
    Bytes::from_array([0x02, 0x00]) + // channels 2
    Bytes::from_array([0x44, 0xAC, 0x00, 0x00]) + // 44100
    Bytes::from_array([0x00, 0x00, 0x00, 0x00]) + // wavheaderlength
    Bytes::from_array([0x00, 0x00, 0x00, 0x00]) + // wavtaillength
    Bytes::from_array([0x05, 0x00, 0x00, 0x00]) + // totalframes 5
    Bytes::from_array([0x0A, 0x00, 0x00, 0x00]) + // finalframeblocks 10
    Bytes::make(64, 0)
  let ro = @codecs.parse_codec(old, limits=cdx_lim())
  assert_eq(ro.kind, "ape")
  assert_eq(cdx_fact(ro, "version_text"), Some("3.88"))
  assert_eq(cdx_fact(ro, "channels"), Some("2"))
  assert_eq(cdx_fact(ro, "sample_rate"), Some("44100"))
  assert_eq(cdx_fact(ro, "total_frames"), Some("5"))
  assert_eq(cdx_fact(ro, "bits_per_sample"), Some("16"))
  assert_eq(cdx_fact(ro, "blocks_per_frame"), Some("unknown"))
  assert_eq(cdx_fact(ro, "duration_seconds"), Some("unknown"))
  assert_eq(ro.stop_reason, None)
  // 旧版 8-bit / 24-bit 标志
  let old24 = old.to_array()
  old24[8] = 0x08
  assert_eq(
    cdx_fact(
      @codecs.parse_codec(Bytes::from_array(old24), limits=cdx_lim()),
      "bits_per_sample",
    ),
    Some("24"),
  )
  let old8 = old.to_array()
  old8[8] = 0x01
  assert_eq(
    cdx_fact(
      @codecs.parse_codec(Bytes::from_array(old8), limits=cdx_lim()),
      "bits_per_sample",
    ),
    Some("8"),
  )
  // 版本范围：3790 / 3991 → invalid（不猜）
  for v in [3790, 3991] {
    let b = cdx_snap_ape.to_array()
    b[4] = (v & 0xFF).to_byte()
    b[5] = (v >> 8).to_byte()
    let rr = @codecs.parse_codec(Bytes::from_array(b), limits=cdx_lim())
    assert_eq(rr.stop_reason, Some("invalid"))
    assert_eq(cdx_fact(rr, "version"), Some(v.to_string()))
  }
  // descriptor_length < 52 → invalid；头截断
  let dl = cdx_snap_ape.to_array()
  dl[8] = 0x30
  assert_eq(
    @codecs.parse_codec(Bytes::from_array(dl), limits=cdx_lim()).stop_reason,
    Some("invalid"),
  )
  assert_eq(
    @codecs.parse_codec(cdx_snap_ape[0:70].to_owned(), limits=cdx_lim()).stop_reason,
    Some("truncated_input"),
  )
  assert_eq(
    @codecs.parse_codec(cdx_snap_ape[0:4].to_owned(), limits=cdx_lim()).stop_reason,
    Some("truncated_input"),
  )
  // 时长：2 帧 × 740 + 10 = 1500 样本 @ 44100
  let two = cdx_snap_ape.to_array()
  two[52 + 4] = 0xE2
  two[52 + 5] = 0x02
  two[52 + 12] = 0x02
  two[52 + 8] = 0x0A
  let rt = @codecs.parse_codec(Bytes::from_array(two), limits=cdx_lim())
  assert_eq(cdx_fact(rt, "total_samples"), Some("748"))
  assert_eq(cdx_fact(rt, "duration_seconds"), Some("0.016961451"))
  // 识别
  assert_eq(@codecs.detect_codec(b"MAC "), "ape")
  assert_eq(@codecs.detect_codec(b"MACK"), "unknown")
}

// ======== DSD ========

///|
test "dsf: snapshot (LE, stereo, DSD64) — chunk sizes, format fields, sample_count u64, duration; bad magic / version / id / u64 ≥ 2^63 / truncation" {
  let r = @codecs.parse_codec(cdx_snap_dsf, limits=cdx_lim())
  assert_eq(r.kind, "dsf")
  assert_eq(cdx_fact(r, "dsd_chunk_size"), Some("28"))
  assert_eq(cdx_fact(r, "file_size"), Some("8284"))
  assert_eq(cdx_fact(r, "metadata_offset"), Some("0"))
  assert_eq(cdx_fact(r, "format_version"), Some("1"))
  assert_eq(cdx_fact(r, "format_id"), Some("0"))
  assert_eq(cdx_fact(r, "channel_type"), Some("1"))
  assert_eq(cdx_fact(r, "channel_type_name"), Some("stereo"))
  assert_eq(cdx_fact(r, "channel_num"), Some("2"))
  assert_eq(cdx_fact(r, "dsd_sampling_frequency"), Some("2822400"))
  assert_eq(cdx_fact(r, "sampling_frequency"), Some("352800"))
  assert_eq(cdx_fact(r, "bits_per_sample"), Some("1"))
  assert_eq(cdx_fact(r, "sample_count"), Some("2822400"))
  assert_eq(cdx_fact(r, "block_size_per_channel"), Some("4096"))
  assert_eq(cdx_fact(r, "data_chunk_size"), Some("8204"))
  assert_eq(cdx_fact(r, "data_bytes"), Some("8192"))
  assert_eq(cdx_fact(r, "duration_seconds"), Some("1.000000000"))
  assert_eq(r.items.length(), 3)
  assert_eq(r.items[1].offset, 28L)
  assert_eq(r.items[2].offset, 80L)
  assert_true(r.items[2].truncated)
  assert_eq(r.stop_reason, Some("truncated_input"))
  guard @json.parse(@codecs.codec_to_json_string(r, indent=0)) is Object(_) else {
    fail("应为 JSON 对象")
  }
  // 坏魔数：识别层不认 → unknown 报告；fmt 坏 / version 2 / format_id 1 / bits 4 / u64 ≥ 2^63 → invalid
  let bad = cdx_snap_dsf.to_array()
  bad[3] = 0x21
  let rbad = @codecs.parse_codec(Bytes::from_array(bad), limits=cdx_lim())
  assert_eq(rbad.kind, "unknown")
  assert_eq(rbad.stop_reason, None)
  let badfmt = cdx_snap_dsf.to_array()
  badfmt[31] = 0x21
  assert_eq(
    @codecs.parse_codec(Bytes::from_array(badfmt), limits=cdx_lim()).stop_reason,
    Some("invalid"),
  )
  let fv = cdx_snap_dsf.to_array()
  fv[40] = 0x02
  let rf = @codecs.parse_codec(Bytes::from_array(fv), limits=cdx_lim())
  assert_eq(cdx_fact(rf, "format_version"), Some("2"))
  assert_eq(rf.stop_reason, Some("invalid"))
  let fid = cdx_snap_dsf.to_array()
  fid[44] = 0x01
  assert_eq(
    @codecs.parse_codec(Bytes::from_array(fid), limits=cdx_lim()).stop_reason,
    Some("invalid"),
  )
  let bps = cdx_snap_dsf.to_array()
  bps[60] = 0x04
  assert_eq(
    @codecs.parse_codec(Bytes::from_array(bps), limits=cdx_lim()).stop_reason,
    Some("invalid"),
  )
  let huge = cdx_snap_dsf.to_array()
  huge[11] = 0x80
  assert_eq(
    @codecs.parse_codec(Bytes::from_array(huge), limits=cdx_lim()).stop_reason,
    Some("invalid"),
  )
  let huge2 = cdx_snap_dsf.to_array()
  huge2[71] = 0x80
  let rh = @codecs.parse_codec(Bytes::from_array(huge2), limits=cdx_lim())
  assert_eq(cdx_fact(rh, "sample_count"), Some("overflow"))
  assert_eq(cdx_fact(rh, "duration_seconds"), None)
  // 截断：只有 DSD 块 / 到 fmt 中
  assert_eq(
    @codecs.parse_codec(cdx_snap_dsf[0:28].to_owned(), limits=cdx_lim()).stop_reason,
    Some("truncated_input"),
  )
  assert_eq(
    @codecs.parse_codec(cdx_snap_dsf[0:50].to_owned(), limits=cdx_lim()).stop_reason,
    Some("truncated_input"),
  )
  // 不足 28
  assert_eq(
    @codecs.parse_codec(cdx_snap_dsf[0:10].to_owned(), limits=cdx_lim()).stop_reason,
    Some("truncated_input"),
  )
  // metadata 指针非零只记
  let meta = cdx_snap_dsf.to_array()
  meta[20] = 0x60
  let rm = @codecs.parse_codec(Bytes::from_array(meta), limits=cdx_lim())
  assert_eq(cdx_fact(rm, "metadata_present"), Some("true"))
  assert_eq(cdx_fact(rm, "metadata_offset"), Some("96"))
  assert_eq(@codecs.detect_codec(b"DSD "), "dsf")
}

///|
test "dsdiff: snapshot (BE) — FRM8 / FVER 1.4.0.0 / PROP SND with FS 5644800, CHNL 2 (SLFT SRGT), CMPR DSD; odd-size padding; u64 ≥ 2^63; truncation" {
  let r = @codecs.parse_codec(cdx_snap_dff, limits=cdx_lim())
  assert_eq(r.kind, "dsdiff")
  assert_eq(cdx_fact(r, "form_type"), Some("DSD "))
  assert_eq(cdx_fact(r, "form_size"), Some("8300"))
  assert_eq(cdx_fact(r, "format_version"), Some("1.4.0.0"))
  assert_eq(cdx_fact(r, "compression_type"), Some("DSD "))
  assert_eq(cdx_fact(r, "channels"), Some("2"))
  assert_eq(cdx_fact(r, "dsd_sampling_frequency"), Some("5644800"))
  assert_eq(cdx_fact(r, "sampling_frequency"), Some("705600"))
  // 快照 128 B 含第 4 块（DSD 数据块的头，被截断）
  assert_eq(r.items.length(), 4)
  assert_eq(r.items[0].offset, 0L)
  assert_eq(r.items[1].offset, 16L)
  assert_eq(cdx_field(r.items[1], "version_raw"), Some("0x01040000"))
  assert_eq(r.items[2].offset, 32L)
  assert_true(r.items[3].truncated)
  assert_eq(cdx_field(r.items[2], "prop_type"), Some("SND "))
  assert_eq(cdx_field(r.items[2], "channel_ids"), Some("SLFT SRGT"))
  assert_eq(cdx_field(r.items[2], "compression_name"), Some("DSD"))
  assert_eq(r.items[2].size, 76L)
  assert_eq(r.stop_reason, Some("truncated_input"))
  guard @json.parse(@codecs.codec_to_json_string(r, indent=0)) is Object(_) else {
    fail("应为 JSON 对象")
  }
  // 完整样本（合成同布局，含 DSD 数据块 8192 B）：data_bytes 与时长
  let full = cdx_snap_dff[0:108].to_owned() +
    b"DSD " +
    Bytes::from_array([0, 0, 0, 0, 0, 0, 0x20, 0x00]) +
    Bytes::make(8192, 0x55)
  let rf = @codecs.parse_codec(full, limits=cdx_lim())
  assert_eq(cdx_fact(rf, "data_bytes"), Some("8192"))
  assert_eq(cdx_fact(rf, "duration_seconds"), Some("0.005804988"))
  assert_eq(rf.items.length(), 4)
  assert_eq(rf.stop_reason, None)
  // DST 块同样只记大小
  let dst = cdx_snap_dff[0:108].to_owned() +
    b"DST " +
    Bytes::from_array([0, 0, 0, 0, 0, 0, 0x00, 0x10]) +
    Bytes::make(16, 0)
  assert_eq(
    cdx_fact(@codecs.parse_codec(dst, limits=cdx_lim()), "data_bytes"),
    Some("16"),
  )

  // 时长：data_bytes ≥ 2^60 时 ×8 会溢出 Int64 → 记 overflow，不回绕
  let bigdata = cdx_snap_dff[0:108].to_owned() +
    b"DSD " +
    Bytes::from_array([0x10, 0, 0, 0, 0, 0, 0, 0]) +
    Bytes::make(16, 0)
  let rbig = @codecs.parse_codec(bigdata, limits=cdx_lim())
  assert_eq(cdx_fact(rbig, "data_bytes"), Some("1152921504606846976"))
  assert_eq(cdx_fact(rbig, "duration_seconds"), Some("overflow"))
  // PROP 内层奇数长度子块补 1：CMPR body 7 B（DSD \0 DSD）后跟 FS 子块，FS 仍需正确读出
  let fver = cdx_snap_dff[16:32].to_owned()
  let cmpr_odd = b"CMPR" +
    Bytes::from_array([0, 0, 0, 0, 0, 0, 0, 7]) +
    b"DSD \x00D\x00"
  let fs_sub4 = b"FS  " +
    Bytes::from_array([0, 0, 0, 0, 0, 0, 0, 4]) +
    Bytes::from_array([0x00, 0x56, 0x22, 0x00])
  // 文件里 CMPR 奇数子块后必须跟 1 个补齐字节，实现按规范跳过它
  let prop_body = b"SND " + cmpr_odd + b"\x00" + fs_sub4
  let prop_odd = b"PROP" +
    Bytes::from_array([0, 0, 0, 0, 0, 0, 0, prop_body.length().to_byte()]) +
    prop_body
  let frm_odd = b"FRM8" + Bytes::from_array([0, 0, 0, 0, 0, 0, 0, 0]) + b"DSD "
  let rod = @codecs.parse_codec(frm_odd + fver + prop_odd, limits=cdx_lim())
  assert_eq(cdx_fact(rod, "compression_type"), Some("DSD "))
  assert_eq(cdx_field(rod.items[2], "compression_name"), Some("D"))
  assert_eq(cdx_fact(rod, "dsd_sampling_frequency"), Some("5644800"))
  assert_eq(cdx_fact(rod, "channels"), Some("0"))
  assert_eq(rod.items.length(), 3)
  assert_eq(rod.stop_reason, None)
  // 奇数长度块补 1：合成 FRM8 + FVER(4) + 一个奇数块(3) + FVER 再来一个
  let odd = cdx_snap_dff[0:32].to_owned() +
    b"EMID" +
    Bytes::from_array([0, 0, 0, 0, 0, 0, 0, 3]) +
    Bytes::from_array([1, 2, 3, 0]) +
    cdx_snap_dff[16:32].to_owned()
  let ro = @codecs.parse_codec(odd, limits=cdx_lim())
  assert_eq(ro.items.length(), 4)
  assert_eq(ro.items[2].offset, 32L)
  assert_eq(ro.items[3].offset, 48L)
  assert_eq(cdx_fact(ro, "skipped"), None)
  assert_eq(ro.skipped, 1)
  // FRM8 的 size ≥ 2^63：它不参与步进，只记 overflow，结构照常
  let huge = cdx_snap_dff.to_array()
  huge[4] = 0x80
  let rhuge = @codecs.parse_codec(Bytes::from_array(huge), limits=cdx_lim())
  assert_eq(cdx_fact(rhuge, "form_size"), Some("overflow"))
  assert_eq(rhuge.items.length(), 4)
  // 子块 size 坏
  // 子块 size ≥ 2^63 → invalid；子块声明超出父边界 → truncated_input
  let badsub = cdx_snap_dff.to_array()
  badsub[52] = 0x80
  assert_eq(
    @codecs.parse_codec(Bytes::from_array(badsub), limits=cdx_lim()).stop_reason,
    Some("invalid"),
  )
  let bigsub = cdx_snap_dff.to_array()
  bigsub[55] = 0x7F
  assert_eq(
    @codecs.parse_codec(Bytes::from_array(bigsub), limits=cdx_lim()).stop_reason,
    Some("truncated_input"),
  )
  // 截断
  assert_eq(
    @codecs.parse_codec(cdx_snap_dff[0:20].to_owned(), limits=cdx_lim()).stop_reason,
    Some("truncated_input"),
  )
  // 不足 16 字节：识别层不认 → unknown
  assert_eq(
    @codecs.parse_codec(cdx_snap_dff[0:10].to_owned(), limits=cdx_lim()).kind,
    "unknown",
  )
  // 识别：FRM8 但 +12 不是 DSD → unknown
  assert_eq(
    @codecs.detect_codec(b"FRM8\x00\x00\x00\x00\x00\x00\x00\x04AIFF"),
    "unknown",
  )
  assert_eq(
    @codecs.detect_codec(b"FRM8\x00\x00\x00\x00\x00\x00\x00\x04DSD "),
    "dsdiff",
  )
}

// ======== AMR ========

///|
test "amr: NB snapshot (3 speech FT7 + 1 no-data) and WB snapshot (2 FT8) — frame table, 20 ms, bitrate only when complete; bad header / reserved FT / truncation / MC magic" {
  let nb = @codecs.parse_codec(cdx_snap_amr_nb, limits=cdx_lim())
  assert_eq(nb.kind, "amr_nb")
  assert_eq(cdx_fact(nb, "magic"), Some("#!AMR\\n"))
  assert_eq(
    cdx_fact(@codecs.parse_codec(cdx_snap_amr_wb), "magic"),
    Some("#!AMR-WB\\n"),
  )
  assert_eq(cdx_fact(nb, "band"), Some("narrowband"))
  assert_eq(cdx_fact(nb, "sample_rate"), Some("8000"))
  assert_eq(cdx_fact(nb, "channels"), Some("1"))
  assert_eq(nb.items.length(), 4)
  assert_eq(nb.items[0].offset, 6L)
  assert_eq(nb.items[0].size, 32L)
  assert_eq(cdx_field(nb.items[0], "ft"), Some("7"))
  assert_eq(cdx_field(nb.items[0], "frame_type"), Some("speech"))
  assert_eq(cdx_field(nb.items[0], "kbps"), Some("12.200000000"))
  assert_eq(cdx_field(nb.items[0], "header_valid"), Some("true"))
  assert_eq(nb.items[3].offset, 102L)
  assert_eq(nb.items[3].size, 1L)
  assert_eq(cdx_field(nb.items[3], "frame_type"), Some("no_data"))
  assert_eq(cdx_fact(nb, "frames"), Some("4"))
  assert_eq(cdx_fact(nb, "speech_frames"), Some("3"))
  assert_eq(cdx_fact(nb, "no_data_frames"), Some("1"))
  assert_eq(cdx_fact(nb, "duration_ms"), Some("80"))
  assert_eq(cdx_fact(nb, "estimated_bitrate_bps"), Some("9700"))
  assert_eq(nb.stop_reason, None)
  let wb = @codecs.parse_codec(cdx_snap_amr_wb, limits=cdx_lim())
  assert_eq(wb.kind, "amr_wb")
  assert_eq(cdx_fact(wb, "sample_rate"), Some("16000"))
  assert_eq(wb.items.length(), 2)
  assert_eq(wb.items[0].size, 61L)
  assert_eq(cdx_field(wb.items[0], "kbps"), Some("23.850000000"))
  assert_eq(cdx_fact(wb, "duration_ms"), Some("40"))
  assert_eq(cdx_fact(wb, "estimated_bitrate_bps"), Some("24400"))
  guard @json.parse(@codecs.codec_to_json_string(wb, indent=0)) is Object(_) else {
    fail("应为 JSON 对象")
  }
  // 帧头 bit2 未置位（0x38：FT7 但 Q=0）→ 列出后 invalid
  let badhdr = cdx_snap_amr_nb.to_array()
  badhdr[6] = 0x38
  let rb = @codecs.parse_codec(Bytes::from_array(badhdr), limits=cdx_lim())
  assert_eq(rb.items.length(), 1)
  assert_eq(cdx_field(rb.items[0], "header_valid"), Some("false"))
  assert_eq(rb.stop_reason, Some("invalid"))
  assert_eq(cdx_fact(rb, "estimated_bitrate_bps"), Some("unknown"))
  // 保留 FT 12（1 字节）→ 列出后 invalid（不猜）
  let res = cdx_snap_amr_nb.to_array()
  res[6] = 0x64
  let rr = @codecs.parse_codec(Bytes::from_array(res), limits=cdx_lim())
  assert_eq(cdx_field(rr.items[0], "frame_type"), Some("reserved"))
  assert_eq(rr.stop_reason, Some("invalid"))
  // SID（NB FT8 = 6 字节）
  let sid = cdx_snap_amr_nb.to_array()
  sid[6] = 0x44
  let rs = @codecs.parse_codec(Bytes::from_array(sid), limits=cdx_lim())
  assert_eq(cdx_field(rs.items[0], "frame_type"), Some("sid"))
  assert_eq(rs.items[0].size, 6L)
  // 截断：最后一帧只到一半
  let cut = cdx_snap_amr_nb[0:90].to_owned()
  let rc = @codecs.parse_codec(cut, limits=cdx_lim())
  assert_eq(rc.items.length(), 3)
  assert_true(rc.items[2].truncated)
  assert_eq(rc.stop_reason, Some("truncated_input"))
  assert_eq(cdx_fact(rc, "estimated_bitrate_bps"), Some("unknown"))
  assert_eq(cdx_fact(rc, "duration_ms"), Some("60"))
  // 只有魔数
  let only = @codecs.parse_codec(
    cdx_snap_amr_nb[0:6].to_owned(),
    limits=cdx_lim(),
  )
  assert_eq(cdx_fact(only, "frames"), Some("0"))
  assert_eq(only.stop_reason, None)
  // 多声道变体：只报魔数与通道数，不下钻帧
  let mc = b"#!AMR_MC1.0\n" +
    Bytes::from_array([2, 0, 0, 0]) +
    Bytes::make(20, 0x7C)
  let rm = @codecs.parse_codec(mc, limits=cdx_lim())
  assert_eq(rm.kind, "amr_nb")
  assert_eq(cdx_fact(rm, "multichannel"), Some("true"))
  assert_eq(cdx_fact(rm, "channels"), Some("2"))
  assert_eq(cdx_fact(rm, "frame_chain"), Some("not_parsed_multichannel"))
  assert_eq(rm.items.length(), 0)
  let mcw = b"#!AMR-WB_MC1.0\n" +
    Bytes::from_array([1, 0, 0, 0]) +
    Bytes::make(20, 0x44)
  assert_eq(
    cdx_fact(@codecs.parse_codec(mcw, limits=cdx_lim()), "band"),
    Some("wideband"),
  )
  // max_items
  assert_eq(
    @codecs.parse_codec(cdx_snap_amr_nb, limits=cdx_lim(items=2)).stop_reason,
    Some("max_items"),
  )
  // 识别
  assert_eq(@codecs.detect_codec(b"#!AMR\n"), "amr_nb")
  assert_eq(@codecs.detect_codec(b"#!AMR-WB\n"), "amr_wb")
  assert_eq(@codecs.detect_codec(b"#!AMRX\n"), "unknown")
  assert_eq(@codecs.detect_codec(b"#!AM"), "unknown")
}

// ======== PGS ========

///|
test "pgs: snapshot (2 display units, 1920x1080, rate code 0x10, PTS 90000/180000) — segment counts and sizes; bad magic / zero-size END / truncation / max_items" {
  let r = @codecs.parse_codec(cdx_snap_pgs, limits=cdx_lim())
  assert_eq(r.kind, "pgs")
  assert_eq(r.items.length(), 2)
  assert_eq(r.items[0].offset, 0L)
  assert_eq(r.items[0].size, 46L)
  assert_eq(cdx_field(r.items[0], "pts"), Some("90000"))
  assert_eq(cdx_field(r.items[0], "dts"), Some("90000"))
  assert_eq(cdx_field(r.items[0], "pts_seconds"), Some("1.000000000"))
  assert_eq(cdx_field(r.items[0], "segments"), Some("PCS:18 WDS:9 END:0"))
  assert_eq(r.items[1].offset, 46L)
  assert_eq(cdx_field(r.items[1], "pts"), Some("180000"))
  assert_eq(cdx_fact(r, "video_width"), Some("1920"))
  assert_eq(cdx_fact(r, "video_height"), Some("1080"))
  assert_eq(cdx_fact(r, "frame_rate_code"), Some("16"))
  assert_eq(cdx_fact(r, "composition_number"), Some("0"))
  assert_eq(cdx_fact(r, "composition_state"), Some("normal"))
  // 快照的合成 PCS：+9 palette_id = 1、+10 object_count = 0（按解码器偏移如实读出）
  assert_eq(cdx_fact(r, "palette_id"), Some("1"))
  assert_eq(cdx_fact(r, "object_count"), Some("0"))
  // 合成：palette_id = 2、object_count = 1（锁住 +9 / +10 两个偏移，防再读偏）
  let pc = b"PG" +
    Bytes::from_array([0, 0, 0, 1, 0, 0, 0, 1]) +
    Bytes::from_array([0x16, 0x00, 0x0B]) +
    Bytes::from_array([
      0x07, 0x80, 0x04, 0x38, 0x10, 0x00, 0x01, 0x00, 0x00, 0x02, 0x01,
    ]) +
    Bytes::from_array([0x80, 0x00, 0x00])
  let rp = @codecs.parse_codec(pc, limits=cdx_lim())
  assert_eq(cdx_fact(rp, "palette_id"), Some("2"))
  assert_eq(cdx_fact(rp, "object_count"), Some("1"))
  assert_eq(cdx_fact(rp, "composition_number"), Some("1"))
  assert_eq(cdx_fact(r, "display_units"), Some("2"))
  assert_eq(cdx_fact(r, "pcs_segments"), Some("2"))
  assert_eq(cdx_fact(r, "wds_segments"), Some("2"))
  assert_eq(cdx_fact(r, "pds_segments"), Some("0"))
  assert_eq(cdx_fact(r, "ods_segments"), Some("0"))
  assert_eq(cdx_fact(r, "end_segments"), Some("2"))
  assert_eq(cdx_fact(r, "first_pts"), Some("90000"))
  assert_eq(cdx_fact(r, "last_pts"), Some("180000"))
  assert_eq(r.stop_reason, None)
  guard @json.parse(@codecs.codec_to_json_string(r, indent=0)) is Object(_) else {
    fail("应为 JSON 对象")
  }
  // 合成：PDS + ODS + 未知段 + 没有 END 的截断单元
  let extra = cdx_snap_pgs[0:46].to_owned() +
    b"PG" +
    Bytes::from_array([0, 0x03, 0x0D, 0x40, 0, 0x02, 0xBF, 0x20]) +
    Bytes::from_array([0x14, 0x00, 0x04, 1, 2, 3, 4]) +
    Bytes::from_array([0x15, 0x00, 0x02, 9, 9]) +
    Bytes::from_array([0x99, 0x00, 0x01, 0]) +
    Bytes::from_array([0x80, 0x00, 0x00])
  let re = @codecs.parse_codec(extra, limits=cdx_lim())
  assert_eq(cdx_fact(re, "pds_segments"), Some("1"))
  assert_eq(cdx_fact(re, "ods_segments"), Some("1"))
  assert_eq(re.skipped, 1)
  assert_eq(
    cdx_field(re.items[1], "segments"),
    Some("PDS:4 ODS:2 unknown:1 END:0"),
  )
  // 坏魔数（第二个单元）
  let bad = cdx_snap_pgs.to_array()
  bad[46] = 0x58
  let rb = @codecs.parse_codec(Bytes::from_array(bad), limits=cdx_lim())
  assert_eq(rb.items.length(), 1)
  assert_eq(rb.stop_reason, Some("invalid"))
  // 段被截断（PCS 声明 18 只剩 5）
  let cut = cdx_snap_pgs[0:18].to_owned()
  let rc = @codecs.parse_codec(cut, limits=cdx_lim())
  assert_eq(rc.items.length(), 1)
  assert_true(rc.items[0].truncated)
  assert_eq(rc.stop_reason, Some("truncated_input"))
  // 不足 13 字节
  // 不足 13 字节：识别层不认 → unknown
  assert_eq(
    @codecs.parse_codec(cdx_snap_pgs[0:10].to_owned(), limits=cdx_lim()).kind,
    "unknown",
  )
  // 识别后 PCS 被截断
  assert_eq(
    @codecs.parse_codec(cdx_snap_pgs[0:15].to_owned(), limits=cdx_lim()).stop_reason,
    Some("truncated_input"),
  )
  // 没有 PCS：宽高未知
  let nopcs = b"PG" +
    Bytes::from_array([0, 0, 0, 1, 0, 0, 0, 1]) +
    Bytes::from_array([0x17, 0x00, 0x09, 0, 0, 0, 0, 0, 0, 0, 0, 0]) +
    Bytes::from_array([0x80, 0x00, 0x00])
  let rn = @codecs.parse_codec(nopcs, limits=cdx_lim())
  assert_eq(cdx_fact(rn, "video_width"), Some("unknown"))
  assert_eq(cdx_fact(rn, "end_segments"), Some("1"))
  // max_items
  assert_eq(
    @codecs.parse_codec(cdx_snap_pgs, limits=cdx_lim(items=1)).stop_reason,
    Some("max_items"),
  )
  assert_eq(
    @codecs.detect_codec(b"PG\x00\x00\x00\x00\x00\x00\x00\x00\x16\x00\x00"),
    "pgs",
  )
  assert_eq(
    @codecs.detect_codec(b"PX\x00\x00\x00\x00\x00\x00\x00\x00\x16\x00\x00"),
    "unknown",
  )
  // PG 但首段类型非法（0x99）→ unknown；合法集合 {0x14,0x15,0x16,0x17,0x80}
  assert_eq(
    @codecs.detect_codec(b"PG\x00\x00\x00\x01\x00\x00\x00\x01\x99\x00\x00"),
    "unknown",
  )
  assert_eq(
    @codecs.detect_codec(b"PG\x00\x00\x00\x01\x00\x00\x00\x01\x14\x00\x04"),
    "pgs",
  )
  assert_eq(
    @codecs.detect_codec(b"PG\x00\x00\x00\x01\x00\x00\x00\x01\x15\x00\x04"),
    "pgs",
  )
  assert_eq(
    @codecs.detect_codec(b"PG\x00\x00\x00\x01\x00\x00\x00\x01\x17\x00\x04"),
    "pgs",
  )
  assert_eq(
    @codecs.detect_codec(b"PG\x00\x00\x00\x01\x00\x00\x00\x01\x80\x00\x00"),
    "pgs",
  )
}

// ======== VobSub 索引 ========

///|
test "vobsub idx: snapshot — size, 16-entry palette (bbggrr), tracks en/0 de/1, 3 cues with hex filepos, first/last time; comments skipped; bad lines; non-ASCII; limits" {
  let r = @codecs.parse_codec(cdx_snap_idx, limits=cdx_lim())
  assert_eq(r.kind, "vobsub_idx")
  assert_eq(
    cdx_fact(r, "header"),
    Some("# VobSub index file, v7 (do not modify this line!)"),
  )
  assert_eq(cdx_fact(r, "lines"), Some("10"))
  assert_eq(cdx_fact(r, "size"), Some("720x480"))
  assert_eq(cdx_fact(r, "palette_entries"), Some("16"))
  assert_eq(
    cdx_fact(r, "palette_bbggrr"),
    Some(
      "0x00FFFFFF 0x00000000 0x00FF0000 0x000000FF 0x0000FFFF 0x00FF00FF 0x0000FF00 0x00FFFF00 0x00808080 0x00C0C0C0 0x00008080 0x00800080 0x00808000 0x00800000 0x00000080 0x00404040",
    ),
  )
  assert_eq(
    cdx_fact(r, "custom_colors"),
    Some("OFF, tridx: 0000, colors: 000000, 000000, 000000, 000000"),
  )
  assert_eq(cdx_fact(r, "tracks"), Some("2"))
  assert_eq(cdx_fact(r, "track_list"), Some("0:en 1:de"))
  assert_eq(cdx_fact(r, "cues"), Some("3"))
  assert_eq(cdx_fact(r, "first_time_ms"), Some("1000"))
  assert_eq(cdx_fact(r, "last_time_ms"), Some("4000"))
  assert_eq(cdx_fact(r, "first_filepos"), Some("0"))
  assert_eq(cdx_fact(r, "last_filepos"), Some("9320"))
  assert_eq(r.items.length(), 5)
  assert_eq(r.items[0].kind, "track")
  assert_eq(cdx_field(r.items[0], "language"), Some("en"))
  assert_eq(cdx_field(r.items[1], "index"), Some("1"))
  assert_eq(r.items[2].kind, "cue")
  assert_eq(cdx_field(r.items[2], "time_ms"), Some("1000"))
  assert_eq(cdx_field(r.items[3], "time_ms"), Some("2500"))
  assert_eq(cdx_field(r.items[3], "filepos"), Some("4660"))
  assert_eq(cdx_field(r.items[3], "filepos_hex"), Some("0x00001234"))
  assert_eq(cdx_field(r.items[4], "time_ms"), Some("4000"))
  // 注释行计入 skipped
  assert_eq(r.skipped, 1)
  assert_eq(r.stop_reason, None)
  guard @json.parse(@codecs.codec_to_json_string(r, indent=0)) is Object(_) else {
    fail("应为 JSON 对象")
  }
  // 大端序 / 高位：filepos 0xFFFFFFFFFFFF（48 位）与时间 99:59:59:999
  let big = b"# VobSub index file, v7\nid: ja, index: 7\ntimestamp: 99:59:59:999, filepos: ffffffffffff\n"
  let rb = @codecs.parse_codec(big, limits=cdx_lim())
  assert_eq(cdx_field(rb.items[1], "time_ms"), Some("359999999"))
  assert_eq(cdx_field(rb.items[1], "filepos"), Some("281474976710655"))
  // 非法时间 / filepos / id 行 → skipped，不猜
  let bad = b"# VobSub index file\nid: xx\nid: en, index: abc\ntimestamp: 00:70:00:000, filepos: 5\ntimestamp: 00:00:01:000, filepos: zz\nsize: abc\npalette: zz0000, 000000\n"
  let rbad = @codecs.parse_codec(bad, limits=cdx_lim())
  assert_eq(cdx_fact(rbad, "size"), Some("unknown"))
  assert_eq(cdx_fact(rbad, "palette_entries"), Some("1"))
  assert_eq(cdx_fact(rbad, "tracks"), Some("0"))
  assert_eq(cdx_fact(rbad, "cues"), Some("0"))
  assert_eq(rbad.skipped, 6)
  // 非 ASCII → invalid
  let na = b"# VobSub index file\nid: e\xC3\xA9, index: 0\n"
  let rna = @codecs.parse_codec(na, limits=cdx_lim())
  assert_eq(rna.stop_reason, Some("invalid"))
  assert_eq(cdx_fact(rna, "text"), Some("non_ascii"))
  // 首行不对 → invalid
  // 首行不对：识别层不认 → unknown
  assert_eq(@codecs.parse_codec(b"# hello\n", limits=cdx_lim()).kind, "unknown")
  // max_line / max_items
  let longline = b"# VobSub index file\n" + Bytes::make(5000, 0x61) + b"\n"
  assert_eq(
    @codecs.parse_codec(longline, limits=cdx_lim()).stop_reason,
    Some("max_line"),
  )
  let many = b"# VobSub index file\nid: en, index: 0\nid: de, index: 1\nid: fr, index: 2\n"
  assert_eq(
    @codecs.parse_codec(many, limits=cdx_lim(items=2)).stop_reason,
    Some("max_items"),
  )
  // CRLF 行尾
  let crlf = b"# VobSub index file\r\nsize: 720x576\r\nid: en, index: 0\r\n"
  let rc = @codecs.parse_codec(crlf, limits=cdx_lim())
  assert_eq(cdx_fact(rc, "size"), Some("720x576"))
  assert_eq(cdx_fact(rc, "tracks"), Some("1"))
  assert_eq(@codecs.detect_codec(b"# VobSub index file, v7\n"), "vobsub_idx")
  assert_eq(@codecs.detect_codec(b"# VobSub index"), "unknown")
}

// ======== 公共入口与渲染 ========

///|
test "parse_codec dispatch and detect_codec for all families; unknown returns empty facts; text layout; JSON key order" {
  assert_eq(@codecs.parse_codec(cdx_snap_wv2).kind, "wavpack")
  assert_eq(@codecs.parse_codec(cdx_snap_ape).kind, "ape")
  assert_eq(@codecs.parse_codec(cdx_snap_dsf).kind, "dsf")
  assert_eq(@codecs.parse_codec(cdx_snap_dff).kind, "dsdiff")
  assert_eq(@codecs.parse_codec(cdx_snap_amr_nb).kind, "amr_nb")
  assert_eq(@codecs.parse_codec(cdx_snap_amr_wb).kind, "amr_wb")
  assert_eq(@codecs.parse_codec(cdx_snap_pgs).kind, "pgs")
  assert_eq(@codecs.parse_codec(cdx_snap_idx).kind, "vobsub_idx")
  let unk = @codecs.parse_codec(b"nothing here at all")
  assert_eq(unk.kind, "unknown")
  assert_eq(unk.facts.length(), 0)
  assert_eq(unk.items.length(), 0)
  assert_eq(unk.stop_reason, None)
  assert_eq(unk.bytes_analyzed, 19L)
  assert_eq(@codecs.detect_codec(b""), "unknown")
  assert_eq(@codecs.detect_codec(b"wvp"), "unknown")
  assert_eq(@codecs.detect_codec(b"#!AMR_MC1.0\n"), "amr_nb")
  // 文本首行与缩进
  let t = @codecs.codec_to_text(@codecs.parse_codec(cdx_snap_pgs))
  assert_true(
    t.has_prefix(
      "[pgs] total_size=92 bytes_analyzed=92 items=2 skipped=0 schema_version=1.0\n",
    ),
  )
  assert_true(t.contains("  [0000002E] display_unit size=46\n"))
  let tt = @codecs.codec_to_text(
    @codecs.parse_codec(cdx_snap_amr_nb[0:40].to_owned()),
  )
  assert_true(
    tt.contains(
      " truncated=true stop_reason=truncated_input schema_version=1.0\n",
    ),
  )
  // JSON 键序
  let js = @codecs.codec_to_json_string(
    @codecs.parse_codec(cdx_snap_ape),
    indent=0,
  )
  assert_true(
    js.contains(
      "\"schema_version\":\"1.0\",\"kind\":\"ape\",\"total_size\":180,\"bytes_analyzed\":80,",
    ),
  )
  assert_true(
    js.contains(
      "\"skipped\":0,\"truncated\":false,\"stop_reason\":null,\"facts\":{",
    ),
  )
  assert_eq(@codecs.codecs_schema_version, "1.0")
}

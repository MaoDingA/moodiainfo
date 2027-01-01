///|
// trace_ext_wbtest.mbt — 六种新容器族的白盒测试（纯同步，四目标含 wasm-gc 全跑；本包黑盒依赖图不支持 wasm 系后端，故用白盒；真实样本头部快照 + 合成反例，不读写磁盘）。
// 真实快照的每个字段值都与 Python 逐字节核对过的偏移一致。

///|
/// 十六进制文本 → Bytes（快照用）
fn tgx_hex(s : String) -> Bytes {
  let out : Array[Byte] = []
  let mut i = 0
  while i + 1 < s.length() {
    let hi = tgx_nib(s[i].to_int())
    let lo = tgx_nib(s[i + 1].to_int())
    out.push(((hi << 4) | lo).to_byte())
    i += 2
  }
  Bytes::from_array(out)
}

///|
fn tgx_nib(c : Int32) -> Int32 {
  if c >= 0x30 && c <= 0x39 {
    c - 0x30
  } else if c >= 0x61 && c <= 0x66 {
    c - 0x61 + 10
  } else {
    c - 0x41 + 10
  }
}

///|
fn tgx_field(n : TraceNode, key : String) -> String? {
  for f in n.fields {
    if f.key == key {
      return Some(f.value)
    }
  }
  None
}

///|
fn tgx_names(nodes : Array[TraceNode]) -> Array[String] {
  nodes.map(fn(n) { n.name })
}

///|
fn tgx_default_limits() -> TraceLimits {
  { max_depth: 16, max_nodes: 4096, max_bytes: 0L, }
}

// ---------- MPEG-TS / M2TS ----------

///|
test "mpegts: real snapshot packets — pid / pusi / tei / prio / tsc / afc / cc; 188-byte stride; max_nodes stop; bad sync → invalid" {
  let rep = trace_bytes(trx_snap_ts, limits=tgx_default_limits())
  assert_eq(rep.format, "mpegts")
  assert_eq(rep.nodes.length(), 4)
  assert_false(rep.truncated)
  let p0 = rep.nodes[0]
  assert_eq(p0.kind, "packet")
  assert_eq(p0.name, "ts_packet")
  assert_eq(p0.offset, 0L)
  assert_eq(p0.size, 188L)
  assert_eq(p0.header_size, 4)
  assert_eq(tgx_field(p0, "pid"), Some("17"))
  assert_eq(tgx_field(p0, "payload_unit_start_indicator"), Some("1"))
  assert_eq(tgx_field(p0, "transport_error_indicator"), Some("0"))
  assert_eq(tgx_field(p0, "transport_priority"), Some("0"))
  assert_eq(tgx_field(p0, "transport_scrambling_control"), Some("0"))
  assert_eq(tgx_field(p0, "adaptation_field_control"), Some("1"))
  assert_eq(tgx_field(p0, "continuity_counter"), Some("0"))
  assert_eq(tgx_field(p0, "arrival_ts"), None)
  // pkt1：PAT（pid 0）
  assert_eq(rep.nodes[1].offset, 188L)
  assert_eq(tgx_field(rep.nodes[1], "pid"), Some("0"))
  // pkt3：PMT（pid 256）、带自适应字段（afc=3）
  assert_eq(rep.nodes[3].offset, 564L)
  assert_eq(tgx_field(rep.nodes[3], "pid"), Some("256"))
  assert_eq(tgx_field(rep.nodes[3], "adaptation_field_control"), Some("3"))
  assert_eq(tgx_field(rep.nodes[3], "payload_unit_start_indicator"), Some("1"))
  // 节点上限
  let limited = trace_bytes(trx_snap_ts, limits={
    max_depth: 16,
    max_nodes: 2,
    max_bytes: 0L,
  })
  assert_eq(limited.nodes.length(), 2)
  assert_eq(limited.stop_reason, Some("max_nodes"))
  assert_true(limited.truncated)
  // 尾随不足一个包（至少三个完整包才会识别）
  let odd = trace_bytes(
    trx_snap_ts[0:700].to_owned(),
    limits=tgx_default_limits(),
  )
  assert_eq(odd.nodes.length(), 3)
  assert_eq(odd.stop_reason, Some("truncated_input"))
  // 不足三包：不识别
  assert_eq(
    trace_bytes(trx_snap_ts[0:400].to_owned(), limits=tgx_default_limits()).format,
    "unknown",
  )
  // 第四个包同步字节坏：前三个包的同步保留（仍识别为 mpegts），解析三个包后 invalid
  let bad = trx_snap_ts.to_array()
  bad[564] = 0x46
  let bad_rep = trace_bytes(Bytes::from_array(bad), limits=tgx_default_limits())
  assert_eq(bad_rep.format, "mpegts")
  assert_eq(bad_rep.nodes.length(), 3)
  assert_eq(bad_rep.stop_reason, Some("invalid"))
  // 第二个包同步字节坏：三同步条件不满足，不识别
  let bad2 = trx_snap_ts.to_array()
  bad2[188] = 0x46
  assert_eq(detect_format(Bytes::from_array(bad2)[:]), "unknown")
  // 第一个包同步字节坏：detect_format 不认
  let bad0 = trx_snap_ts.to_array()
  bad0[0] = 0x46
  assert_eq(detect_format(Bytes::from_array(bad0)[:]), "unknown")
  // 正好三个完整包：识别；差一个字节：不认
  assert_eq(detect_format(trx_snap_ts[0:564]), "mpegts")
  assert_eq(detect_format(trx_snap_ts[0:563]), "unknown")
  // JSON 良构
  guard @json.parse(trace_to_json_string(rep, indent=0)) is Object(_) else {
    fail("应为 JSON 对象")
  }
}

///|
test "m2ts: real snapshot — 192-byte packets with 4-byte arrival timestamp; 188-byte TS is not misdetected as m2ts" {
  let rep = trace_bytes(trx_snap_m2ts, limits=tgx_default_limits())
  assert_eq(rep.format, "m2ts")
  assert_eq(rep.nodes.length(), 3)
  let p0 = rep.nodes[0]
  assert_eq(p0.name, "m2ts_packet")
  assert_eq(p0.size, 192L)
  assert_eq(p0.header_size, 8)
  assert_eq(tgx_field(p0, "arrival_ts"), Some("0"))
  assert_eq(tgx_field(p0, "pid"), Some("17"))
  assert_eq(tgx_field(rep.nodes[1], "arrival_ts"), Some("3003"))
  assert_eq(tgx_field(rep.nodes[2], "arrival_ts"), Some("6006"))
  // 样本的大端到达时间戳是构造出来的（每包递增 3003）；解码器实现只跳过这 4 字节，时钟基准不由本包判定
  assert_eq(rep.nodes[2].offset, 384L)
  assert_eq(rep.stop_reason, None)
  // 188 字节 TS 不会被当成 M2TS（+4 不是 0x47）
  assert_eq(detect_format(trx_snap_ts[:]), "mpegts")
  // 192 字节但 +4 坏 → 看是否 188 对齐（0x47 在 0 仍是 TS；这里 0 处是时间戳 0 → unknown）
  let bad = trx_snap_m2ts.to_array()
  bad[4] = 0x46
  assert_eq(detect_format(Bytes::from_array(bad)[:]), "unknown")
}

// ---------- MXF ----------

///|
test "mxf: real snapshot — header partition / fill / primer / preface / identification with UL hex, BER bytes, partition status" {
  let rep = trace_bytes(trx_snap_mxf, limits=tgx_default_limits())
  assert_eq(rep.format, "mxf")
  assert_eq(rep.stop_reason, None)
  assert_eq(tgx_names(rep.nodes), [
    "header_partition", "klv_fill", "primer_pack", "klv_fill", "preface_metadata",
    "identification_metadata",
  ])
  let hp = rep.nodes[0]
  assert_eq(hp.kind, "klv")
  assert_eq(hp.offset, 0L)
  assert_eq(hp.size, 156L)
  assert_eq(hp.header_size, 20)
  assert_eq(tgx_field(hp, "ul"), Some("060E2B34020501010D01020101020400"))
  assert_eq(tgx_field(hp, "ber_length_bytes"), Some("4"))
  assert_eq(tgx_field(hp, "partition_status"), Some("closed-complete"))
  let fill = rep.nodes[1]
  assert_eq(fill.offset, 156L)
  assert_eq(fill.size, 356L)
  assert_eq(fill.header_size, 20)
  assert_eq(tgx_field(fill, "ul"), Some("060E2B34010101020301021001000000"))
  assert_eq(tgx_field(fill, "fill"), Some("true"))
  let primer = rep.nodes[2]
  assert_eq(primer.offset, 512L)
  assert_eq(primer.size, 1827L)
  assert_eq(primer.header_size, 19)
  assert_eq(tgx_field(primer, "ber_length_bytes"), Some("3"))
  assert_eq(tgx_field(primer, "partition_status"), None)
  let preface = rep.nodes[4]
  assert_eq(preface.offset, 2560L)
  assert_eq(preface.size, 204L)
  assert_eq(tgx_field(preface, "ber_length_bytes"), Some("2"))
  let ident = rep.nodes[5]
  assert_eq(ident.offset, 2764L)
  assert_eq(ident.size, 216L)
  assert_eq(ident.header_size, 18)
  // 末尾刚好到输入末尾
  assert_eq(ident.offset + ident.size, trx_snap_mxf.length().to_int64())
  // 文本首行
  assert_true(
    trace_to_text(rep).has_prefix(
      "format=mxf total_size=2980 bytes_analyzed=2980 nodes=6 truncated=false schema_version=1.0\n",
    ),
  )
  // JSON 良构
  guard @json.parse(trace_to_json_string(rep, indent=0)) is Object(_) else {
    fail("应为 JSON 对象")
  }
}

///|
test "mxf: body / footer partition names, essence element rule, unknown UL → klv; BER indefinite / > 8 bytes / non-KLV → invalid; overrun → truncated" {
  // 合成：body partition（key 0D 01 02 01 01 03 04 00）、footer（…04 04 00）、System Metadata Pack、GC essence、未知 UL
  let mk = fn(
    key : Array[Int32],
    ber : Array[Int32],
    body_len : Int32,
  ) -> Bytes {
    let arr : Array[Byte] = []
    for b in key {
      arr.push(b.to_byte())
    }
    for b in ber {
      arr.push(b.to_byte())
    }
    Bytes::from_array(arr) + Bytes::make(body_len, 0)
  }
  let base = [0x06, 0x0E, 0x2B, 0x34]
  // BER 0x88 = 后续 8 字节（长形式最长）
  let body = mk(
      base +
      [0x02, 0x05, 0x01, 0x01, 0x0D, 0x01, 0x02, 0x01, 0x01, 0x03, 0x04, 0x00],
      [0x88, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x80],
      128,
    ) +
    mk(
      base +
      [0x02, 0x05, 0x01, 0x01, 0x0D, 0x01, 0x02, 0x01, 0x01, 0x04, 0x03, 0x00],
      [0x88, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x10],
      16,
    ) +
    mk(
      base +
      [0x02, 0x05, 0x01, 0x01, 0x0D, 0x01, 0x03, 0x01, 0x04, 0x01, 0x01, 0x00],
      [0x84, 0x00, 0x00, 0x00, 0x20],
      32,
    ) +
    mk(
      base +
      [0x04, 0x03, 0x01, 0x01, 0x0D, 0x01, 0x03, 0x01, 0x04, 0x01, 0x02, 0x01],
      [0x81, 0x08],
      8,
    ) +
    mk(
      base + [0x01, 0x02, 0x01, 0x01, 0x0D, 0x01, 0x03, 0x01, 0x15, 0x05, 0x00],
      [0x81, 0x04],
      4,
    ) +
    mk(
      base +
      [0x53, 0x01, 0x01, 0x01, 0x01, 0x01, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF],
      [0x82, 0x00, 0x02],
      2,
    )
  let rep = trace_bytes(body, limits=tgx_default_limits())
  assert_eq(rep.format, "mxf")
  assert_eq(tgx_names(rep.nodes), [
    "body_partition", "footer_partition", "system_metadata_pack", "essence_element",
    "essence_element", "klv",
  ])
  assert_eq(rep.nodes[0].header_size, 25)
  assert_eq(
    tgx_field(rep.nodes[0], "partition_status"),
    Some("closed-complete"),
  )
  assert_eq(
    tgx_field(rep.nodes[1], "partition_status"),
    Some("closed-incomplete"),
  )
  assert_eq(tgx_field(rep.nodes[2], "ber_length_bytes"), Some("5"))
  assert_eq(tgx_field(rep.nodes[3], "ber_length_bytes"), Some("2"))
  assert_eq(
    tgx_field(rep.nodes[3], "ul"),
    Some("060E2B34040301010D01030104010201"),
  )
  assert_eq(rep.nodes[5].header_size, 19)
  assert_eq(rep.stop_reason, None)
  // BER 不定长 → invalid
  let indef = mk(
    base +
    [0x01, 0x01, 0x01, 0x02, 0x03, 0x01, 0x02, 0x10, 0x01, 0x00, 0x00, 0x00],
    [0x80],
    8,
  )
  let ri = trace_bytes(indef, limits=tgx_default_limits())
  assert_eq(ri.nodes.length(), 0)
  assert_eq(ri.stop_reason, Some("invalid"))
  // BER 后续字节数 > 8（0x89）→ invalid
  let b9 = mk(
    base +
    [0x01, 0x01, 0x01, 0x02, 0x03, 0x01, 0x02, 0x10, 0x01, 0x00, 0x00, 0x00],
    [0x89, 0, 0, 0, 0, 0, 0, 0, 0, 0],
    8,
  )
  assert_eq(
    trace_bytes(b9, limits=tgx_default_limits()).stop_reason,
    Some("invalid"),
  )
  // 不以 06 0E 2B 34 起 → detect 不认
  assert_eq(detect_format(b9[0:0]), "unknown")
  let notklv = Bytes::make(32, 0x5A)
  assert_eq(detect_format(notklv[:]), "unknown")
  // 越界 → truncated_input
  let over = mk(
    base +
    [0x01, 0x01, 0x01, 0x02, 0x03, 0x01, 0x02, 0x10, 0x01, 0x00, 0x00, 0x00],
    [0x84, 0x00, 0x01, 0x00, 0x00],
    16,
  )
  let ro = trace_bytes(over, limits=tgx_default_limits())
  assert_eq(ro.nodes.length(), 1)
  assert_true(ro.nodes[0].truncated)
  assert_eq(ro.stop_reason, Some("truncated_input"))
  // 不足 17 字节 → truncated_input
  assert_eq(
    trace_bytes(trx_snap_mxf[0:10].to_owned(), limits=tgx_default_limits()).stop_reason,
    Some("truncated_input"),
  )
  // max_nodes
  assert_eq(
    trace_bytes(trx_snap_mxf, limits={
      max_depth: 16,
      max_nodes: 3,
      max_bytes: 0L,
    }).stop_reason,
    Some("max_nodes"),
  )
}

// ---------- ASF ----------

///|
test "asf: real snapshot — header object with 6 named children, data object truncated by snapshot; size < 24 / u64 ≥ 2^63 → invalid; child_count" {
  let rep = trace_bytes(trx_snap_asf, limits=tgx_default_limits())
  assert_eq(rep.format, "asf")
  assert_eq(rep.nodes.length(), 2)
  let hdr = rep.nodes[0]
  assert_eq(hdr.kind, "object")
  assert_eq(hdr.name, "header_object")
  assert_eq(hdr.size, 757L)
  assert_eq(hdr.header_size, 24)
  assert_eq(tgx_field(hdr, "guid"), Some("3026B2758E66CF11A6D900AA0062CE6C"))
  assert_eq(tgx_field(hdr, "child_count"), Some("6"))
  assert_eq(tgx_names(hdr.children), [
    "file_properties", "head1_guid", "extended_content_description", "stream_properties",
    "stream_properties", "codec_list",
  ])
  assert_eq(hdr.children[0].offset, 30L)
  assert_eq(hdr.children[0].size, 104L)
  assert_eq(hdr.children[3].offset, 388L)
  assert_eq(hdr.children[4].offset, 521L)
  assert_eq(hdr.children[5].offset, 635L)
  assert_eq(hdr.children[5].size, 122L)
  // 快照只含 data 对象的 24 字节头：裁短
  let data = rep.nodes[1]
  assert_eq(data.name, "data_object")
  assert_eq(data.offset, 757L)
  assert_eq(data.size, 24L)
  assert_true(data.truncated)
  assert_eq(tgx_field(data, "guid"), Some("3626B2758E66CF11A6D900AA0062CE6C"))
  assert_eq(rep.stop_reason, Some("truncated_input"))
  // JSON 良构
  guard @json.parse(trace_to_json_string(rep, indent=0)) is Object(_) else {
    fail("应为 JSON 对象")
  }
  // size < 24 → invalid
  let small = trx_snap_asf[0:40].to_array()
  small[16] = 0x17
  small[17] = 0x00
  let rs = trace_bytes(Bytes::from_array(small), limits=tgx_default_limits())
  assert_eq(rs.nodes.length(), 0)
  assert_eq(rs.stop_reason, Some("invalid"))
  // u64 size ≥ 2^63：高位置 1 → 不窄化、不强转，invalid
  let huge = trx_snap_asf[0:40].to_array()
  huge[23] = 0x80
  let rh = trace_bytes(Bytes::from_array(huge), limits=tgx_default_limits())
  assert_eq(rh.nodes.length(), 0)
  assert_eq(rh.stop_reason, Some("invalid"))
  // 不足 24 字节
  assert_eq(
    trace_bytes(trx_snap_asf[0:20].to_owned(), limits=tgx_default_limits()).stop_reason,
    Some("truncated_input"),
  )
  // 识别：前 4 字节同但后 12 字节不同 → unknown
  let wrong = trx_snap_asf[0:24].to_array()
  wrong[15] = 0x00
  assert_eq(detect_format(Bytes::from_array(wrong)[:]), "unknown")
  // max_depth 1：header 的子对象不再列
  let shallow = trace_bytes(trx_snap_asf, limits={
    max_depth: 1,
    max_nodes: 4096,
    max_bytes: 0L,
  })
  // 根为深度 0，子对象为深度 1 → 允许；深度 2 才会停。这里 header 的子仍列出
  assert_eq(shallow.nodes[0].children.length(), 6)
}

// ---------- Ogg ----------

///|
test "ogg: real snapshot pages — flags, granule (signed), serial (unsigned), seq, crc, segments, payload; crc verified; bad crc / non-OggS / truncated" {
  let rep = trace_bytes(trx_snap_ogg, limits=tgx_default_limits())
  assert_eq(rep.format, "ogg")
  assert_eq(rep.nodes.length(), 2)
  let p0 = rep.nodes[0]
  assert_eq(p0.kind, "page")
  assert_eq(p0.name, "ogg_page")
  assert_eq(p0.size, 79L)
  assert_eq(p0.header_size, 28)
  assert_eq(tgx_field(p0, "version"), Some("0"))
  assert_eq(tgx_field(p0, "header_type"), Some("2"))
  assert_eq(tgx_field(p0, "bos"), Some("true"))
  assert_eq(tgx_field(p0, "eos"), Some("false"))
  assert_eq(tgx_field(p0, "continued"), Some("false"))
  assert_eq(tgx_field(p0, "granule_position"), Some("0"))
  assert_eq(tgx_field(p0, "serial_number"), Some("1964571910"))
  assert_eq(tgx_field(p0, "page_sequence_number"), Some("0"))
  assert_eq(tgx_field(p0, "crc_checksum"), Some("0xDA4C5089"))
  assert_eq(tgx_field(p0, "segment_count"), Some("1"))
  assert_eq(tgx_field(p0, "total_payload_size"), Some("51"))
  assert_eq(tgx_field(p0, "crc_ok"), Some("true"))
  let p1 = rep.nodes[1]
  assert_eq(p1.offset, 79L)
  assert_eq(p1.size, 81L)
  assert_eq(tgx_field(p1, "header_type"), Some("0"))
  assert_eq(tgx_field(p1, "page_sequence_number"), Some("1"))
  assert_eq(tgx_field(p1, "crc_ok"), Some("true"))
  assert_eq(rep.stop_reason, None)
  // 坏 CRC：第二页 crc 字节改一位 → 第一页仍解析，然后 invalid，crc_ok=false 留在坏页上
  let bad = trx_snap_ogg.to_array()
  bad[79 + 22] = 0x00
  let rb = trace_bytes(Bytes::from_array(bad), limits=tgx_default_limits())
  assert_eq(rb.nodes.length(), 2)
  assert_eq(tgx_field(rb.nodes[1], "crc_ok"), Some("false"))
  assert_eq(rb.stop_reason, Some("invalid"))
  assert_true(rb.truncated)
  // 非 OggS → invalid（detect 不认）
  let notogg = trx_snap_ogg.to_array()
  notogg[0] = 0x58
  assert_eq(detect_format(Bytes::from_array(notogg)[:]), "unknown")
  // 截断：不足 27 字节
  assert_eq(
    trace_bytes(trx_snap_ogg[0:20].to_owned(), limits=tgx_default_limits()).stop_reason,
    Some("truncated_input"),
  )
  // 截断：声明载荷超出输入
  let cut = trx_snap_ogg[0:60].to_owned()
  let rc = trace_bytes(cut, limits=tgx_default_limits())
  assert_eq(rc.nodes.length(), 1)
  assert_true(rc.nodes[0].truncated)
  assert_eq(rc.stop_reason, Some("truncated_input"))
  // 无符号 serial：构造 serial = 0xFFFFFFFF 的页（CRC 不匹配也先报 serial）
  let page = trx_snap_ogg[0:79].to_array()
  for i in 0..<4 {
    page[14 + i] = 0xFF
  }
  let ru = trace_bytes(Bytes::from_array(page), limits=tgx_default_limits())
  assert_eq(tgx_field(ru.nodes[0], "serial_number"), Some("4294967295"))
  // 有符号 granule：构造 -1
  for i in 0..<8 {
    page[6 + i] = 0xFF
  }
  let rg = trace_bytes(Bytes::from_array(page), limits=tgx_default_limits())
  assert_eq(tgx_field(rg.nodes[0], "granule_position"), Some("-1"))
  // max_nodes
  assert_eq(
    trace_bytes(trx_snap_ogg, limits={
      max_depth: 16,
      max_nodes: 1,
      max_bytes: 0L,
    }).stop_reason,
    Some("max_nodes"),
  )
}

// ---------- FLV ----------

///|
test "flv: real snapshot — header fields, PreviousTagSize0, tags with type / size / timestamp (BE24 + ext) / stream_id / previous_tag_size_after" {
  let rep = trace_bytes(trx_snap_flv, limits=tgx_default_limits())
  assert_eq(rep.format, "flv")
  assert_eq(rep.nodes.length(), 1)
  let hdr = rep.nodes[0]
  assert_eq(hdr.kind, "header")
  assert_eq(hdr.name, "flv_header")
  assert_eq(hdr.size, 13L)
  assert_eq(hdr.header_size, 9)
  assert_eq(tgx_field(hdr, "version"), Some("1"))
  assert_eq(tgx_field(hdr, "flags"), Some("5"))
  assert_eq(tgx_field(hdr, "has_audio"), Some("true"))
  assert_eq(tgx_field(hdr, "has_video"), Some("true"))
  assert_eq(tgx_field(hdr, "data_offset"), Some("9"))
  assert_eq(tgx_field(hdr, "previous_tag_size0"), Some("0"))
  assert_eq(tgx_names(hdr.children), ["script", "audio", "audio", "video"])
  let t0 = hdr.children[0]
  assert_eq(t0.kind, "tag")
  assert_eq(t0.offset, 13L)
  assert_eq(t0.size, 303L)
  assert_eq(t0.header_size, 11)
  assert_eq(tgx_field(t0, "tag_type"), Some("18"))
  assert_eq(tgx_field(t0, "data_size"), Some("292"))
  assert_eq(tgx_field(t0, "timestamp"), Some("0"))
  assert_eq(tgx_field(t0, "stream_id"), Some("0"))
  assert_eq(tgx_field(t0, "previous_tag_size_after"), Some("303"))
  assert_eq(hdr.children[1].offset, 320L)
  assert_eq(hdr.children[1].size, 18L)
  assert_eq(hdr.children[2].offset, 342L)
  assert_eq(hdr.children[2].size, 269L)
  assert_eq(tgx_field(hdr.children[2], "previous_tag_size_after"), Some("269"))
  // 快照末尾：第三个 Tag 的 PreviousTagSize 之后还有第 4 个 Tag（video）的 11 字节头
  assert_eq(hdr.children[2].offset + hdr.children[2].size + 4L, 615L)
  assert_eq(hdr.children.length(), 4)
  let video = hdr.children[3]
  assert_eq(video.name, "video")
  assert_eq(video.offset, 615L)
  assert_eq(video.header_size, 11)
  assert_eq(tgx_field(video, "tag_type"), Some("9"))
  assert_eq(tgx_field(video, "data_size"), Some("6290"))
  // timestamp：24 位大端 + 扩展字节 << 24（文件字节 00 00 17 00 → 23 ms）
  assert_eq(tgx_field(video, "timestamp"), Some("23"))
  assert_eq(tgx_field(video, "stream_id"), Some("0"))
  assert_true(video.truncated)
  assert_eq(tgx_field(video, "previous_tag_size_after"), None)
  assert_eq(rep.stop_reason, Some("truncated_input"))
  assert_true(rep.truncated)
  // 坏魔数 / 短头
  assert_eq(detect_format(b"FLX\x01\x05"), "unknown")
  assert_eq(trace_bytes(b"FLV\x01", limits=tgx_default_limits()).format, "flv")
  assert_eq(
    trace_bytes(b"FLV\x01", limits=tgx_default_limits()).stop_reason,
    Some("truncated_input"),
  )
  // data_size 越界
  let over_f = trx_snap_flv[0:24].to_array()
  over_f[14] = 0xFF
  let ro = trace_bytes(Bytes::from_array(over_f), limits=tgx_default_limits())
  assert_eq(ro.nodes[0].children.length(), 1)
  assert_true(ro.nodes[0].children[0].truncated)
  // PreviousTagSize 之后不足：只记到 Tag
  // 320 字节正好是第一个 Tag 的 PreviousTagSize 之后：完整
  let tail = trx_snap_flv[0:320].to_owned()
  let rt = trace_bytes(tail, limits=tgx_default_limits())
  assert_eq(rt.nodes[0].children.length(), 1)
  assert_eq(rt.stop_reason, None)
  // 318 字节：PreviousTagSize 只到一半 → truncated_input
  let tail2 = trx_snap_flv[0:318].to_owned()
  let rt2 = trace_bytes(tail2, limits=tgx_default_limits())
  assert_eq(rt2.nodes[0].children.length(), 1)
  assert_eq(rt2.stop_reason, Some("truncated_input"))
  // JSON 良构
  guard @json.parse(trace_to_json_string(rep, indent=0)) is Object(_) else {
    fail("应为 JSON 对象")
  }
  // 大端合成用例：ts 字节 01 02 03 + 扩展 00 → 66051；扩展 0x80 → 2147549699（无符号 32 位，不溢出）
  let mk_tag = fn(ts : Array[Int32], ext : Int32) -> Bytes {
    let arr : Array[Byte] = [
      8,
      0,
      0,
      1,
      ts[0].to_byte(),
      ts[1].to_byte(),
      ts[2].to_byte(),
      ext.to_byte(),
      0,
      0,
      0,
      0,
    ]
    b"FLV\x01\x05\x00\x00\x00\x09\x00\x00\x00\x00" +
    Bytes::from_array(arr) +
    Bytes::from_array([0, 0, 0, 12])
  }
  let r1 = trace_bytes(
    mk_tag([0x01, 0x02, 0x03], 0),
    limits=tgx_default_limits(),
  )
  assert_eq(tgx_field(r1.nodes[0].children[0], "timestamp"), Some("66051"))
  let r2 = trace_bytes(
    mk_tag([0x01, 0x02, 0x03], 0x80),
    limits=tgx_default_limits(),
  )
  assert_eq(tgx_field(r2.nodes[0].children[0], "timestamp"), Some("2147549699"))
  assert_eq(r2.stop_reason, None)
}

// ---------- RealMedia ----------

///|
test "realmedia: real snapshot — .RMF with file_version / num_headers, PROP, CONT, MDPR ×2, DATA truncated; size < 10 → invalid" {
  let rep = trace_bytes(trx_snap_rm, limits=tgx_default_limits())
  assert_eq(rep.format, "realmedia")
  assert_eq(tgx_names(rep.nodes), [
    ".RMF", "PROP", "CONT", "MDPR", "MDPR", "DATA",
  ])
  let rmf = rep.nodes[0]
  assert_eq(rmf.kind, "chunk")
  assert_eq(rmf.size, 18L)
  assert_eq(rmf.header_size, 10)
  assert_eq(tgx_field(rmf, "version"), Some("0"))
  assert_eq(tgx_field(rmf, "file_version"), Some("0"))
  assert_eq(tgx_field(rmf, "num_headers"), Some("6"))
  assert_eq(rep.nodes[1].offset, 18L)
  assert_eq(rep.nodes[1].size, 50L)
  assert_eq(tgx_field(rep.nodes[1], "version"), Some("0"))
  assert_eq(rep.nodes[2].offset, 68L)
  assert_eq(rep.nodes[3].offset, 86L)
  assert_eq(rep.nodes[3].size, 116L)
  assert_eq(rep.nodes[4].offset, 202L)
  assert_eq(rep.nodes[4].size, 155L)
  let data = rep.nodes[5]
  assert_eq(data.offset, 357L)
  // 快照只到 DATA 的 10 字节头：声明 74348 超出输入 → 裁短
  assert_eq(data.size, 10L)
  assert_true(data.truncated)
  assert_eq(rep.stop_reason, Some("truncated_input"))
  // 完整样本里 DATA 声明 74348 但文件只剩 74338：声明超出 10 字节，仍如实标 truncated（文件事实）
  // size < 10 → invalid
  let small = trx_snap_rm[0:20].to_array()
  small[7] = 0x09
  let rs = trace_bytes(Bytes::from_array(small), limits=tgx_default_limits())
  assert_eq(rs.nodes.length(), 0)
  assert_eq(rs.stop_reason, Some("invalid"))
  // 坏魔数
  assert_eq(detect_format(b".RMD"), "unknown")
  // INDX 名字按 fourcc 原样列出
  let indx = b"INDX" + Bytes::from_array([0, 0, 0, 10, 0, 0])
  let ri = trace_bytes(
    b".RMF" + trx_snap_rm[4:18].to_owned() + indx,
    limits=tgx_default_limits(),
  )
  assert_eq(tgx_names(ri.nodes), [".RMF", "INDX"])
  assert_eq(ri.nodes[1].size, 10L)
  assert_eq(ri.stop_reason, None)
  // JSON 良构
  guard @json.parse(trace_to_json_string(rep, indent=0)) is Object(_) else {
    fail("应为 JSON 对象")
  }
}

// ---------- 既有四格式零回归 ----------

///|
test "detect_format: the four original families still detected; unknown stays unknown" {
  assert_eq(detect_format(b"\x00\x00\x00\x18ftypisom"), "isobmff")
  assert_eq(detect_format(b"RIFF\x00\x00\x00\x00WAVE"), "riff")
  assert_eq(detect_format(b"\x1A\x45\xDF\xA3"), "ebml")
  assert_eq(detect_format(b"fLaC"), "flac")
  assert_eq(detect_format(b""), "unknown")
  assert_eq(detect_format(b"nothing"), "unknown")
  assert_eq(detect_format(b"RIFF"), "riff")
  // 06 0E 2B 34 后面不是合法 KLV 仍是 mxf（识别只看前缀）
  assert_eq(detect_format(b"\x06\x0E\x2B\x34\x02\x53"), "mxf")
}

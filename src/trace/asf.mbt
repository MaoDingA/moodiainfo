///|
// asf.mbt — ASF（Advanced Systems Format）对象树追踪：对象 = 16 字节 GUID + size u64 LE（含 24 字节头）+ 载荷。
// 顶层：Header Object（GUID 30 26 B2 75 …）→ 子对象按 +24 的子对象数逐个列出（File Properties / Stream Properties / …）；
// Data Object（36 26 B2 75 …）与 Simple Index Object（90 08 00 33 …）作为顶层对象。GUID 名字只给解码器实现里有的（asf_tags.c）。
// size < 24 → invalid；u64 ≥ 2^63 不窄化、不强转 → invalid；越界 → truncated_input；每个对象一个节点（kind "object"）。
// 布局对照 samples/asf.wmv（Header 757 B / 6 子对象 / Data 83250 B / Simple Index 92 B）逐字节核过。

///|
fn tr_asf_top(data : Bytes, state : TrState, out : Array[TraceNode]) -> Unit {
  let available = state.available
  let mut pos = 0L
  while pos < available {
    if available - pos < 24L {
      state.stop_reason = Some("truncated_input")
      return
    }
    if !state.can_add() {
      return
    }
    let off = pos.to_int()
    let size = match tr_le64_u(data, at=off + 16) {
      Some(v) => v
      None => {
        // u64 ≥ 2^63：不能放进 Int64 正数，如实停下
        state.stop_reason = Some("invalid")
        return
      }
    }
    if size < 24L {
      state.stop_reason = Some("invalid")
      return
    }
    let (elem_end, truncated) = match tr_element_end(pos, size, 24, available) {
      Ok(pair) => pair
      Err(_) => {
        state.stop_reason = Some("invalid")
        return
      }
    }
    let name = tr_asf_pretty(tr_asf_guid_name(data, at=off))
    let fields : Array[TraceField] = [
      { key: "guid", value: tr_hex_bytes(data, at=off, len=16), },
    ]
    let is_header = name == "header_object"
    if is_header && elem_end - pos >= 30L {
      fields.push({
        key: "child_count",
        value: tr_le32(data, off + 24).to_string(),
      })
    }
    let node : TraceNode = {
      kind: "object",
      name,
      offset: pos,
      size: elem_end - pos,
      header_size: 24,
      size_known: true,
      truncated,
      fields,
      children: [],
    }
    state.add()
    if is_header && !truncated {
      // 子对象：从 +30 起，按 Header 的声明大小为界
      tr_asf_range(data, state, node.children, 30L, elem_end, 1)
    }
    out.push(node)
    if state.stop_now {
      return
    }
    if truncated {
      return
    }
    pos = elem_end
  }
}

///|
/// Header Object 内的子对象（深度 1，不再嵌套）
fn tr_asf_range(
  data : Bytes,
  state : TrState,
  out : Array[TraceNode],
  start : Int64,
  end : Int64,
  depth : Int32,
) -> Unit {
  if depth > state.limits.max_depth {
    state.stop_reason = Some("max_depth")
    return
  }
  let mut pos = start
  while pos < end {
    if end - pos < 24L {
      state.stop_reason = Some("truncated_input")
      return
    }
    if !state.can_add() {
      return
    }
    let off = pos.to_int()
    let size = match tr_le64_u(data, at=off + 16) {
      Some(v) => v
      None => {
        state.stop_reason = Some("invalid")
        return
      }
    }
    if size < 24L {
      state.stop_reason = Some("invalid")
      return
    }
    let (elem_end, truncated) = match tr_element_end(pos, size, 24, end) {
      Ok(pair) => pair
      Err(_) => {
        state.stop_reason = Some("invalid")
        return
      }
    }
    out.push({
      kind: "object",
      name: tr_asf_pretty(tr_asf_guid_name(data, at=off)),
      offset: pos,
      size: elem_end - pos,
      header_size: 24,
      size_known: true,
      truncated,
      fields: [{ key: "guid", value: tr_hex_bytes(data, at=off, len=16), }],
      children: [],
    })
    state.add()
    if truncated {
      return
    }
    pos = elem_end
  }
}

///|
/// u64 小端 → Int64：≥ 2^63 → None（不窄化、不强转）
fn tr_le64_u(data : Bytes, at~ : Int32) -> Int64? {
  let hi = tr_le32(data, at + 4)
  if hi > 0x7FFFFFFFL {
    return None
  }
  Some(tr_le32(data, at) | (hi << 32))
}

///|
/// ASF 对象 GUID（小端字节序，libavformat/asf_tags.c）→ 名字；表外 → "object"
fn tr_asf_guid_name(data : Bytes, at~ : Int32) -> String {
  if tr_guid_eq(
      data,
      at~,
      b"\x50\xcd\xc3\xbf\x8f\x61\xcf\x11\x8b\xb2\x00\xaa\x00\xb4\xe2\x20",
    ) {
    return "audio_conceal_spread"
  }
  if tr_guid_eq(
      data,
      at~,
      b"\x40\x9e\x69\xf8\x4d\x5b\xcf\x11\xa8\xfd\x00\x80\x5f\x5c\x44\x2b",
    ) {
    return "audio_stream"
  }
  if tr_guid_eq(
      data,
      at~,
      b"\x41\x52\xd1\x86\x1d\x31\xd0\x11\xa3\xa4\x00\xa0\xc9\x03\x48\xf6",
    ) {
    return "codec_comment1_header"
  }
  if tr_guid_eq(
      data,
      at~,
      b"\x40\x52\xd1\x86\x1d\x31\xd0\x11\xa3\xa4\x00\xa0\xc9\x03\x48\xf6",
    ) {
    return "codec_comment_header"
  }
  if tr_guid_eq(
      data,
      at~,
      b"\xc0\xcf\xda\x59\xe6\x59\xd0\x11\xa3\xac\x00\xa0\xc9\x03\x48\xf6",
    ) {
    return "command_stream"
  }
  if tr_guid_eq(
      data,
      at~,
      b"\x33\x26\xb2\x75\x8e\x66\xcf\x11\xa6\xd9\x00\xaa\x00\x62\xce\x6c",
    ) {
    return "comment_header"
  }
  if tr_guid_eq(
      data,
      at~,
      b"\xfb\xb3\x11\x22\x23\xbd\xd2\x11\xb4\xb7\x00\xa0\xc9\x55\xfc\x6e",
    ) {
    return "content_encryption"
  }
  if tr_guid_eq(
      data,
      at~,
      b"\x36\x26\xb2\x75\x8e\x66\xcf\x11\xa6\xd9\x00\xaa\x00\x62\xce\x6c",
    ) {
    return "data_header"
  }
  if tr_guid_eq(
      data,
      at~,
      b"\xfc\xb3\x11\x22\x23\xbd\xd2\x11\xb4\xb7\x00\xa0\xc9\x55\xfc\x6e",
    ) {
    return "digital_signature"
  }
  if tr_guid_eq(
      data,
      at~,
      b"\x14\xe6\x8a\x29\x22\x26\x17\x4c\xb9\x35\xda\xe0\x7e\xe9\x28\x9c",
    ) {
    return "ext_content_encryption"
  }
  if tr_guid_eq(
      data,
      at~,
      b"\x9d\x8c\x17\x31\xe1\x03\x28\x45\xb5\x82\x3d\xf9\xdb\x22\xf5\x03",
    ) {
    return "ext_stream_audio_stream"
  }
  if tr_guid_eq(
      data,
      at~,
      b"\xe2\x65\xfb\x3a\xef\x47\xf2\x40\xac\x2c\x70\xa9\x0d\x71\xd3\x43",
    ) {
    return "ext_stream_embed_stream_header"
  }
  if tr_guid_eq(
      data,
      at~,
      b"\xcb\xa5\xe6\x14\x72\xc6\x32\x43\x83\x99\xa9\x69\x52\x06\x5b\x5a",
    ) {
    return "ext_stream_header"
  }
  if tr_guid_eq(
      data,
      at~,
      b"\x40\xa4\xd0\xd2\x07\xe3\xd2\x11\x97\xf0\x00\xa0\xc9\x5e\xa8\x50",
    ) {
    return "extended_content_header"
  }
  if tr_guid_eq(
      data,
      at~,
      b"\xa1\xdc\xab\x8c\x47\xa9\xcf\x11\x8e\xe4\x00\xc0\x0c\x20\x53\x65",
    ) {
    return "file_header"
  }
  if tr_guid_eq(
      data,
      at~,
      b"\x40\x5a\x46\xd1\x79\x5a\x38\x43\xb7\x1b\xe3\x6b\x8f\xd6\xc2\x49",
    ) {
    return "group_mutual_exclusion_object"
  }
  if tr_guid_eq(
      data,
      at~,
      b"\xb5\x03\xbf\x5f\x2e\xa9\xcf\x11\x8e\xe3\x00\xc0\x0c\x20\x53\x65",
    ) {
    return "head1_guid"
  }
  if tr_guid_eq(
      data,
      at~,
      b"\x11\xd2\xd3\xab\xba\xa9\xcf\x11\x8e\xe6\x00\xc0\x0c\x20\x53\x65",
    ) {
    return "head2_guid"
  }
  if tr_guid_eq(
      data,
      at~,
      b"\x30\x26\xb2\x75\x8e\x66\xcf\x11\xa6\xd9\x00\xaa\x00\x62\xce\x6c",
    ) {
    return "header"
  }
  if tr_guid_eq(
      data,
      at~,
      b"\x00\xe1\x1b\xb6\x4e\x5b\xcf\x11\xa8\xfd\x00\x80\x5f\x5c\x44\x2b",
    ) {
    return "jfif_media"
  }
  if tr_guid_eq(
      data,
      at~,
      b"\xa9\x46\x43\x7c\xe0\xef\xfc\x4b\xb2\x29\x39\x3e\xde\x41\x5c\x85",
    ) {
    return "language_guid"
  }
  if tr_guid_eq(
      data,
      at~,
      b"\x01\xcd\x87\xf4\x51\xa9\xcf\x11\x8e\xe6\x00\xc0\x0c\x20\x53\x65",
    ) {
    return "marker_header"
  }
  if tr_guid_eq(
      data,
      at~,
      b"\xea\xcb\xf8\xc5\xaf\x5b\x77\x48\x84\x67\xaa\x8c\x44\xfa\x4c\xca",
    ) {
    return "metadata_header"
  }
  if tr_guid_eq(
      data,
      at~,
      b"\x94\x1c\x23\x44\x98\x94\xd1\x49\xa1\x41\x1d\x13\x4e\x45\x70\x54",
    ) {
    return "metadata_library_header"
  }
  if tr_guid_eq(
      data,
      at~,
      b"\x00\x2a\xe2\xd6\xda\x35\xd1\x11\x90\x34\x00\xa0\xc9\x03\x49\xbe",
    ) {
    return "mutex_language"
  }
  if tr_guid_eq(
      data,
      at~,
      b"\x20\xdb\xfe\x4c\xf6\x75\xcf\x11\x9c\x0f\x00\xa0\xc9\x03\x49\xcb",
    ) {
    return "reserved_4"
  }
  if tr_guid_eq(
      data,
      at~,
      b"\x90\x08\x00\x33\xb1\xe5\xcf\x11\x89\xf4\x00\xa0\xc9\x03\x49\xcb",
    ) {
    return "simple_index_header"
  }
  if tr_guid_eq(
      data,
      at~,
      b"\x91\x07\xdc\xb7\xb7\xa9\xcf\x11\x8e\xe6\x00\xc0\x0c\x20\x53\x65",
    ) {
    return "stream_header"
  }
  if tr_guid_eq(
      data,
      at~,
      b"\x00\x57\xfb\x20\x55\x5b\xcf\x11\xa8\xfd\x00\x80\x5f\x5c\x44\x2b",
    ) {
    return "video_conceal_none"
  }
  if tr_guid_eq(
      data,
      at~,
      b"\xc0\xef\x19\xbc\x4d\x5b\xcf\x11\xa8\xfd\x00\x80\x5f\x5c\x44\x2b",
    ) {
    return "video_stream"
  }
  "object"
}

///|
/// 解码器内部名 → 规范对象名（只给 asfdec_f.c 读取函数能对应的；`head1_guid` / `head2_guid` / `my_guid` / `reserved_4`
/// 与流类型 GUID（audio_stream / video_stream / jfif_media / command_stream / *_conceal_*）用途不在本包判定范围，保留内部名）
fn tr_asf_pretty(name : String) -> String {
  match name {
    "header" => "header_object"
    "file_header" => "file_properties"
    "stream_header" => "stream_properties"
    "comment_header" => "content_description"
    "codec_comment_header" => "codec_list"
    "codec_comment1_header" => "codec_list1"
    "data_header" => "data_object"
    "simple_index_header" => "simple_index_object"
    "ext_stream_header" => "extended_stream_properties"
    "ext_stream_embed_stream_header" => "extended_stream_embedded_stream"
    "extended_content_header" => "extended_content_description"
    "language_guid" => "language_list"
    "metadata_header" => "metadata_object"
    "metadata_library_header" => "metadata_library_object"
    "marker_header" => "marker_object"
    "content_encryption" => "content_encryption_object"
    "ext_content_encryption" => "extended_content_encryption_object"
    "digital_signature" => "digital_signature_object"
    "group_mutual_exclusion_object" => "group_mutual_exclusion_object"
    other => other
  }
}

///|
fn tr_guid_eq(data : Bytes, at~ : Int32, guid : Bytes) -> Bool {
  for i in 0..<16 {
    if data[at + i] != guid[i] {
      return false
    }
  }
  true
}

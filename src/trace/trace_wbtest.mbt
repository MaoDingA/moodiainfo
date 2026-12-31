///|
/// 白盒：VINT、受检加法、元素边界、十六进制 / 定点格式化、节点计数（纯同步）。

///|
test "tr_vint: lengths 1..8, marker kept for ids, unknown-size detection, rejects leading zero and overrun" {
  let one = b"\x80"
  assert_eq(tr_vint(one, 0, 1), Ok((0L, 1, false)))
  // 单字节 VINT 只覆盖 0x80..0xFF；0x7F 最高位为 0 是 2 字节 VINT 的首字节
  assert_eq(tr_vint(b"\x7F", 0, 1), Err(()))
  assert_eq(tr_vint(b"\x7F\x00", 0, 2), Ok((0x3F00L, 2, false)))
  assert_eq(tr_vint(b"\xFF", 0, 1), Ok((127L, 1, true)))
  assert_eq(tr_vint(b"\x40\x7F", 0, 2), Ok((127L, 2, false)))
  // 5 字节 VINT：首字节 0x08..0x0F（4 个前导零），去 marker 后 35 位
  assert_eq(tr_vint(b"\x0F\xFF\xFF\xFF\xFF", 0, 5), Ok((0x7FFFFFFFFL, 5, true)))
  assert_eq(
    tr_vint(b"\x0F\xFF\xFF\xFF\xFE", 0, 5),
    Ok((0x7FFFFFFFEL, 5, false)),
  )
  // 0x01 开头是 8 字节 VINT：只给 5 字节 → 越界
  assert_eq(tr_vint(b"\x01\xFF\xFF\xFF\xFF", 0, 5), Err(()))
  // 未知尺寸：去 marker 后全 1
  // 8 字节 VINT：首字节 0x01，去 marker 后 56 位全 1 = 未知尺寸
  let eight_unknown = b"\x01\xFF\xFF\xFF\xFF\xFF\xFF\xFF\xFF"
  assert_eq(tr_vint(eight_unknown, 0, 9), Ok((0xFFFFFFFFFFFFFFL, 8, true)))
  assert_eq(tr_vint(eight_unknown, 0, 7), Err(()))
  // id：保留 marker
  assert_eq(
    tr_vint(b"\x1A\x45\xDF\xA3", 0, 4, keep_marker=true),
    Ok((0x1A45DFA3L, 4, false)),
  )
  assert_eq(
    tr_vint(b"\x18\x53\x80\x67", 0, 4, keep_marker=true),
    Ok((0x18538067L, 4, false)),
  )
  assert_eq(
    tr_vint(b"\x42\x86", 0, 2, keep_marker=true),
    Ok((0x4286L, 2, false)),
  )
  // 非法：长度超 8（首字节 0 且其后不是 8 字节形式）、超出可用
  assert_eq(tr_vint(b"\x00", 0, 1), Err(()))
  assert_eq(tr_vint(b"\x42\x86", 0, 1), Err(()))
  assert_eq(tr_vint(b"", 0, 0), Err(()))
}

///|
test "tr_add and tr_element_end: overflow, below-header, non-advancing and overrun are handled" {
  assert_eq(tr_add(1L, 2L), Some(3L))
  assert_eq(tr_add(9223372036854775807L, 1L), None)
  assert_eq(tr_add(9223372036854775807L, 0L), Some(9223372036854775807L))
  assert_eq(tr_add(-1L, 1L), Some(0L))
  // 正常
  assert_eq(tr_element_end(0L, 16L, 8, 100L), Ok((16L, false)))
  // 超出可用：裁到可用并标 truncated
  assert_eq(tr_element_end(0L, 200L, 8, 100L), Ok((100L, true)))
  // size < header → 非法
  assert_eq(tr_element_end(0L, 4L, 8, 100L), Err(()))
  // offset 越界 / 负
  assert_eq(tr_element_end(100L, 8L, 8, 100L), Err(()))
  assert_eq(tr_element_end(-1L, 8L, 8, 100L), Err(()))
  // offset + size 溢出 Int64 → 非法（不会绕回成小数）
  assert_eq(
    tr_element_end(9223372036854775800L, 100L, 8, 9223372036854775807L),
    Err(()),
  )
  // size 为 0 且 header 为 0（FLAC 帧区不经过这里）：size < header 不成立但 end == offset → 非法
  assert_eq(tr_element_end(5L, 0L, 0, 100L), Err(()))
}

///|
test "tr_hex_u64 and tr_hex8: upper case, no leading zeros, fixed width for offsets" {
  assert_eq(tr_hex_u64(0UL), "0")
  assert_eq(tr_hex_u64(255UL), "FF")
  assert_eq(tr_hex_u64(0x1A45DFA3UL), "1A45DFA3")
  assert_eq(tr_hex_u64(0xFFFFFFFFFFFFFFFFUL), "FFFFFFFFFFFFFFFF")
  assert_eq(tr_hex8(0L), "00000000")
  assert_eq(tr_hex8(0x573L), "00000573")
  assert_eq(tr_hex8(0xFFFFFFFFL), "FFFFFFFF")
}

///|
test "tr_fixed_16_16: integer, fractional, half, negative" {
  assert_eq(tr_fixed_16_16(0x07800000L), "1920.000000")
  assert_eq(tr_fixed_16_16(0x04380000L), "1080.000000")
  assert_eq(tr_fixed_16_16(0x00008000L), "0.500000")
  assert_eq(tr_fixed_16_16(0x00000001L), "0.000015")
  assert_eq(tr_fixed_16_16(0L), "0.000000")
  assert_eq(tr_fixed_16_16(-0x07800000L), "-1920.000000")
  assert_eq(tr_fixed_16_16(-0x00008000L), "-0.500000")
}

///|
test "tr_count_nodes counts every level; tr_any_truncated finds a deep truncated node" {
  let leaf : TraceNode = {
    kind: "box",
    name: "x",
    offset: 0L,
    size: 1L,
    header_size: 0,
    size_known: true,
    truncated: false,
    fields: [],
    children: [],
  }
  let cut : TraceNode = { ..leaf, name: "cut", truncated: true, }
  let mid : TraceNode = { ..leaf, name: "mid", children: [leaf, cut], }
  let root : TraceNode = { ..leaf, name: "root", children: [mid, leaf], }
  assert_eq(tr_count_nodes([root]), 5)
  assert_eq(tr_count_nodes([]), 0)
  assert_true(tr_any_truncated([root]))
  assert_false(tr_any_truncated([leaf]))
  assert_false(tr_any_truncated([{ ..mid, children: [leaf], }]))
}

///|
test "tr_ebml_name covers known ids and formats unknown ones as upper-case hex" {
  assert_eq(tr_ebml_name(0x1A45DFA3L), "EBML")
  assert_eq(tr_ebml_name(0x18538067L), "Segment")
  assert_eq(tr_ebml_name(0x1F43B675L), "Cluster")
  assert_eq(tr_ebml_name(0xAEL), "TrackEntry")
  assert_eq(tr_ebml_name(0xB5L), "SamplingFrequency")
  assert_eq(tr_ebml_name(0x1234L), "0x1234")
  assert_true(tr_ebml_is_container("Segment"))
  assert_false(tr_ebml_is_container("Timecode"))
  assert_eq(tr_ebml_value_kind("Duration"), "float")
  assert_eq(tr_ebml_value_kind("CodecID"), "string")
  assert_eq(tr_ebml_value_kind("PixelWidth"), "uint")
}

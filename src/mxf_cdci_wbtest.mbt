///|
// mxf_cdci1 白盒：33.01 / 33.02 / 33.08 在 MxfDesc 上的私有字段与两个纯函数（位深合法性、色度映射），
// 夹具 = mxf_op1a_file_wbtest 的真实头字节（ofx_layout_patched 按原字节补丁，meta 相对偏移：3301 值 @0x126F、3302 值 @0x1277、
// 3308 tag @0x127B / 值 @0x127F、3304 tag @0x128E / 值 @0x1292）。规范：ST 377-1:2019 F.4 表 + G.2.26–28。

///|
fn ofx_u32(at : Int32, v : Int32) -> Array[(Int32, Byte)] {
  [
    (at, ((v >> 24) & 0xFF).to_byte()),
    (at + 1, ((v >> 16) & 0xFF).to_byte()),
    (at + 2, ((v >> 8) & 0xFF).to_byte()),
    (at + 3, (v & 0xFF).to_byte()),
  ]
}

///|
test "cdci 白盒·描述符事实：51h 的 comp_depth = 8、h_sub = 2、v_sub = 2；33.08 真省略（tag 改 3303）→ v_sub = 1（G.2.28 缺省）；33.08 失映射（tag 改 33FE）→ v_sub None 且 unmap" {
  let base = ofx_layout_parsed()
  let d = base.descs[ofx_find_desc(base, 0x51)]
  assert_eq((d.comp_depth, d.h_sub, d.v_sub), (Some(8), Some(2), Some(2)))
  let omitted = ofx_layout_patched([(0x127B, b'\x33'), (0x127C, b'\x03')])
  let o = omitted.descs[ofx_find_desc(omitted, 0x51)]
  assert_eq(
    (o.comp_depth, o.h_sub, o.v_sub, o.unmap),
    (Some(8), Some(2), Some(1), false),
  )
  let unmapped = ofx_layout_patched([(0x127B, b'\x33'), (0x127C, b'\xFE')])
  let u = unmapped.descs[ofx_find_desc(unmapped, 0x51)]
  assert_eq(
    (u.comp_depth, u.h_sub, u.v_sub, u.unmap),
    (Some(8), Some(2), None, true),
  )
}

///|
test "cdci 白盒·重复冲突：33.01 两项值不同 → comp_depth None（占位空串）；值同 → 8；截断 / 非 4 字节 → None" {
  let conflict = ofx_layout_patched([(0x128F, b'\x01')])
  assert_eq(conflict.descs[ofx_find_desc(conflict, 0x51)].comp_depth, None)
  let same = ofx_layout_patched([(0x128F, b'\x01')] + ofx_u32(0x1292, 8))
  assert_eq(same.descs[ofx_find_desc(same, 0x51)].comp_depth, Some(8))
  assert_eq(mxf_comp_depth(None), None)
  assert_eq(mxf_comp_depth(Some(b"")), None)
  assert_eq(mxf_comp_depth(Some(b"\x08")), None)
  assert_eq(mxf_comp_depth(Some(b"\x00\x00\x00\x08")), Some(8))
}

///|
test "cdci 白盒·位深合法性（G.2.26）：1 / 8 / 10 / 16 / 64 → 照报；0（Distinguished zero）/ 65 / 253 HALF / 254 fp32 / 255 fp64 / 256 → 留空" {
  for ok in [1, 8, 10, 16, 64] {
    assert_eq(mxf_comp_depth(Some(ofx_u32_bytes(ok))), Some(ok), msg="\{ok}")
  }
  for bad in [0, 65, 253, 254, 255, 256, 0x7FFFFFFF] {
    assert_eq(mxf_comp_depth(Some(ofx_u32_bytes(bad))), None, msg="\{bad}")
  }
  assert_eq(mxf_comp_depth(Some(b"\xFF\xFF\xFF\xFF")), None)
}

///|
/// 4 字节大端。
fn ofx_u32_bytes(v : Int32) -> Bytes {
  Bytes::from_array([
    ((v >> 24) & 0xFF).to_byte(),
    ((v >> 16) & 0xFF).to_byte(),
    ((v >> 8) & 0xFF).to_byte(),
    (v & 0xFF).to_byte(),
  ])
}

///|
test "cdci 白盒·色度映射（G.2.27 表）：1×1 → 444、2×1 → 422、2×2 → 420；4×1（4:1:1）不可表达 → None；3×1 / 2×3 / 0×1 / 任一 None → None" {
  assert_eq(mxf_chroma(Some(1), Some(1)), Some(ChromaFormat::Yuv444))
  assert_eq(mxf_chroma(Some(2), Some(1)), Some(ChromaFormat::Yuv422))
  assert_eq(mxf_chroma(Some(2), Some(2)), Some(ChromaFormat::Yuv420))
  assert_eq(mxf_chroma(Some(4), Some(1)), None)
  assert_eq(mxf_chroma(Some(3), Some(1)), None)
  assert_eq(mxf_chroma(Some(2), Some(3)), None)
  assert_eq(mxf_chroma(Some(0), Some(1)), None)
  assert_eq(mxf_chroma(None, Some(1)), None)
  assert_eq(mxf_chroma(Some(2), None), None)
  assert_eq(mxf_chroma(None, None), None)
}

///|
test "cdci 白盒·desc 一致性：两个描述符只差 comp_depth / h_sub / v_sub 任一 → 不算同一事实（重复描述的冲突判定把它们算进去）" {
  let base = ofx_layout_parsed()
  let a = base.descs[ofx_find_desc(base, 0x51)]
  let deeper = ofx_layout_patched(ofx_u32(0x126F, 10))
  assert_false(
    mxf_desc_same_facts(a, deeper.descs[ofx_find_desc(deeper, 0x51)]),
  )
  let wider = ofx_layout_patched(ofx_u32(0x1277, 1))
  assert_false(mxf_desc_same_facts(a, wider.descs[ofx_find_desc(wider, 0x51)]))
  let taller = ofx_layout_patched(ofx_u32(0x127F, 1))
  assert_false(
    mxf_desc_same_facts(a, taller.descs[ofx_find_desc(taller, 0x51)]),
  )
  let same = ofx_layout_patched([])
  assert_true(mxf_desc_same_facts(a, same.descs[ofx_find_desc(same, 0x51)]))
}

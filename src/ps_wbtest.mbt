///|
// MPEG-2 PS 白盒测试（ps1）：pack 头 / 系统头 / PSM / PES 头的纯函数直接喂手排字节（与黑盒同一批 16 进制字面量、
// CRC 由 验证记录/tools/ps_crc.mbtx 独立算好）。标准口径见 ps.mbt / ps_map.mbt 文件头。

///|
fn psw_hex(hex : String) -> Bytes {
  let out : Array[Byte] = []
  let mut i = 0
  while i + 1 < hex.length() {
    let hi = hex[i].to_int()
    let lo = hex[i + 1].to_int()
    let hv = if hi >= 'a'.to_int() {
      hi - 'a'.to_int() + 10
    } else if hi >= 'A'.to_int() {
      hi - 'A'.to_int() + 10
    } else {
      hi - '0'.to_int()
    }
    let lv = if lo >= 'a'.to_int() {
      lo - 'a'.to_int() + 10
    } else if lo >= 'A'.to_int() {
      lo - 'A'.to_int() + 10
    } else {
      lo - '0'.to_int()
    }
    out.push((hv * 16 + lv).to_byte())
    i = i + 2
  }
  Bytes::from_array(out)
}

///|
test "ps pack 头（Table 2-39）：14 字节逐位——SCR 0、ext 0、速率 64 / 16384、reserved 全 1、stuffing 0" {
  let (s1, p1) = ps_pack_header(psw_hex("000001BA440004000401000103F8"))
  assert_eq(s1, 0)
  assert_eq((p1.mux_rate, p1.stuffing, p1.reserved_ones), (64, 0, true))
  let (s2, p2) = ps_pack_header(psw_hex("000001BA440004000401400003F8"))
  assert_eq(s2, 0)
  // 第 11 字节 0x40 → 速率 0x40 << 14 = 1048576（× 50 B/s）
  assert_eq((p2.mux_rate, p2.stuffing, p2.reserved_ones), (1048576, 0, true))
  // stuffing 3、reserved 00000 → 只记偏差（速率仍 64）
  let (s3, p3) = ps_pack_header(psw_hex("000001BA44000400040100010303"))
  assert_eq(s3, 0)
  assert_eq((p3.mux_rate, p3.stuffing, p3.reserved_ones), (64, 3, false))
}

///|
test "ps pack 头反例：零速率（第 11–13 字节 00 00 03）/ MPEG-1 形（第 5 字节 '00'）/ 五处 marker 各一字节坏 / 不足 14 字节" {
  assert_eq(ps_pack_header(psw_hex("000001BA440004000401000003F8")).0, 2)
  assert_eq(ps_pack_header(psw_hex("000001BA210004000401000103F8")).0, 1)
  assert_eq(ps_pack_header(psw_hex("000001BA400004000401000103F8")).0, 2)
  assert_eq(ps_pack_header(psw_hex("000001BA440000000401000103F8")).0, 2)
  assert_eq(ps_pack_header(psw_hex("000001BA440004000001000103F8")).0, 2)
  assert_eq(
    ps_pack_header(psw_hex("000001BA440004000401000103F8")[0:13].to_owned()).0,
    2,
  )
  // 第 5 字节高 2 位 '11' 也不是 MPEG-2 pack 头
  assert_eq(ps_pack_header(psw_hex("000001BAC00004000401000103F8")).0, 2)
}

///|
test "ps 系统头（Table 2-40）：rate_bound / audio_bound / video_bound / 三个标志 / reserved；条目恰好填满 header_length" {
  let b = psw_hex("000001BB000C80008104217FC0C020E0E028")
  let (s, sys) = ps_system_header(b)
  assert_eq(s, 0)
  assert_eq(
    (
      sys.rate_bound,
      sys.audio_bound,
      sys.video_bound,
      sys.fixed_flag,
      sys.csps_flag,
      sys.audio_lock,
      sys.video_lock,
      sys.reserved_ones,
    ),
    (64, 1, 1, 0, 0, 0, 0, true),
  )
  // 0xB7 条目 6 字节（stream_id_extension）+ 普通条目 3 字节：header_length 6 + 6 + 3 = 15
  let (s2, _) = ps_system_header(
    psw_hex("000001BB000F80008104217FB7C000B6C020C0C020"),
  )
  assert_eq(s2, 0)
}

///|
test "ps 系统头反例：三处 marker 坏 / header_length 与实际不符 / reserved 非 1111111 只记偏差 / 条目首 2 位非 '11' / stream_id < 0xBC" {
  assert_eq(
    ps_system_header(psw_hex("000001BB000C00008104217FC0C020E0E028")).0,
    2,
  )
  assert_eq(
    ps_system_header(psw_hex("000001BB000C80008004217FC0C020E0E028")).0,
    2,
  )
  assert_eq(
    ps_system_header(psw_hex("000001BB000C80008104007FC0C020E0E028")).0,
    2,
  )
  assert_eq(
    ps_system_header(psw_hex("000001BB000C80008104217FC0C020E0E0")).0,
    2,
  )
  assert_eq(
    ps_system_header(psw_hex("000001BB000C80008104217FC0C020E0E02800")).0,
    2,
  )
  let (s, sys) = ps_system_header(
    psw_hex("000001BB000C800081042100C0C020E0E028"),
  )
  assert_eq(s, 0)
  assert_false(sys.reserved_ones)
  assert_eq(
    ps_system_header(psw_hex("000001BB000C80008104217FC00020E0E028")).0,
    2,
  )
  assert_eq(
    ps_system_header(
      psw_hex("000001BB000C80008104217FC0C020E0E028")[0:6].to_owned() +
      psw_hex("0009") +
      psw_hex("80008104217FC0C020E0E028"),
    ).0,
    2,
  )
  // stream_id 0xC1 不在 B8/B9/B7/FD 也不 ≥ 0xBC？—— 0xC1 ≥ 0xBC 合法；换成 0xB6（< 0xBC 且不在例外）应坏
  assert_eq(
    ps_system_header(psw_hex("000001BB000C80008104217FB6C020E0E028")).0,
    2,
  )
  assert_eq(
    ps_system_header(psw_hex("000001BB000C80008104217FB8C020E0E028")).0,
    0,
  )
}

///|
test "ps PSM 正例：v0 双轨 → status 0、version 0、两条条目（0x02→0xE0、0x03→0xC0）；语言 / 注册描述符；program_info 描述符只跳过" {
  let a = ps_psm_parse(
    psw_hex("000001BC0012A0FF0000000802E0000003C00000588CC3BF"),
  )
  assert_eq(a.status, ps_psm_ok)
  assert_eq(a.map.version, 0)
  assert_eq(a.map.entries.length(), 2)
  assert_eq(
    (a.map.entries[0].stream_id, a.map.entries[0].stream_type),
    (0xE0, 0x02),
  )
  assert_eq(
    (a.map.entries[1].stream_id, a.map.entries[1].stream_type),
    (0xC0, 0x03),
  )
  assert_eq(
    (a.reserved_off, a.forbidden, a.ext, a.inner_conflict),
    (0, 0, 0, 0),
  )
  let e = ps_psm_parse(
    psw_hex("000001BC0018A0FF0000000E02E0000003C000060A04656E670098664E36"),
  )
  assert_eq(e.status, ps_psm_ok)
  assert_eq(e.map.entries[1].language, Some("eng"))
  let g = ps_psm_parse(
    psw_hex("000001BC0018A0FF0000000E02E00006050441432D3303C00000C9F4ADCD"),
  )
  assert_eq(g.status, ps_psm_ok)
  assert_eq(g.map.entries[0].registration, Some("AC-3"))
  let info = ps_psm_parse(
    psw_hex("000001BC0018A0FF0006050441432D33000802E0000003C00000FFAF9964"),
  )
  assert_eq(info.status, ps_psm_ok)
  assert_eq(info.map.entries.length(), 2)
  assert_eq(info.map.entries[0].registration, None)
}

///|
test "ps PSM 反例：current_next 0 → 1；CRC 坏 → 3；长度 > 1018 / 内外长度不一致 / 条目越界 / map_stream_id 非 BC / marker 0 → 2；0x05 与 0xFD 进 dropped" {
  assert_eq(
    ps_psm_parse(psw_hex("000001BC001220FF0000000802E0000003C00000360B3306")).status,
    ps_psm_not_current,
  )
  assert_eq(
    ps_psm_parse(psw_hex("000001BC0012A0FF0000000802E0000003C00000588CC3BE")).status,
    ps_psm_bad_crc,
  )
  assert_eq(
    ps_psm_parse(
      psw_hex("000001BC0012A0FF0000000802E0000003C00000588CC3BF")[0:23].to_owned() +
      psw_hex("A0"),
    ).status,
    ps_psm_bad_crc,
  )
  assert_eq(
    ps_psm_parse(psw_hex("000001BD0012A0FF0000000802E0000003C00000588CC3BF")).status,
    ps_psm_bad,
  )
  assert_eq(
    ps_psm_parse(psw_hex("000001BC0012A0FE0000000802E0000003C00000588CC3BF")).status,
    ps_psm_bad,
  )
  // 长度字段 19 但实际体 18：内外不一致
  assert_eq(
    ps_psm_parse(psw_hex("000001BC0013A0FF0000000802E0000003C0000000000000000")).status,
    ps_psm_bad,
  )
  // es_map_length 12 但只给了 8 字节条目
  assert_eq(
    ps_psm_parse(psw_hex("000001BC0012A0FF0000000C02E0000003C00000000000000")).status,
    ps_psm_bad,
  )
  // 条目 info_length 5 越过 es 区（12 + 8 = 20，16 + 5 = 21）
  assert_eq(
    ps_psm_parse(psw_hex("000001BC0012A0FF0000000802E0000503C0000000000000")).status,
    ps_psm_bad,
  )
  // 保留位非 1 只记偏差（第 7 字节 0x80：current_next 1、single_ext 0、reserved 0）：CRC 有效 → 仍可用、reserved_off 1
  let r = ps_psm_parse(
    psw_hex("000001BC001280FF0000000802E0000003C00000807DF627"),
  )
  assert_eq(r.status, ps_psm_ok)
  assert_eq(r.reserved_off, 1)
  // 第 8 字节 0xFE：marker 0（其余位全 1）→ 结构坏，CRC 不看
  assert_eq(
    ps_psm_parse(psw_hex("000001BC0012A0FE0000000802E0000003C00000B02895BA")).status,
    ps_psm_bad,
  )
  let c = ps_psm_parse(
    psw_hex("000001BC0012A0FF0000000802E0000005C000009863A763"),
  )
  assert_eq(c.status, ps_psm_ok)
  assert_eq(
    (c.forbidden, c.map.dropped.length(), c.map.entries.length()),
    (1, 1, 1),
  )
  let f = ps_psm_parse(
    psw_hex("000001BC0015A0FF0000000B02E0000006FD000301018098985BBC"),
  )
  assert_eq(f.status, ps_psm_ok)
  assert_eq((f.ext, f.map.dropped, f.map.entries.length()), (1, [0xFD], 1))
}

///|
test "ps PSM 表内同一流 ID 两种类型 → 表可用但该流进 dropped、inner_conflict 1；遍历层按冲突计" {
  // 两个条目都是 0xC0：类型 0x03 与 0x04 → es 8 字节；CRC 由独立工具算
  let d = ps_psm_parse(
    psw_hex("000001BC0012A0FF0000000803C0000004C00000D78B1331"),
  )
  assert_eq(d.status, ps_psm_ok)
  assert_eq(
    (d.inner_conflict, d.map.dropped, d.map.entries.length()),
    (1, [0xC0], 0),
  )
  let layout = ps_layout_default()
  ps_apply_psm(d, layout)
  assert_true(layout.has_map)
  assert_eq(layout.psm_conflict, 1L)
}

///|
/// 视频 PES 的头核（sid 0xE0）
fn psw_hdr(hb : Bytes) -> Int32 {
  ps_pes_header_ok(hb, sid=0xE0)
}

///|
test "ps PES 可选头：PTS 只 '10' 0x80 / PTS+DTS '11' 0xC0（含 DTS 前缀 0001）/ 无时间戳；'01'、前缀错、marker 0、头长不够都坏（0 合法 / 1 坏）" {
  assert_eq(psw_hdr(psw_hex("000001E0000C8080052100010001")), 0)
  // PTS+DTS：PTS 前缀 '0011'（0x31）、DTS 前缀 '0001'（0x11）
  assert_eq(psw_hdr(psw_hex("000001E0001180C00A31000100011100010001")), 0)
  assert_eq(psw_hdr(psw_hex("000001E00004800000")), 0)
  assert_eq(psw_hdr(psw_hex("000001E0000C8040052100010001")), 1)
  assert_eq(psw_hdr(psw_hex("000001E0000C8080053100010001")), 1)
  assert_eq(psw_hdr(psw_hex("000001E0000C8080052000010001")), 1)
  assert_eq(psw_hdr(psw_hex("000001E0000C8080052100010000")), 1)
  assert_eq(psw_hdr(psw_hex("000001E0000C808000")), 1)
  assert_eq(psw_hdr(psw_hex("000001E0000C80C0052100010001")), 1)
  assert_eq(psw_hdr(psw_hex("000001E0000C0080052100010001")), 1)
  // ES_rate_flag 1 要 3 字节：hdl 3 够
  assert_eq(psw_hdr(psw_hex("000001E00007801003010203")), 0)
}

///|
test "ps 无可选头的 stream_id（Table 2-21 例外）：BC BE BF F0 F1 F2 F8 FF；其余（含 BD）走可选头" {
  for sid in [0xBC, 0xBE, 0xBF, 0xF0, 0xF1, 0xF2, 0xF8, 0xFF] {
    assert_true(ps_pes_no_header(sid))
  }
  for sid in [0xBD, 0xE0, 0xC0, 0xFD, 0xB9, 0xF9] {
    assert_false(ps_pes_no_header(sid))
  }
}

///|
test "ps 字节比较与大端读数" {
  assert_true(ps_bytes_same(b"abc", b"abc"))
  assert_false(ps_bytes_same(b"abc", b"abd"))
  assert_false(ps_bytes_same(b"abc", b"ab"))
  let b = psw_hex("000001BA4400")
  assert_eq(ps_u16(b, 2), 0x01BA)
  assert_eq(ps_u32(b, 0), 0x000001BAL)
  assert_eq(ps_u16(b, 4), 0x4400)
}

///|
test "ps 描述符界校验（补充 2）：tag/len 逐对恰好填满；越界、残字节、单字节都坏（ts_descriptors 的 break 不算合法）" {
  assert_true(ps_descriptors_ok(b""))
  assert_true(ps_descriptors_ok(psw_hex("050441432D33")))
  assert_true(ps_descriptors_ok(psw_hex("0A04656E6700")))
  assert_true(ps_descriptors_ok(psw_hex("050441432D330A04656E6700")))
  assert_false(ps_descriptors_ok(psw_hex("050441")))
  assert_false(ps_descriptors_ok(psw_hex("0500" + "00")))
  assert_false(ps_descriptors_ok(psw_hex("05")))
  assert_false(ps_descriptors_ok(psw_hex("0A04656E6701FF")))
  // 整表层面（CRC 正确、内外长度一致、只有描述符内层错长 / 残字节）→ 结构坏
  assert_eq(
    ps_psm_parse(
      psw_hex("000001BC0015A0FF0003050441000802E0000003C00000E68AED3C"),
    ).status,
    ps_psm_bad,
  )
  assert_eq(
    ps_psm_parse(
      psw_hex("000001BC0015A0FF0000000B02E0000003C000030A0465D765A23E"),
    ).status,
    ps_psm_bad,
  )
  assert_eq(
    ps_psm_parse(
      psw_hex("000001BC0015A0FF0003050000000802E0000003C000008360D0D0"),
    ).status,
    ps_psm_bad,
  )
}

///|
test "ps PES 扩展段（补充 3/4，Table 2-21 行 2845–2878）：P-STD 两字节 '01'+scale+size（scale 按流类别）/ 私有数据 16 / 序号计数 2 / 扩展 2（1+len、flag 字节必在、非 0xFD 不带 extension）；长度不足坏、'01' 前缀坏、pack_header_field 程序流里禁止（入参 = 6 + 3 + hdl，不含载荷；0 合法 / 1 坏）" {
  // 0 = 头合法可记流；1 = 坏头
  assert_eq(psw_hdr(psw_hex("000001E0000C8081082100010001106014")), 0)
  // 视频 E0 配音频式 P-STD（scale 0）→ 坏（3396–3400）
  assert_eq(psw_hdr(psw_hex("000001E0000C8081082100010001104020")), 1)
  // 视频 P-STD scale 0 → 坏（3396–3400）；音频 C00 scale 0 合法、scale 1 坏
  assert_eq(psw_hdr(psw_hex("000001E0000C80810821000100011E4014")), 1)
  assert_eq(
    ps_pes_header_ok(psw_hex("000001C0000C80810821000100011E4020"), sid=0xC0),
    0,
  )
  assert_eq(
    ps_pes_header_ok(psw_hex("000001C0000C80810821000100011E6020"), sid=0xC0),
    1,
  )
  assert_eq(psw_hdr(psw_hex("000001E0000A808106210001000110")), 1)
  assert_eq(
    psw_hdr(
      psw_hex(
        "000001E0001A808116210001000180" + "11111111111111111111111111111111",
      ),
    ),
    0,
  )
  // 序号计数：marker|counter 7 位（0x81）、marker|id|stuff（0x80）
  assert_eq(psw_hdr(psw_hex("000001E0000C8081082100010001208180")), 0)
  // 扩展 2：长度字节 = marker + 7 位长度（0x82 = 2），再 flag 字节（bit7 = 1，无 stream_id_extension）+ 1 字节
  assert_eq(psw_hdr(psw_hex("000001E0000D808109210001000101828000")), 0)
  assert_eq(psw_hdr(psw_hex("000001E0000C8081082100010001018280")), 1)
  // 扩展 2 长度 0（0x80）：没有 flag 字节 → 坏
  assert_eq(psw_hdr(psw_hex("000001E0000C80810721000100010180")), 1)
  // 非 0xFD 流带 stream_id_extension（flag 字节 0x00）→ 坏；0xFD 流带则合法
  assert_eq(psw_hdr(psw_hex("000001E0000D808109210001000101820000")), 1)
  assert_eq(
    ps_pes_header_ok(psw_hex("000001FD000D808109210001000101820000"), sid=0xFD),
    0,
  )
  assert_eq(psw_hdr(psw_hex("000001E0000C808108210001000110E014")), 1)
  // pack_header_field_flag：程序流里 shall be 0（3362–3364）→ 坏头
  assert_eq(psw_hdr(psw_hex("000001E0000B80810721000100014000")), 1)
  assert_eq(psw_hdr(psw_hex("000001E0000C808108210001000180")), 1)
}

///|
test "ps PES 扩展字节 reserved 三位（补充 4，969 / 2850）：0x1E 全 1 合规；0x10 / 0x12 只记偏差；无扩展段 → true" {
  assert_true(
    ps_pes_ext_reserved_ok(psw_hex("000001E0000C80810821000100011E6014")),
  )
  assert_false(
    ps_pes_ext_reserved_ok(psw_hex("000001E0000C8081082100010001106014")),
  )
  assert_false(
    ps_pes_ext_reserved_ok(psw_hex("000001E0000C8081082100010001126014")),
  )
  assert_true(ps_pes_ext_reserved_ok(psw_hex("000001E0000C8080052100010001")))
  assert_true(ps_pes_ext_reserved_ok(psw_hex("000001E00004800000")))
}

///|
test "ps SCR_ext 取模 300（补充 3，2-20）：299 合法、300 坏；SCR 本体不受影响" {
  // ext 299：第 9 字节 0x06（SCR 低 5 位 0 | marker | ext[8..7]=10）、第 10 字节 0x57（ext[6..0]=0101011 | marker）
  assert_eq(ps_pack_header(psw_hex("000001BA440004000657000103F8")).0, 0)
  // ext 300：第 10 字节 0x59（ext[6..0]=0101100）→ 坏
  assert_eq(ps_pack_header(psw_hex("000001BA440004000659000103F8")).0, 2)
  // ext 511（全 1）：坏；ext 0：合法
  assert_eq(ps_pack_header(psw_hex("000001BA4400040007FF000103F8")).0, 2)
  assert_eq(ps_pack_header(psw_hex("000001BA440004000401000103F8")).0, 0)
}

///|
test "ps 流类别（Table 2-22）：0xC0–0xDF 音频、0xE0–0xEF 视频、其余（含 0xBD / 0xF0 / 0xBC）既非音也非视" {
  assert_eq(ps_sid_class(0xC0), 1)
  assert_eq(ps_sid_class(0xDF), 1)
  assert_eq(ps_sid_class(0xE0), 0)
  assert_eq(ps_sid_class(0xEF), 0)
  assert_eq(ps_sid_class(0xBD), 2)
  assert_eq(ps_sid_class(0xF0), 2)
  assert_eq(ps_sid_class(0xBC), 2)
  assert_eq(ps_sid_class(0xF9), 2)
}

///|
test "ps ps_map_same 看 dropped（补充 4）：条目相同、dropped 不同 → 不同；描述符合并与回绕封锁解除" {
  let e : Array[PsEntry] = [
    { stream_id: 0xE0, stream_type: 0x02, language: None, registration: None, },
  ]
  let a : PsMap = { version: 0, entries: e, dropped: [0xC0], }
  let b : PsMap = { version: 0, entries: e, dropped: [], }
  assert_false(ps_map_same(a, b))
  assert_true(ps_map_same(a, { version: 0, entries: e, dropped: [0xC0], }))
  // 描述符合并：无证据 → 填；同值不变；矛盾 → 清空上锁；上锁后不再填
  assert_eq(
    ps_desc_merge(None, Some("eng"), false),
    (Some("eng"), false, false),
  )
  assert_eq(
    ps_desc_merge(Some("eng"), Some("eng"), false),
    (Some("eng"), false, false),
  )
  assert_eq(ps_desc_merge(Some("eng"), Some("deu"), false), (None, true, true))
  assert_eq(ps_desc_merge(None, Some("deu"), true), (None, true, false))
  assert_eq(
    ps_desc_merge(Some("eng"), None, false),
    (Some("eng"), false, false),
  )
  // 同版冲突作废映射后封锁；换版（含回绕后的同号新表）生效并解除封锁
  let layout = ps_layout_default()
  ps_apply_psm(
    ps_psm_parse(psw_hex("000001BC0012A0FF0000000802E0000003C00000588CC3BF")),
    layout,
  )
  ps_apply_psm(
    ps_psm_parse(psw_hex("000001BC0012A0FF0000000802E0000004C00000440E3DD4")),
    layout,
  )
  assert_false(layout.has_map)
  assert_eq(layout.conflict_version, 0)
  // 重复 v0 仍封锁
  ps_apply_psm(
    ps_psm_parse(psw_hex("000001BC0012A0FF0000000802E0000004C00000440E3DD4")),
    layout,
  )
  assert_false(layout.has_map)
  assert_eq(layout.psm_conflict, 2L)
  // v1 生效、封锁解除
  ps_apply_psm(
    ps_psm_parse(psw_hex("000001BC0012A1FF0000000802E0000003C000001F7B0D7E")),
    layout,
  )
  assert_true(layout.has_map)
  assert_eq(layout.conflict_version, -1)
  assert_eq(layout.map.version, 1)
  // 表内同 ID 同类型语言矛盾：条目保留、语言留空、desc_conflict 1
  let d = ps_psm_parse(
    psw_hex(
      "000001BC001EA0FF0000001403C000060A04656E670003C000060A04646575006479146A",
    ),
  )
  assert_eq(d.status, ps_psm_ok)
  assert_eq((d.desc_conflict, d.map.entries.length()), (1, 1))
  assert_eq(d.map.entries[0].language, None)
}

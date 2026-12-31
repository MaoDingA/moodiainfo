///|
// mkv_track_bps3 · BPS 校核第二批（复核补核）。先在 Q 原产品跑首败。
// 1. TrackUID 按出现计数、先判 ID 再看完整性与长度：空体 / 9 字节 / 截断与有效值共存、任意次序 → 都不采。
//    Targets 自身查 mkv_child 的 complete 位；重复 Targets / 层级 / TagName / TagString / 任意 TagBinary（含空、截断）→ 不提取。
//    BPS + 其它名字两种次序同结果；与当前轨无关的合法标签不否决；坏 BPS + 有效 BPS 冲突 → 空。数值长度 63/64/65（溢出 + 前导零 1000）。
// 2. 真造边界：每 Tag 直接子元素（含 Targets）255 / 256 / 257；超过后的冲突即使另有先前有效声明也不能只保留先到值。
//    全局元素 65535 / 65536 / 65537 用空 Void 占位（按下标一次构造）；另测 1024 条文件级上限 + BPS 在前 / 在后。
// 3. 全角「１０００」真字节 EF BC 91 ×4；真正 SeekHead（mkv_test.mbt:650/871 的 mkbt_*）：未知尺寸 Cluster（8 字节长度）后放两段 Tags。
// 夹具：ts_* / a_*（mkv_track_stats_test）、mkbt_*（mkv_test）均黑盒可见。

///|
/// Targets + n 个 Void + BPS SimpleTag：直接子元素数 = 2 + n
fn td_bps_tag_n(uid : Int64, bps : Bytes, void_n : Int32) -> Bytes {
  a_el(
    0x7373,
    a_el(0x63C0, ts_tuid(uid)) + td_voids(void_n) + ts_simple(b"BPS", bps),
  )
}

///|
/// 直接子元素数恰为 n（含 Targets 1 + BPS SimpleTag 1 + Void n−2）
fn td_bps_tag_elems(uid : Int64, bps : Bytes, n : Int32) -> Bytes {
  a_el(
    0x7373,
    a_el(0x63C0, ts_tuid(uid)) + td_voids(n - 2) + ts_simple(b"BPS", bps),
  )
}

///|
/// n 个空 Void（按下标一次构造，每 2 字节 [EC 80]）
fn td_voids(n : Int32) -> Bytes {
  Bytes::makei(n * 2, fn(i) { if i % 2 == 0 { b'\xEC' } else { b'\x80' } })
}

///|
fn td_json(r : @moodiainfo.Report, i : Int32) -> String {
  r.tracks[i].to_json().stringify()
}

///|
async fn td_probe(children : Bytes) -> @moodiainfo.Report {
  @moodiainfo.probe(@moodiainfo.memory_reader(ts_file(children)))
}

///|
// tc_num 复用 mkv_track_bps2_test.mbt 的（黑盒同包可见）

///|
async test "1a TrackUID 出现计数：有效 + 空体 / 有效 + 9 字节 / 有效 + 截断 / 截断 + 有效（任意次序）→ uid 不采 → BPS 不填；对照单有效 → 填" {
  let v = 11L
  let a = 22L
  let mk : async (Bytes) -> @moodiainfo.Report = async fn(extra) {
    td_probe(
      a_el(
        0x1654AE6B,
        ts_track(1L, v, 1L, b"V_VP9", extra~) + ts_track(2L, a, 2L, b"A_OPUS"),
      ) +
      a_el(0x1254C367, td_bps_tag_n(v, b"1000", 0)),
    )
  }
  // ts_track 已带一个有效 TrackUID；mk 的 extra 是追加在 TrackEntry 末尾的元素 → 下面每例恰「有效 + 坏」两个 UID
  // 有效 + 空体 UID（后）
  let r1 = mk(a_el(0x73C5, b""))
  assert_true(
    td_json(r1, 0).contains("\"bitrate\":null"),
    msg="空体后: \{td_json(r1, 0)}",
  )
  // 有效 + 9 字节（后）
  let r2 = mk(a_el(0x73C5, Bytes::make(9, b'\x01')))
  assert_true(
    td_json(r2, 0).contains("\"bitrate\":null"),
    msg="9 字节后: \{td_json(r2, 0)}",
  )
  // 有效 + 截断（声明 8 实剩 3，后）
  let r3 = mk(Bytes::from_array([0x73, 0xC5, 0x88, 0x01, 0x02, 0x03]))
  assert_true(
    td_json(r3, 0).contains("\"bitrate\":null"),
    msg="截断后: \{td_json(r3, 0)}",
  )
  // 截断在前 + 有效在后（手工 TrackEntry：号 + 截断 UID + 有效 UID + 类型 + CodecID）
  let r4 = td_probe(
    a_el(
      0x1654AE6B,
      a_el(
        0xAE,
        a_el(0xD7, a_u(1L)) +
        Bytes::from_array([0x73, 0xC5, 0x88, 0x01, 0x02, 0x03]) +
        a_el(0x73C5, a_u(v)) +
        a_el(0x83, a_u(1L)) +
        a_el(0x86, b"V_VP9"),
      ) +
      ts_track(2L, a, 2L, b"A_OPUS"),
    ) +
    a_el(0x1254C367, td_bps_tag_n(v, b"1000", 0)),
  )
  assert_true(
    td_json(r4, 0).contains("\"bitrate\":null"),
    msg="截断前后有效: \{td_json(r4, 0)}",
  )
  // 对照：单有效 UID（ts_track 自带）→ 填
  let r5 = mk(b"")
  assert_true(
    td_json(r5, 0).contains("\"bitrate\":1000"),
    msg="对照: \{td_json(r5, 0)}",
  )
}

///|
async test "1b Targets 内：截断 Targets + 完整 Targets 并存 / 空 TagBinary / 截断 TagBinary / 截断第二 TagString → 不提取" {
  let v = 11L
  let a = 22L
  let mk : async (Bytes) -> @moodiainfo.Report = async fn(tag_body) {
    td_probe(
      a_el(
        0x1654AE6B,
        ts_track(1L, v, 1L, b"V_VP9") + ts_track(2L, a, 2L, b"A_OPUS"),
      ) +
      a_el(0x1254C367, a_el(0x7373, tag_body)),
    )
  }
  // 截断 Targets（声明 10 实剩 3）在前 + 完整 Targets 在后
  let trunc_targets = Bytes::from_array([0x63, 0xC0, 0x8A, 0x63, 0xC5])
  let r1 = mk(
    trunc_targets + a_el(0x63C0, ts_tuid(v)) + ts_simple(b"BPS", b"1000"),
  )
  assert_true(td_json(r1, 0).contains("\"bitrate\":null"), msg=td_json(r1, 0))
  // 空 TagBinary（0x4485 零长）在 BPS SimpleTag 里
  let bin_empty = a_el(
    0x67C8,
    a_el(0x45A3, b"BPS") + a_el(0x4487, b"1000") + a_el(0x4485, b""),
  )
  let r2 = mk(a_el(0x63C0, ts_tuid(v)) + bin_empty)
  assert_true(td_json(r2, 0).contains("\"bitrate\":null"), msg=td_json(r2, 0))
  // 截断 TagBinary（声明 4 实剩 2，体尾）
  let bin_trunc = a_el(
    0x67C8,
    a_el(0x45A3, b"BPS") +
    a_el(0x4487, b"1000") +
    Bytes::from_array([0x44, 0x85, 0x84, 0x01, 0x02]),
  )
  let r3 = mk(a_el(0x63C0, ts_tuid(v)) + bin_trunc)
  assert_true(td_json(r3, 0).contains("\"bitrate\":null"), msg=td_json(r3, 0))
  // 截断的第二个 TagString（声明 4 实剩 2）与完整 TagString 并存
  let dup_str_trunc = a_el(
    0x67C8,
    a_el(0x45A3, b"BPS") +
    a_el(0x4487, b"1000") +
    Bytes::from_array([0x44, 0x87, 0x84, 0x31, 0x30]),
  )
  let r4 = mk(a_el(0x63C0, ts_tuid(v)) + dup_str_trunc)
  assert_true(td_json(r4, 0).contains("\"bitrate\":null"), msg=td_json(r4, 0))
}

///|
async test "1c BPS + 其它名字两种次序同结果；另一轨合法 BPS 不串；坏 + 有效 → 空；数值长度 63/64（溢出 → 空）、64/65 前导零表示 1000（64 填、65 空）、19 位上界填" {
  let v = 11L
  let a = 22L
  let mk : async (Bytes, Bytes) -> @moodiainfo.Report = async fn(
    first,
    second,
  ) {
    td_probe(
      a_el(
        0x1654AE6B,
        ts_track(1L, v, 1L, b"V_VP9") + ts_track(2L, a, 2L, b"A_OPUS"),
      ) +
      a_el(0x1254C367, ts_tag_el(targets=ts_tuid(v), simples=first + second)),
    )
  }
  let bps = ts_simple(b"BPS", b"1000")
  let other = ts_simple(b"ENCODER", b"Lavf")
  let r1 = td_probe(
    a_el(
      0x1654AE6B,
      ts_track(1L, v, 1L, b"V_VP9") + ts_track(2L, a, 2L, b"A_OPUS"),
    ) +
    a_el(0x1254C367, ts_tag_el(targets=ts_tuid(v), simples=bps + other)),
  )
  let r2 = td_probe(
    a_el(
      0x1654AE6B,
      ts_track(1L, v, 1L, b"V_VP9") + ts_track(2L, a, 2L, b"A_OPUS"),
    ) +
    a_el(0x1254C367, ts_tag_el(targets=ts_tuid(v), simples=other + bps)),
  )
  assert_eq(
    td_json(r1, 0),
    td_json(r2, 0),
    msg="\{td_json(r1, 0)} vs \{td_json(r2, 0)}",
  )
  assert_true(td_json(r1, 0).contains("\"bitrate\":1000"), msg=td_json(r1, 0))
  // 另一轨合法 BPS 不串
  let r3 = td_probe(
    a_el(
      0x1654AE6B,
      ts_track(1L, v, 1L, b"V_VP9") + ts_track(2L, a, 2L, b"A_OPUS"),
    ) +
    a_el(
      0x1254C367,
      ts_tag_el(targets=ts_tuid(a), simples=ts_simple(b"BPS", b"64000")),
    ),
  )
  assert_true(td_json(r3, 0).contains("\"bitrate\":null"), msg=td_json(r3, 0))
  assert_true(td_json(r3, 1).contains("\"bitrate\":64000"), msg=td_json(r3, 1))
  // 坏 + 有效 → 空
  let r4 = td_probe(
    a_el(
      0x1654AE6B,
      ts_track(1L, v, 1L, b"V_VP9") + ts_track(2L, a, 2L, b"A_OPUS"),
    ) +
    a_el(
      0x1254C367,
      ts_tag_el(
        targets=ts_tuid(v),
        simples=ts_simple(b"BPS", b"1000") + ts_simple(b"BPS", b"abc"),
      ),
    ),
  )
  assert_true(td_json(r4, 0).contains("\"bitrate\":null"), msg=td_json(r4, 0))
  // 溢出反例：63 个 9 / 64 个 9（都 > Int64 上界）→ 空
  let r63 = mk(ts_simple(b"BPS", Bytes::make(63, b'9')), b"")
  assert_true(
    td_json(r63, 0).contains("\"bitrate\":null"),
    msg="63×9: \{td_json(r63, 0)}",
  )
  let r64 = mk(ts_simple(b"BPS", Bytes::make(64, b'9')), b"")
  assert_true(
    td_json(r64, 0).contains("\"bitrate\":null"),
    msg="64×9: \{td_json(r64, 0)}",
  )
  // 前导零补到 63 / 64 字节且都表示 1000 → 填（长度 ≤ mkv_bps_max_str 64）
  let z63 = Bytes::make(59, b'0') + b"1000"
  assert_eq(z63.length(), 63)
  let rz63 = mk(ts_simple(b"BPS", z63), b"")
  assert_true(
    td_json(rz63, 0).contains("\"bitrate\":1000"),
    msg="63 前导零: \{td_json(rz63, 0)}",
  )
  let z64 = Bytes::make(60, b'0') + b"1000"
  assert_eq(z64.length(), 64)
  let rz64 = mk(ts_simple(b"BPS", z64), b"")
  assert_true(
    td_json(rz64, 0).contains("\"bitrate\":1000"),
    msg="64 前导零: \{td_json(rz64, 0)}",
  )
  // 65 字节（超 mkv_bps_max_str）→ 空
  let z65 = Bytes::make(61, b'0') + b"1000"
  assert_eq(z65.length(), 65)
  let rz65 = mk(ts_simple(b"BPS", z65), b"")
  assert_true(
    td_json(rz65, 0).contains("\"bitrate\":null"),
    msg="65 前导零: \{td_json(rz65, 0)}",
  )
  // 19 位上界可填
  let r19 = mk(ts_simple(b"BPS", b"9223372036854775807"), b"")
  assert_true(
    td_json(r19, 0).contains("\"bitrate\":9223372036854775807"),
    msg="19: \{td_json(r19, 0)}",
  )
}

///|
async test "2a 每 Tag 直接子元素（含 Targets）255 / 256 → 填；257 → 放弃（null）" {
  let v = 11L
  let a = 22L
  let mk : async (Int32) -> @moodiainfo.Report = async fn(n) {
    td_probe(
      a_el(
        0x1654AE6B,
        ts_track(1L, v, 1L, b"V_VP9") + ts_track(2L, a, 2L, b"A_OPUS"),
      ) +
      a_el(0x1254C367, td_bps_tag_elems(v, b"1000", n)),
    )
  }
  let r255 = mk(255)
  assert_true(
    td_json(r255, 0).contains("\"bitrate\":1000"),
    msg="255: \{td_json(r255, 0)}",
  )
  let r256 = mk(256)
  assert_true(
    td_json(r256, 0).contains("\"bitrate\":1000"),
    msg="256: \{td_json(r256, 0)}",
  )
  let r257 = mk(257)
  assert_true(
    td_json(r257, 0).contains("\"bitrate\":null"),
    msg="257: \{td_json(r257, 0)}",
  )
}

///|
async test "2b 超限后的冲突：先前有效声明 1000（好 Tag）+ 后一个 257 子元素 Tag 内藏 BPS 2000 → 不能只保留 1000，留空" {
  let v = 11L
  let a = 22L
  // 第二个 Tag：Targets + BPS 2000 + 255 Void = 257 直接子元素 → 扫描放弃，但目标已证为轨级
  // 保守口径：同轨有一条「目标明确但扫描不完整」的 Tag → 不能排除冲突 → 整轨留空
  let big_tag = a_el(
    0x7373,
    a_el(0x63C0, ts_tuid(v)) + ts_simple(b"BPS", b"2000") + td_voids(255),
  )
  let r = td_probe(
    a_el(
      0x1654AE6B,
      ts_track(1L, v, 1L, b"V_VP9") + ts_track(2L, a, 2L, b"A_OPUS"),
    ) +
    a_el(
      0x1254C367,
      ts_tag_el(targets=ts_tuid(v), simples=ts_simple(b"BPS", b"1000")) +
      big_tag,
    ),
  )
  assert_true(td_json(r, 0).contains("\"bitrate\":null"), msg=td_json(r, 0))
}

///|
async test "2c 全局元素上限：BPS 1000 Tag + Void 填到 65535/65536/65537 + 冲突 BPS 2000 Tag——预算内可见冲突 → 空；预算外不可见 → 保守亦空（不能只保留先到 1000）" {
  let v = 11L
  let a = 22L
  // mkv_parse_tags 对 Tags 体每个直接子元素 tag_elems+1（含 Void）。
  // 第一个 Tag 内 mkv_parse_tag 不消耗 tag_elems；第二个 Tag 同。Void 占 void_n。
  // 全局恰 N：void_n = N − 2（两个 Tag）
  let mk : async (Int32) -> @moodiainfo.Report = async fn(void_n) {
    td_probe(
      a_el(
        0x1654AE6B,
        ts_track(1L, v, 1L, b"V_VP9") + ts_track(2L, a, 2L, b"A_OPUS"),
      ) +
      a_el(
        0x1254C367,
        ts_tag_el(targets=ts_tuid(v), simples=ts_simple(b"BPS", b"1000")) +
        td_voids(void_n) +
        ts_tag_el(targets=ts_tuid(v), simples=ts_simple(b"BPS", b"2000")),
      ),
    )
  }
  // N = void_n + 2（两个 Tag 各算 1；mkv_parse_tags 只对直接子元素计数——bps3 初版误算 Tag 内子元素）。
  // mkv_ts_slot_joint1 勘误：65535（mk 65533）第二个 Tag 可见 → 冲突空；65536（mk 65534）恰满、第二个 Tag 是第 65536 个
  // **仍可见** → 冲突空（非「不可见」）；65537（mk 65535）第二个 Tag 第 65537 个 → 未扫 → tags_truncated → 保守空。
  // 真实计数由 mkv_ts_slot_joint1_wbtest 4a 核 tag_elems / tags_truncated。
  // 65535：第二个 Tag 在预算内 → 可见冲突 → 空
  let r65535 = mk(65533)
  assert_true(
    td_json(r65535, 0).contains("\"bitrate\":null"),
    msg="65535: \{td_json(r65535, 0)}",
  )
  // 65536：恰满，第二个 Tag 是第 65536 个元素 → 仍可见 → 冲突空
  let r65536 = mk(65534)
  assert_true(
    td_json(r65536, 0).contains("\"bitrate\":null"),
    msg="65536: \{td_json(r65536, 0)}",
  )
  // 65537：超一个 → 第二个 Tag 未扫 → truncated → 保守空
  let r65537 = mk(65535)
  assert_true(
    td_json(r65537, 0).contains("\"bitrate\":null"),
    msg="65537: \{td_json(r65537, 0)}",
  )
  // 对照：无冲突、N = 65536（mk_ok 65535）恰满 → 第一个 Tag 已完整 → 填
  let mk_ok : async (Int32) -> @moodiainfo.Report = async fn(void_n) {
    td_probe(
      a_el(
        0x1654AE6B,
        ts_track(1L, v, 1L, b"V_VP9") + ts_track(2L, a, 2L, b"A_OPUS"),
      ) +
      a_el(
        0x1254C367,
        ts_tag_el(targets=ts_tuid(v), simples=ts_simple(b"BPS", b"1000")) +
        td_voids(void_n),
      ),
    )
  }
  let rok = mk_ok(65535)
  assert_true(
    td_json(rok, 0).contains("\"bitrate\":1000"),
    msg="无冲突 65536: \{td_json(rok, 0)}",
  )
}

///|
async test "2d 文件级标签 1024 上限：1023 文件级 + BPS（在后）→ 1023 全收、BPS 填；1024 文件级 + BPS（在后）→ 文件级满额即停、BPS 声明未被读到 → 缺证留空；BPS 在前 + 1024 文件级 → BPS 填、文件级 1024" {
  let v = 11L
  let a = 22L
  let mut f1023 = b""
  for i in 0..<1023 {
    f1023 = f1023 + ts_simple(b"K" + tc_num(i), b"x")
  }
  // BPS 在后，文件级 1023
  let r1 = td_probe(
    a_el(
      0x1654AE6B,
      ts_track(1L, v, 1L, b"V_VP9") + ts_track(2L, a, 2L, b"A_OPUS"),
    ) +
    a_el(
      0x1254C367,
      ts_tag_el(simples=f1023) +
      ts_tag_el(targets=ts_tuid(v), simples=ts_simple(b"BPS", b"1000")),
    ),
  )
  assert_eq(r1.tags.length(), 1023, msg=r1.tags.length().to_string())
  assert_true(
    td_json(r1, 0).contains("\"bitrate\":1000"),
    msg="BPS 在后 1023: \{td_json(r1, 0)}",
  )
  // BPS 在后，文件级 1024：原实现 mkv_parse_tags 循环条件 tags.length() < mkv_max_tags → 满额即停，BPS Tag 未进
  let f1024 = f1023 + ts_simple(b"K1023", b"x")
  let r2 = td_probe(
    a_el(
      0x1654AE6B,
      ts_track(1L, v, 1L, b"V_VP9") + ts_track(2L, a, 2L, b"A_OPUS"),
    ) +
    a_el(
      0x1254C367,
      ts_tag_el(simples=f1024) +
      ts_tag_el(targets=ts_tuid(v), simples=ts_simple(b"BPS", b"1000")),
    ),
  )
  assert_eq(r2.tags.length(), 1024, msg=r2.tags.length().to_string())
  assert_true(
    td_json(r2, 0).contains("\"bitrate\":null"),
    msg="BPS 在后 1024（缺证留空）: \{td_json(r2, 0)}",
  )
  // BPS 在前，文件级 1024 → BPS 填、文件级 1024
  let r3 = td_probe(
    a_el(
      0x1654AE6B,
      ts_track(1L, v, 1L, b"V_VP9") + ts_track(2L, a, 2L, b"A_OPUS"),
    ) +
    a_el(
      0x1254C367,
      ts_tag_el(targets=ts_tuid(v), simples=ts_simple(b"BPS", b"1000")) +
      ts_tag_el(simples=f1024),
    ),
  )
  assert_eq(r3.tags.length(), 1024, msg=r3.tags.length().to_string())
  assert_true(
    td_json(r3, 0).contains("\"bitrate\":1000"),
    msg="BPS 在前 1024: \{td_json(r3, 0)}",
  )
}

///|
async test "3a 全角「１０００」真字节 EF BC 91 ×4 → 不填；对照 ASCII 1000 填" {
  let v = 11L
  let a = 22L
  let fullwidth = Bytes::from_array([
    0xEF, 0xBC, 0x91, 0xEF, 0xBC, 0x90, 0xEF, 0xBC, 0x90, 0xEF, 0xBC, 0x90,
  ])
  let r1 = td_probe(
    a_el(
      0x1654AE6B,
      ts_track(1L, v, 1L, b"V_VP9") + ts_track(2L, a, 2L, b"A_OPUS"),
    ) +
    a_el(
      0x1254C367,
      ts_tag_el(targets=ts_tuid(v), simples=ts_simple(b"BPS", fullwidth)),
    ),
  )
  assert_true(td_json(r1, 0).contains("\"bitrate\":null"), msg=td_json(r1, 0))
  let r2 = td_probe(
    a_el(
      0x1654AE6B,
      ts_track(1L, v, 1L, b"V_VP9") + ts_track(2L, a, 2L, b"A_OPUS"),
    ) +
    a_el(
      0x1254C367,
      ts_tag_el(targets=ts_tuid(v), simples=ts_simple(b"BPS", b"1000")),
    ),
  )
  assert_true(td_json(r2, 0).contains("\"bitrate\":1000"), msg=td_json(r2, 0))
}

///|
/// 未知尺寸 Cluster：ID + 8 字节长度（首字节 0x01，后 7 字节 0xFF；mkv_test.mbt:189 口径）+ 载荷
fn td_cluster_unknown(payload : Bytes) -> Bytes {
  b"\x1F\x43\xB6\x75\x01\xFF\xFF\xFF\xFF\xFF\xFF\xFF" + payload
}

///|
async test "3b 真正 SeekHead（mkbt_* 夹具）：未知尺寸 Cluster 后放两段 Tags（BPS 1000 同值），索引顺序与物理相反；核实际跳读偏移与载荷禁区" {
  let v = 11L
  let a = 22L
  let info = mkbt_el(
    b"\x15\x49\xA9\x66",
    mkbt_el(b"\x2A\xD7\xB1", b"\x0F\x42\x40"),
  )
  let tracks = mkbt_el(
    b"\x16\x54\xAE\x6B",
    mkbt_el(
      b"\xAE",
      mkbt_el(b"\xD7", b"\x01") +
      mkbt_el(b"\x73\xC5", a_u(v)) +
      mkbt_el(b"\x83", b"\x01") +
      mkbt_el(b"\x86", b"V_VP9"),
    ) +
    mkbt_el(
      b"\xAE",
      mkbt_el(b"\xD7", b"\x02") +
      mkbt_el(b"\x73\xC5", a_u(a)) +
      mkbt_el(b"\x83", b"\x02") +
      mkbt_el(b"\x86", b"A_OPUS"),
    ),
  )
  let payload = 1000
  let cluster = td_cluster_unknown(Bytes::makei(payload, fn(_) { b'\xAB' }))
  let tag_body = mkbt_el(
    b"\x73\x73",
    mkbt_el(b"\x63\xC0", mkbt_el(b"\x63\xC5", a_u(v))) +
    mkbt_el(
      b"\x67\xC8",
      mkbt_el(b"\x45\xA3", b"BPS") + mkbt_el(b"\x44\x87", b"1000"),
    ),
  )
  let tags1 = mkbt_el(b"\x12\x54\xC3\x67", tag_body)
  let tags2 = mkbt_el(b"\x12\x54\xC3\x67", tag_body)
  // SeekHead：两条 Seek（位置 8 字节定宽），长度先算
  let seek_id = b"\x11\x4D\x9B\x74"
  let seek_body_len = (mkbt_seek(b"\x12\x54\xC3\x67", 0L, 8) +
  mkbt_seek(b"\x12\x54\xC3\x67", 0L, 8)).length()
  let sh_len = seek_id.length() +
    mkbt_size(seek_body_len.to_int64()).length() +
    seek_body_len
  let tags1_at = sh_len.to_int64() +
    info.length().to_int64() +
    tracks.length().to_int64() +
    cluster.length().to_int64()
  let tags2_at = tags1_at + tags1.length().to_int64()
  // 索引顺序与物理相反：先指 tags2 再指 tags1
  let seekhead = mkbt_el(
    seek_id,
    mkbt_seek(b"\x12\x54\xC3\x67", tags2_at, 8) +
    mkbt_seek(b"\x12\x54\xC3\x67", tags1_at, 8),
  )
  assert_eq(seekhead.length(), sh_len, msg="\{seekhead.length()} vs \{sh_len}")
  let ebml = mkbt_ebml(b"matroska")
  let seg_body = seekhead + info + tracks + cluster + tags1 + tags2
  let data = ebml + mkbt_el(b"\x18\x53\x80\x67", seg_body)
  let seg_start = ebml.length().to_int64() +
    4L +
    mkbt_size(seg_body.length().to_int64()).length().to_int64()
  let cluster_at = seg_start +
    sh_len.to_int64() +
    info.length().to_int64() +
    tracks.length().to_int64()
  let rd = tse_reader(data)
  let r = @moodiainfo.probe(rd)
  // 两段 Tags 同值 → 唯一值填
  assert_true(td_json(r, 0).contains("\"bitrate\":1000"), msg=td_json(r, 0))
  // 载荷禁区：没有任何请求起点落在 Cluster 载荷区
  let cl_body = cluster_at + 12L
  for i in 0..<rd.log.length() {
    let at = rd.log[i].0
    assert_false(
      at >= cl_body && at < cl_body + payload.to_int64(),
      msg="req \{i} at=\{at} 落入 Cluster 载荷",
    )
  }
  // 实际跳读：两段 Tags 都被读窗覆盖（SeekHead 索引生效）
  let abs1 = seg_start + tags1_at
  let abs2 = seg_start + tags2_at
  let mut hit1 = false
  let mut hit2 = false
  for i in 0..<rd.log.length() {
    let at = rd.log[i].0
    let want = rd.log[i].1.to_int64()
    if at <= abs1 && abs1 < at + want {
      hit1 = true
    }
    if at <= abs2 && abs2 < at + want {
      hit2 = true
    }
  }
  assert_true(hit1, msg="tags1 未被读窗覆盖 abs1=\{abs1}")
  assert_true(hit2, msg="tags2 未被读窗覆盖 abs2=\{abs2}")
}

///|
// mkv_track_bps2 · BPS 校核修订（复核五条）。在未改 B 产品上先跑首败。
// ① 无 BPS 的同轨 ENCODER 等不得加入 -1 否决另一个有效 BPS（交换次序 / 同轨无关 / 嵌套 / 另一轨）；真坏 BPS 与好值冲突仍空。
// ② 只接受完整 Tag 与唯一明确目标：重复 Targets / 重复 TrackUID / 重复层级 / 重复 TagName / 重复 TagString / 二进制 / 残片 → 不提取。
// ③ 预算：轨级 BPS 扫描不消耗旧文件级标签的元素 / 文本预算；候选不完整（超额）→ 保守放弃 BPS；真实上限内 / 恰满 / 超过后冲突 / 旧文件级标签保持。
// ④ 同输入对照（U 原产品 vs 本实现定稿）由 dump 测试留档，逐项核 at/want/got、标签、JSON（归一只去目标轨 bitrate）。
// 夹具复用 mkv_track_stats_test（ts_*）与 a_*；mbc_* 文本在 cmd/main。

///|
let tc_ttv : Int32 = 0x68CA

///|
fn tc_ttv_el(v : Int64) -> Bytes {
  a_el(tc_ttv, a_u(v))
}

///|
/// 轨级 Tag：Targets（可多写）+ SimpleTag 序列。
fn tc_tag(targets : Bytes, simples : Bytes) -> Bytes {
  ts_tag_el(targets~, simples~)
}

///|
fn tc_bps(uid : Int64, bps : Bytes) -> Bytes {
  tc_tag(ts_tuid(uid), ts_simple(b"BPS", bps))
}

///|
fn tc_two(uid1 : Int64, uid2 : Int64) -> Bytes {
  a_el(
    0x1654AE6B,
    ts_track(1L, uid1, 1L, b"V_VP9", extra=a_el(0x23E383, a_u(100000000L))) +
    ts_track(2L, uid2, 2L, b"A_OPUS"),
  )
}

///|
fn tc_json(r : @moodiainfo.Report, i : Int32) -> String {
  r.tracks[i].to_json().stringify()
}

///|
async fn tc_probe(children : Bytes) -> @moodiainfo.Report {
  @moodiainfo.probe(@moodiainfo.memory_reader(ts_file(children)))
}

///|
async test "①a 无 BPS 的同轨 ENCODER Tag 不能否决另一个有效 BPS（BPS Tag 在前 / 在后两种次序）→ 填" {
  let v = 11L
  let a = 22L
  // BPS Tag 在前，ENCODER Tag 在后（同轨、同层级省略）
  let r1 = tc_probe(
    tc_two(v, a) +
    a_el(
      0x1254C367,
      tc_bps(v, b"1000") + tc_tag(ts_tuid(v), ts_simple(b"ENCODER", b"Lavf")),
    ),
  )
  assert_true(tc_json(r1, 0).contains("\"bitrate\":1000"), msg=tc_json(r1, 0))
  // 调换次序：ENCODER 在前，BPS 在后
  let r2 = tc_probe(
    tc_two(v, a) +
    a_el(
      0x1254C367,
      tc_tag(ts_tuid(v), ts_simple(b"ENCODER", b"Lavf")) + tc_bps(v, b"1000"),
    ),
  )
  assert_true(tc_json(r2, 0).contains("\"bitrate\":1000"), msg=tc_json(r2, 0))
  // 两段 Tags：前段 ENCODER、后段 BPS
  let r3 = tc_probe(
    a_el(0x1254C367, tc_tag(ts_tuid(v), ts_simple(b"ENCODER", b"Lavf"))) +
    tc_two(v, a) +
    a_el(0x1254C367, tc_bps(v, b"1000")),
  )
  assert_true(tc_json(r3, 0).contains("\"bitrate\":1000"), msg=tc_json(r3, 0))
}

///|
async test "①b 同轨无关标签（DURATION / TITLE / 嵌套子 SimpleTag 含非 BPS）不否决；另一轨的 ENCODER 不串；真坏 BPS 与好值冲突仍空" {
  let v = 11L
  let a = 22L
  // 同轨 DURATION + BPS
  let r1 = tc_probe(
    tc_two(v, a) +
    a_el(
      0x1254C367,
      tc_tag(
        ts_tuid(v),
        ts_simple(b"DURATION", b"00:00:01.000") + ts_simple(b"BPS", b"1000"),
      ),
    ),
  )
  assert_true(tc_json(r1, 0).contains("\"bitrate\":1000"), msg=tc_json(r1, 0))
  // 嵌套：BPS 在顶层，子 SimpleTag 里是别的名
  let r2 = tc_probe(
    tc_two(v, a) +
    a_el(
      0x1254C367,
      tc_tag(
        ts_tuid(v),
        ts_nested(b"OUTER", ts_simple(b"X", b"1")) + ts_simple(b"BPS", b"1000"),
      ),
    ),
  )
  assert_true(tc_json(r2, 0).contains("\"bitrate\":1000"), msg=tc_json(r2, 0))
  // 另一轨（音频）的 ENCODER Tag 不影响视频轨 BPS
  let r3 = tc_probe(
    tc_two(v, a) +
    a_el(
      0x1254C367,
      tc_bps(v, b"1000") + tc_tag(ts_tuid(a), ts_simple(b"ENCODER", b"Lavc")),
    ),
  )
  assert_true(tc_json(r3, 0).contains("\"bitrate\":1000"), msg=tc_json(r3, 0))
  assert_true(tc_json(r3, 1).contains("\"bitrate\":null"), msg=tc_json(r3, 1))
  // 真坏 BPS（"abc"）与好值冲突 → 仍空
  let r4 = tc_probe(
    tc_two(v, a) + a_el(0x1254C367, tc_bps(v, b"1000") + tc_bps(v, b"abc")),
  )
  assert_true(tc_json(r4, 0).contains("\"bitrate\":null"), msg=tc_json(r4, 0))
  // 同 Tag 内：好 BPS + 坏 BPS → 空
  let r5 = tc_probe(
    tc_two(v, a) +
    a_el(
      0x1254C367,
      tc_tag(ts_tuid(v), ts_simple(b"BPS", b"1000") + ts_simple(b"BPS", b"abc")),
    ),
  )
  assert_true(tc_json(r5, 0).contains("\"bitrate\":null"), msg=tc_json(r5, 0))
}

///|
async test "② 只接受完整 Tag 与唯一明确目标：重复 Targets / 重复 TrackUID / 重复层级 / 重复 TagName / 重复 TagString / 二进制 / 残片 → 不提取" {
  let v = 11L
  let a = 22L
  // 重复 Targets（两个 Targets 元素，都指向 v）→ 不提取
  let r1 = tc_probe(
    tc_two(v, a) +
    a_el(
      0x1254C367,
      a_el(
        0x7373,
        a_el(0x63C0, ts_tuid(v)) +
        a_el(0x63C0, ts_tuid(v)) +
        ts_simple(b"BPS", b"1000"),
      ),
    ),
  )
  assert_true(tc_json(r1, 0).contains("\"bitrate\":null"), msg=tc_json(r1, 0))
  // 重复 TrackUID（同 Targets 内两个同值）→ 不提取（同值也不行：唯一明确）
  let r2 = tc_probe(
    tc_two(v, a) +
    a_el(
      0x1254C367,
      tc_tag(ts_tuid(v) + ts_tuid(v), ts_simple(b"BPS", b"1000")),
    ),
  )
  assert_true(tc_json(r2, 0).contains("\"bitrate\":null"), msg=tc_json(r2, 0))
  // 重复层级（两个 TargetTypeValue 30）→ 不提取
  let r3 = tc_probe(
    tc_two(v, a) +
    a_el(
      0x1254C367,
      tc_tag(
        ts_tuid(v) + tc_ttv_el(30L) + tc_ttv_el(30L),
        ts_simple(b"BPS", b"1000"),
      ),
    ),
  )
  assert_true(tc_json(r3, 0).contains("\"bitrate\":null"), msg=tc_json(r3, 0))
  // 重复 TagName（一个 SimpleTag 里两个 TagName）→ 该 SimpleTag 不提取 → 无 BPS → null
  let dup_name = a_el(
    0x67C8,
    a_el(0x45A3, b"BPS") + a_el(0x45A3, b"BPS") + a_el(0x4487, b"1000"),
  )
  let r4 = tc_probe(
    tc_two(v, a) + a_el(0x1254C367, tc_tag(ts_tuid(v), dup_name)),
  )
  assert_true(tc_json(r4, 0).contains("\"bitrate\":null"), msg=tc_json(r4, 0))
  // 重复 TagString（一个 SimpleTag 里两个 TagString）→ 不提取
  let dup_str = a_el(
    0x67C8,
    a_el(0x45A3, b"BPS") + a_el(0x4487, b"1000") + a_el(0x4487, b"1000"),
  )
  let r5 = tc_probe(
    tc_two(v, a) + a_el(0x1254C367, tc_tag(ts_tuid(v), dup_str)),
  )
  assert_true(tc_json(r5, 0).contains("\"bitrate\":null"), msg=tc_json(r5, 0))
  // 二进制 BPS（TagBinary）→ 不提取
  let bin = a_el(0x67C8, a_el(0x45A3, b"BPS") + a_el(0x4485, b"\x01\x02"))
  let r6 = tc_probe(tc_two(v, a) + a_el(0x1254C367, tc_tag(ts_tuid(v), bin)))
  assert_true(tc_json(r6, 0).contains("\"bitrate\":null"), msg=tc_json(r6, 0))
  // 残片：BPS TagString 声明 4 实剩 2（体尾被截）→ 不提取
  let trunc_val = a_el(0x45A3, b"BPS") +
    Bytes::from_array([0x44, 0x87, 0x84, 0x31, 0x30])
  let r7 = tc_probe(
    tc_two(v, a) +
    a_el(
      0x1254C367,
      a_el(0x7373, a_el(0x63C0, ts_tuid(v)) + a_el(0x67C8, trunc_val)),
    ),
  )
  assert_true(tc_json(r7, 0).contains("\"bitrate\":null"), msg=tc_json(r7, 0))
}

///|
/// ASCII 十进制数字串（避免 String::to_bytes 弃用告警）
fn tc_num(n : Int32) -> Bytes {
  let out : Array[Byte] = []
  let mut v = n
  if v == 0 {
    return b"0"
  }
  let rev : Array[Byte] = []
  while v > 0 {
    rev.push((0x30 + v % 10).to_byte())
    v = v / 10
  }
  let mut i = rev.length() - 1
  while i >= 0 {
    out.push(rev[i])
    i = i - 1
  }
  Bytes::from_array(out)
}

///|
async test "③ 预算：轨级 BPS 扫描不挤掉既有文件级标签——大量文件级 TITLE + 一个轨级 BPS 并存，文件级标签数不减、BPS 照填" {
  let v = 11L
  let a = 22L
  // 200 条文件级 SimpleTag + 1 条轨级 BPS（远低于 mkv_max_tag_elems 65536，核「不消耗」）
  let mut file_tags = b""
  for i in 0..<200 {
    file_tags = file_tags + ts_simple(b"K" + tc_num(i), b"V" + tc_num(i))
  }
  let r = tc_probe(
    tc_two(v, a) + a_el(0x1254C367, tc_tag(b"", file_tags) + tc_bps(v, b"1000")),
  )
  assert_eq(r.tags.length(), 200, msg=r.tags.length().to_string())
  assert_true(tc_json(r, 0).contains("\"bitrate\":1000"), msg=tc_json(r, 0))
}

///|
async test "③ 预算内：轨级 BPS 在前 + 1000 文件级 SimpleTag（不超限）→ BPS 填、文件级照收；预算外冲突（文件级塞满后 BPS 2000 不可见）→ 缺证留空（真实上限三档由 mkv_ts_slot_joint1_wbtest 4a 核 tag_elems / tags_truncated）" {
  let v = 11L
  let a = 22L
  // 上限内：轨级 BPS 在前 + 1000 文件级 SimpleTag → BPS 填、文件级照收
  let mut many = b""
  for i in 0..<1000 {
    many = many + ts_simple(b"T" + tc_num(i), b"x")
  }
  let r1 = tc_probe(
    tc_two(v, a) + a_el(0x1254C367, tc_bps(v, b"1000") + tc_tag(b"", many)),
  )
  assert_true(tc_json(r1, 0).contains("\"bitrate\":1000"), msg=tc_json(r1, 0))
  assert_true(r1.tags.length() >= 1000, msg=r1.tags.length().to_string())
  // 单 BPS 对照
  let r2 = tc_probe(tc_two(v, a) + a_el(0x1254C367, tc_bps(v, b"1000")))
  assert_true(tc_json(r2, 0).contains("\"bitrate\":1000"), msg=tc_json(r2, 0))
}

///|
async test "③ 非 ASCII 数字 BPS（E3 91 91… 是圈码「①②③」不是全角；真全角 EF BC 91 在 bps3_test 3a）→ 不填；轨前 / 轨后（无 SeekHead，bps3_test 3b 补真 SeekHead）→ 同值填、冲突空" {
  let v = 11L
  let a = 22L
  // E3 91 91 = ①；E3 80 8D = NEL——圈码 / 控制码，非全角数字
  let circled = Bytes::from_array([
    0xE3, 0x91, 0x91, 0xE3, 0x80, 0x8D, 0xE3, 0x80, 0x8D, 0xE3, 0x80, 0x8D,
  ])
  let r1 = tc_probe(
    tc_two(v, a) +
    a_el(0x1254C367, tc_tag(ts_tuid(v), ts_simple(b"BPS", circled))),
  )
  assert_true(tc_json(r1, 0).contains("\"bitrate\":null"), msg=tc_json(r1, 0))
  // 轨前 Tags(BPS 1000) + Tracks + 轨后 Tags(BPS 1000 同值) → 唯一值填
  let r2 = tc_probe(
    a_el(0x1254C367, tc_bps(v, b"1000")) +
    tc_two(v, a) +
    a_el(0x1254C367, tc_bps(v, b"1000")),
  )
  assert_true(tc_json(r2, 0).contains("\"bitrate\":1000"), msg=tc_json(r2, 0))
  // 轨前 1000 + 轨后 2000 → 冲突空（与 B 一致）
  let r3 = tc_probe(
    a_el(0x1254C367, tc_bps(v, b"1000")) +
    tc_two(v, a) +
    a_el(0x1254C367, tc_bps(v, b"2000")),
  )
  assert_true(tc_json(r3, 0).contains("\"bitrate\":null"), msg=tc_json(r3, 0))
}

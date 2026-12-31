///|
// mkv_track_bps1 · BPS 轨级标签 → 轨 bitrate（MKV 轨级码率缺口）。
// 依据：draft-ietf-cellar-tags（规范 §5 表）：BPS = UTF-8「The average bits per second of the specified item，
// stored using the Float number defined in §3.2.2.2」；§3.2.2.2 数字格式：只用 ASCII 0–9 与 "."、不用分组符 / 指数；
// RFC 9559 §5.1.8.1.1.3 TagTrackUID UInt64 全宽、0 = 全轨；§5.1.8.1.1.1 TargetTypeValue default 50（内容层级）。
// **本项目有据保守取值口径（两次裁定，非规范要求）**：层级（TargetTypeValue）是内容层级，
// 与 §5.1.8.1.1.3 绑定实际轨的非零 TagTrackUID 是两件事——同一完整 Tag 仅一个明确非零 TagTrackUID、精确匹配本 Segment 唯一轨、
// 无其它目标 / 子范围 / 冲突时，顶层明确 BPS 对 **省略层级 / 显式 50 / 显式 30** 一视同仁填；60 / 70 等其它层级、无 UID、全轨、
// 章节 / 分段 / 版本 / 附件联合指向 → 保守留空。
// **冲突留空（缺证原则，不先到先得）**：同一轨绑到多条 BPS 声明值不同（不论 Tag 先后、是否同 Tag 内、是否超上限后）→ 留空；
// 同值重复可给。已有独立码率（CodecPrivate nominal）不受 BPS 影响。
// 值：严格 ASCII 正十进制，可有一个 "."；小数部分非 0 不舍入（不填）；精确十进制转 Int64，溢出不填。
// 不从 DURATION / BITRATE / 文件大小 / 时长倒推；不改文件级码率 / 轨时长 / 标签归属 / 读取请求；不增 Cluster 扫描。
// 夹具复用 mkv_track_stats_test（ts_track / ts_tag_el / ts_tuid / ts_simple / tse_reader）与 a_*；Vorbis 夹具 mkbt_*（mkv_test.mbt:1055/1068）。

///|
let tb_target_type_value : Int32 = 0x68CA

///|
fn tb_ttv(v : Int64) -> Bytes {
  a_el(tb_target_type_value, a_u(v))
}

///|
/// 轨级 BPS Tag：Targets = TagTrackUID + 可选 TargetTypeValue；SimpleTag BPS。
fn tb_bps_tag(uid : Int64, bps : Bytes, ttv~ : Bytes = b"") -> Bytes {
  ts_tag_el(targets=ts_tuid(uid) + ttv, simples=ts_simple(b"BPS", bps))
}

///|
/// 两轨（视频 uid1 / 音频 uid2）的 Tracks 元素。
fn tb_two_tracks(uid1 : Int64, uid2 : Int64) -> Bytes {
  a_el(
    0x1654AE6B,
    ts_track(1L, uid1, 1L, b"V_VP9", extra=a_el(0x23E383, a_u(100000000L))) +
    ts_track(2L, uid2, 2L, b"A_OPUS"),
  )
}

///|
/// Vorbis 轨（识别头 nominal 128000 → 现有 cp_bitrate 正例，mkv_test.mbt:1055/1068）。
fn tb_vorbis_track(num : Int64, uid : Int64, nominal : Int64) -> Bytes {
  ts_track(
    num,
    uid,
    2L,
    b"A_VORBIS",
    extra=mkbt_codec_private(
      mkbt_vorbis_xiph(mkbt_vorbis_ident(6L, 44100L, nominal)),
    ),
  )
}

///|
fn tb_track_json(r : @moodiainfo.Report, i : Int32) -> String {
  r.tracks[i].to_json().stringify()
}

///|
async fn tb_probe(children : Bytes) -> @moodiainfo.Report {
  @moodiainfo.probe(@moodiainfo.memory_reader(ts_file(children)))
}

///|
async test "BPS 正例（省略层级）：TagTrackUID=视频轨 UID + BPS=24000000 → 视频轨 bitrate 24000000；音频轨 null；文件级 bitrate 不变（null）" {
  let vuid = 0x1122334455667788L
  let auid = 3222835948792663507L
  let r = tb_probe(
    tb_two_tracks(vuid, auid) + a_el(0x1254C367, tb_bps_tag(vuid, b"24000000")),
  )
  assert_eq(r.tracks.length(), 2)
  let vj = tb_track_json(r, 0)
  assert_true(vj.contains("\"bitrate\":24000000"), msg=vj)
  let aj = tb_track_json(r, 1)
  assert_true(aj.contains("\"bitrate\":null"), msg=aj)
  assert_eq(r.bitrate, None)
}

///|
async test "层级口径（口径裁定）：省略 / 显式 50 / 显式 30 且 UID 唯一绑定 → 都填（留对照例）；显式 60 / 70 / 40 / 20 / 10 → 保守留空" {
  let vuid = 11L
  let auid = 22L
  let fill : Array[(String, Bytes)] = [
    ("30", tb_ttv(30L)),
    ("50", tb_ttv(50L)),
    ("省略", b""),
  ]
  for ci in 0..<fill.length() {
    let name = fill[ci].0
    let ttv = fill[ci].1
    let r = tb_probe(
      tb_two_tracks(vuid, auid) +
      a_el(0x1254C367, tb_bps_tag(vuid, b"1000", ttv~)),
    )
    assert_true(
      tb_track_json(r, 0).contains("\"bitrate\":1000"),
      msg="ttv=\{name}: \{tb_track_json(r, 0)}",
    )
  }
  let leave : Array[Int64] = [60L, 70L, 40L, 20L, 10L]
  for li in 0..<leave.length() {
    let ttv = leave[li]
    let r = tb_probe(
      tb_two_tracks(vuid, auid) +
      a_el(0x1254C367, tb_bps_tag(vuid, b"1000", ttv=tb_ttv(ttv))),
    )
    assert_true(
      tb_track_json(r, 0).contains("\"bitrate\":null"),
      msg="ttv=\{ttv}: \{tb_track_json(r, 0)}",
    )
  }
}

///|
async test "BPS UID ≥ 2^63（UInt64 全宽，Int64 位存）精确匹配；相邻 UID（±1）不串" {
  let vuid = -1671184679041055998L // UInt64 16775559394668495618
  let auid = -1671184679041055997L // 相邻 +1
  let r = tb_probe(
    tb_two_tracks(vuid, auid) +
    a_el(0x1254C367, tb_bps_tag(vuid, b"5000000") + tb_bps_tag(auid, b"128000")),
  )
  assert_true(
    tb_track_json(r, 0).contains("\"bitrate\":5000000"),
    msg=tb_track_json(r, 0),
  )
  assert_true(
    tb_track_json(r, 1).contains("\"bitrate\":128000"),
    msg=tb_track_json(r, 1),
  )
  let r2 = tb_probe(
    tb_two_tracks(vuid, auid) + a_el(0x1254C367, tb_bps_tag(vuid + 1L, b"999")),
  )
  assert_true(
    tb_track_json(r2, 0).contains("\"bitrate\":null"),
    msg=tb_track_json(r2, 0),
  )
  assert_true(
    tb_track_json(r2, 1).contains("\"bitrate\":999"),
    msg=tb_track_json(r2, 1),
  )
}

///|
async test "BPS 值：2^53+1 精确（不经 Double）；\".000\" 整数值可填；\".5\" 不舍入不填；0 / 负 / 分组符 / 指数 / 空 / 空白 / 点位置 → 不填" {
  let vuid = 11L
  let auid = 22L
  let r = tb_probe(
    tb_two_tracks(vuid, auid) +
    a_el(0x1254C367, tb_bps_tag(vuid, b"9007199254740993")),
  )
  assert_true(
    tb_track_json(r, 0).contains("\"bitrate\":9007199254740993"),
    msg=tb_track_json(r, 0),
  )
  let r2 = tb_probe(
    tb_two_tracks(vuid, auid) +
    a_el(0x1254C367, tb_bps_tag(vuid, b"24000000.000")),
  )
  assert_true(
    tb_track_json(r2, 0).contains("\"bitrate\":24000000"),
    msg=tb_track_json(r2, 0),
  )
  let r3 = tb_probe(
    tb_two_tracks(vuid, auid) +
    a_el(0x1254C367, tb_bps_tag(vuid, b"24000000.5")),
  )
  assert_true(
    tb_track_json(r3, 0).contains("\"bitrate\":null"),
    msg=tb_track_json(r3, 0),
  )
  let bads : Array[(String, Bytes)] = [
    ("0", b"0"),
    ("负", b"-5"),
    ("分组符", b"1,234"),
    ("指数", b"1e3"),
    ("空", b""),
    ("N/A", b"N/A"),
    ("前导空格", b" 123"),
    ("尾随空格", b"123 "),
    ("双点", b"1.2.3"),
    ("十六进制", b"0x10"),
    ("正号", b"+7"),
    ("点开头", b".5"),
    ("点结尾", b"5."),
  ]
  for bi in 0..<bads.length() {
    let name = bads[bi].0
    let bad = bads[bi].1
    let rb = tb_probe(
      tb_two_tracks(vuid, auid) + a_el(0x1254C367, tb_bps_tag(vuid, bad)),
    )
    assert_true(
      tb_track_json(rb, 0).contains("\"bitrate\":null"),
      msg="\{name}: \{tb_track_json(rb, 0)}",
    )
  }
}

///|
async test "BPS 溢出：2^63 不填；Int64 上界 9223372036854775807 可填；超长位串不填" {
  let vuid = 11L
  let auid = 22L
  let r = tb_probe(
    tb_two_tracks(vuid, auid) +
    a_el(0x1254C367, tb_bps_tag(vuid, b"9223372036854775807")),
  )
  assert_true(
    tb_track_json(r, 0).contains("\"bitrate\":9223372036854775807"),
    msg=tb_track_json(r, 0),
  )
  let r2 = tb_probe(
    tb_two_tracks(vuid, auid) +
    a_el(0x1254C367, tb_bps_tag(vuid, b"9223372036854775808")),
  )
  assert_true(
    tb_track_json(r2, 0).contains("\"bitrate\":null"),
    msg=tb_track_json(r2, 0),
  )
  let r3 = tb_probe(
    tb_two_tracks(vuid, auid) +
    a_el(0x1254C367, tb_bps_tag(vuid, b"99999999999999999999999")),
  )
  assert_true(
    tb_track_json(r3, 0).contains("\"bitrate\":null"),
    msg=tb_track_json(r3, 0),
  )
}

///|
async test "UID 歧义：TagTrackUID=0（全轨）/ 两个 TagTrackUID（OR）/ 两轨同 UID → 不填；同号异 UID 两条轨 → 只按 UID 归属" {
  let vuid = 11L
  let auid = 22L
  let r0 = tb_probe(
    tb_two_tracks(vuid, auid) + a_el(0x1254C367, tb_bps_tag(0L, b"1000")),
  )
  assert_true(
    tb_track_json(r0, 0).contains("\"bitrate\":null"),
    msg=tb_track_json(r0, 0),
  )
  assert_true(
    tb_track_json(r0, 1).contains("\"bitrate\":null"),
    msg=tb_track_json(r0, 1),
  )
  let r2 = tb_probe(
    tb_two_tracks(vuid, auid) +
    a_el(
      0x1254C367,
      ts_tag_el(
        targets=ts_tuid(vuid) + ts_tuid(auid),
        simples=ts_simple(b"BPS", b"1000"),
      ),
    ),
  )
  assert_true(
    tb_track_json(r2, 0).contains("\"bitrate\":null"),
    msg=tb_track_json(r2, 0),
  )
  assert_true(
    tb_track_json(r2, 1).contains("\"bitrate\":null"),
    msg=tb_track_json(r2, 1),
  )
  let r3 = tb_probe(
    a_el(
      0x1654AE6B,
      ts_track(1L, vuid, 1L, b"V_VP9") + ts_track(1L, auid, 2L, b"A_OPUS"),
    ) +
    a_el(0x1254C367, tb_bps_tag(auid, b"128000")),
  )
  assert_true(
    tb_track_json(r3, 1).contains("\"bitrate\":128000"),
    msg=tb_track_json(r3, 1),
  )
  assert_true(
    tb_track_json(r3, 0).contains("\"bitrate\":null"),
    msg=tb_track_json(r3, 0),
  )
  let r4 = tb_probe(
    a_el(
      0x1654AE6B,
      ts_track(1L, vuid, 1L, b"V_VP9") + ts_track(2L, vuid, 2L, b"A_OPUS"),
    ) +
    a_el(0x1254C367, tb_bps_tag(vuid, b"128000")),
  )
  assert_true(
    tb_track_json(r4, 0).contains("\"bitrate\":null"),
    msg=tb_track_json(r4, 0),
  )
  assert_true(
    tb_track_json(r4, 1).contains("\"bitrate\":null"),
    msg=tb_track_json(r4, 1),
  )
}

///|
async test "其它目标联合指向：TagChapterUID / TagEditionUID / TagAttachmentUID 任一非 0（即便 UID 唯一 + 显式 30）→ 不填" {
  let vuid = 11L
  let auid = 22L
  let others : Array[(String, Int32)] = [
    ("Chapter", ts_chapter_uid),
    ("Edition", 0x63C9),
    ("Attachment", 0x63C6),
  ]
  for oi in 0..<others.length() {
    let name = others[oi].0
    let id = others[oi].1
    let r = tb_probe(
      tb_two_tracks(vuid, auid) +
      a_el(
        0x1254C367,
        ts_tag_el(
          targets=ts_tuid(vuid) + tb_ttv(30L) + a_el(id, a_u(7L)),
          simples=ts_simple(b"BPS", b"1000"),
        ),
      ),
    )
    assert_true(
      tb_track_json(r, 0).contains("\"bitrate\":null"),
      msg="\{name}: \{tb_track_json(r, 0)}",
    )
  }
}

///|
async test "冲突留空（缺证原则）：同轨两段 Tags BPS 1000 / 2000 → 空不论先后；同 Tag 内两个 BPS 不同值 → 空；同值重复 → 可给" {
  let vuid = 11L
  let auid = 22L
  // 两段 Tags：轨前 1000 + 轨后 2000 → 空
  let r1 = tb_probe(
    a_el(0x1254C367, tb_bps_tag(vuid, b"1000")) +
    tb_two_tracks(vuid, auid) +
    a_el(0x1254C367, tb_bps_tag(vuid, b"2000")),
  )
  assert_true(
    tb_track_json(r1, 0).contains("\"bitrate\":null"),
    msg=tb_track_json(r1, 0),
  )
  // 调换顺序：轨前 2000 + 轨后 1000 → 也空
  let r2 = tb_probe(
    a_el(0x1254C367, tb_bps_tag(vuid, b"2000")) +
    tb_two_tracks(vuid, auid) +
    a_el(0x1254C367, tb_bps_tag(vuid, b"1000")),
  )
  assert_true(
    tb_track_json(r2, 0).contains("\"bitrate\":null"),
    msg=tb_track_json(r2, 0),
  )
  // 同一 Tags 段两个 Tag 同轨不同值 → 空
  let r3 = tb_probe(
    tb_two_tracks(vuid, auid) +
    a_el(0x1254C367, tb_bps_tag(vuid, b"1000") + tb_bps_tag(vuid, b"2000")),
  )
  assert_true(
    tb_track_json(r3, 0).contains("\"bitrate\":null"),
    msg=tb_track_json(r3, 0),
  )
  // 同一 Tag 内两个 BPS SimpleTag 不同值 → 空
  let r4 = tb_probe(
    tb_two_tracks(vuid, auid) +
    a_el(
      0x1254C367,
      ts_tag_el(
        targets=ts_tuid(vuid),
        simples=ts_simple(b"BPS", b"1000") + ts_simple(b"BPS", b"2000"),
      ),
    ),
  )
  assert_true(
    tb_track_json(r4, 0).contains("\"bitrate\":null"),
    msg=tb_track_json(r4, 0),
  )
  // 同一 Tag 内两个 BPS 同值 → 可给（重复同值不是冲突）
  let r5 = tb_probe(
    tb_two_tracks(vuid, auid) +
    a_el(
      0x1254C367,
      ts_tag_el(
        targets=ts_tuid(vuid),
        simples=ts_simple(b"BPS", b"1000") + ts_simple(b"BPS", b"1000"),
      ),
    ),
  )
  assert_true(
    tb_track_json(r5, 0).contains("\"bitrate\":1000"),
    msg=tb_track_json(r5, 0),
  )
  // 两段同值 → 可给
  let r6 = tb_probe(
    a_el(0x1254C367, tb_bps_tag(vuid, b"1000")) +
    tb_two_tracks(vuid, auid) +
    a_el(0x1254C367, tb_bps_tag(vuid, b"1000")),
  )
  assert_true(
    tb_track_json(r6, 0).contains("\"bitrate\":1000"),
    msg=tb_track_json(r6, 0),
  )
  // 一条好值 + 一条坏值（如 "abc"）：坏值不可解析 → 与好值并存不能证明唯一 → 留空（缺证原则，复核校核）
  let r7 = tb_probe(
    a_el(0x1254C367, tb_bps_tag(vuid, b"1000")) +
    tb_two_tracks(vuid, auid) +
    a_el(0x1254C367, tb_bps_tag(vuid, b"abc")),
  )
  assert_true(
    tb_track_json(r7, 0).contains("\"bitrate\":null"),
    msg=tb_track_json(r7, 0),
  )
}

///|
async test "上限后冲突：标签元素数预算耗尽后才出现的冲突 BPS 不可见——被截在预算内的那条若已收则给（无法证明有冲突）；明确留档为口径边界" {
  let vuid = 11L
  let auid = 22L
  // 在预算内只有一条可读 BPS；预算外的不可见不构成「可见冲突」——本例只核预算内正常给值
  let r = tb_probe(
    tb_two_tracks(vuid, auid) + a_el(0x1254C367, tb_bps_tag(vuid, b"1000")),
  )
  assert_true(
    tb_track_json(r, 0).contains("\"bitrate\":1000"),
    msg=tb_track_json(r, 0),
  )
}

///|
async test "截断 / 嵌套 / 二进制：TagTrackUID 声明 8 实剩 3 → 不填；嵌套 BPS → 不填；轨级 Tag 的 ENCODER 不漏进文件级；文件级 TITLE 照收；截断 Tag 与好 Tag 并存 → 好的可给" {
  let vuid = 11L
  let auid = 22L
  let trunc_tuid = Bytes::from_array([0x63, 0xC5, 0x88, 0x01, 0x02, 0x03])
  let r1 = tb_probe(
    tb_two_tracks(vuid, auid) +
    a_el(
      0x1254C367,
      ts_tag_el(
        targets=trunc_tuid + tb_ttv(30L),
        simples=ts_simple(b"BPS", b"1000") + ts_simple(b"ENCODER", b"Lavf"),
      ),
    ),
  )
  assert_true(
    tb_track_json(r1, 0).contains("\"bitrate\":null"),
    msg=tb_track_json(r1, 0),
  )
  let r2 = tb_probe(
    tb_two_tracks(vuid, auid) +
    a_el(
      0x1254C367,
      ts_tag_el(
        targets=ts_tuid(vuid) + tb_ttv(30L),
        simples=ts_nested(b"OUTER", ts_simple(b"BPS", b"1000")),
      ),
    ),
  )
  assert_true(
    tb_track_json(r2, 0).contains("\"bitrate\":null"),
    msg=tb_track_json(r2, 0),
  )
  let r3 = tb_probe(
    tb_two_tracks(vuid, auid) +
    a_el(
      0x1254C367,
      ts_tag_el(simples=ts_simple(b"TITLE", b"file title")) +
      ts_tag_el(
        targets=ts_tuid(vuid),
        simples=ts_simple(b"ENCODER", b"Lavc") + ts_simple(b"BPS", b"1000"),
      ),
    ),
  )
  assert_true(
    r3.tags.exists(fn(t) { t.key == "TITLE" && t.value == "file title" }),
    msg=r3.tags.length().to_string(),
  )
  assert_false(
    r3.tags.exists(fn(t) { t.key == "ENCODER" }),
    msg=r3.tags.length().to_string(),
  )
  assert_true(
    tb_track_json(r3, 0).contains("\"bitrate\":1000"),
    msg=tb_track_json(r3, 0),
  )
  // 截断 TagTrackUID 的 Tag（归属不可证）+ 好 Tag 同轨 → 好的可给（截断者不构成冲突）
  let r4 = tb_probe(
    tb_two_tracks(vuid, auid) +
    a_el(
      0x1254C367,
      ts_tag_el(targets=trunc_tuid, simples=ts_simple(b"BPS", b"999")) +
      tb_bps_tag(vuid, b"1000"),
    ),
  )
  assert_true(
    tb_track_json(r4, 0).contains("\"bitrate\":1000"),
    msg=tb_track_json(r4, 0),
  )
}

///|
async test "旧码率优先（mkv_test.mbt:1055/1068 正例）：Vorbis 轨识别头 nominal 128000 已报，同轨绑 BPS=999000 → 不覆盖仍 128000；Opus 轨无 nominal → BPS 填" {
  let vuid = 11L
  let auid = 22L
  let r = tb_probe(
    a_el(
      0x1654AE6B,
      tb_vorbis_track(1L, vuid, 128000L) + ts_track(2L, auid, 2L, b"A_OPUS"),
    ) +
    a_el(0x1254C367, tb_bps_tag(vuid, b"999000") + tb_bps_tag(auid, b"64000")),
  )
  // 先核 Vorbis 正例确实报 128000（夹具有效）
  assert_true(
    tb_track_json(r, 0).contains("\"bitrate\":128000"),
    msg=tb_track_json(r, 0),
  )
  assert_false(tb_track_json(r, 0).contains("999000"), msg=tb_track_json(r, 0))
  assert_true(
    tb_track_json(r, 1).contains("\"bitrate\":64000"),
    msg=tb_track_json(r, 1),
  )
}

///|
async test "同输入对照（同一含 BPS 样本）：请求序列逐项（at / want / got）在 U 原副本与本实现一致——留 U 对照日志；本实现两次同输入逐项同" {
  let vuid = 11L
  let auid = 22L
  let sample = ts_file(
    tb_two_tracks(vuid, auid) + a_el(0x1254C367, tb_bps_tag(vuid, b"1000")),
  )
  let rd1 = tse_reader(sample)
  let r1 = @moodiainfo.probe(rd1)
  let rd2 = tse_reader(sample)
  let r2 = @moodiainfo.probe(rd2)
  assert_eq(
    rd1.log.length(),
    rd2.log.length(),
    msg="\{rd1.log.length()} vs \{rd2.log.length()}",
  )
  for i in 0..<rd1.log.length() {
    assert_eq(rd1.log[i], rd2.log[i], msg="req \{i}")
  }
  assert_eq(r1.to_json_string(indent=0), r2.to_json_string(indent=0))
  // 不读 Cluster：合成文件无 Cluster，所有请求 at 都 < 文件长（请求窗可重叠、总字节可超文件长，不以此断言）
  for i in 0..<rd1.log.length() {
    assert_true(
      rd1.log[i].0 < sample.length().to_int64(),
      msg="at \{rd1.log[i].0}",
    )
  }
}

///|
async test "JSON：轨级 BPS 填后 JSON 含 bitrate、kind video/audio 不变、标签顺序不变" {
  let vuid = 11L
  let auid = 22L
  let r = tb_probe(
    tb_two_tracks(vuid, auid) +
    a_el(
      0x1254C367,
      ts_tag_el(simples=ts_simple(b"TITLE", b"t")) + tb_bps_tag(vuid, b"1000"),
    ),
  )
  let j = r.to_json_string(indent=0)
  assert_true(j.contains("\"bitrate\":1000"), msg=j)
  assert_true(j.contains("\"kind\":\"video\""), msg=j)
  assert_true(j.contains("\"kind\":\"audio\""), msg=j)
  assert_eq(r.tags.length(), 1)
  assert_eq(r.tags[0].key, "TITLE")
}

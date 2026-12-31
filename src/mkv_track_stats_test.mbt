///|
// 轨级统计标签现状核查（mkv_track_stats1）：黑盒，只用公开 probe + JSON + 公开字段；编码器复用 a_*（a_el / a_u / a_file）。
// 依据 RFC 9559（只读，mkv_trunc1/验证记录/spec）：§5.1.8.1.1.3 TagTrackUID「If the value is 0 at this level, the tags apply to
// all tracks in the Segment. If set to any other value, it MUST match the TrackUID value of a track」；§5.1.8.1.2.1 TagName 的
// 预定义名字（DURATION / BITRATE 等）RFC 只引外部 [MatroskaTags]（draft-ietf-cellar-tags-13），本地无副本——标签名 / 单位 /
// 值格式（Lavf 写成 HH:MM:SS.fffffffff\0）缺规范；实样对账（验证记录/tagdump2.md）显示 DURATION = 末块结束时刻（视频末块 +
// 默认时长、音频末块 + BlockDuration，已扣 DiscardPadding、不扣 CodecDelay），不是源时长。
// 库现状（本单不改产品）：轨级 Tag 不填轨 duration / playback_duration / bitrate，也不得漏进文件级标签；
// 全 0 Targets（含 TagTrackUID = 0，规范 = 全轨）仍按文件级口径收——这些用例既作修前证据也作现状护栏。

///|
let ts_tag : Int32 = 0x7373

///|
let ts_targets : Int32 = 0x63C0

///|
let ts_track_uid : Int32 = 0x63C5

///|
let ts_chapter_uid : Int32 = 0x63C4

///|
/// TrackEntry：号、UID、类型（1 视频 2 音频）、CodecID + 追加子元素。
fn ts_track(
  num : Int64,
  uid : Int64,
  typ : Int64,
  codec : Bytes,
  extra~ : Bytes = b"",
) -> Bytes {
  a_el(
    0xAE,
    a_el(0xD7, a_u(num)) +
    a_el(0x73C5, a_u(uid)) +
    a_el(0x83, a_u(typ)) +
    a_el(0x86, codec) +
    extra,
  )
}

///|
/// Tag：Targets 体 + 若干 SimpleTag。
fn ts_tag_el(targets~ : Bytes = b"", simples~ : Bytes) -> Bytes {
  a_el(ts_tag, a_el(ts_targets, targets) + simples)
}

///|
fn ts_tuid(uid : Int64) -> Bytes {
  a_el(ts_track_uid, a_u(uid))
}

///|
fn ts_simple(name : Bytes, value : Bytes) -> Bytes {
  a_el(0x67C8, a_el(0x45A3, name) + a_el(0x4487, value))
}

///|
fn ts_nested(name : Bytes, inner : Bytes) -> Bytes {
  a_el(0x67C8, a_el(0x45A3, name) + inner)
}

///|
fn ts_file(children : Bytes) -> Bytes {
  a_file(a_info(a_el(0x2AD7B1, a_u(1000000L))) + children)
}

///|
async fn ts_probe(children : Bytes) -> @moodiainfo.Report {
  @moodiainfo.probe(@moodiainfo.memory_reader(ts_file(children)))
}

///|
/// 文件级标签键。
fn ts_keys(r : @moodiainfo.Report) -> Array[String] {
  let out : Array[String] = []
  for t in r.tags {
    out.push(t.key)
  }
  out
}

///|
/// 第 i 条轨的 duration / playback_duration / bitrate 是否全空（JSON 原样 null）。
fn ts_track_json(r : @moodiainfo.Report, i : Int32) -> String {
  r.tracks[i].to_json().stringify()
}

///|
fn ts_null3(j : String) -> Bool {
  j.contains("\"duration\":null") &&
  j.contains("\"playback_duration\":null") &&
  j.contains("\"bitrate\":null")
}

///|
/// Lavf 写法的 DURATION：HH:MM:SS.fffffffff + NUL。
let ts_dur_video : Bytes = b"00:00:01.000000000\x00"

///|
let ts_dur_audio : Bytes = b"00:00:01.008000000\x00"

///|
async test "轨级 DURATION / BITRATE 标签（TagTrackUID 精确匹配视频 / 音频轨 UID，含 ≥ 2^63 的无符号 UID）→ 现状：轨 duration / playback_duration / bitrate 都为 null，标签名与值不进任何输出；文件级 ENCODER 照收" {
  let video_uid = -1671184679041055998L // UInt64 16775559394668495618（vp9_opus.webm 实样）
  let audio_uid = 3222835948792663507L
  let tracks = a_el(
    0x1654AE6B,
    ts_track(1L, video_uid, 1L, b"V_VP9", extra=a_el(0x23E383, a_u(100000000L))) +
    ts_track(
      2L,
      audio_uid,
      2L,
      b"A_OPUS",
      extra=a_el(0x23E383, a_u(20000000L)) + a_el(0x56AA, a_u(6500000L)),
    ),
  )
  let tags = a_el(
    0x1254C367,
    ts_tag_el(simples=ts_simple(b"ENCODER", b"Lavf63.1.102")) +
    ts_tag_el(
      targets=ts_tuid(video_uid),
      simples=ts_simple(b"ENCODER", b"Lavc63.1.102 libvpx-vp9") +
        ts_simple(b"DURATION", ts_dur_video) +
        ts_simple(b"BITRATE", b"24000000"),
    ) +
    ts_tag_el(
      targets=ts_tuid(audio_uid),
      simples=ts_simple(b"ENCODER", b"Lavc63.1.102 libopus") +
        ts_simple(b"DURATION", ts_dur_audio),
    ),
  )
  let r = ts_probe(tracks + tags)
  assert_eq(r.tracks.length(), 2)
  assert_eq(ts_keys(r), ["ENCODER"])
  assert_eq(r.tags[0].value, "Lavf63.1.102")
  let jv = ts_track_json(r, 0)
  let ja = ts_track_json(r, 1)
  assert_true(ts_null3(jv), msg="视频轨三项应为 null：" + jv)
  assert_true(ts_null3(ja), msg="音频轨三项应为 null：" + ja)
  let all = r.to_json().stringify()
  assert_false(all.contains("00:00:01"), msg="标签值不得进输出")
  assert_false(all.contains("24000000"), msg="BITRATE 值不得进输出")
  assert_false(all.contains("libvpx"), msg="轨级 ENCODER 不得进文件级")
}

///|
async test "TagTrackUID 为 0 / 全 0 Targets 按规范是「全轨」，现行口径仍当文件级收（DURATION 作文件级键）；重复同 UID、不匹配的 UID、同时写了 TagChapterUID 的 Tag → 不填轨、不漏文件级" {
  let tracks = a_el(0x1654AE6B, ts_track(1L, 628840836509063116L, 1L, b"V_AV1"))
  let tags = a_el(
    0x1254C367,
    // 全轨 = 文件级口径：收
    ts_tag_el(simples=ts_simple(b"DURATION", ts_dur_video)) +
    // TagTrackUID = 0 显式写：同样全轨 → 收（与没写同义）
    ts_tag_el(targets=ts_tuid(0L), simples=ts_simple(b"BITRATE", b"1")) +
    // 重复同一 UID 两次（冲突值）：不填、不漏
    ts_tag_el(
      targets=ts_tuid(628840836509063116L),
      simples=ts_simple(b"DURATION", ts_dur_video),
    ) +
    ts_tag_el(
      targets=ts_tuid(628840836509063116L),
      simples=ts_simple(b"DURATION", ts_dur_audio),
    ) +
    // 不匹配任何轨：不漏
    ts_tag_el(targets=ts_tuid(7L), simples=ts_simple(b"DURATION", ts_dur_video)) +
    // 同时写了非零 TagChapterUID：目标不是轨级也不是文件级：不漏
    ts_tag_el(
      targets=ts_tuid(628840836509063116L) + a_el(ts_chapter_uid, a_u(3L)),
      simples=ts_simple(b"DURATION", ts_dur_video),
    ),
  )
  let r = ts_probe(tracks + tags)
  assert_eq(
    ts_keys(r),
    ["DURATION", "BITRATE"],
    msg="两条全轨 Tag 收、四条轨级 / 章节级不漏",
  )
  assert_true(ts_null3(ts_track_json(r, 0)))
}

///|
async test "Tags 在 Tracks 之前（两个 Tags 段）：轨级 Tag 即便先于 Tracks 出现也不填、不漏；其中的文件级 TITLE 照收；TrackUID / TagTrackUID 超过 2^53 的两端都按完整 8 字节比" {
  let uid = -1598617257379318483L // UInt64 16848126816330233133（h264_ac3_chapters.mkv 音频实样）
  let early = a_el(
    0x1254C367,
    ts_tag_el(simples=ts_simple(b"TITLE", b"t")) +
    ts_tag_el(
      targets=ts_tuid(uid),
      simples=ts_simple(b"DURATION", ts_dur_audio),
    ),
  )
  let tracks = a_el(
    0x1654AE6B,
    ts_track(2L, uid, 2L, b"A_AC3", extra=a_el(0x56AA, a_u(5333333L))),
  )
  let late = a_el(
    0x1254C367,
    ts_tag_el(
      targets=ts_tuid(uid),
      simples=ts_simple(b"DURATION", ts_dur_audio),
    ),
  )
  let r = ts_probe(early + tracks + late)
  assert_eq(r.tracks.length(), 1)
  assert_eq(ts_keys(r), ["TITLE"])
  assert_true(ts_null3(ts_track_json(r, 0)))
  assert_false(r.to_json().stringify().contains("00:00:01"))
}

///|
async test "TagTrackUID 被截断（声明 8 实剩 3）、嵌套同名 SimpleTag（轨级下再套 DURATION）、UInt64 上界 UID → 归属不可证或轨级：不填轨、不漏文件级" {
  let max_uid = -1L // UInt64 18446744073709551615
  let tracks = a_el(0x1654AE6B, ts_track(1L, max_uid, 1L, b"V_MPEG4/ISO/AVC"))
  // 截断的 TagTrackUID：ID + 声明 8 字节 + 实体 3 字节，Tag 体到此为止
  let cut = a_el(
    ts_tag,
    a_el(ts_targets, a_id(ts_track_uid) + a_size(8L) + b"\x01\x02\x03") +
    ts_simple(b"DURATION", ts_dur_video),
  )
  let nested = ts_tag_el(
    targets=ts_tuid(max_uid),
    simples=ts_nested(b"PARENT", ts_simple(b"DURATION", ts_dur_video)),
  )
  let r = ts_probe(tracks + a_el(0x1254C367, cut + nested))
  assert_eq(
    ts_keys(r),
    [],
    msg="截断 UID 与嵌套轨级都不得进文件级",
  )
  assert_true(ts_null3(ts_track_json(r, 0)))
  assert_false(r.to_json().stringify().contains("00:00:01"))
}

///|
async test "同号不同 UID：两条 TrackNumber 相同（不合规）但 TrackUID 不同的轨，TagTrackUID 只按 UID 归属——不按轨号串；两轨三项仍 null" {
  let tracks = a_el(
    0x1654AE6B,
    ts_track(1L, 11L, 1L, b"V_VP9") + ts_track(1L, 22L, 2L, b"A_OPUS"),
  )
  let tags = a_el(
    0x1254C367,
    ts_tag_el(
      targets=ts_tuid(22L),
      simples=ts_simple(b"DURATION", ts_dur_audio),
    ),
  )
  let r = ts_probe(tracks + tags)
  assert_eq(r.tracks.length(), 2)
  assert_eq(ts_keys(r), [])
  assert_true(ts_null3(ts_track_json(r, 0)))
  assert_true(ts_null3(ts_track_json(r, 1)))
}

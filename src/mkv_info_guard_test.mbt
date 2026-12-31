///|
// Segment Info 时长完整性 + Title 文本预算（mkv_info_guard1）：黑盒，只用公开 probe + JSON + 公开字段；编码器复用
// mkv_apps_test.mbt 的 a_* 与 mkv_audio_trunc_test.mbt 的 at_track。依据 RFC 9559（只读）：TimestampScale 0x2AD7B1
// uinteger 默认 1000000、range not 0、minOccurs 1/1（行 996）；Duration 0x4489 float、range > 0（行 1007）；Title 0x7BA9
// utf-8（行 1024）；§4.4 非零缺省的元素禁写空体＝写入端约束，读取端空体取缺省（RFC 8794 §6.1）。
// 口径：截断 = 写了但坏——TimestampScale 截断不偷补缺省 1_000_000、Duration 截断不当 tick；无可靠时长不派生总码率；
// Title 走 mkv_utf8_capped（与软件标签 / SimpleTag / 章节共享 4 MiB，单串 64 KiB 上限）：超长整条不报、不扣预算、不出半截值。

///|
let gi_scale : Int32 = 0x2AD7B1

///|
let gi_dur : Int32 = 0x4489

///|
let gi_title : Int32 = 0x7BA9

///|
/// f32 1000.0 / f64 1000.0。
let gi_f32_1000 : Bytes = b"\x44\x7A\x00\x00"

///|
let gi_f64_1000 : Bytes = b"\x40\x8F\x40\x00\x00\x00\x00\x00"

///|
/// 截断子元素：ID + 声明尺寸 = 体长 + 1 + 现有体（放在父体末）。
fn gi_cut(id : Int32, declared~ : Int64, body : Bytes) -> Bytes {
  a_id(id) + a_size(declared) + body
}

///|
async fn gi_probe(info_body : Bytes) -> @moodiainfo.Report {
  // 带一条音频轨，好核「无可靠时长不派生总码率」
  let tracks = at_track(1L, b"A_AC3", b"")
  @moodiainfo.probe(
    @moodiainfo.memory_reader(
      a_file(a_info(info_body) + a_el(0x1654AE6B, tracks)),
    ),
  )
}

///|
/// 时长文本 "units/ttimescale" 或 "none"。
fn gi_dur_text(r : @moodiainfo.Report) -> String {
  match r.duration {
    None => "none"
    Some(d) => d.units.to_string() + "/" + d.timescale.to_string()
  }
}

///|
async test "info TimestampScale：声明 2 只剩 0F（Info 末、Duration 完整在前）→ 不偷补缺省：时长 null、码率 null；声明 2 剩 0 → null；完整 1 字节 0F → 15 ns/tick；完整 2 字节 → 照算" {
  let cut = gi_probe(
    a_el(gi_dur, gi_f32_1000) + gi_cut(gi_scale, declared=2L, b"\x0F"),
  )
  assert_eq((gi_dur_text(cut), cut.bitrate), ("none", None))
  let cut0 = gi_probe(
    a_el(gi_dur, gi_f32_1000) + gi_cut(gi_scale, declared=2L, b""),
  )
  assert_eq((gi_dur_text(cut0), cut0.bitrate), ("none", None))
  let s1 = gi_probe(a_el(gi_dur, gi_f32_1000) + a_el(gi_scale, b"\x0F"))
  assert_eq(gi_dur_text(s1), "15000/1000000000")
  let s2 = gi_probe(a_el(gi_dur, gi_f32_1000) + a_el(gi_scale, b"\x0F\x00"))
  assert_eq(gi_dur_text(s2), "3840000/1000000000")
}

///|
async test "info TimestampScale 其它情形：没写 → 缺省 1_000_000（1 s）；完整空体 → 既有缺省 1 s；显式 0 → null；先完整 0F 后截断重复 → 保留 15000 ns" {
  let absent = gi_probe(a_el(gi_dur, gi_f32_1000))
  assert_eq(gi_dur_text(absent), "1000000000/1000000000")
  let empty = gi_probe(a_el(gi_dur, gi_f32_1000) + a_el(gi_scale, b""))
  assert_eq(gi_dur_text(empty), "1000000000/1000000000")
  let zero = gi_probe(a_el(gi_dur, gi_f32_1000) + a_el(gi_scale, b"\x00"))
  assert_eq(gi_dur_text(zero), "none")
  let kept = gi_probe(
    a_el(gi_scale, b"\x0F") +
    a_el(gi_dur, gi_f32_1000) +
    gi_cut(gi_scale, declared=2L, b"\x07"),
  )
  assert_eq(gi_dur_text(kept), "15000/1000000000")
}

///|
async test "info Duration：声明 8 只剩 f64 1000.0 的前 4 字节（40 8F 40 00，本身是合法正 f32≈2.12）→ 不当 tick：时长 null、码率 null；声明 8 剩 0 → null；完整 f32 / f64 → 1 s；空体 / 没写 → null" {
  let cut = gi_probe(
    a_el(gi_scale, a_u(1000000L)) +
    gi_cut(gi_dur, declared=8L, b"\x40\x8F\x40\x00"),
  )
  assert_eq((gi_dur_text(cut), cut.bitrate), ("none", None))
  let cut0 = gi_probe(
    a_el(gi_scale, a_u(1000000L)) + gi_cut(gi_dur, declared=8L, b""),
  )
  assert_eq(gi_dur_text(cut0), "none")
  let f32 = gi_probe(a_el(gi_scale, a_u(1000000L)) + a_el(gi_dur, gi_f32_1000))
  assert_eq(gi_dur_text(f32), "1000000000/1000000000")
  let f64 = gi_probe(a_el(gi_scale, a_u(1000000L)) + a_el(gi_dur, gi_f64_1000))
  assert_eq(gi_dur_text(f64), "1000000000/1000000000")
  let empty = gi_probe(a_el(gi_scale, a_u(1000000L)) + a_el(gi_dur, b""))
  assert_eq(gi_dur_text(empty), "none")
}

///|
/// 显式零值（单独用例，复核补充）：RFC 9559 §5.1.2.10 Duration range > 0——完整 f32 / f64 的 +0 与 −0 都不是合法时长。
/// 旧行为（10_red1 留证）：+0 与 −0 都被当成 0 tick 报成 "0/1000000000"；按规范应为无可靠时长、无派生总码率。
/// 正的小值（0.5 tick）舍入口径不动。
async test "info Duration 显式零：完整 f32 +0 / f64 +0 / f32 −0 / f64 −0 → 按规范 range > 0：时长 null、码率 null（旧行为是 0/1e9，留证 10_red1 / 12_zero_red）；公开结构与 JSON 都验；0.5 tick 照旧舍入" {
  let scale = a_el(gi_scale, a_u(1000000L))
  let z32 = gi_probe(scale + a_el(gi_dur, b"\x00\x00\x00\x00"))
  assert_eq((gi_dur_text(z32), z32.bitrate), ("none", None))
  let z64 = gi_probe(scale + a_el(gi_dur, b"\x00\x00\x00\x00\x00\x00\x00\x00"))
  assert_eq((gi_dur_text(z64), z64.bitrate), ("none", None))
  let nz32 = gi_probe(scale + a_el(gi_dur, b"\x80\x00\x00\x00"))
  assert_eq((gi_dur_text(nz32), nz32.bitrate), ("none", None))
  let nz64 = gi_probe(scale + a_el(gi_dur, b"\x80\x00\x00\x00\x00\x00\x00\x00"))
  assert_eq((gi_dur_text(nz64), nz64.bitrate), ("none", None))
  // JSON：duration 与 bitrate 都是 null
  let j = z32.to_json_string(indent=0)
  assert_eq(j.contains("\"duration\":null,\"bitrate\":null"), true, msg=j)
  // 0.5 tick × 1e6 = 500000 ns：正小值舍入口径不动
  let half = gi_probe(scale + a_el(gi_dur, b"\x3F\x00\x00\x00"))
  assert_eq(gi_dur_text(half), "500000/1000000000")
}

///|
async test "info Duration 其它情形：负数 / NaN / Inf / 超过 2^63 → null；先完整后截断重复 → 保留 1 s（显式零见单独用例）" {
  let neg = gi_probe(
    a_el(gi_scale, a_u(1000000L)) + a_el(gi_dur, b"\xC4\x7A\x00\x00"),
  )
  assert_eq(gi_dur_text(neg), "none")
  let nan = gi_probe(
    a_el(gi_scale, a_u(1000000L)) + a_el(gi_dur, b"\x7F\xC0\x00\x00"),
  )
  assert_eq(gi_dur_text(nan), "none")
  let inf = gi_probe(
    a_el(gi_scale, a_u(1000000L)) + a_el(gi_dur, b"\x7F\x80\x00\x00"),
  )
  assert_eq(gi_dur_text(inf), "none")
  let huge = gi_probe(
    a_el(gi_scale, a_u(1000000L)) +
    a_el(gi_dur, b"\x7E\x37\xE4\x3C\x88\x00\x75\x9C"),
  )
  assert_eq(gi_dur_text(huge), "none")
  let kept = gi_probe(
    a_el(gi_dur, gi_f32_1000) +
    a_el(gi_scale, a_u(1000000L)) +
    gi_cut(gi_dur, declared=8L, b"\x40\x8F\x40\x00"),
  )
  assert_eq(gi_dur_text(kept), "1000000000/1000000000")
}

///|
async test "info 其它完整字段不丢：TimestampScale 截断时，Duration 完整也不出时长，但 Title / 软件标签 / 轨照常" {
  let r = gi_probe(
    a_el(gi_title, b"T") +
    a_el(0x4D80, b"mux") +
    a_el(gi_dur, gi_f32_1000) +
    gi_cut(gi_scale, declared=2L, b"\x0F"),
  )
  assert_eq((gi_dur_text(r), r.tracks.length()), ("none", 1))
  let keys = r.tags
  assert_eq(
    (keys.length(), keys[0].key, keys[0].value, keys[1].key),
    (2, "Title", "T", "MuxingApp"),
  )
}

///|
async test "info Title 单串 64 KiB 边界（公开 probe）：65535 / 65536 字节照报（长度精确保留）；65537 字节整条不报、不留 65536 前缀；其它字段照常" {
  let under = gi_probe(
    a_el(gi_title, Bytes::make(65535, b'a')) + a_el(gi_dur, gi_f32_1000),
  )
  assert_eq((under.tags.length(), under.tags[0].value.length()), (1, 65535))
  let exact = gi_probe(a_el(gi_title, Bytes::make(65536, b'a')))
  assert_eq((exact.tags.length(), exact.tags[0].value.length()), (1, 65536))
  let over = gi_probe(
    a_el(gi_title, Bytes::make(65537, b'a')) + a_el(gi_dur, gi_f32_1000),
  )
  assert_eq(
    (over.tags.length(), gi_dur_text(over)),
    (0, "1000000000/1000000000"),
  )
}

///|
// TrackEntry 直属原子子元素截断不得误报（mkv_entry_trunc1）：黑盒，只用公开 probe + 逐轨公开字段 + 按轨 JSON；
// 编码器复用本包 mkv_apps_test.mbt 的 a_*。依据 RFC 9559（X/验证记录/spec，只读）：§5.1.4.1 TrackEntry 0xAE（行 1245）、
// §5.1.4.1.1 TrackNumber 0xD7 uint minOccurs 1/1（行 1252）、§5.1.4.1.3 TrackType 0x83 uint（行 1269）、
// Name 0x536E utf-8（行 1506）、Language 0x22B59C 默认 eng（行 1513）、LanguageIETF 0x22B59D（BCP 47，有效时优先）、
// CodecID 0x86（行 1534）、CodecPrivate 0x63A2 binary（行 1543）。
// 口径：子元素声明体没读全 = 写了但坏——不当值、不当缺省。轨号不可靠不造轨（既有：number ≤ 0 不收）；
// 类型不可靠不猜音视频，按既有未知类型语义走 Data 回退（与「没写类型」同一分支）；语言不拿截断前缀当语种、不强补 eng。

///|
let et_num : Int32 = 0xD7

///|
let et_type : Int32 = 0x83

///|
let et_codec : Int32 = 0x86

///|
let et_cp : Int32 = 0x63A2

///|
let et_name : Int32 = 0x536E

///|
let et_lang : Int32 = 0x22B59C

///|
let et_ietf : Int32 = 0x22B59D

///|
/// OpusHead：2 声道、48000 Hz（可被 Opus 回填识别）。
let et_opus_head : Bytes = b"OpusHead\x01\x02\x38\x01\x80\xBB\x00\x00\x00\x00\x00"

///|
/// 截断子元素：ID + 声明尺寸 = 体长 + 1 + 现有体（放在父体末，后面没有字节能补齐）。
fn et_cut(id : Int32, body : Bytes) -> Bytes {
  a_id(id) + a_size(body.length().to_int64() + 1L) + body
}

///|
fn et_file(tracks : Bytes) -> Bytes {
  a_file(a_info(a_el(0x2AD7B1, a_u(1000000L))) + a_el(0x1654AE6B, tracks))
}

///|
async fn et_probe(tracks : Bytes) -> @moodiainfo.Report {
  @moodiainfo.probe(@moodiainfo.memory_reader(et_file(tracks)))
}

///|
/// 第 n 条音频轨的 (id, codec_id, codec, title, language, channels)；不是音频轨就 fail。
fn et_audio(
  r : @moodiainfo.Report,
  n : Int32,
) -> (Int32, String?, String?, String?, String?, Int32?) raise {
  guard r.tracks[n] is @moodiainfo.Track::Audio(a) else { fail("not audio") }
  (a.id, a.codec_id, a.codec, a.title, a.language, a.channels)
}

///|
/// 第 n 条 Data 轨的 (id, handler, codec_id, language)；不是 Data 轨就 fail。
fn et_data(
  r : @moodiainfo.Report,
  n : Int32,
) -> (Int32, String?, String?, String?) raise {
  guard r.tracks[n] is @moodiainfo.Track::Data(d) else { fail("not data") }
  (d.id, d.handler, d.codec_id, d.language)
}

///|
/// JSON 里第 n 条音频轨对象（{\"kind\":\"audio\" … \"bit_depth\":…}）——按轨切，不吃下一条轨的值。
fn et_track_json(json : String, nth~ : Int32 = 0) -> String raise {
  let mut from = 0
  for k = 0; k <= nth; k = k + 1 {
    guard json[from:].find("{\"kind\":\"audio\"") is Some(off) else {
      fail("no audio track")
    }
    from = from + off
    if k < nth {
      from = from + 16
    }
  }
  let rest = json[from:].to_owned()
  guard rest.find("\"bit_depth\":") is Some(bd) else { fail("no bit_depth") }
  let tail = rest[bd:].to_owned()
  guard tail.find("}") is Some(close) else { fail("no close") }
  rest[:bd + close + 1].to_owned()
}

///|
async test "entry trunc TrackNumber：声明 2 只剩 01（轨末）→ 轨号不可靠、不造轨（tracks 空）；完整 01 → 轨 1；先完整 01 后截断重复 → 轨 1 保留" {
  let cut = et_probe(
    a_el(
      0xAE,
      a_el(et_type, a_u(2L)) +
      a_el(et_codec, b"A_AC3") +
      et_cut(et_num, b"\x01"),
    ),
  )
  assert_eq(cut.tracks.length(), 0)
  let ok = et_probe(
    a_el(
      0xAE,
      a_el(et_type, a_u(2L)) + a_el(et_codec, b"A_AC3") + a_el(et_num, a_u(1L)),
    ),
  )
  assert_eq((ok.tracks.length(), et_audio(ok, 0).0), (1, 1))
  let kept = et_probe(
    a_el(
      0xAE,
      a_el(et_num, a_u(1L)) +
      a_el(et_type, a_u(2L)) +
      a_el(et_codec, b"A_AC3") +
      et_cut(et_num, b"\x07"),
    ),
  )
  assert_eq((kept.tracks.length(), et_audio(kept, 0).0), (1, 1))
}

///|
async test "entry trunc TrackType：声明 2 只剩 02（轨末）→ 类型不可靠：残字节不当成音频，走既有未知类型语义 = Data 回退（与「没写类型」对照同）；完整 02 → 音频轨" {
  let cut = et_probe(
    a_el(
      0xAE,
      a_el(et_num, a_u(1L)) +
      a_el(et_codec, b"A_AC3") +
      et_cut(et_type, b"\x02"),
    ),
  )
  let absent = et_probe(
    a_el(0xAE, a_el(et_num, a_u(1L)) + a_el(et_codec, b"A_AC3")),
  )
  // 完整对照先证实：没写类型 → Data 轨（不是无轨）；截断的残 02 必须落到同一分支
  assert_eq(absent.tracks.length(), 1)
  assert_eq(cut.tracks.length(), 1)
  assert_eq(et_data(cut, 0).0, 1)
  assert_eq(et_data(cut, 0).1, et_data(absent, 0).1)
  assert_eq(et_data(cut, 0).2, Some("A_AC3"))
  let ok = et_probe(
    a_el(
      0xAE,
      a_el(et_num, a_u(1L)) + a_el(et_codec, b"A_AC3") + a_el(et_type, a_u(2L)),
    ),
  )
  assert_eq((ok.tracks.length(), et_audio(ok, 0).1), (1, Some("A_AC3")))
}

///|
async test "entry trunc CodecID：声明 6 只剩 A_AC3（正好拼成已知编码，轨末）→ 不采信：codec_id null、codec null，轨仍是音频；完整 A_AC3 → A_AC3 / ac3；先完整后截断重复 → 保留 A_AC3" {
  let cut_track = a_el(
    0xAE,
    a_el(et_num, a_u(1L)) + a_el(et_type, a_u(2L)) + et_cut(et_codec, b"A_AC3"),
  )
  let cut = et_probe(cut_track)
  assert_eq(
    (cut.tracks.length(), et_audio(cut, 0).1, et_audio(cut, 0).2),
    (1, None, None),
  )
  let jo = et_track_json(cut.to_json_string(indent=0))
  assert_eq(jo.contains("\"codec\":null,\"codec_id\":null,"), true, msg=jo)
  let ok = et_probe(
    a_el(
      0xAE,
      a_el(et_num, a_u(1L)) + a_el(et_type, a_u(2L)) + a_el(et_codec, b"A_AC3"),
    ),
  )
  assert_eq(
    (et_audio(ok, 0).1, et_audio(ok, 0).2),
    (Some("A_AC3"), Some("ac3")),
  )
  let kept = et_probe(
    a_el(
      0xAE,
      a_el(et_num, a_u(1L)) +
      a_el(et_type, a_u(2L)) +
      a_el(et_codec, b"A_AC3") +
      et_cut(et_codec, b"A_OPUS"),
    ),
  )
  assert_eq(et_audio(kept, 0).2, Some("ac3"))
}

///|
async test "entry trunc CodecPrivate：A_OPUS 三组对照——没写 CodecPrivate → Channels 缺省 1；完整 OpusHead → 回填 2；声明比体多 1 字节、残体恰是可解析的 OpusHead → 不存、不推导 2，按既有口径回落缺省 1；明确写了 Channels 6 时破损私有头不影响 6" {
  // 既有口径（A/final mkv_test.mbt:1239）：Channels 本身缺失且 OpusHead 不可信 → 规范缺省 1；
  // 初版期望 None 是错的——独立的「未写 Channels」不能因私有头破损被改成坏 Channels。
  let head = a_el(et_num, a_u(1L)) +
    a_el(et_type, a_u(2L)) +
    a_el(et_codec, b"A_OPUS")
  let none_cp = et_probe(a_el(0xAE, head))
  assert_eq((none_cp.tracks.length(), et_audio(none_cp, 0).5), (1, Some(1)))
  let full = et_probe(a_el(0xAE, head + a_el(et_cp, et_opus_head)))
  assert_eq(et_audio(full, 0).5, Some(2))
  let cut = et_probe(a_el(0xAE, head + et_cut(et_cp, et_opus_head)))
  assert_eq((cut.tracks.length(), et_audio(cut, 0).5), (1, Some(1)))
  // 明确 Channels 6（Audio > Channels 完整）+ 破损 CodecPrivate → 6 照旧
  let explicit = et_probe(
    a_el(
      0xAE,
      head + a_el(0xE1, a_el(0x9F, a_u(6L))) + et_cut(et_cp, et_opus_head),
    ),
  )
  assert_eq(et_audio(explicit, 0).5, Some(6))
}

///|
async test "entry trunc Name：声明 6 只剩 abcde（轨末）→ title null（不拿前缀）；完整 abcde → abcde；完整空体 → 既有语义 null" {
  let base = a_el(et_num, a_u(1L)) +
    a_el(et_type, a_u(2L)) +
    a_el(et_codec, b"A_AC3")
  let cut = et_probe(a_el(0xAE, base + et_cut(et_name, b"abcde")))
  assert_eq(et_audio(cut, 0).3, None)
  let ok = et_probe(a_el(0xAE, base + a_el(et_name, b"abcde")))
  assert_eq(et_audio(ok, 0).3, Some("abcde"))
  let empty = et_probe(a_el(0xAE, base + a_el(et_name, b"")))
  assert_eq(et_audio(empty, 0).3, None)
}

///|
async test "entry trunc Language：声明 4 只剩 zho（轨末）→ language null（不把截断前缀当语种、不强补 eng）；没写 → 缺省 eng；完整 zho → zho；完整空体 → 既有语义 eng（与 mkv_wbtest 语言旧测的空体 / 无效 BCP47 用例不同源）" {
  let base = a_el(et_num, a_u(1L)) +
    a_el(et_type, a_u(2L)) +
    a_el(et_codec, b"A_AC3")
  let cut = et_probe(a_el(0xAE, base + et_cut(et_lang, b"zho")))
  assert_eq(et_audio(cut, 0).4, None)
  let absent = et_probe(a_el(0xAE, base))
  assert_eq(et_audio(absent, 0).4, Some("eng"))
  let ok = et_probe(a_el(0xAE, base + a_el(et_lang, b"zho")))
  assert_eq(et_audio(ok, 0).4, Some("zho"))
  let empty = et_probe(a_el(0xAE, base + a_el(et_lang, b"")))
  assert_eq(et_audio(empty, 0).4, Some("eng"))
}

///|
async test "entry trunc LanguageIETF 优先关系：IETF 截断（声明 3 只剩 ja）+ Language zho → 落回 zho；IETF 完整 ja + Language zho → ja（优先）；IETF 完整 ja + Language 截断 → ja；IETF 截断 + Language 没写 → Language 缺省 eng" {
  let base = a_el(et_num, a_u(1L)) +
    a_el(et_type, a_u(2L)) +
    a_el(et_codec, b"A_AC3")
  let ietf_cut = et_probe(
    a_el(0xAE, base + a_el(et_lang, b"zho") + et_cut(et_ietf, b"ja")),
  )
  assert_eq(et_audio(ietf_cut, 0).4, Some("zho"))
  let ietf_ok = et_probe(
    a_el(0xAE, base + a_el(et_lang, b"zho") + a_el(et_ietf, b"ja")),
  )
  assert_eq(et_audio(ietf_ok, 0).4, Some("ja"))
  // 截断项必须放在轨末：放在中间时声明的 4 字节体会被下一个元素的 ID 字节补齐成 "zho\""（合法串），那不是截断场景
  //（初版放在中间，读出 zho"，是夹具错）
  let ietf_ok_lang_cut = et_probe(
    a_el(0xAE, base + a_el(et_ietf, b"ja") + et_cut(et_lang, b"zho")),
  )
  assert_eq(et_audio(ietf_ok_lang_cut, 0).4, Some("ja"))
  let ietf_cut_absent = et_probe(a_el(0xAE, base + et_cut(et_ietf, b"ja")))
  assert_eq(et_audio(ietf_cut_absent, 0).4, Some("eng"))
}

///|
async test "entry trunc 相邻轨不串：轨 1 CodecID 截断、轨 2 完整 → 轨 1 codec null、轨 2 ac3，两轨都是音频、按轨 JSON 各是各的" {
  let two = a_el(
      0xAE,
      a_el(et_num, a_u(1L)) +
      a_el(et_type, a_u(2L)) +
      et_cut(et_codec, b"A_AC3"),
    ) +
    a_el(
      0xAE,
      a_el(et_num, a_u(2L)) + a_el(et_type, a_u(2L)) + a_el(et_codec, b"A_AC3"),
    )
  let r = et_probe(two)
  assert_eq(
    (r.tracks.length(), et_audio(r, 0).2, et_audio(r, 1).2),
    (2, None, Some("ac3")),
  )
  let j = r.to_json_string(indent=0)
  let j1 = et_track_json(j)
  let j2 = et_track_json(j, nth=1)
  assert_eq(
    j1.contains("\"id\":1,\"codec\":null,\"codec_id\":null,"),
    true,
    msg=j1,
  )
  assert_eq(
    j2.contains("\"id\":2,\"codec\":\"ac3\",\"codec_id\":\"A_AC3\","),
    true,
    msg=j2,
  )
}

///|
async test "entry trunc 整轨越界对照：TrackEntry 声明比父体剩余多 1 → 不收（既有）；完整对照 → 收" {
  let good = a_el(
    0xAE,
    a_el(et_num, a_u(1L)) + a_el(et_type, a_u(2L)) + a_el(et_codec, b"A_AC3"),
  )
  let ok = et_probe(good)
  assert_eq(ok.tracks.length(), 1)
  // Bytes 没有下标赋值，用 makei 把 TrackEntry 尺寸字节 +1
  let over = Bytes::makei(good.length(), fn(i) {
    if i == 1 {
      (good[1].to_int() + 1).to_byte()
    } else {
      good[i]
    }
  })
  let bad = et_probe(over)
  assert_eq(bad.tracks.length(), 0)
}

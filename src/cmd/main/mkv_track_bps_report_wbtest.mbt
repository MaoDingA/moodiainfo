///|
// mkv_track_bps1 · cmd/main 文本白盒：轨级 BPS 标签 → 真实 CLI 文本渲染「码率：N bit/s」+ JSON（校核 :443「允许新增 cmd/main 专用白盒实测文本」）。
// 编码器复用 mkv_hdr_report_wbtest 的 mhc_*（size 带 marker、uint 最短）；TrackEntry 加 TrackUID 0x73C5。
// 层级口径同黑盒：UID 唯一绑定 + 省略 / 50 / 30 → 填；冲突留空；已有 Vorbis nominal 不覆盖。

///|
/// TrackEntry：number / TrackUID / TrackType / CodecID
fn mbc_track(num : Int64, uid : Int64, typ : Int64, codec : Bytes) -> Bytes {
  mhc_el(
    b"\xAE",
    mhc_el(b"\xD7", mhc_uint(num)) +
    mhc_el(b"\x73\xC5", mhc_uint(uid)) +
    mhc_el(b"\x83", mhc_uint(typ)) +
    mhc_el(b"\x86", codec),
  )
}

///|
/// SimpleTag：TagName + TagString
fn mbc_simple(name : Bytes, value : Bytes) -> Bytes {
  mhc_el(b"\x67\xC8", mhc_el(b"\x45\xA3", name) + mhc_el(b"\x44\x87", value))
}

///|
/// 轨级 Tag：Targets = TagTrackUID（+ 可选 TargetTypeValue）+ SimpleTag
fn mbc_bps_tag(uid : Int64, bps : Bytes, ttv~ : Bytes = b"") -> Bytes {
  mhc_el(
    b"\x73\x73",
    mhc_el(b"\x63\xC0", mhc_el(b"\x63\xC5", mhc_uint(uid)) + ttv) +
    mbc_simple(b"BPS", bps),
  )
}

///|
/// 整份 MKV：EBML + Segment(Info + Tracks(entries) + Tags(tags_body))
fn mbc_doc(track_entries : Bytes, tags_body : Bytes) -> Bytes {
  let info = mhc_el(
    b"\x15\x49\xA9\x66",
    mhc_el(b"\x2A\xD7\xB1", mhc_uint(1000000L)),
  )
  mhc_ebml() +
  mhc_el(
    b"\x18\x53\x80\x67",
    mhc_el(b"\x16\x54\xAE\x6B", track_entries) +
    info +
    mhc_el(b"\x12\x54\xC3\x67", tags_body),
  )
}

///|
async fn mbc_json(data : Bytes) -> String {
  probe_report(@moodiainfo.memory_reader(data), json=true).to_json_string(
    indent=0,
  )
}

///|
async test "文本：轨级 BPS 填 → 视频轨区段含「码率：1000 bit/s」；音频轨无 BPS 无「码率」行；JSON 同值" {
  let vuid = 0x1122334455667788L
  let auid = 3222835948792663507L
  let data = mbc_doc(
    mbc_track(1L, vuid, 1L, b"V_VP9") + mbc_track(2L, auid, 2L, b"A_OPUS"),
    mbc_bps_tag(vuid, b"1000"),
  )
  let r = @moodiainfo.probe(@moodiainfo.memory_reader(data))
  let t = text_report("bps.mkv", r)
  // 视频轨区段：从「视频轨 #1」到下一个「音频轨」之间含码率
  let v_at = t.find("视频轨 #1")
  let a_at = t.find("音频轨 #2")
  assert_true(v_at is Some(_), msg=t)
  assert_true(a_at is Some(_), msg=t)
  guard v_at is Some(v) && a_at is Some(a) else { return }
  let vsec = t[v:a].to_owned()
  assert_true(vsec.contains("码率：1000 bit/s"), msg=vsec)
  // 音频轨区段不含码率
  let asec = t[a:].to_owned()
  assert_false(asec.contains("码率："), msg=asec)
  // 总码率行不受影响（无 Duration → 无总码率）
  assert_false(t.contains("总码率："), msg=t)
  let j = mbc_json(data)
  assert_true(j.contains("\"bitrate\":1000"), msg=j)
}

///|
async test "文本：冲突留空（两段 Tags 1000/2000）→ 视频轨区段无「码率」行；JSON bitrate null" {
  let vuid = 11L
  let auid = 22L
  let data = mbc_doc(
    mbc_track(1L, vuid, 1L, b"V_VP9") + mbc_track(2L, auid, 2L, b"A_OPUS"),
    mbc_bps_tag(vuid, b"1000") + mbc_bps_tag(vuid, b"2000"),
  )
  let r = @moodiainfo.probe(@moodiainfo.memory_reader(data))
  let t = text_report("conflict.mkv", r)
  guard t.find("视频轨 #1") is Some(v) && t.find("音频轨 #2") is Some(a) else {
    assert_true(false, msg=t)
    return
  }
  let vsec = t[v:a].to_owned()
  assert_false(vsec.contains("码率："), msg=vsec)
  let j = mbc_json(data)
  assert_true(j.contains("\"bitrate\":null"), msg=j)
}

///|
async test "文本：层级 60 保守留空 → 无「码率」行；显式 30 → 有" {
  let vuid = 11L
  let auid = 22L
  let mk : (Bytes) -> Bytes = fn(ttv) {
    mbc_doc(
      mbc_track(1L, vuid, 1L, b"V_VP9") + mbc_track(2L, auid, 2L, b"A_OPUS"),
      mbc_bps_tag(vuid, b"1000", ttv~),
    )
  }
  let d60 = mk(mhc_el(b"\x68\xCA", mhc_uint(60L)))
  let t60 = text_report(
    "l60.mkv",
    @moodiainfo.probe(@moodiainfo.memory_reader(d60)),
  )
  guard t60.find("视频轨 #1") is Some(v) &&
    t60.find("音频轨 #2") is Some(a) else {
    assert_true(false, msg=t60)
    return
  }
  assert_false(t60[v:a].to_owned().contains("码率："), msg=t60)
  let d30 = mk(mhc_el(b"\x68\xCA", mhc_uint(30L)))
  let t30 = text_report(
    "l30.mkv",
    @moodiainfo.probe(@moodiainfo.memory_reader(d30)),
  )
  guard t30.find("视频轨 #1") is Some(v) &&
    t30.find("音频轨 #2") is Some(a) else {
    assert_true(false, msg=t30)
    return
  }
  assert_true(t30[v:a].to_owned().contains("码率：1000 bit/s"), msg=t30)
}

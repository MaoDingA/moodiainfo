///|
// mp4_aac1 黑盒：MP4/M4A 音频轨（hdlr soun）stsd 首条目 mp4a 里的 esds → AAC-LC 采样率 / 声道数（只补条目固定头没写的；写了的不动）。
// 只走公开 probe。夹具复用 mp4_colr_test.mbt 的 c1_file（stsd 条目 + handler）与 trex_bitrate_test.mbt / mp4_stts_bounds_test.mbt 的盒助手；
// esds 用本文件的按位写器手排（mp4_aac_wbtest.mbt 同法但黑盒包拿不到白盒助手，这里自带一份）。
// mp4a 条目固定头 28 字节：保留 6 + data_reference_index 2 + 版本/修订/厂商 8（@8–15，版本 u16 在 @8）+ 声道数 2（@16）+ 采样大小 2（@18）
// + 预定义/保留 4 + 采样率 16.16 定点 4（@24）；子盒（esds）从 @28 起。

///|
struct AacBits {
  out : Array[Byte]
  mut acc : Int32
  mut n : Int32
}

///|
fn ab_new() -> AacBits {
  { out: [], acc: 0, n: 0, }
}

///|
fn ab_put(b : AacBits, v : Int32, width~ : Int32) -> Unit {
  let mut i = width - 1
  while i >= 0 {
    b.acc = (b.acc << 1) | ((v >> i) & 1)
    b.n = b.n + 1
    if b.n == 8 {
      b.out.push(b.acc.to_byte())
      b.acc = 0
      b.n = 0
    }
    i = i - 1
  }
}

///|
fn ab_bytes(b : AacBits) -> Bytes {
  if b.n > 0 {
    b.out.push((b.acc << (8 - b.n)).to_byte())
    b.acc = 0
    b.n = 0
  }
  Bytes::from_array(b.out)
}

///|
/// AAC-LC AudioSpecificConfig：aot 2 / sfi / cc / GASpecificConfig 三标志全 0
fn asc_lc(sfi : Int32, cc : Int32, ext~ : Int32 = 0) -> Bytes {
  let b = ab_new()
  ab_put(b, 2, width=5)
  ab_put(b, sfi, width=4)
  ab_put(b, cc, width=4)
  ab_put(b, 0, width=1)
  ab_put(b, 0, width=1)
  ab_put(b, ext, width=1)
  ab_bytes(b)
}

///|
fn desc(tag : Int32, body : Bytes) -> Bytes {
  let n = body.length()
  let len = if n < 128 {
    Bytes::from_array([n.to_byte()])
  } else {
    Bytes::from_array([(0x80 | (n >> 7)).to_byte(), (n & 0x7F).to_byte()])
  }
  Bytes::from_array([tag.to_byte()]) + len + body
}

///|
/// esds 盒（含盒头）：version 0 + ES(3)[ES_ID + flags 0] + DecoderConfig(4)[oti 0x40、streamType 0x15] + DecoderSpecificInfo(5)[ASC]
fn esds_box(dsi : Bytes, oti~ : Int32 = 0x40, stype~ : Int32 = 0x15) -> Bytes {
  let dc = desc(
    4,
    Bytes::from_array([oti.to_byte(), stype.to_byte()]) +
    b"\x00\x00\x00" +
    b"\x00\x01\x00\x00" +
    b"\x00\x00\x80\x00" +
    desc(5, dsi),
  )
  let es = desc(3, b"\x00\x01\x00" + dc)
  box("esds", b"\x00\x00\x00\x00" + es)
}

///|
/// mp4a 条目：固定头（声道 / 采样率 / 版本）+ 子盒
fn a4_entry(
  ch : Int32,
  rate : Int32,
  children : Bytes,
  ver~ : Int32 = 0,
) -> Bytes {
  let head = zeros(8) +
    be16(ver) +
    zeros(6) +
    be16(ch) +
    be16(16) +
    zeros(4) +
    be32(rate << 16)
  box("mp4a", head + children)
}

///|
/// soun 轨文件：stsd = 条目（entry_count 可改）、stsc 可换
fn a4_file(
  entries : Bytes,
  count~ : Int32 = 1,
  stsc~ : Bytes = b"",
  handler~ : String = "soun",
) -> Bytes {
  let stsd = box("stsd", zeros(4) + be32(count) + entries)
  let stbl = box(
    "stbl",
    stsd +
    (if stsc.length() > 0 { stsc } else { st2_stsc() }) +
    stts_box(0, 0, [(10, 100)]) +
    stsz_box(10) +
    st2_stco(),
  )
  ftyp() +
  box(
    "moov",
    mvhd(1000, 1000) + trak_stbl(1, handler, 1000, 1000, box("minf", stbl)),
  )
}

///|
/// 轨 0 的 (codec, codec_id, 采样率, 声道, 位深, 时长 units)
fn a4_facts(
  r : @moodiainfo.Report,
) -> (String, String, String, String, String, String) raise {
  let a = a4_audio(r)
  let c = match a.codec {
    Some(x) => x
    None => "none"
  }
  let sr = match a.sample_rate {
    Some(x) => x.to_string()
    None => "none"
  }
  let ch = match a.channels {
    Some(x) => x.to_string()
    None => "none"
  }
  let bd = match a.bit_depth {
    Some(x) => x.to_string()
    None => "none"
  }
  let d = match a.duration {
    Some(x) => x.units.to_string()
    None => "none"
  }
  (c, a.codec_id.unwrap(), sr, ch, bd, d)
}

///|
fn a4_audio(r : @moodiainfo.Report) -> @moodiainfo.AudioTrack raise {
  for t in r.tracks {
    match t {
      @moodiainfo.Track::Audio(a) => return a
      _ => ()
    }
  }
  fail("没有音频轨")
}

///|
async test "mp4_aac1 正例：条目固定头 0/0 + esds AAC-LC 48000/2 → 补 48000 / 2，codec_id 仍 mp4a、codec aac；44100/1、48000/6、96000/8（cc 7）同；JSON sample_rate / channels" {
  let r = probe_bytes(a4_file(a4_entry(0, 0, esds_box(asc_lc(3, 2)))))
  assert_eq(a4_facts(r), ("aac", "mp4a-40-2", "48000", "2", "none", "1000"))
  let r1 = probe_bytes(a4_file(a4_entry(0, 0, esds_box(asc_lc(4, 1)))))
  assert_eq(a4_facts(r1).2 + "/" + a4_facts(r1).3, "44100/1")
  let r6 = probe_bytes(a4_file(a4_entry(0, 0, esds_box(asc_lc(3, 6)))))
  assert_eq(a4_facts(r6).2 + "/" + a4_facts(r6).3, "48000/6")
  let r8 = probe_bytes(a4_file(a4_entry(0, 0, esds_box(asc_lc(0, 7)))))
  assert_eq(a4_facts(r8).2 + "/" + a4_facts(r8).3, "96000/8")
  let j = r.to_json_string(indent=0)
  assert_true(
    j.contains("\"sample_rate\":48000") || j.contains("\"sample_rate\": 48000"),
    msg=j,
  )
  assert_true(
    j.contains("\"channels\":2") || j.contains("\"channels\": 2"),
    msg=j,
  )
}

///|
async test "mp4_aac1 条目写了的不动：固定头 2/44100 + ASC 48000/2 → 仍 44100 / 2（冲突登记不覆盖）；固定头 0/44100 + ASC 48000/2 → 采样率仍 44100、声道补 2；固定头 6/0 + ASC 48000/2 → 声道仍 6、采样率补 48000" {
  let r = probe_bytes(a4_file(a4_entry(2, 44100, esds_box(asc_lc(3, 2)))))
  assert_eq(a4_facts(r).2 + "/" + a4_facts(r).3, "44100/2")
  let r2 = probe_bytes(a4_file(a4_entry(0, 44100, esds_box(asc_lc(3, 2)))))
  assert_eq(a4_facts(r2).2 + "/" + a4_facts(r2).3, "44100/2")
  let r3 = probe_bytes(a4_file(a4_entry(6, 0, esds_box(asc_lc(3, 2)))))
  assert_eq(a4_facts(r3).2 + "/" + a4_facts(r3).3, "48000/6")
}

///|
async test "mp4_aac1 反例·ASC 不认：SBR（AOT 5）、MAIN（AOT 1）、PCE（cc 0）、extensionFlag=1、sfi 13 → 条目 0/0 时留空、轨仍在、codec_id 仍 mp4a" {
  for
    dsi in [
      asc_lc_ext(5, 3, 2),
      asc_lc_ext(1, 3, 2),
      asc_lc(3, 0),
      asc_lc(3, 2, ext=1),
      asc_lc(13, 2),
    ] {
    let r = probe_bytes(a4_file(a4_entry(0, 0, esds_box(dsi))))
    let f = a4_facts(r)
    assert_eq(
      (f.0, f.1, f.2, f.3),
      ("aac", "mp4a", "none", "none"),
      msg="dsi len \{dsi.length()}",
    )
  }
}

///|
/// 任意 AOT 的 ASC（aot 参数化）
fn asc_lc_ext(aot : Int32, sfi : Int32, cc : Int32) -> Bytes {
  let b = ab_new()
  ab_put(b, aot, width=5)
  ab_put(b, sfi, width=4)
  ab_put(b, cc, width=4)
  ab_put(b, 0, width=1)
  ab_put(b, 0, width=1)
  ab_put(b, 0, width=1)
  ab_bytes(b)
}

///|
async test "mp4_aac1 反例·描述符：oti 0x6B（MP3）、oti 0xA5（AC-3）、streamType 0x11（视觉）、无 DSI、esds 截断（每处切）、esds 声明越条目尾 → 留空" {
  let mp3 = probe_bytes(
    a4_file(a4_entry(0, 0, esds_box(asc_lc(3, 2), oti=0x6B))),
  )
  assert_eq(a4_facts(mp3).2 + "/" + a4_facts(mp3).3, "none/none")
  let ac3 = probe_bytes(
    a4_file(a4_entry(0, 0, esds_box(asc_lc(3, 2), oti=0xA5))),
  )
  assert_eq(a4_facts(ac3).2 + "/" + a4_facts(ac3).3, "none/none")
  let vis = probe_bytes(
    a4_file(a4_entry(0, 0, esds_box(asc_lc(3, 2), stype=0x11))),
  )
  assert_eq(a4_facts(vis).2 + "/" + a4_facts(vis).3, "none/none")
  let noDsi = box(
    "esds",
    b"\x00\x00\x00\x00" +
    desc(
      3,
      b"\x00\x01\x00" +
      desc(4, b"\x40\x15\x00\x00\x00\x00\x01\x00\x00\x00\x00\x80\x00"),
    ),
  )
  let nd = probe_bytes(a4_file(a4_entry(0, 0, noDsi)))
  assert_eq(a4_facts(nd).2 + "/" + a4_facts(nd).3, "none/none")
  // esds 截断：esds 盒体在每个字节处截断后重算盒长（0..body−1），条目固定头 0/0 → 全部留空
  let good = esds_box(asc_lc(3, 2))
  let body = good[8:good.length()].to_owned()
  for cut in 0..<body.length() {
    let es = box("esds", body[0:cut].to_owned())
    let r = probe_bytes(a4_file(a4_entry(0, 0, es)))
    assert_eq(
      a4_facts(r).2 + "/" + a4_facts(r).3,
      "none/none",
      msg="cut \{cut}",
    )
  }
  // 声明越条目尾：esds 声明比实际多 4 字节
  let over = be32(good.length() + 4 - 8) +
    b"esds" +
    good[8:good.length()].to_owned() +
    Bytes::make(4, 0x00)
  let ro = probe_bytes(a4_file(a4_entry(0, 0, over)))
  assert_eq(a4_facts(ro).2 + "/" + a4_facts(ro).3, "none/none")
}

///|
async test "mp4_aac1 反例·重复与混用：两张不同 esds → 留空；两张逐字同 → 留空（mp4_aac2 按原需求拒重复，不再比较副本字节；初版曾写成照补）；esds 后跟坏盒（size 0）→ 留空；条目版本 1（QuickTime 扩展头）→ 不读留空；sowt / twos PCM 条目不受影响" {
  let e1 = esds_box(asc_lc(3, 2))
  let e2 = esds_box(asc_lc(4, 2))
  let r = probe_bytes(a4_file(a4_entry(0, 0, e1 + e2)))
  assert_eq(a4_facts(r).2 + "/" + a4_facts(r).3, "none/none")
  let same = probe_bytes(a4_file(a4_entry(0, 0, e1 + e1)))
  assert_eq(a4_facts(same).2 + "/" + a4_facts(same).3, "none/none")
  let bad = be32(0) + b"esds"
  let rb = probe_bytes(a4_file(a4_entry(0, 0, e1 + bad)))
  assert_eq(a4_facts(rb).2 + "/" + a4_facts(rb).3, "none/none")
  let v1 = probe_bytes(a4_file(a4_entry(0, 0, e1, ver=1)))
  assert_eq(a4_facts(v1).2 + "/" + a4_facts(v1).3, "none/none")
  let pcm = probe_bytes(
    a4_file(
      box(
        "sowt",
        zeros(8) + zeros(8) + be16(2) + be16(16) + zeros(4) + be32(48000 << 16),
      ),
    ),
  )
  let fp = a4_facts(pcm)
  assert_eq(
    (fp.0, fp.1, fp.2, fp.3, fp.4),
    ("pcm_s16le", "sowt", "48000", "2", "16"),
  )
}

///|
async test "mp4_aac1 描述选择：stsc 首描述索引 2 → 不借 esds（固定头 0/0 时留空）；stsd entry_count 1 实放 2 条 → stsd 不可信、留空；mp4a 挂在 vide 轨下不出音频轨也不崩" {
  let e = esds_box(asc_lc(3, 2))
  // stsc：first_chunk 1 / samples_per_chunk 1 / sample_description_index 2（样本不用首条目）
  let stsc2 = be32(16 + 12) +
    b"stsc" +
    be32(0) +
    be32(1) +
    be32(1) +
    be32(1) +
    be32(2)
  let r = probe_bytes(a4_file(a4_entry(0, 0, e), stsc=stsc2))
  assert_eq(a4_facts(r).2 + "/" + a4_facts(r).3, "none/none")
  let two = probe_bytes(a4_file(a4_entry(0, 0, e) + a4_entry(0, 0, e), count=1))
  assert_eq(a4_facts(two).2 + "/" + a4_facts(two).3, "none/none")
  let v = probe_bytes(a4_file(a4_entry(0, 0, e), handler="vide"))
  assert_eq(v.tracks.length(), 1)
}

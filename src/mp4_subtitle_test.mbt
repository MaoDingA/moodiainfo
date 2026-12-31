///|
// mp4_subtitle1 黑盒：MP4/MOV 字幕轨（handler sbtl / subt / text）的编码名——只从已选中的
// stsd 首条目四字符取：tx3g → "tx3g"、QuickTime text → "quicktext"、wvtt → "webvtt"；handler 只决定是不是字幕轨，不单独推断编码；
// subp / stpp / 未知 / 错配 / 缺条目 / 基本头不齐不填；stsd 不可信（count 不符 / 重复不同）、描述未选（stsc 2 / trex 2 / tfhd 2）、混用、
// 短读、I/O 一律不填；章节认定优先（tref/chap 的 text 轨仍是 Chapter、codec 不动）；真章节与普通字幕并存各归各。
// 命名依据：tests/oracle/mapping.tsv:138–140、oracle.mbtx:164–175,1887–1890（Timed Text 按 CodecID 分 tx3g / text；WebVTT → webvtt）——
// 只借项目命名，不改映射、不把对照程序或原字段名带进库。只走公开 probe。
// 助手复用 mp4_colr_test.mbt（c1_file / box / zeros / be32 / ftyp / mvhd / trak_stbl / tkhd / mdhd / hdlr）、mp4_stts_bounds_test.mbt（st2_stsc 等）、
// mp4_vc_test.mbt（vc2_trex / vc2_tfhd_desc）、trex_bitrate_test.mbt（moof / trun）、mp4_chap_test.mbt（ch_file / ch_stbl / ch_sample / ch_other_trak）、
// mp4_scan_io_test.mbt（sio_reader / sio_find / sio_moov_span / sio_moov_read_index / sio_check_cut）。

///|
/// 字幕条目：盒头 + 保留 6 + data_reference_index 2（=1）= 16 字节基本头，可带子盒
fn su_entry(typ : String, extra~ : Bytes = b"", dri~ : Int32 = 1) -> Bytes {
  box(typ, zeros(6) + be16(dri) + extra)
}

///|
/// 单字幕轨文件（handler 可改）
fn su_file(entry : Bytes, handler~ : String = "sbtl") -> Bytes {
  c1_file(entry, handler~)
}

///|
/// 轨 0 的字幕轨
fn su_sub(
  r : @moodiainfo.Report,
  i~ : Int32 = 0,
) -> @moodiainfo.SubtitleTrack raise {
  match r.tracks[i] {
    @moodiainfo.Track::Subtitle(s) => s
    _ => fail("应字幕轨")
  }
}

///|
/// (codec, codec_id) 字符串
fn su_codec(r : @moodiainfo.Report, i~ : Int32 = 0) -> (String, String) raise {
  let s = su_sub(r, i~)
  let c = match s.codec {
    Some(x) => x
    None => "none"
  }
  let ci = match s.codec_id {
    Some(x) => x
    None => "none"
  }
  (c, ci)
}

///|
/// stsd 可自定的字幕文件（条目 / entry_count / stsc 可换）
fn su_file_stsd(
  stsd : Bytes,
  stsc~ : Bytes = b"",
  handler~ : String = "sbtl",
) -> Bytes {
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
/// 字幕分片文件：空 stbl + mvex(trex 们) + moof 们 + mdat
fn su_frag_file(
  stsd : Bytes,
  trexs : Bytes,
  moofs : Bytes,
  moof_before~ : Bool = false,
) -> Bytes {
  let stbl = box(
    "stbl",
    stsd +
    box("stsc", zeros(8)) +
    stts_box(0, 0, []) +
    box("stsz", zeros(12)) +
    box("stco", zeros(8)),
  )
  let trak = box(
    "trak",
    tkhd(1) + box("mdia", mdhd(1000, 1000) + hdlr("sbtl") + box("minf", stbl)),
  )
  let moov = box("moov", mvhd(1000, 1000) + trak + box("mvex", trexs))
  let mdat = box("mdat", zeros(1000))
  if moof_before {
    ftyp() + moofs + moov + mdat
  } else {
    ftyp() + moov + moofs + mdat
  }
}

///|
async test "mp4_subtitle1 正例：sbtl/subt/text 三种 handler 下 tx3g → codec tx3g、codec_id 仍 tx3g；text 条目 → quicktext（handler text 与 sbtl 都按条目）；wvtt → webvtt；JSON codec；轨种仍字幕、时长 / 语言不变" {
  for h in ["sbtl", "subt", "text"] {
    let r = probe_bytes(su_file(su_entry("tx3g"), handler=h))
    assert_eq(r.tracks.length(), 1)
    assert_eq(su_codec(r), ("tx3g", "tx3g"), msg=h)
    let s = su_sub(r)
    assert_eq(s.duration.unwrap().units, 1000)
  }
  let qt = probe_bytes(su_file(su_entry("text"), handler="text"))
  assert_eq(su_codec(qt), ("quicktext", "text"))
  let qt2 = probe_bytes(su_file(su_entry("text"), handler="sbtl"))
  assert_eq(su_codec(qt2), ("quicktext", "text"))
  let wv = probe_bytes(su_file(su_entry("wvtt"), handler="sbtl"))
  assert_eq(su_codec(wv), ("webvtt", "wvtt"))
  let j = probe_bytes(su_file(su_entry("tx3g"))).to_json_string(indent=0)
  assert_true(
    j.contains("\"kind\":\"subtitle\"") &&
    j.contains("\"codec\":\"tx3g\"") &&
    j.contains("\"codec_id\":\"tx3g\""),
    msg=j,
  )
}

///|
async test "mp4_subtitle1 不归类：subp / stpp / 未知 abcd / 错配（avc1 / mp4a 挂字幕 handler）→ codec None、codec_id 保原四字符、轨仍是字幕" {
  for typ in ["subp", "stpp", "abcd", "avc1", "mp4a"] {
    let r = probe_bytes(su_file(su_entry(typ)))
    assert_eq(r.tracks.length(), 1, msg=typ)
    assert_eq(su_codec(r), ("none", typ), msg=typ)
  }
}

///|
async test "mp4_subtitle1 条目基本头不齐 / 缺 / 截断：声明 12 字节（< 16）→ None；声明 16 但 stsd 里只有 12 字节 → codec_id 都不记、None；entry_count 1 实放 0 条 → None；data_reference_index 0 仍按条目填（不猜 dri 语义）" {
  let short12 = probe_bytes(su_file(box("tx3g", zeros(4))))
  assert_eq(su_codec(short12), ("none", "tx3g"))
  let cut = box("stsd", zeros(4) + be32(1) + be32(16) + b"tx3g" + zeros(4))
  let r2 = probe_bytes(su_file_stsd(cut))
  assert_eq(su_codec(r2), ("none", "none"))
  let empty = probe_bytes(su_file_stsd(box("stsd", zeros(4) + be32(1))))
  assert_eq(su_codec(empty), ("none", "none"))
  let dri0 = probe_bytes(su_file(su_entry("tx3g", dri=0)))
  assert_eq(su_codec(dri0), ("tx3g", "tx3g"))
}

///|
async test "mp4_subtitle1 stsd 不可信：entry_count 1 实放 2 条（tx3g + text）→ None；两张不同 stsd（tx3g / text）→ None；两张逐字同 → tx3g；条目走完不到 stsd 尾（尾巴 4 字节）→ None" {
  let two = box(
    "stsd",
    zeros(4) + be32(1) + su_entry("tx3g") + su_entry("text"),
  )
  assert_eq(su_codec(probe_bytes(su_file_stsd(two))), ("none", "tx3g"))
  let s1 = box("stsd", zeros(4) + be32(1) + su_entry("tx3g"))
  let s2 = box("stsd", zeros(4) + be32(1) + su_entry("text"))
  let diff = probe_bytes(su_file_stsd(s1 + s2))
  assert_eq(su_codec(diff), ("none", "tx3g"))
  let same = probe_bytes(su_file_stsd(s1 + s1))
  assert_eq(su_codec(same), ("tx3g", "tx3g"))
  let tail = box("stsd", zeros(4) + be32(1) + su_entry("tx3g") + zeros(4))
  assert_eq(su_codec(probe_bytes(su_file_stsd(tail))), ("none", "tx3g"))
}

///|
async test "mp4_subtitle1 描述选择：两条目（tx3g + text）+ stsc 首描述 1 → tx3g；stsc 首描述 2 → None；分片 trex 1 → tx3g、trex 2 / 0 → None、tfhd 显式 2 → None、置位缺字段 → None、moof 在 moov 前 trex 1 → tx3g" {
  let two = box(
    "stsd",
    zeros(4) + be32(2) + su_entry("tx3g") + su_entry("text"),
  )
  assert_eq(su_codec(probe_bytes(su_file_stsd(two))), ("tx3g", "tx3g"))
  let stsc2 = be32(28) +
    b"stsc" +
    be32(0) +
    be32(1) +
    be32(1) +
    be32(1) +
    be32(2)
  assert_eq(
    su_codec(probe_bytes(su_file_stsd(two, stsc=stsc2))),
    ("none", "tx3g"),
  )
  let one = box("stsd", zeros(4) + be32(1) + su_entry("tx3g"))
  let moof0 = moof(
    1,
    box("traf", box("tfhd", be32(0) + be32(1)) + trun(0x100, [10], 1000)),
  )
  assert_eq(
    su_codec(probe_bytes(su_frag_file(one, vc2_trex(1, 1, 10), moof0))),
    ("tx3g", "tx3g"),
  )
  assert_eq(
    su_codec(probe_bytes(su_frag_file(one, vc2_trex(1, 2, 10), moof0))),
    ("none", "tx3g"),
  )
  assert_eq(
    su_codec(probe_bytes(su_frag_file(one, vc2_trex(1, 0, 10), moof0))),
    ("none", "tx3g"),
  )
  let tf2 = probe_bytes(
    su_frag_file(
      one,
      b"",
      moof(1, box("traf", vc2_tfhd_desc(1, 2) + trun(0x100, [10], 1000))),
    ),
  )
  assert_eq(su_codec(tf2), ("none", "tx3g"))
  let tfm = probe_bytes(
    su_frag_file(
      one,
      b"",
      moof(
        1,
        box(
          "traf",
          vc2_tfhd_desc(1, 1, with_field=false) + trun(0x100, [10], 1000),
        ),
      ),
    ),
  )
  assert_eq(su_codec(tfm), ("none", "tx3g"))
  let before = probe_bytes(
    su_frag_file(one, vc2_trex(1, 1, 10), moof0, moof_before=true),
  )
  assert_eq(su_codec(before), ("tx3g", "tx3g"))
}

///|
/// 邻轨：vide（avc1 + avcC）+ soun（mp4a + esds）+ sbtl tx3g 三轨
async test "mp4_subtitle1 邻轨多轨：vide / soun / sbtl(tx3g) 同文件 → 视频逐行 64×64、音频 48000/2、字幕 tx3g，各走各的描述选择；字幕轨只按自己的 stsd 填" {
  let stsd_v = box(
    "stsd",
    zeros(4) + be32(1) + c1_entry("avc1", c1_head(64, 64), sc_avcc()),
  )
  let stbl_v = box(
    "stbl",
    stsd_v +
    st2_stsc() +
    stts_box(0, 0, [(10, 100)]) +
    stsz_box(10) +
    st2_stco(),
  )
  let stsd_a = box(
    "stsd",
    zeros(4) + be32(1) + a4_entry(0, 0, esds_box(asc_lc(3, 2))),
  )
  let stbl_a = box(
    "stbl",
    stsd_a +
    st2_stsc() +
    stts_box(0, 0, [(10, 100)]) +
    stsz_box(10) +
    st2_stco(),
  )
  let stsd_s = box("stsd", zeros(4) + be32(1) + su_entry("tx3g"))
  let stbl_s = box(
    "stbl",
    stsd_s +
    st2_stsc() +
    stts_box(0, 0, [(10, 100)]) +
    stsz_box(10) +
    st2_stco(),
  )
  let f = ftyp() +
    box(
      "moov",
      mvhd(1000, 1000) +
      trak_stbl(1, "vide", 1000, 1000, box("minf", stbl_v)) +
      trak_stbl(2, "soun", 1000, 1000, box("minf", stbl_a)) +
      trak_stbl(3, "sbtl", 1000, 1000, box("minf", stbl_s)),
    )
  let r = probe_bytes(f)
  assert_eq(r.tracks.length(), 3)
  let v = vc2_vc(r, 0)
  assert_eq((v.width, v.height, v.interlaced), (64, 64, Some(false)))
  let a = a4_audio(r)
  assert_eq((a.sample_rate.unwrap(), a.channels.unwrap()), (48000, 2))
  assert_eq(su_codec(r, i=2), ("tx3g", "tx3g"))
}

///|
async test "mp4_subtitle1 真章节与普通字幕并存（ch_file：视频 tref/chap → 章节 text 轨；extra_trak = sbtl tx3g）→ 轨 1 仍是 Chapter（codec 不动）、轨 2 是 Subtitle tx3g；章节标题照读；普通 sbtl 轨无 tref 不串成章节" {
  let s1 = ch_sample("Intro")
  let s2 = ch_sample("Part 2")
  let sizes = [s1.length(), s2.length()]
  let stbl = fn(pa : Int32) {
    ch_stbl([(1, 5000), (1, 3000)], sizes, fn(p) { [p] }, [(1, 2, 1)], pa)
  }
  let sub_trak = trak_stbl(
    3,
    "sbtl",
    1000,
    1000,
    box(
      "minf",
      box(
        "stbl",
        box("stsd", zeros(4) + be32(1) + su_entry("tx3g")) +
        st2_stsc() +
        stts_box(0, 0, [(10, 100)]) +
        stsz_box(10) +
        st2_stco(),
      ),
    ),
  )
  let r = probe_bytes(ch_file(stbl, s1 + s2, extra_trak=sub_trak))
  assert_eq(r.tracks.length(), 3)
  match r.tracks[1] {
    @moodiainfo.Track::Chapter(c) => assert_eq(c.codec, None)
    _ => fail("轨 1 应仍是章节轨")
  }
  assert_eq(su_codec(r, i=2), ("tx3g", "tx3g"))
  assert_eq(ch_titles(r).length(), 2)
  // 普通字幕轨（无 tref）单独存在时不成章节
  let plain = probe_bytes(su_file(su_entry("tx3g"), handler="text"))
  match plain.tracks[0] {
    @moodiainfo.Track::Subtitle(_) => ()
    _ => fail("无 tref 的 text 轨应是字幕轨")
  }
  assert_eq(r.chapters.length(), 2)
}

///|
async test "mp4_subtitle1 短读与 I/O：只让读 moov 体那一次少返回——截在 tx3g 条目基本头内（cap 到条目 + 12）→ stsd 越窗、条目不解析、codec / codec_id 都不记、轨仍在；截在 stsd 之前 → 轨仍在全空；只在读 moov 体那一次抛 Io → probe 抛 Io、抛后无请求" {
  let data = su_file(su_entry("tx3g"))
  let (body_at, body_len) = sio_moov_span(data)
  let ent_at = sio_find(data, b"tx3g") - 4L
  let cap = (ent_at + 12L - body_at).to_int()
  let rd = sio_reader(data, cap~)
  let r = @moodiainfo.probe(rd)
  sio_check_cut(rd, "SUB_CUT_entry+12", body_at, cap)
  assert_eq(r.tracks.length(), 1)
  // 窗口截在条目内 → stsd 声明越过窗口尾，条目整体不解析（既有口径）：codec 与 codec_id 都不记
  assert_eq(su_codec(r), ("none", "none"))
  let stsd_at = sio_find(data, b"stsd") - 4L
  let cap2 = (stsd_at - body_at).to_int()
  let rd2 = sio_reader(data, cap=cap2)
  let r2 = @moodiainfo.probe(rd2)
  sio_check_cut(rd2, "SUB_CUT_before_stsd", body_at, cap2)
  assert_eq(r2.tracks.length(), 1)
  assert_eq(su_codec(r2), ("none", "none"))
  ignore(body_len)
  // I/O：完整跑定位序号，再只在该序号抛
  let rd0 = sio_reader(data)
  ignore(@moodiainfo.probe(rd0))
  let idx = sio_moov_read_index(rd0, body_at)
  assert_true(idx > 0)
  let io = sio_reader(data, fail_at=idx)
  try {
    ignore(@moodiainfo.probe(io))
    fail("expected Io")
  } catch {
    @moodiainfo.ReaderError::Io(source~) =>
      assert_eq(source, "scan2 fixture: moov body io error")
    _ => fail("expected Io")
  }
  println("SUB_IO read_index=\{idx} calls=\{io.calls}")
  assert_eq(io.calls, idx + 1)
}

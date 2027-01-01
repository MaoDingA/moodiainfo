///|
// mp4_audio_id1 黑盒（复核 mp4_codec2）：iso_audio_codec 把 mp4a 一概叫 aac；esds 里 DecoderConfig 的
// objectTypeIndication 明确不是 MPEG-4 Audio（0x40）而是既有夹具标注的非 AAC 对象（src/mp4_aac_test.mbt:231 / mp4_aac_wbtest.mbt:195：0x6B MP3 /
// 0x69 / 0xA5 AC-3）时，再报 aac 就是误报 → 禁止：codec 空、codec_id 保 mp4a；没有证据精确识别子类型（不能只看 0x6B 填 MP3）；其它非 0x40 的
// OTI 不一概归非 AAC（只处理本地可核的三个，其余记证据不足、保旧 aac）。只在 soun 选中且可信的唯一完整 mp4a/esds 里读到明确声明时才压：
// stsd 可信 + 首条目适用（stsc / 分片）+ 条目基本头齐 + esds 唯一不坏；截断 / 坏长度 / 伪签名 / 重复冲突 / 未选 → 证据不足，保旧 aac。
// 合法 AAC（0x40，含不补参数的 AOT）、不带 esds 的 mp4a、旧字段行为不变；不新增采样率 / 声道 / 位深推断；不扫 mdat、不加读量。
// 先在未改 V 上跑出首败（原始失败留档），再修。只走公开 probe。
// 助手复用 mp4_aac_test.mbt（a4_entry / a4_file / a4_facts / a4_audio / esds_box / asc_lc / asc_lc_ext / desc）、mp4_codec_test.mbt（mc_audio）、
// mp4_subtitle_test.mbt（su_frag_file）、mp4_vc_test.mbt（vc2_trex / vc2_tfhd_desc）、trex_bitrate_test.mbt（moof / trun）、mp4_scan_io_test.mbt（sio_*）。

///|
/// DecoderConfig 的 oti 可指定、DSI 可省（非 AAC 对象描述含 / 不含 DecoderSpecificInfo）
fn ai_esds(oti : Int32, dsi~ : Bytes = b"", stype~ : Int32 = 0x15) -> Bytes {
  let mut dc = Bytes::from_array([oti.to_byte(), stype.to_byte()]) +
    b"\x00\x00\x00" +
    b"\x00\x01\x00\x00" +
    b"\x00\x00\x80\x00"
  if dsi.length() > 0 {
    dc = dc + desc(5, dsi)
  }
  box("esds", b"\x00\x00\x00\x00" + desc(3, b"\x00\x01\x00" + desc(4, dc)))
}

///|
/// 第 i 条音频轨（0 起）的 (codec, codec_id, sr, ch, bd)
fn mi_audio(
  r : @moodiainfo.Report,
  i~ : Int32 = 0,
) -> (String, String, String, String, String) raise {
  let a = mc_audio_at(r, i)
  let c = match a.codec {
    Some(x) => x
    None => "none"
  }
  let ci = match a.codec_id {
    Some(x) => x
    None => "none"
  }
  (c, ci, tv_opt(a.sample_rate), tv_opt(a.channels), tv_opt(a.bit_depth))
}

///|
/// 双轨文件：soun #1 + soun #2（各给条目子盒）
fn mi_two_audio(children1 : Bytes, children2 : Bytes) -> Bytes {
  let stsd_a = box("stsd", zeros(4) + be32(1) + a4_entry(0, 0, children1))
  let stbl_a = box(
    "stbl",
    stsd_a +
    st2_stsc() +
    stts_box(0, 0, [(10, 100)]) +
    stsz_box(10) +
    st2_stco(),
  )
  let stsd_b = box("stsd", zeros(4) + be32(1) + a4_entry(0, 0, children2))
  let stbl_b = box(
    "stbl",
    stsd_b +
    st2_stsc() +
    stts_box(0, 0, [(10, 100)]) +
    stsz_box(10) +
    st2_stco(),
  )
  ftyp() +
  box(
    "moov",
    mvhd(1000, 1000) +
    trak_stbl(1, "soun", 1000, 1000, box("minf", stbl_a)) +
    trak_stbl(2, "soun", 1000, 1000, box("minf", stbl_b)),
  )
}

///|
/// 音频分片文件（空 stbl + mvex + moof；moof_before 可把 moof 放到 moov 前）
fn mi_frag_file(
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
    tkhd(1) + box("mdia", mdhd(1000, 1000) + hdlr("soun") + box("minf", stbl)),
  )
  let moov = box("moov", mvhd(1000, 1000) + trak + box("mvex", trexs))
  if moof_before {
    ftyp() + moofs + moov + box("mdat", zeros(1000))
  } else {
    ftyp() + moov + moofs + box("mdat", zeros(1000))
  }
}

///|
async test "mp4_audio_id1 正例 · 明确非 AAC 对象声明：oti 0x6B / 0x69 / 0xA5（含 DSI）→ codec None、codec_id mp4a、sr / ch 不补（条目 0/0）；不含 DSI 的 0x6B 同；固定头写了 2/44100 + 非 AAC esds → codec None、sr / ch 保 44100/2；JSON codec null、文本「编码：未知」" {
  for oti in [0x6B, 0x69, 0xA5] {
    let r = probe_bytes(a4_file(a4_entry(0, 0, ai_esds(oti, dsi=asc_lc(3, 2)))))
    assert_eq(
      mi_audio(r),
      ("none", "mp4a", "none", "none", "none"),
      msg="oti \{oti.to_string()}",
    )
    let r2 = probe_bytes(a4_file(a4_entry(0, 0, ai_esds(oti))))
    assert_eq(mi_audio(r2).0, "none", msg="oti \{oti.to_string()} 无 DSI")
  }
  let fixed = probe_bytes(
    a4_file(a4_entry(2, 44100, ai_esds(0x6B, dsi=asc_lc(3, 2)))),
  )
  assert_eq(mi_audio(fixed), ("none", "mp4a", "44100", "2", "none"))
  let j = probe_bytes(a4_file(a4_entry(0, 0, ai_esds(0xA5, dsi=asc_lc(3, 2))))).to_json_string(
    indent=0,
  )
  assert_true(
    j.contains("\"codec\":null") && j.contains("\"codec_id\":\"mp4a\""),
    msg=j,
  )
  // 不是 MP3 / AC-3：没有证据精确识别子类型
  let t = mi_json_of(
    probe_bytes(a4_file(a4_entry(0, 0, ai_esds(0x6B, dsi=asc_lc(3, 2))))),
  )
  assert_false(
    t.contains("mp3") || t.contains("ac3") || t.contains("aac"),
    msg=t,
  )
}

///|
/// JSON 整体一行（文本报告只能在 cmd/main 包内做，见 mp4_audio_id_report_wbtest.mbt）
fn mi_json_of(r : @moodiainfo.Report) -> String {
  r.to_json_string(indent=0)
}

///|
async test "mp4_audio_id1 证据不足保旧 aac：oti 非 0x40 也不在本地可核三值内（0xAB / 0x6C）→ 仍 aac；esds 截断（逐字节）→ aac；esds version 1 / 顶层非 tag 3 / URL_Flag / streamType 0x11 → aac；两条不同 esds（0x40 + 0x6B）→ esds 坏 → aac；两张逐字同的 0x6B esds → esds 坏 → aac（登记）" {
  for oti in [0xAB, 0x6C] {
    let r = probe_bytes(a4_file(a4_entry(0, 0, ai_esds(oti, dsi=asc_lc(3, 2)))))
    assert_eq(mi_audio(r).0, "aac", msg="oti \{oti.to_string()}")
  }
  let good = ai_esds(0x6B, dsi=asc_lc(3, 2))
  let body = good[8:good.length()].to_owned()
  for cut in 0..<body.length() {
    let r = probe_bytes(
      a4_file(a4_entry(0, 0, box("esds", body[0:cut].to_owned()))),
    )
    assert_eq(mi_audio(r).0, "aac", msg="cut \{cut}")
  }
  let v1 = box(
    "esds",
    b"\x01\x00\x00\x00" +
    desc(
      3,
      b"\x00\x01\x00" +
      desc(4, b"\x6B\x15\x00\x00\x00\x00\x01\x00\x00\x00\x00\x80\x00"),
    ),
  )
  assert_eq(mi_audio(probe_bytes(a4_file(a4_entry(0, 0, v1)))).0, "aac")
  let notTag3 = box(
    "esds",
    b"\x00\x00\x00\x00" +
    desc(4, b"\x6B\x15\x00\x00\x00\x00\x01\x00\x00\x00\x00\x80\x00"),
  )
  assert_eq(mi_audio(probe_bytes(a4_file(a4_entry(0, 0, notTag3)))).0, "aac")
  let url = box(
    "esds",
    b"\x00\x00\x00\x00" +
    desc(
      3,
      b"\x00\x01\x40x" +
      desc(4, b"\x6B\x15\x00\x00\x00\x00\x01\x00\x00\x00\x00\x80\x00"),
    ),
  )
  assert_eq(mi_audio(probe_bytes(a4_file(a4_entry(0, 0, url)))).0, "aac")
  assert_eq(
    mi_audio(
      probe_bytes(
        a4_file(a4_entry(0, 0, ai_esds(0x6B, dsi=asc_lc(3, 2), stype=0x11))),
      ),
    ).0,
    "aac",
  )
  let diff = probe_bytes(
    a4_file(
      a4_entry(0, 0, esds_box(asc_lc(3, 2)) + ai_esds(0x6B, dsi=asc_lc(3, 2))),
    ),
  )
  assert_eq(mi_audio(diff).0, "aac")
  let same = probe_bytes(
    a4_file(
      a4_entry(
        0,
        0,
        ai_esds(0x6B, dsi=asc_lc(3, 2)) + ai_esds(0x6B, dsi=asc_lc(3, 2)),
      ),
    ),
  )
  assert_eq(mi_audio(same).0, "aac")
}

///|
async test "mp4_audio_id1 合法 AAC 与旧字段不变：0x40 + AAC-LC → aac（48000/2 照补）；0x40 + SBR AOT 5 / MAIN AOT 1 → 仍 aac（不补参数）；无 esds 的 mp4a → aac；固定头 2/44100 + 0x40 → aac 44100/2；sowt / alac 不动" {
  let lc = probe_bytes(a4_file(a4_entry(0, 0, esds_box(asc_lc(3, 2)))))
  assert_eq(mi_audio(lc), ("aac", "mp4a-40-2", "48000", "2", "none"))
  let sbr = probe_bytes(a4_file(a4_entry(0, 0, esds_box(asc_lc_ext(5, 3, 2)))))
  assert_eq(mi_audio(sbr), ("aac", "mp4a", "none", "none", "none"))
  let main = probe_bytes(a4_file(a4_entry(0, 0, esds_box(asc_lc_ext(1, 3, 2)))))
  assert_eq(mi_audio(main), ("aac", "mp4a", "none", "none", "none"))
  let noEsds = probe_bytes(a4_file(a4_entry(0, 0, b"")))
  assert_eq(mi_audio(noEsds), ("aac", "mp4a", "none", "none", "none"))
  // 条目固定头写死 2 声道 / 44100 时 esds 仍可信且 ASC 为 AAC-LC → 1.2 起 codec_id 拼成 mp4a-40-2（采样率 / 声道不覆盖固定头）
  let fixed = probe_bytes(a4_file(a4_entry(2, 44100, esds_box(asc_lc(3, 2)))))
  assert_eq(mi_audio(fixed), ("aac", "mp4a-40-2", "44100", "2", "none"))
  let so = probe_bytes(mc_afile("sowt"))
  assert_eq(mi_audio(so).0, "pcm_s16le")
  let al = probe_bytes(mc_afile("alac"))
  assert_eq(mi_audio(al).0, "alac")
}

///|
async test "mp4_audio_id1 未选不压：两条目（0x40 + 0x6B）+ stsc 首描述 1 → 第二条目不参与（首条目 0x40 → aac）；首描述 2 → 产品只解析首条目，选中的第二条目无证据 → 保旧 aac；分片 trex 1 → None、trex 2 / 0 → aac、tfhd 显式 2 → aac、moof 在 moov 前 trex 1 → None；条目基本头 12 字节 + 0x6B esds → aac" {
  let e1 = a4_entry(0, 0, esds_box(asc_lc(3, 2)))
  let e2 = a4_entry(0, 0, ai_esds(0x6B, dsi=asc_lc(3, 2)))
  let two = box("stsd", zeros(4) + be32(2) + e1 + e2)
  let stbl1 = box(
    "stbl",
    two + st2_stsc() + stts_box(0, 0, [(10, 100)]) + stsz_box(10) + st2_stco(),
  )
  let f1 = ftyp() +
    box(
      "moov",
      mvhd(1000, 1000) + trak_stbl(1, "soun", 1000, 1000, box("minf", stbl1)),
    )
  assert_eq(mi_audio(probe_bytes(f1)).0, "aac")
  // 首描述 2 → 产品只解析首条目（0x40），选中的第二条目（0x6B）没有任何证据 → 保旧 aac（与其它借用字段同一口径）
  let stsc2 = be32(28) +
    b"stsc" +
    be32(0) +
    be32(1) +
    be32(1) +
    be32(1) +
    be32(2)
  let stbl2 = box(
    "stbl",
    two + stsc2 + stts_box(0, 0, [(10, 100)]) + stsz_box(10) + st2_stco(),
  )
  let f2 = ftyp() +
    box(
      "moov",
      mvhd(1000, 1000) + trak_stbl(1, "soun", 1000, 1000, box("minf", stbl2)),
    )
  assert_eq(mi_audio(probe_bytes(f2)).0, "aac")
  let one = box("stsd", zeros(4) + be32(1) + e2)
  let moof0 = moof(
    1,
    box("traf", box("tfhd", be32(0) + be32(1)) + trun(0x100, [10], 1000)),
  )
  assert_eq(
    mi_audio(probe_bytes(mi_frag_file(one, vc2_trex(1, 1, 10), moof0))).0,
    "none",
  )
  assert_eq(
    mi_audio(probe_bytes(mi_frag_file(one, vc2_trex(1, 2, 10), moof0))).0,
    "aac",
  )
  assert_eq(
    mi_audio(probe_bytes(mi_frag_file(one, vc2_trex(1, 0, 10), moof0))).0,
    "aac",
  )
  let tf2 = mi_frag_file(
    one,
    b"",
    moof(1, box("traf", vc2_tfhd_desc(1, 2) + trun(0x100, [10], 1000))),
  )
  assert_eq(mi_audio(probe_bytes(tf2)).0, "aac")
  let before = probe_bytes(
    mi_frag_file(one, vc2_trex(1, 1, 10), moof0, moof_before=true),
  )
  assert_eq(mi_audio(before).0, "none")
  // 条目基本头不足（盒头 + 4 字节，没有 28 字节音频基础体，esds 无处放）→ 没走到 DecoderConfig → aac
  let shortEntry = probe_bytes(a4_file(box("mp4a", zeros(4))))
  assert_eq(mi_audio(shortEntry).0, "aac")
}

///|
async test "mp4_audio_id1 双轨混用：#1 AAC（0x40）+ #2 非 AAC（0x6B）→ #1 aac 48000/2、#2 none；#1 非 AAC + #2 AAC 同理各归各" {
  let r = probe_bytes(
    mi_two_audio(esds_box(asc_lc(3, 2)), ai_esds(0x6B, dsi=asc_lc(3, 2))),
  )
  assert_eq(r.tracks.length(), 2)
  assert_eq(mi_audio(r, i=0), ("aac", "mp4a-40-2", "48000", "2", "none"))
  assert_eq(mi_audio(r, i=1), ("none", "mp4a", "none", "none", "none"))
  let r2 = probe_bytes(
    mi_two_audio(ai_esds(0xA5, dsi=asc_lc(3, 2)), esds_box(asc_lc(4, 1))),
  )
  assert_eq(mi_audio(r2, i=0).0, "none")
  // #2 的 esds 为 AAC-LC → 1.2 起 codec_id 拼成 mp4a-40-2
  assert_eq(mi_audio(r2, i=1), ("aac", "mp4a-40-2", "44100", "1", "none"))
}

///|
async test "mp4_audio_id1 短读与 I/O：窗口截在 esds 体 + 10（oti 还没到）→ stsd 越窗、条目整体不解析（既有口径）：codec / codec_id 都不记、轨仍在；截在 stsd 之前 → 同样全空；只在读 moov 体那一次抛 Io → probe 抛 Io、抛后无请求" {
  let data = a4_file(a4_entry(0, 0, ai_esds(0x6B, dsi=asc_lc(3, 2))))
  let (body_at, _) = sio_moov_span(data)
  let es_at = sio_find(data, b"esds") - 4L
  let cap = (es_at + 8L + 10L - body_at).to_int()
  let rd = sio_reader(data, cap~)
  let r = @moodiainfo.probe(rd)
  sio_check_cut(rd, "AID_CUT_esds+10", body_at, cap)
  assert_eq(r.tracks.length(), 1)
  assert_eq(mi_audio(r), ("none", "none", "none", "none", "none"))
  let stsd_at = sio_find(data, b"stsd") - 4L
  let cap2 = (stsd_at - body_at).to_int()
  let rd2 = sio_reader(data, cap=cap2)
  let r2 = @moodiainfo.probe(rd2)
  sio_check_cut(rd2, "AID_CUT_before_stsd", body_at, cap2)
  assert_eq(r2.tracks.length(), 1)
  assert_eq(mi_audio(r2), ("none", "none", "none", "none", "none"))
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
  println("AID_IO read_index=\{idx} calls=\{io.calls}")
  assert_eq(io.calls, idx + 1)
}

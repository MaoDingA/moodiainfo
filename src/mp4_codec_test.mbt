///|
// mp4_codec1 黑盒：MP4/MOV 轨有明确条目标识、编码名却「未知」的遗漏——
// 视频新增：apco / ap4x → prores（与既有 apch / apcs / apcn / ap4h 同名）、vp08 → vp8、vp09 → vp9（MKV V_VP8 / V_VP9 同名）；
// 音频新增：alac → alac（MKV A_ALAC / CAF 同名）、alaw → pcm_alaw、ulaw → pcm_mulaw（WAV 6 / 7 与 CAF 同名）、in24 → pcm_s24le、in32 → pcm_s32le
//（MKV A_PCM/INT/LIT 同名）。既有四种 + AVdn + mp4a + sowt / twos 行为不变（旧名单不经新门）。
// 新名单只在 stsd 可信 + 首条目适用（stsc / 分片描述选择）+ 条目基本头齐时填；坏表 / 未选 / 混用 / 头不全 → None。
// 只按条目标识给轨种正确的编码名（apch 挂 soun → 音频臂不认；alac 挂 vide → 视频臂不认）；大小写敏感；encv / enca / 未知不猜；
// 不从名字猜 profile / 位深 / 端序 / 带内参数（alaw / ulaw / in24 / in32 的位深仍走既有 iso_is_pcm 的 sample_size）。只走公开 probe。
// 助手复用 mp4_colr_test.mbt（c1_entry / c1_head / c1_file）、mp4_aac_test.mbt（a4_entry / a4_audio / esds_box / asc_lc）、
// mp4_vc_test.mbt（vc2_vc / vc2_trex / vc2_tfhd_desc）、mp4_subtitle_test.mbt（su_file_stsd / su_frag_file）、trex_bitrate_test.mbt（moof / trun）、
// mp4_scan_io_test.mbt（sio_reader / sio_find / sio_moov_span / sio_check_cut）。

///|
/// 视频轨 (codec, codec_id, w, h)
fn mc_video(
  r : @moodiainfo.Report,
  i~ : Int32 = 0,
) -> (String, String, Int32, Int32) raise {
  let v = vc2_vc(r, i)
  let c = match v.codec {
    Some(x) => x
    None => "none"
  }
  let ci = match v.codec_id {
    Some(x) => x
    None => "none"
  }
  (c, ci, v.width, v.height)
}

///|
/// 第 i 条音频轨（0 起；a4_audio 只取首条，这里多轨场景要按序号）
fn mc_audio_at(
  r : @moodiainfo.Report,
  i : Int32,
) -> @moodiainfo.AudioTrack raise {
  let mut n = 0
  for t in r.tracks {
    match t {
      @moodiainfo.Track::Audio(a) => if n == i { return a } else { n = n + 1 }
      _ => ()
    }
  }
  fail("没有第 \{i.to_string()} 条音频轨")
}

///|
/// 音频轨 (codec, codec_id, sr, ch, bd)；i = 第几条音频轨（0 起）
fn mc_audio(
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
fn mc_vfile(typ : String) -> Bytes {
  c1_file(c1_entry(typ, c1_head(1920, 1080), b""))
}

///|
fn mc_afile(typ : String, size~ : Int32 = 16) -> Bytes {
  c1_file(
    box(
      typ,
      zeros(8) + zeros(8) + be16(2) + be16(size) + zeros(4) + be32(48000 << 16),
    ),
    handler="soun",
  )
}

///|
/// 视频轨文件但 stsd 自定（条目 / entry_count / 尾巴 / 两张）
fn mc_vfile_stsd(stsd : Bytes) -> Bytes {
  let stbl = box(
    "stbl",
    stsd + st2_stsc() + stts_box(0, 0, [(10, 100)]) + stsz_box(10) + st2_stco(),
  )
  ftyp() +
  box(
    "moov",
    mvhd(1000, 1000) + trak_stbl(1, "vide", 1000, 1000, box("minf", stbl)),
  )
}

///|
async test "mp4_codec1 正例 · 视频：apco / ap4x → prores（既有 apch / apcs / apcn / ap4h 仍 prores、AVdn 仍 dnxhd）；vp08 → vp8；vp09 → vp9；codec_id 保原四字符；宽高 1920×1080 不变" {
  for t in ["apco", "ap4x", "apch", "apcs", "apcn", "ap4h"] {
    let r = probe_bytes(mc_vfile(t))
    assert_eq(mc_video(r), ("prores", t, 1920, 1080), msg=t)
  }
  let dn = probe_bytes(mc_vfile("AVdn"))
  assert_eq(mc_video(dn), ("dnxhd", "AVdn", 1920, 1080))
  let v8 = probe_bytes(mc_vfile("vp08"))
  assert_eq(mc_video(v8), ("vp8", "vp08", 1920, 1080))
  let v9 = probe_bytes(mc_vfile("vp09"))
  assert_eq(mc_video(v9), ("vp9", "vp09", 1920, 1080))
  let j = v9.to_json_string(indent=0)
  assert_true(
    j.contains("\"codec\":\"vp9\"") && j.contains("\"codec_id\":\"vp09\""),
    msg=j,
  )
}

///|
/// mp4_codec2 校核（复核）：in24 / in32 只凭标识补小端无依据（MKV 的 A_PCM/INT/LIT 不能证明 MOV 字节序）→ 按 S 旧行为回退为 codec None，
/// 位深（sample_size 24 / 32）/ 采样率 / 声道不变；alac / alaw / ulaw 与 sowt / twos / mp4a 的预期照旧
async test "mp4_codec1 正例 · 音频：alac → alac；alaw → pcm_alaw（位深 8 仍走 sample_size）；ulaw → pcm_mulaw；in24 / in32 → pcm_s24le / pcm_s32le（QuickTime 条目标识的规范定义；位深 24 / 32 按标识）；既有 sowt / twos / mp4a 不变；声道 / 采样率不变" {
  let al = probe_bytes(mc_afile("alac"))
  assert_eq(mc_audio(al), ("alac", "alac", "48000", "2", "none"))
  let la = probe_bytes(mc_afile("alaw", size=8))
  assert_eq(mc_audio(la), ("pcm_alaw", "alaw", "48000", "2", "8"))
  let lu = probe_bytes(mc_afile("ulaw", size=8))
  assert_eq(mc_audio(lu), ("pcm_mulaw", "ulaw", "48000", "2", "8"))
  let i24 = probe_bytes(mc_afile("in24", size=24))
  assert_eq(mc_audio(i24), ("pcm_s24le", "in24", "48000", "2", "24"))
  let i32 = probe_bytes(mc_afile("in32", size=32))
  assert_eq(mc_audio(i32), ("pcm_s32le", "in32", "48000", "2", "32"))
  let so = probe_bytes(mc_afile("sowt"))
  assert_eq(mc_audio(so), ("pcm_s16le", "sowt", "48000", "2", "16"))
  let tw = probe_bytes(mc_afile("twos"))
  assert_eq(mc_audio(tw), ("pcm_s16be", "twos", "48000", "2", "16"))
  let mp = probe_bytes(
    c1_file(a4_entry(2, 48000, esds_box(asc_lc(3, 2))), handler="soun"),
  )
  assert_eq(mc_audio(mp), ("aac", "mp4a-40-2", "48000", "2", "none"))
  let j = i24.to_json_string(indent=0)
  assert_true(
    j.contains("\"codec\":\"pcm_s24le\"") && j.contains("\"bit_depth\":24"),
    msg=j,
  )
}

///|
async test "mp4_codec1 轨种 / 大小写 / 未知 / 加密：apch 挂 soun → 音频 codec None、codec_id apch；alac 挂 vide → 视频 codec None；APCH / ALAC 大写 → None；abcd 未知 → None；encv / enca → None；fl32 → None（项目无既有命名，不猜）" {
  // apch 挂 soun：音频臂不认 → codec None；位深只给 PCM 名单（iso_is_pcm），apch 不在 → None
  let misplaced = probe_bytes(mc_afile("apch"))
  assert_eq(mc_audio(misplaced), ("none", "apch", "48000", "2", "none"))
  let misplaced2 = probe_bytes(mc_vfile("alac"))
  assert_eq(mc_video(misplaced2), ("none", "alac", 1920, 1080))
  let up1 = probe_bytes(mc_vfile("APCH"))
  assert_eq(mc_video(up1), ("none", "APCH", 1920, 1080))
  let up2 = probe_bytes(mc_afile("ALAC"))
  assert_eq(mc_audio(up2), ("none", "ALAC", "48000", "2", "none"))
  let unk = probe_bytes(mc_vfile("abcd"))
  assert_eq(mc_video(unk), ("none", "abcd", 1920, 1080))
  let enc = probe_bytes(mc_vfile("encv"))
  assert_eq(mc_video(enc), ("none", "encv", 1920, 1080))
  let enca = probe_bytes(mc_afile("enca"))
  assert_eq(mc_audio(enca), ("none", "enca", "48000", "2", "none"))
  // fl32 / fl64：IEEE float，pcm_f32le / pcm_f64le，位深按标识 32 / 64（samplesize 不可信）
  let fl = probe_bytes(mc_afile("fl32", size=32))
  assert_eq(mc_audio(fl), ("pcm_f32le", "fl32", "48000", "2", "32"))
  let fl64 = probe_bytes(mc_afile("fl64", size=64))
  assert_eq(mc_audio(fl64), ("pcm_f64le", "fl64", "48000", "2", "64"))
}

///|
async test "mp4_codec1 新名单要过门：entry_count 1 实放 2 条（apco + apch）→ apco None；两张不同 stsd（apco / apch）→ None；条目走完不到 stsd 尾 → None；条目基本头 12 字节（< 16）→ None；旧名单同条件行为不变（apch 仍 prores、sowt 仍 pcm_s16le）" {
  let e1 = c1_entry("apco", c1_head(1920, 1080), b"")
  let e2 = c1_entry("apch", c1_head(1280, 720), b"")
  let two = probe_bytes(
    mc_vfile_stsd(box("stsd", zeros(4) + be32(1) + e1 + e2)),
  )
  assert_eq(mc_video(two), ("none", "apco", 1920, 1080))
  let s1 = box("stsd", zeros(4) + be32(1) + e1)
  let s2 = box("stsd", zeros(4) + be32(1) + e2)
  let diff = probe_bytes(mc_vfile_stsd(s1 + s2))
  assert_eq(mc_video(diff), ("none", "apco", 1920, 1080))
  let tail = probe_bytes(
    mc_vfile_stsd(box("stsd", zeros(4) + be32(1) + e1 + zeros(4))),
  )
  assert_eq(mc_video(tail), ("none", "apco", 1920, 1080))
  let short = probe_bytes(
    mc_vfile_stsd(box("stsd", zeros(4) + be32(1) + box("apco", zeros(4)))),
  )
  assert_eq(mc_video(short), ("none", "apco", 0, 0))
  // 旧名单：同样的坏表仍按既有行为给（本单不改）
  let oldTwo = probe_bytes(
    mc_vfile_stsd(box("stsd", zeros(4) + be32(1) + e2 + e1)),
  )
  assert_eq(mc_video(oldTwo).0, "prores")
  let oldShort = probe_bytes(
    mc_vfile_stsd(box("stsd", zeros(4) + be32(1) + box("apch", zeros(4)))),
  )
  assert_eq(mc_video(oldShort).0, "prores")
  let oldAudio = probe_bytes(c1_file(box("sowt", zeros(4)), handler="soun"))
  assert_eq(mc_audio(oldAudio).0, "pcm_s16le")
}

///|
async test "mp4_codec1 描述选择：两条目（apco + apch）+ stsc 首描述 1 → apco prores；首描述 2 → None（首条目未被用）；分片 trex 1 → prores、trex 2 / 0 → None、tfhd 显式 2 → None、moof 在 moov 前 trex 1 → prores；alac 分片同（trex 1 alac / trex 2 None）" {
  let e1 = c1_entry("apco", c1_head(1920, 1080), b"")
  let e2 = c1_entry("apch", c1_head(1280, 720), b"")
  let two = box("stsd", zeros(4) + be32(2) + e1 + e2)
  assert_eq(mc_video(probe_bytes(mc_vfile_stsd(two))).0, "prores")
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
      mvhd(1000, 1000) + trak_stbl(1, "vide", 1000, 1000, box("minf", stbl2)),
    )
  assert_eq(mc_video(probe_bytes(f2)).0, "none")
  // 分片（su_frag_file 的 handler 固定 sbtl → 自排 vide 版）
  let one = box("stsd", zeros(4) + be32(1) + e1)
  let stbl = box(
    "stbl",
    one +
    box("stsc", zeros(8)) +
    stts_box(0, 0, []) +
    box("stsz", zeros(12)) +
    box("stco", zeros(8)),
  )
  let trak = box(
    "trak",
    tkhd(1) + box("mdia", mdhd(1000, 1000) + hdlr("vide") + box("minf", stbl)),
  )
  let moov = box(
    "moov",
    mvhd(1000, 1000) + trak + box("mvex", vc2_trex(1, 1, 10)),
  )
  let moov2 = box(
    "moov",
    mvhd(1000, 1000) + trak + box("mvex", vc2_trex(1, 2, 10)),
  )
  let moov0 = box(
    "moov",
    mvhd(1000, 1000) + trak + box("mvex", vc2_trex(1, 0, 10)),
  )
  let moof0 = moof(
    1,
    box("traf", box("tfhd", be32(0) + be32(1)) + trun(0x100, [10], 1000)),
  )
  assert_eq(
    mc_video(probe_bytes(ftyp() + moov + moof0 + box("mdat", zeros(100)))).0,
    "prores",
  )
  assert_eq(
    mc_video(probe_bytes(ftyp() + moov2 + moof0 + box("mdat", zeros(100)))).0,
    "none",
  )
  assert_eq(
    mc_video(probe_bytes(ftyp() + moov0 + moof0 + box("mdat", zeros(100)))).0,
    "none",
  )
  let moofT2 = moof(
    1,
    box("traf", vc2_tfhd_desc(1, 2) + trun(0x100, [10], 1000)),
  )
  assert_eq(
    mc_video(probe_bytes(ftyp() + moov + moofT2 + box("mdat", zeros(100)))).0,
    "none",
  )
  assert_eq(
    mc_video(probe_bytes(ftyp() + moof0 + moov + box("mdat", zeros(100)))).0,
    "prores",
  )
  let oneA = box(
    "stsd",
    zeros(4) +
    be32(1) +
    box(
      "alac",
      zeros(8) + zeros(8) + be16(1) + be16(16) + zeros(4) + be32(48000 << 16),
    ),
  )
  let stblA = box(
    "stbl",
    oneA +
    box("stsc", zeros(8)) +
    stts_box(0, 0, []) +
    box("stsz", zeros(12)) +
    box("stco", zeros(8)),
  )
  let trakA = box(
    "trak",
    tkhd(1) + box("mdia", mdhd(1000, 1000) + hdlr("soun") + box("minf", stblA)),
  )
  let moovA1 = box(
    "moov",
    mvhd(1000, 1000) + trakA + box("mvex", vc2_trex(1, 1, 10)),
  )
  let moovA2 = box(
    "moov",
    mvhd(1000, 1000) + trakA + box("mvex", vc2_trex(1, 2, 10)),
  )
  assert_eq(
    mc_audio(probe_bytes(ftyp() + moovA1 + moof0 + box("mdat", zeros(100)))).0,
    "alac",
  )
  assert_eq(
    mc_audio(probe_bytes(ftyp() + moovA2 + moof0 + box("mdat", zeros(100)))).0,
    "none",
  )
}

///|
async test "mp4_codec1 邻轨多轨：vide apco（prores 1920×1080）+ soun alac（alac 48000/2）+ sbtl tx3g（tx3g）+ 无 tref 的 text 轨（仍是字幕 quicktext）→ 各走各；字幕行为不变" {
  let stsd_v = box(
    "stsd",
    zeros(4) + be32(1) + c1_entry("apco", c1_head(1920, 1080), b""),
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
    zeros(4) +
    be32(1) +
    box(
      "alac",
      zeros(8) + zeros(8) + be16(1) + be16(16) + zeros(4) + be32(48000 << 16),
    ),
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
  let s1 = ch_sample("Intro")
  let stbl_c = fn(pa : Int32) {
    ch_stbl([(1, 5000)], [s1.length()], fn(p) { [p] }, [(1, 1, 1)], pa)
  }
  let chap_trak = box(
    "trak",
    ch_tkhd(4, 0) +
    box(
      "mdia",
      mdhd(1000, 1000) +
      box("hdlr", zeros(4) + zeros(4) + b"text" + zeros(12) + b"\x00") +
      box("minf", stbl_c(0)),
    ),
  )
  let f = ftyp() +
    box(
      "moov",
      mvhd(1000, 1000) +
      trak_stbl(1, "vide", 1000, 1000, box("minf", stbl_v)) +
      trak_stbl(2, "soun", 1000, 1000, box("minf", stbl_a)) +
      trak_stbl(3, "sbtl", 1000, 1000, box("minf", stbl_s)) +
      chap_trak,
    ) +
    box("mdat", s1)
  let r = probe_bytes(f)
  assert_eq(r.tracks.length(), 4)
  assert_eq(mc_video(r), ("prores", "apco", 1920, 1080))
  // mc_audio 的 i 是「第几条音频轨」（这里只有一条；条目里声道写的是 1）
  assert_eq(mc_audio(r), ("alac", "alac", "48000", "1", "none"))
  assert_eq(su_codec(r, i=2), ("tx3g", "tx3g"))
  match r.tracks[3] {
    @moodiainfo.Track::Subtitle(_) => ()
    _ => fail("无 tref 的 text 轨应是字幕轨（quicktext）")
  }
  assert_eq(su_codec(r, i=3), ("quicktext", "text"))
}

///|
async test "mp4_codec1 短读与 I/O：窗口截在 apco 条目 + 12 → stsd 越窗、codec / codec_id 都不记；截在 stsd 之前 → 全空；只在读 moov 体那一次抛 Io → probe 抛 Io、抛后无请求" {
  let data = mc_vfile("apco")
  let (body_at, _) = sio_moov_span(data)
  let ent_at = sio_find(data, b"apco") - 4L
  let cap = (ent_at + 12L - body_at).to_int()
  let rd = sio_reader(data, cap~)
  let r = @moodiainfo.probe(rd)
  sio_check_cut(rd, "CODEC_CUT_entry+12", body_at, cap)
  assert_eq(r.tracks.length(), 1)
  assert_eq(mc_video(r), ("none", "none", 0, 0))
  let stsd_at = sio_find(data, b"stsd") - 4L
  let cap2 = (stsd_at - body_at).to_int()
  let rd2 = sio_reader(data, cap=cap2)
  let r2 = @moodiainfo.probe(rd2)
  sio_check_cut(rd2, "CODEC_CUT_before_stsd", body_at, cap2)
  assert_eq(mc_video(r2), ("none", "none", 0, 0))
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
  println("CODEC_IO read_index=\{idx} calls=\{io.calls}")
  assert_eq(io.calls, idx + 1)
}

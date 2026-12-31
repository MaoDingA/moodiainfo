///|
// mp4_codec2 黑盒（复核 mp4_codec1 的补正）：
// ① 撤回 in24 / in32 → pcm_s24le / pcm_s32le：T 只凭标识补了小端，MKV 的 A_PCM/INT/LIT 不能证明 MOV 的字节序，本地无原文 → 按 S 旧行为回退：
//    codec None、codec_id 保 in24 / in32、位深（iso_is_pcm 的 sample_size 24 / 32）/ 采样率 / 声道不变；不改报大端、不新增端序猜测、不改 iso_is_pcm、sowt / twos 不动。
// ② 七种新编码名（apco / ap4x / vp08 / vp09 / alac / alaw / ulaw）不能只凭 entry_hdr + 8 就给：要核条目**实际完整长度**——视觉体 78 字节、音频基础体 28 字节
//   （均不含盒头；普通盒头 8 / 扩展盒头 largesize 16 分别算），不足的不填；相邻条目的字节不能补足（长度只在条目自己的声明内、且在窗口里）。
//    只限本批新增项：S 原有编码（apch / sowt 等旧名单）与字幕（entry_base_ok）行为不变。
// 先在 T 未改产品副本跑出首败（原始失败留档），再修。只走公开 probe。助手复用 mp4_codec_test.mbt（mc_video / mc_audio / mc_vfile_stsd）、
// mp4_colr_test.mbt（c1_entry / c1_head / c1_file / box / zeros / be32 / ftyp / mvhd / trak_stbl / tkhd / mdhd / hdlr / st2_stsc / stts_box / stsz_box / st2_stco）。

///|
/// 视觉条目（普通盒头）：body_len 字节体（可 8 / 77 / 78）
fn m2_ventry(typ : String, body_len : Int32) -> Bytes {
  box(typ, zeros(body_len))
}

///|
/// 扩展盒头（largesize）：size = 1，后接 64 位总长（高 32 位 0、低 32 位 16 + 体长）
fn m2_box64(typ : Bytes, body : Bytes) -> Bytes {
  let total = 16 + body.length()
  be32(1) + typ + be32(0) + be32(total) + body
}

///|
/// 音频条目体（28 字节基础体，声道 2 / 采样大小 size / 采样率 48000）；body_len 不足 28 时截前 body_len 字节
fn m2_abytes(size : Int32, body_len : Int32) -> Bytes {
  let full = zeros(8) +
    zeros(8) +
    be16(2) +
    be16(size) +
    zeros(4) +
    be32(48000 << 16)
  full[0:body_len].to_owned()
}

///|
/// 单视觉轨文件，stsd 自定
fn m2_vfile_stsd(stsd : Bytes) -> Bytes {
  mc_vfile_stsd(stsd)
}

///|
/// 单音频轨文件，stsd 自定
fn m2_afile_stsd(stsd : Bytes) -> Bytes {
  let stbl = box(
    "stbl",
    stsd + st2_stsc() + stts_box(0, 0, [(10, 100)]) + stsz_box(10) + st2_stco(),
  )
  ftyp() +
  box(
    "moov",
    mvhd(1000, 1000) + trak_stbl(1, "soun", 1000, 1000, box("minf", stbl)),
  )
}

///|
async test "mp4_codec2 ① 撤回端序臆测：in24 / in32 完整轨（28 字节基础体）→ codec None、codec_id 保 in24 / in32、位深 24 / 32 按条目标识（samplesize 写 16 也按标识；QuickTime File Format「Sound Sample Descriptions」）、采样率 48000、声道 2 不变；JSON / 文本不含 pcm_s24le / pcm_s32le，也不含 pcm_s24be / pcm_s32be；sowt / twos 仍 pcm_s16le / pcm_s16be、iso_is_pcm 不变" {
  let i24 = probe_bytes(mc_afile("in24", size=24))
  assert_eq(mc_audio(i24), ("none", "in24", "48000", "2", "24"))
  let i32 = probe_bytes(mc_afile("in32", size=32))
  assert_eq(mc_audio(i32), ("none", "in32", "48000", "2", "32"))
  let j = i24.to_json_string(indent=0) + i32.to_json_string(indent=0)
  assert_false(
    j.contains("pcm_s24le") ||
    j.contains("pcm_s32le") ||
    j.contains("pcm_s24be") ||
    j.contains("pcm_s32be"),
    msg=j,
  )
  let so = probe_bytes(mc_afile("sowt"))
  assert_eq(mc_audio(so).0, "pcm_s16le")
  let tw = probe_bytes(mc_afile("twos"))
  assert_eq(mc_audio(tw).0, "pcm_s16be")
  // in24 位深仍给，且按条目标识（SoundDescription 的 samplesize 恒写 16 不可信，真实 ffmpeg 写法）
  assert_eq(mc_audio(probe_bytes(mc_afile("in24", size=24))).4, "24")
  assert_eq(mc_audio(probe_bytes(mc_afile("in24", size=16))).4, "24")
  assert_eq(mc_audio(probe_bytes(mc_afile("in32", size=16))).4, "32")
}

///|
async test "mp4_codec2 ② 视觉新名单要核实际完整长度（普通盒头）：apco / ap4x / vp08 / vp09 体 8 / 77 字节 → None；体 78 → prores / vp8 / vp9；宽高字段照条目实际（77 字节时宽高在 +24/+26 可读）" {
  for t in ["apco", "ap4x", "vp08", "vp09"] {
    let want = if t == "vp08" {
      "vp8"
    } else if t == "vp09" {
      "vp9"
    } else {
      "prores"
    }
    let s8 = box("stsd", zeros(4) + be32(1) + m2_ventry(t, 8))
    let r8 = probe_bytes(m2_vfile_stsd(s8))
    assert_eq(mc_video(r8).0, "none", msg=t + " body 8")
    assert_eq(mc_video(r8).1, t, msg=t)
    let s77 = box("stsd", zeros(4) + be32(1) + m2_ventry(t, 77))
    let r77 = probe_bytes(m2_vfile_stsd(s77))
    assert_eq(mc_video(r77).0, "none", msg=t + " body 77")
    let s78 = box("stsd", zeros(4) + be32(1) + m2_ventry(t, 78))
    let r78 = probe_bytes(m2_vfile_stsd(s78))
    assert_eq(mc_video(r78).0, want, msg=t + " body 78")
  }
}

///|
async test "mp4_codec2 ② 音频新名单要核实际完整长度（普通盒头）：alac / alaw / ulaw 体 8 / 27 字节 → None；体 28 → alac / pcm_alaw / pcm_mulaw（位深 / 采样率 / 声道照条目）" {
  for t in ["alac", "alaw", "ulaw"] {
    let want = if t == "alac" {
      "alac"
    } else if t == "alaw" {
      "pcm_alaw"
    } else {
      "pcm_mulaw"
    }
    let size = if t == "alac" { 16 } else { 8 }
    let s8 = box("stsd", zeros(4) + be32(1) + box(t, m2_abytes(size, 8)))
    assert_eq(
      mc_audio(probe_bytes(m2_afile_stsd(s8))).0,
      "none",
      msg=t + " body 8",
    )
    let s27 = box("stsd", zeros(4) + be32(1) + box(t, m2_abytes(size, 27)))
    assert_eq(
      mc_audio(probe_bytes(m2_afile_stsd(s27))).0,
      "none",
      msg=t + " body 27",
    )
    let s28 = box("stsd", zeros(4) + be32(1) + box(t, m2_abytes(size, 28)))
    let r28 = probe_bytes(m2_afile_stsd(s28))
    assert_eq(mc_audio(r28).0, want, msg=t + " body 28")
    assert_eq((mc_audio(r28).2, mc_audio(r28).3), ("48000", "2"))
  }
}

///|
async test "mp4_codec2 ② 扩展盒头（largesize 16 字节）：视觉 apco 体 8 → None、体 78 → prores；音频 alac 体 8 → None、体 28 → alac——盒头 16 要分开算，不能把头当体" {
  let v8 = box("stsd", zeros(4) + be32(1) + m2_box64(b"apco", zeros(8)))
  assert_eq(mc_video(probe_bytes(m2_vfile_stsd(v8))).0, "none")
  let v78 = box("stsd", zeros(4) + be32(1) + m2_box64(b"apco", zeros(78)))
  assert_eq(mc_video(probe_bytes(m2_vfile_stsd(v78))).0, "prores")
  let a8 = box("stsd", zeros(4) + be32(1) + m2_box64(b"alac", m2_abytes(16, 8)))
  assert_eq(mc_audio(probe_bytes(m2_afile_stsd(a8))).0, "none")
  let a28 = box(
    "stsd",
    zeros(4) + be32(1) + m2_box64(b"alac", m2_abytes(16, 28)),
  )
  assert_eq(mc_audio(probe_bytes(m2_afile_stsd(a28))).0, "alac")
}

///|
async test "mp4_codec2 ② 相邻条目不能补足：首条目 apco 声明只含 8 字节体、后面紧跟第二条目（字节上凑够 78）→ None；首条目 alac 声明 8 字节体 + 相邻字节 → None；首条目完整 78 但 stsd 尾随残段 → 仍 None（stsd 不可信）" {
  let e1 = m2_ventry("apco", 8)
  let e2 = c1_entry("apch", c1_head(64, 64), b"")
  let two = box("stsd", zeros(4) + be32(2) + e1 + e2)
  assert_eq(mc_video(probe_bytes(m2_vfile_stsd(two))).0, "none")
  let a1 = box("alac", m2_abytes(16, 8))
  let a2 = box("alac", m2_abytes(16, 28))
  let twoA = box("stsd", zeros(4) + be32(2) + a1 + a2)
  assert_eq(mc_audio(probe_bytes(m2_afile_stsd(twoA))).0, "none")
  let tail = box("stsd", zeros(4) + be32(1) + m2_ventry("apco", 78) + zeros(4))
  assert_eq(mc_video(probe_bytes(m2_vfile_stsd(tail))).0, "none")
}

///|
async test "mp4_codec2 旧轨前后不变：apch 体 8 / 77 → 仍 prores（旧名单不经门）；sowt 体 8 → 仍 pcm_s16le；AVdn 体 8 → dnxhd；字幕 tx3g 16 字节基本头 → tx3g（entry_base_ok 口径不动）；mp4a 不动" {
  let s8 = box("stsd", zeros(4) + be32(1) + m2_ventry("apch", 8))
  assert_eq(mc_video(probe_bytes(m2_vfile_stsd(s8))).0, "prores")
  let s77 = box("stsd", zeros(4) + be32(1) + m2_ventry("apch", 77))
  assert_eq(mc_video(probe_bytes(m2_vfile_stsd(s77))).0, "prores")
  let dn = box("stsd", zeros(4) + be32(1) + m2_ventry("AVdn", 8))
  assert_eq(mc_video(probe_bytes(m2_vfile_stsd(dn))).0, "dnxhd")
  let so = box("stsd", zeros(4) + be32(1) + box("sowt", m2_abytes(16, 8)))
  assert_eq(mc_audio(probe_bytes(m2_afile_stsd(so))).0, "pcm_s16le")
  let sub = probe_bytes(su_file(su_entry("tx3g")))
  assert_eq(su_codec(sub), ("tx3g", "tx3g"))
  let mp = probe_bytes(
    c1_file(a4_entry(2, 48000, esds_box(asc_lc(3, 2))), handler="soun"),
  )
  assert_eq(mc_audio(mp).0, "aac")
}

///|
async test "mp4_codec2 短读：窗口截在 apco 条目体 + 40（声明 78 体、窗口只给 40）→ None；截在 alac 体 + 12（声明 28）→ None；完整 → prores / alac" {
  let data = m2_vfile_stsd(
    box("stsd", zeros(4) + be32(1) + c1_entry("apco", c1_head(1920, 1080), b"")),
  )
  let (body_at, _) = sio_moov_span(data)
  let ent_at = sio_find(data, b"apco") - 4L
  let cap = (ent_at + 8L + 40L - body_at).to_int()
  let rd = sio_reader(data, cap~)
  let r = @moodiainfo.probe(rd)
  sio_check_cut(rd, "CODEC2_CUT_apco_body+40", body_at, cap)
  assert_eq(mc_video(r).0, "none")
  let dataA = m2_afile_stsd(
    box("stsd", zeros(4) + be32(1) + box("alac", m2_abytes(16, 28))),
  )
  let (body_atA, _) = sio_moov_span(dataA)
  let entA = sio_find(dataA, b"alac") - 4L
  let capA = (entA + 8L + 12L - body_atA).to_int()
  let rdA = sio_reader(dataA, cap=capA)
  let rA = @moodiainfo.probe(rdA)
  sio_check_cut(rdA, "CODEC2_CUT_alac_body+12", body_atA, capA)
  assert_eq(mc_audio(rA).0, "none")
  assert_eq(mc_video(probe_bytes(data)).0, "prores")
  assert_eq(mc_audio(probe_bytes(dataA)).0, "alac")
}

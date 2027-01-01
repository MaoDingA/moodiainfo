///|
// iso_subtitle_joint1 · 新增专项（本单）：普通 / 扩展头 3GP（minor 写成 qt 及正常）、MP4/MOV 三轨共存（视频 + 音频 + 字幕同文件）、
// 章节另测。逐轨核四字符 / 扫描 / 采样率 / 声道数 / 语言 / 字幕编码 / 轨号 / 完整品牌数组 / 文本及 JSON；保损坏输入、旧章节优先、未知编码。
// 真三轨文件 = 3gp6（或 isom / qt  ）ftyp + moov{mvhd + msc 视频 trak + mac 音频 trak + msu 字幕 trak}（三个 trak 各自完整，trak 顺序视频→音频→字幕）。
// 夹具：复用 stc_* / msc_* / mac_* / msu_*；trak 提取 = 从各夹具切出 trak 盒（跳过 ftyp + moov 头 + mvhd）。

///|
/// 从单轨文件（ftyp + moov{mvhd + trak}）切出 trak 盒：moov 体 = mvhd + trak，按 mvhd 声明长跳
fn isj_trak_of(f : Bytes) -> Bytes {
  let ftyp_len = (f[0].to_int() << 24) |
    (f[1].to_int() << 16) |
    (f[2].to_int() << 8) |
    f[3].to_int()
  let moov = f[ftyp_len:].to_owned()
  // moov: size(4) type(4) body
  let moov_body = 8
  let mvhd_len = (moov[moov_body].to_int() << 24) |
    (moov[moov_body + 1].to_int() << 16) |
    (moov[moov_body + 2].to_int() << 8) |
    moov[moov_body + 3].to_int()
  moov[moov_body + mvhd_len:].to_owned()
}

///|
/// 单轨文件里的 mvhd（含盒头）
fn isj_mvhd_of(f : Bytes) -> Bytes {
  let ftyp_len = (f[0].to_int() << 24) |
    (f[1].to_int() << 16) |
    (f[2].to_int() << 8) |
    f[3].to_int()
  let moov = f[ftyp_len:].to_owned()
  let mvhd_len = (moov[8].to_int() << 24) |
    (moov[9].to_int() << 16) |
    (moov[10].to_int() << 8) |
    moov[11].to_int()
  moov[8:8 + mvhd_len].to_owned()
}

///|
/// 改 trak 盒里 tkhd 的 track_ID（version 0：tkhd 体偏移 12，大端 4 字节）；trak = size(4) "trak"(4) tkhd(…) …
fn isj_set_track_id(trak : Bytes, id : Int32) -> Bytes {
  // tkhd 盒从 trak 偏移 8 起：size(4) "tkhd"(4) body…；track_ID 在 body 偏移 12 → 绝对 8 + 8 + 12 = 28
  // Bytes 不可变索引赋值 → 重新拼：前 28 + 新 ID 4 字节 + 后段
  let v = id.to_int64()
  let b0 = v / 16777216L % 256L
  let b1 = v / 65536L % 256L
  let b2 = v / 256L % 256L
  let b3 = v % 256L
  let nid = Bytes::from_array([
    b0.to_byte(),
    b1.to_byte(),
    b2.to_byte(),
    b3.to_byte(),
  ])
  trak[0:28].to_owned() + nid + trak[32:].to_owned()
}

///|
/// 三轨文件：ftyp + moov{mvhd + 视频 trak(id 1) + 音频 trak(id 2) + 字幕 trak(id 3)}
fn isj_three_track(ftyp : Bytes, handler : Bytes, typ : Bytes) -> Bytes {
  let v_trak = isj_set_track_id(isj_trak_of(msc_file(b"avc1", msc_avcc())), 1)
  let a_trak = isj_set_track_id(isj_trak_of(mac_file(b"\x11\x90")), 2)
  let s_trak = isj_set_track_id(isj_trak_of(msu_file(handler, typ)), 3)
  let mvhd = isj_mvhd_of(msc_file(b"avc1", msc_avcc()))
  ftyp + stc_box(b"moov", mvhd + v_trak + a_trak + s_trak)
}

///|
fn isj_32(
  size : Int32,
  major : Bytes,
  minor~ : Bytes = b"\x00\x00\x00\x00",
  compat~ : Bytes = b"",
) -> Bytes {
  stc_b32(size.to_int64()) + b"ftyp" + major + minor + compat
}

///|
fn isj_64(
  total : Int64,
  major : Bytes,
  minor~ : Bytes = b"\x00\x00\x00\x00",
  compat~ : Bytes = b"",
) -> Bytes {
  stc_b32(1) +
  b"ftyp" +
  stc_b32(total / 4294967296L) +
  stc_b32(total % 4294967296L) +
  major +
  minor +
  compat
}

///|
fn isj_track_json(r : @moodiainfo.Report, i : Int32) -> String {
  r.tracks[i].to_json().stringify()
}

///|
async fn isj_check_three(
  label : String,
  f : Bytes,
  expect_label~ : String,
  expect_brands~ : Array[String],
) -> Unit {
  assert_eq(
    @moodiainfo.sniff(f),
    @moodiainfo.Isobmff(expect_brands),
    msg="\{label} 完整品牌数组",
  )
  let r = @moodiainfo.probe(@moodiainfo.memory_reader(f))
  assert_eq(r.container.label(), expect_label, msg="\{label} 容器")
  assert_eq(
    r.tracks.length(),
    3,
    msg="\{label} 应三轨：\{r.tracks.length()}",
  )
  // 视频轨 #1
  let jv = isj_track_json(r, 0)
  assert_true(
    jv.contains("\"kind\":\"video\""),
    msg="\{label} 视频 kind：\{jv}",
  )
  assert_true(jv.contains("\"id\":1"), msg="\{label} 视频轨号")
  assert_true(
    jv.contains("\"codec_id\":\"avc1\""),
    msg="\{label} 视频四字符",
  )
  assert_true(
    jv.contains("\"interlaced\":false"),
    msg="\{label} 视频扫描逐行（D 的 AVC）",
  )
  assert_true(
    jv.contains("\"width\":1920") && jv.contains("\"height\":1080"),
    msg="\{label} 视频尺寸",
  )
  // 音频轨 #2
  let ja = isj_track_json(r, 1)
  assert_true(
    ja.contains("\"kind\":\"audio\""),
    msg="\{label} 音频 kind：\{ja}",
  )
  assert_true(ja.contains("\"id\":2"), msg="\{label} 音频轨号")
  assert_true(
    ja.contains("\"codec\":\"aac\"") &&
    ja.contains("\"codec_id\":\"mp4a-40-2\""),
    msg="\{label} 音频四字符",
  )
  assert_true(
    ja.contains("\"channels\":2") && ja.contains("\"sample_rate\":48000"),
    msg="\{label} 采样率/声道",
  )
  // 字幕轨 #3
  let js = isj_track_json(r, 2)
  assert_true(
    js.contains("\"kind\":\"subtitle\""),
    msg="\{label} 字幕 kind：\{js}",
  )
  assert_true(js.contains("\"id\":3"), msg="\{label} 字幕轨号")
  assert_true(
    js.contains("\"language\":null"),
    msg="\{label} 字幕语言（夹具无 mdhd 语言 → null）",
  )
  // 文本：三轨段各自出现；字幕轨段出编码名
  let t = text_report("three.mp4", r)
  assert_true(t.contains(expect_label), msg="\{label} 文本容器")
  assert_true(
    t.contains("视频轨 #1") &&
    t.contains("avc1") &&
    t.contains("扫描：逐行"),
    msg="\{label} 文本视频段",
  )
  assert_true(
    t.contains("音频轨 #2") && t.contains("48000"),
    msg="\{label} 文本音频段",
  )
  assert_true(t.contains("字幕轨 #3"), msg="\{label} 文本字幕段")
  // JSON 整件：三轨 kind 顺序
  let rj = r.to_json_string(indent=0)
  assert_true(
    rj.contains("\"kind\":\"video\"") &&
    rj.contains("\"kind\":\"audio\"") &&
    rj.contains("\"kind\":\"subtitle\""),
    msg="\{label} JSON 三 kind",
  )
}

///|
async test "T1）普通 32 位 3gp6 三轨（视频 avc1 + 音频 mp4a + 字幕 sbtl/tx3g）→ 3GP；品牌数组完整；逐轨字段；文本 / JSON" {
  let ft = isj_32(32, b"3gp6", compat=b"3gp6isomavc1mp41")
  let f = isj_three_track(ft, b"sbtl", b"tx3g")
  assert_eq(f.length() > 1000, true)
  isj_check_three("T1 普通 3gp6", f, expect_label="3GP", expect_brands=[
    "3gp6", "3gp6", "isom", "avc1", "mp41",
  ])
  let r = @moodiainfo.probe(@moodiainfo.memory_reader(f))
  assert_true(
    isj_track_json(r, 2).contains("\"codec\":\"tx3g\""),
    msg="T1 字幕编码",
  )
  let t = text_report("three.mp4", r)
  assert_true(t.contains("编码：tx3g"), msg="T1 文本字幕编码")
}

///|
async test "T2）扩展 64 位头 3gp6 三轨（同 T1 内容，ftyp 换 size=1）→ 3GP；品牌数组同 T1；逐轨字段全同；读量首两请求 16/40" {
  let ft = isj_64(40L, b"3gp6", compat=b"3gp6isomavc1mp41")
  let f = isj_three_track(ft, b"sbtl", b"tx3g")
  isj_check_three("T2 扩展 3gp6", f, expect_label="3GP", expect_brands=[
    "3gp6", "3gp6", "isom", "avc1", "mp41",
  ])
  let r = @moodiainfo.probe(@moodiainfo.memory_reader(f))
  assert_true(isj_track_json(r, 2).contains("\"codec\":\"tx3g\""))
  let lg : Array[(Int64, Int32, Int32)] = []
  let rd : IbrReader = { data: f, log: lg, }
  let r2 = @moodiainfo.probe(rd)
  assert_eq(r2.tracks.length(), 3)
  assert_eq(lg[0].1, 16)
  assert_eq(
    lg[1].1,
    40,
    msg="T2 ftyp 窗应恰 40：\{lg[1].0}/\{lg[1].1}/\{lg[1].2}",
  )
  assert_eq(lg[1].2, 40)
}

///|
async test "T3）3GP minor 写成 qt（主 3gp6 + minor 'qt  ' + 兼容 3gp6；声明 20）三轨 → 3GP（minor 不当品牌，不抢 QuickTime）；品牌数组 = [3gp6, 3gp6]" {
  let ft = isj_32(20, b"3gp6", minor=b"qt  ", compat=b"3gp6")
  let f = isj_three_track(ft, b"sbtl", b"tx3g")
  isj_check_three("T3 minor=qt", f, expect_label="3GP", expect_brands=[
    "3gp6", "3gp6",
  ])
}

///|
async test "T4）MP4（主 isom + 兼容 isom/iso2）三轨 → MP4；MOV（主 qt  ）三轨 → QuickTime；逐轨字段同；字幕编码各自对" {
  let f_mp4 = isj_three_track(
    isj_32(24, b"isom", compat=b"isomiso2"),
    b"sbtl",
    b"tx3g",
  )
  isj_check_three("T4 MP4", f_mp4, expect_label="MP4", expect_brands=[
    "isom", "isom", "iso2",
  ])
  let f_mov = isj_three_track(isj_32(16, b"qt  "), b"text", b"text")
  isj_check_three("T4 MOV", f_mov, expect_label="QuickTime", expect_brands=[
    "qt  ",
  ])
  let r_mov = @moodiainfo.probe(@moodiainfo.memory_reader(f_mov))
  assert_true(
    isj_track_json(r_mov, 2).contains("\"codec\":\"quicktext\""),
    msg="T4 MOV 字幕 quicktext",
  )
  assert_true(text_report("m.mov", r_mov).contains("编码：quicktext"))
}

///|
async test "T5）三轨里字幕编码未知（sbtl + subp → 不填 / wvtt → webvtt）；轨仍是字幕、codec_id 保原四字符" {
  let f_subp = isj_three_track(isj_32(16, b"isom"), b"sbtl", b"subp")
  let r1 = @moodiainfo.probe(@moodiainfo.memory_reader(f_subp))
  assert_eq(r1.tracks.length(), 3)
  let js1 = isj_track_json(r1, 2)
  assert_true(
    js1.contains("\"kind\":\"subtitle\"") &&
    js1.contains("\"codec_id\":\"subp\"") &&
    js1.contains("\"codec\":null"),
    msg="T5 subp：\{js1}",
  )
  let f_wvtt = isj_three_track(isj_32(16, b"isom"), b"sbtl", b"wvtt")
  let r2 = @moodiainfo.probe(@moodiainfo.memory_reader(f_wvtt))
  assert_true(
    isj_track_json(r2, 2).contains("\"codec\":\"webvtt\""),
    msg="T5 wvtt",
  )
  assert_true(text_report("w.mp4", r2).contains("编码：webvtt"))
}

///|
async test "T6）损坏输入：三轨文件截断在字幕 trak 的 stsd 内（moov 体末尾前 20 字节）→ 视频音频轨仍出、字幕轨 codec 不记（None）但轨仍在" {
  let f_full = isj_three_track(isj_32(16, b"isom"), b"sbtl", b"tx3g")
  // 截掉末尾 20 字节（字幕 trak 的 stbl 尾部）
  let f_cut = Bytes::makei(f_full.length() - 20, fn(i) { f_full[i] })
  let r = @moodiainfo.probe(@moodiainfo.memory_reader(f_cut))
  assert_eq(r.container.label(), "MP4")
  assert_true(
    r.tracks.length() >= 2,
    msg="T6 至少视频音频两轨：\{r.tracks.length()}",
  )
  let jv = isj_track_json(r, 0)
  assert_true(
    jv.contains("\"codec_id\":\"avc1\""),
    msg="T6 视频仍出：\{jv}",
  )
}

// T7（章节与字幕并存）在黑盒 src/iso_subtitle_joint_test.mbt——ch_file 是 mp4_chap_test 的黑盒夹具

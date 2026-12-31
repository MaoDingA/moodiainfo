///|
// 截断的画面尺寸 / 旧色彩字段不得误报（mkv_trunc1，复现 mkvhdr1 交接 §4 的旧问题）：黑盒，只用公开 probe + JSON。
// 编码器复用本包 mkv_apps_test.mbt 的 a_* 助手。依据：RFC 9559 正文 PixelWidth 0xB0 / PixelHeight 0xBA（uint，range not 0）、
// FlagInterlaced 0x9A、Colour 子项 Matrix 0x55B1 / Range 0x55B9 / Transfer 0x55BA / Primaries 0x55BB / BitsPerChannel 0x55B2；
// RFC 没有「坏文件恢复」规范——口径只来自完整性边界：子元素声明体没读全就不当值（不把残字节当短合法值）。

///|
/// 一条视频轨（V_MPEG4/ISO/AVC），`video` 是整个 Video 元素（调用方用 a_el(0xE0, 体) 给）。
/// 初版这里又包了一层 0xE0，PixelWidth 落到内层 Video 里成了未知元素——之前记的「误报 7」是嵌套截断碰巧产生的，不算。
fn t_track(n : Int64, video : Bytes) -> Bytes {
  a_el(
    0xAE,
    a_el(0xD7, a_u(n)) +
    a_el(0x83, a_u(1L)) +
    a_el(0x86, b"V_MPEG4/ISO/AVC") +
    video,
  )
}

///|
/// 整文件：EBML 头 + Segment > Info(TimestampScale) + Tracks > 给定轨。
fn t_file(tracks : Bytes) -> Bytes {
  a_file(a_info(a_el(0x2AD7B1, a_u(1000000L))) + a_el(0x1654AE6B, tracks))
}

///|
async fn t_json(tracks : Bytes) -> String {
  let r = @moodiainfo.probe(@moodiainfo.memory_reader(t_file(tracks)))
  r.to_json_string(indent=0)
}

///|
/// 第 n 条视频轨从 "width" 起的 JSON 剩余部分（interlaced 排在 rotation 之后，所以不截尾巴；单轨用例直接 contains）。
async fn t_video_json(tracks : Bytes, nth~ : Int32 = 0) -> String {
  let json = t_json(tracks)
  let mut from = 0
  for k = 0; k <= nth; k = k + 1 {
    guard json[from:].find("\"width\":") is Some(off) else { fail("no width") }
    from = from + off
    if k < nth {
      from = from + 7
    }
  }
  json[from:].to_owned()
}

///|
async test "trunc PixelWidth / PixelHeight：声明 2 字节只剩 1 字节（父体末）→ 不当值（width / height 是非 Option，未知 = 0）；完整 1 字节 / 2 字节同值 → 都读出" {
  // 截断：B0 82 07 —— 声明 2、只剩 07，后面就是 Video 的结束，没有字节能补齐
  let cut_w = a_el(0xE0, b"\xB0\x82\x07")
  let red_w = t_video_json(t_track(1L, cut_w))
  // 首败证据：修复前这里打出实际误报值（残字节 07 被当成 7）
  assert_eq(red_w.contains("\"width\":7"), false, msg=red_w)
  assert_eq(red_w.contains("\"width\":0"), true, msg=red_w)
  let cut_h = a_el(0xE0, b"\xBA\x82\x07")
  assert_eq(t_video_json(t_track(1L, cut_h)).contains("\"height\":0"), true)
  // 对照：完整 1 字节 / 2 字节
  assert_eq(
    t_video_json(t_track(1L, a_el(0xE0, b"\xB0\x81\x07"))).contains(
      "\"width\":7",
    ),
    true,
  )
  assert_eq(
    t_video_json(t_track(1L, a_el(0xE0, b"\xB0\x82\x00\x07"))).contains(
      "\"width\":7",
    ),
    true,
  )
}

///|
async test "trunc FlagInterlaced：9A 82 01 只剩 01 → 不当值（interlaced null，不报 true）；完整 01 → true、00 未指定 → null、02 逐行 → false" {
  let fi = t_video_json(t_track(1L, a_el(0xE0, b"\x9A\x82\x01")))
  assert_eq(fi.contains("\"interlaced\":null"), true, msg=fi)
  assert_eq(
    t_video_json(t_track(1L, a_el(0xE0, b"\x9A\x81\x01"))).contains(
      "\"interlaced\":true",
    ),
    true,
  )
  // 值 0 是「未指定」→ null（不能当不隔行）；2 逐行 → false
  assert_eq(
    t_video_json(t_track(1L, a_el(0xE0, b"\x9A\x81\x00"))).contains(
      "\"interlaced\":null",
    ),
    true,
  )
  assert_eq(
    t_video_json(t_track(1L, a_el(0xE0, b"\x9A\x81\x02"))).contains(
      "\"interlaced\":false",
    ),
    true,
  )
}

///|
async test "trunc Colour：Matrix / Transfer / Primaries / Range / BitsPerChannel 各声明 2 只剩 1 → 对应项 null；完整 1 字节照读" {
  // Colour = 0x55B0；子项 Matrix 55B1、Range 55B9、Transfer 55BA、Primaries 55BB、BitsPerChannel 55B2。
  // 截断项必须放在 Colour 体的最后：放在中间时它声明的 2 字节体会被下一个子项的 ID 字节补齐
  //（初版五个都截断放一起，值变成 0x0955 越界 → 全不报，看起来像「没误报」，是夹具错）。
  // 每个变体：前面一个完整项 + 末尾一个声明 2 只剩 1 的截断项；期望截断项 null、完整项照出。
  let variants : Array[(Bytes, String, String)] = [
    (
      b"\x55\xB1\x81\x09\x55\xB9\x82\x01", "\"matrix\":9,\"full_range\":null", "\"full_range\":false",
    ),
    (
      b"\x55\xB9\x81\x01\x55\xBA\x82\x10", "\"transfer\":null,\"matrix\":null", "\"transfer\":16",
    ),
    (
      b"\x55\xB9\x81\x01\x55\xBB\x82\x09", "\"primaries\":null,\"transfer\":null",
      "\"primaries\":9",
    ),
    (
      b"\x55\xB9\x81\x01\x55\xB1\x82\x09", "\"matrix\":null,\"full_range\":false",
      "\"matrix\":9",
    ),
  ]
  for (body, want, misreport) in variants {
    let json = t_video_json(t_track(1L, a_el(0xE0, a_el(0x55B0, body))))
    // 首败证据：修复前打印实际误报值
    assert_eq(json.contains(misreport), false, msg=json)
    assert_eq(json.contains(want), true, msg=json)
  }
  // BitsPerChannel 截断在末尾：bit_depth null（修复前会把 0x0A 当 10）
  let bpc = t_video_json(
    t_track(1L, a_el(0xE0, a_el(0x55B0, b"\x55\xB9\x81\x01\x55\xB2\x82\x0A"))),
  )
  assert_eq(bpc.contains("\"bit_depth\":10"), false, msg=bpc)
  assert_eq(bpc.contains("\"bit_depth\":null"), true, msg=bpc)
  let ok = a_el(
    0x55B0, b"\x55\xB1\x81\x09\x55\xB9\x81\x01\x55\xBA\x81\x10\x55\xBB\x81\x09\x55\xB2\x81\x0A",
  )
  let json2 = t_video_json(t_track(1L, a_el(0xE0, ok)))
  assert_eq(
    json2.contains(
      "\"color\":{\"primaries\":9,\"transfer\":16,\"matrix\":9,\"full_range\":false}",
    ),
    true,
  )
  assert_eq(json2.contains("\"bit_depth\":10"), true)
}

///|
async test "trunc 父级含完整前项：Video = [完整 PixelWidth 1920][截断 PixelHeight] → 宽 1920 保留、高 0（未知；不整段拒读父元素）" {
  let video = a_el(0xB0, b"\x07\x80") + b"\xBA\x82\x07"
  let json = t_video_json(t_track(1L, a_el(0xE0, video)))
  assert_eq(json.contains("\"width\":1920,\"height\":0"), true)
}

///|
async test "trunc 相邻轨不串：轨 1 截断宽、轨 2 完整 1280×720 → 轨 1 宽 0（未知）、轨 2 原样" {
  let tracks = t_track(1L, a_el(0xE0, b"\xB0\x82\x07")) +
    t_track(2L, a_el(0xE0, b"\xB0\x82\x05\x00\xBA\x82\x02\xD0"))
  assert_eq(t_video_json(tracks).contains("\"width\":0"), true)
  assert_eq(
    t_video_json(tracks, nth=1).contains("\"width\":1280,\"height\":720"),
    true,
  )
}

///|
async test "trunc 坏值不覆盖已证值 / 无证不伪造：完整在前、截断在末 → 宽保留 1920；只写截断 → 0；只写合法空体（size 0）→ 也 0，两种 0 不同源" {
  // 注：截断只能出现在父体末尾——放在中间时它声明的 2 字节体会被后面的字节补齐（变成另一个合法值），
  // 那不是截断场景，所以没有「截断在前、完整在后」这一例（初版写了，读出 1968，是夹具错）。
  let ok_then_cut = a_el(0xE0, a_el(0xB0, b"\x07\x80") + b"\xB0\x82\x07")
  assert_eq(
    t_video_json(t_track(1L, ok_then_cut)).contains("\"width\":1920"),
    true,
  )
  // 只写截断 / 只写空体：都是 null（截断＝没读全不当值；空体＝uint 0，PixelWidth range not 0 → 不收）
  assert_eq(
    t_video_json(t_track(1L, a_el(0xE0, b"\xB0\x82\x07"))).contains(
      "\"width\":0",
    ),
    true,
  )
  assert_eq(
    t_video_json(t_track(1L, a_el(0xE0, b"\xB0\x80"))).contains("\"width\":0"),
    true,
  )
}

///|
async test "trunc 文件在 Video 体中途结束（文件提前结束，memory_reader 按实际长度给字节——不是 Reader 主动短读）：TrackEntry 没读全 → 整条不收（tracks 空，既有口径），不报半截字段" {
  // 直接拼：EBML 头 + Segment 头（声明 1000 字节）+ Info + Tracks 头 + TrackEntry(声明更长) ... 到 B0 82 07 截止
  let ebml = a_el(
    0x1A45DFA3,
    a_el(0x4286, a_u(1L)) +
    a_el(0x42F7, a_u(1L)) +
    a_el(0x42F2, a_u(4L)) +
    a_el(0x42F3, a_u(8L)) +
    a_el(0x4282, b"matroska") +
    a_el(0x4287, a_u(4L)) +
    a_el(0x4285, a_u(2L)),
  )
  let info = a_info(a_el(0x2AD7B1, a_u(1000000L)))
  let video_cut = a_el(0xB0, b"\x07\x80") + b"\xB0\x82\x07"
  // TrackEntry 声明 400 字节、Video 声明 200 字节，但文件在 07 后就结束
  let track_head = a_id(0xAE) +
    a_size(400L) +
    a_el(0xD7, a_u(1L)) +
    a_el(0x83, a_u(1L)) +
    a_el(0x86, b"V_MPEG4/ISO/AVC") +
    a_id(0xE0) +
    a_size(200L)
  let tracks = a_id(0x1654AE6B) + a_size(900L) + track_head + video_cut
  let seg = a_id(0x18538067) + a_size(1000L) + info + tracks
  let file = ebml + seg
  let r = @moodiainfo.probe(@moodiainfo.memory_reader(file))
  let json = r.to_json_string(indent=0)
  // 两层口径（既有）：TrackEntry 本身没读全 → 整条不收（tracks 空）；TrackEntry 完整、只是末尾子元素截断 → 只丢那个子元素（本单修的）。
  // 这里 TrackEntry 声明 400 但文件提前结束 → 走第一层。
  assert_eq(json.contains("\"tracks\":[]"), true, msg=json)
}

///|
async test "trunc 同长度对照：[完整宽 1920][截断高 BA 82 07] vs [完整宽 1920][完整高 BA 81 07，非空体] → 前者宽 1920 高 0、后者宽 1920 高 7；读量对照在 mkv_trunc_wbtest.mbt 的「不增读取」用例" {
  // 高的子元素是 BA（初版误写 B0，对照里第二个 PixelWidth 7 把 1920 盖掉了）
  let cut = t_track(1L, a_el(0xE0, a_el(0xB0, b"\x07\x80") + b"\xBA\x82\x07"))
  let control = t_track(
    1L,
    a_el(0xE0, a_el(0xB0, b"\x07\x80") + b"\xBA\x81\x07"),
  )
  assert_eq(cut.length(), control.length())
  let rc = @moodiainfo.probe(@moodiainfo.memory_reader(t_file(cut)))
  let rf = @moodiainfo.probe(@moodiainfo.memory_reader(t_file(control)))
  assert_eq((rc.tracks.length(), rf.tracks.length()), (1, 1))
  // 精确值：截断高不当值 → 0；完整 1 字节高 07 → 7；前面的完整宽两边都保留 1920
  assert_eq((t_width(rc), t_height(rc)), (1920, 0))
  assert_eq((t_width(rf), t_height(rf)), (1920, 7))
}

///|
/// 第 0 条视频轨的宽（公开字段；轨 0 不是视频时 fail）。
fn t_width(r : @moodiainfo.Report) -> Int32 raise {
  guard r.tracks[0] is @moodiainfo.Track::Video(v) else { fail("not video") }
  v.width
}

///|
fn t_height(r : @moodiainfo.Report) -> Int32 raise {
  guard r.tracks[0] is @moodiainfo.Track::Video(v) else { fail("not video") }
  v.height
}

///|
/// 真实短读（Reader 每次最多给 20 字节，复用 probe_bounds_test 的 vr_short）：Tracks 体一次凑不齐 → 两边都不报轨
///（既有口径，与 mkv_test.mbt:467「Tracks 读不全就不报轨」同），不报任何半截字段。初版期望「轨都在」是错的。
async test "trunc 真实短读：vr_short(data, 20) 下截断文件与完整对照都不报轨（Tracks 体凑不齐，既有口径），不报半截字段" {
  let cut = t_file(
    t_track(1L, a_el(0xE0, a_el(0xB0, b"\x07\x80") + b"\xBA\x82\x07")),
  )
  let control = t_file(
    t_track(1L, a_el(0xE0, a_el(0xB0, b"\x07\x80") + b"\xBA\x81\x07")),
  )
  let rc = @moodiainfo.probe(vr_short(cut, 20))
  let rf = @moodiainfo.probe(vr_short(control, 20))
  assert_eq((rc.tracks.length(), rf.tracks.length()), (0, 0))
}

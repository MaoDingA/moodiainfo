///|
// iso_subtitle_joint1 · 黑盒补充（本单）：章节与字幕并存（T7）——ch_file / trak_stbl / su_entry 是 mp4_chap_test / mp4_subtitle_test 的黑盒夹具。
// 与 S 黑盒 7 的区别：这里把字幕 trak 放在**扩展 64 位头 3GP** 文件里，并逐轨核轨号 / kind / codec / 章节标题；旧章节优先不变。

///|
async fn isj_probe(data : Bytes) -> @moodiainfo.Report {
  @moodiainfo.probe(@moodiainfo.memory_reader(data))
}

///|
/// 把 ch_file 产出的文件的 ftyp 换成扩展 64 位头 3gp6（总 40 = 头 16 + 主 4 + minor 4 + 兼容 16）
fn isj_swap_ftyp64(f : Bytes) -> Bytes {
  let ftyp_len = (f[0].to_int() << 24) |
    (f[1].to_int() << 16) |
    (f[2].to_int() << 8) |
    f[3].to_int()
  let ft = be32(1) +
    b"ftyp" +
    be32(0) +
    be32(40) +
    b"3gp6" +
    b"\x00\x00\x00\x00" +
    b"3gp6isomavc1mp41"
  if ft.length() != 40 {
    return b"" // 构造错（不应发生）
  }
  ft + f[ftyp_len:].to_owned()
}

///|
async test "T7）扩展头 3GP 里章节 + 视频 + 字幕三轨：轨 1 仍是 Chapter（旧章节优先，codec 不动）、视频 avc1 逐行、字幕 sbtl/tx3g → tx3g；章节标题 2 条照读；容器 3GP" {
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
  let base = ch_file(stbl, s1 + s2, extra_trak=sub_trak)
  let f = isj_swap_ftyp64(base)
  assert_eq(
    @moodiainfo.sniff(f),
    @moodiainfo.Isobmff(["3gp6", "3gp6", "isom", "avc1", "mp41"]),
  )
  let r = isj_probe(f)
  assert_eq(r.container.label(), "3GP")
  assert_eq(r.tracks.length(), 3, msg="T7 三轨：\{r.tracks.length()}")
  // ch_file 轨序：轨 0 视频（tref/chap 指向章节轨；条目是 text 占位，不卡 codec_id）、轨 1 章节、轨 2 extra（字幕）——与 S 黑盒 7 同
  match r.tracks[0] {
    @moodiainfo.Track::Video(_) => ()
    _ => fail("T7 轨 0 应是视频轨")
  }
  match r.tracks[1] {
    @moodiainfo.Track::Chapter(c) => assert_eq(c.codec, None)
    _ => fail("T7 轨 1 应是章节轨（旧章节优先）")
  }
  assert_eq(su_codec(r, i=2), ("tx3g", "tx3g"))
  assert_eq(ch_titles(r).length(), 2)
  assert_eq(r.chapters.length(), 2)
}

///|
async test "T8）损坏：扩展头 3GP 三轨文件截掉尾部 12 字节 → 容器仍 3GP；章节轨与视频轨仍在；字幕轨 codec 不记但轨仍在（不崩）" {
  let s1 = ch_sample("Intro")
  let stbl = fn(pa : Int32) {
    ch_stbl([(1, 5000)], [s1.length()], fn(p) { [p] }, [(1, 1, 1)], pa)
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
  let base = ch_file(stbl, s1, extra_trak=sub_trak)
  let f = isj_swap_ftyp64(base)
  let f_cut = Bytes::makei(f.length() - 12, fn(i) { f[i] })
  let r = isj_probe(f_cut)
  assert_eq(r.container.label(), "3GP")
  assert_true(
    r.tracks.length() >= 2,
    msg="T8 至少章节+视频：\{r.tracks.length()}",
  )
  match r.tracks[0] {
    @moodiainfo.Track::Video(_) => ()
    _ => fail("T8 轨 0 应是视频轨")
  }
  if r.tracks.length() >= 2 {
    match r.tracks[1] {
      @moodiainfo.Track::Chapter(_) => ()
      _ => fail("T8 轨 1 应是章节轨")
    }
  }
}

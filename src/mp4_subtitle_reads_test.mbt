///|
// mp4_subtitle1 读量对照：同一 Reader（MvrLogReader）、同一内存输入，在 G 对照实现副本与本实现各跑一次——
// READS / TOTAL / TAGS / TRACKS 逐字同（不新增读取）；逐轨行只许字幕轨的 codec 列变（none → tx3g / quicktext / webvtt）；JSON 整体一行只差 codec 键。
// 场景：U01 sbtl+tx3g；U02 text+text；U03 sbtl+wvtt；U04 sbtl+subp；U05 真章节 + sbtl tx3g；U06 vide + soun + sbtl 三轨；U07 分片 trex 1；U08 stsc 描述索引 2；A1 / A2 AAC。

///|
fn mus_input(kind : Int32) -> Bytes {
  match kind {
    0 => su_file(su_entry("tx3g"))
    1 => su_file(su_entry("text"), handler="text")
    2 => su_file(su_entry("wvtt"))
    3 => su_file(su_entry("subp"))
    4 => {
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
      ch_file(stbl, s1 + s2, extra_trak=sub_trak)
    }
    5 => {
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
      ftyp() +
      box(
        "moov",
        mvhd(1000, 1000) +
        trak_stbl(1, "vide", 1000, 1000, box("minf", stbl_v)) +
        trak_stbl(2, "soun", 1000, 1000, box("minf", stbl_a)) +
        trak_stbl(3, "sbtl", 1000, 1000, box("minf", stbl_s)),
      )
    }
    6 =>
      su_frag_file(
        box("stsd", zeros(4) + be32(1) + su_entry("tx3g")),
        vc2_trex(1, 1, 10),
        moof(
          1,
          box("traf", box("tfhd", be32(0) + be32(1)) + trun(0x100, [10], 1000)),
        ),
      )
    7 => {
      let two = box(
        "stsd",
        zeros(4) + be32(2) + su_entry("tx3g") + su_entry("text"),
      )
      let stsc2 = be32(28) +
        b"stsc" +
        be32(0) +
        be32(1) +
        be32(1) +
        be32(1) +
        be32(2)
      su_file_stsd(two, stsc=stsc2)
    }
    _ => mpa_input(kind - 8)
  }
}

///|
/// 逐轨一行（kind id codec codec_id）——字幕 / 章节轨也列
fn mus_track_line(t : @moodiainfo.Track) -> String {
  let (k, id, c, ci, extra) = match t {
    @moodiainfo.Track::Video(v) =>
      (
        "v",
        v.id,
        tv_str(v.codec),
        tv_str(v.codec_id),
        "w=\{v.width} h=\{v.height} il=\{v.interlaced is Some(false)}",
      )
    @moodiainfo.Track::Audio(a) =>
      (
        "a",
        a.id,
        tv_str(a.codec),
        tv_str(a.codec_id),
        "sr=\{tv_opt(a.sample_rate)} ch=\{tv_opt(a.channels)}",
      )
    @moodiainfo.Track::Subtitle(s) =>
      (
        "s",
        s.id,
        tv_str(s.codec),
        tv_str(s.codec_id),
        "lang=\{tv_str(s.language)} dur=\{s.duration is Some(_)}",
      )
    @moodiainfo.Track::Chapter(c) =>
      ("c", c.id, tv_str(c.codec), tv_str(c.codec_id), "chap")
    _ => ("o", 0, "?", "?", "")
  }
  "TRK \{k} \{id} \{c} \{ci} \{extra}"
}

///|
async test "mp4_subtitle1 读量对照 U01–U08 + AAC A1/A2：同一 Reader 同一输入，逐请求 / 总量 / 标签 / 轨数对 G 须同；逐轨行只许字幕轨 codec 列变；JSON 整体一行只差 codec 键" {
  let names : Array[String] = [
    "U1_sbtl_tx3g", "U2_text_text", "U3_sbtl_wvtt", "U4_sbtl_subp", "U5_chapter_plus_sub",
    "U6_three_tracks", "U7_frag_trex1", "U8_stsc_desc2", "A1_aac_48000_2", "A2_aac_44100_1",
  ]
  for k in 0..<10 {
    let rd = mvr_reader(mus_input(k.to_int()))
    let r = @moodiainfo.probe(rd)
    mvr_dump(names[k], r, rd)
    for t in r.tracks {
      println(mus_track_line(t))
    }
    println("JSON \{r.to_json_string(indent=0)}")
  }
}

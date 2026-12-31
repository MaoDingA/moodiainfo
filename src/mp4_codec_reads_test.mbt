///|
// mp4_codec1 读量对照：同一 Reader（MvrLogReader）、同一内存输入，在 S 对照实现副本与本实现各跑一次——
// READS / TOTAL / TAGS / TRACKS 逐字同（不新增读取）；逐轨行只许目标轨 codec 列变（none → prores / vp9 / alac / pcm_alaw / pcm_mulaw / pcm_s24le / pcm_s32le / vp8）；JSON 整体一行只差 codec 键。
// 场景：C01 vide apco；C02 vide ap4x；C03 vide vp08；C04 vide vp09；C05 soun alac；C06 soun alaw；C07 soun ulaw；C08 soun in24；C09 soun in32；C10 vide APCH（两边同）；
// C11 soun sowt（两边同）；A1 AAC；U01 字幕 tx3g；C12 三轨 vide apco + soun alac + sbtl tx3g。

///|
fn mco_input(kind : Int32) -> Bytes {
  match kind {
    0 => mc_vfile("apco")
    1 => mc_vfile("ap4x")
    2 => mc_vfile("vp08")
    3 => mc_vfile("vp09")
    4 => mc_afile("alac")
    5 => mc_afile("alaw", size=8)
    6 => mc_afile("ulaw", size=8)
    7 => mc_afile("in24", size=24)
    8 => mc_afile("in32", size=32)
    9 => mc_vfile("APCH")
    10 => mc_afile("sowt")
    11 => mpa_input(0)
    12 => su_file(su_entry("tx3g"))
    _ => {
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
          zeros(8) +
          zeros(8) +
          be16(1) +
          be16(16) +
          zeros(4) +
          be32(48000 << 16),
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
      ftyp() +
      box(
        "moov",
        mvhd(1000, 1000) +
        trak_stbl(1, "vide", 1000, 1000, box("minf", stbl_v)) +
        trak_stbl(2, "soun", 1000, 1000, box("minf", stbl_a)) +
        trak_stbl(3, "sbtl", 1000, 1000, box("minf", stbl_s)),
      )
    }
  }
}

///|
/// 逐轨一行（kind id codec codec_id 位深 / 宽高）
fn mco_track_line(t : @moodiainfo.Track) -> String {
  match t {
    @moodiainfo.Track::Video(v) =>
      "TRK v \{v.id} \{tv_str(v.codec)} \{tv_str(v.codec_id)} w=\{v.width} h=\{v.height} bd=\{tv_opt(v.bit_depth)}"
    @moodiainfo.Track::Audio(a) =>
      "TRK a \{a.id} \{tv_str(a.codec)} \{tv_str(a.codec_id)} sr=\{tv_opt(a.sample_rate)} ch=\{tv_opt(a.channels)} bd=\{tv_opt(a.bit_depth)}"
    @moodiainfo.Track::Subtitle(s) =>
      "TRK s \{s.id} \{tv_str(s.codec)} \{tv_str(s.codec_id)}"
    _ => "TRK other"
  }
}

///|
async test "mp4_codec1 读量对照 C01–C12 + A1 + U01：同一 Reader 同一输入，逐请求 / 总量 / 标签 / 轨数对 S 须同；逐轨行只许目标轨 codec 列变；JSON 整体一行只差 codec 键" {
  let names : Array[String] = [
    "C1_vide_apco", "C2_vide_ap4x", "C3_vide_vp08", "C4_vide_vp09", "C5_soun_alac",
    "C6_soun_alaw", "C7_soun_ulaw", "C8_soun_in24", "C9_soun_in32", "C10_vide_APCH",
    "C11_soun_sowt", "A1_aac_48000_2", "U1_sbtl_tx3g", "C12_three_tracks",
  ]
  for k in 0..<14 {
    let rd = mvr_reader(mco_input(k.to_int()))
    let r = @moodiainfo.probe(rd)
    mvr_dump(names[k], r, rd)
    for t in r.tracks {
      println(mco_track_line(t))
    }
    println("JSON \{r.to_json_string(indent=0)}")
  }
}

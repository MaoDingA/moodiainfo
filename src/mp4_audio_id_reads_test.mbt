///|
// mp4_audio_id1 读量对照：同一 Reader（MvrLogReader）、同一内存输入，在 V 对照实现副本与本实现各跑一次——
// READS / TOTAL / TAGS / TRACKS 逐字同（不新增读取）；逐轨行只许目标轨 codec 列变（aac → none）；JSON 整体一行只差 codec 键。
// 场景：N1 0x6B+DSI；N2 0x69 无 DSI；N3 0xA5+DSI 固定头 44100/2；N4 0xAB+DSI（两边同 aac）；N5 两张不同 esds（两边同 aac）；N6 stsc 首描述 2 → 0x6B；
// N7 分片 trex 1 → 0x6B；N8 双轨 AAC + 0x6B；A1 AAC 48000/2；A2 AAC 44100/1。

///|
fn mai_input(kind : Int32) -> Bytes {
  match kind {
    0 => a4_file(a4_entry(0, 0, ai_esds(0x6B, dsi=asc_lc(3, 2))))
    1 => a4_file(a4_entry(0, 0, ai_esds(0x69)))
    2 => a4_file(a4_entry(2, 44100, ai_esds(0xA5, dsi=asc_lc(3, 2))))
    3 => a4_file(a4_entry(0, 0, ai_esds(0xAB, dsi=asc_lc(3, 2))))
    4 =>
      a4_file(
        a4_entry(0, 0, esds_box(asc_lc(3, 2)) + ai_esds(0x6B, dsi=asc_lc(3, 2))),
      )
    5 => {
      let e1 = a4_entry(0, 0, esds_box(asc_lc(3, 2)))
      let e2 = a4_entry(0, 0, ai_esds(0x6B, dsi=asc_lc(3, 2)))
      let two = box("stsd", zeros(4) + be32(2) + e1 + e2)
      let stsc2 = be32(28) +
        b"stsc" +
        be32(0) +
        be32(1) +
        be32(1) +
        be32(1) +
        be32(2)
      let stbl = box(
        "stbl",
        two + stsc2 + stts_box(0, 0, [(10, 100)]) + stsz_box(10) + st2_stco(),
      )
      ftyp() +
      box(
        "moov",
        mvhd(1000, 1000) + trak_stbl(1, "soun", 1000, 1000, box("minf", stbl)),
      )
    }
    6 => {
      let one = box(
        "stsd",
        zeros(4) + be32(1) + a4_entry(0, 0, ai_esds(0x6B, dsi=asc_lc(3, 2))),
      )
      let moof0 = moof(
        1,
        box("traf", box("tfhd", be32(0) + be32(1)) + trun(0x100, [10], 1000)),
      )
      mi_frag_file(one, vc2_trex(1, 1, 10), moof0)
    }
    7 => mi_two_audio(esds_box(asc_lc(3, 2)), ai_esds(0x6B, dsi=asc_lc(3, 2)))
    _ => mpa_input(kind - 8)
  }
}

///|
/// 逐轨一行（kind id codec codec_id sr ch bd）
fn mai_track_line(t : @moodiainfo.Track) -> String {
  match t {
    @moodiainfo.Track::Audio(a) =>
      "TRK a \{a.id} \{tv_str(a.codec)} \{tv_str(a.codec_id)} sr=\{tv_opt(a.sample_rate)} ch=\{tv_opt(a.channels)} bd=\{tv_opt(a.bit_depth)}"
    @moodiainfo.Track::Video(v) =>
      "TRK v \{v.id} \{tv_str(v.codec)} \{tv_str(v.codec_id)} w=\{v.width} h=\{v.height}"
    _ => "TRK other"
  }
}

///|
async test "mp4_audio_id1 读量对照 N1–N8 + A1/A2：同一 Reader 同一输入，逐请求 / 总量 / 标签 / 轨数对 V 须同；逐轨行只许目标轨 codec 列变；JSON 整体一行只差 codec 键" {
  let names : Array[String] = [
    "N1_6B_dsi", "N2_69_nodsi", "N3_A5_dsi_44100_2", "N4_AB_dsi", "N5_two_esds",
    "N6_stsc_desc2", "N7_frag_trex1", "N8_dual_aac_6B", "A1_aac_48000_2", "A2_aac_44100_1",
  ]
  for k in 0..<10 {
    let rd = mvr_reader(mai_input(k.to_int()))
    let r = @moodiainfo.probe(rd)
    mvr_dump(names[k], r, rd)
    for t in r.tracks {
      println(mai_track_line(t))
    }
    println("JSON \{r.to_json_string(indent=0)}")
  }
}

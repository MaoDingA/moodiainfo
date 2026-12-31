///|
// mp4_aac1 读量对照：同一 Reader（MvrLogReader，mp4_mdta_verify_reads_test.mbt）、同一内存输入，在 P 对照实现副本与本实现各跑一次，
// READS / TOTAL / TAGS / TRACKS 须逐字同（本单不新增读取）；逐轨 TRK / TRKX 行里只有目标轨的采样率 / 声道数允许变（条目 0/0 时才补）。
// 场景：A 条目 0/0 + ASC 48000/2（补）；B 条目 2/44100 + ASC 48000/2（不动）；C 条目 0/44100 + ASC 48000/2（声道补）；
// D SBR ASC（不认）；E 条目版本 1（不读）；F 两张不同 esds（不借）；G stsc 描述索引 2（不借）；H sowt PCM（不受影响）；
// I mp4a 挂 vide 轨（视频轨不受影响）；J 双轨：soun + esds 与 vide 并存。

///|
fn mpa_input(kind : Int32) -> Bytes {
  let e = esds_box(asc_lc(3, 2))
  match kind {
    0 => a4_file(a4_entry(0, 0, e))
    1 => a4_file(a4_entry(2, 44100, e))
    2 => a4_file(a4_entry(0, 44100, e))
    3 => a4_file(a4_entry(0, 0, esds_box(asc_lc_ext(5, 3, 2))))
    4 => a4_file(a4_entry(0, 0, e, ver=1))
    5 => a4_file(a4_entry(0, 0, e + esds_box(asc_lc(4, 2))))
    6 =>
      a4_file(
        a4_entry(0, 0, e),
        stsc=be32(28) +
          b"stsc" +
          be32(0) +
          be32(1) +
          be32(1) +
          be32(1) +
          be32(2),
      )
    7 =>
      a4_file(
        box(
          "sowt",
          zeros(8) +
          zeros(8) +
          be16(2) +
          be16(16) +
          zeros(4) +
          be32(48000 << 16),
        ),
      )
    8 => a4_file(a4_entry(0, 0, e), handler="vide")
    _ => {
      // J 双轨：视频轨（c1_entry 的视觉条目 64×64）+ 音频轨
      let stsd_v = box(
        "stsd",
        zeros(4) + be32(1) + c1_entry("avc1", c1_head(64, 64), b""),
      )
      let stbl_v = box(
        "stbl",
        stsd_v +
        st2_stsc() +
        stts_box(0, 0, [(10, 100)]) +
        stsz_box(10) +
        st2_stco(),
      )
      let stsd_a = box("stsd", zeros(4) + be32(1) + a4_entry(0, 0, e))
      let stbl_a = box(
        "stbl",
        stsd_a +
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
        trak_stbl(2, "soun", 1000, 1000, box("minf", stbl_a)),
      )
    }
  }
}

///|
/// 轨字段一行（视频：id codec codec_id w h 位深 色度 逐行 帧率 时长；音频：id codec codec_id sr ch 位深 时长 码率 采样数）——同 tv_track_line
fn mpa_track_line(t : @moodiainfo.Track) -> String {
  tv_track_line(t)
}

///|
async test "mp4_aac1 读量对照 A–J：同一 Reader 同一输入，逐请求 at / len / got 与总量、标签、轨数对 P 须同；逐轨 TRK 行只许目标轨 sr / ch 变" {
  let names : Array[String] = [
    "A_zero_zero_fill", "B_written_kept", "C_zero_rate_fill_ch", "D_sbr_rejected",
    "E_version1_skipped", "F_two_esds_conflict", "G_stsc_desc2", "H_sowt_pcm", "I_mp4a_under_vide",
    "J_two_tracks",
  ]
  for k in 0..<10 {
    let rd = mvr_reader(mpa_input(k.to_int()))
    let r = @moodiainfo.probe(rd)
    mvr_dump(names[k], r, rd)
    for t in r.tracks {
      println(mpa_track_line(t))
    }
  }
}

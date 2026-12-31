///|
// mp4_avc_scan1 读量对照：同一 Reader（MvrLogReader）、同一内存输入，在 B 对照实现副本与本实现各跑一次——
// READS / TOTAL / TAGS / TRACKS 须逐字同（本单不新增读取）；TRK 行只许目标视频轨的扫描列变（null → false）。
// 场景：S1 avc1 + avcC（借）；S2 frame_only=0；S3 avc3；S4 avcC 后 fiel；S5 avcC 后坏盒；S6 两张不同 avcC；S7 stsc 描述索引 2；
// S8 分片 trex 1；S9 分片 trex 2；S10 双轨（vide 借 + soun esds）；再加 AAC 的 A–J（mp4_aac_reads_test.mbt 的 mpa_input）同输入重跑。

///|
fn msc_input(kind : Int32) -> Bytes {
  let a = sc_avcc()
  match kind {
    0 => sc_file(a)
    1 => sc_file(sc_avcc(frame_only=false))
    2 => sc_file(a, typ="avc3")
    3 => sc_file(a + box("fiel", b"\x01\x00"))
    4 => sc_file(a + be32(0) + b"bogu")
    5 =>
      sc_file(a + box("avcC", mkt_avcc(mkt_sps(num_units=2L, time_scale=40L))))
    6 => {
      let stsd = box(
        "stsd",
        zeros(4) + be32(1) + c1_entry("avc1", c1_head(0, 0), a),
      )
      let stsc2 = be32(28) +
        b"stsc" +
        be32(0) +
        be32(1) +
        be32(1) +
        be32(1) +
        be32(2)
      let stbl = box(
        "stbl",
        stsd + stsc2 + stts_box(0, 0, [(10, 100)]) + stsz_box(10) + st2_stco(),
      )
      ftyp() +
      box(
        "moov",
        mvhd(1000, 1000) + trak_stbl(1, "vide", 1000, 1000, box("minf", stbl)),
      )
    }
    7 =>
      vc2_frag_file(
        vc2_sd(a),
        vc2_trex(1, 1, 10),
        moof(
          1,
          box("traf", box("tfhd", be32(0) + be32(1)) + trun(0x100, [10], 1000)),
        ),
      )
    8 =>
      vc2_frag_file(
        vc2_sd(a),
        vc2_trex(1, 2, 10),
        moof(
          1,
          box("traf", box("tfhd", be32(0) + be32(1)) + trun(0x100, [10], 1000)),
        ),
      )
    _ => {
      let stsd_v = box(
        "stsd",
        zeros(4) + be32(1) + c1_entry("avc1", c1_head(64, 64), a),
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
async test "mp4_avc_scan1 读量对照 S1–S10 + AAC A–J：同一 Reader 同一输入，逐请求 / 总量 / 标签 / 轨数对 B 须同；TRK 行只许目标轨扫描列变" {
  let names : Array[String] = [
    "S1_avc1_frame_only", "S2_frame_only_0", "S3_avc3", "S4_fiel", "S5_bad_chain",
    "S6_two_avcC", "S7_stsc_desc2", "S8_frag_trex1", "S9_frag_trex2", "S10_two_tracks",
  ]
  for k in 0..<10 {
    let rd = mvr_reader(msc_input(k.to_int()))
    let r = @moodiainfo.probe(rd)
    mvr_dump(names[k], r, rd)
    for t in r.tracks {
      println(tv_track_line(t))
    }
  }
  let aac_names : Array[String] = [
    "A_zero_zero_fill", "B_written_kept", "C_zero_rate_fill_ch", "D_sbr_rejected",
    "E_version1_skipped", "F_two_esds_conflict", "G_stsc_desc2", "H_sowt_pcm", "I_mp4a_under_vide",
    "J_two_tracks",
  ]
  for k in 0..<10 {
    let rd = mvr_reader(mpa_input(k.to_int()))
    let r = @moodiainfo.probe(rd)
    mvr_dump(aac_names[k], r, rd)
    for t in r.tracks {
      println(tv_track_line(t))
    }
  }
}

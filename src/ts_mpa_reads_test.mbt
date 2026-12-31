///|
// ts_mpa1 读量对照：同一 Reader（TseReader）、同一输入，在 S 对照实现副本与本实现各跑一次，逐请求 at / want / got 与总量须逐序逐字同（本单不新增读取）；
// 非 MPEG 音频轨的字段、标签须同；MPEG 音频轨字段只在本实现有数。打印复用 ts_adts_verify_test.mbt 的 tv_dump。
// 场景：A 188 正例（两帧 417）；B Layer II 48000；C 0x04 MPEG-2；D M2TS 192；E 反例 MPEG-2.5；F 反例次帧坏；G 混排（AVC + HEVC + MPEG）；
// H 槽位满（16 旧类 + MPEG）；I 槽位 MPEG 先到 + 15 AAC + AVC；J 同一份 PES 在首帧尾（431）切一刀（AF 分包、PID 0x110）；
// K 槽位 c（MPEG + AVC + HEVC + AC-3 + 15 AAC：两边旧轨须逐条同、AAC 都 13 条）；L 前 16 条长 PES MPEG + 第 17 条（80 包超 64 包窗：两边后半都扫不到，
// 请求行须同——不扩读窗的前缀对照）。

///|
fn tmr_input(kind : Int32) -> Bytes raise {
  match kind {
    0 => tmp_file(tmp_pmt(), tmp_pes(tmp_payload(tmp_m1_l3_44_stereo(), 2)))
    1 => tmp_file(tmp_pmt(), tmp_pes(tmp_payload(tmp_m1_l2_48_stereo(), 2)))
    2 =>
      tmp_file(tmp_pmt(st=0x04), tmp_pes(tmp_payload(tmp_m2_l3_22_stereo(), 4)))
    3 =>
      tmp_file(
        tmp_pmt(),
        tmp_pes(tmp_payload(tmp_m1_l3_44_stereo(), 2)),
        m2ts=true,
      )
    4 => tmp_file(tmp_pmt(), tmp_pes(tmp_payload(tmp_m25_header(), 2)))
    5 => {
      let f = tmp_m1_l3_44_stereo()
      tmp_file(
        tmp_pmt(),
        tmp_pes(f[0:417].to_owned() + tmp_frame(0x7F, 0x90, 0x00, 417)),
      )
    }
    6 =>
      tmp_file(
        tmp_pmt(with_av=true),
        tmp_pes(tmp_payload(tmp_m1_l3_44_stereo(), 2)),
        with_av=true,
      )
    7 => {
      let streams : Array[(Int32, Int32, Bytes)] = [
        (0x1B, 0x101, b""),
        (0x24, 0x102, b""),
      ]
      let segs : Array[(Int32, Bytes)] = [
        (0x101, tad_avc_pes()),
        (0x102, th_pes(th_sps_plain64())),
      ]
      for i in 0..<8 {
        streams.push((0x0F, 0x110 + i, b""))
        segs.push((0x110 + i, tse_pes(0xC0, payload=tad_payload(frame_len=80))))
      }
      for i in 0..<6 {
        streams.push((0x81, 0x140 + i, tar_reg_ac3()))
        segs.push((0x140 + i, tad_ac3_pes()))
      }
      streams.push((0x03, 0x120, b""))
      segs.push((0x120, tmp_pes(tmp_payload(tmp_m1_l3_44_stereo(), 2))))
      ths_build(streams, segs)
    }
    8 => {
      let (st15, segs15) = ths_aac(15)
      let streams : Array[(Int32, Int32, Bytes)] = [
        (0x03, 0x120, b""),
        (0x1B, 0x101, b""),
      ]
      for s in st15 {
        streams.push(s)
      }
      let s2 : Array[(Int32, Bytes)] = [
        (0x120, tmp_pes(tmp_payload(tmp_m1_l3_44_stereo(), 2))),
      ]
      for s in segs15 {
        s2.push(s)
      }
      s2.push((0x101, tad_avc_pes()))
      ths_build(streams, s2)
    }
    9 => {
      // J：同一份两帧 PES 在首帧尾（431）切一刀的 AF 分包（PID 0x110）
      let pes = tmp_pes(tmp_payload(tmp_m1_l3_44_stereo(), 2))
      let (pkts, _) = tz_split_at(pes, [431], cc0=3, pid=0x110)
      let head : Array[Bytes] = [
        tst_null_packet(),
        tse_psi(0x0000, 0, tar_pat1()),
        tse_psi(0x0100, 0, tmp_pmt()),
      ]
      tse_cat(head) + tse_cat(pkts)
    }
    10 => {
      // K：槽位 c
      let streams : Array[(Int32, Int32, Bytes)] = [
        (0x03, 0x120, b""),
        (0x1B, 0x101, b""),
        (0x24, 0x102, b""),
        (0x81, 0x103, tar_reg_ac3()),
      ]
      let segs : Array[(Int32, Bytes)] = [
        (0x120, tmp_pes(tmp_payload(tmp_m1_l3_44_stereo(), 2))),
        (0x101, tad_avc_pes()),
        (0x102, th_pes(th_sps_plain64())),
        (0x103, tad_ac3_pes()),
      ]
      for i in 0..<15 {
        streams.push((0x0F, 0x110 + i, b""))
        segs.push((0x110 + i, tse_pes(0xC0, payload=tad_payload(frame_len=80))))
      }
      ths_build(streams, segs)
    }
    11 => {
      // L：前 16 条长 PES MPEG + 第 17 条（80+ 包，超 64 包窗；两边后半都扫不到，不扩读窗）
      let streams : Array[(Int32, Int32, Bytes)] = []
      let segs : Array[(Int32, Bytes)] = []
      for i in 0..<16 {
        streams.push((if i % 2 == 0 { 0x03 } else { 0x04 }, 0x110 + i, b""))
        let f = if i % 2 == 0 {
          tmp_m1_l3_44_stereo()
        } else {
          tmp_m2_l3_22_stereo()
        }
        segs.push((0x110 + i, tmp_pes(tmp_payload(f, 2))))
      }
      streams.push((0x03, 0x120, b""))
      segs.push((0x120, tmp_pes(tmp_payload(tmp_m1_l3_44_stereo(), 2))))
      ths_build(streams, segs)
    }
    _ => {
      // M：槽位 d 短帧版（16 条短 PES MPEG + 第 17 条，全在窗内）
      let streams : Array[(Int32, Int32, Bytes)] = []
      let segs : Array[(Int32, Bytes)] = []
      for i in 0..<16 {
        streams.push((if i % 2 == 0 { 0x03 } else { 0x04 }, 0x110 + i, b""))
        let f = if i % 2 == 0 {
          tmp_m1_l3_32k_32k()
        } else {
          tmp_m2_l3_16k_8k()
        }
        segs.push((0x110 + i, tmp_pes(tmp_payload(f, 2))))
      }
      streams.push((0x03, 0x120, b""))
      segs.push((0x120, tmp_pes(tmp_payload(tmp_m1_l3_32k_32k(), 2))))
      ths_build(streams, segs)
    }
  }
}

///|
async test "ts_mpa1 读量对照 A–M：同一 Reader 同一输入，逐请求 at / want / got 与总量；非 MPEG 音频轨字段与标签两边须同" {
  let names : Array[String] = [
    "A_188_two_frames", "B_layer2_48k", "C_mpeg2_0x04", "D_m2ts_192", "E_mpeg25_negative",
    "F_bad_second_frame", "G_mixed_avc_hevc_mpa", "H_slots_full_16_old_plus_mpa",
    "I_mpa_first_15aac_avc", "J_af_cut_at_first_frame_end", "K_slot_c_mpa_avc_hevc_ac3_15aac",
    "L_prefix_16_long_mpa_plus_one", "M_slot_d_16_short_mpa_plus_one",
  ]
  for k in 0..<13 {
    let rd = tse_reader(tmr_input(k.to_int()))
    let r = @moodiainfo.probe(rd)
    tv_dump(names[k], r, rd)
  }
}

///|
// ts_mpeg2video1 读量对照：同一 Reader（TseReader）、同一输入，在 V 对照实现副本与本实现各跑一次，逐请求 at / want / got 与总量须逐序逐字同
//（本单不新增读取）；TRK 行里非 0x101 轨须同；逐轨 JSON（TRKJ）：id ≠ 0x101 的两边逐字同，0x101 的只归一 width / height 两键后须同；
// 标签须同。场景：A 720×576 有界；B 无界；C M2TS 192；D 两矩阵 + 尺寸高位；E 0x02 但无序列扩展（受限 MPEG-1 形）→ 两边都空；
// F 混排 AVC（带色）+ HEVC + AAC + MPEG 音频；G PMT 换版撤回；H 0x01 配同负载（两边都空）。

///|
fn tmg_input(kind : Int32) -> Bytes {
  match kind {
    0 => tmg_file(tmg_pmt(), tmg_pes(tmg_es(720, 576, tail=200)))
    1 =>
      tmg_file(tmg_pmt(), tmg_pes(tmg_es(720, 576, tail=200), unbounded=true))
    2 => tmg_file(tmg_pmt(), tmg_pes(tmg_es(720, 576, tail=200)), m2ts=true)
    3 =>
      tmg_file(
        tmg_pmt(),
        tmg_pes(
          tmg_es(
            320,
            240,
            intra=psv_matrix(0x33),
            non=psv_matrix(0x55),
            h_ext=2,
            v_ext=1,
          ),
        ),
      )
    4 => {
      let mpeg1_like = psv_seq_bits(320, 240, intra=b"", non=b"") +
        pst_hex("000001B800000800") +
        pst_hex("00000100000100")
      tmg_file(tmg_pmt(), tmg_pes(mpeg1_like))
    }
    5 => {
      let streams : Array[(Int32, Int32, Bytes)] = [
        (0x02, 0x101, b""),
        (0x1B, 0x102, b""),
        (0x24, 0x103, b""),
        (0x0F, 0x110, b""),
        (0x03, 0x111, b""),
      ]
      let segs : Array[(Int32, Bytes)] = [
        (0x101, tmg_pes(tmg_es(720, 576, tail=0))),
        (
          0x102,
          tse_pes(
            0xE0,
            payload=tse_annexb([
              b"\x09\x10",
              tvc_bt709_limited(),
              b"\x68\xCE\x38\x80",
              b"\x65\x88\x84\x00\x21",
            ]),
            len=0,
            pts=Some(90000L),
          ),
        ),
        (0x103, th_pes(th_sps_plain64())),
        (0x110, tse_pes(0xC0, payload=tad_payload(frame_len=80))),
        (0x111, tmp_pes(tmp_payload(tmp_m1_l3_44_stereo(), 2))),
      ]
      ths_build(streams, segs)
    }
    6 => {
      let file = tmg_file(tmg_pmt(), tmg_pes(tmg_es(720, 576, tail=0)))
      file +
      tse_psi(
        0x0100,
        1,
        tar_pmt(program=1, version=1, pcr_pid=0x100, streams=[
          (0x1B, 0x101, b""),
        ]),
      )
    }
    _ => tmg_file(tmg_pmt(st=0x01), tmg_pes(tmg_es(720, 576, tail=200)))
  }
}

///|
/// TRK 行没覆盖的轨字段一行：视频的 color 四项 / rotation / static_hdr 有无；音频的 codec_tag / 语言有无（补 tv_track_line 的空白）
fn tmg_extra_line(t : @moodiainfo.Track) -> String {
  match t {
    @moodiainfo.Track::Video(v) => {
      let c = match v.color {
        Some(x) => {
          let p = match x.primaries {
            Some(n) => n.to_string()
            None => "none"
          }
          let q = match x.transfer {
            Some(n) => n.to_string()
            None => "none"
          }
          let m = match x.matrix {
            Some(n) => n.to_string()
            None => "none"
          }
          let fr = match x.full_range {
            Some(b) => b.to_string()
            None => "none"
          }
          p + "/" + q + "/" + m + "/" + fr
        }
        None => "absent"
      }
      let rot = match v.rotation {
        Some(x) => x.to_string()
        None => "none"
      }
      let hdr = match v.static_hdr {
        Some(_) => "some"
        None => "none"
      }
      "TRKX v \{v.id} color=\{c} rot=\{rot} hdr=\{hdr} title=\{tv_str(v.title)} lang=\{tv_str(v.language)} pbd=\{tv_opt64(v.playback_duration.map(fn(d) { d.units }))}"
    }
    @moodiainfo.Track::Audio(a) =>
      "TRKX a \{a.id} lang=\{tv_str(a.language)} title=\{tv_str(a.title)} pbd=\{tv_opt64(a.playback_duration.map(fn(d) { d.units }))}"
    _ => "TRKX other"
  }
}

///|
async test "ts_mpeg2video1 读量对照 A–H：同一 Reader 同一输入，逐请求 / 标签 / 非目标轨 TRK + TRKX；目标轨只归一 width / height" {
  let names : Array[String] = [
    "A_720x576_bounded", "B_720x576_unbounded", "C_m2ts_192", "D_both_matrices_high_bits",
    "E_no_extension_mpeg1_like", "F_mixed_avc_hevc_aac_mpa", "G_pmt_version_revoke",
    "H_stream_type_0x01",
  ]
  for k in 0..<8 {
    let rd = tse_reader(tmg_input(k.to_int()))
    let r = @moodiainfo.probe(rd)
    tv_dump(names[k], r, rd)
    for t in r.tracks {
      println(tmg_extra_line(t))
    }
  }
}

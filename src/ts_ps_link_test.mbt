///|
// TS × PS 首次联编检查（只接两套私有函数签名，不是修订、不是交付）：黑盒经公开 probe + JSON。
// 背景：AC-3 注册接线把 ts_descriptors 从二元改成三元（第三项 = TS 的 0x81 AC-3 注册证据）；PS 侧 ps_map.mbt 仍按二元解构 → 联编首败。
// 联编只在 ps_map.mbt 这一处按三元接入、丢弃第三项（PS 的合法性仍由 ps_descriptors_ok 先验、PSM 映射、codec_id / 语言语义不变）。
// 夹具复用本包：ts_ac3reg_test.mbt（tar_crc32 / tar_section / tar_pmt / tar_reader / tar_head_plan / tar_reg_ac3 / tar_lang）、ts_reg_boundary_test.mbt（trb_file_ts / trb_file_m2ts / trb_expect_head / trb_expect_audio）、
// ts_test.mbt（tst_hex / tst_psi_packet）、ps_test.mbt（pst_hex / pst_pack / pst_sys / pst_sys_entries_a / pst_psm_e / pst_psm_g / pst_psm_bad_es / pst_psm_bad_trail / pst_pes / pst_pes_e0_pts / pst_pes_c0 / pst_reader / pst_tag / pst_track_summary）。
// 验收：PS 合法注册与语言仍解析；PS 描述符截断仍拒绝；PS 不误套 TS 的私有 81 规则（PSM 0x81 → 0xBD 不出轨）；TS 有效注册仍出音频轨；两格式相同字节前缀不互相误派；PSM / PMT 的 CRC 用独立实现算。

///|
/// PSM 节（ISO/IEC 13818-1 2.5.4.1）：00 00 01 BC | length | current_next+version(0xA0) | marker(0xFF) | program_stream_info_length 0 | ES_map_length | 条目 | CRC_32（整包、独立实现）
fn tpl_psm(entries : Bytes) -> Bytes {
  let body_len = 2 + 2 + 2 + entries.length() + 4
  let body = Bytes::from_array([
      0x00,
      0x00,
      0x01,
      0xBC,
      (body_len >> 8).to_byte(),
      (body_len & 0xFF).to_byte(),
      0xA0,
      0xFF,
      0x00,
      0x00,
      (entries.length() >> 8).to_byte(),
      (entries.length() & 0xFF).to_byte(),
    ]) +
    entries
  tar_section(body)
}

///|
/// PSM 条目：stream_type + stream_id + ES_info_length + 描述符
fn tpl_psm_entry(st : Int32, sid : Int32, desc : Bytes) -> Bytes {
  Bytes::from_array([
    st.to_byte(),
    sid.to_byte(),
    (desc.length() >> 8).to_byte(),
    (desc.length() & 0xFF).to_byte(),
  ]) +
  desc
}

///|
/// 基本容器：pack + 系统头 + 给定 PSM + 视频 PES + 一条可换的 PES（默认音频 C00）+ 终止码
fn tpl_ps_file(psm : Bytes, extra_pes~ : Bytes = pst_pes_c0()) -> Bytes {
  pst_pack("000103", 0) +
  pst_sys(pst_sys_entries_a()) +
  psm +
  pst_pes_e0_pts() +
  extra_pes +
  pst_hex("000001B9")
}

///|
/// 请求清单字串（给断言消息 / 精确核对用）
fn tpl_reqs(rd : PstReader) -> String {
  let sb = StringBuilder()
  for i, q in rd.reqs {
    if i > 0 {
      sb.write_char(',')
    }
    let (at, len) = q
    sb.write_string("(\{at},\{len})")
  }
  sb.to_string()
}

///|
async test "tpl 夹具自检：PSM 整包含 CRC 余 0（与产品 ts_crc32(pkt[:]) == 0 同口径，独立实现）；自建 PSM 能逐字节复现 pst_psm_g" {
  let g = pst_psm_g()
  assert_eq(
    tar_crc32(g),
    0L,
    msg="pst_psm_g 整包 CRC 余数 实际 \{tar_crc32(g)}",
  )
  let e = pst_psm_e()
  assert_eq(tar_crc32(e), 0L)
  let mine = tpl_psm(
    tpl_psm_entry(0x02, 0xE0, b"") + tpl_psm_entry(0x03, 0xC0, b""),
  )
  assert_eq(tar_crc32(mine), 0L, msg="自建 PSM 整包 CRC 应余 0")
  let rebuilt = tpl_psm(
    tpl_psm_entry(0x02, 0xE0, tar_reg_ac3()) + tpl_psm_entry(0x03, 0xC0, b""),
  )
  assert_eq(rebuilt, g, msg="自建 PSM 构造器应能复现 pst_psm_g")
}

///|
async test "tpl 联编·PS 合法注册仍解析：PSM 视频 0x02 E0 带 05 04 AC-3 → 视频 codec_id「stream_type 0x02, registration AC-3」、音频 C00 照报；三元接入后 PS 语义不变" {
  let r = @moodiainfo.probe(pst_reader(tpl_ps_file(pst_psm_g())))
  assert_eq(r.container, @moodiainfo.Container::MpegPs)
  assert_eq(r.tracks.length(), 2)
  let v = pst_track_summary(r.tracks[0])
  assert_eq(
    (v.0, v.1, v.2, v.3),
    (
      "video",
      0xE0,
      Some("mpeg2video"),
      Some("stream_type 0x02, registration AC-3"),
    ),
  )
  let a = pst_track_summary(r.tracks[1])
  assert_eq((a.0, a.1, a.2), ("audio", 0xC0, Some("mpeg1audio")))
}

///|
async test "tpl 联编·PS 语言仍解析：PSM 音频 0x03 C00 带 0A 04 eng → 轨语言 eng；视频不受影响" {
  let r = @moodiainfo.probe(pst_reader(tpl_ps_file(pst_psm_e())))
  assert_eq(r.tracks.length(), 2)
  assert_eq(pst_track_summary(r.tracks[1]).4, Some("eng"))
  assert_eq(pst_track_summary(r.tracks[0]).0, "video")
}

///|
async test "tpl 联编·PS 截断拒绝：ES 内越界 / program_info 残字节（CRC 正确）→ 坏表零轨 + ps_scan「bad_psm 1, unmapped_pes 1」；三元接入没有放宽 ps_descriptors_ok 先验" {
  let mk = fn(psm : Bytes) -> Bytes {
    pst_pack("000103", 0) +
    pst_sys(pst_sys_entries_a()) +
    psm +
    pst_pes_e0_pts() +
    pst_hex("000001B9")
  }
  let r2 = @moodiainfo.probe(pst_reader(mk(pst_psm_bad_es())))
  assert_eq(r2.tracks.length(), 0)
  assert_eq(pst_tag(r2, "ps_scan"), Some("bad_psm 1, unmapped_pes 1"))
  let r3 = @moodiainfo.probe(pst_reader(mk(pst_psm_bad_trail())))
  assert_eq(r3.tracks.length(), 0)
  assert_eq(pst_tag(r3, "ps_scan"), Some("bad_psm 1, unmapped_pes 1"))
}

///|
async test "tpl 联编·PS 不误套 TS 私有 81 规则：PSM 把 0x81 映到 0xBD 并带 05 04 AC-3、真有 0xBD PES → 不出音频轨、JSON 无 ac3；视频轨照报；ps_scan 记 other_type / class_mismatch 之一" {
  let psm = tpl_psm(
    tpl_psm_entry(0x02, 0xE0, b"") + tpl_psm_entry(0x81, 0xBD, tar_reg_ac3()),
  )
  let f = tpl_ps_file(
    psm,
    extra_pes=pst_pes("BD", pst_hex("800000FFFFFFFFFFFF")),
  )
  let r = @moodiainfo.probe(pst_reader(f))
  assert_eq(r.container, @moodiainfo.Container::MpegPs)
  assert_eq(
    r.tracks.length(),
    1,
    msg="只有视频轨；0x81 的 PS 条目不出轨",
  )
  assert_eq(pst_track_summary(r.tracks[0]).0, "video")
  assert_false(
    r.to_json_string(indent=0).contains("\"codec\":\"ac3\""),
    msg="PS 不应套 TS 的 0x81 AC-3 规则",
  )
  let note = pst_tag(r, "ps_scan").unwrap_or("")
  assert_true(
    note.contains("other_type 1") || note.contains("class_mismatch 1"),
    msg="ps_scan 实际 \{note}",
  )
}

///|
async test "tpl 联编·TS 有效注册仍出音频轨（同区同 ts.mbt）：0x81 + 05 04 AC-3 → 音频 codec ac3、codec_id 原始事实、读量 2 次 528" {
  let f = trb_file_ts([(0x81, 0x101, tar_reg_ac3())])
  let rd = tar_reader(f, tar_head_plan())
  let r = @moodiainfo.probe(rd)
  trb_expect_head(rd, false, r)
  assert_eq(r.tracks.length(), 1)
  trb_expect_audio(r.tracks[0], 0x101)
}

///|
async test "tpl 联编·TS 的头在体不在尾巴（ts_ps_fix1 修订后）：0x81 + AC-3 + 05 04 零字节体 → 数据轨、codec 空、codec_id 保留原始注册事实（同输入；修前独有失败见 fix1 验证记录/11）" {
  let f = trb_file_ts([(0x81, 0x101, tar_reg_ac3() + tst_hex("0504"))])
  let r = @moodiainfo.probe(@moodiainfo.memory_reader(f))
  assert_eq(r.tracks.length(), 1)
  // ts_ps_fix1：ts_descriptors 读到 2 字节头后体越界 → 显式不完整 → 不升音频；注册原文保留在 codec_id
  trb_expect_data(r.tracks[0], 0x101, "stream_type 0x81, registration AC-3")
}

///|
async test "tpl 联编·同前缀不互派：PS 文件（00 00 01 BA 打头）判 MpegPs、TS 文件（47 打头）判 MpegTs(false)、M2TS（第 5 字节 47）判 MpegTs(true)；PS 读量一次读满" {
  let psf = tpl_ps_file(pst_psm_g())
  assert_eq(
    (psf[0].to_int(), psf[1].to_int(), psf[2].to_int(), psf[3].to_int()),
    (0, 0, 1, 0xBA),
  )
  let rd = pst_reader(psf)
  let rp = @moodiainfo.probe(rd)
  assert_eq(rp.container, @moodiainfo.Container::MpegPs)
  // PS 读量：先 16 字节头探，再按文件大小读满窗（99 字节小文件 → 窗按 size 截）；两次有重叠，实读 16 + size
  assert_eq(tpl_reqs(rd), "(0,16),(0,\{psf.length()})", msg="PS 请求清单")
  assert_eq(
    rd.bytes,
    16L + psf.length().to_int64(),
    msg="PS 实读字节；请求 \{tpl_reqs(rd)}",
  )
  let tsf = trb_file_ts([(0x81, 0x101, tar_reg_ac3())])
  assert_eq(tsf[0].to_int(), 0x47)
  let rt = @moodiainfo.probe(@moodiainfo.memory_reader(tsf))
  assert_eq(rt.container, @moodiainfo.Container::MpegTs(false))
  let mf = trb_file_m2ts([(0x81, 0x1100, tar_reg_ac3())])
  assert_eq((mf[0].to_int(), mf[4].to_int()), (0x20, 0x47))
  let rm = @moodiainfo.probe(@moodiainfo.memory_reader(mf))
  assert_eq(rm.container, @moodiainfo.Container::MpegTs(true))
}

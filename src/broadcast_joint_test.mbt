///|
// broadcast_joint1 集成级黑盒（只用公开 probe + JSON）：跨线合流后的识别与「不冒报」对照——
// ①GXF 最小 map（24 字节，两段都空）+ EOS → 容器 GXF、JSON kind gxf、0 轨、schema 0.4；
// ②map 只给 18 字节（两个必填长度未齐）→ Unknown；
//③首包类型不是 map（BC）→ Unknown；
// ④MPEG-1 pack 头（PS 走查只认 MPEG-2 pack）→ 容器 MPEG-PS、0 轨、标签 ps_scan 含 mpeg1_pack_header，不冒报轨。
// 截断 / 读窗 / 上限 / 边界误认的细粒度用例在 P（ps_limits / ts_reg_boundary）与 D（gxf_boundary / gxf_prefix）已移植的测试里。

///|
/// GXF map 包（§5.1 / §7.1.2）：16 字节头 + preamble 2（E0 FF）+ 材料段长 0 + 轨段长 0 + 2 字节对齐填充 = 24
fn bj_gxf_map() -> Bytes {
  b"\x00\x00\x00\x00\x01\xBC\x00\x00\x00\x18\x00\x00\x00\x00\xE1\xE2" +
  b"\xE0\xFF\x00\x00\x00\x00\x00\x00"
}

///|
/// GXF EOS 包（§6 Table 2 类型 FC，长度 16）
fn bj_gxf_eos() -> Bytes {
  b"\x00\x00\x00\x00\x01\xFC\x00\x00\x00\x10\x00\x00\x00\x00\xE1\xE2"
}

///|
async fn bj_probe(data : Bytes) -> @moodiainfo.Report {
  @moodiainfo.probe(@moodiainfo.memory_reader(data))
}

///|
fn bj_tags(r : @moodiainfo.Report) -> Array[String] {
  let out : Array[String] = []
  for t in r.tags {
    out.push(t.key + "=" + t.value)
  }
  out
}

///|
async test "GXF 最小 map + EOS：容器 GXF、JSON kind gxf、0 轨（不算已读轨）、schema 0.4" {
  let r = bj_probe(bj_gxf_map() + bj_gxf_eos())
  assert_eq(r.container, Gxf)
  assert_eq(r.container.label(), "GXF")
  assert_eq(r.tracks.length(), 0)
  let j = r.to_json_string()
  assert_true(j.contains("\"schema_version\": \"0.5\""), msg=j)
  assert_true(j.contains("\"kind\": \"gxf\""), msg=j)
  assert_true(j.contains("\"label\": \"GXF\""), msg=j)
}

///|
async test "GXF 两个必填长度未齐（map 只给 18 字节）或首包类型不是 map → Unknown，不冒认" {
  let short = bj_gxf_map()[0:18].to_owned()
  assert_eq(bj_probe(short).container, Unknown)
  let wrong = bj_gxf_map().to_array()
  wrong[5] = b'\xBF' // 类型改成 media 包：流不以 map 开头
  assert_eq(bj_probe(Bytes::from_array(wrong)).container, Unknown)
}

///|
async test "MPEG-1 pack 头（PS 只认 MPEG-2 pack）→ 容器 MPEG-PS、0 轨、标签 ps_scan 含 mpeg1_pack_header（文件到此为止另记 truncated），不冒报轨" {
  // MPEG-1 pack 头 12 字节 + 2 字节余量（走查先按 14 字节头窗取够才判版本）
  let mpeg1 = b"\x00\x00\x01\xBA\x00\x00\x10\x80\x00\x01\x89\xC3\xF8\x00\x00"
  let r = bj_probe(mpeg1)
  assert_eq(r.container, MpegPs)
  assert_eq(r.tracks.length(), 0)
  let tags = bj_tags(r)
  assert_true(
    tags.exists(fn(t) {
      t.contains("ps_scan=") && t.contains("mpeg1_pack_header")
    }),
    msg=tags.join(";"),
  )
}

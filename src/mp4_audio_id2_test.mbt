///|
// mp4_audio_id2 黑盒（校核 mp4_audio_id1）：Y 的 mp4a_parse_esds 在 ES 外层 while 里第一次遇到完整
// DecoderConfig 就写 oti_out，后面再来第二份同 / 异 DecoderConfig、坏长度或尾部残字节时函数虽返 None，调用方仍采了残留值——仅顺序不同就可能
// 把 AAC 压成「未知」。修法：oti_out 只在整个 ES 父范围结构都验证完、恰一个合法音频 DecoderConfig 后才提交（写入移到循环结束的 dc_seen 检查后）。
// 本文件先在未改 Y 上复现（原始失败留档），再修：同一个 esds 里重复 DecoderConfig（0x6B+0x40 双序 / 重复 0x6B）、0xA5 后接破损描述符、尾 1 字节、
// 父级嵌套长度、重复 DSI → 都必须保旧 aac（证据不足，不是明确声明）；两个 esds（独立盒）→ esds_bad → aac（Y 既有口径，区分于同一 esds 内重复）；
// 单个完整非 AAC 有 / 无 DSI → 仍压掉 aac；合法无关描述符（SLConfigDescriptor tag 6）前后 → 仍压掉 aac；合法 AAC 不受影响；子类型不猜。
// OTI 0x6B / 0x69 / 0xA5 的来源只是本地既有夹具标注（src/mp4_aac_test.mbt:231 / mp4_aac_wbtest.mbt:195），留作待独审，不当标准原文。
// 只走公开 probe。助手复用 mp4_audio_id_test.mbt（ai_esds / mi_audio / mi_two_audio）、mp4_aac_test.mbt（a4_entry / a4_file / esds_box / asc_lc /
// asc_lc_ext / desc）、mp4_codec_test.mbt（mc_afile / mc_audio_at）、mp4_scan_io_test.mbt（sio_*）。

///|
/// DecoderConfig 体（oti / streamType + 13 字节固定 + 可选子描述符列表）
fn m2a_dc(
  oti : Int32,
  subs~ : Bytes = b"",
  stype~ : Int32 = 0x15,
  size_fix~ : Int32 = 0,
) -> Bytes {
  let body = Bytes::from_array([
      oti.to_byte(),
      stype.to_byte(),
      0x00,
      0x00,
      0x00,
    ]) +
    b"\x00\x01\x00\x00" +
    b"\x00\x00\x80\x00" +
    subs
  // size_fix：声明长度人为加减（父级嵌套长度错位用）
  let declared = body.length() + size_fix
  Bytes::from_array([4, declared.to_byte()]) + body
}

///|
/// esds 盒（含盒头）：version 0 + ES(3)[ES_ID + flags 0 + 子描述符序列]
fn m2a_esds(children : Bytes, es_size_fix~ : Int32 = 0) -> Bytes {
  let es_body = b"\x00\x01\x00" + children
  let declared = es_body.length() + es_size_fix
  box(
    "esds",
    b"\x00\x00\x00\x00" + Bytes::from_array([3, declared.to_byte()]) + es_body,
  )
}

///|
async test "mp4_audio_id2 首败复现 · 同一个 esds 里重复 DecoderConfig（Y 把第一份的 oti 残留带出）：0x6B 后接 0x40 / 0x40 后接 0x6B / 重复 0x6B → 都必须保旧 aac（结构无效 = 证据不足，不是明确声明）；两个独立 esds（0x6B + 0x6B）→ esds 坏 → aac（与同一 esds 内重复区分）" {
  let mixed1 = probe_bytes(
    a4_file(
      a4_entry(
        0,
        0,
        m2a_esds(m2a_dc(0x6B) + m2a_dc(0x40, subs=desc(5, asc_lc(3, 2)))),
      ),
    ),
  )
  assert_eq(mi_audio(mixed1).0, "aac", msg="0x6B 后接 0x40")
  let mixed2 = probe_bytes(
    a4_file(
      a4_entry(
        0,
        0,
        m2a_esds(m2a_dc(0x40, subs=desc(5, asc_lc(3, 2))) + m2a_dc(0x6B)),
      ),
    ),
  )
  assert_eq(mi_audio(mixed2).0, "aac", msg="0x40 后接 0x6B")
  let dup = probe_bytes(
    a4_file(a4_entry(0, 0, m2a_esds(m2a_dc(0x6B) + m2a_dc(0x6B)))),
  )
  assert_eq(mi_audio(dup).0, "aac", msg="重复 0x6B")
  // 两个独立 esds 盒：Y 既有口径（第二张不论异同 → esds 坏 → 不借）→ aac
  let twoBoxes = probe_bytes(
    a4_file(
      a4_entry(
        0,
        0,
        ai_esds(0x6B, dsi=asc_lc(3, 2)) + ai_esds(0x6B, dsi=asc_lc(3, 2)),
      ),
    ),
  )
  assert_eq(mi_audio(twoBoxes).0, "aac", msg="两个 esds")
}

///|
async test "mp4_audio_id2 首败复现 · DecoderConfig 之后结构坏掉（Y 已把 oti 残留带出）：0xA5 后接破损描述符（tag 7 声明长度越过 ES 尾）/ 尾 1 字节残段 / 第二个 DecoderConfig 声明长度 12（< 13）→ 都必须保旧 aac" {
  let badAfter = probe_bytes(
    a4_file(
      a4_entry(
        0,
        0,
        m2a_esds(m2a_dc(0xA5) + Bytes::from_array([7, 0x40]) + zeros(4)),
      ),
    ),
  )
  assert_eq(mi_audio(badAfter).0, "aac", msg="0xA5 后接破损描述符")
  let tail1 = probe_bytes(
    a4_file(a4_entry(0, 0, m2a_esds(m2a_dc(0xA5) + b"\x00"))),
  )
  assert_eq(mi_audio(tail1).0, "aac", msg="尾 1 字节")
  let shortDc = probe_bytes(
    a4_file(
      a4_entry(
        0,
        0,
        m2a_esds(m2a_dc(0x6B) + Bytes::from_array([4, 12]) + zeros(12)),
      ),
    ),
  )
  assert_eq(mi_audio(shortDc).0, "aac", msg="第二个 DecoderConfig 声明 12")
}

///|
async test "mp4_audio_id2 首败复现 · 父级嵌套长度错位 / 重复 DSI：DecoderConfig 声明比内容少 1（子描述符越出 DC 声明）→ aac；ES 声明比内容多 1 → aac；0x6B 的 DecoderConfig 里两份 DSI → aac；0x6B 的 DecoderConfig 声明只到 DSI 头（DSI 截断）→ aac" {
  // DC 声明少 1：DSI 的最后 1 字节落到 DC 声明外 → 子描述符头解析越过 e2 → None；Y 在此之前已写 oti
  let dcShort = probe_bytes(
    a4_file(
      a4_entry(
        0,
        0,
        m2a_esds(m2a_dc(0x6B, subs=desc(5, asc_lc(3, 2)), size_fix=-1)),
      ),
    ),
  )
  assert_eq(mi_audio(dcShort).0, "aac", msg="DC 声明少 1")
  let esLong = probe_bytes(
    a4_file(a4_entry(0, 0, m2a_esds(m2a_dc(0x6B), es_size_fix=1))),
  )
  assert_eq(mi_audio(esLong).0, "aac", msg="ES 声明多 1")
  let dupDsi = probe_bytes(
    a4_file(
      a4_entry(
        0,
        0,
        m2a_esds(m2a_dc(0x6B, subs=desc(5, b"\x11\x90") + desc(5, b"\x12\x08"))),
      ),
    ),
  )
  assert_eq(mi_audio(dupDsi).0, "aac", msg="重复 DSI")
  let dsiCut = probe_bytes(
    a4_file(
      a4_entry(
        0,
        0,
        m2a_esds(
          m2a_dc(0x6B, subs=Bytes::from_array([5, 4, 0x11])) + b"\x90\x00",
        ),
      ),
    ),
  )
  assert_eq(mi_audio(dsiCut).0, "aac", msg="DSI 截断")
}

///|
async test "mp4_audio_id2 不误伤 · 单个完整非 AAC 有 / 无 DSI 仍压掉 aac；合法无关描述符（SLConfigDescriptor tag 6，1 字节）在前 / 在后 → 仍压掉；合法 AAC（0x40 + DSI）在无关描述符前后 → 仍 aac 48000/2；SBR AOT → 仍 aac 不补参数" {
  let withDsi = probe_bytes(
    a4_file(a4_entry(0, 0, m2a_esds(m2a_dc(0x6B, subs=desc(5, asc_lc(3, 2)))))),
  )
  assert_eq(mi_audio(withDsi), ("none", "mp4a", "none", "none", "none"))
  let noDsi = probe_bytes(a4_file(a4_entry(0, 0, m2a_esds(m2a_dc(0x6B)))))
  assert_eq(mi_audio(noDsi).0, "none")
  let slc = desc(6, b"\x02")
  let slcBefore = probe_bytes(
    a4_file(a4_entry(0, 0, m2a_esds(slc + m2a_dc(0x69)))),
  )
  assert_eq(mi_audio(slcBefore).0, "none", msg="无关描述符在前")
  let slcAfter = probe_bytes(
    a4_file(a4_entry(0, 0, m2a_esds(m2a_dc(0xA5) + slc))),
  )
  assert_eq(mi_audio(slcAfter).0, "none", msg="无关描述符在后")
  let aacOk = probe_bytes(
    a4_file(
      a4_entry(
        0,
        0,
        m2a_esds(slc + m2a_dc(0x40, subs=desc(5, asc_lc(3, 2))) + slc),
      ),
    ),
  )
  assert_eq(mi_audio(aacOk), ("aac", "mp4a-40-2", "48000", "2", "none"))
  let sbr = probe_bytes(
    a4_file(
      a4_entry(0, 0, m2a_esds(m2a_dc(0x40, subs=desc(5, asc_lc_ext(5, 3, 2))))),
    ),
  )
  assert_eq(mi_audio(sbr), ("aac", "mp4a", "none", "none", "none"))
  let j = withDsi.to_json_string(indent=0)
  assert_true(
    j.contains("\"codec\":null") && j.contains("\"codec_id\":\"mp4a\""),
    msg=j,
  )
}

///|
async test "mp4_audio_id2 邻轨与读量侧：#1 合法 AAC（0x40）+ #2 同一 esds 里 0x6B 后接破损（残留场景）→ #1 aac 48000/2、#2 保旧 aac；#2 换成单个完整 0x6B → #2 none；短读截在 stsd 之前 → 两轨全空（既有口径）" {
  let r = probe_bytes(
    mi_two_audio(
      m2a_esds(m2a_dc(0x40, subs=desc(5, asc_lc(3, 2)))),
      m2a_esds(m2a_dc(0x6B) + b"\x00"),
    ),
  )
  assert_eq(r.tracks.length(), 2)
  assert_eq(mi_audio(r, i=0), ("aac", "mp4a-40-2", "48000", "2", "none"))
  assert_eq(mi_audio(r, i=1), ("aac", "mp4a", "none", "none", "none"))
  let r2 = probe_bytes(
    mi_two_audio(
      m2a_esds(m2a_dc(0x40, subs=desc(5, asc_lc(3, 2)))),
      m2a_esds(m2a_dc(0x6B)),
    ),
  )
  assert_eq(mi_audio(r2, i=1), ("none", "mp4a", "none", "none", "none"))
  let data = a4_file(a4_entry(0, 0, m2a_esds(m2a_dc(0x6B) + b"\x00")))
  let (body_at, _) = sio_moov_span(data)
  let stsd_at = sio_find(data, b"stsd") - 4L
  let cap = (stsd_at - body_at).to_int()
  let rd = sio_reader(data, cap~)
  let r3 = @moodiainfo.probe(rd)
  sio_check_cut(rd, "AID2_CUT_before_stsd", body_at, cap)
  assert_eq(r3.tracks.length(), 1)
  assert_eq(mi_audio(r3), ("none", "none", "none", "none", "none"))
}

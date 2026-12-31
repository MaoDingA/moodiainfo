///|
// dir_test.mbt — 目录类格式识别与元数据摘要的黑盒测试：只走 @dir 公开 API，纯内存、零磁盘写，四目标全跑。
// 期望值先手算写定再跑。

///|
fn dt_split(text : String, sep : String) -> Array[String] {
  let out : Array[String] = []
  for part in text.split(sep) {
    out.push(part.to_owned())
  }
  out
}

///|
fn dt_roles(detect : @dir.DirDetect) -> Array[String] {
  let out : Array[String] = []
  for m in detect.markers {
    out.push(m.role + ":" + m.path)
  }
  out
}

///|
test "dt1 normalize_path：分隔符 / 空段 / `.` 归一化并保留大小写；绝对路径 / 盘符 / `..` / 空 / 超长 / 段数超限 → None" {
  assert_eq(@dir.normalize_path("BDMV\\index.bdmv"), Some("BDMV/index.bdmv"))
  assert_eq(@dir.normalize_path("./a//b/./c"), Some("a/b/c"))
  assert_eq(@dir.normalize_path("MovieObject.bdmv"), Some("MovieObject.bdmv"))
  assert_eq(@dir.normalize_path(""), None)
  assert_eq(@dir.normalize_path("."), None)
  assert_eq(@dir.normalize_path(".."), None)
  assert_eq(@dir.normalize_path("a/../b"), None)
  assert_eq(@dir.normalize_path("/BDMV/index.bdmv"), None)
  assert_eq(@dir.normalize_path("C:\\BDMV\\index.bdmv"), None)
  assert_eq(@dir.normalize_path("c:/x"), None)
  // 65 段 → None；64 段照给
  let mut long65 = ""
  let mut long64 = ""
  for _i in 0..<64 {
    long65 = long65 + "a/"
  }
  for _i in 0..<63 {
    long64 = long64 + "a/"
  }
  long65 = long65 + "a"
  long64 = long64 + "a"
  assert_eq(dt_split(long65, "/").length(), 65)
  assert_eq(dt_split(long64, "/").length(), 64)
  assert_eq(@dir.normalize_path(long65), None)
  assert_eq(@dir.normalize_path(long64) is Some(_), true)
  // 4097 字符 → None
  let mut huge = ""
  for _i in 0..<4097 {
    huge = huge + "x"
  }
  assert_eq(@dir.normalize_path(huge), None)
}

///|
test "dt2 BDMV：混合大小写 + 反斜杠 + 包根前缀 → Confirmed、根 DISC1/、五类角色；只凑齐 mpls → Candidate；穿越路径记入 rejected" {
  let d = @dir.detect_package([
    "DISC1\\bdmv\\INDEX.BDMV", "DISC1/BDMV/MovieObject.bdmv", "DISC1/bdmv/PLAYLIST/00001.mpls",
    "DISC1/BDMV/PLAYLIST/00002.MPLS", "DISC1/BDMV/CLIPINF/00001.clpi", "DISC1/BDMV/STREAM/00001.m2ts",
    "DISC1/BDMV/STREAM/00002.m2ts", "DISC1/BDMV/PLAYLIST/sub/x.mpls", // 不是直接子项
     "DISC1/BDMV/index.bdmv.bak", // 名字不符
     "../evil/index.bdmv", "/abs/BDMV/index.bdmv",
  ])
  assert_eq(d.kind, @dir.DirKind::Bdmv)
  assert_eq(d.confidence, @dir.DirConfidence::Confirmed)
  assert_eq(d.root, "DISC1/")
  assert_eq(d.markers_total, 7)
  assert_eq(dt_roles(d), [
    "index:DISC1/bdmv/INDEX.BDMV", "movie_object:DISC1/BDMV/MovieObject.bdmv", "playlist:DISC1/bdmv/PLAYLIST/00001.mpls",
    "playlist:DISC1/BDMV/PLAYLIST/00002.MPLS", "clip_info:DISC1/BDMV/CLIPINF/00001.clpi",
    "stream:DISC1/BDMV/STREAM/00001.m2ts", "stream:DISC1/BDMV/STREAM/00002.m2ts",
  ])
  assert_eq(d.rejected_total, 2)
  assert_eq(d.rejected_paths, ["../evil/index.bdmv", "/abs/BDMV/index.bdmv"])
  // 只有 mpls → Candidate
  let c = @dir.detect_package(["X/bdmv/playlist/1.mpls"])
  assert_eq(c.kind, @dir.DirKind::Bdmv)
  assert_eq(c.confidence, @dir.DirConfidence::Candidate)
  assert_eq(c.root, "X/")
  // 同根之外的 BDMV 目录不计
  let two = @dir.detect_package([
    "A/bdmv/index.bdmv", "B/bdmv/index.bdmv", "B/bdmv/stream/1.m2ts",
  ])
  assert_eq(two.root, "A/")
  assert_eq(two.markers_total, 1)
  // 列表根就是包根
  let r0 = @dir.detect_package(["BDMV/index.bdmv"])
  assert_eq(r0.root, "")
}

///|
test "dt3 DVD-Video：VIDEO_TS.IFO 定 Confirmed 与根；VTS_XX_0.IFO / VTS_XX_Y.VOB / VIDEO_TS.VOB 角色；vts_00_0.ifo（标题集 0）与 .BUP 不算；只 VOB → Candidate" {
  let d = @dir.detect_package([
    "DISC/VIDEO_TS/VIDEO_TS.IFO", "disc/video_ts/video_ts.vob", "DISC/VIDEO_TS/VTS_01_0.IFO",
    "DISC/VIDEO_TS/VTS_01_1.VOB", "DISC/VIDEO_TS/vts_99_9.vob", "DISC/VIDEO_TS/VTS_00_0.IFO",
    "DISC/VIDEO_TS/VTS_01_0.BUP", "DISC/VIDEO_TS/VTS_1_0.IFO",
  ])
  assert_eq(d.kind, @dir.DirKind::DvdVideo)
  assert_eq(d.confidence, @dir.DirConfidence::Confirmed)
  assert_eq(d.root, "DISC/")
  assert_eq(d.markers_total, 5)
  assert_eq(dt_roles(d), [
    "vmg_ifo:DISC/VIDEO_TS/VIDEO_TS.IFO", "vmg_vob:disc/video_ts/video_ts.vob", "vts_ifo:DISC/VIDEO_TS/VTS_01_0.IFO",
    "vob:DISC/VIDEO_TS/VTS_01_1.VOB", "vob:DISC/VIDEO_TS/vts_99_9.vob",
  ])
  let c = @dir.detect_package(["D/VIDEO_TS/VTS_01_1.VOB"])
  assert_eq(c.confidence, @dir.DirConfidence::Candidate)
}

///|
test "dt4 P2：CLIP XML + VIDEO MXF → Confirmed、根 CONTENTS 的上一级；只 CLIP XML → Candidate；AUDIO MXF 也算本质；子目录里的 XML 不算" {
  let d = @dir.detect_package([
    "CARD/CONTENTS/CLIP/0001AB.XML", "card/contents/video/0001AB.MXF", "CARD/CONTENTS/AUDIO/0001AB.MXF",
    "CARD/CONTENTS/CLIP/sub/x.XML", "CARD/CONTENTS/ICON/0001AB.BMP",
  ])
  assert_eq(d.kind, @dir.DirKind::P2)
  assert_eq(d.confidence, @dir.DirConfidence::Confirmed)
  assert_eq(d.root, "CARD/")
  assert_eq(dt_roles(d), [
    "clip_xml:CARD/CONTENTS/CLIP/0001AB.XML", "essence:card/contents/video/0001AB.MXF",
    "essence:CARD/CONTENTS/AUDIO/0001AB.MXF",
  ])
  let c = @dir.detect_package(["C/CONTENTS/CLIP/0001AB.XML"])
  assert_eq(c.kind, @dir.DirKind::P2)
  assert_eq(c.confidence, @dir.DirConfidence::Candidate)
  let a = @dir.detect_package(["C/CONTENTS/AUDIO/A.MXF"])
  assert_eq(a.confidence, @dir.DirConfidence::Candidate)
}

///|
test "dt5 XDCAM：MEDIAPRO.XML 在列表根 / XDROOT/ / General/Sony/PRO/ → Confirmed 且根为所在目录；只 Clip XML → Candidate；大小写无关" {
  let a = @dir.detect_package(["MEDIAPRO.XML", "Clip/0001.XML"])
  assert_eq(a.kind, @dir.DirKind::Xdcam)
  assert_eq(a.confidence, @dir.DirConfidence::Confirmed)
  assert_eq(a.root, "")
  assert_eq(dt_roles(a), ["mediapro:MEDIAPRO.XML", "clip_xml:Clip/0001.XML"])
  let b = @dir.detect_package(["PRO\\xdroot\\mediapro.xml"])
  assert_eq(b.root, "PRO/xdroot/")
  let c = @dir.detect_package(["DISC/General/Sony/PRO/MEDIAPRO.XML"])
  // General/Sony/PRO 布局的包根 = General 的上一级
  assert_eq(c.root, "DISC/")
  let d = @dir.detect_package(["Clip/0001.XML"])
  assert_eq(d.kind, @dir.DirKind::Xdcam)
  assert_eq(d.confidence, @dir.DirConfidence::Candidate)
  let e = @dir.detect_package(["XDROOT/General/x.xml"])
  assert_eq(e.kind, @dir.DirKind::Unknown)
}

///|
test "dt6 优先级与兜底：Confirmed 优先于 Candidate；两者都 Confirmed 按 BDMV → DVD → P2 → XDCAM；无关路径 → Unknown 且无标志" {
  let mixed = @dir.detect_package(["A/bdmv/index.bdmv", "B/CONTENTS/CLIP/1.XML"])
  assert_eq(mixed.kind, @dir.DirKind::Bdmv)
  let both = @dir.detect_package([
    "B/VIDEO_TS/VIDEO_TS.IFO", "A/bdmv/index.bdmv", "MEDIAPRO.XML",
  ])
  assert_eq(both.kind, @dir.DirKind::Bdmv)
  let none = @dir.detect_package(["readme.txt", "a/b/c.m2ts", "index.bdmv"])
  assert_eq(none.kind, @dir.DirKind::Unknown)
  assert_eq(none.markers_total, 0)
  assert_eq(none.root, "")
  assert_eq(@dir.detect_package([]).kind, @dir.DirKind::Unknown)
}

///|
test "dt7 BDMV 头：INDX0100（AppInfo length 32 → Indexes length 可定位）、length 非 32 → 不定位；MPLS0200 的 PlayItem 数与 PlayListMark 数、标记段越界 → None；HDMV0300 → CLPI；坏魔数 / 版本非数字 / 截断 → None" {
  // INDX：@8 AppInfoBDMV length = 32、@16 Indexes length = 1024
  let indx = b"INDX0100" +
    b"\x00\x00\x00\x20" +
    b"\x00\x00\x00\x00" +
    b"\x00\x00\x04\x00"
  let h = @dir.parse_bdmv_header(indx).unwrap()
  assert_eq(h.format, "INDX")
  assert_eq(h.version, "0100")
  assert_eq(h.section_length, Some(32L))
  assert_eq(h.indexes_length, Some(1024L))
  assert_true(h.play_item_count is None && h.mark_count is None)
  // AppInfo length 不是 32 → indexes_length None，其它照给
  let bad_len = b"INDX0200" +
    b"\x00\x00\x00\x1F" +
    b"\x00\x00\x00\x00" +
    b"\x00\x00\x04\x00"
  let h2 = @dir.parse_bdmv_header(bad_len).unwrap()
  assert_eq(h2.version, "0200")
  assert_eq(h2.section_length, Some(31L))
  assert_true(h2.indexes_length is None)
  // 只读 12 字节：Indexes length 越界 → None
  let short = @dir.parse_bdmv_header(
    b"INDX0300\x00\x00\x00\x20\x00\x00\x00\x00",
  ).unwrap()
  assert_eq(short.version, "0300")
  assert_eq(short.section_length, Some(32L))
  assert_true(short.indexes_length is None)
  // MPLS：PlayList length 10（@8）、PlayItem 数 3（@14）；PlayListMark 段 @18：length 0x22、保留、标记数 2
  // PlayList 段：length 10 = 保留 2 + PlayItem 数 2 + SubPath 数 2 + 预留 4；PlayListMark 段从 @18 起
  let mpls = b"MPLS0200" +
    b"\x00\x00\x00\x0A" +
    b"\x00\x00" +
    b"\x00\x03" +
    b"\x00\x00" +
    b"\x00\x00\x00\x22" +
    b"\x00\x00" +
    b"\x00\x02"
  let m = @dir.parse_bdmv_header(mpls).unwrap()
  assert_eq(m.format, "MPLS")
  assert_eq(m.section_length, Some(10L))
  assert_eq(m.play_item_count, Some(3))
  assert_eq(m.mark_count, Some(2))
  // 标记段不完整（文件在 @18 + 4 处结束）→ mark_count None，PlayItem 数照给
  // 文件在标记段的保留字段之后结束（24 字节）：标记数越界 → None
  let m_trunc = b"MPLS0100\x00\x00\x00\x0A\x00\x00\x00\x03\x00\x00\x00\x00\x00\x22\x00\x00"
  let mt = @dir.parse_bdmv_header(m_trunc).unwrap()
  assert_eq(mt.play_item_count, Some(3))
  assert_true(mt.mark_count is None)
  // PlayList length < 10 → mark_count None
  let m_small = b"MPLS0100\x00\x00\x00\x02\x00\x00\x00\x03\x00\x00\x00\x22\x00\x00\x00\x02"
  assert_true(@dir.parse_bdmv_header(m_small).unwrap().mark_count is None)
  // CLPI
  let clpi = @dir.parse_bdmv_header(b"HDMV0300\x00\x00\x01\x00").unwrap()
  assert_eq(clpi.format, "CLPI")
  assert_eq(clpi.version, "0300")
  assert_eq(clpi.section_length, Some(256L))
  // 反例
  assert_true(
    @dir.parse_bdmv_header(
      b"INDX01X0\x00\x00\x00\x20\x00\x00\x00\x00\x00\x00\x04\x00",
    )
    is None,
  )
  assert_true(
    @dir.parse_bdmv_header(
      b"XXXX0100\x00\x00\x00\x20\x00\x00\x00\x00\x00\x00\x04\x00",
    )
    is None,
  )
  assert_true(@dir.parse_bdmv_header(b"INDX0100") is None)
  assert_true(@dir.parse_bdmv_header(b"") is None)
}

///|
test "dt8 DVD IFO 头：VMG 版本 1.0 + 标题集数 3；长度 0x3F → 标题集数 None；VTS 无标题集数；坏魔数 / 非 BCD 版本 / 不足 12 字节 → None" {
  let vmg = Bytes::makei(0x40, fn(i) {
    if i < 12 {
      b"DVDVIDEO-VMG"[i]
    } else if i == 0x20 {
      0x01
    } else if i == 0x21 {
      0x00
    } else if i == 0x3E {
      0x00
    } else if i == 0x3F {
      0x03
    } else {
      0x00
    }
  })
  let h = @dir.parse_dvd_ifo_header(vmg).unwrap()
  assert_eq(h.format, "VMG")
  assert_eq(h.version, Some("1.0"))
  assert_eq(h.title_set_count, Some(3))
  // 版本 1.1
  let v11 = Bytes::makei(0x40, fn(i) {
    if i < 12 {
      b"DVDVIDEO-VMG"[i]
    } else if i == 0x20 {
      0x01
    } else if i == 0x21 {
      0x01
    } else {
      0x00
    }
  })
  assert_eq(@dir.parse_dvd_ifo_header(v11).unwrap().version, Some("1.1"))
  // 次版本 0x10 是两位 BCD「10」
  let v110 = Bytes::makei(0x40, fn(i) {
    if i < 12 {
      b"DVDVIDEO-VMG"[i]
    } else if i == 0x21 {
      0x10
    } else {
      0x00
    }
  })
  assert_eq(@dir.parse_dvd_ifo_header(v110).unwrap().version, Some("0.10"))
  // 0x3F 字节 → 标题集数越界 → None，版本照给
  let cut = Bytes::makei(0x3F, fn(i) {
    if i < 12 {
      b"DVDVIDEO-VMG"[i]
    } else if i == 0x20 {
      0x01
    } else {
      0x00
    }
  })
  let hc = @dir.parse_dvd_ifo_header(cut).unwrap()
  assert_eq(hc.version, Some("1.0"))
  assert_true(hc.title_set_count is None)
  // VTS：没有标题集数
  let vts = Bytes::makei(0x40, fn(i) {
    if i < 12 {
      b"DVDVIDEO-VTS"[i]
    } else if i == 0x20 {
      0x01
    } else {
      0x00
    }
  })
  let hv = @dir.parse_dvd_ifo_header(vts).unwrap()
  assert_eq(hv.format, "VTS")
  assert_true(hv.title_set_count is None)
  // 非 BCD 版本（0x1A）→ version None，其它照给
  let bad_ver = Bytes::makei(0x40, fn(i) {
    if i < 12 {
      b"DVDVIDEO-VTS"[i]
    } else if i == 0x20 {
      0x1A
    } else {
      0x00
    }
  })
  assert_true(@dir.parse_dvd_ifo_header(bad_ver).unwrap().version is None)
  // 反例
  assert_true(
    @dir.parse_dvd_ifo_header(b"DVDVIDEO-XXX\x00\x00\x00\x00") is None,
  )
  assert_true(@dir.parse_dvd_ifo_header(b"") is None)
  // 恰 12 字节：魔数可读 → 头给出、字段全 None；11 字节 → None
  let bare12 = @dir.parse_dvd_ifo_header(b"DVDVIDEO-VMG").unwrap()
  assert_true(bare12.version is None && bare12.title_set_count is None)
  assert_true(@dir.parse_dvd_ifo_header(b"DVDVIDEO-VM") is None)
}

///|
test "dt9 XML：声明 / 注释 / DOCTYPE 含内部子集 / CDATA / 命名空间 / 三种属性引号 / 实体 / 自闭合 / 嵌套深度；闭合名不符 → mismatch；未闭合 → truncated；深度 / 节点 / 字节上限各有停因；非法 UTF-8 / 空 → None" {
  let doc = @utf8.encode(
    "<?xml version=\"1.0\" encoding=\"UTF-8\"?><!-- c --><!DOCTYPE Clip [ <!ENTITY x 'y'> ]>" +
    "<p2:Clip xmlns:p2=\"urn:x\" id='7' flag=bare>" +
    "<ClipName>0001AB</ClipName>" +
    "<Duration>2500</Duration>" +
    "<Video><Format>MPEG2</Format></Video>" +
    "<Note>A &amp; B &lt;tag&gt; &quot;q&quot; &apos;a&apos; &#65;&#x42; &unknown; &raw</Note>" +
    "<Empty/><![CDATA[ raw <text> ]]>" +
    "</p2:Clip>",
  )
  let x = @dir.parse_xml(doc).unwrap()
  assert_eq(x.truncated, false)
  assert_true(x.stop_reason is None)
  assert_eq(x.elements.length(), 7)
  assert_eq((x.elements[0].name, x.elements[0].depth), ("Clip", 0))
  assert_eq(x.elements[0].attrs, [
    ("xmlns:p2", "urn:x"),
    ("id", "7"),
    ("flag", "bare"),
  ])
  assert_eq(x.elements[0].text, "raw <text>") // CDATA 当文本，前后空白 trim
  assert_eq(x.elements[1].name, "ClipName")
  assert_eq(x.elements[1].text, "0001AB")
  assert_eq(x.elements[6].name, "Empty")
  assert_eq(x.elements[6].text, "")
  assert_eq(x.elements[6].depth, 1)
  // 实体：五个预定义 + 数字引用解码；未知实体与裸 & 原样保留
  assert_eq(x.elements[5].text, "A & B <tag> \"q\" 'a' AB &unknown; &raw")
  assert_eq(@dir.xml_first_text(x, "Duration"), Some("2500"))
  assert_eq(@dir.xml_first_text(x, "Missing"), None)
  assert_eq(@dir.xml_first_attr(x, "Clip", "id"), Some("7"))
  assert_eq(@dir.xml_first_attr(x, "Clip", "nope"), None)
  assert_eq(@dir.xml_first_child_text(x, "Video"), Some("MPEG2"))
  assert_eq(@dir.xml_first_child_text(x, "Note"), None)
  // 闭合名不符
  let bad = @dir.parse_xml(@utf8.encode("<a><b></c></a>")).unwrap()
  assert_eq(bad.stop_reason, Some("mismatch"))
  assert_eq(bad.elements.length(), 2)
  // 未闭合 → truncated
  let open = @dir.parse_xml(@utf8.encode("<a><b>text")).unwrap()
  assert_eq(open.truncated, true)
  assert_eq(open.stop_reason, Some("truncated"))
  assert_eq(open.elements[1].text, "text")
  // 深度上限
  let deep = @dir.parse_xml(@utf8.encode("<a><b><c><d/></c></b></a>"), limits={
    max_bytes: 1048576,
    max_depth: 2,
    max_nodes: 10000,
  }).unwrap()
  assert_eq(deep.stop_reason, Some("max_depth"))
  assert_eq(deep.elements.length(), 2)
  // 节点上限
  let many = @dir.parse_xml(@utf8.encode("<r><a/><b/><c/></r>"), limits={
    max_bytes: 1048576,
    max_depth: 64,
    max_nodes: 2,
  }).unwrap()
  assert_eq(many.stop_reason, Some("max_nodes"))
  assert_eq(many.elements.length(), 2)
  // 字节上限：在元素中间截 → 后续按 truncated
  let cut = @dir.parse_xml(@utf8.encode("<r><a>1234567890</a></r>"), limits={
    max_bytes: 8,
    max_depth: 64,
    max_nodes: 100,
  }).unwrap()
  assert_eq(cut.stop_reason, Some("max_bytes"))
  assert_eq(cut.truncated, true)
  assert_eq(cut.elements.length(), 2) // <r> 与 <a> 都已打开
  // 根之后的尾随非空白 → trailing
  let trail = @dir.parse_xml(@utf8.encode("<r/>junk")).unwrap()
  assert_eq(trail.stop_reason, Some("trailing"))
  // 反例
  assert_true(@dir.parse_xml(b"") is None)
  assert_true(@dir.parse_xml(b"\xFF\xFE<") is None)
  assert_true(@dir.parse_xml(b"<a>\x80</a>") is None)
}

///|
test "dt10 P2 剪辑 XML 与 XDCAM MEDIAPRO.XML：只提存在的标签、缺的留 None、第一个有文本的子元素；容器元素一个都没有 → None；非法 UTF-8 → None" {
  let p2 = @utf8.encode(
    "<?xml version=\"1.0\"?><Clip><ClipName>0001AB</ClipName><Duration>2500</Duration>" +
    "<FrameRate>p25</FrameRate><EditUnit>1msec</EditUnit>" +
    "<Video><Format>MPEG2 50Mbps</Format><Rate>50</Rate></Video><Audio/></Clip>",
  )
  let c = @dir.summarize_p2_clip(p2).unwrap()
  assert_eq(c.clip_name, Some("0001AB"))
  assert_eq(c.duration, Some("2500"))
  assert_eq(c.frame_rate, Some("p25"))
  assert_eq(c.edit_unit, Some("1msec"))
  assert_eq(c.video, Some("MPEG2 50Mbps"))
  assert_true(c.audio is None)
  assert_eq(c.xml_truncated, false)
  // 缺标签 → 全 None（不编造）
  let bare = @dir.summarize_p2_clip(@utf8.encode("<Clip/>")).unwrap()
  assert_true(
    bare.clip_name is None && bare.duration is None && bare.video is None,
  )
  assert_true(@dir.summarize_p2_clip(b"\xFF") is None)
  // XDCAM：两条 Material，第二条没有 Type；非 Material 容器不收
  let mp = @utf8.encode(
    "<MEDIAPRO><AllMedia><Material><ID>0</ID><Path>clip/0001.MXF</Path><Type>HD</Type></Material>" +
    "<Material><ID>1</ID><Path>clip/0002.MXF</Path></Material>" +
    "<Other><Path>ignored</Path></Other></AllMedia></MEDIAPRO>",
  )
  let list = @dir.summarize_xdcam_mediapro(mp).unwrap()
  assert_eq(list.length(), 2)
  assert_eq(list, [
    { index: 0, path: Some("clip/0001.MXF"), kind: Some("HD"), },
    { index: 1, path: Some("clip/0002.MXF"), kind: None, },
  ])
  // 换容器名按 Media 取
  let media_doc = @utf8.encode(
    "<MEDIAPRO><Media><Path>a.mxf</Path><Type>SD</Type></Media></MEDIAPRO>",
  )
  let md = @dir.summarize_xdcam_mediapro(media_doc, container="Media").unwrap()
  assert_eq(md, [{ index: 0, path: Some("a.mxf"), kind: Some("SD"), }])
  assert_true(
    @dir.summarize_xdcam_mediapro(@utf8.encode("<MEDIAPRO/>")) is None,
  )
  assert_true(@dir.summarize_xdcam_mediapro(b"\xFF") is None)
}

///|
test "dt11 summarize_package：按角色取字节解析 BDMV / IFO 头与 P2 剪辑；没给字节 / 为空 / 坏魔数 → skipped；本质文件不要求字节；XDCAM 条目" {
  let paths = [
    "D\\BDMV\\index.bdmv", "D/BDMV/PLAYLIST/1.mpls", "D/BDMV/CLIPINF/1.clpi", "D/BDMV/STREAM/1.m2ts",
    "../escape",
  ]
  let indx = b"INDX0100\x00\x00\x00\x20\x00\x00\x00\x00\x00\x00\x04\x00"
  let mpls = b"MPLS0200\x00\x00\x00\x0A\x00\x00\x00\x03\x00\x00\x00\x00\x00\x22\x00\x00\x00\x02"
  let s = @dir.summarize_package(paths, [
    ("d/bdmv/index.bdmv", indx),
    ("D/BDMV/PLAYLIST/1.MPLS", mpls),
    ("D/BDMV/CLIPINF/1.clpi", b""),
  ])
  assert_eq(s.schema_version, "1.0")
  assert_eq(s.kind, @dir.DirKind::Bdmv)
  assert_eq(s.bdmv_headers.length(), 2)
  assert_eq(s.bdmv_headers[0].0, "D/BDMV/index.bdmv")
  assert_eq(s.bdmv_headers[0].1.indexes_length, Some(1024L))
  assert_eq(s.bdmv_headers[1].1.mark_count, Some(2))
  // clpi 给了空字节 → skipped；没给字节的文件不在此列（本例都给了）
  assert_eq(s.skipped, ["D/BDMV/CLIPINF/1.clpi"])
  assert_eq(s.rejected_total, 1)
  // 坏魔数 → skipped
  let bad = @dir.summarize_package(["D/BDMV/index.bdmv"], [
    ("D/BDMV/index.bdmv", b"NOPE0100"),
  ])
  assert_eq(bad.bdmv_headers.length(), 0)
  assert_eq(bad.skipped, ["D/BDMV/index.bdmv"])
  // 没给字节 → skipped
  let none = @dir.summarize_package(["D/BDMV/index.bdmv"], [])
  assert_eq(none.skipped, ["D/BDMV/index.bdmv"])
  // DVD
  let ifo = Bytes::makei(0x40, fn(i) {
    if i < 12 {
      b"DVDVIDEO-VMG"[i]
    } else if i == 0x20 {
      0x01
    } else if i == 0x3F {
      0x02
    } else {
      0x00
    }
  })
  let dvd = @dir.summarize_package(
    ["D/VIDEO_TS/VIDEO_TS.IFO", "D/VIDEO_TS/VTS_01_1.VOB"],
    [("D/VIDEO_TS/VIDEO_TS.IFO", ifo)],
  )
  assert_eq(dvd.ifo_headers.length(), 1)
  assert_eq(dvd.ifo_headers[0].1.title_set_count, Some(2))
  assert_eq(dvd.skipped, [])
  // P2：两份剪辑 XML 只取第一份；第二份不是 skipped（不读）
  let clip = @utf8.encode(
    "<Clip><ClipName>0001AB</ClipName><Duration>2500</Duration></Clip>",
  )
  let p2 = @dir.summarize_package(
    ["C/CONTENTS/CLIP/A.XML", "C/CONTENTS/CLIP/B.XML", "C/CONTENTS/VIDEO/A.MXF"],
    [("C/CONTENTS/CLIP/A.XML", clip), ("C/CONTENTS/CLIP/B.XML", clip)],
  )
  assert_eq(p2.clip.unwrap().clip_name, Some("0001AB"))
  assert_eq(p2.skipped, [])
  // XDCAM
  let xd = @dir.summarize_package(["XDROOT/MEDIAPRO.XML"], [
    (
      "XDROOT/MEDIAPRO.XML",
      @utf8.encode(
        "<MEDIAPRO><Material><Path>clip/0001.MXF</Path><Type>HD</Type></Material></MEDIAPRO>",
      ),
    ),
  ])
  assert_eq(xd.materials.length(), 1)
  assert_eq(xd.materials[0].path, Some("clip/0001.MXF"))
  assert_eq(xd.materials[0].kind, Some("HD"))
}

///|
test "dt12 渲染：文本首行总览 + 固定顺序每行一项、没有的项不输出；JSON 键序固定、留空为 null、@json.parse 良构；indent=0 紧凑" {
  let indx = b"INDX0100\x00\x00\x00\x20\x00\x00\x00\x00\x00\x00\x04\x00"
  let s = @dir.summarize_package(
    [
      "D/BDMV/index.bdmv", "D/BDMV/STREAM/1.m2ts", "D/BDMV/PLAYLIST/1.mpls", "/abs/x",
    ],
    [("D/BDMV/index.bdmv", indx), ("D/BDMV/PLAYLIST/1.mpls", b"BAD")],
  )
  let text = @dir.package_to_text(s)
  let lines = dt_split(text, "\n")
  assert_eq(
    lines[0],
    "kind=BDMV confidence=Confirmed root=D/ markers=3 rejected=1 schema_version=1.0",
  )
  assert_eq(lines, [
    "kind=BDMV confidence=Confirmed root=D/ markers=3 rejected=1 schema_version=1.0",
    "marker index D/BDMV/index.bdmv", "marker stream D/BDMV/STREAM/1.m2ts", "marker playlist D/BDMV/PLAYLIST/1.mpls",
    "bdmv D/BDMV/index.bdmv INDX version=0100 section_length=32 indexes_length=1024",
    "skipped D/BDMV/PLAYLIST/1.mpls", "rejected /abs/x",
  ])
  // JSON 良构 + 键序 + 留空为 null
  let json_text = @dir.package_to_json_string(s, indent=0)
  assert_true(
    json_text.has_prefix(
      "{\"schema_version\":\"1.0\",\"kind\":\"BDMV\",\"root\":\"D/\",",
    ),
  ) // indent=0 时 stringify 的紧凑形式
  let parsed = @json.parse(json_text)
  guard parsed is Object(obj) else { fail("不是 JSON 对象") }
  assert_eq(obj["kind"], @json.Json::string("BDMV"))
  assert_eq(obj["confidence"], @json.Json::string("Confirmed"))
  assert_eq(obj["markers_total"], @json.Json::number(3.0))
  guard obj["bdmv"] is Array(bdmv) else { fail("bdmv 不是数组") }
  assert_eq(bdmv.length(), 1)
  guard bdmv[0] is Object(h) else { fail("bdmv[0] 不是对象") }
  assert_eq(h["format"], @json.Json::string("INDX"))
  assert_eq(h["play_item_count"], @json.Json::null())
  assert_eq(obj["clip"], @json.Json::null())
  // 紧凑形式无换行
  assert_false(json_text.contains("\n"))
  // 带缩进时多行
  assert_true(@dir.package_to_json_string(s).contains("\n"))
}

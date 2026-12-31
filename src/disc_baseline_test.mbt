///|
// disc_recognition1 · BDMV 入口文件 / DVD-Video IFO 单文件识别 + 目录识别（内存、黑盒）。
// 字节依据见 验证记录/20_sources.md + 60/61/64 日志（MediaInfoLib File_Bdmv.cpp L55–58 / L541–560 / L556–572 / L591–605；
// File_Dvdv.cpp L417–437 / L464–492；File_Dvdv.h L121–122）。
// 旧行为基线（30 日志）：接入前这些头全 Unknown；接入后翻红（36）。
// 规范校核：魔数占位不足——原「正例」降为反例，有据完整头接替。
// 偏移（21:1x 再校核）：INDX/MOBJ 第 0 对象固定 @40（Types[0x28]=0 预置），@8 起 8 项 = 第 1–8 对象地址（0 = 无）；
// 对象尾 = p + 4 + length；AppInfoBDMV 体 34 → 尾 78；间隙允许。VMG 从 @12 逐字段：LastSector @12、IFO_Last @28、Version @32、
// Menu @192、TT_SRPT @196、PGCI_UT @200、PTL @204、ATRT @208。LastSector 是集合末（含 BUP），不用 IFO 长度限制。

///|
/// **反例（原正例，降级）**：INDX + version + 偏移表只 @8=0x28（把预置第 0 对象地址误填到第 1 槽）、无对象、EOF=40。
let dr_indx_placeholder : Bytes = b"\x49\x4E\x44\x58\x30\x31\x00\x00\x00\x00\x00\x28\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00"

///|
/// **反例（原正例，降级）**：MOBJ 同形占位。
let dr_mobj_placeholder : Bytes = b"\x4D\x4F\x42\x4A\x30\x32\x00\x00\x00\x00\x00\x28\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00"

///|
/// **反例（原正例，降级）**：DVDVIDEO-VMG + 整扇全零（Version 0、无指针）。
let dr_vmg_placeholder : Bytes = b"DVDVIDEO-VMG" +
  Bytes::make(2048 - 12, b'\x00')

///|
/// **反例（原正例，降级）**：DVDVIDEO-VTS + 整扇全零（Version 0）。
let dr_vts_placeholder : Bytes = b"DVDVIDEO-VTS" +
  Bytes::make(2048 - 12, b'\x00')

///|
/// BDMV .mpls 头：`MPLS` + version `01` `00` + 到 12 字节（MPLS 只核 8 字节 type + version，结构深究不在本单——**明示**）
let dr_mpls : Bytes = b"\x4D\x50\x4C\x53\x30\x31\x00\x00\x00\x00\x00\x01"

///|
/// BDMV .clpi 头：type_indicator 是 ASCII `HDMV` + version `01` `00`（同 MPLS，只核 8 字节）
let dr_clpi : Bytes = b"\x48\x44\x4D\x56\x30\x31\x00\x00\x00\x00\x00\x01"

///|
/// **有据 INDX**（MediaInfo L556–605）：type INDX + version "01"；偏移表 @8 起 8 项 = 第 1–8 对象地址：
/// 第 1 对象（Indexes）@78、其余 0；第 0 对象 AppInfoBDMV 固定 @40：length 34（@40）→ 体 reserved 2 + user_data 32 → 尾 78；
/// Indexes @78：length 8（@78）、FirstPlayback object_type（bit7–6 of @82）= 1 → 尾 90。
fn dr_indx_full() -> Bytes {
  let b : FixedArray[Byte] = FixedArray::makei(90, fn(_i) { b'\x00' })
  b[0] = b'I'
  b[1] = b'N'
  b[2] = b'D'
  b[3] = b'X'
  b[4] = b'0'
  b[5] = b'1'
  // 偏移表第 1 槽（@8）= 78（第 1 对象地址）；@12..40 第 2–8 槽 = 0
  b[11] = 78
  // 第 0 对象 @40：length 34
  b[43] = 34
  // 第 1 对象 @78：length 8；@82 FirstPlayback object_type = 01（bit 7–6）
  b[81] = 8
  b[82] = 0x40
  Bytes::from_array(b)
}

///|
/// **有据 MOBJ**（L603：第 0 = MovieObjects）：第 0 对象 @40 length 8；第 1 对象（ExtensionData）@52 length 8 → 尾 64。
fn dr_mobj_full() -> Bytes {
  let b : FixedArray[Byte] = FixedArray::makei(64, fn(_i) { b'\x00' })
  b[0] = b'M'
  b[1] = b'O'
  b[2] = b'B'
  b[3] = b'J'
  b[4] = b'0'
  b[5] = b'2'
  b[11] = 52
  b[43] = 8
  b[55] = 8
  Bytes::from_array(b)
}

///|
/// **有据 VMG 首扇区**（File_Dvdv.cpp L464–492）：`DVDVIDEO-VMG`；LastSector @12 = 12（VMG 集合 13 扇区，含 BUP）；
/// IFO_LastSector @28 = 12；Version @32 = 0x0001；Category @34；Menu @192 = 0；TT_SRPT @196 = 1；PGCI_UT @200 = 2。
/// IFO 自身 13 扇区（size 26624）时 (12+1)×2048 = 26624 ≤ size ✓。
fn dr_vmg_full() -> Bytes {
  let b : FixedArray[Byte] = FixedArray::makei(2048, fn(_i) { b'\x00' })
  let id = b"DVDVIDEO-VMG"
  for i in 0..<12 {
    b[i] = id[i]
  }
  b[15] = 12
  b[31] = 12
  b[33] = 1
  b[199] = 1
  b[203] = 2
  Bytes::from_array(b)
}

///|
/// **有据 VTS 首扇区**：`DVDVIDEO-VTS` + Version @32 = 0x0001（VTS 内部字段本单不读——明示）
fn dr_vts_full() -> Bytes {
  let b : FixedArray[Byte] = FixedArray::makei(2048, fn(_i) { b'\x00' })
  let id = b"DVDVIDEO-VTS"
  for i in 0..<12 {
    b[i] = id[i]
  }
  b[33] = 1
  Bytes::from_array(b)
}

///|
async fn dr_probe(data : Bytes) -> @moodiainfo.Report {
  @moodiainfo.probe(@moodiainfo.memory_reader(data))
}

///|
fn dr_cand(
  path : String,
  head : Bytes,
  size~ : Int64 = -1L,
  is_link~ : Bool = false,
) -> @moodiainfo.DiscCandidate {
  {
    path,
    head,
    size: if size < 0L {
      head.length().to_int64()
    } else {
      size
    },
    is_link,
  }
}

///|
test "单文件·BDMV 四种入口头 → Bdmv；label \"BDMV\"；版本 01/02/03 认、04 拒；INDX/MOBJ 截一字节拒、MPLS/CLPI 8 字节认；错签名 / 小写拒" {
  assert_eq(@moodiainfo.sniff(dr_indx_full()), @moodiainfo.Container::Bdmv)
  assert_eq(@moodiainfo.sniff(dr_indx_full()).label(), "BDMV")
  assert_eq(@moodiainfo.sniff(dr_mobj_full()), @moodiainfo.Container::Bdmv)
  assert_eq(@moodiainfo.sniff(dr_mpls), @moodiainfo.Container::Bdmv)
  assert_eq(@moodiainfo.sniff(dr_clpi), @moodiainfo.Container::Bdmv)
  // 版本 03（UHD）认、04 拒
  let v3 = Bytes::makei(90, fn(i) {
    if i == 5 {
      b'\x33'
    } else {
      dr_indx_full()[i]
    }
  })
  assert_eq(@moodiainfo.sniff(v3), @moodiainfo.Container::Bdmv)
  let v4 = Bytes::makei(90, fn(i) {
    if i == 5 {
      b'\x34'
    } else {
      dr_indx_full()[i]
    }
  })
  assert_eq(@moodiainfo.sniff(v4), @moodiainfo.Container::Unknown)
  // INDX 截一字节（89：第 1 对象 length 字段缺尾）→ 拒；只到 44（第 0 对象 length 可见、尾 78 ≤ 44? 否）→ 拒
  assert_eq(
    @moodiainfo.sniff(dr_indx_full()[0:89].to_owned()),
    @moodiainfo.Container::Unknown,
  )
  // MPLS / CLPI 恰 8 字节 → 认、7 → 拒
  assert_eq(
    @moodiainfo.sniff(dr_mpls[0:8].to_owned()),
    @moodiainfo.Container::Bdmv,
  )
  assert_eq(
    @moodiainfo.sniff(dr_clpi[0:8].to_owned()),
    @moodiainfo.Container::Bdmv,
  )
  assert_eq(
    @moodiainfo.sniff(dr_mpls[0:7].to_owned()),
    @moodiainfo.Container::Unknown,
  )
  // 错签名
  assert_eq(
    @moodiainfo.sniff(b"INDY01\x00\x00" + Bytes::make(32, b'\x00')),
    @moodiainfo.Container::Unknown,
  )
  assert_eq(
    @moodiainfo.sniff(b"HDMW01\x00\x00"),
    @moodiainfo.Container::Unknown,
  )
  // 小写 indx 不认（type_indicator 大小写敏感）
  assert_eq(
    @moodiainfo.sniff(b"indx01\x00\x00" + Bytes::make(32, b'\x00')),
    @moodiainfo.Container::Unknown,
  )
  // **占位降级反例**（原正例）：INDX/MOBJ 只魔数 + @8 误填 0x28、无对象 → 结构核拒
  assert_eq(
    @moodiainfo.sniff(dr_indx_placeholder),
    @moodiainfo.Container::Unknown,
  )
  assert_eq(
    @moodiainfo.sniff(dr_mobj_placeholder),
    @moodiainfo.Container::Unknown,
  )
}

///|
test "单文件·DVD-Video IFO：VMG 有据（13 扇区）/ VTS 有据 → DvdVideo；label；截 2047 / 错 Type / 整扇全零 / Version 0 / 只 1 扇区 → 拒" {
  // VMG 整集 13 扇区：LastSector 12 须 IFO 自身覆盖 → size 26624
  let vmg_set = dr_vmg_full() + Bytes::make(12 * 2048, b'\x00')
  assert_eq(vmg_set.length(), 26624)
  assert_eq(@moodiainfo.sniff(vmg_set), @moodiainfo.Container::DvdVideo)
  assert_eq(@moodiainfo.sniff(vmg_set).label(), "DVD-Video")
  assert_eq(@moodiainfo.sniff(dr_vts_full()), @moodiainfo.Container::DvdVideo)
  assert_eq(
    @moodiainfo.sniff(dr_vts_full()[0:2047].to_owned()),
    @moodiainfo.Container::Unknown,
  )
  let bad = b"DVDVIDEO-XXX" + Bytes::make(2036, b'\x00')
  assert_eq(@moodiainfo.sniff(bad), @moodiainfo.Container::Unknown)
  assert_eq(
    @moodiainfo.sniff(b"DVDVIDEO-" + Bytes::make(2039, b'\x00')),
    @moodiainfo.Container::Unknown,
  )
  // **占位降级反例**（原正例）
  assert_eq(
    @moodiainfo.sniff(dr_vmg_placeholder),
    @moodiainfo.Container::Unknown,
  )
  assert_eq(
    @moodiainfo.sniff(dr_vts_placeholder),
    @moodiainfo.Container::Unknown,
  )
  // VMG 只 1 扇区（2048）但 IFO_LastSector 12 → (12+1)×2048 > 2048 → 拒
  assert_eq(@moodiainfo.sniff(dr_vmg_full()), @moodiainfo.Container::Unknown)
}

///|
test "目录·BDMV：BDMV/index.bdmv 有据 → Blu-ray；加 MOBJ / MPLS / CLPI / m2ts 认；大小写不敏感；子目录单独不给 index → 不认" {
  let c1 = [dr_cand("BDMV/index.bdmv", dr_indx_full())]
  assert_eq(@moodiainfo.disc_sniff(c1), @moodiainfo.DiscKind::Bdmv)
  assert_eq(@moodiainfo.disc_sniff(c1).label(), "Blu-ray")
  let c2 = [
    dr_cand("BDMV/index.bdmv", dr_indx_full()),
    dr_cand("BDMV/MovieObject.bdmv", dr_mobj_full()),
    dr_cand("BDMV/PLAYLIST/00000.mpls", dr_mpls),
    dr_cand("BDMV/CLIPINF/00000.clpi", dr_clpi),
    dr_cand("BDMV/STREAM/00000.m2ts", b"\x47", size=1000000L),
  ]
  assert_eq(@moodiainfo.disc_sniff(c2), @moodiainfo.DiscKind::Bdmv)
  let c3 = [dr_cand("bdmv/INDEX.BDMV", dr_indx_full())]
  assert_eq(@moodiainfo.disc_sniff(c3), @moodiainfo.DiscKind::Bdmv)
  let c4 = [dr_cand("BDMV/PLAYLIST/00000.mpls", dr_mpls)]
  assert_eq(@moodiainfo.disc_sniff(c4), @moodiainfo.DiscKind::Unknown)
  // 根与子目录输入：候选路径以盘根为基准（bdmv/index.bdmv）；若调用方从 BDMV 目录内起算（index.bdmv），须自行加前缀——
  // 不带 bdmv/ 前缀的 index.bdmv 不认（单文件入口走 sniff）
  let c5 = [dr_cand("index.bdmv", dr_indx_full())]
  assert_eq(@moodiainfo.disc_sniff(c5), @moodiainfo.DiscKind::Unknown)
}

///|
test "目录·BDMV 反例：仅目录名无 index → 不认；index 头错 / 截短 / 占位 → 不认；名实不符 → 不认；大小写重复 → 歧义" {
  let no_idx = [
    dr_cand("BDMV/MovieObject.bdmv", dr_mobj_full()),
    dr_cand("BDMV/PLAYLIST/x.mpls", dr_mpls),
  ]
  assert_eq(@moodiainfo.disc_sniff(no_idx), @moodiainfo.DiscKind::Unknown)
  let bad_idx = [
    dr_cand("BDMV/index.bdmv", b"INDY01\x00\x00" + Bytes::make(32, b'\x00')),
  ]
  assert_eq(@moodiainfo.disc_sniff(bad_idx), @moodiainfo.DiscKind::Unknown)
  let short_idx = [dr_cand("BDMV/index.bdmv", dr_indx_full()[0:89].to_owned())]
  assert_eq(@moodiainfo.disc_sniff(short_idx), @moodiainfo.DiscKind::Unknown)
  let placeholder = [dr_cand("BDMV/index.bdmv", dr_indx_placeholder)]
  assert_eq(@moodiainfo.disc_sniff(placeholder), @moodiainfo.DiscKind::Unknown)
  let mismatch = [dr_cand("BDMV/index.bdmv", dr_mobj_full())]
  assert_eq(@moodiainfo.disc_sniff(mismatch), @moodiainfo.DiscKind::Unknown)
  let mismatch2 = [
    dr_cand("BDMV/index.bdmv", dr_indx_full()),
    dr_cand("BDMV/MovieObject.bdmv", dr_indx_full()),
  ]
  assert_eq(@moodiainfo.disc_sniff(mismatch2), @moodiainfo.DiscKind::Unknown)
  let dup = [
    dr_cand("BDMV/index.bdmv", dr_indx_full()),
    dr_cand("bdmv/INDEX.BDMV", dr_indx_full()),
  ]
  assert_eq(@moodiainfo.disc_sniff(dup), @moodiainfo.DiscKind::Unknown)
}

///|
test "目录·DVD-Video：VIDEO_TS/VIDEO_TS.IFO 有据 VMG（size 26624）→ DVD-Video；加 VTS 认；大小写；仅目录名 / 头错 / 截短 / 占位 / 名实不符 → 不认" {
  let vmg_head = dr_vmg_full()[0:512].to_owned()
  let c1 = [dr_cand("VIDEO_TS/VIDEO_TS.IFO", vmg_head, size=26624L)]
  assert_eq(@moodiainfo.disc_sniff(c1), @moodiainfo.DiscKind::DvdVideo)
  assert_eq(@moodiainfo.disc_sniff(c1).label(), "DVD-Video")
  let c2 = [
    dr_cand("VIDEO_TS/VIDEO_TS.IFO", vmg_head, size=26624L),
    dr_cand(
      "VIDEO_TS/VTS_01_0.IFO",
      dr_vts_full()[0:512].to_owned(),
      size=2048L,
    ),
    dr_cand("VIDEO_TS/VTS_01_1.VOB", b"\x00\x00\x01\xBA", size=1000000L),
  ]
  assert_eq(@moodiainfo.disc_sniff(c2), @moodiainfo.DiscKind::DvdVideo)
  let c3 = [dr_cand("video_ts/video_ts.ifo", vmg_head, size=26624L)]
  assert_eq(@moodiainfo.disc_sniff(c3), @moodiainfo.DiscKind::DvdVideo)
  let only_name = [
    dr_cand("VIDEO_TS/VTS_01_1.VOB", b"\x00\x00\x01\xBA", size=1000000L),
  ]
  assert_eq(@moodiainfo.disc_sniff(only_name), @moodiainfo.DiscKind::Unknown)
  let bad = [
    dr_cand(
      "VIDEO_TS/VIDEO_TS.IFO",
      b"DVDVIDEO-XXX" + Bytes::make(12, b'\x00'),
      size=2048L,
    ),
  ]
  assert_eq(@moodiainfo.disc_sniff(bad), @moodiainfo.DiscKind::Unknown)
  let short_size = [dr_cand("VIDEO_TS/VIDEO_TS.IFO", vmg_head, size=2047L)]
  assert_eq(@moodiainfo.disc_sniff(short_size), @moodiainfo.DiscKind::Unknown)
  let placeholder = [
    dr_cand(
      "VIDEO_TS/VIDEO_TS.IFO",
      dr_vmg_placeholder[0:512].to_owned(),
      size=26624L,
    ),
  ]
  assert_eq(@moodiainfo.disc_sniff(placeholder), @moodiainfo.DiscKind::Unknown)
  let vts_vmg = [
    dr_cand("VIDEO_TS/VIDEO_TS.IFO", vmg_head, size=26624L),
    dr_cand("VIDEO_TS/VTS_01_0.IFO", vmg_head, size=26624L),
  ]
  assert_eq(@moodiainfo.disc_sniff(vts_vmg), @moodiainfo.DiscKind::Unknown)
}

///|
test "目录·输入边界：绝对 / 上跳 / 反斜杠 / NUL / 空段 / 链接 / 超候选数 / 超头长 / 重复 → Unknown；空 → Unknown；双盘 → Unknown" {
  let good = dr_cand("BDMV/index.bdmv", dr_indx_full())
  assert_eq(@moodiainfo.disc_sniff([]), @moodiainfo.DiscKind::Unknown)
  assert_eq(
    @moodiainfo.disc_sniff([dr_cand("/BDMV/index.bdmv", dr_indx_full())]),
    @moodiainfo.DiscKind::Unknown,
  )
  assert_eq(
    @moodiainfo.disc_sniff([dr_cand("BDMV/../index.bdmv", dr_indx_full())]),
    @moodiainfo.DiscKind::Unknown,
  )
  assert_eq(
    @moodiainfo.disc_sniff([dr_cand("BDMV\\index.bdmv", dr_indx_full())]),
    @moodiainfo.DiscKind::Unknown,
  )
  assert_eq(
    @moodiainfo.disc_sniff([dr_cand("BDMV//index.bdmv", dr_indx_full())]),
    @moodiainfo.DiscKind::Unknown,
  )
  assert_eq(
    @moodiainfo.disc_sniff([dr_cand("", dr_indx_full())]),
    @moodiainfo.DiscKind::Unknown,
  )
  assert_eq(
    @moodiainfo.disc_sniff([
      dr_cand("BDMV/index.bdmv", dr_indx_full(), is_link=true),
    ]),
    @moodiainfo.DiscKind::Unknown,
  )
  assert_eq(
    @moodiainfo.disc_sniff([
      dr_cand(
        "BDMV/index.bdmv",
        dr_indx_full() + Bytes::make(4097 - 90, b'\x00'),
        size=4097L,
      ),
    ]),
    @moodiainfo.DiscKind::Unknown,
  )
  // 坏候选不污染无关格式
  let mixed = [
    dr_cand("BDMV/index.bdmv", b"INDY01\x00\x00" + Bytes::make(32, b'\x00')),
    dr_cand(
      "VIDEO_TS/VIDEO_TS.IFO",
      dr_vmg_full()[0:512].to_owned(),
      size=26624L,
    ),
  ]
  assert_eq(@moodiainfo.disc_sniff(mixed), @moodiainfo.DiscKind::DvdVideo)
  let mixed2 = [
    dr_cand("BDMV/index.bdmv", dr_indx_full()),
    dr_cand(
      "VIDEO_TS/VIDEO_TS.IFO",
      b"DVDVIDEO-XXX" + Bytes::make(12, b'\x00'),
      size=2048L,
    ),
  ]
  assert_eq(@moodiainfo.disc_sniff(mixed2), @moodiainfo.DiscKind::Bdmv)
  // 双盘入口都有效 → Unknown（校核①）
  let both = [
    dr_cand("BDMV/index.bdmv", dr_indx_full()),
    dr_cand(
      "VIDEO_TS/VIDEO_TS.IFO",
      dr_vmg_full()[0:512].to_owned(),
      size=26624L,
    ),
  ]
  assert_eq(@moodiainfo.disc_sniff(both), @moodiainfo.DiscKind::Unknown)
  assert_true(good.size == 90L)
}

///|
test "目录·超候选数（65）→ Unknown；恰 64 认" {
  let many : Array[@moodiainfo.DiscCandidate] = []
  many.push(dr_cand("BDMV/index.bdmv", dr_indx_full()))
  for i in 1..<64 {
    many.push(dr_cand("BDMV/STREAM/\{i}.m2ts", b"\x47", size=1000L))
  }
  assert_eq(many.length(), 64)
  assert_eq(@moodiainfo.disc_sniff(many), @moodiainfo.DiscKind::Bdmv)
  many.push(dr_cand("BDMV/STREAM/extra.m2ts", b"\x47", size=1000L))
  assert_eq(many.length(), 65)
  assert_eq(@moodiainfo.disc_sniff(many), @moodiainfo.DiscKind::Unknown)
}

///|
async test "probe·BDMV 入口 / DVD IFO：识别、零轨、无时长 / 码率；JSON kind bdmv / dvd_video 与 label；file_size 对；占位拒" {
  let r1 = dr_probe(dr_indx_full())
  assert_eq(r1.container, @moodiainfo.Container::Bdmv)
  assert_eq((r1.tracks.length(), r1.duration, r1.bitrate), (0, None, None))
  assert_eq(r1.file_size, 90L)
  let j1 = r1.to_json_string(indent=0)
  assert_true(j1.contains("\"kind\":\"bdmv\",\"label\":\"BDMV\""), msg=j1)
  assert_true(j1.contains("\"tracks\":[]"), msg=j1)
  let vmg_set = dr_vmg_full() + Bytes::make(12 * 2048, b'\x00')
  let r2 = dr_probe(vmg_set)
  assert_eq(r2.container, @moodiainfo.Container::DvdVideo)
  assert_eq((r2.tracks.length(), r2.duration, r2.bitrate), (0, None, None))
  assert_eq(r2.file_size, 26624L)
  let j2 = r2.to_json_string(indent=0)
  assert_true(
    j2.contains("\"kind\":\"dvd_video\",\"label\":\"DVD-Video\""),
    msg=j2,
  )
  assert_true(j2.contains("\"tracks\":[]"), msg=j2)
  let r3 = dr_probe(dr_vmg_placeholder)
  assert_eq(r3.container, @moodiainfo.Container::Unknown)
  let r4 = dr_probe(dr_indx_placeholder)
  assert_eq(r4.container, @moodiainfo.Container::Unknown)
}

///|
test "邻格式不串：MPEG-1 序列头 / MP4 ftyp / RIFF / MKV EBML 在 BDMV / IFO 接入后判定不变" {
  assert_eq(
    @moodiainfo.sniff(
      b"\x00\x00\x01\xB3\x2D\x02\x40\x13\xFF\xFF\xEE\xF0\x00\x00\x01\x00\x00\x07\xFF\xF8",
    ),
    @moodiainfo.Container::Mpeg12Video,
  )
  assert_true(
    @moodiainfo.sniff(b"\x00\x00\x00\x18ftypisom" + Bytes::make(8, b'\x00'))
    is @moodiainfo.Container::Isobmff(_),
  )
  assert_eq(
    @moodiainfo.sniff(b"RIFF\x24\x00\x00\x00WAVEfmt "),
    @moodiainfo.Container::Riff("WAVE"),
  )
  assert_eq(
    @moodiainfo.sniff(b"\x1A\x45\xDF\xA3" + Bytes::make(32, b'\x00')),
    @moodiainfo.Container::Matroska(""),
  )
}

///|
/// 读量：BDMV / IFO 单文件 probe 只读首窗；目录识别是纯函数不读。
/// `bytes` 是 VirtualReader 累加的**实回长**（probe_bounds_test:47），`max_len` 是最大请求长。
async test "读量·BDMV 入口 / DVD IFO probe：读取次数 ≤ 2、实回总字节 ≤ 512 + 短读修正、最大请求 ≤ 512" {
  let cases : Array[(String, Bytes)] = [
    ("bdmv", dr_indx_full() + Bytes::make(600, b'\x00')),
    ("ifo", dr_vmg_full() + Bytes::make(12 * 2048 + 600, b'\x00')),
  ]
  for (name, data) in cases {
    let vr = vr_procedural(length=data.length().to_int64(), byte_at=fn(p) {
      data[p.to_int()]
    })
    let r = @moodiainfo.probe(vr)
    assert_eq(r.tracks.length(), 0, msg=name)
    assert_true(vr.reads <= 2, msg="\{name}: reads=\{vr.reads}")
    assert_true(vr.bytes <= 512L + 16L, msg="\{name}: bytes=\{vr.bytes}")
    assert_true(vr.max_len <= 512, msg="\{name}: max_len=\{vr.max_len}")
  }
}

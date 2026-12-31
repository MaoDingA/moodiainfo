///|
// disc_recognition1 · 第三轮校核反例：
//   ① disc.mbt L126 `p+4 > n` 直接跳过 → @8 = 0xFFFFFFFF（size 90）也被认——须先用真实 size 排除 p+4 > size，只有对象在文件内且字段在窗外才跳过；
//   ② INDX 第 0 对象 AppInfoBDMV 必须放得下已核 2+32 字节（length ≥ 34）；MOBJ 第 0 = MovieObjects 不套用；
//   ③ DVD：TT_SRPT 等 IFO 内部表指针对 IFO_LastSector 核（非 LastSector 集合末）；Menu 指向外部 VOBU 不能等同；
//   ④ 第 0 对象尾越界：head 90 配 size 77 先触发 head>size——补 head 44 + size 77 / 78 独立切点。
// 夹具复用 disc_baseline_test.mbt。修前首败留档 80。

///|
fn dc_c(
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
test "第三轮①·@8 = 0xFFFFFFFF（p+4 > size）必须拒；对象在文件内但 length 字段在头窗外才允许跳过" {
  let h = dr_indx_full()
  // @8 = 0xFFFFFFFF：p+4 远超 size 90 → 须拒（现版因 p+4 > n 跳过 → 认 = 漏洞）
  let huge = Bytes::makei(90, fn(i) {
    if i >= 8 && i <= 11 {
      b'\xFF'
    } else {
      h[i]
    }
  })
  assert_eq(
    @moodiainfo.disc_sniff([dc_c("BDMV/index.bdmv", huge, size=90L)]),
    @moodiainfo.DiscKind::Unknown,
  )
  // 对象在文件内（p = 78、尾 90 ≤ size 200）但 length 字段在窗外（head 44）→ 按原约定跳过 → 认
  assert_eq(
    @moodiainfo.disc_sniff([
      dc_c("BDMV/index.bdmv", h[0:44].to_owned(), size=200L),
    ]),
    @moodiainfo.DiscKind::Bdmv,
  )
  // 对象尾 > size（p = 78、length 8、尾 90 > size 89）且 length 字段可见（head 88）→ 拒
  assert_eq(
    @moodiainfo.disc_sniff([
      dc_c("BDMV/index.bdmv", h[0:88].to_owned(), size=89L),
    ]),
    @moodiainfo.DiscKind::Unknown,
  )
  // 对象 p 本身 > size（p = 200 > size 90）→ 拒（不管字段是否可见）
  let beyond = Bytes::makei(90, fn(i) { if i == 11 { 200 } else { h[i] } })
  assert_eq(
    @moodiainfo.disc_sniff([dc_c("BDMV/index.bdmv", beyond, size=90L)]),
    @moodiainfo.DiscKind::Unknown,
  )
  // sniff 输入是前缀（size = 前缀长）：sniff(huge) 也拒
  assert_eq(@moodiainfo.sniff(huge), @moodiainfo.Container::Unknown)
}

///|
test "第三轮②·INDX 第 0 对象 AppInfoBDMV length ≥ 34（2 + 32）；length 33 拒；MOBJ 第 0 对象不套用（length 8 认）" {
  let h = dr_indx_full()
  // INDX：第 0 对象 length 33 → 放不下 reserved 2 + user_data 32 → 拒
  let app33 = Bytes::makei(90, fn(i) { if i == 43 { 33 } else { h[i] } })
  assert_eq(
    @moodiainfo.disc_sniff([dc_c("BDMV/index.bdmv", app33)]),
    @moodiainfo.DiscKind::Unknown,
  )
  // length 34 → 认（原正例）
  assert_eq(
    @moodiainfo.disc_sniff([dc_c("BDMV/index.bdmv", h)]),
    @moodiainfo.DiscKind::Bdmv,
  )
  // MOBJ：第 0 对象 MovieObjects length 8 → 认（不套 AppInfo 34）
  let mobj_idx = [
    dc_c("BDMV/index.bdmv", h),
    dc_c("BDMV/MovieObject.bdmv", dr_mobj_full()),
  ]
  assert_eq(@moodiainfo.disc_sniff(mobj_idx), @moodiainfo.DiscKind::Bdmv)
  // 单文件 sniff(MOBJ length 8) → Bdmv
  assert_eq(@moodiainfo.sniff(dr_mobj_full()), @moodiainfo.Container::Bdmv)
}

///|
/// VMG 夹具变体：按参数放指针。
/// - `last`：LastSector @12（VMG 集合末，含 BUP）
/// - `ifo_last`：IFO_LastSector @28（IFO 自身末扇区）
/// - `tt` / `pgci` / `menu`：TT_SRPT @196 / VMGM_PGCI_UT @200 / Menu @192（Menu 指向 VOB 外部）
fn dc_vmg(
  last~ : Int32 = 12,
  ifo_last~ : Int32 = 12,
  tt~ : Int32 = 0,
  pgci~ : Int32 = 0,
  menu~ : Int32 = 0,
) -> Bytes {
  let b : FixedArray[Byte] = FixedArray::makei(2048, fn(_i) { b'\x00' })
  let id = b"DVDVIDEO-VMG"
  for i in 0..<12 {
    b[i] = id[i]
  }
  b[15] = last.to_byte()
  b[31] = ifo_last.to_byte()
  b[33] = 1
  b[195] = menu.to_byte()
  b[199] = tt.to_byte()
  b[203] = pgci.to_byte()
  Bytes::from_array(b)
}

///|
test "第三轮③·DVD：内部表指针对 IFO_LastSector 核；Menu 外部不能等同；三种对照" {
  // A. IFO_Last(12) < 指针(20) ≤ 集合末(30)：内部表超出 IFO 自身 → 拒（依据：TT_SRPT 是 IFO 内表，File_Dvdv.cpp L485 "sector pointer to TT_SRPT"，
  //    libdvdread 读 VMGI_LAT 之前都在 IFO 文件内；IFO_LastSector 是 IFO 末扇区 @28）
  let a = dc_vmg(last=30, ifo_last=12, tt=20)
  assert_eq(
    @moodiainfo.disc_sniff([
      dc_c("VIDEO_TS/VIDEO_TS.IFO", a[0:512].to_owned(), size=13 * 2048L),
    ]),
    @moodiainfo.DiscKind::Unknown,
  )
  // B. 管理表恰在 IFO 末扇区（指针 = ifo_last = 12）→ 认
  let b_ = dc_vmg(last=30, ifo_last=12, tt=12)
  assert_eq(
    @moodiainfo.disc_sniff([
      dc_c("VIDEO_TS/VIDEO_TS.IFO", b_[0:512].to_owned(), size=13 * 2048L),
    ]),
    @moodiainfo.DiscKind::DvdVideo,
  )
  // C. Menu 指向 IFO 外（menu = 25 > ifo_last 12、≤ last 30）+ 内部表在 IFO 内（tt = 10）→ 认
  //    依据：File_Dvdv.cpp L483 Info_B4 Sector_Pointer_Menu "start sector of Menu VOB"——指向 VIDEO_TS.VOB，不在 IFO 内；
  //    Menu 不能单独作证（见 F），但与内部表同在时合法
  let c = dc_vmg(last=30, ifo_last=12, menu=25, tt=10)
  assert_eq(
    @moodiainfo.disc_sniff([
      dc_c("VIDEO_TS/VIDEO_TS.IFO", c[0:512].to_owned(), size=13 * 2048L),
    ]),
    @moodiainfo.DiscKind::DvdVideo,
  )
  // D. Menu > 集合末（menu = 40 > last 30）→ 越界拒
  let d = dc_vmg(last=30, ifo_last=12, menu=40)
  assert_eq(
    @moodiainfo.disc_sniff([
      dc_c("VIDEO_TS/VIDEO_TS.IFO", d[0:512].to_owned(), size=13 * 2048L),
    ]),
    @moodiainfo.DiscKind::Unknown,
  )
  // E. 内部表 PGCI_UT 超 IFO 末（pgci = 20 > ifo_last 12）→ 拒
  let e = dc_vmg(last=30, ifo_last=12, pgci=20)
  assert_eq(
    @moodiainfo.disc_sniff([
      dc_c("VIDEO_TS/VIDEO_TS.IFO", e[0:512].to_owned(), size=13 * 2048L),
    ]),
    @moodiainfo.DiscKind::Unknown,
  )
  // F. 只 Menu 非零（无内部表）→ 缺证拒（Menu 在 IFO 外，不算 IFO 内结构证据；依据 L483 "start sector of Menu VOB"）
  let f = dc_vmg(last=30, ifo_last=12, menu=25)
  assert_eq(
    @moodiainfo.disc_sniff([
      dc_c("VIDEO_TS/VIDEO_TS.IFO", f[0:512].to_owned(), size=13 * 2048L),
    ]),
    @moodiainfo.DiscKind::Unknown,
  )
}

///|
test "第三轮④·第 0 对象尾越界独立切点：head 44（只含 length 字段）+ size 77 拒 / size 78 认；head 90 + size 77 先触发 head>size 拒" {
  let h = dr_indx_full()
  // head 44 + size 77：44+34 = 78 > 77 → 尾越界拒（head 44 ≤ 77，不触发 head>size）
  assert_eq(
    @moodiainfo.disc_sniff([
      dc_c("BDMV/index.bdmv", h[0:44].to_owned(), size=77L),
    ]),
    @moodiainfo.DiscKind::Unknown,
  )
  // head 44 + size 78：第 0 对象尾恰 78 ≤ 78 ✓，但第 1 对象 @78 → p+4 = 82 > size 78（不在文件内）→ 拒
  assert_eq(
    @moodiainfo.disc_sniff([
      dc_c("BDMV/index.bdmv", h[0:44].to_owned(), size=78L),
    ]),
    @moodiainfo.DiscKind::Unknown,
  )
  // head 44 + 偏移表清零（无第 1 对象）+ size 78：只第 0 对象、尾恰 78 → 认（不要求非零项数）
  let only0 = Bytes::makei(44, fn(i) {
    if i >= 8 && i <= 39 {
      b'\x00'
    } else {
      h[i]
    }
  })
  assert_eq(
    @moodiainfo.disc_sniff([dc_c("BDMV/index.bdmv", only0, size=78L)]),
    @moodiainfo.DiscKind::Bdmv,
  )
  // head 44 + 偏移表清零 + size 77：尾 78 > 77 → 拒
  assert_eq(
    @moodiainfo.disc_sniff([dc_c("BDMV/index.bdmv", only0, size=77L)]),
    @moodiainfo.DiscKind::Unknown,
  )
  // head 90 + size 77：head > size 先拒
  assert_eq(
    @moodiainfo.disc_sniff([dc_c("BDMV/index.bdmv", h, size=77L)]),
    @moodiainfo.DiscKind::Unknown,
  )
  // head 78 + size 77：head > size 拒；head 77 + size 77：尾 78 > 77 拒
  assert_eq(
    @moodiainfo.disc_sniff([
      dc_c("BDMV/index.bdmv", h[0:78].to_owned(), size=77L),
    ]),
    @moodiainfo.DiscKind::Unknown,
  )
  assert_eq(
    @moodiainfo.disc_sniff([
      dc_c("BDMV/index.bdmv", h[0:77].to_owned(), size=77L),
    ]),
    @moodiainfo.DiscKind::Unknown,
  )
}

///|
// disc_recognition1 · 规范校核反例（两次）：双盘歧义、head>size、路径变体、64KiB 边界、魔数占位不足、
// 21:1x 再校核：@8 是第 1 对象地址（非预置第 0）、对象尾 p+4+length、间隙允许、MOBJ 第 0 = MovieObjects、
// VMG 指针 @192–208（非 204 起）、LastSector 不用 IFO 长度限制、读满才访问、Int64 防回绕。
// 夹具复用 disc_baseline_test.mbt（同包黑盒互见）。首败留档 62。

///|
fn dr_c(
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
test "校核①·双盘入口都有效 → Unknown（现版曾选 Blu-ray = 误报）" {
  let c = [
    dr_c("BDMV/index.bdmv", dr_indx_full()),
    dr_c("VIDEO_TS/VIDEO_TS.IFO", dr_vmg_full()[0:512].to_owned(), size=26624L),
  ]
  assert_eq(@moodiainfo.disc_sniff(c), @moodiainfo.DiscKind::Unknown)
}

///|
test "校核②·head.length() > size → 拒（BDMV 与 DVD）；合法短窗（head ≤ size，结构字段可见）认" {
  assert_eq(
    @moodiainfo.disc_sniff([dr_c("BDMV/index.bdmv", dr_indx_full(), size=0L)]),
    @moodiainfo.DiscKind::Unknown,
  )
  assert_eq(
    @moodiainfo.disc_sniff([dr_c("BDMV/index.bdmv", dr_indx_full(), size=89L)]),
    @moodiainfo.DiscKind::Unknown,
  )
  assert_eq(
    @moodiainfo.disc_sniff([
      dr_c("VIDEO_TS/VIDEO_TS.IFO", dr_vmg_full()[0:512].to_owned(), size=100L),
    ]),
    @moodiainfo.DiscKind::Unknown,
  )
  // 头只 12 字节（结构字段不可见）→ 缺证拒
  assert_eq(
    @moodiainfo.disc_sniff([
      dr_c("VIDEO_TS/VIDEO_TS.IFO", dr_vmg_full()[0:12].to_owned(), size=26624L),
    ]),
    @moodiainfo.DiscKind::Unknown,
  )
  // 头 212 字节（覆盖到 VTS_ATRT @208..212）+ size 26624 → 认；211 → 缺证拒
  assert_eq(
    @moodiainfo.disc_sniff([
      dr_c(
        "VIDEO_TS/VIDEO_TS.IFO",
        dr_vmg_full()[0:212].to_owned(),
        size=26624L,
      ),
    ]),
    @moodiainfo.DiscKind::DvdVideo,
  )
  assert_eq(
    @moodiainfo.disc_sniff([
      dr_c(
        "VIDEO_TS/VIDEO_TS.IFO",
        dr_vmg_full()[0:211].to_owned(),
        size=26624L,
      ),
    ]),
    @moodiainfo.DiscKind::Unknown,
  )
  // BDMV：head 44（第 0 对象 length 可见，尾 78 ≤ size）+ size 90 → 认；head 44 size 77 → 拒（尾 78 > 77）
  assert_eq(
    @moodiainfo.disc_sniff([
      dr_c("BDMV/index.bdmv", dr_indx_full()[0:44].to_owned(), size=90L),
    ]),
    @moodiainfo.DiscKind::Bdmv,
  )
  assert_eq(
    @moodiainfo.disc_sniff([
      dr_c("BDMV/index.bdmv", dr_indx_full()[0:44].to_owned(), size=77L),
    ]),
    @moodiainfo.DiscKind::Unknown,
  )
  assert_eq(
    @moodiainfo.disc_sniff([dr_c("BDMV/index.bdmv", dr_indx_full(), size=90L)]),
    @moodiainfo.DiscKind::Bdmv,
  )
  assert_eq(
    @moodiainfo.disc_sniff([dr_c("BDMV/index.bdmv", dr_indx_full(), size=200L)]),
    @moodiainfo.DiscKind::Bdmv,
  )
}

///|
test "校核③·路径变体：`.` 段 / 盘符（相对或绝对）/ 斜杠变体 / 别名 → Unknown；ASCII 大小写混排仍认" {
  let h = dr_indx_full()
  assert_eq(
    @moodiainfo.disc_sniff([dr_c("./BDMV/index.bdmv", h)]),
    @moodiainfo.DiscKind::Unknown,
  )
  assert_eq(
    @moodiainfo.disc_sniff([dr_c("BDMV/./index.bdmv", h)]),
    @moodiainfo.DiscKind::Unknown,
  )
  assert_eq(
    @moodiainfo.disc_sniff([dr_c("C:BDMV\\index.bdmv", h)]),
    @moodiainfo.DiscKind::Unknown,
  )
  assert_eq(
    @moodiainfo.disc_sniff([dr_c("C:/BDMV/index.bdmv", h)]),
    @moodiainfo.DiscKind::Unknown,
  )
  assert_eq(
    @moodiainfo.disc_sniff([dr_c("BDMV/index.bdmv/", h)]),
    @moodiainfo.DiscKind::Unknown,
  )
  // Unicode 大小写别名（İ）：to_lower 后与 i 不同 → BDMV/İndex.bdmv 不是 index.bdmv → 不认
  assert_eq(
    @moodiainfo.disc_sniff([dr_c("BDMV/İndex.bdmv", h)]),
    @moodiainfo.DiscKind::Unknown,
  )
  assert_eq(
    @moodiainfo.disc_sniff([dr_c("BdMv/InDeX.bDmV", h)]),
    @moodiainfo.DiscKind::Bdmv,
  )
}

///|
test "校核④·总头 64KiB 恰好认、超 1 拒；单头 4096 恰好认" {
  let big = dr_indx_full() + Bytes::make(4096 - 90, b'\x00')
  let cands : Array[@moodiainfo.DiscCandidate] = []
  cands.push(dr_c("BDMV/index.bdmv", big, size=4096L))
  for i in 1..<16 {
    cands.push(
      dr_c("BDMV/STREAM/\{i}.m2ts", Bytes::make(4096, b'\x47'), size=4096L),
    )
  }
  assert_eq(cands.length(), 16)
  assert_eq(@moodiainfo.disc_sniff(cands), @moodiainfo.DiscKind::Bdmv)
  cands.push(dr_c("BDMV/STREAM/extra.m2ts", b"\x47", size=1L))
  assert_eq(@moodiainfo.disc_sniff(cands), @moodiainfo.DiscKind::Unknown)
  assert_eq(big.length(), 4096)
}

///|
test "校核⑤·BDMV 魔数占位 / 结构反例：偏移表全零 / @8 误填 0x28 / 对象 length 0 / 对象尾越界 / 第 1 对象落在第 0 对象体内 / 高位 length 回绕 → 拒" {
  // 占位（原正例）
  assert_eq(
    @moodiainfo.disc_sniff([dr_c("BDMV/index.bdmv", dr_indx_placeholder)]),
    @moodiainfo.DiscKind::Unknown,
  )
  // 偏移表全零（第 1–8 对象无）但第 0 对象 @40 length 34 → 允许？（不要求非零项数）→ 第 0 对象有效 → 认。
  // 这是 21:1x 口径：不强制可选偏移非零。
  let no_opt = Bytes::makei(90, fn(i) {
    if i < 8 || i >= 40 {
      dr_indx_full()[i]
    } else {
      b'\x00'
    }
  })
  assert_eq(
    @moodiainfo.disc_sniff([dr_c("BDMV/index.bdmv", no_opt)]),
    @moodiainfo.DiscKind::Bdmv,
  )
  // 第 0 对象 length 0 → 拒
  let z0 = Bytes::makei(90, fn(i) {
    if i == 43 {
      b'\x00'
    } else {
      dr_indx_full()[i]
    }
  })
  assert_eq(
    @moodiainfo.disc_sniff([dr_c("BDMV/index.bdmv", z0)]),
    @moodiainfo.DiscKind::Unknown,
  )
  // 第 0 对象尾越界：length 34 但 size 77（44+34=78 > 77）→ 拒
  assert_eq(
    @moodiainfo.disc_sniff([dr_c("BDMV/index.bdmv", dr_indx_full(), size=77L)]),
    @moodiainfo.DiscKind::Unknown,
  )
  // 第 1 对象落在第 0 对象体内：@8 = 50（< 78）→ 拒
  let in_body = Bytes::makei(90, fn(i) {
    if i == 11 {
      50
    } else {
      dr_indx_full()[i]
    }
  })
  assert_eq(
    @moodiainfo.disc_sniff([dr_c("BDMV/index.bdmv", in_body)]),
    @moodiainfo.DiscKind::Unknown,
  )
  // 第 1 对象 length 字段可见（head 88 含 @78..82）、尾 78+4+8 = 90：size 89 → 尾越界拒；size 90 → 认；head 44（length 不可见）→ 跳过不核 → 认
  assert_eq(
    @moodiainfo.disc_sniff([
      dr_c("BDMV/index.bdmv", dr_indx_full()[0:88].to_owned(), size=89L),
    ]),
    @moodiainfo.DiscKind::Unknown,
  )
  assert_eq(
    @moodiainfo.disc_sniff([
      dr_c("BDMV/index.bdmv", dr_indx_full()[0:88].to_owned(), size=90L),
    ]),
    @moodiainfo.DiscKind::Bdmv,
  )
  // 高位 length 回绕：第 1 对象 @78 length = 0xFFFFFFFF（BE32 @78..82）→ Int64 82+len > size → 拒（不回绕）
  let wrap = Bytes::makei(90, fn(i) {
    if i >= 78 && i <= 81 {
      b'\xFF'
    } else {
      dr_indx_full()[i]
    }
  })
  assert_eq(
    @moodiainfo.disc_sniff([dr_c("BDMV/index.bdmv", wrap, size=90L)]),
    @moodiainfo.DiscKind::Unknown,
  )
  // 第 1 对象尾越界：@8 = 78、length @78 = 20（44+34=78, 78+4+20=102 > 90）→ 拒
  let oob = Bytes::makei(90, fn(i) {
    if i == 81 {
      20
    } else {
      dr_indx_full()[i]
    }
  })
  assert_eq(
    @moodiainfo.disc_sniff([dr_c("BDMV/index.bdmv", oob, size=90L)]),
    @moodiainfo.DiscKind::Unknown,
  )
  // 间隙允许：@8 = 82（> 78，第 1 对象与第 0 对象尾 78 之间有 4 字节间隙）、length @82 = 4、尾 82+4+4 = 90 → 认
  let gap = Bytes::makei(90, fn(i) {
    if i == 11 {
      82
    } else if i == 85 {
      4
    } else if i == 81 || i == 82 || i == 83 || i == 84 {
      b'\x00'
    } else {
      dr_indx_full()[i]
    }
  })
  assert_eq(
    @moodiainfo.disc_sniff([dr_c("BDMV/index.bdmv", gap, size=90L)]),
    @moodiainfo.DiscKind::Bdmv,
  )
  // MOBJ 第 0 对象是 MovieObjects：length 8 也认（不套 AppInfo 34）
  assert_eq(
    @moodiainfo.disc_sniff([dr_c("BDMV/MovieObject.bdmv", dr_mobj_full())]),
    @moodiainfo.DiscKind::Unknown,
  )
  // ↑ 只有 MOBJ 没有 index → Unknown 是对的；加 index 后 MOBJ 不拉低
  assert_eq(
    @moodiainfo.disc_sniff([
      dr_c("BDMV/index.bdmv", dr_indx_full()),
      dr_c("BDMV/MovieObject.bdmv", dr_mobj_full()),
    ]),
    @moodiainfo.DiscKind::Bdmv,
  )
}

///|
test "校核⑤·DVD 魔数占位 / 结构反例：整扇全零 / Version 0 / IFO_Last > LastSector / IFO 自身不覆盖 / 指针越界 / 高位回绕 → 拒；指针在正确位置 @192–208 认" {
  // 整扇全零 → 拒
  assert_eq(
    @moodiainfo.disc_sniff([
      dr_c(
        "VIDEO_TS/VIDEO_TS.IFO",
        dr_vmg_placeholder[0:512].to_owned(),
        size=26624L,
      ),
    ]),
    @moodiainfo.DiscKind::Unknown,
  )
  // Version 0 → 拒
  let v0 = Bytes::makei(2048, fn(i) {
    if i == 33 {
      b'\x00'
    } else {
      dr_vmg_full()[i]
    }
  })
  assert_eq(
    @moodiainfo.disc_sniff([
      dr_c("VIDEO_TS/VIDEO_TS.IFO", v0[0:512].to_owned(), size=26624L),
    ]),
    @moodiainfo.DiscKind::Unknown,
  )
  // IFO_LastSector(@28) > LastSector(@12) → 拒
  let ifo_gt = Bytes::makei(2048, fn(i) {
    if i == 15 {
      5
    } else {
      dr_vmg_full()[i]
    }
  })
  assert_eq(
    @moodiainfo.disc_sniff([
      dr_c("VIDEO_TS/VIDEO_TS.IFO", ifo_gt[0:512].to_owned(), size=26624L),
    ]),
    @moodiainfo.DiscKind::Unknown,
  )
  // IFO 自身不覆盖：(12+1)×2048 = 26624 > size 20000 → 拒
  assert_eq(
    @moodiainfo.disc_sniff([
      dr_c(
        "VIDEO_TS/VIDEO_TS.IFO",
        dr_vmg_full()[0:512].to_owned(),
        size=20000L,
      ),
    ]),
    @moodiainfo.DiscKind::Unknown,
  )
  // 整盘末扇区 > IFO 末扇区（BUP 等）：LastSector 20、IFO_Last 12、size 26624 → 认（LastSector 不受 IFO 长度限制）
  let bigger_set = Bytes::makei(2048, fn(i) {
    if i == 15 {
      20
    } else {
      dr_vmg_full()[i]
    }
  })
  assert_eq(
    @moodiainfo.disc_sniff([
      dr_c("VIDEO_TS/VIDEO_TS.IFO", bigger_set[0:512].to_owned(), size=26624L),
    ]),
    @moodiainfo.DiscKind::DvdVideo,
  )
  // 指针越界：TT_SRPT @196 = 0xFFFF > LastSector 12 → 拒
  let ptr_oob = Bytes::makei(2048, fn(i) {
    if i >= 196 && i <= 199 {
      b'\xFF'
    } else {
      dr_vmg_full()[i]
    }
  })
  assert_eq(
    @moodiainfo.disc_sniff([
      dr_c("VIDEO_TS/VIDEO_TS.IFO", ptr_oob[0:512].to_owned(), size=26624L),
    ]),
    @moodiainfo.DiscKind::Unknown,
  )
  // 高位回绕：LastSector @12 = 0xFFFFFFFF、指针 0xFFFFFFFF → Int64 比较 > last? 相等 → 不越；但 (ifo_last 12+1)×2048 ≤ size ✓ → 认？
  //  这是「LastSector 极大但指针也极大」——按原文 LastSector 不受 IFO 限制，指针 ≤ LastSector → 结构合法 → 认（不是回绕）。
  //  回绕风险在 (ifo_last + 1) * 2048：ifo_last = 0xFFFFFFFF → Int64 (4294967296)*2048 不回绕 → > size → 拒。
  let ifo_wrap = Bytes::makei(2048, fn(i) {
    if i >= 28 && i <= 31 {
      b'\xFF'
    } else if i == 15 {
      0x7F
    } else {
      dr_vmg_full()[i]
    }
  })
  assert_eq(
    @moodiainfo.disc_sniff([
      dr_c("VIDEO_TS/VIDEO_TS.IFO", ifo_wrap[0:512].to_owned(), size=26624L),
    ]),
    @moodiainfo.DiscKind::Unknown,
  )
  // 指针只放在不核的槽 @212 TXTDT_MG / @216 C_ADT / @220 VOBU_ADMAP → 核的五槽 @192–208 全零 → 拒（证明读的是核过的位置）
  let old_pos2 = Bytes::makei(2048, fn(i) {
    if i < 12 {
      dr_vmg_full()[i]
    } else if i == 215 {
      1
    } else if i == 33 {
      1
    } else if i == 15 || i == 31 {
      12
    } else {
      b'\x00'
    }
  })
  assert_eq(
    @moodiainfo.disc_sniff([
      dr_c("VIDEO_TS/VIDEO_TS.IFO", old_pos2[0:512].to_owned(), size=26624L),
    ]),
    @moodiainfo.DiscKind::Unknown,
  )
  // 只在 @204 PTL_MAIT（正确槽）放 1 → 认
  let ptl_only = Bytes::makei(2048, fn(i) {
    if i < 12 {
      dr_vmg_full()[i]
    } else if i == 207 {
      1
    } else if i == 33 {
      1
    } else if i == 15 || i == 31 {
      12
    } else {
      b'\x00'
    }
  })
  assert_eq(
    @moodiainfo.disc_sniff([
      dr_c("VIDEO_TS/VIDEO_TS.IFO", ptl_only[0:512].to_owned(), size=26624L),
    ]),
    @moodiainfo.DiscKind::DvdVideo,
  )
  // VTS 内部字段本单不读——只核魔数 + Version + 长度（明示）；VTS 占位（Version 0）拒
  assert_eq(
    @moodiainfo.disc_sniff([
      dr_c("VIDEO_TS/VIDEO_TS.IFO", dr_vts_full()[0:512].to_owned(), size=2048L),
    ]),
    @moodiainfo.DiscKind::Unknown,
  )
}

///|
test "校核⑥·单条坏候选不污染无关格式（保持）" {
  let bad_mobj : Bytes = b"\x4D\x4F\x42\x4A\x30\x32\x00\x00" +
    Bytes::make(32, b'\x00')
  let c1 = [
    dr_c("BDMV/MovieObject.bdmv", bad_mobj),
    dr_c("VIDEO_TS/VIDEO_TS.IFO", dr_vmg_full()[0:512].to_owned(), size=26624L),
  ]
  assert_eq(@moodiainfo.disc_sniff(c1), @moodiainfo.DiscKind::DvdVideo)
  let c2 = [
    dr_c("BDMV/index.bdmv", dr_indx_full()),
    dr_c(
      "VIDEO_TS/VTS_01_0.IFO",
      b"DVDVIDEO-XXX" + Bytes::make(12, b'\x00'),
      size=2048L,
    ),
  ]
  assert_eq(@moodiainfo.disc_sniff(c2), @moodiainfo.DiscKind::Bdmv)
}

///|
// ac3_wbtest.mbt — AC-3 / E-AC-3 白盒（ac3_3，按 ETSI TS 102 366 V1.4.1 原文核过的布局）。
// 规范：ETSI TS 102 366 V1.4.1 (2017-09)，PDF 取自 www.etsi.org/deliver/etsi_ts/102300_102399/102366/01.04.01_60/ts_102366v010401p.pdf，
// SHA-256 0229e151dfd9f8cec427f234798cac679a66fdec096feecc4d5ce455bbe3cadf（验证记录/spec/，只本地查证不交付）。
// 依据条款：AC-3 同步帧头 4.4.1（syncword 16 / crc1 16 / fscod 2 / frmsizecod 6 / bsid 5 / bsmod 3 / acmod 3 / cmixlev / surmixlev / dsurmod / lfeon / dialnorm），
// 表 4.13 帧长表（行 2818–2880），bsid 4.4.2.1（本版 8、≤ 8 都解码、> 8 静音）；E-AC-3 bsi E.1.2.2（strmtyp 2 / substreamid 3 / frmsiz 11 / fscod 2 /
// numblkscod 2 无条件 / acmod 3 / lfeon 1 / bsid 5 / dialnorm 5 / compre[compr] / acmod=0 时 dialnorm2·compr2e / 依赖子流 chanmape[chanmap]），
// E.1.3.1.1 strmtyp（0 独立 / 1 依赖 / 2 AC-3 转来的独立流 / 3 保留）、E.1.3.1.2 substreamid（独立 0..7 顺序、依赖紧跟其所属独立、同块数同采样率）、
// 表 E.1.2 fscod（11 保留——本版没有半采样率）、表 E.1.3 numblkscod（0/1/2/3 → 1/2/3/6 块）、E.1.3.1.6 bsid（本版 16；解码 0–8 与 11–16，9/10/> 16 静音）。
// 字节都按位手排，期望值手算；不用产品生成期望。

///|
/// 手排位域：按 (值, 位宽) 从高位到低位逐位写，末尾补零到字节边界（逐位写、不用 Int64 累加，免得超过 64 位把同步字移丢）。
fn ac3w_bits(fields : Array[(Int32, Int32)]) -> Bytes {
  let bits : Array[Int32] = []
  for f in fields {
    for i = 0; i < f.1; i = i + 1 {
      bits.push((f.0 >> (f.1 - 1 - i)) & 1)
    }
  }
  let n = (bits.length() + 7) / 8
  Bytes::makei(n, fn(i) {
    let mut v = 0
    for k in 0..<8 {
      v = v << 1
      let idx = i * 8 + k
      if idx < bits.length() {
        v = v | bits[idx]
      }
    }
    v.to_byte()
  })
}

///|
/// 手排 AC-3 同步帧头 8 字节（4.4.1）：同步字、CRC1 = 0、fscod、frmsizecod、bsid、bsmod = 0、acmod、（按 acmod）cmixlev / surmixlev / dsurmod、lfeon、dialnorm = 0。
fn ac3w_head(
  fscod~ : Int32,
  code~ : Int32,
  bsid~ : Int32 = 8,
  acmod~ : Int32 = 7,
  lfe~ : Bool = true,
) -> Bytes {
  let fields : Array[(Int32, Int32)] = [
    (0x0B77, 16),
    (0, 16),
    (fscod, 2),
    (code, 6),
    (bsid, 5),
    (0, 3),
    (acmod, 3),
  ]
  if (acmod & 1) == 1 && acmod != 1 {
    fields.push((0, 2))
  }
  if (acmod & 4) != 0 {
    fields.push((0, 2))
  }
  if acmod == 2 {
    fields.push((0, 2))
  }
  fields.push((if lfe { 1 } else { 0 }, 1))
  fields.push((0, 5))
  ac3w_bits(fields)
}

///|
/// 手排 E-AC-3 子流头（E.1.2.2）：同步字、strmtyp、substreamid、frmsiz（11 位）、fscod、numblkscod（无条件）、acmod、lfeon、bsid、dialnorm、
/// compre〔compr〕、（acmod = 0）dialnorm2·compr2e〔compr2〕、（依赖子流）chanmape〔chanmap〕。
fn ac3w_sub(
  strmtyp~ : Int32 = 0,
  substreamid~ : Int32 = 0,
  frmsiz~ : Int32 = 255,
  fscod~ : Int32 = 0,
  numblkscod~ : Int32 = 3,
  acmod~ : Int32 = 2,
  lfe~ : Bool = false,
  bsid~ : Int32 = 16,
  dialnorm~ : Int32 = 0,
  compre~ : Int32 = 0,
  compr~ : Int32 = 0,
  dialnorm2~ : Int32 = 0,
  compr2e~ : Int32 = 0,
  compr2~ : Int32 = 0,
  chanmape~ : Int32 = 0,
  chanmap~ : Int32 = 0,
) -> Bytes {
  let fields : Array[(Int32, Int32)] = [
    (0x0B77, 16),
    (strmtyp, 2),
    (substreamid, 3),
    (frmsiz, 11),
    (fscod, 2),
    (numblkscod, 2),
    (acmod, 3),
    (if lfe { 1 } else { 0 }, 1),
    (bsid, 5),
    (dialnorm, 5),
    (compre, 1),
  ]
  if compre == 1 {
    fields.push((compr, 8))
  }
  if acmod == 0 {
    fields.push((dialnorm2, 5))
    fields.push((compr2e, 1))
    if compr2e == 1 {
      fields.push((compr2, 8))
    }
  }
  if strmtyp == 1 {
    fields.push((chanmape, 1))
    if chanmape == 1 {
      fields.push((chanmap, 16))
    }
  }
  ac3w_bits(fields)
}

///|
/// 头后补零到 len 字节。
fn ac3w_pad(head : Bytes, len~ : Int32) -> Bytes {
  head + Bytes::make(len - head.length(), b'\x00')
}

///|
/// 断言式取值：解析不出就让本条用例失败（不 panic，免得中止整轮）。
fn ac3w_expect_sub(b : Bytes) -> Ac3Sub raise {
  guard ac3_parse_eac3_sub(b) is Some(s) else {
    fail("expected E-AC-3 substream header")
  }
  s
}

///|
fn ac3w_expect_head(b : Bytes) -> Ac3Info raise {
  guard ac3_parse_ac3_head(b) is Some(i) else {
    fail("expected AC-3 sync header")
  }
  i
}

///|
fn ac3w_expect_step(o : Ac3FrameStep?) -> Ac3FrameStep raise {
  guard o is Some(s) else { fail("expected frame step") }
  s
}

///|
test "E-AC-3 子流头（E.1.2.2）：独立 0B 77 00 FF 34 80 00 与依赖 0B 77 40 FF 34 80 00 手排对照——48 kHz / 6 块 / 2/0 / 无 LFE / bsid 16 / 512 字节，只差 strmtyp" {
  // 手算独立：byte2 = 00 000 000（strmtyp 00、substreamid 000、frmsiz 高 3 位 000）；byte3 = FF（frmsiz 低 8 位 → 255 → (255 + 1) × 2 = 512 字节）；
  //   byte4 = 34 = 00 11 010 0（fscod 00、numblkscod 11、acmod 010、lfeon 0）；byte5 = 80 = 10000 000（bsid 10000 = 16、dialnorm 高 3 位）；
  //   byte6 = 00（dialnorm 低 2 位 00、compre 0、补零）
  let ind = ac3w_sub(frmsiz=255, fscod=0, numblkscod=3, acmod=2, lfe=false)
  assert_eq(ind, b"\x0B\x77\x00\xFF\x34\x80\x00")
  // 手算依赖：只把 strmtyp 改成 01 → byte2 = 01 000 000 = 0x40；末字节多一位 chanmape = 0（仍是 0x00）
  let dep = ac3w_sub(
    strmtyp=1,
    frmsiz=255,
    fscod=0,
    numblkscod=3,
    acmod=2,
    lfe=false,
  )
  assert_eq(dep, b"\x0B\x77\x40\xFF\x34\x80\x00")
  let i = ac3w_expect_sub(ind)
  assert_eq(
    (i.strmtyp, i.substreamid, i.size, i.sample_rate, i.acmod, i.lfe, i.blocks),
    (0, 0, 512L, 48000L, 2, false, 6),
  )
  let d = ac3w_expect_sub(dep)
  assert_eq(
    (d.strmtyp, d.substreamid, d.size, d.sample_rate, d.acmod, d.lfe, d.blocks),
    (1, 0, 512L, 48000L, 2, false, 6),
  )
}

///|
test "E-AC-3：numblkscod 无条件（依赖子流也有）→ 1/2/3/6 块；fscod 0/1/2 = 48k/44.1k/32k，fscod 11 保留（本版无半采样率）；strmtyp 2（AC-3 转来的独立流）与 3 保留不认" {
  // 手排 byte4：fscod 00、numblkscod 00/01/10、acmod 010、lfe 0 → 00 00 010 0 = 0x04、00 01 010 0 = 0x14、00 10 010 0 = 0x24（独立）
  assert_eq(ac3w_sub(numblkscod=0), b"\x0B\x77\x00\xFF\x04\x80\x00")
  assert_eq(ac3w_expect_sub(ac3w_sub(numblkscod=0)).blocks, 1)
  assert_eq(ac3w_expect_sub(ac3w_sub(numblkscod=1)).blocks, 2)
  assert_eq(ac3w_expect_sub(ac3w_sub(numblkscod=2)).blocks, 3)
  // 依赖子流同样读 numblkscod（E.1.2.2 没有「仅独立子流」条件）：手排 byte4 = 00 01 010 0 = 0x14 → 2 块、acmod 2、lfe 0、bsid 16
  let d2 = ac3w_sub(strmtyp=1, numblkscod=1)
  assert_eq(d2, b"\x0B\x77\x40\xFF\x14\x80\x00")
  let dd = ac3w_expect_sub(d2)
  assert_eq(
    (dd.blocks, dd.acmod, dd.lfe, dd.sample_rate),
    (2, 2, false, 48000L),
  )
  // 常规三档
  assert_eq(ac3w_expect_sub(ac3w_sub(fscod=1)).sample_rate, 44100L)
  assert_eq(ac3w_expect_sub(ac3w_sub(fscod=2)).sample_rate, 32000L)
  // fscod 11 保留：表 E.1.2 没有半采样率，不认
  assert_true(ac3_parse_eac3_sub(ac3w_sub(fscod=3)) is None)
  // strmtyp 2（AC-3 转来的独立流，另有 blkid / frmsizecod 字段）与 3 保留：本单不支持 / 不认
  assert_true(ac3_parse_eac3_sub(ac3w_sub(strmtyp=2)) is None)
  assert_true(ac3_parse_eac3_sub(ac3w_sub(strmtyp=3)) is None)
}

///|
test "E-AC-3 bsid（E.1.3.1.6）：本版 16；11–15 为向后兼容版本都认；9 / 10 / 17 / 31 不认。AC-3 bsid（4.4.2.1）：≤ 8 都认（0 / 1 / 6 / 8），9 / 10 / 11 / 16 不认" {
  assert_eq(ac3w_expect_sub(ac3w_sub(bsid=16)).blocks, 6)
  assert_eq(ac3w_expect_sub(ac3w_sub(bsid=11)).blocks, 6)
  assert_eq(ac3w_expect_sub(ac3w_sub(bsid=15)).blocks, 6)
  assert_true(ac3_parse_eac3_sub(ac3w_sub(bsid=9)) is None)
  assert_true(ac3_parse_eac3_sub(ac3w_sub(bsid=10)) is None)
  assert_true(ac3_parse_eac3_sub(ac3w_sub(bsid=17)) is None)
  assert_true(ac3_parse_eac3_sub(ac3w_sub(bsid=31)) is None)
  assert_eq(
    ac3w_expect_head(ac3w_head(fscod=0, code=16, bsid=8)).frame_len,
    512L,
  )
  assert_eq(
    ac3w_expect_head(ac3w_head(fscod=0, code=16, bsid=0)).frame_len,
    512L,
  )
  assert_eq(
    ac3w_expect_head(ac3w_head(fscod=0, code=16, bsid=6)).frame_len,
    512L,
  )
  assert_eq(
    ac3w_expect_head(ac3w_head(fscod=0, code=16, bsid=1)).frame_len,
    512L,
  )
  assert_true(ac3_parse_ac3_head(ac3w_head(fscod=0, code=16, bsid=9)) is None)
  assert_true(ac3_parse_ac3_head(ac3w_head(fscod=0, code=16, bsid=10)) is None)
  assert_true(ac3_parse_ac3_head(ac3w_head(fscod=0, code=16, bsid=11)) is None)
  assert_true(ac3_parse_ac3_head(ac3w_head(fscod=0, code=16, bsid=16)) is None)
}

///|
test "E-AC-3 其余头字段：compre = 1 跳 8 位 compr；acmod = 0（1+1）多 dialnorm2 / compr2e；依赖子流 chanmape = 1 跟 16 位 chanmap——这些字段不取值，但声明长度要装得下已读字段" {
  // compre = 1、compr = 0x5A：手排 byte6 = 00 1 01011（dialnorm 低 2 位 00、compre 1、compr 高 5 位 01011）= 0x2B；byte7 = compr 低 3 位 010 + 补零 = 0x40
  let wc = ac3w_sub(compre=1, compr=0x5A)
  assert_eq(wc, b"\x0B\x77\x00\xFF\x34\x80\x2B\x40")
  assert_eq(ac3w_expect_sub(wc).blocks, 6)
  // acmod = 0（1+1）：byte4 = 00 11 000 0 = 0x30；多 dialnorm2（5）与 compr2e（1）
  let w0 = ac3w_sub(acmod=0)
  assert_eq(w0, b"\x0B\x77\x00\xFF\x30\x80\x00\x00")
  let p0 = ac3w_expect_sub(w0)
  assert_eq((p0.acmod, p0.blocks), (0, 6))
  // 依赖子流 chanmape = 1 + chanmap = 0x0001（手排：…chanmape 1、chanmap 0000 0000 0000 0001）
  let cm = ac3w_sub(strmtyp=1, chanmape=1, chanmap=1)
  assert_eq(cm.length(), 9)
  let pc = ac3w_expect_sub(cm)
  assert_eq((pc.strmtyp, pc.size, pc.blocks), (1, 512L, 6))
}

///|
test "E-AC-3 反例：声明长度装不下已读字段 / 独立或依赖 substreamid 不合规 / 块数与所属独立不一致 / 截断 / 同步字错 → 不认" {
  // 头读到 bsid 止是 45 位 → 至少 6 字节：frmsiz 0 / 1（2 / 4 字节）不认，frmsiz 2（6 字节）装得下
  assert_true(ac3_parse_eac3_sub(ac3w_sub(frmsiz=0)) is None)
  assert_true(ac3_parse_eac3_sub(ac3w_sub(frmsiz=1)) is None)
  assert_eq(ac3w_expect_sub(ac3w_sub(frmsiz=2)).size, 6L)
  // 独立子流 substreamid ≠ 0（多节目的 1–7 号独立流）→ 不认
  assert_true(ac3_frame_begin(ac3w_sub(substreamid=1), avail=1200L) is None)
  // 依赖子流块数 / 采样率与所属独立不一致 → 组合证不出 → 帧信息 None
  let e1 = ac3w_expect_step(ac3_frame_begin(ac3w_sub(frmsiz=255), avail=2000L))
  let bad_blocks = ac3_frame_next(
    e1,
    ac3w_sub(strmtyp=1, frmsiz=9, numblkscod=0),
  )
  guard ac3_frame_next(bad_blocks, ac3w_sub(frmsiz=255)).info is None else {
    fail("块数不一致应证不出")
  }
  let bad_rate = ac3_frame_next(e1, ac3w_sub(strmtyp=1, frmsiz=9, fscod=1))
  guard ac3_frame_next(bad_rate, ac3w_sub(frmsiz=255)).info is None else {
    fail("采样率不一致应证不出")
  }
  // 依赖子流 substreamid 须从 0 起顺序编号（E.1.3.1.2）：第一个依赖就是 1 号 → 证不出
  let bad_id = ac3_frame_next(e1, ac3w_sub(strmtyp=1, substreamid=1, frmsiz=9))
  guard ac3_frame_next(bad_id, ac3w_sub(frmsiz=255)).info is None else {
    fail("依赖编号不合规应证不出")
  }
  // 截断：不足 6 字节 / 同步字错
  assert_true(
    ac3_parse_eac3_sub(ac3w_sub(frmsiz=255).clamped_view(end=5).to_owned())
    is None,
  )
  assert_true(ac3_parse_eac3_sub(b"\x0B\x78\x00\xFF\x34\x80\x00") is None)
}

///|
test "E-AC-3 帧：独立 + 依赖（同块数同采样率、编号 0 起）合成；有依赖时合计声道数不明 → None；依赖子流数上限 8；越界依赖→截断" {
  let e1 = ac3w_expect_step(ac3_frame_begin(ac3w_sub(frmsiz=255), avail=2000L))
  // 依赖：frmsiz 199 → 400 字节；acmod 7 + LFE
  let e2 = ac3_frame_next(
    e1,
    ac3w_sub(strmtyp=1, frmsiz=199, acmod=7, lfe=true),
  )
  let e3 = ac3_frame_next(e2, ac3w_sub(frmsiz=255))
  guard e3.info is Some(f3) else { fail("expected frame") }
  assert_eq(
    (f3.frame_len, f3.substreams, f3.blocks, f3.sample_rate),
    (912L, 2, 6, 48000L),
  )
  assert_true(f3.channels is None)
  // 单独立子流：channels = 2/0 + 无 LFE = 2
  guard ac3_frame_next(e1, ac3w_sub(frmsiz=255)).info is Some(f1) else {
    fail("expected frame")
  }
  assert_eq(f1.channels, Some(2))
  // 第二个依赖（编号 1）也合法 → 3 个子流；每个依赖 frmsiz 9 → (9 + 1) × 2 = 20 字节 → 512 + 20 + 20 = 552
  //（初版我写成 532，把 frmsiz 9 当成 10 字节；按 E.1.3.1.3 改正，产品不动）
  let e2b = ac3_frame_next(e1, ac3w_sub(strmtyp=1, substreamid=0, frmsiz=9))
  let e3b = ac3_frame_next(e2b, ac3w_sub(strmtyp=1, substreamid=1, frmsiz=9))
  guard ac3_frame_next(e3b, ac3w_sub(frmsiz=255)).info is Some(f3b) else {
    fail("expected frame")
  }
  assert_eq((f3b.substreams, f3b.frame_len), (3, 552L))
  // 独立 + 8 个依赖 = 9 个子流：超过上限 → 不再收、也不按已收的合成
  let mut st = e1
  for k in 0..<8 {
    st = ac3_frame_next(st, ac3w_sub(strmtyp=1, substreamid=k, frmsiz=9))
  }
  assert_eq(st.subs.length(), 9)
  let over = ac3_frame_next(st, ac3w_sub(strmtyp=1, substreamid=0, frmsiz=9))
  assert_true(over.info is None)
  assert_eq(over.need_at, -1L)
  // 依赖声明越过 avail：帧长 512 + 800 > 1200
  let big = ac3_frame_next(e1, ac3w_sub(strmtyp=1, frmsiz=399))
  assert_eq(big.size, 1312L)
}

///|
test "AC-3 帧头（4.4.1）：位域、保留值、帧长查表" {
  // 手排：0B 77 | 00 00 | 10（fscod 00、码 010000 = 16）| 40（bsid 01000、bsmod 000）| E1（acmod 111、cmix 00、sur 00、lfe 1）| 00
  let h = ac3w_head(fscod=0, code=16)
  assert_eq(h, b"\x0B\x77\x00\x00\x10\x40\xE1\x00")
  let info = ac3w_expect_head(h)
  assert_eq(
    (info.sample_rate, info.acmod, info.lfe, info.channels),
    (48000L, 7, true, Some(6)),
  )
  assert_eq(
    (info.frame_len, info.blocks, info.substreams, info.code),
    (512L, 6, 1, 16),
  )
  assert_eq(ac3w_expect_head(ac3w_head(fscod=1, code=0)).frame_len, 138L)
  assert_eq(ac3w_expect_head(ac3w_head(fscod=1, code=1)).frame_len, 140L)
  assert_eq(
    ac3w_expect_head(ac3w_head(fscod=2, code=37, acmod=1, lfe=false)).frame_len,
    3840L,
  )
  // 码 8 = 64 kbps 档 → 128 字 → 256 字节；码 17 与 16 同档 → 512
  assert_eq(ac3w_expect_head(ac3w_head(fscod=0, code=8)).frame_len, 256L)
  assert_eq(ac3w_expect_head(ac3w_head(fscod=0, code=17)).frame_len, 512L)
  // 保留值：fscod 3、frmsizecod 38 / 63、同步字错、不足 8 字节
  assert_true(ac3_parse_ac3_head(ac3w_head(fscod=3, code=16)) is None)
  assert_true(ac3_parse_ac3_head(ac3w_head(fscod=0, code=38)) is None)
  assert_true(ac3_parse_ac3_head(ac3w_head(fscod=0, code=63)) is None)
  assert_true(ac3_parse_ac3_head(b"\x0B\x78\x00\x00\x10\x40\xE1\x00") is None)
  assert_true(ac3_parse_ac3_head(h.clamped_view(end=7).to_owned()) is None)
}

///|
test "AC-3 帧长表 38×3 逐格对表 4.13（行 2818–2880 手抄）：码 31 @44.1 kHz 是 976（ac3_2 写 975 错）；48 kHz = 2 × 码率、32 kHz = 3 ×、44.1 kHz 两码 = floor / ceil" {
  // 表 4.13 手抄（列序：32 kHz、44.1 kHz、48 kHz；码率 kbit/s）
  let spec = [
    (32, 96, 69, 64),
    (32, 96, 70, 64),
    (40, 120, 87, 80),
    (40, 120, 88, 80),
    (48, 144, 104, 96),
    (48, 144, 105, 96),
    (56, 168, 121, 112),
    (56, 168, 122, 112),
    (64, 192, 139, 128),
    (64, 192, 140, 128),
    (80, 240, 174, 160),
    (80, 240, 175, 160),
    (96, 288, 208, 192),
    (96, 288, 209, 192),
    (112, 336, 243, 224),
    (112, 336, 244, 224),
    (128, 384, 278, 256),
    (128, 384, 279, 256),
    (160, 480, 348, 320),
    (160, 480, 349, 320),
    (192, 576, 417, 384),
    (192, 576, 418, 384),
    (224, 672, 487, 448),
    (224, 672, 488, 448),
    (256, 768, 557, 512),
    (256, 768, 558, 512),
    (320, 960, 696, 640),
    (320, 960, 697, 640),
    (384, 1152, 835, 768),
    (384, 1152, 836, 768),
    (448, 1344, 975, 896),
    (448, 1344, 976, 896),
    (512, 1536, 1114, 1024),
    (512, 1536, 1115, 1024),
    (576, 1728, 1253, 1152),
    (576, 1728, 1254, 1152),
    (640, 1920, 1393, 1280),
    (640, 1920, 1394, 1280),
  ]
  assert_eq(spec.length(), 38)
  // 逐格：产品表列序 [48 kHz, 44.1 kHz, 32 kHz] 对表 4.13 的三列；48 kHz 字数 = 码率 × 1000 × 1536 ÷ (48000 × 16) = 2 × 码率（精确）；32 kHz = 3 ×
  for code in 0..<38 {
    let (kbps, w32, w441, w48) = spec[code]
    assert_eq(
      (
        ac3_frame_words[code][0],
        ac3_frame_words[code][1],
        ac3_frame_words[code][2],
      ),
      (w48, w441, w32),
    )
    assert_eq(w48.to_int64(), kbps.to_int64() * 2L)
    assert_eq(w32.to_int64(), kbps.to_int64() * 3L)
    assert_eq(kbps, spec[code / 2 * 2].0)
  }
  // 按码率档（两码一档）：44.1 kHz 字数 = 码率 × 1536000 ÷ 705600；两码必须一个 floor 一个 ceil，或都落在 floor / ceil 内且 a ≤ b
  //（码 30/31：448 kbps → 975 余 168000 → 975 / 976；初版我把这段写在逐码循环里、按 code × 2 取档，取错，改正）
  for k in 0..<19 {
    let kbps = spec[k * 2].0.to_int64()
    let num = kbps * 1536000L
    let den = 705600L
    let fl = num / den
    let ce = if num % den == 0L { fl } else { fl + 1L }
    let a = spec[k * 2].2.to_int64()
    let b = spec[k * 2 + 1].2.to_int64()
    // 按档独立整算直接断言：偶码 = floor、奇码 = ceil（19 档无一档整除，ceil = floor + 1）；表 4.13 逐格仍由上面那段核
    assert_eq(a, fl)
    assert_eq(b, ce)
    assert_eq(b, fl + 1L)
    assert_true(a <= b)
    assert_eq(spec[k * 2 + 1].0, spec[k * 2].0)
  }
  // 448 kbps：448 × 1536000 = 688 128 000；÷ 705 600 = 975 余 168 000 → floor 975、ceil 976；表 4.13 码 30 = 975、码 31 = 976
  assert_eq(448L * 1536000L / 705600L, 975L)
  assert_eq(448L * 1536000L % 705600L, 168000L)
  assert_eq(spec[30].2, 975)
  assert_eq(spec[31].2, 976)
}

///|
test "AC-3 44.1 kHz 448 kbps 码 30/31 交替链（975 / 976 字 → 1950 / 1952 字节）：下一同步位置与时长手算" {
  let s30 = ac3w_expect_head(ac3w_head(fscod=1, code=30))
  let s31 = ac3w_expect_head(ac3w_head(fscod=1, code=31))
  assert_eq((s30.frame_len, s31.frame_len), (1950L, 1952L))
  // 手排原始字节：帧 0 码 30（1950 字节）、帧 1 码 31（1952 字节）、帧 2 码 30；同步位置 0 / 1950 / 3902；总长 5852
  let f30 = ac3w_pad(ac3w_head(fscod=1, code=30), len=1950)
  let f31 = ac3w_pad(ac3w_head(fscod=1, code=31), len=1952)
  let stream = f30 + f31 + f30
  assert_eq(stream.length(), 5852)
  // 下一同步位置手算：1950、3902；逐位置解析都得出来且与首帧同档
  assert_eq(stream[1950], b'\x0B')
  assert_eq(stream[1951], b'\x77')
  assert_eq(stream[3902], b'\x0B')
  assert_eq(stream[3903], b'\x77')
  let h1 = ac3w_expect_head(stream[1950:1958].to_owned())
  let h2 = ac3w_expect_head(stream[3902:3910].to_owned())
  assert_eq((h1.code, h1.frame_len), (31, 1952L))
  assert_eq((h2.code, h2.frame_len), (30, 1950L))
  assert_true(ac3_same(s30, s31))
  assert_true(ac3_same(s31, s30))
  // 链：3 帧 × 1536 采样 = 4608，字节 5852，正好结束 → 完整；时长 = 4608 / 44100，码率 = 5852 × 8 × 44100 / 4608 = 448 031
  let c = ac3_chain_new()
  ignore(ac3_chain_feed(c, s30, s30, at=0L, span=5852L))
  ignore(ac3_chain_feed(c, s30, s31, at=1950L, span=5852L))
  assert_false(ac3_chain_feed(c, s30, s30, at=3902L, span=5852L))
  assert_eq(
    (c.frames, c.samples, c.bytes, c.stop),
    (3L, 4608L, 5852L, ac3_stop_complete),
  )
  let r = ac3_report(container=Container::Ac3, file_size=5852L, layout={
    first: Some(s30),
    chain: Some(c),
    tags: [],
  })
  assert_eq(
    (r.duration.unwrap().units, r.duration.unwrap().timescale),
    (4608L, 44100L),
  )
  assert_eq(r.bitrate.unwrap(), 5852L * 8L * 44100L / 4608L)
  // 不同档（码 32 = 512 kbps）仍不一致
  let s32 = ac3w_expect_head(ac3w_head(fscod=1, code=32))
  assert_false(ac3_same(s30, s32))
}

///|
test "报告：首帧只含独立、后续帧出现依赖（或反过来）→ 合计声道数不明 → None；全程无依赖才报独立子流的声道数" {
  let ind = ac3w_expect_head(ac3w_head(fscod=0, code=16))
  // AC-3 恒单子流：channels Some(6)
  let c = ac3_chain_new()
  ignore(ac3_chain_feed(c, ind, ind, at=0L, span=1024L))
  ignore(ac3_chain_feed(c, ind, ind, at=512L, span=1024L))
  let r = ac3_report(container=Container::Ac3, file_size=1024L, layout={
    first: Some(ind),
    chain: Some(c),
    tags: [],
  })
  guard r.tracks[0] is Audio(a) else { fail("expected audio") }
  assert_eq((a.codec, a.channels), (Some("ac3"), Some(6)))
  // E-AC-3：首帧单独立（channels Some(2)），第二帧独立 + 依赖 → 整条轨的合计声道数不明
  guard ac3w_expect_step(ac3_frame_begin(ac3w_sub(frmsiz=255), avail=512L)).info
    is Some(ef1) else {
    fail("e")
  }
  let e1 = ac3w_expect_step(ac3_frame_begin(ac3w_sub(frmsiz=255), avail=2000L))
  guard ac3_frame_next(
      ac3_frame_next(e1, ac3w_sub(strmtyp=1, frmsiz=199, acmod=7, lfe=true)),
      ac3w_sub(frmsiz=255),
    ).info
    is Some(ef2) else {
    fail("e")
  }
  assert_eq(ef1.channels, Some(2))
  assert_true(ef2.channels is None)
  let ec = ac3_chain_new()
  ignore(ac3_chain_feed(ec, ef1, ef1, at=0L, span=1424L))
  ignore(ac3_chain_feed(ec, ef1, ef2, at=512L, span=1424L))
  let re = ac3_report(container=Container::Eac3, file_size=1424L, layout={
    first: Some(ef1),
    chain: Some(ec),
    tags: [],
  })
  guard re.tracks[0] is Audio(ea) else { fail("expected audio") }
  assert_eq(
    (ea.codec, ea.channels, ea.sample_rate),
    (Some("eac3"), None, Some(48000)),
  )
  // 反过来：首帧带依赖、后续不带 → 同样 None
  let ec2 = ac3_chain_new()
  ignore(ac3_chain_feed(ec2, ef2, ef2, at=0L, span=1424L))
  ignore(ac3_chain_feed(ec2, ef2, ef1, at=912L, span=1424L))
  let re2 = ac3_report(container=Container::Eac3, file_size=1424L, layout={
    first: Some(ef2),
    chain: Some(ec2),
    tags: [],
  })
  guard re2.tracks[0] is Audio(ea2) else { fail("expected audio") }
  assert_true(ea2.channels is None)
  // 全程单独立子流 → Some(2)
  let ec3 = ac3_chain_new()
  ignore(ac3_chain_feed(ec3, ef1, ef1, at=0L, span=1024L))
  ignore(ac3_chain_feed(ec3, ef1, ef1, at=512L, span=1024L))
  let re3 = ac3_report(container=Container::Eac3, file_size=1024L, layout={
    first: Some(ef1),
    chain: Some(ec3),
    tags: [],
  })
  guard re3.tracks[0] is Audio(ea3) else { fail("expected audio") }
  assert_eq(ea3.channels, Some(2))
}

///|
test "ac3_sniff：E-AC-3 真布局 / AC-3 正例；第二帧只露同步字或部分头 → 接受，明确坏头 → 拒；bsid 9 → Unknown；依赖子流打头 → Unknown" {
  let s = ac3w_pad(ac3w_sub(frmsiz=255), len=512)
  assert_eq(ac3_sniff(s + s), Some(Eac3))
  assert_eq(ac3_sniff(b"\x0B\x77\x00\xFF\x34\x80\x00\x00"), Some(Eac3))
  assert_eq(ac3_sniff(s + s.clamped_view(end=2).to_owned()), Some(Eac3))
  assert_eq(ac3_sniff(s + s.clamped_view(end=5).to_owned()), Some(Eac3))
  assert_true(ac3_sniff(s + Bytes::make(16, b'\x00')) is None)
  assert_true(
    ac3_sniff(s + ac3w_pad(ac3w_sub(frmsiz=255, fscod=1), len=8)) is None,
  )
  // 依赖子流打头（0B 77 40 …）→ 不是帧起点
  assert_true(ac3_sniff(ac3w_pad(ac3w_sub(strmtyp=1), len=512)) is None)
  // fscod 11 保留 / strmtyp 2（AC-3 转来）→ Unknown
  assert_true(ac3_sniff(ac3w_pad(ac3w_sub(fscod=3), len=16)) is None)
  assert_true(ac3_sniff(ac3w_pad(ac3w_sub(strmtyp=2), len=16)) is None)
  let f48 = ac3w_pad(ac3w_head(fscod=0, code=16), len=512)
  assert_eq(ac3_sniff(f48 + f48), Some(Ac3))
  assert_eq(ac3_sniff(f48 + f48.clamped_view(end=2).to_owned()), Some(Ac3))
  assert_eq(ac3_sniff(f48 + f48.clamped_view(end=5).to_owned()), Some(Ac3))
  assert_true(
    ac3_sniff(f48 + ac3w_pad(ac3w_head(fscod=1, code=0), len=138)) is None,
  )
  assert_true(ac3_sniff(f48 + Bytes::make(512, b'\x00')) is None)
  assert_true(ac3_sniff(ac3w_head(fscod=0, code=16, bsid=9)) is None)
  assert_eq(ac3_sniff(ac3w_head(fscod=0, code=16, bsid=0)), Some(Ac3))
  assert_true(ac3_sniff(f48.clamped_view(end=7).to_owned()) is None)
  assert_true(ac3_sniff(b"\xFF\xF1\x50\x80") is None)
  assert_true(ac3_sniff(b"ID3\x04\x00\x00\x00\x00\x00\x00") is None)
}

///|
test "读回不足一个头（帧头 < 8 字节 / 子流头 < 6 字节）的归类：预算已尽 → 6（预算耗尽），预算未尽 → 4（文件尾短读）；都不是坏头 3" {
  assert_eq(ac3_classify_short(0L), ac3_stop_budget)
  assert_eq(ac3_classify_short(-1L), ac3_stop_budget)
  assert_eq(ac3_classify_short(1L), ac3_stop_truncated)
  assert_eq(ac3_classify_short(1048576L), ac3_stop_truncated)
  assert_false(ac3_classify_short(0L) == ac3_stop_bad_header)
  assert_false(ac3_classify_short(1L) == ac3_stop_bad_header)
  // 2–7 字节的帧头在解析层本身就不出结果（不足 8 字节），不会借邻帧拼成头
  assert_true(
    ac3_parse_ac3_head(
      ac3w_head(fscod=0, code=16).clamped_view(end=7).to_owned(),
    )
    is None,
  )
  // 子流头 5 字节不出结果、6 字节能出（到 bsid 止 45 位）
  assert_true(
    ac3_parse_eac3_sub(ac3w_sub(frmsiz=255).clamped_view(end=5).to_owned())
    is None,
  )
  assert_eq(
    ac3w_expect_sub(ac3w_sub(frmsiz=255).clamped_view(end=6).to_owned()).blocks,
    6,
  )
  // 声明长度 2 字节 / 4 字节（frmsiz 0 / 1）装不下 45 位 → 不认；6 字节（frmsiz 2）装得下
  assert_true(ac3_parse_eac3_sub(ac3w_sub(frmsiz=0)) is None)
  assert_true(ac3_parse_eac3_sub(ac3w_sub(frmsiz=1)) is None)
  assert_eq(ac3w_expect_sub(ac3w_sub(frmsiz=2)).size, 6L)
}

///|
/// 手排 ID3v1 尾标：`TAG` + 125 个零（id3_parse_v1 只要 128 字节 + TAG 打头）。
fn ac3w_tag128() -> Bytes {
  b"TAG" + Bytes::make(125, b'\x00')
}

///|
test "嗅探在帧边界遇到 ID3v1 尾标：256 字节单帧（AC-3 48k 码 8 / E-AC-3 独立 frmsiz 127）+ 128 字节尾标全落头窗 → 认容器；截断 TAG / 任意垃圾 / TAG 后还有字节（帧内 TAG）→ 不认；sniff 只认容器不报标签" {
  let f256 = ac3w_pad(ac3w_head(fscod=0, code=8), len=256)
  assert_eq(f256.length(), 256)
  let s256 = ac3w_pad(ac3w_sub(frmsiz=127), len=256)
  assert_eq(s256.length(), 256)
  let tag = ac3w_tag128()
  assert_eq(tag.length(), 128)
  // 尾标恰好在帧边界、128 字节齐、后面没有字节（总长 384 全在头窗 512 内）→ 认
  assert_eq(ac3_sniff(f256 + tag), Some(Ac3))
  assert_eq(ac3_sniff(s256 + tag), Some(Eac3))
  // 截断的 TAG（不足 128）→ 不认
  assert_true(ac3_sniff(f256 + tag.clamped_view(end=100).to_owned()) is None)
  assert_true(ac3_sniff(f256 + b"TAG") is None)
  // 任意垃圾（不是同步字也不是 TAG）→ 不认
  assert_true(ac3_sniff(f256 + Bytes::make(128, b'\x00')) is None)
  assert_true(ac3_sniff(f256 + Bytes::make(128, b'\x55')) is None)
  // TAG 后面还有字节（帧内 TAG / 不是文件末尾）→ 不认
  assert_true(ac3_sniff(f256 + tag + Bytes::make(1, b'\x00')) is None)
  assert_true(ac3_sniff(s256 + tag + ac3w_sub(frmsiz=127)) is None)
  // 只给 TAG 的前 3 字节露头但数据总长不足 128：仍是截断 → 不认
  assert_true(ac3_sniff(f256 + tag.clamped_view(end=3).to_owned()) is None)
  // 第二帧正常接续（不是尾标）照旧认
  assert_eq(ac3_sniff(f256 + f256), Some(Ac3))
  assert_eq(ac3_sniff(s256 + s256), Some(Eac3))
}

///|
test "步进器：两帧各 512 的 E-AC-3——第一帧在 512 预读到下一帧独立头，本帧结束；第二帧直接复用预读、不再读；走完 1024 → 完整；内部计数与 Reader 请求分开" {
  let h = ac3w_pad(ac3w_sub(frmsiz=255), len=16)
  let w = ac3_walk_new(span=1024L)
  assert_eq(
    (w.at, w.span, w.chain.frames, w.chain.stop),
    (0L, 1024L, 0L, ac3_stop_running),
  )
  let need = ac3_walk_head(w, h)
  assert_eq(need, 512L)
  assert_eq(
    (w.chain.head_reads, w.chain.sub_reads, w.chain.frames),
    (1L, 0L, 0L),
  )
  assert_true(w.ahead is None)
  // 512 处读到的是下一帧的独立子流头 → 本帧结束、链 +1；这 16 字节存进 ahead，偏移 512
  let need2 = ac3_walk_sub(w, h)
  assert_eq(need2, -1L)
  assert_eq(
    (w.chain.frames, w.chain.bytes, w.chain.stop),
    (1L, 512L, ac3_stop_running),
  )
  assert_eq((w.at, w.ahead_at), (512L, 512L))
  guard w.ahead is Some(ab) else { fail("expected ahead") }
  assert_eq(ab.length(), 16)
  assert_eq((w.chain.head_reads, w.chain.sub_reads), (1L, 1L))
  // 第二帧：取头直接复用（ahead 清空、不读），avail = 512 = 声明长度 → 单子流帧直接喂链 → 正好结束 → 完整
  guard ac3_walk_take_head(w) is Some(ab2) else { fail("expected reuse") }
  assert_true(w.ahead is None)
  let need3 = ac3_walk_head(w, ab2)
  assert_eq(need3, -2L)
  assert_eq(
    (w.chain.stop, w.chain.frames, w.chain.samples, w.chain.bytes),
    (ac3_stop_complete, 2L, 3072L, 1024L),
  )
  assert_eq((w.chain.head_reads, w.chain.sub_reads), (2L, 1L))
  assert_eq(w.chain.saw_dependent, false)
  // 再取头：没有预读、也不会从 Reader 拿（白盒里根本没有 Reader）
  assert_true(ac3_walk_take_head(w) is None)
}

///|
test "步进器：独立 + 依赖 + 独立（512 + 20 + 512）：依赖收进本帧、独立头结束本帧并留给下一帧；链上带依赖 → saw_dependent" {
  let ind = ac3w_pad(ac3w_sub(frmsiz=255), len=16)
  let dep = ac3w_pad(
    ac3w_sub(strmtyp=1, substreamid=0, frmsiz=9, acmod=7, lfe=true),
    len=16,
  )
  let w = ac3_walk_new(span=2000L)
  assert_eq(ac3_walk_head(w, ind), 512L)
  assert_eq(ac3_walk_sub(w, dep), 532L)
  assert_eq(ac3_walk_sub(w, ind), -1L)
  assert_eq(
    (w.chain.frames, w.chain.bytes, w.chain.saw_dependent, w.chain.sub_reads),
    (1L, 532L, true, 2L),
  )
  assert_eq((w.at, w.ahead_at), (532L, 532L))
  guard w.first is Some(f) else { fail("first") }
  assert_eq((f.substreams, f.frame_len, f.channels), (2, 532L, None))
}

///|
test "步进器：第二帧头只读到 6–7 字节（AC-3 头短读）→ 不重复读：本帧按已收子流结束，短头留在 ahead 给下一帧起点，由壳按预算归类" {
  let ind = ac3w_pad(ac3w_sub(frmsiz=255), len=16)
  let short7 = ac3w_head(fscod=0, code=16).clamped_view(end=7).to_owned()
  let w = ac3_walk_new(span=1024L)
  assert_eq(ac3_walk_head(w, ind), 512L)
  assert_eq(ac3_walk_sub(w, short7), -1L)
  assert_eq((w.chain.frames, w.chain.stop), (1L, ac3_stop_running))
  assert_eq(w.ahead_at, 512L)
  guard w.ahead is Some(ab) else { fail("expected ahead") }
  assert_eq(ab.length(), 7)
  // 下一帧起点取头：复用这 7 字节，壳看到 < 8 → classify_short（预算尽 6 / 否则 4），不会再请求 Reader
  guard ac3_walk_take_head(w) is Some(ab2) else { fail("expected reuse") }
  assert_eq(ab2.length(), 7)
  // 壳看到 < 8 字节 → 按预算归类（预算尽 6 / 否则 4）；这里只核归类函数，实际 Reader 请求由记录型 Reader 黑盒核
  assert_eq(ac3_classify_short(0L), ac3_stop_budget)
  assert_eq(ac3_classify_short(9L), ac3_stop_truncated)
  // 6 字节的 E-AC-3 下一帧头能解析（45 位），不会被当短头
  let short6 = ac3w_sub(frmsiz=255).clamped_view(end=6).to_owned()
  let w2 = ac3_walk_new(span=1024L)
  assert_eq(ac3_walk_head(w2, ind), 512L)
  assert_eq(ac3_walk_sub(w2, short6), -1L)
  assert_eq((w2.chain.frames, w2.ahead_at), (1L, 512L))
}

///|
test "步进器：帧长超过剩余是截断（4）不是坏头（3）；头解析不出才是坏头；依赖声明越界 → 4 且 saw_dependent" {
  let ind = ac3w_pad(ac3w_sub(frmsiz=255), len=16)
  let w = ac3_walk_new(span=300L)
  assert_eq(ac3_walk_head(w, ind), -2L)
  assert_eq(w.chain.stop, ac3_stop_truncated)
  let w2 = ac3_walk_new(span=300L)
  assert_eq(ac3_walk_head(w2, ac3w_head(fscod=0, code=16)), -2L)
  assert_eq(w2.chain.stop, ac3_stop_truncated)
  // 坏头：同步字对但 fscod 保留
  let w3 = ac3_walk_new(span=2000L)
  assert_eq(ac3_walk_head(w3, ac3w_pad(ac3w_sub(fscod=3), len=16)), -2L)
  assert_eq(w3.chain.stop, ac3_stop_bad_header)
  // 依赖子流声明 800 字节、剩余只有 688 → 截断 4、saw_dependent（不拿先前主声道数当合计）
  let w4 = ac3_walk_new(span=1200L)
  assert_eq(ac3_walk_head(w4, ind), 512L)
  assert_eq(
    ac3_walk_sub(
      w4,
      ac3w_pad(ac3w_sub(strmtyp=1, frmsiz=399, acmod=7, lfe=true), len=16),
    ),
    -2L,
  )
  assert_eq(
    (w4.chain.stop, w4.chain.saw_dependent, w4.chain.frames),
    (ac3_stop_truncated, true, 0L),
  )
  guard w4.first is None else { fail("no frame fed") }
}

///|
test "步进器：多帧之后异常——首帧单独立（channels Some(2)），第二帧依赖编号错 / 块数冲突 / 超上限 / 收尾越界 → 链停、轨保留、声道数 None" {
  let ind = ac3w_pad(ac3w_sub(frmsiz=255), len=16)
  // 编号错：第二个独立流的第一个依赖编号是 1（应 0）→ 收尾合成不出 → 3
  let w = ac3_walk_new(span=2000L)
  assert_eq(ac3_walk_head(w, ind), 512L)
  assert_eq(ac3_walk_sub(w, ind), -1L)
  guard w.first is Some(f0) else { fail("first") }
  assert_eq(f0.channels, Some(2))
  guard ac3_walk_take_head(w) is Some(h1) else { fail("reuse") }
  assert_eq(ac3_walk_head(w, h1), 512L)
  assert_eq(
    ac3_walk_sub(
      w,
      ac3w_pad(ac3w_sub(strmtyp=1, substreamid=1, frmsiz=9), len=16),
    ),
    532L,
  )
  assert_eq(ac3_walk_sub(w, ind), -2L)
  assert_eq(
    (w.chain.stop, w.chain.frames, w.chain.saw_dependent),
    (ac3_stop_bad_header, 1L, true),
  )
  let r = ac3_report(container=Container::Eac3, file_size=2000L, layout={
    first: w.first,
    chain: Some(w.chain),
    tags: [],
  })
  guard r.tracks[0] is Audio(a) else { fail("expected audio") }
  assert_eq(
    (a.channels, a.sample_rate, a.codec, a.duration),
    (None, Some(48000), Some("eac3"), None),
  )
  // 块数冲突：依赖 1 块、独立 6 块 → 3
  let w2 = ac3_walk_new(span=2000L)
  assert_eq(ac3_walk_head(w2, ind), 512L)
  assert_eq(ac3_walk_sub(w2, ind), -1L)
  guard ac3_walk_take_head(w2) is Some(h2) else { fail("reuse") }
  assert_eq(ac3_walk_head(w2, h2), 512L)
  assert_eq(
    ac3_walk_sub(
      w2,
      ac3w_pad(ac3w_sub(strmtyp=1, numblkscod=0, frmsiz=9), len=16),
    ),
    532L,
  )
  assert_eq(ac3_walk_sub(w2, ind), -2L)
  assert_eq(
    (w2.chain.stop, w2.chain.saw_dependent),
    (ac3_stop_bad_header, true),
  )
  // 超上限：独立 + 8 个依赖后再来一个依赖 → 7
  let w3 = ac3_walk_new(span=4000L)
  assert_eq(ac3_walk_head(w3, ind), 512L)
  let mut need = 512L
  for k in 0..<8 {
    need = ac3_walk_sub(
      w3,
      ac3w_pad(ac3w_sub(strmtyp=1, substreamid=k, frmsiz=9), len=16),
    )
  }
  assert_eq(need, 672L)
  assert_eq(
    ac3_walk_sub(
      w3,
      ac3w_pad(ac3w_sub(strmtyp=1, substreamid=0, frmsiz=9), len=16),
    ),
    -2L,
  )
  assert_eq(
    (w3.chain.stop, w3.chain.saw_dependent, w3.chain.sub_reads),
    (ac3_stop_substream_overflow, true, 9L),
  )
  // 依赖声明越界（独立 512 + 依赖 688 = 1200 > 区间 1100）：sub 看到声明长度超出剩余就直接截断 4、saw_dependent，
  // 不等壳收尾（初版我在这里期望壳走收尾分支，核了 sub 的越界判定后改正——产品行为对、测试期望错）
  let w4 = ac3_walk_new(span=1100L)
  assert_eq(ac3_walk_head(w4, ind), 512L)
  assert_eq(
    ac3_walk_sub(
      w4,
      ac3w_pad(ac3w_sub(strmtyp=1, frmsiz=343, acmod=7, lfe=true), len=16),
    ),
    -2L,
  )
  assert_eq(
    (w4.chain.stop, w4.chain.saw_dependent, w4.chain.frames),
    (ac3_stop_truncated, true, 0L),
  )
}

///|
test "步进器：AC-3 帧头直接成帧（无子流）；44.1 kHz 码 30/31 交替链走完 5852 → 完整；头窗边界例子只列接线单（512 恰起 / 510 跨界由 Reader 黑盒核）" {
  let w = ac3_walk_new(span=1024L)
  assert_eq(ac3_walk_head(w, ac3w_head(fscod=0, code=16)), -1L)
  assert_eq(
    (w.chain.frames, w.at, w.chain.head_reads, w.chain.sub_reads),
    (1L, 512L, 1L, 0L),
  )
  let f30 = ac3w_pad(ac3w_head(fscod=1, code=30), len=1950)
  let f31 = ac3w_pad(ac3w_head(fscod=1, code=31), len=1952)
  let stream = f30 + f31 + f30
  let w2 = ac3_walk_new(span=5852L)
  assert_eq(ac3_walk_head(w2, stream[0:16].to_owned()), -1L)
  assert_eq(ac3_walk_head(w2, stream[1950:1966].to_owned()), -1L)
  assert_eq(ac3_walk_head(w2, stream[3902:3918].to_owned()), -2L)
  assert_eq(
    (w2.chain.stop, w2.chain.frames, w2.chain.samples, w2.chain.bytes),
    (ac3_stop_complete, 3L, 4608L, 5852L),
  )
}

///|
test "步进反例：依赖恰满区间（span 532 = 独立 512 + 依赖 20，sub.size == avail 不越界）→ 直接收尾喂链，不索要窗外头：1 帧 / 1536 采样 / 532 字节 / 声道未知 / 完整" {
  let ind = ac3w_pad(ac3w_sub(frmsiz=255), len=16)
  let dep = ac3w_pad(
    ac3w_sub(strmtyp=1, substreamid=0, frmsiz=9, acmod=7, lfe=true),
    len=16,
  )
  let w = ac3_walk_new(span=532L)
  assert_eq(ac3_walk_head(w, ind), 512L)
  // 等号：avail = 20 = 依赖声明长度 → 不是越界，也不该再要 532 处的头（那是文件末）
  assert_eq(ac3_walk_sub(w, dep), -2L)
  assert_eq(
    (w.chain.stop, w.chain.frames, w.chain.samples, w.chain.bytes),
    (ac3_stop_complete, 1L, 1536L, 532L),
  )
  assert_eq((w.chain.saw_dependent, w.at), (true, 532L))
  guard w.first is Some(f) else { fail("first") }
  assert_eq((f.channels, f.substreams), (None, 2))
  assert_true(w.ahead is None)
}

///|
test "步进反例：前面有完整帧、末帧两个依赖——恰满（1064）→ 两帧完整 4608 采样 / 声道未知；少一字节（1063）→ 4 截断、只留前帧、saw_dependent 仍置真" {
  let ind = ac3w_pad(ac3w_sub(frmsiz=255), len=16)
  let dep0 = ac3w_pad(
    ac3w_sub(strmtyp=1, substreamid=0, frmsiz=9, acmod=7, lfe=true),
    len=16,
  )
  let dep1 = ac3w_pad(
    ac3w_sub(strmtyp=1, substreamid=1, frmsiz=9, acmod=7, lfe=true),
    len=16,
  )
  // 恰满：512 + (512 + 20 + 20) = 1064
  let w = ac3_walk_new(span=1064L)
  assert_eq(ac3_walk_head(w, ind), 512L)
  assert_eq(ac3_walk_sub(w, ind), -1L)
  assert_eq((w.chain.frames, w.chain.saw_dependent), (1L, false))
  guard ac3_walk_take_head(w) is Some(h1) else { fail("reuse") }
  assert_eq(ac3_walk_head(w, h1), 512L)
  assert_eq(ac3_walk_sub(w, dep0), 532L)
  assert_eq(ac3_walk_sub(w, dep1), -2L)
  // 两帧各 6 块 → 2 × 1536 = 3072 采样（初版我写成 3 帧的 4608，改正；依赖不另算播放时间）
  assert_eq(
    (w.chain.stop, w.chain.frames, w.chain.samples, w.chain.bytes),
    (ac3_stop_complete, 2L, 3072L, 1064L),
  )
  assert_eq((w.chain.saw_dependent, w.at), (true, 1064L))
  guard w.first is Some(f) else { fail("first") }
  assert_eq(f.channels, Some(2))
  let r = ac3_report(container=Container::Eac3, file_size=1064L, layout={
    first: w.first,
    chain: Some(w.chain),
    tags: [],
  })
  guard r.tracks[0] is Audio(a) else { fail("expected audio") }
  assert_eq(
    (a.channels, r.duration.unwrap().units, r.duration.unwrap().timescale),
    (None, 3072L, 48000L),
  )
  // 少一字节：第二个依赖声明 20 > 剩余 11 → 4 截断；前一帧已喂（1 帧）；saw_dependent 为真，不拿首帧 2 声道冒充
  let w2 = ac3_walk_new(span=1063L)
  assert_eq(ac3_walk_head(w2, ind), 512L)
  assert_eq(ac3_walk_sub(w2, ind), -1L)
  guard ac3_walk_take_head(w2) is Some(h2) else { fail("reuse") }
  assert_eq(ac3_walk_head(w2, h2), 512L)
  assert_eq(ac3_walk_sub(w2, dep0), 532L)
  assert_eq(ac3_walk_sub(w2, dep1), -2L)
  assert_eq(
    (w2.chain.stop, w2.chain.frames, w2.chain.saw_dependent),
    (ac3_stop_truncated, 1L, true),
  )
  let r2 = ac3_report(container=Container::Eac3, file_size=1063L, layout={
    first: w2.first,
    chain: Some(w2.chain),
    tags: [],
  })
  guard r2.tracks[0] is Audio(a2) else { fail("expected audio") }
  assert_eq((a2.channels, a2.duration), (None, None))
}

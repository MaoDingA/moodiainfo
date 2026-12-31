// MXF 白盒测试：内存里按 ST 377-1:2019 手排一个 OP1a 形状的文件（Partition Pack、[KLV Fill]、Primer Pack、Preface、
// ContentStorage、Material Package / Source Package、Timeline Track、Sequence、SourceClip、Multiple Descriptor →
// CDCI / Wave 描述符、EssenceContainerData）。所有长度 / 标签 / UL 逐字节手算，UL 直接抄 Annex H 原文
// （spec/st377-1.txt 10420+；3D.07 抄 10734），不复用产品常量造正例；测试预期不由生产函数反推。
// 字节序一律大端（ST 377-1 6.4）；Set 键 16 字节（Table 16：b13=01、b14=01、b15=kind、b16=00），Set 用 BER 长格式长度、
// 项用 2 字节长度（键字节 6 = 53h）；13h 只对 Table 17 允许的 Set（Package Marker 60h）做正例。
// Array / Batch 头一律 8 字节（项数 4 + 项长 4）+ 16n（行 6974、8554）。
// 走查的真实读取编排（async）在黑盒 src/mxf_test.mbt 里用受控 Reader 走公开 probe（白盒包不能 async test：
// 需在 moon.pkg 加 `import { "moonbitlang/core/async" } for "wbtest"`，该文件不在本单授权内）。

///|
fn mxft_be(v : Int64, n~ : Int32) -> Bytes {
  let out : Array[Byte] = []
  for i in 0..<n {
    out.push(((v >> ((n - 1 - i) * 8)) & 0xFFL).to_int().to_byte())
  }
  Bytes::from_array(out)
}

///|
/// BER 长格式（最短字节数 n ≥ 1：1 / 2 / 3 / 4 字节）。
fn mxft_ber(len : Int32) -> Bytes {
  let n = if len < 256 {
    1
  } else if len < 65536 {
    2
  } else if len < 16777216 {
    3
  } else {
    4
  }
  Bytes::from_array([(0x80 + n).to_byte()]) + mxft_be(len.to_int64(), n~)
}

///|
fn mxft_klv(key : Bytes, value : Bytes) -> Bytes {
  key + mxft_ber(value.length()) + value
}

///|
/// Instance UID（16 字节，末字节区分）。
fn mxft_um(i : Int32) -> Bytes {
  Bytes::make(15, b'\x00') + Bytes::from_array([i.to_byte()])
}

///|
/// Instance UID（末两字节区分）：预算实证要上千个不重复的描述符，末一字节不够用。
fn mxft_um_wide(i : Int32) -> Bytes {
  Bytes::make(14, b'\x00') +
  Bytes::from_array([(i / 256).to_byte(), (i % 256).to_byte()])
}

///|
/// UMID（32 字节，末字节区分）。
fn mxft_umid(i : Int32) -> Bytes {
  Bytes::from_array([
    0x06, 0x0A, 0x2B, 0x34, 0x01, 0x01, 0x01, 0x05, 0x01, 0x01, 0x0D,
  ]) +
  Bytes::make(20, b'\x00') +
  Bytes::from_array([i.to_byte()])
}

///|
/// 十六进制串（恰 32 个字符 = 16 字节）→ 字节；长度不对返回空串，由测试断言抓出来。
fn mxft_ul(hex : String) -> Bytes {
  if hex.length() != 32 {
    return b""
  }
  let out : Array[Byte] = []
  let mut i = 0
  while i + 1 < hex.length() {
    let hi = hex[i].to_int()
    let lo = hex[i + 1].to_int()
    let hv = if hi >= 'a'.to_int() {
      hi - 'a'.to_int() + 10
    } else {
      hi - '0'.to_int()
    }
    let lv = if lo >= 'a'.to_int() {
      lo - 'a'.to_int() + 10
    } else {
      lo - '0'.to_int()
    }
    out.push((hv * 16 + lv).to_byte())
    i = i + 2
  }
  Bytes::from_array(out)
}

///|
/// 项：2 字节标签 + 2 字节长度 + 值。
fn mxft_item(tag : Int32, value : Bytes) -> Bytes {
  mxft_be(tag.to_int64(), n=2) + mxft_be(value.length().to_int64(), n=2) + value
}

///|
/// 项（13h 编码）：2 字节标签 + BER 长度 + 值。
fn mxft_item_ber(tag : Int32, value : Bytes) -> Bytes {
  mxft_be(tag.to_int64(), n=2) + mxft_ber(value.length()) + value
}

///|
/// 强引用数组 / 批：项数 4 + 项长 4（= 16）+ n×16（Array 与 Batch 同形，行 6974 / 8554）。
/// count_override ≥ 0：批头声明的项数与实际不符（反例）。
fn mxft_refs(ums : Array[Bytes], count_override~ : Int32 = -1) -> Bytes {
  let declared = if count_override >= 0 { count_override } else { ums.length() }
  let mut out = mxft_be(declared.to_int64(), n=4) + mxft_be(16, n=4)
  for u in ums {
    out = out + u
  }
  out
}

///|
/// 项长不是 16 的批（反例用）。
fn mxft_refs_bad_len(ums : Array[Bytes], item_len~ : Int32) -> Bytes {
  let mut out = mxft_be(ums.length().to_int64(), n=4) +
    mxft_be(item_len.to_int64(), n=4)
  for u in ums {
    out = out + u
  }
  out
}

///|
/// 结构 Set：键 `06 0E 2B 34 02 mm 01 01 0D 01 01 01 01 01 <kind> 00`（Table 16；mm = 53h 或 13h）+ BER 长度 + 项。
fn mxft_set_with(mode : Int32, kind : Int32, items : Array[Bytes]) -> Bytes {
  let key = Bytes::from_array([
    0x06,
    0x0E,
    0x2B,
    0x34,
    0x02,
    mode.to_byte(),
    0x01,
    0x01,
    0x0D,
    0x01,
    0x01,
    0x01,
    0x01,
    0x01,
    kind.to_byte(),
    0x00,
  ])
  let mut body = b""
  for it in items {
    body = body + it
  }
  mxft_klv(key, body)
}

///|
fn mxft_set(kind : Int32, items : Array[Bytes]) -> Bytes {
  mxft_set_with(0x53, kind, items)
}

///|
/// 项流半截（反例）：BER 按完整值长声明，值从末尾截掉 `cut` 字节。
fn mxft_set_trunc(kind : Int32, items : Array[Bytes], cut~ : Int32) -> Bytes {
  let key = Bytes::from_array([
    0x06,
    0x0E,
    0x2B,
    0x34,
    0x02,
    0x53,
    0x01,
    0x01,
    0x0D,
    0x01,
    0x01,
    0x01,
    0x01,
    0x01,
    kind.to_byte(),
    0x00,
  ])
  let mut body = b""
  for it in items {
    body = body + it
  }
  let full = body.length()
  key + mxft_ber(full) + body[0:full - cut].to_owned()
}

///|
/// 与 CDCI 事实全同的描述符（给定 Instance UID / Sample Rate / Frame Layout），预算实证用。
fn mxft_same_cdci(
  um : Bytes,
  sample_num~ : Int64,
  sample_den~ : Int64,
  layout~ : Int32,
) -> Bytes {
  mxft_set(0x28, [
    mxft_item(0x3C0A, um),
    mxft_item(0x3006, mxft_be(2, n=4)),
    mxft_item(0x3001, mxft_be(sample_num, n=4) + mxft_be(sample_den, n=4)),
    mxft_item(0x3002, mxft_be(250, n=8)),
    mxft_item(0x3004, mxft_gc_picture_ul()),
    mxft_item(0x320C, Bytes::from_array([layout.to_byte()])),
    mxft_item(0x3203, mxft_be(1920, n=4)),
    mxft_item(0x3202, mxft_be(1080, n=4)),
  ])
}

///|
/// 与 `mxft_umid` 前 16 字节全同、只差后段（末两字节 = k）的 UMID：`mxf_um_hash` 只哈希前 16 字节 → 全落一桶。
fn mxft_umid_tail(k : Int32) -> Bytes {
  // mxf5 19:11 更正：原写 11 + 18 + 2 = 31 字节，mxf_opt_umid 要恰 32 → 包 UMID 读成 None；改 19 个零凑足 32
  Bytes::from_array([
    0x06, 0x0A, 0x2B, 0x34, 0x01, 0x01, 0x01, 0x05, 0x01, 0x01, 0x0D,
  ]) +
  Bytes::make(19, b'\x00') +
  Bytes::from_array([(k / 256).to_byte(), (k % 256).to_byte()])
}

///|
/// 31 字节的坏 UMID 反例（mxf5 首败原件）：产品必须拒（mxf_opt_umid → None），不能当 UMID 用。
fn mxft_umid_tail31(k : Int32) -> Bytes {
  Bytes::from_array([
    0x06, 0x0A, 0x2B, 0x34, 0x01, 0x01, 0x01, 0x05, 0x01, 0x01, 0x0D,
  ]) +
  Bytes::make(18, b'\x00') +
  Bytes::from_array([(k / 256).to_byte(), (k % 256).to_byte()])
}

///|
/// 对照组 UMID：把 k 放进第 9–10 字节（前 16 字节内）→ 不同哈希桶。
fn mxft_umid_distinct(k : Int32) -> Bytes {
  Bytes::from_array([
    0x06,
    0x0A,
    0x2B,
    0x34,
    0x01,
    0x01,
    0x01,
    0x05,
    (k / 256).to_byte(),
    (k % 256).to_byte(),
    0x0D,
  ]) +
  Bytes::make(21, b'\x00')
}

///|
/// 同哈希桶的 Instance UID：首 8 字节 = k、末 8 字节 = k ^ 0x55 → `mxf_um_hash` = 0x55 ^ 16，全落一桶。
fn mxft_um_bucket(k : Int32) -> Bytes {
  let hi : Array[Byte] = [
    0,
    0,
    0,
    0,
    (k / 256).to_byte(),
    (k % 256).to_byte(),
    0,
    0,
  ]
  let lo : Array[Byte] = [
    0,
    0,
    0,
    0,
    ((k / 256) ^ 0x55).to_byte(),
    (k % 256).to_byte(),
    0,
    0,
  ]
  Bytes::from_array(hi) + Bytes::from_array(lo)
}

///|
/// Primer Pack：键 Table 13（16 字节），值 = 项数 + 项长 18 + n×(标签 2 + UL 16)。
/// count_override ≥ 0：批头条目数与实际不符（反例）。
fn mxft_primer(
  entries : Array[(Int32, Bytes)],
  count_override~ : Int32 = -1,
) -> Bytes {
  let key = Bytes::from_array([
    0x06, 0x0E, 0x2B, 0x34, 0x02, 0x05, 0x01, 0x01, 0x0D, 0x01, 0x02, 0x01, 0x01,
    0x05, 0x01, 0x00,
  ])
  let declared = if count_override >= 0 {
    count_override
  } else {
    entries.length()
  }
  let mut body = mxft_be(declared.to_int64(), n=4) + mxft_be(18, n=4)
  for e in entries {
    body = body + mxft_be(e.0.to_int64(), n=2) + e.1
  }
  mxft_klv(key, body)
}

///|
/// KLV Fill Item（6.3.3，行 1887–1896）：键 `06 0E 2B 34 01 01 01 vv 03 01 02 10 01 00 00 00`，值全 0；version 1 / 2 都合法。
fn mxft_fill(version : Int32, len : Int32) -> Bytes {
  let key = Bytes::from_array([
    0x06,
    0x0E,
    0x2B,
    0x34,
    0x01,
    0x01,
    0x01,
    version.to_byte(),
    0x03,
    0x01,
    0x02,
    0x10,
    0x01,
    0x00,
    0x00,
    0x00,
  ])
  key + mxft_ber(len) + Bytes::make(len, b'\x00')
}

///|
/// Header Partition Pack（Table 4 / 5 / 6；键字节 14 = 02 头分区、15 = 04 closed & complete）。
/// 值 104 字节（88 + 16×1）：Major@0 Minor@2 KAG@4 This@8 Prev@16 Footer@24 HeaderByteCount@32 IndexByteCount@40
/// IndexSID@48 BodyOffset(UInt64)@52 BodySID@60 OP@64 批项数@80 项长@84 首项@88。
fn mxft_partition(
  header_len~ : Int32,
  essence_ul~ : Bytes,
  footer~ : Int64,
  op_not_1a~ : Bool,
  batch_count~ : Int32,
  pack_len_override~ : Int64,
) -> Bytes {
  let key = Bytes::from_array([
    0x06, 0x0E, 0x2B, 0x34, 0x02, 0x05, 0x01, 0x01, 0x0D, 0x01, 0x02, 0x01, 0x01,
    0x02, 0x04, 0x00,
  ])
  // Table 9：06 0E 2B 34 | 04 01 01 vv | 0D 01 02 01 | b13 b14 b15 b16 → 01 01 09 00（OP1a：单项、单包、bit0=1）
  let op1a = if op_not_1a {
    mxft_ul("060e2b34040101010d01020102010900") // 字节 13 = 02：播放列表项，不是 OP1a
  } else {
    mxft_ul("060e2b34040101010d01020101010900")
  }
  let value = mxft_be(1, n=2) +
    mxft_be(3, n=2) +
    mxft_be(1, n=4) +
    mxft_be(0, n=8) +
    mxft_be(0, n=8) +
    mxft_be(footer, n=8) +
    mxft_be(header_len.to_int64(), n=8) +
    mxft_be(0, n=8) +
    mxft_be(0, n=4) +
    mxft_be(0, n=8) + // BodyOffset UInt64
    mxft_be(1, n=4) +
    op1a +
    mxft_be(batch_count.to_int64(), n=4) +
    mxft_be(16, n=4) +
    essence_ul
  if pack_len_override >= 0L {
    key + Bytes::from_array([0x88]) + mxft_be(pack_len_override, n=8) + value
  } else {
    // 值长度 104 由测试核（构造器不能 raise）
    mxft_klv(key, value)
  }
}

///|
/// 分区包总长（无 pack_len_override）：16 键 + 2 长度字段（81 68）+ 104 值 = 122。
fn mxft_meta_at() -> Int32 {
  122
}

///|
/// Primer：本测试用到的全部静态标签 → UL（逐条抄 Annex H，每个恰 16 字节；任何一个不对就返回空串让测试炸出来）。
fn mxft_primer_all(
  without_track_id~ : Bool,
  extra~ : Array[(Int32, Bytes)],
  count_override~ : Int32 = -1,
  drop_3d06~ : Bool = false,
  drop_3006~ : Bool = false,
) -> Bytes {
  let entries : Array[(Int32, Bytes)] = []
  entries.push((0x3C0A, mxft_ul("060e2b34010101010101150200000000"))) // Instance UID 3C.0A（10727）
  entries.push((0x3B03, mxft_ul("060e2b34010101020601010402010000"))) // Preface → Content Storage（10700）
  entries.push((0x1901, mxft_ul("060e2b34010101020601010405010000"))) // ContentStorage Packages（10541）
  entries.push((0x1902, mxft_ul("060e2b34010101020601010405020000"))) // ContentStorage EssenceContainerData（10542）
  entries.push((0x2701, mxft_ul("060e2b34010101020601010601000000"))) // ECD Linked Package UID（10599）
  // mxf5 更正：原字串 "060e2b34010101010401030404000000" 多一个 01、少一个 04（解出 06.0E.2B.34.01.01.01.01.04.01.03.04.04），
  // 对不上 Annex H 行 10780 原文 06.0E.2B.34.01.01.01.04.01.03.04.04.00.00.00.00 —— 以前没人解析 3F.07 所以没暴露
  entries.push((0x3F07, mxft_ul("060e2b34010101040103040400000000"))) // ECD BodySID（10780；A.5 行 6868–6871，UInt32，0 = 外部）
  entries.push((0x4401, mxft_ul("060e2b34010101010101151000000000"))) // Package UID（10795）
  entries.push((0x4402, mxft_ul("060e2b34010101010103030201000000"))) // Package Name（10796）
  entries.push((0x4403, mxft_ul("060e2b34010101020601010406050000"))) // Package Tracks（10797）
  entries.push((0x4701, mxft_ul("060e2b34010101020601010402030000"))) // SourcePackage Descriptor（10808）
  entries.push((0x3F01, mxft_ul("060e2b340101010406010104060b0000"))) // Multiple Descriptor SubDescriptor UIDs（10777）
  if !without_track_id {
    entries.push((0x4801, mxft_ul("060e2b34010101020107010100000000"))) // Track ID（10809）
  }
  entries.push((0x4802, mxft_ul("060e2b34010101020107010201000000"))) // Track Name（10810）
  entries.push((0x4803, mxft_ul("060e2b34010101020601010402040000"))) // Track → Sequence（10811）
  entries.push((0x4B01, mxft_ul("060e2b34010101020530040500000000"))) // Edit Rate（10824）
  entries.push((0x0201, mxft_ul("060e2b34010101020407010000000000"))) // Data Definition（10482）
  entries.push((0x0202, mxft_ul("060e2b34010101020702020101030000"))) // Sequence Duration（10483）
  entries.push((0x1001, mxft_ul("060e2b34010101020601010406090000"))) // Structural Components（10511）
  entries.push((0x1101, mxft_ul("060e2b34010101020601010301000000"))) // SourceClip → Source Package（10512）
  entries.push((0x1102, mxft_ul("060e2b34010101020601010302000000"))) // SourceClip → Source Track（10513）
  entries.push((0x1201, mxft_ul("060e2b34010101020702010301040000"))) // Start Position（10525）
  entries.push((0x3006, mxft_ul("060e2b34010101050601010305000000"))) // Linked Track ID（10607）
  entries.push((0x3001, mxft_ul("060e2b34010101010406010100000000"))) // Sample Rate（10603）
  entries.push((0x3002, mxft_ul("060e2b34010101010406010200000000"))) // Container Duration（10604）
  entries.push((0x3004, mxft_ul("060e2b34010101020601010401020000"))) // Essence Container（10605）
  entries.push((0x3202, mxft_ul("060e2b34010101010401050201000000"))) // Stored Height（10610）
  entries.push((0x3203, mxft_ul("060e2b34010101010401050202000000"))) // Stored Width（10611）
  entries.push((0x3204, mxft_ul("060e2b34010101010401050107000000"))) // Sampled Height（10612）
  entries.push((0x3205, mxft_ul("060e2b34010101010401050108000000"))) // Sampled Width（10613）
  entries.push((0x3208, mxft_ul("060e2b3401010101040105010b000000"))) // DisplayHeight（10625）
  entries.push((0x3209, mxft_ul("060e2b3401010101040105010c000000"))) // DisplayWidth（10626）
  entries.push((0x3D01, mxft_ul("060e2b34010101040402030304000000"))) // Quantization bits（10728）
  entries.push((0x3D03, mxft_ul("060e2b34010101050402030101010000"))) // Audio sampling rate（10730）
  entries.push((0x3D07, mxft_ul("060e2b34010101050402010104000000"))) // Channel Count（10734）
  entries.push((0x3D06, mxft_ul("060e2b34010101020402040200000000"))) // Sound Essence Coding（10733）
  entries.push((0x320C, mxft_ul("060e2b34010101010401030104000000"))) // Frame Layout（10629）
  entries.push((0x3201, mxft_ul("060e2b34010101020401060100000000"))) // Picture Essence Coding 32.01（10609，行 8747）；30.01 上面已有
  for e in extra {
    entries.push(e)
  }
  // primer_drop_3d06 / primer_drop_3006：从 Primer 去掉该标签（Set 里仍写这一项 → 本地有项但 Primer 无映射）
  let kept : Array[(Int32, Bytes)] = []
  for e in entries {
    if (drop_3d06 && e.0 == 0x3D06) || (drop_3006 && e.0 == 0x3006) {
      continue
    }
    kept.push(e)
  }
  for e in kept {
    if e.1.length() != 16 {
      return b""
    }
  }
  mxft_primer(kept, count_override~)
}

///|
/// UTF-16BE 串。
fn mxft_text(s : String) -> Bytes {
  let out : Array[Byte] = []
  for cp in s {
    let c = cp.to_int()
    out.push(((c >> 8) & 0xFF).to_byte())
    out.push((c & 0xFF).to_byte())
  }
  Bytes::from_array(out)
}

///|
/// BWF 本质容器标签（ST 382 Table 6：字节 13 = 02、14 = 06、15 = 01、16 = 00；字节 1–12 由 ST 379 定义，测试用占位形状）。
fn mxft_bwf_ul() -> Bytes {
  mxft_ul("060e2b34040101010d01030102060100")
}

///|
/// 通用容器图像本质标签（测试占位形状，产品只报 codec_id 不解释）。
fn mxft_gc_picture_ul() -> Bytes {
  mxft_ul("060e2b34040101010d01030102010100")
}

///|
priv struct MxftOpts {
  mut no_track_id_tag : Bool // Primer 与轨里都去掉 48.01
  mut dup_sp_video_um : Bool // SP 第二条轨用视频轨的 Instance UID
  mut unknown_set : Bool // 插一个不认识的 Set 种类（0x60，53h）
  mut bad_ber_set : Bool // Preface 的 Set 长度用不定长 0x80
  mut order_scrambled : Bool // 描述符 / 源包 / 素材包乱序
  mut mp_self_ref : Bool // 素材包 SourceClip 指回素材包自己（环）
  mut video_with_channels : Bool // 视频描述符里混进 Channel Count
  mut audio_with_dims : Bool // 音频描述符里混进 Stored 尺寸
  mut no_dims : Bool // 视频描述符没有任何尺寸
  mut sampled_only : Bool // 视频描述符只有 Sampled 尺寸
  mut orphan_desc : Bool // SP 的 47.01 指向不存在的 Instance UID
  mut dup_desc_ref : Bool // Multiple 的 3F.01 把 CDCI 列两次
  mut conflict_desc : Bool // 两个 CDCI 都 Linked Track ID = 2
  mut single_desc_no_link : Bool // 源包只剩音频轨 + Wave 没有 30.06（单轨单描述）
  mut marker_13h : Bool // 追加一个 13h 的 Package Marker（60h），含 BER 项长的大项
  mut op_not_1a : Bool // 分区包 OP UL 字节 13 = 02（非 OP1a）
  mut no_ecd : Bool // 没有 EssenceContainerData
  mut bad_array_item_len : Bool // 源包 Tracks 数组的项长写成 32
  mut fill_len : Int32 // 分区包与 Primer 之间的 Fill 值长度（-1 = 无）
  mut fill_version : Int32 // Fill 键字节 8：1 或 2
  mut batch_count : Int32 // 分区包本质容器批项数（正例 1；2 = 与值长不符）
  mut header_bytes_override : Int64 // 分区包 HeaderByteCount 覆写（-1 = 按实际）
  mut pack_len_override : Int64 // 分区包 BER 长度覆写（-1 = 按实际）
  // —— mxf2 新增 ——
  mut conflict_ba : Bool // 3F.01 顺序 BA：[CDCI2(720×576), CDCI, Wave]
  mut conflict_aba : Bool // 3F.01 顺序 ABA：[CDCI, CDCI2, CDCI, Wave]
  mut identical_desc : Bool // 3F.01 多列一个与 CDCI 事实全同的 CDCI3（UM 34）
  mut third_pkg : Bool // 再加两个源包（UM 40 / 41，CS 里列出）都指向同一个 Multiple Descriptor
  mut invalid_linked : Bool // Wave 的 30.06 写成 9（本包没有轨 9）
  mut direct_wave_no_link : Bool // 源包只剩音频轨，47.01 直指 Wave（不经 Multiple），Wave 没有 30.06
  mut primer_dup_tag : Bool // Primer 里 0x4801 出现两次、UL 不同
  mut primer_dup_same : Bool // Primer 里 0x4801 出现两次、UL 相同
  mut dup_prop_diff : Bool // CDCI 里 32.03 出现两次、值不同（1920 / 720）
  mut dup_prop_same : Bool // CDCI 里 32.03 出现两次、值相同
  mut orphan_pkg : Bool // ContentStorage 的 Packages 批只列素材包（源包孤立）
  mut cs_ref_bad : Bool // Preface 的 3B.03 指向不存在的 UM(50)
  mut frame_layout : Int32 // CDCI 的 32.0C：-1 不写；0–4 照写
  mut big_dims : Bool // CDCI Stored 70000 × 40000
  mut sound_coding : Int32 // Wave 的 3D.06：0 不写；1 缺省非压缩 UL；2 其它 UL；3 中段错一字节；4 只有 12 字节
  mut channel_len : Int32 // Wave 的 3D.07 字节数（4 正例；2 反例）
  mut quant_len : Int32 // Wave 的 3D.01 字节数（4 正例；2 反例）
  mut set_key_byte : Int32 // 源包 Set 键要改坏的字节下标（-1 不改）
  mut sp_13h : Bool // 源包用 13h 编码（Table 17 不许可）
  // —— mxf3 新增 ——
  mut cdci_sample_num : Int64 // CDCI 的 30.01 Sample Rate 分子（-1 = 按默认 25/1 写）
  mut cdci_sample_den : Int64 // CDCI 的 30.01 Sample Rate 分母
  mut sp_v_edit_num : Int64 // 源包视频轨的 4B.01 Edit Rate 分子（-1 = 按默认 25/1 写）
  mut sp_v_edit_den : Int64 // 源包视频轨的 4B.01 Edit Rate 分母
  mut wave_sample_num : Int64 // Wave 的 3D.03 Audio sampling rate 分子（-1 = 按默认 48000/1 写）
  wave_sample_den : Int64 // Wave 的 3D.03 Audio sampling rate 分母
  mut picture_coding : Int32 // CDCI 的 32.01 Picture Essence Coding：0 不写；1 写一个 16 字节 UL（夹具值，非注册表）
  mut sound_coding_conflict : Bool // Wave 里 3D.06 出现两次、UL 不同（冲突）
  mut linked_len : Int32 // Wave 的 30.06 字节数（4 正例；2 短体）
  mut linked_value : Int64 // Wave 的 30.06 值（默认 3；0x80000003 = 高位）
  mut linked_conflict : Bool // Wave 里 30.06 出现两次、值不同（冲突）
  mut tracks_count_override : Int32 // 源包 Tracks 批头声明的项数（-1 = 按实际 2；1 = 多出余字节；3 = 项数不足）
  mut primer_count_override : Int32 // Primer 批头声明的条目数（-1 = 按实际；35 = 多出余字节；37 = 条目不足）
  mut orphan_ecd_only : Bool // 去掉真 ECD（UM 5），只留一个孤立 ECD（UM 60，→ UMID 99），ContentStorage 的 19.02 不列它
  mut track_reuse : Bool // 第二个源包（UM 40，CS 列出）复用同一组轨对象 [12, 13] 和同一个描述符引用
  mut dup_track_id : Bool // 源包视频轨的 Track ID 改成 3（与音频轨同号）
  mut preface_conflict : Bool // 第二个 Preface（UM 61）的 3B.03 指向 UM(50)（与第一个冲突）
  mut preface_dup : Bool // 第二个 Preface（UM 61）的 3B.03 同指 UM(2)（重复，允许）
  mut cs_conflict : Bool // 第二个 ContentStorage（UM 62）的 19.01 只列素材包（与第一个冲突）
  mut extra_cdci_count : Int32 // 3F.01 里再列 N 个与 CDCI 事实全同的 CDCI（UM 1000+i），预算实证用
  mut cdci_no_sample : Bool // CDCI 不写 30.01 Sample Rate
  mut display_only : Bool // CDCI 只写 Display 矩形（0x3208 / 0x3209），不写 Stored / Sampled
  mut sampled_540 : Bool // sampled_only 时 Sampled 写成 960 × 540（场高 → 帧高 1080）
  mut quant_value : Int64 // Wave 的 3D.01 值（默认 16；8 / 20 / 0 做反例）
  mut frame_layout_len : Int32 // CDCI 的 32.0C 字节数（1 正例；2 反例）
  mut direct_wave : Bool // 源包只剩音频轨、47.01 直指 Wave（不经 Multiple），30.06 照 linked_len / linked_value / linked_conflict 写
  // —— mxf4 新增 ——
  mut sp_um_dup : Int32 // 源包 Set 里 3C.0A 写两次：1 = AB（UM4, UM44）；2 = BA（UM44, UM4）；3 = ABA（UM4, UM44, UM4）
  mut sp_trunc_items : Int32 // 把源包 Set 的值从末尾截掉 N 字节（BER 声明长度不变）→ 项流半截
  mut sp2_same_umid : Bool // 再加一个源包（UM 44，UMID 同为 20，无轨无描述符），ContentStorage 列出 → 一个 UMID 两个包
  mut sp_dup_track_ref : Bool // 源包 Tracks 数组把 UM 12 列两次（同一引用重复）
  mut cs_ecd_bad : Int32 // 19.02：1 = 批头项数不符；2 = 列一个不是 ECD 的 UM(63)
  mut primer_amb_3006 : Bool // Primer 里 0x3006 出现两次、UL 不同 → 30.06 失映射
  mut primer_amb_3d06 : Bool // Primer 里 0x3D06 出现两次、UL 不同 → 3D.06 失映射
  mut no_quant : Bool // Wave 不写 3D.01
  mut mp_v_long : Bool // 素材包视频 Sequence 时长写成 500（20 秒）
  mut cdci_bucket_count : Int32 // 3F.01 里再列 N 个同哈希桶的 CDCI（UM 首八字节 = k，末八字节 = k^0x55 → 同桶）
  mut sp_missing_refs : Int32 // 源包 Tracks 数组再列 N 个不存在的轨引用
  mut sp2_same_um : Bool // 再加一个源包对象，Instance UID 也是 UM 4（UMID 21，无轨）→ 同一个 UID 两个包对象
  mut ecd_dup_um : Bool // 再加一个 ECD 对象，Instance UID 也是 UM 5（→ UMID 99）→ 同一个 UID 两个 ECD 对象
  // —— mxf5 新增 ——
  mut ecd_linked : Int32 // ECD 的 27.01：0 = UMID 20 正常；1 = 不写；2 = 错长 16 字节；3 = 冲突 AB（UMID 20 后 UMID 21）；4 = ABA
  mut ecd_body : Int32 // ECD 的 3F.07：0 = 写 1；1 = 显式 0（外部本质）；2 = 不写；3 = 截短 2 字节；4 = 冲突（1 后 2）；5 = 0xFFFFFFFF
  mut ecd_unmapped_item : Bool // ECD 里多一项标签 0x7777（Primer 没有这个标签）
  mut ecd_orphans : Int32 // 再加 N 个孤立 ECD 对象（UM 3000+i，→ UMID 99，BodySID 1），19.02 不列
  mut cs_ecd_dup_refs : Int32 // 19.02 批把 UM 5 多列 N 次（重复引用）
  mut many_tracks_bucket : Int32 // 再加 N 条同哈希桶 Instance UID 的 Timeline Track 对象（无人引用，只撞 seen 桶）
  mut many_tracks_plain : Int32 // 对照组：N 条不同桶 Instance UID 的 Timeline Track 对象（无人引用）
  mut many_pkgs_umid16 : Int32 // 再加 N 个源包对象（UM 4000+i），UMID 前 16 字节全同、只差后段；ContentStorage 不列
  mut many_pkgs_plain : Int32 // 对照组：N 个源包对象（UM 5000+i），UMID 把 i 放进第 9–10 字节 → 不同哈希桶
  mut primer_drop_3d06 : Bool // Primer 去掉 0x3D06 条目（Wave 仍写 3D.06 → 本地有项但无映射）
  mut primer_drop_3006 : Bool // Primer 去掉 0x3006 条目（Wave 仍写 30.06）
  mut wave_vendor_item : Int32 // 0 = 无；1 = Wave 多一项标签 0x7777（Primer 无映射）；2 = 多一项标签 0x7778（Primer 有映射、UL 不认识 = 合法扩展）
}

///|
fn mxft_opts() -> MxftOpts {
  {
    no_track_id_tag: false,
    dup_sp_video_um: false,
    unknown_set: false,
    bad_ber_set: false,
    order_scrambled: false,
    mp_self_ref: false,
    video_with_channels: false,
    audio_with_dims: false,
    no_dims: false,
    sampled_only: false,
    orphan_desc: false,
    dup_desc_ref: false,
    conflict_desc: false,
    single_desc_no_link: false,
    marker_13h: false,
    op_not_1a: false,
    no_ecd: false,
    bad_array_item_len: false,
    fill_len: -1,
    fill_version: 2,
    batch_count: 1,
    header_bytes_override: -1L,
    pack_len_override: -1L,
    conflict_ba: false,
    conflict_aba: false,
    identical_desc: false,
    third_pkg: false,
    invalid_linked: false,
    direct_wave_no_link: false,
    primer_dup_tag: false,
    primer_dup_same: false,
    dup_prop_diff: false,
    dup_prop_same: false,
    orphan_pkg: false,
    cs_ref_bad: false,
    frame_layout: 0,
    big_dims: false,
    sound_coding: 0,
    channel_len: 4,
    quant_len: 4,
    set_key_byte: -1,
    sp_13h: false,
    cdci_sample_num: -1L,
    cdci_sample_den: 1L,
    sp_v_edit_num: -1L,
    sp_v_edit_den: 1L,
    wave_sample_num: -1L,
    wave_sample_den: 1L,
    picture_coding: 0,
    sound_coding_conflict: false,
    linked_len: 4,
    linked_value: 3L,
    linked_conflict: false,
    tracks_count_override: -1,
    primer_count_override: -1,
    orphan_ecd_only: false,
    track_reuse: false,
    dup_track_id: false,
    preface_conflict: false,
    preface_dup: false,
    cs_conflict: false,
    extra_cdci_count: 0,
    cdci_no_sample: false,
    display_only: false,
    sampled_540: false,
    quant_value: 16L,
    frame_layout_len: 1,
    direct_wave: false,
    sp_um_dup: 0,
    sp_trunc_items: 0,
    sp2_same_umid: false,
    sp_dup_track_ref: false,
    cs_ecd_bad: 0,
    primer_amb_3006: false,
    primer_amb_3d06: false,
    no_quant: false,
    mp_v_long: false,
    cdci_bucket_count: 0,
    sp_missing_refs: 0,
    sp2_same_um: false,
    ecd_dup_um: false,
    ecd_linked: 0,
    ecd_body: 0,
    ecd_unmapped_item: false,
    ecd_orphans: 0,
    cs_ecd_dup_refs: 0,
    many_tracks_bucket: 0,
    many_tracks_plain: 0,
    many_pkgs_umid16: 0,
    many_pkgs_plain: 0,
    primer_drop_3d06: false,
    primer_drop_3006: false,
    wave_vendor_item: 0,
  }
}

///|
/// 手排的 OP1a 形状：素材包（轨 1 视频 / 轨 2 音频）→ 文件包（轨 2 视频 / 轨 3 音频）→ 47.01 → Multiple Descriptor →
/// 3F.01 → [CDCI, Wave]。视频轨 Edit Rate 25/1、Sequence 时长 250（10 秒）；音频轨 Edit Rate 48000/1、时长 480000（10 秒）。
/// 分区包 Footer 写非 0、HeaderByteCount 非 0、IndexByteCount 0（独立正例）。
fn mxft_file(o : MxftOpts) -> Bytes {
  let data_def_picture = mxft_ul("060e2b34010101020401010101010000")
  let data_def_sound = mxft_ul("060e2b34010101020401010201010000")
  // —— 素材包 ——
  let mp_v_track = mxft_set(0x3B, [
    mxft_item(0x3C0A, mxft_um(6)),
    mxft_item(0x4801, mxft_be(1, n=4)),
    mxft_item(0x4802, mxft_text("Video")),
    mxft_item(0x4B01, mxft_be(25, n=4) + mxft_be(1, n=4)),
    mxft_item(0x4803, mxft_um(8)),
  ])
  let mp_v_seq = mxft_set(0x0F, [
    mxft_item(0x3C0A, mxft_um(8)),
    mxft_item(0x0201, data_def_picture),
    // mp_v_long：素材包视频轨时长 500（20 秒），用来核「被拒轨的时长不污染总时长」
    mxft_item(0x0202, mxft_be(if o.mp_v_long { 500 } else { 250 }, n=8)),
    mxft_item(0x1001, mxft_refs([mxft_um(9)])),
  ])
  let mp_v_clip = mxft_set(0x11, [
    mxft_item(0x3C0A, mxft_um(9)),
    mxft_item(0x1201, mxft_be(0, n=8)),
    mxft_item(0x1101, if o.mp_self_ref { mxft_umid(10) } else { mxft_umid(20) }),
    mxft_item(0x1102, mxft_be(2, n=4)),
  ])
  let mp_a_track = mxft_set(0x3B, [
    mxft_item(0x3C0A, mxft_um(7)),
    mxft_item(0x4801, mxft_be(2, n=4)),
    mxft_item(0x4802, mxft_text("Audio")),
    mxft_item(0x4B01, mxft_be(48000, n=4) + mxft_be(1, n=4)),
    mxft_item(0x4803, mxft_um(10)),
  ])
  let mp_a_seq = mxft_set(0x0F, [
    mxft_item(0x3C0A, mxft_um(10)),
    mxft_item(0x0201, data_def_sound),
    mxft_item(0x0202, mxft_be(480000, n=8)),
    mxft_item(0x1001, mxft_refs([mxft_um(11)])),
  ])
  let mp_a_clip = mxft_set(0x11, [
    mxft_item(0x3C0A, mxft_um(11)),
    mxft_item(0x1101, mxft_umid(20)),
    mxft_item(0x1102, mxft_be(3, n=4)),
  ])
  let mp = mxft_set(0x36, [
    mxft_item(0x3C0A, mxft_um(3)),
    mxft_item(0x4401, mxft_umid(10)),
    mxft_item(0x4402, mxft_text("Material")),
    mxft_item(0x4403, mxft_refs([mxft_um(6), mxft_um(7)])),
  ])
  // —— 文件包 ——
  // 源包视频轨的 Edit Rate（4B.01）：默认 25/1；o.sp_v_edit_num ≥ 0 时按夹具值（可写 0 / 负数 / 高位做反例）
  let (sp_v_edit_num, sp_v_edit_den) = if o.sp_v_edit_num < 0L {
    (25L, 1L)
  } else {
    (o.sp_v_edit_num, o.sp_v_edit_den)
  }
  let sp_v_items : Array[Bytes] = [
    mxft_item(0x3C0A, mxft_um(12)),
    // dup_track_id：视频轨 Track ID 改成 3，与音频轨同号
    mxft_item(0x4801, mxft_be(if o.dup_track_id { 3 } else { 2 }, n=4)),
    mxft_item(0x4B01, mxft_be(sp_v_edit_num, n=4) + mxft_be(sp_v_edit_den, n=4)),
    mxft_item(0x4803, mxft_um(14)),
  ]
  if o.no_track_id_tag {
    ignore(sp_v_items.remove(1))
  }
  let sp_v_track = mxft_set(0x3B, sp_v_items)
  let sp_v_seq = mxft_set(0x0F, [
    mxft_item(0x3C0A, mxft_um(14)),
    mxft_item(0x0201, data_def_picture),
    mxft_item(0x0202, mxft_be(250, n=8)),
    mxft_item(0x1001, mxft_refs([mxft_um(15)])),
  ])
  let sp_v_clip = mxft_set(0x11, [
    mxft_item(0x3C0A, mxft_um(15)),
    mxft_item(0x1201, mxft_be(0, n=8)),
    mxft_item(0x1101, Bytes::make(32, b'\x00')), // 全 0 终止源引用链
    mxft_item(0x1102, mxft_be(0, n=4)),
  ])
  let sp_a_track = mxft_set(0x3B, [
    mxft_item(0x3C0A, if o.dup_sp_video_um { mxft_um(12) } else { mxft_um(13) }),
    mxft_item(0x4801, mxft_be(3, n=4)),
    mxft_item(0x4B01, mxft_be(48000, n=4) + mxft_be(1, n=4)),
    mxft_item(0x4803, mxft_um(16)),
  ])
  let sp_a_seq = mxft_set(0x0F, [
    mxft_item(0x3C0A, mxft_um(16)),
    mxft_item(0x0201, data_def_sound),
    mxft_item(0x0202, mxft_be(480000, n=8)),
    mxft_item(0x1001, mxft_refs([mxft_um(17)])),
  ])
  let sp_a_clip = mxft_set(0x11, [
    mxft_item(0x3C0A, mxft_um(17)),
    mxft_item(0x1101, Bytes::make(32, b'\x00')),
    mxft_item(0x1102, mxft_be(0, n=4)),
  ])
  // 源包：47.01 → Multiple Descriptor（0x44），3F.01 → [CDCI, Wave]；direct_wave_no_link 时 47.01 直指 Wave（UM 31）、只剩音频轨
  let desc_ref = if o.orphan_desc {
    mxft_um(77)
  } else if o.direct_wave_no_link || o.direct_wave {
    // direct_wave：47.01 直指 Wave，只剩音频轨，但 30.06 照夹具写（短体 / 高位 / 冲突的反例）
    mxft_um(31)
  } else {
    mxft_um(32)
  }
  let sp_track_ums : Array[Bytes] = if o.single_desc_no_link ||
    o.direct_wave_no_link ||
    o.direct_wave {
    [mxft_um(13)]
  } else if o.sp_dup_track_ref {
    // 同一引用重复：UM 12 列两次（不是两个对象同轨号）
    [mxft_um(12), mxft_um(12), mxft_um(13)]
  } else {
    [mxft_um(12), mxft_um(13)]
  }
  // sp_missing_refs：再列 N 个不存在的轨引用（预算实证：大量缺引用查找）
  for i in 0..<o.sp_missing_refs {
    sp_track_ums.push(mxft_um_wide(5000 + i))
  }
  let sp_tracks = if o.bad_array_item_len {
    mxft_refs_bad_len(sp_track_ums, item_len=32)
  } else if o.tracks_count_override >= 0 {
    // 批头项数与实际不符（1 = 多出余字节；3 = 项数不足）
    mxft_refs(sp_track_ums, count_override=o.tracks_count_override)
  } else {
    mxft_refs(sp_track_ums)
  }
  // sp_um_dup：同一个 Set 里 3C.0A 写两次（AB = UM4 后 UM44；BA = UM44 后 UM4；ABA = UM4, UM44, UM4）
  let um_extra_after : Array[Bytes] = if o.sp_um_dup == 1 {
    [mxft_item(0x3C0A, mxft_um(44))]
  } else if o.sp_um_dup == 3 {
    [mxft_item(0x3C0A, mxft_um(44)), mxft_item(0x3C0A, mxft_um(4))]
  } else {
    []
  }
  let sp_items : Array[Bytes] = []
  if o.sp_um_dup == 2 {
    sp_items.push(mxft_item(0x3C0A, mxft_um(44)))
  }
  sp_items.push(mxft_item(0x3C0A, mxft_um(4)))
  sp_items.push(mxft_item(0x4401, mxft_umid(20)))
  sp_items.push(mxft_item(0x4403, sp_tracks))
  sp_items.push(mxft_item(0x4701, desc_ref))
  for e in um_extra_after {
    sp_items.push(e)
  }
  let sp = if o.sp_13h {
    // Table 17：Source Package 53h only，13h 不许可
    mxft_set_with(0x13, 0x37, sp_items)
  } else if o.sp_trunc_items > 0 {
    // 项流半截：BER 仍声明完整长度，值从末尾截掉 N 字节 → 后半段（可能藏着冲突）丢了
    mxft_set_trunc(0x37, sp_items, cut=o.sp_trunc_items)
  } else if o.set_key_byte >= 0 {
    // 把键的某个固定字节改坏（字节 16 本应 00 → 改成 01；其它 → 02）
    let key = Bytes::from_array([
      0x06, 0x0E, 0x2B, 0x34, 0x02, 0x53, 0x01, 0x01, 0x0D, 0x01, 0x01, 0x01, 0x01,
      0x01, 0x37, 0x00,
    ])
    let bytes : Array[Byte] = []
    for i in 0..<16 {
      if i == o.set_key_byte.to_int() {
        bytes.push(if o.set_key_byte == 15 { 0x01 } else { 0x02 })
      } else {
        bytes.push(key[i])
      }
    }
    let mut body = b""
    for it in sp_items {
      body = body + it
    }
    mxft_klv(Bytes::from_array(bytes), body)
  } else {
    mxft_set(0x37, sp_items)
  }
  // —— 描述符 ——
  // CDCI 的 Sample Rate（30.01，行 8473：Stored Rectangles 的速率 = 场或帧率）：默认 25/1；o.cdci_sample_num ≥ 0 时按夹具值
  let (cdci_sample_num, cdci_sample_den) = if o.cdci_sample_num < 0L {
    (25L, 1L)
  } else {
    (o.cdci_sample_num, o.cdci_sample_den)
  }
  let cdci_items : Array[Bytes] = [
    mxft_item(0x3C0A, mxft_um(30)),
    mxft_item(0x3006, mxft_be(2, n=4)),
    mxft_item(
      0x3001,
      mxft_be(cdci_sample_num, n=4) + mxft_be(cdci_sample_den, n=4),
    ),
    mxft_item(0x3002, mxft_be(250, n=8)),
    mxft_item(0x3004, mxft_gc_picture_ul()),
  ]
  if o.cdci_no_sample {
    // 不写 30.01（缺证 → 不猜帧率）
    ignore(cdci_items.remove(2))
  }
  if o.picture_coding == 1 {
    // 32.01 Picture Essence Coding（行 8747 / 10609）：夹具值，不是注册表里的真实 UL
    cdci_items.push(
      mxft_item(0x3201, mxft_ul("060e2b34010101020401060101030100")),
    )
  }
  if o.frame_layout >= 0 {
    // frame_layout_len：32.0C 的字节数（1 正例；2 反例 → UInt8 不认）
    let layout_bytes : Array[Byte] = []
    for i in 0..<o.frame_layout_len {
      layout_bytes.push(
        if i == o.frame_layout_len - 1 {
          o.frame_layout.to_byte()
        } else {
          0
        },
      )
    }
    cdci_items.push(mxft_item(0x320C, Bytes::from_array(layout_bytes)))
  }
  if o.display_only {
    // 只写 Display 矩形（0x3208 DisplayHeight / 0x3209 DisplayWidth，行 9592 表同构）
    cdci_items.push(mxft_item(0x3209, mxft_be(1920, n=4)))
    cdci_items.push(mxft_item(0x3208, mxft_be(540, n=4)))
  }
  if !o.no_dims && !o.display_only {
    if o.sampled_only {
      // sampled_540：Sampled 960 × 540（场高），否则 1440 × 1080
      cdci_items.push(
        mxft_item(0x3205, mxft_be(if o.sampled_540 { 960 } else { 1440 }, n=4)),
      )
      cdci_items.push(
        mxft_item(0x3204, mxft_be(if o.sampled_540 { 540 } else { 1080 }, n=4)),
      )
    } else if o.big_dims {
      cdci_items.push(mxft_item(0x3203, mxft_be(70000, n=4)))
      cdci_items.push(mxft_item(0x3202, mxft_be(40000, n=4)))
    } else {
      cdci_items.push(mxft_item(0x3203, mxft_be(1920, n=4)))
      cdci_items.push(mxft_item(0x3202, mxft_be(1080, n=4)))
      if o.dup_prop_diff {
        cdci_items.push(mxft_item(0x3203, mxft_be(720, n=4)))
      }
      if o.dup_prop_same {
        cdci_items.push(mxft_item(0x3203, mxft_be(1920, n=4)))
      }
    }
  }
  if o.video_with_channels {
    cdci_items.push(mxft_item(0x3D07, mxft_be(6, n=4)))
  }
  let cdci = mxft_set(0x28, cdci_items)
  // 冲突：第二个 CDCI（不同尺寸）同样 Linked Track ID = 2
  let cdci2 = mxft_set(0x28, [
    mxft_item(0x3C0A, mxft_um(33)),
    mxft_item(0x3006, mxft_be(2, n=4)),
    mxft_item(0x3203, mxft_be(720, n=4)),
    mxft_item(0x3202, mxft_be(576, n=4)),
    mxft_item(0x3004, mxft_gc_picture_ul()),
  ])
  // Wave 的 3D.03 Audio sampling rate：默认 48000/1；o.wave_sample_num ≥ 0 时按夹具值（可写 0 / 负数做反例）
  let (wave_sample_num, wave_sample_den) = if o.wave_sample_num < 0L {
    (48000L, 1L)
  } else {
    (o.wave_sample_num, o.wave_sample_den)
  }
  let wave_items : Array[Bytes] = [
    mxft_item(0x3C0A, mxft_um(31)),
    mxft_item(0x3001, mxft_be(48000, n=4) + mxft_be(1, n=4)),
    mxft_item(0x3002, mxft_be(480000, n=8)),
    mxft_item(0x3004, mxft_bwf_ul()),
    mxft_item(
      0x3D03,
      mxft_be(wave_sample_num, n=4) + mxft_be(wave_sample_den, n=4),
    ),
    // Channel Count 是 UInt32（行 8994）：默认 4 字节；channel_len = 2 是反例
    mxft_item(0x3D07, mxft_be(2, n=o.channel_len)),
    // Quantization bits 是 UInt32（行 8998）：默认 4 字节；quant_len = 2 是反例；quant_value 8 / 20 / 0 做反例；no_quant 不写
    mxft_item(0x3D01, mxft_be(o.quant_value, n=o.quant_len)),
  ]
  if o.no_quant {
    // 位深缺失（3D.01 不写）：PCM 事实来自 3D.06，与位深无关
    ignore(wave_items.remove(wave_items.length() - 1))
  }
  if !o.single_desc_no_link && !o.direct_wave_no_link {
    // 30.06 Linked Track ID：默认 4 字节、值 3；linked_len = 2 短体；linked_value 高位 0x80000003；
    // invalid_linked 显式写 9（本包没有轨 9）
    wave_items.insert(
      1,
      mxft_item(
        0x3006,
        mxft_be(
          if o.invalid_linked {
            9L
          } else {
            o.linked_value
          },
          n=o.linked_len,
        ),
      ),
    )
    if o.linked_conflict {
      // 30.06 出现两次、值不同（冲突）
      wave_items.insert(2, mxft_item(0x3006, mxft_be(4, n=4)))
    }
  }
  // Sound Essence Coding 3D.06（UL，16 字节）：1 = 显式写缺省非压缩 UL；2 = 其它 UL（MPEG 类）；3 = 缺省 UL 中段错一字节；4 = 只有 12 字节
  if o.sound_coding == 1 {
    wave_items.insert(
      1,
      mxft_item(0x3D06, mxft_ul("060e2b340401010a0402020101000000")),
    )
  } else if o.sound_coding == 2 {
    wave_items.insert(
      1,
      mxft_item(0x3D06, mxft_ul("060e2b340401010a0402020103000000")),
    )
  } else if o.sound_coding == 3 {
    wave_items.insert(
      1,
      mxft_item(0x3D06, mxft_ul("060e2b340401010a0402020101000100")),
    )
  } else if o.sound_coding == 4 {
    // 只有 12 字节（06 0E 2B 34 04 01 01 0A 04 02 02 01）：mxft_ul 只认 16 字节，这里直接排字节
    wave_items.insert(
      1,
      mxft_item(
        0x3D06,
        Bytes::from_array([
          0x06, 0x0E, 0x2B, 0x34, 0x04, 0x01, 0x01, 0x0A, 0x04, 0x02, 0x02, 0x01,
        ]),
      ),
    )
  }
  if o.sound_coding_conflict {
    // 3D.06 出现两次、UL 不同（冲突）：既不能按缺失取缺省，也不能任选一个
    wave_items.insert(
      1,
      mxft_item(0x3D06, mxft_ul("060e2b340401010a0402020101000000")),
    )
    wave_items.insert(
      2,
      mxft_item(0x3D06, mxft_ul("060e2b340401010a0402020103000000")),
    )
  }
  // wave_vendor_item：1 = 多一项标签 0x7777（Primer 无映射 → 失映射）；2 = 多一项 0x7778（Primer 有映射、UL 不认识 = 合法扩展）
  if o.wave_vendor_item == 1 {
    wave_items.push(mxft_item(0x7777, mxft_be(1, n=4)))
  } else if o.wave_vendor_item == 2 {
    wave_items.push(mxft_item(0x7778, mxft_be(1, n=4)))
  }
  if o.audio_with_dims {
    wave_items.push(mxft_item(0x3203, mxft_be(720, n=4)))
    wave_items.push(mxft_item(0x3202, mxft_be(576, n=4)))
  }
  let wave = mxft_set(0x48, wave_items)
  // CDCI3：与 CDCI 事实全同、Instance UID 不同（UM 34）
  let cdci3_items : Array[Bytes] = [
    mxft_item(0x3C0A, mxft_um(34)),
    mxft_item(0x3006, mxft_be(2, n=4)),
    mxft_item(0x3001, mxft_be(25, n=4) + mxft_be(1, n=4)),
    mxft_item(0x3002, mxft_be(250, n=8)),
    mxft_item(0x3004, mxft_gc_picture_ul()),
    mxft_item(0x3203, mxft_be(1920, n=4)),
    mxft_item(0x3202, mxft_be(1080, n=4)),
  ]
  if o.frame_layout >= 0 {
    cdci3_items.push(
      mxft_item(0x320C, Bytes::from_array([o.frame_layout.to_byte()])),
    )
  }
  let cdci3 = mxft_set(0x28, cdci3_items)
  // 3F.01 顺序：默认 [CDCI, Wave]；conflict_desc = AB [CDCI, CDCI2, Wave]；BA [CDCI2, CDCI, Wave]；ABA [CDCI, CDCI2, CDCI, Wave]
  let sub_refs : Array[Bytes] = []
  if o.conflict_ba {
    sub_refs.push(mxft_um(33))
    sub_refs.push(mxft_um(30))
  } else if o.conflict_aba {
    sub_refs.push(mxft_um(30))
    sub_refs.push(mxft_um(33))
    sub_refs.push(mxft_um(30))
  } else {
    sub_refs.push(mxft_um(30))
    if o.dup_desc_ref {
      sub_refs.push(mxft_um(30))
    }
    if o.conflict_desc {
      sub_refs.push(mxft_um(33))
    }
    if o.identical_desc {
      sub_refs.push(mxft_um(34))
    }
    // extra_cdci_count：再列 N 个与 CDCI 事实全同的描述符（UM 末两字节 1000+i），预算实证用
    for i in 0..<o.extra_cdci_count {
      sub_refs.push(mxft_um_wide(1000 + i))
    }
    // cdci_bucket_count：再列 N 个同哈希桶的 CDCI（每次查找都要扫整桶），预算实证用
    for i in 0..<o.cdci_bucket_count {
      sub_refs.push(mxft_um_bucket(i))
    }
  }
  sub_refs.push(mxft_um(31))
  let multi = mxft_set(0x44, [
    mxft_item(0x3C0A, mxft_um(32)),
    mxft_item(0x3F01, mxft_refs(sub_refs)),
  ])
  // —— 预置 / 内容存储 / 本质容器数据 ——
  let preface = if o.bad_ber_set {
    let key = Bytes::from_array([
      0x06, 0x0E, 0x2B, 0x34, 0x02, 0x53, 0x01, 0x01, 0x0D, 0x01, 0x01, 0x01, 0x01,
      0x01, 0x2F, 0x00,
    ])
    let body = mxft_item(0x3C0A, mxft_um(1)) + mxft_item(0x3B03, mxft_um(2))
    key + Bytes::from_array([0x80]) + body // 不定长长度：非法
  } else {
    mxft_set(0x2F, [
      mxft_item(0x3C0A, mxft_um(1)),
      // cs_ref_bad：3B.03 指向不存在的 UM(50)（ContentStorage 链断）
      mxft_item(0x3B03, if o.cs_ref_bad { mxft_um(50) } else { mxft_um(2) }),
    ])
  }
  // 第二个 Preface（UM 61）：同指 UM(2) → 重复（允许）；指 UM(50) → 与第一个冲突
  let preface2 = if o.preface_dup || o.preface_conflict {
    mxft_set(0x2F, [
      mxft_item(0x3C0A, mxft_um(61)),
      mxft_item(
        0x3B03,
        if o.preface_conflict {
          mxft_um(50)
        } else {
          mxft_um(2)
        },
      ),
    ])
  } else {
    b""
  }
  // orphan_pkg：Packages 批只列素材包（源包孤立）；third_pkg / track_reuse：再列一个复用同一组轨的源包（UM 40）
  let cs_pkg_list : Array[Bytes] = [mxft_um(3)]
  if !o.orphan_pkg {
    cs_pkg_list.push(mxft_um(4))
  }
  if o.third_pkg {
    cs_pkg_list.push(mxft_um(40))
    cs_pkg_list.push(mxft_um(41))
  }
  if o.track_reuse {
    cs_pkg_list.push(mxft_um(40))
  }
  // orphan_ecd_only：19.02 不列任何 ECD（真 ECD 去掉，孤立 ECD UM 60 不在批里）；
  // cs_ecd_bad：1 = 批头声明 2 项实际 1 项（批坏）；2 = 列一个不是 ECD 的 UM(63)（引用缺失）
  let cs_ecd_list : Array[Bytes] = if o.orphan_ecd_only {
    []
  } else if o.cs_ecd_bad == 2 {
    [mxft_um(63)]
  } else {
    [mxft_um(5)]
  }
  let cs_ecd_batch = if o.cs_ecd_bad == 1 {
    mxft_refs(cs_ecd_list, count_override=2)
  } else {
    // cs_ecd_dup_refs：19.02 把 UM 5 多列 N 次（重复引用）
    let dup_list : Array[Bytes] = []
    for e in cs_ecd_list {
      dup_list.push(e)
    }
    for _ in 0..<o.cs_ecd_dup_refs {
      dup_list.push(mxft_um(5))
    }
    mxft_refs(dup_list)
  }
  if o.sp2_same_umid {
    // 一个 UMID 两个包：源包 44（无轨、无描述符）也进 Packages 批
    cs_pkg_list.push(mxft_um(44))
  }
  let cs = mxft_set(0x18, [
    mxft_item(0x3C0A, mxft_um(2)),
    mxft_item(0x1901, mxft_refs(cs_pkg_list)),
    mxft_item(0x1902, cs_ecd_batch),
  ])
  // 第二个 ContentStorage（UM 62）：Packages 只列素材包 → 与第一个冲突
  let cs2 = if o.cs_conflict {
    mxft_set(0x18, [
      mxft_item(0x3C0A, mxft_um(62)),
      mxft_item(0x1901, mxft_refs([mxft_um(3)])),
    ])
  } else {
    b""
  }
  // third_pkg / track_reuse：指向 Multiple Descriptor（UM 32）、列同一组轨 [12, 13] 的源包（UM 40，UMID 21；UM 41，UMID 22）
  let sp2 = mxft_set(0x37, [
    mxft_item(0x3C0A, mxft_um(40)),
    mxft_item(0x4401, mxft_umid(21)),
    mxft_item(0x4403, mxft_refs([mxft_um(12), mxft_um(13)])),
    mxft_item(0x4701, mxft_um(32)),
  ])
  let sp3 = mxft_set(0x37, [
    mxft_item(0x3C0A, mxft_um(41)),
    mxft_item(0x4401, mxft_umid(22)),
    mxft_item(0x4403, mxft_refs([mxft_um(12), mxft_um(13)])),
    mxft_item(0x4701, mxft_um(32)),
  ])
  // sp2_same_umid：源包 44，UMID 也是 20（与源包 4 同一个 Package UMID），不列轨、不指描述符
  let sp2b = mxft_set(0x37, [
    mxft_item(0x3C0A, mxft_um(44)),
    mxft_item(0x4401, mxft_umid(20)),
  ])
  // sp2_same_um：另一个源包对象，Instance UID 也是 UM 4（UMID 21，不列轨）→ 同一个 UID 两个包对象
  let sp2c = mxft_set(0x37, [
    mxft_item(0x3C0A, mxft_um(4)),
    mxft_item(0x4401, mxft_umid(21)),
  ])
  let third_pkgs = if o.third_pkg {
    sp2 + sp3
  } else if o.track_reuse {
    sp2
  } else if o.sp2_same_umid {
    sp2b
  } else if o.sp2_same_um {
    sp2c
  } else {
    b""
  }
  // ECD（A.5 行 6857–6871）：27.01 与 3F.07 都是 Req。ecd_linked / ecd_body 做缺失 / 错长 / 截短 / 冲突 / 外部（BodySID 0）反例；
  // ecd_unmapped_item 多一项 Primer 没有的标签（有项但无映射）
  let ecd_items : Array[Bytes] = [mxft_item(0x3C0A, mxft_um(5))]
  if o.ecd_linked == 1 {
    ()
  } else if o.ecd_linked == 2 {
    ecd_items.push(mxft_item(0x2701, mxft_umid(20)[0:16].to_owned()))
  } else if o.ecd_linked == 3 {
    ecd_items.push(mxft_item(0x2701, mxft_umid(20)))
    ecd_items.push(mxft_item(0x2701, mxft_umid(21)))
  } else if o.ecd_linked == 4 {
    ecd_items.push(mxft_item(0x2701, mxft_umid(20)))
    ecd_items.push(mxft_item(0x2701, mxft_umid(21)))
    ecd_items.push(mxft_item(0x2701, mxft_umid(20)))
  } else {
    ecd_items.push(mxft_item(0x2701, mxft_umid(20)))
  }
  if o.ecd_body == 1 {
    ecd_items.push(mxft_item(0x3F07, mxft_be(0, n=4)))
  } else if o.ecd_body == 2 {
    ()
  } else if o.ecd_body == 3 {
    ecd_items.push(mxft_item(0x3F07, mxft_be(1, n=2)))
  } else if o.ecd_body == 4 {
    ecd_items.push(mxft_item(0x3F07, mxft_be(1, n=4)))
    ecd_items.push(mxft_item(0x3F07, mxft_be(2, n=4)))
  } else if o.ecd_body == 5 {
    ecd_items.push(mxft_item(0x3F07, b"\xFF\xFF\xFF\xFF"))
  } else {
    ecd_items.push(mxft_item(0x3F07, mxft_be(1, n=4)))
  }
  if o.ecd_unmapped_item {
    ecd_items.push(mxft_item(0x7777, mxft_be(1, n=4)))
  }
  let ecd = mxft_set(0x23, ecd_items)
  // 孤立 ECD（UM 60，→ UMID 99，ContentStorage 的 19.02 不列它；UM 6 已被素材包视频轨占用，不能撞）
  let ecd_orphan = mxft_set(0x23, [
    mxft_item(0x3C0A, mxft_um(60)),
    mxft_item(0x2701, mxft_umid(99)),
    mxft_item(0x3F07, mxft_be(1, n=4)),
  ])
  // ecd_orphans：N 个无关的孤立 ECD 对象（UM 3000+i，→ UMID 99，BodySID 1），19.02 不列
  let mut ecd_orphans_many = b""
  for i in 0..<o.ecd_orphans {
    ecd_orphans_many = ecd_orphans_many +
      mxft_set(0x23, [
        mxft_item(0x3C0A, mxft_um_wide(3000 + i)),
        mxft_item(0x2701, mxft_umid(99)),
        mxft_item(0x3F07, mxft_be(1, n=4)),
      ])
  }
  // many_tracks_bucket：N 条同哈希桶 Instance UID 的 Timeline Track 对象（无人引用）；many_tracks_plain：对照组，不同桶
  let mut tracks_bucket_many = b""
  for i in 0..<o.many_tracks_bucket {
    tracks_bucket_many = tracks_bucket_many +
      mxft_set(0x06, [
        mxft_item(0x3C0A, mxft_um_bucket(i)),
        mxft_item(0x4801, mxft_be((1000 + i).to_int64(), n=4)),
        mxft_item(0x4B01, mxft_be(25, n=4) + mxft_be(1, n=4)),
      ])
  }
  for i in 0..<o.many_tracks_plain {
    tracks_bucket_many = tracks_bucket_many +
      mxft_set(0x06, [
        mxft_item(0x3C0A, mxft_um_wide(6000 + i)),
        mxft_item(0x4801, mxft_be((2000 + i).to_int64(), n=4)),
        mxft_item(0x4B01, mxft_be(25, n=4) + mxft_be(1, n=4)),
      ])
  }
  // many_pkgs_umid16：N 个源包对象（UM 4000+i），UMID 前 16 字节全同、只差末两字节；ContentStorage 不列；many_pkgs_plain：对照组，不同桶
  let mut pkgs_umid16_many = b""
  for i in 0..<o.many_pkgs_umid16 {
    pkgs_umid16_many = pkgs_umid16_many +
      mxft_set(0x37, [
        mxft_item(0x3C0A, mxft_um_wide(4000 + i)),
        mxft_item(0x4401, mxft_umid_tail(i)),
      ])
  }
  for i in 0..<o.many_pkgs_plain {
    pkgs_umid16_many = pkgs_umid16_many +
      mxft_set(0x37, [
        mxft_item(0x3C0A, mxft_um_wide(5000 + i)),
        mxft_item(0x4401, mxft_umid_distinct(i)),
      ])
  }
  let unknown = mxft_set(0x60, [mxft_item(0x3C0A, mxft_um(99))])
  // 13h 正例：Package Marker（Table 17 允许 53h 或 13h），Instance UID 用 BER 项长写，后面跟一个 80000 字节的暗项（超 65535 → 按 9.3 必须 BER）
  let marker = mxft_set_with(0x13, 0x60, [
    mxft_item_ber(0x3C0A, mxft_um(98)),
    mxft_item_ber(0x8000, Bytes::make(80000, 0x61)),
  ])
  let marker_dup = mxft_set(0x60, [mxft_item(0x3C0A, mxft_um(98))])
  // orphan_ecd_only：文件里只有孤立 ECD（真 ECD 不写）；ecd_dup_um：再加一个 Instance UID 同为 UM 5 的 ECD 对象（→ UMID 99）
  let ecd_dup_obj = if o.ecd_dup_um {
    mxft_set(0x23, [
      mxft_item(0x3C0A, mxft_um(5)),
      mxft_item(0x2701, mxft_umid(99)),
      mxft_item(0x3F07, mxft_be(1, n=4)),
    ])
  } else {
    b""
  }
  let ecd_set = if o.orphan_ecd_only {
    ecd_orphan + ecd_orphans_many
  } else if o.no_ecd {
    ecd_orphans_many
  } else {
    ecd + ecd_dup_obj + ecd_orphans_many
  }
  let extra_desc = if o.conflict_desc || o.conflict_ba || o.conflict_aba {
    cdci2
  } else {
    b""
  }
  let extra_desc3 = if o.identical_desc { cdci3 } else { b"" }
  // extra_cdci_count：N 个与 CDCI 事实全同的 CDCI（UM 1000+i；Sample Rate / Frame Layout 跟 CDCI 一致）
  let mut extra_cdci_many = b""
  for i in 0..<o.extra_cdci_count {
    extra_cdci_many = extra_cdci_many +
      mxft_same_cdci(
        mxft_um_wide(1000 + i),
        sample_num=cdci_sample_num,
        sample_den=cdci_sample_den,
        layout=o.frame_layout,
      )
  }
  // cdci_bucket_count：N 个同哈希桶的 CDCI（Instance UID 首八字节 = k、末八字节 = k ^ 0x55）
  for i in 0..<o.cdci_bucket_count {
    extra_cdci_many = extra_cdci_many +
      mxft_same_cdci(
        mxft_um_bucket(i),
        sample_num=cdci_sample_num,
        sample_den=cdci_sample_den,
        layout=o.frame_layout,
      )
  }
  let marker_sets = if o.marker_13h { marker + marker_dup } else { b"" }
  // Primer 追加项：同标签不同 UL（歧义）/ 同标签同 UL（重复）
  let primer_extra : Array[(Int32, Bytes)] = []
  if o.primer_dup_tag {
    primer_extra.push((0x4801, mxft_ul("060e2b34010101020107010201000000")))
  }
  if o.primer_dup_same {
    primer_extra.push((0x4801, mxft_ul("060e2b34010101020107010100000000")))
  }
  // 标签歧义：0x3006 / 0x3D06 出现两次、UL 不同 → 该属性失去映射
  if o.primer_amb_3006 {
    primer_extra.push((0x3006, mxft_ul("060e2b34010101050601010305000001")))
  }
  if o.primer_amb_3d06 {
    primer_extra.push((0x3D06, mxft_ul("060e2b34010101020402040200000001")))
  }
  // —— 头元数据：顺序 ——
  // wave_vendor_item = 2：Wave 多一项标签 0x7778，Primer 里有映射、UL 不认识（合法扩展）
  if o.wave_vendor_item == 2 {
    primer_extra.push((0x7778, mxft_ul("060e2b34010101020e0701010e000001")))
  }
  let mut meta = mxft_primer_all(
    without_track_id=o.no_track_id_tag,
    extra=primer_extra,
    count_override=o.primer_count_override,
    drop_3d06=o.primer_drop_3d06,
    drop_3006=o.primer_drop_3006,
  )
  if o.order_scrambled {
    // 描述符 → 源包 → 素材包 → CS → Preface：引用补全不靠顺序
    meta = meta +
      wave +
      cdci +
      extra_desc +
      extra_desc3 +
      extra_cdci_many +
      multi +
      sp +
      third_pkgs +
      sp_v_track +
      sp_v_seq +
      sp_v_clip +
      sp_a_track +
      sp_a_seq +
      sp_a_clip +
      mp +
      mp_v_track +
      mp_v_seq +
      mp_v_clip +
      mp_a_track +
      mp_a_seq +
      mp_a_clip +
      tracks_bucket_many +
      pkgs_umid16_many +
      ecd_set +
      cs +
      cs2 +
      preface +
      preface2
  } else {
    meta = meta +
      preface +
      preface2 +
      cs +
      cs2 +
      mp +
      mp_v_track +
      mp_v_seq +
      mp_v_clip +
      mp_a_track +
      mp_a_seq +
      mp_a_clip +
      tracks_bucket_many +
      sp +
      third_pkgs +
      pkgs_umid16_many +
      sp_v_track +
      sp_v_seq +
      sp_v_clip +
      sp_a_track +
      sp_a_seq +
      sp_a_clip +
      multi +
      cdci +
      extra_desc +
      extra_desc3 +
      extra_cdci_many +
      wave +
      ecd_set
  }
  if o.unknown_set {
    meta = meta + unknown
  }
  meta = meta + marker_sets
  // —— 分区包（Footer 非 0 / Header 非 0 / Index 0）+ [Fill] + 头元数据 + 本质数据占位（不该被读） ——
  let bwf = mxft_bwf_ul()
  let header_len = if o.header_bytes_override >= 0L {
    o.header_bytes_override.to_int()
  } else {
    meta.length()
  }
  let fill = if o.fill_len >= 0 {
    mxft_fill(o.fill_version, o.fill_len)
  } else {
    b""
  }
  mxft_partition(
    header_len~,
    essence_ul=bwf,
    footer=0x1234L,
    op_not_1a=o.op_not_1a,
    batch_count=o.batch_count,
    pack_len_override=o.pack_len_override,
  ) +
  fill +
  meta +
  Bytes::make(4096, 0xFF)
}

///|
/// 夹具里分区包总长 + Fill 总长 + 头元数据总长（async 用例核读取边界用）。
fn mxft_regions(o : MxftOpts) -> (Int64, Int64, Int64) {
  let fill_total = if o.fill_len >= 0 {
    (16 + mxft_ber(o.fill_len).length() + o.fill_len).to_int64()
  } else {
    0L
  }
  let f = mxft_file(o)
  let meta_len = (f.length() - 122 - fill_total.to_int() - 4096).to_int64()
  (122L, fill_total, meta_len)
}

///|
/// 同步走一遍（无 Fill 夹具）：分区包（Table 5）→ 头元数据。返回分区包是否合规。
fn mxft_parse_file(f : Bytes, layout : MxfLayout) -> Bool {
  let (len, hl, ok) = mxf_ber(f, at=16)
  if !ok {
    return false
  }
  let pstart = 16 + hl
  let pack = f[pstart:(pstart.to_int64() + len).to_int()].to_owned()
  if !mxf_parse_partition(pack, len~, want=len, head_len=hl.to_int64(), layout~) {
    return false
  }
  let meta_at = ((16 + hl).to_int64() + len).to_int()
  mxf_parse_meta(f[meta_at:f.length() - 4096].to_owned(), layout)
  true
}

///|
fn mxft_meta_of(o : MxftOpts) -> Bytes {
  let f = mxft_file(o)
  f[mxft_meta_at():f.length() - 4096].to_owned()
}

///|
/// 参数化负例：给定夹具开关，核解析 + 报告后的 bad_ber / bad_order / dup_um 与报告轨数
/// （引用缺失 / 成环 / 冲突在报告的引用补全里才判，所以先出报告再核计数；不符就把用例名和实际值报出来）。
fn mxft_check(
  o : MxftOpts,
  name~ : String,
  bad_ber~ : Int32,
  bad_order~ : Int32,
  dup_um~ : Int32,
  tracks~ : Int32,
) -> Unit raise {
  let l = mxf_layout_default()
  mxf_parse_meta(mxft_meta_of(o), l)
  let r = mxf_report(container=Container::Mxf, file_size=0L, layout=l)
  if l.bad_ber != bad_ber || l.bad_order != bad_order || l.dup_um != dup_um {
    fail(
      "\{name}: 报告后实际 (bad_ber, bad_order, dup_um) = (\{l.bad_ber}, \{l.bad_order}, \{l.dup_um})，期望 (\{bad_ber}, \{bad_order}, \{dup_um})",
    )
  }
  if r.tracks.length() != tracks {
    fail("\{name}: 报告实际 \{r.tracks.length()} 轨，期望 \{tracks}")
  }
}

///|
test "MXF 白盒：BER 长度字段——短格式 / 长格式 1..8 / Int64 最大 / 不定长 / 字节数 0 与超 8 / 8 字节超 Int64 / 截断" {
  let (l1, h1, ok1) = mxf_ber(Bytes::from_array([0x7F]), at=0)
  assert_eq((l1, h1, ok1), (127L, 1, true))
  let (l2, h2, ok2) = mxf_ber(
    Bytes::from_array([0x84, 0x00, 0x00, 0x10, 0x00]),
    at=0,
  )
  assert_eq((l2, h2, ok2), (4096L, 5, true))
  let (l3, h3, ok3) = mxf_ber(Bytes::from_array([0x81, 0x05]), at=0)
  assert_eq((l3, h3, ok3), (5L, 2, true))
  // 8 字节、Int64 最大值：合法
  let max_bytes = Bytes::from_array([
    0x88, 0x7F, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF,
  ])
  let (l4, h4, ok4) = mxf_ber(max_bytes, at=0)
  assert_eq((l4, h4, ok4), (0x7FFFFFFFFFFFFFFFL, 9, true))
  // 8 字节、最高位置 1（> Int64）：不合法；8 字节、累加超 Int64：不合法
  assert_eq(
    mxf_ber(Bytes::from_array([0x88, 0x80, 0, 0, 0, 0, 0, 0, 0]), at=0).2,
    false,
  )
  assert_eq(
    mxf_ber(
      Bytes::from_array([0x88, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0xFE]),
      at=0,
    ).2,
    false,
  )
  // 不定长（0x80）/ 字节数 9（0x89）：不合法
  assert_eq(mxf_ber(Bytes::from_array([0x80]), at=0).2, false)
  assert_eq(
    mxf_ber(Bytes::from_array([0x89, 0, 0, 0, 0, 0, 0, 0, 0, 0]), at=0).2,
    false,
  )
  // 声明 4 字节只剩 2 字节：截断；at 越界
  assert_eq(mxf_ber(Bytes::from_array([0x84, 0x00, 0x00]), at=0).2, false)
  assert_eq(mxf_ber(Bytes::from_array([0x7F]), at=5).2, false)
  assert_eq(mxf_ber(Bytes::from_array([0x7F]), at=-1).2, false)
}

///|
test "MXF 白盒：产品 UL 常量逐条对 Annex H 原文（16 字节）；3C.0A 内容" {
  assert_eq(mxf_ul_instance.length(), 16)
  assert_eq(mxf_ul_instance, mxft_ul("060e2b34010101010101150200000000")) // 3C.0A 行 10727
  assert_eq(mxf_ul_ecd_linked_pkg, mxft_ul("060e2b34010101020601010601000000")) // 27.01 行 10599
  // 3F.07 行 10780 原文 06.0E.2B.34.01.01.01.04.01.03.04.04.00.00.00.00（UInt32，Req；0 = 本质在文件外）
  assert_eq(mxf_ul_ecd_body_sid, mxft_ul("060e2b34010101040103040400000000")) // 3F.07 行 10780（A.5 行 6868–6871）
  assert_eq(mxf_prop_id(Some(mxft_ul("060e2b34010101040103040400000000"))), 70)
  assert_eq(mxf_ul_pkg_uid, mxft_ul("060e2b34010101010101151000000000")) // 44.01 行 10795
  assert_eq(mxf_ul_pkg_name, mxft_ul("060e2b34010101010103030201000000")) // 44.02 行 10796
  assert_eq(mxf_ul_pkg_tracks, mxft_ul("060e2b34010101020601010406050000")) // 44.03 行 10797
  assert_eq(mxf_ul_pkg_descriptor, mxft_ul("060e2b34010101020601010402030000")) // 47.01 行 10808
  assert_eq(mxf_ul_sub_descriptors, mxft_ul("060e2b340101010406010104060b0000")) // 3F.01 行 10777
  assert_eq(mxf_ul_track_id, mxft_ul("060e2b34010101020107010100000000")) // 48.01 行 10809
  assert_eq(mxf_ul_track_name, mxft_ul("060e2b34010101020107010201000000")) // 48.02 行 10810
  assert_eq(mxf_ul_track_sequence, mxft_ul("060e2b34010101020601010402040000")) // 48.03 行 10811
  assert_eq(mxf_ul_edit_rate, mxft_ul("060e2b34010101020530040500000000")) // 4B.01 行 10824
  assert_eq(mxf_ul_duration, mxft_ul("060e2b34010101020702020101030000")) // 02.02 行 10483
  assert_eq(mxf_ul_components, mxft_ul("060e2b34010101020601010406090000")) // 10.01 行 10511
  assert_eq(mxf_ul_src_package, mxft_ul("060e2b34010101020601010301000000")) // 11.01 行 10512
  assert_eq(mxf_ul_src_track, mxft_ul("060e2b34010101020601010302000000")) // 11.02 行 10513
  assert_eq(mxf_ul_linked_track, mxft_ul("060e2b34010101050601010305000000")) // 30.06 行 10607
  assert_eq(
    mxf_ul_container_duration,
    mxft_ul("060e2b34010101010406010200000000"),
  ) // 30.02 行 10604
  assert_eq(
    mxf_ul_essence_container,
    mxft_ul("060e2b34010101020601010401020000"),
  ) // 30.04 行 10605
  assert_eq(mxf_ul_codec, mxft_ul("060e2b34010101020601010401030000")) // 30.05
  assert_eq(mxf_ul_stored_height, mxft_ul("060e2b34010101010401050201000000")) // 32.02 行 10610
  assert_eq(mxf_ul_stored_width, mxft_ul("060e2b34010101010401050202000000")) // 32.03 行 10611
  assert_eq(mxf_ul_sampled_height, mxft_ul("060e2b34010101010401050107000000")) // 32.04 行 10612
  assert_eq(mxf_ul_sampled_width, mxft_ul("060e2b34010101010401050108000000")) // 32.05 行 10613
  assert_eq(mxf_ul_display_height, mxft_ul("060e2b3401010101040105010b000000")) // 32.08 行 10625
  assert_eq(mxf_ul_display_width, mxft_ul("060e2b3401010101040105010c000000")) // 32.09 行 10626
  assert_eq(mxf_ul_quantization, mxft_ul("060e2b34010101040402030304000000")) // 3D.01 行 10728
  assert_eq(mxf_ul_audio_rate, mxft_ul("060e2b34010101050402030101010000")) // 3D.03 行 10730
  assert_eq(mxf_ul_channel_count.length(), 16)
  assert_eq(mxf_ul_channel_count, mxft_ul("060e2b34010101050402010104000000")) // 3D.07 行 10734
}

///|
test "MXF 白盒：Partition Pack Table 5 偏移——Footer 非 0 / Header 非 0 / Index 0 的独立正例；OP1a 掩码；Fill 键；坏包" {
  let f = mxft_file(mxft_opts())
  let key = f[0:16].to_owned()
  assert_true(mxf_is_header_partition_key(key))
  let (len, hl, ok) = mxf_ber(f, at=16)
  assert_eq((len, hl, ok), (104L, 2, true)) // 88 + 16×1
  let pack = f[18:122].to_owned()
  let layout = mxf_layout_default()
  assert_eq(pack.length(), 104)
  assert_true(mxf_parse_partition(pack, len~, want=len, head_len=2L, layout~))
  assert_eq(
    layout.header_bytes,
    (f.length() - mxft_meta_at() - 4096).to_int64(),
  )
  assert_true(layout.op_is_1a)
  assert_eq(
    (layout.bad_pack, layout.bad_order, layout.pack_len),
    (false, 0, 122L),
  )
  // 掩码反例：字节 13 = 02（播放列表）、字节 15 高半字节非 0、字节 15 bit0 = 0（行 2938–2941）
  assert_false(mxf_is_op1a(mxft_ul("060e2b34040101010d01020102010900")))
  assert_false(mxf_is_op1a(mxft_ul("060e2b34040101010d01020101011900")))
  assert_false(mxf_is_op1a(mxft_ul("060e2b34040101010d01020101010800")))
  // 键不完整：字节 6 不是 01、字节 13 是 03（体分区）
  let bad1 = Bytes::from_array([
    0x06, 0x0E, 0x2B, 0x34, 0x02, 0x05, 0x02, 0x01, 0x0D, 0x01, 0x02, 0x01, 0x01,
    0x02, 0x04, 0x00,
  ])
  assert_false(mxf_is_header_partition_key(bad1))
  let bad2 = Bytes::from_array([
    0x06, 0x0E, 0x2B, 0x34, 0x02, 0x05, 0x01, 0x01, 0x0D, 0x01, 0x02, 0x01, 0x01,
    0x03, 0x04, 0x00,
  ])
  assert_false(mxf_is_header_partition_key(bad2))
  // PreviousPartition 非 0 → bad_pack
  let l2 = mxf_layout_default()
  let bad_pack = pack[0:16].to_owned() + mxft_be(1, n=8) + pack[24:].to_owned()
  assert_false(
    mxf_parse_partition(bad_pack, len~, want=len, head_len=2L, layout=l2),
  )
  assert_true(l2.bad_pack)
  // HeaderByteCount < 17 → bad_pack（连一个 KLV 头都放不下）
  let l4 = mxf_layout_default()
  let tiny = pack[0:32].to_owned() + mxft_be(16, n=8) + pack[40:].to_owned()
  assert_false(
    mxf_parse_partition(tiny, len~, want=len, head_len=2L, layout=l4),
  )
  assert_true(l4.bad_pack)
  // 批与值长不符（项数写 2）→ bad_order +1 且 bad_pack：后续地址不可信
  let l3 = mxf_layout_default()
  let bad_batch = pack[0:80].to_owned() + mxft_be(2, n=4) + pack[84:].to_owned()
  assert_false(
    mxf_parse_partition(bad_batch, len~, want=len, head_len=2L, layout=l3),
  )
  assert_eq((l3.bad_order, l3.bad_pack), (1, true))
  // 批项长不是 16 → 同样不可信
  let l5 = mxf_layout_default()
  let bad_item = pack[0:84].to_owned() + mxft_be(32, n=4) + pack[88:].to_owned()
  assert_false(
    mxf_parse_partition(bad_item, len~, want=len, head_len=2L, layout=l5),
  )
  assert_true(l5.bad_pack)
  // 夹具层面的坏批 / HeaderByteCount<17：整份文件走一遍分区包解析同样停在分区包
  let ob = mxft_opts()
  ob.batch_count = 2
  let fb = mxft_file(ob)
  let lb = mxf_layout_default()
  assert_false(
    mxf_parse_partition(
      fb[18:122].to_owned(),
      len=104L,
      want=104L,
      head_len=2L,
      layout=lb,
    ),
  )
  assert_eq((lb.bad_order, lb.bad_pack), (1, true))
  let oh = mxft_opts()
  oh.header_bytes_override = 16L
  let fh = mxft_file(oh)
  let lh = mxf_layout_default()
  assert_false(
    mxf_parse_partition(
      fh[18:122].to_owned(),
      len=104L,
      want=104L,
      head_len=2L,
      layout=lh,
    ),
  )
  assert_eq((lh.header_bytes, lh.bad_pack), (16L, true))
  // Fill 键（行 1887–1896）：版本 02 与 01 都认；只改一个字节的伪键都不认
  assert_true(mxf_is_fill_key(mxft_fill(2, 0)[0:16].to_owned()))
  assert_true(mxf_is_fill_key(mxft_fill(1, 0)[0:16].to_owned()))
  for i in 0..<16 {
    if i != 7 {
      let arr : Array[Byte] = [
        0x06, 0x0E, 0x2B, 0x34, 0x01, 0x01, 0x01, 0x02, 0x03, 0x01, 0x02, 0x10, 0x01,
        0x00, 0x00, 0x00,
      ]
      arr[i] = (arr[i].to_int() ^ 0x01).to_byte()
      assert_false(mxf_is_fill_key(Bytes::from_array(arr)))
    }
  }
  // 分区包前缀 + 字节 13 = 06：不是 Fill
  let not_fill = Bytes::from_array([
    0x06, 0x0E, 0x2B, 0x34, 0x02, 0x05, 0x01, 0x01, 0x0D, 0x01, 0x02, 0x01, 0x01,
    0x06, 0x01, 0x00,
  ])
  assert_false(mxf_is_fill_key(not_fill))
}

///|
test "MXF 白盒：OP1a 形状——47.01→Multiple→3F.01→CDCI/Wave 链全通；时长按素材包轨；编码名只对 BWF 标签" {
  let f = mxft_file(mxft_opts())
  let layout = mxf_layout_default()
  // Primer KLV：键 16 + BER（674 = 8 + 18×37 → 82 02 A2）+ 值（mxf3 加了 32.01 → 37 条；mxf2 是 36 条 656）
  assert_true(
    mxf_is_primer_key(f[mxft_meta_at():mxft_meta_at() + 16].to_owned()),
  )
  assert_eq(mxf_ber(f, at=mxft_meta_at() + 16), (674L, 3, true))
  mxf_parse_meta(f[mxft_meta_at():f.length() - 4096].to_owned(), layout)
  assert_eq(layout.primer.length(), 37)
  assert_eq((layout.dup_um, layout.bad_order), (0, 0))
  assert_eq(
    (layout.bad_ber, layout.truncated, layout.capped),
    (0, false, false),
  )
  assert_eq(layout.packages.length(), 2)
  // 源包：UMID 20、Tracks [12, 13]、47.01 → Multiple（UM 32）；素材包：UMID 10、Tracks [6, 7]
  assert_eq(layout.packages[0].kind, 0x36)
  assert_eq(layout.packages[0].tracks, [mxft_um(6), mxft_um(7)])
  assert_eq(layout.packages[1].kind, 0x37)
  assert_eq(layout.packages[1].umid, Some(mxft_umid(20)))
  assert_eq(layout.packages[1].tracks, [mxft_um(12), mxft_um(13)])
  assert_eq(layout.packages[1].desc_ref, Some(mxft_um(32)))
  assert_eq(
    (layout.tracks.length(), layout.seqs.length(), layout.clips.length()),
    (4, 4, 4),
  )
  assert_eq((layout.descs.length(), layout.ecds.length()), (3, 1))
  assert_eq(layout.ecds[0].linked_pkg, Some(mxft_umid(20)))
  // mxf5：ECD 必需项齐全 → bad false、BodySID 1（内嵌）；Primer 里 0x3F07 有映射（Annex H 行 10780 原文）
  assert_eq(
    layout.primer.get(0x3F07),
    Some(mxft_ul("060e2b34010101040103040400000000")),
  )
  assert_eq((layout.ecds[0].bad, layout.ecds[0].body_sid), (false, Some(1L)))
  let report = mxf_report(container=Container::Mxf, file_size=0L, layout~)
  assert_eq(report.tracks.length(), 2)
  match report.tracks[0] {
    Video(v) => {
      assert_eq((v.id, v.width, v.height), (2, 1920, 1080))
      assert_eq(
        (v.frame_rate.unwrap().num, v.frame_rate.unwrap().den),
        (25L, 1L),
      )
      // 夹具 Frame Layout = 0（FULL_FRAME）：逐行；Stored Height 即帧高
      assert_eq(v.interlaced, Some(false))
      assert_eq(
        (v.duration.unwrap().units, v.duration.unwrap().timescale),
        (250L, 25L),
      ) // 10 秒，按素材包轨 Edit Rate
      assert_eq((v.codec, v.title), (None, None)) // 夹具没写轨名 / 包名 → 标题留空
      // mxf3 更正：原断言把 30.04 Essence Container UL 当编码标识（`Some("06.0E.2B.34.04.01.01.01.0D.01.03.01.02.01.01.00")`）；
      // 行 8747 / 10609 的 32.01 才是 Picture Essence Coding，夹具没写 32.01 → 标识 None
      assert_eq(v.codec_id, None)
    }
    _ => fail("expected video")
  }
  match report.tracks[1] {
    Audio(a) => {
      assert_eq(
        (a.id, a.channels, a.sample_rate, a.bit_depth),
        (3, Some(2), Some(48000), Some(16)),
      )
      // mxf3 更正：原断言 `Some("pcm_s16le")` + 容器 UL 标识；可证的只有「非压缩 pcm + 位深 16」（符号 / 端序在已取文本里没依据），
      // 3D.06 缺失 → 标识 = 规范缺省非压缩 UL
      assert_eq(a.codec, Some("pcm"))
      assert_eq(
        a.codec_id,
        Some("06.0E.2B.34.04.01.01.0A.04.02.02.01.01.00.00.00"),
      )
      assert_eq(a.title, None)
      assert_eq(
        (a.duration.unwrap().units, a.duration.unwrap().timescale),
        (480000L, 48000L),
      ) // 10 秒
    }
    _ => fail("expected audio")
  }
  // 总时长取第一条 10 秒轨（视频 250/25；音频同为 10 秒，不严格更长）
  let d = report.duration.unwrap()
  assert_eq((d.units, d.timescale), (250L, 25L))
}

///|
test "MXF 白盒：反例（参数化）——不定长 / Primer 缺标签 / 重复 Instance UID / 未知 Set / 环 / 串轨元素 / 无尺寸 / 乱序 / 13h / 坏数组项长" {
  // 不定长 Set 长度 → bad_ber，之后的 Set 都不读
  let o1 = mxft_opts()
  o1.bad_ber_set = true
  let l1 = mxf_layout_default()
  mxf_parse_meta(mxft_meta_of(o1), l1)
  assert_eq((l1.bad_ber, l1.packages.length()), (1, 0))
  mxft_check(
    o1,
    name="o1 不定长 Set 长度",
    bad_ber=1,
    bad_order=1, // Preface 没读到 → 包引用链断 → 报告记 1
    dup_um=0,
    tracks=0,
  )
  // Primer 与轨里都没有 48.01 → 轨号缺省 0，两条描述符的 Linked Track ID 2/3 都对不上 → 不出轨
  let o2 = mxft_opts()
  o2.no_track_id_tag = true
  mxft_check(
    o2,
    name="o2 Primer 缺 48.01",
    bad_ber=0,
    bad_order=2, // 轨号缺省 0 → CDCI/Wave 显式 Linked Track ID 2/3 都对不上 → 显式非法各记 1
    dup_um=0,
    tracks=0,
  )
  // 两条轨同一个 Instance UID → 重复对象两个都不可引用（mxf3 更正：原断言 bad_order 2 / 1 轨 = 留第一条、视频照出 ✗）；
  // 源包 Tracks 数组指的 UM 12 不可引用 + UM 13 不存在 → 2；两条描述符显式 Linked Track ID 2/3 都对不上 → 2；只剩 0 轨
  let o3 = mxft_opts()
  o3.dup_sp_video_um = true
  mxft_check(
    o3,
    name="o3 同 UID 两条轨",
    bad_ber=0,
    bad_order=4,
    dup_um=1,
    tracks=0,
  )
  // 不认识的 Set（0x60，53h）→ 跳过，其它照旧
  let o4 = mxft_opts()
  o4.unknown_set = true
  mxft_check(
    o4,
    name="o4 未知 Set",
    bad_ber=0,
    bad_order=0,
    dup_um=0,
    tracks=2,
  )
  // 素材包 Clip 指回素材包自己（环）→ 两条文件包轨各借一次素材包都撞上环，bad_order 2；时长退回文件包轨自己的 Sequence（仍 10 秒 = 250/25）
  let o5 = mxft_opts()
  o5.mp_self_ref = true
  mxft_check(
    o5,
    name="o5 素材包自指环",
    bad_ber=0,
    bad_order=2,
    dup_um=0,
    tracks=2,
  )
  let l5 = mxf_layout_default()
  mxf_parse_meta(mxft_meta_of(o5), l5)
  match
    mxf_report(container=Container::Mxf, file_size=0L, layout=l5).tracks[0] {
    Video(v) =>
      assert_eq(
        (v.duration.unwrap().units, v.duration.unwrap().timescale),
        (250L, 25L),
      )
    _ => fail("expected video")
  }
  // 视频描述符里的 Channel Count / 音频描述符里的 Stored 尺寸：不串轨
  let o6 = mxft_opts()
  o6.video_with_channels = true
  o6.audio_with_dims = true
  mxft_check(
    o6,
    name="o6 串轨元素",
    bad_ber=0,
    bad_order=0,
    dup_um=0,
    tracks=2,
  )
  let l6 = mxf_layout_default()
  mxf_parse_meta(mxft_meta_of(o6), l6)
  match
    mxf_report(container=Container::Mxf, file_size=0L, layout=l6).tracks[0] {
    Video(v) => assert_eq((v.width, v.height), (1920, 1080))
    _ => fail("expected video")
  }
  // 视频描述符没有任何尺寸 → 视频轨不出；只有 Sampled 尺寸 → 用 Sampled
  let o7 = mxft_opts()
  o7.no_dims = true
  mxft_check(
    o7,
    name="o7 无尺寸",
    bad_ber=0,
    bad_order=0,
    dup_um=0,
    tracks=1,
  )
  let o8 = mxft_opts()
  o8.sampled_only = true
  mxft_check(
    o8,
    name="o8 只有 Sampled 尺寸",
    bad_ber=0,
    bad_order=0,
    dup_um=0,
    tracks=2,
  )
  let l8 = mxf_layout_default()
  mxf_parse_meta(mxft_meta_of(o8), l8)
  match
    mxf_report(container=Container::Mxf, file_size=0L, layout=l8).tracks[0] {
    Video(v) => assert_eq((v.width, v.height), (1440, 1080))
    _ => fail("expected video")
  }
  // 乱序（描述符在轨之前、Preface 在最后）→ 链照样接上
  let o9 = mxft_opts()
  o9.order_scrambled = true
  mxft_check(o9, name="o9 乱序", bad_ber=0, bad_order=0, dup_um=0, tracks=2)
  // 13h 的 Package Marker（Table 17 允许）：BER 项长解析成功 → 其 Instance UID 被登记，后面同 UID 的 53h Marker 算重复
  let o10 = mxft_opts()
  o10.marker_13h = true
  mxft_check(
    o10,
    name="o10 13h Package Marker",
    bad_ber=0,
    bad_order=0,
    dup_um=1,
    tracks=2,
  )
  // 源包 Tracks 数组的项长写成 32 → bad_order 1，轨取不到 → 不出轨
  let o11 = mxft_opts()
  o11.bad_array_item_len = true
  mxft_check(
    o11,
    name="o11 数组项长 32",
    bad_ber=0,
    bad_order=3, // 数组项长不合规（1）+ 源包没有轨，两条描述符显式 Linked Track ID 2/3 对不上（2）
    dup_um=0,
    tracks=0,
  )
}

///|
test "MXF 白盒：描述符归属——孤立描述 / 重复引用 / 同轨冲突双序 / 单轨无 Linked Track ID / 同轨号不同包 / 非 OP1a" {
  // SP 的 47.01 指向不存在的描述 → 没有归属 → 不出轨（描述符本身还在）
  let o1 = mxft_opts()
  o1.orphan_desc = true
  mxft_check(
    o1,
    name="归属 o1 孤立描述",
    bad_ber=0,
    bad_order=1,
    dup_um=0,
    tracks=0,
  )
  // 3F.01 把 CDCI 列两次 → 只算一次（dup_um 1），两条轨照报
  let o2 = mxft_opts()
  o2.dup_desc_ref = true
  mxft_check(
    o2,
    name="归属 o2 重复引用",
    bad_ber=0,
    bad_order=0,
    dup_um=1,
    tracks=2,
  )
  // 两个不同尺寸的 CDCI 都 Linked Track ID = 2（AB / BA / ABA 三种顺序）→ 冲突：一个都不关联，视频轨不出，音频照报
  let o3 = mxft_opts()
  o3.conflict_desc = true
  mxft_check(
    o3,
    name="归属 o3 冲突 AB",
    bad_ber=0,
    bad_order=1,
    dup_um=0,
    tracks=1,
  )
  let l3 = mxf_layout_default()
  mxf_parse_meta(mxft_meta_of(o3), l3)
  match
    mxf_report(container=Container::Mxf, file_size=0L, layout=l3).tracks[0] {
    Audio(_) => ()
    _ => fail("expected audio only (video conflicted)")
  }
  let o3b = mxft_opts()
  o3b.conflict_ba = true
  mxft_check(
    o3b,
    name="归属 o3b 冲突 BA",
    bad_ber=0,
    bad_order=1,
    dup_um=0,
    tracks=1,
  )
  let o3c = mxft_opts()
  o3c.conflict_aba = true
  mxft_check(
    o3c,
    name="归属 o3c 冲突 ABA",
    bad_ber=0,
    bad_order=1,
    dup_um=1,
    tracks=1,
  )
  // 与 CDCI 事实全同的 CDCI3 → 只算一个（重复 1），视频照出一次
  let o3d = mxft_opts()
  o3d.identical_desc = true
  mxft_check(
    o3d,
    name="归属 o3d 事实全同的第二个描述符",
    bad_ber=0,
    bad_order=0,
    dup_um=1,
    tracks=2,
  )
  // 源包只剩一条音频轨、Wave 经 Multiple 来且没有 30.06 → Multiple 下不猜唯一轨 → 不出
  //（CDCI 显式 Linked Track ID = 2 在只剩轨 3 的包里对不上 → 显式非法记 1）
  let o4 = mxft_opts()
  o4.single_desc_no_link = true
  mxft_check(
    o4,
    name="归属 o4 Multiple 下单轨无 Linked Track ID",
    bad_ber=0,
    bad_order=1,
    dup_um=0,
    tracks=0,
  )
  // 同一形状但 47.01 直指 Wave（不经 Multiple）、本包恰一条轨 → 归该轨
  let o4b = mxft_opts()
  o4b.direct_wave_no_link = true
  mxft_check(
    o4b,
    name="归属 o4b 直引单轨无 Linked Track ID",
    bad_ber=0,
    bad_order=0,
    dup_um=0,
    tracks=1,
  )
  let l4b = mxf_layout_default()
  mxf_parse_meta(mxft_meta_of(o4b), l4b)
  match
    mxf_report(container=Container::Mxf, file_size=0L, layout=l4b).tracks[0] {
    Audio(a) => assert_eq((a.id, a.channels), (3, Some(2)))
    _ => fail("expected audio")
  }
  // 显式 Linked Track ID = 9（本包没有轨 9）→ 显式非法，不关联；音频轨不出
  let o4c = mxft_opts()
  o4c.invalid_linked = true
  mxft_check(
    o4c,
    name="归属 o4c 显式非法 Linked Track ID",
    bad_ber=0,
    bad_order=1,
    dup_um=0,
    tracks=1,
  )
  // 同一描述符被两个源包引用后再被第三个引用：归属冲突不恢复 → 两条轨都不出；每个成员记一次冲突（CDCI / Wave / Multiple = 3）；
  // 两个多出来的源包都复用源包 4 的轨对象 [12, 13] → 每包 2 次轨归属冲突 = 4（mxf3 更正：原按重复记 dup_um 4 ✗，轨对象跨包复用同核）
  let o4d = mxft_opts()
  o4d.third_pkg = true
  mxft_check(
    o4d,
    name="归属 o4d 第三个源包引用不恢复",
    bad_ber=0,
    bad_order=7,
    dup_um=0,
    tracks=0,
  )
  // 同轨号不同包：素材包轨 1/2 与文件包轨 2/3 —— 描述符只在文件包内按轨号关联（正例里已含），此处核轨号空间
  // Primer 同标签（48.01）两个不同 UL → 标签歧义，轨号读不到 → 两条轨都不出（Primer 歧义 1 + 两个显式 Linked Track ID 对不上各 1）；
  // 同标签同 UL → 重复，照出
  let o5a = mxft_opts()
  o5a.primer_dup_tag = true
  mxft_check(
    o5a,
    name="归属 o5a Primer 同标签不同 UL",
    bad_ber=0,
    bad_order=3,
    dup_um=0,
    tracks=0,
  )
  let o5b = mxft_opts()
  o5b.primer_dup_same = true
  mxft_check(
    o5b,
    name="归属 o5b Primer 同标签同 UL",
    bad_ber=0,
    bad_order=0,
    dup_um=1,
    tracks=2,
  )
  // 同一属性（32.03 Stored Width）两次、值不同 → 整项不采信 → Stored 矩形缺宽 → 视频不出；值相同 → 保留，照出
  let o5c = mxft_opts()
  o5c.dup_prop_diff = true
  mxft_check(
    o5c,
    name="归属 o5c 同属性不同值",
    bad_ber=0,
    bad_order=1,
    dup_um=0,
    tracks=1,
  )
  let o5d = mxft_opts()
  o5d.dup_prop_same = true
  mxft_check(
    o5d,
    name="归属 o5d 同属性同值",
    bad_ber=0,
    bad_order=0,
    dup_um=1,
    tracks=2,
  )
  // ContentStorage 只列素材包（源包孤立）→ 源包不在可证集合里 → 不出（不算不合规，只是不可证）；
  // Preface 指错 ContentStorage → 链断 → 不出，记 1
  let o5e = mxft_opts()
  o5e.orphan_pkg = true
  mxft_check(
    o5e,
    name="归属 o5e 孤立源包",
    bad_ber=0,
    bad_order=0,
    dup_um=0,
    tracks=0,
  )
  let o5f = mxft_opts()
  o5f.cs_ref_bad = true
  mxft_check(
    o5f,
    name="归属 o5f Preface→ContentStorage 链断",
    bad_ber=0,
    bad_order=1,
    dup_um=0,
    tracks=0,
  )
  // 源包用 13h（Table 17 不许可）→ 整个 Set 不解释、记不合规；Package Marker 13h 正例另有
  let o5g = mxft_opts()
  o5g.sp_13h = true
  mxft_check(
    o5g,
    name="归属 o5g 源包 13h 不许可",
    bad_ber=0,
    bad_order=1,
    dup_um=0,
    tracks=0,
  )
  // 源包 Set 键的固定字节改坏（字节 7 / 10 / 13 / 14 / 16）→ 键不完整，整个 Set 忽略（不算不合规，只是不认）
  for b in [6, 9, 12, 13, 15] {
    let o5h = mxft_opts()
    o5h.set_key_byte = b
    mxft_check(
      o5h,
      name="归属 o5h 源包键字节 \{b + 1} 改坏",
      bad_ber=0,
      bad_order=0,
      dup_um=0,
      tracks=0,
    )
  }
  let l5 = mxf_layout_default()
  mxf_parse_meta(mxft_meta_of(mxft_opts()), l5)
  assert_eq(
    (l5.tracks[0].id, l5.tracks[1].id, l5.tracks[2].id, l5.tracks[3].id),
    (1, 2, 2, 3),
  )
  assert_eq(
    mxf_report(container=Container::Mxf, file_size=0L, layout=l5).tracks.length(),
    2,
  ) // 轨归属在报告的引用补全里做
  assert_eq(l5.tracks[0].pkg, mxft_um(3))
  assert_eq(l5.tracks[2].pkg, mxft_um(4))
  // 非 OP1a 且没有 EssenceContainerData 指认文件包 → 包关系不可证，不出轨；有 ECD 时照出轨
  let o6 = mxft_opts()
  o6.op_not_1a = true
  o6.no_ecd = true
  let f6 = mxft_file(o6)
  let l6 = mxf_layout_default()
  assert_true(mxft_parse_file(f6, l6))
  assert_eq((l6.op_is_1a, l6.ecds.length()), (false, 0))
  assert_eq(
    mxf_report(container=Container::Mxf, file_size=0L, layout=l6).tracks.length(),
    0,
  )
  let o7 = mxft_opts()
  o7.op_not_1a = true
  let f7 = mxft_file(o7)
  let l7 = mxf_layout_default()
  assert_true(mxft_parse_file(f7, l7))
  assert_eq(l7.op_is_1a, false)
  assert_eq(
    mxf_report(container=Container::Mxf, file_size=0L, layout=l7).tracks.length(),
    2,
  )
}

///|
test "MXF 白盒：Primer 上限（4096 条）、批长度不合规、Set 上限（4096）与项上限" {
  let entries : Array[(Int32, Bytes)] = []
  for i in 0..<5000 {
    entries.push((0x8000 + i, mxft_um(i % 250)))
  }
  let layout = mxf_layout_default()
  let primer_klv = mxft_primer(entries) // 16 键 + BER 长度 + 值
  let (plen, phl, pok) = mxf_ber(primer_klv, at=16)
  assert_eq((plen, pok), (90008L, true))
  let pstart = 16 + phl
  let pstop = (pstart.to_int64() + plen).to_int()
  mxf_parse_primer(primer_klv[pstart:pstop].to_owned(), layout~)
  // mxf3 更正：原断言 (4096, true, true) = 截短取前 4096 条仍信前缀 ✗；条目数超上限 → capped 且整个 Primer 不采信（不取前缀）
  assert_eq(
    (layout.primer.length(), layout.capped, layout.truncated),
    (0, true, false),
  )
  // 批项长写成 32 → bad_order、取不到项；Array 头 8 字节同理（Array 与 Batch 同形）
  let bad = mxft_refs_bad_len([mxft_um(1), mxft_um(2)], item_len=32)
  let l2 = mxf_layout_default()
  assert_eq(mxf_ref_batch(bad, layout=l2).length(), 0)
  assert_eq(l2.bad_order, 1)
  // 只有 4 字节项数、没有项长 → bad_order
  let l3 = mxf_layout_default()
  assert_eq(mxf_ref_batch(mxft_be(1, n=4), layout=l3).length(), 0)
  assert_eq(l3.bad_order, 1)
  // 批声明 3 项只有 2 项 → mxf3 更正：原断言取 2、bad_order 1（截短信前缀）✗ → 整批不采信、bad_order 1
  let short = mxft_be(3, n=4) + mxft_be(16, n=4) + mxft_um(1) + mxft_um(2)
  let l4 = mxf_layout_default()
  assert_eq(mxf_ref_batch(short, layout=l4).length(), 0)
  assert_eq(l4.bad_order, 1)
  // Set 数超上限：装了 Primer（只含 3C0A）后 4097 个同 UID 的 Preface → 连 Primer 共处理 4096 个 KLV 后 capped；
  // 重复 UID 记 4095 − 1（第一个登记）
  let primer_only = mxft_primer([
    (0x3C0A, mxft_ul("060e2b34010101010101150200000000")),
  ])
  let (plen2, phl2, _) = mxf_ber(primer_only, at=16)
  let mut meta = primer_only[0:((16 + phl2).to_int64() + plen2).to_int()].to_owned()
  let filler_set = mxft_set(0x2F, [mxft_item(0x3C0A, mxft_um(1))])
  for _ in 0..<4097 {
    meta = meta + filler_set
  }
  let l5 = mxf_layout_default()
  mxf_parse_meta(meta, l5)
  assert_eq((l5.capped, l5.seen.length(), l5.dup_um), (true, 1, 4094))
  // 项数超上限：一个 Set 里 65537 个暗项（标签 0x8000 不在 Primer）
  let items : Array[Bytes] = []
  for _ in 0..<65537 {
    items.push(mxft_item(0x8000, b"\x00"))
  }
  let l6 = mxf_layout_default()
  let big = mxft_set(0x2F, items)
  let (len, hl, _) = mxf_ber(big, at=16)
  let val_at = 16 + hl
  let big_value = big[val_at:(val_at.to_int64() + len).to_int()].to_owned()
  mxf_parse_set(big[0:16].to_owned(), big_value, l6)
  assert_eq((l6.capped, l6.bad_order, l6.dup_um), (true, 0, 0))
}

///|
/// 走查决策层（同步；真实 `mxf_walk` 的读取编排在黑盒 mxf_test.mbt 里用受控 Reader 走公开 probe）：
/// 分区包头 → Fill 跳步 → 头元数据窗口。覆盖无 Fill、Fill v1 / v2、零长填充、大偏移、头短读、BER 非法、
/// 声明长度超剩余、超上限、键不对、HeaderByteCount 超上限 / 超文件尾。
test "MXF 走查决策：分区包头 / Fill 跳步 / 头元数据窗口的边界" {
  // —— 分区包头 ——
  let o = mxft_opts()
  let f = mxft_file(o)
  let size = f.length().to_int64()
  let l = mxf_layout_default()
  assert_eq(mxf_pack_step(f[0:25].to_owned(), size~, layout=l), (104L, 2))
  assert_eq(
    (l.truncated, l.bad_pack, l.bad_ber, l.capped),
    (false, false, 0, false),
  )
  // 头短读（只读到 16 字节键）→ truncated
  let l2 = mxf_layout_default()
  assert_eq(mxf_pack_step(f[0:16].to_owned(), size~, layout=l2), (-1L, 0))
  assert_true(l2.truncated)
  // 长度字段不定长（0x80）→ bad_ber
  let l3 = mxf_layout_default()
  let indefinite = f[0:16].to_owned() +
    Bytes::from_array([0x80]) +
    f[17:25].to_owned()
  assert_eq(mxf_pack_step(indefinite, size~, layout=l3), (-1L, 0))
  assert_eq((l3.bad_ber, l3.bad_pack), (1, false))
  // 键不是头分区（字节 13 = 03）→ bad_pack
  let l4 = mxf_layout_default()
  let not_header = f[0:13].to_owned() +
    Bytes::from_array([0x03]) +
    f[14:25].to_owned()
  assert_eq(mxf_pack_step(not_header, size~, layout=l4), (-1L, 0))
  assert_true(l4.bad_pack)
  // 声明长度超文件剩余（先核再加）：头 25 字节后只剩 100 < 104 → truncated
  let l5 = mxf_layout_default()
  assert_eq(mxf_pack_step(f[0:25].to_owned(), size=118L, layout=l5), (-1L, 0))
  assert_true(l5.truncated)
  assert_eq((l5.bad_pack, l5.pack_len), (false, 0L))
  // 9 字节长格式声明 120、剩余 114 → truncated；声明 2000 但文件够长 → 超上限 capped + bad_pack（后续地址不可信）
  let o6 = mxft_opts()
  o6.pack_len_override = 120L
  let f6 = mxft_file(o6)
  let l6 = mxf_layout_default()
  assert_eq(mxf_pack_step(f6[0:25].to_owned(), size=139L, layout=l6), (-1L, 0))
  assert_true(l6.truncated)
  let o7 = mxft_opts()
  o7.pack_len_override = 2000L
  let f7 = mxft_file(o7)
  let l7 = mxf_layout_default()
  assert_eq(
    mxf_pack_step(f7[0:25].to_owned(), size=f7.length().to_int64(), layout=l7),
    (-1L, 0),
  )
  assert_eq((l7.capped, l7.bad_pack, l7.truncated), (true, true, false))
  // —— Fill 跳步 ——
  // 无 Fill：pos 处就是 Primer 头 → 原地返回、不是 Fill
  let l8 = mxf_layout_default()
  assert_eq(
    mxf_fill_step(f[122:147].to_owned(), pos=122L, size~, layout=l8),
    (122L, false),
  )
  // Fill v2（字节 8 = 02）100 字节 → 跳到 122 + 16 + 2 + 100 = 240
  let o9 = mxft_opts()
  o9.fill_len = 100
  o9.fill_version = 2
  let f9 = mxft_file(o9)
  let l9 = mxf_layout_default()
  assert_eq(
    mxf_fill_step(
      f9[122:147].to_owned(),
      pos=122L,
      size=f9.length().to_int64(),
      layout=l9,
    ),
    (240L, true),
  )
  assert_eq((l9.truncated, l9.bad_ber), (false, 0))
  // Fill v1（字节 8 = 01）零长（81 00，2 字节长度）→ 跳到 122 + 16 + 2
  let o10 = mxft_opts()
  o10.fill_len = 0
  o10.fill_version = 1
  let f10 = mxft_file(o10)
  let l10 = mxf_layout_default()
  assert_eq(
    mxf_fill_step(
      f10[122:140].to_owned(),
      pos=122L,
      size=f10.length().to_int64(),
      layout=l10,
    ),
    (140L, true),
  )
  // 大偏移：Fill 声明 2^40（9 字节长格式）→ 超出文件 → truncated；决策只看了 25 字节头
  let l11 = mxf_layout_default()
  let huge_head = f9[122:138].to_owned() +
    Bytes::from_array([0x88, 0x00, 0x00, 0x00, 0x01, 0x00, 0x00, 0x00, 0x00])
  assert_eq(
    mxf_fill_step(huge_head, pos=122L, size=f9.length().to_int64(), layout=l11),
    (-1L, false),
  )
  assert_eq((l11.truncated, l11.bad_ber), (true, 0))
  // Fill 头短读 / BER 非法
  let l12 = mxf_layout_default()
  assert_eq(
    mxf_fill_step(
      f9[122:138].to_owned(),
      pos=122L,
      size=f9.length().to_int64(),
      layout=l12,
    ),
    (-1L, false),
  )
  assert_true(l12.truncated)
  let l13 = mxf_layout_default()
  let fill_bad_ber = f9[122:138].to_owned() + Bytes::from_array([0x80, 0x00])
  assert_eq(
    mxf_fill_step(
      fill_bad_ber,
      pos=122L,
      size=f9.length().to_int64(),
      layout=l13,
    ),
    (-1L, false),
  )
  assert_eq(l13.bad_ber, 1)
  // —— 头元数据窗口：Primer 键首字节起、HeaderByteCount 圈定 ——
  let (pack_len, fill_total, meta_len) = mxft_regions(o9)
  let lw = mxf_layout_default()
  lw.header_bytes = meta_len
  assert_eq(
    mxf_meta_window(pos=pack_len + fill_total, size~, layout=lw),
    meta_len.to_int(),
  )
  assert_eq((lw.capped, lw.truncated), (false, false))
  // HeaderByteCount 超上限 → 按上限读、capped
  let lw2 = mxf_layout_default()
  lw2.header_bytes = 4194305L
  assert_eq(mxf_meta_window(pos=0L, size=10000000L, layout=lw2), 4194304)
  assert_true(lw2.capped)
  // 超文件尾 → 只读到文件尾、truncated
  let lw3 = mxf_layout_default()
  lw3.header_bytes = meta_len
  assert_eq(mxf_meta_window(pos=size - 100L, size~, layout=lw3), 100)
  assert_true(lw3.truncated)
}

///|
/// 视频轨按 Frame Layout（32.0C）核场高 / 帧高 / 帧率 / 隔行（G.2.1 行 9301–9367、G.2.7 表 行 9552–9578）：
/// 0 全帧 → 高 1080、帧率 25、逐行；1 分离场 → Stored Height 是场高 → 帧高 2160、帧率 25（SR 50 与 Edit 25 一致）、隔行；
/// 2 单场 → 2160 / 25 / 隔行；3 混合场 → 1080 / 25 / 隔行；4 分段帧 → 1080 / 25（SR 50）、隔行；缺失 → 不猜、视频轨不出（mxf3 更正）。
test "MXF 白盒：Frame Layout 五值 + 缺失——场高换帧高、帧率按采样矩形时长、隔行标志；不从未知布局猜帧率" {
  // (布局, 帧高, Sample Rate 分子, 期望帧率 num, den, 隔行)；Edit Rate 固定 25/1
  // mxf4 更正：布局 1 / 4 原表用默认 SR 25 / Edit 25 一概减半报 12.5 —— 25/25 对不上 Note 1，不能证实 SR 是场率 → 这里改用 50/25（→ 25）；
  // 25/25 的歧义见「布局 1/4 的 Sample Rate 只在与 Edit Rate 一致时才减半」那条
  let expect = [
    (0, 1080, 25L, 25L, 1L, Some(false)),
    (1, 2160, 50L, 25L, 1L, Some(true)),
    (2, 2160, 25L, 25L, 1L, Some(true)),
    (3, 1080, 25L, 25L, 1L, Some(true)),
    (4, 1080, 50L, 25L, 1L, Some(true)),
  ]
  for e in expect {
    let o = mxft_opts()
    o.frame_layout = e.0
    o.cdci_sample_num = e.2
    let l = mxf_layout_default()
    mxf_parse_meta(mxft_meta_of(o), l)
    assert_eq(l.descs[1].frame_layout, Some(e.0))
    match
      mxf_report(container=Container::Mxf, file_size=0L, layout=l).tracks[0] {
      Video(v) => {
        assert_eq((v.width, v.height), (1920, e.1))
        assert_eq(
          (v.frame_rate.unwrap().num, v.frame_rate.unwrap().den),
          (e.3, e.4),
        )
        assert_eq(v.interlaced, e.5)
      }
      _ => fail("expected video for layout \{e.0}")
    }
  }
  // 布局缺失：mxf3 更正——原断言「高照报 1080、帧率 None、隔行 None」✗（Stored Height 是帧高还是场高不可证）→ 不猜，视频轨不出
  let o = mxft_opts()
  o.frame_layout = -1
  let l = mxf_layout_default()
  mxf_parse_meta(mxft_meta_of(o), l)
  assert_eq(l.descs[1].frame_layout, None)
  mxft_check(
    o,
    name="布局缺失不猜",
    bad_ber=0,
    bad_order=0,
    dup_um=0,
    tracks=1,
  )
  // 布局 1（场高）但只有 Sampled 矩形：mxf3 更正——原断言「Sampled 的场高语义规范没写 → 不出轨」✗，
  // 行 9592 表与 Stored 表同构 → Sampled 1440×1080 是场高 → 帧高 2160，照出
  let o2 = mxft_opts()
  o2.frame_layout = 1
  o2.sampled_only = true
  let l2 = mxf_layout_default()
  mxf_parse_meta(mxft_meta_of(o2), l2)
  match
    mxf_report(container=Container::Mxf, file_size=0L, layout=l2).tracks[0] {
    Video(v) => assert_eq((v.width, v.height), (1440, 2160))
    _ => fail("expected video")
  }
  mxft_check(
    o2,
    name="布局 o2 分离场 + 只有 Sampled 矩形",
    bad_ber=0,
    bad_order=0,
    dup_um=0,
    tracks=2,
  )
  // 布局 1 且场高 40000 → 帧高 80000 > 65535 溢出 → 不出；布局 0 宽 70000 → 不出
  let o3 = mxft_opts()
  o3.frame_layout = 1
  o3.big_dims = true
  mxft_check(
    o3,
    name="布局 o3 场高 ×2 溢出",
    bad_ber=0,
    bad_order=0,
    dup_um=0,
    tracks=1,
  )
  let o4 = mxft_opts()
  o4.frame_layout = 0
  o4.big_dims = true
  mxft_check(
    o4,
    name="布局 o4 宽 70000 超界",
    bad_ber=0,
    bad_order=0,
    dup_um=0,
    tracks=1,
  )
  // 宽高不拼接：只有 Stored 宽 + 只有 Sampled 高 → 没有一个矩形宽高齐全 → 不出
  let d = mxf_layout_default()
  let desc = {
    um: mxft_um(1),
    pkg: b"",
    owner_conflict: false,
    kind: mxf_kind_cdci,
    linked: None,
    linked_bad: false,
    unmap: false,
    container_duration: None,
    essence_ul: None,
    codec_ul: None,
    picture_coding: None,
    sample_num: 0L,
    sample_den: 0L,
    sound_coding: None,
    frame_layout: Some(0),
    stored_w: Some(1920),
    stored_h: None,
    sampled_w: None,
    sampled_h: Some(1080),
    display_w: None,
    display_h: None,
    channels: None,
    audio_num: 0L,
    audio_den: 0L,
    quant: None,
    // mxf_cdci1：MxfDesc 新增 comp_depth / h_sub / v_sub，旧构造只补空字段（断言与夹具含义不变）
    comp_depth: None,
    h_sub: None,
    v_sub: None,
    subs: [],
  }
  assert_eq(mxf_video_rect(desc), None)
  ignore(d)
}

///|
/// 声音编码名只认 Sound Essence Coding（3D.06）：缺失 → 规范缺省非压缩 → `pcm`（mxf3 更正：原 `pcm_s16le` 的 s/le 在已取文本里没依据）、标识 = 缺省 UL
/// （mxf3 更正：原标识用 30.04 容器 UL ✗）；显式写缺省 UL → 同上；其它 UL（压缩 / 未知）→ 不给名、只报标识；中段错一字节 → 不给名；
/// 只有 12 字节（损坏）→ 不给名不给标识；Channel Count / Quantization 不是 4 字节 → 对应字段 None（位深缺则编码名也不给）。
test "MXF 白盒：声音编码按 3D.06 与 UInt32 严格长度——缺省 / 显式缺省 / 压缩 UL / 中段错 / 残缺 / 2 字节反例" {
  let dflt = "06.0E.2B.34.04.01.01.0A.04.02.02.01.01.00.00.00"
  // 0 缺失 → pcm，标识 = 缺省 UL
  let o0 = mxft_opts()
  let l0 = mxf_layout_default()
  mxf_parse_meta(mxft_meta_of(o0), l0)
  assert_eq(l0.descs[2].sound_coding, None)
  match
    mxf_report(container=Container::Mxf, file_size=0L, layout=l0).tracks[1] {
    Audio(a) => {
      assert_eq((a.codec, a.codec_id), (Some("pcm"), Some(dflt)))
      assert_eq((a.channels, a.bit_depth), (Some(2), Some(16)))
    }
    _ => fail("expected audio")
  }
  // 1 显式缺省 UL → pcm，标识 = 该 UL
  let o1 = mxft_opts()
  o1.sound_coding = 1
  let l1 = mxf_layout_default()
  mxf_parse_meta(mxft_meta_of(o1), l1)
  assert_eq(
    l1.descs[2].sound_coding,
    Some(mxft_ul("060e2b340401010a0402020101000000")),
  )
  match
    mxf_report(container=Container::Mxf, file_size=0L, layout=l1).tracks[1] {
    Audio(a) => assert_eq((a.codec, a.codec_id), (Some("pcm"), Some(dflt)))
    _ => fail("expected audio")
  }
  // 2 其它 UL（压缩 / 未知）→ 不给名，只报标识
  let o2 = mxft_opts()
  o2.sound_coding = 2
  let l2 = mxf_layout_default()
  mxf_parse_meta(mxft_meta_of(o2), l2)
  match
    mxf_report(container=Container::Mxf, file_size=0L, layout=l2).tracks[1] {
    Audio(a) =>
      assert_eq(
        (a.codec, a.codec_id),
        (None, Some("06.0E.2B.34.04.01.01.0A.04.02.02.01.03.00.00.00")),
      )
    _ => fail("expected audio")
  }
  // 3 缺省 UL 中段错一字节 → 不是缺省 → 不给名
  let o3 = mxft_opts()
  o3.sound_coding = 3
  let l3 = mxf_layout_default()
  mxf_parse_meta(mxft_meta_of(o3), l3)
  match
    mxf_report(container=Container::Mxf, file_size=0L, layout=l3).tracks[1] {
    Audio(a) => assert_eq(a.codec, None)
    _ => fail("expected audio")
  }
  // 4 只有 12 字节 → 残缺（损坏 ≠ 缺失）：不给名、不给标识（mxf3 更正：原退回容器 UL ✗）
  let o4 = mxft_opts()
  o4.sound_coding = 4
  let l4 = mxf_layout_default()
  mxf_parse_meta(mxft_meta_of(o4), l4)
  assert_eq(l4.descs[2].sound_coding.unwrap().length(), 12)
  match
    mxf_report(container=Container::Mxf, file_size=0L, layout=l4).tracks[1] {
    Audio(a) => assert_eq((a.codec, a.codec_id), (None, None))
    _ => fail("expected audio")
  }
  // 5 Channel Count 2 字节 → None；6 Quantization 2 字节 → 位深 None、编码名也不给
  let o5 = mxft_opts()
  o5.channel_len = 2
  let l5 = mxf_layout_default()
  mxf_parse_meta(mxft_meta_of(o5), l5)
  match
    mxf_report(container=Container::Mxf, file_size=0L, layout=l5).tracks[1] {
    Audio(a) =>
      assert_eq(
        (a.channels, a.bit_depth, a.codec),
        (None, Some(16), Some("pcm")),
      )
    _ => fail("expected audio")
  }
  let o6 = mxft_opts()
  o6.quant_len = 2
  let l6 = mxf_layout_default()
  mxf_parse_meta(mxft_meta_of(o6), l6)
  match
    mxf_report(container=Container::Mxf, file_size=0L, layout=l6).tracks[1] {
    // mxf4 更正：位深 2 字节 → 位深 None；PCM 名来自 3D.06 不依赖位深 → pcm（原断言 None）
    Audio(a) =>
      assert_eq(
        (a.channels, a.bit_depth, a.codec),
        (Some(2), None, Some("pcm")),
      )
    _ => fail("expected audio")
  }
  // 视频描述符不参与声音编码命名
  match
    mxf_report(container=Container::Mxf, file_size=0L, layout=l0).tracks[0] {
    Video(v) => assert_eq(v.codec, None)
    _ => fail("expected video")
  }
}

///|
/// Primer 头按 HeaderByteCount 限量读（同步决策）：HeaderByteCount 17 → 键 16 + 长度首字节 1（0x58 = 88 短格式）合法；
/// 首字节 0x81 要 1 个续字节而窗口只剩 0 个 → 截断（一个字节都不多读）；键不是 Primer → 不合规；
/// HeaderByteCount 15 → 连键都放不下 → bad_pack、限量为 0；HeaderByteCount 25 → 限量 25，4 字节长格式合法。
test "MXF 白盒：Primer 头限量读——HeaderByteCount 圈住键 + 长度字段，续字节越界一个不读" {
  let primer_key = Bytes::from_array([
    0x06, 0x0E, 0x2B, 0x34, 0x02, 0x05, 0x01, 0x01, 0x0D, 0x01, 0x02, 0x01, 0x01,
    0x05, 0x01, 0x00,
  ])
  // HeaderByteCount 17、长度首字节 0x58（88，短格式）→ (88, 1, true)
  let l1 = mxf_layout_default()
  l1.header_bytes = 17L
  assert_eq(mxf_primer_head_limit(layout=l1), 17)
  assert_eq(
    mxf_primer_head_step(primer_key + Bytes::from_array([0x58]), layout=l1),
    (88L, 1, true),
  )
  // HeaderByteCount 17、长度首字节 0x81（要 1 个续字节）→ 窗口里没有 → 截断
  let l2 = mxf_layout_default()
  l2.header_bytes = 17L
  assert_eq(
    mxf_primer_head_step(primer_key + Bytes::from_array([0x81]), layout=l2),
    (-1L, 0, false),
  )
  assert_eq(
    (l2.truncated, l2.bad_ber.to_int(), l2.bad_order.to_int()),
    (true, 0, 0),
  )
  // 首字节本身非法（0x80 不定长 / 0x89 九字节）→ bad_ber
  let l3 = mxf_layout_default()
  l3.header_bytes = 17L
  assert_eq(
    mxf_primer_head_step(primer_key + Bytes::from_array([0x80]), layout=l3),
    (-1L, 0, false),
  )
  assert_eq(l3.bad_ber, 1)
  let l3b = mxf_layout_default()
  l3b.header_bytes = 25L
  assert_eq(
    mxf_primer_head_step(
      primer_key + Bytes::from_array([0x89, 0, 0, 0, 0, 0, 0, 0, 0]),
      layout=l3b,
    ),
    (-1L, 0, false),
  )
  assert_eq(l3b.bad_ber, 1)
  // 键不是 Primer（Fill 键）→ 不合规
  let l4 = mxf_layout_default()
  l4.header_bytes = 25L
  let fill_key = Bytes::from_array([
    0x06, 0x0E, 0x2B, 0x34, 0x01, 0x01, 0x01, 0x02, 0x03, 0x01, 0x02, 0x10, 0x01,
    0x00, 0x00, 0x00,
  ])
  assert_eq(
    mxf_primer_head_step(fill_key + Bytes::from_array([0x00]), layout=l4),
    (-1L, 0, false),
  )
  assert_eq((l4.bad_order.to_int(), l4.truncated), (1, false))
  // HeaderByteCount 15 → bad_pack、限量 0；16 → 限量 16（没有长度字节 → 截断）；25 → 0x84 四字节长格式合法
  let l5 = mxf_layout_default()
  l5.header_bytes = 15L
  assert_eq(mxf_primer_head_limit(layout=l5), 0)
  assert_true(l5.bad_pack)
  let l6 = mxf_layout_default()
  l6.header_bytes = 16L
  assert_eq(mxf_primer_head_limit(layout=l6), 16)
  assert_eq(mxf_primer_head_step(primer_key, layout=l6), (-1L, 0, false))
  assert_true(l6.truncated)
  let l7 = mxf_layout_default()
  l7.header_bytes = 25L
  assert_eq(mxf_primer_head_limit(layout=l7), 25)
  assert_eq(
    mxf_primer_head_step(
      primer_key + Bytes::from_array([0x84, 0x00, 0x00, 0x02, 0x90]),
      layout=l7,
    ),
    (656L, 5, true),
  )
}

///|
/// 引用步数闸：mxf_step 每调一次 +1，超 mxf_max_steps → capped 且返回 false；索引建一次后查找走桶、不再全扫描。
test "MXF 白盒：引用步数闸与索引——步数累计、超限 capped、索引幂等" {
  let l = mxf_layout_default()
  l.steps = mxf_max_steps
  assert_false(mxf_step(layout=l))
  assert_true(l.capped)
  let o = mxft_opts()
  let f = mxft_file(o)
  let l2 = mxf_layout_default()
  assert_true(mxft_parse_file(f, l2))
  mxf_index(l2)
  let before = l2.idx_track.length()
  mxf_index(l2)
  assert_eq(l2.idx_track.length(), before)
  assert_true(l2.indexed)
  assert_eq(mxf_find_track(l2, mxft_um(12)), 2)
  assert_eq(mxf_find_track(l2, mxft_um(99)), -1)
  assert_eq(mxf_find_pkg_umid(l2, mxft_umid(20)), 1)
  assert_eq(mxf_find_pkg_umid(l2, mxft_umid(99)), -1)
  let steps_before = l2.steps
  let r = mxf_report(container=Container::Mxf, file_size=0L, layout=l2)
  assert_eq(r.tracks.length(), 2)
  assert_true(l2.steps > steps_before)
  assert_false(l2.capped)
}

///|
/// 视频轨帧率取自**描述符**的 30.01 Sample Rate（G.2.2 行 9379–9396：Sample Rate = Stored Rectangles 的速率，
/// 即场率或帧率；Note 1：场采样帧编辑时 Edit Rate 是 Sample Rate 的一半），不拿轨的 4B.01 Edit Rate 折半：
/// 布局 1/4（矩形 = 场）→ 帧率 = Sample Rate / 2；布局 0/2/3（矩形 = 帧）→ 帧率 = Sample Rate；
/// 分离场采样 50 / 编辑 25 → 25 不是 12.5；全帧采样 50 / 编辑 25 → 50 不是 25；缺 / 坏 Sample Rate 不猜；时长仍按编辑单位。
test "MXF 白盒：帧率按描述符 30.01 Sample Rate 与 Frame Layout 算——不拿 Edit Rate 统一折半；分离场 50/25→25、全帧 50/25→50、分数、缺证不猜" {
  // (布局, 采样分子, 采样分母, 编辑分子, 期望帧率 num, den)；时长仍 250 编辑单位 / Edit Rate
  let expect = [
    (1, 50L, 1L, 25L, 25L, 1L), // 分离场：场率 50 → 帧率 25（旧实现拿 Edit Rate 25 / 2 = 12.5 ✗）
    (4, 50L, 1L, 25L, 25L, 1L), // 分段帧：同上
    (0, 50L, 1L, 25L, 50L, 1L), // 全帧：帧率就是 Sample Rate 50（旧实现 25 ✗）
    (2, 50L, 1L, 25L, 50L, 1L), // 单场：矩形时长是帧 → 50（旧实现 25 ✗）
    (3, 25L, 1L, 25L, 25L, 1L), // 混合场：帧高、帧率 = Sample Rate
    (0, 30000L, 1001L, 25L, 30000L, 1001L), // 分数采样率照报
    // mxf4 更正：原 (1, 60000/1001, Edit 25 → 30000/1001) 是「布局 1 一概减半」——SR/2 = 30000/1001 与 Edit 25 对不上，
    // 不能证实 SR 是场率（8520–8528 注：帧编码时 SR = 帧率）→ 改为 None；见下一条测试
  ]
  for e in expect {
    let o = mxft_opts()
    o.frame_layout = e.0
    o.cdci_sample_num = e.1
    o.cdci_sample_den = e.2
    o.sp_v_edit_num = e.3
    let l = mxf_layout_default()
    mxf_parse_meta(mxft_meta_of(o), l)
    assert_eq(l.descs[1].sample_num, e.1)
    match
      mxf_report(container=Container::Mxf, file_size=0L, layout=l).tracks[0] {
      Video(v) => {
        assert_eq(
          (v.frame_rate.unwrap().num, v.frame_rate.unwrap().den),
          (e.4, e.5),
        )
        // 时长仍按各自编辑单位：250 / Edit Rate（25/1）= 10 秒
        assert_eq(
          (v.duration.unwrap().units, v.duration.unwrap().timescale),
          (250L, 25L),
        )
      }
      _ => fail("expected video for layout \{e.0}")
    }
  }
  // 采样率 = 编辑率（最常见）：结果不变，但来源是 30.01
  let o0 = mxft_opts()
  let l0 = mxf_layout_default()
  mxf_parse_meta(mxft_meta_of(o0), l0)
  match
    mxf_report(container=Container::Mxf, file_size=0L, layout=l0).tracks[0] {
    Video(v) =>
      assert_eq(
        (v.frame_rate.unwrap().num, v.frame_rate.unwrap().den),
        (25L, 1L),
      )
    _ => fail("expected video")
  }
  // 缺 30.01 → 帧率不猜（旧实现拿 Edit Rate 报 25/1 ✗）；视频轨照出（尺寸 / 布局可证）
  let o1 = mxft_opts()
  o1.cdci_no_sample = true
  let l1 = mxf_layout_default()
  mxf_parse_meta(mxft_meta_of(o1), l1)
  assert_eq((l1.descs[1].sample_num, l1.descs[1].sample_den), (0L, 0L))
  match
    mxf_report(container=Container::Mxf, file_size=0L, layout=l1).tracks[0] {
    Video(v) => {
      assert_eq(v.frame_rate, None)
      assert_eq((v.width, v.height), (1920, 1080))
    }
    _ => fail("expected video")
  }
  // 采样率非法（分子 0 / 分子高位 / 分母 0）→ 不猜
  for bad in [(0L, 1L), (0xFFFFFFFFL, 1L), (25L, 0L)] {
    let o = mxft_opts()
    o.cdci_sample_num = bad.0
    o.cdci_sample_den = bad.1
    let l = mxf_layout_default()
    mxf_parse_meta(mxft_meta_of(o), l)
    match
      mxf_report(container=Container::Mxf, file_size=0L, layout=l).tracks[0] {
      Video(v) => assert_eq(v.frame_rate, None)
      _ => fail("expected video")
    }
  }
}

///|
/// Rational 按行 1135 是**两个有符号 Int32**（分子、分母）：mxf_be 读出的是无符号数，要按补码转回有符号；
/// 分子分母都必须严格 > 0 才合法——高位（负数）/ 零 / 长度不是 8 一律 None；极大值 0x7FFFFFFF 合法。含音频 3D.03 与轨 Edit Rate。
test "MXF 白盒：Rational 是两个有符号 Int32——分子分母严格正；高位 / 零 / 非 8 字节 / 极大值（含音频 3D.03、轨 Edit Rate）" {
  // (-1, 1) → None（旧实现读成 0xFFFFFFFF 并接受 ✗）
  assert_eq(mxf_opt_ratio(Some(b"\xFF\xFF\xFF\xFF\x00\x00\x00\x01")), None)
  // (1, -1) → None
  assert_eq(mxf_opt_ratio(Some(b"\x00\x00\x00\x01\xFF\xFF\xFF\xFF")), None)
  // (0, 1) / (1, 0) → None
  assert_eq(mxf_opt_ratio(Some(b"\x00\x00\x00\x00\x00\x00\x00\x01")), None)
  assert_eq(mxf_opt_ratio(Some(b"\x00\x00\x00\x01\x00\x00\x00\x00")), None)
  // 高位最小负数 0x80000000 → None
  assert_eq(mxf_opt_ratio(Some(b"\x80\x00\x00\x00\x00\x00\x00\x01")), None)
  // 极大值 0x7FFFFFFF 合法
  assert_eq(
    mxf_opt_ratio(Some(b"\x7F\xFF\xFF\xFF\x00\x00\x00\x01")),
    Some((0x7FFFFFFFL, 1L)),
  )
  assert_eq(
    mxf_opt_ratio(Some(b"\x00\x00\x00\x01\x7F\xFF\xFF\xFF")),
    Some((1L, 0x7FFFFFFFL)),
  )
  // 长度不是 8 → None
  assert_eq(mxf_opt_ratio(Some(b"\x00\x00\x00\x19\x00\x00\x00\x01\x00")), None)
  assert_eq(mxf_opt_ratio(Some(b"\x00\x00\x00\x19\x00\x00\x00")), None)
  assert_eq(mxf_opt_ratio(None), None)
  // 音频 3D.03 写 (-48000, 1)（FF FF 44 80 00 00 00 01）→ sample_rate None；写 (0, 1) → None
  let oa = mxft_opts()
  oa.wave_sample_num = 0xFFFF4480L
  let la = mxf_layout_default()
  mxf_parse_meta(mxft_meta_of(oa), la)
  match
    mxf_report(container=Container::Mxf, file_size=0L, layout=la).tracks[1] {
    Audio(a) => {
      assert_eq(a.sample_rate, None)
      assert_eq(a.codec, Some("pcm"))
    }
    _ => fail("expected audio")
  }
  let ob = mxft_opts()
  ob.wave_sample_num = 0L
  let lb = mxf_layout_default()
  mxf_parse_meta(mxft_meta_of(ob), lb)
  match
    mxf_report(container=Container::Mxf, file_size=0L, layout=lb).tracks[1] {
    Audio(a) => assert_eq(a.sample_rate, None)
    _ => fail("expected audio")
  }
  // 轨 Edit Rate 写 (-1, 1) → 该轨自己的 Edit Rate 读成 (0, 0)、按它换算的时长不猜（旧实现读成 4294967295 并报 250/4294967295 ✗）；
  // 报告里的时长来自素材包轨（它自己的 Edit Rate 25/1 合法）→ 250/25；帧率取 30.01 不受影响
  let oe = mxft_opts()
  oe.sp_v_edit_num = 0xFFFFFFFFL
  let le = mxf_layout_default()
  mxf_parse_meta(mxft_meta_of(oe), le)
  assert_eq((le.tracks[2].edit_num, le.tracks[2].edit_den), (0L, 0L))
  assert_eq(
    mxf_duration_of(Some(250L), le.tracks[2].edit_num, le.tracks[2].edit_den),
    None,
  )
  match
    mxf_report(container=Container::Mxf, file_size=0L, layout=le).tracks[0] {
    Video(v) => {
      assert_eq(
        (v.duration.unwrap().units, v.duration.unwrap().timescale),
        (250L, 25L),
      )
      assert_eq(
        (v.frame_rate.unwrap().num, v.frame_rate.unwrap().den),
        (25L, 1L),
      )
    }
    _ => fail("expected video")
  }
}

///|
/// 三张高度表（Stored 行 9565 / Sampled 9592 / Display 9676）同构：布局 1/2 → 场高、0/3/4 → 帧高。
/// 三个矩形各自独立成对取宽高、各自按表换算并防溢出，不拼接；布局缺失 / 坏值 / 非 1 字节 → 不猜（不出轨）。
test "MXF 白盒：三张高度表各自独立——Sampled 540→1080、Display 540→1080、仅 Sampled / 仅 Display 都按表；布局缺 / 坏 / 非 1 字节不猜" {
  // 仅 Sampled（960 × 540）+ 分离场 → 960 × 1080（旧实现「规范没写」→ 不出 ✗）
  let o1 = mxft_opts()
  o1.sampled_only = true
  o1.sampled_540 = true
  o1.frame_layout = 1
  let l1 = mxf_layout_default()
  mxf_parse_meta(mxft_meta_of(o1), l1)
  match
    mxf_report(container=Container::Mxf, file_size=0L, layout=l1).tracks[0] {
    Video(v) => assert_eq((v.width, v.height), (960, 1080))
    _ => fail("expected video")
  }
  // 仅 Sampled + 单场 → 同样 ×2
  let o2 = mxft_opts()
  o2.sampled_only = true
  o2.sampled_540 = true
  o2.frame_layout = 2
  let l2 = mxf_layout_default()
  mxf_parse_meta(mxft_meta_of(o2), l2)
  match
    mxf_report(container=Container::Mxf, file_size=0L, layout=l2).tracks[0] {
    Video(v) => assert_eq((v.width, v.height), (960, 1080))
    _ => fail("expected video")
  }
  // 仅 Display（1920 × 540）+ 分离场 → 1920 × 1080
  let o3 = mxft_opts()
  o3.display_only = true
  o3.frame_layout = 1
  let l3 = mxf_layout_default()
  mxf_parse_meta(mxft_meta_of(o3), l3)
  match
    mxf_report(container=Container::Mxf, file_size=0L, layout=l3).tracks[0] {
    Video(v) => assert_eq((v.width, v.height), (1920, 1080))
    _ => fail("expected video")
  }
  // 仅 Display + 全帧 → 1920 × 540（不 ×2）
  let o4 = mxft_opts()
  o4.display_only = true
  o4.frame_layout = 0
  let l4 = mxf_layout_default()
  mxf_parse_meta(mxft_meta_of(o4), l4)
  match
    mxf_report(container=Container::Mxf, file_size=0L, layout=l4).tracks[0] {
    Video(v) => assert_eq((v.width, v.height), (1920, 540))
    _ => fail("expected video")
  }
  // 布局缺失 → 不猜（旧实现照报 1080 ✗）
  let o5 = mxft_opts()
  o5.frame_layout = -1
  mxft_check(
    o5,
    name="高度 o5 布局缺失",
    bad_ber=0,
    bad_order=0,
    dup_um=0,
    tracks=1,
  )
  // 布局坏值 5 / 非 1 字节 → 不猜
  let o6 = mxft_opts()
  o6.frame_layout = 5
  mxft_check(
    o6,
    name="高度 o6 布局坏值",
    bad_ber=0,
    bad_order=0,
    dup_um=0,
    tracks=1,
  )
  let o7 = mxft_opts()
  o7.frame_layout_len = 2
  mxft_check(
    o7,
    name="高度 o7 布局非 1 字节",
    bad_ber=0,
    bad_order=0,
    dup_um=0,
    tracks=1,
  )
}

///|
/// 编码标识：视频只认 32.01 Picture Essence Coding（行 8747 / 10609），30.04 是封装不当编码；
/// 声音 3D.06 **缺失**（按规范缺省非压缩）≠ **损坏**（长度非 16）≠ **冲突**（两个不同值）——后两者既不取缺省也不任选；
/// 可证的事实只有「非压缩 PCM + 位深 + 小端」，符号 / 8 位 / 非整字节在已取文本里没依据 → 编码名只给 `pcm`，不写 s/u/位深/端序。
test "MXF 白盒：视频编码标识只认 32.01；声音 3D.06 缺失 ≠ 损坏 ≠ 冲突；PCM 名只报可证的 pcm，位深另报；8 / 20 / 0 位" {
  let gc_picture = "06.0E.2B.34.04.01.01.01.0D.01.03.01.02.01.01.00"
  let dflt = "06.0E.2B.34.04.01.01.0A.04.02.02.01.01.00.00.00"
  // 默认：视频 codec_id None（旧实现把 30.04 容器 UL 当编码 ✗）；音频 pcm + 位深 16 + 标识 = 缺省 UL
  let l0 = mxf_layout_default()
  mxf_parse_meta(mxft_meta_of(mxft_opts()), l0)
  let r0 = mxf_report(container=Container::Mxf, file_size=0L, layout=l0)
  match r0.tracks[0] {
    Video(v) => assert_eq((v.codec, v.codec_id), (None, None))
    _ => fail("expected video")
  }
  match r0.tracks[1] {
    Audio(a) => {
      assert_eq((a.codec, a.bit_depth), (Some("pcm"), Some(16)))
      assert_eq(a.codec_id, Some(dflt))
      assert_eq(a.channels, Some(2))
    }
    _ => fail("expected audio")
  }
  // 写了 32.01 → 视频编码标识 = 该 UL（夹具值）
  let o1 = mxft_opts()
  o1.picture_coding = 1
  let l1 = mxf_layout_default()
  mxf_parse_meta(mxft_meta_of(o1), l1)
  match
    mxf_report(container=Container::Mxf, file_size=0L, layout=l1).tracks[0] {
    Video(v) =>
      assert_eq(
        v.codec_id,
        Some("06.0E.2B.34.01.01.01.02.04.01.06.01.01.03.01.00"),
      )
    _ => fail("expected video")
  }
  // 3D.06 显式写缺省 UL → 同缺失
  let o2 = mxft_opts()
  o2.sound_coding = 1
  let l2 = mxf_layout_default()
  mxf_parse_meta(mxft_meta_of(o2), l2)
  match
    mxf_report(container=Container::Mxf, file_size=0L, layout=l2).tracks[1] {
    Audio(a) =>
      assert_eq(
        (a.codec, a.codec_id, a.bit_depth),
        (Some("pcm"), Some(dflt), Some(16)),
      )
    _ => fail("expected audio")
  }
  // 3D.06 其它 UL（压缩 / 未知）→ 不给名、标识 = 该 UL
  let o3 = mxft_opts()
  o3.sound_coding = 2
  let l3 = mxf_layout_default()
  mxf_parse_meta(mxft_meta_of(o3), l3)
  match
    mxf_report(container=Container::Mxf, file_size=0L, layout=l3).tracks[1] {
    Audio(a) =>
      assert_eq(
        (a.codec, a.codec_id),
        (None, Some("06.0E.2B.34.04.01.01.0A.04.02.02.01.03.00.00.00")),
      )
    _ => fail("expected audio")
  }
  // 3D.06 损坏（12 字节）→ 不给名、不给标识（旧实现退回 30.04 容器 ✗）
  let o4 = mxft_opts()
  o4.sound_coding = 4
  let l4 = mxf_layout_default()
  mxf_parse_meta(mxft_meta_of(o4), l4)
  match
    mxf_report(container=Container::Mxf, file_size=0L, layout=l4).tracks[1] {
    Audio(a) => {
      assert_eq((a.codec, a.codec_id), (None, None))
      assert_eq(a.bit_depth, Some(16))
    }
    _ => fail("expected audio")
  }
  // 3D.06 冲突（两个不同 UL）→ 不给名、不给标识、不取缺省（旧实现标识退回容器 ✗）
  let o5 = mxft_opts()
  o5.sound_coding_conflict = true
  let l5 = mxf_layout_default()
  mxf_parse_meta(mxft_meta_of(o5), l5)
  assert_eq((l5.bad_order, l5.descs[2].sound_coding.unwrap().length()), (1, 0))
  match
    mxf_report(container=Container::Mxf, file_size=0L, layout=l5).tracks[1] {
    Audio(a) =>
      assert_eq((a.codec, a.codec_id, a.bit_depth), (None, None, Some(16)))
    _ => fail("expected audio")
  }
  // 位深 8 / 20：可证的只有「pcm + 位深」，不写 u8 / s20；位深 0 → 不给名、位深 None
  for q in [8L, 20L] {
    let o = mxft_opts()
    o.quant_value = q
    let l = mxf_layout_default()
    mxf_parse_meta(mxft_meta_of(o), l)
    match
      mxf_report(container=Container::Mxf, file_size=0L, layout=l).tracks[1] {
      Audio(a) =>
        assert_eq((a.codec, a.bit_depth), (Some("pcm"), Some(q.to_int())))
      _ => fail("expected audio")
    }
  }
  // 位深 0：mxf4 更正——原断言 (None, None, 缺省 UL)「不给名」；PCM 事实只来自 3D.06，与位深无关 → 名 pcm、位深 None
  let o7 = mxft_opts()
  o7.quant_value = 0L
  let l7 = mxf_layout_default()
  mxf_parse_meta(mxft_meta_of(o7), l7)
  match
    mxf_report(container=Container::Mxf, file_size=0L, layout=l7).tracks[1] {
    Audio(a) =>
      assert_eq(
        (a.codec, a.bit_depth, a.codec_id),
        (Some("pcm"), None, Some(dflt)),
      )
    _ => fail("expected audio")
  }
  ignore(gc_picture)
}

///|
/// 批与 Primer 严格按 8+16n / 8+18n：批头声明的项数必须与实际一致、项长 16 / 18、不能有余字节；
/// 不符就整批不采信（旧实现截短取 min 仍信前缀 ✗）；上限照旧 capped。
test "MXF 白盒：批 / Primer 严格 8+16n / 8+18n——声明项数与实际不符整批不采信，不取前缀" {
  // 源包 Tracks 批：声明 1 项、实际 2 项（多出余字节）→ 旧实现取第 1 条出轨 ✗ → 整批不采信 → 0 轨
  let o1 = mxft_opts()
  o1.tracks_count_override = 1
  mxft_check(
    o1,
    name="批 o1 声明 1 实际 2",
    bad_ber=0,
    bad_order=3,
    dup_um=0,
    tracks=0,
  )
  // 声明 3 项、实际 2 项（项数不足）→ 旧实现取前 2 条出轨 ✗
  let o2 = mxft_opts()
  o2.tracks_count_override = 3
  mxft_check(
    o2,
    name="批 o2 声明 3 实际 2",
    bad_ber=0,
    bad_order=3,
    dup_um=0,
    tracks=0,
  )
  // Primer：声明 35 条、实际 37（余字节）→ 旧实现取前 35 条 ✗ → 整个 Primer 不采信 → 全暗
  let o3 = mxft_opts()
  o3.primer_count_override = 35
  let l3 = mxf_layout_default()
  mxf_parse_meta(mxft_meta_of(o3), l3)
  assert_eq((l3.primer.length(), l3.bad_order.to_int()), (0, 1))
  mxft_check(
    o3,
    name="Primer o3 声明 35 实际 37",
    bad_ber=0,
    bad_order=2,
    dup_um=0,
    tracks=0,
  )
  // Primer：声明 40 条、实际 37（不足）→ 旧实现取 37 + truncated ✗
  let o4 = mxft_opts()
  o4.primer_count_override = 40
  mxft_check(
    o4,
    name="Primer o4 声明 40 实际 37",
    bad_ber=0,
    bad_order=2,
    dup_um=0,
    tracks=0,
  )
  // 3F.01 批同样严格（用 mxft_refs 直接测解析函数）
  let l5 = mxf_layout_default()
  assert_eq(
    mxf_ref_batch(mxft_refs([mxft_um(30), mxft_um(31)]), layout=l5).length(),
    2,
  )
  assert_eq((l5.bad_order.to_int(), l5.capped), (0, false))
  assert_eq(
    mxf_ref_batch(
      mxft_refs([mxft_um(30), mxft_um(31)], count_override=1),
      layout=l5,
    ).length(),
    0,
  )
  assert_eq(l5.bad_order.to_int(), 1)
  assert_eq(
    mxf_ref_batch(
      mxft_refs([mxft_um(30), mxft_um(31)], count_override=3),
      layout=l5,
    ).length(),
    0,
  )
  assert_eq(l5.bad_order.to_int(), 2)
  // 项数超上限 → capped 且整批不采信（不取前 4096）
  let many : Array[Bytes] = []
  for i in 0..<5000 {
    many.push(mxft_um(i))
  }
  let l6 = mxf_layout_default()
  let got = mxf_ref_batch(mxft_refs(many), layout=l6)
  assert_true(l6.capped)
  assert_eq(got.length(), 0)
}

///|
/// 3C.0A 重复的对象不能先来先得：同一个 Instance UID 出现两次 → 两个都不可引用（旧实现留第一个 ✗）；
/// 同包两条轨同一个 Track ID → Linked Track ID 歧义，描述符不关联；轨对象被两个可信包复用 → 同描述符冲突一样处理，不出。
test "MXF 白盒：重复 3C.0A 两个都不可引用；同包重复轨号不关联；轨对象跨包复用同核" {
  // 两条轨同一个 UM(12)：旧实现留第一条、视频照出 ✗ → 新：都不可引用 → 0 轨
  let o1 = mxft_opts()
  o1.dup_sp_video_um = true
  mxft_check(
    o1,
    name="重复 o1 同 UM 两条轨",
    bad_ber=0,
    bad_order=4,
    dup_um=1,
    tracks=0,
  )
  // 同包两条轨 Track ID 都是 3：旧实现 Wave 对两条都匹配、出两条音频 ✗ → 新：歧义不关联 → 0 轨
  let o2 = mxft_opts()
  o2.dup_track_id = true
  mxft_check(
    o2,
    name="重复 o2 同包重复轨号",
    bad_ber=0,
    bad_order=2,
    dup_um=0,
    tracks=0,
  )
  // 源包 40 复用源包 4 的轨对象 [12, 13]：轨归属冲突 + 描述符归属冲突 → 0 轨
  let o3 = mxft_opts()
  o3.track_reuse = true
  mxft_check(
    o3,
    name="重复 o3 轨对象跨包复用",
    bad_ber=0,
    bad_order=5,
    dup_um=0,
    tracks=0,
  )
  // 无关轨隔离：以上冲突不波及别的包（素材包轨仍正常归属；归属在报告的引用补全里做）
  let l4 = mxf_layout_default()
  mxf_parse_meta(mxft_meta_of(o3), l4)
  ignore(mxf_report(container=Container::Mxf, file_size=0L, layout=l4))
  assert_eq(l4.tracks[0].pkg, mxft_um(3))
  assert_eq(l4.tracks[1].pkg, mxft_um(3))
}

///|
/// 30.06 Linked Track ID 「写了但不合法」（短体 / 高位 / 冲突）不等于「缺失」：缺失且 47.01 直引、本包恰一条轨 → 归该轨；
/// 写了但不合法 → 不关联、不兜底（旧实现都变 None 再误触发唯一轨兜底 ✗）。
test "MXF 白盒：30.06 短体 / 高位 / 冲突是「写了但不合法」——不得触发唯一轨兜底；真缺失才兜底" {
  // 真缺失 → 兜底（正例，旧实现同样出）
  let o0 = mxft_opts()
  o0.direct_wave_no_link = true
  mxft_check(
    o0,
    name="30.06 o0 真缺失兜底",
    bad_ber=0,
    bad_order=0,
    dup_um=0,
    tracks=1,
  )
  // 短体（2 字节）→ 不兜底
  let o1 = mxft_opts()
  o1.direct_wave = true
  o1.linked_len = 2
  mxft_check(
    o1,
    name="30.06 o1 短体",
    bad_ber=0,
    bad_order=1,
    dup_um=0,
    tracks=0,
  )
  // 高位 0x80000003 → 不兜底
  let o2 = mxft_opts()
  o2.direct_wave = true
  o2.linked_value = 0x80000003L
  mxft_check(
    o2,
    name="30.06 o2 高位",
    bad_ber=0,
    bad_order=1,
    dup_um=0,
    tracks=0,
  )
  // 冲突（两次、值不同）→ 不兜底（解析时同属性异值记 1 + 补全时不合法记 1 = 2）
  let o3 = mxft_opts()
  o3.direct_wave = true
  o3.linked_conflict = true
  mxft_check(
    o3,
    name="30.06 o3 冲突",
    bad_ber=0,
    bad_order=2,
    dup_um=0,
    tracks=0,
  )
  // 解析层：短体 / 高位 / 冲突 → linked_bad = true；缺失 → linked None 且 bad false
  for k in [1, 2, 3] {
    let o = mxft_opts()
    o.direct_wave = true
    if k == 1 {
      o.linked_len = 2
    } else if k == 2 {
      o.linked_value = 0x80000003L
    } else {
      o.linked_conflict = true
    }
    let l = mxf_layout_default()
    mxf_parse_meta(mxft_meta_of(o), l)
    assert_eq((l.descs[2].linked, l.descs[2].linked_bad), (None, true))
  }
  let o4 = mxft_opts()
  o4.direct_wave_no_link = true
  let l4 = mxf_layout_default()
  mxf_parse_meta(mxft_meta_of(o4), l4)
  assert_eq((l4.descs[2].linked, l4.descs[2].linked_bad), (None, false))
}

///|
/// ECD 只用可信 ContentStorage 19.02（行 6830 / 10542）所指的：孤立 ECD（不在 19.02 批里）不参与过滤——
/// 旧实现收所有 ECD，一个孤立 ECD 就把 OP1a 的正常轨全滤掉 ✗。
test "MXF 白盒：ECD 只认可信 ContentStorage 19.02 所指——孤立 ECD 不得过滤正常轨" {
  let o1 = mxft_opts()
  o1.orphan_ecd_only = true
  let l1 = mxf_layout_default()
  assert_true(mxft_parse_file(mxft_file(o1), l1)) // 走完整文件：OP1a 要从分区包读
  assert_eq((l1.op_is_1a, l1.ecds.length(), l1.cs_ecds.length()), (true, 1, 0))
  let r1 = mxf_report(container=Container::Mxf, file_size=0L, layout=l1)
  assert_eq(r1.tracks.length(), 2)
  // 19.02 所指的 ECD 照常：OP 非 1a 时靠它指认文件包
  let o2 = mxft_opts()
  o2.op_not_1a = true
  let l2 = mxf_layout_default()
  assert_true(mxft_parse_file(mxft_file(o2), l2))
  assert_eq(
    mxf_report(container=Container::Mxf, file_size=0L, layout=l2).tracks.length(),
    2,
  )
  // OP 非 1a 且 19.02 没列 ECD、只有孤立 ECD → 包关系不可证 → 0 轨
  let o3 = mxft_opts()
  o3.op_not_1a = true
  o3.orphan_ecd_only = true
  let l3 = mxf_layout_default()
  assert_true(mxft_parse_file(mxft_file(o3), l3))
  assert_eq(
    mxf_report(container=Container::Mxf, file_size=0L, layout=l3).tracks.length(),
    0,
  )
}

///|
/// Preface / ContentStorage 冲突同核：两个 Preface 的 3B.03 指不同 ContentStorage → 哪个都不可证（旧实现留第一个 ✗）；
/// 同指 → 重复；两个 ContentStorage 列不同的包 → 不可证（旧实现留第一个 ✗）。
test "MXF 白盒：Preface / ContentStorage 冲突同核——不同 3B.03 / 不同 Packages 批 → 不可证；相同 → 重复" {
  let o1 = mxft_opts()
  o1.preface_conflict = true
  mxft_check(
    o1,
    name="PC o1 Preface 冲突",
    bad_ber=0,
    bad_order=2,
    dup_um=0,
    tracks=0,
  )
  let o2 = mxft_opts()
  o2.preface_dup = true
  mxft_check(
    o2,
    name="PC o2 Preface 重复",
    bad_ber=0,
    bad_order=0,
    dup_um=1,
    tracks=2,
  )
  let o3 = mxft_opts()
  o3.cs_conflict = true
  mxft_check(
    o3,
    name="PC o3 ContentStorage 冲突",
    bad_ber=0,
    bad_order=2,
    dup_um=0,
    tracks=0,
  )
}

///|
/// 引用总工作量有界：mxf_trusted 去重用哈希集合；attach 的成员去重 / 同轨裁定 / 轨号歧义都计步；
/// 步数耗尽后每层立刻退出、报告为空；用同轨 N 个事实全同的描述符做实证——N=1200 不触闸、N=1600 触闸即停。
test "MXF 白盒：引用总工作量有界——步数闸按桶内比较计步、耗尽即停并空报告；N=1200 不触闸 / N=1600 触闸" {
  // N = 1200：1201 个 CDCI 挂同轨，两两比较 1201×1200/2 ≈ 72 万步 < 2^20 → 不触闸，只出一次（其余记重复）
  let o1 = mxft_opts()
  o1.extra_cdci_count = 1200
  let l1 = mxf_layout_default()
  mxf_parse_meta(mxft_meta_of(o1), l1)
  assert_eq(l1.descs.length(), 1203)
  let r1 = mxf_report(container=Container::Mxf, file_size=0L, layout=l1)
  assert_eq(r1.tracks.length(), 2)
  assert_false(l1.capped)
  assert_true(l1.steps > 700_000L)
  assert_true(l1.steps <= mxf_max_steps)
  assert_eq(l1.dup_um.to_int(), 1200)
  // N = 1600：1601×1600/2 ≈ 128 万步 > 2^20 → 触闸即停、空报告
  let o2 = mxft_opts()
  o2.extra_cdci_count = 1600
  let l2 = mxf_layout_default()
  mxf_parse_meta(mxft_meta_of(o2), l2)
  let r2 = mxf_report(container=Container::Mxf, file_size=0L, layout=l2)
  assert_true(l2.capped)
  assert_eq(r2.tracks.length(), 0)
  assert_true(l2.steps <= mxf_max_steps + 4096L)
  // mxf_trusted 对重复的 Packages 批去重（哈希集合，不线性）
  let l3 = mxf_layout_default()
  l3.cs_ref = Some(mxft_um(2))
  l3.cs_um = Some(mxft_um(2))
  for _ in 0..<1000 {
    l3.cs_pkgs.push(mxft_um(3))
    l3.cs_pkgs.push(mxft_um(4))
  }
  assert_eq(mxf_trusted(l3), [mxft_um(3), mxft_um(4)])
}

///|
/// 布局 1 / 4（采样矩形时长 = 场，G.2.1.2 / G.2.1.5）下 Sample Rate 不能一概减半：行 8520–8528 注明 DV / MPEG-2 帧编码时 SR = 帧率，
/// 我们读不到编码登记表，只能用 G.2.2 Note 1（场采样帧编辑时 Edit Rate = SR / 2）核一致性：SR/2 == Edit Rate → 帧率 = SR/2（50/25 → 25）；
/// SR == Edit Rate（25/25、PsF 24/24）→ 歧义，不猜（旧实现强报 12.5 / 12 ✗）；两者都对不上 → None。分数同理。
test "MXF 白盒：布局 1/4 的 Sample Rate 只在与 Edit Rate 一致时才减半——50/25→25、25/25 与 PsF 24/24 不猜、分数、对不上不猜" {
  let expect = [
    (1, 50L, 1L, 25L, 1L, 25L, 1L), // 场率 50 / 编辑 25 → 25（保留）
    (1, 25L, 1L, 25L, 1L, 0L, 0L), // 25/25：歧义 → None（旧 12.5 ✗）
    (1, 25L, 1L, 25L, 2L, 25L, 2L), // 25 / 编辑 12.5 → SR/2 = Edit → 12.5
    (1, 50L, 1L, 50L, 1L, 0L, 0L), // 50/50（场编辑）：SR == Edit → 歧义 → None
    (4, 24L, 1L, 24L, 1L, 0L, 0L), // PsF 24/24：歧义 → None（旧 12 ✗）
    (4, 48L, 1L, 24L, 1L, 24L, 1L), // 分段帧 48/24 → 24
    (4, 24L, 1L, 12L, 1L, 12L, 1L), // 24/12 → 12
    (1, 60000L, 1001L, 30000L, 1001L, 30000L, 1001L), // 分数：60000/1001 场率、编辑 30000/1001 → 30000/1001
    (1, 60000L, 1001L, 25L, 1L, 0L, 0L), // 分数场率、编辑 25 对不上 → None
    (0, 50L, 1L, 25L, 1L, 50L, 1L), // 全帧：矩形就是帧，与 Edit Rate 无关
  ]
  for e in expect {
    let o = mxft_opts()
    o.frame_layout = e.0
    o.cdci_sample_num = e.1
    o.cdci_sample_den = e.2
    o.sp_v_edit_num = e.3
    o.sp_v_edit_den = e.4
    let l = mxf_layout_default()
    mxf_parse_meta(mxft_meta_of(o), l)
    let r = mxf_report(container=Container::Mxf, file_size=0L, layout=l)
    match r.tracks[0] {
      Video(v) =>
        if e.5 == 0L {
          assert_eq(v.frame_rate, None)
        } else {
          assert_eq(
            (v.frame_rate.unwrap().num, v.frame_rate.unwrap().den),
            (e.5, e.6),
          )
        }
      _ => fail("expected video for layout \{e.0}")
    }
  }
}

///|
/// PCM 事实只来自 3D.06（缺失 / 等于缺省 UL），与位深无关：位深缺失（3D.01 不写）/ 0 / > 64 → 编码名仍是 `pcm`、位深 None
/// （mxf3 校验单 §7 写的「给 pcm 名不给位深」与当时 mxf_codec 实际不给名不符——mxf4 按原则改：名只依赖 3D.06，位深另报）。
test "MXF 白盒：PCM 名不依赖位深——3D.01 缺失 / 0 / 100 → codec pcm、bit_depth None；损坏 / 冲突的 3D.06 仍不给名" {
  // 位深缺失
  let o1 = mxft_opts()
  o1.no_quant = true
  let l1 = mxf_layout_default()
  mxf_parse_meta(mxft_meta_of(o1), l1)
  assert_eq(l1.descs[2].quant, None)
  match
    mxf_report(container=Container::Mxf, file_size=0L, layout=l1).tracks[1] {
    Audio(a) =>
      assert_eq(
        (a.codec, a.bit_depth, a.codec_id),
        (
          Some("pcm"),
          None,
          Some("06.0E.2B.34.04.01.01.0A.04.02.02.01.01.00.00.00"),
        ),
      )
    _ => fail("expected audio")
  }
  // 位深 0 / 100（超出 AudioTrack 位深字段口径 1..=64）
  for q in [0L, 100L] {
    let o = mxft_opts()
    o.quant_value = q
    let l = mxf_layout_default()
    mxf_parse_meta(mxft_meta_of(o), l)
    match
      mxf_report(container=Container::Mxf, file_size=0L, layout=l).tracks[1] {
      Audio(a) => assert_eq((a.codec, a.bit_depth), (Some("pcm"), None))
      _ => fail("expected audio")
    }
  }
  // 损坏 / 冲突的 3D.06 仍不给名（位深在也不行）
  let o3 = mxft_opts()
  o3.sound_coding = 4
  let l3 = mxf_layout_default()
  mxf_parse_meta(mxft_meta_of(o3), l3)
  match
    mxf_report(container=Container::Mxf, file_size=0L, layout=l3).tracks[1] {
    Audio(a) => assert_eq((a.codec, a.bit_depth), (None, Some(16)))
    _ => fail("expected audio")
  }
  let o4 = mxft_opts()
  o4.sound_coding_conflict = true
  let l4 = mxf_layout_default()
  mxf_parse_meta(mxft_meta_of(o4), l4)
  match
    mxf_report(container=Container::Mxf, file_size=0L, layout=l4).tracks[1] {
    Audio(a) => assert_eq((a.codec, a.bit_depth), (None, Some(16)))
    _ => fail("expected audio")
  }
}

///|
/// 同一个 Set 里 3C.0A 写了两个不同值（AB / BA / ABA）→ 两个 UID 都不可引用、这个 Set 不采信（旧实现只收第一个 ✗）；
/// 别的包（素材包）不受影响。项流半截（BER 声明完整、值被截）→ 后半段可能藏着冲突 → 整个 Set 不采信（旧实现留前半段 ✗）。
test "MXF 白盒：同 Set 两个不同 3C.0A（AB/BA/ABA）两个都不可引用；无关包隔离；项流半截丢后半段冲突也整个不采信" {
  for k in [1, 2, 3] {
    let o = mxft_opts()
    o.sp_um_dup = k
    let l = mxf_layout_default()
    mxf_parse_meta(mxft_meta_of(o), l)
    assert_eq(
      l.packages.length(),
      1,
      msg="源包 Set 不采信，只剩素材包",
    )
    assert_true(mxf_is_ambiguous(l, mxft_um(4)))
    assert_true(mxf_is_ambiguous(l, mxft_um(44)))
    assert_true(l.bad_order > 0)
    let r = mxf_report(container=Container::Mxf, file_size=0L, layout=l)
    assert_eq(r.tracks.length(), 0)
    // 无关轨隔离：素材包的两条轨仍正常归属
    assert_eq(l.tracks[0].pkg, mxft_um(3))
    assert_eq(l.tracks[1].pkg, mxft_um(3))
  }
  // 半截：AB 的第二项（UM 44）被截掉 8 字节 → 旧实现只看到 UM 4、照出 2 轨 ✗ → 整个 Set 不采信
  let o2 = mxft_opts()
  o2.sp_um_dup = 1
  o2.sp_trunc_items = 8
  let l2 = mxf_layout_default()
  mxf_parse_meta(mxft_meta_of(o2), l2)
  assert_eq((l2.packages.length(), l2.bad_order.to_int()), (1, 1))
  assert_eq(
    mxf_report(container=Container::Mxf, file_size=0L, layout=l2).tracks.length(),
    0,
  )
}

///|
/// Instance UID 重复的两个对象（两个包同 UM / 两个 ECD 同 UM）不能先来先得：谁都不能被引用——
/// 旧实现 mxf_seen 只在轨 / 序列 / 片段 / 描述查找拦截，包 / ECD 直取仍信第一个 ✗。
test "MXF 白盒：同 UID 两个包对象 / 两个 ECD 对象都不可引用——包不出轨、ECD 身份不可证则空报告" {
  // 两个源包对象 Instance UID 都是 UM 4：第二个对象在解析期按重复丢掉（dup_um 1），但 UID 登记为歧义 → 第一个也不可引用
  //（旧实现留第一个、2 轨 ✗）
  let o1 = mxft_opts()
  o1.sp2_same_um = true
  let l1 = mxf_layout_default()
  mxf_parse_meta(mxft_meta_of(o1), l1)
  assert_eq((l1.packages.length(), l1.dup_um.to_int()), (2, 1)) // 素材包 + 源包 4（第二个同 UID 对象按重复丢）
  assert_true(mxf_is_ambiguous(l1, mxft_um(4)))
  assert_eq(
    mxf_report(container=Container::Mxf, file_size=0L, layout=l1).tracks.length(),
    0,
  )
  // 两个 ECD 对象 Instance UID 都是 UM 5（→ UMID 20 与 UMID 99）：第二个按重复丢，UID 登记歧义 → 19.02 所指的 ECD 不可引用 →
  // 非 OP1a / OP1a 都不能当「没有 ECD」也不能任取一个 → 空报告
  let o2 = mxft_opts()
  o2.ecd_dup_um = true
  o2.op_not_1a = true
  let l2 = mxf_layout_default()
  assert_true(mxft_parse_file(mxft_file(o2), l2))
  assert_eq((l2.ecds.length(), l2.dup_um.to_int()), (1, 1))
  assert_true(mxf_is_ambiguous(l2, mxft_um(5)))
  let r2 = mxf_report(container=Container::Mxf, file_size=0L, layout=l2)
  assert_eq(r2.tracks.length(), 0)
  assert_true(l2.cs_ecds_bad)
  // OP1a 也一样：19.02 指的 ECD 身份不可证 → 不放过筛选
  let o3 = mxft_opts()
  o3.ecd_dup_um = true
  let l3 = mxf_layout_default()
  assert_true(mxft_parse_file(mxft_file(o3), l3))
  let r3 = mxf_report(container=Container::Mxf, file_size=0L, layout=l3)
  assert_eq(r3.tracks.length(), 0)
  assert_true(l3.cs_ecds_bad)
}

///|
/// 一个 Package UMID 被两个不同 Instance UID 的包共用 → 这个 UMID 不可引用：Clip 的 Source Package ID / ECD 的 Linked Package UID
/// 按它找不到唯一包（旧实现 find 取第一个 ✗）；19.02 列的 ECD 指向它 → 关联不可证 → OP1a / 非 OP1a 都空报告（mxf5 更正：
/// mxf4 曾让 OP1a 照出 2 轨）。同包重复同一轨引用只是重复（去重出一次），与「两个对象同轨号」（歧义、都不出）是两回事。
test "MXF 白盒：一个 UMID 两个包 → UMID 不可引用（Clip / ECD）；同包重复同一轨引用去重 ≠ 两个对象同轨号" {
  let o1 = mxft_opts()
  o1.sp2_same_umid = true
  let l1 = mxf_layout_default()
  assert_true(mxft_parse_file(mxft_file(o1), l1)) // 走完整文件：OP1a 要从分区包读（非 1a 时 ECD 指认 UMID 20 不可引用 → 空报告）
  assert_eq(l1.op_is_1a, true)
  assert_eq(mxf_find_pkg_umid(l1, mxft_umid(20)), -1)
  let r1 = mxf_report(container=Container::Mxf, file_size=0L, layout=l1)
  // mxf5 更正：mxf4 原断言「源包 4 照出 2 轨、bad_order 1」—— 19.02 列的 ECD 指向 UMID 20，而 UMID 20 被两个包共用，
  // 这条关联不可证，不能因为关联失效就放宽筛选（否则 OP1a 放过全部包）→ 空报告、cs_ecds_bad
  assert_eq((r1.tracks.length(), r1.duration, r1.bitrate), (0, None, None))
  assert_true(l1.cs_ecds_bad)
  // 非 OP1a：同样不可证 → 0 轨
  let o2 = mxft_opts()
  o2.sp2_same_umid = true
  o2.op_not_1a = true
  let l2 = mxf_layout_default()
  assert_true(mxft_parse_file(mxft_file(o2), l2))
  assert_eq(
    mxf_report(container=Container::Mxf, file_size=0L, layout=l2).tracks.length(),
    0,
  )
  // 同包重复同一轨引用：UM 12 列两次 → 去重、记重复、照出 2 轨
  let o3 = mxft_opts()
  o3.sp_dup_track_ref = true
  mxft_check(
    o3,
    name="重复引用 o3 同包同一轨引用两次",
    bad_ber=0,
    bad_order=0,
    dup_um=1,
    tracks=2,
  )
  // 两个对象同轨号（mxf3 已立）：歧义、都不出
  let o4 = mxft_opts()
  o4.dup_track_id = true
  mxft_check(
    o4,
    name="重复引用 o4 两个对象同轨号",
    bad_ber=0,
    bad_order=2,
    dup_um=0,
    tracks=0,
  )
}

///|
/// 19.02 写了但批坏 / 列了不是 ECD 的引用 → 不能当「没有 ECD」放过筛选：OP1a 也空报告（旧实现 cs_ecds 为空 → 无筛选 ✗）。
test "MXF 白盒：19.02 批坏 / 引用缺失 → 不能变无筛选" {
  let o1 = mxft_opts()
  o1.cs_ecd_bad = 1
  let l1 = mxf_layout_default()
  assert_true(mxft_parse_file(mxft_file(o1), l1))
  assert_true(l1.cs_ecds_bad)
  let r1 = mxf_report(container=Container::Mxf, file_size=0L, layout=l1)
  assert_eq((r1.tracks.length(), r1.duration), (0, None))
  let o2 = mxft_opts()
  o2.cs_ecd_bad = 2
  let l2 = mxf_layout_default()
  assert_true(mxft_parse_file(mxft_file(o2), l2))
  // 引用缺失要到报告里核（19.02 列的 UM 63 没有对应 ECD 对象）→ 报告置 cs_ecds_bad 并空报告
  let r2 = mxf_report(container=Container::Mxf, file_size=0L, layout=l2)
  assert_true(l2.cs_ecds_bad)
  assert_eq((r2.tracks.length(), r2.duration, r2.bitrate), (0, None, None))
}

///|
/// Primer 标签歧义让 30.06 / 3D.06 失去映射 = 「写了但读不出」，不是缺失：30.06 不触发唯一轨兜底、3D.06 不取缺省 PCM
/// （旧实现失映射 → None → 当缺失 ✗）。
test "MXF 白盒：Primer 标签歧义 → 30.06 失映射不兜底、3D.06 失映射不取缺省 PCM" {
  // 30.06 失映射 + 直引单轨：旧实现 linked None → 兜底出 1 轨 ✗
  let o1 = mxft_opts()
  o1.direct_wave = true
  o1.primer_amb_3006 = true
  let l1 = mxf_layout_default()
  mxf_parse_meta(mxft_meta_of(o1), l1)
  assert_eq(
    (l1.descs[2].linked, l1.descs[2].linked_bad, l1.descs[2].unmap),
    (None, false, true),
  )
  assert_eq(
    mxf_report(container=Container::Mxf, file_size=0L, layout=l1).tracks.length(),
    0,
  )
  assert_true(l1.bad_order >= 2)
  // 3D.06 失映射：Wave 写了 3D.06（显式其它 UL）但 Primer 里 0x3D06 歧义 → 这一项读不出 → 不是缺失：
  // 不取缺省 PCM、也不报那个 UL（旧实现 sound_coding None → 缺省 PCM ✗）
  let o2 = mxft_opts()
  o2.sound_coding = 2
  o2.primer_amb_3d06 = true
  let l2 = mxf_layout_default()
  mxf_parse_meta(mxft_meta_of(o2), l2)
  assert_eq((l2.descs[2].sound_coding, l2.descs[2].unmap), (None, true))
  let r2 = mxf_report(container=Container::Mxf, file_size=0L, layout=l2)
  assert_eq(r2.tracks.length(), 2)
  match r2.tracks[1] {
    Audio(a) =>
      assert_eq((a.codec, a.codec_id, a.bit_depth), (None, None, Some(16)))
    _ => fail("expected audio")
  }
  // 真缺失：Primer 里 0x3D06 歧义但 Wave 根本没写 3D.06 这一项 → 没有项失映射 → 按规范缺省 PCM
  let o3 = mxft_opts()
  o3.primer_amb_3d06 = true
  let l3 = mxf_layout_default()
  mxf_parse_meta(mxft_meta_of(o3), l3)
  assert_eq((l3.descs[2].sound_coding, l3.descs[2].unmap), (None, false))
  match
    mxf_report(container=Container::Mxf, file_size=0L, layout=l3).tracks[1] {
    Audio(a) =>
      assert_eq(
        (a.codec, a.codec_id),
        (Some("pcm"), Some("06.0E.2B.34.04.01.01.0A.04.02.02.01.01.00.00.00")),
      )
    _ => fail("expected audio")
  }
}

///|
/// 引用总工作量（mxf4）：空桶查找、哈希集合 / 线性表的每次比较、素材轨重复扫都计步；耗尽立即停，返回无轨无时长无码率；
/// 被拒轨（证不出尺寸）的时长不污染已报轨。attach 能过、出轨时耗尽 → 空报告。
test "MXF 白盒：预算在出轨阶段也封顶——attach 过 / 出轨耗尽 → 无轨无时长无码率；空桶查找计步；被拒轨不污染总时长" {
  // —— attach 过、出轨耗尽 ——
  let f = mxft_file(mxft_opts())
  let l0 = mxf_layout_default()
  assert_true(mxft_parse_file(f, l0))
  mxf_attach(l0)
  let attach_cost = l0.steps
  assert_false(l0.capped)
  let l1 = mxf_layout_default()
  assert_true(mxft_parse_file(f, l1))
  l1.steps = mxf_max_steps - attach_cost - 6L // 留 6 步给出轨
  let r1 = mxf_report(container=Container::Mxf, file_size=0L, layout=l1)
  assert_true(l1.capped)
  assert_eq(r1.tracks.length(), 0)
  assert_eq(r1.duration, None)
  assert_eq(r1.bitrate, None)
  // —— 空桶查找计步：3000 个不存在的轨引用，每个至少 1 步 ——
  let o2 = mxft_opts()
  o2.sp_missing_refs = 3000
  let l2 = mxf_layout_default()
  mxf_parse_meta(mxft_meta_of(o2), l2)
  let r2 = mxf_report(container=Container::Mxf, file_size=0L, layout=l2)
  assert_eq(r2.tracks.length(), 2)
  assert_false(l2.capped)
  assert_true(l2.steps >= 3000L)
  // —— 大量同桶：300 个同哈希桶描述符 → 每次查找扫整桶，不触闸、照出；1000 个 → 触闸 → 空报告 ——
  let o3 = mxft_opts()
  o3.cdci_bucket_count = 300
  let l3 = mxf_layout_default()
  mxf_parse_meta(mxft_meta_of(o3), l3)
  assert_eq(l3.descs.length(), 303)
  let r3 = mxf_report(container=Container::Mxf, file_size=0L, layout=l3)
  assert_eq(r3.tracks.length(), 2)
  assert_false(l3.capped)
  assert_true(l3.steps > 90000L)
  let o4 = mxft_opts()
  o4.cdci_bucket_count = 1000
  let l4 = mxf_layout_default()
  mxf_parse_meta(mxft_meta_of(o4), l4)
  let r4 = mxf_report(container=Container::Mxf, file_size=0L, layout=l4)
  assert_true(l4.capped)
  assert_eq((r4.tracks.length(), r4.duration, r4.bitrate), (0, None, None))
  // —— 被拒轨不污染总时长：视频没尺寸不出，素材包视频轨 20 秒不能算进总时长；总时长 = 音频 10 秒 ——
  let o5 = mxft_opts()
  o5.no_dims = true
  o5.mp_v_long = true
  let l5 = mxf_layout_default()
  mxf_parse_meta(mxft_meta_of(o5), l5)
  let r5 = mxf_report(container=Container::Mxf, file_size=0L, layout=l5)
  assert_eq(r5.tracks.length(), 1)
  let d = r5.duration.unwrap()
  assert_eq((d.units, d.timescale), (480000L, 48000L))
}

///|
/// ECD 必需项（A.5 行 6857–6871）：27.01 Linked Package UID（32 字节）与 3F.07 BodySID（UInt32）都是 Req。
/// 19.02 列了的 ECD，必需项缺失 / 错长 / 截短 / 冲突（AB / ABA）/ 本 Set 有项失映射 → 关联不可证 → 空报告，
/// 不能因为关联失效就让 OP1a 放过全部包（旧实现 linked None → ecd_pkgs 空 → OP1a 照出 2 轨 ✗）。
/// BodySID 显式 0 = 本质容器在文件外（外部本质）→ 不出该包的轨、不计本文件媒体、不读文件；非零（含 0xFFFFFFFF）= 内嵌 → 照出。
test "MXF 白盒：ECD 必需项——27.01 缺失 / 错长 / 冲突、3F.07 缺失 / 截短 / 冲突、项失映射 → 关联不可证空报告；BodySID 0 = 外部不出轨" {
  let dflt = "06.0E.2B.34.04.01.01.0A.04.02.02.01.01.00.00.00"
  // 每个反例：OP1a 完整文件 → 19.02 列的 ECD 关联不可证 → 空报告 + cs_ecds_bad
  let bad_cases = [
    ("27.01 缺失", 1, 0),
    ("27.01 错长 16 字节", 2, 0),
    ("27.01 冲突 AB", 3, 0),
    ("27.01 冲突 ABA", 4, 0),
    ("3F.07 缺失", 0, 2),
    ("3F.07 截短 2 字节", 0, 3),
    ("3F.07 冲突", 0, 4),
  ]
  for c in bad_cases {
    let o = mxft_opts()
    o.ecd_linked = c.1
    o.ecd_body = c.2
    let l = mxf_layout_default()
    assert_true(mxft_parse_file(mxft_file(o), l))
    assert_eq(l.ecds.length(), 1)
    assert_true(l.ecds[0].bad)
    let r = mxf_report(container=Container::Mxf, file_size=0L, layout=l)
    assert_eq(
      (r.tracks.length(), r.duration, r.bitrate),
      (0, None, None),
      msg=c.0,
    )
    assert_true(l.cs_ecds_bad, msg=c.0)
  }
  // 有项失映射（ECD 里多一项 Primer 没有的标签）→ 必需项不可证 → 空报告
  let ou = mxft_opts()
  ou.ecd_unmapped_item = true
  let lu = mxf_layout_default()
  assert_true(mxft_parse_file(mxft_file(ou), lu))
  assert_true(lu.ecds[0].bad)
  assert_eq(
    mxf_report(container=Container::Mxf, file_size=0L, layout=lu).tracks.length(),
    0,
  )
  assert_true(lu.cs_ecds_bad)
  // BodySID 显式 0：外部本质 → 不出该包的轨（不计本文件媒体）、不是 cs_ecds_bad（文件本身没坏）
  let oe = mxft_opts()
  oe.ecd_body = 1
  let le = mxf_layout_default()
  assert_true(mxft_parse_file(mxft_file(oe), le))
  assert_eq((le.ecds[0].bad, le.ecds[0].body_sid), (false, Some(0L)))
  let re = mxf_report(container=Container::Mxf, file_size=0L, layout=le)
  assert_eq((re.tracks.length(), re.duration, re.bitrate), (0, None, None))
  assert_false(le.cs_ecds_bad)
  // 非 OP1a 的外部本质同样不出轨
  let oe2 = mxft_opts()
  oe2.ecd_body = 1
  oe2.op_not_1a = true
  let le2 = mxf_layout_default()
  assert_true(mxft_parse_file(mxft_file(oe2), le2))
  assert_eq(
    mxf_report(container=Container::Mxf, file_size=0L, layout=le2).tracks.length(),
    0,
  )
  // 非零 BodySID（含 UInt32 全范围 0xFFFFFFFF）= 内嵌 → 照出 2 轨
  let ov = mxft_opts()
  ov.ecd_body = 5
  let lv = mxf_layout_default()
  assert_true(mxft_parse_file(mxft_file(ov), lv))
  assert_eq((lv.ecds[0].bad, lv.ecds[0].body_sid), (false, Some(0xFFFFFFFFL)))
  let rv = mxf_report(container=Container::Mxf, file_size=0L, layout=lv)
  assert_eq(rv.tracks.length(), 2)
  match rv.tracks[1] {
    Audio(a) => assert_eq(a.codec_id, Some(dflt))
    _ => fail("expected audio")
  }
  ignore(dflt)
}

///|
/// 未引用 ECD 与独立有效关联共存：19.02 列的那条有效（27.01 + 3F.07 齐全、UMID 唯一）→ 照用；别的孤立 ECD（19.02 没列）
/// 不参与；19.02 重复列同一条 N 次 + 大量无关孤立 ECD → 走索引、步数有界、照出。
test "MXF 白盒：未引用 ECD 与独立有效关联共存——用 19.02 列的那条；重复 19.02 引用 + 大量无关 ECD 走索引不超预算" {
  // 三条孤立 ECD（UM 3000..3002）与一条有效 ECD（UM 5）共存 → 2 轨
  let o1 = mxft_opts()
  o1.ecd_orphans = 3
  let l1 = mxf_layout_default()
  assert_true(mxft_parse_file(mxft_file(o1), l1))
  assert_eq(l1.ecds.length(), 4)
  let r1 = mxf_report(container=Container::Mxf, file_size=0L, layout=l1)
  assert_eq(r1.tracks.length(), 2)
  assert_false(l1.cs_ecds_bad)
  // 19.02 重复列 UM 5 共 3001 次 + 2000 个无关孤立 ECD：旧实现对每个引用扫全部 ECD（3001 × 2001 次比较、不计步），
  // 索引后每个引用查一次桶 → 步数有界（< 50000）、不触闸、照出 2 轨
  let o2 = mxft_opts()
  o2.cs_ecd_dup_refs = 3000
  o2.ecd_orphans = 2000
  let l2 = mxf_layout_default()
  assert_true(mxft_parse_file(mxft_file(o2), l2))
  assert_eq(l2.ecds.length(), 2001)
  assert_eq(l2.cs_ecds.length(), 3001)
  let r2 = mxf_report(container=Container::Mxf, file_size=0L, layout=l2)
  assert_eq(r2.tracks.length(), 2)
  assert_false(l2.capped)
  assert_true(l2.steps < 50000L)
}

///|
/// Primer 映射：Set 里实际有 3D.06 / 30.06 这一项、Primer 却没有这个标签（完全无映射）→ 不得误认真缺省
/// （旧实现 `None => false` 当没丢 → 3D.06 当缺失取缺省 PCM、30.06 当缺失触发唯一轨兜底 ✗）；
/// 真缺失（Set 里没写这项）→ 照旧缺省；合法未知扩展（Primer 有映射、UL 不认识）→ 不误杀（缺省仍成立）。
test "MXF 白盒：Primer 完全无映射 ≠ 真缺省——3D.06 有项无映射不取缺省 PCM、30.06 有项无映射不兜底；真缺失照旧；合法扩展不误杀" {
  // 3D.06 有项（Wave 显式写 3D.06）、Primer 无 0x3D06 → 读不出 → 不取缺省、不报那个 UL
  let o1 = mxft_opts()
  o1.sound_coding = 2
  o1.primer_drop_3d06 = true
  let l1 = mxf_layout_default()
  mxf_parse_meta(mxft_meta_of(o1), l1)
  assert_eq((l1.descs[2].sound_coding, l1.descs[2].unmap), (None, true))
  match
    mxf_report(container=Container::Mxf, file_size=0L, layout=l1).tracks[1] {
    Audio(a) =>
      assert_eq((a.codec, a.codec_id, a.bit_depth), (None, None, Some(16)))
    _ => fail("expected audio")
  }
  // 真缺失：Primer 无 0x3D06 但 Wave 根本没写 3D.06 → 缺省 PCM 照旧
  let o2 = mxft_opts()
  o2.primer_drop_3d06 = true
  let l2 = mxf_layout_default()
  mxf_parse_meta(mxft_meta_of(o2), l2)
  assert_eq((l2.descs[2].sound_coding, l2.descs[2].unmap), (None, false))
  match
    mxf_report(container=Container::Mxf, file_size=0L, layout=l2).tracks[1] {
    Audio(a) => assert_eq(a.codec, Some("pcm"))
    _ => fail("expected audio")
  }
  // 30.06 有项（Wave 写 30.06）、Primer 无 0x3006、直引单轨 → 读不出 → 不兜底（旧实现当缺失 → 兜底出 1 轨 ✗）
  let o3 = mxft_opts()
  o3.direct_wave = true
  o3.primer_drop_3006 = true
  let l3 = mxf_layout_default()
  mxf_parse_meta(mxft_meta_of(o3), l3)
  assert_eq((l3.descs[2].linked, l3.descs[2].unmap), (None, true))
  assert_eq(
    mxf_report(container=Container::Mxf, file_size=0L, layout=l3).tracks.length(),
    0,
  )
  // 合法未知扩展：Wave 多一项 0x7778，Primer 里有映射、UL 不认识 → 不算失映射 → 缺省 PCM 照旧、2 轨
  let o4 = mxft_opts()
  o4.wave_vendor_item = 2
  let l4 = mxf_layout_default()
  mxf_parse_meta(mxft_meta_of(o4), l4)
  assert_eq(l4.descs[2].unmap, false)
  let r4 = mxf_report(container=Container::Mxf, file_size=0L, layout=l4)
  assert_eq(r4.tracks.length(), 2)
  match r4.tracks[1] {
    Audio(a) => assert_eq(a.codec, Some("pcm"))
    _ => fail("expected audio")
  }
  // 对照：Wave 多一项 0x7777，Primer 没有这个标签 → 失映射 → 不取缺省
  let o5 = mxft_opts()
  o5.wave_vendor_item = 1
  let l5 = mxf_layout_default()
  mxf_parse_meta(mxft_meta_of(o5), l5)
  assert_eq(l5.descs[2].unmap, true)
  match
    mxf_report(container=Container::Mxf, file_size=0L, layout=l5).tracks[1] {
    Audio(a) => assert_eq((a.codec, a.codec_id), (None, None))
    _ => fail("expected audio")
  }
}

///|
/// 计步覆盖三条漏网路径，各用「同桶 / 同前 16 字节」与「不同桶」对照，证明是对应路径触发：
/// ① 解析期 `mxf_seen` 的桶内比较（不同 UID 同桶的 Timeline Track 对象）→ 临界预算下触闸 → 空报告；不同桶同数量不触闸、照出；
/// ② 引用补全期包 UMID 建索引的同桶循环（UMID 前 16 字节全同的源包对象）→ 触闸 → 空；不同桶不触闸、照出；
/// 耗尽即停，不继续构建 / 出轨。
test "MXF 白盒：计步覆盖 seen 桶与包 UMID 索引桶——同桶 / 同前 16 字节在临界预算下触闸空报告，不同桶对照照出" {
  // ① seen 桶：200 条同桶 UID 的轨对象，预算只留 2000 步 → 200²/2 = 2 万次比较 → 解析期触闸 → 空报告
  let oa = mxft_opts()
  oa.many_tracks_bucket = 200
  let la = mxf_layout_default()
  la.steps = mxf_max_steps - 2000L
  assert_true(mxft_parse_file(mxft_file(oa), la))
  assert_true(la.capped)
  let ra = mxf_report(container=Container::Mxf, file_size=0L, layout=la)
  assert_eq((ra.tracks.length(), ra.duration, ra.bitrate), (0, None, None))
  // 对照：200 条不同桶 UID 的轨对象，同样预算 → 不触闸 → 照出 2 轨
  let ob = mxft_opts()
  ob.many_tracks_plain = 200
  let lb = mxf_layout_default()
  lb.steps = mxf_max_steps - 2000L
  assert_true(mxft_parse_file(mxft_file(ob), lb))
  assert_false(lb.capped)
  assert_eq(
    mxf_report(container=Container::Mxf, file_size=0L, layout=lb).tracks.length(),
    2,
  )
  // ② 包 UMID 索引桶：200 个 UMID 前 16 字节全同的源包对象，解析正常，报告前预算只留 2000 步 → 建索引 2 万次比较 → 触闸 → 空
  let oc = mxft_opts()
  oc.many_pkgs_umid16 = 200
  let lc0 = mxf_layout_default()
  assert_true(mxft_parse_file(mxft_file(oc), lc0))
  // 夹具自检（复核核出：mxft_umid_tail 原为 11+18+2 = 31 字节 → mxf_opt_umid 要 32 → 包的 UMID 读成 None，
  // 根本没进同桶比较，首败就在这）：两组 UMID 各恰 32 字节、同组前 16 字节与基础 UMID 相同但尾部互不相同、对照组不同桶、
  // 实际解析出的包 UMID 非空
  assert_eq(mxft_umid_tail(0).length(), 32)
  assert_eq(mxft_umid_tail(0)[0:16].to_owned(), mxft_umid(20)[0:16].to_owned())
  assert_eq(
    mxft_umid_tail(0)[0:16].to_owned(),
    mxft_umid_tail(1)[0:16].to_owned(),
  )
  assert_false(mxft_umid_tail(0) == mxft_umid_tail(1))
  assert_false(
    mxf_um_hash(mxft_umid_distinct(0)) == mxf_um_hash(mxft_umid_distinct(1)),
  )
  // 反例（首败原件）：31 字节的 UMID 产品必须拒，不能当 UMID 用
  assert_eq(mxft_umid_tail31(0).length(), 31)
  assert_eq(mxf_opt_umid(Some(mxft_umid_tail31(0))), None)
  let lc = mxf_layout_default()
  assert_true(mxft_parse_file(mxft_file(oc), lc))
  assert_eq(lc.packages.length(), 202)
  assert_true(lc.packages[2].umid is Some(_))
  assert_eq(lc.indexed, false)
  lc.steps = mxf_max_steps - 2000L
  let rc = mxf_report(container=Container::Mxf, file_size=0L, layout=lc)
  assert_true(lc.indexed == false)
  assert_true(lc.capped)
  assert_eq((rc.tracks.length(), rc.duration, rc.bitrate), (0, None, None))
  // 对照：200 个不同桶 UMID 的源包对象 → 不触闸 → 照出
  let od = mxft_opts()
  od.many_pkgs_plain = 200
  let ld = mxf_layout_default()
  assert_true(mxft_parse_file(mxft_file(od), ld))
  ld.steps = mxf_max_steps - 2000L
  let rd = mxf_report(container=Container::Mxf, file_size=0L, layout=ld)
  assert_false(ld.capped)
  assert_eq(rd.tracks.length(), 2)
  ignore(lc0)
}

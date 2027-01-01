// ac3.mbt — AC-3 / E-AC-3 裸流：嗅探、同步帧头与子流头解析、帧链步进（都是同步纯函数）与有界遍历壳（异步，I/O 只在壳里）。
//
// 规范依据（ac3_3 核过原文）：ETSI TS 102 366 V1.4.1 (2017-09)，PDF 取自 www.etsi.org/deliver/etsi_ts/102300_102399/102366/01.04.01_60/
// ts_102366v010401p.pdf，SHA-256 0229e151dfd9f8cec427f234798cac679a66fdec096feecc4d5ce455bbe3cadf（本地 验证记录/spec/ 只查证、不交付）。
//  · AC-3 同步帧头 4.4.1（p28 布局表）：syncword 16 = 0x0B77 / crc1 16 / fscod 2 / frmsizecod 6 / bsid 5 / bsmod 3 / acmod 3 /
//    cmixlev 2（acmod 为奇且 ≠ 1）/ surmixlev 2（acmod & 4）/ dsurmod 2（acmod = 2）/ lfeon 1 / dialnorm 5。表 4.1 fscod：0 = 48k、1 = 44.1k、2 = 32k、
//    3 保留。表 4.13 帧长表（行 2818–2880，38 × 3，列 32k / 44.1k / 48k）。bsid 4.4.2.1：本版 8，解码器须解码 ≤ 8、> 8 静音 → 本文件认 0..8。
//  · E-AC-3 bsi E.1.2.2（行 7276 起）：strmtyp 2 / substreamid 3 / frmsiz 11 / fscod 2 / numblkscod 2（无「仅独立子流」条件）/ acmod 3 / lfeon 1 /
//    bsid 5 / dialnorm 5 / compre 1〔compr 8〕/（acmod = 0）dialnorm2 5·compr2e 1〔compr2 8〕/（依赖子流）chanmape 1〔chanmap 16〕/ mixmdate…
//    表 E.1.1 strmtyp：0 独立、1 依赖、2 AC-3 转来的独立流（另有 blkid / frmsizecod 字段）、3 保留。表 E.1.2 fscod：11 保留——**本版没有半采样率**
//    （ac3_2 的 fscod2 / 24k·22.05k·16k 是猜的，删）。表 E.1.3 numblkscod：0/1/2/3 → 1/2/3/6 块。E.1.3.1.2 substreamid：独立流 0..7 顺序、
//    0 号第一个；每个独立流最多 8 个依赖子流、紧跟其后、编号 0..7 顺序、同块数同采样率。E.1.3.1.6 bsid：本版 16；解码 0–8 与 11–16，
//    9 / 10 / > 16 静音 → E-AC-3 布局认 11..16，9 / 10 不认。E.2.8：依赖子流声道会**替换或补充**独立子流 → 合计声道数不能由相加得出 → 留空。
//  · 本单只取头里的采样率 / 块数 / 声道模式 / 子流关系，dialnorm / compre / chanmape 等不读不报（ac3_2 混进来的 langcodee / audprodie 是 AC-3 bsi
//    的字段，E-AC-3 没有，删）。strmtyp 2（AC-3 转来的独立流）另有字段、本单不支持 → 不认、列 unsupported。
//
// 只读元数据不解码：嗅探只看文件开头有界的一段（头 16 字节 + 第二帧头 16 字节，不复制整个输入）；遍历只按帧长跳到下一帧读 16 字节头
// （E-AC-3 帧内每个子流头各读一次），载荷不读。时长 / 码率只在每一帧都走到、都有效、都一致、最后一帧正好结束在有效区间末尾时给；
// 没有外推；走到帧数上限还没到末尾 → 未知，轨保留。有效区间：先按文件全长走一遍；没走完整且末尾 128 字节像 ID3v1 尾标时再按去掉尾标的
// 区间走一遍，第二遍走完整才采用尾标与第二遍的链。链上任何一帧带依赖子流 → 整条轨合计声道数留空（首帧只含独立、后续出现依赖也不冒充）。
// 读回不足一个头（帧头 < 8 字节 / 子流头 < 6 字节）：预算已尽 → 停 6；预算未尽 → 文件尾短读，停 4；不与坏头混。CRC 不校验。
// ID3v2 前缀后的 AC-3 嗅探只见 ID3，本单不改 probe。codec 与 mkv.mbt 对齐：AC-3 → ac3、E-AC-3 → eac3；容器 kind 仍是 ac3 / e_ac3。

///|
/// AC-3 / E-AC-3 共用的 16 位同步字（4.4.1.1：0x0B77）。
let ac3_sync : Int32 = 0x0B77

///|
/// 帧头读量：AC-3 头 8 字节够；E-AC-3 子流头到 bsid 止 45 位（6 字节）。统一读 16，嗅探也只拷这么多。
let ac3_head_read : Int32 = 16

///|
/// 帧链最多走的帧数：走满还没到区间末尾就不给时长（未知），轨保留。
let ac3_chain_max_frames : Int64 = 65536L

///|
/// E-AC-3 一帧里最多认几个子流：1 个独立 + 最多 8 个依赖（E.1.3.1.2），超过当组合关系证不出。
let ac3_max_substreams : Int32 = 9

///|
/// 每块采样数；AC-3 每帧固定 6 块，E-AC-3 按 numblkscod 取 1 / 2 / 3 / 6。
let ac3_samples_per_block : Int64 = 256L

///|
let ac3_ac3_blocks : Int32 = 6

///|
/// 链的停止原因（私有）：0 还在走；1 走完整（末帧正好结束在区间末尾）；2 与首帧不一致；3 帧头坏 / 组合证不出；
/// 4 截断（帧越过区间末尾、或文件尾短读）；5 走到帧数上限；6 读量预算耗尽；7 子流数超上限。
let ac3_stop_running : Int32 = 0

///|
let ac3_stop_complete : Int32 = 1

///|
let ac3_stop_inconsistent : Int32 = 2

///|
let ac3_stop_bad_header : Int32 = 3

///|
let ac3_stop_truncated : Int32 = 4

///|
let ac3_stop_frame_cap : Int32 = 5

///|
let ac3_stop_budget : Int32 = 6

///|
let ac3_stop_substream_overflow : Int32 = 7

///|
/// 帧长表 [frmsizecod 0..37][fscod 0 = 48 kHz, 1 = 44.1 kHz, 2 = 32 kHz]：每帧 16 位字数，逐格抄表 4.13（行 2818–2880）。
/// 48 kHz 每行 = 2 × 码率；32 kHz = 3 ×；44.1 kHz 相邻两码是精确字数的 floor / ceil（448 kbps：975.24 → 975 / 976）。
let ac3_frame_words : Array[Array[Int32]] = [
  [64, 69, 96],
  [64, 70, 96],
  [80, 87, 120],
  [80, 88, 120],
  [96, 104, 144],
  [96, 105, 144],
  [112, 121, 168],
  [112, 122, 168],
  [128, 139, 192],
  [128, 140, 192],
  [160, 174, 240],
  [160, 175, 240],
  [192, 208, 288],
  [192, 209, 288],
  [224, 243, 336],
  [224, 244, 336],
  [256, 278, 384],
  [256, 279, 384],
  [320, 348, 480],
  [320, 349, 480],
  [384, 417, 576],
  [384, 418, 576],
  [448, 487, 672],
  [448, 488, 672],
  [512, 557, 768],
  [512, 558, 768],
  [640, 696, 960],
  [640, 697, 960],
  [768, 835, 1152],
  [768, 836, 1152],
  [896, 975, 1344],
  [896, 976, 1344],
  [1024, 1114, 1536],
  [1024, 1115, 1536],
  [1152, 1253, 1728],
  [1152, 1254, 1728],
  [1280, 1393, 1920],
  [1280, 1394, 1920],
]

///|
/// fscod → 采样率（AC-3 表 4.1 与 E-AC-3 表 E.1.2 同）：0 = 48 kHz、1 = 44.1 kHz、2 = 32 kHz、3 = 保留（本版没有半采样率）。
fn ac3_fscod_rate(fscod : Int32) -> Int64 {
  match fscod {
    0 => 48000L
    1 => 44100L
    2 => 32000L
    _ => -1L
  }
}

///|
/// acmod → 主声道数（不含 LFE）：0 = 1+1（2）、1 = 1/0（1）、2 = 2/0（2）、3 = 3/0（3）、4 = 2/1（3）、
/// 5 = 3/1（4）、6 = 2/2（4）、7 = 3/2（5）。
fn ac3_acmod_channels(acmod : Int32) -> Int32 {
  match acmod {
    0 => 2
    1 => 1
    2 => 2
    3 => 3
    4 => 3
    5 => 4
    6 => 4
    _ => 5
  }
}

///|
/// 读第 at 位（从 0 起、字节内高位在前）。越界返回 -1。
fn ac3_bit(b : Bytes, at~ : Int32) -> Int32 {
  let byte = at / 8
  if byte < 0 || byte >= b.length() {
    return -1
  }
  (b[byte].to_int() >> (7 - at % 8)) & 1
}

///|
/// 从第 at 位起读 n 位（n ≤ 16）。任何一位越界都返回 -1。
fn ac3_bits(b : Bytes, at~ : Int32, n~ : Int32) -> Int32 {
  let mut v = 0
  for i = 0; i < n; i = i + 1 {
    let bit = ac3_bit(b, at=at + i)
    if bit < 0 {
      return -1
    }
    v = (v << 1) | bit
  }
  v
}

///|
/// 一个通过结构校验的同步帧（私有结构，不进报告接口）。
priv struct Ac3Info {
  /// true = E-AC-3，false = AC-3。
  e_ac3 : Bool
  /// 采样率，Hz。
  sample_rate : Int64
  /// 声道模式 acmod，原值（独立子流）。
  acmod : Int32
  /// 有无 LFE 声道（独立子流）。
  lfe : Bool
  /// bsid 原值（帧头已读并校验；AC-3 本版 8、E-AC-3 本版 16）
  bsid : Int32
  /// AC-3 同步帧头的 bsmod（3 位，0..7；A/52 表 5.7 的服务类型）；E-AC-3 标准帧头没有这个字段，为 -1
  bsmod : Int32
  /// 声道数 = acmod 主声道数 + LFE；有依赖子流时合计不明 → None。
  channels : Int32?
  /// 整个同步帧的字节数（E-AC-3 = 帧内各子流之和）。
  frame_len : Int64
  /// 每帧的块数（AC-3 固定 6；E-AC-3 各子流同块数）；每块 256 采样。
  blocks : Int32
  /// 帧内子流数（AC-3 恒 1）。
  substreams : Int32
  /// AC-3 的 frmsizecod（同一码率档的两个码交替出现是合法的）；E-AC-3 为 -1。
  code : Int32
}

///|
/// 解析 AC-3 同步帧头（前 8 字节，4.4.1）：同步字、fscod ≠ 3、frmsizecod ≤ 37、bsid ≤ 8（4.4.2.1：本版 8、≤ 8 都解码；
/// 9 / 10 / > 8 两边都静音 → 不认）、按 acmod 跳过 cmixlev / surmixlev / dsurmod 后读 lfeon。帧长 = 表 4.13 字数 × 2。
fn ac3_parse_ac3_head(b : Bytes) -> Ac3Info? {
  if b.length() < 8 || ac3_bits(b, at=0, n=16) != ac3_sync {
    return None
  }
  let fscod = ac3_bits(b, at=32, n=2)
  let code = ac3_bits(b, at=34, n=6)
  let bsid = ac3_bits(b, at=40, n=5)
  if fscod == 3 || fscod < 0 || code < 0 || code >= ac3_frame_words.length() {
    return None
  }
  if bsid < 0 || bsid > 8 {
    return None
  }
  let bsmod = ac3_bits(b, at=45, n=3)
  let acmod = ac3_bits(b, at=48, n=3)
  let mut pos = 51
  if (acmod & 1) == 1 && acmod != 1 {
    pos = pos + 2
  }
  if (acmod & 4) != 0 {
    pos = pos + 2
  }
  if acmod == 2 {
    pos = pos + 2
  }
  let lfeon = ac3_bit(b, at=pos)
  if acmod < 0 || bsmod < 0 || lfeon < 0 {
    return None
  }
  let words = ac3_frame_words[code][fscod]
  let lfe = lfeon == 1
  Some({
    e_ac3: false,
    sample_rate: ac3_fscod_rate(fscod),
    acmod,
    lfe,
    bsid,
    bsmod,
    channels: Some(ac3_acmod_channels(acmod) + (if lfe { 1 } else { 0 })),
    frame_len: (words * 2).to_int64(),
    blocks: ac3_ac3_blocks,
    substreams: 1,
    code,
  })
}

///|
/// AC-3 的服务类型（A/52 表 5.7，bsmod 3 位）：0 CM（Complete Main）、1 ME（Music and Effects）、2 VI（Visually Impaired）、
/// 3 HI（Hearing Impaired）、4 D（Dialogue）、5 C（Commentary）、6 E（Emergency）；7 在 acmod = 1（1/0）为 VO（Voice Over）、
/// acmod ≥ 2 为 K（Karaoke）；acmod = 0（1+1）配 bsmod = 7 的口径本地无原文可核 → 不给。E-AC-3（bsmod = -1）不给。
fn ac3_service_kind(bsmod : Int32, acmod : Int32) -> String? {
  match bsmod {
    0 => Some("CM")
    1 => Some("ME")
    2 => Some("VI")
    3 => Some("HI")
    4 => Some("D")
    5 => Some("C")
    6 => Some("E")
    7 =>
      if acmod == 1 {
        Some("VO")
      } else if acmod >= 2 {
        Some("K")
      } else {
        None
      }
    _ => None
  }
}

///|
/// E-AC-3 的一个子流头（私有结构）。
priv struct Ac3Sub {
  /// 0 = 独立子流，1 = 依赖子流。
  strmtyp : Int32
  substreamid : Int32
  /// 这个子流的字节数 = (frmsiz + 1) × 2。
  size : Int64
  sample_rate : Int64
  acmod : Int32
  lfe : Bool
  /// 每帧块数（numblkscod → 1 / 2 / 3 / 6；独立与依赖子流都有、须一致）。
  blocks : Int32
  /// bsid 原值（子流头已读并校验）
  bsid : Int32
}

///|
/// 解析 E-AC-3 子流头（E.1.2.2）：同步字、strmtyp（0 独立 / 1 依赖；2 = AC-3 转来的独立流另有字段、本单不支持；3 保留）、substreamid、
/// frmsiz（11 位）、fscod（11 保留，本版无半采样率）、numblkscod（无条件，→ 1 / 2 / 3 / 6 块）、acmod、lfeon、bsid（本版 16；11–15 向后兼容；
/// 9 / 10 / > 16 静音 → 不认）。只读到 bsid（第 45 位）止，dialnorm / compre / chanmape 等不取值不读；声明的子流长度装不下这 45 位 → 不认。
fn ac3_parse_eac3_sub(b : Bytes) -> Ac3Sub? {
  if b.length() < 6 || ac3_bits(b, at=0, n=16) != ac3_sync {
    return None
  }
  let strmtyp = ac3_bits(b, at=16, n=2)
  if strmtyp < 0 || strmtyp > 1 {
    return None
  }
  let substreamid = ac3_bits(b, at=18, n=3)
  let frmsiz = ac3_bits(b, at=21, n=11)
  let fscod = ac3_bits(b, at=32, n=2)
  let nb = ac3_bits(b, at=34, n=2)
  let acmod = ac3_bits(b, at=36, n=3)
  let lfeon = ac3_bit(b, at=39)
  let bsid = ac3_bits(b, at=40, n=5)
  if substreamid < 0 ||
    frmsiz < 0 ||
    fscod < 0 ||
    nb < 0 ||
    acmod < 0 ||
    lfeon < 0 ||
    bsid < 0 {
    return None
  }
  if fscod == 3 {
    return None
  }
  if bsid < 11 || bsid > 16 {
    return None
  }
  let size = (frmsiz + 1).to_int64() * 2L
  // 头到 bsid 止是 45 位：声明的子流长度装不下 → 不认（frmsiz 0 / 1 → 2 / 4 字节）
  if size * 8L < 45L {
    return None
  }
  Some({
    strmtyp,
    substreamid,
    size,
    sample_rate: ac3_fscod_rate(fscod),
    acmod,
    lfe: lfeon == 1,
    bsid,
    blocks: [1, 2, 3, 6][nb],
  })
}

///|
/// 把一帧的子流头列表合成帧信息（E.1.3.1.2）：第一个必须是独立子流且编号 0；依赖子流须与所属独立子流同块数、同采样率，编号按出现顺序
/// 0..7 顺序编（第 i 个依赖 = i − 1 号）；任一不满足 → 组合关系证不出 → None。有依赖子流时合计声道数不明（E.2.8：依赖声道替换或补充独立
/// 子流的声道，不能相加）→ None。
fn ac3_frame_info(subs : Array[Ac3Sub]) -> Ac3Info? {
  if subs.is_empty() {
    return None
  }
  let ind = subs[0]
  if ind.strmtyp != 0 || ind.substreamid != 0 {
    return None
  }
  let mut size = 0L
  for i = 1; i < subs.length(); i = i + 1 {
    let s = subs[i]
    if s.strmtyp != 1 ||
      s.substreamid != i - 1 ||
      s.sample_rate != ind.sample_rate ||
      s.blocks != ind.blocks {
      return None
    }
  }
  for s in subs {
    size = size + s.size
  }
  Some({
    e_ac3: true,
    bsmod: -1,
    sample_rate: ind.sample_rate,
    acmod: ind.acmod,
    lfe: ind.lfe,
    bsid: ind.bsid,
    channels: if subs.length() > 1 {
      None
    } else {
      Some(ac3_acmod_channels(ind.acmod) + (if ind.lfe { 1 } else { 0 }))
    },
    frame_len: size,
    blocks: ind.blocks,
    substreams: subs.length(),
    code: -1,
  })
}

///|
/// 一帧的解析步进状态（私有结构）：AC-3 一头即成；E-AC-3 独立子流头之后还要逐个读后续子流头，直到不再是依赖子流。
priv struct Ac3FrameStep {
  /// 完成后的帧信息；没完成为 None。
  info : Ac3Info?
  /// 下一个子流头相对帧起点的偏移；-1 = 不需要再读。
  need_at : Int64
  /// 已累计的字节数。
  size : Int64
  /// 已收的子流头（E-AC-3）。
  subs : Array[Ac3Sub]
}

///|
/// 帧起点的前 16 字节 + 有效剩余：先按 E-AC-3 独立子流试（strmtyp 0、substreamid 0），再按 AC-3 头。
/// 声明长度超出剩余的不认（截断的末帧）。E-AC-3 后面还有字节就向遍历壳要下一个子流头。
fn ac3_frame_begin(b : Bytes, avail~ : Int64) -> Ac3FrameStep? {
  match ac3_parse_eac3_sub(b) {
    Some(sub) => {
      if sub.strmtyp != 0 || sub.substreamid != 0 || sub.size > avail {
        return None
      }
      let subs = [sub]
      if sub.size == avail {
        return Some({
          info: ac3_frame_info(subs),
          need_at: -1L,
          size: sub.size,
          subs,
        })
      }
      Some({ info: None, need_at: sub.size, size: sub.size, subs, })
    }
    None =>
      match ac3_parse_ac3_head(b) {
        Some(info) => {
          if info.frame_len > avail {
            return None
          }
          Some({
            info: Some(info),
            need_at: -1L,
            size: info.frame_len,
            subs: [],
          })
        }
        None => None
      }
  }
}

///|
/// 把 need_at 处的 16 字节喂进来：是依赖子流且没超上限 → 累计后继续要下一个；是依赖子流但已到上限 → 组合证不出
/// （info None、不再要）；否则帧到此结束（下一帧的独立子流或垃圾都算结束），按已收子流合成帧信息（规则在 ac3_frame_info）。
fn ac3_frame_next(step : Ac3FrameStep, b : Bytes) -> Ac3FrameStep {
  match ac3_parse_eac3_sub(b) {
    Some(sub) if sub.strmtyp == 1 && step.subs.length() < ac3_max_substreams =>
      {
        info: None,
        need_at: step.size + sub.size,
        size: step.size + sub.size,
        subs: step.subs + [sub],
      }
    Some(sub) if sub.strmtyp == 1 =>
      { info: None, need_at: -1L, size: step.size, subs: step.subs, }
    _ =>
      {
        info: ac3_frame_info(step.subs),
        need_at: -1L,
        size: step.size,
        subs: step.subs,
      }
  }
}

///|
/// 帧链累计（私有结构）：走过且一致的帧数、Σ 采样、Σ 字节、停止原因、帧头读次数、子流头读次数、链上是否出现过依赖子流。
priv struct Ac3Chain {
  mut frames : Int64
  mut samples : Int64
  mut bytes : Int64
  /// 停止原因（ac3_stop_*）：1 = 完整。
  mut stop : Int32
  /// 读过多少次帧头（每帧一次）。
  mut head_reads : Int64
  /// 读过多少次后续子流头。
  mut sub_reads : Int64
  /// 链上任何一帧带依赖子流（合计声道数不明）。
  mut saw_dependent : Bool
}

///|
fn ac3_chain_new() -> Ac3Chain {
  {
    frames: 0L,
    samples: 0L,
    bytes: 0L,
    stop: ac3_stop_running,
    head_reads: 0L,
    sub_reads: 0L,
    saw_dependent: false,
  }
}

///|
/// 链是否走完整（每一帧都走到、都一致、末帧正好结束在区间末尾）。
fn ac3_chain_complete(chain : Ac3Chain) -> Bool {
  chain.stop == ac3_stop_complete
}

///|
/// 两帧是否一致：编码种类、采样率、acmod、LFE、块数相同；AC-3 还要同一码率档（code ÷ 2）——同一档的两个码
///（44.1 kHz 一大一小）交替是合法的，帧长可以不同。E-AC-3 有没有依赖子流不算不一致（依赖逐帧出现与否由 ac3_frame_info 的规则各自核）。
fn ac3_same(a : Ac3Info, b : Ac3Info) -> Bool {
  a.e_ac3 == b.e_ac3 &&
  a.sample_rate == b.sample_rate &&
  a.acmod == b.acmod &&
  a.lfe == b.lfe &&
  a.blocks == b.blocks &&
  (a.e_ac3 || a.code / 2 == b.code / 2)
}

///|
/// 喂一帧：`at` 是帧起点、`span` 是有效区间长。与首帧不一致 → 停（2）；帧越过区间末尾 → 截断停（4）；
/// 帧正好结束在区间末尾 → 完整停（1）；否则继续。返回 false 表示停。加法先比后算，不在 Int64 上回绕。
fn ac3_chain_feed(
  chain : Ac3Chain,
  first : Ac3Info,
  info : Ac3Info,
  at~ : Int64,
  span~ : Int64,
) -> Bool {
  if !ac3_same(first, info) ||
    info.frame_len <= 0L ||
    info.blocks <= 0 ||
    info.substreams <= 0 ||
    info.substreams > ac3_max_substreams {
    chain.stop = ac3_stop_inconsistent
    return false
  }
  if at < 0L || at > span || info.frame_len > span - at {
    chain.stop = ac3_stop_truncated
    return false
  }
  chain.frames = chain.frames + 1L
  chain.samples = chain.samples + info.blocks.to_int64() * ac3_samples_per_block
  chain.bytes = chain.bytes + info.frame_len
  if info.substreams > 1 {
    chain.saw_dependent = true
  }
  if at + info.frame_len == span {
    chain.stop = ac3_stop_complete
    return false
  }
  true
}

///|
/// 读回不足一个头时的归类：预算已尽 → 6（预算耗尽）；预算未尽 → 4（文件尾短读）。不与坏头（3）混。
fn ac3_classify_short(budget_left : Int64) -> Int32 {
  if budget_left <= 0 {
    ac3_stop_budget
  } else {
    ac3_stop_truncated
  }
}

///|
/// 遍历收集的事实（私有结构）。
priv struct Ac3Layout {
  mut first : Ac3Info?
  mut chain : Ac3Chain?
  tags : Array[Tag]
}

///|
/// 嗅探（纯函数，有界读）：至少 8 字节；只拷头 16 字节，不复制整个输入。
/// AC-3：帧头结构合法；视野里看得到第二帧位置时——只露同步字或不足 8 字节的部分头（没露出坏处）→ 接受；
/// 露出 ≥ 8 字节 → 必须解析得出且采样率一致，否则不认。E-AC-3：独立子流打头；子流末同理（下一子流或下一帧的同步字）。
/// 帧边界是 ID3v1 尾标（`TAG` 打头）：128 字节齐、且尾标正好到所见数据末尾（文件末尾）→ 认容器——sniff 只凭前缀认容器，
/// 不凭 3 字节报标签、时长或码率，完整尾标与文件结束由遍历确认；截断的 TAG、TAG 后还有字节（帧内 TAG）、任意垃圾 → 不认。
fn ac3_sniff(data : BytesView) -> Container? {
  let n = data.length()
  if n < 8 {
    return None
  }
  let head = data[0:if n < ac3_head_read { n } else { ac3_head_read }].to_owned()
  match ac3_parse_eac3_sub(head) {
    Some(sub) => {
      if sub.strmtyp != 0 || sub.substreamid != 0 {
        return None
      }
      let end = sub.size.to_int()
      if n >= end + 2 && !ac3_trailer_at(data, end~) {
        return ac3_sniff_second(
          data,
          end~,
          info_sample_rate=sub.sample_rate,
          eac3=true,
        )
      }
      Some(Eac3)
    }
    None =>
      match ac3_parse_ac3_head(head) {
        Some(info) => {
          let end = info.frame_len.to_int()
          if n >= end + 2 && !ac3_trailer_at(data, end~) {
            return ac3_sniff_second(
              data,
              end~,
              info_sample_rate=info.sample_rate,
              eac3=false,
            )
          }
          Some(Ac3)
        }
        None => None
      }
  }
}

///|
/// `end` 处是不是齐整的 ID3v1 尾标：`TAG` 打头、从 `end` 起恰好 128 字节到所见数据末尾（后面没有字节）。
/// 截断（不足 128）或后面还有字节（帧内 TAG / 不是文件末尾）→ false。
fn ac3_trailer_at(data : BytesView, end~ : Int32) -> Bool {
  has_bytes(data, at=end, b"TAG") && data.length() == end + 128
}

///|
/// 第二帧 / 下一子流的头（在 `end`）：只露同步字或不足 8 字节的部分头 → 接受；露出 ≥ 8 字节 → 必须解析得出且采样率一致。
fn ac3_sniff_second(
  data : BytesView,
  end~ : Int32,
  info_sample_rate~ : Int64,
  eac3~ : Bool,
) -> Container? {
  let n = data.length()
  if !has_bytes(data, at=end, b"\x0B\x77") {
    return None
  }
  if n >= end + 8 {
    let h2 = data[end:if n < end + ac3_head_read {
      n
    } else {
      end + ac3_head_read
    }].to_owned()
    if eac3 {
      match ac3_parse_eac3_sub(h2) {
        Some(s2) => if s2.sample_rate != info_sample_rate { return None }
        None => return None
      }
    } else {
      match ac3_parse_ac3_head(h2) {
        Some(s2) => if s2.sample_rate != info_sample_rate { return None }
        None => return None
      }
    }
  }
  if eac3 {
    Some(Eac3)
  } else {
    Some(Ac3)
  }
}

///|
/// 遍历状态（同步步进器，私有）：所有判定都在这里，I/O 只在异步壳。`ahead` 是预读到的下一帧头——本帧结束时在下一帧起点
/// 读到的那 16 字节（或不足 8 字节的短头），下一帧直接复用，不向 Reader 重复请求、不跨帧借字节。
priv struct Ac3Walk {
  span : Int64
  chain : Ac3Chain
  mut first : Ac3Info?
  /// 下一帧起点（绝对偏移）。
  mut at : Int64
  /// 当前帧的步进状态。
  mut step : Ac3FrameStep?
  /// 预读到的下一帧头与它的绝对偏移。
  mut ahead : Bytes?
  mut ahead_at : Int64
}

///|
fn ac3_walk_new(span~ : Int64) -> Ac3Walk {
  {
    span,
    chain: ac3_chain_new(),
    first: None,
    at: 0L,
    step: None,
    ahead: None,
    ahead_at: -1L,
  }
}

///|
/// 取下一帧要用的帧头：预读偏移正好等于下一帧起点 → 复用（不再读）；否则由壳读。
fn ac3_walk_take_head(w : Ac3Walk) -> Bytes? {
  guard w.ahead is Some(ab) else { return None }
  if w.ahead_at != w.at {
    return None
  }
  w.ahead = None
  Some(ab)
}

///|
/// 声明长度是否超出剩余：帧头能解析但装不下 → 截断（4），不是坏头。
fn ac3_frame_overrun(b : Bytes, avail~ : Int64) -> Bool {
  match ac3_parse_eac3_sub(b) {
    Some(s) => s.size > avail
    None =>
      match ac3_parse_ac3_head(b) {
        Some(i) => i.frame_len > avail
        None => false
      }
  }
}

///|
/// 喂一帧的帧头（从 `at` 起读到的 ≥ 8 字节）。返回：≥ 0 = 需要子流头（相对帧起点）；-1 = 本帧处理完（已喂链或链停）；
/// -2 = 停（原因在 chain.stop）。帧头坏 → 3；能解析但声明长度超出剩余 → 4。
fn ac3_walk_head(w : Ac3Walk, b : Bytes) -> Int64 {
  let avail = w.span - w.at
  guard ac3_frame_begin(b, avail~) is Some(step) else {
    w.chain.stop = if ac3_frame_overrun(b, avail~) {
      ac3_stop_truncated
    } else {
      ac3_stop_bad_header
    }
    return -2L
  }
  w.chain.head_reads = w.chain.head_reads + 1L
  w.step = Some(step)
  guard step.info is Some(info) else { return step.need_at }
  ac3_walk_feed(w, info)
}

///|
/// 把合成好的帧喂进链并推进起点；返回 -1（继续）或 -2（链停）。
fn ac3_walk_feed(w : Ac3Walk, info : Ac3Info) -> Int64 {
  if w.first is None {
    w.first = Some(info)
  }
  guard w.first is Some(f0) else { return -2L }
  let cont = ac3_chain_feed(w.chain, f0, info, at=w.at, span=w.span)
  // 继续走或正好走完整（末帧结束在区间末尾）→ 起点推进到下一帧；截断 / 不一致等异常停不推进
  if cont || w.chain.stop == ac3_stop_complete {
    w.at = w.at + info.frame_len
  }
  w.step = None
  if cont {
    -1L
  } else {
    -2L
  }
}

///|
/// 本帧收尾：按已收子流合成（下一头不是子流头、或依赖恰满剩余时都走这里）。合成不出（编号 / 块数 / 采样率冲突）→ 3
///（saw_dependent 在依赖收下时已置真，这里不拿先前主声道数当合计）；帧长超出剩余 → 4。
fn ac3_walk_finish(w : Ac3Walk) -> Int64 {
  guard w.step is Some(step) else { return -2L }
  guard ac3_frame_info(step.subs) is Some(info) else {
    w.chain.stop = ac3_stop_bad_header
    return -2L
  }
  ac3_walk_feed(w, info)
}

///|
/// 喂子流头（在 need_at 处读到的字节）。返回：≥ 0 = 还要下一个子流头（相对帧起点）；-1 = 本帧处理完；-2 = 停。
/// 依赖子流：越界（声明长度超出剩余）→ 4；超上限 → 7；编号 / 块数 / 采样率冲突在收尾时 → 3——这几种都先标记 saw_dependent。
/// 独立子流头 = 下一帧打头：本帧结束，把这 16 字节存进 ahead 供下一帧复用。不是子流头：本帧结束按已收子流合成；
/// 读到的不足 8 字节（可能是下一帧 AC-3 头的短读）也存进 ahead，下一帧起点不再向 Reader 请求，由壳按预算归类。
fn ac3_walk_sub(w : Ac3Walk, nb : Bytes) -> Int64 {
  guard w.step is Some(step) else { return -2L }
  w.chain.sub_reads = w.chain.sub_reads + 1L
  let need_abs = w.at + step.need_at
  let avail = w.span - need_abs
  match ac3_parse_eac3_sub(nb) {
    Some(sub) if sub.strmtyp == 1 => {
      if sub.size > avail {
        w.chain.saw_dependent = true
        w.chain.stop = ac3_stop_truncated
        return -2L
      }
      if step.subs.length() >= ac3_max_substreams {
        w.chain.saw_dependent = true
        w.chain.stop = ac3_stop_substream_overflow
        return -2L
      }
      let next = ac3_frame_next(step, nb)
      w.step = Some(next)
      // 依赖一经收下就标记：之后不管怎么停（下一子流头短读 / 预算尽 / 冲突），都不能拿先前主声道数当合计
      w.chain.saw_dependent = true
      // 依赖正好填满剩余（need_at == span − at，等号）→ 不再索要窗外头，直接按已收子流收尾
      if next.need_at >= w.span - w.at {
        return ac3_walk_finish(w)
      }
      next.need_at
    }
    Some(_) => {
      // 下一帧的独立子流头：本帧结束，预读复用
      w.ahead = Some(nb)
      w.ahead_at = need_abs
      ac3_walk_finish(w)
    }
    None => {
      // 不是子流头（垃圾 / 下一帧 AC-3 头 / 短读）：本帧按已收子流结束，读到的字节留在 ahead 给下一帧起点
      w.ahead = Some(nb)
      w.ahead_at = need_abs
      ac3_walk_finish(w)
    }
  }
}

///|
/// 拼报告（与 ac3_3 同）：轨在 ≥ 2 帧、或 1 帧 + 链已停时出；时长 / 码率只在链走完整时给；声道数在链上任何一帧带依赖子流时 None。
fn ac3_report(
  container~ : Container,
  file_size~ : Int64,
  layout~ : Ac3Layout,
) -> Report {
  let tracks : Array[Track] = []
  let mut duration : Duration? = None
  let mut track_bitrate : Int64? = None
  // 每声道源采样数：同步帧链完整时 Σ 块数 × 256（AC-3 1536 / E-AC-3 按块数），与源时长同源
  let mut samples : Int64? = None
  guard layout.first is Some(first) else {
    return {
      container,
      file_size,
      duration: None,
      bitrate: None,
      tags: layout.tags,
      tracks,
      chapters: [],
      profile: None,
      is_streamable: None,
      created: None,
      modified: None,
      header_size: None,
      data_size: None,
      footer_size: None,
      stream_size: None,
      container_version: None,
      bitrate_mode: None,
    }
  }
  guard layout.chain is Some(chain) else {
    return {
      container,
      file_size,
      duration: None,
      bitrate: None,
      tags: layout.tags,
      tracks,
      chapters: [],
      profile: None,
      is_streamable: None,
      created: None,
      modified: None,
      header_size: None,
      data_size: None,
      footer_size: None,
      stream_size: None,
      container_version: None,
      bitrate_mode: None,
    }
  }
  if chain.frames >= 2L ||
    (chain.frames == 1L && chain.stop != ac3_stop_running) {
    if ac3_chain_complete(chain) && chain.samples > 0L && first.sample_rate > 0L {
      samples = Some(chain.samples)
      duration = Duration::make(
        units=chain.samples,
        timescale=first.sample_rate,
      )
      track_bitrate = iso_bitrate_of(chain.bytes, duration)
    }
    tracks.push(
      Track::Audio({
        id: 1,
        codec: Some(if first.e_ac3 { "eac3" } else { "ac3" }),
        codec_id: None,
        title: None,
        language: None,
        duration,
        playback_duration: None,
        bitrate: track_bitrate,
        channels: if chain.saw_dependent {
          None
        } else {
          first.channels
        },
        sample_rate: Some(first.sample_rate.to_int()),
        bit_depth: None,
        samples,
        created: None,
        modified: None,
        ac3_acmod: Some(first.acmod),
        ac3_lfeon: Some(first.lfe),
        ac3_bsid: Some(first.bsid),
        ac3_service_kind: ac3_service_kind(first.bsmod, first.acmod),
        mp3_version: None,
        mp3_layer: None,
        aac_profile: None,
        // 每帧块数 × 每块 256 采样（同步帧头已读）
        samples_per_frame: Some(first.blocks * ac3_samples_per_block.to_int()),
        block_align: None,
        default: None,
        alternate_group: None,
        // 1.3：链正好收完音频区间时的帧字节和（每帧按首帧头声明的帧长跳读、逐帧校验）；链不完整 → None
        stream_size: if ac3_chain_complete(chain) && chain.bytes > 0L {
          Some(chain.bytes)
        } else {
          None
        },
        aac_object_type: None,
        sbr: None,
        // 1.3：同步帧链闭合 = 每帧长度由帧头确定且逐帧同步字成立 → 恒定码率；不闭合不判
        bitrate_mode: if ac3_chain_complete(chain) && chain.samples > 0L {
          Some("cbr")
        } else {
          None
        },
        encoder: None,
        mxf_wrapping: None,
        first_packet_order: None,
      }),
    )
  }
  {
    container,
    file_size,
    duration,
    bitrate: iso_total_bitrate(file_size, duration, tracks),
    tags: layout.tags,
    tracks,
    chapters: [],
    profile: None,
    is_streamable: None,
    created: None,
    modified: None,
    header_size: None,
    data_size: None,
    footer_size: None,
    stream_size: None,
    container_version: None,
    bitrate_mode: None,
  }
}

///|
/// 遍历壳（异步，I/O 只在这里）：每帧从 `at` 起取头——预读可复用就不再读；帧头不足 8 字节 / 子流头不足 6 字节 → 按预算归类（6 / 4），
/// 不与坏头（3）混；子流头按步进器要的偏移读；预读到的下一帧头只复用一次、不跨帧借字节。帧数上限 65536。
async fn ac3_pass(
  r : &Reader,
  head : Bytes,
  span : Int64,
  budget : ProbeBudget,
) -> (Ac3Info?, Ac3Chain) raise ReaderError {
  let w = ac3_walk_new(span~)
  while w.at < w.span && w.chain.frames < ac3_chain_max_frames {
    let avail = w.span - w.at
    let b = match ac3_walk_take_head(w) {
      Some(ab) => ab
      None => mp3_read(r, head, w.at, probe_clamp(ac3_head_read, avail), budget)
    }
    if b.length() < 8 {
      w.chain.stop = ac3_classify_short(budget.left)
      return (w.first, w.chain)
    }
    let mut need = ac3_walk_head(w, b)
    if need == -2L {
      return (w.first, w.chain)
    }
    // 子流头按步进器要的偏移读（依赖声明越界由步进器直接判 4，这里不会拿到越界的 need）
    while need >= 0L {
      let nb = mp3_read(
        r,
        head,
        w.at + need,
        probe_clamp(ac3_head_read, w.span - w.at - need),
        budget,
      )
      if nb.length() < 6 {
        w.chain.stop = ac3_classify_short(budget.left)
        return (w.first, w.chain)
      }
      need = ac3_walk_sub(w, nb)
      if need == -2L {
        return (w.first, w.chain)
      }
    }
    if w.chain.stop != ac3_stop_running {
      return (w.first, w.chain)
    }
  }
  if w.chain.stop == ac3_stop_running {
    w.chain.stop = ac3_stop_frame_cap
  }
  (w.first, w.chain)
}

///|
/// 遍历入口（签名供 probe 接线）：先在文件全长 `[0, size)` 上走；没走完整、且末尾 128 字节
/// 像 ID3v1 尾标时，再在 `[0, size − 128)` 上走一遍，第二遍走完整才采用尾标与第二遍的链（帧内数据碰巧是 TAG 时第一遍
/// 本来就能走完整，不会被误当尾标）。预算与 probe 共用；I/O 错误原样抛。
async fn ac3_walk(
  r : &Reader,
  size : Int64,
  head : Bytes,
  budget : ProbeBudget,
) -> Ac3Layout raise ReaderError {
  let layout : Ac3Layout = { first: None, chain: None, tags: [], }
  if size <= 0L {
    return layout
  }
  let (first, chain) = ac3_pass(r, head, size, budget)
  layout.first = first
  layout.chain = Some(chain)
  if ac3_chain_complete(chain) || size < 128L {
    return layout
  }
  let v1 = mp3_read(r, head, size - 128L, 128, budget)
  let tags : Array[Tag] = []
  if v1.length() == 128 && id3_parse_v1(v1, tags) {
    let (first2, chain2) = ac3_pass(r, head, size - 128L, budget)
    if ac3_chain_complete(chain2) {
      layout.first = first2
      layout.chain = Some(chain2)
      for t in tags {
        layout.tags.push(t)
      }
    }
  }
  layout
}

///|
/// AC-3 声明码率：帧长（查表得）× 8 × 采样率 ÷ 每帧采样数（同步帧 = 6 块 × 256 = 1536）；E-AC-3 帧长可变不按此给 → None。
fn ac3_declared_bitrate(f : Ac3Info) -> Int64? {
  if f.e_ac3 || f.frame_len <= 0L || f.sample_rate <= 0L || f.blocks <= 0 {
    return None
  }
  Some(
    f.frame_len *
    8L *
    f.sample_rate /
    (f.blocks.to_int64() * ac3_samples_per_block),
  )
}

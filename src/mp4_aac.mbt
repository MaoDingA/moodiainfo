// mp4_aac.mbt — MP4/MOV 音频条目（soun）里的 esds → AudioSpecificConfig → 可证的 AAC-LC 采样率 / 声道数。
//
// 口径（mp4_aac1）：只补条目固定头没写的采样率 / 声道数（0 = 缺），条目写了的非 0 值不动——固定头里的
// channelcount / samplerate 是否「占位」本地没有可核原文（ISO 14496-12 本地无全文），冲突一律保原字段、只在交报登记。
// 只认 stsd 首条目、类型恰为 mp4a（codec_id 原四字符不动）、条目版本（体内 +8 的 u16）为 0（ISO 布局：子盒从体内 +28 起；
// QuickTime 的版本 1 / 2 扩展头布局不同、本地无原文，不读）。esds 须完整：version 0、恰一个顶层 ES_Descriptor(tag 3)；
// 描述符头 = tag + 变长 size（每字节低 7 位、高位续、最多 4 字节，声明不许越过父尾）；ES_ID 后按 flags 跳 streamDependence /
// OCR 的可选头，URL_Flag 置位（引用外部 ES）不采；ES 里恰一个 DecoderConfig(tag 4)：objectTypeIndication 须 0x40（MPEG-4 Audio）、
// streamType 高 6 位须 5（audio）；DecoderConfig 里恰一个 DecoderSpecificInfo(tag 5) = AudioSpecificConfig。
// ASC（ISO 14496-3，MSB 先行）：audioObjectType 5 位须 2（AAC-LC；31 逃逸 / 其它 AOT 不认）、samplingFrequencyIndex 4 位 0..12
//（表同 adts.mbt 的 adts_sample_rates；13..15 保留 / 15 逃逸 24 位不认）、channelConfiguration 4 位 1..6 同值、7 = 8、0 = PCE 不认；
// GASpecificConfig：frameLengthFlag（1024 / 960 不报）、dependsOnCoreCoder 置位则跳 14 位、extensionFlag 置位 = 未支持扩展（SBR / PS /
// 同步扩展）不认；消耗位数向上取整到字节后须恰等于 DecoderSpecificInfo 的长度（不许尾随字节）。重复 esds / 重复 DecoderConfig /
// 重复 DecoderSpecificInfo、截断、错位、伪签名、非 AAC、混用一律不认。描述选择：stsc 首条目适用 + 分片轨 trex / tfhd 描述索引适用
// 才借（与视觉轨 iso_first_desc_applies / iso_frag_desc_applies 同口径）；不扫 mdat、不借其它轨或未选描述。
// mp4_aac2 三处补正：① 拒重复——第二张 esds 不论字节异同一律不采信（不比较副本字节、不留只为比较的位置 /
// 长度）；子盒链走不完（任一子盒头非法 / size 0 / 越条目尾，不论类型）也不采信，哪怕前面已有合法 esds 或坏盒后还挂着冲突配置；
// ② 分片音频轨的描述选择走同一条 iso_frag_desc_applies（trex 1 / 2 / 0、tfhd 显式 1 / 2 / 0 / 置位缺字段、多片冲突、moof 在 moov 前）；
// ③ esds 体超过 mp4a_esds_cap（64 KiB，明显不支持的超长配置）不拷贝、不采信。

///|
/// MPEG-4 Audio 的 objectTypeIndication（14496-1 表 5 / ffmpeg mov_write_esds_tag）
let mp4a_oti_mpeg4_audio : Int32 = 0x40

///|
/// esds 盒体上限：正常 esds 几十字节；超过的（塞大段未知描述符等）不拷贝、不采信
let mp4a_esds_cap : Int64 = 65536L

///|
/// 描述符头：tag(1) + 变长 size（每字节低 7 位、高位续、最多 4 字节）→ (tag, size, 头长)；越界 / 超 4 字节仍续 / 声明越过 `end` → None
fn mp4a_desc_header(
  b : Bytes,
  at : Int32,
  end : Int32,
) -> (Int32, Int32, Int32)? {
  if at < 0 || at + 2 > end {
    return None
  }
  let tag = b[at].to_int()
  let mut size = 0
  let mut i = at + 1
  let mut n = 0
  while i < end && n < 4 {
    let x = b[i].to_int()
    size = (size << 7) | (x & 0x7F)
    n = n + 1
    if (x & 0x80) == 0 {
      let body = i + 1
      if body + size > end {
        return None
      }
      return Some((tag, size, body - at))
    }
    i = i + 1
  }
  None
}

///|
/// AudioSpecificConfig（`b` = DecoderSpecificInfo 体）→ (采样率 Hz, 声道数)；任一项不能严格证实 → None
fn mp4a_parse_asc(b : Bytes, aot_out~ : Mp4aOtiRef? = None) -> (Int32, Int32)? {
  if b.length() < 2 {
    return None
  }
  let br : AvcBits = { data: b, pos: 0, }
  // audioObjectType u(5)：只认 2（AAC LC）；31 为逃逸（再 6 位）、其它 AOT 不认
  let aot = match br.u(5) {
    Some(v) => v
    None => return None
  }
  if aot != 2L {
    return None
  }
  // samplingFrequencyIndex u(4)：0..12 查表；13 / 14 保留、15 逃逸（再 24 位）不认
  let sfi = match br.u(4) {
    Some(v) => v
    None => return None
  }
  if sfi < 0L || sfi >= adts_sample_rates.length().to_int64() {
    return None
  }
  // channelConfiguration u(4)：1..6 同值、7 = 8、0 = PCE 在码流里（不读）
  let cc = match br.u(4) {
    Some(v) => v
    None => return None
  }
  if cc < 1L || cc > 7L {
    return None
  }
  let channels = if cc == 7L { 8 } else { cc.to_int() }
  // GASpecificConfig：frameLengthFlag（1.3 起保留：1024 / 960 之别只用于 samples_per_frame 规则）→ dependsOnCoreCoder（置位跳 14 位）→ extensionFlag（置位 = 未支持扩展）
  let fl = match br.flag() {
    Some(v) => v
    None => return None
  }
  let docc = match br.flag() {
    Some(v) => v
    None => return None
  }
  if docc {
    match br.u(14) {
      Some(_) => ()
      None => return None
    }
  }
  let ext = match br.flag() {
    Some(v) => v
    None => return None
  }
  if ext {
    return None
  }
  // 1.3：SyncExtension（ISO/IEC 14496-3 AudioSpecificConfig 末尾，不要求 extensionFlag=1；ffmpeg aacenc 的「显式 SBR 否定」写法）：
  // 剩余 ≥ 16 位且 11 位同步码 = 0x2B7 → 5 位 extensionAudioObjectType（只认 5 = SBR；22 = PS 本地无原文不认）→ 1 位 sbrPresentFlag。
  // 不是同步码就回到原位，交给下面的长度校验按尾随字节拒。
  let mut sbr_ext : Int32 = -1
  if b.length() * 8 - br.pos >= 16 {
    let save = br.pos
    match br.u(11) {
      Some(0x2B7) =>
        match br.u(5) {
          Some(5) =>
            match br.flag() {
              Some(v) => sbr_ext = if v { 1 } else { 0 }
              None => return None
            }
          _ => return None
        }
      _ => br.pos = save
    }
  }
  // 消耗位数向上取整到字节后须恰等于 DSI 长度：多出的尾随字节 = 错位 / 混用
  let need = (br.pos + 7) / 8
  if need != b.length() {
    return None
  }
  // 整个 ASC 核验通过才带出 audioObjectType（1.2：codec_id 拼法的最后一节）
  match aot_out {
    Some(r) => {
      r.aot = aot.to_int()
      r.sbr = sbr_ext
      r.fl = if fl { 1 } else { 0 }
    }
    None => ()
  }
  Some((adts_sample_rates[sfi.to_int()].to_int(), channels))
}

///|
/// DecoderConfig 明确声明的非 AAC 音频对象（mp4_audio_id1）：本地可核的只有既有夹具标注的三个——
/// 0x6B（MP3，src/mp4_aac_test.mbt:231 / mp4_aac_wbtest.mbt:195 标注）/ 0x69（同列表）/ 0xA5（AC-3，同上）；
/// 其它非 0x40 的 OTI 不一概归非 AAC（本地无原文，记证据不足、保旧 aac）。只用来**压掉 aac 误报**，不用来填子类型名
let mp4a_oti_non_aac : Array[Int32] = [0x6B, 0x69, 0xA5]

///|
/// 大端 32 位无符号（DecoderConfig 的 maxBitrate / avgBitrate）
fn mp4a_be32(b : Bytes, at : Int32) -> Int64 {
  (b[at].to_int64() << 24) |
  (b[at + 1].to_int64() << 16) |
  (b[at + 2].to_int64() << 8) |
  b[at + 3].to_int64()
}

///|
fn mp4a_oti_is_non_aac(oti : Int32) -> Bool {
  for v in mp4a_oti_non_aac {
    if v == oti {
      return true
    }
  }
  false
}

///|
/// 走到了 DecoderConfig 时带出的 objectTypeIndication（mp4_audio_id1；mp4a_parse_esds 的可选出口，不传就不带）
priv struct Mp4aOtiRef {
  mut oti : Int32
  /// ASC 的 audioObjectType u(5) 原值（只在 ASC 整体解析成功时提交；1.2 的 codec_id `mp4a-40-N` 取用）
  mut aot : Int32
  /// ASC 的 SyncExtension（0x2B7，extAOT 5）显式 SBR 标志：-1 无扩展 / 0 false / 1 true（1.3 的 sbr）
  mut sbr : Int32
  /// GASpecificConfig 的 frameLengthFlag：-1 未读 / 0 / 1（1.3 的 samples_per_frame 规则取用）
  mut fl : Int32
  /// DecoderConfig 的 maxBitrate / avgBitrate：两者 > 0 相等 → 0（cbr）、不等 → 1（vbr）；任一 0 → -1（1.3 的 bitrate_mode）
  mut bitrate_mode : Int32
}

///|
/// esds 盒体（去掉 8 字节盒头）→ (采样率, 声道数)；结构走不通 / 非 MPEG-4 Audio 对象 / 无 DSI / ASC 不认 → None（mp4_aac1 原口径不变）。
/// 同一遍有界走查，`oti_out` 给了就把 DecoderConfig 的 objectTypeIndication 带出——**只在整个 ES 父范围验证完、恰一个合法音频 DecoderConfig
/// 时才提交**（mp4_audio_id2：结构后来走不通就返 None，oti_out 保持调用方原值）；oti 须配 streamType 高 6 位 = 5（audio）：
/// oti ≠ 0x40 时不要求 DSI（它的 DSI 不是 ASC），其余结构照样走完——这样「明确非 AAC 声明」只在结构完整时才算数
fn mp4a_parse_esds(b : Bytes, oti_out~ : Mp4aOtiRef? = None) -> (Int32, Int32)? {
  // version/flags：version 须 0（其它版本布局不明）
  if b.length() < 4 || b[0].to_int() != 0 {
    return None
  }
  // 顶层恰一个 ES_Descriptor（tag 3），声明恰到 esds 体尾（不许尾随）
  let (tag, size, hl) = match mp4a_desc_header(b, 4, b.length()) {
    Some(v) => v
    None => return None
  }
  if tag != 3 {
    return None
  }
  let es_body = 4 + hl
  let es_end = es_body + size
  if es_end != b.length() {
    return None
  }
  // ES_ID(2) + flags(1)：bit7 streamDependence（+2）/ bit6 URL_Flag（外部 ES，不采）/ bit5 OCRstream（+2）
  if es_body + 3 > es_end {
    return None
  }
  let flags = b[es_body + 2].to_int()
  if (flags & 0x40) != 0 {
    return None
  }
  let mut q = es_body + 3
  if (flags & 0x80) != 0 {
    q = q + 2
  }
  if (flags & 0x20) != 0 {
    q = q + 2
  }
  if q > es_end {
    return None
  }
  // ES 的子描述符：恰一个 DecoderConfig（tag 4）；其它按声明有界跳过；第二个 4 → None
  let mut dsi : Bytes? = None
  let mut dc_seen = false
  let mut oti_seen = -1
  let mut dc_mode = -1
  while q < es_end {
    let (t2, s2, h2) = match mp4a_desc_header(b, q, es_end) {
      Some(v) => v
      None => return None
    }
    let b2 = q + h2
    let e2 = b2 + s2
    if t2 == 4 {
      if dc_seen {
        return None
      }
      dc_seen = true
      // objectTypeIndication(1) streamType(1) bufferSizeDB(3) maxBitrate(4) avgBitrate(4) = 13，其后才是子描述符
      if s2 < 13 {
        return None
      }
      oti_seen = b[b2].to_int()
      // streamType = 高 6 位须 5（audio）；upStream 位与保留位不判（本地无原文，不猜）
      if b[b2 + 1].to_int() >> 2 != 5 {
        return None
      }
      // 1.3：DecoderConfig 固定部分 objectTypeIndication(1) streamType(1) bufferSizeDB(3) maxBitrate(4) avgBitrate(4)：
      // 两码率 > 0 相等 → cbr（0）、不等 → vbr（1）；任一 0 → 不判（-1）。与 MediaInfo 对 AAC 写 CBR 的来源同源
      let max_br = mp4a_be32(b, b2 + 5)
      let avg_br = mp4a_be32(b, b2 + 9)
      dc_mode = if max_br > 0L && avg_br > 0L {
        if max_br == avg_br {
          0
        } else {
          1
        }
      } else {
        -1
      }
      let mut r = b2 + 13
      let mut dsi_seen = false
      while r < e2 {
        let (t3, s3, h3) = match mp4a_desc_header(b, r, e2) {
          Some(v) => v
          None => return None
        }
        let b3 = r + h3
        let e3 = b3 + s3
        if t3 == 5 {
          if dsi_seen {
            return None
          }
          dsi_seen = true
          if s3 < 2 {
            return None
          }
          dsi = Some(b[b3:e3].to_owned())
        }
        r = e3
      }
      // 只有 MPEG-4 Audio（0x40）才要求恰一个 DSI 当 ASC；其它对象不要求（其 DSI 不是 ASC，不解）
      if oti_seen == mp4a_oti_mpeg4_audio && !dsi_seen {
        return None
      }
    }
    q = e2
  }
  if !dc_seen {
    return None
  }
  // oti_out 只在整个 ES 父范围都验证完、恰一个合法音频 DecoderConfig 之后才提交（mp4_audio_id2：
  // Y 在循环里第一次遇到 DecoderConfig 就写，后面再来第二份 / 坏长度 / 尾残字节时函数返 None 却留下了残留值）
  match oti_out {
    Some(r) => {
      r.oti = oti_seen
      r.bitrate_mode = dc_mode
    }
    None => ()
  }
  match dsi {
    Some(x) =>
      if oti_seen == mp4a_oti_mpeg4_audio {
        mp4a_parse_asc(x, aot_out=oti_out)
      } else {
        None
      }
    None => None
  }
}

///|
/// 音频条目（mp4a）子盒区 [start, end) 里走完整条子盒链找 esds（mp4_aac2 口径）：任一子盒头非法 / 嵌套 size=0 / 声明越条目尾
///（不论类型）→ 链走不完 → esds_bad；第二张 esds（不论字节异同）→ esds_bad；esds 体超过 mp4a_esds_cap → esds_bad、不拷贝；
/// 第一张 esds 解析成功 → aac_rate / aac_channels（-1 = 无）。esds_bad 时组装处一律不借。
/// 1.4：QuickTime 风格条目把 esds 放在 `wave` 子盒里（wave > frma / mp4a / esds）：遇 wave 进入其体内按同一口径再走一层
///（深度上限 2：wave 里再嵌 wave 不进、按 size 跳过）；子链同样须恰好到 wave 尾。普通 ISO 布局没有 wave → 零影响
fn iso_parse_entry_esds(
  data : Bytes,
  start : Int32,
  end : Int32,
  info : MdiaInfo,
) -> Unit {
  iso_esds_walk(data, start, end, info, depth=0)
}

///|
/// 同上，`depth` = 当前在第几层（0 = 条目直接子盒；1 = wave 体内；≥ 2 不再进 wave）
fn iso_esds_walk(
  data : Bytes,
  start : Int32,
  end : Int32,
  info : MdiaInfo,
  depth~ : Int32,
) -> Unit {
  let end64 = end.to_int64()
  let mut cp = start
  while cp + 8 <= end {
    let sz_field = iso_uint(data, cp, 4)
    let typ = iso_fourcc(data, cp + 4)
    let is_esds = typ == "esds"
    let is_wave = typ == "wave" && depth < 2
    match iso_box_header(data, cp, length=end64) {
      None => {
        info.esds_bad = true
        return
      }
      Some((hdr, sz)) =>
        if sz_field == 0L || sz > end64 - cp.to_int64() {
          info.esds_bad = true
          return
        } else {
          let cend = cp.to_int64() + sz
          if is_esds {
            if info.esds_seen {
              // 第二张 esds：不论字节异同一律不采信（mp4_aac2 按原需求拒重复）
              info.esds_bad = true
            } else {
              info.esds_seen = true
              let body = cp + hdr.to_int()
              let body_len = cend - body.to_int64()
              if body_len < 0L || body_len > mp4a_esds_cap {
                info.esds_bad = true
              } else {
                let body_bytes = data[body:body + body_len.to_int()].to_owned()
                // 同一遍走查带出 DecoderConfig 的 oti（mp4_audio_id1：明确非 AAC 声明用来压掉 aac 误报）；结构走不通就什么都不带
                let oti_ref : Mp4aOtiRef = {
                  oti: -1,
                  aot: -1,
                  sbr: -1,
                  fl: -1,
                  bitrate_mode: -1,
                }
                match mp4a_parse_esds(body_bytes, oti_out=Some(oti_ref)) {
                  Some((rate, ch)) => {
                    info.aac_rate = rate
                    info.aac_channels = ch
                  }
                  None => ()
                }
                if oti_ref.oti >= 0 {
                  info.mp4a_oti = oti_ref.oti
                }
                if oti_ref.aot >= 0 {
                  info.mp4a_aot = oti_ref.aot
                }
                if oti_ref.sbr >= 0 {
                  info.mp4a_sbr = oti_ref.sbr
                }
                if oti_ref.fl >= 0 {
                  info.mp4a_fl = oti_ref.fl
                }
                if oti_ref.bitrate_mode >= 0 {
                  info.esds_bitrate_mode = oti_ref.bitrate_mode
                }
              }
            }
          } else if is_wave {
            // QuickTime：进 wave 体内按同一口径走一层（esds_seen / esds_bad 共用同一 info，第二张不论在内在外都算重复）
            iso_esds_walk(
              data,
              cp + hdr.to_int(),
              cend.to_int(),
              info,
              depth=depth + 1,
            )
          }
          cp = cend.to_int()
        }
    }
  }
  // 链走完必须恰好到条目尾（尾随零头 / 不足 8 字节的残段 = 走不完）
  if cp != end {
    info.esds_bad = true
  }
}

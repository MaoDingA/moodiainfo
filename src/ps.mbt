///|
// MPEG-2 PS 第一段：按 pack / PES 的声明长度单遍有界跳过载荷，只读 pack 头、系统头、PSM（0xBC）与 PES 头；
// 轨只从「生效 PSM 的映射 + 真实出现且头合法的 PES」出，按流 ID 去重。
// 标准口径（ITU-T H.222.0 (10/2014) = ISO/IEC 13818-1:2015(E)，标准原文行号）：
// 2.5.1 结构（4105–4117）、Table 2-37 程序流（4405–4410）、2.5.3.2 终止码 0x000001B9（4413–4414）、Table 2-38 pack（4421–4425）、
// Table 2-39 pack 头（4431–4453）与 2.5.3.4 语义（4462–4479：marker 恒 1、program_mux_rate 单位 50 B/s 且 0 禁用、stuffing 0xFF ≤ 7）、
// Table 2-40 系统头（4487–4519）与 2.5.3.6（4528–4663：header_length 其后字节数、reserved 7 位全 1、条目规则）、
// 2.7.8 首 pack 必有系统头且各处一致（7798–7801）、2.5.3.7 包层 = PES（4665–4666）、
// Table 2-21 PES 头（2737–2787；例外流 length 后直接数据 2741–2748 / 2918–2927）、2.4.3.7 语义（PES_packet_length 2956–2958：0 只许 TS 内视频；
// PTS_DTS_flags 3037–3040 '01' 禁用；marker 3056）、Table 2-22 stream_id（2963–3006）、保留位全 1（2.1.64 行 967–969）。
// ps_mpg1 新增：MPEG-1 系统层（ISO/IEC 11172-1 pack / packet layer；位布局按授权样片 mpeg2_ac3_ps.mpg 字节实证 + 14:3x 判据澄清，原文本地没有、
// 不宣称已核原文）——12 字节 pack 头（偏移 4 高半字节 '0010'、SCR 三处 marker 必 1、偏移 9 最高位 marker、22 位 mux_rate 非 0、尾 bit0 marker 必 1）、
// 系统头语法同 MPEG-2 复用、MPEG-1 形 PES 没有 MPEG-2 固定 3 字节：先有界跳 0xFF stuffing（≤ 7）、可选 STD 字段（首字节高两位 '01'，2 字节）、
// 再只认 '0010' PTS（5 字节）/ '0011' PTS+DTS（10 字节，marker / DTS 前缀核）或完整 0x0F（无时间戳指示，跳 1 字节）；裸负载 / 非法首字节 / 截断 / 跨声明边界不认；
// 负载仍只交给原视频序列头 / 0xBD 子流 AC-3 帧链取证；MPEG-1 系统层无 PSM，0xBC 等无头流按声明长度跳过不当 PSM；没有加扰控制（按未加扰）；长度 0 仍不认。
// 不做：DVD/VOB 子流、0xBD 内容猜测、时长 / 码率 / 帧率推算、PES 计时。
// 无 PSM 的 MPEG-2 视频回退（私有 ps_video.mbt）：无 PSM 的 MPEG-2 PS，对未加扰视频 PES 取声明长度内的负载前缀（≤ 166 B、同流才拼）按 13818-2
// 序列头 / 序列扩展取证宽高；只在走包完整时出一条视频轨。其余载荷仍不扫、不为找同步重扫。
// 无 PSM 的 0xBD 子流 AC-3 帧链（私有 ps_audio.mbt）：无 PSM 的 0xBD PES，走包时只记位置 / 负载长、走包结束后按记录只读前缀与帧头（不读整段负载），
// 同子流拼接，用 AC-3 帧链（按帧长跳、不搜同步字）逐包验证「子流号 + 3 字节」候选布局与尾部闭合；只在走包完整且链闭合时出一条音轨；
// 取证读量受「走包 + 取证」合计的 ps_max_reads / ps_max_bytes 约束（只许用走包剩下的）；0xBD 的其它内容仍不猜。
// 口径：短读 / 错长 / 截断 / 损坏 / 预算耗尽 → 停走、已证的轨保留、不越界、不拼接、不报伪轨；I/O 错误原样抛。

///|
/// pack 头固定长度（Table 2-39：32+2+3+1+15+1+15+1+9+1+22+1+1+5+3 = 112 位，不含其后的 stuffing）
let ps_head_len : Int32 = 14

///|
/// ps_mpg1：MPEG-1 形 pack 头固定长度（ISO 11172-1 2.4.4.2：32+4+3+1+15+1+15+1+22+1+1 = 96 位，没有 stuffing 字段）
let ps_mpeg1_pack_len : Int32 = 12

///|
/// ps_mpg1：MPEG-1 形 PES 可选头的最大长度（有界 0xFF stuffing ≤ 7 + STD 字段 2 + PTS+DTS 10）
let ps_mpeg1_pes_hdr_max : Int32 = 19

///|
/// ps_mpg1：MPEG-1 形 PES 头前 0xFF stuffing 的上限（与 pack 填充 0xFF ≤ 7 同口径；超出按不合规）
let ps_mpeg1_stuff_max : Int32 = 7

///|
/// 读窗上限：每次读不超过这么多；系统头 / PSM / PES 头都远小于它
let ps_window_cap : Int32 = 4096

///|
/// 总读取字节 / 读请求次数 / PES 包数 / pack 数上限（各自独立）
let ps_max_bytes : Int64 = 4194304L

///|
let ps_max_reads : Int32 = 4096

///|
let ps_max_packets : Int64 = 65536L

///|
let ps_max_packs : Int64 = 16384L

///|
/// 系统头整体上限（6 + header_length）：超过只按声明长度跳过、记 capped
let ps_sys_cap : Int32 = 4096

///|
/// PES 可选头长度上限：3 + PES_header_data_length(255)
let ps_pes_hdr_cap : Int32 = 258

///|
let ps_code_pack : Int64 = 0x000001BAL

///|
let ps_code_end : Int64 = 0x000001B9L

///|
let ps_code_sys : Int64 = 0x000001BBL

///|
let ps_sid_psm : Int32 = 0xBC

///|
/// 读窗：`data` 是从 `at` 起的实际读取（头窗或后续按需读的窗）
priv struct PsWin {
  mut data : Bytes
  mut at : Int64
}

///|
/// pack 头解析结果（Table 2-39；ps_mpg1 起也含 12 字节 MPEG-1 形，ISO 11172-1 2.4.4.2）
priv struct PsPack {
  /// program_mux_rate（50 B/s 单位；非 0，4471–4472；MPEG-1 形同口径）
  mux_rate : Int32
  /// pack_stuffing_length（0..7；MPEG-1 形固定 0）
  stuffing : Int32
  /// 第 14 字节 reserved 5 位是否全 1（2.1.64：应为 1；不是只记偏差）；MPEG-1 形没有保留位 → 恒 true
  reserved_ones : Bool
  /// ps_mpg1：MPEG-1 形（第 5 字节高 2 位 '00'，12 字节，其后的 PES 没有 MPEG-2 固定 3 字节可选头）
  mpeg1 : Bool
}

///|
/// 系统头解析结果（Table 2-40 / 2.5.3.6）
priv struct PsSys {
  rate_bound : Int32
  audio_bound : Int32
  video_bound : Int32
  fixed_flag : Int32
  csps_flag : Int32
  audio_lock : Int32
  video_lock : Int32
  /// reserved 7 位是否全 1（4619–4620）
  reserved_ones : Bool
}

///|
/// 一条真实出现过的流：按流 ID 去重，记其在各版生效映射下的类型（多变 = 冲突不报）

///|
/// 一条流走过包累计的载荷事实（私有）：闭合 PES 的帧数据字节（PES_packet_length − 头）与解回绕前的
/// 33 位 PTS 原值升序集合（有界；回绕 / 不足两个 / 溢出 → 不给跨度）。
priv struct PsPayload {
  sid : Int32
  mut bytes : Int64
  mut units : Int64
  pts_vals : Array[Int64]
  mut overflow : Bool
}

///|
/// 每条流记录的不同 PTS 值上限。
let ps_pts_vals_cap : Int32 = 65

///|
priv struct PsStream {
  id : Int32
  types : Array[Int32]
  mut pes : Int64
  mut language : String?
  mut registration : String?
  /// 语言 / 注册证据已矛盾过一次：之后不再填（留空）
  mut desc_lock : Bool
}

///|
fn ps_payload_of(layout : PsLayout, sid : Int32) -> PsPayload? {
  for p in layout.payload {
    if p.sid == sid {
      return Some(p)
    }
  }
  None
}

///|
/// 累计一条流的一个合规 PES：帧数据字节与 PTS 原值（PTS_DTS_flags 为 2 / 3 时，hb[9..14) 33 位前缀 0010）。
fn ps_payload_add(
  layout : PsLayout,
  sid : Int32,
  bytes : Int64,
  hb : BytesView,
) -> Unit {
  let pdt = (hb[7].to_int() >> 6) & 0x03
  let pts = if (pdt == 2 || pdt == 3) && hb.length() >= 14 {
    ps_decode_33(hb, 9)
  } else {
    None
  }
  ps_payload_add_raw(layout, sid, bytes, pts)
}

///|
/// MPEG-1 形 PES 的载荷累计：头长 = extra（起始码之后的全部头），PTS 在 hb[pts_at..]（有则解码）。
fn ps_payload_add_mpeg1(
  layout : PsLayout,
  sid : Int32,
  bytes : Int64,
  hb : BytesView,
  pts_at : Int32,
) -> Unit {
  let pts = if pts_at >= 0 { ps_decode_33(hb, pts_at) } else { None }
  ps_payload_add_raw(layout, sid, bytes, pts)
}

///|
/// 33 位 PTS（ISO/IEC 13818-2 2.4.3.7：前缀 0010 / 0011 / 0001 的 4 位 + 3 个 marker）：前缀低 3 位 + 3×3 位 + 13 位。
fn ps_decode_33(hb : BytesView, p : Int32) -> Int64? {
  if p + 5 > hb.length() {
    return None
  }
  if hb[p].to_int() >> 4 != 0x2 &&
    hb[p].to_int() >> 4 != 0x3 &&
    hb[p].to_int() >> 4 != 0x1 {
    return None
  }
  if (hb[p + 2].to_int() & 0x01) != 1 || (hb[p + 4].to_int() & 0x01) != 1 {
    return None
  }
  // 3 / 15 / 15 位三段：byte0 低 3 位、byte1 整字节、byte2 高 7 位、byte3 整字节、byte4 高 7 位
  Some(
    ((hb[p].to_int() & 0x07).to_int64() << 30) |
    (hb[p + 1].to_int64() << 22) |
    (hb[p + 2].to_int64() >> 1 << 15) |
    (hb[p + 3].to_int64() << 7) |
    (hb[p + 4].to_int64() >> 1),
  )
}

///|
fn ps_payload_add_raw(
  layout : PsLayout,
  sid : Int32,
  bytes : Int64,
  pts : Int64?,
) -> Unit {
  if bytes < 0L {
    return
  }
  let p = match ps_payload_of(layout, sid) {
    Some(v) => v
    None => {
      layout.payload.push({
        sid,
        bytes: 0L,
        units: 0L,
        pts_vals: [],
        overflow: false,
      })
      layout.payload[layout.payload.length() - 1]
    }
  }
  p.bytes = p.bytes + bytes
  p.units = p.units + 1L
  match pts {
    None => ()
    Some(v) =>
      if !p.overflow && !p.pts_vals.contains(v) {
        if p.pts_vals.length() >= ps_pts_vals_cap {
          p.overflow = true
        } else {
          let mut i = 0
          while i < p.pts_vals.length() && p.pts_vals[i] < v {
            i = i + 1
          }
          p.pts_vals.insert(i, v)
        }
      }
  }
}

///|
/// 这条流的轨时长（90 kHz）：扫完整（读到终止码或到文件尾、未超上限）、PTS ≥ 2、排序后间隔唯一 → 跨度 + 间隔；否则 None。
fn ps_payload_duration(layout : PsLayout, s : PsStream) -> Duration? {
  ps_payload_duration_sid(layout, s.id)
}

///|
fn ps_payload_duration_sid(layout : PsLayout, sid : Int32) -> Duration? {
  if layout.capped || !(layout.ended_clean || layout.truncated) {
    return None
  }
  let p = match ps_payload_of(layout, sid) {
    None => return None
    Some(v) => v
  }
  if p.overflow || p.pts_vals.length() < 2 || p.units <= 0L {
    return None
  }
  let interval = p.pts_vals[1] - p.pts_vals[0]
  if interval <= 0L {
    return None
  }
  for i in 2..<p.pts_vals.length() {
    if p.pts_vals[i] - p.pts_vals[i - 1] != interval {
      return None
    }
  }
  let last = p.pts_vals[p.pts_vals.length() - 1]
  Duration::make(units=last - p.pts_vals[0] + interval, timescale=90000L)
}

///|
/// 视频轨采样计时（PS 口径：每个显示帧一个 PTS）：帧数 = 不同 PTS 值的个数、间隔唯一 → 恒定；
/// 只在走完整且与时长同条件时给。
fn ps_payload_sampling(layout : PsLayout, sid : Int32) -> VideoSampling? {
  if ps_payload_duration_sid(layout, sid) is None {
    return None
  }
  let p = match ps_payload_of(layout, sid) {
    None => return None
    Some(v) => v
  }
  let interval = match
    Duration::make(units=p.pts_vals[1] - p.pts_vals[0], timescale=90000L) {
    None => return None
    Some(v) => v
  }
  Some({
    samples: Some(p.pts_vals.length().to_int64()),
    constant_interval: Some(true),
    last_interval: Some(interval),
  })
}

///|
/// 这条流的轨码率：闭合 PES 帧数据字节 × 8 ÷ 时长。
fn ps_payload_bitrate(layout : PsLayout, s : PsStream) -> Int64? {
  ps_payload_bitrate_sid(layout, s.id)
}

///|
fn ps_payload_bitrate_sid(layout : PsLayout, sid : Int32) -> Int64? {
  if layout.capped || !(layout.ended_clean || layout.truncated) {
    return None
  }
  let p = match ps_payload_of(layout, sid) {
    None => return None
    Some(v) => v
  }
  if p.units <= 0L {
    return None
  }
  iso_bitrate_of(p.bytes, ps_payload_duration_sid(layout, sid))
}

///|
/// 两个可选值是否矛盾（都有值且不同）；一方为空不算矛盾（空 = 没证据）
fn ps_desc_clash(a : String?, b : String?) -> Bool {
  match (a, b) {
    (Some(x), Some(y)) => x != y
    _ => false
  }
}

///|
/// 按「不任取首个」合并一条描述符证据：没证据就填、同值不变、矛盾就清空并上锁
fn ps_desc_merge(
  cur : String?,
  incoming : String?,
  locked : Bool,
) -> (String?, Bool, Bool) {
  if locked {
    return (cur, true, false)
  }
  if incoming is None {
    return (cur, false, false)
  }
  if ps_desc_clash(cur, incoming) {
    (None, true, true)
  } else {
    (incoming, false, false)
  }
}

///|
priv struct PsLayout {
  /// 文件尾 / 短读 / 声明超文件：没走完（含没有终止码）
  mut truncated : Bool
  /// 触上限（字节 / 读次数 / 包数 / pack 数 / 系统头尺寸）
  mut capped : Bool
  /// 预算用尽（读窗返回空而文件没到尾）
  mut budget_out : Bool
  /// 第 5 字节高 2 位 '00' 的 MPEG-1 形 pack 头不合规（ps_mpg1 前 = 见到即不认）：记入 ps_scan「mpeg1_pack_header」并停走
  mut mpeg1 : Bool
  /// ps_mpg1：当前 pack 是合规的 MPEG-1 形 → 其后的 PES 按 MPEG-1 packet layer 读（没有 MPEG-2 固定 3 字节可选头）
  mut mpeg1_pes : Bool
  mut reads : Int32
  mut bytes : Int64
  mut packs : Int64
  mut packets : Int64
  /// 1.7：PES stream_id 按首次出现的顺序（文件顺序；每条流只记一次）—— FirstPacketOrder 的依据
  order_sids : Array[Int32]
  /// pack 头 marker / 填充 / 速率不合规，或 pack 位置上不是 pack 起始码
  mut bad_pack : Int64
  mut bad_sys : Int64
  /// PSM 长度 / 内外长度 / 条目边界 / 标志不合规
  mut bad_psm : Int64
  mut bad_crc : Int64
  /// PES 长度 0、'10' 标志、PTS_DTS_flags '01'、头长不够、时间戳前缀 / marker 不合规
  mut bad_pes : Int64
  /// pack 位置之后既不是 pack / 终止码、前三字节也不是 00 00 01（packet_start_code_prefix）→ 停走不错位续找
  mut bad_prefix : Int64
  /// PSM 条目的 stream_type 类别与 stream_id 类别（Table 2-22）不相容（C00 映视频 / E0 映音频 / 非音视频 ID）→ 不报
  mut class_mismatch : Int64
  /// 语言 / 注册证据矛盾（表内或跨版本）→ 该字段留空
  mut desc_conflict : Int64
  /// 同版冲突的版本号：同版再来仍不套，换版才恢复（-1 = 无）
  mut conflict_version : Int32
  /// 保留位不全为 1 的字段数（pack 头 / 系统头 / PSM）
  mut reserved_not_one : Int64
  mut sys_count : Int64
  mut sys_mismatch : Int64
  /// 第一个 pack 里没有系统头（2.7.8）
  mut no_sys_first : Bool
  mut sys : PsSys
  mut sys_bytes : Bytes
  mut psm_not_current : Int64
  mut psm_conflict : Int64
  mut psm_switches : Int64
  mut version_gap : Int64
  /// PSM 里 0x00 / 0x05 的条目数
  mut forbidden : Int64
  /// PSM 里 0xFD 扩展流条目数
  mut ext : Int64
  /// 映射到非音视频类型的流数（不报轨）
  mut other_type : Int64
  /// 同一流 ID 在不同生效映射下类型变（不报轨）
  mut type_conflict : Int64
  /// 真实出现但无生效映射的 PES 数（含 0xBD 无映射）
  mut unmapped : Int64
  mut has_map : Bool
  mut map : PsMap
  streams : Array[PsStream]
  mut max_mux_rate : Int32
  /// 无 PSM 的 MPEG-2 视频回退收集器（按流 ID 拼负载前缀取证序列头 / 扩展）
  video : PsVideo
  /// 无 PSM 的 0xBD 子流 AC-3 帧链验证器（走包只记位置、走包后只读前缀与帧头、同子流拼接、按帧长跳）
  audio : PsAudio
  /// 见过 PSM 包（含坏表 / 迟到表）→ 回退整体不生效，原有映射优先
  mut psm_seen : Bool
  /// 走包完整结束：读到终止码，或恰在文件边界（pos == size）停下；上限 / 预算 / 坏包 / 声明越文件停走都不算
  mut ended_clean : Bool
  /// 走包累计的载荷事实（按 stream_id）
  payload : Array[PsPayload]
  /// ps_audio_clock1：读到终止码时文件里还有字节（终止码之后仍不属于本程序流）→ 走包照常结束、轨照出，
  /// 但 0xBD AC-3 帧链只是前缀，不给采样数 / 源时长（不把前缀当完整轨）；不影响其它轨与诊断
  mut end_tail : Bool
}

///|
fn ps_layout_default() -> PsLayout {
  {
    truncated: false,
    capped: false,
    budget_out: false,
    mpeg1: false,
    mpeg1_pes: false,
    reads: 0,
    bytes: 0L,
    packs: 0L,
    packets: 0L,
    order_sids: [],
    bad_pack: 0L,
    bad_sys: 0L,
    bad_psm: 0L,
    bad_crc: 0L,
    bad_pes: 0L,
    bad_prefix: 0L,
    class_mismatch: 0L,
    desc_conflict: 0L,
    conflict_version: -1,
    reserved_not_one: 0L,
    sys_count: 0L,
    sys_mismatch: 0L,
    no_sys_first: false,
    sys: {
      rate_bound: -1,
      audio_bound: -1,
      video_bound: -1,
      fixed_flag: -1,
      csps_flag: -1,
      audio_lock: -1,
      video_lock: -1,
      reserved_ones: true,
    },
    sys_bytes: b"",
    psm_not_current: 0L,
    psm_conflict: 0L,
    psm_switches: 0L,
    version_gap: 0L,
    forbidden: 0L,
    ext: 0L,
    other_type: 0L,
    type_conflict: 0L,
    unmapped: 0L,
    has_map: false,
    map: { version: -1, entries: [], dropped: [], },
    streams: [],
    max_mux_rate: 0,
    video: ps_video_default(),
    audio: ps_audio_default(),
    psm_seen: false,
    ended_clean: false,
    payload: [],
    end_tail: false,
  }
}

///|
/// 两段字节是否逐字节相同
fn ps_bytes_same(a : BytesView, b : BytesView) -> Bool {
  if a.length() != b.length() {
    return false
  }
  for i, x in a {
    if x != b[i] {
      return false
    }
  }
  true
}

///|
/// stream_id 的流类别（Table 2-22 行 2966–2991）：110x xxxx（0xC0–0xDF）音频 = 1、1110 xxxx（0xE0–0xEF）视频 = 0、
/// 其余（PSM / 私有流 / 填充 / ECM / EMM / 目录 / 扩展 …）= 2；PSM 条目的 stream_type 类别（Table 2-34 经 ts_kind）必须与之一致才报轨
fn ps_sid_class(sid : Int32) -> Int32 {
  if sid >= 0xC0 && sid <= 0xDF {
    1
  } else if sid >= 0xE0 && sid <= 0xEF {
    0
  } else {
    2
  }
}

///|
/// 描述符序列结构合法（2.6 规定 tag 8 + length 8 + 体）：每对恰好落在界内、结尾无残字节；
/// ts_descriptors 碰到越界只 break，不等于合法——PSM 里 program_stream_info 与每条 ES 的 info 都先过这一关
fn ps_descriptors_ok(run : BytesView) -> Bool {
  let n = run.length()
  let mut i = 0
  while i < n {
    if i + 2 > n {
      return false
    }
    let len = run[i + 1].to_int()
    i = i + 2 + len
    if i > n {
      return false
    }
  }
  true
}

///|
/// pack 头（14 字节，Table 2-39；或 12 字节 MPEG-1 形，ISO 11172-1 2.4.4.2）：返回 (0 可用, PsPack) / (1 MPEG-1 形但不合规，_) / (2 坏头， _)。
/// MPEG-2：第 5 字节高 2 位 '01'；marker 1 起算 byte5/7/9 = 0x04、byte10 = 0x01、byte13 低 2 位 '11'
/// （marker 恒 1，4470）；program_mux_rate = byte11<<14 | byte12<<6 | byte13>>2，0 禁用（4471–4472）；stuffing_byte 0xFF 由遍历核（4477）
/// ps_mpg1（MPEG-1 形 12 字节；14:3x 判据澄清的位布局，按授权样片 mpeg2_ac3_ps.mpg 前 12 字节 21 00 01 00 01 A1 9D BD 实证、
/// ISO 11172-1 原文本地没有）：偏移 4 整高半字节须 '0010'；SCR[32..30] + marker（byte4 bit0）、SCR[29..15] + marker（byte6 bit0）、
/// SCR[14..0] + marker（byte8 bit0）；偏移 9 最高位是 marker、随后 22 位 mux_rate = (byte9&0x7F)<<15 | byte10<<7 | byte11>>1（0 不认），
/// 最后仅 bit0 是 marker（bit1 是速率最低位，不是保留位——样片 A1 9D BD 得 1101534，与系统头 rate_bound 同字节）。
/// 任一不合规回 1（旧口径「mpeg1_pack_header」），没有保留位偏差可记
fn ps_pack_header(b : BytesView) -> (Int32, PsPack) {
  let bad = (
    2,
    { mux_rate: 0, stuffing: 0, reserved_ones: false, mpeg1: false, },
  )
  if b.length() < ps_mpeg1_pack_len {
    return bad
  }
  let top = (b[4].to_int() >> 6) & 0x03
  if top == 0 {
    let m1bad = (
      1,
      { mux_rate: 0, stuffing: 0, reserved_ones: false, mpeg1: true, },
    )
    if b[4].to_int() >> 4 != 2 ||
      (b[4].to_int() & 0x01) == 0 ||
      (b[6].to_int() & 0x01) == 0 ||
      (b[8].to_int() & 0x01) == 0 ||
      (b[9].to_int() & 0x80) == 0 ||
      (b[11].to_int() & 0x01) == 0 {
      return m1bad
    }
    let rate = ((b[9].to_int() & 0x7F) << 15) |
      (b[10].to_int() << 7) |
      (b[11].to_int() >> 1)
    if rate == 0 {
      return m1bad
    }
    (0, { mux_rate: rate, stuffing: 0, reserved_ones: true, mpeg1: true, })
  } else {
    if top != 1 {
      return bad
    }
    if b.length() < ps_head_len {
      return bad
    }
    if (b[4].to_int() & 0x04) == 0 ||
      (b[6].to_int() & 0x04) == 0 ||
      (b[8].to_int() & 0x04) == 0 ||
      (b[9].to_int() & 0x01) == 0 ||
      (b[12].to_int() & 0x03) != 0x03 {
      return bad
    }
    let rate = (b[10].to_int() << 14) |
      (b[11].to_int() << 6) |
      (b[12].to_int() >> 2)
    if rate == 0 {
      return bad
    }
    // SCR_ext = (… ) % 300（2-20，行 4208）：9 位字段取值 0..299，300 以上不合规；
    // 位置：第 9 字节（0 起算 8）低 2 位 = ext[8..7]，第 10 字节（0 起算 9）高 7 位 = ext[6..0]
    let scr_ext = ((b[8].to_int() & 0x03) << 7) | (b[9].to_int() >> 1)
    if scr_ext > 299 {
      return bad
    }
    let tail = b[13].to_int()
    (
      0,
      {
        mux_rate: rate,
        stuffing: tail & 0x07,
        reserved_ones: tail >> 3 == 0x1F,
        mpeg1: false,
      },
    )
  }
}

///|
/// 系统头（6 + header_length 字节，Table 2-40）：返回 (0 可用, PsSys) / (2 坏头, _)。
/// marker 三处（第 7 字节 bit7、第 9 字节 bit0、第 11 字节 bit5）必须 1；reserved 7 位应全 1（4619–4620，不是只记偏差）；
/// 条目：stream_id 0xB7 占 6 字节（含 stream_id_extension）、其余 3 字节且首 2 位 '11'、stream_id 须 ≥ 0xBC 或为 0xB8 / 0xB9 / 0xFD（4621–4635）；
/// 条目必须恰好填满 header_length
fn ps_system_header(b : BytesView) -> (Int32, PsSys) {
  let bad = (
    2,
    {
      rate_bound: -1,
      audio_bound: -1,
      video_bound: -1,
      fixed_flag: -1,
      csps_flag: -1,
      audio_lock: -1,
      video_lock: -1,
      reserved_ones: false,
    },
  )
  let total = b.length()
  if total < 12 {
    return bad
  }
  let hl = ps_u16(b, 4)
  if hl < 6 || 6 + hl != total {
    return bad
  }
  if (b[6].to_int() & 0x80) == 0 ||
    (b[8].to_int() & 0x01) == 0 ||
    (b[10].to_int() & 0x20) == 0 {
    return bad
  }
  let mut i = 12
  while i < total {
    let sid = b[i].to_int()
    if sid == 0xB7 {
      if i + 6 > total {
        return bad
      }
      // '11'（bit7–6）+ '000 0000'（bit5–0）+ stream_id_extension 7 位 + '1011 0110' + '11' + scale + size
      if b[i + 1].to_int() >> 6 != 0x03 ||
        (b[i + 1].to_int() & 0x3F) != 0 ||
        b[i + 3].to_int() != 0xB6 ||
        b[i + 4].to_int() >> 6 != 0x03 {
        return bad
      }
      i = i + 6
    } else {
      if i + 3 > total {
        return bad
      }
      if b[i + 1].to_int() >> 6 != 0x03 {
        return bad
      }
      if !(sid >= 0xBC || sid == 0xB8 || sid == 0xB9 || sid == 0xFD) {
        return bad
      }
      i = i + 3
    }
  }
  if i != total {
    return bad
  }
  let f9 = b[9].to_int()
  let f10 = b[10].to_int()
  (
    0,
    {
      rate_bound: ((b[6].to_int() & 0x7F) << 15) |
      (b[7].to_int() << 7) |
      (b[8].to_int() >> 1),
      audio_bound: f9 >> 2,
      video_bound: f10 & 0x1F,
      fixed_flag: (f9 >> 1) & 1,
      csps_flag: f9 & 1,
      audio_lock: (f10 >> 7) & 1,
      video_lock: (f10 >> 6) & 1,
      reserved_ones: (b[11].to_int() & 0x7F) == 0x7F,
    },
  )
}

///|
/// 这个 stream_id 的 PES 包在 PES_packet_length 之后没有可选头（Table 2-21 行 2741–2748 / 2918–2927）：
/// program_stream_map 0xBC、padding_stream 0xBE、private_stream_2 0xBF、ECM 0xF0、EMM 0xF1、DSM-CC 0xF2、H.222.1 type E 0xF8、program_stream_directory 0xFF
fn ps_pes_no_header(sid : Int32) -> Bool {
  sid == 0xBC ||
  sid == 0xBE ||
  sid == 0xBF ||
  sid == 0xF0 ||
  sid == 0xF1 ||
  sid == 0xF2 ||
  sid == 0xF8 ||
  sid == 0xFF
}

///|
/// PES 可选头（`hb` = 6 字节起始 + 3 字节固定头 + PES_header_data_length 个字节，恰 9 + hdl；`sid` = 该包 stream_id）：返回 0 合法 / 1 坏——
/// '10' 固定位、PTS_DTS_flags（'01' 禁用）、头长够不够标志位要求的字段（含扩展段各字段：私有数据 16 / pack_header_field 程序流里禁止 /
/// 序号计数 2 / P-STD 2 含 scale 按流类别 / 扩展 2 的 1 + field_length 且 flag 字节必在、非 0xFD 不得带 stream_id_extension）、
/// PTS / DTS 的 4 位前缀（'0010' / '0011' / '0001'）与 marker 全 1、P-STD '01' 前缀、序号计数两个 marker
/// （Table 2-21 行 2749–2878；'01' 禁用 3040；pack_header_field 3362–3364；P-STD scale 3396–3400；扩展 2 3439–3447）
fn ps_pes_header_ok(hb : BytesView, sid~ : Int32) -> Int32 {
  if hb.length() < 9 {
    return 1
  }
  if (hb[6].to_int() & 0xC0) != 0x80 {
    return 1
  }
  let flags = hb[7].to_int()
  let pdt = (flags >> 6) & 0x03
  if pdt == 1 {
    return 1
  }
  let hdl = hb[8].to_int()
  if hb.length() != 9 + hdl {
    return 1
  }
  let mut need = 0
  if pdt == 2 {
    need = need + 5
  } else if pdt == 3 {
    need = need + 10
  }
  if (flags & 0x20) != 0 {
    need = need + 6
  }
  if (flags & 0x10) != 0 {
    need = need + 3
  }
  if (flags & 0x08) != 0 {
    need = need + 1
  }
  if (flags & 0x04) != 0 {
    need = need + 1
  }
  if (flags & 0x02) != 0 {
    need = need + 2
  }
  if (flags & 0x01) != 0 {
    // 扩展段（Table 2-21 行 2845–2878）：标志字节，然后依次是私有数据 16 字节、pack_header_field（程序流里 shall be 0，3362–3364）、
    // 序号计数 2 字节（两个 marker）、P-STD 2 字节（'01' + scale + 13 位，2.7.7 首 PES 必带）、扩展 2（长度字节 = marker + 7 位，再加 field_length）
    let ext_at = 9 + need
    need = need + 1
    if hdl < need {
      return 1
    }
    let e0 = hb[ext_at].to_int()
    if (e0 & 0x80) != 0 {
      need = need + 16
    }
    if (e0 & 0x40) != 0 {
      return 1
    }
    if (e0 & 0x20) != 0 {
      need = need + 2
      if hdl < need {
        return 1
      }
      // program_packet_sequence_counter：两个字节各以 marker（bit7）打头（行 2860–2864）
      if hb[9 + need - 2].to_int() >> 7 != 1 ||
        hb[9 + need - 1].to_int() >> 7 != 1 {
        return 1
      }
    }
    if (e0 & 0x10) != 0 {
      need = need + 2
      if hdl < need {
        return 1
      }
      if hb[9 + need - 2].to_int() >> 6 != 0x01 {
        return 1
      }
      // P-STD_buffer_scale：音频 stream_id 须 0、视频须 1（3396–3400），其他流不限
      let scale = (hb[9 + need - 2].to_int() >> 5) & 1
      let klass = ps_sid_class(sid)
      if (klass == 1 && scale != 0) || (klass == 0 && scale != 1) {
        return 1
      }
    }
    if (e0 & 0x01) != 0 {
      need = need + 1
      if hdl < need {
        return 1
      }
      let lb = hb[9 + need - 1].to_int()
      if (lb & 0x80) == 0 {
        return 1
      }
      // field_length 含其后的 flag 字节（3439–3442）：长度 0 没有 flag 字节 → 坏
      let field_len = lb & 0x7F
      if field_len < 1 {
        return 1
      }
      need = need + field_len
      if hdl < need {
        return 1
      }
      // stream_id_extension_flag = 0 表示带 stream_id_extension，只在 stream_id 0xFD 时允许（3441–3447）；1 是 reserved 值
      if hb[9 + need - field_len].to_int() >> 7 == 0 && sid != 0xFD {
        return 1
      }
    }
  }
  if hdl < need {
    return 1
  }
  if pdt >= 2 {
    let p0 = hb[9].to_int()
    if p0 >> 4 != (if pdt == 2 { 0x2 } else { 0x3 }) {
      return 1
    }
    if (p0 & 1) == 0 || (hb[11].to_int() & 1) == 0 || (hb[13].to_int() & 1) == 0 {
      return 1
    }
  }
  if pdt == 3 {
    let d0 = hb[14].to_int()
    if d0 >> 4 != 0x1 {
      return 1
    }
    if (d0 & 1) == 0 || (hb[16].to_int() & 1) == 0 || (hb[18].to_int() & 1) == 0 {
      return 1
    }
  }
  0
}

///|
/// 扩展字节（PES_extension_flag 1 时）的 reserved 三位（bit3–1）是否全 1（2.1.64 行 967–969；Table 2-21 行 2850）；
/// 没有扩展段或头本身读不齐 → true。只记偏差不判坏（与 pack 头 reserved 同口径）
fn ps_pes_ext_reserved_ok(hb : BytesView) -> Bool {
  if hb.length() < 9 {
    return true
  }
  let flags = hb[7].to_int()
  if (flags & 0x01) == 0 {
    return true
  }
  let pdt = (flags >> 6) & 0x03
  let mut need = if pdt == 2 { 5 } else if pdt == 3 { 10 } else { 0 }
  if (flags & 0x20) != 0 {
    need = need + 6
  }
  if (flags & 0x10) != 0 {
    need = need + 3
  }
  if (flags & 0x08) != 0 {
    need = need + 1
  }
  if (flags & 0x04) != 0 {
    need = need + 1
  }
  if (flags & 0x02) != 0 {
    need = need + 2
  }
  let at = 9 + need
  if at >= hb.length() {
    return true
  }
  (hb[at].to_int() & 0x0E) == 0x0E
}

///|
/// 在 `pos` 起保证 `need` 字节可用：落在当前窗里就切出来；否则按窗上限（≤ ps_window_cap、≤ 剩余文件、≤ 剩余读量）从 `pos` 重读一窗。
/// 文件不够（声明超文件）记 truncated；触上限记 capped；读空而预算未尽记 truncated、预算尽记 budget_out；短读不拼接。
async fn ps_ensure(
  r : &Reader,
  size : Int64,
  pos : Int64,
  need : Int32,
  win : PsWin,
  layout : PsLayout,
  budget : ProbeBudget,
) -> Bytes raise ReaderError {
  if pos < 0L || pos > size || need <= 0 {
    return b""
  }
  let need64 = need.to_int64()
  let win_len = win.data.length().to_int64()
  if pos >= win.at && pos + need64 <= win.at + win_len {
    let s = (pos - win.at).to_int()
    return win.data[s:s + need].to_owned()
  }
  if pos + need64 > size {
    layout.truncated = true
    return b""
  }
  if layout.reads >= ps_max_reads || layout.bytes >= ps_max_bytes {
    layout.capped = true
    return b""
  }
  let mut want : Int64 = ps_window_cap.to_int64()
  if want > size - pos {
    want = size - pos
  }
  if want > ps_max_bytes - layout.bytes {
    want = ps_max_bytes - layout.bytes
  }
  if want < need64 {
    layout.capped = true
    return b""
  }
  let got = probe_read_window(r, pos, want.to_int(), budget)
  layout.reads = layout.reads + 1
  layout.bytes = layout.bytes + got.length().to_int64()
  if got.length() < need {
    if budget.left > 0L {
      layout.truncated = true
    } else {
      layout.budget_out = true
    }
    return b""
  }
  win.data = got
  win.at = pos
  got[0:need].to_owned()
}

///|
/// 记一条真实出现且头合法的 PES：有生效映射 → 按流 ID 记类型 / 语言 / 注册（多变留给报告判冲突）；
/// 映射里被丢的流 ID（禁用 / 扩展）不计；无映射计 unmapped

///|
/// 1.7：该 stream_id 在「不同流首次出现」里的序号（第 0 条新流 0、第 1 条 1）；没见过 → None。
/// 语义按语料实证（PS / VOB 两份：视频 0xE0 首包 → 0、私有流 0xBD 的 AC-3 → 1）；同一流连续多包不多占序号。
fn ps_first_order(layout : PsLayout, sid : Int32) -> Int32? {
  for i, s in layout.order_sids {
    if s == sid {
      return Some(i.to_int())
    }
  }
  None
}

///|
fn ps_observe(sid : Int32, layout : PsLayout) -> Unit {
  if ps_first_order(layout, sid) is None && layout.order_sids.length() < 64 {
    layout.order_sids.push(sid)
  }
  if layout.has_map {
    if ps_map_dropped(layout.map, sid) {
      return
    }
    let at = ps_map_index(layout.map, sid)
    if at >= 0 {
      let e = layout.map.entries[at]
      // Table 2-22 的流类别须与 Table 2-34 的类型类别相容：音频 ID 配音频类型、视频 ID 配视频类型；
      // 非音视频 ID（私有 / 保留 / ECM …）映到音视频类型、或音视频 ID 映到别的类别 → 不报（宁缺）
      if ps_sid_class(sid) != ts_kind(e.stream_type) {
        layout.class_mismatch = layout.class_mismatch + 1L
        return
      }
      let mut idx = -1
      for i, s in layout.streams {
        if s.id == sid {
          idx = i.to_int()
        }
      }
      if idx < 0 {
        layout.streams.push({
          id: sid,
          types: [],
          pes: 0L,
          language: None,
          registration: None,
          desc_lock: false,
        })
        idx = layout.streams.length() - 1
      }
      let s = layout.streams[idx]
      let mut seen = false
      for t in s.types {
        if t == e.stream_type {
          seen = true
        }
      }
      if !seen {
        s.types.push(e.stream_type)
      }
      // 语言 / 注册：跨版本证据矛盾 → 留空、上锁、计 desc_conflict（不影响类型等其他已证值）
      let (lang, lock1, clash1) = ps_desc_merge(
        s.language,
        e.language,
        s.desc_lock,
      )
      let (reg, lock2, clash2) = ps_desc_merge(
        s.registration,
        e.registration,
        s.desc_lock,
      )
      s.language = lang
      s.registration = reg
      if lock1 || lock2 {
        s.desc_lock = true
      }
      if clash1 || clash2 {
        layout.desc_conflict = layout.desc_conflict + 1L
      }
      s.pes = s.pes + 1L
      return
    }
  }
  layout.unmapped = layout.unmapped + 1L
}

///|
/// 套用一份解析过的 PSM：current_next 1 才生效（4733–4735）；同版不同内容 = 冲突——无法证明哪份有效，作废当前映射、
/// 之后的 PES 不套旧表、冲突前已证的轨保留；与冲突同版的表再来仍不套；换版才恢复（非 +1 mod 32 记 version_gap）
fn ps_apply_psm(p : PsPsmParsed, layout : PsLayout) -> Unit {
  layout.reserved_not_one = layout.reserved_not_one + p.reserved_off.to_int64()
  layout.forbidden = layout.forbidden + p.forbidden.to_int64()
  layout.ext = layout.ext + p.ext.to_int64()
  // 表内同流 ID 两类型（该流已进 dropped）：按冲突计；表内描述符矛盾也计
  layout.psm_conflict = layout.psm_conflict + p.inner_conflict.to_int64()
  layout.desc_conflict = layout.desc_conflict + p.desc_conflict.to_int64()
  if p.status == ps_psm_ok {
    if layout.conflict_version >= 0 && p.map.version == layout.conflict_version {
      // 与冲突同版：两份不同内容里哪份有效仍不可证，不套（未换版仍锁）
      layout.psm_conflict = layout.psm_conflict + 1L
    } else if !layout.has_map {
      // 冲突作废后 / 首张：换版的新表生效，解除同版封锁（版本 5 位按 +1 mod 32 回绕，回绕后的同号是新表）
      // 首张表生效这一刻按该流 ID 的实际 stream_type 决定隔断残头：无表回退只与 0x02 相容，列成别的 / 没列都隔断
      let before = ps_video_sid_state(false, layout.map, layout.video.sid)
      layout.map = p.map
      layout.has_map = true
      layout.conflict_version = -1
      if ps_video_cut_needed(
          before,
          ps_video_sid_state(true, layout.map, layout.video.sid),
        ) {
        ps_video_cut_residual(layout)
      }
    } else if layout.map.version == p.map.version {
      if !ps_map_same(layout.map, p.map) {
        layout.psm_conflict = layout.psm_conflict + 1L
        layout.conflict_version = p.map.version
        // 同版冲突作废 → 映射失效那一刻隔断残头（之后不套旧表、不跨拼）
        ps_video_cut_residual(layout)
        layout.has_map = false
        layout.map = { version: -1, entries: [], dropped: [], }
      }
    } else {
      layout.psm_switches = layout.psm_switches + 1L
      if p.map.version != (layout.map.version + 1) % 32 {
        layout.version_gap = layout.version_gap + 1L
      }
      // 换版 → 比较该流 ID 切换前后的实际 stream_type：撤列 / 被丢 / 作废一律隔断（不等 PES），
      // 类型号不同才隔断（含 01↔10、1B↔24、1B↔02）；同型跨版继续拼
      let before = ps_video_sid_state(true, layout.map, layout.video.sid)
      layout.map = p.map
      layout.conflict_version = -1
      if ps_video_cut_needed(
          before,
          ps_video_sid_state(true, layout.map, layout.video.sid),
        ) {
        ps_video_cut_residual(layout)
      }
    }
  } else if p.status == ps_psm_not_current {
    layout.psm_not_current = layout.psm_not_current + 1L
  } else if p.status == ps_psm_bad_crc {
    layout.bad_crc = layout.bad_crc + 1L
  } else {
    layout.bad_psm = layout.bad_psm + 1L
  }
}

///|
/// ps_mpg1：MPEG-1 形 PES（ISO 11172-1 packet layer；布局按授权样片 mpeg2_ac3_ps.mpg 字节实证 + 14:3x 判据澄清，ISO 原文本地没有、不宣称已核原文）：
/// 样片 E0 首包 31 00 03 7B B1 11 00 03 5F 91 后接序列头、BD 包 21 00 03 77 F1 后接 80 03 00 01 0B 77、无 PTS 的 E0 包首字节 0F 后接 ES 续数据。
/// 6 字节起始之后没有 MPEG-2 固定 3 字节：先有界跳 0xFF stuffing（≤ ps_mpeg1_stuff_max）；可选 STD_buffer 字段 = 首字节高两位 '01' 的 2 字节
/// （不是整字节 0x01）；其后只认 '0010' PTS（5 字节）/ '0011' PTS+DTS（10 字节，DTS 前缀 '0001'，marker 全 1）或完整的 0x0F（无时间戳指示，跳 1 字节）；
/// 无头直接裸负载 / 非法首字节 / 截断 / 头跨声明边界（头后不足 1 字节负载）都是 bad_pes 停走，不当阳性。
/// 没有加扰控制（按未加扰）。无头流（0xBC / 0xBE / 0xBF / 0xF0–0xF2 / 0xF8 / 0xFF）按声明长度跳过——MPEG-1 系统层无 PSM，0xBC 不当 PSM 解析。
/// 负载交给原视频序列头 / 0xBD 子流 AC-3 帧链（仍只凭证据、不借邻包），hdl 等价值 = 实际头长 − 3
/// （使 pay_at = 9 + hdl = 6 + 头长、负载 = len − 3 − hdl = len − 头长）。返回 false = 不合规或读不齐，遍历停走
async fn ps_pes_packet_mpeg1(
  r : &Reader,
  size : Int64,
  pos : Int64,
  sid : Int32,
  len : Int32,
  win : PsWin,
  layout : PsLayout,
  budget : ProbeBudget,
) -> Bool raise ReaderError {
  if ps_pes_no_header(sid) {
    // MPEG-1 系统层无 PSM：0xBC 等无头流只按声明长度跳过，不当 PSM 解析
    return true
  }
  if len < 1 {
    layout.bad_pes = layout.bad_pes + 1L
    return false
  }
  let need = if len < ps_mpeg1_pes_hdr_max {
    6 + len
  } else {
    6 + ps_mpeg1_pes_hdr_max
  }
  let hb = ps_ensure(r, size, pos, need, win, layout, budget)
  if hb.length() < need {
    return false
  }
  let mut extra = 0
  // 先有界跳 0xFF stuffing（≤ ps_mpeg1_stuff_max，14:3x 判据澄清；超出上限或吞尽声明长度 = 不合规）
  while 6 + extra < hb.length() && hb[6 + extra].to_int() == 0xFF {
    extra = extra + 1
  }
  if extra > ps_mpeg1_stuff_max || len < extra + 1 {
    layout.bad_pes = layout.bad_pes + 1L
    return false
  }
  // STD_buffer 字段：首字节高两位 '01'（STD_buffer_scale 1 + STD_buffer_size 13，共 2 字节），不是整字节 0x01；之后至少 1 字节负载
  if hb[6 + extra].to_int() >> 6 == 1 {
    if len < extra + 3 {
      layout.bad_pes = layout.bad_pes + 1L
      return false
    }
    extra = extra + 2
  }
  if 6 + extra >= hb.length() {
    layout.bad_pes = layout.bad_pes + 1L
    return false
  }
  let n0 = hb[6 + extra].to_int()
  let mut pts_at = -1
  match n0 >> 4 {
    2 =>
      if !ps_mpeg1_pts_ok(hb, 6 + extra, pre=2) {
        layout.bad_pes = layout.bad_pes + 1L
        return false
      } else {
        pts_at = 6 + extra
        extra = extra + 5
      }
    3 =>
      if !ps_mpeg1_pts_dts_ok(hb, 6 + extra) {
        layout.bad_pes = layout.bad_pes + 1L
        return false
      } else {
        pts_at = 6 + extra
        extra = extra + 10
      }
    // 无时间戳只认完整 0x0F（'0000 1111'）指示；裸负载 / 其它首字节不合规
    0 =>
      if n0 != 0x0F {
        layout.bad_pes = layout.bad_pes + 1L
        return false
      } else {
        extra = extra + 1
      }
    _ => {
      layout.bad_pes = layout.bad_pes + 1L
      return false
    }
  }
  if len < extra + 1 {
    layout.bad_pes = layout.bad_pes + 1L
    return false
  }
  ps_observe(sid, layout)
  // 载荷事实：帧数据字节 = PES_packet_length − 头长；PTS 原值（有则收）
  ps_payload_add_mpeg1(layout, sid, (len - extra).to_int64(), hb, pts_at)
  // 负载交给原回退链：hdl 等价值 = 实际头长 − 3，使 pay_at = 9 + hdl = 6 + 头长、负载 = len − 3 − hdl = len − 头长；
  // MPEG-1 形没有加扰控制，按未加扰
  // 有 PSM 时只对有效表列成视频的流 ID 喂（ps_video_feed_ok），坏表 / 非当前 / 残头不跨表拼
  if ps_sid_video(sid) && ps_video_feed_ok(layout, sid) {
    ps_video_feed(r, size, pos, sid, len, extra - 3, 0, win, layout, budget)
  }
  if !layout.psm_seen && sid == 0xBD {
    ps_audio_note(layout, pos, len, extra - 3, 0)
  }
  true
}

///|
/// ps_mpg1：MPEG-1 形 PTS 5 字节（p 起）：前缀 `pre`（单独 PTS = '0010'、随 DTS 的 PTS = '0011'）+ 三个 marker（字节 0 / 2 / 4 的 bit0）全 1；越出已读长度 = 不认
fn ps_mpeg1_pts_ok(hb : BytesView, p : Int32, pre~ : Int32) -> Bool {
  if p + 5 > hb.length() {
    return false
  }
  hb[p].to_int() >> 4 == pre &&
  (hb[p].to_int() & 1) == 1 &&
  (hb[p + 2].to_int() & 1) == 1 &&
  (hb[p + 4].to_int() & 1) == 1
}

///|
/// ps_mpg1：MPEG-1 形 PTS+DTS 10 字节（p 起）：PTS 前缀 '0011'、marker 同上；DTS 前缀 '0001' + 三个 marker（字节 5 / 7 / 9 的 bit0）全 1
fn ps_mpeg1_pts_dts_ok(hb : BytesView, p : Int32) -> Bool {
  if p + 10 > hb.length() {
    return false
  }
  ps_mpeg1_pts_ok(hb, p, pre=3) &&
  hb[p + 5].to_int() >> 4 == 1 &&
  (hb[p + 5].to_int() & 1) == 1 &&
  (hb[p + 7].to_int() & 1) == 1 &&
  (hb[p + 9].to_int() & 1) == 1
}

///|
/// 一个 PES 包（起始码 + stream_id + PES_packet_length 已核非 0 且声明不超文件）：
/// 无可选头的流：0xBC 读整表解析 PSM（长度 > 1018 只记坏表、按长度跳过），其余（填充 / private_2 / ECM / EMM / 目录 / DSM-CC / H.222.1 E）按长度跳过不解析；
/// 有可选头的流（MPEG-2 形）：读 3 字节固定头 + 可选头（≤ ps_pes_hdr_cap），核 '10' / 标志 / 时间戳，且声明长度里头之后至少 1 字节载荷；
/// 通过才记流。返回 false = 这个包不合规或读不齐，遍历停走；MPEG-1 形 pack 之下的包走 ps_pes_packet_mpeg1
async fn ps_pes_packet(
  r : &Reader,
  size : Int64,
  pos : Int64,
  sid : Int32,
  len : Int32,
  win : PsWin,
  layout : PsLayout,
  budget : ProbeBudget,
) -> Bool raise ReaderError {
  // ps_mpg1：MPEG-1 形 pack 之下的 PES 没有 MPEG-2 固定 3 字节可选头，另走 packet layer 读法（见 ps_pes_packet_mpeg1）
  if layout.mpeg1_pes {
    return ps_pes_packet_mpeg1(r, size, pos, sid, len, win, layout, budget)
  }
  if ps_pes_no_header(sid) {
    if sid == ps_sid_psm {
      // 只要见过 PSM 包（含坏表 / 迟到），无 PSM 回退就不生效——原有映射优先
      layout.psm_seen = true
      if len > 1018 {
        layout.bad_psm = layout.bad_psm + 1L
        return true
      }
      let pkt = ps_ensure(r, size, pos, 6 + len, win, layout, budget)
      if pkt.length() != 6 + len {
        return false
      }
      ps_apply_psm(ps_psm_parse(pkt), layout)
    }
    return true
  }
  if len < 3 {
    layout.bad_pes = layout.bad_pes + 1L
    return false
  }
  let h9 = ps_ensure(r, size, pos, 9, win, layout, budget)
  if h9.length() < 9 {
    return false
  }
  let hdl = h9[8].to_int()
  // 头之后至少 1 字节载荷（声明长度 = 可选头 + 载荷）
  if len < 3 + hdl + 1 {
    layout.bad_pes = layout.bad_pes + 1L
    return false
  }
  if hdl > ps_pes_hdr_cap - 3 {
    layout.bad_pes = layout.bad_pes + 1L
    return false
  }
  let need = 9 + hdl
  let hb = ps_ensure(r, size, pos, need, win, layout, budget)
  if hb.length() < need {
    return false
  }
  let st = ps_pes_header_ok(hb, sid~)
  if st != 0 {
    layout.bad_pes = layout.bad_pes + 1L
    return false
  }
  // 扩展字节 reserved 三位非全 1：只记偏差
  if !ps_pes_ext_reserved_ok(hb) {
    layout.reserved_not_one = layout.reserved_not_one + 1L
  }
  ps_observe(sid, layout)
  // 载荷事实：帧数据字节 = PES_packet_length − 3 字节固定头 − 可选头；PTS 原值（有则收）
  ps_payload_add(layout, sid, (len - 3 - hdl).to_int64(), hb)
  // 无 PSM 的 MPEG-2 视频回退——只对视频 stream_id、未加扰的 PES 取声明长度内的负载前缀；
  // 有 PSM 时只对有效表列成视频的流 ID 喂（ps_video_feed_ok），坏表 / 非当前 / 残头不跨表拼
  if ps_sid_video(sid) && ps_video_feed_ok(layout, sid) {
    ps_video_feed(
      r,
      size,
      pos,
      sid,
      len,
      hdl,
      (hb[6].to_int() >> 4) & 0x03,
      win,
      layout,
      budget,
    )
  }
  // 无 PSM 的 0xBD 子流 AC-3 帧链——走包时只记位置 / 负载长（不读负载；加扰立刻拒绝），走包结束后再只读前缀与帧头验证
  if !layout.psm_seen && sid == 0xBD {
    ps_audio_note(layout, pos, len, hdl, (hb[6].to_int() >> 4) & 0x03)
  }
  true
}

///|
/// 单遍有界走：pack 头（14 + 填充）→ 可选系统头（按 header_length 有界读、首个之后的与首个逐字节比）→ PES 包按声明长度逐个跳过，
/// 直到下一 pack 起始码 / 终止码 / 文件尾 / 上限。起始码不对、坏头、长度 0、声明超文件即停；不扫载荷、不重扫同步
async fn ps_walk(
  r : &Reader,
  size : Int64,
  head : Bytes,
  layout : PsLayout,
  budget : ProbeBudget,
) -> Unit raise ReaderError {
  let win : PsWin = { data: head, at: 0L, }
  let mut pos : Int64 = 0L
  let mut running = true
  while running {
    if layout.packs >= ps_max_packs {
      layout.capped = true
      break
    }
    let sc = ps_ensure(r, size, pos, 4, win, layout, budget)
    if sc.length() < 4 {
      break
    }
    let code = ps_u32(sc, 0)
    if code == ps_code_end {
      // 读到终止码 = 走包完整结束
      layout.ended_clean = true
      // ps_audio_clock1：终止码之后文件里还有字节（拼接 / 尾数据）→ 记下：轨照出，但 0xBD 帧链只是前缀、不给计时
      if pos + 4L < size {
        layout.end_tail = true
      }
      break
    }
    if code != ps_code_pack {
      layout.bad_pack = layout.bad_pack + 1L
      layout.truncated = true
      break
    }
    let ph = ps_ensure(r, size, pos, ps_head_len, win, layout, budget)
    // ps_mpg1：MPEG-1 形 12 字节就够；MPEG-2 形不足 14 照旧停走不记
    if ph.length() < ps_mpeg1_pack_len {
      break
    }
    if ph[4].to_int() >> 6 != 0 && ph.length() < ps_head_len {
      break
    }
    let (pst, pack) = ps_pack_header(ph)
    if pst == 1 {
      layout.mpeg1 = true
      break
    }
    if pst != 0 {
      layout.bad_pack = layout.bad_pack + 1L
      break
    }
    if !pack.reserved_ones {
      layout.reserved_not_one = layout.reserved_not_one + 1L
    }
    if pack.mux_rate > layout.max_mux_rate {
      layout.max_mux_rate = pack.mux_rate
    }
    // ps_mpg1：MPEG-1 形 pack 固定 12 字节、无 stuffing；其后的 PES 按 MPEG-1 packet layer
    layout.mpeg1_pes = pack.mpeg1
    let total_head = if pack.mpeg1 {
      ps_mpeg1_pack_len
    } else {
      ps_head_len + pack.stuffing
    }
    if pack.stuffing > 0 {
      let st = ps_ensure(r, size, pos, total_head, win, layout, budget)
      if st.length() < total_head {
        break
      }
      let mut ok = true
      for k in ps_head_len..<total_head {
        if st[k].to_int() != 0xFF {
          ok = false
        }
      }
      if !ok {
        layout.bad_pack = layout.bad_pack + 1L
        break
      }
    }
    pos = pos + total_head.to_int64()
    layout.packs = layout.packs + 1L
    // 可选系统头（2.7.8：首个 pack 必有）
    let mut had_sys = false
    let nx = ps_ensure(r, size, pos, 4, win, layout, budget)
    if nx.length() < 4 {
      break
    }
    if ps_u32(nx, 0) == ps_code_sys {
      had_sys = true
      let sh6 = ps_ensure(r, size, pos, 6, win, layout, budget)
      if sh6.length() < 6 {
        break
      }
      let hl = ps_u16(sh6, 4)
      if hl < 6 {
        layout.bad_sys = layout.bad_sys + 1L
        layout.truncated = true
        break
      }
      let total = 6 + hl
      if total > ps_sys_cap {
        // 超出上限：只按声明长度跳过，不读体；声明本身超过文件剩余量 → 同时记 truncated
        // （先核剩余量再跳，不靠下一轮 ps_ensure 的 pos > size 守卫——那个守卫回空不记标志；
        //   恰好到文件尾不算超文件，不误报；零新请求）
        layout.capped = true
        if pos + total.to_int64() > size {
          layout.truncated = true
        }
      } else {
        let sh = ps_ensure(r, size, pos, total, win, layout, budget)
        if sh.length() < total {
          break
        }
        let (sst, sys) = ps_system_header(sh)
        if sst == 0 {
          if !sys.reserved_ones {
            layout.reserved_not_one = layout.reserved_not_one + 1L
          }
          if layout.sys_count == 0L {
            layout.sys = sys
            layout.sys_bytes = sh
            if layout.packs == 1L {
              layout.no_sys_first = false
            }
          } else if !ps_bytes_same(sh, layout.sys_bytes) {
            layout.sys_mismatch = layout.sys_mismatch + 1L
          }
          layout.sys_count = layout.sys_count + 1L
        } else {
          layout.bad_sys = layout.bad_sys + 1L
        }
      }
      pos = pos + total.to_int64()
    }
    if layout.packs == 1L && !had_sys {
      layout.no_sys_first = true
    }
    // PES 包直到下一 pack / 终止码
    let inner = true
    while inner {
      if layout.packets >= ps_max_packets {
        layout.capped = true
        running = false
        break
      }
      let nx2 = ps_ensure(r, size, pos, 4, win, layout, budget)
      if nx2.length() < 4 {
        running = false
        break
      }
      let c2 = ps_u32(nx2, 0)
      if c2 == ps_code_pack || c2 == ps_code_end {
        break
      }
      let p6 = ps_ensure(r, size, pos, 6, win, layout, budget)
      if p6.length() < 6 {
        running = false
        break
      }
      // packet_start_code_prefix 必须是 00 00 01（Table 2-21 行 2738）：不是就停走，不按第 4 字节错位续找
      if p6[0].to_int() != 0 || p6[1].to_int() != 0 || p6[2].to_int() != 1 {
        layout.bad_prefix = layout.bad_prefix + 1L
        running = false
        break
      }
      let sid = p6[3].to_int()
      let len = ps_u16(p6, 4)
      if len == 0 {
        // PS 内 PES_packet_length 必有界（2957–2958）：错长即停，不是截断
        layout.bad_pes = layout.bad_pes + 1L
        running = false
        break
      }
      if pos + 6L + len.to_int64() > size {
        layout.truncated = true
        running = false
        break
      }
      layout.packets = layout.packets + 1L
      if !ps_pes_packet(r, size, pos, sid, len, win, layout, budget) {
        running = false
        break
      }
      pos = pos + 6L + len.to_int64()
    }
  }
  // 没读到终止码但恰好停在文件边界（最后一个包完整、没有多余字节）= 正常结束但无结束码；
  // 与「包体被截断 / 声明越文件」分开——后者在 ps_ensure / 长度核里记 truncated 且 pos < size
  if !layout.ended_clean &&
    pos == size &&
    !(layout.capped || layout.budget_out || layout.mpeg1) &&
    layout.bad_pack == 0L &&
    layout.bad_pes == 0L &&
    layout.bad_prefix == 0L {
    layout.ended_clean = true
  }
  // 走包结束、仍有剩余预算时才按记录位置只读前缀与帧头验证 0xBD 帧链——不经 ps_ensure、不碰 layout 标志，
  // 证据不够只放弃音轨（ps_audio_verify 自己再核一遍走包完整条件）
  ps_audio_verify(r, size, layout, budget)
}

///|
/// 一条流 → 轨：只报音视频（Table 2-34 经 ts_kind / ts_codec，同一张表）；其余类型不报、计 other_type；类型多变不报、计 type_conflict
fn ps_track(s : PsStream, layout : PsLayout) -> Track? {
  if s.types.length() != 1 {
    layout.type_conflict = layout.type_conflict + 1L
    return None
  }
  let st = s.types[0]
  if ts_kind(st) == 2 {
    layout.other_type = layout.other_type + 1L
    return None
  }
  let codec_id = match s.registration {
    Some(reg) => Some("stream_type 0x" + ts_hex2(st) + ", registration " + reg)
    None => Some("stream_type 0x" + ts_hex2(st))
  }
  if ts_kind(st) == 0 {
    // 同号视频实证完整（序列头 + 扩展已得尺寸）时按实证填尺寸——相容类型（声明的编码与实证同为 MPEG-2）保留映射的
    // codec / codec_id / 语言；冲突类型（如 0x1B）不得把 MPEG-2 尺寸套在 H264 标记下：改为实证的 mpeg2video + 实证来源，语言留空；
    // 实证不完整（无头 / 伪头 / 加扰 / 跨不过窗口）→ 纯声明不猜尺寸
    let v = layout.video
    let proven = v.sid == s.id && v.state == 1
    let compatible = ts_codec(st) == ts_codec(0x02)
    let (codec, cid, lang, w, h) = if proven && compatible {
      (ts_codec(st), codec_id, s.language, v.width, v.height)
    } else if proven {
      (
        ts_codec(0x02),
        Some(
          "stream_id 0x" + ts_hex2(s.id) + ", sequence_extension identifier 1",
        ),
        None,
        v.width,
        v.height,
      )
    } else {
      (ts_codec(st), codec_id, s.language, 0, 0)
    }
    Some(
      Track::Video({
        id: s.id,
        codec,
        codec_id: cid,
        title: None,
        language: lang,
        // 载荷事实（ps_payload）：走完整时，时长 = 排序后 PTS 跨度 + 唯一间隔，码率 = 帧数据字节 × 8 ÷ 时长
        duration: ps_payload_duration(layout, s),
        playback_duration: None,
        bitrate: ps_payload_bitrate(layout, s),
        width: w,
        height: h,
        frame_rate: v.frame_rate,
        bit_depth: None,
        chroma_subsampling: None,
        color: None,
        // 静态 HDR：PS 本段不读 SEI 与描述符里的母版信息，留 None 不推断
        static_hdr: None,
        rotation: None,
        interlaced: None,
        // mp4_timing1：0.5 起视频轨多一个可选键；PS 没有采样表 → None
        sampling: ps_payload_sampling(layout, s.id),
        profile: None,
        level: None,
        tier: None,
        created: None,
        modified: None,
        ref_frames: None,
        matrix_default: None,
        alternate_group: None,
        stream_size: None,
        default: None,
        cabac: None,
        forced: None,
        bitrate_mode: None,
        mpeg2_gop_timecode: None,
        mpeg2_first_gop_closed: None,
        vbv_buffer_size: None,
        mpeg2_gop_length: None,
        mpeg2_b_frames: None,
        stored_width: None,
        stored_height: None,
        mxf_wrapping: None,
        first_packet_order: None,
      }),
    )
  } else {
    Some(
      Track::Audio({
        id: s.id,
        codec: ts_codec(st),
        codec_id,
        title: None,
        language: s.language,
        duration: None,
        playback_duration: None,
        bitrate: None,
        channels: None,
        sample_rate: None,
        bit_depth: None,
        // 每声道源采样数：PS 不给（不推）
        samples: None,
        created: None,
        modified: None,
        ac3_acmod: None,
        ac3_lfeon: None,
        ac3_bsid: None,
        mp3_version: None,
        mp3_layer: None,
        aac_profile: None,
        samples_per_frame: None,
        block_align: None,
        default: None,
        alternate_group: None,
        stream_size: None,
        aac_object_type: None,
        sbr: None,
        bitrate_mode: None,
        encoder: None,
        ac3_service_kind: None,
        mxf_wrapping: None,
        first_packet_order: None,
      }),
    )
  }
}

///|
/// 扫描没走干净时的说明（有才记）
fn ps_scan_note(layout : PsLayout) -> String? {
  let parts : Array[String] = []
  // 顺序按原黑盒（ps_limits lim 系统头超限超文件：「capped, truncated」）：
  if layout.capped {
    parts.push("capped")
  }
  if layout.truncated {
    parts.push("truncated")
  }
  if layout.budget_out {
    parts.push("budget_out")
  }
  if layout.mpeg1 {
    parts.push("mpeg1_pack_header")
  }
  if layout.no_sys_first {
    parts.push("no_sys_header_in_first_pack")
  }
  if layout.bad_pack > 0L {
    parts.push("bad_pack " + layout.bad_pack.to_string())
  }
  if layout.bad_sys > 0L {
    parts.push("bad_sys " + layout.bad_sys.to_string())
  }
  if layout.bad_psm > 0L {
    parts.push("bad_psm " + layout.bad_psm.to_string())
  }
  if layout.bad_crc > 0L {
    parts.push("bad_crc " + layout.bad_crc.to_string())
  }
  if layout.bad_pes > 0L {
    parts.push("bad_pes " + layout.bad_pes.to_string())
  }
  if layout.bad_prefix > 0L {
    parts.push("bad_prefix " + layout.bad_prefix.to_string())
  }
  if layout.sys_mismatch > 0L {
    parts.push("sys_mismatch " + layout.sys_mismatch.to_string())
  }
  if layout.reserved_not_one > 0L {
    parts.push("reserved_not_one " + layout.reserved_not_one.to_string())
  }
  if layout.psm_not_current > 0L {
    parts.push("psm_not_current " + layout.psm_not_current.to_string())
  }
  if layout.psm_conflict > 0L {
    parts.push("psm_conflict " + layout.psm_conflict.to_string())
  }
  if layout.psm_switches > 0L {
    parts.push("psm_switches " + layout.psm_switches.to_string())
  }
  if layout.version_gap > 0L {
    parts.push("version_gap " + layout.version_gap.to_string())
  }
  if layout.forbidden > 0L {
    parts.push("forbidden_type " + layout.forbidden.to_string())
  }
  if layout.ext > 0L {
    parts.push("ext_unsupported " + layout.ext.to_string())
  }
  // 两条由 ps_track 按流计（报告里先出轨再写说明）
  if layout.type_conflict > 0L {
    parts.push("type_conflict " + layout.type_conflict.to_string())
  }
  if layout.other_type > 0L {
    parts.push("other_type " + layout.other_type.to_string())
  }
  if layout.class_mismatch > 0L {
    parts.push("class_mismatch " + layout.class_mismatch.to_string())
  }
  if layout.desc_conflict > 0L {
    parts.push("desc_conflict " + layout.desc_conflict.to_string())
  }
  if layout.unmapped > 0L {
    parts.push("unmapped_pes " + layout.unmapped.to_string())
  }
  let mut out : String? = None
  for p in parts {
    out = Some(
      match out {
        Some(o) => o + ", " + p
        None => p
      },
    )
  }
  out
}

///|
/// 各轨源时长里最长的一个（至少一条轨有时长才有）。
fn ps_longest_track_duration(tracks : Array[Track]) -> Duration? {
  let mut best : Duration? = None
  for t in tracks {
    let d = match t {
      Track::Video(v) => v.duration
      Track::Audio(v) => v.duration
      _ => None
    }
    match (d, best) {
      (Some(x), None) => best = Some(x)
      (Some(x), Some(y)) =>
        if x.units * y.timescale > y.units * x.timescale {
          best = Some(x)
        }
      _ => ()
    }
  }
  best
}

///|
/// 报告：轨按首次真实出现的顺序（只音视频、按流 ID 去重）；标签记系统头事实（rate_bound 是上界不是码率）、生效 PSM 版本、
/// 扫描说明；容器时长 = 最长轨的源时长（走完整才有）、码率按文件字节算
fn ps_report(
  container~ : Container,
  file_size~ : Int64,
  layout : PsLayout,
) -> Report {
  let tracks : Array[Track] = []
  let tags : Array[Tag] = []
  if layout.sys_count > 0L {
    let s = layout.sys
    tags.push({
      key: "system_header",
      value: "rate_bound " +
      s.rate_bound.to_string() +
      ", audio_bound " +
      s.audio_bound.to_string() +
      ", video_bound " +
      s.video_bound.to_string() +
      ", fixed_flag " +
      s.fixed_flag.to_string() +
      ", CSPS_flag " +
      s.csps_flag.to_string() +
      ", audio_lock " +
      s.audio_lock.to_string() +
      ", video_lock " +
      s.video_lock.to_string(),
    })
  }
  if layout.has_map {
    tags.push({
      key: "program_stream_map_version",
      value: layout.map.version.to_string(),
    })
  }
  // 先出轨（ps_track 里计 type_conflict / other_type），再写扫描说明
  for s in layout.streams {
    match ps_track(s, layout) {
      Some(t) => tracks.push(t)
      None => ()
    }
  }
  // 无 PSM 的 MPEG-2 视频回退——映射出的轨在前，回退轨只在走包完整且已得尺寸时追加一条
  if ps_video_ready(layout) {
    tracks.push(ps_video_track(layout.video, layout))
  }
  // 迟到表没覆盖这条视频（表后无同号 PES → 没有声明流）→ 前段实证的轨保留；表本身不出轨
  if ps_video_keep(layout) {
    tracks.push(ps_video_track(layout.video, layout))
  }
  // 无 PSM 的 0xBD AC-3 帧链——走包结束后结算（链闭合 + ≥ 2 帧 + 走包完整）才追加一条音轨
  ps_audio_finish(layout)
  if ps_audio_ready(layout) {
    tracks.push(ps_audio_track(layout.audio, layout))
  }
  // 诊断：见过无映射的视频 / 0xBD PES 就记依据或拒绝原因（在扫描说明之前）；见过 PSM（含迟到）就不记——回退本就不生效
  if !layout.psm_seen {
    match ps_video_tag(layout.video) {
      Some(v) => tags.push({ key: "ps_video", value: v, })
      None => ()
    }
    match ps_audio_tag(layout.audio) {
      Some(v) => tags.push({ key: "ps_audio", value: v, })
      None => ()
    }
  }
  match ps_scan_note(layout) {
    Some(note) => tags.push({ key: "ps_scan", value: note, })
    None => ()
  }
  {
    container,
    file_size,
    // 容器时长 = 最长轨的源时长（PS 没有总时长声明；分片文件同一口径）；码率 = 文件字节 × 8 ÷ 时长
    duration: ps_longest_track_duration(tracks),
    bitrate: match ps_longest_track_duration(tracks) {
      None => None
      Some(d) => iso_bitrate_of(file_size, Some(d))
    },
    tags,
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

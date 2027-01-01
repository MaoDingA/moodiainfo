///|
/// TS/M2TS 本质流头：在 PSI 已证归属（PAT → PMT、CRC 过）之后，只从**当前已读整包**里按 PID 收首个可信 PES，
/// 取视频 Annex-B 第一个能解析的 SPS（type 7）与音频 AC-3 两帧同步头互证，给公开报告补可证字段；不加 I/O、不改扫描停止条件、
/// 不读帧数据、不碰 PSI 的计数器与标签。
/// 标准口径（本地原文 h222_201410.txt）：2.4.3.2 传输包（:1976）、2.4.3.3 continuity_counter（:2087，含「至多重复一次」）、
/// 2.4.3.4 适配字段 discontinuity_indicator（:2104）、2.4.3.6 PES packet（:2731）、2.4.3.7 PES_packet_length（:2956–2961：零长度只许 TS 视频）/
/// PES_scrambling_control（与 TS 层加扰独立）/ PTS_DTS 的 marker 位、PES_extension（:2872–2876、:3441：PES_extension_field_length 高位是 marker，
/// 其后一字节最高位是 stream_id_extension_flag，为 0 才是 7 位 stream_id_extension）；
/// AC-3 帧头走既有 ac3_parse_ac3_head（ETSI TS 102 366 4.4.1、表 4.13）。
/// 口径：视频只认 stream_type 0x1B + stream_id 0xE0–0xEF；音频只认 PMT 已判 ac3（0x81 + 注册）的流，stream_id 0xBD（TS，负载直起同步字）
/// 或 0xFD 且扩展段 stream_id_extension_flag=0、ID = 0x71（按两份真实样本的 BDAV 封装钉值；0x71 的含义未核原文，不归给任何标准）；
/// 尺寸 / 位深 / 色度 / 逐行 / 帧率只给 SPS 可证字段（帧率只在 VUI 固定帧率时）；AC-3 要首帧头、帧长、次帧头三者互证（fscod / acmod / LFE 同）
/// 才给采样率 / 声道；其余留空，轨本身照旧。
/// 不可信即丢：transport_error_indicator、TS 层加扰、PES 层加扰、连续计数跳变、同计数不同内容（冲突重复，整负载有界比较）、discontinuity、
/// 非法适配长度、PES 头不合规（可选头长度与标志不符 / PTS·DTS marker 错 / 音频零长度）、映射变化（节目版本 / 流表变了 / 变歧义）→ 本流放弃；
/// 已采信后映射变了 → 撤回已写的字段。
/// 限量：每流最多 ts_es_pes_tries 个 PES 起点、ts_es_buf_cap 字节负载、ts_es_max_packets 个包；总流数 ≤ ts_es_max_streams、
/// 总负载 ≤ ts_es_total_cap；有界 PES 的声明负载 > ts_es_pes_len_max 不碰。PAT / PMT 自己的 PID 不建收集器。
/// ADTS AAC 增量（仅头级采样率与声道）：PMT 里 stream_type 恰 0x0F（Table 2-34 :3902「ISO/IEC 13818-7 Audio with ADTS transport syntax」；
/// 0x11 LATM 不碰）的流，PES 头再核 stream_id ∈ 0xC0–0xDF（:2970–2971 `110x xxxx` 音频）且 PES_packet_length 非零（音频不许无界），
/// 负载起点处用既有 adts_parse_header（ISO/IEC 13818-7）核首帧头 → 首帧完整落在已收负载 → 次帧头（采样率 / 声道配置 / profile / ID 位同，与 probe.mbt 既有链同口径）且次帧也完整
/// → 只报 channel_configuration 对应的声道数（1–6 同值、7 = 8、0 = PCE 在码流里不读 → 不猜）与采样率；时长 / 采样数 / 位深 / 码率不推，
/// CRC 值不校验（结构核）；其余口径（断点 / 加扰 / 连续性 / 映射变化 / 限额）与视频 / AC-3 完全同一套。
/// 槽位：ts_es_max_streams 不改；AAC 与 AVC / AC-3 共用 16 槽，但池满时 AVC / AC-3 可让一条 AAC 收集器出局（先已放弃、再收集中、最后已证并撤回字段；
/// AAC 自己从不挤人）——旧类型优先，缺证宁可 AAC 留空（ts_es_evict_for，ADTS 时名 ts_es_evict_aac）。
/// HEVC 增量（仅画面尺寸 / 位深 / 色度）：PMT 里 stream_type 恰 0x24（Table 2-34 :3941「Rec. ITU-T H.265 | ISO/IEC 23008-2 video stream or an HEVC
/// temporal video sub-bitstream」；0x25 temporal subset :3942–3943 不借用）的流，PES 头与 AVC 同核（stream_id 0xE0–0xEF :2972–2973 含 H.265、无界 PES 许），
/// 负载按 Annex B（:1096「HEVC video stream: … H.265 Annex B」）切 NAL，边界清楚且类型 33 的 SPS 交既有 hevc_parse_sps → 只报显示宽高 / 位深 luma / 色度格式；
/// 同一 PES 里 SPS 事实冲突 → 整流放弃。决定不在首个 SPS 就下：事实暂存到 PES 结束（有界收齐 / 无界下一 PUSI / 真 EOF〔扫描中止不算〕）或缓冲到顶才写回，
/// 两条 SPS 跨 TS 包也能看见冲突（结论不随分包变；不跨 PES 借字节）。到顶（4096）不丢缓冲、由 try 按窗内收尾——同一份 >4096 的 PES 不管
/// 恰在包尾还是包中到顶结论一样（窗口外不作保证）；有界 PES 在下一 PUSI 还欠字节 = 截断，上包半截不写回；下一 PUSI 先给上一 PES 收尾、
/// 写回即停（不把下一 PES 塞进同一槽），第三次尝试已有可信事实时第四个 PUSI 只作结束标志（尝试上限不动）；起始码恰在窗尾时已得事实原样带回。
/// MPEG 音频增量（仅采样率 / 声道数）：PMT 里 stream_type 0x03（ISO/IEC 11172-3）/ 0x04（ISO/IEC 13818-3，:3890–3891）的流，PES 头与 AAC 同核
/// （stream_id 0xC0–0xDF、有界），负载起点连续两个完整帧交既有 mp3_parse_header，版本须与类型对上（0x03 → 1、0x04 → 2；MPEG-2.5 不认），
/// 层 / 采样率 / 声道两帧一致 → 只报采样率与声道数。槽位最低优先：只用剩余槽、从不挤人，旧四类满槽时可让它出局。
/// MPEG-2 视频增量（仅宽高）：PMT 里 stream_type 0x02（:3888，也可能是受限 MPEG-1）的流，PES 头与视频同核，负载起点按结构
/// 核序列头（mpeg12_seq_header_ok）+ 紧随序列扩展（ps_video_parse，identifier 0001）→ 14 位宽高；无扩展 / 扩展错 / 不以序列头起 → 留空。
/// 槽位最低优先：只用剩余槽、从不挤人，旧六类（含 MPEG 音频）满槽时可让它出局（它最先出局，排在 MPEG 音频之前）。
/// 槽位让位总序（以 ts_es_evict_for 的说明为准）：MPEG-2 视频（6）最先出局 → MPEG 音频（4 / 5）→ HEVC（3）→ AAC（2）；
/// AVC / AC-3 可让后四类，AAC / HEVC 只能让自己后面的，MPEG 音频只能让 MPEG-2 视频，MPEG-2 视频自己从不挤人。
/// 共享负载上限不动：16 × 4096 = 65536，单流先封顶时全池最多 65535，总量分支公开路径到不了（已复核）。
/// AVC 色彩增量：首个可信 SPS 的 VUI（avc_parse_sps 已读）→ color：原色 / 传递 / 矩阵 / 范围，与尺寸 / 帧率绑同一条 SPS，
/// 不跨 SPS 补拼；口径同 MP4 / MKV（video_signal_type 写了才报、代码 ≥ 0 原样、2 = 未定义不报）；HEVC / 音频恒 None；映射撤回同步清空。

///|
/// SPS 的 max_num_ref_frames（ue(v)，Int64）→ 公开 Int32：超出 Int32 范围不猜，给 None
fn ts_ref_frames_i32(v : Int64) -> Int32? {
  if v >= 0L && v <= 2147483647L {
    Some(v.to_int())
  } else {
    None
  }
}

///|
/// MPEG 音频每帧采样数（版本 / 层表）→ 公开 Int32（表值都小，必在范围内）
fn mp3_samples_per_frame_i32(version : Int32, layer : Int32) -> Int32? {
  let n = mp3_samples_per_frame(version~, layer~)
  if n > 0L && n <= 2147483647L {
    Some(n.to_int())
  } else {
    None
  }
}

///|

///|
priv struct TsEsFacts {
  width : Int32
  height : Int32
  /// 1.7 透传（缺证 None）：AVC/HEVC 的 SPS 编码尺寸（只在 ≠ 显示尺寸时给）
  stored_width : Int32?
  stored_height : Int32?
  /// -1 = 无；0 单色 / 1 4:2:0 / 2 4:2:2 / 3 4:4:4
  chroma : Int32
  /// -1 = 无
  bit_depth : Int32
  /// Some(false) = frame_mbs_only_flag=1（逐行）；None = 不猜
  progressive : Bool?
  /// 只在 VUI 固定帧率时有
  frame_rate : Rational?
  /// 只在 AVC 首个可信 SPS 的 VUI 写了 video_signal_type 时有（与尺寸 / 帧率绑同一条 SPS）；HEVC / 音频恒 None
  color : ColorInfo?
  /// AC-3 声明码率（两帧互证后的首帧头：帧长 × 8 × 采样率 ÷ 1536；E-AC-3 帧长可变 → None）；其它 None
  ac3_bitrate : Int64?
  /// 1.5 透传（缺证 None）：AC-3 同步帧头 bsmod 的服务类型（CM / ME / … / VO / K）；E-AC-3 / 其它 None
  ac3_service_kind : String?
  /// AC-3 同步帧长（字节）与每帧采样数（6 块 × 256 = 1536）：给整条 PES 链数帧用（ts.mbt）；E-AC-3 / 其它 None
  ac3_frame_len : Int64?
  ac3_samples_per_frame : Int64?
  /// 编码档位规范名：AVC 按 SPS 的 profile_idc / constraint 标志 / level_idc，HEVC 按 general_profile_idc / level / tier；
  /// 与尺寸绑同一条 SPS；音频 / 其它 None
  profile : String?
  level : String?
  tier : String?
  sample_rate : Int32?
  channels : Int32?
  /// 1.1 透传（缺证 None）：AVC SPS 的 max_num_ref_frames
  ref_frames : Int32?
  /// 1.3 透传（缺证 None）：AVC PPS 的 entropy_coding_mode_flag（SPS 之后同一缓冲里首条边界清楚的 PPS；多条不一致 → None）
  cabac : Bool?
  /// 1.1：MPEG-2 序列头两个量化矩阵装载标志都为 0
  matrix_default : Bool?
  /// 1.1：AC-3 / E-AC-3 的 acmod / lfeon / bsid 原值
  ac3_acmod : Int32?
  ac3_lfeon : Bool?
  ac3_bsid : Int32?
  /// 1.1：MPEG 音频帧头 version / layer 原值
  mp3_version : Int32?
  mp3_layer : Int32?
  /// 1.1：ADTS 的 profile 原值
  aac_profile : Int32?
  /// 1.1：每帧采样数（只对帧长恒定的编码）
  samples_per_frame : Int32?
}

///|
/// 一条本质流的收集器：state 0 收集中 / 1 已得 / 2 放弃
priv struct TsEs {
  pid : Int32
  program : Int32
  version : Int32
  /// 0 AVC 视频 / 1 AC-3 音频 / 2 ADTS AAC（stream_type 0x0F）/ 3 HEVC 视频（stream_type 0x24）/
  /// 4 MPEG-1 音频（0x03）/ 5 MPEG-2 音频（0x04）/ 6 MPEG-2 视频（0x02）
  kind : Int32
  mut state : Int32
  mut last_cc : Int32
  /// 上一包的整段负载（≤ 184 字节，有界）：同计数时整段比较
  mut last_pay : Bytes
  /// 上一包的 PUSI（重复包必须同 PUSI）与「这个计数的原样重复已经出现过一次」（h222 2.4.3.3：只许两包、且只有两包）
  mut last_pusi : Bool
  mut dup : Bool
  mut in_pes : Bool
  mut pes_tries : Int32
  mut bounded : Bool
  /// 有界 PES 还应收多少负载
  mut need : Int32
  mut buf : Array[Byte]
  /// 视频：已完整看过的起始码位置（下次从这里扫）
  mut scan : Int32
  mut packets : Int32
  /// HEVC 当前 PES 里已能解析且彼此一致的 SPS 事实（暂存，PES 结束 / 缓冲到顶时才写回；冲突即放弃）
  mut pend : TsEsFacts?
}

///|
let ts_es_max_streams : Int32 = 16

///|
let ts_es_pes_tries : Int32 = 3

///|
let ts_es_buf_cap : Int32 = 4096

///|
let ts_es_total_cap : Int32 = 65536

///|
let ts_es_max_packets : Int32 = 128

///|
let ts_es_pes_len_max : Int32 = 16384

///|
/// M2TS/BDAV 封装里 AC-3 的 PES 扩展 stream_id_extension（真实样本钉值 0x71；含义未核原文）
let ts_es_ext_ac3 : Int32 = 0x71

///|
/// capped 提示边界（被撤回过的不同 PID 个数）。撤回状态按 13 位 PID 固定位图记（见 TsLayout.es_retired），
/// 不再是有界名单：满了也照记；不同 PID 个数 ≥ 这个值后再有新的（第 129 个起）只置 layout.capped（可见提示，不阻断、不伪造读预算耗尽）
let ts_es_retired_cap : Int32 = 128

///|
/// 某基本 PID 在当前映射（PMT 已到的节目）里出现几次：0 = 已撤回 / 1 = 恰一条 / ≥2 = 歧义
fn ts_es_mapped_count(layout : TsLayout, pid : Int32) -> Int32 {
  let mut count = 0
  for p in layout.programs {
    if p.version < 0 {
      continue
    }
    for s in p.streams {
      if s.pid == pid {
        count = count + 1
      }
    }
  }
  count
}

///|
/// 禁采位图里有没有这个 PID（PID 13 位：0..8191，位序 pid>>3 字节的第 pid&7 位）
fn ts_es_retired_has(layout : TsLayout, pid : Int32) -> Bool {
  if pid < 0 || pid > 8191 {
    return false
  }
  ((layout.es_retired[pid >> 3].to_int() >> (pid & 7)) & 1) == 1
}

///|
/// 记入禁采位图（已记过则不重复计数；不同 PID 个数过 ts_es_retired_cap 后再有新的置 capped，仍照记——不靠丢记录 / 挤旧记录 / 无界增表）
fn ts_es_retire(layout : TsLayout, pid : Int32) -> Unit {
  if pid < 0 || pid > 8191 {
    return
  }
  if ts_es_retired_has(layout, pid) {
    return
  }
  if layout.es_retired_n >= ts_es_retired_cap {
    layout.capped = true
  }
  let b = pid >> 3
  layout.es_retired[b] = (layout.es_retired[b].to_int() | (1 << (pid & 7))).to_byte()
  layout.es_retired_n = layout.es_retired_n + 1
}

///|
/// 映射变化本身记撤回——流表换新后，旧表里有、现在已不在任何当前节目里的基本 PID 记入禁采
/// （不看收集器是否还在池里：被让位出槽的 PID 也要记，让位 ≠ 撤回；另一节目仍列着的不记）
fn ts_es_retire_withdrawn(layout : TsLayout, old : Array[TsStream]) -> Unit {
  for s in old {
    // 续列保护中的 PID（同号同 PMT PID、新 PMT 未到）不记撤回
    if ts_es_mapped_count(layout, s.pid) == 0 && !ts_keep_has(layout, s.pid) {
      ts_es_retire(layout, s.pid)
    }
  }
}

///|
fn ts_es_index(layout : TsLayout, pid : Int32) -> Int32 {
  for i, e in layout.es {
    if e.pid == pid {
      return i.to_int()
    }
  }
  -1
}

///|
/// 某基本 PID 对应的 (节目下标, 流下标)：恰在一个已到 PMT 的节目里恰有一条流才算清楚；0 个 / 多个都 -1（歧义不碰）
fn ts_es_locate(layout : TsLayout, pid : Int32) -> (Int32, Int32) {
  let mut found = (-1, -1)
  let mut count = 0
  for i, p in layout.programs {
    if p.version < 0 {
      continue
    }
    for j, s in p.streams {
      if s.pid == pid {
        count = count + 1
        found = (i.to_int(), j.to_int())
      }
    }
  }
  if count == 1 {
    found
  } else {
    (-1, -1)
  }
}

///|
/// 流的类型：0 AVC 视频 / 1 PMT 已判 ac3（0x81+AC-3）或 eac3（0x87+EAC3）的音频 / 2 ADTS AAC（stream_type 0x0F；0x11 LATM 不碰）/ 3 HEVC 视频（stream_type 0x24；
/// 0x25 HEVC temporal subset 不借用）/ 4 MPEG-1 音频（stream_type 0x03，帧头版本须 1）/ 5 MPEG-2 音频（stream_type 0x04，帧头版本须 2；
/// 帧头版本 1 = MPEG-1、2 = MPEG-2）/ 6 MPEG-2 视频（stream_type 0x02，须序列头 + 序列扩展）/ -1 不碰
fn ts_es_kind_of(s : TsStream) -> Int32 {
  if s.stream_type == 0x1B {
    0
  } else if (s.stream_type == 0x81 && s.ac3) ||
    (s.stream_type == 0x87 && s.eac3) {
    1
  } else if s.stream_type == 0x0F {
    2
  } else if s.stream_type == 0x24 {
    3
  } else if s.stream_type == 0x03 {
    4
  } else if s.stream_type == 0x04 {
    5
  } else if s.stream_type == 0x02 {
    6
  } else {
    -1
  }
}

///|
/// SPS 的 chroma_format_idc（avc_parse_sps 口径）→ 公开色度采样；其它 / 没有留空
fn ts_es_chroma(c : Int32) -> ChromaFormat? {
  match c {
    0 => Some(ChromaFormat::Monochrome)
    1 => Some(ChromaFormat::Yuv420)
    2 => Some(ChromaFormat::Yuv422)
    3 => Some(ChromaFormat::Yuv444)
    _ => None
  }
}

///|
/// 槽位让位（不改 ts_es_max_streams）：池满时要建收集器的流按优先级让别的收集器出局——
///   · 最先让 MPEG-2 视频（kind 6，最低优先；纠错：原来它排在 MPEG 音频之后，
///     一条 MPEG-2 视频与一条有证 MPEG 音频并存时，旧类入场会错撤旧音频）；
///   · AVC / AC-3（kind 0 / 1）：MPEG-2 视频 → MPEG 音频（kind 4 / 5）→ HEVC（kind 3）→ AAC（kind 2）；
///     每个类型内先已放弃（state 2，没写过字段、无需撤回）→ 再收集中（state 0）→ 最后已证（state 1，撤回它写的字段，不留过期数据）；
///     同类取最早一条；
///   · AAC（kind 2）：只能让 MPEG-2 视频 / MPEG 音频 / HEVC 出局（AAC 已可得的结果不因新增类型变差）；
///   · HEVC（kind 3）：只能让 MPEG-2 视频 / MPEG 音频出局（HEVC 到顶不丢缓冲的口径下已可得的结果不退化）；
///   · MPEG 音频（kind 4 / 5）：只能让 MPEG-2 视频出局；
///   · MPEG-2 视频（kind 6）：只用剩余槽，从不挤人（池满 → -1，宁留空）。
/// 撤回只清这条流自己：按 ts_es_locate 定位到节目 / 流下标；定位不到（此刻已歧义）才按 PID 清（与 ts_es_sweep 同口径）。
/// 映射变化时的撤回能力（ts_es_sweep / ts_es_valid）不受影响。
fn ts_es_evict_for(layout : TsLayout, want : Int32) -> Bool {
  let kinds : Array[Int32] = if want == 2 {
    [6, 4, 5, 3]
  } else if want == 3 {
    [6, 4, 5]
  } else if want == 4 || want == 5 {
    [6]
  } else {
    [6, 4, 5, 3, 2]
  }
  if want >= 6 {
    return false
  }
  let prefs : Array[Int32] = [2, 0, 1]
  let mut pick = -1
  let mut k = 0
  while k < kinds.length() && pick < 0 {
    let mut p = 0
    while p < prefs.length() && pick < 0 {
      let mut i = 0
      while i < layout.es.length() {
        let e = layout.es[i]
        if e.kind == kinds[k] && e.state == prefs[p] {
          pick = i
          break
        }
        i = i + 1
      }
      p = p + 1
    }
    k = k + 1
  }
  if pick < 0 {
    return false
  }
  let victim = layout.es[pick]
  if victim.state == 1 {
    let (pi, si) = ts_es_locate(layout, victim.pid)
    if pi >= 0 {
      layout.programs[pi].streams[si].es = None
    } else {
      ts_es_revoke(layout, victim.pid)
    }
  }
  victim.state = 2
  victim.buf = []
  ignore(layout.es.remove(pick))
  true
}

///|
/// 给一条已证归属的基本流建收集器；PAT / PMT 自己的 PID、映射歧义、不是目标类型、流数封顶 → -1
/// （池满时按 ts_es_evict_for 的总序让位：MPEG-2 视频 → MPEG 音频 → HEVC → AAC；MPEG-2 视频自己从不挤人）
fn ts_es_create(layout : TsLayout, pid : Int32) -> Int32 {
  if pid == ts_pid_pat || ts_pmt_program_index(layout, pid) >= 0 {
    return -1
  }
  // 被撤回过、已让出槽位的 PID 不再重建收集器（禁采；回收不重置它的累计预算）
  if ts_es_retired_has(layout, pid) {
    return -1
  }
  let (pi, si) = ts_es_locate(layout, pid)
  if pi < 0 {
    return -1
  }
  let kind = ts_es_kind_of(layout.programs[pi].streams[si])
  if kind < 0 {
    return -1
  }
  if layout.es.length() >= ts_es_max_streams {
    // 旧类型优先——池满时按优先级让位；MPEG-2 视频自己要让就 -1（只用剩余槽），MPEG 音频只能让 MPEG-2 视频
    if kind == 6 || !ts_es_evict_for(layout, kind) {
      return -1
    }
  }
  layout.es.push({
    pid,
    program: layout.programs[pi].number,
    version: layout.programs[pi].version,
    kind,
    state: 0,
    last_cc: -1,
    last_pay: b"",
    last_pusi: false,
    dup: false,
    in_pes: false,
    pes_tries: 0,
    bounded: false,
    need: -1,
    buf: [],
    scan: 0,
    packets: 0,
    pend: None,
  })
  (layout.es.length() - 1).to_int()
}

///|
/// 映射没变：节目还在、版本同、流表里仍有同类型的这条流
fn ts_es_valid(layout : TsLayout, e : TsEs) -> Bool {
  let (pi, si) = ts_es_locate(layout, e.pid)
  if pi < 0 {
    return false
  }
  let p = layout.programs[pi]
  if p.number != e.program || p.version != e.version {
    return false
  }
  ts_es_kind_of(p.streams[si]) == e.kind
}

///|
/// 撤回：映射变了 / 变歧义后，这个 PID 在所有节目流表里已写的本质流头都清掉
fn ts_es_revoke(layout : TsLayout, pid : Int32) -> Unit {
  for p in layout.programs {
    for s in p.streams {
      if s.pid == pid {
        s.es = None
      }
    }
  }
}

///|
/// PTS / DTS 5 字节（2.4.3.7）：首字节高 4 位是前缀（PTS '0010'/'0011'，DTS '0001'），三个 marker 位（字节 0 / 2 / 4 的最低位）都得是 1
fn ts_es_ts_ok(pay : BytesView, at~ : Int32, prefix~ : Int32) -> Bool {
  if at + 5 > pay.length() {
    return false
  }
  ((pay[at].to_int() >> 4) & 0x0F) == prefix &&
  (pay[at].to_int() & 0x01) != 0 &&
  (pay[at + 2].to_int() & 0x01) != 0 &&
  (pay[at + 4].to_int() & 0x01) != 0
}

///|
priv struct TsEsExt {
  /// 有 PES_extension_flag_2 段
  present : Bool
  /// stream_id_extension_flag（1 = 后 7 位不是 ID）
  flag : Int32
  id : Int32
}

///|
/// PES 头（2.4.3.6 / 2.4.3.7）：返回 (负载起点, 有界?, 应收负载字节数)；不合规 None。
/// 三种 sid 都核：起始码、'10'、PES 层加扰为 0、PTS_DTS 标志与 marker、可选头按标志顺序计长且总长恰等于 PES_header_data_length、
/// PES_extension（private 16 / pack 1+n / sequence 2 / PSTD 2 / flag_2：len 高位 marker + stream_id_extension_flag + 7 位 ID）。
/// kind 0 视频：stream_id 0xE0–0xEF；kind 1 音频：0xBD（直起）或 0xFD 且扩展 flag_2 存在、extension_flag=0、ID = 0x71；
/// kind 2 ADTS AAC：stream_id 0xC0–0xDF（:2970–2971 `110x xxxx` 音频）。
/// PES_packet_length：零长度只许视频（TS 口径）；音频必须 > 0 且声明负载 ≤ ts_es_pes_len_max。
fn ts_es_pes_header(pay : BytesView, kind : Int32) -> (Int32, Bool, Int32)? {
  if pay.length() < 9 {
    return None
  }
  if pay[0].to_int() != 0 || pay[1].to_int() != 0 || pay[2].to_int() != 1 {
    return None
  }
  if (pay[6].to_int() & 0xC0) != 0x80 {
    return None
  }
  let sid = pay[3].to_int()
  let len_field = (pay[4].to_int() << 8) | pay[5].to_int()
  let flags = pay[7].to_int()
  let hdl = pay[8].to_int()
  let total = 9 + hdl
  if total > pay.length() {
    return None
  }
  // PES 层加扰（PES_scrambling_control：2.4.3.7，在 pay[6] 的 bit 5–4；pay[7] 的那两位是 ESCR_flag / ES_rate_flag）——非 0 不认，与 TS 层加扰独立
  // （勘误：初版错看 pay[7] & 0x30，把带 ESCR / ES_rate 的头当加扰、放过真加扰）
  if (pay[6].to_int() & 0x30) != 0 {
    return None
  }
  let mut p = 9
  let pdt = (flags >> 6) & 0x03
  if pdt == 2 {
    if !ts_es_ts_ok(pay, at=p, prefix=0x2) {
      return None
    }
    p = p + 5
  } else if pdt == 3 {
    if !ts_es_ts_ok(pay, at=p, prefix=0x3) ||
      !ts_es_ts_ok(pay, at=p + 5, prefix=0x1) {
      return None
    }
    p = p + 10
  } else if pdt == 1 {
    return None
  }
  if (flags & 0x20) != 0 {
    p = p + 6
  }
  if (flags & 0x10) != 0 {
    p = p + 3
  }
  if (flags & 0x08) != 0 {
    p = p + 1
  }
  if (flags & 0x04) != 0 {
    p = p + 1
  }
  if (flags & 0x02) != 0 {
    p = p + 2
  }
  if p > total {
    return None
  }
  let mut ext : TsEsExt = { present: false, flag: -1, id: -1, }
  if (flags & 0x01) != 0 {
    if p >= total {
      return None
    }
    let f2 = pay[p].to_int()
    p = p + 1
    if (f2 & 0x80) != 0 {
      p = p + 16
    }
    if (f2 & 0x40) != 0 {
      if p >= total {
        return None
      }
      p = p + 1 + pay[p].to_int()
    }
    if (f2 & 0x20) != 0 {
      p = p + 2
    }
    if (f2 & 0x10) != 0 {
      p = p + 2
    }
    if (f2 & 0x01) != 0 {
      if p + 2 > total {
        return None
      }
      let l2 = pay[p].to_int()
      if (l2 & 0x80) == 0 {
        return None
      }
      let n = l2 & 0x7F
      p = p + 1
      if n < 1 || p + n > total {
        return None
      }
      ext = {
        present: true,
        flag: pay[p].to_int() >> 7,
        id: pay[p].to_int() & 0x7F,
      }
      p = p + n
    }
  }
  if p != total {
    return None
  }
  if kind == 0 || kind == 3 || kind == 6 {
    // AVC / HEVC / MPEG-2 视频：stream_id 0xE0–0xEF（h222 :2972–2973 `1110 xxxx`，含 H.262 / H.265）
    if sid < 0xE0 || sid > 0xEF {
      return None
    }
  } else if kind == 2 || kind == 4 || kind == 5 {
    // ADTS AAC / MPEG 音频只认音频 stream_id 0xC0–0xDF（h222 :2970–2971 `110x xxxx`，含 ISO/IEC 11172-3 / 13818-3）；0xBD / 0xFD 私有流不借用
    if sid < 0xC0 || sid > 0xDF {
      return None
    }
  } else if sid == 0xBD {
    ()
  } else if sid == 0xFD {
    if !ext.present || ext.flag != 0 || ext.id != ts_es_ext_ac3 {
      return None
    }
  } else {
    return None
  }
  let need = if len_field == 0 {
    if kind != 0 && kind != 3 && kind != 6 {
      return None
    }
    -1
  } else {
    let n = len_field - 3 - hdl
    if n <= 0 || n > ts_es_pes_len_max {
      return None
    }
    n
  }
  Some((total, len_field != 0, need))
}

///|
/// 总占用（所有收集器负载之和）
fn ts_es_total(layout : TsLayout) -> Int32 {
  let mut n = 0
  for e in layout.es {
    n = n + e.buf.length()
  }
  n
}

///|
/// 往当前 PES 的负载里补字节：有界 PES 只收 need；单流 / 总量封顶；封顶时仍未得出 → 放弃
/// （总量上限 ts_es_total_cap = 16 × ts_es_buf_cap = 65536：单流先在 4096 封顶，当前流还在收时全池最多 15 × 4096 + 4095 = 65535，
///   所以总量分支在公开路径上到不了——保留既有双上限原样，已复核）。
/// AVC 单流到顶时先把窗内已完整闭合的 SPS 收掉再放弃（见函数内注释）；HEVC 到顶由紧随的 ts_es_try 按窗内收尾
fn ts_es_append(
  layout : TsLayout,
  e : TsEs,
  pay : BytesView,
  from~ : Int32,
) -> Unit {
  let mut i = from
  while i < pay.length() {
    if e.bounded && e.need <= 0 {
      return
    }
    if e.buf.length() >= ts_es_buf_cap || ts_es_total(layout) >= ts_es_total_cap {
      // HEVC 到顶不在这里丢——窗口里已看得见的 SPS 事实由紧随的 ts_es_try 按窗内收尾（同一份 PES 不管
      // 是恰在包尾到顶还是包中到顶，结论一样；窗口外不作保证）。其余类型照旧：到顶仍未得出 → 放弃
      if e.kind == 3 {
        return
      }
      // AVC 单流到顶、而且是在包中到顶（紧随的 ts_es_try 走不到）时，先把窗内已经完整闭合的可信 SPS 收掉——
      // 复用 ts_es_try 的「下一起始码已出现才交给 avc_parse_sps」判断，不借窗外字节（缓冲只有 ≤ 4096）、不动上限；
      // 没有才放弃。同一份 PES 恰在包尾到顶（ts_es_try 会跑）与包中到顶结论一致，与分包切点无关
      if e.kind == 0 && e.buf.length() >= ts_es_buf_cap {
        ts_es_try(layout, e)
        if e.state != 0 {
          // 已得（finish 已清缓冲）或放弃：缓冲都不再占池
          e.buf = []
          return
        }
      }
      e.state = 2
      e.buf = []
      return
    }
    e.buf.push(pay[i])
    if e.bounded {
      e.need = e.need - 1
    }
    i = i + 1
  }
}

///|
/// 丢弃当前 PES：等下一个负载起始（HEVC 暂存的事实一并丢：断点 / 加扰 / 冲突之后的 PES 不可信）
fn ts_es_drop_pes(e : TsEs) -> Unit {
  e.in_pes = false
  e.buf = []
  e.scan = 0
  e.pend = None
}

///|
/// HEVC 当前 PES 收尾：暂存了彼此一致的 SPS 事实 → 写回（结束 / 下一 PUSI / 缓冲到顶 / EOF 都在此收）；
/// 没暂存 → 什么都不写。调用方随后按需 drop_pes。
fn ts_es_hevc_settle(layout : TsLayout, e : TsEs) -> Unit {
  if e.state != 0 {
    return
  }
  match e.pend {
    Some(f) => {
      e.pend = None
      ts_es_finish(layout, e, f)
    }
    None => ()
  }
}

///|
/// PES 结束（有界收齐 / 无界遇下一 PUSI）：HEVC 先收尾，仍没收尾就丢弃等下一个。
/// 有界 PES 在下一 PUSI 到来时还欠字节 = 声明长度没到就断了（截断），上包半截不写回——只丢不收尾
fn ts_es_end_pes(layout : TsLayout, e : TsEs) -> Unit {
  if e.kind == 3 && e.state == 0 && e.in_pes && (!e.bounded || e.need <= 0) {
    ts_es_hevc_settle(layout, e)
  }
  if e.state == 0 {
    ts_es_drop_pes(e)
  }
}

///|
/// 文件尾：只在扫描真走到 EOF（layout.eof_seen：ts_walk 到尾 / 尾字节 / PSI 已齐但窗尾就是文件尾）时——
/// PSI 已齐只看前缀、短读、坏同步、触上限都是中止，不完整输入不当 PES 结束。无界视频 PES 没有「下一 PUSI」时到此结束——HEVC 暂存了 SPS 事实就写回；
/// 有界 PES 在 EOF 还没收齐（声明负载越过文件尾 = 截断）不写（看不见的尾部可能藏着冲突 SPS，缺证留空）。只收 kind 3，别的类型不受影响
fn ts_es_eof(layout : TsLayout) -> Unit {
  if !layout.eof_seen {
    return
  }
  for e in layout.es {
    if e.kind == 3 && e.state == 0 && e.in_pes && (!e.bounded || e.need <= 0) {
      ts_es_hevc_settle(layout, e)
    }
  }
}

///|
/// 丢弃并失步：连续计数要等下一个负载起始重新起算
fn ts_es_break(e : TsEs) -> Unit {
  ts_es_drop_pes(e)
  e.last_cc = -1
}

///|
/// 两段负载整段相等（有界：都 ≤ 184 字节）
fn ts_es_same_pay(a : Bytes, b : BytesView) -> Bool {
  if a.length() != b.length() {
    return false
  }
  for i in 0..<a.length() {
    if a[i] != b[i] {
      return false
    }
  }
  true
}

///|
/// 负载数组里的 00 00 01（Annex-B 起始码）位置：从 from 起找，找不到 -1
fn ts_es_start_code(buf : Array[Byte], from~ : Int32) -> Int32 {
  let n = buf.length()
  let mut k = from
  while k + 3 <= n {
    if buf[k].to_int() == 0 &&
      buf[k + 1].to_int() == 0 &&
      buf[k + 2].to_int() == 1 {
      return k
    }
    k = k + 1
  }
  -1
}

///|
/// AVC 首个可信 SPS 的 VUI 色彩装成公开 `ColorInfo`（与 MP4 iso_colour_info / MKV mkv_colour_info 同口径）：
/// VUI 写了 video_signal_type（full_range 为 Some）才报；三个 H.273 代码 ≥ 0 原样（0 是合法码：矩阵 0 = Identity；保留码不判），
/// -1（没写 colour_description）/ -2（规范值 2 = 未定义）→ None；四项都没有 → 整个 None。不凭尺寸 / 位深猜 HDR。
fn ts_es_avc_color(a : AvcInfo) -> ColorInfo? {
  guard a.full_range is Some(_) else { return None }
  let primaries = if a.primaries >= 0 { Some(a.primaries) } else { None }
  let transfer = if a.transfer >= 0 { Some(a.transfer) } else { None }
  let matrix = if a.matrix >= 0 { Some(a.matrix) } else { None }
  Some({ primaries, transfer, matrix, full_range: a.full_range, })
}

///|
/// 1.3：SPS 之后（from 起）同一缓冲里找 PPS（类型 8、后面已出现下一起始码 = 边界清楚）：首条可解的 entropy_coding_mode_flag，
/// 其后再有可解 PPS 且不一致 → None（与 avcC 多条 PPS 冲突同口径）；没有 / 都解不出 → None。有界：只扫当前缓冲。
fn ts_es_find_pps_cabac(buf : Array[Byte], from~ : Int32) -> Bool? {
  let n = buf.length()
  let mut k = ts_es_start_code(buf, from~)
  let mut got : Bool? = None
  while k >= 0 {
    let start = k + 3
    if start >= n {
      return got
    }
    let ntype = buf[start].to_int() & 0x1F
    let mut j = start + 1
    let mut end = -1
    while j + 3 <= n {
      if buf[j].to_int() == 0 &&
        buf[j + 1].to_int() == 0 &&
        buf[j + 2].to_int() == 1 {
        end = j
        if end > start && buf[end - 1].to_int() == 0 {
          end = end - 1
        }
        break
      }
      j = j + 1
    }
    if end < 0 {
      // 下一个起始码还没来：这条 PPS 边界不清楚，不读；已得的 got 原样带回
      return got
    }
    if ntype == 8 && end > start {
      match avc_parse_pps_cabac(Bytes::from_array(buf[start:end].to_owned())) {
        Some(c) =>
          match got {
            None => got = Some(c)
            Some(prev) => if prev != c { return None }
          }
        None => ()
      }
    }
    k = ts_es_start_code(buf, from=j)
  }
  got
}

///|
/// 视频负载里找第一个能解析的完整 SPS：起始码切 NAL，type 7 且后面已出现下一起始码（NAL 边界清楚）才交给 avc_parse_sps；
/// 解析不出（伪起始 / 坏 SPS）就跳过继续找；找不到返回 None（scan 推进到最后一个已看完边界的起始码处）
fn ts_es_find_sps(e : TsEs) -> TsEsFacts? {
  let buf = e.buf
  let n = buf.length()
  let mut k = ts_es_start_code(buf, from=e.scan)
  while k >= 0 {
    let start = k + 3
    if start >= n {
      return None
    }
    let ntype = buf[start].to_int() & 0x1F
    let mut j = start + 1
    let mut end = -1
    while j + 3 <= n {
      if buf[j].to_int() == 0 &&
        buf[j + 1].to_int() == 0 &&
        buf[j + 2].to_int() == 1 {
        end = j
        if end > start && buf[end - 1].to_int() == 0 {
          end = end - 1
        }
        break
      }
      j = j + 1
    }
    if end < 0 {
      // 下一个起始码还没来：这个 NAL 的边界不清楚，留着下次再看
      return None
    }
    e.scan = j
    if ntype == 7 && end > start {
      let nal = Bytes::from_array(buf[start:end].to_owned())
      // 1.3：SPS 之后同一缓冲里的首条 PPS（类型 8、边界清楚）→ entropy_coding_mode_flag；多条不一致 → None；没扫到 → None
      let pps_cabac = ts_es_find_pps_cabac(buf, from=j)
      match avc_parse_sps(nal) {
        Some(info) =>
          return Some({
            width: info.width,
            height: info.height,
            stored_width: vc_stored_dims(
              info.stored_width,
              info.stored_height,
              info.width,
              info.height,
            ).0,
            stored_height: vc_stored_dims(
              info.stored_width,
              info.stored_height,
              info.width,
              info.height,
            ).1,
            chroma: info.chroma,
            bit_depth: info.bit_depth,
            progressive: match info.frame_only {
              Some(true) => Some(false)
              _ => None
            },
            frame_rate: info.frame_rate,
            // 色彩与上面这些绑同一条 SPS（VUI 已由 avc_parse_sps 读完）
            color: ts_es_avc_color(info),
            ac3_bitrate: None,
            ac3_frame_len: None,
            ac3_samples_per_frame: None,
            profile: avc_profile_name(info.profile_idc, info.constraint_flags),
            level: avc_level_name(info.level_idc, info.constraint_flags),
            tier: None,
            sample_rate: None,
            channels: None,
            ref_frames: ts_ref_frames_i32(info.ref_frames),
            cabac: pps_cabac,
            matrix_default: None,
            ac3_acmod: None,
            ac3_service_kind: None,
            ac3_lfeon: None,
            ac3_bsid: None,
            mp3_version: None,
            mp3_layer: None,
            aac_profile: None,
            samples_per_frame: None,
          })
        None => ()
      }
    }
    k = ts_es_start_code(buf, from=j)
  }
  if k < 0 {
    e.scan = if n < 3 { 0 } else { n - 2 }
  }
  None
}

///|
/// HEVC 负载：与 AVC 同一套 Annex-B 走法——起始码切 NAL（3 / 4 字节都认，复用 ts_es_start_code）、后一起始码已到才算边界清楚、
/// 边界前一个 0 属于起始码；类型 33（SPS：首字节 >> 1 & 0x3F）的 NAL 交既有 hevc_parse_sps（它自核 forbidden 0 / 层 0 / temporal_id_plus1 = 1 /
/// 防竞争字节 / 字段范围，并给显示尺寸〔减 conformance window〕、位深 luma、色度格式）。坏头 / 截断 / 错层 / 错时域标记 / 伪起始码 → 跳过继续找。
/// 返回 (已能解析且彼此一致的 SPS 事实, 有冲突)：同一缓冲里两条 SPS 事实不同 → 冲突 = true（调用方整流放弃）；一条都没解析出来 → (None, false)（继续收）。
/// 不按 profile 猜颜色 / HDR，不给帧率 / 隔行 / 时长。每次 try 从头扫整段缓冲（≤ ts_es_buf_cap，有界）。
fn ts_es_find_hevc_sps(e : TsEs) -> (TsEsFacts?, Bool) {
  let buf = e.buf
  let n = buf.length()
  let mut k = ts_es_start_code(buf, from=0)
  let mut got : TsEsFacts? = None
  while k >= 0 {
    let start = k + 3
    if start >= n {
      // 起始码恰在窗尾、后面没有字节：这个 NAL 看不见，但前面已得的 got 要原样带回（已复核）
      return (got, false)
    }
    // 4 字节起始码：起始码前一个 0 不属于 NAL（start 已在 00 00 01 之后，正确）
    let ntype = (buf[start].to_int() >> 1) & 0x3F
    let mut j = start + 1
    let mut end = -1
    while j + 3 <= n {
      if buf[j].to_int() == 0 &&
        buf[j + 1].to_int() == 0 &&
        buf[j + 2].to_int() == 1 {
        end = j
        if end > start && buf[end - 1].to_int() == 0 {
          end = end - 1
        }
        break
      }
      j = j + 1
    }
    if end < 0 {
      // 下一个起始码还没来：这个 NAL 的边界不清楚 → 到此为止
      return (got, false)
    }
    if ntype == 33 && end > start {
      let nal = Bytes::from_array(buf[start:end].to_owned())
      match hevc_parse_sps(nal) {
        Some(s) => {
          let f : TsEsFacts = {
            width: s.width,
            height: s.height,
            stored_width: vc_stored_dims(
              s.coded_width,
              s.coded_height,
              s.width,
              s.height,
            ).0,
            stored_height: vc_stored_dims(
              s.coded_width,
              s.coded_height,
              s.width,
              s.height,
            ).1,
            chroma: s.chroma,
            bit_depth: s.bit_depth_luma,
            // VUI 的 field_seq_flag = 0 是「编码图像为帧」→ 逐行（ISO/IEC 23008-2 7.3.4.1）
            progressive: if s.field_seq is Some(false) {
              Some(false)
            } else {
              None
            },
            frame_rate: None,
            color: match s.vui {
              None => None
              Some(v) =>
                Some({
                  primaries: if v.primaries >= 0 {
                    Some(v.primaries)
                  } else {
                    None
                  },
                  transfer: if v.transfer >= 0 {
                    Some(v.transfer)
                  } else {
                    None
                  },
                  matrix: if v.matrix >= 0 {
                    Some(v.matrix)
                  } else {
                    None
                  },
                  full_range: Some(v.full_range),
                })
            },
            ac3_bitrate: None,
            ac3_frame_len: None,
            ac3_samples_per_frame: None,
            profile: hevc_profile_name(s.profile_idc, s.compat_rext),
            level: hevc_level_name(s.level_idc),
            tier: Some(hevc_tier_name(s.tier)),
            sample_rate: None,
            channels: None,
            ref_frames: None,
            matrix_default: None,
            ac3_acmod: None,
            ac3_service_kind: None,
            ac3_lfeon: None,
            ac3_bsid: None,
            mp3_version: None,
            mp3_layer: None,
            aac_profile: None,
            samples_per_frame: None,
            cabac: None,
          }
          match got {
            None => got = Some(f)
            Some(g) =>
              if g.width != f.width ||
                g.height != f.height ||
                g.chroma != f.chroma ||
                g.bit_depth != f.bit_depth ||
                g.profile != f.profile ||
                g.level != f.level ||
                g.tier != f.tier {
                return (None, true)
              }
          }
        }
        None => ()
      }
    }
    k = ts_es_start_code(buf, from=j)
  }
  (got, false)
}

///|
/// 负载 `at` 处的一个同步帧头（只看帧头、不要求整帧在缓冲内）：E-AC-3 独立子流头 16 字节（ac3_parse_eac3_sub；
/// strmtyp 0 / substreamid 0；帧长 = (frmsiz + 1) × 2；带依赖子流的帧这里不展开——下一帧头落在依赖子流上会被互证拒绝），
/// 否则按 AC-3 头 8 字节（ac3_parse_ac3_head，查表帧长）。返回 (帧信息, 帧字节长)；字节不够 / 不是已知头 → None。
fn ts_es_ac3_head(buf : Array[Byte], at : Int32) -> (Ac3Info, Int32)? {
  if at + 8 > buf.length() {
    return None
  }
  // E-AC-3：同步字后 bsid 在第 6 字节高 5 位（11–16）；AC-3 的 bsid ≤ 8
  if buf[at].to_int() == 0x0B &&
    buf[at + 1].to_int() == 0x77 &&
    at + 16 <= buf.length() &&
    buf[at + 5].to_int() >> 3 >= 11 {
    match ac3_parse_eac3_sub(Bytes::from_array(buf[at:at + 16].to_owned())) {
      None => None
      Some(sub) =>
        match ac3_frame_info([sub]) {
          None => None
          Some(h) => Some((h, sub.size.to_int()))
        }
    }
  } else {
    match ac3_parse_ac3_head(Bytes::from_array(buf[at:at + 8].to_owned())) {
      None => None
      Some(h) => Some((h, h.frame_len.to_int()))
    }
  }
}

///|
/// 音频负载：首帧头 → 帧长 → 次帧头（fscod / acmod / LFE 同）互证。Some(Some) = 得出；Some(None) = 这个 PES 不可信（丢）；
/// None = 字节还不够，继续收
fn ts_es_check_ac3(e : TsEs) -> TsEsFacts?? {
  let buf = e.buf
  if buf.length() < 8 {
    return None
  }
  // 首帧头：AC-3（查表帧长）或 E-AC-3 独立子流（frmsiz 帧长）
  let (h1, l1) = match ts_es_ac3_head(buf, 0) {
    None => return Some(None)
    Some(v) => v
  }
  if buf.length() < l1 + 8 {
    return None
  }
  let (h2, _) = match ts_es_ac3_head(buf, l1) {
    None => return Some(None)
    Some(v) => v
  }
  if h2.sample_rate != h1.sample_rate ||
    h2.acmod != h1.acmod ||
    h2.lfe != h1.lfe {
    return Some(None)
  }
  Some(
    Some({
      width: 0,
      height: 0,
      chroma: -1,
      bit_depth: -1,
      progressive: None,
      frame_rate: None,
      color: None,
      profile: None,
      level: None,
      tier: None,
      sample_rate: Some(h1.sample_rate.to_int()),
      channels: h1.channels,
      ref_frames: None,
      matrix_default: None,
      ac3_acmod: Some(h1.acmod),
      ac3_lfeon: Some(h1.lfe),
      ac3_bsid: Some(h1.bsid),
      ac3_service_kind: ac3_service_kind(h1.bsmod, h1.acmod),
      mp3_version: None,
      mp3_layer: None,
      aac_profile: None,
      samples_per_frame: Some(h1.blocks * ac3_samples_per_block.to_int()),
      ac3_bitrate: ac3_declared_bitrate(h1),
      ac3_frame_len: if h1.e_ac3 {
        None
      } else {
        Some(h1.frame_len)
      },
      ac3_samples_per_frame: if h1.e_ac3 {
        None
      } else {
        Some(h1.blocks.to_int64() * ac3_samples_per_block)
      },
      cabac: None,
      stored_width: None,
      stored_height: None,
    }),
  )
}

///|
/// ADTS 负载：负载起点处首帧头（既有 adts_parse_header）→ 首帧完整落在已收负载 → 次帧头（采样率 / 声道配置 / profile 同）且次帧也完整。
/// 只报头级采样率与声道配置对应的声道数（0 → None 不猜）。Some(Some) = 得出；Some(None) = 这个 PES 不可信（丢）；None = 字节还不够，继续收。
/// 首帧 / 次帧都先按 7 字节头取帧长、等整帧落进已收负载再交 adts_parse_header（它再按 avail 核）；不借声明尾外的字节（有界 PES 只收 need）、
/// 不跨断点（断点即 drop_pes）。
fn ts_es_check_adts(e : TsEs) -> TsEsFacts?? {
  let buf = e.buf
  if buf.length() < adts_header_len {
    return None
  }
  let h7 = Bytes::from_array(buf[0:adts_header_len].to_owned())
  guard adts_header_shape(h7) is Some((has_crc, blocks)) else {
    return Some(None)
  }
  // 首帧必须完整落在已收负载里才交给 adts_parse_header（它按 avail 核帧长；字节没到齐只是「继续收」，不是坏帧）
  guard adts_header_frame_len(h7) is Some(l1) else { return Some(None) }
  if l1 < adts_header_len || buf.length() < l1 {
    return None
  }
  let region = adts_header_region(has_crc~, blocks~)
  if l1 < region {
    return Some(None)
  }
  let h1 = match
    adts_parse_header(
      Bytes::from_array(buf[0:region].to_owned()),
      avail=buf.length().to_int64(),
    ) {
    Some(h) => h
    None => return Some(None)
  }
  if buf.length() < l1 + adts_header_len {
    return None
  }
  let h7b = Bytes::from_array(buf[l1:l1 + adts_header_len].to_owned())
  guard adts_header_shape(h7b) is Some((has_crc2, blocks2)) else {
    return Some(None)
  }
  guard adts_header_frame_len(h7b) is Some(l2) else { return Some(None) }
  let region2 = adts_header_region(has_crc=has_crc2, blocks=blocks2)
  if l2 < region2 {
    return Some(None)
  }
  // 次帧也要完整落在已收负载里
  if buf.length() < l1 + l2 {
    return None
  }
  let h2 = match
    adts_parse_header(
      Bytes::from_array(buf[l1:l1 + region2].to_owned()),
      avail=(buf.length() - l1).to_int64(),
    ) {
    Some(h) => h
    None => return Some(None)
  }
  // 与 probe.mbt 既有 ADTS 链同口径：profile / 采样率 / 声道 / ID 位（mpeg2）四项都同
  if h2.sample_rate != h1.sample_rate ||
    h2.channels != h1.channels ||
    h2.profile != h1.profile ||
    h2.mpeg2 != h1.mpeg2 {
    return Some(None)
  }
  Some(
    Some({
      width: 0,
      height: 0,
      chroma: -1,
      bit_depth: -1,
      progressive: None,
      frame_rate: None,
      color: None,
      profile: None,
      level: None,
      tier: None,
      sample_rate: Some(h1.sample_rate.to_int()),
      channels: h1.channels,
      ref_frames: None,
      matrix_default: None,
      ac3_acmod: None,
      ac3_service_kind: None,
      ac3_lfeon: None,
      ac3_bsid: None,
      mp3_version: None,
      mp3_layer: None,
      aac_profile: Some(h1.profile),
      samples_per_frame: Some(adts_samples_per_block.to_int()),
      ac3_bitrate: None,
      ac3_frame_len: None,
      ac3_samples_per_frame: None,
      cabac: None,
      stored_width: None,
      stored_height: None,
    }),
  )
}

///|
/// 把结论写回对应的流
fn ts_es_finish(layout : TsLayout, e : TsEs, facts : TsEsFacts) -> Unit {
  let (pi, si) = ts_es_locate(layout, e.pid)
  if pi < 0 {
    e.state = 2
    return
  }
  layout.programs[pi].streams[si].es = Some(facts)
  e.state = 1
  e.buf = []
}

///|
/// MPEG 音频负载（stream_type 0x03 = ISO/IEC 11172-3 → 帧头版本须 1，0x04 = ISO/IEC 13818-3 → 须 2，h222 :3890–3891）：
/// 负载起点处首帧头交既有 mp3_parse_header（11 位同步、版本 / 层非保留、码率索引 1..14、采样率索引 0..2、emphasis 非保留、帧长 (4, 8192]）
/// → 首帧完整落在已收负载 → 次帧头在同一位置 → 次帧完整 → 版本 / 层 / 采样率 / 声道两帧一致且版本与类型对上 → 只报采样率与声道数。
/// MPEG-2.5（version 25）、版本与类型矛盾、负载不是从帧头起、假同步、次帧坏 → 这个 PES 不可信（Some(None)）；字节没到齐 None（继续收）。
/// 不给层 / 时长 / 码率 / 样本数；不跨断点（断点即 drop_pes）；有界 PES 才建收集器（PES 头 :428 处无界只许视频）。
fn ts_es_check_mpa(e : TsEs, want_version : Int32) -> TsEsFacts?? {
  let buf = e.buf
  if buf.length() < 4 {
    return None
  }
  let h1b = Bytes::from_array(buf[0:4].to_owned())
  let h1 = match mp3_parse_header(h1b) {
    Some(h) => h
    None => return Some(None)
  }
  if h1.version != want_version {
    return Some(None)
  }
  let l1 = h1.frame_len.to_int()
  if buf.length() < l1 {
    return None
  }
  if buf.length() < l1 + 4 {
    return None
  }
  let h2b = Bytes::from_array(buf[l1:l1 + 4].to_owned())
  let h2 = match mp3_parse_header(h2b) {
    Some(h) => h
    None => return Some(None)
  }
  if h2.version != h1.version ||
    h2.layer != h1.layer ||
    h2.sample_rate != h1.sample_rate ||
    h2.channels != h1.channels {
    return Some(None)
  }
  let l2 = h2.frame_len.to_int()
  // 次帧也要完整落在已收负载里
  if buf.length() < l1 + l2 {
    return None
  }
  Some(
    Some({
      width: 0,
      height: 0,
      chroma: -1,
      bit_depth: -1,
      progressive: None,
      frame_rate: None,
      color: None,
      ac3_bitrate: None,
      ac3_frame_len: None,
      ac3_samples_per_frame: None,
      profile: None,
      level: None,
      tier: None,
      sample_rate: Some(h1.sample_rate.to_int()),
      channels: Some(h1.channels),
      ref_frames: None,
      matrix_default: None,
      ac3_acmod: None,
      ac3_service_kind: None,
      ac3_lfeon: None,
      ac3_bsid: None,
      mp3_version: Some(h1.version),
      mp3_layer: Some(h1.layer),
      aac_profile: None,
      samples_per_frame: mp3_samples_per_frame_i32(h1.version, h1.layer),
      cabac: None,
      stored_width: None,
      stored_height: None,
    }),
  )
}

///|
/// MPEG-2 视频负载（stream_type 0x02 = H.262 | 13818-2，h222 :3888，也可能是 11172-2 受限参数流 → 只凭类型码或 B3 不给）：
/// 负载起点处按结构解析——既有 mpeg12_seq_header_ok（序列头 12 B 固定部分：marker / aspect 1–14 / frame_rate_code 1–8 / bit_rate 非 0）+
/// 既有 ps_video_parse（序列头 00 00 01 B3 + 可选量化矩阵四布局 + 紧随 sequence_extension 00 00 01 B5〔identifier 0001、marker〕→ 14 位宽高；
/// 矩阵内部不扫起始码）。字节不够 → None（继续收，上限不变）；负载不以序列头起 / 扩展缺或错 / 尺寸 0 → 这个 PES 不可信（Some(None)）。
/// 只报宽高；色度 / 位深 / 逐行 / 帧率 / 色彩不推（扩展里的 chroma_format、progressive 不报：本单只补尺寸）。
fn ts_es_check_mpeg2(e : TsEs) -> TsEsFacts?? {
  let buf = e.buf
  if buf.length() < 12 {
    return None
  }
  let b = Bytes::from_array(buf[0:buf.length()].to_owned())
  if !mpeg12_seq_header_ok(b[0:b.length()], s=0, n=b.length()) {
    // 负载起点不是合法序列头（含起点是别的起始码、marker / aspect / frame_rate_code / bit_rate 越界）：本 PES 不采
    return Some(None)
  }
  let r = ps_video_parse(b)
  if r.status == 0 {
    return None
  }
  if r.status == 2 {
    return Some(None)
  }
  Some(
    Some({
      width: r.width,
      height: r.height,
      chroma: -1,
      bit_depth: -1,
      progressive: None,
      frame_rate: None,
      color: None,
      ac3_bitrate: None,
      ac3_frame_len: None,
      ac3_samples_per_frame: None,
      profile: None,
      level: None,
      tier: None,
      sample_rate: None,
      channels: None,
      ref_frames: None,
      matrix_default: None,
      ac3_acmod: None,
      ac3_service_kind: None,
      ac3_lfeon: None,
      ac3_bsid: None,
      mp3_version: None,
      mp3_layer: None,
      aac_profile: None,
      samples_per_frame: None,
      cabac: None,
      stored_width: None,
      stored_height: None,
    }),
  )
}

///|
/// 收了一段负载之后试一次
fn ts_es_try(layout : TsLayout, e : TsEs) -> Unit {
  if e.kind == 0 {
    match ts_es_find_sps(e) {
      Some(f) => ts_es_finish(layout, e, f)
      None => if e.buf.length() >= ts_es_buf_cap { e.state = 2 }
    }
  } else if e.kind == 3 {
    // HEVC：同一 PES 里的 SPS 都看完再定（两条 SPS 可能跨 TS 包，首个包就 finish 会漏掉后来的冲突 SPS——已复核）：
    // 事实暂存在 e.pend，到 PES 结束（有界收齐 / 无界下一 PUSI / EOF）或缓冲到顶（后面的看不见了）才写回；冲突 → 整流放弃
    let (f, conflict) = ts_es_find_hevc_sps(e)
    if conflict {
      e.state = 2
      e.buf = []
      e.pend = None
    } else {
      if f is Some(x) {
        e.pend = Some(x)
      }
      if e.buf.length() >= ts_es_buf_cap {
        ts_es_hevc_settle(layout, e)
        if e.state == 0 {
          e.state = 2
        }
      }
    }
  } else {
    // kind 1 AC-3 / kind 2 ADTS AAC / kind 4·5 MPEG 音频 / kind 6 MPEG-2 视频：同一个「负载起点 → 结构核 → 结论」模板
    let r = if e.kind == 2 {
      ts_es_check_adts(e)
    } else if e.kind == 4 {
      ts_es_check_mpa(e, 1)
    } else if e.kind == 5 {
      ts_es_check_mpa(e, 2)
    } else if e.kind == 6 {
      ts_es_check_mpeg2(e)
    } else {
      ts_es_check_ac3(e)
    }
    match r {
      Some(Some(f)) => ts_es_finish(layout, e, f)
      Some(None) => ts_es_drop_pes(e)
      None => ()
    }
  }
  // 有界 PES 收齐仍没结论 → 这个 PES 作废，等下一个（HEVC 先把暂存的 SPS 事实收尾）
  if e.state == 0 && e.in_pes && e.bounded && e.need <= 0 {
    ts_es_end_pes(layout, e)
  }
}

///|
/// 所有收集器按当前映射复核：映射变了 / 变歧义 → 收集中的也放弃（初版 state != 0 才核，收集中切走再切回会带着旧连续性续收）、
/// 已采信的撤回（PMT 新版本一到就生效）。
/// PID 已从当前映射整个撤回（当前节目里 0 条）的收集器，撤回后让出槽位（负载释放、从池里删）并记入禁采名单——
/// 失效的不再占着 16 个活槽；PID 仍在当前节目里的（版本 / 类型变了，或歧义）照旧留在池里作废、不重采。
fn ts_es_sweep(layout : TsLayout) -> Unit {
  let keep : Array[TsEs] = []
  for e in layout.es {
    if ts_es_valid(layout, e) {
      keep.push(e)
      continue
    }
    if e.state == 1 {
      ts_es_revoke(layout, e.pid)
    }
    e.state = 2
    e.buf = []
    e.pend = None
    e.in_pes = false
    e.last_cc = -1
    if ts_es_mapped_count(layout, e.pid) == 0 {
      // 首表未齐被同流新版打断时，续列节目（同号同 PMT PID、新 PMT 未到）的旧 PID 不记禁采，收集器留槽等新 PMT
      if ts_keep_has(layout, e.pid) {
        keep.push(e)
      } else {
        ts_es_retire(layout, e.pid)
      }
    } else {
      keep.push(e)
    }
  }
  layout.es.clear()
  for e in keep {
    layout.es.push(e)
  }
}

///|
/// 每个走到的包都过一遍（只看本包、不加读）：先把所有收集器按当前映射复核一遍（PMT 新版本 / 变歧义一到就撤回，不等这个 PID 的下一包），
/// 非本质流 / 歧义 / 已结束的直接回
fn ts_es_packet(pkt : BytesView, layout : TsLayout) -> Unit {
  ts_es_sweep(layout)
  let b1 = pkt[1].to_int()
  let pid = ((b1 & 0x1F) << 8) | pkt[2].to_int()
  let mut i = ts_es_index(layout, pid)
  if i < 0 {
    // PMT 还没到（或这不是本质流）：到了才建
    i = ts_es_create(layout, pid)
    if i < 0 {
      return
    }
  }
  let e = layout.es[i]
  if !ts_es_valid(layout, e) {
    // 映射变了 / 变歧义：收集中就放弃；已采信的撤回
    if e.state == 1 {
      ts_es_revoke(layout, pid)
    }
    e.state = 2
    e.buf = []
    return
  }
  if e.state != 0 {
    return
  }
  let b3 = pkt[3].to_int()
  let pusi = (b1 & 0x40) != 0
  let cc = b3 & 0x0F
  if (b1 & 0x80) != 0 || ((b3 >> 6) & 0x03) != 0 {
    // 传输错误 / TS 层加扰：计数已被消耗，当前 PES 不可信
    ts_es_break(e)
    return
  }
  let afc = (b3 >> 4) & 0x03
  if afc == 0 {
    return
  }
  let mut pay_start = 4
  if afc == 2 || afc == 3 {
    let afl = pkt[4].to_int()
    // h222 2.4.3.4 / Table 2-6：afc=10 时 adaptation_field_length 必须 183；afc=11 时只许 0..182（初版只拒 >183，
    // afc=10 长 182 / afc=11 长 183 会静默放过——按复核校核改为结构不合规即打断）
    if (afc == 2 && afl != 183) || (afc == 3 && afl > 182) {
      ts_es_break(e)
      return
    }
    if afl > 0 && (pkt[5].to_int() & 0x80) != 0 {
      // discontinuity：旧片段不能沿用
      ts_es_break(e)
    }
    if afc == 2 {
      // 只有适配字段：连续计数不前进
      return
    }
    pay_start = 5 + afl
  }
  let pay = pkt[pay_start:ts_packet_len]
  if pay.length() == 0 {
    return
  }
  if e.last_cc >= 0 {
    if cc == e.last_cc {
      // 同计数：规范只允许「两包、且只有两包」连续重复，且每字节相同（仅 PCR 可不同）、afc 01/11、PUSI 相同；
      // 原样重复一次 → 丢掉；第二次 / PUSI 不同 / 内容不同 → 冲突，当前 PES 作废
      if pusi == e.last_pusi && !e.dup && ts_es_same_pay(e.last_pay, pay) {
        e.dup = true
        return
      }
      ts_es_break(e)
      return
    } else if cc != ((e.last_cc + 1) & 0x0F) {
      // 丢了包：当前 PES 不可信；这包是续段就丢，是起始就从它重新开始
      ts_es_break(e)
      if !pusi {
        return
      }
    }
  }
  e.last_cc = cc
  e.last_pusi = pusi
  e.dup = false
  e.packets = e.packets + 1
  if e.packets > ts_es_max_packets {
    e.state = 2
    e.buf = []
    return
  }
  e.last_pay = pay.to_owned()
  if pusi {
    // 上一包的无界 PES 到此结束：HEVC 先把暂存的 SPS 事实收尾（不跨 PES 借字节）。先收尾再看尝试上限——
    // 第三次尝试的无界 PES 已有可信事实时，第四个 PUSI 只作结束标志（与 EOF 一致），不解第四份；上限 ts_es_pes_tries 不动
    ts_es_end_pes(layout, e)
    if e.state != 0 {
      // 刚写回（或放弃）就停：不把下一 PES 塞进同一槽
      return
    }
    if e.pes_tries >= ts_es_pes_tries {
      e.state = 2
      e.buf = []
      e.pend = None
      return
    }
    e.pes_tries = e.pes_tries + 1
    match ts_es_pes_header(pay, e.kind) {
      Some((off, bounded, need)) => {
        e.in_pes = true
        e.bounded = bounded
        e.need = need
        ts_es_append(layout, e, pay, from=off)
        if e.state == 0 {
          ts_es_try(layout, e)
        }
      }
      None => ()
    }
  } else if e.in_pes {
    ts_es_append(layout, e, pay, from=0)
    if e.state == 0 {
      ts_es_try(layout, e)
    }
  }
}

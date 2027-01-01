///|
// MPEG-TS / M2TS 第三段·计时联合版：按包统计 + PES / PCR 时间戳，**单遍**（挂在 ts_walk 里，
// 复用已读的 188 / 192 整包，不二扫、不增加请求）。以 PS 计时口径为底、此前版本原样接入后，按复核校核与
// 既有 11 条正式红例重做「分段」：时间戳不再按 PID 一条链算到尾，而是按**可证的段**记——
//   段的边界 = 时基中断（规范 2.4.3.1 原文 h222_201410.txt 2196–2216：discontinuity_indicator 在 PCR_PID 包上置位 → 其后同 PID 的下一个 PCR 是
//   新时钟，中断点 = 含新 PCR 的那一包到达；指示位可提前置在前面同 PID 的包上，且必须一直置到含新 PCR 的那包；PTS / DTS 不得在中断点前
//   引用新时基、不得在中断点后引用旧时基）或 映射变更（PID 的归属 / stream_type / 节目按「到此为止」的 PAT/PMT 变了：撤销 / 换版 / 复用）。
//   跨段不相减、不计回绕；段内才解 33 位回绕（与上一原值比，负落差超过半周期 → 回绕一次）；PTS 乱序（B 帧重排）只计数。
//   每段只记 first / last / count / span——span 是段内事实，不是片长；多段并列呈现、不求和。
// PCR：按节目记（PMT 的 PCR_PID；独立 PID 与同 PID 都走这条路）：每个 PCR 段 first / last / count / wraps；时基中断次数单列；
//   适配字段里的 6 位 reserved 必须全 1、PCR 不在 AF 内 / 长度不够 → pcr_bad。非 PCR_PID 上的 discontinuity_indicator 是 CC 中断
//   （2217–2228），只作废正在累计的 PES、不动时基。
// 包统计（packets / null / error / scrambled / duplicate / dup_conflict / cc_jump / psi / unmapped / ambiguous / trailing / bad_sync / 覆盖与停因）
//   沿 V 的口径；有界：包数 / PID 数 / 段数都封顶，恶意多 PID 不放大。
// 其余沿 V：绑定按到达顺序、重复 = 同 PID 同 CC 同 PUSI 且负载逐字节相等、PES 头跨包只计数、上限沿 ts_max_*。
// 不做：跨时基 / 跨节目 / 跨类型算跨度；把 PTS 首末差当片长；用包数推帧率；解码本质。

///|
/// 33 位时间戳回绕周期（2^33 tick，90 kHz 下约 26.5 小时）
let ts_pts_modulus : Int64 = 8589934592L

///|
/// 每个节目最多记多少个 PCR_PID 条目（有过 PCR 事件的 PID；超过不再新建：之后新 PID 上的坏值记 untracked、不串到别的 PID；
/// 与段数上限同值，出标签与查表都按这个界线性扫）
let ts_timing_max_pcr_pids : Int32 = 64

///|
/// 每个 PID 最多记多少段（超过就不再开新段：最末一段标 overflow，记数照走）
let ts_timing_max_segs : Int32 = 64

///|
/// 一个 PID 的一段时间戳（私有；段内自洽，跨段不相减）
priv struct TsTsSeg {
  /// 这一段的绑定（按当时的 PMT）
  stream_type : Int32
  /// 开段原因：start = 首次；time_base = 时基中断点之后；remap = 映射变更之后
  why : String
  mut pts_count : Int64
  mut dts_count : Int64
  mut pts_first : Int64
  mut pts_last : Int64
  mut dts_first : Int64
  mut dts_last : Int64
  /// 段内解回绕后的回绕次数
  mut wraps : Int64
  /// 段内 PTS 比上一个低但不是回绕（B 帧重排，正常现象，只计数）
  mut pts_reorder : Int64
  mut dts_reorder : Int64
  /// 段内同一 PES 里 PTS < DTS
  mut pts_before_dts : Int64
  /// 段内解回绕后的不同 PTS 值（升序；B 帧重排时块序 ≠ 显示序，跨度与间隔按排序后的值算）；
  /// 超过 ts_pts_vals_cap 个不同值 → pts_vals_overflow（之后的跨度 / 间隔不给）
  pts_vals : Array[Int64]
  mut pts_vals_overflow : Bool
  /// 流式事实（每个解回绕后的 PTS 都更新，与上面有界集合无关）：最小 / 最大显示时间戳、锚点（首个值）、
  /// 「全部值 − 锚点」的 gcd（段内格点间距；只有一个点时为 0）——给 ts_pts_cadence 的精确证明用
  mut pts_min : Int64
  mut pts_max : Int64
  mut pts_anchor : Int64
  mut pts_gcd : Int64
}

///|
/// 每段记录的不同 PTS 值上限。
let ts_pts_vals_cap : Int32 = 65

///|
/// 一个节目的一个 PCR 段（同一时基内的 PCR 序列）
priv struct TsPcrSeg {
  /// 这一段的 PCR 来自哪个 PID（PMT 换版改 PCR_PID 后另起一段、按 PID 分组出标签）
  pid : Int32
  /// 这一段为什么开：start / time_base / pcr_pid / remap（节目被撤或 PMT 暂失后再出现）
  why : String
  mut count : Int64
  mut first : Int64
  mut last : Int64
  mut wraps : Int64
}

///|
/// 一个 PID 的统计（私有；只由 ts_timing_* 维护）
priv struct TsPidTiming {
  pid : Int32
  /// 当前绑定（按最近的 PMT；标签按它写）
  mut stream_type : Int32
  /// 被多个节目绑定、或与 PSI PID 撞：包照计、PES 不解析
  mut ambiguous : Bool
  /// 当前是否仍唯一绑定（撤销 / 改 PSI 后为 false：包计到 unmapped / psi，不进本 PID 的 PES）
  mut bound : Bool
  mut packets : Int64
  mut pes_starts : Int64
  /// PES 起始但 PTS_DTS_flags = 00
  mut no_pts : Int64
  /// PUSI = 1 但不是 PES 起始码（节 / 私有数据）
  mut non_pes : Int64
  /// PES 头跨到下一包（本包放不下标志与 PTS/DTS 字节）
  mut hdr_split : Int64
  /// '10' 不对 / PTS_DTS_flags = 01 / 头长不够 / 前缀或 marker 位不对
  mut bad_flags : Int64
  /// PES 层加扰：读不了
  mut scrambled : Int64
  /// 中途 TEI / 适配字段 discontinuity / CC 跳变 / 重复冲突 / TS 加扰 / 适配字段非法 / 映射撤销：正在累计的 PES 作废
  mut discontinuity : Int64
  /// 有界 PES_packet_length 与跨包累计不符
  mut len_mismatch : Int64
  /// PES_packet_length = 0（无界）
  mut unbounded : Int64
  mut pes_open : Bool
  mut pes_bounded : Bool
  mut pes_need : Int64
  mut pes_got : Int64
  /// 当前 PES 的头长（9 + data_length；起始包解析后才有，0 = 还没解析）；帧数据 = 累计 − 头长
  mut pes_hdr : Int64
  /// 已闭合（长度对上 / 无界到下一起点）的 PES：帧数据字节累计（不含 PES 头）与条数；被打断的不计
  mut payload_bytes : Int64
  mut payload_units : Int64
  /// AC-3 帧链（stream_type 0x81 的本质流，把 PID 载荷当连续流逐字节扫同步帧；ts_ac3_feed）：
  /// 首个合法帧头定的帧长（0 = 还没见到）、当前帧剩余字节、已数的整帧数、链是否已断、跨包残留的帧头字节（≤ 4）
  mut ac3_frame_len : Int64
  mut ac3_left : Int64
  mut ac3_frames : Int64
  mut ac3_broken : Bool
  mut ac3_carry : Bytes
  /// E-AC-3 帧链的累计采样（每帧按 numblkscod 的块数 × 256，逐帧相加；AC-3 链不用这个字段）
  mut ac3_samples : Int64
  /// 段序列（≤ ts_timing_max_segs；封顶后不再开新段：之后的戳记 untracked、不并入末段、不报跨度）
  segs : Array[TsTsSeg]
  mut segs_overflow : Bool
  /// 段数封顶后没进任何段的戳（明确未统计：不并入末段、不报跨度）
  mut untracked_pts : Int64
  mut untracked_dts : Int64
  /// 下一个开段的原因（start / time_base / remap / pcr_pid）
  mut next_why : String
  /// 绑定时那个节目的节目号与 tsid（节目没了 / 换了 / 换流 → 撤销；同节目在 PAT 里重排不算变化）
  mut prog_number : Int32
  mut prog_tsid : Int32
  /// 被映射变化撤销过：再绑回来时不重复计 remap
  mut rebind : Bool
  /// 当前段内的上一个原值（解回绕用）
  mut pts_raw_last : Int64
  mut dts_raw_last : Int64
}

///|
/// 节目在一个 PCR_PID 上的坏 PCR 计数：按**当时的 PCR_PID** 归属——
/// PMT 换版改 PCR_PID 前后各算各的，旧 PID 的坏值不带给新 PID、新 PID 的不挂回旧 PID；
/// 只有坏值的 PID 也有一条自己的诊断（不捏造有效时钟 / 首末 / 跨度 / 时长，坏值不计入有效数、不消费时基断点）。
priv struct TsPcrPidBad {
  pid : Int32
  /// 适配字段 PCR：reserved 六位非全 1 / 长度不够 / 不在 AF 内
  mut bad : Int64
  /// PCR_extension ≥ 300（整个 PCR 不计入有效值）
  mut ext_bad : Int64
  /// 这个 PID 上收到过有效 PCR 的次数（含段数封顶后没进段的：标签据此区分「没有有效值」与「有效值未进段」）
  mut valid : Int64
}

///|
/// 一个节目的 PCR 统计（按 PMT 的 PCR_PID；条目按 tsid + 节目号存，跨 PAT 重排保留）
priv struct TsProgTiming {
  /// 节目号
  number : Int32
  /// 所属传输流 id（换 tsid = 另一个节目，不合并）
  tsid : Int32
  /// 最近一次应用的 PMT 版本（换版 → 只对 PID 消失 / 改类型的 ES 断旧段）
  mut version : Int32
  mut pcr_pid : Int32
  /// 在 PCR_PID 包上见到 discontinuity_indicator → 等待含新 PCR 的那一包作为中断点
  mut disc_pending : Bool
  /// 已经拿到过至少一个 PCR（换 PCR_PID 后清零：下一个 PCR 从新段起，不复用旧 PID 的 PCR）
  mut have_pcr : Bool
  mut pcr_count : Int64
  mut pcr_raw_last : Int64
  segs : Array[TsPcrSeg]
  /// 时基中断次数（= PCR 段数 − 1，不含 PCR_PID 切换）
  mut base_changes : Int64
  /// 适配字段 PCR：reserved 六位非全 1 / 长度不够
  mut pcr_bad : Int64
  /// PCR_extension ≥ 300（规范 2-3：ext 以 300 为模，最大 299）——整个 PCR 不计入有效值（ts_timing_joint2 勘误：不再只记异常而让 base 进有效计数），异常单列（节目级合计）
  mut pcr_ext_bad : Int64
  /// 有过 PCR 事件（有效或坏）的 PID，按首次出现顺序；每个 PID 自己的坏值计数（标签按此分组：换 PCR_PID 前后各一条，只有坏值的 PID 也有诊断）
  pcr_pids : Array[TsPcrPidBad]
  /// PCR_PID 条目封顶（ts_timing_max_pcr_pids）：之后新 PID 上的坏值不串到别的 PID，记 untracked
  mut pcr_pids_overflow : Bool
  mut pcr_bad_untracked : Int64
  mut pcr_ext_bad_untracked : Int64
  /// PMT 换版改了 PCR_PID 的次数（新 PID 的第一个 PCR 另起一段）
  mut pcr_pid_changes : Int64
  /// PCR 段数封顶后没进段的 PCR（明确未统计）
  mut pcr_untracked : Int64
  mut pcr_overflow : Bool
  /// 中断后不到两个 PCR 又中断（规范 2210–2211 的流级要求；记异常，仍按中断处理）
  mut disc_too_close : Int64
  /// 下一个 PCR 段的开段原因（start / pcr_pid / remap）：节目被撤或 PMT 暂失 → 关门时置 remap；换 PCR_PID → pcr_pid
  mut why_next : String
}

///|
/// 单遍按包统计（私有）
priv struct TsTiming {
  /// 本遍访问的包数
  mut packets : Int64
  mut null_pkts : Int64
  /// TEI = 1 / afc = 00 / 适配字段长度越界
  mut error_pkts : Int64
  /// TS 层加扰（TSC ≠ 0），所有 PID
  mut scrambled : Int64
  /// 同 PID 同 CC 同 PUSI 且负载逐字节相同
  mut duplicates : Int64
  /// 同 PID 同 CC 但 PUSI 或负载不同
  mut dup_conflicts : Int64
  /// 同 PID 同 CC 同内容的第三个及以后的包（规范 2090–2093：重复包只许「两包、且只有两包」；第三个不是正常重复）
  mut dup_extra : Int64
  /// 负载包的 CC 不是上一个 + 1（mod 16），也不是重复
  mut cc_jumps : Int64
  /// PAT / 已知 PMT PID 的包
  mut psi_pkts : Int64
  /// 既不是 PSI、也不在「到此为止」的有效 PMT 绑定表里的 PID
  mut unmapped_pkts : Int64
  /// 绑定歧义 PID 的包
  mut ambiguous_pkts : Int64
  /// 非 PCR_PID 上的 discontinuity_indicator（CC 中断类）
  mut es_discontinuity_ind : Int64
  /// PCR_PID 上的 discontinuity_indicator（时基中断类）
  mut pcr_discontinuity_ind : Int64
  /// 映射变更（撤销 / 换版改类型 / 复用）导致的重新绑定次数
  mut remaps : Int64
  /// 非 PCR_PID 上 discontinuity_indicator 连续三包置位（规范 2227–2228 不允许）的次数（异常输入，只记）
  mut disc_three_row : Int64
  /// 节目条目封顶后，新节目的 PCR 没进任何条目（明确未统计）
  mut pcr_dropped : Int64
  /// 节目条目封顶后的「 sink」条目：新节目的 PCR 都记到它、不进标签（只建一次）
  mut prog_sink : TsProgTiming?
  mut bad_sync : Int64
  /// 文件尾不足一个包的字节数
  mut trailing_bytes : Int64
  /// 整文件的整包都走到了（才报总包数）
  mut coverage_full : Bool
  /// 走到的字节（最后一个整包的末尾）
  mut bytes_seen : Int64
  /// complete / psi_complete / capped / short_read / budget_out / trailing / bad_sync
  mut stop : String
  /// PSI 收齐后继续扫过载荷（ts_payload_wanted）
  mut payload_scan : Bool
  /// 本遍读窗次数（与 ts_walk 的读窗一一对应，另记便于核对）
  mut reads : Int32
  pids : Array[TsPidTiming]
  pid_index : Array[Int32]
  progs : Array[TsProgTiming]
  /// 每个 PID 上一包的 CC / PUSI / 负载（重复判定用）
  cc_last : Array[Int32]
  pusi_last : Array[Bool]
  pay_last : Array[Bytes]
  /// 每个 PID 上 discontinuity_indicator 连续置位的包数（非 PCR_PID 三连 = 异常）
  disc_run : Array[Int32]
  /// 每个 PID 上「这个计数的原样重复已经出现过一次」（规范 2090–2093 只许重复一次）
  dup_seen : Array[Bool]
}

///|
fn ts_timing_default() -> TsTiming {
  {
    packets: 0L,
    null_pkts: 0L,
    error_pkts: 0L,
    scrambled: 0L,
    duplicates: 0L,
    dup_conflicts: 0L,
    dup_extra: 0L,
    cc_jumps: 0L,
    psi_pkts: 0L,
    unmapped_pkts: 0L,
    ambiguous_pkts: 0L,
    es_discontinuity_ind: 0L,
    pcr_discontinuity_ind: 0L,
    remaps: 0L,
    disc_three_row: 0L,
    pcr_dropped: 0L,
    prog_sink: None,
    bad_sync: 0L,
    trailing_bytes: 0L,
    coverage_full: false,
    bytes_seen: 0L,
    stop: "running",
    payload_scan: false,
    reads: 0,
    pids: [],
    pid_index: Array::make(8192, -1),
    progs: [],
    cc_last: Array::make(8192, -1),
    pusi_last: Array::make(8192, false),
    pay_last: Array::make(8192, b""),
    disc_run: Array::make(8192, 0),
    dup_seen: Array::make(8192, false),
  }
}

///|
/// PID 的归属（按「到此为止」的 PAT/PMT）：0 = PAT / 已知 PMT；1 = 唯一绑定；2 = 绑定歧义；3 = 未绑定。附带 stream_type 与节目下标
fn ts_timing_classify(layout : TsLayout, pid : Int32) -> (Int32, Int32, Int32) {
  if pid == ts_pid_pat || ts_pmt_program_index(layout, pid) >= 0 {
    return (0, -1, -1)
  }
  let mut n = 0
  let mut st = -1
  let mut prog = -1
  for i, p in layout.programs {
    if p.version < 0 {
      continue
    }
    for s in p.streams {
      if s.pid == pid {
        n = n + 1
        if st < 0 {
          st = s.stream_type
          prog = i
        }
      }
    }
  }
  if n == 0 {
    return (3, -1, -1)
  }
  if n > 1 {
    return (2, st, prog)
  }
  (1, st, prog)
}

///|
/// 节目条目上限（按 tsid + 节目号各一条；恶意流反复换 tsid / 节目也不能让条目无界长——超出的记到 sink、不进标签）
let ts_timing_max_progs : Int32 = 64

///|
/// 节目的 PCR 统计条目（按 tsid + 节目号懒建、跨 PAT 重排保留；PCR_PID 以当下 PMT 为准，换版改了就另起一段；
/// 条目数到 ts_timing_max_progs 后不再建：新节目的 PCR 记到 sink 条目〔number −1〕并计 pcr_dropped，不进标签）
fn ts_timing_prog(t : TsTiming, layout : TsLayout, idx : Int32) -> TsProgTiming {
  let p = layout.programs[idx]
  let mut found : TsProgTiming? = None
  for g in t.progs {
    if g.number == p.number && g.tsid == layout.tsid {
      found = Some(g)
    }
  }
  match found {
    Some(g) => g
    None =>
      if t.progs.length() >= ts_timing_max_progs {
        match t.prog_sink {
          Some(g) => g
          None => {
            let g : TsProgTiming = {
              number: -1,
              tsid: -1,
              version: p.version,
              pcr_pid: p.pcr_pid,
              disc_pending: false,
              have_pcr: false,
              pcr_count: 0L,
              pcr_raw_last: 0L,
              segs: [],
              base_changes: 0L,
              pcr_bad: 0L,
              pcr_ext_bad: 0L,
              pcr_pids: [],
              pcr_pids_overflow: false,
              pcr_bad_untracked: 0L,
              pcr_ext_bad_untracked: 0L,
              pcr_pid_changes: 0L,
              pcr_untracked: 0L,
              pcr_overflow: false,
              disc_too_close: 0L,
              why_next: "start",
            }
            t.prog_sink = Some(g)
            g
          }
        }
      } else {
        let g : TsProgTiming = {
          number: p.number,
          tsid: layout.tsid,
          version: p.version,
          pcr_pid: p.pcr_pid,
          disc_pending: false,
          have_pcr: false,
          pcr_count: 0L,
          pcr_raw_last: 0L,
          segs: [],
          base_changes: 0L,
          pcr_bad: 0L,
          pcr_ext_bad: 0L,
          pcr_pids: [],
          pcr_pids_overflow: false,
          pcr_bad_untracked: 0L,
          pcr_ext_bad_untracked: 0L,
          pcr_pid_changes: 0L,
          pcr_untracked: 0L,
          pcr_overflow: false,
          disc_too_close: 0L,
          why_next: "start",
        }
        t.progs.push(g)
        g
      }
  }
}

///|
/// 把节目条目与「到此为止」的 PMT 对齐（每包开头调一次，不读文件；不依赖该 PID 自己来包）：条目按 tsid + 节目号存，
/// 同节目在 PAT 里重排不丢记录、不算变化；换版 → 只对「PID 在新版里没了 / 改了类型」的 ES 断旧段（同内容换版不动）；
/// 换 PCR_PID → 等待位与旧 PCR 作废（不复用旧 PID 的 PCR）、节目下 ES 断旧段、pcr_pid_changes++；
/// 节目没了 / 换 tsid → 该节目的 ES 全撤销。撤销 = 结束当前段（why = remap）+ 计 remap + 清旧连续性；之后再绑回来不重复计
fn ts_timing_sync_programs(t : TsTiming, layout : TsLayout) -> Unit {
  for i, p in layout.programs {
    if p.version < 0 {
      continue
    }
    let g = ts_timing_prog(t, layout, i)
    if g.number < 0 {
      // sink（节目条目已封顶）：不同步
      continue
    }
    if g.version != p.version {
      // 换版：只对「有效映射变了」的 ES PID 断旧段——PID 在新版里没了或改了类型才算；同内容换版不动
      g.version = p.version
      for s in t.pids {
        if s.bound && s.prog_number == p.number && s.prog_tsid == g.tsid {
          let mut still = false
          for ns in p.streams {
            if ns.pid == s.pid && ns.stream_type == s.stream_type {
              still = true
            }
          }
          if !still {
            ts_timing_unbind(t, s)
          }
        }
      }
    }
    if g.pcr_pid != p.pcr_pid {
      // PMT 换版改了 PCR_PID：等待位与旧 PCR 作废（不复用旧 PID 的 PCR）、新 PID 的第一个 PCR 另起一段；
      // 节目下的 ES 也不知道新时基和旧的是否连续 → 断旧段（why = pcr_pid）
      g.pcr_pid = p.pcr_pid
      g.disc_pending = false
      g.have_pcr = false
      g.pcr_raw_last = 0L
      g.why_next = "pcr_pid"
      g.pcr_pid_changes = g.pcr_pid_changes + 1L
      let mut cut = false
      for s in t.pids {
        if s.bound &&
          s.prog_number == p.number &&
          s.prog_tsid == g.tsid &&
          s.segs.length() > 0 {
          ts_seg_end(s, why="pcr_pid")
          cut = true
        }
      }
      if cut {
        t.remaps = t.remaps + 1L
      }
    }
  }
  // 条目绑定的节目已不在（PAT 去掉 / 还没 PMT）或换了流（tsid）→ 撤销；同节目在 PAT 里重排不算变化
  for s in t.pids {
    if s.bound {
      let mut still = false
      if s.prog_tsid == layout.tsid {
        for p in layout.programs {
          if p.version >= 0 && p.number == s.prog_number {
            still = true
          }
        }
      }
      if !still {
        ts_timing_unbind(t, s)
      }
    }
  }
  // 节目「关门」：PAT 去掉了它 / 换了流（tsid）/ PMT 暂失（version < 0）→ 时钟与等待位清零（have_pcr、disc_pending、raw_last），
  // 已证的 PCR 段保留；它再出现时下一个 PCR 另起一段（why = remap），不与关门前的首尾相减。同节目只在 PAT 里重排不算关门。
  for g in t.progs {
    if g.number < 0 {
      continue
    }
    let mut open = false
    if g.tsid == layout.tsid {
      for p in layout.programs {
        if p.version >= 0 && p.number == g.number {
          open = true
        }
      }
    }
    if !open && (g.have_pcr || g.disc_pending) {
      g.have_pcr = false
      g.disc_pending = false
      g.pcr_raw_last = 0L
      g.why_next = "remap"
    }
  }
}

///|
/// 撤销一个 ES PID 的绑定（映射变化）：结束当前段（why = remap）、计一次 remap、清旧连续性（PES 累计作废、上一包失效）；
/// 之后再绑回来不再重复计（rebind 标记）
fn ts_timing_unbind(t : TsTiming, s : TsPidTiming) -> Unit {
  if s.segs.length() > 0 {
    ts_seg_end(s, why="remap")
  }
  ts_pes_break(s)
  t.cc_last[s.pid] = -1
  t.dup_seen[s.pid] = false
  s.bound = false
  s.rebind = true
  t.remaps = t.remaps + 1L
}

///|
/// PID 的统计条目（懒建；归属节目号 / tsid 由调用方紧接着写 prog_number / prog_tsid）
fn ts_timing_pid(
  t : TsTiming,
  pid : Int32,
  stream_type~ : Int32,
) -> TsPidTiming {
  let mut i = t.pid_index[pid]
  if i < 0 {
    t.pids.push({
      pid,
      stream_type,
      ambiguous: false,
      bound: true,
      packets: 0L,
      pes_starts: 0L,
      no_pts: 0L,
      non_pes: 0L,
      hdr_split: 0L,
      bad_flags: 0L,
      scrambled: 0L,
      discontinuity: 0L,
      len_mismatch: 0L,
      unbounded: 0L,
      pes_open: false,
      pes_hdr: 0L,
      payload_bytes: 0L,
      payload_units: 0L,
      ac3_frame_len: 0L,
      ac3_left: 0L,
      ac3_frames: 0L,
      ac3_broken: false,
      ac3_carry: b"",
      ac3_samples: 0L,
      pes_bounded: false,
      pes_need: 0L,
      pes_got: 0L,
      segs: [],
      segs_overflow: false,
      untracked_pts: 0L,
      untracked_dts: 0L,
      next_why: "start",
      prog_number: -1,
      prog_tsid: -1,
      rebind: false,
      pts_raw_last: 0L,
      dts_raw_last: 0L,
    })
    i = t.pids.length() - 1
    t.pid_index[pid] = i
  }
  t.pids[i]
}

///|
fn ts_timing_pid_existing(t : TsTiming, pid : Int32) -> TsPidTiming? {
  let i = t.pid_index[pid]
  if i < 0 {
    None
  } else {
    Some(t.pids[i])
  }
}

///|
/// 正在累计的 PES 闭合：按长度核对（有界）；被中断的不核对
fn ts_pes_close(st : TsPidTiming, broken~ : Bool = false) -> Unit {
  if !st.pes_open {
    return
  }
  let mut mismatch = false
  if !broken && st.pes_bounded && st.pes_got != st.pes_need {
    st.len_mismatch = st.len_mismatch + 1L
    mismatch = true
  }
  // 完整闭合（长度对上或无界）的 PES：帧数据字节 = 累计 − PES 头长；头没解析出来（0）的不计
  if !broken && !mismatch && st.pes_hdr > 0L && st.pes_got >= st.pes_hdr {
    st.payload_bytes = st.payload_bytes + (st.pes_got - st.pes_hdr)
    st.payload_units = st.payload_units + 1L
  }
  st.pes_hdr = 0L
  st.pes_open = false
  st.pes_bounded = false
  st.pes_need = 0L
  st.pes_got = 0L
}

///|
/// 段内解回绕后的 PTS 值升序插入（不同值才收，有界）。
fn ts_pts_val_add(g : TsTsSeg, v : Int64) -> Unit {
  if g.pts_vals_overflow || g.pts_vals.contains(v) {
    return
  }
  if g.pts_vals.length() >= ts_pts_vals_cap {
    g.pts_vals_overflow = true
    return
  }
  let mut i = 0
  while i < g.pts_vals.length() && g.pts_vals[i] < v {
    i = i + 1
  }
  g.pts_vals.insert(i, v)
}

///|
/// 二进制 gcd（非负输入；任一为 0 → 另一方）
fn ts_int64_gcd(a : Int64, b : Int64) -> Int64 {
  let mut x = a
  let mut y = b
  while y != 0L {
    let t = x % y
    x = y
    y = t
  }
  x
}

///|
/// 段内唯一 PTS 间隔的精确证明（与 ts_pts_vals 的 65 值上限无关）：值 ≥ 2 个、全部落在以 g（锚点 gcd）为间距的格点上、
/// 且 max − min == g × (count − 1)（每个格点恰有一个值；重复值 → 差 0 → g 不变但跨度对不上）→ Some(g)；否则 None。
/// 块顺序 ≠ 显示顺序（B 帧）不影响：只用 min / max / gcd / 计数
fn ts_pts_cadence(g : TsTsSeg) -> Int64? {
  if g.pts_count < 2L || g.pts_gcd <= 0L {
    return None
  }
  if g.pts_count - 1L > 9223372036854775807L / g.pts_gcd {
    return None
  }
  if g.pts_max - g.pts_min == g.pts_gcd * (g.pts_count - 1L) {
    Some(g.pts_gcd)
  } else {
    None
  }
}

///|
/// 正在累计的 PES 被断流打断：帧链也随之断（连续流里少了字节）
fn ts_pes_break(st : TsPidTiming) -> Unit {
  if st.pes_open {
    st.discontinuity = st.discontinuity + 1L
    ts_pes_close(st, broken=true)
    st.ac3_broken = true
  }
}

///|
/// AC-3 帧链（ETSI TS 102 366 4.3.1 / 表 4.13）：把 PID 载荷当连续流，帧边界处期望同步字 0x0B77、其后 CRC1（2 字节）、
/// 第 5 字节的高 2 位 fscod ≠ 3、低 6 位 frmsizecod ≤ 37；首帧头查表定帧长（ac3_frame_words × 2 字节），之后每帧头
/// 查出的帧长必须相同，否则链断；帧头 5 字节不足时跨包先留 ≤ 4 字节残留。任一次不满足 → ac3_broken，之后不再喂。
/// E-AC-3 帧链（ATSC A/52 Annex G / TS 102 366 4.3.2，stream_type 0x87）：帧头 6 字节 = 同步字 0x0B77、strmtyp 2 位
///（须为 0 = 独立子流）、substreamid 3 位、frmsiz 11 位（帧长 = (frmsiz + 1) × 2，逐帧可变）、fscod 2 位（≠ 3 且与首帧相同）、
/// numblkscod 2 位（每帧块数 [1, 2, 3, 6][nb]）、acmod 3 位、lfeon 1 位、bsid 5 位（11–16）；每帧采样 = 块数 × 256 累计到 ac3_samples；
/// 帧头不足 6 字节时跨包先留 ≤ 5 字节残留。任一次不满足 → ac3_broken。
fn ts_ac3_feed(st : TsPidTiming, chunk : BytesView) -> Unit {
  if st.ac3_broken {
    return
  }
  let eac3 = st.stream_type == 0x87
  let hdr_len = if eac3 { 6 } else { 5 }
  let n = chunk.length()
  let mut i = 0
  while i < n {
    if st.ac3_left > 0L {
      let avail = (n - i).to_int64()
      let take = if st.ac3_left < avail { st.ac3_left } else { avail }
      st.ac3_left = st.ac3_left - take
      i = i + take.to_int()
      continue
    }
    // 帧边界：凑帧头（残留 + 本块）
    let need = hdr_len - st.ac3_carry.length()
    if n - i < need {
      st.ac3_carry = st.ac3_carry + chunk[i:n].to_owned()
      return
    }
    let h = st.ac3_carry + chunk[i:i + need].to_owned()
    st.ac3_carry = b""
    i = i + need
    if h[0] != 0x0B || h[1] != 0x77 {
      st.ac3_broken = true
      return
    }
    if eac3 {
      // E-AC-3（4.3.2）：strmtyp 0、frmsiz、fscod、numblkscod、bsid 11–16
      let strmtyp = (h[2].to_int() >> 6) & 0x03
      let frmsiz = ((h[2].to_int() & 0x07) << 8) | h[3].to_int()
      let fscod = (h[4].to_int() >> 6) & 0x03
      let nb = (h[4].to_int() >> 4) & 0x03
      let bsid = h[5].to_int() >> 3
      if strmtyp != 0 || fscod == 3 || bsid < 11 || bsid > 16 {
        st.ac3_broken = true
        return
      }
      if st.ac3_frame_len == 0L {
        st.ac3_frame_len = fscod.to_int64() + 1L // 记首帧 fscod（+1 区分「还没见到」的 0）
      } else if st.ac3_frame_len != fscod.to_int64() + 1L {
        st.ac3_broken = true
        return
      }
      let frame_len = (frmsiz.to_int64() + 1L) * 2L
      if frame_len < 6L {
        st.ac3_broken = true
        return
      }
      let blocks : Int64 = [1, 2, 3, 6][nb].to_int64()
      if st.ac3_samples <= 9223372036854775807L - blocks * 256L {
        st.ac3_samples = st.ac3_samples + blocks * 256L
      } else {
        st.ac3_broken = true
        return
      }
      if st.ac3_frames < 9223372036854775807L {
        st.ac3_frames = st.ac3_frames + 1L
      }
      st.ac3_left = frame_len - 6L
    } else {
      let code = h[4].to_int() & 0x3F
      let fscod = (h[4].to_int() >> 6) & 0x03
      if fscod == 3 || code >= ac3_frame_words.length() {
        st.ac3_broken = true
        return
      }
      let frame_len = ac3_frame_words[code][fscod].to_int64() * 2L
      if st.ac3_frame_len == 0L {
        st.ac3_frame_len = frame_len
      } else if st.ac3_frame_len != frame_len {
        st.ac3_broken = true
        return
      }
      if st.ac3_frames < 9223372036854775807L {
        st.ac3_frames = st.ac3_frames + 1L
      }
      st.ac3_left = frame_len - 5L
    }
  }
}

///|
/// 结束当前段（之后的第一个戳按 next_why 开新段）
fn ts_seg_end(st : TsPidTiming, why~ : String) -> Unit {
  st.next_why = why
  st.pts_raw_last = 0L
  st.dts_raw_last = 0L
}

///|
/// 新段的记录（绑定与开段原因按当时的 PMT / next_why）
fn ts_seg_new(st : TsPidTiming) -> TsTsSeg {
  {
    stream_type: st.stream_type,
    why: if st.segs.length() == 0 && st.next_why == "start" {
      "start"
    } else {
      st.next_why
    },
    pts_count: 0L,
    dts_count: 0L,
    pts_first: 0L,
    pts_last: 0L,
    dts_first: 0L,
    dts_last: 0L,
    wraps: 0L,
    pts_reorder: 0L,
    dts_reorder: 0L,
    pts_before_dts: 0L,
    pts_vals: [],
    pts_vals_overflow: false,
    pts_min: 0L,
    pts_max: 0L,
    pts_anchor: 0L,
    pts_gcd: 0L,
  }
}

///|
/// 当前段：上段已结束（next_why ≠ start）或还没有段 → 开新段。段数封顶后**不再开段也不复用末段**（规范校核①：复用会把新时基的戳
/// 拼进旧段）：next_why 清回 start、segs_overflow 置位、回 None——调用方把这个戳记成 untracked（明确未统计、不报跨度）
fn ts_seg_cur(st : TsPidTiming) -> TsTsSeg? {
  // 封顶过一次就永远不再记（哪怕后面没有新中断：next_why 已清回 start 也不能并进末段）
  if st.segs_overflow {
    return None
  }
  if st.segs.length() == 0 || st.next_why != "start" {
    if st.segs.length() >= ts_timing_max_segs {
      st.segs_overflow = true
      st.next_why = "start"
      return None
    }
    st.segs.push(ts_seg_new(st))
    st.next_why = "start"
  }
  Some(st.segs[st.segs.length() - 1])
}

///|
/// 33 位时间戳解回绕（只在**当前段内**）：与段内上一个原值比，负落差超过半个周期 → 回绕一次；否则按差值平移，负落差记乱序
fn ts_timing_stamp(
  st : TsPidTiming,
  raw : Int64,
  is_pts~ : Bool,
  has_dts~ : Bool = false,
  dts_unw~ : Int64 = 0L,
) -> Unit {
  let g = match ts_seg_cur(st) {
    None => {
      // 段数封顶：明确未统计（不并入末段、不报跨度）
      if is_pts {
        st.untracked_pts = st.untracked_pts + 1L
      } else {
        st.untracked_dts = st.untracked_dts + 1L
      }
      return
    }
    Some(g) => g
  }
  if is_pts {
    if g.pts_count == 0L {
      g.pts_first = raw
      g.pts_last = raw
      st.pts_raw_last = raw
      g.pts_count = 1L
      ts_pts_val_add(g, raw)
      // 流式事实：首点即最小 / 最大 / 锚点，gcd 记 0（还没有差值）
      g.pts_min = raw
      g.pts_max = raw
      g.pts_anchor = raw
      g.pts_gcd = 0L
      if has_dts && raw < dts_unw {
        g.pts_before_dts = g.pts_before_dts + 1L
      }
      return
    }
    let mut delta = raw - st.pts_raw_last
    if delta < 0L && -delta > ts_pts_modulus >> 1 {
      delta = delta + ts_pts_modulus
      g.wraps = g.wraps + 1L
    }
    let unw = g.pts_last + delta
    if delta < 0L {
      g.pts_reorder = g.pts_reorder + 1L
    }
    g.pts_last = unw
    st.pts_raw_last = raw
    g.pts_count = g.pts_count + 1L
    ts_pts_val_add(g, unw)
    // 流式事实：min / max / 锚点 gcd（差值按绝对值）
    if unw < g.pts_min {
      g.pts_min = unw
    }
    if unw > g.pts_max {
      g.pts_max = unw
    }
    let diff = if unw >= g.pts_anchor {
      unw - g.pts_anchor
    } else {
      g.pts_anchor - unw
    }
    g.pts_gcd = if g.pts_gcd == 0L {
      diff
    } else {
      ts_int64_gcd(g.pts_gcd, diff)
    }
    if has_dts && unw < dts_unw {
      g.pts_before_dts = g.pts_before_dts + 1L
    }
  } else {
    if g.dts_count == 0L {
      g.dts_first = raw
      g.dts_last = raw
      st.dts_raw_last = raw
      g.dts_count = 1L
      return
    }
    let mut delta = raw - st.dts_raw_last
    if delta < 0L && -delta > ts_pts_modulus >> 1 {
      delta = delta + ts_pts_modulus
      g.wraps = g.wraps + 1L
    }
    let unw = g.dts_last + delta
    if delta < 0L {
      g.dts_reorder = g.dts_reorder + 1L
    }
    g.dts_last = unw
    st.dts_raw_last = raw
    g.dts_count = g.dts_count + 1L
  }
}

///|
/// 33 位 PTS / DTS：4 位前缀（want：PTS-only '0010' = 2、双戳 PTS '0011' = 3、双戳 DTS '0001' = 1）+
/// 三个 marker 位在第 1 / 3 / 5 字节最低位；任一不对 → None。值 = 3 位 | 15 位 | 15 位（MSB 先行）。
/// 锚点：90000 → 21 00 05 BF 21、0 → 21 00 01 00 01。
fn ts_timing_decode_33(pay : BytesView, at : Int32, want~ : Int32) -> Int64? {
  let b0 = pay[at].to_int()
  let b1 = pay[at + 1].to_int()
  let b2 = pay[at + 2].to_int()
  let b3 = pay[at + 3].to_int()
  let b4 = pay[at + 4].to_int()
  if ((b0 >> 4) & 0xF) != want {
    return None
  }
  if (b0 & 0x01) != 1 || (b2 & 0x01) != 1 || (b4 & 0x01) != 1 {
    return None
  }
  Some(
    (((b0 >> 1) & 7).to_int64() << 30) |
    (b1.to_int64() << 22) |
    ((b2 >> 1).to_int64() << 15) |
    (b3.to_int64() << 7) |
    (b4 >> 1).to_int64(),
  )
}

///|
/// 适配字段里的 PCR（Table 2-6）：PCR_base 33 位 = 前 4 字节 << 1 | 第 5 字节最高位；reserved 6 位（第 5 字节 bit 6..1）必须全 1；
/// PCR_extension 9 位 = 第 5 字节最低位 << 8 | 第 6 字节（规范 2-3：以 300 为模，合法 0..299；≥ 300 由调用方记 pcr_ext_bad）。
/// 锚点：PCR 0 = 00 00 00 00 7E 00。reserved 不对 → None。回 (base, ext)
fn ts_timing_decode_pcr(af : BytesView, at : Int32) -> (Int64, Int64)? {
  let b0 = af[at].to_int()
  let b1 = af[at + 1].to_int()
  let b2 = af[at + 2].to_int()
  let b3 = af[at + 3].to_int()
  let b4 = af[at + 4].to_int()
  let b5 = af[at + 5].to_int()
  if ((b4 >> 1) & 0x3F) != 0x3F {
    return None
  }
  Some(
    (
      (b0.to_int64() << 25) |
      (b1.to_int64() << 17) |
      (b2.to_int64() << 9) |
      (b3.to_int64() << 1) |
      (b4 >> 7).to_int64(),
      ((b4 & 1).to_int64() << 8) | b5.to_int64(),
    ),
  )
}

///|
/// PES 起始包的负载：起始码 / 长度 / '10' / 加扰 / PTS_DTS_flags / 头长 / PTS、DTS（只在本包放得下时读；跨包的头只计数）
fn ts_timing_pes(st : TsPidTiming, pay : BytesView) -> Unit {
  if pay.length() < 3 {
    st.hdr_split = st.hdr_split + 1L
    return
  }
  if !(pay[0].to_int() == 0 && pay[1].to_int() == 0 && pay[2].to_int() == 1) {
    st.non_pes = st.non_pes + 1L
    return
  }
  st.pes_starts = st.pes_starts + 1L
  // 上一个 PES 没被长度闭合就来了新起点：有界的按长度核对
  ts_pes_close(st)
  if pay.length() < 9 {
    st.hdr_split = st.hdr_split + 1L
    return
  }
  let len = (pay[4].to_int() << 8) | pay[5].to_int()
  let f1 = pay[6].to_int()
  if ((f1 >> 6) & 3) != 2 {
    st.bad_flags = st.bad_flags + 1L
    return
  }
  if ((f1 >> 4) & 3) != 0 {
    st.scrambled = st.scrambled + 1L
    return
  }
  let ptf = (pay[7].to_int() >> 6) & 3
  let hdl = pay[8].to_int()
  // PTS-only 前缀 '0010'；双戳 PTS '0011' / DTS '0001'
  let need = if ptf == 2 { 5 } else if ptf == 3 { 10 } else { 0 }
  if ptf == 1 || hdl < need {
    st.bad_flags = st.bad_flags + 1L
    return
  }
  if ptf != 0 && pay.length() < 9 + need {
    st.hdr_split = st.hdr_split + 1L
    return
  }
  st.pes_hdr = 9L + hdl.to_int64()
  // AC-3（stream_type 0x81）/ E-AC-3（0x87）帧：PES 头之后的帧数据交给连续流扫描器（帧可以跨 PES / 跨包）
  if (st.stream_type == 0x81 || st.stream_type == 0x87) &&
    st.pes_hdr > 0L &&
    pay.length() > st.pes_hdr.to_int() {
    ts_ac3_feed(st, pay[st.pes_hdr.to_int():pay.length()])
  }
  let mut has_dts : Bool = false
  let mut dts_unw : Int64 = 0L
  if ptf == 0 {
    st.no_pts = st.no_pts + 1L
  } else {
    let pts_ok = ts_timing_decode_33(pay, 9, want=if ptf == 3 { 3 } else { 2 })
    let dts_ok = if ptf == 3 {
      ts_timing_decode_33(pay, 14, want=1)
    } else {
      None
    }
    if pts_ok is None || (ptf == 3 && dts_ok is None) {
      st.bad_flags = st.bad_flags + 1L
      return
    }
    // 双戳：DTS 先记，但 PTS 与 DTS 必须落在同一段里（段按 DTS 戳开，PTS 接着写进同一段）
    if ptf == 3 {
      match dts_ok {
        Some(d) => ts_timing_stamp(st, d, is_pts=false)
        None => ()
      }
      has_dts = true
      match ts_seg_cur(st) {
        Some(g) => dts_unw = g.dts_last
        None => ()
      }
    }
    match pts_ok {
      Some(p) => ts_timing_stamp(st, p, is_pts=true, has_dts~, dts_unw~)
      None => ()
    }
  }
  // 跨包累计：有界按声明长度核对，无界到下一个起点闭合
  st.pes_open = true
  st.pes_got = pay.length().to_int64()
  if len > 0 {
    st.pes_bounded = true
    st.pes_need = len.to_int64() + 6L
    if st.pes_got >= st.pes_need {
      ts_pes_close(st)
    }
  } else {
    st.unbounded = st.unbounded + 1L
  }
}

///|
/// 时基中断点（含新时基第一个 PCR 的那一包）：节目 g 开新 PCR 段，节目下所有唯一绑定的 ES PID 结束当前段（之后的戳按 time_base 开新段）
fn ts_timing_time_base_break(t : TsTiming, g : TsProgTiming) -> Unit {
  if g.pcr_overflow || g.segs.length() >= ts_timing_max_segs {
    // 段数封顶：不再细分、也不覆盖末段——之后的 PCR 只记未统计（规范校核①）
    g.pcr_overflow = true
    g.base_changes = g.base_changes + 1L
  } else {
    g.segs.push({
      pid: g.pcr_pid,
      why: "time_base",
      count: 0L,
      first: 0L,
      last: 0L,
      wraps: 0L,
    })
    g.base_changes = g.base_changes + 1L
  }
  // 规范 2210–2211：一次中断之后，新时基至少要收到两个 PCR 才允许下一次中断——只对「上一次中断后的那一段」核（首次中断不受此限）
  if g.base_changes >= 2 && g.segs.length() >= 2 {
    let prev = g.segs[g.segs.length() - 2]
    if prev.count < 2L {
      g.disc_too_close = g.disc_too_close + 1L
    }
  }
  g.pcr_raw_last = 0L
  for s in t.pids {
    if s.bound &&
      s.prog_number == g.number &&
      s.prog_tsid == g.tsid &&
      s.segs.length() > 0 {
      ts_seg_end(s, why="time_base")
    }
  }
}

///|
/// 节目 g 在 PID 上的 PCR 事件归属条目（有效或坏都算一次「出现」；首次出现时新建，按首次出现顺序）。
/// 标签按这些条目分组：换 PCR_PID 前后各一条，只有坏值的 PID 也有自己的诊断
fn ts_timing_pcr_pid_entry(g : TsProgTiming, pid : Int32) -> TsPcrPidBad? {
  for e in g.pcr_pids {
    if e.pid == pid {
      return Some(e)
    }
  }
  // 条目封顶：不再新建（之后新 PID 上的坏值记 untracked，不串到别的 PID；有效 PCR 照走段逻辑）
  if g.pcr_pids.length() >= ts_timing_max_pcr_pids {
    g.pcr_pids_overflow = true
    return None
  }
  g.pcr_pids.push({ pid, bad: 0L, ext_bad: 0L, valid: 0L, })
  Some(g.pcr_pids[g.pcr_pids.length() - 1])
}

///|
/// 节目 g 在 PID 上有没有 PCR 事件（条目里的，或条目封顶后只进了段的）：分组与「共用」判定都用它，口径一致
fn ts_timing_prog_has_pid(g : TsProgTiming, pid : Int32) -> Bool {
  for e in g.pcr_pids {
    if e.pid == pid {
      return true
    }
  }
  for sg in g.segs {
    if sg.pid == pid {
      return true
    }
  }
  false
}

///|
/// 一个 PCR 值到达（PID = 节目 g 当时的 PCR_PID）。PCR_extension 以 300 为模（规范 2-3，最大 299）：ext ≥ 300 是坏 PCR——
/// 只记 pcr_ext_bad（按当时的 PID 归属），base 不进有效 PCR 的计数 / 首末 / 跨度，也不消费时基断点（等待位留给下一个有效 PCR）
fn ts_timing_pcr(
  t : TsTiming,
  g : TsProgTiming,
  base : Int64,
  ext~ : Int64,
  // 收到这个 PCR 的 PID（走包路径必给 = 当时 PMT 的 PCR_PID；白盒直调省略 = 节目当前 PCR_PID）
  pid? : Int32,
) -> Unit {
  if g.number < 0 {
    // sink：节目条目已封顶，这个节目的 PCR 明确未统计
    t.pcr_dropped = t.pcr_dropped + 1L
    return
  }
  let ent = ts_timing_pcr_pid_entry(g, pid.unwrap_or(g.pcr_pid))
  if ext >= 300L {
    g.pcr_ext_bad = g.pcr_ext_bad + 1L
    match ent {
      Some(e) => e.ext_bad = e.ext_bad + 1L
      None => g.pcr_ext_bad_untracked = g.pcr_ext_bad_untracked + 1L
    }
    return
  }
  // 有效 PCR（含段数封顶后没进段的）：标签据此区分「没有有效值」与「有效值未进段」（条目封顶后新 PID 没有 entry：段照记）
  match ent {
    Some(e) => e.valid = e.valid + 1L
    None => ()
  }
  if g.disc_pending {
    g.disc_pending = false
    ts_timing_time_base_break(t, g)
    g.pcr_count = g.pcr_count + 1L
    g.have_pcr = true
    if g.pcr_overflow {
      g.pcr_untracked = g.pcr_untracked + 1L
      return
    }
    let cur = g.segs[g.segs.length() - 1]
    cur.count = 1L
    cur.first = base
    cur.last = base
    g.pcr_raw_last = base
    return
  }
  if !g.have_pcr {
    // 关门 / 换 PCR_PID 后的第一个 PCR 另起一段（why = why_next）；段数已封顶 → 不追加、只记未统计
    //（ts_timing_joint2：初版这里直接 push，借换 PCR_PID 能绕过 64 段上限）
    if g.pcr_overflow || g.segs.length() >= ts_timing_max_segs {
      g.pcr_overflow = true
      g.pcr_untracked = g.pcr_untracked + 1L
      g.pcr_count = g.pcr_count + 1L
      g.have_pcr = true
      return
    }
    let why = g.why_next
    g.why_next = "start"
    g.segs.push({
      pid: g.pcr_pid,
      why,
      count: 1L,
      first: base,
      last: base,
      wraps: 0L,
    })
    g.pcr_raw_last = base
    g.pcr_count = g.pcr_count + 1L
    g.have_pcr = true
    return
  }
  g.pcr_count = g.pcr_count + 1L
  if g.pcr_overflow {
    g.pcr_untracked = g.pcr_untracked + 1L
    return
  }
  let cur = g.segs[g.segs.length() - 1]
  let mut delta = base - g.pcr_raw_last
  if delta < 0L && -delta > ts_pts_modulus >> 1 {
    delta = delta + ts_pts_modulus
    cur.wraps = cur.wraps + 1L
  }
  cur.last = cur.last + delta
  g.pcr_raw_last = base
  cur.count = cur.count + 1L
}

///|
/// 一个 TS 包（单遍，在 PSI 处理这个包**之前**调用：绑定状态 = 到此为止的 PAT/PMT）
fn ts_timing_packet(pkt : BytesView, layout : TsLayout) -> Unit {
  let t = layout.timing
  let b1 = pkt[1].to_int()
  let pid = ((b1 & 0x1F) << 8) | pkt[2].to_int()
  if pid == ts_pid_null {
    t.null_pkts = t.null_pkts + 1L
    return
  }
  // 先把节目条目与到此为止的 PMT 对齐（换节目 / 换版 / 换 PCR_PID：撤销受影响的 ES、断旧段）——不依赖该 PID 自己来包
  ts_timing_sync_programs(t, layout)
  let pusi = (b1 & 0x40) != 0
  let b3 = pkt[3].to_int()
  let tei = (b1 & 0x80) != 0
  let tsc = (b3 >> 6) & 0x03
  let afc = (b3 >> 4) & 0x03
  let cc = b3 & 0x0F
  let (kind, stype, prog) = ts_timing_classify(layout, pid)
  // 这个 PID 是哪些节目的 PCR_PID（按到此为止的 PMT；共用 PCR 的两节目都算；没有 → 空表）
  let pcr_progs : Array[Int32] = []
  for i, p in layout.programs {
    if p.version >= 0 && p.pcr_pid == pid && p.pcr_pid != ts_pid_null {
      pcr_progs.push(i)
    }
  }
  // 包到时才看得出的映射变更：PID 条目已存在但归属 / 类型变了（复用为别的类型 / 改绑别的节目 / 歧义↔唯一）
  // → 结束当前段，之后的戳按 remap 开新段。被 sync 撤销过的（rebind）再绑回来不重复计
  match ts_timing_pid_existing(t, pid) {
    Some(s) => {
      let now_tracked = kind == 1 || kind == 2
      // 归属按节目号 + tsid 比（同节目在 PAT 里重排 → 下标变了也不算变化）
      let mut cur_number = -1
      if (kind == 1 || kind == 2) &&
        prog >= 0 &&
        prog < layout.programs.length() {
        cur_number = layout.programs[prog].number
      }
      let moved = kind == 1 &&
        (
          s.stream_type != stype ||
          s.prog_number != cur_number ||
          s.prog_tsid != layout.tsid
        )
      // 撤销后接回来（sync 已计 remap、段已结束）：同一次映射变化不重复计
      let changed = if s.rebind && !s.bound && now_tracked {
        false
      } else {
        s.bound != now_tracked || moved
      }
      if changed {
        t.remaps = t.remaps + 1L
        ts_pes_break(s)
        if s.segs.length() > 0 {
          ts_seg_end(s, why="remap")
        }
        t.cc_last[pid] = -1
        t.dup_seen[pid] = false
      }
      s.bound = now_tracked
      s.rebind = false
      if kind == 1 || kind == 2 {
        s.stream_type = stype
        s.prog_number = cur_number
        s.prog_tsid = layout.tsid
      }
    }
    None => ()
  }
  let bound = kind == 1 || kind == 2
  let st = if bound {
    let s = ts_timing_pid(t, pid, stream_type=stype)
    // 歧义（kind 2）也记首个归属的节目号：之后 sync 才不会把它当成「换了节目」误撤销
    if prog >= 0 && prog < layout.programs.length() {
      s.prog_number = layout.programs[prog].number
      s.prog_tsid = layout.tsid
    }
    Some(s)
  } else {
    None
  }
  // 任何不可信包（TEI / afc=00 / 适配字段非法 / TS 加扰 / 适配字段中断）都让「上一包」失效：之后同 CC 的包不算重复（规范校核③）
  if tei || afc == 0 {
    t.error_pkts = t.error_pkts + 1L
    t.cc_last[pid] = -1
    t.dup_seen[pid] = false
    match st {
      Some(s) => {
        s.packets = s.packets + 1L
        ts_pes_break(s)
      }
      None => ()
    }
    return
  }
  let mut pay_start = 4
  let mut has_payload = afc == 1 || afc == 3
  let mut af_discontinuity = false
  if afc == 2 || afc == 3 {
    let afl = pkt[4].to_int()
    // h222 2.4.3.5（2181–2184）：afc=10 时 adaptation_field_length 必须恰 183；afc=11 时 0..182。
    // 结构不合规 = 坏包：不读标志（里面的 discontinuity / PCR 位一概不算）、不设 / 消费时基断点、不算 PCR、不续拼、清旧连续性（规范校核③勘误）
    if (afc == 2 && afl != 183) || (afc == 3 && afl > 182) {
      t.error_pkts = t.error_pkts + 1L
      t.cc_last[pid] = -1
      t.dup_seen[pid] = false
      match st {
        Some(s) => {
          s.packets = s.packets + 1L
          ts_pes_break(s)
        }
        None => ()
      }
      return
    }
    if afl > 0 {
      let flags = pkt[5].to_int()
      if (flags & 0x80) != 0 {
        af_discontinuity = true
        // PCR_PID 上的 discontinuity_indicator = 系统时基中断（2196–2209）：含新 PCR 的那一包是中断点——
        // 指示位与 PCR 可以同包（2207），所以先置等待位再解 PCR；共用 PCR_PID 的每个节目都置
        for pp in pcr_progs {
          t.pcr_discontinuity_ind = t.pcr_discontinuity_ind + 1L
          ts_timing_prog(t, layout, pp).disc_pending = true
        }
      }
      // PCR 在适配字段里（flag 0x10）：紧随 flags 之后 6 字节（afc=10 无负载 / afc=11 长 183 占满 都允许带 PCR）；
      // 长度不够或 reserved 非全 1 → pcr_bad；ext ≥ 300 → pcr_ext_bad（整个 PCR 不计入有效值）。只在合法长度的适配字段里解。
      // 坏值按当时的 PID 归属（ts_clock3）：不带给换版后的新 PCR_PID、也不挂回旧 PID
      if (flags & 0x10) != 0 && pcr_progs.length() > 0 {
        if afl >= 7 {
          match ts_timing_decode_pcr(pkt, 6) {
            Some(pair) => {
              let (base, ext) = pair
              for pp in pcr_progs {
                ts_timing_pcr(
                  t,
                  ts_timing_prog(t, layout, pp),
                  base,
                  ext~,
                  pid~,
                )
              }
            }
            None =>
              for pp in pcr_progs {
                let g = ts_timing_prog(t, layout, pp)
                g.pcr_bad = g.pcr_bad + 1L
                if g.number >= 0 {
                  match ts_timing_pcr_pid_entry(g, pid) {
                    Some(e) => e.bad = e.bad + 1L
                    None => g.pcr_bad_untracked = g.pcr_bad_untracked + 1L
                  }
                }
              }
          }
        } else {
          for pp in pcr_progs {
            let g = ts_timing_prog(t, layout, pp)
            g.pcr_bad = g.pcr_bad + 1L
            if g.number >= 0 {
              match ts_timing_pcr_pid_entry(g, pid) {
                Some(e) => e.bad = e.bad + 1L
                None => g.pcr_bad_untracked = g.pcr_bad_untracked + 1L
              }
            }
          }
        }
      }
    }
    if afl == 183 {
      has_payload = false
    } else {
      pay_start = 5 + afl
    }
  }
  if af_discontinuity {
    if pcr_progs.length() == 0 {
      // 非 PCR_PID 上的 = CC 中断（2217–2228）：只作废正在累计的 PES，不动时基（PCR_PID 上的已在上面记过）
      t.es_discontinuity_ind = t.es_discontinuity_ind + 1L
    }
    // 两种都作废正在累计的 PES（含仅适配字段包）；上一包失效（之后同 CC 不算重复）
    t.cc_last[pid] = -1
    t.dup_seen[pid] = false
    match st {
      Some(s) => ts_pes_break(s)
      None => ()
    }
  }
  // 非 PCR_PID 上指示位不得连续三包置位（2227–2228）：按 PID 记连续数，第三包起记异常（TEI / afc=0 包在上面已返回，不计入连续）
  if pcr_progs.length() == 0 {
    if af_discontinuity {
      t.disc_run[pid] = t.disc_run[pid] + 1
      if t.disc_run[pid] >= 3 {
        t.disc_three_row = t.disc_three_row + 1L
      }
    } else {
      t.disc_run[pid] = 0
    }
  } else {
    t.disc_run[pid] = 0
  }
  if kind == 0 || kind == 3 {
    // 映射撤销 / 换版 / 改作 PSI：这个 PID 之前若是绑定着开了一段，作废（不按长度核对）
    let idx = t.pid_index[pid]
    if idx >= 0 {
      ts_pes_break(t.pids[idx])
    }
    if kind == 0 {
      t.psi_pkts = t.psi_pkts + 1L
    } else {
      t.unmapped_pkts = t.unmapped_pkts + 1L
    }
    return
  }
  let s = st.unwrap()
  s.packets = s.packets + 1L
  if kind == 2 {
    t.ambiguous_pkts = t.ambiguous_pkts + 1L
    s.ambiguous = true
    ts_pes_break(s)
    return
  }
  if tsc != 0 {
    t.scrambled = t.scrambled + 1L
    s.scrambled = s.scrambled + 1L
    ts_pes_break(s)
    t.cc_last[pid] = -1
    t.dup_seen[pid] = false
    return
  }
  if !has_payload {
    // 只有适配字段：连续计数不前进、对 PES 累计无贡献
    return
  }
  let pay = pkt[pay_start:ts_packet_len].to_owned()
  // 重复判定（规范 2090–2093）：同 CC 同 PUSI 且负载逐字节相等 → 原样重复只许一次；第二次（第三个同 CC 包）不是正常重复 → dup_extra
  let last = t.cc_last[pid]
  let mut dup = false
  if last >= 0 {
    if cc == last {
      if pusi == t.pusi_last[pid] && pay == t.pay_last[pid] {
        if t.dup_seen[pid] {
          t.dup_extra = t.dup_extra + 1L
          ts_pes_break(s)
        } else {
          t.duplicates = t.duplicates + 1L
          t.dup_seen[pid] = true
        }
        dup = true
      } else {
        t.dup_conflicts = t.dup_conflicts + 1L
        t.dup_seen[pid] = false
        ts_pes_break(s)
      }
    } else if cc != ((last + 1) & 0x0F) {
      // CC 跳号（库策略沿 V：discontinuity_indicator 置位的包也照记——规范只说「可以不连续」，这里只记事实）
      t.cc_jumps = t.cc_jumps + 1L
      t.dup_seen[pid] = false
      ts_pes_break(s)
    } else {
      t.dup_seen[pid] = false
    }
  }
  if !dup {
    t.cc_last[pid] = cc
    t.pusi_last[pid] = pusi
    t.pay_last[pid] = pay
  } else {
    return
  }
  if pusi {
    ts_timing_pes(s, pay)
  } else if s.pes_open {
    s.pes_got = s.pes_got + pay.length().to_int64()
    if (s.stream_type == 0x81 || s.stream_type == 0x87) &&
      s.pes_hdr > 0L &&
      !s.ac3_broken {
      ts_ac3_feed(s, pay)
    }
    if s.pes_bounded && s.pes_got >= s.pes_need {
      ts_pes_close(s)
    }
  }
}

///|
/// 收尾：还没闭合的 PES 按「文件到此为止」闭合（不按长度核对）；覆盖完整性按 bytes_seen 对 size 定
fn ts_timing_finish(layout : TsLayout, size : Int64) -> Unit {
  let t = layout.timing
  for s in t.pids {
    ts_pes_close(s)
  }
  if size <= 0L {
    t.coverage_full = true
    if t.stop == "running" {
      t.stop = "complete"
    }
    return
  }
  if t.bytes_seen >= size || t.stop == "trailing" {
    t.coverage_full = true
    if t.stop == "running" {
      t.stop = "complete"
    }
  } else if t.stop == "running" {
    t.stop = "truncated"
  }
}

///|
/// tsid 的 16 位十六进制（0x + 4 位；ts_hex_pid 是按 13 位 PID 掩的，不能用）
fn ts_timing_hex16(v : Int32) -> String {
  let sb = StringBuilder()
  sb.write_char('0')
  sb.write_char('x')
  for sh in [12, 8, 4, 0] {
    sb.write_char(ts_hex_digit((v >> sh) & 0x0F))
  }
  sb.to_string()
}

///|
/// 段内时间戳事实（单段 / 多段共用拼法）：pts C (first F, last L, span S tick 90 kHz)
fn ts_seg_pts(g : TsTsSeg) -> String {
  "pts " +
  g.pts_count.to_string() +
  " (first " +
  g.pts_first.to_string() +
  ", last " +
  g.pts_last.to_string() +
  ", span " +
  (g.pts_last - g.pts_first).to_string() +
  " tick 90 kHz"
}

///|
/// 段内 DTS 事实
fn ts_seg_dts(g : TsTsSeg) -> String {
  if g.dts_count > 0L {
    ", dts " +
    g.dts_count.to_string() +
    " (first " +
    g.dts_first.to_string() +
    ", last " +
    g.dts_last.to_string() +
    ")"
  } else {
    ", dts none"
  }
}

///|
/// 标签（严格命名；不改既有 PSI 标签）：ts_packet_stats 一条 + 有 PCR 的节目一条 `pcr <pid>` + 每个有包的绑定 / 歧义 PID 一条 `pes <pid>`
fn ts_timing_tags(layout : TsLayout, file_size~ : Int64) -> Array[Tag] {
  let t = layout.timing
  let out : Array[Tag] = []
  let step = if layout.m2ts { "192" } else { "188" }
  let mut v = ""
  if t.coverage_full {
    v = v +
      "packets " +
      t.packets.to_string() +
      " (" +
      step +
      " bytes), null " +
      t.null_pkts.to_string()
  } else {
    v = v +
      "packets_scanned " +
      t.packets.to_string() +
      " (" +
      step +
      " bytes; total unknown, coverage prefix " +
      t.bytes_seen.to_string() +
      "/" +
      file_size.to_string() +
      " bytes, stop " +
      t.stop +
      "), null " +
      t.null_pkts.to_string()
  }
  v = v +
    ", error " +
    t.error_pkts.to_string() +
    ", scrambled " +
    t.scrambled.to_string() +
    ", duplicate " +
    t.duplicates.to_string() +
    ", dup_conflict " +
    t.dup_conflicts.to_string() +
    ", cc_jump " +
    t.cc_jumps.to_string() +
    ", psi " +
    t.psi_pkts.to_string() +
    ", unmapped " +
    t.unmapped_pkts.to_string() +
    ", ambiguous " +
    t.ambiguous_pkts.to_string()
  if t.es_discontinuity_ind > 0L || t.pcr_discontinuity_ind > 0L {
    v = v +
      ", discontinuity_indicator " +
      (t.es_discontinuity_ind + t.pcr_discontinuity_ind).to_string() +
      " (es " +
      t.es_discontinuity_ind.to_string() +
      ", pcr " +
      t.pcr_discontinuity_ind.to_string() +
      ")"
  }
  if t.remaps > 0L {
    v = v + ", remap " + t.remaps.to_string()
  }
  if t.disc_three_row > 0L {
    v = v + ", disc_three_in_row " + t.disc_three_row.to_string()
  }
  // 第三个同 CC 同内容包（规范 2090–2093 只许重复一次）：不是正常重复，单列
  if t.dup_extra > 0L {
    v = v + ", dup_extra " + t.dup_extra.to_string()
  }
  // 节目条目封顶（ts_timing_max_progs）后，新节目的 PCR 没进任何条目（明确未统计）
  if t.pcr_dropped > 0L {
    v = v + ", pcr_dropped " + t.pcr_dropped.to_string()
  }
  if t.trailing_bytes > 0L {
    v = v + ", trailing " + t.trailing_bytes.to_string() + " bytes"
  }
  if t.bad_sync > 0L {
    v = v + ", bad_sync " + t.bad_sync.to_string()
  }
  if t.coverage_full {
    v = v + ", coverage full"
  }
  out.push({ key: "ts_packet_stats", value: v, })
  // PCR 标签：给有过 PCR 事件（有效或坏）的节目。按 PCR 事件首次出现的 PID 分组出标签（PMT 换版改 PCR_PID 后新旧 PID 各一条；
  // 只有坏值的 PID 也有一条自己的诊断，不捏造有效时钟）；多节目共用一个 PCR_PID 时同 key 会重复 → key 后缀 " program N"（只在共用时）
  for g in t.progs {
    if g.pcr_pids.length() == 0 {
      continue
    }
    let groups : Array[Int32] = []
    for e in g.pcr_pids {
      groups.push(e.pid)
    }
    // 条目封顶后新 PID 上仍有有效 PCR 进了段：那些 PID 也要有自己的标签（按段来源补在后面，总数仍 ≤ 条目上限 + 段上限）
    for sg in g.segs {
      let mut present = false
      for q in groups {
        if q == sg.pid {
          present = true
        }
      }
      if !present {
        groups.push(sg.pid)
      }
    }
    for gp in groups {
      let gs : Array[TsPcrSeg] = []
      let mut tracked = 0L
      let mut total_wraps = 0L
      for sg in g.segs {
        if sg.pid == gp {
          gs.push(sg)
          tracked = tracked + sg.count
          total_wraps = total_wraps + sg.wraps
        }
      }
      // 本 PID 自己的计数（按当时归属；没条目 = 0）
      let mut own_bad = 0L
      let mut own_ext_bad = 0L
      let mut own_valid = 0L
      for e in g.pcr_pids {
        if e.pid == gp {
          own_bad = e.bad
          own_ext_bad = e.ext_bad
          own_valid = e.valid
        }
      }
      let last_group = gp == groups[groups.length() - 1]
      // 这个 PID 是不是多个有 PCR 事件的节目共用的 → key 加节目号区分；换过 tsid 的同号节目再加 tsid 区分。
      // 判定用完整分组口径（条目 ∪ 段）：条目封顶后只进了段的 PID 也算，否则两节目会同 key 不可区分
      let mut shared = 0
      let mut same_number = 0
      for og in t.progs {
        if og.pcr_pids.length() == 0 && og.segs.length() == 0 {
          continue
        }
        if ts_timing_prog_has_pid(og, gp) {
          shared = shared + 1
          if og.number == g.number {
            same_number = same_number + 1
          }
        }
      }
      let key = if shared > 1 {
        if same_number > 1 {
          "pcr " +
          ts_hex_pid(gp) +
          " program " +
          g.number.to_string() +
          " tsid " +
          ts_timing_hex16(g.tsid)
        } else {
          "pcr " + ts_hex_pid(gp) + " program " + g.number.to_string()
        }
      } else {
        "pcr " + ts_hex_pid(gp)
      }
      let mut p = "program " +
        g.number.to_string() +
        ", pcr " +
        tracked.to_string()
      // 本 PID 组内的时基中断数 = 组内 why = time_base 的段数（换 PCR_PID / 节目关门再开都不算时基中断）
      let mut tb = 0
      for sg in gs {
        if sg.why == "time_base" {
          tb = tb + 1
        }
      }
      if gs.length() == 0 {
        // 只有坏值的 PID：没有有效读数就不出 first / last / span / 时基中断数 / 回绕（不捏造时钟、时长）；
        // 有效值来过但段数已封顶没进段的：如实说未进段
        if own_valid > 0L {
          p = p + " (PCR untracked: segments overflow)"
        } else {
          p = p + " (no valid PCR on this pid)"
        }
      } else if gs.length() == 1 {
        let sg = gs[0]
        p = p +
          " (first " +
          sg.first.to_string() +
          ", last " +
          sg.last.to_string() +
          ", span " +
          (sg.last - sg.first).to_string() +
          " tick 90 kHz; span is not duration)"
      } else {
        // 组里的段不全由时基中断开的（有换 PCR_PID / 节目关门再开）→ 说「segments」并把开段原因标出来；全是中断 → 「time bases」
        p = p +
          " in " +
          gs.length().to_string() +
          (if tb == gs.length() - 1 { " time bases (" } else { " segments (" })
        for i, sg in gs {
          if i > 0 {
            p = p + "; "
          }
          p = p +
            "base " +
            (i + 1).to_string() +
            (if i > 0 && sg.why != "time_base" {
              " (" + sg.why + ")"
            } else {
              ""
            }) +
            ": pcr " +
            sg.count.to_string() +
            " (first " +
            sg.first.to_string() +
            ", last " +
            sg.last.to_string() +
            ", span " +
            (sg.last - sg.first).to_string() +
            " tick 90 kHz)"
        }
        p = p + "; spans are not duration)"
      }
      // 本 PID 组内的时基中断数 = 组内 why = time_base 的段数（换 PCR_PID / 节目关门再开都不算时基中断）；只有坏值的组不出
      if gs.length() > 0 {
        p = p + ", time_base_changes " + tb.to_string()
      }
      if total_wraps > 0L {
        p = p + ", wraps " + total_wraps.to_string()
      }
      // 坏值按本 PID 当时的归属出（ts_clock3：不再只挂最后一组）
      if own_bad > 0L {
        p = p + ", pcr_bad " + own_bad.to_string()
      }
      // PCR_extension ≥ 300（规范 2-3 以 300 为模）：整个 PCR 不计入有效值、异常单列（挂在当时收到它的 PID 上）
      if own_ext_bad > 0L {
        p = p + ", pcr_ext_bad " + own_ext_bad.to_string()
      }
      // PMT 换版改了 PCR_PID：新 PID 的第一个 PCR 另起一段、不复用旧 PID 的 PCR
      if g.pcr_pid_changes > 0L && last_group {
        p = p + ", pcr_pid_changes " + g.pcr_pid_changes.to_string()
      }
      if g.disc_too_close > 0L {
        p = p + ", disc_too_close " + g.disc_too_close.to_string()
      }
      // 段数封顶：之后的 PCR 没进任何段（明确未统计）
      if g.pcr_overflow && last_group {
        p = p +
          ", pcr segments overflow " +
          ts_timing_max_segs.to_string() +
          " (untracked " +
          g.pcr_untracked.to_string() +
          "; later time bases not spanned)"
      }
      // PCR_PID 条目封顶：之后新 PID 上的坏值没归到任何 PID（不串名；明确未统计）
      if g.pcr_pids_overflow && last_group {
        p = p +
          ", pcr_pids overflow " +
          ts_timing_max_pcr_pids.to_string() +
          " (untracked bad " +
          g.pcr_bad_untracked.to_string() +
          ", ext_bad " +
          g.pcr_ext_bad_untracked.to_string() +
          ")"
      }
      out.push({ key, value: p, })
    }
  }
  for st in t.pids {
    if st.packets == 0L {
      continue
    }
    let mut total_pts = 0L
    let mut total_dts = 0L
    let mut total_wraps = 0L
    let mut total_pr = 0L
    let mut total_dr = 0L
    let mut total_pbd = 0L
    for g in st.segs {
      total_pts = total_pts + g.pts_count
      total_dts = total_dts + g.dts_count
      total_wraps = total_wraps + g.wraps
      total_pr = total_pr + g.pts_reorder
      total_dr = total_dr + g.dts_reorder
      total_pbd = total_pbd + g.pts_before_dts
    }
    let mut p = "stream_type 0x" +
      ts_hex2(st.stream_type) +
      ", packets " +
      st.packets.to_string() +
      ", pes_starts " +
      st.pes_starts.to_string() +
      ", no_pts " +
      st.no_pts.to_string() +
      ", non_pes " +
      st.non_pes.to_string() +
      ", hdr_split " +
      st.hdr_split.to_string() +
      ", bad_flags " +
      st.bad_flags.to_string() +
      ", scrambled " +
      st.scrambled.to_string() +
      ", discontinuity " +
      st.discontinuity.to_string() +
      ", len_mismatch " +
      st.len_mismatch.to_string() +
      ", unbounded " +
      st.unbounded.to_string()
    if st.ambiguous {
      p = p + ", ambiguous (not parsed)"
    } else if total_pts == 0L {
      p = p + ", pts none, dts none"
    } else if st.segs.length() == 1 {
      let g = st.segs[0]
      p = p + ", " + ts_seg_pts(g) + "; span is not duration)" + ts_seg_dts(g)
    } else {
      // 多段：逐段并列、不求和；每段标开段原因与当时的 stream_type
      p = p +
        ", pts " +
        total_pts.to_string() +
        " in " +
        st.segs.length().to_string() +
        " segments ("
      for i, g in st.segs {
        if i > 0 {
          p = p + "; "
        }
        p = p +
          "seg " +
          (i + 1).to_string() +
          " (" +
          g.why +
          ", stream_type 0x" +
          ts_hex2(g.stream_type) +
          "): " +
          ts_seg_pts(g) +
          ts_seg_dts(g) +
          ", wraps " +
          g.wraps.to_string()
      }
      p = p + "; spans are not duration, segments not summed)"
      if total_dts > 0L {
        p = p + ", dts " + total_dts.to_string()
      }
    }
    if !st.ambiguous {
      p = p +
        ", wraps " +
        total_wraps.to_string() +
        ", pts_reorder " +
        total_pr.to_string() +
        ", dts_reorder " +
        total_dr.to_string() +
        ", pts_before_dts " +
        total_pbd.to_string()
    }
    if st.segs_overflow {
      // 段数封顶：之后的戳没进任何段（明确未统计：不并入末段、不报跨度）
      p = p +
        ", segments overflow " +
        ts_timing_max_segs.to_string() +
        " (untracked pts " +
        st.untracked_pts.to_string() +
        ", dts " +
        st.untracked_dts.to_string() +
        "; later time bases not spanned)"
    }
    out.push({ key: "pes " + ts_hex_pid(st.pid), value: p, })
  }
  out
}

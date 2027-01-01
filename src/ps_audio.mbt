///|
// PS 无 PSM 的 0xBD 子流 AC-3 音轨（私有）：H.222.0 对 0xBD（private_stream_1）负载里子流号之后
// 那 3 字节不作规定（本地原文 :3473），DVD 约定本地无原文 → 「子流号 + 3 字节」只当**候选布局**，逐包用 AC-3 帧链自洽来验证。
// 两处复核修正：(a) 取证读量除本地上限 / ProbeBudget 外，还要受「走包 + 取证合计」的全局 ps_max_reads（4096 次）/
// ps_max_bytes（4 MiB）约束——音频只许用走包剩下的，调用前先查、不超读、不碰 layout 计数；(b) 跨包补齐的帧头报错按**起始包**记
// （a.pend_at），不按续包；前缀错误仍报本包。
// 两段式（复核要求：音频取证不得挤占走包预算、不得给全局置假 capped / truncated）：
//   ① 走包时（ps_pes_packet）只记每个合法未加扰 0xBD 包的位置 / 负载长（有界），不读任何负载字节；
//   ② 走包完整结束后（ps_walk 末尾）且仍有剩余预算，才按记录的位置只读「4 字节前缀 + 每个帧起点 8 字节帧头」（按帧长跳、不搜同步字、
//      不读帧体、不重走文件），用自己的读量计数（ps_audio_reads / bytes）与 probe_read_window 直读——不经 ps_ensure，不碰 layout 的
//      reads / bytes / capped / budget_out / truncated；预算不够只放弃音轨。
// 帧链验证：同一子流顺序拼接；每个帧头用既有 ac3_parse_ac3_head（ETSI TS 102 366 4.4.1）核同步 0B77 与参数稳定
// （fscod / frmsizecod / bsid / acmod / lfe → 帧长 / 采样率 / 声道全同）；续包之后的首个新帧位置必须 = 候选 offset 字段（bytes2–3 大端）− 1
// （无新帧时 offset = 负载长 − 3 → 等于音频长度 + 1），byte1 必须 = 本包起帧数；流结束（走包完整）时最后一帧必须恰好吃尽最后一个音频字节，
// 且至少 2 帧。证据基准：vob_headers1 §3 对样本 mpeg2_ac3_vob.vob 的 25 包 63 帧 48384 字节手算（offset 25 项逐个同）。
// 只出有直接字节依据的字段：id 0xBD、编码 ac3（由帧头同步 + 结构证明，不由 stream_type）、采样率 / 声道（帧头）、codec_id 记子流原值；
// 码率 / 名义码率 / 帧数都不进轨字段（帧数只进诊断标签）。
// ps_audio_clock1：走包完整 + 帧链完整闭合（state 1）且终止码之后没有字节（layout.end_tail 假）→ 每声道源采样数 = 帧数 × 每帧块数 ×
// ac3_samples_per_block（AC-3 固定 6 块 × 256 = 1536，参数稳定所以每帧同块数），源时长 = Duration::make(采样数, 帧头采样率)——
// 与裸 AC-3 ac3_report 同源同式（ac3.mbt chain.samples = Σ 块数 × 256）；Int64 乘法前核上限防溢出；不用文件长 / 包数 / PTS 差、不从播放时长反推。
// 终止码后仍有字节 → 轨照出不丢，采样数 / 源时长不给。不报 DVD 标准结论。
// 拒绝（都不出轨、记首拒包号）：加扰位 ≠ 00（含后段）、负载 < 4、子流号变、offset / byte1 任一不符、帧头坏或参数变、半截帧头后流断、
// 尾部不齐、少于 2 帧、包数 / 估算字节超上限、读不齐或预算用尽（只放弃音轨）、走包不完整（上限 / 预算 / 坏包 / 越文件 / MPEG-1 形）、
// 见过 PSM（含坏 / 迟到，映射优先）。

///|
/// 音频验证字节上限（只读前缀与帧头，实际远小于此；≤ ps_max_bytes 的 1/4）
let ps_audio_cap : Int64 = 1048576L

///|
/// 取证包数上限（记录表长度）
let ps_audio_pes_max : Int64 = 4096L

///|
/// 至少这么多帧才算「多帧连续」
let ps_audio_min_frames : Int64 = 2L

///|
/// 走包时记下的一个 0xBD 包（位置 + 负载位置 / 长度）
priv struct PsAudioPkt {
  pos : Int64
  pay_at : Int32
  plen : Int32
}

///|
priv struct PsAudio {
  /// 子流号（负载首字节；-1 = 还没见到）
  mut sub : Int32
  mut pes : Int64
  mut frames : Int64
  /// 音频数据字节总数（不含 4 字节前缀；按声明长度算，不是读量）
  mut bytes : Int64
  /// 到下一帧起点还要跳的字节数（帧体剩余）
  mut skip : Int64
  /// 跨包的半截帧头（< 8 字节，帧起点在上一包末尾）
  mut pend : Bytes
  /// 首帧参数（稳定性基准）
  mut first : Ac3Info?
  /// 0 收集中 / 1 已证 / 2 放弃
  mut state : Int32
  mut reject : String?
  /// 拒绝发生在第几个 0xBD 包（之后的包只计数不再取证）
  mut at : Int64
  /// 当前在处理第几个 0xBD 包（走包时 = pes；验证时 = 记录表下标 + 1）
  mut cur : Int64
  /// 半截帧头的起始包号（跨包补齐后报错按它记，不按续包）
  mut pend_at : Int64
  /// 走包时记下的包（≤ ps_audio_pes_max）
  pkts : Array[PsAudioPkt]
  /// 取证实际发出的读请求数与读到的字节数（只读前缀与帧头）
  mut reads : Int32
  mut read_bytes : Int64
  /// 走包结束时的 reads / bytes 快照（verify 开头取）：取证的全局上限 = 走包 + 取证合计
  mut walk_reads : Int32
  mut walk_bytes : Int64
  /// 最近一次 ps_audio_read 回空的原因（out_of_range / audio_cap / ps_reads / ps_bytes / audio_budget / incomplete）
  mut read_fail : String?
  /// ps_audio_clock1：帧链完整闭合且终止码后无字节（verify 成功时按 layout.end_tail 置）→ 才给采样数 / 源时长
  mut clock : Bool
}

///|
fn ps_audio_default() -> PsAudio {
  {
    sub: -1,
    pes: 0L,
    frames: 0L,
    bytes: 0L,
    skip: 0L,
    pend: b"",
    first: None,
    state: 0,
    reject: None,
    at: 0L,
    cur: 0L,
    pend_at: 0L,
    pkts: [],
    reads: 0,
    read_bytes: 0L,
    walk_reads: 0,
    walk_bytes: 0L,
    read_fail: None,
    clock: false,
  }
}

///|
fn ps_audio_reject(a : PsAudio, reason : String) -> Unit {
  ps_audio_reject_at(a, reason, a.cur)
}

///|
/// 拒绝并指定出错包号（跨包补齐的帧头按起始包记，不按续包）
fn ps_audio_reject_at(a : PsAudio, reason : String, at : Int64) -> Unit {
  if a.state != 2 {
    a.at = at
  }
  a.state = 2
  a.reject = Some(reason)
}

///|
/// 帧头 8 字节与首帧参数是否一致（同步、fscod / frmsizecod / bsid / acmod / lfe 经 ac3_parse_ac3_head 归一成采样率 / 声道 / 帧长 / code）
fn ps_audio_same_params(a : PsAudio, h : Ac3Info) -> Bool {
  match a.first {
    None => true
    Some(f) =>
      f.sample_rate == h.sample_rate &&
      f.channels == h.channels &&
      f.frame_len == h.frame_len &&
      f.code == h.code &&
      f.acmod == h.acmod &&
      f.lfe == h.lfe
  }
}

///|
/// ① 走包时：只核头字段与记位置，不读负载。加扰 / 负载太短 / 超上限立刻拒绝
fn ps_audio_note(
  layout : PsLayout,
  pos : Int64,
  len : Int32,
  hdl : Int32,
  scramble : Int32,
) -> Unit {
  let a = layout.audio
  a.pes = a.pes + 1L
  a.cur = a.pes
  if a.state == 2 {
    return
  }
  if scramble != 0 {
    ps_audio_reject(a, "scrambled")
    return
  }
  let payload_len = len - 3 - hdl
  if payload_len < 4 {
    ps_audio_reject(a, "prefix_short")
    return
  }
  if a.pes > ps_audio_pes_max || a.bytes + payload_len.to_int64() > ps_audio_cap {
    ps_audio_reject(a, "audio_budget")
    return
  }
  a.bytes = a.bytes + (payload_len - 4).to_int64()
  a.pkts.push({ pos, pay_at: 9 + hdl, plen: payload_len, })
}

///|
/// ② 直读 n 字节：不经 ps_ensure、不碰 layout 标志。调用前先查三道上限——本地上限 ps_audio_cap、
/// **走包 + 取证合计**的全局 ps_max_reads（请求次数）/ ps_max_bytes（字节，取证只许用走包剩下的；走包用量在 verify 开头快照到
/// a.walk_reads / a.walk_bytes），再查 ProbeBudget；任何一道不够都不发读请求、回空并把原因记在 a.read_fail
/// （调用方按原因放弃音轨，视频不受影响、不加全局 capped / truncated）；越文件 → out_of_range；读了但短回 → incomplete（预算用尽 → audio_budget）
async fn ps_audio_read(
  r : &Reader,
  size : Int64,
  at : Int64,
  n : Int32,
  budget : ProbeBudget,
  a : PsAudio,
) -> Bytes raise ReaderError {
  if at < 0L || at + n.to_int64() > size || n <= 0 {
    a.read_fail = Some("out_of_range")
    return b""
  }
  if a.read_bytes + n.to_int64() > ps_audio_cap {
    a.read_fail = Some("audio_cap")
    return b""
  }
  // 全局 PS 读量：走包已用的 + 取证已用的（计数口径不动 layout，只在这里合计）
  if a.walk_reads + a.reads >= ps_max_reads {
    a.read_fail = Some("ps_reads")
    return b""
  }
  if a.walk_bytes + a.read_bytes + n.to_int64() > ps_max_bytes {
    a.read_fail = Some("ps_bytes")
    return b""
  }
  if budget.left <= 0L {
    a.read_fail = Some("audio_budget")
    return b""
  }
  let got = probe_read_window(r, at, n, budget)
  a.reads = a.reads + 1
  a.read_bytes = a.read_bytes + got.length().to_int64()
  if got.length() < n {
    a.read_fail = Some(
      if budget.left <= 0L {
        "audio_budget"
      } else {
        "incomplete"
      },
    )
    return b""
  }
  a.read_fail = None
  got
}

///|
/// ps_audio_read 回空后的拒绝：按 a.read_fail 记原因（没有就记 incomplete）
fn ps_audio_reject_read(a : PsAudio) -> Unit {
  let reason = match a.read_fail {
    Some(s) => s
    None => "incomplete"
  }
  ps_audio_reject(a, reason)
}

///|
/// ② 走包完整结束后：按记录的位置只读前缀与帧头，逐包验证候选布局与帧链；成功 → state 1，否则拒绝（只放弃音轨）
async fn ps_audio_verify(
  r : &Reader,
  size : Int64,
  layout : PsLayout,
  budget : ProbeBudget,
) -> Unit raise ReaderError {
  let a = layout.audio
  if a.state != 0 || a.pes == 0L {
    return
  }
  let complete = layout.ended_clean &&
    !(layout.capped || layout.budget_out || layout.mpeg1 || layout.psm_seen) &&
    layout.bad_pack == 0L &&
    layout.bad_pes == 0L &&
    layout.bad_prefix == 0L
  if !complete {
    ps_audio_reject(a, "walk_incomplete")
    return
  }
  // 走包用量的快照：取证只许用 ps_max_reads / ps_max_bytes 剩下的
  a.walk_reads = layout.reads
  a.walk_bytes = layout.bytes
  for i, k in a.pkts {
    a.cur = i.to_int64() + 1L
    let pkt = k
    let p = ps_audio_read(
      r,
      size,
      pkt.pos + pkt.pay_at.to_int64(),
      4,
      budget,
      a,
    )
    if p.length() < 4 {
      ps_audio_reject_read(a)
      return
    }
    let s = p[0].to_int()
    if a.sub < 0 {
      a.sub = s
    } else if a.sub != s {
      ps_audio_reject(a, "other_substream")
      return
    }
    let fc_field = p[1].to_int()
    let off_field = (p[2].to_int() << 8) | p[3].to_int()
    let dlen = pkt.plen - 4
    let dstart = pkt.pos + pkt.pay_at.to_int64() + 4L
    let mut pos_rel : Int32 = 0
    let mut first_new : Int32 = -1
    let mut here : Int32 = 0
    // 上一包末尾留下的半截帧头：先补齐（报错按起始包 a.pend_at 记）
    if a.pend.length() > 0 {
      let need = 8 - a.pend.length()
      let take = if need < dlen { need } else { dlen }
      let got = ps_audio_read(r, size, dstart, take, budget, a)
      if got.length() < take {
        ps_audio_reject_read(a)
        return
      }
      a.pend = a.pend + got
      pos_rel = take
      if a.pend.length() < 8 {
        // 这包全被半截帧头吃掉：没有新帧起点
        if off_field - 1 != dlen || fc_field != 0 {
          ps_audio_reject(
            a,
            if off_field - 1 != dlen {
              "prefix_offset"
            } else {
              "prefix_count"
            },
          )
          return
        }
        continue
      }
      let head = a.pend
      a.pend = b""
      match ac3_parse_ac3_head(head) {
        // 这个帧头起始于 a.pend_at 那一包：坏同步 / 参数变都按起始包记（规范校核②）
        None => {
          ps_audio_reject_at(a, "bad_frame", a.pend_at)
          return
        }
        Some(h) => {
          if !ps_audio_same_params(a, h) {
            ps_audio_reject_at(a, "params_changed", a.pend_at)
            return
          }
          if a.first is None {
            a.first = Some(h)
          }
          a.skip = h.frame_len - 8L
        }
      }
    }
    while pos_rel < dlen {
      if a.skip > 0L {
        let left = (dlen - pos_rel).to_int64()
        let c = if a.skip < left { a.skip } else { left }
        a.skip = a.skip - c
        pos_rel = pos_rel + c.to_int()
        continue
      }
      // 帧起点
      if first_new < 0 {
        first_new = pos_rel
      }
      let avail = dlen - pos_rel
      if avail < 8 {
        // 半截帧头留到下一包：起始包 = 当前包
        let got = ps_audio_read(
          r,
          size,
          dstart + pos_rel.to_int64(),
          avail,
          budget,
          a,
        )
        if got.length() < avail {
          ps_audio_reject_read(a)
          return
        }
        a.pend = got
        a.pend_at = a.cur
        a.frames = a.frames + 1L
        here = here + 1
        break
      }
      let h8 = ps_audio_read(r, size, dstart + pos_rel.to_int64(), 8, budget, a)
      if h8.length() < 8 {
        ps_audio_reject_read(a)
        return
      }
      match ac3_parse_ac3_head(h8) {
        None => {
          ps_audio_reject(a, "bad_frame")
          return
        }
        Some(h) => {
          if !ps_audio_same_params(a, h) {
            ps_audio_reject(a, "params_changed")
            return
          }
          if a.first is None {
            a.first = Some(h)
          }
          a.frames = a.frames + 1L
          here = here + 1
          a.skip = h.frame_len - 8L
          pos_rel = pos_rel + 8
        }
      }
    }
    // 候选布局自洽：offset 字段 − 1 = 首个新帧在音频数据里的位置（无新帧 = 音频长度）；byte1 = 本包起帧数
    let expect = if first_new < 0 { dlen } else { first_new }
    if off_field - 1 != expect {
      ps_audio_reject(a, "prefix_offset")
      return
    }
    if fc_field != here {
      ps_audio_reject(a, "prefix_count")
      return
    }
  }
  if a.skip != 0L || a.pend.length() > 0 {
    ps_audio_reject(a, "tail_mismatch")
    return
  }
  if a.frames < ps_audio_min_frames {
    ps_audio_reject(a, "too_few_frames")
    return
  }
  a.state = 1
  // ps_audio_clock1：终止码后还有字节 → 帧链只是前缀，不给计时（轨照出）
  a.clock = !layout.end_tail
}

///|
/// 报告前结算：验证没跑到（走包不完整 / 没调 verify）→ 按原因放弃
fn ps_audio_finish(layout : PsLayout) -> Unit {
  let a = layout.audio
  if a.state != 0 || a.pes == 0L {
    return
  }
  ps_audio_reject(a, "walk_incomplete")
}

///|
fn ps_audio_ready(layout : PsLayout) -> Bool {
  layout.audio.state == 1 && layout.audio.first is Some(_)
}

///|
/// ps_audio_clock1：每声道源采样数 = 帧数 × 每帧块数 × 每块采样数（参数稳定 → 每帧同块数；AC-3 固定 6 × 256 = 1536）。
/// 只在帧链完整闭合且终止码后无字节（a.clock）时算；Int64 乘法前核 frames ≤ Int64 上限 / 每帧采样数防溢出；否则 None
fn ps_audio_samples(a : PsAudio, h : Ac3Info) -> Int64? {
  if !a.clock || a.state != 1 || a.frames <= 0L || h.blocks <= 0 {
    return None
  }
  let per_frame = h.blocks.to_int64() * ac3_samples_per_block
  if per_frame <= 0L || a.frames > 9223372036854775807L / per_frame {
    return None
  }
  Some(a.frames * per_frame)
}

///|
/// 回退音轨：id 0xBD / ac3 / 采样率与声道（帧头）；码率 / 播放时长 / 位深留空，不推断；
/// ps_audio_clock1：帧链完整闭合且终止码后无字节 → 每声道源采样数与源时长（同源：采样数 / 帧头采样率），否则留空
fn ps_audio_track(a : PsAudio, layout : PsLayout) -> Track {
  let (sr, ch) = match a.first {
    Some(h) => (Some(h.sample_rate.to_int()), h.channels)
    None => (None, None)
  }
  let (samples, duration) = match a.first {
    Some(h) =>
      match ps_audio_samples(a, h) {
        Some(n) =>
          if h.sample_rate > 0L {
            (Some(n), Duration::make(units=n, timescale=h.sample_rate))
          } else {
            (Some(n), None)
          }
        None => (None, None)
      }
    None => (None, None)
  }
  Track::Audio({
    id: 0xBD,
    codec: Some("ac3"),
    codec_id: Some(
      "stream_id 0xBD, substream 0x" + ts_hex2(a.sub) + ", AC-3 frame chain",
    ),
    title: None,
    language: None,
    duration,
    playback_duration: None,
    // 声明码率：首帧同步帧头的帧长 × 8 × 采样率 ÷ 每帧采样数（AC-3 6 块 × 256 = 1536；ETSI TS 102 366 表 4.13）
    bitrate: match a.first {
      None => None
      Some(f) => ac3_declared_bitrate(f)
    },
    channels: ch,
    sample_rate: sr,
    bit_depth: None,
    // 每声道源采样数：帧链完整闭合时按帧数 × 块数直接算（ps_audio_clock1）；前缀 / 不闭合不给
    samples,
    created: None,
    modified: None,
    ac3_acmod: match a.first {
      None => None
      Some(f) => Some(f.acmod)
    },
    // 1.5：AC-3 同步帧头 bsmod 的服务类型
    ac3_service_kind: match a.first {
      None => None
      Some(f) => ac3_service_kind(f.bsmod, f.acmod)
    },
    // 1.7：PS 音频轨是私有流 1（stream_id 0xBD）里的 AC-3：首包序按 0xBD 计
    first_packet_order: ps_first_order(layout, 0xBD),
    ac3_lfeon: match a.first {
      None => None
      Some(f) => Some(f.lfe)
    },
    ac3_bsid: match a.first {
      None => None
      Some(f) => Some(f.bsid)
    },
    mp3_version: None,
    mp3_layer: None,
    aac_profile: None,
    // AC-3 / E-AC-3 每帧块数 × 每块 256 采样（帧头已读）
    samples_per_frame: match a.first {
      None => None
      Some(f) => Some(f.blocks * ac3_samples_per_block.to_int())
    },
    block_align: None,
    default: None,
    alternate_group: None,
    // 1.3：走包累加的 AC-3 帧字节（每 PES 载荷减 4 字节子流头）；链闭合（samples 有值）时才给
    stream_size: if samples is Some(_) && a.bytes > 0L {
      Some(a.bytes)
    } else {
      None
    },
    aac_object_type: None,
    sbr: None,
    // 1.3：AC-3 帧链闭合 → 恒定码率
    bitrate_mode: if samples is Some(_) {
      Some("cbr")
    } else {
      None
    },
    encoder: None,
    mxf_wrapping: None,
  })
}

///|
/// 诊断标签：见过无映射的 0xBD PES 才有（reads / bytes = 取证实际读请求与读到的字节）
fn ps_audio_tag(a : PsAudio) -> String? {
  if a.pes == 0L {
    return None
  }
  let base = ", pes " +
    a.pes.to_string() +
    ", reads " +
    a.reads.to_string() +
    ", read_bytes " +
    a.read_bytes.to_string()
  match a.state {
    1 =>
      Some(
        "ac3 frames " +
        a.frames.to_string() +
        ", bytes " +
        a.bytes.to_string() +
        ", substream 0x" +
        ts_hex2(a.sub) +
        base,
      )
    2 =>
      match a.reject {
        Some(reason) =>
          Some("rejected " + reason + " at pes " + a.at.to_string() + base)
        None => Some("rejected at pes " + a.at.to_string() + base)
      }
    _ => Some("incomplete" + base)
  }
}

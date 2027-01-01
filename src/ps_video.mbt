///|
// PS 无 PSM 的 MPEG-2 视频轨回退（私有）：对没有生效 PSM 的 MPEG-2 程序流，把 0xE0–0xEF（Table 2-22 视频 stream_id）
// 里合法、未加扰的 PES 按出现顺序取负载前缀（同一流 ID 才拼，多视频流 ID = 歧义放弃），按 ISO/IEC 13818-2 的 sequence_header
// （00 00 01 B3）→ 可选量化矩阵 → 紧随 sequence_extension（00 00 01 B5，extension_start_code_identifier 0001）取证 horizontal / vertical size。
// 只出有直接字节依据的字段：宽 / 高 + 编码 mpeg2video（扩展存在且 identifier 0001 = MPEG-2）；帧率码表、码率（含扩展移位）、GOP 时间码、
// 时长、位深、扫描方式都不推断（取证记录：码率全 1 = 可变码率、扩展移位工装曾算错、GOP marker 读取曾错位）。
// 依据行号（本地 H.262 手算记录：字节 55..110 逐位手算与规范查找笔记；样本 mpeg2_ac3_vob.vob 绝对 55..77）：
//   sequence_header 正文 64 位：horizontal 12 / vertical 12 / aspect 4 / frame_rate_code 4 / bit_rate 18 / marker 1 / vbv 10 / constrained 1 /
//   load_intra 1 / load_non_intra 1；marker 在正文第 6 字节 bit 5（掩码 0x20）；量化矩阵各 64 字节、矩阵内不扫起始码；
//   sequence_extension 正文 48 位：identifier 4 / profile 8 / progressive 1 / chroma 2 / h_ext 2 / v_ext 2 / bit_rate_ext 12 / marker 1（第 3 字节 bit 0）/
//   vbv_ext 8 / low_delay 1 / frame_rate_ext_n 2 / frame_rate_ext_d 5。
// 拒绝（都不出轨、记原因）：负载首字节不是序列头起始码；序列头 / 扩展 marker ≠ 1；扩展不存在或 identifier ≠ 0001（含 MPEG-1）；
// 宽或高为 0；PES 加扰位 ≠ 00；声明之外没有足够字节（流结束）；包数 / 拼接字节超上限；出现第二个视频流 ID。
// 走包没走完（上限 / 预算 / 声明越文件 / 坏 pack / 坏前缀 / 坏 PES 停走）、MPEG-1 形 pack 头、见过 PSM（含坏表 / 迟到）→ 回退整体不生效。

///|
/// 拼接上限：序列头 12 + 两个量化矩阵 128 + 扩展 10 = 150，留 16 字节余量
let ps_video_cap : Int32 = 166

///|
/// 取样包数上限（序列头被切得很碎时放弃，不无限拼）
let ps_video_pes_max : Int64 = 64L

///|
/// 1.6：GOP 扫描每次从 PES 载荷续读的块长（字节）；总字节由状态机预算 mpeg2_gop_max_bytes 封顶
let ps_video_gop_chunk : Int32 = 8192

///|
priv struct PsVideo {
  /// 第一个视频流 ID（-1 = 还没见到）
  mut sid : Int32
  /// 顺序拼接的负载前缀（≤ ps_video_cap）
  mut buf : Bytes
  mut pes : Int64
  /// 0 收集中 / 1 已得尺寸 / 2 放弃
  mut state : Int32
  mut width : Int32
  mut height : Int32
  /// sequence_extension 的 profile_and_level_indication / chroma_format / progressive_sequence 原值（0 / -1 / -1 = 没读到）
  mut pal : Int32
  mut chroma : Int32
  mut progressive : Int32
  /// 1.3：序列头量化矩阵装载标志都为 0（默认矩阵）；未读到 → None
  mut matrix_default : Bool?
  /// 1.4：首个 GOP 头的 time_code / closed_gop；未读到 → None
  mut gop_timecode : String?
  mut gop_closed : Bool?
  /// 1.5：VBV 缓冲区大小（字节）；未读到 → None
  mut vbv_buffer_size : Int64?
  /// 1.6：图像头 GOP 扫描（拿到序列头事实后，逐 PES 载荷有界续喂；收口 / 坏即停；喂 = 拷出 → 推进 → 写回）
  mut gop : Mpeg2GopScan
  /// 帧率（表值 × (n+1)/(d+1)，精确有理数；只在序列头有 frame_rate_code 时有）
  mut frame_rate : Rational?
  /// 放弃原因（诊断）
  mut reject : String?
  /// 其它视频流 ID 的 PES 数
  mut others : Int64
  /// 读取时额外发出的读请求数（通常 0：负载前缀都在已读窗里）
  mut extra_reads : Int32
}

///|
fn ps_video_default() -> PsVideo {
  {
    sid: -1,
    buf: b"",
    pes: 0L,
    state: 0,
    width: 0,
    height: 0,
    pal: 0,
    chroma: -1,
    progressive: -1,
    matrix_default: None,
    gop_timecode: None,
    gop_closed: None,
    vbv_buffer_size: None,
    gop: Mpeg2GopScan::new(),
    frame_rate: None,
    reject: None,
    others: 0L,
    extra_reads: 0,
  }
}

///|
/// 视频 stream_id（Table 2-22：1110 0000 … 1110 1111）
fn ps_sid_video(sid : Int32) -> Bool {
  sid >= 0xE0 && sid <= 0xEF
}

///|
/// 解析结果：0 需要更多字节 / 1 已得 / 2 放弃（reason）
priv struct PsVideoParsed {
  status : Int32
  width : Int32
  height : Int32
  /// sequence_extension 的 profile_and_level_indication 原值（0 = 没读到）
  pal : Int32
  /// sequence_extension 的 chroma_format 原值（-1 = 没读到）
  chroma : Int32
  /// progressive_sequence 原值（-1 = 没读到；1 逐行 / 0 隔行）
  progressive : Int32
  /// 序列头的 frame_rate_code（ISO/IEC 13818-2 表 6-4；0 = 没读到）与序列扩展的 frame_rate_extension_n / d
  fps_code : Int32
  ext_n : Int32
  ext_d : Int32
  reason : String
  /// 1.3：序列头两个量化矩阵装载标志都为 0（= 默认矩阵）；头不足 / 装载时矩阵体不全 → None
  matrix_default : Bool?
  /// 1.4：序列扩展之后的首个 GOP 头（与裸流同一助手）；缓冲里还没有 / 坏 → None
  gop_timecode : String?
  gop_closed : Bool?
  /// 1.5：VBV 缓冲区大小（字节；与裸流同一助手，序列扩展在 ext_at）；value 与 extension 全 0 → None
  vbv_buffer_size : Int64?
}

///|
/// 按结构解析拼接好的负载前缀（不扫起始码、不猜）
fn ps_video_parse(b : Bytes) -> PsVideoParsed {
  let need_hdr = 12
  if b.length() < need_hdr {
    return {
      status: 0,
      width: 0,
      height: 0,
      pal: 0,
      chroma: -1,
      progressive: -1,
      fps_code: 0,
      ext_n: 0,
      ext_d: 0,
      reason: "",
      matrix_default: None,
      gop_timecode: None,
      gop_closed: None,
      vbv_buffer_size: None,
    }
  }
  if b[0].to_int() != 0 ||
    b[1].to_int() != 0 ||
    b[2].to_int() != 1 ||
    b[3].to_int() != 0xB3 {
    return {
      status: 2,
      width: 0,
      height: 0,
      pal: 0,
      chroma: -1,
      progressive: -1,
      fps_code: 0,
      ext_n: 0,
      ext_d: 0,
      reason: "no_sequence_header",
      matrix_default: None,
      gop_timecode: None,
      gop_closed: None,
      vbv_buffer_size: None,
    }
  }
  // 序列头 marker（正文第 6 字节 bit 5）
  if (b[10].to_int() & 0x20) == 0 {
    return {
      status: 2,
      width: 0,
      height: 0,
      pal: 0,
      chroma: -1,
      progressive: -1,
      fps_code: 0,
      ext_n: 0,
      ext_d: 0,
      reason: "sequence_header_marker",
      matrix_default: None,
      gop_timecode: None,
      gop_closed: None,
      vbv_buffer_size: None,
    }
  }
  let hs = ((b[4].to_int() << 4) | (b[5].to_int() >> 4)) & 0xFFF
  let vs = (((b[5].to_int() & 0xF) << 8) | b[6].to_int()) & 0xFFF
  // 两个 load 标志：正文到 constrained_parameters_flag 是 94 位；load_intra 在 bit 94（b[11] bit 1）；
  // 可选 intra 矩阵 64×8 位从 bit 95 起（不按字节对齐，跨 b[11] bit 0 … b[75] bit 7），load_non_intra 紧跟其后 = bit 607 = **b[75] 最低位**
  // （复核校核：不能无条件取 b[11] 最低位）；再有 non_intra 矩阵就从 bit 608（字节对齐）起到 bit 1120 → 下一个起始码在 b[140]；
  // 只首矩阵 → 起始码在 b[76]；无首矩阵时 load_non_intra 在 bit 95 = b[11] bit 0，矩阵 b[12..76) → 起始码 b[76]。
  // 位布局按 13818-2 6.2.2.1 公开语法顺序用独立按位写器推得（本地无原文；真实样本两标志皆 0 只证了无矩阵布局），
  // 四种矩阵布局由 ps_video_test 的按位夹具验证（扩展位置 76 / 140 / 76 / 12）。矩阵内不扫起始码。
  let load_intra = (b[11].to_int() >> 1) & 1
  let mut ext_at = 12
  if load_intra == 1 {
    if b.length() < 76 {
      return {
        status: 0,
        width: 0,
        height: 0,
        pal: 0,
        chroma: -1,
        progressive: -1,
        fps_code: 0,
        ext_n: 0,
        ext_d: 0,
        reason: "",
        matrix_default: None,
        gop_timecode: None,
        gop_closed: None,
        vbv_buffer_size: None,
      }
    }
    let load_non_after = b[75].to_int() & 1
    ext_at = if load_non_after == 1 { 140 } else { 76 }
  } else {
    let load_non = b[11].to_int() & 1
    ext_at = if load_non == 1 { 76 } else { 12 }
  }
  if b.length() < ext_at + 10 {
    return {
      status: 0,
      width: 0,
      height: 0,
      pal: 0,
      chroma: -1,
      progressive: -1,
      fps_code: 0,
      ext_n: 0,
      ext_d: 0,
      reason: "",
      matrix_default: None,
      gop_timecode: None,
      gop_closed: None,
      vbv_buffer_size: None,
    }
  }
  if b[ext_at].to_int() != 0 ||
    b[ext_at + 1].to_int() != 0 ||
    b[ext_at + 2].to_int() != 1 ||
    b[ext_at + 3].to_int() != 0xB5 {
    return {
      status: 2,
      width: 0,
      height: 0,
      pal: 0,
      chroma: -1,
      progressive: -1,
      fps_code: 0,
      ext_n: 0,
      ext_d: 0,
      reason: "no_sequence_extension",
      matrix_default: None,
      gop_timecode: None,
      gop_closed: None,
      vbv_buffer_size: None,
    }
  }
  // identifier 0001 才是 sequence_extension（也是 MPEG-2 的依据）
  if b[ext_at + 4].to_int() >> 4 != 1 {
    return {
      status: 2,
      width: 0,
      height: 0,
      pal: 0,
      chroma: -1,
      progressive: -1,
      fps_code: 0,
      ext_n: 0,
      ext_d: 0,
      reason: "no_sequence_extension",
      matrix_default: None,
      gop_timecode: None,
      gop_closed: None,
      vbv_buffer_size: None,
    }
  }
  // 扩展 marker（正文第 3 字节 bit 0）
  if (b[ext_at + 7].to_int() & 0x01) == 0 {
    return {
      status: 2,
      width: 0,
      height: 0,
      pal: 0,
      chroma: -1,
      progressive: -1,
      fps_code: 0,
      ext_n: 0,
      ext_d: 0,
      reason: "sequence_extension_marker",
      matrix_default: None,
      gop_timecode: None,
      gop_closed: None,
      vbv_buffer_size: None,
    }
  }
  // 序列头：horizontal 12 / vertical 12 / aspect 4 / frame_rate_code 4 位 → 从 00 00 01 B3 起第 60 位 = b[7] 低 4 位
  let fps_code = b[7].to_int() & 0x0F
  let b1 = b[ext_at + 5].to_int()
  let b2 = b[ext_at + 6].to_int()
  // profile_and_level_indication：b[ext_at+4] 低 4 位是高半字节、b1 高 4 位是低半字节；
  // progressive_sequence 是 b1 bit 3、chroma_format 是 b1 bit 2..1（ISO/IEC 13818-2 6.2.2.3）
  let pal = ((b[ext_at + 4].to_int() & 0x0F) << 4) | (b1 >> 4)
  let progressive = (b1 >> 3) & 0x01
  let chroma_fmt = (b1 >> 1) & 0x03
  let h_ext = ((b1 & 0x01) << 1) | (b2 >> 7)
  let v_ext = (b2 >> 5) & 0x03
  // 扩展的帧率倍数：marker 1 / vbv 8 / low_delay 1 之后 n 2 位、d 5 位 → body[5] 的 bit 6..5 与 bit 4..0
  let ext_n = (b[ext_at + 9].to_int() >> 5) & 0x03
  let ext_d = b[ext_at + 9].to_int() & 0x1F
  let w = hs | (h_ext << 12)
  let h = vs | (v_ext << 12)
  if w == 0 || h == 0 {
    return {
      status: 2,
      width: 0,
      height: 0,
      pal: 0,
      chroma: -1,
      progressive: -1,
      fps_code: 0,
      ext_n: 0,
      ext_d: 0,
      reason: "zero_size",
      matrix_default: None,
      gop_timecode: None,
      gop_closed: None,
      vbv_buffer_size: None,
    }
  }
  {
    status: 1,
    width: w,
    height: h,
    pal,
    chroma: chroma_fmt,
    progressive,
    fps_code,
    ext_n,
    ext_d,
    reason: "",
    // 1.3：与裸 MPEG-2 / GXF / MXF 同一助手读序列头的矩阵装载标志
    matrix_default: mpeg12_matrix_default(b),
    // 1.4：序列扩展正文止于 ext_at + 9，GOP 头（若有）紧随其后（user_data 可夹在中间，助手会跳过）
    gop_timecode: match mpeg12_first_gop(b, from=ext_at + 10, end=b.length()) {
      Some((tc, _)) => Some(tc)
      None => None
    },
    gop_closed: match mpeg12_first_gop(b, from=ext_at + 10, end=b.length()) {
      Some((_, closed)) => Some(closed)
      None => None
    },
    // 1.5：VBV 缓冲区大小（序列头 value + 序列扩展 extension，同一助手）
    vbv_buffer_size: mpeg12_vbv_buffer_size(b, ext_at~),
  }
}

///|
/// 给一个已核头合法的 PES 包喂负载前缀（只在无 PSM、视频 ID、未加扰时由 ps_pes_packet 调用）：
/// 同一流 ID 才拼；第二个视频流 ID → 歧义放弃；按声明长度取、不越界、不扫
async fn ps_video_feed(
  r : &Reader,
  size : Int64,
  pos : Int64,
  sid : Int32,
  len : Int32,
  hdl : Int32,
  scramble : Int32,
  win : PsWin,
  layout : PsLayout,
  budget : ProbeBudget,
) -> Unit raise ReaderError {
  let v = layout.video
  if v.sid < 0 {
    v.sid = sid
  } else if v.sid != sid {
    // 第二个视频流 ID：没有 PSM 就分不清哪条是主视频 → 整体放弃（已得尺寸也撤）
    v.others = v.others + 1L
    v.state = 2
    v.reject = Some("ambiguous_video_streams")
    return
  }
  v.pes = v.pes + 1L
  // 加扰（PES_scrambling_control ≠ 00）：首包 / 拼接中 / 已得尺寸后同 ID 再来都拒绝并撤回——只看已读的头字节，不增加载荷读取
  if scramble != 0 {
    v.state = 2
    v.reject = Some("scrambled")
    return
  }
  if v.state == 1 && v.gop.active() {
    // 1.6：事实已得，但 GOP 还没收口 → 只为扫描续读本包视频载荷（分块 ≤ ps_video_gop_chunk，总字节由状态机预算封顶；
    // 加扰 / 多流已在前面拒掉）；读不齐按截断停扫，不影响已得事实
    if scramble == 0 && v.pes <= ps_video_pes_max {
      let pay_at = 9 + hdl
      let avail = len - 3 - hdl
      let mut off = 0
      while v.gop.active() && off < avail {
        let step = if avail - off < ps_video_gop_chunk {
          avail - off
        } else {
          ps_video_gop_chunk
        }
        let end = pay_at + off + step
        let chunk = ps_ensure(r, size, pos, end, win, layout, budget)
        if chunk.length() < end {
          v.gop = { ..v.gop, bad: true, done: true, }
          return
        }
        let g = v.gop
        g.feed(chunk[pay_at + off:end].to_owned())
        v.gop = g
        off = off + step
      }
    }
    return
  }
  if v.state != 0 {
    return
  }
  if v.pes > ps_video_pes_max {
    v.state = 2
    v.reject = Some("pes_budget")
    return
  }
  // 负载起点 9 + hdl（PES 固定头 6 + 可选头 3 + hdl）；本包载荷字节数 = len − 3 − hdl（ps_pes_packet 已核 ≥ 1）
  let pay_at = 9 + hdl
  let avail = len - 3 - hdl
  let room = ps_video_cap - v.buf.length()
  if room <= 0 {
    v.state = 2
    v.reject = Some("buffer_full")
    return
  }
  let take = if avail < room { avail } else { room }
  let reads_before = layout.reads
  let chunk = ps_ensure(r, size, pos, pay_at + take, win, layout, budget)
  if layout.reads != reads_before {
    v.extra_reads = v.extra_reads + 1
  }
  if chunk.length() < pay_at + take {
    // 声明长度内读不齐：按截断停走，这里只记放弃
    v.state = 2
    v.reject = Some("incomplete")
    return
  }
  v.buf = v.buf + chunk[pay_at:pay_at + take].to_owned()
  let p = ps_video_parse(v.buf)
  if p.status == 1 {
    v.state = 1
    v.pal = p.pal
    v.chroma = p.chroma
    v.progressive = p.progressive
    v.matrix_default = p.matrix_default
    v.gop_timecode = p.gop_timecode
    v.gop_closed = p.gop_closed
    v.vbv_buffer_size = p.vbv_buffer_size
    // 1.6：本包缓冲（含首个 I 之后的图像）先喂给 GOP 扫描
    let g0 = v.gop
    g0.feed(v.buf)
    v.gop = g0
    // 帧率：序列头表值 × 扩展倍数（与裸流 m12_facts 同一口径）
    v.frame_rate = match m12_frame_rate(p.fps_code) {
      Some((num, den)) =>
        cf_rate(
          num * (p.ext_n.to_int64() + 1L),
          den=den * (p.ext_d.to_int64() + 1L),
        )
      None => None
    }
    v.width = p.width
    v.height = p.height
  } else if p.status == 2 {
    v.state = 2
    v.reject = Some(p.reason)
  }
}

///|
/// 视频实证是否完整可用（回退轨与「迟到表未覆盖」保留轨共用的守卫）：已得尺寸 + 走包完整（终止码或恰在文件边界结束）+
/// 无上限 / 预算 / 坏包 / 坏前缀 / 坏 PES 停走 + MPEG-2 形 pack 头
fn ps_video_proven(layout : PsLayout) -> Bool {
  let v = layout.video
  v.state == 1 &&
  layout.ended_clean &&
  !(layout.capped || layout.budget_out || layout.mpeg1) &&
  layout.bad_pack == 0L &&
  layout.bad_pes == 0L &&
  layout.bad_prefix == 0L
}

///|
/// 回退轨是否成立：实证完整 + 从未见过 PSM（有映射、坏表、迟到表都算，原有映射优先）
fn ps_video_ready(layout : PsLayout) -> Bool {
  ps_video_proven(layout) && !layout.psm_seen
}

///|
/// 见过 PSM 时还喂不喂视频负载取证——只对「有效表（has_map）把这条流 ID 列成视频、没丢」的 PES 喂；
/// 坏表 / 非当前 / 被丢 / 表没列 / 映成非视频都不喂（不凭表造证据）。残头（有缓冲、未得尺寸）跨不跨表不再在这里按当前类型判断：
/// 同一有效映射内（哪怕声明 0x1B）合法拆包继续拼；映射真变成不相容 / 撤列 / 同版冲突作废时由 ps_apply_psm 在那一刻隔断（ps_video_cut_residual）；
/// 跨流借头由 ps_video_feed 的同流 ID 规则挡
fn ps_video_feed_ok(layout : PsLayout, sid : Int32) -> Bool {
  if !layout.psm_seen {
    return true
  }
  if !layout.has_map || ps_map_dropped(layout.map, sid) {
    return false
  }
  let at = ps_map_index(layout.map, sid)
  if at < 0 {
    return false
  }
  ts_kind(layout.map.entries[at].stream_type) == 0
}

///|
/// 这条视频流 ID 在一份生效映射下的实际声明——直接取真实 stream_type（Table 2-34 类型号）：
/// -1 无表（无表回退本就是 MPEG-2，只与 0x02 相容）；-2 没列 / 被丢 / 映成非视频 / 表作废；其余 = 该条目的 stream_type 原值
/// （不再把 01 / 10 / 1B / 24 粗归成一类——不同编码互换不是连续续列）
fn ps_video_sid_state(has : Bool, map : PsMap, sid : Int32) -> Int32 {
  if !has {
    return -1
  }
  if ps_map_dropped(map, sid) {
    return -2
  }
  let at = ps_map_index(map, sid)
  if at < 0 {
    return -2
  }
  let st = map.entries[at].stream_type
  if ts_kind(st) != 0 {
    return -2
  }
  st
}

///|
/// 生效映射切换前后（before → after，取 ps_video_sid_state）是否必须隔断残头——
/// after = -2（撤列 / 被丢 / 非视频 / 作废）一律隔断，不等 PES；before = -1（无表 → 首表）只与 0x02 相容；
/// 两边都列 → 类型号不同才隔断（含 01↔10、1B↔24、1B↔02）；同型跨版照拼
fn ps_video_cut_needed(before : Int32, after : Int32) -> Bool {
  if after == -2 {
    return true
  }
  if before == -1 {
    return after != 0x02
  }
  before != after
}

///|
/// 生效映射从不相容于残头的状态切走时（变成不相容 / 撤列 / 同版冲突作废）隔断未完成的残头——
/// 只清缓冲（之后的旧余从零起拼、拼不成尺寸），不动已完整的实证（state 1）、不动放弃态（state 2：加扰 / 歧义等）、
/// 不重置包数 / extra_reads / 读量 / 预算；随后给的完整新头可重新从零拼出
fn ps_video_cut_residual(layout : PsLayout) -> Unit {
  let v = layout.video
  if v.state == 0 && v.buf.length() > 0 {
    v.buf = b""
  }
}

///|
/// 见过有效 PSM 但没有任何以这条视频流 ID 为 ID 的声明流（表后没有同号 PES：迟到表只列别的流、或列了冲突类型却无后续载荷）
/// 且表没把它丢掉 → 前段实证的轨保留，不由表抹掉、也不凭表造轨；守卫与回退轨相同；坏表 / 非当前（has_map 为假）不算有效迟到表
fn ps_video_keep(layout : PsLayout) -> Bool {
  if !(layout.psm_seen && layout.has_map && ps_video_proven(layout)) {
    return false
  }
  let sid = layout.video.sid
  if ps_map_dropped(layout.map, sid) {
    return false
  }
  for s in layout.streams {
    if s.id == sid {
      return false
    }
  }
  true
}

///|
/// 回退轨：宽 / 高 + mpeg2video（扩展 identifier 0001）；其余字段留空、不推断
fn ps_video_track(v : PsVideo, layout : PsLayout) -> Track {
  Track::Video({
    id: v.sid,
    codec: ts_codec(0x02),
    codec_id: Some(
      "stream_id 0x" + ts_hex2(v.sid) + ", sequence_extension identifier 1",
    ),
    title: None,
    language: None,
    // 载荷事实（ps_payload）：走完整时，时长 = 排序后 PTS 跨度 + 唯一间隔，码率 = 帧数据字节 × 8 ÷ 时长
    duration: ps_payload_duration_sid(layout, v.sid),
    playback_duration: None,
    bitrate: ps_payload_bitrate_sid(layout, v.sid),
    width: v.width,
    height: v.height,
    stored_width: None,
    stored_height: None,
    mxf_wrapping: None,
    frame_rate: v.frame_rate,
    // 序列扩展里的事实：Simple / Main / High 档的 4:2:0 是 8 位（规范定义）；档位名见 mpeg2_profile_level
    bit_depth: if v.pal > 0 {
      mpeg2_bit_depth(v.pal, v.chroma)
    } else {
      None
    },
    chroma_subsampling: if v.chroma < 0 {
      None
    } else {
      cf_chroma(v.chroma)
    },
    color: None,
    // 静态 HDR：PS 本段不读 SEI 与描述符里的母版信息，留 None 不推断
    static_hdr: None,
    rotation: None,
    // progressive_sequence：1 逐行 / 0 隔行（ISO/IEC 13818-2 6.2.2.3）
    interlaced: if v.progressive < 0 {
      None
    } else {
      Some(v.progressive == 0)
    },
    // mp4_timing1：0.5 起视频轨多一个可选键；PS 没有采样表 → None
    sampling: ps_payload_sampling(layout, v.sid),
    profile: if v.pal > 0 {
      mpeg2_profile_level(v.pal).0
    } else {
      None
    },
    level: if v.pal > 0 {
      mpeg2_profile_level(v.pal).1
    } else {
      None
    },
    tier: None,
    created: None,
    modified: None,
    ref_frames: None,
    // 1.3：序列头量化矩阵装载标志（ps_video_parse 已读）
    matrix_default: v.matrix_default,
    // 1.4：首个 GOP 头（ps_video_parse 已读）
    mpeg2_gop_timecode: v.gop_timecode,
    mpeg2_first_gop_closed: v.gop_closed,
    vbv_buffer_size: v.vbv_buffer_size,
    // 1.6：图像头 GOP 长度与 B 帧标志（没收口 / 坏 → None）
    mpeg2_gop_length: v.gop.length(),
    mpeg2_b_frames: v.gop.b_frames(),
    // 1.7：该流首个 PES 包在「不同 stream_id 首次出现」里的序号
    first_packet_order: ps_first_order(layout, v.sid),
    alternate_group: None,
    stream_size: None,
    default: None,
    cabac: None,
    forced: None,
    bitrate_mode: None,
  })
}

///|
/// 诊断标签值：见过无映射的视频 PES 才有
fn ps_video_tag(v : PsVideo) -> String? {
  if v.sid < 0 {
    return None
  }
  let base = "pes " +
    v.pes.to_string() +
    (if v.others > 0L {
      ", other_video_streams " + v.others.to_string()
    } else {
      ""
    }) +
    (if v.extra_reads > 0 {
      ", extra_reads " + v.extra_reads.to_string()
    } else {
      ""
    })
  match v.state {
    1 =>
      Some(
        "sequence_header \{v.width}x\{v.height}, sequence_extension 1, " + base,
      )
    2 =>
      match v.reject {
        Some(reason) => Some("rejected " + reason + ", " + base)
        None => Some("rejected, " + base)
      }
    _ => Some("incomplete, " + base)
  }
}

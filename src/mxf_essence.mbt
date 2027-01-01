// mxf_essence.mbt — MXF 本质容器（Generic Container）的载荷事实（解析，不解码）。
//
// 文件里的本质元素是 GC 包 KLV：键 = 06 0E 2B 34 01 02 01 01 0D 01 03 01 + 4 字节（长度编码 / 平面标志 / 轨号的高字节）
// + 轨号低 2 字节；轨号 = SourcePackage 内 Track 集的 0x4804 TrackNumber（4 字节，恰是键的最后 4 字节）。
// 自文件头起顺序走 KLV 头（键 16 字节 + BER 长度 ≤ 9 字节，不读值）：分区包后按 HeaderByteCount 跳过该分区的
// 元数据窗，其它元素（GC 包、System Item、Fill、IndexTableSegment…）按声明长度跳过；GC 包按轨号累计元素数与载荷字节，
// 每条轨的首个元素留 ≤ 512 字节载荷头（给 MPEG-2 序列头用）。
//
// 口径：
//   · 只有走到文件尾、BER 全程合法、没有任何声明越过文件尾、元素数与累计字节都没到上限，这些事实才进报告
//    （essence_complete）；任一不满足 → 轨级码率 / 帧数 / 采样数 / 档位留空，不用半截累计冒充整轨。
//   · 每个轨号的累计字节先比后加（放不进 Int64 → 上限，停），元素数有上限（mxf_max_essence_elements）。
//   · 触发条件：至少一条源包 Track 写了 TrackNumber（没有轨号就无法把本质元素归属到轨，不扫）。

///|
/// 走查的元素数上限（GC 包 + 其它 KLV 一并计）：超过即 capped，载荷事实不进报告。
let mxf_max_essence_elements : Int64 = 262144L

///|
/// 每条轨的首个元素载荷头副本上限（MPEG-2 序列头 + 扩展 + 量化矩阵 < 400 字节）。
let mxf_essence_head_cap : Int32 = 512

///|
/// GC 包键的前 12 字节。
let mxf_gc_key_prefix : Bytes = b"\x06\x0E\x2B\x34\x01\x02\x01\x01\x0D\x01\x03\x01"

///|
/// 分区包键的前 12 字节（其后依次是 01、分区类别 02 头 / 03 体 / 04 尾、04、00）。
let mxf_partition_key_prefix : Bytes = b"\x06\x0E\x2B\x34\x02\x05\x01\x01\x0D\x01\x02\x01"

///|
/// 一个轨号的本质累计（私有）。
priv struct MxfEssence {
  track_number : Bytes
  /// GC 元素数（每元素一帧，OP1a 的 MPEG / PCM 本质都是一编辑单元一元素）
  mut units : Int64
  /// GC 元素载荷字节总和（不含 KLV 头）
  mut bytes : Int64
  /// 该轨首个元素的载荷头副本（≤ mxf_essence_head_cap）
  mut first : Bytes?
  /// 1.6：MPEG-2 视频的图像头 GOP 扫描（首元素头整段喂，之后每个元素只读 64 字节载荷头喂——I 帧元素以序列头起头，
  /// 图像头在 +30；收口 / 坏即停；喂 = 拷出 → 推进 → 写回）
  mut gop : Mpeg2GopScan
}

///|
/// 要不要扫本质：至少一条 Track 集写了 TrackNumber。
fn mxf_wants_essence(layout : MxfLayout) -> Bool {
  for t in layout.tracks {
    if t.track_number is Some(_) {
      return true
    }
  }
  false
}

///|
/// 轨号对应的累计器（按需新建）。
fn mxf_essence_of(layout : MxfLayout, track_number : Bytes?) -> MxfEssence? {
  let tn = match track_number {
    None => return None
    Some(v) => v
  }
  for e in layout.essence {
    if e.track_number == tn {
      return Some(e)
    }
  }
  None
}

///|
/// 键是不是分区包（前 12 字节 + 第 14 字节 04 + 第 15 字节 00；第 13 字节 02 头 / 03 体 / 04 尾）。
fn mxf_is_partition_key(key : Bytes) -> Bool {
  key.length() == 16 &&
  key[0:12] == mxf_partition_key_prefix &&
  key[13].to_int() >= 0x02 &&
  key[13].to_int() <= 0x04 &&
  key[14].to_int() == 0x04 &&
  key[15].to_int() == 0x00
}

///|
/// 键是不是 GC 包。
fn mxf_is_gc_key(key : Bytes) -> Bool {
  key.length() == 16 && key[0:12] == mxf_gc_key_prefix
}

///|
/// 有界走查：自文件头起逐个 KLV 头推进到文件尾，按轨号累计 GC 元素数 / 载荷字节并留首元素载荷头。
/// 停因记在 essence_stop（到尾 = 空串 = 完整；短读 / 坏 BER / 越界 / 上限各记其名），只影响本质事实（essence_complete），
/// 不碰 layout 的截断 / 坏 BER / 上限诊断——那些决定材料包可信度，本质区尾部有垃圾字节不该夺走头部事实。
async fn mxf_essence_scan(
  r : &Reader,
  size : Int64,
  head : Bytes,
  layout : MxfLayout,
  budget : ProbeBudget,
) -> Unit raise ReaderError {
  let mut pos = 0L
  let mut elements = 0L
  let mut running = true
  while running {
    if pos + 17L > size {
      // 到尾（恰在文件尾）或剩不足一个头：前者完整、后者不完整
      if pos == size {
        layout.essence_complete = true
      } else {
        layout.essence_stop = "short_tail"
      }
      running = false
      break
    }
    if elements >= mxf_max_essence_elements {
      layout.essence_stop = "elements_capped"
      running = false
      break
    }
    let kh = mxf_read_head(r, head, pos, budget)
    if kh.length() < 17 {
      layout.essence_stop = "head_short"
      running = false
      break
    }
    let (len, hl, ok) = mxf_ber(kh, at=16)
    if !ok || len < 0L {
      layout.essence_stop = "bad_ber"
      running = false
      break
    }
    let head_len = (16 + hl).to_int64()
    if len > size - (pos + head_len) {
      layout.essence_stop = "overrun"
      running = false
      break
    }
    let key = kh[0:16].to_owned()
    let value_at = pos + head_len
    pos = value_at + len
    elements = elements + 1L
    if mxf_is_partition_key(key) {
      // 分区包：HeaderByteCount（值偏移 32，8 字节）圈出包后的元数据窗，整体跳过
      let pk = mp3_read(r, head, value_at, 40, budget)
      if pk.length() < 40 {
        layout.essence_stop = "partition_short"
        running = false
        break
      }
      let hb = mxf_be(pk, at=32, n=8)
      if hb < 0L || hb > size - pos {
        layout.essence_stop = "partition_window_overrun"
        running = false
        break
      }
      pos = pos + hb
    } else if mxf_is_gc_key(key) {
      let tn = key[12:16].to_owned()
      let e = match mxf_essence_of(layout, Some(tn)) {
        Some(x) => x
        None => {
          layout.essence.push({
            track_number: tn,
            units: 0L,
            bytes: 0L,
            first: None,
            gop: Mpeg2GopScan::new(),
          })
          layout.essence[layout.essence.length() - 1]
        }
      }
      e.units = e.units + 1L
      if e.bytes > 9223372036854775807L - len {
        layout.essence_stop = "bytes_capped"
        running = false
        break
      }
      e.bytes = e.bytes + len
      if e.first is None && len > 0L {
        let want = if len < mxf_essence_head_cap.to_int64() {
          len.to_int()
        } else {
          mxf_essence_head_cap
        }
        e.first = Some(mp3_read(r, head, value_at, want, budget))
        // 1.6：MPEG-1/2 视频本质（OP1a 一编辑单元一元素 = 一帧图像）：首元素头整段喂给 GOP 扫描
        match e.first {
          Some(h) =>
            if mpeg2_video_head(Some(h)) {
              let g = e.gop
              g.feed(h)
              e.gop = g
            }
          None => ()
        }
      } else if e.gop.active() &&
        mpeg2_video_head(e.first) &&
        len >= 6L &&
        e.gop.fed < mpeg2_gop_max_bytes {
        // 之后每个元素只读 64 字节（I 帧元素以序列头起头，图像头在 +30），不足 6 字节按截断停扫
        let h6 = mp3_read(r, head, value_at, mpeg2_gop_head_window, budget)
        let g = e.gop
        if h6.length() < 6 {
          g.bad = true
          g.done = true
        } else {
          g.feed(h6)
        }
        e.gop = g
      }
    }
  }
}

///|
/// 轨级码率：载荷字节 × 8 ÷ 轨时长（只在走查完整且有元素时）。
fn mxf_essence_bitrate(
  layout : MxfLayout,
  track_number : Bytes?,
  duration : Duration?,
) -> Int64? {
  if !layout.essence_complete {
    return None
  }
  let e = match mxf_essence_of(layout, track_number) {
    None => return None
    Some(v) => v
  }
  if e.units <= 0L {
    return None
  }
  iso_bitrate_of(e.bytes, duration)
}

///|
/// 1.3：该轨本质载荷字节（与 mxf_essence_bitrate 同一来源；走查不完整 / 没有本质 → None）
fn mxf_essence_payload_bytes(
  layout : MxfLayout,
  track_number : Bytes?,
) -> Int64? {
  if !layout.essence_complete {
    return None
  }
  match mxf_essence_of(layout, track_number) {
    None => None
    Some(e) => if e.units > 0L && e.bytes > 0L { Some(e.bytes) } else { None }
  }
}

///|
/// 视频采样计时：GC 元素数（一元素一帧）、间隔恒定 = 编辑率分之一（OP1a 的本质元素按编辑单元排布）。
fn mxf_essence_sampling(
  layout : MxfLayout,
  track_number : Bytes?,
  edit_num : Int64,
  edit_den : Int64,
) -> VideoSampling? {
  if !layout.essence_complete {
    return None
  }
  let e = match mxf_essence_of(layout, track_number) {
    None => return None
    Some(v) => v
  }
  if e.units <= 0L || edit_num <= 0L || edit_den <= 0L {
    return None
  }
  match Duration::make(units=edit_den, timescale=edit_num) {
    None => None
    Some(last) =>
      Some({
        samples: Some(e.units),
        constant_interval: Some(true),
        last_interval: Some(last),
      })
  }
}

///|
/// 每声道采样数（PCM 本质）：载荷字节 ÷ 每采样字节（声道 × 每样本字节），只在整除时给（不整除说明有非 PCM 载荷或推断失据）。
fn mxf_essence_pcm_samples(
  layout : MxfLayout,
  track_number : Bytes?,
  channels : Int32?,
  bit_depth : Int32?,
) -> Int64? {
  if !layout.essence_complete {
    return None
  }
  let e = match mxf_essence_of(layout, track_number) {
    None => return None
    Some(v) => v
  }
  let ch = match channels {
    Some(c) if c >= 1 => c.to_int64()
    _ => return None
  }
  let bd = match bit_depth {
    Some(d) if d >= 1 && d <= 32 && d % 8 == 0 => d.to_int64() / 8L
    _ => return None
  }
  let per = ch * bd
  if per <= 0L || e.bytes <= 0L || e.bytes % per != 0L {
    return None
  }
  Some(e.bytes / per)
}

///|
/// 首个元素载荷头能证的编码事实：MPEG-1/2 视频的序列头 + 扩展 → (档位, 级别)（mpeg_video_probe.mbt 的 m12_facts）；其它 → None。
fn mxf_essence_mpeg_grade(
  layout : MxfLayout,
  track_number : Bytes?,
) -> (String?, String?) {
  if !layout.essence_complete {
    return (None, None)
  }
  let e = match mxf_essence_of(layout, track_number) {
    None => return (None, None)
    Some(v) => v
  }
  let head = match e.first {
    None => return (None, None)
    Some(h) => h
  }
  match m12_facts(head) {
    None => (None, None)
    Some(v) => (v.profile, v.level)
  }
}

///|
/// 同一首个元素载荷头的 MPEG-1/2 序列头：两个量化矩阵装载标志都为 0（m12_facts 已读）→ 视频
/// 轨 `matrix_default`；没有头 / 不认 → None
fn mxf_essence_mpeg_matrix_default(
  layout : MxfLayout,
  track_number : Bytes?,
) -> Bool? {
  if !layout.essence_complete {
    return None
  }
  let e = match mxf_essence_of(layout, track_number) {
    None => return None
    Some(v) => v
  }
  let head = match e.first {
    None => return None
    Some(h) => h
  }
  match m12_facts(head) {
    None => None
    Some(v) => v.matrix_default
  }
}

///|
/// 1.6：MPEG-2 视频本质的图像头 GOP 长度与 B 帧标志（走查完整且扫描收口才有）；否则 (None, None)
fn mxf_essence_mpeg_gop_scan(
  layout : MxfLayout,
  track_number : Bytes?,
) -> (Int32?, Bool?) {
  if !layout.essence_complete {
    return (None, None)
  }
  let e = match mxf_essence_of(layout, track_number) {
    None => return (None, None)
    Some(v) => v
  }
  (e.gop.length(), e.gop.b_frames())
}

///|
/// 1.5：MPEG-1/2 本质首个元素载荷头里的 VBV 缓冲区大小（字节）；走查不完整 / 没有 → None
fn mxf_essence_mpeg_vbv(layout : MxfLayout, track_number : Bytes?) -> Int64? {
  if !layout.essence_complete {
    return None
  }
  let e = match mxf_essence_of(layout, track_number) {
    None => return None
    Some(v) => v
  }
  let head = match e.first {
    None => return None
    Some(h) => h
  }
  match m12_facts(head) {
    None => None
    Some(v) => v.vbv_buffer_size
  }
}

///|
/// 1.4：MPEG-1/2 本质首个元素载荷头里的首个 GOP 头（time_code, closed_gop）；走查不完整 / 没有 → (None, None)
fn mxf_essence_mpeg_gop(
  layout : MxfLayout,
  track_number : Bytes?,
) -> (String?, Bool?) {
  if !layout.essence_complete {
    return (None, None)
  }
  let e = match mxf_essence_of(layout, track_number) {
    None => return (None, None)
    Some(v) => v
  }
  let head = match e.first {
    None => return (None, None)
    Some(h) => h
  }
  match m12_facts(head) {
    None => (None, None)
    Some(v) => (v.mpeg2_gop_timecode, v.mpeg2_first_gop_closed)
  }
}

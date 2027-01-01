// mkv_cluster.mbt — Matroska / WebM 的 Cluster 载荷事实（解析，不解码）。
//
// Info / Tracks 齐备之后、段内线性走遇到的 Cluster：体长在有界上限内就读体（一次有界读，走预算），
// 按 EBML 元素结构逐个取 Timestamp / SimpleBlock / BlockGroup > Block 的头部——轨号（vint）、相对时间戳
//（int16）、标志字节（SimpleBlock）与元素尺寸，帧数据不读、不解码；每个 Cluster 体只解释一次，纯函数。
// 逐轨累计：块数、首 / 末块的绝对时间戳（Cluster Timestamp + 相对值，单位 TimestampScale）、不同时间戳间隔、
// 块元素总字节、是否带 lacing，以及首块帧数据的有界副本（给码流头用，只取前 N 字节）。
//
// 口径：
//   · 只有「全部 Cluster 都读全、没有跳过」时这些事实才进报告（payload_complete）：读不到的那段里可能有任意块，
//     半截累计不冒充整轨；体超上限 / 预算不足 / 截断 / Info 或 Tracks 之前就出现 Cluster 都置不完整。
//   · 时长只在时间戳间隔唯一（或轨声明了可信 DefaultDuration）时给：末块时间戳 + 间隔；间隔不唯一且无声明 → 不给。
//   · 块数 = 采样数只对不带 lacing 的块成立（一个块恰一帧）；带 lacing 的块帧数在帧数据里，不读 → 不给。
//   · 码率 = 块元素总字节（含元素头）× 8 ÷ 轨时长。
//   · VP9 的档位 / 位深 / 色度从首块帧头（uncompressed header，VP9 规范 §6.2）读：只认关键帧（frame_type = 0 且
//     不带 show_existing_frame），三字节同步码 0x49 0x83 0x42 之后是 color_config；CodecPrivate 为空的 VP9 只有这一来源。

///|
/// 单个 Cluster 体读入的上限：超过的 Cluster 不读体（整轨载荷事实置不完整）。
let mkv_cluster_cap : Int32 = 8388608

///|
/// 全部 Cluster 体累计读入的上限（走同一份 probe 预算之外的独立上限）。
let mkv_payload_total_cap : Int64 = 16777216L

///|
/// 逐轨记录的不同显示时间戳上限（精确间隔集只对前这么多个不同值成立）；超过即标 overflow，
/// 但 min / max / 锚点 gcd / 计数继续流式累计——恒定间隔由「max − min == g × (count − 1)」精确证明，与集合无关。
let mkv_max_distinct_deltas : Int32 = 64

///|
/// 首块帧数据副本的上限（码流头只需要前几十字节）。
let mkv_frame_head_cap : Int32 = 64

///|
/// Cluster > Timestamp。
let mkv_id_cluster_timestamp : Int32 = 0xE7

///|
/// SimpleBlock。
let mkv_id_simple_block : Int32 = 0xA3

///|
/// BlockGroup 与其子元素 Block。
let mkv_id_block_group : Int32 = 0xA0

///|
let mkv_id_block : Int32 = 0xA1

///|
/// BlockGroup > BlockDuration：本块覆盖的显示时长（单位 TimestampScale；字幕轨的 cue 显示时长只在这里）。
let mkv_id_block_duration : Int32 = 0x9B

///|
/// 一条轨的 Cluster 载荷累计（私有；只在 TrackEntry 已存在时随轨保存）。
priv struct MkvTrackPayload {
  /// 块数
  mut count : Int64
  /// 任一块带 lacing（帧数不可从块头得出）
  mut laced : Bool
  /// 块帧数据总字节（不含元素头与块头：解复用后每包字节之和的口径）
  mut bytes : Int64
  /// 不同的块显示时间戳（纳秒，Cluster Timestamp + 相对值，都按 TimestampScale 换算；按值升序收集）。
  /// 块顺序 ≠ 显示顺序（B 帧）：跨度与间隔都按排序后的值算；超过 mkv_max_distinct_deltas 个不同值 → overflow
  ts_set : Array[Int64]
  mut ts_overflow : Bool
  /// 流式事实（每个带时间戳的块都更新，与集合是否溢出无关）：最小 / 最大显示时间戳、时间戳个数、
  /// 锚点（首个时间戳）与「全部时间戳 − 锚点」的 gcd（格点间距 g；首个块之后 g = 0 表示只有一个点）
  mut ts_min : Int64
  mut ts_max : Int64
  mut ts_count : Int64
  mut ts_anchor : Int64
  mut ts_gcd : Int64
  /// 首块帧数据的前 N 字节（无 lacing 的块才有意义）与 SimpleBlock 关键帧标志（BlockGroup > Block 没有 → None）
  mut first_data : Bytes?
  mut first_keyframe : Bool?
  /// 首块帧数据长度（-1 未记）与「所有块帧数据等长」（有不等即 false）
  mut first_size : Int64
  mut uniform_size : Bool
  /// 末块（显示时间戳最大的块）自带的 BlockDuration（纳秒，Cluster > BlockGroup 的子元素，按 TimestampScale 换算；
  /// SimpleBlock 与没写 BlockDuration 的块为 None）。字幕轨的时长靠它：末 cue 的显示时长只在 BlockDuration 里。
  mut last_block_duration_ns : Int64?
}

///|
fn mkv_payload_default() -> MkvTrackPayload {
  {
    count: 0L,
    laced: false,
    bytes: 0L,
    ts_set: [],
    ts_overflow: false,
    ts_min: 0L,
    ts_max: 0L,
    ts_count: 0L,
    ts_anchor: 0L,
    ts_gcd: 0L,
    first_data: None,
    first_keyframe: None,
    first_size: -1L,
    uniform_size: true,
    last_block_duration_ns: None,
  }
}

///|
/// 轨号对应的累计器（轨号在已解析的 TrackEntry 里才建；不认识的轨号的块丢给 None）。
fn mkv_payload_of(p : MkvPlan, track : Int32) -> MkvTrackPayload? {
  for t in p.tracks {
    if t.number == track {
      match t.payload {
        None => {
          t.payload = Some(mkv_payload_default())
          return t.payload
        }
        Some(x) => return Some(x)
      }
    }
  }
  None
}

///|
/// 累计一个块：count / bytes / 时间戳序列 / lacing；首块留帧头副本。
fn mkv_payload_add(
  x : MkvTrackPayload,
  abs_ns~ : Int64?,
  laced~ : Bool,
  data~ : BytesView,
  keyframe~ : Bool?,
  block_duration_ns~ : Int64? = None,
) -> Unit {
  x.count = x.count + 1L
  x.bytes = x.bytes + data.length().to_int64()
  if laced {
    x.laced = true
  }
  if x.first_size < 0L {
    x.first_size = data.length().to_int64()
  } else if x.first_size != data.length().to_int64() {
    x.uniform_size = false
  }
  if x.count == 1L {
    if data.length() > 0 {
      let n = if data.length() > mkv_frame_head_cap {
        mkv_frame_head_cap
      } else {
        data.length()
      }
      x.first_data = Some(data[:n].to_owned())
    }
    x.first_keyframe = keyframe
  }
  match abs_ns {
    None => ()
    Some(ns) => {
      // 升序插入（不同值才收；有界，满了即 overflow）
      let was_overflow = x.ts_overflow
      if !was_overflow && !x.ts_set.contains(ns) {
        if x.ts_set.length() < mkv_max_distinct_deltas {
          let mut i = 0
          while i < x.ts_set.length() && x.ts_set[i] < ns {
            i = i + 1
          }
          x.ts_set.insert(i, ns)
        } else {
          x.ts_overflow = true
        }
      }
      // 流式事实：min / max / 锚点 gcd（差值按绝对值，时间戳非负但锚点可能更大）
      // 末块自带的 BlockDuration 只跟显示时间戳最大的块走：新块追平或超过 ts_max 就换成它的（没带 → None）
      if x.ts_count == 0L || ns >= x.ts_max {
        x.last_block_duration_ns = block_duration_ns
      }
      if x.ts_count == 0L {
        x.ts_min = ns
        x.ts_max = ns
        x.ts_anchor = ns
        x.ts_gcd = 0L
      } else {
        if ns < x.ts_min {
          x.ts_min = ns
        }
        if ns > x.ts_max {
          x.ts_max = ns
        }
        let diff = if ns >= x.ts_anchor {
          ns - x.ts_anchor
        } else {
          x.ts_anchor - ns
        }
        x.ts_gcd = if x.ts_gcd == 0L { diff } else { mkv_gcd(x.ts_gcd, diff) }
      }
      // 计数：集合未溢出 = 不同值个数；刚溢出的那一块是新值 → 集合上限 + 1；溢出后按块数
      //（重复时间戳会让唯一性证明失败，正是想要的）
      if x.ts_overflow {
        if was_overflow {
          x.ts_count = x.ts_count + 1L
        } else {
          x.ts_count = x.ts_set.length().to_int64() + 1L
        }
      } else {
        x.ts_count = x.ts_set.length().to_int64()
      }
    }
  }
}

///|
/// 二进制 gcd（非负输入；任一为 0 → 另一方）
fn mkv_gcd(a : Int64, b : Int64) -> Int64 {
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
/// 唯一块间隔的精确证明（纳秒）：时间戳 ≥ 2 个且全部落在以 g（锚点 gcd）为间距的格点上、且
/// max − min == g × (count − 1)（每个格点恰有一个块；重复时间戳 → 差值 0 → g = 0 → 不成立）→ Some(g)；
/// 否则 None。O(1)、与时间戳集合是否溢出无关；块顺序 ≠ 显示顺序也不影响（只用 min / max / gcd / 计数）。
fn mkv_payload_interval_ns(x : MkvTrackPayload) -> Int64? {
  if x.ts_count < 2L || x.ts_gcd <= 0L {
    return None
  }
  let span = x.ts_max - x.ts_min
  // 先比后乘：g × (count − 1) 不回绕
  if x.ts_count - 1L > 9223372036854775807L / x.ts_gcd {
    return None
  }
  if span == x.ts_gcd * (x.ts_count - 1L) {
    Some(x.ts_gcd)
  } else {
    None
  }
}

///|
/// 排序后相邻显示时间戳的不同间隔（纳秒，升序）；时间戳集合溢出 → None（精确集只在 ≤ 上限时成立）。
fn mkv_payload_intervals(x : MkvTrackPayload) -> Array[Int64]? {
  if x.ts_overflow || x.ts_set.length() < 2 {
    None
  } else {
    let out : Array[Int64] = []
    for i in 1..<x.ts_set.length() {
      let d = x.ts_set[i] - x.ts_set[i - 1]
      if !out.contains(d) {
        out.push(d)
      }
    }
    Some(out)
  }
}

///|
/// 块头（SimpleBlock / Block 同构）：轨号 vint、int16 相对时间戳、（SimpleBlock 的）标志字节、帧数据。
/// 返回 (轨号, 相对时间戳, lacing 两位, 关键帧标志（Block 为 None）, 帧数据起点)。
fn mkv_parse_block_head(
  data : Bytes,
  bs : Int32,
  be : Int32,
  simple~ : Bool,
) -> (Int32, Int32, Int32, Bool?, Int32)? {
  guard mkv_vint(data, at=bs, keep_marker=false, max_len=8)
    is Some((track, w, _)) else {
    return None
  }
  if track <= 0L || track > 2147483647L {
    return None
  }
  let ts_at = bs + w
  if ts_at + 2 > be {
    return None
  }
  let raw = (data[ts_at].to_int() << 8) | data[ts_at + 1].to_int()
  let rel = if raw >= 0x8000 { raw - 0x10000 } else { raw }
  if simple {
    if ts_at + 3 > be {
      return None
    }
    let flags = data[ts_at + 2].to_int()
    Some(
      (track.to_int(), rel, flags & 0x03, Some((flags & 0x80) != 0), ts_at + 3),
    )
  } else {
    let key : Bool? = None
    Some((track.to_int(), rel, 0, key, ts_at + 2))
  }
}

///|
/// 解析一个 Cluster 体（同步纯函数）：逐元素取 Timestamp / SimpleBlock / BlockGroup > Block 并累计到各轨。
/// `full` 为假（体被上限裁短 / 底层短读 / 声明越过段尾）→ 本 Cluster 一个块都不计，整轨置不完整。
fn mkv_parse_cluster(
  data : Bytes,
  start : Int32,
  end : Int32,
  p : MkvPlan,
  full~ : Bool,
) -> Unit {
  if !full {
    p.payload_complete = false
    return
  }
  let scale : Int64 = if p.info.scale_bad || p.info.scale <= 0L {
    -1L
  } else {
    p.info.scale
  }
  let mut cluster_ts : Int64? = None
  // Cluster Timestamp 可能出现在任意块之前；先扫一遍取它（只认完整元素、1..8 字节整数）
  let mut q = start
  while q + 2 <= end {
    guard mkv_child(data, q, end~) is Some((id, bs, be, _, ok)) else { break }
    if be <= q {
      break
    }
    if id == mkv_id_cluster_timestamp &&
      ok &&
      be > bs &&
      be - bs <= 8 &&
      mkv_uint(data, bs, be) is Some(v) {
      cluster_ts = Some(v)
    }
    q = be
  }
  let ts_ns = match cluster_ts {
    None => None
    Some(v) => if scale > 0L { Some(v * scale) } else { None }
  }
  let mut pos = start
  while pos + 2 <= end {
    guard mkv_child(data, pos, end~) is Some((id, bs, be, _, ok)) else { break }
    if be <= pos {
      break
    }
    if !ok {
      // 声明越过 Cluster 尾的元素：块序列不完整
      p.payload_complete = false
      return
    }
    if id == mkv_id_simple_block {
      match mkv_parse_block_head(data, bs, be, simple=true) {
        Some((track, rel, lace, key, data_at)) => {
          let abs = match ts_ns {
            None => None
            Some(base) =>
              if scale > 0L {
                Some(base + rel.to_int64() * scale)
              } else {
                None
              }
          }
          match mkv_payload_of(p, track) {
            None => ()
            Some(x) =>
              mkv_payload_add(
                x,
                abs_ns=abs,
                laced=lace != 0,
                data=data[data_at:be],
                keyframe=key,
              )
          }
        }
        None => p.payload_complete = false
      }
    } else if id == mkv_id_block_group {
      // BlockDuration（ID 0x9B，单位 TimestampScale）与 Block 在组内顺序任意：先扫一遍收齐，再在 Block 处入账
      let mut r = bs
      let mut block_at : (Int32, Int32)? = None
      let mut duration_ns : Int64? = None
      while r + 2 <= be {
        guard mkv_child(data, r, end=be) is Some((cid, cbs, cbe, _, cok)) else {
          break
        }
        if cbe <= r {
          break
        }
        if cid == mkv_id_block && cok {
          block_at = Some((cbs, cbe))
        } else if cid == mkv_id_block_duration && cok {
          if cbe > cbs &&
            cbe - cbs <= 8 &&
            mkv_uint(data, cbs, cbe) is Some(v) &&
            scale > 0L &&
            v <= 9223372036854775807L / scale {
            duration_ns = Some(v * scale)
          }
        }
        r = cbe
      }
      match block_at {
        None => ()
        Some((cbs, cbe)) =>
          match mkv_parse_block_head(data, cbs, cbe, simple=false) {
            Some((track, rel, _, _, data_at)) => {
              let abs = match ts_ns {
                None => None
                Some(base) =>
                  if scale > 0L {
                    Some(base + rel.to_int64() * scale)
                  } else {
                    None
                  }
              }
              match mkv_payload_of(p, track) {
                None => ()
                Some(x) =>
                  mkv_payload_add(
                    x,
                    abs_ns=abs,
                    laced=false,
                    data=data[data_at:cbe],
                    keyframe=None,
                    block_duration_ns=duration_ns,
                  )
              }
            }
            None => p.payload_complete = false
          }
      }
    }
    pos = be
  }
}

///|
/// 这条轨要不要读 Cluster 体：轨号有效且是视频 / 音频 / 字幕轨（字幕轨只为取末块 BlockDuration 给时长；
/// 数据轨的载荷事实不出）。字幕块不参与采样 / 码率（块很小，按帧字节算码率没有意义，装配处不给）。
fn mkv_track_wants_payload(t : MkvTrack) -> Bool {
  t.number > 0 && (t.track_type == 1 || t.track_type == 2 || t.track_type == 17)
}

///|
fn mkv_wants_payload(p : MkvPlan) -> Bool {
  for t in p.tracks {
    if mkv_track_wants_payload(t) {
      return true
    }
  }
  false
}

///|
/// 纳秒时长：排序后首末显示时间戳跨度 + 间隔；间隔只认唯一（或轨声明的可信 DefaultDuration）。
/// 时间戳不足两个 / 集合溢出 / 间隔不唯一且无可信声明 → None。

///|
/// 纳秒时长：末显示时间戳 − 首显示时间戳 + 一个间隔；间隔只认精确证明的唯一间隔（mkv_payload_interval_ns，
/// 与集合溢出无关），不唯一时退回轨声明的可信 DefaultDuration；都没有 → None。
fn mkv_payload_duration_ns(x : MkvTrackPayload, default_ns~ : Int64?) -> Int64? {
  // 末块自带 BlockDuration（字幕轨的常态）：时长 = 跨度 + 末块显示时长，不依赖间隔唯一
  match x.last_block_duration_ns {
    Some(d) =>
      if x.ts_count >= 1L &&
        d > 0L &&
        x.ts_max - x.ts_min <= 9223372036854775807L - d {
        return Some(x.ts_max - x.ts_min + d)
      } else {
        return None
      }
    None => ()
  }
  if x.ts_count < 2L {
    return None
  }
  let interval = match mkv_payload_interval_ns(x) {
    Some(g) => Some(g)
    None => default_ns
  }
  let d = match interval {
    None => return None
    Some(v) => v
  }
  // 先比后加：跨度 + 间隔不回绕
  if d <= 0L || x.ts_max - x.ts_min > 9223372036854775807L - d {
    return None
  }
  Some(x.ts_max - x.ts_min + d)
}

///|
/// 块显示时间戳间隔是否固定：时间戳 ≥ 2 → 唯一间隔证明成立 true / 不成立 false（集合溢出同样可判）；不足 → None。
fn mkv_payload_constant(x : MkvTrackPayload) -> Bool? {
  if x.ts_count < 2L {
    return None
  }
  match mkv_payload_interval_ns(x) {
    Some(_) => Some(true)
    None =>
      // 集合未溢出时精确集里只有一个间隔就是唯一（与证明等价，这里保持原集合口径的交叉核）
      match mkv_payload_intervals(x) {
        Some(v) if v.length() == 1 => Some(true)
        _ => Some(false)
      }
  }
}

///|
/// VP9 关键帧的无压缩头（libvpx `read_uncompressed_header` / `read_bitdepth_colorspace_sampling` 的位序）：
/// 首字节 = frame_marker（bit 7–6，必须是 10）、profile_low_bit（bit 5）、profile_high_bit（bit 4）、show_existing_frame（bit 3）、
/// frame_type（bit 2，0 = KEY_FRAME）、show_frame（bit 1）、error_resilient_mode（bit 0）——恰 8 位，之后是三字节同步码
/// 0x49 0x83 0x42。同步码后 color_config：profile ≥ 2 先 1 位 ten_or_twelve（1 = 12 位 / 0 = 10 位；profile 0 / 1 固定 8 位），
/// 然后 color_space 3 位；不是 sRGB（7）时 color_range 1 位，profile 1 / 3 再各读 1 位 subsampling_x / y；
/// profile 0 / 2 固定 4:2:0。返回 (profile, 位深, 色度代码 0 单色 / 1 4:2:0 / 2 4:2:2 / 3 4:4:4)；
/// 非关键帧 / show_existing_frame / 同步码不对 → None。
fn mkv_vp9_keyframe_facts(frame : Bytes) -> (Int32, Int32, Int32)? {
  if frame.length() < 5 {
    return None
  }
  let b0 = frame[0].to_int()
  if b0 >> 6 != 0x02 {
    return None
  }
  let profile = ((b0 >> 5) & 0x01) | (((b0 >> 4) & 0x01) << 1)
  if (b0 & 0x08) != 0 {
    return None // show_existing_frame
  }
  if ((b0 >> 2) & 0x01) != 0 {
    return None // 只认 KEY_FRAME
  }
  if frame[1] != b'\x49' || frame[2] != b'\x83' || frame[3] != b'\x42' {
    return None
  }
  fn bit_at(frame : Bytes, bit : Int32) -> Int32 {
    (frame[bit / 8].to_int() >> (7 - bit % 8)) & 0x01
  }
  let mut bit = 32
  let depth = if profile >= 2 {
    let ten_or_twelve = bit_at(frame, bit)
    bit = bit + 1
    if ten_or_twelve == 1 {
      12
    } else {
      10
    }
  } else {
    8
  }
  let color_space = (bit_at(frame, bit) << 2) |
    (bit_at(frame, bit + 1) << 1) |
    bit_at(frame, bit + 2)
  bit = bit + 3
  let chroma = if profile == 0 || profile == 2 {
    1 // 4:2:0
  } else if color_space == 7 {
    3 // sRGB 只定义 4:4:4
  } else {
    // color_range 1 位之后是 subsampling_x / y
    let sx = bit_at(frame, bit + 1)
    let sy = bit_at(frame, bit + 2)
    if sx == 1 && sy == 1 {
      1
    } else if sx == 1 && sy == 0 {
      2
    } else {
      3
    }
  }
  Some((profile, depth, chroma))
}

///|
/// 首块帧头能证的事实（只在轨还没写时补）：VP9 关键帧 → 档位 / 位深 / 色度。首块不是关键帧 / 不是 VP9 → 不动。
fn mkv_apply_first_frame(t : MkvTrack) -> Unit {
  let x = match t.payload {
    None => return
    Some(v) => v
  }
  let data = match x.first_data {
    None => return
    Some(d) => d
  }
  let key = match x.first_keyframe {
    None => true // BlockGroup > Block 没有关键帧标志：由帧头自己判（非关键帧会被拒）
    Some(k) => k
  }
  if !key || t.codec_id != Some("V_VP9") {
    return
  }
  match mkv_vp9_keyframe_facts(data) {
    None => ()
    Some((profile, depth, chroma)) => {
      if t.cp_bit_depth < 1 && t.bits_per_channel < 1 {
        t.cp_bit_depth = depth
      }
      if t.cp_chroma < 0 {
        t.cp_chroma = chroma
      }
      if t.grade is None {
        t.grade = Some({
          profile,
          constraints: -1,
          level: -1,
          tier: -1,
          compat_rext: false,
          ref_frames: -1L,
          cabac: None,
        })
      }
    }
  }
}

///|
/// AC-3 同步帧头的 frame size（ETSI TS 102 366 表 4-13/4-14，fscod / frmsizecod 查表）：同步字 0x0B77 且 fscod ≤ 3 才有；
/// 返回 (采样率代码 fscod, 帧字节数)。
fn mkv_ac3_frame_size(frame : Bytes) -> (Int32, Int32)? {
  if frame.length() < 4 {
    return None
  }
  if frame[0] != b'\x0B' || frame[1] != b'\x77' {
    return None
  }
  let b2 = frame[2].to_int()
  let b3 = frame[3].to_int()
  let fscod = (b2 >> 6) & 0x03
  if fscod == 3 {
    return None
  }
  let frmsizecod = b3 & 0x3F
  if frmsizecod > 37 {
    return None
  }
  let bitrate_kbps = match fscod {
    0 =>
      [
        32, 40, 48, 56, 64, 80, 96, 112, 128, 160, 192, 224, 256, 320, 384, 448,
        512, 576, 640,
      ][frmsizecod / 2]
    _ =>
      [32, 48, 56, 64, 80, 96, 112, 128, 160, 192, 224, 256, 320, 384][frmsizecod /
      2]
  }
  let framesize = if fscod == 0 {
    bitrate_kbps * 2 / 3 * 4
  } else if fscod == 1 {
    bitrate_kbps * 2 * 4
  } else {
    bitrate_kbps * 2 / 3 * 4
  }
  Some((fscod, framesize))
}

///|
/// 每声道源采样数：只在「全部块帧数据等长、不带 lacing、首块是 AC-3 同步帧且声明的帧长恰等于块帧数据长度」时给
///（此时每块恰一个同步帧 = 6 块 × 256 采样）；其它编码 / 不等长 / 带lacing → None（帧数据里的帧数不读，不由时长推算）。
fn mkv_payload_samples(t : MkvTrack, payload_ok~ : Bool) -> Int64? {
  if !payload_ok || t.track_type != 2 {
    return None
  }
  let x = match t.payload {
    None => return None
    Some(v) => v
  }
  if x.count <= 0L || x.laced || !x.uniform_size {
    return None
  }
  if t.codec_id != Some("A_AC3") {
    return None
  }
  let data = match x.first_data {
    None => return None
    Some(d) => d
  }
  // 首块副本可能被截到 mkv_frame_head_cap：帧长不大于副本长度才核得了
  match mkv_ac3_frame_size(data) {
    None => None
    Some((_, frame_size)) =>
      // 帧长只从同步帧头查表（前 4 字节），与首块帧数据长度逐一相等才认「每块恰一帧」
      if frame_size.to_int64() == x.first_size {
        Some(x.count * ac3_samples_per_block * 6L)
      } else {
        None
      }
  }
}

///|
/// 1.5：A_AC3 轨从首块副本（≥ 8 字节）解 AC-3 同步帧头取 bsmod / acmod → 服务类型；副本不足 8 字节、不是 AC-3 头、
/// 载荷事实不完整、非 A_AC3 一律 None（E-AC-3 走 A_EAC3，不进这里）
fn mkv_payload_ac3_service_kind(t : MkvTrack, payload_ok~ : Bool) -> String? {
  if !payload_ok || t.codec_id != Some("A_AC3") {
    return None
  }
  let x = match t.payload {
    Some(p) => p
    None => return None
  }
  let data = match x.first_data {
    Some(d) => d
    None => return None
  }
  match ac3_parse_ac3_head(data) {
    Some(h) => ac3_service_kind(h.bsmod, h.acmod)
    None => None
  }
}

///|
/// 轨时长（纳秒时间基）：只在载荷事实完整时给。
fn mkv_payload_duration(t : MkvTrack, payload_ok~ : Bool) -> Duration? {
  if !payload_ok {
    return None
  }
  let x = match t.payload {
    None => return None
    Some(v) => v
  }
  let dd : Int64? = if t.dd_conflict { None } else { t.default_duration_ns }
  match mkv_payload_duration_ns(x, default_ns=dd) {
    None => None
    Some(ns) =>
      if ns > 0L {
        Duration::make(units=ns, timescale=1000000000L)
      } else {
        None
      }
  }
}

///|
/// 视频采样计时事实（MKV 口径：块时间戳 = 显示时间戳；间隔固定即块间隔唯一）。
fn mkv_payload_sampling(t : MkvTrack, payload_ok~ : Bool) -> VideoSampling? {
  if !payload_ok || t.track_type != 1 {
    return None
  }
  let x = match t.payload {
    None => return None
    Some(v) => v
  }
  if x.count <= 0L {
    return None
  }
  let samples = if x.laced { None } else { Some(x.count) }
  let constant = mkv_payload_constant(x)
  let last : Duration? = match mkv_payload_interval_ns(x) {
    Some(g) if g > 0L => Duration::make(units=g, timescale=1000000000L)
    _ => None
  }
  if samples is None && constant is None && last is None {
    None
  } else {
    Some({ samples, constant_interval: constant, last_interval: last, })
  }
}

///|
/// 轨码率 = 块元素总字节 × 8 ÷ 轨时长；只在载荷事实完整且时长可得时给。
fn mkv_payload_bitrate(t : MkvTrack, payload_ok~ : Bool) -> Int64? {
  if !payload_ok {
    return None
  }
  let x = match t.payload {
    None => return None
    Some(v) => v
  }
  if x.count <= 0L || x.bytes <= 0L {
    return None
  }
  iso_bitrate_of(x.bytes, mkv_payload_duration(t, payload_ok~))
}

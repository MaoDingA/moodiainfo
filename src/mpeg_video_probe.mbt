///|
// mpeg_video_probe.mbt — 裸视频基本流两族（只从 512 字节头窗取字节）：
//   MPEG-1/2（Mpeg12Video）：序列头 00 00 01 B3 → 12+12 位宽高、4 位帧率码、18 位码率；紧随的序列扩展 00 00 01 B5
//     （identifier 1）→ mpeg2video：宽高各扩 2 位、chroma_format、progressive_sequence → interlaced、帧率扩展 n/d。
//     帧率查 13818-2 表 6-4-1 有理数表（24000/1001 … 60/1）；码率 18 位非全 1 时 = (low18 | ext12<<18) × 400。
//   MPEG-4 Visual（Mpeg4Visual）：VOL 头 00 00 01 2x（按 14496-2 video_object_layer() 位序，与 mpeg_es.mbt 的校验同一走法）→
//     mpeg4：13 位宽高、interlaced、fixed_vop_rate=1 时的精确帧率 = time_res / fixed_vop_time_increment。
// 位序用 sniff.mbt 的 bits_be（MSB first）；任何越界读取按缺证处理，不猜。

///|
/// 13818-2 表 6-4-1：frame_rate_code 1..8 → (分子, 分母)
fn m12_frame_rate(code : Int32) -> (Int64, Int64)? {
  match code {
    1 => Some((24000L, 1001L))
    2 => Some((24L, 1L))
    3 => Some((25L, 1L))
    4 => Some((30000L, 1001L))
    5 => Some((30L, 1L))
    6 => Some((50L, 1L))
    7 => Some((60000L, 1001L))
    8 => Some((60L, 1L))
    _ => None
  }
}

///|
/// MPEG-1/2 视频码流从 `from` 起有界扫**首个** group_start_code（00 00 01 B8）：先遇到图像起始码 00 / 序列结束码 B7 / 扫到窗口尾 → None。
/// 读其后 4 字节，按 **MPEG-1 布局**：drop_frame_flag(1) time_code_hours(5) time_code_minutes(6) marker_bit(1)=1 time_code_seconds(6)
/// time_code_pictures(6) closed_gop_flag(1) broken_link_flag(1)（ffmpeg 写 MPEG-2 时也用这套位序）。marker ≠ 1、时 / 分 / 秒越界、
/// 字节不足 → None。帧号按 pictures 原值（drop_frame=1 的 30 fps 丢帧换算本库语料没有，不实现）。裸流 / MXF / GXF / PS 共用（1.4 的两个键）。
fn mpeg12_first_gop(
  head : Bytes,
  from~ : Int32,
  end~ : Int32,
) -> (String, Bool)? {
  let n = if end < head.length() { end } else { head.length() }
  let mut i = from
  while i + 4 <= n {
    let code = start_code_at(head, at=i, n~)
    if code == 0xB8 {
      if i + 8 > n {
        return None
      }
      let base = (i + 4) * 8
      let hh = bits_be(head, bit=base + 1, n=5).to_int()
      let mm = bits_be(head, bit=base + 6, n=6).to_int()
      let marker = bits_be(head, bit=base + 12, n=1).to_int()
      let ss = bits_be(head, bit=base + 13, n=6).to_int()
      let pic = bits_be(head, bit=base + 19, n=6).to_int()
      let closed = bits_be(head, bit=base + 25, n=1).to_int()
      if marker != 1 || hh > 23 || mm > 59 || ss > 59 {
        return None
      }
      return Some(
        (
          mpeg12_tc2(hh) +
          ":" +
          mpeg12_tc2(mm) +
          ":" +
          mpeg12_tc2(ss) +
          ":" +
          mpeg12_tc2(pic),
          closed == 1,
        ),
      )
    }
    if code == 0x00 || code == 0xB7 {
      return None
    }
    let next = next_start_code(head, from=i + 4, limit=n)
    if next >= n {
      return None
    }
    i = next
  }
  None
}

///|
/// 两位零填充（time_code 的时 / 分 / 秒 / 帧）
fn mpeg12_tc2(v : Int32) -> String {
  if v < 10 {
    "0" + v.to_string()
  } else {
    v.to_string()
  }
}

///|
/// 1.6：MPEG-2 图像头 GOP 扫描的预算上限——喂入的字节总数与看过的图像头数；超限按「证不出」给 (None, None)。
let mpeg2_gop_max_bytes : Int64 = 8388608L

///|
/// 容器逐元素 / 逐包为 GOP 扫描读的头窗：I 帧的元素以序列头起头（序列头 12 + 扩展 10 + GOP 头 8 = 30 字节之后才是图像头），
/// 只读 6 字节会漏掉 I 图像头 → 读 64 字节（元素数 × 64 B，总量仍由状态机预算封顶）
let mpeg2_gop_head_window : Int32 = 64

///|
let mpeg2_gop_max_pictures : Int32 = 4096

///|
/// 1.6：MPEG-2 图像头 GOP 扫描（流式状态机，零大内存）：只吃各容器逐 PES / 逐元素 / 逐包读到的头窗字节，按字节找
/// 00 00 01 00（picture_start_code），读 temporal_reference 10 位之后的 picture_coding_type 3 位（1 I / 2 P / 3 B），
/// 并核紧跟的 picture_coding_extension（00 00 01 B5，identifier 8）的 picture_structure（H.262 §6.3.5：identifier 4 位、
/// f_code 4 × 4 位、intra_dc_precision 2 位之后的 2 位，即扩展第 3 字节的低 2 位；帧 = 3）：只有帧图像才计数，场图像
///（1 / 2）的 GOP 边界不是一帧 → 不给。
/// 从第 1 个 I 起计数，遇第 2 个 I 停：length = 两 I 之间的图像数（含首 I，不含第二 I：I P×11 I → 12），
/// b_frames = 期间有没有 B。非法类型 / 截断 / 预算上限 → (None, None)；喂入字节里的其它起始码（序列头 / 扩展 / GOP 头 /
/// 用户数据）跳过。只在 active 时才需要继续喂。
priv struct Mpeg2GopScan {
  mut started : Bool
  mut count : Int32
  mut b : Bool
  /// 看到第二个 I（或已判坏）后不再吃
  mut done : Bool
  mut bad : Bool
  /// 0 找起始码；1 等起始码值；2 等图像头字节 4；3 等字节 5；4 等扩展 identifier（第 1 字节）；5 跳第 2 字节；6 = 第 3 字节
  mut phase : Int32
  mut reg : Int32
  mut n : Int32
  mut fed : Int64
  mut pictures : Int32
}

///|
fn Mpeg2GopScan::new() -> Mpeg2GopScan {
  {
    started: false,
    count: 0,
    b: false,
    done: false,
    bad: false,
    phase: 0,
    reg: 0,
    n: 0,
    fed: 0L,
    pictures: 0,
  }
}

///|
fn Mpeg2GopScan::active(self : Mpeg2GopScan) -> Bool {
  !self.done && !self.bad
}

///|
/// 喂一段头窗字节（任意切法都行：状态机按字节推进，跨段保留 reg / phase）。
fn Mpeg2GopScan::feed(self : Mpeg2GopScan, chunk : Bytes) -> Unit {
  if !self.active() {
    return
  }
  for i in 0..<chunk.length() {
    if self.fed >= mpeg2_gop_max_bytes {
      self.bad = true
      self.done = true
      return
    }
    self.fed = self.fed + 1L
    let byte = chunk[i].to_int()
    match self.phase {
      0 => {
        self.reg = ((self.reg << 8) | byte) & 0xFFFFFF
        if self.n < 3 {
          self.n = self.n + 1
        }
        if self.n == 3 && self.reg == 1 {
          self.phase = 1
        }
      }
      1 => {
        self.reg = 0
        self.n = 0
        if byte == 0x00 {
          self.phase = 2
        } else if byte == 0xB5 {
          self.phase = 4
        } else {
          self.phase = 0
        }
      }
      2 => self.phase = 3
      3 => {
        // 图像头第 2 字节：bit 5..3 = picture_coding_type（1 I / 2 P / 3 B）。内联（结构体方法的 self 按值传入，
        // 嵌套 self.xxx() 的写回会丢，只有直接接收者有 copy-out）
        self.phase = 0
        self.pictures = self.pictures + 1
        if self.pictures > mpeg2_gop_max_pictures {
          self.bad = true
          self.done = true
          return
        }
        let kind = (byte >> 3) & 7
        if kind < 1 || kind > 3 {
          self.bad = true
          self.done = true
          return
        }
        if kind == 1 {
          if self.started {
            self.done = true
          } else {
            // 起算：首个 I 自己算 1（GOP 长度含首 I：I P×11 I → 12）
            self.started = true
            self.count = 1
          }
        } else if self.started {
          self.count = self.count + 1
          if kind == 3 {
            self.b = true
          }
        }
      }
      4 =>
        // 扩展 identifier 在高 4 位；只有图像编码扩展（8）带 picture_structure
        self.phase = if byte >> 4 == 8 { 5 } else { 0 }
      5 => self.phase = 6
      6 => {
        self.phase = 0
        // 第 3 字节：高 6 位 = f_code[1][1] 4 位 + intra_dc_precision 2 位，低 2 位 = picture_structure
        if (byte & 3) != 3 {
          // 场图像：上下场各有一个图像头，GOP 边界不是一帧 → 不给
          self.bad = true
          self.done = true
        }
      }
      _ => ()
    }
    if !self.active() {
      return
    }
  }
}

///|
/// 两 I 之间的图像数（含首 I）；没收口 / 坏 → None
fn Mpeg2GopScan::length(self : Mpeg2GopScan) -> Int32? {
  if self.done && !self.bad && self.started {
    Some(self.count)
  } else {
    None
  }
}

///|
/// 期间有没有 B 帧；没收口 / 坏 → None
fn Mpeg2GopScan::b_frames(self : Mpeg2GopScan) -> Bool? {
  if self.done && !self.bad && self.started {
    Some(self.b)
  } else {
    None
  }
}

///|
/// 头窗是不是 MPEG-1/2 视频流（序列头 / 扩展 / GOP 头 / 图像头任一起始码）：容器决定要不要为 GOP 扫描多读元素头
fn mpeg2_video_head(head : Bytes?) -> Bool {
  let h = match head {
    None => return false
    Some(v) => v
  }
  if h.length() < 4 {
    return false
  }
  if h[0] != 0 || h[1] != 0 || h[2] != 1 {
    return false
  }
  let c = h[3].to_int()
  c == 0xB3 || c == 0xB5 || c == 0xB8 || c == 0x00
}

///|
/// MPEG-1/2 的 VBV 缓冲区大小（字节；H.262 §6.3.3）：序列头（起点 00 00 01 B3）bit_rate 18 位 + marker 之后是
/// vbv_buffer_size_value 10 位（bit 83）；MPEG-2 的 sequence_extension（B5，identifier = 1）里 marker_bit 之后是
/// vbv_buffer_size_extension 8 位（扩展起点 +4 字节再 +32 位）。两者拼成 18 位整数：extension 占 bit 10..17、value 占
/// bit 0..9，vbv_buffer_size = (extension << 10) | value，单位 16 × 1024 bit = 2048 字节 → bytes = units × 2048。
/// value 与 extension 全 0 → None；ext_at < 0 或扩展不是 MPEG-2 的 → 只按 value。
fn mpeg12_vbv_buffer_size(head : Bytes, ext_at~ : Int32) -> Int64? {
  let n = head.length()
  if n < 12 {
    return None
  }
  let val = bits_be(head, bit=83, n=10).to_int64()
  if val < 0L {
    return None
  }
  let mut ext = 0L
  if ext_at >= 0 &&
    ext_at + 10 <= n &&
    start_code_at(head, at=ext_at, n~) == 0xB5 {
    let b = (ext_at + 4) * 8
    if bits_be(head, bit=b, n=4) == 1 && b + 40 <= n * 8 {
      ext = bits_be(head, bit=b + 32, n=8).to_int64()
    }
  }
  let units = (ext << 10) | val
  if units <= 0L || units > 4611686018427387903L {
    None
  } else {
    Some(units * 2048L)
  }
}

///|
/// 序列头（起点就是 00 00 01 B3）的两个量化矩阵装载标志：+11 的 bit1 intra、bit0 非 intra（intra 装载时非 intra 在 +75 最低位）；
/// 两个都为 0 → Some(true)（默认矩阵），任一为 1 → Some(false)；头不足 12 字节或 intra 装载时矩阵体不完整（after < 0）→ None。
/// 裸 MPEG-2 / GXF / MXF / PS 视频共用（1.3 的 matrix_default）。
fn mpeg12_matrix_default(head : Bytes) -> Bool? {
  let n = head.length()
  if n < 12 {
    return None
  }
  let after = mpeg12_after_matrices(head, s=0, n~)
  if after < 0 {
    return None
  }
  let load_intra = (head[11].to_int() >> 1) & 1
  let load_non = if load_intra == 1 {
    head[75].to_int() & 1
  } else {
    head[11].to_int() & 1
  }
  Some(load_intra == 0 && load_non == 0)
}

///|
/// MPEG-1/2 裸流事实：序列头在 0；序列扩展（若有）用 next_start_code 定位
fn m12_facts(head : Bytes) -> VideoTrack? {
  let n = head.length()
  if n < 64 || !mpeg12_video_header_ok(head) {
    return None
  }
  let hs = bits_be(head, bit=32, n=12)
  let vs = bits_be(head, bit=44, n=12)
  let frc = bits_be(head, bit=60, n=4)
  let br18 = bits_be(head, bit=64, n=18)
  let after = mpeg12_after_matrices(head, s=0, n~)
  if hs <= 0 || vs <= 0 || after < 0 {
    return None
  }
  let matrix_default = match mpeg12_matrix_default(head) {
    Some(v) => v
    None => return None
  }
  // 1.4：矩阵之后（序列扩展再之后）的首个 GOP 头；没有 / 坏 → None，不影响其它事实
  let first_gop = mpeg12_first_gop(head, from=after, end=n)
  let mut width = hs
  let mut height = vs
  let mut codec = "mpeg1video"
  let mut chroma_fmt = -1
  let mut interlaced = None
  let mut ext_n = 0
  let mut ext_d = 0
  let mut br_ext = -1
  let mut profile : String? = None
  let mut level : String? = None
  let mut bit_depth : Int32? = None
  // 序列扩展：紧随矩阵之后的起始码是 B5
  let sc = next_start_code(head, from=after, limit=n)
  if sc + 4 <= n && start_code_at(head, at=sc, n~) == 0xB5 {
    let b = (sc + 4) * 8
    if b + 48 <= n * 8 {
      let ident = bits_be(head, bit=b, n=4)
      if ident == 1 {
        codec = "mpeg2video"
        // profile_and_level_indication：identifier 之后的 8 位（ISO/IEC 13818-2 6.2.2.3）；档位名见 mpeg2_profile_level
        let pal = bits_be(head, bit=b + 4, n=8).to_int()
        let (pn, ln) = mpeg2_profile_level(pal)
        profile = pn
        level = ln
        bit_depth = mpeg2_bit_depth(pal, chroma_of_ext(head, b))
        let progressive = bits_be(head, bit=b + 12, n=1)
        chroma_fmt = bits_be(head, bit=b + 13, n=2)
        width = hs | (bits_be(head, bit=b + 15, n=2) << 12)
        height = vs | (bits_be(head, bit=b + 17, n=2) << 12)
        br_ext = bits_be(head, bit=b + 19, n=12)
        // marker 1 @b+31、vbv_buffer_size_extension 8、low_delay 1 → 帧率扩展 n 2 位 @b+41、d 5 位 @b+43
        ext_n = bits_be(head, bit=b + 41, n=2)
        ext_d = bits_be(head, bit=b + 43, n=5)
        interlaced = Some(progressive == 0)
      }
    }
  }
  // 1.5：VBV 缓冲区大小；序列扩展（若有）作为 extension 来源，MPEG-1 没有 → 只按 value
  let vbv_buffer_size = mpeg12_vbv_buffer_size(
    head,
    ext_at=if sc + 4 <= n && start_code_at(head, at=sc, n~) == 0xB5 {
      sc
    } else {
      -1
    },
  )
  // 帧率：表值 × (n+1)/(d+1)，精确有理数
  let frame_rate = match m12_frame_rate(frc) {
    Some((num, den)) =>
      cf_rate(num * (ext_n.to_int64() + 1L), den=den * (ext_d.to_int64() + 1L))
    None => None
  }
  // 码率：18 位非全 1 → (low18 | ext<<18) × 400（扩展只在序列扩展里）；全 1 = 未指定
  let bitrate = if br18 != 0x3FFFF {
    let low = br18.to_int64()
    let rate = (if br_ext >= 0 { low | (br_ext.to_int64() << 18) } else { low }) *
      400L
    if rate <= 9223372036854775807L {
      Some(rate)
    } else {
      None
    }
  } else {
    None
  }
  let track = cf_video(
    id=1,
    codec~,
    width~,
    height~,
    frame_rate~,
    bitrate~,
    interlaced~,
    bit_depth~,
    chroma_subsampling=if chroma_fmt < 0 { None } else { cf_chroma(chroma_fmt) },
  )
  Some({
    ..track,
    profile,
    level,
    tier: None,
    matrix_default: Some(matrix_default),
    mpeg2_gop_timecode: match first_gop {
      Some((tc, _)) => Some(tc)
      None => None
    },
    mpeg2_first_gop_closed: match first_gop {
      Some((_, closed)) => Some(closed)
      None => None
    },
    vbv_buffer_size,
    // 1.6：裸流只看 512 字节头窗，没有第二个 I 可收口 → 不扫 GOP
    mpeg2_gop_length: None,
    mpeg2_b_frames: None,
  })
}

///|
/// 序列扩展正文里的 chroma_format（identifier 4 + profile_and_level 8 之后的 1 位 progressive 再 2 位）：bit b+13 起 2 位。
fn chroma_of_ext(head : Bytes, b : Int32) -> Int32 {
  bits_be(head, bit=b + 13, n=2).to_int()
}

///|
/// MPEG-2 Video 的 (档位, 级别) 规范名（ISO/IEC 13818-2 表 8-2）：profile_and_level_indication 高 4 位是档位
/// （0001 High / 0010 Spatially Scalable / 0011 SNR Scalable / 0100 Main / 0101 Simple / 1000 4:2:2），
/// 低 4 位是级别（0100 High / 0110 High 1440 / 1000 Main / 1010 Low）；4:2:2 档（Amendment 3）的级别另编码
/// （0010 High / 0101 Main）。escape（任一半字节为 0000）与表外值 → None。
fn mpeg2_profile_level(pal : Int32) -> (String?, String?) {
  let hi = (pal >> 4) & 0xF
  let lo = pal & 0xF
  let profile = match hi {
    1 => Some("High")
    2 => Some("Spatially Scalable")
    3 => Some("SNR Scalable")
    4 => Some("Main")
    5 => Some("Simple")
    8 => Some("4:2:2")
    _ => None
  }
  let level = if hi == 8 {
    match lo {
      2 => Some("High")
      5 => Some("Main")
      _ => None
    }
  } else {
    match lo {
      4 => Some("High")
      6 => Some("High 1440")
      8 => Some("Main")
      10 => Some("Low")
      _ => None
    }
  }
  (profile, level)
}

///|
/// MPEG-2 Video 的位深：Simple / Main / High 档（ISO/IEC 13818-2 6.x）与 4:2:2 档的 4:2:0 内容都只定义 8 位样本；
/// 4:2:2 / 空间 / 信噪比可分级档不按档位定（序列扩展没有位深字段）→ None。
fn mpeg2_bit_depth(pal : Int32, chroma_fmt : Int32) -> Int32? {
  let hi = (pal >> 4) & 0xF
  if chroma_fmt == 1 && (hi == 1 || hi == 4 || hi == 5 || hi == 8) {
    Some(8)
  } else {
    None
  }
}

///|
/// MPEG-4 Visual VOL 事实（与 mpeg_es.mbt `mpeg4_vol_parse` 同一位序，这里把字段取出来）
fn m4_vol_facts(head : Bytes, at : Int32) -> VideoTrack? {
  let n = head.length()
  if at < 0 || mpeg4_vol_parse(head, at~, n~) <= 0 {
    return None
  }
  let r = M4Bits::make(head, at~, n~)
  let is_ol = r.b1(9)
  let mut p = 10
  if is_ol == 1 {
    p = 17
  }
  let aspect = r.bn(p, 4)
  p = p + 4
  if aspect == 15 {
    p = p + 16
  }
  let vc = r.b1(p)
  p = p + 1
  if vc == 1 {
    p = p + 4
  }
  p = p + 2 + 1
  let time_res = r.bn(p, 16)
  p = p + 16 + 1
  let fixed_vop = r.b1(p)
  p = p + 1
  let mut fixed_inc = 0
  let mut bits = 1
  let mut vv = time_res - 1
  while vv > 1 {
    bits += 1
    vv = vv >> 1
  }
  if fixed_vop == 1 {
    fixed_inc = r.bn(p, bits)
    p = p + bits
  }
  p = p + 1
  let width = r.bn(p, 13)
  p = p + 13 + 1
  let height = r.bn(p, 13)
  p = p + 13 + 1
  // height 后：interlaced 1
  let interlaced = r.b1(p)
  if width <= 0 || height <= 0 || interlaced < 0 {
    return None
  }
  let frame_rate = if fixed_vop == 1 && fixed_inc > 0 && time_res > 0 {
    cf_rate(time_res.to_int64(), den=fixed_inc.to_int64())
  } else {
    None
  }
  Some(
    cf_video(
      id=1,
      codec="mpeg4",
      width~,
      height~,
      frame_rate~,
      interlaced=Some(interlaced == 1),
      chroma_subsampling=Some(ChromaFormat::Yuv420),
    ),
  )
}

///|
/// MPEG-4 Visual 裸流：找首个 VOL（20..2F），没有就按识别事实出空轨表
fn m4_make_report(head : Bytes, size : Int64) -> Report {
  let n = head.length()
  let mut at = 0
  let mut found = -1
  while at + 4 <= n {
    let sc = start_code_at(head, at~, n~)
    if sc >= 0x20 && sc <= 0x2F {
      found = at
      break
    }
    at = next_start_code(head, from=at + 1, limit=n)
  }
  let tracks : Array[Track] = if found >= 0 {
    match m4_vol_facts(head, found) {
      Some(v) => [Video(v)]
      None => []
    }
  } else {
    []
  }
  Report::{
    container: Mpeg4Visual,
    file_size: size,
    duration: None,
    bitrate: None,
    tags: [],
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
fn m12_make_report(head : Bytes, size : Int64) -> Report {
  let facts = m12_facts(head)
  let bitrate = match facts {
    Some(v) => v.bitrate
    None => None
  }
  let tracks : Array[Track] = match facts {
    Some(v) => [Video(v)]
    None => []
  }
  Report::{
    container: Mpeg12Video,
    file_size: size,
    duration: None,
    bitrate,
    tags: [],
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

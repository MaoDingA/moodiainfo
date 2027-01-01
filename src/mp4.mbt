// mp4.mbt — MP4/MOV（ISO base media file format / QuickTime）元数据解析。
//
// 纯同步函数：输入是文件字节，输出是读到的事实。只读盒结构与轨道元数据，
// 不展开媒体载荷（mdat、moof 的采样数据一律跳过）；所有读取都以数据长度为界，
// 越界一律按缺值处理（None / 0 / 空串），不抛错、不 panic。

// ---------- 字节原语 ----------

///|
/// 从 `data` 的 `at` 起读 `width` 字节（1..8）的大端无符号整数，返回 Int64。
/// 越界或宽度非法返回 0。用乘法累加，不用位运算。
fn iso_uint(data : Bytes, at : Int32, width : Int32) -> Int64 {
  if at < 0 || width < 1 || width > 8 || at + width > data.length() {
    return 0
  }
  let mut v : Int64 = 0
  for i = at; i < at + width; i = i + 1 {
    match data.get(i) {
      Some(b) => v = v * 256 + b.to_int64()
      None => ()
    }
  }
  v
}

///|
/// 读 `at` 处的一个字节，返回 Int；越界返回 0。
fn iso_byte(data : Bytes, at : Int32) -> Int32 {
  match data.get(at) {
    Some(b) => b.to_int()
    None => 0
  }
}

///|
/// FourCC 字符串：可打印 ASCII 原样保留，不可打印与越界的字节换成 "?"（与 sniff 同约定）。
fn iso_fourcc(data : Bytes, at : Int32) -> String {
  let mut out = ""
  for i = at; i < at + 4; i = i + 1 {
    match data.get(i) {
      Some(b) =>
        if b.to_int() >= 0x20 && b.to_int() <= 0x7E {
          out = out + b.to_char().to_string()
        } else {
          out = out + "?"
        }
      None => out = out + "?"
    }
  }
  out
}

///|
/// `flags` 的第 `bit` 位是否置位（用除法实现，不用位运算）。
fn iso_bit(flags : Int32, bit : Int32) -> Bool {
  let mut v = flags
  for j = 0; j < bit; j = j + 1 {
    v = v / 2
  }
  v % 2 == 1
}

///|
/// 盒头解读（本文件唯一一套，iso_box_span 与声明越界检查共用）：返回 (头长, 声明总长)。
/// size 字段 0 → 声明到 `length` 末尾（头 8）；size 字段 1 → 64 位 largesize（头 16），高 32 位 ≥ 2^31 不认；
/// 声明小于头、头字节没给全 → None。声明总长最高 2^63 − 1（hi ≤ 2^31 − 1、lo ≤ 2^32 − 1），乘加不回绕；
/// 调用方要和可用量比时先比再加减，不把声明加到偏移上。
fn iso_box_header(data : Bytes, at : Int32, length~ : Int64) -> (Int64, Int64)? {
  let at64 = at.to_int64()
  if at64 + 8 > length || at + 8 > data.length() {
    return None
  }
  let size_field = iso_uint(data, at, 4)
  if size_field == 0L {
    return Some((8L, length - at64))
  }
  if size_field == 1L {
    if at64 + 16 > length || at + 16 > data.length() {
      return None
    }
    let hi = iso_uint(data, at + 8, 4)
    let lo = iso_uint(data, at + 12, 4)
    if hi >= 2147483648L {
      return None
    }
    let size = hi * 4294967296L + lo
    // 声明小于头长（16 字节盒声明 < 16）是坏盒
    if size < 16L {
      return None
    }
    return Some((16L, size))
  }
  if size_field < 8L {
    return None
  }
  Some((8L, size_field))
}

///|
/// 盒范围核心（Int64）：`data` 只需含盒头，`length` 是 `data` 坐标系里的总长度。返回 (body_start, body_end)，
/// 声明长度超出 `length` 时截到末尾（截断）；坏盒返回 None。头解读全在 iso_box_header。
fn iso_box_span(data : Bytes, at : Int32, length~ : Int64) -> (Int64, Int64)? {
  let at64 = at.to_int64()
  match iso_box_header(data, at, length~) {
    None => None
    Some((header, size)) => {
      // 先比剩余长度再相加，避免溢出；范围核实后才允许调用方窄化
      let avail = length - at64
      let end = if size > avail { length } else { at64 + size }
      Some((at64 + header, end))
    }
  }
}

///|
/// 盒声明是否越过了「实际可用的盒尾」actual_end（被祖先边界或窗口裁过）：声明长与可用量先比、不加点，
/// 声明 > actual_end − at 即越过。声明本身非法（头不足 / 声明小于头 / largesize 高位置位）也算越过——调用方把这种盒
/// 按坏表处理，不靠遍历 break 放过。
fn iso_box_declared_over(
  data : Bytes,
  at : Int32,
  length~ : Int64,
  actual_end~ : Int32,
) -> Bool {
  let avail = actual_end.to_int64() - at.to_int64()
  match iso_box_header(data, at, length~) {
    None => true
    Some((_, size)) => size > avail
  }
}

///|
/// 窗口内解析用的盒范围：`data` 就是整段缓冲，范围按 Int64 核实后再窄化
/// （结果不超过 data 长度，窄化安全）。
fn iso_box_range(data : Bytes, at : Int32) -> (Int32, Int32)? {
  match iso_box_span(data, at, length=data.length().to_int64()) {
    None => None
    Some((bs, be)) => Some((bs.to_int(), be.to_int()))
  }
}

// ---------- 语言 ----------

///|
/// mdhd 语言码：3×5 位，每位的 1..26 对应 a..z；任一位超出范围返回 "und"。
fn iso_language(packed : Int32) -> String {
  if packed == 0x7FFF {
    // 0x7FFF：语言未定
    return "und"
  }
  if packed >= 0x400 {
    // 打包的 ISO 639-2/T 三字母：每个字符 = 码值 − 0x60，三个都得在 a..z 内
    let c1 = packed / 1024 % 32
    let c2 = packed / 32 % 32
    let c3 = packed % 32
    if c1 >= 1 && c1 <= 26 && c2 >= 1 && c2 <= 26 && c3 >= 1 && c3 <= 26 {
      (c1 + 96).unsafe_to_char().to_string() +
      (c2 + 96).unsafe_to_char().to_string() +
      (c3 + 96).unsafe_to_char().to_string()
    } else {
      "und"
    }
  } else {
    // 小于 0x400 放不下三个合法字符：QuickTime 旧式语言码（Macintosh 的语言 ID 表，0 = eng、1 = fre …），查表
    iso_apple_language(packed)
  }
}

// ---------- 编解码器命名 ----------

///|
fn iso_video_codec(fourcc : String) -> String? {
  match fourcc {
    "avc1" | "avc3" => Some("h264")
    "hev1" | "hvc1" => Some("hevc")
    // av01 ↔ av1C 接线（mp4av1_1）：编码名与 MKV 的 V_AV1 同一口径 "av1"
    "av01" => Some("av1")
    "apch" | "apcs" | "apcn" | "ap4h" => Some("prores")
    "AVdn" => Some("dnxhd")
    _ => None
  }
}

///|
fn iso_audio_codec(fourcc : String) -> String? {
  match fourcc {
    "mp4a" => Some("aac")
    "sowt" => Some("pcm_s16le")
    "twos" => Some("pcm_s16be")
    _ => None
  }
}

///|
fn iso_is_pcm(fourcc : String) -> Bool {
  match fourcc {
    "sowt" | "twos" | "in24" | "in32" | "fl32" | "fl64" | "alaw" | "ulaw" =>
      true
    _ => false
  }
}

///|
/// 条目标识自带的位深：Apple QuickTime File Format「Sound Sample Descriptions」定义 in24 = 24 位小端整数、in32 = 32 位小端整数、
/// fl32 = 32 位 IEEE float、fl64 = 64 位 IEEE float（ISO/IEC 14496-12 注册同名；真实样本 mov_prores_pcm_tc_df2997.mov 的
/// SoundDescription samplesize 恒写 16、ffmpeg 以 pcm_s24le 写出）；其余标识 → None（仍按 samplesize）
fn iso_pcm_inherent_depth(fourcc : String) -> Int32? {
  match fourcc {
    "in24" => Some(24)
    "in32" | "fl32" => Some(32)
    "fl64" => Some(64)
    _ => None
  }
}

///|
/// 每声道每样本字节（已知位深 → 位深 ÷ 8）：sowt / twos / alaw / ulaw 按 SoundDescription 的 samplesize（8 的倍数、8..32），
/// in24 / in32 / fl32 / fl64 按标识；算不出 → None
fn iso_pcm_unit_bytes(fourcc : String, sample_size : Int32) -> Int32? {
  match iso_pcm_inherent_depth(fourcc) {
    Some(d) => Some(d / 8)
    None =>
      if iso_is_pcm(fourcc) &&
        sample_size >= 8 &&
        sample_size <= 32 &&
        sample_size % 8 == 0 {
        Some(sample_size / 8)
      } else {
        None
      }
  }
}

///|
/// PCM 的每声道采样数：stsz 统一尺寸恰等于「声道数 × 每样本字节」、stsz 与 stts 样本数一致、两张表都完好时 = 样本数
///（一样本一帧；变长表 / 不符 / 坏表 / 声道未知 → None）
fn iso_pcm_samples(info : MdiaInfo) -> Int64? {
  if !info.stsz_seen ||
    info.stsz_bad ||
    info.stts_bad ||
    info.channels <= 0 ||
    info.stsz_count != info.stts_sum ||
    info.stsz_min != info.stsz_max {
    return None
  }
  let unit = match iso_pcm_unit_bytes(info.codec_id, info.sample_size) {
    None => return None
    Some(v) => v
  }
  // 先比后乘：声道 × 字节不回绕
  if info.channels.to_int64() > 2147483647L / unit.to_int64() {
    return None
  }
  if info.stsz_uniform == (info.channels * unit).to_int64() &&
    info.stsz_count > 0L {
    Some(info.stsz_count)
  } else {
    None
  }
}

///|
/// 本单新增的视频编码名（mp4_codec1）：只按条目标识、用项目既有命名——apco / ap4x 与既有 apch / apcs / apcn / ap4h 同叫 prores；
/// vp08 → vp8、vp09 → vp9（MKV V_VP8 / V_VP9、AVI VP80 同名）。不从名字猜 profile / 位深 / 带内参数；其余未知不猜
fn iso_video_codec_new(fourcc : String) -> String? {
  match fourcc {
    "apco" | "ap4x" => Some("prores")
    "vp08" => Some("vp8")
    "vp09" => Some("vp9")
    _ => None
  }
}

///|
/// 本单新增的音频编码名（mp4_codec1）：alac → alac（MKV A_ALAC / CAF 同名）、alaw → pcm_alaw、ulaw → pcm_mulaw（WAV 6 / 7 与 CAF 同名）。
/// 非整数 16 位 PCM 按条目标识的规范定义命名（Apple QuickTime File Format「Sound Sample Descriptions」：
/// in24 = 24 位小端整数、in32 = 32 位小端整数、fl32 = 32 位 IEEE float、fl64 = 64 位 IEEE float；ISO/IEC 14496-12 注册同名；
/// 真实样本 mov_prores_pcm_tc_df2997.mov 由 ffmpeg 以 pcm_s24le 写出、条目标识即 in24）：
/// in24 → pcm_s24le、in32 → pcm_s32le、fl32 → pcm_f32le、fl64 → pcm_f64le（字节序与格式是标识定义的一部分，不是猜测）。
/// mp4a / 未知 / 加密（enca）不动
fn iso_audio_codec_new(fourcc : String) -> String? {
  match fourcc {
    "alac" => Some("alac")
    "alaw" => Some("pcm_alaw")
    "ulaw" => Some("pcm_mulaw")
    "in24" => Some("pcm_s24le")
    "in32" => Some("pcm_s32le")
    "fl32" => Some("pcm_f32le")
    "fl64" => Some("pcm_f64le")
    _ => None
  }
}

///|
/// 视觉采样条目的体长（不含盒头；VisualSampleEntry：保留 6 + dri 2 + 预定义 / 保留 2 + 2 + 预定义 12 + 宽高 4 + 水平 / 垂直分辨率 8 +
/// 保留 4 + 帧数 2 + 压缩器名 32 + 深度 2 + 预定义 2 = 78）
let iso_visual_entry_body : Int32 = 78

///|
/// 音频采样条目的基础体长（不含盒头；AudioSampleEntry：保留 6 + dri 2 + 保留 8 + 声道 2 + 采样大小 2 + 预定义 / 保留 4 + 采样率 4 = 28）
let iso_audio_entry_body : Int32 = 28

///|
/// 新名单的门（mp4_codec1；mp4_codec2 加长度核）：stsd 可信 + 首条目确实被样本用（stsc / 分片描述选择）+ 条目**实际完整长度**够
///（视觉 78 / 音频 28 字节体，不含 8 / 16 字节盒头；按条目自己的声明且在窗口里取 min，相邻条目的字节不算）；
/// 坏表 / 未选 / 混用 / 头不全 / 体不足一律不借
fn iso_codec_trusted(info : MdiaInfo, visual~ : Bool) -> Bool {
  let need = if visual { iso_visual_entry_body } else { iso_audio_entry_body }
  iso_stsd_trusted(info) &&
  iso_first_desc_applies(info) &&
  iso_frag_desc_applies(info) &&
  info.entry_body_len >= need
}

///|
/// 视频轨编码名：旧名单（iso_video_codec）按既有行为直接给；新名单只在 iso_codec_trusted 时给
fn iso_track_video_codec(info : MdiaInfo) -> String? {
  match iso_video_codec(info.codec_id) {
    Some(x) => Some(x)
    None =>
      if iso_codec_trusted(info, visual=true) {
        iso_video_codec_new(info.codec_id)
      } else {
        None
      }
  }
}

///|
/// mp4a 的 aac 误报压制（mp4_audio_id1）：soun 选中且可信的唯一完整 mp4a/esds 里，DecoderConfig 明确声明的是本地可核的非 AAC 音频对象
///（0x6B / 0x69 / 0xA5）→ 不再报 aac（codec 空、codec_id 保 mp4a）。证据不足（没走到 DecoderConfig / 截断 / 坏长度 / 伪签名 / 未知 OTI）、
/// esds 重复冲突、条目未选或 stsd 不可信 → 一律保旧 aac；没有证据精确识别子类型，不填 MP3 / AC-3
fn iso_mp4a_declares_non_aac(info : MdiaInfo) -> Bool {
  info.mp4a_oti >= 0 &&
  info.mp4a_oti != mp4a_oti_mpeg4_audio &&
  mp4a_oti_is_non_aac(info.mp4a_oti) &&
  iso_stsd_trusted(info) &&
  iso_first_desc_applies(info) &&
  iso_frag_desc_applies(info) &&
  info.entry_base_ok &&
  info.esds_seen &&
  !info.esds_bad
}

///|
/// 音频轨编码名：旧名单（iso_audio_codec）按既有行为直接给——唯 mp4a 在明确非 AAC 声明（iso_mp4a_declares_non_aac）时压掉 aac 误报；
/// 新名单只在 iso_codec_trusted 时给
fn iso_track_audio_codec(info : MdiaInfo) -> String? {
  match iso_audio_codec(info.codec_id) {
    Some("aac") =>
      if iso_mp4a_declares_non_aac(info) {
        None
      } else {
        Some("aac")
      }
    Some(x) => Some(x)
    None =>
      if iso_codec_trusted(info, visual=false) {
        iso_audio_codec_new(info.codec_id)
      } else {
        None
      }
  }
}

///|
fn iso_opt_str(s : String) -> String? {
  if s == "" {
    None
  } else {
    Some(s)
  }
}

// ---------- mdia 事实 ----------

///|
/// 从 mdia 里读到的一切（私有结构，不进报告接口）。
priv struct MdiaInfo {
  mut handler : String
  mut timescale : Int32
  mut duration : Int64
  mut language : String
  mut codec_id : String
  mut width : Int32
  mut height : Int32
  mut channels : Int32
  mut sample_rate : Int32
  mut sample_size : Int32
  mut common_delta : Int32
  /// stts 表的采样总数（sample_count 之和）；-1 = 没有可信的 stts。与 stsz 的样本数核不上时 stts 不采信（两种盒序都核）。
  mut stts_sum : Int64
  /// stts 坏表（版本 / 标志 / 条目数与盒长不符 / 零 delta / 高位 / 越出父 stbl / 声明超窗口 / 两个 stts 原始内容不同）：
  /// 不用 stts 的差值；坏了一次再来合法表也不恢复。
  mut stts_bad : Bool
  mut stts_seen : Bool
  /// 第一个 stts 在 moov 窗口里的体起点与体长：第二个 stts 直接对着窗口比原始字节（有界，不复制、不分配）。
  mut stts_at : Int32
  mut stts_len : Int64
  /// stts 里 count > 0 的不同 delta 个数（0 = 没有可信 stts / 空表）；= 1 即解码间隔固定（mp4_timing1，只给 VideoSampling 用）
  mut stts_distinct : Int32
  /// stts 最后一个 count > 0 条目的 delta（0 = 没有）；是解码顺序末采样在表里的间隔，不是最后显示帧的时长（mp4_timing1）
  mut stts_last_delta : Int32
  /// 第一张合法 stsz 的样本数原值（UInt32 按无符号读进 Int64）；-1 = 没读到。0 / 高位 / 缺失分开，不再靠 Int32 的正负猜。
  mut stsz_count : Int64
  /// 所有合法 stsz 样本数的最小 / 最大值（UInt32 原值，常量空间；初值 Int64 最大 / −1 = 没有合法表）：
  /// 使用处核「每张都等于 stts 采样总数」⇔ 最小 = 最大 = 总数；任何一张不等（不管第几张）都持续阻断，不受条数限制。
  mut stsz_min : Int64
  mut stsz_max : Int64
  /// 头部可读的 stsz 声明的样本数最大值（12 字节头齐、版本标志合法就读；变长表不完整也记；-1 = 没有可读头；mp4_timing2）：
  /// 空 stts 却声明了非零样本数 = 初段自相矛盾，三个采样事实都不出
  mut stsz_decl_max : Int64
  /// 有 moof 盒体没读全（窗口裁切 / 预算耗尽 / 底层短读；iso_top_box 在 moof 分支当场盖、moov 在后时在 moov 分支补盖；mp4_timing2）：
  /// 分片轨（有 trex）或已见分片的轨 → 全轨三项缺证；无 trex 的轨不受影响
  mut frag_unread : Bool
  /// moov 盒体没读全（16 MiB 窗口裁切 / 底层短读；mp4_timing3）：没读到的那截里可能有 mvex/trex，轨「不是分片轨」不可证——
  /// 文件里有 moof 或遍历没走完时，初段不能当整轨
  mut init_unread : Bool
  /// 顶层见过 moof 盒（moof 分支盖、moov 在后时在 moov 分支补盖；mp4_timing3）
  mut moof_seen : Bool
  /// 这条轨有分片的 tfhd 可读但 trun 不可用（盒体不足 8 字节 / 声明越过 traf 头都读不满；mp4_timing3）→ 分片集不齐，三个采样事实都不出
  mut frag_trun_bad : Bool
  /// stsz 的统一尺寸原值（0 = 逐样本表）。
  mut stsz_uniform : Int64
  /// stsz 坏表（版本 / 标志 / 变长表不完整 / 越出父 stbl / 声明超窗口 / 两个 stsz 不同 / 头非法）：核不了，不当矛盾。
  mut stsz_bad : Bool
  mut stsz_seen : Bool
  /// 样本数按 Int32 的旧值（只给 tmcd 门控用：> 0 才允许读首样本）；超出 Int32 或为 0 时是 0。
  mut frame_count : Int32
  // tmcd 采样条目（stsd 内）读到的原值；tmcd_seen 表示条目解析成功。
  // 布局（MI File_Mpeg4_Elements.cpp:7862 与 ffmpeg mov_write_tmcd_tag 双源一致）：
  // 条目 +20 = 时间码标志位（bit0 = 丢帧）、+24 = TimeScale、+28 = FrameDuration。
  mut tmcd_seen : Bool
  mut tmcd_flags : Int64
  mut tmcd_ts : Int32
  mut tmcd_frame_dur : Int32
  // tmcd 轨首样本 = 首帧时间码帧号（4 字节大端）；-1 表示未知。
  mut tmcd_start : Int64
  // stco 首块偏移与 stsz 首样本尺寸（读首样本用）。
  mut chunk0 : Int64
  mut first_sample_size : Int32
  // co64 首块偏移：stco 缺失或坏表时的回退值（取第一个有效值）。
  mut chunk0_co64 : Int64
  // 偏移表冲突：两张可辨的合法 stco / co64 不能证明相同 → 时间码起始帧不读（不按顺序挑一张）。
  // off_first 只记第一张合法偏移表的位置 / 声明长 / 类型（stco 2、co64 3），供后来的表比对。
  mut off_conflict : Bool
  mut off_first : IsoIndexTable?
  // stsc 采样-块映射表不可信（空表、首块号不为 1、每块采样数为 0 等）：
  // 索引不可信时 tmcd 首样本帧号不报，防坏索引读出伪时间码。
  mut stsc_broken : Bool
  // tmcd 条目在 stsd 中的序号（1 起）；0 表示没找到 tmcd 条目。
  mut tmcd_desc : Int32
  // stsc 首条目的 sample_description_index；0 表示无 stsc 或表不可信。
  // 首样本帧号要求它与 tmcd_desc 一致，否则索引指向的不是所用条目，留空。
  mut stsc_desc : Int32
  // stsd 首个视觉条目里 colr 盒（nclc / nclx）的 H.273 整数原值：-1 = 没读到。
  // 范围：-1 = 未写（nclc 没有、或 colr 不在）、0 = 有限、1 = 全范围（nclx 的 full_range_flag）。
  mut colr_primaries : Int32
  mut colr_transfer : Int32
  mut colr_matrix : Int32
  mut colr_range : Int32
  // 同一条目里第二个 colr 与第一个不同、或 colr 损坏 → 颜色整条不报。
  mut colr_bad : Bool
  mut colr_seen : Bool
  mut colr_at : Int32
  mut colr_len : Int64
  /// stsd 的 entry_count（stsd 的 ver/flags 合法、计数 ≥ 1 时才记；0 = 整张 stsd 不认）。
  mut stsd_count : Int32
  /// stsd 首见位置（重复 stsd 对着窗口比原始字节）、实际装得下的完整条目数（与 entry_count 不一致 → 颜色不报）。
  mut stsd_seen : Bool
  mut stsd_first : IsoIndexTable?
  mut stsd_count_ok : Bool
  /// stsd 自己坏了（结构非法 / 重复冲突 / 走查遇可辨非法头）：与 colr 坏分开——颜色、位深、色度、配置盒尺寸、VUI 都不借首条目。
  mut stsd_bad : Bool
  /// 分片轨的描述选择：这条轨 trex 的 default_sample_description_index（-1 = 没给，未知；0 = 显式 0 / 高位 / trex 坏 / 同轨重复冲突；
  /// 1 = 第 1 条；≥ 2 = 别的条目）；分片 tfhd 显式写了非 1 的描述索引 → frag_tfhd_bad（不借首条目）。
  mut trex_desc : Int32
  mut frag_tfhd_bad : Bool
  /// stsc 的描述索引是否「混用」：条目之间描述索引不同、或第二张 stsc 的首描述与第一张不同 → 不能把首条目的颜色当全轨颜色。
  mut stsc_desc_mixed : Bool
  mut stsc_table_seen : Bool
  /// 第一张可信 stsc 的位置 / 声明长（第二张先用有界比较证同一张，证不了才算矛盾；不拿第二张的计数去索引第一张）
  mut stsc_first : IsoIndexTable?
  // 配置盒（avcC / hvcC，见 mp4_vc.mbt）：只补条目没写的位深 / 色度 / 宽高，VUI 明确写了才给颜色（colr 优先）。
  // vc_bit_depth / vc_chroma / vc_primaries 等未读到 = -1；vc_width / vc_height 未读到 = 0。
  mut vc_seen : Bool
  mut vc_at : Int32
  mut vc_len : Int64
  mut vc_conflict : Bool
  mut vc_bit_depth : Int32
  mut vc_chroma : Int32
  mut vc_width : Int32
  mut vc_height : Int32
  /// 1.7：SPS 编码尺寸（只在 ≠ 显示尺寸时给；None = 无裁剪 / 未读到）
  mut vc_stored_width : Int32?
  mut vc_stored_height : Int32?
  mut vc_vui : Bool
  mut vc_primaries : Int32
  mut vc_transfer : Int32
  mut vc_matrix : Int32
  mut vc_full_range : Bool?
  // 扫描类型（mp4_avc_scan1）：同一可信 avcC 的解析结果里 frame_mbs_only_flag=1（只含帧）才算逐行；avc3 允许带内变化、
  // 子盒链走不完（坏盒）时不借——不猜具体值，组装处留空。独立场声明 fiel 的 field_count 在 fiel_fields（容器声明优先）
  mut vc_frame_only : Bool
  mut vc_chain_bad : Bool
  // 配置盒 / 帧头里的编码档位原值（1.0）：vc_profile 是 AVC / HEVC 的 profile_idc、AV1 的 seq_profile；
  // vc_constraints 是 AVC 的 constraint_set 标志；vc_level 是 AVC / HEVC 的 level_idc、AV1 的 seq_level_idx；
  // vc_tier 是 HEVC 的 general_tier_flag / AV1 的 seq_tier（0 / 1）；vc_compat_rext 是 HEVC 的兼容标志 flag[4]。
  // 原值为 -1 表示没读到；组装时按条目类型换成规范名，不跨编码借
  mut vc_profile : Int32
  mut vc_constraints : Int32
  mut vc_level : Int32
  /// AVC 的 avcC 里 SPS 的 max_num_ref_frames（ue(v) 原值）；-1 = 没读到或不是 AVC。1.1 起外露为视频轨 ref_frames
  mut vc_ref_frames : Int64
  mut vc_tier : Int32
  mut vc_compat_rext : Bool
  // 视觉条目里 fiel 盒的 field_count（1 逐行 / 2 隔行；-1 = 没有 fiel 或体不足 2 字节）：组装处按它优先于 SPS 给扫描类型
  mut fiel_fields : Int32
  // DNxHD（AVdn）首样本的 VC-3 图像头（mp4_facts.mbt 读、这里只存）：压缩 ID、位深指示（1 = 8 / 2 = 10 / 3 = 12）、
  // 是否 4:4:4、是否隔行；-1 / false = 没读到。门控见 iso_dnxhd_gates_ok
  mut dnxhd_cid : Int32
  mut dnxhd_depth_code : Int32
  mut dnxhd_444 : Bool
  mut dnxhd_interlaced : Bool?
  // 音频条目（mp4a）的 esds → AAC-LC AudioSpecificConfig（mp4_aac.mbt）：aac_rate / aac_channels 只补条目固定头没写（0）的采样率 / 声道数，
  // -1 = 没读到；esds_seen 记已见第一张（第二张不论异同 → esds_bad）；esds_bad = esds 损坏 / 两张 / 子盒链走不完 / 体超上限 → 不借
  //（mp4_aac2：不再留只为比较副本字节的位置与长度）
  mut esds_seen : Bool
  mut esds_bad : Bool
  mut aac_rate : Int32
  mut aac_channels : Int32
  /// mp4a 条目 esds 里 DecoderConfig 的 objectTypeIndication（mp4_audio_id1；-1 = 没走到 DecoderConfig）：0x40 = MPEG-4 Audio，
  /// 本地可核的三个非 AAC 对象（0x6B / 0x69 / 0xA5）在选中且可信时压掉 aac 误报（codec 空、codec_id 保 mp4a）
  mut mp4a_oti : Int32
  /// 同一遍 esds 走查里 ASC 的 audioObjectType（1.2；-1 = 没解析到 ASC）：oti 为 0x40 且本值 ≥ 1 时 codec_id 写 `mp4a-40-N`
  mut mp4a_aot : Int32
  /// 1.3：ASC 的 SyncExtension 显式 SBR 标志（-1 无扩展 / 0 false / 1 true）、GASpecificConfig 的 frameLengthFlag（-1 / 0 / 1）、
  /// DecoderConfig 的 maxBitrate 与 avgBitrate 关系（-1 不判 / 0 cbr / 1 vbr）
  mut mp4a_sbr : Int32
  mut mp4a_fl : Int32
  mut esds_bitrate_mode : Int32
  /// 1.3：avcC 里 PPS 的 entropy_coding_mode_flag（mp4_vc.mbt 经 avc_parse_config 读；-1 未读 / 0 / 1）
  mut vc_cabac : Int32
  /// stsd 首条目的基本头（盒头 + 保留 6 + data_reference_index 2 = 16 字节）齐不齐（mp4_subtitle1：字幕轨 codec 只在它为真时填）
  mut entry_base_ok : Bool
  /// stsd 首条目的实际完整体长（不含盒头；按条目自己的声明与窗口取 min，相邻条目的字节不算；mp4_codec2：新编码名按 78 / 28 核）
  mut entry_body_len : Int32
  // tmcd 首样本帧号除 mdat 载荷门控外的全部条件都满足（条目解析成功、样本数 >0、
  // stsc 可信且描述索引指向 tmcd 条目、样本尺寸为 4、偏移非 0）。
  // 真正的 4 字节读取由外层在收齐 mdat 区间后按需做（解析器不碰 I/O）。
  mut tmcd_gates_ok : Bool
  // stbl 样本索引（算轨码率用）；没有 stbl 或四件不齐为 None
  mut index : StblIndex?
  // 章节轨用（mp4_chap.mbt）：stts 的 (sample_count, sample_delta) 条目（只在表可信且条目数 ≤ iso_chap_max_entries 时填），
  // 以及这条轨是否被 tref/chap 认定为章节文本轨（认定后组装成 ChapterTrack 而不是 Subtitle）
  // trak 层的两件事实也放这里（tref 可能排在 mdia 之前，不能边走边写进会被 mdia 重置的 info，走完再写）：
  // tkhd flags bit0 = track_enabled（章节列表只认已启用轨发出的 chap 引用）；tref/chap 引用的 track_ID（有界 iso_chap_max_refs）
  mut tkhd_enabled : Bool
  /// tkhd flags bit1 = track_in_movie（1.2：default = enabled ∧ in_movie）；bit2 in_preview 不读
  mut tkhd_in_movie : Bool
  /// tkhd 的 alternate_group（v0 体内 +34、v1 +46，2 字节；0 = 不分组）
  mut tkhd_alt_group : Int32
  mut chap_refs : Array[Int32]
  stts_runs : Array[(Int64, Int64)]
  mut stts_runs_ok : Bool
  mut is_chapter : Bool
}

///|
/// 分片采样信息（私有）：轨 id、采样数、采样时长列表（每个 trun 最多 512 个，限读量）、
/// 该 trun 全部采样时长之和（逐样本时长之和，或 trun 缺时长时 tfhd 默认 × 条目数；
/// total 为 0 表示这个 trun 没有任何可用的时长来源）。
priv struct Frag {
  id : Int32
  // trun 的 sample_count（Int32 视图：超过就饱和在最大值，不回绕；真实条数在 count64）
  count : Int32
  // 实际解析的条目数（盒体装不下全部条目时少于 count；回退默认时长只按它乘，防超量）
  parsed : Int32
  // 前 512 条显式逐样本时长（限读量，众数已具代表性）
  deltas : Array[Int32]
  // 有任一 trun 带逐样本时长：explicit_total 是这些 trun 已解析条目之和
  has_explicit : Bool
  // 段里有的 trun 带逐样本时长、有的不带（mp4frag3：按来源各算各的再求和，不再一律 0）
  durs_mixed : Bool
  // 时长齐全：每条 trun 的条目都解析了；缺证（声明多于已解析）→ 时长算不出
  durs_full : Bool
  explicit_total : Int64
  // tfhd 的 default_sample_duration（mp4frag4 按 u32 原值存 Int64）：-1 表示 bit3 未置（没带，可回退 trex）；
  // ≥0 是显式值（0 也是显式零；0x80000000 等高位不按 Int32 位型当负数）
  tfhd_default : Int64
  // bit3 置位但字段实际只有 0–3 字节（截断）：值未知——不回退 trex、不从邻盒借字节（mp4frag4，#35）
  tfhd_dur_bad : Bool
  // 载荷：trun 逐样本尺寸之和（sizes_complete 为真才是全部条目）、tfhd 默认尺寸、
  // 首样本绝对偏移（data_start < 0 表示算不出：缺 data_offset 基准或条目没解析全）、
  // 逐 trun 可证载荷区间（mp4frag2：每段各自核是否在 mdat 里，后段的显式偏移不冒充首段）
  size_total : Int64
  sizes_complete : Bool
  data_start : Int64
  // 已解析条数的 Int64 原值（parsed 对外饱和在 Int32）
  parsed64 : Int64
  // 声明条数的 Int64 原值（count 对外饱和在 Int32；跨片累加用它，不拿饱和值冒充真值）
  count64 : Int64
  // 不带逐样本时长的 trun 的已解析条数之和（混合时长按来源求和用）
  dur_fallback_parsed : Int64
  // 逐 trun 可证载荷区间：只收算得出起点的段，坏段不清已证段（章节保护按它挡伪装载荷；mp4frag4）
  ranges : Array[(Int64, Int64)]
  // 每段都定位成功（全轨码率证明要它；任一段起点 / 尺寸算不出即假，ranges 仍保留已证段）
  ranges_full : Bool
  // 带逐样本时长的 trun 有截断 / 含不可表示表（原始条数 > Int32）/ 声明总和越界：显式时长事实只是半截——
  // 帧率退路不拿它当帧间隔（时长齐全另有 durs_full；条数 / 载荷事实照常按 Int64 原值记）
  durs_trunc : Bool
  // 显式时长表残缺：有置了逐样本时长标志（trun flags bit8）的 trun 截断（声明多于已解析）、且没有任何一条时长 trun 完整——
  // 帧率退路禁用显式众数，只允许回退独立头部声明（tfhd / trex 默认时长）；有一条完整的时长 trun 就不算（众数来自完整的那些）
  explicit_dur_trunc : Bool
  // —— 以下四项只给分片呈现跨度推导用（mp4_frag_span.mbt，frag_duration3），不影响任何旧字段 ——
  // 本段 tfdt 的 baseMediaDecodeTime（v0 u32 / v1 u64 原值）：-1 = 本段没有 tfdt；-2 = 有但坏（版本非 0/1、体截断、声明越过 traf）
  tfdt : Int64
  // 本段任一 trun 置了合成时间偏移位（bit11）：跨度推导不解析 ct，有就保守留空
  ct_present : Bool
  // 所属 moof 的 mfhd sequence_number（u32 原值）：-1 = moof 里没有 mfhd；-2 = 有但坏（体不足 8 / 声明越过 moof / 版本非 0 /
  // flags 非零 / moof 里不恰一个）。可变：iso_parse_moof 收尾时把 mfhd 不恰一个的 moof 整体记坏
  mut mfhd : Int64
  // 所属 moof 在文件里的序号（0 起，顶层遍历顺序；iso_top_box 盖）：真实 moof 边界，不靠 mfhd 值变化推断；-1 = 没盖
  mut moof_idx : Int64
  // 所在 traf 的 tfhd / trun 字段级畸形（frag_duration5）：tfhd 版本非 0、flags 带允许位（bit0/1/3/4/5/17）以外的位、
  // 声明的可选字段（bit0/1/4/5）装不下；或任一 trun 版本非 0、1、flags 带允许位（bit0/2/8/9/10/11）以外的位。
  // 布局不能完整解释 → 跨度推导留空；旧读取（轨时长 / 码率 / 载荷）照旧不受影响
  span_bad : Bool
}

///|
/// trex 三元组：(track_ID, default_sample_description_index, default_sample_duration)。描述索引 0 = 没给 / 非法；
/// 分片轨没有 stsc 映射时，样本用哪条描述由它（或分片 tfhd 显式改指）决定。
type TrexEntry = (Int32, Int32, Int32)

///|
fn iso_trex_default(trex : Array[TrexEntry], id : Int32) -> Int32 {
  for (tid, _, d) in trex {
    if tid == id {
      return d
    }
  }
  0
}

///|
/// 这条轨 trex 的 default_sample_description_index：-1 = 没有这条轨的 trex（未知，不表态）；0 = 显式 0 / 超 Int32 / trex 自己坏 /
/// 同轨重复且描述索引不同（已证坏或冲突）；≥ 1 = 显式值（同轨重复要全部相同才认，不分先后）。
fn iso_trex_desc(trex : Array[TrexEntry], id : Int32) -> Int32 {
  let mut found = -1
  for (tid, desc, _) in trex {
    if tid == id {
      if found == -1 {
        found = desc
      } else if desc != found {
        return 0
      }
    }
  }
  found
}

///|
/// 一条轨全部分片的采样时长之和（tick）：各分片先核乘加不溢出（mp4frag3），再累加、累加前核剩余；累加溢出 → 0（不报伪时长）。
/// 某个分片算不出（0）不影响求和——齐不齐由 iso_frag_durations_complete 单独判。
fn iso_frag_total(
  frags : Array[Frag],
  id : Int32,
  trex_default : Int32,
) -> Int64 {
  let int64_max = 9223372036854775807L
  let mut total = 0L
  for f in frags {
    if f.id == id {
      let t = iso_frag_total_of(f, trex_default)
      if t > 0L && total > int64_max - t {
        return 0L
      }
      total = total + t
    }
  }
  total
}

///|
/// 单个分片的采样时长之和（tick，mp4frag3 按来源各算各的）：
/// 带逐样本时长的 trun 取显式和；不带的按回退默认（tfhd 显式值优先、含显式零；否则 trex 默认）乘自己的已解析条数；
/// 回退那部分没有来源（tfhd 没带且 trex ≤ 0）→ 0（算不出）；任一 trun 缺证（声明 > 已解析）→ 0；
/// 乘法先核 `默认 > Int64 最大 ÷ 条数` 即溢出 → 0；加法先核剩余。
fn iso_frag_total_of(f : Frag, trex_default : Int32) -> Int64 {
  let int64_max = 9223372036854775807L
  // 缺证（声明 > 已解析）→ 算不出；混着却没有任何显式来源 → 事实自相矛盾，也按算不出
  if !f.durs_full || (f.durs_mixed && !f.has_explicit) {
    return 0L
  }
  let mut total = 0L
  if f.has_explicit {
    total = f.explicit_total
  }
  if f.dur_fallback_parsed > 0L {
    // 回退来源：tfhd 显式（含显式零）优先，零就是零；否则 trex；
    // bit3 置位却截断（tfhd_dur_bad）→ 来源未知，不回退 trex（mp4frag4，#35）
    if f.tfhd_dur_bad {
      return 0L
    }
    let fallback : Int64 = if f.tfhd_default >= 0L {
      f.tfhd_default
    } else if trex_default > 0 {
      trex_default.to_int64()
    } else {
      return 0L
    }
    // 先核乘法：fallback > Int64 最大 ÷ 条数 即溢出
    if fallback > int64_max / f.dur_fallback_parsed {
      return 0L
    }
    let part = fallback * f.dur_fallback_parsed
    if total > int64_max - part {
      return 0L
    }
    total = total + part
  }
  total
}

///|
fn iso_default_mdia() -> MdiaInfo {
  MdiaInfo::{
    handler: "",
    timescale: 0,
    duration: 0,
    language: "",
    codec_id: "",
    width: 0,
    height: 0,
    channels: 0,
    sample_rate: 0,
    sample_size: 0,
    common_delta: 0,
    stts_sum: -1L,
    stts_bad: false,
    stts_seen: false,
    stts_at: -1,
    stts_len: 0L,
    stts_distinct: 0,
    stts_last_delta: 0,
    stsz_count: -1L,
    stsz_min: 0x7FFFFFFFFFFFFFFFL,
    stsz_max: -1L,
    stsz_decl_max: -1L,
    frag_unread: false,
    init_unread: false,
    moof_seen: false,
    frag_trun_bad: false,
    stsz_uniform: -1L,
    stsz_bad: false,
    stsz_seen: false,
    frame_count: 0,
    tmcd_seen: false,
    tmcd_flags: 0,
    tmcd_ts: 0,
    tmcd_frame_dur: 0,
    tmcd_start: -1,
    chunk0: 0,
    first_sample_size: 0,
    chunk0_co64: 0,
    off_conflict: false,
    off_first: None,
    stsc_broken: false,
    tmcd_desc: 0,
    stsc_desc: 0,
    colr_primaries: -1,
    colr_transfer: -1,
    colr_matrix: -1,
    colr_range: -1,
    colr_bad: false,
    colr_seen: false,
    colr_at: -1,
    colr_len: 0L,
    stsd_count: 0,
    stsd_seen: false,
    stsd_first: None,
    stsd_count_ok: false,
    stsd_bad: false,
    trex_desc: -1,
    frag_tfhd_bad: false,
    stsc_desc_mixed: false,
    stsc_table_seen: false,
    stsc_first: None,
    vc_seen: false,
    vc_at: -1,
    vc_len: 0L,
    vc_conflict: false,
    vc_bit_depth: -1,
    vc_chroma: -1,
    vc_width: 0,
    vc_stored_width: None,
    vc_stored_height: None,
    vc_height: 0,
    vc_vui: false,
    vc_primaries: -1,
    vc_transfer: -1,
    vc_matrix: -1,
    vc_full_range: None,
    vc_frame_only: false,
    vc_chain_bad: false,
    vc_profile: -1,
    vc_constraints: -1,
    vc_level: -1,
    vc_ref_frames: -1L,
    vc_tier: -1,
    vc_compat_rext: false,
    fiel_fields: -1,
    dnxhd_cid: -1,
    dnxhd_depth_code: -1,
    dnxhd_444: false,
    dnxhd_interlaced: None,
    esds_seen: false,
    esds_bad: false,
    aac_rate: -1,
    aac_channels: -1,
    mp4a_oti: -1,
    mp4a_aot: -1,
    mp4a_sbr: -1,
    mp4a_fl: -1,
    esds_bitrate_mode: -1,
    vc_cabac: -1,
    entry_base_ok: false,
    entry_body_len: 0,
    tmcd_gates_ok: false,
    index: None,
    tkhd_enabled: false,
    tkhd_in_movie: false,
    tkhd_alt_group: 0,
    chap_refs: [],
    stts_runs: [],
    stts_runs_ok: false,
    is_chapter: false,
  }
}

///|
/// 解析 mdia（同步纯函数，不读 I/O）。
fn iso_parse_mdia(data : Bytes, start : Int32, end : Int32) -> MdiaInfo {
  let mut info = iso_default_mdia()
  let mut pos = start
  while pos + 8 <= end {
    match iso_box_range(data, pos) {
      None => break
      Some((bs, be0)) => {
        let typ = iso_fourcc(data, pos + 4)
        // 子盒一律以本 mdia 体尾为界：声明越过 mdia（读到下一盒 / 下一轨）的部分不认
        let be = if be0 > end { end } else { be0 }
        if typ == "mdhd" {
          let ver = iso_byte(data, bs)
          // 字段整个落在 mdhd 体内才读（短体 / 祖先裁短不借邻盒字节）：v0 timescale@+12 duration@+16 lang@+20；v1 +20 / +24(8) / +32
          if ver == 1 {
            if be - bs >= 24 {
              info.timescale = iso_uint(data, bs + 20, 4).to_int()
            }
            if be - bs >= 32 {
              info.duration = iso_uint(data, bs + 24, 8)
            }
            if be - bs >= 34 {
              info.language = iso_language(iso_uint(data, bs + 32, 2).to_int())
            }
          } else {
            if be - bs >= 16 {
              info.timescale = iso_uint(data, bs + 12, 4).to_int()
            }
            if be - bs >= 20 {
              info.duration = iso_uint(data, bs + 16, 4)
            }
            if be - bs >= 22 {
              info.language = iso_language(iso_uint(data, bs + 20, 2).to_int())
            }
          }
        } else if typ == "hdlr" {
          // handler_type 在体 +8（ver/flags 4 + pre_defined 4）：体不足 12 字节就不读，不借邻盒字节
          if be - bs >= 12 {
            info.handler = iso_fourcc(data, bs + 8)
          }
        } else if typ == "minf" {
          let mut p2 = bs
          while p2 + 8 <= be {
            match iso_box_range(data, p2) {
              None => break
              Some((bs2, be2)) => {
                let t2 = iso_fourcc(data, p2 + 4)
                // stbl 一律以本 minf 体尾为界：声明越过 minf 的部分不进 stbl 解析，也不进样本索引
                let be2c = if be2 > be { be } else { be2 }
                if t2 == "stbl" {
                  info = iso_parse_stbl(data, bs2, be2c, info)
                  info.index = iso_parse_stbl_index(data, bs2, be2c)
                }
                p2 = be2c
              }
            }
          }
        }
        pos = be
      }
    }
  }
  // tmcd 轨：首样本即首帧时间码帧号（4 字节大端；MI 伪时间码路径同样按
  // 「4 字节大端帧号」喂给时间码解析器）。只在条目解析成功、样本数大于 0、
  // 采样-块映射表可信且其描述索引指向所用 tmcd 条目、样本尺寸为 4、偏移非 0 时
  // 才允许外层去读；这 4 字节还必须完整落在某个实际 mdat 盒的载荷区间内
  // （mdat 区间在顶层遍历收齐后由外层核，见 iso_in_mdat_payload）。
  // 其余情况保持 -1（缺值留空），不输出伪帧号。
  info.tmcd_gates_ok = info.tmcd_seen &&
    info.frame_count > 0 &&
    !info.stsz_bad &&
    !info.stsc_broken &&
    !info.stsc_desc_mixed &&
    info.tmcd_desc > 0 &&
    info.stsc_desc == info.tmcd_desc &&
    info.first_sample_size == 4 &&
    !info.off_conflict &&
    info.chunk0 > 0
  info
}

///|
/// 从 `off` 字节起、共 `size` 字节是否完整落在某个 mdat 盒体载荷区间 `[at, at+len)` 内。
/// 两端都用 Int64 比较（区间是文件绝对坐标，可超过 2GiB），先比剩余量再相加。
fn iso_in_mdat_payload(
  off : Int64,
  size : Int64,
  mdats : Array[(Int64, Int64)],
) -> Bool {
  let n = mdats.length()
  let mut i = 0
  while i < n {
    let (at, len) = mdats[i]
    if off >= at && off + size <= at + len {
      return true
    }
    i = i + 1
  }
  false
}

///|
fn iso_parse_stbl(
  data : Bytes,
  start : Int32,
  end : Int32,
  base : MdiaInfo,
) -> MdiaInfo {
  let info = base
  let mut pos = start
  while pos + 8 <= end {
    match iso_box_range(data, pos) {
      None => {
        // 头非法（头不足 16 / 声明小于头 / largesize 高位置位）：类型是 stts / stsz 就按坏表记，不让 break 放过可辨识的坏表；
        // stsd / stsc 同理（好表之后再遇可辨的同类非法头不能当「缺失」）：stsd → colr_bad，stsc → stsc_broken 且算「见过」。
        // 类型字节只能在本盒头里读（pos + 8 ≤ data 长度），不借后一盒。
        if pos + 8 <= data.length() {
          let t = iso_fourcc(data, pos + 4)
          if t == "stts" {
            info.stts_bad = true
          } else if t == "stsz" {
            info.stsz_bad = true
          } else if t == "stsd" {
            info.colr_bad = true
            info.stsd_bad = true
          } else if t == "stsc" {
            info.stsc_broken = true
            info.stsc_table_seen = true
          }
        }
        break
      }
      Some((bs, be0)) => {
        let typ = iso_fourcc(data, pos + 4)
        // 子盒一律以本 stbl 体尾为界：声明越过 stbl（读到下一盒 / 下一轨）的部分不认
        let be = if be0 > end { end } else { be0 }
        if typ == "stsd" {
          // full box：ver/flags@bs+0，entry_count@bs+4，首条目盒从 bs+8 起。
          // stsd 自己先核：ver/flags 为 0、entry_count ≥ 1 且 ≤ Int32、声明不越过 stbl 尾（父尾截断 → 颜色不报；
          // 宽高 / 声道口径不动）；同一 stbl 第二个 stsd 对着窗口比原始字节（含盒头），不同 → colr_bad。
          // 首条目与条目走查一律用 iso_box_header 解头（本文件唯一一套头解读）：声明先和父剩余量比再相加；
          // 嵌套 size=0 不按「到末尾」解释、判坏；largesize 高位 ≥ 2^31 / 声明小于头 → None。
          let stsd_vf = iso_uint(data, bs, 4)
          let count64 = iso_uint(data, bs + 4, 4)
          let be64 = be.to_int64()
          let stsd_over = iso_box_declared_over(
            data,
            pos,
            length=data.length().to_int64(),
            actual_end=be,
          )
          // 结构非法的 stsd（ver/flags 非 0、entry_count 0 或高位、体不足 16）：颜色整条不报——不管它出现在好表前还是后，
          // 不跳过坏表保留先前颜色；宽高 / 声道不动（好表在先时保留）。
          let struct_ok = stsd_vf == 0L &&
            count64 >= 1L &&
            count64 <= 2147483647L &&
            bs + 16 <= be
          if !struct_ok {
            // stsd 自己坏了：颜色、位深、色度、配置盒尺寸、VUI 都不借首条目（stsd_bad）；条目里已读的宽高是容器明确值，保留
            info.colr_bad = true
            info.stsd_bad = true
          }
          if struct_ok {
            let count = count64.to_int()
            let declared_len = be0.to_int64() - pos.to_int64()
            if info.stsd_seen {
              match info.stsd_first {
                Some(first) =>
                  if stsd_over ||
                    !iso_index_same_table(
                      data, first, pos, declared_len, 4, stsd_over,
                    ) {
                    info.colr_bad = true
                    info.stsd_bad = true
                  }
                None => {
                  info.colr_bad = true
                  info.stsd_bad = true
                }
              }
            } else {
              info.stsd_seen = true
              if !stsd_over {
                info.stsd_first = Some({ at: pos, len: declared_len, kind: 4, })
              }
              info.stsd_count = count
              // 走一遍条目：实际装得下的完整条目数要与 entry_count 一致（计数说 2 实仅 1 条 → 损坏，颜色不报）；
              // 父尾截断（stsd 声明越过 stbl 尾）也只关颜色，宽高 / 声道照读（不连带清空正常事实）
              let mut ep = bs + 8
              let mut n = 0
              while n < count && ep + 8 <= be {
                let ef = iso_uint(data, ep, 4)
                match iso_box_header(data, ep, length=be64) {
                  None => break
                  Some((_ehdr, esize)) =>
                    if ef == 0L || esize > be64 - ep.to_int64() {
                      break
                    } else {
                      n = n + 1
                      ep = ep + esize.to_int()
                    }
                }
              }
              // 条目走完必须恰好到 stsd 尾：声明 1 条实际 2 条、或条目后面还挂着别的盒 / 尾巴字节，都算损坏（颜色不报）
              info.stsd_count_ok = !stsd_over &&
                n == count &&
                count >= 1 &&
                ep == be
              // 首条目：只认它（codec / 尺寸 / 颜色都取它），以它自己的盒长为界
              let entry = bs + 8
              let entry_field = iso_uint(data, entry, 4)
              match iso_box_header(data, entry, length=be64) {
                None => ()
                Some((entry_hdr, esize)) =>
                  if entry_field != 0L && esize <= be64 - entry.to_int64() {
                    let eend = (entry.to_int64() + esize).to_int()
                    // 体起点随头长（8 或 largesize 16）走：下面的 +16/+18/+24/+26 都是体内偏移
                    let body = entry + entry_hdr.to_int()
                    info.codec_id = iso_fourcc(data, entry + 4)
                    // 条目基本头齐不齐（mp4_subtitle1）：盒头（8 / 16）+ 保留 6 + data_reference_index 2，共 entry_hdr + 8 字节，都在条目声明内且都在窗口里；
                    // 字幕轨的 codec 只在它为真时填（codec_id 本身只要盒头合法就记）
                    info.entry_base_ok = esize >= entry_hdr + 8L &&
                      body + 8 <= eend &&
                      body + 8 <= data.length()
                    // 条目实际完整体长（mp4_codec2）：按条目自己的声明（不含 8 / 16 字节盒头）与窗口取 min，相邻条目的字节不算
                    let declared_body = esize - entry_hdr
                    let window_body = (data.length() - body).to_int64()
                    let body_len = if declared_body < window_body {
                      declared_body
                    } else {
                      window_body
                    }
                    info.entry_body_len = if body_len < 0L {
                      0
                    } else {
                      body_len.to_int()
                    }
                    // 视觉条目宽高在条目体内 +24/+26；音频条目（size+format 之后）
                    // 声道体内 +16、采样尺寸 +18、采样率 +24（16.16 定点，高 16 位是 Hz）。
                    // 两组都读，组装时按 handler 取；字段只在条目自己的盒范围内读。
                    if body + 20 <= eend {
                      info.channels = iso_uint(data, body + 16, 2).to_int()
                      info.sample_size = iso_uint(data, body + 18, 2).to_int()
                    }
                    if body + 28 <= eend {
                      info.width = iso_uint(data, body + 24, 2).to_int()
                      info.height = iso_uint(data, body + 26, 2).to_int()
                      info.sample_rate = (iso_uint(data, body + 24, 4) / 65536).to_int()
                    }
                    // colr（颜色信息）只在视觉条目的 78 字节头之后的子盒区里找（子盒入口 = 体起点 + 78）；
                    // 同一子盒区里与条目类型匹配的 avcC / hvcC 由 iso_parse_entry_vc 接（mp4_vc.mbt：只补条目没写的位深 / 色度 / 宽高，avcC/hvcC 之后才是 pasp / 其他）
                    if esize >= entry_hdr + 78L &&
                      iso_is_visual_entry(info.codec_id) &&
                      !stsd_over {
                      // fiel（独立场声明）：所有视觉条目都读 field_count（ProRes / DNxHD 等没有配置盒可借的编码靠它定扫描类型；
                      // AVC / HEVC 轨有它时仍不借 avcC，见 mp4_vc.mbt）
                      iso_parse_entry_fiel(data, body + 78, eend, info)
                      iso_parse_entry_colr(data, body + 78, eend, info)
                      // 同一子盒区里与条目类型匹配的 avcC / hvcC：只补条目没写的位深 / 色度 / 宽高（mp4_vc.mbt）
                      iso_parse_entry_vc(
                        data,
                        body + 78,
                        eend,
                        info.codec_id,
                        info,
                      )
                    }
                    // 音频条目（mp4a）子盒区：条目版本（体内 +8 的 u16）0（ISO 布局）从体内 +28 起；1 再加 16 字节的 v1 扩展
                    //（samplesPerPacket / bytesPerPacket / bytesPerFrame / bytesPerSample 各 u32，ISO 14496-12；QuickTime 风格条目的 esds
                    // 放在 wave 子盒里，mp4_aac.mbt 会进 wave 走查）从 +44 起；版本 2 的头更长，本地无原文不读
                    let entry_version = iso_uint(data, body + 8, 2)
                    let sub_at = if entry_version == 1L { 44 } else { 28 }
                    if esize >= entry_hdr + sub_at.to_int64() &&
                      info.codec_id == "mp4a" &&
                      !stsd_over &&
                      (entry_version == 0L || entry_version == 1L) {
                      iso_parse_entry_esds(data, body + sub_at, eend, info)
                    }
                  }
              }
            }
            // 逐条目走 stsd 找 tmcd 条目（记 1 起的序号，供 stsc 描述索引比对）。
            // 条目头一律 iso_box_header；时间码字段在条目体内 +12/+16/+20（标志位 / TimeScale / FrameDuration，各 4 字节），
            // 体不够 24 字节的不读（防读下一条目）；尺寸字段为 0、越出 stsd 尾的走停。
            let mut ep = bs + 8
            let mut eidx = 0
            let mut stop = false
            while eidx < count && ep + 8 <= be && !stop {
              let ef = iso_uint(data, ep, 4)
              match iso_box_header(data, ep, length=be64) {
                None => stop = true
                Some((ehdr, esize)) =>
                  if ef == 0L || esize > be64 - ep.to_int64() {
                    stop = true
                  } else {
                    eidx = eidx + 1
                    let ebody = ep + ehdr.to_int()
                    let eend = ep.to_int64() + esize
                    if iso_fourcc(data, ep + 4) == "tmcd" {
                      if ebody.to_int64() + 24 <= eend {
                        info.tmcd_seen = true
                        info.tmcd_desc = eidx
                        // 体内 +12 时间码标志位（bit0 = 丢帧；29.97 丢帧真实样本实测在此）、+16 TimeScale、+20 FrameDuration
                        info.tmcd_flags = iso_uint(data, ebody + 12, 4)
                        let ts = iso_uint(data, ebody + 16, 4)
                        info.tmcd_ts = if ts > 0 && ts <= 2147483647 {
                          ts.to_int()
                        } else {
                          0
                        }
                        let fd = iso_uint(data, ebody + 20, 4)
                        info.tmcd_frame_dur = if fd > 0 && fd <= 2147483647 {
                          fd.to_int()
                        } else {
                          0
                        }
                      }
                      stop = true
                    } else {
                      ep = eend.to_int()
                    }
                  }
              }
            }
          }
        } else if typ == "stts" {
          // full box：ver/flags@bs+0，entry_count@bs+4，条目 (sample_count, sample_delta) 从 bs+8 起。
          // 盒声明越过实际盒尾 be（被 stbl 尾 / 上祖先尾 / moov 窗口裁过，含「裁成恰好完整」的假表）→ truncated；
          // 头本身非法在上面 None 分支已记坏。整张表按采样数加权取常见增量（iso_stts_common_delta）；坏表不猜，退回分片 /
          // 默认口径，且不可恢复；同一 stbl 里第二个 stts 对着窗口比原始字节（有界，不复制），不同 → 矛盾。
          let truncated = iso_box_declared_over(
            data,
            pos,
            length=data.length().to_int64(),
            actual_end=be,
          )
          let (delta, sum, status, distinct, last_delta) = iso_stts_scan(
            data,
            bs,
            be,
            truncated~,
          )
          if status == 1 {
            info.stts_bad = true
          } else if info.stts_seen {
            let len = be.to_int64() - bs.to_int64()
            if len != info.stts_len ||
              !iso_stts_same_bytes(data, info.stts_at, bs, len) {
              info.stts_bad = true
            }
          } else {
            info.stts_seen = true
            info.common_delta = delta
            info.stts_sum = sum
            info.stts_distinct = distinct
            info.stts_last_delta = last_delta
            info.stts_at = bs
            info.stts_len = be.to_int64() - bs.to_int64()
            // 章节轨要逐样本起点：条目数不多时顺手记下 (sample_count, sample_delta)（表已核可信、条目恰好填满盒体）
            let n = iso_uint(data, bs + 4, 4)
            if n > 0L && n <= iso_chap_max_entries.to_int64() {
              let mut k = 0L
              while k < n {
                info.stts_runs.push(
                  (
                    iso_uint(data, bs + 8 + (k * 8L).to_int(), 4),
                    iso_uint(data, bs + 12 + (k * 8L).to_int(), 4),
                  ),
                )
                k = k + 1
              }
              info.stts_runs_ok = true
            }
          }
        } else if typ == "stsz" {
          // full box：ver/flags@bs+0，sample_size@bs+4，sample_count@bs+8；
          // sample_size 为 0 时逐样本尺寸表从 bs+12 起（要装得下 count 条）。越出父 / 超窗口 / 版本或标志非 0 /
          // 变长表不完整 / 两个 stsz 不完全一样（统一尺寸、样本数、首样本尺寸）→ 损坏（核不了，不当矛盾；两张不一样时
          // 首样本尺寸作废，时间码不按顺序取假起始帧）。每张合法表的样本数（UInt32 原值进 Int64）都记下，使用处逐张与
          // stts 采样总数核：任何一张明确不符就持续阻断，不因多一张冲突或坏表恢复。0 与高位不再混成「未写」。
          if bs.to_int64() + 12 > be.to_int64() ||
            iso_box_declared_over(
              data,
              pos,
              length=data.length().to_int64(),
              actual_end=be,
            ) ||
            iso_uint(data, bs, 4) != 0L {
            info.stsz_bad = true
          } else {
            let uniform = iso_uint(data, bs + 4, 4)
            let count = iso_uint(data, bs + 8, 4)
            // 头部可读的声明样本数先记下（表体不完整也记）：空 stts 却声明非零样本数 = 初段矛盾（mp4_timing2）
            if count > info.stsz_decl_max {
              info.stsz_decl_max = count
            }
            let need = if uniform == 0L && count > 0L {
              12L + count * 4L
            } else {
              12L
            }
            // 首样本尺寸：统一尺寸就是它；变长表读第一条（count ≥ 1 且装得下），其余 0
            let first = if uniform > 0L {
              if uniform <= 2147483647L {
                uniform.to_int()
              } else {
                0
              }
            } else if count >= 1L && count <= 2147483647L && bs + 16 <= be {
              let s1 = iso_uint(data, bs + 12, 4)
              if s1 > 0L && s1 <= 2147483647L {
                s1.to_int()
              } else {
                0
              }
            } else {
              0
            }
            if need > be.to_int64() - bs.to_int64() {
              info.stsz_bad = true
            } else {
              // 每张合法表的样本数都进最小 / 最大值（常量空间），使用处核「每张都等于 stts 总数」；任何一张不符就持续阻断
              if count < info.stsz_min {
                info.stsz_min = count
              }
              if count > info.stsz_max {
                info.stsz_max = count
              }
              if info.stsz_seen {
                if uniform != info.stsz_uniform ||
                  count != info.stsz_count ||
                  first != info.first_sample_size {
                  info.stsz_bad = true
                  info.first_sample_size = 0
                }
              } else {
                info.stsz_seen = true
                info.stsz_uniform = uniform
                info.stsz_count = count
                info.frame_count = if count >= 1L && count <= 2147483647L {
                  count.to_int()
                } else {
                  0
                }
                info.first_sample_size = first
              }
            }
          }
        } else if typ == "stsc" {
          // 采样-块映射表：full box ver/flags@bs+0，entry_count@bs+4；条目 first_chunk@+8、samples_per_chunk@+12、
          // sample_description_index@+16。每张表独立核（与索引口径一致）：ver/flags 为 0、计数 1..=65536、声明不越过 stbl 尾、
          // 条目全部装得下、首块为 1、每块 ≥ 1 样本、描述索引 1..=Int32、后项块号严格递增——任一不满足 → stsc_broken（坏映射，
          // tmcd 首样本帧号不报，颜色也不借首条目）。缺失（没有 stsc）与坏映射分开：缺失不算坏。
          // 两张 stsc：都合法时比全部条目的描述索引，任一条与第一张对应位置不同 → stsc_desc_mixed；第二张自己坏 → stsc_broken。
          // 后续条目的描述索引与首条不同 → stsc_desc_mixed（样本不全用首条目，不能把首条目的颜色当全轨颜色）。
          let verflags = iso_uint(data, bs, 4)
          let count = iso_uint(data, bs + 4, 4)
          let over = iso_box_declared_over(
            data,
            pos,
            length=data.length().to_int64(),
            actual_end=be,
          )
          let fits = bs.to_int64() + 8 + count * 12L <= be.to_int64()
          // 空映射（count 0、ver/flags 0、不越界、体恰 8 字节）是分片轨（mvex/trex）的合法形态：对时间码首样本来说没有映射
          // （记坏，起始帧不报），但对颜色 / 位深 / 配置盒尺寸来说按「缺失」处理（不算坏映射，单描述照借首条目）——
          // 真 fMP4 样本（fmp4_frag / fmp4_sep_moof）就是这种形态，mp4vc1 核 14 件时抓出；其它坏表（count 0 却带尾巴、
          // flags 非 0、越界）仍按坏映射。
          let empty_map = verflags == 0L &&
            count == 0 &&
            !over &&
            bs.to_int64() + 8 == be.to_int64()
          if empty_map {
            // 空映射对时间码首样本来说没有映射（记坏）；对颜色 / 位深 / 尺寸：没见过非空表 → 按「缺失」；
            // 已有可信的非空表再来一张空的（空 + 非空）→ 重复冲突（mixed），不借首条目
            info.stsc_broken = true
            if info.stsc_first is Some(_) {
              info.stsc_desc_mixed = true
            }
          } else {
            let mut bad = verflags != 0L ||
              count == 0 ||
              count > 65536 ||
              over ||
              !fits
            if !bad {
              let first_chunk = iso_uint(data, bs + 8, 4)
              let per_chunk = iso_uint(data, bs + 12, 4)
              let desc = iso_uint(data, bs + 16, 4)
              if first_chunk != 1 ||
                per_chunk < 1 ||
                desc < 1 ||
                desc > 2147483647 {
                bad = true
              } else {
                match info.stsc_first {
                  // 首张可信表：记位置 / 声明长 / 描述索引（首样本帧号要求它指向所用 tmcd 条目）
                  None => {
                    info.stsc_first = Some({
                      at: bs,
                      len: be0.to_int64() - bs.to_int64(),
                      kind: 1,
                    })
                    info.stsc_desc = desc.to_int()
                  }
                  Some(first) =>
                    // 第二张：先用有界比较（类型、声明长、原始字节）证它和第一张是同一张表；证不了就算矛盾——
                    // 不拿第二张的计数去索引第一张的条目（第二张更长会借到第一张后面的盒字节），不按顺序择一
                    if !iso_index_same_table(
                        data,
                        first,
                        bs,
                        be0.to_int64() - bs.to_int64(),
                        1,
                        over,
                      ) {
                      info.stsc_desc_mixed = true
                    }
                }
                let mut i = 1L
                let mut prev_fc = first_chunk
                while i < count {
                  let fc = iso_uint(data, bs + 8 + (i * 12L).to_int(), 4)
                  let per = iso_uint(data, bs + 12 + (i * 12L).to_int(), 4)
                  let d = iso_uint(data, bs + 16 + (i * 12L).to_int(), 4)
                  if fc <= prev_fc || per < 1 || d < 1 || d > 2147483647 {
                    bad = true
                  } else if d != desc {
                    info.stsc_desc_mixed = true
                  }
                  prev_fc = fc
                  i = i + 1
                }
              }
            }
            if bad {
              info.stsc_broken = true
            }
            info.stsc_table_seen = true
          }
        } else if typ == "stco" || typ == "co64" {
          // 块偏移表：full box ver/flags@bs+0，entry_count@bs+4，条目从 bs+8 起。
          // stco 版本 0 条目 4 字节、版本 1 条目 8 字节；co64 条目固定 8 字节。
          // 只取首块偏移（读 tmcd 首样本用）。entry_count 为 0 时 bs+8 已是
          // 下一盒的开头，不能读——否则把下一盒的尺寸字节当偏移，读出伪时间码
          // 起始帧；盒体装不下首条目时同样不读。偏移按需读、Int64 正数都收
          // （co64 高位偏移可达 2GiB 以上；符号位置位读成负数的不收）。
          // stco 优先；缺失或坏表时回退 co64（循环后处理）。
          // 两张可辨的合法偏移表（含 stco + co64）不能证明相同（类型、声明长、原始字节任一不同）→ off_conflict，
          // 时间码门控关掉，不按顺序挑一张读起始帧；坏表后再来合法表仍按回退口径。
          let ver = iso_byte(data, bs)
          let width = if typ == "co64" { 8 } else if ver == 1 { 8 } else { 4 }
          let ver_ok = if typ == "co64" {
            ver == 0
          } else {
            ver == 0 || ver == 1
          }
          let count = iso_uint(data, bs + 4, 4)
          let over = iso_box_declared_over(
            data,
            pos,
            length=data.length().to_int64(),
            actual_end=be,
          )
          let this_ok = ver_ok &&
            count > 0 &&
            !over &&
            bs.to_int64() + 8 + width.to_int64() <= be.to_int64()
          let kind : Int32 = if typ == "co64" { 3 } else { 2 }
          let declared_len = be0.to_int64() - bs.to_int64()
          match info.off_first {
            None =>
              if this_ok {
                info.off_first = Some({ at: bs, len: declared_len, kind, })
              }
            Some(first) =>
              if this_ok &&
                !iso_index_same_table(data, first, bs, declared_len, kind, over) {
                info.off_conflict = true
              }
          }
          if ver_ok &&
            count > 0 &&
            bs.to_int64() + 8 + width.to_int64() <= be.to_int64() {
            let off = iso_uint(data, bs + 8, width)
            if off >= 0 {
              if typ == "stco" {
                if info.chunk0 == 0 {
                  info.chunk0 = off
                }
              } else if info.chunk0_co64 == 0 {
                info.chunk0_co64 = off
              }
            }
          }
        }
        pos = be
      }
    }
  }
  // stco 没给出有效偏移时，回退用 co64 的首个有效值
  if info.chunk0 == 0 && info.chunk0_co64 > 0 {
    info.chunk0 = info.chunk0_co64
  }
  info
}

///|
/// 视觉采样条目（VisualSampleEntry）类型白名单：ISO 14496-12 / -15 常见四字符 + Apple ProRes + DV + AV1 + VP；
/// 不在名单里的条目不按视觉条目找 colr（不从编码名猜颜色）。
fn iso_is_visual_entry(t : String) -> Bool {
  let visual : Array[String] = [
    "avc1", "avc2", "avc3", "avc4", "hvc1", "hev1", "vvc1", "vvi1", "mp4v", "encv",
    "s263", "apcn", "apch", "apcs", "apco", "ap4h", "ap4x", "dvc ", "dvcp", "dvpp",
    "dvav", "dva1", "jpeg", "png ", "mjpa", "mjpb", "raw ", "av01", "vp08", "vp09",
  ]
  for v in visual {
    if v == t {
      return true
    }
  }
  false
}

///|
/// colr 盒解读：colour_type 在体起点 body（= 盒起点 + 头长 8 或 largesize 16）。nclc（QuickTime）= 类型 4 + 三个 u16，
/// 体长恰 10；nclx（ISO 14496-12:2012 起）= 类型 4 + 三个 u16 + full_range_flag(1 位) + 保留 7 位，体长恰 11。
/// ICC（prof）/ 未知类型 / 长度不符 → 不采信。返回 (primaries, transfer, matrix, range, 状态)：0 可信；1 跳过；2 损坏。
/// 三个整数按 H.273 原值保留（不映射成名字、不从 HDR 或编码名猜）；range：-1 = 未写（nclc）、0 = 有限、1 = 全范围。
fn iso_parse_colr(
  data : Bytes,
  cbox : Int32,
  hdr : Int32,
  cend : Int32,
) -> (Int32, Int32, Int32, Int32, Int32) {
  let body = cbox + hdr
  let blen = cend.to_int64() - body.to_int64()
  // 体不足 4 字节：colour_type 读不出来——不借后一盒的字节辨识类型，直接按损坏
  if blen < 4L {
    return (-1, -1, -1, -1, 2)
  }
  let ctype = iso_fourcc(data, body)
  if ctype == "prof" {
    return (-1, -1, -1, -1, 1)
  }
  if ctype == "nclc" && blen == 10L {
    let p = iso_uint(data, body + 4, 2)
    let t = iso_uint(data, body + 6, 2)
    let m = iso_uint(data, body + 8, 2)
    return (p.to_int(), t.to_int(), m.to_int(), -1, 0)
  }
  if ctype == "nclx" && blen == 11L {
    let p = iso_uint(data, body + 4, 2)
    let t = iso_uint(data, body + 6, 2)
    let m = iso_uint(data, body + 8, 2)
    // 体 +10（8 字节头时 = 盒 +18）：bit7 = full_range_flag；低 7 位保留（不核、不采信）。首版写成 +20 读到相邻盒，断言抓出
    let fr = iso_uint(data, body + 10, 1)
    let range = if fr >= 128L { 1 } else { 0 }
    return (p.to_int(), t.to_int(), m.to_int(), range, 0)
  }
  // nclc / nclx 长度不符、或未知 colour_type
  if ctype == "nclc" || ctype == "nclx" {
    return (-1, -1, -1, -1, 2)
  }
  (-1, -1, -1, -1, 1)
}

///|
/// 在视觉条目的子盒区 [start, end) 里找 colr。子盒头一律 iso_box_header（本文件唯一一套头解读），声明先和条目剩余量比再相加：
/// 头非法（声明小于 8 / largesize 头不足 / 高位 ≥ 2^31）、嵌套 size=0（不按「到末尾」解释）、声明越过条目尾 → 走到停；
/// 其中类型可辨（cp+8 ≤ end，类型字节在条目内）且是 colr 的，记 colr_bad——已知好 colr 后面跟一张坏 colr 不能只靠 return 保留好值。
/// 类型字节只能从本盒自己的头读，不借后一盒的字节。只认第一个 colr；第二个对着窗口比原始字节（含盒头），有界——可证相同才沿用，
/// 不同或比不完 → colr_bad。ICC（prof）/ 未知 colour_type 跳过。
fn iso_parse_entry_colr(
  data : Bytes,
  start : Int32,
  end : Int32,
  info : MdiaInfo,
) -> Unit {
  let end64 = end.to_int64()
  let mut cp = start
  while cp + 8 <= end {
    let sz_field = iso_uint(data, cp, 4)
    let is_colr = iso_fourcc(data, cp + 4) == "colr"
    let mut stop = false
    match iso_box_header(data, cp, length=end64) {
      None => {
        if is_colr {
          info.colr_bad = true
        }
        stop = true
      }
      Some((hdr, sz)) =>
        if sz_field == 0L || sz > end64 - cp.to_int64() {
          // 嵌套 size=0 / 声明越过条目尾
          if is_colr {
            info.colr_bad = true
          }
          stop = true
        } else {
          let cend = cp.to_int64() + sz
          if is_colr {
            let (p, t, m, r, status) = iso_parse_colr(
              data,
              cp,
              hdr.to_int(),
              cend.to_int(),
            )
            if status == 2 {
              info.colr_bad = true
            } else if status == 0 {
              if info.colr_seen {
                // 重复 colr：对着窗口比原始字节（含盒头）
                if cend - cp.to_int64() != info.colr_len ||
                  !iso_stts_same_bytes(data, info.colr_at, cp, info.colr_len) {
                  info.colr_bad = true
                }
              } else {
                info.colr_seen = true
                info.colr_primaries = p
                info.colr_transfer = t
                info.colr_matrix = m
                info.colr_range = r
                info.colr_at = cp
                info.colr_len = cend - cp.to_int64()
              }
            }
            // status 1（ICC / 未知类型）：跳过，不影响
          }
          cp = cend.to_int()
        }
    }
    if stop {
      return
    }
  }
}

///|
/// 描述选择（颜色 / 位深 / 色度 / 配置盒尺寸共用）：stsc 存在且可信、全部条目都指第 1 条（首描述 1 且不混用）→ 首条目适用；
/// 没有任何 stsc（缺失 / 空映射，不算坏）且 stsd 只有一条目 → 适用；stsc 坏映射（哪怕单描述）、指第 2 条及以后、多条目无映射、
/// 映射混用、重复 stsc 冲突（含空 + 非空）→ 不借首条目。码率索引缺失与否不影响。
fn iso_first_desc_applies(info : MdiaInfo) -> Bool {
  (
    info.stsc_table_seen &&
    !info.stsc_broken &&
    info.stsc_desc == 1 &&
    !info.stsc_desc_mixed
  ) ||
  (!info.stsc_table_seen && info.stsd_count == 1)
}

///|
/// stsd 可信：首见表结构合法、条目数与 entry_count 一致且恰好到尾、没有重复冲突 / 走查遇可辨非法头（stsd_bad）。
/// 不可信时颜色、位深、色度、配置盒尺寸、VUI 都不借首条目；条目里已读的宽高是容器明确值，照旧保留。
fn iso_stsd_trusted(info : MdiaInfo) -> Bool {
  info.stsd_count_ok && !info.stsd_bad
}

///|
/// 字幕轨的编码名（mp4_subtitle1）：只从已选中的 stsd 首条目的四字符取——tx3g → "tx3g"、QuickTime text → "quicktext"、
/// wvtt → "webvtt"（项目命名见 tests/oracle 映射：MediaInfo 的 Timed Text 按 CodecID 分 tx3g / text，WebVTT → webvtt）。
/// handler（sbtl / subt / text）只决定是字幕轨，不单独推断编码；subp / stpp / 其它与未知条目不归类。
/// 条件 = stsd 可信 + 首条目适用（stsc / 分片描述选择）+ 条目基本头齐；描述损坏 / 混用 / 未选 / 不可信 / 缺基本头一律 None
fn iso_subtitle_codec(info : MdiaInfo) -> String? {
  if !(iso_stsd_trusted(info) &&
    iso_first_desc_applies(info) &&
    iso_frag_desc_applies(info) &&
    info.entry_base_ok) {
    return None
  }
  match info.codec_id {
    "tx3g" => Some("tx3g")
    "text" => Some("quicktext")
    "wvtt" => Some("webvtt")
    _ => None
  }
}

///|
/// 分片轨的描述选择：trex 的 default_sample_description_index（-1 没给 = 未知，不表态；0 显式 0 / 高位 / trex 坏 / 同轨重复冲突 = 已证坏；
/// 1 显式第 1 条；≥ 2 指别的条目）记在 info.trex_desc，分片 tfhd 显式写了非 1 的描述索引（含显式 0 / 位置位却字段截断）由
/// iso_mark_frag_desc 记 info.frag_tfhd_bad（没带就按 trex 回退，不另记）。已证坏 / 冲突 → 不借首条目；未知 → 由 stsc / stsd 条目数决定——
/// 不要求必须有 moof，合法的初始化段（mvex/trex、无分片）同样按 trex 核。
fn iso_frag_desc_applies(info : MdiaInfo) -> Bool {
  (info.trex_desc == -1 || info.trex_desc == 1) && !info.frag_tfhd_bad
}

///|
/// 一批分片 tfhd 显式写的「非 1」描述索引落到对应轨（frag_tfhd_bad）：轨 id → 首下标只建一次，
/// 不随条目数逐条重扫全部轨；同一 id 的多条轨都标（组装按 id 取，分不出哪条就都按坏算）。
/// 要标的 id 先去重（同一 moof 里多处分片指同一轨只扫一次）。
fn iso_mark_frag_descs(traks : Array[TrakInfo], tids : Array[Int32]) -> Unit {
  if tids.length() == 0 || traks.length() == 0 {
    return
  }
  let by_id : Map[Int32, Int32] = Map([])
  let mut i = 0
  while i < traks.length() {
    let t = traks[i]
    match by_id.get(t.id) {
      None => by_id.set(t.id, i)
      Some(_) => ()
    }
    i = i + 1
  }
  let seen : Array[Int32] = []
  for tid in tids {
    if !seen.contains(tid) {
      seen.push(tid)
      match by_id.get(tid) {
        None => ()
        Some(first) => {
          // 同一 id 的多条轨都标：从首下标起再扫一遍尾部的同 id 轨（只对这一小段）
          let mut j = first
          while j < traks.length() {
            if traks[j].id == tid {
              traks[j].info.frag_tfhd_bad = true
            }
            j = j + 1
          }
        }
      }
    }
  }
}

///|
/// 组装用的 ColorInfo：只在视频轨、stsd 可信、colr 可信、且首条目适用（调用处把 stsc / 分片两道合起来）时给；
/// 三个整数与范围各自按「读到才给」。
fn iso_colour_info(info : MdiaInfo, desc_ok : Bool) -> ColorInfo? {
  if info.handler != "vide" ||
    info.colr_bad ||
    !info.colr_seen ||
    !iso_stsd_trusted(info) ||
    !desc_ok {
    return None
  }
  let primaries = if info.colr_primaries >= 0 {
    Some(info.colr_primaries)
  } else {
    None
  }
  let transfer = if info.colr_transfer >= 0 {
    Some(info.colr_transfer)
  } else {
    None
  }
  let matrix = if info.colr_matrix >= 0 { Some(info.colr_matrix) } else { None }
  let full_range = if info.colr_range == 1 {
    Some(true)
  } else if info.colr_range == 0 {
    Some(false)
  } else {
    None
  }
  if primaries is None &&
    transfer is None &&
    matrix is None &&
    full_range is None {
    None
  } else {
    Some({ primaries, transfer, matrix, full_range, })
  }
}

///|
fn iso_matrix_identity(data : Bytes, at : Int32) -> Bool {
  let expect : Array[Int64] = [65536, 0, 0, 0, 65536, 0, 0, 0, 1073741824]
  for i = 0; i < 9; i = i + 1 {
    if iso_uint(data, at + i * 4, 4) != expect[i] {
      return false
    }
  }
  true
}

///|
/// 众数：出现次数最多的值；并列取较小者。空数组返回 0。
fn iso_mode_of(vals : Array[Int32]) -> Int32 {
  if vals.length() == 0 {
    return 0
  }
  let mut best = vals[0]
  let mut best_count = 0
  for cand in vals {
    let mut c = 0
    for v in vals {
      if v == cand {
        c = c + 1
      }
    }
    if c > best_count || (c == best_count && cand < best) {
      best_count = c
      best = cand
    }
  }
  best
}

///|
/// 一条轨的代表采样时长：全部分片采样时长的众数（并列取较小者）。
/// 首分片的首个采样常是时长不同的关键帧，不能直接当帧间隔。
/// 汇总上限 4096 个，限读量。
fn iso_frag_delta(frags : Array[Frag], id : Int32) -> Int32 {
  let all : Array[Int32] = []
  for f in frags {
    if f.id == id {
      for d in f.deltas {
        if d > 0 {
          all.push(d)
          if all.length() >= 4096 {
            return iso_mode_of(all)
          }
        }
      }
    }
  }
  iso_mode_of(all)
}

///|
/// stts 表最多核多少条（超过不核，不猜）。moov 窗口上限 16 MiB 本身就装不下更多。
let iso_stts_max_entries : Int64 = 2097152L

///|
/// stts 表最多记多少个不同的 delta（内存上限；超过不核，不猜）。
let iso_stts_max_distinct : Int32 = 4096

///|
/// 两段同长的原始表字节最多比多少（超过比不完 → 当作不同，不猜）。
let iso_stts_compare_cap : Int64 = 65536L

///|
/// 两段同长的原始表字节是否完全相同（有界 iso_stts_compare_cap）：直接对着 moov 窗口比，不复制、不分配。
fn iso_stts_same_bytes(data : Bytes, a : Int32, b : Int32, len : Int64) -> Bool {
  if a < 0 || len > iso_stts_compare_cap {
    return false
  }
  let mut i = 0L
  while i < len {
    if data[a + i.to_int()] != data[b + i.to_int()] {
      return false
    }
    i = i + 1
  }
  true
}

///|
/// stts（decoding time-to-sample，full box v0）的常见增量：按条目 sample_count 加权累加每个 delta 的采样数
///（不按样本展开；标准库 Map 记「delta → 采样数」，键数 ≤ iso_stts_max_distinct，非相邻同值条目自然合并），
/// 众数即常见增量，并列取较小值（显式比较 (采样数降序, delta 升序)，与 Map 迭代顺序无关，结果确定；同 iso_frag_delta）。
/// 整张表要可信：先查长度——体不足 8 字节、声明结尾越过实际盒尾（父 stbl / 窗口裁过，`truncated`）、版本 ≠ 0、标志 ≠ 0、
/// count = 0 却带多余内容、条目数 > iso_stts_max_entries、8 + count × 8 ≠ 体长（截断或多报）、count / delta 不在 Int32 内、
/// count > 0 而 delta = 0 → 坏表。累计不会溢出：条目 ≤ 2^21、每条 count ≤ 2^31 − 1 → 总数 < 2^52 ≪ Int64 最大，无需再核。
/// 返回 (常见增量, 采样总数, 状态, 不同 delta 个数, 末条目 delta)：状态 0 可信；1 坏表；2 空表（含全是 count 0 的条目）。
/// 后两项给 VideoSampling（解码间隔是否固定 / 末解码采样间隔），同一遍扫描、不多读、不多分配。
fn iso_stts_scan(
  data : Bytes,
  bs : Int32,
  be : Int32,
  truncated~ : Bool,
) -> (Int32, Int64, Int32, Int32, Int32) {
  let body_len = be.to_int64() - bs.to_int64()
  if body_len < 8L || truncated {
    return (0, -1L, 1, 0, 0)
  }
  if iso_uint(data, bs, 1) != 0L || iso_uint(data, bs + 1, 3) != 0L {
    return (0, -1L, 1, 0, 0)
  }
  let count = iso_uint(data, bs + 4, 4)
  if count == 0L {
    // 空表只能是恰好 8 字节的头；带条目字节就是声明与体不符
    if body_len != 8L {
      return (0, -1L, 1, 0, 0)
    }
    return (0, 0L, 2, 0, 0)
  }
  if count > iso_stts_max_entries {
    return (0, -1L, 1, 0, 0)
  }
  // 条目必须恰好填满盒体（8 字节 full box 头 + count × 8 = 体长）：少了是截断，多了是声明与体不符，都不采信
  if 8L + count * 8L != body_len {
    return (0, -1L, 1, 0, 0)
  }
  let sums : Map[Int64, Int64] = Map([])
  let mut total = 0L
  let mut last_delta = 0
  let mut i = 0L
  while i < count {
    let c = iso_uint(data, bs + 8 + (i * 8L).to_int(), 4)
    let d = iso_uint(data, bs + 12 + (i * 8L).to_int(), 4)
    if c > 0x7FFFFFFFL || d > 0x7FFFFFFFL || (c > 0L && d == 0L) {
      return (0, -1L, 1, 0, 0)
    }
    total = total + c
    if c > 0L {
      // 解码顺序末采样在表里的间隔 = 最后一个 count > 0 条目的 delta（mp4_timing1）
      last_delta = d.to_int()
      match sums.get(d) {
        Some(s) => sums.set(d, s + c)
        None =>
          if sums.length() >= iso_stts_max_distinct {
            return (0, -1L, 1, 0, 0)
          } else {
            sums.set(d, c)
          }
      }
    }
    i = i + 1
  }
  if sums.length() == 0 {
    return (0, total, 2, 0, 0)
  }
  let mut best = 0L
  let mut best_sum = -1L
  sums.each(fn(d, s) {
    if s > best_sum || (s == best_sum && d < best) {
      best_sum = s
      best = d
    }
  })
  (best.to_int(), total, 0, sums.length(), last_delta)
}

///|
/// 分片轨的解码样本数（mp4_timing1，给 VideoSampling.samples）：每条 trun 声明的条目数之和，Int64 原值；
/// 只在这条轨每条 trun 的条目都解析齐了（声明 = 已解析，没有截断 / 不完整覆盖）才给，否则 None——不拿前缀当全片。
fn iso_frag_samples(frags : Array[Frag], id : Int32) -> Int64? {
  let mut any = false
  let mut total = 0L
  for f in frags {
    if f.id == id {
      any = true
      // 声明多于已解析 → 这段不完整；count 的 Int32 视图饱和时按 count64 核
      if f.count64 > f.parsed.to_int64() {
        return None
      }
      let int64_max = 9223372036854775807L
      if total > int64_max - f.count64 {
        return None
      }
      total = total + f.count64
    }
  }
  if any {
    Some(total)
  } else {
    None
  }
}

///|
/// 分片轨的逐样本解码间隔（mp4_timing1）：这条轨每个分片的每条 trun 的间隔都能确定时，回 (不同值个数, 末值, 0)；
/// 任一处不能确定回 (0, 0, 1)。间隔来源按 ISO 14496-12 的优先级：trun 显式逐样本时长 > tfhd default_sample_duration > trex；
/// 显式时长只记了前 512 条（限读量）→ 多于已记的不算全知；同段里有的 trun 带显式时长有的不带（durs_mixed）→ 位置不明，不猜；
/// tfhd 置了 bit3 却截断（tfhd_dur_bad）→ 不回退 trex；没有显式也没有默认（默认 ≤ 0）→ 未知。
/// 默认时长的 trun 不展开：全部条目同一个值，只记「1 个不同值 + 末值」。不同值个数上限 iso_stts_max_distinct（超过按未知）。
fn iso_frag_intervals(
  frags : Array[Frag],
  id : Int32,
  trex_default : Int32,
) -> (Int32, Int64, Int32) {
  let distinct : Array[Int64] = []
  let mut last = 0L
  let mut any = false
  for f in frags {
    if f.id != id {
      continue
    }
    any = true
    // 声明多于已解析（行越过 traf / 文件尾）：这个分片的间隔没看全 → 不能拿已看的那截或默认值当它的间隔（mp4_timing3）
    if f.count64 > f.parsed64 {
      return (0, 0L, 1)
    }
    if f.tfhd_dur_bad {
      return (0, 0L, 1)
    }
    if f.has_explicit {
      // 显式：要么整段条目都是显式且全记下了，要么算不出
      if f.durs_mixed ||
        !f.durs_full ||
        f.deltas.length().to_int64() != f.count64 {
        return (0, 0L, 1)
      }
      for d in f.deltas {
        if d <= 0 {
          return (0, 0L, 1)
        }
        if !distinct.contains(d.to_int64()) {
          if distinct.length() >= iso_stts_max_distinct {
            return (0, 0L, 1)
          }
          distinct.push(d.to_int64())
        }
        last = d.to_int64()
      }
    } else {
      // 没有显式：tfhd 默认（bit3 置位且合法）优先，否则 trex 默认
      let d = if f.tfhd_default >= 0L {
        f.tfhd_default
      } else {
        trex_default.to_int64()
      }
      if d <= 0L || d > 0x7FFFFFFFL {
        return (0, 0L, 1)
      }
      if !distinct.contains(d) {
        distinct.push(d)
      }
      last = d
    }
  }
  if !any || distinct.length() == 0 {
    return (0, 0L, 1)
  }
  (distinct.length(), last, 0)
}

///|
/// 视频轨的采样计时事实（mp4_timing1，解码采样口径）。初段（moov 里 stbl 的 stts）与分片（moof/trun）分开证、再合起来：
///   · 初段样本数：stts 整表可信且与每张合法 stsz 核得上（stts_ok）→ stts 总数；空表（0 条）且不坏 → 0；否则未知。
///   · 分片样本数：每条 trun 声明条目都解析齐了才给（iso_frag_samples）；轨号重复 / 顶层遍历没走完（frag_ok=false）→ 不用分片。
///   · 有分片时总数 = 初段 + 分片，两边都要已知，缺一不报（不拿前缀当全片）。
///   · 间隔是否固定：无分片 → 只看 stts；有分片 → 初段（固定或为空）与全部分片的逐样本间隔都已知且只剩一个值才 true，已知且 ≥2 个值才 false，
///     否则 None（不宣称 CFR / VFR）。
///   · 末解码采样间隔：无分片 → stts 末条目 delta（解码顺序，不是最后显示帧）；有分片 → 最后一个分片末条目的时长（显式或默认），未知 → None。
fn iso_video_sampling(
  info : MdiaInfo,
  stts_ok : Bool,
  frags : Array[Frag],
  id : Int32,
  trex_default : Int32,
  frag_ok~ : Bool,
  // 顶层遍历是否走到文件尾（与 frag_ok 分开：frag_ok 还含「轨号唯一」；mp4_timing2）
  scan_complete~ : Bool = false,
  // 初段矛盾：合法 stsz 的样本数与 stts 总数不等（含空 stts 却 stsz 声明非零）→ 初段本身不可信（mp4_timing2）
  init_conflict~ : Bool = false,
  // 分片轨（mvex 里有它的 trex）：初段只是全片一部分，分片没扫到 / 没读全 → 全轨三项缺证（mp4_timing2）
  frag_track~ : Bool = false,
) -> VideoSampling? {
  let ts = info.timescale.to_int64()
  let mut frag_any = false
  for f in frags {
    if f.id == id {
      frag_any = true
    }
  }
  // 缺证一：初段自相矛盾（空 stts 却 stsz 非零等）→ 三个都不出（零不是事实）
  if init_conflict {
    return None
  }
  // 有 moof 盒体没读全（1 MiB 窗口裁切 / 预算在体前耗尽 / 底层短读；probe_walk 盖到 info.frag_unread）
  let moof_unread = info.frag_unread
  // 缺证二：分片轨（有 trex）或已见这条轨的分片，而分片没扫到 / 没读全——
  //   · 顶层遍历没走完（预算 / 盒数上限 / 坏盒 / 截断；frag_ok=false）→ 后面的分片没扫到；
  //   · 任一 moof 盒体没读全 → 窗外那截可能有这条轨的 traf；
  // 分片轨 + 遍历走完 + 没有不完整 moof + 这条轨一片都没有（文件里没有它的分片）→ 初段就是全片，照报（保留可证完整文件）；
  // 轨号重复（frag_ok 假的另一个原因）只影响分片归属，不碰这条「没有分片」的判定。
  // 无 trex 的轨（非分片轨）不受分片扫描状态影响（无关完整轨不误杀）。
  if (frag_track || frag_any) && moof_unread {
    return None
  }
  if frag_track && !frag_any && !scan_complete {
    return None
  }
  // 缺证三（mp4_timing3）：moov 盒体没读全（16 MiB 窗口裁切 / 底层短读）→ 没读到的那截里可能有 mvex/trex，这条轨「不是分片轨」不可证；
  // 文件里有 moof（info.moof_seen）或遍历没走完 → 初段不能当整轨；这条轨的分片已经看到（frag_any）则按分片口径走，不在此拦。
  // moov 读全、没有 moof、遍历走完 → 初段就是全片，照报（不误杀）。
  if info.init_unread && !frag_any && (info.moof_seen || !scan_complete) {
    return None
  }
  // 缺证四（mp4_timing3）：这条轨有分片的 tfhd 可读但 trun 不可用（盒体不足 8 字节 / 声明越过 traf 头都读不满）→ 分片集不齐，三个都不出
  if info.frag_trun_bad {
    return None
  }
  // 初段：Some(已知样本数) / None（未知）
  let init : Int64? = if stts_ok {
    Some(info.stts_sum)
  } else if info.stts_seen && !info.stts_bad && info.stts_sum == 0L {
    Some(0L)
  } else {
    None
  }
  // 分片部分只在归属可用时（frag_ok）参与
  let frag_samples : Int64? = if frag_any && frag_ok {
    iso_frag_samples(frags, id)
  } else if frag_any {
    None
  } else {
    Some(0L)
  }
  let samples : Int64? = if frag_any {
    match (init, frag_samples) {
      (Some(a), Some(b)) => Some(a + b)
      _ => None
    }
  } else {
    init
  }
  // 初段间隔：固定时的那个值（Some(v)）/ 初段为空（Some(-1)）/ 未知或变化（None）
  let init_const : Int64? = if stts_ok && info.stts_distinct == 1 {
    Some(info.common_delta.to_int64())
  } else if init == Some(0L) {
    Some(-1L)
  } else {
    None
  }
  let constant : Bool? = if frag_any {
    if !frag_ok {
      None
    } else {
      let (fd, fl, st) = iso_frag_intervals(frags, id, trex_default)
      if st != 0 || init_const is None {
        None
      } else if init_const == Some(-1L) {
        Some(fd == 1)
      } else if fd == 1 && fl == init_const.unwrap() {
        Some(true)
      } else {
        Some(false)
      }
    }
  } else if stts_ok && info.stts_distinct > 0 {
    Some(info.stts_distinct == 1)
  } else {
    None
  }
  // 末解码采样间隔
  let last_units : Int64 = if frag_any {
    if frag_ok {
      let (_, fl, st) = iso_frag_intervals(frags, id, trex_default)
      if st == 0 {
        fl
      } else {
        0L
      }
    } else {
      0L
    }
  } else if stts_ok {
    info.stts_last_delta.to_int64()
  } else {
    0L
  }
  let last : Duration? = if last_units > 0L && info.timescale > 0 {
    // Duration::make 自己会在不可表示时回 None → 正好是缺证写 null
    Duration::make(units=last_units, timescale=ts)
  } else {
    None
  }
  if samples is None && constant is None && last is None {
    None
  } else {
    Some({ samples, constant_interval: constant, last_interval: last, })
  }
}

///|
/// 一条轨的分片时长是否齐全：有分片且每个分片都能算出 > 0 的时长之和
/// （显式、tfhd 默认或 trex 默认任一来源）。任一分片算不出，求和就不完整，
/// 不能当整轨时长用。含不可表示表（原始条数 > Int32）或声明总和越界（durs_trunc）的分片按 Int64 原值
/// 虽算得出和，公开 probe 对外统一留空——条数超出 Int32 的分片时长不报（白盒 iso_frag_total 仍给原值供核对）
fn iso_frag_durations_complete(
  frags : Array[Frag],
  id : Int32,
  trex_default : Int32,
) -> Bool {
  let mut any = false
  for f in frags {
    if f.id == id {
      any = true
      if f.durs_trunc || iso_frag_total_of(f, trex_default) <= 0 {
        return false
      }
    }
  }
  any
}

///|
/// 这条轨全部分片的显式时长事实是否完整（给帧率退路用）：没有任何分片「带时长的 trun 截断 / 含不可表示表 /
/// 声明总和越界 / 被判缺席记不齐（parsed64 −1）」。时长求和溢出（durs_full 仍真）不算——那是时长无证据，不是帧率无证据
fn iso_frag_durs_intact(frags : Array[Frag], id : Int32) -> Bool {
  for f in frags {
    if f.id == id && (f.durs_trunc || f.parsed64 < 0L) {
      return false
    }
  }
  true
}

///|
/// 这条轨全部分片的显式时长表是否完整（给帧率显式众数用）：没有任何分片的逐样本时长 trun 截断（explicit_dur_trunc）。
/// 截断的显式表只是半截，不能拿来算众数帧间隔；头部声明的默认时长（tfhd / trex）是独立事实，仍可回退
fn iso_frag_explicit_dur_intact(frags : Array[Frag], id : Int32) -> Bool {
  for f in frags {
    if f.id == id && f.explicit_dur_trunc {
      return false
    }
  }
  true
}

///|
/// 分片轨的常见采样间隔（tick）：没有显式逐样本时长时，用首个分片的回退默认时长
/// （tfhd → trex）；都没有、或 tfhd 置了 bit3 却截断（未知，不回退）返回 0。
/// 按 Int64 返回：tfhd 默认时长的高位值（> Int32）也按 u32 原值表示（mp4frag4）。
fn iso_frag_default(
  frags : Array[Frag],
  id : Int32,
  trex_default : Int32,
) -> Int64 {
  for f in frags {
    if f.id == id {
      if f.tfhd_dur_bad {
        return 0L
      }
      if f.tfhd_default >= 0L {
        return f.tfhd_default
      }
      return trex_default.to_int64()
    }
  }
  0L
}

///|
/// 轨时长：mdhd 优先；mdhd 时长为 0（分片文件常见）时用分片采样时长之和补，
/// 且只在分片时长齐全时补；都没有就留空（None），不报假的 0。
fn iso_track_duration(
  info : MdiaInfo,
  frag_total : Int64,
  frag_complete : Bool,
) -> Duration? {
  if info.timescale <= 0 {
    return None
  }
  if info.duration > 0 {
    return Duration::make(
      units=info.duration,
      timescale=info.timescale.to_int64(),
    )
  }
  if frag_complete && frag_total > 0 {
    return Duration::make(units=frag_total, timescale=info.timescale.to_int64())
  }
  None
}

///|
/// stbl 的样本索引（私有，算轨码率用）：stsz 的样本数与逐样本尺寸、stsc 展开后的
/// 每块样本数、stco/co64 的每块起始偏移。四件齐全且互相匹配（块数一致、样本总数
/// 一致）才 ok；任何一件缺失、装不下、对不上都整条不 ok，不报码率。
priv struct StblIndex {
  ok : Bool
  sample_count : Int64
  sizes : Array[Int32]
  chunks : Array[Int64]
  per_chunk : Array[Int32]
  // stsc 里最大的 sample_description_index（章节轨要核它不越过 stsd 的条目数；算码率不看）
  desc_max : Int32
}

///|
/// 样本索引的样本数上限：超过的文件只为算码率展开全部尺寸会占太多内存，按算不出记。
let iso_index_sample_cap : Int64 = 1_000_000L

///|
/// 样本索引里一张表的首见位置与长度（重复表对着窗口比原始字节，有界 iso_stts_compare_cap，不复制）。
priv struct IsoIndexTable {
  at : Int32
  len : Int64
  kind : Int32
}

///|
/// 同类第二张表与首见表是否可证相同：类型相同（偏移表 stco 与 co64 不算同一张）、第二张完整落在 stbl 内（声明未越过实际尾）、
/// 声明长相同且原始字节（有界 iso_stts_compare_cap）完全一致；比不完或不同都算不可证。
fn iso_index_same_table(
  data : Bytes,
  first : IsoIndexTable,
  bs : Int32,
  declared_len : Int64,
  kind : Int32,
  over : Bool,
) -> Bool {
  !over &&
  kind == first.kind &&
  declared_len == first.len &&
  iso_stts_same_bytes(data, first.at, bs, declared_len)
}

///|
/// 一张索引表的独立核验结果：头长 / 体长够不够、ver/flags、计数、条目宽度与装得下、声明是否越过实际尾。
priv struct IsoIndexCheck {
  ok : Bool
  count : Int64
  uniform : Int64
  width : Int64
}

///|
/// stsz / stsc / stco（或 co64）任一张表的独立核验——先于「是否重复」判断：体不足（stsz < 12、stsc / 偏移表 < 8）、
/// ver/flags 非法（stco v1 = 0x00010000 合法、co64 只许 0）、计数为负 / 超上限 / 条目装不下、声明越过实际尾，都算坏；
/// stsc 条目的 samples_per_chunk / 描述索引、偏移条目的符号位在调用处再核。kind：stsz 0 / stsc 1 / stco 2 / co64 3。
fn iso_index_check(
  data : Bytes,
  typ : String,
  bs : Int32,
  be : Int32,
  over : Bool,
) -> IsoIndexCheck? {
  let blen = be.to_int64() - bs.to_int64()
  if typ == "stsz" {
    if blen < 12L {
      return Some({ ok: false, count: -1L, uniform: -1L, width: 0L, })
    }
    let verflags = iso_uint(data, bs, 4)
    let uni = iso_uint(data, bs + 4, 4)
    let cnt = iso_uint(data, bs + 8, 4)
    let ok = verflags == 0L &&
      cnt >= 0L &&
      cnt <= iso_index_sample_cap &&
      !over &&
      (uni > 0L || bs.to_int64() + 12L + cnt * 4L <= be.to_int64())
    return Some({ ok, count: cnt, uniform: uni, width: 4L, })
  }
  if typ == "stsc" {
    if blen < 8L {
      return Some({ ok: false, count: -1L, uniform: -1L, width: 0L, })
    }
    let verflags = iso_uint(data, bs, 4)
    let cnt = iso_uint(data, bs + 4, 4)
    let ok = verflags == 0L &&
      cnt >= 1L &&
      cnt <= 65536L &&
      !over &&
      bs.to_int64() + 8L + cnt * 12L <= be.to_int64()
    return Some({ ok, count: cnt, uniform: -1L, width: 12L, })
  }
  // 偏移表
  if blen < 8L {
    return Some({ ok: false, count: -1L, uniform: -1L, width: 0L, })
  }
  let verflags = iso_uint(data, bs, 4)
  let width : Int64 = if typ == "co64" {
    8L
  } else if verflags == 0x10000L {
    8L
  } else if verflags == 0L {
    4L
  } else {
    -1L
  }
  let cnt = iso_uint(data, bs + 4, 4)
  let ok = width > 0L &&
    cnt >= 1L &&
    cnt <= iso_index_sample_cap &&
    !over &&
    bs.to_int64() + 8L + cnt * width <= be.to_int64()
  Some({ ok, count: cnt, uniform: -1L, width, })
}

///|
/// 单独再扫一遍 stbl，把 stsz / stsc / stco（或 co64）四件读成样本索引。
/// 与主解析（iso_parse_stbl）同口径：子盒以 stbl 体尾为界、声明越过实际尾（被祖先 / 窗口裁过）算坏、ver/flags 必须合法、
/// 条目必须装得下。每张可辨的同类表先独立核完整性 / 版本标志 / 计数 / 宽度（iso_index_check），再判是不是重复：
/// 同类表首见为准，第二张要类型相同、完整落在 stbl 内、声明长与原始字节都相同才沿用；任何一张坏（含体不足、
/// 头非法时能辨类型的那种）或不可证相同，整张索引不认，且不随顺序恢复（不按最后一张报码率）。
fn iso_parse_stbl_index(data : Bytes, start : Int32, end : Int32) -> StblIndex? {
  let sizes : Array[Int32] = []
  let stsc : Array[(Int64, Int64)] = []
  let chunks : Array[Int64] = []
  let mut desc_max = 0
  let mut sample_count = -1L
  let mut uniform : Int64 = -1L
  let mut stsz_at = -1
  let mut stsz_end = -1
  let mut stsz_first : IsoIndexTable? = None
  let mut stsz_seen = false
  let mut stsz_ok = false
  let mut stsc_first : IsoIndexTable? = None
  let mut stsc_seen = false
  let mut stsc_ok = false
  let mut stco_first : IsoIndexTable? = None
  let mut stco_seen = false
  let mut stco_ok = false
  let mut pos = start
  while pos + 8 <= end {
    match iso_box_range(data, pos) {
      None => {
        // 头非法：能辨类型（stsz / stsc / stco / co64）就按坏表记，不让 break 把可辨的坏表放过
        let typ = iso_fourcc(data, pos + 4)
        if typ == "stsz" {
          stsz_seen = true
          stsz_ok = false
        } else if typ == "stsc" {
          stsc_seen = true
          stsc_ok = false
        } else if typ == "stco" || typ == "co64" {
          stco_seen = true
          stco_ok = false
        }
        break
      }
      Some((bs, be0)) => {
        let typ = iso_fourcc(data, pos + 4)
        // 子盒一律以本 stbl 体尾为界：越过 stbl 的 stsz / stsc / stco 不进索引（码率不借越界表恢复）
        let be = if be0 > end { end } else { be0 }
        let declared_len = be0.to_int64() - bs.to_int64()
        let over = iso_box_declared_over(
          data,
          pos,
          length=data.length().to_int64(),
          actual_end=be,
        )
        if typ == "stsz" || typ == "stsc" || typ == "stco" || typ == "co64" {
          let chk = iso_index_check(data, typ, bs, be, over).unwrap()
          let kind : Int32 = if typ == "stsz" {
            0
          } else if typ == "stsc" {
            1
          } else if typ == "stco" {
            2
          } else {
            3
          }
          if typ == "stsz" {
            if stsz_seen {
              // 重复：可证相同才沿用首见，否则（含这张自己就坏）整张索引不认
              match stsz_first {
                Some(first) =>
                  if !(chk.ok &&
                    iso_index_same_table(
                      data, first, bs, declared_len, kind, over,
                    )) {
                    stsz_ok = false
                  }
                None => stsz_ok = false
              }
            } else {
              stsz_seen = true
              stsz_ok = chk.ok
              if chk.ok {
                stsz_first = Some({ at: bs, len: declared_len, kind, })
                stsz_at = bs
                stsz_end = be
                uniform = chk.uniform
                sample_count = chk.count
              }
            }
          } else if typ == "stsc" {
            if stsc_seen {
              match stsc_first {
                Some(first) =>
                  if !(chk.ok &&
                    iso_index_same_table(
                      data, first, bs, declared_len, kind, over,
                    )) {
                    stsc_ok = false
                  }
                None => stsc_ok = false
              }
            } else {
              stsc_seen = true
              stsc_ok = chk.ok
              if chk.ok {
                stsc_first = Some({ at: bs, len: declared_len, kind, })
                let mut i = 0L
                while i < chk.count {
                  let first = iso_uint(data, bs + 8 + (i * 12L).to_int(), 4)
                  let per = iso_uint(data, bs + 12 + (i * 12L).to_int(), 4)
                  let desc = iso_uint(data, bs + 16 + (i * 12L).to_int(), 4)
                  // 每块样本数 ≥ 1、描述索引 ≥ 1（规范：sample_description_index 从 1 起）
                  if per < 1L || per > 2147483647L || desc < 1L {
                    stsc_ok = false
                    break
                  }
                  if desc > desc_max.to_int64() {
                    desc_max = desc.to_int()
                  }
                  stsc.push((first, per))
                  i = i + 1
                }
              }
            }
          } else if stco_seen {
            // 第二张偏移表：类型也要相同（stco 与 co64 字节可能相同但不是一张表），否则整张索引不认
            match stco_first {
              Some(first) =>
                if !(chk.ok &&
                  iso_index_same_table(
                    data, first, bs, declared_len, kind, over,
                  )) {
                  stco_ok = false
                }
              None => stco_ok = false
            }
          } else {
            stco_seen = true
            stco_ok = chk.ok
            if chk.ok {
              stco_first = Some({ at: bs, len: declared_len, kind, })
              let mut i = 0L
              while i < chk.count {
                let off = iso_uint(
                  data,
                  bs + 8 + (i * chk.width).to_int(),
                  chk.width.to_int(),
                )
                if off < 0L {
                  stco_ok = false
                  break
                }
                chunks.push(off)
                i = i + 1
              }
            }
          }
        }
        pos = be
      }
    }
  }
  if !(stsz_ok && stsc_ok && stco_ok) || stsc.length() == 0 {
    return None
  }
  // 展开 stsc：块 k（1 起）的样本数取 first_chunk ≤ k 的最后一条；表必须从块 1 开始，
  // 条目的 first_chunk 必须落在块数范围内且严格递增。
  let nchunks = chunks.length()
  let per_chunk : Array[Int32] = Array::makei(nchunks, fn(_i) { 0 })
  let mut ok = stsc[0].0 == 1L
  let mut cursor = 0
  let mut cur_per = 0L
  let mut last_first = 0L
  for (first, per) in stsc {
    if first <= last_first || first > nchunks.to_int64() {
      ok = false
      break
    }
    let upto = first.to_int() - 1
    while cursor < upto {
      per_chunk[cursor] = cur_per.to_int()
      cursor = cursor + 1
    }
    cur_per = per
    last_first = first
  }
  while cursor < nchunks {
    per_chunk[cursor] = cur_per.to_int()
    cursor = cursor + 1
  }
  let mut total = 0L
  for n in per_chunk {
    total = total + n.to_int64()
  }
  ok = ok && total == sample_count
  if !ok {
    return None
  }
  // 逐样本尺寸：均匀时全部同值；否则照表
  if uniform > 0 {
    if uniform > 2147483647L {
      return None
    }
    let mut i = 0L
    while i < sample_count {
      sizes.push(uniform.to_int())
      i = i + 1
    }
  } else {
    let mut i = 0L
    while i < sample_count {
      let sz = iso_uint(data, stsz_at + 12 + (i * 4L).to_int(), 4)
      if sz < 0 ||
        sz > 2147483647L ||
        stsz_at + 12 + (i * 4L).to_int() + 4 > stsz_end {
        return None
      }
      sizes.push(sz.to_int())
      i = i + 1
    }
  }
  if sizes.length().to_int64() != sample_count {
    return None
  }
  Some({ ok: true, sample_count, sizes, chunks, per_chunk, desc_max, })
}

///|
/// 区间列表里有没有重叠（含同一偏移的重复引用）：按起点排序后逐对比较。
fn iso_ranges_overlap(ranges : Array[(Int64, Int64)]) -> Bool {
  let order : Array[(Int64, Int64)] = Array::makei(ranges.length(), fn(i) {
    ranges[i]
  })
  order.sort()
  for i in 1..<order.length() {
    if order[i - 1].1 > order[i].0 {
      return true
    }
  }
  false
}

///|
/// 渐进式（stbl 索引）轨的完整样本载荷字节数：按 stco 块偏移 + stsc 每块样本数 + stsz
/// 尺寸把每个样本落到字节区间，要求每个样本都整个落在 mdat 载荷里、块与块不重叠；
/// 任一条不满足就 None（截断、偏移落盒头、同一载荷重复引用都不虚报）。
fn iso_stbl_payload(idx : StblIndex?, mdats : Array[(Int64, Int64)]) -> Int64? {
  let x = match idx {
    None => return None
    Some(v) => v
  }
  if !x.ok || x.sample_count <= 0L {
    return None
  }
  let mut si = 0L
  let ranges : Array[(Int64, Int64)] = []
  for ci in 0..<x.chunks.length() {
    let start = x.chunks[ci]
    let n = x.per_chunk[ci]
    let mut cursor = start
    for _k in 0..<n {
      if si >= x.sizes.length().to_int64() {
        return None
      }
      let sz = x.sizes[si.to_int()].to_int64()
      if !iso_in_mdat_payload(cursor, sz, mdats) {
        return None
      }
      cursor = cursor + sz
      si = si + 1
    }
    ranges.push((start, cursor))
  }
  if si != x.sample_count || iso_ranges_overlap(ranges) {
    return None
  }
  let mut total = 0L
  for sz in x.sizes {
    total = total + sz.to_int64()
    if total < 0L {
      return None
    }
  }
  Some(total)
}

///|
/// 分片轨的载荷字节数（算码率用）：每个分片的每一段 trun 载荷区间都要完整落在某个 mdat 载荷里（逐段核，不按「首段起点 + 总尺寸」推）、
/// 各段之间不重叠（含跨分片），总字节 = 各段实际字节之和（合法不连续照加）。任一段核不过就 None。
fn iso_frag_payload(
  frags : Array[Frag],
  id : Int32,
  mdats : Array[(Int64, Int64)],
) -> Int64? {
  let ranges : Array[(Int64, Int64)] = []
  let mut total = 0L
  for f in frags {
    if f.id != id {
      continue
    }
    // 全轨码率证明：尺寸齐全 + 每段都定位成功（ranges_full）；只证了前段不算（mp4frag4）
    if !f.sizes_complete ||
      !f.ranges_full ||
      f.ranges.length() == 0 ||
      f.size_total < 0L {
      return None
    }
    // 首段起点就是第一个区间起点（后段的显式偏移不冒充首段）；对外 parsed / count 是 Int64 原值的饱和值
    if f.ranges[0].0 != f.data_start ||
      f.parsed64 < f.parsed.to_int64() ||
      f.count64 < f.count.to_int64() {
      return None
    }
    let mut sum = 0L
    for (s, e) in f.ranges {
      if e < s || !iso_in_mdat_payload(s, e - s, mdats) {
        return None
      }
      ranges.push((s, e))
      if sum > 9223372036854775807L - (e - s) {
        return None
      }
      sum = sum + (e - s)
    }
    if sum != f.size_total {
      return None
    }
    if total > 9223372036854775807L - sum {
      return None
    }
    total = total + sum
  }
  if ranges.length() == 0 || iso_ranges_overlap(ranges) || total <= 0L {
    None
  } else {
    Some(total)
  }
}

///|
/// 轨码率：渐进式轨取 stbl 索引算出的完整载荷，分片轨取分片载荷；都没有就 None。
/// 按 bytes × 8 ÷ 源时长，不按播放时长。
fn iso_track_bitrate(
  index : StblIndex?,
  frags : Array[Frag],
  id : Int32,
  mdats : Array[(Int64, Int64)],
  duration : Duration?,
) -> Int64? {
  match iso_track_payload(index, frags, id, mdats) {
    None => None
    Some(b) => iso_bitrate_of(b, duration)
  }
}

///|
/// 轨的完整样本载荷字节数（1.2 的 stream_size，与轨码率同一来源）：渐进式轨取 stbl 索引算出的完整载荷，
/// 分片轨取分片载荷；都没有就 None。码率仍由同一字节数折算，数值不变。
fn iso_track_payload(
  index : StblIndex?,
  frags : Array[Frag],
  id : Int32,
  mdats : Array[(Int64, Int64)],
) -> Int64? {
  match iso_stbl_payload(index, mdats) {
    Some(b) => Some(b)
    None => iso_frag_payload(frags, id, mdats)
  }
}

///|
/// 1.3 音频轨码率模式（ISO BMFF）：esds 的 DecoderConfig 声明优先（maxBitrate 与 avgBitrate 相等 → cbr、不等 → vbr）；
/// 没有 esds 时 PCM 按 stsz 齐次（恒定 → cbr）；分片轨（无 stsz）与其它不给
fn iso_audio_bitrate_mode(info : MdiaInfo) -> String? {
  match info.esds_bitrate_mode {
    0 => Some("cbr")
    1 => Some("vbr")
    _ =>
      if iso_is_pcm(info.codec_id) &&
        info.stsz_seen &&
        !info.stsz_bad &&
        info.stsz_uniform > 0L {
        Some("cbr")
      } else {
        None
      }
  }
}

///|
/// 1.3 视频轨码率模式（ISO BMFF）：stsz 齐次（最小 = 最大）→ cbr、变化 → vbr；分片轨 / 坏表 / 未见 stsz 不给
fn iso_video_bitrate_mode(info : MdiaInfo) -> String? {
  if info.stsz_seen &&
    !info.stsz_bad &&
    info.stsz_count > 0L &&
    info.stsz_min >= 0L {
    if info.stsz_min == info.stsz_max {
      Some("cbr")
    } else {
      Some("vbr")
    }
  } else {
    None
  }
}

///|
/// 1.2 的音频 codec_id：mp4a 条目的 esds 可信（恰一张、结构走通）且 objectTypeIndication 为 0x40（MPEG-4 Audio）时，
/// 按 MediaInfo 的写法拼 `mp4a-40-N`（N = ASC 的 audioObjectType）；其它对象 / 不可信时保持采样条目类型原值。
fn iso_mp4a_codec_id(info : MdiaInfo, codec_id : String?) -> String? {
  if codec_id is Some("mp4a") &&
    info.esds_seen &&
    !info.esds_bad &&
    info.mp4a_oti == mp4a_oti_mpeg4_audio &&
    info.mp4a_aot >= 1 &&
    info.mp4a_aot <= 127 {
    Some("mp4a-40-\{info.mp4a_aot}")
  } else {
    codec_id
  }
}

///|
/// 1.2 的容器级四个尺寸（字节），按 MediaInfo 的口径核对过 14 份语料：
/// header_size = 首个 mdat 盒（含盒头）之前；data_size = 唯一 mdat 盒的整盒字节（含盒头）；
/// footer_size = 末 mdat 载荷之后；stream_size = 文件大小 − 全部 mdat 载荷。
/// 只在顶层盒走查恰好到文件尾且无盒声明越界时给；没有 mdat 时只给 stream_size（= 文件大小）；
/// 多个 mdat 或分片文件（有 moof）时 data / footer 不给（MediaInfo 对分片文件按「首个 mdat 为数据、其后全算尾部」拆，口径不同）。
fn iso_file_sizes(
  layout : IsoLayout,
  size : Int64,
) -> (Int64?, Int64?, Int64?, Int64?) {
  if !layout.top_exact_eof {
    return (None, None, None, None)
  }
  let mut payload = 0L
  let mut last_end = -1L
  for (at, len) in layout.mdats {
    payload = payload + len
    let e = at + len
    if e > last_end {
      last_end = e
    }
  }
  let stream_size = size - payload
  if stream_size < 0L {
    return (None, None, None, None)
  }
  if layout.mdat_start < 0L || last_end < 0L {
    return (None, None, None, Some(stream_size))
  }
  let header_size = layout.mdat_start
  if layout.mdats.length() != 1 || layout.moof_seen {
    return (Some(header_size), None, None, Some(stream_size))
  }
  let data_size = last_end - layout.mdat_start
  let footer_size = size - last_end
  if data_size < 0L || footer_size < 0L {
    return (Some(header_size), None, None, Some(stream_size))
  }
  (Some(header_size), Some(data_size), Some(footer_size), Some(stream_size))
}

///|
/// 平均码率（bps，向零截断）= 字节 × 8 × timescale ÷ units；时长未知或乘法溢出不报。
fn iso_bitrate_of(bytes : Int64, duration : Duration?) -> Int64? {
  let d = match duration {
    None => return None
    Some(v) => v
  }
  if bytes < 0L || d.units <= 0L || d.timescale <= 0L || bytes > 1L << 50 {
    return None
  }
  let bits = bytes * 8L
  // bits × timescale 不能超过 Int64
  if bits > 9223372036854775807L / d.timescale {
    return None
  }
  Some(bits * d.timescale / d.units)
}

///|
/// 公开 Track 的源时长（六类轨都有）。
fn iso_track_source_duration(t : Track) -> Duration? {
  match t {
    Track::Video(v) => v.duration
    Track::Audio(v) => v.duration
    Track::Subtitle(v) => v.duration
    Track::Data(v) => v.duration
    Track::Timecode(v) => v.duration
    Track::Chapter(v) => v.duration
  }
}

///|
/// 正分数比较 a/b > c/d（b、d > 0），精确且不溢出：整商不等直接定；相等时比余数分数 rx/y > ru/v，
/// 等价于倒数互换 v/ru > y/rx，像欧几里得算法一样收敛（每两次取余余数至少减半，Int64 正数 128 步够）。
/// 只有除法 / 取余，不裸乘、不用浮点——交叉相乘 d.units × cur.timescale 在 10^9 秒 × 2^31 时基下会溢出误判
fn iso_frac_greater(a : Int64, b : Int64, c : Int64, d : Int64) -> Bool {
  let mut x = a
  let mut y = b
  let mut u = c
  let mut v = d
  let mut steps = 0
  while steps < 128 {
    let qx = x / y
    let qu = u / v
    if qx != qu {
      return qx > qu
    }
    let rx = x % y
    let ru = u % v
    if rx == 0L || ru == 0L {
      return ru == 0L && rx > 0L
    }
    let nx = v
    let ny = ru
    let nu = y
    let nv = rx
    x = nx
    y = ny
    u = nu
    v = nv
    steps = steps + 1
  }
  false
}

///|
/// 总平均码率：文件实际字节 × 8 ÷ 有效总秒数。有效总秒数取容器时长；分片文件容器时长
/// 为空时，取各轨源时长里最长的那条（各轨都有时长才用）；都没有就 None。
/// 「谁更长」用 iso_frac_greater 精确比较（交叉相乘会溢出误选短轨）
fn iso_total_bitrate(
  file_size : Int64,
  container : Duration?,
  tracks : Array[Track],
) -> Int64? {
  match container {
    Some(_) => iso_bitrate_of(file_size, container)
    None => {
      let mut longest : Duration? = None
      for t in tracks {
        let d = match iso_track_source_duration(t) {
          None => return None
          Some(v) => v
        }
        match longest {
          None => longest = Some(d)
          Some(cur) =>
            if iso_frac_greater(d.units, d.timescale, cur.units, cur.timescale) {
              longest = Some(d)
            }
        }
      }
      match longest {
        None => None
        Some(_) => iso_bitrate_of(file_size, longest)
      }
    }
  }
}

///|
/// 播放时间线总长：没有编辑表就是已知源时长；有编辑表且结构有效时取各条
/// segment_duration 在影片时间基上之和（media_time 为 -1 的是空编辑、≥0 的是预滚起点，
/// 都不从中再扣减）；编辑表损坏、影片时间基无效或条目引用越界时 None。
fn iso_playback_duration(
  elst_present : Bool,
  elst_ok : Bool,
  elst : Array[(Int64, Int64)],
  movie_timescale : Int32,
  source : Duration?,
) -> Duration? {
  if !elst_present {
    return source
  }
  if !elst_ok || movie_timescale <= 0 || elst.length() == 0 {
    return None
  }
  let mut sum = 0L
  for (seg, _media) in elst {
    if seg < 0L {
      return None
    }
    sum = sum + seg
    if sum < 0L {
      return None
    }
  }
  Duration::make(units=sum, timescale=movie_timescale.to_int64())
}

///|
/// 解析 edts 盒体 [start, end) 里的 elst（v0/v1）：返回 (present, ok, entries)，条目为
/// (segment_duration, media_time, media_rate)，media_time 有符号（-1 = 空编辑），media_rate 是 16.16 定点原值（1.0 = 0x00010000）。
/// elst 的声明尾以 edts 尾为界（声明越过 edts 的部分不算）；版本不认、条目数装不下、盒体截断都记坏（present 为真、ok 为假）。
/// 条目数装不下、盒体截断都记坏（present 为真、ok 为假）。
fn iso_parse_elst(
  data : Bytes,
  start : Int32,
  end : Int32,
) -> (Bool, Bool, Array[(Int64, Int64, Int32)]) {
  let entries : Array[(Int64, Int64, Int32)] = []
  let mut present = false
  let mut ok = false
  let mut pos = start
  while pos + 8 <= end {
    match iso_box_range(data, pos) {
      None => break
      Some((bs2, be2)) => {
        if iso_fourcc(data, pos + 4) == "elst" &&
          bs2.to_int64() + 8 <= be2.to_int64() {
          present = true
          // elst 的可用尾：声明伸到 edts 之外的部分不算（按祖先界裁）
          let be2c = if be2 > end { end } else { be2 }
          // full box：ver/flags@bs2，entry_count@bs2+4；v0 条目 12 字节（段长 u32、media i32、rate 16.16），
          // v1 条目 20 字节（段长 u64、media i64、rate 16.16）
          let ver = iso_byte(data, bs2)
          let count = iso_uint(data, bs2 + 4, 4)
          let width : Int64 = if ver == 1 {
            20L
          } else if ver == 0 {
            12L
          } else {
            -1L
          }
          if width > 0 &&
            count >= 0 &&
            count <= 65536 &&
            bs2.to_int64() + 8 + count * width <= be2c.to_int64() {
            let mut i = 0L
            while i < count {
              let at = bs2 + 8 + (i * width).to_int()
              if ver == 1 {
                // v1：段长无符号 64 位，media_time 有符号 64 位（按补码位型读），rate 16.16 在 +16
                let seg = iso_uint(data, at, 8)
                let media = iso_uint(data, at + 8, 8)
                let rate = iso_uint(data, at + 16, 4).to_int()
                entries.push((seg, media, rate))
              } else {
                let seg = iso_uint(data, at, 4)
                let mt = iso_uint(data, at + 4, 4)
                let media = if mt >= 2147483648L {
                  mt - 4294967296L
                } else {
                  mt
                }
                let rate = iso_uint(data, at + 8, 4).to_int()
                entries.push((seg, media, rate))
              }
              i = i + 1
            }
            ok = entries.length().to_int64() == count && count > 0
          }
          break
        }
        pos = be2
      }
    }
  }
  (present, ok, entries)
}

///|
fn iso_language_opt(info : MdiaInfo) -> String? {
  if info.language != "" && info.language != "und" {
    Some(info.language)
  } else {
    None
  }
}

///|
fn iso_make_track(
  t : TrakInfo,
  frags : Array[Frag],
  trex : Array[TrexEntry],
  mdats : Array[(Int64, Int64)],
  frag_ok~ : Bool = false,
  // 顶层遍历是否走到文件尾（mp4_timing2；与 frag_ok 分开传，轨号重复不该影响「文件里没有这条轨的分片」的判定）
  scan_complete~ : Bool = false,
  // 分片轨（有 trex；mp4_timing2）：初段只是全片一部分，分片没扫到 / 没读全 → 全轨三项缺证（没读全的标记在 info.frag_unread）
  frag_track~ : Bool = false,
) -> Track {
  let id = t.id
  let identity = t.identity
  let info = t.info
  let track_id = id.to_int()
  let codec_id = iso_opt_str(info.codec_id)
  // 1.2：tkhd flags（enabled ∧ in_movie）与 alternate_group（0 不给）
  let default = Some(info.tkhd_enabled && info.tkhd_in_movie)
  let alternate_group = if info.tkhd_alt_group > 0 {
    Some(info.tkhd_alt_group)
  } else {
    None
  }
  // 1.2：该轨完整样本载荷字节（与码率同一门槛：stsz 坏表时索引不可信，不借）
  let stream_size = if info.stsz_bad {
    None
  } else {
    iso_track_payload(info.index, frags, id, mdats)
  }
  let language = iso_language_opt(info)
  // 这条轨的 trex 默认采样时长（逐轨 id 取，0 = 没给或显式零）
  let trex_default = iso_trex_default(trex, id)
  // 这条轨全部分片的时长都齐全（每片样本表完整且算得出 > 0 的时长和）：时长退路与帧率退路共用这道门槛
  let frag_complete = iso_frag_durations_complete(frags, id, trex_default)
  let duration = iso_track_duration(
    info,
    iso_frag_total(frags, id, trex_default),
    frag_complete,
  )
  // 播放时间线总长：无编辑表 = 源时长；有效 elst = 各段 segment_duration 之和；坏 = None
  let playback_duration = iso_playback_duration(
    t.elst_present,
    t.elst_ok,
    t.elst.map(fn(e : (Int64, Int64, Int32)) -> (Int64, Int64) { (e.0, e.1) }),
    t.movie_timescale,
    duration,
  )
  // 轨码率：完整样本载荷 × 8 ÷ 源时长（索引/分片与 mdat 载荷边界核不过就 None）。
  // 主解析已判 stsz 坏表（版本 / 标志 / 越界 / 不完整 / 两张不一样）时索引不可信，不借它算码率；
  // 只 blank 码率这一项，轨的其它事实（时长、尺寸、时间码）不动。
  let bitrate = iso_track_bitrate(
    if info.stsz_bad {
      None
    } else {
      info.index
    },
    frags,
    id,
    mdats,
    duration,
  )
  match info.handler {
    "vide" => {
      // stts 的常见增量只在表可信、且与每张合法 stsz 的样本数都核得上时用：stsz 缺失 / 损坏（核不了）不当作矛盾，
      // 但任何一张合法 stsz 的样本数（0、高位、普通都按 Int64 原值）与 stts 采样总数不等就是明确矛盾，持续阻断，
      // 不因多一张冲突或坏表恢复。「每张都等于总数」用最小 / 最大值核（常量空间）：最小 = 最大 = 总数才算都相等，
      // 第几张不符都一样；否则退回分片显式时长 → trex 默认
      let stsz_conflict = info.stsz_max >= 0L &&
        (info.stsz_min != info.stts_sum || info.stsz_max != info.stts_sum)
      let stts_ok = info.common_delta > 0 && !info.stts_bad && !stsz_conflict
      // 初段自相矛盾的另一形态（mp4_timing2）：空 stts（0 条）却 stsz 头部声明了非零样本数——零不是事实；
      // 旧口径「空 stts + stsz 0 = 初段为空」不变，stsz 头不可读（-1）也不当矛盾
      let empty_conflict = info.stts_seen &&
        !info.stts_bad &&
        info.stts_sum == 0L &&
        info.stsz_decl_max > 0L
      // 帧间隔分母按 Int64：tfhd 默认时长的高位值（> Int32）也能表示（mp4frag4）；
      // 分片退路只在显式时长事实完整时取——带时长的 trun 截断 / 不可表示 / 越界的表不拿剩余表的部分值算帧率；
      // 任一分片的逐样本时长表截断（explicit_dur_trunc）→ 禁用显式众数，只许回退 tfhd / trex 默认时长
      //（tz5：trex 0 → None；mp4vc3：trex 10 → 100/1；不带时长字段的 trun 截断不算，众数仍来自完整的显式 trun）
      let delta : Int64 = if stts_ok {
        info.common_delta.to_int64()
      } else if iso_frag_durs_intact(frags, id) {
        let d : Int64 = if iso_frag_explicit_dur_intact(frags, id) {
          iso_frag_delta(frags, id).to_int64()
        } else {
          0L
        }
        if d > 0L {
          d
        } else {
          iso_frag_default(frags, id, trex_default)
        }
      } else {
        0L
      }
      Track::Video({
        id: track_id,
        codec: iso_track_video_codec(info),
        codec_id,
        default,
        alternate_group,
        stream_size,
        title: None,
        language,
        duration,
        playback_duration,
        bitrate,
        // 描述选择两道合起来：stsc 映射（缺失 / 空映射算缺失）+ 分片轨的 trex / tfhd 描述索引
        width: {
          let d = iso_first_desc_applies(info) && iso_frag_desc_applies(info)
          if info.width > 0 {
            info.width
          } else {
            iso_vc_size(info, d).0
          }
        },
        height: {
          let d = iso_first_desc_applies(info) && iso_frag_desc_applies(info)
          if info.height > 0 {
            info.height
          } else {
            iso_vc_size(info, d).1
          }
        },
        // 1.7：SPS 编码尺寸（只在 ≠ SPS 显示尺寸时给；与 width / height 同一道描述选择）
        stored_width: {
          let d = iso_first_desc_applies(info) && iso_frag_desc_applies(info)
          iso_vc_stored(info, d).0
        },
        stored_height: {
          let d = iso_first_desc_applies(info) && iso_frag_desc_applies(info)
          iso_vc_stored(info, d).1
        },
        frame_rate: if info.timescale > 0 && delta > 0L {
          Rational::make(num=info.timescale.to_int64(), den=delta)
        } else {
          None
        },
        // 采样计时事实（mp4_timing1，解码采样口径）：见 iso_video_sampling；mp4_timing2 再传分片轨 / moof 读全 / 初段矛盾
        sampling: iso_video_sampling(
          info,
          stts_ok,
          frags,
          id,
          trex_default,
          frag_ok~,
          scan_complete~,
          init_conflict=stsz_conflict || empty_conflict,
          frag_track~,
        ),
        // 位深 / 色度：只来自与条目类型匹配的 avcC / hvcC（mp4_vc.mbt），冲突 / 损坏 / stsd 不可信 → None；
        // 没有配置盒可借的 ProRes（条目标识决定）/ DNxHD（首样本图像头）由 mp4_facts.mbt 按同样门控补
        bit_depth: {
          let d = iso_first_desc_applies(info) && iso_frag_desc_applies(info)
          match iso_vc_bit_depth(info, d) {
            Some(v) => Some(v)
            None =>
              match iso_prores_facts(info, d).1 {
                Some(v) => Some(v)
                None => iso_dnxhd_facts(info, d).1
              }
          }
        },
        chroma_subsampling: {
          let d = iso_first_desc_applies(info) && iso_frag_desc_applies(info)
          match iso_vc_chroma(info, d) {
            Some(v) => Some(v)
            None =>
              match iso_dnxhd_facts(info, d).0 {
                Some(v) => Some(v)
                None => iso_prores_facts(info, d).0
              }
          }
        },
        // 颜色：colr 盒优先；没有 colr 且 VUI 明确写了才给 VUI；不从 HDR / 编码名猜
        color: iso_track_colour(
          info,
          iso_first_desc_applies(info) && iso_frag_desc_applies(info),
        ),
        // 静态亮度与母版元数据：MP4 侧（mdcv / clli）尚未取到 ISO 原文，这里不读（占位为 None，不是推断）
        static_hdr: None,
        rotation: if identity {
          Some(0)
        } else {
          None
        },
        interlaced: {
          // 扫描类型的三层来源，容器声明优先：① 视觉条目的 fiel 盒 field_count（1 逐行 / 2 隔行，所有编码）；
          // ② 配置盒里的 SPS：AVC 的 frame_mbs_only_flag=1、HEVC VUI 的 field_seq_flag=0（都是「编码图像为帧」→ 逐行，只给 hvc1 / hev1 / avc1）；
          // ③ 没有配置盒可借的 ProRes / DNxHD 走 mp4_facts.mbt（DNxHD 用 VC-3 图像头的隔行标志）。
          // 描述选择两道 + stsd 可信 + 配置盒无冲突 + 子盒链走完是公共门
          let d = iso_first_desc_applies(info) &&
            iso_frag_desc_applies(info) &&
            !info.vc_conflict &&
            !info.vc_chain_bad &&
            iso_stsd_trusted(info)
          if d && info.fiel_fields == 1 {
            Some(false)
          } else if d && info.fiel_fields == 2 {
            Some(true)
          } else if d &&
            (
              info.codec_id == "avc1" ||
              info.codec_id == "hvc1" ||
              info.codec_id == "hev1"
            ) &&
            info.vc_frame_only {
            Some(false)
          } else if iso_first_desc_applies(info) && iso_frag_desc_applies(info) {
            // 没有配置盒可借的编码（ProRes / DNxHD）：fiel 的 field_count 或 VC-3 图像头的隔行标志（mp4_facts.mbt）；
            // AVC / HEVC / AV1 轨那条函数内部排除，口径不变
            iso_vc_interlaced_fiel(
              info,
              iso_first_desc_applies(info) && iso_frag_desc_applies(info),
            )
          } else {
            None
          }
        },
        // 编码档位：配置盒 / 条目标识 / DNxHD 首样本图像头换规范名（mp4_facts.mbt）
        profile: iso_video_grade(
          info,
          iso_first_desc_applies(info) && iso_frag_desc_applies(info),
        ).0,
        level: iso_video_grade(
          info,
          iso_first_desc_applies(info) && iso_frag_desc_applies(info),
        ).1,
        tier: iso_video_grade(
          info,
          iso_first_desc_applies(info) && iso_frag_desc_applies(info),
        ).2,
        created: iso_1904_to_unix(t.created),
        modified: iso_1904_to_unix(t.modified),
        ref_frames: if info.vc_ref_frames >= 0L &&
          info.vc_ref_frames <= 2147483647L {
          Some(info.vc_ref_frames.to_int())
        } else {
          None
        },
        matrix_default: None,
        // 1.3：PPS 的 entropy_coding_mode_flag（avcC 经 avc_parse_config；多条不一致 / 未读 → None）
        cabac: if info.vc_cabac >= 0 {
          Some(info.vc_cabac == 1)
        } else {
          None
        },
        forced: None,
        bitrate_mode: iso_video_bitrate_mode(info),
        mpeg2_gop_timecode: None,
        mpeg2_first_gop_closed: None,
        vbv_buffer_size: None,
        mpeg2_gop_length: None,
        mpeg2_b_frames: None,
        mxf_wrapping: None,
        first_packet_order: None,
      })
    }
    // esds 里的 AAC-LC 采样率 / 声道数只在条目固定头没写（0）时补，且只在首条目确实适用时借（stsc + 分片描述选择 + stsd 可信，与视觉轨同口径）；
    // 条目写了的非 0 值不动（固定头是否占位本地无可核原文，冲突登记不覆盖）；esds 坏 / 两张（不论异同）/ 子盒链走不完 / 体超上限不借
    "soun" => {
      let desc_ok = iso_first_desc_applies(info) &&
        iso_frag_desc_applies(info) &&
        !info.esds_bad &&
        iso_stsd_trusted(info)
      let aac_rate = if desc_ok { info.aac_rate } else { -1 }
      let aac_channels = if desc_ok { info.aac_channels } else { -1 }
      Track::Audio({
        id: track_id,
        codec: iso_track_audio_codec(info),
        codec_id: iso_mp4a_codec_id(info, codec_id),
        default,
        alternate_group,
        stream_size,
        title: None,
        language,
        duration,
        playback_duration,
        bitrate,
        channels: if info.channels > 0 {
          Some(info.channels.to_int())
        } else if aac_channels > 0 {
          Some(aac_channels)
        } else {
          None
        },
        sample_rate: if info.sample_rate > 0 {
          Some(info.sample_rate.to_int())
        } else if aac_rate > 0 {
          Some(aac_rate)
        } else {
          None
        },
        // 位深：in24 / in32 / fl32 / fl64 按标识定义（samplesize 对 in24 恒写 16 不可信）；其余 PCM 按 samplesize（8..32）
        bit_depth: match iso_pcm_inherent_depth(info.codec_id) {
          Some(d) => Some(d)
          None =>
            if iso_is_pcm(info.codec_id) &&
              info.sample_size >= 8 &&
              info.sample_size <= 32 {
              Some(info.sample_size.to_int())
            } else {
              None
            }
        },
        // 每声道源采样数：PCM 只在 stsz 统一尺寸 = 声道 × 每样本字节且样本数与 stts 一致时给（一样本一帧）；其它编码不推
        samples: iso_pcm_samples(info),
        created: iso_1904_to_unix(t.created),
        modified: iso_1904_to_unix(t.modified),
        ac3_acmod: None,
        ac3_lfeon: None,
        ac3_bsid: None,
        mp3_version: None,
        mp3_layer: None,
        aac_profile: None,
        // 1.3：AAC-LC（AOT 2）、frameLengthFlag=0 且未显式声明 SBR → 1024 采样 / 帧；SBR 显式为真时 2048 属规范推断、无语料不猜。
        // 三个键与 aac_rate 同一道门（desc_ok：首条目适用、分片描述适用、esds 没坏、stsd 可信）——esds 走坏时 ASC 已解析的残留值不外露
        samples_per_frame: if desc_ok &&
          info.mp4a_aot == 2 &&
          info.mp4a_fl == 0 &&
          info.mp4a_sbr != 1 {
          Some(1024)
        } else {
          None
        },
        block_align: None,
        aac_object_type: if desc_ok && info.mp4a_aot >= 1 {
          Some(info.mp4a_aot)
        } else {
          None
        },
        sbr: if desc_ok && info.mp4a_sbr == 0 {
          Some(false)
        } else if desc_ok && info.mp4a_sbr == 1 {
          Some(true)
        } else {
          None
        },
        bitrate_mode: iso_audio_bitrate_mode(info),
        encoder: None,
        ac3_service_kind: None,
        mxf_wrapping: None,
        first_packet_order: None,
      })
    }
    "tmcd" => {
      // 帧数按 MI FrameCount 同口径：轨时长 × 时间码帧率（mdhd 口径近似
      // MI 的 tkhd/mvhd 口径，语料上两者一致）；时间码条目缺 TimeScale 或
      // FrameDuration 时退回采样数（标准文件一样本一帧）。
      let covered = if info.duration > 0 &&
        info.tmcd_frame_dur > 0 &&
        info.timescale > 0 &&
        info.tmcd_ts > 0 &&
        info.duration <= 2147483647 &&
        info.tmcd_ts <= 2147483647 {
        info.duration *
        info.tmcd_ts.to_int64() /
        (info.tmcd_frame_dur.to_int64() * info.timescale.to_int64())
      } else {
        0
      }
      // 采样数退路：stsz 条数 + 分片声明条数事实（各 traf 各 trun 声明条数按 Int64 累加；合法零样本 trun 不计）。
      // stsz 原值 ≥ 2^31（Int32 视图为负 / 不可表示）、任一 traf 含原始条数 ≥ 2^31 的 trun 或声明总和超出 Int32
      //（不齐，parsed64 记 −1）、相加超过 Int32 上限 → 整轨不可表示（None），不回绕、不截断成负数、不报剩余小数值
      let int64_max_c = 9223372036854775807L
      let mut frag_sum = 0L
      let mut frag_bad = false
      for f in frags {
        if f.id == id {
          if f.parsed64 < 0L {
            frag_bad = true
          }
          if frag_sum <= int64_max_c - f.count64 {
            frag_sum = frag_sum + f.count64
          } else {
            frag_sum = int64_max_c
          }
        }
      }
      // stsz 原始条数（Int64 原值：≥ 2^31 的 Int32 视图为负 / 不可表示）；没见到 stsz 头（白盒直给 frame_count）按 frame_count。
      // stsz 坏表（变长 sample_size 0 却缺条目字节 / 两张不一致 / 头越界）：初段帧数未知（绝不是 0），退路整体留空——
      // 不能把 stsz_base 当 0 只报 0 + 分片声明和
      let stsz_base : Int64 = if info.stsz_count >= 0L {
        info.stsz_count
      } else {
        info.frame_count.to_int64()
      }
      let samples : Int64? = if info.stsz_bad ||
        stsz_base > 2147483647L ||
        frag_bad ||
        frag_sum > 2147483647L - stsz_base {
        None
      } else {
        Some(stsz_base + frag_sum)
      }
      // 时长换算优先；换算值超过 Int32 上限同样不可表示（留空，不退回采样数）
      let count : Int64? = if covered > 0 {
        if covered <= 2147483647L {
          Some(covered)
        } else {
          None
        }
      } else {
        samples
      }
      Track::Timecode({
        id: track_id,
        codec: None,
        codec_id,
        title: None,
        language,
        duration,
        playback_duration,
        bitrate,
        start_frame: if info.tmcd_start >= 0 && info.tmcd_start <= 2147483647 {
          Some(info.tmcd_start.to_int())
        } else {
          None
        },
        // 时间与帧时长取采样条目原值（MI FrameRate_Num / FrameRate_Den 口径）；
        // 条目缺失或字段为 0 的留空，不用 stts 差值顶替（口径不同）。
        timescale: if info.tmcd_seen && info.tmcd_ts > 0 {
          Some(info.tmcd_ts.to_int64())
        } else {
          None
        },
        frame_duration: if info.tmcd_seen && info.tmcd_frame_dur > 0 {
          Some(info.tmcd_frame_dur)
        } else {
          None
        },
        frame_count: match count {
          Some(c) if c > 0 => Some(c.to_int())
          _ => None
        },
        // 标志位原样（bit0 = 丢帧）；条目没解析出来就留空。
        flags: if info.tmcd_seen &&
          info.tmcd_flags >= 0 &&
          info.tmcd_flags <= 2147483647 {
          Some(info.tmcd_flags.to_int())
        } else {
          None
        },
        // MP4 的 tmcd 没有 MXF 包结构：新字段留空，既有五个字段与文本不变
        mxf: None,
        created: iso_1904_to_unix(t.created),
        modified: iso_1904_to_unix(t.modified),
      })
    }
    h =>
      if info.is_chapter {
        // 被 tref/chap 认定的章节文本轨（mp4_chap.mbt 在探测层认定）：按章节轨报，不当普通字幕
        Track::Chapter({
          id: track_id,
          codec: None,
          codec_id,
          title: None,
          language,
          duration,
          playback_duration,
          bitrate,
          created: iso_1904_to_unix(t.created),
          modified: iso_1904_to_unix(t.modified),
        })
      } else if h == "text" || h == "subt" || h == "sbtl" {
        // 编码名只从已选中的首条目四字符取（mp4_subtitle1：tx3g / quicktext / webvtt），章节轨已在上面先行分流
        Track::Subtitle({
          id: track_id,
          codec: iso_subtitle_codec(info),
          codec_id,
          title: None,
          language,
          duration,
          playback_duration,
          bitrate,
          created: iso_1904_to_unix(t.created),
          modified: iso_1904_to_unix(t.modified),
        })
      } else {
        Track::Data({
          id: track_id,
          codec: None,
          codec_id,
          title: None,
          language,
          duration,
          playback_duration,
          bitrate,
          handler: iso_opt_str(info.handler),
          created: iso_1904_to_unix(t.created),
          modified: iso_1904_to_unix(t.modified),
        })
      }
  }
}

///|
/// 一条 trak 解析出的事实（私有）：轨 id、tkhd 矩阵是否单位阵、mdia 事实。
/// 组装成公开 Track 要等分片与 mdat 区间收齐（tmcd 首样本的 4 字节由外层按需读）。
priv struct TrakInfo {
  id : Int32
  identity : Bool
  info : MdiaInfo
  // tkhd 的 creation_time / modification_time 原值（1904 纪元秒；-1 = 没读到 / 体不足 / 原值 0 视为未写）
  created : Int64
  modified : Int64
  // edts/elst：(present, ok, entries)；movie_timescale 由 moov 层回填
  elst_present : Bool
  elst_ok : Bool
  elst : Array[(Int64, Int64, Int32)]
  mut movie_timescale : Int32
}

///|
fn iso_parse_trak_info(data : Bytes, start : Int32, end : Int32) -> TrakInfo {
  let mut track_id : Int32 = 0
  let mut identity = true
  let mut tkhd_enabled = false
  // 1.2：tkhd flags bit1 与 alternate_group（ trak 层事实，走完再写进 info，理由同 tkhd_enabled）
  let mut tkhd_in_movie = false
  let mut tkhd_alt_group = 0
  let mut tk_created : Int64 = -1L
  let mut tk_modified : Int64 = -1L
  let chap_refs : Array[Int32] = []
  let mut info = iso_default_mdia()
  let mut elst_present = false
  let mut elst_ok = false
  let elst : Array[(Int64, Int64, Int32)] = []
  let mut pos = start
  while pos + 8 <= end {
    match iso_box_range(data, pos) {
      None => break
      Some((bs, be)) => {
        let typ = iso_fourcc(data, pos + 4)
        if typ == "edts" {
          let (present, ok, entries) = iso_parse_elst(data, bs, be)
          elst_present = present
          elst_ok = ok
          elst.clear()
          for e in entries {
            elst.push(e)
          }
        } else if typ == "tkhd" {
          let ver = iso_byte(data, bs)
          // track_id：v0 在 bs+12，v1 在 bs+20；矩阵：v0 在 bs+40，v1 在 bs+52。
          // 短体不借邻盒：id 要整个落在 tkhd 体内才读
          if track_id == 0 {
            let id_at = if ver == 1 { bs + 20 } else { bs + 12 }
            if id_at + 4 <= be {
              track_id = iso_uint(data, id_at, 4).to_int()
            }
          }
          // creation_time / modification_time：v0 在 bs+4 / bs+8（各 4 字节）、v1 在 bs+4 / bs+12（各 8 字节）；
          // 整个字段落在 tkhd 体内才读，不借邻盒字节；1904 纪元 → Unix 秒的换算与 0 值处理在 iso_1904_to_unix
          let (c_at, c_len, m_at) = if ver == 1 {
            (bs + 4, 8, bs + 12)
          } else {
            (bs + 4, 4, bs + 8)
          }
          if c_at + c_len <= be {
            tk_created = iso_uint(data, c_at, c_len)
          }
          if m_at + c_len <= be {
            tk_modified = iso_uint(data, m_at, c_len)
          }
          let mat_at = if ver == 1 { bs + 52 } else { bs + 40 }
          identity = iso_matrix_identity(data, mat_at)
          // tkhd flags 低 24 位：bit0 = track_enabled（章节列表只认「已启用」轨发出的 chap 引用）；同样只在体内读
          if bs + 4 <= be {
            let flags24 = iso_uint(data, bs + 1, 3)
            tkhd_enabled = (flags24 & 1L) == 1L
            tkhd_in_movie = (flags24 & 2L) == 2L
          }
          // alternate_group：v0 在 bs+34、v1 在 bs+46（2 字节）；整个字段落在 tkhd 体内才读
          let ag_at = if ver == 1 { bs + 46 } else { bs + 34 }
          if ag_at + 2 <= be {
            tkhd_alt_group = iso_uint(data, ag_at, 2).to_int()
          }
        } else if typ == "tref" {
          // 轨引用：tref 体里每个子盒的类型是引用类型、体是 track_ID 列表；只收 chap（章节列表），逐 4 字节、有界。
          // 以 trak 尾为界（声明越过 trak 的部分不读）；子盒原始 size 字段为 0 就停（iso_box_header 会把它展开到剩余长度）
          let tend = if be > end { end } else { be }
          let mut tp = bs
          while tp + 8 <= tend {
            match iso_box_range(data, tp) {
              None => break
              Some((tbs, tbe)) => {
                let tbe2 = if tbe > tend { tend } else { tbe }
                if iso_uint(data, tp, 4) == 0L {
                  break
                }
                if iso_fourcc(data, tp + 4) == "chap" {
                  let mut q = tbs
                  while q + 4 <= tbe2 && chap_refs.length() < iso_chap_max_refs {
                    chap_refs.push(iso_uint(data, q, 4).to_int())
                    q = q + 4
                  }
                }
                tp = tbe2
              }
            }
          }
        } else if typ == "mdia" {
          // mdia 一律以本 trak 体尾为界：声明越过 trak 的部分不进 mdia / minf / stbl
          info = iso_parse_mdia(data, bs, if be > end { end } else { be })
        }
        pos = be
      }
    }
  }
  info.tkhd_enabled = tkhd_enabled
  info.tkhd_in_movie = tkhd_in_movie
  info.tkhd_alt_group = tkhd_alt_group
  info.chap_refs = chap_refs
  {
    id: track_id,
    identity,
    info,
    created: tk_created,
    modified: tk_modified,
    elst_present,
    elst_ok,
    elst,
    movie_timescale: 0,
  }
}

///|
/// 解析 moov（同步纯函数）：mvhd 给容器时长，每个 trak 给一条 TrakInfo。
fn iso_parse_moov_infos(
  data : Bytes,
  start : Int32,
  end : Int32,
) -> (Duration?, Array[TrakInfo], Array[TrexEntry]) {
  let mut timescale : Int32 = 0
  let mut duration : Int64 = 0
  let traks : Array[TrakInfo] = []
  // mvex 里的 trex：(track_id, default_sample_duration)，逐轨给分片时长兜底
  let trex : Array[TrexEntry] = []
  let mut pos = start
  while pos + 8 <= end {
    match iso_box_range(data, pos) {
      None => break
      Some((bs, be)) => {
        let typ = iso_fourcc(data, pos + 4)
        if typ == "mvhd" {
          let ver = iso_byte(data, bs)
          if ver == 1 {
            timescale = iso_uint(data, bs + 20, 4).to_int()
            duration = iso_uint(data, bs + 24, 8)
          } else {
            timescale = iso_uint(data, bs + 12, 4).to_int()
            duration = iso_uint(data, bs + 16, 4)
          }
        } else if typ == "trak" {
          // trak 一律以 moov 体尾为界：声明越过 moov 的部分不进 trak / mdia / stbl
          traks.push(
            iso_parse_trak_info(data, bs, if be > end { end } else { be }),
          )
        } else if typ == "mvex" {
          // trex：ver/flags@bs，track_ID@bs+4，描述索引@bs+8，default_sample_duration@bs+12。
          // mvex 以 moov 体尾为界；trex 自己坏了（声明越过 mvex 尾 / 体不足 16）→ track_ID 读得到就记「已证坏」：
          // 描述索引 0（不借首条目）、默认时长 0（= 没给，时长回退口径不变）；默认时长超 Int32 只把时长记 0，描述索引照记
          // （mp4vc1 前整条 trex 被连带丢掉）。
          let mvex_end = if be > end { end } else { be }
          let mut p = bs
          while p + 8 <= mvex_end {
            match iso_box_range(data, p) {
              None => break
              Some((bs2, be2)) => {
                let be2c = if be2 > mvex_end { mvex_end } else { be2 }
                // track_ID 只在 trex 自己的盒尾之内读（声明的体不足 8 字节就不认这条 trex，不借下一盒的字节伪造轨号）
                if iso_fourcc(data, p + 4) == "trex" && bs2 + 8 <= be2c {
                  let tid = iso_uint(data, bs2 + 4, 4)
                  if tid > 0 && tid <= 2147483647 {
                    let over = iso_box_declared_over(
                      data,
                      p,
                      length=data.length().to_int64(),
                      actual_end=mvex_end,
                    )
                    let fits = bs2.to_int64() + 16 <= be2.to_int64() &&
                      be2 <= mvex_end
                    if !(fits && !over) {
                      trex.push((tid.to_int(), 0, 0))
                    } else {
                      let desc = iso_uint(data, bs2 + 8, 4)
                      let d = iso_uint(data, bs2 + 12, 4)
                      // 描述索引超 Int32 记 0（显式 0 / 非法，不借首条目）
                      let desc_i = if desc <= 2147483647 {
                        desc.to_int()
                      } else {
                        0
                      }
                      let d_i = if d <= 2147483647 { d.to_int() } else { 0 }
                      trex.push((tid.to_int(), desc_i, d_i))
                    }
                  }
                }
                p = be2c
              }
            }
          }
        }
        pos = be
      }
    }
  }
  // mvhd 时长为 0（分片文件常见）就留空，不报假 0。
  let dur = if timescale > 0 && duration > 0 {
    Duration::make(units=duration, timescale=timescale.to_int64())
  } else {
    None
  }
  // 影片时间基回填给各轨（elst 的 segment_duration 用它）
  for t in traks {
    t.movie_timescale = timescale
  }
  (dur, traks, trex)
}

///|
/// 把各轨事实组装成公开 Track（同步纯函数；tmcd_start 已由外层填好）。
fn iso_make_tracks(
  traks : Array[TrakInfo],
  frags : Array[Frag],
  trex : Array[TrexEntry],
  mdats : Array[(Int64, Int64)],
  scan_complete~ : Bool = false,
) -> Array[Track] {
  let out : Array[Track] = []
  for t in traks {
    // 分片归属是否可用于这条轨的 VideoSampling（mp4_timing1）：轨号在 trak 列表里重复 → trun 的 track_ID 对不上唯一轨；
    // 顶层遍历没走完（预算 / 盒数上限 / 坏盒 / 截断）→ 后面的分片没扫到，不报全轨总数
    let mut same = 0
    for u in traks {
      if u.id == t.id {
        same = same + 1
      }
    }
    // 这条轨是不是分片轨（mvex 里有它的 trex；mp4_timing2）：是 → 初段 stts 只是全片的一部分，
    // 分片没扫到 / 没读全时全轨三项缺证；不是（无 trex）→ 不受分片扫描状态影响（无关完整轨不误杀）
    let mut frag_track = false
    for (tid, _, _) in trex {
      if tid == t.id {
        frag_track = true
      }
    }
    out.push(
      iso_make_track(
        t,
        frags,
        trex,
        mdats,
        frag_ok=scan_complete && same == 1,
        scan_complete~,
        frag_track~,
      ),
    )
  }
  out
}

///|
/// 解析一个 moof（`origin` 是 data[start] 的文件绝对偏移）：每个 traf 给一条 Frag——
/// trun 的 sample_count、显式逐样本时长（前 512 条留作常见间隔，全部已解析条目求和）、
/// tfhd 的 default_sample_duration（显式零与缺省分开记），以及载荷事实：首样本绝对偏移（tfhd base_data_offset 优先，否则 default-base-is-moof
/// 用 moof 盒起点；再加 trun 的 data_offset）与逐样本尺寸之和。装不下的条目不解析，
/// 载荷按不完整记（sizes_complete 为假）。

///|
/// 一个 trun 的有界汇总（段内逐个记，最后合成一条 Frag）：声明条数 / 已解析条数 / 是否带逐样本时长 / 已解析时长和 /
/// 尺寸来源（0 逐样本且全部解析；1 tfhd 默认 × 声明条数；2 算不出）/ 尺寸和 / 是否带 data_offset 及其值
priv struct IsoTrunRun {
  // trun 声明的 sample_count（u32 原值，0..2^32−1，不窄成 Int32）
  count : Int64
  // 实际解析的条目数（盒体装不下全部条目时少于 count；回退默认时长只按它乘，防超量）
  parsed : Int64
  has_dur : Bool
  dur_total : Int64
  size_kind : Int32
  size_total : Int64
  has_off : Bool
  data_offset : Int64
}

///|
/// 一个 tfhd 段（同一 tfhd 之后、下一 tfhd 之前的全部 trun）合成一条 Frag：count / parsed 是各 trun 之和（Int64 累加）；
/// 时长按来源各算各的：带逐样本时长的 trun 求显式和、不带的按回退默认（tfhd → trex）乘自己的已解析条数（mp4frag3：混着也求和，不再一律 0）；
/// 任一条 trun 声明多于已解析（缺证）→ durs_full 假（已解析前缀不冒充完整时长）；
/// 载荷尺寸要每个 trun 都算得出才完整；首样本偏移：首 trun 带 data_offset 按 base + 偏移、不带就按 base 本身起（mp4frag3），后段不替首段。
/// 没有任何条目（count 全 0）→ None。
fn iso_frag_from_runs(
  track_id : Int32,
  runs : Array[IsoTrunRun],
  deltas : Array[Int32],
  base : Int64,
  base_bad : Bool,
  base_is_moof : Bool,
  moof_start : Int64,
  tfhd_default : Int64,
  tfhd_dur_bad : Bool,
  tfdt~ : Int64 = -1L,
  ct_present~ : Bool = false,
  mfhd~ : Int64 = -1L,
  span_bad~ : Bool = false,
) -> Frag? {
  let int64_max = 9223372036854775807L
  let int32_max = 2147483647L
  let mut count = 0L
  let mut parsed = 0L
  let mut dur_truns = 0
  let mut nodur_truns = 0
  let mut fallback_parsed = 0L
  let mut explicit_total = 0L
  let mut size_total = 0L
  let mut sizes_ok = runs.length() > 0
  let ranges : Array[(Int64, Int64)] = []
  // 基准：显式 base 合法就用它；置了 bit0 却非法 / 截断（base_bad）不回退 moof；否则 default-base-is-moof 用 moof 起点
  let b = if base >= 0L {
    base
  } else if base_bad {
    -1L
  } else if base_is_moof {
    moof_start
  } else {
    -1L
  }
  // 逐 trun 证载荷区间：带 data_offset 的按 base + 偏移起（先核剩余）；不带的：首 trun 按 base 起、之后的接着上一段末尾；
  // 起点 / 尺寸任一算不出 → 这段不算、全轨证明（ranges_full）记假；已证的前段范围保留（章节保护用，mp4frag4）
  let mut cur = -1L
  let mut data_start = -1L
  let mut ranges_full = true
  // 时长齐全：每条 trun 的条目都解析了（声明 count = 已解析）；缺证的已解析前缀不冒充完整时长
  let mut durs_full = true
  // 不可表示：任一 trun 的原始 sample_count 超出 Int32（> 2147483647）——不是空表，整条 traf 记不齐
  //（首 / 中 / 尾都一样），不能忽略它后报剩余表的部分值
  let mut unrep = false
  // 带逐样本时长（trun flags bit8）的 trun 发生截断（声明多于已解析）：显式时长表只是半截，不拿它算众数帧率；
  // 有完整显式 trun 时众数含已解析条目（众数由 iso_frag_delta 从全部已解析条目统计，截断的半截表也贡献其已解析部分）
  let mut dur_trunc_any = false
  let mut dur_complete_any = false
  for i, r in runs {
    if r.count > int32_max {
      unrep = true
    }
    if r.count == 0L {
      // 合法零样本 trun（count 0，没有条目字节）：不贡献时长、不需要默认时长 / 尺寸来源、不清掉前面的表
      continue
    }
    if r.parsed != r.count {
      durs_full = false
      if r.has_dur {
        dur_trunc_any = true
      }
    } else if r.has_dur && r.parsed > 0L {
      dur_complete_any = true
    }
    if count <= int64_max - r.count {
      count = count + r.count
    } else {
      count = int64_max
    }
    if parsed <= int64_max - r.parsed {
      parsed = parsed + r.parsed
    } else {
      parsed = int64_max
    }
    if r.parsed > 0L {
      if r.has_dur {
        dur_truns = dur_truns + 1
        if explicit_total >= 0L && explicit_total <= int64_max - r.dur_total {
          explicit_total = explicit_total + r.dur_total
        } else {
          explicit_total = -1L
        }
      } else {
        nodur_truns = nodur_truns + 1
        if fallback_parsed <= int64_max - r.parsed {
          fallback_parsed = fallback_parsed + r.parsed
        } else {
          fallback_parsed = int64_max
        }
      }
    }
    let size_ok = r.size_kind != 2 && r.size_total >= 0L
    if size_ok {
      if size_total <= int64_max - r.size_total {
        size_total = size_total + r.size_total
      } else {
        sizes_ok = false
      }
    } else {
      sizes_ok = false
    }
    if size_ok && r.size_total > 0L {
      let start = if r.has_off {
        if b >= 0L &&
          b <= int64_max - (if r.data_offset > 0L { r.data_offset } else { 0L }) {
          let at = b + r.data_offset
          if at >= 0L {
            at
          } else {
            -1L
          }
        } else {
          -1L
        }
      } else if cur >= 0L {
        cur
      } else if i == 0 {
        // 首 trun 不带 data_offset：按基址本身起（规范：不带 data_offset 的 trun 紧接前一段数据，首段则从 base 起）
        b
      } else {
        // 前面断过链（有段起点 / 尺寸算不出）：无偏移段接不上，不从基址重启（mp4frag4）
        -1L
      }
      if start >= 0L && start <= int64_max - r.size_total {
        let end = start + r.size_total
        // 首样本偏移只认第 0 段：后段定位成功也不冒充首段
        if i == 0 {
          data_start = start
        }
        ranges.push((start, end))
        cur = end
      } else {
        // 这段起点算不出：后面的「接着上一段」接不上（cur 置回 -1）；已证的前段范围保留给章节保护，
        // 全轨码率证明另记 ranges_full 假（mp4frag4：不再 clear）
        ranges_full = false
        cur = -1L
      }
    } else if !size_ok {
      // 尺寸算不出的段：同样只断链、不清已证范围
      ranges_full = false
      cur = -1L
    }
  }
  // 声明条数总和超出 Int32（累计越界）或含不可表示表：条数 / 载荷 / 时长事实照按 Int64 原值记（白盒 iso_frag_total 纯净求和，
  // mp4frag2 L10 / mp4frag3 L10、L12）；是否「齐全」由 iso_frag_durations_complete 按 durs_trunc 统一判（公开 probe 的轨时长门禁）。
  // 多条 trun 的载荷事实仍按 mp4frag2 / mp4frag4 逐 trun 可证区间算，不因 trun 条数判不完整
  let over32 = count > int32_max
  // 帧率退路的门槛：含不可表示表 / 声明总和越界 → 显式众数与默认值都不拿半截当帧间隔
  let dur_trunc = unrep || over32
  // 显式时长表残缺：有带时长的 trun 截断、且没有任何一条时长 trun 完整 → 帧率退路禁用显式众数，只许回退 tfhd / trex 默认时长
  let explicit_dur_trunc = dur_trunc_any && !dur_complete_any
  // 去留：声明条数 > 0 才保留，不再由最后一张表决定——全是零样本的 traf 不保留（不贡献、不算缺）；
  // 含不可表示表的 traf 即使声明和为 0 也保留（以不齐让整轨留空，坏表不能伪装成空表）
  if count <= 0L && !unrep {
    return None
  }
  // Int32 视图：超过就饱和在 Int32 最大值（不回绕）；真实条数在 count64 / parsed64，对外不拿饱和值冒充。
  // 不可表示 / 累计越界只把时长记不齐（durs_full 假、durs_trunc 真）：时长 / 帧率 / 依赖时长的码率留空；
  // 条数与载荷事实（count64 / parsed64 / size_total / ranges）照常按 Int64 原值记，不丢已证事实
  let count32 = if count > int32_max { int32_max } else { count }
  let parsed32 = if parsed > count32 { count32 } else { parsed }
  Some({
    id: track_id,
    count: count32.to_int(),
    parsed: parsed32.to_int(),
    count64: count,
    // 段数组在下一个 tfhd 会被清空复用：这里留一份副本
    deltas: deltas.copy(),
    // 有任一 trun 带逐样本时长且显式和没溢出
    has_explicit: dur_truns > 0 && explicit_total >= 0L,
    durs_mixed: dur_truns > 0 && nodur_truns > 0,
    durs_full,
    explicit_total: if explicit_total < 0L {
      0L
    } else {
      explicit_total
    },
    tfhd_default,
    tfhd_dur_bad,
    size_total,
    // sizes_complete 只说「每段尺寸都算得出」；每段起点是否都算得出看 ranges_full（算码率时要它）
    sizes_complete: sizes_ok,
    data_start,
    // 已解析条数的 Int64 原值（对外 parsed 饱和在 Int32；回退默认时长按它乘）
    parsed64: parsed,
    // 不带逐样本时长的 trun 的已解析条数之和（混合时长按来源求和用）
    dur_fallback_parsed: fallback_parsed,
    ranges,
    ranges_full,
    // 含不可表示表 / 声明总和越界：显式众数与默认值都不拿半截当帧间隔
    durs_trunc: dur_trunc,
    // 带逐样本时长的 trun 截断：帧率退路禁用显式众数，只许回退 tfhd / trex 默认时长
    explicit_dur_trunc,
    tfdt,
    ct_present,
    mfhd,
    moof_idx: -1L,
    span_bad,
  })
}

///|
/// 解析 moof：返回 (分片, 各分片 tfhd 显式写的 sample_description_index 原值 (track_id, 原值)——只在 tfhd 带了 bit1 时记；0 = 显式写 0，非法，
/// 以及「tfhd 可读但段内 trun 不可用（盒体不足 8 字节 / 声明越过 traf 头都读不满）」的 track_id——mp4_timing3，这条轨的分片集不齐)。
fn iso_parse_moof(
  data : Bytes,
  start : Int32,
  end : Int32,
  moof_start~ : Int64,
) -> (Array[Frag], Array[(Int32, Int32)], Array[Int32], Bool) {
  let out : Array[Frag] = []
  let descs : Array[(Int32, Int32)] = []
  let bads : Array[Int32] = []
  // mfhd sequence_number（frag_duration3：呈现跨度推导要核 1..N 连续）：-1 无 / -2 坏；只在 mfhd 排在 traf 之前时才带进 Frag。
  // 一个 moof 里 mfhd 不恰一个（缺 / 多个）→ 坏；traf 结构不完整（没 tfhd / 子盒头读不满）→ bads 追加 0 作哨兵（moof 分支据此盖 moof_struct_bad）
  let mut mfhd_seq : Int64 = -1L
  // frag_duration4：moof 层结构坏（子盒头读不满 / 子盒声明越过 moof 尾 / 末尾不足 8 字节的残字节）→ 收尾追加哨兵 0；只给跨度推导用
  let mut moof_bad = false
  let mut mfhd_count = 0
  let mut pos = start
  while pos + 8 <= end {
    match iso_box_range(data, pos) {
      None => {
        moof_bad = true
        break
      }
      Some((bs, be)) => {
        let typ = iso_fourcc(data, pos + 4)
        // frag_duration4：子盒声明长过 moof 剩余（被 iso_box_span 裁到父尾）→ 结构坏，不悄悄按裁过的算
        match iso_box_header(data, pos, length=end.to_int64()) {
          Some((_h, sz)) => if sz > (end - pos).to_int64() { moof_bad = true }
          None => ()
        }
        if typ == "mfhd" {
          // 体不足 8（ver/flags + sequence_number）或声明越过 moof 尾 → 坏；只记原值，不猜
          mfhd_count = mfhd_count + 1
          if be <= end && be - bs >= 8 {
            // frag_duration4：mfhd 版本非 0 → 坏（版本 1 的序号字段宽度未定义，不猜）；
            // frag_duration5：flags 非零 → 坏（只认 ver 0 / flags 0 的裸 sequence_number）
            if iso_byte(data, bs) == 0 && iso_uint(data, bs + 1, 3) == 0L {
              mfhd_seq = iso_uint(data, bs + 4, 4)
            } else {
              mfhd_seq = -2L
            }
          } else {
            mfhd_seq = -2L
          }
        }
        if typ == "traf" {
          // 每个 tfhd 开一段：段内 trun 只用这个 tfhd 的默认值 / 基准；tfhd 之前的 trun 归不了轨（不借后面的头）；
          // 下一个 tfhd 到来时先把上一段收成一条 Frag（各归各的轨，前轨的默认值 / 基准不串给后轨）
          let mut seg_on = false
          // frag_duration3：traf 结构核——tfhd / tfdt 各恰一个、子盒头读不满即坏；不完整 → bads 追加 0 哨兵（不悄悄跳过）
          let mut tfdt_count = 0
          let mut tfhd_count = 0
          let mut traf_bad = false
          // frag_duration5：tfhd / trun 字段级畸形（版本、未知 flags 位、声明字段装不下）→ 呈现跨度留空；旧读取照旧
          let mut span_bad = false
          // frag_duration3：traf 进入前已产出的分片数，结束时核这个 traf 自己有没有产出有效 run
          let frags_before = out.length()
          let mut track_id = 0
          // 段里有 trun 盒头都读不满（体不足 8 字节 / 声明越过 traf 边界；mp4_timing3）：这段对这条轨不可数
          let mut seg_trun_bad = false
          let runs : Array[IsoTrunRun] = []
          let deltas : Array[Int32] = []
          let mut tfhd_default : Int64 = -1L
          // 本段 tfdt 的 baseMediaDecodeTime（-1 无 / -2 坏）与「有 trun 置了合成时间偏移位」：只给呈现跨度推导用（mp4_frag_span）
          let mut tfdt_v : Int64 = -1L
          let mut ct_present = false
          let mut tfhd_dur_bad = false
          let mut tfhd_size = -1
          let mut tfhd_desc = -1
          let mut base : Int64 = -1L
          let mut base_bad = false
          let mut base_is_moof = false
          let mut p2 = bs
          while p2 + 8 <= be {
            match iso_box_range(data, p2) {
              None => {
                // frag_duration3：traf 子盒头读不满 → 结构坏（哨兵 0），不悄悄跳过
                traf_bad = true
                break
              }
              Some((bs2, be2)) => {
                let t2 = iso_fourcc(data, p2 + 4)
                // 子盒一律以 traf 尾为界：声明伸到父外的部分不读（tfhd / trun 的可选字段都不能跨父取）；
                // tfhd 自己的声明尾仍由 be2 限定（显式位置位却装不进自己的盒 → 该字段记坏 / 缺省）
                let be2c = if be2 > be { be } else { be2 }
                // frag_duration4：子盒声明长过 traf 剩余（被 iso_box_span 裁到数据尾 / 父尾）→ 结构坏，不悄悄按裁过的算
                if be2 > be {
                  traf_bad = true
                }
                // length 是 data 坐标系的总长（这里 = traf 尾），声明长过 traf 剩余 → 结构坏
                match iso_box_header(data, p2, length=be.to_int64()) {
                  Some((_h2, sz2)) =>
                    if sz2 > (be - p2).to_int64() {
                      traf_bad = true
                    }
                  None => ()
                }
                let be64 = be2c.to_int64()
                if t2 == "tfhd" {
                  tfhd_count = tfhd_count + 1
                  // 先把上一段收成一条 Frag（段内 trun 只认上一段的 tfhd）
                  if seg_on {
                    match
                      iso_frag_from_runs(
                        track_id,
                        runs,
                        deltas,
                        base,
                        base_bad,
                        base_is_moof,
                        moof_start,
                        tfhd_default,
                        tfhd_dur_bad,
                        tfdt=tfdt_v,
                        ct_present~,
                        mfhd=mfhd_seq,
                        span_bad~,
                      ) {
                      Some(f) => out.push(f)
                      None => ()
                    }
                  }
                  // 上一段有读不满的 trun → 这条轨的分片集不齐（mp4_timing3）
                  if seg_trun_bad && seg_on {
                    bads.push(track_id)
                  }
                  seg_trun_bad = false
                  runs.clear()
                  deltas.clear()
                  // 坏 tfhd（体不足 8 字节：ver/flags + track_id 都装不下，或本体伸到父外）→ 前段在此切断、不开新段：
                  // 其后的 trun 归不了轨（不借前轨的头）
                  if bs2.to_int64() + 8 > be64 {
                    seg_on = false
                    track_id = 0
                  } else {
                    seg_on = true
                    // tfhd：ver/flags@bs2+0（低 24 位 flags），track_id@bs2+4；可选字段按
                    // flags 顺序排：bit0 base_data_offset(8)、bit1 描述索引(4)、bit3 默认时长(4)、
                    // bit4 默认尺寸(4)、bit5 默认标志(4)；bit17（0x020000）= default-base-is-moof。
                    // 装不下的字段按缺省记；默认时长例外：bit3 置位却装不下记坏（未知、不回退 trex），
                    // 值按 u32 原值存 Int64（mp4frag4，#35）。
                    let tflags = iso_uint(data, bs2 + 1, 3).to_int()
                    track_id = iso_uint(data, bs2 + 4, 4).to_int()
                    // frag_duration5：呈现跨度的保守门槛——版本须 0；flags 只认 bit0 base_data_offset / bit1 描述索引 /
                    // bit3 默认时长 / bit4 默认尺寸 / bit5 默认标志 / bit17 default-base-is-moof，其余位（含 bit2、
                    // bit16 duration-is-empty——它本身就不给时长来源）一律留空。只记坏标记，不改下面的旧读取与缺省
                    if iso_byte(data, bs2) != 0 || (tflags & 0x02003B) != tflags {
                      span_bad = true
                    }
                    // 新段所有默认值 / 基准从缺省起：不继承前一个 tfhd 的任何值（显式描述索引、默认时长、默认尺寸、基址都一样）
                    tfhd_desc = -1
                    tfhd_default = -1L
                    tfhd_dur_bad = false
                    tfhd_size = -1
                    base = -1L
                    base_bad = false
                    base_is_moof = false
                    // bit17 = default-base-is-moof：没显式 base 时首样本基准是 moof 盒起点
                    base_is_moof = iso_bit(tflags, 17)
                    let mut q = bs2 + 8
                    if iso_bit(tflags, 0) {
                      // 显式 base：字段被截 / 高位置位（读成负）都算非法 → 不回退 default-base-is-moof
                      if q.to_int64() + 8 <= be64 {
                        let b = iso_uint(data, q, 8)
                        if b >= 0L {
                          base = b
                        } else {
                          base_bad = true
                        }
                      } else {
                        base_bad = true
                        // frag_duration5：声明了 base_data_offset 却装不下 → 布局不能完整解释
                        span_bad = true
                      }
                      q = q + 8
                    }
                    if iso_bit(tflags, 1) {
                      // sample_description_index：显式位置位了，字段却没在 traf 里装下（截断 / 越过 traf）→ 记 0（已证坏）；
                      // 读得到时超 Int32 也记 0
                      if q.to_int64() + 4 <= be64 {
                        let di = iso_uint(data, q, 4)
                        tfhd_desc = if di <= 2147483647 {
                          di.to_int()
                        } else {
                          0
                        }
                      } else {
                        tfhd_desc = 0
                        // frag_duration5：声明了描述索引却装不下 → 布局不能完整解释
                        span_bad = true
                      }
                      q = q + 4
                    }
                    if iso_bit(tflags, 3) {
                      // bit3 置位：字段装得下就按 u32 原值存 Int64（高位不当负数）；
                      // 装不下（0–3 字节）记坏：值未知，不回退 trex、不借邻盒字节（mp4frag4，#35）
                      if q.to_int64() + 4 <= be64 {
                        tfhd_default = iso_uint(data, q, 4)
                      } else {
                        tfhd_dur_bad = true
                      }
                      q = q + 4
                    }
                    if iso_bit(tflags, 4) {
                      if q.to_int64() + 4 <= be64 {
                        let sz = iso_uint(data, q, 4)
                        tfhd_size = if sz <= 2147483647 {
                          sz.to_int()
                        } else {
                          -1
                        }
                      } else {
                        // frag_duration5：声明了默认尺寸却装不下 → 布局不能完整解释（旧读取仍按缺省 -1 记）
                        span_bad = true
                      }
                      q = q + 4
                    }
                    // bit5 默认标志：旧读取不用它；frag_duration5 只按声明核它装不装得下（最后一个可选字段）
                    if iso_bit(tflags, 5) {
                      if q.to_int64() + 4 > be64 {
                        span_bad = true
                      }
                      q = q + 4
                    }
                    // 显式描述索引按这个头自己的 track_id 立刻记（同一 traf 多个 tfhd 各归各的轨；
                    // 没有完整 trun、分片不进 frags 也要记：显式指错是已证事实）
                    if track_id > 0 && tfhd_desc >= 0 {
                      descs.push((track_id, tfhd_desc))
                    }
                  }
                } else if t2 == "tfdt" {
                  tfdt_count = tfdt_count + 1
                  // tfdt（frag_duration3）：version 0 → u32、1 → u64，体分别须 ≥ 8 / ≥ 12 且不越过 traf 尾；其它版本 / 截断 → 坏（-2），不猜
                  let ver = iso_byte(data, bs2)
                  if ver == 1 {
                    tfdt_v = if bs2.to_int64() + 12 <= be64 {
                      iso_uint(data, bs2 + 4, 8)
                    } else {
                      -2L
                    }
                  } else if ver == 0 {
                    tfdt_v = if bs2.to_int64() + 8 <= be64 {
                      iso_uint(data, bs2 + 4, 4)
                    } else {
                      -2L
                    }
                  } else {
                    tfdt_v = -2L
                  }
                  // 一个 traf 里 tfdt 不恰一个 → 坏（多出的那个不猜是哪个）
                  if tfdt_count != 1 {
                    tfdt_v = -2L
                  }
                } else if t2 == "trun" && bs2.to_int64() + 8 <= be64 {
                  // trun：ver/flags@bs2+0，sample_count@bs2+4，可选 data_offset(i32，bit0)、
                  // first_sample_flags(bit2)，条目从其后起，每条按 bit8 时长、bit9 尺寸、
                  // bit10 标志、bit11 合成时间偏移排列。
                  // 只在某个 tfhd 的段内记（归到那个头的轨）；tfhd 之前的 trun 归不了轨，不记、不借后面的头。
                  let flags = iso_uint(data, bs2 + 1, 3).to_int()
                  // frag_duration5：呈现跨度的保守门槛——trun 版本只认 0 / 1（v1 只改合成偏移的解释，而合成偏移本来就不给）；
                  // flags 只认 bit0 data_offset / bit2 first_sample_flags / bit8 时长 / bit9 尺寸 / bit10 标志 / bit11 合成时间偏移，
                  // 其余位（含 bit12）一律留空。只记坏标记，不改下面的旧读取
                  let trun_ver = iso_byte(data, bs2)
                  if (trun_ver != 0 && trun_ver != 1) ||
                    (flags & 0x000F05) != flags {
                    span_bad = true
                  }
                  // bit11 = 每样本带合成时间偏移：呈现跨度推导不解析 ct，置了位就保守留空（mp4_frag_span）
                  if iso_bit(flags, 11) {
                    ct_present = true
                  }
                  // sample_count：u32 原值（0..2^32−1）留在 Int64，不窄成 Int32（负数当 0 是 mp4frag3 前的老口径）
                  let count : Int64 = iso_uint(data, bs2 + 4, 4)
                  let mut p3 = bs2 + 8
                  let mut data_offset : Int64 = 0L
                  let mut has_data_offset = false
                  // 可选头（data_offset / first_sample_flags）置了位却装不下 → 这个 trun 坏：不按「空行已解析」算，条目全不算
                  let mut head_bad = false
                  if iso_bit(flags, 0) {
                    if p3.to_int64() + 4 <= be64 {
                      let dv = iso_uint(data, p3, 4)
                      data_offset = if dv >= 2147483648L {
                        dv - 4294967296L
                      } else {
                        dv
                      }
                      has_data_offset = true
                    } else {
                      head_bad = true
                    }
                    p3 = p3 + 4
                  }
                  if iso_bit(flags, 2) {
                    if p3.to_int64() + 4 > be64 {
                      head_bad = true
                    }
                    p3 = p3 + 4
                  }
                  let has_dur = iso_bit(flags, 8)
                  let has_size = iso_bit(flags, 9)
                  let mut stride = 0
                  if has_dur {
                    stride = stride + 4
                  }
                  if has_size {
                    stride = stride + 4
                  }
                  if iso_bit(flags, 10) {
                    stride = stride + 4
                  }
                  if iso_bit(flags, 11) {
                    stride = stride + 4
                  }
                  let dur_off = 0
                  let size_off = if has_dur { 4 } else { 0 }
                  // 时长全部累加（Int64 先比再加）；deltas 只存前 512 个（限读量，众数已具代表性）。
                  let mut dur_total = 0L
                  let mut size_sum = 0L
                  let mut i = 0L
                  while i < count &&
                        stride > 0 &&
                        p3.to_int64() + stride.to_int64() <= be64 {
                    if has_dur {
                      let d = iso_uint(data, p3 + dur_off, 4)
                      if d <= 4294967295L &&
                        dur_total <= 9223372036854775807L - d {
                        dur_total = dur_total + d
                      } else {
                        dur_total = -1L
                      }
                      if deltas.length() < 512 {
                        deltas.push(d.to_int())
                      }
                    }
                    if has_size {
                      let sz = iso_uint(data, p3 + size_off, 4)
                      if sz <= 4294967295L &&
                        size_sum >= 0L &&
                        size_sum <= 9223372036854775807L - sz {
                        size_sum = size_sum + sz
                      } else {
                        size_sum = -1L
                      }
                    }
                    p3 = p3 + stride
                    i = i + 1
                  }
                  // 条目行宽 0（一个字段都没带）：count 条空行不用读、全部算已解析（回退默认按它乘）；
                  // count 是 u32 原值（mp4frag3：不窄成 Int32、超 Int32 不当 0）；可选头被截（head_bad）→ 条目一条都不算已解析
                  let parsed = if head_bad {
                    0L
                  } else if count > 0L && stride == 0 {
                    count
                  } else {
                    i
                  }
                  let has_dur = has_dur && !head_bad
                  // 载荷：trun 带尺寸要全部条目都解析了才算（逐样本和）；不带尺寸时用 tfhd 默认尺寸 × 声明条数（≤ 2^31 × 2^32 不溢出）；两者都没有按未知记。
                  let size_kind = if count == 0L {
                    0
                  } else if head_bad {
                    2
                  } else if has_size {
                    if i == count && size_sum >= 0L {
                      0
                    } else {
                      2
                    }
                  } else if tfhd_size >= 0 {
                    1
                  } else {
                    2
                  }
                  let size_total = if count == 0L {
                    0L
                  } else if size_kind == 0 {
                    size_sum
                  } else if size_kind == 1 {
                    tfhd_size.to_int64() * count
                  } else {
                    0L
                  }
                  if seg_on {
                    runs.push({
                      count,
                      parsed,
                      has_dur,
                      dur_total: if dur_total < 0L {
                        0L
                      } else {
                        dur_total
                      },
                      size_kind,
                      size_total,
                      has_off: has_data_offset && !head_bad,
                      data_offset,
                    })
                  }
                } else if t2 == "trun" {
                  // trun 盒体不足 8 字节（ver/flags + sample_count 都装不下，含声明越过 traf 边界只剩不到 8 字节）：
                  // 这个 trun 不可数 → 这条轨的分片集不齐（mp4_timing3）
                  seg_trun_bad = true
                }
                p2 = be2c
              }
            }
          }
          // frag_duration4：traf 末尾不足 8 字节的残字节（循环条件静默退出）→ 结构坏，不悄悄跳过
          if p2 != be {
            traf_bad = true
          }
          // traf 尾：把最后一段收成一条 Frag（段内 trun 逐个有界汇总，不再按「最后一个 trun」算）
          if seg_on {
            match
              iso_frag_from_runs(
                track_id,
                runs,
                deltas,
                base,
                base_bad,
                base_is_moof,
                moof_start,
                tfhd_default,
                tfhd_dur_bad,
                tfdt=tfdt_v,
                ct_present~,
                mfhd=mfhd_seq,
                span_bad~,
              ) {
              Some(f) => out.push(f)
              None => ()
            }
            // 最后一段有读不满的 trun → 这条轨的分片集不齐（mp4_timing3）
            if seg_trun_bad {
              bads.push(track_id)
            }
          }
          // frag_duration3：每个 traf 结束都核完整性（在 if seg_on 之外，短 tfhd / 无有效段也要登记）——
          // 没 tfhd / tfhd 读不出轨号 / 子盒头读不满 / tfhd 不恰一个 / tfdt 不恰一个 / 有合法 tfhd+tfdt 却没产出任何有效 run
          // → 哨兵 0；moof 分支据此盖 moof_struct_bad 并把哨兵滤掉，不传给旧的轨坏表（frag_bad_ids / frag_trun_bad 不受影响）
          let produced = out.length() > frags_before
          if !seg_on ||
            track_id <= 0 ||
            traf_bad ||
            tfhd_count != 1 ||
            tfdt_count != 1 ||
            !produced {
            bads.push(0)
          }
        }
        pos = be
      }
    }
  }
  // frag_duration4：moof 末尾不足 8 字节的残字节（循环条件静默退出）或上面任一结构坏 → 哨兵 0（moof 分支据此盖 moof_struct_bad，不进旧轨坏表）
  if pos != end {
    moof_bad = true
  }
  if moof_bad {
    bads.push(0)
  }
  // frag_duration3：moof 里 mfhd 不恰一个（缺 / 多个）→ 这个 moof 全部 Frag 的 mfhd 记坏（呈现跨度推导据此留空）
  if mfhd_count != 1 {
    for f in out {
      f.mfhd = -2L
    }
  }
  // 第四项：moof 层结构坏（子盒头读不满 / 子盒声明越过 moof 尾 / 末尾残字节）——与「某条 traf 没产出分片」分开，
  // 给 iso_mark_lost_frags 判「坏 moof 里整段缺席的轨」（全零样本 traf 不产出不算结构坏）
  (out, descs, bads, moof_bad)
}

///|
/// 顶层遍历累积的布局（私有）：容器时长、各轨事实、分片、mdat 载荷区间（文件绝对坐标）。
/// 同步（整段缓冲在内存）与异步（按需读窗口）两条路径都往这里累积，
/// 最后统一组装成 Track。
priv struct IsoLayout {
  mut duration : Duration?
  traks : Array[TrakInfo]
  frags : Array[Frag]
  mdats : Array[(Int64, Int64)]
  // moov 里 mvex/trex 的逐轨 (track_ID, 描述索引, 默认采样时长)（分片时长兜底 + 分片轨的描述选择）
  trex : Array[TrexEntry]
  // 分片在 moov 之前时攒下的 tfhd 显式描述索引（非 1）所属的 track_id，moov 到了再落到对应轨
  frag_descs : Array[Int32]
  // 分片在 moov 之前时攒下的「tfhd 可读但 trun 不可用」的 track_id，moov 到了再盖到对应轨（mp4_timing3）
  frag_bad_ids : Array[Int32]
  mut moov_seen : Bool
  // 顶层盒遍历是否走到了文件尾（mp4_timing1）：预算耗尽 / 盒数上限 / 坏盒 / 盒头读不满 / 截断都会提前停，
  // 后面的分片没扫到——此时不报分片轨的全轨样本总数（默认 false，由 probe_walk 走完才置 true）
  mut top_scan_complete : Bool
  /// 确切 EOF（frag_duration3，呈现跨度推导专用）：游标恰走到文件尾（pos == size，不把尾余 1–7 字节算扫完）且没有任何盒声明越过文件尾
  ///（比较用 sz > size − pos，不做 pos + sz 防溢出）。旧字段 top_scan_complete 的语义与行为一字不动
  mut top_exact_eof : Bool
  /// 分片呈现跨度推导专用（frag_duration3）：moof 盒在文件里的序号计数（盖到每条 Frag.moof_idx，给真实 moof 边界）；
  /// moof_struct_bad：任一 moof 里有结构不完整的 traf（哨兵 0）/ 读不满子盒——空段坏段不许悄悄跳过
  mut moof_count : Int64
  mut moof_struct_bad : Bool
  // 有任一 moof 的盒体没有读全（窗口裁切 / 预算耗尽 / 底层短读；mp4_timing2）：窗外 / 没读的那截里可能有任何
  // 分片轨的 traf → iso_top_box 在 moof 分支当场盖、moov 在后时在 moov 分支补盖到每条轨的 frag_unread；与 top_scan_complete 独立
  //（moof 是最后一盒时游标仍能走到尾）
  mut moof_unread : Bool
  // 顶层见过 moof 盒（mp4_timing3；盖到每条轨的 moof_seen，moov 在后时补盖）
  mut moof_seen : Bool
  // moov 盒体没有读全（16 MiB 窗口裁切 / 底层短读；mp4_timing3；盖到每条轨的 init_unread）
  mut moov_unread : Bool
  // 结构坏的 moof（子盒头读不满 / 子盒声明越过 moof 尾 / 残尾）：(moof 序号, 本 moof 里能定位到的轨 id)。
  // 遍历完后把「别的 moof 有分片、这个坏 moof 里却整段缺席」的轨全部分片记不齐（iso_mark_lost_frags）——
  // 前一条 traf 盒声明短了几字节时后面整条 traf 会被吞掉、不可定位，该轨的分片和只是半截，不靠扫描猜盒头去找
  bad_moofs : Array[(Int64, Array[Int32])]
  // moov 顶层的影片级文本标签（iTunes 风格 meta/ilst 与 QuickTime 传统 udta 文本，见 mp4_tags.mbt）
  tags : Array[Tag]
  // 首个 moov 与首个 mdat 盒的起始偏移（文件绝对坐标，含盒头；-1 = 没见到）：流式布局按两者先后判（mp4_facts.mbt）
  mut moov_start : Int64
  mut mdat_start : Int64
  // mvhd 的 creation_time / modification_time 原值（1904 纪元秒；-1 = 没读到 / 没写）
  mut mvhd_created : Int64
  mut mvhd_modified : Int64
}

///|
fn iso_layout_default() -> IsoLayout {
  {
    duration: None,
    traks: [],
    frags: [],
    mdats: [],
    trex: [],
    frag_descs: [],
    frag_bad_ids: [],
    moov_seen: false,
    top_scan_complete: false,
    top_exact_eof: false,
    moof_count: 0,
    moof_struct_bad: false,
    moof_unread: false,
    moof_seen: false,
    moov_unread: false,
    bad_moofs: [],
    tags: [],
    moov_start: -1L,
    mdat_start: -1L,
    mvhd_created: -1L,
    mvhd_modified: -1L,
  }
}

///|
/// 结构坏的 moof 里若有轨在别的 moof 有分片、在这个 moof 却整段缺席（典型：前一条 traf 盒声明短了几字节，
/// 剩下几字节被当成一个盒头把后面的 traf 整个吞掉、不可定位），该轨的分片和就只是半截——不靠扫描猜盒头去找，
/// 直接把该轨全部分片记成不齐（parsed 记 −1、时长 / 载荷 / 区间事实全空），让轨级时长 / 播放时长 / 帧率 / 轨码率 /
/// 总码率留空；能定位到的轨（在本 moof 有分片）不受影响。遍历完（所有 moof 的分片都到齐）后调一次。
fn iso_mark_lost_frags(layout : IsoLayout) -> Unit {
  if layout.bad_moofs.length() == 0 {
    return
  }
  for i in 0..<layout.frags.length() {
    let f = layout.frags[i]
    if f.parsed < 0 {
      continue
    }
    let mut lost = false
    for (k, present) in layout.bad_moofs {
      if f.moof_idx == k {
        continue
      }
      if !present.contains(f.id) {
        lost = true
      }
    }
    if lost {
      layout.frags[i] = {
        ..f,
        parsed: -1,
        parsed64: -1L,
        durs_full: false,
        sizes_complete: false,
        ranges_full: false,
        data_start: -1L,
        ranges: [],
        durs_trunc: true,
      }
    }
  }
}

///|
/// 有 moof 盒体没读全 → 盖到已解析的每条轨（mp4_timing2）：分片轨（有 trex）或已见分片的轨据此把全轨三项判缺证；
/// 无 trex 的轨不受影响。moov 在前时在 moof 分支当场盖，moof 在前时在 moov 分支补盖
fn iso_stamp_frag_unread(layout : IsoLayout) -> Unit {
  if layout.moof_unread {
    for t in layout.traks {
      t.info.frag_unread = true
    }
  }
}

///|
/// 把 layout 上到此为止的状态盖到已解析的每条轨（只在一次性事件时调用：首个 moof / 首个没读全的 moof / moov 解析），每条轨只过一遍：
/// moof_seen / moov_unread 直接盖；坏 trun 轨号用去重集合 frag_bad_ids 做一次成员查询（兼顾 moof 在 moov 前与重复 ID；mp4_timing3）
fn iso_stamp_track_flags(layout : IsoLayout) -> Unit {
  iso_stamp_frag_unread(layout)
  let bads = layout.frag_bad_ids
  let has_bad = bads.length() > 0
  for t in layout.traks {
    if layout.moof_seen {
      t.info.moof_seen = true
    }
    if layout.moov_unread {
      t.info.init_unread = true
    }
    if has_bad && bads.contains(t.id) {
      t.info.frag_trun_bad = true
    }
  }
}

///|
/// 把本 moof 的坏 trun 轨号并进去重集合；只有新出现的轨号才扫一遍已解析的轨——
/// 每个新轨号只扫一次，同轨多个坏片 / 多片重复同一 ID 不再逐片遍历全部轨（mp4_timing3）；moov 在后时只攒不扫
fn iso_add_frag_bad(layout : IsoLayout, bads : Array[Int32]) -> Unit {
  let fresh : Array[Int32] = []
  for tid in bads {
    if !layout.frag_bad_ids.contains(tid) {
      layout.frag_bad_ids.push(tid)
      fresh.push(tid)
    }
  }
  if fresh.length() > 0 && layout.moov_seen {
    for t in layout.traks {
      if fresh.contains(t.id) {
        t.info.frag_trun_bad = true
      }
    }
  }
}

///|
/// tmcd 首样本门控：除 mdat 载荷核验外的条件都满足，且 4 字节完整落在某个 mdat 载荷内。
fn iso_tmcd_readable(t : TrakInfo, mdats : Array[(Int64, Int64)]) -> Bool {
  t.info.tmcd_gates_ok && iso_in_mdat_payload(t.info.chunk0, 4, mdats)
}

///|
/// 处理一个顶层盒（范围是文件绝对坐标，Int64）：moov/moof 要把盒体字节作为 `body`
/// 传入（下标 0 对应 bs；比声明短时按截断解析）；其它盒给 None。
/// mdat 只记载荷区间，不读内容；moov 只认第一个。同步/异步两条路径共用。
fn iso_top_box(
  layout : IsoLayout,
  typ : String,
  bs : Int64,
  be : Int64,
  body : Bytes?,
  box_start~ : Int64,
) -> Unit {
  if typ == "moov" {
    if !layout.moov_seen {
      layout.moov_seen = true
      layout.moov_start = box_start
      match body {
        Some(b) => {
          // moov 盒体没读全（16 MiB 窗口裁切 / 底层短读）：没读到的那截里可能有 mvex/trex（mp4_timing3）
          if b.length().to_int64() < be - bs {
            layout.moov_unread = true
          }
          let (dur, traks, trex) = iso_parse_moov_infos(b, 0, b.length())
          layout.duration = dur
          // mvhd 的创建 / 修改时间原值（mp4_facts.mbt；moov 没读全时按已读部分取，取不到留 -1）
          let (mc, mm) = iso_parse_mvhd_dates(b, 0, b.length())
          layout.mvhd_created = mc
          layout.mvhd_modified = mm
          // 影片级文本标签：只认 moov 顶层 udta / meta（trak 内的不算）
          iso_parse_moov_tags(b, 0, b.length(), layout.tags)
          for t in traks {
            layout.traks.push(t)
          }
          for x in trex {
            layout.trex.push(x)
          }
          // 分片轨的描述选择：每条轨记自己 trex 的 default_sample_description_index（没给 = 0）；分片在 moov 之前时攒下的
          // tfhd 显式描述索引（非 1）现在落到对应轨
          for t in layout.traks {
            t.info.trex_desc = iso_trex_desc(trex, t.id)
          }
          // 分片在 moov 之前时攒下的 tfhd 显式描述索引（非 1）现在落到对应轨（一次建索引，不逐条重扫）
          iso_mark_frag_descs(layout.traks, layout.frag_descs)
          layout.frag_descs.clear()
          // 分片在 moov 之前时攒下的状态（moof 没读全 / 见过 moof / 坏 trun 轨号去重集合）与 moov 自己没读全 → 一次过盖到各轨
          //（moov 在前的情形在 moof 分支当场盖；mp4_timing2 / mp4_timing3）。集合不清：留作后面 moof 的去重记忆
          iso_stamp_track_flags(layout)
        }
        None => ()
      }
    }
  } else if typ == "moof" {
    // 只在首个 moof（盖 moof_seen）/ 首个没读全的 moof（盖 frag_unread）时扫一遍已解析的轨，其余 moof 不扫
    let first_moof = !layout.moof_seen
    if first_moof {
      layout.moof_seen = true
      iso_stamp_track_flags(layout)
    }
    match body {
      Some(b) => {
        // 盒体没读全（声明体长 > 实得：窗口裁切 / 预算耗尽 / 底层短读）→ 记一笔：没读到的那截里可能有任何分片轨的 traf（mp4_timing2）
        let mut unread_now = false
        if b.length().to_int64() < be - bs && !layout.moof_unread {
          layout.moof_unread = true
          unread_now = true
        }
        // 盒体缓冲下标 0 对应文件绝对偏移 bs；moof 盒起点用顶层遍历给的真实 pos（8 / 16 字节头都对，不再按 bs − 8 推）
        let (fs, ds, bads, moof_bad_now) = iso_parse_moof(
          b,
          0,
          b.length(),
          moof_start=box_start,
        )
        for f in fs {
          // frag_duration3：盖真实 moof 序号（0 起，按盒出现顺序）；哨兵 0 = 该 moof 里有结构不完整的 traf
          f.moof_idx = layout.moof_count
          layout.frags.push(f)
        }
        layout.moof_count = layout.moof_count + 1
        // 哨兵 0 只盖 moof_struct_bad，滤掉后再并进旧的轨坏表（frag_bad_ids / frag_trun_bad 不被污染）。
        // frag_duration4：bad 表非空（含「tfhd 可读但 trun 不可用」的轨号，如好 trun 后接坏 trun）同样盖 moof_struct_bad——跨度推导不留
        let bads_old : Array[Int32] = []
        for b in bads {
          if b == 0 {
            layout.moof_struct_bad = true
          } else {
            bads_old.push(b)
          }
        }
        if bads.length() > 0 {
          layout.moof_struct_bad = true
        }
        // moof 层结构坏（子盒头读不满 / 子盒声明越过 moof 尾 / 残尾）：记下本 moof 里能定位到的轨 id（去重），
        // 遍历完后把缺席轨的全部分片记不齐（iso_mark_lost_frags）；某条 traf 没产出分片（如全零样本）不算这种坏
        if moof_bad_now {
          let present : Array[Int32] = []
          for f in fs {
            if !present.contains(f.id) {
              present.push(f.id)
            }
          }
          layout.bad_moofs.push((layout.moof_count - 1L, present))
        }
        // tfhd 可读但 trun 不可用的轨（mp4_timing3）：并进去重集合，只有新轨号才扫一遍轨
        iso_add_frag_bad(layout, bads_old)
        if unread_now {
          iso_stamp_track_flags(layout)
        }
        // 分片 tfhd 显式写的描述索引：moov 已到就直接落到对应轨；moov 在后（分片在前）先攒着，moov 到了再落
        let bad_tids : Array[Int32] = []
        for (tid, raw) in ds {
          if raw != 1 {
            bad_tids.push(tid)
          }
        }
        if layout.moov_seen {
          iso_mark_frag_descs(layout.traks, bad_tids)
        } else {
          for tid in bad_tids {
            layout.frag_descs.push(tid)
          }
        }
      }
      None => ()
    }
  } else if typ == "mdat" {
    // 盒体区间（盒头之后到盒尾，largesize 的 16 字节头也已跳过）恰为载荷；
    // 盒尾被截断时 be 已钳到文件尾。载荷为空的 mdat 不收。
    if be > bs {
      layout.mdats.push((bs, be - bs))
    }
    // 首个 mdat 的盒起点（含盒头；流式布局按它与 moov 的先后判）。载荷为空的 mdat 也是 mdat，照记
    if layout.mdat_start < 0L {
      layout.mdat_start = box_start
    }
  }
}

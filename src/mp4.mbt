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
/// 盒范围核心（Int64）：`data` 只需含盒头（8 字节，largesize 时 16 字节），
/// `length` 是 `data` 坐标系里的总长度（整段缓冲、窗口或整个文件）。
/// 返回 (body_start, body_end)。size==1 时读 64 位 largesize——拆成高低 32 位算，
/// 不经 Int64 溢出；高 32 位置位（≥ 2^63）是非法尺寸，按坏盒返回 None：整盒不认、
/// 遍历到此停止，其后的内容（哪怕伪装成 moov/mdat）不解析、不当载荷。
/// size==0 是合法的「延伸到末尾」，与上面分开处理；声明长度超出 `length` 时截到末尾（截断）。
/// 坏盒（剩余不足 8 字节、头字节没给全、largesize 非法、或 body 长度为负）返回 None。
fn iso_box_span(data : Bytes, at : Int32, length~ : Int64) -> (Int64, Int64)? {
  let at64 = at.to_int64()
  if at64 + 8 > length || at + 8 > data.length() {
    return None
  }
  let size_field = iso_uint(data, at, 4)
  let mut header : Int64 = 8
  let mut size : Int64 = size_field
  if size_field == 1 {
    if at64 + 16 > length || at + 16 > data.length() {
      return None
    }
    let hi = iso_uint(data, at + 8, 4)
    let lo = iso_uint(data, at + 12, 4)
    header = 16
    if hi >= 2147483648L {
      return None
    }
    size = hi * 4294967296L + lo
  }
  if size_field == 0 {
    return Some((at64 + header, length))
  }
  if size < header {
    return None
  }
  // 先比剩余长度再相加，避免溢出；范围核实后才允许调用方窄化
  let avail = length - at64
  let end = if size > avail { length } else { at64 + size }
  Some((at64 + header, end))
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
}

// ---------- 编解码器命名 ----------

///|
fn iso_video_codec(fourcc : String) -> String? {
  match fourcc {
    "avc1" | "avc3" => Some("h264")
    "hev1" | "hvc1" => Some("hevc")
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
    "sowt" | "twos" | "in24" | "in32" | "alaw" | "ulaw" => true
    _ => false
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
  // stsc 采样-块映射表不可信（空表、首块号不为 1、每块采样数为 0 等）：
  // 索引不可信时 tmcd 首样本帧号不报，防坏索引读出伪时间码。
  mut stsc_broken : Bool
  // tmcd 条目在 stsd 中的序号（1 起）；0 表示没找到 tmcd 条目。
  mut tmcd_desc : Int32
  // stsc 首条目的 sample_description_index；0 表示无 stsc 或表不可信。
  // 首样本帧号要求它与 tmcd_desc 一致，否则索引指向的不是所用条目，留空。
  mut stsc_desc : Int32
  // tmcd 首样本帧号除 mdat 载荷门控外的全部条件都满足（条目解析成功、样本数 >0、
  // stsc 可信且描述索引指向 tmcd 条目、样本尺寸为 4、偏移非 0）。
  // 真正的 4 字节读取由外层在收齐 mdat 区间后按需做（解析器不碰 I/O）。
  mut tmcd_gates_ok : Bool
  // stbl 样本索引（算轨码率用）；没有 stbl 或四件不齐为 None
  mut index : StblIndex?
  // 分片声明条数事实（只给时间码轨 frame_count 的采样数退路用，与分片 Frag 的去留无关）：
  // 本轨各 traf 各 trun 原始 sample_count 之和（Int64；一旦超过 Int32 上限就不再累加、保持超限），
  // 以及「任一 trun 原始值 ≥ 2^31」标记——两者任一成立整轨条数不可表示。
  mut frag_sum : Int64
  mut frag_sum_bad : Bool
}

///|
/// 分片采样信息（私有）：轨 id、采样数、采样时长列表（每个 trun 最多 512 个，限读量）、
/// 该 trun 全部采样时长之和（逐样本时长之和，或 trun 缺时长时 tfhd 默认 × 条目数；
/// total 为 0 表示这个 trun 没有任何可用的时长来源）。
priv struct Frag {
  id : Int32
  // 最后一条 trun 的 sample_count（原口径：整条 traf 按它决定去留，时长 / 码率 / 间隔路径只见保留下来的片；
  // 时间码轨的声明条数另走 MdiaInfo.frag_sum 事实，不从这里取）
  count : Int32
  // 实际解析的条目数（盒体装不下全部条目时少于 count；回退默认时长只按它乘，防超量）
  parsed : Int32
  // 前 512 条显式逐样本时长（限读量，众数已具代表性）
  deltas : Array[Int32]
  // trun 记了逐样本时长：explicit_total 是全部已解析条目之和
  has_explicit : Bool
  explicit_total : Int64
  // tfhd 的 default_sample_duration：-1 表示没带；≥0 是显式值（0 也是显式零）
  tfhd_default : Int32
  // 载荷：trun 逐样本尺寸之和（sizes_complete 为真才是全部条目）、tfhd 默认尺寸、
  // 首样本绝对偏移（data_start < 0 表示算不出：缺 data_offset 基准或条目没解析全）
  size_total : Int64
  sizes_complete : Bool
  data_start : Int64
}

///|
fn iso_trex_default(trex : Array[(Int32, Int32)], id : Int32) -> Int32 {
  for (tid, d) in trex {
    if tid == id {
      return d
    }
  }
  0
}

///|
/// 一条轨全部分片的采样时长之和（tick）：trun 显式优先，其次 tfhd 默认，最后 trex 默认
/// （逐轨 id 取，不跨轨）；都没有就是 0（调用方按「不齐全」处理，不报假时长）。
fn iso_frag_total(
  frags : Array[Frag],
  id : Int32,
  trex_default : Int32,
) -> Int64 {
  let mut total = 0L
  for f in frags {
    if f.id == id {
      total = total + iso_frag_total_of(f, trex_default)
    }
  }
  total
}

///|
/// 单个分片的采样时长之和（tick）：回退默认时长只乘实际解析的条目数。
fn iso_frag_total_of(f : Frag, trex_default : Int32) -> Int64 {
  if f.has_explicit {
    f.explicit_total
  } else if f.tfhd_default >= 0 {
    // tfhd 显式给了默认时长（含显式零）：显式值优先，零就是零，不再往 trex 找
    f.tfhd_default.to_int64() * f.parsed.to_int64()
  } else if trex_default > 0 {
    trex_default.to_int64() * f.parsed.to_int64()
  } else {
    0L
  }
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
    frame_count: 0,
    tmcd_seen: false,
    tmcd_flags: 0,
    tmcd_ts: 0,
    tmcd_frame_dur: 0,
    tmcd_start: -1,
    chunk0: 0,
    first_sample_size: 0,
    chunk0_co64: 0,
    stsc_broken: false,
    tmcd_desc: 0,
    stsc_desc: 0,
    tmcd_gates_ok: false,
    index: None,
    frag_sum: 0L,
    frag_sum_bad: false,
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
      Some((bs, be)) => {
        let typ = iso_fourcc(data, pos + 4)
        if typ == "mdhd" {
          let ver = iso_byte(data, bs)
          if ver == 1 {
            info.timescale = iso_uint(data, bs + 20, 4).to_int()
            info.duration = iso_uint(data, bs + 24, 8)
            info.language = iso_language(iso_uint(data, bs + 32, 2).to_int())
          } else {
            info.timescale = iso_uint(data, bs + 12, 4).to_int()
            info.duration = iso_uint(data, bs + 16, 4)
            info.language = iso_language(iso_uint(data, bs + 20, 2).to_int())
          }
        } else if typ == "hdlr" {
          info.handler = iso_fourcc(data, bs + 8)
        } else if typ == "minf" {
          let mut p2 = bs
          while p2 + 8 <= be {
            match iso_box_range(data, p2) {
              None => break
              Some((bs2, be2)) => {
                let t2 = iso_fourcc(data, p2 + 4)
                if t2 == "stbl" {
                  info = iso_parse_stbl(data, bs2, be2, info)
                  info.index = iso_parse_stbl_index(data, bs2, be2)
                }
                p2 = be2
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
    !info.stsc_broken &&
    info.tmcd_desc > 0 &&
    info.stsc_desc == info.tmcd_desc &&
    info.first_sample_size == 4 &&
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
      None => break
      Some((bs, be)) => {
        let typ = iso_fourcc(data, pos + 4)
        if typ == "stsd" {
          // full box：ver/flags@bs+0，entry_count@bs+4，首条目盒从 bs+8 起
          let count = iso_uint(data, bs + 4, 4).to_int()
          if count > 0 && bs + 16 <= be {
            let entry = bs + 8
            info.codec_id = iso_fourcc(data, entry + 4)
            // 视觉条目宽高在条目盒起始 +32/+34；音频条目（size+format 之后）
            // 声道 +24、采样尺寸 +26、采样率 +32（16.16 定点，高 16 位是 Hz）。
            // 两组都读，组装时按 handler 取。字段读取不得越过 stsd 盒尾：
            // 声道/采样尺寸需盒体含到 entry+28，宽高/采样率需含到 entry+36；
            // 盒体不够就不读，免得把下一盒的字节当成本条目的字段。
            if entry.to_int64() + 28 <= be.to_int64() {
              info.channels = iso_uint(data, entry + 24, 2).to_int()
              info.sample_size = iso_uint(data, entry + 26, 2).to_int()
            }
            if entry.to_int64() + 36 <= be.to_int64() {
              info.width = iso_uint(data, entry + 32, 2).to_int()
              info.height = iso_uint(data, entry + 34, 2).to_int()
              info.sample_rate = (iso_uint(data, entry + 32, 4) / 65536).to_int()
            }
            // 逐条目走 stsd 找 tmcd 条目（记 1 起的序号，供 stsc 描述索引比对）。
            // 盒体 ≥25 字节才含完整时间码字段（标志位/TimeScale/FrameDuration）；
            // 条目尺寸必须落在父盒内；尺寸字段装不下、为 0、越界的都不猜，走停。
            let mut ep = entry
            let mut eidx = 0
            while eidx < count && ep + 8 <= be {
              eidx = eidx + 1
              let esize_field = iso_uint(data, ep, 4)
              let mut esize = esize_field
              if esize_field == 1 {
                // largesize：条目盒头 16 字节，装不下就走停
                if ep + 16 > be {
                  break
                }
                esize = iso_uint(data, ep + 8, 8)
              }
              if esize_field == 0 || esize < 8 || esize > 2147483647 {
                break
              }
              if iso_fourcc(data, ep + 4) == "tmcd" &&
                esize >= 33 &&
                ep.to_int64() + esize <= be.to_int64() {
                info.tmcd_seen = true
                info.tmcd_desc = eidx
                // +20 时间码标志位（bit0 = 丢帧；29.97 丢帧真实样本实测在此）、
                // +24 TimeScale、+28 FrameDuration。
                info.tmcd_flags = iso_uint(data, ep + 20, 4)
                let ts = iso_uint(data, ep + 24, 4)
                info.tmcd_ts = if ts > 0 && ts <= 2147483647 {
                  ts.to_int()
                } else {
                  0
                }
                let fd = iso_uint(data, ep + 28, 4)
                info.tmcd_frame_dur = if fd > 0 && fd <= 2147483647 {
                  fd.to_int()
                } else {
                  0
                }
                break
              }
              // 条目跨出父盒尾：走不下去，停
              if ep.to_int64() + esize > be.to_int64() {
                break
              }
              ep = ep + esize.to_int()
            }
          }
        } else if typ == "stts" && bs.to_int64() + 16 <= be.to_int64() {
          // full box：ver/flags@bs+0，entry_count@bs+4；首条目 sample_count@bs+8、delta@bs+12。
          // 盒体装不下首条目时整盒不读，免得拿下一盒的字节当时长表。
          let count = iso_uint(data, bs + 4, 4).to_int()
          if count > 0 {
            info.common_delta = iso_uint(data, bs + 12, 4).to_int()
          }
        } else if typ == "stsz" && bs.to_int64() + 12 <= be.to_int64() {
          // full box：ver/flags@bs+0，sample_size@bs+4，sample_count@bs+8；
          // sample_size 为 0 时逐样本尺寸表从 bs+12 起。首样本尺寸用于判断
          // tmcd 首样本是否为 4 字节帧号。盒体不足 12 字节时连表头都装不下，不读。
          info.frame_count = iso_uint(data, bs + 8, 4).to_int()
          let uniform = iso_uint(data, bs + 4, 4)
          if uniform > 0 {
            info.first_sample_size = if uniform <= 2147483647 {
              uniform.to_int()
            } else {
              0
            }
          } else if info.frame_count > 0 && bs + 16 <= be {
            let s1 = iso_uint(data, bs + 12, 4)
            info.first_sample_size = if s1 > 0 && s1 <= 2147483647 {
              s1.to_int()
            } else {
              0
            }
          }
        } else if typ == "stsc" {
          // 采样-块映射表：full box ver/flags@bs+0，entry_count@bs+4；首条目
          // first_chunk@bs+8、samples_per_chunk@bs+12、sample_description_index@bs+16。
          // 表必须从块 1 开始（first_chunk 不等于 1 即不可信，块 1 之前没有条目，
          // 索引指向不明）、每块至少一个采样、描述索引有效；违反任何一条索引就
          // 不可信，tmcd 首样本帧号不报。空表、装不下首条目同样记坏。
          let count = iso_uint(data, bs + 4, 4)
          if count == 0 || bs.to_int64() + 20 > be.to_int64() {
            info.stsc_broken = true
          } else {
            let first_chunk = iso_uint(data, bs + 8, 4)
            let per_chunk = iso_uint(data, bs + 12, 4)
            let desc = iso_uint(data, bs + 16, 4)
            if first_chunk != 1 || per_chunk < 1 || desc < 1 {
              info.stsc_broken = true
            } else if desc <= 2147483647 {
              // 表可信：记描述索引，首样本帧号要求它指向所用 tmcd 条目
              info.stsc_desc = desc.to_int()
            }
          }
        } else if typ == "stco" || typ == "co64" {
          // 块偏移表：full box ver/flags@bs+0，entry_count@bs+4，条目从 bs+8 起。
          // stco 版本 0 条目 4 字节、版本 1 条目 8 字节；co64 条目固定 8 字节。
          // 只取首块偏移（读 tmcd 首样本用）。entry_count 为 0 时 bs+8 已是
          // 下一盒的开头，不能读——否则把下一盒的尺寸字节当偏移，读出伪时间码
          // 起始帧；盒体装不下首条目时同样不读。偏移按需读、Int64 正数都收
          // （co64 高位偏移可达 2GiB 以上；符号位置位读成负数的不收）。
          // stco 优先；缺失或坏表时回退 co64（循环后处理）。
          let ver = iso_byte(data, bs)
          let width = if typ == "co64" { 8 } else if ver == 1 { 8 } else { 4 }
          let ver_ok = if typ == "co64" {
            ver == 0
          } else {
            ver == 0 || ver == 1
          }
          let count = iso_uint(data, bs + 4, 4)
          if ver_ok &&
            count > 0 &&
            bs.to_int64() + 8 + width.to_int64() <= be.to_int64() {
            let off = iso_uint(data, bs + 8, width)
            if off >= 0 {
              if typ == "stco" {
                info.chunk0 = off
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
/// 把一条 traf 的声明条数事实挂到对应轨上（时间码轨 frame_count 退路专用；与分片 Frag 的去留无关）。
/// 只在首个 moov 之前寄存：moov 只认第一个，之后出现的轨 id 若不在 moov 里就永远匹配不上，直接放弃。
fn iso_attach_frag_count(
  layout : IsoLayout,
  id : Int32,
  sum : Int64,
  bad : Bool,
) -> Unit {
  for t in layout.traks {
    if t.id == id {
      iso_add_frag_count(t, sum, bad)
      return
    }
  }
  if !layout.moov_seen {
    layout.frag_counts_pending.push((id, sum, bad))
  }
}

///|
/// 累加到轨上：任一 traf 不可表示就标坏；和一旦超过 Int32 上限就不再累加、保持超限
fn iso_add_frag_count(t : TrakInfo, sum : Int64, bad : Bool) -> Unit {
  if bad {
    t.info.frag_sum_bad = true
  }
  if t.info.frag_sum <= 2147483647L {
    t.info.frag_sum = t.info.frag_sum + sum
  }
}

///|
/// 一条轨的分片时长是否齐全：有分片且每个分片都能算出 > 0 的时长之和
/// （显式、tfhd 默认或 trex 默认任一来源）。任一分片算不出，求和就不完整，
/// 不能当整轨时长用。
fn iso_frag_durations_complete(
  frags : Array[Frag],
  id : Int32,
  trex_default : Int32,
) -> Bool {
  let mut any = false
  for f in frags {
    if f.id == id {
      any = true
      if iso_frag_total_of(f, trex_default) <= 0 {
        return false
      }
    }
  }
  any
}

///|
/// 分片轨的常见采样间隔（tick）：没有显式逐样本时长时，用首个分片的回退默认时长
/// （tfhd → trex）；都没有返回 0。
fn iso_frag_default(
  frags : Array[Frag],
  id : Int32,
  trex_default : Int32,
) -> Int32 {
  for f in frags {
    if f.id == id {
      if f.tfhd_default >= 0 {
        return f.tfhd_default
      }
      return trex_default
    }
  }
  0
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
}

///|
/// 样本索引的样本数上限：超过的文件只为算码率展开全部尺寸会占太多内存，按算不出记。
let iso_index_sample_cap : Int64 = 1_000_000L

///|
/// 单独再扫一遍 stbl，把 stsz / stsc / stco（或 co64）四件读成样本索引。
fn iso_parse_stbl_index(data : Bytes, start : Int32, end : Int32) -> StblIndex? {
  let sizes : Array[Int32] = []
  let stsc : Array[(Int64, Int64)] = []
  let chunks : Array[Int64] = []
  let mut sample_count = -1L
  let mut uniform : Int64 = -1L
  let mut stsz_at = -1
  let mut stsz_end = -1
  let mut stsz_ok = false
  let mut stsc_ok = false
  let mut stco_ok = false
  let mut pos = start
  while pos + 8 <= end {
    match iso_box_range(data, pos) {
      None => break
      Some((bs, be)) => {
        let typ = iso_fourcc(data, pos + 4)
        let bs64 = bs.to_int64()
        let be64 = be.to_int64()
        if typ == "stsz" && bs64 + 12 <= be64 {
          // full box：ver/flags@bs，sample_size@bs+4，sample_count@bs+8；sample_size 为 0 时
          // 逐样本尺寸表从 bs+12 起，每条 4 字节，必须全部装得下。
          let ver = iso_byte(data, bs)
          uniform = iso_uint(data, bs + 4, 4)
          sample_count = iso_uint(data, bs + 8, 4)
          stsz_at = bs
          stsz_end = be
          stsz_ok = ver == 0 &&
            sample_count >= 0 &&
            sample_count <= iso_index_sample_cap &&
            (uniform > 0 || bs64 + 12 + sample_count * 4L <= be64)
        } else if typ == "stsc" && bs64 + 8 <= be64 {
          // full box：entry_count@bs+4，条目 (first_chunk, samples_per_chunk, desc) 各 4 字节
          let ver = iso_byte(data, bs)
          let count = iso_uint(data, bs + 4, 4)
          if ver == 0 &&
            count >= 0 &&
            count <= 65536 &&
            bs64 + 8 + count * 12L <= be64 {
            let mut i = 0L
            while i < count {
              let first = iso_uint(data, bs + 8 + (i * 12L).to_int(), 4)
              let per = iso_uint(data, bs + 12 + (i * 12L).to_int(), 4)
              if per <= 0 || per > 2147483647L {
                break
              }
              stsc.push((first, per))
              i = i + 1
            }
            stsc_ok = stsc.length().to_int64() == count && count > 0
          }
        } else if typ == "stco" || typ == "co64" {
          // 块偏移表：entry_count@bs+4；stco v0 每条 4 字节、v1 每条 8 字节，co64 固定 8 字节
          let ver = iso_byte(data, bs)
          let width : Int64 = if typ == "co64" {
            8L
          } else if ver == 1 {
            8L
          } else if ver == 0 {
            4L
          } else {
            -1L
          }
          let count = iso_uint(data, bs + 4, 4)
          if width > 0 &&
            count >= 0 &&
            count <= iso_index_sample_cap &&
            bs64 + 8 + count * width <= be64 {
            let mut i = 0L
            while i < count {
              let off = iso_uint(
                data,
                bs + 8 + (i * width).to_int(),
                width.to_int(),
              )
              if off < 0L {
                break
              }
              chunks.push(off)
              i = i + 1
            }
            stco_ok = chunks.length().to_int64() == count && count > 0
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
  Some({ ok: true, sample_count, sizes, chunks, per_chunk, })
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
/// 分片轨的完整样本载荷字节数：每个分片 [data_start, data_start+size_total) 要整个落在
/// mdat 载荷里、分片之间不重叠、尺寸与偏移都齐全；任一条不满足就 None。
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
    if !f.sizes_complete || f.data_start < 0L || f.size_total < 0L {
      return None
    }
    if !iso_in_mdat_payload(f.data_start, f.size_total, mdats) {
      return None
    }
    ranges.push((f.data_start, f.data_start + f.size_total))
    total = total + f.size_total
    if total < 0L {
      return None
    }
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
  let bytes = match iso_stbl_payload(index, mdats) {
    Some(b) => Some(b)
    None => iso_frag_payload(frags, id, mdats)
  }
  match bytes {
    None => None
    Some(b) => iso_bitrate_of(b, duration)
  }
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
/// 总平均码率：文件实际字节 × 8 ÷ 有效总秒数。有效总秒数取容器时长；分片文件容器时长
/// 为空时，取各轨源时长里最长的那条（各轨都有时长才用）；都没有就 None。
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
            // 谁更长：交叉相乘比较（都为正）
            if d.units * cur.timescale > cur.units * d.timescale {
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
/// (segment_duration, media_time)，media_time 有符号（-1 = 空编辑）。版本不认、
/// 条目数装不下、盒体截断都记坏（present 为真、ok 为假）。
fn iso_parse_elst(
  data : Bytes,
  start : Int32,
  end : Int32,
) -> (Bool, Bool, Array[(Int64, Int64)]) {
  let entries : Array[(Int64, Int64)] = []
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
          // full box：ver/flags@bs2，entry_count@bs2+4；v0 条目 12 字节（段长 u32、media i32、rate），
          // v1 条目 20 字节（段长 u64、media i64、rate）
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
            bs2.to_int64() + 8 + count * width <= be2.to_int64() {
            let mut i = 0L
            while i < count {
              let at = bs2 + 8 + (i * width).to_int()
              if ver == 1 {
                // v1：段长无符号 64 位，media_time 有符号 64 位（读出来就是补码）
                let seg = iso_uint(data, at, 8)
                let media = iso_uint(data, at + 8, 8)
                entries.push((seg, media))
              } else {
                let seg = iso_uint(data, at, 4)
                let mt = iso_uint(data, at + 4, 4)
                let media = if mt >= 2147483648L {
                  mt - 4294967296L
                } else {
                  mt
                }
                entries.push((seg, media))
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
  trex : Array[(Int32, Int32)],
  mdats : Array[(Int64, Int64)],
) -> Track {
  let id = t.id
  let identity = t.identity
  let info = t.info
  let track_id = id.to_int()
  let codec_id = iso_opt_str(info.codec_id)
  let language = iso_language_opt(info)
  // 这条轨的 trex 默认采样时长（逐轨 id 取，0 = 没给或显式零）
  let trex_default = iso_trex_default(trex, id)
  let duration = iso_track_duration(
    info,
    iso_frag_total(frags, id, trex_default),
    iso_frag_durations_complete(frags, id, trex_default),
  )
  // 播放时间线总长：无编辑表 = 源时长；有效 elst = 各段 segment_duration 之和；坏 = None
  let playback_duration = iso_playback_duration(
    t.elst_present,
    t.elst_ok,
    t.elst,
    t.movie_timescale,
    duration,
  )
  // 轨码率：完整样本载荷 × 8 ÷ 源时长（索引/分片与 mdat 载荷边界核不过就 None）
  let bitrate = iso_track_bitrate(info.index, frags, id, mdats, duration)
  match info.handler {
    "vide" => {
      let delta = if info.common_delta > 0 {
        info.common_delta
      } else {
        let d = iso_frag_delta(frags, id)
        if d > 0 {
          d
        } else {
          iso_frag_default(frags, id, trex_default)
        }
      }
      Track::Video({
        id: track_id,
        codec: iso_video_codec(info.codec_id),
        codec_id,
        title: None,
        language,
        duration,
        playback_duration,
        bitrate,
        width: info.width.to_int(),
        height: info.height.to_int(),
        frame_rate: if info.timescale > 0 && delta > 0 {
          Rational::make(num=info.timescale.to_int64(), den=delta.to_int64())
        } else {
          None
        },
        bit_depth: None,
        chroma_subsampling: None,
        color: None,
        rotation: if identity {
          Some(0)
        } else {
          None
        },
        interlaced: None,
      })
    }
    "soun" =>
      Track::Audio({
        id: track_id,
        codec: iso_audio_codec(info.codec_id),
        codec_id,
        title: None,
        language,
        duration,
        playback_duration,
        bitrate,
        channels: if info.channels > 0 {
          Some(info.channels.to_int())
        } else {
          None
        },
        sample_rate: if info.sample_rate > 0 {
          Some(info.sample_rate.to_int())
        } else {
          None
        },
        bit_depth: if iso_is_pcm(info.codec_id) &&
          info.sample_size >= 8 &&
          info.sample_size <= 32 {
          Some(info.sample_size.to_int())
        } else {
          None
        },
      })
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
      // 采样数退路：stsz 条数 + 分片声明条数事实（MdiaInfo.frag_sum / frag_sum_bad，解析时按轨挂好，与
      // 分片 Frag 的去留无关）。stsz 原值 ≥ 2^31（Int32 视图为负）、任一 traf 有 trun 原始值 ≥ 2^31、
      // 或相加超过 Int32 上限 → 整轨不可表示（None），不回绕、不截断成负数、不报剩余小数值。
      let samples : Int64? = if info.frame_count < 0 ||
        info.frag_sum_bad ||
        info.frag_sum > 2147483647L - info.frame_count.to_int64() {
        None
      } else {
        Some(info.frame_count.to_int64() + info.frag_sum)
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
      })
    }
    h =>
      if h == "text" || h == "subt" || h == "sbtl" {
        Track::Subtitle({
          id: track_id,
          codec: None,
          codec_id,
          title: None,
          language,
          duration,
          playback_duration,
          bitrate,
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
  // edts/elst：(present, ok, entries)；movie_timescale 由 moov 层回填
  elst_present : Bool
  elst_ok : Bool
  elst : Array[(Int64, Int64)]
  mut movie_timescale : Int32
}

///|
fn iso_parse_trak_info(data : Bytes, start : Int32, end : Int32) -> TrakInfo {
  let mut track_id : Int32 = 0
  let mut identity = true
  let mut info = iso_default_mdia()
  let mut elst_present = false
  let mut elst_ok = false
  let elst : Array[(Int64, Int64)] = []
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
          // track_id：v0 在 bs+12，v1 在 bs+20；矩阵：v0 在 bs+40，v1 在 bs+52
          if track_id == 0 {
            let id_at = if ver == 1 { bs + 20 } else { bs + 12 }
            track_id = iso_uint(data, id_at, 4).to_int()
          }
          let mat_at = if ver == 1 { bs + 52 } else { bs + 40 }
          identity = iso_matrix_identity(data, mat_at)
        } else if typ == "mdia" {
          info = iso_parse_mdia(data, bs, be)
        }
        pos = be
      }
    }
  }
  {
    id: track_id,
    identity,
    info,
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
) -> (Duration?, Array[TrakInfo], Array[(Int32, Int32)]) {
  let mut timescale : Int32 = 0
  let mut duration : Int64 = 0
  let traks : Array[TrakInfo] = []
  // mvex 里的 trex：(track_id, default_sample_duration)，逐轨给分片时长兜底
  let trex : Array[(Int32, Int32)] = []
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
          traks.push(iso_parse_trak_info(data, bs, be))
        } else if typ == "mvex" {
          // trex：ver/flags@bs，track_ID@bs+4，描述索引@bs+8，default_sample_duration@bs+12
          let mut p = bs
          while p + 8 <= be {
            match iso_box_range(data, p) {
              None => break
              Some((bs2, be2)) => {
                if iso_fourcc(data, p + 4) == "trex" &&
                  bs2.to_int64() + 16 <= be2.to_int64() {
                  let tid = iso_uint(data, bs2 + 4, 4)
                  let d = iso_uint(data, bs2 + 12, 4)
                  if tid > 0 && tid <= 2147483647 && d <= 2147483647 {
                    trex.push((tid.to_int(), d.to_int()))
                  }
                }
                p = be2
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
  trex : Array[(Int32, Int32)],
  mdats : Array[(Int64, Int64)],
) -> Array[Track] {
  let out : Array[Track] = []
  for t in traks {
    out.push(iso_make_track(t, frags, trex, mdats))
  }
  out
}

///|
/// 解析一个 moof（`start` 是 data[start] 的盒体下标）：每个 traf 给一条 Frag——
/// trun 的 sample_count、显式逐样本时长（前 512 条留作常见间隔，全部已解析条目求和）、
/// tfhd 的 default_sample_duration（显式零与缺省分开记），以及载荷事实：首样本绝对偏移（tfhd base_data_offset 优先，否则 default-base-is-moof
/// 用 moof 盒起点；再加 trun 的 data_offset）与逐样本尺寸之和。装不下的条目不解析，
/// 载荷按不完整记（sizes_complete 为假）。
/// `moof_start` 是 moof 盒在文件里的真实起点（32 位头 8 字节 / size=1 的 16 字节扩展头都算在内），由顶层遍历传入——
/// 不按「盒体起点 − 8」反推：扩展头下会差 8 字节，default-base-is-moof 的载荷基准随之偏 8，载荷顶到 mdat 末尾时被判出界。
/// 第二个返回值是每条 traf 的声明条数事实（轨 id、各 trun 原始 sample_count 之和、任一 trun 原始值 ≥ 2^31），
/// 按原口径不保留的 traf 也记——只给时间码轨 frame_count 的退路用，与 Frag 的去留解耦。
fn iso_parse_moof(
  data : Bytes,
  start : Int32,
  end : Int32,
  moof_start~ : Int64,
) -> (Array[Frag], Array[(Int32, Int64, Bool)]) {
  let out : Array[Frag] = []
  let facts : Array[(Int32, Int64, Bool)] = []
  let mut pos = start
  while pos + 8 <= end {
    match iso_box_range(data, pos) {
      None => break
      Some((bs, be)) => {
        let typ = iso_fourcc(data, pos + 4)
        if typ == "traf" {
          let mut track_id = 0
          // 最后一条 trun 的 sample_count（原口径：整条 traf 按它决定去留）；整条 traf 的声明条数另按 Int64 累加
          let mut count = 0
          let mut count_sum = 0L
          let mut count_bad = false
          let mut parsed = 0
          let deltas : Array[Int32] = []
          let mut has_explicit = false
          let mut explicit_total = 0L
          let mut tfhd_default = -1
          let mut tfhd_size = -1
          let mut base : Int64 = -1L
          let mut base_is_moof = false
          let mut size_total = 0L
          let mut sizes_complete = false
          let mut data_start = -1L
          let mut truns = 0
          let mut p2 = bs
          while p2 + 8 <= be {
            match iso_box_range(data, p2) {
              None => break
              Some((bs2, be2)) => {
                let t2 = iso_fourcc(data, p2 + 4)
                let be64 = be2.to_int64()
                if t2 == "tfhd" && bs2.to_int64() + 8 <= be64 {
                  // tfhd：ver/flags@bs2+0（低 24 位 flags），track_id@bs2+4；可选字段按
                  // flags 顺序排：bit0 base_data_offset(8)、bit1 描述索引(4)、bit3 默认时长(4)、
                  // bit4 默认尺寸(4)、bit5 默认标志(4)；bit17（0x020000）= default-base-is-moof。
                  // 装不下的字段按缺省记（显式值超过 Int32 的也当没给）。
                  let tflags = iso_uint(data, bs2 + 1, 3).to_int()
                  track_id = iso_uint(data, bs2 + 4, 4).to_int()
                  base_is_moof = iso_bit(tflags, 17)
                  let mut q = bs2 + 8
                  if iso_bit(tflags, 0) {
                    if q.to_int64() + 8 <= be64 {
                      let b = iso_uint(data, q, 8)
                      if b >= 0L {
                        base = b
                      }
                    }
                    q = q + 8
                  }
                  if iso_bit(tflags, 1) {
                    q = q + 4
                  }
                  if iso_bit(tflags, 3) {
                    if q.to_int64() + 4 <= be64 {
                      let d = iso_uint(data, q, 4)
                      tfhd_default = if d <= 2147483647 {
                        d.to_int()
                      } else {
                        -1
                      }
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
                    }
                    q = q + 4
                  }
                } else if t2 == "trun" && bs2.to_int64() + 8 <= be64 {
                  truns = truns + 1
                  // trun：ver/flags@bs2+0，sample_count@bs2+4，可选 data_offset(i32，bit0)、
                  // first_sample_flags(bit2)，条目从其后起，每条按 bit8 时长、bit9 尺寸、
                  // bit10 标志、bit11 合成时间偏移排列。
                  let flags = iso_uint(data, bs2 + 1, 3).to_int()
                  // sample_count：Int32 视图给条目循环；原始值 ≥ 2^31 的 trun 让整条 traf 不可表示，
                  // 否则按 Int64 累加进 traf 总数（不能只记最后一个 trun）
                  let craw = iso_uint(data, bs2 + 4, 4)
                  count = craw.to_int()
                  if craw > 2147483647L {
                    count_bad = true
                  } else {
                    count_sum = count_sum + craw
                  }
                  let mut p3 = bs2 + 8
                  let mut data_offset : Int64 = 0L
                  let mut has_data_offset = false
                  if iso_bit(flags, 0) {
                    if p3.to_int64() + 4 <= be64 {
                      let dv = iso_uint(data, p3, 4)
                      data_offset = if dv >= 2147483648L {
                        dv - 4294967296L
                      } else {
                        dv
                      }
                      has_data_offset = true
                    }
                    p3 = p3 + 4
                  }
                  if iso_bit(flags, 2) {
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
                  // 时长全部累加；deltas 只存前 512 个（限读量，众数已具代表性）。
                  let mut i = 0
                  while i < count &&
                        stride > 0 &&
                        p3.to_int64() + stride.to_int64() <= be64 {
                    if has_dur {
                      let d = iso_uint(data, p3 + dur_off, 4)
                      has_explicit = true
                      explicit_total = explicit_total + d
                      if deltas.length() < 512 {
                        deltas.push(d.to_int())
                      }
                    }
                    if has_size {
                      size_total = size_total + iso_uint(data, p3 + size_off, 4)
                    }
                    p3 = p3 + stride
                    i = i + 1
                  }
                  parsed = i
                  // 载荷完整性：trun 带尺寸要全部条目都解析了才算；不带尺寸时用 tfhd
                  // 默认尺寸 × 全部条目；两者都没有按未知记。
                  if has_size {
                    sizes_complete = i == count && count > 0
                  } else if tfhd_size >= 0 {
                    size_total = tfhd_size.to_int64() * count.to_int64()
                    sizes_complete = count > 0
                  } else {
                    sizes_complete = false
                  }
                  // 首样本绝对偏移：显式 base_data_offset 优先，否则 default-base-is-moof
                  // 用 moof 盒起点；没有 data_offset 或基准不明就算不出。
                  if has_data_offset {
                    let b = if base >= 0L {
                      base
                    } else if base_is_moof {
                      moof_start
                    } else {
                      -1L
                    }
                    let at = b + data_offset
                    data_start = if b >= 0L && at >= 0L { at } else { -1L }
                  }
                }
                p2 = be2
              }
            }
          }
          // 一个 traf 里多个 trun 时载荷事实只对最后一个成立，按不完整记
          if truns > 1 {
            sizes_complete = false
          }
          // 声明条数事实按原口径不保留的 traf 也记（给时间码轨 frame_count 退路；与下面 Frag 的去留解耦）
          if track_id > 0 {
            facts.push((track_id, count_sum, count_bad))
          }
          // Frag 去留按原口径：最后一条 trun 的 sample_count（Frag.count）> 0 才保留整条 traf
          let frag : Frag = {
            id: track_id,
            count,
            parsed,
            deltas,
            has_explicit,
            explicit_total,
            tfhd_default,
            size_total,
            sizes_complete,
            data_start,
          }
          if track_id > 0 && frag.count > 0 {
            out.push(frag)
          }
        }
        pos = be
      }
    }
  }
  (out, facts)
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
  // moov 里 mvex/trex 的逐轨默认采样时长（分片时长兜底）
  trex : Array[(Int32, Int32)]
  mut moov_seen : Bool
  // moof 先于 moov 出现时寄存的分片声明条数事实（轨 id、和、坏标记），moov 建轨后再挂到轨上
  mut frag_counts_pending : Array[(Int32, Int64, Bool)]
}

///|
fn iso_layout_default() -> IsoLayout {
  {
    duration: None,
    traks: [],
    frags: [],
    mdats: [],
    trex: [],
    moov_seen: false,
    frag_counts_pending: [],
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
      match body {
        Some(b) => {
          let (dur, traks, trex) = iso_parse_moov_infos(b, 0, b.length())
          layout.duration = dur
          for t in traks {
            layout.traks.push(t)
          }
          for x in trex {
            layout.trex.push(x)
          }
        }
        None => ()
      }
      // moof 先于 moov 出现时寄存的声明条数事实：轨建好后挂上；挂不上的轨不在 moov 里，放弃。
      // 先把寄存表换空再遍历旧表——遍历中不会再往同一数组追加（moov 已认过，也不会再寄存）；
      // 首个 moov 没有盒体时同样走这里，寄存一律释放。
      let pending = layout.frag_counts_pending
      layout.frag_counts_pending = []
      for (fid, fsum, fbad) in pending {
        iso_attach_frag_count(layout, fid, fsum, fbad)
      }
    }
  } else if typ == "moof" {
    match body {
      // 盒体缓冲下标 0 对应文件绝对偏移 bs；moof 盒真实起点（含 8 / 16 字节头）由遍历方以 box_start 传入，
      // 不再按 bs − 8 反推（size=1 的 64 位扩展头下会差 8）
      Some(b) => {
        let (frags, facts) = iso_parse_moof(
          b,
          0,
          b.length(),
          moof_start=box_start,
        )
        for f in frags {
          layout.frags.push(f)
        }
        for (fid, fsum, fbad) in facts {
          iso_attach_frag_count(layout, fid, fsum, fbad)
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
  }
}

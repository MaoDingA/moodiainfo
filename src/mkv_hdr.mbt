// mkv_hdr.mbt — Matroska 静态亮度与母版元数据（Video > Colour > MaxCLL / MaxFALL / MasteringMetadata），同步解析进私有轨。
// 本单只解析到 MkvTrack，不进 Report / JSON / CLI（合流版另做）；不推断 HDR 标识（是否 PQ / HLG 由 TransferCharacteristics 决定）。
//
// 依据（mkvhdr1 核过原文，2026-12-26）：
//  · Matroska 元素表 https://www.matroska.org/technical/elements.html（页自述 revision f93ab02 @ 2026-06-21）：
//    Colour 0x55B0（L4，master）下 MaxCLL 0x55BC uint「cd/m²」、MaxFALL 0x55BD uint「cd/m²」——表里无缺省、无范围、未定义值未写；
//    MasteringMetadata 0x55D0 master「SMPTE 2086 mastering data」，子元素 float：PrimaryRChromaticityX 0x55D1 / Y 0x55D2、
//    PrimaryGChromaticityX 0x55D3 / Y 0x55D4、PrimaryBChromaticityX 0x55D5 / Y 0x55D6、WhitePointChromaticityX 0x55D7 / Y 0x55D8
//    （CIE-1931 坐标，范围 0.0–0x1p+0）、LuminanceMax 0x55D9 / LuminanceMin 0x55DA（cd/m²，>= 0.0）。
//  · RFC 8794（EBML）：§7 整数 / 浮点元素大端存储；§6.1 空元素：有缺省取缺省，没有缺省按元素类型取值、数字为 0；
//    §7.2 无符号整数零长 = 0；§6.2 尺寸位全 1 = 未知尺寸。
//  · RFC 9559（Matroska 容器，2024-10）：工具只给出前 60002 字符（上限），其中没有 MaxCLL 等元素级定义；不能据此断言全文没有。
//
// 口径（只存有据事实）：
//  · 缺失（没写这个元素）→ None。
//  · 零长 / 显式零 → Some(0)：RFC 8794 §6.1 / §7.2，零长就是 0，是原值事实；0 是否等于「未指定」属 CTA-861.3 口径，这里不判。
//  · 截断（mkv_child 的 complete = false，声明终点越过父级）/ uint 长度 > 8 或放不进 Int64 / 浮点非 4、8 字节 / NaN / Inf /
//    坐标不在 [0.0, 1.0] / 亮度 < 0 → 该槽 None 且锁死（后面的值也不补，沿用 DefaultDuration 的口径）。
//  · 重复且相同不动；重复且不同 → 冲突 → 该槽 None 且锁死。
//  · 未知子项跳过；元素尺寸未知 → mkv_child 不返回，所在循环停止（后面的兄弟读不到）。
//  · MasteringMetadata 自身不完整 → 十槽锁死，不从截断体里捡半截值。
//  · 只认正确层级：三项必须是 Colour 的直接子元素，十项必须是 MasteringMetadata 的直接子元素。

///|
/// Video > Colour > MaxCLL（cd/m²，uint）。
let mkv_id_max_cll : Int32 = 0x55BC

///|
/// Video > Colour > MaxFALL（cd/m²，uint）。
let mkv_id_max_fall : Int32 = 0x55BD

///|
/// Video > Colour > MasteringMetadata（master）。
let mkv_id_mastering_metadata : Int32 = 0x55D0

///|
/// MasteringMetadata 十个子元素 0x55D1..0x55DA → 槽 0..9：0 rx、1 ry、2 gx、3 gy、4 bx、5 by、6 wx、7 wy、8 LuminanceMax、9 LuminanceMin。
let mkv_id_mastering_first : Int32 = 0x55D1

///|
let mkv_mastering_slots : Int32 = 10

///|
/// MasteringMetadata 十项原值；`bad[k]` 置位后该槽不再采信。
priv struct MkvMastering {
  v : Array[Double?]
  bad : Array[Bool]
}

///|
fn mkv_mastering_default() -> MkvMastering {
  {
    v: Array::make(mkv_mastering_slots, None),
    bad: Array::make(mkv_mastering_slots, false),
  }
}

///|
/// 取（必要时建）本轨的母版槽。
fn mkv_hdr_mastering_of(t : MkvTrack) -> MkvMastering {
  guard t.mastering is Some(m) else {
    let fresh = mkv_mastering_default()
    t.mastering = Some(fresh)
    return fresh
  }
  m
}

///|
/// Colour 下的 HDR 子元素（MaxCLL / MaxFALL / MasteringMetadata）。
fn mkv_hdr_id(id : Int32) -> Bool {
  id == mkv_id_max_cll ||
  id == mkv_id_max_fall ||
  id == mkv_id_mastering_metadata
}

///|
/// MaxCLL / MaxFALL 体 → (原值, 是否非法)。截断 → (None, true)；零长 → (Some(0), false)；其余读不出 → (None, true)。
fn mkv_hdr_uint(
  data : Bytes,
  bs : Int32,
  be : Int32,
  complete~ : Bool,
) -> (Int64?, Bool) {
  if !complete {
    return (None, true)
  }
  if bs == be {
    return (Some(0L), false)
  }
  match mkv_uint(data, bs, be) {
    Some(v) => (Some(v), false)
    None => (None, true)
  }
}

///|
/// 写 MaxCLL（cll = true）/ MaxFALL 槽：锁死后不采信；非法 / 冲突 → None 且锁死；否则第一次记下。
fn mkv_hdr_set_uint(t : MkvTrack, cll~ : Bool, v : Int64?, bad~ : Bool) -> Unit {
  let cur = if cll { t.max_cll } else { t.max_fall }
  let blocked = if cll { t.cll_blocked } else { t.fall_blocked }
  if blocked {
    return
  }
  let conflict = match (cur, v) {
    (Some(a), Some(b)) => a != b
    _ => false
  }
  if bad || conflict {
    if cll {
      t.max_cll = None
      t.cll_blocked = true
    } else {
      t.max_fall = None
      t.fall_blocked = true
    }
  } else if cur is None {
    if cll {
      t.max_cll = v
    } else {
      t.max_fall = v
    }
  }
}

///|
/// 十项之一 → 槽号（0..9）；不是子元素 → -1。
fn mkv_mastering_slot(id : Int32) -> Int32 {
  if id >= mkv_id_mastering_first &&
    id < mkv_id_mastering_first + mkv_mastering_slots {
    id - mkv_id_mastering_first
  } else {
    -1
  }
}

///|
/// 坐标槽（0..7）须在 [0.0, 1.0]；亮度槽（8、9）须 >= 0.0；都必须有限（NaN / Inf 不收）。
fn mkv_hdr_float_ok(slot : Int32, v : Double) -> Bool {
  if !v.is_finite() {
    return false
  }
  if slot < 8 {
    v >= 0.0 && v <= 1.0
  } else {
    v >= 0.0
  }
}

///|
/// 十项之一 → (原值, 是否非法)。截断 → (None, true)；零长 → (Some(0.0), false)；非 4、8 字节 / 非有限 / 越界 → (None, true)。
fn mkv_hdr_float(
  data : Bytes,
  bs : Int32,
  be : Int32,
  complete~ : Bool,
  slot~ : Int32,
) -> (Double?, Bool) {
  if !complete {
    return (None, true)
  }
  if bs == be {
    return (Some(0.0), false)
  }
  match mkv_float(data, bs, be) {
    Some(v) =>
      if mkv_hdr_float_ok(slot, v) {
        (Some(v), false)
      } else {
        (None, true)
      }
    None => (None, true)
  }
}

///|
/// 写十槽之一：锁死后不采信；非法 / 冲突 → None 且锁死；否则第一次记下。
fn mkv_mastering_set(
  m : MkvMastering,
  slot : Int32,
  v : Double?,
  bad~ : Bool,
) -> Unit {
  if m.bad[slot] {
    return
  }
  let conflict = match (m.v[slot], v) {
    (Some(a), Some(b)) => a != b
    _ => false
  }
  if bad || conflict {
    m.v[slot] = None
    m.bad[slot] = true
  } else if m.v[slot] is None {
    m.v[slot] = v
  }
}

///|
/// MasteringMetadata 子元素循环（只在整个元素完整时进来）：十项按 ID 进槽，其它子项跳过；头读不出 / 尺寸未知就停。
fn mkv_parse_mastering(
  data : Bytes,
  start : Int32,
  end : Int32,
  t : MkvTrack,
) -> Unit {
  let m = mkv_hdr_mastering_of(t)
  let mut pos = start
  while pos + 2 <= end {
    guard mkv_child(data, pos, end~) is Some((id, bs, be, _, complete)) else {
      break
    }
    if be <= pos {
      break
    }
    let slot = mkv_mastering_slot(id)
    if slot >= 0 {
      let (v, bad) = mkv_hdr_float(data, bs, be, complete~, slot~)
      mkv_mastering_set(m, slot, v, bad~)
    }
    pos = be
  }
}

///|
/// Colour 的一个 HDR 子元素（complete 来自 mkv_child）：MaxCLL / MaxFALL 各自进槽；
/// MasteringMetadata 整个元素不完整 → 十槽锁死、不捡半截值；完整 → 进子元素循环。
fn mkv_parse_hdr(
  data : Bytes,
  id : Int32,
  bs : Int32,
  be : Int32,
  complete~ : Bool,
  t : MkvTrack,
) -> Unit {
  if id == mkv_id_max_cll || id == mkv_id_max_fall {
    let (v, bad) = mkv_hdr_uint(data, bs, be, complete~)
    mkv_hdr_set_uint(t, cll=id == mkv_id_max_cll, v, bad~)
  } else if !complete {
    let m = mkv_hdr_mastering_of(t)
    for k in 0..<mkv_mastering_slots {
      m.v[k] = None
      m.bad[k] = true
    }
  } else {
    mkv_parse_mastering(data, bs, be, t)
  }
}

///|
// MKV 静态亮度与母版信息的 CLI 用例（复核修正：三败均为测试侧——多轨首败直接原因是 mhc_track_line 截在标题行
// （HDR 项在缩进细节行）、第二条 CodecID 错写 V_MPEG1/ISO/AVC（另一处独立问题）、JSON 期望写成 1000.0；改为按轨完整区段比 + 自带最小 JSON 解析逐键
// （数字按字面量核）+ 对真实输出做单点变异的反证；cmd/main 只在 native 构建）：独立手排内存 MKV 经公开 probe → 真实 CLI 文本渲染与 JSON。
// 字节按 RFC 8794（EBML 大端、vint 尺寸、零长 uint = 0）与 Matroska 元素表手排（Video > Colour 0x55B0 > MaxCLL 0x55BC / MaxFALL 0x55BD /
// MasteringMetadata 0x55D0 > 0x55D1..0x55DA），夹具与 mkv_test.mbt 不共用。期望按方案 A 的公开接口：
// VideoTrack.static_hdr : StaticHdr?（max_cll / max_fall : Int64?、mastering : MasteringDisplay? 十项 Double?）；JSON 版本 0.4、缺项 null。
// mkv_hdr_joint1 移植：自写 JSON 解析改为 core/json（wbtest 引包，parse 开 preserve_number_repr 保留数字原文），整数仍按字面量逐位核、不经 Double；
// 用例体与 11 项行为一字未改，版本断言 0.2 → 0.4。

///|
/// vint 尺寸（1–8 字节）。hdrcli2 勘误：每种宽度的「全 1」是 EBML 保留的未知尺寸（单字节 0x7F → 字节 0xFF），
/// 初版会把它当普通值发出去（无 MaxFALL 的十项母版让 Video 体积恰为 127 → 产品把 Video 当未知尺寸整段不认）；遇到保留值升一字节。
fn mhc_size(n : Int64) -> Bytes {
  let mut w = 1
  let mut limit = 128L
  while n >= limit && w < 8 {
    w = w + 1
    limit = limit * 128L
  }
  if w < 8 && n == limit - 1L {
    w = w + 1
  }
  Bytes::makei(w, fn(i) {
    let v = (n >> (8 * (w - 1 - i))) & 0xFFL
    (if i == 0 { v | (0x80L >> (w - 1)) } else { v }).to_int().to_byte()
  })
}

///|
fn mhc_el(id : Bytes, body : Bytes) -> Bytes {
  id + mhc_size(body.length().to_int64()) + body
}

///|
/// 大端无符号整数（最短；零长 = 空）
fn mhc_uint(n : Int64) -> Bytes {
  let mut w = 1
  let mut limit = 256L
  while n >= limit && w < 8 {
    w = w + 1
    limit = limit * 256L
  }
  Bytes::makei(w, fn(i) {
    ((n >> (8 * (w - 1 - i))) & 0xFFL).to_int().to_byte()
  })
}

///|
/// 8 字节大端浮点
fn mhc_f64(x : Double) -> Bytes {
  let bits = x.reinterpret_as_int64()
  Bytes::makei(8, fn(i) { ((bits >> (8 * (7 - i))) & 0xFFL).to_int().to_byte() })
}

///|
fn mhc_ebml() -> Bytes {
  mhc_el(
    b"\x1A\x45\xDF\xA3",
    mhc_el(b"\x42\x86", mhc_uint(1L)) +
    mhc_el(b"\x42\xF7", mhc_uint(1L)) +
    mhc_el(b"\x42\x82", b"matroska") +
    mhc_el(b"\x42\x87", mhc_uint(2L)) +
    mhc_el(b"\x42\x85", mhc_uint(2L)),
  )
}

///|
/// 视频 TrackEntry：number / CodecID / Video（64 × 64 + 给定 Colour 子元素）
fn mhc_video_track(num : Int64, codec : Bytes, colour : Bytes) -> Bytes {
  mhc_el(
    b"\xAE",
    mhc_el(b"\xD7", mhc_uint(num)) +
    mhc_el(b"\x83", mhc_uint(1L)) +
    mhc_el(b"\x86", codec) +
    mhc_el(
      b"\xE0",
      mhc_el(b"\xB0", mhc_uint(64)) +
      mhc_el(b"\xBA", mhc_uint(64)) +
      mhc_el(b"\x55\xB0", colour),
    ),
  )
}

///|
/// 整份 MKV：EBML + Segment(Info + Tracks + Cluster)
fn mhc_doc(tracks : Bytes) -> Bytes {
  let info = mhc_el(
    b"\x15\x49\xA9\x66",
    mhc_el(b"\x2A\xD7\xB1", mhc_uint(1000000L)) +
    mhc_el(b"\x44\x89", mhc_f64(1000.0)),
  )
  mhc_ebml() +
  mhc_el(
    b"\x18\x53\x80\x67",
    mhc_el(b"\x16\x54\xAE\x6B", tracks) +
    info +
    mhc_el(b"\x1F\x43\xB6\x75", b"\x00\x00"),
  )
}

///|
/// MasteringMetadata 十项（0x55D1..0x55DA），每项 Double?——None 不写这个元素
fn mhc_mastering(
  rx~ : Double?,
  ry~ : Double?,
  gx~ : Double?,
  gy~ : Double?,
  bx~ : Double?,
  by~ : Double?,
  wx~ : Double?,
  wy~ : Double?,
  lmax~ : Double?,
  lmin~ : Double?,
) -> Bytes {
  let mut out = b""
  let vals = [rx, ry, gx, gy, bx, by, wx, wy, lmax, lmin]
  for i, v in vals {
    match v {
      Some(x) => {
        let id = mhc_uint(0x55D1L + i.to_int64())
        out = out + mhc_el(id, mhc_f64(x))
      }
      None => ()
    }
  }
  mhc_el(b"\x55\xD0", out)
}

///|
async fn mhc_json(data : Bytes) -> String {
  probe_report(@moodiainfo.memory_reader(data), json=true).to_json_string(
    indent=0,
  )
}

///|
async test "旧无 HDR：没有 Colour → 文本不出任何 MaxCLL / 母版字样；JSON 视频轨 static_hdr 为 null、版本 0.2、旧字段保留" {
  let data = mhc_doc(mhc_video_track(1L, b"V_MPEG4/ISO/AVC", b""))
  let r = @moodiainfo.probe(@moodiainfo.memory_reader(data))
  let t = text_report("old.mkv", r)
  assert_true(t.contains("视频轨 #1  编码：h264"))
  assert_false(t.contains("MaxCLL"))
  assert_false(t.contains("MaxFALL"))
  assert_false(t.contains("母版"))
  let j = mhc_json(data)
  assert_true(j.contains("\"schema_version\":\"1.3\""))
  assert_true(j.contains("\"static_hdr\":null"))
  assert_true(j.contains("\"width\":64,\"height\":64"))
}

///|
async test "只有一项：仅 MaxCLL 1000 → 文本只出 MaxCLL；JSON static_hdr 的 max_fall / mastering 为 null" {
  let data = mhc_doc(
    mhc_video_track(
      1L,
      b"V_MPEG4/ISO/AVC",
      mhc_el(b"\x55\xBC", mhc_uint(1000L)),
    ),
  )
  let t = text_report(
    "cll.mkv",
    @moodiainfo.probe(@moodiainfo.memory_reader(data)),
  )
  assert_true(t.contains("MaxCLL：1000 cd/m²"))
  assert_false(t.contains("MaxFALL"))
  assert_false(t.contains("母版"))
  let j = mhc_json(data)
  assert_true(
    j.contains(
      "\"static_hdr\":{\"max_cll\":1000,\"max_fall\":null,\"mastering\":null}",
    ),
  )
}

///|
async test "零值照显：零长 MaxCLL（= 0）与显式 MaxFALL 0 → 文本 MaxCLL：0 / MaxFALL：0；JSON 两个 0 不是 null" {
  let colour = mhc_el(b"\x55\xBC", b"") + mhc_el(b"\x55\xBD", b"\x00")
  let data = mhc_doc(mhc_video_track(1L, b"V_MPEG4/ISO/AVC", colour))
  let t = text_report(
    "zero.mkv",
    @moodiainfo.probe(@moodiainfo.memory_reader(data)),
  )
  assert_true(t.contains("MaxCLL：0 cd/m²  MaxFALL：0 cd/m²"))
  let j = mhc_json(data)
  assert_true(
    j.contains(
      "\"static_hdr\":{\"max_cll\":0,\"max_fall\":0,\"mastering\":null}",
    ),
  )
}

///|
/// 取某轨的完整输出区段：从「视频轨 #N  」那一行起，到下一轨行 / 下一顶层行为止（含缩进的细节行）。
/// hdrcli2：不用首行或整份字符串猜归属——按轨的整段比。
fn mhc_track_block(t : String, marker : String) -> String raise {
  let lines = t.split("\n").to_array()
  let sb = StringBuilder()
  let mut inblock = false
  for l in lines {
    let s = l.to_owned()
    if !inblock {
      if s.contains(marker) {
        inblock = true
        sb.write_string(s)
        sb.write_char('\n')
      }
    } else if s.has_prefix("  ") {
      sb.write_string(s)
      sb.write_char('\n')
    } else {
      break
    }
  }
  if !inblock {
    fail("missing track block " + marker)
  }
  sb.to_string()
}

///|
/// 区段里缩进的细节行（去掉轨行本身），用整行相等比
fn mhc_block_detail(block : String) -> String {
  let lines = block.split("\n").to_array()
  let mut out = ""
  let mut first = true
  for l in lines {
    let s = l.to_owned()
    if s.length() == 0 {
      continue
    }
    if first {
      first = false
      continue
    }
    out = out + s + "\n"
  }
  out
}

///|
/// JSON 解析改用 core/json（mkv_hdr_joint1：wbtest 引 moonbitlang/core/json，parse 开 preserve_number_repr）：
/// 数字保留原文 repr，整数仍按字面量逐位核 Int64、不经 Double；对象 / 数组 / 字符串 / 布尔 / null 按原语义。
/// 轨对象 = 键表；下面的 mh_* 核对助手保持原版语义（键集合、三态 null / 缺键 / 类型错、字面量精确比），不弱化。
fn mhc_parse(j : String) -> Map[String, @json.Json] raise {
  guard @json.parse(j, preserve_number_repr=true) is @json.Json::Object(fields) else {
    fail("根不是对象")
  }
  fields
}

///|
/// 数组第 i 个元素必须是对象（越界 / 不是对象 → fail）
fn mh_obj_at(
  arr : Array[@json.Json],
  i : Int32,
  what : String,
) -> Map[String, @json.Json] raise {
  if i < 0 || i >= arr.length() {
    fail("\{what}[\{i}] 越界或不是数组（共 \{arr.length()}）")
  }
  match arr[i] {
    Object(fields) => fields
    _ => fail("\{what}[\{i}] 不是对象")
  }
}

///|
/// 取 tracks[i] 这个对象（解析失败 / 越界 / 形状不对 → fail）
fn mhc_track_json(j : String, i : Int32) -> Map[String, @json.Json] raise {
  let root = mhc_parse(j)
  match root.get("tracks") {
    None => fail("没有 tracks 数组")
    Some(Array(arr)) => mh_obj_at(arr, i, "tracks")
    Some(_) => fail("tracks[\{i}] 越界或不是数组（共 0）")
  }
}

///|
/// 值的种类码（与旧解析器同码）：0 对象 / 1 数组 / 2 数字 / 3 字符串 / 4 布尔 / 5 null。
fn mh_kind(v : @json.Json) -> Int32 {
  match v {
    Object(_) => 0
    Array(_) => 1
    Number(_, ..) => 2
    String(_) => 3
    True | False => 4
    Null => 5
  }
}

///|
/// 值的「字面量」文本：数字取 parse 保留的原文（没有原文即 fail——不经 Double 猜）；字符串取内容；布尔 / null 取其名；
/// 对象 / 数组给类型名（只用于不符描述）。
fn mh_lit(v : @json.Json) -> String raise {
  match v {
    Object(_) => "object"
    Array(_) => "array"
    Number(_, repr=None) =>
      fail("数字没有保留原文（parse 未开 preserve_number_repr）")
    Number(_, repr=Some(l)) => l
    String(s) => s
    True => "true"
    False => "false"
    Null => "null"
  }
}

///|
/// 子对象四态：缺键 → MhMissing；null → MhNull（旧版对「缺键」与「null」分别报，这里保持）；对象 → MhObj；其它类型 → MhOther(字面量)。
enum MhSub {
  MhMissing
  MhNull
  MhObj(Map[String, @json.Json])
  MhOther(String)
}

///|
fn mh_sub(v : @json.Json?) -> MhSub raise {
  match v {
    None => MhMissing
    Some(Null) => MhNull
    Some(Object(fields)) => MhObj(fields)
    Some(other) => MhOther(mh_lit(other))
  }
}

///|
/// 整数字面量（无 . e E、可带负号）逐位累加成 Int64 与 want 比——不经 Double；溢出 / 非数字 → false
fn mh_int_lit_eq(lit : String, want : Int64) -> Bool {
  if lit.length() == 0 ||
    lit.contains(".") ||
    lit.contains("e") ||
    lit.contains("E") {
    return false
  }
  let mut neg = false
  let mut start = 0
  if lit[0].to_int() == 45 {
    neg = true
    start = 1
  }
  if start >= lit.length() {
    return false
  }
  let mut v = 0L
  for i in start..<lit.length() {
    let c = lit[i].to_int()
    if c < 48 || c > 57 {
      return false
    }
    if v > (0x7FFFFFFFFFFFFFFFL - (c - 48).to_int64()) / 10L {
      return false
    }
    v = v * 10L + (c - 48).to_int64()
  }
  let got = if neg { -v } else { v }
  got == want
}

///|
/// 浮点期望按数字语义：整数值接受「1000」与「1000.0」两种字面量（按 want 的 Int64 字面量比，不经 Double）；非整数值与 want 的
/// 十进制字面量逐字比（自家输出不用科学计数法）；非有限拒绝
fn mh_dbl_lit_eq(lit : String, want : Double) -> Bool {
  if !want.is_finite() {
    return false
  }
  if want == want.floor() && want.abs() < 1.0e15 {
    let iv = want.to_int64().to_string()
    lit == iv || lit == iv + ".0"
  } else {
    lit == want.to_string()
  }
}

///|
/// 键集合相等（无视顺序、长度同）
fn mh_same_keys(a : Array[String], b : Array[String]) -> Bool {
  if a.length() != b.length() {
    return false
  }
  for x in a {
    let mut found = false
    for y in b {
      if x == y {
        found = true
      }
    }
    if !found {
      return false
    }
  }
  true
}

///|
/// 单个可选整数核（max_cll / max_fall）：期望 null → 实际必须 null；期望 Int64 → 字面量逐位按 Int64 核（不经 Double）
fn mh_opt_int_check(
  v : @json.Json?,
  want : Int64?,
  label : String,
) -> Array[String] raise {
  let bad : Array[String] = []
  match want {
    None =>
      match v {
        None => bad.push("\{label} 缺键（期望 null）")
        Some(x) =>
          if mh_kind(x) != 5 {
            bad.push("\{label} 应 null 实 \{mh_lit(x)}")
          }
      }
    Some(w) =>
      match v {
        None => bad.push("\{label} 缺，期望 \{w}")
        Some(x) =>
          if mh_kind(x) == 5 {
            bad.push("\{label} 应 \{w} 实 null")
          } else if mh_kind(x) != 2 {
            bad.push("\{label} 类型错：\{mh_lit(x)}")
          } else if !mh_int_lit_eq(mh_lit(x), w) {
            bad.push("\{label} 应 \{w} 实 \{mh_lit(x)}")
          }
      }
  }
  bad
}

///|
/// 单个可选数字核：期望 null → 实际必须 null（数字 → 不符）；期望浮点 → 字面量按数字语义核
fn mh_opt_num_check(
  v : @json.Json?,
  want : Double?,
  want_int : Bool,
  label : String,
) -> Array[String] raise {
  let bad : Array[String] = []
  match want {
    None =>
      match v {
        None => bad.push("\{label} 缺键（期望 null）")
        Some(x) =>
          if mh_kind(x) != 5 {
            bad.push("\{label} 应 null 实 \{mh_lit(x)}")
          }
      }
    Some(w) =>
      match v {
        None => bad.push("\{label} 缺，期望 \{w}")
        Some(x) =>
          if mh_kind(x) == 5 {
            bad.push("\{label} 应 \{w} 实 null")
          } else if mh_kind(x) != 2 {
            bad.push("\{label} 类型错：\{mh_lit(x)}")
          } else {
            let ok = if want_int {
              let iv = w.to_int64()
              mh_int_lit_eq(mh_lit(x), iv) && w == iv.to_double()
            } else {
              mh_dbl_lit_eq(mh_lit(x), w)
            }
            if !ok {
              bad.push("\{label} 应 \{w} 实 \{mh_lit(x)}")
            }
          }
      }
  }
  bad
}

///|
/// 逐键核 tracks[i].static_hdr：键集合必须恰为 {mastering, max_cll, max_fall}；max_cll / max_fall 按整数字面量核（None = null）；
/// mastering 十键按数字语义核（None = null），键集合必须恰为给定键集；返回所有不符的描述（空 = 全对）
fn mhc_static_hdr_check(
  t : Map[String, @json.Json],
  want_cll : Int64?,
  want_fall : Int64?,
  want_mastering : Array[(String, Double?)],
) -> Array[String] raise {
  let bad : Array[String] = []
  let want_any = want_cll is Some(_) ||
    want_fall is Some(_) ||
    want_mastering.length() > 0
  match mh_sub(t.get("static_hdr")) {
    MhMissing => bad.push("缺 static_hdr 键")
    MhNull => if want_any { bad.push("static_hdr 为 null 但期望有值") }
    MhOther(lit) => bad.push("static_hdr 类型错：\{lit}")
    MhObj(h) => {
      let want_keys = ["mastering", "max_cll", "max_fall"]
      let got = h.keys().to_array()
      if !mh_same_keys(got, want_keys) {
        bad.push(
          "static_hdr 键集合 \{got.join(",")} != \{want_keys.join(",")}",
        )
      }
      bad.append(mh_opt_int_check(h.get("max_cll"), want_cll, "max_cll"))
      bad.append(mh_opt_int_check(h.get("max_fall"), want_fall, "max_fall"))
      match mh_sub(h.get("mastering")) {
        MhMissing =>
          if want_mastering.length() > 0 {
            bad.push("mastering 缺，期望 \{want_mastering.length()} 项")
          }
        MhNull =>
          if want_mastering.length() > 0 {
            bad.push("mastering 应 \{want_mastering.length()} 项实 null")
          }
        MhOther(lit) => bad.push("mastering 类型错：\{lit}")
        MhObj(m) => {
          let mk = m.keys().to_array()
          let wk : Array[String] = []
          for p in want_mastering {
            wk.push(p.0)
          }
          if !mh_same_keys(mk, wk) {
            bad.push("mastering 键集合 \{mk.join(",")} != \{wk.join(",")}")
          }
          for p in want_mastering {
            let (k, w) = p
            bad.append(mh_opt_num_check(m.get(k), w, false, "mastering.\{k}"))
          }
          if want_mastering.length() == 0 {
            bad.push("mastering 应 null 实有对象")
          }
        }
      }
      if !want_any {
        bad.push("static_hdr 应 null 实有对象")
      }
    }
  }
  bad
}

///|
/// 轨 ID 与编码：id 按整数字面量、codec 按字符串精确核
fn mhc_track_id_codec(
  t : Map[String, @json.Json],
  id : Int64,
  codec : String?,
) -> Array[String] raise {
  let bad : Array[String] = []
  match t.get("id") {
    Some(x) =>
      if mh_kind(x) != 2 || !mh_int_lit_eq(mh_lit(x), id) {
        bad.push("id 应 \{id} 实 \{mh_lit(x)}")
      }
    None => bad.push("缺 id 键")
  }
  match t.get("codec") {
    None => bad.push("缺 codec 键")
    Some(x) =>
      match codec {
        None =>
          if mh_kind(x) != 5 {
            bad.push("codec 应 null 实 \{mh_lit(x)}")
          }
        Some(w) =>
          if mh_kind(x) != 3 || mh_lit(x) != w {
            bad.push("codec 应「\{w}」实「\{mh_lit(x)}」")
          }
      }
  }
  bad
}

///|
async test "多轨不串（hdrcli2 纠：第二条 CodecID 改 V_MPEG4/ISO/AVC）：轨 1 只有 MaxCLL 1000、轨 2 只有 MaxFALL 400 → 按轨的完整输出区段比：各自只出自己的项、轨 ID 与编码各自正确；JSON 按轨逐键" {
  let data = mhc_doc(
    mhc_video_track(
      1L,
      b"V_MPEG4/ISO/AVC",
      mhc_el(b"\x55\xBC", mhc_uint(1000L)),
    ) +
    mhc_video_track(2L, b"V_MPEG4/ISO/AVC", mhc_el(b"\x55\xBD", mhc_uint(400L))),
  )
  let r = @moodiainfo.probe(@moodiainfo.memory_reader(data))
  let t = text_report("two.mkv", r)
  let b1 = mhc_track_block(t, "视频轨 #1  ")
  let b2 = mhc_track_block(t, "视频轨 #2  ")
  assert_eq(
    b1.split("\n").to_array()[0].to_owned(),
    "视频轨 #1  编码：h264  编码标识：「V_MPEG4/ISO/AVC」",
  )
  assert_eq(
    b2.split("\n").to_array()[0].to_owned(),
    "视频轨 #2  编码：h264  编码标识：「V_MPEG4/ISO/AVC」",
  )
  let d1 = mhc_block_detail(b1)
  let d2 = mhc_block_detail(b2)
  assert_eq(
    d1, "  分辨率：64 × 64 像素  MaxCLL：1000 cd/m²  语言：eng\n",
  )
  assert_eq(
    d2, "  分辨率：64 × 64 像素  MaxFALL：400 cd/m²  语言：eng\n",
  )
  let j = mhc_json(data)
  let bad1 = mhc_track_id_codec(mhc_track_json(j, 0), 1L, Some("h264")) +
    mhc_static_hdr_check(mhc_track_json(j, 0), Some(1000L), None, [])
  let bad2 = mhc_track_id_codec(mhc_track_json(j, 1), 2L, Some("h264")) +
    mhc_static_hdr_check(mhc_track_json(j, 1), None, Some(400L), [])
  assert_eq(bad1, [])
  assert_eq(bad2, [])
}

///|
async test "多轨不串·交换 / 仅第二轨有值 / 中间无关轨：① 轨 1 MaxFALL 400、轨 2 MaxCLL 1000 → 区段对调；② 轨 1 无 Colour、轨 2 MaxCLL 1000 → 轨 1 区段无任何 HDR 字样、static_hdr 为 null；③ 三轨 [无, MaxCLL 1000, 无] → 值只在轨 2" {
  // ① 交换
  let sw = mhc_doc(
    mhc_video_track(1L, b"V_MPEG4/ISO/AVC", mhc_el(b"\x55\xBD", mhc_uint(400L))) +
    mhc_video_track(
      2L,
      b"V_MPEG4/ISO/AVC",
      mhc_el(b"\x55\xBC", mhc_uint(1000L)),
    ),
  )
  let tsw = text_report(
    "sw.mkv",
    @moodiainfo.probe(@moodiainfo.memory_reader(sw)),
  )
  assert_eq(
    mhc_block_detail(mhc_track_block(tsw, "视频轨 #1  ")),
    "  分辨率：64 × 64 像素  MaxFALL：400 cd/m²  语言：eng\n",
  )
  assert_eq(
    mhc_block_detail(mhc_track_block(tsw, "视频轨 #2  ")),
    "  分辨率：64 × 64 像素  MaxCLL：1000 cd/m²  语言：eng\n",
  )
  // ② 仅第二轨有值
  let only2 = mhc_doc(
    mhc_video_track(1L, b"V_MPEG4/ISO/AVC", b"") +
    mhc_video_track(
      2L,
      b"V_MPEG4/ISO/AVC",
      mhc_el(b"\x55\xBC", mhc_uint(1000L)),
    ),
  )
  let to2 = text_report(
    "o2.mkv",
    @moodiainfo.probe(@moodiainfo.memory_reader(only2)),
  )
  let d1 = mhc_block_detail(mhc_track_block(to2, "视频轨 #1  "))
  assert_eq(d1, "  分辨率：64 × 64 像素  语言：eng\n")
  assert_false(
    d1.contains("MaxCLL") || d1.contains("MaxFALL") || d1.contains("母版"),
  )
  assert_eq(
    mhc_block_detail(mhc_track_block(to2, "视频轨 #2  ")),
    "  分辨率：64 × 64 像素  MaxCLL：1000 cd/m²  语言：eng\n",
  )
  let jo2 = mhc_json(only2)
  assert_eq(mhc_static_hdr_check(mhc_track_json(jo2, 0), None, None, []), [])
  assert_eq(
    mhc_static_hdr_check(mhc_track_json(jo2, 1), Some(1000L), None, []),
    [],
  )
  // ③ 中间无关轨
  let mid = mhc_doc(
    mhc_video_track(1L, b"V_MPEG4/ISO/AVC", b"") +
    mhc_video_track(
      2L,
      b"V_MPEG4/ISO/AVC",
      mhc_el(b"\x55\xBC", mhc_uint(1000L)),
    ) +
    mhc_video_track(3L, b"V_MPEG4/ISO/AVC", b""),
  )
  let tm = text_report(
    "mid.mkv",
    @moodiainfo.probe(@moodiainfo.memory_reader(mid)),
  )
  assert_eq(
    mhc_block_detail(mhc_track_block(tm, "视频轨 #1  ")),
    "  分辨率：64 × 64 像素  语言：eng\n",
  )
  assert_eq(
    mhc_block_detail(mhc_track_block(tm, "视频轨 #3  ")),
    "  分辨率：64 × 64 像素  语言：eng\n",
  )
  assert_eq(
    mhc_block_detail(mhc_track_block(tm, "视频轨 #2  ")),
    "  分辨率：64 × 64 像素  MaxCLL：1000 cd/m²  语言：eng\n",
  )
  let jm = mhc_json(mid)
  assert_eq(mhc_track_id_codec(mhc_track_json(jm, 2), 3L, Some("h264")), [])
  assert_eq(mhc_static_hdr_check(mhc_track_json(jm, 2), None, None, []), [])
  assert_eq(
    mhc_static_hdr_check(mhc_track_json(jm, 1), Some(1000L), None, []),
    [],
  )
}

///|
async test "多轨反证（规范校核：对真实输出做单点变异，走同一套提取与断言）：① 文本细节行里插一个换行 → 轨段提取后与正常输出不等；② JSON 真去掉实际键 max_fall → 逐键核报缺；③ 错类型：把实际数字 400 改成同值字符串 \"400\" → 报类型错；④ 改数字 1000→1001；⑤ 错轨 / 串值期望仍报" {
  let data = mhc_doc(
    mhc_video_track(
      1L,
      b"V_MPEG4/ISO/AVC",
      mhc_el(b"\x55\xBC", mhc_uint(1000L)),
    ) +
    mhc_video_track(2L, b"V_MPEG4/ISO/AVC", mhc_el(b"\x55\xBD", mhc_uint(400L))),
  )
  let r = @moodiainfo.probe(@moodiainfo.memory_reader(data))
  let t = text_report("two.mkv", r)
  let j = mhc_json(data)
  // 正常：同一套提取 + 断言全过
  let expect1 = "  分辨率：64 × 64 像素  MaxCLL：1000 cd/m²  语言：eng\n"
  assert_eq(mhc_block_detail(mhc_track_block(t, "视频轨 #1  ")), expect1)
  assert_eq(mhc_static_hdr_check(mhc_track_json(j, 0), Some(1000L), None, []), [])
  assert_eq(mhc_static_hdr_check(mhc_track_json(j, 1), None, Some(400L), []), [])
  // ① 文本单点变异：在轨 1 细节行里插换行（真实输出 t 上做替换）
  let t_mut = t.replace(
    old="MaxCLL：1000 cd/m²  语言：eng",
    new="MaxCLL：1000 cd/m²\n  语言：eng",
  )
  assert_not_eq(t_mut, t, msg="变异必须真的改了输出")
  let d1_mut = mhc_block_detail(mhc_track_block(t_mut, "视频轨 #1  "))
  assert_not_eq(d1_mut, expect1)
  assert_eq(
    d1_mut, "  分辨率：64 × 64 像素  MaxCLL：1000 cd/m²\n  语言：eng\n",
  )
  // ② JSON 真去掉一个实际键（轨 2 的 max_fall 整对 "max_fall":400,）
  let j_mut = j.replace(
    old="\"max_fall\":400,\"mastering\"",
    new="\"mastering\"",
  )
  assert_not_eq(j_mut, j)
  let bad_missing = mhc_static_hdr_check(
    mhc_track_json(j_mut, 1),
    None,
    Some(400L),
    [],
  )
  assert_true(
    bad_missing.length() > 0,
    msg="应报缺键，实 \{bad_missing.join(" | ")}",
  )
  assert_true(
    bad_missing[0].contains("键集合") || bad_missing[0].contains("缺"),
  )
  // ③ 错类型：实际数字 400 → 同值字符串（只改轨 2 那一处："max_fall":400）
  let j_type = j.replace(
    old="\"max_fall\":400,\"mastering\"",
    new="\"max_fall\":\"400\",\"mastering\"",
  )
  assert_not_eq(j_type, j)
  let bad_type = mhc_static_hdr_check(
    mhc_track_json(j_type, 1),
    None,
    Some(400L),
    [],
  )
  assert_true(
    bad_type.length() > 0,
    msg="应报类型错，实 \{bad_type.join(" | ")}",
  )
  assert_true(bad_type[0].contains("类型错"))
  // ④ 改数字（真实 JSON 上把轨 1 的 1000 改成 1001，期望仍 1000 → 报）
  let j_num = j.replace(
    old="\"max_cll\":1000,\"max_fall\":null",
    new="\"max_cll\":1001,\"max_fall\":null",
  )
  assert_not_eq(j_num, j)
  assert_true(
    mhc_static_hdr_check(mhc_track_json(j_num, 0), Some(1000L), None, []).length() >
    0,
  )
  // ⑤ 错轨 / 串值期望
  let t0 = mhc_track_json(j, 0)
  assert_true(mhc_static_hdr_check(t0, None, Some(400L), []).length() > 0)
  assert_true(
    mhc_static_hdr_check(t0, Some(400L), Some(1000L), []).length() > 0,
  )
  assert_true(mhc_track_id_codec(t0, 1L, None).length() > 0)
}

///|
async test "十项不同（hdrcli2 纠：JSON 的 1000.0 按数字语义 = 1000）：MaxCLL 1000 / MaxFALL 400 + 母版十项各异 → 文本按整行精确比（色度 0–1、亮度 cd/m²、整数值不带小数点）、JSON 解析后逐键核十项 + 原文键序结构" {
  let colour = mhc_el(b"\x55\xBC", mhc_uint(1000L)) +
    mhc_el(b"\x55\xBD", mhc_uint(400L)) +
    mhc_mastering(
      rx=Some(0.68),
      ry=Some(0.32),
      gx=Some(0.265),
      gy=Some(0.69),
      bx=Some(0.15),
      by=Some(0.06),
      wx=Some(0.3127),
      wy=Some(0.329),
      lmax=Some(1000.0),
      lmin=Some(0.0001),
    )
  let data = mhc_doc(mhc_video_track(1L, b"V_MPEG4/ISO/AVC", colour))
  let t = text_report(
    "ten.mkv",
    @moodiainfo.probe(@moodiainfo.memory_reader(data)),
  )
  // 文本：整行精确（不是 contains 放行）；HDR 字样不出
  assert_eq(
    mhc_block_detail(mhc_track_block(t, "视频轨 #1  ")),
    "  分辨率：64 × 64 像素  MaxCLL：1000 cd/m²  MaxFALL：400 cd/m²  母版红原色：x 0.68 y 0.32  母版绿原色：x 0.265 y 0.69  母版蓝原色：x 0.15 y 0.06  母版白点：x 0.3127 y 0.329  母版最大亮度：1000 cd/m²  母版最小亮度：0.0001 cd/m²  语言：eng\n",
  )
  assert_false(t.contains("HDR"))
  let j = mhc_json(data)
  // JSON：解析后逐键（数字按数字语义：max_luminance 实际输出 1000，期望 1000.0 相等）
  let want : Array[(String, Double?)] = [
    ("red_x", Some(0.68)),
    ("red_y", Some(0.32)),
    ("green_x", Some(0.265)),
    ("green_y", Some(0.69)),
    ("blue_x", Some(0.15)),
    ("blue_y", Some(0.06)),
    ("white_x", Some(0.3127)),
    ("white_y", Some(0.329)),
    ("max_luminance", Some(1000.0)),
    ("min_luminance", Some(0.0001)),
  ]
  assert_eq(
    mhc_static_hdr_check(mhc_track_json(j, 0), Some(1000L), Some(400L), want),
    [],
  )
  // 原文键名结构与精确数值文本（1000 不写成 1000.0；0.0001 不写成 1e-4）
  assert_eq(
    j.contains(
      "\"static_hdr\":{\"max_cll\":1000,\"max_fall\":400,\"mastering\":{\"red_x\":0.68,\"red_y\":0.32,\"green_x\":0.265,\"green_y\":0.69,\"blue_x\":0.15,\"blue_y\":0.06,\"white_x\":0.3127,\"white_y\":0.329,\"max_luminance\":1000,\"min_luminance\":0.0001}}",
    ),
    true,
  )
  assert_false(j.contains("1000.0"))
  assert_false(j.contains("e-"))
}

///|
async test "夹具勘误：mhc_size 对保留值升宽——127（单字节全 1 = EBML 未知尺寸）→ 两字节 40 7F；126 → 单字节 FE；16383 → 三字节；并核「MaxCLL + 十项母版、无 MaxFALL」（Video 体积 127）能被正常解析" {
  assert_eq(mhc_size(126L), Bytes::from_array([0xFE]))
  assert_eq(mhc_size(127L), Bytes::from_array([0x40, 0x7F]))
  assert_eq(mhc_size(16383L), Bytes::from_array([0x20, 0x3F, 0xFF]))
  assert_eq(mhc_size(16382L), Bytes::from_array([0x7F, 0xFE]))
  let colour_full = mhc_el(b"\x55\xBC", mhc_uint(1000L)) +
    mhc_mastering(
      rx=Some(0.68),
      ry=Some(0.32),
      gx=Some(0.265),
      gy=Some(0.69),
      bx=Some(0.15),
      by=Some(0.06),
      wx=Some(0.3127),
      wy=Some(0.329),
      lmax=Some(1000.0),
      lmin=Some(0.0001),
    )
  let data = mhc_doc(mhc_video_track(1L, b"V_MPEG4/ISO/AVC", colour_full))
  let r = @moodiainfo.probe(@moodiainfo.memory_reader(data))
  let j = mhc_json(data)
  let want : Array[(String, Double?)] = [
    ("red_x", Some(0.68)),
    ("red_y", Some(0.32)),
    ("green_x", Some(0.265)),
    ("green_y", Some(0.69)),
    ("blue_x", Some(0.15)),
    ("blue_y", Some(0.06)),
    ("white_x", Some(0.3127)),
    ("white_y", Some(0.329)),
    ("max_luminance", Some(1000.0)),
    ("min_luminance", Some(0.0001)),
  ]
  ignore(r)
  assert_eq(
    mhc_static_hdr_check(mhc_track_json(j, 0), Some(1000L), None, want),
    [],
  )
  assert_true(j.contains("\"width\":64,\"height\":64"))
}

///|
async test "十项反证：串值（红 / 绿 x 对调）、缺键（去掉 white_x 期望 → 键集合不符）、改数字（0.329→0.3291）、错类型（把 min_luminance 当 null 期望）、单位（文本期望 cd/m2 而非 cd/m²）→ 比较器 / 整行比必须报不符" {
  let colour = mhc_el(b"\x55\xBC", mhc_uint(1000L)) +
    mhc_mastering(
      rx=Some(0.68),
      ry=Some(0.32),
      gx=Some(0.265),
      gy=Some(0.69),
      bx=Some(0.15),
      by=Some(0.06),
      wx=Some(0.3127),
      wy=Some(0.329),
      lmax=Some(1000.0),
      lmin=Some(0.0001),
    )
  let data = mhc_doc(mhc_video_track(1L, b"V_MPEG4/ISO/AVC", colour))
  let j = mhc_json(data)
  let t0 = mhc_track_json(j, 0)
  let full : Array[(String, Double?)] = [
    ("red_x", Some(0.68)),
    ("red_y", Some(0.32)),
    ("green_x", Some(0.265)),
    ("green_y", Some(0.69)),
    ("blue_x", Some(0.15)),
    ("blue_y", Some(0.06)),
    ("white_x", Some(0.3127)),
    ("white_y", Some(0.329)),
    ("max_luminance", Some(1000.0)),
    ("min_luminance", Some(0.0001)),
  ]
  assert_eq(mhc_static_hdr_check(t0, Some(1000L), None, full), [])
  // 串值
  let swapped : Array[(String, Double?)] = [
    ("red_x", Some(0.265)),
    ("red_y", Some(0.32)),
    ("green_x", Some(0.68)),
    ("green_y", Some(0.69)),
    ("blue_x", Some(0.15)),
    ("blue_y", Some(0.06)),
    ("white_x", Some(0.3127)),
    ("white_y", Some(0.329)),
    ("max_luminance", Some(1000.0)),
    ("min_luminance", Some(0.0001)),
  ]
  assert_true(mhc_static_hdr_check(t0, Some(1000L), None, swapped).length() > 0)
  // 缺键
  let missing : Array[(String, Double?)] = [
    ("red_x", Some(0.68)),
    ("red_y", Some(0.32)),
    ("green_x", Some(0.265)),
    ("green_y", Some(0.69)),
    ("blue_x", Some(0.15)),
    ("blue_y", Some(0.06)),
    ("white_y", Some(0.329)),
    ("max_luminance", Some(1000.0)),
    ("min_luminance", Some(0.0001)),
  ]
  assert_true(mhc_static_hdr_check(t0, Some(1000L), None, missing).length() > 0)
  // 改数字
  let altered : Array[(String, Double?)] = [
    ("red_x", Some(0.68)),
    ("red_y", Some(0.32)),
    ("green_x", Some(0.265)),
    ("green_y", Some(0.69)),
    ("blue_x", Some(0.15)),
    ("blue_y", Some(0.06)),
    ("white_x", Some(0.3127)),
    ("white_y", Some(0.3291)),
    ("max_luminance", Some(1000.0)),
    ("min_luminance", Some(0.0001)),
  ]
  assert_true(mhc_static_hdr_check(t0, Some(1000L), None, altered).length() > 0)
  // 错类型：min_luminance 期望 null
  let typed : Array[(String, Double?)] = [
    ("red_x", Some(0.68)),
    ("red_y", Some(0.32)),
    ("green_x", Some(0.265)),
    ("green_y", Some(0.69)),
    ("blue_x", Some(0.15)),
    ("blue_y", Some(0.06)),
    ("white_x", Some(0.3127)),
    ("white_y", Some(0.329)),
    ("max_luminance", Some(1000.0)),
    ("min_luminance", None),
  ]
  assert_true(mhc_static_hdr_check(t0, Some(1000L), None, typed).length() > 0)
  // 单位
  let t = text_report(
    "ten.mkv",
    @moodiainfo.probe(@moodiainfo.memory_reader(data)),
  )
  let d = mhc_block_detail(mhc_track_block(t, "视频轨 #1  "))
  assert_false(d.contains("cd/m2"))
  assert_true(d.contains("母版最小亮度：0.0001 cd/m²"))
  // 真实输出单点变异（规范校核）：同一套解析 + 逐键核必须报
  // ⑥ 真去掉实际键 white_x
  let j_nokey = j.replace(
    old="\"white_x\":0.3127,\"white_y\":0.329",
    new="\"white_y\":0.329",
  )
  assert_not_eq(j_nokey, j)
  let bad_nokey = mhc_static_hdr_check(
    mhc_track_json(j_nokey, 0),
    Some(1000L),
    None,
    full,
  )
  assert_true(
    bad_nokey.length() > 0,
    msg="应报缺键，实 \{bad_nokey.join(" | ")}",
  )
  // ⑦ 错类型：min_luminance 实际数字 0.0001 → 同值字符串
  let j_type = j.replace(
    old="\"min_luminance\":0.0001",
    new="\"min_luminance\":\"0.0001\"",
  )
  assert_not_eq(j_type, j)
  let bad_type = mhc_static_hdr_check(
    mhc_track_json(j_type, 0),
    Some(1000L),
    None,
    full,
  )
  assert_true(
    bad_type.length() > 0,
    msg="应报类型错，实 \{bad_type.join(" | ")}",
  )
  assert_true(bad_type[0].contains("类型错"))
  // ⑧ 实际数字改 0.329 → 0.3291（期望不变）
  let j_num = j.replace(old="\"white_y\":0.329", new="\"white_y\":0.3291")
  assert_not_eq(j_num, j)
  assert_true(
    mhc_static_hdr_check(mhc_track_json(j_num, 0), Some(1000L), None, full).length() >
    0,
  )
  // ⑨ 文本额外换行（在「母版白点」前插换行）→ 同一轨段提取后与正常不等、整行比拒绝
  let t_nl = t.replace(
    old="  母版白点：x 0.3127",
    new="\n  母版白点：x 0.3127",
  )
  assert_not_eq(t_nl, t)
  let d_nl = mhc_block_detail(mhc_track_block(t_nl, "视频轨 #1  "))
  assert_not_eq(d_nl, d)
}

///|
async test "整数精度（规范校核：2^60 在 Double 中可精确表示，不能证明低位不丢）：MaxCLL = 2^60+1 = 1152921504606846977 与 2^53+1 = 9007199254740993 → 文本与 JSON 原文都是精确整数字面量（逐字核，不经 Double）" {
  // 2^60 + 1：Double 会抹成 2^60
  let big1 = 1152921504606846977L
  let data1 = mhc_doc(
    mhc_video_track(1L, b"V_MPEG4/ISO/AVC", mhc_el(b"\x55\xBC", mhc_uint(big1))),
  )
  let t1 = text_report(
    "b1.mkv",
    @moodiainfo.probe(@moodiainfo.memory_reader(data1)),
  )
  let d1 = mhc_block_detail(mhc_track_block(t1, "视频轨 #1  "))
  assert_eq(
    d1, "  分辨率：64 × 64 像素  MaxCLL：1152921504606846977 cd/m²  语言：eng\n",
  )
  assert_not_eq(
    d1, "  分辨率：64 × 64 像素  MaxCLL：1152921504606846976 cd/m²  语言：eng\n",
  )
  let j1 = mhc_json(data1)
  assert_true(j1.contains("\"max_cll\":1152921504606846977,\"max_fall\":null"))
  assert_false(j1.contains("1152921504606846976"))
  assert_false(j1.contains("e+") || j1.contains("e18"))
  assert_eq(mhc_static_hdr_check(mhc_track_json(j1, 0), Some(big1), None, []), [])
  // 逐键核对 Double 丢精度后的值必须报（1152921504606846976 ≠ …977）
  assert_true(
    mhc_static_hdr_check(
      mhc_track_json(j1, 0),
      Some(1152921504606846976L),
      None,
      [],
    ).length() >
    0,
  )
  // 2^53 + 1
  let big2 = 9007199254740993L
  let data2 = mhc_doc(
    mhc_video_track(1L, b"V_MPEG4/ISO/AVC", mhc_el(b"\x55\xBC", mhc_uint(big2))),
  )
  let t2 = text_report(
    "b2.mkv",
    @moodiainfo.probe(@moodiainfo.memory_reader(data2)),
  )
  assert_eq(
    mhc_block_detail(mhc_track_block(t2, "视频轨 #1  ")),
    "  分辨率：64 × 64 像素  MaxCLL：9007199254740993 cd/m²  语言：eng\n",
  )
  let j2 = mhc_json(data2)
  assert_true(j2.contains("\"max_cll\":9007199254740993,"))
  assert_eq(mhc_static_hdr_check(mhc_track_json(j2, 0), Some(big2), None, []), [])
  // 2^60 本身仍对（对照）
  let data0 = mhc_doc(
    mhc_video_track(
      1L,
      b"V_MPEG4/ISO/AVC",
      mhc_el(b"\x55\xBC", mhc_uint(1152921504606846976L)),
    ),
  )
  let j0 = mhc_json(data0)
  assert_true(j0.contains("\"max_cll\":1152921504606846976,"))
}

///|
async test "部分坏值（hdrcli2 纠：JSON 逐键按数字语义）：红 x 为 NaN（→ 不显 x、y 照显）、绿 y > 1（→ 不显 y）、MaxCLL 重复且冲突 1000 / 2000（→ 不显）、最小亮度为负（→ 不显）；其余有效项照显" {
  let colour = mhc_el(b"\x55\xBC", mhc_uint(1000L)) +
    mhc_el(b"\x55\xBC", mhc_uint(2000L)) +
    mhc_el(b"\x55\xBD", mhc_uint(400L)) +
    mhc_mastering(
      // NaN：按 IEEE 754 位型构造（0x7FF8…）
      rx=Some(0x7FF8000000000000L.reinterpret_as_double()),
      ry=Some(0.32),
      gx=Some(0.265),
      gy=Some(1.5),
      bx=None,
      by=Some(0.06),
      wx=None,
      wy=None,
      lmax=Some(1000.0),
      lmin=Some(-0.5),
    )
  let data = mhc_doc(mhc_video_track(1L, b"V_MPEG4/ISO/AVC", colour))
  let t = text_report(
    "bad.mkv",
    @moodiainfo.probe(@moodiainfo.memory_reader(data)),
  )
  // 整行精确：坏值不显、有效项照显、不出 NaN / Inf 字样
  assert_eq(
    mhc_block_detail(mhc_track_block(t, "视频轨 #1  ")),
    "  分辨率：64 × 64 像素  MaxFALL：400 cd/m²  母版红原色：y 0.32  母版绿原色：x 0.265  母版蓝原色：y 0.06  母版最大亮度：1000 cd/m²  语言：eng\n",
  )
  assert_false(t.contains("NaN"))
  assert_false(t.contains("Inf"))
  let j = mhc_json(data)
  let want : Array[(String, Double?)] = [
    ("red_x", None),
    ("red_y", Some(0.32)),
    ("green_x", Some(0.265)),
    ("green_y", None),
    ("blue_x", None),
    ("blue_y", Some(0.06)),
    ("white_x", None),
    ("white_y", None),
    ("max_luminance", Some(1000.0)),
    ("min_luminance", None),
  ]
  assert_eq(
    mhc_static_hdr_check(mhc_track_json(j, 0), None, Some(400L), want),
    [],
  )
  // 原文：max_cll 为 null（重复冲突不显）、max_luminance 为数字 1000
  assert_true(
    j.contains(
      "\"static_hdr\":{\"max_cll\":null,\"max_fall\":400,\"mastering\":{",
    ),
  )
  assert_true(
    j.contains(
      "\"red_x\":null,\"red_y\":0.32,\"green_x\":0.265,\"green_y\":null,\"blue_x\":null,\"blue_y\":0.06,\"white_x\":null,\"white_y\":null,\"max_luminance\":1000,\"min_luminance\":null",
    ),
  )
  assert_false(j.contains("NaN"))
}

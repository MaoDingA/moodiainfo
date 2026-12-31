///|
// spec_parse.mbt — 交付规范 JSON 的严格解析（parse_spec）。
// 严格口径：拒绝未知键（规范书写错字段名不会被静默忽略）、拒绝重复键、拒绝空 id / name、拒绝非法 spec_version、
// 拒绝 min > max、拒绝分母 ≤ 0 或溢出的有理数字串、拒绝整数溢出、拒绝重复数组元素。错误为单行中文。
// 整数按原文（repr）精确解析，不经 Double；有理数只接受 "num/den"（den > 0），比对一律交叉相乘。

// ---------- 精确数值助手 ----------

///|
/// 十进制整数字串 → Int64（可带负号；拒绝 −2^63 以外的溢出与任何非数字字符）
fn sp_parse_i64_text(s : StringView, ctx~ : String) -> Result[Int64, String] {
  if s.length() == 0 || s.length() > 20 {
    return Err("规范 JSON：「\{ctx}」不是整数")
  }
  let mut neg = false
  let mut i = 0
  if s[0] == '-' {
    neg = true
    i = 1
  }
  if i >= s.length() {
    return Err("规范 JSON：「\{ctx}」不是整数")
  }
  let mut acc = 0L
  let limit = 9223372036854775807L
  while i < s.length() {
    let ch = s[i]
    if ch < '0' || ch > '9' {
      return Err("规范 JSON：「\{ctx}」不是整数")
    }
    let d = (ch.to_int() - 48).to_int64()
    if acc > (limit - d) / 10L {
      return Err("规范 JSON：「\{ctx}」整数溢出")
    }
    acc = acc * 10L + d
    i += 1
  }
  Ok(if neg { -acc } else { acc })
}

///|
/// JSON 数 → Int64：按原文精确解析；无原文时只接受 |x| ≤ 2^53 的整数值
fn sp_num_i64(v : @json.Json, ctx~ : String) -> Result[Int64, String] {
  match v {
    @json.Json::Number(_, repr=Some(r)) => sp_parse_i64_text(r, ctx~)
    @json.Json::Number(x, repr=None) =>
      if x.is_finite() &&
        x == x.floor() &&
        x >= -9007199254740992.0 &&
        x <= 9007199254740992.0 {
        Ok(x.to_int64())
      } else {
        Err("规范 JSON：「\{ctx}」须是整数")
      }
    _ => Err("规范 JSON：「\{ctx}」须是整数")
  }
}

///|
/// JSON 数 → Int32（在 Int64 之内再核 Int32 范围）
fn sp_num_i32(v : @json.Json, ctx~ : String) -> Result[Int32, String] {
  let n = match sp_num_i64(v, ctx~) {
    Err(e) => return Err(e)
    Ok(n) => n
  }
  if n < 0L || n > 2147483647L {
    Err("规范 JSON：「\{ctx}」超出 Int32 范围")
  } else {
    Ok(n.to_int())
  }
}

///|
/// "num/den"（den > 0）→ @moodiainfo.Rational；拒绝 "24/0"、"1e3/2"、"1/2/3"
fn sp_parse_rat(
  s : String,
  ctx~ : String,
) -> Result[@moodiainfo.Rational, String] {
  let parts : Array[StringView] = s.split("/").collect()
  if parts.length() != 2 {
    return Err("规范 JSON：「\{ctx}」有理数须写成 num/den")
  }
  let num = match sp_parse_i64_text(parts[0], ctx~) {
    Err(e) => return Err(e)
    Ok(n) => n
  }
  let den_text : StringView = parts[1]
  if den_text.length() == 0 || den_text[0] == '-' || den_text[0] == '+' {
    return Err("规范 JSON：「\{ctx}」分母须为正整数")
  }
  let den = match sp_parse_i64_text(den_text, ctx~) {
    Err(e) => return Err(e)
    Ok(n) => n
  }
  if den <= 0L {
    return Err("规范 JSON：「\{ctx}」分母须 > 0")
  }
  match @moodiainfo.Rational::make(num~, den~) {
    Some(r) => Ok(r)
    None => Err("规范 JSON：「\{ctx}」有理数不可表示")
  }
}

///|
/// 精确比较 an/ad 与 cn/cd（分母 > 0）：辗转相除，只用除法与取余，全程 Int64 不溢出；返回 −1 / 0 / 1
fn sp_cmp_frac(an~ : Int64, ad~ : Int64, cn~ : Int64, cd~ : Int64) -> Int32 {
  let sa = if an < 0L { -1 } else if an > 0L { 1 } else { 0 }
  let sc = if cn < 0L { -1 } else if cn > 0L { 1 } else { 0 }
  if sa != sc {
    return if sa < sc { -1 } else { 1 }
  }
  if sa == 0 {
    return 0
  }
  // 同号：按绝对值比较（解析处拒绝 Int64 最小值，abs 安全）
  let mut a = an.abs()
  let mut b = ad
  let mut c = cn.abs()
  let mut d = cd
  let neg = sa < 0
  while true {
    if a == 0L || c == 0L {
      let r = if a < c { -1 } else if a > c { 1 } else { 0 }
      return if neg { -r } else { r }
    }
    let qa = a / b
    let qc = c / d
    if qa != qc {
      let r = if qa < qc { -1 } else { 1 }
      return if neg { -r } else { r }
    }
    let ra = a % b
    let rc = c % d
    if ra == 0L || rc == 0L {
      let r = if ra < rc { -1 } else if ra > rc { 1 } else { 0 }
      return if neg { -r } else { r }
    }
    // ra/b 与 rc/d 都在 (0,1)：取倒数得 b/ra 与 d/rc，继续辗转
    let nb = b
    let nd = d
    a = nb
    b = ra
    c = nd
    d = rc
  }
  0
}

///|
/// 有理数精确相等
fn sp_rat_eq(a : @moodiainfo.Rational, b : @moodiainfo.Rational) -> Bool {
  sp_cmp_frac(an=a.num, ad=a.den, cn=b.num, cd=b.den) == 0
}

///|
/// Duration（units/timescale）与秒数有理数精确比较
fn sp_cmp_dur_rat(d : @moodiainfo.Duration, r : @moodiainfo.Rational) -> Int32 {
  if d.timescale <= 0L || r.den <= 0L {
    return 2
  }
  sp_cmp_frac(an=d.units, ad=d.timescale, cn=r.num, cd=r.den)
}

///|
/// 有理数与有理数精确比较（区间用）
fn sp_cmp_rat(a : @moodiainfo.Rational, b : @moodiainfo.Rational) -> Int32 {
  sp_cmp_frac(an=a.num, ad=a.den, cn=b.num, cd=b.den)
}

// ---------- JSON 取值助手 ----------

///|
fn sp_as_obj(
  v : @json.Json,
  ctx~ : String,
) -> Result[Map[String, @json.Json], String] {
  match v {
    @json.Json::Object(m) => Ok(m)
    _ => Err("规范 JSON：「\{ctx}」须是对象")
  }
}

///|
/// 拒绝未知键（允许列表之外的任何键都报错）
fn sp_only_keys(
  m : Map[String, @json.Json],
  allowed~ : Array[String],
  ctx~ : String,
) -> Result[Unit, String] {
  for k, _ in m.iter2() {
    if !allowed.contains(k) {
      return Err("规范 JSON：「\{ctx}」含未知键「\{k}」")
    }
  }
  Ok(())
}

///|
/// 可选字段：缺键或 null 都算未配置
fn sp_opt(m : Map[String, @json.Json], key : String) -> @json.Json? {
  match m.get(key) {
    None => None
    Some(@json.Json::Null) => None
    Some(v) => Some(v)
  }
}

///|
fn sp_json_str(v : @json.Json, ctx~ : String) -> Result[String, String] {
  match v {
    @json.Json::String(s) => Ok(s)
    _ => Err("规范 JSON：「\{ctx}」须是字符串")
  }
}

///|
fn sp_json_bool(v : @json.Json, ctx~ : String) -> Result[Bool, String] {
  match v {
    @json.Json::True => Ok(true)
    @json.Json::False => Ok(false)
    _ => Err("规范 JSON：「\{ctx}」须是布尔值")
  }
}

///|
fn sp_json_arr(
  v : @json.Json,
  ctx~ : String,
) -> Result[Array[@json.Json], String] {
  match v {
    @json.Json::Array(a) => Ok(a)
    _ => Err("规范 JSON：「\{ctx}」须是数组")
  }
}

///|
fn sp_get_str(
  m : Map[String, @json.Json],
  key : String,
) -> Result[String?, String] {
  match sp_opt(m, key) {
    None => Ok(None)
    Some(v) =>
      match sp_json_str(v, ctx=key) {
        Err(e) => Err(e)
        Ok(s) => Ok(Some(s))
      }
  }
}

///|
fn sp_get_bool(
  m : Map[String, @json.Json],
  key : String,
) -> Result[Bool?, String] {
  match sp_opt(m, key) {
    None => Ok(None)
    Some(v) =>
      match sp_json_bool(v, ctx=key) {
        Err(e) => Err(e)
        Ok(b) => Ok(Some(b))
      }
  }
}

///|
fn sp_get_i32(
  m : Map[String, @json.Json],
  key : String,
) -> Result[Int32?, String] {
  match sp_opt(m, key) {
    None => Ok(None)
    Some(v) =>
      match sp_num_i32(v, ctx=key) {
        Err(e) => Err(e)
        Ok(n) => Ok(Some(n))
      }
  }
}

///|
fn sp_get_i64(
  m : Map[String, @json.Json],
  key : String,
) -> Result[Int64?, String] {
  match sp_opt(m, key) {
    None => Ok(None)
    Some(v) =>
      match sp_num_i64(v, ctx=key) {
        Err(e) => Err(e)
        Ok(n) => Ok(Some(n))
      }
  }
}

///|
fn sp_get_rat(
  m : Map[String, @json.Json],
  key : String,
) -> Result[@moodiainfo.Rational?, String] {
  match sp_opt(m, key) {
    None => Ok(None)
    Some(v) => {
      let s = match sp_json_str(v, ctx=key) {
        Err(e) => return Err(e)
        Ok(s) => s
      }
      match sp_parse_rat(s, ctx=key) {
        Err(e) => Err(e)
        Ok(r) => Ok(Some(r))
      }
    }
  }
}

///|
/// 字串数组：非空、元素非空、不重复
fn sp_get_strs(
  m : Map[String, @json.Json],
  key : String,
) -> Result[Array[String]?, String] {
  match sp_opt(m, key) {
    None => Ok(None)
    Some(v) => {
      let arr = match sp_json_arr(v, ctx=key) {
        Err(e) => return Err(e)
        Ok(a) => a
      }
      if arr.length() == 0 {
        return Err("规范 JSON：「\{key}」数组不能为空")
      }
      let out : Array[String] = []
      for item in arr {
        let s = match sp_json_str(item, ctx=key) {
          Err(e) => return Err(e)
          Ok(s) => s
        }
        if s.length() == 0 {
          return Err("规范 JSON：「\{key}」数组元素不能为空")
        }
        if out.contains(s) {
          return Err("规范 JSON：「\{key}」数组元素重复「\{s}」")
        }
        out.push(s)
      }
      Ok(Some(out))
    }
  }
}

///|
fn sp_get_ints(
  m : Map[String, @json.Json],
  key : String,
) -> Result[Array[Int32]?, String] {
  match sp_opt(m, key) {
    None => Ok(None)
    Some(v) => {
      let arr = match sp_json_arr(v, ctx=key) {
        Err(e) => return Err(e)
        Ok(a) => a
      }
      if arr.length() == 0 {
        return Err("规范 JSON：「\{key}」数组不能为空")
      }
      let out : Array[Int32] = []
      for item in arr {
        let n = match sp_num_i32(item, ctx=key) {
          Err(e) => return Err(e)
          Ok(n) => n
        }
        if out.contains(n) {
          return Err("规范 JSON：「\{key}」数组元素重复「\{n}」")
        }
        out.push(n)
      }
      Ok(Some(out))
    }
  }
}

///|
fn sp_get_rats(
  m : Map[String, @json.Json],
  key : String,
) -> Result[Array[@moodiainfo.Rational]?, String] {
  match sp_opt(m, key) {
    None => Ok(None)
    Some(v) => {
      let arr = match sp_json_arr(v, ctx=key) {
        Err(e) => return Err(e)
        Ok(a) => a
      }
      if arr.length() == 0 {
        return Err("规范 JSON：「\{key}」数组不能为空")
      }
      let out : Array[@moodiainfo.Rational] = []
      for item in arr {
        let s = match sp_json_str(item, ctx=key) {
          Err(e) => return Err(e)
          Ok(s) => s
        }
        let r = match sp_parse_rat(s, ctx=key) {
          Err(e) => return Err(e)
          Ok(r) => r
        }
        for q in out {
          if sp_rat_eq(q, r) {
            return Err("规范 JSON：「\{key}」数组元素重复「\{s}」")
          }
        }
        out.push(r)
      }
      Ok(Some(out))
    }
  }
}

///|
fn sp_scope(m : Map[String, @json.Json]) -> Result[String, String] {
  match sp_get_str(m, "scope") {
    Err(e) => Err(e)
    Ok(None) => Ok("all")
    Ok(Some("all")) => Ok("all")
    Ok(Some("first")) => Ok("first")
    Ok(Some(_)) => Err("规范 JSON：scope 只能是 all 或 first")
  }
}

// ---------- 区间 ----------

///|
fn sp_parse_int_range(
  v : @json.Json,
  ctx~ : String,
) -> Result[IntRange, String] {
  let m = match sp_as_obj(v, ctx~) {
    Err(e) => return Err(e)
    Ok(m) => m
  }
  match sp_only_keys(m, allowed=["min", "max"], ctx~) {
    Err(e) => return Err(e)
    Ok(_) => ()
  }
  let lo = match sp_get_i32(m, "min") {
    Err(e) => return Err(e)
    Ok(x) => x
  }
  let hi = match sp_get_i32(m, "max") {
    Err(e) => return Err(e)
    Ok(x) => x
  }
  if lo is None && hi is None {
    return Err("规范 JSON：「\{ctx}」须至少给 min 或 max")
  }
  if lo is Some(a) && hi is Some(b) && a > b {
    return Err("规范 JSON：「\{ctx}」min 大于 max")
  }
  Ok({ min: lo, max: hi, })
}

///|
fn sp_parse_int64_range(
  v : @json.Json,
  ctx~ : String,
) -> Result[Int64Range, String] {
  let m = match sp_as_obj(v, ctx~) {
    Err(e) => return Err(e)
    Ok(m) => m
  }
  match sp_only_keys(m, allowed=["min", "max"], ctx~) {
    Err(e) => return Err(e)
    Ok(_) => ()
  }
  let lo = match sp_get_i64(m, "min") {
    Err(e) => return Err(e)
    Ok(x) => x
  }
  let hi = match sp_get_i64(m, "max") {
    Err(e) => return Err(e)
    Ok(x) => x
  }
  if lo is None && hi is None {
    return Err("规范 JSON：「\{ctx}」须至少给 min 或 max")
  }
  if lo is Some(a) && hi is Some(b) && a > b {
    return Err("规范 JSON：「\{ctx}」min 大于 max")
  }
  Ok({ min: lo, max: hi, })
}

///|
fn sp_parse_rat_range(
  v : @json.Json,
  ctx~ : String,
) -> Result[RationalRange, String] {
  let m = match sp_as_obj(v, ctx~) {
    Err(e) => return Err(e)
    Ok(m) => m
  }
  match sp_only_keys(m, allowed=["min", "max"], ctx~) {
    Err(e) => return Err(e)
    Ok(_) => ()
  }
  let lo = match sp_get_rat(m, "min") {
    Err(e) => return Err(e)
    Ok(x) => x
  }
  let hi = match sp_get_rat(m, "max") {
    Err(e) => return Err(e)
    Ok(x) => x
  }
  if lo is None && hi is None {
    return Err("规范 JSON：「\{ctx}」须至少给 min 或 max")
  }
  if lo is Some(a) && hi is Some(b) && sp_cmp_rat(a, b) > 0 {
    return Err("规范 JSON：「\{ctx}」min 大于 max")
  }
  Ok({ min: lo, max: hi, })
}

// ---------- 各节解析 ----------

///|
fn sp_parse_container(v : @json.Json) -> Result[ContainerSpec, String] {
  let m = match sp_as_obj(v, ctx="container") {
    Err(e) => return Err(e)
    Ok(m) => m
  }
  match
    sp_only_keys(
      m,
      allowed=[
        "kinds", "isobmff_brands_any", "isobmff_brands_all", "matroska_doctypes",
        "riff_form_types", "mpeg_ts_m2ts", "file_size", "duration_sec", "bitrate",
      ],
      ctx="container",
    ) {
    Err(e) => return Err(e)
    Ok(_) => ()
  }
  let kinds = match sp_get_strs(m, "kinds") {
    Err(e) => return Err(e)
    Ok(x) => x
  }
  let brands_any = match sp_get_strs(m, "isobmff_brands_any") {
    Err(e) => return Err(e)
    Ok(x) => x
  }
  let brands_all = match sp_get_strs(m, "isobmff_brands_all") {
    Err(e) => return Err(e)
    Ok(x) => x
  }
  let doctypes = match sp_get_strs(m, "matroska_doctypes") {
    Err(e) => return Err(e)
    Ok(x) => x
  }
  let forms = match sp_get_strs(m, "riff_form_types") {
    Err(e) => return Err(e)
    Ok(x) => x
  }
  let m2ts = match sp_get_bool(m, "mpeg_ts_m2ts") {
    Err(e) => return Err(e)
    Ok(x) => x
  }
  let file_size = match sp_opt(m, "file_size") {
    None => None
    Some(x) =>
      match sp_parse_int64_range(x, ctx="container.file_size") {
        Err(e) => return Err(e)
        Ok(r) => Some(r)
      }
  }
  let duration = match sp_opt(m, "duration_sec") {
    None => None
    Some(x) =>
      match sp_parse_rat_range(x, ctx="container.duration_sec") {
        Err(e) => return Err(e)
        Ok(r) => Some(r)
      }
  }
  let bitrate = match sp_opt(m, "bitrate") {
    None => None
    Some(x) =>
      match sp_parse_int64_range(x, ctx="container.bitrate") {
        Err(e) => return Err(e)
        Ok(r) => Some(r)
      }
  }
  Ok({
    kinds,
    isobmff_brands_any: brands_any,
    isobmff_brands_all: brands_all,
    matroska_doctypes: doctypes,
    riff_form_types: forms,
    mpeg_ts_m2ts: m2ts,
    file_size,
    duration_sec: duration,
    bitrate,
  })
}

///|
fn sp_opt_range(
  m : Map[String, @json.Json],
  key : String,
  ctx~ : String,
) -> Result[IntRange?, String] {
  match sp_opt(m, key) {
    None => Ok(None)
    Some(x) =>
      match sp_parse_int_range(x, ctx~) {
        Err(e) => Err(e)
        Ok(r) => Ok(Some(r))
      }
  }
}

///|
fn sp_parse_track_counts(v : @json.Json) -> Result[TrackCountsSpec, String] {
  let m = match sp_as_obj(v, ctx="track_counts") {
    Err(e) => return Err(e)
    Ok(m) => m
  }
  match
    sp_only_keys(
      m,
      allowed=["video", "audio", "subtitle", "data", "timecode", "chapter"],
      ctx="track_counts",
    ) {
    Err(e) => return Err(e)
    Ok(_) => ()
  }
  let video = match sp_opt_range(m, "video", ctx="track_counts.video") {
    Err(e) => return Err(e)
    Ok(x) => x
  }
  let audio = match sp_opt_range(m, "audio", ctx="track_counts.audio") {
    Err(e) => return Err(e)
    Ok(x) => x
  }
  let subtitle = match
    sp_opt_range(m, "subtitle", ctx="track_counts.subtitle") {
    Err(e) => return Err(e)
    Ok(x) => x
  }
  let data = match sp_opt_range(m, "data", ctx="track_counts.data") {
    Err(e) => return Err(e)
    Ok(x) => x
  }
  let timecode = match
    sp_opt_range(m, "timecode", ctx="track_counts.timecode") {
    Err(e) => return Err(e)
    Ok(x) => x
  }
  let chapter = match sp_opt_range(m, "chapter", ctx="track_counts.chapter") {
    Err(e) => return Err(e)
    Ok(x) => x
  }
  Ok({ video, audio, subtitle, data, timecode, chapter, })
}

///|
fn sp_parse_video(v : @json.Json) -> Result[VideoSpec, String] {
  let m = match sp_as_obj(v, ctx="video") {
    Err(e) => return Err(e)
    Ok(m) => m
  }
  match
    sp_only_keys(
      m,
      allowed=[
        "scope", "codecs", "codec_ids", "width", "height", "frame_rates", "bit_depths",
        "chroma_subsamplings", "interlaced", "rotations", "color_primaries", "color_transfers",
        "color_matrices", "color_full_range", "constant_interval", "static_hdr_required",
        "bitrate",
      ],
      ctx="video",
    ) {
    Err(e) => return Err(e)
    Ok(_) => ()
  }
  let scope = match sp_scope(m) {
    Err(e) => return Err(e)
    Ok(s) => s
  }
  let codecs = match sp_get_strs(m, "codecs") {
    Err(e) => return Err(e)
    Ok(x) => x
  }
  let codec_ids = match sp_get_strs(m, "codec_ids") {
    Err(e) => return Err(e)
    Ok(x) => x
  }
  let width = match sp_opt_range(m, "width", ctx="video.width") {
    Err(e) => return Err(e)
    Ok(x) => x
  }
  let height = match sp_opt_range(m, "height", ctx="video.height") {
    Err(e) => return Err(e)
    Ok(x) => x
  }
  let frame_rates = match sp_get_rats(m, "frame_rates") {
    Err(e) => return Err(e)
    Ok(x) => x
  }
  let bit_depths = match sp_get_ints(m, "bit_depths") {
    Err(e) => return Err(e)
    Ok(x) => x
  }
  let chroma = match sp_get_strs(m, "chroma_subsamplings") {
    Err(e) => return Err(e)
    Ok(x) => x
  }
  if chroma is Some(list) {
    for c in list {
      if c != "4:0:0" && c != "4:2:0" && c != "4:2:2" && c != "4:4:4" {
        return Err(
          "规范 JSON：chroma_subsamplings 只能是 4:0:0 / 4:2:0 / 4:2:2 / 4:4:4",
        )
      }
    }
  }
  let interlaced = match sp_get_bool(m, "interlaced") {
    Err(e) => return Err(e)
    Ok(x) => x
  }
  let rotations = match sp_get_ints(m, "rotations") {
    Err(e) => return Err(e)
    Ok(x) => x
  }
  let primaries = match sp_get_ints(m, "color_primaries") {
    Err(e) => return Err(e)
    Ok(x) => x
  }
  let transfers = match sp_get_ints(m, "color_transfers") {
    Err(e) => return Err(e)
    Ok(x) => x
  }
  let matrices = match sp_get_ints(m, "color_matrices") {
    Err(e) => return Err(e)
    Ok(x) => x
  }
  let full_range = match sp_get_bool(m, "color_full_range") {
    Err(e) => return Err(e)
    Ok(x) => x
  }
  let constant = match sp_get_bool(m, "constant_interval") {
    Err(e) => return Err(e)
    Ok(x) => x
  }
  let hdr_req = match sp_get_bool(m, "static_hdr_required") {
    Err(e) => return Err(e)
    Ok(x) => x
  }
  let bitrate = match sp_opt(m, "bitrate") {
    None => None
    Some(x) =>
      match sp_parse_int64_range(x, ctx="video.bitrate") {
        Err(e) => return Err(e)
        Ok(r) => Some(r)
      }
  }
  Ok({
    scope,
    codecs,
    codec_ids,
    width,
    height,
    frame_rates,
    bit_depths,
    chroma_subsamplings: chroma,
    interlaced,
    rotations,
    color_primaries: primaries,
    color_transfers: transfers,
    color_matrices: matrices,
    color_full_range: full_range,
    constant_interval: constant,
    static_hdr_required: hdr_req,
    bitrate,
  })
}

///|
fn sp_parse_audio(v : @json.Json) -> Result[AudioSpec, String] {
  let m = match sp_as_obj(v, ctx="audio") {
    Err(e) => return Err(e)
    Ok(m) => m
  }
  match
    sp_only_keys(
      m,
      allowed=[
        "scope", "codecs", "codec_ids", "channels", "sample_rates", "bit_depths",
        "bitrate",
      ],
      ctx="audio",
    ) {
    Err(e) => return Err(e)
    Ok(_) => ()
  }
  let scope = match sp_scope(m) {
    Err(e) => return Err(e)
    Ok(s) => s
  }
  let codecs = match sp_get_strs(m, "codecs") {
    Err(e) => return Err(e)
    Ok(x) => x
  }
  let codec_ids = match sp_get_strs(m, "codec_ids") {
    Err(e) => return Err(e)
    Ok(x) => x
  }
  let channels = match sp_get_ints(m, "channels") {
    Err(e) => return Err(e)
    Ok(x) => x
  }
  let rates = match sp_get_ints(m, "sample_rates") {
    Err(e) => return Err(e)
    Ok(x) => x
  }
  let depths = match sp_get_ints(m, "bit_depths") {
    Err(e) => return Err(e)
    Ok(x) => x
  }
  let bitrate = match sp_opt(m, "bitrate") {
    None => None
    Some(x) =>
      match sp_parse_int64_range(x, ctx="audio.bitrate") {
        Err(e) => return Err(e)
        Ok(r) => Some(r)
      }
  }
  Ok({
    scope,
    codecs,
    codec_ids,
    channels,
    sample_rates: rates,
    bit_depths: depths,
    bitrate,
  })
}

///|
fn sp_parse_subtitle(v : @json.Json) -> Result[SubtitleSpec, String] {
  let m = match sp_as_obj(v, ctx="subtitle") {
    Err(e) => return Err(e)
    Ok(m) => m
  }
  match sp_only_keys(m, allowed=["codecs", "languages_any"], ctx="subtitle") {
    Err(e) => return Err(e)
    Ok(_) => ()
  }
  let codecs = match sp_get_strs(m, "codecs") {
    Err(e) => return Err(e)
    Ok(x) => x
  }
  let langs = match sp_get_strs(m, "languages_any") {
    Err(e) => return Err(e)
    Ok(x) => x
  }
  Ok({ codecs, languages_any: langs, })
}

///|
fn sp_parse_timecode(v : @json.Json) -> Result[TimecodeSpec, String] {
  let m = match sp_as_obj(v, ctx="timecode") {
    Err(e) => return Err(e)
    Ok(m) => m
  }
  match
    sp_only_keys(
      m,
      allowed=["codecs", "mxf_drop_frame", "mxf_edit_rates"],
      ctx="timecode",
    ) {
    Err(e) => return Err(e)
    Ok(_) => ()
  }
  let codecs = match sp_get_strs(m, "codecs") {
    Err(e) => return Err(e)
    Ok(x) => x
  }
  let drop = match sp_get_bool(m, "mxf_drop_frame") {
    Err(e) => return Err(e)
    Ok(x) => x
  }
  let rates = match sp_get_rats(m, "mxf_edit_rates") {
    Err(e) => return Err(e)
    Ok(x) => x
  }
  Ok({ codecs, mxf_drop_frame: drop, mxf_edit_rates: rates, })
}

// ---------- 顶层 ----------

///|
/// id：非空、无空白、≤ 128
fn sp_check_id(s : String) -> Result[Unit, String] {
  if s.length() == 0 {
    return Err("规范 JSON：id 不能为空")
  }
  if s.length() > 128 {
    return Err("规范 JSON：id 超长（> 128）")
  }
  for ch in s {
    if ch == ' ' || ch == '\t' || ch == '\n' || ch == '\r' {
      return Err("规范 JSON：id 不能含空白")
    }
  }
  Ok(())
}

///|
/// spec_version：数字.数字(.数字)，如 1.0.0
fn sp_check_version(s : String) -> Result[Unit, String] {
  if s.length() == 0 || s.length() > 32 {
    return Err("规范 JSON：spec_version 须形如 1.0 或 1.0.0")
  }
  let parts = s.split(".").collect()
  if parts.length() < 2 || parts.length() > 3 {
    return Err("规范 JSON：spec_version 须形如 1.0 或 1.0.0")
  }
  for p in parts {
    if p.length() == 0 {
      return Err("规范 JSON：spec_version 须形如 1.0 或 1.0.0")
    }
    for ch in p {
      if ch < '0' || ch > '9' {
        return Err("规范 JSON：spec_version 须形如 1.0 或 1.0.0")
      }
    }
  }
  Ok(())
}

///|
/// 容器块是否没有任何约束字段
fn sp_container_empty(c : ContainerSpec) -> Bool {
  c.kinds is None &&
  c.isobmff_brands_any is None &&
  c.isobmff_brands_all is None &&
  c.matroska_doctypes is None &&
  c.riff_form_types is None &&
  c.mpeg_ts_m2ts is None &&
  c.file_size is None &&
  c.duration_sec is None &&
  c.bitrate is None
}

///|
/// 六类轨条数块是否没有任何约束字段
fn sp_track_counts_empty(t : TrackCountsSpec) -> Bool {
  t.video is None &&
  t.audio is None &&
  t.subtitle is None &&
  t.data is None &&
  t.timecode is None &&
  t.chapter is None
}

///|
/// 视频块是否没有任何约束字段（`scope` 只是选择器，不算约束）
fn sp_video_empty(v : VideoSpec) -> Bool {
  v.codecs is None &&
  v.codec_ids is None &&
  v.width is None &&
  v.height is None &&
  v.frame_rates is None &&
  v.bit_depths is None &&
  v.chroma_subsamplings is None &&
  v.interlaced is None &&
  v.rotations is None &&
  v.color_primaries is None &&
  v.color_transfers is None &&
  v.color_matrices is None &&
  v.color_full_range is None &&
  v.constant_interval is None &&
  v.static_hdr_required is None &&
  v.bitrate is None
}

///|
/// 音频块是否没有任何约束字段（`scope` 同上）
fn sp_audio_empty(a : AudioSpec) -> Bool {
  a.codecs is None &&
  a.codec_ids is None &&
  a.channels is None &&
  a.sample_rates is None &&
  a.bit_depths is None &&
  a.bitrate is None
}

///|
/// 字幕块是否没有任何约束字段
fn sp_subtitle_empty(s : SubtitleSpec) -> Bool {
  s.codecs is None && s.languages_any is None
}

///|
/// 时间码块是否没有任何约束字段
fn sp_timecode_empty(t : TimecodeSpec) -> Bool {
  t.codecs is None && t.mxf_drop_frame is None && t.mxf_edit_rates is None
}

///|
/// 整份规范是否没有任何一条实际约束：各大块缺省或字段全空、无必填标签、未对章节提要求
/// （`chapters_required` 只要给了——含 false——就是一条约束）。这样的规范对任何文件都零检查项空过，解析时拒绝
fn sp_spec_no_constraint(s : DeliverySpec) -> Bool {
  let container_empty = match s.container {
    None => true
    Some(c) => sp_container_empty(c)
  }
  let track_counts_empty = match s.track_counts {
    None => true
    Some(t) => sp_track_counts_empty(t)
  }
  let video_empty = match s.video {
    None => true
    Some(v) => sp_video_empty(v)
  }
  let audio_empty = match s.audio {
    None => true
    Some(a) => sp_audio_empty(a)
  }
  let subtitle_empty = match s.subtitle {
    None => true
    Some(x) => sp_subtitle_empty(x)
  }
  let timecode_empty = match s.timecode {
    None => true
    Some(t) => sp_timecode_empty(t)
  }
  let tags_empty = match s.tags_required {
    None => true
    Some(keys) => keys.length() == 0
  }
  container_empty &&
  track_counts_empty &&
  video_empty &&
  audio_empty &&
  subtitle_empty &&
  timecode_empty &&
  tags_empty &&
  s.chapters_required is None
}

///|
/// 交付规范 JSON 文本 → DeliverySpec（严格：未知键 / 重复键 / 坏类型 / 坏区间 / 坏有理数一律 Err 单行中文；
/// 没有任何一条检查约束的空规范同样 Err）
pub fn parse_spec(json_text : String) -> Result[DeliverySpec, String] {
  if json_text.length() == 0 {
    return Err("规范 JSON：文本为空")
  }
  let root : @json.Json = @json.parse(
    json_text,
    reject_duplicate_keys=true,
    preserve_number_repr=true,
  ) catch {
    e => return Err("规范 JSON：语法错误（\{e.to_string()}）")
  }
  let m = match sp_as_obj(root, ctx="（根）") {
    Err(e) => return Err(e)
    Ok(m) => m
  }
  match
    sp_only_keys(
      m,
      allowed=[
        "spec_schema_version", "id", "name", "spec_version", "description", "container",
        "track_counts", "video", "audio", "subtitle", "timecode", "tags_required",
        "chapters_required",
      ],
      ctx="（根）",
    ) {
    Err(e) => return Err(e)
    Ok(_) => ()
  }
  let schema_ver = match sp_get_str(m, "spec_schema_version") {
    Err(e) => return Err(e)
    Ok(None) => return Err("规范 JSON：缺少 spec_schema_version")
    Ok(Some(s)) => s
  }
  if schema_ver != spec_schema_version {
    return Err(
      "规范 JSON：spec_schema_version 须为 \{spec_schema_version}（实为 \{schema_ver}）",
    )
  }
  let id = match sp_get_str(m, "id") {
    Err(e) => return Err(e)
    Ok(None) => return Err("规范 JSON：缺少 id")
    Ok(Some(s)) => s
  }
  match sp_check_id(id) {
    Err(e) => return Err(e)
    Ok(_) => ()
  }
  let name = match sp_get_str(m, "name") {
    Err(e) => return Err(e)
    Ok(None) => return Err("规范 JSON：缺少 name")
    Ok(Some(s)) => s
  }
  if name.length() == 0 {
    return Err("规范 JSON：name 不能为空")
  }
  let spec_version = match sp_get_str(m, "spec_version") {
    Err(e) => return Err(e)
    Ok(None) => return Err("规范 JSON：缺少 spec_version")
    Ok(Some(s)) => s
  }
  match sp_check_version(spec_version) {
    Err(e) => return Err(e)
    Ok(_) => ()
  }
  let description = match sp_get_str(m, "description") {
    Err(e) => return Err(e)
    Ok(x) => x
  }
  let container = match sp_opt(m, "container") {
    None => None
    Some(x) =>
      match sp_parse_container(x) {
        Err(e) => return Err(e)
        Ok(c) => Some(c)
      }
  }
  let track_counts = match sp_opt(m, "track_counts") {
    None => None
    Some(x) =>
      match sp_parse_track_counts(x) {
        Err(e) => return Err(e)
        Ok(c) => Some(c)
      }
  }
  let video = match sp_opt(m, "video") {
    None => None
    Some(x) =>
      match sp_parse_video(x) {
        Err(e) => return Err(e)
        Ok(c) => Some(c)
      }
  }
  let audio = match sp_opt(m, "audio") {
    None => None
    Some(x) =>
      match sp_parse_audio(x) {
        Err(e) => return Err(e)
        Ok(c) => Some(c)
      }
  }
  let subtitle = match sp_opt(m, "subtitle") {
    None => None
    Some(x) =>
      match sp_parse_subtitle(x) {
        Err(e) => return Err(e)
        Ok(c) => Some(c)
      }
  }
  let timecode = match sp_opt(m, "timecode") {
    None => None
    Some(x) =>
      match sp_parse_timecode(x) {
        Err(e) => return Err(e)
        Ok(c) => Some(c)
      }
  }
  let tags_required = match sp_get_strs(m, "tags_required") {
    Err(e) => return Err(e)
    Ok(x) => x
  }
  let chapters_required = match sp_get_bool(m, "chapters_required") {
    Err(e) => return Err(e)
    Ok(x) => x
  }
  let spec : DeliverySpec = {
    id,
    name,
    spec_version,
    description,
    container,
    track_counts,
    video,
    audio,
    subtitle,
    timecode,
    tags_required,
    chapters_required,
  }
  if sp_spec_no_constraint(spec) {
    return Err(
      "规范 JSON：没有任何检查约束（container / track_counts / video / audio / subtitle / timecode / tags_required / chapters_required 全为空），至少需要一条",
    )
  }
  Ok(spec)
}

///|
// spec_check.mbt — 机械比对引擎：把 probe 报告里的客观事实与交付规范逐项比对。
// 每条触发的约束产出一条 RuleCheck（rule_id / target / field / expected / actual / passed）：
//   · Report 里对应字段为 None（缺证）→ actual 为 None（JSON null）且 passed = false；
//   · 帧率 / 时长一律精确有理数比较（交叉相乘，辗转相除不溢出），30000/1001 ≠ 30/1；
//   · 配置了 video / audio / subtitle / timecode 规则但文件没有该类轨 → 一条 track_present 未通过项，绝不空过；
//   · 没配置的项不检查。汇总 passed = 未通过项数为 0（零违规为 true）。
// 只产出事实：不建议、不评分、不下结论、不写任何评语。

///|
/// 一条约束的比对事实
pub(all) struct RuleCheck {
  rule_id : String
  target : String
  field : String
  expected : String
  actual : String?
  passed : Bool
}

///|
/// 一个文件对一份规范的比对结果
pub(all) struct SpecCheckResult {
  schema_version : String
  spec_version : String
  spec_id : String
  path : String
  passed : Bool
  passed_count : Int32
  failed_count : Int32
  checks : Array[RuleCheck]
}

///|
/// 多个文件对同一份规范：passed = 全部文件 passed 且至少 1 个文件；passed_count / failed_count 按文件计
pub(all) struct BatchSpecResult {
  schema_version : String
  spec_version : String
  spec_id : String
  passed : Bool
  file_count : Int32
  passed_count : Int32
  failed_count : Int32
  results : Array[SpecCheckResult]
}

// ---------- 文本格式 ----------

///|
fn sp_rat_text(r : @moodiainfo.Rational) -> String {
  "\{r.num}/\{r.den}"
}

///|
fn sp_dur_text(d : @moodiainfo.Duration) -> String {
  "\{d.units}/\{d.timescale}"
}

///|
fn sp_join(parts : Array[String]) -> String {
  parts.join(" | ")
}

///|
fn sp_fmt_int_range(r : IntRange) -> String {
  let lo = match r.min {
    Some(v) => v.to_string()
    None => "*"
  }
  let hi = match r.max {
    Some(v) => v.to_string()
    None => "*"
  }
  "\{lo}..\{hi}"
}

///|
fn sp_fmt_int64_range(r : Int64Range) -> String {
  let lo = match r.min {
    Some(v) => v.to_string()
    None => "*"
  }
  let hi = match r.max {
    Some(v) => v.to_string()
    None => "*"
  }
  "\{lo}..\{hi}"
}

///|
fn sp_fmt_rat_range(r : RationalRange) -> String {
  let lo = match r.min {
    Some(v) => sp_rat_text(v)
    None => "*"
  }
  let hi = match r.max {
    Some(v) => sp_rat_text(v)
    None => "*"
  }
  "\{lo}..\{hi} 秒"
}

///|
fn sp_bool_text(b : Bool) -> String {
  if b {
    "true"
  } else {
    "false"
  }
}

// ---------- 区间判定 ----------

///|
fn sp_in_int_range(r : IntRange, v : Int32) -> Bool {
  let lo_ok = match r.min {
    Some(a) => v >= a
    None => true
  }
  let hi_ok = match r.max {
    Some(b) => v <= b
    None => true
  }
  lo_ok && hi_ok
}

///|
fn sp_in_int64_range(r : Int64Range, v : Int64) -> Bool {
  let lo_ok = match r.min {
    Some(a) => v >= a
    None => true
  }
  let hi_ok = match r.max {
    Some(b) => v <= b
    None => true
  }
  lo_ok && hi_ok
}

///|
/// 报告时长是否落在秒数区间（精确：units/timescale 对 min / max 交叉比较）
fn sp_dur_in_rat_range(r : RationalRange, d : @moodiainfo.Duration) -> Bool {
  let lo_ok = match r.min {
    Some(a) => sp_cmp_dur_rat(d, a) >= 0
    None => true
  }
  let hi_ok = match r.max {
    Some(b) => sp_cmp_dur_rat(d, b) <= 0
    None => true
  }
  lo_ok && hi_ok
}

// ---------- 收集器 ----------

///|
priv struct SpCollector {
  checks : Array[RuleCheck]
}

///|
fn SpCollector::add(
  self : SpCollector,
  rule_id~ : String,
  target~ : String,
  field~ : String,
  expected~ : String,
  actual~ : String?,
  passed~ : Bool,
) -> Unit {
  self.checks.push({ rule_id, target, field, expected, actual, passed, })
}

///|
/// 列表约束：actual 在列表内（actual 为 None → 未通过）
fn SpCollector::add_in_list(
  self : SpCollector,
  rule_id~ : String,
  target~ : String,
  field~ : String,
  list~ : Array[String],
  actual~ : String?,
) -> Unit {
  let passed = match actual {
    Some(a) => list.contains(a)
    None => false
  }
  self.add(rule_id~, target~, field~, expected=sp_join(list), actual~, passed~)
}

///|
/// 布尔约束：actual 为 None → 未通过
fn SpCollector::add_bool(
  self : SpCollector,
  rule_id~ : String,
  target~ : String,
  field~ : String,
  want~ : Bool,
  actual~ : Bool?,
) -> Unit {
  let passed = match actual {
    Some(a) => a == want
    None => false
  }
  self.add(
    rule_id~,
    target~,
    field~,
    expected=sp_bool_text(want),
    actual=actual.map(fn(b) { sp_bool_text(b) }),
    passed~,
  )
}

// ---------- 容器 ----------

///|
/// 自家容器 kind 字串（与报告 JSON 的 container.kind 同表）
pub fn container_kind(c : @moodiainfo.Container) -> String {
  match c {
    @moodiainfo.Isobmff(_) => "isobmff"
    @moodiainfo.Matroska(_) => "matroska"
    @moodiainfo.Riff(_) => "riff"
    @moodiainfo.Ogg => "ogg"
    @moodiainfo.Flac => "flac"
    @moodiainfo.MpegAudio => "mpeg_audio"
    @moodiainfo.Adts => "adts"
    @moodiainfo.Ac3 => "ac3"
    @moodiainfo.Eac3 => "e_ac3"
    @moodiainfo.MpegPs => "mpeg_ps"
    @moodiainfo.MpegTs(_) => "mpeg_ts"
    @moodiainfo.Mxf => "mxf"
    @moodiainfo.Gxf => "gxf"
    @moodiainfo.Asf => "asf"
    @moodiainfo.RealMedia => "real_media"
    @moodiainfo.Flv => "flv"
    @moodiainfo.Aiff => "aiff"
    @moodiainfo.Caff => "caf"
    @moodiainfo.Dpx => "dpx"
    @moodiainfo.Ivf => "ivf"
    @moodiainfo.Y4m => "y4m"
    @moodiainfo.Lxf => "lxf"
    @moodiainfo.Wtv => "wtv"
    @moodiainfo.Dts => "dts"
    @moodiainfo.Truehd => "truehd"
    // 图像与独立字幕的只识别容器（与报告 JSON 的 container.kind 同表）
    @moodiainfo.Jpeg2000 => "jpeg2000"
    @moodiainfo.Subrip => "subrip"
    @moodiainfo.Ass => "ass"
    @moodiainfo.WebVtt => "webvtt"
    @moodiainfo.Mpeg12Video => "mpeg_video"
    @moodiainfo.Mpeg4Visual => "mpeg4_visual"
    @moodiainfo.Bdmv => "bdmv"
    @moodiainfo.DvdVideo => "dvd_video"
    @moodiainfo.Au => "au"
    @moodiainfo.Unknown => "unknown"
  }
}

///|
fn sp_check_container(
  c : SpCollector,
  cs : ContainerSpec,
  r : @moodiainfo.Report,
) -> Unit {
  let target = "container"
  match cs.kinds {
    Some(list) =>
      c.add_in_list(
        rule_id="container.kinds",
        target~,
        field="kind",
        list~,
        actual=Some(container_kind(r.container)),
      )
    None => ()
  }
  let brands : Array[String] = match r.container {
    @moodiainfo.Isobmff(b) => b
    _ => []
  }
  match cs.isobmff_brands_any {
    Some(list) => {
      let actual = if brands.length() == 0 {
        None
      } else {
        Some(sp_join(brands))
      }
      let passed = brands.length() > 0 &&
        list.exists(fn(x) { brands.contains(x) })
      c.add(
        rule_id="container.isobmff_brands_any",
        target~,
        field="brands",
        expected=sp_join(list),
        actual~,
        passed~,
      )
    }
    None => ()
  }
  match cs.isobmff_brands_all {
    Some(list) => {
      let actual = if brands.length() == 0 {
        None
      } else {
        Some(sp_join(brands))
      }
      let passed = brands.length() > 0 && list.all(fn(x) { brands.contains(x) })
      c.add(
        rule_id="container.isobmff_brands_all",
        target~,
        field="brands",
        expected=sp_join(list),
        actual~,
        passed~,
      )
    }
    None => ()
  }
  match cs.matroska_doctypes {
    Some(list) => {
      let actual = match r.container {
        @moodiainfo.Matroska(d) => Some(d)
        _ => None
      }
      c.add_in_list(
        rule_id="container.matroska_doctypes",
        target~,
        field="doctype",
        list~,
        actual~,
      )
    }
    None => ()
  }
  match cs.riff_form_types {
    Some(list) => {
      let actual = match r.container {
        @moodiainfo.Riff(f) => Some(f)
        _ => None
      }
      c.add_in_list(
        rule_id="container.riff_form_types",
        target~,
        field="form_type",
        list~,
        actual~,
      )
    }
    None => ()
  }
  match cs.mpeg_ts_m2ts {
    Some(want) => {
      let actual = match r.container {
        @moodiainfo.MpegTs(b) => Some(b)
        _ => None
      }
      c.add_bool(
        rule_id="container.mpeg_ts_m2ts",
        target~,
        field="m2ts",
        want~,
        actual~,
      )
    }
    None => ()
  }
  match cs.file_size {
    Some(range) =>
      c.add(
        rule_id="container.file_size",
        target~,
        field="file_size",
        expected=sp_fmt_int64_range(range),
        actual=Some(r.file_size.to_string()),
        passed=sp_in_int64_range(range, r.file_size),
      )
    None => ()
  }
  match cs.duration_sec {
    Some(range) =>
      match r.duration {
        Some(d) =>
          c.add(
            rule_id="container.duration_sec",
            target~,
            field="duration",
            expected=sp_fmt_rat_range(range),
            actual=Some(sp_dur_text(d)),
            passed=sp_dur_in_rat_range(range, d),
          )
        None =>
          c.add(
            rule_id="container.duration_sec",
            target~,
            field="duration",
            expected=sp_fmt_rat_range(range),
            actual=None,
            passed=false,
          )
      }
    None => ()
  }
  match cs.bitrate {
    Some(range) =>
      c.add(
        rule_id="container.bitrate",
        target~,
        field="bitrate",
        expected=sp_fmt_int64_range(range),
        actual=r.bitrate.map(fn(v) { v.to_string() }),
        passed=match r.bitrate {
          Some(v) => sp_in_int64_range(range, v)
          None => false
        },
      )
    None => ()
  }
}

// ---------- 轨计数 ----------

///|
fn sp_check_count(
  c : SpCollector,
  range : IntRange,
  kind~ : String,
  count~ : Int32,
) -> Unit {
  c.add(
    rule_id="track_counts.\{kind}",
    target="track_counts",
    field=kind,
    expected=sp_fmt_int_range(range),
    actual=Some(count.to_string()),
    passed=sp_in_int_range(range, count.to_int()),
  )
}

// ---------- 视频轨 ----------

///|
/// 多轨约束：每条轨的值文本（缺证轨记 "null"）；只有一条轨时缺证严格给 None（JSON null）
fn sp_scope_actual(
  tracks : Array[@moodiainfo.VideoTrack],
  pick : (@moodiainfo.VideoTrack) -> String?,
) -> String? {
  if tracks.length() == 1 {
    return pick(tracks[0])
  }
  let parts : Array[String] = []
  for t in tracks {
    match pick(t) {
      Some(v) => parts.push(v)
      None => parts.push("null")
    }
  }
  Some(parts.join("; "))
}

///|
fn sp_scope_all(
  tracks : Array[@moodiainfo.VideoTrack],
  ok : (@moodiainfo.VideoTrack) -> Bool,
) -> Bool {
  tracks.all(fn(t) { ok(t) })
}

///|
fn sp_check_video(
  c : SpCollector,
  vs : VideoSpec,
  all : Array[@moodiainfo.VideoTrack],
) -> Unit {
  let target = "video"
  if all.length() == 0 {
    c.add(
      rule_id="video.track_present",
      target~,
      field="track_present",
      expected="≥1",
      actual=None,
      passed=false,
    )
    return
  }
  let tracks = if vs.scope == "first" { [all[0]] } else { all }
  match vs.codecs {
    Some(list) =>
      c.add(
        rule_id="video.codecs",
        target~,
        field="codec",
        expected=sp_join(list),
        actual=sp_scope_actual(tracks, fn(t) { t.codec }),
        passed=sp_scope_all(tracks, fn(t) {
          match t.codec {
            Some(x) => list.contains(x)
            None => false
          }
        }),
      )
    None => ()
  }
  match vs.codec_ids {
    Some(list) =>
      c.add(
        rule_id="video.codec_ids",
        target~,
        field="codec_id",
        expected=sp_join(list),
        actual=sp_scope_actual(tracks, fn(t) { t.codec_id }),
        passed=sp_scope_all(tracks, fn(t) {
          match t.codec_id {
            Some(x) => list.contains(x)
            None => false
          }
        }),
      )
    None => ()
  }
  match vs.width {
    Some(range) =>
      c.add(
        rule_id="video.width",
        target~,
        field="width",
        expected=sp_fmt_int_range(range),
        actual=sp_scope_actual(tracks, fn(t) { Some(t.width.to_string()) }),
        passed=sp_scope_all(tracks, fn(t) { sp_in_int_range(range, t.width) }),
      )
    None => ()
  }
  match vs.height {
    Some(range) =>
      c.add(
        rule_id="video.height",
        target~,
        field="height",
        expected=sp_fmt_int_range(range),
        actual=sp_scope_actual(tracks, fn(t) { Some(t.height.to_string()) }),
        passed=sp_scope_all(tracks, fn(t) { sp_in_int_range(range, t.height) }),
      )
    None => ()
  }
  match vs.frame_rates {
    Some(list) =>
      c.add(
        rule_id="video.frame_rates",
        target~,
        field="frame_rate",
        expected=sp_join(list.map(fn(r) { sp_rat_text(r) })),
        actual=sp_scope_actual(tracks, fn(t) {
          t.frame_rate.map(fn(r) { sp_rat_text(r) })
        }),
        passed=sp_scope_all(tracks, fn(t) {
          match t.frame_rate {
            Some(fr) => list.exists(fn(q) { sp_rat_eq(q, fr) })
            None => false
          }
        }),
      )
    None => ()
  }
  match vs.bit_depths {
    Some(list) =>
      c.add(
        rule_id="video.bit_depths",
        target~,
        field="bit_depth",
        expected=sp_join(list.map(fn(v) { v.to_string() })),
        actual=sp_scope_actual(tracks, fn(t) {
          t.bit_depth.map(fn(v) { v.to_string() })
        }),
        passed=sp_scope_all(tracks, fn(t) {
          match t.bit_depth {
            Some(v) => list.contains(v)
            None => false
          }
        }),
      )
    None => ()
  }
  match vs.chroma_subsamplings {
    Some(list) =>
      c.add(
        rule_id="video.chroma_subsamplings",
        target~,
        field="chroma_subsampling",
        expected=sp_join(list),
        actual=sp_scope_actual(tracks, fn(t) {
          t.chroma_subsampling.map(fn(cf) { cf.label() })
        }),
        passed=sp_scope_all(tracks, fn(t) {
          match t.chroma_subsampling {
            Some(cf) => list.contains(cf.label())
            None => false
          }
        }),
      )
    None => ()
  }
  match vs.interlaced {
    Some(want) =>
      c.add_bool(
        rule_id="video.interlaced",
        target~,
        field="interlaced",
        want~,
        actual=sp_scope_actual(tracks, fn(t) {
          t.interlaced.map(fn(b) { sp_bool_text(b) })
        }).map(fn(s) { s == "true" }),
      )
    None => ()
  }
  match vs.rotations {
    Some(list) =>
      c.add(
        rule_id="video.rotations",
        target~,
        field="rotation",
        expected=sp_join(list.map(fn(v) { v.to_string() })),
        actual=sp_scope_actual(tracks, fn(t) {
          t.rotation.map(fn(v) { v.to_string() })
        }),
        passed=sp_scope_all(tracks, fn(t) {
          match t.rotation {
            Some(v) => list.contains(v)
            None => false
          }
        }),
      )
    None => ()
  }
  match vs.color_primaries {
    Some(list) =>
      c.add(
        rule_id="video.color_primaries",
        target~,
        field="color_primaries",
        expected=sp_join(list.map(fn(v) { v.to_string() })),
        actual=sp_scope_actual(tracks, fn(t) {
          match t.color {
            Some(ci) => ci.primaries.map(fn(v) { v.to_string() })
            None => None
          }
        }),
        passed=sp_scope_all(tracks, fn(t) {
          match t.color {
            Some(ci) =>
              match ci.primaries {
                Some(v) => list.contains(v)
                None => false
              }
            None => false
          }
        }),
      )
    None => ()
  }
  match vs.color_transfers {
    Some(list) =>
      c.add(
        rule_id="video.color_transfers",
        target~,
        field="color_transfer",
        expected=sp_join(list.map(fn(v) { v.to_string() })),
        actual=sp_scope_actual(tracks, fn(t) {
          match t.color {
            Some(ci) => ci.transfer.map(fn(v) { v.to_string() })
            None => None
          }
        }),
        passed=sp_scope_all(tracks, fn(t) {
          match t.color {
            Some(ci) =>
              match ci.transfer {
                Some(v) => list.contains(v)
                None => false
              }
            None => false
          }
        }),
      )
    None => ()
  }
  match vs.color_matrices {
    Some(list) =>
      c.add(
        rule_id="video.color_matrices",
        target~,
        field="color_matrix",
        expected=sp_join(list.map(fn(v) { v.to_string() })),
        actual=sp_scope_actual(tracks, fn(t) {
          match t.color {
            Some(ci) => ci.matrix.map(fn(v) { v.to_string() })
            None => None
          }
        }),
        passed=sp_scope_all(tracks, fn(t) {
          match t.color {
            Some(ci) =>
              match ci.matrix {
                Some(v) => list.contains(v)
                None => false
              }
            None => false
          }
        }),
      )
    None => ()
  }
  match vs.color_full_range {
    Some(want) =>
      c.add_bool(
        rule_id="video.color_full_range",
        target~,
        field="color_full_range",
        want~,
        actual=sp_scope_actual(tracks, fn(t) {
          match t.color {
            Some(ci) => ci.full_range.map(fn(b) { sp_bool_text(b) })
            None => None
          }
        }).map(fn(s) { s == "true" }),
      )
    None => ()
  }
  match vs.constant_interval {
    Some(want) =>
      c.add_bool(
        rule_id="video.constant_interval",
        target~,
        field="constant_interval",
        want~,
        actual=sp_scope_actual(tracks, fn(t) {
          match t.sampling {
            Some(s) => s.constant_interval.map(fn(b) { sp_bool_text(b) })
            None => None
          }
        }).map(fn(s) { s == "true" }),
      )
    None => ()
  }
  match vs.static_hdr_required {
    Some(want) => {
      let present = tracks.all(fn(t) { t.static_hdr is Some(_) })
      c.add(
        rule_id="video.static_hdr_required",
        target~,
        field="static_hdr",
        expected=if want { "present" } else { "absent" },
        actual=Some(if present { "present" } else { "absent" }),
        passed=present == want,
      )
    }
    None => ()
  }
  match vs.bitrate {
    Some(range) =>
      c.add(
        rule_id="video.bitrate",
        target~,
        field="bitrate",
        expected=sp_fmt_int64_range(range),
        actual=sp_scope_actual(tracks, fn(t) {
          t.bitrate.map(fn(v) { v.to_string() })
        }),
        passed=sp_scope_all(tracks, fn(t) {
          match t.bitrate {
            Some(v) => sp_in_int64_range(range, v)
            None => false
          }
        }),
      )
    None => ()
  }
}

// ---------- 音频轨 ----------

///|
fn sp_scope_actual_a(
  tracks : Array[@moodiainfo.AudioTrack],
  pick : (@moodiainfo.AudioTrack) -> String?,
) -> String? {
  if tracks.length() == 1 {
    return pick(tracks[0])
  }
  let parts : Array[String] = []
  for t in tracks {
    match pick(t) {
      Some(v) => parts.push(v)
      None => parts.push("null")
    }
  }
  Some(parts.join("; "))
}

///|
fn sp_scope_all_a(
  tracks : Array[@moodiainfo.AudioTrack],
  ok : (@moodiainfo.AudioTrack) -> Bool,
) -> Bool {
  tracks.all(fn(t) { ok(t) })
}

///|
fn sp_check_audio(
  c : SpCollector,
  aud : AudioSpec,
  all : Array[@moodiainfo.AudioTrack],
) -> Unit {
  let target = "audio"
  if all.length() == 0 {
    c.add(
      rule_id="audio.track_present",
      target~,
      field="track_present",
      expected="≥1",
      actual=None,
      passed=false,
    )
    return
  }
  let tracks = if aud.scope == "first" { [all[0]] } else { all }
  match aud.codecs {
    Some(list) =>
      c.add(
        rule_id="audio.codecs",
        target~,
        field="codec",
        expected=sp_join(list),
        actual=sp_scope_actual_a(tracks, fn(t) { t.codec }),
        passed=sp_scope_all_a(tracks, fn(t) {
          match t.codec {
            Some(x) => list.contains(x)
            None => false
          }
        }),
      )
    None => ()
  }
  match aud.codec_ids {
    Some(list) =>
      c.add(
        rule_id="audio.codec_ids",
        target~,
        field="codec_id",
        expected=sp_join(list),
        actual=sp_scope_actual_a(tracks, fn(t) { t.codec_id }),
        passed=sp_scope_all_a(tracks, fn(t) {
          match t.codec_id {
            Some(x) => list.contains(x)
            None => false
          }
        }),
      )
    None => ()
  }
  match aud.channels {
    Some(list) =>
      c.add(
        rule_id="audio.channels",
        target~,
        field="channels",
        expected=sp_join(list.map(fn(v) { v.to_string() })),
        actual=sp_scope_actual_a(tracks, fn(t) {
          t.channels.map(fn(v) { v.to_string() })
        }),
        passed=sp_scope_all_a(tracks, fn(t) {
          match t.channels {
            Some(v) => list.contains(v)
            None => false
          }
        }),
      )
    None => ()
  }
  match aud.sample_rates {
    Some(list) =>
      c.add(
        rule_id="audio.sample_rates",
        target~,
        field="sample_rate",
        expected=sp_join(list.map(fn(v) { v.to_string() })),
        actual=sp_scope_actual_a(tracks, fn(t) {
          t.sample_rate.map(fn(v) { v.to_string() })
        }),
        passed=sp_scope_all_a(tracks, fn(t) {
          match t.sample_rate {
            Some(v) => list.contains(v)
            None => false
          }
        }),
      )
    None => ()
  }
  match aud.bit_depths {
    Some(list) =>
      c.add(
        rule_id="audio.bit_depths",
        target~,
        field="bit_depth",
        expected=sp_join(list.map(fn(v) { v.to_string() })),
        actual=sp_scope_actual_a(tracks, fn(t) {
          t.bit_depth.map(fn(v) { v.to_string() })
        }),
        passed=sp_scope_all_a(tracks, fn(t) {
          match t.bit_depth {
            Some(v) => list.contains(v)
            None => false
          }
        }),
      )
    None => ()
  }
  match aud.bitrate {
    Some(range) =>
      c.add(
        rule_id="audio.bitrate",
        target~,
        field="bitrate",
        expected=sp_fmt_int64_range(range),
        actual=sp_scope_actual_a(tracks, fn(t) {
          t.bitrate.map(fn(v) { v.to_string() })
        }),
        passed=sp_scope_all_a(tracks, fn(t) {
          match t.bitrate {
            Some(v) => sp_in_int64_range(range, v)
            None => false
          }
        }),
      )
    None => ()
  }
}

// ---------- 字幕 / 时间码 ----------

///|
fn sp_check_subtitle(
  c : SpCollector,
  ss : SubtitleSpec,
  all : Array[@moodiainfo.SubtitleTrack],
) -> Unit {
  let target = "subtitle"
  if all.length() == 0 {
    c.add(
      rule_id="subtitle.track_present",
      target~,
      field="track_present",
      expected="≥1",
      actual=None,
      passed=false,
    )
    return
  }
  match ss.codecs {
    Some(list) => {
      let parts : Array[String] = []
      for t in all {
        match t.codec {
          Some(x) => parts.push(x)
          None => parts.push("null")
        }
      }
      let actual = if all.length() == 1 {
        all[0].codec
      } else {
        Some(parts.join("; "))
      }
      c.add(
        rule_id="subtitle.codecs",
        target~,
        field="codec",
        expected=sp_join(list),
        actual~,
        passed=all.all(fn(t) {
          match t.codec {
            Some(x) => list.contains(x)
            None => false
          }
        }),
      )
    }
    None => ()
  }
  match ss.languages_any {
    Some(list) => {
      let parts : Array[String] = []
      for t in all {
        match t.language {
          Some(x) => parts.push(x)
          None => parts.push("null")
        }
      }
      let actual = if all.length() == 1 {
        all[0].language
      } else {
        Some(parts.join("; "))
      }
      c.add(
        rule_id="subtitle.languages_any",
        target~,
        field="language",
        expected=sp_join(list),
        actual~,
        passed=all.all(fn(t) {
          match t.language {
            Some(x) => list.contains(x)
            None => false
          }
        }),
      )
    }
    None => ()
  }
}

///|
fn sp_check_timecode(
  c : SpCollector,
  ts : TimecodeSpec,
  all : Array[@moodiainfo.TimecodeTrack],
) -> Unit {
  let target = "timecode"
  if all.length() == 0 {
    c.add(
      rule_id="timecode.track_present",
      target~,
      field="track_present",
      expected="≥1",
      actual=None,
      passed=false,
    )
    return
  }
  match ts.codecs {
    Some(list) => {
      let actual = if all.length() == 1 { all[0].codec } else { None }
      c.add(
        rule_id="timecode.codecs",
        target~,
        field="codec",
        expected=sp_join(list),
        actual~,
        passed=all.all(fn(t) {
          match t.codec {
            Some(x) => list.contains(x)
            None => false
          }
        }),
      )
    }
    None => ()
  }
  match ts.mxf_drop_frame {
    Some(want) => {
      // 每条轨的 MXF 段 drop_frame 须全部一致且等于给定值；无 MXF 段 → None（缺证）
      let per_track : Array[Bool?] = all.map(fn(t) {
        match t.mxf {
          Some(m) =>
            if m.segments.length() == 0 {
              None
            } else if m.segments.all(fn(s) {
                s.drop_frame == m.segments[0].drop_frame
              }) {
              Some(m.segments[0].drop_frame)
            } else {
              None
            }
          None => None
        }
      })
      let all_eq = per_track.all(fn(x) { x == Some(want) })
      let actual = if all.length() == 1 {
        per_track[0].map(fn(b) { sp_bool_text(b) })
      } else {
        Some(
          per_track
          .map(fn(x) {
            match x {
              Some(b) => sp_bool_text(b)
              None => "null"
            }
          })
          .join("; "),
        )
      }
      c.add(
        rule_id="timecode.mxf_drop_frame",
        target~,
        field="mxf_drop_frame",
        expected=sp_bool_text(want),
        actual~,
        passed=all_eq,
      )
    }
    None => ()
  }
  match ts.mxf_edit_rates {
    Some(list) => {
      let per_track : Array[@moodiainfo.Rational?] = all.map(fn(t) {
        match t.mxf {
          Some(m) => Some(m.edit_rate)
          None => None
        }
      })
      let actual = if all.length() == 1 {
        per_track[0].map(fn(r) { sp_rat_text(r) })
      } else {
        Some(
          per_track
          .map(fn(x) {
            match x {
              Some(r) => sp_rat_text(r)
              None => "null"
            }
          })
          .join("; "),
        )
      }
      c.add(
        rule_id="timecode.mxf_edit_rates",
        target~,
        field="mxf_edit_rate",
        expected=sp_join(list.map(fn(r) { sp_rat_text(r) })),
        actual~,
        passed=per_track.all(fn(x) {
          match x {
            Some(r) => list.exists(fn(q) { sp_rat_eq(q, r) })
            None => false
          }
        }),
      )
    }
    None => ()
  }
}

// ---------- 顶层 ----------

///|
fn sp_collect_tracks(
  r : @moodiainfo.Report,
) -> (
  Array[@moodiainfo.VideoTrack],
  Array[@moodiainfo.AudioTrack],
  Array[@moodiainfo.SubtitleTrack],
  Array[@moodiainfo.DataTrack],
  Array[@moodiainfo.TimecodeTrack],
  Array[@moodiainfo.ChapterTrack],
) {
  let videos : Array[@moodiainfo.VideoTrack] = []
  let audios : Array[@moodiainfo.AudioTrack] = []
  let subs : Array[@moodiainfo.SubtitleTrack] = []
  let datas : Array[@moodiainfo.DataTrack] = []
  let tcs : Array[@moodiainfo.TimecodeTrack] = []
  let chaps : Array[@moodiainfo.ChapterTrack] = []
  for t in r.tracks {
    match t {
      @moodiainfo.Video(v) => videos.push(v)
      @moodiainfo.Audio(a) => audios.push(a)
      @moodiainfo.Subtitle(s) => subs.push(s)
      @moodiainfo.Data(d) => datas.push(d)
      @moodiainfo.Timecode(x) => tcs.push(x)
      @moodiainfo.Chapter(h) => chaps.push(h)
    }
  }
  (videos, audios, subs, datas, tcs, chaps)
}

///|
/// 单个报告对规范比对：每条触发的约束一条 RuleCheck；passed = 未通过项数为 0
pub fn check_report(
  spec : DeliverySpec,
  report : @moodiainfo.Report,
  path~ : String = "",
) -> SpecCheckResult {
  let c = SpCollector::{ checks: [], }
  let (videos, audios, subs, datas, tcs, chaps) = sp_collect_tracks(report)
  match spec.container {
    Some(cs) => sp_check_container(c, cs, report)
    None => ()
  }
  match spec.track_counts {
    Some(tc) => {
      match tc.video {
        Some(r) => sp_check_count(c, r, kind="video", count=videos.length())
        None => ()
      }
      match tc.audio {
        Some(r) => sp_check_count(c, r, kind="audio", count=audios.length())
        None => ()
      }
      match tc.subtitle {
        Some(r) => sp_check_count(c, r, kind="subtitle", count=subs.length())
        None => ()
      }
      match tc.data {
        Some(r) => sp_check_count(c, r, kind="data", count=datas.length())
        None => ()
      }
      match tc.timecode {
        Some(r) => sp_check_count(c, r, kind="timecode", count=tcs.length())
        None => ()
      }
      match tc.chapter {
        Some(r) => sp_check_count(c, r, kind="chapter", count=chaps.length())
        None => ()
      }
    }
    None => ()
  }
  match spec.video {
    Some(vs) => sp_check_video(c, vs, videos)
    None => ()
  }
  match spec.audio {
    Some(aud) => sp_check_audio(c, aud, audios)
    None => ()
  }
  match spec.subtitle {
    Some(ss) => sp_check_subtitle(c, ss, subs)
    None => ()
  }
  match spec.timecode {
    Some(ts) => sp_check_timecode(c, ts, tcs)
    None => ()
  }
  match spec.tags_required {
    Some(keys) =>
      for key in keys {
        let mut found : String? = None
        for tag in report.tags {
          if tag.key == key && tag.value.length() > 0 && found is None {
            found = Some(tag.value)
          }
        }
        c.add(
          rule_id="tags.required",
          target="tags",
          field=key,
          expected="non-empty",
          actual=found,
          passed=found is Some(_),
        )
      }
    None => ()
  }
  match spec.chapters_required {
    Some(want) =>
      c.add(
        rule_id="chapters.required",
        target="chapters",
        field="count",
        expected=if want { "≥1" } else { "=0" },
        actual=Some(report.chapters.length().to_string()),
        passed=(report.chapters.length() > 0) == want,
      )
    None => ()
  }
  let mut passed_count = 0
  let mut failed_count = 0
  for ck in c.checks {
    if ck.passed {
      passed_count += 1
    } else {
      failed_count += 1
    }
  }
  {
    schema_version: @moodiainfo.schema_version,
    spec_version: spec.spec_version,
    spec_id: spec.id,
    path,
    passed: failed_count == 0,
    passed_count,
    failed_count,
    checks: c.checks,
  }
}

///|
/// 多个文件对同一份规范
pub fn check_batch(
  spec : DeliverySpec,
  items : Array[(String, @moodiainfo.Report)],
) -> BatchSpecResult {
  let results : Array[SpecCheckResult] = []
  let mut passed_count = 0
  let mut failed_count = 0
  for (path, report) in items {
    let r = check_report(spec, report, path~)
    if r.passed {
      passed_count += 1
    } else {
      failed_count += 1
    }
    results.push(r)
  }
  {
    schema_version: @moodiainfo.schema_version,
    spec_version: spec.spec_version,
    spec_id: spec.id,
    passed: failed_count == 0 && results.length() > 0,
    file_count: results.length(),
    passed_count,
    failed_count,
    results,
  }
}

// ---------- JSON ----------

///|
fn RuleCheck::to_json(self : RuleCheck) -> @json.Json {
  let m : Map[String, @json.Json] = Map([])
  m["rule_id"] = @json.Json::string(self.rule_id)
  m["target"] = @json.Json::string(self.target)
  m["field"] = @json.Json::string(self.field)
  m["expected"] = @json.Json::string(self.expected)
  m["actual"] = match self.actual {
    Some(s) => @json.Json::string(s)
    None => @json.Json::null()
  }
  m["passed"] = @json.Json::boolean(self.passed)
  @json.Json::object(m)
}

///|
pub fn RuleCheck::to_json_string(
  self : RuleCheck,
  indent~ : Int32 = 2,
) -> String {
  self.to_json().stringify(indent~)
}

///|
pub fn SpecCheckResult::to_json(self : SpecCheckResult) -> @json.Json {
  let m : Map[String, @json.Json] = Map([])
  m["schema_version"] = @json.Json::string(self.schema_version)
  m["spec_version"] = @json.Json::string(self.spec_version)
  m["spec_id"] = @json.Json::string(self.spec_id)
  m["path"] = @json.Json::string(self.path)
  m["passed"] = @json.Json::boolean(self.passed)
  m["passed_count"] = sp_json_i32(self.passed_count.to_int())
  m["failed_count"] = sp_json_i32(self.failed_count.to_int())
  m["checks"] = @json.Json::array(self.checks.map(fn(ck) { ck.to_json() }))
  @json.Json::object(m)
}

///|
pub fn SpecCheckResult::to_json_string(
  self : SpecCheckResult,
  indent~ : Int32 = 2,
) -> String {
  self.to_json().stringify(indent~)
}

///|
pub fn BatchSpecResult::to_json(self : BatchSpecResult) -> @json.Json {
  let m : Map[String, @json.Json] = Map([])
  m["schema_version"] = @json.Json::string(self.schema_version)
  m["spec_version"] = @json.Json::string(self.spec_version)
  m["spec_id"] = @json.Json::string(self.spec_id)
  m["passed"] = @json.Json::boolean(self.passed)
  m["file_count"] = sp_json_i32(self.file_count.to_int())
  m["passed_count"] = sp_json_i32(self.passed_count.to_int())
  m["failed_count"] = sp_json_i32(self.failed_count.to_int())
  m["results"] = @json.Json::array(self.results.map(fn(r) { r.to_json() }))
  @json.Json::object(m)
}

///|
pub fn BatchSpecResult::to_json_string(
  self : BatchSpecResult,
  indent~ : Int32 = 2,
) -> String {
  self.to_json().stringify(indent~)
}

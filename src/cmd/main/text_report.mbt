///|
/// 路径和元数据不能换行、执行终端控制序列或改变文字方向。
fn single_line(value : String) -> String {
  let out = StringBuilder()
  for c in value {
    match c.to_int() {
      0..<=31
      | 127..<=159
      | 0x061c
      | 0x200e..<=0x200f
      | 0x2028..<=0x202e
      | 0x2066..<=0x2069 => out <+ "\\u{\{c.to_int().to_string(radix=16)}}"
      _ => out.write_char(c)
    }
  }
  out.to_string()
}

///|
/// MXF 时间码的包角色：两个已知值加中文，其它原样（仍转义控制字符）。
fn mxf_role_text(role : String) -> String {
  match role {
    "material" => "材料包（material）"
    "source" => "源包（source）"
    _ => single_line(role)
  }
}

///|
/// 近似值只供速读，保留原始分数和单位。
fn ratio_text(num : Int64, den : Int64, unit : String) -> String {
  if den <= 0 {
    "未知"
  } else if den == 1 {
    "\{num} \{unit}"
  } else if num % den == 0 {
    "\{num / den} \{unit}（\{num}/\{den}）"
  } else {
    let approx = (num.to_double() / den.to_double() * 1000.0).round() / 1000.0
    if approx == 0.0 {
      "\{num}/\{den} \{unit}"
    } else {
      "约 \{approx} \{unit}（\{num}/\{den} \{unit}）"
    }
  }
}

///|
fn duration_text(d : @moodiainfo.Duration) -> String {
  ratio_text(d.units, d.timescale, "秒")
}

///|
/// 母版色度 / 白点：x、y 各自独立——有哪个显哪个，单独缺 x 或 y 不凑对也不丢有效分量；非有限值不输出
fn mastering_xy(label : String, x : Double?, y : Double?) -> String {
  let mut s = ""
  match x {
    Some(v) =>
      if v.is_finite() {
        s = s + "  " + label + "：x " + hdr_double_text(v)
      }
    None => ()
  }
  match y {
    Some(v) =>
      if v.is_finite() {
        s = s +
          (if s.is_empty() { "  " + label + "：" } else { " " }) +
          "y " +
          hdr_double_text(v)
      }
    None => ()
  }
  s
}

///|
/// 母版亮度（cd/m²）：零值照显；非有限值不输出
fn mastering_luminance(label : String, v : Double?) -> String {
  match v {
    Some(n) =>
      if n.is_finite() {
        "  " + label + "：" + hdr_double_text(n) + " cd/m²"
      } else {
        ""
      }
    None => ""
  }
}

///|
/// 亮度 / 色度数值的十进制文本：整数值不带小数点，其余按原值；不出 NaN / Inf（调用方已过滤）
fn hdr_double_text(v : Double) -> String {
  if v == v.floor() && v.abs() < 1.0e15 {
    v.to_int64().to_string()
  } else {
    v.to_string()
  }
}

///|
fn text_report(path : String, report : @moodiainfo.Report) -> String {
  let out = StringBuilder()
  let label = match report.container {
    Unknown => "未知（Unknown）"
    other => single_line(other.label())
  }
  out <+ "文件：\{single_line(path)}\n容器：\{label}"
  match report.container {
    Isobmff([main_brand, .. compatible]) => {
      out <+ "  主品牌：「\{single_line(main_brand)}」"
      if !compatible.is_empty() {
        out <+ "  兼容品牌："
        for brand in compatible {
          out <+ "「\{single_line(brand)}」"
        }
      }
    }
    Matroska(doc) if doc != "" => out <+ "  文档类型：\{single_line(doc)}"
    Riff(form) => out <+ "  窗体类型：「\{single_line(form)}」"
    _ => ()
  }
  out <+ "\n文件大小：\{report.file_size} 字节"
  if report.duration is Some(d) {
    out <+ "  容器时长：\{duration_text(d)}"
  }
  if report.bitrate is Some(b) {
    out <+ "  总码率：\{b} bit/s"
  }
  if report.tracks.is_empty() {
    out <+ "\n未读到轨道信息"
  }
  for track in report.tracks {
    write_track(out, track)
  }
  for tag in report.tags {
    out <+ "\n标签：\{single_line(tag.key)} = \{single_line(tag.value)}"
  }
  for i, chapter in report.chapters {
    out <+ "\n章节 \{i+1}  开始：\{duration_text(chapter.start)}"
    if chapter.end is Some(d) {
      out <+ "  结束：\{duration_text(d)}"
    }
    if chapter.title is Some(s) {
      out <+ "  标题：\{single_line(s)}"
    }
  }
  out.to_string()
}

///|
fn write_track(out : StringBuilder, track : @moodiainfo.Track) -> Unit {
  let kind = match track {
    Video(_) => "视频"
    Audio(_) => "音频"
    Subtitle(_) => "字幕"
    Timecode(_) => "时间码"
    Data(_) => "数据"
    Chapter(_) => "章节"
  }
  match track {
    Video({ id, codec, codec_id, title, language, .. })
    | Audio({ id, codec, codec_id, title, language, .. })
    | Subtitle({ id, codec, codec_id, title, language, .. })
    | Timecode({ id, codec, codec_id, title, language, .. })
    | Data({ id, codec, codec_id, title, language, .. })
    | Chapter({ id, codec, codec_id, title, language, .. }) => {
      out <+
        "\n\{kind}轨 #\{id}  编码：\{single_line(codec.unwrap_or("未知"))}"
      if codec_id is Some(s) {
        out <+ "  编码标识：「\{single_line(s)}」"
      }
      write_details(out, track)
      if title is Some(s) {
        out <+ "\n  标题：\{single_line(s)}"
      }
      if language is Some(s) {
        out <+ "  语言：\{single_line(s)}"
      }
    }
  }
  match track {
    Video({ duration, playback_duration, bitrate, .. })
    | Audio({ duration, playback_duration, bitrate, .. })
    | Subtitle({ duration, playback_duration, bitrate, .. })
    | Timecode({ duration, playback_duration, bitrate, .. })
    | Data({ duration, playback_duration, bitrate, .. })
    | Chapter({ duration, playback_duration, bitrate, .. }) =>
      if duration != None || playback_duration != None || bitrate != None {
        out <+ "\n"
        if duration is Some(d) {
          out <+ "  源时长：\{duration_text(d)}"
        }
        if playback_duration is Some(d) {
          out <+ "  播放时长：\{duration_text(d)}"
        }
        if bitrate is Some(b) {
          out <+ "  码率：\{b} bit/s"
        }
      }
  }
}

///|
fn write_details(out : StringBuilder, track : @moodiainfo.Track) -> Unit {
  match track {
    Video(t) => {
      if t.width <= 0 && t.height <= 0 {
        out <+ "\n  分辨率：未知"
      } else {
        let width = if t.width > 0 { t.width.to_string() } else { "未知" }
        let height = if t.height > 0 { t.height.to_string() } else { "未知" }
        out <+ "\n  分辨率：\{width} × \{height} 像素"
      }
      if t.frame_rate is Some(r) {
        out <+ "  帧率：\{ratio_text(r.num, r.den, "帧/秒")}"
      }
      if t.bit_depth is Some(n) {
        out <+ "  位深：\{n} 位"
      }
      if t.chroma_subsampling is Some(c) {
        out <+ "  色度采样：\{c.label()}"
      }
      if t.rotation is Some(n) {
        out <+ "  顺时针旋转：\{n}°"
      }
      if t.interlaced is Some(b) {
        out <+ "  扫描：\{if b { "隔行" } else { "逐行" }}"
      }
      if t.color is Some(c) {
        if c.primaries is Some(n) {
          out <+ "  原色代码：\{n}"
        }
        if c.transfer is Some(n) {
          out <+ "  传递特性代码：\{n}"
        }
        if c.matrix is Some(n) {
          out <+ "  矩阵系数代码：\{n}"
        }
        if c.full_range is Some(b) {
          out <+ "  范围：\{if b { "全范围" } else { "有限范围" }}"
        }
      }
      // 静态亮度与母版信息（与 color 平级独立：color 为空仍显示有效项）；只显示有据项，
      // 不推断 HDR 标志或制式、不出判断或评级；零值照显、缺失不显、非有限值不输出
      if t.static_hdr is Some(h) {
        if h.max_cll is Some(n) {
          out <+ "  MaxCLL：\{n} cd/m²"
        }
        if h.max_fall is Some(n) {
          out <+ "  MaxFALL：\{n} cd/m²"
        }
        if h.mastering is Some(m) {
          out.write_string(mastering_xy("母版红原色", m.red_x, m.red_y))
          out.write_string(
            mastering_xy("母版绿原色", m.green_x, m.green_y),
          )
          out.write_string(mastering_xy("母版蓝原色", m.blue_x, m.blue_y))
          out.write_string(mastering_xy("母版白点", m.white_x, m.white_y))
          out.write_string(
            mastering_luminance("母版最大亮度", m.max_luminance),
          )
          out.write_string(
            mastering_luminance("母版最小亮度", m.min_luminance),
          )
        }
      }
      // mp4_timing1（0.5）：采样计时事实——只有容器能证时才出一行；三项各自缺证写「未知」（解码采样口径，不是显示帧）。
      // 放视频分支最后、独立一行：下一轨 / 公共时长行都以换行起头，整行去掉即恢复 0.4 原文
      if t.sampling is Some(sp) {
        let samples_text = match sp.samples {
          Some(n) => "解码样本 \{n} 个"
          None => "解码样本 未知"
        }
        let constant_text = match sp.constant_interval {
          Some(true) => "解码间隔固定"
          Some(false) => "解码间隔变化"
          None => "解码间隔 未知"
        }
        let last_text = match sp.last_interval {
          Some(d) => "末解码采样间隔 \{duration_text(d)}"
          None => "末解码采样间隔 未知"
        }
        out <+
          "\n  采样计时：\{samples_text}，\{constant_text}，\{last_text}"
      }
    }
    Audio(t) => {
      if t.sample_rate is Some(n) {
        out <+ "\n  采样率：\{n} Hz"
      }
      if t.channels is Some(n) {
        out <+ "  声道数：\{n}"
      }
      if t.bit_depth is Some(n) {
        out <+ "  位深：\{n} 位"
      }
      // 每声道源采样数（schema 0.5）：只在容器证出时出一行，缺省不出
      if t.samples is Some(n) {
        out <+ "\n  每声道采样数：\{n}"
      }
    }
    Timecode(t) => {
      if t.start_frame is Some(n) {
        out <+ "\n  起始帧号：\{n}"
      }
      if t.timescale is Some(n) {
        out <+ "  时间基：\{n} tick/秒"
      }
      if t.frame_duration is Some(n) {
        out <+ "  每帧时长：\{n} tick/帧"
      }
      if t.frame_count is Some(n) {
        out <+ "  帧数：\{n} 帧"
      }
      if t.flags is Some(n) {
        out <+ "  标志位：\{n}"
      }
      if t.mxf is Some(m) {
        // MXF 时间码（首次对外显示）：只报包角色 / 包 Instance UID / 轨编辑率精确分数 / Origin（有值才报）/ 按序逐段的原始事实；
        // 不套 MP4 tmcd 的五个字段，也不把起始帧换算成时分秒。tmcd 五项一个都没印时另起一行，否则接在同一行。
        let open = t.start_frame is Some(_) ||
          t.timescale is Some(_) ||
          t.frame_duration is Some(_) ||
          t.frame_count is Some(_) ||
          t.flags is Some(_)
        // `<+` 右侧必须是模板串字面量（本工具链不接受括号表达式）：分隔符按分支各写一条
        if open {
          out <+ "  "
        } else {
          out <+ "\n  "
        }
        out <+
          "包角色：\{mxf_role_text(m.package_role)}  包 Instance UID：\{single_line(m.package_instance_uid)}"
        out <+ "\n  编辑率：\{m.edit_rate.num}/\{m.edit_rate.den}"
        if m.origin is Some(o) {
          out <+ "  Origin：\{o}"
        }
        for i, seg in m.segments {
          out <+
            "\n  段 \{i + 1}  起始帧：\{seg.start_frame}  基数：\{seg.base}  丢帧：\{if seg.drop_frame { "是" } else { "否" }}  持续编辑单位：\{seg.duration_units}"
        }
      }
    }
    Data(t) =>
      if t.handler is Some(s) {
        out <+ "  处理器：「\{single_line(s)}」"
      }
    Subtitle(_) | Chapter(_) => ()
  }
}

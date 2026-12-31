///|
/// MPEG-7（ISO/IEC 15938-5，MDS 多媒体描述方案，命名空间 `urn:mpeg:mpeg7:schema:2004`）输出：
/// `Mpeg7` → `Description`（`xsi:type="ContentDescriptionType"`）→ `MultimediaContent`（有视频轨 → `AudioVisualType` /
/// 只有视频 → `VideoType` / 只有音频 → `AudioType`，元素名随之 `AudioVisual` / `Video` / `Audio`）→
/// `MediaInformation/MediaProfile/MediaFormat`（`FileSize`、`BitRate`、`VisualCoding/Frame`、`AudioCoding`）与
/// `MediaTime/MediaDuration`（秒，精确十进制）。
///
/// 映射选择：第一条 `MediaProfile` 承载文件级事实（`FileSize`、总 `BitRate`、首条视频轨的 `VisualCoding`、首条音频轨的
/// `AudioCoding`）；其余每条视频 / 音频轨各出一个只含对应 `VisualCoding` / `AudioCoding` 的 `MediaProfile`。
/// MPEG-7 的 `rate` 等属性是小数类型：有理数帧率 `30000/1001` 在有限小数时精确写出，否则四舍五入到 6 位。
/// 色彩原值、编码档位、时间码等在 `MediaFormat` 没有对应元素，本库不写；语义描述符（文本注记、分割、事件）需人工输入，不产出。

///|
/// 视频轨 → `VisualCoding/Frame`（宽、高、帧率、宽高比）。
fn mpeg7_visual_coding(w : XmlWriter, v : @moodiainfo.VideoTrack) -> Unit {
  // `Frame` 的属性只写有值的：尺寸没读到（0）不写 width / height；一个属性都没有时
  // `Frame` 与只含它的 `VisualCoding` 都是空壳，整段省略
  let attrs : Array[(String, String)] = []
  if std_has_size(v) {
    attrs.push(("width", std_i32(v.width)))
    attrs.push(("height", std_i32(v.height)))
  }
  match v.frame_rate {
    Some(r) => attrs.push(("rate", std_rat_decimal(r)))
    None => ()
  }
  match std_aspect_ratio(v.width, v.height) {
    Some(ar) => attrs.push(("aspectRatio", ar))
    None => ()
  }
  // 色彩：MPEG-7 的 MediaFormat 没有色彩原色 / 传递 / 矩阵元素（ColorDomain 是受控词表，不是 H.273 名），
  // 用注释节点如实记（任务允许的诚实注释），不编造元素；一个色彩事实都没有时不写
  std_color_comment(w, v.color)
  if attrs.is_empty() {
    return
  }
  w.open("VisualCoding")
  w.empty("Frame", attrs~)
  w.close("VisualCoding")
}

///|
/// 音频轨 → `AudioCoding`（声道数、采样率、位深）。
fn mpeg7_audio_coding(w : XmlWriter, a : @moodiainfo.AudioTrack) -> Unit {
  w.open("AudioCoding")
  w.leaf_opt("AudioChannels", std_opt_i32(a.channels))
  match a.sample_rate {
    Some(rate) => {
      let attrs : Array[(String, String)] = [("sampleRate", rate.to_string())]
      match a.bit_depth {
        Some(bits) => attrs.push(("bitsPerSample", bits.to_string()))
        None => ()
      }
      w.empty("Sample", attrs~)
    }
    None => ()
  }
  w.close("AudioCoding")
}

///|
fn mpeg7_document(report : @moodiainfo.Report) -> String {
  let f = std_facts(report)
  let w = XmlWriter::new()
  w.out.write_string(xml_declaration())
  w.open("Mpeg7", attrs=[
    ("xmlns", "urn:mpeg:mpeg7:schema:2004"),
    ("xmlns:xsi", "http://www.w3.org/2001/XMLSchema-instance"),
  ])
  w.open("Description", attrs=[("xsi:type", "ContentDescriptionType")])
  let (content_type, content_elem) = if f.videos.length() > 0 &&
    f.audios.length() > 0 {
    ("AudioVisualType", "AudioVisual")
  } else if f.videos.length() > 0 {
    ("VideoType", "Video")
  } else {
    ("AudioType", "Audio")
  }
  w.open("MultimediaContent", attrs=[("xsi:type", content_type)])
  w.open(content_elem)
  w.open("MediaInformation")
  // 第一条 profile：文件级 + 首视频 / 首音频编码
  w.open("MediaProfile")
  w.open("MediaFormat")
  w.leaf("FileSize", std_i64(report.file_size))
  match report.bitrate {
    Some(b) => w.leaf("BitRate", b.to_string())
    None => ()
  }
  if f.videos.length() > 0 {
    mpeg7_visual_coding(w, f.videos[0])
  }
  if f.audios.length() > 0 {
    mpeg7_audio_coding(w, f.audios[0])
  }
  w.close("MediaFormat")
  w.close("MediaProfile")
  // 其余视频 / 音频轨：各一条 profile
  for i in 1..<f.videos.length() {
    w.open("MediaProfile")
    w.open("MediaFormat")
    mpeg7_visual_coding(w, f.videos[i])
    w.close("MediaFormat")
    w.close("MediaProfile")
  }
  for i in 1..<f.audios.length() {
    w.open("MediaProfile")
    w.open("MediaFormat")
    mpeg7_audio_coding(w, f.audios[i])
    w.close("MediaFormat")
    w.close("MediaProfile")
  }
  w.close("MediaInformation")
  // 媒体时间
  if report.duration is Some(_) {
    w.open("MediaTime")
    match report.duration.bind(std_dur_seconds) {
      Some(r) =>
        w.leaf("MediaDuration", std_rat_decimal(r, places=6), attrs=[
          ("unit", "seconds"),
        ])
      None => ()
    }
    w.close("MediaTime")
  }
  w.close(content_elem)
  w.close("MultimediaContent")
  w.close("Description")
  w.close("Mpeg7")
  w.finish()
}

///|
/// 键名到字段的归一：QuickTime / MXF 私有标签（`com.arri.camera.*`、`com.red.*`、`com.blackmagic-design.*`、
/// `com.apple.quicktime.*`、`bmd.*` …）、Sony / Canon / DJI / Panasonic 的常见键名，以及 MXF / XML 里的通用标签名
/// （`Make` / `Model` / `SerialNumber` / `LensModel` / `FocalLength` / `FNumber` / `ExposureTime` / `ISO` / `FrameRate` …）。
/// 取键的最后一段（去厂商前缀）、去掉分隔符后查表：先精确匹配，再按关键字包含匹配。

///|
/// 一个键对应的字段。
priv enum CamField {
  CamVendor
  CamModel
  CamSerial
  CamFirmware
  CamLens
  CamFocalLength
  CamIris
  CamIso
  CamShutterAngle
  CamShutterSpeed
  CamWhiteBalance
  CamTint
  CamNdFilter
  CamCaptureFps
  CamProjectFps
  CamGamma
  CamGamut
  CamReel
  CamClip
  CamScene
  CamTake
  CamTechnicalDetails
  CamIgnored
}

///|
/// 按分隔符（`.` / `/` / `:` / 空格）把键切成非空段。
fn cam_split_segments(lower_key : String) -> Array[String] {
  let out : Array[String] = []
  let n = lower_key.length()
  let mut start = 0
  for i in 0..<n {
    if lower_key[i] is ('.' | '/' | ':' | ' ') {
      if i > start {
        out.push(lower_key[start:i].to_owned())
      }
      start = i + 1
    }
  }
  if start < n {
    out.push(lower_key[start:].to_owned())
  }
  out
}

///|
/// 键的最后一段，小写；没有分隔符就是整个键。
fn cam_last_segment(lower_key : String) -> String {
  let segments = cam_split_segments(lower_key)
  if segments.length() is 0 {
    ""
  } else {
    segments[segments.length() - 1]
  }
}

///|
/// 倒数第二段（用于 `lens.model` 这种「最后一段是 model、但属于镜头」的键）；没有 → None。
fn cam_prev_segment(lower_key : String) -> String? {
  let segments = cam_split_segments(lower_key)
  if segments.length() < 2 {
    None
  } else {
    Some(segments[segments.length() - 2])
  }
}

///|
/// 去分隔符：`camera_model` → `cameramodel`。
fn cam_normalize_name(name : String) -> String {
  let out = StringBuilder()
  for ch in name {
    if !(ch is ('_' | '-' | ' ' | ':' | '.')) {
      out.write_char(ch)
    }
  }
  out.to_string()
}

///|
/// 键 → 字段。
fn cam_classify_key(key : String) -> CamField {
  let lower = key.to_lower().trim().to_owned()
  let norm = cam_normalize_name(cam_last_segment(lower))
  let prev = cam_prev_segment(lower)
  // `lens.model` / `lens.type` 属于镜头，不是机身型号
  if prev is Some("lens") && norm is ("model" | "type" | "name" | "id") {
    return CamLens
  }
  match norm {
    "make"
    | "manufacturer"
    | "vendor"
    | "brand"
    | "cameramake"
    | "camerabrand"
    | "devicebrand"
    | "devicemanufacturer" => CamVendor
    "model"
    | "modelname"
    | "cameramodel"
    | "cameraname"
    | "cameratype"
    | "camerabody"
    | "bodymodel"
    | "productname" => CamModel
    "serialnumber"
    | "serialno"
    | "serial"
    | "cameraserialnumber"
    | "cameraserialno"
    | "bodyserialnumber"
    | "cameraserial" => CamSerial
    "firmware"
    | "firmwareversion"
    | "camerafirmware"
    | "camerafirmwareversion"
    | "software"
    | "softwareversion"
    | "appversion"
    | "internalversion" => CamFirmware
    "lens"
    | "lensmodel"
    | "lensmodelname"
    | "lenstype"
    | "lensname"
    | "lensdata"
    | "lensdescription"
    | "lensattributes" => CamLens
    "focallength" | "focallengthmm" | "focal" => CamFocalLength
    "fnumber"
    | "iris"
    | "aperture"
    | "tnumber"
    | "fstop"
    | "tstop"
    | "fno"
    | "aperturevalue" => CamIris
    "iso"
    | "isospeed"
    | "isospeedratings"
    | "exposureindex"
    | "ei"
    | "isoindex"
    | "cameraiso"
    | "isoactual"
    | "exposureindexactual"
    | "sensitivity" => CamIso
    "shutterangle" | "shutterangledeg" | "shutterangledegree" | "shutter" =>
      CamShutterAngle
    "shutterspeed" | "exposuretime" | "shuttertime" | "exposure" =>
      CamShutterSpeed
    "whitebalance"
    | "whitebalancekelvin"
    | "wb"
    | "colortemperature"
    | "kelvin"
    | "camerawhitebalance"
    | "whitepoint"
    | "temperature" => CamWhiteBalance
    "tint" | "colortint" | "wbtint" | "whitebalancetint" | "magenta" => CamTint
    "ndfilter"
    | "nd"
    | "ndfilterdensity"
    | "ndfilterposition"
    | "neutraldensity"
    | "ndvalue" => CamNdFilter
    "capturefps"
    | "fps"
    | "framerate"
    | "sensorfps"
    | "recordfps"
    | "fpschannela"
    | "captureframerate"
    | "videoframerate"
    | "recordframerate"
    | "actualframerate"
    | "fpsrecorded" => CamCaptureFps
    "projectfps"
    | "formatfps"
    | "timelinefps"
    | "playbackfps"
    | "projectframerate"
    | "videoformatfps"
    | "baseframerate" => CamProjectFps
    "colorgamma"
    | "gamma"
    | "capturegammaequation"
    | "gammaequation"
    | "redgamma"
    | "colortransfer"
    | "transfer"
    | "pictureprofile"
    | "colorprofile" => CamGamma
    "colorgamut"
    | "gamut"
    | "capturecolorprimaries"
    | "colorprimaries"
    | "primaries"
    | "colorspace"
    | "redcolorspace"
    | "colorspacename"
    | "gamutname" => CamGamut
    "reelname" | "reel" | "reelid" | "tapename" | "cardname" | "magname" =>
      CamReel
    "clipname" | "clip" | "clipid" | "clipnumber" | "shotname" => CamClip
    "scene" | "scenenumber" | "scenename" | "sceneid" => CamScene
    "take" | "takenumber" | "takename" | "takeid" => CamTake
    "cameratechnicaldetails" => CamTechnicalDetails
    _ => cam_classify_by_substring(norm)
  }
}

///|
/// 精确表没命中时按关键字包含匹配（顺序即优先级）。
fn cam_classify_by_substring(norm : String) -> CamField {
  let has_fps = norm.contains("fps") || norm.contains("framerate")
  if has_fps &&
    (
      norm.contains("project") ||
      norm.contains("format") ||
      norm.contains("timeline") ||
      norm.contains("playback")
    ) {
    return CamProjectFps
  }
  if has_fps || norm.contains("framepersecond") {
    return CamCaptureFps
  }
  if norm.contains("gamut") ||
    norm.contains("primaries") ||
    norm.contains("colorspace") {
    return CamGamut
  }
  if norm.contains("gamma") ||
    norm.contains("colortransfer") ||
    norm.contains("transfercharacteristics") {
    return CamGamma
  }
  if norm.contains("shutterangle") ||
    (norm.contains("shutter") && norm.contains("angle")) {
    return CamShutterAngle
  }
  if norm.contains("shutterspeed") ||
    norm.contains("exposuretime") ||
    norm.contains("shuttertime") {
    return CamShutterSpeed
  }
  if norm.contains("focallength") ||
    (norm.contains("focal") && norm.contains("length")) {
    return CamFocalLength
  }
  if norm.contains("fnumber") ||
    norm.contains("aperture") ||
    norm.contains("iris") ||
    norm.contains("tnumber") {
    return CamIris
  }
  if norm.contains("serialnumber") ||
    norm.contains("serialno") ||
    norm.contains("cameraserial") {
    return CamSerial
  }
  if norm.contains("cameramodel") ||
    norm.contains("modelname") ||
    norm.contains("cameraname") ||
    norm.contains("cameratype") ||
    norm.contains("camerabody") {
    return CamModel
  }
  if norm.contains("lensmodel") ||
    norm.contains("lenstype") ||
    norm.contains("lensdata") ||
    norm.contains("lensname") ||
    norm.contains("lensattributes") {
    return CamLens
  }
  if norm.contains("firmware") ||
    norm.contains("softwareversion") ||
    norm.contains("appversion") {
    return CamFirmware
  }
  if norm.contains("exposureindex") || norm.contains("isospeed") {
    return CamIso
  }
  if norm.contains("whitebalance") ||
    norm.contains("colortemperature") ||
    norm.contains("kelvin") {
    return CamWhiteBalance
  }
  if norm.contains("tint") {
    return CamTint
  }
  if norm.contains("ndfilter") || norm.contains("neutraldensity") {
    return CamNdFilter
  }
  if norm.contains("reelname") ||
    norm.contains("tapename") ||
    norm.contains("cardname") {
    return CamReel
  }
  if norm.contains("clipname") || norm.contains("shotname") {
    return CamClip
  }
  if norm.contains("scene") {
    return CamScene
  }
  if norm.contains("take") {
    return CamTake
  }
  if norm.contains("manufacturer") || norm.contains("cameramake") {
    return CamVendor
  }
  CamIgnored
}

///|
/// 带厂商前缀的键本身就说厂商：`com.arri.` / `arri.` → ARRI，`com.red.` / `red.` → RED，
/// `com.blackmagic-design.` / `com.blackmagic.` / `bmd.` → Blackmagic，`com.apple.` → Apple，
/// `com.sony.` / `sony.` → Sony，`com.canon.` / `canon.` → Canon，`com.panasonic.` / `panasonic.` → Panasonic，
/// `com.dji.` / `dji.` → DJI。
fn cam_vendor_from_key(key : String) -> String? {
  let lower = key.to_lower()
  let prefixes : Array[(String, String)] = [
    ("com.arri.", "ARRI"),
    ("arri.", "ARRI"),
    ("com.red.", "RED"),
    ("red.", "RED"),
    ("com.blackmagic-design.", "Blackmagic"),
    ("com.blackmagic.", "Blackmagic"),
    ("bmd.", "Blackmagic"),
    ("com.apple.", "Apple"),
    ("com.sony.", "Sony"),
    ("sony.", "Sony"),
    ("com.canon.", "Canon"),
    ("canon.", "Canon"),
    ("com.panasonic.", "Panasonic"),
    ("panasonic.", "Panasonic"),
    ("com.dji.", "DJI"),
    ("dji.", "DJI"),
  ]
  for pair in prefixes {
    if lower.has_prefix(pair.0) {
      return Some(pair.1)
    }
  }
  None
}

///|
/// 把一对（键, 值）写进累积器：先看键对应哪个字段，字段已有值就不覆盖（先到先得，与文件里的顺序一致）；
/// 只要键归到了某个字段（除忽略项），不论是否写入都记入 `raw_entries`——它们是文件里的原始事实。空值与占位符不写。
fn cam_apply_fact(b : CamBuilder, key : String, value : String) -> Unit {
  let v = value.trim().to_owned()
  if v is "" || cam_is_placeholder(v) {
    return
  }
  let hit = match cam_classify_key(key) {
    CamIgnored => false
    CamTechnicalDetails => {
      cam_apply_technical_details(b, v)
      true
    }
    CamVendor => {
      if b.vendor is None {
        b.vendor = Some(cam_normalize_vendor(v))
      }
      true
    }
    CamModel => {
      ignore(cam_set_string_once(b, 0, v))
      true
    }
    CamSerial => {
      ignore(cam_set_string_once(b, 1, v))
      true
    }
    CamFirmware => {
      ignore(cam_set_string_once(b, 2, v))
      true
    }
    CamLens => {
      let written = cam_set_string_once(b, 3, v)
      if written {
        // 复合文本（如 `32 mm T2.8`）顺带拆出焦距与光圈
        cam_apply_lens_data(b, v)
      }
      true
    }
    CamFocalLength => {
      if b.focal_length_mm is None {
        b.focal_length_mm = cam_parse_focal_length(v)
      }
      true
    }
    CamIris => {
      if b.iris_f_number is None {
        b.iris_f_number = cam_parse_fnumber(v)
      }
      true
    }
    CamIso => {
      if b.iso is None {
        b.iso = cam_parse_iso(v)
      }
      true
    }
    CamShutterAngle => {
      if b.shutter_angle_deg is None {
        b.shutter_angle_deg = cam_parse_shutter_angle(v)
      }
      true
    }
    CamShutterSpeed => {
      if b.shutter_speed_s is None {
        b.shutter_speed_s = cam_parse_shutter_speed(v)
      }
      true
    }
    CamWhiteBalance => {
      if b.white_balance_kelvin is None {
        b.white_balance_kelvin = cam_parse_kelvin(v)
      }
      true
    }
    CamTint => {
      if b.tint is None {
        b.tint = cam_parse_int32(v)
      }
      true
    }
    CamNdFilter => {
      ignore(cam_set_string_once(b, 4, v))
      true
    }
    CamCaptureFps => {
      if b.capture_fps is None {
        b.capture_fps = cam_parse_fps(v)
      }
      true
    }
    CamProjectFps => {
      if b.project_fps is None {
        b.project_fps = cam_parse_fps(v)
      }
      true
    }
    CamGamma => {
      ignore(cam_set_string_once(b, 5, v))
      true
    }
    CamGamut => {
      ignore(cam_set_string_once(b, 6, v))
      true
    }
    CamReel => {
      ignore(cam_set_string_once(b, 7, v))
      true
    }
    CamClip => {
      ignore(cam_set_string_once(b, 8, v))
      true
    }
    CamScene => {
      ignore(cam_set_string_once(b, 9, v))
      true
    }
    CamTake => {
      ignore(cam_set_string_once(b, 10, v))
      true
    }
  }
  if hit {
    b.raw_entries.push((key, v))
  }
}

///|
/// 按槽位号写第一个字符串值：0 机型、1 序列号、2 固件、3 镜头、4 ND、5 伽马、6 色域、7 卷名、8 片段名、9 场号、10 条号。
/// 返回是否写入（字段已有值就不写）。
fn cam_set_string_once(b : CamBuilder, slot : Int32, value : String) -> Bool {
  match slot {
    0 =>
      if b.camera_model is None {
        b.camera_model = Some(value)
        true
      } else {
        false
      }
    1 =>
      if b.serial_number is None {
        b.serial_number = Some(value)
        true
      } else {
        false
      }
    2 =>
      if b.firmware is None {
        b.firmware = Some(value)
        true
      } else {
        false
      }
    3 =>
      if b.lens_model is None {
        b.lens_model = Some(value)
        true
      } else {
        false
      }
    4 =>
      if b.nd_filter is None {
        b.nd_filter = Some(value)
        true
      } else {
        false
      }
    5 =>
      if b.color_gamma is None {
        b.color_gamma = Some(value)
        true
      } else {
        false
      }
    6 =>
      if b.color_gamut is None {
        b.color_gamut = Some(value)
        true
      } else {
        false
      }
    7 =>
      if b.reel_name is None {
        b.reel_name = Some(value)
        true
      } else {
        false
      }
    8 =>
      if b.clip_name is None {
        b.clip_name = Some(value)
        true
      } else {
        false
      }
    9 =>
      if b.scene is None {
        b.scene = Some(value)
        true
      } else {
        false
      }
    _ =>
      if b.take is None {
        b.take = Some(value)
        true
      } else {
        false
      }
  }
}

///|
/// 从 `报告.tags` 归一：按顺序把每个标签写进事实；厂商字段以文件里显式的 `Make` / `Manufacturer` 为准，
/// 没有时才按带厂商前缀的键（`com.arri.*` 等）记。
pub fn extract_from_report(report : @moodiainfo.Report) -> CameraFacts {
  let b = CamBuilder::new()
  for tag in report.tags {
    cam_apply_fact(b, tag.key, tag.value)
  }
  if b.vendor is None {
    for tag in report.tags {
      match cam_vendor_from_key(tag.key) {
        Some(vendor) => {
          b.vendor = Some(vendor)
          break
        }
        None => ()
      }
    }
  }
  b.to_facts()
}

///|
/// 镜头复合文本（`32 mm T2.8` / `25mm f/1.4`）：拆出焦距与光圈；拆不出就留 `None`。
fn cam_apply_lens_data(b : CamBuilder, text : String) -> Unit {
  if b.focal_length_mm is None {
    match cam_find_number_before(text, "mm") {
      Some(num_text) => b.focal_length_mm = cam_decimal_to_rational(num_text)
      None => ()
    }
  }
  if b.iris_f_number is None {
    match cam_find_fnumber_in(text) {
      Some(num_text) => b.iris_f_number = cam_decimal_to_rational(num_text)
      None => ()
    }
  }
}

///|
/// 在 `text` 里找紧挨着 `unit` 之前的数字文本（如 `... 24.7mm ...` → `24.7`）。
/// 变焦范围（`24-70mm`、`12 - 35 mm`）不是一个焦距值，返回 None。
fn cam_find_number_before(text : String, unit : String) -> String? {
  let n = text.length()
  let m = unit.length()
  let mut i = 0
  while i + m <= n {
    let mut ok = true
    for k in 0..<m {
      if text[i + k] != unit[k] {
        ok = false
        break
      }
    }
    if ok {
      let mut end = i
      if end > 0 && text[end - 1] == ' ' {
        end -= 1
      }
      let mut start = end
      while start > 0 && text[start - 1] is ('0'..<='9' | '.') {
        start -= 1
      }
      if start < end {
        // 前面若是「- 数字」就是变焦范围
        let mut probe = start
        if probe > 0 && text[probe - 1] == ' ' {
          probe -= 1
        }
        let is_range = probe > 0 &&
          text[probe - 1] == '-' &&
          (probe - 2 < 0 || text[probe - 2] is ('0'..<='9' | ' '))
        if is_range {
          return None
        }
        let candidate = text[start:end].to_owned()
        if cam_parse_rational(candidate) is Some(_) {
          return Some(candidate)
        }
      }
    }
    i += 1
  }
  None
}

///|
/// 在 `text` 里找光圈数：`T` / `t` / `f` / `F`（可接 `/`）之后的数字；标记字母前不能紧挨字母或数字。
fn cam_find_fnumber_in(text : String) -> String? {
  let n = text.length()
  let mut i = 0
  while i < n {
    let ch = text[i]
    if ch is ('T' | 't' | 'f' | 'F') {
      let prev_ok = i == 0 ||
        !(text[i - 1] is ('a'..<='z' | 'A'..<='Z' | '0'..<='9'))
      let mut j = i + 1
      if j < n && text[j] == '/' {
        j += 1
      }
      if j < n && text[j] == ' ' {
        j += 1
      }
      let start = j
      while j < n && text[j] is ('0'..<='9' | '.') {
        j += 1
      }
      if prev_ok && j > start && text[start] is ('0'..<='9') {
        return Some(text[start:j].to_owned())
      }
    }
    i += 1
  }
  None
}

///|
/// QuickTime 的 `com.apple.quicktime.cameratechnicaldetails`：`30.000 fps, 1/30 s, 6.765 mm, f/1.78, ISO 125`，
/// 按逗号分段，每段按单位归到对应字段。
fn cam_apply_technical_details(b : CamBuilder, text : String) -> Unit {
  for part in text.split(",") {
    let piece = part.trim().to_owned()
    let lower = piece.to_lower()
    if lower.has_suffix("fps") {
      if b.capture_fps is None {
        b.capture_fps = cam_parse_fps(piece)
      }
    } else if lower.has_suffix("mm") {
      if b.focal_length_mm is None {
        b.focal_length_mm = cam_parse_focal_length(piece)
      }
    } else if lower.has_suffix("s") && lower.contains("/") {
      if b.shutter_speed_s is None {
        b.shutter_speed_s = cam_parse_shutter_speed(piece)
      }
    } else if lower.has_prefix("f/") {
      if b.iris_f_number is None {
        b.iris_f_number = cam_parse_fnumber(piece)
      }
    } else if lower.has_prefix("iso") {
      if b.iso is None {
        b.iso = cam_parse_iso(piece)
      }
    }
  }
}

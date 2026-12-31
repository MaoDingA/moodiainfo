///|
/// 伴生 XML 的通用读取：深度优先遍历，把每个元素的属性（记作 `元素.属性`）和去空白后的直接文本（记作从根起的路径）
/// 当作（键, 值）归一进累积器。路径只影响 `raw_entries` 里记的原始键，字段归类只看最后一段。

///|
fn cam_apply_tree(b : CamBuilder, path : String, elem : XmlElement) -> Unit {
  let here = if path is "" { elem.name } else { path + "." + elem.name }
  for pair in elem.attrs {
    cam_apply_fact(b, here + "." + pair.0, pair.1)
  }
  if !(elem.text is "") {
    cam_apply_fact(b, here, elem.text)
  }
  for child in elem.children {
    cam_apply_tree(b, here, child)
  }
}

///|
/// 解析 Sony XAVC / FX / Venice 伴生的 NonRealTimeMeta XML。
///
/// 读 `<Device manufacturer="Sony" modelName="ILME-FX3" serialNo="…"/>` 的属性，以及各叶节点的文本——
/// `CaptureFps` / `FormatFps`、`Group name="CameraUnitMetadataSet"` 下的 `CaptureGammaEquation` / `CaptureColorPrimaries` /
/// `ISO` / `ShutterSpeed` / `WhiteBalance`、`LensAttributes` 下的 `LensModel` / `FocalLength` / `FNumber` 等；
/// 节点名大小写无关、不限定嵌套深度。XML 结构坏掉时返回能读到的部分（根元素都读不到就是全 `None`）。
/// 厂商没写时按根元素 `NonRealTimeMeta` 记 `Sony`。
pub fn parse_sony_nrtm_xml(xml_text : String) -> CameraFacts {
  let b = CamBuilder::new()
  match xml_parse(xml_text) {
    None => b.to_facts()
    Some(root) => {
      cam_apply_tree(b, "", root)
      if b.vendor is None && root.name == "nonrealtimemeta" {
        b.vendor = Some("Sony")
      }
      b.to_facts()
    }
  }
}

///|
/// 解析 Canon XF / Cinema EOS 伴生 XML 的拍摄参数节点。
///
/// 同样按节点名归一：`CameraModel` / `CameraSerialNumber` / `FirmwareVersion` / `LensType` / `FocalLength` /
/// `Aperture` / `ISO` / `ShutterSpeed` / `WhiteBalance` / `CaptureFps` / `FormatFps` / `Gamma` / `ColorGamut` /
/// `ClipName` / `ReelName` / `Scene` / `Take` / `NDFilter` 等；节点名大小写无关、不限嵌套深度。
/// XML 结构坏掉时返回全 `None`；厂商没写时记 `Canon`（函数契约即 Canon 伴生文件）。
pub fn parse_canon_xml(xml_text : String) -> CameraFacts {
  let b = CamBuilder::new()
  match xml_parse(xml_text) {
    None => b.to_facts()
    Some(root) => {
      cam_apply_tree(b, "", root)
      if b.vendor is None {
        b.vendor = Some("Canon")
      }
      b.to_facts()
    }
  }
}

///|
/// 合并两份事实（例如伴生 XML 叠加容器内标签）：`primary` 的每个非 `None` 字段保留，`None` 的字段用 `secondary` 补；
/// `raw_entries` 先 `primary` 后 `secondary`，去掉重复的（键, 值）对。
pub fn merge_camera_facts(
  primary : CameraFacts,
  secondary : CameraFacts,
) -> CameraFacts {
  {
    vendor: cam_pick(primary.vendor, secondary.vendor),
    camera_model: cam_pick(primary.camera_model, secondary.camera_model),
    serial_number: cam_pick(primary.serial_number, secondary.serial_number),
    firmware: cam_pick(primary.firmware, secondary.firmware),
    lens_model: cam_pick(primary.lens_model, secondary.lens_model),
    focal_length_mm: cam_pick(
      primary.focal_length_mm,
      secondary.focal_length_mm,
    ),
    iris_f_number: cam_pick(primary.iris_f_number, secondary.iris_f_number),
    iso: cam_pick(primary.iso, secondary.iso),
    shutter_angle_deg: cam_pick(
      primary.shutter_angle_deg,
      secondary.shutter_angle_deg,
    ),
    shutter_speed_s: cam_pick(
      primary.shutter_speed_s,
      secondary.shutter_speed_s,
    ),
    white_balance_kelvin: cam_pick(
      primary.white_balance_kelvin,
      secondary.white_balance_kelvin,
    ),
    tint: cam_pick(primary.tint, secondary.tint),
    nd_filter: cam_pick(primary.nd_filter, secondary.nd_filter),
    capture_fps: cam_pick(primary.capture_fps, secondary.capture_fps),
    project_fps: cam_pick(primary.project_fps, secondary.project_fps),
    color_gamma: cam_pick(primary.color_gamma, secondary.color_gamma),
    color_gamut: cam_pick(primary.color_gamut, secondary.color_gamut),
    reel_name: cam_pick(primary.reel_name, secondary.reel_name),
    clip_name: cam_pick(primary.clip_name, secondary.clip_name),
    scene: cam_pick(primary.scene, secondary.scene),
    take: cam_pick(primary.take, secondary.take),
    raw_entries: cam_merge_entries(primary.raw_entries, secondary.raw_entries),
  }
}

///|
fn[T] cam_pick(first : T?, second : T?) -> T? {
  match first {
    Some(_) => first
    None => second
  }
}

///|
/// 先 `first` 后 `second`，后者的重复项不收。
fn cam_merge_entries(
  first : Array[(String, String)],
  second : Array[(String, String)],
) -> Array[(String, String)] {
  let out : Array[(String, String)] = []
  for pair in first {
    out.push(pair)
  }
  for pair in second {
    if !cam_has_entry(out, pair) {
      out.push(pair)
    }
  }
  out
}

///|
fn cam_has_entry(
  entries : Array[(String, String)],
  pair : (String, String),
) -> Bool {
  for item in entries {
    if item.0 == pair.0 && item.1 == pair.1 {
      return true
    }
  }
  false
}

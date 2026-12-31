///|
/// 相机拍摄参数的统一只读事实。
///
/// 各厂商把拍摄参数写在不同私有键里（QuickTime 标签、MXF 头、伴生 XML）；本结构把它们归一成同一组字段。
/// 读不到的字段是 `None`——不猜、不补默认值；`raw_entries` 保留命中字段的原始键值，方便回查。
#derive(Debug, Eq)
pub(all) struct CameraFacts {
  /// 厂商名（`"Sony"` / `"ARRI"` / `"RED"` / `"Canon"` / `"Blackmagic"` / `"Panasonic"` / `"DJI"` / `"Apple"`）；
  /// 键名带厂商前缀时按前缀记，否则保留 `Make` / `Manufacturer` 的值（认得出的厂商名归一大小写，认不出原样保留）。
  vendor : String?
  /// 机型（如 `"ILME-FX3"`）。
  camera_model : String?
  /// 机身序列号。
  serial_number : String?
  /// 固件 / 软件版本。
  firmware : String?
  /// 镜头型号。
  lens_model : String?
  /// 焦距，毫米。
  focal_length_mm : @moodiainfo.Rational?
  /// 光圈（T 值或 f 值），T2.8 记为 `28/10`。
  iris_f_number : @moodiainfo.Rational?
  /// ISO / 曝光指数。
  iso : Int32?
  /// 快门角度，度。
  shutter_angle_deg : @moodiainfo.Rational?
  /// 快门速度，秒；`"1/48"` 记为 `1/48`。
  shutter_speed_s : @moodiainfo.Rational?
  /// 白平衡色温，开尔文。
  white_balance_kelvin : Int32?
  /// 白平衡 tint 值（厂商原值）。
  tint : Int32?
  /// ND 滤镜档位（厂商原文）。
  nd_filter : String?
  /// 传感器 / 录制帧率（升降格时与项目帧率不同）。
  capture_fps : @moodiainfo.Rational?
  /// 项目帧率。
  project_fps : @moodiainfo.Rational?
  /// 伽马 / 传递特性（`"S-Log3"`、`"LogC3"`、`"LogC4"`、`"REDLog3G10"`、`"Canon Log 3"`、`"BMD Film Gen 5"` …）。
  color_gamma : String?
  /// 色域（`"S-Gamut3.Cine"`、`"AWG3"`、`"REDWideGamutRGB"` …）。
  color_gamut : String?
  /// 卷名 / 存储卡名。
  reel_name : String?
  /// 片段名。
  clip_name : String?
  /// 场号。
  scene : String?
  /// 条号。
  take : String?
  /// 命中的原始键值，按出现顺序；合并两份事实时去掉重复项。
  raw_entries : Array[(String, String)]
}

///|
/// 包内的可变累积器：字段边读边填，读完冻结成只读的 `CameraFacts`。公开结构本身不带可变字段。
priv struct CamBuilder {
  mut vendor : String?
  mut camera_model : String?
  mut serial_number : String?
  mut firmware : String?
  mut lens_model : String?
  mut focal_length_mm : @moodiainfo.Rational?
  mut iris_f_number : @moodiainfo.Rational?
  mut iso : Int32?
  mut shutter_angle_deg : @moodiainfo.Rational?
  mut shutter_speed_s : @moodiainfo.Rational?
  mut white_balance_kelvin : Int32?
  mut tint : Int32?
  mut nd_filter : String?
  mut capture_fps : @moodiainfo.Rational?
  mut project_fps : @moodiainfo.Rational?
  mut color_gamma : String?
  mut color_gamut : String?
  mut reel_name : String?
  mut clip_name : String?
  mut scene : String?
  mut take : String?
  raw_entries : Array[(String, String)]
}

///|
fn CamBuilder::new() -> CamBuilder {
  {
    vendor: None,
    camera_model: None,
    serial_number: None,
    firmware: None,
    lens_model: None,
    focal_length_mm: None,
    iris_f_number: None,
    iso: None,
    shutter_angle_deg: None,
    shutter_speed_s: None,
    white_balance_kelvin: None,
    tint: None,
    nd_filter: None,
    capture_fps: None,
    project_fps: None,
    color_gamma: None,
    color_gamut: None,
    reel_name: None,
    clip_name: None,
    scene: None,
    take: None,
    raw_entries: [],
  }
}

///|
fn CamBuilder::to_facts(self : CamBuilder) -> CameraFacts {
  {
    vendor: self.vendor,
    camera_model: self.camera_model,
    serial_number: self.serial_number,
    firmware: self.firmware,
    lens_model: self.lens_model,
    focal_length_mm: self.focal_length_mm,
    iris_f_number: self.iris_f_number,
    iso: self.iso,
    shutter_angle_deg: self.shutter_angle_deg,
    shutter_speed_s: self.shutter_speed_s,
    white_balance_kelvin: self.white_balance_kelvin,
    tint: self.tint,
    nd_filter: self.nd_filter,
    capture_fps: self.capture_fps,
    project_fps: self.project_fps,
    color_gamma: self.color_gamma,
    color_gamut: self.color_gamut,
    reel_name: self.reel_name,
    clip_name: self.clip_name,
    scene: self.scene,
    take: self.take,
    raw_entries: self.raw_entries,
  }
}

///|
/// 全部 `None`、`raw_entries` 为空的事实。
pub fn CameraFacts::empty() -> CameraFacts {
  {
    vendor: None,
    camera_model: None,
    serial_number: None,
    firmware: None,
    lens_model: None,
    focal_length_mm: None,
    iris_f_number: None,
    iso: None,
    shutter_angle_deg: None,
    shutter_speed_s: None,
    white_balance_kelvin: None,
    tint: None,
    nd_filter: None,
    capture_fps: None,
    project_fps: None,
    color_gamma: None,
    color_gamut: None,
    reel_name: None,
    clip_name: None,
    scene: None,
    take: None,
    raw_entries: [],
  }
}

///|
/// JSON 对象：键按字段顺序，`None` 写 `null`，有理数写成 `{ "num": …, "den": … }`，
/// `raw_entries` 写成 `[["键", "值"], …]`。
pub fn CameraFacts::to_json(self : CameraFacts) -> @json.Json {
  let entries : Array[@json.Json] = []
  for pair in self.raw_entries {
    entries.push(
      @json.Json::array([@json.Json::string(pair.0), @json.Json::string(pair.1)]),
    )
  }
  cam_json_object([
    ("vendor", cam_json_opt(self.vendor)),
    ("camera_model", cam_json_opt(self.camera_model)),
    ("serial_number", cam_json_opt(self.serial_number)),
    ("firmware", cam_json_opt(self.firmware)),
    ("lens_model", cam_json_opt(self.lens_model)),
    ("focal_length_mm", cam_json_opt_rat(self.focal_length_mm)),
    ("iris_f_number", cam_json_opt_rat(self.iris_f_number)),
    ("iso", cam_json_opt_i32(self.iso)),
    ("shutter_angle_deg", cam_json_opt_rat(self.shutter_angle_deg)),
    ("shutter_speed_s", cam_json_opt_rat(self.shutter_speed_s)),
    ("white_balance_kelvin", cam_json_opt_i32(self.white_balance_kelvin)),
    ("tint", cam_json_opt_i32(self.tint)),
    ("nd_filter", cam_json_opt(self.nd_filter)),
    ("capture_fps", cam_json_opt_rat(self.capture_fps)),
    ("project_fps", cam_json_opt_rat(self.project_fps)),
    ("color_gamma", cam_json_opt(self.color_gamma)),
    ("color_gamut", cam_json_opt(self.color_gamut)),
    ("reel_name", cam_json_opt(self.reel_name)),
    ("clip_name", cam_json_opt(self.clip_name)),
    ("scene", cam_json_opt(self.scene)),
    ("take", cam_json_opt(self.take)),
    ("raw_entries", @json.Json::array(entries)),
  ])
}

///|
/// JSON 文本；`indent` 是缩进空格数，缺省 2。
pub fn CameraFacts::to_json_string(
  self : CameraFacts,
  indent~ : Int32 = 2,
) -> String {
  self.to_json().stringify(indent~)
}

///|
/// 按书写顺序建 JSON 对象。
fn cam_json_object(pairs : Array[(String, @json.Json)]) -> @json.Json {
  let object : Map[String, @json.Json] = Map([])
  for pair in pairs {
    object[pair.0] = pair.1
  }
  @json.Json::object(object)
}

///|
/// `String?`：`None` 写 `null`。
fn cam_json_opt(value : String?) -> @json.Json {
  match value {
    Some(text) => @json.Json::string(text)
    None => @json.null
  }
}

///|
/// `Rational?`：有值写 `{ "num": …, "den": … }`，`None` 写 `null`。
fn cam_json_opt_rat(value : @moodiainfo.Rational?) -> @json.Json {
  match value {
    Some(r) => r.to_json()
    None => @json.null
  }
}

///|
/// `Int32?`：`None` 写 `null`。
fn cam_json_opt_i32(value : Int32?) -> @json.Json {
  match value {
    Some(n) => @json.Json::number(n.to_int64().to_double(), repr=n.to_string())
    None => @json.null
  }
}

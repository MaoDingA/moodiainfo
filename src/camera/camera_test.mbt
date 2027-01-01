///|
/// 用一组（键, 值）造一份最小报告（容器与轨都空，只有标签）。
fn cam_report_of(tags : Array[(String, String)]) -> @moodiainfo.Report {
  {
    container: @moodiainfo.Isobmff([]),
    file_size: 0L,
    duration: None,
    bitrate: None,
    profile: None,
    is_streamable: None,
    created: None,
    modified: None,
    tags: tags.map(fn(pair) { { key: pair.0, value: pair.1, } }),
    tracks: [],
    chapters: [],
    header_size: None,
    data_size: None,
    footer_size: None,
    stream_size: None,
    container_version: None,
    bitrate_mode: None,
  }
}

///|
fn cam_facts_of(tags : Array[(String, String)]) -> @camera.CameraFacts {
  @camera.extract_from_report(cam_report_of(tags))
}

///|
/// Sony FX3 伴生 NonRealTimeMeta XML：Device 属性 + 叶节点文本。
fn cam_sony_fx3_xml() -> String {
  (
    #|<?xml version="1.0" encoding="UTF-8"?>
    #|<NonRealTimeMeta xmlns="urn:sonyPro:mediaInfo" version="1.10">
    #|  <TargetMaterial umidRef="060A2B340101010501010D431300000001"/>
    #|  <Duration value="1458"/>
    #|  <CreationDate value="2021-05-20"/>
    #|  <Device manufacturer="Sony" modelName="ILME-FX3" serialNo="4287654"/>
    #|  <VideoFormat width="3840" height="2160" codec="XAVC HS" mediaProfile="XAVC HS 8K 24p"/>
    #|  <CaptureFps>23.98</CaptureFps>
    #|  <FormatFps>24</FormatFps>
    #|  <Group name="CameraUnitMetadataSet">
    #|    <CaptureGammaEquation>S-Log3</CaptureGammaEquation>
    #|    <CaptureColorPrimaries>S-Gamut3.Cine</CaptureColorPrimaries>
    #|    <ISO>800</ISO>
    #|    <ShutterSpeed>1/48</ShutterSpeed>
    #|    <WhiteBalance>5600K</WhiteBalance>
    #|    <LensAttributes>
    #|      <LensModel>FE 24mm F1.4 GM</LensModel>
    #|      <FocalLength>24</FocalLength>
    #|      <FNumber>1.4</FNumber>
    #|    </LensAttributes>
    #|    <FirmwareVersion>3.00</FirmwareVersion>
    #|  </Group>
    #|</NonRealTimeMeta>
    #|
  )
}

///|
test "sony fx3 nrtm xml: device attributes and leaf nodes" {
  let f = @camera.parse_sony_nrtm_xml(cam_sony_fx3_xml())
  assert_eq(f.vendor, Some("Sony"))
  assert_eq(f.camera_model, Some("ILME-FX3"))
  assert_eq(f.serial_number, Some("4287654"))
  assert_eq(f.firmware, Some("3.00"))
  assert_eq(f.capture_fps, Some({ num: 1199, den: 50, }))
  assert_eq(f.project_fps, Some({ num: 24, den: 1, }))
  assert_eq(f.color_gamma, Some("S-Log3"))
  assert_eq(f.color_gamut, Some("S-Gamut3.Cine"))
  assert_eq(f.iso, Some(800))
  assert_eq(f.shutter_speed_s, Some({ num: 1, den: 48, }))
  assert_eq(f.white_balance_kelvin, Some(5600))
  assert_eq(f.lens_model, Some("FE 24mm F1.4 GM"))
  assert_eq(f.focal_length_mm, Some({ num: 24, den: 1, }))
  assert_eq(f.iris_f_number, Some({ num: 7, den: 5, }))
  assert_eq(f.shutter_angle_deg, None)
  assert_eq(f.tint, None)
}

///|
test "sony xml: raw entries keep the original node paths" {
  let f = @camera.parse_sony_nrtm_xml(cam_sony_fx3_xml())
  let keys = f.raw_entries.map(fn(pair) { pair.0 })
  assert_true(keys.contains("nonrealtimemeta.device.manufacturer"))
  assert_true(keys.contains("nonrealtimemeta.capturefps"))
  assert_true(
    keys.contains(
      "nonrealtimemeta.group.cameraunitmetadataset.capturegammaequation",
    ) ||
    keys.contains("nonrealtimemeta.group.capturegammaequation"),
  )
  // 没归到字段的属性（umidRef / value / width …）不进 raw_entries
  assert_false(keys.exists(fn(k) { k.has_suffix("umidref") }))
  assert_false(keys.exists(fn(k) { k.has_suffix("width") }))
}

///|
test "sony venice nrtm xml: fraction fps, shutter angle, nd and reel/clip/scene/take" {
  let xml =
    #|<?xml version="1.0" encoding="UTF-8"?>
    #|<NonRealTimeMeta xmlns="urn:sonyPro:mediaInfo" version="1.10">
    #|  <Device manufacturer="Sony" modelName="VENICE-2" serialNo="0001234" firmware="8.0"/>
    #|  <CaptureFps>24000/1001</CaptureFps>
    #|  <FormatFps>24000/1001</FormatFps>
    #|  <Group name="CameraUnitMetadataSet">
    #|    <CaptureGammaEquation>S-Log3</CaptureGammaEquation>
    #|    <CaptureColorPrimaries>S-Gamut3.Cine</CaptureColorPrimaries>
    #|    <ISO>1250</ISO>
    #|    <ShutterAngle>172.8</ShutterAngle>
    #|    <WhiteBalance>4300</WhiteBalance>
    #|    <Tint>-3</Tint>
    #|    <LensModel>Cooke S4 32mm T2.8</LensModel>
    #|    <NDFilter>0.6</NDFilter>
    #|    <ReelName>A001</ReelName>
    #|    <ClipName>A001C001</ClipName>
    #|    <Scene>42</Scene>
    #|    <Take>7</Take>
    #|  </Group>
    #|</NonRealTimeMeta>
    #|
  let f = @camera.parse_sony_nrtm_xml(xml)
  assert_eq(f.camera_model, Some("VENICE-2"))
  assert_eq(f.firmware, Some("8.0"))
  assert_eq(f.capture_fps, Some({ num: 24000, den: 1001, }))
  assert_eq(f.project_fps, Some({ num: 24000, den: 1001, }))
  assert_eq(f.iso, Some(1250))
  assert_eq(f.shutter_angle_deg, Some({ num: 864, den: 5, }))
  assert_eq(f.shutter_speed_s, None)
  assert_eq(f.white_balance_kelvin, Some(4300))
  assert_eq(f.tint, Some(-3))
  assert_eq(f.lens_model, Some("Cooke S4 32mm T2.8"))
  assert_eq(f.focal_length_mm, Some({ num: 32, den: 1, }))
  assert_eq(f.iris_f_number, Some({ num: 14, den: 5, }))
  assert_eq(f.nd_filter, Some("0.6"))
  assert_eq(f.reel_name, Some("A001"))
  assert_eq(f.clip_name, Some("A001C001"))
  assert_eq(f.scene, Some("42"))
  assert_eq(f.take, Some("7"))
}

///|
test "sony xml: case-insensitive node names and self-closing leaves" {
  let xml =
    #|<?xml version="1.0" encoding="UTF-8"?>
    #|<nonrealtimemeta>
    #|  <device Manufacturer="SONY" ModelName="pxw-fx9" SERIALNO="99"/>
    #|  <capturefps>29.97p</capturefps>
    #|  <formatfps>29.97</formatfps>
    #|  <lensmodel>FE 24-70mm f/2.8 GM</lensmodel>
    #|  <cameraserialnumber/>
    #|</nonrealtimemeta>
    #|
  let f = @camera.parse_sony_nrtm_xml(xml)
  assert_eq(f.vendor, Some("Sony"))
  assert_eq(f.camera_model, Some("pxw-fx9"))
  assert_eq(f.serial_number, Some("99"))
  assert_eq(f.capture_fps, Some({ num: 2997, den: 100, }))
  assert_eq(f.project_fps, Some({ num: 2997, den: 100, }))
  assert_eq(f.lens_model, Some("FE 24-70mm f/2.8 GM"))
  // 变焦范围 24-70mm 不是一个焦距值，不填
  assert_eq(f.focal_length_mm, None)
  assert_eq(f.iris_f_number, Some({ num: 14, den: 5, }))
}

///|
test "sony xml: malformed or non-xml input yields all none without raising" {
  let broken = @camera.parse_sony_nrtm_xml(
    "<NonRealTimeMeta><Device manufacturer=\"Sony\"",
  )
  assert_eq(broken, @camera.CameraFacts::empty())
  let garbage = @camera.parse_sony_nrtm_xml("not xml at all")
  assert_eq(garbage, @camera.CameraFacts::empty())
  let empty = @camera.parse_sony_nrtm_xml("")
  assert_eq(empty, @camera.CameraFacts::empty())
}

///|
test "sony xml: empty and placeholder values are not written" {
  let xml =
    #|<?xml version="1.0" encoding="UTF-8"?>
    #|<NonRealTimeMeta>
    #|  <Device manufacturer="Sony" modelName="" serialNo="-"/>
    #|  <CaptureFps>   </CaptureFps>
    #|  <ISO>N/A</ISO>
    #|  <LensModel>FE 50mm F1.8</LensModel>
    #|</NonRealTimeMeta>
    #|
  let f = @camera.parse_sony_nrtm_xml(xml)
  assert_eq(f.vendor, Some("Sony"))
  assert_eq(f.camera_model, None)
  assert_eq(f.serial_number, None)
  assert_eq(f.capture_fps, None)
  assert_eq(f.iso, None)
  assert_eq(f.lens_model, Some("FE 50mm F1.8"))
  assert_eq(f.raw_entries.length(), 2)
}

///|
test "arri alexa mini lf quicktime tags" {
  let f = cam_facts_of([
    ("com.arri.camera.CameraName", "Alexa Mini LF"),
    ("com.arri.camera.CameraSerialNumber", "12345"),
    ("com.arri.camera.CameraFirmwareVersion", "7.1.0"),
    ("com.arri.camera.ColorGamma", "LogC3"),
    ("com.arri.camera.ColorGamut", "AWG3"),
    ("com.arri.camera.ProjectFps", "23.976"),
    ("com.arri.camera.Fps", "23.976"),
    ("com.arri.camera.ExposureIndex", "800"),
    ("com.arri.camera.ShutterAngle", "172.8"),
    ("com.arri.camera.WhiteBalance", "5600 K"),
    ("com.arri.camera.ReelName", "A002"),
    ("com.arri.camera.ClipName", "A002C003_210520KF"),
    ("com.arri.camera.Scene", "12"),
    ("com.arri.camera.Take", "3"),
  ])
  assert_eq(f.vendor, Some("ARRI"))
  assert_eq(f.camera_model, Some("Alexa Mini LF"))
  assert_eq(f.serial_number, Some("12345"))
  assert_eq(f.firmware, Some("7.1.0"))
  assert_eq(f.color_gamma, Some("LogC3"))
  assert_eq(f.color_gamut, Some("AWG3"))
  assert_eq(f.capture_fps, Some({ num: 2997, den: 125, }))
  assert_eq(f.project_fps, Some({ num: 2997, den: 125, }))
  assert_eq(f.iso, Some(800))
  assert_eq(f.shutter_angle_deg, Some({ num: 864, den: 5, }))
  assert_eq(f.shutter_speed_s, None)
  assert_eq(f.white_balance_kelvin, Some(5600))
  assert_eq(f.reel_name, Some("A002"))
  assert_eq(f.clip_name, Some("A002C003_210520KF"))
  assert_eq(f.scene, Some("12"))
  assert_eq(f.take, Some("3"))
  assert_eq(f.raw_entries.length(), 14)
}

///|
test "arri lens data splits focal length and iris" {
  let f = cam_facts_of([
    ("com.arri.camera.LensData", "32 mm T2.8"),
    ("com.arri.camera.FocalLength", "50"),
    ("com.arri.camera.Iris", "f/4"),
  ])
  assert_eq(f.lens_model, Some("32 mm T2.8"))
  assert_eq(f.focal_length_mm, Some({ num: 32, den: 1, }))
  assert_eq(f.iris_f_number, Some({ num: 14, den: 5, }))
}

///|
test "red v-raptor tags" {
  let f = cam_facts_of([
    ("com.red.RedCameraModel", "V-RAPTOR [X]"),
    ("com.red.RedSerialNumber", "00123"),
    ("com.red.camera.FirmwareVersion", "8.5.1"),
    ("com.red.RedGamma", "REDLog3G10"),
    ("com.red.RedColorSpace", "REDWideGamutRGB"),
    ("com.red.camera.ISO", "800"),
    ("com.red.camera.Framerate", "23.98"),
    ("com.red.camera.ShutterSpeed", "1/48"),
    ("com.red.camera.Kelvin", "5600"),
    ("com.red.camera.LensModel", "Zeiss Supreme 29mm T1.5"),
  ])
  assert_eq(f.vendor, Some("RED"))
  assert_eq(f.camera_model, Some("V-RAPTOR [X]"))
  assert_eq(f.serial_number, Some("00123"))
  assert_eq(f.firmware, Some("8.5.1"))
  assert_eq(f.color_gamma, Some("REDLog3G10"))
  assert_eq(f.color_gamut, Some("REDWideGamutRGB"))
  assert_eq(f.iso, Some(800))
  assert_eq(f.capture_fps, Some({ num: 1199, den: 50, }))
  assert_eq(f.project_fps, None)
  assert_eq(f.shutter_speed_s, Some({ num: 1, den: 48, }))
  assert_eq(f.white_balance_kelvin, Some(5600))
  assert_eq(f.lens_model, Some("Zeiss Supreme 29mm T1.5"))
  assert_eq(f.focal_length_mm, Some({ num: 29, den: 1, }))
  assert_eq(f.iris_f_number, Some({ num: 3, den: 2, }))
}

///|
test "blackmagic pocket tags" {
  let f = cam_facts_of([
    ("com.blackmagic-design.camera.Make", "Blackmagic Design"),
    ("com.blackmagic-design.camera.Model", "Pocket Cinema Camera 4K"),
    ("com.blackmagic-design.camera.Lens", "Panasonic 12-35mm f/2.8"),
    ("com.blackmagic-design.camera.ISO", "400"),
    ("com.blackmagic-design.camera.ShutterSpeed", "1/50"),
    ("com.blackmagic-design.camera.Gamma", "BMD Film Gen 5"),
    ("com.blackmagic-design.camera.Gamut", "Blackmagic Design Wide Gamut"),
    ("com.blackmagic-design.camera.FPS", "25"),
    ("com.blackmagic-design.camera.ProjectFps", "25"),
    ("com.blackmagic-design.camera.WhiteBalance", "5600"),
    ("com.blackmagic-design.camera.Timecode", "13:45:22:08"),
  ])
  assert_eq(f.vendor, Some("Blackmagic"))
  assert_eq(f.camera_model, Some("Pocket Cinema Camera 4K"))
  assert_eq(f.lens_model, Some("Panasonic 12-35mm f/2.8"))
  assert_eq(f.focal_length_mm, None)
  assert_eq(f.iris_f_number, Some({ num: 14, den: 5, }))
  assert_eq(f.iso, Some(400))
  assert_eq(f.shutter_speed_s, Some({ num: 1, den: 50, }))
  assert_eq(f.color_gamma, Some("BMD Film Gen 5"))
  assert_eq(f.color_gamut, Some("Blackmagic Design Wide Gamut"))
  assert_eq(f.capture_fps, Some({ num: 25, den: 1, }))
  assert_eq(f.project_fps, Some({ num: 25, den: 1, }))
  assert_eq(f.white_balance_kelvin, Some(5600))
  // timecode 不是相机事实字段，也不进 raw_entries
  assert_eq(f.raw_entries.length(), 10)
}

///|
test "blackmagic ursa bmd tags and logc4 gamma naming" {
  let f = cam_facts_of([
    ("bmd.CameraModel", "URSA Mini Pro 4.6K G2"),
    ("bmd.SoftwareVersion", "7.3.1"),
    ("bmd.Fps", "50"),
    ("bmd.Gamma", "BMD Film"),
  ])
  assert_eq(f.vendor, Some("Blackmagic"))
  assert_eq(f.camera_model, Some("URSA Mini Pro 4.6K G2"))
  assert_eq(f.firmware, Some("7.3.1"))
  assert_eq(f.capture_fps, Some({ num: 50, den: 1, }))
  assert_eq(f.color_gamma, Some("BMD Film"))
}

///|
test "canon cinema xml" {
  let xml =
    #|<?xml version="1.0" encoding="UTF-8"?>
    #|<CanonClipMetadata version="1.0">
    #|  <CameraModel>Canon XF605</CameraModel>
    #|  <CameraSerialNumber>1234567890AB</CameraSerialNumber>
    #|  <FirmwareVersion>1.0.1.1</FirmwareVersion>
    #|  <VideoInfo>
    #|    <CaptureFps>29.97</CaptureFps>
    #|    <FormatFps>29.97</FormatFps>
    #|    <Gamma>Canon Log 3</Gamma>
    #|    <ColorGamut>Canon Cinema Gamut</ColorGamut>
    #|    <NDFilter>1/8</NDFilter>
    #|  </VideoInfo>
    #|  <CameraInfo>
    #|    <LensType>Canon CN-E 18-80mm T4.4 L IS KAS S</LensType>
    #|    <FocalLength>35</FocalLength>
    #|    <Aperture>T4.4</Aperture>
    #|    <ISO>3200</ISO>
    #|    <ShutterSpeed>1/60</ShutterSpeed>
    #|    <WhiteBalance>5600K</WhiteBalance>
    #|  </CameraInfo>
    #|  <ClipInfo>
    #|    <ReelName>A003</ReelName>
    #|    <ClipName>A003C001</ClipName>
    #|    <Scene>5</Scene>
    #|    <Take>2</Take>
    #|  </ClipInfo>
    #|</CanonClipMetadata>
    #|
  let f = @camera.parse_canon_xml(xml)
  assert_eq(f.vendor, Some("Canon"))
  assert_eq(f.camera_model, Some("Canon XF605"))
  assert_eq(f.serial_number, Some("1234567890AB"))
  assert_eq(f.firmware, Some("1.0.1.1"))
  assert_eq(f.capture_fps, Some({ num: 2997, den: 100, }))
  assert_eq(f.project_fps, Some({ num: 2997, den: 100, }))
  assert_eq(f.color_gamma, Some("Canon Log 3"))
  assert_eq(f.color_gamut, Some("Canon Cinema Gamut"))
  assert_eq(f.nd_filter, Some("1/8"))
  assert_eq(f.lens_model, Some("Canon CN-E 18-80mm T4.4 L IS KAS S"))
  // 变焦范围不出焦距；35 来自 <FocalLength> 节点
  assert_eq(f.focal_length_mm, Some({ num: 35, den: 1, }))
  assert_eq(f.iris_f_number, Some({ num: 22, den: 5, }))
  assert_eq(f.iso, Some(3200))
  assert_eq(f.shutter_speed_s, Some({ num: 1, den: 60, }))
  assert_eq(f.white_balance_kelvin, Some(5600))
  assert_eq(f.reel_name, Some("A003"))
  assert_eq(f.clip_name, Some("A003C001"))
  assert_eq(f.scene, Some("5"))
  assert_eq(f.take, Some("2"))
}

///|
test "canon xml: broken input yields empty facts, and xml entities decode" {
  assert_eq(@camera.parse_canon_xml("<x><y>"), @camera.CameraFacts::empty())
  let xml =
    #|<?xml version="1.0" encoding="UTF-8"?>
    #|<Metadata>
    #|  <CameraModel>EOS &amp; C70</CameraModel>
    #|  <LensType>CN-E 30&#45;105mm</LensType>
    #|  <ClipName>&#x41;003C001</ClipName>
    #|</Metadata>
    #|
  let f = @camera.parse_canon_xml(xml)
  assert_eq(f.vendor, Some("Canon"))
  assert_eq(f.camera_model, Some("EOS & C70"))
  assert_eq(f.lens_model, Some("CN-E 30-105mm"))
  assert_eq(f.clip_name, Some("A003C001"))
}

///|
test "apple iphone quicktime tags including cameratechnicaldetails" {
  let f = cam_facts_of([
    ("com.apple.quicktime.make", "Apple"),
    ("com.apple.quicktime.model", "iPhone 15 Pro"),
    ("com.apple.quicktime.software", "17.5.1"),
    (
      "com.apple.quicktime.lens.model", "iPhone 15 Pro back triple camera 6.765mm f/1.78",
    ),
    (
      "com.apple.quicktime.cameratechnicaldetails", "29.99 fps, 1/60 s, 6.765 mm, f/1.78, ISO 125",
    ),
    ("com.apple.quicktime.colorspace", "ITU-R BT.709"),
    ("com.apple.quicktime.creationdate", "2024-01-01T00:00:00Z"),
  ])
  assert_eq(f.vendor, Some("Apple"))
  assert_eq(f.camera_model, Some("iPhone 15 Pro"))
  assert_eq(f.firmware, Some("17.5.1"))
  assert_eq(
    f.lens_model,
    Some("iPhone 15 Pro back triple camera 6.765mm f/1.78"),
  )
  assert_eq(f.focal_length_mm, Some({ num: 1353, den: 200, }))
  assert_eq(f.iris_f_number, Some({ num: 89, den: 50, }))
  assert_eq(f.capture_fps, Some({ num: 2999, den: 100, }))
  assert_eq(f.shutter_speed_s, Some({ num: 1, den: 60, }))
  assert_eq(f.iso, Some(125))
  assert_eq(f.color_gamut, Some("ITU-R BT.709"))
  assert_eq(f.raw_entries.length(), 6)
}

///|
test "generic mxf and quicktime tag names" {
  let f = cam_facts_of([
    ("Make", "Sony"),
    ("Model", "PXW-FX9"),
    ("SerialNumber", "0123456789A"),
    ("FocalLength", "35"),
    ("FNumber", "4"),
    ("LensModel", "FE 24-70mm F2.8 GM"),
    ("ExposureTime", "1/48"),
    ("ISO", "800"),
    ("FrameRate", "25"),
    ("WhiteBalance", "3200"),
  ])
  assert_eq(f.vendor, Some("Sony"))
  assert_eq(f.camera_model, Some("PXW-FX9"))
  assert_eq(f.serial_number, Some("0123456789A"))
  assert_eq(f.focal_length_mm, Some({ num: 35, den: 1, }))
  assert_eq(f.iris_f_number, Some({ num: 4, den: 1, }))
  assert_eq(f.lens_model, Some("FE 24-70mm F2.8 GM"))
  assert_eq(f.shutter_speed_s, Some({ num: 1, den: 48, }))
  assert_eq(f.iso, Some(800))
  assert_eq(f.capture_fps, Some({ num: 25, den: 1, }))
  assert_eq(f.white_balance_kelvin, Some(3200))
  // `lens.model` 属于镜头；机型已由前面的 Model 填好，不被它覆盖
  assert_eq(f.camera_model, Some("PXW-FX9"))
}

///|
test "lens.model key belongs to lens, not camera model" {
  let f = cam_facts_of([
    ("com.apple.quicktime.lens.model", "iPhone 12 back camera 4.2mm f/1.6"),
    ("com.apple.quicktime.model", "iPhone 12"),
  ])
  assert_eq(f.lens_model, Some("iPhone 12 back camera 4.2mm f/1.6"))
  assert_eq(f.focal_length_mm, Some({ num: 21, den: 5, }))
  assert_eq(f.iris_f_number, Some({ num: 8, den: 5, }))
  assert_eq(f.camera_model, Some("iPhone 12"))
}

///|
test "project fps and capture fps are separate fields" {
  let f = cam_facts_of([
    ("com.arri.camera.ProjectFps", "24"),
    ("com.arri.camera.Fps", "48"),
    ("com.arri.camera.FpsChannelB", "60"),
    ("sony.FormatFps", "25"),
    ("FormatFps", "30"),
  ])
  assert_eq(f.capture_fps, Some({ num: 48, den: 1, }))
  assert_eq(f.project_fps, Some({ num: 24, den: 1, }))
}

///|
test "rational text: fractions, decimals, thousand separators and invalid values" {
  let ok = cam_facts_of([
    ("FocalLength", "24.7 mm"),
    ("FNumber", "T2.8"),
    ("FrameRate", "24000/1001"),
    ("ExposureTime", "1/48 s"),
    ("ShutterAngle", "180°"),
    ("WhiteBalance", "5,600K"),
    ("ISO", "12,800"),
  ])
  assert_eq(ok.focal_length_mm, Some({ num: 247, den: 10, }))
  assert_eq(ok.iris_f_number, Some({ num: 14, den: 5, }))
  assert_eq(ok.capture_fps, Some({ num: 24000, den: 1001, }))
  assert_eq(ok.shutter_speed_s, Some({ num: 1, den: 48, }))
  assert_eq(ok.shutter_angle_deg, Some({ num: 180, den: 1, }))
  assert_eq(ok.white_balance_kelvin, Some(5600))
  assert_eq(ok.iso, Some(12800))
  let bad = cam_facts_of([
    ("FocalLength", "abc"),
    ("FNumber", "f/"),
    ("FrameRate", "1/0"),
    ("ExposureTime", "1/"),
    ("ShutterAngle", "/48"),
    ("WhiteBalance", "Tungsten"),
    ("ISO", "2147483648"),
    ("ShutterSpeed", "1/2/3"),
  ])
  assert_eq(bad.focal_length_mm, None)
  assert_eq(bad.iris_f_number, None)
  assert_eq(bad.capture_fps, None)
  assert_eq(bad.shutter_speed_s, None)
  assert_eq(bad.shutter_angle_deg, None)
  assert_eq(bad.white_balance_kelvin, None)
  assert_eq(bad.iso, None)
  // 解析不了的字段仍保留原始键值供核查
  assert_eq(bad.raw_entries.length(), 8)
}

///|
test "fnumber text: T prefix, f slash, bare decimal and uppercase F" {
  let f = cam_facts_of([
    ("Aperture", "T1.5"),
    ("com.arri.camera.Iris", "f/2.8"),
    ("FNumber", "1.78"),
    ("com.red.camera.Aperture", "F4"),
    ("com.blackmagic-design.camera.FStop", "f 5.6"),
  ])
  assert_eq(f.iris_f_number, Some({ num: 3, den: 2, }))
  let g = cam_facts_of([("FNumber", "f/2.8")])
  assert_eq(g.iris_f_number, Some({ num: 14, den: 5, }))
  let h = cam_facts_of([("FNumber", "F4")])
  assert_eq(h.iris_f_number, Some({ num: 4, den: 1, }))
  let k = cam_facts_of([("FNumber", "f 5.6")])
  assert_eq(k.iris_f_number, Some({ num: 28, den: 5, }))
}

///|
test "fps text: suffixes p / i / fps and fractions" {
  let f = cam_facts_of([("FrameRate", "50i")])
  assert_eq(f.capture_fps, Some({ num: 50, den: 1, }))
  let g = cam_facts_of([("FrameRate", "29.97p")])
  assert_eq(g.capture_fps, Some({ num: 2997, den: 100, }))
  let h = cam_facts_of([("FrameRate", "25 fps")])
  assert_eq(h.capture_fps, Some({ num: 25, den: 1, }))
  let k = cam_facts_of([("FrameRate", "60000/1001")])
  assert_eq(k.capture_fps, Some({ num: 60000, den: 1001, }))
}

///|
test "shutter speed text: fraction, decimal seconds, integer seconds" {
  let f = cam_facts_of([("ExposureTime", "1/96")])
  assert_eq(f.shutter_speed_s, Some({ num: 1, den: 96, }))
  let g = cam_facts_of([("ExposureTime", "0.5")])
  assert_eq(g.shutter_speed_s, Some({ num: 1, den: 2, }))
  let h = cam_facts_of([("ExposureTime", "1/50 s")])
  assert_eq(h.shutter_speed_s, Some({ num: 1, den: 50, }))
}

///|
test "vendor normalization: known names get canonical case, unknown kept verbatim" {
  let f = cam_facts_of([
    ("Make", "SONY Corporation"),
    ("com.arri.camera.Scene", "1"),
  ])
  assert_eq(f.vendor, Some("Sony"))
  let g = cam_facts_of([("Make", "Red Digital Cinema")])
  assert_eq(g.vendor, Some("RED"))
  let h = cam_facts_of([("Make", "Blackmagic Design")])
  assert_eq(h.vendor, Some("Blackmagic"))
  let k = cam_facts_of([("Make", "ACME Cameras")])
  assert_eq(k.vendor, Some("ACME Cameras"))
  // 文件里显式的 Make 优先于键名前缀推断；没有 Make 时才按前缀记
  let m = cam_facts_of([("com.red.RedGamma", "REDLog3G10"), ("Make", "ACME")])
  assert_eq(m.vendor, Some("ACME"))
  let n = cam_facts_of([("com.red.RedGamma", "REDLog3G10")])
  assert_eq(n.vendor, Some("RED"))
}

///|
test "first match wins on duplicate keys and ignored keys stay out of raw entries" {
  let f = cam_facts_of([
    ("Model", "First"),
    ("Model", "Second"),
    ("ISO", "100"),
    ("ISO", "200"),
    ("UnknownKey", "whatever"),
    ("Duration", "10s"),
  ])
  assert_eq(f.camera_model, Some("First"))
  assert_eq(f.iso, Some(100))
  assert_eq(f.raw_entries.length(), 4)
}

///|
test "merge: primary wins, secondary fills none fields, raw entries deduplicated" {
  let primary = cam_facts_of([
    ("Make", "Sony"),
    ("ISO", "800"),
    ("ClipName", "A001C001"),
  ])
  let secondary = cam_facts_of([
    ("Make", "ARRI"),
    ("Model", "Alexa Mini LF"),
    ("ISO", "3200"),
    ("ClipName", "A001C001"),
    ("Scene", "7"),
  ])
  let merged = @camera.merge_camera_facts(primary, secondary)
  assert_eq(merged.vendor, Some("Sony"))
  assert_eq(merged.camera_model, Some("Alexa Mini LF"))
  assert_eq(merged.iso, Some(800))
  assert_eq(merged.clip_name, Some("A001C001"))
  assert_eq(merged.scene, Some("7"))
  // 只有（键, 值）完全相同的项才算重复：Make/ISO 两边值不同，都保留
  assert_eq(merged.raw_entries.length(), 7)
  let pairs = merged.raw_entries.map(fn(pair) { pair.0 })
  assert_eq(pairs, ["Make", "ISO", "ClipName", "Make", "Model", "ISO", "Scene"])
}

///|
test "merge: companion xml over container tags" {
  let container = cam_facts_of([("Make", "Sony"), ("Model", "ILME-FX3")])
  let companion = @camera.parse_sony_nrtm_xml(cam_sony_fx3_xml())
  let merged = @camera.merge_camera_facts(container, companion)
  assert_eq(merged.vendor, Some("Sony"))
  assert_eq(merged.camera_model, Some("ILME-FX3"))
  assert_eq(merged.capture_fps, Some({ num: 1199, den: 50, }))
  assert_eq(merged.iso, Some(800))
  assert_eq(merged.raw_entries.length(), 2 + companion.raw_entries.length())
}

///|
test "empty facts are all none" {
  let f = @camera.CameraFacts::empty()
  assert_eq(f.vendor, None)
  assert_eq(f.camera_model, None)
  assert_eq(f.focal_length_mm, None)
  assert_eq(f.iso, None)
  assert_eq(f.capture_fps, None)
  assert_eq(f.color_gamma, None)
  assert_eq(f.raw_entries, [])
  assert_eq(@camera.extract_from_report(cam_report_of([])), f)
}

///|
test "json: none fields write null and rationals write num/den" {
  let f = cam_facts_of([("FocalLength", "24.7 mm"), ("ISO", "800")])
  inspect(
    f.to_json_string(indent=0),
    content=(
      #|{"vendor":null,"camera_model":null,"serial_number":null,"firmware":null,"lens_model":null,"focal_length_mm":{"num":247,"den":10},"iris_f_number":null,"iso":800,"shutter_angle_deg":null,"shutter_speed_s":null,"white_balance_kelvin":null,"tint":null,"nd_filter":null,"capture_fps":null,"project_fps":null,"color_gamma":null,"color_gamut":null,"reel_name":null,"clip_name":null,"scene":null,"take":null,"raw_entries":[["FocalLength","24.7 mm"],["ISO","800"]]}
    ),
  )
  assert_eq(
    @camera.CameraFacts::empty().to_json_string(indent=0),
    "{\"vendor\":null,\"camera_model\":null,\"serial_number\":null,\"firmware\":null,\"lens_model\":null,\"focal_length_mm\":null,\"iris_f_number\":null,\"iso\":null,\"shutter_angle_deg\":null,\"shutter_speed_s\":null,\"white_balance_kelvin\":null,\"tint\":null,\"nd_filter\":null,\"capture_fps\":null,\"project_fps\":null,\"color_gamma\":null,\"color_gamut\":null,\"reel_name\":null,\"clip_name\":null,\"scene\":null,\"take\":null,\"raw_entries\":[]}",
  )
}

///|
test "json: default indent is two spaces and rational json is the shared shape" {
  let f = cam_facts_of([("Make", "ARRI")])
  assert_true(f.to_json_string().contains("\n  \"vendor\": \"ARRI\","))
  assert_eq(
    f.to_json().stringify(indent=0),
    "{\"vendor\":\"ARRI\",\"camera_model\":null,\"serial_number\":null,\"firmware\":null,\"lens_model\":null,\"focal_length_mm\":null,\"iris_f_number\":null,\"iso\":null,\"shutter_angle_deg\":null,\"shutter_speed_s\":null,\"white_balance_kelvin\":null,\"tint\":null,\"nd_filter\":null,\"capture_fps\":null,\"project_fps\":null,\"color_gamma\":null,\"color_gamut\":null,\"reel_name\":null,\"clip_name\":null,\"scene\":null,\"take\":null,\"raw_entries\":[[\"Make\",\"ARRI\"]]}",
  )
  let g = cam_facts_of([("FrameRate", "24000/1001")])
  assert_eq(
    g.capture_fps.unwrap().to_json().stringify(),
    "{\"num\":24000,\"den\":1001}",
  )
}

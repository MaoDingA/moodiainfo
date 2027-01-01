# camera：相机拍摄参数的统一只读事实

把各家相机写在容器标签或伴生 XML 里的拍摄参数归一到同一份 `CameraFacts`：厂商、机型、序列号、固件、镜头、焦距、光圈、ISO、
快门、白平衡、ND、帧率、色彩、卷 / 片段 / 场 / 次。只读事实：解析不了的值留 `None`，不猜、不换算成浮点。

```moonbit
let facts = @camera.extract_from_report(report)                 // 从容器标签归一
let xml = @camera.parse_canon_xml(text)                          // Canon 伴生 XML
let merged = @camera.merge_camera_facts(facts, xml)              // 主份非空字段优先，空位用副份补
println(facts.to_json_string(indent=2))
```

## 公开 API（`pkg.generated.mbti`）

| API | 说明 |
|---|---|
| `struct CameraFacts { vendor; camera_model; serial_number; firmware; lens_model; focal_length_mm; iris_f_number; iso; shutter_angle_deg; shutter_speed_s; white_balance_kelvin; tint; nd_filter; capture_fps; project_fps; color_gamma; color_gamut; reel_name; clip_name; scene; take; raw_entries }` | 除 `raw_entries : Array[(String, String)]` 外全部可选；数值字段用 `Rational`（精确值）或 `Int32` |
| `CameraFacts::empty()` | 全空 |
| `CameraFacts::to_json()` / `to_json_string(indent~)` | JSON；`raw_entries` 原样带出 |
| `extract_from_report(Report) -> CameraFacts` | 从 `Report.tags` 归一 |
| `parse_canon_xml(String) -> CameraFacts` | Canon 伴生 XML：按节点名归一（`CameraModel` / `CameraSerialNumber` / `FirmwareVersion` / `LensType` / `FocalLength` / `Aperture` / `ISO` / `ShutterSpeed` / `WhiteBalance` / `CaptureFps` / `FormatFps` / `Gamma` / `ColorGamut` / `ClipName` / `ReelName` / `Scene` / `Take` / `NDFilter` 等），大小写无关、不限嵌套深度 |
| `parse_sony_nrtm_xml(String) -> CameraFacts` | Sony 非实时元数据 XML：`CaptureFps` / `FormatFps`、`CameraUnitMetadataSet` 下的 `CaptureGammaEquation` / `CaptureColorPrimaries`、`ISO` / `ShutterSpeed` / `WhiteBalance`、`LensAttributes` 下的 `LensModel` / `FocalLength` / `FNumber` 等 |
| `merge_camera_facts(primary, secondary) -> CameraFacts` | `primary` 每个非空字段保留，空位用 `secondary` 补；`raw_entries` 先主后副并去重 |

## 键名归一

取键的最后一段（去厂商前缀）、去掉分隔符后查表：先精确匹配，再按关键字包含匹配。认得的族：QuickTime / MXF 私有标签
（`com.arri.camera.*`、`com.red.*`、`com.blackmagic-design.*`、`com.apple.quicktime.*`、`bmd.*` …）、Sony / Canon / DJI / Panasonic 的常见键名，
以及 MXF / XML 里的通用标签名（`Make` / `Model` / `SerialNumber` / `LensModel` / `FocalLength` / `FNumber` / `ExposureTime` / `ISO` / `FrameRate` …）。
没认出的键不丢：原样进 `raw_entries`。

## 值解析

整数、十进制精确有理数、`a/b` 分数、带单位的帧率 / 焦距 / 光圈 / 色温 / 快门都按文本原值精确转换，不经过浮点；解析不了返回 `None`。
Canon / Sony 的 XML 结构坏掉时返回能读到的部分（根元素都读不到就是全 `None`）；厂商没写时分别记 `Canon` / `Sony`（函数契约即该厂商的伴生文件）。

## 依赖与测试

只依赖根包与 `core/json`；全目标。`camera_test.mbt` 28 条同步单测（键名归一、值解析、两份 XML、合并）。

# timeline：剪辑工程文件的只读解析

读 FCPXML（Final Cut Pro X）、FCP7 XML（`xmeml`）与 OTIO（JSON）三种剪辑工程文件，提取时间线名、帧率、画幅、起始时间码、
丢帧标志、时长、各类轨道数、片段与标记。全部是精确有理数：帧数按文件里的帧率转成分数秒，不经过浮点。

```moonbit
match @timeline.parse_timeline(text) {        // 按内容自动识别格式
  Ok(report) => println(report.to_json_string(indent=2))
  Err(message) => println(message)            // 单行错误说明
}
```

## 公开 API（`pkg.generated.mbti`）

| API | 说明 |
|---|---|
| `parse_timeline(String) -> Result[TimelineReport, String]` | 按内容自动识别：文本含 `<fcpxml` → FCPXML；含 `<xmeml` → FCP7 XML；去空白后以 `{` 开头且含 `"OTIO_SCHEMA"` → OTIO；都不是 → `Err` |
| `parse_fcpxml(String)` / `parse_xmeml(String)` / `parse_otio(String) -> Result[TimelineReport, String]` | 指定格式解析；结构坏掉 → `Err` |
| `struct TimelineReport { format; format_version?; timeline_name?; frame_rate?; width?; height?; timecode_start?; drop_frame?; duration?; video_track_count; audio_track_count; clips; markers }`（`pub(all)`） | `format` 为 `fcpxml` / `xmeml` / `otio`；`empty(format)` 构造空报告 |
| `TimelineReport::empty(String) -> Self` | 按格式名构造空报告（`clips` / `markers` 为空，计数为 0） |
| `struct TimelineClip { name; track_kind; track_index; record_start; duration; source_start?; media_ref?; enabled }` | 时间线上的一个片段：轨道种类 / 序号、时间线起点与时长（秒）、源素材入点（秒）、素材引用、是否启用 |
| `struct TimelineMarker { name; start; note? }` | 标记；嵌套片段内的标记按宿主片段偏移折算到时间线 |
| `TimelineReport` / `TimelineClip` / `TimelineMarker::to_json()`；`TimelineReport::to_json_string(indent~)` | JSON；有理数以 num / den 写出 |

## 格式要点

- FCPXML：片段先带原始 lane 收集，最后折算同类轨道序号；gap 跳过但推进游标；asset 缺 `media-rep` 时退回资源 id；序列标记与章节标记按秒。1.8 / 1.10 都认。
- FCP7 XML（`xmeml`）：`<rate><timebase>N</timebase><ntsc>TRUE|FALSE</ntsc></rate>` → `ntsc=TRUE` 时 24 / 30 / 60 → `24000/1001` / `30000/1001` / `60000/1001`，`FALSE` → `timebase/1`；帧号按源帧率转精确秒；丢帧时间码字符串按原样识别。
- OTIO：只认 `Object` / `Array` / `String` / `Number` 四种 JSON 形态；gap 推进游标；十进制帧率按源文本保留为精确有理数；时间线 / 轨 / 片段三级标记按片段相对偏移折算。

## 边界（如实）

只读结构与时间，不解析素材内容、不判断工程是否完整；未终止的属性、坏的有理数、坏 lane、零 timebase、非数字帧数等损坏输入
退化为 `None` 或零而不崩溃（见测试）；FX / 转场 / 合成参数不在此包。

## 依赖与测试

只依赖根包与 `core/json`；全目标。`timeline_test.mbt` 20 条同步单测（三种格式的正例与损坏输入、自动识别、JSON 序列化）。

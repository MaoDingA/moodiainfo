# spec：交付规范核对、两文件对比、目录批量清点

把 `probe` 报告里的客观事实与一份交付规范 JSON 逐项比对，每条触发的约束产出一条事实；也可把两份报告逐字段对比，或对一批文件
套同一份规范。只产出事实：不建议、不评分、不下结论、不写评语。

```moonbit
let spec = @spec.parse_spec(text)                           // Result[DeliverySpec, String]
let result = @spec.check_report(spec, report, path="a.mp4") // SpecCheckResult
println(result.to_json_string(indent=2))                    // passed = 未通过项数为 0
```

命令行入口：`--spec=<规范 JSON> <文件>...`（全部通过退出码 0，任一未通过 1）、`--compare a.mp4 b.mp4`、`--batch dir/`。
内置规范在仓库 `specs/`（5 份，`spec_version 1.0.0`），自写规范的结构由 `schema/delivery-spec.schema.json` 描述。

## 公开 API（`pkg.generated.mbti`）

| API | 说明 |
|---|---|
| `let spec_schema_version = "0.1"` | 规范 JSON 的结构版本（`spec_schema_version` 键），解析时必须一字不差 |
| `parse_spec(String) -> Result[DeliverySpec, String]` | 错误为单行中文；缺省 `scope = "all"`；> 2^53 的整数精确保留 |
| `check_report(DeliverySpec, Report, path? : String) -> SpecCheckResult` | 一个文件对一份规范 |
| `check_batch(DeliverySpec, Array[(String, Report)]) -> BatchSpecResult` | 多个文件对同一份规范；空列表 `passed = false`、`file_count 0` |
| `compare_reports(String, Report, String, Report) -> DiffReport` | 两份报告逐字段事实对比：容器、文件大小、时长、码率、六类轨条数、按同类型序号配对的全部字段、标签、章节 |
| `container_kind(Container) -> String` | 自家容器 kind 字串（与报告 JSON 的 `container.kind` 同表） |
| `struct DeliverySpec { id; name; spec_version; description?; container?; track_counts?; video?; audio?; subtitle?; timecode?; tags_required?; chapters_required? }` | 一份规范；各大块可选 |
| `struct ContainerSpec { kinds?; isobmff_brands_any?; isobmff_brands_all?; matroska_doctypes?; riff_form_types?; mpeg_ts_m2ts?; file_size?; duration_sec?; bitrate? }` | 容器约束 |
| `struct TrackCountsSpec { video?; audio?; subtitle?; data?; timecode?; chapter? }`（`IntRange`） | 各类轨数量区间 |
| `struct VideoSpec { scope; codecs?; codec_ids?; width?; height?; frame_rates?; bit_depths?; chroma_subsamplings?; interlaced?; rotations?; color_primaries?; color_transfers?; color_matrices?; color_full_range?; constant_interval?; static_hdr_required?; bitrate? }` | `scope = "all"` 检所有视频轨 / `"first"` 只检首条 |
| `struct AudioSpec { scope; codecs?; codec_ids?; channels?; sample_rates?; bit_depths?; bitrate? }` | 音频轨约束 |
| `struct SubtitleSpec { codecs?; languages_any? }` / `struct TimecodeSpec { codecs?; mxf_drop_frame?; mxf_edit_rates? }` | 字幕 / 时间码轨约束 |
| `struct IntRange { min?; max? }`（Int32）/ `struct Int64Range` / `struct RationalRange` | 区间，至少给一端，含端点 |
| `struct RuleCheck { rule_id; target; field; expected; actual?; passed }` | 一条约束的比对事实：报告里对应字段为 `None`（缺证）→ `actual` 为 `null` 且 `passed = false` |
| `struct SpecCheckResult { schema_version; spec_version; spec_id; path; passed; passed_count; failed_count; checks }` | 单文件结果；`schema_version` 为报告的 `1.0` |
| `struct BatchSpecResult { schema_version; spec_version; spec_id; passed; file_count; passed_count; failed_count; results }` | 批量结果 |
| `struct DiffReport { schema_version; left_path; right_path; identical; equal_count; diff_count; entries }` / `struct FieldDiff { path; left?; right?; identical }` | 对比结果 |
| `DeliverySpec` / `SpecCheckResult` / `BatchSpecResult` / `DiffReport::to_json()` / `to_json_string(indent~)`；`RuleCheck::to_json_string(indent~)` | JSON |

## 比对规则

- 没配置的项不检查；配置了 video / audio / subtitle / timecode 规则但文件没有该类轨 → 一条 `track_present` 未通过项，绝不空过。
- 帧率 / 时长一律精确有理数比较（交叉相乘，辗转相除不溢出）：`30000/1001` 不等于 `30/1`。
- 汇总 `passed` = 未通过项数为 0。

## 边界（如实）

只核对规范里写了的约束；不读文件本身（只看报告）、不判断主观质量。规范 JSON 的结构版本目前 `0.1`，与报告的 Schema `1.0` 是两套版本号。

## 依赖与测试

非测试态依赖根包与 `core/json`；盘上契约测试（规范库 + JSON Schema）只在 native 引入 `core/async` / `core/async/fs`。
`spec_test.mbt` 12 条（11 同步：解析正反例、零约束空规范、大整数与有理数、帧率精确、缺轨与缺证、HDR10、MXF 时间码、JSON 契约、批量、对比；
1 async：native 盘上 schema 与 5 份内置规范的往返与结构校验）。

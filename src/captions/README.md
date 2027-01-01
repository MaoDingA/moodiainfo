# captions：字幕与章节内容的只读解析

把 SRT / WebVTT / ASS / SSA 文本和 MP4 / MOV 的 `tx3g`（`mov_text`）样本解析成同一种 `CaptionDocument`：cue 的时间轴（毫秒）、
说话人 / 样式 / 区域、原文与剥掉样式控制码后的纯文本；章节来自 `Report.chapters`。只读事实：文件里没有的字段就是 `None`，不猜。

```moonbit
match @captions.parse_captions_auto(bytes) {
  Some(doc) => println(doc.to_json_string(indent=2))
  None      => println("认不出字幕格式")
}
let doc = @captions.chapters_from_report(report)   // 章节表 → CaptionDocument（无 cue）
```

## 公开 API（`pkg.generated.mbti`）

| API | 说明 |
|---|---|
| `parse_captions_auto(Bytes) -> CaptionDocument?` | 按内容嗅探：去 BOM / 前导空白后以 `WEBVTT` 开头 → WebVTT；以 `[Script Info]` 或 `[Events]` 开头（大小写无关）→ ASS / SSA；第一处 `-->` 所在行能解析成时间轴 → SRT；都不是 → `None` |
| `parse_srt(String)` / `parse_webvtt(String)` / `parse_ass(String) -> CaptionDocument` | 不对格式返回空文档（`cues` 为空） |
| `parse_tx3g_sample(Bytes, Int64, Int64) -> CaptionCue?` | 单个 `tx3g` 样本载荷 → cue；`index` 为 0，起止毫秒由调用方给（`end = start + duration`）；载荷不足 2 字节、声明长度 0 或超出载荷 → `None` |
| `tx3g_document(Array[(Bytes, Int64, Int64)]) -> CaptionDocument` | 多个样本聚合：每项（载荷, 开始毫秒, 时长毫秒），解析不了的样本跳过，`index` 从 1 起，`format = "tx3g"` |
| `tx3g_sample_boxes(Bytes) -> Array[String]` | 样本文本之后的修饰盒类型名（`styl` / `hlit` / `hclr` / `box` / `twrt` / `warp`）按出现顺序；盒头越界或长度 < 8 就停。只枚举，不应用 |
| `chapters_from_report(Report) -> CaptionDocument` | `Report.chapters` → `ChapterItem` 列表 |
| `struct CaptionCue { index; start_ms; end_ms; speaker?; style?; region?; raw_text; plain_text }` | 一条 cue；`speaker` / `style` / `region` 文件里没有就是 `None` |
| `struct CaptionDocument { format; language?; header_title?; cues; chapters }` | `format` 为 `srt` / `webvtt` / `ass` / `tx3g` 等；`empty(format)` 构造空文档 |
| `struct ChapterItem { index; start_ms; end_ms?; title; language? }` | 章节一项，`end_ms` 缺省（最后一章常见）为 `None` |
| `CaptionCue` / `CaptionDocument` / `ChapterItem::to_json()`；`CaptionDocument::to_json_string(indent~)` | JSON |

## 文本规则

- ASS / SSA：剥掉 `{…}` 覆盖码块（`\pos(…)` `\i1` `\fad(…)` 等），`\N` `\n` → 换行、`\h` → 空格，再解实体。
- WebVTT：头行之后的文字记为 `header_title`；`NOTE` / `STYLE` / `REGION` 块整块跳过；cue 可带 id 行（纯数字用作序号，否则按顺序编号）；cue settings 原串进 `style`，`region:` 的值进 `region`；取第一个 `<v 名字>` 做说话人，剥掉所有 `<…>` 并解实体。
- SRT：时间轴 `开始 --> 结束 [设置…]`，`-->` 两侧允许空白；结束后的设置在 SRT 里不解析。
- 时间轴 `MM:SS.mmm` 或 `HH:MM:SS.mmm`。

## 边界（如实）

只做文本层：不渲染、不判断字幕是否与画面对齐；`tx3g` 的修饰盒只枚举类型名、不解析样式内容；图像字幕不在此包。
`parse_srt` / `parse_webvtt` / `parse_ass` 不做格式嗅探，格式不对返回空文档而不是报错——要报错请先用 `parse_captions_auto`。

## 依赖与测试

只依赖根包、`core/encoding/utf8` 与 `core/json`；全目标。`captions_test.mbt` 29 条同步单测（四种格式、时间轴、样式剥离、tx3g 样本与聚合、章节）。

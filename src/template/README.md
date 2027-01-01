# template：自定义输出模板

把根包 `Report` 按用户给的模板渲染成文本。语法是自家定义的占位符 + 节前缀，与任何外部工具的私有规则无关。
只读事实：取不到值的字段展开为空串，视频宽高任一维 `<= 0` 时 `Width` / `Height` / `AspectRatio` 都为空串；不补默认值、不猜值。

```moonbit
let report = @moodiainfo.probe(@moodiainfo.memory_reader(bytes))
match @template.format_with_template(report, "General;%Format% %FileSize% bytes\nVideo;%Width%x%Height% @ %FrameRateRatio%") {
  Ok(text) => println(text)
  Err(e) => println(e.to_string())   // 例如 "未知字段 Foo (at offset 9)"
}
```

## 公开 API（`pkg.generated.mbti`）

| API | 说明 |
|---|---|
| `struct Template` | 编译后的只读计划；字段私有，只能由 `compile_template` 产生；派生 `Eq` 便于比较两次编译结果 |
| `struct TemplateError { message : String; offset : Int32 }` | `offset` 是模板文本里的 UTF-16 码元位置（从 0 起）；`Show` 给 `message (at offset N)` |
| `compile_template(String) -> Result[Template, TemplateError]` | 解析并预编译；零递归、线性扫描 |
| `render_template(Report, Template) -> String` | 确定性、同步纯函数 |
| `format_with_template(Report, String) -> Result[String, TemplateError]` | 编译 + 渲染 |
| `supported_fields() -> Array[String]` | 全部字段名，ASCII 字母序；`Tag:<key>` 是前缀语法，不在清单里 |

## 语法

### 节前缀

- 每行 `Section;body`。行首允许空白；`Section` 大小写无关，节名后允许空白；取
  `General` / `Video` / `Audio` / `Subtitle` / `Data` / `Timecode` / `Chapter`。
- 同一节可以写多行，各行按行序独立成段；渲染时**每一段**对该节的每条轨道各渲染一次（`Video` 节有两条视频轨就渲染两遍）。
- 模板里只要有一行带节前缀就是**多节模式**：此时没有前缀的非空行是错误（`多节模板中的行缺少节前缀`），空行忽略。
- 一行节前缀都没有 → **单行模式**：整个模板（保留换行）作为 `General` 的 body。
- 行首是 `单词;` 但单词不是七个节名之一 → 错误 `未知节名 X`（例如 `Codec; x`）。这是有意的：避免把节前缀写错却静默按 `General` 渲染。

### 占位符

- `%Field%`：字段，清单见下。字段名大小写敏感（`%format%` 是错误）。
- `%Tag:<key>%`：标签取值，`key` 原样比较，可含空白与非 ASCII（`%Tag:©nam%`）；同一键出现多次时各值按出现顺序以 `, ` 连接；没有匹配 → 空串。
- `%%`：一个 `%`。
- `%` 没有配对的 `%` → 错误 `未闭合的 %`；`%` 里的名字不在清单 → 错误 `未知字段 X`——**不静默放行**。
- 不在本节适用的字段（例如 `Video;%Channels%`）编译通过、渲染为空串：字段清单是全局的，节只决定从哪条轨道取值。

### 转义（在 body 内，行切分之后处理）

| 写法 | 得到 |
|---|---|
| `\n` | 换行 |
| `\r` | 回车 |
| `\t` | 制表 |
| `\\` | 反斜杠 |
| 其它 `\x` | 错误 `未知转义 x` |

行切分发生在转义之前：`\n` 不会被当成新的一行。

### 上限（防止畸形输入放大）

| 项 | 上限 | 超出时 |
|---|---|---|
| 模板长度 | 65536 个 UTF-16 码元 | `模板过长（上限 65536）` |
| 节数（含重复节） | 64 | `节过多（上限 64）`，偏移指向第 65 行行首 |
| 单节部件数 | 4096 | `单节部件过多（上限 4096）` |
| 占位符名长度 | 64 | `占位符内容过长` |

### 可选条件块

没有做。一个"字段有值才输出这段"的语法会引入配对、嵌套与转义的新边界；在拿到真实需求与足够测试之前，宁可不给。
需要条件输出时，调用方可以先用 `Report` 自己判断再选模板。

## 字段清单（`supported_fields()`，ASCII 字母序）

值一律是**纯值不带单位**：`FileSize` 是字节数、`BitRate` / `OverallBitRate` 是 bit/s、`Width` / `Height` 是像素、`SampleRate` 是 Hz。

| 节 | 字段 → 值的形式 |
|---|---|
| General | `Format`（容器名）/ `Profile` / `FileSize` / `Duration`（`HH:MM:SS.mmm`）/ `DurationMs` / `OverallBitRate` / `Streamable`（`true` / `false`）/ `Created` / `Modified`（ISO 8601 UTC）/ `TrackCount`；标签用 `%Tag:<key>%` |
| Video | `ID` `Codec` `CodecID` `Title` `Language` `BitRate` `Duration` `DurationMs`；`Width` `Height` `AspectRatio`（约分的 `w:h`）；`FrameRate`（精确有理数的十进制：分母只含 2、5 时精确，否则 6 位四舍五入，`30000/1001` → `29.97003`；换算溢出 Int64 时为空串）/ `FrameRateRatio`（`30000/1001`）；`BitDepth` `ChromaSubsampling`（`4:2:0`）`ScanType`（`Interlaced` / `Progressive`）；`ColorPrimaries` `Transfer` `Matrix` `ColorSpace`（ITU-T H.273 整数原值，`ColorSpace` 是 `Matrix` 的别名）/ `ColorRange`（`Full` / `Limited`）；`FrameCount`（解码样本数）/ `ConstantFrameRate`（解码间隔是否固定，不宣称 CFR / VFR）；`Rotation` `Profile` `Level` `Tier` `MaxCLL` `MaxFALL` |
| Audio | `ID` `Codec` `CodecID` `Title` `Language` `Channels` `SampleRate` `BitDepth` `Samples`（每声道采样数）`BitRate` `Duration` `DurationMs` |
| Subtitle | `ID` `Kind`（`subtitle`）`Codec` `CodecID` `Title` `Language` `BitRate` `Duration` `DurationMs` |
| Data | 同 Subtitle（`Kind` 为 `data` 或 `chapter`，另有 `Handler`）；`ChapterTrack` 轨道也归本节 |
| Timecode | `ID` `Codec` `CodecID` `StartTimecode`（`HH:MM:SS:FF`，丢帧标志 → `;`）`TimecodeDropFrame`（`true` / `false`）`StartFrame` `Timescale` `FrameDuration` `FrameCount` `Title` `Language` `BitRate` `Duration` `DurationMs` |

### schema 1.1–1.4 新增字段（纯值，`None` → 空串）
| 节 | 字段 |
|---|---|
| General | `ContainerVersion`（原值）/ `HeaderSize` `DataSize` `FooterSize` `StreamSize`（字节数）/ `BitrateMode`（`cbr` / `vbr` 原值） |
| Video | `RefFrames` / `MatrixDefault`（`true` / `false`）/ `Default`（`true` / `false`）/ `AlternateGroup` / `StreamSize`（字节数）/ `Cabac`（`true` / `false`）/ `Forced`（`true` / `false`）/ `BitrateMode` / `Mpeg2GopTimecode`（`HH:MM:SS:FF` 原值）/ `Mpeg2FirstGopClosed`（`true` / `false`） |
| Audio | `Default` / `AlternateGroup` / `StreamSize` / `BitrateMode`；`Ac3Acmod` `Ac3Bsid`（整数原值）、`Ac3Lfeon`（布尔）；`MpegAudioVersion`（1 / 2 / 25）、`MpegAudioLayer`；`AacProfile` `AacObjectType`；`SamplesPerFrame`；`BlockAlign`（字节）；`Sbr`（布尔）；`Encoder`（原值） |

同名键（`StreamSize` / `Default` / `AlternateGroup` / `BitrateMode`）按所在节取对应层级的事实；`supported_fields()` 去重后新增 25 个名字。

| Chapter（`Report.chapters`） | `Index` `Title` `Start` `StartMs` `End` `EndMs` |

**不提供的名字**：`ChannelLayout`——根包只有声道数，没有声道布局事实，不猜（`%ChannelLayout%` 在编译期报未知字段）。`MIME`、文件路径同理。

## 缺失规则

- 任何字段取不到值 → 空串 `""`（不是 `0`、不是 `N/A`、不是 `None`）。
- `Width` / `Height` / `AspectRatio`：视频宽高任一维 `<= 0`（根包用 0 表示未读到）时三者都为空串。
- 节没有对应的轨道 / 章节 → 该段不输出（不是空行）。
- `StartTimecode` 只在 `tmcd` 轨的起始帧、时间基、帧时长都读到时有值；丢帧只改分隔符，不做跳帧编号换算。

## 渲染结构

每一段按其节对每条轨道 / 章节 / 文件各渲染一次，各次结果按模板行序以 `\n` 连接，**末尾不加换行**。同一份 `Report` 与模板渲染两次逐字节相同。

## 扩展字段

在 `fields.mbt` 对应节的 `tf_*_value` 里加一个 `match` 分支，并把名字加进 `supported_fields()`（保持字母序）；编译器据此自动接受新字段，测试会检查清单里每个名字都能编译。

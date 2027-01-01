# i18n：中英文报告文本

把根包 `Report` 渲染成英文 / 简体中文的纯文本报告，并提供字段标签对照表。只读事实：读不到的字段整行省略，
视频宽高任一维 `<= 0` 时两维与宽高比都不写，不补默认值、不猜值。

```moonbit
let report = @moodiainfo.probe(@moodiainfo.memory_reader(bytes))
let zh = @i18n.render_text_localized(report, @i18n.parse_locale("zh-CN").unwrap())
```

## 公开 API（`pkg.generated.mbti`）

| API | 说明 |
|---|---|
| `enum Locale { En; Zh }` | 英文 / 简体中文 |
| `enum Section { General; Video; Audio; Subtitle; Data; Timecode; Chapter }` | 文件级 + 六类轨道 / 章节列表 |
| `parse_locale(String) -> Locale?` | 大小写无关、`-` / `_` 视同；认 `en` / `en-US` / `en-GB` / `english`，`zh` / `zh-CN` / `zh-Hans` / `zh-Hans-CN` / `chinese`；繁体 `zh-Hant` / `zh-TW` 与其它 → `None` |
| `locale_code(Locale) -> String` | `"en"` / `"zh"` |
| `section_label(Locale, Section) -> String` | 节标题 |
| `field_label(Locale, String) -> String?` | 字段键 → 标签；未知键 → `None` |
| `supported_field_keys() -> Array[String]` | 全部字段键（固定序） |
| `render_text_localized(Report, Locale) -> String` | 纯文本报告 |

## 支持的语言

| `Locale` | 代码 | 节标题 |
|---|---|---|
| `En` | `en` | General / Video / Audio / Subtitle / Data / Timecode / Chapter / Tags |
| `Zh` | `zh` | 常规 / 视频 / 音频 / 字幕 / 数据 / 时间码 / 章节 / 标签 |

## 字段键清单与术语口径

键是 ASCII 标识符，两套标签一一对应（`field_label` 对每个键要么两种语言都有、要么都没有）。术语口径：

- 编码 → `Codec` / 编解码器；容器 → `Format` / 格式；容器档位 → `Profile` / 档位；编码档位在视频节同样用 `Profile`。
- 帧率 `FrameRate` 是精确有理数的十进制写法（分母只含 2、5 时精确，否则 6 位四舍五入，如 `29.97003`），`FrameRateRatio` 给分数写法（`30000/1001`）；两者都不把 30000/1001 糊成 29.97；换算溢出 Int64 时整行省略。
- 时长 `Duration` 是 `HH:MM:SS.mmm`（四舍五入到毫秒），`DurationMs` 是整数毫秒。
- 色彩 `ColorPrimaries` / `Transfer` / `Matrix` 是 ITU-T H.273 整数原值；`ColorSpace` 是 `Matrix` 的别名；`ColorRange` 为 `Full` / `Limited`（全范围 / 有限范围）。
- `ScanType`：隔行 / 逐行（Interlaced / Progressive）；`ConstantFrameRate` 是"解码间隔是否固定"的事实，不宣称 CFR / VFR。
- `AspectRatio` 是按最大公约数约分的 `w:h`（`16:9`）。
- 根包没有声道布局、没有 MIME 类型、没有文件路径：不提供这些键，不猜。

| 节 | 字段键（按渲染顺序） |
|---|---|
| General | `Format` `Profile` `FileSize` `Duration` `DurationMs` `OverallBitRate` `Streamable` `Created` `Modified` `TrackCount` |
| Video | `ID` `Codec` `CodecID` `Title` `Language` `Width` `Height` `AspectRatio` `FrameRate` `FrameRateRatio` `ScanType` `BitDepth` `ChromaSubsampling` `ColorPrimaries` `Transfer` `Matrix` `ColorRange` `Profile` `Level` `Tier` `MaxCLL` `MaxFALL` `FrameCount` `ConstantFrameRate` `Rotation` `BitRate` `Duration` `DurationMs` |
| Audio | `ID` `Codec` `CodecID` `Title` `Language` `Channels` `SampleRate` `BitDepth` `Samples` `BitRate` `Duration` `DurationMs` |
| Subtitle | `ID` `Kind` `Codec` `CodecID` `Title` `Language` `Handler` `BitRate` `Duration` `DurationMs` |
| Data | 同 Subtitle（`ChapterTrack` 轨道也归这里，`Kind` 记 `chapter`） |
| Timecode | `ID` `Codec` `CodecID` `StartTimecode` `TimecodeDropFrame` `StartFrame` `Timescale` `FrameDuration` `FrameCount` `Title` `Language` `BitRate` `Duration` `DurationMs` |

### schema 1.1–1.4 新增字段键（纯加法；`None` → 整行省略）
| 节 | 字段键 |
|---|---|
| General | `ContainerVersion` `HeaderSize` `DataSize` `FooterSize` `StreamSize`（字节数带单位）`BitrateMode`（原值） |
| Video | `RefFrames` `MatrixDefault` `Default` `AlternateGroup` `StreamSize`（字节数带单位）`Cabac` `Forced` `BitrateMode` `Mpeg2GopTimecode` `Mpeg2FirstGopClosed` |
| Audio | `Default` `AlternateGroup` `StreamSize`（字节数带单位）`BitrateMode` `Ac3Acmod` `Ac3Lfeon` `Ac3Bsid` `MpegAudioVersion` `MpegAudioLayer` `AacProfile` `AacObjectType` `SamplesPerFrame` `BlockAlign`（字节数带单位）`Sbr` `Encoder` |

英文标签：Container version / Header size / Data size / Footer size / Stream size / Bitrate mode / Reference frames / Default quantizer matrix / Default track / Alternate group / CABAC / Forced / First GOP timecode / First GOP closed / AC-3 acmod / AC-3 lfeon / AC-3 bsid / MPEG audio version / MPEG audio layer / AAC profile / AAC object type / Samples per frame / Block alignment / SBR / Encoder；
中文标签：容器版本 / 文件头大小 / 数据大小 / 尾部大小 / 结构字节数 / 码率模式 / 参考帧数 / 缺省量化矩阵 / 默认轨 / 备用组 / CABAC / 强制标志 / 首个 GOP 时间码 / 首个 GOP 闭合 / AC-3 声道模式码 / AC-3 低频效应 / AC-3 流标识 / MPEG 音频版本 / MPEG 音频层 / AAC 档位 / AAC 对象类型 / 每帧采样数 / 块对齐 / SBR / 编码器。同名键在不同节只有一个标签。测试 `i18n_newfields_test.mbt` 直接构造 `Report` 只核「Report → 文本」。

| Chapter（`Report.chapters`） | `Index` `Title` `Start` `StartMs` `End` `EndMs` |
| Tags | 不走字段键：键原样、值原样，每行一个 |

## 缺失省略规则

- 任一字段取不到值 → 该行整个不出现（不是空标签、不是 `0`、不是 `N/A`）；时长 / 帧率的换算溢出 Int64 同样视为取不到值。
- `Width` / `Height` / `AspectRatio`：视频宽高任一维 `<= 0`（根包用 0 表示未读到）时三者都不写。
- 没有轨道 / 章节 / 标签的节连标题都不出现。
- 时间码的 `StartTimecode` 只在 `tmcd` 轨的起始帧、时间基、帧时长都读到时给出；丢帧标志只改分隔符为 `;`，不做跳帧编号换算。
- 章节的 `End` 缺省（最后一章常见）时省略。

## 输出结构（确定性）

```
General
  Format: MP4
  ...
Video #1
  ID: 1
  ...
Audio #1
  ...
Timecode #1
  ...
Data #1
  ...
Chapter #1
  ...
Tags
  ©nam: Title
```

节标题顶格，字段行两空格缩进 `标签: 值`；同类轨道按出现顺序编号 `#N`（章节轨道与数据轨共用数据节的编号）。同一份 `Report`、同一语言渲染两次逐字节相同。

## 扩展新语言

1. 在 `Locale` 加变体、`locale_code` / `parse_locale` / `section_label` 各加一行；
2. 在 `field_label` 的对应语言 `match` 里为**每个**现有键补标签（测试会检查两种语言键集合一致、标签无重复）；
3. 单位文本在 `values.mbt` 的 `tr_unit_*` 里按语言分支；
4. `render_text_localized` 不需要改。

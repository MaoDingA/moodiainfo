# standards：六种外部标准 XML 输出

把根包 `Report`（容器、文件级事实、六类轨道、章节、标签）映射成六种外部标准的 XML。只产出文件里读出来的技术事实：
读不到的字段整个元素省略，不补默认值、不推断、不打分、不写建议。

```moonbit
let report = @moodiainfo.probe(@moodiainfo.memory_reader(bytes))   // Report 由 probe 产生
let xml = @standards.render_standard(report, @standards.Pbcore)    // 或 parse_standard_format("pbcore")
```

公开 API（见 `pkg.generated.mbti`）：`StandardFormat`（六值枚举）、`parse_standard_format`、`standard_name`、
`render_standard` 与六个直接入口 `render_pbcore` / `render_ebucore` / `render_fims` / `render_niso_mix` / `render_revtmd` / `render_mpeg7`。

## 共同规则

- XML 写入器（`xml_writer.mbt`）：规范声明 `<?xml version="1.0" encoding="UTF-8"?>`；两空格缩进；属性按传入顺序写；
  文本转义 `& < >`，属性值再转义 `" '`；剔除 XML 1.0 `Char` 生产式之外的码点（控制字符、孤立代理、U+FFFE / U+FFFF），
  其中 0x7F–0x9F 按 XML 1.0 是合法字符予以保留；元素 / 属性名只接受 `A-Z a-z 0-9 - . _` 与一个命名空间前缀，非法名字不写。
  没有递归；同一份 `Report` 渲染两次逐字节相同。
- 时间：秒一律是 `Rational`。需要小数的字段在分母只含 2、5 时给精确有限小数，否则四舍五入（PBCore / EBUCore / FIMS / reVTMD 用分数
  `num/den`；MPEG-7 的 `rate` 与 `MediaDuration` 是小数类型，取 6 位）；`xs:duration` 取到纳秒精度。
  时钟文本 `HH:MM:SS.mmm` 四舍五入到毫秒。Unix 秒 → ISO 8601 用整数算法（无时区、无闰秒）。
- `created` / `modified`（Unix 秒）只在文件写了时输出；容器名用 `Container.label()`（如 `MP4` / `QuickTime` / `WAV`），
  容器档位用 `Report.profile`（如 `Base Media`），都是根包读出的事实。
- 视频轨尺寸：`VideoTrack.width` / `height` 是非可选 `Int32`，**0 表示没读到**；只有两者都大于 0 才写 `FrameSize` / `width` / `height` /
  `imageWidth` / `imageHeight` / `Frame` 的宽高属性，否则整个元素（MIX 的 `BasicImageInformation` 节、reVTMD 的 `dimensions` 节）省略。
- 时间码：`tmcd` 轨按 `timescale / frame_duration` 取标称帧率拆成 `HH:MM:SS:FF`，丢帧标志只改分隔符为 `;`，**未做丢帧编号的跳帧换算**。
- 标签（`Report.tags`）按原键原值输出；键含 `©` 等非 ASCII 字节原样写。

## 字段口径的核对程度（诚实说明）

本环境无法在线取得各标准的 XSD（pbcore.org / w3.org / loc.gov 的 schema 地址均 404），实现依据的是各标准公开发布的
元素结构知识。**下列"把握较低"的字段在使用前应对照 XSD 原文复核**；把握较高的核心骨架（根元素、命名空间、主要容器元素）
可信度高。每个标准只实现本库有事实可填的子集。

| 标准 | 文件 | 命名空间 / 版本 | 实现的子集 | 未覆盖（需人工输入或本库无事实） | 把握较低、建议复核 |
|---|---|---|---|---|---|
| PBCore 2.1 | `pbcore.mbt` | `http://www.pbcore.org/PBCore#`，`version="2.1"` | `pbcoreDescriptionDocument` → `pbcoreInstantiation`（`instantiationDate` / `instantiationMediaType` / `instantiationFileSize` / `instantiationDuration` / `instantiationDataRate` / `instantiationTracks` / `instantiationAnnotation`）→ 每轨一个 `instantiationEssenceTrack`（`essenceTrackType` / `Encoding` / `FrameRate` / `SampleRate` / `BitDepth` / `FrameSize` / `AspectRatio` / `DataRate` / `Duration` / `Language` / `Annotation`） | `pbcoreAsset`（标题、描述、贡献者、权限等编目节）；`instantiationIdentifier` / `Location`（本库无路径 / URL 事实）；`instantiationStandard`（广播制式，非容器名）；`essenceTrackStandard` | `xsi:schemaLocation` 的 XSD 地址；`essenceTrackType` 受控词表对字幕 / 时间码轨的取值（本库：视频 `Video`、音频 `Audio`、字幕 / 章节 `Text`、数据 / 时间码 `Data` 并以 `essenceTrackAnnotation annotationType="source track kind"` 记原种类） |
| EBUCore 1.10 | `ebucore.mbt` | `urn:ebu:metadata-schema:ebuCore`，`schema="EBUCore 1.10 (EBU Tech 3293)"`，`version="1.10"` | `ebuCoreMain` → `coreMetadata` → `format`（`formatName` / `formatType="container"`）→ `duration`（`normalPlayTime` + `editUnitNumber` / `editUnitBase`）、`fileInfo`（`tracks` / `fileSize` / 技术属性）、每视频轨 `videoFormat`（`videoEncoding` / `width` / `height` / `aspectRatio` / 技术属性）、每音频轨 `audioFormat`（`audioEncoding` / `channels` / `samplingRate` / 技术属性）、其它轨 `dataFormat` | 编目节（`title` / `identifier` / `contributor` / `rights` …）；`mimeType`（本库不猜 MIME）；`locator` | `schema` 属性的文字格式；`aspectRatio` 的属性形式；`technicalAttributeRational` 的 `factorNumerator` / `factorDenominator` 属性名（本库同时给属性与 `num/den` 文本） |
| FIMS 1.3 | `fims.mbt` | `bms = http://base.fims.tv`，`desc = http://description.fims.tv` | `bms:bmContent` → `bms:bmContentFormats` → `desc:bmContentFormat`（`desc:containerFormat` / `desc:fileFormat`（`formatId` 引用 + `desc:fileSize`）/ 每视频轨 `desc:videoFormat`（`width` / `height` / `aspectRatio`）/ 每音频轨 `desc:audioFormat`（`audioChannelCount` / `audioSampleRate`）/ 其它轨 `desc:dataFormat` / `bms:duration` / `bms:totalBitRate` / `bms:bmTechnicalAttribute*`） | `bmEssenceLocators`（需 essence 定位）；编目 / 权限 / 调度节 | `desc:fileSize` 的归属（放在 `fileFormat` 内）；`videoFormatRef` 等引用属性的多值写法（本库空格分隔）；`bms:duration` / `bms:totalBitRate` 是否直接挂在 `bmContentFormat` |
| NISO Z39.87 / MIX 2.0 | `niso.mbt` | `http://www.loc.gov/mix/v20`（前缀 `mix`） | `mix` → `BasicDigitalObjectInformation`（`fileSize` / `FormatDesignation/formatName` / `formatVersion` / `otherInformation`）、首条视频轨 → `BasicImageInformation/BasicImageCharacteristics`（`imageWidth` / `imageHeight`）、`ImageCaptureMetadata/ChangeHistory`（`DateTimeCreated` / `DateTimeProcessed`）、`ImageAssessmentMetadata`（`ImageColorEncoding/BitsPerSample/bitsPerSampleValue` / `ImageCompression/compressionScheme`） | `PhotometricInterpretation` / `colorSpace`（受控词表，ITU-T H.273 整数不是其值）；色彩原色 / 传递 / 矩阵 / 范围（MIX 2.0 XSD 的 `ImageColorEncoding` 下只有 CIE `PrimaryChromaticities` 等采集量，没有承载 H.273 码或名的元素，**有意不写**）；`SpatialMetrics`（像素采样频率，非帧率）；`ChangeHistory/DateTimeCreated` 以外的采集设备信息；`ObjectIdentifier` | `otherInformation` 的 `otherInformationType` 属性；`BitsPerSample` 置于 `ImageColorEncoding` 下的路径；`compressionScheme` 的 `compressionLocal` 属性 |
| reVTMD 0.1 | `revtmd.mbt` | `http://nysa.nyu.edu/revtmd`，`version="0.1"` | `revtmd` → `video` → `object`（`format` / `fileSize` / `duration` / `bitRate` / 首条视频轨 `dimensions` / `codec` / `duration` / `frame`（`rate` / `count`）/ `color`（H.273 原值 `primaries` / `transfer` / `matrix` / `fullRange` + 规范简称 `primariesName` / `transferName` / `matrixName` / `range`；`color` 与 `*Name` 都是本库扩展节点，reVTMD 0.1 字典本身没有色彩项）/ `audio/track`（每音频轨）/ `otherTracks/track`（字幕 / 数据 / 时间码 / 章节，`kind` 属性）/ `chapter` / `tag`） | reVTMD 字典里需要人工测量的项（亮度 / 色度电平、块噪声等评估字段） | reVTMD 的 XML 绑定公开样例很少，**元素层级（尤其 `object` 下各子节与 `track` 的位置）应对照其发布样例再核** |
| MPEG-7 | `mpeg7.mbt` | `urn:mpeg:mpeg7:schema:2004` | `Mpeg7` → `Description` → `MultimediaContent`（`AudioVisualType` / `VideoType` / `AudioType`）→ `MediaInformation/MediaProfile/MediaFormat`（`FileSize` / `BitRate` / `VisualCoding/Frame`（`width` / `height` / `rate` / `aspectRatio`）/ `AudioCoding`（`AudioChannels` / `Sample`（`sampleRate` / `bitsPerSample`）））与 `MediaTime/MediaDuration`（`unit="seconds"`） | 全部语义描述符（文本注记、分割、事件、语义）；`MediaFormat/Content` / `FileFormat`（需受控词表 href）；`ColorDomain`（受控词表，不是 H.273 名）。色彩四元组以 XML 注释节点记在 `MediaFormat` 内：`<!-- color primaries: bt2020 (H.273 9); color transfer: smpte2084 (H.273 16); color matrix: bt2020nc (H.273 9); color range: limited -->`（表外码写 `code N (H.273)`） | `BitRate` 是否为 `MediaFormat` 直接子元素；`AudioCoding/Sample` 的属性名；`MediaDuration` 的 `unit` 取值；多轨时各出一个 `MediaProfile` 的组织方式 |

### 映射选择说明

- 色彩四元组（原色 / 传递 / 矩阵 / 范围）：既有的 H.273 整数条目保留；另按 ITU-T H.273 表 2 / 3 / 4 给规范简称（与 ffprobe 的 `color_primaries` / `color_transfer` / `color_space` 同名：`bt2020` / `smpte2084` / `bt2020nc` / `arib-std-b67` …；2 = unspecified 与表外码不起名；范围为 `full` / `limited`）。承载位置：
  - PBCore 2.1：XSD（`pbcore-2.1.xsd`）**没有** `essenceTrackColorSpace` 一类元素，名称走 `essenceTrackAnnotation annotationType="color primaries|color transfer|color matrix|color range"`；
  - EBUCore 1.10：`technicalAttributeString typeLabel="color …"`（`videoFormat/colorimetry` 的取值把握不足，未用）；
  - FIMS 1.3：`bms:bmTechnicalAttributeString typeLabel="color …"`；
  - reVTMD 0.1：`color/primariesName` 等扩展子元素；
  - MPEG-7：`MediaFormat` 内的注释节点；
  - NISO-MIX 2.0：不写（见上表）。
  无 `color` 事实时六种标准都不出现任何色彩条目（无空标签、无占位值）。
- PBCore / EBUCore / FIMS：PBCore 没有 "channels" / 色度 / H.273 色彩 / 时间码元素，这些量走 `essenceTrackAnnotation`；
  EBUCore 与 FIMS 走各自标准的 `technicalAttribute*` / `bmTechnicalAttribute*` 扩展点，`typeLabel` 说明是什么，值是原值。
  这些扩展点是三个标准自带机制，不是本库发明的元素。
- 任务描述里的 PBCore 名字（`formatPhysical` / `formatStandard` / `formatFileSize` / `formatDuration` / `formatDataRate` / `formatTracks`）
  在 PBCore 2.1 XSD 中实际叫 `instantiationPhysical` / `instantiationStandard` / `instantiationFileSize` / `instantiationDuration` /
  `instantiationDataRate` / `instantiationTracks`，`essenceTrack` 实际为 `instantiationEssenceTrack`；本包按标准原名实现。
- MIX 只取第一条视频轨（它描述的是一张图像 / 一帧）；MPEG-7 第一条 `MediaProfile` 承载文件级事实与首视频 / 首音频轨，
  其余视频 / 音频轨各出一个只含对应编码块的 `MediaProfile`。
- 字幕 / 数据 / 时间码 / 章节轨：PBCore 归 `essenceTrackType` 的 `Text` / `Data`，EBUCore 归 `dataFormat`（`formatName` 记原种类），
  FIMS 归 `desc:dataFormat`（`dataFormatName`），reVTMD 归 `otherTracks/track kind="…"`；MIX 与 MPEG-7 没有对应元素，不输出。
- MPEG-7 的 `MediaFormat` 没有承载标签的元素，`Report.tags` 在 MPEG-7 输出中整体不写（其它五个标准都写）。
- schema 1.2 / 1.3 的可选事实（容器版本、文件头 / 数据 / 尾部 / 结构字节数、码率模式；轨的流字节数、默认 / 强制标志、备用组、
  参考帧数、缺省量化矩阵、CABAC；音频的 AC-3 acmod / lfeon / bsid、MPEG 音频版本与层、AAC profile / 对象类型、SBR、每帧采样数、块对齐、编码器）：
  共用一套 `typeLabel` 文案（`common.mbt` 的 `std_nf_*`），`None` 不进表、整个元素省略。
  - PBCore 2.1：`essenceTrackAnnotation annotationType="<标签>"`（容器级事实写在 `pbcoreInstantiation` 下）；
  - EBUCore 1.10：`technicalAttributeString / Integer / Boolean typeLabel="<标签>"`；FIMS 1.3：`bms:bmTechnicalAttribute*`；
  - reVTMD 0.1：每个标签对应一个同名子元素（`version` / `headerSize` / `streamSize` / `bitrateMode` / `cabac` / `refFrames` / `encoder` …）；
  - NISO-MIX 2.0：`mix:formatVersion` **只**写 1.3 的 `container_version`（此前误把 `profile`（如 "Base Media" / "OP1a"）写进该元素，已修正：
    profile 是档位不是版本；没有容器版本时整个元素省略）；尺寸与码率模式走 `mix:otherInformation otherInformationType="<标签>"`。
    MIX 没有音频 / 字幕轨元素，这些轨级事实不进 MIX；
  - MPEG-7：没有承载这些量的标准元素，`MediaFormat` 不加自定义属性，整体不写（诚实留空）。
  测试：`standards_newfacts_test.mbt`（纯同步，四目标）直接构造富 / 最小 `Report` 核六标准的新元素落位、全空省略与确定性。

## 测试

- `standards_sync_test.mbt`（纯同步，四目标含 wasm-gc 都跑）：严格良构性校验器自检；`parse_standard_format` / `standard_name` 边界。
- `standards_wbtest.mbt`（纯同步）：XML 写入器的转义、控制字符剔除、非法名字、缩进与属性顺序；有理数十进制、`xs:duration`、
  时钟文本、ISO 8601（含闰日）、宽高比。
- `standards_newfacts_test.mbt`（纯同步，四目标含 wasm-gc）：只测「Report → XML」这一步，`Report` 直接构造（富报告：1.2 / 1.3 字段全部有值；
  最小报告：全部 `None`），核六标准的新元素落位、`None` 整元素省略、NISO-MIX `formatVersion` 读容器版本而非 profile、两次渲染逐字节相同。
- `standards_test.mbt`（`async test`，调用 `probe`）：所有 `Report` 都由纯内存合成的 ISO BMFF（H.264 + colr + AAC-LC + tmcd + ilst 标签）、
  WAV PCM 24-bit、空文件、未知容器经 `probe(memory_reader)` 产出，不手写任何 `Report` / `Track` 字面量。
  每个标准核：声明 / 根元素 / 命名空间、良构性、关键技术字段真实落位、缺失字段省略（如 AAC-LC 无位深、avc1 无 avcC 时无色度）、
  `& < > " '` 转义、重复渲染逐字节一致、直接入口与分派一致、空 / 未知容器只出诚实最小文档；
  色彩四元组：合成 HDR10（9 / 16 / 9 / limited）与 HLG（9 / 18 / 9）样本上六种标准的整数条目保留 + 规范简称落位
  （`bt2020` / `smpte2084` / `bt2020nc` / `arib-std-b67` / `limited`），无 `colr` 的样本六种标准都不出现任何色彩条目，
  表外码（200）只保留整数条目。

## 根包行为决定的夹具细节（写测试时要知道）

- ISO BMFF 的 `ilst` 条目是 Apple `data` 子盒格式（`data` 盒：type 1 = UTF-8、4 字节 locale、载荷）；QuickTime 文本格式只用于直接挂在 `udta` 下的标签。
- 标签值含控制字符时根包整条不报，所以黑盒只测 `& < > " '`；控制字符剔除在白盒测试里直接测写入器。
- `avc1` 条目没有 `avcC` 时根包不给色度采样；AAC-LC 的 ASC 不带位深；这些都是诚实结果，测试据此断言"不出现"。

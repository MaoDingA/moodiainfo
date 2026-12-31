# dir：目录类格式的识别与元数据摘要

把一个目录的相对路径列表识别成 BDMV / DVD-Video / Panasonic P2 / Sony XDCAM 四类目录结构，并对其中规范明确、偏移确定的
元数据文件（`index.bdmv` / `*.mpls` / `*.clpi` / `VIDEO_TS.IFO` / P2 剪辑 XML / XDCAM `MEDIAPRO.XML`）做只读头部解析。
纯内存同步函数、不访问文件系统、不解码任何音视频：路径由调用方给，字节由调用方读好传进来；取不到的事实留 `None`，不猜、不编造。
每处偏移都受检、每个扫描都有上限，截断 / 坏魔数 / 非法 UTF-8 / 超限都如实返回。

```moonbit
let detect = @dir.detect_package(paths)                       // 只要路径列表
let summary = @dir.summarize_package(paths, files)            // files = [(路径, 字节)]，只对元数据条目取字节
let text = @dir.package_to_text(summary)                      // 一行一项
let json = @dir.package_to_json_string(summary, indent=2)     // 自家 schema_version 1.0
```

## 公开 API（`pkg.generated.mbti`）

| API | 说明 |
|---|---|
| `let dir_schema_version : String` | `"1.0"` |
| `enum DirKind { Bdmv; DvdVideo; P2; Xdcam; Unknown }` | 目录类格式 |
| `enum DirConfidence { Confirmed; Candidate }` | 必需标志齐全 / 只凑齐部分标志 |
| `struct DirMarker { path : String; role : String }` | 命中的标志文件（归一化路径 + 角色） |
| `struct DirDetect { kind; root; confidence; markers; markers_total; rejected_paths; rejected_total }` | 识别结果 |
| `normalize_path(String) -> String?` | `\` → `/`、丢弃空段与 `.`；绝对路径 / 盘符 / `..` / 超长 / 段数超限 → `None` |
| `detect_package(Array[String]) -> DirDetect` | 四类各自尝试；Confirmed 优先于 Candidate，同置信度按 BDMV → DVD → P2 → XDCAM 取先到者 |
| `struct BdmvHeader { format; version; section_length?; indexes_length?; play_item_count?; mark_count? }` | INDX / MPLS / CLPI 头 |
| `parse_bdmv_header(Bytes) -> BdmvHeader?` | 按 4 字节魔数分派；版本须为 4 位 ASCII 数字 |
| `struct DvdIfoHeader { format; version?; title_set_count? }` | VMG / VTS IFO 头 |
| `parse_dvd_ifo_header(Bytes) -> DvdIfoHeader?` | 魔数 `DVDVIDEO-VMG` / `DVDVIDEO-VTS`（12 字节） |
| `struct XmlLimits { max_bytes : Int32; max_depth : Int32; max_nodes : Int32 }` | XML 扫描上限；默认 1 MiB / 64 / 10000 |
| `struct XmlElement { name; attrs; text; depth }`、`struct XmlSummary { elements; truncated; stop_reason }` | 有界 XML 扫描结果 |
| `parse_xml(Bytes, limits~) -> XmlSummary?` | 严格 UTF-8；非法 / 空 / 超 16 MiB 硬上限 → `None`；其它按停因返回 |
| `xml_first_text`、`xml_first_attr`、`xml_first_child_text` | 从摘要里按名字取直接文本 / 属性 / 第一个有文本的子元素 |
| `struct ClipSummary { clip_name?; duration?; frame_rate?; edit_unit?; video?; audio?; xml_truncated; xml_stop_reason? }` | P2 剪辑 XML 摘要 |
| `summarize_p2_clip(Bytes, limits~) -> ClipSummary?` | 只提实际存在的标签 |
| `struct MaterialEntry { index; path?; kind? }` | XDCAM `MEDIAPRO.XML` 的一个条目 |
| `summarize_xdcam_mediapro(Bytes, container~="Material", limits~) -> Array[MaterialEntry]?` | 条目的 `Path` / `Type` 子元素；容器元素一个都没有 → `None` |
| `struct PackageSummary { schema_version; kind; root; confidence; markers; markers_total; rejected_paths; rejected_total; bdmv_headers; ifo_headers; clip; materials; skipped }` | 识别 + 已解析的头 |
| `summarize_package(Array[String], Array[(String, Bytes)]) -> PackageSummary` | 只对元数据角色取字节；没给 / 为空 / 解析不认 → `skipped` |
| `package_to_text(PackageSummary) -> String`、`package_to_json(PackageSummary) -> Json`、`package_to_json_string(PackageSummary, indent~=2) -> String` | 渲染 |

## 支持范围（首版，如实）

| 格式 | 识别的标志文件（Confirmed 所需加粗） | 只读解析的字段 |
|---|---|---|
| BDMV | **`BDMV/index.bdmv`**、`BDMV/MovieObject.bdmv`、`BDMV/PLAYLIST/*.mpls`、`BDMV/CLIPINF/*.clpi`、`BDMV/STREAM/*.m2ts` | `index.bdmv`：`INDX` + 版本、AppInfoBDMV length（@8）、length 恰为 32 时的 Indexes length（@16）；`*.mpls`：`MPLS` + 版本、PlayList length（@8）、PlayItem 数（u16 @14）、PlayListMark 数（段起点 = 8 + PlayList length，整段在文件内才读）；`*.clpi`：`HDMV` + 版本、ClipInfo length（@8） |
| DVD-Video | **`VIDEO_TS/VIDEO_TS.IFO`**、`VIDEO_TS/VIDEO_TS.VOB`、`VIDEO_TS/VTS_XX_0.IFO`、`VIDEO_TS/VTS_XX_[0-9].VOB`（XX 01–99） | IFO：`DVDVIDEO-VMG` / `DVDVIDEO-VTS`、BCD 版本（@0x20，如 `1.0`）、VMG 的标题集数（u16 @0x3E，长度 ≥ 0x40 才读） |
| Panasonic P2 | **`CONTENTS/CLIP/*.XML` 与 `CONTENTS/VIDEO/*.MXF` 或 `CONTENTS/AUDIO/*.MXF`** | 第一份剪辑 XML：`ClipName` / `Duration` / `FrameRate` / `EditUnit` 的直接文本，`Video` / `Audio` 的第一个有文本的子元素 |
| Sony XDCAM | **`MEDIAPRO.XML`（列表根、`XDROOT/` 下或 `General/Sony/PRO/` 下）**、`Clip/*.XML` | `MEDIAPRO.XML`：每个 `Material` 条目的 `Path` / `Type` 子元素文本 |

**未覆盖**（不吹全支持）：DVD-VR（`DVD_RTAV`）、AVCHD / XDCAM EX 的 `BDMV` 变体、SxS / XQD 卡目录、RED `.RDM` / `.R3D`、ARRI `A001`、Canon XF / C300、GoPro、Blackmagic、ProRes 目录、ISO 镜像本身；BDMV 的 `MovieObject.bdmv` / 背景图 / `META/`、DVD 的 `.BUP` / `.VOB` 内部、P2 的 `CONTENT.XML` / `LASTINDEX` / 代理与缩略图、XDCAM 的 `Clip/*.MXF` 本质都不读。XML 标签名按公开文档口径，未经真片核对——缺的标签留 `None`，不按结构推断。

## 路径与安全规则

- 归一化只改分隔符、丢空段与 `.`：输出保留原大小写，匹配用小写。
- 绝对路径（`/` 开头或 `X:` 盘符）与任一段为 `..` 的路径**不参与匹配**，原文记入 `rejected_paths`（最多 4096 条，`rejected_total` 计全）。
- 单条路径 ≤ 4096 字符、≤ 64 段；一次识别最多 65536 条；标志文件最多记 4096 条（`markers_total` 计全）。
- 包根 = 第一条命中目录段（`BDMV` / `VIDEO_TS` / `CONTENTS`）之前的段；同根之外的同类目录不计入。XDCAM 的根 = `MEDIAPRO.XML` 所在目录。

## 头部解析规则（每个文件族一致）

- 字段偏移只取规范定死的那几个；读之前核长度，越界 → 该字段 `None`，其它字段照给。
- MPLS 的 PlayListMark 段：PlayList length < 10 或 8 + length + 8 超出文件 → `mark_count = None`。
- INDX 的 Indexes length：AppInfoBDMV 的 length 不等于 32（规范定长）→ 不定位，`indexes_length = None`。
- 魔数不对 / 版本非 4 位 ASCII 数字 / IFO 不足 12 字节 → 整个 `None`。

## XML 扫描规则

- 先按严格 UTF-8 解码（忽略 BOM），非法 → `None`；只扫前 `max_bytes` 个 UTF-16 码元（不在代理对中间截断）。
- 一次线性扫描、显式栈、无递归；深度 ≤ `max_depth`、元素 ≤ `max_nodes`、单个文本 ≤ 64 KiB；超限 → 停因 `max_depth` / `max_nodes` / `max_text`。
- 跳过声明 / 注释 / DOCTYPE（含内部子集）/ 处理指令；CDATA 当文本。闭合名不符 → `mismatch`；到尾未闭合 → `truncated = true`。
- 实体只解码 `&amp; &lt; &gt; &quot; &apos;` 与数字引用（非代理项、非 0、≤ 0x10FFFF）；其它命名实体与裸 `&` 原样保留。属性值支持双引号 / 单引号 / 无引号。
- 本地名去命名空间前缀；非 ASCII 名字字符不认（按坏结构停）。

## 自家 JSON（`schema_version="1.0"`）

顶层键固定序：`schema_version` / `kind` / `root` / `confidence` / `markers_total` / `rejected_total` / `markers[{path,role}]` / `bdmv[{path,format,version,section_length,indexes_length,play_item_count,mark_count}]` / `ifo[{path,format,version,title_set_count}]` / `clip{clip_name,duration,frame_rate,edit_unit,video,audio,xml_truncated,xml_stop_reason}` / `materials[{index,path,type}]` / `skipped[]` / `rejected[]`。留空的字段写 `null`；`Int64` 都在 u32 范围内，经 Double 写成数字无精度损失；字符串转义交给 `@json`。

## 文本渲染

首行 `kind=… confidence=… root=… markers=N rejected=N schema_version=1.0`；其后固定顺序每行一项：`marker <role> <path>`、`bdmv <path> <format> version=… section_length=… indexes_length=… play_items=… marks=…`、`ifo <path> <format> version=… title_sets=…`、`clip clip_name=… duration=… frame_rate=… edit_unit=… video=… audio=… [xml_truncated=true] [xml_stop=…]`、`material <index> path=… type=…`、`skipped <path>`、`rejected <path>`；没有的项不输出，值里的换行 / 制表换成空格。

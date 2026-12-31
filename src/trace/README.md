# trace：容器 / 语法元素级偏移与大小树

把一块媒体字节按容器语法拆成结构树：每个元素的偏移、大小、头长度、关键头字段。只读结构不解码；取不到的事实不补默认值；
每处 `offset + size` 都受检（Int64 溢出、`size < header`、不前进）并设显式上限，超限 / 截断如实标记，不崩溃、不死循环。

```moonbit
let report = @trace.trace_bytes(bytes)              // 同步纯函数
let text = @trace.trace_to_text(report)             // 层级缩进 + 十六进制偏移 + 大小 + 字段
let json = @trace.trace_to_json_string(report)      // 自家 schema_version 1.0
let via_reader = @trace.trace_reader(reader)        // 异步：只做读取，解析复用 trace_bytes
```

## 公开 API（`pkg.generated.mbti`）

| API | 说明 |
|---|---|
| `let trace_schema_version : String` | `"1.0"` |
| `struct TraceLimits { max_depth : Int32; max_nodes : Int32; max_bytes : Int64 }` | 深度 / 节点数 / 异步读入上限；`TraceLimits::default()` = 16 / 4096 / 64 MiB |
| `struct TraceField { key : String; value : String }` | 关键头字段 |
| `struct TraceNode { kind; name; offset : Int64; size : Int64; header_size : Int32; size_known : Bool; truncated : Bool; fields; children }` | 一个元素 |
| `struct TraceReport { schema_version; format; total_size; bytes_analyzed; truncated; stop_reason; limits; nodes }` | 一次追踪 |
| `detect_format(BytesView) -> String` | 按魔数：`isobmff` / `riff` / `ebml` / `flac` / `unknown` |
| `trace_bytes(Bytes, limits~) -> TraceReport` | 同步纯函数，确定性 |
| `trace_reader(&Reader, limits~) -> TraceReport raise ReaderError` | 先问长度，按 `max_bytes` 读入再 `trace_bytes`；读到少于长度 → `truncated_input` |
| `trace_to_text(TraceReport) -> String`、`trace_to_json(TraceReport) -> Json`、`trace_to_json_string(TraceReport, indent~ = 2)` | 渲染 |
| `tr_count_nodes(Array[TraceNode]) -> Int32` | 节点总数（含所有层） |

## 支持范围（首版，如实）

| 格式 | 识别 | 下钻的容器 | 抽取的关键头字段 |
|---|---|---|---|
| ISO BMFF（MP4 / MOV） | 字节 4..8 是已知顶层 fourcc（`ftyp moov mdat free skip wide styp sidx moof mfra pdin uuid cmov rmra scpt`） | `moov trak mdia minf stbl udta edts dinf mvex moof traf mfra meta iprp ipco sinf schi ilst tref stsd dref`；`stsd` 的视觉 / 音频条目按固定头（78 / 28 字节）下钻到 `avcC colr esds …`；`ilst` 的 4 字节键项下钻到 `data` | `ftyp styp` major/minor/compatible brands；`mvhd tkhd mdhd` version/flags/timescale/duration/track_id/enabled/16.16 宽高；`hdlr` handler_type；`stsd stts stsc stco co64 ctts elst trun dref` entry_count；`stsz` sample_size/count；`colr` colour_type/primaries/transfer/matrix/full_range；`mfhd tfhd trex` sequence_number/track_id；`tmcd` flags（体内 +12，4 字节）/ drop_frame（bit0）/ timescale（+16）/ frame_duration（+20）；`+24` 起的尾部不读 |
| RIFF（WAV / AVI / RF64） | `RIFF` / `RF64` | `LIST` 递归（`hdrl strl movi INFO odml` 等，list_type 记在节点上） | `fmt ` format_tag/channels/samples_per_sec/bits_per_sample；`ds64` riff_size/data_size/sample_count；`avih` 微秒每帧 / 最大码率 / flags / 总帧 / 流数 / 宽高；`strh` fcc_type/fcc_handler/scale/rate/length；`strf` 视频位图头（biWidth/biHeight/biBitCount/biCompression）或音频头；INFO 列表项（`INAM IART …`）文本；奇数载荷记 `pad=1` |
| EBML（Matroska / WebM） | `1A 45 DF A3` | `EBML Segment SeekHead Seek Info Tracks TrackEntry Video Audio Cluster BlockGroup Cues CuePoint Chapters Tags Attachments` | id（十六进制）；`uint` 叶原值（TimecodeScale / TrackNumber / PixelWidth / …）；`float` 叶（Duration / SamplingFrequency）；`string` 叶（DocType / CodecID / CodecName / MuxingApp / WritingApp）；二进制叶给 `payload_bytes` |
| FLAC | `fLaC` | 元数据块链表挂在根下 | `STREAMINFO` min/max 块大小、min/max 帧大小、sample_rate / channels / bits_per_sample / total_samples / md5；其它块给 block_type / is_last / length；链表之后到末尾是 `audio_frames` 节点（只记范围，不解码） |
| 未知 / 不支持 | 其它 | — | `format="unknown"`、`nodes=[]`、`stop_reason=None`，不造节点 |

**未覆盖**（不吹全支持）：MPEG-TS / PS、MXF、Ogg、ASF、RealMedia、FLV、AIFF、CAF、DPX、GXF、LXF、WTV、裸流（ADTS / AC-3 / DTS / TrueHD / MPEG-1,2 / MPEG-4 Visual）、光盘镜像（BDMV / DVD-Video）——这些一律按 `unknown` 返回。
ISO BMFF 的 `stsd` 条目只对已知视觉 / 音频 fourcc 下钻；`esds` / `avcC` 内部不再解析；RIFF 的 `RIFX`（大端变体）不识别；EBML 的 `SimpleBlock / Block` 不解析帧头；FLAC 的 SEEKTABLE / VORBIS_COMMENT / PICTURE / CUESHEET 只记类型与大小。

## 元素边界规则（每个容器族一致）

- `offset` 是元素起点（含头），`size` 是元素总大小（含头），`header_size` 是头长度。
- 声明到末尾（ISO `size=0`、EBML 未知尺寸、RF64 `data` 的 `0xFFFFFFFF`）：`size_known=false`，`size` = 到父 / 输入末尾的实际大小。
- 声明超出父边界或可用数据：裁到边界，`truncated=true`；报告层若因此没有任何元素被完整读到，`stop_reason="truncated_input"`。
- `size < header`、`offset` 越界、`offset + size` 溢出 Int64、元素不前进：`stop_reason="invalid"`，解析停止，已读到的树保留。
- 超过 `max_nodes`：`stop_reason="max_nodes"`，停止。
- 超过 `max_depth`：`stop_reason="max_depth"`，只剪掉超深的那一枝，兄弟照常列出。
- 剩余不足一个头：`stop_reason="truncated_input"`。

## 自家 JSON（`schema_version="1.0"`）

顶层键固定序：`schema_version` / `format` / `total_size` / `bytes_analyzed` / `truncated` / `stop_reason`（`null` 或字符串）/ `limits{max_depth,max_nodes,max_bytes}` / `nodes`。
节点键固定序：`kind` / `name` / `offset` / `size` / `header_size` / `size_known` / `truncated` / `fields[{"key","value"}]` / `children[]`。
`Int64` 原样写成数字（不经 Double，大数不丢位）；字符串转义交给 `@json`。

## 文本渲染

首行 `format=… total_size=… bytes_analyzed=… nodes=… truncated=… [stop_reason=…] schema_version=1.0`；
每个元素一行：两空格一级缩进、`[十六进制偏移 8 位]`、`size=` 十进制右对齐 10、名字、`fields` 以 `key=value` 空格分隔；
声明到末尾的加 ` (to-end)`，被裁短的加 ` (truncated)`。末尾带换行；同一报告渲染两次逐字节相同。

## 测试

- `trace_sync_test.mbt`（纯同步，四目标含 wasm-gc 都跑）：MP4（含 colr / tmcd / 章节 tref / ilst）、WAV、AVI、RF64、MKV、FLAC、未知格式；to-EOF / largesize / 截断 / 非法 / 深度与节点上限；文本与 JSON（可被 `@json.parse` 解析、键序、Int64 原样、转义）；幂等。
- `trace_wbtest.mbt`（纯同步）：VINT 各长度与未知尺寸、受检加法与元素边界、十六进制 / 16.16 定点格式化、节点计数、EBML 名表。
- `trace_test.mbt`（`async test`）：`trace_reader` 与 `trace_bytes` 一致、`max_bytes` 截断、空 / WAV / MKV / FLAC / 未知输入、超大 `max_bytes` 不溢出。
- 所有输入都是纯内存合成字节，零文件系统写入。

## 扩展新容器

在对应解析器文件加一个 `tr_<family>_top` 并在 `trace_bytes` 分派；`detect_format` 补魔数；节点一律走 `TrState::can_add` / `tr_element_end`，
这样上限与边界规则自动一致。

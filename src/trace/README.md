# trace：容器 / 语法元素级偏移与大小树

把一块媒体字节按容器语法拆成结构树：每个元素的偏移、大小、头长度、关键头字段。十个容器族（ISO BMFF / RIFF / EBML / FLAC / MPEG-TS / M2TS / MXF / Ogg / ASF / FLV / RealMedia）。只读结构不解码；取不到的事实不补默认值；
每处 `offset + size` 都受检（Int64 溢出、`size < header`、不前进）并设显式上限，超限 / 截断如实标记，不崩溃、不死循环。

```moonbit
let report = @trace.trace_bytes(bytes)              // 同步纯函数
let text = @trace.trace_to_text(report)             // 层级缩进 + 十六进制偏移 + 大小 + 字段
let json = @trace.trace_to_json_string(report)      // 自家 Report 的 schema_version（随库，当前 1.4）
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
| MPEG-TS | `0x47` 在 0 / 188 / 376（至少三个完整 188 字节包） | 每个包一个 `packet` 节点（`ts_packet`），到 `max_nodes` 止 | `pid`、`payload_unit_start_indicator`、`transport_error_indicator`、`transport_priority`、`transport_scrambling_control`、`adaptation_field_control`、`continuity_counter`；不解码载荷；第二个同步字节起不在预期位置 → `invalid` |
| M2TS / BDAV | `0x47` 在 4 / 196 / 388（至少三个完整 192 字节包） | 每个包一个 `packet` 节点（`m2ts_packet`），`header_size=8` | 同上 + `arrival_ts`（+0 u32 大端，按 BDAV TP_extra_header 布局；时钟基准不由本包判定） |
| MXF | `06 0E 2B 34` | 每条 KLV 一个 `klv` 节点：16 字节 UL + BER 长度 + 载荷；不下钻 Header Metadata 内部 | `ul`（32 位大写 hex）、`ber_length_bytes`（1..9）；分区加 `partition_status`（`open-incomplete` / `open-complete` / `closed-incomplete` / `closed-complete`）；名字：`header_partition` / `body_partition` / `footer_partition`、`klv_fill`、`primer_pack`、`preface_metadata`、`identification_metadata`、`content_storage`、`material_package` / `source_package`、`track`、`sequence`、`timecode_component`、`source_clip`、`generic_descriptor`、`essence_container_data`、`index_table_segment`、`random_index_pack`、`system_metadata_pack`、`essence_element`（GC 元素 key，只报名与 UL，不猜编码名）；表外 `klv` |
| Ogg | `OggS` | 每页一个 `page` 节点 | `version`、`header_type`、`continued` / `bos` / `eos`、`granule_position`（**有符号** i64 原值）、`serial_number`（**无符号** u32）、`page_sequence_number`、`crc_checksum`、`segment_count`、`total_payload_size`、`crc_ok`（RFC 3533 CRC-32：多项式 `0x04C11DB7`、初值 0、无反射、字段按 0；页被截断时不记） |
| ASF | 前 16 字节 = ASF Header Object GUID | 顶层 `object` 节点；Header Object 的子对象挂在 `children`（深度 1）；Data / Simple Index 作顶层 | `guid`（32 位大写 hex）；Header 加 `child_count`。名字按 `asf_tags.c` + `asfdec_f.c` 读取函数对应：`header_object`、`file_properties`、`stream_properties`、`content_description`、`codec_list`、`language_list`、`extended_content_description`、`extended_stream_properties`、`extended_stream_embedded_stream`、`metadata_object`、`metadata_library_object`、`marker_object`、`data_object`、`simple_index_object`、`content_encryption_object` 等；`head1_guid` / `head2_guid` / `my_guid` / `reserved_4` 与流类型 GUID 用途不在本包判定范围，保留解码器内部名；表外 `object` |
| FLV | `FLV` | 根 `header` 节点（`flv_header`）+ 每个 Tag 一个 `tag` 节点（`audio` / `video` / `script`；其它类型号 `tag`） | 文件头：`version`、`flags`、`has_audio`、`has_video`、`data_offset`、`previous_tag_size0`；Tag：`tag_type`、`data_size`、`timestamp`（u24 大端 + 扩展字节 << 24，无符号 32 位毫秒）、`stream_id`、`previous_tag_size_after`（紧随的 4 字节；不够时不记并标截断） |
| RealMedia | `.RMF` | 顶层 `chunk` 节点；不下钻块体 | `version`；`.RMF` 加 `file_version` / `num_headers`；名字按 fourcc 原样（`.RMF` / `PROP` / `CONT` / `MDPR` / `DATA` / `INDX` …） |
| 未知 / 不支持 | 其它 | — | `format="unknown"`、`nodes=[]`、`stop_reason=None`，不造节点 |

**未覆盖**（不吹全支持）：MPEG-PS、AIFF、CAF、DPX、GXF、LXF、WTV、裸流（ADTS / AC-3 / DTS / TrueHD / MPEG-1,2 / MPEG-4 Visual）、光盘镜像（BDMV / DVD-Video）——这些一律按 `unknown` 返回。
六种新族也只到元素级：TS 的载荷 / 自适应字段 / PSI 表不解析；MXF 的 Header Metadata 内部（Preface / Identification / Track … 的集合与属性）与分区包体不下钻，Essence 元素不解码，BER 不定长（`0x80`）不支持 → `invalid`；Ogg 的段表逐项值不列（只给 `segment_count` 与 `total_payload_size`）；ASF 的对象体（File Properties 的码率 / 时长、Stream Properties 的类型 GUID 等）不读，`head1_guid` 等用途未定名；FLV 的 Tag 体（`onMetaData` / AVC 序列头 / NALU）不读；RealMedia 的 `MDPR` 流属性与 `DATA` 帧头不读。
ISO BMFF 的 `stsd` 条目只对已知视觉 / 音频 fourcc 下钻；`esds` / `avcC` 内部不再解析；RIFF 的 `RIFX`（大端变体）不识别；EBML 的 `SimpleBlock / Block` 不解析帧头；FLAC 的 SEEKTABLE / VORBIS_COMMENT / PICTURE / CUESHEET 只记类型与大小。

## 元素边界规则（每个容器族一致）

- `offset` 是元素起点（含头），`size` 是元素总大小（含头），`header_size` 是头长度。
- 声明到末尾（ISO `size=0`、EBML 未知尺寸、RF64 `data` 的 `0xFFFFFFFF`）：`size_known=false`，`size` = 到父 / 输入末尾的实际大小。
- 声明超出父边界或可用数据：裁到边界，`truncated=true`；报告层若因此没有任何元素被完整读到，`stop_reason="truncated_input"`。
- `size < header`、`offset` 越界、`offset + size` 溢出 Int64、元素不前进：`stop_reason="invalid"`，解析停止，已读到的树保留。
- 超过 `max_nodes`：`stop_reason="max_nodes"`，停止。
- 超过 `max_depth`：`stop_reason="max_depth"`，只剪掉超深的那一枝，兄弟照常列出。
- 剩余不足一个头：`stop_reason="truncated_input"`。
- 无符号量按无符号读：Ogg `serial_number`（u32）、ASF 对象 `size`（u64，≥ 2^63 不窄化、不强转 → `invalid`）、TS `pid`（13 位）；有符号量按有符号读：Ogg `granule_position`。
- 变长编码：MXF BER（短形式 1 字节 / 长形式首字节低 7 位 = 后续字节数 ≤ 8；`0x80` 不定长或 > 8 → `invalid`）；每条 KLV 的 `offset + 16 + ber_bytes + length` 受检后才前进。

## 自家 JSON（`schema_version="1.0"`）

顶层键固定序：`schema_version` / `format` / `total_size` / `bytes_analyzed` / `truncated` / `stop_reason`（`null` 或字符串）/ `limits{max_depth,max_nodes,max_bytes}` / `nodes`。
节点键固定序：`kind` / `name` / `offset` / `size` / `header_size` / `size_known` / `truncated` / `fields[{"key","value"}]` / `children[]`。
`Int64` 原样写成数字（不经 Double，大数不丢位）；字符串转义交给 `@json`。

## 文本渲染

首行 `format=… total_size=… bytes_analyzed=… nodes=… truncated=… [stop_reason=…] schema_version=1.0`；
每个元素一行：两空格一级缩进、`[十六进制偏移 8 位]`、`size=` 十进制右对齐 10、名字、`fields` 以 `key=value` 空格分隔；
声明到末尾的加 ` (to-end)`，被裁短的加 ` (truncated)`。末尾带换行；同一报告渲染两次逐字节相同。

## 测试

- `trace_ext_wbtest.mbt`（纯同步白盒，四目标含 wasm-gc 都跑）：六种新族的真实样本头部快照（hex 字面量，`trace_ext_snapshots_wbtest.mbt`；ffmpeg 9.0.2 离线造，逐字节核对后再写断言）+ 合成反例：TS / M2TS（节点上限、尾随不足一包、同步字节坏、识别需三个完整包）、MXF（Body / Footer 分区名与状态、System Metadata Pack、essence 规则、表外 UL、BER 不定长 / > 8 字节 / 非 KLV / 越界 / 不足 17 字节 / 节点上限）、ASF（6 个子对象名与偏移、u64 ≥ 2^63 不窄化、size < 24、不足 24 字节、GUID 不匹配）、Ogg（CRC 校验通过与失败、非 `OggS`、截断、serial = 4294967295、granule = -1）、FLV（头字段、Tag 字段、video Tag 的 timestamp、`data_size` 越界、PreviousTagSize 不完整、短头）、RealMedia（块序列、`size < 10`、`INDX`、坏魔数）；既有四族识别零回归；JSON 良构。
- `trace_sync_test.mbt`（纯同步黑盒，四目标含 wasm-gc 都跑）：MP4（含 colr / tmcd / 章节 tref / ilst）、WAV、AVI、RF64、MKV、FLAC、未知格式；to-EOF / largesize / 截断 / 非法 / 深度与节点上限；文本与 JSON（可被 `@json.parse` 解析、键序、Int64 原样、转义）；幂等。
- `trace_wbtest.mbt`（纯同步白盒，四目标都跑）：VINT 各长度与未知尺寸、受检加法与元素边界、十六进制 / 16.16 定点格式化、节点计数、EBML 名表。
- `trace_test.mbt`（`async test`，wasm-gc 系不支持、计 unsupported）：`trace_reader` 与 `trace_bytes` 一致、`max_bytes` 截断、空 / WAV / MKV / FLAC / 未知输入、超大 `max_bytes` 不溢出。
- 所有输入都是纯内存字节（合成或 hex 快照），零文件系统写入。
- 六种新族的真实样本由本机 ffmpeg 离线生成、逐字节核对偏移后才写解析与断言；样本不入库，测试只含 hex 快照。

## 扩展新容器

在对应解析器文件加一个 `tr_<family>_top` 并在 `trace_bytes` 分派；`detect_format` 补魔数；节点一律走 `TrState::can_add` / `tr_element_end`，
这样上限与边界规则自动一致。

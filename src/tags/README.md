# tags：统一的只读元数据标签块解析

把文件里的元数据标签块解成 `TagBlock`（只读）：块种类、偏移、大小、版本、标志、条目列表、是否截断与原因。
全部是**同步纯函数**（wasm / js / wasm-gc / native 四目标都能跑），只读传入的字节、不碰文件系统；
解码不了（坏魔数、坏长度、超上限、非法编码）要么整块不认（`None`），要么停在那里并标 `truncated` + `stop_reason`，**不补默认值、不猜**。

```moonbit
match @tags.parse_id3v2(tag_bytes) {
  Some(block) => println(@tags.tags_to_text([block]))
  None => println("不是 ID3v2")
}
```

布局依据公开解码器实现（libavformat，release/9.0）：`id3v1.c`（含 148 条流派表）、`id3v2.c` + `id3v2.h`、`apetag.c` + `apetag.h`、`vorbiscomment.c`；
Lyrics3 解码器实现里没有，按 Lyrics3 v2.00 公开规范实现（见下）。

## 公开 API（`pkg.generated.mbti`）

| API | 说明 |
|---|---|
| `let tags_schema_version = "1.0"` | JSON 的 `schema_version` |
| `struct TagEntry { key : String; value : String; binary : Bool }` | `key` 是文件里的原始键；APE 二进制项 `binary=true`，`value` 只是字节数 |
| `TagEntry::new(key~, value~, binary?~)` | 构造 |
| `struct TagBlock { kind; offset : Int64; size : Int64; version : Int32; flags : Int64; entries; truncated : Bool; stop_reason : String?; skipped : Int32 }` | 只读；由 `parse_*` 产出 |
| `parse_id3v1(Bytes) -> TagBlock?` | 传入文件尾 128 字节（从 `TAG` 起） |
| `id3v1_genre_name(Int32) -> String?` | 0–147 → 标准名；表外 `None` |
| `parse_id3v2(Bytes) -> TagBlock?` | 传入从 `ID3` 起的整个标签（含 10 字节头；调用方按头里 syncsafe 大小读满） |
| `parse_apev2(Bytes) -> TagBlock?` | 传入从标签起点（页头或首项）到文件尾的字节，页脚必须在最后 32 字节 |
| `parse_lyrics3(Bytes) -> TagBlock?` | 传入文件尾（可含 ID3v1 的 128 字节在最末） |
| `parse_vorbis_comment(Bytes) -> TagBlock?` | 传入 vendor 长度字段起的块体（FLAC 的 VORBIS_COMMENT 体、Ogg 注释包去掉 `\x03vorbis` 之后的体） |
| `tags_to_text(Array[TagBlock]) -> String` | 文本；控制字符转义成 `\u{..}` |
| `tags_to_json(Array[TagBlock]) -> Json` / `tags_to_json_string(…, indent~ = 2)` | JSON；固定键序；Int64 原样数字 |

`kind`：`id3v1` / `id3v2.2` / `id3v2.3` / `id3v2.4` / `apev2` / `lyrics3v1` / `lyrics3v2` / `vorbis`。
`stop_reason`：`truncated_input`（声明的大小不在传入字节里）/ `invalid`（结构坏：坏 syncsafe、坏 BOM 以外的结构错、坏键）/ `limit`（超上限）；完整解析为 `None`。
`skipped`：结构合法但按设计不读体的条目数（封面等非文本 ID3v2 帧、APE 二进制项、无 `=` 的 Vorbis 条目、解码失败的条目）。

## 各格式

### ID3v1 / ID3v1.1
- 128 字节定长，ISO-8859-1；空字段不收；注释按 v1.1 布局（第 125 字节为 0 且 126 非零）截到 28 并收 `TRACK`，`version` 报 11。
- 流派 0–147 的名字与解码器实现的 `ff_id3v1_genre_str` 逐条一致（0 Blues … 79 Hard Rock / 80 Folk … 147 Synthpop）；148–255 / 表外不收。
- 键：`TITLE` / `ARTIST` / `ALBUM` / `YEAR` / `COMMENT` / `TRACK` / `GENRE`。

### ID3v2.2 / v2.3 / v2.4
- 头 10 字节、syncsafe 大小（任一字节 > 0x7F → 整块不认）；全局反同步（0x80）先解回（`FF 00` → `FF`）；扩展头（0x40）按版本跳过（v2.4 长度 syncsafe 且含自身）；v2.2 的 0x40 是压缩 → 不支持，整块不认。
- 帧：v2.2 = 3 字节 ID + 3 字节大端大小；v2.3 = 4 + 4 大端 + 2 flags；v2.4 = 4 + 4 syncsafe + 2 flags。加密 / 压缩 / 分组帧跳过不读体；v2.4 数据长度指示跳 4 字节、帧级反同步解回。ID 全零 = 填充区，正常停止。
- 文本帧（`T***`，`TXXX` 除外）：编码字节 0 ISO-8859-1 / 1 UTF-16 带 BOM / 2 UTF-16 大端 / 3 UTF-8；**v2.4 多值按编码对应的 NUL 拆成同键多条**（v2.2 / v2.3 不拆）；空值不收。
- `TXXX` → `TXXX:<描述>`（描述空则 `TXXX`）；`COMM` / `USLT`（v2.2 为 `COM` / `ULT`，键保留原文）→ `COMM:<lang>:<描述>`（描述空则 `COMM:<lang>`）。
- 解码失败（坏 BOM、非法 UTF-8、非法编码字节）该帧不收，计入 `skipped`。
- 不做 v2.4 "误用 v2.3 大小" 的启发式猜测：syncsafe 非法就停并标 `invalid`。

### APEv2
- 页脚 32 字节在末尾：`APETAGEX` + version（1000 / 2000）+ tag size（项 + 页脚，不含页头）+ 项数 + flags + 8 字节保留；flags bit29 = 这是页头（页脚位置上出现 → 不认）、bit31 = 含页头（则项前有 32 字节页头，且必须真是页头）。
- 项：size u32 LE + flags u32 LE + 键（0x20..0x7E，NUL 结尾，≤ 1024）+ 值；bit1 = 二进制项（只记字节数）；文本项按 UTF-8 校验，非法计入 `skipped`。
- 上限：项区 ≤ 16 MiB、项数 ≤ 65536。

### Lyrics3 v2 / v1（**无本机实证**）
- 解码器实现里没有 Lyrics3；本包按 Lyrics3 v2.00 公开规范实现：块在 ID3v1 之前；`LYRICSBEGIN`(11) + 字段 + `LYRICS200`(9) + 6 字节 ASCII 大小，大小 = 从 `LYRICSBEGIN` 到 `LYRICS200`（含两端标记）的字节数；字段 = 3 字节 ID + 5 字节 ASCII 长度 + 文本（已知 ID：IND / AUT / EAL / EAR / ETT / ETY / INF / LYR / IMG，未知 ID 同样结构照走）；v1 = `LYRICSBEGIN` + 文本 + `LYRICSEND`（无字段结构、无大小字段），整段文本作一条 `LYRICS`。
- 上限：块 ≤ 16 MiB、字段 ≤ 4096。**建议对照真实 Lyrics3 文件再核。**

### VorbisComment
- 小端 32 位 vendor 长度 + vendor（UTF-8）+ 小端 32 位条目数 + 每条「小端 32 位长度 + KEY=VALUE」；vendor 收成键 `vendor`；键取第一个 `=` 之前的原文（大小写不转换），值在之后；同一键多次出现都保留；无 `=` / 键空 / 值空 / 非法 UTF-8 → `skipped`。
- 上限：块 ≤ 16 MiB、条目 ≤ 65536。

## 未覆盖（如实）

- **EXIF / IPTC / XMP / Photoshop IRB / Matroska Tags / MP4 ilst / RIFF INFO**：不在本包（根包已读 MP4 `ilst` 与 RIFF `INFO`，Matroska Tags 留后续）。
- ID3v2 的 `APIC` / 附件 / URL / 跳转帧：只跳过计数，不解码（封面字节不进 `TagEntry`）。
- ID3v2 帧的 `MusicBrainz` / `Discogs` 等站点特定 `TXXX` 不做语义映射（保留 `TXXX:<描述>` 原文）。
- APE 二进制项的文件名前缀（封面名）不单独提取。
- Lyrics3 的 IMG 字段不解析为图片引用。

## 渲染

- 文本：每块首行 `[kind] offset=N size=M version=V entries=K`，有值时追加 `flags=…` / `skipped=N` / `truncated=true` / `reason=…`；每条 `  key: value`；二进制项 `  key: <binary N bytes>`；控制字符（C0 除 \t \n、DEL、C1）转义成 `\u{..}`。
- JSON：`{"schema_version":"1.0","blocks":[…]}`，块键序 `kind` / `offset` / `size` / `version` / `flags` / `entries` / `truncated` / `stop_reason` / `skipped`，条目 `{"key","value","binary"}`；Int64 原样数字（带 repr，不经 Double）。
- 同一组块渲染两次逐字节相同。

## 测试

`tags_test.mbt`（纯同步，四目标含 wasm-gc 全跑）：每种格式正常解析 + 截断 / 坏魔数 / 坏 syncsafe / 超上限 / 非法编码 / 零长度 / 尾部垃圾反例；渲染与 JSON 良构、键序、幂等；
另有 ffmpeg 9.0.2 造的真实样本快照（hex 字面量，不读写磁盘）：MP3 的 ID3v2.3 + ID3v1、ID3v2.4 + ID3v1、WavPack 的 APEv2、FLAC 的 VorbisComment，断言与 ffprobe 的事实逐项一致。

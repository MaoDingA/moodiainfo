# mhl：交付包哈希清单（MHL）的解析与核对

读 MHL 清单（v1.1 / v2.0），在纯内存里逐条核对文件的大小与哈希，输出一份只含事实的核对报告。哈希引擎全部纯 MoonBit、零 FFI、
零外部命令，四个目标通用：CRC32（IEEE 802.3 多项式 `0xEDB88320`）、MD5（RFC 1321）、SHA-1（FIPS 180-4 / RFC 3174）、
SHA-256（FIPS 180-4）、XXH64（xxHash 64 位规范）。

```moonbit
let manifest = @mhl.parse_mhl(text)                   // Result[MhlManifest, String]
let report = @mhl.verify_mhl_memory(manifest, files)  // files : Array[(路径, 字节)]
println(report.to_json_string(indent=2))              // matched / mismatch / missing / unsupported / extra 各计数
```

## 公开 API（`pkg.generated.mbti`）

| API | 说明 |
|---|---|
| `parse_mhl(String) -> Result[MhlManifest, String]` | 根元素本地名须是 `hashlist`（v1.1）或 `mhl`（v2.0），缺 `version` 属性 → `Err`。v1.1：`<creatorinfo>`（`name` / `creationdate`）与 `<hash>`（`<file>`、`<size>`、哈希子节点）；v2.0：`<hashes>` 下 `<hash>`（路径取 `<path size="…">` 或 `<hash size="…">` 的文本），`<directory>` / `<ignore>` / `<chain>` 原样记入清单。哈希节点名即算法名（小写）：`xxhash64be` 与 `xxhash64` 归一成 `xxh64`（小端写法反转成标准大端），其它（`md5` / `sha1` / `sha256` / `crc32` / `c4` / `xxh128` …）保留原名。缺路径或缺哈希的条目跳过；空清单合法 |
| `verify_mhl_memory(MhlManifest, Array[(String, Bytes)]) -> MhlVerifyReport` | 纯内存核对：条目按归一路径找第一个同名文件——找不到 `missing_file`；算法不支持 `unsupported_algorithm`；清单写了大小且不等 `size_mismatch`（不再算哈希）；哈希不等 `hash_mismatch`；否则 `matched`。文件表里没被任何条目引用的文件各出一条 `extra_file` |
| `crc32_hex` / `md5_hex` / `sha1_hex` / `sha256_hex(Bytes) -> String`；`xxh64_hex(Bytes, seed? : UInt64) -> String` | 小写十六进制；按字节长度分块处理，跨块边界由测试向量锁死 |
| `struct MhlManifest { version; creator_tool?; creation_date?; base_directory?; ignore_patterns; chain_refs; entries }`（`pub(all)`） | 一份清单 |
| `struct MhlHashEntry { file_path; expected_size?; algorithm; expected_hex }` | 一条清单条目 |
| `struct MhlVerifyReport { manifest_version; total_entries; matched_count; mismatch_count; missing_count; unsupported_count; extra_count; all_verified; checks }` | `all_verified` = 失败项为 0；`checks` 逐文件 |
| `struct MhlFileCheck { file_path; algorithm; expected_size?; actual_size?; size_match?; expected_hex; actual_hex?; status }` | `status` 取 `matched` / `hash_mismatch` / `size_mismatch` / `missing_file` / `unsupported_algorithm` / `extra_file` |
| `MhlManifest` / `MhlVerifyReport::to_json()` / `to_json_string(indent~)`；`MhlFileCheck` / `MhlHashEntry::to_json()` | JSON |

## 边界（如实）

只做内存核对：本包不读盘、不解析 `<chain>` 引用的其它清单（只记路径）、不展开 `<ignore>` 通配（只记模式）。清单里写的算法名若是
本包没实现的（如 `c4` / `xxh128`），条目记为 `unsupported_algorithm`，不冒充核对通过。

## 依赖与测试

非测试态只依赖 `core/json`；测试态引入 `core/encoding/utf8`。`mhl_test.mbt` 21 条同步单测（五个哈希的官方 / 交叉核对向量与分块边界、v1.1 / v2.0 解析、
路径归一、核对各状态、JSON 序列化保留 Int64 与 null）。

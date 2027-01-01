# file：本地文件的随机读取器

按需定位读，不把整个文件读进内存——moov 在文件尾的 MP4、标签在尾巴的 MKV 靠它。实现根包的 `@moodiainfo.Reader`，
所以可以直接喂给 `probe`。只在原生构建（用了 core 的 async fs）；wasm / js 请用内存字节或 HTTP Range 读取器。

```moonbit
try {
  let reader = @file.FileReader::open("a.mp4")   // async；打不开抛 ReaderError::Io
  let report = @moodiainfo.probe(reader)
  reader.close()
} catch {
  _ => ()   // 处理 Io 错误
}
```

## 公开 API（以 `moon info --target native src/file` 的检视接口为准）

本包**没有**入库的 `pkg.generated.mbti`：`moon info` 按 `--help` 原文「写 `pkg.generated.mbti` 用模块的 `preferred_target`，未设则回退 wasm」，
本包 `supported_targets = "native"` 在 wasm 下没有接口，`--target native` 只检视差异不改写入后端，所以工具不生成；本文件不手写 `.mbti`。
下表逐项照 `moon info --target native src/file` 的输出：

| API | 说明 |
|---|---|
| `pub struct FileReader { file : @fs.File; length : Int64 }` | 字段私有（非 `pub(all)`） |
| `FileReader::open(String) -> Self raise ReaderError`（async） | 只读打开；不存在、没权限、是目录 → `ReaderError::Io`。打开即登记清理，取长度出错或被取消都先关文件再抛 |
| `FileReader::length(Self) -> Int64 raise ReaderError`（async） | 打开时记下的长度 |
| `FileReader::read(at~, len~) -> Bytes raise ReaderError`（async） | 从指定偏移定位读，与文件自己的顺序游标无关；短读返回实际读到的字节 |
| `FileReader::read_exactly(at~, len~) -> Bytes raise ReaderError`（async） | 不足 `len` 字节抛错 |
| `FileReader::close(Self) -> Unit` | 用完关闭 |
| `impl @moodiainfo.Reader for FileReader` | 可直接传给 `probe` |

## 边界（如实）

只做读；不写、不删、不改文件标记。路径按宿主文件系统原样交给 `fs`，不做归一化（目录类路径归一在 `dir` 子包）。

## 依赖与测试

非测试态依赖 `moonbitlang/core/async/fs` 与根包；测试态引入 `core/async`。`file_reader_test.mbt`（打开 / 长度 / 偏移读 / 读尽 / 关闭）与 `corpus_test.mbt`（合成 MP4 经文件读取器探测：时间码轨、
分片轨时长、空文件与截断文件）共 12 条 `async test`。

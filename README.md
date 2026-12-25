# MoodiaInfo

纯 MoonBit 写的媒体文件技术元数据读取库。不解码，不转码，不依赖 FFmpeg。

交付检查、素材管理、播前 QC，第一步都是弄清文件的技术参数。MoodiaInfo 不解码，分两步：`sniff` 看文件开头的字节，判定容器的类型；`probe` 按需读取元数据，跳过大段媒体载荷。

## 命令行用法

在仓库根目录运行，把文件名换成自己的。默认按顺序为一个或多个文件输出中文报告。

```bash
moon run cmd/main --target native -- a.mp4 b.mov c.m4a
```

一份 MP4 报告的节选

```text
容器：MP4  主品牌：「isom」  兼容品牌：「isom」「iso2」「avc1」「mp41」
文件大小：93657 字节  容器时长：2 秒（88200/44100）  总码率：374628 bit/s
视频轨 #1  编码：h264  编码标识：「avc1」
  分辨率：320 × 240 像素  帧率：25 帧/秒  顺时针旋转：0°
  源时长：2 秒（25600/12800）  播放时长：2 秒（88200/44100）  码率：293312 bit/s
音频轨 #2  编码：aac  编码标识：「mp4a」
  采样率：44100 Hz  声道数：1
  源时长：约 2.023 秒（89224/44100 秒）  播放时长：2 秒（88200/44100）  码率：69734 bit/s
```

MP4、MOV、M4A 等 ISO 基础媒体格式会显示读到的时长、码率和各条轨道的参数。其他格式只显示容器信息和文件大小。未读到的字段会省略或标为“未知”。

如需 JSON 报告，使用 `--json` 并传入一个文件。

```bash
moon run cmd/main --target native -- --json a.mp4
```

## 识别容器类型

把文件开头的字节交给 `sniff`，它返回一个 `Container`；`Container::label` 给出给人读的名称。传 64 KiB 时结果最可靠，多数容器只要开头几个字节就能判定。

能识别的容器类型：

- ISO 基础媒体文件格式：MP4、QuickTime、M4A、M4V、3GP、HEIF（HEIC 图像也归这类）、AVIF、JPEG 2000
- Matroska 系：Matroska、WebM、EBML（读 EBML 头里的 DocType 区分 Matroska 和 WebM）
- RIFF 系：AVI、WAV（其它窗体类型照原样返回，例如 "ACON"）
- 音频：Ogg、FLAC、MP3、ADTS（AAC 裸流）、AIFF、CAF
- 流媒体与专业格式：MPEG-PS、MPEG-TS、M2TS、MXF、ASF（WMA/WMV）、RealMedia、FLV
- 其它：DPX、IVF

`Container` 还带着子类型信息：`Isobmff` 带 `ftyp` 盒里的品牌列表（第一个是主品牌；文件开头没有 `ftyp` 盒时是空数组，早期 QuickTime 文件常见），`Riff` 带窗体类型，`Matroska` 带 DocType。

## 用法

示例放在本仓库下：新建 `examples/sniff/` 目录，里面放两个文件。

`examples/sniff/moon.pkg`：

```
import {
  "MaoDingA/moodiainfo",
}

pkgtype(kind: "executable")
```

`examples/sniff/main.mbt`，最小示例，全部输入字节都在代码里定义：

```moonbit
///|
fn main {
  // 一个典型 MP4 文件的前 32 字节：ftyp 盒，主品牌 isom
  let head = b"\x00\x00\x00\x20ftypisom\x00\x00\x02\x00isomiso2avc1mp41"
  let container = @moodiainfo.sniff(head)
  println(container.label())

  // 认不出的数据
  println(@moodiainfo.sniff(b"%PDF-1.7").label())
}
```

在仓库根目录运行：

```bash
moon run examples/sniff
```

预期输出：

```text
MP4
Unknown
```

认不出时，`sniff` 返回 `Container::Unknown`，label 也是 `"Unknown"`——示例第二行就是这样。注意：截断的数据可能被误判成别的容器，短输入不保证返回 Unknown。

## 读取元数据

`probe` 接一个读取器，返回一份 `Report`：容器、文件大小、时长、码率、各条轨（`Track` 是枚举：Video / Audio / Subtitle / Data / Timecode / Chapter，`kind()` 给种类名，匹配构造器拿具体字段）。ISO 基础媒体格式（MP4、MOV、M4A 等）会解析出轨道和时长；其它容器只返回容器类型与文件大小。

可选字段读不到时是 `None`，JSON 里写成 `null`：文件里没写、文件被截断、或这条轨没有这项。不同种类的轨带的字段不同；`tracks`、`chapters`、`tags` 这类集合可能是空数组。

读文件用 `@file.FileReader::open`（只在原生构建可用）：它按需定位读，不把整个文件读进内存；打开后立刻 `defer close()`，出错或用完都会关。示例放在本仓库下：新建 `examples/probe/` 目录，里面放两个文件。

`examples/probe/moon.pkg`：

```
import {
  "moonbitlang/core/env",
  "MaoDingA/moodiainfo",
  "MaoDingA/moodiainfo/file",
}

supported_targets = "native"

pkgtype(kind: "executable")
```

`examples/probe/main.mbt`：

```moonbit
///|
/// 读一个文件的技术元数据：容器、文件大小、时长、各条轨；最后打出完整的 JSON 报告。
/// 读不到的字段是 None（JSON 里是 null），不会编造数值。
fn main {
  let args = @env.args()
  if args.length() < 2 {
    println("用法：moon run examples/probe --target native -- <文件>")
    return
  }
  let reader = @file.FileReader::open(args[1])
  defer reader.close()
  let report = @moodiainfo.probe(reader)
  println("容器：\{report.container.label()}")
  println("文件大小：\{report.file_size} 字节")
  match report.duration {
    Some(d) => println("时长：\{d.units}/\{d.timescale} 秒")
    None => println("时长：未读到")
  }
  for track in report.tracks {
    println("轨：\{track.kind()}")
  }
  println(report.to_json_string())
}
```

在仓库根目录运行，换成你自己的文件：

```bash
moon run examples/probe --target native -- 某个文件.mp4
```

前几行像这样（一个 h264 + AAC 的 MP4）：

```text
容器：MP4
文件大小：93657 字节
时长：88200/44100 秒
轨：video
轨：audio
```

时长是「tick 数 / 每秒 tick 数」。后面是完整的 JSON 报告（`Report::to_json_string()`），每条轨带它自己的字段（编码、尺寸、帧率、码率等，视轨的种类而定），可选字段读不到时是 `null`。字节已经在内存里时，用 `@moodiainfo.memory_reader(bytes)` 当读取器，不必建文件读取器。

## 参考说明

功能面对标 [MediaInfo](https://github.com/MediaArea/MediaInfo)（MediaInfoLib），基线版本 26.12。

- 原项目许可证：BSD-2-Clause，允许以 Apache-2.0 再许可。
- 参考范围：以它的输出为对照做差分测试、量覆盖率；不拷贝其源代码，全部代码为 MoonBit 原创实现，输出的字段名和结构自定。
- 本项目许可证：Apache-2.0。

## 许可证

Apache-2.0

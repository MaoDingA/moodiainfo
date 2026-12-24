# MoodiaInfo

纯 MoonBit 写的媒体文件技术元数据读取库。不解码，不转码，不依赖 FFmpeg。

交付检查、素材管理、播前 QC，第一步都是弄清文件的技术参数。MoodiaInfo 只读文件头，不碰音视频数据，从文件开头的字节判定容器的类型。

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

## 参考说明

功能面对标 [MediaInfo](https://github.com/MediaArea/MediaInfo)（MediaInfoLib），基线版本 26.12。

- 原项目许可证：BSD-2-Clause，允许以 Apache-2.0 再许可。
- 参考范围：以它的输出为对照做差分测试、量覆盖率；不拷贝其源代码，全部代码为 MoonBit 原创实现，输出的字段名和结构自定。
- 本项目许可证：Apache-2.0。

## 许可证

Apache-2.0

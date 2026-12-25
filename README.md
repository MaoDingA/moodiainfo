# MoodiaInfo

用 MoodiaInfo 可以查看 MP4、MOV 的视频编码、分辨率和帧率，也能查看 M4A 的音频编码、采样率和声道数。

这个库用纯 MoonBit 编写，不需要安装 FFmpeg。

## 读取视频分辨率

`FileReader` 只支持 `native`。在 `moon.pkg` 中导入 `"MaoDingA/moodiainfo"` 和 `"MaoDingA/moodiainfo/file"`。

```moonbit
///|
fn main {
  let reader = @file.FileReader::open("video.mp4")
  defer reader.close()
  let report = @moodiainfo.probe(reader)
  for track in report.tracks {
    if track is Video(v) && v.width > 0 && v.height > 0 {
      println("\{v.width} × \{v.height}")
    }
  }
}
```

文件已在内存里时，可以把 `@moodiainfo.memory_reader(bytes)` 传给 `probe`。

用 `report.to_json_string()` 把报告转成 JSON。读不到的可选字段在 MoonBit 中是 `None`，在 JSON 中是 `null`。

## 支持的格式

- **读取轨道信息**　对 MP4、MOV（QuickTime）、M4A、M4V 和 3GP，`probe` 按需读取时长、码率和各条轨道的参数。
- **只返回容器信息和文件大小**　Matroska、WebM、EBML、RIFF（AVI、WAV）、Ogg、FLAC、MP3、ADTS（AAC）、AIFF、CAF、MPEG-PS、MPEG-TS、M2TS、MXF、ASF（WMA、WMV）、RealMedia、FLV、DPX 和 IVF。
- **只看文件头**　用 `@moodiainfo.sniff(head).label()` 获取格式名称。除了上述格式，还能识别 HEIF（含 HEIC）、AVIF 和 JPEG 2000。

<details>
<summary>直接查看本地文件</summary>

在仓库根目录运行下面的命令，把 `video.mp4` 换成自己的文件名。

```bash
moon run src/cmd/main --target native -- video.mp4
```

在文件名前加 `--json`，即可查看单个文件的 JSON 报告。

</details>

## 许可证

Apache-2.0

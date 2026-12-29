# MoodiaInfo

用 MoodiaInfo 可以查看 MP4、MOV 的视频编码、分辨率和帧率，也能查看 M4A 的音频编码、采样率和声道数。

这个库用纯 MoonBit 编写，不需要安装 FFmpeg。

可从 Mooncakes 安装 [MaoDingA/moodiainfo 0.1.2](https://mooncakes.io/docs/MaoDingA/moodiainfo@0.1.2)。

[使用示例：读取视频分辨率](https://github.com/MaoDingA/moodiainfo/tree/main/src/examples/resolution)

## 支持的格式

- MP4、MOV（QuickTime）、M4A、M4V、3GP 可读取时长、码率和各条轨道的参数。
- 可读取 WAV、BWF 和 FLAC 的采样率、声道数与位深。还可读取 BWF 的时间参考和 FLAC 的标题、艺术家等文本标签。
- 以下格式目前只显示容器类型和文件大小：Matroska、WebM、EBML、RIFF（AVI）、Ogg、MP3、ADTS（AAC）、AIFF、AU、CAF、MPEG-PS、MPEG-TS、M2TS、MXF、ASF（WMA、WMV）、RealMedia、FLV、DPX 和 IVF。
- 还可以通过文件头识别 HEIF（含 HEIC）、AVIF 和 JPEG 2000。

## 许可证

Apache-2.0

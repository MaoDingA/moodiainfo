# MoodiaInfo

用 MoodiaInfo 可以查看 MP4、MOV 的视频编码、分辨率和帧率，也能查看 M4A 的音频编码、采样率和声道数。

这个库用纯 MoonBit 编写，不需要安装 FFmpeg。

[使用示例：读取视频分辨率](src/examples/resolution/)

## 支持的格式

- MP4、MOV（QuickTime）、M4A、M4V、3GP 可读取时长、码率和各条轨道的参数。
- 以下格式目前只显示容器类型和文件大小：Matroska、WebM、EBML、RIFF（AVI、WAV）、Ogg、FLAC、MP3、ADTS（AAC）、AIFF、CAF、MPEG-PS、MPEG-TS、M2TS、MXF、ASF（WMA、WMV）、RealMedia、FLV、DPX 和 IVF。
- 还可以通过文件头识别 HEIF（含 HEIC）、AVIF 和 JPEG 2000。

## 许可证

Apache-2.0

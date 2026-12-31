# MoodiaInfo

MoodiaInfo 是一个用纯 MoonBit 写的媒体文件信息读取库。它只读元数据，不解码媒体，也不依赖 FFmpeg。

可从 Mooncakes 安装 [MaoDingA/moodiainfo](https://mooncakes.io/docs/MaoDingA/moodiainfo)。

## 能读什么

MP4、MOV、M4A、M4V、3GP 这一族可以读出时长、码率、容器品牌，以及每条轨道的编码、分辨率、帧率、色彩描述、旋转、采样率、声道数、位深，还有时间码轨、章节和标签。

Matroska、WebM、AVI、WAV、BWF、FLAC、MP3、ADTS、AC-3、E-AC-3、AIFF、CAF、Ogg、MPEG-PS、MPEG-TS、M2TS、MXF、ASF（WMA、WMV）、RealMedia、FLV、DPX、IVF、Y4M、GXF、DTS、TrueHD、AU，以及 MPEG-1/2 视频和 MPEG-4 Visual 裸流，也都能读出轨道与基本参数。章节和标签按各容器自己的写法读取（iTunes、ID3、Vorbis 注释、BWF bext 等）；蓝光 BDMV 播放列表可读时长与章节。

视频编码能认出 H.264、H.265、AV1、VP8、VP9、MPEG-1/2/4、ProRes、DNxHD、Theora、FFV1、VC-1、VVC、DV 等，音频编码能认出 AAC、MP1/2/3、AC-3、E-AC-3、DTS、TrueHD、FLAC、Opus、Vorbis、ALAC、WMA、PCM 等。

HEIF（含 HEIC）、AVIF 和 JPEG 2000 目前只按文件头识别容器。

媒体之外的周边文件由四个子包处理：`MaoDingA/moodiainfo/camera` 统一各家相机的拍摄参数，`captions` 读取字幕与章节内容，`timeline` 读取剪辑工程文件，`mhl` 核对交付包的哈希清单。

## 怎么用

库的入口是 `probe(reader)`：传入一个随机读取器，得到一份 `Report`。读取器有本地文件、内存字节和 HTTP Range 三种。

- [原生示例：读取视频分辨率](https://github.com/MaoDingA/moodiainfo/tree/main/src/examples/resolution)
- [Wasm 宿主示例](https://github.com/MaoDingA/moodiainfo/tree/main/src/examples/wasm_host)
- [JS 宿主示例](https://github.com/MaoDingA/moodiainfo/tree/main/src/examples/js_host)

命令行 `moon run src/cmd/main --target native -- a.mp4` 可以把结果输出成文本、JSON、CSV、HTML 或 XML；JSON 的形状由 `schema/report.schema.json` 描述。

命令行也可以做交付规范核对：`--spec specs/web_streaming_mp4_h264_aac.json a.mp4` 会按规范逐条列出通过和未通过的事实项，`specs/` 里有几份内置规范，自写的话格式在 `schema/delivery-spec.schema.json`。另外 `--compare a.mp4 b.mp4` 对比两份报告的字段差异，`--batch dir/` 盘点一个目录里各文件的容器与编码。

本地还有一套网页拖拽预检工作台：`bash web/build_wasm.sh && node web/serve.mjs` 后在浏览器里拖入文件即可查看参数、核对规范、比对与盘点，文件不上传。

## 许可证

Apache-2.0

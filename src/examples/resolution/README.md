# 读取视频分辨率

[示例源码](main.mbt)

随附的 [sample.mp4](sample.mp4) 是一段 2 秒的测试图，配有 440 Hz 纯音。

安装 [MoonBit](https://www.moonbitlang.com/) 后，在仓库根目录运行以下命令。无需安装 FFmpeg。

```bash
moon run src/examples/resolution --target native -- "src/examples/resolution/sample.mp4"
```

这段视频的输出是 `视频轨 #1：320 × 240 像素`。

要查看自己的视频，替换引号里的文件路径即可。每条有分辨率的视频轨占一行。读不到分辨率时，程序会给出提示。

## 查看完整媒体信息

```bash
moon run src/cmd/main --target native -- "src/examples/resolution/sample.mp4"
```

在文件名前加 `--json` 可以输出单个文件的 JSON 报告。

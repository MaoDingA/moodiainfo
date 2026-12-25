# 读取视频分辨率

[示例源码](main.mbt)

安装 [MoonBit](https://www.moonbitlang.com/) 后，在仓库根目录运行下面的命令。把 `video.mp4` 换成自己的文件路径，路径里有空格时要加引号。

```bash
moon run src/examples/resolution --target native -- "video.mp4"
```

程序逐行打印读到的各条视频轨的宽和高，例如 `320 × 240`。没有读到有效尺寸时会给出提示。

## 查看完整媒体信息

在仓库根目录运行仓库自带的命令行工具，可以直接查看一个文件的完整媒体信息：

```bash
moon run src/cmd/main --target native -- "video.mp4"
```

在文件名前加 `--json` 可以输出单个文件的 JSON 报告。

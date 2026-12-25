# AGENTS.md

MoodiaInfo：纯 MoonBit 的媒体文件技术信息读取库。只读元数据，不解码，不依赖 FFmpeg。

## 四条硬规矩

1. **纯 MoonBit。** 不链 C 库、不 FFI、不调外部二进制。
2. **动代码前先读官方 skill。** `moonbit-agent-guide`（<https://github.com/moonbitlang/skills>），按它的规则写。
3. **提交前四条命令全过。** CI 跑的就是这套，过不了不提交：

   ```bash
   moon fmt --check
   moon check --deny-warn
   moon check --deny-warn --target native
   moon test --target all
   ```

4. **提交附校验单。** 机检结果，加上对照官方 skill 的「必须遵守的规则」和「常见坑」逐条审 diff 的结论，写进提交说明。

## 用法

```bash
moon run src/cmd/main --target native -- a.mp4 b.wav
```

改完代码跑 `moon info && moon fmt`：更新接口文件并格式化。`pkg.generated.mbti` 只由工具生成，不手改。

工具链跟官方 latest。CI 红先 `moon info && moon fmt`，看是不是新版工具链改了生成物，再怀疑代码。

## 结构

源码和包内测试都在 `src/`（`moon.mod` 设 `source = "src"`，moon 只在 `src/` 下找包）；根目录放 `moon.mod`、`tests/` 工装、CI 和文档。

- `src/container.mbt`：`Container` 类型与 `label`。
- `src/sniff.mbt`：`sniff` 按文件头识别容器；`sniff_test.mbt` 是黑盒测试。
- `src/cmd/main`：命令行入口，只在 native 构建。
- 每个目录一个包（`moon.pkg`），顶层 `moon.mod`；代码按 `///|` 分块。

pre-commit hook 跑 `moon check`，`git config core.hooksPath .githooks` 启用。

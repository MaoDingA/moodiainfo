# 官方出处（MediaInfo 26.12）

| 东西 | 出处 | 版本 / 指纹 |
|---|---|---|
| CLI 的全部参数名 | `mediainfo --Info-Parameters`，用 `tests/oracle/install_mediainfo.mbtx` 装的二进制跑 | MediaInfoLib **v26.12**；输出 sha256 `f8569954f11bc9cfacff6bb2612531d748773689226732ea569f6075e2062650`；1825 个参数（General 360 / Video 399 / Audio 285 / Text 305 / Other 193 / Image 182 / Menu 101），94 个标 Deprecated |
| MediaInfoLib 源码 | <https://github.com/MediaArea/MediaInfoLib> tag `v26.12` | commit `063ffc875380424b894f5cc6d2781432a43c0113`；`Source/MediaInfo/MediaInfo_Config_Automatic.cpp` blob `970e203a5167fd20d48b1bba5a628eedee5b9199`（`MediaInfo_Config_DefaultLanguage` 里 1390 条英文名；`/String`、`*_List` 等变体是运行时拼的，所以 CLI 导出比源码表多） |
| MediaInfo CLI 源码 | <https://github.com/MediaArea/MediaInfo> tag `v26.12` | commit `ca59afe6e6abdacae9acf5c9ba01463eb8eee0b4` |
| 官方下载 | <https://mediaarea.net/download/binary/mediainfo/26.12/MediaInfo_CLI_26.12_Mac.dmg> | dmg sha256 `18b2943f…`（见 install_mediainfo.mbtx） |
| 「Supported formats」页 | <https://mediaarea.net/en/MediaInfo/Support/Formats> | 页面自标 *WORK IN PROGRESS, SOME DETAILS MAY BE WRONG*，只拿来对格式名，不拿它当字段来源 |

## 参数表不入库，现生成、核校验值

`--Info-Parameters` 的输出是上游文本（MediaInfoLib，BSD-2-Clause：再分发要保留版权声明和许可文本）。
本仓库不存这份全文：`moonx --experimental-policy tests/oracle/oracle.policy.json tests/oracle/oracle.mbtx official` 发现
`.oracle/mediainfo_26.12_Info-Parameters.txt` 不在，就用隔离安装的 26.12 二进制跑一遍写进去（`.oracle/` 被 `.gitignore` 的 `.*` 规则忽略），
再核 sha256 等于上表的值；对不上就拒——换了 MediaInfo 版本要先改 `oracle.mbtx` 里的 `official_sha256` 并重跑全部对照。
生成的 `official_fields.tsv` 也在 `.oracle/`，不入库。

手动复核（限权跑，在仓库根目录；先把策略里 `/ABS/PATH/TO/REPO` 占位换成本机仓库绝对路径——两份策略模板都不含真实路径）：

```bash
moonx --experimental-policy tests/oracle/install.policy.json tests/oracle/install_mediainfo.mbtx --check   # 已装的二进制：v26.12，sha256 对上
moonx --experimental-policy tests/oracle/oracle.policy.json tests/oracle/oracle.mbtx official             # 缺表就现生成并核 sha256；再全表 × 语料 × mapping 对账
```

`--Info-Parameters` 的 sha256 由上面第二条核对（表在时只核校验值，不在时现生成再核）；要手算就在策略外直接跑隔离安装的二进制
`.oracle/bin/mediainfo --Info-Parameters | shasum -a 256`，应等于上表的 `f8569954…`（只读本机二进制，不写仓库）。

只借名字做对照，不拷上游实现。输出按流类型分段（General / Video / Audio / Text / Other / Image / Menu），
每行 `参数名`，弃用的带 `: Deprecated`。MediaInfo 运行时才拼出来的键（`extra.*`、章节表的 `extra._HH_MM_SS_mmm`、
`Menu.@typeorder`）不在这份表里，工装单独处理。

## 上游文本不入库

参数表全文（`mediainfo_26.12_Info-Parameters.txt`，38 KB 上游文本）和由它派生的 `official_fields.tsv` **不入库**：
由 `oracle.mbtx official` 现生成并核 sha256（见上）。提交前核 `git ls-files | grep -c Info-Parameters` 为 0。

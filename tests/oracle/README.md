# tests/oracle — MediaInfo 26.12 对照工装

基线是 **MediaInfo 26.12**（2026-12-17 发布）。这里的所有东西只为回答一个问题：
同一批样本，MediaInfo 报得出的每个字段，我们报不报得出、对不对。
覆盖率是唯一的进度数字：**相等的字段数 ÷ 可验证的总字段数**。

MediaInfo 的字段名只出现在这个目录里（`mapping.tsv`、`expected/`、`report.md`），不进公开 API。

## 怎么跑

```bash
# 0. 前提：在仓库根先新建或确认已有普通目录 .oracle/（两份策略都把它列为可写根，必须是已存在的真目录、不能是链接，否则策略加载失败）。
#    安装器只支持 macOS（下载 .dmg，用 hdiutil 挂载、pkgutil 展开）；别的平台请自行把 MediaInfo CLI 26.12 二进制放进 .oracle/bin/ 并核 sha256。
# 1. 隔离安装 MediaInfo CLI 26.12 到 .oracle/（不入库；核 dmg / 二进制 sha256 和版本后才执行；不碰 /usr/local；需联网下载）
moonx --experimental-policy tests/oracle/install.policy.json tests/oracle/install_mediainfo.mbtx   # --check 只核已装版本；缺已核缓存就停，不发起下载时去掉策略里的 curl

# 2. 语料（tests/corpus，样本由语料维护者生成）：14 个 ffmpeg 自造样本，确定性可重跑
moonx --experimental-policy tests/corpus/generate.policy.json tests/corpus/generate.mbtx   # 生成 tests/corpus/samples/（需本机 ffmpeg）

# 3. 让 MediaInfo 吐 JSON，存成可审阅的对照件
#    先把 tests/oracle/oracle.policy.json 里 mediainfo 一项的 /ABS/PATH/TO/REPO 占位换成本机仓库绝对路径，再限权跑（在仓库根目录）；
#    oracle.mbtx 每次先核 MediaInfo 版本（26.12）再跑：
moonx --experimental-policy tests/oracle/oracle.policy.json tests/oracle/oracle.mbtx dump   # → tests/oracle/expected/<样本>.mediainfo.json
#    dump 先校验再写：--expected 只接仓库内相对路径（绝对、.. 段、冒号、反斜杠都拒），路径里每一级已存在的必须是普通目录，
#    不跟随软链；空语料、版本命令起不来 / 非零 / 没版本号、任一样本命令非零、输出不是 JSON、对照结构无效（expected_problem）都非零退出；
#    整批先取齐核对、再写，任一失败一份都不写、现有对照不动；目标位置已是目录 / 软链 / 特殊文件也拒。只保证写前校验，
#    不承诺断电 / 磁盘故障下已写一半的回滚。

# 4. 逐字段比
moonx --experimental-policy tests/oracle/oracle.policy.json tests/oracle/oracle.mbtx diff   # → tests/oracle/report.md + report.json
moonx --experimental-policy tests/oracle/oracle.policy.json tests/oracle/oracle.mbtx diff --sample h264_aac_mp4_faststart.mp4   # 只看一个，打到终端
moonx --experimental-policy tests/oracle/oracle.policy.json tests/oracle/oracle.mbtx diff --ours-json DIR   # 用已生成好的我们的 JSON（仓库外目录要加进策略 fs.read）
moonx --experimental-policy tests/oracle/oracle.policy.json tests/oracle/oracle.mbtx diff --corpus DIR --expected DIR --out FILE --json-out FILE   # 别的语料整表比：报告写到指定文件（仓库外要加进策略 fs.write），仓库默认的 report.md / report.json 不动；--out / --json-out 只改写哪里，不改任何比对
moonx --experimental-policy tests/oracle/oracle.policy.json tests/oracle/oracle.mbtx official  # 官方全表 × 语料 × mapping → .oracle/official_fields.tsv + 对账（表不入库，现生成）
moonx --experimental-policy tests/oracle/oracle.policy.json tests/oracle/oracle.mbtx explain   # 把 report.json 按分母逐项解释（也附在 report.md 末尾）
moonx --experimental-policy tests/oracle/oracle.policy.json tests/oracle/oracle.mbtx selftest  # 工装自测完整入口（有缓存或有能用的 26.12 程序时；没缓存也找不到能用的 26.12 时真实表、附表两项明示跳过）：失败/无效 JSON/漏轨/漏字段/待核/派生量不能虚增覆盖率；语料标识、含空格路径、对照件缺证与结构、样本表、dump 的路径规则与写前核对、diff 兜底前的版本闸、找 MediaInfo 不探 PATH、报告附表只读缓存、ISO 音轨两条时长规则（G 组 15 条）、映射补接四行、schema 1.1 新键换算、schema 1.2 容器层换算、核心表三处换算与 MPEG Audio 裸流播放时长窄门（H 组 34 条）、窄门兼容性（K 组 15 条）、坏值与缺值分开（L 组 14 条）、播放时长独立对比（P 组 15 条）、轨道配对（Q 组 14 条）、章节轨与可比 ID（R 组 16 条，含 R5 勘误输入）、轨种优先与 Other 子种（U 组 16 条）。**完整入口实跑 231 条全过（含真实官方表 1825 条目与附表缓存两项）；`--only-g` 子集 139 条。**
moonx --experimental-policy tests/oracle/only_g.policy.json tests/oracle/oracle.mbtx selftest --only-g  # 只跑 G+H+K+L+P+Q+R+U 组 139 条：纯只读（只读 oracle.mbtx 与 mapping.tsv 两个文件、不建临时目录、不起进程、不探 PATH、不写任何文件），给限权独立复核用
# 策略清单（两份都是 deny-by-default，按官方指南限权；fs 根按策略文件所在目录解析，必须是已存在的目录）：
#   oracle.policy.json：fs 只读仓库、只写 tests/oracle/ 和 .oracle/；env 只从宿主继承 PATH；process 只放行四项——mediainfo（本机仓库绝对路径）、
#     `false`、`echo`、`moon`；moon 只放行 `run src/cmd/main --target native -- --json` 这个精确前缀，别的 moon 子命令不起。
#   沙盒对程序路径只认字面串：oracle.mbtx 起子进程时把带目录的相对程序转成绝对路径，所以 mediainfo 那一项要写绝对路径（模板是占位，不含真实路径）。
#   两层提示要分清：dump 自己的失败提示（「…；没有写入」「诊断不进报告」这类固定说法）只写分类和退出码，不拼子进程原始输出；
#     越过策略时 moonx 沙盒自己会往 stderr 打一行 `Sandbox policy blocked file …: "<你给的相对路径>"`，那是运行时提示、回显的是你传的参数，
#     不是脚本输出，也不进报告——运行时提示可能带出参数，策略不为这个放宽，判断以脚本的固定说法为准。
#   仓库外的 --ours-json / --corpus 要在策略 fs.read 里加该目录（模板默认只读仓库）。
#   install.policy.json 给安装脚本用：fs 只读仓库、只写 .oracle/；env 同样只继承 PATH；curl / hdiutil / pkgutil 按名字放行，mediainfo 按相对路径 .oracle/bin/mediainfo 放行；
#   装到别的目录（--dir X）时要把 X/bin/mediainfo 加进 allow、X 加进 fs.write。安装脚本不去除任何系统标记，策略里不需要 xattr。
# 输出路径：--expected 只接仓库内相对路径，仓库外的写入前就拒；--ours-json / --corpus 可在仓库外（只读），报告里一律写成 <path>
# 怎么找 MediaInfo（工装不自己遍历 PATH——限权沙盒下探宿主目录会被拦、原始异常还会带出本机路径）：
#   --mediainfo 显式给的优先 → 仓库内隔离安装的 .oracle/bin/mediainfo（存在且是普通文件才拿来当候选；普通文件不等于一定能执行，
#     没执行位、被策略拦、版本不对都算没用，真用的时候由版本闸判）→ 裸名 "mediainfo" 交给宿主 PATH 和策略放行。
#   找的时候不起任何程序，真要用时才跑；起不来 / 退出码非零 / 没版本号 / 不是 26.12 都由版本闸拦成固定说法，不会静默换别的版本。
#   各子命令的表现取决于「缓存在不在」和「有没有能用的 26.12」（隔离安装的 .oracle/bin/mediainfo 或 --mediainfo 显式带目录的，真用的时候起得来、版本对才算；裸名还要策略放行）：
#   selftest：有缓存就核缓存（完整入口，含真实表与附表实跑）；没缓存但有能用的 26.12 就现生成缓存再核；
#     没缓存又找不到能用的 26.12 → 「真实官方表」和「附表缓存」两项明示跳过、不算通过；缓存坏了 → 明示「校验不过」并判失败（不替换）。
#     完整入口实跑 231 条全过（真实表与附表缓存两项在内）；--only-g 子集 139 条。
#     `selftest --only-g`：只跑 G+H+K+L+P+Q+R+U 组（ISO 音轨时长 15 条 + 映射补接 34 条 + 窄门兼容性 15 条 + 坏值与缺值分开 14 条 + 播放时长独立对比 15 条 + 轨道配对 14 条 + 章节轨与可比 ID 16 条 + 轨种优先与 Other 子种 16 条 = 139 条；映射补接组的 34 条里含 schema 1.1 十个新键的换算 6 条、schema 1.2 容器层事实的换算 3 条、核心表三处换算 3 条与 MPEG Audio 裸流播放时长窄门 3 条），不建临时目录、不起进程、不写文件——配 `only_g.policy.json`（只读两个文件）做限权独立复核。
#   只有真要用 MediaInfo 又找不到能用的 26.12 时，dump、缺对照的 diff、没缓存的 official 才非零退出——固定说法、旧件不动；
#     已有能用的 26.12 时三者照常：dump 现跑生成对照、缺对照的 diff 过版本闸后兜底、没缓存的 official 现生成缓存。有缓存的 official 只核缓存 sha256、不碰程序。
#   diff / explain 的附表只读现成缓存，不探 PATH、不起 MediaInfo、不写缓存。缓存有效（sha256 对得上）时，diff 在固定 14 份样本、默认命令、
#     对照齐全、同一版本 26.12 下生成的 report.json / report.md 与入库报告逐字节同；explain 只把 report.json 的附表说明打印出来、不写报告。
#     没缓存时 diff 的 report.json 仍逐字节同，report.md 只在「官方表计数」一句和「官方参数表对账」一节写「未生成」；
#     缓存坏了（sha256 对不上）写「sha256 对不上」、不当有效、缓存原样不替换——有效 / 缺失 / 损坏三种报告分开看。
#   工装和安装脚本都没设统一超时：子进程卡住就会跟着卡（命令返回前不会超时中断）。
```

从干净检出复现（只要 moon 0.1.20261218 / moonc rc3 及以上的 moonx、本机 ffmpeg、隔离安装的 MediaInfo 26.12；策略里的 mediainfo 占位按上面填好）：

```bash
moonx --experimental-policy tests/oracle/install.policy.json tests/oracle/install_mediainfo.mbtx --check   # v26.12，sha256 对上
moonx --experimental-policy tests/oracle/oracle.policy.json tests/oracle/oracle.mbtx selftest  # 完整套件（有缓存或有能用的 26.12 程序时；没缓存也找不到能用的 26.12 时真实表、附表两项跳过）。**完整入口实跑 231 条全过；`--only-g` 子集 139 条全过。** 不需要语料
moonx --experimental-policy tests/oracle/oracle.policy.json tests/oracle/oracle.mbtx official  # 现生成官方参数表（核 sha256）→ 对账
moonx --experimental-policy tests/corpus/generate.policy.json tests/corpus/generate.mbtx   # 14 个样本（sha256 可复现）
moonx --experimental-policy tests/oracle/oracle.policy.json tests/oracle/oracle.mbtx dump && \
  moonx --experimental-policy tests/oracle/oracle.policy.json tests/oracle/oracle.mbtx diff
```

反例就是 `selftest` 里的合成样本：我们的 JSON 整个没有 / 命令退出 1 / 输出不是 JSON / 少一条轨 / 少一个字段 / 轨道类型错位 /
没登记的键 / 待核字段 / 派生量缺依据——每一种都只会让相等变少、缺口变大，覆盖率不会虚高。

第 4 步默认用 `moon run src/cmd/main --target native -- --json {file}` 拿我们的 JSON（src/cmd/main 的实际参数）；命令跑不起来或输出不是 JSON，这个样本的全部可比字段记**未接通**（进分母，和正常漏报分开列，见下文「未接通 vs 正常漏报」），待核的仍记待核，不假装通过。

## 文件

| 文件 | 内容 |
|---|---|
| `mapping.tsv` | MediaInfo 字段 ↔ 我们的 JSON 路径，每行一个字段：类别、层级、转换规则、是否进分母、理由 |
| `checklist_<类>.tsv` ×7 | 容器 / 视频 / 音频 / 字幕 / 章节 / 标签 / 输出与接口 七类清单，分核心和长尾，做完一项勾一项 |
| `expected/` | MediaInfo 26.12 对语料每个样本的 JSON 原样输出（`@ref` 只有文件名） |
| `report.md` / `report.json` | 最近一次 diff 的报告：覆盖率、漏报、差异登记、多报、未验证 |
| `oracle.mbtx` | 工装本身，MoonBit 脚本、只用标准库（dump / diff / official / explain / selftest）；`oracle.policy.json` 是官方限权策略（只读仓库、只写 tests/oracle/ 和 .oracle/；只放行 mediainfo、`false`、`echo` 和精确前缀的 `moon`）；`only_g.policy.json` 是 `selftest --only-g` 的只读策略（只读 `oracle.mbtx` 与 `mapping.tsv` 两个文件、零写、零进程、零环境），供限权独立复核 |
| `official/SOURCES.md` | 官方出处、tag、指纹、再分发条件、再生成命令。**参数表全文不入库**（上游文本，BSD-2-Clause），`oracle.mbtx official` 用隔离安装的二进制现生成到 `.oracle/` 并核 sha256 |
| `.oracle/official_fields.tsv`（不入库） | 官方全表每个参数：语料出现次数、是否已映射、类别、层级（核心 / 长尾 / 未定）、状态 |
| `install_mediainfo.mbtx` | 隔离安装脚本（`install.policy.json` 限权），版本和 sha256 钉死；只装仓库内目录，已有安装不覆盖；已有二进制先核 sha 才执行（sha 对但没执行位也不改权限）、路径有软链不装、分段 / 缓存 / `.new` 遇同名软链或目录一律拒不覆盖、分段拼到独占临时文件核过 sha 才发布成正式缓存名、挂载 / 展开只用本次独占的私有目录、展开完立刻卸载再做别的、不删不改任何已有文件、挂载失败即停、卸载失败留挂载点并点名、新二进制核过 sha 才给执行位、不去除系统标记 |

## 计数规则（写在 `mapping.tsv` 的 `status` 列；按口径校正后的分母）

进分母的只有 `map` 和 `pending` 两类行。覆盖率 = 相等 ÷ (相等 + 不同 + 漏报 + 待核 + 未接通)。

- `map`：可核验的技术事实，**不管是直接读的还是派生的、不管我们现在有没有输出**，都在分母里。
  MediaInfo 报了、我们也报且相等 → 相等；值不同 → 不同；MediaInfo 报了、我们没有 → **漏报**。
  派生量（显示比、音频帧率、末帧时间码、压缩方式）由工装按我们的字段算（`convert` 列），依据字段缺了就记漏报，不冒充。
  客观布局属性（`IsStreamable` = moov 在不在 mdat 前）同样进分母。
- `pending`：MediaInfo 报了、含义还没核清（`TimeCode_Stripped` 的标志位、`Sampled_Width/Height` 在 clap 场景的区别）。
  **进分母、记待核、永远不给相等**——可见缺口，防止满分虚高；不是「无样本」。
- `out_of_scope`：不进分母，理由分五类写在表里：①文件系统派生（后缀、文件时间戳）；②完整性检查（`ConformanceErrors`、
  `IsTruncated`——项目立项时裁掉的超越项，不扩项）；③MediaInfo 标注自己从哪读的（`*_Source`）；④同一事实已在别处进分母
  （General 里的镜像字段、PCM 的 Endianness/Sign 并入 codec 名、显示版、由 codec_id 唯一决定的 avcC/hvcC）——不重复计；
  ⑤结构信息（数组顺序、两条 Menu 轨的序号）。
- `unverified`：没样本，单列，不进分母。
- 未接通 vs 正常漏报：我们的 JSON 整个拿不到（命令失败、不是 JSON、CLI 没接）→ 每个可比字段记「未接通」；
  我们的 JSON 有、字段没有 → 「正常漏报」。两种都进分母，报告里分开列，缺口在哪一层一眼能看出。
- 多报：我们有、MediaInfo 没报，不进分母，单列。
- 官方全表里没映射的参数层级记「未定」，不默认长尾——参数名看不出属于哪种格式，等样本出现再按格式范围归核心 / 长尾。
  语料里出现、映射没登记的键（守门抓到的）也记「未定」并按漏报计。

## 字段清单从哪来（全表，不是语料出现过的键）

- **全表**：MediaInfo 26.12 二进制自带的 `--Info-Parameters` 导出，`official/mediainfo_26.12_Info-Parameters.txt`，
  1825 个参数（General 360 / Video 399 / Audio 285 / Text 305 / Other 193 / Image 182 / Menu 101，94 个 Deprecated）；
  源码锚点和指纹在 `official/SOURCES.md`（MediaInfoLib tag v26.12 = `063ffc87…`）。`oracle.mbtx official` 先核这份导出的 sha256，再生成
  `official_fields.tsv`：每个官方参数 → 语料上出现几次、是否已映射、类别、层级、状态。
- **语料实际输出**：14 个样本上一共出现 154 个不同的 (流类型, 键)。`mapping.tsv` 以它们为「已映射」的底，
  再对照全表：有样本没映射的键在 diff 时**按漏报计**（category=unmapped，进分母）——这轮守门逻辑抓到了 4 个漏登记的键
  （`FrameRate_Minimum/Maximum`、`Text.StreamSize`、`Other.ID`），已补进映射；现在语料里的键全部登记，unmapped = 0。
- 全表里有 **1666 个参数语料没出现**（`unlisted_no_sample`）：长尾积压，等有样本再验，不进分母。
- MediaInfo 的 JSON 键名和参数名个别不同（`Channel(s)` → JSON 里叫 `Channels`），工装里登记为别名。
- MediaArea 的「Supported formats」页面自标 *WORK IN PROGRESS*，只拿来对格式名。
- 章节的键格式：MediaInfo 把章节放成两条 `@type=Menu` 的轨（`@typeorder=1` 是章节轨本身，`2` 是章节表），
  章节表是 `extra._HH_MM_SS_mmm` 键 → 标题。在本地用 ffmpeg 造的 2 章节 MP4/MOV 上核过（样本不入库；造法：ffmetadata 写两章，`-map_metadata 2`）。

## 分母怎么对账

`oracle.mbtx diff` 把对账表附在 `report.md` 末尾（`oracle.mbtx explain` 单独打）：

- **进分母**（map + pending）：每行列出在语料上可比多少次。现在核心 546、长尾 363、未定 0、合计 909（当前实测：待核 21、未接通 0）。
- **out_of_scope 24 行**（官方表里有名字的 18 + 运行时动态键 6），按五类理由列全；之前报的 31 与 36 的差别也是这个：
  `oracle.mbtx official` 只数官方表里有名字的行，mapping 里的 extra.* / @typeorder 不在那份表里。
  `Menu.StreamOrder`、`Menu.@type` 两条和通配行（`*.StreamOrder`、`*.@type`）重复，已删——留着会让 Menu 轨的 @type 比两次。
- **四个口径分开数**（`oracle.mbtx official` 和报告末尾都有）：官方参数条目 1825 = 被规则覆盖 159 + 没规则 1666；
  映射规则 168 = map 141 + pending 3 + out_of_scope 24；覆盖条目的规则只有 153 条，差 6 是通配规则 `*.StreamOrder`
  一条管了七个流类型；动态键 15 条规则覆盖 0 个官方条目；语料观测 154 个不同的键 / 1032 次。
  之前报的 72+60+19+3+1666=1820 少了 5，就是把「规则数」和「条目数」混在一起加；覆盖率分母 909 不受影响
  （它按样本 × 规则 × MediaInfo 报了的字段数，是另一套账）。
- **pending 3 行 = 21 次**：`TimeCode_Stripped` ×1、`Sampled_Width/Height` ×10+10。之前报 23 次是多算了 2 次
  （旧逻辑在 MediaInfo 没报的样本上也记了未验证）。
- **na 1079 次（当前实测；无 JSON 输出时是 1132）**：MediaInfo 在该样本上没报这个字段，既不算相等也不算漏报。
- **官方有而语料没出现 1666 个**，层级未定，不进分母。

### 历史基线与当前分母（同一批 14 个样本；前两行仅为历史）

| 版本 | 口径 | 核心 | 长尾 | 合计 |
|---|---|---|---|---|
| 历史：第 1 轮基线（无 JSON 输出） | 只按语料出现的键映射，31 项排除、6 项未验证不进分母 | 0/521 | 0/313 | 0/834 |
| 历史：官方全表守门（无 JSON 输出） | 语料出现未登记的键按漏报计，补 4 个键；章节键改正 | 0/522 | 0/318 | 0/840 |
| 当前口径分母 | 口径校正：11 项技术事实回归分母（显示比、音频帧率、末帧时间码、压缩方式、IsStreamable、色彩描述存在、MuxingMode、章节轨/时间码轨的时间戳）、3 项改待核进分母、未映射键层级「未定」 | 546 | 363 | 909 |

历史基线记录保留不改（仅为历史，不是当前成绩）；口径变化只把之前被排除的事实请回分母，覆盖率不会因为改口径而变高。

## 历史结果（2026-12-23，无 JSON 输出时的基线；仅为历史）

- 语料 14 个样本（`tests/corpus/samples`，按 generate.mbtx 重生成 sha256 相同）。
- 当时我们的 CLI 还不会出 JSON：**核心 0/546、长尾 0/363、合计 0/909**，14 个样本全部「未接通」，888 个字段记未接通、21 个待核——漏报基线，**仅为历史**。

## 当前实测（本次候选，2026-12-25）

- 真实默认命令连续两跑，`report.md/json` 由 `oracle.mbtx diff` 生成、未手改：**核心 317/546、长尾 1/363、合计 318/909**，
  未接通 0，待核 21，多报 39，不可比 1079；差异与漏报逐行见 `report.md`。
- 当前差异不归因、只列数。码率——正式对照里码率行共 36 行：**相等 28**（视频轨 9、音频轨 9、文件总码率 10），
  **不同 6**（全在两份分片 fMP4：音轨 MediaInfo 69000 / 我方 69734，视频 308437 / 308441，
  总码率 fmp4_frag.mp4 388504 / 388450、fmp4_sep_moof.mp4 388757 / 388703），**漏报 2**（字幕轨一条、截断音轨一条，见下）。
  字幕轨码率：映射接我方 subtitle 轨 `bitrate`（新版 14 件实测 64 = MI 64，记 equal；只按 MI Text 轨配我方 subtitle 轨，不串别的轨）。
  映射补接（四行，只接我方 JSON 已有的事实、不改产品），**全部经 compare_row 窄门、只在可靠 ISO 轨上改判，显式值优先，其余保根原判定**：
  `Video.FrameCount ← track.sampling.samples`（窄门：容器 isobmff ∧ kind=video——ISO BMFF 视频轨一个 sample 就是一帧，规范定义；非 ISO / sampling 为 null 记漏报不猜）；
  `Other.Format`（mapping 行仍接 `track.codec`；窄门：容器 isobmff ∧ kind=timecode ∧ codec_id=tmcd ∧ 显式 codec 为 null 时临时接 codec_id，text_map 后对 MI "QuickTime TC"；
  显式 codec 有值优先；非 ISO / data 轨 / codec_id≠tmcd 保 track.codec=null → missing）；
  `Other.FrameRate`（mapping 行仍接 `track.frame_rate`；窄门：同上可靠 tmcd 轨 ∧ 显式 frame_rate 不可分辨〔缺 / Int / den 0〕时临时接 timescale 走 tc_rational——与 FrameRate_Num 同源；
  显式 frame_rate 可分辨则优先比对；非 ISO / 非 tmcd 保 track.frame_rate → missing）；
  `Text.BitRate ← track.bitrate`。
  **不接**：`FrameRate_Mode ← sampling.constant_interval`（那是解码间隔是否固定，不是呈现 CFR/VFR）、`Audio.SamplingCount/FrameCount/FrameRate ← audio.samples`
  （新版 14 件音轨 samples 全是 null，且 MI 的 SamplingCount 88200/89214 与源时长 89224 不同一口径）、日期与应用名（我方无字段）。
  selftest H 组 34 条覆盖四行正反例、schema 1.1 新键换算与 schema 1.2 容器层换算与核心表三处换算、MPEG Audio 裸流的播放时长窄门、schema 1.4 的 MPEG-2 首 GOP 两键与 GXF 时间码轨两格（closed_open / SMPTE TC / media_type 去前缀）；K 组 15 条覆盖窄门的兼容性（显式 frame_rate / codec 优先、matroska / MXF 非 ISO 不接、kind=data 不接、codec_id≠tmcd 不接、零分母、非目标零变化）；
  **L 组 14 条（后续修订）覆盖坏值与缺值分开**：显式 frame_rate den 0 / 整数 / 字符串 → pending（不借 timescale 判 equal）；MI 无值时仍 na；缺键 / null 正控回退 tc_rational；显式 50/2 约分后与 MI 25/1 同源 equal、显式 24/1 对 MI 25 时 FrameRate 与 Num/Den 三行同源 diff；
  非 ISO（riff / matroska）+ tmcd 轨和 ISO 非 tmcd 轨的 Num/Den 不得经 fps 第二次回退误判；显式 codec 数字 / 对象 → Format pending；非时码 / 音频 / 视频 / 字幕行逐行不变。
  **K1b 勘误**：原断言「den=0 坏值 → 回退 tc_rational → equal 25.000」把坏值当缺值，是错误预期；改为严格 pending，原版（M2 原件）失败记录留 验证记录/04_firstfail。
  **P 组 15 条（后续修订）覆盖播放时长独立对比**：M3 的 `duration_ms_iso` 分支要求 mapping 路径 `track.duration` 存在才接播放值——源时长缺键 / null 时播放值被跳过，`Audio.Duration` 记 missing（漏比）。修复只去掉这一个前置条件（实现 diff 恰一行）。P7「无编辑表」措辞勘误：只是输入 `playback_duration` 键缺，工装看不到 elst，不推断编辑表。
  **Q 组 14 条（后续修订）覆盖轨道配对**：M4 的 `compare_sample` 用**全局下标**配对（MI 非 General 轨在 `mi_media` 里的位置直接索引 `our_tracks`），不看轨种、不看 ID——串种、顺序互换、同形轨、漏首轨都会错认。
  修法 `pair_tracks`：① 只在同种之间配（MI `@type` ↔ 我方 `kind`：video↔Video、audio↔Audio、subtitle↔Text、timecode/data/chapter↔Other）；② 种内按「可比且两边都唯一」的 ID 一一配（MI `ID` 字符串、我方 `id` 整数转十进制；复合 ID 原样不拆）；③ 剩余按种内实际出现顺序；④ 一条我方轨只用一次；⑤ ID 冲突退顺序不硬配；⑥ 我方多出的轨不产 extra 行（分母不膨胀）。
  反例：MI 只 Audio / 我方只 video（同 ID 同时长）→ missing 不串种（Q1/Q1b）；MI [Video, Audio] 我方漏首轨只剩 audio → Audio 能比（Q2）；顺序互换各自正确（Q2b）；同形音轨 ID 均 1 先等后异（Q3）；同种异 ID 互换按 ID（Q4）；同 ID 异种按种+ID（Q5）；重复 ID 退顺序（Q6）；缺 ID 按顺序（Q7）；双缺 na（Q8）；我方多轨不膨胀（Q9）；通配行 `*@type` 也按种（Q10）；配对后 ISO 时长规则仍生效（Q11）；分母逐例核（Q12）。
  **G7 勘误**：原断言「容器 ISO 但轨 kind=data → Duration diff」是全局下标把 data 轨错配给 Audio 行的产物；按种不配后正确结果是 Duration missing、Source_Duration missing。原版失败留 `m4_original` + `验证记录/05_prefail`。
  **R 组 15 条（后续修订）覆盖章节轨配对 + 可比 ID 不冲突 + 多余轨诊断**：
  ① M5 的 `mi_type_of_kind` 把 chapter 归 Other，但 mapping:32 写的是 **Menu→chapter** → Menu 组配不到我方 chapter 轨，章节轨 codec 与通配 `@type` 丢配（完整入口 F2 四条在 M4 过、M5 丢两条），且 chapter 挤进 Other 组抢 timecode / data 的位。修：chapter→Menu。章节表伪轨（Menu `@typeorder=2`）不当实轨、不进通配、不抢 Other（R11）。
  ② 澄清令：**可比 ID 不可冲突**——参考给唯一数字 ID 且本组能按编号对应时，若缺了某一条，不得拿无编号或另一个明确不同编号的轨补位得分（R8：参考 A2/A3 对我方 [无ID, a3] → a3 equal、A2 missing；R8b：参考 A2/A3 对我方 a7/a8 时长全对 → 两行 missing）。M5 的第③步「剩余按顺序」会补位，修为：**MI 侧无可比唯一 ID 的轨才走顺序配**（任意未用轨）；有唯一 ID 而缺号的保持 None。MI 全无 ID 的格式仍按顺序（Q7 / R9b 不误伤）；重复 ID / 复合串 ID 判「不可比」走顺序（Q3 / Q6 / R12 原语义不变）。
  ③ R1–R4 = 完整入口 F2 四断言**原样挪到 only-g 可达处**（期待一字不改）；完整入口那四个 push 删掉不重复计数，夹具留给 F3 / F4。
  ④ R10：MI 两轨我方漏一轨多一轨 → 缺轨 missing、多余轨不产 extra 行、分母不膨胀（Q9 口径不变）。多余轨的「匹配诊断」出口：现有 RowResult 无此字段，**不新增对外格式**——如实记观察（README 区说明），留待定夺。
  反例：Other 内 timecode/data 不互顶（R5）；同种同值唯一 ID 相异按 ID（R6）；四种混排全乱序（R7）；缺 ID 插前面（R9）；分母核（R13）。
  **R5 勘误**：夹具的两条参考若都写成 `Type=Time code`（上游原件 5191–5194 行），不能证明「timecode 与 data」不互顶。现在的夹具第二条是 `Type=Other`（非时码），并带**结构断言**两边 `mi_kind=[timecode, data]`；ID 行断言不变。R 组 16 条。
  **U 组 16 条（后续修订）覆盖两处共用根因**：
  ① **配对先按明确轨种，种内只认唯一可比纯数字编号**：`track_id_text` 改为只认纯数字——复合串（`189-128`、`1-Material`）、空串、缺键都算「不可比」→ 走种内顺序（旧版工装把它们当可比 ID 硬配，配不上就整轨 missing：proof2 T1/T2/T2c 坐实）。MI 有唯一数字号却找不到同号 → **不补位**（第 46 次澄清令保留）；复合串 / 缺号 / 重复号不可据以硬配，剩余同种按出现顺序逐条用一次；ID 原样比较（`189-128` 与 `189` 不同号，不截断、不按时长 / 编解码挑轨）。
  ② **Other 组按 `mi_kind` 分 timecode / data**：两条轨子种不同就不进同一候选池——②③ 两步都加子种守卫；无同子种候选 → None（missing），分母不虚增。通配行与带类型行同策略（都走 `pair_tracks`）。
  | 断言 | 场景（合成） | 期望 |
  |---|---|---|
  | U01 | MPEG-PS Audio `ID="189-128"` ↔ 我方 audio 189 | ID diff 不伪等；Format / Duration equal；通配 equal |
  | U02/U02c | MXF Other `1-Material`/`1-Source` ↔ timecode 1/1（`package_role` 轨下、配对不读） | ID diff×2；Duration 顺序 equal；互换后各 diff（异值不假等） |
  | U03 | Other 无号反序 [tc 2.0, data(Type=Other) 3.0] ↔ [data4, tc3] | 按各自种类对齐：Duration / 通配各 equal；`Other.Type` 第二行如实 diff（`tc_type` 表未登记 `Other`） |
  | U04a/U04b/U04c | 同号异种：号对种对 / 号反种反 / MI 侧同号异种 | U04a 各 equal；U04b 两行 missing（不错用同号异种）；U04c MI 侧重复号不可比 → 各按种类顺序 equal |
  | U05 | 只有 data 对 Time code（同号同时长） | Duration / 通配 / Type / ID 全 missing（不得以相等时长得分） |
  | U06 | 双时码对一时码一数据 | tc3 equal；tc4 missing（不冒配 data4）；分母恰 2 |
  **U04c 文案勘误**：断言名写「同号异种算重复」——代码实际按**子种分别判唯一**（tc ID3 在 timecode 子种内唯一、data ID3 在 data 子种内唯一），两条各自可按号配到同子种同号的我方轨；U04c 实测两行 equal 正是这个结果，不是「重复退顺序」。名字不改（断言体与结果一致），以此说明为准。
  **K8b-2 勘误**：旧断言「K4 kind=data 除 Type/@type/Num/Den 外逐行同」的前提是 data 轨顶了 Time code 轨的位（ID/Duration/FrameCount 仍 equal）。新口径下 MI Time code 轨配不到我方 data 轨 → 这三行应为 **missing**。本副本改为显式断言三行 missing + 其余排除行外逐行同（新增 `rows_equal_outside_h_extra`，原三参入口转调、其它 31 处调用零改）。
  两行各自按实际值判、compare_row 的 extra / na / pending 分支不改：源缺键 / null + 播放 2.000 → Duration equal 2.000、Source_Duration missing；播放 2.023 ≠ MI 2.000 → diff；播放有效零 → equal 0.000（零合法）；播放不可辨 → Duration pending（原口径）；非 ISO（riff / matroska）与非音轨不接；MI 无值 + 我方播放有效 → Duration **extra**（多报单列、保留值）；MI 无值 + 我方源有效 → Source_Duration extra；双方全缺才两行 na。初版 P4/P5b 写成「两行 na」是错的，按 compare_row 原分支校准，初版失败留 验证记录/04/05。
  时长——MediaInfo 的 `Audio.Duration` 是**播放时长**（按有效编辑表在影片时间线上的总长），`Source_Duration` 是**源时长**（mdhd）；
  我方 `track.duration` 是源时长、`playback_duration` 是播放时长。映射（`duration_ms_iso` / `duration_ms_iso_src`）只在**可靠 ISO 音轨**上改判（前提：该 MI Audio 轨已按 Q 组规则配到我方 audio 轨——配不上就是 missing，不借别种轨）：
  容器 `kind=isobmff` 且轨 `kind=audio`，且对应时长 `{units, timescale}` 可分辨（timescale > 0、units ≥ 0）时，Duration 换 `playback_duration` 比、
  Source_Duration 临时接 `track.duration` 比；ISO 音轨但播放时长不可辨（null / 坏时间基 / 负值 / 缺键 / 旧 schema）→ Duration 记**待核**（进分母、不给相等，
  源恰等于 MI 播放与源异同权，不拿源顶替）；非 ISO 容器 / 非音轨两条规则都维持原判定（Source_Duration 根未映射，MediaInfo 没报就 na、报了就 missing）。
  判据只认结构事实，不按时长值选字段。selftest G 组 15 条合成用例覆盖这些分支；H 组 34 条覆盖映射补接四行的正反例、schema 1.4 首 GOP 两键与 GXF 时间码轨两格、schema 1.1 十个新键的换算（布尔 0/1、MPEG 版本归一值 2.5、Layer 文本、AAC profile 名、矩阵 Default / Custom、帧数整除）、schema 1.2 容器层事实的换算（声道位置 / 布局串、显示比半进位）、核心表三处换算（容器编解码 ID 十进制、MXF 时间码轨 ID-角色、PCM 族匹配）与 MPEG Audio 裸流的播放时长窄门（缺失 / 错值 / 错误轨 / 零分母 / 非 tmcd / 非目标零变化）；K 组 15 条覆盖窄门兼容性（显式值优先、非 ISO / data 轨 / 非 tmcd 不接）；L 组 14 条覆盖坏值与缺值分开（显式坏值 → pending、缺 / null → 回退、三行同源、fps 回退只认 ISO tmcd）；P 组 15 条覆盖播放时长独立对比（源缺键 / null 不漏比、零合法、MI 无值走 extra / na、非 ISO / 非音轨不接）；Q 组 14 条覆盖轨道配对（按种 + 唯一 ID + 顺序，不串种、不错认、同形不复用、分母不膨胀）；R 组 16 条覆盖章节轨（chapter→Menu）、可比 ID 不冲突（缺号不补位、无 ID 走顺序、重复 ID 原语义）与 R5 勘误输入；U 组 16 条覆盖轨种优先（Other 内 timecode / data 分池）与纯数字可比 ID（复合串 / 缺号 / 重复号不硬配）。`selftest --only-g` 可单独只读复跑八组（136 条）；完整入口本轮未执行、总数未核。
- 未测：真实联网下载（本轮全部离线、用已核 sha 的本地缓存）；安装脚本的挂载窗口内异常、私有目录删不掉两种离线注入；
  mdat `size=0` 非尾、实拍素材、macOS 以外平台重跑。`trunc_mdat_last_byte` 的音轨码率为空（载荷截断），记漏报。
  dump 写到一半失败（磁盘满 / 断电）没注入，只保证写前校验、不承诺回滚；语料目录里指向普通文件的软链会被当普通样本读进去。
  策略模板只限脚本自己的文件访问，不隔离子进程（官方指南：策略只授权子进程，子进程本身的权限由宿主控制）——
  MediaInfo 能读到哪由宿主决定，所以只用可信的样本和程序；这条本轮没改。
- 工装自测 `oracle.mbtx selftest`：**完整入口实跑 231 条全过**（有缓存与隔离安装的 26.12 程序时含「真实官方表」与「附表缓存」两项；没缓存又找不到能用的 26.12 时这两项明示跳过不算通过；缓存坏了判失败、不替换）；`--only-g` 子集 139 条全过（G15 / H34 / K15 / L14 / P15 / Q14 / R16 / U16）；命令失败、输出不是 JSON、文件不存在、漏轨、漏字段、轨道类型错位、没登记的键、
  章节表、待核、派生量缺依据、四口径对账加总、重复规则 / 多覆盖反例；另加的回归：语料标识、命令模板拆词、路径脱敏、
  对照件缺证判定、对照件名核对、对照件结构（General 按原串精确匹配、首尾空白与重复都拒、未知类型保留）、
  失败说明不拼原始输出、标签、默认路径里的 `./` 与重复斜线、样本表读取、目录入口不抛原始异常、`--sample` 名字回显、
  我们的 JSON 位置是目录、自测临时件清理与「删不掉会被抓到」，前一类反例每一种都只会让相等变少、缺口变大；dump 写前检查另加 5 条：
  `--expected` 路径规则（绝对 / 父级 / 冒号 / 反斜杠拒，`./` 前缀与带空格目录放行）、单份对照合格判定（退出码非零 / 非 JSON /
  结构无效都不合格、原因不含原始输出）、写前核路径各级（带空格目录放行，一级是普通文件 / 悬空软链拒）、写前核目标文件
  （不存在 / 普通文件放行，同名目录 / 悬空软链拒，哨兵与前一项未动）、这些临时件逐个清掉——这 5 条核的是不写坏件，不影响分数。
  diff 兜底前的版本闸再加 3 条：版本查询失败（非零 / 起不来）或版本不是 26.12 不兜底、26.12 放行；对照件在就不碰 MediaInfo
  （没有 MediaInfo 也取得到对照，缺对照又找不到能用的 26.12 只给固定原因）；这两条用的临时件逐个清掉——同样不影响分数。
  找 MediaInfo 再加 3 条：仓库内隔离安装的（存在且是普通文件）才拿来当候选——普通文件不等于一定能执行，起不起来、版本对不对真用的时候由版本闸判；
  不存在 / 目录 / 读不了都当没装、不抛原始异常，找到的要么是它要么是裸名，不探宿主 PATH；裸名不当作已有程序（没程序又没缓存时真实表跳过、不起程序）；临时件逐个清掉。
  报告附表再加 3 条：只读现成缓存——不在报「未生成」、坏文件报「sha256 对不上」且不当有效也不替换（文件原样），两种都只给固定原因；
  有缓存时只读那份就解出 1825 个条目、不生成不改写（没缓存时这一项明示跳过、不算通过）；临时件逐个清掉。
  diff / explain 在没缓存的副本里实跑过（固定 14 份样本、默认命令、对照齐全）：找不到能用的 26.12 和有能用的 26.12 两种都不起 MediaInfo、不写缓存、零沙盒拦截，
  report.json 和有有效缓存时逐字节同，report.md 只在「官方表计数」一句和「官方参数表对账」一节写「未生成」；缓存坏了写「sha256 对不上」、缓存原样不替换；
  official 在有能用的 26.12 时现生成缓存，找不到时非零退出。
  自测全程只删本次独占创建的临时件（不递归、不预删）；任何一个真的删不掉都点名留下并计为自测失败（非零退出）。
  dump 另在隔离副本用「命令结果替身」做过端到端注入（坏样本在中间 / 在末项、结构无效 JSON、版本命令非零但输出带版本号、
  目标位置是软链 / 同名目录、路径里一级是软链目录、写根之外），全部非零退出、整批不写、哨兵与前一项未动、诊断里没有原始输出和本机路径；
  替身只在副本里替换命令结果，判断与退出逻辑没动，没伪造系统程序、没扩策略。
- 报告可复现：同一棵树、同一批输入限权重跑 `diff` 两次，`report.md/json` 逐字节相同；入库的 `report.md/json` 是在隔离副本里用默认命令双跑生成、未手改。
  原始 stdout/stderr、编译器诊断、本机路径一律不进报告：命令失败只写固定分类和退出码（有编译器诊断 → 「CLI 编译不过」；
  没输出 → 「没有输出」；其它 → 「命令失败」），不拼原始输出、不猜根因；备注里的路径换 `<path>`（常见根目录与 Windows 盘符路径，空格延续段一并换掉）；
  语料标识：默认相对路径（含 `./`、重复斜线、结尾 `/`）写「仓库内默认语料」，别的只写「自定义语料目录」、不回显路径也不假称同一语料；
  `--corpus-label` 只当普通标签，普通中文和空格照写，含路径分隔符 / 反斜杠 / 盘符 / 控制字符（含换行、制表）的只写 `<path>`；
  `--ours-json` / `--ours-cmd` 的目录和命令文本不进报告。
  报告末尾的「语料观测」按本次实际参与比较的对照文档统计（缺 expected 时 MediaInfo 兜底出来的那份也算，所以和对照件齐全时一样；
  `--corpus` 自定义子集只算子集），不重扫 `expected/`；独立的 `official` 和 `explain` 子命令仍按 `expected/` 目录算，语义不变。
- 出报告前的门禁（都点名并非零退出，原有 `report.md/json` 不动）：对照件缺失 / 读不了 / 不是 JSON / 缺有效轨列表
  （每条轨须是对象且 `@type` 为非空字符串、首尾不带空白——比较按原串匹配，「 Video」「General 」都拒；恰好一条 General 轨，
  两条 General 没法确定比哪条；只有 General 的空文件合法；不认识的轨类型照常保留、不丢）、
  语料目录不存在 / 不是目录 / 读不了（固定说法，不回显路径、不抛原始异常）、语料目录为空、`--sample` 没有匹配的样本
  （名字只在是普通文件名时回显，带空白 / 路径 / 控制字符的整体隐去）、默认完整语料少了样本（以 `tests/corpus/MANIFEST.md` 的样本表为准，个数不写死，
  再按 `expected/` 的对照件名核对；清单读不了或格式不对同样拒绝）。路径里的 `./` 和重复斜线绕不过默认语料判定。
  缺 expected 时才用已核的 MediaInfo 现跑兜底，而且**只在要兜底的那一刻才查版本**：对照齐全（或 `--sample` 选中的样本对照都在）时根本不碰 MediaInfo、
  `--mediainfo` 给个不存在的程序也照常出报告；缺了对照才查——程序起不来 / 版本命令退出码非零（哪怕输出里带着版本号）/ 输出里没有版本号 / 版本不是 26.12，
  都不兜底，点名样本并非零退出，原有 `report.md/json` 不动；版本对才兜底，兜底出来的那份和对照件同样过结构检查。
  本方坏 JSON / 命令失败 / 我们的 JSON 文件读不了（权限或不是普通文件）不受影响，照旧记未接通进分母。
  `--ours-cmd` 先按空白拆模板再逐参数替换 `{file}`，含空格的语料目录和样本名可用。
- `expected/` 和报告里没有本机路径、凭据：`@ref` 只有文件名。`expected/` 里的 4 个文件时间字段
  （`File_Created_Date` / `_Local`、`File_Modified_Date` / `_Local`）是生成样本时的参照快照，随文件 mtime 变，列为 out_of_scope、不进分母；样本文件不改。

## 已知坑

- MediaInfo 的 dmg 单连接只有 ~10 KB/s，安装脚本按 8 段 range 并发，断了重跑接着下。
- `dnxhd_mov_qt.mov` 23 MB，是语料里最大的；要不要进 git 由语料维护者定。
- `Duration`、`FrameRate`、`Rotation` 都是三位小数文本，工装按数值比（`0.000` 等于 `0`）。
- `Int64` 在 core 的 `ToJson` 里会写成字符串；`report_json.mbt` 自己写数字，工装按整数比。

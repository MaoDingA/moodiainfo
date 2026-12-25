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
moonx --experimental-policy tests/oracle/oracle.policy.json tests/oracle/oracle.mbtx official  # 官方全表 × 语料 × mapping → .oracle/official_fields.tsv + 对账（表不入库，现生成）
moonx --experimental-policy tests/oracle/oracle.policy.json tests/oracle/oracle.mbtx explain   # 把 report.json 按分母逐项解释（也附在 report.md 末尾）
moonx --experimental-policy tests/oracle/oracle.policy.json tests/oracle/oracle.mbtx selftest  # 工装自测 89 条（有缓存或有能用的 26.12 程序时；没缓存也找不到能用的 26.12 时 87 条 + 真实表、附表两项明示跳过）：失败/无效 JSON/漏轨/漏字段/待核/派生量不能虚增覆盖率；语料标识、含空格路径、对照件缺证与结构、样本表、dump 的路径规则与写前核对、diff 兜底前的版本闸、找 MediaInfo 不探 PATH、报告附表只读缓存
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
#   selftest：有缓存就核缓存（89 条，含真实表与附表实跑）；没缓存但有能用的 26.12 就现生成缓存再核（89 条）；
#     没缓存又找不到能用的 26.12 → 「真实官方表」和「附表缓存」两项明示跳过、不算通过（87 条）；缓存坏了 → 明示「校验不过」并判失败（不替换）。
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
moonx --experimental-policy tests/oracle/oracle.policy.json tests/oracle/oracle.mbtx selftest  # 89 条全过（有缓存或有能用的 26.12 程序时；没缓存也找不到能用的 26.12 时 87 条 + 两项跳过），不需要语料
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
| `oracle.mbtx` | 工装本身，MoonBit 脚本、只用标准库（dump / diff / official / explain / selftest）；`oracle.policy.json` 是官方限权策略（只读仓库、只写 tests/oracle/ 和 .oracle/；只放行 mediainfo、`false`、`echo` 和精确前缀的 `moon`） |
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
  字幕轨码率：双方都是 64 bps，但映射未接入对照（`Text.BitRate → -`），记漏报、不加分。
  时长——映射按源时长（`track.duration`）：8 条音轨 MediaInfo 报 2.000、我方源时长 89224/44100 ≈ 2.023（如 hevc_mp4.mp4）；
  我方另有播放时长 `playback_duration`（同例 88200/44100 = 2.000）单列在 JSON、未进映射。
- 未测：真实联网下载（本轮全部离线、用已核 sha 的本地缓存）；安装脚本的挂载窗口内异常、私有目录删不掉两种离线注入；
  mdat `size=0` 非尾、实拍素材、macOS 以外平台重跑。`trunc_mdat_last_byte` 的音轨码率为空（载荷截断），记漏报。
  dump 写到一半失败（磁盘满 / 断电）没注入，只保证写前校验、不承诺回滚；语料目录里指向普通文件的软链会被当普通样本读进去。
  策略模板只限脚本自己的文件访问，不隔离子进程（官方指南：策略只授权子进程，子进程本身的权限由宿主控制）——
  MediaInfo 能读到哪由宿主决定，所以只用可信的样本和程序；这条本轮没改。
- 工装自测 `oracle.mbtx selftest` 89 条全过（有缓存或有能用的 26.12 程序时；没缓存也找不到能用的 26.12 时 87 条全过、「真实官方表」与「附表缓存」两项明示跳过不算通过；缓存坏了判失败、不替换；命令失败、输出不是 JSON、文件不存在、漏轨、漏字段、轨道类型错位、没登记的键、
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

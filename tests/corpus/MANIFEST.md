# 测试语料清单（tests/corpus）

## 来源与许可

全部样本由 ffmpeg 用内置 lavfi 信号源（`testsrc2` 视频、`sine` 音频）自造，
**不含任何第三方素材**，不引入额外许可。ffmpeg 本身按 GPL/LGPL 构建分发，
这里只把它当作独立的造样工具，库代码不调用任何外部二进制。

- 生成脚本：`tests/corpus/generate.mbtx`（MoonBit 脚本，原 `generate.sh` 迁移；编码参数
  全部写死，`creation_time` 钉死为 `2026-01-01T00:00:00Z`，保证重跑哈希尽量一致）。
  ffmpeg 以 `-n` 运行（绝不覆盖）；先在同目录的独占临时目录 `.generate-tmp-<随机>` 里产齐并
  整批校验，成功后才按 14 个固定名称替换。输出位置检查拒绝时直接退出（退出码 1，此时尚未建临时目录）；
  生成或整批校验失败时旧样本不动，临时目录保留并打印路径；替换中途失败会回滚（新件退回临时目录的
  new/、已挪走的旧件放回原位），回滚顺利则旧样本全部原位，回滚不完整时没放回的旧件留在 old/、退不回的
  新件留在原位，路径与文件名会打印（以上退出码 1；后两种情况临时目录保留）。
- 复跑：在仓库根目录 `moonx --experimental-policy tests/corpus/generate.policy.json tests/corpus/generate.mbtx`
  （policy 按官方指南限权，只放行 ffmpeg 与本目录读写；policy 只约束脚本自身的文件访问并授权启动 ffmpeg，
  ffmpeg 作为外部程序，权限由宿主控制），末尾打印「文件 大小(字节) sha256」表——
  只列 14 个已知样本名，不枚举输出目录里的其它文件或子目录。policy 只放行名为 `ffmpeg` 的程序：
  环境变量 `FFMPEG` 只能设为 `ffmpeg`（或留空），填路径或别的名字会被沙盒拒绝、生成失败退出 1。
- 校验：同上加 `--check`（可加 `--samples DIR`、`--manifest FILE`）把 `samples/` 现有文件与本清单的
  字节数、sha256 比对，差异只警告不报错、退出码恒 0（换 ffmpeg 版本导致哈希漂移属正常）；
  同名目录、链接（含悬空链接）等非普通文件只点名告警、不跟随不读，其余条目照查。
  本清单只用于校验、不控制任何删除或写入：必须恰好列出 14 个已知样本名，缺项、重名、越界名或
  格式不对都直接拒绝（退出码 2）。
- 哈希基线：下表数值以 2026-12-23 本机 ffmpeg 构建连续三次重跑一致为准
  （run2 == run3 == run4）。
- 样本二进制**不入库**（见根 `.gitignore` 的 `tests/corpus/samples/` 规则），
  任何人都能用上面的脚本在自己机器上重建。

## 覆盖面

14 个样本覆盖：常规（faststart / 尾部 moov）、QuickTime 系（ProRes、DNxHD、
时间码轨）、HEVC、纯音频 M4A、字幕轨、分片 MP4（fragment / separate moof）、
空文件、截断（ftyp 中间断、moov 缺尾字节、mdat 缺尾字节）。

## 清单

表格行格式固定为 `| \`文件名\` | 字节数 | sha256 | 用途 |`，
`generate.mbtx --check` 按第 2、3、4 列取值，改列序前先跑一遍 `--check`。
真实样本回归（显式运行，不进默认 `moon test`）：在仓库根目录
`moonx --experimental-policy tests/corpus/run_regression.policy.json tests/corpus/run_regression.mbtx`
策略只放行以 `moon run src/cmd/main --target native --` 开头的命令。脚本传入 `--json` 和文件路径，每次调用限时 120 秒。
缺样、尺寸不符、断言不一致或 CLI 输出非法 JSON 时，脚本以退出码 1 结束。遇到非法 JSON，脚本逐份报错并继续检查其余样本。

| 文件 | 字节数 | sha256 | 用途 |
| --- | --- | --- | --- |
| `h264_aac_mp4_faststart.mp4` | 93657 | `1c034b3b6cd427fab4cd67d6875067b49e766d1d01674fff5c7a9e1afed3f258` | 常规 MP4，faststart，moov 在 mdat 前 |
| `h264_aac_mp4_tail_moov.mp4` | 93657 | `1a9f62528b21ca70c5b8c9f9e015978780440777fcd630bc0522bd1b2183465e` | 常规 MP4，moov 在文件尾，需回读 |
| `prores_mov_qt.mov` | 1570349 | `55aa47e4e2dc3e98681ceb409163dbb101a6cb3d8bf4bcb2b15ae7cb5763dabb` | QuickTime，ProRes 422 + PCM，品牌 qt |
| `timecode_mov_qt.mov` | 94326 | `08e2d4413597e01e2e8fadf6f299055ada5357e2e2f73cf000ded17c4cdbd3b1` | QuickTime，h264+aac+tmcd 时间码轨（起始 01:00:00:00） |
| `hevc_mp4.mp4` | 81678 | `1abe0e25f1bff5dca1ea1973f29425239e1c4a820a1ae124422f982f0962dc8d` | MP4，HEVC（hvc1）+ AAC |
| `dnxhd_mov_qt.mov` | 23116120 | `50d2451d883d3ca244090b1b7544b18573ab47aed914141a86e42ee5a021864b` | QuickTime，DNxHD 720p25 90Mbps + PCM（大样本） |
| `fmp4_frag.mp4` | 98243 | `f98b28a3481efbef6530a28b853ba1411182583e3df96b11a48b16b5c9f38be8` | 分片 MP4，empty_moov，按关键帧分片 |
| `fmp4_sep_moof.mp4` | 98307 | `b5c2003f320abcca7c0aa1457da2b49f44f0b5c4deddd1a05adf7c2fcadb2116` | 分片 MP4，separate_moof，moof/mdat 交替 |
| `audio_m4a.m4a` | 18794 | `a66d2b96508af17be50915b57e9699a5ac5388f3bce576df13ed4121dd5816c3` | 纯音频 MP4（M4A），品牌 M4A |
| `subs_mov_text_mp4.mp4` | 94177 | `c2caf2c00a9657e9d574d3b4d4effcc81b11ec1db808efbb36cffdaa1daef85b` | MP4，h264+aac+mov_text（tx3g）字幕轨 |
| `empty.mp4` | 0 | `e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855` | 空文件（0 字节），异常长度 |
| `trunc_ftyp.mp4` | 12 | `c1fe15cedaa3ff8cfbeb2489b3682a00449d7790b17dd97ebc260865498efbe3` | 截断：切在 ftyp 盒中间 |
| `trunc_moov_last_byte.mp4` | 93656 | `d5a27380b7df6a3c74e97bb36dd1c80a0fcd26572901b4ecb14beb31326381eb` | 截断：尾部 moov 缺最后一字节 |
| `trunc_mdat_last_byte.mp4` | 93656 | `b57825df5662d105768db235ffbcc05ed273ef95fcaa39f552655f62c6ba19bd` | 截断：mdat 缺最后一字节（faststart 去尾） |

## 各样本生成参数速查

- 公共视频源：`testsrc2=size=320x240:rate=25:duration=2`；音频源：
  `sine=frequency=440:sample_rate=44100:duration=2`；元数据：
  `-metadata creation_time=2026-01-01T00:00:00Z`。
- H.264 参数：`-c:v libx264 -profile:v baseline -pix_fmt yuv420p`；AAC：`-c:a aac`。
- ProRes：`-c:v prores_ks -profile:v 2 -pix_fmt yuv422p10le -c:a pcm_s16le`。
- DNxHD：`1280x720@25`、`-c:v dnxhd -pix_fmt yuv422p -b:v 90M`（其他组合会被
  ffmpeg 判为非法 profile，勿改）。
- HEVC：`-c:v libx265 -tag:v hvc1 -preset ultrafast`。
- 时间码：`-timecode 01:00:00:00`（tmcd 轨，二进制帧计数）。
- 分片：`-movflags frag_keyframe+empty_moov+default_base_moof`，`-g 25`；
  separate moof 再叠加 `+separate_moof`。
- 截断三件套由正常样本 `head -c` 切出，不单独编码。

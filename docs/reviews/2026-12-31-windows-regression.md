# Windows x64 回归补测 · 2026-12-31

GE0a、GE0b、GE2 均保持 pending。下列运行数据仅覆盖本次 Windows 锁定组合。

## 版本与操作

- 主仓从 e5af4116（#45）更新到 [引擎 #1](https://github.com/wufulin/karto-engine/pull/1) 合并提交 f4bda33122b86ea74b3090720c7494911ebf1a1d。引擎文件树等同受测 12449048。沿用 #45 的 Android VA 和 SPIR-V 两份热修，按 patches/series 实际应用后本地 HEAD 为 6a03c5923b43b0b7b0eaa5024a67958f3107a3b1，队列键前缀 8dc0bc1630fe。两端索引仍为 726 + 94。
- Windows 11 x64 10.0.26300，i9-13900H，RTX 4060 Laptop，驱动 555.97，Vulkan 1.3.278。《宝可梦 剑》1.3.2 使用本机已提取输入。重新构建 dmsh_xlate，使用 spv_build.py 从原始包重新翻译 41,516 项，无先前产物、失败或跳过，均无额外 shader_facts。独立 DM_SPV_DIR、DM_PIPELINE_CACHE 和 DM_SAVE。scripts/build_windows_x64_from_nsp.py 重写四模块并链接，EXE SHA-256 为 b084a25009795069b4b74c0c67bbc2f20f7a8135045ac207f295b24b1ce2762f。
- 本地时间 21:00 至 21:04，DM_NO_WINDOW=1，使用引擎内置输入和离屏截图。W3 Mac 归档经 Windows CLI 恢复，进入化朗镇室内，打开记录页并原子保存一次。main 摘要前缀由 5b0ef6ca 变为 d359cfee，重启记录页显示上次保存由 12 月 9 日 00:07 变为 12 月 31 日 13:01（游戏时钟）。Windows 导出后恢复到另一隔离目录，摘要一致。原始存档保持 5270ffbd。反向 Mac 游戏内读取未测。

## Vulkan 对照

首次保存运行 62 秒。其后各 46 秒，复用同一隔离存档，15、18 秒按 A，32 秒按 X，35 秒按 R。下表为截至第 1500 帧的 300 帧窗口，单位 ms。四次进程均返回 0。短样本存在缓存与调度差异，不能推断加速或热稳态达标。

| 配置 | 实际路径 | p50 | p95 | 最大值 |
| --- | --- | ---: | ---: | ---: |
| 首次保存，GPL auto | fastLinking=1，247 linked，0 fallback | 16.66 | 22.61 | 131.39 |
| 重启，GPL auto | fastLinking=1，247 linked，0 fallback | 16.65 | 17.75 | 52.85 |
| DM_VK_GPL=0 | 动态渲染开启，GPL 关闭 | 16.67 | 17.94 | 52.97 |
| DM_VK_DYNAMIC_RENDERING=0，GPL auto | fastLinking=1，旧 RenderPass，GPL 关闭 | 16.67 | 17.63 | 90.81 |

抽查第 1530、1920、2280 帧，室内人物、家具与记录页文字正常。第二条 NVN 队列共享回放状态仍报 RED。未测桌面窗口、音频和长稳态。证据仅保存在测试机上，构建和归档日志在 locked4，四组 game.log、result.log 与截图在 fixlogs/lock4-210020-{save,read,off,legacy}。

## 历史与跨端缺口

- GE0a 的 3642d6470bbc 编译探测遇到 fmemopen，GE0b 的 cc99704a9d0f 与 GE2 的 5b0516a7c8 遇到 pthread 兼容问题。旧打包入口另有参数问题。均未完成双作运行。
- E0b B1～B10 依序为 74425957、fadddfd2、bea4f717、781c0e19、1ceb6c04、c48f2190、cecf6509、b9b38b6a、5b963d34、d6573e58。各批仅有失败的编译探测，本地记录见 matrix.csv。旧版本运行和稳定性缺证。
- OT2 缺配套输入，Z-A 缺已核实的 v393216 更新。未获得历史 E2 基线和目标的同场景运行对照。E4 未重做。
- Find X10 的 OT2 热稳态 sub_cpu 10.26 ms 超出 9.8 ms 目标 0.46 ms，frame 17.43 ms 超过 17.0 ms，57.37 fps 未达 58.5 fps。《剑》GPU 11.75 ms 超过 10.0 ms。
- iOS 延后，Windows 结果不替代跨端验证。

## NVN 多队列复测

2026-12-31 23:44（UTC+8）在同一台 Windows 11（26300，i9-13900H，RTX 4060 Laptop，555.97，Vulkan 1.3.278）用《宝可梦 剑》1.3.2 复现。旧包为 `f4bda331` 加两项热修，46 秒内第二条队列报 RED 一次。此次从本机自有存档复制，原件摘要前缀 `5270ffbd` 前后相同，与前文跨端样本分开。

[引擎 #4](https://github.com/wufulin/karto-engine/pull/4) 修复了激活队列时只记序号、沿用上条队列绑定和计数结果的问题。按序号保存、恢复回放状态，首次使用时初始化，销毁时释放引用。旧钩子在 CPU 用例第一次切换时失败。新用例覆盖交错查询、共享纹理、万次往返及销毁再使用。四组游戏各有两次切换到新队列、零次恢复，返回旧队列的路径仅由 CPU 用例验证。

2027-01-01 00:37–00:54 实测 `1dfb6d2d` 上的 `f6c76777b1aaab63f214de1ffda4508d967c52f9`，合并提交 `f16b4930f2fc227741d5e16e6729693fd04bd84d` 与它的 Git 树均为 `8402446c1331a57fd27a7fd6ed91241c418c0c89`。重新编译 x64 宿主（EXE SHA-256 前缀 `ed580d403874`），复用未变的 x64 模块和 41,516 份着色器输入。使用独立的 `DM_SAVE` 与管线缓存，`DM_NO_WINDOW` 离屏运行，输入由程序内部脚本提供。

| 操作 | 时长 | 结果 |
| --- | ---: | --- |
| 进局写档 | 62 秒 | 原子提交一次，记录页时间由 12/09 00:20 更新为 12/31 16:37 |
| 重启读档，GPL auto | 46 秒 | 新档摘要前缀 `20457822` 保持，fastLinking=1，245 linked，0 fallback |
| 同场景关闭 GPL | 46 秒 | 正常读档进局，室内及记录页显示正常 |
| 室内静置，GPL auto | 900 秒 | 最后统计帧 52,800，抽查第 9,000、27,000、51,000 帧人物与室内陈设正常 |

四组均到时退出（退出码 0），无 RED、崩溃或设备丢失。旧包与重启组使用相同输入（15 秒 A、18 秒 A、32 秒 X、35 秒 R）。第 1,500 帧统计窗口 p50 / p95（ms）分别为旧包 16.68 / 20.59、重启 16.66 / 17.11、关闭 GPL 16.66 / 17.77。缓存历史不同，不能据此判断提速。长测 176 个窗口的 p50、p95 各自中位数为 16.67、17.335 ms，最差帧 291.03 ms。Windows 时间约束调度失败仍有 acquire 53,014 条、replay 441 条。

本机留档见 `fixlogs/nvn46-base`、`fixlogs/nvn46-20270101-003701-{save,read,off,long}`（日志及截图）和 `nvn46/nvn46-20270101-003701.json`。Windows 缺少 fcntl，未运行引擎的 regress.py 套件。此次未测桌面、音频、跨端回读、Android 实机或其他游戏。上列历史版本、OT2、Z-A、Find X10 指标及 iOS 缺口不变，GE0a、GE0b、GE2 继续待验。

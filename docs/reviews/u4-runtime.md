# U4 托管运行时验证记录

2027-01-02。生产公钥为空，未修改生产频道，未发布候选。验收基线按 D-023 取首个正式发布版本。测试只用临时密钥、独立数据根和合成输入。

## 可重复验证

在已同步当前 pin 的隔离工作树内，使用 Python 3.12+、OpenSSL 3、Cargo 和 Node。完整归档测试创建临时签名材料，只把公钥交给测试消费者。未设置环境变量时普通测试不导出完整引擎。将 Android SDK 的 `apksigner` 加入 PATH 可独立验签。最后一项仅在 Apple Silicon 执行，需要 Xcode 与 Metal 工具链、XcodeGen、fontTools，可用 `FONT_PY` 指定已安装 fontTools 的 Python。

```sh
python3 -B tools/engine.py check
KARTO_TEST_RUNTIME_EXPORT=1 python3 -B -m unittest discover -s tools/tests -p test_runtime_release.py -v
cargo test --locked --manifest-path windows/Cargo.toml -p karto-core runtime::
swift test --package-path frontend --filter 'ManagedRuntimeTests|RuntimeCatalogTests'
bash tools/tests/runtime_apple_fixture.sh
```

- Rust 隔离测试覆盖同 pin 不同补丁、完整摘要不匹配、只换 DEX、只换目录、版本不兼容、签名角色混用、归档损坏、路径和链接、暂存后中断、过期与重放、复核后撤回、重装修复、离线读取和回退。合成游戏验证 Windows x64、Android 命令及种子失效。
- Swift 覆盖三种出包计划、DEX 来源、输入变化、旧缓存隔离、回执和平台会话排他。Node 在内存中生成 Windows 对话框标记，检查确认、忙碌、失败、回退与转义。另用 Chromium 无窗口离线渲染中文 1200×750、英文 980×640 的工具栏与确认框，未做桌面交互验收。
- 完整 Windows 归档使用引擎 `f16b4930f2fc227741d5e16e6729693fd04bd84d-7c36b7040953`。Mac 上生成并由 Rust 读取签名索引、验签、预检、激活和离线复核。清空 Git 搜索路径并移至无仓库目录，验证会话副本中三个 Python 出包入口均能执行 `--help`。测试产物摘要如下，正式签名需另验。

| ZIP | 字节 | SHA-256 |
|---|---:|---|
| 引擎 | 129646660 | `88d7997966721966eb4138c9dca7593159f2f832378bb585f3da59f9bc375d2d` |
| Windows 构建资源 | 121833 | `fabc529476ed0bafed69b9118cac521313a73180ac1db7349325ba9108bf09f9` |
| 目录 | 32308 | `318a88d96b57768206a64bed4b3f6f1fb6b517ccc3a02868574f4686dbbd708d` |

## 无 Git 出包实测

- 在 Mac 上验证两次签名的 Windows 运行时。先激活 1.0.0，再只将目录从 1.0.0 提到 1.0.1，确认仅缺少新目录，截断包被拒绝，暂存完成后仍显示旧目录。切换后仅用数据根和公钥重新打开，再离线回退。三个阶段都使用独立工作副本和无 Git 的 PATH，调用引擎打包脚本生成 APK 与 Windows 目录。检查 APK 内的 DEX、合成库、Windows 清单和占位 EXE。三份 APK 均由同一临时证书签署并通过 Android SDK 的 v2 验签。未运行游戏或安装应用。
- 在无 Git 的临时目录中，从本地导出的引擎树编译 arm64 通用宿主并通过 `--check-tables`。使用合成模块和资源运行 `pack_app.py`，通过 `codesign --verify --deep --strict`。另编译一个合成的 iOS 动态框架，运行共享壳构建脚本，确认 Release 产物内有 arm64 框架及原始清单。此测试验证本地工具和资源完整性，不授予归档分发权限。
- Windows x64 的 `Launch.bat` 和 `karto-win.json` 会保留图形缓存路径。回归测试验证结束会话后该路径仍可用，并隔离引用旧源码路径的 CMake 构建目录。

## 分平台签收

| 宿主 | 已实测 | GU4 待验 |
|---|---|---|
| Apple Silicon | 临时签名的 Release 启动器包含 Sparkle 和原生校验器。无 Git 目录内实测 Mac 临时签名包和 iOS 未签名空壳、含合成框架的共享壳，未启动应用 | 当前 pin 中的原生工具缺少正式签名及公证证据，不能分发。待独立安装环境验证正式工具、macOS 游戏包、Android APK、含游戏框架的 iOS 共享壳，以及切换与回退后的离线再次出包 |
| Windows 11 x64 | Mac 上完成跨平台核心、资源格式、计划和合成目录打包验证 | 待隔离 Win11 x64 宿主运行 `tools/windows_verify.ps1`，验证原生互斥、安装版界面、x64 游戏包与 Android APK，断网后再出包。跨编译或合成输入不计入实机通过 |

两端复验均须记录候选提交、完整引擎身份、频道修订、归档摘要、运行时和目录版本、外部工具版本及构建结果。先在无仓库、无 Git 的隔离安装环境使用测试源完成首次交付，核对 CLI 和各页目录，排队出包期间从另一实例尝试切换与安装。随后逐项替换资源、破坏归档、模拟中断和撤回，核验回退后目录、产物、共享壳、存档及备份不变。缺少合法测试素材、外部工具或正式签名时保留待验状态。

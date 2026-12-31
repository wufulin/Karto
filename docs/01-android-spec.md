# 01 · Android 端架构与打包规范（每款游戏独立 APK）

> **状态**：已落地运行。关联决策：[D-004 / D-006 / D-016](05-decision-log.md)；引擎性能与兼容性演进见 [08-karto-engine-spec.md](08-karto-engine-spec.md)；实机报告见 [E0b 回归报告](reviews/phase-e0b-nxnative-merge-report.md)、[E1 剖析报告](reviews/phase-e1-profiling-report.md)、[E3 显存与功耗报告](reviews/phase-e3-mobile-power-astc-report.md) 与 [E4 Switch 2 校验报告](reviews/phase-e4-switch2-compat-report.md)。  
> **验证机**：OPPO Find X10（MT6993 / `Mali-G1-Ultra MC12`，Android 17 / ColorOS V17）；暂缺 Adreno（骁龙）测试机，Turnip 驱动功能仅完成金样单测并标注「待 Adreno 真机补测」。

---

## 1. 设计目标与引擎底座

Karto 的 Android 目标基于自有 MIT 引擎仓 [`wufulin/karto-engine`](https://github.com/wufulin/karto-engine)（继承自 `droidplay-core` / `nxnative` 的 Bionic 兼容层、NVN→Vulkan 回放 `gfx_vk.c`、AAudio、MediaCodec 与 `libadrenotools`），采用**每款游戏独立 APK** 形态：

1. **免 JDK / 免 Android `build-tools` 精简封装**：使用入仓预编译 DEX 模板（`tools/dex_template/classes.dex`）与纯 Python `mkapk.py` / `apksign.py`（仅源自 `nx2android/nxnative/` MIT 子目录），在 macOS 与 Windows 11 x64 上均可直接产出 16 KB 对齐、APK Signature Scheme v2 签名的独立 APK。
2. **品牌、密钥与存档隔离**：使用独立包名 `app.karto.game.t<tid16>` 与私有 PKCS#12 签名密钥 `karto-user.p12`，不读写任何其他项目的包名空间或调试密钥。
3. **上游协作**：通用底层修复继续优先向 `droidplay-core` / `nxnative` 提交 PR。

---

## 2. 现行核心能力与约束

| 能力 | 现行实现与不变量 |
|---|---|
| **包名与 Manifest 隔离** | 独立包名 `app.karto.game.t<tid16>`（小写）；`mkapk` 同步改写 `permission`、`provider authority`、`taskAffinity` 等全部包名派生字段，确保多款游戏同机共存不报 `DUPLICATE_PERMISSION` 或 `CONFLICTING_PROVIDER`。 |
| **D-004 签名密钥硬门禁** | 首次出 Android 包前必须通过系统 `openssl` 生成用户专属 `karto-user.p12` 并核验 SHA-256 备份副本（或导入已有密钥并确认留有备份）。相同签名覆盖安装（`adb install -r`）可保留手机内部存档；丢失密钥导致卸载重装会清空存档。 |
| **外置 `.romfs` 自动寻址与校验推送** | 内容 ≤ 2 GiB 时直接打入 APK；> 2 GiB（含拼接外置 DLC）时生成同级 `<Game>.romfs` 并经分块校验 `adb push` 至免权限 `Android/media/<pkg>/`（或 OBB 目录）写入 `.romfs.sha256` 回执（重编 APK 同哈希跳过推送）。`GameStart` 启动时自动挂载，找不到时才回退文件选择器。 |
| **游戏内存档导出 / 导入** | 独立游戏 APK 暂停菜单（顶栏 `≡` 或手柄 Menu 键；**不做四指手势**）内置 `GameAppSaves`：`[导出存档]` 写至 `Android/media/<pkg>/export/`、`[导入存档]` 从 `Android/media/<pkg>/import/` 经确认后自动生成 `pre-import-*.zip` 回滚备份并在冷启前原子换档；桌面端通过存档中心完成双向 SHA-256 互推。 |
| **ColorOS 安装与空间预检** | 出包预检通过 `adb shell df -k /data` 核对手机剩余空间，不足时具名提示差额；`adb install` 阶段在进度页提示在手机端确认安装（ColorOS 会拉起安装确认页）。 |
| **自定义 Turnip 驱动（`--vk-driver`）** | 双端桌面启动器支持校验导入 `.adpkg.zip` / `.zip`（`meta.json`）或 ARM64 ELF64 `.so`，随包打包至 `assets/game/vk_driver/*.so` 并保持 `ZIP_STORED` + 16 KB 对齐；连接 Mali 等非 Adreno 设备直装时自动置灰禁用。 |

---

## 3. 出包流水线

```mermaid
flowchart LR
    A["1. 预检\n工具链 (venv / NDK / CMake / adb / openssl)\n设备授权 · 手机剩余空间\n(NS1 校验 prod.keys · NS2 免密钥)"] --> B["2. 解包与种子\nnx_extract → ExeFS + RomFS.img\n(复用跨端 build-seeds)"]
    B --> C["3. 改写与着色器\npatch_nso.py (DM_TARGET=android)\nNDK/CMake 编 .so + SPIR-V 翻译"]
    C --> D["4. 免 JDK 封装与签名\nDEX 模板 + mkapk / apksign v2\napp.karto.game.t<tid> · 16 KB 对齐 · karto-user.p12"]
    D --> E["5. 装机与校验推送\nadb install -r (含手机端确认提示)\n>2 GiB 分块校验推送 .romfs (同哈希跳过)"]
```

---

## 4. Android 底层不变量检查清单（修改引擎或热修时严禁破坏）

1. **TLS（`DM_TARGET=android`）**：Darwin TSD ABI 在 Linux/Android 上不可用，必须经 `DM_TARGET=android` 从 `tpidr_el0` 解析 `bionic_tls`，探测失败应直接报错而非静默回退。
2. **信号链与无栈红区**：必须通过 libc `sigaction` 保留 ART `libsigchain`，非客户机地址转发给旧处理函数；提供足够大的 `sigaltstack`；Linux arm64 无栈红区，不得在 `sp` 以下暂存寄存器。
3. **39 位虚拟地址空间**：对要求低地址的游戏，优先在 `2^39`（`512 GiB`）以下预留。若专用预留未成功，Android 在未指定 `DM_ALIAS_SIZE` 且目标大于非零 Profile 下限时，从目标值（Switch 2 通常为 `128 GiB`）尝试降到 `64 / 34 / 16 GiB` 和 Profile 下限，跳过范围外的档位。高于下限时额外探测并释放 `16 GiB` 连续空间，到达下限时直接申请。回退不保证地址低于 `2^39`（见 [E4 报告](reviews/phase-e4-switch2-compat-report.md)）。
4. **可执行内存权限（W^X）**：`targetSdk ≥ 29` 禁止对应用数据目录文件做可执行映射；改写模块拷入匿名内存后封为 `R|X`，外置 Vulkan 驱动先拷入内部存储再加载。
5. **BC 压缩纹理与 ASTC 转码**：按格式逐一探测硬件能力，不按厂商硬门控；无硬件 BC 时默认由纯 MIT Vulkan 计算着色器 `bc2astc.comp` 将 BC1–3 实时转码为 ASTC 4×4，并经 `PSNR ≥ 38.0 dB` 闸门与 `bc3_keep_rgba8.tsv` 保护画质（严禁引入 Apache-2.0 `astc-encoder`）。
6. **16 KB 页对齐**：宿主 `.so` 链接带 `-Wl,-z,max-page-size=16384`；APK 内**所有 `.so`（含 `assets/game/vk_driver/*.so`）**必须为 `ZIP_STORED` 且数据偏移 16 KiB 对齐。
7. **WSI 与热重建**：Surface 重建时热重建 `VkSwapchainKHR`，并使用 `preTransform` 预旋转。

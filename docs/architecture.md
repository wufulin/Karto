# Windows 客户端更新架构

U2 实现 [D-019 和 D-023](05-decision-log.md) 的 Windows 部分。首个正式发布版是验收基线。[GU2](09-client-online-update-spec.md#8-实施顺序与验收) 仍待正式签名实机演练。下图表示代码路径，生产入口关闭。

```mermaid
flowchart LR
    Card[双语更新卡片] -->|动作与目标 ID| Host[原生命令]
    Host --> Core[签名频道与清单]
    Core -->|同类型| Manual[U1 手动路径]
    Core -->|已放行的 NSIS| Plugin[还原固定目标与验签下载]
    Plugin -->|确认后复核| Lease[Windows 会话锁]
    Queue[出包规划与工作线程] --> Lease
    Runtime[运行时切换入口] --> Lease
    Lease -->|安装| Pending[原子事务记录]
    Pending --> Setup[NSIS 认领与安装]
    Setup --> Restart[下次启动自检]
```

## 入口与信任

[离线卡片](../windows/ui/updates.js) 只能经 [原生命令](../windows/src-tauri/src/updates.rs) 检查、确认当前目标、取消或进入固定修复入口。下载进度事件只含字节数。保持 [窗口授权](../windows/src-tauri/capabilities/default.json) 与 [CSP](../windows/src-tauri/tauri.conf.json) 的限制。插件全局公钥为空，每次还原使用 [已验清单](../windows/crates/karto-core/src/update.rs) 中的签名与内置对应公钥。

[原生安装](../windows/src-tauri/src/updates/nsis.rs) 将唯一目标还原为 `windows-x86_64-nsis`。只有验收后在源码中明确绑定正式发布者才可用。检查本机架构、Tauri 包标记、U0 登记与目录、版本、运行文件摘要及两端 Authenticode。安装前持锁重验文件、清单和撤回状态，交给插件的是已校验的内存字节。MSI、自定义数据根和未放行的安装保留 U1。身份不明或签名不符时使用官方入口。

## 并发与恢复

[命令](../windows/src-tauri/src/commands.rs) 在规划前取得 [会话锁](../windows/src-tauri/src/coordinator.rs)，[队列](../windows/src-tauri/src/runner.rs) 持有至子进程退出和收尾。U4 调用 `crate::coordinator::try_runtime_switch() -> Result<Lease, String>`，持有返回值直至切换或回退结束。检查与下载使用独立的状态文件锁。会话以命名内核对象的存在为准，工作线程、[NSIS](../windows/src-tauri/installer/karto.nsi) 和 [辅助脚本](../windows/src-tauri/installer/migration.ps1) 最后关闭的句柄决定释放时刻。

[事务记录](../windows/crates/karto-core/src/update/install.rs) 位于默认数据根的 `updates/pending-install.json`。插件启动成功会立即退出旧客户端，故先写入事务编号、两版版本与构建号、安装类型、摘要和时间。等待交接的 120 秒内拒绝新会话。安装器持锁复核编号、目标、时限和自身摘要，认领后不再受此时限限制。只有安装器已完成、重启后身份与版本、构建号及 WebView2 都符合时才清理记录。失败、超时、取消和旧版再启动保留诊断，允许重新检查或手动修复。旧安装器不认识会话锁，手动安装前应结束出包并退出应用。

## 证据与缺口

- [核心测试](../windows/crates/karto-core/tests/stable_update.rs) 覆盖版本、目标变化及损坏记录。[原生测试](../windows/src-tauri/src/updates/nsis.rs) 用 Tauri 模拟运行时和测试签名验证插件，协调器测试启动独立测试进程。
- [脚本测试](../tools/tests/test_update_handoff.ps1) 只使用临时文件。[界面测试](../tools/tests/update-card.mjs) 覆盖双语、进度、忙碌和恢复。[Windows CI](../.github/workflows/ci.yml) 构建调试安装器。
- 待验项目包括隔离真机上正式签名的 A → B、关闭和重启、文件占用及中断、新装、卸载重装和数据逐项比对。保留历史目录保护。暂停签名频道目标可阻止新的交接，已启动的安装器由安装事务负责收尾。


## U4 运行时与出包

原生端以 Tauri 应用版本检查最低版本。WebView 只提交操作和已展示目标的摘要，不提供下载地址、路径或命令。[运行时入口](../windows/src-tauri/src/runtime.rs)复用 U2 的下载传输与会话锁，队列在 `reserve()` 成功后创建工作副本，工作线程退出前清理。签名验证、文件清单、平台目录、缓存键与回退规则见 [U4 实现与恢复](09-client-online-update-spec.md#73-运行时实现与恢复)。运行时关闭或损坏不影响浏览、存档操作和不依赖通用引擎的单作路径。

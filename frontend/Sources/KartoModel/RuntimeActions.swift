import Foundation
import KartoCore

extension AppStore {
    public func loadRuntime() async {
        guard engineStatus.repoRoot == nil else { return }
        let client = ManagedRuntime(paths: paths)
        guard client.hasPointer else { return }
        do {
            try engineStatus.selectRuntime(await client.current())
        } catch {
            showToast(L("运行时不可用，请检查或修复", "Runtime unavailable. Check or repair it."))
        }
    }

    public func checkRuntime() {
        guard !runtimeBusy else { return }
        guard engineStatus.repoRoot == nil else {
            showToast(L("开发模式使用指定的引擎仓库", "Development mode uses the selected engine checkout"))
            return
        }
        runtimeBusy = true
        Task {
            defer { runtimeBusy = false }
            do { runtimeOffer = try await ManagedRuntime(paths: paths).check() }
            catch { runtimeFailure(error) }
        }
    }

    public func applyRuntime(_ offer: RuntimeOffer?) {
        guard !runtimeBusy, engineStatus.repoRoot == nil else { return }
        runtimeBusy = true
        Task {
            defer { runtimeBusy = false }
            let client = ManagedRuntime(paths: paths)
            do {
                let next: RuntimeSnapshot
                if let offer {
                    guard let python = await ToolchainProbe(paths: paths).findBestPython(fm: .default) else {
                        showToast(L("请先安装 Python 3.12 或更高版本", "Install Python 3.12 or newer first"))
                        return
                    }
                    next = try await client.install(offer, python: python)
                } else {
                    next = try await client.rollback()
                }
                try engineStatus.selectRuntime(next)
                if exportSession.showPreflight, let game = exportSession.activeGame {
                    exportSession.startPreflight(for: game)
                }
                let changed = library.entries.contains { entry in
                    entry.exportedPlatforms.contains { platform in
                        guard let tid = try? BrandConfig.normalizeTitleID(entry.titleID),
                              let bytes = try? Data(contentsOf: paths.root.appendingPathComponent("build-records/\(tid)/\(platform.rawValue).json")),
                              let old = try? JSONDecoder().decode(RuntimeSnapshot.self, from: bytes) else { return false }
                        return old.engineId != next.engineId || old.stampKey != next.stampKey
                    }
                }
                showToast(changed ? L("重新出包可使用已切换的引擎", "Export again to use the selected engine")
                                  : L("已启用运行时 \(next.runtimeVersion)", "Runtime \(next.runtimeVersion) is active"))
            } catch { runtimeFailure(error) }
        }
    }

    private func runtimeFailure(_ error: Error) {
        switch error {
        case UpdateError.unsupported:
            showToast(L("运行时频道尚未开放或需要升级 Karto", "Runtime channel unavailable or launcher update required"))
        case UpdateError.busy:
            showToast(L("请等当前出包或安装完成后重试", "Retry after the export or installation finishes"))
        case UpdateError.network:
            showToast(L("未能连接运行时频道，可离线使用已有资源", "Offline. Existing runtime files are still available."))
        default:
            showToast(L("运行时校验失败，请重新检查", "Runtime verification failed. Check again."))
        }
    }
}

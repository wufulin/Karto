import AppKit
import KartoCore
import KartoLauncher
import KartoModel
import SwiftUI

@MainActor final class KartoAppDelegate: NSObject, NSApplicationDelegate {
    private var installer: SparkleInstaller?

    func bind(app: AppStore, updates: UpdateStore) {
        guard installer == nil else { return }
        let driver = SparkleInstaller(app: app, updates: updates)
        installer = driver
        updates.installer = driver
        driver.retryRecovery()
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        installer?.allowTermination() == false ? .terminateCancel : .terminateNow
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        // Ensure `swift run KartoApp` launches as a foreground desktop app with Dock icon & keyboard focus.
        NSApp.setActivationPolicy(.regular)
        NSApp.appearance = NSAppearance(named: .darkAqua)
        if let dockIcon = KartoBrandAssets.dockIconImage {
            NSApp.applicationIconImage = dockIcon
        }
        NSApp.activate(ignoringOtherApps: true)
        DispatchQueue.main.async {
            for window in NSApp.windows {
                window.appearance = NSAppearance(named: .darkAqua)
                window.isOpaque = true
                window.backgroundColor = NSColor(srgbRed: 0.043, green: 0.051, blue: 0.071, alpha: 1.0)
                window.makeKeyAndOrderFront(nil)
            }
        }
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        true
    }
}

@main
struct KartoApp: App {
    @NSApplicationDelegateAdaptor(KartoAppDelegate.self) private var appDelegate
    @StateObject private var store: AppStore

    @StateObject private var updates: UpdateStore

    init() {
        let appStore = AppStore()
        appStore.applyLaunchLanguage()
        _updates = StateObject(wrappedValue: UpdateStore(client: StableUpdate(paths: appStore.paths)))
        _store = StateObject(wrappedValue: appStore)
    }

    var body: some Scene {
        WindowGroup(BrandConfig.appName) {
            KartoRootView(store: store)
                .overlay(alignment: .topTrailing) {
                    UpdateCard(updates: updates, export: store.exportSession)
                        .environment(\.kartoLanguage, store.resolvedLanguage)
                }
                .task {
                    appDelegate.bind(app: store, updates: updates)
                    await updates.start()
                }
                .task { await store.loadRuntime() }
                .alert(item: $store.runtimeOffer) { offer in
                    Alert(
                        title: Text(L("切换运行时？", "Switch runtime?")),
                        message: Text(L("运行时 \(offer.target.runtimeVersion) · 目录 \(offer.target.catalogVersion)\n\(offer.target.engineId)",
                                        "Runtime \(offer.target.runtimeVersion) · Catalog \(offer.target.catalogVersion)\n\(offer.target.engineId)")),
                        primaryButton: .default(Text(L("下载并启用", "Download and activate"))) { store.applyRuntime(offer) },
                        secondaryButton: .cancel(Text(L("取消", "Cancel")))
                    )
                }
                .frame(
                    minWidth: KartoTheme.Metrics.minWindowWidth,
                    minHeight: KartoTheme.Metrics.minWindowHeight
                )
        }
        .windowStyle(.hiddenTitleBar)
        .windowResizability(.contentMinSize)
        .defaultSize(
            width: KartoTheme.Metrics.defaultWindowWidth,
            height: KartoTheme.Metrics.defaultWindowHeight
        )
        .commands {
            CommandGroup(replacing: .appInfo) {
                Button(L("关于 \(BrandConfig.appName)", "About \(BrandConfig.appName)")) {
                    NSApp.orderFrontStandardAboutPanel(options: [
                        .applicationName: BrandConfig.appName,
                        .applicationIcon: KartoBrandAssets.dockIconImage as Any,
                        .credits: NSAttributedString(
                            string: L(
                                "Karto — 将你合法提取的 Switch 1 / Switch 2 游戏原生投送到 macOS、Android、iOS 与 Windows 11 x64。\n仅限自用，不分发任何游戏或密钥。",
                                "Karto — Package your own legally dumped Switch 1 / Switch 2 games natively for macOS, Android, iOS, and Windows 11 x64.\nPersonal use only. No games or keys are distributed."
                            )
                        ),
                    ])
                }
            }
            CommandGroup(after: .appInfo) {
                Button(L("检查更新…", "Check for Updates…")) { updates.check() }
            }
            CommandMenu(L("运行时", "Runtime")) {
                Button(L("检查或修复运行时…", "Check or Repair Runtime…")) { store.checkRuntime() }
                    .disabled(store.runtimeBusy)
                Button(L("回退到上一套运行时", "Restore Previous Runtime")) { store.applyRuntime(nil) }
                    .disabled(store.runtimeBusy || store.engineStatus.runtime == nil)
            }
            CommandMenu(L("语言", "Language")) {
                ForEach(AppLanguage.allCases) { option in
                    Button {
                        store.setLanguage(option)
                    } label: {
                        if store.uiLanguage == option {
                            Label(option.menuTitle, systemImage: "checkmark")
                        } else {
                            Text(option.menuTitle)
                        }
                    }
                }
            }
        }
    }
}

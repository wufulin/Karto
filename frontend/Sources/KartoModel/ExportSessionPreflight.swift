import KartoCore
import Foundation

/// Inline Preflight execution extracted from `ExportSessionStore` so each Swift file stays concise (< 800 lines).
extension ExportSessionStore {
    public func startPreflight(for game: GameCatalogEntry) {
        guard !selectedPlatforms.isEmpty, !preflightBusy else { return }
        let id = UUID()
        preflightID = id
        activeGame = game
        showPreflight = true
        preflightRunning = true
        preflightPassed = false

        let installAndroid = androidSelected && !androidExportOnly
        let installIOS = iosSelected && !iosExportOnly
        var items: [PreflightCheckItem] = [
            PreflightCheckItem(kind: .toolchain, label: L("工具链", "Toolchain")),
        ]
        if installAndroid || installIOS {
            let authLabel: String
            if installAndroid && installIOS {
                authLabel = L("Android 与 iOS 设备授权", "Android & iOS Device Auth")
            } else if installIOS {
                authLabel = L("iOS 设备与签名团队", "iOS Device & Signing Team")
            } else {
                authLabel = L("设备授权", "Device Authorization")
            }
            items.append(PreflightCheckItem(kind: .deviceAuth, label: authLabel))
        }
        items.append(PreflightCheckItem(
            kind: .freeSpace,
            label: installAndroid ? L("手机与 Mac 剩余空间", "Phone & Mac Free Space") : L("这台 Mac 剩余空间", "Mac Free Space")
        ))
        items.append(PreflightCheckItem(
            kind: .prodKeys,
            label: game.switchGeneration == .switch2 ? L("Switch 2 解包检查", "Switch 2 Extract Check") : "prod.keys"
        ))
        preflightItems = items

        Task { [weak self] in
            await self?.runPreflightSteps(id: id, game: game, installAndroid: installAndroid, installIOS: installIOS)
        }
    }

    func runPreflightSteps(id: UUID, game: GameCatalogEntry, installAndroid: Bool, installIOS: Bool) async {
        guard preflightID == id else { return }
        defer { if preflightID == id { preflightRunning = false } }

        for idx in preflightItems.indices {
            preflightItems[idx].status = .checking
            let kind = preflightItems[idx].kind

            switch kind {
            case .toolchain:
                let report = await engineStatus.probeToolchain(
                    forMac: macSelected,
                    forAndroid: androidSelected,
                    forIOS: iosSelected,
                    needsNsz: game.containsCompressedContainer
                )
                guard preflightID == id else { return }
                lastToolchain = report.resolved
                if report.allReady {
                    let detail = iosSelected
                        ? L("Xcode iOS \(report.resolved.iosSDKVersion ?? "26+") SDK 与构建组件已就绪", "Xcode iOS \(report.resolved.iosSDKVersion ?? "26+") SDK and build tools ready")
                        : (androidSelected ? L(".NET 10 与 Android 组件已就绪", ".NET 10 and Android components ready") : L("Mac 构建组件已就绪", "Mac build tools ready"))
                    preflightItems[idx].status = .passed(detail: detail)
                } else {
                    let missing = report.firstMissing
                    let fix = missing?.fixKind ?? .syncEngine
                    preflightItems[idx].status = .failed(
                        message: missing?.detail ?? report.readySummary,
                        primaryAction: .repairToolchain(fix, buttonTitle: Self.fixButtonTitle(for: fix)),
                        allowExportOnlyFallback: false
                    )
                    return
                }

            case .deviceAuth:
                var readyDetails: [String] = []
                if installAndroid {
                    await deviceStore.refresh()
                    guard preflightID == id else { return }
                    if let dev = deviceStore.activeDevice {
                        readyDetails.append(dev.displayName)
                    } else {
                        let action: PreflightFixAction
                        switch deviceStore.state {
                        case .noAdb:
                            action = .repairToolchain(.installAndroidComponents, buttonTitle: L("安装", "Install"))
                        case .noDevice:
                            action = .openUsbGuide
                        default:
                            action = .retryCheck(buttonTitle: L("我已操作，重新检查", "Done, Re-check"))
                        }
                        preflightItems[idx].status = .failed(
                            message: deviceStore.state.message,
                            primaryAction: action,
                            allowExportOnlyFallback: true
                        )
                        return
                    }
                }
                if installIOS {
                    await appleDeviceStore.refresh(developerDir: lastToolchain?.developerDir)
                    guard preflightID == id else { return }
                    guard let iosDev = appleDeviceStore.activeDevice else {
                        let action: PreflightFixAction
                        switch appleDeviceStore.state {
                        case .needsDeveloperMode:
                            action = .openIOSDeveloperModeGuide
                        case .noXcode:
                            action = .repairToolchain(.installXcodeApp, buttonTitle: Self.fixButtonTitle(for: .installXcodeApp))
                        default:
                            action = .retryCheck(buttonTitle: L("我已操作，重新检查", "Done, Re-check"))
                        }
                        preflightItems[idx].status = .failed(
                            message: appleDeviceStore.state.message,
                            primaryAction: action,
                            allowExportOnlyFallback: true
                        )
                        return
                    }
                    guard let team = appleDeviceStore.activeSigningTeam else {
                        preflightItems[idx].status = .failed(
                            message: L(
                                "未在钥匙串检测到 Apple Development 签名证书，请先在 Xcode → Settings → Accounts 登录 Apple ID",
                                "No Apple Development certificate found in Keychain. Sign in to your Apple ID in Xcode → Settings → Accounts."
                            ),
                            primaryAction: .retryCheck(buttonTitle: L("已登录，重新检查", "Signed In, Re-check")),
                            allowExportOnlyFallback: true
                        )
                        return
                    }
                    readyDetails.append(L("\(iosDev.displayName) · 团队 \(team.id)", "\(iosDev.displayName) · Team \(team.id)"))
                }
                preflightItems[idx].status = .passed(detail: readyDetails.joined(separator: " / "))

            case .freeSpace:
                let hasSeed = engineStatus.runtime == nil && ((try? paths.buildSeedDirectory(for: game.titleID))
                    .map { FileManager.default.fileExists(atPath: $0.appendingPathComponent("seed.json").path) } ?? false)

                if installAndroid {
                    let req = DiskSpaceProbe.estimatedPhoneRequiredBytes(
                        sourceBytes: game.totalSizeBytes,
                        hasCompressedNSZOrXCZ: game.containsCompressedContainer
                    )
                    let check = await deviceStore.checkPhoneFreeSpace(requiredBytes: req)
                    guard preflightID == id else { return }
                    if check.sufficient, let avail = check.availableBytes {
                        preflightItems[idx].status = .passed(detail: L("手机剩余 \(ByteFormatter.format(avail))", "\(ByteFormatter.format(avail)) free on phone"))
                    } else if let avail = check.availableBytes {
                        let msg = L(
                            "手机剩余空间不足（当前 \(ByteFormatter.format(avail))，还差 \(ByteFormatter.format(check.deficitBytes))）",
                            "Not enough space on phone (\(ByteFormatter.format(avail)) free, need \(ByteFormatter.format(check.deficitBytes)) more)"
                        )
                        preflightItems[idx].status = .failed(
                            message: msg,
                            primaryAction: .retryCheck(buttonTitle: L("空间够了，重试", "Space Freed, Retry")),
                            allowExportOnlyFallback: true
                        )
                        return
                    } else {
                        preflightItems[idx].status = .failed(
                            message: L("无法读取手机 /data 剩余空间，请确认 USB 调试授权", "Unable to read free space on phone (/data); verify USB debugging authorization"),
                            primaryAction: .retryCheck(buttonTitle: L("重新检查", "Re-check")),
                            allowExportOnlyFallback: true
                        )
                        return
                    }
                } else {
                    let req = DiskSpaceProbe.estimatedMacRequiredBytes(
                        sourceBytes: game.totalSizeBytes,
                        hasCompressedNSZOrXCZ: game.containsCompressedContainer,
                        hasExistingSeed: hasSeed,
                        buildingMac: macSelected,
                        buildingAndroid: androidSelected,
                        buildingIOS: iosSelected
                    )
                    if let avail = DiskSpaceProbe.availableBytes(at: engineStatus.exportRootDirectory) {
                        if avail >= req {
                            preflightItems[idx].status = .passed(detail: L("剩余 \(ByteFormatter.format(avail))", "\(ByteFormatter.format(avail)) free"))
                        } else {
                            let deficit = req - avail
                            preflightItems[idx].status = .failed(
                                message: L(
                                    "这台 Mac 剩余空间不足（当前 \(ByteFormatter.format(avail))，预计还差 \(ByteFormatter.format(deficit))）",
                                    "Not enough space on this Mac (\(ByteFormatter.format(avail)) free, approx. \(ByteFormatter.format(deficit)) more needed)"
                                ),
                                primaryAction: .retryCheck(buttonTitle: L("空间够了，重试", "Space Freed, Retry")),
                                allowExportOnlyFallback: false
                            )
                            return
                        }
                    } else {
                        preflightItems[idx].status = .passed(detail: L("空间检查就绪", "Space check ready"))
                    }
                }

            case .prodKeys:
                engineStatus.refresh()
                if !game.requiresProdKeys || game.switchGeneration == .switch2 {
                    preflightItems[idx].status = .passed(detail: L("免密钥（.nup / 导出目录 / 构建种子）", "No keys required (.nup / dump / build seed)"))
                } else if engineStatus.hasProdKeys {
                    preflightItems[idx].status = .passed(detail: engineStatus.prodKeysValidation?.summary ?? L("可以解开本体与更新", "Ready to decrypt base and updates"))
                } else {
                    preflightItems[idx].status = .failed(
                        message: L("Switch 1 游戏需要导入 prod.keys 才能解密", "Switch 1 titles require prod.keys for decryption"),
                        primaryAction: .importProdKeys,
                        allowExportOnlyFallback: false
                    )
                    return
                }
            }
        }

        preflightPassed = true
        proceedAfterPreflight(for: game)
    }

    static func fixButtonTitle(for fix: ToolchainFixKind) -> String {
        switch fix {
        case .syncEngine: return L("检查运行时", "Check Runtime")
        case .setupPythonVenv: return L("自动配置 Python 环境", "Auto-Configure Python")
        case .installAndroidComponents: return L("自动安装 Android 组件", "Auto-Install Android Tools")
        case .installDotnet10: return L("自动安装 .NET 10", "Auto-Install .NET 10")
        case .installJdk21: return L("自动安装 OpenJDK 21", "Auto-Install OpenJDK 21")
        case .installXcodeApp, .installXcodeCLI: return L("前往 App Store 安装 Xcode", "Install Xcode in App Store")
        case .openXcodeFirstLaunch: return L("打开 Xcode 完成初始化", "Open Xcode to Finish Setup")
        case .downloadMetalToolchain: return L("下载 Metal 工具链", "Download Metal Toolchain")
        case .installZstd: return L("安装 zstd", "Install zstd")
        case .installGlslang: return L("安装 glslangValidator", "Install glslangValidator")
        case .installXcodegen: return L("自动安装 XcodeGen", "Auto-Install XcodeGen")
        }
    }
}

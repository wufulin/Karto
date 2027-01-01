// SPDX-License-Identifier: MIT
// Copyright (c) 2026 Karto Contributors

import Foundation

/// Xcode inspection and Homebrew-free in-place repair actions for `ToolchainProbe`
/// (split into a companion file so each Swift file stays well under the 800-line limit).
extension ToolchainProbe {
    struct XcodeProbeOutcome {
        let developerDir: String?
        let iosSDKVersion: String?
        let macStatus: ToolchainComponentStatus?
        let iosStatus: ToolchainComponentStatus?
    }

    public func findInstalledXcodeApp(fm: FileManager = .default) -> URL? {
        if let custom = xcodeAppPaths {
            for path in custom {
                let url = URL(fileURLWithPath: path, isDirectory: true)
                if fm.fileExists(atPath: url.appendingPathComponent("Contents/Developer").path) {
                    return url
                }
            }
            return nil
        }
        guard includeSystemPaths else { return nil }
        let defaultApp = URL(fileURLWithPath: "/Applications/Xcode.app", isDirectory: true)
        if fm.fileExists(atPath: defaultApp.appendingPathComponent("Contents/Developer").path) {
            return defaultApp
        }
        if let apps = try? fm.contentsOfDirectory(
            at: URL(fileURLWithPath: "/Applications", isDirectory: true),
            includingPropertiesForKeys: nil,
            options: [.skipsHiddenFiles]
        ) {
            let candidates = apps
                .filter { $0.lastPathComponent.hasPrefix("Xcode") && $0.pathExtension == "app" }
                .sorted { $0.lastPathComponent.compare($1.lastPathComponent, options: .numeric) == .orderedDescending }
            for app in candidates {
                if fm.fileExists(atPath: app.appendingPathComponent("Contents/Developer").path) {
                    return app
                }
            }
        }
        return nil
    }

    public func resolveXcodeDeveloperDir(fm: FileManager = .default) async -> String? {
        let sel = await runner.run(executable: "/usr/bin/xcode-select", arguments: ["-p"], timeoutSeconds: 5)
        let active = sel.succeeded ? sel.stdout.trimmingCharacters(in: .whitespacesAndNewlines) : ""
        if active.contains(".app/Contents/Developer"),
           xcodeAppPaths == nil,
           includeSystemPaths,
           fm.fileExists(atPath: active) {
            return active
        }
        if let app = findInstalledXcodeApp(fm: fm) {
            return app.appendingPathComponent("Contents/Developer", isDirectory: true).path
        }
        return nil
    }

    func inspectXcode(forMac: Bool, forIOS: Bool, fm: FileManager) async -> XcodeProbeOutcome {
        guard let devDir = await resolveXcodeDeveloperDir(fm: fm) else {
            let mac = forMac ? ToolchainComponentStatus(
                name: L("Xcode Metal 工具链", "Xcode Metal Toolchain"),
                isReady: false,
                detail: L(
                    "需要完整版 Xcode（仅命令行工具不含 Apple Metal 编译器），请前往 App Store 安装",
                    "Requires full Xcode (Command Line Tools do not include the Apple Metal compiler); install from the App Store"
                ),
                fixKind: .installXcodeApp
            ) : nil
            let ios = forIOS ? ToolchainComponentStatus(
                name: "Xcode iOS 26+ SDK",
                isReady: false,
                detail: L(
                    "需要完整版 Xcode（含 iOS 26+ SDK 与 devicectl），请前往 App Store 安装",
                    "Requires full Xcode (with iOS 26+ SDK and devicectl); install from the App Store"
                ),
                fixKind: .installXcodeApp
            ) : nil
            return XcodeProbeOutcome(developerDir: nil, iosSDKVersion: nil, macStatus: mac, iosStatus: ios)
        }

        var xcodeEnv = ProcessInfo.processInfo.environment
        xcodeEnv["DEVELOPER_DIR"] = devDir

        let firstLaunch = await runner.run(
            executable: "/usr/bin/xcodebuild",
            arguments: ["-checkFirstLaunchStatus"],
            environment: xcodeEnv,
            timeoutSeconds: 10
        )
        if !firstLaunch.succeeded {
            let msg = L(
                "检测到已安装 Xcode，请先打开一次 Xcode 并同意许可协议以完成组件初始化",
                "Xcode is installed, but first-launch setup is incomplete. Open Xcode once and accept the license agreement."
            )
            let mac = forMac ? ToolchainComponentStatus(
                name: L("Xcode Metal 工具链", "Xcode Metal Toolchain"),
                isReady: false,
                resolvedPath: devDir,
                detail: msg,
                fixKind: .openXcodeFirstLaunch
            ) : nil
            let ios = forIOS ? ToolchainComponentStatus(
                name: "Xcode iOS 26+ SDK",
                isReady: false,
                resolvedPath: devDir,
                detail: msg,
                fixKind: .openXcodeFirstLaunch
            ) : nil
            return XcodeProbeOutcome(developerDir: devDir, iosSDKVersion: nil, macStatus: mac, iosStatus: ios)
        }

        var macStatus: ToolchainComponentStatus?
        if forMac {
            let metalRes = await runner.run(
                executable: "/usr/bin/xcrun",
                arguments: ["-sdk", "macosx", "metal", "--version"],
                environment: xcodeEnv,
                timeoutSeconds: 8
            )
            let metalOK = metalRes.succeeded
            macStatus = ToolchainComponentStatus(
                name: L("Xcode Metal 工具链", "Xcode Metal Toolchain"),
                isReady: metalOK,
                resolvedPath: devDir,
                detail: metalOK
                    ? L("Apple Metal 编译器已就绪", "Apple Metal compiler ready")
                    : L("Xcode 已就绪，但尚未下载 Apple Metal 工具链组件（点击可自动下载）", "Xcode is ready, but the Apple Metal Toolchain component is not downloaded yet (click to download)"),
                fixKind: metalOK ? nil : .downloadMetalToolchain
            )
        }

        var iosStatus: ToolchainComponentStatus?
        var iosSDKVersion: String?
        if forIOS {
            let sdkRes = await runner.run(
                executable: "/usr/bin/xcrun",
                arguments: ["--sdk", "iphoneos", "--show-sdk-version"],
                environment: xcodeEnv,
                timeoutSeconds: 8
            )
            let sdkVer = sdkRes.succeeded ? sdkRes.stdout.trimmingCharacters(in: .whitespacesAndNewlines) : ""
            let sdkMajor = Int(sdkVer.split(separator: ".").first ?? "") ?? 0
            iosSDKVersion = sdkVer.isEmpty ? nil : sdkVer

            if sdkMajor < 26 {
                iosStatus = ToolchainComponentStatus(
                    name: "Xcode iOS 26+ SDK",
                    isReady: false,
                    resolvedPath: devDir,
                    detail: L(
                        "当前 Xcode 的 iOS SDK 为 \(sdkVer.isEmpty ? "未安装" : sdkVer)，请前往 App Store 升级到支持 iOS 26+ 的 Xcode",
                        "Current Xcode iOS SDK is \(sdkVer.isEmpty ? "not installed" : sdkVer); update Xcode from the App Store for iOS 26+ SDK"
                    ),
                    fixKind: .installXcodeApp
                )
            } else {
                let iosMetal = await runner.run(
                    executable: "/usr/bin/xcrun",
                    arguments: ["-sdk", "iphoneos", "metal", "--version"],
                    environment: xcodeEnv,
                    timeoutSeconds: 8
                )
                let devicectl = await runner.run(
                    executable: "/usr/bin/xcrun",
                    arguments: ["--find", "devicectl"],
                    environment: xcodeEnv,
                    timeoutSeconds: 8
                )
                if !iosMetal.succeeded {
                    iosStatus = ToolchainComponentStatus(
                        name: "Xcode iOS 26+ SDK",
                        isReady: false,
                        resolvedPath: devDir,
                        detail: L(
                            "iOS \(sdkVer) SDK 已就绪，但尚未下载 Apple Metal 工具链组件（点击可自动下载）",
                            "iOS \(sdkVer) SDK ready, but the Apple Metal Toolchain component is not downloaded yet (click to download)"
                        ),
                        fixKind: .downloadMetalToolchain
                    )
                } else if !devicectl.succeeded {
                    iosStatus = ToolchainComponentStatus(
                        name: "Xcode iOS 26+ SDK",
                        isReady: false,
                        resolvedPath: devDir,
                        detail: L(
                            "Xcode 尚未完成设备控制组件初始化，请打开一次 Xcode 后重试",
                            "Xcode device components are not initialized yet; open Xcode once and retry"
                        ),
                        fixKind: .openXcodeFirstLaunch
                    )
                } else {
                    iosStatus = ToolchainComponentStatus(
                        name: "Xcode iOS 26+ SDK",
                        isReady: true,
                        resolvedPath: devDir,
                        detail: L("iOS \(sdkVer) SDK · Metal 4 · devicectl 已就绪", "iOS \(sdkVer) SDK · Metal 4 · devicectl ready"),
                        fixKind: nil
                    )
                }
            }
        }

        return XcodeProbeOutcome(
            developerDir: devDir,
            iosSDKVersion: iosSDKVersion,
            macStatus: macStatus,
            iosStatus: iosStatus
        )
    }

    /// Executes an in-place Homebrew-free repair action for a missing toolchain component.
    public func runFix(_ kind: ToolchainFixKind) async -> CommandResult {
        let installer = ToolchainInstaller(
            paths: paths,
            runner: runner,
            fetcher: fetcher,
            architecture: architecture
        )
        let fm = FileManager.default
        let env = includeSystemPaths ? ProcessInfo.processInfo.environment : [:]

        switch kind {
        case .syncEngine:
            guard runtime == nil, let root = repoRoot else {
                return CommandResult(exitCode: 1, stdout: "", stderr: L("请在 Karto 菜单检查运行时", "Check the runtime in the Karto menu"))
            }
            let script = root.appendingPathComponent("tools/engine.py").path
            return await runner.run(
                executable: "/usr/bin/python3",
                arguments: ["-B", script, "sync"],
                workingDirectory: root,
                timeoutSeconds: 300
            )

        case .setupPythonVenv:
            return await repairPythonVenv(installer: installer, fm: fm)

        case .installAndroidComponents:
            return await repairAndroidComponents(installer: installer, fm: fm, env: env)

        case .installDotnet10:
            do {
                let bin = try await installer.installDotnet10()
                return CommandResult(
                    exitCode: 0,
                    stdout: L("已安装 .NET SDK 10 到 \(bin.path)", "Installed .NET SDK 10 to \(bin.path)"),
                    stderr: ""
                )
            } catch {
                return CommandResult(exitCode: 1, stdout: "", stderr: error.localizedDescription)
            }

        case .installJdk21:
            do {
                let home = try await installer.installJdk21()
                return CommandResult(
                    exitCode: 0,
                    stdout: L("已安装 OpenJDK 21 到 \(home.path)", "Installed OpenJDK 21 to \(home.path)"),
                    stderr: ""
                )
            } catch {
                return CommandResult(exitCode: 1, stdout: "", stderr: error.localizedDescription)
            }

        case .installXcodeApp, .installXcodeCLI:
            let res = await installer.openXcodeAppStore()
            if res.succeeded {
                return CommandResult(
                    exitCode: 0,
                    stdout: L(
                        "已在 App Store 打开 Xcode 页面；安装完成并首次启动 Xcode 后，请点击「重新检查」",
                        "Opened Xcode in the App Store. After installing and launching Xcode once, click Re-check."
                    ),
                    stderr: ""
                )
            }
            return CommandResult(
                exitCode: res.exitCode,
                stdout: res.stdout,
                stderr: L("无法打开 App Store，请手动在 App Store 搜索并安装完整版 Xcode", "Could not open the App Store; please install full Xcode manually from the App Store")
            )

        case .openXcodeFirstLaunch:
            if let appURL = findInstalledXcodeApp(fm: fm) {
                let res = await installer.openXcodeApp(at: appURL)
                if res.succeeded {
                    return CommandResult(
                        exitCode: 0,
                        stdout: L(
                            "已打开 Xcode，请在 Xcode 中同意许可协议并完成组件初始化后点击「重新检查」",
                            "Opened Xcode. Accept the license agreement and finish first-launch setup, then click Re-check."
                        ),
                        stderr: ""
                    )
                }
                return res
            }
            return await installer.openXcodeAppStore()

        case .downloadMetalToolchain:
            let devDir = await resolveXcodeDeveloperDir(fm: fm)
            let res = await installer.downloadMetalToolchain(developerDir: devDir)
            if res.succeeded {
                return CommandResult(
                    exitCode: 0,
                    stdout: L("Apple Metal 工具链组件已下载就绪", "Apple Metal Toolchain downloaded and ready"),
                    stderr: ""
                )
            }
            let detail = res.combinedOutput.trimmingCharacters(in: .whitespacesAndNewlines)
            return CommandResult(
                exitCode: res.exitCode,
                stdout: res.stdout,
                stderr: detail.isEmpty
                    ? L("下载 Apple Metal 工具链失败，请先打开一次 Xcode 并在 Settings → Components 中安装 Metal Toolchain", "Failed to download Apple Metal Toolchain; open Xcode and install Metal Toolchain in Settings → Components")
                    : detail
            )

        case .installZstd, .installGlslang:
            let tool: AppleBuildTool = kind == .installZstd ? .zstd : .glslangValidator
            do {
                try await installer.downloadAndExtract(
                    asset: tool.asset(for: architecture), archiveExtension: "tar.gz",
                    destination: tool.directory(in: paths), unwrapSingleTopDirectory: false,
                    entryPoints: ["bin/" + tool.rawValue], verifyVersion: true
                )
                return CommandResult(exitCode: 0, stdout: tool.rawValue, stderr: "")
            } catch {
                return CommandResult(exitCode: 1, stdout: "", stderr: error.localizedDescription)
            }

        case .installXcodegen:
            do {
                let bin = try await installer.installXcodegen()
                return CommandResult(
                    exitCode: 0,
                    stdout: L("已安装 XcodeGen 到 \(bin.path)", "Installed XcodeGen to \(bin.path)"),
                    stderr: ""
                )
            } catch {
                return CommandResult(exitCode: 1, stdout: "", stderr: error.localizedDescription)
            }
        }
    }

    private func repairPythonVenv(installer: ToolchainInstaller, fm: FileManager) async -> CommandResult {
        let venvDir = paths.toolchainsDirectory.appendingPathComponent("venv", isDirectory: true)
        let venvPython = venvDir.appendingPathComponent("bin/python")
        func usableVersion(_ path: String) async -> (major: Int, minor: Int)? {
            guard fm.isExecutableFile(atPath: path), let v = await pythonVersion(at: path),
                  (v.major, v.minor) >= (3, 12) else { return nil }
            return v
        }
        var venvVersion = await usableVersion(venvPython.path)
        if venvVersion == nil {
            do {
                var base: String?
                for path in pythonCandidates(includeVenv: false) {
                    if await usableVersion(path) != nil {
                        base = path
                        break
                    }
                }
                let interpreter: String
                if let base { interpreter = base }
                else { interpreter = try await installer.installStandalonePython313().path }
                try fm.createDirectory(at: paths.toolchainsDirectory, withIntermediateDirectories: true)
                let result = await runner.run(
                    executable: interpreter, arguments: ["-m", "venv", "--clear", venvDir.path], timeoutSeconds: 120
                )
                guard result.succeeded else { return result }
                venvVersion = await usableVersion(venvPython.path)
            } catch {
                return CommandResult(exitCode: 1, stdout: "", stderr: error.localizedDescription)
            }
        }
        guard let version = venvVersion else {
            return CommandResult(exitCode: 1, stdout: "", stderr: L("需要 Python 3.12+ 隔离环境", "Requires a Python 3.12+ environment"))
        }

        // Invoke `<venv>/bin/python -m pip` directly instead of `<venv>/bin/pip` because
        // `~/Library/Application Support/Karto/...` contains a space that breaks Unix `#!` shebangs.
        var packages = ["lz4", "capstone", "fonttools", "zbic", "nsz"]
        if (version.major, version.minor) < (3, 14) {
            packages.append("backports.zstd")
        }
        let pipArgs = ["-m", "pip", "install", "--upgrade", "--prefer-binary"] + packages
        return await runner.run(
            executable: venvPython.path,
            arguments: pipArgs,
            timeoutSeconds: 300
        )
    }

    private func repairAndroidComponents(
        installer: ToolchainInstaller,
        fm: FileManager,
        env: [String: String]
    ) async -> CommandResult {
        let sdkRootPath = findAndroidHome(fm: fm, env: env)
            ?? paths.toolchainsDirectory.appendingPathComponent("android-sdk", isDirectory: true).path
        let sdkRootURL = URL(fileURLWithPath: sdkRootPath, isDirectory: true)

        var cmdlineBin = findExistingAndroidCmdlineBin(sdkRoot: sdkRootPath, fm: fm)
        if cmdlineBin == nil {
            do {
                let latestDir = try await installer.installAndroidCmdlineTools(into: sdkRootURL)
                cmdlineBin = latestDir.appendingPathComponent("bin", isDirectory: true)
            } catch {
                return CommandResult(exitCode: 1, stdout: "", stderr: error.localizedDescription)
            }
        }

        guard let binDir = cmdlineBin else {
            return CommandResult(exitCode: 1, stdout: "", stderr: L("未能定位 Android 命令行工具目录", "Could not locate Android command-line tools directory"))
        }

        let jdkFreeReady = findDexTemplate(fm: fm, env: env) != nil && hasJdkFreePacker(fm: fm)
        let packages: [String] = jdkFreeReady
            ? ["platform-tools", "cmake;3.22.1", "ndk;28.2.13676358"]
            : ["platform-tools", "platforms;android-35", "build-tools;36.0.0", "cmake;3.22.1", "ndk;28.2.13676358"]

        // 1. Prefer native `android` CLI (cmdline-tools 23+) when available, as it requires no JDK.
        let androidCLI = binDir.appendingPathComponent("android", isDirectory: false)
        if fm.isExecutableFile(atPath: androidCLI.path) {
            var allSucceeded = true
            for pkg in packages {
                let cliPkg = pkg.replacingOccurrences(of: ";", with: "/")
                let res = await runner.run(
                    executable: androidCLI.path,
                    arguments: ["--no-metrics", "--sdk=\(sdkRootPath)", "sdk", "install", cliPkg],
                    timeoutSeconds: 600
                )
                if !res.succeeded {
                    allSucceeded = false
                    break
                }
            }
            if allSucceeded {
                return CommandResult(exitCode: 0, stdout: L("Android SDK / NDK 组件已安装完成", "Android SDK / NDK components installed"), stderr: "")
            }
        }

        // 2. Fallback to `sdkmanager`; auto-install private OpenJDK 21 if no JDK is available.
        let sdkmanager = binDir.appendingPathComponent("sdkmanager", isDirectory: false)
        guard fm.isExecutableFile(atPath: sdkmanager.path) else {
            return CommandResult(exitCode: 1, stdout: "", stderr: L("未找到可用的 sdkmanager，无法自动安装 Android 组件", "sdkmanager not found; cannot install Android components automatically"))
        }

        var (javaHome, _) = findJDK(fm: fm, env: env)
        if javaHome == nil || !fm.isExecutableFile(atPath: "\(javaHome!)/bin/java") {
            do {
                let installedHome = try await installer.installJdk21()
                javaHome = installedHome.path
            } catch {
                return CommandResult(
                    exitCode: 1,
                    stdout: "",
                    stderr: L(
                        "安装 sdkmanager 所需的便携 OpenJDK 21 失败：\(error.localizedDescription)",
                        "Failed to install portable OpenJDK 21 for sdkmanager: \(error.localizedDescription)"
                    )
                )
            }
        }

        var procEnv = env
        if let javaHome {
            procEnv["JAVA_HOME"] = javaHome
            procEnv["PATH"] = "\(javaHome)/bin:" + (procEnv["PATH"] ?? "/usr/bin:/bin")
        }
        let quotedPackages = packages.map { "\"\($0)\"" }.joined(separator: " ")
        let yesFeed = Array(repeating: "y", count: 32).joined(separator: "\\n") + "\\n"
        let script = """
        printf '\(yesFeed)' | "\(sdkmanager.path)" --sdk_root="\(sdkRootPath)" \(quotedPackages)
        """
        return await runner.run(
            executable: "/bin/zsh",
            arguments: ["-c", script],
            environment: procEnv,
            timeoutSeconds: 600
        )
    }

    private func findExistingAndroidCmdlineBin(sdkRoot: String, fm: FileManager) -> URL? {
        var candidates: [URL] = [
            URL(fileURLWithPath: sdkRoot, isDirectory: true)
                .appendingPathComponent("cmdline-tools/latest/bin", isDirectory: true),
        ]
        if includeSystemPaths {
            candidates.append(
                URL(fileURLWithPath: "/opt/homebrew/share/android-commandlinetools/cmdline-tools/latest/bin", isDirectory: true)
            )
            candidates.append(URL(fileURLWithPath: "/opt/homebrew/bin", isDirectory: true))
        }
        for dir in candidates {
            let sm = dir.appendingPathComponent("sdkmanager").path
            let cli = dir.appendingPathComponent("android").path
            if fm.isExecutableFile(atPath: sm) || fm.isExecutableFile(atPath: cli) {
                return dir
            }
        }
        return nil
    }
}

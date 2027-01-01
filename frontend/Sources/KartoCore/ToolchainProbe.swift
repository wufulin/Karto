// SPDX-License-Identifier: MIT
// Copyright (c) 2026 Karto Contributors

import Foundation

/// Real local macOS volume free-space probe and build-space estimator (never fabricates numbers).
public enum DiskSpaceProbe {
    public static func availableBytes(at url: URL) -> UInt64? {
        var target = url.standardizedFileURL
        while !FileManager.default.fileExists(atPath: target.path) {
            let parent = target.deletingLastPathComponent()
            if parent.path == target.path { break }
            target = parent
        }
        if let values = try? target.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey]),
           let important = values.volumeAvailableCapacityForImportantUsage, important > 0 {
            return UInt64(important)
        }
        if let values = try? target.resourceValues(forKeys: [.volumeAvailableCapacityKey]),
           let cap = values.volumeAvailableCapacity, cap > 0 {
            return UInt64(cap)
        }
        return nil
    }

    /// Estimates required Mac working space from actual source size.
    /// Accounts for `.nsz`/`.xcz` decompression (~2.5× source size) discovered during Phase S2.
    public static func estimatedMacRequiredBytes(
        sourceBytes: UInt64,
        hasCompressedNSZOrXCZ: Bool,
        hasExistingSeed: Bool,
        buildingMac: Bool,
        buildingAndroid: Bool,
        buildingIOS: Bool = false
    ) -> UInt64 {
        let baseSize = max(sourceBytes, 512 * 1024 * 1024)
        var needed: UInt64 = 0
        if !hasExistingSeed {
            needed += hasCompressedNSZOrXCZ ? (baseSize * 5 / 2) : (baseSize * 3 / 2)
        }
        if buildingMac {
            needed += baseSize + 1024 * 1024 * 1024 // Metal app + shader cache margin
        }
        if buildingAndroid {
            needed += 1536 * 1024 * 1024 // APK + Vulkan shaders (romfs uses APFS clone)
        }
        if buildingIOS {
            needed += 1536 * 1024 * 1024 // iOS game framework + DMMSLTR1 shader trailer (romfs uses APFS clone)
        }
        return max(needed, 2 * 1024 * 1024 * 1024)
    }

    /// Estimates required phone `/data` space for APK + optional external `.romfs` + first-boot shader cache.
    public static func estimatedPhoneRequiredBytes(
        sourceBytes: UInt64,
        hasCompressedNSZOrXCZ: Bool
    ) -> UInt64 {
        let effective = hasCompressedNSZOrXCZ ? (sourceBytes * 3 / 2) : sourceBytes
        return max(effective + 1024 * 1024 * 1024, 1536 * 1024 * 1024)
    }
}

public enum ToolchainFixKind: String, Codable, Equatable, Sendable {
    case syncEngine
    case setupPythonVenv
    case installAndroidComponents
    case installDotnet10
    case installJdk21
    case installXcodeApp
    case openXcodeFirstLaunch
    case downloadMetalToolchain
    case installXcodeCLI
    case installZstd, installGlslang
    case installXcodegen

    /// Manual external actions (App Store or launching Xcode for first-time license agreement)
    /// should not immediately re-run preflight and flash a red failure card; the UI switches to a
    /// "Re-check" button while preserving clear instructions.
    public var requiresManualCompletion: Bool {
        switch self {
        case .installXcodeApp, .openXcodeFirstLaunch, .installXcodeCLI:
            return true
        default:
            return false
        }
    }
}

public struct ToolchainComponentStatus: Equatable, Identifiable, Sendable {
    public var id: String { name }
    public let name: String
    public let isReady: Bool
    public let resolvedPath: String?
    public let detail: String
    public let fixKind: ToolchainFixKind?

    public init(
        name: String,
        isReady: Bool,
        resolvedPath: String? = nil,
        detail: String,
        fixKind: ToolchainFixKind? = nil
    ) {
        self.name = name
        self.isReady = isReady
        self.resolvedPath = resolvedPath
        self.detail = detail
        self.fixKind = fixKind
    }
}

public struct ResolvedToolchainPaths: Equatable, Sendable {
    public let pythonPath: String?
    public let dotnetPath: String?
    public let javaHome: String?
    public let keytoolPath: String?
    public let androidHome: String?
    public let adbPath: String?
    public let ndkPath: String?
    public let cmakePath: String?
    public let dexTemplatePath: String?
    public let xcodegenPath: String?
    public let iosSDKVersion: String?
    public let appleToolDirectories: [String]
    public let developerDir: String?

    public init(
        pythonPath: String? = nil,
        dotnetPath: String? = nil,
        javaHome: String? = nil,
        keytoolPath: String? = nil,
        androidHome: String? = nil,
        adbPath: String? = nil,
        ndkPath: String? = nil,
        cmakePath: String? = nil,
        dexTemplatePath: String? = nil,
        xcodegenPath: String? = nil,
        iosSDKVersion: String? = nil,
        appleToolDirectories: [String] = [],
        developerDir: String? = nil
    ) {
        self.pythonPath = pythonPath
        self.dotnetPath = dotnetPath
        self.javaHome = javaHome
        self.keytoolPath = keytoolPath
        self.androidHome = androidHome
        self.adbPath = adbPath
        self.ndkPath = ndkPath
        self.cmakePath = cmakePath
        self.dexTemplatePath = dexTemplatePath
        self.xcodegenPath = xcodegenPath
        self.iosSDKVersion = iosSDKVersion
        self.appleToolDirectories = appleToolDirectories
        self.developerDir = developerDir
    }
}

public struct ToolchainReport: Equatable, Sendable {
    public let components: [ToolchainComponentStatus]
    public let resolved: ResolvedToolchainPaths

    public var allReady: Bool {
        components.allSatisfy(\.isReady)
    }

    public var firstMissing: ToolchainComponentStatus? {
        components.first { !$0.isReady }
    }

    public var readySummary: String {
        if allReady {
            return L("构建组件已全部就绪", "All build components ready")
        }
        let missingNames = components.filter { !$0.isReady }.map(\.name)
        return L("缺少组件：\(missingNames.joined(separator: "、"))", "Missing: \(missingNames.joined(separator: ", "))")
    }
}

/// Probes Karto private toolchains (`~/Library/Application Support/Karto/toolchains/`)
/// and reuses existing Homebrew / system installations without ever touching sibling app directories.
/// All missing components can be repaired without Homebrew or sudo (see `ToolchainProbeRepair.swift`).
public struct ToolchainProbe: Sendable {
    public let paths: KartoPaths
    public let repoRoot: URL?
    public let runtime: RuntimeSnapshot?
    public let runner: any CommandRunning
    public let fetcher: any ToolchainNetworkFetching
    public let architecture: MacHostArchitecture
    public let includeSystemPaths: Bool
    public let xcodeAppPaths: [String]?

    public init(
        paths: KartoPaths = .resolved(),
        repoRoot: URL? = nil,
        runtime: RuntimeSnapshot? = nil,
        runner: any CommandRunning = SystemCommandRunner(),
        fetcher: any ToolchainNetworkFetching = URLSessionToolchainFetcher(),
        architecture: MacHostArchitecture = .current,
        includeSystemPaths: Bool = true,
        xcodeAppPaths: [String]? = nil
    ) {
        self.paths = paths
        self.runtime = runtime
        self.repoRoot = runtime?.directory ?? repoRoot
        self.runner = runner
        self.fetcher = fetcher
        self.architecture = architecture
        self.includeSystemPaths = includeSystemPaths
        self.xcodeAppPaths = xcodeAppPaths
    }

    public func probe(
        forMac: Bool,
        forAndroid: Bool,
        forIOS: Bool = false,
        needsNszDecompressor: Bool = false
    ) async -> ToolchainReport {
        let fm = FileManager.default
        let env = includeSystemPaths ? ProcessInfo.processInfo.environment : [:]
        var items: [ToolchainComponentStatus] = []

        // 1. Pinned engine tree
        if let root = repoRoot {
            let state = runtime?.syncState ?? EngineLayout.inspect(repoRoot: root)
            items.append(ToolchainComponentStatus(
                name: L("karto-engine 引擎", "karto-engine"),
                isReady: state.isReady,
                resolvedPath: root.appendingPathComponent(BrandConfig.engineDirectoryName).path,
                detail: state.summary,
                fixKind: state.isReady ? nil : .syncEngine
            ))
        } else {
            items.append(ToolchainComponentStatus(
                name: L("karto-engine 引擎", "karto-engine"),
                isReady: false,
                detail: L("请下载或修复 Karto 运行时", "Download or repair the Karto runtime"),
                fixKind: .syncEngine
            ))
        }

        // 2. Python 3.12+ isolated venv (lz4, capstone, fontTools, zbic, <3.14 backports.zstd, optional nsz)
        let pythonPath = await findBestPython(fm: fm)
        let pythonStatus = await checkPythonDeps(pythonPath: pythonPath, needsNsz: needsNszDecompressor)
        items.insert(pythonStatus, at: repoRoot == nil && pythonPath == nil ? 0 : items.count)

        // 3. .NET SDK 10 (required by nx_extract and dmsh_xlate)
        let dotnetPath = findDotnet10(fm: fm, env: env)
        items.append(ToolchainComponentStatus(
            name: ".NET SDK 10",
            isReady: dotnetPath != nil,
            resolvedPath: dotnetPath,
            detail: dotnetPath != nil
                ? L("已就绪", "Ready")
                : L("需要 .NET SDK 10（将直接从微软官方下载到 Karto 私有目录）", "Requires .NET SDK 10 (downloads directly from Microsoft into Karto's private directory)"),
            fixKind: dotnetPath != nil ? nil : .installDotnet10
        ))

        var javaHome: String?
        var keytoolPath: String?
        var androidHome: String?
        var adbPath: String?
        var ndkPath: String?
        var cmakePath: String?
        var dexTemplatePath: String?
        var xcodegenPath: String?
        var iosSDKVersion: String?
        var appleToolDirectories: [String] = []
        var developerDir: String?

        if forMac || forIOS {
            let xcode = await inspectXcode(forMac: forMac, forIOS: forIOS, fm: fm)
            developerDir = xcode.developerDir
            iosSDKVersion = xcode.iosSDKVersion
            if let macStatus = xcode.macStatus { items.append(macStatus) }
            if let iosStatus = xcode.iosStatus { items.append(iosStatus) }
            for tool in AppleBuildTool.allCases {
                let status = await tool.inspect(using: self)
                items.append(status)
                if let path = status.resolvedPath {
                    appleToolDirectories.append((path as NSString).deletingLastPathComponent)
                }
            }
        }

        if forAndroid {
            dexTemplatePath = findDexTemplate(fm: fm, env: env)
            let jdkFreeReady = dexTemplatePath != nil && hasJdkFreePacker(fm: fm)

            (javaHome, keytoolPath) = findJDK(fm: fm, env: env)
            if jdkFreeReady {
                items.append(ToolchainComponentStatus(
                    name: L("免 JDK 精简打包", "JDK-Free APK Packer"),
                    isReady: true,
                    resolvedPath: dexTemplatePath,
                    detail: L("预编译 DEX 模板 + mkapk/apksign 已就绪（无需 JDK 与 build-tools）", "Precompiled DEX template + mkapk/apksign ready (no JDK or build-tools required)"),
                    fixKind: nil
                ))
            } else {
                let javacOK = javaHome.map { fm.isExecutableFile(atPath: $0 + "/bin/javac") } ?? false
                items.append(ToolchainComponentStatus(
                    name: "OpenJDK 21",
                    isReady: javacOK && keytoolPath != nil,
                    resolvedPath: javaHome,
                    detail: javacOK
                        ? L("javac / keytool 已就绪", "javac / keytool ready")
                        : L("回退 SDK 打包模式需要 OpenJDK 21（将直接从微软官方下载）", "Fallback SDK packaging requires OpenJDK 21 (downloads directly from Microsoft)"),
                    fixKind: javacOK ? nil : .installJdk21
                ))
            }

            androidHome = findAndroidHome(fm: fm, env: env)
            adbPath = findAdb(fm: fm, env: env, androidHome: androidHome)
            ndkPath = androidHome.flatMap { findFirstSubdir(in: $0 + "/ndk", fm: fm) }
            cmakePath = androidHome.flatMap { findFirstSubdir(in: $0 + "/cmake", fm: fm) }
            let buildTools = androidHome.flatMap { findFirstSubdir(in: $0 + "/build-tools", fm: fm) }
            let platform35 = androidHome.map { fm.fileExists(atPath: $0 + "/platforms/android-35/android.jar") } ?? false

            var sdkMissing: [String] = [
                adbPath == nil ? "adb" : nil,
                ndkPath == nil ? "NDK" : nil,
                cmakePath == nil ? "CMake" : nil,
            ].compactMap { $0 }
            if !jdkFreeReady {
                if buildTools == nil { sdkMissing.append("build-tools") }
                if !platform35 { sdkMissing.append("android-35") }
            }

            items.append(ToolchainComponentStatus(
                name: "Android SDK / NDK",
                isReady: sdkMissing.isEmpty,
                resolvedPath: androidHome,
                detail: sdkMissing.isEmpty
                    ? (jdkFreeReady
                        ? L("NDK · CMake · adb 已就绪（免 build-tools）", "NDK · CMake · adb ready (no build-tools needed)")
                        : L("NDK · CMake · build-tools · adb 已就绪", "NDK · CMake · build-tools · adb ready"))
                    : L(
                        "缺少：\(sdkMissing.joined(separator: " / "))（将自动下载 Google 官方命令行工具并补齐）",
                        "Missing: \(sdkMissing.joined(separator: " / ")) (downloads Google command-line tools automatically)"
                    ),
                fixKind: sdkMissing.isEmpty ? nil : .installAndroidComponents
            ))
        }

        if forIOS {
            xcodegenPath = findXcodegen(fm: fm)
            items.append(ToolchainComponentStatus(
                name: "XcodeGen",
                isReady: xcodegenPath != nil,
                resolvedPath: xcodegenPath,
                detail: xcodegenPath != nil
                    ? L("已就绪", "Ready")
                    : L("需要 XcodeGen 生成 iOS 共享壳工程（将直接下载官方发行包）", "Requires XcodeGen for iOS Shared Shell projects (downloads official release)"),
                fixKind: xcodegenPath != nil ? nil : .installXcodegen
            ))
        }

        let resolved = ResolvedToolchainPaths(
            pythonPath: pythonPath,
            dotnetPath: dotnetPath,
            javaHome: javaHome,
            keytoolPath: keytoolPath,
            androidHome: androidHome,
            adbPath: adbPath,
            ndkPath: ndkPath,
            cmakePath: cmakePath,
            dexTemplatePath: dexTemplatePath,
            xcodegenPath: xcodegenPath,
            iosSDKVersion: iosSDKVersion,
            appleToolDirectories: appleToolDirectories,
            developerDir: developerDir
        )
        return ToolchainReport(components: items, resolved: resolved)
    }

    // MARK: - Python 3.12+ Probing Helpers

    /// Returns the first candidate Python path (excluding macOS's `/usr/bin/python3` 3.9 stub).
    public func findPython(fm: FileManager = .default) -> String? {
        pythonCandidates().first { fm.isExecutableFile(atPath: $0) }
    }

    /// Returns candidate Python paths in priority order; never includes `/usr/bin/python3` (3.9 stub).
    public func pythonCandidates(includeVenv: Bool = true) -> [String] {
        var candidates: [String] = []
        if includeVenv {
            candidates.append(paths.toolchainsDirectory.appendingPathComponent("venv/bin/python").path)
            if runtime == nil, let root = repoRoot {
                candidates.append(root.appendingPathComponent(".venv/bin/python").path)
            }
        }
        candidates.append(paths.toolchainsDirectory.appendingPathComponent("python/bin/python3").path)
        if includeSystemPaths {
            candidates.append(contentsOf: [
                "/opt/homebrew/bin/python3.14",
                "/opt/homebrew/bin/python3.13",
                "/opt/homebrew/bin/python3.12",
                "/opt/homebrew/bin/python3",
                "/Library/Frameworks/Python.framework/Versions/3.14/bin/python3",
                "/Library/Frameworks/Python.framework/Versions/3.13/bin/python3",
                "/Library/Frameworks/Python.framework/Versions/3.12/bin/python3",
                "/usr/local/bin/python3.14",
                "/usr/local/bin/python3.13",
                "/usr/local/bin/python3.12",
                "/usr/local/bin/python3",
            ])
        }
        return candidates
    }

    func pythonVersion(at executable: String) async -> (major: Int, minor: Int)? {
        let res = await runner.run(
            executable: executable,
            arguments: ["-c", "import sys; print(f'{sys.version_info[0]}.{sys.version_info[1]}')"],
            timeoutSeconds: 8
        )
        guard res.succeeded else { return nil }
        let parts = res.stdout.trimmingCharacters(in: .whitespacesAndNewlines).split(separator: ".")
        guard parts.count >= 2, let major = Int(parts[0]), let minor = Int(parts[1]) else {
            return nil
        }
        return (major, minor)
    }

    public func findBestPython(fm: FileManager) async -> String? {
        let existing = pythonCandidates(includeVenv: true).filter { fm.isExecutableFile(atPath: $0) }
        for path in existing {
            if let ver = await pythonVersion(at: path), ver.major > 3 || (ver.major == 3 && ver.minor >= 12) {
                return path
            }
        }
        return existing.first
    }

    private func checkPythonDeps(pythonPath: String?, needsNsz: Bool) async -> ToolchainComponentStatus {
        guard let py = pythonPath else {
            return ToolchainComponentStatus(
                name: L("Python 隔离环境", "Python Environment"),
                isReady: false,
                detail: L("未找到 Python 3.12+（点击将自动下载独立 Python 3.13 并安装依赖）", "Python 3.12+ not found (click to download standalone Python 3.13 and dependencies)"),
                fixKind: .setupPythonVenv
            )
        }
        let nszCheck = needsNsz ? ", 'nsz'" : ""
        let snippet = """
        import importlib, sys
        if sys.version_info < (3, 12):
            print(f'TOO_OLD:{sys.version_info[0]}.{sys.version_info[1]}')
            sys.exit(0)
        missing = []
        for m in ['lz4', 'capstone', 'fontTools', 'zbic'\(nszCheck)]:
            try: importlib.import_module(m)
            except Exception: missing.append(m)
        if sys.version_info < (3, 14):
            try: importlib.import_module('backports.zstd')
            except Exception: missing.append('backports.zstd')
        print('OK' if not missing else 'MISSING:' + ','.join(missing))
        """
        let res = await runner.run(executable: py, arguments: ["-c", snippet], timeoutSeconds: 10)
        let out = res.stdout.trimmingCharacters(in: .whitespacesAndNewlines)
        if res.succeeded && out == "OK" {
            return ToolchainComponentStatus(
                name: L("Python 隔离环境", "Python Environment"),
                isReady: true,
                resolvedPath: py,
                detail: needsNsz
                    ? L("lz4 · capstone · fontTools · zbic · nsz 已就绪", "lz4 · capstone · fontTools · zbic · nsz ready")
                    : L("依赖已就绪", "Dependencies ready")
            )
        }
        if out.hasPrefix("TOO_OLD:") {
            let ver = out.dropFirst(8)
            return ToolchainComponentStatus(
                name: L("Python 隔离环境", "Python Environment"),
                isReady: false,
                resolvedPath: py,
                detail: L(
                    "检测到 Python \(ver) 版本过低，需要 3.12+（点击将自动配置独立 Python 3.13）",
                    "Detected Python \(ver), but 3.12+ is required (click to set up standalone Python 3.13)"
                ),
                fixKind: .setupPythonVenv
            )
        }
        return ToolchainComponentStatus(
            name: L("Python 隔离环境", "Python Environment"),
            isReady: false,
            resolvedPath: py,
            detail: out.hasPrefix("MISSING:")
                ? L("缺少 Python 模块：\(out.dropFirst(8))", "Missing Python packages: \(out.dropFirst(8))")
                : L("需要 Python 3.12+ 隔离依赖环境", "Requires isolated Python 3.12+ environment"),
            fixKind: .setupPythonVenv
        )
    }

    // MARK: - Component Locators

    public func findDotnet10(fm: FileManager = .default, env: [String: String] = ProcessInfo.processInfo.environment) -> String? {
        var candidates = [
            paths.toolchainsDirectory.appendingPathComponent("dotnet/dotnet").path,
        ]
        if let root = env["DOTNET_ROOT"], !root.isEmpty {
            candidates.insert(root + "/dotnet", at: 0)
        }
        if includeSystemPaths {
            candidates.append(contentsOf: [
                "/opt/homebrew/opt/dotnet@10/bin/dotnet",
                "/opt/homebrew/bin/dotnet",
                "/usr/local/share/dotnet/dotnet",
            ])
        }
        return candidates.first { fm.isExecutableFile(atPath: $0) }
    }

    public func findJDK(fm: FileManager = .default, env: [String: String] = ProcessInfo.processInfo.environment) -> (String?, String?) {
        var homes: [String] = [
            paths.toolchainsDirectory.appendingPathComponent("jdk/Contents/Home").path,
            paths.toolchainsDirectory.appendingPathComponent("jdk").path,
        ]
        if let jh = env["JAVA_HOME"], !jh.isEmpty {
            homes.insert(jh, at: 0)
        }
        if includeSystemPaths {
            homes.append(contentsOf: [
                "/opt/homebrew/opt/openjdk@21/libexec/openjdk.jdk/Contents/Home",
                "/opt/homebrew/opt/openjdk/libexec/openjdk.jdk/Contents/Home",
            ])
        }
        for home in homes {
            let kt = home + "/bin/keytool"
            if fm.isExecutableFile(atPath: kt) {
                return (home, kt)
            }
        }
        if includeSystemPaths && fm.isExecutableFile(atPath: "/usr/bin/keytool") {
            return (nil, "/usr/bin/keytool")
        }
        return (nil, nil)
    }

    public func findDexTemplate(fm: FileManager = .default, env: [String: String] = ProcessInfo.processInfo.environment) -> String? {
        var candidates: [String] = []
        if runtime == nil, let override = env["KARTO_DEX_TEMPLATE"]?.trimmingCharacters(in: .whitespacesAndNewlines), !override.isEmpty {
            candidates.append(override)
        }
        if let root = repoRoot {
            candidates.append(root.appendingPathComponent("tools/dex_template/classes.dex").path)
            candidates.append(root.appendingPathComponent("\(BrandConfig.engineDirectoryName)/dm/android/apk/classes.dex").path)
        }
        return candidates.first { fm.fileExists(atPath: $0) }
    }

    public func hasJdkFreePacker(fm: FileManager = .default) -> Bool {
        guard let root = repoRoot else { return false }
        let toolsDir = root.appendingPathComponent("\(BrandConfig.engineDirectoryName)/dm/android/tools", isDirectory: true)
        return fm.fileExists(atPath: toolsDir.appendingPathComponent("mkapk.py").path)
            && fm.fileExists(atPath: toolsDir.appendingPathComponent("apksign.py").path)
    }

    public func findAndroidHome(fm: FileManager = .default, env: [String: String] = ProcessInfo.processInfo.environment) -> String? {
        var candidates: [String] = [
            paths.toolchainsDirectory.appendingPathComponent("android-sdk").path,
        ]
        if let ah = env["ANDROID_HOME"] ?? env["ANDROID_SDK_ROOT"], !ah.isEmpty {
            candidates.insert(ah, at: 0)
        }
        if includeSystemPaths {
            candidates.append(contentsOf: [
                "/opt/homebrew/share/android-commandlinetools",
                (NSHomeDirectory() as NSString).appendingPathComponent("Library/Android/sdk"),
            ])
        }
        return candidates.first { fm.fileExists(atPath: $0) }
    }

    private func findAdb(fm: FileManager, env: [String: String], androidHome: String?) -> String? {
        let privateAdb = paths.toolchainsDirectory.appendingPathComponent("android-sdk/platform-tools/adb").path
        if fm.isExecutableFile(atPath: privateAdb) {
            return privateAdb
        }
        if let ah = androidHome {
            let candidate = ah + "/platform-tools/adb"
            if fm.isExecutableFile(atPath: candidate) {
                return candidate
            }
        }
        guard includeSystemPaths else { return nil }
        return AdbClient.findAdbBinary(paths: paths, environment: env, fileManager: fm)
    }

    public func findXcodegen(fm: FileManager = .default) -> String? {
        var candidates = [
            paths.toolchainsDirectory.appendingPathComponent("xcodegen/bin/xcodegen").path,
            paths.toolchainsDirectory.appendingPathComponent("bin/xcodegen").path,
        ]
        if includeSystemPaths {
            candidates.append(contentsOf: [
                "/opt/homebrew/bin/xcodegen",
                "/usr/local/bin/xcodegen",
            ])
        }
        return candidates.first { fm.isExecutableFile(atPath: $0) }
    }

    private func findFirstSubdir(in dir: String, fm: FileManager) -> String? {
        guard let entries = try? fm.contentsOfDirectory(atPath: dir) else { return nil }
        let sorted = entries.filter { !$0.hasPrefix(".") }.sorted {
            $0.compare($1, options: .numeric) == .orderedDescending
        }
        guard let top = sorted.first else { return nil }
        return dir + "/" + top
    }
}

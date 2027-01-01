import Foundation

/// Runs real `droidplay-core` Mac and Android build scripts with Karto data/keystore/seed isolation,
/// streaming stdout/stderr lines in real time and supporting clean process-tree cancellation.
public final class ExportPipelineRunner: @unchecked Sendable {
    public let paths: KartoPaths
    public let repoRoot: URL
    public let runtime: RuntimeSnapshot?

    private let lock = NSLock()
    private var activeProcess: Process?
    private var cancelled = false

    public init(paths: KartoPaths, repoRoot: URL, runtime: RuntimeSnapshot? = nil) {
        self.runtime = runtime
        self.paths = paths
        self.repoRoot = (runtime?.directory ?? repoRoot).standardizedFileURL
    }

    public func cancel() {
        lock.lock()
        cancelled = true
        let proc = activeProcess
        lock.unlock()
        if let proc, proc.isRunning {
            let pid = proc.processIdentifier
            // Terminate child processes in group if possible, then main process.
            kill(-pid, SIGTERM)
            proc.terminate()
        }
    }

    public var isCancelled: Bool {
        lock.lock()
        defer { lock.unlock() }
        return cancelled
    }

    /// Builds the isolated environment dictionary shared by both Mac and Android engine invocations.
    public func buildEnvironment(toolchain: ResolvedToolchainPaths) -> [String: String] {
        var env = ProcessInfo.processInfo.environment
        env["KARTO_DATA_DIR"] = paths.root.path
        env["KARTO_KEYSTORE"] = paths.defaultKeystoreFile.path
        env["KARTO_BUILD_SEEDS_DIR"] = paths.buildSeedsDirectory.path
        env["PYTHONUNBUFFERED"] = "1"
        env["PYTHONDONTWRITEBYTECODE"] = "1"

        var extraPathParts: [String] = []
        if let py = toolchain.pythonPath {
            extraPathParts.append((py as NSString).deletingLastPathComponent)
        }
        if let dotnet = toolchain.dotnetPath {
            let dir = (dotnet as NSString).deletingLastPathComponent
            extraPathParts.append(dir)
            if env["DOTNET_ROOT"] == nil {
                let fm = FileManager.default
                let selfContainedFxr = (dir as NSString).appendingPathComponent("host/fxr")
                let homebrewLibexec = ((dir as NSString).deletingLastPathComponent as NSString).appendingPathComponent("libexec")
                if fm.fileExists(atPath: selfContainedFxr) {
                    env["DOTNET_ROOT"] = dir
                } else if fm.fileExists(atPath: homebrewLibexec) {
                    env["DOTNET_ROOT"] = homebrewLibexec
                } else {
                    env["DOTNET_ROOT"] = dir
                }
            }
        }
        if let jh = toolchain.javaHome {
            env["JAVA_HOME"] = jh
            extraPathParts.append(jh + "/bin")
        }
        if runtime != nil {
            env["KARTO_DEX_TEMPLATE"] = repoRoot.appendingPathComponent("tools/dex_template/classes.dex").path
            env["KARTO_SHELL_ICON"] = repoRoot.appendingPathComponent("frontend/Sources/KartoLauncher/Resources/Brand/KartoDockIcon.png").path
        } else if let dexTpl = toolchain.dexTemplatePath {
            env["KARTO_DEX_TEMPLATE"] = dexTpl
        }
        if let ah = toolchain.androidHome {
            env["ANDROID_HOME"] = ah
            env["ANDROID_SDK_ROOT"] = ah
            extraPathParts.append(ah + "/platform-tools")
        }
        if let adb = toolchain.adbPath {
            extraPathParts.append((adb as NSString).deletingLastPathComponent)
        }
        if let xcodegen = toolchain.xcodegenPath {
            extraPathParts.append((xcodegen as NSString).deletingLastPathComponent)
        }
        if let devDir = toolchain.developerDir, !devDir.isEmpty {
            env["DEVELOPER_DIR"] = devDir
        }
        extraPathParts.append(contentsOf: toolchain.appleToolDirectories)
        extraPathParts.append(contentsOf: ["/opt/homebrew/bin", "/usr/local/bin"])
        let existingPath = env["PATH"] ?? "/usr/bin:/bin"
        env["PATH"] = (extraPathParts + [existingPath]).joined(separator: ":")
        return env
    }

    private func workDirectory(_ request: ExportBuildRequest, _ platform: PlatformTarget) -> URL {
        let base = paths.root.appendingPathComponent("build-work/\(request.titleID)", isDirectory: true)
        guard let runtime else { return base }
        // The iOS shell library keeps an AOC reference after the session ends.
        let key = runtime.seedRoot(paths: paths, request: request, platform: platform)?.lastPathComponent
            ?? runtime.directory.lastPathComponent
        return base.appendingPathComponent(key, isDirectory: true)
    }

    private func seeds(_ request: ExportBuildRequest, _ platform: PlatformTarget) -> URL {
        guard let runtime else { return paths.buildSeedsDirectory }
        return runtime.seedRoot(paths: paths, request: request, platform: platform)
            ?? repoRoot.appendingPathComponent("scratch-seeds/\(platform.rawValue)")
    }

    public func resolvedInputDirectory(for request: ExportBuildRequest, platform: PlatformTarget = .macOS,
                                       fileManager: FileManager = .default) -> (url: URL, reusedSeed: Bool) {
        guard let tid = try? BrandConfig.normalizeTitleID(request.titleID) else { return (request.sourceDirectory, false) }
        let seedDir = seeds(request, platform).appendingPathComponent(tid, isDirectory: true)
        let manifest = seedDir.appendingPathComponent("seed.json")
        if runtime == nil, fileManager.fileExists(atPath: manifest.path) { return (seedDir, true) }
        guard let data = try? Data(contentsOf: manifest),
              let value = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              value["schema"] as? Int == 1, value["title_id"] as? String == tid,
              let ver = value["pkg_ver"] as? String, ver.range(of: "^v[0-9]+$", options: .regularExpression) != nil,
              let versions = value["versions"] as? [String: Any], versions[ver] != nil,
              fileManager.fileExists(atPath: seedDir.appendingPathComponent("extract/\(ver)/ExeFS/main").path),
              fileManager.fileExists(atPath: seedDir.appendingPathComponent("extract/\(ver)/RomFS.img").path) else { return (request.sourceDirectory, false) }
        return (seedDir, true)
    }

    public func commandForPlatform(
        _ platform: PlatformTarget,
        request: ExportBuildRequest,
        toolchain: ResolvedToolchainPaths,
        installOnlyRetry: Bool = false
    ) throws -> (executable: String, arguments: [String], outputDirectory: URL, reusedSeed: Bool) {
        guard let python = toolchain.pythonPath else {
            throw ExportPipelineError.missingPython
        }
        let engineRoot = repoRoot.appendingPathComponent(BrandConfig.engineDirectoryName, isDirectory: true)
        let (inputDir, reusedSeed) = resolvedInputDirectory(for: request, platform: platform)
        let safeGameName = sanitizeFilename(request.displayName)

        switch platform {
        case .macOS:
            if request.macEngine != .generic {
                let tunedDir = paths.tunedEnginesDirectory.appendingPathComponent(request.macEngine.rawValue, isDirectory: true)
                if !FileManager.default.fileExists(atPath: tunedDir.path) {
                    throw ExportPipelineError.tunedEngineNotInstalled(request.macEngine, expectedDirectory: tunedDir)
                }
            }
            let script = engineRoot.appendingPathComponent("scripts/build_ipa_from_nsp.py").path
            let macDir = request.exportRootDirectory.appendingPathComponent("mac", isDirectory: true)
            let appOut = macDir.appendingPathComponent("\(safeGameName).app", isDirectory: true)
            let workDir = workDirectory(request, platform)
            let bundleID = try BrandConfig.macGameBundleID(for: request.titleID)
            var args = [
                script,
                inputDir.path,
                "--platform", "mac-app",
                "--title-id", request.targetTitleID,
                "-o", appOut.path,
                "--work-dir", workDir.path,
                "--bundle-id", bundleID,
                "--save-seed", seeds(request, platform).path,
                "--progress", "json",
            ]
            if let programIndex = request.programIndex,
               programIndex > 0,
               !reusedSeed,
               !isDecryptedDumpDirectory(inputDir) {
                args.append(contentsOf: ["--program", String(programIndex)])
            }
            if request.requiresProdKeys && !reusedSeed {
                args.append(contentsOf: ["-k", paths.prodKeysFile.path])
            }
            if let customIcon = request.customAppIconURL {
                args.append(contentsOf: ["--icon", customIcon.path])
            } else if let fallbackIcon = request.fallbackAppIconURL {
                args.append(contentsOf: ["--fallback-icon", fallbackIcon.path])
            }
            if request.experimentalBuild {
                args.append("--provisional")
            }
            return (python, args, macDir, reusedSeed)

        case .android:
            let script = engineRoot.appendingPathComponent("scripts/build_android_from_nsp.py").path
            let androidDir = request.exportRootDirectory
                .appendingPathComponent("android", isDirectory: true)
                .appendingPathComponent(request.titleID, isDirectory: true)
            var args = [
                script,
                inputDir.path,
                "--game-apk",
                "--title-id", request.targetTitleID,
                "--out", androidDir.path,
                "--save-seed", seeds(request, platform).path,
                "--progress", "json",
            ]
            if request.requiresProdKeys && !reusedSeed {
                args.append(contentsOf: ["-k", paths.prodKeysFile.path])
            }
            if let sdk = toolchain.androidHome {
                args.append(contentsOf: ["--sdk", sdk])
            }
            if request.androidExternalRomfs {
                args.append("--romfs-beside")
            }
            if let turnipURL = request.androidTurnipDriverURL {
                args.append(contentsOf: ["--vk-driver", turnipURL.path])
            }
            if let customIcon = request.customAppIconURL,
               scriptSupportsOption(script, option: "--icon") {
                args.append(contentsOf: ["--icon", customIcon.path])
            } else if let fallbackIcon = request.fallbackAppIconURL,
                      scriptSupportsOption(script, option: "--fallback-icon") {
                args.append(contentsOf: ["--fallback-icon", fallbackIcon.path])
            }
            if !request.androidExportOnly {
                args.append("--install-game-apk")
                if let serial = request.targetDeviceSerial, !serial.isEmpty {
                    args.append(contentsOf: ["--serial", serial])
                }
            }
            if runtime == nil && installOnlyRetry {
                args.append("--keep-hosts")
            }
            return (python, args, androidDir, reusedSeed)

        case .iOS:
            let script = engineRoot.appendingPathComponent("scripts/build_ipa_from_nsp.py").path
            let workDir = workDirectory(request, platform)
            let fwDir = paths.iosShellFrameworksDirectory
            let bundleID = try BrandConfig.iosGameBundleID(for: request.titleID)
            var args = [
                script,
                inputDir.path,
                "--title-id", request.targetTitleID,
                "--shell-framework", fwDir.path,
                "--work-dir", workDir.path,
                "--bundle-id", bundleID,
                "--save-seed", seeds(request, platform).path,
                "--progress", "json",
            ]
            if let programIndex = request.programIndex,
               programIndex > 0,
               !reusedSeed,
               !isDecryptedDumpDirectory(inputDir) {
                args.append(contentsOf: ["--program", String(programIndex)])
            }
            if request.requiresProdKeys && !reusedSeed {
                args.append(contentsOf: ["-k", paths.prodKeysFile.path])
            }
            if let customIcon = request.customAppIconURL {
                args.append(contentsOf: ["--icon", customIcon.path])
            } else if let fallbackIcon = request.fallbackAppIconURL {
                args.append(contentsOf: ["--fallback-icon", fallbackIcon.path])
            }
            if request.experimentalBuild {
                args.append("--provisional")
            }
            return (python, args, fwDir, reusedSeed)

        case .windowsX64:
            throw ExportPipelineError.unsupportedPlatform(platform)
        }
    }

    public func runPlatformBuild(
        _ platform: PlatformTarget,
        request: ExportBuildRequest,
        toolchain: ResolvedToolchainPaths,
        installOnlyRetry: Bool = false,
        onLine: @escaping @Sendable (String) -> Void
    ) async throws -> ExportPlatformArtifacts {
        let cmd = try commandForPlatform(
            platform,
            request: request,
            toolchain: toolchain,
            installOnlyRetry: installOnlyRetry
        )
        try FileManager.default.createDirectory(at: cmd.outputDirectory, withIntermediateDirectories: true)
        var env = buildEnvironment(toolchain: toolchain)
        env["KARTO_BUILD_SEEDS_DIR"] = seeds(request, platform).path

        if platform == .iOS {
            return try await runIOSShellBuild(
                cmd: cmd,
                request: request,
                toolchain: toolchain,
                environment: env,
                installOnlyRetry: installOnlyRetry,
                onLine: onLine
            )
        }

        let exitCode = try await streamProcess(
            executable: cmd.executable,
            arguments: cmd.arguments,
            environment: env,
            workingDirectory: repoRoot,
            onLine: onLine
        )

        if isCancelled {
            throw ExportPipelineError.cancelled
        }
        guard exitCode == 0 else {
            throw ExportPipelineError.processFailed(exitCode: exitCode)
        }

        return try discoverArtifacts(for: platform, request: request, outputDirectory: cmd.outputDirectory)
    }

    public func discoverArtifacts(
        for platform: PlatformTarget,
        request: ExportBuildRequest,
        outputDirectory: URL,
        fileManager: FileManager = .default
    ) throws -> ExportPlatformArtifacts {
        let safeGameName = sanitizeFilename(request.displayName)
        switch platform {
        case .macOS:
            let expected = outputDirectory.appendingPathComponent("\(safeGameName).app", isDirectory: true)
            let resolved: URL?
            if fileManager.fileExists(atPath: expected.path) {
                resolved = expected
            } else {
                let contents = (try? fileManager.contentsOfDirectory(at: outputDirectory, includingPropertiesForKeys: nil)) ?? []
                resolved = contents.first { $0.pathExtension.lowercased() == "app" }
            }
            return ExportPlatformArtifacts(platform: .macOS, macAppURL: resolved)

        case .android:
            let pkg = try BrandConfig.androidGamePackage(for: request.titleID)
            let contents = (try? fileManager.contentsOfDirectory(at: outputDirectory, includingPropertiesForKeys: nil)) ?? []
            let apk = contents.first { $0.pathExtension.lowercased() == "apk" }
            let romfs = contents.first { $0.pathExtension.lowercased() == "romfs" }
            return ExportPlatformArtifacts(
                platform: .android,
                androidAPKURL: apk,
                androidRomfsURL: romfs,
                androidPackageID: pkg,
                installedDeviceName: request.androidExportOnly ? nil : request.targetDeviceName
            )

        case .iOS:
            let tid = try BrandConfig.normalizeTitleID(request.titleID)
            let fw = paths.iosShellFrameworksDirectory.appendingPathComponent("DmGame\(tid).framework", isDirectory: true)
            let romfs = paths.iosShellImagesDirectory
                .appendingPathComponent(tid, isDirectory: true)
                .appendingPathComponent("romfs.img", isDirectory: false)
            let app = paths.iosShellDerivedDataDirectory
                .appendingPathComponent("Build/Products/Release-iphoneos/Karto.app", isDirectory: true)
            return ExportPlatformArtifacts(
                platform: .iOS,
                iosFrameworkURL: fileManager.fileExists(atPath: fw.path) ? fw : nil,
                iosRomfsImageURL: fileManager.fileExists(atPath: romfs.path) ? romfs : nil,
                iosShellAppURL: fileManager.fileExists(atPath: app.path) ? app : nil,
                iosShellBundleID: request.iosShellBundleID,
                installedDeviceName: request.iosExportOnly ? nil : request.iosDeviceName
            )

        case .windowsX64:
            throw ExportPipelineError.unsupportedPlatform(platform)
        }
    }

    private func runIOSShellBuild(
        cmd: (executable: String, arguments: [String], outputDirectory: URL, reusedSeed: Bool),
        request: ExportBuildRequest,
        toolchain: ResolvedToolchainPaths,
        environment: [String: String],
        installOnlyRetry: Bool,
        onLine: @escaping @Sendable (String) -> Void
    ) async throws -> ExportPlatformArtifacts {
        let fm = FileManager.default
        let tid = try BrandConfig.normalizeTitleID(request.titleID)
        let expectedFramework = paths.iosShellFrameworksDirectory
            .appendingPathComponent("DmGame\(tid).framework", isDirectory: true)
        let expectedMslCache = paths.iosShellFrameworksDirectory
            .appendingPathComponent(".msl-cache/\(tid).json", isDirectory: false)

        final class CapturedPaths: @unchecked Sendable {
            private let lock = NSLock()
            var romfsPath: String?
            var aocPath: String?
            func ingest(_ line: String) {
                var text = line
                if line.hasPrefix("{"),
                   let data = line.data(using: .utf8),
                   let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                   let msg = obj["msg"] as? String {
                    text = msg
                }
                lock.lock()
                defer { lock.unlock() }
                if let range = text.range(of: "game files: ") {
                    romfsPath = String(text[range.upperBound...]).trimmingCharacters(in: .whitespacesAndNewlines)
                } else if let range = text.range(of: "add-on content: ") {
                    aocPath = String(text[range.upperBound...]).trimmingCharacters(in: .whitespacesAndNewlines)
                }
            }
        }

        let captured = CapturedPaths()
        let canReuseFramework = runtime == nil && installOnlyRetry
            && fm.fileExists(atPath: expectedFramework.appendingPathComponent("game.manifest.json").path)
            && fm.fileExists(atPath: expectedMslCache.path)

        if canReuseFramework {
            onLine(L(
                "[iOS] 复用已编译好的 \(expectedFramework.lastPathComponent)，直接进入共享壳签名与传输…",
                "[iOS] Reusing built \(expectedFramework.lastPathComponent); proceeding to shared shell signing and transfer..."
            ))
        } else {
            let exitCode = try await streamProcess(
                executable: cmd.executable,
                arguments: cmd.arguments,
                environment: environment,
                workingDirectory: repoRoot,
                onLine: { line in
                    captured.ingest(line)
                    onLine(line)
                }
            )
            if isCancelled {
                throw ExportPipelineError.cancelled
            }
            guard exitCode == 0 else {
                throw ExportPipelineError.processFailed(exitCode: exitCode)
            }
        }

        let seedDir: URL? = seeds(request, .iOS).appendingPathComponent(tid)
        let seedPkgVer: String? = seedDir.flatMap { dir in
            guard let data = try? Data(contentsOf: dir.appendingPathComponent("seed.json")),
                  let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let ver = obj["pkg_ver"] as? String, !ver.isEmpty else {
                return nil
            }
            return ver
        }
        let romfsCandidates: [URL] = [
            captured.romfsPath.map { URL(fileURLWithPath: $0) },
            seedPkgVer.flatMap { ver in seedDir?.appendingPathComponent("extract/\(ver)/RomFS.img", isDirectory: false) },
            seedDir?.appendingPathComponent("RomFS.img", isDirectory: false),
        ].compactMap { $0 }
        guard let sourceRomfs = romfsCandidates.first(where: { fm.fileExists(atPath: $0.path) }) else {
            throw IOSShellInstallError.missingRomfsSource(tid)
        }
        let aocCandidates: [URL] = [
            captured.aocPath.map { URL(fileURLWithPath: $0, isDirectory: true) },
            seedDir?.appendingPathComponent("extract/aoc", isDirectory: true),
            seedDir?.appendingPathComponent("aoc", isDirectory: true),
        ].compactMap { $0 }
        let sourceAoc = aocCandidates.first { fm.fileExists(atPath: $0.path) }

        guard let python = toolchain.pythonPath else {
            throw ExportPipelineError.missingPython
        }
        let installer = IOSShellInstall(paths: paths, repoRoot: repoRoot, workspace: runtime?.directory)
        let outcome = try await installer.installOrExport(
            request: request,
            sourceRomfs: sourceRomfs,
            sourceAoc: sourceAoc,
            pythonPath: python,
            environment: environment,
            onLine: onLine
        )
        return ExportPlatformArtifacts(
            platform: .iOS,
            iosFrameworkURL: outcome.frameworkURL,
            iosRomfsImageURL: outcome.romfsImageURL,
            iosShellAppURL: outcome.shellAppURL,
            iosShellBundleID: outcome.bundleID,
            installedDeviceName: outcome.installedDeviceName
        )
    }

    private func streamProcess(
        executable: String,
        arguments: [String],
        environment: [String: String],
        workingDirectory: URL,
        onLine: @escaping @Sendable (String) -> Void
    ) async throws -> Int32 {
        try await withCheckedThrowingContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                let process = Process()
                process.executableURL = URL(fileURLWithPath: executable)
                process.arguments = arguments
                process.environment = environment
                process.currentDirectoryURL = workingDirectory
                process.standardInput = FileHandle.nullDevice

                let pipe = Pipe()
                process.standardOutput = pipe
                process.standardError = pipe

                self.lock.lock()
                if self.cancelled {
                    self.lock.unlock()
                    continuation.resume(returning: 130)
                    return
                }
                // Serialize cancellation with launch so cancel() cannot miss a not-yet-running child.
                do {
                    try process.run()
                    self.activeProcess = process
                    self.lock.unlock()
                } catch {
                    self.activeProcess = nil
                    self.lock.unlock()
                    continuation.resume(throwing: error)
                    return
                }

                // Close parent write end so readData reads until EOF cleanly.
                pipe.fileHandleForWriting.closeFile()
                let reader = pipe.fileHandleForReading
                var buffer = Data()

                while true {
                    let chunk = reader.availableData
                    if chunk.isEmpty { break }
                    buffer.append(chunk)
                    while let nlIndex = buffer.firstIndex(of: 0x0A) {
                        let lineData = buffer[..<nlIndex]
                        buffer.removeSubrange(...nlIndex)
                        if let line = String(data: lineData, encoding: .utf8) {
                            onLine(line.trimmingCharacters(in: CharacterSet(charactersIn: "\r")))
                        }
                    }
                }
                if !buffer.isEmpty, let tail = String(data: buffer, encoding: .utf8) {
                    onLine(tail.trimmingCharacters(in: CharacterSet(charactersIn: "\r\n")))
                }

                process.waitUntilExit()
                self.lock.lock()
                self.activeProcess = nil
                self.lock.unlock()
                continuation.resume(returning: process.terminationStatus)
            }
        }
    }

    private func scriptSupportsOption(_ scriptPath: String, option: String) -> Bool {
        guard let text = try? String(contentsOfFile: scriptPath, encoding: .utf8) else {
            return false
        }
        return text.contains("'\(option)'") || text.contains("\"\(option)\"")
    }

    private func isDecryptedDumpDirectory(_ url: URL, fileManager: FileManager = .default) -> Bool {
        fileManager.fileExists(atPath: url.appendingPathComponent("exefs/main.npdm", isDirectory: false).path)
            || fileManager.fileExists(atPath: url.appendingPathComponent("base/exefs/main.npdm", isDirectory: false).path)
    }

    private func sanitizeFilename(_ raw: String) -> String {
        let forbidden = CharacterSet(charactersIn: "/:\\?%*|\"<>")
        let parts = raw.components(separatedBy: forbidden).filter { !$0.isEmpty }
        let joined = parts.joined(separator: " ").trimmingCharacters(in: .whitespacesAndNewlines)
        return joined.isEmpty ? "KartoGame" : joined
    }
}

public enum ExportPipelineError: Error, LocalizedError, Equatable, Sendable {
    case missingPython
    case unsupportedPlatform(PlatformTarget)
    case tunedEngineNotInstalled(MacEngineOption, expectedDirectory: URL)
    case cancelled
    case processFailed(exitCode: Int32)

    public var errorDescription: String? {
        switch self {
        case .missingPython:
            return L("未找到可用的 Python 隔离环境", "No usable isolated Python environment found")
        case .unsupportedPlatform(let p):
            return L("\(p.displayName) 暂不支持在 macOS MVP 中直接构建", "\(p.displayName) cannot be built directly on macOS")
        case .tunedEngineNotInstalled(let engine, let dir):
            let repoHint = engine.repositorySlug.map { L("（上游：\($0)）", " (upstream: \($0))") } ?? ""
            return L(
                "尚未拉取 \(engine.shortName)\(repoHint) 到 \(dir.path)；请先切换回「通用引擎」或拉取对应特调引擎后再构建",
                "\(engine.shortName)\(repoHint) has not been cloned to \(dir.path) yet. Switch back to Universal Engine or install the tuned engine first."
            )
        case .cancelled:
            return L("已取消出包", "Export cancelled")
        case .processFailed(let code):
            return L("构建进程异常退出（代码 \(code)）", "Build process exited abnormally (code \(code))")
        }
    }
}

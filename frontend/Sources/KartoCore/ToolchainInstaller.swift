// SPDX-License-Identifier: MIT
// Copyright (c) 2026 Karto Contributors

import CryptoKit
import Darwin
import Foundation

public enum MacHostArchitecture: String, Sendable, Equatable {
    case arm64
    case x86_64

    public static var current: MacHostArchitecture {
        #if arch(arm64)
        return .arm64
        #else
        return .x86_64
        #endif
    }

    public var dotnetRID: String {
        self == .arm64 ? "osx-arm64" : "osx-x64"
    }

    public var microsoftJdkArch: String {
        self == .arm64 ? "aarch64" : "x64"
    }

    public var androidHostArch: String {
        self == .arm64 ? "aarch64" : "x64"
    }
}

public enum DigestAlgorithm: String, Sendable, Equatable {
    case sha1
    case sha256
    case sha512
}

public struct VerifiedDownloadAsset: Sendable, Equatable {
    public let name: String
    public let url: URL
    public let checksum: String?
    public let algorithm: DigestAlgorithm?

    public init(
        name: String,
        url: URL,
        checksum: String? = nil,
        algorithm: DigestAlgorithm? = nil
    ) {
        self.name = name
        self.url = url
        self.checksum = checksum
        self.algorithm = algorithm
    }
}

public enum ToolchainInstallError: Error, LocalizedError, Equatable, Sendable {
    case networkFailure(String)
    case metadataParseFailed(String)
    case checksumMismatch(asset: String, algorithm: String, expected: String, actual: String)
    case extractionFailed(String)
    case commandFailed(String)

    public var errorDescription: String? {
        switch self {
        case .networkFailure(let detail):
            return L("下载失败：\(detail)", "Download failed: \(detail)")
        case .metadataParseFailed(let detail):
            return L("解析官方版本清单失败：\(detail)", "Failed to parse official release manifest: \(detail)")
        case .checksumMismatch(let asset, let algo, _, _):
            return L(
                "\(asset) 完整性校验失败（\(algo.uppercased()) 不匹配），已放弃安装，请重试",
                "\(asset) integrity check failed (\(algo.uppercased()) mismatch); installation aborted, please retry"
            )
        case .extractionFailed(let detail):
            return L("解压安装失败：\(detail)", "Extraction failed: \(detail)")
        case .commandFailed(let detail):
            return detail
        }
    }
}

public protocol ToolchainNetworkFetching: Sendable {
    func fetchData(from url: URL) async throws -> Data
    func downloadFile(from url: URL, to destination: URL) async throws
}

public struct URLSessionToolchainFetcher: ToolchainNetworkFetching {
    private static let userAgent = "Karto-ToolchainInstaller/1.0"

    public init() {}

    public func fetchData(from url: URL) async throws -> Data {
        var request = URLRequest(url: url, timeoutInterval: 45)
        request.setValue(Self.userAgent, forHTTPHeaderField: "User-Agent")
        let (data, response) = try await URLSession.shared.data(for: request)
        if let http = response as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
            throw ToolchainInstallError.networkFailure("HTTP \(http.statusCode) (\(url.host ?? url.absoluteString))")
        }
        return data
    }

    public func downloadFile(from url: URL, to destination: URL) async throws {
        var request = URLRequest(url: url, timeoutInterval: 300)
        request.setValue(Self.userAgent, forHTTPHeaderField: "User-Agent")
        let (tempURL, response) = try await URLSession.shared.download(for: request)
        if let http = response as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
            try? FileManager.default.removeItem(at: tempURL)
            throw ToolchainInstallError.networkFailure("HTTP \(http.statusCode) (\(url.lastPathComponent))")
        }
        let fm = FileManager.default
        try fm.createDirectory(at: destination.deletingLastPathComponent(), withIntermediateDirectories: true)
        if fm.fileExists(atPath: destination.path) {
            try fm.removeItem(at: destination)
        }
        try fm.moveItem(at: tempURL, to: destination)
    }
}

/// Homebrew-free macOS toolchain installer writing strictly into Karto's private
/// `~/Library/Application Support/Karto/toolchains/` directory without requiring sudo or Homebrew.
public struct ToolchainInstaller: Sendable {
    public static let dotnet10MetadataURL = URL(
        string: "https://builds.dotnet.microsoft.com/dotnet/release-metadata/10.0/releases.json"
    )!
    public static let androidRepositoryBaseURL = "https://dl.google.com/android/repository/"
    public static let androidRepositoryXMLURL = URL(
        string: "https://dl.google.com/android/repository/repository2-3.xml"
    )!
    public static let xcodegenReleaseZipURL = URL(
        string: "https://github.com/yonaskolb/XcodeGen/releases/latest/download/xcodegen.zip"
    )!
    public static let xcodeAppStoreURL = "macappstore://apps.apple.com/app/id497799835"
    public static let xcodeWebStoreURL = "https://apps.apple.com/app/xcode/id497799835"

    public let paths: KartoPaths
    public let runner: any CommandRunning
    public let fetcher: any ToolchainNetworkFetching
    public let architecture: MacHostArchitecture

    public init(
        paths: KartoPaths = .resolved(),
        runner: any CommandRunning = SystemCommandRunner(),
        fetcher: any ToolchainNetworkFetching = URLSessionToolchainFetcher(),
        architecture: MacHostArchitecture = .current
    ) {
        self.paths = paths
        self.runner = runner
        self.fetcher = fetcher
        self.architecture = architecture
    }

    // MARK: - Official Metadata & Pinned Asset Resolvers (Deterministic & Unit-Testable)

    /// Pinned official `astral-sh/python-build-standalone` CPython 3.13.18 archive with SHA-256 verification.
    /// Avoids macOS's built-in Python 3.9 stub and avoids GitHub API rate limits.
    public static func pinnedStandalonePythonAsset(for arch: MacHostArchitecture) -> VerifiedDownloadAsset {
        switch arch {
        case .arm64:
            return VerifiedDownloadAsset(
                name: "Python 3.13.18 (Apple Silicon)",
                url: URL(string: "https://github.com/astral-sh/python-build-standalone/releases/download/20261215/cpython-3.13.18%2B20261215-aarch64-apple-darwin-install_only_stripped.tar.gz")!,
                checksum: "d48c41b0e03bb060c3a87e18b00e4b1947671fb0286fa6c9066e1637f40c82c8",
                algorithm: .sha256
            )
        case .x86_64:
            return VerifiedDownloadAsset(
                name: "Python 3.13.18 (Intel)",
                url: URL(string: "https://github.com/astral-sh/python-build-standalone/releases/download/20261215/cpython-3.13.18%2B20261215-x86_64-apple-darwin-install_only_stripped.tar.gz")!,
                checksum: "f42a1c210e73a27dcbecb5bafc0ef6733b5d9f2606c73fc714ecef3e3428cfc0",
                algorithm: .sha256
            )
        }
    }

    public static func microsoftJdk21ArchiveURL(for arch: MacHostArchitecture) -> URL {
        URL(string: "https://aka.ms/download-jdk/microsoft-jdk-21-macOS-\(arch.microsoftJdkArch).tar.gz")!
    }

    public static func microsoftJdk21ChecksumURL(for arch: MacHostArchitecture) -> URL {
        URL(string: "https://aka.ms/download-jdk/microsoft-jdk-21-macOS-\(arch.microsoftJdkArch).tar.gz.sha256sum.txt")!
    }

    public static func parseDotnet10Release(
        from jsonData: Data,
        arch: MacHostArchitecture
    ) throws -> VerifiedDownloadAsset {
        guard let root = try? JSONSerialization.jsonObject(with: jsonData) as? [String: Any],
              let latestSDK = root["latest-sdk"] as? String, !latestSDK.isEmpty,
              let releases = root["releases"] as? [[String: Any]] else {
            throw ToolchainInstallError.metadataParseFailed(
                L(".NET 10 releases.json 缺少 latest-sdk 或 releases 字段", ".NET 10 releases.json is missing latest-sdk or releases")
            )
        }
        let targetRID = arch.dotnetRID
        for release in releases {
            guard let sdk = release["sdk"] as? [String: Any],
                  (sdk["version"] as? String) == latestSDK,
                  let files = sdk["files"] as? [[String: Any]] else {
                continue
            }
            for file in files {
                guard (file["rid"] as? String) == targetRID,
                      let name = file["name"] as? String, name.hasSuffix(".tar.gz"),
                      let urlString = file["url"] as? String, let url = URL(string: urlString),
                      let hash = file["hash"] as? String, !hash.isEmpty else {
                    continue
                }
                return VerifiedDownloadAsset(
                    name: ".NET SDK \(latestSDK) (\(targetRID))",
                    url: url,
                    checksum: hash.lowercased(),
                    algorithm: .sha512
                )
            }
        }
        throw ToolchainInstallError.metadataParseFailed(
            L("未在官方清单中找到 .NET SDK \(latestSDK) 的 \(targetRID) 安装包", "No \(targetRID) archive for .NET SDK \(latestSDK) in official manifest")
        )
    }

    public static func parseMicrosoftJdk21Checksum(from text: String) throws -> String {
        let token = text
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .split(whereSeparator: { $0.isWhitespace })
            .first
            .map(String.init) ?? ""
        let lower = token.lowercased()
        guard lower.count == 64, lower.unicodeScalars.allSatisfy({
            ($0.value >= 0x30 && $0.value <= 0x39) || ($0.value >= 0x61 && $0.value <= 0x66)
        }) else {
            throw ToolchainInstallError.metadataParseFailed(
                L("OpenJDK 21 SHA-256 校验文件内容异常", "Invalid OpenJDK 21 SHA-256 checksum file")
            )
        }
        return lower
    }

    public static func parseAndroidCmdlineTools(
        from xmlData: Data,
        arch: MacHostArchitecture
    ) throws -> VerifiedDownloadAsset {
        let delegate = AndroidRepositoryXMLDelegate()
        let parser = XMLParser(data: xmlData)
        parser.delegate = delegate
        guard parser.parse() else {
            throw ToolchainInstallError.metadataParseFailed(
                L("Android repository2-3.xml 解析失败", "Failed to parse Android repository2-3.xml")
            )
        }
        let macArchives = delegate.cmdlineToolsArchives.filter { $0.hostOS == "macosx" }
        guard !macArchives.isEmpty else {
            throw ToolchainInstallError.metadataParseFailed(
                L("Android 官方仓库未提供 macOS 版命令行工具", "No macOS Android command-line tools found in official repository")
            )
        }
        let preferred = macArchives.first { $0.hostArch == arch.androidHostArch }
            ?? macArchives.first { $0.hostArch == nil || $0.hostArch?.isEmpty == true }
            ?? macArchives.first!
        guard let url = URL(string: androidRepositoryBaseURL + preferred.urlPath) else {
            throw ToolchainInstallError.metadataParseFailed(
                L("Android 命令行工具下载地址无效：\(preferred.urlPath)", "Invalid Android command-line tools URL: \(preferred.urlPath)")
            )
        }
        return VerifiedDownloadAsset(
            name: L("Android 命令行工具 (\(preferred.hostArch ?? "macosx"))", "Android Command-Line Tools (\(preferred.hostArch ?? "macosx"))"),
            url: url,
            checksum: preferred.sha1?.lowercased(),
            algorithm: preferred.sha1 != nil ? .sha1 : nil
        )
    }

    // MARK: - Private Toolchain Installers (Zero Homebrew / Zero Sudo)

    public func installStandalonePython313() async throws -> URL {
        let asset = Self.pinnedStandalonePythonAsset(for: architecture)
        let destDir = paths.toolchainsDirectory.appendingPathComponent("python", isDirectory: true)
        try await downloadAndExtract(
            asset: asset,
            archiveExtension: "tar.gz",
            destination: destDir,
            unwrapSingleTopDirectory: true,
            entryPoints: ["bin/python3"]
        )
        return destDir.appendingPathComponent("bin/python3")
    }

    public func installDotnet10() async throws -> URL {
        let metaData = try await fetcher.fetchData(from: Self.dotnet10MetadataURL)
        let asset = try Self.parseDotnet10Release(from: metaData, arch: architecture)
        let destDir = paths.toolchainsDirectory.appendingPathComponent("dotnet", isDirectory: true)
        try await downloadAndExtract(
            asset: asset,
            archiveExtension: "tar.gz",
            destination: destDir,
            unwrapSingleTopDirectory: false,
            entryPoints: ["dotnet"]
        )
        return destDir.appendingPathComponent("dotnet")
    }

    public func installJdk21() async throws -> URL {
        let checksumURL = Self.microsoftJdk21ChecksumURL(for: architecture)
        let checksumData = try await fetcher.fetchData(from: checksumURL)
        let checksumText = String(data: checksumData, encoding: .utf8) ?? ""
        let expectedSHA256 = try Self.parseMicrosoftJdk21Checksum(from: checksumText)
        let asset = VerifiedDownloadAsset(
            name: "Microsoft OpenJDK 21",
            url: Self.microsoftJdk21ArchiveURL(for: architecture),
            checksum: expectedSHA256,
            algorithm: .sha256
        )
        let destDir = paths.toolchainsDirectory.appendingPathComponent("jdk", isDirectory: true)
        try await downloadAndExtract(
            asset: asset,
            archiveExtension: "tar.gz",
            destination: destDir,
            unwrapSingleTopDirectory: true,
            entryPoints: ["Contents/Home/bin/java", "bin/java"]
        )
        let home = destDir.appendingPathComponent("Contents/Home")
        return FileManager.default.isExecutableFile(atPath: home.appendingPathComponent("bin/java").path) ? home : destDir
    }

    public func installXcodegen() async throws -> URL {
        let asset = VerifiedDownloadAsset(
            name: "XcodeGen",
            url: Self.xcodegenReleaseZipURL,
            checksum: nil,
            algorithm: nil
        )
        let destDir = paths.toolchainsDirectory.appendingPathComponent("xcodegen", isDirectory: true)
        try await downloadAndExtract(
            asset: asset,
            archiveExtension: "zip",
            destination: destDir,
            unwrapSingleTopDirectory: true,
            entryPoints: ["bin/xcodegen"], verifyVersion: true
        )
        return destDir.appendingPathComponent("bin/xcodegen")
    }

    public func installAndroidCmdlineTools(into sdkRoot: URL) async throws -> URL {
        let xmlData = try await fetcher.fetchData(from: Self.androidRepositoryXMLURL)
        let asset = try Self.parseAndroidCmdlineTools(from: xmlData, arch: architecture)
        let latestDir = sdkRoot
            .appendingPathComponent("cmdline-tools", isDirectory: true)
            .appendingPathComponent("latest", isDirectory: true)
        try await downloadAndExtract(
            asset: asset,
            archiveExtension: "zip",
            destination: latestDir,
            unwrapSingleTopDirectory: true,
            entryPoints: ["bin/sdkmanager", "bin/android"], additionalExecutables: ["bin/avdmanager"]
        )
        return latestDir
    }

    // MARK: - Xcode Actions

    public func openXcodeAppStore() async -> CommandResult {
        let res = await runner.run(executable: "/usr/bin/open", arguments: [Self.xcodeAppStoreURL], timeoutSeconds: 15)
        if res.succeeded {
            return res
        }
        return await runner.run(executable: "/usr/bin/open", arguments: [Self.xcodeWebStoreURL], timeoutSeconds: 15)
    }

    public func openXcodeApp(at appURL: URL) async -> CommandResult {
        await runner.run(executable: "/usr/bin/open", arguments: ["-a", appURL.path], timeoutSeconds: 15)
    }

    public func downloadMetalToolchain(developerDir: String?) async -> CommandResult {
        var env = ProcessInfo.processInfo.environment
        if let developerDir, !developerDir.isEmpty {
            env["DEVELOPER_DIR"] = developerDir
        }
        return await runner.run(
            executable: "/usr/bin/xcodebuild",
            arguments: ["-downloadComponent", "MetalToolchain"],
            environment: env,
            timeoutSeconds: 600
        )
    }

    // MARK: - Download, Stream Checksum & Atomic Extraction Helpers

    public static func computeDigest(of fileURL: URL, algorithm: DigestAlgorithm) throws -> String {
        let handle = try FileHandle(forReadingFrom: fileURL)
        defer { try? handle.close() }
        switch algorithm {
        case .sha1:
            var hasher = Insecure.SHA1()
            while let chunk = try handle.read(upToCount: 1024 * 1024), !chunk.isEmpty {
                hasher.update(data: chunk)
            }
            return hasher.finalize().map { String(format: "%02x", $0) }.joined()
        case .sha256:
            var hasher = SHA256()
            while let chunk = try handle.read(upToCount: 1024 * 1024), !chunk.isEmpty {
                hasher.update(data: chunk)
            }
            return hasher.finalize().map { String(format: "%02x", $0) }.joined()
        case .sha512:
            var hasher = SHA512()
            while let chunk = try handle.read(upToCount: 1024 * 1024), !chunk.isEmpty {
                hasher.update(data: chunk)
            }
            return hasher.finalize().map { String(format: "%02x", $0) }.joined()
        }
    }

    func downloadAndExtract(
        asset: VerifiedDownloadAsset,
        archiveExtension: String,
        destination: URL,
        unwrapSingleTopDirectory: Bool,
        entryPoints: [String],
        additionalExecutables: [String] = [],
        verifyVersion: Bool = false
    ) async throws {
        let fm = FileManager.default
        let downloadsDir = paths.toolchainsDirectory.appendingPathComponent(".downloads", isDirectory: true)
        try fm.createDirectory(at: downloadsDir, withIntermediateDirectories: true)
        let archiveURL = downloadsDir.appendingPathComponent("karto-\(UUID().uuidString).\(archiveExtension)", isDirectory: false)
        let partialDir = destination.deletingLastPathComponent()
            .appendingPathComponent(".\(destination.lastPathComponent).partial-\(UUID().uuidString)", isDirectory: true)
        defer {
            try? fm.removeItem(at: archiveURL)
            try? fm.removeItem(at: partialDir)
        }

        try await fetcher.downloadFile(from: asset.url, to: archiveURL)

        if let expected = asset.checksum, let algo = asset.algorithm {
            let actual = try Self.computeDigest(of: archiveURL, algorithm: algo)
            guard actual.lowercased() == expected.lowercased() else {
                throw ToolchainInstallError.checksumMismatch(
                    asset: asset.name,
                    algorithm: algo.rawValue,
                    expected: expected,
                    actual: actual
                )
            }
        }

        try fm.createDirectory(at: partialDir, withIntermediateDirectories: true)
        let extractRes: CommandResult
        if archiveExtension == "zip" {
            extractRes = await runner.run(
                executable: "/usr/bin/ditto",
                arguments: ["-xk", archiveURL.path, partialDir.path],
                timeoutSeconds: 300
            )
        } else {
            extractRes = await runner.run(
                executable: "/usr/bin/tar",
                arguments: ["-xzf", archiveURL.path, "-C", partialDir.path],
                timeoutSeconds: 300
            )
        }
        guard extractRes.succeeded else {
            throw ToolchainInstallError.extractionFailed(extractRes.combinedOutput)
        }

        let sourceToInstall: URL
        if unwrapSingleTopDirectory {
            let entries = (try? fm.contentsOfDirectory(
                at: partialDir,
                includingPropertiesForKeys: [.isDirectoryKey],
                options: [.skipsHiddenFiles]
            )) ?? []
            if entries.count == 1,
               (try? entries[0].resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true {
                sourceToInstall = entries[0]
            } else {
                sourceToInstall = partialDir
            }
        } else {
            sourceToInstall = partialDir
        }

        // Validate in staging. Both paths are on the same volume, so the old tree
        // remains available until a single successful swap moves it into staging.
        let candidates = entryPoints.map { sourceToInstall.appendingPathComponent($0) }
        let stagedRoot = sourceToInstall.resolvingSymlinksInPath().path + "/"
        for url in candidates + additionalExecutables.map({ sourceToInstall.appendingPathComponent($0) })
            where fm.fileExists(atPath: url.path) {
            let resolved = url.resolvingSymlinksInPath()
            guard resolved.path.hasPrefix(stagedRoot),
                  try resolved.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile == true else {
                throw ToolchainInstallError.extractionFailed(L("无效工具路径", "Invalid tool path"))
            }
            if archiveExtension == "zip" {
                try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: resolved.path)
            }
        }
        guard let bin = candidates.first(where: { fm.isExecutableFile(atPath: $0.path) }) else {
            throw ToolchainInstallError.extractionFailed(
                L("\(asset.name) 缺少可执行文件", "Missing executable for \(asset.name)")
            )
        }
        if verifyVersion {
            let result = await runner.run(executable: bin.path, arguments: ["--version"], timeoutSeconds: 10)
            guard result.succeeded else {
                throw ToolchainInstallError.commandFailed(
                    L("\(asset.name) 无法运行", "Could not run \(asset.name)") + " " + result.combinedOutput
                )
            }
        }
        if fm.fileExists(atPath: destination.path) {
            guard renamex_np(sourceToInstall.path, destination.path, UInt32(RENAME_SWAP)) == 0 else {
                throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
            }
        } else {
            try fm.moveItem(at: sourceToInstall, to: destination)
        }
    }
}

private final class AndroidRepositoryXMLDelegate: NSObject, XMLParserDelegate {
    struct ArchiveRecord {
        var hostOS: String?
        var hostArch: String?
        var urlPath: String
        var sha1: String?
    }

    var cmdlineToolsArchives: [ArchiveRecord] = []

    private var inCmdlineLatestPackage = false
    private var inArchive = false
    private var inComplete = false
    private var currentText = ""

    private var hostOS: String?
    private var hostArch: String?
    private var urlPath: String?
    private var sha1: String?

    func parser(
        _ parser: XMLParser,
        didStartElement elementName: String,
        namespaceURI: String?,
        qualifiedName qName: String?,
        attributes attributeDict: [String: String] = [:]
    ) {
        let local = elementName.split(separator: ":").last.map(String.init) ?? elementName
        currentText = ""

        if local == "remotePackage", attributeDict["path"] == "cmdline-tools;latest" {
            inCmdlineLatestPackage = true
        } else if inCmdlineLatestPackage, local == "archive" {
            inArchive = true
            hostOS = nil
            hostArch = nil
            urlPath = nil
            sha1 = nil
        } else if inArchive, local == "complete" {
            inComplete = true
        }
    }

    func parser(_ parser: XMLParser, foundCharacters string: String) {
        if inArchive {
            currentText += string
        }
    }

    func parser(
        _ parser: XMLParser,
        didEndElement elementName: String,
        namespaceURI: String?,
        qualifiedName qName: String?
    ) {
        let local = elementName.split(separator: ":").last.map(String.init) ?? elementName
        let trimmed = currentText.trimmingCharacters(in: .whitespacesAndNewlines)

        if inArchive {
            switch local {
            case "host-os":
                hostOS = trimmed
            case "host-arch":
                hostArch = trimmed
            case "url" where inComplete:
                urlPath = trimmed
            case "checksum" where inComplete:
                sha1 = trimmed
            case "complete":
                inComplete = false
            case "archive":
                if let urlPath, !urlPath.isEmpty {
                    cmdlineToolsArchives.append(
                        ArchiveRecord(hostOS: hostOS, hostArch: hostArch, urlPath: urlPath, sha1: sha1)
                    )
                }
                inArchive = false
            default:
                break
            }
        }
        if local == "remotePackage" {
            inCmdlineLatestPackage = false
        }
        currentText = ""
    }
}

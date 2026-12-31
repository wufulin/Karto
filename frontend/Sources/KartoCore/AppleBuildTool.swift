// SPDX-License-Identifier: MIT
import Foundation

/// Command-line dependencies checked by the pinned Apple build script.
enum AppleBuildTool: String, CaseIterable {
    case zstd, glslangValidator

    var fix: ToolchainFixKind { self == .zstd ? .installZstd : .installGlslang }

    func asset(for architecture: MacHostArchitecture) -> VerifiedDownloadAsset {
        let arm = architecture == .arm64
        let arch = arm ? "aarch64" : "x86_64"
        let package: String
        let version: String
        let hash: String
        // SHA-256 from the corresponding JuliaBinaryWrappers Artifacts.toml manifests.
        switch self {
        case .zstd:
            package = "Zstd"
            version = "1.6.0"
            hash = arm
                ? "7d5cf5b4591fb9b971dc3f7811cb66013b6be2c904687c85ea07923755790a3d"
                : "506c08d73f5f3b1623b4065d784f2bac2841b46cd7b333e76032f4d710d4b7dc"
        case .glslangValidator:
            package = "glslang"
            version = "15.0.0"
            hash = arm
                ? "e15598ad5b62af12cd1d3f33c6f7e6782af23be4f96d07c0af6e8a32480ed1bb"
                : "ae3a6960c13bde6e8d6a79c4e9755cf97c193501b4ddd53961923c48730cac47"
        }
        let release = "\(package)-v\(version)+\(self == .zstd ? 1 : 0)"
        let file = "\(package).v\(version).\(arch)-apple-darwin.tar.gz"
        return VerifiedDownloadAsset(
            name: rawValue,
            url: URL(string: "https://github.com/JuliaBinaryWrappers/\(package)_jll.jl/releases/download/\(release)/\(file)")!,
            checksum: hash, algorithm: .sha256
        )
    }

    func directory(in paths: KartoPaths) -> URL {
        paths.toolchainsDirectory.appendingPathComponent(rawValue, isDirectory: true)
    }

    func inspect(using probe: ToolchainProbe) async -> ToolchainComponentStatus {
        var dirs = [directory(in: probe.paths).appendingPathComponent("bin").path]
        if probe.includeSystemPaths {
            dirs += ["/opt/homebrew/bin", "/usr/local/bin"]
            dirs += (ProcessInfo.processInfo.environment["PATH"] ?? "").split(separator: ":").map(String.init)
        }
        for dir in dirs {
            let path = dir + "/" + rawValue
            guard FileManager.default.isExecutableFile(atPath: path) else { continue }
            let result = await probe.runner.run(executable: path, arguments: ["--version"], timeoutSeconds: 8)
            if result.succeeded {
                return ToolchainComponentStatus(name: rawValue, isReady: true, resolvedPath: path, detail: L("已就绪", "Ready"))
            }
        }
        return ToolchainComponentStatus(
            name: rawValue, isReady: false,
            detail: L("构建需要 \(rawValue)，可安装到 Karto 私有目录", "Builds require \(rawValue). Install it in Karto’s private directory."),
            fixKind: fix
        )
    }
}

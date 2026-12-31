import Foundation

/// Metadata extracted from a validated custom ARM64 Vulkan driver package (`.adpkg.zip`, `.zip`, or `.so`),
/// such as Mesa Turnip for Qualcomm Snapdragon Adreno GPUs (`Phase E3.3`).
public struct TurnipDriverInfo: Equatable, Codable, Sendable {
    public let sourceURL: URL
    public let libraryName: String
    public let displayName: String
    public let driverVersion: String?
    public let vendor: String?
    public let minApi: Int?
    public let byteCount: UInt64

    public init(
        sourceURL: URL,
        libraryName: String,
        displayName: String,
        driverVersion: String? = nil,
        vendor: String? = nil,
        minApi: Int? = nil,
        byteCount: UInt64
    ) {
        self.sourceURL = sourceURL
        self.libraryName = libraryName
        self.displayName = displayName
        self.driverVersion = driverVersion
        self.vendor = vendor
        self.minApi = minApi
        self.byteCount = byteCount
    }

    public var summaryText: String {
        var parts: [String] = [displayName]
        if let ver = driverVersion, !ver.isEmpty, !displayName.contains(ver) {
            parts.append(ver)
        }
        if displayName != libraryName {
            parts.append(libraryName)
        }
        parts.append(Self.formatBytes(byteCount))
        return parts.joined(separator: " · ")
    }

    private static func formatBytes(_ bytes: UInt64) -> String {
        let mib = Double(bytes) / (1024.0 * 1024.0)
        if mib >= 1.0 {
            return String(format: "%.1f MB", mib)
        }
        let kib = Double(bytes) / 1024.0
        if kib >= 1.0 {
            return String(format: "%.1f KB", kib)
        }
        return "\(bytes) B"
    }
}

public enum TurnipDriverError: LocalizedError, Equatable, Sendable {
    case fileNotFound(String)
    case unsupportedExtension(String)
    case invalidZipArchive(String)
    case invalidMetaJson(String)
    case missingDriverLibrary(String)
    case invalidLibraryFilename(String)
    case invalidElfHeader(String)
    case wrongArchitecture(foundMachine: UInt16)

    public var errorDescription: String? {
        switch self {
        case .fileNotFound(let path):
            return L("找不到驱动文件：\(path)", "Driver file not found: \(path)")
        case .unsupportedExtension(let name):
            return L(
                "不支持的驱动文件格式（\(name)）：请选择 AdrenoTools 驱动包 (.adpkg.zip / .zip) 或 ARM64 .so 文件",
                "Unsupported driver format (\(name)): choose an AdrenoTools package (.adpkg.zip / .zip) or ARM64 .so file"
            )
        case .invalidZipArchive(let detail):
            return L("驱动压缩包损坏或格式不受支持：\(detail)", "Corrupted or unsupported driver archive: \(detail)")
        case .invalidMetaJson(let detail):
            return L("驱动包内 meta.json 无法解析：\(detail)", "Could not parse meta.json inside driver package: \(detail)")
        case .missingDriverLibrary(let detail):
            return L("驱动包内未找到有效的 Vulkan .so 动态库：\(detail)", "No valid Vulkan .so library found in driver package: \(detail)")
        case .invalidLibraryFilename(let name):
            return L("驱动动态库文件名不合法：\(name)", "Invalid driver library filename: \(name)")
        case .invalidElfHeader(let detail):
            return L("不是有效的 64 位 Android ELF 动态库（.so）：\(detail)", "Not a valid 64-bit Android ELF library (.so): \(detail)")
        case .wrongArchitecture(let machine):
            return L(
                "驱动架构不匹配：需要 ARM64 (EM_AARCH64=183)，当前文件为 e_machine=\(machine)",
                "Driver architecture mismatch: requires ARM64 (EM_AARCH64=183), found e_machine=\(machine)"
            )
        }
    }
}

/// Pure-Foundation validator for AdrenoTools `.adpkg.zip` / `.zip` bundles and standalone ARM64 `.so` Vulkan drivers.
public enum TurnipDriverValidator {
    private static let elfMagic: [UInt8] = [0x7F, 0x45, 0x4C, 0x46]
    private static let emAArch64: UInt16 = 183
    private static let etDyn: UInt16 = 3

    public static func inspect(at url: URL, fileManager: FileManager = .default) throws -> TurnipDriverInfo {
        let stdURL = url.standardizedFileURL
        guard fileManager.fileExists(atPath: stdURL.path) else {
            throw TurnipDriverError.fileNotFound(stdURL.path)
        }
        let lowerName = stdURL.lastPathComponent.lowercased()
        if lowerName.hasSuffix(".zip") {
            let archiveData = try Data(contentsOf: stdURL)
            return try inspectZipData(archiveData, sourceURL: stdURL)
        }
        if lowerName.hasSuffix(".so") {
            let libName = try sanitizeLibraryName(stdURL.lastPathComponent)
            let data = try Data(contentsOf: stdURL)
            try validateArm64ElfSharedObject(data, label: libName)
            return TurnipDriverInfo(
                sourceURL: stdURL,
                libraryName: libName,
                displayName: libName,
                byteCount: UInt64(data.count)
            )
        }
        throw TurnipDriverError.unsupportedExtension(stdURL.lastPathComponent)
    }

    public static func validateArm64ElfSharedObject(_ data: Data, label: String) throws {
        guard data.count >= 64 else {
            throw TurnipDriverError.invalidElfHeader(L("\(label) 长度不足 64 字节", "\(label) is shorter than 64 bytes"))
        }
        let bytes = [UInt8](data.prefix(64))
        guard Array(bytes[0..<4]) == elfMagic else {
            throw TurnipDriverError.invalidElfHeader(L("\(label) 缺少 \\x7fELF 魔数", "\(label) is missing the \\x7fELF magic header"))
        }
        guard bytes[4] == 2, bytes[5] == 1 else {
            throw TurnipDriverError.invalidElfHeader(L("\(label) 需为 64 位小端 ELF", "\(label) must be a 64-bit little-endian ELF"))
        }
        let eType = UInt16(bytes[16]) | (UInt16(bytes[17]) << 8)
        let eMachine = UInt16(bytes[18]) | (UInt16(bytes[19]) << 8)
        guard eType == etDyn else {
            throw TurnipDriverError.invalidElfHeader(L("\(label) 需为 ET_DYN 共享库（当前 e_type=\(eType)）", "\(label) must be an ET_DYN shared library (found e_type=\(eType))"))
        }
        guard eMachine == emAArch64 else {
            throw TurnipDriverError.wrongArchitecture(foundMachine: eMachine)
        }
    }

    private static func sanitizeLibraryName(_ raw: String) throws -> String {
        let normalized = raw.replacingOccurrences(of: "\\", with: "/")
        let base = (normalized as NSString).lastPathComponent.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !base.isEmpty,
              base.lowercased().hasSuffix(".so"),
              !base.contains(".."),
              !base.contains("/"),
              base.range(of: #"^[A-Za-z0-9._+-]+\.so$"#, options: .regularExpression) != nil
        else {
            throw TurnipDriverError.invalidLibraryFilename(raw)
        }
        return base
    }

    // MARK: - Minimal Pure-Foundation ZIP Reader (Stored + Deflate)

    private struct ZipCentralEntry {
        let name: String
        let method: UInt16
        let compressedSize: Int
        let uncompressedSize: Int
        let localHeaderOffset: Int
    }

    private static func inspectZipData(_ archive: Data, sourceURL: URL) throws -> TurnipDriverInfo {
        let entries = try parseZipEntries(archive)
        let files = entries.filter { !$0.name.hasSuffix("/") && !$0.name.hasPrefix("__MACOSX/") }

        var metaDict: [String: Any] = [:]
        if let metaEntry = files.first(where: { ($0.name as NSString).lastPathComponent == "meta.json" }) {
            let metaBytes = try extractZipEntry(metaEntry, from: archive)
            guard let obj = try? JSONSerialization.jsonObject(with: metaBytes),
                  let dict = obj as? [String: Any]
            else {
                throw TurnipDriverError.invalidMetaJson(L("JSON 结构无效", "Invalid JSON object"))
            }
            metaDict = dict
        }

        let targetEntry: ZipCentralEntry
        let libName: String
        if let rawLib = (metaDict["libraryName"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines),
           !rawLib.isEmpty {
            libName = try sanitizeLibraryName(rawLib)
            guard let found = files.first(where: { ($0.name as NSString).lastPathComponent == libName }) else {
                throw TurnipDriverError.missingDriverLibrary(L("meta.json 指定的 \(libName) 不在压缩包中", "\(libName) declared in meta.json is missing from the archive"))
            }
            targetEntry = found
        } else {
            let soEntries = files.filter { $0.name.lowercased().hasSuffix(".so") }
            guard !soEntries.isEmpty else {
                throw TurnipDriverError.missingDriverLibrary(L("压缩包中没有任何 .so 文件", "No .so file found in the archive"))
            }
            guard soEntries.count == 1 else {
                throw TurnipDriverError.missingDriverLibrary(L("压缩包内含多个 .so 文件但缺少 meta.json libraryName", "Archive has multiple .so files without meta.json libraryName"))
            }
            targetEntry = soEntries[0]
            libName = try sanitizeLibraryName(targetEntry.name)
        }

        let soData = try extractZipEntry(targetEntry, from: archive)
        try validateArm64ElfSharedObject(soData, label: libName)

        let rawName = (metaDict["name"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
        let fallbackStem = sourceURL.deletingPathExtension().lastPathComponent
            .replacingOccurrences(of: ".adpkg", with: "")
        let displayName = (rawName?.isEmpty == false) ? rawName! : fallbackStem
        let version = (metaDict["driverVersion"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
        let vendor = (metaDict["vendor"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
        let minApi = metaDict["minApi"] as? Int

        return TurnipDriverInfo(
            sourceURL: sourceURL,
            libraryName: libName,
            displayName: displayName,
            driverVersion: (version?.isEmpty == false) ? version : nil,
            vendor: (vendor?.isEmpty == false) ? vendor : nil,
            minApi: minApi,
            byteCount: UInt64(soData.count)
        )
    }

    private static func readU16(_ data: Data, _ offset: Int) -> UInt16 {
        UInt16(data[offset]) | (UInt16(data[offset + 1]) << 8)
    }

    private static func readU32(_ data: Data, _ offset: Int) -> UInt32 {
        UInt32(data[offset])
            | (UInt32(data[offset + 1]) << 8)
            | (UInt32(data[offset + 2]) << 16)
            | (UInt32(data[offset + 3]) << 24)
    }

    private static func parseZipEntries(_ data: Data) throws -> [ZipCentralEntry] {
        guard data.count >= 22 else {
            throw TurnipDriverError.invalidZipArchive(L("文件过小", "File too small"))
        }
        let minSearch = max(0, data.count - 65_557)
        var eocdOffset: Int?
        var idx = data.count - 22
        while idx >= minSearch {
            if readU32(data, idx) == 0x0605_4B50 {
                eocdOffset = idx
                break
            }
            idx -= 1
        }
        guard let eocd = eocdOffset else {
            throw TurnipDriverError.invalidZipArchive(L("未找到 ZIP EOCD 目录尾", "ZIP EOCD footer not found"))
        }
        let entryCount = Int(readU16(data, eocd + 10))
        let cdSize = Int(readU32(data, eocd + 12))
        let cdOffset = Int(readU32(data, eocd + 16))
        guard cdOffset >= 0, cdSize >= 0, cdOffset + cdSize <= data.count else {
            throw TurnipDriverError.invalidZipArchive(L("ZIP 中央目录偏移越界", "ZIP central directory offset out of bounds"))
        }

        var entries: [ZipCentralEntry] = []
        var pos = cdOffset
        for _ in 0..<entryCount {
            guard pos + 46 <= data.count, readU32(data, pos) == 0x0201_4B50 else {
                throw TurnipDriverError.invalidZipArchive(L("中央目录项签名无效", "Invalid central directory entry signature"))
            }
            let method = readU16(data, pos + 10)
            let compSize = Int(readU32(data, pos + 20))
            let uncompSize = Int(readU32(data, pos + 24))
            let nameLen = Int(readU16(data, pos + 28))
            let extraLen = Int(readU16(data, pos + 30))
            let commentLen = Int(readU16(data, pos + 32))
            let localOff = Int(readU32(data, pos + 42))
            guard pos + 46 + nameLen + extraLen + commentLen <= data.count else {
                throw TurnipDriverError.invalidZipArchive(L("中央目录项长度越界", "Central directory entry length out of bounds"))
            }
            let nameData = data.subdata(in: (pos + 46)..<(pos + 46 + nameLen))
            let name = String(data: nameData, encoding: .utf8)
                ?? String(data: nameData, encoding: .isoLatin1)
                ?? ""
            entries.append(ZipCentralEntry(
                name: name,
                method: method,
                compressedSize: compSize,
                uncompressedSize: uncompSize,
                localHeaderOffset: localOff
            ))
            pos += 46 + nameLen + extraLen + commentLen
        }
        return entries
    }

    private static func extractZipEntry(_ entry: ZipCentralEntry, from data: Data) throws -> Data {
        let loc = entry.localHeaderOffset
        guard loc >= 0, loc + 30 <= data.count, readU32(data, loc) == 0x0403_4B50 else {
            throw TurnipDriverError.invalidZipArchive(L("本地文件头偏移无效（\(entry.name)）", "Invalid local file header offset (\(entry.name))"))
        }
        let nameLen = Int(readU16(data, loc + 26))
        let extraLen = Int(readU16(data, loc + 28))
        let payloadStart = loc + 30 + nameLen + extraLen
        let payloadEnd = payloadStart + entry.compressedSize
        guard payloadStart >= 0, payloadEnd <= data.count else {
            throw TurnipDriverError.invalidZipArchive(L("压缩数据范围越界（\(entry.name)）", "Compressed data range out of bounds (\(entry.name))"))
        }
        let slice = data.subdata(in: payloadStart..<payloadEnd)
        switch entry.method {
        case 0:
            return slice
        case 8:
            do {
                return try (slice as NSData).decompressed(using: .zlib) as Data
            } catch {
                throw TurnipDriverError.invalidZipArchive(L("Deflate 解压失败（\(entry.name)）：\(error.localizedDescription)", "Deflate decompression failed (\(entry.name)): \(error.localizedDescription)"))
            }
        default:
            throw TurnipDriverError.invalidZipArchive(L("不支持的 ZIP 压缩算法（method=\(entry.method)，仅支持 Stored/Deflate）", "Unsupported ZIP compression method=\(entry.method) (only Stored/Deflate supported)"))
        }
    }
}

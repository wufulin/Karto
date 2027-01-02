import CryptoKit
import Foundation

public enum UpdateError: Error, Equatable {
    case unsupported, network, invalid, changed, state, system, space(Int64), busy
}

public struct ReleaseVersion: Comparable, Sendable {
    private let parts: [String]
    public let prerelease: [String]

    public init(_ text: String) throws {
        let pattern = #"^(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)(-[A-Za-z0-9-]+(\.[A-Za-z0-9-]+)*)?(\+[A-Za-z0-9-]+(\.[A-Za-z0-9-]+)*)?\z"#
        guard text.count <= 256, text.range(of: pattern, options: .regularExpression) != nil else {
            throw UpdateError.invalid
        }
        let base = text.prefix { $0 != "+" }.split(separator: "-", maxSplits: 1)
        parts = base[0].split(separator: ".").map(String.init)
        prerelease = base.count == 2 ? base[1].split(separator: ".").map(String.init) : []
        guard !prerelease.contains(where: { $0.count > 1 && $0.first == "0" && $0.allSatisfy(\.isNumber) })
        else { throw UpdateError.invalid }
    }

    public static func < (lhs: Self, rhs: Self) -> Bool {
        for (x, y) in zip(lhs.parts + lhs.prerelease, rhs.parts + rhs.prerelease) where x != y {
            let a = x.allSatisfy(\.isNumber), b = y.allSatisfy(\.isNumber)
            if a != b { return a }
            if a && x.count != y.count { return x.count < y.count }
            return x < y
        }
        if lhs.prerelease.isEmpty != rhs.prerelease.isEmpty { return rhs.prerelease.isEmpty }
        return lhs.prerelease.count < rhs.prerelease.count
    }
}

public typealias UpdateCopy = [String: [String]]
typealias UpdateKeys = [String: [String: String]]

public struct UpdateNotice: Decodable, Sendable {
    public let id: String
    let platform, minVersion, maxVersion: String
    let expiresAt: Date
    public let text: UpdateCopy
}
public struct UpdateTarget: Equatable, Sendable {
    public let id, version: String
    public let build: Int
    public let notes: UpdateCopy
    let file: Artifact
    public var size: Int { file.size }
}
public struct UpdateOffer: Sendable {
    public var target: UpdateTarget?
    public var notices: [UpdateNotice]
}

private struct Envelope: Decodable {
    let keyId: String
    let signature: Data
    let payload: Data?
}
private struct Index: Decodable {
    struct Pointer: Decodable {
        let state: String
        let manifestUrl, manifestSha256: String?
    }
    let schemaVersion, revision: Int
    let channel: String
    let issuedAt, expiresAt: Date
    let targets: [String: Pointer]
    let revokedSha256: [String]
    let notices: [UpdateNotice]
}
private struct Manifest: Decodable {
    let schemaVersion, buildNumber: Int
    let releaseVersion, sourceCommit: String
    let notes: UpdateCopy
    let artifacts: [String: Artifact]
}
struct Artifact: Decodable, Equatable, Sendable {
    struct Signature: Decodable, Equatable, Sendable {
        let kind, keyId: String
        let value: Data
    }
    let platform, installerType, minOs, url, sha256, systemSignature: String
    let size: Int
    let signature: Signature
    let sparkle: SparkleMetadata?
}

protocol UpdateSource: Sendable {
    func get(_ url: String, limit: Int) async throws -> Data
    func systemCheck(_ file: URL) async throws
    func availableSpace(_ directory: URL) throws -> Int64?
}

extension UpdateSource {
    func availableSpace(_ directory: URL) throws -> Int64? {
        try directory.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey])
            .volumeAvailableCapacityForImportantUsage
    }
}

public struct UpdatePreferences: Codable, Sendable {
    public var autoCheck: Bool? = nil
    public var skippedVersion: String? = nil
    public var seenNoticeIDs: [String]? = nil
    var channel: String? = "stable"
    public init() {}
}

private struct Revision: Codable, Equatable {
    let revision: Int
    let sha256: String
}

public struct StableUpdate: Sendable {
    #if KARTO_GU3 && arch(arm64)
    // Only the dedicated arm64 rehearsal binary can reach this isolated TLS origin.
    static let feed = "https://localhost:18443/stable.json"
    static let releases = "https://localhost:18443/v"
    #else
    static let feed = "https://wufulin.github.io/Karto/updates/v1/stable.json"
    static let releases = "https://github.com/wufulin/Karto/releases/download/v"
    #endif
    static let slot = "macos-arm64-dmg"
    public let directory: URL
    public let version: String
    let build: Int
    let keys: UpdateKeys
    let source: any UpdateSource
    let clock: @Sendable () -> Date

    public init(paths: KartoPaths) {
        let bundle = Bundle.main
        let resource = CompatibilityCatalog.resolveResourceBundle()
            .url(forResource: "update-keys", withExtension: "json")!
        let trusted = try! JSONDecoder().decode(UpdateKeys.self, from: Data(contentsOf: resource))
        let writable = FileManager.default.isWritableFile(atPath: bundle.bundleURL.path)
        let installed = bundle.bundleIdentifier == BrandConfig.macLauncherBundleID && writable
        self.init(directory: paths.root.appendingPathComponent("updates"),
                  version: bundle.object(forInfoDictionaryKey: "KartoReleaseVersion") as? String ?? "dev",
                  build: installed ? (bundle.object(forInfoDictionaryKey: "KartoBuildNumber") as? Int ?? 0) : 0,
                  keys: trusted, source: DesktopUpdateSource())
    }

    init(directory: URL, version: String, build: Int, keys: UpdateKeys, source: any UpdateSource,
         clock: @escaping @Sendable () -> Date = { Date() }) {
        self.directory = directory
        self.version = version
        self.build = build
        self.keys = keys
        self.source = source
        self.clock = clock
    }

    private func locked<T>(_ action: () throws -> T) throws -> T {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let fd = open(directory.appendingPathComponent("state.lock").path, O_CREAT | O_RDWR | O_NOFOLLOW, 0o600)
        guard fd >= 0 else { throw UpdateError.state }
        defer { close(fd) }
        guard flock(fd, LOCK_EX | LOCK_NB) == 0 else { throw UpdateError.busy }
        return try action()
    }

    private func read<T: Decodable>(_ name: String) throws -> T? {
        do { return try JSONDecoder().decode(T.self, from: Data(contentsOf: directory.appendingPathComponent(name))) }
        catch CocoaError.fileReadNoSuchFile { return nil }
        catch { throw UpdateError.state }
    }
    private func save<T: Encodable>(_ value: T, _ name: String) throws {
        do { try JSONEncoder().encode(value).write(to: directory.appendingPathComponent(name), options: .atomic) }
        catch { throw UpdateError.state }
    }
    public func preferences() throws -> UpdatePreferences {
        let pref: UpdatePreferences = try read("preferences.json") ?? UpdatePreferences()
        guard pref.channel ?? "stable" == "stable" else { throw UpdateError.state }
        return pref
    }
    public func updatePreferences(_ change: (inout UpdatePreferences) -> Void) throws -> UpdatePreferences {
        try locked {
            var value = try preferences()
            change(&value)
            // Preserve fields owned by newer clients during a manual rollback.
            let path = directory.appendingPathComponent("preferences.json")
            var object = [String: Any]()
            if FileManager.default.fileExists(atPath: path.path) {
                guard let original = try JSONSerialization.jsonObject(with: Data(contentsOf: path)) as? [String: Any]
                else { throw UpdateError.state }
                object = original
            }
            object["autoCheck"] = value.autoCheck
            object["channel"] = value.channel
            object["skippedVersion"] = value.skippedVersion
            object["seenNoticeIDs"] = value.seenNoticeIDs
            try JSONSerialization.data(withJSONObject: object).write(to: path, options: .atomic)
            return value
        }
    }

    public func check(automatic: Bool) async throws -> UpdateOffer? {
        try Task.checkCancellation()
        guard build >= 10000, keys["channel"]?.isEmpty == false else { throw UpdateError.unsupported }
        let pref = try preferences()
        let now = clock().timeIntervalSince1970
        let shouldCheck = try locked {
            if automatic {
                guard pref.autoCheck ?? true else { return false }
                let last: Double? = try read("last-check.json")
                if let last, now - last < 86400 { return false }
            }
            try save(now, "last-check.json")
            return true
        }
        guard shouldCheck else { return nil }
        var offer = try await resolve()
        if automatic {
            offer.notices.removeAll { pref.seenNoticeIDs?.contains($0.id) == true }
            if offer.target?.version == pref.skippedVersion { offer.target = nil }
        }
        return offer
    }

    private func verify(_ data: Data, _ signature: Data, _ role: String, _ key: String) throws {
        guard let encoded = keys[role]?[key], let raw = Data(base64Encoded: encoded),
              let pk = try? Curve25519.Signing.PublicKey(rawRepresentation: raw),
              pk.isValidSignature(signature, for: data) else { throw UpdateError.invalid }
    }
    static func hash(_ bytes: Data) -> String {
        SHA256.hash(data: bytes).map { String(format: "%02x", $0) }.joined()
    }
    private func digest(_ text: String) -> Bool {
        text.utf8.count == 64 && text.allSatisfy { $0.isHexDigit && !$0.isUppercase }
    }
    private func cache(_ hash: String) -> URL { directory.appendingPathComponent(hash + ".dmg") }

    private func discard(_ file: URL) throws {
        // unlink never descends into a directory occupying a cache filename.
        if unlink(file.path) != 0 && errno != ENOENT { throw UpdateError.state }
    }

    private func resolve() async throws -> UpdateOffer {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let body = try await source.get(Self.feed, limit: 1 << 20)
        let envelope = try decoder.decode(Envelope.self, from: body)
        guard let raw = envelope.payload else { throw UpdateError.invalid }
        try verify(raw, envelope.signature, "channel", envelope.keyId)
        let index = try decoder.decode(Index.self, from: raw)
        try Task.checkCancellation()
        let now = clock()
        guard index.schemaVersion == 1, index.channel == "stable", index.revision > 0,
              index.issuedAt <= now, index.expiresAt > now, index.revokedSha256.allSatisfy(digest)
        else { throw UpdateError.invalid }
        let revision = Revision(revision: index.revision, sha256: Self.hash(raw))
        try locked {
            if let last: Revision = try read("revision.json") {
                guard last.revision > 0, digest(last.sha256) else { throw UpdateError.state }
                guard revision.revision > last.revision ||
                        (revision.revision == last.revision && revision.sha256 == last.sha256)
                else { throw UpdateError.invalid }
            }
            try save(revision, "revision.json")
            for hash in index.revokedSha256 { try discard(cache(hash)) }
        }
        let current = try ReleaseVersion(version)
        let notices = try index.notices.filter { notice in
            guard notice.platform == "macos-arm64", notice.expiresAt > now else { return false }
            return try ReleaseVersion(notice.minVersion) <= current && current <= ReleaseVersion(notice.maxVersion)
        }
        var offer = UpdateOffer(notices: notices)
        guard let pointer = index.targets[Self.slot], pointer.state != "paused" else { return offer }
        guard pointer.state == "active", let url = pointer.manifestUrl, let id = pointer.manifestSha256,
              url.hasPrefix(Self.releases), url.hasSuffix("/update-manifest.json"), digest(id)
        else { throw UpdateError.invalid }
        let next = String(url.dropFirst(Self.releases.count).dropLast("/update-manifest.json".count))
        let candidate = try ReleaseVersion(next)
        guard candidate.prerelease.isEmpty else { throw UpdateError.invalid }
        let bytes = try await source.get(url, limit: 1 << 20)
        guard Self.hash(bytes) == id else { throw UpdateError.invalid }
        let sig = try decoder.decode(Envelope.self, from: await source.get(url + ".sig", limit: 4096))
        try verify(bytes, sig.signature, "manifest", sig.keyId)
        let manifest = try decoder.decode(Manifest.self, from: bytes)
        guard manifest.schemaVersion == 1, manifest.releaseVersion == next,
              manifest.sourceCommit.count == 40, manifest.sourceCommit.allSatisfy(\.isHexDigit),
              (10000...99999999).contains(manifest.buildNumber) else { throw UpdateError.invalid }
        guard candidate > current, manifest.buildNumber > build else { return offer }
        guard let file = manifest.artifacts[Self.slot], file.platform == "macos-arm64", file.installerType == "dmg",
              file.url == "\(Self.releases)\(next)/Karto-\(next)-macos-arm64.dmg",
              (1...268435456).contains(file.size), digest(file.sha256), file.signature.kind == "ed25519",
              keys["dmg"]?[file.signature.keyId] != nil else { throw UpdateError.invalid }
        let os = ProcessInfo.processInfo.operatingSystemVersion
        guard file.systemSignature == "notarized",
              try ReleaseVersion(file.minOs) <= ReleaseVersion("\(os.majorVersion).\(os.minorVersion).\(os.patchVersion)")
        else { throw UpdateError.system }
        // Another instance may have observed a withdrawal while we fetched the manifest.
        try locked {
            guard try read("revision.json") == revision, index.expiresAt > clock() else { throw UpdateError.changed }
        }
        if !index.revokedSha256.contains(file.sha256) {
            offer.target = UpdateTarget(id: id, version: next, build: manifest.buildNumber, notes: manifest.notes, file: file)
        }
        return offer
    }

    func recheck(_ confirmed: UpdateTarget) async throws {
        try Task.checkCancellation()
        guard try await resolve().target == confirmed else { throw UpdateError.changed }
        try Task.checkCancellation()
    }

    public func download(_ confirmed: UpdateTarget) async throws -> URL {
        let file = confirmed.file
        func verifyFile(_ data: Data) throws {
            guard data.count == file.size, Self.hash(data) == file.sha256 else { throw UpdateError.invalid }
            try verify(data, file.signature.value, "dmg", file.signature.keyId)
        }
        try await recheck(confirmed)
        let path = cache(file.sha256)
        if !FileManager.default.fileExists(atPath: path.path) {
            if let available = try source.availableSpace(directory), available < file.size {
                throw UpdateError.space(Int64(file.size) - available)
            }
            let data = try await source.get(file.url, limit: file.size)
            try Task.checkCancellation()
            try verifyFile(data)
            let temp = directory.appendingPathComponent(UUID().uuidString + ".part")
            defer { try? discard(temp) }
            try data.write(to: temp, options: .withoutOverwriting)
            try FileManager.default.moveItem(at: temp, to: path)
        }
        func verifyCache() throws {
            let info = try path.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey])
            guard info.isRegularFile == true, info.isSymbolicLink != true, info.fileSize == file.size else {
                throw UpdateError.invalid
            }
            try verifyFile(Data(contentsOf: path))
        }
        do {
            try verifyCache()
            try await source.systemCheck(path)
        } catch {
            try? discard(path)
            throw error
        }
        try await recheck(confirmed)
        do { try verifyCache() }
        catch {
            try? discard(path)
            throw error
        }
        return path
    }
}

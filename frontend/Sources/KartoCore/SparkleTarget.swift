import Foundation
import CryptoKit

/// A second signature on the same final DMG. U1 remains usable without this role.
struct SparkleMetadata: Decodable, Equatable, Sendable {
    let appcastUrl, keyId: String
    let appcastSha256: String?
    let edSignature: Data
}

public struct SparkleTarget: Equatable, Sendable {
    public let appcastURL, version, bundleVersion, publicKey, signature, url, sha256: String
    public let size: Int
    let appcastHash: String

    init(_ target: UpdateTarget, metadata: SparkleMetadata, publicKey: String, appcastHash: String) {
        appcastURL = metadata.appcastUrl
        self.appcastHash = appcastHash
        version = target.version
        bundleVersion = Self.bundleBuild(target.build)
        self.publicKey = publicKey
        signature = metadata.edSignature.base64EncodedString()
        url = target.file.url
        size = target.size
        sha256 = target.file.sha256
    }

    public static func bundleBuild(_ build: Int) -> String {
        "\(build / 10000).\(build / 100 % 100).\(build % 100)"
    }

    public func matches(enclosure: [String: String]) -> Bool {
        enclosure == [
            "url": url, "length": String(size), "type": "application/octet-stream",
            "kartoSHA256": sha256, "kartoBundleID": BrandConfig.macLauncherBundleID,
            "sparkle:edSignature": signature
        ]
    }
}

extension StableUpdate {
    public func sparkleTarget(_ target: UpdateTarget, publicKey: String) -> SparkleTarget? {
        guard let metadata = target.file.sparkle, metadata.edSignature.count == 64,
              metadata.appcastUrl == "\(Self.releases)\(target.version)/appcast.xml",
              let feedHash = metadata.appcastSha256, feedHash.utf8.count == 64,
              keys["sparkle"]?[metadata.keyId] == publicKey,
              Data(base64Encoded: publicKey)?.count == 32,
              !keys.contains(where: { $0.key != "sparkle" && $0.value.values.contains(publicKey) })
        else { return nil }
        return SparkleTarget(target, metadata: metadata, publicKey: publicKey, appcastHash: feedHash)
    }

    /// Reuse only a verified U1 cache. Never start another download during handoff.
    public func reviewInstall(_ target: UpdateTarget, pin: SparkleTarget) async throws {
        guard sparkleTarget(target, publicKey: pin.publicKey) == pin else { throw UpdateError.changed }
        _ = try preferences()
        let path = directory.appendingPathComponent(pin.sha256 + ".dmg")
        let info = try path.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey])
        guard info.isRegularFile == true, info.isSymbolicLink != true, info.fileSize == pin.size,
              let key = Data(base64Encoded: pin.publicKey), let signature = Data(base64Encoded: pin.signature)
        else { throw UpdateError.invalid }
        let bytes = try Data(contentsOf: path)
        guard bytes.count == pin.size, Self.hash(bytes) == pin.sha256,
              try Curve25519.Signing.PublicKey(rawRepresentation: key).isValidSignature(signature, for: bytes)
        else { throw UpdateError.invalid }
        try await source.systemCheck(path)
        let feed = try await source.get(pin.appcastURL, limit: 1 << 20)
        guard Self.hash(feed) == pin.appcastHash else { throw UpdateError.invalid }
        try await recheck(target)
    }
}

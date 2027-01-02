import Foundation
import XCTest
@testable import KartoCore

/// Replay the exact signing job artifacts without contacting a public server or launching an app.
/// Gatekeeper runs on both mounted images in the packaging job, before this protocol check.
private actor PairSource: UpdateSource {
    let root: URL
    let digest: String
    var channel = "site/stable.json"

    init(root: URL, digest: String) {
        self.root = root
        self.digest = digest
    }

    func use(_ snapshot: String) { channel = "withdrawals/" + snapshot + ".json" }

    func get(_ url: String, limit: Int) throws -> Data {
        let origin = "https://localhost:18443/"
        guard url.hasPrefix(origin) else { throw UpdateError.invalid }
        let relative = url == StableUpdate.feed ? channel : "site/" + url.dropFirst(origin.count)
        let data = try Data(contentsOf: root.appendingPathComponent(String(relative)))
        guard data.count <= limit else { throw UpdateError.invalid }
        return data
    }

    func systemCheck(_ file: URL) throws {
        guard StableUpdate.hash(try Data(contentsOf: file)) == digest else { throw UpdateError.system }
    }
}

final class GU3RehearsalTests: XCTestCase, @unchecked Sendable {
    func testDefaultRootIsolation() {
        let home = FileManager.default.temporaryDirectory
        let root = KartoPaths.resolved(environment: [:], homeDirectory: home).root
        #if KARTO_GU3 && arch(arm64)
        XCTAssertEqual(root.lastPathComponent, BrandConfig.dataDirectoryName + "-GU3")
        #else
        XCTAssertEqual(root.lastPathComponent, BrandConfig.dataDirectoryName)
        #endif
    }

    func testUpdateRedirectPolicy() {
        let approved = URL(string: "https://release-assets.githubusercontent.com/github-production-release-asset/1/file")!
        let source = URL(string: StableUpdate.releases + "0.0.2/appcast.xml")!
        let feed = URL(string: StableUpdate.feed)!
        XCTAssertFalse(DesktopUpdateSource.allowsRedirect(from: feed, to: approved))
        XCTAssertFalse(DesktopUpdateSource.allowsRedirect(from: approved, to: approved))
        #if KARTO_GU3 && arch(arm64)
        XCTAssertFalse(DesktopUpdateSource.allowsRedirect(from: source, to: approved))
        #else
        XCTAssertTrue(DesktopUpdateSource.allowsRedirect(from: source, to: approved))
        #endif
        for destination in [
            "http://release-assets.githubusercontent.com/github-production-release-asset/x",
            "https://release-assets.githubusercontent.com/other",
            "https://release-assets.githubusercontent.com:8080/github-production-release-asset/x",
            "https://user@release-assets.githubusercontent.com/github-production-release-asset/x",
            "https://other.invalid/github-production-release-asset/x"
        ] {
            XCTAssertFalse(DesktopUpdateSource.allowsRedirect(from: source, to: URL(string: destination)))
        }
    }

    func testGU3SignedPair() async throws {
        struct Pair: Decodable {
            struct Version: Decodable {
                let buildNumber: Int
                let sha256: String
            }
            let keys: UpdateKeys
            let versions: [String: Version]
        }
        guard let path = ProcessInfo.processInfo.environment["KARTO_GU3_PAIR"] else {
            throw XCTSkip("Requires a disposable GU3 pair")
        }
        let root = URL(fileURLWithPath: path)
        let pair = try JSONDecoder().decode(Pair.self, from: Data(contentsOf: root.appendingPathComponent("pair.json")))
        let a = try XCTUnwrap(pair.versions["0.0.1"])
        let b = try XCTUnwrap(pair.versions["0.0.2"])
        let source = PairSource(root: root, digest: b.sha256)
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let client = StableUpdate(directory: directory, version: "0.0.1", build: a.buildNumber,
                                  keys: pair.keys, source: source)
        let offer = try await client.check(automatic: false)
        let target = try XCTUnwrap(offer?.target)
        XCTAssertEqual(target.version, "0.0.2")
        XCTAssertEqual(target.build, b.buildNumber)
        let key = try XCTUnwrap(pair.keys["sparkle"]?["gu3"])
        let pin = try XCTUnwrap(client.sparkleTarget(target, publicKey: key))
        let cache = try await client.download(target)
        try await client.reviewInstall(target, pin: pin)
        for snapshot in ["paused", "revoked"] {
            await source.use(snapshot)
            do { try await client.reviewInstall(target, pin: pin); XCTFail(snapshot) }
            catch { XCTAssertEqual(error as? UpdateError, .changed) }
            XCTAssertEqual(FileManager.default.fileExists(atPath: cache.path), snapshot == "paused")
        }
    }
}

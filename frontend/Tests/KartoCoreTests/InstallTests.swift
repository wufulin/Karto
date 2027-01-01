import CryptoKit
import Foundation
import XCTest
@testable import KartoCore

private actor SignedChannel: UpdateSource {
    let archive = Data("synthetic DMG".utf8)
    let channel = Curve25519.Signing.PrivateKey()
    let manifest = Curve25519.Signing.PrivateKey()
    let dmg = Curve25519.Signing.PrivateKey()
    let sparkle = Curve25519.Signing.PrivateKey()
    var manifests: [String: Data] = [:]
    var revision = 1
    var mode = "active"

    func change(_ mode: String) { revision += 1; self.mode = mode }

    func roots() -> UpdateKeys {
        ["channel": channel, "manifest": manifest, "dmg": dmg, "sparkle": sparkle].mapValues {
            ["test": $0.publicKey.rawRepresentation.base64EncodedString()]
        }
    }

    func get(_ url: String, limit: Int) throws -> Data {
        if mode == "offline" { throw UpdateError.network }
        if url.hasSuffix(".dmg") { return archive }
        if url.hasSuffix(".xml") { return Data((mode == "wrong-feed" ? "other" : "feed").utf8) }
        let base = StableUpdate.releases + "1.0.0/"
        let content = mode == "replace" ? Data("different DMG".utf8) : archive
        let sparkleData: [String: Any] = [
            "appcastSha256": StableUpdate.hash(Data("feed".utf8)),
            "appcastUrl": base + (mode == "redirect" ? "latest.xml" : "appcast.xml"),
            "keyId": "test", "edSignature": try sparkle.signature(for: content).base64EncodedString()
        ]
        var file: [String: Any] = [
            "url": base + "Karto-1.0.0-macos-arm64.dmg", "platform": "macos-arm64",
            "installerType": "dmg", "minOs": "14.0.0", "systemSignature": "notarized",
            "size": content.count, "sha256": StableUpdate.hash(content),
            "signature": ["kind": "ed25519", "keyId": "test", "value": try dmg.signature(for: content).base64EncodedString()]
        ]
        if mode != "manual" { file["sparkle"] = sparkleData }
        let candidate = try JSONSerialization.data(withJSONObject: [
            "schemaVersion": 1, "releaseVersion": "1.0.0", "buildNumber": 10001, "notes": [:],
            "sourceCommit": String(repeating: "a", count: 40), "artifacts": [StableUpdate.slot: file]
        ], options: .sortedKeys)
        // A published manifest is immutable even when signing the same archive again yields different bytes.
        let slot = ["pause", "revoke"].contains(mode) ? "active" : mode
        let body = manifests[slot] ?? candidate
        manifests[slot] = body
        if url.hasSuffix(".sig") {
            return try JSONEncoder().encode(["keyId": "test", "signature": manifest.signature(for: body).base64EncodedString()])
        }
        if url != StableUpdate.feed { return body }
        let raw = try JSONSerialization.data(withJSONObject: [
            "schemaVersion": 1, "revision": revision, "channel": "stable",
            "issuedAt": "2020-01-01T00:00:00Z", "expiresAt": "2099-01-01T00:00:00Z",
            "targets": [StableUpdate.slot: ["state": mode == "pause" ? "paused" : "active",
                                           "manifestUrl": base + "update-manifest.json", "manifestSha256": StableUpdate.hash(body)]],
            "revokedSha256": mode == "revoke" ? [StableUpdate.hash(archive)] : [], "notices": []
        ], options: .sortedKeys)
        return try JSONEncoder().encode(["keyId": "test", "payload": raw.base64EncodedString(),
                                         "signature": channel.signature(for: raw).base64EncodedString()])
    }
    func systemCheck(_ file: URL) throws {}
}

final class InstallTests: XCTestCase, @unchecked Sendable {
    private func fixture() async throws -> (KartoPaths, StableUpdate, SignedChannel, UpdateTarget, String) {
        let paths = KartoPaths(root: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString))
        addTeardownBlock { try? FileManager.default.removeItem(at: paths.root) }
        let source = SignedChannel()
        let keys = await source.roots()
        let client = StableUpdate(directory: paths.root.appendingPathComponent("updates"), version: "0.9.0",
                                  build: 10000, keys: keys, source: source)
        let offer = try await client.check(automatic: false)
        return (paths, client, source, try XCTUnwrap(offer?.target), try XCTUnwrap(keys["sparkle"]?["test"]))
    }

    func testSparklePinAndFreshHandoffReview() async throws {
        let (_, client, channel, target, key) = try await fixture()
        let pin = try XCTUnwrap(client.sparkleTarget(target, publicKey: key))
        XCTAssertNil(client.sparkleTarget(target, publicKey: "wrong"))
        XCTAssertEqual(pin.bundleVersion, "1.0.1")
        let fields = ["url": pin.url, "length": String(pin.size), "type": "application/octet-stream",
                      "kartoSHA256": pin.sha256, "kartoBundleID": BrandConfig.macLauncherBundleID,
                      "sparkle:edSignature": pin.signature]
        XCTAssertTrue(pin.matches(enclosure: fields))
        for field in Array(fields.keys) + ["sparkle:deltaFrom", "sparkle:installationType"] {
            var wrong = fields
            wrong[field] = "other"
            XCTAssertFalse(pin.matches(enclosure: wrong))
        }
        let file = try await client.download(target)
        try await client.reviewInstall(target, pin: pin)
        await channel.change("wrong-feed")
        do { try await client.reviewInstall(target, pin: pin); XCTFail() }
        catch { XCTAssertEqual(error as? UpdateError, .invalid) }
        for mode in ["offline", "replace", "pause", "revoke"] {
            await channel.change(mode)
            do { try await client.reviewInstall(target, pin: pin); XCTFail(mode) }
            catch { XCTAssertEqual(error as? UpdateError, mode == "offline" ? .network : .changed) }
            XCTAssertEqual(FileManager.default.fileExists(atPath: file.path), mode != "revoke")
        }
        for mode in ["manual", "redirect"] {
            await channel.change(mode)
            let offer = try await client.check(automatic: false)
            XCTAssertNil(client.sparkleTarget(try XCTUnwrap(offer?.target), publicKey: key))
        }
    }

    func testSameSizeReplacementAndPendingBridge() async throws {
        let (paths, client, _, target, key) = try await fixture()
        let pin = try XCTUnwrap(client.sparkleTarget(target, publicKey: key))
        let file = try await client.download(target)
        try Data(repeating: 7, count: target.size).write(to: file)
        do { try await client.reviewInstall(target, pin: pin); XCTFail() }
        catch { XCTAssertEqual(error as? UpdateError, .invalid) }

        func identity(_ version: String, _ build: Int, team: String = "TEST") -> InstalledApp {
            InstalledApp(version: version, build: build, team: team, path: "/Applications/Karto.app",
                         bundleID: BrandConfig.macLauncherBundleID)
        }
        let old = identity("0.9.0", 10000)
        let new = identity("1.0.0", 10001)
        let first = OperationCoordinator(paths: paths)
        let second = OperationCoordinator(paths: paths)
        let pending = PendingInstall(from: old, target: target)
        let held = try first.beginInstall(pending)
        XCTAssertEqual(try second.recover(current: new), .busy)
        XCTAssertThrowsError(try second.acquire(.runtimeSwitch))
        try first.cancelInstall(pending, lease: held)
        held.release()
        XCTAssertEqual(try second.recover(current: old), .none)
        try first.beginInstall(pending).release() // host exits before Sparkle finishes
        XCTAssertThrowsError(try second.acquire(.export))
        XCTAssertThrowsError(try second.acquire(.install))
        for app in [nil, old, identity("1.0.0", 10002), identity("1.0.0", 10001, team: "wrong")] {
            XCTAssertEqual(try second.recover(current: app), .unresolved)
        }
        XCTAssertEqual(try second.recover(current: new), .installed)
        XCTAssertEqual(try first.recover(current: new), .none)
        try first.beginInstall(pending).release()
        XCTAssertEqual(try second.recover(current: identity("1.1.0", 10002)), .repaired)
        let damaged = client.directory.appendingPathComponent("pending-install.json")
        try Data("broken".utf8).write(to: damaged)
        XCTAssertThrowsError(try first.acquire(.export))
        XCTAssertEqual(try Data(contentsOf: damaged), Data("broken".utf8))
    }

    func testAcrossProcessesAndIndependentRoots() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let first = OperationCoordinator(paths: KartoPaths(root: root))
        let held = try first.acquire(.runtimeSwitch)
        XCTAssertThrowsError(try first.acquire(.export))
        try OperationCoordinator(paths: KartoPaths(root: root.appendingPathComponent("isolated"))).acquire(.export).release()
        func probe() throws -> Int32 {
            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/usr/bin/env")
            process.arguments = ["python3", "-c", """
            import sys, fcntl
            with open(sys.argv[1]) as lock:
                try: fcntl.flock(lock, fcntl.LOCK_EX | fcntl.LOCK_NB)
                except BlockingIOError: sys.exit(42)
            """, root.appendingPathComponent("updates/operations.lock").path]
            try process.run()
            process.waitUntilExit()
            return process.terminationStatus
        }
        XCTAssertEqual(try probe(), 42)
        held.release()
        XCTAssertEqual(try probe(), 0)
    }
}

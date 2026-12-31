import Foundation
import XCTest
@testable import KartoCore

private struct Fixtures: Decodable {
    let keys: UpdateKeys
    let feed: [String: [String: String]]
    let releases: [String: String]
    let versions: [String]
}

private actor LocalUpdateSource: UpdateSource {
    let data: Fixtures
    var labels: [String] = []
    var badSystem = false
    var downloads = 0
    nonisolated let available: Int64
    init(_ data: Fixtures, available: Int64) { self.data = data; self.available = available }
    nonisolated func availableSpace(_ directory: URL) throws -> Int64? { available }
    func set(_ labels: [String], fail: Bool = false) { self.labels = labels; badSystem = fail }
    func get(_ url: String, limit: Int) async throws -> Data {
        if url == StableUpdate.feed {
            guard !labels.isEmpty else { throw UpdateError.network }
            let name = labels.removeFirst()
            guard var envelope = data.feed[name == "unknown" ? "A" : name] else { throw UpdateError.network }
            if name == "unknown" { envelope["keyId"] = "untrusted" }
            return try JSONEncoder().encode(envelope)
        }
        if url.hasSuffix(".dmg") { downloads += 1 }
        let bytes = Data(try XCTUnwrap(data.releases[url]).utf8)
        XCTAssertLessThanOrEqual(bytes.count, limit)
        return bytes
    }
    func systemCheck(_ file: URL) throws {
        if badSystem { throw UpdateError.system }
    }
}

final class StableUpdateTests: XCTestCase, @unchecked Sendable {
    private func fixture(version: String = "0.9.0", build: Int = 10001, available: Int64 = 1024) throws -> (StableUpdate, LocalUpdateSource) {
        let path = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .appendingPathComponent("../../../tools/tests/update-v1.json").standardizedFileURL
        let data = try JSONDecoder().decode(Fixtures.self, from: Data(contentsOf: path))
        let versions = try data.versions.map(ReleaseVersion.init)
        XCTAssertTrue(zip(versions, versions.dropFirst()).allSatisfy(<))
        XCTAssertEqual(try ReleaseVersion("1.0.0+a"), try ReleaseVersion("1.0.0+b"))
        XCTAssertThrowsError(try ReleaseVersion("1.0.0-beta.02"))
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        addTeardownBlock { try? FileManager.default.removeItem(at: dir) }
        let source = LocalUpdateSource(data, available: available)
        return (StableUpdate(directory: dir, version: version, build: build, keys: data.keys, source: source), source)
    }

    func testSignedChannelAndFixedTarget() async throws {
        let (client, source) = try fixture()
        await source.set(["A", "A", "renew"])
        let offer = try await client.check(automatic: false)
        let target = try XCTUnwrap(offer?.target)
        let path = try await client.download(target)
        XCTAssertEqual(StableUpdate.hash(try Data(contentsOf: path)), target.file.sha256)
        try Data("replacement".utf8).write(to: path)
        await source.set(["renew"])
        do { _ = try await client.download(target); XCTFail() }
        catch { XCTAssertEqual(error as? UpdateError, .invalid) }
        XCTAssertFalse(FileManager.default.fileExists(atPath: path.path))
        await source.set(["renew", "B"])
        do { _ = try await client.download(target); XCTFail() }
        catch { XCTAssertEqual(error as? UpdateError, .changed) }
        await source.set(["B", "fork", "expired", "A", "unknown"])
        let changed = try await client.check(automatic: false)
        XCTAssertEqual(changed?.target?.version, "1.1.0")
        for _ in 0..<4 {
            do { _ = try await client.check(automatic: false); XCTFail() }
            catch { XCTAssertEqual(error as? UpdateError, .invalid) }
        }
    }

    func testOfflineCacheRetryAndRevocation() async throws {
        let (client, source) = try fixture()
        await source.set(["A", "A", "offline"])
        let offer = try await client.check(automatic: false)
        let target = try XCTUnwrap(offer?.target)
        do { _ = try await client.download(target); XCTFail() }
        catch { XCTAssertEqual(error as? UpdateError, .network) }
        await source.set(["A", "A", "pause", "revoke"])
        let path = try await client.download(target)
        let downloads = await source.downloads
        XCTAssertEqual(downloads, 1)
        do { _ = try await client.download(target); XCTFail() }
        catch { XCTAssertEqual(error as? UpdateError, .changed) }
        XCTAssertTrue(FileManager.default.fileExists(atPath: path.path))
        let revoked = try await client.check(automatic: false)
        XCTAssertNil(revoked?.target)
        XCTAssertFalse(FileManager.default.fileExists(atPath: path.path))
    }

    func testCacheCleanupNeverRecursesAndPreferenceEditsRetainUnknownFields() async throws {
        let (client, source) = try fixture()
        await source.set(["A", "revoke"])
        let offer = try await client.check(automatic: false)
        let target = try XCTUnwrap(offer?.target)
        let unexpected = client.directory.appendingPathComponent(target.file.sha256 + ".dmg")
        try FileManager.default.createDirectory(at: unexpected, withIntermediateDirectories: false)
        let file = unexpected.appendingPathComponent("unrelated")
        try Data("keep".utf8).write(to: file)
        do { _ = try await client.check(automatic: false); XCTFail() }
        catch { XCTAssertEqual(error as? UpdateError, .state) }
        XCTAssertEqual(try Data(contentsOf: file), Data("keep".utf8))
        let prefs = client.directory.appendingPathComponent("preferences.json")
        try Data(#"{"future":true}"#.utf8).write(to: prefs)
        _ = try client.updatePreferences { $0.autoCheck = false }
        let saved = try JSONDecoder().decode([String: Bool].self, from: Data(contentsOf: prefs))
        XCTAssertEqual(saved, ["future": true, "autoCheck": false])
    }

    func testSystemFailureAndAutomaticRules() async throws {
        let (client, source) = try fixture()
        _ = try client.updatePreferences { $0.autoCheck = false }
        let disabled = try await client.check(automatic: true)
        XCTAssertNil(disabled)
        _ = try client.updatePreferences { $0.autoCheck = true; $0.skippedVersion = "1.0.0" }
        await source.set(["renew", "renew", "renew"], fail: true)
        let first = try await client.check(automatic: true)
        XCTAssertNil(first?.target)
        XCTAssertEqual(first?.notices.count, 1)
        let throttled = try await client.check(automatic: true)
        XCTAssertNil(throttled)
        let manual = try await client.check(automatic: false)
        let target = try XCTUnwrap(manual?.target)
        do { _ = try await client.download(target); XCTFail() }
        catch { XCTAssertEqual(error as? UpdateError, .system) }
        let revision = client.directory.appendingPathComponent("revision.json")
        try Data("bad".utf8).write(to: revision)
        await source.set(["B"])
        do { _ = try await client.check(automatic: false); XCTFail() }
        catch { XCTAssertEqual(error as? UpdateError, .state) }
        XCTAssertEqual(try Data(contentsOf: revision), Data("bad".utf8))
    }

    func testInsufficientSpaceStopsBeforeDownload() async throws {
        let (client, source) = try fixture(available: 1)
        await source.set(["A", "A"])
        let offer = try await client.check(automatic: false)
        let target = try XCTUnwrap(offer?.target)
        do { _ = try await client.download(target); XCTFail() }
        catch { XCTAssertEqual(error as? UpdateError, .space(Int64(target.size - 1))) }
        let downloads = await source.downloads
        XCTAssertEqual(downloads, 0)
    }

    func testRejectSameVersionOrBuild() async throws {
        for (v, b) in [("1.0.0+old", 10000), ("0.9.0", 10010)] {
            let (client, source) = try fixture(version: v, build: b)
            await source.set(["A"])
            let result = try await client.check(automatic: false)
            XCTAssertNil(result?.target)
        }
    }
}

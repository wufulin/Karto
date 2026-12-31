// SPDX-License-Identifier: MIT
import CoreGraphics
import Foundation
import ImageIO
import KartoCore
import KartoModel
import XCTest

@MainActor
final class FoldLibraryTests: XCTestCase {
    private let fm = FileManager.default

    private func fixture() throws -> (URL, LibraryStore) {
        let root = fm.temporaryDirectory.appendingPathComponent("fold-\(UUID())", isDirectory: true)
        let drops = root.appendingPathComponent("games", isDirectory: true)
        try fm.createDirectory(at: drops, withIntermediateDirectories: true)
        addTeardownBlock { try FileManager.default.removeItem(at: root) }
        return (drops, LibraryStore(paths: KartoPaths(root: root.appendingPathComponent("data"))))
    }

    private func package(_ name: String, in folder: URL) throws -> URL {
        let file = folder.appendingPathComponent(name + ".nsp")
        try Data("PFS0".utf8).write(to: file)
        return file
    }

    func testBatchPreviewIsReadOnlyAndDuplicateMergePreservesEdits() async throws {
        let (drops, library) = try fixture()
        let original = try package("海湾 [0100000000010000]", in: drops)
        let sidecar = original.deletingPathExtension().appendingPathExtension("png")
        try Data([1]).write(to: sidecar)
        _ = try package("天空 [0100000000020000]", in: drops)
        var drafts = try await library.prepareImport([drops, original])
        XCTAssertEqual(drafts.count, 2)
        XCTAssertEqual(drafts[0].title, "海湾")
        XCTAssertEqual(drafts[0].coverURL, sidecar)
        XCTAssertFalse(drafts[0].hasStoredCover)
        XCTAssertTrue(library.entries.isEmpty)
        XCTAssertFalse(fm.fileExists(atPath: library.paths.catalogFile.path))

        drafts[0].title = "  星港  "
        drafts[0].coverData = Data([1, 2, 3])
        drafts[0].coverFocus = 0.24
        drafts[0].coverContain = true
        drafts[0].prefersLocalCover = true
        let saved = try library.commit([drafts[0]])
        XCTAssertEqual(saved.count, 1)
        XCTAssertEqual(library.entries.map(\.title), ["星港"])
        let id = saved[0].id
        let firstCover = try XCTUnwrap(library.coverURL(for: saved[0]))
        XCTAssertNotEqual(firstCover.deletingLastPathComponent(), library.paths.coversDirectory)
        try library.toggleFavorite(titleID: id)
        let reloaded = LibraryStore(paths: library.paths)
        reloaded.load()
        reloaded.filterGroup = .favorites
        let game = try XCTUnwrap(reloaded.filteredEntries.first)
        XCTAssertEqual(game.coverFocus, 0.24)
        XCTAssertTrue(game.coverContain)
        XCTAssertTrue(game.prefersLocalCover)
        XCTAssertEqual(reloaded.count(for: .favorites), 1)
        XCTAssertEqual(reloaded.coverURL(for: game), firstCover)
        XCTAssertEqual(try Data(contentsOf: firstCover), Data([1, 2, 3]))
        let duplicate = try await reloaded.prepareImport([original])
        XCTAssertTrue(duplicate.isEmpty)
        let update = try package("外部名称 [0100000000010800][v3]", in: drops)
        let merge = try await reloaded.prepareImport([original, update])
        XCTAssertEqual(merge.count, 1)
        XCTAssertTrue(merge[0].isExisting)
        XCTAssertTrue(merge[0].hasStoredCover)
        XCTAssertEqual(merge[0].title, "星港")
        let merged = try XCTUnwrap(reloaded.commit(merge).first)
        XCTAssertEqual(merged.sourcePaths.count, 2)
        XCTAssertTrue(merged.hasUpdate)
        XCTAssertTrue(merged.isFavorite)
        XCTAssertEqual(merged.updateVersion, "v3")
        XCTAssertEqual(merged.coverID, game.coverID)
        XCTAssertEqual(merged.totalSizeBytes, 8)
        var edit = reloaded.draft(for: merged)
        edit.coverData = Data([9])
        let replaced = try XCTUnwrap(reloaded.commit([edit]).first)
        let secondCover = try XCTUnwrap(reloaded.coverURL(for: replaced))
        XCTAssertNotEqual(firstCover, secondCover)
        XCTAssertFalse(fm.fileExists(atPath: firstCover.path))
        XCTAssertEqual(try Data(contentsOf: secondCover), Data([9]))
        try reloaded.removeGame(titleID: id)
        reloaded.load()
        XCTAssertTrue(reloaded.entries.isEmpty)
        XCTAssertFalse(fm.fileExists(atPath: secondCover.path))
        XCTAssertTrue(fm.fileExists(atPath: original.path))
        XCTAssertTrue(fm.fileExists(atPath: sidecar.path))
    }

    func testFailedIndexWriteKeepsMemoryAndOriginalCover() async throws {
        let (drops, store) = try fixture()
        _ = try package("Test [0100000000010000]", in: drops)
        var initial = try await store.prepareImport([drops])
        initial[0].coverData = Data([42])
        let prior = try store.commit(initial)
        let image = try XCTUnwrap(store.coverURL(for: prior[0]))
        var edit = store.draft(for: prior[0])
        edit.title = "修改"
        edit.coverData = Data([43])
        let newGame = try package("Second [0100000000020000]", in: drops)
        let batch = try await store.prepareImport([newGame])
        // A directory at the index destination makes atomic replacement fail, including as root.
        try fm.removeItem(at: store.paths.catalogFile)
        try fm.createDirectory(at: store.paths.catalogFile, withIntermediateDirectories: false)
        XCTAssertThrowsError(try store.commit([edit] + batch))
        XCTAssertThrowsError(try store.removeGame(titleID: prior[0].id))
        XCTAssertThrowsError(try store.toggleFavorite(titleID: prior[0].id))
        XCTAssertEqual(store.entries, prior)
        XCTAssertEqual(try fm.contentsOfDirectory(atPath: image.deletingLastPathComponent().path), [image.lastPathComponent])
        XCTAssertEqual(try Data(contentsOf: image), Data([42]))
    }

    func testLegacyCatalogAndUnreadableIndexArePreserved() throws {
        let (_, store) = try fixture()
        let url = store.paths.catalogFile
        try fm.createDirectory(at: store.paths.libraryDirectory, withIntermediateDirectories: true)
        let legacy = #" [{"titleID":"0100000000010000","title":"旧版","sourcePaths":[],"requiresProdKeys":true,"hasUpdate":false,"dlcCount":0}] "#
        try Data(legacy.utf8).write(to: url)
        store.load()
        let prior = try XCTUnwrap(store.entries.first)
        XCTAssertFalse(prior.isFavorite)
        XCTAssertNil(prior.coverID)
        XCTAssertEqual(prior.coverFocus, 0.5)
        XCTAssertFalse(prior.coverContain)
        XCTAssertFalse(prior.prefersLocalCover)
        let invalid = Data("broken catalog".utf8)
        try invalid.write(to: url)
        store.load()
        XCTAssertNotNil(store.lastError)
        XCTAssertThrowsError(try store.toggleFavorite(titleID: prior.id))
        XCTAssertEqual(store.entries, [prior])
        XCTAssertEqual(try Data(contentsOf: url), invalid)
    }

    func testDirectoryOf120GamesAndStaleOrEmptyDrafts() async throws {
        let (drops, store) = try fixture()
        let set = drops.appendingPathComponent("collection")
        try fm.createDirectory(at: set, withIntermediateDirectories: true)
        for i in 1...120 {
            _ = try package(String(format: "Game %d [0100%09X000]", i, i), in: set)
        }
        var drafts = try await store.prepareImport([drops])
        XCTAssertEqual(drafts.count, 120)
        let original = drafts[119]
        drafts[119].title = "  "
        XCTAssertThrowsError(try store.commit(drafts))
        XCTAssertTrue(store.entries.isEmpty)
        drafts[119] = original
        try store.commit(drafts)
        XCTAssertThrowsError(try store.commit([drafts[0]]))
        store.load()
        store.searchQuery = "Game 120"
        XCTAssertEqual(store.filteredEntries.map(\.id), [original.id])
        XCTAssertEqual(store.entries.count, 120)
    }

    func testMissingPersonalCoverFileOnDiskReturnsNilCoverURL() async throws {
        let (drops, store) = try fixture()
        _ = try package("Orphan [0100000000030000]", in: drops)
        var drafts = try await store.prepareImport([drops])
        drafts[0].coverData = Data([7, 8, 9])
        drafts[0].prefersLocalCover = true
        let saved = try XCTUnwrap(store.commit(drafts).first)
        let cover = try XCTUnwrap(store.coverURL(for: saved))
        XCTAssertTrue(fm.fileExists(atPath: cover.path))

        try fm.removeItem(at: cover)
        XCTAssertNil(store.coverURL(for: saved))
        XCTAssertFalse(store.draft(for: saved).hasStoredCover)
    }

    func testPrepareImportWithPackageInspectorSplitsCartridgeAndPersistsIdentity() async throws {
        struct StubInspector: SwitchPackageInspecting {
            let result: PackageInspectionResult
            func inspect(packageURLs: [URL]) async -> PackageInspectionResult? { result }
        }

        let (drops, store) = try fixture()
        let cart = drops.appendingPathComponent("TwoGamesCartridge.xci")
        let wrongName = drops.appendingPathComponent("Mislabeled [0100999999999000].nsp")
        try Data("PFS0".utf8).write(to: cart)
        try Data("PFS0".utf8).write(to: wrongName)

        let inspection = PackageInspectionResult(entriesByPath: [
            cart.standardizedFileURL.path: .contents([
                PackageContentMeta(type: .application, titleID: "0100111111110000", version: 0),
                PackageContentMeta(type: .application, titleID: "0100222222220000", version: 0),
                PackageContentMeta(type: .patch, titleID: "0100222222220800", version: 65536),
            ]),
            wrongName.standardizedFileURL.path: .contents([
                PackageContentMeta(type: .application, titleID: "0100F2C0115B6000", version: 0),
            ]),
        ])

        let drafts = try await store.prepareImport([drops], inspector: StubInspector(result: inspection))
        XCTAssertEqual(drafts.count, 3)

        let totkDraft = try XCTUnwrap(drafts.first { $0.id == "0100F2C0115B6000" })
        XCTAssertEqual(totkDraft.identityConfidence, .conflicting)
        XCTAssertNotNil(totkDraft.identityConflictDetail)

        let saved = try store.commit(drafts)
        XCTAssertEqual(saved.count, 3)

        let reloaded = LibraryStore(paths: store.paths)
        reloaded.load()
        let totk = try XCTUnwrap(reloaded.entries.first { $0.titleID == "0100F2C0115B6000" })
        XCTAssertEqual(totk.effectiveApplicationID, "0100F2C0115B6000")
        XCTAssertEqual(totk.effectiveProgramID, "0100F2C0115B6000")
        XCTAssertEqual(totk.identityConfidence, .conflicting)
        XCTAssertEqual(totk.exportTargetTitleID, "0100F2C0115B6000")
        XCTAssertTrue(totk.warnings.contains { $0.kind == .identityConflict })

        let game2 = try XCTUnwrap(reloaded.entries.first { $0.titleID == "0100222222220000" })
        XCTAssertEqual(game2.sourcePaths.count, 1) // merged cartridge path deduplicated
        XCTAssertTrue(game2.hasBase && game2.hasUpdate)
        XCTAssertEqual(game2.updateVersion, "v65536")
    }

    func testLegacyCoverSelectionModeMigrationAndAutoEmbeddedFallbackSeparation() async throws {
        let (drops, store) = try fixture()
        let lockedUUID = UUID()
        let autoLegacyUUID = UUID()
        try fm.createDirectory(at: store.paths.libraryDirectory, withIntermediateDirectories: true)

        // Legacy catalog without coverSelectionMode field:
        // 1) prefersLocalCover == true && coverID != nil -> .customLocal
        // 2) prefersLocalCover == false && coverID != nil (old auto-extracted cover) -> .auto
        let legacyJSON = """
        [
          {
            "titleID":"0100000000010000","title":"手选旧条目","sourcePaths":[],"requiresProdKeys":true,
            "hasUpdate":false,"dlcCount":0,"coverID":"\(lockedUUID.uuidString)","prefersLocalCover":true
          },
          {
            "titleID":"0100000000020000","title":"自动提取旧条目","sourcePaths":[],"requiresProdKeys":true,
            "hasUpdate":false,"dlcCount":0,"coverID":"\(autoLegacyUUID.uuidString)","prefersLocalCover":false
          }
        ]
        """
        try Data(legacyJSON.utf8).write(to: store.paths.catalogFile)
        store.load()
        let locked = try XCTUnwrap(store.entries.first { $0.titleID == "0100000000010000" })
        let legacyAuto = try XCTUnwrap(store.entries.first { $0.titleID == "0100000000020000" })
        XCTAssertEqual(locked.effectiveCoverSelectionMode, .customLocal)
        XCTAssertEqual(legacyAuto.effectiveCoverSelectionMode, .auto)

        // New auto import with extractedFallbackCoverData must NOT write into personal-covers/ or set coverID.
        let pkg = try package("AutoIcon [0100000000030000]", in: drops)
        var drafts = try await store.prepareImport([pkg])
        XCTAssertEqual(drafts.count, 1)

        // Minimal 16x16 JPEG payload
        var pixels = [UInt8](repeating: 180, count: 16 * 16 * 4)
        let ctx = try XCTUnwrap(CGContext(
            data: &pixels, width: 16, height: 16, bitsPerComponent: 8, bytesPerRow: 64,
            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ))
        let img = try XCTUnwrap(ctx.makeImage())
        let jpegData = NSMutableData()
        let dest = try XCTUnwrap(CGImageDestinationCreateWithData(jpegData, "public.jpeg" as CFString, 1, nil))
        CGImageDestinationAddImage(dest, img, nil)
        XCTAssertTrue(CGImageDestinationFinalize(dest))

        drafts[0].extractedFallbackCoverData = jpegData as Data
        let saved = try XCTUnwrap(store.commit(drafts).first)
        XCTAssertNil(saved.coverID)
        XCTAssertEqual(saved.effectiveCoverSelectionMode, .auto)
        XCTAssertFalse(saved.prefersLocalCover)
        let embeddedFile = store.paths.coversDirectory.appendingPathComponent("0100000000030000-embedded.jpg")
        XCTAssertTrue(fm.fileExists(atPath: embeddedFile.path))
        let personalDir = store.paths.libraryDirectory.appendingPathComponent("personal-covers", isDirectory: true)
        XCTAssertFalse(fm.fileExists(atPath: personalDir.path))
    }

    func testIndependentAppIconPersistenceDoesNotAffectGameCoverAndCleansUpOldFile() async throws {
        let (drops, store) = try fixture()
        let pkg = try package("IconTest [0100F2C0115B6000]", in: drops)
        var drafts = try await store.prepareImport([pkg])
        let coverImg = try makeSolidPNG(width: 64, height: 36, r: 40, g: 120, b: 200)
        drafts[0].coverData = coverImg
        drafts[0].prefersLocalCover = true
        drafts[0].coverSelectionMode = .pinnedOnline
        drafts[0].pinnedCoverSource = PinnedCoverSource(source: .nintendoStore, region: .jp, nsuID: "7001", label: "日版官方")
        let saved = try XCTUnwrap(store.commit(drafts).first)
        let originalCoverID = try XCTUnwrap(saved.coverID)

        // Invalid data rejected
        XCTAssertThrowsError(try store.setCustomAppIcon(for: saved.titleID, imageData: Data("not-an-image".utf8))) { err in
            let msg = err.localizedDescription.lowercased()
            XCTAssertTrue(
                msg.contains("图标") || msg.contains("图片") || msg.contains("icon") || msg.contains("image")
            )
        }

        // First custom app icon stored in personal-app-icons/ without touching coverID or coverSelectionMode
        let icon1 = try makeSolidPNG(width: 128, height: 128, r: 220, g: 80, b: 60)
        try store.setCustomAppIcon(for: saved.titleID, imageData: icon1)
        let after1 = try XCTUnwrap(store.entries.first { $0.titleID == saved.titleID })
        let icon1ID = try XCTUnwrap(after1.appIconID)
        let icon1URL = try XCTUnwrap(store.customAppIconURL(for: after1))
        XCTAssertTrue(fm.fileExists(atPath: icon1URL.path))
        XCTAssertTrue(icon1URL.path.contains("/personal-app-icons/"))
        XCTAssertEqual(after1.coverID, originalCoverID)
        XCTAssertEqual(after1.effectiveCoverSelectionMode, .pinnedOnline)

        // Replacing deletes old icon file and persists new one across reload
        let icon2 = try makeSolidPNG(width: 128, height: 128, r: 60, g: 200, b: 120)
        try store.setCustomAppIcon(for: saved.titleID, imageData: icon2)
        let after2 = try XCTUnwrap(store.entries.first { $0.titleID == saved.titleID })
        let icon2ID = try XCTUnwrap(after2.appIconID)
        XCTAssertNotEqual(icon1ID, icon2ID)
        XCTAssertFalse(fm.fileExists(atPath: icon1URL.path))
        let icon2URL = try XCTUnwrap(store.customAppIconURL(for: after2))
        XCTAssertTrue(fm.fileExists(atPath: icon2URL.path))

        let reloaded = LibraryStore(paths: store.paths)
        reloaded.load()
        let loadedEntry = try XCTUnwrap(reloaded.entries.first { $0.titleID == saved.titleID })
        XCTAssertEqual(loadedEntry.appIconID, icon2ID)
        XCTAssertEqual(loadedEntry.coverID, originalCoverID)

        // Clearing removes file and restores default while keeping cover intact
        try reloaded.clearCustomAppIcon(for: saved.titleID)
        let cleared = try XCTUnwrap(reloaded.entries.first { $0.titleID == saved.titleID })
        XCTAssertNil(cleared.appIconID)
        XCTAssertFalse(fm.fileExists(atPath: icon2URL.path))
        XCTAssertEqual(cleared.coverID, originalCoverID)
        XCTAssertEqual(cleared.effectiveCoverSelectionMode, .pinnedOnline)
    }

    func testSwiftRustSwiftCatalogRoundTripPreservesAllFieldsAndCanonicalKeys() async throws {
        guard let repoRoot = findRepoRoot(), let cargoPath = findExecutable("cargo") else {
            throw XCTSkip("cargo or repo root unavailable")
        }

        let (_, store) = try fixture()
        try fm.createDirectory(at: store.paths.libraryDirectory, withIntermediateDirectories: true)
        let macApp = store.paths.macExportsDirectory.appendingPathComponent("TotK.app", isDirectory: true)
        let iosFw = store.paths.iosShellFrameworksDirectory.appendingPathComponent("DmGame0100F2C0115B6000.framework", isDirectory: true)
        try fm.createDirectory(at: macApp, withIntermediateDirectories: true)
        try fm.createDirectory(at: iosFw, withIntermediateDirectories: true)
        try Data("{}".utf8).write(to: iosFw.appendingPathComponent("game.manifest.json"))

        let coverUUID = UUID()
        let iconUUID = UUID()
        var original = GameCatalogEntry(
            titleID: "0100F2C0115B6000",
            title: "塞尔达传说 王国之泪",
            englishTitle: "The Legend of Zelda: Tears of the Kingdom",
            switchGeneration: .switch1,
            baseVersion: "v1.0.0",
            updateVersion: "v1.2.1",
            sourcePaths: ["/Games/TotK/base.nsp", "/Games/TotK/upd.nsp"],
            requiresProdKeys: true,
            hasBase: true,
            hasUpdate: true,
            dlcCount: 2,
            totalSizeBytes: 17_600_000_000,
            containsCompressedContainer: true,
            warnings: [GameImportWarning(kind: .identityConflict, message: "文件名 ID 与内嵌身份不一致")],
            exportedPlatforms: [.macOS, .iOS],
            macAppPath: macApp.path,
            androidApkPath: nil,
            androidRomfsPath: nil,
            iosFrameworkPath: iosFw.path,
            androidCompat: AndroidCompatBadge(tier: .playable, label: "droidplay 可玩", detail: "已验证"),
            addedAt: Date(timeIntervalSince1970: 1_765_000_000),
            applicationID: "0100F2C0115B6000",
            programID: "0100F2C0115B6001",
            artworkTitleID: "0400F2C0115B6001",
            programIndex: 1,
            identityConfidence: .conflicting
        )
        original.windowsEngine = "totkPcRecomp"
        original.isFavorite = true
        original.coverID = coverUUID
        original.coverFocus = 0.32
        original.coverContain = true
        original.prefersLocalCover = true
        original.coverSelectionMode = .pinnedOnline
        original.pinnedCoverSource = PinnedCoverSource(
            source: .nintendoStore,
            region: .jp,
            nsuID: "70010000063714",
            label: "日版官方"
        )
        original.appIconID = iconUUID

        let enc = JSONEncoder()
        enc.outputFormatting = [.prettyPrinted, .sortedKeys]
        enc.dateEncodingStrategy = .iso8601
        try enc.encode([original]).write(to: store.paths.catalogFile, options: .atomic)
        store.load()
        // Round-trip through Swift's own save path before handing to Rust
        try store.toggleFavorite(titleID: original.titleID)
        try store.toggleFavorite(titleID: original.titleID)

        // Execute real Rust `karto-core-cli catalog-roundtrip` to read, mutate Windows exe, and write back
        let winExe = #"C:\Users\Demo\AppData\Local\Karto\exports\windows\TotK\totk.exe"#
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: cargoPath)
        proc.arguments = [
            "run", "--quiet",
            "--manifest-path", repoRoot.appendingPathComponent("windows/Cargo.toml").path,
            "-p", "karto-core-cli", "--",
            "catalog-roundtrip", store.paths.catalogFile.path,
            "--set-windows-exe", original.titleID, winExe,
        ]
        proc.currentDirectoryURL = repoRoot
        let stderrPipe = Pipe()
        proc.standardError = stderrPipe
        try proc.run()
        proc.waitUntilExit()
        let stderrText = String(data: stderrPipe.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
        XCTAssertEqual(proc.terminationStatus, 0, "karto-core-cli failed: \(stderrText)")

        // Verify canonical wire keys (zero titleId / coverId / appIconId casing drift)
        let rawJSON = try String(contentsOf: store.paths.catalogFile, encoding: .utf8)
        XCTAssertTrue(rawJSON.contains("\"titleID\""))
        XCTAssertFalse(rawJSON.contains("\"titleId\""))
        XCTAssertTrue(rawJSON.contains("\"coverID\""))
        XCTAssertFalse(rawJSON.contains("\"coverId\""))
        XCTAssertTrue(rawJSON.contains("\"appIconID\""))
        XCTAssertTrue(rawJSON.contains("\"applicationID\""))
        XCTAssertTrue(rawJSON.contains("\"programID\""))
        XCTAssertTrue(rawJSON.contains("\"artworkTitleID\""))
        XCTAssertTrue(rawJSON.contains("\"iosFrameworkPath\""))
        XCTAssertTrue(rawJSON.contains("\"coverSelectionMode\""))
        XCTAssertTrue(rawJSON.contains("\"windowsExePath\""))

        // Reload in Swift and verify zero field loss + Rust edits preserved
        let reloaded = LibraryStore(paths: store.paths)
        reloaded.load()
        XCTAssertEqual(reloaded.entries.count, 1)
        let rt = try XCTUnwrap(reloaded.entries.first)
        XCTAssertEqual(rt.titleID, original.titleID)
        XCTAssertEqual(rt.title, original.title)
        XCTAssertEqual(rt.englishTitle, original.englishTitle)
        XCTAssertEqual(rt.baseVersion, original.baseVersion)
        XCTAssertEqual(rt.updateVersion, original.updateVersion)
        XCTAssertEqual(rt.sourcePaths, original.sourcePaths)
        XCTAssertEqual(rt.dlcCount, original.dlcCount)
        XCTAssertEqual(rt.totalSizeBytes, original.totalSizeBytes)
        XCTAssertEqual(rt.containsCompressedContainer, original.containsCompressedContainer)
        XCTAssertEqual(rt.warnings, original.warnings)
        XCTAssertEqual(rt.macAppPath, original.macAppPath)
        XCTAssertEqual(rt.iosFrameworkPath, original.iosFrameworkPath)
        XCTAssertEqual(rt.windowsExePath, winExe)
        XCTAssertEqual(rt.windowsEngine, original.windowsEngine)
        XCTAssertEqual(rt.windowsCompat, CompatibilityCatalog.shared.badge(for: original.titleID, platform: .windowsX64))
        XCTAssertTrue(rt.exportedPlatforms.contains(.macOS))
        XCTAssertTrue(rt.exportedPlatforms.contains(.iOS))
        XCTAssertTrue(rt.exportedPlatforms.contains(.windowsX64))
        XCTAssertEqual(rt.isFavorite, true)
        XCTAssertEqual(rt.coverID, coverUUID)
        XCTAssertEqual(rt.coverFocus, 0.32, accuracy: 0.0001)
        XCTAssertEqual(rt.coverContain, true)
        XCTAssertEqual(rt.prefersLocalCover, true)
        XCTAssertEqual(rt.effectiveCoverSelectionMode, .pinnedOnline)
        XCTAssertEqual(rt.pinnedCoverSource, original.pinnedCoverSource)
        XCTAssertEqual(rt.appIconID, iconUUID)
        XCTAssertEqual(rt.applicationID, original.applicationID)
        XCTAssertEqual(rt.programID, original.programID)
        XCTAssertEqual(rt.artworkTitleID, original.artworkTitleID)
        XCTAssertEqual(rt.programIndex, original.programIndex)
        XCTAssertEqual(rt.identityConfidence, original.identityConfidence)
    }

    private func makeSolidPNG(width: Int, height: Int, r: UInt8, g: UInt8, b: UInt8) throws -> Data {
        var pixels = [UInt8](repeating: 0, count: width * height * 4)
        for i in stride(from: 0, to: pixels.count, by: 4) {
            pixels[i] = r; pixels[i + 1] = g; pixels[i + 2] = b; pixels[i + 3] = 255
        }
        let ctx = try XCTUnwrap(CGContext(
            data: &pixels, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ))
        let img = try XCTUnwrap(ctx.makeImage())
        let data = NSMutableData()
        let dest = try XCTUnwrap(CGImageDestinationCreateWithData(data, "public.png" as CFString, 1, nil))
        CGImageDestinationAddImage(dest, img, nil)
        XCTAssertTrue(CGImageDestinationFinalize(dest))
        return data as Data
    }

    private func findRepoRoot() -> URL? {
        var cur = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
        for _ in 0..<8 {
            if fm.fileExists(atPath: cur.appendingPathComponent(".upstream-ref").path) {
                return cur
            }
            cur.deleteLastPathComponent()
        }
        return nil
    }

    private func findExecutable(_ name: String) -> String? {
        let searchPaths = (ProcessInfo.processInfo.environment["PATH"] ?? "")
            .split(separator: ":").map(String.init)
            + ["\(NSHomeDirectory())/.cargo/bin", "/opt/homebrew/bin", "/usr/local/bin"]
        for dir in searchPaths {
            let candidate = "\(dir)/\(name)"
            if fm.isExecutableFile(atPath: candidate) {
                return candidate
            }
        }
        return nil
    }
}

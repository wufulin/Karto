// SPDX-License-Identifier: MIT
import Foundation
import KartoCore
import XCTest

final class GameImportMetadataTests: XCTestCase {
    private func gameFolder() throws -> URL {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        addTeardownBlock { try FileManager.default.removeItem(at: folder) }
        return folder
    }

    private var control: Data {
        var bytes = Data(count: 0x3000)
        bytes.replaceSubrange(0..<4, with: "Demo".utf8)
        let zh = 14 * 0x300
        bytes.replaceSubrange(zh..<(zh + 6), with: "灯塔".utf8)
        return bytes
    }

    func testUnpackedFolderUsesPublicProgramIDAndLocalIcon() throws {
        let root = try gameFolder()
        let base = root.appendingPathComponent("base", isDirectory: true)
        try FileManager.default.createDirectory(at: base.appendingPathComponent("exefs"), withIntermediateDirectories: true)
        var npdm = Data(count: 0x98)
        npdm.replaceSubrange(0..<4, with: "META".utf8)
        npdm[0x70] = 0x80
        npdm[0x74] = 24
        npdm.replaceSubrange(0x80..<0x84, with: "ACI0".utf8)
        npdm[0x97] = 0x04
        npdm[0x91] = 0x20
        try npdm.write(to: base.appendingPathComponent("exefs/main.npdm"))
        try control.write(to: base.appendingPathComponent("control.nacp"))
        let icon = base.appendingPathComponent("icon_SimplifiedChinese.dat")
        try Data([1, 2]).write(to: icon)
        let group = try XCTUnwrap(GameInputClassifier.groupDroppedURLs([root]).first)
        XCTAssertEqual(group.baseTitleID, "0400000000002000")
        let metadata = GameImportMetadata(for: group)
        XCTAssertEqual(metadata.title, "灯塔")
        XCTAssertEqual(metadata.coverURL, icon)
        XCTAssertNil(metadata.embeddedIcon)
    }

    func testNUPWithoutFileNameIDAndTruncatedMetadata() throws {
        let file = try gameFolder().appendingPathComponent("untitled.nup")
        var bytes = Data(count: 240)
        bytes.replaceSubrange(0..<4, with: "NUP\u{1}".utf8)
        bytes[4] = 128
        bytes[8] = 128
        bytes[16] = 112
        bytes[72] = 1
        bytes.replaceSubrange(128..<132, with: "TOC\u{1}".utf8)
        bytes[132] = 1
        let record = 128 + 48
        bytes[record + 7] = 4
        bytes[record + 1] = 0xA0
        bytes[record + 32] = 240
        bytes[record + 40] = 20
        bytes[record + 41] = 0x30
        bytes.append(contentsOf: [2, 0, 0, 0, 0, 0x30, 0, 0])
        bytes.append(control)
        bytes.append(contentsOf: [3, 0, 0, 0, 4, 0, 0, 0, 0xFF, 0xD8, 0xFF, 0xDB])
        try bytes.write(to: file)
        let sidecar = file.deletingPathExtension().appendingPathExtension("webp")
        try Data([15]).write(to: sidecar)
        let group = try XCTUnwrap(GameInputClassifier.groupDroppedURLs([file]).first)
        XCTAssertEqual(group.baseTitleID, "040000000000A000")
        let metadata = GameImportMetadata(for: group)
        XCTAssertEqual(metadata.title, "灯塔")
        XCTAssertEqual(metadata.embeddedIcon, Data([0xFF, 0xD8, 0xFF, 0xDB]))
        try bytes.dropLast().write(to: file)
        XCTAssertNil(GameImportMetadata(for: group).embeddedIcon)
        XCTAssertEqual(GameImportMetadata(for: group).coverURL, sidecar)
        bytes.replaceSubrange((record + 32)..<(record + 40), with: Data(repeating: 0xff, count: 8))
        try bytes.write(to: file)
        XCTAssertNil(GameImportMetadata(for: group).embeddedIcon)
    }

    func testZeroLengthPackagesSkippedDuringReviewWhileFutureFormatsStillGroupByName() throws {
        let folder = try gameFolder()
        let empty = folder.appendingPathComponent("[0100000000001000].nsp")
        try Data().write(to: empty)
        try Data("NUP\u{2}".utf8).write(to: folder.appendingPathComponent("[0400000000002000].nup"))
        let groups = GameInputClassifier.groupDroppedURLs([folder], skipEmptyPackages: true)
        XCTAssertEqual(groups.map(\.baseTitleID), ["0400000000002000"])
    }

    func testStandaloneUpdateAndDummyBaseNUPsExtractIDTitleAndLocalizedChineseIcon() throws {
        func appendLE(_ value: UInt32, to data: inout Data) {
            var le = value.littleEndian
            withUnsafeBytes(of: &le) { data.append(contentsOf: $0) }
        }
        func appendLE64(_ value: UInt64, to data: inout Data) {
            var le = value.littleEndian
            withUnsafeBytes(of: &le) { data.append(contentsOf: $0) }
        }
        func tlv(_ type: UInt16, _ payload: Data) -> Data {
            var out = Data()
            var t = type.littleEndian
            withUnsafeBytes(of: &t) { out.append(contentsOf: $0) }
            out.append(contentsOf: [0, 0])
            appendLE(UInt32(payload.count), to: &out)
            out.append(payload)
            return out
        }
        func liconEntry(_ lang: String, _ bytes: Data) -> Data {
            let langBytes = Data(lang.utf8)
            var out = Data([UInt8(langBytes.count)])
            out.append(langBytes)
            appendLE(UInt32(bytes.count), to: &out)
            out.append(bytes)
            return out
        }
        func makeNUP(records: [(kind: UInt8, tid: UInt64, meta: Data)]) -> Data {
            let tocOffset = 128
            let tocSize = 48 + records.count * 64
            var bytes = Data(count: tocOffset + tocSize)
            bytes.replaceSubrange(0..<4, with: "NUP\u{1}".utf8)
            bytes[4] = 128
            bytes[8] = UInt8(tocOffset)
            bytes[72] = UInt8(records.count)
            bytes.replaceSubrange(tocOffset..<(tocOffset + 4), with: "TOC\u{1}".utf8)
            bytes[tocOffset + 4] = UInt8(records.count)
            for (i, rec) in records.enumerated() {
                let base = tocOffset + 48 + i * 64
                var tidData = Data()
                appendLE64(rec.tid, to: &tidData)
                bytes.replaceSubrange(base..<(base + 8), with: tidData)
                bytes[base + 24] = rec.kind
                if !rec.meta.isEmpty {
                    var offData = Data()
                    appendLE64(UInt64(bytes.count), to: &offData)
                    bytes.replaceSubrange((base + 32)..<(base + 40), with: offData)
                    var szData = Data()
                    appendLE(UInt32(rec.meta.count), to: &szData)
                    bytes.replaceSubrange((base + 40)..<(base + 44), with: szData)
                    bytes.append(rec.meta)
                }
            }
            return bytes
        }

        let zhIcon = Data([0xFF, 0xD8, 0xFF, 0xE0, 0x01])
        let jaIcon = Data([0xFF, 0xD8, 0xFF, 0xE0, 0x02])
        let licons = liconEntry("en-US", Data()) + liconEntry("ja-JP", jaIcon) + liconEntry("zh-Hans", zhIcon)
        let standalone = try gameFolder().appendingPathComponent("standalone.nup")
        try makeNUP(records: [
            (kind: 1, tid: 0x0400_0000_0000_B800, meta: tlv(2, control) + tlv(10, licons)),
        ]).write(to: standalone)

        let g1 = try XCTUnwrap(GameInputClassifier.groupDroppedURLs([standalone]).first)
        XCTAssertEqual(g1.baseTitleID, "040000000000B000")
        let m1 = GameImportMetadata(for: g1)
        XCTAssertEqual(m1.title, "灯塔")
        XCTAssertEqual(m1.embeddedIcon, zhIcon)

        let dummyBase = try gameFolder().appendingPathComponent("dummy_base.nup")
        try makeNUP(records: [
            (kind: 0, tid: 0, meta: tlv(2, control)),
            (kind: 1, tid: 0x0400_0000_0000_C800, meta: tlv(3, jaIcon)),
        ]).write(to: dummyBase)

        let g2 = try XCTUnwrap(GameInputClassifier.groupDroppedURLs([dummyBase]).first)
        XCTAssertEqual(g2.baseTitleID, "040000000000C000")
        let m2 = GameImportMetadata(for: g2)
        XCTAssertEqual(m2.title, "灯塔")
        XCTAssertEqual(m2.embeddedIcon, jaIcon)
    }
}

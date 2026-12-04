import XCTest
@testable import TraceKit

final class LibraryBoardMatchingTests: XCTestCase {
    func testLegacyEntryMatchesRecentCopyAndKeepsAnnotations() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = LibraryStore(root: root.appendingPathComponent("Library"))
        let source = root.appendingPathComponent("820-example.brd")
        let boardContents = Data("board bytes".utf8)
        try boardContents.write(to: source)
        let saved = try store.add(name: "820-example.brd", kind: .board) {
            try FileManager.default.copyItem(at: source, to: $0)
        }
        let notes = LibraryNote(id: UUID(), target: .init(net: "TEST_RAIL"), text: "Reference reading", createdAt: Date())
        _ = try store.saveNote(notes, in: saved.id)
        let ink = LibraryStore.StoredMarkup(drawings: ["top": Data([1, 2, 3])])
        try store.saveMarkup(ink, in: saved.id)

        // Existing builds saved this manifest without a fingerprint.
        let manifest = root.appendingPathComponent("Library/\(saved.id.uuidString)/entry.json")
        var legacy = try XCTUnwrap(try JSONSerialization.jsonObject(with: Data(contentsOf: manifest)) as? [String: Any])
        legacy.removeValue(forKey: "boardFingerprint")
        try JSONSerialization.data(withJSONObject: legacy).write(to: manifest)
        XCTAssertNil(try store.item(saved.id).boardFingerprint)

        let recent = root.appendingPathComponent("Other Filename.brd")
        try boardContents.write(to: recent)
        let matched = try XCTUnwrap(store.matchingBoard(for: recent))
        XCTAssertEqual(matched.id, saved.id)
        XCTAssertEqual(matched.notes.map(\.id), [notes.id])
        XCTAssertEqual(try store.loadMarkup(in: matched.id).drawings, ink.drawings)
        XCTAssertNotNil(try store.item(saved.id).boardFingerprint)
        XCTAssertEqual(try store.list().count, 1)

        try Data("board BYTES".utf8).write(to: source)
        XCTAssertNil(try store.matchingBoard(for: source))
    }

    func testFolderMatchChecksMemberContentsAndNames() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = LibraryStore(root: root.appendingPathComponent("Library"))
        let folder = root.appendingPathComponent("ASC Set", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let parts = folder.appendingPathComponent("parts.asc")
        let pins = folder.appendingPathComponent("pins.asc")
        try Data([1, 2]).write(to: parts)
        try Data([3, 4]).write(to: pins)

        let group = try store.createBoardGroup(name: "One Board")
        let saved = try store.attachBoard(to: group.id, name: "ASC Set", kind: .boardFolder) {
            try FileManager.default.copyItem(at: folder, to: $0)
        }
        XCTAssertNotNil(saved.boardFingerprint)
        XCTAssertEqual(try store.matchingBoard(for: folder)?.id, group.id)

        try Data([4, 3]).write(to: pins)
        XCTAssertNil(try store.matchingBoard(for: folder))
        try Data([3, 4]).write(to: pins)
        try FileManager.default.moveItem(at: pins, to: folder.appendingPathComponent("different.asc"))
        XCTAssertNil(try store.matchingBoard(for: folder))
    }

    func testDuplicateContentReusesTheGroupWithThePairedSchematic() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = LibraryStore(root: root.appendingPathComponent("Library"))
        let file = root.appendingPathComponent("Board.brd")
        try Data([1, 2, 3]).write(to: file)
        _ = try store.add(name: "Board.brd", kind: .board) {
            try FileManager.default.copyItem(at: file, to: $0)
        }
        let withSchematic = try store.add(name: "Board with schematic.brd", kind: .board) {
            try FileManager.default.copyItem(at: file, to: $0)
        }
        let pdf = try XCTUnwrap(Bundle.main.resourceURL?.appendingPathComponent("practice/LED Practice Schematic.pdf"))
        let schematic = try store.add(name: "Schematic.pdf", kind: .schematic) {
            try FileManager.default.copyItem(at: pdf, to: $0)
        }
        try store.pair(board: withSchematic.id, with: schematic.id)

        let matched = try XCTUnwrap(store.matchingBoard(for: file))
        XCTAssertEqual(matched.id, withSchematic.id)
        XCTAssertEqual(matched.schematicID, schematic.id)
    }
}

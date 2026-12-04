import XCTest
@testable import TraceKit

final class RepairWorkspaceTests: XCTestCase {
    func testInfoBarAndToolbarAppearanceRoundTrip() throws {
        let suite = UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        var appearance = WorkspaceAppearance(defaults: defaults)
        XCTAssertEqual(appearance.infoBarTextSize, .standard)
        XCTAssertTrue(appearance.infoBarColors.isEmpty)
        appearance.showToolbarLabels.toggle()
        appearance.infoBarTextSize = .extraLarge
        appearance.infoBarColors = [.background: 0x10203080, .outline: 0xff1122ff, .text: 0xfefdfcff]
        appearance.save(to: defaults)

        let loaded = WorkspaceAppearance(defaults: defaults)
        XCTAssertEqual(loaded.showToolbarLabels, appearance.showToolbarLabels)
        XCTAssertEqual(loaded.infoBarTextSize, .extraLarge)
        XCTAssertEqual(loaded.infoBarColors, appearance.infoBarColors)
        XCTAssertEqual(loaded.rendererSettings["infoBarTextSize"] as? Int, 17)
        XCTAssertEqual(loaded.rendererSettings["infoBarColors"] as? [String: String],
                       ["background": "#10203080", "outline": "#FF1122FF", "text": "#FEFDFCFF"])
    }

    func testPDFSearchFindsLiteralTextAndUsesUTF16Offsets() throws {
        let text = "😀 Rail GND, rail gnd\nAnother line" as NSString
        let matches = SchematicSearch.ranges(in: text, query: "RAIL GND", limit: 10)
        XCTAssertEqual(matches.map(text.substring(with:)), ["Rail GND", "rail gnd"])
        XCTAssertEqual(matches.first?.location, 3)
        XCTAssertEqual(SchematicSearch.ranges(in: text, query: "GND", limit: 1).count, 1)
        XCTAssertTrue(SchematicSearch.ranges(in: text, query: "", limit: 10).isEmpty)

        let fixture = try XCTUnwrap(Bundle.main.resourceURL?.appendingPathComponent("practice/LED Practice Schematic.pdf"))
        let search = SchematicSearch.find("gnd", in: fixture, cancelled: { false })
        XCTAssertTrue(search.hasText)
        XCTAssertEqual(search.hits.map(\.page), [0, 0])
        XCTAssertTrue(SchematicSearch.find("GND", in: fixture, cancelled: { true }).hits.isEmpty)
    }

    func testLibraryWorkspacePersistsCameraAndReferenceHistoryAndInvalidatesReplacedPDF() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = LibraryStore(root: root)
        let board = try store.add(name: "Fixture.brd", kind: .board) { try Data([1, 2, 3]).write(to: $0) }
        XCTAssertEqual(try store.workspace(for: board.id), RepairWorkspaceState())

        let fixture = try XCTUnwrap(Bundle.main.resourceURL?.appendingPathComponent("practice/LED Practice Schematic.pdf"))
        let pdf = try store.add(name: "First.pdf", kind: .schematic) { try FileManager.default.copyItem(at: fixture, to: $0) }
        let replacement = try store.add(name: "Second.pdf", kind: .schematic) { try FileManager.default.copyItem(at: fixture, to: $0) }
        try store.pair(board: board.id, with: pdf.id)
        let camera = try XCTUnwrap(BoardViewport(message: ["x": 2.0, "y": 3.0, "scale": 0.8, "rotation": -1.2,
                                                         "side": 1, "bothSides": true, "dualRotated": true, "mirrored": false]))
        let position = SchematicLocation(documentID: pdf.id, pageIndex: 0, bounds: CGRect(x: 30, y: 50, width: 60, height: 10))
        let hit = CrossReference(identifier: BoardIdentifier(kind: .net, value: "LED_A"),
                                 component: "R1", pin: "2", location: position)
        var state = RepairWorkspaceState(board: camera, schematic: SchematicViewport(location: position, zoom: 2),
                                         visibleSchematicID: pdf.id, splitFraction: 0.5)
        for page in 0..<25 {
            state.remember(CrossReference(identifier: hit.identifier, component: nil, pin: nil,
                                          location: SchematicLocation(documentID: pdf.id, pageIndex: page, bounds: nil)))
        }
        state.remember(hit)
        state.remember(hit)
        XCTAssertEqual(state.references.count, 20)
        XCTAssertEqual(state.references.first, hit)
        XCTAssertEqual(state.references.filter { $0 == hit }.count, 1)
        try store.saveWorkspace(state, for: board.id)
        XCTAssertEqual(try store.workspace(for: board.id), state)

        try store.pair(board: board.id, with: replacement.id)
        let reopened = try store.workspace(for: board.id)
        XCTAssertEqual(reopened.board, camera)
        XCTAssertEqual(reopened.splitFraction, 0.5)
        XCTAssertNil(reopened.visibleSchematicID)
        XCTAssertNil(reopened.schematic)
        XCTAssertTrue(reopened.references.isEmpty)
    }

    func testInvalidRendererCameraIsRejected() {
        let camera: [String: Any] = ["x": Double.infinity, "y": 0.0, "scale": 1.0, "rotation": 0.0,
                                     "side": 0, "bothSides": false, "dualRotated": false, "mirrored": false]
        XCTAssertNil(BoardViewport(message: camera))
    }
}

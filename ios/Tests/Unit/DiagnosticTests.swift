import XCTest
import PencilKit
@testable import TraceKit

final class DiagnosticTests: XCTestCase {
    private var profile: DiagnosticProfile {
        get throws {
            let url = try XCTUnwrap(Bundle.main.url(forResource: "DiagnosticProfiles", withExtension: "json"))
            return try XCTUnwrap(DiagnosticProfile.load(from: url).first { $0.status == .generic })
        }
    }

    private func session() throws -> DiagnosticSession {
        try DiagnosticSession(identity: .init(board: .init(fingerprint: "fixture")),
                              setup: .init(), profile: profile)
    }

    private func reading(_ step: String, _ mode: DiagnosticMode, _ value: String? = nil,
                         unit: DiagnosticUnit = .volts, event: DiagnosticEvent = .none) -> DiagnosticMeasurement {
        .init(stepID: step, mode: mode, kind: value == nil ? .observation : .numeric,
              value: value.flatMap { DiagnosticNumber($0, unit: unit, locale: Locale(identifier: "en_US")) },
              current: nil, net: nil, point: nil, power: mode.needsDisconnection ? .disconnected : .charger,
              residualVerified: mode.needsDisconnection, modeConfirmed: true, polarity: .blackGround,
              operating: .unknown, beep: .unknown, expectation: .unknown, signal: .unknown, circuit: "",
              event: event, notes: "", schematicPage: nil, supersedes: nil)
    }

    func testUnitsAndTypedOverRange() throws {
        let locale = Locale(identifier: "de_DE")
        XCTAssertEqual(DiagnosticNumber(" 2,6 ", unit: .kilohms, locale: locale)?.normalized, 2600)
        XCTAssertEqual(DiagnosticNumber("472", unit: .millivolts, locale: locale)?.normalized, Decimal(string: "0.472"))
        XCTAssertNil(DiagnosticNumber("-0,4", unit: .ohms, locale: locale))
        XCTAssertNil(DiagnosticNumber("3,4 kΩ", unit: .ohms, locale: locale))
        XCTAssertNil(DiagnosticNumber("OL", unit: .volts, locale: locale))
        XCTAssertFalse(DiagnosticMode.diode.units.contains(.ohms))
        var log = try session()
        var observation = reading("s2-diode", .diode)
        observation.kind = .overRange
        log.record(observation)
        XCTAssertEqual(DiagnosticEngine.evaluate(log).findings.first?.rule, "over-range")
        XCTAssertNil(log.active.first?.value)
    }

    func testHazardsAndSafetyTransitions() throws {
        var checks = DiagnosticSafety(power: .charger, meterConfirmed: true, disconnected: true, residual: true, probeConfirmed: true)
        XCTAssertNotNil(checks.blocker(mode: .resistance, hazard: false))
        checks = DiagnosticSafety(power: .disconnected, meterConfirmed: true, disconnected: true)
        XCTAssertNotNil(checks.blocker(mode: .diode, hazard: false))
        checks.residual = true
        XCTAssertNil(checks.blocker(mode: .diode, hazard: false))
        XCTAssertNotNil(DiagnosticSafety().blocker(mode: .resistance, hazard: false))
        var log = try session()
        log.record(reading("usb", .observation, event: .sag))
        XCTAssertTrue(log.hazardPending)
        XCTAssertTrue(DiagnosticEngine.evaluate(log).blocked.contains("input"))
        XCTAssertNotNil(checks.blocker(mode: .dcVoltage, hazard: true))
    }

    func testThresholdAndNearBaselineInference() throws {
        var log = try session()
        log.setup.lead = DiagnosticNumber("0.2", unit: .ohms, locale: Locale(identifier: "en_US"))
        log.record(reading("bus-resistance", .resistance, "0.2", unit: .ohms))
        var shortFusePath = reading("fuse", .continuity, "0.2", unit: .ohms)
        shortFusePath.circuit = "F1"
        log.record(shortFusePath)
        var core = reading("core-resistance", .continuity, "0.2", unit: .ohms)
        core.beep = .sustained
        log.record(core)
        log.record(reading("fuse", .continuity, "35", unit: .ohms))
        log.setup.beepThreshold = DiagnosticNumber("25", unit: .ohms)
        let below = DiagnosticEngine.evaluate(log).findings
        log.setup.beepThreshold = DiagnosticNumber("50", unit: .ohms)
        let above = DiagnosticEngine.evaluate(log).findings
        XCTAssertEqual(above.map(\.rule), ["low-bus", "low-fuse-path", "core", "continuity"])
        XCTAssertNotEqual(above.last?.message, below.last?.message)
        XCTAssertEqual(above.last?.status, below.last?.status)
        XCTAssertEqual(above, DiagnosticEngine.evaluate(log).findings)
    }

    func testAwakeAndLinkedRegulatorDecisions() throws {
        var log = try session()
        log.record(reading("awake", .dcVoltage, "0"))
        XCTAssertEqual(DiagnosticEngine.evaluate(log).findings.first?.rule, "activation-unknown")

        var output = reading("output", .dcVoltage, "0")
        output.circuit = "fixture U1"
        output.expectation = .active
        output.operating = .awakeCommanded
        log.record(output)
        var input = reading("vin", .dcVoltage, "3.8")
        input.circuit = output.circuit
        input.operating = output.operating
        log.record(input)
        var enable = reading("enable", .dcVoltage, "0")
        enable.circuit = output.circuit
        enable.operating = output.operating
        enable.signal = .deasserted
        log.record(enable)
        XCTAssertEqual(DiagnosticEngine.evaluate(log).findings[1].rule, "inactive-enable")
        enable.supersedes = enable.id
        enable.id = UUID()
        enable.signal = .asserted
        log.record(enable)
        var load = reading("load", .resistance, "0.2", unit: .ohms)
        load.circuit = output.circuit
        log.setup.lead = DiagnosticNumber("0.2", unit: .ohms, locale: .init(identifier: "en_US"))
        log.record(load)
        XCTAssertEqual(DiagnosticEngine.evaluate(log).findings[1].rule, "load-hypothesis")
        log.withdrawn.insert(load.id)
        XCTAssertEqual(DiagnosticEngine.evaluate(log).findings[1].rule, "output-missing")
    }

    func testResolverRejectsWrongNetAmbiguityAndMissingCoordinates() {
        let fixture: [String: Any] = ["nets": ["RAIL", "GND", "RAIL_ALIAS"], "components": [
            ["ref": "U1", "layer": 1, "pins": [
                ["name": "A2", "net": 0, "x": 8.0, "y": -10.0],
                ["name": "A3", "net": 0, "x": 11.0],
                ["name": "A4", "net": 0, "x": 8.0, "y": -8.0],
                ["name": "A4", "net": 0, "x": 8.0, "y": -8.0]
            ]],
            ["ref": "C1", "layer": 0, "pins": [["name": "1", "net": 0, "x": 80.0, "y": 10.0]]]
        ]]
        let index = DiagnosticBoardIndex(board: fixture)
        let exact = DiagnosticPin(reference: "U1", pin: "A2", net: "RAIL")
        XCTAssertEqual(index.resolve(exact)?.side, 1)
        XCTAssertNil(index.resolve(exact, aliases: ["RAIL_ALIAS"]))
        XCTAssertNil(index.resolve(.init(reference: "U1", pin: "A2", net: "GND")))
        XCTAssertNil(index.resolve(.init(reference: "U1", pin: "A3", net: "RAIL")))
        XCTAssertNil(index.resolve(.init(reference: "U1", pin: "A4", net: "RAIL")))
        XCTAssertEqual(index.points(on: "RAIL").map(\.label), ["C1.1", "U1.A2"])
        XCTAssertTrue(index.points(on: "rail").isEmpty)
    }

    func testStoreHistoryAndLiteralExport() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = DiagnosticStore(root: root)
        XCTAssertTrue(try store.load().sessions.isEmpty)
        var log = try session()
        var original = reading("usb", .usbC, "5")
        original.notes = "=HYPERLINK(\"private\")\nNext line"
        log.record(original)
        var edit = reading("usb", .usbC, "0")
        edit.supersedes = original.id
        log.record(edit)
        try store.save(log)
        try Data("bad".utf8).write(to: root.appendingPathComponent("corrupt.json"))
        let snapshot = try store.load()
        XCTAssertEqual(snapshot.unreadable, 1)
        XCTAssertEqual(snapshot.sessions.first?.active.map(\.id), [edit.id])
        let csv = DiagnosticExport.csv(log, includeFreeText: true)
        XCTAssertTrue(csv.contains("Superseded"))
        XCTAssertTrue(csv.contains("'=HYPERLINK(\"\"private\"\")\nNext line"))
        XCTAssertFalse(DiagnosticExport.csv(log, includeFreeText: false).contains("private"))
        log.withdrawn.insert(edit.id)
        XCTAssertEqual(log.active.map(\.id), [original.id])
        XCTAssertTrue(DiagnosticExport.markdown(log, includeFreeText: false).contains("Withdrawn"))
    }

    func testA2992DraftAndAmbiguousOLRetainUncertainty() throws {
        let url = try XCTUnwrap(Bundle.main.url(forResource: "DiagnosticProfiles", withExtension: "json"))
        let profiles = try DiagnosticProfile.load(from: url)
        let draft = try XCTUnwrap(profiles.first { $0.boards.contains { $0.pcb == "820-02918" } })
        var task = try session()
        task.identity.pcb = "820-02918"
        task.identity.revision = "4.0.0"
        task.identity.confirmed = true
        XCTAssertFalse(draft.matches(task.identity, board: DiagnosticBoardIndex(board: [:])))
        XCTAssertTrue(draft.references.allSatisfy { $0.confidence == .advisory })
        XCTAssertTrue(draft.steps.contains { $0.net == "PP1V8_AON_DEADBATTERY_R" })
        for (net, value) in [("PP1V8_AON", "1.798"), ("PP1V8_AON_DEADBATTERY_R", "1.8"), ("PP1V2_S2", "1.231")] {
            var measure = reading("manual", .dcVoltage, value)
            measure.net = net
            task.record(measure)
        }
        task.record(reading("manual", .observation, event: .unclearOL))
        task.record(reading("usb", .usbC, "4.3"))
        task.record(reading("firmware", .observation, event: .reviveFailed))
        let result = DiagnosticEngine.evaluate(task)
        XCTAssertTrue(result.suggestions.contains("bus"))
        XCTAssertTrue(result.findings.contains { $0.rule == "unclear-over-range" && $0.status == .unresolved })
        XCTAssertTrue(result.findings.contains { $0.rule == "revive-failed" })
        XCTAssertEqual(task.active.filter { $0.kind == .numeric }.count, 4)
    }

    func testBVRUsesPackagedParserAndFindsMacBookProbePoint() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".bvr")
        defer { try? FileManager.default.removeItem(at: url) }
        let text = """
        BVRAW_FORMAT_3
        PART_NAME TP1
          PART_SIDE B
          PART_ORIGIN 200 100
          PIN_ID TP1-1
            PIN_NUMBER 1
            PIN_ORIGIN 202 98
            PIN_SIDE B
            PIN_NET FIXTURE_G3H
          PIN_END
        PART_END
        OUTLINE_POINTS 0 0 300 0 300 300 0 300
        """
        try text.write(to: url, atomically: true, encoding: .utf8)

        let parsed = expectation(description: "Bundled BVR parser")
        PythonRuntime.shared.start()
        PythonRuntime.shared.call("open_board", [url.path]) { raw in
            defer { parsed.fulfill() }
            do {
                let board = try XCTUnwrap(try JSONSerialization.jsonObject(with: Data(raw.utf8)) as? [String: Any])
                XCTAssertEqual(board["ok"] as? Bool, true, raw)
                let index = DiagnosticBoardIndex(board: board)
                let point = try XCTUnwrap(index.resolve(.init(reference: "TP1", pin: "1", net: "FIXTURE_G3H")))
                XCTAssertEqual(point.side, 1)
                XCTAssertEqual(point.x, 202)
                XCTAssertEqual(point.y, 98)
            } catch {
                XCTFail(String(describing: error))
            }
        }
        wait(for: [parsed], timeout: 10)
    }

    func testMacBookDraftAndMagSafeRoute() throws {
        let url = try XCTUnwrap(Bundle.main.url(forResource: "DiagnosticProfiles", withExtension: "json"))
        let profiles = try DiagnosticProfile.load(from: url)
        let draft = try XCTUnwrap(profiles.first { $0.boards.contains { $0.pcb == "820-01949" } })
        XCTAssertEqual(draft.status, .draft)
        XCTAssertTrue(draft.steps.contains { $0.net == "PPBUS_G3H" && $0.mode == .resistance })
        XCTAssertTrue(draft.steps.contains { $0.net == "PP3V3_G3H" && $0.mode == .dcVoltage })
        XCTAssertTrue(draft.steps.allSatisfy { !($0.candidates ?? []).isEmpty && $0.schematicPage != nil })

        var log = try session()
        log.setup.inputSource = .magSafe
        let result = DiagnosticEngine.evaluate(log)
        XCTAssertEqual(result.suggestions.first, "adapter")
        XCTAssertFalse(result.suggestions.contains("usb"))
        log.setup.lead = DiagnosticNumber("0.2", unit: .ohms, locale: .init(identifier: "en_US"))
        var bus = reading("manual", .resistance, "0.2", unit: .ohms)
        bus.net = "PPBUS_G3H"
        bus.draftRole = .bus
        log.record(bus)
        XCTAssertEqual(DiagnosticEngine.evaluate(log).findings.first?.rule, "low-bus")
    }

    @MainActor
    func testMatchedMacBookCheckPreservesContextUntilTargetChanges() async throws {
        let profilesURL = try XCTUnwrap(Bundle.main.url(forResource: "DiagnosticProfiles", withExtension: "json"))
        let profiles = try DiagnosticProfile.load(from: profilesURL)
        let profile = try XCTUnwrap(profiles.first { $0.id == "apple.820-01949.no-power.draft" })
        let files = try XCTUnwrap(profile.checkedFiles)
        let check = try XCTUnwrap(profile.steps.first { $0.id == "bus-resistance" })
        let raw: [String: Any] = ["nets": ["PPBUS_G3H"], "components": [
            ["ref": "C3501_VWR", "layer": 0, "pins": [["name": "1", "net": 0, "x": 8.0, "y": 10.0]]]
        ]]
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let model = DiagnosticWorkspace(board: DiagnosticBoardIndex(board: raw), boardName: "Test",
                                        schematicName: "Schematic", boardDocument: .init(fingerprint: files.board),
                                        schematicDocument: .init(fingerprint: files.schematic), profiles: profiles,
                                        store: .init(root: directory), inventory: .init())
        model.newSession()
        model.identity.pcb = "820-01949"
        model.identity.revision = "fixture"
        model.identity.confirmed = true
        model.start()
        XCTAssertTrue(model.canUseDraft(profile))
        model.useDraft(check, profile: profile)
        XCTAssertEqual(model.draft?.mode, .resistance)
        XCTAssertEqual(model.draft?.draftRole, .bus)
        XCTAssertEqual(model.draft?.point?.reference.net, "PPBUS_G3H")
        model.changeNet("OTHER")
        XCTAssertNil(model.draft?.draftProfile)
        XCTAssertNil(model.draft?.draftRole)
    }

    func testSavedPencilStrokeFollowsFlippedCoordinates() throws {
        let start = CGPoint(x: 28, y: 9)
        let end = CGPoint(x: 80, y: 12)
        let points = [start, end].enumerated().map { offset, point in
            PKStrokePoint(location: point, timeOffset: Double(offset), size: .init(width: 3, height: 3),
                          opacity: 1, force: 1, azimuth: 0, altitude: 1)
        }
        let path = PKStrokePath(controlPoints: points, creationDate: Date())
        let drawing = PKDrawing(strokes: [PKStroke(ink: PKInk(.pen, color: .red), path: path)])
        let projections = [
            CGAffineTransform(a: -2, b: 0, c: 0, d: 2, tx: 240, ty: 30), // bottom
            CGAffineTransform(a: -2, b: 0, c: 0, d: -2, tx: 240, ty: 180), // dual top flipped
            CGAffineTransform(a: 2, b: 0, c: 0, d: -2, tx: 18, ty: 180) // dual bottom flipped
        ]
        for transform in projections {
            let projected = try XCTUnwrap(drawing.transformed(using: transform).strokes.first)
            for index in points.indices {
                let actual = projected.path[index].location.applying(projected.transform)
                let expected = points[index].location.applying(transform)
                XCTAssertEqual(actual.x, expected.x, accuracy: 0.001)
                XCTAssertEqual(actual.y, expected.y, accuracy: 0.001)
            }
        }
    }
}

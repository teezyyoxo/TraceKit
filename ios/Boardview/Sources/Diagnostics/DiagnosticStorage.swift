import CryptoKit
import Foundation

struct DiagnosticStore {
    static let local = DiagnosticStore(root: FileManager.default.urls(
        for: .applicationSupportDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("TraceKit/Diagnostics", isDirectory: true))

    let root: URL

    struct Inventory {
        var sessions: [DiagnosticSession] = []
        var unreadable = 0
    }

    func load() throws -> Inventory {
        let files: [URL]
        do {
            files = try FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: nil)
        } catch let error as CocoaError where error.code == .fileReadNoSuchFile || error.code == .fileNoSuchFile {
            return Inventory()
        }
        var inventory = Inventory()
        for url in files where url.pathExtension == "json" {
            do {
                let session = try JSONDecoder().decode(DiagnosticSession.self, from: Data(contentsOf: url))
                guard session.schema == DiagnosticSession.schemaVersion,
                      session.id.uuidString == url.deletingPathExtension().lastPathComponent,
                      session.profile.isValid else { throw CocoaError(.fileReadCorruptFile) }
                inventory.sessions.append(session)
            } catch {
                // Leave unreadable or newer files in place for recovery.
                inventory.unreadable += 1
            }
        }
        inventory.sessions.sort { $0.modified > $1.modified }
        return inventory
    }

    func save(_ session: DiagnosticSession) throws {
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        var root = self.root
        var metadata = URLResourceValues()
        metadata.isExcludedFromBackup = true
        try root.setResourceValues(metadata)
        let url = root.appendingPathComponent(session.id.uuidString).appendingPathExtension("json")
        try JSONEncoder().encode(session).write(to: url, options: .atomic)
    }

    static func fingerprint(of url: URL) throws -> String {
        let keys: Set<URLResourceKey> = [.isDirectoryKey, .isRegularFileKey, .isSymbolicLinkKey]
        var hasher = SHA256()
        func addFile(_ file: URL) throws {
            let handle = try FileHandle(forReadingFrom: file)
            defer { try? handle.close() }
            let size = try handle.seekToEnd()
            try handle.seek(toOffset: 0)
            hasher.update(data: Data(String(size).utf8) + Data([0]))
            var read: UInt64 = 0
            while let data = try handle.read(upToCount: 256 * 1024), !data.isEmpty {
                read += UInt64(data.count)
                hasher.update(data: data)
            }
            guard read == size else { throw CocoaError(.fileReadCorruptFile) }
        }

        if try url.resourceValues(forKeys: keys).isDirectory == true {
            hasher.update(data: Data("folder\0".utf8))
            var enumerationError: Error?
            let enumerator = FileManager.default.enumerator(at: url, includingPropertiesForKeys: Array(keys),
                                                           options: [.skipsHiddenFiles]) { _, error in
                enumerationError = error
                return false
            }
            guard let enumerator else { throw CocoaError(.fileReadUnknown) }
            let files = try enumerator.compactMap { entry -> URL? in
                guard let file = entry as? URL else { return nil }
                let metadata = try file.resourceValues(forKeys: keys)
                return metadata.isRegularFile == true && metadata.isSymbolicLink != true ? file : nil
            }.sorted { $0.path < $1.path }
            if let enumerationError { throw enumerationError }
            for file in files {
                let relative = file.pathComponents.dropFirst(url.pathComponents.count).joined(separator: "/")
                hasher.update(data: Data(relative.utf8) + Data([0]))
                try addFile(file)
            }
        } else {
            hasher.update(data: Data("file\0".utf8))
            try addFile(url)
        }
        return hasher.finalize().map { String(format: "%02x", $0) }.joined()
    }
}

enum DiagnosticExport {
    static func write(_ session: DiagnosticSession, includeFreeText: Bool) throws -> [URL] {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("TraceKit-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false)
        let report = root.appendingPathComponent("TraceKit Diagnostics.md")
        let log = root.appendingPathComponent("TraceKit Measurements.csv")
        do {
            try markdown(session, includeFreeText: includeFreeText).write(to: report, atomically: true, encoding: .utf8)
            try csv(session, includeFreeText: includeFreeText).write(to: log, atomically: true, encoding: .utf8)
            return [report, log]
        } catch {
            try? FileManager.default.removeItem(at: root)
            throw error
        }
    }

    static func markdown(_ session: DiagnosticSession, includeFreeText: Bool) -> String {
        let result = DiagnosticEngine.evaluate(session)
        let locale = ISO8601DateFormatter()
        var text = """
        # TraceKit No Power diagnostic report

        - Created \(locale.string(from: session.created))
        - Updated \(locale.string(from: session.modified))
        - Board \(md(session.identity.model)) / \(md(session.identity.pcb)) / revision \(md(session.identity.revision)) / SoC \(md(session.identity.soc))
        - Printed identity \(session.identity.confirmed ? "technician confirmed" : "unknown or unconfirmed")
        - Schematic pairing \(session.identity.schematicReviewed ? "technician reviewed" : "unverified")
        - Profile \(md(session.profile.title)) \(session.profile.version) / rules \(session.profile.rules)
        - Power input \(session.setup.inputSource?.rawValue ?? "Unknown")
        - Lead baseline \(session.setup.lead?.label ?? "Unknown"), continuity threshold \(session.setup.beepThreshold?.label ?? "Unknown")

        """
        if includeFreeText {
            let setup = session.setup
            text += "\n- Meter \(md(setup.meter)); charger \(md(setup.charger)); cable \(md(setup.cable)); initial battery \(md(setup.battery))\n"
            text += "- Symptoms \(md(setup.symptoms)); initial USB-C \(md(setup.usbC)); MagSafe LED \(md(setup.magSafe))\n"
        }
        if session.hazardPending { text += "\nPowered testing paused pending safety confirmation.\n" }
        text += "\n## Findings\n\n"
        for finding in result.findings {
            text += "- **\(finding.status.rawValue)** — \(md(finding.message)) [\(finding.measurementIDs.map { String($0.uuidString.prefix(8)) }.joined(separator: ", "))]\n"
        }
        text += "\n## Next checks\n\n"
        for id in result.suggestions.prefix(5) {
            if let step = session.profile.steps.first(where: { $0.id == id }) { text += "- \(md(step.title))\n" }
        }
        let remaining = session.profile.steps.filter { step in !session.active.contains { $0.stepID == step.id } && step.role != .manual }
        if !remaining.isEmpty {
            text += "\n## Untested or blocked\n\n"
            for step in remaining { text += "- \(md(step.title)) — \(result.blocked.contains(step.id) ? "blocked" : "untested")\n" }
        }
        text += "\n## Evidence history\n\n"
        for measurement in session.revisionLog {
            let state = historyState(measurement, session)
            let point = measurement.point.map { " · \($0.label) · \($0.sideLabel)" } ?? ""
            let schematic = measurement.schematicPage.map { " · PDF page \($0)" } ?? ""
            text += "- \(locale.string(from: measurement.timestamp)) · \(String(measurement.id.uuidString.prefix(8))) · \(state) · \(md(measurement.stepID)) · \(measurement.mode.title) · \(md(measurement.net ?? "Unknown"))\(md(point))\(schematic) · \(md(measurement.value?.label ?? measurement.kind.rawValue)) · \(measurement.power.rawValue) · \(measurement.operating.rawValue) · \(measurement.polarity.rawValue)"
            if let current = measurement.current { text += " · \(md(current.label))" }
            if let draft = measurement.draftProfile { text += " · file-matched draft \(md(draft))" }
            if includeFreeText {
                if !measurement.circuit.isEmpty { text += " · \(md(measurement.circuit))" }
                if !measurement.notes.isEmpty { text += " · \(md(measurement.notes))" }
            }
            text += "\n"
            if let batch = session.findingsLog.first(where: { $0.revision == measurement.id }),
               let original = batch.findings.first(where: { $0.measurementIDs.first == measurement.id }) {
                text += "  - Rules \(batch.version) at entry · \(original.status.rawValue) · \(md(original.message))\n"
            }
        }
        text += "\n## Sources\n\n"
        for source in session.profile.sources {
            let title = md(source.title)
            text += "- \(title) · \(md(source.conditions))"
            if let url = source.url, url.scheme == "https" { text += " <\(url.absoluteString)>" }
            text += "\n"
        }
        return text
    }

    static func csv(_ session: DiagnosticSession, includeFreeText: Bool) -> String {
        let date = ISO8601DateFormatter()
        let columns = ["id", "supersedes", "state", "timestamp", "profile", "profile_version", "rules", "pcb", "revision",
                       "step", "mode", "net", "net_id", "component", "pin", "side", "power", "meter_confirmed",
                       "residual_dc_absent", "polarity", "operating_state", "expected_state", "signal_state", "beep",
                       "event", "reading_kind", "raw", "unit", "normalized", "base_unit", "current_raw",
                       "current_unit", "current_amps", "pdf_page", "circuit", "notes", "draft_reference"]
        let rows = session.revisionLog.map { reading -> [String] in
            let value = reading.value
            let current = reading.current
            return [reading.id.uuidString, reading.supersedes?.uuidString ?? "", historyState(reading, session),
                    date.string(from: reading.timestamp), session.profile.id, session.profile.version, String(session.profile.rules),
                    session.identity.pcb, session.identity.revision, reading.stepID, reading.mode.title, reading.net ?? "",
                    reading.point.map { String($0.netID) } ?? "", reading.point?.reference.reference ?? "",
                    reading.point?.reference.pin ?? "", reading.point?.sideLabel ?? "", reading.power.rawValue,
                    String(reading.modeConfirmed), String(reading.residualVerified), reading.polarity.rawValue,
                    reading.operating.rawValue, reading.expectation.rawValue, reading.signal.rawValue, reading.beep.rawValue,
                    reading.event.rawValue, reading.kind.rawValue, value?.text ?? "", value?.unit.rawValue ?? "",
                    value.map { NSDecimalNumber(decimal: $0.normalized).stringValue } ?? "", value?.unit.base.rawValue ?? "",
                    current?.text ?? "", current?.unit.rawValue ?? "",
                    current.map { NSDecimalNumber(decimal: $0.normalized).stringValue } ?? "",
                    reading.schematicPage.map(String.init) ?? "", includeFreeText ? reading.circuit : "", includeFreeText ? reading.notes : "", reading.draftProfile ?? ""]
        }
        let numericColumns: Set<Int> = [12, 26, 28, 30, 32, 33]
        return ([columns] + rows).map { row in
            row.enumerated().map { csvField($0.element, numeric: numericColumns.contains($0.offset)) }.joined(separator: ",")
        }.joined(separator: "\r\n") + "\r\n"
    }

    private static func historyState(_ reading: DiagnosticMeasurement, _ session: DiagnosticSession) -> String {
        if session.withdrawn.contains(reading.id) { return "Withdrawn" }
        if session.revisionLog.contains(where: { $0.supersedes == reading.id && !session.withdrawn.contains($0.id) }) { return "Superseded" }
        return session.current.contains { $0.id == reading.id } ? "Current" : "Prior"
    }

    private static func md(_ value: String) -> String {
        let characters = "\\`*_[]<>#|"
        return value.replacingOccurrences(of: "\n", with: " ").replacingOccurrences(of: "\r", with: " ")
            .reduce(into: "") { output, char in
                if characters.contains(char) { output.append("\\") }
                output.append(char)
            }
    }

    private static func csvField(_ text: String, numeric: Bool) -> String {
        let first = text.drop(while: { $0.isWhitespace || $0.isNewline || $0 == "\u{FEFF}" }).first
        let formula = !numeric && (first.map { "=+-@".contains($0) } == true || text.first?.isNewline == true || text.first == "\t")
        let literal = formula ? "'" + text : text
        return "\"" + literal.replacingOccurrences(of: "\"", with: "\"\"") + "\""
    }
}

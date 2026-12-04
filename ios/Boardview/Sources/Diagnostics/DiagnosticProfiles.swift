import Foundation

struct DiagnosticProfile: Codable, Identifiable {
    enum Status: String, Codable { case generic, validated, draft }
    enum Role: String, Codable {
        case input, baseline, bus, fuse, fuseSource, fuseLoad, rail, core, output, vin, enable, load, powerGood, firmware, manual
    }

    struct BoardMatch: Codable {
        let pcb: String
        let revisions: [String]
        let soc: String?
    }

    struct Candidate: Codable {
        let pin: DiagnosticPin
        let access: DiagnosticAccess
        let reason: String
    }

    struct FilePair: Codable {
        let board: String
        let schematic: String
    }

    struct Step: Codable, Identifiable {
        let id: String
        let title: String
        let goal: String
        let mode: DiagnosticMode
        let role: Role
        let prerequisites: [String]?
        let operating: DiagnosticOperating?
        let activeLow: Bool?
        let net: String?
        let candidates: [Candidate]?
        let schematicPage: Int?
    }

    struct Reference: Codable, Identifiable {
        let id: String
        let net: String
        let mode: DiagnosticMode
        let unit: DiagnosticUnit
        let lower: Decimal
        let upper: Decimal
        let polarity: DiagnosticPolarity
        let operating: DiagnosticOperating
        let power: DiagnosticPower?
        let board: String?
        let revision: String?
        let source: String
        let confidence: Confidence

        enum Confidence: String, Codable { case verified, advisory, nominal }
    }

    struct Source: Codable, Identifiable {
        let id: String
        let title: String
        let url: URL?
        let conditions: String
    }

    let schema: Int
    let id: String
    let version: String
    let rules: Int
    let title: String
    let status: Status
    let boards: [BoardMatch]
    let steps: [Step]
    let aliases: [String: [String]]?
    let sources: [Source]
    let references: [Reference]
    let notes: [String]?
    let checkedFiles: FilePair?

    var isValid: Bool {
        let stepIDs = Set(steps.map(\.id))
        let sourceIDs = Set(sources.map(\.id))
        let aliasGroups = aliases ?? [:]
        let allNames = Array(aliasGroups.keys) + aliasGroups.values.flatMap { $0 }
        guard schema == 1, rules == DiagnosticEngine.version, !id.isEmpty, !version.isEmpty,
              stepIDs.count == steps.count, sourceIDs.count == sources.count,
              Set(references.map(\.id)).count == references.count,
              allNames.allSatisfy({ !$0.isEmpty }), Set(allNames).count == allNames.count,
              status != .validated || (!boards.isEmpty && boards.allSatisfy({ !$0.pcb.isEmpty && !$0.revisions.isEmpty })
                && steps.contains { !($0.candidates ?? []).isEmpty }),
              status == .draft || !steps.isEmpty else { return false }
        guard references.allSatisfy({ ref in
            ref.mode.units.contains(ref.unit) && !ref.net.isEmpty && ref.lower <= ref.upper &&
            (!ref.mode.needsDisconnection || ref.lower >= 0) && sourceIDs.contains(ref.source) &&
            (ref.confidence != .verified || (ref.board?.isEmpty == false && ref.revision?.isEmpty == false &&
                ref.polarity != .unknown && ref.operating != .unknown && ref.power != nil && ref.power != .unknown))
        }) else { return false }
        guard steps.allSatisfy({ step in
            !step.id.isEmpty && (step.schematicPage.map { $0 > 0 } ?? true) && (step.prerequisites ?? []).allSatisfy(stepIDs.contains) &&
            (step.candidates ?? []).allSatisfy { candidate in
                !candidate.pin.reference.isEmpty && !candidate.pin.pin.isEmpty &&
                !candidate.pin.net.isEmpty && candidate.pin.net == step.net
            }
        }) else { return false }
        // A dependency cycle is a profile error. Retests are user-initiated.
        var remaining = steps
        var visited = Set<String>()
        while !remaining.isEmpty {
            let ready = remaining.filter { Set($0.prerequisites ?? []).isSubset(of: visited) }
            guard !ready.isEmpty else { return false }
            visited.formUnion(ready.map(\.id))
            remaining.removeAll { visited.contains($0.id) }
        }
        return true
    }

    func matches(_ identity: DiagnosticIdentity, board: DiagnosticBoardIndex) -> Bool {
        guard status == .validated, isValid, identity.confirmed, !identity.revision.isEmpty else { return false }
        let models = boards.filter {
            $0.pcb == identity.pcb && $0.revisions.contains(identity.revision) &&
            ($0.soc == nil || $0.soc == identity.soc)
        }
        return models.count == 1 && steps.flatMap { $0.candidates ?? [] }.allSatisfy {
            board.resolve($0.pin, aliases: aliases?[$0.pin.net] ?? []) != nil
        }
    }

    static func load(from url: URL) throws -> [Self] {
        let profiles = try JSONDecoder().decode([Self].self, from: Data(contentsOf: url))
        guard profiles.allSatisfy(\.isValid), Set(profiles.map(\.id)).count == profiles.count,
              profiles.filter({ $0.status == .generic }).count == 1 else { throw CocoaError(.fileReadCorruptFile) }
        return profiles
    }
}

struct DiagnosticBoardIndex {
    let nets: [String]
    private let pointsByID: [Int: [DiagnosticPoint]]
    private let pins: [String: [String: [DiagnosticPoint]]]
    private let componentCounts: [String: Int]

    init(board: [String: Any]) {
        let nets = board["nets"] as? [String] ?? []
        let components = board["components"] as? [[String: Any]] ?? []
        var pointsByID: [Int: [DiagnosticPoint]] = [:]
        var pins: [String: [String: [DiagnosticPoint]]] = [:]
        var componentCounts: [String: Int] = [:]
        for component in components {
            guard let reference = component["ref"] as? String, !reference.isEmpty else { continue }
            componentCounts[reference, default: 0] += 1
            guard let side = component["layer"] as? Int, side == 0 || side == 1 else { continue }
            let componentPins = component["pins"] as? [[String: Any]] ?? []
            let counts = Dictionary(grouping: componentPins.compactMap { $0["name"] as? String }, by: { $0 })
            for pin in componentPins {
                guard (pin["layer"] as? Int ?? side) == side,
                      let name = pin["name"] as? String, !name.isEmpty, counts[name]?.count == 1,
                      let index = pin["net"] as? Int, nets.indices.contains(index), !nets[index].isEmpty,
                      let x = pin["x"] as? Double, let y = pin["y"] as? Double,
                      x.isFinite, y.isFinite else { continue }
                let point = DiagnosticPoint(reference: .init(reference: reference, pin: name, net: nets[index]),
                                            netID: index, side: side, x: x, y: y)
                pointsByID[index, default: []].append(point)
                pins[reference, default: [:]][name, default: []].append(point)
            }
        }
        self.nets = nets
        self.pointsByID = pointsByID
        self.pins = pins
        self.componentCounts = componentCounts
    }

    func netID(_ name: String, aliases: [String] = []) -> Int? {
        guard !name.isEmpty else { return nil }
        let names = Set([name] + aliases)
        let matches = nets.indices.filter { names.contains(nets[$0]) }
        return matches.count == 1 ? matches.first : nil
    }

    func resolve(_ pin: DiagnosticPin, aliases: [String] = []) -> DiagnosticPoint? {
        guard let index = netID(pin.net, aliases: aliases), componentCounts[pin.reference] == 1,
              let matches = pins[pin.reference]?[pin.pin], matches.count == 1,
              matches[0].netID == index else { return nil }
        return matches[0]
    }

    func points(on name: String, aliases: [String] = []) -> [DiagnosticPoint] {
        guard let index = netID(name, aliases: aliases) else { return [] }
        return (pointsByID[index] ?? []).filter { componentCounts[$0.reference.reference] == 1 }.sorted {
            if $0.side != $1.side { return $0.side < $1.side }
            return $0.label.localizedStandardCompare($1.label) == .orderedAscending
        }
    }
}

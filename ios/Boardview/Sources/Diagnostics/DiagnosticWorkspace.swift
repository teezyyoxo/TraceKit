import SwiftUI

struct DiagnosticReadingDraft {
    var mode: DiagnosticMode
    var kind: DiagnosticReading
    var text = ""
    var unit: DiagnosticUnit
    var current = ""
    var currentUnit: DiagnosticUnit = .amps
    var net = ""
    var point: DiagnosticPoint?
    var operating: DiagnosticOperating = .unknown
    var polarity: DiagnosticPolarity = .unknown
    var beep: DiagnosticBeep = .unknown
    var event: DiagnosticEvent = .none
    var expectation: DiagnosticExpectation = .unknown
    var signal: DiagnosticSignal = .unknown
    var circuit = ""
    var notes = ""
    var schematicPage = ""
    var supersedes: UUID?
    var requiredOperating: DiagnosticOperating?
    var draftProfile: String?
    var draftRole: DiagnosticProfile.Role?

    init(step: DiagnosticProfile.Step, editing: DiagnosticMeasurement? = nil) {
        mode = editing?.mode ?? step.mode
        kind = editing?.kind ?? (mode == .observation ? .observation : .numeric)
        unit = editing?.value?.unit ?? mode.units.first ?? .volts
        text = editing?.value?.text ?? ""
        current = editing?.current?.text ?? ""
        currentUnit = editing?.current?.unit ?? .amps
        net = editing?.net ?? step.net ?? ""
        point = editing?.point
        operating = editing?.operating ?? .unknown
        polarity = editing?.polarity ?? .unknown
        beep = editing?.beep ?? .unknown
        event = editing?.event ?? .none
        expectation = editing?.expectation ?? .unknown
        signal = editing?.signal ?? .unknown
        circuit = editing?.circuit ?? ""
        notes = editing?.notes ?? ""
        schematicPage = editing?.schematicPage.map(String.init) ?? ""
        supersedes = editing?.id
        requiredOperating = editing?.requiredOperating ?? step.operating
        draftProfile = editing?.draftProfile
        draftRole = editing?.draftRole
    }
}

@MainActor
final class DiagnosticWorkspace: ObservableObject {
    enum Screen { case home, setup, step, steps, history, findings, drafts }
    @Published var screen: Screen = .home
    @Published var identity: DiagnosticIdentity
    @Published var setup = DiagnosticSetup()
    @Published var lead = ""
    @Published var threshold = ""
    @Published var inventory: DiagnosticStore.Inventory
    @Published var session: DiagnosticSession?
    @Published var draft: DiagnosticReadingDraft?
    @Published var safety = DiagnosticSafety()
    @Published var error: String?
    @Published var includeFreeText = false
    @Published var lastFinding: DiagnosticFinding?
    @Published var hazardReviewed = false

    let board: DiagnosticBoardIndex
    let boardName: String
    let schematicName: String?
    let profiles: [DiagnosticProfile]
    let boardDocument: DiagnosticDocument
    let schematicDocument: DiagnosticDocument?
    let store: DiagnosticStore
    var onClose: (() -> Void)?
    var onShowPoint: ((DiagnosticPoint?) -> Void)?
    var onSearchBoard: ((String) -> Void)?
    var onSchematic: ((String?, Int?) -> Void)?
    var onShare: (([URL]) -> Void)?

    init(board: DiagnosticBoardIndex, boardName: String, schematicName: String?,
         boardDocument: DiagnosticDocument, schematicDocument: DiagnosticDocument?,
         profiles: [DiagnosticProfile], store: DiagnosticStore, inventory: DiagnosticStore.Inventory) {
        self.board = board
        self.boardName = boardName
        self.schematicName = schematicName
        self.boardDocument = boardDocument
        self.schematicDocument = schematicDocument
        self.profiles = profiles
        self.store = store
        self.inventory = inventory
        identity = DiagnosticIdentity(board: boardDocument, schematic: schematicDocument)
    }

    var step: DiagnosticProfile.Step? { session?.profile.steps.first { $0.id == session?.currentStep } }
    var result: DiagnosticEngine.Result? { session.map(DiagnosticEngine.evaluate) }
    var resumable: [DiagnosticSession] { inventory.sessions.filter { matches($0) } }
    var editable: Bool { session.map(matches) ?? false }

    private func matches(_ session: DiagnosticSession) -> Bool {
        guard let digest = boardDocument.fingerprint, digest == session.identity.board.fingerprint else { return false }
        return session.profile.status == .generic || session.profile.matches(session.identity, board: board)
    }

    func newSession() {
        identity = DiagnosticIdentity(board: boardDocument, schematic: schematicDocument)
        setup = DiagnosticSetup()
        lead = ""
        threshold = ""
        screen = .setup
    }

    func start() {
        let fields = [identity.model, identity.pcb, identity.revision, identity.soc].map(trimmed)
        identity.model = fields[0]
        identity.pcb = fields[1]
        identity.revision = fields[2]
        identity.soc = fields[3]
        if identity.confirmed && (identity.pcb.isEmpty || identity.revision.isEmpty) {
            error = "Enter the printed PCB number and revision or leave identity unconfirmed."
            return
        }
        guard boardDocument.fingerprint != nil else {
            error = "TraceKit could not identify the board file for session recovery. Reopen the board and try again."
            return
        }
        setup.lead = DiagnosticNumber(lead, unit: .ohms)
        setup.beepThreshold = DiagnosticNumber(threshold, unit: .ohms)
        guard (trimmed(lead).isEmpty || setup.lead != nil), (trimmed(threshold).isEmpty || setup.beepThreshold != nil) else {
            error = "Enter a nonnegative value in Ω for the lead baseline and continuity threshold."
            return
        }
        let matches = profiles.filter { $0.matches(identity, board: board) }
        guard let profile = matches.count == 1 ? matches.first : profiles.first(where: { $0.status == .generic }),
              let first = profile.steps.first else {
            error = "The No Power workflow could not be loaded."
            return
        }
        let start = setup.inputSource?.usesUSBMeter == false
            ? profile.steps.first(where: { $0.id == "adapter" }) ?? first
            : first
        let item = DiagnosticSession(identity: identity, setup: setup, profile: profile, currentStep: start.id)
        guard save(item) else { return }
        resume(item)
    }

    func resume(_ item: DiagnosticSession) {
        safety = DiagnosticSafety()
        hazardReviewed = false
        lastFinding = nil
        session = item
        guard editable, let first = step else {
            draft = nil
            screen = .history
            return
        }
        draft = DiagnosticReadingDraft(step: first)
        screen = .step
    }

    func go(to id: String, editing: DiagnosticMeasurement? = nil) {
        guard var session, editable, let step = session.profile.steps.first(where: { $0.id == id }) else { return }
        session.currentStep = id
        guard save(session) else { return }
        let previous = draft?.mode
        let next = DiagnosticReadingDraft(step: step, editing: editing)
        safety.residual = false
        safety.probeConfirmed = false
        if previous != next.mode || editing != nil {
            safety.meterConfirmed = false
        }
        lastFinding = nil
        draft = next
        screen = .step
    }

    func changeMode(to mode: DiagnosticMode) {
        guard var draft else { return }
        draft.mode = mode
        draft.draftProfile = nil
        draft.draftRole = nil
        draft.requiredOperating = step?.operating
        draft.kind = mode == .observation ? .observation : .numeric
        draft.unit = mode.units.first ?? .volts
        draft.text = ""
        draft.current = ""
        draft.beep = .unknown
        safety = DiagnosticSafety(power: safety.power)
        self.draft = draft
    }

    func setPower(_ state: DiagnosticPower) {
        safety = DiagnosticSafety(power: state)
    }

    func changeNet(_ text: String) {
        draft?.net = text
        draft?.point = nil
        draft?.draftProfile = nil
        draft?.draftRole = nil
        draft?.requiredOperating = step?.operating
        safety.residual = false
        safety.probeConfirmed = false
    }

    func setPoint(_ point: DiagnosticPoint) {
        if draft?.point != point {
            draft?.point = point
            safety.residual = false
            safety.probeConfirmed = false
        }
        onShowPoint?(point)
    }

    var matchedDraftProfile: DiagnosticProfile? {
        profiles.first(where: canUseDraft)
    }

    var matchedDraftStep: DiagnosticProfile.Step? {
        guard let draft, let reference = draft.draftProfile, let profile = matchedDraftProfile,
              profile.id + " " + profile.version == reference else { return nil }
        return profile.steps.first { $0.net == draft.net && $0.mode == draft.mode }
    }

    var nextDraftCheck: DiagnosticProfile.Step? {
        guard let profile = matchedDraftProfile, let lastFinding, let session,
              session.active.first(where: { $0.id == lastFinding.measurementIDs.first })?.draftProfile != nil else { return nil }
        return remainingChecks(in: profile).first
    }

    func curatedCandidate(_ point: DiagnosticPoint) -> DiagnosticProfile.Candidate? {
        ((matchedDraftStep ?? step)?.candidates ?? []).first { candidate in
            board.resolve(candidate.pin, aliases: session?.profile.aliases?[candidate.pin.net] ?? []) == point
        }
    }

    func accessibility(_ point: DiagnosticPoint) -> DiagnosticAccess {
        if let override = session?.access.last(where: { $0.pin == point.reference }) { return override.access }
        return curatedCandidate(point)?.access ?? .unknown
    }

    func mark(_ point: DiagnosticPoint, access: DiagnosticAccess) {
        guard var session else { return }
        session.access.removeAll { $0.pin == point.reference }
        session.access.append(.init(pin: point.reference, access: access))
        if save(session), draft?.point == point, access != .accessible && access != .unknown {
            draft?.point = nil
            safety.residual = false
            safety.probeConfirmed = false
            onShowPoint?(nil)
        }
    }

    var candidates: [DiagnosticPoint] {
        guard let draft else { return [] }
        let net = trimmed(draft.net)
        let aliases = session?.profile.aliases?[net] ?? []
        let curated = ((matchedDraftStep ?? step)?.candidates ?? []).compactMap { board.resolve($0.pin, aliases: aliases) }
        let alternatives = board.points(on: net, aliases: aliases)
        return curated.filter { alternatives.contains($0) } + alternatives.filter { !curated.contains($0) }
    }

    func canUseDraft(_ profile: DiagnosticProfile) -> Bool {
        guard editable, let files = profile.checkedFiles, let session, session.identity.confirmed,
              files.board == boardDocument.fingerprint, files.schematic == schematicDocument?.fingerprint else { return false }
        return profile.boards.contains { $0.pcb == session.identity.pcb }
    }

    func remainingChecks(in profile: DiagnosticProfile) -> [DiagnosticProfile.Step] {
        guard canUseDraft(profile), let session else { return [] }
        return profile.steps.filter { check in
            !(session.hazardPending && check.mode.needsPower) &&
                !session.active.contains { reading in
                    reading.net == check.net && reading.mode == check.mode &&
                        (reading.kind == .numeric || reading.kind == .skipped)
                }
        }
    }

    func useDraft(_ check: DiagnosticProfile.Step, profile: DiagnosticProfile) {
        guard canUseDraft(profile), let net = check.net else { return }
        let point = check.candidates?.lazy.compactMap { self.board.resolve($0.pin) }.first {
            self.accessibility($0) == .accessible || self.accessibility($0) == .unknown
        }
        go(to: "manual")
        guard step?.role == .manual else { return }
        changeMode(to: check.mode)
        changeNet(net)
        draft?.point = point
        draft?.schematicPage = check.schematicPage.map(String.init) ?? ""
        draft?.requiredOperating = check.operating
        draft?.draftProfile = profile.id + " " + profile.version
        draft?.draftRole = check.role
    }

    func acknowledgeHazard() {
        guard var session, editable, hazardReviewed else { return }
        session.hazardPending = false
        if save(session) {
            hazardReviewed = false
            safety = DiagnosticSafety()
        }
    }

    func record(skip: Bool = false) {
        guard var session, editable, let draft, let step else { return }
        let hazard = draft.event.hazard
        if !skip && !hazard, let blocker = safety.blocker(mode: draft.mode, hazard: session.hazardPending) {
            error = blocker
            return
        }
        let mode = hazard || (skip && draft.draftProfile == nil) ? DiagnosticMode.observation : draft.mode
        let kind: DiagnosticReading = skip ? .skipped : (hazard ? .observation : draft.kind)
        let value = kind == .numeric ? DiagnosticNumber(draft.text, unit: draft.unit, signed: mode == .dcVoltage) : nil
        let current = mode == .usbC && !trimmed(draft.current).isEmpty ? DiagnosticNumber(draft.current, unit: draft.currentUnit) : nil
        let page = Int(trimmed(draft.schematicPage))
        if kind == .numeric && (value == nil || !mode.units.contains(draft.unit)) ||
            (mode == .usbC && !trimmed(draft.current).isEmpty && current == nil) ||
            (!trimmed(draft.schematicPage).isEmpty && (page ?? 0) < 1) {
            error = "Check the numeric reading, units and optional PDF page number."
            return
        }
        if !skip && mode == .diode && draft.polarity != .blackGround && draft.polarity != .redGround {
            error = "Choose the probe polarity for this diode measurement."
            return
        }
        let net = trimmed(draft.net)
        let point = draft.point.flatMap { board.resolve($0.reference) }
        var reading = DiagnosticMeasurement(stepID: step.id, mode: mode, kind: kind, value: value,
                                            current: current, net: point?.reference.net ?? (net.isEmpty ? nil : net), point: point,
                                            power: safety.power, residualVerified: mode.needsDisconnection && safety.residual,
                                            modeConfirmed: safety.meterConfirmed, polarity: mode == .dcVoltage ? .blackGround : draft.polarity,
                                            operating: draft.operating, beep: draft.beep, expectation: draft.expectation,
                                            signal: draft.signal, circuit: trimmed(draft.circuit), event: skip ? .none : draft.event,
                                            notes: draft.notes, schematicPage: page, supersedes: draft.supersedes)
        reading.requiredOperating = draft.requiredOperating
        reading.draftProfile = draft.draftProfile
        reading.draftRole = draft.draftRole
        let previous = DiagnosticEngine.evaluate(session).findings
        session.record(reading)
        let evaluation = DiagnosticEngine.evaluate(session)
        let finding = evaluation.findings.first { $0.measurementIDs.first == reading.id }
        if finding?.rule == "low-bus" { session.hazardPending = true }
        session.findingsLog.append(.init(revision: reading.id, version: DiagnosticEngine.version,
                                         findings: evaluation.findings.filter { !previous.contains($0) }))
        guard save(session) else { return }
        lastFinding = finding
        if hazard || finding?.rule == "low-bus" { safety = DiagnosticSafety() }
        draftSelectionAfterRecord(step: step)
    }

    func undoLastEntry() {
        guard var session, editable,
              let last = session.revisionLog.last(where: { !session.withdrawn.contains($0.id) }) else { return }
        session.withdrawn.insert(last.id)
        // A history edit never clears a power hold.
        if save(session) {
            lastFinding = nil
            suspend()
        }
    }

    private func draftSelectionAfterRecord(step: DiagnosticProfile.Step) {
        draft = DiagnosticReadingDraft(step: step)
        safety.probeConfirmed = false
        safety.residual = false
    }

    func export() {
        guard let session else { return }
        do { onShare?(try DiagnosticExport.write(session, includeFreeText: includeFreeText)) }
        catch { self.error = "The diagnostic exports could not be written." }
    }

    func suspend() {
        safety = DiagnosticSafety()
        hazardReviewed = false
    }

    private func save(_ item: DiagnosticSession) -> Bool {
        var item = item
        item.modified = Date()
        do {
            try store.save(item)
            inventory.sessions.removeAll { $0.id == item.id }
            inventory.sessions.insert(item, at: 0)
            session = item
            return true
        } catch {
            self.error = "The session could not be saved. The entry is still on screen."
            return false
        }
    }

    private func trimmed(_ text: String) -> String { text.trimmingCharacters(in: .whitespacesAndNewlines) }
}

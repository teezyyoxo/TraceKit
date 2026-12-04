import SwiftUI

struct DiagnosticWorkspaceView: View {
    @ObservedObject var model: DiagnosticWorkspace
    @State private var showCandidates = false
    @State private var filter = ""

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                if model.screen != .home {
                    Button { model.suspend(); model.screen = .home } label: {
                        Label("Sessions", systemImage: "chevron.left").labelStyle(.iconOnly)
                    }
                    .accessibilityLabel("Diagnostic sessions")
                    .frame(minWidth: 44, minHeight: 44)
                }
                Text("Diagnostics").font(.headline).accessibilityAddTraits(.isHeader)
                Spacer()
                Button("Close") { model.suspend(); model.onClose?() }
                    .frame(minHeight: 44)
            }
            .padding(.horizontal)
            Divider()
            content
        }
        .background(Color(uiColor: .systemGroupedBackground))
        .alert("Diagnostics", isPresented: Binding(get: { model.error != nil }, set: { if !$0 { model.error = nil } })) {
            Button("OK", role: .cancel) { model.error = nil }
        } message: { Text(model.error ?? "") }
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.willResignActiveNotification)) { _ in model.suspend() }
    }

    @ViewBuilder private var content: some View {
        switch model.screen {
        case .home: home
        case .setup: setup
        case .step:
            if let step = model.step, let draft = model.draft { measurement(step, draft: draft) }
        case .steps: steps
        case .history: history
        case .findings: findings
        case .drafts: profiles
        }
    }

    private var home: some View {
        Form {
            Section("No Power") {
                Text(model.boardName)
                if let item = model.resumable.first {
                    Button("Resume session") { model.resume(item) }
                    Button("Quick Log") {
                        model.resume(item)
                        model.go(to: "manual")
                    }
                }
                Button("New session") { model.newSession() }
                Button("Draft board profiles") { model.screen = .drafts }
            }
            Section("Session history") {
                if model.inventory.sessions.isEmpty { Text("No sessions yet").foregroundColor(.secondary) }
                ForEach(model.inventory.sessions) { item in
                    Button {
                        model.resume(item)
                        model.screen = .history
                    } label: {
                        VStack(alignment: .leading) {
                            Text(item.identity.pcb.isEmpty ? item.profile.title : item.identity.pcb)
                            Text(item.modified.formatted(date: .abbreviated, time: .shortened))
                                .font(.footnote).foregroundColor(.secondary)
                        }
                    }
                }
                if model.inventory.unreadable > 0 {
                    Text("\(model.inventory.unreadable) unreadable session file(s) preserved for recovery.")
                }
            }
        }
    }

    private var setup: some View {
        Form {
            Section("Board identity") {
                field("Enclosure model", $model.identity.model)
                field("Printed PCB number", $model.identity.pcb)
                field("Printed revision", $model.identity.revision)
                field("SoC configuration", $model.identity.soc)
                Toggle("PCB number and revision confirmed", isOn: $model.identity.confirmed)
                Text("Board file · \(model.boardName)")
                Text("Schematic · \(model.schematicName ?? "None paired")")
                if model.schematicDocument != nil {
                    Toggle("I reviewed this schematic for this board", isOn: $model.identity.schematicReviewed)
                }
                Text("Unverified or unmatched boards use the generic No Power workflow. Empty fields are unknown.")
                    .font(.footnote).foregroundColor(.secondary)
            }
            Section("Bench setup") {
                picker("Power input", selection: Binding(
                    get: { model.setup.inputSource ?? .unknown },
                    set: { model.setup.inputSource = $0 }
                ), values: DiagnosticInputSource.allCases)
                field("Meter model", $model.setup.meter)
                field("Lead baseline (Ω)", $model.lead).keyboardType(.decimalPad)
                field("Continuity threshold (Ω)", $model.threshold).keyboardType(.decimalPad)
                field("Charger", $model.setup.charger)
                field("Cable", $model.setup.cable)
                field("Initial battery state", $model.setup.battery)
                field("Symptoms", $model.setup.symptoms)
                if model.setup.inputSource?.usesUSBMeter != false {
                    field("Initial USB-C reading", $model.setup.usbC)
                }
                field("MagSafe LED", $model.setup.magSafe)
            }
            Button("Start No Power session") { model.start() }
        }
    }

    private func measurement(_ step: DiagnosticProfile.Step, draft: DiagnosticReadingDraft) -> some View {
        let blocker = model.safety.blocker(mode: draft.mode, hazard: model.session?.hazardPending ?? false)
        return Form {
            Section {
                HStack {
                    Button("Checks") { model.screen = .steps; showCandidates = false }
                    Spacer()
                    Button("Quick Log") { model.go(to: "manual"); showCandidates = false }
                    Spacer()
                    Button("History") { model.screen = .history }
                }
                .buttonStyle(.borderless)
                let check = model.matchedDraftStep ?? step
                Text(check.title).font(.title3.bold()).accessibilityAddTraits(.isHeader)
                Text(check.goal)
                Button("Findings and next checks") { model.screen = .findings }
                if model.profiles.contains(where: model.canUseDraft) {
                    Button("Open matched draft reference") { model.screen = .drafts }
                }
                if let finding = model.lastFinding {
                    Text(finding.status.rawValue).font(.subheadline.bold())
                    Text(finding.message)
                    if let profile = model.matchedDraftProfile, let next = model.nextDraftCheck {
                        Button("Next · \(next.title)") { model.useDraft(next, profile: profile); showCandidates = false }
                    } else if let next = model.result?.suggestions.first,
                              let choice = model.session?.profile.steps.first(where: { $0.id == next }) {
                        Button("Next · \(choice.title)") { model.go(to: next); showCandidates = false }
                    }
                }
            }
            if step.role == .manual {
                Section("Meter mode") {
                    Picker("Mode", selection: Binding(get: { model.draft?.mode ?? .observation }, set: model.changeMode)) {
                        ForEach(DiagnosticMode.allCases) { Text($0.title).tag($0) }
                    }
                }
            }
            if model.session?.hazardPending == true {
                Section("Powered tests paused") {
                    Text("Disconnect power safely. Review the hazard or unusually low resistance before reconnecting.")
                    Toggle("I reassessed the circuit and the setup is safe", isOn: $model.hazardReviewed)
                    Button("Clear powered-test pause") { model.acknowledgeHazard() }.disabled(!model.hazardReviewed)
                }
            }
            Section("Bench observation") {
                picker("Event", selection: binding(\.event, fallback: .none), values: DiagnosticEvent.allCases)
                if draft.event.hazard {
                    Text("Stop and disconnect power safely. Record this observation to pause powered testing.")
                    Button("Record and pause powered testing") { model.record() }
                }
            }
            if !draft.event.hazard {
                if draft.mode.needsPower || draft.mode.needsDisconnection || draft.mode == .observation {
                    safetySection(draft, blocker: blocker)
                }
                if draft.mode != .usbC && draft.mode != .observation && step.role != .baseline {
                    pointSection(step, draft: draft)
                }
                if blocker == nil { readingSection(step, draft: draft) }
                Section {
                    Button("Skip check") { model.record(skip: true) }
                }
            }
        }
    }

    private func safetySection(_ draft: DiagnosticReadingDraft, blocker: String?) -> some View {
        Section("Power and meter setup") {
            picker("Power state", selection: Binding(get: { model.safety.power }, set: model.setPower), values: DiagnosticPower.allCases)
            if draft.mode.needsDisconnection {
                Toggle("Charger and battery disconnected", isOn: Binding(get: { model.safety.disconnected }, set: {
                    model.safety.disconnected = $0
                    model.safety.residual = false
                }))
                Toggle("Residual DC voltage absent at this circuit", isOn: $model.safety.residual)
            }
            if draft.mode != .observation {
                Toggle("Meter set to \(draft.mode.title)", isOn: $model.safety.meterConfirmed)
            }
            if draft.mode == .dcVoltage {
                Toggle("Ground and probe access verified", isOn: $model.safety.probeConfirmed)
            }
            if let blocker { Text(blocker).foregroundColor(.secondary) }
        }
    }

    private func pointSection(_ step: DiagnosticProfile.Step, draft: DiagnosticReadingDraft) -> some View {
        Section("Probe point") {
            field("Exact net name", Binding(get: { model.draft?.net ?? "" }, set: { model.changeNet($0); showCandidates = false }))
                .textInputAutocapitalization(.never).autocorrectionDisabled()
                .disabled(step.net != nil && model.session?.profile.status == .validated)
            field("Circuit or regulator ID (optional)", Binding(get: { model.draft?.circuit ?? "" }, set: {
                model.draft?.circuit = $0
                model.safety.residual = false
                model.safety.probeConfirmed = false
            }))
            if let reference = draft.draftProfile {
                Text("File-matched draft · " + reference).font(.footnote)
            }
            if let operating = draft.requiredOperating {
                Text("Required operating state · " + operating.rawValue).font(.footnote)
            }
            if let point = draft.point {
                Text("\(point.label) · \(point.sideLabel) · Access \(model.accessibility(point).rawValue.lowercased())")
                Button("Show point") { model.setPoint(point) }
                Button("Clear highlight") { model.onShowPoint?(nil) }
            }
            DisclosureGroup("Same-net pads", isExpanded: $showCandidates) {
                if showCandidates { candidateRows }
            }
            Button("Search board") { model.onSearchBoard?(draft.net) }
            if model.schematicDocument != nil {
                Button("Open schematic") { model.onSchematic?(draft.net, Int(draft.schematicPage)) }
                if model.session?.identity.schematicReviewed != true { Text("Schematic match unverified.").font(.footnote) }
            }
            let references = (model.session?.profile.references ?? []).filter { $0.net == draft.net && $0.mode == draft.mode }
            if references.isEmpty {
                Text("No verified reference").foregroundColor(.secondary)
            } else {
                ForEach(references) { ref in
                    let span = ref.lower == ref.upper ? "\(ref.lower)" : "\(ref.lower) to \(ref.upper)"
                    Text("\(span) \(ref.unit.rawValue) · \(ref.confidence.rawValue) · \(ref.operating.rawValue)")
                    if let source = model.session?.profile.sources.first(where: { $0.id == ref.source }) {
                        Text(source.title + " · " + source.conditions).font(.footnote)
                    }
                }
            }
        }
    }

    private var candidateRows: some View {
        let candidates = model.candidates
        let matching = filter.isEmpty ? candidates : candidates.filter { $0.label.localizedCaseInsensitiveContains(filter) }
        return Group {
            if candidates.isEmpty {
                Text("No exact pad resolved. Verify the name, search the board or measure a schematic-defined point manually.")
                    .foregroundColor(.secondary)
            } else {
                Text("Parsed connections only. Check physical access before probing.").font(.footnote)
                field("Filter pads by reference", $filter)
                ForEach(0..<2) { side in
                    let sameSide = matching.filter { $0.side == side }
                    if !sameSide.isEmpty {
                        Text(side == 0 ? "Top" : "Bottom").font(.subheadline.bold())
                        ForEach(Array(sameSide.prefix(30))) { point in
                            let access = model.accessibility(point)
                            VStack(alignment: .leading, spacing: 4) {
                                HStack {
                                    Button(point.label) { model.setPoint(point) }
                                        .buttonStyle(.borderless)
                                        .disabled(access != .unknown && access != .accessible)
                                        .accessibilityHint("Show this exact pad on the board")
                                    Spacer()
                                    Menu(access.rawValue) {
                                        ForEach(DiagnosticAccess.allCases) { value in
                                            Button(value.rawValue) { model.mark(point, access: value) }
                                        }
                                    }
                                    .accessibilityLabel("Physical access for \(point.label)")
                                }
                                if let candidate = model.curatedCandidate(point) {
                                    Text(candidate.reason).font(.caption).foregroundColor(.secondary)
                                }
                            }
                        }
                        if sameSide.count > 30 { Text("Filter to see more pads on this side.").font(.footnote) }
                    }
                }
            }
        }
    }

    private func readingSection(_ step: DiagnosticProfile.Step, draft: DiagnosticReadingDraft) -> some View {
        Section("Reading") {
            Text(draft.mode.title).font(.headline)
            if draft.mode == .dcVoltage {
                Text("Black probe to verified GND. Red probe to the verified test point.")
            } else if draft.mode == .diode {
                Text("Record which lead is on ground. Compare readings with matching polarity.")
                picker("Polarity", selection: binding(\.polarity, fallback: .unknown), values: DiagnosticPolarity.allCases)
            } else if draft.mode.needsDisconnection && step.role != .baseline {
                Text(step.role == .fuse ? "Measure across the identified path." : "Use the schematic to verify both probe locations.")
                picker("Probe placement", selection: binding(\.polarity, fallback: .unknown), values: DiagnosticPolarity.allCases)
            }
            if draft.mode != .observation {
                picker("Reading type", selection: binding(\.kind, fallback: .numeric),
                       values: DiagnosticReading.allCases.filter { $0 != .observation && $0 != .skipped })
                if draft.kind == .numeric {
                    HStack {
                        field("Measured value", binding(\.text, fallback: "")).keyboardType(draft.mode == .dcVoltage ? .numbersAndPunctuation : .decimalPad)
                        unitPicker("Unit", selection: binding(\.unit, fallback: .volts), units: draft.mode.units)
                    }
                }
            }
            if draft.mode == .usbC {
                HStack {
                    field("Current (optional)", binding(\.current, fallback: "")).keyboardType(.decimalPad)
                    unitPicker("Current unit", selection: binding(\.currentUnit, fallback: .amps), units: [.amps, .milliamps])
                }
            }
            if draft.mode == .continuity || draft.mode == .resistance {
                picker("Continuity beep", selection: binding(\.beep, fallback: .unknown), values: DiagnosticBeep.allCases)
                if draft.mode == .continuity {
                    Text("Near-baseline readings across an intact path can be expected. A main bus to ground and a processor core need different references. Beep thresholds vary by meter.")
                        .font(.footnote)
                }
            }
            if draft.mode == .dcVoltage {
                picker("Expected state", selection: binding(\.expectation, fallback: .unknown), values: DiagnosticExpectation.allCases)
                if step.role == .enable || step.role == .powerGood {
                    picker("Schematic signal state", selection: binding(\.signal, fallback: .unknown), values: DiagnosticSignal.allCases)
                }
            }
            picker("Operating state", selection: binding(\.operating, fallback: .unknown), values: DiagnosticOperating.allCases)
            if model.schematicDocument != nil {
                field("PDF page (optional)", binding(\.schematicPage, fallback: "")).keyboardType(.numberPad)
            }
            field("Notes (optional)", binding(\.notes, fallback: ""))
            Button(draft.supersedes == nil ? "Record measurement" : "Save correction") { model.record() }
        }
    }

    private var steps: some View {
        Form {
            ForEach(["USB-C input", "Unpowered baseline", "Powered checks", "Observations"], id: \.self) { group in
                Section(group) {
                    ForEach(model.session?.profile.steps.filter { groupFor($0.mode) == group } ?? []) { step in
                        Button {
                            model.go(to: step.id)
                            showCandidates = false
                        } label: {
                            VStack(alignment: .leading) {
                                Text(step.title)
                                let status = model.result?.blocked.contains(step.id) == true ? "Blocked by prerequisite" :
                                    (model.session?.active.contains { $0.stepID == step.id } == true ? "Recorded" : "Not tested")
                                Text(status).font(.footnote).foregroundColor(.secondary)
                            }
                        }
                    }
                }
            }
        }
    }

    private func groupFor(_ mode: DiagnosticMode) -> String {
        if mode == .usbC { return "USB-C input" }
        if mode.needsDisconnection { return "Unpowered baseline" }
        if mode.needsPower { return "Powered checks" }
        return "Observations"
    }

    private var findings: some View {
        let result = model.result
        return Form {
            Section("Findings") {
                if result?.findings.isEmpty != false { Text("No evidence recorded yet.") }
                ForEach(result?.findings.reversed().map { $0 } ?? []) { finding in
                    VStack(alignment: .leading) {
                        Text(finding.status.rawValue).font(.headline)
                        Text(finding.message)
                    }
                }
            }
            Section("Suggested next checks") {
                ForEach(Array((result?.suggestions ?? []).prefix(5)), id: \.self) { id in
                    if let step = model.session?.profile.steps.first(where: { $0.id == id }) {
                        Button(step.title) { model.go(to: id); showCandidates = false }.disabled(!model.editable)
                    }
                }
                if let blocked = result?.blocked, !blocked.isEmpty {
                    Text("\(blocked.count) checks blocked by prerequisite or safety pause.").font(.footnote)
                }
                Button("Full check list") { model.screen = .steps }.disabled(!model.editable)
            }
            ForEach(model.profiles.filter(model.canUseDraft)) { draft in
                let remaining = model.remainingChecks(in: draft)
                if !remaining.isEmpty {
                    Section(draft.title + " · remaining checks") {
                        ForEach(remaining) { check in
                            Button(check.title) { model.useDraft(check, profile: draft) }
                        }
                    }
                }
            }
            Button("View measurement history") { model.screen = .history }
        }
    }

    private var history: some View {
        Form {
            Section(model.session?.profile.title ?? "Session history") {
                if model.editable {
                    Button("Continue checks") { model.screen = model.draft == nil ? .steps : .step }
                    Button("Check list") { model.screen = .steps }
                    Button("Quick Log") { model.go(to: "manual"); showCandidates = false }
                    if model.session?.active.isEmpty == false {
                        Button("Undo last entry") { model.undoLastEntry() }
                    }
                } else {
                    Text("Open the original board file to continue this session.")
                }
                if model.session?.identity.schematic?.fingerprint != model.schematicDocument?.fingerprint {
                    Text("The paired schematic changed or is unavailable. Verify prior bookmarks before using them.")
                }
                Button("Findings") { model.screen = .findings }
                Toggle("Include typed bench details and notes", isOn: $model.includeFreeText)
                Button("Share Markdown and CSV") { model.export() }
            }
            Section("Measurements") {
                if model.session?.revisionLog.isEmpty != false { Text("No evidence recorded yet.") }
                ForEach(model.session?.revisionLog.reversed().map { $0 } ?? []) { reading in
                    let current = model.session?.active.contains { $0.id == reading.id } == true
                    VStack(alignment: .leading, spacing: 5) {
                        Text(reading.net ?? model.session?.profile.steps.first { $0.id == reading.stepID }?.title ?? reading.stepID)
                            .font(.headline)
                        Text("\(reading.value?.label ?? reading.kind.rawValue) · \(reading.mode.title)")
                        Text(reading.timestamp.formatted(date: .abbreviated, time: .shortened))
                            .font(.footnote).foregroundColor(.secondary)
                        if !reading.notes.isEmpty { Text(reading.notes).font(.footnote) }
                        if model.session?.withdrawn.contains(reading.id) == true {
                            Text("Withdrawn").font(.footnote)
                        } else if !current {
                            Text("Superseded").font(.footnote)
                        } else if model.session?.current.contains(where: { $0.id == reading.id }) == false {
                            Text("Prior").font(.footnote)
                        }
                        if model.editable && current {
                            Button("Correct reading") { model.go(to: reading.stepID, editing: reading) }
                        }
                    }
                }
            }
        }
    }

    private var profiles: some View {
        Form {
            let drafts = model.profiles.filter { $0.status == .draft }
            let visible = model.matchedDraftProfile.map { matched in
                [matched] + drafts.filter { $0.id != matched.id }
            } ?? drafts
            ForEach(visible) { profile in
                Section(profile.title) {
                    Text("Informational draft. Exact PCB revisions and references are unverified.")
                    ForEach(profile.notes ?? [], id: \.self) { Text($0) }
                    ForEach(profile.steps) { check in
                        VStack(alignment: .leading, spacing: 5) {
                            Text(check.title).font(.headline)
                            Text(check.goal).font(.footnote)
                            if model.canUseDraft(profile) {
                                Button("Quick Log · " + check.title) { model.useDraft(check, profile: profile) }
                            }
                        }
                    }
                    ForEach(profile.references) { ref in
                        let span = ref.lower == ref.upper ? "\(ref.lower)" : "\(ref.lower)–\(ref.upper)"
                        Text("\(ref.net) · \(span) \(ref.unit.rawValue) · advisory resistance comparison").font(.footnote)
                    }
                    ForEach(profile.sources) { source in
                        Text(source.title + " · " + source.conditions).font(.footnote)
                    }
                }
            }
        }
    }

    private func binding<T>(_ keyPath: WritableKeyPath<DiagnosticReadingDraft, T>, fallback: T) -> Binding<T> {
        Binding(get: { model.draft?[keyPath: keyPath] ?? fallback }, set: { model.draft?[keyPath: keyPath] = $0 })
    }

    private func field(_ title: String, _ value: Binding<String>) -> some View {
        TextField(title, text: value).accessibilityLabel(title)
    }

    private func picker<T: Identifiable & RawRepresentable & Hashable>(_ title: String, selection: Binding<T>, values: [T]) -> some View where T.RawValue == String {
        Picker(title, selection: selection) { ForEach(values) { Text($0.rawValue).tag($0) } }
    }

    private func unitPicker(_ title: String, selection: Binding<DiagnosticUnit>, units: [DiagnosticUnit]) -> some View {
        picker(title, selection: selection, values: units).labelsHidden().accessibilityLabel(title)
    }
}

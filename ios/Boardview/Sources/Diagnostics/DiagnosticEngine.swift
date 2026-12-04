import Foundation

struct DiagnosticSafety {
    var power: DiagnosticPower = .unknown
    var meterConfirmed = false
    var disconnected = false
    var residual = false
    var probeConfirmed = false

    func blocker(mode: DiagnosticMode, hazard: Bool) -> String? {
        if mode.needsPower && hazard {
            return "Stop and disconnect power safely. Review the hazard or unusually low bus reading before resuming powered tests."
        }
        if mode.needsDisconnection && !(power == .disconnected && disconnected && residual && meterConfirmed) {
            return "Disconnect charger and battery. Verify residual DC voltage is absent at this circuit, then confirm the meter mode."
        }
        if mode.needsPower && (!power.powered || !meterConfirmed) {
            return "Confirm the connected power source and the correct meter mode."
        }
        if mode == .dcVoltage && !probeConfirmed {
            return "Confirm verified ground and a safe measurement point using the matching schematic."
        }
        return nil
    }
}

struct DiagnosticFinding: Codable, Equatable, Identifiable {
    enum Status: String, Codable {
        case observed = "Observed", inferred = "Supported inference", hypothesis = "Hypothesis"
        case unresolved = "Unresolved", skipped = "Skipped", notCommanded = "Not commanded"
        case comparable = "Within verified reference"
    }

    let rule: String
    let status: Status
    let measurementIDs: [UUID]
    let message: String
    let next: [String]
    var id: String { measurementIDs.first.map { "\($0.uuidString):\(rule)" } ?? rule }
}

struct DiagnosticFindingBatch: Codable {
    let revision: UUID
    let version: Int
    let findings: [DiagnosticFinding]
}

enum DiagnosticEngine {
    static let version = 1
    private static let baselineMargin = Decimal(sign: .plus, exponent: -1, significand: 1)

    struct Result {
        let findings: [DiagnosticFinding]
        let suggestions: [String]
        let blocked: Set<String>
    }

    static func evaluate(_ session: DiagnosticSession) -> Result {
        let steps = session.profile.steps
        let observations = session.current
        let findings = observations.map { finding($0, in: session, observations: observations) }
        let latest = Dictionary(grouping: observations, by: \.stepID).compactMapValues(\.last)
        let blocked = Set(steps.filter { step in
            (session.hazardPending && step.mode.needsPower) || (step.prerequisites ?? []).contains {
                guard let reading = latest[$0], reading.kind == .numeric, let value = reading.value else { return true }
                return value.normalized <= 0
            }
        }.map(\.id))
        func applies(_ id: String) -> Bool {
            let usbMeter = session.setup.inputSource?.usesUSBMeter ?? true
            if id == "usb" { return usbMeter }
            if id == "adapter" { return !usbMeter }
            return true
        }
        let unfinished = steps.filter { step in
            applies(step.id) && step.role != .manual && !blocked.contains(step.id) && latest[step.id] == nil
        }.map(\.id)
        let branches = findings.reversed().flatMap { finding in
            finding.next.filter { id in
                latest[id] == nil || finding.measurementIDs.first == latest[id]?.id
            }
        }
        var seen = Set<String>()
        let next = (branches + unfinished).filter { id in
            applies(id) && steps.contains { $0.id == id } && !blocked.contains(id) && seen.insert(id).inserted
        }
        return Result(findings: findings, suggestions: next, blocked: blocked)
    }

    private static func finding(_ reading: DiagnosticMeasurement, in session: DiagnosticSession,
                                observations: [DiagnosticMeasurement]) -> DiagnosticFinding {
        let step = session.profile.steps.first { $0.id == reading.stepID }
        let role = reading.draftRole ?? step?.role
        let value = reading.value?.normalized
        let lead = observations.last { $0.stepID == "lead" && $0.kind == .numeric }?.value?.normalized
            ?? session.setup.lead?.normalized
        func make(_ rule: String, _ status: DiagnosticFinding.Status, _ message: String,
                  _ next: [String] = [], with related: [DiagnosticMeasurement] = []) -> DiagnosticFinding {
            DiagnosticFinding(rule: rule, status: status, measurementIDs: [reading.id] + related.map(\.id),
                              message: message, next: next)
        }
        func signal(_ measurement: DiagnosticMeasurement) -> DiagnosticSignal {
            if measurement.signal != .unknown { return measurement.signal }
            guard session.profile.status == .validated, measurement.value?.normalized == 0,
                  let step = session.profile.steps.first(where: { $0.id == measurement.stepID }),
                  let activeLow = step.activeLow else { return .unknown }
            return activeLow ? .asserted : .deasserted
        }

        func related(_ role: DiagnosticProfile.Role) -> DiagnosticMeasurement? {
            guard !reading.circuit.isEmpty else { return nil }
            return observations.last { other in
                other.id != reading.id && other.circuit == reading.circuit &&
                session.profile.steps.first { $0.id == other.stepID }?.role == role
            }
        }

        switch reading.event {
        case .heat, .sag:
            return make("stop-power", .unresolved, "Stop and disconnect power safely. Reassess the source, cable and board before confirming a safe setup.", ["usb"])
        case .reviveFailed:
            return make("revive-failed", .unresolved, "DFU communication was observed and revive failed. Capture the error and logs. Verify Apple’s procedure and review rail and current stability.", ["usb", "bus", "aon"])
        case .dfuDetected:
            return make("dfu-detected", .observed, "DFU communication was observed. Boot and revive remain unverified.")
        case .noDamage:
            return make("no-visible-damage", .observed, "No visible damage was observed. The electrical condition remains unknown.")
        case .unclearOL:
            return make("unclear-over-range", .unresolved, "Clarify the meter mode and polarity of the earlier OL reading before comparing it.", ["manual"])
        case .none: break
        }
        switch reading.kind {
        case .skipped: return make("skipped", .skipped, "Measurement skipped. Its condition remains unknown.")
        case .unstable:
            return make("cycling", .hypothesis, "Cycling may reflect repeated startup or protection. Record timing. A DMM may average pulses.")
        case .overRange:
            return make("over-range", .unresolved, reading.mode == .diode
                ? "Diode over-range applies to the selected mode and polarity. Powered voltage remains untested."
                : "The meter indicated over-range. Recheck mode, range, contact and polarity before drawing a conclusion.")
        case .noReading, .noContact:
            return make("missing", .unresolved, "No usable reading. Verify the circuit, probe contact and meter mode.", [reading.stepID])
        case .numeric, .observation: break
        }

        if reading.mode == .usbC, let value {
            let current = reading.current?.normalized
            if value == 0 && current == 0 {
                return make("no-input", .observed, "No usable input observed. Verify the source, cable, meter, port and attach state.", ["usb", "input"])
            }
            if value > 5.5 {
                return make("higher-input", .observed, "An elevated input voltage was observed. Record contract details if the meter shows them. Downstream rails and boot still require checks.", ["lead", "bus", "aon"])
            }
            if (4.75...5.5).contains(value), let current, (1...3).contains(current) {
                let watts = NSDecimalNumber(decimal: value * current).stringValue
                return make("five-volt-load", .observed, "About \(watts) W at this reading. Confirm battery state, stability, heat and the major supplies.", ["lead", "bus-resistance", "bus", "aon"])
            }
            if (0..<4.75).contains(value) {
                return make("low-input", .unresolved, "Input is below nominal USB-C attach voltage. Compare the source, cable, meter and port. Record sag if observed.", ["usb", "input"])
            }
        }

        if reading.mode == .continuity || reading.mode == .resistance {
            if reading.beep == .brief {
                return make("brief-beep", .hypothesis, "A brief beep or rising resistance can reflect capacitor charging. Record the stabilized reading.", [reading.stepID])
            }
            if role == .core {
                return make("core", .unresolved, "Low resistance or a beep can be normal on a core rail. Compare with the same board, meter mode and conditions.")
            }
            if let value, let lead, value <= lead + baselineMargin {
                if role == .fuse {
                    return make("low-fuse-path", .inferred, "This supports continuity through an available path. Parallel paths may mask an open fuse.", ["fuse-source", "fuse-load"])
                }
                if role == .bus || role == .load {
                    return make(role == .bus ? "low-bus" : "low-load", .hypothesis,
                                "The rail reads near the lead baseline. Verify the point, settled reading and a comparable board before deciding whether this is an abnormal load.",
                                [reading.stepID])
                }
            }
        }

        if reading.mode == .dcVoltage, let value {
            if value < 0 {
                return make("signed-voltage", .unresolved, "Negative voltage recorded. Confirm probe polarity and the ground reference.", [reading.stepID])
            }
            if role == .fuseLoad, value == 0,
               let source = related(.fuseSource), source.power == reading.power, source.operating == reading.operating,
               (source.value?.normalized ?? 0) > 0 {
                return make("fuse-interrupt", .hypothesis, "Voltage at the source and none at the load suggests an interrupted path. Verify the two points, loading and schematic.", ["fuse"], with: [source])
            }
            if role == .powerGood && signal(reading) == .deasserted,
               let output = related(.output), (output.value?.normalized ?? 0) > 0,
               output.power == reading.power, output.operating == reading.operating {
                return make("unexpected-pgood", .unresolved, "Output voltage was observed and power-good was deasserted. Verify polarity, pull-up and timing.", ["pgood"], with: [output])
            }
            let requiredOperating = reading.requiredOperating ?? step?.operating
            if value == 0 && (requiredOperating != nil || role == .output || role == .rail) {
                if reading.expectation == .inactive {
                    return make("not-commanded", .notCommanded, "The rail was not commanded in this measurement.")
                }
                guard reading.expectation == .active,
                      requiredOperating == nil || requiredOperating == reading.operating else {
                    return make("activation-unknown", .unresolved, "The rail measured 0 V. Confirm the required operating state before classifying it.", [reading.stepID])
                }
                if role == .output {
                    let input = related(.vin).flatMap { $0.power == reading.power && $0.operating == reading.operating ? $0 : nil }
                    let enable = related(.enable).flatMap { $0.power == reading.power && $0.operating == reading.operating ? $0 : nil }
                    if let input, input.value?.normalized == 0 {
                        return make("missing-vin", .inferred, "Output was absent while commanded and input measured 0 V. Trace the input supply upstream.", ["bus", "vin"], with: [input])
                    }
                    if let input, (input.value?.normalized ?? 0) > 0, let enable {
                        if signal(enable) == .deasserted {
                            return make("inactive-enable", .inferred, "Input voltage was observed and enable was deasserted. Trace the enable dependency.", ["enable"], with: [input, enable])
                        }
                        if signal(enable) == .asserted, let load = related(.load), let ohms = load.value?.normalized {
                            if let lead, ohms <= lead + baselineMargin {
                                return make("load-hypothesis", .hypothesis, "Input and enable were observed, with load resistance near the lead baseline. Verify the load and the reference conditions.", ["load"], with: [input, enable, load])
                            }
                            if comparison(load, session: session)?.status == .comparable {
                                return make("regulator-conditions", .unresolved, "Input and enable were observed and load resistance was within a verified range. Investigate bias, feedback, protection and timing.", ["pgood", "output"], with: [input, enable, load])
                            }
                        }
                    }
                    return make("output-missing", .unresolved, "Expected output measured 0 V. Check VIN and enable for the same regulator, then compare the unpowered load.", ["vin", "enable", "load"])
                }
                return make("rail-missing", .unresolved, "The commanded rail measured 0 V. Confirm its prerequisites before checking regulator input, enable and output.", ["output", "vin"])
            }
            if value == 0 {
                return make("zero-voltage", .observed, "Recorded 0 V at this point under the selected conditions. Verify the upstream supply and required state.", ["input", "bus"])
            }
        }

        if let reference = comparison(reading, session: session) { return reference }
        if reading.mode == .continuity {
            let threshold = session.setup.beepThreshold?.normalized
            let guidance: String
            if let value, let threshold {
                guidance = value <= threshold ? "The reading is within the entered beep threshold." : "The reading exceeds the entered beep threshold."
            } else {
                guidance = threshold == nil ? "Meter threshold is unknown." : "No resistance value is available for threshold comparison."
            }
            return make("continuity", .unresolved, "\(guidance) A beep alone cannot establish a short or the condition of the intended path.")
        }
        if reading.mode == .resistance, let value, value > 0 {
            return make("resistance", .observed, "Resistance recorded. Compare only to a board-specific reference under the same conditions.")
        }
        if let value {
            return make("recorded", .observed, value == 0 ? "Numeric zero recorded in the selected meter mode." : "Reading recorded. A verified reference is unavailable for these conditions.")
        }
        return make("observation", .observed, "Observation recorded.")
    }

    private static func comparison(_ reading: DiagnosticMeasurement, session: DiagnosticSession) -> DiagnosticFinding? {
        guard let value = reading.value?.normalized, let net = reading.net else { return nil }
        let references = session.profile.references.filter { ref in
            ref.net == net && ref.mode == reading.mode &&
            (ref.board == nil || ref.board == session.identity.pcb) &&
            (ref.revision == nil || ref.revision == session.identity.revision)
        }
        let matched = references.filter {
            $0.confidence == .verified && session.profile.status == .validated && session.identity.confirmed &&
            $0.polarity == reading.polarity && $0.operating == reading.operating && $0.power == reading.power
        }
        if matched.count == 1, let ref = matched.first {
            let within = (ref.lower * ref.unit.factor...ref.upper * ref.unit.factor).contains(value)
            return DiagnosticFinding(rule: "verified-reference", status: within ? .comparable : .unresolved,
                                     measurementIDs: [reading.id],
                                     message: within ? "Within the matched reference range." : "Outside the matched reference range. Recheck setup and circuit conditions.",
                                     next: [])
        }
        guard !references.isEmpty else { return nil }
        return DiagnosticFinding(rule: "advisory-reference", status: .unresolved, measurementIDs: [reading.id],
                                 message: "Reference data is advisory for this reading. Review the board, polarity and operating conditions before comparing.", next: [])
    }
}

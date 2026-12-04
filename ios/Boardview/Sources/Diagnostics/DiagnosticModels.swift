import Foundation

enum DiagnosticMode: String, Codable, CaseIterable, Identifiable {
    case usbC, dcVoltage, resistance, diode, continuity, observation
    var id: Self { self }
    var title: String {
        switch self {
        case .usbC: return "External USB-C meter"
        case .dcVoltage: return "DC voltage"
        case .resistance: return "Resistance"
        case .diode: return "Diode mode"
        case .continuity: return "Continuity"
        case .observation: return "Observation"
        }
    }

    var units: [DiagnosticUnit] {
        switch self {
        case .usbC, .dcVoltage, .diode: return [.volts, .millivolts]
        case .resistance, .continuity: return [.ohms, .kilohms, .megohms]
        case .observation: return []
        }
    }

    var needsDisconnection: Bool { self == .resistance || self == .diode || self == .continuity }
    var needsPower: Bool { self == .usbC || self == .dcVoltage }
}

enum DiagnosticUnit: String, Codable, CaseIterable, Identifiable {
    case volts = "V", millivolts = "mV", ohms = "Ω", kilohms = "kΩ", megohms = "MΩ", amps = "A", milliamps = "mA"
    var id: Self { self }

    var factor: Decimal {
        switch self {
        case .millivolts, .milliamps: return Decimal(sign: .plus, exponent: -3, significand: 1)
        case .kilohms: return 1_000
        case .megohms: return 1_000_000
        default: return 1
        }
    }
    var base: Self {
        switch self {
        case .millivolts: return .volts
        case .milliamps: return .amps
        case .kilohms, .megohms: return .ohms
        default: return self
        }
    }
}

struct DiagnosticNumber: Codable, Equatable {
    let raw: Decimal
    let unit: DiagnosticUnit
    let text: String
    var normalized: Decimal { raw * unit.factor }

    init?(_ text: String, unit: DiagnosticUnit, locale: Locale = .current, signed: Bool = false) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let separator = NSRegularExpression.escapedPattern(for: locale.decimalSeparator ?? ".")
        let pattern = "^[+-]?(?:[0-9]+(?:\(separator)[0-9]*)?|\(separator)[0-9]+)$"
        guard trimmed.count <= 32, trimmed.range(of: pattern, options: .regularExpression) != nil,
              let value = Decimal(string: trimmed, locale: locale), signed || value >= 0 else { return nil }
        self.raw = value
        self.unit = unit
        self.text = trimmed
    }

    var label: String { "\(text) \(unit.rawValue)" }
}

enum DiagnosticReading: String, Codable, CaseIterable, Identifiable {
    case numeric = "Numeric", overRange = "OL / over-range", unstable = "Unstable / cycling"
    case noContact = "No contact", noReading = "No reading", skipped = "Skipped", observation = "Observation"
    var id: Self { self }
}

enum DiagnosticPower: String, Codable, CaseIterable, Identifiable {
    case unknown = "Unknown", disconnected = "Charger and battery disconnected"
    case charger = "Charger only", battery = "Battery only", both = "Charger and battery"
    var id: Self { self }
    var powered: Bool { self == .charger || self == .battery || self == .both }
}

enum DiagnosticOperating: String, Codable, CaseIterable, Identifiable {
    case unknown = "Unknown", standby = "Standby", awakeCommanded = "Wake commanded", dfu = "DFU"
    var id: Self { self }
}

enum DiagnosticPolarity: String, Codable, CaseIterable, Identifiable {
    case unknown = "Unknown", blackGround = "Black to GND", redGround = "Red to GND", acrossPath = "Across intended path"
    var id: Self { self }
}

enum DiagnosticExpectation: String, Codable, CaseIterable, Identifiable {
    case unknown = "Unknown", active = "Expected active", inactive = "Not commanded"
    var id: Self { self }
}

enum DiagnosticSignal: String, Codable, CaseIterable, Identifiable {
    case unknown = "Unknown", asserted = "Asserted", deasserted = "Deasserted"
    var id: Self { self }
}

enum DiagnosticBeep: String, Codable, CaseIterable, Identifiable {
    case unknown = "Unknown", sustained = "Continuous", brief = "Brief", silent = "None"
    var id: Self { self }
}

enum DiagnosticEvent: String, Codable, CaseIterable, Identifiable {
    case none = "No additional observation", sag = "Voltage sag", heat = "Abnormal heat, odor or smoke"
    case unclearOL = "Earlier OL, meter mode unknown"
    case noDamage = "No visible damage", dfuDetected = "DFU detected", reviveFailed = "DFU detected, revive failed"
    var id: Self { self }
    var hazard: Bool { self == .sag || self == .heat }
}

enum DiagnosticAccess: String, Codable, CaseIterable, Identifiable {
    case unknown = "Unknown", accessible = "Accessible", covered = "Covered", tiny = "Too small", inaccessible = "Inaccessible", unsafe = "Unsafe"
    var id: Self { self }
}

struct DiagnosticDocument: Codable, Equatable {
    var libraryID: UUID?
    var fingerprint: String?
}

struct DiagnosticIdentity: Codable {
    var model = ""
    var pcb = ""
    var revision = ""
    var soc = ""
    var confirmed = false
    var schematicReviewed = false
    var board: DiagnosticDocument
    var schematic: DiagnosticDocument?
}

enum DiagnosticInputSource: String, Codable, CaseIterable, Identifiable {
    case unknown = "Unknown", usbC = "USB-C", magSafe = "MagSafe", battery = "Battery only"
    var id: Self { self }
    var usesUSBMeter: Bool { self == .unknown || self == .usbC }
}

struct DiagnosticSetup: Codable {
    var inputSource: DiagnosticInputSource?
    var meter = ""
    var lead: DiagnosticNumber?
    var beepThreshold: DiagnosticNumber?
    var charger = ""
    var cable = ""
    var battery = ""
    var symptoms = ""
    var usbC = ""
    var magSafe = ""
}

struct DiagnosticPin: Codable, Hashable {
    let reference: String
    let pin: String
    let net: String
}

struct DiagnosticPoint: Codable, Hashable, Identifiable {
    let reference: DiagnosticPin
    let netID: Int
    let side: Int
    let x: Double
    let y: Double

    var id: DiagnosticPin { reference }
    var label: String { "\(reference.reference).\(reference.pin)" }
    var sideLabel: String { side == 0 ? "Top" : "Bottom" }
}

struct DiagnosticMeasurement: Codable, Identifiable {
    var id = UUID()
    var timestamp = Date()
    var stepID: String
    var mode: DiagnosticMode
    var kind: DiagnosticReading
    var value: DiagnosticNumber?
    var current: DiagnosticNumber?
    var net: String?
    var point: DiagnosticPoint?
    var power: DiagnosticPower
    var residualVerified: Bool
    var modeConfirmed: Bool
    var polarity: DiagnosticPolarity
    var operating: DiagnosticOperating
    var beep: DiagnosticBeep
    var expectation: DiagnosticExpectation
    var signal: DiagnosticSignal
    var circuit: String
    var event: DiagnosticEvent
    var notes: String
    var schematicPage: Int?
    var supersedes: UUID?
    var requiredOperating: DiagnosticOperating? = nil
    var draftProfile: String? = nil
    var draftRole: DiagnosticProfile.Role? = nil

    struct Context: Hashable {
        let step: String
        let net: String?
        let pin: DiagnosticPin?
        let mode: DiagnosticMode
        let power: DiagnosticPower
        let polarity: DiagnosticPolarity
        let operating: DiagnosticOperating
        let circuit: String
    }

    var context: Context {
        Context(step: stepID, net: net, pin: point?.reference, mode: mode, power: power,
                polarity: polarity, operating: operating, circuit: circuit)
    }
}

struct DiagnosticSession: Codable, Identifiable {
    static let schemaVersion = 1
    var schema = Self.schemaVersion
    var id = UUID()
    var created = Date()
    var modified = Date()
    var identity: DiagnosticIdentity
    var setup: DiagnosticSetup
    var profile: DiagnosticProfile
    var revisionLog: [DiagnosticMeasurement] = []
    var currentStep = "usb"
    var access: [AccessOverride] = []
    var hazardPending = false
    var withdrawn: Set<UUID> = []
    var findingsLog: [DiagnosticFindingBatch] = []

    struct AccessOverride: Codable {
        var pin: DiagnosticPin
        var access: DiagnosticAccess
    }

    var active: [DiagnosticMeasurement] {
        let retained = revisionLog.filter { !withdrawn.contains($0.id) }
        let superseded = Set(retained.compactMap(\.supersedes))
        return retained.filter { !superseded.contains($0.id) }
    }

    var current: [DiagnosticMeasurement] {
        var contexts = Set<DiagnosticMeasurement.Context>()
        return active.reversed().filter { contexts.insert($0.context).inserted }.reversed()
    }

    mutating func record(_ reading: DiagnosticMeasurement) {
        revisionLog.append(reading)
        if reading.event.hazard { hazardPending = true }
    }
}

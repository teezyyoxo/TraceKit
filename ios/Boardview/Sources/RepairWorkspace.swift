import CoreGraphics
import Foundation

/// Camera center in board coordinates, independent of the current view size.
struct BoardViewport: Codable, Equatable {
    let x: Double
    let y: Double
    let scale: Double
    let rotation: Double
    let side: Int
    let bothSides: Bool
    let dualRotated: Bool
    let mirrored: Bool

    init?(message: [String: Any]) {
        guard let x = message["x"] as? Double, let y = message["y"] as? Double,
              let scale = message["scale"] as? Double, let rotation = message["rotation"] as? Double,
              [x, y, scale, rotation].allSatisfy(\.isFinite), scale > 0,
              let side = message["side"] as? Int, side == 0 || side == 1,
              let bothSides = message["bothSides"] as? Bool,
              let dualRotated = message["dualRotated"] as? Bool,
              let mirrored = message["mirrored"] as? Bool else { return nil }
        self.x = x
        self.y = y
        self.scale = scale
        self.rotation = rotation
        self.side = side
        self.bothSides = bothSides
        self.dualRotated = dualRotated
        self.mirrored = mirrored
    }
}

struct SchematicLocation: Codable, Equatable {
    let documentID: UUID
    let pageIndex: Int
    let bounds: CGRect?
}

struct SchematicViewport: Codable, Equatable {
    let location: SchematicLocation
    let zoom: Double
}

struct CrossReference: Codable, Equatable {
    let identifier: BoardIdentifier
    let component: String?
    let pin: String?
    let location: SchematicLocation

    var label: String {
        if let component, let pin { return "\(component).\(pin) · \(identifier.value)" }
        return identifier.description
    }
}

struct RepairWorkspaceState: Codable, Equatable {
    var board: BoardViewport?
    var schematic: SchematicViewport?
    var visibleSchematicID: UUID?
    var splitFraction: Double?
    var references: [CrossReference] = []

    mutating func remember(_ reference: CrossReference) {
        references.removeAll { $0 == reference }
        references.insert(reference, at: 0)
        if references.count > 20 { references.removeLast(references.count - 20) }
    }

    mutating func keepSchematic(_ id: UUID?) {
        if schematic?.location.documentID != id { schematic = nil }
        if visibleSchematicID != id { visibleSchematicID = nil }
        references.removeAll { $0.location.documentID != id }
    }

    var preferredSplitFraction: Double {
        guard let splitFraction, splitFraction.isFinite else { return 0.42 }
        return min(0.60, max(0.32, splitFraction))
    }
}

import Foundation
import PDFKit

struct LibraryItem: Codable, Identifiable {
    enum Kind: String, Codable {
        case board, boardFolder, schematic, emptyGroup
        var isBoard: Bool { self != .schematic }
        var hasBoard: Bool { self == .board || self == .boardFolder }
    }

    let version: Int
    let id: UUID
    var name: String
    var assetName: String
    var kind: Kind
    let importedAt: Date
    var schematicID: UUID?
    var notes: [LibraryNote]
    var groupName: String? = nil
    var schematicAliases: [SchematicAlias]? = nil
    var boardFingerprint: String? = nil

    var boardGroupName: String {
        groupName ?? (kind == .board ? (name as NSString).deletingPathExtension : name)
    }
}

struct BoardIdentifier: Codable, Hashable {
    enum Kind: String, Codable { case component, net }
    let kind: Kind
    let value: String

    var description: String { "\(kind == .component ? "Component" : "Net") \(value)" }
}

struct SchematicAlias: Codable, Hashable {
    let identifier: BoardIdentifier
    let text: String
}

struct BoardReferenceIndex {
    let components: Set<String>
    let nets: Set<String>
    private let normalized: [String: [BoardIdentifier]]

    init(components: Set<String>, nets: Set<String>) {
        self.components = components
        self.nets = nets
        let identifiers = components.map { BoardIdentifier(kind: .component, value: $0) }
            + nets.map { BoardIdentifier(kind: .net, value: $0) }
        normalized = Dictionary(grouping: identifiers) { SchematicText.lookupKey($0.value) }
    }

    func contains(_ identifier: BoardIdentifier) -> Bool {
        (identifier.kind == .component ? components : nets).contains(identifier.value)
    }

    func matches(_ text: String, aliases: [SchematicAlias]) -> [BoardIdentifier] {
        let linked = Set(aliases.filter { $0.text == text }.map(\.identifier).filter(contains))
        if !linked.isEmpty { return linked.sorted { $0.description < $1.description } }
        let exact = [BoardIdentifier(kind: .component, value: text), BoardIdentifier(kind: .net, value: text)]
            .filter(contains)
        if !exact.isEmpty { return exact }
        let key = SchematicText.lookupKey(text)
        let alternatives = aliases.filter { SchematicText.lookupKey($0.text) == key }.map(\.identifier).filter(contains)
        return Set((normalized[key] ?? []) + alternatives).sorted { $0.description < $1.description }
    }
}

struct LibraryNote: Codable, Identifiable {
    struct Target: Codable {
        var reference: String?
        var pin: String?
        var net: String?
        var page: Int?
        /// Center of the marker in PDF page coordinates.
        var point: CGPoint?

        var label: String {
            if let page { return "Page \(page + 1)" }
            if let reference, let pin { return "\(reference) · Pin \(pin)" }
            return reference ?? net ?? "Board"
        }
    }

    let id: UUID
    let target: Target
    var text: String
    let createdAt: Date
}

final class LibraryStore {
    static let shared = LibraryStore(root: FileManager.default.urls(
        for: .applicationSupportDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("TraceKit/Library", isDirectory: true))

    enum StoreError: LocalizedError {
        case unavailable, invalidPDF, lockedPDF, unreadableLibrary, emptyGroupName

        var errorDescription: String? {
            switch self {
            case .unavailable: return "This library item is no longer available."
            case .invalidPDF: return "The selected file could not be opened as a PDF."
            case .lockedPDF: return "Unlock the PDF before importing it into TraceKit."
            case .unreadableLibrary: return "TraceKit could not read the library entry."
            case .emptyGroupName: return "Enter a name for the board group."
            }
        }
    }

    private let root: URL
    private let files = FileManager.default
    private let queue = DispatchQueue(label: "TraceKit.library", qos: .userInitiated)

    init(root: URL) { self.root = root }

    /// File operations are serialized so edits always use the latest manifest.
    func perform<T>(_ work: @escaping (LibraryStore) throws -> T,
                    completion: @escaping (Result<T, Error>) -> Void) {
        queue.async {
            let result = Result { try work(self) }
            DispatchQueue.main.async { completion(result) }
        }
    }

    func list() throws -> [LibraryItem] {
        guard files.fileExists(atPath: root.path) else { return [] }
        let directories = try files.contentsOfDirectory(at: root, includingPropertiesForKeys: nil)
        // A process exit can leave a staged copy before its atomic rename.
        for entry in directories where entry.lastPathComponent.hasPrefix(".import-") {
            try? files.removeItem(at: entry)
        }
        return try directories
            .compactMap { directory in try UUID(uuidString: directory.lastPathComponent).map(item) }
            .sorted { $0.importedAt > $1.importedAt }
    }

    func item(_ id: UUID) throws -> LibraryItem {
        let url = directory(id).appendingPathComponent("entry.json")
        guard files.fileExists(atPath: url.path) else { throw StoreError.unavailable }
        let item = try JSONDecoder().decode(LibraryItem.self, from: Data(contentsOf: url))
        guard item.id == id, item.version == 1,
              RecentStore.safeFileName(item.assetName) == item.assetName else {
            throw StoreError.unreadableLibrary
        }
        return item
    }

    func asset(_ item: LibraryItem) throws -> URL {
        guard item.kind != .emptyGroup else { throw StoreError.unavailable }
        let url = directory(item.id).appendingPathComponent("asset", isDirectory: true)
            .appendingPathComponent(item.assetName, isDirectory: item.kind == .boardFolder)
        guard files.fileExists(atPath: url.path) else { throw StoreError.unavailable }
        return url
    }

    /// Look for the staged board's exact contents, including older library
    /// entries saved before the manifest contained a fingerprint.
    func matchingBoard(for file: URL) throws -> LibraryItem? {
        guard files.fileExists(atPath: root.path) else { return nil }
        let kind: LibraryItem.Kind = file.hasDirectoryPath ? .boardFolder : .board
        let entries = try files.contentsOfDirectory(at: root, includingPropertiesForKeys: nil,
                                                   options: .skipsHiddenFiles)
            .compactMap { directory -> LibraryItem? in
                guard let id = UUID(uuidString: directory.lastPathComponent) else { return nil }
                return try? item(id)
            }
            .filter { $0.kind == kind }
            .sorted {
                // Earlier duplicate imports can contain the schematic pairing.
                if ($0.schematicID != nil) != ($1.schematicID != nil) { return $0.schematicID != nil }
                if $0.importedAt != $1.importedAt { return $0.importedAt < $1.importedAt }
                return $0.id.uuidString < $1.id.uuidString
            }
        guard !entries.isEmpty else { return nil }

        let fingerprint = try DocumentFingerprint.compute(of: file)
        let fileSize = kind == .board ? try file.resourceValues(forKeys: [.fileSizeKey]).fileSize : nil
        for var entry in entries {
            guard let saved = try? asset(entry) else { continue }
            if let cached = entry.boardFingerprint {
                if cached == fingerprint { return entry }
                continue
            }
            if let fileSize, (try? saved.resourceValues(forKeys: [.fileSizeKey]).fileSize) != fileSize { continue }
            guard let savedFingerprint = try? DocumentFingerprint.compute(of: saved) else { continue }
            entry.boardFingerprint = savedFingerprint
            try? write(entry, in: directory(entry.id))
            if savedFingerprint == fingerprint { return entry }
        }
        return nil
    }

    func add(name: String, kind: LibraryItem.Kind, id: UUID = UUID(),
             copy: (URL) throws -> Void) throws -> LibraryItem {
        var libraryURL = root
        try files.createDirectory(at: libraryURL, withIntermediateDirectories: true)
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try libraryURL.setResourceValues(values)

        let staged = root.appendingPathComponent(".import-\(id.uuidString)", isDirectory: true)
        defer { try? files.removeItem(at: staged) }
        let assets = staged.appendingPathComponent("asset", isDirectory: true)
        try files.createDirectory(at: staged, withIntermediateDirectories: true)
        let assetName = RecentStore.safeFileName(name)
        let destination = assets.appendingPathComponent(assetName, isDirectory: kind == .boardFolder)
        if kind != .emptyGroup {
            try files.createDirectory(at: assets, withIntermediateDirectories: false)
            try copy(destination)
        }

        if kind == .schematic {
            guard let pdf = PDFDocument(url: destination) else { throw StoreError.invalidPDF }
            guard !pdf.isLocked else { throw StoreError.lockedPDF }
            guard pdf.pageCount > 0 else { throw StoreError.invalidPDF }
        }

        var item = LibraryItem(version: 1, id: id, name: name, assetName: assetName, kind: kind,
                               importedAt: Date(), schematicID: nil, notes: [])
        if kind.hasBoard { item.boardFingerprint = try? DocumentFingerprint.compute(of: destination) }
        try write(item, in: staged)
        try files.moveItem(at: staged, to: directory(id))
        return item
    }

    func seedPracticeGroupIfNeeded() throws {
        let marker = root.appendingPathComponent(".practice-seeded")
        guard !files.fileExists(atPath: marker.path) else { return }
        _ = try practiceGroup()
        try Data().write(to: marker, options: .atomic)
    }

    func practiceGroup() throws -> LibraryItem {
        guard let assets = Bundle.main.resourceURL?.appendingPathComponent("practice", isDirectory: true) else {
            throw StoreError.unavailable
        }
        let boardName = "LED Practice Board.brd"
        let schematicName = "LED Practice Schematic.pdf"
        let boardID = UUID(uuid: (0xAC, 0x48, 0x32, 0xBA, 0xE9, 0x27, 0x4C, 0x3F,
                                  0x9C, 0xE4, 0xD1, 0x93, 0x82, 0x89, 0xD7, 0x3D))
        let schematicID = UUID(uuid: (0xB2, 0xB7, 0x3D, 0x7C, 0xDA, 0x6E, 0x44, 0x44,
                                      0xB1, 0x6C, 0xA0, 0x5B, 0x99, 0x0B, 0x98, 0x5E))
        if !files.fileExists(atPath: directory(schematicID).path) {
            _ = try add(name: schematicName, kind: .schematic, id: schematicID) {
                try files.copyItem(at: assets.appendingPathComponent(schematicName), to: $0)
            }
        }
        if !files.fileExists(atPath: directory(boardID).path) {
            _ = try add(name: boardName, kind: .board, id: boardID) {
                try files.copyItem(at: assets.appendingPathComponent(boardName), to: $0)
            }
        }
        let board = try item(boardID)
        if board.schematicID == nil {
            try pair(board: boardID, with: schematicID)
            return try item(boardID)
        }
        return board
    }

    func createBoardGroup(name: String) throws -> LibraryItem {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { throw StoreError.emptyGroupName }
        return try add(name: trimmed, kind: .emptyGroup) { _ in }
    }

    func attachBoard(to id: UUID, name: String, kind: LibraryItem.Kind,
                     copy: (URL) throws -> Void) throws -> LibraryItem {
        var group = try item(id)
        guard group.kind == .emptyGroup, kind.hasBoard else { throw StoreError.unavailable }
        let staged = root.appendingPathComponent(".import-\(UUID().uuidString)", isDirectory: true)
        try files.createDirectory(at: staged, withIntermediateDirectories: false)
        defer { try? files.removeItem(at: staged) }
        let safeName = RecentStore.safeFileName(name)
        let destination = staged.appendingPathComponent(safeName, isDirectory: kind == .boardFolder)
        try copy(destination)
        let fingerprint = try? DocumentFingerprint.compute(of: destination)

        let groupDirectory = directory(id)
        let assets = groupDirectory.appendingPathComponent("asset", isDirectory: true)
        // An interrupted attachment may have placed the asset but not committed its manifest.
        if files.fileExists(atPath: assets.path) { try files.removeItem(at: assets) }
        try files.moveItem(at: staged, to: assets)
        group.groupName = group.boardGroupName
        group.name = name
        group.assetName = safeName
        group.kind = kind
        group.boardFingerprint = fingerprint
        do {
            try write(group, in: groupDirectory)
        } catch {
            try? files.removeItem(at: assets)
            throw error
        }
        return group
    }

    func pair(board id: UUID, with schematicID: UUID?) throws {
        var board = try item(id)
        guard board.kind.isBoard else { throw StoreError.unavailable }
        if let schematicID, try item(schematicID).kind != .schematic {
            throw StoreError.unavailable
        }
        if board.schematicID != schematicID {
            board.schematicID = schematicID
            board.schematicAliases = nil
        }
        try write(board, in: directory(id))
    }

    func renameBoardGroup(_ id: UUID, to name: String) throws {
        var board = try item(id)
        guard board.kind.isBoard else { throw StoreError.unavailable }
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { throw StoreError.emptyGroupName }
        board.groupName = trimmed
        try write(board, in: directory(id))
    }

    func setAlias(_ alias: SchematicAlias, on boardID: UUID, schematicID: UUID,
                  removing: Bool = false) throws -> LibraryItem {
        var board = try item(boardID)
        guard board.schematicID == schematicID, try item(schematicID).kind == .schematic else {
            throw StoreError.unavailable
        }
        var aliases = board.schematicAliases ?? []
        aliases.removeAll { $0 == alias }
        if !removing { aliases.append(alias) }
        board.schematicAliases = aliases
        try write(board, in: directory(boardID))
        return board
    }

    func saveNote(_ note: LibraryNote, in id: UUID) throws -> LibraryItem {
        var entry = try item(id)
        if let index = entry.notes.firstIndex(where: { $0.id == note.id }) {
            entry.notes[index] = note
        } else {
            entry.notes.insert(note, at: 0)
        }
        try write(entry, in: directory(id))
        return entry
    }

    func deleteNote(_ noteID: UUID, in id: UUID) throws -> LibraryItem {
        var entry = try item(id)
        entry.notes.removeAll { $0.id == noteID }
        try write(entry, in: directory(id))
        return entry
    }

    func clearNotes(in id: UUID) throws -> LibraryItem {
        var entry = try item(id)
        entry.notes.removeAll()
        try write(entry, in: directory(id))
        return entry
    }

    struct StoredMarkup: Codable {
        var drawings: [String: Data]
        var anchors: [String: [BoardInkAnchor]] = [:]
    }

    func loadMarkup(in id: UUID) throws -> StoredMarkup {
        _ = try item(id)
        let url = directory(id).appendingPathComponent("markup.plist")
        guard files.fileExists(atPath: url.path) else { return StoredMarkup(drawings: [:]) }
        let data = try Data(contentsOf: url)
        let decoder = PropertyListDecoder()
        if let stored = try? decoder.decode(StoredMarkup.self, from: data) { return stored }
        return StoredMarkup(drawings: try decoder.decode([String: Data].self, from: data))
    }

    func saveMarkup(_ layers: StoredMarkup, in id: UUID) throws {
        _ = try item(id)
        let url = directory(id).appendingPathComponent("markup.plist")
        let encoder = PropertyListEncoder()
        encoder.outputFormat = .binary
        let data = try layers.anchors.isEmpty ? encoder.encode(layers.drawings) : encoder.encode(layers)
        try data.write(to: url, options: .atomic)
    }

    func workspace(for boardID: UUID) throws -> RepairWorkspaceState {
        let board = try item(boardID)
        guard board.kind.hasBoard else { return RepairWorkspaceState() }
        let file = directory(boardID).appendingPathComponent("workspace.json")
        guard files.fileExists(atPath: file.path) else { return RepairWorkspaceState() }
        var state = try JSONDecoder().decode(RepairWorkspaceState.self, from: Data(contentsOf: file))
        state.keepSchematic(availableSchematic(for: board))
        return state
    }

    func saveWorkspace(_ state: RepairWorkspaceState, for boardID: UUID) throws {
        let board = try item(boardID)
        guard board.kind.hasBoard else { return }
        var checked = state
        checked.keepSchematic(availableSchematic(for: board))
        let file = directory(boardID).appendingPathComponent("workspace.json")
        try JSONEncoder().encode(checked).write(to: file, options: .atomic)
    }

    private func availableSchematic(for board: LibraryItem) -> UUID? {
        guard let id = board.schematicID, let schematic = try? item(id), schematic.kind == .schematic,
              (try? asset(schematic)) != nil else { return nil }
        return id
    }

    func delete(_ id: UUID) throws {
        try files.removeItem(at: directory(id))
    }

    private func directory(_ id: UUID) -> URL {
        root.appendingPathComponent(id.uuidString, isDirectory: true)
    }

    private func write(_ item: LibraryItem, in directory: URL) throws {
        try JSONEncoder().encode(item)
            .write(to: directory.appendingPathComponent("entry.json"), options: .atomic)
    }
}

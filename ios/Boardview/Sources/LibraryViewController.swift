import UIKit
import UniformTypeIdentifiers

final class LibraryOverlayViewController: UIViewController, UINavigationControllerDelegate {
    private let navigation: UINavigationController
    private let theme: WorkspaceAppearance.InterfaceTheme
    init(library: LibraryViewController, theme: WorkspaceAppearance.InterfaceTheme) {
        navigation = UINavigationController(rootViewController: library)
        self.theme = theme
        super.init(nibName: nil, bundle: nil)
        modalPresentationStyle = .overFullScreen
        modalTransitionStyle = .crossDissolve
        isModalInPresentation = true
        overrideUserInterfaceStyle = theme.style
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("Use init(library:theme:)") }

    override func viewDidLoad() {
        super.viewDidLoad()
        let blur = UIVisualEffectView(effect: UIBlurEffect(style: .systemUltraThinMaterial))
        blur.contentView.backgroundColor = .black.withAlphaComponent(0.12)
        blur.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(blur)

        let bar = UINavigationBarAppearance()
        bar.configureWithOpaqueBackground()
        bar.backgroundColor = theme.libraryBackground
        bar.shadowColor = LibraryStyle.border
        navigation.navigationBar.standardAppearance = bar
        navigation.navigationBar.scrollEdgeAppearance = bar
        navigation.navigationBar.compactAppearance = bar
        navigation.delegate = self
        addChild(navigation)
        let panel = navigation.view!
        panel.backgroundColor = theme.libraryBackground
        panel.tintColor = theme.libraryAccent
        panel.layer.cornerRadius = 22
        panel.layer.cornerCurve = .continuous
        panel.clipsToBounds = true
        panel.accessibilityViewIsModal = true
        panel.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(panel)
        navigation.didMove(toParent: self)

        let safe = view.safeAreaLayoutGuide
        let width = panel.widthAnchor.constraint(equalToConstant: 740)
        let height = panel.heightAnchor.constraint(equalToConstant: 690)
        width.priority = .defaultHigh
        height.priority = .defaultHigh
        NSLayoutConstraint.activate([
            blur.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            blur.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            blur.topAnchor.constraint(equalTo: view.topAnchor),
            blur.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            panel.centerXAnchor.constraint(equalTo: safe.centerXAnchor),
            panel.centerYAnchor.constraint(equalTo: safe.centerYAnchor),
            panel.widthAnchor.constraint(lessThanOrEqualTo: safe.widthAnchor, constant: -24),
            panel.heightAnchor.constraint(lessThanOrEqualTo: safe.heightAnchor, constant: -24),
            width, height
        ])
        if let root = navigation.topViewController { addCloseButton(to: root) }
    }

    func navigationController(_ navigationController: UINavigationController, willShow viewController: UIViewController,
                              animated: Bool) {
        viewController.loadViewIfNeeded()
        addCloseButton(to: viewController)
    }

    private func addCloseButton(to screen: UIViewController) {
        let items = screen.navigationItem.rightBarButtonItems ?? []
        guard !items.contains(where: { $0.accessibilityLabel == "Close Library" }) else { return }
        let close = UIBarButtonItem(systemItem: .close, primaryAction: UIAction { [weak self] _ in
            self?.dismiss(animated: true)
        })
        close.accessibilityLabel = "Close Library"
        screen.navigationItem.rightBarButtonItems = [close] + items
    }
}

private extension WorkspaceAppearance.InterfaceTheme {
    var libraryBackground: UIColor {
        themedColor(light: 0xFFFDF6, dark: 0x141938, workbench: 0x182E2E)
    }

    var librarySurface: UIColor {
        themedColor(light: 0xF8F6EE, dark: 0x1A2040, workbench: 0x213B3B)
    }

    var libraryAccent: UIColor {
        themedColor(light: 0x006F71, dark: 0x22DDEE, workbench: 0x71EDCD)
    }

    func themedColor(light: UInt32, dark: UInt32, workbench: UInt32) -> UIColor {
        UIColor { traits in
            let rgb = self == .workbench ? workbench : traits.userInterfaceStyle == .dark ? dark : light
            return UIColor(red: CGFloat((rgb >> 16) & 255) / 255,
                           green: CGFloat((rgb >> 8) & 255) / 255,
                           blue: CGFloat(rgb & 255) / 255, alpha: 1)
        }
    }
}

private enum LibraryStyle {
    static let border = UIColor { traits in
        traits.userInterfaceStyle == .dark ? UIColor.white.withAlphaComponent(0.15) : UIColor.black.withAlphaComponent(0.17)
    }

    static func style(_ table: UITableView, theme: WorkspaceAppearance.InterfaceTheme) {
        table.backgroundColor = theme.libraryBackground
        table.separatorColor = border
        table.cellLayoutMarginsFollowReadableWidth = false
    }

    static func style(_ cell: UITableViewCell, icon: String, theme: WorkspaceAppearance.InterfaceTheme) {
        cell.backgroundColor = theme.librarySurface
        cell.imageView?.image = UIImage(systemName: icon)
        cell.imageView?.tintColor = theme.libraryAccent
        cell.textLabel?.font = .preferredFont(forTextStyle: .body)
        cell.textLabel?.adjustsFontForContentSizeCategory = true
        cell.detailTextLabel?.textColor = .secondaryLabel
        cell.detailTextLabel?.font = .preferredFont(forTextStyle: .footnote)
        cell.detailTextLabel?.adjustsFontForContentSizeCategory = true
        cell.accessoryType = .disclosureIndicator
    }

    static func moreButton(_ label: String, theme: WorkspaceAppearance.InterfaceTheme) -> UIButton {
        let button = UIButton(type: .system)
        button.frame.size = CGSize(width: 44, height: 44)
        button.setImage(UIImage(systemName: "ellipsis.circle"), for: .normal)
        button.tintColor = theme.libraryAccent
        button.accessibilityLabel = label
        return button
    }
}

final class LibraryViewController: UITableViewController, UIDocumentPickerDelegate {
    private var boards: [LibraryItem] = []
    private var schematics: [LibraryItem] = []
    private var unpairedSchematics: [LibraryItem] {
        let paired = Set(boards.compactMap(\.schematicID))
        return schematics.filter { !paired.contains($0.id) }
    }
    var presenter: UIViewController { navigationController?.topViewController ?? self }
    private var busy = false
    private var canSaveBoard: Bool
    private let theme: WorkspaceAppearance.InterfaceTheme
    private var activeBoardID: UUID?
    private var openingBoardID: UUID?
    var onImportBoard: ((Bool, UUID?, UIViewController) -> Void)?
    var onOpenBoard: ((LibraryItem, URL, String?, SchematicLocation?) -> Void)?
    var onSaveBoard: ((@escaping (Bool) -> Void) -> Void)?
    var onDelete: ((UUID) -> Void)?
    var onPairingChanged: ((UUID, UUID?) -> Void)?

    init(canSaveBoard: Bool, theme: WorkspaceAppearance.InterfaceTheme, activeBoardID: UUID?) {
        self.canSaveBoard = canSaveBoard
        self.theme = theme
        self.activeBoardID = activeBoardID
        super.init(style: .insetGrouped)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("Use init(canSaveBoard:)") }

    override func viewDidLoad() {
        super.viewDidLoad()
        title = "Library"
        LibraryStyle.style(tableView, theme: theme)
        configureAddMenu()
        refresh()
    }

    override func numberOfSections(in tableView: UITableView) -> Int { unpairedSchematics.isEmpty ? 1 : 2 }

    override func tableView(_ tableView: UITableView, titleForHeaderInSection section: Int) -> String? {
        section == 0 ? "Boards" : "Unpaired PDFs"
    }

    override func tableView(_ tableView: UITableView, titleForFooterInSection section: Int) -> String? {
        section == 0 && boards.isEmpty ? "Use Add to import a board or create a group." : nil
    }

    override func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int {
        section == 0 ? boards.count : unpairedSchematics.count
    }

    override func tableView(_ tableView: UITableView, cellForRowAt path: IndexPath) -> UITableViewCell {
        let item = entry(at: path)
        let cell = UITableViewCell(style: .subtitle, reuseIdentifier: nil)
        cell.textLabel?.text = item.kind.isBoard ? item.boardGroupName : item.name
        cell.textLabel?.numberOfLines = 2
        if item.kind.isBoard {
            let contents = [item.kind.hasBoard ? "Boardview" : nil, paired(with: item) == nil ? nil : "Schematic"]
                .compactMap { $0 }.joined(separator: " + ")
            cell.detailTextLabel?.text = item.id == activeBoardID ? "\(contents) · Open" :
                (contents.isEmpty ? "Empty group" : contents)
        } else {
            cell.detailTextLabel?.text = "PDF"
        }
        let icon = item.kind.hasBoard ? "cpu" : item.kind.isBoard ? "folder" : "doc.richtext"
        LibraryStyle.style(cell, icon: icon, theme: theme)
        if item.kind.hasBoard {
            let manage = LibraryStyle.moreButton("Manage \(item.boardGroupName)", theme: theme)
            manage.addAction(UIAction { [weak self] _ in
                guard let self, !self.busy else { return }
                self.showGroup(item)
            }, for: .touchUpInside)
            cell.accessoryView = manage
            cell.accessibilityHint = "Opens the board"
        } else {
            cell.accessibilityHint = item.kind.isBoard ? "Opens the board group" : "Opens the schematic"
        }
        return cell
    }

    override func tableView(_ tableView: UITableView, didSelectRowAt path: IndexPath) {
        tableView.deselectRow(at: path, animated: true)
        guard !busy else { return }
        let item = entry(at: path)
        if item.kind == .emptyGroup { showGroup(item) } else { open(item) }
    }

    private func showGroup(_ board: LibraryItem) {
        let group = BoardGroupViewController(board: board, schematic: paired(with: board),
                                             canPair: !schematics.isEmpty, theme: theme)
        group.boardIsOpen = activeBoardID == board.id
        group.onOpenBoard = { [weak self] board in self?.open(board) }
        group.onImportBoard = { [weak self] folder, id in self?.importBoard(folder: folder, groupID: id) }
        group.onOpenSchematic = { [weak self] schematic, board in self?.open(schematic, for: board) }
        group.onPair = { [weak self] board in self?.chooseSchematic(for: board) }
        group.onImportPDF = { [weak self] id in self?.pickPDF(for: id) }
        group.onUnpair = { [weak self] board in self?.pair(board, with: nil) }
        group.onRename = { [weak self] board in self?.rename(board) }
        group.onDeletePDF = { [weak self] item in self?.confirmDelete(item) }
        navigationController?.pushViewController(group, animated: true)
    }

    override func tableView(_ tableView: UITableView,
                            trailingSwipeActionsConfigurationForRowAt path: IndexPath) -> UISwipeActionsConfiguration? {
        let item = entry(at: path)
        let action = UIContextualAction(style: .destructive, title: "Delete") { [weak self] _, _, done in
            guard let self, !self.busy else { done(false); return }
            done(false)
            self.confirmDelete(item)
        }
        let config = UISwipeActionsConfiguration(actions: [action])
        config.performsFirstActionWithFullSwipe = false
        return config
    }

    private func configureAddMenu() {
        var actions = [
            UIAction(title: "Board File", image: UIImage(systemName: "doc")) { [weak self] _ in
                self?.importBoard(folder: false)
            },
            UIAction(title: "Board Folder", image: UIImage(systemName: "folder")) { [weak self] _ in
                self?.importBoard(folder: true)
            },
            UIAction(title: "Schematic PDF", image: UIImage(systemName: "doc.richtext")) { [weak self] _ in
                self?.pickPDF()
            },
            UIAction(title: "New Board Group", image: UIImage(systemName: "folder.badge.plus")) { [weak self] _ in
                self?.createGroup()
            }
        ]
        if canSaveBoard {
            actions.append(UIAction(title: "Save Open Board", image: UIImage(systemName: "square.and.arrow.down")) { [weak self] _ in
                self?.saveBoard()
            })
        }
        navigationItem.leftBarButtonItem = UIBarButtonItem(title: "Add", menu: UIMenu(children: actions))
    }

    private func entry(at path: IndexPath) -> LibraryItem {
        path.section == 0 ? boards[path.row] : unpairedSchematics[path.row]
    }

    private func paired(with board: LibraryItem) -> LibraryItem? {
        schematics.first { $0.id == board.schematicID }
    }

    func boardOpened(_ id: UUID?) {
        activeBoardID = id
        canSaveBoard = id == nil
        if id != nil, id == openingBoardID {
            openingBoardID = nil
            busy = false
            dismissLibrary()
            return
        }
        configureAddMenu()
        refresh()
    }

    func boardOpenFailed(_ id: UUID?) {
        guard id != nil, openingBoardID == id else { return }
        openingBoardID = nil
        busy = false
    }

    func showRepairWorkspace() { dismissLibrary() }

    private func dismissLibrary() {
        navigationController?.parent?.dismiss(animated: true)
    }

    private func refresh(openGroup: UUID? = nil) {
        busy = true
        LibraryStore.shared.perform({ try $0.list() }) { [weak self] result in
            guard let self else { return }
            self.busy = false
            switch result {
            case .success(let items):
                self.boards = items.filter { $0.kind.isBoard }
                self.schematics = items.filter { $0.kind == .schematic }
                self.tableView.reloadData()
                if let group = self.presenter as? BoardGroupViewController,
                   let board = self.boards.first(where: { $0.id == group.boardID }) {
                    group.boardIsOpen = self.activeBoardID == board.id
                    group.update(board: board, schematic: self.paired(with: board), canPair: !self.schematics.isEmpty)
                }
                if let openGroup, let board = self.boards.first(where: { $0.id == openGroup }) {
                    self.showGroup(board)
                }
            case .failure:
                self.presenter.showWorkspaceError("The local library could not be read.")
            }
        }
    }

    private func importBoard(folder: Bool, groupID: UUID? = nil) {
        guard !busy else { return }
        onImportBoard?(folder, groupID, presenter)
    }

    private func createGroup() {
        guard !busy else { return }
        let alert = UIAlertController(title: "Create Board Group", message: nil, preferredStyle: .alert)
        alert.addTextField { field in
            field.placeholder = "Group Name"
            field.accessibilityLabel = "Group Name"
        }
        alert.addAction(UIAlertAction(title: "Cancel", style: .cancel))
        alert.addAction(UIAlertAction(title: "Create", style: .default) { [weak self, weak alert] _ in
            guard let self, let name = alert?.textFields?.first?.text else { return }
            self.busy = true
            LibraryStore.shared.perform({ try $0.createBoardGroup(name: name) }) { [weak self] result in
                guard let self else { return }
                self.busy = false
                switch result {
                case .success(let group): self.refresh(openGroup: group.id)
                case .failure(let error):
                    self.presenter.showWorkspaceError((error as? LibraryStore.StoreError)?.errorDescription
                                                      ?? "The group could not be created.")
                }
            }
        })
        presenter.present(alert, animated: true)
    }

    private func saveBoard() {
        guard !busy, let onSaveBoard else { return }
        busy = true
        onSaveBoard { [weak self] saved in
            guard let self else { return }
            self.busy = false
            if saved {
                self.canSaveBoard = false
                self.configureAddMenu()
                self.refresh()
            } else {
                self.showWorkspaceError("The board could not be saved to the library.")
            }
        }
    }

    private func open(_ item: LibraryItem, for board: LibraryItem? = nil, boardQuery: String? = nil,
                      location: SchematicLocation? = nil) {
        guard !busy else { return }
        if boardQuery == nil, item.kind.hasBoard, item.id == activeBoardID {
            dismissLibrary()
            return
        }
        busy = true
        LibraryStore.shared.perform({ store in
            let entry = try store.item(item.id)
            return (entry, try store.asset(entry))
        }) { [weak self] result in
            guard let self else { return }
            self.busy = false
            switch result {
            case .success(let (entry, asset)):
                if entry.kind.isBoard {
                    guard let onOpenBoard = self.onOpenBoard else { return }
                    if boardQuery == nil {
                        self.openingBoardID = entry.id
                        self.busy = true
                    }
                    onOpenBoard(entry, asset, boardQuery, location)
                } else {
                    let linkedBoard = board.flatMap { $0.kind.hasBoard ? $0 : nil }
                    let schematic = SchematicViewController(item: entry, source: asset, board: linkedBoard)
                    if let board = linkedBoard {
                        schematic.onShowOnBoard = { [weak self] query, location in
                            self?.open(board, boardQuery: query, location: location)
                        }
                    }
                    self.navigationController?.pushViewController(schematic, animated: true)
                }
            case .failure:
                self.presenter.showWorkspaceError("This file could not be opened from the library.")
            }
        }
    }

    private var pdfPairBoardID: UUID?

    private func pickPDF(for boardID: UUID? = nil) {
        guard !busy else { return }
        pdfPairBoardID = boardID
        let picker = UIDocumentPickerViewController(forOpeningContentTypes: [.pdf], asCopy: false)
        picker.delegate = self
        presenter.present(picker, animated: true)
    }

    func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
        guard let url = urls.first else { return }
        let boardID = pdfPairBoardID
        pdfPairBoardID = nil
        busy = true
        LibraryStore.shared.perform({ store in
            let scoped = url.startAccessingSecurityScopedResource()
            defer { if scoped { url.stopAccessingSecurityScopedResource() } }
            return try store.add(name: url.lastPathComponent, kind: .schematic) { destination in
                try ViewController.coordinatedCopy(from: url, to: destination)
            }
        }) { [weak self] result in
            guard let self else { return }
            self.busy = false
            switch result {
            case .success(let entry):
                if let boardID, let board = self.boards.first(where: { $0.id == boardID }) {
                    self.pair(board, with: entry.id)
                } else {
                    self.refresh()
                }
            case .failure(let error):
                let message = (error as? LibraryStore.StoreError)?.errorDescription
                self.presenter.showWorkspaceError(message ?? "The PDF could not be copied to the library.")
            }
        }
    }

    private func chooseSchematic(for board: LibraryItem) {
        let picker = SchematicPicker(items: schematics) { [weak self] id in
            self?.navigationController?.popViewController(animated: true)
            self?.pair(board, with: id)
        }
        navigationController?.pushViewController(picker, animated: true)
    }

    private func pair(_ board: LibraryItem, with schematic: UUID?) {
        guard !busy else { return }
        busy = true
        LibraryStore.shared.perform({ try $0.pair(board: board.id, with: schematic) }) { [weak self] result in
            guard let self else { return }
            self.busy = false
            switch result {
            case .success:
                if board.schematicID != schematic { self.onPairingChanged?(board.id, schematic) }
            case .failure:
                self.presenter.showWorkspaceError("The schematic pairing could not be saved.")
            }
            self.refresh()
        }
    }

    private func rename(_ board: LibraryItem) {
        guard !busy else { return }
        let alert = UIAlertController(title: "Rename Board Group", message: nil, preferredStyle: .alert)
        alert.addTextField { field in
            field.text = board.boardGroupName
            field.clearButtonMode = .whileEditing
            field.accessibilityLabel = "Group Name"
        }
        alert.addAction(UIAlertAction(title: "Cancel", style: .cancel))
        alert.addAction(UIAlertAction(title: "Save", style: .default) { [weak self, weak alert] _ in
            guard let self, let name = alert?.textFields?.first?.text else { return }
            self.busy = true
            LibraryStore.shared.perform({ try $0.renameBoardGroup(board.id, to: name) }) { [weak self] result in
                guard let self else { return }
                self.busy = false
                switch result {
                case .success: self.refresh()
                case .failure(let error):
                    self.presenter.showWorkspaceError((error as? LibraryStore.StoreError)?.errorDescription
                                                      ?? "The group name could not be saved.")
                }
            }
        })
        presenter.present(alert, animated: true)
    }

    private func confirmDelete(_ item: LibraryItem) {
        let alert = UIAlertController(title: "Delete Library Copy?",
                                      message: "The saved copy and its annotations will be removed.",
                                      preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: "Cancel", style: .cancel))
        alert.addAction(UIAlertAction(title: "Delete", style: .destructive) { [weak self] _ in
            guard let self else { return }
            self.busy = true
            LibraryStore.shared.perform({ try $0.delete(item.id) }) { [weak self] result in
                guard let self else { return }
                self.busy = false
                switch result {
                case .success:
                    self.onDelete?(item.id)
                    self.refresh()
                case .failure:
                    self.presenter.showWorkspaceError("The library item could not be deleted.")
                }
            }
        })
        presenter.present(alert, animated: true)
    }
}

private final class BoardGroupViewController: UITableViewController {
    private enum Row {
        case board, importBoard, importFolder, schematic
    }

    private var board: LibraryItem
    private var schematic: LibraryItem?
    private var canPair: Bool
    private let theme: WorkspaceAppearance.InterfaceTheme
    var boardIsOpen = false
    var boardID: UUID { board.id }

    var onOpenBoard: ((LibraryItem) -> Void)?
    var onImportBoard: ((Bool, UUID) -> Void)?
    var onOpenSchematic: ((LibraryItem, LibraryItem) -> Void)?
    var onPair: ((LibraryItem) -> Void)?
    var onImportPDF: ((UUID) -> Void)?
    var onUnpair: ((LibraryItem) -> Void)?
    var onRename: ((LibraryItem) -> Void)?
    var onDeletePDF: ((LibraryItem) -> Void)?

    init(board: LibraryItem, schematic: LibraryItem?, canPair: Bool, theme: WorkspaceAppearance.InterfaceTheme) {
        self.board = board
        self.schematic = schematic
        self.canPair = canPair
        self.theme = theme
        super.init(style: .insetGrouped)
        title = board.boardGroupName
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("Use init(board:schematic:canPair:)") }

    override func viewDidLoad() {
        super.viewDidLoad()
        LibraryStyle.style(tableView, theme: theme)
        navigationItem.rightBarButtonItem = UIBarButtonItem(title: "Rename", primaryAction: UIAction { [weak self] _ in
            guard let self else { return }
            self.onRename?(self.board)
        })
    }

    func update(board: LibraryItem, schematic: LibraryItem?, canPair: Bool) {
        self.board = board
        self.schematic = schematic
        self.canPair = canPair
        title = board.boardGroupName
        tableView.reloadData()
    }

    private var rows: [[Row]] {
        [board.kind.hasBoard ? [.board] : [.importBoard, .importFolder], [.schematic]]
    }

    override func numberOfSections(in tableView: UITableView) -> Int { 2 }

    override func tableView(_ tableView: UITableView, titleForHeaderInSection section: Int) -> String? {
        section == 0 ? "Boardview" : "Schematic"
    }

    override func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int {
        rows[section].count
    }

    override func tableView(_ tableView: UITableView, cellForRowAt path: IndexPath) -> UITableViewCell {
        let cell = UITableViewCell(style: .subtitle, reuseIdentifier: nil)
        let icon: String
        let row = rows[path.section][path.row]
        switch row {
        case .board:
            cell.textLabel?.text = board.name
            if boardIsOpen { cell.detailTextLabel?.text = "Open" }
            icon = "cpu"
        case .importBoard:
            cell.textLabel?.text = "Add Boardview File"
            icon = "doc.badge.plus"
        case .importFolder:
            cell.textLabel?.text = "Add Boardview Folder"
            icon = "folder.badge.plus"
        case .schematic:
            cell.textLabel?.text = schematic?.name ?? "Add Schematic"
            icon = schematic == nil ? "doc.badge.plus" : "doc.richtext"
        }
        cell.textLabel?.numberOfLines = 2
        LibraryStyle.style(cell, icon: icon, theme: theme)
        if row == .board && boardIsOpen { cell.accessoryType = .checkmark }
        if row == .schematic, schematic != nil {
            let manage = LibraryStyle.moreButton("Manage Schematic", theme: theme)
            manage.menu = UIMenu(children: schematicActions())
            manage.showsMenuAsPrimaryAction = true
            cell.accessoryView = manage
        }
        return cell
    }

    override func tableView(_ tableView: UITableView, didSelectRowAt path: IndexPath) {
        tableView.deselectRow(at: path, animated: true)
        switch rows[path.section][path.row] {
        case .board: onOpenBoard?(board)
        case .importBoard: onImportBoard?(false, board.id)
        case .importFolder: onImportBoard?(true, board.id)
        case .schematic:
            if let schematic {
                onOpenSchematic?(schematic, board)
            } else if canPair {
                let picker = UIAlertController(title: "Add Schematic", message: nil, preferredStyle: .actionSheet)
                for action in schematicActions() {
                    picker.addAction(UIAlertAction(title: action.title, style: .default) { [weak self] _ in
                        self?.selectSchematicAction(action.identifier)
                    })
                }
                picker.addAction(UIAlertAction(title: "Cancel", style: .cancel))
                if let cell = tableView.cellForRow(at: path) {
                    picker.popoverPresentationController?.sourceView = cell
                    picker.popoverPresentationController?.sourceRect = cell.bounds
                }
                present(picker, animated: true)
            } else {
                onImportPDF?(board.id)
            }
        }
    }

    private enum SchematicAction: String {
        case choose, importPDF, unlink
    }

    private func schematicActions() -> [UIAction] {
        func action(_ item: SchematicAction, _ title: String, _ icon: String) -> UIAction {
            UIAction(title: title, image: UIImage(systemName: icon), identifier: .init(item.rawValue)) { [weak self] _ in
                self?.selectSchematicAction(item)
            }
        }
        var actions: [UIAction] = []
        if canPair { actions.append(action(.choose, "Choose from Library", "link")) }
        actions.append(action(.importPDF, "Import PDF", "doc.badge.plus"))
        if schematic != nil { actions.append(action(.unlink, "Unlink Schematic", "link.badge.plus")) }
        return actions
    }

    private func selectSchematicAction(_ identifier: UIAction.Identifier) {
        guard let action = SchematicAction(rawValue: identifier.rawValue) else { return }
        selectSchematicAction(action)
    }

    private func selectSchematicAction(_ action: SchematicAction) {
        switch action {
        case .choose: onPair?(board)
        case .importPDF: onImportPDF?(board.id)
        case .unlink: onUnpair?(board)
        }
    }

    override func tableView(_ tableView: UITableView,
                            trailingSwipeActionsConfigurationForRowAt path: IndexPath) -> UISwipeActionsConfiguration? {
        guard rows[path.section][path.row] == .schematic, let schematic else { return nil }
        let action = UIContextualAction(style: .destructive, title: "Delete") { [weak self] _, _, done in
            done(false)
            self?.onDeletePDF?(schematic)
        }
        let config = UISwipeActionsConfiguration(actions: [action])
        config.performsFirstActionWithFullSwipe = false
        return config
    }
}

private final class SchematicPicker: UITableViewController {
    private let items: [LibraryItem]
    private let onPick: (UUID) -> Void

    init(items: [LibraryItem], onPick: @escaping (UUID) -> Void) {
        self.items = items
        self.onPick = onPick
        super.init(style: .insetGrouped)
        title = "Choose Schematic"
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("Use init(items:onPick:)") }

    override func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int {
        items.count
    }

    override func tableView(_ tableView: UITableView, cellForRowAt path: IndexPath) -> UITableViewCell {
        let cell = UITableViewCell(style: .default, reuseIdentifier: nil)
        cell.textLabel?.text = items[path.row].name
        cell.textLabel?.numberOfLines = 2
        return cell
    }

    override func tableView(_ tableView: UITableView, didSelectRowAt path: IndexPath) {
        onPick(items[path.row].id)
    }
}

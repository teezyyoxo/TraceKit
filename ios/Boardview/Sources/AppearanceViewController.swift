import UIKit

struct WorkspaceAppearance {
    enum InterfaceTheme: String, CaseIterable {
        case system, light, dark, workbench

        var title: String { rawValue.capitalized }

        var style: UIUserInterfaceStyle {
            switch self {
            case .system: return .unspecified
            case .light: return .light
            case .dark, .workbench: return .dark
            }
        }

        var tint: UIColor {
            self == .workbench ? UIColor(red: 0.44, green: 0.93, blue: 0.80, alpha: 1) : .systemBlue
        }
    }

    enum BoardPalette: String, CaseIterable {
        case classic = "Classic"
        case workbench = "Workbench"
        case paper = "Paper"
    }

    enum InspectorDock: String { case bottom, left, right }

    var interfaceTheme: InterfaceTheme
    var boardPalette: BoardPalette
    var colorComponents: Bool
    var snapRotation: Bool
    var pinLabels: Bool
    var inspectorDock: InspectorDock

    init(defaults: UserDefaults = .standard) {
        interfaceTheme = defaults.string(forKey: "TraceKit.InterfaceTheme").flatMap(InterfaceTheme.init) ?? .system
        boardPalette = defaults.string(forKey: "TraceKit.BoardTheme").flatMap(BoardPalette.init) ?? .classic
        colorComponents = defaults.object(forKey: "TraceKit.ColorComponents") as? Bool ?? true
        snapRotation = defaults.object(forKey: "TraceKit.SnapRotation") as? Bool ?? true
        pinLabels = defaults.bool(forKey: "TraceKit.PinLabels")
        inspectorDock = defaults.string(forKey: "TraceKit.InspectorDock").flatMap(InspectorDock.init) ?? .bottom
    }

    func save(to defaults: UserDefaults = .standard) {
        defaults.set(interfaceTheme.rawValue, forKey: "TraceKit.InterfaceTheme")
        defaults.set(boardPalette.rawValue, forKey: "TraceKit.BoardTheme")
        defaults.set(colorComponents, forKey: "TraceKit.ColorComponents")
        defaults.set(snapRotation, forKey: "TraceKit.SnapRotation")
        defaults.set(pinLabels, forKey: "TraceKit.PinLabels")
        defaults.set(inspectorDock.rawValue, forKey: "TraceKit.InspectorDock")
    }

    var rendererSettings: [String: Any] {
        ["interfaceTheme": interfaceTheme.rawValue, "boardPalette": boardPalette.rawValue.lowercased(),
         "colorComponents": colorComponents, "snapRotation": snapRotation,
         "pinLabels": pinLabels, "inspectorDock": inspectorDock.rawValue]
    }
}

final class AppearanceViewController: UITableViewController {
    private enum Section: Int, CaseIterable {
        case interface, palette, components

        var title: String {
            switch self {
            case .interface: return "UI Theme"
            case .palette: return "Board Palette"
            case .components: return "Component Colors"
            }
        }
    }

    private var appearance: WorkspaceAppearance
    private let onChange: (WorkspaceAppearance) -> Void

    init(appearance: WorkspaceAppearance, onChange: @escaping (WorkspaceAppearance) -> Void) {
        self.appearance = appearance
        self.onChange = onChange
        super.init(style: .insetGrouped)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("Use init(appearance:onChange:)") }

    override func viewDidLoad() {
        super.viewDidLoad()
        title = "Appearance"
        navigationItem.rightBarButtonItem = UIBarButtonItem(systemItem: .done, primaryAction: UIAction { [weak self] _ in
            self?.dismiss(animated: true)
        })
    }

    override func numberOfSections(in tableView: UITableView) -> Int { Section.allCases.count }

    override func tableView(_ tableView: UITableView, titleForHeaderInSection section: Int) -> String? {
        Section.allCases[section].title
    }

    override func tableView(_ tableView: UITableView, titleForFooterInSection section: Int) -> String? {
        Section.allCases[section] == .components
            ? "Colors follow reference designators such as C for capacitors and R for resistors. Other parts keep their side colors."
            : nil
    }

    override func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int {
        switch Section.allCases[section] {
        case .interface: return WorkspaceAppearance.InterfaceTheme.allCases.count
        case .palette: return WorkspaceAppearance.BoardPalette.allCases.count
        case .components: return 1
        }
    }

    override func tableView(_ tableView: UITableView, cellForRowAt path: IndexPath) -> UITableViewCell {
        let cell = UITableViewCell(style: .default, reuseIdentifier: nil)
        switch Section.allCases[path.section] {
        case .interface:
            let theme = WorkspaceAppearance.InterfaceTheme.allCases[path.row]
            configure(cell, title: theme.title, selected: appearance.interfaceTheme == theme)
        case .palette:
            let palette = WorkspaceAppearance.BoardPalette.allCases[path.row]
            configure(cell, title: palette.rawValue, selected: appearance.boardPalette == palette)
        case .components:
            let toggle = UISwitch()
            toggle.isOn = appearance.colorComponents
            toggle.accessibilityLabel = "Color by Component Type"
            toggle.addTarget(self, action: #selector(updateComponentColors), for: .valueChanged)
            cell.textLabel?.text = "Color by Component Type"
            cell.textLabel?.adjustsFontForContentSizeCategory = true
            cell.accessoryView = toggle
            cell.selectionStyle = .none
        }
        return cell
    }

    private func configure(_ cell: UITableViewCell, title: String, selected: Bool) {
        cell.textLabel?.text = title
        cell.textLabel?.adjustsFontForContentSizeCategory = true
        cell.accessoryType = selected ? .checkmark : .none
        if selected { cell.accessibilityTraits.insert(.selected) }
    }

    override func tableView(_ tableView: UITableView, didSelectRowAt path: IndexPath) {
        tableView.deselectRow(at: path, animated: true)
        let section = Section.allCases[path.section]
        switch section {
        case .interface: appearance.interfaceTheme = WorkspaceAppearance.InterfaceTheme.allCases[path.row]
        case .palette: appearance.boardPalette = WorkspaceAppearance.BoardPalette.allCases[path.row]
        case .components: return
        }
        onChange(appearance)
        tableView.reloadSections(IndexSet(integer: path.section), with: .none)
    }

    @objc private func updateComponentColors(_ sender: UISwitch) {
        appearance.colorComponents = sender.isOn
        onChange(appearance)
    }

}

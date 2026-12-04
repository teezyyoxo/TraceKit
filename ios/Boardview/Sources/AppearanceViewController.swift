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

    enum InspectorDock: String, CaseIterable {
        case bottom, left, right

        var title: String { rawValue.capitalized }
    }

    enum OverviewSize: String, CaseIterable {
        case small, medium, large

        var title: String { rawValue.capitalized }
    }

    enum OverviewCorner: String, CaseIterable {
        case topLeft, topRight, bottomLeft, bottomRight

        var title: String {
            switch self {
            case .topLeft: return "Top Left"
            case .topRight: return "Top Right"
            case .bottomLeft: return "Bottom Left"
            case .bottomRight: return "Bottom Right"
            }
        }
    }

    enum InfoBarColor: String, CaseIterable {
        case background, outline, text

        var title: String {
            switch self {
            case .background: return "Background Color"
            case .outline: return "Outline Color"
            case .text: return "Text Color"
            }
        }

        func defaultColor(for theme: InterfaceTheme, traits: UITraitCollection) -> UInt32 {
            let resolved = theme == .system ? (traits.userInterfaceStyle == .dark ? InterfaceTheme.dark : .light) : theme
            switch (resolved, self) {
            case (.light, .background): return 0xfcfaf1ff
            case (.light, .outline): return 0xc8c6b9ff
            case (.light, .text): return 0x47535bff
            case (.workbench, .background): return 0x1b3333ff
            case (.workbench, .outline): return 0x345051ff
            case (.workbench, .text): return 0xafc3b8ff
            case (_, .background): return 0x161b3aff
            case (_, .outline): return 0x2a3052ff
            case (_, .text): return 0xaaaaddff
            }
        }
    }

    enum InfoBarTextSize: Int, CaseIterable {
        case small = 9, standard = 11, medium = 13, large = 15, extraLarge = 17, largest = 19

        var title: String { "\(rawValue) pt" }
    }

    var interfaceTheme: InterfaceTheme
    var boardPalette: BoardPalette
    var colorComponents: Bool
    var snapRotation: Bool
    var pinLabels: Bool
    var inspectorDock: InspectorDock
    var overviewVisible: Bool
    var overviewSize: OverviewSize
    var overviewCorner: OverviewCorner
    var selectionFlyout: Bool
    var drawWithFinger: Bool
    var showToolbarLabels: Bool
    var infoBarColors: [InfoBarColor: UInt32] = [:]
    var infoBarTextSize: InfoBarTextSize

    init(defaults: UserDefaults = .standard) {
        interfaceTheme = defaults.string(forKey: "TraceKit.InterfaceTheme").flatMap(InterfaceTheme.init) ?? .system
        boardPalette = defaults.string(forKey: "TraceKit.BoardTheme").flatMap(BoardPalette.init) ?? .classic
        colorComponents = defaults.object(forKey: "TraceKit.ColorComponents") as? Bool ?? true
        snapRotation = defaults.object(forKey: "TraceKit.SnapRotation") as? Bool ?? true
        pinLabels = defaults.bool(forKey: "TraceKit.PinLabels")
        inspectorDock = defaults.string(forKey: "TraceKit.InspectorDock").flatMap(InspectorDock.init) ?? .bottom
        overviewVisible = defaults.bool(forKey: "TraceKit.OverviewVisible")
        overviewSize = defaults.string(forKey: "TraceKit.OverviewSize").flatMap(OverviewSize.init) ?? .medium
        overviewCorner = defaults.string(forKey: "TraceKit.OverviewCorner").flatMap(OverviewCorner.init) ?? .topRight
        selectionFlyout = defaults.object(forKey: "TraceKit.SelectionFlyout") as? Bool ?? true
        drawWithFinger = defaults.object(forKey: "TraceKit.DrawWithFinger") as? Bool
            ?? (UIDevice.current.userInterfaceIdiom != .pad)
        showToolbarLabels = defaults.object(forKey: "TraceKit.ShowToolbarLabels") as? Bool
            ?? (UIDevice.current.userInterfaceIdiom == .pad)
        let colors = defaults.dictionary(forKey: "TraceKit.InfoBarColors") ?? [:]
        for role in InfoBarColor.allCases {
            infoBarColors[role] = colors[role.rawValue] as? UInt32
        }
        infoBarTextSize = InfoBarTextSize(rawValue: defaults.integer(forKey: "TraceKit.InfoBarTextSize")) ?? .standard
    }

    func save(to defaults: UserDefaults = .standard) {
        defaults.set(interfaceTheme.rawValue, forKey: "TraceKit.InterfaceTheme")
        defaults.set(boardPalette.rawValue, forKey: "TraceKit.BoardTheme")
        defaults.set(colorComponents, forKey: "TraceKit.ColorComponents")
        defaults.set(snapRotation, forKey: "TraceKit.SnapRotation")
        defaults.set(pinLabels, forKey: "TraceKit.PinLabels")
        defaults.set(inspectorDock.rawValue, forKey: "TraceKit.InspectorDock")
        defaults.set(overviewVisible, forKey: "TraceKit.OverviewVisible")
        defaults.set(overviewSize.rawValue, forKey: "TraceKit.OverviewSize")
        defaults.set(overviewCorner.rawValue, forKey: "TraceKit.OverviewCorner")
        defaults.set(selectionFlyout, forKey: "TraceKit.SelectionFlyout")
        defaults.set(drawWithFinger, forKey: "TraceKit.DrawWithFinger")
        defaults.set(showToolbarLabels, forKey: "TraceKit.ShowToolbarLabels")
        defaults.set(Dictionary(uniqueKeysWithValues: infoBarColors.map { ($0.key.rawValue, $0.value) }),
                     forKey: "TraceKit.InfoBarColors")
        defaults.set(infoBarTextSize.rawValue, forKey: "TraceKit.InfoBarTextSize")
    }

    var rendererSettings: [String: Any] {
        let colors = Dictionary(uniqueKeysWithValues: infoBarColors.map {
            ($0.key.rawValue, String(format: "#%08X", $0.value))
        })
        return ["interfaceTheme": interfaceTheme.rawValue, "boardPalette": boardPalette.rawValue.lowercased(),
         "colorComponents": colorComponents, "snapRotation": snapRotation,
         "pinLabels": pinLabels, "inspectorDock": inspectorDock.rawValue,
         "overviewVisible": overviewVisible, "overviewSize": overviewSize.rawValue,
         "overviewCorner": overviewCorner.rawValue, "selectionFlyout": selectionFlyout,
         "infoBarColors": colors, "infoBarTextSize": infoBarTextSize.rawValue]
    }
}

final class SettingsViewController: UITableViewController, UIColorPickerViewControllerDelegate {
    private enum Row {
        case toggle(String, WritableKeyPath<WorkspaceAppearance, Bool>)
        case action(String)
        case infoBarColor(WorkspaceAppearance.InfoBarColor)
        case resetInfoBar
        case choice(String, value: String, options: [(String, () -> Void)])

        var title: String {
            switch self {
            case .toggle(let title, _), .action(let title), .choice(let title, _, _): return title
            case .infoBarColor(let role): return role.title
            case .resetInfoBar: return "Reset Info Bar"
            }
        }
    }

    private var appearance: WorkspaceAppearance
    private let onChange: (WorkspaceAppearance) -> Void
    private let onAbout: () -> Void
    private var editingInfoBarColor: WorkspaceAppearance.InfoBarColor?

    init(appearance: WorkspaceAppearance, onChange: @escaping (WorkspaceAppearance) -> Void,
         onAbout: @escaping () -> Void) {
        self.appearance = appearance
        self.onChange = onChange
        self.onAbout = onAbout
        super.init(style: .insetGrouped)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("Use init(appearance:onChange:onAbout:)") }

    override func viewDidLoad() {
        super.viewDidLoad()
        title = "Settings"
        navigationItem.rightBarButtonItem = UIBarButtonItem(systemItem: .done, primaryAction: UIAction { [weak self] _ in
            self?.dismiss(animated: true)
        })
    }

    private var sections: [(title: String, rows: [Row])] {
        [
            ("Appearance", [
                choice("Interface Theme", key: \WorkspaceAppearance.interfaceTheme, title: \.title),
                choice("Board Palette", key: \WorkspaceAppearance.boardPalette, title: \.rawValue),
                .toggle("Show Toolbar Labels", \.showToolbarLabels),
                .toggle("Color by Component Type", \.colorComponents),
                .toggle("Board Overview Map", \.overviewVisible),
                choice("Map Size", key: \WorkspaceAppearance.overviewSize, title: \.title),
                choice("Map Position", key: \WorkspaceAppearance.overviewCorner, title: \.title)
            ]),
            ("Board Viewer", [
                .toggle("Pin Labels", \.pinLabels),
                .toggle("Snap Rotation", \.snapRotation),
                .toggle("Selection Flyout", \.selectionFlyout),
                choice("Inspector Position", key: \WorkspaceAppearance.inspectorDock, title: \.title),
                .toggle("Draw with Finger", \.drawWithFinger)
            ]),
            ("Info Bar", WorkspaceAppearance.InfoBarColor.allCases.map(Row.infoBarColor) + [
                choice("Text Size", key: \WorkspaceAppearance.infoBarTextSize, title: \.title),
                .resetInfoBar
            ]),
            ("General", [.action("Decryption Keys"), .action("About TraceKit")])
        ]
    }

    private func choice<Value: CaseIterable & Equatable>(
        _ name: String, key: WritableKeyPath<WorkspaceAppearance, Value>, title: KeyPath<Value, String>
    ) -> Row {
        let options: [(String, () -> Void)] = Value.allCases.map { value in
            (value[keyPath: title], { [weak self] in self?.update(key, to: value) })
        }
        return .choice(name, value: appearance[keyPath: key][keyPath: title], options: options)
    }

    private func update<Value>(_ key: WritableKeyPath<WorkspaceAppearance, Value>, to value: Value) {
        appearance[keyPath: key] = value
        onChange(appearance)
    }

    override func numberOfSections(in tableView: UITableView) -> Int { sections.count }

    override func tableView(_ tableView: UITableView, titleForHeaderInSection section: Int) -> String? {
        sections[section].title
    }

    override func tableView(_ tableView: UITableView, titleForFooterInSection section: Int) -> String? {
        section == 1 ? "With Draw with Finger off, use Apple Pencil to draw and your fingers to pan or zoom in board Markup." : nil
    }

    override func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int {
        sections[section].rows.count
    }

    override func tableView(_ tableView: UITableView, cellForRowAt path: IndexPath) -> UITableViewCell {
        let row = sections[path.section].rows[path.row]
        var content = UIListContentConfiguration.valueCell()
        content.text = row.title
        let cell = UITableViewCell()
        switch row {
        case .toggle(let title, let key):
            let toggle = UISwitch()
            toggle.isOn = appearance[keyPath: key]
            toggle.accessibilityLabel = title
            toggle.addAction(UIAction { [weak self, weak toggle] _ in
                guard let toggle else { return }
                self?.update(key, to: toggle.isOn)
            }, for: .valueChanged)
            cell.accessoryView = toggle
            cell.selectionStyle = .none
        case .choice(_, let value, _):
            content.secondaryText = value
            cell.accessoryType = .disclosureIndicator
        case .infoBarColor(let role):
            let swatch = UIView(frame: CGRect(x: 0, y: 0, width: 24, height: 24))
            swatch.backgroundColor = infoBarColor(role)
            swatch.layer.cornerRadius = 12
            swatch.layer.borderWidth = 1
            swatch.layer.borderColor = UIColor.separator.resolvedColor(with: traitCollection).cgColor
            cell.accessoryView = swatch
            content.secondaryText = appearance.infoBarColors[role] == nil ? "Theme" : "Custom"
        case .resetInfoBar:
            content.textProperties.color = view.tintColor
        case .action:
            cell.accessoryType = .disclosureIndicator
        }
        cell.contentConfiguration = content
        return cell
    }

    override func tableView(_ tableView: UITableView, didSelectRowAt path: IndexPath) {
        tableView.deselectRow(at: path, animated: true)
        switch sections[path.section].rows[path.row] {
        case .choice(let title, _, let options):
            let menu = UIAlertController(title: title, message: nil, preferredStyle: .alert)
            for (name, select) in options {
                menu.addAction(UIAlertAction(title: name, style: .default) { [weak self] _ in
                    select()
                    self?.tableView.reloadRows(at: [path], with: .none)
                })
            }
            menu.addAction(UIAlertAction(title: "Cancel", style: .cancel))
            present(menu, animated: true)
        case .action("Decryption Keys"):
            let manager = KeyManagerViewController()
            manager.modalPresentationStyle = .formSheet
            present(manager, animated: true)
        case .action:
            dismiss(animated: true, completion: onAbout)
        case .infoBarColor(let role):
            let picker = UIColorPickerViewController()
            picker.selectedColor = infoBarColor(role)
            picker.supportsAlpha = true
            picker.delegate = self
            editingInfoBarColor = role
            present(picker, animated: true)
        case .resetInfoBar:
            appearance.infoBarColors.removeAll()
            appearance.infoBarTextSize = .standard
            onChange(appearance)
            tableView.reloadSections(IndexSet(integer: path.section), with: .none)
        case .toggle:
            break
        }
    }

    private func infoBarColor(_ role: WorkspaceAppearance.InfoBarColor) -> UIColor {
        let color = appearance.infoBarColors[role] ?? role.defaultColor(for: appearance.interfaceTheme, traits: traitCollection)
        return UIColor(red: CGFloat((color >> 24) & 255) / 255,
                       green: CGFloat((color >> 16) & 255) / 255,
                       blue: CGFloat((color >> 8) & 255) / 255,
                       alpha: CGFloat(color & 255) / 255)
    }

    func colorPickerViewController(_ viewController: UIColorPickerViewController, didSelect color: UIColor,
                                   continuously: Bool) {
        guard let role = editingInfoBarColor,
              let sRGB = CGColorSpace(name: CGColorSpace.sRGB),
              let channels = color.cgColor.converted(to: sRGB, intent: .defaultIntent, options: nil)?.components,
              channels.count == 4 else { return }
        let rgba = channels.reduce(UInt32(0)) { packed, component in
            (packed << 8) | UInt32((min(1, max(0, component)) * 255).rounded())
        }
        if appearance.infoBarColors[role] != rgba {
            appearance.infoBarColors[role] = rgba
            onChange(appearance)
        }
        if !continuously { tableView.reloadData() }
    }

    func colorPickerViewControllerDidFinish(_ viewController: UIColorPickerViewController) {
        tableView.reloadData()
    }
}

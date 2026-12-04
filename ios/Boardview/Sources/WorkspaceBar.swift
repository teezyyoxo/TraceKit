import UIKit

final class WorkspaceBar: UIView {
    enum BoardAction: String, CaseIterable {
        case traces, fit, rotateLeft, rotateRight, measure, mirror, flip, map, diagnostics, notes, markup, bothSides

        var label: String {
            switch self {
            case .traces: return "Traces"
            case .fit: return "Fit Board"
            case .rotateLeft: return "Rotate Left"
            case .rotateRight: return "Rotate Right"
            case .measure: return "Measure"
            case .mirror: return "Mirror"
            case .flip: return "Flip Board"
            case .map: return "Board Overview Map"
            case .diagnostics: return "Diagnostics"
            case .notes: return "Notes"
            case .markup: return "Markup"
            case .bothSides: return "Both Sides"
            }
        }

        var image: UIImage? {
            switch self {
            case .traces: return Glyph.traces.image
            case .fit: return Glyph.fit.image
            case .rotateLeft: return UIImage(systemName: "arrow.counterclockwise")
            case .rotateRight: return UIImage(systemName: "arrow.clockwise")
            case .measure: return UIImage(systemName: "ruler")
            case .mirror: return Glyph.mirror.image
            case .map: return UIImage(systemName: "map")
            case .diagnostics: return UIImage(systemName: "magnifyingglass")
            case .notes: return UIImage(systemName: "square.and.pencil")
            case .markup: return UIImage(systemName: "pencil.tip.crop.circle")
            case .bothSides: return UIImage(systemName: "rectangle.split.2x1")
            case .flip: return nil
            }
        }
    }

    private enum Side: String {
        case top, bottom, both

        var title: String { self == .both ? "Both Sides" : rawValue.capitalized }

        var direction: String {
            switch self {
            case .top: return "TOP ↑"
            case .bottom: return "BOTTOM ↓"
            case .both: return "BOTH ↻"
            }
        }

        var flipLabel: String {
            self == .both ? "Rotate both sides 180° in place" : "Flip board. \(rawValue.uppercased()) side shown"
        }
    }

    private let boardName = UILabel()
    private let boardSide = UILabel()
    private let library = UIButton(type: .system)
    private let schematic = UIButton(type: .system)
    private let history = UIButton(type: .system)
    private let toolScroll = UIScrollView()
    private let perform: (BoardAction) -> Void
    private var buttons: [BoardAction: UIButton] = [:]
    private var theme: WorkspaceAppearance.InterfaceTheme = .system
    private var foreground: UIColor = .label
    private var accent: UIColor = .systemBlue
    private var allButtons: [UIButton] = []
    private var wideConstraints: [NSLayoutConstraint] = []
    private var compactConstraints: [NSLayoutConstraint] = []
    private var barHeight: NSLayoutConstraint!
    private var compact: Bool?

    init(open: @escaping () -> Void, openFolder: @escaping () -> Void,
         openLibrary: @escaping () -> Void, switchPane: @escaping () -> Void,
         openHelp: @escaping () -> Void, openSettings: @escaping () -> Void,
         perform: @escaping (BoardAction) -> Void) {
        self.perform = perform
        super.init(frame: .zero)

        let openButton = UIButton(type: .system)
        let help = UIButton(type: .system)
        let settings = UIButton(type: .system)
        configure(openButton, image: Glyph.openFolder.image, label: "Open Board", action: open)
        openButton.accessibilityHint = "Touch and hold to open a board folder"
        openButton.menu = UIMenu(children: [
            UIAction(title: "Open Board Folder", image: Glyph.openFolder.image) { _ in openFolder() }
        ])
        configure(library, image: UIImage(systemName: "books.vertical"), label: "Library", action: openLibrary)
        configure(history, image: UIImage(systemName: "clock.arrow.circlepath"), label: "Reference History")
        configure(schematic, image: UIImage(systemName: "doc.richtext"), label: "Schematic", action: switchPane)
        configure(settings, image: UIImage(systemName: "gearshape"), label: "Settings", action: openSettings)
        configure(help, image: UIImage(systemName: "questionmark.circle"), label: "Help", action: openHelp)
        history.showsMenuAsPrimaryAction = true

        boardName.font = .monospacedSystemFont(ofSize: 14, weight: .semibold)
        boardName.lineBreakMode = .byTruncatingTail
        boardName.accessibilityTraits.insert(.header)
        boardSide.font = .systemFont(ofSize: 11, weight: .medium)
        for label in [boardName, boardSide] {
            label.textAlignment = .center
            label.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        }
        let title = UIStackView(arrangedSubviews: [boardName, boardSide])
        title.axis = .vertical
        title.spacing = 1

        let left = UIStackView(arrangedSubviews: [openButton, library, history])
        let utilities = UIStackView(arrangedSubviews: [settings, help])
        let tools = UIStackView()
        for action in BoardAction.allCases where action != .bothSides {
            let button = UIButton(type: .system)
            configure(button, image: action.image, label: action.label,
                      width: action == .flip ? 56 : 44, action: { perform(action) })
            buttons[action] = button
            tools.addArrangedSubview(button)
        }
        toolScroll.showsHorizontalScrollIndicator = false
        toolScroll.isDirectionalLockEnabled = true
        toolScroll.accessibilityIdentifier = "Board Tools"
        let controls = UIStackView(arrangedSubviews: [schematic, toolScroll])
        for subview in [left, title, controls, utilities] {
            subview.translatesAutoresizingMaskIntoConstraints = false
            addSubview(subview)
        }
        tools.translatesAutoresizingMaskIntoConstraints = false
        toolScroll.addSubview(tools)

        let titleWidth = title.widthAnchor.constraint(equalToConstant: 92)
        titleWidth.priority = .defaultHigh
        let preferredControlsWidth = controls.widthAnchor.constraint(equalTo: tools.widthAnchor, constant: 44)
        preferredControlsWidth.priority = .defaultLow
        barHeight = heightAnchor.constraint(equalToConstant: 52)
        NSLayoutConstraint.activate([
            barHeight,
            left.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 4),
            left.topAnchor.constraint(equalTo: topAnchor, constant: 4),
            utilities.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -4),
            utilities.topAnchor.constraint(equalTo: left.topAnchor),
            title.centerXAnchor.constraint(equalTo: centerXAnchor),
            title.centerYAnchor.constraint(equalTo: left.centerYAnchor),
            title.leadingAnchor.constraint(greaterThanOrEqualTo: left.trailingAnchor, constant: 4),
            title.trailingAnchor.constraint(lessThanOrEqualTo: utilities.leadingAnchor, constant: -4),
            titleWidth,
            tools.leadingAnchor.constraint(equalTo: toolScroll.contentLayoutGuide.leadingAnchor),
            tools.trailingAnchor.constraint(equalTo: toolScroll.contentLayoutGuide.trailingAnchor),
            tools.topAnchor.constraint(equalTo: toolScroll.contentLayoutGuide.topAnchor),
            tools.bottomAnchor.constraint(equalTo: toolScroll.contentLayoutGuide.bottomAnchor),
            tools.heightAnchor.constraint(equalTo: toolScroll.frameLayoutGuide.heightAnchor)
        ])
        wideConstraints = [
            controls.topAnchor.constraint(equalTo: left.topAnchor),
            controls.trailingAnchor.constraint(equalTo: utilities.leadingAnchor),
            controls.leadingAnchor.constraint(greaterThanOrEqualTo: title.trailingAnchor),
            preferredControlsWidth
        ]
        compactConstraints = [
            controls.topAnchor.constraint(equalTo: left.bottomAnchor),
            controls.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -4),
            controls.leadingAnchor.constraint(greaterThanOrEqualTo: leadingAnchor, constant: 4),
            preferredControlsWidth
        ]
        setAvailableWidth(0)
        applyTheme(.system)
        updateBoardControls(nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("Use the workspace action initializer") }

    func setAvailableWidth(_ width: CGFloat) {
        let compact = width < 1_360
        guard self.compact != compact else { return }
        if self.compact != nil {
            NSLayoutConstraint.deactivate(compact ? wideConstraints : compactConstraints)
        }
        self.compact = compact
        barHeight.constant = compact ? 96 : 52
        NSLayoutConstraint.activate(compact ? compactConstraints : wideConstraints)
    }

    func applyTheme(_ theme: WorkspaceAppearance.InterfaceTheme) {
        self.theme = theme
        backgroundColor = color(dark: 0x121630, light: 0xfffdf5, workbench: 0x142728)
        foreground = color(dark: 0xc8cdf0, light: 0x202a2e, workbench: 0xe4f1e9)
        accent = color(dark: 0x22ddee, light: 0x006f71, workbench: 0x71edcd)
        boardName.textColor = foreground
        boardSide.textColor = color(dark: 0xaaaadd, light: 0x47535b, workbench: 0xafc3b8)
        allButtons.forEach { $0.setNeedsUpdateConfiguration() }
    }

    func update(board name: String?, schematicVisible: Bool, historyMenu: UIMenu?) {
        if let name {
            let stem = (name as NSString).deletingPathExtension
            boardName.text = name.range(of: #"820[-–][0-9]+"#, options: .regularExpression)
                .map { String(name[$0]) } ?? stem
        } else {
            boardName.text = "TraceKit"
        }
        boardName.accessibilityLabel = boardName.text
        schematic.isEnabled = name != nil
        schematic.isSelected = schematicVisible
        schematic.accessibilityLabel = schematicVisible ? "Show Board" : "Schematic"
        history.menu = historyMenu
        history.isEnabled = historyMenu != nil
    }

    func updateBoardControls(_ state: [String: Any]?) {
        let side = (state?["side"] as? String).flatMap(Side.init(rawValue:)) ?? .top
        boardSide.text = state == nil ? nil : side.title
        boardSide.isHidden = state == nil
        for (action, button) in buttons {
            button.isEnabled = state != nil
            button.isSelected = state?[action.rawValue] as? Bool == true
        }
        guard let flip = buttons[.flip] else { return }
        flip.configuration?.title = state == nil ? "TOP ↑" : side.direction
        flip.accessibilityLabel = side.flipLabel
        flip.accessibilityHint = "Touch and hold for board side options"
        flip.menu = UIMenu(children: [
            UIAction(title: side == .both ? "Return to Single Side" : "Show Both Sides",
                     image: BoardAction.bothSides.image) { [perform] _ in perform(.bothSides) }
        ])
    }

    private func configure(_ button: UIButton, image: UIImage?, label: String, width: CGFloat = 44,
                           action: (() -> Void)? = nil) {
        var configuration = UIButton.Configuration.plain()
        configuration.image = image
        configuration.preferredSymbolConfigurationForImage = UIImage.SymbolConfiguration(pointSize: 19, weight: .medium)
        configuration.contentInsets = .zero
        configuration.titleTextAttributesTransformer = UIConfigurationTextAttributesTransformer { attributes in
            var attributes = attributes
            attributes.font = .systemFont(ofSize: 10, weight: .bold)
            return attributes
        }
        button.configuration = configuration
        button.configurationUpdateHandler = { [weak self] button in
            guard let self, var configuration = button.configuration else { return }
            configuration.baseForegroundColor = button.isSelected ? self.accent : self.foreground
            configuration.background.backgroundColor = button.isSelected || button.isHighlighted
                ? self.accent.withAlphaComponent(0.14) : .clear
            configuration.background.cornerRadius = 9
            configuration.background.backgroundInsets = NSDirectionalEdgeInsets(top: 5, leading: 2, bottom: 5, trailing: 2)
            button.configuration = configuration
        }
        button.accessibilityLabel = label
        button.widthAnchor.constraint(equalToConstant: width).isActive = true
        button.heightAnchor.constraint(equalToConstant: 44).isActive = true
        if let action { button.addAction(UIAction { _ in action() }, for: .touchUpInside) }
        allButtons.append(button)
    }

    private func color(dark: UInt32, light: UInt32, workbench: UInt32) -> UIColor {
        let theme = self.theme
        return UIColor { traits in
            let value: UInt32
            switch theme {
            case .dark: value = dark
            case .light: value = light
            case .workbench: value = workbench
            case .system: value = traits.userInterfaceStyle == .dark ? dark : light
            }
            return UIColor(red: CGFloat((value >> 16) & 255) / 255,
                           green: CGFloat((value >> 8) & 255) / 255,
                           blue: CGFloat(value & 255) / 255, alpha: 1)
        }
    }

    private enum Glyph {
        case openFolder, traces, fit, mirror

        var image: UIImage {
            UIGraphicsImageRenderer(size: CGSize(width: 22, height: 22)).image { _ in
                UIColor.black.setStroke()
                let path = UIBezierPath()
                path.lineWidth = 1.55
                path.lineJoinStyle = .round
                path.lineCapStyle = .round

                func line(_ points: [(CGFloat, CGFloat)], close: Bool = false) {
                    guard let first = points.first else { return }
                    path.move(to: CGPoint(x: first.0, y: first.1))
                    for (x, y) in points.dropFirst() { path.addLine(to: CGPoint(x: x, y: y)) }
                    if close { path.close() }
                }

                switch self {
                case .openFolder:
                    line([(2, 18), (2, 5), (3, 4), (8, 4), (10, 6), (17, 6), (18, 7), (18, 9)])
                    line([(2, 18), (5.5, 9), (21, 9), (18, 18)], close: true)
                case .traces:
                    line([(4.5, 17.5), (8, 14), (8, 10), (12.5, 5.5), (16.3, 5.5)])
                    line([(13, 17.3), (13, 13), (16.3, 10)])
                    for (x, y) in [(3.4, 18.6), (17.8, 5.5), (13, 18.8), (17.4, 8.9)] {
                        path.append(UIBezierPath(ovalIn: CGRect(x: x - 1.5, y: y - 1.5, width: 3, height: 3)))
                    }
                case .fit:
                    path.append(UIBezierPath(roundedRect: CGRect(x: 5, y: 5, width: 12, height: 12), cornerRadius: 1))
                    line([(9, 9), (2, 2), (6, 2)])
                    line([(2, 2), (2, 6)])
                    line([(13, 13), (20, 20), (16, 20)])
                    line([(20, 20), (20, 16)])
                case .mirror:
                    line([(2, 3), (7.5, 7), (7.5, 15), (2, 19)], close: true)
                    line([(20, 3), (14.5, 7), (14.5, 15), (20, 19)], close: true)
                    for y: CGFloat in [2, 9, 16] { line([(11, y), (11, y + 4)]) }
                }
                path.stroke()
            }.withRenderingMode(.alwaysTemplate)
        }
    }
}

final class WorkspaceDivider: UIView {
    private let grip = UIView()
    var onAdjust: ((Double) -> Void)?

    override init(frame: CGRect) {
        super.init(frame: frame)
        isAccessibilityElement = true
        accessibilityLabel = "Schematic split width"
        accessibilityTraits = [.adjustable]
        grip.backgroundColor = .tertiaryLabel
        grip.layer.cornerRadius = 2
        grip.translatesAutoresizingMaskIntoConstraints = false
        addSubview(grip)
        NSLayoutConstraint.activate([
            grip.widthAnchor.constraint(equalToConstant: 4),
            grip.heightAnchor.constraint(equalToConstant: 36),
            grip.centerXAnchor.constraint(equalTo: centerXAnchor),
            grip.centerYAnchor.constraint(equalTo: centerYAnchor)
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("Use init(frame:)") }

    override func accessibilityIncrement() { onAdjust?(0.05) }
    override func accessibilityDecrement() { onAdjust?(-0.05) }
}

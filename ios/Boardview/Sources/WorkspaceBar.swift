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

        var caption: String {
            switch self {
            case .fit: return "Fit"
            case .map: return "Map"
            case .diagnostics: return "Diagnose"
            default: return label
            }
        }
    }

    private enum Side: String {
        case top, bottom, both

        var title: String { self == .both ? "Both Sides" : rawValue.capitalized }

        var arrow: String {
            switch self {
            case .top: return "arrow.up"
            case .bottom: return "arrow.down"
            case .both: return "arrow.clockwise"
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
    private var captionedItems: [CaptionedItem] = []
    private let rotationOutline = UIView()
    private let rotationFill = UIView()
    private let rotationDivider = UIView()
    private let rotationCaption = UILabel()
    private let flipArrow = UIImageView()
    private let flipSide = UILabel()
    private var flipArrowCenter: NSLayoutConstraint?
    private var showsLabels = false
    private var wideConstraints: [NSLayoutConstraint] = []
    private var compactConstraints: [NSLayoutConstraint] = []
    private var barHeight: NSLayoutConstraint!
    private var compact: Bool?

    private static let buttonHeight: CGFloat = 44
    private static let artworkHeight: CGFloat = 24
    private static let captionTop: CGFloat = 30
    private static let artworkCenterOffset = captionTop - 4 - (artworkHeight + buttonHeight) / 2

    init(open: @escaping () -> Void, openFolder: @escaping () -> Void,
         openLibrary: @escaping () -> Void, switchPane: @escaping () -> Void,
         openHelp: @escaping () -> Void, openSettings: @escaping () -> Void,
         perform: @escaping (BoardAction) -> Void) {
        self.perform = perform
        super.init(frame: .zero)

        let openButton = UIButton(type: .system)
        let help = UIButton(type: .system)
        let settings = UIButton(type: .system)
        configure(openButton, image: Glyph.openFolder.image, label: "Open Board", caption: "Open", action: open)
        openButton.accessibilityHint = "Touch and hold to open a board folder"
        openButton.menu = UIMenu(children: [
            UIAction(title: "Open Board Folder", image: Glyph.openFolder.image) { _ in openFolder() }
        ])
        configure(library, image: UIImage(systemName: "books.vertical"), label: "Library", action: openLibrary)
        configure(history, image: UIImage(systemName: "clock.arrow.circlepath"), label: "Reference History", caption: "History")
        configure(schematic, image: UIImage(systemName: "doc.richtext"), label: "Schematic", caption: "PDF", action: switchPane)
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
        for action in BoardAction.allCases where action != .bothSides && action != .rotateRight {
            if action == .rotateLeft {
                tools.addArrangedSubview(rotationControl())
                continue
            }
            let button = UIButton(type: .system)
            configure(button, image: action.image, label: action.label,
                      caption: action.caption, kind: action == .flip ? .flip : .standard,
                      action: { perform(action) })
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

        let titleSpace = UILayoutGuide()
        addLayoutGuide(titleSpace)
        let titleWidth = title.widthAnchor.constraint(equalToConstant: 168)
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
            titleSpace.leadingAnchor.constraint(equalTo: left.trailingAnchor),
            titleSpace.topAnchor.constraint(equalTo: left.topAnchor),
            titleSpace.bottomAnchor.constraint(equalTo: left.bottomAnchor),
            title.centerXAnchor.constraint(equalTo: titleSpace.centerXAnchor),
            title.centerYAnchor.constraint(equalTo: left.centerYAnchor),
            title.leadingAnchor.constraint(greaterThanOrEqualTo: titleSpace.leadingAnchor, constant: 4),
            title.trailingAnchor.constraint(lessThanOrEqualTo: titleSpace.trailingAnchor, constant: -4),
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
            titleSpace.trailingAnchor.constraint(equalTo: controls.leadingAnchor),
            preferredControlsWidth
        ]
        compactConstraints = [
            controls.topAnchor.constraint(equalTo: left.bottomAnchor),
            controls.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -4),
            controls.leadingAnchor.constraint(greaterThanOrEqualTo: leadingAnchor, constant: 4),
            titleSpace.trailingAnchor.constraint(equalTo: utilities.leadingAnchor),
            preferredControlsWidth
        ]
        setAvailableWidth(0)
        applyAppearance(theme: .system, showsLabels: false)
        updateBoardControls(nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("Use the workspace action initializer") }

    func setAvailableWidth(_ width: CGFloat) {
        let compact = width < 900
        guard self.compact != compact else { return }
        if self.compact != nil {
            NSLayoutConstraint.deactivate(compact ? wideConstraints : compactConstraints)
        }
        self.compact = compact
        barHeight.constant = compact ? 96 : 52
        NSLayoutConstraint.activate(compact ? compactConstraints : wideConstraints)
    }

    func applyAppearance(theme: WorkspaceAppearance.InterfaceTheme, showsLabels: Bool) {
        self.theme = theme
        self.showsLabels = showsLabels
        backgroundColor = color(dark: 0x121630, light: 0xfffdf5, workbench: 0x142728)
        foreground = color(dark: 0xc8cdf0, light: 0x202a2e, workbench: 0xe4f1e9)
        accent = color(dark: 0x22ddee, light: 0x006f71, workbench: 0x71edcd)
        boardName.textColor = foreground
        boardSide.textColor = color(dark: 0xaaaadd, light: 0x47535b, workbench: 0xafc3b8)
        let borderColor = foreground.withAlphaComponent(0.35)
        rotationOutline.backgroundColor = borderColor
        rotationFill.backgroundColor = backgroundColor
        rotationDivider.backgroundColor = borderColor
        captionedItems.forEach { $0.setShowsCaption(showsLabels) }
        flipArrowCenter?.constant = showsLabels ? Self.artworkCenterOffset : 0
        updateRotationCaptionColor()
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
        updateRotationCaptionColor()
        guard let flip = buttons[.flip] else { return }
        let sideTitle = side.rawValue.uppercased()
        if flipSide.text != sideTitle {
            flipSide.text = sideTitle
            flipArrow.image = UIImage(systemName: side.arrow).map(Self.trimmedGlyph)
        }
        flip.accessibilityLabel = side.flipLabel
        flip.accessibilityHint = "Touch and hold for board side options"
        flip.menu = UIMenu(children: [
            UIAction(title: side == .both ? "Return to Single Side" : "Show Both Sides",
                     image: BoardAction.bothSides.image) { [perform] _ in perform(.bothSides) }
        ])
    }

    private enum ButtonKind {
        case standard
        case rotation(UIImageView)
        case flip
    }

    private func rotationControl() -> UIView {
        rotationOutline.layer.cornerRadius = 6
        rotationOutline.clipsToBounds = true
        rotationFill.layer.cornerRadius = 5
        let split = UIView()
        let captioned = CaptionedItem(glyph: rotationOutline, caption: rotationCaption, title: "Rotate")
        captionedItems.append(captioned)
        captioned.isUserInteractionEnabled = false
        split.addSubview(captioned)
        rotationOutline.addSubview(rotationFill)
        rotationOutline.addSubview(rotationDivider)
        let segments = [BoardAction.rotateLeft, .rotateRight].map { action in
            let button = UIButton(type: .system)
            let arrow = UIImageView(image: action.image.map(Self.trimmedGlyph))
            arrow.contentMode = .scaleAspectFit
            arrow.isUserInteractionEnabled = false
            configure(button, image: nil, label: action.label, kind: .rotation(arrow),
                      action: { [perform] in perform(action) })
            buttons[action] = button
            return (button, arrow)
        }
        let halves = UIStackView(arrangedSubviews: segments.map { $0.0 })
        halves.semanticContentAttribute = .forceLeftToRight
        split.addSubview(halves)
        [halves, captioned, rotationFill, rotationDivider].forEach { $0.translatesAutoresizingMaskIntoConstraints = false }
        NSLayoutConstraint.activate([
            halves.leadingAnchor.constraint(equalTo: split.leadingAnchor),
            halves.trailingAnchor.constraint(equalTo: split.trailingAnchor),
            halves.topAnchor.constraint(equalTo: split.topAnchor),
            halves.bottomAnchor.constraint(equalTo: split.bottomAnchor),
            captioned.leadingAnchor.constraint(equalTo: split.leadingAnchor),
            captioned.trailingAnchor.constraint(equalTo: split.trailingAnchor),
            captioned.topAnchor.constraint(equalTo: split.topAnchor),
            captioned.bottomAnchor.constraint(equalTo: split.bottomAnchor),
            rotationOutline.widthAnchor.constraint(equalTo: split.widthAnchor, constant: -4),
            rotationOutline.heightAnchor.constraint(equalToConstant: Self.artworkHeight),
            rotationFill.leadingAnchor.constraint(equalTo: rotationOutline.leadingAnchor, constant: 1),
            rotationFill.trailingAnchor.constraint(equalTo: rotationOutline.trailingAnchor, constant: -1),
            rotationFill.topAnchor.constraint(equalTo: rotationOutline.topAnchor, constant: 1),
            rotationFill.bottomAnchor.constraint(equalTo: rotationOutline.bottomAnchor, constant: -1),
            rotationDivider.centerXAnchor.constraint(equalTo: rotationOutline.centerXAnchor),
            rotationDivider.topAnchor.constraint(equalTo: rotationFill.topAnchor),
            rotationDivider.bottomAnchor.constraint(equalTo: rotationFill.bottomAnchor),
            rotationDivider.widthAnchor.constraint(equalToConstant: 1)
        ])
        for (button, arrow) in segments {
            arrow.translatesAutoresizingMaskIntoConstraints = false
            button.addSubview(arrow)
            NSLayoutConstraint.activate([
                arrow.centerXAnchor.constraint(equalTo: button.centerXAnchor),
                arrow.centerYAnchor.constraint(equalTo: rotationOutline.centerYAnchor),
                arrow.widthAnchor.constraint(equalToConstant: 14),
                arrow.heightAnchor.constraint(equalToConstant: 14)
            ])
        }
        return split
    }

    private func updateRotationCaptionColor() {
        let enabled = buttons[.rotateLeft]?.isEnabled == true
        rotationCaption.textColor = foreground.withAlphaComponent(enabled ? 1 : 0.33)
        rotationOutline.alpha = enabled ? 1 : 0.46
    }

    private func configure(_ button: UIButton, image: UIImage?, label: String, caption: String? = nil,
                           kind: ButtonKind = .standard, action: (() -> Void)? = nil) {
        var configuration = UIButton.Configuration.plain()
        configuration.contentInsets = .zero
        let glyph: UIImageView?
        let captionLabel: UILabel?
        switch kind {
        case .standard:
            let imageView = UIImageView(image: image.map(Self.trimmedGlyph))
            imageView.contentMode = .scaleAspectFit
            let labelView = UILabel()
            let content = CaptionedItem(glyph: imageView, caption: labelView, title: caption ?? label)
            content.translatesAutoresizingMaskIntoConstraints = false
            content.isUserInteractionEnabled = false
            button.addSubview(content)
            NSLayoutConstraint.activate([
                content.leadingAnchor.constraint(equalTo: button.leadingAnchor),
                content.trailingAnchor.constraint(equalTo: button.trailingAnchor),
                content.topAnchor.constraint(equalTo: button.topAnchor),
                content.bottomAnchor.constraint(equalTo: button.bottomAnchor)
            ])
            captionedItems.append(content)
            glyph = imageView
            captionLabel = labelView
        case .rotation(let arrow):
            glyph = arrow
            captionLabel = nil
        case .flip:
            configureFlipArtwork(in: button)
            glyph = flipArrow
            captionLabel = flipSide
        }
        button.configuration = configuration
        button.configurationUpdateHandler = { [weak self] button in
            guard let self, var configuration = button.configuration else { return }
            let ink = button.isSelected ? self.accent : self.foreground
            let contentColor = ink.withAlphaComponent(button.isEnabled ? 1 : 0.33)
            glyph?.tintColor = contentColor
            captionLabel?.textColor = contentColor
            configuration.baseForegroundColor = ink
            configuration.background.backgroundColor = button.isSelected || button.isHighlighted
                ? self.accent.withAlphaComponent(0.14) : .clear
            if case .rotation = kind {
                configuration.background.cornerRadius = 5
                configuration.background.backgroundInsets = NSDirectionalEdgeInsets(
                    top: self.showsLabels ? 2 : 10, leading: 2, bottom: self.showsLabels ? 18 : 10, trailing: 2)
            } else {
                configuration.background.cornerRadius = 9
                configuration.background.backgroundInsets = button.isSelected
                    ? NSDirectionalEdgeInsets(top: 2, leading: 1, bottom: 2, trailing: 1)
                    : NSDirectionalEdgeInsets(top: 5, leading: 2, bottom: 5, trailing: 2)
            }
            button.configuration = configuration
        }
        button.accessibilityLabel = label
        let width: CGFloat
        if case .flip = kind { width = 52 } else { width = 44 }
        button.widthAnchor.constraint(equalToConstant: width).isActive = true
        button.heightAnchor.constraint(equalToConstant: Self.buttonHeight).isActive = true
        if let action { button.addAction(UIAction { _ in action() }, for: .touchUpInside) }
        allButtons.append(button)
    }

    private func configureFlipArtwork(in button: UIButton) {
        flipArrow.contentMode = .scaleAspectFit
        flipSide.font = .systemFont(ofSize: 8.5, weight: .bold)
        let arrowCenter = flipArrow.centerYAnchor.constraint(equalTo: button.centerYAnchor)
        flipArrowCenter = arrowCenter
        for view in [flipArrow, flipSide] {
            view.translatesAutoresizingMaskIntoConstraints = false
            view.isUserInteractionEnabled = false
            view.accessibilityElementsHidden = true
            button.addSubview(view)
        }
        NSLayoutConstraint.activate([
            arrowCenter,
            flipArrow.centerXAnchor.constraint(equalTo: button.centerXAnchor),
            flipArrow.widthAnchor.constraint(equalToConstant: 10),
            flipArrow.heightAnchor.constraint(equalTo: flipArrow.widthAnchor),
            flipSide.centerXAnchor.constraint(equalTo: button.centerXAnchor),
            flipSide.heightAnchor.constraint(equalToConstant: 9),
            flipSide.bottomAnchor.constraint(equalTo: flipArrow.topAnchor)
        ])
    }

    private final class CaptionedItem: UIView {
        private let glyph: UIView
        private let caption: UILabel
        private lazy var centeredGlyph = glyph.centerYAnchor.constraint(equalTo: centerYAnchor)

        init(glyph: UIView, caption: UILabel, title: String) {
            self.glyph = glyph
            self.caption = caption
            super.init(frame: .zero)
            accessibilityElementsHidden = true
            glyph.translatesAutoresizingMaskIntoConstraints = false
            caption.translatesAutoresizingMaskIntoConstraints = false
            caption.text = title
            caption.textAlignment = .center
            caption.font = .systemFont(ofSize: 8.5, weight: .medium)
            addSubview(glyph)
            addSubview(caption)
            NSLayoutConstraint.activate([
                centeredGlyph,
                glyph.heightAnchor.constraint(lessThanOrEqualToConstant: WorkspaceBar.artworkHeight),
                glyph.centerXAnchor.constraint(equalTo: centerXAnchor),
                caption.leadingAnchor.constraint(equalTo: leadingAnchor),
                caption.trailingAnchor.constraint(equalTo: trailingAnchor),
                caption.topAnchor.constraint(equalTo: topAnchor, constant: WorkspaceBar.captionTop)
            ])
            setShowsCaption(false)
        }

        @available(*, unavailable)
        required init?(coder: NSCoder) { fatalError("Use the glyph initializer") }

        func setShowsCaption(_ shown: Bool) {
            centeredGlyph.constant = shown ? WorkspaceBar.artworkCenterOffset : 0
            caption.isHidden = !shown
        }
    }

    private static func trimmedGlyph(_ image: UIImage) -> UIImage {
        let sized = image.isSymbolImage
            ? image.withConfiguration(UIImage.SymbolConfiguration(pointSize: 17.5, weight: .medium))
            : image
        let bounds = CGSize(width: ceil(sized.size.width) + 4, height: ceil(sized.size.height) + 4)
        let rendered = UIGraphicsImageRenderer(size: bounds).image { _ in
            sized.withTintColor(.black, renderingMode: .alwaysOriginal).draw(at: CGPoint(x: 2, y: 2))
        }
        guard let bitmap = rendered.cgImage,
              let pixels = CGContext(data: nil, width: bitmap.width, height: bitmap.height, bitsPerComponent: 8,
                                     bytesPerRow: bitmap.width * 4, space: CGColorSpaceCreateDeviceRGB(),
                                     bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue),
              let data = pixels.data?.assumingMemoryBound(to: UInt8.self) else { return image }
        pixels.draw(bitmap, in: CGRect(x: 0, y: 0, width: bitmap.width, height: bitmap.height))
        // Measure the painted pixels so symbol padding cannot change the gap above a caption.
        var minX = bitmap.width, minY = bitmap.height, maxX = -1, maxY = -1
        for y in 0..<bitmap.height {
            for x in 0..<bitmap.width where data[y * pixels.bytesPerRow + x * 4 + 3] > 8 {
                minX = min(minX, x)
                maxX = max(maxX, x)
                minY = min(minY, y)
                maxY = max(maxY, y)
            }
        }
        guard maxX >= minX, maxY >= minY,
              let cropped = bitmap.cropping(to: CGRect(x: minX, y: minY, width: maxX - minX + 1, height: maxY - minY + 1))
        else { return image }
        return UIImage(cgImage: cropped, scale: rendered.scale, orientation: .up).withRenderingMode(.alwaysTemplate)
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
            UIGraphicsImageRenderer(size: CGSize(width: 20, height: 20)).image { context in
                context.cgContext.scaleBy(x: 20.0 / 22, y: 20.0 / 22)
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

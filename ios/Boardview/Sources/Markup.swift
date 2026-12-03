import PDFKit
import PencilKit
import UIKit
import UIKit.UIGestureRecognizerSubclass

struct BoardInkAnchor: Codable, Hashable {
    let x: CGFloat
    let y: CGFloat

    init(_ point: CGPoint) {
        x = point.x
        y = point.y
    }

    var point: CGPoint { CGPoint(x: x, y: y) }
}

/// Drawings belong to a library item and use a separate coordinate space
/// for each board side or PDF page.
final class MarkupDocument {
    private struct Layer {
        let drawing: PKDrawing
        let anchors: [BoardInkAnchor]?
    }

    private let itemID: UUID
    private var drawings: [String: Layer] = [:]
    private var undoStack: [[String: Layer]] = []
    private var redoStack: [[String: Layer]] = []
    private(set) var ready = false
    var onChange: ((MarkupCanvas?) -> Void)?
    var onError: ((String) -> Void)?

    var canUndo: Bool { !undoStack.isEmpty }
    var canRedo: Bool { !redoStack.isEmpty }
    var hasInk: Bool { !drawings.isEmpty }

    init(itemID: UUID) {
        self.itemID = itemID
    }

    func load(completion: ((Bool) -> Void)? = nil) {
        LibraryStore.shared.perform({ [itemID] in try $0.loadMarkup(in: itemID) }) { [weak self] result in
            guard let self else { return }
            do {
                let saved = try result.get()
                self.drawings = try Dictionary(uniqueKeysWithValues: saved.drawings.map { surface, data in
                    let drawing = try PKDrawing(data: data)
                    let anchors = saved.anchors[surface]
                    return (surface, Layer(drawing: drawing,
                                           anchors: anchors?.count == drawing.strokes.count ? anchors : nil))
                })
                self.ready = true
                self.onChange?(nil)
                completion?(true)
            } catch {
                self.onError?("The saved markup could not be read.")
                completion?(false)
            }
        }
    }

    func drawing(on surface: String) -> PKDrawing {
        drawings[surface]?.drawing ?? PKDrawing()
    }

    func anchors(on surface: String) -> [BoardInkAnchor]? {
        drawings[surface]?.anchors
    }

    func commit(_ drawing: PKDrawing, anchors: [BoardInkAnchor]? = nil, on surface: String, from canvas: MarkupCanvas) {
        guard ready else { return }
        remember()
        drawings[surface] = drawing.strokes.isEmpty ? nil : Layer(drawing: drawing, anchors: anchors)
        changed(from: canvas)
    }

    func clear() {
        guard hasInk else { return }
        remember()
        drawings.removeAll()
        changed()
    }

    func undo() {
        guard let previous = undoStack.popLast() else { return }
        redoStack.append(drawings)
        drawings = previous
        changed()
    }

    func redo() {
        guard let next = redoStack.popLast() else { return }
        undoStack.append(drawings)
        drawings = next
        changed()
    }

    private func remember() {
        undoStack.append(drawings)
        if undoStack.count > 40 { undoStack.removeFirst() }
        redoStack.removeAll()
    }

    private func changed(from canvas: MarkupCanvas? = nil) {
        let data = LibraryStore.StoredMarkup(drawings: drawings.mapValues { $0.drawing.dataRepresentation() },
                                             anchors: drawings.compactMapValues(\.anchors))
        LibraryStore.shared.perform({ [itemID] in try $0.saveMarkup(data, in: itemID) }) { [weak self] result in
            if case .failure = result { self?.onError?("The markup could not be saved.") }
        }
        onChange?(canvas)
    }
}

/// Observes Pencil contact without claiming the drawing gesture.
private final class PencilContact: UIGestureRecognizer {
    var onContact: (() -> Void)?

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent) {
        if touches.contains(where: { $0.type == .pencil }) { onContact?() }
    }

    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent) {
        if touches.contains(where: { $0.type == .pencil }) { onContact?() }
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent) { state = .failed }
    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent) { state = .failed }
    override func canPrevent(_ preventedGestureRecognizer: UIGestureRecognizer) -> Bool { false }
    override func canBePrevented(by preventingGestureRecognizer: UIGestureRecognizer) -> Bool { false }
}

final class MarkupTools: NSObject, PKToolPickerObserver {
    private let picker = PKToolPicker()
    private weak var activeCanvas: MarkupCanvas?
    private var expiry: DispatchWorkItem?
    private(set) var tool: PKTool = PKInkingTool(.pen, color: .systemPink, width: 4)
    var onToolChange: (() -> Void)?

    override init() {
        super.init()
        picker.addObserver(self)
        picker.showsDrawingPolicyControls = false
    }

    func useEraser(_ enabled: Bool) {
        tool = enabled ? PKEraserTool(.vector) : PKInkingTool(.pen, color: .systemPink, width: 4)
        activeCanvas?.tool = tool
        onToolChange?()
    }

    func pencilContact(on canvas: MarkupCanvas) {
        guard canvas.window != nil else { return }
        if activeCanvas !== canvas {
            hide()
            activeCanvas = canvas
            picker.setVisible(true, forFirstResponder: canvas)
            canvas.becomeFirstResponder()
        }
        expiry?.cancel()
        let expiry = DispatchWorkItem { [weak self] in self?.hide() }
        self.expiry = expiry
        DispatchQueue.main.asyncAfter(deadline: .now() + 5, execute: expiry)
    }

    func hide(_ canvas: MarkupCanvas? = nil) {
        if let canvas, activeCanvas !== canvas { return }
        expiry?.cancel()
        expiry = nil
        guard let activeCanvas else { return }
        picker.setVisible(false, forFirstResponder: activeCanvas)
        activeCanvas.resignFirstResponder()
        self.activeCanvas = nil
    }

    func toolPickerSelectedToolDidChange(_ toolPicker: PKToolPicker) {
        tool = toolPicker.selectedTool
        activeCanvas?.tool = tool
        onToolChange?()
    }
}

final class MarkupCanvas: PKCanvasView {
    private final class CanvasDelegate: NSObject, PKCanvasViewDelegate {
        weak var owner: MarkupCanvas?

        func canvasViewDidBeginUsingTool(_ canvasView: PKCanvasView) {
            owner?.pendingCommit?.cancel()
            owner?.usingTool = true
        }

        func canvasViewDidEndUsingTool(_ canvasView: PKCanvasView) {
            owner?.usingTool = false
            owner?.scheduleCommit()
        }

        func canvasViewDrawingDidChange(_ canvasView: PKCanvasView) {
            if owner?.usingTool == false { owner?.scheduleCommit() }
        }

        func canvasViewDidFinishRendering(_ canvasView: PKCanvasView) {
            owner?.onRendered?()
        }
    }

    private let markup: MarkupDocument
    private let tools: MarkupTools
    private let usesBoardViewport: Bool
    private let drawingsDelegate = CanvasDelegate()
    private var surface: String?
    private var projection = CGAffineTransform.identity
    private var boardLayout: BoardInkEditLayout?
    private var displayed: Data?
    private var pendingCommit: DispatchWorkItem?
    private(set) var usingTool = false
    private var pendingProjection: (surface: String, transform: CGAffineTransform)?
    private var editing = false
    var onStrokeSettled: (() -> Void)?
    var onRendered: (() -> Void)?
    var isFinishingStroke: Bool { usesBoardViewport && pendingCommit != nil }

    init(markup: MarkupDocument, tools: MarkupTools, usesBoardViewport: Bool = false) {
        self.markup = markup
        self.tools = tools
        self.usesBoardViewport = usesBoardViewport
        super.init(frame: .zero)
        backgroundColor = .clear
        isOpaque = false
        isScrollEnabled = false
        if usesBoardViewport {
            contentInsetAdjustmentBehavior = .never
            bounces = false
        }
        drawingPolicy = .anyInput
        drawingsDelegate.owner = self
        delegate = drawingsDelegate
        accessibilityLabel = "Markup Canvas"
        setEditing(false)
        let contact = PencilContact()
        contact.allowedTouchTypes = [NSNumber(value: UITouch.TouchType.pencil.rawValue)]
        contact.cancelsTouchesInView = false
        contact.onContact = { [weak self] in self?.registerPencilContact() }
        addGestureRecognizer(contact)
        let hover = UIHoverGestureRecognizer(target: self, action: #selector(hovered(_:)))
        hover.allowedTouchTypes = contact.allowedTouchTypes
        hover.cancelsTouchesInView = false
        addGestureRecognizer(hover)
        NotificationCenter.default.addObserver(self, selector: #selector(applicationWillLeave),
                                               name: UIApplication.willResignActiveNotification, object: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("Use init(markup:tools:)") }

    func project(_ surface: String, using transform: CGAffineTransform = .identity) {
        if usingTool || isFinishingStroke {
            pendingProjection = (surface, transform)
            return
        }
        guard self.surface != surface || projection != transform else { return }
        flush()
        self.surface = surface
        projection = transform
        refresh()
    }

    fileprivate func project(_ pose: BoardInkPose) {
        surface = pose.surface
        boardLayout = BoardInkEditLayout(pose: pose)
        refresh()
    }

    func refresh() {
        guard let surface else { return }
        pendingCommit?.cancel()
        pendingCommit = nil
        let saved = markup.drawing(on: surface)
        if let boardLayout {
            drawing = boardLayout.project(saved, anchors: markup.anchors(on: surface))
        } else {
            drawing = saved.transformed(using: projection)
        }
        displayed = drawing.dataRepresentation()
    }

    func setEditing(_ editing: Bool) {
        if !editing {
            flush()
            tools.hide(self)
            usingTool = false
            if let pendingProjection {
                self.pendingProjection = nil
                project(pendingProjection.surface, using: pendingProjection.transform)
            }
        }
        self.editing = editing
        isUserInteractionEnabled = editing
        tool = tools.tool
    }

    func selectTool() { tool = tools.tool }

    func flush() {
        pendingCommit?.cancel()
        pendingCommit = nil
        guard editing, markup.ready, let surface else { return }
        let snapshot = drawing.dataRepresentation()
        guard snapshot != displayed else { return }
        displayed = snapshot
        if let boardLayout {
            let saved = boardLayout.save(drawing)
            markup.commit(saved.drawing, anchors: saved.anchors, on: surface, from: self)
        } else {
            markup.commit(drawing.transformed(using: projection.inverted()), on: surface, from: self)
        }
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        if window == nil { tools.hide(self) }
    }

    override func layoutSubviews() {
        if usesBoardViewport && contentSize != bounds.size { contentSize = bounds.size }
        super.layoutSubviews()
    }

    private func scheduleCommit() {
        guard editing else { return }
        pendingCommit?.cancel()
        let commit = DispatchWorkItem { [weak self] in
            guard let self else { return }
            self.flush()
            if let pending = self.pendingProjection {
                self.pendingProjection = nil
                self.project(pending.surface, using: pending.transform)
            }
            self.onStrokeSettled?()
        }
        pendingCommit = commit
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.12, execute: commit)
    }

    private func registerPencilContact() {
        if editing { tools.pencilContact(on: self) }
    }

    @objc private func hovered(_ gesture: UIHoverGestureRecognizer) {
        if gesture.state == .began || gesture.state == .changed { registerPencilContact() }
    }

    @objc private func applicationWillLeave() {
        flush()
        tools.hide(self)
    }
}

final class MarkupToolbar: UIStackView {
    private let pen = UIButton(type: .system)
    private let eraser = UIButton(type: .system)
    private let undo = UIButton(type: .system)
    private let redo = UIButton(type: .system)
    private let clear = UIButton(type: .system)
    private let done = UIButton(type: .system)
    var onEdit: ((Bool) -> Void)?
    var onUndo: (() -> Void)?
    var onRedo: (() -> Void)?
    var onClear: (() -> Void)?
    var onDone: (() -> Void)?

    init() {
        super.init(frame: .zero)
        spacing = 4
        alignment = .center
        distribution = .fillEqually
        isLayoutMarginsRelativeArrangement = true
        layoutMargins = UIEdgeInsets(top: 2, left: 4, bottom: 2, right: 4)
        backgroundColor = .secondarySystemBackground
        layer.cornerRadius = 13
        configure(pen, "pencil.tip", "Pen") { [weak self] in self?.onEdit?(false) }
        configure(eraser, "eraser", "Eraser") { [weak self] in self?.onEdit?(true) }
        configure(undo, "arrow.uturn.backward", "Undo Markup") { [weak self] in self?.onUndo?() }
        configure(redo, "arrow.uturn.forward", "Redo Markup") { [weak self] in self?.onRedo?() }
        configure(clear, "trash", "Clear All Markup") { [weak self] in self?.onClear?() }
        configure(done, "checkmark", "Done Marking Up") { [weak self] in self?.onDone?() }
    }

    @available(*, unavailable)
    required init(coder: NSCoder) { fatalError("Use init()") }

    func update(_ markup: MarkupDocument, tools: MarkupTools) {
        undo.isEnabled = markup.canUndo
        redo.isEnabled = markup.canRedo
        clear.isEnabled = markup.hasInk
        pen.isSelected = tools.tool is PKInkingTool
        eraser.isSelected = tools.tool is PKEraserTool
        pen.backgroundColor = pen.isSelected ? tintColor.withAlphaComponent(0.17) : .clear
        eraser.backgroundColor = eraser.isSelected ? tintColor.withAlphaComponent(0.17) : .clear
    }

    private func configure(_ button: UIButton, _ symbol: String, _ label: String, action: @escaping () -> Void) {
        button.setImage(UIImage(systemName: symbol), for: .normal)
        button.accessibilityLabel = label
        button.layer.cornerRadius = 9
        button.addAction(UIAction { _ in action() }, for: .touchUpInside)
        addArrangedSubview(button)
        button.widthAnchor.constraint(greaterThanOrEqualToConstant: 38).isActive = true
        button.heightAnchor.constraint(equalToConstant: 42).isActive = true
    }
}

final class PDFMarkupPages: NSObject {
    let markup: MarkupDocument
    let tools = MarkupTools()
    private var canvases: [Int: MarkupCanvas] = [:]
    private(set) var editing = false

    init(markup: MarkupDocument) {
        self.markup = markup
    }

    func setEditing(_ editing: Bool) {
        self.editing = editing
        for canvas in canvases.values { canvas.setEditing(editing) }
    }

    func refresh(except source: MarkupCanvas?) {
        for canvas in canvases.values where canvas !== source { canvas.refresh() }
    }

    func selectTool() {
        for canvas in canvases.values { canvas.selectTool() }
    }

    func flush() {
        for canvas in canvases.values { canvas.flush() }
    }
}

@available(iOS 16.0, *)
extension PDFMarkupPages: PDFPageOverlayViewProvider {
    func pdfView(_ view: PDFView, overlayViewFor page: PDFPage) -> UIView? {
        guard let index = view.document?.index(for: page), index != NSNotFound else { return nil }
        if let canvas = canvases[index] { return canvas }
        let canvas = MarkupCanvas(markup: markup, tools: tools)
        canvas.project("page-\(index)")
        canvas.setEditing(editing)
        canvases[index] = canvas
        return canvas
    }

    func pdfView(_ view: PDFView, willEndDisplayingOverlayView overlayView: UIView, for page: PDFPage) {
        guard let index = view.document?.index(for: page) else { return }
        canvases.removeValue(forKey: index)?.setEditing(false)
    }
}

extension UIViewController {
    func confirmClearMarkup(_ message: String, action: @escaping () -> Void) {
        let alert = UIAlertController(title: "Clear All Markup?", message: message, preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: "Cancel", style: .cancel))
        alert.addAction(UIAlertAction(title: "Clear All Markup", style: .destructive) { _ in action() })
        present(alert, animated: true)
    }
}

fileprivate struct BoardInkPose: Equatable {
    let surface: String
    let projection: CGAffineTransform
    let rotation: CGFloat

    var zoom: CGFloat { hypot(projection.a, projection.b) }

    func transform(at anchor: BoardInkAnchor) -> CGAffineTransform {
        // Follow the board at the anchor, and preserve the handwriting's
        // orientation as each face is flipped or mirrored.
        let scale = zoom
        let x = surface == "bottom" ? -scale : scale
        let cosine = cos(rotation)
        let sine = sin(rotation)
        let linear = CGAffineTransform(a: x * cosine, b: x * sine,
                                       c: -scale * sine, d: scale * cosine, tx: 0, ty: 0)
        let destination = anchor.point.applying(projection)
        let origin = anchor.point.applying(linear)
        return linear.concatenating(CGAffineTransform(translationX: destination.x - origin.x,
                                                     y: destination.y - origin.y))
    }
}

private enum BoardInkGrouping {
    static func nearby(to bounds: CGRect, in groups: [BoardInkAnchor: CGRect], zoom: CGFloat)
        -> BoardInkAnchor? {
        let margin = max(12 * zoom, 8)
        let center = CGPoint(x: bounds.midX, y: bounds.midY)
        func distance(_ group: CGRect) -> CGFloat {
            let dx = max(group.minX - center.x, center.x - group.maxX, 0)
            let dy = max(group.minY - center.y, center.y - group.maxY, 0)
            return hypot(dx, dy)
        }
        return groups.filter { $0.value.insetBy(dx: -margin, dy: -margin).intersects(bounds) }
            .min {
                let lhs = distance($0.value)
                let rhs = distance($1.value)
                if lhs != rhs { return lhs < rhs }
                if $0.key.x != $1.key.x { return $0.key.x < $1.key.x }
                return $0.key.y < $1.key.y
            }?.key
    }

    static func anchors(for strokes: [PKStroke], saved: [BoardInkAnchor]?) -> [BoardInkAnchor] {
        if let saved { return saved }
        // Older drawings contain strokes in board coordinates without anchors.
        var groups: [BoardInkAnchor: CGRect] = [:]
        return strokes.map { stroke in
            let bounds = stroke.renderBounds
            let anchor = nearby(to: bounds, in: groups, zoom: 1)
                ?? BoardInkAnchor(CGPoint(x: bounds.midX, y: bounds.midY))
            groups[anchor] = groups[anchor, default: .null].union(bounds)
            return anchor
        }
    }
}

private final class BoardInkEditLayout {
    private let pose: BoardInkPose
    private var existing: [Date: BoardInkAnchor] = [:]
    private var rendered: [BoardInkAnchor: CGRect] = [:]

    init(pose: BoardInkPose) { self.pose = pose }

    func project(_ drawing: PKDrawing, anchors saved: [BoardInkAnchor]?) -> PKDrawing {
        existing.removeAll()
        rendered.removeAll()
        let strokes = drawing.strokes
        let anchors = BoardInkGrouping.anchors(for: strokes, saved: saved)
        return PKDrawing(strokes: zip(strokes, anchors).flatMap { stroke, anchor in
            let projected = PKDrawing(strokes: [stroke]).transformed(using: pose.transform(at: anchor))
            for stroke in projected.strokes { track(stroke, at: anchor) }
            return projected.strokes
        })
    }

    func save(_ drawing: PKDrawing) -> (drawing: PKDrawing, anchors: [BoardInkAnchor]) {
        let previous = existing
        existing.removeAll()
        rendered.removeAll()
        let visible = drawing.strokes
        // The path creation date also identifies fragments left by the eraser.
        for stroke in visible {
            if let anchor = previous[stroke.path.creationDate] { track(stroke, at: anchor) }
        }
        let inverse = pose.projection.inverted()
        var strokes: [PKStroke] = []
        var anchors: [BoardInkAnchor] = []
        for stroke in visible {
            let bounds = stroke.renderBounds
            let anchor = existing[stroke.path.creationDate]
                ?? BoardInkGrouping.nearby(to: bounds, in: rendered, zoom: pose.zoom)
                ?? BoardInkAnchor(CGPoint(x: bounds.midX, y: bounds.midY).applying(inverse))
            let saved = PKDrawing(strokes: [stroke]).transformed(using: pose.transform(at: anchor).inverted())
            strokes.append(contentsOf: saved.strokes)
            anchors.append(contentsOf: repeatElement(anchor, count: saved.strokes.count))
            track(stroke, at: anchor)
        }
        return (PKDrawing(strokes: strokes), anchors)
    }

    private func track(_ stroke: PKStroke, at anchor: BoardInkAnchor) {
        existing[stroke.path.creationDate] = anchor
        rendered[anchor] = rendered[anchor, default: .null].union(stroke.renderBounds)
    }
}

/// Displays a board-space image of committed ink. Camera changes transform
/// the layer directly, independently of PencilKit's editable canvas tiles.
private final class BoardInkSurface {
    private final class InkImage {
        let anchor: BoardInkAnchor
        let drawing: PKDrawing
        let bounds: CGRect
        let layer = CALayer()
        var imageScale: CGFloat = 0

        init(anchor: BoardInkAnchor, drawing: PKDrawing) {
            self.anchor = anchor
            self.drawing = drawing
            bounds = drawing.bounds.integral.insetBy(dx: -2, dy: -2)
            layer.anchorPoint = .zero
            layer.bounds = CGRect(origin: .zero, size: bounds.size)
        }
    }

    let layer = CALayer()
    private let markup: MarkupDocument
    private var pose: BoardInkPose?
    private var images: [InkImage] = []
    private var visible = true
    private var needsImage = true

    init(markup: MarkupDocument) {
        self.markup = markup
        layer.anchorPoint = .zero
        layer.isHidden = true
    }

    func show(_ pose: BoardInkPose?) {
        if self.pose?.surface != pose?.surface { needsImage = true }
        self.pose = pose
        update()
    }

    func setVisible(_ visible: Bool) {
        self.visible = visible
        update()
    }

    func drawingChanged() {
        needsImage = true
        update()
    }

    private func update() {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }
        guard visible, let pose else {
            layer.isHidden = true
            return
        }
        if needsImage {
            let strokes = markup.drawing(on: pose.surface).strokes
            let anchors = BoardInkGrouping.anchors(for: strokes, saved: markup.anchors(on: pose.surface))
            var groups: [BoardInkAnchor: [PKStroke]] = [:]
            var order: [BoardInkAnchor] = []
            for (stroke, anchor) in zip(strokes, anchors) {
                if groups[anchor] == nil { order.append(anchor) }
                groups[anchor, default: []].append(stroke)
            }
            images.forEach { $0.layer.removeFromSuperlayer() }
            images = order.compactMap { anchor in
                let drawing = PKDrawing(strokes: groups[anchor] ?? [])
                guard !drawing.bounds.isEmpty else { return nil }
                return InkImage(anchor: anchor, drawing: drawing)
            }
            images.forEach { layer.addSublayer($0.layer) }
            needsImage = false
        }

        let area = images.reduce(CGFloat.zero) { $0 + $1.bounds.width * $1.bounds.height }
        let scale = min(sqrt(8_000_000 / max(1, area)), pose.zoom * max(2, layer.contentsScale))
        for image in images {
            let target = min(scale, 4096 / max(image.bounds.width, image.bounds.height))
            if target > image.imageScale * 1.5 || target < image.imageScale / 3 {
                image.imageScale = target
                image.layer.contents = image.drawing.image(from: image.bounds, scale: target).cgImage
            }
            let transform = pose.transform(at: image.anchor)
            image.layer.position = image.bounds.origin.applying(transform)
            image.layer.setAffineTransform(CGAffineTransform(a: transform.a, b: transform.b,
                                                             c: transform.c, d: transform.d, tx: 0, ty: 0))
        }
        layer.isHidden = images.isEmpty
    }
}

final class BoardMarkupOverlay: UIView, UIGestureRecognizerDelegate {
    let markup: MarkupDocument
    private let tools = MarkupTools()
    private let toolbar = MarkupToolbar()
    private let sidePicker = UISegmentedControl(items: ["Top", "Bottom"])
    private let ink = UIView()
    private let inkMask = CAShapeLayer()
    private let primaryInk: BoardInkSurface
    private let secondaryInk: BoardInkSurface
    private var canvas: MarkupCanvas?
    private var pose: BoardInkPose?
    private var bottomPose: BoardInkPose?
    private var editorPose: BoardInkPose?
    private var pendingEditor: DispatchWorkItem?
    private var navigationGestures: Set<ObjectIdentifier> = []
    private var editing = false
    private var occlusions: [CGRect] = []
    private var editingPose: BoardInkPose? {
        sidePicker.selectedSegmentIndex == 1 ? bottomPose ?? pose : pose
    }
    var onEditingChanged: ((Bool) -> Void)?
    var onNavigate: ((CGPoint, CGPoint, CGFloat) -> Void)?
    var drawWithFinger = false {
        didSet { canvas?.drawingPolicy = drawWithFinger ? .anyInput : .pencilOnly }
    }

    init(markup: MarkupDocument, presenter: UIViewController) {
        self.markup = markup
        primaryInk = BoardInkSurface(markup: markup)
        secondaryInk = BoardInkSurface(markup: markup)
        super.init(frame: .zero)
        clipsToBounds = true
        backgroundColor = .clear
        ink.translatesAutoresizingMaskIntoConstraints = false
        toolbar.translatesAutoresizingMaskIntoConstraints = false
        sidePicker.translatesAutoresizingMaskIntoConstraints = false
        sidePicker.selectedSegmentIndex = 0
        sidePicker.accessibilityLabel = "Markup Side"
        sidePicker.backgroundColor = .secondarySystemBackground
        sidePicker.addAction(UIAction { [weak self] _ in
            self?.updateEditorAfterNavigation()
        }, for: .valueChanged)
        addSubview(ink)
        ink.layer.addSublayer(primaryInk.layer)
        ink.layer.addSublayer(secondaryInk.layer)
        addSubview(toolbar)
        addSubview(sidePicker)
        NSLayoutConstraint.activate([
            ink.topAnchor.constraint(equalTo: topAnchor),
            ink.bottomAnchor.constraint(equalTo: bottomAnchor),
            ink.leadingAnchor.constraint(equalTo: leadingAnchor),
            ink.trailingAnchor.constraint(equalTo: trailingAnchor),
            toolbar.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -12),
            toolbar.centerXAnchor.constraint(equalTo: centerXAnchor),
            sidePicker.bottomAnchor.constraint(equalTo: toolbar.topAnchor, constant: -6),
            sidePicker.centerXAnchor.constraint(equalTo: toolbar.centerXAnchor),
            sidePicker.widthAnchor.constraint(greaterThanOrEqualToConstant: 160),
            sidePicker.heightAnchor.constraint(greaterThanOrEqualToConstant: 40)
        ])
        toolbar.onEdit = { [weak self] eraser in
            self?.tools.useEraser(eraser)
            self?.canvas?.selectTool()
        }
        toolbar.onUndo = { [weak self] in self?.canvas?.flush(); self?.markup.undo() }
        toolbar.onRedo = { [weak self] in self?.canvas?.flush(); self?.markup.redo() }
        toolbar.onClear = { [weak self, weak presenter] in
            self?.canvas?.flush()
            presenter?.confirmClearMarkup("Clear handwritten markup from both sides of this board?") { [weak self] in
                self?.markup.clear()
            }
        }
        toolbar.onDone = { [weak self] in self?.setEditing(false) }
        markup.onError = { [weak presenter] in presenter?.showWorkspaceError($0) }
        markup.onChange = { [weak self] source in
            guard let self else { return }
            if source !== self.canvas { self.canvas?.refresh() }
            self.primaryInk.drawingChanged()
            self.secondaryInk.drawingChanged()
            self.toolbar.update(self.markup, tools: self.tools)
        }
        tools.onToolChange = { [weak self] in
            guard let self else { return }
            self.toolbar.update(self.markup, tools: self.tools)
        }
        let pan = UIPanGestureRecognizer(target: self, action: #selector(panBoard(_:)))
        pan.maximumNumberOfTouches = 1
        let pinch = UIPinchGestureRecognizer(target: self, action: #selector(zoomBoard(_:)))
        for gesture in [pan, pinch] {
            gesture.allowedTouchTypes = [NSNumber(value: UITouch.TouchType.direct.rawValue)]
            gesture.delegate = self
            ink.addGestureRecognizer(gesture)
        }
        setEditing(false)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("Use init(markup:presenter:)") }

    func setEditing(_ editing: Bool) {
        toolbar.isHidden = !editing
        sidePicker.isHidden = !editing || bottomPose == nil
        isUserInteractionEnabled = editing
        toolbar.update(markup, tools: tools)
        guard self.editing != editing else { return }
        self.editing = editing
        if editing {
            showEditor()
        } else {
            pendingEditor?.cancel()
            navigationGestures.removeAll()
            removeEditor()
        }
        onEditingChanged?(editing)
    }

    func show(_ surface: String, in frame: CGRect, projection: CGAffineTransform,
              secondProjection: CGAffineTransform?, rotation: CGFloat, occlusions: [CGRect]) {
        self.frame = frame
        let newPose = BoardInkPose(surface: surface, projection: projection, rotation: rotation)
        let newBottom = secondProjection.map { BoardInkPose(surface: "bottom", projection: $0, rotation: rotation) }
        primaryInk.show(newPose)
        secondaryInk.show(newBottom)
        if newPose != pose || newBottom != bottomPose {
            pose = newPose
            bottomPose = newBottom
            if newBottom == nil { sidePicker.selectedSegmentIndex = surface == "bottom" ? 1 : 0 }
            sidePicker.isHidden = !editing || newBottom == nil
            updateEditorAfterNavigation()
        }
        if self.occlusions != occlusions {
            self.occlusions = occlusions
            setNeedsLayout()
        }
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        guard !occlusions.isEmpty else {
            ink.layer.mask = nil
            return
        }
        // Subtract each control from the visible rectangles so overlapping
        // controls still create a single masked area.
        var visible = [ink.bounds]
        for occlusion in occlusions {
            visible = visible.flatMap { rect -> [CGRect] in
                let covered = rect.intersection(occlusion)
                guard !covered.isNull, !covered.isEmpty else { return [rect] }
                return [
                    CGRect(x: rect.minX, y: rect.minY, width: rect.width, height: covered.minY - rect.minY),
                    CGRect(x: rect.minX, y: covered.maxY, width: rect.width, height: rect.maxY - covered.maxY),
                    CGRect(x: rect.minX, y: covered.minY, width: covered.minX - rect.minX, height: covered.height),
                    CGRect(x: covered.maxX, y: covered.minY, width: rect.maxX - covered.maxX, height: covered.height)
                ].filter { !$0.isEmpty }
            }
        }
        let path = CGMutablePath()
        path.addRects(visible)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        inkMask.frame = ink.bounds
        inkMask.path = path
        ink.layer.mask = inkMask
        CATransaction.commit()
    }

    override func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
        editing && !drawWithFinger && canvas?.usingTool != true && canvas?.isFinishingStroke != true
    }

    @objc private func panBoard(_ gesture: UIPanGestureRecognizer) {
        guard trackNavigation(gesture) else { return }
        let delta = gesture.translation(in: self)
        gesture.setTranslation(.zero, in: self)
        onNavigate?(gesture.location(in: self), delta, 1)
    }

    @objc private func zoomBoard(_ gesture: UIPinchGestureRecognizer) {
        guard trackNavigation(gesture) else { return }
        onNavigate?(gesture.location(in: self), .zero, gesture.scale)
        gesture.scale = 1
    }

    private func trackNavigation(_ gesture: UIGestureRecognizer) -> Bool {
        let id = ObjectIdentifier(gesture)
        switch gesture.state {
        case .began:
            navigationGestures.insert(id)
            updateEditorAfterNavigation()
            return true
        case .changed:
            return true
        case .ended, .cancelled, .failed:
            navigationGestures.remove(id)
            updateEditorAfterNavigation()
            return false
        default:
            return false
        }
    }

    private func updateEditorAfterNavigation() {
        guard editing, canvas?.usingTool != true, canvas?.isFinishingStroke != true else { return }
        guard editorPose != editingPose || !navigationGestures.isEmpty else { return }
        pendingEditor?.cancel()
        removeEditor()
        guard navigationGestures.isEmpty else { return }
        // Wait for the last WebKit camera update before attaching a new input canvas.
        let work = DispatchWorkItem { [weak self] in self?.showEditor() }
        pendingEditor = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.08, execute: work)
    }

    private func removeEditor() {
        canvas?.setEditing(false)
        canvas?.removeFromSuperview()
        canvas = nil
        editorPose = nil
        primaryInk.setVisible(true)
        secondaryInk.setVisible(true)
    }

    private func showEditor() {
        guard editing, navigationGestures.isEmpty, let pose = editingPose, canvas == nil else { return }
        let displayedInk = pose == bottomPose ? secondaryInk : primaryInk
        let editor = MarkupCanvas(markup: markup, tools: tools, usesBoardViewport: true)
        editor.drawingPolicy = drawWithFinger ? .anyInput : .pencilOnly
        editor.frame = ink.bounds
        editor.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        canvas = editor
        editorPose = pose
        ink.addSubview(editor)
        editor.onRendered = { [weak self, weak editor, weak displayedInk] in
            guard let self, let editor, self.canvas === editor, self.editingPose == pose else { return }
            displayedInk?.setVisible(false)
        }
        editor.onStrokeSettled = { [weak self] in self?.updateEditorAfterNavigation() }
        editor.project(pose)
        // An empty canvas may not need a separate rendering pass.
        if editor.drawing.strokes.isEmpty { displayedInk.setVisible(false) }
        editor.setEditing(true)
    }
}

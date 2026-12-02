import PDFKit
import PencilKit
import UIKit
import UIKit.UIGestureRecognizerSubclass

/// Drawings belong to a library item and use a separate coordinate space
/// for each board side or PDF page.
final class MarkupDocument {
    private let itemID: UUID
    private var drawings: [String: PKDrawing] = [:]
    private var undoStack: [[String: PKDrawing]] = []
    private var redoStack: [[String: PKDrawing]] = []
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
                self.drawings = try result.get().mapValues { try PKDrawing(data: $0) }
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
        drawings[surface] ?? PKDrawing()
    }

    func commit(_ drawing: PKDrawing, on surface: String, from canvas: MarkupCanvas) {
        guard ready else { return }
        remember()
        drawings[surface] = drawing.strokes.isEmpty ? nil : drawing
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
        let data = drawings.mapValues { $0.dataRepresentation() }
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
    }

    private let markup: MarkupDocument
    private let tools: MarkupTools
    private let drawingsDelegate = CanvasDelegate()
    private var surface: String?
    private var projection = CGAffineTransform.identity
    private var displayed: Data?
    private var pendingCommit: DispatchWorkItem?
    private var usingTool = false
    private var editing = false

    init(markup: MarkupDocument, tools: MarkupTools) {
        self.markup = markup
        self.tools = tools
        super.init(frame: .zero)
        backgroundColor = .clear
        isOpaque = false
        isScrollEnabled = false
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
        guard self.surface != surface || projection != transform else { return }
        flush()
        self.surface = surface
        projection = transform
        refresh()
    }

    func refresh() {
        guard let surface else { return }
        pendingCommit?.cancel()
        let projected = markup.drawing(on: surface).transformed(using: projection)
        displayed = projected.dataRepresentation()
        drawing = projected
    }

    func setEditing(_ editing: Bool) {
        if !editing {
            flush()
            tools.hide(self)
            usingTool = false
        }
        self.editing = editing
        isUserInteractionEnabled = editing
        tool = tools.tool
    }

    func selectTool() { tool = tools.tool }

    func flush() {
        pendingCommit?.cancel()
        guard editing, markup.ready, let surface else { return }
        let snapshot = drawing.dataRepresentation()
        guard snapshot != displayed else { return }
        displayed = snapshot
        markup.commit(drawing.transformed(using: projection.inverted()), on: surface, from: self)
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        if window == nil { tools.hide(self) }
    }

    private func scheduleCommit() {
        guard editing else { return }
        pendingCommit?.cancel()
        let commit = DispatchWorkItem { [weak self] in self?.flush() }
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

final class BoardMarkupOverlay: UIView {
    let markup: MarkupDocument
    private let tools = MarkupTools()
    private let toolbar = MarkupToolbar()
    private let canvas: MarkupCanvas

    init(markup: MarkupDocument, presenter: UIViewController) {
        self.markup = markup
        canvas = MarkupCanvas(markup: markup, tools: tools)
        super.init(frame: .zero)
        clipsToBounds = true
        backgroundColor = .clear
        canvas.translatesAutoresizingMaskIntoConstraints = false
        toolbar.translatesAutoresizingMaskIntoConstraints = false
        addSubview(canvas)
        addSubview(toolbar)
        NSLayoutConstraint.activate([
            canvas.topAnchor.constraint(equalTo: topAnchor),
            canvas.bottomAnchor.constraint(equalTo: bottomAnchor),
            canvas.leadingAnchor.constraint(equalTo: leadingAnchor),
            canvas.trailingAnchor.constraint(equalTo: trailingAnchor),
            toolbar.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -12),
            toolbar.centerXAnchor.constraint(equalTo: centerXAnchor)
        ])
        toolbar.onEdit = { [weak self] eraser in
            self?.tools.useEraser(eraser)
            self?.canvas.selectTool()
        }
        toolbar.onUndo = { [weak self] in self?.canvas.flush(); self?.markup.undo() }
        toolbar.onRedo = { [weak self] in self?.canvas.flush(); self?.markup.redo() }
        toolbar.onClear = { [weak self, weak presenter] in
            self?.canvas.flush()
            presenter?.confirmClearMarkup("Clear handwritten markup from both sides of this board?") { [weak self] in
                self?.markup.clear()
            }
        }
        toolbar.onDone = { [weak self] in self?.setEditing(false) }
        markup.onError = { [weak presenter] in presenter?.showWorkspaceError($0) }
        markup.onChange = { [weak self] source in
            guard let self else { return }
            if source !== self.canvas { self.canvas.refresh() }
            self.toolbar.update(self.markup, tools: self.tools)
        }
        tools.onToolChange = { [weak self] in
            guard let self else { return }
            self.toolbar.update(self.markup, tools: self.tools)
        }
        setEditing(false)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("Use init(markup:presenter:)") }

    func setEditing(_ editing: Bool) {
        canvas.setEditing(editing)
        toolbar.isHidden = !editing
        isUserInteractionEnabled = editing
        toolbar.update(markup, tools: tools)
    }

    func show(_ surface: String, in frame: CGRect, projection: CGAffineTransform) {
        self.frame = frame
        canvas.project(surface, using: projection)
    }
}

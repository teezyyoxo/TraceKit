import PDFKit
import UIKit
import Vision

final class SchematicViewController: UIViewController, UIGestureRecognizerDelegate {
    private struct PinReference: Equatable {
        let component: BoardIdentifier
        let net: BoardIdentifier
        let name: String
    }

    private struct ReferenceHit {
        let page: PDFPage
        let bounds: CGRect
        let label: String
        let selection: PDFSelection?
        let distance: CGFloat
    }

    private var item: LibraryItem
    private var board: LibraryItem?
    private var reference: BoardIdentifier?
    private var fallback: BoardIdentifier?
    private let source: URL
    private let pdf = PDFView()
    private let textSearch = UISearchTextField()
    private let textSearchPanel = UIStackView()
    private let textSearchCount = UILabel()
    private let previousTextMatch = UIButton(type: .system)
    private let nextTextMatch = UIButton(type: .system)
    private var textSearchWork: BlockOperation?
    private var textSearchHits: [SchematicSearch.Hit] = []
    private var textSearchIndex = 0
    private static let searchQueue: OperationQueue = {
        let queue = OperationQueue()
        queue.name = "TraceKit.pdf-text-search"
        queue.maxConcurrentOperationCount = 1
        queue.qualityOfService = .userInitiated
        return queue
    }()
    private var pendingViewport: SchematicViewport?
    private var pendingLocation: SchematicLocation?
    private var applyingViewport = false
    private let dockHandle = UIButton(type: .system)
    private var dockSwipes: [UISwipeGestureRecognizer] = []
    private var dockDirection: UISwipeGestureRecognizer.Direction = .down
    private let pageLabel = UILabel()
    private let referenceLabel = UILabel()
    private let previousButton = UIButton(type: .system)
    private let nextButton = UIButton(type: .system)
    private let locate = UIButton(type: .system)
    private let pinLabel = UILabel()
    private let referenceScope = UISegmentedControl(items: ["Net", "Component"])
    private var linkedPin: PinReference?
    private let markupToolbar = MarkupToolbar()
    private var markupPages: PDFMarkupPages?
    private var markers: [(PDFPage, PDFAnnotation)] = []
    private var matches: [ReferenceHit] = []
    private var recognizedHighlights: [(PDFPage, PDFAnnotation)] = []
    private var matchIndex = 0
    private var searchID = UUID()
    private var tappedText: String?
    private var tappedLocation: SchematicLocation?
    private var pageText: [Int: NSString] = [:]
    private var ocrOperation: Operation?
    private var tapOperation: Operation?
    private var searchedReference: BoardIdentifier?
    private var isSearching = false
    var onShowOnBoard: ((String, SchematicLocation?) -> Void)?
    var onTapLabel: ((String, SchematicLocation) -> Bool)?
    var onReferenceShown: ((CrossReference) -> Void)?
    var onViewportChanged: (() -> Void)?
    var schematicID: UUID { item.id }
    var onDismissDock: (() -> Void)?
    var aliases: [SchematicAlias] { board?.schematicAliases ?? [] }

    init(item: LibraryItem, source: URL, board: LibraryItem? = nil) {
        self.item = item
        self.board = board
        self.source = source
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("Use init(item:source:)") }

    override func viewDidLoad() {
        super.viewDidLoad()
        title = item.name
        view.backgroundColor = .systemBackground
        pdf.backgroundColor = .secondarySystemBackground
        pdf.autoScales = true
        pdf.displayMode = .singlePageContinuous
        pdf.displayDirection = .vertical
        pdf.accessibilityLabel = "Schematic PDF"
        pdf.translatesAutoresizingMaskIntoConstraints = false

        pageLabel.font = .preferredFont(forTextStyle: .footnote)
        pageLabel.adjustsFontForContentSizeCategory = true
        pageLabel.textAlignment = .center
        pageLabel.numberOfLines = 0
        referenceLabel.font = .preferredFont(forTextStyle: .footnote)
        referenceLabel.adjustsFontForContentSizeCategory = true
        referenceLabel.textAlignment = .center
        referenceLabel.numberOfLines = 0
        pinLabel.font = .preferredFont(forTextStyle: .subheadline)
        pinLabel.adjustsFontForContentSizeCategory = true
        pinLabel.textAlignment = .center
        referenceScope.accessibilityLabel = "Pin schematic references"
        referenceScope.selectedSegmentIndex = 0
        referenceScope.addTarget(self, action: #selector(changeReferenceScope), for: .valueChanged)
        previousButton.setTitle("Previous", for: .normal)
        previousButton.addTarget(self, action: #selector(previousMatch), for: .touchUpInside)
        nextButton.setTitle("Next", for: .normal)
        nextButton.addTarget(self, action: #selector(nextMatch), for: .touchUpInside)
        locate.setTitle("Tap or Select a PDF Label", for: .normal)
        locate.addTarget(self, action: #selector(showOnBoard), for: .touchUpInside)
        let paging = UIStackView(arrangedSubviews: [previousButton, pageLabel, nextButton])
        paging.alignment = .center
        paging.spacing = 12
        let footer = UIStackView(arrangedSubviews: [markupToolbar, pinLabel, referenceScope, referenceLabel, paging, locate])
        footer.axis = .vertical
        footer.spacing = 3
        footer.translatesAutoresizingMaskIntoConstraints = false
        markupToolbar.isHidden = true
        previousButton.isHidden = reference == nil
        nextButton.isHidden = reference == nil
        referenceLabel.isHidden = reference == nil
        locate.isHidden = board == nil
        locate.isEnabled = false
        previousButton.isEnabled = false
        nextButton.isEnabled = false
        configureTextSearch()
        let body = UIStackView(arrangedSubviews: [textSearchPanel, pdf])
        body.axis = .vertical
        body.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(body)
        view.addSubview(footer)
        let pdfTop: NSLayoutYAxisAnchor
        if onDismissDock != nil {
            dockHandle.translatesAutoresizingMaskIntoConstraints = false
            dockHandle.accessibilityLabel = "Hide Schematic"
            dockHandle.accessibilityHint = "Swipe this handle toward the edge of the screen to hide the schematic."
            dockHandle.addTarget(self, action: #selector(dismissDock), for: .touchUpInside)
            view.addSubview(dockHandle)
            installDockGestures(on: dockHandle)
            setDockDirection(dockDirection)
            NSLayoutConstraint.activate([
                dockHandle.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor),
                dockHandle.leadingAnchor.constraint(equalTo: view.leadingAnchor),
                dockHandle.trailingAnchor.constraint(equalTo: view.trailingAnchor),
                dockHandle.heightAnchor.constraint(equalToConstant: 28)
            ])
            pdfTop = dockHandle.bottomAnchor
        } else {
            pdfTop = view.safeAreaLayoutGuide.topAnchor
        }
        NSLayoutConstraint.activate([
            body.topAnchor.constraint(equalTo: pdfTop),
            body.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            body.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            body.bottomAnchor.constraint(equalTo: footer.topAnchor),
            footer.leadingAnchor.constraint(equalTo: view.layoutMarginsGuide.leadingAnchor),
            footer.trailingAnchor.constraint(equalTo: view.layoutMarginsGuide.trailingAnchor),
            footer.bottomAnchor.constraint(equalTo: view.safeAreaLayoutGuide.bottomAnchor),
            pageLabel.heightAnchor.constraint(greaterThanOrEqualToConstant: 28)
        ])
        if board != nil { locate.heightAnchor.constraint(greaterThanOrEqualToConstant: 36).isActive = true }
        updateReferenceControls()
        if board != nil {
            let tap = UITapGestureRecognizer(target: self, action: #selector(tapPDF(_:)))
            tap.delegate = self
            tap.cancelsTouchesInView = false
            pdf.addGestureRecognizer(tap)
            NotificationCenter.default.addObserver(self, selector: #selector(selectionChanged),
                                                   name: .PDFViewSelectionChanged, object: pdf)
        }

        NotificationCenter.default.addObserver(self, selector: #selector(updatePageLabel),
                                               name: .PDFViewPageChanged, object: pdf)
        NotificationCenter.default.addObserver(self, selector: #selector(scheduleViewportSave),
                                               name: .PDFViewScaleChanged, object: pdf)
        if let document = PDFDocument(url: source), !document.isLocked, document.pageCount > 0 {
            if #available(iOS 16.0, *) { configureMarkup() }
            pdf.document = document
            updateMarkers()
            updatePageLabel()
            if reference != nil { loadReferences() }
        } else {
            pageLabel.text = "Schematic unavailable"
            navigationItem.rightBarButtonItems?.forEach { $0.isEnabled = $0.accessibilityLabel == "Close Library" }
        }
    }

    private func configureTextSearch() {
        textSearchPanel.axis = .vertical
        textSearchPanel.spacing = 2
        textSearchPanel.isLayoutMarginsRelativeArrangement = true
        textSearchPanel.directionalLayoutMargins = NSDirectionalEdgeInsets(top: 6, leading: 10, bottom: 4, trailing: 10)
        textSearchPanel.isHidden = true
        let searchHeight = textSearchPanel.heightAnchor.constraint(equalToConstant: 102)
        searchHeight.priority = .defaultHigh
        searchHeight.isActive = true
        textSearch.placeholder = "Find PDF text"
        textSearch.accessibilityLabel = "Find PDF text"
        textSearch.returnKeyType = .search
        textSearch.autocorrectionType = .no
        textSearch.autocapitalizationType = .none
        textSearch.addTarget(self, action: #selector(queryChanged), for: .editingChanged)
        textSearch.addTarget(self, action: #selector(submitTextSearch), for: .editingDidEndOnExit)

        let close = UIButton(type: .system)
        close.setImage(UIImage(systemName: "xmark"), for: .normal)
        close.accessibilityLabel = "Close PDF Search"
        close.addTarget(self, action: #selector(closeTextSearch), for: .touchUpInside)
        close.widthAnchor.constraint(equalToConstant: 44).isActive = true
        let input = UIStackView(arrangedSubviews: [textSearch, close])
        input.alignment = .fill
        input.heightAnchor.constraint(greaterThanOrEqualToConstant: 44).isActive = true
        textSearchCount.font = .preferredFont(forTextStyle: .footnote)
        textSearchCount.adjustsFontForContentSizeCategory = true
        textSearchCount.textAlignment = .center
        textSearchCount.accessibilityIdentifier = "PDF Search Result Count"
        for (button, title, symbol, action) in [
            (previousTextMatch, "Previous PDF Match", "chevron.up", #selector(previousPDFMatch)),
            (nextTextMatch, "Next PDF Match", "chevron.down", #selector(nextPDFMatch))
        ] {
            button.setImage(UIImage(systemName: symbol), for: .normal)
            button.accessibilityLabel = title
            button.addTarget(self, action: action, for: .touchUpInside)
            button.widthAnchor.constraint(equalToConstant: 44).isActive = true
            button.heightAnchor.constraint(greaterThanOrEqualToConstant: 44).isActive = true
        }
        let navigation = UIStackView(arrangedSubviews: [previousTextMatch, textSearchCount, nextTextMatch])
        navigation.alignment = .center
        textSearchPanel.addArrangedSubview(input)
        textSearchPanel.addArrangedSubview(navigation)
    }

    @objc private func openTextSearch() {
        guard pdf.document != nil else { return }
        if textSearchPanel.isHidden {
            setMarkupEditing(false)
            searchID = UUID()
            ocrOperation?.cancel()
            tapOperation?.cancel()
            isSearching = false
            textSearchPanel.isHidden = false
            runTextSearch()
        }
        textSearch.becomeFirstResponder()
    }

    @objc private func closeTextSearch() {
        guard !textSearchPanel.isHidden else { return }
        textSearchWork?.cancel()
        textSearch.resignFirstResponder()
        textSearchPanel.isHidden = true
        tappedText = nil
        tappedLocation = nil
        pdf.clearSelection()
        showHighlights(matches)
        if reference != nil {
            if matches.isEmpty { loadReferences() }
            else { updateMatchControls() }
        }
        updateBoardButton()
    }

    @objc private func queryChanged() { runTextSearch() }

    @objc private func submitTextSearch() {
        textSearch.resignFirstResponder()
    }

    private func runTextSearch() {
        textSearchWork?.cancel()
        textSearchHits = []
        textSearchIndex = 0
        showHighlights([])
        pdf.clearSelection()
        tappedText = nil
        tappedLocation = nil
        updateBoardButton()
        previousTextMatch.isEnabled = false
        nextTextMatch.isEnabled = false
        let query = (textSearch.text ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        textSearchCount.text = query.isEmpty ? "Search selectable text" : "Searching…"
        guard !query.isEmpty else { return }

        let work = BlockOperation()
        let source = self.source
        work.addExecutionBlock { [weak self, weak work] in
            guard let work, !work.isCancelled else { return }
            let result = SchematicSearch.find(query, in: source, cancelled: { work.isCancelled })
            DispatchQueue.main.async { [weak self, weak work] in
                guard let self, let work, self.textSearchWork === work, !work.isCancelled,
                      !self.textSearchPanel.isHidden else { return }
                self.textSearchHits = result.hits
                if result.hasText { self.revealTextMatch() }
                else { self.textSearchCount.text = "No selectable PDF text" }
                UIAccessibility.post(notification: .announcement, argument: self.textSearchCount.text)
            }
        }
        textSearchWork = work
        Self.searchQueue.addOperation(work)
    }

    private func revealTextMatch() {
        let count = textSearchHits.count
        previousTextMatch.isEnabled = textSearchIndex > 0
        nextTextMatch.isEnabled = textSearchIndex + 1 < count
        guard textSearchHits.indices.contains(textSearchIndex) else {
            textSearchCount.text = "No text matches"
            return
        }
        let hit = textSearchHits[textSearchIndex]
        let total = count == SchematicSearch.limit ? "\(count)+" : "\(count)"
        textSearchCount.text = "\(textSearchIndex + 1) of \(total) · Page \(hit.page + 1)"
        guard let page = pdf.document?.page(at: hit.page),
              let selection = page.selection(for: hit.range) else { return }
        showHighlights([ReferenceHit(page: page, bounds: selection.bounds(for: page),
                                     label: selection.string ?? "", selection: selection, distance: 0)])
        pdf.go(to: selection)
        tappedText = selection.string
        tappedLocation = location(on: page, bounds: selection.bounds(for: page))
        updateBoardButton()
    }

    @objc private func previousPDFMatch() {
        guard textSearchIndex > 0 else { return }
        textSearch.resignFirstResponder()
        textSearchIndex -= 1
        revealTextMatch()
    }

    @objc private func nextPDFMatch() {
        guard textSearchIndex + 1 < textSearchHits.count else { return }
        textSearch.resignFirstResponder()
        textSearchIndex += 1
        revealTextMatch()
    }

    private func location(on page: PDFPage, bounds: CGRect?) -> SchematicLocation? {
        guard let document = pdf.document else { return nil }
        let index = document.index(for: page)
        guard index >= 0, index < document.pageCount else { return nil }
        return SchematicLocation(documentID: item.id, pageIndex: index, bounds: bounds)
    }

    var viewport: SchematicViewport? {
        guard isViewLoaded, !applyingViewport, pendingViewport == nil,
              let page = pdf.currentDestination?.page ?? pdf.currentPage else { return nil }
        let bounds = pdf.currentDestination.map { CGRect(origin: $0.point, size: .zero) }
        guard let position = location(on: page, bounds: bounds) else { return nil }
        let fit = max(pdf.scaleFactorForSizeToFit, 0.001)
        let zoom = Double(pdf.scaleFactor / fit)
        guard zoom.isFinite, zoom > 0 else { return nil }
        return SchematicViewport(location: position, zoom: zoom)
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        applyPendingViewport()
    }

    func restoreViewport(_ state: SchematicViewport?) {
        guard let state, state.location.documentID == item.id else { return }
        pendingViewport = state
        if isViewLoaded { view.setNeedsLayout() }
    }

    func showLocation(_ location: SchematicLocation) {
        guard location.documentID == item.id else { return }
        loadViewIfNeeded()
        closeTextSearch()
        searchID = UUID()
        ocrOperation?.cancel()
        tapOperation?.cancel()
        isSearching = false
        matches = []
        reference = nil
        fallback = nil
        linkedPin = nil
        updateReferenceControls()
        showHighlights([])
        previousButton.isEnabled = false
        nextButton.isEnabled = false
        tappedText = nil
        tappedLocation = nil
        pdf.clearSelection()
        updateBoardButton()
        pendingViewport = nil
        pendingLocation = location
        applyPendingViewport()
    }

    private func applyPendingViewport() {
        guard pdf.bounds.width > 1, pdf.bounds.height > 1, let document = pdf.document else { return }
        guard let location = pendingLocation ?? pendingViewport?.location else { return }
        let saved = pendingViewport
        pendingLocation = nil
        pendingViewport = nil
        guard location.pageIndex >= 0, let page = document.page(at: location.pageIndex) else { return }

        applyingViewport = true
        if let saved, saved.zoom.isFinite, saved.zoom > 0 {
            let scale = CGFloat(saved.zoom) * pdf.scaleFactorForSizeToFit
            pdf.scaleFactor = min(pdf.maxScaleFactor, max(pdf.minScaleFactor, scale))
        }
        if let bounds = location.bounds, !bounds.isInfinite, !bounds.isNull {
            if bounds.isEmpty {
                pdf.go(to: PDFDestination(page: page, at: bounds.origin))
            } else {
                pdf.go(to: bounds, on: page)
                let selection = page.selection(for: bounds)
                showHighlights([ReferenceHit(page: page, bounds: bounds, label: selection?.string ?? "",
                                             selection: selection, distance: 0)])
                tappedText = selection?.string?.trimmingCharacters(in: .whitespacesAndNewlines)
                tappedLocation = location
                updateBoardButton()
            }
        } else {
            pdf.go(to: page)
        }
        applyingViewport = false
        if saved == nil { scheduleViewportSave() }
    }

    @objc private func scheduleViewportSave() {
        if pendingViewport == nil, !applyingViewport { onViewportChanged?() }
    }

    func installDockGestures(on header: UIView) {
        let swipe = UISwipeGestureRecognizer(target: self, action: #selector(dismissDock))
        swipe.direction = dockDirection
        header.addGestureRecognizer(swipe)
        dockSwipes.append(swipe)
    }

    func setDockDirection(_ direction: UISwipeGestureRecognizer.Direction) {
        dockDirection = direction
        dockSwipes.forEach { $0.direction = direction }
        let symbol = direction == .right ? "chevron.right" : "chevron.down"
        dockHandle.setImage(UIImage(systemName: symbol), for: .normal)
    }

    @objc private func dismissDock() {
        onDismissDock?()
    }

    func closeDockPreview() {
        searchID = UUID()
        textSearchWork?.cancel()
        ocrOperation?.cancel()
        tapOperation?.cancel()
        setMarkupEditing(false)
    }

    func showDiagnosticPage(_ number: Int) {
        loadViewIfNeeded()
        guard number > 0, number <= (pdf.document?.pageCount ?? 0) else {
            let alert = UIAlertController(title: "Page unavailable", message: "Check the bookmark against the paired schematic.", preferredStyle: .alert)
            alert.addAction(UIAlertAction(title: "OK", style: .default))
            present(alert, animated: true)
            return
        }
        showLocation(SchematicLocation(documentID: item.id, pageIndex: number - 1, bounds: nil))
    }

    func follow(_ identifier: BoardIdentifier, component: BoardIdentifier?, pin: String?) {
        let context = component.flatMap { component in
            pin.map { PinReference(component: component, net: identifier, name: $0) }
        }
        let searched = isViewLoaded && !textSearchPanel.isHidden
        if searched { closeTextSearch() }
        guard searched || context != linkedPin || (context == nil && identifier != reference) else { return }
        pendingLocation = nil
        linkedPin = context
        reference = identifier
        fallback = context?.component
        guard isViewLoaded else { return }
        setMarkupEditing(false)
        referenceScope.selectedSegmentIndex = 0
        updateReferenceControls()
        loadReferences()
    }

    @objc private func changeReferenceScope() {
        guard let linkedPin else { return }
        let showNet = referenceScope.selectedSegmentIndex == 0
        reference = showNet ? linkedPin.net : linkedPin.component
        fallback = showNet ? linkedPin.component : nil
        loadReferences()
    }

    private func updateReferenceControls() {
        pinLabel.isHidden = linkedPin == nil
        pinLabel.text = linkedPin.map { "\($0.component.value) · Pin \($0.name)" }
        referenceScope.isHidden = linkedPin == nil
        referenceLabel.isHidden = reference == nil
        previousButton.isHidden = reference == nil
        nextButton.isHidden = reference == nil
        let notes = UIBarButtonItem(title: "Notes", style: .plain, target: self, action: #selector(annotate))
        var actions = navigationItem.rightBarButtonItems?.filter { $0.accessibilityLabel == "Close Library" } ?? []
        let search = UIBarButtonItem(image: UIImage(systemName: "magnifyingglass"), style: .plain,
                                     target: self, action: #selector(openTextSearch))
        search.accessibilityLabel = "Find in Schematic"
        actions.append(search)
        actions.append(notes)
        if #available(iOS 16.0, *) {
            let markup = UIBarButtonItem(image: UIImage(systemName: "pencil.tip.crop.circle"), style: .plain,
                                         target: self, action: #selector(openMarkup))
            markup.accessibilityLabel = "Schematic Markup"
            actions.append(markup)
        }
        navigationItem.rightBarButtonItems = actions
        if reference != nil {
            navigationItem.rightBarButtonItems?.append(
                UIBarButtonItem(title: "Links", style: .plain, target: self, action: #selector(editLinks)))
        }
    }

    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer,
                           shouldRecognizeSimultaneouslyWith otherGestureRecognizer: UIGestureRecognizer) -> Bool {
        true
    }

    private var selectedLabel: String? {
        if let text = pdf.currentSelection?.string?.trimmingCharacters(in: .whitespacesAndNewlines),
           !text.isEmpty, text.count <= 160 { return text }
        return tappedText
    }

    @objc private func tapPDF(_ gesture: UITapGestureRecognizer) {
        guard textSearchPanel.isHidden, markupPages?.editing != true, let document = pdf.document,
              let page = pdf.page(for: gesture.location(in: pdf), nearest: false) else { return }
        tapOperation?.cancel()
        let location = gesture.location(in: pdf)
        let point = pdf.convert(location, to: page)
        tappedText = nil
        tappedLocation = nil
        if let text = page.string {
            let index = page.characterIndex(at: point)
            if let label = SchematicText.token(at: index, in: text as NSString),
               let range = SchematicText.matches(in: text as NSString, terms: [label])
                .first(where: { NSLocationInRange(index, $0) }), let selection = page.selection(for: range),
               selection.bounds(for: page).insetBy(dx: -2, dy: -2).contains(point) {
                let hit = ReferenceHit(page: page, bounds: selection.bounds(for: page), label: label,
                                       selection: selection, distance: .infinity)
                selectPDFLabel(hit)
                return
            }
        }
        updateBoardButton()
        let index = document.index(for: page)
        guard index < document.pageCount else { return }
        let margin = min(10, 6 / max(pdf.scaleFactor, 0.1))
        tapOperation = SchematicOCR.recognize(source, page: index) { [weak self, weak page] labels in
            guard let self, let page, self.markupPages?.editing != true else { return }
            let candidates = labels.filter { $0.bounds.insetBy(dx: -margin, dy: -margin).contains(point) }
            guard let label = candidates.min(by: {
                let left = $0.bounds, right = $1.bounds
                if left.contains(point) != right.contains(point) { return left.contains(point) }
                return left.width * left.height < right.width * right.height
            }) else { return }
            self.selectPDFLabel(ReferenceHit(page: page, bounds: label.bounds, label: label.text,
                                             selection: nil, distance: .infinity))
        }
    }

    private func selectPDFLabel(_ hit: ReferenceHit) {
        tappedText = hit.label
        tappedLocation = location(on: hit.page, bounds: hit.bounds)
        if let tappedLocation, onTapLabel?(hit.label, tappedLocation) == true {
            searchID = UUID()
            ocrOperation?.cancel()
            isSearching = false
            reference = nil
            linkedPin = nil
            updateReferenceControls()
            referenceLabel.text = "\(hit.label) · Shown on board"
            referenceLabel.isHidden = false
            showHighlights([hit])
            pdf.clearSelection()
        }
        updateBoardButton()
    }

    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        setMarkupEditing(false)
    }

    @available(iOS 16.0, *)
    private func configureMarkup() {
        let markup = MarkupDocument(itemID: item.id)
        let pages = PDFMarkupPages(markup: markup)
        markupPages = pages
        pdf.pageOverlayViewProvider = pages
        markup.onError = { [weak self] in self?.showWorkspaceError($0) }
        markup.onChange = { [weak self, weak pages] source in
            guard let self, let pages else { return }
            pages.refresh(except: source)
            self.markupToolbar.update(pages.markup, tools: pages.tools)
        }
        pages.tools.onToolChange = { [weak self, weak pages] in
            guard let self, let pages else { return }
            self.markupToolbar.update(pages.markup, tools: pages.tools)
        }
        markupToolbar.onEdit = { [weak pages] eraser in
            pages?.tools.useEraser(eraser)
            pages?.selectTool()
        }
        markupToolbar.onUndo = { [weak pages] in pages?.flush(); pages?.markup.undo() }
        markupToolbar.onRedo = { [weak pages] in pages?.flush(); pages?.markup.redo() }
        markupToolbar.onClear = { [weak self, weak pages] in
            pages?.flush()
            self?.confirmClearMarkup("Clear handwritten markup from every page of this schematic?") { [weak pages] in
                pages?.markup.clear()
            }
        }
        markupToolbar.onDone = { [weak self] in self?.setMarkupEditing(false) }
        markup.load()
    }

    @objc private func openMarkup() {
        guard let markupPages, markupPages.markup.ready else { return }
        setMarkupEditing(!markupPages.editing)
    }

    private func setMarkupEditing(_ editing: Bool) {
        guard #available(iOS 16.0, *), let markupPages, editing != markupPages.editing else { return }
        if editing {
            searchID = UUID()
            ocrOperation?.cancel()
            tapOperation?.cancel()
            isSearching = false
        }
        pdf.isInMarkupMode = editing
        markupPages.setEditing(editing)
        markupToolbar.isHidden = !editing
        markupToolbar.update(markupPages.markup, tools: markupPages.tools)
    }

    @objc private func selectionChanged() {
        updateBoardButton()
    }

    private func updateBoardButton() {
        let label = selectedLabel
        locate.isEnabled = label != nil
        locate.setTitle(label.map { "Show \($0) on Board" } ?? "Tap or Select a PDF Label", for: .normal)
        locate.titleLabel?.lineBreakMode = .byTruncatingTail
    }

    @objc private func showOnBoard() {
        guard let label = selectedLabel else { return }
        let selection = pdf.currentSelection
        let selectedLocation = selection?.pages.first.flatMap { page in
            location(on: page, bounds: selection?.bounds(for: page))
        }
        onShowOnBoard?(label, selectedLocation ?? tappedLocation)
    }

    private func loadReferences() {
        guard let reference, let document = pdf.document else { return }
        ocrOperation?.cancel()
        tapOperation?.cancel()
        matches.removeAll()
        showHighlights([])
        pdf.clearSelection()
        tappedText = nil
        tappedLocation = nil
        updateBoardButton()
        matchIndex = 0
        searchID = UUID()
        referenceLabel.text = "Finding \(reference.value)…"
        previousButton.isEnabled = false
        nextButton.isEnabled = false
        isSearching = true
        find(reference, in: document)
    }

    private func find(_ identifier: BoardIdentifier, in document: PDFDocument) {
        searchedReference = identifier
        let context = fallback.flatMap { $0 == identifier ? nil : $0 }
        scanPage(0, in: document, terms: terms(for: identifier), context: context.map(terms(for:)) ?? [],
                 search: searchID)
    }

    private func terms(for identifier: BoardIdentifier) -> [String] {
        Array(Set([identifier.value] + aliases.filter { $0.identifier == identifier }.map(\.text)))
    }

    private func scanPage(_ index: Int, in document: PDFDocument, terms: [String], context: [String], search: UUID) {
        DispatchQueue.main.async { [weak self] in
            guard let self, self.searchID == search else { return }
            if self.matches.count >= 500 || index >= document.pageCount {
                if self.matches.isEmpty {
                    let current = self.pdf.currentPage.map(document.index(for:)) ?? 0
                    let pages = (0..<document.pageCount).filter { (self.pageText[$0]?.length ?? 0) < 240 }
                        .sorted { abs($0 - current) < abs($1 - current) }
                    self.scanRecognizedPages(pages[...], in: document,
                                             terms: Set(terms.map(SchematicText.lookupKey)),
                                             context: Set(context.map(SchematicText.lookupKey)), search: search)
                } else {
                    self.finishReferences()
                }
                return
            }
            if let page = document.page(at: index) {
                let text = self.pageText[index] ?? (page.string ?? "") as NSString
                self.pageText[index] = text
                let ranges = SchematicText.matches(in: text, terms: terms)
                let anchors = SchematicText.matches(in: text, terms: context)
                    .compactMap { page.selection(for: $0)?.bounds(for: page) }
                let hits = ranges.prefix(500 - self.matches.count).compactMap { range -> ReferenceHit? in
                    guard let selection = page.selection(for: range) else { return nil }
                    let bounds = selection.bounds(for: page)
                    guard !bounds.isEmpty else { return nil }
                    return ReferenceHit(page: page, bounds: bounds, label: text.substring(with: range),
                                        selection: selection, distance: Self.distance(bounds, from: anchors))
                }
                self.appendHits(hits, reveal: context.isEmpty)
            }
            self.scanPage(index + 1, in: document, terms: terms, context: context, search: search)
        }
    }

    private func scanRecognizedPages(_ pages: ArraySlice<Int>, in document: PDFDocument,
                                     terms: Set<String>, context: Set<String>, search: UUID) {
        guard matches.count < 500, let index = pages.first else {
            finishReferences()
            return
        }
        if matches.isEmpty {
            referenceLabel.text = "\(searchedReference?.value ?? "") · Reading scanned page \(index + 1)…"
        }
        ocrOperation = SchematicOCR.recognize(source, page: index) { [weak self] labels in
            guard let self, self.searchID == search else { return }
            if let page = document.page(at: index) {
                let anchors = labels.filter { context.contains(SchematicText.lookupKey($0.text)) }.map(\.bounds)
                let hits = labels.lazy.filter { terms.contains(SchematicText.lookupKey($0.text)) }
                    .prefix(500 - self.matches.count).map {
                        ReferenceHit(page: page, bounds: $0.bounds, label: $0.text, selection: nil,
                                     distance: Self.distance($0.bounds, from: anchors))
                    }
                self.appendHits(Array(hits), reveal: true)
            }
            self.scanRecognizedPages(pages.dropFirst(), in: document, terms: terms, context: context, search: search)
        }
    }

    private static func distance(_ bounds: CGRect, from anchors: [CGRect]) -> CGFloat {
        anchors.map { hypot($0.midX - bounds.midX, $0.midY - bounds.midY) }.min() ?? .infinity
    }

    private func appendHits(_ hits: [ReferenceHit], reveal: Bool) {
        guard !hits.isEmpty else { return }
        let first = matches.isEmpty
        matches.append(contentsOf: hits)
        if first && reveal {
            showHighlights(matches)
            revealMatch()
        } else if reveal {
            updateMatchControls()
        }
    }

    private func finishReferences() {
        if matches.isEmpty, let fallback, searchedReference != fallback, let document = pdf.document {
            referenceLabel.text = "\(reference?.value ?? "") · Looking for \(fallback.value)…"
            find(fallback, in: document)
            return
        }
        isSearching = false
        guard !matches.isEmpty else {
            let names = [reference?.value, fallback?.value].compactMap { $0 }.joined(separator: " or ")
            referenceLabel.text = "No PDF references for \(names)"
            return
        }
        let hasContext = fallback != nil && fallback != searchedReference
        if hasContext && matchIndex == 0 {
            matches = matches.enumerated().sorted {
                $0.element.distance == $1.element.distance
                    ? $0.offset < $1.offset : $0.element.distance < $1.element.distance
            }.map(\.element)
        }
        showHighlights(matches)
        if hasContext && matchIndex == 0 { revealMatch() }
        else { updateMatchControls() }
    }

    private func showHighlights(_ hits: [ReferenceHit]) {
        for (page, highlight) in recognizedHighlights { page.removeAnnotation(highlight) }
        recognizedHighlights.removeAll()
        let color = UIColor.systemYellow.withAlphaComponent(0.65)
        pdf.highlightedSelections = hits.compactMap(\.selection).map {
            $0.color = color
            return $0
        }
        for hit in hits where hit.selection == nil {
            let highlight = PDFAnnotation(bounds: hit.bounds.insetBy(dx: -1, dy: -1),
                                          forType: .square, withProperties: nil)
            highlight.color = color
            highlight.interiorColor = color.withAlphaComponent(0.23)
            hit.page.addAnnotation(highlight)
            recognizedHighlights.append((hit.page, highlight))
        }
    }

    private func updateMatchControls() {
        let count = matches.count == 500 ? "500+" : String(matches.count)
        let label = searchedReference?.value ?? ""
        let prefix = searchedReference == reference ? label : "\(reference?.value ?? "") · Component \(label)"
        referenceLabel.text = "\(prefix) · Reference \(matchIndex + 1) of \(count)\(isSearching ? "…" : "")"
        previousButton.isEnabled = matchIndex > 0
        nextButton.isEnabled = matchIndex + 1 < matches.count
    }

    private func revealMatch() {
        let match = matches[matchIndex]
        updateMatchControls()
        if onTapLabel != nil {
            let width = max(1, match.bounds.width)
            pdf.scaleFactor = min(pdf.maxScaleFactor, max(pdf.scaleFactorForSizeToFit, 64 / width))
        }
        if let selection = match.selection { pdf.go(to: selection) }
        else { pdf.go(to: match.bounds, on: match.page) }
        pdf.clearSelection()
        tappedText = match.label
        tappedLocation = location(on: match.page, bounds: match.bounds)
        updateBoardButton()
        if let identifier = reference, let tappedLocation {
            onReferenceShown?(CrossReference(identifier: identifier, component: linkedPin?.component.value,
                                             pin: linkedPin?.name, location: tappedLocation))
        }
    }

    @objc private func previousMatch() {
        guard matchIndex > 0 else { return }
        matchIndex -= 1
        revealMatch()
    }

    @objc private func nextMatch() {
        guard matchIndex + 1 < matches.count else { return }
        matchIndex += 1
        revealMatch()
    }

    @objc private func editLinks() {
        guard let reference, let board else { return }
        let menu = UIAlertController(title: reference.description, message: nil, preferredStyle: .actionSheet)
        menu.addAction(UIAlertAction(title: "Add PDF Alias", style: .default) { [weak self] _ in
            self?.addAlias(for: reference)
        })
        for alias in (board.schematicAliases ?? []).filter({ $0.identifier == reference }) {
            menu.addAction(UIAlertAction(title: "Remove \(alias.text)", style: .destructive) { [weak self] _ in
                self?.saveAlias(alias, removing: true)
            })
        }
        menu.addAction(UIAlertAction(title: "Cancel", style: .cancel))
        menu.popoverPresentationController?.barButtonItem = navigationItem.rightBarButtonItems?.last
        present(menu, animated: true)
    }

    private func addAlias(for reference: BoardIdentifier) {
        let alert = UIAlertController(title: "Add PDF Alias",
                                      message: "Enter the label used for \(reference.value) in this PDF.",
                                      preferredStyle: .alert)
        alert.addTextField { $0.text = self.selectedLabel }
        alert.addAction(UIAlertAction(title: "Cancel", style: .cancel))
        alert.addAction(UIAlertAction(title: "Save", style: .default) { [weak self, weak alert] _ in
            guard let self, let text = alert?.textFields?.first?.text?.trimmingCharacters(in: .whitespacesAndNewlines),
                  !text.isEmpty, text.count <= 160 else { return }
            self.saveAlias(SchematicAlias(identifier: reference, text: text))
        })
        present(alert, animated: true)
    }

    private func saveAlias(_ alias: SchematicAlias, removing: Bool = false) {
        guard let boardID = board?.id else { return }
        let schematicID = item.id
        LibraryStore.shared.perform({
            try $0.setAlias(alias, on: boardID, schematicID: schematicID, removing: removing)
        }) { [weak self] result in
            switch result {
            case .success(let board):
                self?.board = board
                self?.loadReferences()
            case .failure:
                self?.showWorkspaceError("This schematic link could not be saved.")
            }
        }
    }

    @objc private func updatePageLabel() {
        scheduleViewportSave()
        guard let page = pdf.currentPage, let document = pdf.document else { return }
        pageLabel.text = "Page \(document.index(for: page) + 1) of \(document.pageCount)"
    }

    @objc private func annotate() {
        guard let document = pdf.document, let page = pdf.currentPage else { return }
        let selection = pdf.currentSelection
        let selectedBounds = selection?.pages.contains(page) == true ? selection?.bounds(for: page) : nil
        let viewportCenter = CGPoint(x: pdf.bounds.midX, y: pdf.bounds.midY)
        let point = selectedBounds.map { CGPoint(x: $0.midX, y: $0.midY) } ?? pdf.convert(viewportCenter, to: page)
        let bounds = page.bounds(for: pdf.displayBox)
        let target = LibraryNote.Target(page: document.index(for: page),
                                       point: bounds.contains(point) ? point : CGPoint(x: bounds.midX, y: bounds.midY))
        let list = AnnotationListViewController(item: item, target: target, onUpdate: { [weak self] entry in
            self?.item = entry
            self?.updateMarkers()
        }, onShow: { [weak self] target in
            self?.show(target)
        })
        let nav = UINavigationController(rootViewController: list)
        nav.modalPresentationStyle = .formSheet
        present(nav, animated: true)
    }

    private func updateMarkers() {
        for (page, marker) in markers { page.removeAnnotation(marker) }
        markers.removeAll()
        for note in item.notes {
            guard let pageIndex = note.target.page, let page = pdf.document?.page(at: pageIndex),
                  let point = note.target.point else { continue }
            let marker = PDFAnnotation(bounds: markerBounds(at: point), forType: .text, withProperties: nil)
            marker.color = .systemYellow
            marker.contents = note.text
            page.addAnnotation(marker)
            markers.append((page, marker))
        }
    }

    private func show(_ target: LibraryNote.Target) {
        guard let pageIndex = target.page, let page = pdf.document?.page(at: pageIndex) else { return }
        if let point = target.point {
            pdf.go(to: markerBounds(at: point).insetBy(dx: -32, dy: -32), on: page)
        } else {
            pdf.go(to: page)
        }
    }

    private func markerBounds(at point: CGPoint) -> CGRect {
        CGRect(x: point.x - 10, y: point.y - 10, width: 20, height: 20)
    }
}

enum SchematicText {
    private static let identifierCharacters = CharacterSet.alphanumerics.union(
        CharacterSet(charactersIn: "_/#.+-"))
    private static let separatorSpacing = try! NSRegularExpression(pattern: #"[ \t]*([_/#.+-])[ \t]*"#)
    private static let recognizedTokens = try! NSRegularExpression(
        pattern: #"[\p{L}\p{N}_/#.+–−-]+(?:[ \t]*[_/+#–−-][ \t]+[\p{L}\p{N}_/#.+–−-]+|[ \t]+[_/+#–−-][ \t]*[\p{L}\p{N}_/#.+–−-]+)*"#)

    private static func normalizePunctuation(_ text: String) -> String {
        text.replacingOccurrences(of: "−", with: "-")
            .replacingOccurrences(of: "–", with: "-")
            .replacingOccurrences(of: "‑", with: "-")
            .replacingOccurrences(of: "／", with: "/")
            .replacingOccurrences(of: "＿", with: "_")
    }

    static func lookupKey(_ text: String) -> String {
        let normalized = normalizePunctuation(text.trimmingCharacters(in: .whitespacesAndNewlines))
        let spaced = separatorSpacing.stringByReplacingMatches(in: normalized,
            range: NSRange(normalized.startIndex..., in: normalized), withTemplate: "$1")
        return spaced.uppercased()
    }

    static func recognizedRanges(in text: String) -> [NSRange] {
        let whole = NSRange(text.startIndex..., in: text)
        let tokens = recognizedTokens.matches(in: text, range: whole).map(\.range)
        guard whole.length <= 160, tokens.count > 1 else { return tokens }
        return tokens + [whole]
    }

    private static func isIdentifierCharacter(_ text: NSString, at index: Int) -> Bool {
        guard index >= 0, index < text.length,
              let scalar = Unicode.Scalar(text.character(at: index)) else { return false }
        return identifierCharacters.contains(scalar)
    }

    static func token(at index: Int, in text: NSString) -> String? {
        let normalized = normalizePunctuation(text as String) as NSString
        guard isIdentifierCharacter(normalized, at: index) else { return nil }
        var start = index
        var end = index + 1
        while isIdentifierCharacter(normalized, at: start - 1) { start -= 1 }
        while isIdentifierCharacter(normalized, at: end) { end += 1 }
        guard end - start <= 160 else { return nil }
        return text.substring(with: NSRange(location: start, length: end - start))
    }

    static func matches(in text: NSString, terms: [String]) -> [NSRange] {
        guard !terms.isEmpty else { return [] }
        let normalized = normalizePunctuation(text as String) as NSString
        var hits = Set<NSRange>()
        for term in terms where !term.isEmpty {
            let needle = normalizePunctuation(term)
            var start = 0
            while start < text.length {
                let hit = normalized.range(of: needle, options: [.literal, .caseInsensitive],
                                           range: NSRange(location: start, length: text.length - start))
                if hit.location == NSNotFound { break }
                let end = NSMaxRange(hit)
                if !isIdentifierCharacter(normalized, at: hit.location - 1),
                   !isIdentifierCharacter(normalized, at: end) { hits.insert(hit) }
                start = end
            }
        }
        return hits.sorted { $0.location == $1.location ? $0.length > $1.length : $0.location < $1.location }
    }
}

private enum SchematicOCR {
    struct Label {
        let text: String
        let bounds: CGRect
    }

    private final class Page: NSObject {
        let labels: [Label]
        init(_ labels: [Label]) { self.labels = labels }
    }

    private static let queue: OperationQueue = {
        let queue = OperationQueue()
        queue.name = "TraceKit.schematicOCR"
        queue.qualityOfService = .userInitiated
        queue.maxConcurrentOperationCount = 1
        return queue
    }()

    private static let cache: NSCache<NSString, Page> = {
        let cache = NSCache<NSString, Page>()
        cache.totalCostLimit = 25_000
        cache.countLimit = 240
        return cache
    }()

    static func recognize(_ source: URL, page index: Int, completion: @escaping ([Label]) -> Void) -> Operation {
        let operation = BlockOperation()
        let key = "\(source.path)#\(index)" as NSString
        operation.addExecutionBlock { [weak operation] in
            guard let operation, !operation.isCancelled else { return }
            let labels: [Label]
            if let page = cache.object(forKey: key) {
                labels = page.labels
            } else {
                labels = labelsOnPage(source, index: index, operation: operation)
                guard !operation.isCancelled else { return }
                cache.setObject(Page(labels), forKey: key, cost: max(1, labels.count))
            }
            DispatchQueue.main.async {
                if !operation.isCancelled { completion(labels) }
            }
        }
        queue.addOperation(operation)
        return operation
    }

    private static func labelsOnPage(_ url: URL, index: Int, operation: Operation) -> [Label] {
        guard let document = CGPDFDocument(url as CFURL), let page = document.page(at: index + 1) else { return [] }
        let crop = page.getBoxRect(.cropBox)
        let rotated = page.rotationAngle % 180 != 0
        let size = rotated ? CGSize(width: crop.height, height: crop.width) : crop.size
        guard size.width.isFinite, size.height.isFinite, size.width > 0, size.height > 0 else { return [] }
        let columns = size.width > 750 ? 2 : 1
        let rows = size.height > 750 ? 2 : 1
        let tileWidth = size.width / CGFloat(columns), tileHeight = size.height / CGFloat(rows)
        let scale = min(3, 1550 / max(tileWidth, tileHeight))
        let display = CGRect(origin: .zero, size: size)
        let pageToDisplay = page.getDrawingTransform(.cropBox, rect: display, rotate: 0, preserveAspectRatio: true)
        let displayToPage = pageToDisplay.inverted()
        var found: [String: [Label]] = [:]
        for row in 0..<rows {
            for column in 0..<columns {
                guard !operation.isCancelled else { return [] }
                let tile = CGRect(x: CGFloat(column) * tileWidth, y: CGFloat(row) * tileHeight,
                                  width: tileWidth, height: tileHeight)
                let padded = tile.insetBy(dx: -tileWidth * 0.06, dy: -tileHeight * 0.06).intersection(display)
                let labels = autoreleasepool {
                    recognizeTile(page, tile: padded, scale: scale, transform: pageToDisplay, inverse: displayToPage)
                }
                // Shared tile borders can split identifiers. The overlap
                // lets the adjacent tile supply the complete label.
                let margin = 8 / scale
                let minX = padded.minX > display.minX ? padded.minX + margin : padded.minX
                let minY = padded.minY > display.minY ? padded.minY + margin : padded.minY
                let maxX = padded.maxX < display.maxX ? padded.maxX - margin : padded.maxX
                let maxY = padded.maxY < display.maxY ? padded.maxY - margin : padded.maxY
                let reliableArea = CGRect(x: minX, y: minY, width: maxX - minX, height: maxY - minY)
                for label in labels {
                    let key = SchematicText.lookupKey(label.text)
                    guard !key.isEmpty, reliableArea.contains(label.bounds.applying(pageToDisplay)) else { continue }
                    let duplicate = found[key]?.contains { existing in
                        let overlap = existing.bounds.intersection(label.bounds)
                        let smaller = min(existing.bounds.width * existing.bounds.height,
                                          label.bounds.width * label.bounds.height)
                        return !overlap.isNull && overlap.width * overlap.height >= smaller * 0.6
                    } ?? false
                    if !duplicate { found[key, default: []].append(label) }
                }
            }
        }
        return found.values.flatMap { $0 }.sorted {
            $0.bounds.midY == $1.bounds.midY ? $0.bounds.minX < $1.bounds.minX : $0.bounds.midY > $1.bounds.midY
        }
    }

    private static func recognizeTile(_ page: CGPDFPage, tile: CGRect, scale: CGFloat,
                                      transform: CGAffineTransform, inverse: CGAffineTransform) -> [Label] {
        let width = max(1, Int(ceil(tile.width * scale))), height = max(1, Int(ceil(tile.height * scale)))
        guard let pixels = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8,
                                     bytesPerRow: 0, space: CGColorSpaceCreateDeviceGray(),
                                     bitmapInfo: CGImageAlphaInfo.none.rawValue) else { return [] }
        pixels.setFillColor(gray: 1, alpha: 1)
        pixels.fill(CGRect(x: 0, y: 0, width: width, height: height))
        pixels.scaleBy(x: scale, y: scale)
        pixels.translateBy(x: -tile.minX, y: -tile.minY)
        pixels.concatenate(transform)
        pixels.drawPDFPage(page)
        guard let image = pixels.makeImage() else { return [] }
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.usesLanguageCorrection = false    // Preserve reference designators and net names.
        guard (try? VNImageRequestHandler(cgImage: image).perform([request])) != nil else { return [] }
        let observations = request.results ?? []
        return observations.flatMap { observation -> [Label] in
            guard let candidate = observation.topCandidates(1).first, candidate.confidence >= 0.25 else { return [] }
            let text = candidate.string
            return SchematicText.recognizedRanges(in: text).compactMap { range in
                guard let indices = Range(range, in: text),
                      let region = try? candidate.boundingBox(for: indices) else { return nil }
                let rect = region.boundingBox
                let points = CGRect(x: tile.minX + rect.minX * CGFloat(width) / scale,
                                    y: tile.minY + rect.minY * CGFloat(height) / scale,
                                    width: rect.width * CGFloat(width) / scale, height: rect.height * CGFloat(height) / scale)
                let bounds = points.applying(inverse)
                return bounds.isEmpty ? nil : Label(text: String(text[indices]), bounds: bounds)
            }
        }
    }
}

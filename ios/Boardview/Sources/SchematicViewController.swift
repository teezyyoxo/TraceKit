import PDFKit
import UIKit

final class SchematicViewController: UIViewController, UIGestureRecognizerDelegate {
    private struct PinReference: Equatable {
        let component: BoardIdentifier
        let net: BoardIdentifier
        let name: String
    }

    private var item: LibraryItem
    private var board: LibraryItem?
    private var reference: BoardIdentifier?
    private var fallback: BoardIdentifier?
    private let source: URL
    private let pdf = PDFView()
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
    private var matches: [PDFSelection] = []
    private var matchIndex = 0
    private var searchID = UUID()
    private var tappedText: String?
    private var pageText: [Int: NSString] = [:]
    private var searchedReference: BoardIdentifier?
    private var isSearching = false
    private var nearestHit: (index: Int, distance: CGFloat)?
    var onShowOnBoard: ((String) -> Void)?
    var onTapLabel: ((String) -> Bool)?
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
        view.addSubview(pdf)
        view.addSubview(footer)
        NSLayoutConstraint.activate([
            pdf.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor),
            pdf.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            pdf.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            pdf.bottomAnchor.constraint(equalTo: footer.topAnchor),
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
        if let document = PDFDocument(url: source), !document.isLocked, document.pageCount > 0 {
            if #available(iOS 16.0, *) { configureMarkup() }
            pdf.document = document
            updateMarkers()
            updatePageLabel()
            if reference != nil { loadReferences() }
        } else {
            pageLabel.text = "Schematic unavailable"
            navigationItem.rightBarButtonItem?.isEnabled = false
        }
    }

    func follow(_ identifier: BoardIdentifier, component: BoardIdentifier?, pin: String?) {
        let context = component.flatMap { component in
            pin.map { PinReference(component: component, net: identifier, name: $0) }
        }
        guard context != linkedPin || (context == nil && identifier != reference) else { return }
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
        guard markupPages?.editing != true else { return }
        let location = gesture.location(in: pdf)
        tappedText = nil
        if let page = pdf.page(for: location, nearest: false), let text = page.string {
            let point = pdf.convert(location, to: page)
            let index = page.characterIndex(at: point)
            tappedText = SchematicText.token(at: index, in: text as NSString)
            if let label = tappedText, onTapLabel?(label) == true {
                searchID = UUID()
                isSearching = false
                reference = nil
                linkedPin = nil
                updateReferenceControls()
                referenceLabel.text = "\(label) · Shown on board"
                referenceLabel.isHidden = false
                if let range = SchematicText.matches(in: text as NSString, terms: [label])
                    .first(where: { NSLocationInRange(index, $0) }), let hit = page.selection(for: range) {
                    hit.color = UIColor.systemYellow.withAlphaComponent(0.65)
                    pdf.highlightedSelections = [hit]
                }
                pdf.clearSelection()
            }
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
        if let label = selectedLabel { onShowOnBoard?(label) }
    }

    private func loadReferences() {
        guard let reference, let document = pdf.document else { return }
        matches.removeAll()
        pdf.highlightedSelections = nil
        pdf.clearSelection()
        tappedText = nil
        updateBoardButton()
        matchIndex = 0
        nearestHit = nil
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
                self.finishReferences()
                return
            }
            if let page = document.page(at: index) {
                let text = self.pageText[index] ?? (page.string ?? "") as NSString
                self.pageText[index] = text
                let ranges = SchematicText.matches(in: text, terms: terms)
                let hits = ranges.prefix(500 - self.matches.count).compactMap { page.selection(for: $0) }
                if !hits.isEmpty {
                    if !context.isEmpty { self.rank(hits, on: page, near: SchematicText.matches(in: text, terms: context)) }
                    let firstHit = self.matches.isEmpty
                    hits.forEach { $0.color = UIColor.systemYellow.withAlphaComponent(0.65) }
                    self.matches.append(contentsOf: hits)
                    if firstHit && context.isEmpty {
                        self.pdf.highlightedSelections = self.matches
                        self.revealMatch()
                    }
                }
            }
            self.scanPage(index + 1, in: document, terms: terms, context: context, search: search)
        }
    }

    private func rank(_ hits: [PDFSelection], on page: PDFPage, near ranges: [NSRange]) {
        let labels = ranges.compactMap { page.selection(for: $0)?.bounds(for: page) }
        for (index, hit) in hits.enumerated() {
            let bounds = hit.bounds(for: page)
            guard let distance = labels.map({ hypot($0.midX - bounds.midX, $0.midY - bounds.midY) }).min(),
                  distance < (nearestHit?.distance ?? .infinity) else { continue }
            nearestHit = (matches.count + index, distance)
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
        pdf.highlightedSelections = matches
        if let fallback, fallback != searchedReference {
            if let nearestHit { matches.insert(matches.remove(at: nearestHit.index), at: 0) }
            revealMatch()
        } else {
            updateMatchControls()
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
        if onTapLabel != nil, let page = match.pages.first {
            let width = max(1, match.bounds(for: page).width)
            pdf.scaleFactor = min(pdf.maxScaleFactor, max(pdf.scaleFactorForSizeToFit, 64 / width))
        }
        pdf.go(to: match)
        pdf.clearSelection()
        tappedText = match.string
        updateBoardButton()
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

    private static func isIdentifierCharacter(_ text: NSString, at index: Int) -> Bool {
        guard index >= 0, index < text.length,
              let scalar = Unicode.Scalar(text.character(at: index)) else { return false }
        return identifierCharacters.contains(scalar)
    }

    static func token(at index: Int, in text: NSString) -> String? {
        guard isIdentifierCharacter(text, at: index) else { return nil }
        var start = index
        var end = index + 1
        while isIdentifierCharacter(text, at: start - 1) { start -= 1 }
        while isIdentifierCharacter(text, at: end) { end += 1 }
        guard end - start <= 160 else { return nil }
        return text.substring(with: NSRange(location: start, length: end - start))
    }

    static func matches(in text: NSString, terms: [String]) -> [NSRange] {
        var hits = Set<NSRange>()
        for term in terms where !term.isEmpty {
            var start = 0
            while start < text.length {
                let hit = text.range(of: term, options: .literal,
                                     range: NSRange(location: start, length: text.length - start))
                if hit.location == NSNotFound { break }
                let end = NSMaxRange(hit)
                if !isIdentifierCharacter(text, at: hit.location - 1),
                   !isIdentifierCharacter(text, at: end) { hits.insert(hit) }
                start = end
            }
        }
        return hits.sorted { $0.location == $1.location ? $0.length > $1.length : $0.location < $1.location }
    }
}

import UIKit

final class AnnotationListViewController: UITableViewController {
    private var item: LibraryItem
    private let target: LibraryNote.Target
    private let onUpdate: (LibraryItem) -> Void
    private let onShow: (LibraryNote.Target) -> Void
    private var saving = false

    init(item: LibraryItem, target: LibraryNote.Target,
         onUpdate: @escaping (LibraryItem) -> Void,
         onShow: @escaping (LibraryNote.Target) -> Void) {
        self.item = item
        self.target = target
        self.onUpdate = onUpdate
        self.onShow = onShow
        super.init(style: .insetGrouped)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("Use init(item:target:onUpdate:onShow:)") }

    override func viewDidLoad() {
        super.viewDidLoad()
        title = "Annotations"
        navigationItem.leftBarButtonItem = UIBarButtonItem(systemItem: .done, primaryAction: UIAction { [weak self] _ in
            self?.dismiss(animated: true)
        })
        let add = UIBarButtonItem(title: "Add Note", primaryAction: UIAction { [weak self] _ in
            self?.edit(nil)
        })
        let clear = UIBarButtonItem(image: UIImage(systemName: "trash"), primaryAction: UIAction { [weak self] _ in
            self?.confirmClearNotes()
        })
        clear.accessibilityLabel = "Clear All Notes"
        navigationItem.rightBarButtonItems = [add, clear]
        refresh()
    }

    override func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int {
        item.notes.count
    }

    override func tableView(_ tableView: UITableView, cellForRowAt path: IndexPath) -> UITableViewCell {
        let note = item.notes[path.row]
        let cell = UITableViewCell(style: .subtitle, reuseIdentifier: nil)
        cell.textLabel?.text = note.target.label
        cell.detailTextLabel?.text = note.text
        cell.detailTextLabel?.numberOfLines = 2
        cell.accessoryType = .disclosureIndicator
        return cell
    }

    override func tableView(_ tableView: UITableView, didSelectRowAt path: IndexPath) {
        tableView.deselectRow(at: path, animated: true)
        edit(item.notes[path.row])
    }

    override func tableView(_ tableView: UITableView,
                            trailingSwipeActionsConfigurationForRowAt path: IndexPath) -> UISwipeActionsConfiguration? {
        let id = item.notes[path.row].id
        let remove = UIContextualAction(style: .destructive, title: "Delete") { [weak self] _, _, done in
            guard let self, !self.saving else { done(false); return }
            self.update({ try $0.deleteNote(id, in: self.item.id) }, done: done)
        }
        return UISwipeActionsConfiguration(actions: [remove])
    }

    private func edit(_ existing: LibraryNote?) {
        guard !saving else { return }
        let note = existing ?? LibraryNote(id: UUID(), target: target, text: "", createdAt: Date())
        let editor = AnnotationEditor(note: note, existing: existing != nil)
        editor.onSave = { [weak self, weak editor] text in
            guard let self, !self.saving else { return }
            var updated = note
            updated.text = text
            editor?.navigationItem.rightBarButtonItem?.isEnabled = false
            self.update({ try $0.saveNote(updated, in: self.item.id) }) { ok in
                if ok {
                    self.navigationController?.popViewController(animated: true)
                } else {
                    editor?.navigationItem.rightBarButtonItem?.isEnabled = true
                }
            }
        }
        if existing != nil {
            editor.onShow = { [weak self] in
                guard let self else { return }
                self.dismiss(animated: true) { self.onShow(note.target) }
            }
        }
        navigationController?.pushViewController(editor, animated: true)
    }

    private func update(_ work: @escaping (LibraryStore) throws -> LibraryItem,
                        done: @escaping (Bool) -> Void) {
        saving = true
        LibraryStore.shared.perform(work) { [weak self] result in
            guard let self else { done(false); return }
            self.saving = false
            switch result {
            case .success(let entry):
                self.item = entry
                self.onUpdate(entry)
                self.refresh()
                done(true)
            case .failure:
                done(false)
                (self.navigationController?.topViewController ?? self).showWorkspaceError(
                    "The annotations could not be updated.")
            }
        }
    }

    private func refresh() {
        navigationItem.rightBarButtonItems?.last?.isEnabled = !item.notes.isEmpty
        let label = UILabel()
        label.text = "No annotations yet"
        label.textColor = .secondaryLabel
        label.textAlignment = .center
        label.font = .preferredFont(forTextStyle: .body)
        label.adjustsFontForContentSizeCategory = true
        tableView.backgroundView = item.notes.isEmpty ? label : nil
        tableView.reloadData()
    }

    private func confirmClearNotes() {
        guard !saving, !item.notes.isEmpty else { return }
        let alert = UIAlertController(title: "Clear All Notes?", message: "Remove the typed notes saved for this library item?", preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: "Cancel", style: .cancel))
        alert.addAction(UIAlertAction(title: "Clear All Notes", style: .destructive) { [weak self] _ in
            guard let self else { return }
            self.update({ try $0.clearNotes(in: self.item.id) }, done: { _ in })
        })
        present(alert, animated: true)
    }
}

private final class AnnotationEditor: UIViewController {
    var onSave: ((String) -> Void)?
    var onShow: (() -> Void)?
    private let note: LibraryNote
    private let existing: Bool
    private let text = UITextView()

    init(note: LibraryNote, existing: Bool) {
        self.note = note
        self.existing = existing
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("Use init(note:existing:)") }

    override func viewDidLoad() {
        super.viewDidLoad()
        title = existing ? "Edit Note" : "New Note"
        view.backgroundColor = .systemGroupedBackground
        let location = UILabel()
        location.text = note.target.label
        location.font = .preferredFont(forTextStyle: .headline)
        location.adjustsFontForContentSizeCategory = true
        location.numberOfLines = 0
        text.text = note.text
        text.font = .preferredFont(forTextStyle: .body)
        text.adjustsFontForContentSizeCategory = true
        text.accessibilityLabel = "Annotation"
        text.backgroundColor = .secondarySystemGroupedBackground
        text.layer.cornerRadius = 10

        let stack = UIStackView(arrangedSubviews: [location, text])
        if let onShow {
            let show = UIButton(type: .system, primaryAction: UIAction(title: "Show Location") { _ in onShow() })
            stack.addArrangedSubview(show)
        }
        stack.axis = .vertical
        stack.spacing = 12
        stack.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(stack)
        let margins = view.layoutMarginsGuide
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: margins.leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: margins.trailingAnchor),
            stack.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor, constant: 12),
            stack.bottomAnchor.constraint(equalTo: view.keyboardLayoutGuide.topAnchor, constant: -12)
        ])

        navigationItem.rightBarButtonItem = UIBarButtonItem(title: "Save", style: .done,
                                                            target: self, action: #selector(save))
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        if !existing && text.text.isEmpty { text.becomeFirstResponder() }
    }

    @objc private func save() {
        let contents = text.text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !contents.isEmpty else {
            showWorkspaceError("Enter a note before saving.")
            return
        }
        onSave?(contents)
    }
}

extension UIViewController {
    func showWorkspaceError(_ message: String) {
        let alert = UIAlertController(title: "TraceKit", message: message, preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: "OK", style: .default))
        present(alert, animated: true)
    }
}

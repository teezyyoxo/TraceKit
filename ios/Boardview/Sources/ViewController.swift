import UIKit
import WebKit
import UniformTypeIdentifiers
import os
import SwiftUI

/// The board workspace hosts the shared renderer and presents the native
/// document pickers, library, annotation list, and key manager.
/// Behavior mirrors the Android `MainActivity.kt` + `BoardviewBridge.kt`
/// (docs/android_contract.md §4/§6).
final class ViewController: UIViewController {
    static let shellLog = Logger(subsystem: Bundle.main.bundleIdentifier ?? "TraceKit", category: "TraceKit")

    private var webView: WKWebView!
    private var webTrailing: NSLayoutConstraint!
    private var webBottom: NSLayoutConstraint!
    private var dockConstraints: [NSLayoutConstraint] = []
    private var dockIsSideBySide: Bool?
    private var schematicWidth: NSLayoutConstraint?
    private let workspaceDivider = WorkspaceDivider()
    private lazy var workspaceBar = WorkspaceBar(
        open: { [weak self] in self?.launchFilePicker(includingFolders: true) },
        openFolder: { [weak self] in self?.launchFolderPicker() },
        openLibrary: { [weak self] in self?.openLibrary() },
        switchPane: { [weak self] in self?.switchWorkspacePane() },
        openHelp: { [weak self] in self?.openWorkspaceHelp() },
        openSettings: { [weak self] in self?.openSettings() },
        perform: { [weak self] action in
            self?.runJs("window.bv?.performToolbarAction('\(action.rawValue)');")
        })
    private var workspaceState = RepairWorkspaceState()
    private var workspaceReady = false
    private var schematicSave: DispatchWorkItem?
    private var usesWideWorkspace: Bool {
        traitCollection.userInterfaceIdiom != .phone && view.bounds.width >= 760
    }
    private var schematicDock: UINavigationController?
    private var probeRequest = UUID()
    private var boardMarkup: BoardMarkupOverlay?
    private var boardMarkupViewport: (surface: String, frame: CGRect,
                                      projection: CGAffineTransform, secondProjection: CGAffineTransform?,
                                      occlusions: [CGRect])?
    private var diagnosticWorkspace: DiagnosticWorkspace?
    private var diagnosticDock: UIHostingController<DiagnosticWorkspaceView>?
    private var diagnosticConstraints: [NSLayoutConstraint] = []
    private var diagnosticRequest = UUID()
    private var wantsBoardMarkup = false
    private var loadingPractice = false
    private var rendererURL: URL?
    private var pageReady = false
    private var pendingJs: [String] = []
    private var tracesInFlight = false
    private var pickingFolder = false
    private var savePickedBoard = false
    private var pickedGroupID: UUID?
    private weak var libraryScreen: LibraryViewController?
    private var currentBoard: OpenBoard?
    private var boardSaves: [UUID: [(Result<LibraryItem, Error>) -> Void]] = [:]
    private static let cacheSessionID = UUID()
    private var appearance = WorkspaceAppearance()

    private struct OpenBoard {
        let sessionID = UUID()
        let file: URL
        let name: String
        let references: BoardReferenceIndex
        let diagnosticIndex: DiagnosticBoardIndex
        var libraryID: UUID?
    }

    private struct BoardQuery {
        let text: String
        let aliases: [SchematicAlias]
        var location: SchematicLocation? = nil
    }

    /// Open recent (RecentStore.swift; mirrors MainActivity's recentIo):
    /// list IO, bookmark resolution and copies run on this serial queue,
    /// never the main queue or the Python worker.
    private let recent = RecentStore()
    private let recentQueue = DispatchQueue(label: "TraceKit.recent",
                                            qos: .userInitiated)

    private let maxKeyPrompts = 3           // mirrors viewer.py:_load_with_key_prompt
    private let maxAscMembers = 64
    private let maxAscMemberBytes: Int64 = 32 * 1024 * 1024

    private struct ParseAttempt {
        let file: URL           // copy under caches/boards/ (file, or dir for .asc sets)
        let displayName: String
        var key: String?
        var promptsUsed: Int
        var triedRemembered: Bool
        var rememberFormat: String?
        /// Non-nil: record this source in the recent list on success.
        var origin: RecentStore.Origin? = nil
        var libraryID: UUID? = nil
        var saveToLibrary = false
        var targetGroupID: UUID? = nil
        var boardQuery: BoardQuery? = nil
        var startTour = false
    }

    // The window.Android shim: injected at document start (before viewer.js
    // runs — it captures `hasAndroid` once at module load) so the renderer's
    // dev-harness never activates. Every method but appInfo() is
    // fire-and-forget on Android too; appInfo() is synchronous there, so
    // here it returns a value baked in at document start. Renderer diagnostics
    // stay in WebKit for local debugging because they can include board data.
    private static let bridgeShimJS = """
    (function () {
      function post(m) { try { window.webkit.messageHandlers.bridge.postMessage(m); } catch (e) {} }
      window.TraceKit = {
        nativeToolbar: true,
        toolbarState: function (boardID, state) { post({cmd: 'toolbarState', boardID: boardID, state: state}); },
        openPractice: function (tour) { post({cmd: 'openPractice', tour: tour}); },
        openBoardMarkup: function (boardID) { post({cmd: 'openBoardMarkup', boardID: boardID}); },
        openDiagnostics: function (boardID) { post({cmd: 'openDiagnostics', boardID: boardID}); },
        boardViewport: function (boardID, pose) {
          post({cmd: 'boardViewport', boardID: boardID, pose: pose});
        },
        markupViewport: function (boardID, side, pose, occlusions) {
          post({cmd: 'markupViewport', boardID: boardID, side: side, pose: pose, occlusions: occlusions});
        },
        setOverviewVisible: function (visible) { post({cmd: 'setOverviewVisible', visible: visible}); },
        openBoardNotes: function (boardID, target) {
          post({cmd: 'openBoardNotes', boardID: boardID, target: target});
        },
        followSelection: function (boardID, kind, value, component, pin, manual) {
          post({cmd: 'followSelection', boardID: boardID, kind: kind, value: value,
                component: component, pin: pin, manual: manual});
        }
      };
      window.Android = {
        openFilePicker: function () { post({cmd: 'openFilePicker'}); },
        openFolderPicker: function () { post({cmd: 'openFolderPicker'}); },
        loadTraces: function () { post({cmd: 'loadTraces'}); },
        openKeyManager: function () { post({cmd: 'openKeyManager'}); },
        openLicenses: function () { post({cmd: 'openLicenses'}); },
        openUrl: function (url) { post({cmd: 'openUrl', url: String(url)}); },
        appInfo: function () { return window.__bvAppInfo || '{}'; },
        listRecent: function () { post({cmd: 'listRecent'}); },
        openRecent: function (id) { post({cmd: 'openRecent', id: String(id)}); },
        removeRecent: function (id) { post({cmd: 'removeRecent', id: String(id)}); },
        clearRecent: function () { post({cmd: 'clearRecent'}); },
        log: function (msg) { console.debug(msg); }
      };
    })();
    """

    /// Product identity and build information for About, exposed to the
    /// shim's synchronous `Android.appInfo()` as a document-start global
    /// (WKScriptMessageHandler round trips are async).
    private static var appInfoJS: String {
        let info = Bundle.main.infoDictionary ?? [:]
        let device = UIDevice.current
        let payload: [String: String] = [
            "name": info["CFBundleDisplayName"] as? String ?? "TraceKit",
            "repoURL": repoURL,
            "version": info["CFBundleShortVersionString"] as? String ?? "",
            "build": info["CFBundleVersion"] as? String ?? "",
            "platform": "iOS",
            "os": "\(device.systemName) \(device.systemVersion), \(device.model)",
        ]
        let json = (try? JSONSerialization.data(withJSONObject: payload))
            .flatMap { String(data: $0, encoding: .utf8) } ?? "{}"
        // Embed as a JS string literal holding the JSON text.
        let literal = (try? JSONSerialization.data(
            withJSONObject: [json], options: [.fragmentsAllowed]))
            .flatMap { String(data: $0, encoding: .utf8) } ?? "[\"{}\"]"
        return "window.__bvAppInfo = \(literal)[0];\n"
    }

    /// Only https URLs at or under the project repo leave the app (the
    /// About page's repo / license / report-an-issue links). Mirrors
    /// android AppInfo.isAllowedExternalUrl.
    static let repoURL = "https://github.com/teezyyoxo/TraceKit"

    static func isAllowedExternalURL(_ url: String) -> Bool {
        guard url == repoURL || url.hasPrefix(repoURL + "/") || url.hasPrefix(repoURL + "?") else {
            return false
        }
        let path = url.split(separator: "?", maxSplits: 1).first.map(String.init) ?? url
        let bare = (path.split(separator: "#", maxSplits: 1).first.map(String.init) ?? path)
            .lowercased()
        // Percent-encoded dots / backslashes count too: browsers resolve
        // "%2e%2e" as a ".." segment.
        return !bare.contains("/.") && !bare.contains("\\") && !bare.contains("@") &&
            !bare.contains("%2e") && !bare.contains("%5c")
    }

    // MARK: - Lifecycle

    override func viewDidLoad() {
        super.viewDidLoad()
        applyNativeAppearance()
        view.backgroundColor = .systemBackground
        LibraryStore.shared.perform({ try $0.seedPracticeGroupIfNeeded() }) { result in
            if case .failure = result { Self.shellLog.error("Could not seed the bundled practice group") }
        }

        let config = WKWebViewConfiguration()
        config.userContentController.add(WeakScriptMessageHandler(self), name: "bridge")
        config.userContentController.addUserScript(WKUserScript(
            source: Self.appInfoJS + Self.bridgeShimJS
                + "window.TraceKit.appearance = \(appearanceJSON);",
            injectionTime: .atDocumentStart, forMainFrameOnly: true))

        webView = WKWebView(frame: .zero, configuration: config)
        webView.navigationDelegate = self
        webView.backgroundColor = .systemBackground
        webView.scrollView.backgroundColor = .systemBackground
        webView.isOpaque = false
        // The renderer implements pan/pinch itself with Pointer Events on a
        // touch-action:none canvas; the scroll view's own gestures would
        // double-transform.
        webView.scrollView.isScrollEnabled = false
        webView.scrollView.bounces = false
        webView.scrollView.bouncesZoom = false
        webView.scrollView.pinchGestureRecognizer?.isEnabled = false
        webView.scrollView.contentInsetAdjustmentBehavior = .never
        #if DEBUG
        if #available(iOS 16.4, *) {
            webView.isInspectable = true   // WebView.setWebContentsDebuggingEnabled parity
        }
        #endif

        workspaceBar.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(workspaceBar)
        workspaceDivider.translatesAutoresizingMaskIntoConstraints = false
        workspaceDivider.isHidden = true
        workspaceDivider.addGestureRecognizer(UIPanGestureRecognizer(target: self, action: #selector(resizeSchematic(_:))))
        workspaceDivider.onAdjust = { [weak self] amount in
            guard let self else { return }
            self.setSplitFraction(self.workspaceState.preferredSplitFraction + amount, save: true)
        }
        view.addSubview(workspaceDivider)
        updateWorkspaceBar()
        NotificationCenter.default.addObserver(self, selector: #selector(captureWorkspaceForBackground),
                                               name: UIApplication.willResignActiveNotification, object: nil)
        webView.translatesAutoresizingMaskIntoConstraints = false
        view.insertSubview(webView, belowSubview: workspaceDivider)
        webTrailing = webView.trailingAnchor.constraint(equalTo: view.trailingAnchor)
        webBottom = webView.bottomAnchor.constraint(equalTo: view.bottomAnchor)
        NSLayoutConstraint.activate([
            workspaceBar.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor),
            workspaceBar.leadingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.leadingAnchor),
            workspaceBar.trailingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.trailingAnchor),
            webView.topAnchor.constraint(equalTo: workspaceBar.bottomAnchor),
            webBottom,
            webView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            webTrailing,
        ])

        guard let webDir = Bundle.main.resourceURL?.appendingPathComponent("web") else {
            Self.shellLog.error("Missing web assets directory in bundle")
            return
        }
        let rendererURL = webDir.appendingPathComponent("viewer.html")
        self.rendererURL = rendererURL
        webView.loadFileURL(rendererURL, allowingReadAccessTo: webDir)
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        workspaceBar.setAvailableWidth(view.safeAreaLayoutGuide.layoutFrame.width)
        layoutSchematicDock()
        if diagnosticDock != nil, !usesWideWorkspace {
            Task { @MainActor [weak self] in
                guard let self, self.diagnosticDock != nil, !self.usesWideWorkspace,
                      let workspace = self.diagnosticWorkspace else { return }
                self.hideDiagnostics()
                self.presentDiagnostics(workspace)
            }
        }
        updateBoardMarkupFrame()
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        applyNativeAppearance()
    }

    override var preferredStatusBarStyle: UIStatusBarStyle {
        traitCollection.userInterfaceStyle == .dark ? .lightContent : .darkContent
    }

    private var appearanceJSON: String {
        (try? JSONSerialization.data(withJSONObject: appearance.rendererSettings))
            .flatMap { String(data: $0, encoding: .utf8) } ?? "{}"
    }

    private func applyNativeAppearance() {
        let theme = appearance.interfaceTheme
        overrideUserInterfaceStyle = theme.style
        view.window?.overrideUserInterfaceStyle = theme.style
        view.window?.tintColor = theme.tint
        workspaceBar.applyAppearance(theme: theme, showsLabels: appearance.showToolbarLabels)
        setNeedsStatusBarAppearanceUpdate()
    }

    // MARK: - JS plumbing (mirrors MainActivity.runJs + pendingJs queue)

    private func runJs(_ script: String) {
        dispatchPrecondition(condition: .onQueue(.main))
        if pageReady {
            webView.evaluateJavaScript(script, completionHandler: nil)
        } else {
            pendingJs.append(script)
        }
    }

    /// JSON-encode arbitrary text into a JS string literal (JSONObject.quote
    /// parity). Board/trace payloads are NOT quoted — valid JSON is injected
    /// directly as an object literal to avoid a double parse.
    private func jsQuote(_ text: String) -> String {
        let data = (try? JSONSerialization.data(withJSONObject: [text])) ?? Data("[\"\"]".utf8)
        let array = String(data: data, encoding: .utf8) ?? "[\"\"]"
        return String(array.dropFirst().dropLast())
    }

    private func postStatus(_ text: String) {
        runJs("window.bv && bv.onStatus(\(jsQuote(text)));")
    }

    private func postError(_ text: String) {
        Self.shellLog.warning("Reported a boardview error to the renderer")
        if let libraryScreen, libraryScreen.presenter.viewIfLoaded?.window != nil {
            libraryScreen.presenter.showWorkspaceError(text)
            return
        }
        runJs("window.bv && bv.onError(\(jsQuote(text)));")
    }

    // MARK: - Incoming files

    /// Entry point for "Open with TraceKit" (SceneDelegate). With
    /// LSSupportsOpeningDocumentsInPlace=false iOS hands us an app-local
    /// inbox copy; in-place URLs (e.g. drag & drop) need the security scope.
    func handleExternalOpen(url: URL, openInPlace: Bool) {
        // Clean up only transient system-made copies (Documents/Inbox, tmp) —
        // never a file the user owns, e.g. our own Documents via file sharing.
        let path = url.standardizedFileURL.path
        let transient = path.contains("/Documents/Inbox/") || path.contains("/tmp/")
        // An in-place URL gets a bookmark (made inside handleIncomingFile,
        // while the scope is open); an Inbox copy cannot be reopened, so the
        // recent entry falls back to an app-private copy.
        let origin = RecentStore.Origin(kind: RecentStore.kindFile,
                                        sourcePath: transient ? nil : path)
        handleIncomingFile(url: url, securityScoped: openInPlace,
                           deleteOriginal: !openInPlace && transient, origin: origin)
    }

    private func sanitizeFileName(_ name: String) -> String {
        RecentStore.safeFileName(name)
    }

    private static var boardsRoot: URL {
        FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("TraceKit-board-sessions", isDirectory: true)
    }

    static func removeOldBoardSessions() {
        let root = boardsRoot
        let current = cacheSessionID.uuidString
        DispatchQueue.global(qos: .utility).async {
            let files = FileManager.default
            guard let entries = try? files.contentsOfDirectory(at: root, includingPropertiesForKeys: nil) else { return }
            for entry in entries where UUID(uuidString: entry.lastPathComponent) != nil && entry.lastPathComponent != current {
                try? files.removeItem(at: entry)
            }
        }
    }

    private func stagingDirectory() -> URL {
        Self.boardsRoot.appendingPathComponent(Self.cacheSessionID.uuidString, isDirectory: true)
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
    }

    private func rememberedKeyFormat(forExtension ext: String) -> String? {
        switch ext {
        case "fz": return "fz"
        case "pcb": return "xzzpcb"
        default: return nil
        }
    }

    /// Bookmark for reopening `url` later; call only while its security
    /// scope is open. nil when the provider does not support bookmarks.
    private static func makeBookmark(_ url: URL) -> Data? {
        try? url.bookmarkData(options: .minimalBookmark,
                              includingResourceValuesForKeys: nil, relativeTo: nil)
    }

    /// copyItem through NSFileCoordinator, so an in-place document from a
    /// file provider (iCloud Drive, …) is downloaded / settled first.
    nonisolated static func coordinatedCopy(from src: URL, to dest: URL) throws {
        var coordinatorError: NSError?
        var copyError: Error?
        NSFileCoordinator(filePresenter: nil).coordinate(
            readingItemAt: src, options: [.withoutChanges], error: &coordinatorError
        ) { readURL in
            do {
                try FileManager.default.copyItem(at: readURL, to: dest)
            } catch {
                copyError = error
            }
        }
        if let error = coordinatorError { throw error }
        if let error = copyError { throw error }
    }

    private func handleIncomingFile(url: URL, securityScoped: Bool, deleteOriginal: Bool,
                                    origin: RecentStore.Origin? = nil,
                                    knownName: String? = nil, libraryID: UUID? = nil,
                                    saveToLibrary: Bool = false, targetGroupID: UUID? = nil,
                                    boardQuery: BoardQuery? = nil, startTour: Bool = false) {
        let displayName = knownName ?? (url.lastPathComponent.isEmpty ? "board" : url.lastPathComponent)
        let ext = (displayName as NSString).pathExtension.lowercased()
        if ext == "asc" {
            libraryScreen?.boardOpenFailed(libraryID)
            showAscFolderHint(displayName: displayName, saveToLibrary: saveToLibrary, targetGroupID: targetGroupID)
            return
        }
        postStatus("Parsing \(displayName)…")

        DispatchQueue.global(qos: .userInitiated).async { [self] in
            let scoped = securityScoped && url.startAccessingSecurityScopedResource()
            defer { if scoped { url.stopAccessingSecurityScopedResource() } }
            var bookmarked = origin
            if scoped, bookmarked != nil, bookmarked?.bookmark == nil {
                bookmarked?.bookmark = Self.makeBookmark(url)
            }
            let source = bookmarked
            do {
                let dir = stagingDirectory()
                try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
                // Keep the copy for the whole session — the lazy topology
                // build re-reads the path later; never delete after parse.
                let dest = dir.appendingPathComponent(sanitizeFileName(displayName))
                if securityScoped {
                    try Self.coordinatedCopy(from: url, to: dest)
                } else {
                    try FileManager.default.copyItem(at: url, to: dest)
                }
                if deleteOriginal {
                    try? FileManager.default.removeItem(at: url)
                }
                DispatchQueue.main.async { [self] in
                    let format = rememberedKeyFormat(forExtension: ext)
                    let key = format.flatMap { KeyVault.load($0) }
                    openStagedBoard(ParseAttempt(
                        file: dest, displayName: displayName, key: key,
                        promptsUsed: 0, triedRemembered: format != nil,
                        rememberFormat: nil, origin: source, libraryID: libraryID, saveToLibrary: saveToLibrary,
                        targetGroupID: targetGroupID,
                        boardQuery: boardQuery, startTour: startTour))
                }
            } catch {
                DispatchQueue.main.async { [self] in
                    if let id = source?.recentId {
                        recentUnavailable(id: id, name: displayName)
                    } else {
                        libraryScreen?.boardOpenFailed(libraryID)
                        postError("Could not read \(displayName): \(error.localizedDescription)")
                        postStatus("")
                    }
                }
            }
        }
    }

    private func handleIncomingTree(url: URL, origin: RecentStore.Origin? = nil,
                                    knownName: String? = nil, libraryID: UUID? = nil,
                                    saveToLibrary: Bool = false, targetGroupID: UUID? = nil, boardQuery: BoardQuery? = nil) {
        let dirName = knownName ??
            sanitizeFileName(url.lastPathComponent.isEmpty ? "board" : url.lastPathComponent)
        postStatus("Parsing \(dirName)…")
        DispatchQueue.global(qos: .userInitiated).async { [self] in
            let scoped = url.startAccessingSecurityScopedResource()
            defer { if scoped { url.stopAccessingSecurityScopedResource() } }
            var bookmarked = origin
            if scoped, bookmarked != nil, bookmarked?.bookmark == nil {
                bookmarked?.bookmark = Self.makeBookmark(url)
            }
            let source = bookmarked
            let fm = FileManager.default
            var isDir: ObjCBool = false
            guard fm.fileExists(atPath: url.path, isDirectory: &isDir), isDir.boolValue else {
                DispatchQueue.main.async { [self] in
                    if let id = source?.recentId {
                        recentUnavailable(id: id, name: dirName)
                    } else {
                        libraryScreen?.boardOpenFailed(libraryID)
                        postError("Could not open the picked folder.")
                        postStatus("")
                    }
                }
                return
            }
            do {
                // Fresh copy every pick — never mix stale and new members.
                let dest = stagingDirectory().appendingPathComponent(sanitizeFileName(dirName), isDirectory: true)
                try fm.createDirectory(at: dest, withIntermediateDirectories: true)
                var copied = 0
                let children = try fm.contentsOfDirectory(
                    at: url, includingPropertiesForKeys: [.isRegularFileKey, .fileSizeKey])
                for child in children {
                    if copied >= maxAscMembers { break }
                    let values = try? child.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey])
                    guard values?.isRegularFile == true else { continue }
                    guard child.lastPathComponent.lowercased().hasSuffix(".asc") else { continue }
                    if let size = values?.fileSize, Int64(size) > maxAscMemberBytes {
                        Self.shellLog.warning("Skipping oversized .asc member")
                        continue
                    }
                    // Coordinated, so a reopened folder on a file provider
                    // (iCloud Drive, …) has its members downloaded first.
                    try Self.coordinatedCopy(
                        from: child,
                        to: dest.appendingPathComponent(sanitizeFileName(child.lastPathComponent)))
                    copied += 1
                }
                DispatchQueue.main.async { [self] in
                    if copied == 0 {
                        if let id = source?.recentId {
                            // The remembered folder no longer holds the set.
                            recentUnavailable(id: id, name: dirName)
                            return
                        }
                        libraryScreen?.boardOpenFailed(libraryID)
                        postError("\(dirName) contains no .asc files — pick the folder holding the parts/pins/… .asc set.")
                        postStatus("")
                        return
                    }
                    // ASC sets are plaintext — no key slot applies.
                    openStagedBoard(ParseAttempt(
                        file: dest, displayName: dirName, key: nil,
                        promptsUsed: 0, triedRemembered: true, rememberFormat: nil,
                        origin: source, libraryID: libraryID, saveToLibrary: saveToLibrary,
                        targetGroupID: targetGroupID, boardQuery: boardQuery))
                }
            } catch {
                DispatchQueue.main.async { [self] in
                    if let id = source?.recentId {
                        recentUnavailable(id: id, name: dirName)
                    } else {
                        libraryScreen?.boardOpenFailed(libraryID)
                        postError("Could not copy \(dirName): \(error.localizedDescription)")
                        postStatus("")
                    }
                }
            }
        }
    }

    private func showAscFolderHint(displayName: String, saveToLibrary: Bool, targetGroupID: UUID?) {
        let alert = UIAlertController(
            title: "Pick the board folder",
            message: "\(displayName) is one member of an eM-Test Expert ICT set — the board is the whole folder (parts/pins/nails/format/nets .asc together). Pick the folder that contains it.",
            preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: "Pick folder", style: .default) { [weak self] _ in
            self?.launchFolderPicker(saveToLibrary: saveToLibrary, targetGroupID: targetGroupID,
                                     from: self?.libraryScreen?.presenter)
        })
        alert.addAction(UIAlertAction(title: "Cancel", style: .cancel))
        (libraryScreen?.presenter ?? self).present(alert, animated: true)
    }

    // MARK: - Parse flow (mirrors MainActivity.parseBoard/handleParseResult)

    private func openStagedBoard(_ attempt: ParseAttempt) {
        // An explicit library selection or destination group takes precedence.
        guard attempt.libraryID == nil, attempt.targetGroupID == nil else {
            parseBoard(attempt)
            return
        }
        LibraryStore.shared.perform({ try $0.matchingBoard(for: attempt.file) }) { [weak self] result in
            var resolved = attempt
            resolved.libraryID = (try? result.get())?.id
            self?.parseBoard(resolved)
        }
    }

    private func parseBoard(_ attempt: ParseAttempt) {
        postStatus("Parsing \(attempt.displayName)…")
        PythonRuntime.shared.call("open_board", [attempt.file.path, attempt.key]) { [weak self] raw in
            self?.handleParseResult(attempt, raw: raw)
        }
    }

    private func handleParseResult(_ attempt: ParseAttempt, raw: String) {
        guard let data = raw.data(using: .utf8),
              let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else {
            libraryScreen?.boardOpenFailed(attempt.libraryID)
            postError("Could not load \(attempt.displayName): malformed parser reply")
            postStatus("")
            return
        }
        if json["ok"] as? Bool == true {
            if let format = attempt.rememberFormat, let key = attempt.key {
                KeyVault.save(format, key: key)
            }
            let components = (json["components"] as? [[String: Any]] ?? []).compactMap { $0["ref"] as? String }
            let references = BoardReferenceIndex(components: Set(components), nets: Set(json["nets"] as? [String] ?? []))
            let opened = OpenBoard(file: attempt.file, name: attempt.displayName,
                                   references: references, diagnosticIndex: DiagnosticBoardIndex(board: json), libraryID: attempt.libraryID)
            hideDiagnostics()
            diagnosticWorkspace = nil
            diagnosticRequest = UUID()
            closeSchematicDock(rememberVisibility: false)
            removeBoardMarkup()
            currentBoard = opened
            workspaceBar.updateBoardControls(nil)
            workspaceState = RepairWorkspaceState()
            workspaceReady = opened.libraryID == nil
            updateWorkspaceBar()
            if let libraryID = opened.libraryID { connectBoardMarkup(to: libraryID) }
            tracesInFlight = false
            let boardID = jsQuote(opened.sessionID.uuidString)
            runJs("if (window.bv) { bv.onBoard(\(raw)); bv.setWorkspaceBoard(\(boardID)); }")
            restoreWorkspace(for: opened, query: attempt.boardQuery, startTour: attempt.startTour)
            if attempt.saveToLibrary {
                saveToLibrary(opened, targetGroupID: attempt.targetGroupID) { [weak self] result in
                    guard let self, self.currentBoard?.sessionID == opened.sessionID else { return }
                    switch result {
                    case .success(let item): self.libraryScreen?.boardOpened(item.id)
                    case .failure:
                        self.postError("The board opened but could not be saved to the library.")
                        self.libraryScreen?.boardOpened(nil)
                    }
                }
            } else {
                libraryScreen?.boardOpened(opened.libraryID)
            }
            postStatus("")
            if let origin = attempt.origin {
                let format = (json["meta"] as? [String: Any])?["format"] as? String ?? ""
                let name = attempt.displayName
                let file = attempt.file
                recentQueue.async { [weak self] in
                    guard let self else { return }
                    self.recent.record(origin: origin, name: name, parsed: file, format: format)
                    self.pushRecent()
                }
            }
            return
        }

        let error = json["error"] as? String ?? ""
        let reason = json["reason"] as? String ?? ""
        guard error == "key_required" else {
            libraryScreen?.boardOpenFailed(attempt.libraryID)
            let message = !reason.isEmpty ? reason : (!error.isEmpty ? error : "unknown error")
            postError("Could not load \(attempt.displayName): \(message)")
            postStatus("")
            return
        }

        var format = json["format"] as? String ?? "unknown"
        if format.isEmpty { format = "unknown" }

        // A remembered key is auto-supplied once, silently — it does not
        // count as a prompt.
        if !attempt.triedRemembered, let saved = KeyVault.load(format) {
            var retry = attempt
            retry.key = saved
            retry.triedRemembered = true
            parseBoard(retry)
            return
        }
        if attempt.promptsUsed >= maxKeyPrompts {
            libraryScreen?.boardOpenFailed(attempt.libraryID)
            postError("Giving up after several attempts — \(attempt.displayName) cannot open without a valid key.")
            postStatus("")
            return
        }

        let failurePrefix: String?
        if attempt.key == nil {
            failurePrefix = nil
        } else if attempt.promptsUsed == 0 {
            failurePrefix = "The remembered key did not work."
        } else {
            failurePrefix = "That key did not work."
        }
        showKeyDialog(displayName: attempt.displayName, format: format,
                      failurePrefix: failurePrefix) { [weak self] entered, remember in
            var retry = attempt
            retry.key = entered
            retry.promptsUsed += 1
            retry.triedRemembered = true
            retry.rememberFormat = remember ? format : nil
            self?.parseBoard(retry)
        } onGiveUp: { [weak self] in
            self?.libraryScreen?.boardOpenFailed(attempt.libraryID)
            self?.postError("Could not open \(attempt.displayName) — a valid key is required.")
            self?.postStatus("")
        }
    }

    private func showKeyDialog(displayName: String, format: String, failurePrefix: String?,
                               onSubmit: @escaping (String, Bool) -> Void,
                               onGiveUp: @escaping () -> Void) {
        let title: String
        let ask: String
        switch format {
        case "fz":
            title = "ASUS FZ key required"
            ask = "\(displayName) is an RC6-encrypted ASUS .fz file and no usable key was available.\n\nPaste the FZKey (44 × 32-bit hex words):"
        case "xzzpcb", "xzz":
            title = "XZZ key required"
            ask = "\(displayName) is a DES-encrypted XZZ .pcb file and no valid key was available.\n\nPaste the XZZ key (16 hex digits):"
        default:
            title = "Decryption key required"
            ask = "\(displayName) needs a decryption key.\n\nPaste the key:"
        }
        let message = failurePrefix.map { "\($0)\n\n\(ask)" } ?? ask

        // Android uses a multi-line field + a "Remember on this device"
        // checkbox; UIAlertController has neither, so remembering becomes a
        // second action. Keys pasted into the single-line field keep their
        // token separators (the parsers tokenize on any whitespace).
        let alert = UIAlertController(title: title, message: message, preferredStyle: .alert)
        alert.addTextField { field in
            field.placeholder = "Key"
            field.autocorrectionType = .no
            field.autocapitalizationType = .none
            field.spellCheckingType = .no
        }
        let submit: (Bool) -> Void = { [weak alert] remember in
            let entered = (alert?.textFields?.first?.text ?? "")
                .trimmingCharacters(in: .whitespacesAndNewlines)
            if entered.isEmpty {
                onGiveUp()   // empty == cancel (viewer.py)
            } else {
                onSubmit(entered, remember)
            }
        }
        alert.addAction(UIAlertAction(title: "Open", style: .default) { _ in submit(false) })
        alert.addAction(UIAlertAction(title: "Open and Remember", style: .default) { _ in submit(true) })
        alert.addAction(UIAlertAction(title: "Cancel", style: .cancel) { _ in onGiveUp() })
        (libraryScreen?.presenter ?? self).present(alert, animated: true)
    }

    // MARK: - Traces

    private func requestTraces() {
        guard let requestedBoard = currentBoard?.sessionID else {
            postError("Open a board first.")
            return
        }
        if tracesInFlight { return }
        tracesInFlight = true
        postStatus("Building topology…")
        PythonRuntime.shared.call("load_traces", ["both-sides"]) { [weak self] raw in
            guard let self, self.currentBoard?.sessionID == requestedBoard else { return }
            self.tracesInFlight = false
            defer { self.postStatus("") }
            guard let data = raw.data(using: .utf8),
                  let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else {
                self.postError("Trace build failed: malformed exporter result")
                return
            }
            if json["ok"] as? Bool == true {
                self.runJs("window.bv && bv.onTraces(\(raw));")
            } else {
                let reason = json["reason"] as? String
                    ?? (json["error"] as? String ?? "unknown error")
                self.postError("Trace build failed: \(reason)")
            }
        }
    }

    // MARK: - Open recent (mirrors MainActivity's "open recent" section)

    /// Must run on recentQueue. Answers with bv.onRecent({items:[…]}).
    private func pushRecent() {
        let json = recent.json()
        DispatchQueue.main.async { [weak self] in
            self?.runJs("window.bv && bv.onRecent && bv.onRecent(\(json));")
        }
    }

    private func requestRecentList() {
        recentQueue.async { [weak self] in self?.pushRecent() }
    }

    private func removeRecent(_ id: String) {
        recentQueue.async { [weak self] in
            guard let self else { return }
            self.recent.remove(id)
            self.pushRecent()
        }
    }

    private func clearRecent() {
        recentQueue.async { [weak self] in
            guard let self else { return }
            self.recent.clear()
            self.pushRecent()
        }
    }

    /// Reopen without the document picker: through the bookmark when it
    /// still resolves, else the app-private copy. Every read failure lands
    /// in recentUnavailable.
    private func openRecent(_ id: String) {
        recentQueue.async { [weak self] in
            guard let self else { return }
            guard let e = self.recent.get(id) else {
                DispatchQueue.main.async {
                    self.postError("That board is no longer in the recent list.")
                }
                self.pushRecent()
                return
            }
            let folder = e.kind == RecentStore.kindFolder
            if let bookmark = e.bookmark, let resolved = self.recent.resolve(bookmark) {
                // A stale bookmark is re-made from the resolved URL while
                // its scope is open (origin.bookmark == nil does that).
                let origin = RecentStore.Origin(
                    kind: e.kind, bookmark: resolved.stale ? nil : bookmark,
                    sourcePath: resolved.url.standardizedFileURL.path, recentId: e.id)
                DispatchQueue.main.async {
                    if folder {
                        self.handleIncomingTree(url: resolved.url, origin: origin, knownName: e.name)
                    } else {
                        self.handleIncomingFile(url: resolved.url, securityScoped: true,
                                                deleteOriginal: false, origin: origin,
                                                knownName: e.name)
                    }
                }
            } else if let copy = self.recent.copyURL(e) {
                let origin = RecentStore.Origin(kind: e.kind, sourcePath: e.sourcePath,
                                                recentId: e.id, fromCopy: true)
                DispatchQueue.main.async {
                    if folder {
                        self.handleIncomingTree(url: copy, origin: origin, knownName: e.name)
                    } else {
                        self.handleIncomingFile(url: copy, securityScoped: false,
                                                deleteOriginal: false, origin: origin,
                                                knownName: e.name)
                    }
                }
            } else {
                DispatchQueue.main.async { self.recentUnavailable(id: e.id, name: e.name) }
            }
        }
    }

    /// A recent entry's source is gone or no longer readable: say so and
    /// offer to forget it (it may only be temporarily away, e.g. an
    /// unreachable file provider, so it is not dropped silently).
    private func recentUnavailable(id: String, name: String) {
        postError("Can't reopen \(name): it was moved or deleted, or TraceKit no longer has access to it.")
        postStatus("")
        requestRecentList()   // refresh the "unavailable" marks
        guard presentedViewController == nil else { return }   // the toast still shows
        let alert = UIAlertController(
            title: "Board unavailable",
            message: "\(name) can't be opened — it was moved or deleted, or TraceKit's access to it was revoked.\n\nRemove it from Recent?",
            preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: "Keep", style: .cancel))
        alert.addAction(UIAlertAction(title: "Remove", style: .destructive) { [weak self] _ in
            self?.removeRecent(id)
        })
        present(alert, animated: true)
    }

    // MARK: - Pickers / secondary screens

    private func launchFilePicker(saveToLibrary: Bool = false, targetGroupID: UUID? = nil,
                                  from presenter: UIViewController? = nil, includingFolders: Bool = false) {
        // Android passes MIME */* and lets the parser decide; same here.
        // Opened in place (asCopy: false) so the pick can be bookmarked for
        // Open recent; handleIncomingFile copies it under the security scope.
        let picker = UIDocumentPickerViewController(
            forOpeningContentTypes: includingFolders ? [.item, .folder] : [.item], asCopy: false)
        picker.delegate = self
        picker.allowsMultipleSelection = false
        pickingFolder = false
        savePickedBoard = saveToLibrary
        pickedGroupID = targetGroupID
        (presenter ?? self).present(picker, animated: true)
    }

    private func launchFolderPicker(saveToLibrary: Bool = false, targetGroupID: UUID? = nil, from presenter: UIViewController? = nil) {
        let picker = UIDocumentPickerViewController(forOpeningContentTypes: [.folder])
        picker.delegate = self
        picker.allowsMultipleSelection = false
        pickingFolder = true
        savePickedBoard = saveToLibrary
        pickedGroupID = targetGroupID
        (presenter ?? self).present(picker, animated: true)
    }

    private func launchKeyManager() {
        let manager = KeyManagerViewController()
        manager.modalPresentationStyle = .formSheet
        present(manager, animated: true)
    }
}

// MARK: - TraceKit workspace

extension ViewController {
    private func openPractice(startTour: Bool) {
        guard !loadingPractice, presentedViewController == nil else { return }
        boardMarkup?.setEditing(false)
        loadingPractice = true
        LibraryStore.shared.perform({ store in
            let item = try store.practiceGroup()
            return (item, try store.asset(item))
        }) { [weak self] result in
            guard let self else { return }
            self.loadingPractice = false
            switch result {
            case .success(let (item, url)):
                self.handleIncomingFile(url: url, securityScoped: false, deleteOriginal: false,
                                        knownName: item.name, libraryID: item.id, startTour: startTour)
            case .failure:
                self.postError("The practice files could not be added to the Library.")
            }
        }
    }

    private func openLibrary() {
        hideDiagnostics()
        diagnosticRequest = UUID()
        diagnosticWorkspace = nil
        guard presentedViewController == nil else { return }
        boardMarkup?.setEditing(false)
        let library = LibraryViewController(canSaveBoard: currentBoard.map { $0.libraryID == nil } ?? false,
                                            theme: appearance.interfaceTheme, activeBoardID: currentBoard?.libraryID)
        libraryScreen = library
        library.onImportBoard = { [weak self] folder, groupID, presenter in
            if folder {
                self?.launchFolderPicker(saveToLibrary: true, targetGroupID: groupID, from: presenter)
            } else {
                self?.launchFilePicker(saveToLibrary: true, targetGroupID: groupID, from: presenter)
            }
        }
        library.onOpenBoard = { [weak self] item, url, query, location in
            self?.openLibraryBoard(item, at: url, query: query, location: location)
        }
        library.onSaveBoard = { [weak self] done in
            guard let self, let board = self.currentBoard else { done(false); return }
            self.saveToLibrary(board) { result in
                if case .success = result { done(true) } else { done(false) }
            }
        }
        library.onPairingChanged = { [weak self] boardID, schematicID in
            guard let self, self.currentBoard?.libraryID == boardID else { return }
            self.closeSchematicDock()
            self.workspaceState.keepSchematic(schematicID)
            self.persistWorkspace()
            self.updateWorkspaceBar()
        }
        library.onDelete = { [weak self] id in
            if self?.currentBoard?.libraryID == id {
                self?.closeSchematicDock()
                self?.currentBoard?.libraryID = nil
                self?.workspaceState.keepSchematic(nil)
                self?.removeBoardMarkup(resetViewport: false)
                self?.updateWorkspaceBar()
            } else if let self, self.workspaceState.schematic?.location.documentID == id ||
                        self.workspaceState.visibleSchematicID == id ||
                        self.workspaceState.references.contains(where: { $0.location.documentID == id }) {
                self.closeSchematicDock()
                self.workspaceState.keepSchematic(nil)
                self.persistWorkspace()
                self.updateWorkspaceBar()
            }
        }
        present(LibraryOverlayViewController(library: library, theme: appearance.interfaceTheme), animated: true)
    }

    private func openLibraryBoard(_ item: LibraryItem, at url: URL, query: String?, location: SchematicLocation?) {
        let lookup = query.map { BoardQuery(text: $0, aliases: item.schematicAliases ?? [], location: location) }
        if let lookup, let currentBoard, currentBoard.libraryID == item.id {
            resolveBoardQuery(lookup, on: currentBoard)
            libraryScreen?.boardOpened(item.id)
        } else if item.kind == .boardFolder {
            handleIncomingTree(url: url, knownName: item.name, libraryID: item.id, boardQuery: lookup)
        } else {
            handleIncomingFile(url: url, securityScoped: false, deleteOriginal: false,
                               knownName: item.name, libraryID: item.id, boardQuery: lookup)
        }
    }

    private func restoreWorkspace(for opened: OpenBoard, query: BoardQuery?, startTour: Bool) {
        func revealRequestedContent() {
            if let query { resolveBoardQuery(query, on: opened) }
            else if startTour { runJs("window.bv?.startTour();") }
        }
        guard let libraryID = opened.libraryID else {
            revealRequestedContent()
            return
        }
        LibraryStore.shared.perform({ try $0.workspace(for: libraryID) }) { [weak self] result in
            guard let self, self.currentBoard?.sessionID == opened.sessionID,
                  self.currentBoard?.libraryID == libraryID else { return }
            if let saved = try? result.get() {
                let initialBoard = self.workspaceState.board
                self.workspaceState = saved
                self.workspaceState.board = saved.board ?? initialBoard
                if let camera = saved.board, let payload = self.workspaceJSON(camera) {
                    let boardID = self.jsQuote(opened.sessionID.uuidString)
                    self.runJs("window.bv?.restoreBoardViewport(\(boardID), \(payload));")
                }
                if query == nil, !startTour, saved.visibleSchematicID != nil {
                    self.followBoardSelection(nil, component: nil, pin: nil, manual: true, restoring: true)
                }
            }
            self.workspaceReady = true
            self.updateWorkspaceBar()
            revealRequestedContent()
        }
    }

    private func workspaceJSON<T: Encodable>(_ value: T) -> String? {
        (try? JSONEncoder().encode(value)).flatMap { String(data: $0, encoding: .utf8) }
    }

    private func persistWorkspace() {
        guard workspaceReady, let boardID = currentBoard?.libraryID else { return }
        let state = workspaceState
        LibraryStore.shared.perform({ try $0.saveWorkspace(state, for: boardID) }) { _ in }
    }

    @objc private func captureWorkspaceForBackground() {
        if let schematic = schematicDock?.topViewController as? SchematicViewController {
            saveSchematicViewport(from: schematic)
        }
    }

    private func saveSchematicViewport(from schematic: SchematicViewController) {
        guard let viewport = schematic.viewport, viewport != workspaceState.schematic else { return }
        workspaceState.schematic = viewport
        persistWorkspace()
    }

    private func rememberCrossReference(_ reference: CrossReference) {
        guard workspaceState.references.first != reference else { return }
        workspaceState.remember(reference)
        persistWorkspace()
        updateWorkspaceBar()
    }

    private func updateWorkspaceBar() {
        let menu: UIMenu?
        if workspaceState.references.isEmpty {
            menu = nil
        } else {
            menu = UIMenu(title: "Reference History", children: workspaceState.references.map { reference in
                UIMenu(title: "\(reference.label) · Page \(reference.location.pageIndex + 1)", children: [
                    UIAction(title: "Show on Board", image: UIImage(systemName: "rectangle")) { [weak self] _ in
                        self?.showReferenceOnBoard(reference)
                    },
                    UIAction(title: "Show in Schematic", image: UIImage(systemName: "doc.richtext")) { [weak self] _ in
                        self?.followBoardSelection(nil, component: nil, pin: nil, manual: true, location: reference.location)
                    }
                ])
            })
        }
        workspaceBar.update(board: currentBoard?.name, schematicVisible: schematicDock != nil, historyMenu: menu)
    }

    private func openWorkspaceHelp() {
        closeSchematicDock()
        hideDiagnostics { [weak self] in self?.runJs("window.bv?.showGuide();") }
    }

    private func switchWorkspacePane() {
        if schematicDock != nil { closeSchematicDock() }
        else { followBoardSelection(nil, component: nil, pin: nil, manual: true) }
    }

    private func showReferenceOnBoard(_ reference: CrossReference) {
        guard let opened = currentBoard, opened.references.contains(reference.identifier) else { return }
        if !usesWideWorkspace { closeSchematicDock() }
        let identifier = reference.identifier
        if let component = reference.component, let pin = reference.pin,
           let point = opened.diagnosticIndex.resolve(DiagnosticPin(reference: component, pin: pin, net: identifier.value)) {
            showBoardNote(LibraryNote.Target(reference: point.reference.reference, pin: point.reference.pin),
                          sessionID: opened.sessionID)
        } else {
            showBoardNote(LibraryNote.Target(reference: identifier.kind == .component ? identifier.value : nil,
                                            net: identifier.kind == .net ? identifier.value : nil),
                          sessionID: opened.sessionID)
        }
        rememberCrossReference(reference)
    }

    private func resolveBoardQuery(_ query: BoardQuery, on opened: OpenBoard) {
        let matches = opened.references.matches(query.text, aliases: query.aliases)
        func show(_ identifier: BoardIdentifier) {
            guard currentBoard?.sessionID == opened.sessionID else { return }
            if presentedViewController is LibraryOverlayViewController { libraryScreen?.showRepairWorkspace() }
            if let location = query.location {
                showReferenceOnBoard(CrossReference(identifier: identifier, component: nil, pin: nil, location: location))
            } else {
                if !usesWideWorkspace { closeSchematicDock() }
                let target = LibraryNote.Target(reference: identifier.kind == .component ? identifier.value : nil,
                                                net: identifier.kind == .net ? identifier.value : nil)
                showBoardNote(target, sessionID: opened.sessionID)
            }
        }
        switch matches.count {
        case 0:
            let presenter = (presentedViewController is LibraryOverlayViewController) ? libraryScreen?.presenter : nil
            (presenter ?? self).showWorkspaceError("No board component or net matches \(query.text).")
        case 1:
            show(matches[0])
        default:
            let alert = UIAlertController(title: "Choose a Board Match", message: query.text, preferredStyle: .alert)
            for match in matches {
                alert.addAction(UIAlertAction(title: match.description, style: .default) { _ in show(match) })
            }
            alert.addAction(UIAlertAction(title: "Cancel", style: .cancel))
            let presenter = (presentedViewController is LibraryOverlayViewController) ? libraryScreen?.presenter : nil
            (presenter ?? self).present(alert, animated: true)
        }
    }

    private func followBoardSelection(_ identifier: BoardIdentifier?, component: String?, pin: String?, manual: Bool,
                                      diagnosticPage: Int? = nil, location: SchematicLocation? = nil,
                                      restoring: Bool = false) {
        guard manual || schematicDock != nil else { return }
        guard let opened = currentBoard, restoring || presentedViewController == nil,
              identifier.map(opened.references.contains) ?? manual else { return }
        guard let boardID = opened.libraryID else {
            if manual && !restoring { showWorkspaceError("Save this board to the library and pair a schematic in its board group.") }
            return
        }
        let fallback = component.map { BoardIdentifier(kind: .component, value: $0) }
            .flatMap { opened.references.contains($0) ? $0 : nil }
        func navigate(_ schematic: SchematicViewController) {
            if let location { schematic.showLocation(location) }
            else if let diagnosticPage { schematic.showDiagnosticPage(diagnosticPage) }
            else if let identifier { schematic.follow(identifier, component: fallback, pin: pin) }
        }
        if let schematic = schematicDock?.topViewController as? SchematicViewController {
            navigate(schematic)
            return
        }
        let request = UUID()
        probeRequest = request
        LibraryStore.shared.perform({ store -> (LibraryItem, LibraryItem, URL)? in
            let board = try store.item(boardID)
            guard let schematicID = board.schematicID else { return nil }
            let item = try store.item(schematicID)
            return (board, item, try store.asset(item))
        }) { [weak self] result in
            guard let self, self.probeRequest == request, restoring || self.presentedViewController == nil,
                  self.currentBoard?.sessionID == opened.sessionID else { return }
            guard case .success(let (board, item, source)?) = result else {
                if manual && !restoring {
                    let message: String
                    if case .failure = result { message = "This board group’s schematic could not be opened." }
                    else { message = "Pair a schematic from this board’s group in the library." }
                    self.showWorkspaceError(message)
                }
                return
            }
            self.hideDiagnostics()
            self.boardMarkup?.setEditing(false)
            self.workspaceState.keepSchematic(item.id)
            let schematic = SchematicViewController(item: item, source: source, board: board)
            schematic.onDismissDock = { [weak self] in self?.closeSchematicDock() }
            if identifier == nil, diagnosticPage == nil, location == nil {
                schematic.restoreViewport(self.workspaceState.schematic)
            }
            schematic.onTapLabel = { [weak self, weak schematic] label, location in
                guard let self, let schematic, self.currentBoard?.sessionID == opened.sessionID,
                      opened.references.matches(label, aliases: schematic.aliases).count == 1 else { return false }
                self.resolveBoardQuery(BoardQuery(text: label, aliases: schematic.aliases, location: location), on: opened)
                return true
            }
            schematic.onShowOnBoard = { [weak self, weak schematic] label, location in
                guard let self, let schematic, self.currentBoard?.sessionID == opened.sessionID else { return }
                self.resolveBoardQuery(BoardQuery(text: label, aliases: schematic.aliases, location: location), on: opened)
            }
            schematic.onReferenceShown = { [weak self, weak schematic] reference in
                guard let self, let schematic, self.schematicDock?.topViewController === schematic else { return }
                self.rememberCrossReference(reference)
            }
            schematic.onViewportChanged = { [weak self, weak schematic] in
                guard let self, let schematic else { return }
                self.schematicSave?.cancel()
                let pending = DispatchWorkItem { [weak self, weak schematic] in
                    guard let self, let schematic, self.schematicDock?.topViewController === schematic else { return }
                    self.saveSchematicViewport(from: schematic)
                }
                self.schematicSave = pending
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.25, execute: pending)
            }
            schematic.navigationItem.leftBarButtonItem = UIBarButtonItem(systemItem: .close, primaryAction: UIAction { [weak self] _ in
                self?.closeSchematicDock()
            })
            schematic.navigationItem.leftBarButtonItem?.accessibilityLabel = "Close Schematic"
            let dock = UINavigationController(rootViewController: schematic)
            schematic.installDockGestures(on: dock.navigationBar)
            self.schematicDock = dock
            self.workspaceState.visibleSchematicID = item.id
            self.addChild(dock)
            dock.view.translatesAutoresizingMaskIntoConstraints = false
            self.view.insertSubview(dock.view, belowSubview: self.workspaceDivider)
            self.layoutSchematicDock()
            dock.didMove(toParent: self)
            navigate(schematic)
            self.view.layoutIfNeeded()
            self.updateWorkspaceBar()
            self.persistWorkspace()
        }
    }

    private func layoutSchematicDock() {
        guard let dock = schematicDock else { return }
        let sideBySide = usesWideWorkspace
        if sideBySide == dockIsSideBySide {
            refreshSchematicWidth()
            return
        }
        dockIsSideBySide = sideBySide
        (dock.topViewController as? SchematicViewController)?.setDockDirection(sideBySide ? .right : .down)
        NSLayoutConstraint.deactivate(dockConstraints + [webTrailing, webBottom])
        let pane = dock.view!
        dockConstraints = [
            pane.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            pane.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            pane.topAnchor.constraint(equalTo: workspaceBar.bottomAnchor)
        ]
        webBottom = webView.bottomAnchor.constraint(equalTo: view.bottomAnchor)
        workspaceDivider.isHidden = !sideBySide
        webView.isHidden = !sideBySide
        boardMarkup?.isHidden = !sideBySide
        if sideBySide {
            let width = pane.widthAnchor.constraint(equalToConstant: 0)
            schematicWidth = width
            refreshSchematicWidth()
            webTrailing = webView.trailingAnchor.constraint(equalTo: workspaceDivider.leadingAnchor)
            dockConstraints += [
                width,
                workspaceDivider.trailingAnchor.constraint(equalTo: pane.leadingAnchor),
                workspaceDivider.topAnchor.constraint(equalTo: pane.topAnchor),
                workspaceDivider.bottomAnchor.constraint(equalTo: pane.bottomAnchor),
                workspaceDivider.widthAnchor.constraint(equalToConstant: 12)
            ]
        } else {
            schematicWidth = nil
            webTrailing = webView.trailingAnchor.constraint(equalTo: view.trailingAnchor)
            dockConstraints.append(pane.leadingAnchor.constraint(equalTo: view.leadingAnchor))
        }
        NSLayoutConstraint.activate(dockConstraints + [webTrailing, webBottom])
    }

    private func refreshSchematicWidth() {
        guard let schematicWidth else { return }
        let available = view.bounds.width - 12
        let fraction = workspaceState.preferredSplitFraction
        let width = min(available - 360, max(360, (available * CGFloat(fraction)).rounded()))
        if schematicWidth.constant != width { schematicWidth.constant = width }
        workspaceDivider.accessibilityValue = "\(Int((width / available * 100).rounded())) percent"
    }

    @objc private func resizeSchematic(_ gesture: UIPanGestureRecognizer) {
        guard let schematicWidth, view.bounds.width > 12 else { return }
        let delta = gesture.translation(in: view).x
        gesture.setTranslation(.zero, in: view)
        let fraction = Double((schematicWidth.constant - delta) / (view.bounds.width - 12))
        setSplitFraction(fraction, save: gesture.state == .ended || gesture.state == .cancelled)
    }

    private func setSplitFraction(_ fraction: Double, save: Bool) {
        workspaceState.splitFraction = min(0.60, max(0.32, fraction))
        refreshSchematicWidth()
        if save { persistWorkspace() }
    }

    private func closeSchematicDock(rememberVisibility: Bool = true) {
        probeRequest = UUID()
        guard let dock = schematicDock else { return }
        schematicSave?.cancel()
        if rememberVisibility { workspaceState.visibleSchematicID = nil }
        if let schematic = dock.topViewController as? SchematicViewController {
            saveSchematicViewport(from: schematic)
            schematic.closeDockPreview()
        }
        persistWorkspace()
        NSLayoutConstraint.deactivate(dockConstraints + [webTrailing, webBottom])
        dockConstraints = []
        dock.willMove(toParent: nil)
        dock.view.removeFromSuperview()
        dock.removeFromParent()
        schematicDock = nil
        schematicWidth = nil
        dockIsSideBySide = nil
        workspaceDivider.isHidden = true
        webView.isHidden = false
        boardMarkup?.isHidden = false
        webTrailing = webView.trailingAnchor.constraint(equalTo: view.trailingAnchor)
        webBottom = webView.bottomAnchor.constraint(equalTo: view.bottomAnchor)
        NSLayoutConstraint.activate([webTrailing, webBottom])
        updateWorkspaceBar()
    }

    private func saveToLibrary(_ board: OpenBoard, targetGroupID: UUID? = nil,
                               completion: @escaping (Result<LibraryItem, Error>) -> Void) {
        if let id = board.libraryID {
            LibraryStore.shared.perform({ try $0.item(id) }, completion: completion)
            return
        }
        let id = board.sessionID
        if boardSaves[id] != nil {
            boardSaves[id]?.append(completion)
            return
        }
        boardSaves[id] = [completion]
        LibraryStore.shared.perform({ store in
            let kind: LibraryItem.Kind = board.file.hasDirectoryPath ? .boardFolder : .board
            let copy: (URL) throws -> Void = { destination in
                try FileManager.default.copyItem(at: board.file, to: destination)
            }
            if let targetGroupID {
                return try store.attachBoard(to: targetGroupID, name: board.name, kind: kind, copy: copy)
            }
            if let existing = try? store.matchingBoard(for: board.file) { return existing }
            return try store.add(name: board.name, kind: kind, copy: copy)
        }) { [weak self] result in
            guard let self else { return }
            if case .success(let item) = result, self.currentBoard?.sessionID == id {
                self.currentBoard?.libraryID = item.id
                self.workspaceReady = true
                self.connectBoardMarkup(to: item.id)
                self.persistWorkspace()
            }
            let completions = self.boardSaves.removeValue(forKey: id) ?? []
            for finish in completions { finish(result) }
        }
    }

    private func openBoardNotes(_ target: LibraryNote.Target) {
        guard let board = currentBoard, presentedViewController == nil else { return }
        boardMarkup?.setEditing(false)
        let showNotes: () -> Void = { [weak self] in
            self?.saveToLibrary(board) { [weak self] result in
                guard let self, self.currentBoard?.sessionID == board.sessionID,
                      self.presentedViewController == nil else { return }
                switch result {
                case .success(let item):
                    let list = AnnotationListViewController(item: item, target: target, onUpdate: { _ in },
                                                            onShow: { [weak self] target in
                        self?.showBoardNote(target, sessionID: board.sessionID)
                    })
                    let nav = UINavigationController(rootViewController: list)
                    nav.modalPresentationStyle = .formSheet
                    self.present(nav, animated: true)
                case .failure:
                    self.showWorkspaceError("This board could not be saved to the library.")
                }
            }
        }
        if board.libraryID != nil || boardSaves[board.sessionID] != nil {
            showNotes()
        } else {
            let alert = UIAlertController(title: "Save Board to Library?",
                                          message: "Board annotations are stored with a local library copy.",
                                          preferredStyle: .alert)
            alert.addAction(UIAlertAction(title: "Cancel", style: .cancel))
            alert.addAction(UIAlertAction(title: "Save and Continue", style: .default) { _ in
                showNotes()
            })
            present(alert, animated: true)
        }
    }

    private func showBoardNote(_ target: LibraryNote.Target, sessionID: UUID) {
        guard currentBoard?.sessionID == sessionID, pageReady,
              let data = try? JSONEncoder().encode(target),
              let arguments = try? JSONSerialization.jsonObject(with: data) else { return }
        webView.callAsyncJavaScript("window.bv?.showBoardNote(boardID, target)",
                                    arguments: ["boardID": sessionID.uuidString, "target": arguments],
                                    in: nil, in: .page, completionHandler: nil)
    }

    private func openSettings() {
        guard presentedViewController == nil else { return }
        boardMarkup?.setEditing(false)
        let settings = SettingsViewController(appearance: appearance, onChange: { [weak self] appearance in
            guard let self else { return }
            self.appearance = appearance
            appearance.save()
            self.applyNativeAppearance()
            self.runJs("window.bv && bv.setAppearance(\(self.appearanceJSON));")
        }, onAbout: { [weak self] in self?.runJs("window.bv?.showAbout();") })
        let nav = UINavigationController(rootViewController: settings)
        nav.modalPresentationStyle = .formSheet
        present(nav, animated: true)
    }

    private func connectBoardMarkup(to itemID: UUID) {
        guard boardMarkup == nil else { return }
        let markup = MarkupDocument(itemID: itemID)
        let overlay = BoardMarkupOverlay(markup: markup, presenter: self)
        overlay.onEditingChanged = { [weak self] editing in self?.runJs("window.bv?.setBoardMarkupEditing(\(editing));") }
        overlay.onNavigate = { [weak self, weak overlay] location, delta, scale in
            guard let self, let overlay, let session = self.currentBoard?.sessionID else { return }
            let point = self.webView.convert(location, from: overlay)
            self.runJs("window.bv?.navigateMarkup(\(jsQuote(session.uuidString)), \(point.x), \(point.y), \(delta.x), \(delta.y), \(scale));")
        }
        overlay.drawWithFinger = appearance.drawWithFinger
        boardMarkup = overlay
        view.insertSubview(overlay, aboveSubview: webView)
        updateBoardMarkupFrame()
        markup.load { [weak self, weak overlay] loaded in
            guard let self, let overlay, self.boardMarkup === overlay else { return }
            if !loaded {
                self.removeBoardMarkup(resetViewport: false)
                return
            }
            self.updateBoardMarkupFrame()
            if self.wantsBoardMarkup { overlay.setEditing(true) }
            self.wantsBoardMarkup = false
        }
    }

    private func removeBoardMarkup(resetViewport: Bool = true) {
        boardMarkup?.setEditing(false)
        boardMarkup?.removeFromSuperview()
        boardMarkup = nil
        if resetViewport { boardMarkupViewport = nil }
        wantsBoardMarkup = false
    }

    private func openBoardMarkup() {
        hideDiagnostics()
        guard let board = currentBoard, presentedViewController == nil else { return }
        if let boardMarkup {
            boardMarkup.drawWithFinger = appearance.drawWithFinger
            if boardMarkup.markup.ready { boardMarkup.setEditing(true) }
            else { wantsBoardMarkup = true }
            return
        }
        let start: () -> Void = { [weak self] in
            guard let self else { return }
            self.wantsBoardMarkup = true
            self.saveToLibrary(board) { [weak self] result in
                guard let self, self.currentBoard?.sessionID == board.sessionID else { return }
                switch result {
                case .success(let item): self.connectBoardMarkup(to: item.id)
                case .failure:
                    self.wantsBoardMarkup = false
                    self.showWorkspaceError("Save the board to the library to keep its markup.")
                }
            }
        }
        if board.libraryID != nil {
            start()
        } else {
            let alert = UIAlertController(title: "Save Board to Library?", message: "Markup is saved with the board’s local library copy.", preferredStyle: .alert)
            alert.addAction(UIAlertAction(title: "Cancel", style: .cancel))
            alert.addAction(UIAlertAction(title: "Save and Mark Up", style: .default) { _ in start() })
            present(alert, animated: true)
        }
    }

    private func openDiagnostics() {
        guard let opened = currentBoard, presentedViewController == nil else { return }
        if let diagnosticWorkspace {
            if diagnosticDock != nil { hideDiagnostics() }
            else { presentDiagnostics(diagnosticWorkspace) }
            return
        }

        let request = UUID()
        diagnosticRequest = request
        guard let profilesURL = Bundle.main.url(forResource: "DiagnosticProfiles", withExtension: "json") else {
            showWorkspaceError("The bundled diagnostic workflow could not be found.")
            return
        }
        LibraryStore.shared.perform({ store in
            let libraryItem = opened.libraryID.flatMap { try? store.item($0) }
            let schematic = libraryItem?.schematicID.flatMap { try? store.item($0) }
            let schematicURL = schematic.flatMap { try? store.asset($0) }
            return (schematic?.name, schematic?.id, schematicURL)
        }) { [weak self] documents in
            guard let self else { return }
            let (schematicName, schematicID, schematicURL) = (try? documents.get()) ?? (nil, nil, nil)
            self.recentQueue.async { [weak self] in
                let board = DiagnosticDocument(libraryID: opened.libraryID,
                                               fingerprint: try? DocumentFingerprint.compute(of: opened.file))
                let pdf = schematicURL.map {
                    DiagnosticDocument(libraryID: schematicID, fingerprint: try? DocumentFingerprint.compute(of: $0))
                }
                let loaded = Result { (try DiagnosticProfile.load(from: profilesURL), try DiagnosticStore.local.load()) }
                DispatchQueue.main.async { [weak self] in
                    guard let self, self.diagnosticRequest == request,
                          self.currentBoard?.sessionID == opened.sessionID, self.presentedViewController == nil else { return }
                    guard case .success(let (profiles, inventory)) = loaded else {
                        self.showWorkspaceError("The diagnostic profiles or session folder could not be read.")
                        return
                    }
                    let workspace = DiagnosticWorkspace(board: opened.diagnosticIndex, boardName: opened.name,
                                                        schematicName: schematicName, boardDocument: board,
                                                        schematicDocument: pdf, profiles: profiles, store: .local, inventory: inventory)
                    self.configureDiagnostics(workspace, opened: opened)
                    self.diagnosticWorkspace = workspace
                    self.presentDiagnostics(workspace)
                }
            }
        }
    }

    private func configureDiagnostics(_ workspace: DiagnosticWorkspace, opened: OpenBoard) {
        let boardID = jsQuote(opened.sessionID.uuidString)
        workspace.onClose = { [weak self] in self?.hideDiagnostics() }
        workspace.onShowPoint = { [weak self] point in
            guard let self, self.currentBoard?.sessionID == opened.sessionID else { return }
            let target = point.flatMap { point in
                try? JSONSerialization.data(withJSONObject: ["reference": point.reference.reference,
                    "pin": point.reference.pin, "net": point.reference.net, "side": point.side, "netID": point.netID])
            }.flatMap { String(data: $0, encoding: .utf8) } ?? "null"
            self.withBoardVisible {
                self.runJs("window.bv?.showDiagnosticPoint(\(boardID), \(target));")
            }
        }
        workspace.onSearchBoard = { [weak self] name in
            guard let self, self.currentBoard?.sessionID == opened.sessionID else { return }
            self.withBoardVisible {
                self.runJs("window.bv?.searchDiagnosticNet(\(boardID), \(self.jsQuote(name)));")
            }
        }
        workspace.onSchematic = { [weak self] net, page in
            guard let self, self.currentBoard?.sessionID == opened.sessionID else { return }
            self.hideDiagnostics {
                let net = net.flatMap { opened.diagnosticIndex.netID($0).map { opened.diagnosticIndex.nets[$0] } }
                self.followBoardSelection(net.map { BoardIdentifier(kind: .net, value: $0) },
                                          component: nil, pin: nil, manual: true, diagnosticPage: page)
            }
        }
        workspace.onShare = { [weak self] urls in
            guard let self else { return }
            let presenter = self.presentedViewController ?? self
            let share = UIActivityViewController(activityItems: urls, applicationActivities: nil)
            share.popoverPresentationController?.sourceView = presenter.view
            share.popoverPresentationController?.sourceRect = CGRect(x: presenter.view.bounds.midX,
                                                                       y: presenter.view.bounds.midY, width: 1, height: 1)
            share.completionWithItemsHandler = { _, _, _, _ in
                if let folder = urls.first?.deletingLastPathComponent() { try? FileManager.default.removeItem(at: folder) }
            }
            presenter.present(share, animated: true)
        }
    }

    private func withBoardVisible(_ action: @escaping () -> Void) {
        if presentedViewController is UIHostingController<DiagnosticWorkspaceView> {
            hideDiagnostics(completion: action)
        } else {
            action()
        }
    }

    private func presentDiagnostics(_ workspace: DiagnosticWorkspace) {
        guard presentedViewController == nil, diagnosticDock == nil else { return }
        boardMarkup?.setEditing(false)
        closeSchematicDock()
        let host = UIHostingController(rootView: DiagnosticWorkspaceView(model: workspace))
        if !usesWideWorkspace {
            host.modalPresentationStyle = .pageSheet
            present(host, animated: true)
            host.presentationController?.delegate = self
            return
        }
        addChild(host)
        host.view.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(host.view)
        NSLayoutConstraint.deactivate([webTrailing])
        webTrailing = webView.trailingAnchor.constraint(equalTo: host.view.leadingAnchor)
        diagnosticConstraints = [
            host.view.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            host.view.topAnchor.constraint(equalTo: workspaceBar.bottomAnchor),
            host.view.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            host.view.widthAnchor.constraint(equalTo: view.widthAnchor, multiplier: 0.40)
        ]
        NSLayoutConstraint.activate(diagnosticConstraints + [webTrailing])
        diagnosticDock = host
        host.didMove(toParent: self)
    }

    private func hideDiagnostics(completion: (() -> Void)? = nil) {
        if presentedViewController is UIHostingController<DiagnosticWorkspaceView> {
            diagnosticWorkspace?.suspend()
            dismiss(animated: true, completion: completion)
            return
        }
        if let dock = diagnosticDock {
            diagnosticWorkspace?.suspend()
            dock.willMove(toParent: nil)
            NSLayoutConstraint.deactivate(diagnosticConstraints + [webTrailing])
            diagnosticConstraints = []
            dock.view.removeFromSuperview()
            dock.removeFromParent()
            diagnosticDock = nil
            webTrailing = webView.trailingAnchor.constraint(equalTo: view.trailingAnchor)
            webTrailing.isActive = true
        }
        completion?()
    }

    private func updateBoardMarkupFrame() {
        guard let pose = boardMarkupViewport else { return }
        boardMarkup?.show(pose.surface, in: webView.convert(pose.frame, to: view),
                          projection: pose.projection, secondProjection: pose.secondProjection,
                          occlusions: pose.occlusions)
    }

    private func setBoardMarkupViewport(_ raw: [Double], side: Int, occlusions: [[Double]]) {
        guard raw.count == (side == -1 ? 16 : 10), raw.allSatisfy(\.isFinite),
              raw[2] > 0, raw[3] > 0 else { return }
        func projection(at i: Int) -> CGAffineTransform? {
            let matrix = CGAffineTransform(a: raw[i], b: raw[i + 1], c: raw[i + 2], d: raw[i + 3],
                                           tx: raw[i + 4], ty: raw[i + 5])
            return abs(matrix.a * matrix.d - matrix.b * matrix.c) > 1e-12 ? matrix : nil
        }
        guard let primary = projection(at: 4) else { return }
        let exclusions = occlusions.prefix(5).compactMap { rect -> CGRect? in
            guard rect.count == 4, rect.allSatisfy(\.isFinite), rect[2] > 0, rect[3] > 0 else { return nil }
            return CGRect(x: rect[0], y: rect[1], width: rect[2], height: rect[3])
        }
        boardMarkupViewport = (side == 1 ? "bottom" : "top",
                               CGRect(x: raw[0], y: raw[1], width: raw[2], height: raw[3]),
                               primary, side == -1 ? projection(at: 10) : nil, exclusions)
        updateBoardMarkupFrame()
    }
}

// MARK: - WKScriptMessageHandler (the window.Android side)

extension ViewController: WKScriptMessageHandler {
    func userContentController(_ userContentController: WKUserContentController,
                               didReceive message: WKScriptMessage) {
        guard message.name == "bridge",
              message.frameInfo.isMainFrame,
              let rendererURL,
              message.frameInfo.request.url?.standardizedFileURL == rendererURL.standardizedFileURL,
              let body = message.body as? [String: Any],
              let cmd = body["cmd"] as? String else { return }
        switch cmd {
        case "toolbarState":
            if let boardID = body["boardID"] as? String, currentBoard?.sessionID.uuidString == boardID,
               let state = body["state"] as? [String: Any] {
                workspaceBar.updateBoardControls(state)
            }
        case "boardViewport":
            if let boardID = body["boardID"] as? String, currentBoard?.sessionID.uuidString == boardID,
               let pose = body["pose"] as? [String: Any], let viewport = BoardViewport(message: pose),
               workspaceState.board != viewport {
                workspaceState.board = viewport
                persistWorkspace()
            }
        case "openPractice":
            openPractice(startTour: body["tour"] as? Bool == true)
        case "openDiagnostics":
            if let boardID = body["boardID"] as? String, currentBoard?.sessionID.uuidString == boardID {
                openDiagnostics()
            }
        case "openBoardMarkup":
            if let boardID = body["boardID"] as? String, currentBoard?.sessionID.uuidString == boardID {
                openBoardMarkup()
            }
        case "markupViewport":
            if let boardID = body["boardID"] as? String, currentBoard?.sessionID.uuidString == boardID,
               let side = body["side"] as? Int, let raw = body["pose"] as? [Double] {
                setBoardMarkupViewport(raw, side: side,
                                       occlusions: body["occlusions"] as? [[Double]] ?? [])
            }
        case "setOverviewVisible":
            if let visible = body["visible"] as? Bool {
                appearance.overviewVisible = visible
                appearance.save()
            }
        case "openBoardNotes":
            if let boardID = body["boardID"] as? String, currentBoard?.sessionID.uuidString == boardID,
               let target = body["target"] as? [String: String] {
                openBoardNotes(LibraryNote.Target(reference: target["reference"], pin: target["pin"], net: target["net"]))
            }
        case "followSelection":
            if let boardID = body["boardID"] as? String, currentBoard?.sessionID.uuidString == boardID,
               let rawKind = body["kind"] as? String, let kind = BoardIdentifier.Kind(rawValue: rawKind),
               let text = body["value"] as? String, !text.isEmpty {
                followBoardSelection(BoardIdentifier(kind: kind, value: text),
                                     component: body["component"] as? String, pin: body["pin"] as? String,
                                     manual: body["manual"] as? Bool == true)
            }
        case "openFilePicker":
            launchFilePicker()
        case "openFolderPicker":
            launchFolderPicker()
        case "loadTraces":
            requestTraces()
        case "openKeyManager":
            launchKeyManager()
        case "openLicenses":
            present(LicensesViewController(), animated: true)
        case "listRecent":
            requestRecentList()
        case "openRecent":
            if let id = body["id"] as? String { openRecent(id) }
        case "removeRecent":
            if let id = body["id"] as? String { removeRecent(id) }
        case "clearRecent":
            clearRecent()
        case "openUrl":
            let raw = body["url"] as? String ?? ""
            if Self.isAllowedExternalURL(raw), let url = URL(string: raw) {
                UIApplication.shared.open(url)
            } else {
                Self.shellLog.error("Refused an external URL")
            }
        default:
            break
        }
    }
}

// MARK: - WKNavigationDelegate (pageReady gate)

extension ViewController: WKNavigationDelegate {
    func webView(_ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction,
                 decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
        guard navigationAction.targetFrame?.isMainFrame == true,
              let rendererURL,
              navigationAction.request.url?.standardizedFileURL == rendererURL.standardizedFileURL else {
            decisionHandler(.cancel)
            return
        }
        decisionHandler(.allow)
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        // WKWebView re-creates scroll gestures on navigation; keep them off.
        webView.scrollView.pinchGestureRecognizer?.isEnabled = false
        if !pageReady {
            pageReady = true
            let queued = pendingJs
            pendingJs.removeAll()
            for script in queued {
                webView.evaluateJavaScript(script, completionHandler: nil)
            }
        }
    }
}

// MARK: - UIDocumentPickerDelegate

extension ViewController: UIDocumentPickerDelegate {
    func documentPicker(_ controller: UIDocumentPickerViewController,
                        didPickDocumentsAt urls: [URL]) {
        guard let url = urls.first else { return }
        let path = url.standardizedFileURL.path
        let saveToLibrary = savePickedBoard
        let groupID = pickedGroupID
        savePickedBoard = false
        pickedGroupID = nil
        let scoped = url.startAccessingSecurityScopedResource()
        let isFolder = pickingFolder || url.hasDirectoryPath ||
            (try? url.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true
        if scoped { url.stopAccessingSecurityScopedResource() }
        if isFolder {
            handleIncomingTree(url: url, origin: RecentStore.Origin(
                kind: RecentStore.kindFolder, sourcePath: path), saveToLibrary: saveToLibrary, targetGroupID: groupID)
        } else {
            // asCopy:false hands us the security-scoped original: stage a
            // copy into caches/boards and bookmark it for Open recent.
            handleIncomingFile(url: url, securityScoped: true, deleteOriginal: false,
                               origin: RecentStore.Origin(kind: RecentStore.kindFile,
                                                          sourcePath: path), saveToLibrary: saveToLibrary, targetGroupID: groupID)
        }
    }
}

// Breaks the WKUserContentController → handler retain cycle.
private final class WeakScriptMessageHandler: NSObject, WKScriptMessageHandler {
    private weak var delegate: WKScriptMessageHandler?
    init(_ delegate: WKScriptMessageHandler) {
        self.delegate = delegate
    }
    func userContentController(_ userContentController: WKUserContentController,
                               didReceive message: WKScriptMessage) {
        delegate?.userContentController(userContentController, didReceive: message)
    }
}

extension ViewController: UIAdaptivePresentationControllerDelegate {
    func presentationControllerDidDismiss(_ presentationController: UIPresentationController) {
        if presentationController.presentedViewController is UIHostingController<DiagnosticWorkspaceView> {
            diagnosticWorkspace?.suspend()
        }
    }
}

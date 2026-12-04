# TraceKit architecture

TraceKit uses UIKit on iOS and iPadOS. A WKWebView hosts the TraceKit renderer, and embedded CPython runs the shared board parser.

| Area | Source and responsibility |
| --- | --- |
| iOS scene and shell | `ios/Boardview/Sources/`. App and scene delegates start the runtime and handle Files hand-offs. The view controller owns the WebKit view, Files picker, native key prompt and manager, recent boards, and license screen. |
| Parser and board model | `src/parsers/boardview.py` dispatches by extension and content markers. `brd_parser.py` recognizes ASCII BRD2 and legacy BRD. `gencad_parser.py` defines the shared `BoardModel`. |
| Mobile export | `board_export.py` produces schema-versioned JSON with board bounds and perimeter paths, layers, component geometry, and indexed net and pin membership. It can export supported trace geometry on demand. |
| Embedded runtime | `PythonRuntime.swift` and `PyShim.c` start CPython and serialize access to the active board on one worker queue. `ios/build_kernels.sh` packages the TVW, XZZ, and RC6 C kernels as frameworks. |
| Web renderer | `ios/Web/viewer.{html,css,js}`. `ios/stage_assets.sh` copies these assets into the app. The viewer builds on the [inherited mobile bridge contract](android_contract.md). |
| Local library | `LibraryStore.swift` serializes library operations and stores one versioned manifest per UUID in Application Support. The native library manages offline copies and optional PDF pairings. |
| PDF and annotations | `SchematicViewController.swift` uses PDFKit for cross-probing and page overlays. `AnnotationListViewController.swift` manages text notes. `Markup.swift` uses PencilKit to keep ink anchored to a board side or PDF page. |

## Board import and selection

1. The app imports a file or an ASC folder through the native picker or a Files hand-off. It stages a local cache copy under security-scoped access when required. A successful import can record a recent-board bookmark or private copy.
2. The Swift shell calls `board_export.open_board` through the CPython shim. The parser builds the model and the exporter returns JSON. The shell handles key requests and user-visible errors.
3. The shell queues renderer updates until WebKit finishes loading the bundled `viewer.html`. It sends board and trace payloads to `bv.onBoard` and `bv.onTraces` as JSON objects, and status and error strings through JSON quoting.
4. The renderer's document-start `window.Android` shim forwards native actions to the iOS `bridge` message handler. TraceKit provides its About details through the shim. The iOS shell accepts bridge calls from the bundled viewer's main frame and opens approved About links in the system browser after the user taps them.
5. Search, component/pin hit testing, and net selection live in JavaScript. The renderer applies rotation and its horizontal mirror transform to board coordinates. Bottom view auto-mirrors and the Mirror control toggles the effective orientation. The shell receives the current selection when the user requests a note.

The iOS-only workspace bridge supplies interface appearance, board palette, and component color settings. UIKit and the renderer use the same interface theme. The renderer infers component types from conventional reference designators for outline, label, and inspector presentation. Board annotation targets use the current board session and exact component, pin, or net labels. PDF annotation targets use page indices and page coordinates. The viewer recreates the markers from each item's manifest when it opens. Library copies and annotations are separate from transient parsing files and recent bookmarks.

TraceKit calls `board_export.load_traces("both-sides")` to label cross-side edges in synthetic net guides. For these guides, `segments.dashed` marks pairs of consecutive entries with the same endpoints and net. The first entry belongs to the first endpoint’s side, and the second entry belongs to the second endpoint’s side. The inherited no-argument call uses the original payload.

The iOS cross-probe searches selectable PDF text for identifiers and local aliases. When a label is missing, Vision checks scanned pages on-device and keeps the recognized bounds in PDF page coordinates. The inherited `src/schematic_text.py` and `src/signal_match.py` remain reference code. General PDF text search scans a separate local PDFKit document and passes UTF-16 ranges back to the UI for highlighting. The native workspace resizes the existing board and schematic on iPad and switches full-width views in compact layouts. The library stores camera state in board coordinates and schematic state and reference history by document ID in a per-board workspace file.

## Guided Diagnostics

The UIKit board workspace embeds a SwiftUI inspector alongside the WKWebView on wide layouts and presents it as a sheet on compact layouts. The same board export supplies the diagnostic resolver with canonical net indices, pad coordinates, and component sides. Both the native resolver and the renderer require an exact pin and net match before highlighting. The renderer owns side switching, centering, and drawing. The existing PDFKit pane handles exact net lookup and optional page bookmarks.

Bundled JSON profiles declare a schema version, rule version, step prerequisites, reviewed aliases, and reference provenance. A profile with unknown PCB revisions stays a draft. The file-matched drafts offer Quick Log shortcuts when both document fingerprints match the reviewed pair and the technician has confirmed the printed identity. Connectivity checks verify the named pads against the supplied files. Physical probe access and known-good electrical ranges require bench verification.

The Swift evaluator derives findings and suggested checks from typed measurements. Bench confirmations are held in memory and reset when the app leaves the foreground or a session resumes. Power changes and probe changes invalidate the relevant checks. Each measurement retains the setup confirmed at entry. Power holds and measurement revisions are saved with the session. One atomically written Codable file per session in Application Support keeps board and schematic fingerprints, profile snapshots, and evidence revisions. Corrected and withdrawn entries remain in history. Reports use the native share sheet.

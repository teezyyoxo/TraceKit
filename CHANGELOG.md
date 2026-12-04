# Changelog

## 0.0.4 (build 2) — 2026-12-04

- Replaced the gray header and text buttons with one toolbar. The board number and current side sit in the space between the control groups, and the schematic preview leads the board controls.
- Added smaller toolbar icons and optional labels, enabled by default on iPad. The flip control places a centered arrow under the current side and opens Both Sides on touch and hold.
- Combined left and right rotation into a split **Rotate** control, added space between Rotate and Measure, and aligned the toolbar captions.
- Aligned the Measure ruler with the neighboring icons and enlarged the highlights for active toggles such as Measure, Mirror, and Map.
- Added controls for the info bar background, outline, text color, and text size.

## 0.0.4 (build 1) — 2026-12-04

- Added **Find in Schematic** for PDF text with a match count and previous and next controls.
- Added **Reference History** to revisit board selections and their exact schematic locations.
- Added native workspace controls, an adjustable iPad board and schematic split, and full-width Board and Schematic views on iPhone.
- Library boards restore their pan, zoom, orientation, side, and paired schematic view when reopened.

## 0.0.3 (build 2) — 2026-12-04

- Reopening a board from Recent or Files now reuses its existing Library entry when the file contents match. The board opens with its paired schematic, notes, and markup.

## 0.0.3 (build 1) — 2026-12-04

- Added **Diagnostics → No Power** on iPhone and iPad. Sessions save locally and include grouped bench checks, Quick Log, measurement corrections, and evidence history.
- Added meter-mode, power-state, and probe confirmations, plus a powered-test pause when a hazard or near-baseline main bus reading is recorded. Findings and suggested checks use versioned offline rules.
- Added exact-net probe selection, side-aware pad highlighting, schematic lookup and bookmarks, and native sharing of Markdown reports and CSV measurement logs.
- Added BVR boardview import and expanded No Power diagnostics for MacBook logic boards, including USB-C and MagSafe setups.
- Fixed Apple Pencil ink alignment when flipping, mirroring, or turning both board sides. Previously saved ink stays in board coordinates and follows the same orientation as the board.

## 0.0.2 (build 1) — 2026-12-03

- Made schematic lookup explicit with **PDF References** and added swipe-to-dismiss for the schematic pane. Improved matching of component and net labels using selectable PDF text and on-device OCR.
- Added a pin and component flyout, connected-pin navigation with side filters, and visual guides for the selected net.
- Added **Both Sides** so top and bottom can share a viewport with available traces and cross-side net guides. **Flip** turns both halves 180° in place.
- Kept multiple component and net highlights below search and added individual remove buttons and a clear button in the search field.
- Added an interactive board overview with a contrasting viewport outline and configurable size and corner. Consolidated appearance and viewer options under **Settings**.
- Improved component label readability and stability while panning or zooming. Close zoom shows visible pin numbers across dense components. Exposed test points are gold and show only their reference designator.
- Kept board ink anchored during pan and zoom and enabled **Markup** while both sides are visible, with a **Top / Bottom** selector. Handwriting stays readable when flipped.
- Simplified Library with one-tap board opening, a single **Add** menu, and separate board group and schematic management.
- Moved the TraceKit renderer into `ios/Web` to keep iPhone and iPad viewer development separate from the inherited Android app.

**Known issue.** Board ink can appear offset from its intended location while flipped. Placement returns when you flip back or rotate the board. [Roadmap](ROADMAP.md).

## 0.0.1 (build 1)

- Added the TraceKit iPhone and iPad product identity, app icon, launch color, and About links.
- Added a directly openable Xcode workspace, shared TraceKit scheme, and local device-signing configuration.
- Added Classic, Workbench, and Paper board palettes with a saved preference.
- Added independent System, Light, Dark, and Workbench themes for native screens and viewer controls.
- Added optional board outline and label colors by component type, with the inferred type shown in the inspector.
- Added a persistent local library for boardviews, ASC folders, and PDF schematics, with optional board-to-schematic pairing.
- Added a themed Library overlay and renamable board groups that can start empty and accept files in either order.
- Added a live schematic pane with a pin’s net and component references, direct PDF-to-board jumps, and saved PDF aliases.
- Added top-side defaults, horizontal fitting for tall BRD layouts, and toolbar controls for Flip and the rotation snap lock.
- Rendered source board outlines and centered the recent-boards list on the empty workspace.
- Added persistent Apple Pencil markup for each board side and PDF page, with erasing, undo, redo, and clear all.
- Added left, right, and bottom inspector docking, opaque panels, clearer net rows, and optional pin labels on the board.
- Grouped Mirror, Flip, and Snap in the toolbar. Flip displays the current board side on a separate line.
- Added an in-app quick start, interactive tour, and an original practice board and schematic preloaded in the Library.
- Made pad selection open the pin's net and highlight connected pins on the visible side.
- Added support for encoded legacy BRD files and their alternate section names.
- Moved Library, Notes, and Appearance to the right end of the main toolbar.
- Added PDF viewing and location-linked text annotations for boards, components, pins, nets, and schematic pages.
- Removed inherited iOS signing and export-compliance identifiers. Device development uses the contributor's own signing team.
- Retained the shared boardview parser, renderer, document type identifiers, and upstream licensing.
- Limited iOS WebKit navigation and bridge messages to the bundled viewer. Board names, paths, and parser diagnostics stay out of app-generated system logs.
- Added a synthetic two-sided BRD regression and documented the build, privacy policy, and verification status.

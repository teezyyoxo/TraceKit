# Changelog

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

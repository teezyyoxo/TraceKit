# TraceKit roadmap

The version numbers below describe development milestones.

- [x] **0.0.1 — iOS baseline and workspace.** Added the TraceKit identity, local board and PDF library, renamable board groups, two-way PDF references, themes, and annotations. [Verification](docs/BUILD.md#verification).
- [x] **0.0.2 — Board navigation and markup.** Added two-sided viewing, connected-pin navigation, multiple search highlights, a board overview, PDF lookup improvements, and a simpler Library. [Changelog](CHANGELOG.md#002-build-1--2026-12-03).
- [ ] **Board markup alignment.** Keep Pencil ink precisely attached to its original board location while flipped, with handwriting kept readable. Ink can appear offset in the flipped view and returns to its expected location when the board is flipped back or rotated.
- [ ] **0.2.0 — Schematic navigation.** Add PDF text search and navigate between search results.
- [ ] **0.3.0 — Cross-probing improvements.** Improve navigation between matched board and schematic locations, including recent reference history.
- [ ] **0.4.0 — Native workspace.** Add an adaptive iPad split view, compact iPhone navigation, and a local repair library with restored view state.
- [ ] **0.5.0 — Diagnostic notebook.** Extend the local annotations with measurements and bookmarks.
- [ ] **1.0.0 — Distribution readiness.** Verify devices, regressions, accessibility, offline use, licensing, and product naming.

The MVP ends at the native workspace. Deferred work includes interpreting arbitrary schematic graphics as connectivity, a new renderer or parser, native macOS, cloud sync and AI, donor-board catalogs, automated diagnosis, multi-PDF projects, and additional encrypted formats.

# TraceKit roadmap

The version numbers below describe development milestones.

- [x] **0.0.1 — iOS baseline and workspace.** Added the TraceKit identity, local board and PDF library, renamable board groups, two-way PDF references, themes, and annotations. [Verification](docs/BUILD.md#verification).
- [x] **0.0.2 — Board navigation and markup.** Added two-sided viewing, connected-pin navigation, multiple search highlights, a board overview, PDF lookup improvements, and a simpler Library. [Changelog](CHANGELOG.md#002-build-1--2026-12-03).
- [x] **0.0.3 — Guided Diagnostics and ink alignment.** Added the offline No Power workflow and kept ink attached to the board through flips and turns. [Changelog](CHANGELOG.md#003-build-1--2026-12-04).
- [x] **0.0.4 — Schematic and board workspace.** [Changelog](CHANGELOG.md#004-build-1--2026-12-04)
  - [x] **Schematic navigation.** Search PDF text and move between matches.
  - [x] **Cross-probing improvements.** Navigate between matched board and schematic locations with per-board reference history.
  - [x] **Native workspace.** Resize the split view on iPad, switch views on iPhone, and restore saved board and schematic views from the Library.
- [ ] **0.0.5 — Diagnostic notebook.** Extend the local annotations with measurements and bookmarks.
- [ ] **1.0.0 — Distribution readiness.** Verify devices, regressions, accessibility, offline use, licensing, and product naming.

The MVP ends at the native workspace. Deferred work includes interpreting arbitrary schematic graphics as connectivity, a new renderer or parser, native macOS, cloud sync and AI, donor-board catalogs, automated diagnosis, multi-PDF projects, and additional encrypted formats.

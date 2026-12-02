# Contributing to TraceKit

Use the [build guide](docs/BUILD.md) to open the Xcode workspace and run the regression suite. The [architecture guide](docs/ARCHITECTURE.md) maps the iOS shell and the shared boardview engine.

Keep changes focused. Preserve parser and renderer behavior, file associations, and the minimum iOS deployment target. Make iOS project changes in `ios/project.yml` and include the regenerated Xcode project and shared scheme. When changing the shared mobile contract, check Android and iOS callers together.

Run `python -m pytest tests/ -q` for shared code and the unsigned iOS compile for shell or staging changes. Use a simulator or device to verify user-visible changes. Report the commands, test inputs, and any unavailable coverage with the change.

Commit original synthetic fixtures or clearly redistributable test data with provenance. The [synthetic BRD test](tests/test_board_export.py) demonstrates the start-of-pins BRD2 layout. Keep real boardviews, schematics, keys, extracted data, and derived caches local and ignored. Use authorized files for local smoke tests and report only sanitized outcomes. Keep signing materials and Xcode user settings out of source control.

Preserve upstream copyright and license notices. Route changes through review. Publishing builds or releases requires maintainer authorization.

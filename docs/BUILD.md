# Build and test TraceKit

## iOS prerequisites

- macOS with full Xcode and an installed iOS SDK. The app deployment target is iOS 15.0 and supports iPhone and iPad.
- Network access for the initial dependency download. `ios/fetch_deps.sh` pins BeeWare CPython 3.13 support to `3.13-b14` and iOS NumPy to `1.26.2`. It puts both in the ignored `ios/vendor/` directory.
- Apple silicon for Simulator. The Python XCFramework includes arm64 for devices and arm64 plus x86_64 for Simulator. The pinned Simulator NumPy wheel contains only arm64. Use an unsigned device compile on a host that cannot run the arm64 Simulator build.

## Open and run in Xcode

From the repository root, fetch the dependencies once and then open the workspace.

```sh
./ios/fetch_deps.sh
open TraceKit.xcworkspace
```

The workspace, project, and **TraceKit** scheme are included in the checkout. In Xcode’s project navigator, expand **TraceKit → Boardview → Sources** to find the Swift files. The build stages the renderer from `ios/Web`. The toolbar next to the **TraceKit** scheme lists the available run destinations.

To run on your iPad, connect and unlock it. If needed, trust the Mac and enable Developer Mode on the iPad. Select the iPad in the toolbar, then press **Run** (⌘R). If signing needs configuration, add your Apple account in **Xcode → Settings → Accounts** and use your own development team in **TraceKit target → Signing & Capabilities** with automatic signing.

You can keep signing overrides outside the shared project by putting them in the ignored `ios/Config/Signing.local.xcconfig`. Set `DEVELOPMENT_TEAM` to your team ID. If your team requires a different app identifier, set `TRACEKIT_BUNDLE_IDENTIFIER` to one your team controls. The default bundle ID is `io.github.teezyyoxo.tracekit`.

Use XcodeGen to regenerate the shared project and scheme after editing `ios/project.yml` or adding Swift sources. With XcodeGen installed, run `xcodegen generate --spec ios/project.yml` from the repository root and include the resulting project changes.

## Build for Simulator

Run the following from the repository root on Apple silicon.

```sh
xcodebuild -workspace TraceKit.xcworkspace -scheme TraceKit \
  -destination 'generic/platform=iOS Simulator' \
  -derivedDataPath ios/DerivedData ARCHS=arm64 build

xcrun simctl list devices booted
xcrun simctl install booted ios/DerivedData/Build/Products/Debug-iphonesimulator/TraceKit.app
xcrun simctl launch booted io.github.teezyyoxo.tracekit
```

Use the 12.9-inch iPad Pro Simulator for UI checks. Boot it first and supply its device identifier in place of `booted` if several simulators are running. The Python startup log uses category `TraceKitPy`. The `board_export.ping()` entry reports availability of the TVW, XZZ, and RC6 kernels.

## Build for a physical device

The following command compiles the app with signing disabled.

```sh
xcodebuild -workspace TraceKit.xcworkspace -scheme TraceKit \
  -configuration Release -destination generic/platform=iOS \
  -derivedDataPath ios/DerivedData CODE_SIGNING_ALLOWED=NO build
```

For a signed command-line build, use the same workspace and scheme with your development team and the physical iPad as the destination. See the [upstream notes](UPSTREAM.md) for binary distribution review.

If an incremental device build reports a missing or invalid sealed resource, choose **Product → Clean Build Folder** in Xcode or use a fresh `-derivedDataPath` from the command line, then build again.

## Shared tests

Use Python 3.12 with Tk available. Verify Tk before installing the test dependencies in a new environment.

```sh
python3.12 -m venv .venv
source .venv/bin/activate
python -c 'import tkinter'
python -m pip install pytest numpy
python -m pytest tests/ -q
```

The shared test workflow uses Python 3.12 on Windows and Ubuntu and compiles the unsigned iOS app on macOS. Desktop canvas tests that require a running display can be skipped in headless environments.

## Smoke-test a synthetic BRD

For an in-app check, open **Help → Start Tour** on an iPad. Advance to **Follow a pin** and verify that R1 pin 2 highlights `LED_A` on the board. Tap **PDF References** to check the schematic match, then swipe the PDF handle toward the edge to hide it. Select D1 in the **Net** tab to jump to Bottom. Touch and hold **BOTTOM ↓** and choose **Show Both Sides**, then turn on **Traces**. In **Settings**, change the inspector position and map corner, then enable **Pin Labels** and zoom in.

Generate the original test board from the repository root with the test environment active.

```sh
python - <<'PY' > /tmp/TraceKit-Synthetic.brd
import runpy

fixture = runpy.run_path("tests/test_board_export.py")["SYNTHETIC_BRD"]
print(fixture, end="")
PY
```

Place the file in a local Files location and choose it with the app's **Open** button. Search for `U7000`, select its `TEST_RAIL` pin, and confirm the net lists both components. Search for `TEST_RAIL` directly as well. Pan, zoom, fit, switch sides, mirror, and rotate the board. Use an authorized Apple BRD to verify real-world compatibility separately.

## iOS workspace tests

Run the shared TraceKit scheme on an installed iPad Simulator.

```sh
xcodebuild -workspace TraceKit.xcworkspace -scheme TraceKit \
  -destination 'platform=iOS Simulator,name=iPad Pro 13-inch (M5)' \
  -parallel-testing-enabled NO test
```

The iOS tests cover the toolbar, PDF search and match navigation, reopening reference history, saved board and schematic views, split resizing, and Guided Diagnostics on the practice board. Run the workspace UI test on an iPhone Simulator to verify the compact Board and Schematic navigation. For a physical check, draw on distinct pads on both sides. Tap **BOTH ↻** and verify each stroke stays on its pad. Repeat with pan, zoom, and single-side flips.

## Desktop and Android

Run the inherited desktop viewer with `python -m src.viewer`. It uses Tk and can use optional acceleration packages from `requirements.txt`. See [desktop packaging](../packaging/README.md) for Windows and [Android setup](../android/README.md) for Gradle and SDK requirements.

## Verification

Verification started from `chore/tracekit-rebrand` at `26e49165130c099118e7bb67fd61ed61e5758c90` on Apple silicon. Tooling was Xcode 27.2 (27B52), the iPhoneOS and iPhoneSimulator 27.2 SDKs, XcodeGen 2.46.0, and Python 3.12.15 with Tk 9.0, pytest 9.2.0, and NumPy 2.5.5 for the host tests.

- XcodeGen regeneration and `xcodebuild -list` passed for `Boardview` and `TraceKit`. Both compiled for arm64 Simulator and for a generic iOS device using `CODE_SIGNING_ALLOWED=NO`. The TraceKit device compile also passed from a clean source snapshot with the pinned dependencies installed. The TraceKit bundle reports `0.0.1` build `1` and iOS 15.0 minimum. The local unsigned IPA packaging step and checksum verification passed.
- `python -m pytest tests/ -q` passed with 170 tests upstream and 171 for TraceKit with display access. The system Python 3.9 attempt failed during collection before switching to Python 3.12. The same suite on Python 3.12 in the sandbox skipped three Tk display tests.
- On iPhone 18 Pro Simulator with iOS 27.2, both apps installed side by side and displayed their respective About names and versions. A local UI test imported the same synthetic BRD through Files and exercised component and net search, pin selection, side switching, mirroring, rotation, fit, pan, and double-tap zoom. TraceKit's startup ping reported all three native kernels available.
- A local iPhone Simulator test imported a synthetic BRD and a two-page PDF, paired them, added board and PDF notes, and switched to Paper. An in-place update of the original 0.0.1 release to a temporary Simulator-only build 2 retained both documents, the pairing, both notes, and the theme after the source files were removed. Both library copies matched the original inputs byte for byte.
- TraceKit 0.0.1 build 1 installed and ran on the 12.9-inch iPad Pro Simulator (6th generation, iPadOS 27.2). UI tests checked Light and Dark in UIKit and the viewer toolbar, a separate Paper board palette, distinct capacitor and resistor colors and the color toggle, and board and PDF import and annotation.
- The shared Xcode workspace exposes the TraceKit scheme and both iPad destinations. Xcode automatic development signing built 0.0.1 build 1, and the app installed and launched on a physical 12.9-inch iPad Pro (5th generation, iPadOS 27.2.1).
- The full Python suite passed with 173 tests, including encoded BRD import. A supplied Apple BRD and companion PDF were verified locally for board parsing, shared identifiers, and PDF highlight geometry. The signed update also installed and launched on the physical iPad.
- The iPad Simulator check used original fixtures to exercise the one-row toolbar, renaming and pairing a board group, component and net matches in both directions, and a saved PDF alias after relaunch.

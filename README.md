# TraceKit

> [!NOTE]
> TraceKit is a fork of [Thermetery Boardview](https://github.com/Thermetery-Technology-LLC/thermetery-boardview) by [Thermetery Technology LLC](https://github.com/Thermetery-Technology-LLC).

TraceKit is an offline boardview and schematic workspace for electronics repair on iPhone and iPad. Version **0.0.1 (build 1)** targets iOS and iPadOS 15.0 or later. Try the included practice files or bring your own.

## What you can do

- **Inspect boards.** Find components and nets, see which pins share a net, and pan, zoom, flip, mirror, or rotate the board. Trace geometry appears where the board format provides it.
- **Keep a local library.** Create a named board group and add a boardview and schematic in either order. Library files, groups, and links stay available offline across app updates.
- **Cross-probe a pair.** Board selections open and highlight the matching schematic label. Tap a recognized label in the schematic pane to select its component or net on the board. Save a PDF alias when the two documents use different labels.
- **Annotate your work.** Save location-linked text notes and draw or write with Apple Pencil. Board ink stays attached to its side, and schematic ink stays attached to its page. Library copies retain markup between sessions.
- **Customize the workspace.** Choose System, Light, Dark, or Workbench for the interface. Set the board palette separately and color-code components by type.

## Get started

The paired **LED Practice Board** and schematic appear in **Library** on first launch. Open **Help** for Quick Start or choose **Start Tour** for a guided walkthrough.

Open **Library → Create** to start a group, or **Library → Import** to add a file. Tap a board group to manage its files or rename it. After opening a boardview from the Library, tap **X** to return to the board. For a quick look at a board, use **Open** in the board viewer.

## Supported formats

| Format | Extension | Support |
| --- | --- | --- |
| GENCAD 1.4 | `.cad` | Mentor and Teradyne ASCII boardviews |
| OpenBoardView BRD | `.brd`, `.brd2`, `.bv` | BRD2 and supported plain or encoded legacy BRD variants |
| Teboview, Gigabyte | `.tvw` | Pin and net data plus routed traces where available |
| Teboview, Compal and Lenovo | `.tvw` | Automatically identified variant with connector and chip decoding |
| Allegro Extracta | `.fz` | ASRock zlib and ASUS RC6 with zlib. Encrypted ASUS files require an FZ key. |
| XZZPCB | `.pcb` | DES-encrypted component and pin records require an XZZ key. |
| eM-Test Expert ICT | Folder of `.asc` files | Use **Folder** to open the set of format, parts, pins, nails, and nets files. |
| PDF schematic | `.pdf` | Import through **Library**. Cross-probing uses selectable text and saved aliases. |

Use **Keys** or the opening prompt to supply a key for an encrypted board. The [Teboview format notes](TVW_FORMAT.md) describe both TVW variants.

## Build and try TraceKit

Build from source on a Mac with full Xcode and the iOS SDK. Local builds are the way to try this version until TestFlight App Store distribution become available.

### Xcode

1. From the checkout root, run `./ios/fetch_deps.sh` once to download the pinned Python and NumPy dependencies.
2. Open [TraceKit.xcworkspace](TraceKit.xcworkspace) and select the **TraceKit** scheme.
3. Choose an iPad simulator and press **Run**. To run on your own iPad, connect and unlock it, enable Developer Mode if prompted, and select your development team under **Signing & Capabilities**.

### VS Code

Open the checkout in VS Code on the same Mac and use its integrated terminal. After running `./ios/fetch_deps.sh`, run the following from the repository root on Apple silicon.

```sh
xcodebuild -workspace TraceKit.xcworkspace -scheme TraceKit \
  -destination 'generic/platform=iOS Simulator' \
  -derivedDataPath ios/DerivedData ARCHS=arm64 build
```

Boot an iPad in Simulator and run these commands. If several simulators are booted, use the iPad’s identifier from `xcrun simctl list devices booted` in place of `booted`.

```sh
xcrun simctl install booted ios/DerivedData/Build/Products/Debug-iphonesimulator/TraceKit.app
xcrun simctl launch booted io.github.teezyyoxo.tracekit
```

The [build guide](docs/BUILD.md) covers dependency setup and signing for physical devices.

## Controls

### iPhone and iPad

- Drag to pan, pinch or double-tap to zoom, and tap **Fit** to show the whole board. Twist with two fingers to rotate. **Snap** is locked to 90° by default. Tap it to toggle free rotation.
- Boards open on **TOP**. Tall BRD layouts open horizontally. **Flip** in the toolbar switches sides and shows which side is visible. The bottom side mirrors automatically. The viewer draws the board’s perimeter when the file includes it.
- Tap a component to see its pins. Tap a pad or a pin row to name and highlight its net. Tap a member in the **Net** tab to jump to that pin, including across sides. Search by component designator or net name.
- Use **Dock** in the inspector to move it to the left, right, or bottom on iPad. Turn on **Pin Labels** and zoom in to read pin names and numbers on the board.
- Use **Measure** and tap two points. Use **Notes** to annotate the current selection, or **Appearance** to change the interface, board palette, and component colors.
- On a paired board, select a component or pin to highlight its reference in the schematic pane. For a connected pin, switch between **Net** and **Component**. Net matches near the selected component appear first when available. Tap a recognized PDF label to jump back, or use **Links → Add PDF Alias** for a different schematic label.
- Use **Markup** to write or draw on a board or PDF. The markup controls include a pen, eraser, undo, redo, and clear all. The native palette appears on Pencil contact or supported hover and hides after a short idle period. PDF markup requires iOS or iPadOS 16 or later.

### Desktop viewer inherited from Thermetery Boardview

- **Drag** to pan, **wheel** to zoom around the cursor, **Home** to
  fit-to-window.
- **L** cycles layers — TOP↔BOTTOM on 2-layer boards (most TVW
  motherboards, all GENCAD/BRD/XZZ files), or TOP/BOTTOM/INNER_1/
  INNER_2/… on multi-layer boards once trace topology is built. The
  toolbar **Layer** dropdown selects directly.
- **T** toggles trace rendering. The first press on a multi-layer board
  builds topology (3–6 s) and populates the inner-layer entries.
  Selecting a net then highlights it across every layer it touches
  (current layer bright yellow, off-layers in their layer's palette
  colour) so you can see the full cross-layer path.
- **Click an IC** to select (pins render as yellow dots); **click a
  pin** to focus it and fill the Net tab with everything else on that
  net; **click a Net-tab row** to jump (auto-flips layer). The Net tab
  stays in front while you jump from row to row, so every node of a
  net can be located without clicking back to the tab each time.
- **P** (or **View ▸ Always show pads**, or the toolbar **Pads** button)
  draws the pads of every component on the viewed layer, and a single
  click on any pad selects that component *and* that pin in one go.
  The overlay is skipped while the board is too far out for the pads
  to be distinguishable (the canvas hint says "pads: zoom in"). On the
  software renderer there is also a per-frame budget of ~4,000 pads:
  when more are in view, the parts with the most pins (BGAs) are left
  out until you zoom into them, and the hint says which sizes are
  hidden. The setting is remembered between runs (`show_all_pins` in
  the config file).
- **X** (or **View ▸ Mirror view**, or the toolbar **Mirror** button)
  flips the board left-right. The BOTTOM layer is drawn mirrored
  automatically, as if the board were turned over, so the button reads
  *ON* there; pressing it on BOTTOM shows that side un-mirrored, and
  pressing it on TOP or an inner layer mirrors that view. The choice
  sticks when you change layer (Mirror on TOP, then BOTTOM, shows BOTTOM
  un-mirrored). Rotation is
  separate (**Rotate ↺ / ↻**). Mirror resets when a new board is opened.
- Slim parts (0402/0603 resistors and capacitors in `.tvw` files) draw
  as real rectangles and can be picked by clicking anywhere on or
  within a few pixels of the body, not just on the refdes label.
- **Starting without a file** shows a recent-boards launcher: pick an
  entry (double-click / Enter / *Open selected*), *Browse…* for
  another file, or *Quit*. With an empty recent list the file dialog
  opens directly, as before.
- **Component / Net search** in the toolbar autocompletes by refdes or
  net name; **View menu** does mirror and 90° rotate.
- **Drag-drop** a boardview file onto the canvas to open it (requires
  the optional `tkinterdnd2`; without it the menu / Ctrl+O picker still
  works).

When viewing an inner copper layer, TOP/BOTTOM components render as
faint ghost outlines so you keep spatial context without losing the
layer you're inspecting.

**Native library preflight** — on launch the viewer probes the three native
fast-path shared libraries and prints a one-time stderr warning (with per-format
slowdown and the meson build command) for any that are missing, so a fresh
checkout that forgot to compile them is obvious before you open a board.

## Development

See [build and test instructions](docs/BUILD.md), [the changelog](CHANGELOG.md), [the roadmap](ROADMAP.md), and [the privacy policy](privacy.md). [Upstream documentation and attribution](docs/UPSTREAM.md) cover the original desktop and Android implementations.

## License

LGPL-3.0-or-later. See [LICENSE](LICENSE).

You can use this code as a library in proprietary tools and redistribute
the viewer as part of larger works. If you modify the LGPL'd files
themselves, those modifications must be released under LGPL-3.0-or-later.
The embedded RC6 / DES fast paths and the XZZPCB parser carry their
upstream MIT notices; see [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md)
and [LICENSES/](LICENSES/).

Copyright (C) 2026 Thermetery Technology LLC.

## Acknowledgments

Thanks to the collaborative reverse-engineering effort at
[OpenBoardView issue #291](https://github.com/OpenBoardView/OpenBoardView/issues/291),
especially **inflex**, whose pioneering work and
[teboviewformat](https://github.com/inflex/teboviewformat) repo were the
starting point for the TVW research behind [TVW_FORMAT.md](TVW_FORMAT.md).

This project also embeds MIT-licensed **code** (not just format docs):

- **Chloridite** and the **OpenBoardView contributors** —
  `xzzpcb_parser.py` is a Python port of `XZZPCBFile.cpp`; the RC6-CFB-1
  cipher in `rc6_native.c` and parts of `fz_parser.py` port `FZFile.cpp`.
- **Dani Huertas** ([dhuertas/DES](https://github.com/dhuertas/DES)) —
  the DES reference used to decrypt XZZPCB part-records (pure-Python
  fallback in `xzzpcb_parser.py` and the C fast path in `xzz_native.c`).

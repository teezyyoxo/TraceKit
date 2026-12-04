# TraceKit

> [!NOTE]
> TraceKit is an iOS and iPadOS fork of [Thermetery Boardview](https://github.com/Thermetery-Technology-LLC/thermetery-boardview) by [Thermetery Technology LLC](https://github.com/Thermetery-Technology-LLC).

![TraceKit hero banner with the app icon and a boardview open on iPad](docs/images/tracekit-hero.webp)

**An offline boardview and schematic workspace for electronics repair on iPad and iPhone.** Find a component, follow its net into the schematic, and keep notes and measurements with the board.

**0.0.4 (build 2)** · **iOS and iPadOS 15.0+** · Build locally with Xcode

[Get started](#get-started) · [Screenshots](#screenshots) · [Supported formats](#supported-formats) · [Build and test](#build-and-test)

## Get started

1. [Build and run TraceKit](docs/BUILD.md) from the **TraceKit** scheme in [TraceKit.xcworkspace](TraceKit.xcworkspace).
2. Open **Library** and choose the included **LED Practice Board**. Its paired schematic is ready to use. **Help → Start Tour** walks through the board, a connected pin, and its PDF reference.
3. Use **Library → Add** to import your boardview and PDF. Pair them in a board group to save your views, notes, and ink together. Use the folder icon in the toolbar for a one-off boardview.

## Screenshots

### Boardview

![TraceKit on iPad showing a MacBook logic board, the overview map, and search and orientation controls](docs/images/boardview.webp)

Search for a component or net, follow connected pins, and flip the board or show both sides. Use the overview map to jump around a dense board. The screenshot shows the supplied 820-02918 MacBook boardview.

### Schematic and cross-probing

![TraceKit showing the LED Practice Board and its paired schematic side by side on iPad](docs/images/schematic.webp)

Open a paired PDF beside the board and drag the divider to resize it. Find text in the PDF or use **PDF References** from a board selection. Tap a schematic label to jump back to the board, and use **Reference History** to revisit a match.

### Guided Diagnostics

![The TraceKit No Power checklist beside the LED Practice Board on iPad](docs/images/diagnostics.webp)

Open **Diagnostics → New session** to start the offline **No Power** workflow. Record bench setup and readings, find same-net pads, and export a Markdown report and CSV measurement log.

## Working on a board

- **Inspect and measure.** Highlight multiple search results, follow a net across board sides, or use the ruler to measure between points.
- **Annotate.** Attach notes to components, pins, nets, or schematic locations. Draw with Apple Pencil on iPad and save ink with the board or schematic. PDF markup requires iOS or iPadOS 16 or later.
- **Pick up where you left off.** Library boards reopen at their saved orientation and zoom, with the paired schematic at its saved position.
- **Set up your workspace.** Adjust the theme, board colors, overview map, toolbar labels, and the bottom-left info bar. On iPhone, switch between the board and schematic views.

See the [iOS and iPadOS guide](ios/README.md) for controls, markup, and diagnostics details.

## Supported formats

| Format | Open as | Details |
| --- | --- | --- |
| GENCAD 1.4 | `.cad` | Mentor and Teradyne ASCII boardviews |
| OpenBoardView BRD | `.brd`, `.brd2`, `.bv` | BRD2 and supported plain or encoded legacy BRD variants |
| BVR | `.bvr` | BVRAW formats 1 and 3 |
| Teboview | `.tvw` | Gigabyte, Compal, and Lenovo variants. Trace data where available. |
| Allegro Extracta | `.fz` | ASRock zlib and ASUS RC6 with zlib. Encrypted ASUS files require an FZ key. |
| XZZPCB | `.pcb` | DES-encrypted records require an XZZ key. |
| eM-Test Expert ICT | Folder of `.asc` files | Touch and hold the folder icon, then choose **Open Board Folder**. |
| PDF schematic | `.pdf` | Import in **Library**. Cross-probing uses selectable text, on-device OCR, and saved aliases. |

Use **Settings → Decryption Keys** or the opening prompt to supply a key when required. See [Teboview format notes](TVW_FORMAT.md) for the two TVW variants.

## Build and test

On a Mac with Xcode and the iOS SDK, run these commands from the repository root.

```sh
./ios/fetch_deps.sh
open TraceKit.xcworkspace
```

Select **TraceKit** and an iPad simulator, then press **Run**. For a physical device, select your development team under **Signing & Capabilities**. The [build guide](docs/BUILD.md) covers signing, command-line builds, and tests.

[Architecture](docs/ARCHITECTURE.md) · [Changelog](CHANGELOG.md) · [Roadmap](ROADMAP.md) · [Contributing](CONTRIBUTING.md) · [Privacy](privacy.md)

## License and credits

TraceKit is an iOS and iPadOS fork of Thermetery Boardview by Thermetery Technology LLC and contributors. The inherited desktop and Android viewers retain the upstream identity. [Upstream project](https://github.com/Thermetery-Technology-LLC/thermetery-boardview) · [Upstream controls and attribution](docs/UPSTREAM.md)

TraceKit is licensed under **LGPL-3.0-or-later**. The embedded RC6 and DES fast paths and the XZZPCB parser carry their upstream MIT notices. [License](LICENSE) · [Third-party notices](THIRD_PARTY_NOTICES.md) · [License texts](LICENSES/)

Copyright (C) 2026 Thermetery Technology LLC.

The TVW format research builds on the work of **inflex** and the OpenBoardView contributors. The XZZPCB and RC6 code draws on work by **Chloridite** and OpenBoardView contributors. The XZZPCB DES code uses a reference implementation by **Dani Huertas**. [OpenBoardView discussion](https://github.com/OpenBoardView/OpenBoardView/issues/291) · [Additional credits](THIRD_PARTY_NOTICES.md)

# TraceKit for iOS and iPadOS

TraceKit 0.0.2 (build 1) supports iPhone and iPad with a deployment target of iOS 15.0. It uses a WKWebView for the renderer in `ios/Web`, embedded CPython for parsing, and PDFKit for schematics. See [build and test instructions](../docs/BUILD.md) and [architecture](../docs/ARCHITECTURE.md).

Open [TraceKit.xcworkspace](../TraceKit.xcworkspace) from the repository root. The project navigator lists the Swift files under **TraceKit → Boardview → Sources**. Choose the **TraceKit** scheme and an iPad in the run destination picker.

- Find **LED Practice Board** and its paired PDF in **Library** on first launch. Open **Help** for Quick Start or the guided tour.
- Use **Open** for a one-off board view. Use **Library → Add** to import a board file, ASC folder, or schematic PDF, to create a named board group, or to save an open board. Tap a board to open it or its **…** button to manage the group.
- Boardviews start on **TOP**, and tall BRD layouts open horizontally. **Flip** shows the other side or turns both halves 180° when **Both Sides** is enabled. Use **Map** to see and navigate the board overview.
- Open **Settings** to change the inspector position, enable pin labels, or set rotation snap. Under **Appearance**, choose the interface theme, board palette, and map size and corner.
- Select a component or pin on a paired board and tap **PDF References** to open the schematic pane. Swipe its handle toward the edge to hide it. Cross-probing uses selectable PDF text, on-device OCR, and saved aliases.
- Use **Markup** on the board toolbar or in the schematic header to draw with Apple Pencil. When both board sides are visible, choose **Top** or **Bottom** above the drawing tools. Ink saves with the library copy. PDF markup requires iOS or iPadOS 16 or later.
- Use **Notes** in the board or schematic viewer to add an annotation. Select a component, pin, net, or PDF text first to anchor the note. For an existing note, **Show Location** returns to its target.

Pencil ink can appear offset while the board is flipped. See the [roadmap](../ROADMAP.md) for the alignment follow-up.

Library documents, pairings, and notes remain in the app’s sandbox across updates that preserve the bundle identifier and app data. The [privacy policy](../privacy.md) explains local storage and backups.

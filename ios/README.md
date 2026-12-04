# TraceKit for iOS and iPadOS

TraceKit 0.0.4 (build 2) supports iPhone and iPad with a deployment target of iOS 15.0. It uses a WKWebView for the renderer in `ios/Web`, embedded CPython for parsing, and PDFKit for schematics. See [build and test instructions](../docs/BUILD.md) and [architecture](../docs/ARCHITECTURE.md).

Open [TraceKit.xcworkspace](../TraceKit.xcworkspace) from the repository root. The project navigator lists the Swift files under **TraceKit → Boardview → Sources**. Choose the **TraceKit** scheme and an iPad in the run destination picker.

- Find **LED Practice Board** and its paired PDF in **Library** on first launch. Open **Help** for Quick Start or the guided tour.
- Use **Open** for a one-off board view. Use **Library → Add** to import a board file, ASC folder, or schematic PDF, to create a named board group, or to save an open board. Tap a board to open it or its **…** button to manage the group.
- Boardviews start on **TOP**, and tall BRD layouts open horizontally. **Flip** shows the other side or turns both halves 180° when **Both Sides** is enabled. Use **Map** to see and navigate the board overview.
- Open **Settings** to change the inspector position, enable pin labels, or set rotation snap. Under **Appearance**, choose the interface theme, board palette, and map size and corner.
- Use **Show Toolbar Labels** in Appearance to show or hide the captions. Under **Info Bar**, customize the bottom-left bar’s background, outline, and text, or reset it to the theme defaults.
- Use **Schematic** to open the paired PDF. On iPad, drag the divider to resize the split. On iPhone, use **Show Board** to switch back to the board.
- Tap the magnifier in the schematic to find selectable PDF text and move between matches.
- Select a board component or pin and tap **PDF References** to follow it into the schematic. Tap a matching PDF label to return to the board. Use **Reference History** to revisit either end of a match. Cross-probing uses selectable text, on-device OCR, and saved aliases.
- Reopen a Library board to return to its last board view and paired schematic position.
- Use **Markup** on the board toolbar or in the schematic header to draw with Apple Pencil. When both board sides are visible, choose **Top** or **Bottom** above the drawing tools. Ink saves with the library copy. PDF markup requires iOS or iPadOS 16 or later.
- Use **Notes** in the board or schematic viewer to add an annotation. Select a component, pin, net, or PDF text first to anchor the note. For an existing note, **Show Location** returns to its target.

- Open **Diagnostics → New session** on an open board. Confirm the printed identity when known, record bench setup, and use **Checks** for the baseline or **Quick Log** for an individual reading. Use **Same-net pads** and **Show point** to locate an exact parsed pin. The iPad inspector sits beside the board when space allows. Use **History** to correct or export readings.
- **Draft board profiles** includes file-checked mappings for MacBook boards 820-02918 and 820-01949 and an informational A2442 worksheet. Open the matching boardview, pair its schematic through Library, and confirm the printed PCB identity in a No Power session. Use **Open matched draft reference** to load individual checks into Quick Log.

Library documents, pairings, and notes remain in the app’s sandbox across updates that preserve the bundle identifier and app data. The [privacy policy](../privacy.md) explains local storage and backups.

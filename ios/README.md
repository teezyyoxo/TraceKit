# TraceKit for iOS and iPadOS

TraceKit supports iPhone and iPad with a deployment target of iOS 15.0. It uses a WKWebView for the shared board renderer, embedded CPython for parsing, and PDFKit for schematics. See [build and test instructions](../docs/BUILD.md) and [architecture](../docs/ARCHITECTURE.md).

Open [TraceKit.xcworkspace](../TraceKit.xcworkspace) from the repository root. The project navigator lists the Swift files under **TraceKit → Boardview → Sources**. Choose the **TraceKit** scheme and an iPad in the run destination picker.

- Find **LED Practice Board** and its paired PDF in **Library** on first launch. Open **Help** for Quick Start or the guided tour.
- Use **Open** for a one-off board view. Use **Library → Import** for a local copy of a board, ASC board folder, or PDF. **Library → Import → Save Open Board** saves a board already in the viewer.
- Use **Library → Create** to make an empty board group. Add a boardview file or folder, and import or pair a schematic in either order. Use **Rename** to change the group name and **X** to close the Library. Swipe left on a library item to delete its local copy.
- Boardviews start on **TOP**, and tall BRD layouts open horizontally. Use **Flip** in the toolbar to see the other side. **Snap** defaults to locked 90° rotation. The board perimeter appears when present in the boardview.
- Use **Dock** in the inspector on iPad to switch among Left, Right, and Bottom. Turn on **Pin Labels** and zoom in to read the pins.
- Select a component or pin on a paired board to open the schematic pane. Switch between **Net** and **Component** references for a connected pin, or tap a recognized PDF label to jump back to the board. Use **Links → Add PDF Alias** when the two files use different labels. Cross-probing uses the PDF text layer.
- Use **Markup** on the board toolbar or in the schematic header to draw with Apple Pencil. Ink saves with the library copy. Use the eraser, undo, redo, or clear all from the markup toolbar. PDF markup requires iOS or iPadOS 16 or later.
- Use **Notes** in the board or schematic viewer to add an annotation. Select a component, pin, net, or PDF text first to anchor the note. For an existing note, **Show Location** returns to its target.
- Use **Appearance** to choose an interface theme and a separate board palette. Component colors use conventional reference designators such as C for capacitors and R for resistors. The inspector also shows the inferred type when coloring is enabled. Settings are saved on the device.

Library documents, pairings, and notes remain in the app’s sandbox across updates that preserve the bundle identifier and app data. The [privacy policy](../privacy.md) explains local storage and backups.

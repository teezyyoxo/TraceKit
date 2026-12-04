# TraceKit privacy policy

TraceKit processes boardview files on your iPhone or iPad. It has no accounts, advertising, tracking, analytics, or app-operated data collection or sync.

## Files and recent boards

The app uses a private cache copy to parse a board or an ASC folder. iOS can purge this cache. The source file may live in a Files provider, which can require its own network connection to supply the file.

The Library keeps its own copies of saved boards and imported PDFs in Application Support. Group names, pairings, PDF aliases, text annotations, and PencilKit drawings are stored alongside those copies. TraceKit searches and highlights PDF text on the device and preserves the imported PDF. The library is excluded from device backups and persists through updates that retain the app's data. Deleting an entry removes its library copy, notes, and drawings. Deleting the app removes its library.

Open Recent keeps up to ten successful opens. The list stores the file or folder name, format, last-opened time, and a bookmark to the source when possible. When a Files hand-off cannot be bookmarked, the app may keep a private copy, up to 256 MiB total. The recent list and retained copies are excluded from device backup. Remove a recent entry to delete its retained copy, or use Clear Recent to remove all entries. Deleting the app removes its private data. Files you place directly in its Documents folder are managed by iOS and remain subject to your device's backup settings.

## Diagnostic sessions

Guided Diagnostics keeps readings, setup, notes, and document fingerprints in Application Support. Sessions are excluded from backups. TraceKit generates Markdown and CSV reports locally when you choose Share. Reports omit filesystem paths, fingerprints, and free-form bench details by default. The share sheet passes files to the destination you select.

## Decryption keys

TraceKit ships with no keys. The app stores a key in its private Application Support directory only if you choose to remember it. Remembered keys are excluded from device backup and can be cleared in the key manager.

## Network and external links

The parser and bundled viewer work offline. About links open GitHub in your system browser when selected. The Report an Issue link includes the app version, device and OS description, and the board format when one is open. Keep repair documents, images, and keys out of public reports. Apple and your Files providers handle data under their own policies.

See the [TraceKit repository](https://github.com/teezyyoxo/TraceKit) for the source and to report a privacy issue.

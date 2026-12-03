#!/bin/bash
# Stage the TraceKit web renderer and license notices in the app bundle.
# The iOS shell loads web/viewer.html in WKWebView.
set -euo pipefail

SRC="$PROJECT_DIR/Web"
DEST="$CODESIGNING_FOLDER_PATH/web"

ASSETS=(viewer.html viewer.js viewer.css)

for a in "${ASSETS[@]}"; do
    if [ ! -f "$SRC/$a" ]; then
        echo "error: stage_assets.sh: missing renderer asset $SRC/$a" >&2
        exit 1
    fi
done
if [ ! -f "$PROJECT_DIR/third_party_licenses.txt" ]; then
    echo "error: stage_assets.sh: ios/third_party_licenses.txt is missing —" \
         "run packaging/collect_ios_licenses.py and commit the result." >&2
    exit 1
fi

rm -rf "$DEST"
mkdir -p "$DEST"
for a in "${ASSETS[@]}"; do
    cp "$SRC/$a" "$DEST/$a"
done
cp "$PROJECT_DIR/third_party_licenses.txt" "$DEST/third_party_licenses.txt"
PRACTICE="$CODESIGNING_FOLDER_PATH/practice"
mkdir -p "$PRACTICE"
cp "$PROJECT_DIR/Practice/LED Practice Board.brd" "$PRACTICE/"
cp "$PROJECT_DIR/Practice/LED Practice Schematic.pdf" "$PRACTICE/"
echo "Staged ${#ASSETS[@]} web assets + iOS license notices into web/"

#!/usr/bin/env bash
# Render LingoX screenshots (3 themes x 5 tabs x phone/desktop) to a directory.
# Usage: test/screenshots/run.sh [output_dir]   (default /tmp/lingox_shots)
# Optional: SCREENSHOT_FILTER=<substring> to render only matching file names.
set -euo pipefail
cd "$(dirname "$0")/../.."
OUT="${1:-/tmp/lingox_shots}"
mkdir -p "$OUT"
SCREENSHOT_DIR="$OUT" /usr/local/flutter/bin/flutter test test/screenshots/screenshot_test.dart
echo "Screenshots written to $OUT (see $OUT/errors.txt)"

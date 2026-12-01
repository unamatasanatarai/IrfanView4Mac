#!/usr/bin/env bash
# Launches the built app with sample images and saves a PNG of its key window.
# Usage: scripts/snapshot.sh <output.png> [--perform selector: ...] [file...]
set -euo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/.."
source scripts/config.sh
out="$(cd "$(dirname "$1")" && pwd)/$(basename "$1")"
shift
[[ -d build/samples ]] || swift scripts/make_sample_images.swift build/samples >/dev/null
binary="build/${APP_DISPLAY_NAME}.app/Contents/MacOS/${APP_NAME}"
pkill -x "$APP_NAME" 2>/dev/null || true
"$binary" "$@" --delay "${SNAPSHOT_DELAY:-1.5}" --snapshot "$out" >/dev/null 2>&1 &
pid=$!
for _ in $(seq 1 60); do
    kill -0 "$pid" 2>/dev/null || break
    sleep 0.5
done
kill "$pid" 2>/dev/null || true
[[ -f "$out" ]] && echo "Saved $out" || { echo "Snapshot failed" >&2; exit 1; }

# IrfanView for Mac

<p align="center">
  <img src="Resources/AppIcon.png" width="128" height="128" alt="IrfanView for Mac Icon" />
</p>

**A native macOS image viewer, editor, and batch processor built in Swift and AppKit — combining keyboard-driven speed with lossless metadata editing, duplicate detection, and Finder integration.**

IrfanView for Mac brings fast, folder-first image viewing and power-user media workflows to macOS 12.0+. Open a single photo or an entire directory, step through files with preloaded neighbors, inspect EXIF/IPTC/XMP data, batch-convert or rename hundreds of images in parallel, and clean up exact or visually similar duplicates from one lightweight native app.

![Swift](https://img.shields.io/badge/Swift-5.7+-F05138?logo=swift&logoColor=white)
![Platform](https://img.shields.io/badge/Platform-macOS%2012.0+-000000?logo=apple&logoColor=white)
![Framework](https://img.shields.io/badge/Framework-AppKit-0D96F6)
![Architecture](https://img.shields.io/badge/Arch-arm64%20%7C%20x86__64-555555)
![License](https://img.shields.io/badge/License-GPL--2.0-blue.svg)

> **Download:** Grab the latest Universal (`arm64` + `x86_64`) DMG from [GitHub Releases](https://github.com/unamatasanatarai/IrfanView4Mac/releases/latest).

---

## Why IrfanView for Mac

Managing large image folders on macOS often means bouncing between Preview for viewing, Finder for file organization, and separate utilities for batch renaming, metadata stripping, or duplicate cleanup.

IrfanView for Mac unifies the entire workflow into a single native AppKit application:

- **Instant folder navigation** with neighbor preloading and EXIF-aware decoding.
- **Keyboard-first control** where every menu command is customizable with conflict detection, `Esc` dismissal for modals and tool windows, and a double-press `⌘Q` quit guard.
- **Non-destructive batch and metadata tools** that protect originals and rewrite EXIF/IPTC/XMP tags without re-compressing pixels.
- **Portable configuration** with single-file JSON export/import for preferences, keyboard shortcuts, and batch presets.
- **Native macOS integration** supporting Light/Dark appearance, Finder Services, Dock drops, and system scanners.

---

## Key Capabilities

### Fast Folder-First Viewing & Navigation
Decode images quickly through ImageIO with automatic EXIF orientation, neighbor preloading, and an IrfanView-style status bar (`W x H x BPP | index | zoom | file / memory size | date`). Step through folders with arrow keys, Home/End, random jump, or go-to index, and zoom effortlessly with fit modes, cursor-centered zoom, pinch gestures, Space/right/middle-drag panning, and double-click fit-to-100% toggling.

### Full-Screen & Configurable Slideshow
Switch to borderless full-screen mode (`F`) with optional filename overlays and an auto-hidden cursor, or launch slideshows (`W`) with configurable intervals, looping, random shuffle, and transitions.

### Thumbnail Browser & Direct File Management
Browse directories with a split folder tree and disk-cached thumbnail grid (`⇧⌘T`). Filter, sort, tag, and multi-select images, then rename (`F2`), move (`F7`), copy (`F8`), search (`⌘F`), reveal in Finder, or Move to Trash with Undo.

### Image Editing & Flexible Export
Crop and straighten, resize or resample (Lanczos, Mitchell, bicubic), adjust canvas size, rotate/flip, and apply grayscale, negative, or sharpen filters with undo support. Save or export with configurable JPEG/HEIC/JPEG 2000 quality, progressive JPEG encoding, DPI preservation, metadata retention, and optional overwrite confirmation before replacing originals.

### Parallel Batch Conversion & Renaming
Convert formats, rename files, or run both in one pass (`⇧⌘B`). Chain ordered processing steps, build dynamic names using tokens (`$N`, `###`, `$E36867(%Y-%m-%d)`), preview results with a dry-run table before touching disk, save reusable presets, and process files in parallel without ever overwriting originals.

### Lossless Metadata Inspection & Editing
Inspect general file attributes alongside camera, exposure, lens, GPS, IPTC, XMP, and ICC profile tags in a filterable, copyable panel (`⌘I`, `E`). Edit author, copyright, keywords, comments, date shifts, and GPS coordinates (`⇧⌘E`)—rewritten atomically without re-compressing pixels in JPEG, PNG, TIFF, and HEIC files.

### Exact & Visual Duplicate Detection
Scan folders and subdirectories (`⇧⌘D`) for byte-identical duplicates (SHA-256) or visually similar images (perceptual hashing with adjustable tolerance). Review groups with a built-in image preview panel, relative folder paths, and file size details, toggle marks with the spacebar, and move redundant copies to Trash.

### Scanning, Multipage Export & Printing
Acquire pages from connected or network scanners via ImageCaptureCore, reorder scanned pages, and combine them into multipage PDF or LZW-compressed TIFF files. Print single or multiple images per page with custom scaling, margins, grid rows/columns, captions, borders, and page numbers.

### Customizable Shortcuts, Preferences & Portable Settings
Re-assign any menu command in the Keyboard Shortcut Editor with live conflict detection, or back up and restore your entire setup—preferences, keyboard shortcuts, and batch presets—in a single JSON archive. A built-in quit confirmation guard (`QuitGuard`) prevents accidental `⌘Q` exits by requiring a second press with a floating HUD prompt.

---

## How It Works

1. **Open** any image or folder via the app, Finder *Open With*, or by dropping files onto the Dock icon.
2. **Browse & Inspect** using keyboard navigation, zoom presets, the EXIF/IPTC/XMP info panel (`⌘I`), or the Thumbnail Browser (`⇧⌘T`).
3. **Process & Organize** by applying quick edits, running a Batch Conversion/Rename job (`⇧⌘B`), updating metadata losslessly (`⇧⌘E`), or finding duplicates (`⇧⌘D`).
4. **Save or Output** with full control over format, compression quality, metadata retention, printing, or multipage PDF/TIFF export.

---

## Supported Formats & macOS Integration

- **Readable Formats:** JPEG, PNG, TIFF, BMP, GIF, HEIC, HEIF, WebP, PDF, ICO, ICNS, TGA, JPEG 2000, OpenEXR, PSD, AVIF, DNG, PBM, HDR.
- **Writable Formats:** JPEG, PNG, TIFF, BMP, GIF, HEIC, JPEG 2000, PDF (via system ImageIO codecs).
- **Finder & System Integration:** Finder *Open With*, Dock drag-and-drop, Finder Services, Dock menu actions, optional default image viewer registration, System/Light/Dark appearance modes, and fully customizable keyboard shortcuts.

---

## Quick Start

### Install from Release

Download the latest Universal (`arm64` + `x86_64`) `.dmg` from [GitHub Releases](https://github.com/unamatasanatarai/IrfanView4Mac/releases/latest), open the disk image, and drag **IrfanView for Mac** into **Applications**.

### Build from Source

#### Prerequisites

- **macOS 12.0** or later
- **Xcode Command Line Tools** (`swiftc`, `xcrun`, `codesign`, `lipo`, `sips`, `iconutil`)
- `make` and `bash`

#### Build and Run Locally

Clone the repository and launch a debug build directly:

```bash
git clone https://github.com/unamatasanatarai/IrfanView4Mac.git
cd IrfanView4Mac
make run
```

To build an optimized release `.app` bundle or a universal (`arm64` + `x86_64`) DMG installer:

```bash
make build   # Outputs build/IrfanView for Mac.app
make dmg     # Builds universal .app bundle and styled DMG package
```

### All Make Targets

| Command | Description |
|---|---|
| `make help` | List available Makefile targets |
| `make debug` | Fast incremental single-architecture debug build (`-Onone`) |
| `make build` | Release build (`-Osize`, WMO, ThinLTO) into `build/IrfanView for Mac.app` |
| `make run` | Terminate running instances, run a debug build, and launch the app |
| `make kill` | Terminate running instances of the app |
| `make test` | Compile and run the native Swift unit test suite |
| `make coverage` | Run tests with coverage instrumentation (`build/coverage/export.json`) |
| `make crap` | Recompute coverage and fail if any function exceeds the CRAP threshold |
| `make dmg` | Build universal (`arm64` + `x86_64`) `.app` bundle for DMG packaging |
| `make release <x.y.z>` | Run tests, build DMG, generate release notes, tag, push, and publish |
| `make revoke` | Reset TCC permissions (`tccutil`) and flush LaunchServices and QuickLook caches |
| `make clean` | Remove `build/`, `.build/`, and `/tmp/RunSwiftTests*` |

> **Note:** `make release` additionally requires `git`, `curl`, `jq`, `gh` (authenticated), and a `GEMINI_API_KEY` environment variable.

---

## Configuration

Build and bundle settings live in [scripts/config.sh](scripts/config.sh) and can be overridden via environment variables:

| Variable | Default | Purpose |
|---|---|---|
| `APP_NAME` | `IrfanView4Mac` | Executable and internal target name |
| `APP_DISPLAY_NAME` | `IrfanView for Mac` | Bundle display name shown in Finder and Dock |
| `BUNDLE_ID` | `com.irfanview.4mac` | Bundle identifier and ad-hoc signing requirement |
| `MIN_MACOS_VERSION` | `12.0` | Minimum deployment target passed to `swiftc` |
| `ARCHS` | `host` | Target architectures for `build`/`debug` (`host`, `arm64`, `x86_64`) |
| `RELEASE_ARCHS` | `arm64 x86_64` | Target architectures for `make dmg` |
| `SIGNING_IDENTITY` | `-` | Code signing identity (`-` for ad-hoc or Developer ID) |
| `LS_UI_ELEMENT` | `false` | Sets `LSUIElement` in `Info.plist` (`true` hides Dock icon) |
| `COPYRIGHT` | `Copyright © <year>. All rights reserved.` | `NSHumanReadableCopyright` in `Info.plist` |

---

## Testing & Quality

IrfanView for Mac includes a native Swift unit test suite and a CRAP (Change Risk Anti-Patterns) complexity/coverage gate:

```bash
make test         # Compile Sources/App and Tests/AppTests incrementally and run all tests
make crap         # Enforce per-function CRAP score <= 6 and check against baseline
scripts/gate.sh   # Run both the unit test suite and the CRAP quality gate
```

Snapshot automation is also available via `scripts/snapshot.sh <png> [files] [--perform action:] [--window title] [--tree-root dir]` to launch the built app and capture window PNGs.

---

## License

This project is licensed under the **GNU General Public License v2.0**. See [LICENSE](LICENSE) for details.

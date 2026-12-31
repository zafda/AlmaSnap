# AlmaSnap (v0.1.3)

**English** | [简体中文](README_CN.md)

A lightweight, native macOS menu-bar screenshot, annotation, pin-to-screen, and offline OCR utility built with Swift, ScreenCaptureKit, and Vision.

## Demo

<p align="center">
  <a href="docs/assets/region-annotate.png"><img src="docs/assets/region-annotate.png" alt="AlmaSnap region capture with annotation toolbar" width="100%"></a>
</p>
<p align="center">
  <a href="docs/assets/ocr-split.png"><img src="docs/assets/ocr-split.png" alt="AlmaSnap offline OCR split view" width="92%"></a>
</p>
<p align="center">
  <a href="docs/assets/quick-settings.png"><img src="docs/assets/quick-settings.png" alt="AlmaSnap shortcut and trigger settings" width="76%"></a>
</p>

## Features

- **Flexible Triggers**: Double-tap a modifier key (default **double-tap `⌘`**, configurable to any/left/right `⌘`, any/right `⌥`, `⌃`, or `⇧`, or disabled), customizable global hotkeys (`⌥⇧A` region capture, `⌥⇧⌘A` fullscreen capture, `⌥⌘V` pin image from clipboard), or URL schemes (`almasnap://capture`, `almasnap://fullscreen`, `almasnap://pin`).
- **Smart Selection**: Hover over windows to highlight and click-to-capture, or drag freely. The selection crosshair shows an 8× pixel magnifier with HEX color and `x, y` coordinates, plus live pixel dimensions while dragging. Resize or drag locked selections via 8 handles.
- **Rich Annotations & Editing**: Rectangles (`R`), Ellipses (`O`), Tapered Arrows (`A`) with draggable endpoints, Freehand Pen (`P`), Mosaic (`M`), Inline Text (`T`), and Auto-incrementing Numbered Steps (`N`). Move, resize, and re-edit text inline with full Undo/Redo (`⌘Z` / `⇧⌘Z`). Rectangle, ellipse, and pen share one toolbar picker; color and line width share one secondary popover.
- **Pin & Zoom (`D` / `⌘D` / `⌥⌘V`)**: Float screenshots, clipboard images, or clipboard text above all windows with proportional corner resizing, scroll/trackpad zoom, hover close button, and quick copy/save context menu. Clipboard image pins that match the last AlmaSnap capture reopen at that screenshot origin. Successive `⌥⌘V` triggers walk the three most recent copies from newest to oldest once; after that, later triggers keep pinning the newest copy.
- **Local Vision OCR (`I`)**: Split-view window with interactive line overlays on the left and editable text on the right, executed inside an isolated `--ocr-worker` subprocess so model memory is reclaimed immediately after recognition.
- **100% Local & Private**: No network requests, no telemetry, no cloud uploads. Everything stays on your Mac.

## Requirements

- **macOS 14.0 (Sonoma)** or later
- **Apple Silicon (`arm64`)**: Current build targets Apple Silicon by default. Universal (`arm64` + `x86_64`) Intel Mac support is planned in [`docs/TODO.md`](docs/TODO.md).
- **Xcode / Swift 6.2+** (for building from source)

## Quick Start

```bash
git clone https://github.com/zafda/AlmaSnap.git
cd AlmaSnap
./scripts/build_app.sh          # Produces dist/AlmaSnap.app (local cert or ad-hoc signed)
open dist/AlmaSnap.app          # Or double-click dist/AlmaSnap.app in Finder
```

- **Move to Applications**: If launched directly from Downloads, Desktop, or another temporary location, AlmaSnap offers a one-click move into `/Applications` (or `~/Applications`) and clears the quarantine attribute before relaunching, so Screen Recording and Launch at Login permissions remain stable. You can also trigger the move at any time from the menu bar or the Settings/Permission Guide windows.
- **Gatekeeper on first launch**: An ad-hoc signed or unnotarized `.app` transferred from another Mac may be blocked by Gatekeeper. After moving `AlmaSnap.app` to `/Applications`, clear the quarantine attribute if prompted:
  ```bash
  xattr -cr /Applications/AlmaSnap.app
  ```
- **Permission Guide**: If Screen Recording permission is missing on first launch, a floating Permission Guide window shows live Screen Recording and Accessibility status; click "Open Settings" to grant access, then click "Granted, Restart to Apply" to finish onboarding and open the control panel.
- **Permissions**: **Screen Recording** is required for region/fullscreen capture (`⌥⇧A` / `⌥⇧⌘A`); **Accessibility** is optional and only needed for global double-tap modifier triggers.
- **Double-tap modifier trigger**: To trigger capture with **double-tap `⌘`** in any app, enable **Accessibility** permission in System Settings (takes effect immediately, no relaunch required); without Accessibility permission, `⌥⇧A` still works (the screenshot itself still requires Screen Recording permission). Clipboard pinning (`⌥⌘V`) works without either permission.

> During development you can also run the binary directly from a terminal with `./dist/AlmaSnap.app/Contents/MacOS/AlmaSnap`; it inherits the terminal's permission grants.

After launch, a viewfinder icon appears in the menu bar (no Dock icon). Only one AlmaSnap process stays running; opening `AlmaSnap.app` again activates that instance and brings up the quick control & shortcut settings panel.

## Shortcuts & Actions

> Interaction details are documented in [`docs/SPEC.md`](docs/SPEC.md).

| Action | Default Shortcut / Trigger |
|---|---|
| Region Capture | **Double-tap `⌘`** (configurable to any/left/right `⌘`, any/right `⌥`, `⌃`, `⇧`, or off) or **`⌥⇧A`** (customizable) |
| Fullscreen Capture & Copy | **`⌥⇧⌘A`** (customizable) |
| Pin Image or Text from Clipboard | **`⌥⌘V`** (customizable) |
| Copy Pixel Color | **`S`** during capture (customizable) |
| URL Schemes | `open almasnap://capture` / `almasnap://fullscreen` / `almasnap://pin` |
| Tools | `R` (Rect) · `O` (Ellipse) · `A` (Arrow) · `P` (Pen) · `M` (Mosaic) · `T` (Text) · `N` (Step) |
| Undo / Redo | **`⌘Z`** / **`⇧⌘Z`** |
| Copy to Clipboard | **`Enter`** / **`⌘C`** / Double-click selection |
| Save Image | **`⌘S`** (native Save panel: remembers the last directory, defaults to `PNG (*.png)`) |
| Pin to Screen | **`D`** / **`⌘D`** |
| Extract Text (OCR) | **`I`** (left image / right text; editable, merge line breaks, copy all) |
| Cancel | **`Esc`** / Right-click |

Menu bar items also include Launch at Login, Open Last Save Folder, Move to Applications, Permission Guide, and About AlmaSnap.

Text tool: click the selection to place an input box → type (standard `⌘C / ⌘V / ⌘X / ⌘A / ⌘Z` shortcuts work) → `Enter` to commit and continue with the next segment, `Esc` to cancel.

## Troubleshooting

- **Screen Recording permission stops working after rebuilding or updating**: macOS TCC binds permissions to the app's code-signing identity. Move `AlmaSnap.app` into `/Applications`, or run `./scripts/setup_dev_signing.sh` once as described in [`CONTRIBUTING.md`](CONTRIBUTING.md), then re-grant permission.
- **Menu bar icon is hidden by the notch**: Open `AlmaSnap.app` again to bring up the quick control panel directly.
- **Gatekeeper blocks an unnotarized build**: Clear the quarantine attribute with `xattr -cr /Applications/AlmaSnap.app`.
- **Hotkeys do not respond or conflict with other tools**: Customize them in the quick control panel, or check System Settings → Accessibility.

## Testing

```bash
swift test            # Unit & regression test suite
./Tests/e2e.sh        # Desktop E2E script (requires unlocked GUI session & permissions)
```

## Documentation

Technical design documents under `docs/` are written in Simplified Chinese (with Swift/macOS API identifiers in English):

- [`docs/SPEC.md`](docs/SPEC.md) — Product specification & interaction rules
- [`docs/ARCHITECTURE.md`](docs/ARCHITECTURE.md) — Module layout, coordinate contracts, state machine, & engineering invariants
- [`docs/TESTING.md`](docs/TESTING.md) — Unit test matrix & desktop E2E guide
- [`docs/TODO.md`](docs/TODO.md) — Roadmap & known edge cases
- [`CHANGELOG.md`](CHANGELOG.md) — Release history
- [`CONTRIBUTING.md`](CONTRIBUTING.md) — Contributor & local code-signing guide

## License

[MIT](LICENSE) © 2026 zafda

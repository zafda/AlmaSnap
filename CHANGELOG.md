# Changelog

All notable changes to AlmaSnap will be documented in this file.

## [v0.1.4-wen]

### Changed
- **Toolbar confirm and cancel order**: The trailing action is now a checkmark that copies and finishes the capture.
- **White confirm checkmark**: The confirm checkmark uses the same white tint as the other toolbar icons.
- **Cancel placement**: The cancel `xmark` sits to the right of the OCR button and to the left of the trailing separator.
- **Compact color picker**: The six inline color dots are collapsed into one current-color button that opens a secondary palette.
- **Mosaic icon**: The mosaic tool uses a 3×3 grid square icon.
- **Mosaic stacking**: Rectangles, ellipses, arrows, pen strokes, text, and step markers stay above mosaic redaction.
- **Grouped shape tools**: Rectangle, ellipse, and pen share one toolbar button that opens a secondary picker.
- **Combined color and width picker**: Color and line width share one secondary popover, split by a `|` divider.
- **Removed duplicate copy icon**: The trailing checkmark remains the toolbar copy-and-finish action.
- **Shape tool memory**: After the selection locks, the last rectangle, ellipse, or pen tool is selected automatically; the first use defaults to rectangle.
- **Selectable mosaic**: Dragging a mosaic box shows a border immediately in the current color at 30% opacity; the mosaic tool can still select existing mosaics, which can be moved or resized, and the border disappears when it loses focus.
- **Clipboard pin placement**: Pinning a clipboard image that matches the last AlmaSnap capture restores that screenshot origin; other images pin at the pointer.
- **Crosshair magnifier**: Region capture now shows a loupe beside the crosshair as soon as selection starts, with pixel coordinates and the current pixel color.
- **Copy pixel color shortcut**: During capture, `S` copies the current pixel HEX value; the shortcut is configurable in shortcut settings.
- **Copy color hint**: The magnifier shows a small hint based on the current copy-color shortcut, such as `s 复制`.
- **Single instance**: Launching AlmaSnap again activates the already running process instead of opening a second menu-bar instance.
- **Transparent text editor**: The inline text box is transparent with no placeholder or border; the caret uses the selected annotation color at 80% opacity.
- **Continuous text input**: After committing a text annotation, the next segment can be typed immediately without an extra click to regain focus.
- **Pin clipboard text**: Pin from clipboard now shows clipboard text as a floating text pin when the pasteboard has no image.
- **Clipboard pin history**: Successive pin-from-clipboard triggers walk recent copies from newest to oldest, so a later text copy can be pinned first and earlier screenshots can be pinned afterward. History is walked only once; after that, later triggers keep pinning the newest copy until a new copy arrives. Only the three most recent pin-able copies are kept.

## [v0.1.3] - 2026-12-21

### Changed
- **Default pin-from-clipboard hotkey**: Changed the default shortcut from `⌥⇧V` to `⌥⌘V`.

### Fixed
- **Overlay dismissal & global Escape fallback**: Close overlay panels non-opaquely on exit, return frontmost focus to the previous app after copy/save/cancel, reset the double-tap detector on overlay finish, and add a global `Esc` fallback listener so the capture overlay can never get stuck even if focus is lost.
- **OCR paragraph merge preserves manual edits & IME input**: Merging, restoring, or copying in the OCR result window flushes active `NSTextView` / IME composition first and keeps manual edits instead of overwriting them with the initial recognition text.
- **Atomic relocation without downgrades**: Moving into Applications stages a same-volume copy and replaces the existing bundle atomically, refuses to overwrite a newer installed version with an older one, and clears the quarantine attribute on the installed bundle after replacement.
- **Standard sRGB color sampling**: `hexColor` always converts sampled pixels into standard 8-bit sRGB HEX (including Display P3 captures) and safely rejects non-finite or negative coordinates.
- **Deterministic cursor restore**: Exiting the capture overlay restores the arrow cursor from `OverlayController.finish()`.
- **Documentation and shortcut/permission accuracy**: Clarified Screen Recording vs. Accessibility requirements, double-tap modifier choices, copy triggers, mosaic block sizing, OCR temporary files, and E2E process cleanup; updated docs and tests to neutral behavior-based wording.

## [v0.1.2] - 2026-12-21

### Added
- **Pin from Clipboard** (`⌥⇧V` / menu bar / `almasnap://pin`): Float images or Finder-copied image files directly onto the screen without entering capture overlay or requiring screen recording permission.
- Seamless upgrade for v0.1.1 trigger settings JSON payloads to include `pinClipboardHotKey`.

## [v0.1.1] - 2026-12-18

### Added
- **Trigger & System Integration**: Double-tap modifier trigger (`⌘`/`⌥`/`⌃`/`⇧` with anti-accidental state machine), customizable Carbon hotkeys, Shortcut Settings panel, `almasnap://` URL scheme (`capture` / `fullscreen`), native `SMAppService` Launch at Login, and `/Applications` auto-relocation prompt.
- **Permission Onboarding**: Always-on-top permission guide window with live Screen Recording & Accessibility status checks and one-click relaunch.
- **Capture & Selection**: Multi-display ScreenCaptureKit capture (preserving existing pinned windows and shadows), hover window detection with click-to-select, 8× pixel magnifier with HEX color picker, and 8-handle selection resizing/dragging.
- **Annotations & Editing**: Rectangles (`R`), Ellipses (`O`), Tapered arrows (`A`) with draggable endpoints, Pen (`P`), Mosaic (`M`), Inline Text (`T`), auto-incrementing Numbered Steps (`N`), inline move/resize/re-edit, and standard Edit menu shortcuts inside text inputs.
- **Output & OCR**: Native `NSSavePanel` with remembered save directory, immediate PNG + lazy TIFF clipboard copy, proportional corner & scroll/trackpad zoom for pinned floating windows, and split-view local Vision OCR (`I`) isolated in an `--ocr-worker` subprocess to reclaim model memory.
- **About Window**: Native About AlmaSnap panel with version copy support.

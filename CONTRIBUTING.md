# Contributing to AlmaSnap

Thank you for your interest in contributing to AlmaSnap!

## Development Environment

- **macOS 14.0+** (Sonoma or newer)
- **Swift 6.2+** (via Xcode or Xcode Command Line Tools)

## Building & Testing

```bash
# Run unit & regression tests
swift test

# Build Release .app bundle into dist/AlmaSnap.app
./scripts/build_app.sh
```

### Tip: Preserve macOS TCC Permissions Across Rebuilds

If you build repeatedly with ad-hoc signing (`codesign --sign -`), macOS resets Screen Recording and Accessibility permissions whenever the binary hash changes.

To avoid re-granting permissions on every rebuild, run `./scripts/setup_dev_signing.sh` once, or create a self-signed Code Signing certificate in **Keychain Access** named **`AlmaSnap Dev`**:

1. Open **Keychain Access** → Menu Bar → **Certificate Assistant** → **Create a Certificate…**
2. Name: `AlmaSnap Dev`
3. Identity Type: `Self Signed Root`
4. Certificate Type: `Code Signing`
5. Click **Create**.

`scripts/build_app.sh` automatically detects `"AlmaSnap Dev"` (or an `"Apple Development:*"` certificate) and signs `dist/AlmaSnap.app` with it, keeping your TCC permissions intact. You can also override it via `ALMASNAP_SIGN_IDENTITY`.

## Project Rules & Documentation

- Please read [`AGENTS.md`](AGENTS.md) and [`docs/ARCHITECTURE.md`](docs/ARCHITECTURE.md) before modifying coordinate math, rendering, or capture flows.
- Follow the documentation standards in [`AGENTS.md`](AGENTS.md) (single source of truth per document, no local machine names or absolute paths, and update matching `docs/` / `CHANGELOG.md` entries when behavior changes).
- Run `swift test` and `./scripts/build_app.sh` before submitting a pull request.

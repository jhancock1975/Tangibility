# Standing instructions for Tangibility

- Design: `docs/superpowers/specs/2026-12-19-tangibility-design.md`. Read it first.
- Shared Swift (`Sources/TangibilityModel`, `TangibilityEngine`, `TangibilityScene`) must build
  both natively and for WebAssembly. Standard library + FoundationEssentials only; no Accelerate,
  Metal, threads, Dispatch or Apple-only APIs in shared targets. Platform speedups go behind protocols
  implemented in the app.
- Wasm build needs the swift.org toolchain: `source scripts/env.sh`, then
  `swift build --swift-sdk $TANGIBILITY_WASM_SDK`. Xcode's toolchain cannot link Wasm.
- `swift test` must pass natively. `scripts/test.sh` runs everything and must be green before commit.
- The iPhone project is generated: edit `app/project.yml`, run `xcodegen generate` in `app/`, commit both.
- Test on a simulator you boot yourself (`Tangibility iPhone 17`, created by `scripts/test.sh`).
  Leave other projects' booted simulators alone. Never drive a physical phone.
- Chrome on macOS is the only supported browser for now.
- Every number drawn in the scene must come from the real engine. No faked learning.
- No accounts, no network calls, no tracking. Apache-2.0; nothing copyleft.
- Never commit signing keys, profiles or certificates.

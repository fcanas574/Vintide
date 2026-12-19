# Sikarugir Microphone Input for v0.9.2

## Summary

Patch the Sikarugir `winecoreaudio.so` Audio Unit subtype used for HAL input
so microphone capture uses `kAudioUnitSubType_HALOutput` instead of the
default input description. The patch applies to the base Sikarugir runtime,
the DXMT copy, and the D3DMetal copy.

## Approaches considered

1. **Centralized `Engine` helper (selected):** expose one binary patch method
   and invoke it from engine and graphics lifecycle code.
2. **Graphics-only patching:** place byte operations in `GraphicsStore`. This
   would leave base-engine installs inconsistently handled.
3. **Recursive launch-time discovery:** scan runtime directories for every
   `winecoreaudio.so`. This is broader than necessary and could modify files
   outside known support paths.

The centralized helper is selected because both engine installation and
graphics preparation need the same byte-level invariant.

## Binary patch

Add a helper to `Engine` in `desktop/Runtime.swift`.

- The on-disk signatures are the ASCII bytes `auoudef ` and `auouahal`.
- Read `winecoreaudio.so` only when it exists.
- Search for `auoudef ` and replace only the first occurrence with `auouahal`.
- If the file contains no `auoudef ` signature, treat the operation as a
  successful no-op. This includes already-patched binaries and unexpected
  layouts.
- Write the modified file atomically and ad-hoc codesign it with
  `/usr/bin/codesign --force --sign -`.
- Re-running the patch is a fast no-op because no `auoudef ` signature remains.
- If reading, writing, or codesigning fails, warn through the existing
  diagnostic path and continue rather than blocking launch. Do not throw for
  a missing or ambiguous target.

The replacement must not alter later occurrences of `auoudef `, including the
AUGraph MIDI-node occurrence.

## Application paths

Patch these locations only:

- Base Sikarugir:
  `Engine.directory/wswine.bundle/lib/wine/x86_64-unix/winecoreaudio.so`
- DXMT:
  `GraphicsStore.directory/wswine.bundle/lib/wine/x86_64-unix/winecoreaudio.so`
- D3DMetal:
  `GraphicsStore.apple/wine/x86_64-unix/winecoreaudio.so`

Call the base patcher:

- after a successful Sikarugir unpack, before moving the staged runtime to
  `Engine.directory`;
- during `Engine.checkWine(in:)` so existing `sikarugir-10.0_8` installs are
  patched on the next launch.

Call the DXMT patcher:

- after the DXMT bundle copy is assembled;
- in `GraphicsStore.configure` before use, so an existing DXMT install is
  repaired on next launch.

Call the D3DMetal patcher:

- after `prepareLayer(.d3dMetal)` finishes assembling `GraphicsStore.apple`;
- in `GraphicsStore.configure` before use for existing D3DMetal installs.

The patcher does not alter stable Wine, Wine DXVK, or Alloy.

## Testing

Add focused checks to `tests/CatalogTests.swift` using a temporary binary:

- one fixture containing `auoudef ` twice; after patching, the first occurrence
  is `auouahal` and the second remains `auoudef `;
- a second run is a no-op and leaves the same bytes;
- a missing file is a successful no-op;
- an already-patched file is a successful no-op.

The production test executable remains the repository's existing
`target/test-catalog` Swift test path.

## Verification

- Run the full Rust, Swift, localization, macOS build, and CLI smoke checks
  specified in CI.
- Run `bash desktop/build.sh`.
- Inspect an installed Sikarugir runtime with `otool -tV` and confirm the
  relevant bytes in `winecoreaudio.so`.
- Run `codesign --verify --deep --strict` on both the app and patched
  `winecoreaudio.so` when an installation exists.

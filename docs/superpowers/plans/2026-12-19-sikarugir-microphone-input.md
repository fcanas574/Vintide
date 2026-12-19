# Sikarugir Microphone Input Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Patch Sikarugir, DXMT, and D3DMetal `winecoreaudio.so` binaries so microphone input uses HALOutput while preserving the AUGraph MIDI occurrence.

**Architecture:** Add a centralized, nonthrowing binary patch helper to `Engine`, then invoke it from existing engine and graphics lifecycle points. The helper finds `auoudef ` only when no `auouahal` signature exists, replaces the first occurrence, writes atomically, and re-signs the file ad hoc.

**Tech Stack:** Swift 5, Foundation, SwiftUI app packaging, Rust CLI, XCTest-style precondition checks in `tests/CatalogTests.swift`.

---

### Task 1: Add failing binary-patch tests

**Files:**
- Modify: `tests/CatalogTests.swift`

- [ ] **Step 1: Add a temporary-binary test for first-occurrence replacement and idempotence**

Insert this block near the beginning of `CatalogTests.main()` before `try await checkAppUpdates()`:

```swift
        let coreAudioFolder = FileManager.default.temporaryDirectory
            .appending(path: "vintide-coreaudio-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: coreAudioFolder,
            withIntermediateDirectories: true)
        let coreAudio = coreAudioFolder.appending(path: "winecoreaudio.so")
        var fixture = Array("prefix".utf8)
        fixture.append(contentsOf: "auoudef ".utf8)
        fixture.append(contentsOf: "middle".utf8)
        fixture.append(contentsOf: "auoudef ".utf8)
        fixture.append(contentsOf: "suffix".utf8)
        try Data(fixture).write(to: coreAudio)

        Engine.patchWineCoreAudio(in: coreAudio)
        fixture = Array(try Data(contentsOf: coreAudio))
        let patched = Data(fixture).range(of: Data("auouahal".utf8)) != nil
        let remainingDefault = Data(fixture).range(of: Data("auoudef ".utf8)) != nil
        precondition(patched && remainingDefault)

        let patchedBytes = fixture
        Engine.patchWineCoreAudio(in: coreAudio)
        precondition(Array(try Data(contentsOf: coreAudio)) == patchedBytes)

        let missing = coreAudioFolder.appending(path: "missing-winecoreaudio.so")
        Engine.patchWineCoreAudio(in: missing)
        precondition(!FileManager.default.fileExists(atPath: missing.path))
        try FileManager.default.removeItem(at: coreAudioFolder)
```

- [ ] **Step 2: Run the Swift test build and confirm it fails because the helper is missing**

Run:

```sh
swiftc -parse-as-library desktop/Catalog.swift desktop/Runtime.swift desktop/Alloy.swift desktop/LiveRenderer.swift desktop/Spaces.swift desktop/Graphics.swift desktop/MouseRecovery.swift desktop/AppLibrary.swift desktop/InstallerWindow.swift desktop/Compatibility.swift desktop/GameStores.swift desktop/SetupPlan.swift desktop/Localization.swift desktop/AppUpdates.swift desktop/EpicLibrary.swift desktop/EpicAchievements.swift tests/CatalogTests.swift -o target/test-catalog
target/test-catalog
```

Expected: compilation fails with `value of type 'Engine' has no member 'patchWineCoreAudio'`.

- [ ] **Step 3: Commit the failing test**

```sh
git add tests/CatalogTests.swift
git -c commit.gpgsign=false commit -m "test: cover Sikarugir coreaudio patching"
```

### Task 2: Implement the centralized binary patch helper

**Files:**
- Modify: `desktop/Runtime.swift`

- [ ] **Step 1: Add byte constants and a patch helper beside `Engine.directory`**

Add after `var directory: URL { Self.root.appending(path: version) }`:

```swift
    static func patchWineCoreAudio(in binary: URL) {
        guard FileManager.default.isReadableFile(atPath: binary.path),
              let original = try? Data(contentsOf: binary)
        else { return }

        let defaultBytes = Array("auoudef ".utf8)
        let halOutputBytes = Array("auouahal".utf8)
        var bytes = Array(original)

        guard !contains(bytes, halOutputBytes),
              let first = firstRange(in: bytes, defaultBytes)
        else { return }

        bytes.replaceSubrange(first, with: halOutputBytes)
        guard (try? Data(bytes).write(to: binary, options: .atomic)) != nil else { return }

        let sign = Process()
        sign.executableURL = URL(filePath: "/usr/bin/codesign")
        sign.arguments = ["--force", "--sign", "-", binary.path]
        do {
            try sign.run()
            sign.waitUntilExit()
        } catch {
            return
        }
        guard sign.terminationStatus == 0 else { return }
    }

    private static func contains(_ bytes: [UInt8], _ candidate: [UInt8]) -> Bool {
        firstRange(in: bytes, candidate) != nil
    }

    private static func firstRange(in bytes: [UInt8], _ candidate: [UInt8])
        -> Range<Int>? {
        guard candidate.count <= bytes.count else { return nil }
        for index in 0...(bytes.count - candidate.count) {
            if Array(bytes[index..<(index + candidate.count)]) == candidate {
                return index..<(index + candidate.count)
            }
        }
        return nil
    }
```

- [ ] **Step 2: Run the focused Swift test**

Run:

```sh
swiftc -parse-as-library desktop/Catalog.swift desktop/Runtime.swift desktop/Alloy.swift desktop/LiveRenderer.swift desktop/Spaces.swift desktop/Graphics.swift desktop/MouseRecovery.swift desktop/AppLibrary.swift desktop/InstallerWindow.swift desktop/Compatibility.swift desktop/GameStores.swift desktop/SetupPlan.swift desktop/Localization.swift desktop/AppUpdates.swift desktop/EpicLibrary.swift desktop/EpicAchievements.swift tests/CatalogTests.swift -o target/test-catalog
target/test-catalog
```

Expected: `Catalog checks passed`.

- [ ] **Step 3: Commit the patch helper**

```sh
git add desktop/Runtime.swift tests/CatalogTests.swift
git -c commit.gpgsign=false commit -m "fix: add winecoreaudio HALOutput patch helper"
```

### Task 3: Apply the patch to base Sikarugir installs

**Files:**
- Modify: `desktop/Runtime.swift`

- [ ] **Step 1: Patch staged and existing Sikarugir runtime folders in `checkWine`**

Replace:

```swift
    func checkWine(in folder: URL) throws {
        let binary = folder.appending(path: executable)
        try probe(binary, in: folder)
        try probe(binary.deletingLastPathComponent().appending(path: "wineserver"), in: folder)
    }
```

with:

```swift
    func checkWine(in folder: URL) throws {
        if self == .sikarugir {
            Self.patchWineCoreAudio(in: folder.appending(path:
                "wswine.bundle/lib/wine/x86_64-unix/winecoreaudio.so"))
        }
        let binary = folder.appending(path: executable)
        try probe(binary, in: folder)
        try probe(binary.deletingLastPathComponent().appending(path: "wineserver"), in: folder)
    }
```

- [ ] **Step 2: Run the focused Swift test and root Rust tests**

Run:

```sh
swiftc -parse-as-library desktop/Catalog.swift desktop/Runtime.swift desktop/Alloy.swift desktop/LiveRenderer.swift desktop/Spaces.swift desktop/Graphics.swift desktop/MouseRecovery.swift desktop/AppLibrary.swift desktop/InstallerWindow.swift desktop/Compatibility.swift desktop/GameStores.swift desktop/SetupPlan.swift desktop/Localization.swift desktop/AppUpdates.swift desktop/EpicLibrary.swift desktop/EpicAchievements.swift tests/CatalogTests.swift -o target/test-catalog
target/test-catalog
cargo test --locked
```

Expected: both commands exit 0.

- [ ] **Step 3: Commit base-runtime integration**

```sh
git add desktop/Runtime.swift
git -c commit.gpgsign=false commit -m "fix: patch existing and staged Sikarugir audio"
```

### Task 4: Apply the patch to DXMT and D3DMetal

**Files:**
- Modify: `desktop/Graphics.swift`

- [ ] **Step 1: Patch DXMT and D3DMetal copies in `configure` before launch**

In `GraphicsStore.configure`, immediately after the mode is selected and before environment overrides, add:

```swift
        if mode == .dxmt {
            Engine.patchWineCoreAudio(in: directory.appending(path:
                "wswine.bundle/lib/wine/x86_64-unix/winecoreaudio.so"))
        } else if mode == .d3dMetal {
            Engine.patchWineCoreAudio(in: apple.appending(path:
                "wine/x86_64-unix/winecoreaudio.so"))
        }
```

- [ ] **Step 2: Patch after DXMT and D3DMetal directories are assembled**

In `prepareLayer`, after the D3DMetal symlinks block and before moving/replacing `target`, add:

```swift
        if mode == .d3dMetal {
            Engine.patchWineCoreAudio(in: build.appending(path:
                "wine/x86_64-unix/winecoreaudio.so"))
        }
```

At the end of `prepare`, after `try files.moveItem(at: build, to: directory)`, add:

```swift
        Engine.patchWineCoreAudio(in: directory.appending(path:
            "wswine.bundle/lib/wine/x86_64-unix/winecoreaudio.so"))
```

- [ ] **Step 3: Run Swift and Rust checks**

Run:

```sh
swiftc -parse-as-library desktop/Catalog.swift desktop/Runtime.swift desktop/Alloy.swift desktop/LiveRenderer.swift desktop/Spaces.swift desktop/Graphics.swift desktop/MouseRecovery.swift desktop/AppLibrary.swift desktop/InstallerWindow.swift desktop/Compatibility.swift desktop/GameStores.swift desktop/SetupPlan.swift desktop/Localization.swift desktop/AppUpdates.swift desktop/EpicLibrary.swift desktop/EpicAchievements.swift tests/CatalogTests.swift -o target/test-catalog
target/test-catalog
cargo test --locked
```

Expected: both commands exit 0.

- [ ] **Step 4: Commit graphics integration**

```sh
git add desktop/Graphics.swift
git -c commit.gpgsign=false commit -m "fix: patch DXMT and D3DMetal winecoreaudio"
```

### Task 5: Full verification and macOS packaging

**Files:**
- No source edits expected.

- [ ] **Step 1: Run repository-wide CI-equivalent checks**

Run:

```sh
cargo fmt --check
cargo clippy --locked --all-targets -- -D warnings
cargo test --locked
python3 desktop/check-localizations.py
cargo fmt --manifest-path desktop/sophon/Cargo.toml --check
cargo clippy --manifest-path desktop/sophon/Cargo.toml --target-dir target --release --locked --all-targets -- -D warnings
cargo test --manifest-path desktop/sophon/Cargo.toml --target-dir target --release --locked
swiftc -parse-as-library desktop/Catalog.swift desktop/Runtime.swift desktop/Alloy.swift desktop/LiveRenderer.swift desktop/Spaces.swift desktop/Graphics.swift desktop/MouseRecovery.swift desktop/AppLibrary.swift desktop/InstallerWindow.swift desktop/Compatibility.swift desktop/GameStores.swift desktop/SetupPlan.swift desktop/Localization.swift desktop/AppUpdates.swift desktop/EpicLibrary.swift desktop/EpicAchievements.swift tests/CatalogTests.swift -o target/test-catalog
target/test-catalog
bash desktop/build.sh
```

Expected: every command exits 0 and `target/build.noindex/Vintide.app` is created.

- [ ] **Step 2: Verify a packaged or installed patch when available**

Run:

```sh
find "$HOME/Library/Application Support/Vintide/Runtimes" -path '*/x86_64-unix/winecoreaudio.so' -print
codesign --verify --deep --strict target/build.noindex/Vintide.app
```

For each `winecoreaudio.so` found, run:

```sh
codesign --verify --deep --strict "/path/to/winecoreaudio.so"
```

Then inspect the binary with `otool -tV "/path/to/winecoreaudio.so"` and verify a HALOutput patch is visible. If no runtime is installed, state that runtime inspection is unavailable.

- [ ] **Step 3: Commit the verification state only if new files must be tracked**

```sh
git --no-pager status --short
git --no-pager diff --stat
```

Do not add `target/` build artifacts. If source files remain modified after implementation, inspect the diff and commit only the reviewed source/test changes.
